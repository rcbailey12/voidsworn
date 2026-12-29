extends RefCounted
## Player policy from sim3d.js. All actions and evaluations go through the live rules.

const Rules = preload("res://rules/rules.gd")
const Persona = preload("res://rules/sim/sim_personas.gd")

var rules: Rules
var command_enabled := true
var brace_enabled := true
var lock_react := false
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


func pick_activation(players: Array) -> Dictionary:
	var lock := _lock() if lock_react and players.size() > 1 else {}
	if lock.is_empty(): return players[0]
	var best: Dictionary = players[0]; var best_threat := 0.0
	for ship in players:
		var threat := _blast_threat(ship, lock)
		if threat > best_threat: best_threat = threat; best = ship
	return best
func bot_turn() -> int:
	var activations := 0; rules.swarmPhase("player"); rules.flush_deferred()
	for _i in range(40):
		var pending := [] if rules.B.over else rules.caps("player").filter(func(u): return not rules.jt(u.get("activated")))
		if pending.is_empty(): break
		var ship: Dictionary = pick_activation(pending); activations += 1; _activate_ship(ship, true); ship.activated = true
	return activations
func bot_unit(ship: Dictionary) -> void: _activate_ship(ship, false)
func _activate_ship(ship: Dictionary, classic: bool) -> void:
	if rules.B.over or ship.dead:
		return
	if rules.canStance(ship):
		rules.aiStance(ship)
	bot_command()
	if rules.B.over or ship.dead:
		return
	_use_ability(ship, false)
	if not ship.isSq:
		var may_ram := _ram_safe(ship)
		if persona == null:
			if may_ram: rules.tacticRam(ship)
		elif rules.ramInfo(ship) != null:
			var rammed := false
			if may_ram and persona.id == "brawler": rammed = rules.ramUnit(ship)
			elif may_ram and persona.id not in ["turtle", "kiter"]: rammed = rules.tacticRam(ship)
			persona.count("combat", "ram", rammed)
	if rules.B.over or ship.dead or not _move(ship, classic):
		return
	_fire_or_brace(ship)
	if rules.B.over or ship.dead or ship.isSq:
		return
	if rules.canFade(ship):
		var can_fade: bool = ship.get("postFire", false) and rules.postFireMp(ship) >= 1
		var lock := _lock() if lock_react else {}
		var route: Variant = null if lock.is_empty() else rules.fadeRoute(ship)
		var faded := rules.fadeMove(ship) if lock.is_empty() or (route is Dictionary and not _in_lock(ship, route, lock)) else false
		if persona != null and can_fade:
			persona.count("combat", "fade", faded)
	ship.activated = true

func _lock() -> Dictionary: return rules.B.locked_blast if rules.B is Dictionary and rules.B.get("locked_blast") is Dictionary and rules.B.locked_blast.get("center") is Dictionary else {}
func _in_lock(ship: Dictionary, st: Dictionary, lock: Dictionary) -> bool: return not lock.is_empty() and rules.hdist(rules.posView(ship, st.q, st.r, st.get("f", ship.facing)), lock.center) <= 1
func _find_unit(list, id) -> Dictionary:
	for u in list:
		if rules.js_eq(u.id, id) and not rules.jt(u.get("dead")): return u
	return {}
func _blast_hull_est(view: Dictionary, lock: Dictionary) -> float:
	if lock.is_empty() or rules.hdist(view, lock.center) > 1: return 0.0
	var shooter := _find_unit(rules.B.units, lock.get("shooter"))
	if shooter.is_empty(): return 0.0
	var raw: float = rules.novaDamage(shooter, view, lock.center)
	return maxf(0.0, (raw - minf(float(rules.z0(view.get("shp"))), raw * 0.7)) * (1.0 - float(rules.z0(view.get("armor"))) * 0.7) * rules.braceMul(view))
func _blast_threat(view: Dictionary, lock: Dictionary) -> float:
	var hull := _blast_hull_est(view, lock)
	return 0.0 if hull <= 0.0 else hull * 1.5 + (60.0 if hull >= float(view.hp) else 0.0)
func _can_kill_unit(ship: Dictionary, shooter_id) -> bool:
	var target := _find_unit(rules.alive("enemy"), shooter_id); var hull := 0.0
	for w in ([] if target.is_empty() else ship.weapons):
		if rules.canFire(ship, w, target): hull += float(rules.expectedVs(ship, w, target).hull)
	return not target.is_empty() and hull >= float(target.hp)
func _ram_safe(ship: Dictionary) -> bool:
	var lock := _lock() if lock_react else {}
	var info: Variant = null if lock.is_empty() else rules.ramInfo(ship)
	if not (info is Dictionary) or info.path.is_empty() or not _in_lock(ship, info.path.back(), lock): return true
	return rules.js_eq(info.t.id, lock.get("shooter")) and float(rules.ramRunEstimate(ship, info).dmg) >= float(info.t.hp) and not rules._death_save_ready(info.t)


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
	if lock_react and arg != null and ship.get("ab") == "blink":
		var lock := _lock()
		var dest: Variant = null if lock.is_empty() else rules.autoBlink(ship)
		if dest is Dictionary and _in_lock(ship, dest, lock):
			var safe: Array = rules.blinkHexes(ship).filter(func(h): return not _in_lock(ship, h, lock))
			arg = {"hex": safe[0]} if _in_lock(ship, ship, lock) and not safe.is_empty() else null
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
	var lock := _lock() if lock_react else {}
	var kill_shooter := not lock.is_empty() and _can_kill_unit(ship, lock.get("shooter"))
	var brace := false if kill_shooter else (brace_enabled and rules.botShouldBrace(ship))
	var lock_brace := false
	if not kill_shooter and not lock.is_empty() and brace_enabled and rules.canOrder(ship, "brace"):
		var blast_dmg := _blast_hull_est(ship, lock)
		if blast_dmg > 0.0:
			lock_brace = blast_dmg >= ship.hp * 0.35 or rules.evalThreat(ship, rules.alive("enemy")) + blast_dmg > maxf(10.0, ship.hp * 0.5)
			brace = brace or lock_brace
	if persona != null and brace_enabled and rules.canOrder(ship, "brace"):
		match ("novice" if kill_shooter else persona.id):
			"novice": brace = false
			"casual": brace = brace and persona.chance(0.65)
			"turtle": brace = lock_brace or rules.evalThreat(ship, rules.alive("enemy")) > 3
			"tactician", "shark":
				var foes := rules.alive("enemy")
				var threat := rules.evalThreat(ship, foes)
				brace = lock_brace or (threat > maxf(7, ship.hp * 0.4) and rules.evalOffense(ship, rules.readyList(ship), foes) < threat * 0.65)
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
	var lock := _lock() if lock_react else {}
	if not lock.is_empty():
		var safe := states.filter(func(st): return not _in_lock(ship, st, lock))
		if not safe.is_empty(): states = safe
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
		if not lock.is_empty(): score -= _blast_threat(view, lock)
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
	var lock := _lock() if lock_react else {}
	var threat_in_lock := not lock.is_empty() and rules.caps("player").any(func(u): return rules.hdist(u, lock.center) <= 1)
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
			if not lock.is_empty() and rules.js_eq(target.id, lock.get("shooter")):
				value += 80.0 if hit.hull >= target.hp else (12.0 if threat_in_lock else 0.0)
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
