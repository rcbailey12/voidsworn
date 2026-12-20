extends SceneTree
## Issue 4161: the once-per-activation objective and ram lookups answer exactly as the per-candidate ones, and the sim's
## enemy tactics counters fill without touching the rules.

const GUARD = preload("res://tools/ci/check_guard.gd")
const Rules = preload("res://rules/rules.gd")
const SimBattle = preload("res://rules/sim/sim_battle.gd")
const TABLES := "res://rules/data/tables.json"
const FLEET := ["cathedral", "penitent", "harrow", "warden"]
# objective, enemy faction, and every score rule the case must reach
const CASES := [
	["hold", "meridian", ["ring", "stand_off", "hold"]],
	["break", "hullbreakers", ["break", "break_vet", "pursuit"]],
	["intercept", "chorus", ["transport", "screen", ""]],
	["defend", "glasswrights", ["defend"]],
	["hunt", "eclipse", ["hunt", ""]],
	["rout", "sunward", [""]],
]

var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "battle_ai1_4161_test")
	var rules := Rules.new()
	var sim := SimBattle.new()
	if rules.load_tables(TABLES) != "" or sim.load_tables(TABLES) != "":
		_check(false, "the rules tables load")
	else:
		for row in CASES:
			_check_scores(rules, row[0], row[1], row[2])
		_check_unit_map(rules)
		_check_counters(rules, sim)
	print("battle AI-1: PASS" if failures == 0 else "battle AI-1: FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)


func _check(ok: bool, what: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + what)
	failures += int(not ok)


func _start(r: Rules, cfg: Dictionary, fleet: Array = FLEET) -> void:
	r.rng.rnd_seed(4161)
	r.RUN = {"admiral": "vex", "fac": "sunward", "credits": 0, "cpCap": 40, "sector": 2, "relics": [], "inventory": [],
		"fleet": fleet.map(func(tpl): return r.newShip(tpl, false)), "boons": [], "patrons": [], "fallen": [],
		"stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0}}
	r.startBattle({"seed": 4161, "kind": "battle", "col": 4, "dep": "line"}.merged(cfg, true))


# Score every third reachable pose of every enemy twice: with the shared lookups, and with each call building its own.
func _check_scores(r: Rules, objective: String, fac: String, expected: Array) -> void:
	var reached := {}
	var poses := 0
	var differ := 0
	for level in ["standard", "veteran"]:
		r.AI_LEVEL = level
		_start(r, {"fac": fac, "obj": objective})
		r.startSideTurn("enemy")
		var enemies: Array = r.caps("enemy")
		if objective == "break":
			enemies[-1].pursuit = true
		for stage in ["opening", "contact"]:
			if stage == "contact":
				r.B.round = 3
				if objective == "hold":
					# The nearest two hold an uncontested ring, then the player scores.
					enemies[0].merge({"q": r.B.obj.hex.q + 1, "r": r.B.obj.hex.r}, true)
					r.B.obj.score = 1
			elif objective == "hold":
				for p in r.caps("player"):
					p.q -= 2
			for u in enemies:
				var dice := r.rng.rng_u32()
				var pre = r._aiObjPrep(u)
				var occ := r.unitMap()
				reached[pre.rule] = true
				var states: Array = r.computeReach(u, true, true).states
				for i in range(0, states.size(), 3):
					var pose := r.stateView(u, states[i])
					poses += 1
					differ += int(var_to_bytes(r.aiObjScore(u, pose, pre)) != var_to_bytes(r.aiObjScore(u, pose)))
					differ += int(var_to_bytes(r.ramSetup(pose, u, 5, occ)) != var_to_bytes(r.ramSetup(pose, u, 5)))
				differ += int(dice != r.rng.rng_u32())
	_check(poses > 500 and differ == 0, "%s: %d poses score the same from shared lookups (%d differ)" % [objective, poses, differ])
	for rule in expected:
		_check(reached.has(rule), "%s reaches the %s rule" % [objective, rule if rule != "" else "no-pull"])


# unitMap names the same unit as unitAt on every hex, with dead, off-field, stacked and two-hex units on the board.
func _check_unit_map(r: Rules) -> void:
	_start(r, {"fac": "sunward", "obj": "rout", "shape": "open", "map": "open",
		"enemies": [{"tpl": "ascendant"}, {"tpl": "harrow"}, {"tpl": "warden"}, {"tpl": "warden"}, {"tpl": "penitent"}]}, ["ascendant", "harrow", "warden"])
	var e: Array = r.caps("enemy")
	var p: Array = r.caps("player")
	e[0].merge({"q": 6, "r": 6, "facing": 0}, true)
	var bow: Dictionary = r.bowOf(e[0])
	e[1].merge({"q": int(bow.q), "r": int(bow.r)}, true)   # a pivot on a two-hex ship's bow wins the hex
	e[2].merge({"q": 8, "r": 3}, true)
	p[1].merge({"q": 8, "r": 3}, true)                     # two pivots on one hex: the first in battle order wins
	e[3].dead = true
	e[4].treeOff = 1
	var occ := r.unitMap()
	var differ := 0
	var units := 0
	for h in r.boardHexes():
		var one = r.unitAt(h.q, h.r)
		units += int(one != null)
		differ += int(not is_same(one, occ.get(r.hexId(h.q, h.r))))
	_check(units >= 6 and differ == 0, "unitMap matches unitAt on every hex (%d held, %d differ)" % [units, differ])


# Play the same enemy actions on the plain rules and on the sim. Both must end alike, and the sim must count each once.
func _check_counters(rules: Rules, sim: SimBattle) -> void:
	var expected := {"ram_attempts": 1, "ram_hits": 1, "spinal_fires": 1, "heavy_fires": 1}
	var ends := []
	for r in [rules, sim]:
		r.AI_LEVEL = "standard"
		_start(r, {"fac": "sunward", "obj": "rout", "shape": "open", "map": "open",
			"enemies": [{"tpl": "ascendant"}, {"tpl": "cathedral"}]}, ["cathedral", "ascendant"])
		r.B.terrain.clear()
		var boss: Dictionary = r.caps("enemy")[0]
		var cruiser: Dictionary = r.caps("enemy")[1]
		var target: Dictionary = r.caps("player")[0]
		var other: Dictionary = r.caps("player")[1]
		other.merge({"q": 1, "r": 12, "facing": 0}, true)
		target.merge({"q": 8, "r": 6, "facing": 0, "hp": 900, "maxHp": 900}, true)
		# Astern of the target: the spinal cannon, a heavy broadside, then a ram from the second ship.
		boss.merge({"q": 5, "r": 6, "facing": 0}, true)
		cruiser.merge({"q": 5, "r": 9, "facing": 0}, true)
		for side in ["player", "enemy"]:
			r.startSideTurn(side)
		boss.abCd = 0
		_check(r.shieldQuad(target, boss) == 2, "the fixture puts the boss behind its target")
		var nova: bool = r.useAbility(boss, {"hex": {"q": 9, "r": 6}})   # three hexes past the bow, its shortest reach
		boss.facing = 1
		for i in boss.weapons.size():
			var gun: Dictionary = boss.weapons[i]
			if gun.id == "hbattery" and r.canFire(boss, gun, target):
				gun.acc = 500
				r.fireWeapon(boss, i, target)
				break
		cruiser.merge({"q": 5, "r": 6}, true)
		boss.merge({"q": 2, "r": 3}, true)
		var rammed: bool = r.ramUnit(cruiser)
		_check(nova and rammed and not r.ramUnit(cruiser), "the boss fires and the cruiser rams once")
		# The player's own ram and ability stay out of the enemy counts.
		target.merge({"q": 12, "r": 6, "facing": 3}, true)
		other.merge({"q": 8, "r": 6, "facing": 0, "abCd": 0}, true)
		cruiser.merge({"q": 12, "r": 6, "hp": 900}, true)
		target.merge({"q": 1, "r": 1}, true)
		_check(r.ramUnit(other), "the player ship rams back")
		ends.append([r.rng.rng_u32(), r.B.units.map(func(u): return [u.hp, u.get("shp"), u.q, u.r, u.dealt, u.sec])])
	_check(var_to_bytes(ends[0]) == var_to_bytes(ends[1]), "the sim ends with the same dice and ships as the plain rules")
	for id in expected:
		_check(sim.enemy_ai[id] == expected[id], "%s counts %d (got %d)" % [id, expected[id], sim.enemy_ai[id]])
	_check(sim.enemy_abilities == {"nova": 1}, "enemy abilities count the spinal cannon once: %s" % sim.enemy_abilities)
	_check(sim.enemy_ai.rear_hits > 1 and sim.enemy_ai.rear_hits == sim.enemy_ai.ship_hits,
		"every landed shot from astern is a rear hit (%d of %d)" % [sim.enemy_ai.rear_hits, sim.enemy_ai.ship_hits])
	_start(sim, {"fac": "sunward", "obj": "rout"})
	_check(sim.enemy_abilities.is_empty() and sim.enemy_ai == SimBattle.new_enemy_ai(), "a new battle starts from zero")
