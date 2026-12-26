# Issue 4590 (Burn 6, Tier 1): the campaign half, each fault played through the campaign's own actions.
#  1. Leaving an ambush keeps it waiting for the next ordinary patrol, so the pay that bought it is never free.
#  2. A promotion is saved when its pair is dealt and again when it is picked, so a restart neither undoes nor rerolls it.
#  3. Salvage offers Impact Bracing only to a fleet that gets something from it.
#  4. The Meridian Hunter's reinforcements come in round 3 of a real battle, as they do in the simulator.
#  5. Strip, fight and refit never adds hull, however often it is done (pick 12A).
#  6. A decided battle is settled by a cold Continue exactly as it is on the spot, and only once, also when it was decided with
#     enemy orders still queued. Settling writes nothing before its own checkpoint, so a crash or a full disk there keeps the result.
#   godot --headless --path godot --script res://campaign/test/burn6_campaign_tier1_test.gd
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Snap := preload("res://rules/battle_snapshot.gd")
const HUNTER_SEEDS := 8   # the rules roll round 3 or 4, so one seed proves nothing

class ErrorSink extends Logger:
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != ERROR_TYPE_WARNING:
			errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])

# A disk that takes every save except the one with the prizes.
class FullDisk extends "res://campaign/campaign.gd":
	var disk := ""
	var refused := 0

	func _write_save(data: String, _cleared_run: bool) -> void:
		var run: Dictionary = JSON.parse_string(data)["run"]
		if run.get("reward") != null:
			refused += 1
		else:
			disk = data

var C: Variant
var api: Variant = null
var aim_skill := false   # the battle asks where to use a deployment skill
var tables := API.TableCache.new()
var checks := 0
var fails := 0
var sink := ErrorSink.new()


func _init() -> void:
	GUARD.arm(self, "burn6_campaign_tier1_test", 120.0)
	OS.add_logger(sink)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL  " + what)


func _run() -> void:
	for part in [_ambush_waits, _ambush_only, _promotion_from_event, _promotion_from_drill, _promotion_from_map, _bracing, _hunter_round_3,
			_hunter_after_skill, _hunter_stand_in, _debt_loop, _outcome_settles, _outcome_in_the_queue, _outcome_outlives_a_full_disk, _outcome_refused]:
		var before := fails
		var t0 := Time.get_ticks_msec()
		part.call()
		print("%s  %s [%.1f s]" % ["ok  " if fails == before else "FAIL", part.get_method(), (Time.get_ticks_msec() - t0) / 1000.0])
	check(sink.errors.is_empty(), "no engine or script errors: " + str(sink.errors.slice(0, 5)))
	print("burn6_campaign_tier1_test: %s (%d checks, %d failed)" % ["PASS" if fails == 0 else "FAIL", checks, fails])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- the campaign

func _fresh(real := false) -> Variant:
	var c := Campaign.new()
	check(c.load_tables() == "", "campaign tables load")
	c.fixed_clock = true
	c.persist_on = false
	if real:
		c.battle_mode = "external"
		c.battle_setup = _setup
		c.battle_restore = _restore
	return c


func _setup(run: Dictionary, cfg: Dictionary) -> Dictionary:
	api = API.new()
	api.load_rules(API.TABLES_PATH, tables)
	api.set_ai_level("veteran")
	api.round_saves = true
	api.interactive_deployment = aim_skill
	api.new_battle(run, cfg)
	return api.R.B


func _restore(sb: Dictionary) -> Dictionary:
	var a := API.new()
	a.load_rules(API.TABLES_PATH, tables)
	var why: String = a.restore_round(Marshalls.base64_to_raw(sb["data"]), int(sb["size"]), str(sb["fp"]))
	if why != "":
		return {"error": why}
	a.round_saves = true
	api = a
	return {"B": a.R.B, "run": a.R.RUN}


# A new run on the map with no salvage or sector condition. The Hunter is far away.
func _start(real := false, fac := "sunward", admiral := "vex") -> void:
	C = _fresh(real)
	C.META = C.migrateMeta(C.defaultMeta())   # as a launch leaves it
	C.set_teaching_tips(false)
	C.rng.rnd_seed(4590)
	C.newRun(admiral, fac, {}, false)
	C.modal_d = null
	C.RUN["map"]["cond"] = null
	C.RUN["relics"] = []
	C.RUN["credits"] = 500.0
	C.mapScreen()
	C.saveRun()


# A new launch: only the save text survives, and the dice start somewhere else.
func _relaunch(dice: int, real := false) -> void:
	var text: String = C.save_text()
	C = _fresh(real)
	C.load_save_text(text)
	C.seed_rng(dice)
	C.titleScreen()
	C.act("continueRun")


# Walk onto a stop of this type in the first column with its card open.
func _stand_on(type: String) -> Dictionary:
	var stop: Dictionary = C.RUN["map"]["cols"][0][0]
	stop["type"] = type
	C.RUN["pos"] = stop["id"]
	C.RUN["curNode"] = stop["id"]
	return stop


func _event(id: String) -> Dictionary:
	return C.EVENTS.filter(func(e): return e["id"] == id)[0]


# The next stops, all made ordinary patrols.
func _patrols() -> Array:
	var out := []
	for id in C.availableNodes():
		var stop: Dictionary = C.findNode(id)
		stop["type"] = "battle"
		out.append(stop)
	return out


func _cfg() -> Dictionary:
	return C.B["cfg"]


# ---------------------------------------------------------------- 1. ambushes

# The beacon pays 100 credits and the bait 80 for an ambush on the next ordinary patrol (RULEBOOK 11.8).
func _ambush_waits() -> void:
	for deal in [["beacon", 2, 100.0], ["bait", 0, 80.0]]:
		_start()
		_stand_on("event")
		var purse: float = C.hullFunds()
		C.show_event(_event(deal[0]))
		C.act("eventChoice", str(deal[1]))
		C.act("closeModal")
		check(C.hullFunds() == purse + deal[2] and C.RUN["ambush"] == true, "%s: the ambush is paid for (%s)" % [deal[0], C.hullFunds() - purse])
		var stop: Dictionary = _patrols()[0]
		var seen := []
		for leave in ["the player's retreat", "a forced withdrawal", "a retreat after a restart"]:
			C.act("enterNode", stop["id"])
			check(C.page["kind"] == "battle" and _cfg()["kind"] == "elite", "%s: %s starts from the ambush (%s)" % [deal[0], leave, _cfg()["kind"]])
			seen.append([_cfg()["fac"], _cfg()["seed"], _cfg()["obj"], C.B["units"].filter(func(u): return u["side"] == "enemy").map(func(u): return u["tpl"])])
			if leave == "the player's retreat":
				C.act("c3retreat")
				C.act("c3retreatYes")
			else:
				C.finish_battle("retreat")
			check(C.page["kind"] == "map" and C.RUN["ambush"] == true and C.SAVED_RUN["ambush"] == true, "%s: %s leaves the ambush waiting" % [deal[0], leave])
			check(C.hullFunds() == purse + deal[2], "%s: %s pays nothing (%s)" % [deal[0], leave, C.hullFunds() - purse])
			if leave == "a forced withdrawal":
				_relaunch(77)
				check(C.page["kind"] == "map" and C.RUN["ambush"] == true, "%s: a restart keeps it waiting" % deal[0])
		check(seen[1] == seen[0] and seen[2] == seen[0], "%s: it is the same ambush each time (%s)" % [deal[0], seen])
		# Going round it does not help: the next patrol is the ambush.
		var other := _patrols().filter(func(n): return n["id"] != stop["id"])
		if not other.is_empty():
			C.act("enterNode", other[0]["id"])
			check(_cfg()["kind"] == "elite", "%s: the ambush is on the other patrol too" % deal[0])
			C.finish_battle("retreat")
		C.act("enterNode", stop["id"])
		C.finish_battle("win")
		check(C.RUN != null and not C.jt(C.RUN.get("ambush")) and not C.jt(C.SAVED_RUN.get("ambush")), "%s: beating it ends it" % deal[0])
		check(C.battle_node_kind({"type": "battle", "col": 3, "id": "later"}, false) == "battle", "%s: the patrol after that is ordinary" % deal[0])


# Only the ambush itself comes back. No other fight starts one or uses one up.
func _ambush_only() -> void:
	for waiting in [false, true]:
		for what in ["a patrol", "an elite stop", "the Hunter", "an event's fight", "a queued fight"]:
			if waiting and what == "a patrol":
				continue   # with an ambush waiting, a patrol is the ambush
			_start()
			C.RUN["ambush"] = waiting
			var stop: Dictionary = _patrols()[0]
			C.RUN["pos"] = stop["id"]
			C.RUN["curNode"] = stop["id"]
			var cfg := {"kind": "elite", "fac": "eclipse", "col": stop["col"], "node": stop["id"]}
			match what:
				"a patrol": cfg["kind"] = "battle"
				"an elite stop": stop["type"] = "elite"
				"the Hunter": cfg["hunter"] = C.hunterBattleCfg()
				"an event's fight": cfg = C._event_battle_cfg(stop, {"fight": "eclipse"})
				"a queued fight": cfg["queuedFollowup"] = true
			C.battleScreen(cfg)
			C.finish_battle("retreat")
			check(C.page["kind"] == "map" and C.jt(C.RUN["ambush"]) == waiting, "leaving %s leaves the ambush %s" % [what, "waiting" if waiting else "alone"])


# ---------------------------------------------------------------- 2. promotions

# Every captain one point short of the first rank that pays a perk.
func _nearly() -> Array:
	for ship in C.RUN["fleet"]:
		ship["cap"].merge({"rank": 1.0, "xp": float(C.RANK_XP[2]) - 1.0, "perks": [], "pending": 0.0, "offer": null}, true)
	return C.RUN["fleet"].map(func(s): return s["uid"])


func _cap(uid: String, run = null) -> Dictionary:
	return (C.RUN if run == null else run)["fleet"].filter(func(s): return s["uid"] == uid)[0]["cap"]


# The promotion card is open. Restart before each pick, and once after the last.
func _pick_through(where: String, uids: Array) -> void:
	check(C.modal_d != null and C.modal_d["kind"] == "promotions", where + ": the promotion card opens")
	var pairs := {}
	for uid in uids:
		pairs[uid] = C.or_(_cap(uid).get("offer"), []).duplicate()
		check(pairs[uid].size() == 2 and _cap(uid, C.SAVED_RUN).get("offer") == pairs[uid], "%s: %s's pair is saved as it is dealt (%s)" % [where, uid, pairs[uid]])
	var purse: float = C.hullFunds()
	for i in uids.size():
		_relaunch(100 + i)
		check(C.page["kind"] == "map", where + ": Continue opens the map")
		C.act("promote", uids[i])
		check(uids.slice(i).all(func(uid): return _cap(uid).get("offer") == pairs[uid]), "%s: a restart deals the same pairs (%s, was %s)" % [where, uids.map(func(uid): return _cap(uid).get("offer")), pairs])
		C.act("takePerk", uids[i] + ":" + pairs[uids[i]][1])
		check(_cap(uids[i], C.SAVED_RUN)["perks"] == [pairs[uids[i]][1]] and _cap(uids[i], C.SAVED_RUN)["pending"] == 0.0, where + ": the pick is saved at once")
	_relaunch(999)
	for uid in uids:
		check(_cap(uid)["perks"] == [pairs[uid][1]] and _cap(uid)["pending"] == 0.0 and C.or_(_cap(uid).get("offer"), []).is_empty(),
			"%s: a restart keeps %s's pick and owes nothing more (%s)" % [where, uid, _cap(uid)["perks"]])
	check(C.hullFunds() == purse and C.RUN["curNode"] == null, "%s: nothing is paid twice" % where)


func _promotion_from_event() -> void:
	_start()
	var stop := _stand_on("event")
	var uids := _nearly()
	C.show_event(_event("spawn"))   # every captain gains 20 experience
	C.act("eventChoice", "0")
	C.act("closeModal")
	_pick_through("an event", uids)
	check(C.findNode(stop["id"])["done"] == true, "the event stays done")


func _promotion_from_drill() -> void:
	_start()
	var stop := _stand_on("drydock")
	var uids := _nearly()
	C.repairStopScreen(stop)
	C.act("repairStop", "drill")
	_pick_through("the crew drill", uids)
	check(C.findNode(stop["id"])["done"] == true, "the drill stays done")


# A captain who was owed a pick when the game last closed, from the map, the fleet page and the yard.
func _promotion_from_map() -> void:
	for where in ["map", "fleet", "shipyard"]:
		_start()
		var uids := _nearly()
		C.addXp(C.RUN["fleet"][0], 1.0)
		C.saveRun()
		match where:
			"fleet": C.act("fleetScreen")
			"shipyard": C.shipyardScreen(_stand_on("shipyard"))
		C.act("promote", uids[0])
		var pair: Array = _cap(uids[0])["offer"]
		check(_cap(uids[0], C.SAVED_RUN)["offer"] == pair, "%s: the pair is saved as it is dealt" % where)
		C.act("takePerk", uids[0] + ":" + pair[0])
		check(C.page["kind"] == where and C.modal_d == null, "%s: the card closes on the page it came from (%s)" % [where, C.page["kind"]])
		_relaunch(5)
		check(_cap(uids[0])["perks"] == [pair[0]] and _cap(uids[0])["pending"] == 0.0, "%s: a restart keeps the pick (%s)" % [where, _cap(uids[0])["perks"]])


# ---------------------------------------------------------------- 3. salvage

# A wreck with no refit of its own, and one that carries an Auspex.
func _wreck(refit := false) -> Dictionary:
	return {"name": "Hulk", "tpl": "h_picket", "cls": "Frigate", "fac": "meridian", "cp": 3.0, "wk": ["turret"] if refit else [], "ab": null, "sh": 0.0, "cause": "blast"}


func _bracing() -> void:
	var spent := {
		"the Iron Ram Charter": func(): C.RUN["relics"] = ["ram"],
		"a copy on every ship": func():
			for ship in C.RUN["fleet"]: ship["mods"] = ["impact_bracing"],
		"a lone flagship with the Ramming Rig": func():
			C.RUN["aspect"] = "ram"
			C.RUN["fleet"] = C.RUN["fleet"].slice(0, 1)
			C.RUN["flagUid"] = C.RUN["fleet"][0]["uid"],
	}
	_start()
	check(C.salvageYield(_wreck())["mod"] == "impact_bracing", "an ordinary fleet is still offered the bracing")
	C.RUN["fleet"][0]["mods"] = ["impact_bracing"]
	check(C.salvageYield(_wreck())["mod"] == "impact_bracing", "so is a fleet with one ship left to brace")
	for why in spent:
		_start()
		spent[why].call()
		var yields: Dictionary = C.salvageYield(_wreck())
		check(yields["mod"] == null and float(yields["cred"]) > 0.0, "%s: the wreck pays scrap alone (%s)" % [why, yields])
		check(C.salvageYield(_wreck(true))["mod"] not in [null, "impact_bracing"], "%s: a wreck's own refit is still offered" % why)
		check(C.salvageIsCashOnly([{"yield": yields}]), "%s: with nothing to choose, the scrap is simply paid" % why)


# ---------------------------------------------------------------- 4. the Meridian Hunter

func _hunter(fac: String) -> Dictionary:
	C.RUN["hunters"] = {fac: C.newHunter(fac)}
	C.RUN["hunterAssign"] = [fac, fac, fac]
	return C.hunterBattleCfg()


func _hunter_fight(fac: String, dice: int, kind := "elite") -> void:
	var stop: Dictionary = C.RUN["map"]["cols"][0][0]
	C.RUN["pos"] = stop["id"]
	C.RUN["curNode"] = stop["id"]
	C.battleScreen({"kind": kind, "fac": fac, "col": 0, "node": stop["id"], "hunter": _hunter(fac), "seed": 4590 + dice})


func _is_his(event) -> bool:
	return event is Dictionary and event["k"] == "reinf_enemy" and float(event["r"]) == 3.0


# Round 1 as it goes to disk: his event in round 3, and every other byte as the rules packed it.
func _saved_round_is_his(what: String) -> void:
	var packed: Dictionary = api.take_round_snapshot()
	check(C.save_battle_round(packed), what + ": round 1 saves")
	var root: Dictionary = Snap.unpack(Marshalls.base64_to_raw(C.saved_battle["data"]), C.saved_battle["size"])["root"]
	check(_is_his(root["B"]["event"]), "%s: and holds round 3 (%s)" % [what, root["B"]["event"]])
	var rolled = Snap.unpack(packed["bytes"], packed["size"])["root"]["B"]["event"]["r"]
	rolls[int(rolled)] = true
	root["B"]["event"]["r"] = rolled
	check(Snap.pack(root)["bytes"] == packed["bytes"], what + ": and nothing else in it moved")


var rolls := {}


func _hunter_round_3() -> void:
	rolls.clear()
	for war in [false, true]:
		var bad := []
		for dice in HUNTER_SEEDS:
			_start(true)
			if war:
				C.RUN["map"]["cond"] = "war"
			_hunter_fight("meridian", dice)
			if not _is_his(C.B.get("event")):
				bad.append(C.B.get("event"))
			_saved_round_is_his("seed %d%s" % [dice, " at war" if war else ""])
		check(bad.is_empty(), "reinforcements in round 3 %s, for every seed (%s)" % ["in a war zone" if war else "of his battle", bad])
	check(rolls.has(3) and rolls.has(4), "fixture: the rules rolled both rounds (%s)" % [rolls.keys()])
	# They arrive, and a round saved by an older build comes back with them on time.
	_start(true)
	_hunter_fight("meridian", 0)
	check(C.save_battle_round(api.take_round_snapshot()), "round 1 saves")
	var old: Dictionary = Snap.unpack(Marshalls.base64_to_raw(C.saved_battle["data"]), C.saved_battle["size"])["root"]
	old["B"]["event"]["r"] = 4
	var bytes := Snap.pack(old)
	C.saved_battle.merge({"data": Marshalls.raw_to_base64(bytes["bytes"]), "size": bytes["size"]}, true)
	C.leave_battle_saved()
	_relaunch(3, true)
	check(C.pending_battle != null and _is_his(C.B["event"]), "a resumed battle brings them in round 3 (%s)" % [C.B.get("event") if C.B is Dictionary else null])
	if C.pending_battle != null:
		for unit in C.B["units"]:   # nobody dies before round 3
			unit["hp"] = 9000.0
			unit["maxHp"] = 9000.0
		_play_to(3)
		var fresh: Array = C.B["units"].filter(func(u): return C.jt(u.get("reinf")) and u["side"] == "enemy")
		check(int(C.B["round"]) == 3 and C.jt(C.B["event"].get("done")) and not fresh.is_empty(), "and they are on the board in round 3 (round %s, %d ships)" % [C.B["round"], fresh.size()])
	# Nobody else's battle is touched.
	var others := {}
	for fac in ["eclipse", "chorus"]:
		for dice in HUNTER_SEEDS:
			_start(true)
			_hunter_fight(fac, dice)
			var event = C.B.get("event")
			if event is Dictionary:
				others["%s %s" % [event["k"], event["r"]]] = true
				event = event.duplicate()
				var packed: Dictionary = api.take_round_snapshot()
				check(C.save_battle_round(packed) and C.B["event"] == event and Marshalls.base64_to_raw(C.saved_battle["data"]) == packed["bytes"],
					"%s: another Hunter's event keeps its round, in the save too" % fac)
	check(others.keys().any(func(k): return k.ends_with("4") or k.ends_with("4.0")), "fixture: other Hunters do meet events in round 4 (%s)" % [others.keys()])
	_start(true)
	_hunter_fight("meridian", 0, "boss")
	check(_is_his(C.B.get("event")) or C.B.get("event") == null, "a boss battle he joins sets up (%s)" % [C.B.get("event")])


# With a deployment skill to aim, the rules roll the event only after the pick.
func _hunter_after_skill() -> void:
	aim_skill = true
	var late := 0
	for dice in HUNTER_SEEDS:
		_start(true, "eclipse", "nekhet")
		C.RUN["fleet"] = ["d_harvester", "d_jackal", "d_scythe", "d_jackal"].map(func(t): return C.newShip(t))
		C.RUN["flagUid"] = C.RUN["fleet"][0]["uid"]
		C.RUN["lineage"] = {"id": "nekhet", "picks": ["nekhet:B:0:1"], "capstone": null}
		_hunter_fight("meridian", dice)
		check(api.phase == "deployment" and C.B.get("event") == null, "fixture: the battle waits for the skill (%s)" % api.phase)
		api.pick_skill_target("")
		late += int(float(C.B["event"]["r"]) == 4.0)
		_saved_round_is_his("seed %d after the skill" % dice)
		check(_is_his(C.B.get("event")), "seed %d: still round 3 after the skill (%s)" % [dice, C.B.get("event")])
	aim_skill = false
	check(late > 0, "fixture: some of those rolled round 4")


func _hunter_stand_in() -> void:
	_start()
	_hunter_fight("meridian", 0)
	check(_is_his(C.B.get("event")), "the stand-in battle has them in round 3 (%s)" % [C.B.get("event")])
	_start()
	_hunter_fight("meridian", 0, "boss")
	check(C.B is Dictionary, "a boss he joins sets up in the stand-in too")


func _play_to(rnd: int) -> void:
	var steps := 0
	while int(api.R.B["round"]) < rnd and api.phase != "over" and steps < 5000:
		steps += 1
		if api.phase == "player":
			var ready: Array = api.R.alive("player").filter(func(u): return not C.jt(u.get("activated")))
			api.end_activation(str(ready[0]["id"]) if not ready.is_empty() else "")
		else:
			api.step()
		api.take_events()


# ---------------------------------------------------------------- 5. hull debt

# Take the hull refit off at 2 hull, leave a fight at the same hull, put it back: main gave the refit's hull free every time.
func _debt_loop() -> void:
	_start()
	C.RUN["fleet"] = ["penitent", "warden"].map(func(t): return C.newShip(t))
	C.RUN["flagUid"] = C.RUN["fleet"][0]["uid"]
	var uid: String = C.RUN["fleet"][0]["uid"]
	C._ship(uid)["mods"] = ["prow"]
	C._ship(uid)["hp"] = 2.0
	for lap in 3:
		var yard := {"id": "burn6", "col": 1, "type": "shipyard", "stock": {"hulls": [], "mods": [], "sold": [], "cap": []}}
		C.shipyardScreen(yard)
		C.act("unequip", "%s:%d" % [uid, C._ship(uid)["mods"].find("prow")])
		var stop: Dictionary = C.RUN["map"]["cols"][0][0]
		C.RUN["curNode"] = stop["id"]
		C.battleScreen({"kind": "battle", "fac": "eclipse", "col": 0, "node": stop["id"]})
		C.finish_battle("retreat")
		_relaunch(20 + lap)
		C.shipyardScreen(yard)
		C.act("equip", "%d:%s" % [C.RUN["inventory"].find("prow"), uid])
		check(C._ship(uid)["mods"] == ["prow"] and float(C._ship(uid)["hp"]) <= 2.0, "lap %d: strip, fight, restart and refit adds no hull (%s)" % [lap + 1, C._ship(uid)["hp"]])


# ---------------------------------------------------------------- 6. a decided battle

# A real battle from the map, decided in its first round and saved as the battle scene saves it.
func _decide(result: String) -> void:
	_start(true)
	C.act("enterNode", _patrols()[0]["id"])
	check(C.save_battle_round(api.take_round_snapshot()) and not C.saved_battle.has("outcome"), result + ": round 1 is saved")
	var foes: Array = api.R.alive("enemy")
	var ours: Array = api.R.alive("player")
	ours[0]["hp"] = 3.0
	match result:
		"win":
			for foe in foes:
				foe["hp"] = 0.0
				foe["dead"] = true
				foe["killedBy"] = ours[0]["name"]
			ours[0]["kills"] = float(foes.size())
			api.R._set_battle_end("win", "enemy_gone")
		"loss":
			for ship in ours:
				ship["hp"] = 0.0
				ship["dead"] = true
			api.R._set_battle_end("loss", "fleet_gone")
		"retreat":
			api.R.B["withdraw"] = true
			api.R._set_battle_end("loss", "withdraw")
	check(api.battle_result() == result, "fixture: the rules call it a %s (%s)" % [result, api.battle_result()])


func _settled() -> Dictionary:
	return {"run": C.RUN, "saved": C.SAVED_RUN, "meta": C.META, "page": C.page["kind"], "card": C.modal_d["kind"] if C.modal_d != null else "",
		"buttons": C.screen_acts(), "dice": C.rng.rng_s}


# As the save file holds it, where 2 and 2.0 are one number.
func _text(v) -> String:
	return JSON.stringify(JSON.parse_string(JSON.stringify(v)), "", true)


func _outcome_settles() -> void:
	for result in ["win", "loss", "retreat"]:
		_decide(result)
		var before: int = Time.get_ticks_usec()
		check(C.save_battle_round({}), result + ": the result saves without a round of its own")
		var took := (Time.get_ticks_usec() - before) / 1000.0
		check(C.saved_battle.get("outcome") == result and int(C.saved_battle["round"]) == 1, "%s: it takes the round's place (%s)" % [result, C.saved_battle.get("outcome")])
		check(C.B.get("finished") == null and int(C.RUN["stats"].get("battles", 0)) == 0, result + ": nothing is paid before the card closes")
		var text: String = C.save_text()
		C.finish_battle(api.battle_result())
		var live := _settled()
		var live_text := _text(live)
		check(C.saved_battle == null, result + ": settling on the spot clears the record")
		for how in ["the same build", "an older build"]:
			C = _fresh(true)
			var save := text
			if how == "an older build":
				var data: Dictionary = JSON.parse_string(text)
				data["battle"]["fp"] = "older"
				save = JSON.stringify(data)
			C.load_save_text(save)
			C.seed_rng(1234)
			C.titleScreen()
			api = null
			C.act("continueRun")
			check(C.pending_battle == null and api == null and C.saved_battle == null, "%s, %s: Continue settles it without a replay" % [result, how])
			var cold := _settled()
			for part in live:
				if part in ["run", "saved"] and how == "an older build":
					continue   # loading it tidies the run; the pay and the fleet are compared below
				check(_text(cold[part]) == _text(live[part]), "%s, %s: %s is what it would have been (%s)" % [result, how, part, _first_change(live[part], cold[part])])
			if result != "loss":
				check(C.RUN["credits"] == live["run"]["credits"] and C.RUN["fleet"].size() == live["run"]["fleet"].size(), "%s, %s: the same pay and fleet" % [result, how])
		check(_text(live) == live_text, "fixture: the live result did not move")
		# The next Continue goes on from there.
		if result != "loss":
			var purse: float = C.hullFunds()
			var battles: float = float(C.RUN["stats"].get("battles", 0))
			_relaunch(8, true)
			check(C.hullFunds() == purse and float(C.RUN["stats"].get("battles", 0)) == battles and C.pending_battle == null, result + ": a second Continue pays nothing more")
		else:
			check(C.SAVED_RUN == null, "loss: the run is over")
		print("      %s saved in %.1f ms, %d KB" % [result, took, text.length() / 1024])


# Your last ship, at 1 hull and no shields, with every enemy two hexes away and ready to act.
func _corner() -> Dictionary:
	var ours: Array = api.R.alive("player")
	for ship in ours.slice(1):
		ship["hp"] = 0.0
		ship["dead"] = true
	var last: Dictionary = ours[0]
	last["hp"] = 1.0
	last["shp"] = 0.0
	var foes: Array = api.R.alive("enemy")
	for q in range(-2, 3):
		for r in range(-2, 3):
			var at := {"q": last["q"] + q, "r": last["r"] + r}
			if not foes.is_empty() and api.R.hdist(last, at) == 2.0 and api.R.footFits(foes[0], at["q"], at["r"], 0):
				foes.pop_front().merge(at, true)
	return last


# Your last ship falls to the first of three enemies. The rules call it lost there and drop the other two orders a step later,
# after the attack has played. The save is taken before that, in the middle of the enemy's turn.
func _outcome_in_the_queue() -> void:
	_start(true)
	C.RUN["fleet"] = [C.newShip("warden")]
	C.RUN["flagUid"] = C.RUN["fleet"][0]["uid"]
	var stop: Dictionary = _patrols()[0]
	C.RUN["pos"] = stop["id"]
	C.RUN["curNode"] = stop["id"]
	C.battleScreen({"kind": "battle", "fac": "meridian", "col": 0, "node": stop["id"], "seed": 4590, "obj": "rout", "enemies": range(3).map(func(_i): return {"tpl": "h_picket"})})
	check(C.save_battle_round(api.take_round_snapshot()), "round 1 is saved")
	api.end_activation(_corner()["id"])
	api.step()
	check(api.phase == "enemy" and api._queue.size() == 2 and api.battle_result() == "loss" and C.jt(C.B.get("busy")),
		"fixture: lost, with two enemies queued (%s, %d, %s)" % [api.phase, api._queue.size(), api.battle_result()])
	check(C.save_battle_round(api.take_round_snapshot()) and C.saved_battle.get("outcome") == "loss", "the defeat saves (%s)" % C.saved_battle.get("outcome"))
	check(C.jt(C.B.get("busy")), "and the live battle is left as it was")
	var text: String = C.save_text()
	api.step()
	check(api.phase == "over", "fixture: the next step drops the queue (%s)" % api.phase)
	C.finish_battle(api.battle_result())
	var live := _settled()
	C = _fresh(true)
	C.load_save_text(text)
	C.seed_rng(1234)
	C.titleScreen()
	api = null
	C.act("continueRun")
	check(C.pending_battle == null and api == null and C.saved_battle == null and C.SAVED_RUN == null, "Continue ends the run without a replay (page %s)" % C.page["kind"])
	var cold := _settled()
	for part in live:
		check(_text(cold[part]) == _text(live[part]), "%s is what it would have been (%s)" % [part, _first_change(live[part], cold[part])])


# The last meeting with a Hunter in sector 3 also unlocks the faction's story ship, which used to save on its own.
func _outcome_outlives_a_full_disk() -> void:
	_start(true)
	C.RUN["sector"] = 3
	C.saveRun()
	_hunter_fight("meridian", 0)
	for foe in api.R.alive("enemy"):
		foe["hp"] = 0.0
		foe["dead"] = true
	api.R._set_battle_end("win", "enemy_gone")
	check(C.save_battle_round(api.take_round_snapshot()), "the win is saved")
	var text: String = C.save_text()
	C = FullDisk.new()
	check(C.load_tables() == "", "campaign tables load")
	C.battle_mode = "external"
	C.battle_restore = _restore
	C.load_save_text(text)
	C.disk = text
	C.persist_on = true
	C.titleScreen()
	C.act("continueRun")
	var variant: String = C.ARC_VARIANT["sunward"]
	check(C.refused == 1 and C.RUN.get("reward") != null and C.jt(C.META["variants"].get(variant)), "fixture: the story ship is unlocked and only the prize save is refused (%d)" % C.refused)
	var purse: float = C.hullFunds()
	var after: String = C.disk
	C = _fresh(true)
	C.load_save_text(after)
	check(not C.jt(C.META.get("variants", {}).get(variant)), "the disk has no unlock without its win")
	C.titleScreen()
	api = null
	C.act("continueRun")
	check(C.pending_battle == null and api == null and C.RUN.get("reward") != null and int(C.RUN["stats"].get("battles", 0)) == 1,
		"the next launch settles the win again, without a replay (page %s)" % C.page["kind"])
	check(C.jt(C.META["variants"].get(variant)) and C.hullFunds() == purse, "with the same pay and the story ship")
	var saved: Dictionary = JSON.parse_string(C.save_text())
	check(saved.get("battle") == null and saved["run"].get("reward") != null and C.jt(saved["meta"]["variants"].get(variant)), "and its own save holds them together")


func _first_change(a, b, at := "") -> String:
	if a is Dictionary and b is Dictionary:
		for key in a:
			if _text(a[key]) != _text(b.get(key)):
				return _first_change(a[key], b.get(key), at + "." + str(key))
		return "%s: new keys %s" % [at, b.keys().filter(func(key): return not a.has(key))]
	if a is Array and b is Array and a.size() == b.size():
		for i in a.size():
			if _text(a[i]) != _text(b[i]):
				return _first_change(a[i], b[i], at + "[%d]" % i)
	return "%s: %s, was %s" % [at, str(b).left(80), str(a).left(80)]


func _outcome_refused() -> void:
	var spoil := {
		"another run's": func(sb): sb["t0"] = "another",
		"damaged": func(sb): sb["data"] = str(sb["data"]).substr(0, 400),
		"no such result": func(sb): sb["outcome"] = "draw",
	}
	for why in spoil:
		_decide("win")
		check(C.save_battle_round({}), why + ": saved")
		var data: Dictionary = JSON.parse_string(C.save_text())
		spoil[why].call(data["battle"])
		C = _fresh(true)
		C.load_save_text(JSON.stringify(data))
		C.titleScreen()
		C.act("continueRun")
		check(C.page["kind"] == "map" and C.pending_battle == null and C.saved_battle == null and int(C.RUN["stats"].get("battles", 0)) == 0,
			"%s record: Continue opens the checkpoint with nothing paid (%s)" % [why, C.page["kind"]])
