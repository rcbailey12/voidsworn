extends SceneTree

const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const SAMPLES := 128
const ROUTING_SAMPLES := 1024

var failures := 0


func _initialize() -> void:
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		printerr("FAIL: ", error)
		quit(1)
		return
	for guns in [1, 2, 3]:
		_case(api, guns, 0.0, false)
		_case(api, guns, 8.0, false)
	_case(api, 3, 36.0, true)
	_routing_case(api)
	_split_aim_case(api)
	_planned_rejections(api)
	if failures == 0:
		print("PASS: target preview matches seeded 1-, 2- and 3-gun volleys (bare, shielded and planned) and low-odds routing")
	quit(0 if failures == 0 else 1)


func _split_aim_case(api: API) -> void:
	api.new_battle_scenario("s1")
	var scene := Battle.new()
	scene.api = api
	var ship: Dictionary = api.R.alive("player")[1]
	var a: Dictionary = api.R.alive("enemy")[0]
	var b: Dictionary = api.R.alive("enemy")[1]
	ship.merge({"q": 2, "r": 6, "facing": 0, "sureUsed": 0}, true)
	a.merge({"q": 5, "r": 6, "ev": 0}, true)
	b.merge({"q": 5, "r": 5, "ev": 0}, true)
	api.R.B["terrain"].clear()
	var gun: Dictionary = ship["weapons"][0].duplicate()
	gun.merge({"k": "beam", "arc": "F", "acc": 48, "r": 5, "opt": 4}, true)
	ship["weapons"] = [gun, gun.duplicate(), gun.duplicate()]
	var sid: String = ship["id"]
	scene.sel = sid
	scene.V = api.view()
	scene._index_view()
	var normal: float = api.R.hitChance(ship, ship["weapons"][1], b)
	api.R.runFx()["firstSure"] = 1
	scene.aims = [{"tid": a["id"], "guns": [0]}, {"tid": b["id"], "guns": [1]}]
	var before := API.JSM.canon([ship, a, b], "", {}, true)
	var rng: int = api.R.rng.rng_s
	scene._plan_odds()
	if normal >= 75 or scene.plate_odds.get(a["id"]) != 95 or scene.plate_odds.get(b["id"]) != int(normal):
		_fail("Only the first split target gets Founders' rangefinder: %s, normal %s" % [scene.plate_odds, normal])
	scene.target = b["id"]
	if scene._target_info().get("hit") != int(normal) or scene._fire_preview(sid, 2, b["id"]).hit != normal:
		_fail("Second target readout and remaining gun must use normal odds")
	scene.aims.pop_back()
	if scene._volley_preview(sid, [1, 2], b["id"])[1].hit != normal:
		_fail("Candidate after the first pick must use normal odds")
	if ship["sureUsed"] != 0:
		_fail("Split preview spent the live rangefinder")
	if API.JSM.canon([ship, a, b], "", {}, true) != before or api.R.rng.rng_s != rng:
		_fail("Split preview touched the live battle")
	api.R.runFx().erase("firstSure")
	ship["treeAimNext"] = 20
	ship["weapons"][0]["k"] = "torp"
	var torp_normal: float = api.R.hitChance(ship, ship["weapons"][0], a)
	var torp := scene._volley_preview(sid, [0], a["id"])
	var direct := scene._volley_preview(sid, [1, 2], b["id"])
	if torp[0].hit != torp_normal or direct[1].hit != normal + 20 or direct[2].hit != normal:
		_fail("Stillness Counted waits through torpedoes and applies to one direct attack")
	ship["weapons"][0]["k"] = "beam"
	if scene._fire_preview(sid, 1, b["id"]).hit != normal or ship["treeAimNext"] != 20:
		_fail("Stillness Counted must be spent by an earlier direct pick only on the preview copy")

	# Both targets have Fold. The first pick spends only A's, even when B has a called shot.
	a["fold"] = true
	b["fold"] = true
	ship["weapons"][0]["k"] = "torp"
	ship["fx"] = {"spread": 0.25}
	scene.aims.append({"tid": b["id"], "guns": [1, 2], "sec": "mid"})
	before = API.JSM.canon([ship, a, b], "", {}, true)
	var folded_torp := scene._fire_preview(sid, 0, a["id"])
	var split := scene._volley_preview(sid, [1, 2], b["id"], null, "mid")
	var single := scene._fire_preview(sid, 2, b["id"])
	var ghost := {"q": 2, "r": 6, "f": 0, "cost": 0}
	var planned := scene._fire_preview_at(sid, 2, b["id"], ghost)
	if planned.is_empty() or planned.folded or planned.hit <= 0:
		_fail("The ghost must spend Fold only on the first gun against B")
	var first := api.preview_fire(sid, 1, b["id"])
	for shot in [folded_torp, split[1], first]:
		if not shot.folded or shot.hit != 0 or shot.hull != 0 or shot.shield != 0:
			_fail("Fold must cancel all direct damage on the first attack: " + str(shot))
	if not first.can or not folded_torp.spread or split[2].folded or split[2].hit <= 0 or single.hit != split[2].hit:
		_fail("Fold must allow firing, preserve spread and leave later guns alone")
	var card := scene._target_info()
	if not card.weapon_odds.any(func(row): return row.i == 1 and row.ready_fire and row.why == "0% · Folded: next attack misses"):
		_fail("The bearing gun must explain Fold and remain selectable")
	if API.JSM.canon([ship, a, b], "", {}, true) != before or api.R.rng.rng_s != rng:
		_fail("Fold preview changed live units or RNG")
	scene.free()


func _planned_rejections(api: API) -> void:
	api.new_battle_scenario("s1")
	var scene := Battle.new()
	scene.api = api
	scene.TBL = scene._api_tables()
	scene.hud = Battle.HUD.new()
	scene.add_child(scene.hud)
	var ship: Dictionary = api.R.alive("player")[1]
	var foe: Dictionary = api.R.alive("enemy")[0]
	var other: Dictionary = api.R.alive("enemy")[1]
	ship.merge({"q": 2, "r": 6, "facing": 0}, true)
	foe.merge({"q": 6, "r": 6}, true)
	other.merge({"q": 6, "r": 5}, true)
	var gun: Dictionary = ship.weapons[0].duplicate()
	gun.merge({"k": "beam", "r": 5, "arc": "F"}, true)
	ship.weapons = [gun, gun.duplicate()]
	scene.sel = ship.id
	scene.target = foe.id
	for burn in [false, true]:
		for reason in ["out of range", "out of arc", "line blocked", "braced", "aimed elsewhere", "excluded"]:
			if burn and reason == "aimed elsewhere":
				continue # A Burn and fire has a single target.
			var state := {"q": 3, "r": 6, "f": 3 if reason == "out of arc" else 0, "cost": 1}
			gun.r = 1 if reason == "out of range" else 5
			ship.braced = reason == "braced"
			api.R.B.terrain.clear()
			if reason == "line blocked":
				api.R.B.terrain["4,6"] = "rock"
			scene.aims.clear()
			scene.atk = null
			scene.plan = null
			if burn:
				scene.atk = {"st": state, "weapons": [1] if reason == "excluded" else null}
			else:
				scene.plan = state
				if reason == "aimed elsewhere":
					scene.aims.append({"tid": other.id, "guns": [0]})
				if reason in ["aimed elsewhere", "excluded"]:
					scene.aims.append({"tid": foe.id, "guns": [1]})
			scene.V = api.view()
			scene._index_view()
			var before := API.JSM.canon([ship, foe, other])
			var rng: int = api.R.rng.rng_s
			var row: Dictionary = scene._panel_info().weapons[0]
			if row.why != reason or row.hit >= 0 or row.excluded != (reason == "excluded" and not burn):
				_fail("Planned %s (burn %s) gave %s" % [reason, burn, row])
			if before != API.JSM.canon([ship, foe, other]) or rng != api.R.rng.rng_s:
				_fail("Planned rejection changed the live battle")
	scene.free()


func _case(api: API, guns: int, pool: float, planned: bool) -> void:
	var label := "%d guns, pool %s, planned %s" % [guns, str(pool), str(planned)]
	var scene := Battle.new()
	scene.api = api
	var preview := Vector2.ZERO
	var sum := Vector2.ZERO
	var squares := Vector2.ZERO
	for sample in SAMPLES:
		api.new_battle_scenario("s1")
		var ship: Dictionary = api.R.alive("player")[1]
		var foe: Dictionary = api.R.alive("enemy")[0]
		ship.merge({"q": 2, "r": 6, "facing": 0, "crit": -100}, true)
		foe.merge({"q": 5, "r": 6, "facing": 3, "hp": 500, "maxHp": 500,
			"ev": 0, "armor": 0.2, "shMax": pool, "shp": pool, "sh": [0, 0, 0, 0],
			"cov": [0.6, 0.35, 0.25, 0.35], "route": [0, 0, 0, 0]}, true)
		api.R.syncShields(foe)
		api.R.B["terrain"].clear()
		var gun: Dictionary = ship["weapons"][0].duplicate()
		ship["weapons"] = []
		for i in guns:
			var w := gun.duplicate()
			w.merge({"arc": "F", "r": 2 if planned else 4, "opt": 4, "acc": 85,
				"shots": 2 if planned and i == 0 else 1, "dmg": 12 + i * 2,
				"ion": 1.5 if i == 1 else 0.0, "pierce": 0.25 if i == 2 else 0.0}, true)
			ship["weapons"].append(w)
		var sid: String = ship["id"]
		var tid: String = foe["id"]
		if sample == 0:
			scene.V = api.view()
			scene._index_view()
			scene.sel = sid
			scene.target = tid
			if planned:
				for state in api.reach(sid):
					if state.q == 3 and state.r == 6 and state.f == 0:
						scene.plan = state
						break
			var before := API.JSM.canon([ship, foe])
			var rng: int = scene.api.R.rng.rng_s
			var target := scene._target_info()
			if (planned and scene.plan == null) or target.get("bearing") != guns or scene.api.R.rng.rng_s != rng or API.JSM.canon([ship, foe]) != before:
				_fail(label + ": preview used the wrong guns or touched the battle")
				scene.free()
				return
			preview = Vector2(target.exp_shields, target.exp_hull)
		if planned and not api.move(sid, scene.plan):
			_fail(label + ": planned move did not execute")
			scene.free()
			return
		api.R.rng.rnd_seed((sample + 1) * 7919)
		api.take_events()
		for i in guns:
			if not api.fire(sid, i, tid):
				_fail(label + ": gun %d did not fire" % i)
				scene.free()
				return
		var damage := Vector2.ZERO
		for event in api.take_events():
			if event.t == "hit" and event.unit == sid and event.target == tid:
				damage += Vector2(event.shield, event.hull)
		sum += damage
		squares += damage * damage
	scene.free()
	var mean := sum / SAMPLES
	var variance := squares / SAMPLES - mean * mean
	# Allow half a point for HUD rounding, half per shot for the rules' integer hit
	# records, and three standard errors from the fixed sample of dice rolls.
	var rounding := 0.5 + 0.5 * (guns + int(planned))
	var tolerance := Vector2(rounding, rounding) + Vector2(sqrt(maxf(0.0, variance.x)), sqrt(maxf(0.0, variance.y))) * (3.0 / sqrt(SAMPLES))
	var delta := (mean - preview).abs()
	if delta.x > tolerance.x or delta.y > tolerance.y:
		_fail("%s: preview %s, actual mean %s, tolerance %s (shield/hull)" % [label, preview, mean, tolerance])


# Artoo's worked case (PR 1162): four independent 30 percent shots, each strong
# enough to fill the facing, into a 60 point pool with 25 percent coverage. Shield
# routing follows only a landed hit, so the pool survives a miss and the preview
# must branch on each shot instead of draining the pool by the odds.
func _routing_case(api: API) -> void:
	var label := "low odds, pool 60, coverage 25%"
	var scene := Battle.new()
	scene.api = api
	var preview := Vector2.ZERO
	var sum := Vector2.ZERO
	var squares := Vector2.ZERO
	for sample in ROUTING_SAMPLES:
		api.new_battle_scenario("s1")
		var ship: Dictionary = api.R.alive("player")[1]
		var foe: Dictionary = api.R.alive("enemy")[0]
		ship.merge({"q": 2, "r": 6, "facing": 0, "crit": -100}, true)
		foe.merge({"q": 5, "r": 6, "facing": 3, "hp": 500, "maxHp": 500,
			"ev": 0, "armor": 0.2, "shMax": 60.0, "shp": 60.0, "sh": [0, 0, 0, 0],
			"cov": [0.25, 0.25, 0.25, 0.25], "route": [0, 0, 0, 0]}, true)
		api.R.syncShields(foe)
		api.R.B["terrain"].clear()
		var gun: Dictionary = ship["weapons"][0].duplicate()
		ship["weapons"] = []
		# Stationary shooter (+6) vs stationary target (+10) with R560's 2 per hex inside best range at 3 hexes (-4)
		# turns 18 base aim into the exact 30 percent case.
		gun.merge({"arc": "F", "r": 4, "opt": 4, "acc": 18, "shots": 4, "dmg": 100,
			"ion": 0.0, "pierce": 0.0}, true)
		ship["weapons"].append(gun)
		var sid: String = ship["id"]
		var tid: String = foe["id"]
		if sample == 0:
			scene.V = api.view()
			scene._index_view()
			scene.sel = sid
			scene.target = tid
			var before := API.JSM.canon([ship, foe])
			var rng: int = scene.api.R.rng.rng_s
			var target := scene._target_info()
			if target.get("bearing") != 1 or int(target.get("hit", 0)) != 30 or scene.api.R.rng.rng_s != rng or API.JSM.canon([ship, foe]) != before:
				_fail(label + ": preview used the wrong gun or odds, or touched the battle")
				scene.free()
				return
			preview = Vector2(target.exp_shields, target.exp_hull)
		api.R.rng.rnd_seed((sample + 1) * 7919)
		api.take_events()
		if not api.fire(sid, 0, tid):
			_fail(label + ": gun did not fire")
			scene.free()
			return
		var damage := Vector2.ZERO
		for event in api.take_events():
			if event.t == "hit" and event.unit == sid and event.target == tid:
				damage += Vector2(event.shield, event.hull)
		sum += damage
		squares += damage * damage
	scene.free()
	var mean := sum / ROUTING_SAMPLES
	var variance := squares / ROUTING_SAMPLES - mean * mean
	# Shield events are whole points, so half a point covers the integer card. Hull
	# carries the damage roll and its own whole-point record, then three standard
	# errors from the fixed sample of dice rolls.
	var rounding := Vector2(0.5, 2.5)
	var tolerance := rounding + Vector2(sqrt(maxf(0.0, variance.x)), sqrt(maxf(0.0, variance.y))) * (3.0 / sqrt(ROUTING_SAMPLES))
	var delta := (mean - preview).abs()
	if delta.x > tolerance.x or delta.y > tolerance.y:
		_fail("%s: preview %s, actual mean %s, tolerance %s (shield/hull)" % [label, preview, mean, tolerance])


func _fail(message: String) -> void:
	failures += 1
	printerr("FAIL: ", message)
