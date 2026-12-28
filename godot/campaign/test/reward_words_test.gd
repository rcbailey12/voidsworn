# Issue 4480 (4a-2c Words): the full text of every protocol, captain perk and refit says what the rules do.
#   1. Every nonzero effect number stands in the text, in the words that belong to it. Protocol numbers come from
#      derive.gd (what a battle uses), not from the text or the table beside it. A new effect key with no rule here fails.
#   2. No em dash, en dash or true minus sign, and no text past its length cap: the shipyard and fleet print them in full.
#   3. The claims that are not numbers are played on the real rules: what counts as a direct kill, Marked for Death on a
#      wing, the Spore Hatch spare, and Unbreakable with Last stand.
#   godot --headless --path godot --script res://campaign/test/reward_words_test.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Derive := preload("res://rules/derive.gd")

const WORD_CAP := {"protocol": 40, "perk": 17, "refit": 21}
# Steady hand keeps its old words for now: a perk's sentence is copied into every save (captain_data.gd update_trait), so new
# words move the saved campaign results. That is its own later job. Its numbers are not checked here until then.
const LATER := ["steady"]

# effect key: [the words around its number, times, plus]. {n} is the printed number, always a whole one of its own.
const PERCENT := "{n}%"
const RULES := {
	"broadPct": [PERCENT, 100, 0], "stillPct": [PERCENT, 100, 0], "armor": ["{n}% armor", 100, 0], "shPct": [PERCENT, 100, 0],
	"bracePlus": ["blocks (an extra )?{n}(%| percentage points)", 100, 0], "riposte": ["deal {n} damage back", 1, 0],
	"lineGuard": ["{n}% less hull", 100, 0], "lineEv": ["{n} harder to hit", 1, 0], "arcShort": ["{n} hull damage", 1, 0],
	"ionPlus": ["{n}% more damage to shields", 100, 0], "ionLance": ["{n}% more damage to shields", 100, 0],
	"stormRegen": ["{n}% of the (shield )?pool", 100, 0], "regenPct": [PERCENT, 100, 0], "ev": ["\\+{n} evasion", 1, 0],
	"hangar": ["{n} (more )?wings?\\b", 1, 0], "sqPct": ["{n}% (more )?damage", 100, 0], "sqHp": ["{n}% hull", 100, 0],
	"hpPct": ["{n}% (more |maximum )?hull", 100, 0], "feast": ["repairs {n}% hull", 100, 0], "lancePct": [PERCENT, 100, 0],
	"aim": ["(\\+{n} aim|{n} points of accuracy)", 1, 0], "crit": ["{n}(%| percentage points of) critical", 1, 0],
	"critMul": ["deal x{n} ", 1, 1.5], "longAim": ["starts {n} hex(es)? later", 1, 0], "lanceRange": ["lances reach {n} hex further", 1, 0],
	"rearPct": [PERCENT, 100, 0], "speed": ["({n} speed|{n} movement point)", 1, 0], "turns": ["{n} turn allowance", 1, 0],
	"ramPct": ["Rams deal \\+?{n}%", 100, 0], "ramCap": ["take (up to )?{n}% of a ship", 100, 40], "momPct": ["{n}% damage for each hex", 100, 0],
	"burnEv": ["{n} harder to hit", 1, 0], "ramSplash": ["{n}% of the ram damage", 100, 0], "torpPct": ["{n}% (more |torpedo )?damage", 100, 0],
	"torpCd": ["-{n} turn", 1, 0], "igniteCh": ["{n}% chance", 100, 0], "sqIgnite": ["{n}% chance", 100, 0], "broadIgnite": ["{n}% chance", 100, 0],
	"fireDmg": ["{n} a turn", 1, 6], "fireLong": ["for {n} turns", 1, 2], "chainBoom": ["{n} damage to every enemy", 1, 0],
	"huntPct": ["{n}% (more )?damage", 100, 0], "momCrit": ["{n}% critical", 1, 0], "wallPlus": ["extra {n}%", 100, 0],
	"chainSh": ["{n}% weaker", 100, 0], "broodRepair": ["repairs {n}% of its hull", 100, 0], "markLance": ["aims {n} better", 10, 0],
	"spread": ["{n}% of one torpedo", 100, 0], "lastStand": ["{n} hull", 1, 0], "battShots": ["{n} shot", 1, 0], "cdMod": ["{n} round sooner", 1, 0],
	"flakPlus": ["{n} shots", 2, 0], "hullRegenPct": ["{n}% hull", 100, 0], "chaser": ["-{n}% damage", 100, 0], "spill": ["{n}% damage", 100, 0],
	"relayCover": ["{n}% less hull damage", 100, 0], "stillCrit": ["{n}% critical", 1, 0], "sqIon": ["{n}% more damage to shields", 100, 0],
	"ramArc": ["{n} arc hull damage", 1, 0], "breakBoom": ["{n} damage to every enemy", 1, 0], "sqCrit": ["{n}% critical", 1, 0],
	"ramHeal": ["repairs {n}% of its hull", 100, 0], "lanceIgnite": ["{n}% chance", 100, 0], "momIgnite": ["{n}% chance", 100, 0],
}
# On or off effects have no number of their own: the text must name what they switch on.
const SWITCHES := {
	"critSys": "damages a system", "chainFire": "(sets them burning|igniting ships)", "pyre": "stop passive regrowth", "juggBrace": "Brace do so for free after ramming",
	"bastion": "refills the shield pool", "wallBrace": "covers every ship within 1 hex", "broodTithe": "launches 1 free wing", "unbreakable": "Braces for free",
	"stormWard": "ignore ion storm shield drain and aim penalties", "endless": "carry 99 spares", "lanceSure": "hit at 95%", "pyreNova": "within 3 hexes.* halting regrowth",
}

var fails := 0
var passed := 0
var api
var R
var c


func _initialize() -> void:
	GUARD.arm(self, "reward_words_test", 120.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if ok: passed += 1
	else: fails += 1


func _run() -> void:
	api = API.new()
	c = Campaign.new()
	var err: String = api.load_rules() + c.load_tables()
	check(err == "", "both sealed tables load " + err)
	if err == "":
		R = api.R
		_numbers()
		_shape()
		_constants()
		_direct_kills()
		_mark_on_wing()
		_spore_hatch()
		_unbreakable()
	print("reward_words: %d passed, %d failed" % [passed, fails])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- the words against the numbers
func _says(text: String, pattern: String) -> bool:
	return RegEx.create_from_string(pattern).search(text) != null


# A number printed the way a player reads it: 37.5, 1.875, 40. Never part of a longer one.
func _num(v: float) -> String:
	var n := str(snappedf(v, 0.001)).trim_suffix(".0")
	return "(?<![0-9.])" + n.replace(".", "\\.") + "(?!\\.?[0-9])"


# Every effect the text fails to state.
func _unsaid(text: String, fx: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for key: String in fx:
		var v := float(fx[key])
		if v == 0.0: continue
		if SWITCHES.has(key):
			if not _says(text, SWITCHES[key]): out.append(key)
		elif key == "ramGuard":
			if not _says(text, {1.0: "no recoil", 0.5: "recoil halved"}.get(v, _num(v * 100.0) + "% less ram recoil")): out.append(key)
		elif key == "chainSh":
			if not _says(text, RULES[key][0].replace("{n}", _num(roundf(v * 100.0)))): out.append(key)
		elif key == "spareWings" or not RULES.has(key):
			if key != "spareWings": out.append(key + " (no rule in this test)")
		else:
			var rule: Array = RULES[key]
			if not _says(text, rule[0].replace("{n}", _num(v * rule[1] + rule[2]))): out.append(key)
	return out


func _boon_fx(id: String, r: int) -> Dictionary:
	return Derive.boon_fx(id, float(c.RARITY[r]["m"]))


func _numbers() -> void:
	check(c.BOON_D.size() == 56 and c.PERKS.size() == 14 and c.MODULES.size() == 17, "all 56 protocols, 14 perks and 17 refits are read")
	var bad: Array[String] = []
	for id: String in c.BOONS:
		if not c.BOON_D.has(id) or c.BOON_D[id].size() != 4: bad.append(id + " has no four texts"); continue
		for r in 4:
			for key in _unsaid(c.BOON_D[id][r], _boon_fx(id, r)): bad.append("%s[%d] %s" % [id, r, key])
	for row: Array in [["perk", c.PERKS], ["refit", c.MODULES]]:
		for id: String in row[1]:
			if LATER.has(id): continue
			for key in _unsaid(row[1][id]["d"], row[1][id]["fx"]): bad.append("%s %s %s" % [row[0], id, key])
	check(bad.is_empty(), "every live effect number stands in its text " + str(bad))
	# The reader itself: the old rounded texts and a missing switch must fail.
	check(_unsaid("Torpedoes deal +38% damage.", _boon_fx("e_war", 1)) == ["torpPct"] and _unsaid("Lances deal +5% damage.", {"lancePct": 0.525}) == ["lancePct"]
		and _unsaid("Rams deal +50% damage.", {"ramPct": 0.5, "juggBrace": 1.0}) == ["juggBrace"] and _unsaid("+1 speed.", {"speed": 1, "brandNew": 2}).size() == 1,
		"a rounded number, a missing switch and an unknown effect are each caught")


func _shape() -> void:
	var rows: Array = []
	for id: String in c.BOON_D:
		for r in 4: rows.append(["protocol", "%s[%d]" % [id, r], c.BOON_D[id][r]])
	for id: String in c.PERKS: rows.append(["perk", id, c.PERKS[id]["d"]])
	for id: String in c.MODULES: rows.append(["refit", id, c.MODULES[id]["d"]])
	var dashes: Array[String] = []
	var long: Array[String] = []
	for row: Array in rows:
		for code: int in [0x2014, 0x2013, 0x2212]:
			if row[2].contains(String.chr(code)): dashes.append(row[1])
		var words: int = row[2].split(" ", false).size()
		if words > WORD_CAP[row[0]]: long.append("%s %s: %d words" % [row[0], row[1], words])
	check(rows.size() == 255 and dashes.is_empty(), "no long dash or true minus sign in %d texts %s" % [rows.size(), str(dashes)])
	check(long.is_empty(), "every text keeps to 40 words for a protocol, 17 for a perk and 21 for a refit " + str(long))


# Numbers the texts take from the rules around an effect, not from the effect itself.
func _constants() -> void:
	var step := "Every hex still costs %s aim\\." % _num(float(R.TB.RANGE_STEP))
	var ok := true
	for r in 3:
		ok = ok and _says(c.BOON_D["a_long"][r], step)
		for id: String in ["i_brace", "i_wall"]:
			var fx := _boon_fx(id, r)
			var cut: float = 1.0 - R.braceMul({"braced": true, "fx": fx})
			ok = ok and _says(c.BOON_D[id][r], _num(cut * 100.0) + "%( in all| less hull damage)")
		ok = ok and _says(c.BOON_D["r_mom"][r], "up to 4 hexes \\(\\+" + _num(float(_boon_fx("r_mom", r)["momPct"]) * 400.0) + "%\\)")
	ok = ok and _says(c.BOON_D["L_star"][0], "hit at %s%% \\(%s%% against" % [_num(R.HIT_CAP), _num(R.HIT_CAP - 20.0)])
	ok = ok and _says(c.BOON_D["s_ion"][0], _num(float(R.WPN["ion"]["ion"])) + " times") and _says(c.BOON_D["d_ionlance"][0], "from %s to %s times" % [_num(float(R.WPN["ion"]["ion"])), _num(float(R.WPN["ion"]["ion"]) + 1.0)])
	check(ok, "range cost, full Brace cut, Momentum total, sure-shot odds and ion strength match the rules")


# ---------------------------------------------------------------- the claims, played
# A bare open board. Your ships carry the protocols the way a run gives them.
func _battle(fleet: Array, enemies: Array, boons: Array, seed_val := 7, pfac := "sunward", keep_wings := false) -> Array:
	api.new_battle_scenario({"seed": seed_val, "admiral": "vex", "fac_player": pfac, "fleet": fleet, "fac": "meridian", "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1, "boons": boons})
	R.B["terrain"] = {}
	var sides := [[], []]
	for u in R.B["units"]:
		if R.jt(u.get("isSq")):
			if not keep_wings: u["dead"] = true
		else: sides[0 if u["side"] == "player" else 1].append(u)
	return sides


func _own_wings() -> int:
	return R.B["units"].filter(func(u): return R.jt(u.get("isSq")) and u["side"] == "player" and not R.jt(u.get("dead"))).size()


# One enemy dies beside another: by your hand, or on its own turn to a fire or acid you gave it. walled: every hex this
# near your carrier is blocked.
func _kill(boon: String, how: String, walled := 0) -> Dictionary:
	var sides := _battle(["reliquary"], ["h_picket", "h_picket"], [{"id": boon, "r": 0}])
	var you = sides[0][0]
	var dying = sides[1][0]
	var beside = sides[1][1]
	you["q"] = 6; you["r"] = 8
	dying["q"] = 14; dying["r"] = 8; dying["hp"] = 1
	beside["q"] = 15; beside["r"] = 8; beside["maxHp"] = 500; beside["hp"] = 400
	for q in range(6 - walled, 7 + walled):
		for r in range(8 - walled, 9 + walled):
			if walled > 0 and R.hdist(you, {"q": q, "r": r}) <= walled and not (q == 6 and r == 8): R.B["terrain"][R.hkey(q, r)] = "rock"
	var wings := _own_wings()
	if how == "direct":
		R.killUnit(dying, you, false)
	else:
		dying["st"][how] = 2
		R._combat_status(dying, how, R._combat_source(you, you["weapons"][0]))
		R.startSideTurn("enemy")
		R.flush_deferred()
	return {"dead": R.jt(dying.get("dead")), "blast": 400.0 - float(beside["hp"]), "wings": _own_wings() - wings}


func _direct_kills() -> void:
	for row: Array in [["e_chain", "blast", 20.0], ["L_ember", "blast", 60.0], ["h_brood", "wings", 1]]:
		var id: String = row[0]
		var direct := _kill(id, "direct")
		check(direct["dead"] and direct[row[1]] == row[2], "%s: a direct kill pays out (%s)" % [c.BOONS[id]["n"], str(direct)])
		for how: String in ["fire", "acid"]:
			var slow := _kill(id, how)
			check(slow["dead"] and slow["blast"] == 0.0 and slow["wings"] == 0, "%s: a ship that dies to %s gives nothing (%s)" % [c.BOONS[id]["n"], how, str(slow)])
		check(_says(c.BOON_D[id][0], "Ships that die to fire or acid do not"), "%s: the text says so" % c.BOONS[id]["n"])
	check(_kill("h_brood", "direct", 1)["wings"] == 1 and _kill("h_brood", "direct", 2)["wings"] == 0 and _says(c.BOON_D["h_brood"][0], "your nearest carrier with room to launch"),
		"Cradle Harvest: room to launch is a free hex within 2 hexes of the carrier, not only beside it")


# The first lance hit of a round on a wing. hull: how much of it the wing has, so it lives or dies.
func _lance_a_wing(hull: float) -> Dictionary:
	for seed_val in range(1, 40):
		var sides := _battle(["penitent", "penitent"], ["h_picket"], [{"id": "a_mark", "r": 0}], seed_val)
		var gun = sides[0][0]
		var mate = sides[0][1]
		var foe = sides[1][0]
		gun["q"] = 8; gun["r"] = 8; gun["facing"] = 0
		mate["q"] = 8; mate["r"] = 11; mate["facing"] = 0
		foe["q"] = 18; foe["r"] = 8
		var wing = R.makeWing(foe, {"q": 11, "r": 8}, "fighter")
		wing["maxHp"] = 500.0; wing["hp"] = hull
		var lance := -1
		for i in gun["weapons"].size():
			if gun["weapons"][i]["k"] == "lance" and R.canFire(gun, gun["weapons"][i], wing): lance = i; break
		if lance < 0: return {}
		var before: float = R._hitChance_raw(mate, mate["weapons"][lance], wing)
		R.fireWeapon(gun, lance, wing)
		if float(wing["hp"]) >= hull: continue   # a miss: try the next seed
		var mark = R.B["mark"].get("player") if R.B.get("mark") is Dictionary else null
		return {"dead": R.jt(wing.get("dead")), "marked": mark != null and mark["id"] == wing["id"],
			"aim": R._hitChance_raw(mate, mate["weapons"][lance], wing) - before}
	return {}


func _mark_on_wing() -> void:
	var lives := _lance_a_wing(500.0)
	check(lives.get("marked") == true and lives["dead"] == false and is_equal_approx(lives["aim"], 10.0), "Marked for Death: a lance hit on a wing marks it, and a second ship aims 10 better (%s)" % str(lives))
	var dies := _lance_a_wing(1.0)
	check(dies.get("dead") == true and dies["marked"] == true and _says(c.BOON_D["a_mark"][0], "wings included, even if the hit destroys it"),
		"Marked for Death: a hit that destroys the wing still spends the round's mark, and the text says so (%s)" % str(dies))


func _spore_hatch() -> void:
	var got: Array = []
	for boons: Array in [[], [{"id": "h_hatch", "r": 0}], [{"id": "h_hatch", "r": 1}], [{"id": "h_hatch", "r": 2}]]:
		var carrier = _battle(["reliquary"], ["h_picket"], boons, 7, "sunward", true)[0][0]
		got.append([_own_wings(), int(carrier["spare"])])
	var base: Array = got[0]
	for r in 3:
		check(got[r + 1] == [base[0] + 1, base[1] + r + 1] and _says(c.BOON_D["h_hatch"][r], "1 more wing and carry %d more spares?\\." % (r + 1)),
			"Spore Hatch %s: 1 more wing and %d more spare than without it (wings and spares %s)" % [c.RARITY[r]["n"], r + 1, str(got)])


func _unbreakable() -> void:
	for row: Array in [[true, "penitent", "sunward"], [false, "penitent", "sunward"], [false, "i_carrier", "glasswrights"]]:
		var sides := _battle([row[1]], ["h_picket"], [{"id": "L_iron", "r": 3}], 7, row[2])
		var ship = sides[0][0]
		if row[0]: ship["ship"]["cap"]["perks"] = ["laststand"]
		ship["shp"] = 0; R.syncShields(ship)
		R.killUnit(ship, sides[1][0], false)
		var hull: float = roundf(ship["maxHp"] * 0.2) if row[0] else 1.0
		var braces: bool = row[2] != "glasswrights"
		check(not R.jt(ship.get("dead")) and float(ship["hp"]) == hull and R.jt(ship.get("braced")) == braces
			and float(ship["shp"]) == (0.0 if braces else roundf(ship["shMax"] * 0.25)),
			"Unbreakable%s on %s: %s hull, %s" % [" with Last stand" if row[0] else "", row[1], str(ship["hp"]), "Braced" if braces else "25% shields back, since it cannot Brace"])
		R.killUnit(ship, sides[1][0], false)
		check(R.jt(ship.get("dead")), "Unbreakable on %s: only the first killing hit is survived" % row[1])
