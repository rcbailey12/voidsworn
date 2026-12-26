extends SceneTree
# Issue 4690 (Burn 6, sprint E2, F1): the yard and its money. Six factions by four set-ups by forty steps: buy, sell, repair, refit and
# reload at random, then judge every step by the tables and by the save's own keys, never by the plan the yard screen makes.
#   S1   no script or engine error
#   E1   a free action never changes what a ship is short of (its maximum less its hull, plus its debt). A repair lowers it by exactly
#        the hull it gives
#   E2   a repair costs ceil(points / 2 x the yard's price), and a part repair stops because one more point costs more than the purse
#   E3   every price is the tables' price, the purse never goes under zero, and only the faction's own purse is touched
#   E4   refits are neither lost nor made: ships and hold together change only by the one that was bought
#   E5   a refit that was fitted changes its ship
#   E6   a ship bought or regrown fits the command points
#   E7   the purse plus what the fleet would sell for never rises
#   E8   a press the yard refuses changes nothing, and a shelf from a damaged save refuses the refit nobody knows and sells the rest
#   E9   the shelf holds different refits, as many as the yard has room for, and each does something for some ship of the fleet
#   E10  the shelf stays as it was dealt, whatever is bought and after a reload, and a reload changes nothing else
#   E11  repairing the ships one by one costs at least Repair All and ends at the same hull, and a ship over its maximum does not make
#        Repair All cheaper for the others (on a copy)
#   E12  strip, repair, refit, repair costs at least one full repair and ends at the same hull (on a copy)
#   PAR  the Chorus cradle repairs at the price of a standard yard, out of its own purse
# Three steps in four take a random button, the rest are refused presses and reloads. Every eighth step a battle goes by: hulls are
# hurt again, the purse is filled and a regrown ship has fought.
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/campaign_fuzz_kit.gd")
const NAME := "fuzz_shipyard_economy"
const CASES := 24
const STEPS := 40
const WEAR := 8
const PARITY := 12
const SHARED_HULL := ["hullbreakers", "chorus", "glasswrights"]   # one carrier for two unlocks, so both give a fourth refit
const LEAVES := ["leaveYard", "backMap", "enterNode", "saveQuit", "promote"]
const ACTIONS := ["repair", "repairAll", "upgradeMk", "buyHull", "buyMod", "buyFitMod", "equip", "unequip", "setFlagship", "sellConfirm", "lateBuy", "restoreCore",
	"fitBoughtRefit", "keepBoughtRefit"]
const REFUSED := ["buyMod sold", "buyMod 99", "buyHull unknown", "buyHull not sold here", "equip 99", "equip nobody", "buyFitMod nobody", "repair full",
	"upgradeMk 3", "sellShip last", "sellConfirm nobody", "restoreCore -1", "restoreCore 99", "lateBuy again", "unequip 9"]

var kit: KIT
var print_hash := 0
var _tried := {}   # this case only, or a replay of one case would take other turns
var _replaying := false

func _init() -> void:
	GUARD.arm(self, NAME + "_test", maxf(120.0, KIT.options(CASES)["cases"] * 3.0))
	kit = KIT.new(NAME, "res://campaign/test/%s_test.gd" % NAME)
	_run.call_deferred()

func _run() -> void:
	var opts := KIT.options(CASES)
	var at := Time.get_ticks_msec()
	if opts["case"] >= 0:
		_replaying = true
		if opts["case"] < 1000: _case(opts["case"], opts["step"])
		else: _parity(opts["case"] - 1000)
		quit(kit.finish({}, print_hash))
		return
	for i in opts["cases"]: _case(i, STEPS)
	for i in PARITY: _parity(i)
	var ms := Time.get_ticks_msec() - at
	print("%s: %d cases of %d steps, %d ms, %.2f ms a step. %s" % [NAME, opts["cases"], STEPS, ms, float(ms) / maxf(1.0, opts["cases"] * STEPS), kit.seen])
	quit(kit.finish(_floors() if opts["cases"] >= CASES else {}, print_hash))

func _floors() -> Dictionary:
	var out := {"part repair": 20, "steps in debt": 20, "reload": 48, "one by one": 24, "over its maximum": 24, "damaged shelf": CASES, "strip loop": 24, "parity": PARITY, "buyHull captured": 1, "warning press": 1}
	for what in ACTIONS: out[what] = 5
	for what in REFUSED: out["refused " + what] = 1
	for fac in SHARED_HULL: out["fourth refit " + fac] = 1
	return out

# ---------------- the four set-ups ----------------
func _open(case_n: int) -> Variant:
	var fac: String = KIT.FACTIONS[case_n % KIT.FACTIONS.size()]
	var k := case_n / KIT.FACTIONS.size() % 4
	var c = KIT.fresh()
	var unlocks: Array = [[], ["u_carrier", "u_battleship"], c.LEGACY.keys() + ["wrights"], c.LEGACY.keys().filter(func(_id): return kit.rand(2) == 0)][k]
	KIT.start(c, fac, 4690 + case_n, [1, 2, 3, 3][k], unlocks)
	var run: Dictionary = c.RUN
	c.META["stats"]["runs"] = 5.0   # captured hulls open on the Crusade's third run
	run["inventory"] = ["prow", "spill", "prow", "spill"]
	run["cpCap"] += [0.0, 6.0, 4.0, 2.0][k]
	run["map"]["cond"] = "scarce" if k == 0 else kit.pick(c.SECTOR_CONDS.keys())
	if k == 0 and fac == "eclipse": run["fleet"] = run["fleet"].slice(0, 1)   # a last ship nobody may sell
	if k == 1: run["heat"] = ["h_coffers"]
	if k == 2: run["aspect"] = "bulwark"
	if k == 3: run["relics"].append(["lattice", "ram"][case_n / KIT.FACTIONS.size() / 4 % 2 if case_n >= CASES else case_n % 2])
	if fac == "eclipse": run["cores"] = [c.equivHull("warden", fac), c.equivHull("harrow", fac)]
	c.ensureFlagship()
	_battle_goes_by(c, k)
	var yard := KIT.stand_on(c, "shipyard")
	if k == 3:   # the last yard of the sector warns before it sells a command point nobody can use
		for col in run["map"]["cols"]:
			for n in col: if n["type"] == "shipyard" and not is_same(n, yard): n["type"] = "drydock"
	c.shipyardScreen(yard)
	return KIT.relaunch(c)   # a loaded run has every default written out, so later reloads can be compared key by key

func _battle_goes_by(c, k: int) -> void:
	# Half the ships come back nearly lost: only a low hull goes into debt when a refit or the flag leaves it.
	for s in c.RUN["fleet"]: s["hp"] = 1.0 + kit.rand(int(float(c.derive(s)["maxHp"]) * (0.2 if kit.rand(2) == 0 else 1.0)))
	c.settleRegrown()
	c.RUN[KIT.purse_key(c.RUN)] = [5.0 + kit.rand(31), 5000.0, 700.0, 100.0 + kit.rand(600)][k]

# ---------------- one case ----------------
func _case(case_n: int, last: int) -> void:
	kit.deal(case_n)
	_tried = {}
	var k := case_n / KIT.FACTIONS.size() % 4
	var c = _open(case_n)
	var shelf := _shelf(c)
	kit.trail = ["%s, set-up %d" % [c.RUN["fac"], k]]
	var said := _shelf_law(c)
	if said == "": said = _damaged_shelf(c)
	said = _or_error(said)
	if said != "":
		kit.fail(case_n, 1, said)
		return
	for step in range(1, last + 1):
		var before := KIT.canon(c.RUN)
		if step % WEAR == 0 and c.modal_d == null:
			_battle_goes_by(c, k)
			c.shipyardScreen(c.yard_node)
			kit.trail.append("a battle goes by")
		else:
			var roll := kit.rand(100)
			if step == 1 or (k == 0 and step % WEAR == 1): roll = 0
			if roll < 75: said = _press(c, k, step)
			elif roll < 90: said = _refused(c)
			else:
				var t = KIT.relaunch(c)
				kit.count("reload")
				kit.trail.append("reload")
				if _kept(t) != _kept(c): said = "E10: the reload changed the run, %s" % KIT.parting(c.RUN, t.RUN)
				c = t
		if said == "" and _shelf(c) != shelf: said = "E10: the shelf changed from %s to %s" % [shelf, _shelf(c)]
		if said == "" and step % 5 == 0: said = _copies(c)
		if c.RUN["fleet"].any(func(s): return KIT.debt(s) > 0.0): kit.count("steps in debt")
		said = _or_error(said)
		if step == last and _replaying: kit.replayed(before, KIT.canon(c.RUN))
		if said != "":
			kit.fail(case_n, step, said)
			break
	print_hash = hash([print_hash, KIT.canon(c.RUN)])

func _or_error(said: String) -> String:   # an engine error comes first: what follows it is noise
	var errs := kit.sink.take()
	return said if errs.is_empty() else "S1: " + errs[0]

func _shelf(c) -> String:
	var stock: Dictionary = c.yard_node["stock"]
	return KIT.canon([stock["hulls"], stock["mods"], stock.get("cap"), stock["late"]["relics"] if stock.has("late") else null])

# Which screen is open is not part of what a reload must keep.
func _kept(c) -> String:
	var run: Dictionary = c.RUN.duplicate()
	run.erase("_fleetBack")
	return KIT.canon(run)

# ---------------- a random button ----------------
func _press(c, k: int, step: int) -> String:
	var acts := KIT.enabled(c).filter(func(a): return not a[0] in LEAVES)
	var act: Array = []
	if step == 1 and k == 1 and c.RUN["fac"] in SHARED_HULL:
		act = ["buyMod", "3", 1]
	elif k == 0 and step % WEAR == 1 and acts.any(func(a): return a[0] == "repair"):
		var worst: Dictionary = c.RUN["fleet"][0]   # the short purse goes to the ship that is short of most, so it buys a part
		for s in c.RUN["fleet"]:
			if KIT.owed(c, s) - KIT.debt(s) > KIT.owed(c, worst) - KIT.debt(worst): worst = s
		act = ["repair", worst["uid"], 1]
	else:
		if c.modal_d != null and c.modal_d["kind"] == "bought_refit":
			for s in c.RUN["fleet"]:
				if c.canFitModule(s, c.modal_d["data"]["module"]): acts.append(["fitBoughtRefit", s["uid"], 1])
		var names := []   # a kind of button first, then one of them, so six repair buttons do not drown the one core
		for a in acts:
			if not names.has(a[0]) and not (a[0] == "sellShip" and c.RUN["fleet"].size() < 3 and step % 3 > 0): names.append(a[0])
		var name: String = _rarest(names) if kit.rand(2) == 0 else kit.pick(names)
		acts = acts.filter(func(a): return a[0] == name)
		# A captured hull and the command point are one button each among many, so they go first.
		var scarce := acts.filter(func(a): return str(a[1]) == "cp" or (name == "buyHull" and c.or_(c.yard_node["stock"].get("cap"), []).has(a[1])))
		act = kit.pick(acts if scarce.is_empty() else scarce)
	var arg := str(act[1])
	_tried[act[0]] = int(_tried.get(act[0], 0)) + 1
	var was := _look(c)
	var price := _price(c, act[0], arg, was)
	kit.trail.append("%s %s" % [act[0], arg])
	if act[0] == "buyMod" and kit.rand(3) > 0: c.ACT_buyMod(arg, true)   # as the yard screen buys: the card asks where it goes
	else: c.act(act[0], arg)
	return _laws(c, act[0], arg, was, _look(c), price)

func _rarest(names: Array) -> String:   # one of those this case has tried least
	var least: int = names.map(func(n): return int(_tried.get(n, 0))).min()
	return kit.pick(names.filter(func(n): return int(_tried.get(n, 0)) == least))

# What the laws compare, from the save's own keys.
func _look(c) -> Dictionary:
	var out := {"purse": KIT.purse(c.RUN), "other": float(c.z0(c.RUN.get("credits" if c.RUN["fac"] == "chorus" else "bio"))), "ships": {}, "refits": {},
		"worth": KIT.purse(c.RUN), "cap": c.commandCap(), "pm": _rate(c)}
	var refits: Array = c.RUN["inventory"].duplicate()
	for s in c.RUN["fleet"]:
		var d: Dictionary = c.derive(s)
		refits.append_array(s["mods"])
		out["worth"] += c.sellValue(s)
		out["ships"][s["uid"]] = {"owed": KIT.owed(c, s), "miss": float(d["maxHp"]) - float(s["hp"]), "hp": float(s["hp"]), "fx": KIT.canon(d["fx"]), "tpl": s["tpl"],
			"mk": float(s["mk"]), "scrap": _scrap(c, s)}
	for m in refits: out["refits"][m] = int(out["refits"].get(m, 0)) + 1
	return out

func _js(x: float) -> float: return floorf(x + 0.5)

# The yard's price level: the sector, a heat rule and one unlock.
func _rate(c) -> float:
	var rate := float(c.SECTOR_CONDS[c.RUN["map"]["cond"]].get("price", 1.0))
	if c.META["unlocked"].has("wrights"): rate *= 0.85
	return rate * 1.25 if c.RUN["heat"].has("h_coffers") else rate

func _worth(c, tpl: String) -> float: return float(c.HULLS[tpl]["val"] if c.HULLS[tpl].get("val") != null else c.HULLS[tpl]["cost"])

func _scrap(c, s: Dictionary) -> float:
	if s.has("regrown"): return 0.0
	return minf(_js(_worth(c, s["tpl"]) * 0.35), float(s["corePaid"] if s.has("corePaid") else s.get("purchasePaid", INF)))

# What a press must cost, by the tables. A repair is priced by what it gave, in the laws.
func _price(c, act: String, arg: String, was: Dictionary) -> float:
	var stock: Dictionary = c.yard_node["stock"]
	match act:
		"buyMod", "buyFitMod": return _js(float(c.MODULES[stock["mods"][int(arg.get_slice(":", 0))]]["cost"]) * was["pm"])
		"upgradeMk": return _js((40.0 * float(c.HULLS[was["ships"][arg]["tpl"]]["cp"]) * was["ships"][arg]["mk"] + 30.0) * was["pm"])
		"buyHull": return c.capturedHullPrice(c.HULLS[arg]) if c.or_(stock.get("cap"), []).has(arg) else _js(float(c.HULLS[arg]["cost"]) * was["pm"])
		"restoreCore": return _js(_worth(c, c.RUN["cores"][int(arg)]) * 0.15 * was["pm"])
		"lateBuy": return _js((130.0 if arg == "cp" else 120.0) * was["pm"])
		"sellConfirm": return -float(was["ships"][arg]["scrap"])
	return 0.0

func _laws(c, act: String, arg: String, was: Dictionary, now: Dictionary, price: float) -> String:
	var paid: float = was["purse"] - now["purse"]
	var gained := 0.0
	var missing := 0.0
	for uid in was["ships"]:
		if not now["ships"].has(uid):
			if act != "sellConfirm" or uid != arg: return "E4: ship %s is gone" % uid
			continue
		var healed: float = now["ships"][uid]["hp"] - was["ships"][uid]["hp"] if act == "repairAll" or (act == "repair" and uid == arg) else 0.0
		var fell: float = was["ships"][uid]["owed"] - now["ships"][uid]["owed"]
		if absf(fell - healed) > 0.001: return "E1: ship %s is short of %s less hull, and %s was paid for" % [uid, fell, healed]
		gained += healed
		if act == "repairAll" or uid == arg: missing += was["ships"][uid]["miss"]
	if act in ["repair", "repairAll"]:
		price = ceilf(gained / 2.0 * was["pm"])
		if paid != price: return "E2: %s hull cost %s, not %s" % [gained, paid, price]
		if gained <= 0.0: return "E2: the repair gave nothing"
		if gained < missing - 0.001:
			if act == "repairAll" or ceilf((gained + 1.0) / 2.0 * was["pm"]) <= was["purse"]: return "E2: %s of %s hull, and the purse of %s could pay for more" % [gained, missing, was["purse"]]
			kit.count("part repair")
	if act == "lateBuy" and arg == "cp" and now["cap"] == was["cap"]:   # the yard warns once that the point cannot be used here
		price = 0.0
		kit.count("warning press")
	if paid != price: return "E3: %s %s cost %s, not %s" % [act, arg, paid, price]
	if now["purse"] < 0.0: return "E3: the purse is %s" % now["purse"]
	if now["other"] != was["other"] or (c.RUN["fac"] == "chorus" and now["other"] != 0.0): return "E3: the other purse went from %s to %s" % [was["other"], now["other"]]
	var want: Dictionary = was["refits"].duplicate()
	if act in ["buyMod", "buyFitMod"]:
		var m: String = c.yard_node["stock"]["mods"][int(arg.get_slice(":", 0))]
		want[m] = int(want.get(m, 0)) + 1
		if arg.get_slice(":", 0) == "3": kit.count("fourth refit " + c.RUN["fac"])
	if KIT.canon(want) != KIT.canon(now["refits"]): return "E4: the refits were %s and are %s" % [want, now["refits"]]
	if act in ["equip", "buyFitMod", "fitBoughtRefit"]:
		var uid := arg.get_slice(":", 1) if ":" in arg else arg
		if now["ships"][uid]["fx"] == was["ships"][uid]["fx"]: return "E5: the refit changed nothing on ship %s" % uid
	if act in ["buyHull", "restoreCore"]:
		if now["ships"].size() != was["ships"].size() + 1: return "E3: no ship came for the money"
		if c.fleetCP() > c.commandCap(): return "E6: %s command points of %s" % [c.fleetCP(), c.commandCap()]
		if c.or_(c.yard_node["stock"].get("cap"), []).has(arg): kit.count("buyHull captured")
	if now["worth"] > was["worth"] + 0.001: return "E7: purse and fleet went from %s to %s" % [was["worth"], now["worth"]]
	kit.count(act)
	return ""

# ---------------- presses the yard must refuse ----------------
func _refused(c) -> String:
	var ships: Array = c.RUN["fleet"]
	var stock: Dictionary = c.yard_node["stock"]
	var full := ships.filter(func(s): return float(s["hp"]) >= float(c.derive(s)["maxHp"]))
	var third := ships.filter(func(s): return float(s["mk"]) >= 3.0)
	var done := []   # what the market has sold already
	if stock.has("late"):
		done = stock["late"]["bought"].map(func(r): return "relic:" + str(r))
		if stock["late"]["cp"]: done.append("cp")
	var args := {}   # those that need the yard in a certain state go first, while it lasts
	if not stock["sold"].is_empty(): args["buyMod sold"] = str(int(kit.pick(stock["sold"])))
	if not full.is_empty(): args["repair full"] = kit.pick(full)["uid"]
	if not third.is_empty(): args["upgradeMk 3"] = kit.pick(third)["uid"]
	if ships.size() == 1: args["sellShip last"] = ships[0]["uid"]
	if not done.is_empty(): args["lateBuy again"] = kit.pick(done)
	if c.page["kind"] == "fleet": args["unequip 9"] = str(kit.pick(ships)["uid"]) + ":9"
	if args.keys().all(func(a): return _tried.has(a)):
		args.merge({"buyMod 99": "99", "buyHull unknown": "gone_id", "equip 99": "99:" + str(ships[0]["uid"]), "equip nobody": "0:nobody", "buyFitMod nobody": "0:nobody",
			"sellConfirm nobody": "nobody", "restoreCore -1": "-1", "restoreCore 99": "99",
			"buyHull not sold here": kit.pick(c.HULLS.keys().filter(func(h): return not stock["hulls"].has(h) and not c.or_(stock.get("cap"), []).has(h)))})
	var what := _rarest(args.keys())
	_tried[what] = int(_tried.get(what, 0)) + 1
	var before := KIT.canon(c.RUN)
	var was := KIT.screen(c)
	kit.trail.append("refused %s (%s)" % [what, args[what]])
	c.act(what.get_slice(" ", 0), args[what])
	kit.count("refused " + what)
	if KIT.canon(c.RUN) != before: return "E8: %s %s changed the run" % [what, args[what]]
	return "" if KIT.screen(c) == was else "E8: %s %s opened %s" % [what, args[what], KIT.screen(c)]

# ---------------- the shelf ----------------
func _shelf_law(c) -> String:
	var mods: Array = c.yard_node["stock"]["mods"]
	var room := 4 if c.RUN["fac"] in SHARED_HULL and c.META["unlocked"].has("u_carrier") and c.META["unlocked"].has("u_battleship") else 3
	var pool: Array = c.modulePool()
	if mods.size() != mini(room, pool.size()): return "E9: %d refits on the shelf, with room for %d of %d" % [mods.size(), room, pool.size()]
	for i in mods.size():
		if mods.find(mods[i]) != i: return "E9: %s is on the shelf twice" % mods[i]
		if not c.RUN["fleet"].any(func(s): return _does_something(c, s, mods[i])): return "E9: %s does nothing for any ship" % mods[i]
	return ""

# A load repairs these (F3), so the yard is asked directly: one refit the game does not have, one it does, and no list of what was sold.
func _damaged_shelf(c) -> String:
	var stock: Dictionary = c.yard_node["stock"]
	var said := ""
	for sold in [null, "text"]:
		c.yard_node["stock"] = {"hulls": [], "mods": ["gone_id", stock["mods"][0]], "sold": sold}
		var unknown: Dictionary = c.PreviewOp.plan(c, "buyMod", "", 0)
		var known: Dictionary = c.PreviewOp.plan(c, "buyMod", "", 1)
		if unknown.get("reason") != "Refit unavailable.": said = "E8: a refit nobody knows is for sale"
		elif known.get("sold") != false or known["key"] != stock["mods"][0]: said = "E8: with no list of what was sold, %s cannot be bought" % stock["mods"][0]
	c.yard_node["stock"] = stock
	kit.count("damaged shelf")
	return said

# Fitted on a copy with an empty slot, does the ship change? Impact Bracing only cuts ram recoil, so a ship that takes none gains nothing.
func _does_something(c, ship: Dictionary, m: String) -> bool:
	if m == "impact_bracing" and (c.RUN["relics"].has("ram") or float(c.z0(c.derive(ship)["fx"].get("ramGuard"))) >= 1.0): return false
	var bare: Dictionary = ship.duplicate(true)
	bare["mods"] = []
	var fitted: Dictionary = bare.duplicate(true)
	fitted["mods"] = [m]
	return KIT.canon(c.derive(fitted)) != KIT.canon(c.derive(bare))

# ---------------- laws that need a second try, on copies of the run ----------------
func _copies(c) -> String:
	var said := _one_by_one(c)
	if said == "": said = _over_its_maximum(c)
	return said if said != "" else _strip_loop(c)

func _on_copy(c, purse: float, what: Callable) -> Variant:
	var live: Dictionary = c.RUN
	c.RUN = live.duplicate(true)
	c.RUN[KIT.purse_key(c.RUN)] = purse
	var out = what.call()
	c.RUN = live
	return out

func _bill(c, what: Callable) -> Array:   # [what it cost out of a deep purse, every ship's hull after]
	return _on_copy(c, 1e6, func():
		what.call()
		return [1e6 - KIT.purse(c.RUN), c.RUN["fleet"].map(func(s): return float(s["hp"]))])

func _one_by_one(c) -> String:
	if c.RUN["fleet"].all(func(s): return float(s["hp"]) >= float(c.derive(s)["maxHp"])): return ""
	var all := _bill(c, func(): c._apply_preview_op("repairAll"))
	var each := _bill(c, func():
		for s in c.RUN["fleet"]: c._apply_preview_op("repair", s["uid"]))
	kit.count("one by one")
	if each[1] != all[1]: return "E11: one by one the hulls end at %s, all at once at %s" % [each[1], all[1]]
	return "" if each[0] >= all[0] else "E11: one by one costs %s and Repair All %s" % [each[0], all[0]]

# No load leaves a ship over its maximum (F3), so this one is made so.
func _over_its_maximum(c) -> String:
	if c.RUN["fleet"].size() < 2: return ""
	var cost := [0.0, 20.0].map(func(over): return _bill(c, func():
		var ship: Dictionary = c.RUN["fleet"][0]
		ship["hp"] = float(c.derive(ship)["maxHp"]) + over
		c._apply_preview_op("repairAll"))[0])
	if cost[0] > 0.0: kit.count("over its maximum")
	return "" if cost[0] == cost[1] else "E11: Repair All costs %s, but %s beside a ship 20 over its maximum" % cost

func _strip_loop(c) -> String:
	var i := kit.rand(c.RUN["fleet"].size())
	var uid: String = c.RUN["fleet"][i]["uid"]
	var fit := func():   # give it something to strip
		for m in ["prow", "spill"]: c._fit_module(c._ship(uid), m)
	var plain := _bill(c, func():
		fit.call()
		c._apply_preview_op("repair", uid))
	var loop := _bill(c, func():
		fit.call()
		var ship: Dictionary = c._ship(uid)
		var got := []
		while not ship["mods"].is_empty(): c.changeShip(ship, c._pop_mod.bind(0, got))
		c._apply_preview_op("repair", uid)
		for m in got: c.changeShip(ship, c._push_mod.bind(m))
		c._apply_preview_op("repair", uid))
	kit.count("strip loop")
	if loop[1] != plain[1]: return "E12: the strip loop on %s ends at %s hull, not %s" % [uid, loop[1][i], plain[1][i]]
	return "" if loop[0] >= plain[0] else "E12: the strip loop on %s costs %s and a plain repair %s" % [uid, loop[0], plain[0]]

# ---------------- the Chorus cradle beside a standard yard ----------------
func _parity(i: int) -> void:
	kit.deal(1000 + i)
	var missing := 1.0 + kit.rand(18)
	var purse := float(kit.rand(16))
	var got := []
	for fac in ["chorus", "sunward"]:
		var c = KIT.fresh()
		KIT.start(c, fac, 1)
		c.RUN["map"]["cond"] = "scarce"
		var ship: Dictionary = c.RUN["fleet"][0]
		ship["hp"] = float(c.derive(ship)["maxHp"]) - missing
		c.RUN[KIT.purse_key(c.RUN)] = purse
		c.shipyardScreen(KIT.stand_on(c, "shipyard"))
		var hp := float(ship["hp"])
		c.act("repair", ship["uid"])
		got.append([float(ship["hp"]) - hp, purse - KIT.purse(c.RUN), float(c.z0(c.RUN.get("credits" if fac == "chorus" else "bio")))])
	kit.count("parity")
	kit.trail = ["%s hull missing, %s in the purse" % [missing, purse]]
	if got[0] != got[1]: kit.fail(1000 + i, 1, "PAR: the cradle gave [hull, price, other purse] %s and the yard %s" % got)
