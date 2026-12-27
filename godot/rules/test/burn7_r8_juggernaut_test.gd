# Issue 4837 (Burn-7 R8): a ship with Juggernaut braces on its own ram and still fires its ready guns that turn.
#   RAM       the ram braces it with every Brace defence, it holds its hex, and its guns stay ready
#   HOLD      Surge and a fleet skill that hand it movement still move, turn and ram nothing
#   ODDS      the same forecast and the same damage as an unbraced twin on the same dice, and the forecast matches real shots
#   FIRE      every bearing gun fires through the public order, then nothing is left to do
#   VOLLEY    a Command volley fires its guns too, and never the guns of a ship under a Brace order
#   ORDER     a Brace order, a cut ram followed by one, Unbreakable and a ram without Juggernaut all block fire as before
#   BOT       the bot's ram is followed by its guns, in one activation
#   FUZZ      random battles of all six factions played on this rule and on the old one, which part only when a braced rammer fires
#   LIVE      the real battle screen: ram, card open, guns armed, forecast shown, fired, End ship
#   LIVE END  the same screen hands over by itself when no gun bears, and a Brace order still ends the ship at once
#   FAULT     the old rule (any Brace blocks fire) fails RAM, FIRE, VOLLEY, BOT, FUZZ and LIVE
#   LOG       no engine or script errors
# The rules, the HUD, the orders and the screen refresh are the game's own. Only the ship models and board marks are stand-ins.
# Run: godot --headless --path godot --script res://rules/test/burn7_r8_juggernaut_test.gd
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Hud := preload("res://ui/battle/hud.gd")
const Sfx := preload("res://audio/sfx.gd")
const PlayLog := preload("res://scenes/battle/play_log.gd")
const KIT := preload("res://tools/ci/fuzz_kit.gd")
const NAME := "burn7_r8_juggernaut_test"
const SCRIPT := "res://rules/test/burn7_r8_juggernaut_test.gd"
const JUGG := [{"id": "d_jugg", "r": 0}]
const SHOTS := 1500
const LINES := 42
const STEPS := 36
const ORDERS := [["ram", 20], ["fire", 22], ["move", 8], ["rotate", 5], ["ability", 5], ["brace", 5], ["command", 5], ["end", 14]]


# The planted fault: the rule as it stood before issue 4837.
class OldRules extends "res://rules/rules.gd":
	func ramBraced(_u) -> bool: return false


# The shared fuzz kit, playing the old rule.
class OldKit extends KIT:
	func _fresh_rules() -> String:
		var err := super()
		if err != "":
			return err
		api.R = OldRules.new()
		R = api.R
		return R.load_tables(API.TABLES_PATH)


class Stand extends Battle.ShipView:
	func set_selected(_on: bool, _col := Color.WHITE) -> void: pass
	func set_targeted(_on: bool, _col := Color.WHITE) -> void: pass
	func is_targeted() -> bool: return true


# An order goes to the rules and comes back through the game's own queue. Only the picture of it is skipped.
class Bare extends Battle:
	func _ready() -> void:
		set_process(false)

	func _overlay() -> void: pass
	func _clear_overlay() -> void: pass
	func _frame_planning() -> void: pass

	func _play_batch(bt: Dictionary) -> void:
		if (bt["events"] as Array).is_empty():
			await super._play_batch(bt)
		else:
			await get_tree().process_frame

	func _sync(view: Dictionary) -> void:
		V = view
		_v_rev += 1
		_index_view()
		for u in V["units"]:
			if not views.has(u["id"]):
				var stand := Stand.new()
				stand.process_mode = Node.PROCESS_MODE_DISABLED
				views[u["id"]] = stand
				add_child(stand)


class ErrorSink extends Logger:
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != ERROR_TYPE_WARNING:
			errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])


var sink := ErrorSink.new()
var tables := API.TableCache.new()
var faults: Array[String] = []
var failures := 0
var sections := 0
var old := false   # play on the old rule
var told := []   # the events a step reported
var fuzzed := ""
var api: API
var R
var u: Dictionary   # the ship that rams
var ally: Dictionary
var t: Dictionary   # the ship it rams
var far: Dictionary


func _init() -> void:
	GUARD.arm(self, "burn7_r8_juggernaut_test")
	OS.add_logger(sink)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		faults.append(what)


func _item(id: String, what: String) -> void:
	sections += 1
	if faults.is_empty():
		print("PASS %s: %s" % [id, what])
	else:
		failures += 1
		print("FAIL %s: %s (%d faults; first: %s)" % [id, what, faults.size(), "; ".join(faults.slice(0, 4))])
	faults.clear()


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	if KIT.options().has("case"):
		_again(KIT.options())
		return
	_ram()
	_item("RAM", "the ram braces the ship, every Brace defence works and the guns stay ready")
	_hold()
	_item("HOLD", "Surge and Loose Pack hand it movement and it still holds its hex")
	_odds()
	_item("ODDS", "the forecast matches an unbraced twin and %d real shots a gun" % SHOTS)
	_fire()
	_item("FIRE", "every bearing gun fires by order, then the ship has nothing left")
	_volley()
	_item("VOLLEY", "a Command volley fires the rammer's guns and not a braced ship's")
	_order()
	_item("ORDER", "a Brace order and every other Brace still block fire")
	_bot()
	_item("BOT", "the bot rams and then fires in the same activation")
	_fuzz()
	_item("FUZZ", "this rule and the old one part only when a braced rammer fires (%s)" % fuzzed)
	await _live()
	_item("LIVE", "the battle screen keeps the ship up, its guns fire and End ship works")
	await _live_end()
	_item("LIVE END", "no gun left hands over by itself, and a Brace order ends the ship at once")
	await _fault()
	_item("FAULT", "the old rule fails each of the rows it broke")
	_check(sink.errors.is_empty(), "%s" % [sink.errors.slice(0, 3)])
	_item("LOG", "no engine or script errors")
	if sections != 12:
		failures += 1
		print("FAIL: %d of 12 sections ran" % sections)
	print("burn7_r8_juggernaut_test: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


# ---------------------------------------------------------------- the board

# Two Hullbreakers against two Meridian ships in the open. The first has a clear three-hex run at an enemy too big to sink.
func _board(boons: Array, more := {}) -> void:
	api = API.new()
	if old:
		api.R = OldRules.new()
		_check(api.R.load_tables(API.TABLES_PATH) == "", "the old rules load")
	else:
		_check(api.load_rules(API.TABLES_PATH, tables) == "", "the rules load")
	R = api.R
	api.new_battle_scenario({"seed": 4837, "sector": 1, "admiral": "grax", "fac_player": "hullbreakers",
		"fleet": ["c_marauder", "c_reaver"], "fac": "meridian", "enemies": ["h_picket", "h_picket"], "boons": boons,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "alt": true}.merged(more, true))
	R.B["terrain"] = {}
	R.B["cp0"] = null
	R._tc = {}
	var mine: Array = R.caps("player")
	var foes: Array = R.caps("enemy")
	u = mine[0]
	ally = mine[1]
	t = foes[0]
	far = foes[1]
	u.merge({"q": 5, "r": 8, "facing": 0, "mp": 5, "turnsLeft": 2}, true)
	ally.merge({"q": 5, "r": 11, "facing": 0}, true)
	t.merge({"q": 8, "r": 8, "facing": 3, "hp": 4000.0, "maxHp": 4000.0, "shp": 0.0, "sec": null}, true)
	far.merge({"q": 10, "r": 8, "facing": 3, "hp": 4000.0, "maxHp": 4000.0, "shp": 0.0, "sec": null}, true)
	for foe: Dictionary in foes:
		R.syncShields(foe)
	# Real guns beside the hull's own, so several bear dead ahead after the run.
	for row in [["battery", "F"], ["autocannon", "T"], ["lance", "F"]]:
		u["weapons"].append(R.mkWeapon(row[0], row[1], {}).merged({"fired": false, "cdLeft": 0, "off": 0}, true))
	api.human_handoff = true
	api.version += 1
	api.take_events()


func _ram_it() -> void:
	_check(api.ram(u["id"]), "the ram goes in")
	_check(R.jt(u.get("rammed")) and R.hdist(u, t) == 1, "the rammer stands %s hexes from its target" % R.hdist(u, t))


func _view_of(ship: Dictionary) -> Dictionary:
	for v in api.view()["units"]:
		if v["id"] == ship["id"]:
			return v
	return {}


func _guns(ship: Dictionary) -> Array:
	return range(ship["weapons"].size()).filter(func(i): return ship["weapons"][i]["k"] != "flak")


func _bearing(ship: Dictionary, foe: Dictionary) -> Array:
	return _guns(ship).filter(func(i): return R.inReach(ship, ship["weapons"][i], foe))


# Every way a ship could still fire, asked on guns that are all loaded.
func _fire_ways(ship: Dictionary, foe: Dictionary) -> Dictionary:
	for w in ship["weapons"]:
		w["fired"] = false
		w["cdLeft"] = 0
	api.version += 1
	var wi: int = _bearing(ship, foe)[0]
	var w: Dictionary = ship["weapons"][wi]
	var seen := _view_of(ship)
	return {
		"readyList": not R.readyList(ship).is_empty(),
		"canFire": R.canFire(ship, w, foe),
		"shotOk": R.shotOk(ship, w, foe),
		"bonus": R._can_bonus_shot(ship, w, foe),
		"arc": R.treeArcLegal(ship, w, foe),
		"range": R.treeRangeLegal(ship, w, foe),
		"view": bool(seen["weapons"][wi]["ready"]) and not bool(seen["brace_blocks_fire"]),
		"api": api.can_fire(ship["id"], wi, foe["id"]),
		"forecast": bool(api.preview_fire(ship["id"], wi, foe["id"])["can"]),
		"ui": api.ui_info(ship["id"])["weapons"][wi]["targets"].any(func(row): return row["id"] == foe["id"] and row["can"]),
	}


func _all(ways: Dictionary, answer: bool, what: String) -> void:
	for way: String in ways:
		_check(ways[way] == answer, "%s: %s says %s" % [what, way, ways[way]])


# ---------------------------------------------------------------- the rules

func _ram() -> void:
	_board(JUGG + [{"id": "i_wall", "r": 0}, {"id": "d_bastion", "r": 0}, {"id": "i_brace", "r": 0}])
	_check(R.jt(u["fx"].get("juggBrace")) and R.jt(u["fx"].get("bastion")) and R.jt(u["fx"].get("wallBrace")), "the run's protocols reach the ship")
	ally.merge({"q": 7, "r": 9}, true)
	u["shp"] = 0.0
	R.syncShields(u)
	var plain := float(R.expectedVs(far, far["weapons"][0], u.merged({"q": 7}, true))["hull"])
	_ram_it()
	_check(R.jt(u.get("braced")) and u.get("order") == null, "it is braced without an order")
	# The Brace defences: less hull damage, Shield Wall cover, Bastion's shield refill and Brace counter-fire.
	_check(absf(R.braceMul(u) - (1.0 - 0.4 - float(u["fx"].get("bracePlus", 0.0)))) < 1e-6 and R.braceMul(u) < 0.61, "hull damage is cut to %s" % R.braceMul(u))
	_check(ally.get("coverBy") == u["id"] and R.braceMul(ally) < 1.0, "the ship beside it is covered")
	_check(u["shMax"] > 0 and u["shp"] == u["shMax"], "Bastion refilled the shield (%s of %s)" % [u["shp"], u["shMax"]])
	u["shp"] = 0.0
	R.syncShields(u)
	_check(plain > 0.0 and float(R.expectedVs(far, far["weapons"][0], u)["hull"]) < plain * 0.75, "an enemy shot does less to it than before the ram")
	var shooter_hp: float = t["hp"]
	var gun: Dictionary = R.mkWeapon("autocannon", "T", {}).merged({"shots": 4, "dmg": 2, "r": 8, "opt": 2, "acc": 999, "off": 0, "fired": false, "cdLeft": 0}, true)
	t["weapons"] = [gun]
	_check(R.fireWeapon(t, 0, u) and t["hp"] < shooter_hp, "Brace counter-fire answers a hit")
	# The guns: ready by every question the rules and the screen ask.
	_check(api.R.B["activeUnit"] != null and is_same(api.R.B["activeUnit"], u) and not R.jt(u.get("activated")), "its activation stays open")
	var ways := _fire_ways(u, t)
	_all(ways, true, "after the ram")
	_check(R.readyList(u).size() == u["weapons"].size() and api.ui_info(u["id"])["can_act"], "every gun is ready and the ship can still act")
	_check(R.ramBraced(u) and not R.braceBlocksFire(u) and _view_of(u)["braced"], "the view shows it braced with its guns free")
	# The hex: no second move, turn, ram, Brace or ability.
	_locked("after the ram")
	# The next turn starts clean.
	R.startSideTurn("player")
	_check(not R.jt(u.get("braced")) and not R.jt(u.get("rammed")) and u["mp"] > 0 and R.canRotate(u) and not R.ramBraced(u), "it moves again next turn")


func _locked(what: String) -> void:
	var here := [u["q"], u["r"], u["facing"]]
	var states: Array = R.computeReach(u).states
	_check(states.all(func(s): return s.q == u["q"] and s.r == u["r"] and s.f == u["facing"]), "%s: %d poses are in reach" % [what, states.size()])
	_check(api.reach(u["id"]).size() == states.size() and int(_view_of(u)["moveLeft"]) == 0, what + ": the view still offers movement")
	_check(not R.canRotate(u) and not api.rotate(u["id"], 1) and not api.rotate(u["id"], -1), what + ": it can turn")
	_check(R.ramInfo(u) == null and not api.ram(u["id"]), what + ": it can ram again")
	_check(not R.canOrder(u, "brace") and not api.order(u["id"], "brace") and not R.canAbility(u), what + ": it takes another order")
	var step := {"q": int(u["q"]) - 1, "r": int(u["r"]), "f": int(u["facing"]), "cost": 9, "path": []}
	_check(not api.move(u["id"], step) and [u["q"], u["r"], u["facing"]] == here, what + ": it moved")


func _hold() -> void:
	# The same Command and skill do move a ship that rammed without Juggernaut, so the board leaves room to move.
	for boons in [[], JUGG]:
		var says := "with Juggernaut" if not boons.is_empty() else "without it"
		_board(boons, {"lineage": {"id": "grax", "picks": ["B:0:1"], "capstone": null}})
		_check(R.treeSkill("loosePack") != null, "Loose Pack is flown " + says)
		_ram_it()
		if boons.is_empty():
			_check(R.computeReach(u).states.size() > 1, "Loose Pack moves a plain rammer")
		else:
			_locked("Loose Pack")
		_check(api.command() and u["mp"] > 0 and u["turnsLeft"] > 0, "Surge hands movement and turns to the rammer " + says)
		if boons.is_empty():
			_check(R.computeReach(u).states.size() > 1 and R.canRotate(u), "Surge moves a plain rammer")
			continue
		_locked("Surge")
		_all(_fire_ways(u, t), true, "after Surge")
		_check(api.R.B["activeUnit"] != null and is_same(api.R.B["activeUnit"], u), "Surge leaves the rammer up")
		api.human_handoff = false
		for w in u["weapons"]:
			w["fired"] = true
		_check(api._done_raw(u), "movement it cannot use never holds a spent rammer open")
	# A Chorus hull's first turn is free, so a turn alone would be enough to pivot it.
	_board(JUGG, {"admiral": "razormaw", "fac_player": "chorus", "fleet": ["b_brood", "b_brood"]})
	_ram_it()
	_check(api.command() and u["turnsLeft"] > 0 and R.freePivot(u), "Surge hands a Chorus rammer a turn")
	_locked("a free pivot")


func _odds() -> void:
	_board(JUGG)
	_ram_it()
	var twin: Dictionary = R.dup(u)
	twin["braced"] = false
	var guns := _bearing(u, t)
	_check(guns.size() >= 2, "%d guns bear on the rammed ship" % guns.size())
	_check(R.previewVolley(u, guns, t) == R.previewVolley(twin, guns, t), "Brace changes the rammer's own volley forecast")
	# Point defence stops some torpedoes and is spent by them, so it is off for the whole row.
	for foe in [t, far]:
		foe["intercepts"] = 0
	# The same dice, shot by shot: braced by its ram or not, the rammer deals the same damage.
	var target := t.duplicate(true)
	var rammer := u.duplicate(true)
	for wi: int in guns:
		var braced := _shots(wi, target, rammer, 200)
		_check(braced == _shots(wi, target, rammer.merged({"braced": false}, true), 200) and braced.max() > 0.0, "gun %d deals other damage from a braced ship" % wi)
	# The forecast against the average. It has never counted criticals, so none are rolled here.
	rammer["crit"] = -1000.0
	for wi: int in guns:
		t.merge(target, true)
		var shown: Dictionary = api.preview_fire(u["id"], wi, t["id"])
		_check(shown["can"] and shown["hit"] > 0.0 and shown["hull"] > 0.0, "gun %d has odds" % wi)
		var mean: float = _shots(wi, target, rammer, SHOTS).reduce(func(a, b): return a + b, 0.0) / SHOTS
		_check(absf(mean - shown["hull"]) <= shown["hull"] * 0.05, "gun %d: the forecast says %.2f hull and %d shots dealt %.2f" % [wi, shown["hull"], SHOTS, mean])


# The hull each of n shots took, every one from the same two ships and the dice that follow one seed.
func _shots(wi: int, target: Dictionary, rammer: Dictionary, n: int) -> Array:
	var out := []
	R.rng.rnd_seed(4837)
	for i in n:
		t.merge(target.duplicate(true), true)
		u.merge(rammer.duplicate(true), true)
		if not R.fireWeapon(u, wi, t):
			_check(false, "gun %d refused a shot the forecast offered" % wi)
			return [0.0]
		out.append(target["hp"] - t["hp"])
	t.merge(target.duplicate(true), true)
	u.merge(rammer.duplicate(true), true)
	R.events.clear()
	return out


# Fires every bearing gun by order. Returns how many went off.
func _fire_all() -> int:
	var fired := 0
	for wi: int in _bearing(u, t):
		if api.fire(u["id"], wi, t["id"]):
			fired += 1
	return fired


func _fire() -> void:
	_board(JUGG)
	_ram_it()
	var bearing := _bearing(u, t)
	var hull: float = t["hp"]
	api.take_events()
	_check(_fire_all() == bearing.size() and bearing.size() >= 2, "every bearing gun fires")
	var shots: Array = api.take_events().filter(func(e): return e.get("t") == "fire" and e.get("unit") == u["id"])
	_check(shots.size() == bearing.size() and t["hp"] < hull, "%d shots landed %s hull" % [shots.size(), hull - t["hp"]])
	_check(R.jt(u.get("braced")) and R.braceMul(u) < 0.61, "it is still braced after firing")
	_check(bearing.all(func(i): return not api.can_fire(u["id"], i, t["id"])), "no gun fires twice")
	_check(is_same(api.R.B["activeUnit"], u), "the person's last shot leaves the ending to the screen")
	_locked("after firing")
	for foe in [t, far]:
		foe["q"] = foe["q"] + 40
	api.version += 1
	_check(not api.ui_info(u["id"])["can_act"], "with no gun bearing, nothing is left")
	api.end_activation()
	_check(R.jt(u.get("activated")) and not is_same(api.R.B.get("activeUnit"), u), "the activation ends")
	# Without the person's hand-off (the old saved driver) the ship stays up while a gun bears and ends on its last shot.
	_board(JUGG)
	api.human_handoff = false
	for i in _guns(u):
		if not i in _bearing(R.stateView(u, {"q": 7, "r": 8, "f": 0}), t):
			u["weapons"][i]["off"] = 9
	_ram_it()
	_check(not R.jt(u.get("activated")), "a bearing gun keeps the rammer up")
	_fire_all()
	_check(R.jt(u.get("activated")), "its last shot ends it")


func _volley() -> void:
	for how in ["ram", "brace"]:
		_board(JUGG, {"admiral": "vex", "fac_player": "sunward", "fleet": ["ascendant", "harrow"]})
		_check(R.jt(u["fx"].get("juggBrace")) and R.commandFor("player")["id"] == "barrage", "Vex flies the volley")
		if how == "ram":
			_ram_it()
		else:
			u["q"] = 7
			_check(api.order(u["id"], "brace"), "the Brace order goes in")
		api.take_events()
		_check(R.useCommand("player"), "the volley is called")
		var shots: Array = api.take_events().filter(func(e): return e.get("t") == "fire" and e.get("unit") == u["id"])
		_check(shots.is_empty() == (how == "brace"), "%s: %d volley shots" % [how, shots.size()])
	# The other free shots a skill can hand a ship. _blocked asks the same of a braced one.
	_board(JUGG, {"admiral": "voice", "fac_player": "chorus", "fleet": ["b_brood", "b_brood"], "lineage": {"id": "voice", "picks": ["A:0:1"], "capstone": null}})
	_ram_it()
	var wi: int = _bearing(u, t)[0]
	for shot: Array in [["an extra shot", func(): R.treeExtraShot(u, wi, t, {})], ["a volley at one ship", func(): R.treeVolleyAt(u, t)],
			["a held volley", func(): R.treeFreeVolleyShip(u, "enemy")], ["a spit", func(): _check(R.treeSpit(u), "the throat spits")]]:
		api.take_events()
		shot[1].call()
		_check(api.take_events().any(func(e): return e.get("t") == "fire" and e.get("unit") == u["id"]), shot[0] + " does not go off")


func _order() -> void:
	# On a ship with Juggernaut that has not rammed, and on the same ship without it.
	for boons in [JUGG, []]:
		_board(boons)
		u["q"] = 7
		_all(_fire_ways(u, t), true, "before the Brace order")
		_check(api.order(u["id"], "brace") and R.jt(u.get("braced")), "the Brace order goes in")
		_check(_guns(u).all(func(i): return u["weapons"][i]["fired"]), "it spends the guns")
		_check(R.jt(u.get("activated")), "it ends the activation")
		_check(not api.fire(u["id"], _bearing(u, t)[0], t["id"]), "an order to fire is refused")
		_blocked("a Brace order")
	# A ram that never landed marks the ship and leaves it unbraced. A Brace order after it is still a Brace order.
	_board(JUGG)
	u.merge({"q": 7, "rammed": true, "mp": 0}, true)
	_check(api.order(u["id"], "brace"), "the Brace order goes in after a cut ram")
	_blocked("a Brace order after a cut ram")
	# Unbreakable braces a ship that never rammed.
	_board(JUGG + [{"id": "L_iron", "r": 3}])
	u["q"] = 7
	u["hp"] = 0.0
	R.killUnit(u, t)
	_check(not R.jt(u.get("dead")) and R.jt(u.get("braced")), "Unbreakable braces it")
	_blocked("Unbreakable")
	# A ram without Juggernaut leaves a ship unbraced and firing. Its Brace order then blocks fire.
	_board([])
	_ram_it()
	_check(not R.jt(u.get("braced")), "a plain ram does not brace")
	_all(_fire_ways(u, t), true, "a plain ram")
	_check(api.order(u["id"], "brace"), "a plain rammer can brace")
	_blocked("a Brace order after a plain ram")
	# So does an Unbreakable save on a ship that rammed without Juggernaut.
	_board([{"id": "L_iron", "r": 3}])
	_ram_it()
	u["hp"] = 0.0
	R.killUnit(u, t)
	_check(R.jt(u.get("rammed")) and R.jt(u.get("braced")), "Unbreakable braces the plain rammer")
	_blocked("Unbreakable after a plain ram")


# Loaded guns on a braced ship: only the Brace can be what stops them.
func _blocked(what: String) -> void:
	_all(_fire_ways(u, t), false, what)
	var wi: int = _bearing(u, t)[0]
	var hull: float = t["hp"]
	_check(not R.fireWeapon(u, wi, t) and not R.treeExtraShot(u, wi, t, {}) and not R.treeExtraShot(u, wi, t, {"forceArc": true, "forceRange": true}), what + ": a shot went off")
	R.treeVolleyAt(u, t)
	R.treeFreeVolleyShip(u, "enemy")
	_check(t["hp"] == hull and R.braceBlocksFire(u) and not R.ramBraced(u), what + ": a free volley went off")


func _bot() -> void:
	_board(JUGG)
	api.human_handoff = false
	u["ramBoost"] = 100.0   # a ram the bot always takes
	t["hp"] = 60.0
	t["maxHp"] = 4000.0
	api.take_events()
	var before: int = api.R.B["round"]
	api.ai_activate(u["id"])
	var kinds: Array = api.take_events().filter(func(e): return e.get("unit") == u["id"] and e.get("t") in ["ram", "fire", "move"]).map(func(e): return e["t"])
	_check(kinds.count("ram") == 1 and kinds.find("fire") > kinds.find("ram"), "the bot's orders were %s" % [kinds])
	_check(not "move" in kinds.slice(kinds.find("ram")), "the bot moved after its ram")
	_check(R.jt(u.get("activated")) and api.R.B["round"] == before, "its activation ended once")


# ---------------------------------------------------------------- random battles on both rules

# One line of random orders, given to two battles from the same start: one on the live rules, one on the rule as it stood before.
# The test keeps its own books of who rammed and who was ordered to brace. It never asks the new helpers what they think.
#   J1  the two battles stay byte for byte the same until a ship that braced on its own ram fires. A ram and then End ship, with no
#       shot between them, is exactly the old rule. Lines without Juggernaut never part
#   J2  that ship fires every shot it could fire unbraced. Any other braced ship fires nothing
#   J3  that ship holds its hex and facing, and takes no other order. A Command that carries the whole fleet, such as Anuket's
#       Hunt, still carries it, as it always carried a ship under a Brace order
#   J4  a person's rammer stays up after its ram, and every round still ends
func _fuzz() -> void:
	var kit: KIT = OldKit.new(NAME, SCRIPT) if old else KIT.new(NAME, SCRIPT)
	var before := OldKit.new(NAME, SCRIPT)
	_check(kit.load_rules() == "" and before.load_rules() == "", "both rules load")
	for seed_n in LINES:
		var play := func(ops: Array) -> String: return _line(kit, before, seed_n, ops)
		var ops := KIT.line(seed_n + 4837, ORDERS, STEPS)
		if old:   # one broken line is the answer. Nothing is shrunk
			var said := kit.run(play, ops)
			if said != "":
				_check(false, said)
				break
		else:
			_check(kit.hunt("line", seed_n, ops, play), "seed %d breaks %s" % [seed_n, kit.fails])
	if not old:
		var short := kit.floors({"rams that braced": 60, "rams that braced, Classic": 25, "a ram and End ship, as before": 15, "rammers that stayed up": 30,
			"shots by a braced rammer": 35, "orders a braced rammer refused": 100, "battles parted by its shot": 7, "Brace orders": 12,
			"checks of a ship braced by order": 120, "rams without Juggernaut": 20, "lines the same to the end": 12, "rounds": 60})
		_check(short == "", "the lines did too little: " + short)
		fuzzed = "%d battles of %d orders, %d braced rams, %d shots after one" % [LINES, STEPS, kit.seen.get("rams that braced", 0), kit.seen.get("shots by a braced rammer", 0)]
	kit.close()
	before.close()


func _line(kit: KIT, before: KIT, seed_n: int, ops: Array) -> String:
	var spec := kit.battle(seed_n)
	var jugg := seed_n % 5 > 0
	var boons := JUGG.duplicate() if jugg else []
	if seed_n % 7 in [1, 4]:
		boons.append({"id": "L_iron", "r": 3})   # Unbreakable, the other thing that braces a ship without an order
	spec.merge({"alt": seed_n % 2 == 1, "boons": boons, "enemies": spec["enemies"].slice(0, 3)}, true)
	for k: KIT in [kit, before]:
		k.deal(spec)
		k.api.human_handoff = seed_n % 4 == 3
		for foe: Dictionary in k.E:   # they hold their place and shoot. Flying them is most of the time and none of the test
			foe.merge({"speed": 0, "mp": 0}, true)
		k.api.take_events()
	var rams := {}   # ship id -> the round it rammed in
	var orders := {}   # ship id -> the round it was ordered to brace in
	var together := true
	if _whole(kit) != _whole(before):
		return "J1: the two battles start apart: " + _parting(kit, before)
	var given := 0
	for op: Array in ops:
		if kit.R.jt(kit.B.get("over")):
			break
		given += 1
		var free := _braced_rammers(kit, rams, orders)
		var go := _pick_order(kit, before if together else null, op, free, rams)
		if together and not free.is_empty() and _whole(kit) != _whole(before):   # nothing older may hide behind a shot that parts them
			return "J1: the battles had parted before %s: %s" % [go["kind"], _parting(kit, before)]
		var round_n: int = kit.B["round"]
		var ship = kit.api.unit(go["id"]) if go["id"] != "" else null
		var pose := [ship["q"], ship["r"], ship["facing"]] if ship != null else []
		var did: bool = _give(kit, go)
		var events: Array = told + kit.api.take_events()
		var error := kit._faults.take()
		if error != "":
			return "N0: %s made the engine report %s" % [go["kind"], error]
		kit.count("rounds", int(kit.B["round"]) - round_n)
		if go["kind"] == "ram" and did:
			rams[go["id"]] = round_n
		if go["kind"] == "brace" and did:
			orders[go["id"]] = round_n
			kit.count("Brace orders")
		var now := _braced_rammers(kit, rams, orders)
		var rammed: bool = go["kind"] == "ram" and did
		var up: bool = kit.B.get("activeUnit") != null and kit.B["activeUnit"]["id"] == go["id"]
		if rammed and ship["braced"]:
			kit.count("rams that braced" + (", Classic" if not spec["alt"] else ""))
			if not spec["alt"]:
				kit.count("rams that braced")
		if rammed and not jugg:
			kit.count("rams without Juggernaut")
			if ship["braced"] and not seed_n % 7 in [1, 4]:
				return "J1: a ram braced a ship without Juggernaut"
		# J4: a person's ship is still up. A bot's is up while a gun bears.
		if rammed and spec["alt"] and go["id"] in now and not kit.R.jt(kit.B.get("over")) and int(kit.B["round"]) == round_n:
			if kit.api.human_handoff and not up:
				return "J4: the ram ended the activation of %s" % go["id"]
			kit.count("rammers that stayed up", int(up))
		# J3: whatever it was asked to do, it is where it was.
		if go["id"] in free and go["kind"] in ["move", "rotate", "ram", "brace", "ability"]:
			if did:
				return "J3: a braced rammer took the order to %s" % go["kind"]
			kit.count("orders a braced rammer refused")
		if go["id"] in free and not go["kind"] in ["step", "command"] and pose != [ship["q"], ship["r"], ship["facing"]]:
			return "J3: a braced rammer went from %s to %s on %s" % [pose, [ship["q"], ship["r"], ship["facing"]], go["kind"]]
		var shots: Array = events.filter(func(e): return e.get("t") == "fire" and (e.get("unit") in free or e.get("unit") in now))
		kit.count("shots by a braced rammer", shots.size())
		# J1: the same order on the old rule.
		if together:
			var same: bool = _give(before, go) == did
			before.api.take_events()
			if rammed and up and go["id"] in now and go["ends"]:
				kit.api.end_activation()
				kit.api.take_events()
				kit.count("a ram and End ship, as before")
			elif rammed and up and go["id"] in now and spec["alt"]:
				together = false   # from here on its guns are still to come, and the old rule has ended it
			elif not shots.is_empty():
				together = false
				kit.count("battles parted by its shot")
			var look: bool = rammed or given % 6 == 0 or kit.R.rng.rng_u32() != before.R.rng.rng_u32()
			if together and (not same or (look and _whole(kit) != _whole(before))):
				return "J1: %s with %s parted the battles: %s" % [go["kind"], "no braced rammer" if now.is_empty() else "a braced rammer that never fired", _parting(kit, before)]
		var said := _braced_law(kit, _braced_rammers(kit, rams, orders))
		if said != "":
			return said
	if together:
		if _whole(kit) != _whole(before):
			return "J1: the battles end apart: " + _parting(kit, before)
		kit.count("lines the same to the end")
	# J4: the round still ends when every ship is ended and stepped.
	var from: int = kit.B["round"]
	for n in 2 * kit.B["units"].size() + 6:
		if kit.api.phase == "over" or kit.B["round"] > from:
			break
		if kit.api.phase == "enemy":
			kit.api.step()
		elif spec["alt"]:
			var next: Array = kit.api._pendingP()
			kit.api.end_activation(null if next.is_empty() else next[0]["id"])
		else:
			kit.api.end_turn()
	kit.api.take_events()
	return "" if kit.api.phase == "over" or kit.B["round"] > from else "J4: round %d never ends" % from


# The ships that rammed with Juggernaut this round, stand braced now and were not ordered to brace, by this test's own books.
func _braced_rammers(kit: KIT, rams: Dictionary, orders: Dictionary) -> Array:
	return rams.keys().filter(func(id) -> bool:
		var ship = kit.api.unit(id)
		return ship != null and not kit.R.jt(ship.get("dead")) and rams[id] == kit.B["round"] and orders.get(id, 0) != kit.B["round"] and kit.R.jt(ship.get("braced")) and kit.R.jt(ship["fx"].get("juggBrace")))


# J2 and J3, asked of every braced ship on the board.
func _braced_law(kit: KIT, free: Array) -> String:
	var rules = kit.R
	for ship: Dictionary in kit.living():
		if not rules.jt(ship.get("braced")):
			continue
		var is_free: bool = ship["id"] in free
		var twin := ship.duplicate()
		twin["braced"] = false
		if is_free != (not rules.readyList(ship).is_empty()) and not rules.readyList(twin).is_empty():
			return "J2: %s has %d guns ready and is %s" % [ship["id"], rules.readyList(ship).size(), "a braced rammer" if is_free else "braced"]
		for w: Dictionary in ship["weapons"]:
			for foe in kit.foes_of(ship, true):
				if rules.canFire(ship, w, foe) != (is_free and rules.canFire(twin, w, foe)):
					return "J2: %s, %s, says %s to a shot of its %s" % [ship["id"], "a braced rammer" if is_free else "braced", rules.canFire(ship, w, foe), w["k"]]
		if not is_free:
			kit.count("checks of a ship braced by order")
			continue
		var states: Array = rules.computeReach(ship, true, true).states
		if states.any(func(s): return s.q != ship["q"] or s.r != ship["r"] or s.f != ship["facing"]) or rules.canRotate(ship) or rules.ramInfo(ship) != null or rules.canOrder(ship, "brace") or rules.canAbility(ship):
			return "J3: %s is offered more than its guns" % ship["id"]
	return ""


# Turns the raw numbers of an op into one order. Only a charge changes the board first, and it changes both boards.
func _pick_order(kit: KIT, before: KIT, op: Array, free: Array, rams: Dictionary) -> Dictionary:
	var kind: String = op[0]
	var a: int = op[1]
	var b: int = op[2]
	if kit.api.phase == "enemy":
		return {"kind": "step", "id": ""}
	var ready: Array = kit.living("player") if not kit.R.jt(kit.B.get("alt")) else ([kit.B["activeUnit"]] if kit.B.get("activeUnit") != null else kit.api._pendingP())
	var id: String = str(KIT.pick(free, a)) if not free.is_empty() and a % 3 > 0 else str(KIT.pick(ready, a)["id"]) if not ready.is_empty() else ""
	if id == "" or kind == "end":
		return {"kind": "end", "id": ""}
	var ship: Dictionary = kit.api.unit(id)
	var go := {"kind": kind, "id": id, "ends": b % 3 > 0}
	match kind:
		"ram":
			if not ship["braced"] and not rams.get(id, 0) == kit.B["round"]:
				_charge(kit, before, ship, b)
		"move":
			var goals: Array = kit.R.computeReach(ship, true, true).states
			go["to"] = {"q": ship["q"] - 1, "r": ship["r"], "f": ship["facing"], "cost": 9} if id in free or goals.is_empty() else _pose(KIT.pick(goals, b))
		"rotate":
			go["dir"] = 1 if b % 2 == 0 else -1
		"fire":
			var shots := []
			for i in ship["weapons"].size():
				for foe in kit.foes_of(ship, true):
					if kit.R.canFire(ship, ship["weapons"][i], foe):
						shots.append([i, foe["id"]])
			go["shot"] = [b % ship["weapons"].size(), kit.foes_of(ship)[0]["id"]] if shots.is_empty() else KIT.pick(shots, b)
		"ability":
			go["arg"] = null
			if ship["ab"] == "nova":
				go["arg"] = {"hex": KIT.pick(kit.R._nova_hits(ship, kit.foes_of(ship)), b)}
			elif ship["ab"] == "blink":
				go["arg"] = {"hex": KIT.pick(kit.R.blinkHexes(ship), b)}
		"command":   # one battle meets many Commands
			for k: KIT in [kit, before]:
				if k != null:
					k.B["cmdUsed"] = false
	return go


func _pose(s) -> Dictionary:
	return {"q": s.q, "r": s.r, "f": s.f, "cost": s.cost}


# Puts the ship three hexes short of an enemy, bow on, with its engine up. Without it a random line hardly ever rams.
func _charge(kit: KIT, before: KIT, ship: Dictionary, b: int) -> void:
	for foe: Dictionary in kit.living("enemy"):
		for f in 6:
			var facing := (b + f) % 6
			var way: Array = kit.R.DIRS[facing]
			for k: KIT in [kit, before]:
				if k == null:
					continue
				var s: Dictionary = k.api.unit(ship["id"])
				k.settle(s, foe["q"] - 3 * way[0], foe["r"] - 3 * way[1], facing)
				s.merge({"mp": maxf(4.0, s["mp"]), "postFire": false}, true)
				s["st"]["engine"] = 0
				if b % 4 > 0:   # most of the time both live through it
					var t2: Dictionary = k.api.unit(foe["id"])
					t2["hp"] = t2["maxHp"]
					s["hp"] = s["maxHp"]
			if kit.R.ramInfo(ship) != null:
				return


func _give(kit: KIT, go: Dictionary) -> bool:
	var id: String = go["id"]
	told = []
	match go["kind"]:
		"step":
			told = kit.api.step()
			return true
		"end":
			if kit.R.jt(kit.B.get("alt")):
				var next: Array = kit.api._pendingP()
				kit.api.end_activation(null if next.is_empty() else next[0]["id"])
			else:
				kit.api.end_turn()
			return true
		"move": return kit.api.move(id, go["to"])
		"rotate": return kit.api.rotate(id, go["dir"])
		"fire": return kit.api.fire(id, go["shot"][0], go["shot"][1])
		"ram": return kit.api.ram(id)
		"brace": return kit.api.order(id, "brace")
		"ability": return kit.api.ability(id, go["arg"])
		"command": return kit.api.command()
	return false


func _whole(kit: KIT) -> String:   # everything the battle holds, with its dice
	var memo := {}
	var rows := PackedStringArray([str(kit.api.phase), str(kit.R.rng.rng_u32()), API.JSM.canon(kit.B, "b", {}, false, memo)])
	for ship in kit.B["units"]:
		rows.append(API.JSM.canon(ship, "u", {}, false, memo))
	return "\n".join(rows)


func _parting(kit: KIT, before: KIT) -> String:
	var x := _whole(kit)
	var y := _whole(before)
	for i in mini(x.length(), y.length()):
		if x[i] != y[i]:
			return "now ...%s, before ...%s" % [x.substr(maxi(0, i - 60), 100), y.substr(maxi(0, i - 60), 100)]
	return "one is longer" if x != y else "nowhere"


# Plays the one line a failure printed: -- --case=line --seed=3 --ops=ram.1.2_fire.3.4
func _again(one: Dictionary) -> void:
	var kit := KIT.new(NAME, SCRIPT)
	var before := OldKit.new(NAME, SCRIPT)
	var said := kit.load_rules() + before.load_rules()
	if said == "":
		said = kit.run(func(ops: Array) -> String: return _line(kit, before, int(one.get("seed", 0)), ops), KIT.unpack(one.get("ops", "")))
	print("clean: this line breaks no law" if said == "" else "BROKEN " + said)
	kit.close()
	before.close()
	quit(0 if said == "" else 1)


# ---------------------------------------------------------------- the battle screen

func _screen(boons: Array) -> Bare:
	_board(boons)
	var b := Bare.new()
	b.api = api
	b.TBL = b._api_tables()
	b.PACE = b.TBL["PACE"]
	b.danger_on = false
	b.threat_on = false
	b.tips_off = true
	b.opening = true
	b.hud = Hud.new()
	b.sfx = Sfx.new()
	b.board = Battle.Board.new()
	b.cam = Battle.CamRig.new()
	for part: Node in [b.hud, b.board, b.cam]:
		b.add_child(part)
	root.add_child(b)
	b.plog = PlayLog.new()
	b._sync(api.view())
	b._hand_over()
	_check(await _settle(b) and b._can_act(), "the screen reaches your turn")
	if b.sel != u["id"]:
		b.select(u["id"])
		await _settle(b)
	_check(b.sel == u["id"], "the rammer is up")
	return b


func _settle(b: Bare, ms := 20000) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		if not (b.busy or b.thinking or b._threat_busy) and b.batches.is_empty() and b._threat_inputs.is_empty():
			return true
		await process_frame
	return false


func _close(b: Bare) -> void:
	b.sfx.free()
	b.free()


func _click(b: Bare, ship: Dictionary) -> void:
	b.hover = Vector2i(int(ship["q"]), int(ship["r"]))
	b._on_click()


# X twice, as a player rams.
func _press_ram(b: Bare) -> void:
	b._ram_press()
	_check(b.mode == "ram", "the first press arms the ram")
	b._ram_press()
	_check(await _settle(b), "the ram plays out")


func _live() -> void:
	var b := await _screen(JUGG)
	var id := str(u["id"])
	var tid := str(t["id"])
	await _press_ram(b)
	_check(R.jt(u.get("rammed")) and b.VU[id]["braced"], "the screen shows the rammer braced")
	_check(b._active_id() == id and b.sel == id and not b.ending and not b._nothing_left(id), "the ship stays up after its ram")
	# The turn card: the Fire step is now, the guns are counted and it does not say the ship is done.
	var card: Dictionary = b._card_info()
	_check(card.get("name") == u["name"] and card["steps"][1]["st"] == "now" and "guns ready" in str(card["steps"][1]["detail"]), "the Fire step reads %s" % [card.get("steps", [{}, {}])[1]])
	_check("red hex" in str(card.get("say", "")) and not str(card.get("say", "")).begins_with("Braced"), "the card says %s" % card.get("say"))
	_check(card["steps"][0]["st"] == "done" and not card["buttons"].any(func(btn): return btn["act"] in ["brace", "ability"]), "the card offers no more than guns and the end")
	# The weapon rows: every gun ready, none marked braced or fired, and one arms.
	b._refresh_ui()
	var panel: Dictionary = b.hud._last["set_panel"][0]
	_check(panel["id"] == id and panel["weapons"].all(func(row): return row["ready"] and not str(row["right"]) in ["fired", "braced"]), "the gun rows read %s" % [panel["weapons"].map(func(row): return row["right"])])
	_check("Braced" in str(panel["flags"]), "the panel still says it is braced")
	_check(not panel["orders"].any(func(o): return o["act"] in ["brace", "ram"] and o["on"]), "Brace and Ram are off")
	_check(b._move_step() == false and b._ram_refusal(b.VU[id]) == "A braced ship can't ram." and b.reach_map.keys().all(func(k): return k == b.board.key(7, 8)), "no move or ram is offered (%s)" % [b.reach_map.keys()])
	var guns := _bearing(u, t)
	b._arm(guns[0])
	_check(b.armed == guns[0] and b._card_info()["armed"].get("i") == guns[0], "a gun arms")
	b._arm(guns[0])
	# The refusals and reasons: a gun that is only out of reach says so, not Braced.
	var spot := [far["q"], far["r"]]
	far.merge({"q": 7 + 14, "r": 8}, true)
	api.version += 1
	b._sync(api.view())
	_check(not "raced" in b._cant_fire_reason(far["id"]) and not "raced" in b._forecast_blocker(far["id"], []) and not "raced" in b._attack_tip(far["id"]), "an enemy out of reach is refused for range")
	b.hover = Vector2i(int(far["q"]), int(far["r"]))
	var rows: Array = b._target_info().get("weapon_odds", [])
	_check(rows.size() == u["weapons"].size() and rows.all(func(row): return str(row["reason"]) != "Braced"), "the target card gives %s" % [rows.map(func(row): return row["reason"])])
	far.merge({"q": spot[0], "r": spot[1]}, true)
	api.version += 1
	b._sync(api.view())
	# The shot: aim, the shown odds, fire.
	_click(b, t)
	_check(b.target == tid and b._shown_set(tid) == guns, "the click aims %s of %s" % [b._shown_set(tid), guns])
	_check(b._volley_preview(id, guns, tid) == R.previewVolley(u, guns, t), "the screen shows the rules' forecast")
	var info: Dictionary = b._target_info()
	_check(info["weapon_odds"].filter(func(row): return row["ready_fire"] and row["hit"] > 0).size() == guns.size(), "every aimed gun shows odds")
	_check(b._card_info()["consequence"] != "" and b._attack_tip(tid).begins_with("[b]About "), "the card prices the shot")
	var pose := {"q": 7, "r": 8, "f": 0, "cost": 0, "path": []}
	_check(b._fire_preview_at(id, guns[0], tid, pose).has("hit"), "the planned-shot forecast answers too")
	b.plan = pose
	var odds: Array = b._panel_info()["weapons"].filter(func(row): return int(row["i"]) in guns).map(func(row): return row["right"])
	_check(odds.size() == guns.size() and odds.all(func(right): return str(right).ends_with("%")), "the gun rows show their odds from a planned hex (%s)" % [odds])
	b.plan = null
	b._toggle_aim_weapon(guns[-1])
	var kept: Array = b._shown_set(tid)
	_check(kept.size() == guns.size() - 1, "one gun is held back")
	var hull: float = t["hp"]
	b._confirm()
	_check(await _settle(b), "the volley plays out")
	_check(t["hp"] < hull and kept.all(func(i): return u["weapons"][i]["fired"]) and not u["weapons"][guns[-1]]["fired"], "the aimed guns fired")
	_check(b._active_id() == id and b.sel == id and b.VU[id]["braced"], "the ship is still up, braced, with one gun left")
	_check("still ready" in str(b._card_info().get("say", "")), "the card says %s" % b._card_info().get("say"))
	# End ship, with a gun still loaded.
	b._end_ship("button")
	_check(R.jt(u.get("activated")) and not is_same(R.B.get("activeUnit"), u), "End ship ends it")
	await _settle(b)
	_check(b._active_id() != id and not b._usable(b.VU[id]), "the ended ship is not up again")
	_close(b)


func _live_end() -> void:
	# No gun bears after the ram: the screen hands over by itself.
	var b := await _screen(JUGG)
	for w in u["weapons"]:
		w["cdLeft"] = 2
	await _press_ram(b)
	_check(b.ending and b._nothing_left(u["id"]), "nothing left starts the hand-over")
	var until := Time.get_ticks_msec() + 5000
	while not R.jt(u.get("activated")) and Time.get_ticks_msec() < until:
		await process_frame
	_check(R.jt(u.get("activated")), "the hand-over ends the ship")
	await _settle(b)
	_close(b)
	# A Brace order on a ship with Juggernaut that has not rammed ends it at once, and its guns stay shut.
	b = await _screen(JUGG)
	u["q"] = 7
	api.version += 1
	b._sync(api.view())
	b._order("brace")
	_check(R.jt(u.get("activated")) and R.jt(u.get("braced")), "the Brace order ends the ship")
	await _settle(b)
	b._sync(api.view())
	b.sel = str(u["id"])
	b.armed = -1
	var tid := str(t["id"])
	_check(b._cant_fire_reason(tid) == "This ship is braced and can't fire." and b._forecast_blocker(tid, []) == "Braced. This ship cannot fire.", "the refusal names the Brace")
	_check(b._fire_preview_at(u["id"], 0, tid, {"q": 7, "r": 8, "f": 0, "cost": 0, "path": []}) == {"reject": "braced"}, "the planned shot is refused for the Brace")
	_close(b)


# ---------------------------------------------------------------- the planted fault

# Every row the old rule broke must fail on it. A row that passes on both rules tests nothing.
func _fault() -> void:
	var real := faults.duplicate()
	var missed: Array[String] = []
	old = true
	for row: Array in [["RAM", _ram], ["FIRE", _fire], ["VOLLEY", _volley], ["BOT", _bot], ["FUZZ", _fuzz], ["LIVE", _live_old]]:
		faults.clear()
		await row[1].call()
		if faults.is_empty():
			missed.append(row[0])
	# The rows about a Brace order hold on both rules.
	faults.clear()
	_order()
	var order_faults := faults.duplicate()
	old = false
	faults.assign(real)
	_check(missed.is_empty(), "the old rule passes %s" % [missed])
	_check(order_faults.is_empty(), "a Brace order plays the same on the old rule %s" % [order_faults.slice(0, 2)])


# The live row on the old rule stops at its first question: the ram already ended the ship there.
func _live_old() -> void:
	var b := await _screen(JUGG)
	await _press_ram(b)
	_check(b._active_id() == u["id"] and not R.jt(u.get("activated")), "the ship stays up after its ram")
	_close(b)
