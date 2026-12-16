extends SceneTree
## Issue 4049. Exercise the same campaign, command and battle interfaces the player uses.

const API = preload("res://rules/battle_api.gd")
const Campaign = preload("res://campaign/campaign.gd")
const Battle = preload("res://scenes/battle/battle.gd")
const Yard = preload("res://ui/campaign/shipyard.gd")
const View = preload("res://campaign/campaign_view.gd")
var api = API.new()
var C = Campaign.new()
var R
var B
var ship
var foe
var failed := 0
var checks := 0

func check(ok, message: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		printerr("FAIL: ", message)

func _initialize() -> void:
	if api.load_rules() != "" or C.load_tables() != "":
		printerr("Cannot load sealed game tables")
		quit(1)
		return
	api.hard_stop = true
	R = api.R
	C.fixed_clock = true
	C.persist_on = false
	_commands()
	_combat()
	_wings()
	_roles()
	_objectives()
	_offers()
	_names()
	print("Package 1A #4049: %d of %d passed" % [checks - failed, checks])
	quit(1 if failed else 0)

func _battle(hull := "harrow", admiral := "vex", relics := [], faction := "voidsworn") -> void:
	api.new_battle_scenario({"seed": 7, "admiral": admiral, "fac_player": faction, "fleet": [hull],
		"fac": "hegemony", "enemies": ["h_interdictor"], "relics": relics,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
	B = R.B
	B["terrain"] = {}
	ship = R.caps("player")[0]
	foe = R.caps("enemy")[0]
	ship.merge({"q": 8, "r": 6, "facing": 0}, true)
	foe.merge({"q": 12, "r": 6, "facing": 3}, true)

func _commands() -> void:
	_battle("harrow", "grax", ["spare"], "corsair")
	B["round"] = 2
	check(R.useCommand("player") and not R.canCommand("player"), "reserve waits a round")
	B["round"] = 3
	var info = api.command_info()
	check(not info.used and info.effect.contains("+4"), "round three reserve previews four movement")
	var before = ship.mp
	ship.postFire = true
	ship.postMp = 0
	check(R.useCommand("player") and ship.mp == before + 4 and not R.canCommand("player"), "reserve grants exactly four once")
	check(ship.postMp == 4, "the reserve movement can be spent after firing")

	_battle()
	var state = B.duplicate(true)
	var forecast = Battle._command_tip(api.command_info())
	check(foe.name in forecast and ship.name in forecast and state == B, "hover forecasts shooter and target without firing")
	check(R.useCommand("player") and ship.abCd == 0, "bonus volley cannot spend a reload")
	_battle()
	var tube = ship.weapons.find_custom(func(w): return w.k == "torp")
	check(tube >= 0 and R.fireWeapon(ship, tube, foe), "a regular torpedo salvo fires")
	check(ship.abCd > 0 and R.weaponReady(ship.weapons[tube]), "empty tubes reload automatically")
	check(api.ui_info(ship.id).ability.id == null, "no redundant reload button")
	ship.weapons[tube].fired = true
	check(not R.autoReload(ship), "automatic reload respects cooldown")
	_battle("harrow", "vex", ["coolant"])
	ship.weapons[tube].fired = true
	check(not R.autoReload(ship) and api.ui_info(ship.id).ability.id == "reload", "a hull cost stays a pilot decision")

func _section_total() -> float:
	var total := 0.0
	for s in ship.sec.values(): total += float(s.hp)
	return total

func _combat() -> void:
	_battle("b_spitter", "matriarch", [], "chorus")
	ship.sec.prow.hp = 0
	ship.sec.prow.broken = true
	ship.hp = _section_total()
	check(R.useAbility(ship) and ship.sec.prow.hp > 0 and not ship.sec.prow.broken and ship.hp == _section_total(), "regrowth repairs a broken section and restores the same hull total")
	ship.abCd = 0
	ship.hp = 1
	check(R.useAbility(ship) and ship.hp == _section_total(), "regrowth reconciles damage that overflowed one section")
	_battle()
	foe.ab = "reclaim"
	foe.hp -= 4
	check(R.useAbility(foe) and "Spare frame link: +4 hull" in str(B.log) and foe.name in str(B.log), "log reports the actual enemy recovery, capped at max hull")
	foe.q = ship.q + 1
	foe.boss = true
	foe.crew = 1000
	check(not R.boardTargets(ship).is_empty() and R.boardOdds(ship, foe).chance == 0 and api.ui_info(ship.id).board.is_empty(), "zero chance never appears in boarding choices")
	foe.boss = false
	foe.crew = 1
	api.version += 1 # The fixture changed the crew outside a player action.
	check(not api.ui_info(ship.id).board.is_empty(), "winnable boarding remains available")
	foe.boss = true
	foe.crew = 1000
	ship.crew = 1
	check(R.tacticBoard(foe) and ship.get("bridgeHeld") and not ship.dead, "an overrun respects the protected bridge")
	for i in 2:
		foe.boarded = false
		for w in foe.weapons: w.fired = false
		check(not R.boardTargets(foe).is_empty() and not R.tacticBoard(foe), "the boss switches tactics on turn %d" % (i + 2))

func _wings() -> void:
	_battle("reliquary")
	for sq in R.squadronsOf(ship): sq.dead = true
	var inner = R.launchHexes(ship)
	check(not inner.is_empty() and inner.all(func(h): return R.hdist(h, ship) == 1), "adjacent launches have priority")
	for h in inner:
		var ally = ship.duplicate(true)
		ally.merge({"q": h.q, "r": h.r, "id": "blocker%d" % B.units.size(), "ab": null, "hangar": 0, "fp2": false}, true)
		B.units.append(ally)
	R.deployWings()
	var live = R.squadronsOf(ship)
	check(live.size() == ship.hangar and live.all(func(sq): return R.hdist(sq, ship) == 2), "all paid wings launch beyond a wall of allies")

func _roles() -> void:
	api.new_battle_scenario("t529_roles_strike")
	check(api.roles_open() and api.answer("screen") and api.answer("mend"), "a fresh brood chooses its roles")
	var fleet = R.RUN.fleet
	check(fleet[0].get("treeRole") == "screen" and fleet[1].get("treeRole") == "mend", "both choices belong to the persistent ships")
	var cfg = {"fac": "hegemony", "enemies": [{"tpl": "h_interdictor"}], "seed": 7, "kind": "battle", "obj": "rout", "shape": "open", "map": "open", "dep": "line", "col": 3}
	api.new_battle(R.RUN, cfg)
	check(not api.roles_open() and R.caps("player")[1].treeRole == "mend", "no repeat prompt next battle")
	fleet[1].erase("treeRole")
	api.new_battle(R.RUN, cfg)
	check(api.roles_open() and api.ask().id == R.caps("player")[1].id and api.answer("strike") and api.ask().is_empty(), "only the ship without a role is prompted")

func _objectives() -> void:
	_battle()
	B.obj = {"type": "defend", "hp": 1, "hpMax": 6, "rounds": 6, "hex": {"q": foe.q, "r": foe.r}}
	B.round = 6
	R.checkEnd()
	check(not R.jt(B.get("over")), "the final defence round must be played")
	B.round += 1
	R.objectiveTick([])
	check(B.over == "win" and B.obj.hp == 1 and R.end_cause == "station_held", "no seventh station hit or forced retreat after surviving six")
	var scene = Battle.new()
	scene.V = {"units": [], "round": 3, "obj": B.obj}
	check("round 6" in scene._objective(), "station deadline")
	for row in [["rout", "35%"], ["intercept", "destroy 2/3 transports"], ["break", "east edge"], ["hold", "3 uncontested"]]:
		scene.V.obj = {"type": row[0], "need": 2, "total": 3}
		check(row[1] in scene._objective(), row[0] + " has a win rule")
	scene.free()

func _offers() -> void:
	C.META = C.migrateMeta(C.defaultMeta())
	C.newRun("matriarch", "chorus")
	C.RUN.sector = 3
	C.RUN.map = C.genSector(3)
	C.META.favour = {"iron": 12, "storm": 25, "rook": 11}
	var candidates = C.coreEatEligible()
	check("iron" not in candidates and "storm" not in candidates and "rook" in candidates, "eat only cores below Synced")
	C.RUN.giftBoon = C.BOONS.keys().filter(func(k): return C.BOONS[k].get("p") == "rook")[0]
	check("rook" not in C.coreEatEligible(), "a restored run cannot eat the Core that provided a sync gift")
	C.RUN.giftBoon = null
	check("11" in C.syncProgress("rook") and "12" in C.syncProgress("rook"), "sync shows current and next threshold")
	C._aspect_setup = {"offer": ["storm", "hive", "lancer"]}
	C.aspectScreen()
	check("storm" not in C.W.aspOffer and "storm" not in C._roll_aspect_offer(), "no Storm Array for Chorus, including restored offers")
	for col in [4, 5, 6]:
		C.RUN.pos = C.RUN.map.cols[col][0].id
		check(C.relicUseful("logbook") == (col < 5), "XP relic eligibility on jump %d" % (col + 1))
	check(C.purseText("Gain 30 credits") == "Gain 30 biomass", "biomass copy")
	check("biomass" in C.relicText("ledger") and "credits" not in C.relicText("ledger2"), "Chorus salvage uses its own currency")
	check("biomass" in View.condition_detail(C, C.SECTOR_CONDS.scarce) and View.stop_name(C, {"type": "drydock"}) == "Regrowth pool", "Scarcity and dock copy")
	_loadout("b_spitter", "graft")
	C.newRun("vex", "voidsworn")
	_loadout("harrow", "refit")
	var carrier = C.newShip("reliquary")
	C.wingVetAfter(carrier, 3)
	var honors = C.wingHonors(carrier)
	check("3 kills" in honors and "next at 8" in honors and C.WING_PERKS[carrier.wingVet.perks[0]].n in honors, "carrier shows earned honors and the next threshold")
	C.RUN.credits = 10000
	var yard = {"id": "test", "kind": "shipyard"}
	C.shipyardScreen(yard)
	var recipient = C.RUN.fleet[0]
	var idx = yard.stock.mods.find_custom(func(m): return C.canFitModule(recipient, m))
	check(idx >= 0, "yard has a compatible module")
	if idx >= 0:
		var mod = yard.stock.mods[idx]
		C.ACT_buyMod(str(idx), false, "missing")
		check(C.RUN.credits == 10000 and yard.stock.sold.is_empty(), "invalid recipient spends nothing")
		C.ACT_buyMod(str(idx), false, recipient.uid)
		check(mod in recipient.mods and C.RUN.inventory.is_empty() and C.RUN.credits < 10000 and C.modal_d == null, "direct purchase fits in the same transaction")
		var balance = C.RUN.credits
		C.ACT_buyMod(str(idx), false, recipient.uid)
		check(C.RUN.credits == balance, "spent offer cannot charge twice")

func _loadout(tpl: String, slot: String) -> void:
	var yard = Yard.new()
	yard.C = C
	yard._broker_box = VBoxContainer.new()
	yard.add_child(yard._broker_box)
	var incoming = C.incoming_ship(tpl)
	yard._offer_loadout(incoming)
	var summary = yard._broker_box.get_child(0)
	var guns = yard._broker_box.get_child(1)
	var ability = C.ABILITIES[C.HULLS[tpl].ab]
	check(ability.n in summary.text and ability.d == summary.tooltip_text and "1 " + slot + " slot" in summary.text, tpl + " shows the ability and slots")
	for w in C.derive(incoming).weapons:
		check(str(w.n) in guns.text, tpl + " shows " + str(w.n))
	yard.free()

# Inspect display values, never object keys, comments, resource paths or bare IDs
# in tables and lookups. A literal sent straight to a label can itself be an ID.
var forbidden := RegEx.create_from_string("(?i)\\b(nemesis|voidsworn|ithar|deathless|corsair|hegemony)\\b")
var literals := RegEx.create_from_string("""#.*|"(?:\\\\.|[^"\\\\])*"|'(?:\\\\.|[^'\\\\])*'""")
var sink := RegEx.create_from_string("""(?:\\b(?:label|lbl|body|toast|logm|set_text|set_tooltip_text|button|add_item)\\s*\\(\\s*|\\b(?:text|tooltip_text|title)\\s*\\+?=\\s*|["'](?:n|d|name|title|label|text|tip|body|desc|description)["']\\s*:\\s*)$""")
var scanned := 0

func _leak(s: String, visible: bool) -> bool:
	if s.begins_with("res://") or s.begins_with("user://"): return false
	var hit = forbidden.search(s)
	if hit == null: return false
	if visible: return true
	if s in ["voidsworn-godot-campaign", "voidsworn.v1", "voidsworn.tel.v1"]: return false
	return hit.get_string() != s or s != s.to_lower()

func _values(value, at: String, field := "") -> void:
	if value is Dictionary:
		for k in value: _values(value[k], at + "." + k, k)
	elif value is Array:
		for child in value: _values(child, at, field)
	elif value is String and _leak(value, field in ["n", "d", "name", "text", "title", "description", "label", "tip", "body", "help", "fl"]):
		check(false, at + ": " + value.left(100))

func _inspect(path: String) -> void:
	if path.get_extension() not in ["gd", "json", "tscn"]: return
	var source = FileAccess.get_file_as_string(path)
	if forbidden.search(source) == null: return
	scanned += 1
	if path.ends_with(".json"):
		_values(JSON.parse_string(source), path)
		return
	var line_no := 0
	for line in source.split("\n"):
		line_no += 1
		if forbidden.search(line) == null: continue
		for token in literals.search_all(line):
			var raw = token.get_string()
			if raw.begins_with("#"): break
			var value = raw.substr(1, raw.length() - 2)
			if line.substr(token.get_end()).strip_edges().begins_with(":"): continue
			if _leak(value, sink.search(line.left(token.get_start())) != null):
				check(false, "%s:%d: %s" % [path, line_no, value.left(100)])

func _walk(path: String) -> void:
	for f in DirAccess.get_files_at(path): _inspect(path.path_join(f))
	for dir in DirAccess.get_directories_at(path):
		if dir not in ["test", "tests", "bench", "sim", "tools"]: _walk(path.path_join(dir))

func _names() -> void:
	for word in ["neme" + "sis", "voidsworn", "ithar", "deathless", "corsair", "hegemony"]:
		check(_leak("Defeat the " + word.capitalize(), true) and _leak(word, true), "guard catches word " + word)
		check(not _leak(word, false) and not _leak("res://art/" + word + "/crest.png", false), "guard permits key and path")
	for path in ["ui", "campaign", "story", "scenes", "rules"]:
		_walk("res://" + path)
	check(scanned > 10, "player text guard found the game sources")
