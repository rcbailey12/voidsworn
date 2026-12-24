extends SceneTree
# Issue 4456 (Playtest 9 note 017): late in a crowded round the pace steps stacked until volleys played up to 23 times too
# fast, and a boss's big gun was over in a few frames. This check holds battle.gd _action_speed to its promises:
#  A. the resolver alone: never under 0.40 for 3 to 18 enemies deep in the round budget, first volley or later
#  B. bosses, Hunters, flagships, two-hex capitals and every nova keep the player's own Speed setting
#  C. hurrying the enemy stays as fast as PACE.skip, and your own turn keeps its pace
#  D. the same through the real _play_batch, _play_fire and _play_event, so a caller that goes round the resolver fails

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const LOOK := preload("res://world/board_look.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const FLOOR := 0.40   # written out here, so lowering the game's own number fails

class Probe extends "res://scenes/battle/battle.gd":
	var volleys: Array = []   # the pace each volley was held at
	var waits: Array = []     # the pace each plain wait ran at

	func _fx_wait(done: float, impacts: Array, sp: float, kills := false, cap := INF) -> float:
		volleys.append(sp)
		return super._fx_wait(done, impacts, sp, kills, cap)

	func wait(ms: float, skippable_cut := false) -> void:
		waits.append(speed)
		await super.wait(ms, skippable_cut)

# Answers a nova at once and keeps the pace it was given.
class NovaFx extends Node:
	var now := 0.0
	var paces: Array = []

	func nova(_id: String, _target: Vector3, pace := 1.0) -> float:
		paces.append(pace)
		return now

var failures := 0


func _init() -> void:
	GUARD.arm(self, "turn_pacing_pt9_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _crowd(b: Probe, foe: Dictionary, n: int) -> void:
	var units: Array = b.V["units"].filter(func(u: Dictionary) -> bool: return u["side"] == "player")
	for u: Dictionary in units:
		u["activated"] = true   # the enemy plays out the round: the tail pace
	for i in n:
		units.append(foe.merged({"id": foe["id"] if i == 0 else "crowd%d" % i}, true))
	b.V["units"] = units


func _resolver(b: Probe, foe: Dictionary) -> void:
	for n: int in [3, 8, 12, 18]:
		_crowd(b, foe, n)
		for used: float in [0.0, 7.0, 9.5, 60.0]:
			for step: String in ["enemy", "tail"]:
				var base: float = float(b.PACE[step]) * b._enemy_pace_k() * Battle._round_budget_k(used)
				for user: float in [1.0, 0.45]:
					b.user_speed = user
					for later: bool in [false, true]:
						var at := "%d enemies, %.1f s, %s, Speed %.2f, later volley %s" % [n, used, step, user, later]
						var got: float = b._action_speed({"side": "enemy"}, "volley", base, false, later)
						_check(got >= FLOOR and got <= user, "A: an escort's shot stays between 0.40 and the Speed setting (%s: %.3f)" % [at, got])
						for mark: String in ["boss", "hunter", "flagship", "two_hex"]:
							got = b._action_speed({"side": "enemy", mark: true}, "volley", base, false, later)
							_check(got == user, "B: a %s keeps the full pace (%s: %.3f)" % [mark, at, got])
						_check(b._action_speed({"side": "enemy"}, "nova", base, false, later) == user, "B: any nova keeps the full pace (%s)" % at)
						for kind: String in ["volley", "nova", "move"]:
							got = b._action_speed({"side": "enemy", "boss": true}, kind, base, true, later)
							_check(got > 0.0 and got <= float(b.PACE["skip"]), "C: a hurried boss %s is as fast as the skip pace (%s: %.3f)" % [kind, at, got])
	b.user_speed = 1.0
	for flag: bool in [false, true]:
		var mine := {"side": "player", "flagship": flag}
		_check(b._action_speed(mine, "volley", 1.0, false) == 1.0 and b._action_speed(mine, "volley", 1.0, false, true) == float(b.PACE["volley"]),
			"C: your own volleys keep today's pace (flagship %s)" % flag)


# One enemy activation of three volleys, deep in a crowded round, through the real batch playback.
func _batch(b: Probe, a: String, t: String, hurry: bool) -> Array:
	b.volleys.clear()
	b.waits.clear()
	b.pace_enemy[int(b.V["round"])] = 60.0
	b.skip = hurry
	var evs: Array = [{"t": "activation", "unit": a, "side": "enemy"}]
	for i in 3:
		evs.append({"t": "fire", "unit": a, "target": t, "kind": "battery", "name": "Test gun", "weapon": 0, "weapon_id": "",
			"shots": [true], "quad": 0, "pd": 0})
		evs.append({"t": "hit", "unit": a, "target": t, "quad": 0, "section": "mid", "shield": 1, "hull": 0, "crit": false})
	await b._play_batch({"events": evs, "view": {"units": []}})
	_check(b.volleys.size() == 3 and b.waits.size() >= 2, "D: three volleys and the turn's own waits played (%s, %s)" % [b.volleys, b.waits])
	return b.volleys + b.waits


func _run() -> void:
	LOOK.set_look("cine", false)
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		_check(false, error)
		quit(1)
		return
	api.new_battle_scenario("s1", 4456)
	api.R.B["terrain"].clear()
	var b := Probe.new()
	b.cine = "off"
	b.follow = false
	root.add_child(b)
	await b._begin(api)
	while b.opening or b.busy:
		await process_frame
	b._flag_hull_warned = true
	var a := str(api.R.alive("enemy")[0]["id"])
	var t := str(api.R.alive("player")[0]["id"])
	var foe: Dictionary = b.VU[a]
	foe.merge({"flagship": false, "hunter": false, "two_hex": false}, true)
	_resolver(b, foe)
	b.user_speed = 1.0
	_crowd(b, foe, 18)
	var seen := await _batch(b, a, t, false)
	_check(seen.all(func(x: float) -> bool: return x >= FLOOR and x < 1.0), "D: an escort is brisk but never under 0.40 (%s)" % [seen])
	var hurried := await _batch(b, a, t, true)
	_check(hurried.all(func(x: float) -> bool: return x <= float(b.PACE["skip"])), "D: hurrying keeps every step at the skip pace (%s)" % [hurried])
	for mark: String in ["boss", "hunter", "flagship", "two_hex"]:
		foe[mark] = true
		seen = await _batch(b, a, t, false)
		_check(seen.all(func(x: float) -> bool: return x == 1.0), "D: a %s plays its whole turn at full pace (%s)" % [mark, seen])
		foe[mark] = false
	var real = b.gfx
	var fx := NovaFx.new()
	b.gfx = fx
	for hurry: bool in [false, true]:
		b.speed = FLOOR
		b.skip = hurry
		await b._play_event({"t": "ability", "unit": a, "ab": "nova", "hex": {"q": 3, "r": 6}})
	b.gfx = real
	_check(fx.paces == [1.0, float(b.PACE["skip"])], "D: an escort's nova charges at full pace, or the skip pace when hurried (%s)" % [fx.paces])
	fx.free()
	b.free()
	if failures == 0:
		print("turn pacing: PASS (0.40 floor for 3 to 18 enemies; bosses, Hunters, flagships, capitals and novas at full pace; hurry still fast)")
	quit(0 if failures == 0 else 1)
