# Issue 4802. Compare the same shot with and without Dazzled, on both sides and both turn orders.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_call_argument", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
var api := API.new()
var R
var P: Array
var E: Array
var checks := 0
var failures := 0

func _init() -> void:
	var err := api.load_rules()
	if err != "":
		printerr(err)
		quit(2)
		return
	R = api.R
	for hull in ["d_harvester", "b_razor"]:
		_cannon(hull)
		_bare_pulse(hull)
	_repairs()
	_exclusions()
	_empty_pool()
	for alt in [true, false]:
		for player in [true, false]:
			_pulse_duration(alt, player)
	_ai()
	print("Burn-7 Ion: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)

func _battle(fleet: Array, foes: Array, alt := true) -> void:
	var fac = R.HULLS[fleet[0]].fac
	var adm = {"meridian": "maren", "chorus": "voice", "sunward": "vex"}[fac]
	api.new_battle_scenario({"seed": 7, "admiral": adm, "fac_player": fac, "fleet": fleet,
		"fac": R.HULLS[foes[0]].fac, "enemies": foes, "alt": alt, "obj": "rout", "shape": "open",
		"map": "open", "dep": "line", "kind": "battle", "sector": 1})
	R.B.terrain.clear()
	R.B.cp0 = null
	R._tc = {}
	P = R.caps("player")
	E = R.caps("enemy")
	for i in P.size(): P[i].merge({"q": 8, "r": 8 + i, "facing": 0}, true)
	for i in E.size(): E[i].merge({"q": 12, "r": 8 + i, "facing": 3}, true)
	api.take_events()
	api.take_structured_events()

func _cannon(hull: String) -> void:
	_battle(["h_interdictor"], [hull])
	var t = E[0]
	var gun = P[0].weapons[0]
	_check(gun.id == "ion" and t.shMax == 0 and t.hullRegen > 0, hull + " cannon fixture")
	R.applyHit(P[0], gun, t, gun.dmg, 0)
	var damaged = t.hp
	_check(damaged < t.maxHp and t.get("regenLock") == 1, hull + " ion hit locks bare hull")
	_check(api.view().units.any(func(x): return x.id == t.id and x.regenLock), hull + " lock in view")
	_check(api.take_events().any(func(x): return x.t == "hit" and x.target == t.id and x.get("regenLock")), hull + " hit FX")
	api._next_round()
	_check(t.hp == damaged and t.get("regenLock") == null, hull + " skips one passive repair")
	_check(api.take_events().any(func(x): return x.t == "regen_unlock" and x.unit == t.id), hull + " unlock FX")
	api._next_round()
	_check(t.hp == min(t.maxHp, damaged + t.hullRegen), hull + " resumes passive repair")

func _repairs() -> void:
	for hull in ["b_spitter", "d_harvester"]:
		_battle(["h_interdictor"], [hull])
		var t = E[0]
		R.applyHit(P[0], P[0].weapons[0], t, 12, 0)
		var damaged = t.hp
		_check(t.get("regenLock") == 1 and R.useAbility(t) and t.hp > damaged, t.ab + " still repairs")
		_check(t.get("regenLock") == 1, t.ab + " does not spend the lock")
	_battle(["h_interdictor"], ["d_scythe", "d_harvester"])
	var wreck = E[1]
	R.applyHit(P[0], P[0].weapons[0], wreck, 12, 0)
	R.killUnit(wreck, P[0])
	_check(wreck.dead and wreck.get("riseAt") != null and wreck.get("regenLock") == 1, "locked wreck queued for Archive")
	api._next_round()
	_check(not wreck.dead and wreck.hp > 0 and wreck.get("risen") == R.B.round, "Archive returns a locked ship")

func _exclusions() -> void:
	_battle(["h_interdictor", "warden"], ["b_razor"])
	R.applyHit(P[1], P[0].weapons[0], E[0], 12, 0)
	_check(not R.jt(E[0].get("regenLock")), "a non-Meridian ion hit leaves regrowth alone")
	R.applyHit(P[0], P[0].weapons[1], E[0], 12, 0)
	_check(not R.jt(E[0].get("regenLock")), "ordinary Meridian fire leaves regrowth alone")
	_battle(["h_interdictor"], ["b_brood"])
	E[0].q = 16
	var wing = R.squadronsOf(E[0])[0]
	wing.q = 10
	wing.r = 8
	_check(not R.canAbility(P[0]) and not R.useAbility(P[0]), "wings alone cannot draw a pulse")
	E[0].q = 11
	E[0].riderAimDown = R.B.round + 2
	_check(R.useAbility(P[0]) and E[0].riderAimDown == R.B.round + 2, "pulse preserves a longer dazzle")
	_check(wing.get("riderAimDown") == null and not R.jt(wing.get("regenLock")), "pulse skips wings")

func _empty_pool() -> void:
	_battle(["h_interdictor"], ["warden"])
	var t = E[0]
	t.shp = 0
	R.syncShields(t)
	_check(R.useAbility(P[0]) and t.get("regenLock") == 1, "an empty shield pool still locks")
	var ts := _targets()
	_check(ts.size() == 1 and ts[0].shield == 0 and not ts[0].absorbed, "an empty pool absorbs nothing")
	api._next_round()
	_check(t.shp == 0, "an empty pool stays empty for one recharge")
	api._next_round()
	_check(t.shp > 0, "the next recharge works")

func _targets() -> Array:
	var blasts = api.take_structured_events().filter(func(x): return x.t == "aoe_blast" and x.kind == "ionpulse")
	_check(blasts.size() == 1, "one Ion blast")
	return [] if blasts.is_empty() else blasts[0].targets

func _bare_pulse(hull: String) -> void:
	_battle(["h_interdictor"], [hull])
	var t = E[0]
	t.q += 1
	_check(not R.canAbility(P[0]), hull + " out of range at five")
	t.q -= 1
	_check(R.canAbility(P[0]), hull + " in range at four without shields")
	t.hp -= 10
	var damaged = t.hp
	var hits = R.B.get("combat_events", []).size()
	_check(R.useAbility(P[0]) and t.get("regenLock") == 1, hull + " pulse locks bare hull")
	var ts := _targets()
	_check(ts.size() == 1 and ts[0].unit == t.id and ts[0].hull == 0 and ts[0].shield == 0 and not ts[0].absorbed, hull + " bare blast FX")
	_check(R.B.get("combat_events", []).size() == hits, hull + " no phantom damage")
	_check(R.B.log.any(func(x): return "1 enemy ship dazzled" in x.m and not "shield" in x.m), hull + " bare pulse log")
	api._next_round()
	_check(t.hp == damaged and t.get("regenLock") == null, hull + " pulse skips one repair")

func _aim(t, source, active: bool, label: String) -> void:
	var gun = t.weapons[0]
	var clear = t.duplicate(false)
	clear.erase("riderAimDown")
	var diff = R.hitChance(clear, gun, source) - R.hitChance(t, gun, source)
	var lines = R.hitWhy(t, gun, source).filter(func(x): return x.txt == "Dazzled")
	_check(diff == (10 if active else 0), label + " aim difference " + str(diff))
	_check((lines.size() == 1 and lines[0].v == -10) if active else lines.is_empty(), label + " aim explanation")

func _pulse_duration(alt: bool, player: bool) -> void:
	var ships := ["b_razor", "warden", "b_drone"]
	var cordon := ["h_interdictor"]
	_battle(cordon if player else ships, ships if player else cordon, alt)
	var u = P[0] if player else E[0]
	var ts = E if player else P
	var bare = ts[0]
	var shield = ts[1]
	shield.q = 11 if player else 9
	shield.shp = 13
	R.syncShields(shield)
	ts[2].q = 15 if player else 5
	var label := "%s %s" % ["Alternating" if alt else "Classic", u.side]
	if not alt and not player: api.end_turn()
	_check(R.useAbility(u), label + " pulse")
	_check(shield.shp == 6 and shield.get("regenLock") == 1, label + " half pool and lock")
	_check(ts[2].get("riderAimDown") == null and u.get("riderAimDown") == null, label + " spares distant ship and caster")
	var hits := _targets()
	_check(hits.size() == 2 and hits.any(func(x): return x.unit == shield.id and x.shield == 7 and x.absorbed), label + " mixed blast")
	if not alt and player: api.end_turn()
	for t in [bare, shield]: _aim(t, u, true, label + " " + t.tpl)
	if alt: api._next_round()
	else: api._c_end()
	_check(shield.shp == 6, label + " skips next recharge")
	for t in [bare, shield]: _aim(t, u, not player, label + " next round " + t.tpl)
	if not player:
		if alt: api._next_round()
		else:
			api.end_turn()
			api._c_end()
		for t in [bare, shield]: _aim(t, u, false, label + " expired " + t.tpl)

func _ai() -> void:
	for mode in ["pre", "aim"]:
		for fleet in [["b_razor", "b_spitter"], ["b_razor", "b_spitter", "b_drone"]]:
			_battle(fleet, ["h_interdictor"])
			R.B.side = "enemy"
			R.aiAbilities(E[0], func(): return true, mode)
			_check((E[0].abCd > 0) == (fleet.size() == 3), "AI %s: %d bare ships" % [mode, fleet.size()])
		# Sweep the Warden's pool with one or two bare hulls in reach. An empty pool is still a shield.
		for needed in [10, 20]:
			for pool in range(21):
				_battle(["b_razor", "b_spitter", "warden"], ["h_interdictor"])
				if needed == 20: P[0].q -= 1
				P[2].shp = pool
				R.syncShields(P[2])
				R.B.side = "enemy"
				R.aiAbilities(E[0], func(): return true, mode)
				var label := "AI %s: pool %d, needs %d" % [mode, pool, needed]
				_check((E[0].abCd > 0) == (pool >= needed), label)
				_check(P[2].shp == (floori(pool * 0.5) if pool >= needed else pool), label + " drain")
				_check(R.jt(P[0].get("riderAimDown")) == (needed == 10 and pool >= 10), label + " range")
