# Shared headless bot harness. By default it plays one battle from a real campaign start (issue 359 part c).
#   godot --headless --path godot --script res://tools/ci/bot_battle.gd [-- --seed N]
# Issue 2739: add --unlocked FACTION ADMIRAL HULL after -- to buy and field that hull in two rules fights.
# Issue 2769: scenes/battle/test/enemy_boss_bot_test.gd reuses the scene playback and watchdog for fixed boss scenarios.
# For campaign runs, the campaign makes the run, fleet and battle with its own functions and buttons
# (titleScreen, newRunScreen, pickFaction, startRun, pickAspect, enterNode), exactly as godot/main/campaign_host.gd
# wires it: external battle mode, battle_setup builds the rules battle through rules/battle_api.gd, and the real battle
# scene (scenes/battle/battle.tscn, HUD, effects, world, sound) plays it with both sides on the game's AI (its --bot
# mode). When the scene reports the end, the campaign takes the result through finish_battle, as in the game.
# Fails (exit 1) on: any script error, any "unknown event" line from the battle scene, a battle that does not end
# (softlock or the time limit), or a campaign that never reaches a battle. Fixed seed, no retries.
# It always ends by itself: a watchdog (_process) fails the check on the first script error and at the time limit, even
# when the script error has stopped _run for good (a script that does not compile used to leave it waiting forever).
# Ship files: GitHub's checkout has no godot/gen, so every ship is the plain placeholder block. That is allowed here and
# reported: the capture stop (render/placeholder_guard.gd, issue 350) belongs to picture scripts and is never called.
extends SceneTree

const Campaign = preload("res://campaign/campaign.gd")
const BattleAPI = preload("res://rules/battle_api.gd")
const BattleScene = preload("res://scenes/battle/battle.tscn")
const JSM = preload("res://rules/jsm.gd")
const World = preload("res://world/world.gd")
const PG = preload("res://render/placeholder_guard.gd")

const LIMIT_S := 290.0   # real seconds, leaving time for the headless runner's 300 s limit
const LEGACY_HULLS := {"reliquary": "u_carrier", "cathedral": "u_battleship", "ascendant": "u_dread"}


class ErrLog extends Logger:
	var script_errors := 0
	var unknown := 0
	var first: Array = []
	var mutex := Mutex.new()

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _bt: Array) -> void:
		var msg := rationale if rationale != "" else code
		mutex.lock()
		if msg.contains("unknown event"):
			unknown += 1
			if first.size() < 8: first.append(msg)
		elif error_type == Logger.ERROR_TYPE_SCRIPT:
			script_errors += 1
			if first.size() < 8: first.append("%s (%s:%d %s)" % [msg, file.get_file(), line, function])
		mutex.unlock()


var C
var api
var requested := false
var log := ErrLog.new()
var t0 := 0
var ended := false   # set when the check has printed its result and asked to quit
var retreated: Array = []   # nodes the bot pulled back from; it picks another open fight before meeting one again


func _init() -> void:
	OS.add_logger(log)
	t0 = Time.get_ticks_msec()
	_run.call_deferred()


func _process(_delta: float) -> bool:
	# The watchdog, called by the engine every frame whatever _run is doing. _run is a coroutine: a script error inside it
	# stops it for good, and then nothing would ever call quit. On GitHub that made this step sit until the job's 30 minute
	# limit, so a broken script showed as "cancelled" instead of failed (commit 138ff38). Now the first script error ends
	# the check on the next frame, and so does the time limit if _run can no longer check it.
	if ended:
		return false
	if log.script_errors > 0:
		_fail("%d script error(s); the check stops at the first one" % log.script_errors)
	elif log.unknown > 0:
		_fail("%d unknown event line(s)" % log.unknown)
	elif (Time.get_ticks_msec() - t0) / 1000.0 > LIMIT_S + 5.0:
		_fail("the check did not end in %d s" % int(LIMIT_S))
	return false


func _fail(why: String) -> void:
	if ended:
		return
	ended = true
	printerr("bot battle: FAIL: " + why)
	for l in log.first:
		printerr("  " + str(l))
	OS.remove_logger(log)
	quit(1)


func _setup(run: Dictionary, cfg: Dictionary) -> Dictionary:
	api = BattleAPI.new()
	var e: String = api.load_rules()
	if e != "":
		_fail("rules: " + e)
		return {}
	api.new_battle(run, cfg)
	return api.R.B


func _pick(acts: Array) -> Variant:
	# the first enabled button in this order; on the map, a battle node before any other node
	var on: Array = acts.filter(func(x): return int(x[2]) == 1)
	for name in ["closeModal", "storyCore", "beat3", "startRun", "pickAspect"]:
		for x in on:
			if x[0] == name: return x
	var nodes: Array = on.filter(func(x): return x[0] == "enterNode")
	for x in nodes:
		var n = C.findNode(str(x[1]))
		if n != null and str(n.get("type")) in ["battle", "elite", "boss"]: return x
	if not nodes.is_empty(): return nodes[0]
	for name in ["eventChoice", "takePerk", "takeSalvage", "takeMod", "backMap"]:
		for x in on:
			if x[0] == name: return x
	return null


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var seed := 359
	var i := a.find("--seed")
	if i >= 0 and i + 1 < a.size(): seed = int(a[i + 1])
	i = a.find("--unlocked")
	if i >= 0:
		if i + 3 >= a.size():
			_fail("--unlocked needs FACTION ADMIRAL HULL")
			return
		if await _run_unlocked(seed, a[i + 1], a[i + 2], a[i + 3]):
			_pass()
		return
	if not _start(seed): return
	var clicks := 0
	while not requested and clicks < 200:
		clicks += 1
		var x: Variant = _pick(C.screen_acts())
		if x == null:
			_fail("no button to press on page %s (modal %s)" % [str(C.page.get("kind")), str(C.modal_d.get("kind")) if C.modal_d != null else "none"]); return
		C.act(str(x[0]), str(x[1]))
	if not requested or api == null:
		_fail("the campaign did not reach a battle in %d clicks" % clicks); return
	var cfg: Dictionary = C.pending_battle
	print("bot battle: seed %d, %s run as %s, %d clicks to the first battle (%s against %s, node %s)" % [seed, str(C.RUN["fac"]), str(C.RUN["admiral"]), clicks, str(cfg.get("kind")), str(cfg.get("fac")), str(C.RUN.get("curNode"))])
	if await _play_battle() != "":
		_pass()


func _start(seed: int, unlocked := false) -> bool:
	requested = false
	api = null
	C = Campaign.new()
	var err: String = C.load_tables()
	if err != "":
		_fail("campaign tables: " + err)
		return false
	C.persist_on = false
	C.fixed_clock = true
	C.META = C.defaultMeta()
	if unlocked:
		C.set_playtest_all(true)
	C.battle_mode = "external"
	C.battle_setup = _setup
	C.battle_requested.connect(func(): requested = true)
	C.rng.rnd_seed(seed & 0xFFFFFFFF)   # as campaign_host.gd _seed_campaign for bot runs
	# a real campaign start, through the campaign's own buttons
	C.titleScreen()
	C.act("newRunScreen")
	return true


func _click(name: String, arg := "") -> bool:
	if not C.screen_acts().has([name, arg, 1]): return false
	C.act(name, arg)
	return true


func _unlocked_pick(have_hull: bool) -> Variant:
	var acts: Array = C.screen_acts().filter(func(x): return int(x[2]) == 1)
	var kinds := ["battle", "elite", "shipyard"] if have_hull else ["shipyard", "battle", "elite"]
	for again in [false, true]:
		for kind in kinds:
			for x in acts:
				if x[0] == "enterNode" and C.findNode(x[1]).get("type") == kind and (again or not retreated.has(x[1])): return x
	# Use normal rewards to pay for the hull. Scrap a wreck for credits when offered; a protocol offer is always taken (issue 4049 Package 2A cut the decline).
	for x in acts:
		if x[0] == "takeSalvage" and str(x[1]).ends_with(":cred"): return x
	for name in ["prizeConfirm", "rewardNext", "takeBoon", "takeRelic", "leaveYard", "repairStop", "refuseCoreEat"]:
		for x in acts:
			if x[0] == name: return x
	return _pick(acts)


func _make_room(tpl: String) -> void:
	if not C.yard_node["stock"]["hulls"].has(tpl) or C.screen_acts().has(["buyHull", tpl, 1]):
		return
	# Sell real ships only if the proceeds and freed CP make this purchase possible. Keep at least one ship.
	var ships: Array = C.RUN["fleet"].duplicate()
	ships.sort_custom(func(a, b): return float(C.HULLS[a["tpl"]]["cp"]) > float(C.HULLS[b["tpl"]]["cp"]))
	var funds: float = C.hullFunds()
	var price := float(C.preview_op("buyHull", tpl)[0]["cost"])
	var cp: float = C.fleetCP() + float(C.HULLS[tpl]["cp"])
	var sales: Array[String] = []
	for ship in ships.slice(0, ships.size() - 1):
		sales.append(ship["uid"])
		funds += C.sellValue(ship)
		cp -= float(C.HULLS[ship["tpl"]]["cp"])
		if funds >= price and cp <= float(C.RUN["cpCap"]):
			for uid in sales:
				if not _click("sellShip", uid) or not _click("sellConfirm", uid):
					_fail("could not sell ship %s to make room for %s" % [uid, tpl])
					return
			return


func _run_unlocked(seed: int, fac: String, admiral: String, tpl: String) -> bool:
	print("bot battle: unlocked seed %d, %s as %s, buying %s" % [seed, fac, admiral, tpl])
	retreated.clear()
	if not _start(seed, true): return false
	var hull_unlocked: bool = C.legacyHullOn(LEGACY_HULLS[tpl]) if LEGACY_HULLS.has(tpl) else C.HULL_VARIANTS.has(tpl) and C.variantOwned(tpl)
	if not C.playtestAll() or not hull_unlocked or C.factionOfTpl(tpl) != fac or C.factionGate(fac, tpl) != null:
		_fail("expected a legal unlocked hull for %s, got %s" % [fac, tpl])
		return false
	if (not _click("pickFaction", fac) or C.picked_admiral == admiral
			or not _click("pickAdmiral", admiral) or not _click("startRun")
			or C.RUN == null or C.RUN["fac"] != fac or C.RUN["admiral"] != admiral):
		_fail("could not launch %s with non-default admiral %s" % [fac, admiral])
		return false
	var uid := ""
	var deployed_fights := 0
	for _step in 200:
		if ended: return false
		if requested:
			var result := await _play_rules_battle(uid, tpl)
			if result == "": return false
			if result == "retreat": continue   # the fight is still on the map, so it does not count: the bot plays it again
			if uid != "":
				deployed_fights += 1
				if deployed_fights == 2:
					print("bot battle: %s %s settled two fights with purchased ship %s" % [fac, tpl, uid])
					return true
			if result == "loss":
				_fail("the run ended before two fights with %s" % tpl)
				return false
			continue
		if uid == "" and C.modal_d == null and C.page.get("kind") == "shipyard":
			_make_room(tpl)
			if ended: return false
			var before: Array = C.RUN["fleet"].map(func(s): return s["uid"])
			var funds: float = C.hullFunds()
			if _click("buyHull", tpl):
				var bought: Array = C.RUN["fleet"].filter(func(s): return not before.has(s["uid"]))
				if (bought.size() != 1 or bought[0]["tpl"] != tpl or str(bought[0]["uid"]).is_empty()
						or C.hullFunds() >= funds or C.fleetCP() > float(C.RUN["cpCap"])):
					_fail("purchase did not add one affordable %s to the fleet" % tpl)
					return false
				uid = bought[0]["uid"]
				print("bot battle: bought %s as %s at node %s, paid %.0f %s" % [tpl, uid, C.RUN["curNode"], funds - C.hullFunds(), C.hullKey()])
		var x: Variant = _unlocked_pick(uid != "")
		if x == null:
			_fail("no campaign action on page %s (modal %s, node %s)" % [C.page.get("kind"), C.modal_d.get("kind") if C.modal_d != null else "none", C.RUN.get("curNode")])
			return false
		C.act(x[0], x[1])
	_fail("did not settle two fights with %s within 200 campaign actions" % tpl)
	return false


func _deployed(uid: String, tpl: String) -> String:
	for u in api.R.B["units"]:
		var ship = u.get("ship")
		if u.get("side") != "player" or ship == null or ship.get("uid") != uid: continue
		var cells: Array = api.R.footOf(u)
		if u.get("tpl") != tpl or u.get("dead") or str(u.get("id", "")).is_empty(): return ""
		if tpl == "ascendant" and cells.size() != 2: return ""
		for h in cells:
			var occupant = api.R.unitAt(h.q, h.r)
			if not api.R.onBoard(h.q, h.r) or occupant == null or occupant.get("id") != u["id"]: return ""
		return u["id"]
	return ""


func _battle_ready() -> bool:
	requested = false
	if ended: return false
	if api == null or api.phase == "halted":
		_fail("battle setup failed: %s" % (str(api.halted) if api != null else "no battle API"))
		return false
	return true


func _play_rules_battle(uid: String, tpl: String) -> String:
	if not _battle_ready(): return ""
	if uid != "":
		var battle_id := _deployed(uid, tpl)
		if battle_id == "":
			_fail("purchased %s (%s) did not deploy at node %s" % [tpl, uid, C.RUN["curNode"]])
			return ""
		print("bot battle: deployed %s (%s) as unit %s at node %s, battle seed %s" % [tpl, uid, battle_id, C.RUN["curNode"], api.R.B["seed"]])
	# Use the same battle API and ship AI as the scene, without playing the animation queue for every campaign stop.
	for step in 2000:
		if step % 8 == 0:
			await process_frame
			if ended: return ""
		match api.phase:
			"over":
				var result: String = api.battle_result()
				print("bot battle: result %s after %d rounds at node %s" % [result, int(api.R.B["round"]), C.RUN["curNode"]])
				if result == "retreat": return _settle_retreat()
				return _settle_battle(result)
			"player":
				var id := ""
				for u in api.view()["units"]:
					if u["side"] == "player" and not u["dead"] and not u["activated"] and not u["squadron"]:
						id = u["id"]
						break
				if id == "":
					if api._alt: api.end_activation()
					else: api.end_turn()
				else:
					var round_before := int(api.R.B["round"])
					api.ai_activate(id)
					var unit = api.unit(id)
					if api.phase == "player" and int(api.R.B["round"]) == round_before and unit != null and not C.jt(unit.get("activated")):
						api.end_activation(id)
				api.take_events()
			"enemy":
				api.step()
			_:
				_fail("unexpected rules phase %s at node %s" % [api.phase, C.RUN["curNode"]])
				return ""
	_fail("rules battle at node %s did not end in 2000 steps" % C.RUN["curNode"])
	return ""


func _play_battle() -> String:
	if not _battle_ready(): return ""
	var b = BattleScene.instantiate()
	b.in_campaign = true
	b.args["sector_setting"] = World.sector_setting(C.RUN)
	var out := await _play_scene(b)
	if ended: return ""
	var res := str(out.get("result", ""))
	print("bot battle: result %s after %d rounds, %d enemy ships destroyed, %d of ours lost, %.1f s real time" % [res, int(out.get("rounds", 0)), int(out.get("killed", 0)), int(out.get("lost", 0)), (Time.get_ticks_msec() - t0) / 1000.0])
	var settled := _settle_battle(res, out.get("errors", []))
	await _close_scene(b)
	return settled


func _play_scene(b, label := "the battle") -> Dictionary:
	# The real battle scene, with both sides on the game's AI and the normal playback queue.
	Engine.time_scale = 40.0   # as main.gd --bot-runs (--fast default)
	Engine.max_fps = 0
	b.external = true
	b.bot = true
	b.can_retreat = false
	root.add_child(b)
	var out := {}
	var done := [false]
	b.finished.connect(func(r): out.merge(r); done[0] = true)
	b.begin_with(api)
	while not done[0]:
		await process_frame
		if ended: return {}   # the watchdog has already failed the check
		if (Time.get_ticks_msec() - t0) / 1000.0 > LIMIT_S:
			_fail("%s did not end within the check's %d s limit (phase %s, round %s)" % [label, int(LIMIT_S), str(api.phase), str(b.V.get("round") if b.V is Dictionary else "?")])
			return {}
	Engine.time_scale = 1.0
	return out


func _close_scene(b) -> void:
	b.queue_free()
	await process_frame
	await process_frame
	load("res://render/static_caches.gd").clear_all()   # issue 1204: the game's one list of GPU-holding statics


# A lost objective fight with ships still alive settles as a retreat, passed on as campaign_host.gd does: the fleet jumps
# back to its last stop and the fight stays on the map. Issue 4049 Package 2A: taking every protocol offer (no decline for
# credits) moved the unlocked runs onto a path that meets one.
func _settle_retreat() -> String:
	var node = C.RUN["curNode"]
	var bad: Array = []
	if log.script_errors > 0: bad.append("%d script error(s)" % log.script_errors)
	if log.unknown > 0: bad.append("%d unknown event line(s)" % log.unknown)
	C.finish_battle("retreat", api.R.B)
	retreated.append(node)
	var n = C.findNode(node) if node != null else null
	print("bot battle: retreat from node %s, campaign page after the battle: %s" % [node, str(C.page.get("kind"))])
	if C.pending_battle != null or C.RUN.get("curNode") != null or n == null or C.jt(n.get("done")) or C.page.get("kind") != "map":
		bad.append("the campaign did not send the fleet back with the fight still on the map")
	if not bad.is_empty():
		_fail("; ".join(PackedStringArray(bad))); return ""
	return "retreat"


func _settle_battle(res: String, errors := []) -> String:
	var bad: Array = []
	if not (res in ["win", "loss"]): bad.append("the battle ended as \"%s\", not a win or a loss" % res)
	for e in errors: bad.append("battle error: " + str(e))
	if log.script_errors > 0: bad.append("%d script error(s)" % log.script_errors)
	if log.unknown > 0: bad.append("%d unknown event line(s)" % log.unknown)
	if res in ["win", "loss"]:
		# As in campaign_host.gd. A defeat moves RUN to the end page and clears the live pointer.
		var run: Dictionary = C.RUN
		var previous_wins := int(run["stats"]["battles"])
		C.finish_battle(res, api.R.B)
		print("bot battle: campaign page after the battle: %s" % str(C.page.get("kind")))
		var report: Dictionary = run.get("last_battle_report", {})
		if not C.jt(api.R.B.get("finished")) or C.pending_battle != null or C.B != null or report.get("result") != res:
			bad.append("the campaign did not finish the battle")
		if res == "win" and int(run["stats"]["battles"]) != previous_wins + 1:
			bad.append("the campaign did not record the win")
	if not bad.is_empty():
		_fail("; ".join(PackedStringArray(bad))); return ""
	return res


func _pass() -> void:
	if ended: return
	if log.script_errors > 0 or log.unknown > 0:
		_fail("%d script error(s), %d unknown event line(s)" % [log.script_errors, log.unknown])
		return
	ended = true
	OS.remove_logger(log)
	print("bot battle: placeholder hulls drawn: %d (allowed here: GitHub has no ship files; the capture stop is not called)" % PG.count)
	print("bot battle: 0 script errors, 0 unhandled events")
	print("bot battle: PASS")
	quit(0)
