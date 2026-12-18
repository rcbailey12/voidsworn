extends SceneTree

const API = preload("res://rules/battle_api.gd")
const Campaign = preload("res://campaign/campaign.gd")
const Rules = preload("res://rules/rules.gd")
const SimBattle = preload("res://rules/sim/sim_battle.gd")
const GUARD = preload("res://tools/ci/check_guard.gd")

var api := API.new()
var r: Rules
var c := Campaign.new()
var failures := 0


func _init() -> void:
	GUARD.arm(self, "rules_2205_test")
	var error := api.load_rules()
	if error == "":
		error = c.load_tables()
	if error != "":
		printerr(error)
		quit(2)
		return
	r = api.R
	c.persist_on = false
	_offers()
	_warlord()
	_wall()
	_breach()
	_post_fire()
	_orders()
	_ledger()
	_bonus_salvo()
	_bot_defense()
	_symmetry()
	_h5()
	_shields()
	_determinism()
	_kill_and_arc()
	_empty_rounds()
	_escapes()
	_threats()
	_planned_aim()
	_breakthrough()
	_board_activation()
	_reassembly_credit()
	print("rules_2205: ", failures, " failures")
	quit(0 if failures == 0 else 1)


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
	print(("PASS " if ok else "FAIL ") + label)


func setup(admiral: String, fac: String, fleet: Array, picks: Array = [], capstone = null,
		enemies: Array = ["h_picket", "h_vanguard"], foe := "hegemony") -> void:
	api.new_battle_scenario({"seed": 7, "fac": foe, "enemies": enemies, "fac_player": fac,
		"fleet": fleet, "admiral": admiral, "lineage": {"id": admiral, "picks": picks, "capstone": capstone},
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1, "undo": true})
	r.B.terrain.clear()


func at(u: Dictionary, q: int, y: int, facing := 0) -> void:
	u.merge({"q": q, "r": y, "facing": facing}, true)


func move_to(u: Dictionary, q: int, y: int) -> bool:
	for state in r.computeReach(u).states:
		if state.q == q and state.r == y and not state.path.is_empty():
			r.moveUnit(u, state)
			return true
	return false


func api_move_to(u: Dictionary, q: int, y: int) -> bool:
	for state in api.reach(u.id):
		if state.q == q and state.r == y and not state.path.is_empty():
			return api.move(u.id, state)
	return false


func _offers() -> void:
	c.newRun("aelith", "ithar", {})
	var good := true
	for seed in range(32):
		c.seed_rng(seed)
		var ship: Dictionary = c.newShip("i_wisp", true)
		c._offer_perks(ship)
		for perk in ship.cap.perks + ship.cap.offer:
			if perk in ["broad", "stubborn", "wing", "lanceadept"]:
				good = false
	check(not c._captain_perk_pool(c.newShip("i_carrier")).has("rapid"), "W1 launch cooldown is already at its floor")
	c.META.mastery["aelith"] = c.masteryThresholds("aelith")[-1]
	for seed in range(16):
		c.seed_rng(seed)
		c.newRun("aelith", "ithar", {})
		var flag: Dictionary = c.flagshipOf()
		for perk in flag.cap.perks:
			if perk == "stubborn" or (perk == "rapid" and c.HULLS[flag.tpl].ab == "launch"): good = false
	check(good and not c._captain_perk_pool(c.newShip("b_drone")).has("deflector"), "W1 veteran and promotion offers exclude dead perks")
	c.RUN.fleet = [c.newShip("i_wisp")]
	c.RUN.patrons = ["iron", "storm"]
	check(not c.boonOfferPool("iron").has("i_brace") and not c.boonOfferPool("iron").has("i_wall"), "W7 a Glasswright fleet cannot use Brace boons")
	c.RUN.fleet.append(c.newShip("warden"))
	check(c.boonOfferPool("iron").has("i_brace"), "W7 a captured ship can make a Brace offer useful")
	c.RUN.fleet = [c.newShip("warden")]
	var fit := true
	for seed in range(24):
		c.seed_rng(seed)
		var hunter: Dictionary = c.newHunter("chorus")
		fit = fit and not hunter.weak.has("ion") and not hunter.weak.has("torp")
		hunter.seen = {"torp": 100, "lance": 100}
		var adapt = c.hunterAdapt(true, hunter)
		fit = fit and adapt not in ["pd", "shields"]
	check(fit, "W6 the rival does not learn counters for missing weapons or shields")


func _warlord() -> void:
	setup("grax", "corsair", ["c_marauder"], [], 1)
	var p: Dictionary = r.caps("player")[0]
	var e: Array = r.caps("enemy")
	at(p, 8, 8)
	at(e[0], 9, 9)
	at(e[1], 11, 8, 3)
	p.crew = 100; p.crewMax = 100
	e[0].crew = 100; e[1].crew = 100
	var used := api.command()
	var first := api_move_to(p, 9, 8) and api.board(p.id, e[0].id)
	var blocked := r.boardTargets(p).is_empty()
	var second := api_move_to(p, 10, 8) and not r.boardTargets(p).has(e[0]) and api.board(p.id, e[1].id)
	var exhausted := r.boardTargets(p).is_empty()
	r.B.round += 1
	r.startSideTurn("player")
	check(used and first and blocked and second and exhausted and not p.has("treeWarlord") and not p.has("warlordBoard"),
		"W2 two moves, two distinct targets, then a clean next round")


func _wall() -> void:
	setup("maren", "hegemony", ["h_picket"], ["A:1:0"])
	var p: Dictionary = r.caps("player")[0]
	var e: Dictionary = r.caps("enemy")[0]
	r.useCommand("player")
	var w := r.mkWeapon("laser", "F", {})
	r.applyHit(e, w, p, 1.0, 0)
	var intact: bool = not r.jt(r.B.tr.bellUsed)
	p.shp = 0.0; r.syncShields(p)
	var hit := r.applyHit(e, w, p, 50.0, 0)
	check(intact and r.jt(r.B.tr.bellUsed) and hit.hull == 0, "W3 a shield-only hit does not spend the Chime")

	setup("khepra", "deathless", ["d_jackal", "d_jackal"], ["A:0:0"])
	var fleet := r.caps("player")
	r.useCommand("player")
	r.B.treePlate = {"id": fleet[0].id, "r": r.B.round}
	var levels := true
	for tier in range(3):
		r.B.cmd.tier = tier
		levels = levels and is_equal_approx(r.cmdTaken(fleet[0]), 0.35 - 0.1 * tier)
		levels = levels and is_equal_approx(r.cmdTaken(fleet[1]), 0.85 - 0.1 * tier)
	check(levels, "W4 both damage cuts follow the wall tier without a shieldless bonus")


func _breach() -> void:
	setup("vorn", "hegemony", ["h_picket"], ["A:2:1"])
	var p: Dictionary = r.caps("player")[0]
	var e: Dictionary = r.caps("enemy")[0]
	e.sec = null
	e.weapons = [r.mkWeapon("laser", "F", {})]
	e.weapons[0].off = 0
	e.shp = 0.0; r.syncShields(e)
	var w := r.mkWeapon("laser", "F", {})
	p.m3CritNext = 1
	r.applyHit(p, w, e, 20.0, 0)
	var outside := not r.jt(e.weapons[0].get("off"))
	r.useCommand("player")
	p.m3CritNext = 1
	r.applyHit(p, w, e, 20.0, 0)
	check(outside and r.jt(e.weapons[0].get("off")), "W5 a crit silences a section only during the strike round")


func _post_fire() -> void:
	setup("vex", "voidsworn", ["warden"])
	var p: Dictionary = r.caps("player")[0]
	var ok := true
	for ab in ["evasive", "overburn", "phase"]:
		p.merge({"ab": ab, "abCd": 0, "postFire": true, "mp": 10, "postMp": 0}, true)
		ok = ok and not r.canAbility(p)
		p.postMp = 1
		ok = ok and r.useAbility(p) and r.postFireMp(p) > 1
	check(ok, "W8 movement abilities do not spend a cooldown for movement the ship cannot use")


func _orders() -> void:
	setup("vex", "voidsworn", ["warden"])
	var p: Dictionary = r.caps("player")[0]
	at(p, 8, 8)
	var moved := move_to(p, 9, 8)
	var before = r.UNDO
	var info: Dictionary = api.ui_info(p.id).orders
	var ok := not info.has("full") and not info.has("lock") and not info.has("helm")
	for order in ["full", "lock", "helm", "bad"]:
		ok = ok and not r.canOrder(p, order)
		r.giveOrder(p, order)
	p.weapons[0].fired = true
	r.giveOrder(p, "brace")
	check(ok and moved and before != null and is_same(before, r.UNDO) and r.B.usage.ord.is_empty(),
		"B1 refused orders are not advertised, tracked or charged against undo")


func _ledger() -> void:
	setup("vex", "voidsworn", ["penitent", "warden"], ["C:0:0"])
	var p := r.caps("player")
	var e: Array = r.caps("enemy")
	at(p[0], 8, 8); at(p[1], 8, 9)
	at(e[0], 10, 8, 3); at(e[1], 24, 8, 3)
	for ship in p:
		ship.weapons = [r.mkWeapon("autocannon", "T", {})]
		ship.weapons[0].acc = 500
		ship.weapons[0].dmg = 1
		ship.weapons[0].merge({"shots": 1, "fired": false, "off": 0, "cdLeft": 0}, true)
	r.fireWeapon(p[1], 0, e[0])
	r.fireWeapon(p[0], 0, e[0])
	check(r.jt(r.B.tr.ledgerUsed) and r.jt(p[1].weapons[0].fired), "B2 the Ledger repeats a spent gun and keeps it spent")


func _bonus_salvo() -> void:
	for row in [["voice", "chorus", "b_drone", [], 0, "voice:cap:0"],
			["vorn", "hegemony", "h_picket", [], 1, "vorn:cap:1"],
			["vesh", "corsair", "c_hulk", ["A:1:1"], null, "vesh:A:1:1"]]:
		setup(row[0], row[1], [row[2]], row[3], row[4])
		var p: Dictionary = r.caps("player")[0]
		var e: Dictionary = r.caps("enemy")[0]
		at(p, 8, 8); at(e, 10, 8, 3)
		p.hp *= 0.5   # Welded Fight needs a successful repair before its shot.
		p.weapons = [r.mkWeapon("bioplasma", "T", {})]
		p.weapons[0].merge({"fired": true, "cdLeft": 2, "off": 0, "acc": 500, "dmg": 1}, true)
		var used := r.useCommand("player")
		check(used and r.B.get("treeStats", {}).get(row[5], 0) > 0 and p.weapons[0].fired and p.weapons[0].cdLeft == 2,
			"M2 %s's follow-up can fire a spent mount without reloading it" % row[0])


func _bot_defense() -> void:
	setup("vex", "voidsworn", ["warden"])
	var p: Dictionary = r.caps("player")[0]
	var e: Dictionary = r.caps("enemy")[0]
	at(p, 8, 8); at(e, 10, 8, 3)
	e.weapons = [r.mkWeapon("battery", "T", {})]
	e.weapons[0].merge({"dmg": 100, "fired": false, "cdLeft": 0, "off": 0}, true)
	p.merge({"ab": "surge", "abCd": 0, "shp": p.shMax}, true)
	var full := r.botAbility(p, false) == null
	p.shp -= 1.0; r.syncShields(p)
	check(full and r.botAbility(p, false) != null and r.botShouldBrace(p), "W10 bot conserves shield surge and braces against heavy fire")


func _symmetry() -> void:
	setup("ashgrove", "voidsworn", ["reliquary"], [], null, ["reliquary"], "voidsworn")
	var p: Array = r.caps("player")
	var e: Array = r.caps("enemy")
	var pcar: Dictionary = p[0]; var ecar: Dictionary = e[0]
	for u in r.alive():
		if u.isSq: u.dead = true
	ecar.ab = ""; var bomber_p = r.wingKind(pcar)
	ecar.ab = "launch"; pcar.ab = ""; var bomber_e = r.wingKind(ecar)
	pcar.ab = "launch"
	r.startSideTurn("player")
	r.startSideTurn("enemy")
	check(bomber_p == "bomber" and bomber_e == bomber_p, "H1 identical anti-capital wing selection")
	check(r.squadronsOf(pcar).size() == 1 and r.squadronsOf(ecar).size() == 1 and r.B.usage.ab.get("launch") == 1,
		"B3/H5 automatic launch is counted and happens at turn start on both sides")


func _h5() -> void:
	setup("vex", "voidsworn", ["warden"], [], null, ["warden"], "voidsworn")
	var p: Dictionary = r.caps("player")[0]
	var e: Dictionary = r.caps("enemy")[0]
	at(p, 8, 8); at(e, 20, 8, 3)
	var near_p: String = r.hkey(8, 10); var near_e: String = r.hkey(20, 10)
	r.B.terrain = {near_p: "rock", near_e: "rock"}
	r.clearSpawns()
	check(r.B.terrain.is_empty(), "H5 both spawn clearances reach two hexes")
	var chosen := -1
	for seed in range(80):
		r.rng.rnd_seed(seed)
		var roll := r.rnd()
		if roll >= 0.2 and roll < 0.35:
			chosen = seed
			break
	for unit in [p, e]:
		unit.reanimate = true
		unit.hp = 0
		r.rng.rnd_seed(chosen)
		r.killUnit(unit, null)
	check(chosen >= 0 and p.get("reanimated") and e.get("reanimated"), "H5 the same reanimation draw works on both sides")


func _shields() -> void:
	var sim := SimBattle.new()
	check(sim._shield_total({"shp": 12, "sh": [10, 8, 5, 8]}) == 12.0, "H3 sim telemetry reads the shield pool")
	setup("mirelle", "ithar", ["i_carrier", "i_wisp"], ["A:0:0"])
	var p := r.caps("player")
	p[0].shMax = 20.0; p[1].shMax = 20.1
	p[0].shp = p[0].shMax; p[1].shp = p[1].shMax
	for ship in p: r.syncShields(ship)
	var catches := func(ship): return ship.sh.reduce(func(total, v): return total + v, 0)
	check(catches.call(p[0]) > catches.call(p[1]) and r.useCommand("player") and r.B.treeWeakShip.id == p[0].id,
		"H3 the Weak Side chooses by pool even when side catches disagree")


func _determinism() -> void:
	var left := Rules.new(); var right := Rules.new(); var control := Rules.new()
	left.rng.rnd_seed(77); right.rng.rnd_seed(123); control.rng.rnd_seed(77)
	right.rnd()
	right.startBattle({})
	check(left.rnd() == control.rnd() and left.not_ported == "" and right.not_ported != "", "H6 RNG and bad seed cannot cross rules instances")
	var captain := preload("res://rules/captain_data.gd")
	check(captain.identity_hash("abc") == 0x1a47e90b and r._sorted_keys({"z": 1, "a": 2}) == ["a", "z"], "M4 stable identity hash and key order")


func _kill_and_arc() -> void:
	check(r.killCauseOf(r.mkWeapon("bombs", "T", {}), null) == "big", "M1 bomber deaths use a bomb blast")
	var mounts: Array = r.HULLS.c_reaver.w
	check(mounts == [["torp", "F"], ["scatter", "T"]] and c.HULLS.c_reaver.w == mounts
		and not r.inArc({"q": 8, "r": 8, "facing": 0}, {"q": 7, "r": 8}, "R"),
		"M5 the Reaver's spine turrets share one symmetric Scatter mount")


# Issue 3728. Use the same stepped queue as the scene, including a saved
# round in which the last hull has just burned out.
func _empty_rounds() -> void:
	setup("matriarch", "chorus", ["b_brood"], ["B:0:1"])
	check(r.treeHas("broodReserve") and api.phase == "player" and api._pendingP().size() == 1,
		"Reserve leaves a lone Chorus carrier deployable")
	setup("nekhet", "deathless", ["d_jackal"], [], null, ["h_picket", "h_picket"])
	var ship: Dictionary = r.caps("player")[0]
	ship.pflag = false
	ship.hp = 1
	ship.st.fire = 1
	ship.st.fireDmg = ship.maxHp  # Lethal even after Eclipse regeneration.
	r.B.legion.player.max = 1
	r.B.cp0 = null
	api.round_saves = true
	for e in r.caps("enemy"): e.activated = true
	api.end_activation(ship.id)
	var snap := api.take_round_snapshot()
	check(api.phase == "enemy" and ship.dead and ship.riseAt == 3 and snap.get("round") == 2,
		"Round two burnout sends play to the enemy while the last wreck waits")
	if not snap.is_empty():
		for restored in [false, true]:
			if restored:
				check(api.restore_round(snap.bytes, snap.size, snap.fp) == "" and api.phase == "enemy",
					"Continue sends the empty round to the same enemy batch")
			var activations := 0
			for i in 5:
				if api.phase != "enemy": break
				for event in api.step():
					if event.t == "activation" and event.side == "enemy": activations += 1
			check(activations == 2 and api.phase == "player" and r.B.round == 3 and api._pendingP().size() == 1
				and api.unit(ship.id).risen == 3, "Both enemies act once and the wreck returns (restore %s)" % restored)
	api.round_saves = false
	for kind in ["battle", "boss"]:
		setup("vex", "voidsworn", ["warden"])
		r.caps("player")[0].treeOff = 1
		r.B.cfg.kind = kind
		r.B.campaign = true
		api._prep()
		for i in (API.MAX_EMPTY_ROUNDS + 1) * 2:
			if api.phase != "enemy": break
			api.step()
		var want_result := "loss" if kind == "boss" else "retreat"
		check(api.phase == "over" and api.battle_result() == want_result and bool(r.B.get("withdraw", false)) == (kind != "boss")
			and r.B.round <= API.MAX_EMPTY_ROUNDS + 1,
			"A permanently missing deployment settles cleanly as %s for %s" % [want_result, kind])
	# Classic mode: a captured ship becoming the sole survivor must reset activated on the next round.
	api.new_battle_scenario({"seed": 7, "fac": "hegemony", "enemies": ["h_picket", "h_picket"], "fac_player": "voidsworn",
		"fleet": ["warden"], "admiral": "vex", "lineage": {"id": "vex", "picks": [], "capstone": null},
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1, "undo": true, "alt": false})
	r.B.terrain.clear()
	var captor: Dictionary = r.caps("player")[0]
	var prize: Dictionary = r.caps("enemy")[0]
	captor.dead = true
	captor.hp = 0
	prize.side = "player"
	prize.captured = true
	prize.activated = true
	prize.mp = 0
	prize.turnsLeft = 0
	api.end_turn()
	for i in 12:
		if api.phase != "enemy": break
		api.step()
	check(api.phase == "player" and not prize.activated and api._pendingP().size() == 1 and api._pendingP()[0].id == prize.id,
		"Classic mode resets a captured sole survivor's activation at the next round")


func _escapes() -> void:
	for escorts in [0, 1]:
		for objective in ["hunt", "intercept"]:
			setup("vex", "voidsworn", ["warden"])
			var enemies := r.caps("enemy")
			enemies[1].dead = escorts == 0
			var target: Dictionary = enemies[0]
			if objective == "hunt":
				target.flagship = true
				r.B.obj = {"type": "hunt", "rounds": 1}
				r.B.round = 2
				r.objectiveTick([])
			else:
				target.transport = true
				r.B.obj = {"type": "intercept", "need": 1, "total": 1, "exitR": target.r}
				r.objAfterMove(target)
			var cause := "flagship_escaped" if objective == "hunt" else "convoy_escaped"
			check(target.get("fled") and r.B.over == "win" and r.B.get("partial") and r.end_cause == cause,
				"%s escape pays partial rewards with %d escorts" % [objective, escorts])


func _threats() -> void:
	setup("vex", "voidsworn", ["warden"], [], null, ["warden"], "voidsworn")
	var warden: Dictionary = r.caps("enemy")[0]
	warden.weapons[0].off = 2
	var threat := api.threat_both(warden.id)
	check(warden.weapons[1].k == "flak" and r.weaponReady(warden.weapons[1]) and threat.dmg.is_empty()
		and threat.n.is_empty() and threat.attackers.is_empty(), "A Warden with only flak threatens no capital")
	setup("vex", "voidsworn", ["warden"], [], null, ["reliquary"], "voidsworn")
	var carrier: Dictionary = r.caps("enemy")[0]
	var wing: Dictionary = r.squadronsOf(carrier)[0]
	at(carrier, 7, 8)
	at(wing, 8, 8)
	wing.mp = 0
	var destination := r.hkey(10, 8)
	threat = api.threat_both(wing.id)
	check(threat.attackers.get(destination) == [wing.id] and threat.n.get(destination) == 1 and wing.mp == 0,
		"A spent wing projects next turn's movement once without moving")


func _planned_aim() -> void:
	setup("maren", "hegemony", ["h_picket", "h_picket", "h_picket"], ["B:0:0"])
	var fleet := r.caps("player")
	var ship: Dictionary = fleet[0]
	var target: Dictionary = r.caps("enemy")[0]
	at(ship, 8, 8)
	at(fleet[1], 9, 7)
	at(fleet[2], 9, 9)
	at(target, 12, 8, 3)
	var move := {}
	for state in api.reach(ship.id):
		if state.q == 9 and state.r == 8 and state.f == 0:
			move = state
			break
	check(not move.is_empty(), "Formation move is legal")
	if move.is_empty(): return
	var dice: int = r.rng.rng_s
	var planned := api.preview_fire_at(ship.id, 0, target.id, move)
	at(fleet[2], 6, 9)
	var alone := api.preview_fire_at(ship.id, 0, target.id, move)
	at(fleet[2], 9, 9)
	check(planned.bears and planned.hit == alone.hit + 10 and not ship.get("treeFormation") and dice == r.rng.rng_s,
		"Formation needs two other hulls and a preview spends no dice")
	check(api.move(ship.id, move) and planned.hit == api.preview_fire(ship.id, 0, target.id).hit,
		"Formation odds survive committing the move")
	setup("sable", "corsair", ["c_reaver"])
	ship = r.caps("player")[0]
	target = r.caps("enemy")[0]
	at(ship, 8, 8)
	at(target, 10, 8, 3)
	var base := r.hitChance(ship, ship.weapons[1], target)
	var torpedo := r.hitChance(ship, ship.weapons[0], target)
	ship.m3AimR = r.B.round
	var forecast: Dictionary = r.previewVolley(ship, [1], target)[1]
	check(forecast.hit == base + 10 and r.hitChance(ship, ship.weapons[1], target, true) == base
		and r.hitChance(ship, ship.weapons[0], target) == torpedo, "Sable boosts direct fire only")
	api.take_events()
	api.fire(ship.id, 1, target.id)
	var shots := api.take_events().filter(func(e): return e.t == "fire" and e.unit == ship.id)
	check(shots.size() == 1 and shots[0].hc == forecast.hit, "Sable preview equals live hit odds")
	# Grax Pack Closes: a lone ship moving 1 hex during Surge must not count its own original hex as an adjacent ally.
	setup("grax", "corsair", ["c_reaver"], ["A:1:0"])
	ship = r.caps("player")[0]
	target = r.caps("enemy")[0]
	at(ship, 8, 8)
	at(target, 11, 8, 3)
	r.B["cmd"] = {"id": "surge", "round": r.B["round"]}
	var gmove := {}
	for state in api.reach(ship.id):
		if state.q == 9 and state.r == 8 and state.f == 0:
			gmove = state
			break
	check(not gmove.is_empty(), "Grax 1-hex move is legal")
	if not gmove.is_empty():
		var gprev := api.preview_fire_at(ship.id, 1, target.id, gmove)
		check(api.move(ship.id, gmove) and gprev.hit == api.preview_fire(ship.id, 1, target.id).hit,
			"Pack Closes preview does not count the moving ship's own starting hex")
	# Chorus Deep Throat: a moving Chorus flagship keeps its own +10 aim aura even when moving >2 hexes from its start.
	setup("matriarch", "chorus", ["b_spitter"], ["C:0:1"])
	ship = r.caps("player")[0]
	ship["pflag"] = true
	ship["mp"] = 5
	target = r.caps("enemy")[0]
	at(ship, 6, 8)
	at(target, 12, 8, 3)
	var cmove := {}
	for state in api.reach(ship.id):
		if state.q == 9 and state.r == 8 and state.f == 0:
			cmove = state
			break
	check(not cmove.is_empty(), "Chorus flagship 3-hex move is legal")
	if not cmove.is_empty():
		var cprev := api.preview_fire_at(ship.id, 0, target.id, cmove)
		check(api.move(ship.id, cmove) and cprev.hit == api.preview_fire(ship.id, 0, target.id).hit,
			"Deep Throat preview keeps the flagship's own aura across a >2-hex move")


func _breakthrough() -> void:
	for action in ["ram", "command", "fatal ram"]:
		setup("vex", "voidsworn", ["penitent"])
		var ship: Dictionary = r.caps("player")[0]
		at(ship, 8, 8)
		at(r.caps("enemy")[0], 10, 8, 3)
		r.B.obj = {"type": "break", "exitC": 13, "need": 1}
		if action == "command":
			r.treeStepToward(ship, {"q": 9, "r": 8}, 1)
		else:
			if action == "fatal ram":
				ship.hp = 1
				ship.shp = 0
				r.syncShields(ship)
			check(r.ramUnit(ship), "Ram reaches the exit")
		if action == "fatal ram":
			check(ship.dead and not ship.get("exited"), "Recoil deaths cannot jump clear")
		else:
			check(ship.get("exited") and r.end_cause == "breakthrough", action + " earns a surviving exit")


func _board_activation() -> void:
	setup("vex", "voidsworn", ["warden", "warden"])
	var fleet := r.caps("player")
	var target: Dictionary = r.caps("enemy")[0]
	at(fleet[0], 7, 8)
	at(fleet[1], 9, 8)
	at(target, 10, 8, 3)
	api.take_events()
	var version := api.version
	check(not api.board(fleet[0].id, target.id) and r.B.get("activeUnit") == null
		and api.take_events().is_empty() and api.version == version, "Rejected boarding claims no activation")
	check(api.board(fleet[1].id, target.id), "A different ship can immediately board")


func _reassembly_credit() -> void:
	setup("vex", "voidsworn", ["warden", "harrow"], [], null, ["d_jackal"], "deathless")
	var fleet := r.caps("player")
	var wreck: Dictionary = r.caps("enemy")[0]
	r.B.legion.enemy.max = 1
	for ship in fleet:
		var hit := r._combat_hull(wreck, wreck.hp, r._combat_source(ship, ship.weapons[0]))
		r.killUnit(wreck, ship, false, hit)
		if ship == fleet[0]:
			check(ship.kills == 1 and wreck.get("riseAt") == 2, "First kill is provisional")
			r.B.round += 1
			r.legionTurn("enemy")
			check(ship.kills == 0 and not wreck.has("killedBy") and not wreck.has("killCause"),
				"Reassembly reverses provisional credit and clears attribution")
	check(wreck.killedBy == fleet[1].name and fleet[1].kills == 1 and not r.B.combat_events[0].is_killing_blow
		and r.B.combat_events[1].is_killing_blow, "Only the second attacker owns the final kill")
	c.newRun("vex", "voidsworn", {})
	c.RUN.fleet = r.RUN.fleet
	c.B = r.B
	c.finishBattle("win")
	for i in 2:
		var row: Dictionary = r.B.ship_rollups[fleet[i].id]
		check(row.kills == i and fleet[i].ship.car.kills == i and row.captain_xp == 8 + i * 12,
			"Report, career and captain XP agree for attacker %d" % i)

	# Fire can retain an origin in the report, but queueDeath passes no attacker.
	setup("vex", "voidsworn", ["warden"], [], null, ["d_jackal"], "deathless")
	var attacker: Dictionary = r.caps("player")[0]
	wreck = r.caps("enemy")[0]
	r.B.legion.enemy.max = 1
	attacker.kills = 1
	r._combat_status(wreck, "fire", r._combat_source(attacker, attacker.weapons[0]))
	r.queueDeath(wreck, [], r._combat_tick(wreck, "fire", "Fire", wreck.hp))
	r.flush_deferred()
	r.B.round += 1
	r.legionTurn("enemy")
	check(not wreck.dead and attacker.kills == 1 and r.B.ship_rollups[attacker.id].kills == 0,
		"Undoing a burn-out cannot take an unrelated unit kill")
	setup("vex", "voidsworn", ["warden"], [], null, ["d_jackal"], "deathless")
	attacker = r.caps("player")[0]
	wreck = r.caps("enemy")[0]
	r.B.legion.enemy.max = 1
	r.killUnit(wreck, attacker)
	r.B.round += 1
	r.legionTurn("enemy")
	check(not wreck.dead and attacker.kills == 0, "A kill without a fatal hit also reverses on reassembly")

	# Wing kills roll up to the carrier in the report and to the wing on the board.
	setup("ashgrove", "voidsworn", ["reliquary"], [], null, ["d_jackal"], "deathless")
	var carrier: Dictionary = r.caps("player")[0]
	var wing: Dictionary = r.squadronsOf(carrier)[0]
	wreck = r.caps("enemy")[0]
	r.B.legion.enemy.max = 1
	carrier.kills = 1
	var fatal := r._combat_hull(wreck, wreck.hp, r._combat_source(wing, wing.weapons[0]))
	r.killUnit(wreck, wing, false, fatal)
	r.B.round += 1
	r.legionTurn("enemy")
	check(not wreck.dead and wing.kills == 0 and carrier.kills == 1 and r.B.ship_rollups[carrier.id].kills == 0,
		"Reassembly removes the wing's kill and preserves its carrier's other kills")

	# Surviving a lethal hit via Last Stand, then dying to a status tick and reassembling must not subtract an existing kill.
	setup("vex", "voidsworn", ["warden"], [], null, ["d_jackal"], "deathless")
	attacker = r.caps("player")[0]
	wreck = r.caps("enemy")[0]
	r.B.legion.enemy.max = 1
	wreck.fx["lastStand"] = true
	attacker.kills = 1
	var prevented_hit := r._combat_hull(wreck, wreck.hp, r._combat_source(attacker, attacker.weapons[0]))
	r.killUnit(wreck, attacker, false, prevented_hit)
	check(not wreck.dead and wreck.usedLastStand and not wreck.has("killedBy") and attacker.kills == 1,
		"Last Stand prevents death without stamping killedBy or awarding a kill")
	r._combat_status(wreck, "acid", r._combat_source(attacker, attacker.weapons[0]))
	r.queueDeath(wreck, [], r._combat_tick(wreck, "acid", "Acid", wreck.hp))
	r.flush_deferred()
	r.B.round += 1
	r.legionTurn("enemy")
	check(not wreck.dead and attacker.kills == 1 and r.B.ship_rollups[attacker.id].kills == 0,
		"Last Stand followed by a status death and reassembly preserves unrelated attacker kills")
