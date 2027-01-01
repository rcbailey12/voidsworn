extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Data, real player starts, variants, and independent SFX/music mute.
const Sfx := preload("res://audio/sfx.gd")
const Weight := preload("res://fx/weapon_weight.gd")
const WeaponMix := preload("res://audio/weapon_mix.gd")
const Music := preload("res://music/music_player.gd")
const DeathAudio := preload("res://audio/death_audio.gd")
const FX := preload("res://fx/fx.gd")
const API := preload("res://rules/battle_api.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const ChoiceScript := preload("res://ui/campaign/choice_button.gd")
const StoryScript := preload("res://story/story.gd")
const Career := preload("res://story/career.gd")
const JSM := preload("res://rules/jsm.gd")
const PlayerPath := preload("res://main/player_path.gd")
const ShipView := preload("res://render/ship_view.gd")
const Board := preload("res://render/board.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: cues.json keys its variants by the old stems
# RULEBOOK 8.4 and the sound playbook: count cues by family, never by one exact table total. Each family below lists the
# takes it has now and is a floor: adding a cue to a family passes, removing one fails. A new cue id with no family fails.
const CUE_FAMILIES := {
	"guns": ["gun_shell", "gun_flak", "gun_sq", "gun_las", "gun_plasma", "gun_tracer", "gun_spine", "gun_needle", "gun_rail", "gun_glob", "nova_release"],
	"weapon_tails": ["salvo_tail", "shot_pass_by"],
	"lances": ["lance", "lance_ion", "lance_dark", "lance_choir"],
	"torpedoes": ["torp", "torp_rocket", "torp_sac", "torp_star", "torp_heavy"],
	"charges": ["lance_charge", "torp_charge", "gauss_charge", "boss_charge"],
	"hits": ["hit", "hit_heavy", "hit_glance", "hit_las", "hit_plasma", "hit_rail", "hit_wet", "hit_glass", "hit_ion", "hit_obsidian", "hit_acid", "hit_thorn_crumble", "hit_debris_settle"],
	"shields": ["shield", "shield_break", "shield_sputter", "shd_raise"],
	"patterns": ["patter_hull", "patter_shield"],
	"explosions": ["pop", "boom_s", "boom_m", "boom_l"],
	"ship": ["phase", "launch", "engine", "cough", "puff", "charge", "acid_sizzle", "burn_tick", "hull_mend"],
	"ui": ["ui_click", "ui_confirm", "ui_cancel", "ui_refuse", "ui_round", "ui_your", "ui_enemy", "ui_select", "ui_panel", "ui_reward", "ui_alert", "ui_boss",
		"ui_hover", "ui_command_issue", "ui_purchase", "ui_module_install", "ui_relic_socket", "ui_rank_up", "ui_event_comm", "ui_ship_lost", "evt_hull_alarm"],
	"stings": ["sting_win", "sting_loss", "evt_boss_arrival"],
	"fleet": ["arrive_jump", "ui_map_fleet_jump", "ui_map_fleet_arrive"],
	"terrain": ["ambient_bed", "evt_gravity_well", "evt_nebula_bed", "evt_asteroid_scrape"],
	"collision": ["evt_ram_impact", "evt_torp_intercept", "pd_spark_release"],
	"death": ["death_powerdown", "death_vent", "death_crack", "death_run", "chunk_cool", "hulk_vent", "bass_drop", "wreck", "death_bed", "death_tail", "death_magazine"],
	"damage": ["dmg_breach_vent", "dmg_breach_shear", "dmg_turret_knockout", "dmg_engine_fail", "dmg_shield_burnout"],
	"orders": ["brace_lock", "adapt_shift", "boss_lock"],
}
var fails: Array = []
var heard: Array = []

class QuietBattle extends "res://scenes/battle/battle.gd":
	func _ready() -> void:
		set_process(false)
	func wait(_ms: float, _skippable_cut := false) -> void:
		pass
	func _flash(_p: Vector3, _size: float, _col: Color, _dur := 0.35, _delay := 0.0, _light := true) -> void:
		pass
	func _log(_m: String, _c: String) -> void:
		pass
	func _apply_hit(_h: Dictionary, _show := true) -> void:
		pass
	func _impact(_t, _h: Dictionary, _col: Color) -> void:
		pass
	func _float_hit(_id, _sh: float, _hull: float, _crit) -> void:
		pass
	func _play_fire(e: Dictionary, grp: Array) -> void:
		if gfx != null or fx != null:
			await super._play_fire(e, grp)

class RestartBattle extends QuietBattle:
	var restarted := false
	func start_default() -> void:
		restarted = true

class LaterFxStub extends Node:
	var now := 0.0
	var queue: Array = []
	var auto_step: bool = true
	var fail_nova: bool = false
	var booked: Array[float] = []
	var carrier_stub: Object = null
	func later(at: float, fn: Callable) -> void:
		booked.append(at); queue.append({"at": at, "fn": fn})
	func launch(_carrier_id: String, _wing_id: String) -> void:
		pass
	func ship(_id: String) -> Object:
		return carrier_stub
	func nova(_id: String, _p: Vector3, pace: float = 1.0) -> float:
		if fail_nova: return -1.0
		var impact: float = now + 0.85 * maxf(pace, 0.01)
		if auto_step: call_deferred("advance", impact)
		return impact
	func advance(to_t: float) -> void:
		now = to_t
		var due := queue.duplicate()
		queue.clear()
		for item in due:
			if float(item["at"]) <= now:
				(item["fn"] as Callable).call()
			else:
				queue.append(item)

class AudioBattle extends QuietBattle:
	func _enemy_phase(_id: String) -> void:
		pass

class PolishGfxStub extends Node:
	var now := 0.0
	func volley(..._a: Array) -> Dictionary:
		return {"done": 0.0, "fires": [], "impacts": []}

class ShieldFX extends "res://fx/fx.gd":
	var last_volley: Dictionary = {}
	func volley(a: String, kind: String, t: String, opts := {}) -> Dictionary:
		last_volley = super.volley(a, kind, t, opts); return last_volley

class PolishBattle extends QuietBattle:
	var floats_seen: Array = []
	func _float(id, text: String, _col: Color, _dy := 0.0) -> void:
		floats_seen.append([str(id), text])
	func _overlay() -> void: pass

# issue 1448: the ui cue sink (OrdersKit.sound) and a music player that records what the battle asked of it
class UiEar extends Node:
	var heard: Array = []
	func play(n: String, _o := {}) -> void:
		heard.append(n)

class MusicEar extends Node:
	var plays := true
	var fed: Array = []
	var stings: Array = []
	func feed(d: Dictionary) -> float:
		fed.append(d)
		return 0.0
	func victory(_boss := false) -> bool:
		stings.append("victory")
		return plays
	func defeat() -> bool:
		stings.append("defeat")
		return plays

class HudEar extends CanvasLayer:
	signal end_shown
	var menu: Node
	var log_open := false
	var legend_open := false
	func toggle_log() -> void:
		log_open = not log_open
	func toggle_legend() -> void:
		legend_open = not legend_open
	func set_phase(_a, _b) -> void:
		pass
	func banner(_t, _c = null, _d = 0.0) -> void:
		pass
	func set_panel(_data: Dictionary) -> void:
		pass
	func set_target(_data: Dictionary) -> void:
		pass
	func show_end(_heading: String, _body: String, _win: bool, _external: bool, _label: String) -> void:
		end_shown.emit()
	func hide_end() -> void:
		pass
	func hide_menu() -> void:
		menu = null
	func set_watch(_d: Dictionary) -> void: pass
	func set_plan(_d: Dictionary) -> void: pass
	func set_wave_marks(_d: Dictionary) -> void: pass
	func set_chip(_s: String) -> void: pass
	func toast(_s: String) -> void: pass

class ResultApi extends RefCounted:
	var outcome := "win"
	func battle_result() -> String:
		return outcome

class ResultMusic extends "res://music/music_player.gd":
	var starts := 0
	func _sting_play(kind: String, slot := "") -> bool:
		if not super._sting_play(kind, slot):
			return false
		starts += 1
		return true

class QuietHost extends "res://main/campaign_host.gd":
	func _play_battle() -> void:
		pass

class FakeShip extends RefCounted:
	var id := "test"
	var root := Node3D.new()
	var death_big := true
	var faction := "glasswrights"

class FakeFX extends Node:
	var now := 0.0
	var ships := {}
	var _death_slow_left := 0.0
	var reduce_flashing := false

func _init() -> void:
	GUARD.arm(self, "audio_check")  # issue 632: a SCRIPT ERROR or a stuck run ends the check, never waits
	call_deferred("_run")

# Issue 4084: every file left under a retired folder, at any depth, except the ignored .import and .uid sidecars an
# upgraded checkout keeps after git removes the takes. A missing folder holds nothing.
func _retired_files(dir_path: String) -> Array:
	var left: Array = []
	var d := DirAccess.open(dir_path)
	if d == null: return left
	for f in d.get_files():
		if not (f.get_extension().to_lower() in ["import", "uid"]): left.append(dir_path.path_join(f))
	for sub in d.get_directories(): left.append_array(_retired_files(dir_path.path_join(sub)))
	return left

func _ok(c: bool, message: String) -> void:
	if not c:
		fails.append(message)
		print("  FAIL ", message)

# Issue 1752 Gate 2: every recorded weapon sound is a "faction.weapon_id" variant on the cue the battle really plays for
# that faction's weapon (battle._wfam, then sfx.gd's own cue choice), so no wired sound sits on a cue nobody reaches;
# every layer of every cue and variant names a clip set the game loaded.
func _wired_1752(s) -> void:
	var tables: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))["tables"]
	var W: Dictionary = tables["W"]
	var b = load("res://scenes/battle/battle.gd").new()
	var wired := 0
	for cue in s.cues:
		for L in s.cues[cue]["layers"]:
			if L.has("s"):
				_ok(s.clips.has(L["s"]), "%s layer %s has its clips" % [cue, L["s"]])
		for v in s.cues[cue].get("variants", {}):
			for L in s.cues[cue]["variants"][v].get("layers", []):
				if L.has("s"):
					_ok(s.clips.has(L["s"]), "%s:%s layer %s has its clips" % [cue, v, L["s"]])
			if not str(v).contains("."):
				continue
			var fac := FactionIds.canon(str(v).split(".")[0])   # R590: a variant key names the stem; the tables use game ids
			var wid := str(v).split(".")[1]
			if cue == "engine" and fac == "craft":
				_ok(tables["FAC_WPOOL"].has(FactionIds.canon(wid)), "%s is a craft engine for a real faction" % v)
				continue
			if cue == "gun_sq" and wid == "guns":
				_ok(W.has(wid) and tables["FAC_WPOOL"].has(fac), "%s:%s is a craft gun for a real faction" % [cue, v])
				_ok(s.weapon_variant(cue, fac, wid) == v, "%s picks variant %s" % [cue, v])
				wired += 1
				continue
			_ok(W.has(wid) and (tables["FAC_WPOOL"][fac] as Array).has(wid), "%s:%s is a real %s weapon" % [cue, v, fac])
			if not W.has(wid):
				continue
			var fam: String = b._wfam({"fac": fac, "squadron": str(W[wid]["k"]) == "sq"}, {"kind": W[wid]["k"], "weapon_id": wid})
			var want := ""
			if cue == "hit_acid":
				want = s.impact_cue(fam, "meridian", Weight.Severity.SOLID, fac)
			elif fam in ["lance", "ion"]:
				want = "lance_dark" if fac == "eclipse" else "lance_choir" if fac == "glasswrights" else "lance_ion" if fam == "ion" else "lance"
				if cue == "lance_charge":
					want = "lance_charge"
			elif fam == "torp":
				want = {"hullbreakers": "torp_rocket", "chorus": "torp_sac", "glasswrights": "torp_star", "sunward": "torp_heavy"}.get(fac, "torp")
				if cue == "torp_charge":
					want = "torp_charge"
			elif fam == "sq":
				want = "gun_sq"
			elif str(W[wid]["k"]) == "flak":
				want = "gun_flak"
			else:
				var style = fam if fam in ["spine", "glob", "plasma", "las", "tracer", "needle", "rail"] else "shell"
				want = "gun_" + str(style)
			_ok(cue == want, "%s's %s plays %s, so its sound sits there, not on %s" % [fac, wid, want, cue])
			_ok(s.weapon_variant(cue, fac, wid) == v, "%s picks variant %s" % [cue, v])
			wired += 1
	b.free()
	# Artoo, PR 1932: a charge must not outlast the picture's own charge, or its tail runs over the shot. The Doom
	# corona is 0.35 s (fx_weapons.gd "doom"); every lance charge variant starts no earlier and ends by the beam.
	for v in s.cues["lance_charge"].get("variants", {}):
		var vd: Dictionary = s.cues["lance_charge"]["variants"][v]
		var lead := float(vd.get("lead", s.CHARGE_LEAD["lance_charge"]))
		_ok(lead <= 0.35 + 0.001, "lance_charge:%s leads by %.2f s, inside the 0.35 s corona" % [v, lead])
		_ok(float(vd.get("duration", 9.0)) <= lead + 0.06, "lance_charge:%s fades out by its beam" % v)
	_ok(wired >= 30, "issue 1752: the recorded weapon sounds are wired (%d)" % wired)
	_ok(s.weapon_variant("gun_sq", "meridian", "guns") == "guns", "any faction's interceptor guns use the craft sound")
	_ok(s.weapon_variant("gun_shell", "sunward", "battery") == "voidsworn.battery", "the Wave A battery uses its own variant")
	_ok(s.weapon_variant("gun_shell", "sunward", "unrecorded") == "", "a weapon with no recorded sound keeps the base cue")


# Issue 2327: the mastered takes resolve as single layers, and the real volley plays them on the effect clock.
# Issue 4399 (RULEBOOK 8.3): on stone, glass and flesh both the gun and the material are heard, and never the gun's steel clang.
func _weapon_bites_4399(s: Sfx) -> void:
	var bite_sets := {"hit_las": "bite_las", "hit_plasma": "bite_plasma", "hit_rail": "bite_rail", "hit_ion": "bite_ion"}
	var bite_of := {"las": "hit_las", "needle": "hit_las", "lance": "hit_las", "plasma": "hit_plasma", "rail": "hit_rail",
		"gauss": "hit_rail", "ion": "hit_ion", "shell": "", "tracer": "", "sq": "", "flak": "", "torp": "", "spine": "", "glob": ""}
	var steel := {}
	for key in ["imp_las", "imp_energy_sear", "imp_gauss_slug", "imp_ion_disrupt", "imp_metal_light", "imp_metal_heavy",
			"hit_heavy_debris_j1", WeaponMix.BODY_SET]:
		for st in s.clips[key]:
			steel[st] = key
	var at_once := func(_t: float, f: Callable) -> void: f.call()
	var played := []
	var watch := func(n: String, o: Dictionary) -> void: played.append([n, o])
	s.cue_started.connect(watch)
	var strike := func(fam: String, target: String, tier: Weight.Severity, shooter := "meridian", wid := "lance", shield_only := false) -> Array:
		s.stop_all()
		played.clear()
		s.impact(fam, target, Vector3.ZERO, tier, at_once, shooter, wid, shield_only)
		return played.map(func(row): return row[0])

	for target in Sfx.HIT_BY_TARGET:
		var material: String = Sfx.HIT_BY_TARGET[target]
		var stem := FactionIds.stem(target)
		for cue in bite_sets:
			_ok(bool(s.cues[cue].get("variants", {}).get(stem, {}).get("replace", false)), "%s has its own %s bite, with no base clip under it" % [cue, target])
			for take in 4:
				var layers := s._layers(cue, s.cues[cue], stem, take)
				_ok(not layers.is_empty() and layers.all(func(l): return l.st in s.clips[bite_sets[cue]]), "%s on %s take %d plays only %s" % [cue, target, take, bite_sets[cue]])
		for fam in bite_of:
			_ok(s.impact_bite(fam, target) == bite_of[fam], "%s on %s bites with %s" % [fam, target, bite_of[fam] if bite_of[fam] != "" else "nothing"])
			for tier in [Weight.Severity.SOLID, Weight.Severity.HEAVY, Weight.Severity.KILL]:
				var want: Array = [material] + ([bite_of[fam]] if bite_of[fam] != "" else [])
				if tier != Weight.Severity.SOLID:
					want.append("hit_heavy")
				if tier == Weight.Severity.HEAVY:
					want.append("hit_debris_settle")
				var got: Array = strike.call(fam, target, tier)
				_ok(got == want, "%s on %s at tier %d plays %s (%s)" % [fam, target, tier, str(want), str(got)])
				if bite_of[fam] != "" and played.size() > 1:
					_ok(is_equal_approx(float(played[1][1].get("gain", 1.0)), Sfx.BITE_GAIN) and not played[0][1].has("gain"),
						"%s on %s keeps the bite 6 dB under a full-level material" % [fam, target])
				var leaks := []
				for v in s.active:
					for p in v.players:
						if steel.has(p.stream):
							leaks.append(steel[p.stream])
				_ok(leaks.is_empty(), "%s on %s at tier %d has no steel layer (%s)" % [fam, target, tier, str(leaks)])
	# Metal hulls are unchanged: one family cue, no bite and no variant.
	for target in ["sunward", "meridian", "hullbreakers"]:
		for fam in bite_of:
			var got: Array = strike.call(fam, target, Weight.Severity.SOLID)
			_ok(s.impact_bite(fam, target) == "" and got == [s.impact_cue(fam, target)] and not played[0][1].has("variant"),
				"%s on %s keeps its one metal cue (%s)" % [fam, target, str(got)])
	_ok(strike.call("lance", "eclipse", Weight.Severity.SOLID, "glasswrights", "pulsar", true) == ["shield"], "a hit the shield stops has no bite")
	_ok(strike.call("spine", "eclipse", Weight.Severity.SOLID, "chorus", "tendril") == ["hit_obsidian", "hit_acid"], "an Acid Thorn keeps its own bite, once")

	# A bite counts its own overlap, so it never thins the material beside it.
	strike.call("rail", "glasswrights", Weight.Severity.SOLID)
	s.impact("rail", "glasswrights", Vector3.ZERO, Weight.Severity.SOLID, at_once, "eclipse", "nlance")
	for cue in ["hit_rail", "hit_glass"]:
		var volleys: Array = s._impact_volleys.get(cue, [])
		_ok(volleys.size() == 1 and int(volleys[0].n) == 2, "two rail hits count as two %s, not four" % cue)

	# A crowded volley: each cue stops at its own cap, and the bites never cost the material a voice.
	for i in 6:
		s.impact("rail", "glasswrights", Vector3.ZERO, Weight.Severity.SOLID, at_once, "eclipse", "nlance")
	for cue in ["hit_rail", "hit_glass"]:
		_ok(s.by_cue[cue].size() == int(s.cues[cue]["max"]), "a crowded volley holds %s at its cap (%d)" % [cue, s.by_cue[cue].size()])
	_ok(s.active.size() == int(s.cues["hit_rail"]["max"]) + int(s.cues["hit_glass"]["max"]), "a crowded volley plays nothing else")

	# Two explosions outrank a hit and leave one voice it may take: the material must end up with it.
	s.stop_all()
	var cap := s.max_voices
	s.max_voices = 3
	for n in ["boom_l", "boom_m", "gun_shell"]:
		s.play(n, {"pos": Vector3.ZERO})
	_ok(s.active.size() == 3, "the voice pool is full")
	s.impact("lance", "eclipse", Vector3.ZERO, Weight.Severity.SOLID, at_once, "glasswrights", "pulsar")
	_ok(s.active.size() == 3 and s.by_cue.get("hit_obsidian", []).size() == 1 and s.by_cue.get("hit_las", []).is_empty(),
		"with one voice free the material keeps it, not the bite")
	s.max_voices = cap

	# Review R1 on PR 4400: the struck hull is farther from the camera than a quiet graze, so the hit may not take the graze's
	# voice. The material must get the last one it may have, and its bite must not start at all, at a tiny cap and the real one.
	var cam_was := s.cam
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.global_position = Vector3(0.0, 120.0, 0.0)
	s.cam = cam
	var far := Vector3(90.0, 0.0, 0.0)
	var prism := func(pos: Vector3, target := "eclipse") -> void:
		played.clear()
		s.impact("lance", target, pos, Weight.Severity.SOLID, at_once, "glasswrights", "pulsar")
	var bitten := func() -> bool: return played.any(func(row): return row[0] == "hit_las")
	var at := func(cue: String, pos: Vector3) -> int: return s.by_cue.get(cue, []).filter(func(v): return v.pos == pos).size()
	# An explosion, a graze and near gunfire hold the pool, all but `room` voices.
	var crowd := func(voices: int, room: int) -> void:
		s.stop_all()
		s.max_voices = voices
		s.play("boom_l", {"pos": Vector3.ZERO})
		s.play("hit_glance", {"pos": Vector3.ZERO, "gain": 0.01})
		for cue in s.cues:
			for i in (int(s.cues[cue]["max"]) if cue.begins_with("gun_") or cue.begins_with("lance") or cue.begins_with("torp") else 0):
				if s.active.size() < voices - room:
					s.last.clear()
					s.play(cue, {"pos": Vector3.ZERO})
	for voices in [3, cap]:
		for last in ["free", "chunk_cool"]:
			crowd.call(voices, 1)
			if last != "free":
				s.play(last, {"pos": Vector3.ZERO})
			_ok(s.active.size() == (voices - 1 if last == "free" else voices), "cap %d, last voice %s: the pool is set up (%d)" % [voices, last, s.active.size()])
			prism.call(far)
			_ok(at.call("hit_obsidian", far) == 1 and not bitten.call() and s.active.size() == voices,
				"cap %d, last voice %s: a far hit plays its material and starts no bite" % [voices, last])
			_ok(at.call("hit_glance", Vector3.ZERO) == 1, "cap %d, last voice %s: the nearer graze stays audible" % [voices, last])
	# Two far hits always play two materials: the first one's bite makes way when there is no third voice.
	for room in [3, 2]:
		crowd.call(cap, room)
		for i in 2:
			prism.call(far)
			_ok(at.call("hit_obsidian", far) == i + 1 and at.call("hit_las", far) == (1 if i == 0 else room - 2),
				"room for %d: far hit %d has its material" % [room, i + 1])
		_ok(at.call("hit_glance", Vector3.ZERO) == 1 and s.active.size() == cap, "room for %d: two far hits leave the nearer graze audible" % room)

	# Review R2: cooling debris and the other priority 0 cues already give way to every hit. A bite ranks below them too.
	_ok(s.cues.values().all(func(c): return int(c["pri"]) > Sfx.BITE_PRI), "every cue outranks a bite")
	var distant := Vector3(400.0, 0.0, 0.0)
	var aside := Vector3(180.0, 0.0, 0.0)
	for quiet in s.cues.keys().filter(func(c): return int(s.cues[c]["pri"]) == 0):
		crowd.call(cap, 2)
		s.play(quiet, {"pos": Vector3.ZERO})
		_ok(s.active.size() == cap - 1, "%s leaves one voice free" % quiet)
		prism.call(distant)
		_ok(at.call("hit_obsidian", distant) == 1 and at.call(quiet, Vector3.ZERO) == 1 and not bitten.call(),
			"a distant hit takes the free voice for its material and leaves the nearer %s" % quiet)
		crowd.call(cap, 2)
		for cue in [quiet, "chunk_cool" if quiet != "chunk_cool" else "shot_pass_by"]:
			s.play(cue, {"pos": aside})
		_ok(s.active.size() == cap, "%s and one more priority 0 cue fill the pool" % quiet)
		prism.call(far)
		_ok(at.call("hit_obsidian", far) == 1 and not bitten.call() and s.active.filter(func(v): return int(v.pri) == 0).size() == 1,
			"in a full pool with %s a hit takes one voice, for its material, and none for its bite" % quiet)

	# Review R2: nearer shell hits hold every voice the material may have, so a farther hit is not heard. Its bite may not play
	# alone, with voices to spare or in a full pool.
	for target in Sfx.HIT_BY_TARGET:
		var material: String = Sfx.HIT_BY_TARGET[target]
		var held := range(int(s.cues[material]["max"])).map(func(i): return Vector3(0.0, 0.0, i * 20.0))
		for full in [false, true]:
			crowd.call(cap, held.size() + (1 if full else 8))
			for spot in held:
				s.impact("shell", target, spot, Weight.Severity.SOLID, at_once, "meridian", "lance")
			if full:
				s.play("chunk_cool", {"pos": aside})
			var voices := s.active.size()
			_ok((voices == cap) == full, "%s hits are set up, pool full: %s (%d)" % [target, full, voices])
			prism.call(far, target)
			_ok(played.is_empty() and s.active.size() == voices and held.all(func(spot): return at.call(material, spot) == 1)
				and at.call("chunk_cool", aside) == int(full), "a farther %s hit past the %s cap plays no bite alone, pool full: %s" % [target, material, full])
	s.max_voices = cap

	# Bites share the cap of the metal hits they are named after, and never cost one its only sound.
	var spots := range(int(s.cues["hit_las"]["max"])).map(func(i): return Vector3(0.0, 0.0, 200.0 + i * 20.0))
	s.stop_all()
	for spot in spots:
		s.impact("las", "meridian", spot, Weight.Severity.SOLID, at_once, "eclipse", "beam")
	s.impact("lance", "eclipse", far, Weight.Severity.SOLID, at_once, "glasswrights", "pulsar")
	_ok(spots.all(func(spot): return at.call("hit_las", spot) == 1) and at.call("hit_obsidian", far) == 1,
		"a nearer bite takes no voice from the metal hits at their cap")
	s.stop_all()
	for spot in spots:
		s.impact("lance", "eclipse", spot, Weight.Severity.SOLID, at_once, "glasswrights", "pulsar")
	var farther := Vector3(0.0, 0.0, 400.0)
	s.impact("las", "meridian", farther, Weight.Severity.SOLID, at_once, "eclipse", "beam")
	_ok(at.call("hit_las", farther) == 1 and s.by_cue["hit_las"].size() == spots.size(), "a farther metal hit takes a voice from the bites at their cap")
	s.cam = cam_was
	cam.free()

	# Take the Eclipse bites away: the hit falls back to the material alone, never to the steel base cue.
	var real: Dictionary = s.cues
	s.cues = real.duplicate()
	for cue in bite_sets:
		s.cues[cue] = real[cue].duplicate()
		s.cues[cue]["variants"] = real[cue]["variants"].duplicate()
		s.cues[cue]["variants"].erase("deathless")
	for fam in bite_of:
		_ok(s.impact_bite(fam, "eclipse") == "" and strike.call(fam, "eclipse", Weight.Severity.SOLID) == ["hit_obsidian"],
			"%s without an Eclipse bite stays silent under the obsidian" % fam)
	s.cues = real
	s.cue_started.disconnect(watch)
	s.stop_all()
	heard.clear()


func _acid_thorns(s: Sfx) -> void:
	var variant := "chorus.tendril"
	for spec in [["gun_spine", variant, "wep_chorus_thorn"], ["hit_acid", variant, "imp_chorus_thorn"],
			["hit_thorn_crumble", "", "imp_chorus_thorn_crumble"]]:
		var cue: Dictionary = s.cues.get(spec[0], {})
		var names: Array = [spec[2] + "_0.ogg"]
		if spec[0] == "gun_spine":
			names.append("wep_chorus_thorn_waveh_more_t1.ogg")
		for take in names.size():
			var path: String = "res://audio/clips/" + names[take]
			var stream := Sfx._load(path)
			var layers := s._layers(spec[0], cue, spec[1], take) if not cue.is_empty() else []
			_ok(stream != null and layers.size() == 1 and layers[0]["st"] == stream,
				"Acid Thorns %s:%s resolves to %s" % [spec[0], spec[1], path])

	var b := QuietBattle.new()
	b.bot = true
	b.sfx = s
	b.VU = {"p": {"fac": "chorus", "side": "player", "name": "Spitter"},
		"e": {"fac": "meridian", "side": "enemy", "name": "Target"}}
	root.add_child(b)
	var effects := FX.new()
	b.add_child(effects)
	b.gfx = effects
	effects.manual = true
	effects.setup()
	for id in ["p", "e"]:
		var ship := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(14.0, 2.5, 4.2)
		ship.mesh = box
		ship.position.z = -9.0 if id == "p" else 9.0
		b.add_child(ship)
		effects.add_ship(id, ship, {"faction": b.VU[id]["fac"], "cls": "Destroyer", "size": 1.0})

	var fires := []
	var bites := []
	var crumbles := []
	var watch := func(n: String, o: Dictionary) -> void:
		if n == "gun_spine" and o.get("variant") == variant:
			fires.append(effects.now)
		elif n == "hit_acid" and o.get("variant") == variant:
			bites.append(effects.now)
		elif n == "hit_thorn_crumble":
			crumbles.append(effects.now)
	s.cue_started.connect(watch)
	b._play_fire({"unit": "p", "target": "e", "kind": "bio", "weapon_id": "tendril", "name": "Acid Thorns",
		"shots": [true, false], "quad": 0},
		[{"t": "hit", "shield": 0, "hull": 11, "section": "mid", "crit": false}])
	var thorns: Array = effects.dstate.get("thorn_proj", [])
	var landed := thorns.filter(func(shot): return not shot["miss"])
	_ok(thorns.size() == 2 and landed.size() == 1, "Acid Thorns test volley has one hit and one miss")
	if thorns.size() == 2 and landed.size() == 1:
		var fire_at := thorns.map(func(shot): return float(shot["t0"]))
		fire_at.sort()
		var hit_at := float(landed[0]["t1"])
		var times := fire_at + [hit_at, hit_at + 1.14]
		times.sort()
		for at in times:
			effects.now = at
			effects.step(0.0)
			await create_timer(0.09).timeout  # let the audio gap elapse while the effect clock is held
		_ok(fires == fire_at, "Acid Thorns fire once at each muzzle time, including the miss (%s)" % str(fires))
		_ok(bites == [hit_at], "Acid Thorns bite only at contact (%s)" % str(bites))
		_ok(crumbles.is_empty(), "Acid Thorns have not crumbled 1.14 s after contact")
		for at in [hit_at + 1.15, hit_at + 2.0]:
			effects.now = at
			effects.step(0.0)
		_ok(crumbles == [hit_at + 1.15], "Acid Thorns crumble once, 1.15 s after contact (%s)" % str(crumbles))
		print("AUDIO ACID THORNS fire=%s bite=%s crumble=%s" % [str(fires), str(bites), str(crumbles)])
	effects.now += 4.0
	await process_frame
	s.cue_started.disconnect(watch)
	s.stop_all()
	heard.clear()
	b.free()


# Issue 5263 (P5-01A): shield-break timing, duplicate ping suppression, Acid Thorn bite, and surface_impacts sync.
func _p5_01a_shield_break_timing_check(s: Sfx) -> void:
	var b := PolishBattle.new(); b.bot = true; b.cine = "off"; b.sfx = s; b.PACE = {"volley": 1.0}; root.add_child(b)
	var effects := ShieldFX.new(); b.add_child(effects); b.gfx = effects; effects.manual = true; effects.setup({"quality": "low"})
	var meshes := {}; var ev_log: Array = []; var accents: Array = []; var beat: float = FX.WEAP.BREAK_HULL_BEAT; var sd: Dictionary = {"t": "shield_down", "unit": "e", "quad": 0}
	for id: String in ["p", "e"]:
		var sv := ShipView.new(); sv.set_process(false); sv.position.z = -9.0 if id == "p" else 9.0
		var mesh := MeshInstance3D.new(); var box := BoxMesh.new(); box.size = Vector3(14.0, 2.5, 4.2); mesh.mesh = box
		sv.add_child(mesh); sv.hull = Node3D.new(); sv.add_child(sv.hull); sv.ring = MeshInstance3D.new(); sv.add_child(sv.ring); b.add_child(sv); b.views[id] = sv; meshes[id] = mesh
	var watch := func(n: String, o: Dictionary) -> void: ev_log.append({"cue": n, "variant": str(o.get("variant", "")), "t": effects.now, "rate": float(o.get("rate", 1.0)), "gain": float(o.get("gain", 1.0))})
	var on_accent := func(kind: String) -> void: accents.append(kind)
	s.cue_started.connect(watch); s.battle_accent.connect(on_accent)
	var set_ships := func(afac: String, tfac: String, sh_max := 20) -> void:
		b.VU = {"p": {"id": "p", "fac": afac, "cls": "Cruiser", "side": "player", "name": "A", "shMax": 20}, "e": {"id": "e", "fac": tfac, "cls": "Cruiser", "side": "enemy", "name": "T", "shMax": sh_max}}
		b.disp["e"] = {"hp": 40.0, "sh": [sh_max, sh_max, sh_max, sh_max], "shp": float(sh_max)}
		for id: String in ["p", "e"]:
			var sv: ShipView = b.views[id]; sv.u = b.VU[id]; effects.add_ship(id, sv, {"faction": b.VU[id]["fac"], "cls": "Cruiser", "size": 1.0, "meshes": [meshes[id]]})
	var fire := func(kind: String, wid: String, shots: Array, grp: Array) -> Dictionary:
		b._gen += 1; b._audio_gen += 1; b.fired_in_act.clear(); effects._later.clear(); s.stop_all(); ev_log.clear(); accents.clear(); var t0: float = effects.now
		b._play_fire({"unit": "p", "target": "e", "kind": kind, "weapon_id": wid, "name": wid, "shots": shots, "quad": 0}, grp)
		var r: Dictionary = effects.last_volley; return {"t0": t0, "imp": r.get("impacts", []), "surf": r.get("surface_impacts", [])}
	var step_to := func(at: float) -> void: effects.now = at; effects.step(0.0)
	var cn := func(n: String) -> Array: return _cues_named(ev_log, n)
	var row0 := func(a: Array) -> Dictionary: return a[0] if not a.is_empty() else {}
	var mk_hit := func(sh: float, hull: float, frac := 0.0, extra := {}) -> Dictionary: return ({"t": "hit", "target": "e", "quad": 0, "shield": sh, "hull": hull, "shieldFraction": frac, "section": "mid", "crit": false}).merged(extra, true)
	for fac: String in ["sunward", "hullbreakers", "meridian", "glasswrights"]:
		set_ships.call("sunward", fac, 20); var h1: Dictionary = fire.call("battery", "battery", [true], [mk_hit.call(3, 0, 0.5)])
		var imp1: Array = h1["imp"]; var surf1: Array = h1["surf"]; var t1: float = float(h1["t0"]) + float(imp1[0]); step_to.call(t1)
		var sh1: Array = cn.call("shield"); var d1: Dictionary = row0.call(sh1)
		_ok(sh1.size() == 1 and cn.call("shield_break").is_empty() and is_equal_approx(float(surf1[0]), float(imp1[0])) and is_equal_approx(float(d1.get("rate", 0.0)), Sfx.strain_rate(0.5)) and is_equal_approx(float(d1.get("t", -1.0)), t1), "5263 held shield on %s" % fac)
		var h2: Dictionary = fire.call("battery", "battery", [true], [mk_hit.call(3, 0, 0.0), sd])
		var imp2: Array = h2["imp"]; var t2: float = float(h2["t0"]) + float(imp2[0]); step_to.call(t2)
		var sb2: Array = cn.call("shield_break"); var d2: Dictionary = row0.call(sb2); var pat: Array = s._pend.get("patter_shield", [])
		var ithar_ok: bool = fac != "glasswrights" or s._layers("shield_break", s.cues["shield_break"], "ithar").any(func(l: Dictionary) -> bool: return (s.clips["imp_glass_armor"] as Array).has(l["st"]))
		_ok(sb2.size() == 1 and cn.call("shield").is_empty() and accents.count("shield_break") == 1 and str(d2.get("variant", "")) == FactionIds.stem(fac) and is_equal_approx(float(d2.get("rate", 0.0)), float(Sfx.BREAK_RATE["cruiser"])) and is_equal_approx(float(d2.get("t", -1.0)), t2) and (pat.size() == 1 if fac != "glasswrights" else pat.is_empty()) and ithar_ok, "5263 clean break on %s" % fac)
	set_ships.call("chorus", "meridian", 20); var h3: Dictionary = fire.call("bio", "tendril", [true], [mk_hit.call(3, 0, 0.0), sd])
	var t3: float = float(h3["t0"]) + float((h3["imp"] as Array)[0]); step_to.call(t3); var ac3: Array = cn.call("hit_acid"); var d3: Dictionary = row0.call(ac3)
	_ok(cn.call("shield_break").size() == 1 and cn.call("shield").is_empty() and ac3.size() == 1 and str(d3.get("variant", "")) == "chorus.tendril" and is_equal_approx(float(d3.get("gain", 0.0)), 0.5) and is_equal_approx(float(d3.get("t", -1.0)), t3), "5263 Acid Thorn clean break bite")
	for spec: Array in [["battery", "battery", "meridian", "hit"], ["lance", "lance", "glasswrights", "hit_glass"], ["lance", "ion", "meridian", "hit_ion"]]:
		set_ships.call("sunward", str(spec[2]), 20); var h4: Dictionary = fire.call(str(spec[0]), str(spec[1]), [true], [mk_hit.call(1, 2, 0.0), sd])
		var imp4: Array = h4["imp"]; var surf4: Array = h4["surf"]; var t4a: float = float(h4["t0"]) + float(imp4[0]); step_to.call(t4a)
		var pre4: bool = cn.call("shield_break").size() == 1 and cn.call(str(spec[3])).is_empty()
		step_to.call(float(h4["t0"]) + float(surf4[0])); var hc4: Array = cn.call(str(spec[3])); var d4: Dictionary = row0.call(hc4)
		_ok(pre4 and is_equal_approx(float(surf4[0]) - float(imp4[0]), beat) and hc4.size() == 1 and is_equal_approx(float(d4.get("t", -1.0)), t4a + beat), "5263 through-hit %s/%s" % [str(spec[0]), str(spec[1])])
	set_ships.call("sunward", "meridian", 20); var shots5: Array = [false, true, false, true]
	var h5: Dictionary = fire.call("battery", "battery", shots5, [mk_hit.call(2, 0, 0.5), mk_hit.call(1, 2, 0.0), sd]); var imp5: Array = h5["imp"]; var surf5: Array = h5["surf"]; var t5: float = float(h5["t0"])
	var arr5: Array = PolishBattle.hit_arrivals(shots5, imp5, 2); var sarr5: Array = PolishBattle.hit_arrivals(shots5, surf5, 2)
	step_to.call(t5 + float(imp5[1])); var m5_0: bool = cn.call("shield").size() == 1 and cn.call("shield_break").is_empty()
	step_to.call(t5 + float(imp5[3])); var m5_1: bool = cn.call("shield_break").size() == 1 and cn.call("hit").is_empty()
	step_to.call(t5 + float(surf5[3])); var hc5: Array = cn.call("hit"); var d5: Dictionary = row0.call(hc5)
	_ok(m5_0 and m5_1 and is_equal_approx(float(arr5[0]), float(imp5[1])) and is_equal_approx(float(sarr5[0]), float(imp5[1])) and is_equal_approx(float(arr5[1]), float(imp5[3])) and is_equal_approx(float(sarr5[1]), float(imp5[3]) + beat) and hc5.size() == 1 and is_equal_approx(float(d5.get("t", -1.0)), t5 + float(imp5[3]) + beat), "5263 miss-before-break ordinal alignment")
	var h6: Dictionary = fire.call("battery", "battery", [true], [mk_hit.call(0, 5, 0.5), {"t": "section_down", "unit": "e", "section": "mid"}, sd]); var imp6: Array = h6["imp"]; var surf6: Array = h6["surf"]; step_to.call(float(h6["t0"]) + float(imp6[0]))
	_ok(is_equal_approx(float(surf6[0]), float(imp6[0])) and cn.call("shield_break").size() == 1 and cn.call("hit").size() == 1, "5263 generator-only break has zero +0.08")
	var stub_fx = load("res://scenes/battle/fx_stub.gd").new(); b.add_child(stub_fx); b.gfx = null; b.fx = stub_fx; b.speed = 0.15
	for spec7: Array in [["sunward", "battery", "battery", 0, 0, {}], ["chorus", "bio", "tendril", 1, 0, {}], ["sunward", "battery", "battery", 0, 1, {"armorFraction": 0.5, "crit": true}]]:
		b.VU["p"]["fac"] = str(spec7[0]); b._gen += 1; b._audio_gen += 1; b.fired_in_act.clear(); s.stop_all(); ev_log.clear()
		await b._play_fire({"unit": "p", "target": "e", "kind": str(spec7[1]), "weapon_id": str(spec7[2]), "name": "fb", "shots": [true], "quad": 0}, [mk_hit.call(1 if int(spec7[4]) > 0 else 3, 0, 0.0, spec7[5] as Dictionary), sd])
		_ok(cn.call("shield_break").size() == 1 and cn.call("shield").is_empty() and cn.call("hit_acid").size() == int(spec7[3]) and cn.call("hit_heavy").size() == int(spec7[4]), "5263 gfx==null fallback %s" % str(spec7[2]))
	b.fx = null; stub_fx.clear(); stub_fx.free(); b.gfx = effects; b.speed = 1.0; set_ships.call("sunward", "meridian", 20)
	for spec8: Array in [["kill", {"killed": true}, 10.0], ["crit_glance", {"armorFraction": 0.5, "crit": true}, 0.0]]:
		var h8: Dictionary = fire.call("battery", "battery", [true], [mk_hit.call(1, float(spec8[2]), 0.0, spec8[1] as Dictionary), sd]); var t8: float = float(h8["t0"]) + float((h8["imp"] as Array)[0]); step_to.call(t8)
		var pre8: bool = cn.call("shield_break").size() == 1 and cn.call("shield").is_empty() and cn.call("hit_heavy").is_empty(); step_to.call(float(h8["t0"]) + float((h8["surf"] as Array)[0])); var d8: Dictionary = row0.call(cn.call("hit_heavy"))
		_ok(pre8 and cn.call("hit_heavy").size() == 1 and is_equal_approx(float(d8.get("t", -1.0)), t8 + beat), "5263 %s defers surface cue" % str(spec8[0]))
	var h9a: Dictionary = fire.call("battery", "battery", [true], [mk_hit.call(3, 0, 0.25)]); step_to.call(float(h9a["t0"]) + float((h9a["imp"] as Array)[0]))
	var ref_ok: bool = cn.call("shield").size() == 1 and cn.call("shield_break").is_empty(); b.speed = 0.01
	var h9b: Dictionary = fire.call("battery", "battery", [true], [mk_hit.call(3, 0, 0.0), sd, mk_hit.call(0, 4, 0.0, {"unit": "p", "shield_short": true})]); var t9b: float = float(h9b["t0"]) + float((h9b["imp"] as Array)[0]); step_to.call(t9b + 0.04); await _frames(2)
	var pre9: bool = cn.call("shield_break").size() == 1 and cn.call("hit").is_empty(); step_to.call(t9b + beat + 0.0001); await _frames(2); b.speed = 1.0
	_ok(ref_ok and pre9 and cn.call("hit").size() == 1, "5263 refill and shield_short")
	var h10: Dictionary = fire.call("battery", "battery", [true], [mk_hit.call(1, 2, 0.0), sd]); step_to.call(float(h10["t0"]) + float((h10["imp"] as Array)[0]))
	var pre10: bool = cn.call("shield_break").size() == 1 and cn.call("hit").is_empty(); b._audio_gen += 1; step_to.call(float(h10["t0"]) + float((h10["surf"] as Array)[0]))
	_ok(pre10 and cn.call("hit").is_empty(), "5263 stale _audio_gen suppresses hull cue")
	for spec11: Array in [["chorus", "hit_wet"], ["eclipse", "hit_obsidian"]]:
		set_ships.call("sunward", str(spec11[0]), 0); var h11: Dictionary = fire.call("battery", "battery", [true], [mk_hit.call(0, 5, 0.0)])
		var imp11: Array = h11["imp"]; var surf11: Array = h11["surf"]; step_to.call(float(h11["t0"]) + float(imp11[0]))
		_ok(is_equal_approx(float(surf11[0]), float(imp11[0])) and cn.call("shield").is_empty() and cn.call("shield_break").is_empty() and cn.call(str(spec11[1])).size() == 1, "5263 bare-hull %s" % str(spec11[0]))
	b._gen += 1; effects._later.clear(); await process_frame; s.cue_started.disconnect(watch); s.battle_accent.disconnect(on_accent); s.stop_all(); heard.clear(); b.free()


func _p5_03_pd_spark_release_check(s: Sfx) -> void:
	_ok(s.cues.has("pd_spark_release"), "5329 pd_spark_release cue exists")
	if not s.cues.has("pd_spark_release"):
		return
	var cue: Dictionary = s.cues["pd_spark_release"]
	var layers: Array = cue.get("layers", [])
	_ok(str(cue.get("bus", "")) == "weapons" and int(cue.get("pri", -1)) == 0 and int(cue.get("max", -1)) == 2
		and is_equal_approx(float(cue.get("gap", -1.0)), 0.045) and is_equal_approx(float(cue.get("defer", -1.0)), 0.0)
		and is_equal_approx(float(cue.get("duck", -1.0)), 0.0) and cue.get("salvo") == null
		and not cue.has("tail") and not cue.has("pj") and not cue.has("synth")
		and layers.size() == 1 and str((layers[0] as Dictionary).get("s", "")) == "wep_sunward_pd",
		"5329 pd_spark_release matches schema (bus=weapons, pri=0, max=2, gap=0.045, defer=0, single layer wep_sunward_pd)")
	var pd_variants: Dictionary = cue.get("variants", {})
	_ok(pd_variants.size() == 5 and not pd_variants.has("voidsworn"),
		"5336 pd_spark_release defines the 5 non-Sunward faction variants while base owns Sunward (%d)" % pd_variants.size())
	var faction_specs: Array = [
		["sunward", "", "wep_sunward_pd", ["wep_sunward_pd_0.ogg", "wep_sunward_pd_1.ogg", "wep_sunward_pd_2.ogg", "wep_sunward_pd_3.ogg"]],
		["meridian", "hegemony", "pd_release_directorate_2c", ["mer_pd_2c_t1.ogg", "mer_pd_2c_t2.ogg", "mer_pd_2c_t3.ogg", "mer_pd_2c_t4.ogg"]],
		["hullbreakers", "corsair", "pd_release_hullbreaker_2c", ["ash_pd_2c_t1.ogg", "ash_pd_2c_t2.ogg", "ash_pd_2c_t3.ogg", "ash_pd_2c_t4.ogg"]],
		["chorus", "chorus", "pd_release_chorus_2c", ["cho_pd_2c_t1.ogg", "cho_pd_2c_t2.ogg", "cho_pd_2c_t3.ogg", "cho_pd_2c_t4.ogg"]],
		["glasswrights", "ithar", "pd_release_glasswright_2c", ["gla_pd_2c_t1.ogg", "gla_pd_2c_t2.ogg", "gla_pd_2c_t3.ogg", "gla_pd_2c_t4.ogg"]],
		["eclipse", "deathless", "pd_release_eclipse_2c", ["ecl_pd_2c_t1.ogg", "ecl_pd_2c_t2.ogg", "ecl_pd_2c_t3.ogg"]],
	]
	for spec_v in faction_specs:
		var spec: Array = spec_v
		var fac: String = str(spec[0])
		var vkey: String = str(spec[1])
		var clip_set: String = str(spec[2])
		var files: Array = spec[3]
		var stem: String = FactionIds.stem(fac)
		if not vkey.is_empty():
			var vd: Dictionary = pd_variants.get(vkey, {})
			var vlayers: Array = vd.get("layers", [])
			var vl: Dictionary = vlayers[0] if vlayers.size() == 1 and vlayers[0] is Dictionary else {}
			_ok(pd_variants.has(vkey) and bool(vd.get("replace", false)) and not vd.has("synth")
				and vlayers.size() == 1 and str(vl.get("s", "")) == clip_set
				and is_equal_approx(float(vl.get("g", -1.0)), 1.0) and is_equal_approx(float(vl.get("r", -1.0)), 1.0)
				and is_equal_approx(float(vl.get("d", -1.0)), 0.0) and vl.has("pj") and vl.get("pj") == null,
				"5336 pd_spark_release:%s replaces base cleanly with %s" % [vkey, clip_set])
		var takes: Array = s.clips.get(clip_set, [])
		_ok(takes.size() == files.size(), "5336 %s loads all %d takes (%d)" % [clip_set, files.size(), takes.size()])
		var mono_ok := true
		var layers_ok := true
		for i in files.size():
			var path := "res://audio/clips/" + str(files[i])
			var raw := FileAccess.get_file_as_bytes(path)
			var hdr_off := 27 + int(raw[26]) if raw.size() >= 28 else -1
			var is_mono := hdr_off >= 28 and raw.size() >= hdr_off + 30 and int(raw[hdr_off + 11]) == 1
			var st := Sfx._load(path)
			if not is_mono or st == null or st.get_length() <= 0.0:
				mono_ok = false
			var resolved: Array = s._layers("pd_spark_release", cue, stem, i)
			if resolved.size() != 1 or (resolved[0] as Dictionary).get("st") != st \
					or not is_equal_approx(float((resolved[0] as Dictionary).get("pj", -1.0)), 0.05):
				layers_ok = false
		_ok(mono_ok, "5336 all %d %s clips are valid mono Ogg Vorbis streams" % [files.size(), clip_set])
		_ok(layers_ok, "5336 pd_spark_release:%s resolves each take exclusively from %s with spj=0.05" % [stem, clip_set])
		s.stop_all()
		heard.clear()
		s.play("pd_spark_release", {"pos": Vector3.ZERO, "gap_key": "pd_" + fac, "variant": fac})
		var voices: Array = s.by_cue.get("pd_spark_release", [])
		var v_players: Array = (voices[0] as Dictionary).get("players", []) if voices.size() == 1 else []
		_ok(heard == ["pd_spark_release"] and v_players.size() == 1 and takes.has(v_players[0].stream),
			"5336 live play pd_spark_release for %s starts 1 voice from %s" % [fac, clip_set])
		s.stop_all()
		heard.clear()
	var sun_takes: Array = s.clips.get("wep_sunward_pd", [])
	for sun_opts_v in [{"pos": Vector3.ZERO, "gap_key": "sun_base"}, {"pos": Vector3.ZERO, "gap_key": "sun_stem", "variant": "voidsworn"}]:
		var sun_opts: Dictionary = sun_opts_v
		s.stop_all()
		heard.clear()
		s.play("pd_spark_release", sun_opts)
		var sun_voices: Array = s.by_cue.get("pd_spark_release", [])
		var sun_players: Array = (sun_voices[0] as Dictionary).get("players", []) if sun_voices.size() == 1 else []
		_ok(heard == ["pd_spark_release"] and sun_players.size() == 1 and sun_takes.has(sun_players[0].stream),
			"5336 Sunward pd_spark_release fallback plays wep_sunward_pd (%s)" % str(sun_opts.get("variant", "<base>")))
	_ok((s.clips.get("evt_torp_intercept_f2", []) as Array).size() == 1
		and str((s.cues["evt_torp_intercept"]["layers"][0] as Dictionary).get("s", "")) == "evt_torp_intercept_f2"
		and str((s.cues["gun_flak"]["variants"]["voidsworn.flak"]["layers"][0] as Dictionary).get("s", "")) == "wep_flak_airburst",
		"5329 evt_torp_intercept and active gun_flak stay untouched")
	s.stop_all()
	heard.clear()
	s.play("pd_spark_release", {"pos": Vector3.ZERO, "gap_key": "esc1", "variant": "meridian"})
	s.play("pd_spark_release", {"pos": Vector3.ZERO, "gap_key": "esc1", "variant": "meridian"})
	_ok(heard == ["pd_spark_release"] and (s._pend.get("pd_spark_release|esc1", []) as Array).is_empty(),
		"5329 same-defender congestion drops cleanly under defer=0 (%s)" % str(heard))
	s.play("pd_spark_release", {"pos": Vector3(10.0, 0.0, 0.0), "gap_key": "esc2", "variant": "eclipse"})
	_ok(heard.size() == 2 and (s.by_cue.get("pd_spark_release", []) as Array).size() == 2,
		"5329 second distinct defender plays concurrently via its own gap_key (%d)" % heard.size())
	s.play("pd_spark_release", {"pos": Vector3(20.0, 0.0, 0.0), "gap_key": "esc3", "variant": "chorus"})
	_ok((s.by_cue.get("pd_spark_release", []) as Array).size() <= 2, "5329 pd_spark_release respects max=2 voice cap")
	s.stop_all()
	heard.clear()


func _move_audio_2465(s: Sfx, api: API) -> void:
	var b := QuietBattle.new()
	root.add_child(b)
	b.sfx = s
	b.board = Board.new()
	b.add_child(b.board)
	b.PACE = api.R.PACE
	var roster := {}
	for tpl in api.R.HULLS:
		var hull: Dictionary = api.R.HULLS[tpl]
		var fac := str(hull.get("fac", "sunward"))
		roster[fac + "/" + str(hull.cls)] = hull
	for fac in api.R.FACTIONS:
		roster[fac + "/Squadron"] = api.R.HULLS.fighter
	print("2465 testing move audio for ", ", ".join(roster.keys()))
	for key: String in roster:
		var fac := key.get_slice("/", 0)
		var h: Dictionary = roster[key]
		var modes := ["cinematic", "brisk", "segments"] if key == "voidsworn/Frigate" else ["cinematic"]
		for mode in modes:
			b.movement = mode
			var u := {"id": "move", "fac": fac, "cls": h.cls, "size": h.size,
				"side": "player", "squadron": h.has("sq"), "q": 0, "r": 0, "facing": 0}
			var sv := ShipView.new()
			b.board.add_child(sv)
			sv.set_process(false)
			sv.u = u
			sv.fac = fac
			sv.hull = Node3D.new()
			sv.add_child(sv.hull)
			sv.ring = MeshInstance3D.new()
			sv.add_child(sv.ring)
			b.views[u.id] = sv
			b.VU[u.id] = u
			var cases := {
				"burn": [{"q": 1, "r": 0, "f": 0}, {"q": 2, "r": 0, "f": 0}],
				"slide": [{"q": 0, "r": 1, "f": 0, "slip": true}],
				"turn": [{"q": 0, "r": 0, "f": 1, "rot": true}],
			}
			for kind in cases:
				s.stop_all()
				sv.snap_to(b.board.hex_world(0, 0), ShipView.yaw_of(0))
				b._play_move(u.id, cases[kind], false)
				var label := "%s %s %s" % [key, mode, kind]
				var voices: Array = s.by_cue.get("engine", [])
				var puffs: Array = s.by_cue.get("puff", [])
				if kind == "burn":
					var player: AudioStreamPlayer3D = voices[0].players[0] if not voices.is_empty() else null
					_ok(sv.burning() and player != null and player.playing and player.stream.loop, label + " plays a real engine loop")
					_ok(puffs.is_empty(), label + " does not play a maneuvering puff")
					if player != null:
						var start := player.global_position
						for i in 120:
							sv._step_motion(1.0 / 60.0)
							if not sv.visual_position().is_equal_approx(start):
								break
						await _frames(2)
						_ok(player.playing and player.global_position.is_equal_approx(sv.visual_position()), label + " follows the hull")
						_ok(not player.global_position.is_equal_approx(start), label + " moves the emitter")
				else:
					_ok(sv.burning() and voices.is_empty(), label + " maneuvers with no drive loop")
					_ok(puffs.size() == 1 and puffs[0].pos.is_equal_approx(sv.visual_position()), label + " plays one puff at the hull")
				for i in 300:
					if not sv.burning():
						break
					sv._step_motion(1.0 / 60.0)
				await _frames(2)
				_ok(not sv.burning() and (s.by_cue.get("engine", []) as Array).is_empty(), label + " ends with no drive loop")
			sv.free()
	b.free()
	s.stop_all()
	var wing := Node3D.new()
	root.add_child(wing)
	s.move_engine("wing_one", wing.get_position, "sunward", 0.34, false, true)
	s.move_engine("wing_two", wing.get_position, "chorus", 0.34, false, true)
	_ok((s.by_cue.get("engine", []) as Array).size() == 2, "two wings starting together both get a loop")
	s.stop_tag("wing_one", false)
	_ok((s.by_cue.get("engine", []) as Array).size() == 1, "ending one wing move leaves the other voice playing")
	s.stop_all()
	for fac in api.R.FACTIONS:
		s.move_engine("a", wing.get_position, fac, 0.34, false, true)
		s.move_engine("b", wing.get_position, fac, 0.34, false, true)
		var pair: Array = s.by_cue.get("engine", [])
		var set: String = s.cues.engine.variants["craft." + FactionIds.stem(fac)].layers[0].s
		var takes: Array = s.clips[set]
		var loops: Array = takes.map(func(st): return s._loop_copies.get(st))
		_ok(pair.size() == 2 and pair.all(func(v): return v.players[0].stream in loops)
			and (takes.size() == 1 or pair[0].players[0].stream != pair[1].players[0].stream),
			fac + " uses its approved craft loop and alternates when it has more than one take")
		s.stop_all()
	s.move_engine("fallback_a", wing.get_position, "", 0.6, false)
	s.move_engine("fallback_b", wing.get_position, "", 0.6, false)
	var fallback: Array = s.by_cue.get("engine", [])
	_ok(fallback.size() == 2 and fallback[0].players[0].stream == fallback[1].players[0].stream,
		"unlisted engines keep the recorded loop without switching to the old pack")
	s.stop_all()
	# Fill the same pool used by real volleys, with the engine already running.
	# Then start a second drive during saturation to cover both directions.
	s.move_engine("pre_salvo", wing.get_position, "sunward", 0.34, false)
	var first: Dictionary = s.by_cue.engine[0]
	for name in s.cues:
		if name != "engine":
			s.play(name, {"pos": Vector3.ZERO})
		if s.active.size() == s.max_voices:
			break
	_ok(s.active.size() == s.max_voices and s.active.all(func(v): return v.name != "engine"),
		"one-shots fill all %d slots without counting the running engine" % s.max_voices)
	s.move_engine("during_salvo", wing.get_position, "chorus", 0.34, false)
	var running: Array = s.by_cue.get("engine", [])
	_ok(running.size() == 2 and running.has(first) and running.all(func(v): return v.players[0].playing),
		"weapon pressure neither steals nor refuses the two moving engines")
	_ok(s.active.size() == s.max_voices and s.active.all(func(v): return v.name != "engine"), "engines do not take one-shot slots")
	var engine_bus := AudioServer.get_bus_index("engines")
	var battle_bus := AudioServer.get_bus_index("battle_sfx")
	_ok(engine_bus >= 0 and AudioServer.get_bus_send(engine_bus) == &"battle_sfx"
		and running.all(func(v): return v.players[0].bus == &"engines"), "moving engines keep their own voices and share battle ducking")
	if engine_bus >= 0:
		var engine_db := AudioServer.get_bus_volume_db(engine_bus)
		var battle_db := AudioServer.get_bus_volume_db(battle_bus)
		s.mix_duck(-10.0, 1.0)
		await _settle()
		_ok(AudioServer.get_bus_volume_db(battle_bus) < battle_db
			and is_equal_approx(AudioServer.get_bus_volume_db(engine_bus), engine_db)
			and running.all(func(v): return v.players[0].playing), "hit ducking lowers engines via the parent without stopping them")
		s.set_effects_volume(0.0)
		_ok(AudioServer.is_bus_mute(battle_bus), "Effects still mutes engines via the parent bus")
		s.set_effects_volume(1.0)
		_ok(not AudioServer.is_bus_mute(battle_bus), "Effects restores engines via the parent bus")
	for i in 24:
		s.move_engine("cap_%d" % i, wing.get_position, "sunward", 0.34, false)
	_ok((s.by_cue.get("engine", []) as Array).size() == 24, "engine overlap stops at its own 24-voice cap")
	wing.free()
	await _frames(2)
	_ok((s.by_cue.get("engine", []) as Array).is_empty(), "a freed ship cannot leave a looping voice behind")
	s.stop_all()
	print("2465 engine movement checked %d faction/class pairs, plus brisk and segments" % roster.size())


func _weapon_mix_2465(s: Sfx) -> void:
	var routes := 0
	for name in s.cues:
		var cue: Dictionary = s.cues[name]
		var mix: Dictionary = cue.get("take_gain_db", {})
		for variant in mix:
			var band := WeaponMix.reference_band(name, variant)
			var shape := WeaponMix.profile(name, band)
			var extra := 1 if float(shape.body) > 0.0 else 0
			var profile = mix[variant][str(band)]
			var body_set := WeaponMix.body_set(name, variant, "")
			var trims: Array = profile[body_set] if extra == 1 else profile
			var key := "%s:mix:%s" % [name, variant]
			_ok(trims.size() >= 4, key + " has at least four takes")
			var takes := []
			for take in trims.size():
				var layers := s._layers(name, cue, variant, take)
				var identity := layers.map(func(layer): return [layer.st, layer.r])
				_ok(not layers.is_empty() and not takes.has(identity), "%s take %d loads a distinct sound" % [key, take])
				takes.append(identity)
			for i in 10:
				var previous: int = s.rr.get(key, -1)
				var played := s._mixed_layers(name, cue, variant)
				var take: int = s.rr[key]
				var dry := s._layers(name, cue, variant, take)
				_ok(take != previous and not dry.is_empty() and played.size() == dry.size() + extra, key + " uses a different calibrated take")
				for j in dry.size():
					_ok(played[j].st == dry[j].st and is_equal_approx(played[j].r, dry[j].r)
						and is_equal_approx(played[j].g, dry[j].g * db_to_linear(trims[take])), key + " applies the measured gain to the chosen take")
				if extra == 1 and played.size() > dry.size():
					_ok(played[-1].span == shape.duration, key + " applies the weighted low body window")
			routes += 1
	_ok(routes > 0, "weapon mix takes reached runtime")
	if routes > 0:
		s.stop_all()
		s.play("hit")
		var taken: int = s.rr["hit:mix:"]
		s.stop_all()
		s.stop_tag("cancelled_hit")
		s.play("hit", {"tag": "cancelled_hit"})
		_ok(s.rr["hit:mix:"] == taken, "a refused hit does not consume a take")
		s.stop_all()
		s.play("hit")
		_ok(s.rr["hit:mix:"] != taken, "the next audible hit uses a different take")
		s.stop_all()
	var seen := {}
	var sample := func(n: String, o: Dictionary) -> void: seen[n] = o.get("weight", 0.0)
	s.cue_started.connect(sample)
	var now := func(_t: float, f: Callable) -> void: f.call()
	s.lance(false, "eclipse", null, 0.0, now, [], "doom")
	s.lance(false, "sunward", null, 0.0, now, [], "lance")
	_ok(seen.get("lance_dark") == Weight.fire("doom") and seen.get("lance") == Weight.fire("lance"),
		"weapon fire passes its own rules weight")
	var b := QuietBattle.new()
	b._fatal_hit_stamps[43] = true
	_ok(b._sound_hit_tier({"hit_stamp": 42, "hull": 1}) == Weight.Severity.SOLID, "earlier hits on a dying hull stay solid")
	var fatal := b._sound_hit_tier({"hit_stamp": 43, "hull": 1})
	_ok(fatal == Weight.Severity.KILL, "the stamped fatal shot uses kill weight")
	b.free()
	s.impact("lance", "eclipse", null, fatal, now, "sunward", "lance")
	var killing_force := Weight.hit(Weight.fire("lance"), Weight.Severity.KILL)
	_ok(seen.get("hit_obsidian") == killing_force,
		"a fatal contact keeps the target material at the killing shot's weight")
	var voice: Dictionary = s.by_cue.get("hit_obsidian", [{}])[0]
	var fades: Array = voice.get("layer_fade_at", [])
	var profile := WeaponMix.profile("hit_obsidian", Weight.band(killing_force))
	_ok(not fades.is_empty() and is_equal_approx(float(fades[-1]) - float(voice.start),
		WeaponMix.BODY_DELAY + float(profile.duration) - WeaponMix.BODY_FADE),
		"a shared material cue schedules the killing shot's low tail, not the base profile")
	s.cue_started.disconnect(sample)
	s.stop_all()
	print("2465 runtime weapon mix checked %d routes" % routes)


# Issue 4275: positional 3D players handle distance in sfx.gd, so Godot's default 5 kHz attenuation filter must stay off.
func _positional_filter_4275(s: Sfx) -> void:
	s.stop_all()
	for spec in [
		["gun_shell", {"pos": Vector3(12.0, 0.0, 0.0)}],
		["hit", {"pos": Vector3(-12.0, 0.0, 0.0)}],
		["boom_l", {"pos": Vector3(0.0, 0.0, 12.0), "death": true, "variant": "glasswrights"}],
	]:
		s.play(spec[0], spec[1])
	var players_3d: Array = []
	for v in s.active:
		for p in v.players:
			if p is AudioStreamPlayer3D:
				players_3d.append(p)
	_ok(players_3d.size() >= 3, "4275 positional cues spawn AudioStreamPlayer3D voices (%d)" % players_3d.size())
	_ok(players_3d.all(func(p: AudioStreamPlayer3D) -> bool:
		return p.attenuation_model == AudioStreamPlayer3D.ATTENUATION_DISABLED and is_zero_approx(p.attenuation_filter_db)),
		"4275 positional 3D players disable attenuation_filter_db (0.0 dB, no 5 kHz muffle)")
	s.stop_all()
	heard.clear()


# Issue 4281 (Audit PR 3B): burning/tick cues once per ship per batch, 0.25 s / 0.35 s engine loop fades,
# Nova boom_l + bass_drop with caster faction variant and no wreck groan, and quiet() keeping ui unattenuated.
func _battle_audio_polish_4281(s: Sfx) -> void:
	# 1. EVENT_CUES + burning/tick once per ship per batch across fire/burning, acid, storm, and tidal.
	_ok(QuietBattle.event_cue({"t": "burning"}) == ["burn_tick", 0.3, 1.0],
		"4281 burning maps to burn_tick at 0.3 gain")
	_ok(QuietBattle.event_cue({"t": "tick", "kind": "fire"}) == ["burn_tick", 0.3, 1.0],
		"4281 fire tick maps to burn_tick at 0.3 gain")
	_ok(QuietBattle.event_cue({"t": "tick", "kind": "acid"}) == ["acid_sizzle", 0.5, 1.0],
		"4281 acid tick maps to acid_sizzle at 0.5 gain")
	_ok(QuietBattle.event_cue({"t": "tick", "kind": "storm"}) == ["hit_ion", 0.45, 1.0],
		"4281 ion storm tick maps to hit_ion at 0.45 gain")
	var tidal_cue: Array = QuietBattle.event_cue({"t": "tick", "kind": "tidal"})
	_ok(tidal_cue.size() == 3 and str(tidal_cue[0]) == "burn_tick" and float(tidal_cue[1]) <= 0.35 and float(tidal_cue[2]) < 1.0,
		"4281 tidal tick maps to low-pitched burn_tick (%s)" % str(tidal_cue))

	var b := PolishBattle.new()
	b.sfx = s
	b.board = Board.new()
	b.add_child(b.board)
	root.add_child(b)
	for spec in [["p1", "chorus", Vector3(0.0, 0.0, 0.0)], ["p2", "glasswrights", Vector3(20.0, 0.0, 0.0)]]:
		var sv := ShipView.new()
		sv.set_process(false)
		sv.position = spec[2]
		sv.hull = Node3D.new()
		sv.add_child(sv.hull)
		sv.ring = MeshInstance3D.new()
		sv.add_child(sv.ring)
		b.board.add_child(sv)
		b.views[spec[0]] = sv
		b.VU[spec[0]] = {"id": spec[0], "fac": spec[1], "side": "player", "name": spec[0],
			"hp": 40, "maxHp": 40, "sh": [0, 0, 0, 0], "shp": 0, "q": 0, "r": 0, "facing": 0}
		b.disp[spec[0]] = {"hp": 40.0, "sh": [0, 0, 0, 0], "shp": 0.0}

	var log_events: Array = []
	var spy := func(n: String, o: Dictionary) -> void:
		var c_pri: int = int((s.cues[n] as Dictionary).get("pri", 0)) if s.cues.has(n) else 0
		var vs: Array = s.by_cue.get(n, []) as Array
		var lv: Dictionary = (vs[-1] as Dictionary) if not vs.is_empty() else {}
		var st_t: float = float(lv.get("start", 0.0))
		log_events.append({"cue": n, "gain": float(o.get("gain", 1.0)), "rate": float(o.get("rate", 1.0)),
			"variant": str(o.get("variant", "")), "pri": int(o.get("pri", c_pri)),
			"has_dur": o.has("duration"), "duration": float(o.get("duration", -1.0)),
			"fade_dt": float(lv.get("fade_at", INF)) - st_t, "end_dt": float(lv.get("end", 0.0)) - st_t})
	s.cue_started.connect(spy)

	# Burning deduplicates once per ship per batch (including when status_apply fire follows).
	s.stop_all()
	s.last.clear()
	log_events.clear()
	b._reset_batch_callouts()
	await b._play_event({"t": "burning", "unit": "p1"})
	s.last.clear()
	await b._play_event({"t": "burning", "unit": "p1"})
	s.last.clear()
	await b._play_event({"t": "status_apply", "unit": "p1", "kind": "fire"})
	s.last.clear()
	await b._play_event({"t": "burning", "unit": "p2"})
	var burn_hits := log_events.filter(func(x): return x["cue"] == "burn_tick" and is_equal_approx(x["gain"], 0.3))
	_ok(burn_hits.size() == 2,
		"4281 burning plays burn_tick (0.3) once per ship per batch even with duplicate burning/status_apply (%d)" % burn_hits.size())

	# Tick damage plays once per ship per hazard kind per batch across fire, acid, storm, and tidal.
	s.stop_all()
	s.last.clear()
	log_events.clear()
	b._reset_batch_callouts()
	for kind in ["fire", "fire", "acid", "acid", "storm", "storm", "tidal", "tidal"]:
		s.last.clear()
		await b._play_event({"t": "tick", "unit": "p1", "kind": kind, "hull": 4 if kind != "storm" else 0})
	var fire_ticks := log_events.filter(func(x): return x["cue"] == "burn_tick" and is_equal_approx(x["gain"], 0.3) and is_equal_approx(x["rate"], 1.0))
	var acid_ticks := log_events.filter(func(x): return x["cue"] == "acid_sizzle" and is_equal_approx(x["gain"], 0.5))
	var storm_ticks := log_events.filter(func(x): return x["cue"] == "hit_ion" and is_equal_approx(x["gain"], 0.45))
	var tidal_ticks := log_events.filter(func(x): return x["cue"] == "burn_tick" and x["rate"] < 1.0)
	_ok(fire_ticks.size() == 1 and acid_ticks.size() == 1 and storm_ticks.size() == 1 and tidal_ticks.size() == 1,
		"4281 tick plays each hazard cue once per ship per batch (fire=%d acid=%d storm=%d tidal=%d)" % [
			fire_ticks.size(), acid_ticks.size(), storm_ticks.size(), tidal_ticks.size()])

	# New batch resets deduplication so next turn's tick sounds again.
	s.last.clear()
	log_events.clear()
	b._reset_batch_callouts()
	await b._play_event({"t": "tick", "unit": "p1", "kind": "acid", "hull": 4})
	_ok(log_events.filter(func(x): return x["cue"] == "acid_sizzle").size() == 1,
		"4281 a new batch plays the ship's tick cue again")

	# Two independent ships taking acid damage ~117 ms apart WITHOUT clearing s.last both play acid_sizzle,
	# while voice caps remain enforced and a rapid same-ship repeat still respects its own 0.45 s gap.
	s.stop_all()
	log_events.clear()
	b._reset_batch_callouts()
	await b._play_event({"t": "tick", "unit": "p1", "kind": "acid", "hull": 4})
	await create_timer(0.117).timeout
	await b._play_event({"t": "tick", "unit": "p2", "kind": "acid", "hull": 4})
	var two_ship_acid := log_events.filter(func(x): return x["cue"] == "acid_sizzle")
	_ok(two_ship_acid.size() == 2 and (s.by_cue.get("acid_sizzle", []) as Array).size() <= int(s.cues["acid_sizzle"]["max"]),
		"4281 two ships taking acid ticks 117 ms apart without clearing s.last both play acid_sizzle (%d)" % two_ship_acid.size())
	b._reset_batch_callouts()
	await b._play_event({"t": "tick", "unit": "p1", "kind": "acid", "hull": 4})
	_ok(log_events.filter(func(x): return x["cue"] == "acid_sizzle").size() == 2,
		"4281 rapid same-ship acid repeat still respects its own 0.45 s cooldown")

	# Unified burning + fire tick audio dedupe across both orders (standalone and grouped) while keeping floats/HP independent.
	# Wait 0.3 s before counting so any deferred burn_tick duplicate (60 to 96 ms gap) would fire and fail the check.
	# Order A: standalone burning -> fire tick.
	s.stop_all()
	log_events.clear()
	b.floats_seen.clear()
	b.disp["p1"]["hp"] = 40.0
	b._reset_batch_callouts()
	await b._play_event({"t": "burning", "unit": "p1"})
	await b._play_event({"t": "tick", "unit": "p1", "kind": "fire", "hull": 6})
	await create_timer(0.3).timeout
	_ok(log_events.filter(func(x): return x["cue"] == "burn_tick").size() == 1
		and is_equal_approx(float(b.disp["p1"]["hp"]), 34.0)
		and b.floats_seen.any(func(f): return f[0] == "p1" and f[1] == "Fire on deck")
		and b.floats_seen.any(func(f): return f[0] == "p1" and f[1].begins_with("Fire ")),
		"4281 burning then fire tick in one batch plays one burn_tick while keeping damage and both floats")

	# Order B: fire tick -> standalone burning.
	s.stop_all()
	log_events.clear()
	b.floats_seen.clear()
	b.disp["p1"]["hp"] = 40.0
	b._reset_batch_callouts()
	await b._play_event({"t": "tick", "unit": "p1", "kind": "fire", "hull": 6})
	await b._play_event({"t": "burning", "unit": "p1"})
	await create_timer(0.3).timeout
	_ok(log_events.filter(func(x): return x["cue"] == "burn_tick").size() == 1
		and is_equal_approx(float(b.disp["p1"]["hp"]), 34.0)
		and b.floats_seen.any(func(f): return f[0] == "p1" and f[1] == "Fire on deck")
		and b.floats_seen.any(func(f): return f[0] == "p1" and f[1].begins_with("Fire ")),
		"4281 fire tick then burning in one batch plays one burn_tick while keeping damage and both floats")

	# Order C & D: real battle.gd _play_fire grouped burning <-> fire tick in the same batch.
	var gfx_stub := PolishGfxStub.new()
	b.add_child(gfx_stub)
	b.bot = true
	b.cine = "off"
	b.PACE = {"volley": 1.0}
	b.gfx = gfx_stub
	for grouped_first in [true, false]:
		s.stop_all()
		log_events.clear()
		b.floats_seen.clear()
		b.disp["p1"]["hp"] = 40.0
		var fire_ev := {"t": "fire", "unit": "p2", "target": "p1", "kind": "battery", "weapon_id": "battery", "name": "Test", "shots": [], "quad": 0}
		var evs := [fire_ev, {"t": "burning", "unit": "p1"}, {"t": "tick", "unit": "p1", "kind": "fire", "hull": 5}] if grouped_first else [{"t": "tick", "unit": "p1", "kind": "fire", "hull": 5}, fire_ev, {"t": "burning", "unit": "p1"}]
		await b._play_batch({"events": evs, "view": {"units": []}})
		await create_timer(0.3).timeout
		_ok(log_events.filter(func(x): return x["cue"] == "burn_tick").size() == 1
			and is_equal_approx(float(b.disp["p1"]["hp"]), 35.0)
			and b.floats_seen.any(func(f): return f[0] == "p1" and f[1] == "Fire on deck"),
			"4281 grouped burning and fire tick in one batch share audio dedupe (grouped_first=%s)" % grouped_first)
	b.gfx = null
	gfx_stub.free()

	# Safe tick access with omitted kind and normalized label for kind == "burning".
	s.stop_all()
	log_events.clear()
	b.floats_seen.clear()
	b._reset_batch_callouts()
	await b._play_event({"t": "tick", "unit": "p1", "hull": 3})
	_ok(log_events.filter(func(x): return x["cue"] == "burn_tick").size() == 1,
		"4281 tick with omitted kind does not error and plays fallback burn_tick")
	s.stop_all()
	log_events.clear()
	b.floats_seen.clear()
	b._reset_batch_callouts()
	await b._play_event({"t": "tick", "unit": "p1", "kind": "burning", "hull": 5})
	_ok(log_events.filter(func(x): return x["cue"] == "burn_tick").size() == 1
		and b.floats_seen.any(func(f): return f[0] == "p1" and f[1].begins_with("Fire ")),
		"4281 tick with kind=burning uses normalized Fire label and plays burn_tick")

	# 3. Nova audio truth: boom_l + bass_drop using caster's faction variant and NO wreck groan.
	for spec in [["p1", "chorus", "death_chorus_rupture"], ["p2", "ithar", "boom_l_ithar_j1"]]:
		s.stop_all()
		s.last.clear()
		log_events.clear()
		await b._play_event({"t": "ability", "unit": spec[0], "ab": "nova", "hex": {"q": 1, "r": 0}})
		var booms := log_events.filter(func(x): return x["cue"] == "boom_l")
		var drops := log_events.filter(func(x): return x["cue"] == "bass_drop")
		var wrecks := log_events.filter(func(x): return x["cue"] == "wreck")
		var boom_voices: Array = s.by_cue.get("boom_l", [])
		var expected_streams: Array = s.clips.get(spec[2], [])
		var used_fac_stream := not boom_voices.is_empty() and (boom_voices[0]["players"] as Array).any(func(p): return p.stream in expected_streams)
		_ok(booms.size() == 1 and booms[0]["variant"] == spec[1] and used_fac_stream,
			"4281 nova plays boom_l with caster faction variant %s (%s)" % [spec[1], str(booms)])
		_ok(drops.size() == 1, "4281 nova plays bass_drop directly (%d)" % drops.size())
		_ok(wrecks.is_empty() and (s._pend.get("wreck", []) as Array).is_empty() and (s.by_cue.get("wreck", []) as Array).is_empty(),
			"4281 nova schedules and plays zero wreck cue over empty space")

	await _daybreak_3beat_5244(s, b, log_events)
	s.cue_started.disconnect(spy)
	b.free()

	# 2. Smooth engine fade: 0.25 s attack / 0.35 s release for engine loop tags only; non-engine loops stay 40 ms / 60 ms.
	_ok(is_equal_approx(Sfx.ENGINE_ATTACK_S, 0.25) and is_equal_approx(Sfx.ENGINE_RELEASE_S, 0.35),
		"4281 engine attack/release constants are 0.25 s / 0.35 s")
	s.stop_all()
	var anchor := func() -> Vector3: return Vector3.ZERO
	s.move_engine("eng_fade_4281", anchor, "sunward", 0.75, false)
	var eng_voice: Dictionary = (s.by_cue.get("engine", []) as Array)[0]
	var eng_p: AudioStreamPlayer3D = eng_voice["players"][0]
	var eng_target_db := linear_to_db(float(eng_voice["base"][0]))
	var eng_start_db := eng_p.volume_db
	await create_timer(0.10).timeout
	_ok(is_instance_valid(eng_p) and eng_p.volume_db > eng_start_db + 1.0 and eng_p.volume_db < eng_target_db - 1.0,
		"4281 engine attack is still smoothly ramping at 100 ms (%.2f dB between %.2f and %.2f)" % [eng_p.volume_db, eng_start_db, eng_target_db])
	await create_timer(0.22).timeout
	_ok(is_instance_valid(eng_p) and is_equal_approx(eng_p.volume_db, eng_target_db),
		"4281 engine attack settles at target gain by 320 ms (%.2f vs %.2f)" % [eng_p.volume_db, eng_target_db])
	s.stop_tag("eng_fade_4281", false)
	await create_timer(0.14).timeout
	_ok(is_instance_valid(eng_p) and eng_p.playing and eng_p.volume_db < eng_target_db - 1.0 and eng_p.volume_db > -59.0,
		"4281 engine release is still fading out smoothly at 140 ms (%.2f dB)" % (eng_p.volume_db if is_instance_valid(eng_p) else -999.0))
	await create_timer(0.28).timeout
	_ok(not is_instance_valid(eng_p), "4281 engine release retires player after 0.35 s")

	# Looped death_bed keeps 40 ms attack and uses lengthened 0.35 s steal fade (issue 5030).
	_ok(is_equal_approx(Sfx.DEATH_BED_STEAL_FADE_S, 0.35) and is_equal_approx(Sfx.STEAL_FADE_S, 0.06),
		"5030 death_bed steal fade is 0.35 s while one-shot steal fade stays 0.06 s")
	s.play("death_bed", {"pos": Vector3.ZERO, "anchor": anchor, "tag": "bed_fade_4281", "death": true})
	var bed_voice: Dictionary = (s.by_cue.get("death_bed", []) as Array)[0]
	var bed_p: AudioStreamPlayer3D = bed_voice["players"][0]
	var bed_target_db := linear_to_db(float(bed_voice["base"][0]))
	await create_timer(0.10).timeout
	_ok(is_instance_valid(bed_p) and is_equal_approx(bed_p.volume_db, bed_target_db),
		"4281 non-engine anchored loop keeps 40 ms attack (%.2f vs %.2f)" % [bed_p.volume_db, bed_target_db])
	s.stop_tag("bed_fade_4281", false)
	await create_timer(0.14).timeout
	_ok(is_instance_valid(bed_p) and bed_p.playing and bed_p.volume_db < bed_target_db - 1.0 and bed_p.volume_db > -59.0,
		"5030 death_bed steal fade stays active mid-release at 140 ms (%.2f dB)" % (bed_p.volume_db if is_instance_valid(bed_p) else -999.0))
	await create_timer(0.28).timeout
	_ok(not is_instance_valid(bed_p), "5030 death_bed steal fade retires player after 0.35 s")

	# Non-engine, non-death_bed anchored cue keeps fast 40 ms attack / 60 ms release.
	s.play("hulk_vent", {"pos": Vector3.ZERO, "anchor": anchor, "tag": "vent_fade_4281", "death": true})
	var vent_voice: Dictionary = (s.by_cue.get("hulk_vent", []) as Array)[0]
	var vent_p: AudioStreamPlayer3D = vent_voice["players"][0]
	var vent_target_db := linear_to_db(float(vent_voice["base"][0]))
	await create_timer(0.10).timeout
	_ok(is_instance_valid(vent_p) and is_equal_approx(vent_p.volume_db, vent_target_db),
		"4281 non-engine non-bed anchored cue keeps 40 ms attack (%.2f vs %.2f)" % [vent_p.volume_db, vent_target_db])
	s.stop_tag("vent_fade_4281", false)
	await create_timer(0.12).timeout
	_ok(not is_instance_valid(vent_p), "4281 non-engine non-bed cue keeps 60 ms release")

	# 4. Keep UI clicks audible during capital deaths: quiet() ducks battle_sfx + death + music_duck, leaving sfx + ui untouched.
	s.stop_all()
	s.set_on(true)
	s.set_volume(0.8)
	s.set_effects_volume(1.0)
	s.set_tactical_volume(1.0)
	await _settle()
	var sfx_idx := AudioServer.get_bus_index("sfx")
	var battle_idx := AudioServer.get_bus_index("battle_sfx")
	var death_idx := AudioServer.get_bus_index("death")
	var ui_idx := AudioServer.get_bus_index("ui")
	var music_idx := AudioServer.get_bus_index("music_duck")
	var sfx_base := AudioServer.get_bus_volume_db(sfx_idx)
	var battle_base := AudioServer.get_bus_volume_db(battle_idx)
	var death_base := AudioServer.get_bus_volume_db(death_idx)
	var ui_base := AudioServer.get_bus_volume_db(ui_idx)
	s.quiet(-26.0, 0.5)
	await _settle()
	_ok(is_equal_approx(AudioServer.get_bus_volume_db(battle_idx), battle_base - 26.0),
		"4281 quiet() ducks battle_sfx by 26 dB")
	_ok(is_equal_approx(AudioServer.get_bus_volume_db(death_idx), death_base - 26.0),
		"4281 quiet() ducks death bus by 26 dB")
	_ok(is_equal_approx(AudioServer.get_bus_volume_db(music_idx), -26.0),
		"4281 quiet() ducks music_duck by 26 dB")
	_ok(is_equal_approx(AudioServer.get_bus_volume_db(sfx_idx), sfx_base)
		and is_equal_approx(AudioServer.get_bus_volume_db(ui_idx), ui_base)
		and is_zero_approx(AudioServer.get_bus_volume_db(ui_idx)),
		"4281 quiet() leaves sfx and ui buses unattenuated (sfx=%.2f vs %.2f, ui=%.2f dB)" % [
			AudioServer.get_bus_volume_db(sfx_idx), sfx_base, AudioServer.get_bus_volume_db(ui_idx)])
	s.stop_all()
	heard.clear()


func _cues_named(events: Array, cue: String) -> Array: return events.filter(func(x: Dictionary) -> bool: return str(x["cue"]) == cue)

func _run_nova_5244(s: Sfx, b: PolishBattle, nfx: LaterFxStub, log_events: Array, units: Array, lock: Dictionary, evs: Array, pace: float, t0: float) -> void:
	s.stop_all(); s.last.clear(); log_events.clear(); nfx.queue.clear(); nfx.booked.clear(); nfx.auto_step = true; nfx.now = t0; b.user_speed = pace
	b._sync({"round": 1, "units": units, "locked_blast": lock})
	await b._play_batch({"events": evs, "view": {"round": 1, "units": units, "locked_blast": {}}})

# Issue 5244 (P1-02): Daybreak 3-beat audio (lock click, recoil crack, hit vs confirmed-empty dodge).
func _daybreak_3beat_5244(s: Sfx, b: PolishBattle, log_events: Array) -> void:
	var hud_ear: HudEar = HudEar.new(); root.add_child(hud_ear); b.hud = hud_ear
	b.PACE = {"volley": 1.0, "skip": 0.25, "banner": 0.0, "aiGap": 0.0, "aiEnd": 0.0, "enemy": 0.75, "tail": 0.5, "bigMin": 0.5, "bigRef": 6.0}
	var db_sv: ShipView = ShipView.new(); db_sv.set_process(false); db_sv.position = b.board.hex_world(2, 0); db_sv.cur_yaw = ShipView.yaw_of(0); db_sv.marker_friend = 0
	db_sv.hull = Node3D.new(); db_sv.add_child(db_sv.hull); db_sv.ring = MeshInstance3D.new(); db_sv.add_child(db_sv.ring); b.board.add_child(db_sv); b.views["db"] = db_sv
	for row: Array in [["p1", 0], ["p2", 1]]:
		var sv: ShipView = b.views[str(row[0])]; sv.position = b.board.hex_world(int(row[1]), 0); sv.cur_yaw = ShipView.yaw_of(0); sv.marker_friend = 1
	var mk_u: Callable = func(id: String, fac: String, side: String, q: int, hp: int, sh: int, shp: int) -> Dictionary:
		return {"id": id, "fac": fac, "side": side, "name": id, "hp": hp, "maxHp": hp, "sh": [0, 0, 0, 0], "shMax": sh, "shp": shp, "shieldOff": false, "dead": false, "squadron": false, "q": q, "r": 0, "facing": 0}
	var units: Array = [mk_u.call("p1", "chorus", "player", 0, 40, 20, 0), mk_u.call("p2", "glasswrights", "player", 1, 40, 20, 0), mk_u.call("db", "sunward", "enemy", 2, 120, 40, 40)]
	var lock_a: Dictionary = {"shooter": "db", "center": {"q": 1, "r": 0}, "due_round": 2}; var lock_b: Dictionary = {"shooter": "db", "center": {"q": 0, "r": 0}, "due_round": 2}; var lock_c: Dictionary = {"shooter": "db", "center": {"q": 2, "r": 0}, "due_round": 3}
	var orig_max: int = s.max_voices; var cmd_ev: Dictionary = {"t": "command_warning", "side": "enemy", "id": "barrage", "unit": "db"}
	b._sync({"round": 1, "units": units, "locked_blast": {}})
	# Beat 1: boss_lock pri 3 (< Command 4), volley/pri-4 stress, no delayed sync replay, restore/redraw/skip/cancel/re-aim.
	s.stop_all(); s.max_voices = 4
	for k: int in 4: s.last.clear(); s.play("gun_sq" if k < 3 else "gun_shell", {"pos": Vector3.ZERO})
	log_events.clear()
	await b._play_batch({"events": [cmd_ev], "view": {"round": 1, "units": units, "locked_blast": lock_a}})
	b._sync_batch({"round": 1, "units": units, "locked_blast": lock_a})
	var clicks: Array = _cues_named(log_events, "boss_lock")
	_ok(clicks.size() == 1 and str((clicks[0] as Dictionary)["variant"]) == "voidsworn" and int((clicks[0] as Dictionary)["pri"]) == 3 and int((s.cues["boss_lock"] as Dictionary)["pri"]) == 3 and int((s.cues["ui_module_install"] as Dictionary)["pri"]) == 1 and int((s.cues["ui_alert"] as Dictionary)["pri"]) == 4 and _cues_named(log_events, "ui_alert").size() == 1 and not (s.by_cue.get("ui_alert", []) as Array).is_empty() and _cues_named(log_events, "ui_module_install").is_empty() and _cues_named(log_events, "brace_lock").is_empty(), "5244 boss_lock:voidsworn plays once at pri 3 (< Command 4) under full volley, keeping yard pri 1 and Command intact")
	s.stop_all(); s.max_voices = 4
	for k: int in 4: s.last.clear(); s.play("boom_l", {"pos": Vector3.ZERO})
	log_events.clear()
	await b._play_batch({"events": [cmd_ev], "view": {"round": 1, "units": units, "locked_blast": lock_b}})
	var drop_ok: bool = _cues_named(log_events, "boss_lock").is_empty() and _cues_named(log_events, "ui_alert").size() == 1 and not (s.by_cue.get("ui_alert", []) as Array).is_empty()
	s.stop_all(); s.max_voices = orig_max; log_events.clear(); b._sync_batch({"round": 1, "units": units, "locked_blast": lock_b})
	_ok(drop_ok and _cues_named(log_events, "boss_lock").is_empty(), "5244 pri 4 pool drops lock without delayed sync replay")
	s.stop_all(); b._blast_lock_sig = ""; log_events.clear(); b._sync({"round": 1, "units": units, "locked_blast": lock_a}); b._sync_batch({"round": 1, "units": units, "locked_blast": lock_a}); b._overlay()
	_ok(_cues_named(log_events, "boss_lock").is_empty(), "5244 restore and redraw suppress lock replay")
	b._retire_blast(); log_events.clear(); b.skip = true
	await b._play_batch({"events": [], "view": {"round": 1, "units": units, "locked_blast": lock_a}})
	b._sync_batch({"round": 1, "units": units, "locked_blast": lock_a}); b._sync_batch({"round": 1, "units": units, "locked_blast": lock_a})
	_ok(_cues_named(log_events, "boss_lock").is_empty(), "5244 skip suppresses boss_lock with no delayed sync replay")
	log_events.clear()
	await b._play_batch({"events": [{"t": "blast_cancel", "unit": "db", "reason": "escort"}], "view": {"round": 1, "units": units, "locked_blast": {}}})
	b._sync_batch({"round": 1, "units": units, "locked_blast": {}}); var cancel_ok: bool = log_events.is_empty()
	await b._play_batch({"events": [], "view": {"round": 2, "units": units, "locked_blast": lock_c}})
	b._sync_batch({"round": 2, "units": units, "locked_blast": lock_c}); b._overlay(); b._sync_batch({"round": 2, "units": units, "locked_blast": lock_c})
	_ok(cancel_ok and _cues_named(log_events, "boss_lock").size() == 1 and _cues_named(log_events, "ui_module_install").is_empty() and _cues_named(log_events, "brace_lock").is_empty(), "5244 cancel is silent and re-aiming a new lock plays boss_lock once")
	# Beats 2 & 3: nova_release recoil + empty dodge vs hull, shield, multi-victim, unrelated hit, unknown, other user, pace, stale.
	var nfx: LaterFxStub = LaterFxStub.new(); b.add_child(nfx); b.gfx = nfx
	var nova_ev: Dictionary = {"t": "ability", "unit": "db", "ab": "nova", "hex": {"q": 1, "r": 0}}
	await _run_nova_5244(s, b, nfx, log_events, units, lock_a, [nova_ev], 1.0, 4.0)
	var ds: Array = _cues_named(log_events, "boom_s"); var dg: Array = _cues_named(log_events, "nova_release"); var dbc: Array = _cues_named(log_events, "boss_charge"); var dv: Array = s.by_cue.get("boom_s", []); var dc: Array = s.clips.get("boom_s_sunward_waveh", [])
	var d_stream: bool = not dv.is_empty() and ((dv[0] as Dictionary)["players"] as Array).any(func(p: Variant) -> bool: return p.stream in dc); var d_dip: float = Sfx._music_db
	_ok(dbc.size() == 1 and str((dbc[0] as Dictionary)["variant"]) == "voidsworn" and int((dbc[0] as Dictionary)["pri"]) == 3 and _cues_named(log_events, "charge").is_empty() and _cues_named(log_events, "gauss_charge").is_empty() and dg.size() == 1 and str((dg[0] as Dictionary)["variant"]) == "voidsworn" and int((dg[0] as Dictionary)["pri"]) == 3 and _cues_named(log_events, "gun_shell").is_empty() and nfx.booked.size() == 1 and is_equal_approx(nfx.booked[0], 4.50) and ds.size() == 1 and str((ds[0] as Dictionary)["variant"]) == "voidsworn" and d_stream and _cues_named(log_events, "boom_l").is_empty() and _cues_named(log_events, "bass_drop").is_empty() and _cues_named(log_events, "wreck").is_empty() and d_dip < 0.0 and d_dip > -5.0, "5244 empty dodge plays boss_charge:voidsworn, one nova_release:voidsworn recoil at +0.50 and Sunward boom_s with smaller dip, no charge/gun_shell/boom_l/bass_drop/wreck")
	for spec: Array in [["hull", [nova_ev, {"t": "hit", "unit": "db", "target": "p1", "weapon": "nova", "hull": 25, "shield": 0}]], ["shield", [nova_ev, {"t": "hit", "unit": "db", "target": "p1", "weapon": "nova", "hull": 0, "shield": 24}]], ["multi", [nova_ev, {"t": "hit", "unit": "db", "target": "p1", "weapon": "nova", "hull": 20, "shield": 0}, {"t": "hit", "unit": "db", "target": "p2", "weapon": "nova", "hull": 15, "shield": 0}]]]:
		await _run_nova_5244(s, b, nfx, log_events, units, lock_a, spec[1] as Array, 1.0, 2.0)
		_ok(_cues_named(log_events, "boss_charge").size() == 1 and _cues_named(log_events, "charge").is_empty() and _cues_named(log_events, "nova_release").size() == 1 and _cues_named(log_events, "boom_l").size() == 1 and _cues_named(log_events, "bass_drop").size() == 1 and _cues_named(log_events, "boom_s").is_empty() and Sfx._music_db < d_dip, "5244 %s Nova hit keeps boss_charge + #4281 boom_l + bass_drop and deeper dip" % str(spec[0]))
	await _run_nova_5244(s, b, nfx, log_events, units, lock_a, [nova_ev, {"t": "hit", "unit": "p2", "target": "p1", "weapon": "nova", "hull": 5, "shield": 0}, {"t": "hit", "unit": "db", "target": "p1", "weapon": "hbattery", "hull": 5, "shield": 0}, {"t": "move", "unit": "db", "path": []}, {"t": "hit", "unit": "db", "target": "p1", "weapon": "nova", "hull": 10, "shield": 0}], 1.0, 3.0)
	_ok(_cues_named(log_events, "nova_release").size() == 1 and _cues_named(log_events, "boom_s").size() == 1 and _cues_named(log_events, "boom_l").is_empty() and _cues_named(log_events, "bass_drop").is_empty(), "5244 unrelated later hits do not mask confirmed empty dodge")
	await _run_nova_5244(s, b, nfx, log_events, units, {}, [{"t": "ability", "unit": "p1", "ab": "nova", "hex": {"q": 1, "r": 0}}], 1.0, 1.0)
	var other_ok: bool = _cues_named(log_events, "nova_release").is_empty() and _cues_named(log_events, "boom_s").is_empty() and _cues_named(log_events, "boom_l").size() == 1 and _cues_named(log_events, "bass_drop").size() == 1
	s.stop_all(); s.last.clear(); log_events.clear(); nfx.queue.clear(); nfx.booked.clear(); nfx.auto_step = true; nfx.now = 1.0; b.user_speed = 1.0; b._sync({"round": 1, "units": units, "locked_blast": lock_a})
	await b._play_event(nova_ev)
	_ok(other_ok and _cues_named(log_events, "nova_release").size() == 1 and _cues_named(log_events, "boom_l").size() == 1 and _cues_named(log_events, "bass_drop").size() == 1 and _cues_named(log_events, "boom_s").is_empty(), "5244 other Nova users and unknown direct _play_event results preserve #4281")
	await _run_nova_5244(s, b, nfx, log_events, units, lock_a, [nova_ev], 0.5, 10.0)
	var pace_ok: bool = nfx.booked.size() == 1 and is_equal_approx(nfx.booked[0], 10.25) and _cues_named(log_events, "nova_release").size() == 1 and _cues_named(log_events, "boom_s").size() == 1
	b.gfx = null; s.stop_all(); s.last.clear(); log_events.clear(); b.user_speed = 1.0; b._sync({"round": 1, "units": units, "locked_blast": lock_a})
	await b._play_batch({"events": [nova_ev], "view": {"round": 1, "units": units, "locked_blast": {}}})
	_ok(pace_ok and _cues_named(log_events, "nova_release").size() == 1 and _cues_named(log_events, "boom_s").size() == 1 and _cues_named(log_events, "boom_l").is_empty(), "5244 pace scaling books recoil at 0.50*pace and fallback keeps recoil + dodge blast")
	b.gfx = nfx; s.stop_all(); s.last.clear(); log_events.clear(); nfx.queue.clear(); nfx.booked.clear(); nfx.auto_step = false; nfx.now = 6.0; b.user_speed = 1.0
	b._sync({"round": 1, "units": units, "locked_blast": lock_a}); b._play_event(nova_ev); var queued_n: int = nfx.queue.size()
	b._audio_gen += 1; b._gen += 1; nfx.advance(8.0)
	await process_frame
	_ok(queued_n == 1 and _cues_named(log_events, "nova_release").is_empty() and _cues_named(log_events, "boom_s").is_empty() and _cues_named(log_events, "boom_l").is_empty(), "5244 stale _at_fx callback is suppressed after generation advance")
	await _daybreak_charge_cap_5313(s, b, nfx, log_events, units, lock_a, nova_ev)
	s.stop_all(); s.max_voices = orig_max; b.gfx = null; nfx.free(); b.hud = null; hud_ear.free()


# Issue 5313 (P5-06 Stage 1) + Issue 5335 (Slice 3A): boss Nova routes boss_charge + nova_release across all 3 boss nova factions while capping duration at bow recoil without altering regular charge cues.
func _daybreak_charge_cap_5313(s: Sfx, b: PolishBattle, nfx: LaterFxStub, log_events: Array, units: Array, lock_a: Dictionary, nova_ev: Dictionary) -> void:
	b.gfx = nfx; b.skip = false; nfx.fail_nova = false
	await _run_nova_5244(s, b, nfx, log_events, units, lock_a, [nova_ev], 1.0, 4.0)
	var ch_norm: Array = _cues_named(log_events, "boss_charge")
	var cn: Dictionary = (ch_norm[0] as Dictionary) if not ch_norm.is_empty() else {}
	_ok(ch_norm.size() == 1 and str(cn.get("variant", "")) == "voidsworn" and _cues_named(log_events, "charge").is_empty() and bool(cn.get("has_dur", false)) and is_equal_approx(float(cn.get("duration", -1.0)), 0.50) and is_equal_approx(float(cn.get("fade_dt", -1.0)), 0.44) and is_equal_approx(float(cn.get("end_dt", -1.0)), 0.55) and nfx.booked.size() == 1 and is_equal_approx(nfx.booked[0], 4.50) and _cues_named(log_events, "nova_release").size() == 1, "5313/5335 marked Daybreak Normal pace caps boss_charge:voidsworn at 0.50 s (fade 0.44 s, end 0.55 s) aligned to recoil")
	await _run_nova_5244(s, b, nfx, log_events, units, lock_a, [nova_ev, {"t": "hit", "unit": "db", "target": "p1", "weapon": "nova", "hull": 25, "shield": 0}], 1.0, 6.0)
	var ch_hit: Array = _cues_named(log_events, "boss_charge")
	var chi: Dictionary = (ch_hit[0] as Dictionary) if not ch_hit.is_empty() else {}
	_ok(ch_hit.size() == 1 and str(chi.get("variant", "")) == "voidsworn" and _cues_named(log_events, "charge").is_empty() and bool(chi.get("has_dur", false)) and is_equal_approx(float(chi.get("duration", -1.0)), 0.50) and _cues_named(log_events, "nova_release").size() == 1 and _cues_named(log_events, "boom_l").size() == 1 and _cues_named(log_events, "bass_drop").size() == 1, "5313/5335 marked Daybreak Normal hit keeps 0.50 s boss_charge cap and boom_l + bass_drop")
	await _run_nova_5244(s, b, nfx, log_events, units, lock_a, [nova_ev], 0.45, 8.0)
	var ch_fast: Array = _cues_named(log_events, "boss_charge")
	var cf: Dictionary = (ch_fast[0] as Dictionary) if not ch_fast.is_empty() else {}
	_ok(ch_fast.size() == 1 and bool(cf.get("has_dur", false)) and is_equal_approx(float(cf.get("duration", -1.0)), 0.225) and is_equal_approx(float(cf.get("fade_dt", -1.0)), 0.165) and is_equal_approx(float(cf.get("end_dt", -1.0)), 0.275) and nfx.booked.size() == 1 and is_equal_approx(nfx.booked[0], 8.225) and _cues_named(log_events, "nova_release").size() == 1, "5313/5335 marked Daybreak Fast pace caps boss_charge at 0.225 s (fade 0.165 s, end 0.275 s)")
	b.skip = true
	await _run_nova_5244(s, b, nfx, log_events, units, lock_a, [nova_ev], 1.0, 12.0)
	var ch_skip: Array = _cues_named(log_events, "boss_charge")
	var cs: Dictionary = (ch_skip[0] as Dictionary) if not ch_skip.is_empty() else {}
	_ok(ch_skip.size() == 1 and not bool(cs.get("has_dur", true)) and is_inf(float(cs.get("fade_dt", 0.0))) and _cues_named(log_events, "nova_release").size() == 1 and _cues_named(log_events, "boom_s").size() == 1, "5313/5335 skip preserves uncapped boss_charge behavior")
	b.skip = false
	await _run_nova_5244(s, b, nfx, log_events, units, lock_a, [nova_ev], 0.10, 14.0)
	var ch_min: Array = _cues_named(log_events, "boss_charge")
	var cm: Dictionary = (ch_min[0] as Dictionary) if not ch_min.is_empty() else {}
	_ok(ch_min.size() == 1 and not bool(cm.get("has_dur", true)) and is_inf(float(cm.get("fade_dt", 0.0))) and _cues_named(log_events, "nova_release").size() == 1, "5313/5335 sub-60ms recoil window leaves boss_charge uncapped")
	for row: Array in [["unmarked_sunward", "db", "sunward", {}], ["chorus_p1", "p1", "chorus", {}]]:
		var test_units: Array = []
		for u_item: Dictionary in units:
			var u_copy: Dictionary = u_item.duplicate()
			if str(u_copy["id"]) == str(row[1]) and str(row[1]) == "db":
				u_copy["fac"] = str(row[2])
				u_copy["boss"] = false
			test_units.append(u_copy)
		var ev_u: Dictionary = {"t": "ability", "unit": str(row[1]), "ab": "nova", "hex": {"q": 1, "r": 0}}
		await _run_nova_5244(s, b, nfx, log_events, test_units, row[3] as Dictionary, [ev_u], 1.0, 2.0)
		var ch_u: Array = _cues_named(log_events, "charge")
		var cu: Dictionary = (ch_u[0] as Dictionary) if not ch_u.is_empty() else {}
		_ok(ch_u.size() == 1 and _cues_named(log_events, "boss_charge").is_empty() and not bool(cu.get("has_dur", true)) and is_inf(float(cu.get("fade_dt", 0.0))) and _cues_named(log_events, "nova_release").is_empty() and _cues_named(log_events, "boom_l").size() == 1 and _cues_named(log_events, "bass_drop").size() == 1, "5313/5335 non-boss %s Nova keeps uncapped charge and #4281 boom_l + bass_drop" % str(row[0]))
	for brow: Array in [["h_boss_meridian_locked", "meridian", "hegemony", lock_a, true], ["d_boss_eclipse_locked", "eclipse", "deathless", lock_a, true], ["h_boss_meridian_live", "meridian", "hegemony", {}, false], ["d_boss_eclipse_live", "eclipse", "deathless", {}, false]]:
		var b_units: Array = []
		for u_item: Dictionary in units:
			var u_copy: Dictionary = u_item.duplicate()
			if str(u_copy["id"]) == "db":
				u_copy["fac"] = str(brow[1])
				u_copy["boss"] = true
				u_copy["flagship"] = true
				u_copy["tpl"] = "h_boss" if str(brow[1]) == "meridian" else "d_boss"
			b_units.append(u_copy)
		var ev_b: Dictionary = {"t": "ability", "unit": "db", "ab": "nova", "hex": {"q": 1, "r": 0}}
		await _run_nova_5244(s, b, nfx, log_events, b_units, brow[3] as Dictionary, [ev_b], 1.0, 2.0)
		var bch: Array = _cues_named(log_events, "boss_charge")
		var bnr: Array = _cues_named(log_events, "nova_release")
		var bci: Dictionary = (bch[0] as Dictionary) if not bch.is_empty() else {}
		var bnri: Dictionary = (bnr[0] as Dictionary) if not bnr.is_empty() else {}
		var locked_dodge: bool = bool(brow[4])
		var blast_ok: bool = (_cues_named(log_events, "boom_s").size() == 1 and _cues_named(log_events, "boom_l").is_empty() and _cues_named(log_events, "bass_drop").is_empty()) if locked_dodge else (_cues_named(log_events, "boom_l").size() == 1 and _cues_named(log_events, "bass_drop").size() == 1 and _cues_named(log_events, "boom_s").is_empty())
		_ok(bch.size() == 1 and str(bci.get("variant", "")) == str(brow[2]) and _cues_named(log_events, "charge").is_empty() and bool(bci.get("has_dur", false)) and is_equal_approx(float(bci.get("duration", -1.0)), 0.50) and bnr.size() == 1 and str(bnri.get("variant", "")) == str(brow[2]) and blast_ok, "5335 %s routes boss_charge:%s + nova_release:%s with exact blast" % [str(brow[0]), str(brow[2]), str(brow[2])])
	nfx.fail_nova = true
	await _run_nova_5244(s, b, nfx, log_events, units, lock_a, [nova_ev], 1.0, 5.0)
	nfx.fail_nova = false
	var ch_fail: Array = _cues_named(log_events, "boss_charge")
	var cfl: Dictionary = (ch_fail[0] as Dictionary) if not ch_fail.is_empty() else {}
	_ok(ch_fail.size() == 1 and not bool(cfl.get("has_dur", true)) and is_inf(float(cfl.get("fade_dt", 0.0))) and _cues_named(log_events, "nova_release").size() == 1 and _cues_named(log_events, "boom_s").size() == 1, "5313/5335 negative FX booking keeps uncapped boss_charge and fallback recoil")
	b.gfx = null; s.stop_all(); s.last.clear(); log_events.clear(); b.user_speed = 1.0; b._sync({"round": 1, "units": units, "locked_blast": lock_a})
	await b._play_batch({"events": [nova_ev], "view": {"round": 1, "units": units, "locked_blast": {}}})
	var ch_nofx: Array = _cues_named(log_events, "boss_charge")
	var cnf: Dictionary = (ch_nofx[0] as Dictionary) if not ch_nofx.is_empty() else {}
	_ok(ch_nofx.size() == 1 and not bool(cnf.get("has_dur", true)) and is_inf(float(cnf.get("fade_dt", 0.0))) and _cues_named(log_events, "nova_release").size() == 1 and _cues_named(log_events, "boom_s").size() == 1, "5313/5335 gfx == null fallback keeps uncapped boss_charge and P1-02 recoil + dodge")
	for ab_name: String in ["surge", "focus", "overburn", "frenzy", "ionpulse", "evasive"]:
		s.stop_all(); s.last.clear(); log_events.clear()
		await b._play_event({"t": "ability", "unit": "p1", "ab": ab_name})
		var ch_ab: Array = _cues_named(log_events, "charge")
		var cab: Dictionary = (ch_ab[0] as Dictionary) if not ch_ab.is_empty() else {}
		_ok(ch_ab.size() == 1 and not bool(cab.get("has_dur", true)) and is_inf(float(cab.get("fade_dt", 0.0))) and is_equal_approx(float(cab.get("gain", 0.0)), 0.55), "5313 non-Nova %s keeps uncapped charge at gain 0.55" % ab_name)
	for dur_spec: Array in [[0.50, 0.44, 0.55], [0.225, 0.165, 0.275]]:
		var lim: float = float(dur_spec[0]); var f_exp: float = float(dur_spec[1]); var e_exp: float = float(dur_spec[2])
		for cue_id: String in ["charge", "boss_charge"]:
			var dur_ok: bool = true
			for _k: int in 6:
				s.stop_all(); s.last.clear(); log_events.clear()
				s.play(cue_id, {"pos": Vector3.ZERO, "duration": lim})
				var cv: Array = _cues_named(log_events, cue_id)
				var cvi: Dictionary = (cv[0] as Dictionary) if not cv.is_empty() else {}
				dur_ok = dur_ok and cv.size() == 1 and is_equal_approx(float(cvi.get("fade_dt", -1.0)), f_exp) and is_equal_approx(float(cvi.get("end_dt", -1.0)), e_exp)
			_ok(dur_ok, "5313/5335 %s duration %.3f holds fade_at/end across pitch jitter" % [cue_id, lim])
	b.gfx = nfx


func _audio_exits(restart: bool) -> void:
	var battle := RestartBattle.new()
	var sound := Sfx.new()
	var fx_stub := LaterFxStub.new()
	var sting_owner := Node.new()
	battle.sfx = sound
	battle.gfx = fx_stub
	battle.hud = HudEar.new()
	battle.add_child(sound)
	battle.add_child(fx_stub)
	battle.add_child(battle.hud)
	root.add_child(sting_owner)
	root.add_child(battle)
	var events := []
	sound.cue_started.connect(func(n, _o): events.append(n))
	sound.ambient_start()
	sound.terrain_bed("evt_gravity_well")
	sound.terrain_bed("evt_nebula_bed")
	sound.move_engine("drive", func(): return Vector3.ZERO, "meridian", 0.8, false)
	sound.play("boom_m", {"delay": 0.1})
	sound.sting(false, sting_owner)
	var fx_fired := [false]
	battle._at_fx(0.05, func():
		fx_fired[0] = true
		sound.play("gun_shell", {"pos": Vector3.ZERO}))
	await process_frame
	var sting_players := sting_owner.get_children()
	_ok(not sting_players.is_empty() and sting_players.all(func(p): return p.playing), "transferred result sting starts on external owner")
	_ok(sound._terrain_beds.size() == 3 and sound.by_cue.has("engine") and sound.explosion_pending(), "terrain, drive and delayed death armed")
	var players := sound.get_children()
	if restart:
		battle._on_action("restart", "")
	else:
		battle.park_for_recovery()
	fx_stub.advance(1.0)
	_ok(players.all(func(p): return not p.playing) and battle.restarted == restart, "exit stops playback before restart or park")
	_ok(sting_players.all(func(p): return not is_instance_valid(p) or not p.playing), "exceptional exit stops externally owned result sting, restart = %s" % restart)
	_ok(not fx_fired[0] and not events.has("gun_shell"), "exceptional exit invalidates scheduled GFx audio callbacks, restart = %s" % restart)
	await create_timer(0.2).timeout
	_ok(sound._terrain_beds.is_empty() and sound.get_child_count() == 0 and sound.active.is_empty()
		and sound.by_cue.is_empty() and not events.has("boom_m"), "no loops or deferred deaths after exit, restart = %s" % restart)
	battle.free()
	sting_owner.free()


func _surge_and_null_sfx_checks(s: Sfx) -> void:
	var b := RestartBattle.new()
	b.sfx = s
	b.hud = HudEar.new()
	b.board = Board.new()
	b.add_child(b.board)
	b.add_child(b.hud)
	root.add_child(b)
	var sv := ShipView.new()
	sv.set_process(false)
	sv.hull = Node3D.new()
	sv.add_child(sv.hull)
	sv.ring = MeshInstance3D.new()
	sv.add_child(sv.ring)
	b.board.add_child(sv)
	b.views["p"] = sv
	b.VU["p"] = {"id": "p", "fac": "meridian", "side": "player", "name": "player", "hp": 30, "maxHp": 30, "sh": [0, 0, 0, 0], "shp": 0, "q": 0, "r": 0, "facing": 0}
	# Zero-to-full Shield Surge: batch recovery plays shd_raise once, without stacking charge.
	b.disp["p"] = {"hp": 30.0, "sh": [0, 0, 0, 0], "shp": 0.0}
	s.stop_all()
	heard.clear()
	await b._play_batch({
		"events": [{"t": "ability", "unit": "p", "ab": "surge"}],
		"view": {"units": [{"id": "p", "dead": false, "fled": false, "shieldOff": false, "shp": 15.0}]},
	})
	_ok(heard == ["shd_raise"], "zero-to-full Shield Surge plays only shd_raise (%s)" % str(heard))
	# Partial-refill Shield Surge: shield already online, so surge plays charge once.
	b.disp["p"] = {"hp": 30.0, "sh": [1, 1, 1, 1], "shp": 6.0}
	s.stop_all()
	heard.clear()
	await b._play_batch({
		"events": [{"t": "ability", "unit": "p", "ab": "surge"}],
		"view": {"units": [{"id": "p", "dead": false, "fled": false, "shieldOff": false, "shp": 15.0}]},
	})
	_ok(heard == ["charge"], "partial Shield Surge plays only charge (%s)" % str(heard))
	# Null-SFX safety across ability, Eclipse reassembly, and Fight Again restart.
	b.sfx = null
	b.TBL = {"LEGION_HP": 0.5}
	await b._play_event({"t": "ability", "unit": "p", "ab": "overburn"})
	await b._play_event({"t": "ability", "unit": "p", "ab": "surge"})
	b._reassemble({"unit": "p", "q": 0, "r": 0}, {"units": [{"id": "p", "fac": "eclipse", "hp": 15, "maxHp": 30, "sh": [0, 0, 0, 0], "q": 0, "r": 0, "facing": 0}]})
	b._on_action("restart", "")
	_ok(b.restarted, "null-SFX fixture survives ability, Eclipse reassembly and Fight Again restart")
	b.free()


# Issue 4153: a dip slides in. Wait on the sound clock's own time: a timer's first step also counts the slow frame before it.
func _settle(seconds := 0.1) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame
	await process_frame


func _run() -> void:
	await _audio_exits(true)
	await _audio_exits(false)
	# Parsing battle.gd also checks the semantic dispatch integration.
	_ok(load("res://scenes/battle/battle.gd") != null, "battle script compiles")
	var m := Music.new()
	root.add_child(m)
	var s := Sfx.new()
	root.add_child(s)
	await process_frame
	s.cue_started.connect(func(n, _o): heard.append(n))
	var battle := QuietBattle.new()
	battle.sfx = s
	battle.VU = {"p": {"fac": "chorus", "side": "player", "name": "player"}, "e": {"fac": "meridian", "side": "enemy", "name": "enemy"}}
	# Use the real branches, with the visual methods stubbed for headless testing.
	await battle._play_event({"t": "order", "order": "brace", "unit": "p"})
	await battle._play_event({"t": "order", "order": "brace", "unit": "e"})
	await battle._play_event({"t": "adaptation", "source": "hunter"})
	await battle._play_event({"t": "adaptation", "source": "carrier_report"})
	await create_timer(0.3).timeout
	_ok(heard.count("brace_lock") == 2, "brace dispatches for both sides")
	_ok(heard.count("adapt_shift") == 1, "adaptation dispatches once per battle")
	for group in [["shd_raise", "regrow", "reclaim"], ["brace_lock", "reload"], ["charge", "overburn", "focus", "frenzy", "surge", "ionpulse", "evasive"]]:
		for ab in group.slice(1):
			s.stop_all()
			heard.clear()
			await battle._play_event({"t": "ability", "unit": "p", "ab": ab})
			_ok(heard == [group[0]], ab + " plays one role cue")
	heard.clear()
	battle._on_torpedo_shot_down(Vector3.ZERO)
	_ok(heard == ["evt_torp_intercept"], "torpedo shot down plays only evt_torp_intercept")
	heard.clear()
	for i in 10:
		s.play("pop", {"pos": Vector3.ZERO})
	await create_timer(float(s.cues["pop"]["defer"]) + 0.08).timeout
	_ok(heard.count("pop") == 2, "rapid 10-pop cascade caps to two staggered pops (%d)" % heard.count("pop"))
	var hud := HudEar.new()
	battle.hud = hud
	hud.menu = hud
	hud.log_open = true
	hud.legend_open = true
	for i in 3:
		s.stop_all()
		heard.clear()
		battle._on_key(KEY_ESCAPE)
		_ok(heard == ["ui_cancel"], "Escape closes one overlay with a single cancel")
	_ok(hud.menu == null and not hud.log_open and not hud.legend_open, "Escape dismissed menu, log and legend")
	hud.free()
	battle.free()
	await _surge_and_null_sfx_checks(s)
	await _shield_recovery_2366(s)
	var api := API.new()
	_ok(api.load_rules() == "", "rules data loads")
	await _move_audio_2465(s, api)
	_weapon_mix_2465(s)
	_positional_filter_4275(s)
	await _battle_audio_polish_4281(s)
	for scenario in ["s7", "s29"]:
		api.new_battle_scenario(scenario)
		var events: Array = api.take_events()
		_ok(events.any(func(e): return e.t == "adaptation"), scenario + " emits a semantic adaptation report")
	s.stop_all()
	heard.clear()
	# RULEBOOK 8.4: count by family. Every family is present with at least the takes it has today; a new cue may be
	# added without moving a total, but a family that loses a take fails. No exact total of 67 is enforced.
	var listed := {}
	for fam in CUE_FAMILIES:
		var missing: Array = []
		for n in CUE_FAMILIES[fam]:
			if not s.cues.has(n): missing.append(n)
			listed[n] = true
		_ok(missing.is_empty(), fam + " family keeps its takes (%d present%s)" % [CUE_FAMILIES[fam].size() - missing.size(),
			"" if missing.is_empty() else ", missing " + ", ".join(missing)])
	for n in s.cues:
		_ok(listed.has(n), str(n) + " belongs to a cue family (add it to CUE_FAMILIES)")
	# A cue heard often never plays the same take twice in a row (RULEBOOK 8.4). _pick is the real round robin.
	var takes := ["a", "b", "c", "d"]
	var prev := ""
	var repeats := 0
	for i in 32:
		var pick := str(s._pick(takes, "audio-check"))
		if pick == prev: repeats += 1
		prev = pick
	_ok(repeats == 0, "a cue never plays the same take twice in a row (RULEBOOK 8.4)")
	print("AUDIO FAMILIES " + ", ".join(CUE_FAMILIES.keys().map(func(f): return "%s=%d" % [f, CUE_FAMILIES[f].size()])))
	# Issue 4084: the retired synth takes stay deleted, so no code-made take can come back through a cue list. An upgraded
	# checkout may keep the folder: git removes the tracked takes but leaves their ignored .import sidecars behind.
	var synth_left := _retired_files("res://audio/synth")
	_ok(synth_left.is_empty(), "no retired audio/synth take is left (%s)" % ", ".join(synth_left.slice(0, 5)))
	for name in s.cues:
		var c: Dictionary = s.cues[name]
		_ok(AudioServer.get_bus_index(c.bus) >= 0, name + " bus exists")
		_ok(not s._layers(name, c).is_empty(), name + " has playable layers")
		# Issue 4084 (RULEBOOK 8.5a): the code-synthesized takes are retired, so no cue or variant may list one
		_ok((c.get("synth", []) as Array).is_empty(), name + " lists no retired synth take")
		for variant in c.get("variants", {}):
			var vc: Dictionary = c.variants[variant]
			_ok((vc.get("synth", []) as Array).is_empty(), name + " " + variant + " lists no retired synth take")
			if bool(vc.get("replace", false)):
				# issue 1238: a replace variant is the faction's whole sound, none of the base cue's clips under it
				var base_clips := {}
				for l in c.layers:
					if l.has("s"): base_clips[l.s] = true
				var own: Array = s._layers(name, c, variant)
				_ok(not own.is_empty(), name + " " + variant + " replace variant is playable")
				var mixed := false
				for l in vc.layers:
					_ok(s.clips.has(l.s), name + " " + variant + " variant clip exists: " + l.s)
				for st in own.map(func(x): return x.st):
					for k in base_clips:
						if not vc.layers.any(func(vl): return vl.s == k) and (s.clips.get(k, []) as Array).has(st):
							mixed = true
				_ok(not mixed, name + " " + variant + " plays no base-cue clip")
			else:
				_ok(s._layers(name, c, variant).size() > s._layers(name, c).size(), name + " adds its variant")
		for l in c.layers:
			if l.has("s"):
				_ok(s.clips.has(l.s), name + " clip exists: " + l.s)
	# issue 1238 (F5.4): Chorus and Glasswright deaths have their own sound at every step, with no steel layer
	var steel := ["scrape", "hullHitBig", "crackSettle", "wreckSettle", "heavyPlate", "debris", "boomBig", "ionCharge", "boom_medium_metal", "boom_pop_metal"]
	for fac in ["chorus", "glasswrights"]:
		for cue in ["death_powerdown", "death_vent", "death_run", "death_crack", "hulk_vent", "boom_l", "boom_m", "boom_s", "pop", "chunk_cool", "death_tail", "wreck", "hit_heavy"]:
			var v: Dictionary = s.cues[cue].get("variants", {}).get(FactionIds.stem(fac), {})
			_ok(bool(v.get("replace", false)), cue + " has a " + fac + " sound of its own")
			for l in v.get("layers", []):
				_ok(not steel.has(l.s), cue + " " + fac + " has no steel layer: " + l.s)
	_ok(s.impact_cue("las", "meridian") == "hit_las", "a las hit plays hit_las, not hit")
	_ok(s.impact_cue("lance", "meridian") == "hit_las", "a lance hit plays hit_las")
	_ok(s.impact_cue("needle", "meridian") == "hit_las", "a needle beam or shard hit plays hit_las (issue 4399)")
	_ok(s.impact_cue("plasma", "meridian") == "hit_plasma", "a plasma hit plays hit_plasma")
	_ok(s.impact_cue("rail", "meridian") == "hit_rail", "a rail hit plays hit_rail")
	_ok(s.impact_cue("gauss", "meridian") == "hit_rail", "a gauss hit plays hit_rail")
	_ok(s.impact_cue("ion", "meridian") == "hit_ion", "an ion hit plays hit_ion")
	_ok(s.impact_cue("shell", "meridian") == "hit", "a shell hit keeps hit")
	_ok(s.impact_cue("las", "chorus") == "hit_wet", "a hit on Chorus plays hit_wet")
	_ok(s.impact_cue("las", "glasswrights") == "hit_glass", "a hit on Glasswright plays hit_glass")
	_ok(s.impact_cue("las", "meridian", Weight.Severity.HEAVY) == "hit_heavy", "a critical keeps hit_heavy")
	_ok(s.impact_cue("las", "meridian", Weight.Severity.SOLID, "chorus") == "hit_acid", "a Chorus shot on a metal hull plays hit_acid (issue 1752)")
	_ok(s.impact_cue("las", "meridian", Weight.Severity.KILL, "chorus") == "hit_heavy", "a Chorus kill uses hit_heavy")
	for tf in ["chorus", "glasswrights", "eclipse"]:
		_ok(s.impact_cue("las", tf, Weight.Severity.SOLID, "chorus") == str(s.HIT_BY_TARGET[tf]), "a Chorus shot on " + tf + " keeps its material cue")
	_ok(s.impact_cue("las", "eclipse") == "hit_obsidian", "a hit on Eclipse plays hit_obsidian (issue 1752)")
	_weapon_bites_4399(s)
	_wired_1752(s)
	var mi := AudioServer.get_bus_index("music")
	var si := AudioServer.get_bus_index("sfx")
	m.set_volume(0.7)
	s.set_volume(0.0)
	_ok(AudioServer.is_bus_mute(si), "zero truly mutes SFX")
	_ok(not AudioServer.is_bus_mute(mi) and not AudioServer.is_bus_mute(0), "SFX mute leaves music and Master alone")
	s.set_volume(0.8)
	_ok(not AudioServer.is_bus_mute(si), "raising volume unmutes")
	s.set_on(false)
	_ok(AudioServer.is_bus_mute(si), "sound off mutes")
	s.set_on(true)
	s.set_volume(NAN)
	_ok(is_finite(AudioServer.get_bus_volume_db(si)), "NaN volume cannot poison bus")
	s.death_beat(true)
	await _settle()
	_ok(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("battle_sfx")), Sfx.EFFECTS_LIFT_DB - 6.0), "R73 ordinary cues dip 6 dB (from the issue 3118 effects lift)")
	_ok(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("music_duck")), -6.0), "R73 music dips 6 dB")
	_ok(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("death")), Sfx.EFFECTS_LIFT_DB), "death stages exempt from beat dip (at the issue 3118 effects lift)")
	s.death_beat(false)
	await _settle(Sfx.MIX_RELEASE + 0.1)
	_ok(is_zero_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("music_duck"))), "beat restores music")

	await _acid_thorns(s)
	await _p5_01a_shield_break_timing_check(s)
	_hull_mend_5293(s)
	_p5_03_pd_spark_release_check(s)
	await _pack_a_slice2_5333(s)
	_pack_c_slice3a_5335(s)

	# Exercise the real observer with controlled FX results, including a late split.
	var fx := FakeFX.new()
	root.add_child(fx)
	var d := DeathAudio.new()
	d.sfx = s
	d.fx = fx
	d.set_process(false)
	root.add_child(d)
	var ship := FakeShip.new()
	fx.ships[ship.id] = ship
	ship.set_meta("death_start", 0.0)
	d.watch(ship.id, Vector3.ZERO)
	fx.now = 0.25
	d._process(0.0)
	fx.now = 0.4
	d._process(0.0)
	await create_timer(0.02).timeout
	_ok(heard.has("death_powerdown") and heard.has("death_vent") and heard.has("death_crack"), "three capital stages start")
	fx.now = 1.6
	fx._death_slow_left = 0.4
	d._process(0.0)
	_ok(not heard.has("boom_l"), "late fracture never booms before actual split")
	ship.set_meta("death_hidden", true)
	d._process(0.0)
	fx.now = 1.9
	d._process(0.0)
	_ok(not heard.has("bass_drop"), "bass waits for slow motion release")
	fx._death_slow_left = 0.0
	d._process(0.0)
	fx.now = 2.31
	d._process(0.0)
	await create_timer(0.02).timeout
	# The death playbook keeps one core beat per capital death (the break, the core flash, then the wreck tail), so the
	# once-only death cues stay. Only the exact cue-table total above is retired (RULEBOOK 8.4, sound playbook item 4).
	for n in ["boom_l", "bass_drop", "wreck"]:
		_ok(heard.count(n) == 1, n + " starts once")
	s.stop_all()
	heard.clear()
	ship.remove_meta("death_hidden")
	ship.set_meta("death_hulk", true)
	d.watch(ship.id, Vector3.ZERO)
	await create_timer(0.02).timeout
	_ok(heard == ["hulk_vent"], "hulk gets no boom, bass or run")
	s.stop_all()
	heard.clear()
	ship.set_meta("death_hulk", false)
	ship.death_big = false
	ship.set_meta("death_start", fx.now)
	d.watch(ship.id, Vector3.ZERO)
	await create_timer(0.02).timeout
	ship.set_meta("death_hidden", true)
	d._process(0.0)
	await create_timer(0.2).timeout
	_ok(heard == ["death_run", "boom_s", "chunk_cool"], "small run, burst, cooling sequence")
	_ok(s.by_cue.get("death_run", []).is_empty(), "run stops dead at burst")
	s.stop_all()
	heard.clear()
	ship.death_big = true
	fx.reduce_flashing = true
	ship.remove_meta("death_hidden")
	ship.set_meta("death_start", fx.now)
	d.watch(ship.id, Vector3.ZERO)
	ship.set_meta("death_hidden", true)
	d._process(0.0)
	fx.now += 0.3
	d._process(0.0)
	await create_timer(0.02).timeout
	_ok(heard.count("bass_drop") == 1, "reduce flashing keeps the core sting: it softens light only (issue 4641)")
	ship.root.free()
	d.free()
	fx.free()
	await _issue_1448(s, m)
	await _issue_2659(s, m)
	await _result_exit_2659(true, true)
	await _result_exit_2659(true, false)
	await _result_exit_2659(false, true)
	await _result_exit_2659(true, false, "to_title")
	await _result_exit_2659(false, false, "to_title")
	await _result_exit_2659(true, true, "continue", true)
	await _result_exit_2659(false, true, "continue", true)
	s.free()
	m.free()
	# Let the audio server release the playback objects before shutdown.
	await create_timer(0.15).timeout
	print("AUDIO CHECK ", "PASS" if fails.is_empty() else "FAIL (%d)" % fails.size())
	quit(0 if fails.is_empty() else 1)


func _issue_2659(s: Node, m: Node) -> void:
	s.stop_all()
	heard.clear()
	var b := AudioBattle.new()
	root.add_child(b)
	b.sfx = s
	b.music = m
	b.death_audio = DeathAudio.new()
	b.death_audio.sfx = s
	b.add_child(b.death_audio)
	s.battle_accent.connect(b._music_accent)
	await b._play_event({"t": "side", "side": "enemy"})
	_ok(heard.count("ui_enemy") == 1 and s.cues["ui_enemy"].bus == "ui", "2659: the enemy side transition plays once on the UI bus")
	_ok(s.cues["ui_map_fleet_jump"].bus == "ui" and s.cues["ui_map_fleet_arrive"].bus == "ui", "2659: map UI cues use the Tactical cues bus")
	_ok(s.cues["engine"].layers[0].s == "ship_engine_loop" and not s.cues["engine"].get("variants", {}).has("pack"),
		"2659: engines no longer switch between the recorded loop and old pack")
	var pending: Array = []
	var fx_clock := func(at: float, callback: Callable) -> void: pending.append([at, callback])
	heard.clear()
	var fires := [0.34, 0.52]
	s.lance(false, "glasswrights", null, fires[0], fx_clock, fires, "pulsar")
	s.torp("hullbreakers", null, fires[0], fx_clock, "htorp", fires)
	s.gun("battery", false, "las", null, fires[1], "sunward", "autocannon", fx_clock)
	_ok(heard.is_empty() and pending.size() == 7, "2659: charges, both of each heavy muzzle, and the gun wait for the FX clock")
	if pending.size() == 7:
		_ok([pending[1][0], pending[2][0], pending[4][0], pending[5][0], pending[6][0]] ==
			[fires[0], fires[1], fires[0], fires[1], fires[1]], "2659: each muzzle uses its own authored fire time")
	for cue in pending:
		cue[1].call()
	_ok(heard.count("lance_charge") == 1 and heard.count("lance_choir") == 2 and heard.count("torp_charge") == 1
		and heard.count("torp_rocket") == 2 and heard.count("gun_las") == 1, "2659: both heavy shots actually play even when the clock flushes them close together")
	m.play_battle("sunward", "glasswrights")
	s.set_on(false)
	s.play("dmg_breach_vent")
	_ok(m._intensity_target() == 0.68, "2659: a breach lifts the score even with SFX disabled")
	s.play("shield_break")
	_ok(m._intensity_target() == 0.76, "2659: a shield break lifts the score above a breach")
	m.hold_intensity()
	b._music_accent("capital_death")
	m._process(8.0)
	_ok(m._intensity_target() == 1.0, "2659: a late capital death keeps the held score up after the accent expires")
	s.set_on(true)
	b.death_audio.deaths.append({"split": -1.0, "bass": false})
	_ok(b._final_explosion_pending(), "2659: final sound also waits for a fracture that has not split yet")
	b.death_audio.deaths.clear()
	s.play("boom_l", {"delay": 0.15, "death": true})
	b._end_sound_after_explosion(true, b._gen)
	await create_timer(0.05).timeout
	_ok(m.state().mode == "battle" and b._final_explosion_pending(), "2659: the sting waits for a scheduled final explosion")
	await create_timer(0.15).timeout
	_ok(m.state().mode == "battle" and b._final_explosion_pending() and heard.has("boom_l"), "2659: the score stays up with the final explosion playing")
	s.stop_all()
	await _frames(3)
	_ok(m.state().mode == "sting", "2659: the result sting takes over once the final explosion stops")
	b.death_audio.deaths.append({"split": -1.0, "bass": false, "tag": "stale_death"})
	b.death_audio._process(0.0)
	_ok(b.death_audio.deaths.is_empty() and s._cancelled_tags.has("stale_death"),
		"2734: losing the FX clock drops unfinishable death-audio entries and stops their tagged cues")
	s.battle_accent.disconnect(b._music_accent)
	b.free()


func _result_exit_2659(music_on: bool, long_death: bool, action := "continue", wait_out := false) -> void:
	var m := ResultMusic.new()
	root.add_child(m)
	m.set_on(music_on)
	var b := QuietBattle.new()
	root.add_child(b)
	b.music = m
	b.external = true
	b.showcase = true # No play log file for this fixture.
	b.V = {"round": 1, "units": []}
	var api := ResultApi.new()
	api.outcome = "win" if music_on else "loss"
	b.api = api
	var card := HudEar.new()
	b.hud = card
	b.add_child(card)
	var s := Sfx.new()
	b.sfx = s
	b.add_child(s)
	var death := DeathAudio.new()
	b.death_audio = death
	b.add_child(death)
	if long_death:
		death.set_process(false) # Simulate a fracture that never reports completion.
		death.deaths.append({"split": -1.0, "bass": false})
	var fallback: Array = []
	s.cue_started.connect(func(cue: String, _options: Dictionary) -> void:
		if cue.begins_with("sting_"): fallback.append(cue))
	var at_finish: Array = []
	var park := not music_on and not wait_out
	var battle_players := []
	var music_players := m.get_child_count()
	b.finished.connect(func(_result: Dictionary) -> void:
		at_finish.append(m.starts + fallback.size())
		m.play_title()
		if park:
			s.play("hit")
			battle_players.append_array(s.get_children())
			b.park_stage()
		else:
			b.queue_free(), CONNECT_ONE_SHOT)
	b._end_flow()
	await card.end_shown
	_ok(b._final_explosion_pending() == long_death and m.starts + fallback.size() == (0 if long_death else 1),
		"2659: the end card is ready without interrupting a pending death or replaying a settled result")
	if wait_out:
		# The card appears 1.2 s into the wait. Do not Continue until the real-time cap has passed.
		await create_timer(2.0, true, false, true).timeout
		_ok(b._final_explosion_pending() and m.starts + fallback.size() == 1,
			"2734: a stuck explosion cannot block the automatic result sound (music=%s)" % music_on)
	b._on_action(action, null)
	await _frames(3)
	if park:
		_ok(b.stage_parked and not battle_players.is_empty() and battle_players.all(func(p): return not is_instance_valid(p))
			and s.active.is_empty(), "3055: parking stops battle voices and forgets transferred players")
		b.free()
	_ok(at_finish == [1] and not is_instance_valid(b) and m.starts == (1 if music_on else 0)
		and fallback == ([] if music_on else ["sting_loss"]),
		"2659: %s finishes with one result start (long death=%s, music=%s, at finish=%s)" % [action, long_death, music_on, at_finish])
	var carried := m._sting.playing
	if not music_on:
		# The extra player is the fallback on the tactical bus, not a muted copy of the fanfare.
		carried = false
		for player in m.get_children().slice(music_players):
			if player is AudioStreamPlayer and player.bus == "ui" and player.playing:
				carried = true
	_ok(carried == (action == "continue"),
		"2659: only Continue keeps the result playing on the title (action=%s, music=%s)" % [action, music_on])
	m.release()
	m.free()


func _hull_mend_5293(s: Sfx) -> void:
	for spec: Array in [["chorus", "hull_mend_chorus_2c"], ["eclipse", "hull_mend_eclipse_2c"]]:
		var fac := str(spec[0]); var pool_name := str(spec[1]); var pool: Array = s.clips.get(pool_name, [])
		_ok(pool.size() == 4, "5293 %s pool has all 4 Pack A takes (%d)" % [pool_name, pool.size()])
		var prev: AudioStream = null; var seen: Array = []
		for i in 64:
			s.stop_all(); heard.clear(); s.play("hull_mend", {"variant": fac, "pos": Vector3.ZERO, "gain": 0.25, "gap_key": "turn_mend"})
			var vs: Array = s.by_cue.get("hull_mend", []); var ok_v: bool = vs.size() == 1 and ((vs[0] as Dictionary)["players"] as Array).size() == 1
			var st: AudioStream = ((vs[0] as Dictionary)["players"] as Array)[0].stream if ok_v else null
			var span: float = float((vs[0] as Dictionary)["end"]) - float((vs[0] as Dictionary)["start"]) if ok_v else 0.0
			_ok(ok_v and pool.has(st) and st.get_length() > 0.70 and is_equal_approx(span, st.get_length() + 0.05) and (i == 0 or st != prev), "5293 %s take %d: 1 layer, full Pack A duration, alternates" % [fac, i])
			prev = st
			if st != null and not seen.has(st): seen.append(st)
		_ok(seen.size() == 4, "5293 %s visits all 4 Pack A takes (%d)" % [fac, seen.size()])
	var orig_clips: Dictionary = s.clips
	for spec: Array in [["chorus", "hull_mend_chorus_2c"], ["eclipse", "hull_mend_eclipse_2c"]]:
		var partial: Dictionary = orig_clips.duplicate(); partial.erase(str(spec[1])); s.clips = partial; s.stop_all(); heard.clear()
		s.play("hull_mend", {"variant": str(spec[0]), "pos": Vector3.ZERO, "gain": 0.25, "gap_key": "turn_mend"})
		_ok(heard.is_empty() and (s.by_cue.get("hull_mend", []) as Array).is_empty() and (s.by_cue.get("shd_raise", []) as Array).is_empty(), "5293 %s late load silent" % str(spec[0]))
	s.clips = orig_clips; s.stop_all(); heard.clear(); s.set_on(false)
	s.play("hull_mend", {"variant": "chorus", "pos": Vector3.ZERO, "gain": 0.25, "gap_key": "turn_mend"})
	_ok(heard.is_empty() and (s.by_cue.get("hull_mend", []) as Array).is_empty(), "5293 sound off starts nothing")
	s.set_on(true); s.stop_all(); heard.clear(); s.set_effects_volume(0.0)
	s.play("hull_mend", {"variant": "eclipse", "pos": Vector3.ZERO, "gain": 0.25, "gap_key": "turn_mend"})
	var evs: Array = s.by_cue.get("hull_mend", [])
	_ok(AudioServer.is_bus_mute(AudioServer.get_bus_index("battle_sfx")) and AudioServer.get_bus_send(AudioServer.get_bus_index("impacts")) == &"battle_sfx" and evs.size() == 1 and ((evs[0] as Dictionary)["players"] as Array)[0].bus == &"impacts", "5293 Effects=0 mutes bus separately from voice count")
	s.set_effects_volume(1.0); s.stop_all(); heard.clear()


# Issue 5333 (SFX-2C-SLICE2): verify all 11 Pack A identity/gap SFX roles and zero locked keeper overwrites.
func _pack_a_slice2_5333(s: Sfx) -> void:
	var roles := [
		["hull_mend", "chorus", "hull_mend_chorus_2c", 4, "impacts", 0],
		["hull_mend", "deathless", "hull_mend_eclipse_2c", 4, "impacts", 0],
		["burn_tick", "", "dmg_fire_tick_2c", 4, "impacts", 0],
		["lance_charge", "voidsworn.lance", "lance_charge_sunward_2c", 4, "weapons", 1],
		["torp", "hegemony.torp", "wep_directorate_torp_2c", 3, "weapons", 2],
		["torp", "deathless.torp", "wep_eclipse_torp_2c", 3, "weapons", 2],
		["torp_sac", "", "wep_chorus_torp_sac_2c", 4, "weapons", 2],
		["torp_rocket", "corsair.htorp", "wep_hullbreaker_htorp_2c", 3, "weapons", 2],
		["nova_release", "voidsworn", "nova_release_sunward_2c", 4, "weapons", 3],
		["boss_lock", "voidsworn", "boss_lock_sunward_2c", 3, "impacts", 3],
		["ui_refuse", "", "ui_refuse_2c", 4, "ui", 1],
	]
	var total_takes := 0
	for row: Array in roles:
		var cid := str(row[0]); var vkey := str(row[1]); var set_key := str(row[2])
		var want_n := int(row[3]); var want_bus := str(row[4]); var want_pri := int(row[5])
		var pool: Array = s.clips.get(set_key, [])
		total_takes += pool.size()
		_ok(pool.size() == want_n, "5333 %s has %d Pack A takes (%d)" % [set_key, want_n, pool.size()])
		var cue: Dictionary = s.cues.get(cid, {})
		var branch: Dictionary = cue if vkey.is_empty() else cue.get("variants", {}).get(vkey, {})
		var layers: Array = branch.get("layers", [])
		_ok(str(cue.get("bus", "")) == want_bus and int(cue.get("pri", -1)) == want_pri
			and layers.size() == 1 and str(layers[0].get("s", "")) == set_key
			and is_equal_approx(float(layers[0].get("r", 0.0)), 1.0)
			and (vkey.is_empty() or bool(branch.get("replace", false))),
			"5333 %s:%s routes cleanly to %s on %s pri %d at r=1.0" % [cid, vkey, set_key, want_bus, want_pri])
	_ok(total_takes == 40, "5333 all 11 Pack A sets load 40 new takes (%d)" % total_takes)
	# Locked keepers stay untouched on their existing routes.
	_ok(str(s.cues["torp_rocket"]["variants"]["corsair.torp"]["layers"][0]["s"]) == "wep_hullbreaker_rockets_b",
		"5333 corsair.torp preserves locked wep_hullbreaker_rockets_b")
	_ok(str(s.cues["dmg_breach_vent"]["layers"][0]["s"]) == "dmg_breach_vent",
		"5333 dmg_breach_vent stays untouched on hull breaches")
	_ok(str(s.cues["torp_heavy"]["variants"]["voidsworn.torp"]["layers"][0]["s"]) == "wep_sunward_torp_launch",
		"5333 voidsworn.torp preserves locked wep_sunward_torp_launch")
	_ok(str(s.cues["lance_dark"]["variants"]["deathless.nlance"]["layers"][0]["s"]) == "wep_eclipse_nlance",
		"5333 deathless.nlance preserves locked wep_eclipse_nlance")
	_ok(not s.clips.has("torpSac"), "5333 retired legacy torpSac clip set is removed")
	# ui_refuse contract: OrdersKit PRESS_CUE, UI-only bank load, gap 0.08, and battle._blocked_by_open_plan().
	_ok(Kit.press_cue("refuse") == "ui_refuse" and is_equal_approx(float(s.cues["ui_refuse"]["gap"]), 0.08),
		"5333 OrdersKit PRESS_CUE['refuse'] maps to ui_refuse (gap 0.08)")
	var ui_sfx := Sfx.new()
	ui_sfx.only = "ui_"
	root.add_child(ui_sfx)
	await process_frame
	_ok(ui_sfx.cues.has("ui_refuse") and (ui_sfx.clips.get("ui_refuse_2c", []) as Array).size() == 4,
		"5333 ui_refuse loads in UI-only Sfx bank with all 4 takes")
	ui_sfx.free()
	var b := QuietBattle.new()
	var hud_stub := HudEar.new()
	b.sfx = s
	b.hud = hud_stub
	b.plan = {"q": 1, "r": 0}
	root.add_child(b)
	root.add_child(hud_stub)
	s.stop_all(); heard.clear()
	var blocked: bool = b._blocked_by_open_plan()
	_ok(blocked and heard == ["ui_refuse"], "5333 _blocked_by_open_plan plays ui_refuse (%s)" % str(heard))
	b.free(); hud_stub.free()
	s.stop_all(); heard.clear()


# Issue 5335 (SFX-2C-SLICE3A): verify all 24 non-PD Pack C 6-faction parity SFX roles (58 takes) and hooks.
func _pack_c_slice3a_5335(s: Sfx) -> void:
	var roles := [
		["nova_release", "hegemony", "nova_release_directorate_2c", 4, "weapons", 3],
		["nova_release", "deathless", "nova_release_eclipse_2c", 4, "weapons", 3],
		["boss_lock", "hegemony", "boss_lock_directorate_2c", 3, "impacts", 3],
		["boss_lock", "deathless", "boss_lock_eclipse_2c", 2, "impacts", 3],
		["boss_charge", "voidsworn", "boss_charge_sunward_2c", 3, "weapons", 3],
		["boss_charge", "hegemony", "boss_charge_directorate_2c", 1, "weapons", 3],
		["boss_charge", "deathless", "boss_charge_eclipse_2c", 3, "weapons", 3],
		["dmg_turret_knockout", "ithar", "dmg_turret_knockout_glasswright_2c", 2, "impacts", 2],
		["dmg_turret_knockout", "deathless", "dmg_turret_knockout_eclipse_2c", 2, "impacts", 2],
		["dmg_turret_knockout", "chorus", "dmg_turret_knockout_chorus_2c", 2, "impacts", 2],
		["dmg_breach_shear", "ithar", "dmg_breach_shear_glasswright_2c", 1, "impacts", 2],
		["dmg_breach_shear", "deathless", "dmg_breach_shear_eclipse_2c", 2, "impacts", 2],
		["dmg_breach_shear", "chorus", "dmg_breach_shear_chorus_2c", 2, "impacts", 2],
		["dmg_engine_fail", "chorus", "dmg_engine_fail_chorus_2c", 1, "impacts", 2],
		["launch", "chorus", "ship_craft_launch_chorus_2c", 3, "weapons", 1],
		["launch", "ithar", "ship_craft_launch_glasswright_2c", 3, "weapons", 1],
		["launch", "deathless", "ship_craft_launch_eclipse_2c", 3, "weapons", 1],
		["gun_sq", "chorus.guns", "wep_craft_guns_chorus_2c", 3, "weapons", 1],
		["gun_sq", "ithar.guns", "wep_craft_guns_glasswright_2c", 3, "weapons", 1],
		["gun_sq", "deathless.guns", "wep_craft_guns_eclipse_2c", 3, "weapons", 1],
		["boom_m", "voidsworn", "boom_m_sunward_2c", 2, "explosions", 3],
		["boom_m", "hegemony", "boom_m_directorate_2c", 2, "explosions", 3],
		["boom_m", "corsair", "boom_m_hullbreaker_2c", 2, "explosions", 3],
		["boom_m", "deathless", "boom_m_eclipse_2c", 2, "explosions", 3],
	]
	var total_takes := 0
	for row: Array in roles:
		var cid := str(row[0]); var vkey := str(row[1]); var set_key := str(row[2])
		var want_n := int(row[3]); var want_bus := str(row[4]); var want_pri := int(row[5])
		var pool: Array = s.clips.get(set_key, [])
		total_takes += pool.size()
		_ok(pool.size() == want_n, "5335 %s has %d Pack C takes (%d)" % [set_key, want_n, pool.size()])
		var cue: Dictionary = s.cues.get(cid, {})
		var branch: Dictionary = cue.get("variants", {}).get(vkey, {})
		var layers: Array = branch.get("layers", [])
		_ok(str(cue.get("bus", "")) == want_bus and int(cue.get("pri", -1)) == want_pri
			and bool(branch.get("replace", false)) and layers.size() == 1
			and str(layers[0].get("s", "")) == set_key and is_equal_approx(float(layers[0].get("r", 0.0)), 1.0),
			"5335 %s:%s routes cleanly to %s on %s pri %d at r=1.0" % [cid, vkey, set_key, want_bus, want_pri])
	_ok(total_takes == 58, "5335 all 24 Pack C sets load 58 new takes (%d)" % total_takes)
	# Locked keepers stay untouched on their existing routes.
	for row: Array in [["voidsworn", "boom_l_sunward_waveh"], ["hegemony", "boom_l_directorate_waveh"],
			["corsair", "boom_l_hullbreaker_waveh"], ["deathless", "boom_l_eclipse_waveh"]]:
		_ok(str(s.cues["boom_l"]["variants"][str(row[0])]["layers"][0]["s"]) == str(row[1]),
			"5335 boom_l:%s preserves locked %s" % [str(row[0]), str(row[1])])
	_ok(str(s.cues["boom_m"]["variants"]["chorus"]["layers"][0]["s"]) == "boom_m_chorus_w4b"
		and str(s.cues["boom_m"]["variants"]["ithar"]["layers"][0]["s"]) == "boom_m_ithar_w4b",
		"5335 boom_m:chorus and boom_m:ithar preserve Wave 4B keepers")
	_ok(str(s.cues["gun_sq"]["variants"]["guns"]["layers"][0]["s"]) == "wep_craft_guns"
		and str(s.cues["launch"]["layers"][0]["s"]) == "ship_craft_launch",
		"5335 base craft guns and metal launch keepers stay intact")
	# Craft guns variant resolution across all 6 factions.
	for row: Array in [["chorus", "chorus.guns"], ["glasswrights", "ithar.guns"], ["eclipse", "deathless.guns"],
			["sunward", "guns"], ["meridian", "guns"], ["hullbreakers", "guns"]]:
		_ok(s.weapon_variant("gun_sq", str(row[0]), "guns") == str(row[1]),
			"5335 gun_sq:%s resolves to %s" % [str(row[0]), str(row[1])])
	# Non-metal damage variants resolve to their 2C streams while metal factions keep steel bases.
	for row: Array in [
			["dmg_turret_knockout", "glasswrights", "dmg_turret_knockout_glasswright_2c"],
			["dmg_turret_knockout", "eclipse", "dmg_turret_knockout_eclipse_2c"],
			["dmg_turret_knockout", "chorus", "dmg_turret_knockout_chorus_2c"],
			["dmg_turret_knockout", "sunward", "dmg_turret_knockout"],
			["dmg_breach_shear", "glasswrights", "dmg_breach_shear_glasswright_2c"],
			["dmg_breach_shear", "eclipse", "dmg_breach_shear_eclipse_2c"],
			["dmg_breach_shear", "chorus", "dmg_breach_shear_chorus_2c"],
			["dmg_breach_shear", "meridian", "dmg_breach_shear_metal"],
			["dmg_engine_fail", "chorus", "dmg_engine_fail_chorus_2c"],
			["dmg_engine_fail", "hullbreakers", "dmg_engine_fail_long"],
			["dmg_engine_fail", "glasswrights", "dmg_engine_fail_long"]]:
		s.stop_all(); s.last.clear()
		s.play(str(row[0]), {"pos": Vector3.ZERO, "variant": str(row[1])})
		var vs: Array = s.by_cue.get(str(row[0]), [])
		var pool: Array = s.clips.get(str(row[2]), [])
		var ok_stream: bool = vs.size() == 1 and ((vs[0] as Dictionary)["players"] as Array).any(func(p: Variant) -> bool: return p.stream in pool)
		_ok(ok_stream, "5335 %s for %s plays %s" % [str(row[0]), str(row[1]), str(row[2])])
	# Boss lock variants (Meridian / Eclipse) and wing launch carrier faction variants via battle.gd hooks.
	var b := QuietBattle.new()
	var lfx := LaterFxStub.new()
	var carrier_node := Node.new()
	b.sfx = s
	b.gfx = lfx
	b.board = Board.new()
	root.add_child(b)
	b.add_child(b.board)
	b.add_child(lfx)
	b.add_child(carrier_node)
	var seen_opts: Array = []
	var watch_opts := func(cname: String, o: Dictionary) -> void: seen_opts.append([cname, str(o.get("variant", ""))])
	s.cue_started.connect(watch_opts)
	for row: Array in [["meridian", "hegemony", "boss_lock_directorate_2c"], ["eclipse", "deathless", "boss_lock_eclipse_2c"]]:
		s.stop_all(); s.last.clear(); seen_opts.clear(); b._blast_lock_sig = ""
		b.VU = {"boss_u": {"id": "boss_u", "fac": str(row[0]), "side": "enemy"}}
		b.V = {"locked_blast": {"shooter": "boss_u", "center": {"q": 2, "r": 1}, "due_round": 2}}
		b._note_blast_lock(true)
		var lvs: Array = s.by_cue.get("boss_lock", [])
		var lpool: Array = s.clips.get(str(row[2]), [])
		var lock_ok: bool = seen_opts == [["boss_lock", str(row[1])]] and lvs.size() == 1 and ((lvs[0] as Dictionary)["players"] as Array).any(func(p: Variant) -> bool: return p.stream in lpool)
		_ok(lock_ok, "5335 _note_blast_lock routes %s to boss_lock:%s (%s)" % [str(row[0]), str(row[1]), str(seen_opts)])
	for row: Array in [["chorus", "chorus", "ship_craft_launch_chorus_2c"], ["glasswrights", "ithar", "ship_craft_launch_glasswright_2c"],
			["eclipse", "deathless", "ship_craft_launch_eclipse_2c"], ["sunward", "voidsworn", "ship_craft_launch"]]:
		var sv := ShipView.new(); sv.set_process(false); b.add_child(sv)
		b.views = {"w0": sv}
		b.VU = {"car0": {"id": "car0", "fac": str(row[0])}}
		# Immediate branch (no launch_run).
		lfx.carrier_stub = null; s.stop_all(); s.last.clear(); seen_opts.clear()
		b._launch_wing("car0", "w0", Vector3.ZERO)
		var lpool: Array = s.clips.get(str(row[2]), [])
		var lv0: Array = s.by_cue.get("launch", [])
		var imm_ok: bool = seen_opts == [["launch", str(row[1])]] and lv0.size() == 1 and ((lv0[0] as Dictionary)["players"] as Array).any(func(p: Variant) -> bool: return p.stream in lpool)
		# Delayed departure branch (_at_fx callback with launch_run meta).
		lfx.now = 1.0; lfx.queue.clear(); lfx.booked.clear()
		carrier_node.set_meta("launch_run", {"leave": 1.2, "arrive": 2.0, "p": Vector3(5, 0, 0)})
		lfx.carrier_stub = carrier_node; s.stop_all(); s.last.clear(); seen_opts.clear()
		b._launch_wing("car0", "w0", Vector3.ZERO)
		lfx.advance(1.3)
		var lv1: Array = s.by_cue.get("launch", [])
		var del_ok: bool = seen_opts == [["launch", str(row[1])]] and lv1.size() == 1 and ((lv1[0] as Dictionary)["players"] as Array).any(func(p: Variant) -> bool: return p.stream in lpool)
		_ok(imm_ok and del_ok, "5335 _launch_wing routes %s to launch:%s (%s)" % [str(row[0]), str(row[1]), str(row[2])])
		sv.free()
	s.cue_started.disconnect(watch_opts)
	b.free()
	s.stop_all(); heard.clear()


func _shield_recovery_2366(s: Node) -> void:
	s.stop_all()
	heard.clear()
	var battle := QuietBattle.new()
	battle.sfx = s
	battle.bot = true
	var ship := ShipView.new()
	ship.position = Vector3(12, 0, 18)
	battle.views["p"] = ship
	var batch := {"events": [], "view": {"units": [{"id": "p", "shp": 6.0}]}}
	# Loading a ship with shields present does not raise them audibly.
	await battle._play_batch(batch)
	battle.disp["p"] = {"shp": 3.0}
	await battle._play_batch(batch)
	battle.disp["p"]["shp"] = 0.0
	batch["view"]["units"][0]["shieldOff"] = true
	await battle._play_batch(batch)
	batch["view"]["units"][0]["shieldOff"] = false
	batch["view"]["units"][0]["shp"] = 0.75
	await battle._play_batch(batch)
	_ok(not heard.has("shd_raise"), "2366 no shield raise on arrival, top-up, disabled generator or sub-point recovery")
	battle.disp["p"]["shp"] = 0.75
	batch["view"]["units"][0]["shp"] = 1.0
	await battle._play_batch(batch)
	var voices: Array = s.by_cue.get("shd_raise", [])
	_ok(heard.count("shd_raise") == 1 and voices.size() == 1 and voices[0].pos == ship.visual_position()
		and voices[0].players[0].playing and voices[0].players[0].stream in s.clips["shd_raise"],
		"2366 crossing one shield point starts the recorded keeper at the ship")
	# Clear the voice cap and gap so they cannot hide a duplicate cue on the next batch.
	s.stop_all()
	battle.disp["p"]["shp"] = 1.0
	await battle._play_batch(batch)
	_ok(heard.count("shd_raise") == 1, "2366 an already raised shield does not retrigger")
	ship.free()
	battle.free()
	s.stop_all()
	heard.clear()


# ---------------------------------------------------------------- issue 1448: wiring, no new sounds
# Campaign screens click (one shared hook, OrdersKit.watch_sound), the built ui_reward and ui_boss cues play, a battle
# ends on one sound, and the battle music hears gunfire (shots) and counts close enemies by true hex distance.
func _press(c: Control) -> void:
	c.emit_signal("pressed")

func _pressables(under: Node) -> Array:
	var out: Array = []
	for n in under.find_children("*", "Control", true, false):
		if (n is BaseButton or (n.has_signal("pressed") and "disabled" in n)) and (n as Control).is_visible_in_tree():
			out.append(n)
	return out

func _unwired(under: Node) -> Array:
	return _pressables(under).filter(func(n): return not n.has_meta("kit_sound") and not n.has_meta("kit_silent")).map(func(n): return str(n.get("text")) if "text" in n else n.get_class())

func _issue_1448(sfx_node: Node, real_music: Node) -> void:
	var ear := UiEar.new()
	root.add_child(ear)
	var old_sound = Kit.sound
	Kit.sound = ear
	# 1. the hook itself: a plain button and a choice well added under a watched root click and hover; a maker's own
	# role sticks; kit_silent opts out; a button outside the root is left alone
	var host := Control.new()
	root.add_child(host)
	Kit.watch_sound(host)
	var plain := Button.new()
	host.add_child(plain)
	var well := ChoiceScript.new()
	host.add_child(well)
	var ruled := Button.new()
	Kit.wire_sound(ruled, "reward")
	host.add_child(ruled)
	var quiet := Button.new()
	quiet.set_meta("kit_silent", true)
	host.add_child(quiet)
	var outside := Button.new()
	root.add_child(outside)
	ear.heard.clear()
	_press(plain); plain.mouse_entered.emit(); _press(well); _press(ruled); _press(quiet); _press(outside)
	_ok(ear.heard == ["ui_click", "ui_hover", "ui_click", "ui_reward"], "the shared hook: a plain button clicks and hovers, a choice well clicks, a reward confirm chimes, opted-out and outside buttons stay silent (%s)" % str(ear.heard))
	host.free(); outside.free()
	# 2. the real campaign screens: every button and choice is wired, and a press plays its cue
	root.size = Vector2i(1920, 1080)
	var C = Campaign.new()
	_ok(C.load_tables() == "", "1448 campaign tables load")
	C.persist_on = false; C.fixed_clock = true; C.teaching_tips = false
	var ui = CampaignUI.new()
	root.add_child(ui); ui.bind(C); ui.use_3d_map = false
	await process_frame
	C.rng.rnd_seed(868)
	var adm := ""
	for id in C.ADMIRALS:
		if str(C.ADMIRALS[id].get("fac", "")) == "sunward": adm = str(id); break
	C.newRun(adm, "sunward"); C.modal_d = null
	var screens := {}
	C.mapScreen(); await _frames(4)
	screens["map"] = [_pressables(ui).size(), _unwired(ui)]
	ear.heard.clear()
	var route = ui._routes[0]["id"] if not ui._routes.is_empty() else ""
	var rb: Array = ui.find_children("Route*", "Button", true, false)
	if not rb.is_empty(): _press(rb[0])
	var jb: Array = ui.find_children("JumpAction", "Button", true, false)
	_ok(not rb.is_empty() and ear.heard.has("ui_click") and not jb.is_empty() and str(jb[0].get_meta("kit_sound", "")) == "primary", "1448 map: a route row clicks and the jump button confirms (%s, route %s)" % [str(ear.heard), str(route)])
	C.fleetScreen("map"); await _frames(4)
	screens["fleet"] = [_pressables(ui).size(), _unwired(ui)]
	ear.heard.clear()
	var fl: Array = _pressables(ui.fleet_manifest) if is_instance_valid(ui.fleet_manifest) else []
	if not fl.is_empty(): _press(fl[0])
	_ok(not fl.is_empty() and not ear.heard.is_empty() and str(ear.heard[0]).begins_with("ui_"), "1448 fleet: a fleet page button plays a ui cue (%s)" % str(ear.heard))
	var yard = null
	for col in C.RUN["map"]["cols"]:
		for n in col:
			if yard == null and str(n.get("type", "")) == "shipyard": yard = n
	if yard != null:
		C.RUN["credits"] = 5000
		C.shipyardScreen(yard); await _frames(4)
		screens["shipyard"] = [_pressables(ui).size(), _unwired(ui)]
		for tb in ui.find_children("*", "Button", true, false):
			if tb.has_meta("offer_hex") and not tb.disabled:
				_press(tb); await _frames(2); break
		var buys: Array = _pressables(ui).filter(func(n): return str(n.get_meta("kit_sound", "")) == "purchase" and not bool(n.get("disabled")))
		ear.heard.clear()
		if not buys.is_empty(): _press(buys[0])
		_ok(not buys.is_empty() and ear.heard.has("ui_purchase") and not ear.heard.has("ui_confirm"), "a shipyard purchase plays its own cue, not the plain confirm (%d buy buttons, %s)" % [buys.size(), str(ear.heard)])
	else:
		_ok(false, "1448 a shipyard stop exists on the first map")
	C.mapScreen(); await _frames(2)
	C.act("enterNode", "0-0"); C.stub_resolve("win")
	C.ACT_c3continue(); await _frames(4)
	var reward_ok := C.modal_d != null and str(C.modal_d["kind"]) == "victory"
	screens["reward"] = [_pressables(ui).size(), _unwired(ui)]
	var takes: Array = _pressables(ui).filter(func(n): return str(n.get_meta("kit_sound", "")) == "reward" and not bool(n.get("disabled")))
	ear.heard.clear()
	if not takes.is_empty(): _press(takes[0])
	_ok(reward_ok and not takes.is_empty() and ear.heard.has("ui_reward") and not ear.heard.has("ui_confirm"), "1448 reward: choosing salvage chimes ui_reward, not the plain confirm (%s)" % str(ear.heard))
	# number keys in a dialog sound like the button they press
	var picked := false
	for k in 6:
		await _frames(3)
		if C.modal_d == null: break
		var on = (C.modal_d["acts"] as Array).filter(func(a): return a[2] == 1)
		var ri := -1
		for i in mini(9, on.size()):
			if str(on[i][0]) in CampaignUI.REWARD_ACTS: ri = i; break
		if ri < 0: break
		ear.heard.clear()
		var e := InputEventKey.new(); e.keycode = KEY_1 + ri; e.pressed = true
		# Issue 1402 layout A: on the wreck ledger a number key only picks a wreck; Enter is the key that takes it.
		var ledger = ui.get("_wreck_ledger")
		if ledger != null and is_instance_valid(ledger) and ledger.is_visible_in_tree(): e.keycode = KEY_ENTER
		ui._unhandled_input(e)
		picked = ear.heard.has("ui_reward")
		break
	_ok(picked or C.modal_d == null, "1448 a number key that takes a reward chimes too (%s)" % str(ear.heard))
	# the player-path recorder presses the real button for a campaign choice, so its recordings carry the cue (SND1C's
	# reward picks were silent: the recorder called the action under the button)
	# Start a fresh offer so the recorder can exercise a real choice even if the key ended the last one.
	if C.modal_d == null:
		C.RUN["reward"] = {"kind": "mod", "stage": "pick", "modOffer": ["prow"], "rw": {"k": "mod"}, "wrecks": [], "relics": []}
		C.resumeReward()
	var rec := ""
	for k in 6:
		await _frames(3)
		if C.modal_d == null: break
		var ra = (C.modal_d["acts"] as Array).filter(func(a): return a[2] == 1 and str(a[0]) in CampaignUI.REWARD_ACTS)
		if ra.is_empty(): break
		ear.heard.clear()
		var pressed := PlayerPath.press_act(ui, str(ra[0][0]), str(ra[0][1]))
		rec = "%s %s pressed=%s heard=%s" % [ra[0][0], ra[0][1], pressed, str(ear.heard)]
		_ok(pressed and ear.heard.has("ui_reward"), "1448 the recorder presses the reward button and the recording hears ui_reward (%s)" % rec)
		break
	_ok(rec != "", "1448 a reward choice is left for the recorder check")
	_ok(not PlayerPath.press_act(ui, "noSuchAct", ""), "1448 the recorder falls back when no button carries the action")
	var bad := []
	for sc in screens:
		if screens[sc][0] == 0 or not (screens[sc][1] as Array).is_empty(): bad.append("%s: %d pressable, unwired %s" % [sc, screens[sc][0], str(screens[sc][1])])
	_ok(bad.is_empty(), "1448 map, fleet, shipyard and reward: every button and choice plays a ui cue (%s)" % str(bad))
	print("AUDIO 1448 SCREENS " + ", ".join(screens.keys().map(func(k): return "%s=%d" % [k, screens[k][0]])))
	ui.free()
	# 3. the Career screen
	var S = StoryScript.new()
	root.add_child(S)
	S.career.persist = false
	S.career.P = Career.default_profile()
	var scr = S.open_career()
	await _frames(3)
	var cu: Array = _unwired(scr) if scr != null else ["no screen"]
	var close_role := ""
	if scr != null:
		for b in scr.find_children("Close", "Button", true, false): close_role = str(b.get_meta("kit_sound", ""))
	_ok(scr != null and _pressables(scr).size() > 0 and cu.is_empty() and close_role == "back", "1448 Career: every tab and button plays a ui cue, Close plays back (%s, close %s)" % [str(cu), close_role])
	S.free()
	# 4. ui_boss when a boss or Hunter fight is entered, not for an ordinary fight
	var hostc := QuietHost.new()
	root.add_child(hostc)
	hostc.C = Campaign.new()
	var boss_heard := []
	for cfg in [{"kind": "boss"}, {"kind": "elite", "hunter": {"name": "x"}}, {"kind": "battle"}]:
		ear.heard.clear(); hostc.in_battle = false; hostc.C.pending_battle = cfg
		hostc._on_battle()
		boss_heard.append(ear.heard.has("ui_boss"))
	_ok(boss_heard == [true, true, false], "1448 ui_boss plays on entering a boss or Hunter fight, not an ordinary one (%s)" % str(boss_heard))
	hostc.free()
	# 5. one end sound: the music fanfare, or the synth sting only when the music cannot play
	var b := QuietBattle.new()
	root.add_child(b) # Playback rejects stale work after a battle leaves the tree.
	b.sfx = sfx_node
	var hud_ear := HudEar.new()
	root.add_child(hud_ear)
	b.hud = hud_ear
	var me := MusicEar.new()
	root.add_child(me)
	b.music = me
	heard.clear()
	var r1: String = b._end_sound(true)
	await create_timer(0.05).timeout
	_ok(r1 == "music" and me.stings == ["victory"] and not heard.has("sting_win"), "1448 a won battle with music on plays the fanfare only, no synth sting (%s, %s)" % [r1, str(heard)])
	me.plays = false; heard.clear()
	var r2: String = b._end_sound(false)
	await create_timer(0.05).timeout
	_ok(r2 == "sting" and heard.has("sting_loss"), "1448 with the music unable to play, the synth sting stands in (%s, %s)" % [r2, str(heard)])
	real_music.set_on(false)
	_ok(not real_music.victory(false), "1448 the real music player reports no fanfare while music is off")
	real_music.set_on(true)
	# 6. the music hears gunfire: hits this round go in as shots, a new round clears them; close is true hex distance
	b.V = {"round": 1, "units": [
		{"id": "p", "side": "player", "dead": false, "squadron": false, "flagship": true, "hp": 100, "maxHp": 100, "q": 0, "r": 0},
		{"id": "e1", "side": "enemy", "dead": false, "squadron": false, "flagship": false, "hp": 100, "maxHp": 100, "q": 3, "r": -3},
		{"id": "e2", "side": "enemy", "dead": false, "squadron": false, "flagship": false, "hp": 100, "maxHp": 100, "q": 2, "r": 2},
		{"id": "e3", "side": "enemy", "dead": false, "squadron": false, "flagship": false, "hp": 100, "maxHp": 100, "q": -3, "r": 3}]}
	for i in 5:
		await b._play_event({"t": "hit", "unit": "e1", "target": null, "shield": 0, "hull": 3, "crit": false})
	b._music_feed()
	var f1: Dictionary = me.fed[-1]
	b.bot = true   # the round banner waits on the battle's pacing table, which a headless battle never loads
	await b._play_event({"t": "round", "round": 1})
	b._music_feed()
	var f2: Dictionary = me.fed[-1]
	_ok(int(f1.get("shots", -1)) == 5 and int(f2.get("shots", -1)) == 0, "1448 music gets this round's hits as shots, cleared each round (%s then %s)" % [str(f1.get("shots")), str(f2.get("shots"))])
	# a real grouped volley through _play_batch (Artoo, PR 1478): the fire event takes its hits with it, so they are
	# counted there; then a round reset in the next batch clears them before that round's own volley
	b.music_hits = 0
	var hit := {"t": "hit", "unit": "p", "target": "e1", "shield": 0, "hull": 3, "crit": false}
	var view: Dictionary = b.V
	await b._play_batch({"events": [{"t": "fire", "unit": "p", "target": "e1", "kind": "volley"}, hit, hit, {"t": "system", "unit": "e1", "target": "e1"}, hit], "view": view})
	b._music_feed()
	var g1: Dictionary = me.fed[-1]
	await b._play_batch({"events": [{"t": "round", "round": 1}, {"t": "fire", "unit": "p", "target": "e1", "kind": "volley"}, hit], "view": view})
	b._music_feed()
	var g2: Dictionary = me.fed[-1]
	_ok(int(g1.get("shots", -1)) == 3 and int(g2.get("shots", -1)) == 1, "1448 a grouped volley's hits reach the music once each, and a new round starts the tally again (%s then %s)" % [str(g1.get("shots")), str(g2.get("shots"))])
	# e1 and e3 are 3 hex steps away (the old |dq|+|dr| read 6 and missed them); e2 is 4 away (the old sum read 4, close)
	_ok(int(f1.get("close", -1)) == 2, "1448 close counts the two enemies 3 hexes away and not the one 4 away (%s)" % str(f1.get("close")))
	var lift: float = real_music.feed(f1)
	var flat: float = real_music.feed({"close": f1["close"], "shots": 0, "hull": f1["hull"], "flagship": f1["flagship"], "mine": f1["mine"], "enemy": f1["enemy"]})
	_ok(lift > flat + 0.05, "1448 gunfire lifts the real music intensity (%.2f with fire, %.2f without)" % [lift, flat])
	b.free(); me.free(); hud_ear.free()
	Kit.sound = old_sound
	ear.free()

func _frames(n := 3) -> void:
	for i in n:
		await process_frame
