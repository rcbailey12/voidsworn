# Issue 5051 (PT11 P3 polish): no heal raises a ship with no hull, every way a shield empties sets off the storm protocols, the two
# trophies pay on every path, and a battle saved in the middle of a round plays on exactly as the one it came from.
#   godot --headless --path godot --script res://campaign/test/pt11_p3_polish_cold_reload_test.gd
extends SceneTree
@warning_ignore_start("untyped_declaration", "inference_on_variant", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const API := preload("res://rules/battle_api.gd")
const JSM := preload("res://rules/jsm.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Yard := preload("res://ui/theme/shipyard_theme.gd")
const ZAP := [{"id": "s_chain", "r": 0}, {"id": "s_arc", "r": 0}, {"id": "d_arcflash", "r": 0}]
const POOLS := {"volley": 2.0, "splash": 2.0, "spread": 2.0, "ram": 1.0, "arc ram": 200.0, "nova": 2.0, "ion": 1.5}   # what each blow can empty
var api := API.new()
var C := Campaign.new()
var R
var P: Array = []
var E: Array = []
var fails := 0


func _init() -> void:
	preload("res://tools/ci/check_guard.gd").arm(self, "pt11_p3_polish_cold_reload_test")
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if not ok: fails += 1
	print(("PASS " if ok else "FAIL ") + what)


func _run() -> void:
	check(api.load_rules() == "" and C.load_tables() == "", "both sealed tables load")
	C.persist_on = false
	C.fixed_clock = true
	R = api.R
	_heals()
	_mutual_ram()
	_shield_breaks()
	_break_edges()
	_generator()
	_one_blow()
	_reserve_folds()
	_false_hulls()
	_fold_rules()
	_claims()
	_still_orders()
	_khepra()
	_yard()
	_cold_reload()
	preload("res://render/static_caches.gd").clear_all()
	print("%s: pt11 p3 polish and cold reload (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(mini(fails, 1))


# ---------------- fixtures ----------------
func _place(u: Dictionary, q: int, r: int, facing: int, more := {}) -> void:
	u.merge({"q": q, "r": r, "facing": facing}, true)
	u.merge(more, true)
	R.syncShields(u)


# Your ships stand to the left. The enemies stand in one row, a hex apart, with 500 hull and an empty shield.
func _battle(fleet: Array, foes: int, more := {}) -> void:
	var enemies := []
	for i in foes: enemies.append("h_picket")
	var setup := {"seed": 5051, "admiral": "vex", "fac_player": "sunward", "fleet": fleet, "fac": "meridian", "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1, "boons": [], "relics": []}
	setup.merge(more, true)
	api.new_battle_scenario(setup)
	_line_up()


func _line_up() -> void:
	R.B["terrain"] = {}
	P = []
	E = []
	for x in R.B["units"]:
		if R.jt(x.get("isSq")): x["dead"] = true
		elif x["side"] == "player": P.append(x)
		else: E.append(x)
	for i in P.size(): _place(P[i], 6 - i, 8 + 2 * i, 0)
	for i in E.size(): _place(E[i], 8 + i, 8, 3, {"maxHp": 500.0, "hp": 500.0, "armor": 0.0, "ev": 0.0, "shMax": 500.0, "shp": 0.0, "cov": [1.0, 1.0, 1.0, 1.0]})


func _gun(id: String, change := {}) -> Dictionary:
	var gun: Dictionary = R.mkWeapon(id, "T", {})
	gun.merge({"acc": 999, "r": 9, "opt": 9, "off": 0, "fired": false, "cdLeft": 0}, true)
	gun.merge(change, true)
	return gun


func _fire(u: Dictionary, t: Dictionary, gun := 0, opts := {}) -> bool:
	u["weapons"][gun].merge({"fired": false, "cdLeft": 0}, true)
	return R.fireWeapon(u, gun, t, opts)


func _land(u: Dictionary, gun: Dictionary, t: Dictionary) -> void:   # one shot that hits, with no roll to aim it
	R.landVolley(u, gun, t, {"quad": R.shieldQuad(t, u), "shBefore": float(t["shp"]), "shots": [true], "called": null,
		"res": {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}})


func _stat(id: String) -> int:
	return int(R.z0(R.B.get("boonStats", {}).get(id)))


# Every ship with no hull left is dead and was killed once, no living ship is without hull, and no death still waits.
func _settled() -> bool:
	var blows := {}
	for ev in R.B.get("combat_events", []):
		if R.jt(ev.get("is_killing_blow")): blows[ev["target_ship_id"]] = int(blows.get(ev["target_ship_id"], 0)) + 1
	for x in R.B["units"]:
		if R.jt(x.get("isSq")): continue
		var dead: bool = R.jt(x.get("dead"))
		if dead != (float(x["hp"]) <= 0.0) or int(blows.get(x["id"], 0)) != int(dead): return false
	return R.deferred.is_empty() and not R._end_hold


# ---------------- P0-1: a ship with no hull waits for its own kill ----------------
func _heals() -> void:
	var rows := [{"hp": 0.0}, {"hp": 50.0}, {"hp": 50.0, "pyre": true}]
	var brood := []
	var feast := []
	for row: Dictionary in rows:
		_battle(["reliquary", "warden"], 3, {"boons": [{"id": "h_brood", "r": 2}]})
		P[0]["maxHp"] = 100.0
		P[0].merge(row, true)
		R.killUnit(E[0], P[1])
		brood.append([float(P[0]["hp"]), _stat("h_brood")])
		_battle(["reliquary"], 3, {"boons": [{"id": "h_feast", "r": 0}]})
		var wing: Dictionary = R.makeWing(P[0], R.launchHexes(P[0])[0], R.wingKind(P[0]))
		var spare := int(R.z0(P[0].get("spare")))
		var meal := float(roundi(100.0 * float(P[0]["fx"]["feast"])))
		P[0]["maxHp"] = 100.0
		P[0].merge(row, true)
		R.killUnit(E[0], wing)
		feast.append([float(P[0]["hp"]) - float(row["hp"]), int(R.z0(P[0].get("spare"))) - spare, meal > 0.0 and is_equal_approx(float(P[0]["hp"]), 50.0 + meal)])
	check(brood == [[0.0, 0], [60.0, 1], [50.0, 1]], "Cradle Harvest: no wing and no hull for a wreck, 10 hull for a hurt carrier, a wing alone for a burning one %s" % [brood])
	check(feast[0] == [0.0, 0, false] and feast[1][1] == 1 and feast[1][2] and feast[2] == [0.0, 1, false], "Feast: nothing for a wreck, hull and a wing for a hurt carrier, a wing alone for a burning one %s" % [feast])
	_battle(["warden", "warden", "warden", "warden"], 3, {"relics": ["martyr"]})
	for i in rows.size(): P[i + 1].merge({"maxHp": 100.0}.merged(rows[i]), true)
	R.killUnit(P[0], E[0])
	var rallied := P.slice(1).map(func(x): return float(x["hp"]))
	check(R.jt(P[0].get("dead")) and rallied == [0.0, 65.0, 50.0], "The Chalked Roll: 15%% hull for a hurt ship alone, none for a wreck or a burning ship %s" % [rallied])
	var fed := []
	for row: Dictionary in rows:
		_battle(["b_brood"], 3, {"admiral": "matriarch", "fac_player": "chorus"})
		R.useCommand("player")
		var spore: Dictionary = R.makeWing(P[0], {"q": 7, "r": 8}, R.wingKind(P[0]))
		P[0]["maxHp"] = 100.0
		P[0].merge(row, true)
		_land(spore, spore["weapons"][0], E[0])
		fed.append(float(P[0]["hp"]))
	check(R.riderOn("matriarch") and fed == [0.0, 53.0, 50.0], "Spore feast: a wing's hit feeds 3 hull to a hurt pod alone, none to a wreck or a burning one %s" % [fed])
	var lit := []
	for hull in [1.0, 500.0]:
		_battle(["penitent"], 3, {"boons": [{"id": "d_arcflash", "r": 0}]})
		P[0]["weapons"] = [_gun("autocannon", {"dmg": 10, "shots": 4})]
		_place(E[0], 8, 8, 3, {"hp": hull, "shp": 2.0})
		_fire(P[0], E[0])
		lit.append([R.jt(E[0].get("dead")), R.jt(E[0]["st"].get("fire")), R.events.any(func(ev): return ev.get("t") == "burning" and ev.get("unit") == E[0]["id"])])
	check(lit == [[true, false, false], [false, true, true]] and _settled(), "Arc Flash: a ship with no hull left never catches fire %s" % [lit])


func _mutual_ram() -> void:
	_battle(["reliquary", "warden"], 3, {"boons": [{"id": "h_brood", "r": 2}], "relics": ["martyr"]})
	P[0].merge({"maxHp": 100.0, "hp": 1.0}, true)
	E[0]["hp"] = 1.0
	var rammed: bool = R.ramUnit(P[0])
	var healed: Array = R.events.filter(func(ev): return ev.get("t") == "heal" and ev.get("unit") == P[0]["id"])
	check(rammed and R.jt(P[0].get("dead")) and R.jt(E[0].get("dead")) and healed.is_empty() and _settled(), "a ram that wrecks both ships stays a wreck for both (hull %s and %s)" % [P[0]["hp"], E[0]["hp"]])


# ---------------- P0-2: SHIELD-WIDEN ----------------
# Empty one enemy's shield in one of seven ways. Gives that enemy and the neighbour that only an Arc Flash can reach.
func _break(way: String, boons: Array, pool: float, change := {}, more := {}) -> Array:
	var ship: String = {"spread": "c_reaver", "nova": "ascendant", "ion": "h_interdictor"}.get(way, "penitent")
	var own: Array = {"spread": [{"id": "e_spread", "r": 0}], "arc ram": [{"id": "d_arcram", "r": 0}]}.get(way, [])
	var setup := {"boons": boons + own}
	setup.merge(more, true)
	_battle([ship], 4, setup)
	var u: Dictionary = P[0]
	var at := int(way in ["spread", "splash"])   # these two reach the ship beside the one shot at
	E[at]["shp"] = pool
	R.syncShields(E[at])
	E[at + 1].merge(change, true)
	u.merge({"crit": -999.0, "abCd": 0, "dmg": 1.0}, true)
	match way:
		"volley":
			u["weapons"] = [_gun("autocannon", {"dmg": 10, "shots": 4})]
			_fire(u, E[0])
		"splash": _splash(u)
		"spread":
			u["weapons"] = [_gun("torp", {"acc": -9999})]
			for i in 20:
				_fire(u, E[0])
				if R.events.any(func(ev): return ev.get("t") == "aoe_blast" and ev.get("kind") == "e_spread"): break
		"ram", "arc ram": R.ramUnit(u)
		"nova":
			_place(u, 3, 8, 0)
			R.useAbility(u, {"hex": {"q": 7, "r": 8}})
		"ion": R.useAbility(u)
	return [E[at], E[at + 1]]


func _splash(u: Dictionary) -> void:   # Corona splash: one weak beam on the first enemy, sixty times as much on the ship beside it
	var beam := _gun("doom", {"dmg": 1.0})
	u["weapons"] = [beam]
	R.B["tree"] = [{"k": "arcsWarm", "key": "t5051:arcsWarm", "n": 60.0}]
	R.B["volleyMul"] = {"side": "player", "m": 1}
	_land(u, beam, E[0])


func _shorts() -> Array:
	return R.events.filter(func(ev): return ev.get("t") == "hit" and R.jt(ev.get("shield_short"))).map(func(ev): return ev["target"])


func _storm() -> Array:
	return ["s_chain", "s_arc", "d_arcflash"].map(_stat)


func _shield_breaks() -> void:
	for way: String in POOLS:
		var pool: float = POOLS[way]
		var hit: Array = _break(way, ZAP, pool)
		var said := [_storm(), _shorts() == [hit[0]["id"]], float(R.z0(hit[0].get("chainCut"))) > 0.0, R.jt(hit[0]["st"].get("fire")), float(hit[1]["hp"])]
		check(float(hit[0]["shp"]) == 0.0 and said == [[1, 1, 1], true, true, true, 485.0] and _settled(), "%s: Chain Lightning, Arc Discharge and Arc Flash each fire once %s" % [way, said])
		_break(way, [{"id": "d_arcswarm", "r": 0}], pool)
		check(_stat("d_arcswarm") == 1 and _stat("s_arc") == 0 and _shorts().size() == 1, "%s: Storm Brood shorts the shield too" % way)
		hit = _break(way, ZAP + [{"id": "e_chain", "r": 0}], pool, {"hp": 5.0})
		var blows: Array = R.B["combat_events"].filter(func(ev): return R.jt(ev.get("is_killing_blow"))).map(func(ev): return [ev["target_ship_id"], ev["weapon_id"], ev["attacker_ship_id"]])
		var deaths: Array = R.events.filter(func(ev): return ev.get("t") == "death").map(func(ev): return ev["unit"])
		check(R.jt(hit[1].get("dead")) and blows == [[hit[1]["id"], "arc_flash", P[0]["id"]]] and deaths == [hit[1]["id"]] and _settled(), "%s: a neighbour the flash kills falls once, to Arc Flash, and nothing waits %s" % [way, blows])
		hit = _break(way, [], pool)
		check(float(hit[0]["shp"]) == 0.0 and _storm() == [0, 0, 0] and float(hit[1]["hp"]) == 500.0, "%s: without the protocols the break does nothing more" % way)
		if way != "arc ram":   # Volt Charge strips any pool
			hit = _break(way, ZAP, 400.0)
			check(float(hit[0]["shp"]) > 0.5 and _storm() == [0, 0, 0] and float(hit[1]["hp"]) == 500.0, "%s: a shield that holds sets nothing off (%s left)" % [way, hit[0]["shp"]])


func _break_edges() -> void:
	_break("volley", ZAP, 0.0)
	check(_storm() == [0, 0, 0], "a shield that was already empty does not break again")
	# The splash breaks the ship beside the target, and that flash comes back on the target itself.
	for stand in [false, true]:
		_battle(["penitent"], 4, {"boons": ZAP})
		_place(E[1], 9, 8, 3, {"shp": 2.0})
		E[0]["hp"] = 12.0
		E[0]["fx"] = E[0]["fx"].duplicate()
		if stand: E[0]["fx"]["lastStand"] = 1.0
		P[0].merge({"crit": -999.0, "dmg": 1.0}, true)
		_splash(P[0])
		check(R.jt(E[0].get("dead")) != stand and float(E[0]["hp"]) == float(stand) and _settled(), "the flash from a splash takes the target %s (hull %s)" % ["to its last stand, once" if stand else "too", E[0]["hp"]])
	_battle(["ascendant", "warden"], 2, {"boons": ZAP})
	for i in 2: _place(E[i], 8 + i, 12, 3)
	_place(P[0], 3, 8, 0, {"abCd": 0, "dmg": 1.0, "crit": -999.0})
	_place(P[1], 7, 9, 0, {"maxHp": 500.0, "hp": 500.0, "shMax": 20.0, "shp": 2.0, "cov": [1.0, 1.0, 1.0, 1.0]})
	R.useAbility(P[0], {"hex": {"q": 7, "r": 8}})
	check(float(P[1]["shp"]) == 0.0 and _storm() == [0, 0, 0] and not R.jt(P[1].get("chainCut")), "a friend's shield broken by your own shell sets nothing off")
	var cooldown := []
	for relics in [[], ["b_claim"]]:
		_break("ion", ZAP, 1.5, {"hp": 5.0}, {"relics": relics})
		cooldown.append(float(R.abilityCd(P[0])) - float(P[0]["abCd"]))
	check(cooldown == [0.0, 1.0], "an ion pulse whose flash kills still gets the trophy's shorter cooldown %s" % [cooldown])


# A lance that ignores shields drains none, but the hit it lands amidships destroys the generator and the pool with it.
func _generator() -> void:
	_battle(["penitent"], 4, {"boons": ZAP + [{"id": "L_star", "r": 3}]})
	_place(E[0], 8, 8, 3, {"shp": 200.0})
	E[0]["sec"]["mid"]["hp"] = 1.0
	P[0].merge({"crit": -999.0, "dmg": 1.0}, true)
	P[0]["weapons"] = [_gun("lance")]
	R.events.clear()
	for i in 20:   # a called shot can miss, and a miss changes nothing
		_fire(P[0], E[0], 0, {"called": "mid"})
		if R.jt(E[0]["sec"]["mid"].get("broken")): break
	var shots: Array = R.events.filter(func(ev): return ev.get("t") == "hit" and ev.get("target") == E[0]["id"] and str(ev.get("weapon")) == "lance")
	var downs: Array = R.events.filter(func(ev): return ev.get("t") == "shield_down" and ev.get("unit") == E[0]["id"])
	check(shots.size() == 1 and float(shots[0]["shield"]) == 0.0 and float(shots[0]["hull"]) > 0.0 and float(E[0]["shp"]) == 0.0, "One Clean Line amidships absorbs nothing and still empties 200 shields %s" % [shots])
	check(_storm() == [1, 1, 1] and _shorts() == [E[0]["id"]] and downs.size() == 1 and float(E[1]["hp"]) == 485.0 and _settled(), "a destroyed generator sets off the storm protocols once %s, %d shorts, %d breaks" % [_storm(), _shorts().size(), downs.size()])


# Two ships are left of three. One blow kills the first and its Arc Flash the second, so the fleet is gone. It does not break and flee.
func _last_two(ship: String, seed_n: int, boons: Array, hurt: int) -> bool:
	_battle([ship], 3, {"seed": seed_n, "boons": boons})
	for x in E: x["weapons"] = x["weapons"].filter(func(w): return w["k"] != "flak")   # no point defense against the torpedoes
	R.killUnit(E[2], P[0])
	E[hurt].merge({"hp": 10.0, "shp": 2.0}, true)
	E[1 - hurt]["hp"] = 5.0
	R.syncShields(E[hurt])
	P[0].merge({"crit": -999.0, "dmg": 1.0}, true)
	return not R.jt(R.B.get("over"))


func _one_blow() -> void:
	var flash := {"id": "d_arcflash", "r": 0}
	for way in ["spread", "splash"]:
		var going := false
		if way == "splash":
			going = _last_two("penitent", 5051, [flash], 1)
			_splash(P[0])
		else:
			for i in 20:   # until every torpedo misses, which is what makes them burst
				going = _last_two("c_reaver", 5051 + i, [flash, {"id": "e_spread", "r": 0}], 0)
				P[0]["weapons"] = [_gun("torp", {"acc": -9999})]
				_fire(P[0], E[0])
				if R.events.any(func(ev): return ev.get("t") == "aoe_blast" and ev.get("kind") == "e_spread"): break
		var end := [str(R.B.get("over")), str(R.end_cause), R.jt(R.B.get("routed")), _stat("d_arcflash"), E.all(func(x): return R.jt(x.get("dead")))]
		check(going and end == ["win", "enemy_gone", false, 1, true] and R.deferred.is_empty() and not R._end_hold, "%s: the last two ships fall in one blow, and the fleet is gone, not routed %s" % [way, end])


# ---------------- P1-1: the Unsetting Fold Anchor ----------------
func _reserve_folds() -> void:
	for row in [["vex", "sunward", ["warden", "warden", "warden"]], ["matriarch", "chorus", ["b_razor", "b_razor", "b_brood"]]]:
		_battle(row[2], 3, {"admiral": row[0], "fac_player": row[1], "relics": ["b_unsetting"], "lineage": {"id": row[0], "picks": ["B:0:1"], "capstone": null, "mastery": 0}})
		var late: Array = P.filter(func(x): return R.jt(x.get("treeOff")))
		check(late.size() == 1 and P.all(func(x): return R.jt(x.get("fold")) != R.jt(x.get("treeOff"))), row[0] + ": the ships on the board open folded, the reserve does not yet")
		if late.size() != 1: continue
		R.B["round"] = 2
		R.startSideTurn("player")
		check(not R.jt(late[0].get("treeOff")) and P.all(func(x): return R.jt(x.get("fold")) == (x["id"] == late[0]["id"])), row[0] + ": in round 2 the reserve arrives folded and the others' folds are over")
		E[0]["weapons"] = [_gun("autocannon", {"dmg": 10, "shots": 4})]
		_place(late[0], 8, 10, 0)
		var hull := float(late[0]["hp"])
		_fire(E[0], late[0])
		check(not R.jt(late[0].get("fold")) and float(late[0]["hp"]) == hull, row[0] + ": it dodges one attack")
		late[0]["fold"] = true
		R.B["round"] = 3
		R.startSideTurn("player")
		check(not P.any(func(x): return R.jt(x.get("fold"))), row[0] + ": an unspent fold ends at its next turn")


func _false_hulls() -> void:
	var setup := {"relics": ["b_unsetting"], "lineage": {"id": "thorne", "picks": [], "capstone": 1, "mastery": 3}}
	for gun in ["autocannon", "torp"]:
		_battle(["warden"], 2, setup)
		R.B["cmd"] = {"id": "surge", "round": 1, "tier": 0}
		_place(P[0], 6, 8, 0, {"maxHp": 9000.0, "hp": 9000.0, "shp": 0.0})
		E[0]["weapons"] = [_gun(gun, {"shots": 4})]
		var seen := []
		for i in 4:
			_fire(E[0], P[0])
			seen.append([R.jt(P[0].get("fold")), float(P[0]["hp"]) == 9000.0])
		var decoys := 2 if gun == "autocannon" else 1   # Mastery III decoys one torpedo volley a round
		var want := range(4).map(func(i): return [i < decoys, i <= decoys])
		check(R.treeHas("falseHulls") and seen == want, "%s: %d false images, then the fold, then a hit: no attack spends both %s" % [gun, decoys, seen])


func _fold_rules() -> void:
	# FOLD-KEEP-R404: an attack that would have missed anyway still spends the fold.
	_battle(["warden"], 2)
	_place(P[0], 6, 8, 0, {"maxHp": 900.0, "shp": 0.0})
	E[0]["weapons"] = [_gun("autocannon", {"acc": -9999, "shots": 1})]
	var dice: int = R.rng.rng_s
	for i in 40:
		dice = R.rng.rng_s
		P[0]["hp"] = 900.0
		_fire(E[0], P[0])
		if float(P[0]["hp"]) == 900.0: break
	var missed := float(P[0]["hp"]) == 900.0
	R.rng.rng_s = dice
	P[0]["fold"] = true
	_fire(E[0], P[0])
	check(missed and not R.jt(P[0].get("fold")) and float(P[0]["hp"]) == 900.0, "a natural miss still spends the fold")
	var ready := []
	for relics in [[], ["b_unsetting"]]:
		_battle(["d_jackal"], 2, {"relics": relics})
		P[0]["abCd"] = 0
		ready.append(R.canAbility(P[0]))
	E[0]["weapons"] = [_gun("autocannon", {"dmg": 1, "shots": 1})]
	_fire(E[0], P[0])
	ready.append(R.canAbility(P[0]))
	check(ready == [true, false, true] and R.useAbility(P[0]) and R.jt(P[0]["fold"]) and P[0]["abCd"] > 0, "Fold skip waits while the ship is folded, then works after the dodge %s" % [ready])


# ---------------- P1-2: the First Claim Trophy Prow ----------------
func _next_turns() -> Array:   # movement at the start of rounds 2 and 3
	var got := []
	for n in [2, 3]:
		R.B["side"] = "player"
		R.B["round"] = n
		R.startSideTurn("player")
		got.append(float(P[0]["mp"]))
	return got


func _claims() -> void:
	var left := []
	for relics in [["gunnery"], ["gunnery", "b_claim"]]:
		_battle(["i_song"], 3, {"fac_player": "glasswrights", "relics": relics})
		P[0]["weapons"] = [_gun("autocannon", {"dmg": 10, "shots": 4})]
		E[0]["hp"] = 1.0
		_fire(P[0], E[0])
		left.append([R.jt(E[0].get("dead")), P[0].has("stillMp"), float(R.postFireMp(P[0]))])
	check(left == [[true, true, 1.0], [true, true, 3.0]], "a Glasswright's still shot leaves 1 hex, and the trophy adds its full 2 %s" % [left])
	_battle(["warden"], 3, {"relics": ["b_claim"]})
	P[0].merge({"postFire": true, "postMp": 0, "stillMp": 0, "mp": 2}, true)
	var state: Array = R._postFireState(P[0])
	R._restorePostFire(P[0], state.duplicate())
	var idle := float(R.postFireMp(P[0]))
	R.killUnit(E[0], P[0])
	R._restorePostFire(P[0], state)
	check(idle == 0.0 and float(R.postFireMp(P[0])) == 2.0, "a free shot gives nothing without a kill, and keeps its 2 hexes with one (%s, %s)" % [idle, R.postFireMp(P[0])])
	_battle(["penitent"], 3, {"relics": ["b_claim"], "boons": [{"id": "d_jugg", "r": 0}]})
	E[0]["hp"] = 1.0
	R.ramUnit(P[0])
	var after := [R.jt(E[0].get("dead")), R.jt(P[0].get("braced")), float(R.postFireMp(P[0])), float(R.z0(P[0].get("claimNextMp")))]
	var turns := _next_turns()
	check(after == [true, true, 0.0, 2.0] and turns[0] - turns[1] == 2.0 and not P[0].has("claimNextMp"), "a Juggernaut's ram kill banks 2 movement for one turn %s, then %s" % [after, turns])
	for why: String in ["enemy turn", "turn over", "braced"]:
		_battle(["warden"], 4, {"relics": ["b_claim"]})
		if why == "enemy turn": R.B["side"] = "enemy"
		else: P[0]["activated" if why == "turn over" else "braced"] = true
		P[0]["abCd"] = 3
		var mp := float(P[0]["mp"])
		for i in 2: R.killUnit(E[i], P[0])
		var bank := [float(P[0]["mp"]) - mp, float(R.z0(P[0].get("claimNextMp"))), float(P[0]["abCd"])]
		turns = _next_turns()
		check(bank == [0.0, 4.0, 1.0] and turns[0] - turns[1] == 4.0 and not P[0].has("claimNextMp"), "%s: two kills bank 4 movement and shorten the cooldown now %s, then %s" % [why, bank, turns])
	_battle(["warden"], 3)
	R.B["side"] = "enemy"
	R.killUnit(E[0], P[0])
	check(not P[0].has("claimNextMp"), "without the trophy nothing is banked")


# Stationary Volley pays the turret alone, so the fore lance leaves the whole slip and the turret's shot then cuts it to 1 hex.
func _still_orders() -> void:
	var left := {}
	for order in ["turret, then the kill", "the kill, then turret", "a banked kill, then turret", "the turn after"]:
		_battle(["i_song"], 3, {"fac_player": "glasswrights", "relics": ["b_claim"], "boons": [{"id": "i_still", "r": 0}]})
		var u: Dictionary = P[0]
		u["weapons"] = [_gun("pulsar", {"dmg": 10, "shots": 4}), _gun("turret")]
		if order == "turret, then the kill": _fire(u, E[0], 1)
		if order == "a banked kill, then turret":
			R.B["side"] = "enemy"
			R.killUnit(E[0], u)
			R.B["side"] = "player"
		else:
			E[0]["hp"] = 1.0
			_fire(u, E[0])
		if order in ["a banked kill, then turret", "the turn after"]:
			R.B["round"] = 2
			R.startSideTurn("player")
		if order != "turret, then the kill": _fire(u, E[1], 1)
		left[order] = [R.jt(E[0].get("dead")), R.jt(u.get("postFire")), float(R.postFireMp(u))]
	check(left.values() == [[true, true, 3.0], [true, true, 3.0], [true, true, 3.0], [true, true, 1.0]], "the trophy's 2 hexes survive a still shot in either order and from the bank, for one turn only %s" % [left])


# ---------------- P1-8 and P1-10 ----------------
func _khepra() -> void:
	_battle(["d_harvester"], 2, {"admiral": "khepra", "fac_player": "eclipse"})
	R.B["tree"] = [{"k": "none", "key": "t5051:none"}]
	P[0].merge({"maxHp": 200.0, "hp": 100.0, "hullRegen": 0, "hexMoved": 0}, true)
	R.useCommand("player")
	R.events.clear()
	R.B["round"] = 2
	R.startSideTurn("player")
	var heals: Array = R.events.filter(func(ev): return ev.get("t") == "heal" and ev.get("unit") == P[0]["id"]).map(func(ev): return [ev["source"], float(ev["amount"])])
	var words: Array = R.events.filter(func(ev): return ev.get("t") == "float" and ev.get("unit") == P[0]["id"] and str(ev["text"]).ends_with(" hull")).map(func(ev): return [ev["text"], ev["color"]])
	check(float(P[0]["hp"]) == 110.0 and heals == [["khepra_rider", 10.0]] and words == [["+10 hull", "#ddc4ff"]] and P[0].get("treeRepaired") == 1 and P[0].get("treeRepairedRound") == 2,
		"Seveth's wall repairs 10 hull in Eclipse violet and counts as a repair %s %s" % [heals, words])


func _yard() -> void:
	C.seed_rng(5051)
	C.META = C.migrateMeta(C.defaultMeta())
	C.newRun("vex", "sunward")
	var ship: Dictionary = C.derive(C.RUN["fleet"][0])
	for relics in [[], ["b_unfinished"]]:
		C.RUN["relics"] = relics
		var cored: bool = not relics.is_empty()
		for row in [["ion", "2.7x vs shields"], ["lance", "60% shield pierce"]]:
			var line: String = Yard.weapon_summary(C, ship, R.mkWeapon(row[0], "F", {}))["summary_line"]
			check(line.contains(row[1]) and line.contains("35% armor pierce") == cored, "the yard shows every fact of the %s: %s" % [row[0], line])


# ---------------- the cold reload ----------------
func _step(game: API) -> Array:
	if game.phase == "enemy": return game.step()
	var waiting := game._pendingP()
	if waiting.is_empty(): game.end_activation()
	else: game.ai_activate(waiting[0]["id"])
	return game.take_events()


func _state(game: API) -> Array:   # the dice, the id counter, the battle, every ship and the run
	var rules = game.R
	var ships := []
	for x in rules.B["units"]: ships.append(JSM.canon(x, "u", {"t": 1, "ship": 1}))
	return [game.phase, rules.rng.rng_s, rules.UID, JSM.canon(rules.B, "b", {"units": 1, "cfg": 1, "prog": 1}), ships, JSM.canon(rules.RUN, "", {}, true)]


func _powers(game: API) -> Array:   # what the build is worth on each ship right now
	var rules = game.R
	var out := [rules.rfx("claimSurge"), rules.rfx("foldOpen"), rules.hasBoon("d_jugg"), rules.hasBoon("d_arcflash")]
	for x in rules.caps("player"):
		out.append([x["id"], rules.derive(x["ship"])["maxHp"], JSM.canon(x["fx"], "", {}, true), rules.canAbility(x), rules.ramBraced(x), rules.postFireMp(x), rules.abilityCd(x)])
	return out


func _cold_reload() -> void:
	# A Keystone at Mk II, two Linked Duos, two flagship trophies, a Mk III ship and a wounded one.
	_battle(["penitent", "d_jackal", "warden"], 3, {"relics": ["b_claim", "b_unsetting"], "boons": [{"id": "d_jugg", "r": 1}, {"id": "d_arcflash", "r": 0}, {"id": "s_arc", "r": 1}, {"id": "s_chain", "r": 0}]})
	var run: Dictionary = R.RUN
	run.merge({"keystone": "d_jugg", "keystoneII": true}, true)
	run["fleet"][0]["mk"] = 3
	for ship in run["fleet"]: ship["hp"] = R.derive(ship)["maxHp"]
	run["fleet"][1]["hp"] = 30.0
	api.round_saves = true
	api.new_battle(run, {"kind": "battle", "fac": "meridian", "col": 3, "seed": 5051, "obj": "rout", "shape": "open", "map": "open", "dep": "line", "enemies": [{"tpl": "h_picket"}, {"tpl": "h_picket"}, {"tpl": "h_picket"}]})
	_line_up()
	E[0]["hp"] = 1.0
	for i in [1, 2]: _place(E[i], 13 - 2 * i, 6 * i, 3, {"maxHp": 4000.0, "hp": 4000.0, "shp": 60.0})
	# The flagship rams a kill, which braces it and banks the trophy's movement. One enemy answers, and the round is half played.
	var rammed: bool = api.ram(P[0]["id"])
	if api.phase == "player" and R.B.get("activeUnit") != null: api.end_activation()
	for i in 20:
		if api.phase == "enemy": api.step()
	P[1].merge({"fold": true, "hp": 30.0}, true)
	check(rammed and R.jt(E[0].get("dead")) and api.phase == "player" and int(R.B["round"]) == 1 and api._pendingP().size() == 2, "fixture: round 1 is half played (phase %s, round %s)" % [api.phase, R.B["round"]])
	api._round_capture()
	var snap := api.take_round_snapshot()
	if snap.is_empty():
		check(false, "the middle of the round saves: " + api.round_snap_error)
		return
	var text := Marshalls.raw_to_base64(snap["bytes"])   # as the campaign save keeps it
	var back := API.new()
	var why: String = back.load_rules()
	if why == "": why = back.restore_round(Marshalls.base64_to_raw(text), int(snap["size"]), str(snap["fp"]))
	check(why == "", "a fresh copy of the rules restores it %s" % why)
	if why != "": return
	var mine: Dictionary = back.unit(P[0]["id"])
	var hurt: Dictionary = back.unit(P[1]["id"])
	check(mine.get("claimNextMp") == 2 and R.jt(mine.get("braced")) and R.jt(hurt.get("fold")) and float(hurt["hp"]) == 30.0, "the banked movement, the Brace, the fold and the wound come back")
	check(back.R.RUN["keystone"] == "d_jugg" and back.R.RUN["keystoneII"] == true and float(mine["fx"]["ramPct"]) >= 0.7 - 1e-6 and mine["ship"]["mk"] == 3 and is_same(mine["ship"], back.R.RUN["fleet"][0]),
		"the Keystone, its second step and the Mk III ship come back, still tied to the campaign fleet")
	check(_state(api) == _state(back) and _powers(api) == _powers(back), "every value, effect and limit is the same")
	api.take_events()
	back.take_events()
	var steps := 0
	var surges := 0
	var bonus := -1.0
	var same := true
	while same and steps < 80 and api.phase in ["player", "enemy"] and int(R.B["round"]) <= 3:
		var before := int(R.B["round"])
		var told := _step(api)
		same = told == _step(back) and _state(api) == _state(back) and _powers(api) == _powers(back)
		surges += told.filter(func(ev): return ev.get("t") == "float" and ev.get("text") == "Claim surge" and ev.get("unit") == P[0]["id"]).size()
		if before == 1 and int(R.B["round"]) == 2: bonus = float(P[0]["mp"]) - maxf(1.0, float(P[0]["speed"]) - float(P[0]["st"]["engine"]))
		steps += 1
	check(same and steps >= 6 and int(R.B["round"]) >= 3 and api.halted == "" and back.halted == "", "both battles play on alike, dice and events included (%d steps, round %s)" % [steps, R.B["round"]])
	check(surges == 1 and bonus >= 2.0 and not P[0].has("claimNextMp"), "the banked movement arrives once, in round 2 (%d, +%s)" % [surges, bonus])
