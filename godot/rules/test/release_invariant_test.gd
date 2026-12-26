extends SceneTree
## Issue 4667. A release VM can leave a bad number behind without logging a script error.
const API := preload("res://rules/battle_api.gd")
const Rules := preload("res://rules/rules.gd")
const Guard := preload("res://tools/ci/check_guard.gd")

var failures := 0
var api := API.new()
var rules: Rules


func _init() -> void:
	Guard.arm(self, "release_invariant_test")
	var error := api.load_rules()
	if error != "":
		printerr(error)
		quit(1)
		return
	rules = api.R
	api.round_saves = true
	_bad_numbers()
	_bad_round_start()
	_null_round_save()
	_bad_footprint()
	_winning_blow()
	_enemy_step()
	_exemptions()
	_clean_replays()
	print("release_invariant_test: ", failures, " failures")
	quit(int(failures > 0))


func _check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1


func _bad_numbers() -> void:
	var faults := [["hp", NAN], ["maxHp", INF], ["maxHp", -1], ["shp", -INF],
			["shMax", NAN], ["shMax", INF], ["q", NAN], ["r", -INF],
			["facing", INF], ["turnsLeft", NAN], ["round", NAN], ["round", INF],
			["round", 0], ["round", 1.5], ["round", null], ["side", "unknown"],
			["sh"], ["sh", null], ["sh", "1234"], ["sh", []], ["sh", [1, 2, 3]], ["sh", [1, 2, 3, 4, 5]],
			["sh", [null, 2, 3, 4]], ["sh", [1, "2", 3, 4]], ["sh", [1, 2, NAN, 4]], ["sh", [1, 2, 3, INF]]]
	for field in ["hp", "maxHp", "shp", "shMax", "q", "r", "facing", "turnsLeft"]:
		faults.append_array([[field], [field, null], [field, "1"]])
	for fault: Array in faults:
		api.new_battle_scenario("s1")
		var unit: Dictionary = rules.caps("enemy").back()
		var field: String = fault[0]
		var count := API._errors().count()
		if fault.size() == 1: unit.erase(field)
		elif field in ["round", "side"]: rules.B[field] = fault[1]
		else: unit[field] = fault[1]
		# A read must not run the postcondition. Use a mutation that won't consume the fault.
		var read_ok := is_same(api.unit(unit["id"]), unit) and api.phase == "player"
		api.set_undo(true)
		var view := api.view()
		_check(read_ok and api.phase == "halted" and field in api.halted and view.get("halt") == api.halted
				and view.get("phase") == "halted" and api.take_round_snapshot().is_empty() and API._errors().count() == count,
			"%s = %s halts and reports the reason without a logged error" % [field, var_to_str(fault[1]) if fault.size() > 1 else "missing"])


func _bad_round_start() -> void:
	# The start hook runs inside new_battle, before the first snapshot is packed.
	var count := API._errors().count()
	rules.hook_cb = func(kind: String, _u: Variant) -> void:
		if kind == "start": rules.caps("player")[0]["hp"] = NAN
	api.new_battle_scenario("s1")
	rules.hook_cb = null
	var ship: Dictionary = rules.caps("player")[0]
	var id: String = ship["id"]
	var reason := api.halted
	_check(api.phase == "halted" and "hp" in reason and id in reason and API._errors().count() == count,
		"silent bad hull at setup halts before the caller gets control")
	var halts := api.take_events().filter(func(e: Dictionary) -> bool: return e["t"] == "halt")
	var version := api.version
	var blocked := not api.order(id, "brace") and not api.rotate(id, 1)
	api.end_activation(id)
	api.ai_activate(id)
	_check(blocked and api.step().is_empty() and api.version == version and not ship["braced"]
			and halts == [{"t": "halt", "why": reason}] and api.view()["halt"] == reason,
		"one halt, no later orders, activations or steps")
	_check(api.take_round_snapshot().is_empty() and api.round_snap_round == 0,
		"the faulty round cannot be saved")
	api.new_battle_scenario("s1")
	var snap := api.take_round_snapshot()
	_check(api.phase == "player" and api.halted == "" and not snap.is_empty() and api.order(id, "brace"),
		"a fresh battle can save and accept that same order")
	if snap.is_empty(): return
	var decoded := API.Snap.unpack(snap["bytes"], snap["size"])
	decoded["root"]["B"]["units"][0]["shp"] = INF
	var bad := API.Snap.pack(decoded["root"])
	var why := api.restore_round(bad["bytes"], bad["size"], snap["fp"])
	_check(why != "" and why == api.halted and api.phase == "halted" and api.take_round_snapshot().is_empty()
			and API._errors().count() == count, "a corrupt restore reports failure and cannot be saved again")


func _null_round_save() -> void:
	# End the last activation so the round hook writes a null just before capture.
	api.new_battle_scenario("s1")
	var ship: Dictionary = rules.caps("player")[0]
	for u in rules.alive(): u["activated"] = not is_same(u, ship)
	var count := API._errors().count()
	rules.hook_cb = func(kind: String, _u: Variant) -> void:
		if kind == "round": ship["hp"] = null
	api.end_activation(ship["id"])
	rules.hook_cb = null
	_check(rules.B["round"] == 2 and ship["hp"] == null and api.phase == "halted" and "hp" in api.halted
			and not api.order(ship["id"], "brace") and api.take_round_snapshot().is_empty()
			and API._errors().count() == count, "null HP blocks the round two save and further orders without a logged error")


func _bad_footprint() -> void:
	api.new_battle_scenario("s9")
	var snap := api.take_round_snapshot()
	var board: Dictionary = rules.B
	var version := api.version
	var count := API._errors().count()
	for axis in ["q", "r", "facing"]:
		var state: Dictionary = API.Snap.unpack(snap["bytes"], snap["size"])["root"]
		var ship: Dictionary = state["B"]["units"][0]
		ship[axis] = INF if axis == "facing" else NAN
		var bad := API.Snap.pack(state)
		var why := api.restore_round(bad["bytes"], bad["size"], snap["fp"])
		_check(rules.hx2(ship) and why.contains("wrong shape") and is_same(board, rules.B)
				and api.version == version and api.phase == "player" and api.take_round_snapshot() == snap
				and API._errors().count() == count, "reject non-finite " + axis + " before relocating a two-hex ship")


func _winning_blow() -> void:
	# A lethal ram sets phase to over before the outer mutation returns.
	for fault in [1, null, NAN]:
		api.new_battle_scenario({"seed": 4667, "sector": 1, "kind": "battle", "fac": "meridian",
			"admiral": "vex", "fleet": ["harrow", "warden"], "enemies": ["h_picket"],
			"obj": "rout", "shape": "open", "map": "open", "dep": "line", "campaign": true})
		rules.B["terrain"].clear()
		var rammer: Dictionary = rules.caps("player")[0]
		var survivor: Dictionary = rules.caps("player")[1]
		var target: Dictionary = rules.caps("enemy")[0]
		rammer.merge({"q": 8, "r": 8, "facing": 0}, true)
		target.merge({"q": 10, "r": 8, "hp": 1, "shp": 0}, true)
		rules.syncShields(target)
		var count := API._errors().count()
		rules.hook_cb = func(kind: String, wreck: Variant) -> void:
			if kind == "death":
				wreck["turnsLeft"] = null
				survivor["hp"] = fault
		var won: bool = api.ram(rammer["id"]) and target["dead"] and rules.B["over"] == "win"
		rules.hook_cb = null
		if fault is int:
			_check(won and api.phase == "over" and survivor["hp"] == 1, "a winning ram exempts the wreck")
		else:
			_check(won and api.phase == "halted" and "hp" in api.halted and survivor["id"] in api.halted and api.view()["over"] == null
					and api.take_round_snapshot().is_empty() and API._errors().count() == count,
				"survivor hp = %s on the winning blow halts before settlement" % fault)


func _enemy_step() -> void:
	api.new_battle_scenario("s1")
	api.end_activation(rules.caps("player")[0]["id"])
	var count := API._errors().count()
	rules.hook_cb = func(kind: String, ship: Variant) -> void:
		if kind == "activation": ship["maxHp"] = -INF
	var events := api.step()
	rules.hook_cb = null
	events.append_array(api.take_events())
	var halts := events.filter(func(e: Dictionary) -> bool: return e["t"] == "halt")
	_check(api.phase == "halted" and "maxHp" in api.halted and API._errors().count() == count
			and halts.size() == 1 and api.step().is_empty(), "a silent enemy step fault halts exactly once")


func _exemptions() -> void:
	# A nested mutation can see a temporary value that the outer order repairs.
	api.new_battle_scenario("s1")
	var nested := []
	rules.hook_cb = func(kind: String, u: Variant) -> void:
		if kind == "order":
			var hp = u["hp"]
			u["hp"] = NAN
			api.set_undo(true)
			nested.append(api.halted)
			u["hp"] = hp
	api.order(rules.caps("player")[0]["id"], "brace")
	rules.hook_cb = null
	_check(nested == [""] and api.phase == "enemy" and api.halted == "", "only the outer leave validates")

	api.new_battle_scenario("t_debtsreserve")
	var reserve: Dictionary = api.unit(rules.B["treeReserve"][0])
	reserve["q"] = INF
	var ship: Dictionary = rules.caps("player")[0]
	ship["q"] = -100  # Off the board is not itself a fault.
	ship["shp"] = ship["shMax"] + 10  # Overshields are legal.
	api.set_undo(true)
	_check(rules.jt(reserve["treeOff"]) and api.phase == "player", "reserve, off-board hex and overshield")

	api.new_battle_scenario("s55")
	var wings := rules.alive().filter(func(u: Dictionary) -> bool: return u["isSq"])
	for wing: Dictionary in wings: wing["shp"] = NAN
	var enemies := rules.caps("enemy")
	enemies[0].merge({"dead": true, "hp": -10, "riseAt": 2, "r": INF}, true)
	enemies[1].merge({"fled": true, "q": NAN}, true)
	api.set_undo(true)
	_check(not wings.is_empty() and api.phase == "player", "wings, wrecks awaiting reassembly and fleeing ships")

	api.interactive_deployment = true
	api.new_battle_scenario("t_ecl_iterationswap")
	var targets: Array = api.view()["skill_target"]["targets"]
	var picked := api.pick_skill_target(targets[1]["id"])
	_check(picked and api.phase == "deployment" and api.take_round_snapshot().is_empty()
			and api.pick_skill_target(targets[2]["id"]) and api.phase == "player", "two-stage deployment")
	api.interactive_deployment = false


func _advance(battle: API, choice: int) -> Array:
	if battle.phase == "enemy": return battle.step()
	if battle._alt:
		var pending := battle._pendingP()
		var id = null if pending.is_empty() else pending[choice % pending.size()]["id"]
		if id == null or choice % 2 == 0 or not battle.order(id, "brace"):
			battle.end_activation(id)
	else:
		battle.end_turn()
	return battle.take_events()


func _clean_replays() -> void:
	var control := API.new()
	if control.load_rules() != "":
		_check(false, "control rules load")
		return
	control.hard_stop = false
	control.round_saves = true
	var rng := RandomNumberGenerator.new()
	rng.seed = 4667
	for scenario: String in ["s1", "s56", "t_debtsreserve"]:
		for run in 6:
			var battle_seed := -1 if run == 0 else rng.randi()
			api.new_battle_scenario(scenario, battle_seed)
			control.new_battle_scenario(scenario, battle_seed)
			var same := api.take_events() == control.take_events()
			for i in 100:
				if not same or api.phase == "over" or api.phase == "halted" or api.round_snap_round >= 3: break
				var choice := rng.randi()
				same = _advance(api, choice) == _advance(control, choice) and api.view() == control.view() \
					and rules.rng.rng_s == control.R.rng.rng_s and api.round_snap == control.round_snap
			_check(same and api.halted == "" and api.round_snap_round == 3 and not api.round_snap.is_empty(),
				"%s seed %d matches unguarded events, views, dice and saves to round three" % [scenario, rules.B["seed"]])
