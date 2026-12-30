extends SceneTree
## Issue 4181: check enemy choices separately from shared ability legality.

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
var api := API.new()
var r: Rules
var u: Dictionary
var p: Dictionary
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "battle_ai3_4181_test")
	if api.load_rules() != "":
		quit(1)
		return
	for ab in ["focus", "frenzy"]:
		_volley(ab)
	_evasive()
	_overburn()
	_nova()
	_stance()
	_reclaim_arrival()
	_reclaim_guards()
	_reclaim_boss()
	_bastion_brace_5237()
	_claim_barrage_still_5237()
	_daybreak_nova_ram_5237()
	_shield_break_corpse_5237()
	print("battle AI-3: PASS" if failures == 0 else "battle AI-3: FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)


func _check(ok: bool, label: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + label)
	failures += int(not ok)


func _setup(ab: String) -> void:
	api.new_battle_scenario({"seed": 4181, "admiral": "vex", "fleet": ["penitent"],
		"fac": "sunward", "enemies": ["warden"], "obj": "rout", "shape": "open", "map": "open",
		"dep": "line", "kind": "battle", "sector": 1})
	r = api.R
	r.B.alt = true
	r.B.terrain.clear()
	r.startSideTurn("enemy")
	p = r.caps("player")[0]
	u = r.caps("enemy")[0]
	p.merge({"q": 12, "r": 8, "facing": 3, "activated": false, "weapons": [],
		"hp": 150, "maxHp": 150, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	u.merge({"q": 7, "r": 8, "facing": 0, "speed": 2, "mp": 2, "weapons": [],
		"ab": ab, "abCd": 0, "dmg": 1.0}, true)


func _gun() -> Dictionary:
	var gun := r.mkWeapon("laser", "T", {})
	gun.merge({"off": 0, "fired": false, "cdLeft": 0, "r": 6}, true)
	return gun


func _used(mode := "pre") -> bool:
	r.aiAbilities(u, r.liveFrom(u), mode)
	return u.abCd > 0


func _volley(ab: String) -> void:
	_setup(ab)
	var gun := _gun()
	gun.merge({"r": 6, "shots": 1, "dmg": 1, "acc": 200}, true)
	u.weapons = [gun]
	_check(r.abilityUseful(u) and not _used("aim"), ab + " saves a legal scratch shot")
	gun.dmg = 30
	p.hp = 1
	_check(not _used("aim"), ab + " skips overkill")
	p.hp = 150
	gun.k = "flak"
	_check(not _used("aim"), ab + " skips flak")
	gun.k = "laser"
	_check(_used("aim") and u[ab], ab + " boosts a live volley")


func _evasive() -> void:
	_setup("evasive")
	var gun := _gun()
	p.weapons = [gun]
	p.activated = true
	_check(r.evalThreat(u, [p], true) > 0 and not _used(), "no Evasive against next-round fire")
	p.activated = false
	gun.off = 1
	r.B.terrain[r.hkey(u.q, u.r)] = "storm"
	_check(r.aiStormCost(u) > 0 and not _used(), "disabled gun and storm cannot trigger Evasive")
	gun.off = 0
	_check(_used() and u.evBuff > 0, "Evasive against immediate fire")


func _overburn() -> void:
	_setup("overburn")
	var gun := _gun()
	u.weapons = [gun]
	gun.r = 5
	_check(r.abilityUseful(u) and not _used(), "Overburn saved with guns bearing")
	gun.r = 3
	_check(not _used(), "ordinary move already opens the shot")
	gun.r = 2
	_check(_used() and u.mp == 5, "Overburn opens a short-range shot")
	_setup("overburn")
	_check(_used(), "unarmed ship can close")
	_setup("overburn")
	p.merge({"q": 10, "hp": 50, "maxHp": 200}, true)
	u.weapons = [_gun()]
	var before := r.ramRunEstimate(u, r.ramInfo(u))
	_check(r.canFire(u, u.weapons[0], p) and _used() and r.ramRunEstimate(u, r.ramInfo(u)).dmg > before.dmg,
		"Overburn strengthens a real ram despite bearing guns")


func _nova() -> void:
	_setup("nova")
	u.mp = 0
	p.isSq = true
	_check(r.abilityUseful(u), "lone wing is a legal blast")
	r.aiUnit(u)
	_check(u.abCd == 0, "Nova skips lone wing bait")
	_setup("nova")
	u.mp = 0
	r.aiUnit(u)
	_check(u.abCd > 0 and p.hp < 150, "Nova hits a capital")
	_setup("nova")
	u.mp = 0
	var other: Dictionary = p.duplicate(true)
	other.merge({"id": "second", "r": 9}, true)
	r.B.units.append(other)
	r.aiUnit(u)
	_check(u.abCd > 0 and p.hp < 150 and other.hp < 150, "Nova hits both ships")
	_setup("nova")
	u.mp = 0
	# At the far edge only a splash can reach these ships. The ally covers that hex.
	p.q = 17
	other = p.duplicate(true)
	other.merge({"id": "second", "q": 16, "r": 9}, true)
	r.B.units.append(other)
	var ally: Dictionary = u.duplicate(true)
	ally.merge({"id": "ally", "q": 16, "r": 8}, true)
	r.B.units.append(ally)
	_check(r.abilityUseful(u) and r._ai_nova_hex(u) == null, "Nova rejects friendly fire")
	r.aiUnit(u)
	_check(u.abCd == 0, "unsafe Nova stays ready")


func _stance() -> void:
	_setup("launch")
	var tube := _gun()
	tube.merge({"k": "torp", "r": 3}, true)
	p.merge({"speed": 2, "weapons": [tube], "q": 13}, true)
	u.stance = "strike"
	r.aiStance(u)
	_check(u.stance == "strike", "distant tube leaves wings on Strike")
	p.hp = 40
	r.aiStance(u)
	_check(u.stance == "hunt", "distant wounded ship allows Hunt")
	u.erase("stanceRound")
	p.q = 12
	for key in ["fired", "off", "cdLeft"]:
		tube[key] = 1
		r.aiStance(u)
		_check(u.stance == "hunt", "unavailable tube ignored: " + key)
		tube[key] = 0
	r.aiStance(u)
	_check(u.stance == "screen", "ready tube can reach carrier at range plus speed")
	u.erase("stanceRound")
	p.q = 13
	var ally: Dictionary = u.duplicate(true)
	ally.merge({"id": "escort", "q": 9, "isSq": true}, true)
	r.B.units.append(ally)
	r.aiStance(u)
	_check(u.stance == "hunt", "wing in range does not leash other wings")
	u.erase("stanceRound")
	ally.isSq = false
	r.aiStance(u)
	_check(u.stance == "screen", "ready tube can reach allied ship")


func _eclipse(enemies: Array, sector: int, ai: String, alt: bool, kind := "battle") -> Array:
	api.structured_events = true
	api.new_battle_scenario({"seed": 5216, "admiral": "vex", "fleet": ["penitent"], "fac": "eclipse", "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": kind, "sector": sector, "ai": ai, "alt": alt})
	r = api.R; r.B.alt = alt; r.B.terrain.clear()
	var _st: int = r.startSideTurn("enemy"); p = r.caps("player")[0]
	p.merge({"q": 12, "r": 8, "facing": 3, "weapons": [], "hp": 300, "maxHp": 300, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	var _e: Array = api.take_events(); var _s: Array = api.take_structured_events()
	return r.caps("enemy")


func _reclaim_order(uid: String, tid: String, amt: int, late: bool) -> bool:
	var evs: Array = api.take_events(); var sevs: Array = api.take_structured_events()
	var im := -1; var ia := -1; var ih := -1; var ifire := -1; var heals := 0; var qheals := 0
	for i: int in range(evs.size()):
		var ev: Dictionary = evs[i]; var kind: String = str(ev.get("t", ""))
		if kind == "move" and str(ev.get("unit", "")) == uid and bool(ev.get("late_fire", false)) == late and im < 0: im = i
		elif kind == "ability" and str(ev.get("unit", "")) == uid and str(ev.get("ab", "")) == "reclaim" and ia < 0: ia = i
		elif kind == "heal":
			heals += 1
			if str(ev.get("unit", "")) == tid and str(ev.get("source", "")) == "reclaim" and int(ev.get("amount", 0)) == amt and ih < 0: ih = i
		elif kind == "fire" and str(ev.get("unit", "")) == uid and ifire < 0: ifire = i
	for sev: Dictionary in sevs:
		if str(sev.get("t", "")) == "heal" and str(sev.get("unit", "")) == tid and str(sev.get("source", "")) == "reclaim" and int(sev.get("amount", 0)) == amt: qheals += 1
	return heals == 1 and qheals == 1 and im >= 0 and im < ia and ia < ih and ih < ifire


func _reclaim_arrival() -> void:
	for diff: String in ["standard", "veteran"]:
		for alt: bool in [false, true]:
			for late: bool in [true, false]:
				var es: Array = _eclipse(["d_harvester", "d_scythe"], 2, diff, alt)
				u = es[0]; var mote: Dictionary = es[1]
				u.merge({"q": 4, "r": 8, "facing": 0, "hp": u["maxHp"], "mp": 3, "turnsLeft": 1, "abCd": 0, "hexMoved": 0}, true)
				mote.merge({"q": 10, "r": 8, "hp": 37}, true)
				if not late:
					r.B["obj"] = null; u["transport"] = true
				var tag: String = "%s/%s/%s" % [diff, "alt" if alt else "cls", "late" if late else "aim"]
				_check(mote["maxHp"] == 63 and r.hdist(u, mote) == 6 and not _used("pre") and mote["hp"] == 37, "reclaim pre gap6 " + tag)
				r.aiUnit(u)
				_check(int(u["q"]) == 7 and int(u["r"]) == 8 and mote["hp"] == 50 and u["abCd"] == 3 and _reclaim_order(str(u["id"]), str(mote["id"]), 13, late), "reclaim arrival " + tag)
	for alt: bool in [false, true]:
		var es: Array = _eclipse(["d_harvester", "d_scythe"], 2, "veteran", alt)
		u = es[0]; var mote: Dictionary = es[1]
		u.merge({"q": 7, "r": 8, "abCd": 0, "hexMoved": 3}, true); mote.merge({"q": 10, "r": 8, "hp": 37}, true)
		_check(_used("pre") and mote["hp"] == 50 and u["abCd"] == 3, "reclaim pre once")
		mote["hp"] = 10; var _a: bool = r.aiAbilities(u, r.liveFrom(u), "aim"); var _e: bool = r.aiAbilities(u, r.liveFrom(u), "escape")
		_check(mote["hp"] == 10 and u["abCd"] == 3, "reclaim no repeat on aim/escape")
		u["abCd"] = 0; _check(not _used("escape") and mote["hp"] == 10, "reclaim escape stays off")
	_setup("reclaim"); r.B.alt = false; u.merge({"hp": 50, "maxHp": 100, "hexMoved": 2, "weapons": [_gun()]}, true)
	_check(not r.B.alt and _used("aim") and u["hp"] == 70 and u["abCd"] == 3, "classic _setup reclaim")


func _reclaim_guards() -> void:
	for k: String in ["gap4", "exact60", "still", "wing", "burning", "cd1", "dead", "braced", "risen"]:
		var es: Array = _eclipse(["d_harvester", "d_scythe"], 2, "veteran", false)
		u = es[0]; var mote: Dictionary = es[1]
		u.merge({"q": 7, "r": 8, "facing": 0, "abCd": 0, "hexMoved": 3}, true); mote.merge({"q": 10, "r": 8, "hp": 37}, true)
		if k in ["wing", "burning"]: u["hp"] = float(u["maxHp"]) - 1.0
		match k:
			"gap4": mote["q"] = 11
			"exact60": mote.merge({"maxHp": 100, "hp": 60}, true)
			"still": u.merge({"moved": true, "hexMoved": 0}, true)
			"wing": mote["isSq"] = true
			"burning": mote["burning"] = true
			"cd1": u["abCd"] = 1
			"dead": u["dead"] = true
			"braced": u["braced"] = true
			"risen": u["risen"] = r.B["round"]
		var hp0: float = float(mote["hp"]); var uhp0: float = float(u["hp"]); var cd0: float = float(u["abCd"])
		var _ok: bool = r.aiAbilities(u, r.liveFrom(u), "aim")
		_check(float(mote["hp"]) == hp0 and float(u["hp"]) == uhp0 and float(u["abCd"]) == cd0 and (k != "burning" or r.canAbility(u)), "reclaim aim rejects " + k)
	var es4: Array = _eclipse(["d_harvester", "d_scythe", "d_scythe"], 2, "standard", true)
	u = es4[0]; var a: Dictionary = es4[1]; var b: Dictionary = es4[2]
	u.merge({"q": 7, "r": 8, "abCd": 0, "hexMoved": 2}, true); a.merge({"q": 9, "r": 8, "hp": 20}, true); b.merge({"q": 10, "r": 8, "hp": 35}, true)
	_check(r._hullCp(u) == 4 and _used("aim") and a["hp"] == 33 and b["hp"] == 35 and u["abCd"] == 3, "4 CP zenith repairs 1")
	var es6: Array = _eclipse(["d_totality", "d_scythe", "d_scythe"], 1, "veteran", false)
	u = es6[0]; a = es6[1]; b = es6[2]
	u.merge({"q": 7, "r": 8, "hp": 255, "abCd": 0, "hexMoved": 2}, true); a.merge({"q": 9, "r": 8, "hp": 20}, true); b.merge({"q": 10, "r": 8, "hp": 55}, true)
	_check(r._hullCp(u) == 6 and _used("aim") and a["hp"] == 31 and u["hp"] == 260 and b["hp"] == 55 and u["abCd"] == 3, "6 CP totality repairs 2 by fraction capped at max HP")


func _reclaim_boss() -> void:
	var es: Array = _eclipse(["d_boss", "d_harvester"], 3, "veteran", true, "boss")
	var boss: Dictionary = es[0]; u = es[1]
	boss.merge({"q": 11, "r": 8, "facing": 3, "hp": 350}, true)
	u.merge({"q": 4, "r": 8, "facing": 0, "hp": u["maxHp"], "mp": 3, "turnsLeft": 1, "abCd": 0, "hexMoved": 0}, true)
	var bow: Dictionary = r.bowOf(boss)
	_check(boss["maxHp"] == 598 and not r.jt(boss.get("elite")) and int(bow["q"]) == 10 and int(bow["r"]) == 8, "boss 598 bow (10,8)")
	_check(r.hdist(u, boss) == 6 and not _used("pre") and boss["hp"] == 350, "boss out of pre range")
	r.aiUnit(u)
	_check(int(u["q"]) == 7 and int(u["r"]) == 8 and r.hdist(u, boss) == 3 and r.hdist(u, {"q": 11, "r": 8}) == 4, "boss gap 3 stern 4")
	_check(boss["hp"] == 470 and u["abCd"] == 3 and _reclaim_order(str(u["id"]), str(boss["id"]), 120, true), "boss +120 before shot")
	boss["hp"] = 359; u["abCd"] = 0; _check(not _used("aim") and boss["hp"] == 359, "boss 359 fails")
	boss["hp"] = 358; _check(_used("aim") and boss["hp"] == 478 and u["abCd"] == 3, "boss 358 qualifies")
	boss["hp"] = 299; r.escortsBreak(); _check(r.jt(boss.get("burning")) and r.jt(r.B.get("escortsFled")) and r.jt(u.get("dead")) and r.jt(u.get("fled")), "boss 299 escortsBreak")
	var live_u: Dictionary = r.makeUnit("enemy", "d_harvester", {"fac": "eclipse"}); live_u.merge({"q": 7, "r": 8, "hexMoved": 3}, true); r.B.units.append(live_u); u = live_u
	_check(not r.canAbility(u) and not _used("aim") and boss["hp"] == 299, "live caster skips burning boss")
	u["hp"] = float(u["maxHp"]) - 1.0; _check(r.canAbility(u) and not _used("aim") and boss["hp"] == 299 and u["abCd"] == 0, "live caster skips burning boss with scratch")


func _scen_5237(cfg: Dictionary) -> void:
	var spec: Dictionary = {"seed": 5237, "admiral": "vex", "fac_player": "sunward",
		"fleet": ["penitent"], "fac": "meridian", "enemies": ["h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line",
		"kind": "battle", "sector": 1, "boons": [], "relics": []}
	spec.merge(cfg, true); api.new_battle_scenario(spec); r = api.R; r.B["terrain"] = {}
	var pcaps: Array = r.caps("player"); var ecaps: Array = r.caps("enemy")
	p = pcaps[0]; u = ecaps[0]
	p.merge({"q": 6, "r": 8, "facing": 0, "hexMoved": 0}, true)
	u.merge({"q": 9, "r": 8, "facing": 3, "hexMoved": 0}, true)


func _bstat_5237(id: String) -> int:
	var bdict: Dictionary = r.B
	var bs: Variant = bdict.get("boonStats")
	return int(r.z0((bs as Dictionary).get(id))) if bs is Dictionary else 0


func _bastion_brace_5237() -> void:
	# BUG-01: manual Brace, d_jugg auto-Brace, and L_iron auto-Brace share _takes_refill + gained > 0.
	_scen_5237({"boons": [{"id": "d_bastion", "r": 0}]})
	r.damageSection(p, "mid", 999.0, u); r.giveOrder(p, "brace")
	var pst0: Dictionary = p["st"]
	_check(int(r.z0(pst0.get("shieldOff"))) == 999 and float(p["shp"]) == 0.0 and _bstat_5237("d_bastion") == 0,
		"BUG-01 manual brace skips destroyed mid generator")
	_scen_5237({"boons": [{"id": "d_bastion", "r": 0}]})
	p.merge({"shp": 0.0, "burning": true}, true); r.syncShields(p); r.giveOrder(p, "brace")
	_check(float(p["shp"]) == 0.0 and _bstat_5237("d_bastion") == 0, "BUG-01 manual brace skips burning ship")
	_scen_5237({"boons": [{"id": "d_bastion", "r": 0}]})
	p["shp"] = float(p["shMax"]); r.syncShields(p); r.giveOrder(p, "brace")
	_check(is_equal_approx(float(p["shp"]), float(p["shMax"])) and _bstat_5237("d_bastion") == 0,
		"BUG-01 manual brace skips phantom boonStats at full shields")
	_scen_5237({"boons": [{"id": "d_jugg", "r": 0}, {"id": "d_bastion", "r": 0}]})
	p.merge({"mp": 4, "shp": 0.0}, true); var pst1: Dictionary = p["st"]; pst1["shieldOff"] = 2
	r.syncShields(p); u.merge({"hp": 500.0, "maxHp": 500.0}, true)
	var ram_temp: bool = r.ramUnit(p)
	_check(ram_temp and r.jt(p.get("braced")) and is_equal_approx(float(p["shp"]), float(p["shMax"])) and _bstat_5237("d_bastion") == 1,
		"BUG-01 d_jugg auto-brace refills on temp shieldOff and logs d_bastion")
	_scen_5237({"boons": [{"id": "d_jugg", "r": 0}, {"id": "d_bastion", "r": 0}]})
	p["mp"] = 4; r.damageSection(p, "mid", 999.0, u); u.merge({"hp": 500.0, "maxHp": 500.0}, true)
	var ram_dead: bool = r.ramUnit(p)
	_check(ram_dead and r.jt(p.get("braced")) and float(p["shp"]) == 0.0 and _bstat_5237("d_bastion") == 0,
		"BUG-01 d_jugg auto-brace skips destroyed mid generator")
	_scen_5237({"boons": [{"id": "L_iron", "r": 3}, {"id": "d_bastion", "r": 0}]})
	p.merge({"shp": 0.0, "hp": 0.0}, true); r.syncShields(p); r.killUnit(p, u)
	_check(not r.jt(p.get("dead")) and r.jt(p.get("braced")) and is_equal_approx(float(p["shp"]), float(p["shMax"])) and _bstat_5237("d_bastion") == 1,
		"BUG-01 L_iron auto-brace triggers d_bastion refill and telemetry")
	_scen_5237({"boons": [{"id": "L_iron", "r": 3}, {"id": "d_bastion", "r": 0}]})
	r.damageSection(p, "mid", 999.0, u); p["hp"] = 0.0; r.killUnit(p, u)
	_check(not r.jt(p.get("dead")) and r.jt(p.get("braced")) and float(p["shp"]) == 0.0 and _bstat_5237("d_bastion") == 0,
		"BUG-01 L_iron auto-brace skips destroyed mid generator")
	_scen_5237({"fac_player": "glasswrights", "admiral": "vaelen", "fleet": ["i_song"], "boons": [{"id": "L_iron", "r": 3}]})
	r.damageSection(p, "mid", 999.0, u); p["hp"] = 0.0; r.killUnit(p, u)
	_check(not r.jt(p.get("dead")) and float(p["shp"]) == 0.0, "BUG-01 L_iron noBrace skips destroyed mid generator")


func _claim_barrage_still_5237() -> void:
	# BUG-04: b_claim movement earned during barrage / free-shot kills survives i_still clamp.
	_scen_5237({"admiral": "vaelen", "fac_player": "glasswrights", "fleet": ["i_song"],
		"enemies": ["h_dominion", "h_picket", "h_picket"], "boons": [{"id": "i_still", "r": 0}], "relics": ["b_claim"]})
	var ecaps: Array = r.caps("enemy"); var e0: Dictionary = ecaps[0]; var e1: Dictionary = ecaps[1]; var e2: Dictionary = ecaps[2]
	e0.merge({"q": 9, "r": 8, "hp": 500.0, "maxHp": 500.0, "shp": 0.0, "armor": 0.0, "ev": 0.0}, true)
	e1.merge({"q": 9, "r": 9, "hp": 1.0, "maxHp": 500.0, "shp": 0.0, "armor": 0.0, "ev": 0.0}, true)
	e2.merge({"q": 9, "r": 7, "hp": 1.0, "maxHp": 500.0, "shp": 0.0, "armor": 0.0, "ev": 0.0}, true)
	r.syncShields(e0); r.syncShields(e1); r.syncShields(e2)
	var lance: Dictionary = r.mkWeapon("pulsar", "F", {})
	lance.merge({"acc": 999, "r": 8, "opt": 8, "dmg": 10, "shots": 1, "off": 0, "fired": false, "cdLeft": 0}, true)
	var tur: Dictionary = r.mkWeapon("turret", "T", {})
	tur.merge({"acc": 999, "r": 8, "opt": 8, "dmg": 20, "shots": 6, "off": 0, "fired": false, "cdLeft": 0}, true)
	p["weapons"] = [lance, tur]
	var shot0: bool = r.fireWeapon(p, 0, e0)
	_check(shot0 and r.jt(p.get("postFire")) and p.get("stillMp") == null and is_equal_approx(float(r.postFireMp(p)), 3.0),
		"BUG-04 non-still lance leaves postMp 3 without stillMp")
	lance["off"] = 1; e0["q"] = 22; e2["q"] = 22
	var cmd_ok: bool = r.useCommand("player")
	_check(cmd_ok and r.jt(e1.get("dead")) and p.get("stillMp") == null and is_equal_approx(float(r.postFireMp(p)), 5.0),
		"BUG-04 barrage still-gun kill keeps full +2 b_claim slip (5.0)")
	e2["q"] = 9
	var extra_kill: bool = r.treeExtraShot(p, 1, e2, {})
	_check(extra_kill and r.jt(e2.get("dead")) and p.get("stillMp") == null and is_equal_approx(float(r.postFireMp(p)), 7.0),
		"BUG-04 second free-shot kill adds another +2 b_claim slip (7.0)")
	e0["q"] = 9
	var extra_keep: bool = r.treeExtraShot(p, 1, e0, {})
	_check(extra_keep and not r.jt(e0.get("dead")) and p.get("stillMp") == null and is_equal_approx(float(r.postFireMp(p)), 7.0),
		"BUG-04 non-killing free still shot preserves 7.0 slip")


func _daybreak_nova_ram_5237() -> void:
	# BUG-05: b_daybreak Round 1 +25% scales Spinal Cannon and rams once across preview and resolution.
	_scen_5237({"fleet": ["ascendant"], "enemies": ["h_picket", "h_picket"], "relics": ["b_daybreak"]})
	var ecaps: Array = r.caps("enemy"); var e0: Dictionary = ecaps[0]; var e1: Dictionary = ecaps[1]
	p.merge({"q": 4, "r": 8, "facing": 0, "dmg": 1.0, "abCd": 0, "crit": -999.0}, true)
	e0.merge({"q": 8, "r": 8, "facing": 3, "hp": 500.0, "maxHp": 500.0, "shp": 0.0, "armor": 0.0, "dmg": 1.0}, true)
	e1.merge({"q": 9, "r": 8, "facing": 3, "hp": 500.0, "maxHp": 500.0, "shp": 0.0, "armor": 0.0}, true)
	r.syncShields(e0); r.syncShields(e1)
	var center: Dictionary = {"q": 8, "r": 8}
	var d_ctr: float = r.novaDamage(p, e0, center); var d_ring: float = r.novaDamage(p, e1, center)
	var d_foe: float = r.novaDamage(e0, p, {"q": 4, "r": 8})
	var prev: Array = api.nova_preview(str(p["id"]), 8, 8); var prev_ok: bool = prev.size() == 2
	for row: Dictionary in prev:
		var want: float = 50.0 if bool(row["centre"]) else 25.0
		prev_ok = prev_ok and is_equal_approx(float(row["dmg"]), want)
	var fired: bool = r.useAbility(p, {"hex": center})
	_check(fired and is_equal_approx(d_ctr, 50.0) and is_equal_approx(d_ring, 25.0) and is_equal_approx(d_foe, 40.0)
		and prev_ok and is_equal_approx(500.0 - float(e0["hp"]), 50.0) and is_equal_approx(500.0 - float(e1["hp"]), 25.0),
		"BUG-05 b_daybreak Round 1 novaDamage matches preview and resolution (+25% player only)")
	r.B["round"] = 2
	_check(is_equal_approx(r.novaDamage(p, e0, center), 40.0) and is_equal_approx(r.novaDamage(p, e1, center), 20.0),
		"BUG-05 b_daybreak novaDamage returns to base in Round 2")
	_scen_5237({"fleet": ["penitent"], "enemies": ["h_picket"], "relics": []})
	p.merge({"q": 6, "r": 8, "facing": 0, "mp": 4}, true)
	u.merge({"q": 9, "r": 8, "facing": 3, "hp": 500.0, "maxHp": 500.0, "shp": 0.0, "armor": 0.0}, true); r.syncShields(u)
	var base_est: Dictionary = r.ramEstimate(p, u, 2); var foe_ram0: Dictionary = r.ramEstimate(u, p, 2)
	_scen_5237({"fleet": ["penitent"], "enemies": ["h_picket"], "relics": ["b_daybreak"]})
	p.merge({"q": 6, "r": 8, "facing": 0, "mp": 4}, true)
	u.merge({"q": 9, "r": 8, "facing": 3, "hp": 500.0, "maxHp": 500.0, "shp": 0.0, "armor": 0.0}, true); r.syncShields(u)
	var r1_est: Dictionary = r.ramEstimate(p, u, 2); var foe_ram1: Dictionary = r.ramEstimate(u, p, 2)
	var ri_v: Variant = r.ramInfo(p); var ri: Dictionary = ri_v; var ri_path: Array = ri["path"]
	var run_est: Dictionary = r.ramRunEstimate(p, ri)
	var ui_d: Dictionary = api.ui_info(str(p["id"])); var ui_ram: Dictionary = ui_d["ram"]
	r.B["round"] = 2; var r2_est: Dictionary = r.ramEstimate(p, u, 2); r.B["round"] = 1
	var rammed: bool = r.ramUnit(p)
	_check(rammed and ri_path.size() == 2 and is_equal_approx(float(base_est["baseDmg"]), 49.0) and is_equal_approx(float(r1_est["baseDmg"]), 61.0)
		and is_equal_approx(float(r2_est["baseDmg"]), 49.0) and is_equal_approx(float(r1_est["recoil"]), float(base_est["recoil"]))
		and is_equal_approx(float(foe_ram1["baseDmg"]), float(foe_ram0["baseDmg"]))
		and is_equal_approx(float(run_est["dmg"]), 61.0) and is_equal_approx(float(ui_ram["dmg"]), 61.0) and is_equal_approx(500.0 - float(u["hp"]), 61.0),
		"BUG-05 b_daybreak Round 1 ramEstimate matches preview and ramUnit (+25% once, Round 1 player only)")


func _shield_break_corpse_5237() -> void:
	# BUG-09: _on_shield_break skips arcShort when the shield-breaking hit already killed the target.
	for boon_id: String in ["d_arcswarm", "s_arc"]:
		_scen_5237({"fleet": ["penitent"], "enemies": ["h_dominion", "h_picket"], "boons": [{"id": boon_id, "r": 0}]})
		var ecaps: Array = r.caps("enemy"); var e_dom: Dictionary = ecaps[0]; var tgt: Dictionary = ecaps[1]
		e_dom["q"] = 12
		tgt.merge({"q": 8, "r": 8, "facing": 3, "hp": 5.0, "maxHp": 40.0, "shMax": 40.0, "shp": 4.0, "cov": [1.0, 1.0, 1.0, 1.0], "armor": 0.0, "ev": 0.0}, true)
		r.syncShields(tgt); p.merge({"dealt": 0.0, "crit": -999.0}, true)
		var gun: Dictionary = r.mkWeapon("battery", "F", {}); gun.merge({"dmg": 15.0, "shots": 1, "pierce": 0.0, "crit": -999.0}, true)
		var res: Dictionary = {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}
		r.events.clear()
		var landed: bool = r.landVolley(p, gun, tgt, {"quad": 0, "shBefore": float(tgt["shp"]), "shots": [true], "called": null, "res": res, "per": func(_rear, _first): return 15.0})
		var has_short_ev: bool = false
		for ev: Dictionary in r.events:
			if str(ev.get("t", "")) == "hit" and str(ev.get("weapon", "")) == "arc_short": has_short_ev = true
		_check(landed and r.jt(tgt.get("dead")) and is_equal_approx(float(res["hull"]), 11.0) and is_equal_approx(float(p["dealt"]), 11.0)
			and _bstat_5237(boon_id) == 0 and not has_short_ev, "BUG-09 %s skips arcShort on dead target" % boon_id)
	_scen_5237({"fleet": ["penitent"], "enemies": ["h_dominion", "h_picket"], "boons": [{"id": "d_arcswarm", "r": 0}]})
	var ecaps_live: Array = r.caps("enemy"); var e_dom2: Dictionary = ecaps_live[0]; var live_tgt: Dictionary = ecaps_live[1]
	e_dom2["q"] = 12
	live_tgt.merge({"q": 8, "r": 8, "facing": 3, "hp": 50.0, "maxHp": 50.0, "shMax": 40.0, "shp": 4.0, "cov": [1.0, 1.0, 1.0, 1.0], "armor": 0.0, "ev": 0.0}, true)
	r.syncShields(live_tgt); p.merge({"dealt": 0.0, "crit": -999.0}, true)
	var live_gun: Dictionary = r.mkWeapon("battery", "F", {}); live_gun.merge({"dmg": 15.0, "shots": 1, "pierce": 0.0, "crit": -999.0}, true)
	var live_res: Dictionary = {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}
	var live_landed: bool = r.landVolley(p, live_gun, live_tgt, {"quad": 0, "shBefore": float(live_tgt["shp"]), "shots": [true], "called": null, "res": live_res, "per": func(_rear, _first): return 15.0})
	_check(live_landed and not r.jt(live_tgt.get("dead")) and is_equal_approx(float(live_tgt["hp"]), 27.0) and is_equal_approx(float(live_res["hull"]), 23.0)
		and is_equal_approx(float(p["dealt"]), 23.0) and _bstat_5237("d_arcswarm") == 1, "BUG-09 d_arcswarm still fires arcShort on surviving target")
