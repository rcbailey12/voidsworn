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
