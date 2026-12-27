extends SceneTree
# Issue 4690 (Burn 6, sprint E2, F3): damaged and old campaign saves. 500 loads over eight real saves: 270 listed edits (45 keys of the
# run by six bad values), then 230 drawn ones in eight groups. A damaged save may come back repaired, offer to start over, or hold no
# run at all. It may never crash, stop on a dead screen or drop a run that can still be played.
#   S1  no script or engine error while it loads, shows the title, continues and takes three presses
#   S2  Continue ends on a game screen with something to press, on the damaged-save window with its button on, or, only when the file
#       held no run, on the title
#   S3  damage outside the run's skeleton (the map's stops and lines, its faction, the place on it, the fleet, faction and sector)
#       keeps the run and every Hunter on its record
#   S4  a profile that was not edited keeps its renown, unlocks, admirals and stats
#   S5  every ship's Mark is 1, 2 or 3 and its hull a real number from 1 to its maximum, right after the load and again after Continue
#   S6  the purse is a real number and never above the good save's, apart from the exact refund for old class refits
#   S7  every id left in the run is in its table, the yard's stock and the cores included, and a refit marked sold is still the one marked
#   S8  one load settles the save: loading what it wrote changes nothing, and no old format is left behind
#   S9  a damaged file takes the good backup of its own run, and a backup of another run never lends its profile to a run that loads
# Steps of a case: 1 load, 2 title, 3 Continue with a save and a second load, 4 to 6 presses.
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/campaign_fuzz_kit.gd")
const NAME := "fuzz_save_schema"
const CASES := 500
const STEPS := 6
const BASES := ["map", "yard", "cores", "event", "repair stop", "reward", "chorus yard", "finale"]
# Where Continue must land each base save when nothing is wrong with it.
const LANDS := {"map": "map", "yard": "shipyard", "cores": "shipyard", "event": "map/event", "repair stop": "map/repair_stop", "reward": "map/boon",
	"chorus yard": "shipyard", "finale": "map/victory"}
const KEYS := ["admiral", "altFleet", "ambush", "aspect", "bio", "boonRerolls", "boons", "condsUsed", "coreSync", "cores", "cpCap", "credits", "curNode",
	"eatenCore", "encounterCurve", "eventQueue", "fac", "fallen", "flagUid", "flags", "fleet", "foes", "heat", "hunter", "hunterAssign", "hunterClock", "hunters",
	"inYard", "inventory", "lineage", "map", "mastery", "over", "patrons", "pos", "regionsUsed", "relics", "reserve", "reward", "sector", "seenEvents",
	"stats", "storyNext", "timeline", "verbNext"]
const BAD := [null, "gone_id", -1.0, [], {}, NAN]
const GROUPS := ["Type", "Number", "Id", "Shape", "Hull", "Text", "Old", "Found"]
const TYPES := [7.0, "text", [], {}, true, null, [1.0], {"a": 1.0}]
const NUMBERS := [-1.0, 0.0, 1e18, NAN, INF, 0.5]
const IDS := ["hold", "refit", "stock.mods", "stock.hulls", "stock.cap", "late.relics", "core", "relic", "boon", "aspect", "perk", "event", "flagship", "stop"]
const SHAPES := ["delete", "empty", "double", "add a null item", "repeat a ship"]
const DEEP := ["map", "fleet", "hunters", "reward", "eventQueue"]
const HULLS := ["hp max+20", "hp 0", "hp inf", "mk 0", "mk 4", "mk text", "hpOwed []", "hpOwed [x]", "hpOwed [-5]", "hpOwed [5, hp]"]
const TEXTS := ["cut at 1", "cut at a quarter", "cut at half", "cut at three quarters", "cut before the end", "flip a byte", "empty", "damaged profile"]
const BACKUPS := ["good backup", "damaged backup", "backup of another run", "backup from before the run"]
const OLDS := ["no v", "classTrack", "no storyGuard", "hpOwed pair with flagOwed", "stop type field", "no persona"]
# Edits that stopped the game before issue 4690, for the repairs the other groups reach only by luck: [save, place, value].
const STOP := ["run", "map", "cols", 1, 0]   # where the fleet stands
const FOUND := [["reward", ["run", "boons", 0, "r"], 9.0], ["event", STOP + ["col"], null], ["yard", STOP + ["stock", "hulls"], null],
	["cores", STOP + ["stock", "mods"], 7.0], ["yard", STOP + ["stock", "late", "cp"], null], ["repair stop", ["run", "eventQueue", 0, "state", "tier"], null], ["finale", ["meta", "stats", "wonFacs"], 7.0],
	["map", ["tel"], [{"ev": 7.0}]], ["map", ["yard"], "text"]]
const TRACKS := {"cruiser": 2.0, "line": 3.0}   # 60 + 110, then 60 + 110 + 160
const REFUND := 500.0
# Presses that only leave the run. They would end a case early.
const LEAVES := ["saveQuit", "title", "abandonRun", "closeModal"]
const FILE := "user://fuzz_save_schema.json"
const GAMES := {"game": 5, "recovery": 5, "title": 5}

var kit: KIT
var cam: Variant   # only for its reader and writer
var bases: Array[Dictionary] = []
var print_hash := 0
var _replaying := false

func _init() -> void:
	GUARD.arm(self, NAME + "_test", maxf(120.0, KIT.options(CASES)["cases"] * 0.2))
	kit = KIT.new(NAME, "res://campaign/test/%s_test.gd" % NAME)
	_run.call_deferred()

func _run() -> void:
	var opts := KIT.options(CASES)
	cam = KIT.fresh()
	for i in BASES.size(): bases.append(_base(i))
	_old_refit()
	var at := Time.get_ticks_msec()
	if opts["case"] >= 0:
		_replaying = true
		_case(opts["case"], opts["step"])
		_finish({})
		return
	for i in opts["cases"]: _case(i, STEPS)
	var ms := Time.get_ticks_msec() - at
	print("%s: %d loads, %d ms, %.2f ms each. %s" % [NAME, opts["cases"], ms, float(ms) / maxf(1.0, opts["cases"]), kit.seen])
	_finish(_floors() if opts["cases"] >= CASES else {})

func _finish(floors: Dictionary) -> void:
	for file in [FILE, FILE + ".bak"]:
		if FileAccess.file_exists(file): DirAccess.remove_absolute(file)
	quit(kit.finish(floors, print_hash))

func _floors() -> Dictionary:
	var out := {"listed": 270, "run kept": CASES * 6 / 10, "saved and read again": CASES / 2}
	for g in GROUPS: out["group " + g] = 20
	for g in GAMES: out["ends on " + g] = GAMES[g]
	for b in BASES: out["base " + b] = 1
	for what in IDS: out["id " + what] = 1
	for list in [HULLS, TEXTS, BACKUPS, OLDS]:
		for what in list: out[what] = 2
	return out

# A Vigil cannot launch wings. Keep the plating fitted and return each expansion to the hold exactly once.
func _old_refit() -> void:
	var data: Dictionary = bases[BASES.find("yard")]["enc"].duplicate(true)
	data.run.fleet[0].mods = ["hangar", "prow", "hangar"]
	data.run.inventory = ["spill"]
	var c = KIT.fresh()
	c.load_save_text(JSON.stringify(data))
	var run = c.SAVED_RUN
	if run == null or run.fleet[0].mods != ["prow"] or run.inventory != ["spill", "hangar", "hangar"]:
		kit.fail(0, 1, "S7: incompatible refits must move to the hold once each")
		return
	if run.get("_repairs", []).count("unfit refit hangar") != 2:
		kit.fail(0, 1, "S7: report both returned refits")
	run.erase("_repairs")   # Continue consumes the notice.
	var once := _flat(run)
	c.load_save_text(c.save_text())
	if _flat(c.SAVED_RUN) != once or c.SAVED_RUN.has("_repairs"):
		kit.fail(0, 3, "S8: a second load moved or reported a refit again")

# ---------------- the eight good saves ----------------
func _stage(name: String) -> Variant:
	var c = KIT.fresh()
	var n := BASES.find(name)
	match name:
		"map":
			KIT.start(c, "glasswrights", 101)
			_furnish(c)
			KIT.stand_on(c, "battle")["done"] = true
			c.RUN["curNode"] = null
			c.mapScreen()
		"yard":   # captured hulls are for the Crusade from its third run on
			KIT.start(c, "sunward", 102, 3, ["u_carrier", "u_battleship"])
			c.META["stats"]["runs"] = 5.0
			_furnish(c)
			c.shipyardScreen(KIT.stand_on(c, "shipyard"))
			c.act("buyMod", "1")
		"cores":
			KIT.start(c, "eclipse", 103, 2)
			_furnish(c)
			c.RUN["cores"] = [c.equivHull("warden", "eclipse"), c.equivHull("harrow", "eclipse")]
			c.shipyardScreen(KIT.stand_on(c, "shipyard"))
			c.act("buyMod", "1")
		"event":
			KIT.start(c, "meridian", 104)
			_furnish(c)
			c._open_stop(KIT.stand_on(c, "event"))
		"repair stop":
			KIT.start(c, "hullbreakers", 105)
			_furnish(c)
			c._open_stop(KIT.stand_on(c, "drydock"))
		"reward":
			KIT.start(c, "sunward", 106)
			_furnish(c)
			c.ensurePatrons()
			var stop := KIT.stand_on(c, "battle")
			stop["rw"] = {"k": "boon", "p": c.RUN["patrons"][0]}
			c.rewardFlow({"cfg": {"kind": "battle", "node": stop["id"], "col": stop["col"]}, "kills": 2, "rounds": 4, "lost": [], "xp": []})
			c.act("rewardNext")
		"chorus yard":
			KIT.start(c, "chorus", 107, 2)
			_furnish(c)
			c.shipyardScreen(KIT.stand_on(c, "shipyard"))
			c.act("buyMod", "1")
		"finale":
			KIT.start(c, "hullbreakers", 108, 3)
			_furnish(c)
			var boss: Dictionary = c.RUN["map"]["cols"].back()[0]
			c.RUN["pos"] = boss["id"]
			c.RUN["curNode"] = boss["id"]
			c.rewardFlow({"cfg": {"kind": "boss", "node": boss["id"], "col": boss["col"]}, "kills": 5, "rounds": 7, "lost": [], "xp": []})
	c.META["renown"] = 100.0 * (n + 1)   # tells the profiles apart, as t0 tells the runs apart
	c.RUN["t0"] = 1000.0 + n
	c.saveRun()
	return c

# A run some way in: things in the hold and on the ships, a perk, a protocol, salvage, a queued event and hurt ships, one in debt.
func _furnish(c) -> void:
	var run: Dictionary = c.RUN
	run[KIT.purse_key(run)] = 900.0
	run["inventory"] = ["prow", "spill"]
	run["heat"] = ["h_coffers"]
	run["aspect"] = "lancer"
	c.changeFleet(func(): c.addRelic(c.relicPool()[0]))
	run["boons"].append({"id": c.BOONS.keys().filter(func(id): return c.boonUseful(id, c.fleetKit()))[0], "r": 1.0})
	c._queue_event({"evId": "chain_factor_2", "afterStops": 3, "state": {"tier": "low"}})
	run["storyNext"] = {"overfeed": 0.15}
	run["coreSync"] = {c.PATRONS.keys()[0]: 1.0}
	run["eatenCore"] = c.PATRONS.keys()[0]
	run["boonRerolls"] = 1.0
	run["verbNext"] = "raid"
	run["reserve"] = [{"from": "Old Guard", "cap": c.newCaptain(false, run["fac"], "r1")}]
	var ship: Dictionary = run["fleet"][0]
	c._offer_perks(ship)
	c._take_perk(ship, ship["cap"]["offer"][0])
	ship["cap"]["pending"] = 0.0
	for s in run["fleet"]:
		var fits: Array = c.MODULES.keys().filter(func(m): return c.canFitModule(s, m))
		if not fits.is_empty(): c._fit_module(s, fits[0])
		s["hp"] = ceilf(float(c.derive(s)["maxHp"]) * 0.5)
	run["fleet"].back()["hpOwed"] = [7.0]

func _base(i: int) -> Dictionary:
	var made = _stage(BASES[i])
	var out := {"name": BASES[i], "data": cam._dec(JSON.parse_string(made.save_text())), "enc": JSON.parse_string(made.save_text())}
	var c = KIT.fresh()
	c.load_save_text(made.save_text())
	out["run"] = _flat(c.SAVED_RUN)
	out["profile"] = _profile(c)
	out["purse"] = _money(c.SAVED_RUN)
	out["id"] = c._run_identity(c.SAVED_RUN)
	c.titleScreen()
	c.act("continueRun")
	if KIT.screen(c) == LANDS[BASES[i]]: kit.count("base " + BASES[i])
	else: print("base %s: Continue opened %s" % [BASES[i], KIT.screen(c)])
	out["max"] = c.RUN["fleet"].map(func(s): return float(c.derive(s)["maxHp"]))
	out["hunters"] = out["data"]["run"]["hunters"].keys()
	out["ids"] = _id_paths(out["data"]["run"])
	out["rests"] = _stops(out["data"]["run"], func(n): return n["type"] == "drydock")
	return out

func _stops(run: Dictionary, want: Callable) -> Array:
	var out := []
	var cols: Array = run["map"]["cols"]
	for i in cols.size():
		for j in cols[i].size():
			if want.call(cols[i][j]): out.append(["run", "map", "cols", i, j])
	return out

# Every place the save keeps an id, by the kinds in IDS.
func _id_paths(run: Dictionary) -> Dictionary:
	var out := {"hold": [], "refit": [], "stock.mods": [], "stock.hulls": [], "stock.cap": [], "late.relics": [], "core": [], "relic": [], "boon": [],
		"aspect": [["run", "aspect"]], "perk": [], "event": [], "flagship": [["run", "flagUid"]], "stop": [["run", "curNode"]]}
	for i in run["inventory"].size(): out["hold"].append(["run", "inventory", i])
	for i in run.get("cores", []).size(): out["core"].append(["run", "cores", i])
	for i in run["relics"].size(): out["relic"].append(["run", "relics", i])
	for i in run["boons"].size(): out["boon"].append(["run", "boons", i, "id"])
	for i in run["fleet"].size():
		for j in run["fleet"][i]["mods"].size(): out["refit"].append(["run", "fleet", i, "mods", j])
		for j in run["fleet"][i]["cap"]["perks"].size(): out["perk"].append(["run", "fleet", i, "cap", "perks", j])
	for at in _stops(run, func(n): return n.has("evId")): out["event"].append(at + ["evId"])
	for at in _stops(run, func(n): return n.has("stock")):
		var stock: Dictionary = run["map"]["cols"][at[3]][at[4]]["stock"]
		for key in ["mods", "hulls", "cap"]:
			for i in stock.get(key, []).size(): out["stock." + key].append(at + ["stock", key, i])
		if stock.get("late") is Dictionary:
			for i in stock["late"]["relics"].size(): out["late.relics"].append(at + ["stock", "late", "relics", i])
	return out

# ---------------- edits ----------------
# An edit is {base, group, say, path, text, and for the Text group bak}. Edits work on the written form, so a number like NaN goes
# through the game's own "#d:" hex, and a null really is a null in the file.
func _edit(case_n: int) -> Dictionary:
	if case_n < KEYS.size() * BAD.size():
		var key: String = KEYS[case_n / BAD.size()]
		var holders := range(BASES.size()).filter(func(b): return bases[b]["data"]["run"].has(key))
		if holders.is_empty(): return {}
		kit.count("listed")
		return _put(holders[case_n % holders.size()], "Listed", ["run", key], BAD[case_n % BAD.size()])
	var n := case_n - KEYS.size() * BAD.size()
	var group: String = GROUPS[n % GROUPS.size()]
	var j := n / GROUPS.size()   # small fixed sets are walked in order, so every one of them comes up
	kit.count("group " + group)
	match group:
		"Type":
			var b := kit.rand(BASES.size())
			var path := _walk(bases[b]["data"], func(_v): return true)
			var was = _at(bases[b]["data"], path)
			return _put(b, group, path, kit.pick(TYPES.filter(func(v): return typeof(v) != typeof(was))))
		"Number":
			var b := kit.rand(BASES.size())
			return _put(b, group, _walk(bases[b]["data"], func(v): return v is float), kit.pick(NUMBERS))
		"Id": return _id_edit(j)
		"Shape": return _shape_edit(SHAPES[j % SHAPES.size()])
		"Hull": return _hull_edit(HULLS[j % HULLS.size()])
		"Found":
			var found: Array = FOUND[j % FOUND.size()]
			return _put(BASES.find(found[0]), group, found[1], found[2])
		"Text": return _text_edit(TEXTS[j % TEXTS.size()], j / TEXTS.size() % BACKUPS.size())
	return _old_edit(OLDS[j % OLDS.size()])

# A random way down the save. Each fork is even, so one long list does not draw all the edits. Mostly in the run, and every other time
# in one of its deep parts, which one key among fifty would hardly ever reach.
func _walk(data: Dictionary, want: Callable) -> Array:
	while true:
		var r := kit.rand(20)
		var path: Array = [kit.pick(data.keys())] if r == 0 else (["meta"] if r < 3 else ["run"])
		if r > 10: path.append(kit.pick(DEEP.filter(func(k): return data["run"].has(k))))
		var v = _at(data, path)
		while (v is Dictionary or v is Array) and not v.is_empty() and (path.size() == 1 or kit.rand(4) > 0):
			var key = kit.pick(v.keys()) if v is Dictionary else kit.rand(v.size())
			path.append(key)
			v = v[key]
		if want.call(v): return path
	return []

func _at(root, path: Array) -> Variant:
	for key in path: root = root[key]
	return root

func _id_edit(j: int) -> Dictionary:
	var what: String = IDS[j % IDS.size()]
	var holders := range(BASES.size()).filter(func(b): return not bases[b]["ids"][what].is_empty())
	if holders.is_empty(): return {}
	kit.count("id " + what)
	var b: int = kit.pick(holders)
	var path: Array = kit.pick(bases[b]["ids"][what])
	if not path.back() is int or j / IDS.size() % 2 == 0: return _put(b, "Id", path, "gone_id")
	# In front of the good ones, so everything that counts places has to move with them.
	var list: Array = _at(bases[b]["data"], path.slice(0, -1)).duplicate()
	list.push_front("gone_id")
	return _put(b, "Id", path.slice(0, -1), list)

func _shape_edit(how: String) -> Dictionary:
	var b := kit.rand(BASES.size())
	var data: Dictionary = bases[b]["data"]
	if how == "repeat a ship":
		var fleet: Array = data["run"]["fleet"].duplicate(true)
		var twin: Dictionary = fleet[0].duplicate(true)
		var other := kit.rand(2) == 0   # half the time another ship took the same number, half the time one ship is listed twice
		if other:
			twin["name"] = "Second"
			twin["tpl"] = fleet.back()["tpl"]
			twin["mods"] = []
		fleet.append(twin)
		var out := _put(b, "Shape", ["run", "fleet"], fleet, how)
		out["ships"] = fleet.size() if other else fleet.size() - 1
		return out
	if how == "delete":
		var path := _walk(data, func(_v): return true)
		while path.back() is int: path.pop_back()
		var enc: Dictionary = bases[b]["enc"].duplicate(true)
		_at(enc, path.slice(0, -1)).erase(path.back())
		return {"base": b, "group": "Shape", "path": path, "say": "delete " + ".".join(path), "text": JSON.stringify(enc)}
	var path := _walk(data, func(v): return v is Array or (how == "empty" and v is Dictionary))
	var list = _at(data, path)
	match how:
		"empty": return _put(b, "Shape", path, [] if list is Array else {}, how)
		"double": return _put(b, "Shape", path, list + list, how)
	return _put(b, "Shape", path, list + [null], how)

func _hull_edit(how: String) -> Dictionary:
	kit.count(how)
	var b := kit.rand(BASES.size())
	var fleet: Array = bases[b]["data"]["run"]["fleet"]
	var i := kit.rand(fleet.size())
	var key := how.get_slice(" ", 0)
	var value = {"hp max+20": bases[b]["max"][i] + 20.0, "hp 0": 0.0, "hp inf": INF, "mk 0": 0.0, "mk 4": 4.0, "mk text": "text", "hpOwed []": [],
		"hpOwed [x]": ["x"], "hpOwed [-5]": [-5.0], "hpOwed [5, hp]": [5.0, fleet[i]["hp"]]}[how]
	return _put(b, "Hull", ["run", "fleet", i, key], value)

func _text_edit(how: String, backup: int) -> Dictionary:
	kit.count(how)
	kit.count(BACKUPS[backup])
	var b := kit.rand(BASES.size())
	var other := (b + 1 + kit.rand(BASES.size() - 1)) % BASES.size()
	var text := JSON.stringify(bases[b]["enc"])
	var bak: Dictionary = bases[other if backup == 2 else b]["enc"].duplicate(true)
	if backup == 0 or backup == 3: bak["meta"]["renown"] += 1.0   # shows which copy the profile came from
	if backup == 3: bak["run"] = {"none": true}
	var kept := JSON.stringify(bak)
	var out := {"base": b, "group": "Text", "path": [], "say": "%s, %s" % [how, BACKUPS[backup]], "backup": backup, "other": other,
		"bak": kept.left(kept.length() / 3) if backup == 1 else kept}
	match how:
		"cut at 1": text = text.left(1)
		"cut at a quarter": text = text.left(text.length() / 4)
		"cut at half": text = text.left(text.length() / 2)
		"cut at three quarters": text = text.left(text.length() * 3 / 4)
		"cut before the end": text = text.left(-1)
		"empty": text = ""
		"flip a byte":
			var bytes := text.to_utf8_buffer()
			var at := kit.rand(bytes.size())
			while bytes[at] > 127: at -= 1   # half a letter is the engine's own error, not the game's
			bytes[at] ^= 1 << kit.rand(5)
			text = bytes.get_string_from_utf8()
			out["say"] += ", byte %d" % at
		"damaged profile":
			var enc: Dictionary = bases[b]["enc"].duplicate(true)
			enc["meta"] = "text"
			text = JSON.stringify(enc)
	out["text"] = text
	out["how"] = "profile" if how == "damaged profile" else ("unread" if cam._json_quiet(text) == null else "loose")
	return out

func _old_edit(how: String) -> Dictionary:
	kit.count(how)
	var b := kit.rand(BASES.size())
	var enc: Dictionary = bases[b]["enc"].duplicate(true)
	var path: Array = ["run"]
	match how:
		"no v": enc["run"].erase("v")
		"classTrack": enc["run"]["classTrack"] = TRACKS
		"no storyGuard": enc.erase("storyGuard")
		"hpOwed pair with flagOwed":
			var i := kit.rand(enc["run"]["fleet"].size())
			var ship: Dictionary = enc["run"]["fleet"][i]
			ship["hpOwed"] = [5.0, ship["hp"]]
			ship["flagOwed"] = 3.0
			path = ["run", "fleet", i, "hpOwed"]
		"stop type field":
			var holders := range(BASES.size()).filter(func(k): return not bases[k]["rests"].is_empty())
			b = kit.pick(holders)
			enc = bases[b]["enc"].duplicate(true)
			path = kit.pick(bases[b]["rests"])
			_at(enc, path)["type"] = "field"
		"no persona":
			b = kit.pick(range(BASES.size()).filter(func(k): return not bases[k]["hunters"].is_empty()))
			enc = bases[b]["enc"].duplicate(true)
			path = ["run", "hunters", kit.pick(bases[b]["hunters"]), "persona"]
			_at(enc, path.slice(0, -1)).erase("persona")
			_at(enc, path.slice(0, -1)).erase("fac")
	var out := {"base": b, "group": "Old", "path": path, "say": "%s at %s" % [how, ".".join(path)], "text": JSON.stringify(enc)}
	if how == "classTrack": out["refund"] = REFUND
	return out

func _put(b: int, group: String, path: Array, value, how := "") -> Dictionary:
	var enc: Dictionary = bases[b]["enc"].duplicate(true)
	var written = JSON.parse_string(JSON.stringify(cam._enc([value])))[0]
	_at(enc, path.slice(0, -1))[path.back()] = written
	return {"base": b, "group": group, "path": path, "value": value, "text": JSON.stringify(enc),
		"say": "%s%s = %s" % [how + ", " if how != "" else "", ".".join(path), JSON.stringify(written).left(120)]}

# The run's skeleton: without it there is no run to keep, so these may also end in the damaged-save window.
func _structural(path: Array) -> bool:
	if path.is_empty() or path[0] != "run": return false
	if path.size() == 1 or path[1] in ["pos", "curNode", "fac", "sector", "over", "none"]: return true
	if path[1] == "fleet": return path.size() < 4 or path[3] in ["uid", "tpl"]
	if path[1] != "map": return false
	return path.size() == 2 or path[2] in ["edges", "fac"] or (path[2] == "cols" and (path.size() < 6 or path[5] in ["id", "type", "done"]))

# ---------------- one case ----------------
func _case(case_n: int, last: int) -> void:
	kit.deal(case_n)
	var e := _edit(case_n)
	if e.is_empty(): return
	var base: Dictionary = bases[e["base"]]
	var c = KIT.fresh()
	kit.trail = ["%s, %s save: %s" % [e["group"], base["name"], e["say"]]]
	var before := ""
	for step in range(1, last + 1):
		if _replaying: before = KIT.canon(c.RUN if c.RUN != null else c.SAVED_RUN)
		var said := ""
		match step:
			1: said = _load(c, e, base)
			2: c.titleScreen()
			3: said = _continue(c, e)
			_:
				var acts := KIT.enabled(c).filter(func(a): return not a[0] in LEAVES)
				if acts.is_empty(): break
				var act: Array = kit.pick(acts)
				kit.trail.append("%s %s" % [act[0], act[1]])
				c.act(act[0], str(act[1]))
				if KIT.enabled(c).is_empty(): said = "S2: nothing to press on %s" % KIT.screen(c)
		var errs := kit.sink.take()
		if not errs.is_empty(): said = "S1: " + errs[0]   # the rest of what this step saw is noise
		if said != "":
			kit.fail(case_n, step, said)
			break
	print_hash = hash([print_hash, KIT.screen(c), _flat(c.RUN)])
	if _replaying: kit.replayed(before, KIT.canon(c.RUN if c.RUN != null else c.SAVED_RUN))

func _flat(run) -> String: return KIT.canon(run)
func _profile(c) -> String: return _flat([c.META["renown"], c.META["unlocked"], c.META["admirals"], c.META["stats"]])
func _money(run: Dictionary) -> float: return float(run["credits"]) + (float(run["bio"]) if run.get("bio") != null else 0.0)

func _load(c, e: Dictionary, base: Dictionary) -> String:
	if e.has("bak"):   # the real files and the real reader
		for f in [[FILE, e["text"]], [FILE + ".bak", e["bak"]]]:
			var file := FileAccess.open(f[0], FileAccess.WRITE)
			file.store_string(f[1])
			file.close()
		c.save_path = FILE
		c.persist_load()
	else: c.load_save_text(e["text"])
	var path: Array = e["path"]
	var run = c.SAVED_RUN
	var sound: bool = run != null and not c._needs_run_recovery()
	if sound: kit.count("run kept")
	if e["group"] == "Text": return _backup_law(c, e, base, sound)
	if not _structural(path) and not sound: return "S3: the run is gone"
	if path.is_empty() or path[0] != "meta":
		if _profile(c) != base["profile"]: return "S4: the profile changed to %s" % _profile(c)
	if run == null: return ""
	var money := _money(run)
	if not is_finite(money): return "S6: the purse is %s" % money
	if e.has("refund"):
		if money != base["purse"] + e["refund"]: return "S6: the purse is %s, not %s and the refund of %s" % [money, base["purse"], e["refund"]]
	elif money > base["purse"] and not (path.size() > 1 and path[1] in ["credits", "bio", "fac"]):
		return "S6: the purse grew from %s to %s" % [base["purse"], money]
	if not sound: return ""
	if path.size() > 3 or path.slice(0, 2) != ["run", "hunters"]:
		for fac in base["hunters"]:
			if not run["hunters"].has(fac): return "S3: the Hunter of %s is off the record" % fac
	if e.has("ships") and run["fleet"].size() != e["ships"]: return "S3: %d ships, not %d" % [run["fleet"].size(), e["ships"]]
	if run.has("classTrack"): return "S8: classTrack is still there"
	for s in run["fleet"]:
		if s.has("flagOwed") or (s.has("hpOwed") and s["hpOwed"].size() != 1): return "S8: %s still has the old debt record" % s["name"]
	if not _stops(run, func(n): return n["type"] == "field").is_empty(): return "S8: a field stop is still there"
	if e["group"] == "Id" and path.has("stock"):
		var marked := _sold(cam._dec(JSON.parse_string(e["text"]))["run"])
		if _sold(run) != marked: return "S7: the yard had sold %s, and now it says %s" % [marked, _sold(run)]
	c.RUN = run   # a ship's maximum depends on the run it flies in
	var said := _fleet_law(c)
	c.RUN = null
	return said   # the second load of step 3 is the second pass of S8

# The refits the yards have marked sold, by name: dropping a lost refit from a shelf must not pass its mark to a neighbour.
func _sold(run: Dictionary) -> Array:
	var out := []
	for at in _stops(run, func(n): return n.has("stock")):
		var stock: Dictionary = run["map"]["cols"][at[3]][at[4]]["stock"]
		out.append_array(stock["sold"].map(func(i): return stock["mods"][int(i)]).filter(func(id): return cam.MODULES.has(id)))
	return out

# Which copy answers. How each file was damaged says what it must be, so the loader's own tests are not repeated here.
func _backup_law(c, e: Dictionary, base: Dictionary, sound: bool) -> String:
	if e["how"] == "loose": return ""   # still a save, with one letter changed. The other rules judge it
	var from: String = c._run_identity(c.SAVED_RUN)
	var renown := float(c.META["renown"])
	var own: float = 100.0 * (e["base"] + 1)
	var backup: int = e["backup"]
	if e["how"] == "profile":
		if not sound or from != base["id"]: return "S9: the run was good and is gone"
		var want: float = own + 1.0 if backup in [0, 3] else 0.0
		return "" if renown == want else "S9: the run plays on with %s renown, not %s" % [renown, want]
	match backup:
		0: return "" if sound and from == base["id"] and renown == own + 1.0 else "S9: the good backup was not used"
		1: return "" if c._needs_run_recovery() and c.SAVED_RUN == null else "S9: two damaged files did not end in the damaged-save window"
		2: return "" if sound and from == bases[e["other"]]["id"] and renown == 100.0 * (e["other"] + 1) else "S9: the backup's run and profile were split"
	return "" if c.SAVED_RUN == null and not c._needs_run_recovery() and renown == own + 1.0 else "S9: the profile from before the run was not used"

func _continue(c, e: Dictionary) -> String:
	var held: bool = c.SAVED_RUN != null or c._needs_run_recovery()
	if KIT.enabled(c).any(func(a): return a[0] == "continueRun"): c.act("continueRun")
	var ending := "game"
	if c.modal_d != null and c.modal_d["kind"] == "brokenRun": ending = "recovery"
	elif c.page["kind"] == "title": ending = "title"
	kit.count("ends on " + ending)
	if ending == "title" and held: return "S2: Continue left the title up"
	if ending == "recovery" and not KIT.enabled(c).any(func(a): return a[0] == "discardBrokenRun"): return "S2: no way out of the damaged-save window"
	if KIT.enabled(c).is_empty(): return "S2: nothing to press on %s" % KIT.screen(c)
	if c.RUN == null: return ""
	var said := _fleet_law(c)
	if said == "": said = _id_law(c)
	if said != "" or c.page["kind"] == "battle": return said
	c.saveRun()
	var t = KIT.fresh()
	t.load_save_text(c.save_text())
	kit.count("saved and read again")
	if t._needs_run_recovery(): return "S8: the save it wrote does not load"
	if _flat(t.SAVED_RUN) == _flat(c.SAVED_RUN): return ""
	return "S8: the save it wrote loads as another run, %s" % KIT.parting(c.SAVED_RUN, t.SAVED_RUN)

func _fleet_law(c) -> String:
	for s in c.RUN["fleet"]:
		if not float(s["mk"]) in [1.0, 2.0, 3.0]: return "S5: %s has Mark %s" % [s["name"], s["mk"]]
		var full := float(c.derive(s)["maxHp"])
		if not is_finite(float(s["hp"])) or float(s["hp"]) < 1.0 or float(s["hp"]) > full + 0.001: return "S5: %s has %s of %s hull" % [s["name"], s["hp"], full]
	return "" if is_finite(_money(c.RUN)) else "S6: the purse is %s" % _money(c.RUN)

func _id_law(c) -> String:
	var run: Dictionary = c.RUN
	var lists := [["hold", run["inventory"], c.MODULES], ["salvage", run["relics"], c.RELICS], ["protocols", run["boons"].map(func(b): return b["id"]), c.BOONS],
		["heat", run["heat"], c.HEAT], ["patrons", run["patrons"], c.PATRONS], ["cores", c.or_(run.get("cores"), []), c.HULLS],
		["ships", run["fleet"].map(func(s): return s["tpl"]), c.HULLS]]
	for s in run["fleet"]:
		lists.append(["refits", s["mods"], c.MODULES])
		lists.append(["perks", s["cap"]["perks"], c.PERKS])
	for at in _stops(run, func(n): return n.get("stock") is Dictionary):
		var stop: Dictionary = run["map"]["cols"][at[3]][at[4]]
		var stock: Dictionary = stop["stock"]
		lists.append(["yard refits", stock["mods"], c.MODULES])
		if stock.get("late") is Dictionary: lists.append(["market", stock["late"]["relics"], c.RELICS])
		if stop["id"] != run.get("inYard"): continue
		lists.append(["yard hulls", stock["hulls"], c.HULLS])
		lists.append(["captured hulls", c.or_(stock.get("cap"), []), c.HULLS])
	for row in lists:
		for id in row[1]:
			if not row[2].has(id): return "S7: %s in %s" % [id, row[0]]
	for at in _stops(run, func(n): return n.has("evId")):
		var id = run["map"]["cols"][at[3]][at[4]]["evId"]
		if c._event_by_id(str(id)) == null: return "S7: %s is no event" % id
	if run.get("aspect") != null and not c.ASPECTS.has(run["aspect"]): return "S7: aspect %s" % run["aspect"]
	var uids: Array = run["fleet"].map(func(s): return s["uid"])
	for i in uids.size():
		if uids.find(uids[i]) != i: return "S7: two ships are both %s" % uids[i]
	return "" if uids.has(run.get("flagUid")) else "S7: no ship is the flagship %s" % run.get("flagUid")
