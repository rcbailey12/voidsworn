extends RefCounted
## Player policy from sim3d.js. All actions and evaluations go through the live rules.

const Rules = preload("res://rules/rules.gd")
const Persona = preload("res://rules/sim/sim_personas.gd")

var rules: Rules
var command_enabled := true
var brace_enabled := true
var persona: Persona
var withdrew := false
var firing_rounds := {}
var last_target: Dictionary
var focus: Dictionary


func _init(battle_rules: Rules) -> void:
	rules = battle_rules


func begin_battle() -> void:
	withdrew = false
	firing_rounds.clear()
	last_target = {}
	focus = {}


func choose_retreat() -> bool:
	if persona == null or rules.B.cfg.kind == "boss" or not rules.B.get("campaign", false):
		return false
	withdrew = persona.retreat(rules.caps("player"), rules.caps("enemy"), rules.B.round)
	persona.count("combat", "retreat", withdrew)
	return withdrew


func bot_turn() -> int:
	var activations := 0
	rules.swarmPhase("player")
	for ship in rules.caps("player"):
		if rules.B.over or ship.dead:
			continue
		activations += 1
		_use_ability(ship, false)
		if rules.B.over or not _move(ship, true):
			break
		_fire_or_brace(ship)
		if rules.B.over:
			break
	return activations


func bot_unit(ship: Dictionary) -> void:
	if rules.B.over or ship.dead:
		return
	if rules.canStance(ship):
		rules.aiStance(ship)
	bot_command()
	if rules.B.over or ship.dead:
		return
	_use_ability(ship, false)
	if not ship.isSq:
		if persona == null:
			rules.tacticRam(ship)
		elif rules.ramInfo(ship) != null:
			var rammed := false
			if persona.id == "brawler":
				rammed = rules.ramUnit(ship)
			elif persona.id not in ["turtle", "kiter"]:
				rammed = rules.tacticRam(ship)
			persona.count("combat", "ram", rammed)
	if rules.B.over or ship.dead or not _move(ship, false):
		return
	if not ship.isSq and rules.tacticBoard(ship):
		ship.activated = true
		return
	_fire_or_brace(ship)
	if rules.B.over or ship.dead or ship.isSq:
		return
	if rules.canFade(ship):
		var can_fade: bool = ship.get("postFire", false) and rules.postFireMp(ship) >= 1
		var faded := rules.fadeMove(ship)
		if persona != null and can_fade:
			persona.count("combat", "fade", faded)
	ship.activated = true


func bot_command() -> void:
	if not command_enabled or not rules.canCommand("player"):
		return
	var command: Dictionary = rules.commandFor("player")
	var players := rules.caps("player")
	var enemies := rules.caps("enemy")
	if players.is_empty() or enemies.is_empty():
		return
	var near := 0
	var hp := 0.0
	var max_hp := 0.0
	var hurt := false
	for enemy in enemies:
		if players.any(func(ship): return rules.hdist(ship, enemy) <= 8):
			near += 1
	for ship in players:
		hp += ship.hp
		max_hp += ship.maxHp
		hurt = hurt or ship.hp < ship.maxHp * 0.5
	var id: String = command.id
	var offensive := id in ["barrage", "hunt", "scramble", "surge"]
	var due: bool = (offensive and (near >= 2 or rules.B.round >= 4)) or (id == "restore" and hp < max_hp * 0.6) or (id == "iron" and (hurt or near >= 2)) or rules.B.round >= 6
	if persona != null:
		due = persona.command(due, offensive, near, hurt, rules.B.round)
		persona.count("combat", "command", due)
	if due:
		rules.useCommand("player")


func _use_ability(ship: Dictionary, after_move: bool) -> void:
	var arg: Variant = rules.botAbility(ship, after_move)
	if persona == null:
		if arg != null:
			rules.useAbility(ship, arg)
		return
	# Count once, at the pilot's decision window for this ability.
	if (ship.get("ab") in ["ionpulse", "nova", "focus", "frenzy"]) != after_move:
		return
	if arg != null or rules.abilityUseful(ship):
		var used: bool = arg != null and persona.uses_ability() and rules.useAbility(ship, arg)
		persona.count("combat", "ability", used)
		persona.count("ability", ship.ab, used)
		persona.pace.unused_abilities += int(not used)


func _fire_or_brace(ship: Dictionary) -> void:
	_use_ability(ship, true)
	if rules.B.over or ship.dead:
		return
	var brace := brace_enabled and rules.botShouldBrace(ship)
	if persona != null and brace_enabled and rules.canOrder(ship, "brace"):
		match persona.id:
			"novice": brace = false
			"casual": brace = brace and persona.chance(0.65)
			"turtle": brace = rules.evalThreat(ship, rules.alive("enemy")) > 3
			"tactician", "shark":
				var foes := rules.alive("enemy")
				var threat := rules.evalThreat(ship, foes)
				brace = threat > maxf(7, ship.hp * 0.4) and rules.evalOffense(ship, rules.readyList(ship), foes) < threat * 0.65
		persona.count("combat", "brace", brace)
	if brace:
		rules.giveOrder(ship, "brace")
	else:
		_fire(ship)


func _move(ship: Dictionary, classic: bool) -> bool:
	var foes := rules.alive("enemy")
	if foes.is_empty():
		return false
	var ready: Array = ship.weapons.filter(rules.weaponReady)
	var field := rules.pathField(foes.filter(func(foe): return not foe.isSq)) if classic else {}
	var reach: Dictionary = rules.computeReach(ship, true, true)
	var states: Array = reach.states
	var best: Dictionary = {}
	var best_score := -INF
	var expert := persona != null and persona.disciplined()
	if expert and (focus.is_empty() or focus.dead):
		focus = _focus_target(foes)
	var can_move := false
	rules.eval_begin()
	for state in states:
		var view := rules.stateView(ship, state)
		var offense := rules.evalOffenseVet(view, ready, foes, focus) if expert else rules.evalOffense(view, ready, foes)
		var threat := rules.evalThreat(view, foes)
		var distance := _nearest(view, foes)
		if classic:
			distance = maxf(distance, rules.fieldDist(field, view, distance))
		var approach_cost := distance * 3.0 if offense <= 0 else 0.0
		var score := offense - threat * 0.3 - approach_cost - _objective_cost(view, foes) - rules.syncPull(ship, view) * 1.5
		if persona != null:
			can_move = can_move or state.move_hexes > 0
			score += _position_score(view, foes, distance, threat, offense, state)
		if score > best_score:
			best_score = score
			best = state
	rules.eval_end()
	if not best.is_empty() and (best.move_hexes > 0 or best.t > 0):
		rules.moveUnit(ship, rules.resolveReachRoute(reach, best))
	if persona != null and persona.logging:
		if can_move:
			persona.count("combat", "move", best.get("move_hexes", 0) > 0)
		persona.pace.positions += 1
		persona.pace.sheltered += int(_edge(ship) or rules._cover_penalty(ship) > 0)
	return true


func _focus_target(foes: Array) -> Dictionary:
	var shooters := rules.caps("player")
	var best := {}
	var value := 0.0
	for target in foes:
		var score := rules.aiFocusVal(target, shooters)
		if score > value:
			value = score
			best = target
	return best


func _edge(view: Dictionary) -> bool:
	for direction in rules.DIRS:
		if not rules.onBoard(view.q + direction[0], view.r + direction[1]):
			return true
	return false


func _position_score(view: Dictionary, foes: Array, distance: float, threat: float,
		offense: float, state: Dictionary) -> float:
	match persona.id:
		"novice", "casual": return persona.mistake()
		"brawler": return -distance * 5 + threat * 0.18
		"kiter":
			# Keep some movement in hand for a Glasswright fade after firing.
			var reserve: float = 1.5 * state.cost if offense > 0 and rules.canFade(view) else 0.0
			return minf(distance, 6) * 3.5 - threat * 0.35 - reserve
		"turtle":
			var shelter := rules._cover_penalty(view) + (14 if _edge(view) else 0)
			return shelter + distance * 3.4 - threat * 0.9
		"tactician", "shark":
			var score := 0.0
			if not focus.is_empty() and rules.shieldQuad(view, focus) == 2:
				score -= 5
			if persona.id == "shark":
				score += minf(distance, 6) * 2.0 + (5 if _edge(view) else 0) - threat * 0.25
			return score
	return 0.0


func _nearest(view: Dictionary, ships: Array) -> float:
	var distance := INF
	for ship in ships:
		distance = minf(distance, rules.hdist(view, ship))
	return distance


func _objective_cost(view: Dictionary, enemies: Array) -> float:
	var objective = rules.B.get("obj")
	if objective == null:
		return 0.0
	match objective.type:
		"hold":
			return rules.hdist(view, objective.hex) * 1.6
		"break":
			return maxf(0.0, objective.exitC - view.q - floorf(view.r / 2.0)) * 6.0
		"defend":
			return maxf(0.0, rules.hdist(view, objective.hex) - 3.0) * 1.2
		"intercept":
			var transports := enemies.filter(func(enemy): return rules.jt(enemy.get("transport")))
			return 0.0 if transports.is_empty() else _nearest(view, transports) * 2.5
		"hunt":
			for enemy in enemies:
				if rules.jt(enemy.get("flagship")):
					return rules.hdist(view, enemy) * 2.5
	return 0.0


func _fire(ship: Dictionary) -> void:
	for i in range(ship.weapons.size()):
		var weapon: Dictionary = ship.weapons[i]
		var best: Dictionary = {}
		var best_value := 0.0
		var can_focus := false
		var targets := 0
		for target in rules.alive("enemy"):
			if not rules.canFire(ship, weapon, target):
				continue
			var hit := rules.expectedVs(ship, weapon, target)
			var value: float = hit.hull + hit.shield * 0.3 + (20.0 if hit.hull >= target.hp else 0.0)
			if persona != null:
				targets += 1
				can_focus = can_focus or is_same(target, last_target)
				if persona.disciplined() and is_same(target, focus):
					value *= 1.65
				value += persona.mistake()
			if value > best_value:
				best = target
				best_value = value
		if persona != null:
			if can_focus and targets > 1:
				persona.count("combat", "focus", is_same(best, last_target))
			if not best.is_empty():
				_persona_shot(ship, i, best)
		elif not best.is_empty():
			rules.fireWeapon(ship, i, best)
		if rules.B.over:
			return


func _persona_shot(ship: Dictionary, index: int, target: Dictionary) -> void:
	var opts := {}
	var sections := rules.CALLED_SECS.filter(func(section): return rules.calledOk(target, section))
	if not sections.is_empty():
		var called := false
		match persona.id:
			"novice": called = persona.chance(0.025)
			"casual": called = persona.chance(0.12)
			"tactician", "shark", "kiter":
				var gun: Dictionary = ship.weapons[index]
				called = rules.hitChance(ship, gun, target) >= 70 and rules.expectedVs(ship, gun, target).hull < target.hp
		if called:
			opts.called = "eng" if persona.id == "kiter" and sections.has("eng") else sections[0]
		persona.count("combat", "called-shot", called)
	last_target = target
	firing_rounds[rules.B.round] = true
	rules.fireWeapon(ship, index, target, opts)
