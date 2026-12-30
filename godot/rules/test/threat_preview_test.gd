# Issue 1859. Run with Godot --headless --path godot --script res://rules/test/threat_preview_test.gd.
extends SceneTree
@warning_ignore_start("unsafe_property_access", "unsafe_method_access", "unsafe_call_argument", "return_value_discarded")

const API := preload("res://rules/battle_api.gd")
const Preview := preload("res://rules/threat_preview.gd")
const Playtest := preload("res://rules/sim/text_playtest.gd")
const Snap := preload("res://rules/battle_snapshot.gd")
const Guard := preload("res://tools/ci/check_guard.gd")

var failures := 0
var _tables := API.TableCache.new()


class FieldSpy extends Preview.ScoringRead:
	var builds := 0; var force_rebuild := false; var last_field: Dictionary = {}; var out: Dictionary = {}
	func _init(input: Dictionary, focus_id: String, tie_order: Array) -> void: super(input, focus_id, tie_order)
	func _firing_pose(u: Dictionary, ready: Array, aim) -> Dictionary:
		if force_rebuild: _hull_field = null
		return super._firing_pose(u, ready, aim)
	func pathField(targets: Array) -> Dictionary: builds += 1; last_field = super.pathField(targets); return last_field


func _initialize() -> void:
	Guard.arm(self, "threat_preview_test")
	for level in ["standard", "veteran"]:
		for alt in [true, false]:
			_compare_activation(level, alt, "wing")
			_compare_activation(level, alt, "hull")
	_compare_activation("standard", true, "taunt")
	_compare_activation("veteran", true, "focus")
	_compare_activation("veteran", true, "hunter")
	_compare_activation("veteran", true, "break")
	_compare_activation("standard", true, "moving")
	_compare_activation("standard", true, "drain")
	_compare_activation("standard", true, "reinforcement")
	_compare_activation("standard", false, "reinforcement")
	_compare_activation("standard", false, "classic_done")
	_compare_activation("veteran", false, "classic_done")
	_check_alternating_scheduler()
	_check_marked_wings()
	_check_path_field_cache()
	print("THREAT_PREVIEW ", "PASS" if failures == 0 else "FAIL %d" % failures)
	quit(0 if failures == 0 else 1)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("THREAT_PREVIEW " + message)


func _compare_activation(level: String, alt: bool, kind: String) -> void:
	var label := "%s %s %s" % [level, "Alternating" if alt else "Classic", kind]
	var control := _fixture(level, alt, kind)
	if control == null:
		return
	var before_control := _state(control)
	var control_events := control.step()
	var after_control := _state(control)

	var subject := _fixture(level, alt, kind)
	if subject == null:
		return
	var before := _state(subject)
	_check(before == before_control, label + ": control setup differs from subject")
	var order := _ids(subject.R.B["units"])
	var view := _view(subject)
	var bridged := _bridged_input(view, subject)
	var ok_bridge: bool = (bridged.get("queue") == view["queue"] and not bridged.has("classic_order")) if alt else (bridged.get("classic_order") == view["classic_order"] and bridged.get("classic_index") == view["classic_index"] and bridged.get("classic_done") == view["classic_done"] and not bridged.has("queue"))
	_check(ok_bridge, label + ": enemy order bridge keys differ")
	var current = subject.R.B.get("aiFocus")
	var focus_id: String = "" if current == null else current["id"]
	var preview := Preview.score(view, focus_id, order)
	for i in range(50):
		_check(var_to_bytes(Preview.score(bridged, focus_id, order)) == var_to_bytes(preview), label + ": result changed on call %d" % (i + 1))
	var after := _state(subject)
	for key in before:
		_check(after[key] == before[key], "%s: %s changed after 50 calls" % [label, key])

	var players: Array = subject.R.caps("player")
	var enemies: Array = subject.R.caps("enemy")
	var reinforcement: Dictionary = enemies[-1]
	_check(reinforcement.get("reinf") == true and preview.has(reinforcement["id"]), label + ": missing arrived reinforcement")
	if kind == "reinforcement":
		_check(not preview.get(reinforcement["id"], []).is_empty(), label + ": reinforcement has no target")
	if kind == "drain":
		_check(preview.keys() == _ids(subject._queue), label + ": full Alternating batch order differs")
	var reversed := {}
	if kind == "hull" and level == "standard":
		order.reverse()
		reversed = Preview.score(view, focus_id, order)
	var actual_events := subject.step()
	_check(var_to_bytes(actual_events) == var_to_bytes(control_events), label + ": next activation events differ from control")
	_check(_state(subject) == after_control, label + ": next activation state differs from control")

	var actor := _event_id(actual_events, "activation", "", "unit")
	var target := _event_id(actual_events, "fire", actor, "target")
	_check(actor != "" and target != "", label + ": missing real activation or first shot for " + actor)
	if actor == "" or target == "":
		return
	if kind == "reinforcement":
		_check(actor == reinforcement["id"], label + ": expected the reinforcement to act")
	if kind == "hunter":
		_check(subject.R.B["hunterDuel"] == target, label + ": the real activation did not retarget its duel")
	if kind == "break":
		_check(subject.R.B["obj"].has("c0"), label + ": the real AI did not set the objective edge")
	_check(not preview.is_empty() and preview.keys()[0] == actor, label + ": first scheduled unit differs (%s vs %s)" % [preview.keys(), actor])
	var candidates: Array = preview.get(actor, [])
	_check(not candidates.is_empty() and candidates[0]["id"] == target, label + ": first target differs (%s vs %s)" % [candidates, target])
	if kind == "hull" and level == "standard":
		_check(candidates.size() == 2 and candidates[1]["likelihood"] == "tied", label + ": expected equal shot scores")
		if candidates.size() == 2:
			_check(candidates[0]["id"] == players[0]["id"], label + ": initial tie order")
			var reverse_candidates: Array = reversed.get(actor, [])
			_check(not reverse_candidates.is_empty() and reverse_candidates[0]["id"] == players[1]["id"], label + ": explicit reverse tie order ignored")
	if kind == "focus" or kind == "taunt":
		_check(target == players[1]["id"], label + ": expected second player hull")
		_check(not candidates.is_empty() and candidates[0]["reason"] == ("fleet focus" if kind == "focus" else "taunt"), label + ": reason missing")
	print("  %s: %s targets %s" % [label, actor, target])


func _check_alternating_scheduler() -> void:
	for alt: bool in [true, false]:
		for kind: String in (["wing", "drain", "reinforcement"] if alt else ["wing", "reinforcement"]):
			var api := _fixture("standard", alt, kind, false)
			if api == null: continue
			var view := _view(api); var bridged := _bridged_input(view, api); var order := _ids(api.R.B["units"])
			_check(not ["queue", "classic_order", "classic_index", "classic_done"].any(func(k): return bridged.has(k)), "player bridge added order key")
			var preview := Preview.score(view, "", order)
			_check(var_to_bytes(Preview.score(bridged, "", order)) == var_to_bytes(preview), "player bridge mismatch")
			if alt:
				api.end_activation(api.R.caps("player")[0]["id"]); var ids := _ids(api._queue)
				_check(not ids.is_empty() and preview.keys().slice(0, ids.size()) == ids, "Alternating %s: pre-pass batch differs" % kind)
			else:
				api.end_turn(); var actor := _event_id(api.step(), "activation", "", "unit")
				_check(not preview.is_empty() and preview.keys()[0] == actor, "Classic %s: pre-pass actor differs" % kind)

func _bridged_input(view: Dictionary, api: API) -> Dictionary:
	var stripped := view.duplicate()
	for k in ["queue", "classic_order", "classic_index", "classic_done"]: stripped.erase(k)
	return Playtest._add_enemy_order(stripped, api)

func _check_marked_wings() -> void:
	var cases := [[10, 5, 12, "auto", false], [11, 5, 12, "auto", false], [11, 0, 12, "auto", true], [11, 5, -1, "auto", true],
		[11, 5, 13, "auto", true], [11, 5, 12, "strike", false], [11, 5, 12, "guard", false], [11, 5, -1, "guard", true]]
	var ords := ["auto", "strike", "guard"]; var stances := ["strike", "screen", "hunt"]; var mps := [0, 1, 2, 5]
	for level: String in ["standard", "veteran"]:
		for alt: bool in [true, false]:
			var api := _fixture(level, alt, "wing")
			if api == null: continue
			var rules = api.R; var battle: Dictionary = rules.B; battle["aiFocus"] = null; battle["cp0"] = null
			var players: Array = rules.caps("player"); var enemies: Array = rules.caps("enemy")
			var p: Dictionary = players[0]; var p2: Dictionary = players[1]; var parent: Dictionary = enemies[0]
			var wing: Dictionary = rules.alive("enemy").filter(func(u): return rules.jt(u.get("isSq")))[0]
			p2["dead"] = true; enemies[1]["dead"] = true; enemies[2]["dead"] = true
			_put(p, 12, 8); _put(parent, 8, 8); parent["stance"] = "strike"; parent["weapons"] = []; wing["weapons"] = [_ready_weapon(rules, "bombs", 1)]
			var ids := _ids(battle["units"]); var pid := str(p["id"])
			for row: Array in cases:
				_assert_wing_case(api, wing, parent, p, int(row[0]), 8, int(row[1]), int(row[2]), 8, str(row[3]), pid if bool(row[4]) else "", ids, "%s/%s/%s" % [level, alt, row])
			_put(p, 14, 8); _assert_wing_case(api, wing, parent, p, 9, 8, 5, 11, 8, "auto", pid, ids, "cross")
			_put(parent, 2, 8); _put(p, 12, 8)
			_assert_wing_case(api, wing, parent, p, 10, 8, 5, -1, 8, "auto", "", ids, "leash-auto")
			_assert_wing_case(api, wing, parent, p, 10, 8, 5, -1, 8, "strike", pid, ids, "leash-strike")
			_put(parent, 8, 8)
			if level == "standard" and alt:
				var stale := {"kind": "strike", "id": "ghost"}; wing["wingOrder"] = stale.duplicate(); _put(wing, 11, 8); wing["mp"] = 5
				battle["locked_blast"] = {"shooter": parent["id"], "center": {"q": 12, "r": 8}, "due_round": int(battle["round"]) + 1}
				Preview.score(_bridged_input(_view(api), api), "", ids); _check(wing["wingOrder"] == stale, "stale wingOrder mutated")
				p2["dead"] = false; _put(parent, 6, 8); _put(p, 9, 7); p["facing"] = 1; _put(p2, 9, 9); p2["facing"] = 4; _put(wing, 9, 8); wing["mp"] = 0; wing["wingOrder"] = null
				battle["locked_blast"] = {"shooter": parent["id"], "center": {"q": 10, "r": 8}, "due_round": int(battle["round"]) + 1}
				var fwd: Array = Preview.score(_bridged_input(_view(api), api), "", [pid, str(p2["id"])]).get(wing["id"], [])
				var rev: Array = Preview.score(_bridged_input(_view(api), api), "", [str(p2["id"]), pid]).get(wing["id"], [])
				_check(fwd.size() == 2 and fwd[0]["id"] == pid and fwd[1]["likelihood"] == "tied" and rev.size() == 2 and rev[0]["id"] == p2["id"], "marked wing tie order")
				p2["dead"] = true; _put(parent, 8, 8); _put(p, 12, 8)
			var rng := RandomNumberGenerator.new(); rng.seed = 5178 + (2 if level == "veteran" else 0) + (1 if alt else 0)
			for i in range(12):
				var wr := rng.randi_range(7, 9); var wq := rng.randi_range(9, 11 if wr == 8 else 12); parent["stance"] = str(stances[rng.randi_range(0, 2)])
				var mq := -1 if rng.randi_range(0, 3) == 0 else rng.randi_range(10, 13)
				_assert_wing_case(api, wing, parent, p, wq, wr, int(mps[rng.randi_range(0, 3)]), mq, rng.randi_range(7, 9), str(ords[rng.randi_range(0, 2)]), "*", ids, "prop-%s-%s-%d" % [level, alt, i])

func _assert_wing_case(api: API, wing: Dictionary, parent: Dictionary, p: Dictionary, q: int, r: int, mp: int, mq: int, mr: int, ord: String, exp_id: String, ids: Array, tag: String) -> void:
	var battle: Dictionary = api.R.B; _put(wing, q, r); wing["mp"] = mp
	wing["wingOrder"] = null if ord == "auto" else ({"kind": "strike", "id": p["id"]} if ord == "strike" else {"kind": "guard", "id": parent["id"]})
	if mq >= 0: battle["locked_blast"] = {"shooter": parent["id"], "center": {"q": mq, "r": mr}, "due_round": int(battle["round"]) + 1}
	else: battle.erase("locked_blast")
	var before := _state(api); var rows: Array = Preview.score(_bridged_input(_view(api), api), "", ids).get(wing["id"], [])
	var got := "" if rows.is_empty() else str(rows[0]["id"]); _check(_state(api) == before, "wing %s mutated state" % tag)
	var plan = api.R.sqPlan(wing); var plan_id := str(plan["t"]["id"]) if (plan != null and bool(plan.get("attack", false))) else ""
	_check(got == plan_id and (exp_id == "*" or got == exp_id), "wing %s preview '%s' sqPlan '%s' exp '%s'" % [tag, got, plan_id, exp_id])

func _check_path_field_cache() -> void:
	var api := _fixture("standard", true, "moving", false)
	if api == null: return
	var rules = api.R; var battle: Dictionary = rules.B; var players: Array = rules.caps("player"); var enemies: Array = rules.caps("enemy")
	for u in enemies: u["mp"] = 0; u["noTurn"] = true; u["weapons"] = [_ready_weapon(rules, "laser", 1)]
	var run_spy := func(rebuild := false) -> FieldSpy:
		var s := FieldSpy.new(_view(api), "", _ids(battle["units"])); s.force_rebuild = rebuild; s.out = s.targets(); return s
	var ctrl: FieldSpy = run_spy.call(true); var spy: FieldSpy = run_spy.call(false)
	_check(ctrl.builds == 3 and spy.builds == 1 and var_to_bytes(spy.out) == var_to_bytes(ctrl.out), "3-hull pathField: ctrl=%d cand=%d" % [ctrl.builds, spy.builds])
	var field_open := spy.last_field.duplicate(); battle["terrain"]["7,5"] = "rock"; rules._tc = {}
	var rock_spy: FieldSpy = run_spy.call(false)
	_check(rock_spy.builds == 1 and rock_spy.last_field != field_open and not rock_spy.last_field.has(rock_spy._hex_key(7, 5)), "rock did not rebuild pathField")
	battle["terrain"].clear(); rules._tc = {}; var pw: Dictionary = rules.makeWing(players[0], {"q": 8, "r": 6}, "bomber")
	players[0]["dead"] = true; players[1]["dead"] = true; var empty_spy: FieldSpy = run_spy.call(false)
	_check(empty_spy.builds == 1 and empty_spy.last_field.is_empty(), "wings-only pathField: builds=%d" % empty_spy.builds)
	players[0]["dead"] = false; players[1]["dead"] = false; pw["dead"] = true
	for u in enemies: u["weapons"] = [_ready_weapon(rules, "laser", 20)]
	_check((run_spy.call(false) as FieldSpy).builds == 0, "all-in-range built pathField")
	enemies[0]["weapons"] = [_ready_weapon(rules, "laser", 1)]; enemies[1]["dead"] = true; enemies[2]["dead"] = true
	battle["mapTrialQuarry"] = enemies[0]; battle["mapTrialBearing"] = {"q": 1, "r": 5}
	_check((run_spy.call(false) as FieldSpy).builds == 0, "quarry-only built pathField")
	enemies[0]["dead"] = true; var ew: Dictionary = rules.makeWing(enemies[0], {"q": 7, "r": 5}, "bomber")
	ew["weapons"] = [_ready_weapon(rules, "bombs", 1)]; ew["mp"] = 0; var wing_spy: FieldSpy = run_spy.call(false)
	_check(wing_spy.builds == 0 and not wing_spy.out.get(ew["id"], []).is_empty(), "wing-only built pathField")


func _fixture(level: String, alt: bool, kind: String, start_enemy := true) -> API:
	var api := API.new()
	var error := api.load_rules(API.TABLES_PATH, _tables)
	if error != "":
		_check(false, "rules load: " + error)
		return null
	api.new_battle_scenario({
		"seed": 1859, "sector": 1, "admiral": "vex", "fleet": ["warden", "warden"],
		"kind": "battle", "fac": "meridian", "enemies": ["h_picket", "h_picket"],
		"obj": "break" if kind == "break" else "rout", "shape": "open", "map": "belt", "arena": "strip", "dep": "line",
		"ai": level, "alt": alt, "campaign": true, "event_force": "reinf_enemy",
	})
	var rules = api.R
	var battle: Dictionary = rules.B
	var arrival: Dictionary = battle["event"]
	battle["round"] = arrival["r"]
	rules.eventTick()
	var player: Array = rules.caps("player")
	var enemy: Array = rules.caps("enemy")
	if player.size() != 2 or enemy.size() != 3 or enemy[2].get("reinf") != true:
		_check(false, "fixture did not deploy the two fleets and the real reinforcement")
		return null

	battle["terrain"] = {}
	rules.CUT = null
	rules.SOLID = null
	rules._ob.clear()
	_put(player[0], 8, 5)
	_put(player[1], 5, 8)
	player[0]["facing"] = 3
	player[1]["facing"] = 4
	for t in player:
		t["pflag"] = false
		t["sh"] = [0.0, 0.0, 0.0, 0.0]
		t["shp"] = 0.0
		t["armor"] = 0.0
		t["intercepts"] = 0
		for w in t["weapons"]:
			w["fired"] = true
	_put(enemy[0], 5, 5)
	_put(enemy[1], 13, 10)
	_put(enemy[2], 14, 10)
	for u in enemy:
		u["ab"] = null
		u["weapons"] = [_ready_weapon(rules, "laser", 5)]
	if kind == "wing" or kind == "hull":
		var wing: Dictionary = rules.makeWing(enemy[0], {"q": 7, "r": 6}, "bomber")
		wing["weapons"] = [_ready_weapon(rules, "bombs", 3)]
		# For the hull fixture the real wing acts first, out of range, and spends its step.
		if kind == "hull":
			_put(wing, 14, 9)
	if kind == "taunt":
		player[1]["fx"]["taunt"] = 4
	if kind == "focus":
		battle["aiFocus"] = player[1]
	if kind == "hunter":
		battle["hunterDuel"] = "departed"
		battle["hunterChallenge"] = true
		battle["hunterAi"] = {"hunt": true}
		enemy[0]["hunter"] = true
		enemy[0]["hunterFlag"] = true
	if kind == "moving":
		_put(enemy[0], 2, 5)
	if kind == "drain":
		player[1]["activated"] = true
		# Drain uses board order even when the second hull has more speed.
		enemy[1]["speed"] += 2
	if kind == "reinforcement":
		_put(enemy[0], 14, 9)
		_put(enemy[2], 5, 5)
		enemy[2]["speed"] += 2
	if kind == "break":
		battle["obj"].erase("c0")
	if kind == "classic_done":
		_put(enemy[1], 6, 6)
	if not start_enemy:
		_hold_enemy(rules, kind); return api
	if alt:
		_hold_enemy(rules, kind)
		api.end_activation(player[0]["id"])
	else:
		api.end_turn()
		_hold_enemy(rules, kind)
	if kind == "hull":
		var wing_events := api.step()
		var wing_actor := _event_id(wing_events, "activation", "", "unit")
		_check(wing_actor != "" and rules.jt(api.unit(wing_actor).get("isSq")), "hull fixture did not step past the wing")
	if kind == "classic_done":
		api.step()
		_check(api._c_done.size() == 1 and api.phase == "enemy", "Classic fixture did not finish its first hull activation")
	return api


func _ready_weapon(rules, id: String, reach: int) -> Dictionary:
	var gun: Dictionary = rules.mkWeapon(id, "T", {})
	gun.merge({"r": reach, "opt": reach, "fired": false, "cdLeft": 0, "off": 0}, true)
	return gun


func _put(u: Dictionary, q: int, r: int) -> void:
	u["q"] = q
	u["r"] = r
	u["facing"] = 0
	u["hexMoved"] = 0


func _hold_enemy(rules, kind: String) -> void:
	for u in rules.alive("enemy"):
		u["mp"] = 0
		u["noTurn"] = true
	if kind == "moving":
		rules.caps("enemy")[0]["mp"] = 2


func _ids(group: Array) -> Array:
	return group.map(func(unit): return unit["id"])


func _view(api: API) -> Dictionary:
	var rules = api.R
	return {
		"B": rules.B, "run": rules.RUN, "meta": rules.META, "tables": rules.TB,
		"board_size": Vector2i(rules.BW, rules.BH), "cut": rules.CUT, "solid": rules.SOLID,
		"level": rules.AI_LEVEL, "phase": api.phase, "queue": _ids(api._queue),
		"classic_order": _ids(api._c_order), "classic_index": api._c_i, "classic_done": _ids(api._c_done),
	}


func _state(api: API) -> Dictionary:
	var rules = api.R
	var queue := [api.phase, api._queue, api._c_order, api._c_i, api._c_g, api._c_done]
	var packed := Snap.pack({"B": rules.B, "RUN": rules.RUN, "queue": queue})
	_check(packed.has("bytes"), "could not serialize the real B/RUN/queue graph: %s" % [packed.get("error")])
	return {
		"B/RUN/queue graph": packed.get("bytes"),
		"queue": var_to_bytes([api.phase, _ids(api._queue), _ids(api._c_order), api._c_i, api._c_g, _ids(api._c_done)]),
		"RNG word": api.R.rng.rng_s,
		"events": var_to_bytes(rules.events),
		"score caches": var_to_bytes([rules._evc, rules._ang, rules._mr, rules._runfx, rules._ev, rules._guard]),
	}


func _event_id(events: Array, type: String, unit: String, field: String) -> String:
	for event in events:
		if event["t"] == type and (unit == "" or event.get("unit") == unit) and (type != "activation" or event.get("side") == "enemy"):
			return event[field]
	return ""
