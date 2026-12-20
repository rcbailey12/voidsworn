extends SceneTree
## Issue 4184: enemy ram decisions, command warning dates and Overburn at low MP.

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
var api := API.new()
var r: Rules
var u: Dictionary
var p: Dictionary
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "battle_ai4_4184_test")
	if api.load_rules() != "":
		quit(1)
		return
	_rams()
	_overburn()
	_commands()
	print("battle AI-4: PASS" if failures == 0 else "battle AI-4: FAIL (%d)" % failures)
	quit(int(failures > 0))


func _check(ok: bool, label: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + label)
	failures += int(not ok)


func _setup() -> void:
	api.new_battle_scenario({"seed": 4184, "admiral": "vex", "fleet": ["penitent"],
		"fac": "hullbreakers", "enemies": ["c_reaver"], "obj": "rout", "shape": "open",
		"map": "open", "dep": "line", "kind": "battle", "sector": 1})
	r = api.R
	r.B.terrain.clear()
	r.startSideTurn("enemy")
	p = r.caps("player")[0]
	u = r.caps("enemy")[0]
	p.merge({"q": 10, "r": 8, "facing": 3, "weapons": [], "hp": 120, "maxHp": 200,
		"shp": 0, "sh": [0, 0, 0, 0]}, true)
	var gun := r.mkWeapon("laser", "T", {})
	gun.merge({"off": 0, "fired": false, "cdLeft": 0, "r": 6, "shots": 1, "dmg": 1}, true)
	u.merge({"q": 7, "r": 8, "facing": 0, "size": 1.0, "speed": 3, "mp": 3,
		"turnsLeft": 1, "weapons": [gun], "ab": null, "hp": 200, "maxHp": 200}, true)
	r.events_on = true
	r.events.clear()


func _rams() -> void:
	_setup()
	u.facing = 1
	var pose := r.dup(u)
	pose.facing = 0
	var left = r.aiRamLeft(u, r.readyList(u), u.mp - 1)
	_check(r.ramInfo(u) == null and left == 2 and r.ramSetup(pose, u, left, r.unitMap()) > 0,
		"armed Hullbreaker can turn into a two-step ram")
	r.aiUnit(u)
	_check(r.jt(u.get("rammed")) and u.q == 9 and u.mp == 0 and u.weapons[0].fired,
		"turn, ram, then fire from contact")
	_setup()
	u.fac = "meridian"
	u.facing = 1
	p.hp = 1
	r.aiUnit(u)
	_check(r.jt(u.get("rammed")) and p.dead and not u.weapons[0].fired,
		"a lethal ram is available outside the bold factions and ends the fight")
	_setup()
	u.hp = 1
	p.hp = 1   # Issue 4189: trading a destroyer for a cruiser justifies fatal recoil.
	u.facing = 1
	r.aiUnit(u)
	_check(r.jt(u.get("rammed")) and u.dead and p.dead and not u.weapons[0].fired,
		"fatal recoil stops the volley")
	_setup()
	u.postFire = true
	u.postMp = 0
	_check(r.aiRamLeft(u, r.readyList(u), 3) == 0 and r.ramInfo(u) == null, "no movement after firing")
	for guard in ["transport", "hunt", "hold", "unworthy", "pin"]:
		_setup()
		match guard:
			"transport":
				u.transport = true
				r.B.obj = {"type": "intercept", "exitR": 16}
			"hunt":
				u.flagship = true
				r.B.obj = {"type": "hunt"}
			"hold":
				r.B.obj = {"type": "hold", "hex": {"q": 7, "r": 8}, "score": 1, "escore": 0}
			"unworthy":
				p.hp = 600
				p.maxHp = 600
				_check(r.ramSetup(u, u, 3) == 0, "no score for a scratch ram")
			"pin": u.m3Pin = r.B.round
		r.aiUnit(u)
		_check(not r.jt(u.get("rammed")), guard + " prevents a ram")


func _overburn() -> void:
	for mp in range(3):
		_setup()
		u.mp = mp
		p.q = 12
		_check(r.canEnd(r.dup(u), u.q, u.r, r.occMap()) and not r._ai_overburn(u, [p]),
			"bearing gun saves Overburn at %d MP" % mp)
	_setup()
	u.mp = 1
	u.facing = 2
	u.weapons[0].arc = "F"
	p.q = 12
	_check(not r.inReach(u, u.weapons[0], p) and not r._ai_overburn(u, [p]),
		"a one-point turn on the start hex already opens the shot")
	_setup()
	u.mp = 1
	u.transport = true
	_check(not r._ai_overburn(u, [p]), "runner ignores an otherwise valuable boosted ram")
	u.transport = false
	_check(r._ai_overburn(u, [p]), "extra movement can still open a worthwhile ram")
	u.mp = 3
	var boosted := r.dup(u)
	boosted.ramBoost = 1.5
	var normal = r.ramInfo(u)
	var ram = r.ramInfo(boosted)
	ram.t = p.duplicate(true)
	p.hp = 1
	_check(not r._ai_ram_burn(u, boosted, normal, ram), "the normal target is already dead on impact")
	p.hp = 120
	ram.t.hp = 1
	_check(r._ai_ram_burn(u, boosted, normal, ram), "the boosted target's HP cannot veto an upgrade")


func _commands() -> void:
	for fac in ["chorus", "eclipse", "glasswrights", "sunward", "meridian", "hullbreakers"]:
		_setup()
		u.t = u.t.duplicate()
		u.t.boss = true
		u.fac = fac
		u.shMax = 50
		u.shp = 50
		p.q = 17
		r.bossCmdTick()
		r.bossCmdFire()
		_check(r.B.get("cmdENext") == null and not r.jt(r.B.get("cmdEUsed")), fac + " waits for a reason")
		if fac == "glasswrights": u.shp -= 10
		elif fac in ["chorus", "eclipse"]: u.hp -= 20
		else: p.q = 11
		r.bossCmdTick()
		r.bossCmdTick()
		r.bossCmdFire()
		var warnings := r.events.filter(func(e): return e.t == "command_warning")
		_check(warnings.size() == 1 and r.B.get("cmdENext") == 2 and not r.jt(r.B.get("cmdEUsed")),
			fac + " gives one round of warning")
		r.B.round = 2
		r.bossCmdFire()
		r.bossCmdFire()
		_check(r.events.filter(func(e): return e.t == "command").size() == 1 and
			r.B.get("cmdE", {}).id == r.BOSS_CMD[fac].id, fac + " fires its announced command once")
	_setup()
	u.t = u.t.duplicate()
	u.t.boss = true
	u.fac = "chorus"
	r.B.round = 3
	r.bossCmdFire()
	r.bossCmdTick()
	_check(r.B.get("cmdENext") == 4 and not r.jt(r.B.get("cmdEUsed")), "cap warns even at full HP")
	r.B.round = 4
	r.bossCmdFire()
	_check(r.jt(r.B.get("cmdEUsed")), "cap still requires a full round")
