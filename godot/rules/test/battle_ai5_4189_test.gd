extends SceneTree
## Issue 4189: test legal poses and the actual activation in both turn schedules.

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
var api := API.new()
var r: Rules
var u: Dictionary
var p: Dictionary
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "battle_ai5_4189_test")
	if api.load_rules() != "":
		quit(1)
		return
	for alt in [false, true]:
		_bow(alt)
		_spacing(alt)
		_rams(alt)
	_called()
	print("battle AI-5: PASS" if failures == 0 else "battle AI-5: FAIL (%d)" % failures)
	quit(int(failures > 0))


func _check(ok: bool, label: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + label)
	failures += int(not ok)


func _setup(alt: bool, enemies := ["c_reaver"]) -> void:
	api.new_battle_scenario({"seed": 4189, "admiral": "vex", "fleet": ["penitent"],
		"fac": "hullbreakers", "enemies": enemies, "obj": "rout", "shape": "open",
		"map": "open", "dep": "line", "kind": "battle", "sector": 1})
	r = api.R
	r.B.alt = alt
	r.B.terrain.clear()
	r.AI_LEVEL = "standard"
	r.startSideTurn("enemy")
	p = r.caps("player")[0]
	u = r.caps("enemy")[0]
	p.merge({"q": 11, "r": 8, "facing": 3, "weapons": [], "hp": 200, "maxHp": 200,
		"shp": 0, "sh": [0, 0, 0, 0]}, true)
	var gun := r.mkWeapon("doom", "F", {})
	gun.merge({"off": 0, "fired": false, "cdLeft": 0}, true)
	u.merge({"q": 7, "r": 8, "facing": 0, "speed": 3, "mp": 1, "turnsLeft": 1,
		"weapons": [gun], "ab": null, "hp": 200, "maxHp": 200}, true)


func _bow(alt: bool) -> void:
	_setup(alt)
	u.facing = 1
	var gun: Dictionary = u.weapons[0]
	_check(r.canFire(u, gun, p), "target already at the edge of the forward arc")
	r.aiUnit(u)
	_check(u.facing == 0 and gun.fired and r.footFits(u, u.q, u.r, u.facing),
		"turns a legal heavy beam onto the centre line and fires")
	_setup(alt, ["ascendant", "c_reaver"])
	u.ab = "nova"
	u.abCd = 0
	var ally: Dictionary = r.caps("enemy")[1]
	ally.merge({"q": 12, "r": 8}, true)
	var plan := r._ai_approach(u, [], [p], false)
	_check(plan.nova_centres.is_empty(), "no bonus for blasting an escort")
	ally.q = 14
	plan = r._ai_approach(u, [], [p], false)
	_check(r._ai_bow_score(u, [], [], plan.nova_centres) > 0, "safe spinal shot from the two-hex bow")
	u.facing = 3
	_check(r._ai_bow_score(u, [], [], plan.nova_centres) == 0, "no spinal bonus astern")


func _spacing(alt: bool) -> void:
	_setup(alt, ["ascendant", "c_reaver"])
	var escort: Dictionary = r.caps("enemy")[1]
	escort.merge({"q": 9, "r": 8, "facing": 1, "mp": 1, "turnsLeft": 1, "ab": null}, true)
	var plan := r._ai_approach(escort, [], [p], false)
	_check(r._ai_spacing_cost(escort, {}, plan.lanes) > 0, "escort recognises the advance beyond the bow")
	var exits := r._ai_bow_exits(u)
	_check(r._ai_spacing_cost(exits[1], {}, plan.lanes) > 0 and r._ai_spacing_cost(exits[2], {}, plan.lanes) > 0,
		"both turn corridors matter")
	escort.weapons = [r.mkWeapon("laser", "T", {})]
	r.aiUnit(escort)
	_check(r._ai_spacing_cost(escort, {}, plan.lanes) == 0 and r.footFits(escort, escort.q, escort.r, escort.facing),
		"escort clears the lane with a legal move")
	escort.q = 14
	escort.r = 8
	for h in exits: r.B.terrain[r.hkey(h.q, h.r)] = "rock"
	var occ := r.occMap()
	_check(r._ai_spacing_cost(u, occ, {}) > 0, "blocked bow and turns count as a dead end")
	r.B.terrain.clear()
	_check(r._ai_spacing_cost(u, occ, {}) == 0, "open bow and turns have no penalty")
	var edge := r.posView(u, 7, 6, 0)
	while r.onBoard(edge.q + 2, edge.r): edge.q += 1
	var turn: Dictionary = r._ai_bow_exits(edge)[1]
	r.B.terrain[r.hkey(turn.q, turn.r)] = "rock"
	_check(r.footFits(u, edge.q, edge.r, edge.facing, occ) and r._ai_spacing_cost(edge, occ, {}) > 0,
		"a legal footprint between the border and a rock has fewer escape routes")
	r.B.terrain.clear()
	u.facing = 1
	r.aiUnit(u)
	_check(u.facing == 0 and u.weapons[0].fired and r.footFits(u, u.q, u.r, u.facing),
		"the two-hex ship turns into an open firing lane")


func _rams(alt: bool) -> void:
	_setup(alt)
	p.q = 10
	u.mp = 3
	var info = r.ramInfo(u)
	var hit := r.ramRunEstimate(u, info)
	u.hp = hit.recoil
	_check(hit.dmg < p.hp and not r._ai_would_ram(u, info) and r.ramSetup(u, u, 3) == 0,
		"exactly lethal recoil for a non-kill gets no setup or launch")
	p.hp = 1
	_check(r._ai_would_ram(u, info), "destroyer may trade for a cruiser")
	u.boss = true
	_check(not r.tacticRam(u) and not u.dead and u.q == 7, "even a winning trade cannot sacrifice a boss")
	u.boss = false
	u.t = p.t
	u.tpl = p.tpl
	_check(not r.tacticRam(u), "equal value cannot justify fatal recoil")
	u.hp += 1
	_check(r._ai_would_ram(u, info), "one hull left is enough to ram")
	r.B.terrain[r.hkey(8, 8)] = "rock"
	_check(not r.tacticRam(u) and r.ramSetup(u, u, 3) == 0, "no ram through a rock")


func _called() -> void:
	_setup(true)
	var gun := r.mkWeapon("battery", "F", {})
	p.weapons = [gun]
	r.AI_LEVEL = "veteran"
	p.shp = 999
	r.syncShields(p)
	_check(r.aiCalledSec(u, gun, p) == null, "Veteran keeps normal aim against thick shields")
	p.shp = 2
	r.syncShields(p)
	_check(p.sh[r.shieldQuad(p, u)] > 0 and r.aiCalledSec(u, gun, p) == "prow",
		"Veteran calls weapons through a shield the volley should break")
	p.shp = 0
	r.syncShields(p)
	r.B.obj = {"type": "break", "exitC": 99}
	_check(r.aiCalledSec(u, gun, p) == "eng", "unshielded runner gets an engine shot")
	r.AI_LEVEL = "standard"
	_check(r.aiCalledSec(u, gun, p) == null, "Standard never calls a section")
