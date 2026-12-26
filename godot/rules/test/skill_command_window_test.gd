# Issue 4726. Fire the same shot with and without the skill, down to the last die.
#   godot --headless --path godot --script res://rules/test/skill_command_window_test.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
const KEYS := ["malek:A:2:0", "sable:A:1:0", "sable:A:1:1", "aelith:cap:0"]
const EFFECTS := {"debtHunts": "side hits count as rear", "cutTurn": "cut and turn",
	"secondKnife": "the second knife comes free", "flightCast": "the flak cannot see the strike"}
const STATES := ["no Command", "active", "expired", "boss only", "enemy shooter", "wrong Command"]
var api = API.new()
var R
var failures := 0

func _init() -> void:
	var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R
	for key in KEYS:
		var before := failures
		for state in STATES: check_shot(key, state)
		if before == failures: print("ok    ", R.treeName(key), " in ", STATES.size(), " states")
	check_rounds()
	print("Issue 4726 Command windows: ", failures, " FAIL")
	quit(1 if failures else 0)

func want(ok: bool, msg: String) -> void:
	if ok: return
	failures += 1
	if failures <= 12: printerr("FAIL  ", msg)

func weapon(id: String, aim: int) -> Dictionary:
	var w: Dictionary = R.mkWeapon(id, "T", {})
	w.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": 1, "acc": aim, "r": 10, "opt": 10}, true)
	return w

func shoot(key: String, state: String, learned: bool, seed_n := 1, enemy := false) -> Dictionary:
	var skill: Dictionary = R.TREE_FX[key].merged({"key": key})
	var kind: String = skill["k"]
	var command := "scramble" if kind == "flightCast" else "hunt"
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "sunward", "fleet": ["warden"],
		"fac": "hullbreakers", "enemies": ["c_reaver"], "obj": "rout", "shape": "open", "map": "open",
		"dep": "line", "kind": "battle", "sector": 1})
	var B: Dictionary = R.B
	B["terrain"] = {}; R._tc = {}; B["round"] = 2 + seed_n % 10
	B["tree"] = [skill] if learned else []
	# The boss borrows Scramble too. With both records active only the player can benefit.
	if state in ["boss only", "enemy shooter"]:
		B["cmdE"] = {"id": command, "side": "enemy", "round": B["round"], "tier": 0}
	if state in ["active", "expired", "enemy shooter", "wrong Command"]:
		B["cmd"] = {"id": "iron" if state == "wrong Command" else command, "side": "player",
			"round": B["round"] - int(state == "expired"), "tier": 0}
	var u = R.alive("enemy" if enemy else "player")[0]
	var t = R.alive("player" if enemy else "enemy")[0]
	u.merge({"q": 8, "r": 6, "facing": 0, "abCd": 2}, true)
	t.merge({"q": 10 + seed_n % 4, "r": 6, "facing": 0, "hp": 9999.0, "maxHp": 9999.0, "armor": 0.5,
		"shp": 0, "shMax": 0, "sh": [0, 0, 0, 0], "weapons": [], "sec": null}, true)
	u["weapons"] = [weapon("autocannon", 999)]
	var wi := 0
	match kind:
		"debtHunts":
			# Mark both arms identically, even on the wrong side. Only a flank hit can change.
			t["facing"] = 1 if seed_n % 2 else 5
			u["treePreyRear"] = {"r": B["round"], "ids": [t["id"]]}; B["activeUnit"] = u   # the note counts while the ship is active
		"secondKnife":
			u["weapons"] = [weapon("torp", 0), weapon("torp", -999)]
			u["weapons"][0]["cdLeft"] = 2; wi = 1
		"flightCast":
			u = R.makeWing(u, {"q": 9, "r": 6}, "fighter")
			u.merge({"extra": true, "weapons": [weapon("autocannon", 999)], "hp": 999.0, "maxHp": 999.0}, true)
			t["weapons"] = [weapon("flak", 999)]; t["intercepts"] = 1
	R.events_on = true; R.events.clear(); R.rng.rnd_seed(seed_n)
	var forecast: Dictionary = R.expectedVs(u, u["weapons"][wi], t)
	want(R.fireWeapon(u, wi, t), "%s %s seed %d could not fire" % [kind, state, seed_n])
	R.flush_deferred()
	# The learned slot is the one input that differs. Keep all outputs, including treeStats and the log.
	var battle := B.duplicate(); battle.erase("tree")
	return {"battle": battle, "events": R.events.duplicate(true), "dice": R.rng.rng_u32(), "uid": R.UID,
		"forecast": forecast, "shooter": u, "target": t}

func check_shot(key: String, state: String) -> void:
	var active := state == "active"
	var enemy := state == "enemy shooter"
	var at := "%s %s: " % [R.treeName(key), state]
	var plain := shoot(key, state, false, 1, enemy)
	var shot := shoot(key, state, true, 1, enemy)
	var u = shot.shooter; var t = shot.target
	var kind: String = R.TREE_FX[key]["k"]
	var floats: Array = shot.events.filter(func(e): return e["t"] == "float" and e["text"].begins_with(R.treeName(key) + ": "))
	want(floats.size() == int(active), at + "skill floats %s" % [floats])
	if active and floats.size() == 1:
		want(floats[0].text == R.treeName(key) + ": " + EFFECTS[kind], at + "wrong skill text")
		want(floats[0].unit == (t.id if kind == "flightCast" else u.id), at + "skill named over the wrong ship")
	want(shot.battle.treeStats.get(key, 0) == int(active), at + "treeStats %s" % shot.battle.treeStats)
	match kind:
		"debtHunts":
			want(shot.forecast.quad in [1, 3] and shot.forecast.rear == active, at + "wrong flank forecast")
			want(t.hp < 9999 and (t.hp < plain.target.hp if active else t.hp == plain.target.hp), at + "wrong hull damage")
		"cutTurn":
			want(shot.forecast.quad == 2 and t.hp < 9999, at + "fixture needs a rear hit")
			want(R.z0(u.get("treeFreeTurn")) == int(active), at + "wrong free turn count")
		"secondKnife":
			want(t.hp == 9999 and u.weapons[1].fired, at + "fixture needs a miss from tube two")
			want(u.weapons[0].cdLeft == 2 and u.weapons[1].cdLeft == 2 - int(active), at + "wrong tube cooldown")
		"flightCast":
			var flak: Array = shot.events.filter(func(e): return e["t"] == "fire" and e["kind"] == "flak" and e["target"] == u.id)
			want(t.intercepts == int(active) and flak.size() == int(not active), at + "wrong flak response")
	if not active: want(shot == plain, at + "battle differs from the untrained control")

func check_rounds() -> void:
	var dice := RandomNumberGenerator.new(); dice.seed = 4726
	for i in 300:
		var key: String = KEYS[i % KEYS.size()]
		var seed_n := dice.randi()
		var state := "boss only" if dice.randi() % 2 else "no Command"
		var enemy := dice.randf() < 0.5
		var plain := shoot(key, state, false, seed_n, enemy)
		var shot := shoot(key, state, true, seed_n, enemy)
		for field in plain:
			if shot[field] != plain[field]:
				want(false, "%s %s enemy=%s seed %d changed %s without your Command" % [key, state, enemy, seed_n, field])
				return
	print("ok    300 paired random rounds without your Command, including dice")
