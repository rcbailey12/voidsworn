# Issue 4093 (Tech Debt Wave 3A): the HUD read model (ui/battle/hud_model.gd) and the planned-shot forecast
# (rules/battle_api.gd preview_fire_at and forecast_at), run directly on real rules battles with no battle scene.
#   1. hud_model.gd is pure: only static functions and no state, no Callable argument (nothing calls back into the
#      battle), at most 30 read-only inputs (counted from the argument lists of the functions battle.gd calls and
#      TARGET_AIM_KEYS), and no call changes an input, the battle or the random stream (also on live s29, seed 4093).
#   2. Each block's output: the top bar, the Hunter block, the hover readout, the ship card, the H6-B target card (rows,
#      totals, the line, blocked and planned cases), gun marks, RETURNS FIRE and the called-shot pick.
#   3. The forecast: on 12 scenario boards, every player ship's reach states within reach of an enemy (and one in ten
#      beyond), against every enemy and gun, give the same range, arc and blocker verdict, shield side and rear arc as the
#      battle scene's old sums (copied below as the oracle). Legal, blocked, out-of-arc, out-of-range, zero-range, rear,
#      spent and alternate-target cases must all be seen, and no forecast may change the battle or the random stream.
#   godot --headless --path godot --script res://ui/battle/test/hud_model_4093_test.gd
extends SceneTree

const API := preload("res://rules/battle_api.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")
const ShipSections := preload("res://ui/battle/ship_section_state.gd")
const BATTLE_CALLS := ["class_label", "target_defenses", "battle_info", "hunter_info", "best_hit", "no_shot_tag",
	"hover_info", "ship_card_info", "target_info", "called_info"]
const SCENARIOS := ["s1", "s2", "s3", "s5", "s8", "s10", "s12", "s17", "s23", "s29", "s33", "s40"]

var fails := 0
var api
var R
var TBL: Dictionary


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, what: String) -> bool:
	if not ok:
		fails += 1
		printerr("FAIL: " + what)
	return ok


# the battle, the run and the random stream as text, to prove a call left them as they were
func _state() -> String:
	return var_to_str([R.B, R.RUN, R.rng.rng_s, api.version, api.phase, R.not_ported])


func _vu() -> Dictionary:
	var out := {}
	for u in api.view()["units"]:
		out[str(u["id"])] = u
	return out


func _run() -> void:
	api = API.new()
	var err: String = api.load_rules()
	if not check(err == "", "rules load: " + err):
		quit(1)
		return
	_purity()
	_blocks()
	_faction_tips()
	_regen_cue_lock()
	_hunter_live()
	_forecast()
	print("hud model 4093: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- 1. pure, and how many inputs it needs

func _purity() -> void:
	var script: GDScript = HudModel
	var statics := 0
	var args := {}
	for m in script.get_script_method_list():
		var static_fn := (int(m["flags"]) & METHOD_FLAG_STATIC) != 0
		check(static_fn, "hud_model.gd %s is static (the model keeps no instance)" % m["name"])
		statics += 1 if static_fn else 0
		if str(m["name"]) in BATTLE_CALLS:
			for a in m["args"]:
				args[str(a["name"])] = true
		# issue 4093 review: no callbacks, so calling the model can never run battle code (crest_of once wrote battle._crests)
		for a in m["args"]:
			check(int(a["type"]) != TYPE_CALLABLE, "hud_model.gd %s takes no Callable (%s)" % [m["name"], a["name"]])
		if str(m["name"]) == "hunter_info":
			var crest_arg: Dictionary = m["args"][2] if m["args"].size() > 2 else {}
			check(str(crest_arg.get("name", "")) == "crest" and str(crest_arg.get("class_name", "")) == "Texture2D",
				"hunter_info takes the crest as a plain Texture2D value: " + str(crest_arg))
	var vars := 0
	for p in script.get_script_property_list():
		if int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			vars += 1
	check(vars == 0, "hud_model.gd keeps no state (%d script variables)" % vars)
	for fn in BATTLE_CALLS:
		check(script.has_method(fn) or _has_static(script, fn), "hud_model.gd has %s" % fn)
	args.erase("aim")
	for k in HudModel.TARGET_AIM_KEYS:
		args[str(k)] = true
	var names: Array = args.keys()
	names.sort()
	print("coupling: %d read-only input names (%s), %d static functions, %d script variables" % [names.size(), " ".join(PackedStringArray(names)), statics, vars])
	check(names.size() <= 30, "the read model needs at most 30 read-only inputs (has %d)" % names.size())


func _has_static(script: GDScript, fn: String) -> bool:
	for m in script.get_script_method_list():
		if str(m["name"]) == fn:
			return true
	return false


# ---------------------------------------------------------------- 2. what each block shows

func _faction_tips() -> void:
	var saved = R.B
	var hub := {"side": "enemy", "anchor": true, "fac": "meridian"}
	var escort := {"side": "enemy", "fac": "meridian"}
	R.B = {"syncMark": {}, "units": [hub, escort], "legion": {"enemy": {"used": 0, "max": 1}}}
	check(HudModel.faction_tip(escort, R) == "Break sync by destroying their hub", "Meridian advice with a live hub")
	hub.dead = true
	check(HudModel.faction_tip(escort, R).is_empty(), "no stale sync advice after hub loss")
	var ship := {"side": "enemy", "fac": "eclipse", "t": {"reanimate": true}}
	check(HudModel.faction_tip(ship, R) == "If destroyed, may return next round", "eligible Eclipse ship")
	ship.flagship = true
	check(HudModel.faction_tip(ship, R) == "Flagships stay down", "Eclipse flagship cannot rise")
	ship.flagship = false
	R.B.legion.enemy.used = 1
	check(HudModel.faction_tip(ship, R).is_empty(), "no revival forecast when the reserve is spent")
	R.B = saved


# Issue 5151: regenLock stops next round's passive hull repair (rules.gd:1505), so regen_cue must drop +N/rd
# and its repair tip while keeping Eclipse RISES intact and leaving non-regen, dead, pyre and squadron hulls quiet.
func _regen_cue_lock() -> void:
	var saved = R.B
	R.B = {"units": [], "legion": {"enemy": {"used": 0, "max": 1}}}
	var cho := {"id": "e_cho", "side": "enemy", "fac": "chorus", "hullRegen": 4}
	var ecl := {"id": "e_ecl", "side": "enemy", "fac": "eclipse", "hullRegen": 3, "t": {"reanimate": true}}
	var c: Dictionary = HudModel.regen_cue(R, cho, {"id": "e_cho"})
	check(int(c["hull_regen"]) == 4 and not bool(c["reassembly"]) and not bool(c["regen_locked"])
		and str(c["tag"]) == "+4/rd" and str(c["tip"]).contains("restores 4 hull"), "unlocked Chorus regen: " + str(c))
	c = HudModel.regen_cue(R, ecl, {"id": "e_ecl"})
	check(int(c["hull_regen"]) == 3 and bool(c["reassembly"]) and not bool(c["regen_locked"])
		and str(c["tag"]) == "+3/rd · RISES" and str(c["tip"]).contains("restores 3 hull")
		and str(c["tip"]).contains("Eclipse reassembly"), "unlocked Eclipse regen + rises: " + str(c))
	for pair: Array in [[cho.merged({"regenLock": 1}, true), {"id": "e_cho"}], [cho, {"id": "e_cho", "regenLock": true}]]:
		var frozen := var_to_str(pair)
		var u_dict: Dictionary = pair[1]
		c = HudModel.regen_cue(R, pair[0], u_dict)
		check(var_to_str(pair) == frozen and int(c["hull_regen"]) == 0 and not bool(c["reassembly"])
			and bool(c["regen_locked"]) and str(c["tag"]) == "" and str(c["tip"]) == "",
			"locked Chorus suppresses +N/rd promise: " + str(c))
	for pair: Array in [[ecl.merged({"regenLock": 1}, true), {"id": "e_ecl"}], [ecl, {"id": "e_ecl", "regenLock": true}]]:
		var u_dict: Dictionary = pair[1]
		for rules_ref in [R, null]:
			c = HudModel.regen_cue(rules_ref, pair[0], u_dict)
			check(int(c["hull_regen"]) == 0 and bool(c["reassembly"]) and bool(c["regen_locked"])
				and str(c["tag"]) == "RISES" and not str(c["tip"]).contains("restores")
				and str(c["tip"]).contains("Eclipse reassembly"), "locked Eclipse keeps RISES: " + str(c))
	R.B["legion"]["enemy"]["used"] = 1
	c = HudModel.regen_cue(R, ecl.merged({"regenLock": 1}, true), {"id": "e_ecl"})
	check(int(c["hull_regen"]) == 0 and not bool(c["reassembly"]) and bool(c["regen_locked"])
		and str(c["tag"]) == "" and str(c["tip"]) == "", "locked Eclipse with spent reserve emits empty cue: " + str(c))
	var plain := {"id": "e_mer", "side": "enemy", "fac": "meridian", "hullRegen": 0, "regenLock": 1}
	c = HudModel.regen_cue(R, plain, {"id": "e_mer", "regenLock": true})
	check(int(c["hull_regen"]) == 0 and not bool(c["reassembly"]) and not bool(c["regen_locked"])
		and str(c["tag"]) == "" and str(c["tip"]) == "", "locked non-regen hull emits empty cue: " + str(c))
	for guard: String in ["dead", "pyre", "isSq"]:
		for lock_val in [null, 1]:
			var guard_ru := cho.merged({"regenLock": lock_val}, true)
			guard_ru[guard] = true
			c = HudModel.regen_cue(R, guard_ru, {"id": "e_cho", "regenLock": lock_val != null})
			check(int(c["hull_regen"]) == 0 and not bool(c["reassembly"]) and not bool(c["regen_locked"])
				and str(c["tag"]) == "" and str(c["tip"]) == "", "%s guard keeps empty cue: %s" % [guard, str(c)])
	c = HudModel.regen_cue(R, ecl.merged({"dead": true, "regenLock": 1}, true), {"id": "e_ecl", "rising": 2})
	check(int(c["hull_regen"]) == 0 and bool(c["reassembly"]) and not bool(c["regen_locked"])
		and str(c["tag"]) == "RISES", "dead rising Eclipse keeps RISES: " + str(c))
	R.B = saved


func _blocks() -> void:
	api.new_battle_scenario("s1", 4093)
	R = api.R
	TBL = R.TB
	R.B["terrain"].clear()
	var me: Dictionary = R.alive("player")[0]
	var foe: Dictionary = R.alive("enemy")[0]
	me.merge({"q": 2, "r": 6, "facing": 0}, true)
	foe.merge({"q": 4, "r": 6, "facing": 3}, true)
	var VU := _vu()
	var before := _state()

	# small words
	check(HudModel.class_label(TBL, "Battle-barge") == "Claimship" and HudModel.class_label(TBL, "Cruiser") == "Cruiser", "class_label reads CLS_NAME, else keeps the class")
	check(HudModel.target_defenses({"armor": 0.25, "ev": 10, "evBuff": 5}, R).text == "Armor 25%, evasion 15", "target_defenses adds the evasion buff")
	var stripped := {"armor": 0.20, "shredded": 0.05, "m3Strip": 0.04, "ev": 40, "evBuff": 12,
		"riderEvDown": {"r": R.B["round"], "n": 7}}
	check(HudModel.target_defenses(stripped, R).text == "Armor 20% -> 11%, evasion 38",
		"Strip armor, cap evasion, then apply the current rider")
	var saved_status: Dictionary = me.st
	me.st = saved_status.duplicate()
	me.st.merge({"fire": 2, "fireDmg": 0}, true)
	var burn := HudModel.fire_note(_vu()[me.id])
	check(burn == "On fire: 6 hull damage each turn for 2 turns.",
		"Fire with no override uses the live fallback: " + burn)
	me.st.merge({"fire": 1, "fireDmg": 9.0}, true)
	burn = HudModel.fire_note(_vu()[me.id])
	check(burn == "On fire: 9 hull damage each turn for 1 turn.",
		"Fire shows boosted damage and remaining turns: " + burn)
	me.st = saved_status
	var parts: Array[Dictionary] = [{"label": "Prow", "lost": true}, {"cell": "MID", "fraction": 0.5, "hp": 10.4, "max": 20}, {"label": "eng", "fraction": 1.0}]
	check(HudModel.section_damage_summary(parts) == "PROW BROKEN · MID 10/20", "section_damage_summary: " + HudModel.section_damage_summary(parts))
	check(HudModel.best_hit([0, 1], {0: {"hit": 40}, 1: {"hit": 65}}) == 65 and HudModel.best_hit([], {}) == -1 and HudModel.best_hit([2], {0: {"hit": 40}}) == -1, "best_hit takes the best shown gun, -1 for none")
	var tags := {"Every gun has already fired or is reloading.": "NOT READY", "This ship is braced and can't fire.": "NOT READY",
		"Blocked by the marked asteroid.": "NO LOS", "Line of sight is blocked.": "NO LOS", "No ready gun can reach it.": "OUT OF RANGE",
		"Out of arc": "OUT OF ARC", "No ready gun points at it. Turn the ship (Q/E) or move.": "NO SHOT", "": "NO SHOT"}
	for reason in tags:
		check(HudModel.no_shot_tag(reason) == tags[reason], "no_shot_tag(%s) is %s, not %s" % [reason, tags[reason], HudModel.no_shot_tag(reason)])

	# the top bar
	var fac := str(foe["fac"])
	var run0 = R.RUN
	R.RUN = null
	var units: Array = api.view()["units"]
	var info: Dictionary = HudModel.battle_info(R, units, TBL, fac)
	var foes := units.filter(func(u): return u["side"] == "enemy" and not u["dead"] and not u["squadron"]).size()
	check(info == {"foe_name": str(TBL["FACTIONS"][fac]["n"]), "foe_ships": foes, "heat": -1, "heat_tip": ""}, "battle_info without a run: " + str(info))
	R.RUN = {"heat": ["h_flag", "h_hunted", "nope"]}
	info = HudModel.battle_info(R, units, TBL, fac)
	var heat := int(TBL["HEAT"]["h_flag"]["w"]) + int(TBL["HEAT"]["h_hunted"]["w"])
	check(info["heat"] == heat and str(info["heat_tip"]).begins_with("Threat %d of 9:" % heat) and str(info["heat_tip"]).contains(str(TBL["HEAT"]["h_flag"]["n"])), "battle_info sums the run's Heat: " + str(info))
	R.RUN = run0

	# the Hunter block (the crest is a plain value battle.gd loads first)
	var tex := ImageTexture.new()
	check(HudModel.hunter_info(R, TBL, tex).is_empty(), "no Hunter, no block")
	var keep_foe: Dictionary = foe.duplicate(true)
	var keep_b := {}
	for k in ["hunter", "hunterFlee"]:
		if R.B.has(k):
			keep_b[k] = R.B[k]
	R.B["hunter"] = {"title": "Warlord", "name": "Krask", "fac": "hullbreakers", "adapt": ["shields", "riches", "nope"], "weak": ["flank", "ion"], "revealed": ["flank", "torp"]}
	R.B["hunterFlee"] = {"hull": 0.3, "shields": true}
	foe["hunterFlag"] = true
	foe["t"] = {"n": "Iron Maw"}
	var hstate := _state()
	var hunter: Dictionary = HudModel.hunter_info(R, TBL, tex)
	check(_state() == hstate, "hunter_info changes nothing")
	var FA: Dictionary = TBL["HUNTER_ADAPT_FAC"]["hullbreakers"]
	var W = API.hunter_entry(TBL["HUNTER_WEAK"], "flank", "hullbreakers")
	check(hunter["name"] == "Warlord Krask" and hunter["ship"] == "Iron Maw" and hunter["flee"] == "flees below 30% hull with shields down" and hunter["state"] == "", "the Hunter's name, ship and flee line: " + str(hunter))
	check(hunter["adapted"] == [[str(FA["shields"]), str(TBL["HUNTER_ADAPT"]["shields"]["d"]), str(TBL["HUNTER_ADAPT"]["shields"]["why"])], [str(FA["special"]["n"]), str(FA["special"]["d"]), str(FA["special"].get("why", ""))]], "the adaptations take the faction's names and its special: " + str(hunter["adapted"]))
	check(hunter["weak"] == [[str(W["n"]), str(W["d"])]], "only revealed real weaknesses show: " + str(hunter["weak"]))
	check(is_same(hunter["tex"], tex), "the crest is the plain value battle.gd hands in, returned as is")
	foe.erase("t")
	foe["dead"] = true
	foe["fled"] = true
	hunter = HudModel.hunter_info(R, TBL, tex)
	check(hunter["ship"] == HudModel.class_label(TBL, foe["cls"]) and hunter["state"] == "fled", "a flagship with no name reads its class, and a fled one says so")
	foe.clear()
	foe.merge(keep_foe)
	for k in ["hunter", "hunterFlee"]:
		if keep_b.has(k):
			R.B[k] = keep_b[k]
		else:
			R.B.erase(k)
	check(_state() == before, "the Hunter fixture is gone again")

	# the hover readout and the ship card
	var su: Dictionary = VU[str(me["id"])]
	var tu: Dictionary = VU[str(foe["id"])]
	var d := {"hp": 7.0, "sh": tu["sh"], "shp": 3.0}
	var hv: Dictionary = HudModel.hover_info(str(foe["id"]), tu, d, 55, "", "Aim")
	check(hv == {"id": str(foe["id"]), "name": str(tu["name"]), "side": "enemy", "hunter": false, "hp": 7.0, "maxHp": float(tu["maxHp"]), "shp": 3.0,
		"shMax": float(tu["shMax"]), "best_hit": 55, "no_shot": "", "verb": "Aim"}, "hover_info: " + str(hv))
	var ru = api.unit(str(me["id"]))
	var sparts := ShipSections.read(su)
	var frozen := var_to_str([su, sparts])
	var card: Dictionary = HudModel.ship_card_info(str(me["id"]), su, ru, {"hp": su["hp"], "sh": su["sh"]}, "CODE", sparts, TBL, R)
	check(var_to_str([su, sparts]) == frozen, "ship_card_info writes to no input")
	check(card["side"] == "player" and card["cls"] == HudModel.class_label(TBL, su["cls"]) and card["code"] == "CODE" and card["arm"] == int(round(float(ru.get("armor", 0)) * 100.0))
		and card["defenses"] == HudModel.target_defenses(ru, R).text and card["damage_summary"] == HudModel.section_damage_summary(sparts) and card["weapon_odds"] == [] and card["can_call"] == false, "ship_card_info: " + str(card))

	# the H6-B target card, from where the ship stands
	var foe_r = api.unit(str(foe["id"]))
	var guns: Array = []
	for i in ru["weapons"].size():
		if ru["weapons"][i]["k"] != "flak" and R.canFire(ru, ru["weapons"][i], foe_r):
			guns.append(i)
	if not check(not guns.is_empty(), "the fixture has a gun that bears"):
		return
	var volley: Dictionary = R.previewVolley(ru, guns, foe_r, null, [])
	var aim := _aim(str(foe["id"]), su, tu, ru, foe_r, guns, null, volley)
	frozen = var_to_str(aim)
	var card_t: Dictionary = HudModel.target_info(R, TBL, aim)
	check(var_to_str(aim) == frozen, "target_info writes to no input")
	for i in guns:
		var item: Dictionary = volley[i]
		var trace: Dictionary = item.damage_trace
		var total := int(trace.base)
		for delta in trace.amounts.values(): total += int(delta)
		check(trace.amounts.size() <= 2 and total == roundi(item.dmgMult), "gun %d reconciles before absorption" % i)
	var example := {"dmgMult": 24, "damage_trace": {"base": 16, "amounts": {"rear": 4, "skill": 4}}}
	check(HudModel.damage_equation(example) == "DMG 24 = 16 +4 rear +4 skill", "two damage contributors")
	example.dmgMult = 25
	check(HudModel.damage_equation(example).is_empty(), "omit mismatched trace")
	check(HudModel.shield_status({"shp": 0, "regenLock": 1}) == "NO RECHARGE", "ion lock at zero pool")
	check(HudModel.shield_status({"shp": 0, "regenLock": 1, "st": {"shieldOff": 999}}) == "GEN LOST", "lost generator outranks lock")
	check(HudModel.shield_status({"shp": 0}) == "", "depletion alone is not a lock")
	var sections := HudModel.section_names({"weapons": [{"arc": "T"}], "shMax": 0})
	check(sections.prow == "Prow" and sections.mid == "Midship" and sections.eng.contains("turns"), "only fitted section systems")
	sections = HudModel.section_names({"weapons": [{"arc": "F"}, {"arc": "P"}], "shMax": 9})
	check(sections.values() == ["Prow (fore guns)", "Midship (flanks and shields)", "Engines (speed, turns, evasion)"], "section names are plain ASCII words: " + str(sections))
	var es := 0.0
	var eh := 0.0
	var best := -1
	var lo := 101
	for i in guns:
		es += float(volley[i]["shield"])
		eh += float(volley[i]["hull"])
		best = maxi(best, int(volley[i]["hit"]))
		lo = mini(lo, int(volley[i]["hit"]))
	check(card_t["exp_shields"] == int(round(es)) and card_t["exp_hull"] == int(round(eh)) and card_t["bearing"] == guns.size() and card_t["hit"] == best and card_t["hit_lo"] == lo,
		"the card's totals and odds match the volley preview: " + str([card_t["exp_shields"], card_t["exp_hull"], card_t["hit"], card_t["hit_lo"]]))
	check((card_t["weapon_odds"] as Array).size() == (su["weapons"] as Array).size(), "with nothing armed every gun has a row")
	for row in card_t["weapon_odds"]:
		var i := int(row["i"])
		if i in guns:
			check(row["ready_fire"] and row["hit"] == int(volley[i]["hit"]) and row["why"] == str(R.hitWhyText(ru, ru["weapons"][i], foe_r, float(int(volley[i]["hit"])))), "gun %d's row reads its own odds and why" % i)
			check(row["best"] == (i == card_t["gun_index"]) and row["kind"] == str(su["weapons"][i]["kind"]), "only the best gun is marked best, and each row knows its weapon's kind")
		else:
			check(not row["ready_fire"] and str(row["reason"]) != "", "gun %d says why it cannot fire: %s" % [i, row["reason"]])
	var who := "Both guns in arc" if guns.size() == 2 else ("%d guns in arc" % guns.size() if guns.size() > 2 else "The gun in arc")
	check(str(card_t["line"]).begins_with(who + ": about %d damage" % (int(round(es)) + int(round(eh)))), "the card's line: " + str(card_t["line"]))
	check(card_t["defenses"] == HudModel.target_defenses(foe_r, R).text and card_t["returns"] == HudModel.returns_fire(R, foe_r, ru, null, tu) and card_t["called"] == {} and card_t["code"] == "CODE", "the card's defenses, RETURNS FIRE and pick")
	check(card_t["quad"] == int(volley[card_t["gun_index"]].get("quad", -1)), "the struck side is the best gun's")

	# armed: the shown volley plus the armed gun, sorted; a gun aimed at another target from a planned hex says so
	var stand := {"q": ru["q"], "r": ru["r"], "f": ru["facing"], "cost": 0, "path": []}
	var other := -1
	for i in ru["weapons"].size():
		if not (i in guns) and ru["weapons"][i]["k"] != "flak" and R.weaponReady(ru["weapons"][i]):
			other = i
	aim = _aim(str(foe["id"]), su, tu, ru, foe_r, [guns[0]], stand, R.previewVolley(R.stateView(ru, stand), [guns[0]], foe_r, null, []))
	aim["armed"] = guns[0]
	aim["planned"] = true
	if other >= 0:
		aim["aimed"] = [other]
	card_t = HudModel.target_info(R, TBL, aim)
	check((card_t["weapon_odds"] as Array).map(func(r): return r["i"]) == [guns[0]], "armed, only the shown volley and the armed gun get rows")
	check(card_t["planned"] and str(card_t["line"]).contains(" from the planned hex"), "a planned move says the odds are from the planned hex: " + str(card_t["line"]))
	if other >= 0:
		aim["guns"] = []
		aim["armed"] = other
		aim["blocked"] = {"any": false, "reason": "Guns in arc are aimed elsewhere.", "text": "Line of sight is blocked."}
		card_t = HudModel.target_info(R, TBL, aim)
		check(card_t["weapon_odds"][0]["reason"] == "Aimed elsewhere", "a gun aimed at another target from the planned hex says so: " + str(card_t["weapon_odds"]))

	# no gun bears: the line takes battle.gd's blocker words; los_text the blocker text only when something blocks
	aim = _aim(str(foe["id"]), su, tu, ru, foe_r, [], null, {})
	aim["blocked"] = {"any": true, "reason": "Blocked by test.", "text": "Blocked by the marked asteroid."}
	card_t = HudModel.target_info(R, TBL, aim)
	check(card_t["line"] == "[color=#a7b09d]0 damage. Blocked by test.[/color]" and card_t["los_blocked"] and card_t["los_text"] == "Blocked by the marked asteroid." and card_t["bearing"] == 0 and card_t["hit"] == -1,
		"a blocked shot: " + str([card_t["line"], card_t["los_blocked"], card_t["los_text"]]))
	aim["blocked"] = {"any": false, "reason": "Braced. This ship cannot fire.", "text": "Line of sight is blocked."}
	card_t = HudModel.target_info(R, TBL, aim)
	check(not card_t["los_blocked"] and card_t["los_text"] == "Braced. This ship cannot fire.", "nothing blocks: los_text keeps the reason")
	aim["burn_line"] = "2-hex burn: 1 of 2 guns"
	aim["guns"] = guns
	aim["volley"] = volley
	aim["fire"] = {"verb": "Fire", "tip": "x"}
	aim["burning"] = true
	card_t = HudModel.target_info(R, TBL, aim)
	check(card_t["line"] == "In reach after a 2-hex burn: 1 of 2 guns." and card_t["can_call"] == false and card_t["fire"] == {"verb": "Fire", "tip": "x"}, "an attack-move's line and no called shot while burning")

	# gun marks, RETURNS FIRE and the called shot
	var rw: Dictionary = ru["weapons"][guns[0]]
	var shp0 = foe_r.get("shp")
	foe_r["shp"] = 0
	var gm: Dictionary = HudModel.gun_marks(R, ru, rw, foe_r, true)
	check(gm["sh"] == &"full" and gm["sh_tip"] == "no shield is up" and str(gm["arm_tip"]).ends_with(" (halved from the rear)") and gm["arm"] in [&"full", &"part", &"stop"], "gun marks with no shield, from the rear: " + str(gm))
	if shp0 == null:
		foe_r.erase("shp")
	else:
		foe_r["shp"] = shp0
	var rf: Dictionary = HudModel.returns_fire(R, foe_r, ru, null, tu)
	if not rf.is_empty():
		check(int(rf["guns"]) >= 1 and str(rf["gun"]) == str(tu["weapons"][int(rf["wi"])]["name"]) and int(rf["hit"]) >= 0, "RETURNS FIRE names the target's own best gun: " + str(rf))
	var dead0 = foe_r["dead"]
	foe_r["dead"] = true
	check(HudModel.returns_fire(R, foe_r, ru, null, tu).is_empty(), "a dead target returns no fire")
	foe_r["dead"] = dead0
	var called: Dictionary = HudModel.called_info(R, foe_r, "mid")
	if foe_r.get("sec") is Dictionary and not R.jt(foe_r.get("isSq")):
		check(called["sec"] == "mid" and called["aim"] == int(R.calledAim()) and called["crit"] == R.calledCrit() and (called["secs"] as Array).map(func(s): return s["name"]) == ["PROW", "MID", "ENG"], "the called-shot pick: " + str(called))
		for s in called["secs"]:
			check(s["ok"] == R.calledOk(foe_r, s["id"]), "section %s callable as the rules say" % s["id"])
	check(HudModel.called_info(R, {"isSq": true, "sec": {}}, "") == {} and HudModel.called_info(R, null, "") == {}, "strike craft and a missing target have no pick")
	# Issue 5085 (F01C): ship flak intercepts rockets, never ordinary torpedoes.
	var ord_torp: Dictionary = R.mkWeapon("torp", "F", {})
	var rocket_salvo: Dictionary = R.mkWeapon("torp", "F", {})
	rocket_salvo["rockets"] = 1
	check(not HudModel.gun_spec(R, ru, ord_torp)["stop"], "ordinary torpedo has stop == false")
	check(HudModel.gun_spec(R, ru, rocket_salvo)["stop"], "rockets have stop == true")
	# Issue 5151: ship_card_info and target_info honor regenLock without promising +N/rd.
	var reg_me: Dictionary = (ru as Dictionary).merged({"hullRegen": 3}, true)
	var reg_foe: Dictionary = (foe_r as Dictionary).merged({"hullRegen": 3}, true)
	var unlocked_p: Dictionary = HudModel.ship_card_info(str(me["id"]), su, reg_me, {"hp": su["hp"], "sh": su["sh"]}, "CODE", sparts, TBL, R)
	var locked_p: Dictionary = HudModel.ship_card_info(str(me["id"]), su, reg_me.merged({"regenLock": 1}, true), {"hp": su["hp"], "sh": su["sh"]}, "CODE", sparts, TBL, R)
	var unlocked_e: Dictionary = HudModel.target_info(R, TBL, _aim(str(foe["id"]), su, tu, ru, reg_foe, guns, null, volley))
	var locked_e: Dictionary = HudModel.target_info(R, TBL, _aim(str(foe["id"]), su, tu, ru, reg_foe.merged({"regenLock": 1}, true), guns, null, volley))
	check(int(unlocked_p["hull_regen"]) == 3 and str(unlocked_p["regen_tag"]) == "+3/rd"
		and int(locked_p["hull_regen"]) == 0 and bool(locked_p["regen_locked"]) and str(locked_p["regen_tag"]) == "" and str(locked_p["regen_tip"]) == "",
		"ship_card_info honors regenLock: %s vs %s" % [str(unlocked_p["regen_tag"]), str(locked_p["regen_tag"])])
	check(int(unlocked_e["hull_regen"]) == 3 and str(unlocked_e["regen_tag"]) == "+3/rd"
		and int(locked_e["hull_regen"]) == 0 and bool(locked_e["regen_locked"]) and str(locked_e["regen_tag"]) == "" and str(locked_e["regen_tip"]) == "",
		"target_info honors regenLock: %s vs %s" % [str(unlocked_e["regen_tag"]), str(locked_e["regen_tag"])])
	check(_state() == before, "no read model call changed the battle, the run or the random stream")


func _aim(tid: String, su: Dictionary, tu: Dictionary, ru, foe, guns: Array, shot, volley: Dictionary) -> Dictionary:
	return {"id": tid, "su": su, "u": tu, "ru": ru, "foe": foe, "d": {"hp": tu["hp"], "sh": tu["sh"]}, "code": "CODE", "guns": guns,
		"shot": shot, "volley": volley, "armed": -1, "aimed": [], "planned": false, "burn_line": "", "blocked": {},
		"parts": ShipSections.read(tu), "fire": {}, "burning": false, "called": {}}


# issue 4093 review: on a second live rules battle (s29, seed 4093) the Hunter block takes the crest as a plain value and
# leaves the battle, the run, the random stream and the crest it was handed exactly as they were
func _hunter_live() -> void:
	api.new_battle_scenario("s29", 4093)
	R = api.R
	TBL = R.TB
	var flag: Dictionary = R.alive("enemy")[0]
	var fac := str(flag["fac"])
	R.B["hunter"] = {"title": "Warlord", "name": "Krask", "fac": fac, "adapt": [], "weak": ["flank"], "revealed": ["flank"]}
	flag["hunterFlag"] = true
	var tex := PlaceholderTexture2D.new()
	tex.size = Vector2(4, 4)
	var tex_before := var_to_str(tex)
	var st := _state()
	var h: Dictionary = HudModel.hunter_info(R, TBL, tex)
	check(_state() == st, "s29 seed 4093: hunter_info leaves the battle, the run and the random stream untouched")
	check(is_same(h.get("tex"), tex) and var_to_str(tex) == tex_before, "s29 seed 4093: the crest is the value handed in, returned as is and unchanged")
	check(str(h.get("name", "")) == "Warlord Krask" and str(h.get("ship", "")) != "", "s29 seed 4093: the Hunter block is filled: " + str(h))
	var bare: Dictionary = HudModel.hunter_info(R, TBL)
	check(bare.get("tex") == null and _state() == st, "s29 seed 4093: no crest value, no crest, still no change")


# ---------------------------------------------------------------- 3. the planned-shot forecast

# The battle scene's planned-shot sums before issue 4093 (battle.gd _attack_tip, the gun rows from the ghost), kept here
# as the oracle: [verdict, range, quad, rear, blockers].
func _old(ru, tu, tv: Dictionary, w: Dictionary, st: Dictionary) -> Array:
	var gsrc = R.stateView(ru, st)
	var blockers: Array = api.line_blockers(gsrc, tv)
	var d: float = R.hdist(gsrc, tu)
	var verdict := ""
	if d < 1 or d > float(w["r"]):
		verdict = "range"
	elif not (R.inArc(gsrc, tu, w["arc"]) or R.chaserArc(gsrc, w, tu)):
		verdict = "arc"
	elif not blockers.is_empty():
		verdict = "blocked"
	var quad := int(R.shieldQuad(tu, gsrc))
	return [verdict, int(d), quad, bool(R.treeIsRear(gsrc, tu, quad)), blockers]


func _forecast() -> void:
	var seen := {"": 0, "range": 0, "arc": 0, "blocked": 0, "rear": 0, "zero": 0, "spent": 0, "alternate": 0}
	var cases := 0
	var bad: Array = []
	for sc in SCENARIOS:
		api.new_battle_scenario(sc, 4093)
		R = api.R
		# Set one controlled obstruction as well as sampling natural cover.
		# The open deployment lanes no longer guarantee a blocked shot in range.
		if sc == "s1":
			var gunner = R.caps("player")[0]
			var foe = R.caps("enemy")[0]
			gunner.merge({"q": 6, "r": 11, "facing": 0}, true)
			foe.merge({"q": 10, "r": 11, "facing": 3}, true)
			R.B.terrain[R.hkey(9, 11)] = "rock"
		var VU := _vu()
		var plan: Array = []   # [ship, gun, target, state]
		for u in R.alive("player"):
			if R.jt(u.get("isSq")):
				continue
			var reach_r := 0.0
			for w in u["weapons"]:
				reach_r = maxf(reach_r, float(w["r"]))
			var states: Array = api.reach(str(u["id"]))
			for si in states.size():
				for t in R.alive("enemy"):
					# every planned hex near enough to matter, and one in ten of the far ones (they are all out of range)
					if R.hdist({"q": states[si].q, "r": states[si].r}, t) > reach_r + 2.0 and si % 10 != 0:
						continue
					for wi in u["weapons"].size():
						if u["weapons"][wi]["k"] != "flak":
							plan.append([str(u["id"]), wi, str(t["id"]), states[si]])
		# the new forecasts first, inside one no-change window, then the oracle
		var before := _state()
		var got: Array = []
		for p in plan:
			got.append([api.preview_fire_at(p[0], p[1], p[2], p[3]), api.forecast_at(p[0], p[2], p[3])])
		check(_state() == before, "%s: %d forecasts changed nothing and drew no random number" % [sc, plan.size()])
		var by_gun := {}
		for k in plan.size():
			var p: Array = plan[k]
			var ru = api.unit(p[0])
			var tu = api.unit(p[2])
			var old := _old(ru, tu, VU[p[2]], ru["weapons"][p[1]], p[3])
			var pf: Dictionary = got[k][0]
			var fc: Dictionary = got[k][1]
			cases += 1
			if str(pf["reject"]) != old[0] or int(pf["range"]) != old[1] or int(fc["quad"]) != old[2] or bool(fc["rear"]) != old[3] or fc["blockers"] != old[4] \
					or int(pf["quad"]) != old[2] or bool(pf["rear"]) != old[3] or bool(pf["blocked"]) != not (old[4] as Array).is_empty():
				if bad.size() < 6:
					bad.append("%s %s gun %d at %s from %s: new %s / %s, old %s" % [sc, p[0], p[1], p[2], str([p[3].q, p[3].r, p[3].f]), str([pf["reject"], pf["range"], fc["quad"], fc["rear"]]), str(fc["blockers"]), str(old)])
			seen[str(pf["reject"])] += 1
			if bool(fc["rear"]):
				seen["rear"] += 1
			var key := "%s|%d|%s" % [p[0], p[1], var_to_str([p[3].q, p[3].r, p[3].f])]
			if by_gun.has(key) and by_gun[key] != str(pf["reject"]):
				seen["alternate"] += 1
			by_gun[key] = str(pf["reject"])
		_edge_cases(sc, seen)
	check(bad.is_empty(), "the forecast matches the old sums for every case: " + str(bad))
	print("forecast: %d ship, gun, target and planned hex cases identical; legal %d, out of range %d, out of arc %d, blocked %d, rear %d, zero range %d, spent %d, alternate-target pairs %d" % [cases, seen[""], seen["range"], seen["arc"], seen["blocked"], seen["rear"], seen["zero"], seen["spent"], seen["alternate"]])
	for k in seen:
		check(int(seen[k]) > 0, "the sweep saw a %s case" % (k if k != "" else "legal"))


# zero range (a planned hex on the target's own hex) and a spent gun (geometry still read, the gun just cannot fire)
func _edge_cases(sc: String, seen: Dictionary) -> void:
	var ship = null
	for u in R.alive("player"):
		if not R.jt(u.get("isSq")) and not R.hx2(u):
			ship = u
			break
	var target = null
	for t in R.alive("enemy"):
		if not R.jt(t.get("isSq")) and not R.hx2(t):
			target = t
			break
	if ship == null or target == null:
		return
	var wi: int = ship["weapons"].find_custom(func(w): return w["k"] != "flak")
	if wi < 0:
		return
	var on_it := {"q": target["q"], "r": target["r"], "f": ship["facing"], "cost": 0, "path": []}
	var before := _state()
	var pf: Dictionary = api.preview_fire_at(str(ship["id"]), wi, str(target["id"]), on_it)
	if check(int(pf["range"]) == 0 and pf["reject"] == "range" and not pf["inRange"] and not pf["bears"], "%s: a planned hex on the target is zero range: %s" % [sc, str(pf)]):
		seen["zero"] += 1
	var back: Array = R.DIRS[posmod(int(target["facing"]) + 3, 6)]
	var behind := {"q": float(target["q"]) + back[0], "r": float(target["r"]) + back[1], "f": posmod(int(target["facing"]), 6), "cost": 0, "path": []}
	var fc: Dictionary = api.forecast_at(str(ship["id"]), str(target["id"]), behind)
	var old := _old(api.unit(str(ship["id"])), api.unit(str(target["id"])), _vu()[str(target["id"])], ship["weapons"][wi], behind)
	if check(int(fc["quad"]) == 2 and bool(fc["rear"]) and int(fc["quad"]) == old[2] and bool(fc["rear"]) == old[3] and fc["blockers"] == old[4], "%s: a planned hex behind the target strikes its rear: %s" % [sc, str(fc)]):
		seen["rear"] += 1
	for st in api.reach(str(ship["id"])):
		var legal: Dictionary = api.preview_fire_at(str(ship["id"]), wi, str(target["id"]), st)
		if legal["reject"] != "" or not legal["bears"]:
			continue
		var w: Dictionary = ship["weapons"][wi]
		var fired = w.get("fired")
		w["fired"] = true
		var mid := _state()
		var spent: Dictionary = api.preview_fire_at(str(ship["id"]), wi, str(target["id"]), st)
		check(_state() == mid, "%s: the spent-gun forecast changed nothing" % sc)
		if check(spent["reject"] == "" and spent["inRange"] and spent["inArc"] and not spent["bears"], "%s: a spent gun keeps its geometry but does not bear: %s" % [sc, str(spent)]):
			seen["spent"] += 1
		if fired == null:
			w.erase("fired")
		else:
			w["fired"] = fired
		break
	check(_state() == before, "%s: the edge cases left the battle as it was" % sc)
