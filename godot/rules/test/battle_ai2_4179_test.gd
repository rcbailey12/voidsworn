extends SceneTree
## Issue 4179: a late mover protects its stern without spending a one-round order.

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "battle_ai2_4179_test")
	var api := API.new()
	if api.load_rules() != "":
		quit(1)
		return
	for level in ["standard", "veteran"]:
		_check_level(api, level)
	_check_fade(api)
	print("battle AI-2: PASS" if failures == 0 else "battle AI-2: FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)


func _check(ok: bool, label: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + label)
	failures += int(not ok)


func _position(r: Rules, u: Dictionary, p: Dictionary) -> float:
	if r.aiVet():
		return r.evalThreatVet(u, r._ai_threat_guns([p], u), {}, r.moveRules(u), false, false)
	return r.evalThreat(u, [p], true)


func _check_fade(api: API) -> void:
	api.new_battle_scenario({"seed": 4179, "admiral": "vex", "fleet": ["penitent"],
		"fac": "glasswrights", "enemies": ["i_wisp"], "obj": "rout", "shape": "open", "map": "open",
		"dep": "line", "kind": "battle", "sector": 1})
	var r: Rules = api.R
	r.B.alt = true
	r.B.terrain = {}
	r.startSideTurn("enemy")
	var p: Dictionary = r.caps("player")[0]
	var u: Dictionary = r.caps("enemy")[0]
	var gun := r.mkWeapon("laser", "T", {})
	gun.merge({"r": 3, "dmg": 20, "fired": true, "cdLeft": 1}, true)
	p.merge({"q": 12, "r": 9, "activated": true, "weapons": [gun]}, true)
	u.merge({"q": 9, "r": 9, "facing": 3, "mp": 1, "postFire": true, "postMp": 1}, true)
	_check(r.hdist(p, u) == gun.r and r.fadeMove(u) and r.hdist(p, u) > gun.r,
		"Glasswright fades beyond the spent gun's range before it reloads")


func _check_level(api: API, level: String) -> void:
	api.new_battle_scenario({"seed": 4179, "ai": level, "admiral": "vex", "fleet": ["penitent"],
		"fac": "sunward", "enemies": ["warden"], "obj": "rout", "shape": "open", "map": "open",
		"dep": "line", "kind": "battle", "sector": 1})
	var r: Rules = api.R
	r.B.alt = true
	r.B.terrain = {}
	r.startSideTurn("enemy")
	var p: Dictionary = r.caps("player")[0]
	var u: Dictionary = r.caps("enemy")[0]
	var w := r.mkWeapon("doom", "F", {})
	w.acc = 200 # Cap accuracy on every reachable hex so moving away cannot beat a pivot on evasion.
	p.merge({"q": 8, "r": 8, "facing": 0, "activated": false, "weapons": [w]}, true)
	# With no return fire and only one move point, a pivot can save the exposed stern.
	u.merge({"q": 11, "r": 8, "facing": 0, "mp": 1, "hp": 5, "weapons": [], "ab": null}, true)
	var now := _position(r, u, p)
	_check(now > 10 and r.aiShouldBrace(u, true) and r.botShouldBrace(u) and (not r.aiVet() or r.aiShouldBrace(u)),
		level + " live gun warrants Brace")
	p.activated = true
	r.B.alt = false
	_check(is_equal_approx(_position(r, u, p), now), level + " classic keeps full threat")
	r.B.alt = true
	var later := _position(r, u, p)
	_check(later > 0 and later < now and is_equal_approx(later, now * Rules.AI_NEXT_ROUND_W),
		level + " same gun matters less next round")
	_check(r.evalThreat(u, [p]) == 0 and not r.aiShouldBrace(u) and not r.aiShouldBrace(u, true) and not r.botShouldBrace(u),
		level + " no Brace after the only shooter acted")
	w.merge({"fired": true, "cdLeft": 1, "off": 1}, true)
	_check(is_equal_approx(_position(r, u, p), later), level + " fired gun ready next round")
	p.braced = true
	_check(is_equal_approx(_position(r, u, p), later), level + " Brace expires before next shot")
	p.braced = false
	w.cdLeft = 2
	_check(_position(r, u, p) == 0, level + " still cooling")
	w.cdLeft = 1
	w.off = 2
	_check(_position(r, u, p) == 0, level + " still disabled")
	w.off = 1
	p.weapons = [r.mkWeapon("flak", "T", {})]
	_check(_position(r, u, p) == 0, level + " flak excluded")
	p.weapons = [w]
	_check(r.shieldQuad(u, p) == 2, level + " starts stern-on")
	r.aiUnit(u)
	_check(u.activated and r.shieldQuad(u, p) != 2 and not r.jt(u.get("braced")),
		level + " turns the stern away from the spent gun")
