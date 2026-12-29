# Issue 4942 (PT10 P3.3): the six flagship trophies come only from a flagship's vault, survive Continue and do what they say.
#   godot --headless --path godot --script res://campaign/test/pt10_p33_boss_relics_test.gd
extends SceneTree
@warning_ignore_start("untyped_declaration", "inference_on_variant", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Hud := preload("res://ui/battle/hud_model.gd")
const Yard := preload("res://ui/theme/shipyard_theme.gd")
const TROPHY := {"sunward": "b_daybreak", "meridian": "b_mandate", "hullbreakers": "b_claim", "chorus": "b_maw", "glasswrights": "b_unfinished", "eclipse": "b_unsetting"}
class VaultUI extends UI:
	func _map() -> Control: return Control.new()
var api := preload("res://rules/battle_api.gd").new()
var C := Campaign.new()
var R
var u: Dictionary
var e: Dictionary
var fails := 0

func _init() -> void:
	preload("res://tools/ci/check_guard.gd").arm(self, "pt10_p33_boss_relics_test")
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	if not ok: fails += 1
	print(("PASS " if ok else "FAIL ") + what)

func _launch(seed_no: int) -> void:
	C.seed_rng(seed_no)
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["mastery"]["vex"] = C.LINEAGE_XP[1]
	C.newRun("vex", "sunward")
	C._set_aspect("bulwark")
	C.mapScreen()

func _win(fac: String) -> Array:
	var boss: Dictionary = C.RUN["map"]["cols"].back()[0]
	C.RUN.merge({"pos": boss["id"], "curNode": boss["id"]}, true)
	C.rewardFlow({"cfg": {"kind": "boss", "fac": fac, "node": boss["id"]}, "kills": 1, "rounds": 3, "lost": [], "xp": [], "wrecks": []})
	return C.W["relicChoice"].duplicate()

func _sources() -> void:
	var all := TROPHY.values()
	var leaks := []
	var pairs := 0
	for seed_no in 20:
		_launch(4942 + seed_no)
		for s in [1, 2, 3]:
			C.RUN["sector"] = float(s)
			C.RUN["map"] = C.genSector(s)
			var given: Array = C.relicPool() + [C.randomRelic()]
			for col in C.RUN["map"]["cols"]:
				for n in col:
					var pair: Array = C.eliteRelicOffer(n)
					pairs += int(pair.size() == 2)
					given += pair + C.lateStock(n)["relics"]
			leaks += given.filter(func(r): return r in all)
	check(leaks.is_empty() and pairs > 20, "no elite, event or shop offers a trophy over 60 sectors, %d elite pairs: %s" % [pairs, leaks])
	C.RUN["relics"] = C.RELICS.keys().filter(func(r): return not r in all)
	check(C.relicPool().is_empty() and C.randomRelic() == null, "with every ordinary piece owned, nothing else turns up")

func _vault() -> void:
	for fac: String in TROPHY:
		_launch(4942)
		var offer := _win(fac)
		check(offer.size() == 3 and offer[0] == TROPHY[fac] and offer.all(func(r): return r in TROPHY.values() and offer.count(r) == 1), "%s: three trophies, its own first %s" % [fac, offer])
		C.act("rewardNext")
		C.act("takeBoon", 0)
		var text: String = C.save_text()
		C.RUN = null
		C.W.clear()
		C.load_save_text(text)
		C.act("continueRun")
		check(C.modal_d["kind"] == "relic" and C.modal_d["data"]["boss"] and C.modal_d["data"]["opts"] == offer, fac + ": Continue reopens the same vault")
		C.act("takeRelic", offer[0])
		check(C.RUN["relics"] == [TROPHY[fac]] and C.RUN["sector"] == 2, fac + ": the trophy comes aboard")
		var next := _win(fac)
		check(next.size() == 3 and not next.has(TROPHY[fac]) and next.all(func(r): return r in TROPHY.values()), "%s: a later vault never repeats it %s" % [fac, next])
	_launch(4942)
	var cap: float = C.commandCap()
	C.addRelic("b_mandate")
	check(C.commandCap() == cap + 2.0 and C.RUN["cpCap"] == cap, "the Mandate relay adds 2 fleet command points and leaves the saved limit alone")

func _board(relics: Array, tpl := "warden") -> void:
	api.new_battle_scenario({"seed": 4942, "admiral": "vex", "fac_player": "sunward", "fleet": [tpl, "warden"], "fac": "meridian", "enemies": ["h_picket", "h_picket", "h_picket", "h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1, "relics": relics})
	R.B["terrain"] = {}
	u = R.alive("player").filter(func(x): return not R.jt(x.get("isSq")))[0]
	e = R.alive("enemy")[0]
	u.merge({"q": 8, "r": 8, "facing": 0, "maxHp": 1000.0, "hp": 500.0, "shp": 0.0, "abCd": 2}, true)
	e.merge({"q": 11, "r": 8, "facing": 3, "shp": 0.0, "armor": 0.4}, true)
	for x in [u, e]:
		R.syncShields(x)
		x["weapons"] = [R.mkWeapon("autocannon", "T", {}).merged({"shots": 4, "dmg": 20, "r": 8, "opt": 8, "acc": 999, "off": 0, "fired": false, "cdLeft": 0}, true)]

func _gain(id: String, read: Callable, tpl := "warden") -> float:   # what the trophy adds to one reading of the same board
	_board([], tpl)
	var was := float(read.call())
	_board([id], tpl)
	return snappedf(float(read.call()) - was, 0.001)

func _opening() -> void:
	var bonus := func(n: int): R.B["round"] = n; return R.dmgMult(u, u["weapons"][0].merged({"dmg": 1.0, "vsCap": 1.0}, true), e, false)
	check(_gain("b_daybreak", bonus.bind(1)) == 0.25 and _gain("b_daybreak", bonus.bind(2)) == 0.0, "Daybreak: +25% damage in round 1 only")
	var power := func(n: int, used: bool): R.B["round"] = n; R.B["cmdUsed"] = used; return R.cmdTier()
	check([1, 2, 3].map(func(n): return _gain("b_daybreak", power.bind(n, false))) == [1.0, 1.0, 0.0] and _gain("b_daybreak", power.bind(1, true)) == 0.0, "Daybreak: the first Command gains 1 Power, up to Power 3")
	check(_gain("b_mandate", func(): return u["aim"]) == 10.0 and _gain("b_claim", func(): return u["speed"]) == 1.0 and _gain("b_unfinished", func(): return u["crit"]) == 15.0, "aim +10, speed +1 and critical +15")
	check(_gain("b_unsetting", func(): return R.abilityCd(u)) == -1.0 and _gain("b_maw", func(): return u["hullRegen"]) == roundf(0.05 * R.derive(R.RUN["fleet"][0])["maxHp"]), "ability cooldown -1 and 5% hull a turn")
	_board([])
	check(R.alive("player").all(func(x): return not x.has("fold")), "no fold without the anchor")
	_board(["b_unsetting"])
	check(R.alive("player").all(func(x): return R.jt(x.get("fold"))) and R.alive("enemy").all(func(x): return not x.has("fold")), "Unsetting: every player ship opens folded")
	var left := []
	for shot in 2:
		e["weapons"][0]["fired"] = false
		R.fireWeapon(e, 0, u)
		left.append(u["hp"])
	check(left[0] == 500.0 and left[1] < 500.0, "Unsetting: the first attack misses and the second lands %s" % [left])
	_board(["b_unsetting"])
	R.B["round"] = 2
	R.startSideTurn("player")
	check(not u.has("fold"), "Unsetting: an unspent fold ends with round 1")

func _pierce() -> void:
	var armor := func(from: String, gun: Dictionary): return R.hitArmor(u if from == "ours" else e, gun, e)
	var got := [["ours", {"k": "gun"}], ["ours", {"k": "gun", "armorPierce": 0.5}], ["ours", {"k": "gun", "armorPierce": 1.0}], ["ours", {}], ["theirs", {"k": "gun"}]].map(func(row): return _gain("b_unfinished", armor.bindv(row)))
	check(got == [-0.14, -0.14, 0.0, 0.0, 0.0], "Unfinished: guns pass 35%% more of 40%% armor, up to 85%%, and rams and enemies pass no more %s" % [got])

func _friends() -> void:   # "All fleet weapons ignore 35% more enemy armor": never a friend's armor, and never from a station's battery
	for core in 2:
		_board(["b_unfinished"].slice(0, core), "ascendant")
		var ally: Dictionary = R.caps("player")[1]
		ally.merge({"q": 11, "r": 7, "facing": 3}, true)
		for x in R.alive():
			x.merge({"hp": 1000.0, "maxHp": 1000.0, "shp": 0.0, "armor": 0.4}, true)
			R.syncShields(x)
		u.merge({"abCd": 0, "dmg": 5.0, "crit": -999.0}, true)
		var own := [ally, e].map(func(x): return roundi(100.0 * R.hitArmor(u, {"k": "gun", "armorPierce": 0.5}, x)))
		check(own == [20, 20 - 14 * core], "%d Core: a gun that passes half of 40%% armor leaves a friend 20%% and an enemy %d%% %s" % [core, 20 - 14 * core, own])
		var fired: bool = R.useAbility(u, {"hex": {"q": 12, "r": 7}})
		var hurt := [ally, e].map(func(x): return 1000.0 - x["hp"])
		check(fired and hurt == [60.0, 60.0 + 14.0 * core], "%d Core: one Spinal cannon blast costs a friend 60 hull and an enemy %d %s" % [core, 60 + 14 * core, hurt])
		e["hp"] = 1000.0
		R.B["obj"] = {"type": "defend", "hex": {"q": 10, "r": 8}}
		R.stationFire([])
		check(e["hp"] == 993.0, "%d Core: a station's battery costs an enemy 7 hull (%s left)" % [core, e["hp"]])

func _readouts() -> void:   # the battle hover, the yard's card and a real hit give one figure
	_launch(4942)
	var ship: Dictionary = C.derive(C.RUN["fleet"][0])
	for relics: Array in [[], ["b_unfinished"]]:
		_board(relics)
		C.RUN["relics"] = relics
		var more := 35 * relics.size()
		var shown := []
		for change: Dictionary in [{}, {"armorPierce": 0.5}, {"k": "flak"}]:
			var gun: Dictionary = u["weapons"][0].merged(change, true)
			var row := Yard.weapon_summary(C, ship, gun)
			var plate: int = Hud.gun_spec(R, u, gun)["plate"]
			shown.append(plate)
			check(row["plate"] == plate and row["armor_pierce_pct"] == plate and row["summary_line"].contains("%d%% armor pierce" % plate) == (plate > 0)
				and is_equal_approx(R.hitArmor(u, gun, e), 0.4 * (1.0 - plate / 100.0)), "%s %s: battle, yard and hit all say %d%% (%s)" % [relics, change, plate, row["summary_line"]])
		check(shown == [more, 50 + more, 0] and Hud.gun_spec(R, e, e["weapons"][0])["plate"] == 0, "%s: guns show %s, and an enemy gun none" % [relics, shown])

func _kills() -> void:
	for paid in 2:
		_board(["b_claim"].slice(0, paid))
		e["hp"] = 1.0
		R.fireWeapon(u, 0, e)
		check(R.jt(e.get("dead")) and R.postFireMp(u) == 2 * paid and u["abCd"] == 2 - paid, "%d trophy: a gun kill leaves %s movement and cooldown %s" % [paid, R.postFireMp(u), u["abCd"]])
		var state: Array = R._postFireState(u)
		R.killUnit(R.alive("enemy")[0], u)
		R._restorePostFire(u, state)
		check(R.postFireMp(u) == 4 * paid, "%d trophy: a free shot's kill keeps its movement (%s)" % [paid, R.postFireMp(u)])
	for id in ["b_claim", "b_maw"]:
		_board([id], "reliquary")
		var before := [float(u["mp"]), float(u["hp"])]
		R.killUnit(e, R.makeWing(u, R.launchHexes(u)[0], R.wingKind(u)))
		check([u["mp"] - before[0], u["hp"] - before[1]] == ([2.0, 0.0] if id == "b_claim" else [0.0, 100.0]), id + ": a wing's kill pays the ship that launched it")
	var fed := func(change: Dictionary): _board(["b_maw"]); u.merge(change, true); R.killUnit(e, u); return u["hp"]
	var hulls := [{}, {"hp": 950.0}, {"pyre": true}, {"hp": 0.0}].map(fed)
	check(hulls == [600.0, 1000.0, 500.0, 0.0], "Ninefold Maw: a kill repairs 10%%, never past full, on a burning ship or on a wreck %s" % [hulls])

func _cards() -> void:
	root.size = Vector2i(1920, 1080)
	_launch(4942)
	var ui := VaultUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	var ids := ["coils"] + TROPHY.values()
	C.show_modal("relic", {"opts": ids, "boss": true}, ids.map(func(r): return ["takeRelic", r, 1]))
	for i in 5: await process_frame
	var cards := ui.modal_box.find_children("*", "PanelContainer", true, false).filter(func(c): return c.has_meta("reward_card"))
	check(cards.size() == 7 and cards.map(func(c): return c.has_meta("reward_trim")) == [false, true, true, true, true, true, true], "the vault gilds the six trophies alone")
	for i in cards.size():
		var said := " ".join(cards[i].find_children("*", "Label", true, false).map(func(l): return l.text)).to_lower()
		var words: String = said + (C.relicDesc(ids[i]) + C.relicFlavour(ids[i])).to_lower()
		check((i == 0 or said.contains(UI.FLAGSHIPS[TROPHY.keys()[i - 1]].to_lower() + " flagship")) and not words.contains("relic") and not words.contains("credit"), ids[i] + " card: " + said)
	C.RUN["relics"] = ["coils", "b_maw"]
	var strip: Array = preload("res://ui/campaign/build_strip.gd").groups_of(C)
	check(strip.back()["items"].map(func(x): return x["gilded"]) == [false, true], "the build strip gilds a trophy too")
	ui.free()

func _run() -> void:
	check(api.load_rules() == "" and C.load_tables() == "", "both sealed tables load")
	C.persist_on = false
	C.fixed_clock = true
	R = api.R
	_sources()
	_vault()
	_opening()
	_pierce()
	_friends()
	_readouts()
	_kills()
	await _cards()
	preload("res://render/static_caches.gd").clear_all()
	print("%s: pt10 p33 boss relics (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(mini(fails, 1))
