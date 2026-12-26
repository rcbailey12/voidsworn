# Issue 4755, two campaign faults found by the F4 fuzz (issue 4745).
#  1. A fleet down to its last ship gets a relief ship on its way into a fight, once a sector. Her name and captain used to use up
#     the stop's dice, so after a retreat the same fight came back with another objective, board or enemy line.
#  2. A protocol reroll pressed with no offer open still took its price.
# Every fight here is entered by a last ship, left, entered again, and entered once more after a restart. The stand-in battle shows
# what the campaign asked for, and the real rules show the board and the enemy fleet it became. The real rules also keep off the
# last three layouts they built, a fled one too, with or without a relief ship. That list is put back here, so only she is tested.
#   godot --headless --path godot --script res://campaign/test/battle_seed_relief_ship_test.gd
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access", "unsafe_cast", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/campaign_fuzz_kit.gd")
const API := preload("res://rules/battle_api.gd")
const NAME := "battle_seed_relief_ship_test"
const SEEDS := 6   # one seed can roll the same fight twice by luck
const REAL_SEEDS := 2
const PLACES := ["patrol", "elite", "follow-up"]   # a follow-up rolls its objective on every entry, the others keep it with the stop

var kit: KIT
var tables := API.TableCache.new()
var checks := 0
var fails := 0
var seen := {}


func _init() -> void:
	GUARD.arm(self, NAME, 120.0)
	kit = KIT.new(NAME, "res://campaign/test/%s.gd" % NAME)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if ok: return
	fails += 1
	print("FAIL  " + what)


func _run() -> void:
	for fac in KIT.FACTIONS:
		var before := fails
		for place in PLACES:
			for n in SEEDS: _same_fight(fac, place, 4755 + n, false)
			for n in REAL_SEEDS: _same_fight(fac, place, 4755 + n, true)
		_reroll(fac)
		print("%s  %s" % ["ok  " if fails == before else "FAIL", fac])
	# Nothing above counts unless it happened.
	var floors := {"relief ship": PLACES.size() * (SEEDS + REAL_SEEDS), "entered again": 2 * PLACES.size() * (SEEDS + REAL_SEEDS), "refused reroll": 6, "paid reroll": 1}
	for fac in KIT.FACTIONS:
		for what in floors: check(int(seen.get([fac, what], 0)) == floors[what], "%s: %s, %d of %d" % [fac, what, int(seen.get([fac, what], 0)), floors[what]])
	var errors := kit.sink.take()
	check(errors.is_empty(), "no engine or script errors: %s" % [errors.slice(0, 5)])
	OS.remove_logger(kit.sink)
	print("%s: %s (%d checks, %d failed)" % [NAME, "PASS" if fails == 0 else "FAIL", checks, fails])
	quit(0 if fails == 0 else 1)


func _count(fac: String, what: String) -> void: seen[[fac, what]] = int(seen.get([fac, what], 0)) + 1


# ---------------------------------------------------------------- 1. the relief ship

func _setup(run: Dictionary, cfg: Dictionary) -> Dictionary:
	var api := API.new()
	api.load_rules(API.TABLES_PATH, tables)
	api.set_ai_level("veteran")
	api.new_battle(run, cfg)
	return api.R.B


func _real(c, real: bool) -> void:
	if not real: return
	c.battle_mode = "external"
	c.battle_setup = _setup


# One ship left, and the next column holds only this kind of stop.
func _last_ship(fac: String, place: String, seed_n: int) -> Variant:
	var c = KIT.fresh()
	KIT.start(c, fac, seed_n)
	c.RUN["fleet"] = c.RUN["fleet"].slice(0, 1)
	c.RUN["flagUid"] = c.RUN["fleet"][0]["uid"]
	var first: Dictionary = c.RUN["map"]["cols"][0][0]
	first["done"] = true
	c.RUN["pos"] = first["id"]
	for stop in c.RUN["map"]["cols"][1]: stop["type"] = "elite" if place == "elite" else "battle"
	if place == "follow-up":
		var cards: Array = c.EVENTS.filter(func(e): return e.get("queuedOnly") and _fight_choice(e) >= 0)
		c._queue_event({"evId": cards[seed_n % cards.size()]["id"], "afterStops": 1})
	c.mapScreen()
	return c


func _fight_choice(event: Dictionary) -> int:
	for i in event["o"].size():
		if event["o"][i].get("r") is Dictionary and event["o"][i]["r"].has("fight"): return i
	return -1


# The player's own way in: the stop on the map, and the fight on the card when there is one.
func _enter(c, stop: String) -> void:
	c.toasts.clear()
	c.act("enterNode", stop)
	if c.modal_d != null and c.modal_d["kind"] == "event": c.act("eventChoice", str(_fight_choice(c.cur_event)))


# Everything the player meets in this fight, except the player's own ships.
func _fight(c, stop: String) -> Dictionary:
	if c.B == null: return {}
	var cfg: Dictionary = c.B["cfg"]
	var enemies: Array = c.B["units"].filter(func(u): return u["side"] == "enemy")
	return {"kind": cfg["kind"], "faction": cfg["fac"], "seed": c.B["seed"], "objective": c.B["obj"], "shape": c.B["shape"], "map": c.B["map"], "modifier": cfg.get("mod"),
		"archetype": cfg.get("arch"), "salvage": c.clone(c.findNode(stop).get("relicOffer")), "enemy line": c.B["deployMode"], "terrain": c.B.get("terrain"),
		"enemy fleet": enemies.map(func(u): return [u["tpl"], u["name"], u["hp"], u["maxHp"], u.get("q"), u.get("r"), u.get("facing")])}


func _same_fight(fac: String, place: String, seed_n: int, real: bool) -> void:
	var what := "%s, %s, seed %d%s" % [fac, place, seed_n, ", real battle" if real else ""]
	var c = _last_ship(fac, place, seed_n)
	_real(c, real)
	var stop: String = c.availableNodes()[0]
	var layouts: Array = c.clone(c.RUN.get("mapHistory", []))
	_enter(c, stop)
	var before: Dictionary = c.clone(_fight(c, stop))
	check(c.page["kind"] == "battle" and c.B != null and not before["enemy fleet"].is_empty(), what + ": the fight starts")
	if c.B == null: return
	check(not real or (not before["terrain"].is_empty() and before["enemy fleet"].all(func(u): return u[4] != null and u[5] != null)), what + ": the real rules placed the board and the enemy")
	if c.RUN["fleet"].size() == 2 and c.toasts.size() > 0: _count(fac, "relief ship")
	var relief: Array = c.RUN["fleet"].map(func(s): return s["uid"])
	for again in ["after a retreat", "after a retreat and a restart"]:
		if real: c.finish_battle("retreat", c.B)
		else:
			c.act("c3retreat")
			c.act("c3retreatYes")
		check(c.page["kind"] == "map" and c.B == null and c.RUN["fleet"].size() == 2, "%s: the fleet is back on the map with its relief ship" % what)
		if again.ends_with("restart"):
			c = KIT.relaunch(c)
			c.rng.rnd_seed(77)   # a new launch has dice of its own
			_real(c, real)
		if real: c.RUN["mapHistory"] = c.clone(layouts)
		_enter(c, stop)
		check(c.B != null and c.RUN["fleet"].map(func(s): return s["uid"]) == relief, "%s: no second relief ship %s" % [what, again])
		if c.B == null: return
		_count(fac, "entered again")
		var now := _fight(c, stop)
		check(KIT.canon(now) == KIT.canon(before), "%s: another fight %s, %s" % [what, again, KIT.parting(before, now, "fight")])


# ---------------------------------------------------------------- 2. the reroll

func _state(c) -> String:
	return KIT.canon([c.RUN, c.META, c.SAVED_RUN, c.W, c.rng.rng_s, c.page["kind"], c.modal_d["kind"] if c.modal_d != null else ""])


# Everything the reroll asks for is there except an open offer: an unspent reroll, the credits, and cards left to draw.
func _refused(c, fac: String, where: String) -> void:
	var purse := KIT.purse(c.RUN)
	var was := _state(c)
	c.act("boonReroll", c.RUN["patrons"][0] + ":0")
	check(KIT.purse(c.RUN) == purse, "%s: a reroll %s took %s" % [fac, where, purse - KIT.purse(c.RUN)])
	check(_state(c) == was, "%s: a reroll %s changed the run" % [fac, where])
	_count(fac, "refused reroll")


# An elite fight that pays a protocol, then salvage, won up to its victory card. With press, the reroll is tried on the way there.
func _won(fac: String, press: bool) -> Variant:
	var c = KIT.fresh()
	KIT.start(c, fac, 4755)
	c.RUN[KIT.purse_key(c.RUN)] = 500.0
	c.mapScreen()
	if press: _refused(c, fac, "on the map")
	var stop: Dictionary = c.findNode(c.availableNodes()[0])
	stop["type"] = "elite"
	c.act("enterNode", stop["id"])
	if press: _refused(c, fac, "in a fight")
	stop["rw"] = {"k": "boon", "p": c.RUN["patrons"][0]}
	c.act("battle", "win")
	check(c.RUN["reward"] != null and c.modal_d["kind"] == "victory", fac + ": the victory card is open")
	return c


func _open_offer(c, fac: String) -> void:
	for i in 10:   # wrecks come before the protocol
		if c.modal_d["kind"] != "victory": break
		if c.W["wrecks"].is_empty(): c.act("rewardNext")
		else: c.act("takeSalvage", "0:cred")
	check(c.modal_d["kind"] == "boon" and c.RUN["reward"]["boonOffer"].size() == 3, fac + ": the protocol offer opens")


func _reroll(fac: String) -> void:
	var c = _won(fac, true)
	_refused(c, fac, "on the victory card")
	var held := _state(c)
	check(c.boonReroll(c.RUN["patrons"][0], 0) == null and _state(c) == held, fac + ": with no offer there is nothing to reroll")
	_open_offer(c, fac)
	# The offer is still owed, but its card is not on the screen.
	var card: Dictionary = c.modal_d
	c.modal_d = null
	_refused(c, fac, "with the card closed")
	c.modal_d = card
	c.act("takeBoon", "0")
	check(c.modal_d["kind"] == "relic" and not c.RUN["reward"].has("rerolled"), fac + ": the protocol is taken, and the salvage comes next")
	_refused(c, fac, "after the protocol is taken")
	# With the card open it works, for its price, once.
	c = _won(fac, false)
	_open_offer(c, fac)
	var purse := KIT.purse(c.RUN)
	var price: float = c.boonRerollCost()
	var old := KIT.canon(c.RUN["reward"]["boonOffer"])
	c.act("boonReroll", c.RUN["patrons"][0] + ":0")
	check(price > 0.0 and KIT.purse(c.RUN) == purse - price and KIT.canon(c.RUN["reward"]["boonOffer"]) != old and c.modal_d["kind"] == "boon",
		fac + ": an open offer is rerolled for its price")
	_count(fac, "paid reroll")
	_refused(c, fac, "a second time")
