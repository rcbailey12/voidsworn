# Smoke test for the rules API (battle_api.gd): plays a scenario through the same calls the scene uses and prints the event counts.
#   godot --headless --path godot --script res://rules/test/api_smoke.gd -- [scenario]
extends SceneTree
# The JS port keeps JS shapes (untyped Dictionaries, JS-style numbers), so these warnings are expected here and silenced for this file only.
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "shadowed_variable", "shadowed_variable_base_class", "shadowed_global_identifier", "unused_variable", "unused_parameter", "integer_division", "narrowing_conversion", "confusable_local_declaration", "confusable_local_usage", "return_value_discarded", "incompatible_ternary")
const API = preload("res://rules/battle_api.gd")
func _init() -> void:
	var a := OS.get_cmdline_user_args(); var name := a[0] if a.size() > 0 else "s1"
	var api = API.new(); var err = api.load_rules()
	if err != "": printerr(err); quit(1); return
	var bad := _bad_calls()
	print("api smoke bad calls: ", "all refused" if bad.is_empty() else "FAIL " + str(bad))
	if not bad.is_empty(): quit(1); return
	api.new_battle_scenario(name)
	var counts := {}; var guard := 0; var think_max := 0.0
	while api.phase != "over" and guard < 2000:
		guard += 1
		var evs := []
		if api.phase == "player":
			var v = api.view(); var me = null
			for u in v.units:
				if u.side == "player" and not u.dead and not u.activated and not u.squadron: me = u; break
			if me == null: api.end_activation(); continue
			var states = api.reach(me.id)
			if states.size() > 1: api.move(me.id, states[states.size() / 2])
			for w in me.weapons:
				for t in v.units:
					if t.side == "enemy" and not t.dead and api.can_fire(me.id, w.i, t.id):
						api.fire(me.id, w.i, t.id); break
			if api.phase == "player": api.end_activation(me.id)
			evs = api.take_events()
		else:
			var t0 := Time.get_ticks_usec(); evs = api.step(); think_max = max(think_max, (Time.get_ticks_usec() - t0) / 1000.0)
		for e in evs: counts[e.t] = int(counts.get(e.t, 0)) + 1
	var v = api.view()
	print("api smoke ", name, ": ", api.phase, " ", v.over, " after round ", v.round, "; events ", counts, "; worst enemy step ", snappedf(think_max, 0.1), " ms; not ported: ", api.R.not_ported if api.R.not_ported != "" else "none")
	quit(0 if api.R.not_ported == "" else 3)

# Issue 4987: calls no button makes. Each is refused, and the battle, its undo, the dice, the events and the phase stay as they were.
func _bad_calls() -> Array[String]:
	var bad: Array[String] = []
	var api = API.new(); api.load_rules(); api.round_saves = true
	api.new_battle_scenario("s55"); api.set_undo(true)   # a battle where you start with wings
	var R = api.R; var snap: Dictionary = api.take_round_snapshot()
	var ships: Array = R.caps("player"); var foes: Array = R.caps("enemy")
	var wings: Array = R.alive("player").filter(func(u): return R.jt(u.get("isSq")))
	var wing: Dictionary = wings[0]
	var id: String = ships[0]["id"]; var foe: String = foes[0]["id"]; var guns: int = ships[0]["weapons"].size()
	foes[-1]["dead"] = true; ships[1]["treeOff"] = 1; ships[2]["activated"] = true   # a wreck, a ship in reserve and one that is done
	var photo := func() -> Array:
		return [API.Snap.pack({"B": R.B, "run": R.RUN, "undo": R.UNDO}).get("bytes"), R.rng.rng_s, R.events.size(), api.phase, api._queue.size(), api.halted]
	var same := func(what: String, refused: bool, was: Array) -> void:
		if not refused or was[0] == null or photo.call() != was: bad.append(what)
	var before: Array = photo.call()
	for wi: int in [-1, guns, guns + 99]:
		same.call("fire gun %d" % wi, not api.fire(id, wi, foe), before)
		same.call("can_fire gun %d" % wi, not api.can_fire(id, wi, foe), before)
		same.call("preview_fire gun %d" % wi, api.preview_fire(id, wi, foe).is_empty(), before)
	same.call("fire with no such ship", not api.fire("nobody", 0, foe) and not api.fire(id, 0, "nobody"), before)
	same.call("preview_fire with no such ship", api.preview_fire("nobody", 0, foe).is_empty() and api.preview_fire(id, 0, "nobody").is_empty(), before)
	for target: String in [foes[-1]["id"], ships[1]["id"], "nobody"]:
		same.call("wing order on " + target, not api.wing_order(wing["id"], target), before)
	for other: String in ["", "nobody", foe, wing["id"], ships[1]["id"], ships[2]["id"]]:
		api.end_activation(other)
		same.call("end_activation '%s'" % other, true, before)
	same.call("restore with a bad size", api.restore_round(snap["bytes"], -1, snap["fp"]) != "", before)
	var faults := {"cfg": null, "round": 0, "side": null, "emptyRounds": "1"}
	for key: String in faults:
		var state: Dictionary = API.Snap.unpack(snap["bytes"], snap["size"])["root"]
		state["B"][key] = faults[key]
		var torn: Dictionary = API.Snap.pack(state)
		same.call("restore with a bad " + key, str(api.restore_round(torn["bytes"], torn["size"], snap["fp"])).contains("wrong shape"), before)
	# What must still work: live wing orders, a turn that can be taken back after a bad shot, and every pass that ends something.
	var strike: bool = api.wing_order(wing["id"], foe) and wing["wingOrder"]["kind"] == "strike"
	if not (strike and api.wing_order(wing["id"], id) and wing["wingOrder"]["kind"] == "guard"): bad.append("live wing orders")
	if not (api.rotate(id, 1) and api.can_undo(id)): bad.append("a turn to take back")
	before = photo.call()
	same.call("fire after a turn", not api.fire(id, -1, foe) and not api.fire(id, guns, foe) and api.can_undo(id), before)
	api.end_activation("nobody")
	if api.phase != "enemy" or not R.jt(ships[0]["activated"]): bad.append("the active ship ends, whatever the id")
	for pass_kind: String in ["null", "own", "wreck"]:   # the saved battle s5 has a wreck's pass
		api.new_battle_scenario("s55")
		var first: Dictionary = R.caps("player")[0]
		first["dead"] = pass_kind == "wreck"
		api.end_activation(null if pass_kind == "null" else first["id"])
		if api.phase != "enemy": bad.append("the %s pass" % pass_kind)
	return bad
