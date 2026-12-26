# Issue 1560 (battle rules audit, Nov 21 2026) and R396 (Ryan, Nov 22 2026: firing ends a non-Glasswright ship's movement), on
# rules.gd. Based on contrib/opus/tools/rules_1560_tests.js (battle.js); issue 1885 replaces case 4 in the Godot check.
#   godot --headless --path godot --script res://rules/test/rules_1560_test.gd
# Three extra cases check Godot-only code: battle_api.move refusing a stale state, and the HUD volley preview (previewVolley).
# ramFrom (the browser's move-overlay ram marks) has no Godot twin, so case 15 checks ramInfo from a moved copy instead.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
var api
var R
var B: Dictionary
var P: Array
var E: Array

func fresh(fleet: Array, fac: String, enemies: Array, pfac: String = "sunward") -> void:
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": pfac, "fleet": fleet, "fac": fac, "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
	B = R.B; B["terrain"] = {}; B["log"] = []
	P = []; E = []
	for u in B["units"]:
		if R.jt(u.get("isSq")): u["dead"] = true; continue
		if u["side"] == "player": P.append(u)
		else: E.append(u)
	for i in range(P.size()): P[i]["q"] = 8; P[i]["r"] = 6 + 3 * i; P[i]["facing"] = 0
	for i in range(E.size()): E[i]["q"] = 16; E[i]["r"] = 6 + 3 * i; E[i]["facing"] = 3

func wpn(id: String, arc: String) -> Dictionary:
	var w = R.mkWeapon(id, arc, {}); w["fired"] = false; w["cdLeft"] = 0; w["off"] = 0
	return w

func near(a, b) -> bool: return absf(float(a) - float(b)) < 1e-9

func _init() -> void:
	api = API.new(); var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R
	var cases := [
		["R396: a Sunward ship that has fired cannot turn in place", c_r396_turn],
		["R396: a Glasswright turn after firing spends its post-fire move", c_r396_fade],
		["R396: a tree free turn (Cut and Turn) still turns a fired ship with no post-fire move left", c_r396_token],
		["R396: no ram after firing (non-Glasswright)", c_r396_ram],
		["1: a hit never heals a shieldless ship (damage taken stays at least 5%)", c_1],
		["2: a torpedo rear hit gives the real ship its Cut and Turn free turn only during Hunt", c_2],
		["3: escorts that flee are not raised again by the legion", c_3],
		["5: Fleet drill keeps a wider tree sync radius", c_5],
		["6: a ship that broke through does not charge the Command as a loss", c_6],
		["7: point defence adds no attack value against ships", c_7],
		["8: a captured carrier stops leading its old side's wings", c_8],
		["9: the forecast meets the same armour as the hit (gauss, shred)", c_9],
		["10: a planned position never counts the ship itself as an escort", c_10],
		["11: fleet focus reads the shield pool, not the four side catches", c_11],
		["12: in alternating play a ship that has acted, or a cooling gun, is no threat this round", c_12],
		["13: a turn in place does not give back the free dive (Vell T2a)", c_13],
		["15: no ram after firing, from the move overlay either", c_15],
		["16: the corona splash hits only a ship next to the target", c_16],
		["16: the corona splash counts over the ship it hit, not in the target's hull number", c_16_attrib],
		["17: Move clears but retired orders stay unavailable on the next turn", c_17],
		["18: the Garrison ally never turns a loss into a retreat", c_18_garrison],
		["18: the Chorus free pivot is offered with no movement left", c_18_pivot],
		["18 (Godot): a move to a hex the ship cannot reach is refused", c_18_move],
		["18 (Godot): a stale path to a still-reachable hex walks the legal path and pays its cost", c_18_stale_path],
		["18 (Godot): the same path with a stale cost pays today's cost", c_18_stale_cost],
		["R466: a raider spreads two slips along a six-hex course", c_r466_raider],
		["R466: a frigate takes the equal-cost route around an allied battleship (a dreadnought covers two hexes since R497)", c_r466_ally],
		["R466: an allied hex still counts if another route reaches it with a pivot", c_r466_ally_pivot],
		["R466: two 60-degree bends beat one 120-degree bend at equal cost", c_r466_bend_angle],
		["R466: a longer flight around an ally still counts as the shortest move", c_r466_move_count],
		["R466: All Scars still distinguishes routes that pass different enemies", c_r466_scars],
		["R466: the flight preserves Standard Forward eligibility", c_r466_standard_forward],
		["R466: Mirror Aside keeps the used and unused dive states distinct", c_r466_mirror_aside],
		["R466: squadron routes straighten and avoid allied ships", c_r466_squadron],
		["18 (Godot): the volley preview never reads a miss as a landed hit", c_18_preview_route],
		["18 (Godot): the torpedo preview adds a Hunter torpedo weakness", c_18_preview_hunter],
	]
	var ok := 0; var bad := 0
	for c in cases:
		var r: Array = c[1].call()
		if r[0]: ok += 1; print("ok    ", c[0])
		else: bad += 1; printerr("FAIL  ", c[0], ": ", r[1])
	print("Issue 1560 rules tests (rules.gd): ", ok, " ok, ", bad, " FAIL")
	quit(1 if bad > 0 else 0)

# ---------- R396 ----------
func c_r396_turn() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]
	u["mp"] = 4; u["turnsLeft"] = 2; u["postFire"] = true; u["postMp"] = 0
	return [R.canRotate(u) == false, "canRotate " + str(R.canRotate(u))]
func c_r396_fade() -> Array:
	fresh(["i_blade"], "meridian", ["h_picket"], "glasswrights"); var u = P[0]
	u["mp"] = 4; u["turnsLeft"] = 2; u["postFire"] = true; u["postMp"] = 2; u["pivotUsed"] = true
	R.rotateUnit(u, 1); R.rotateUnit(u, 1)
	return [R.z0(u.get("postMp")) == 0 and R.postFireMp(u) == 0, "postMp " + str(u.get("postMp")) + ", postFireMp " + str(R.postFireMp(u))]
func c_r396_token() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]
	u["mp"] = 4; u["turnsLeft"] = 2; u["postFire"] = true; u["postMp"] = 0; u["treeFreeTurn"] = 1; var f0 = int(u["facing"])
	var can: bool = R.canRotate(u); R.rotateUnit(u, 1)
	var ok: bool = can and int(u["facing"]) != f0 and R.z0(u.get("treeFreeTurn")) == 0 and R.z0(u.get("postMp")) == 0 and int(u["mp"]) == 4 and R.canRotate(u) == false
	return [ok, "canRotate " + str(can) + ", facing " + str(f0) + " to " + str(u["facing"]) + ", token " + str(u.get("treeFreeTurn")) + ", postMp " + str(u.get("postMp")) + ", mp " + str(u["mp"])]
func c_r396_ram() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]; var t = E[0]
	u["q"] = 5; u["r"] = 5; u["facing"] = 0; t["q"] = 8; t["r"] = 5; u["mp"] = 4
	var before: bool = R.ramInfo(u) != null; u["postFire"] = true; u["postMp"] = 0; var after = R.ramInfo(u)
	return [before and after == null, "ram before firing " + str(before) + ", after " + str(after != null)]
# ---------- group A ----------
func c_1() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var t = P[0]
	t["shMax"] = 0; t["ironCarry"] = 0.95; var m = R.cmdTaken(t)
	return [near(m, 0.05), "cmdTaken " + str(m)]
func c_2() -> Array:
	fresh(["penitent"], "eclipse", ["d_harvester"]); var u = P[0]; var t = E[0]
	for x in E: x["weapons"] = []
	u["q"] = 5; u["r"] = 5; u["facing"] = 0; t["q"] = 8; t["r"] = 5; t["facing"] = 0; t["hp"] = 9999; t["maxHp"] = 9999
	u["weapons"] = [wpn("torp", "F")]; B["tree"] = [{"k": "cutTurn", "key": "t1560:cutTurn"}]; u["treeFreeTurn"] = 0
	for active in [false, true]:
		if active: B["cmd"] = {"id": "hunt", "side": "player", "round": B["round"], "tier": 0}
		u["weapons"][0]["fired"] = false; u["weapons"][0]["cdLeft"] = 0; u["postFire"] = false
		var hp = t["hp"]; R.rng.rnd_seed(7)
		if not R.fireWeapon(u, 0, t) or t["hp"] >= hp: return [false, "fixture: torpedo did not hit hull"]
		if R.z0(u.get("treeFreeTurn")) != int(active): return [false, "Hunt %s, real ship free turns %s" % [active, u.get("treeFreeTurn")]]
	return [true, ""]
func c_3() -> Array:
	fresh(["penitent"], "eclipse", ["d_harvester", "d_jackal", "d_scythe"])
	B["cfg"]["kind"] = "boss"; var boss = E[0]; boss["boss"] = true; boss["hp"] = floor(boss["maxHp"] * 0.4)
	var wreck = E[1]; wreck["dead"] = true; wreck["riseAt"] = B["round"]; wreck["fled"] = false
	R.escortsBreak(); var risen: Array = R.legionTurn("enemy")
	return [R.jt(wreck.get("dead")) and wreck.get("riseAt") == null and risen.size() == 0, "wreck dead " + str(wreck.get("dead")) + ", riseAt " + str(wreck.get("riseAt")) + ", risen " + str(risen.size())]
func c_5() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"])
	B["syncR"] = {"player": 8}; R.applyVerb("drill")
	return [near(R.syncR("player"), 8) and float(R.syncDmg("player")) >= 0.2, "syncR " + str(R.syncR("player")) + ", syncDmg " + str(R.syncDmg("player"))]
func c_6() -> Array:
	fresh(["penitent", "harrow"], "meridian", ["h_picket"])
	B["round"] = 1; P[1]["dead"] = true; P[1]["exited"] = true; P[1]["fled"] = true
	return [near(R.cmdTier(), 0), "cmdTier " + str(R.cmdTier())]
# ---------- group B ----------
func c_7() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]; var t = E[0]
	u["q"] = 5; u["r"] = 5; t["q"] = 7; t["r"] = 5; var flak = wpn("flak", "T")
	var v = R.evalOffense(u, [flak], [t]); var vv = R.evalOffenseVet(u, [flak], [t], null)
	return [near(v, 0) and near(vv, 0), "evalOffense " + str(v) + ", evalOffenseVet " + str(vv)]
func c_8() -> Array:
	fresh(["penitent"], "meridian", ["h_picket", "h_picket"]); var c = P[0]; var w = E[1]
	w["isSq"] = true; w["parent"] = c["id"]; c["stance"] = "screen"
	var n: int = R.squadronsOf(c).size(); var st = R.wingStance(w)
	return [n == 0 and str(st) == "strike", "wings counted " + str(n) + ", wing stance " + str(st)]
func c_9() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]; var t = E[0]
	u["q"] = 5; u["r"] = 5; u["facing"] = 0; t["q"] = 7; t["r"] = 5; t["facing"] = 3; t["shp"] = 0; R.syncShields(t); t["armor"] = 0.4; t["shredded"] = 0
	var w = wpn("gauss", "F"); w["armorPierce"] = 0.5; w["pierce"] = 0
	var e = R.expectedVs(u, w, t); var want = e.raw * (1 - 0.2) * R.braceMul(t) * R.cmdTaken(t) * R.guardMul(t)
	return [absf(e.hull - want) < 1e-6, "hull " + str(e.hull) + ", want " + str(want)]
func c_10() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]
	u["q"] = 6; u["r"] = 6; var fx = u["fx"].duplicate(); fx["lineGuard"] = 0.3; u["fx"] = fx
	var v = R.stateView(u, {"q": 7, "r": 6, "f": 0}); var m = R.guardMul(v)
	return [near(m, 1), "guardMul " + str(m)]
func c_11() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var t = P[0]; var sh = R.aiShooters()
	t["sh"] = [0, 0, 0, 0]; var a = R.aiFocusVal(t, sh); t["sh"] = [999, 999, 999, 999]; var b = R.aiFocusVal(t, sh)
	return [near(a, b), "with no side catches " + str(a) + ", with 999 each " + str(b)]
func c_12() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var p = P[0]; B["alt"] = true
	var w = null
	for x in p["weapons"]:
		if x["k"] != "flak": w = x; break
	w["fired"] = false; w["cdLeft"] = 0; p["braced"] = false
	p["activated"] = true; var a = R.aiGunLive(p, w); p["activated"] = false; w["cdLeft"] = 1; var b = R.aiGunLive(p, w)
	return [a == false and b == false, "activated " + str(a) + ", cooling " + str(b)]
# ---------- group C ----------
func c_13() -> Array:
	fresh(["penitent"], "meridian", ["h_picket", "h_picket"]); var u = P[0]
	u["q"] = 8; u["r"] = 8; u["facing"] = 0; u["mp"] = 4; u["turnsLeft"] = 2; E[0]["q"] = 9; E[0]["r"] = 8; E[1]["q"] = 9; E[1]["r"] = 9
	B["tree"] = [{"k": "mirrorAside", "key": "t1560:mirrorAside"}]; B["cmd"] = {"id": "surge", "side": "player", "round": B["round"], "tier": 0}
	var two := 0
	for s in R.computeReach(u).states:
		var n := 0
		for p in s.path:
			if R.jt(p.get("dived")): n += 1
		if n >= 2: two += 1
	return [two == 0, "states that dive twice for free " + str(two)]
func c_15() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]; var t = E[0]
	u["q"] = 4; u["r"] = 5; u["facing"] = 0; t["q"] = 8; t["r"] = 5; u["mp"] = 4; u["postFire"] = true; u["postMp"] = 0
	var v = R.dup(u); v["q"] = 5; v["r"] = 5; v["mp"] = 3
	var r = R.ramInfo(v)
	return [r == null, "ram from the moved copy " + str(r != null)]
func c_16() -> Array:
	fresh(["penitent"], "meridian", ["h_picket", "h_picket"]); var u = P[0]; var t = E[0]; var far = E[1]
	u["q"] = 5; u["r"] = 5; u["facing"] = 0; t["q"] = 8; t["r"] = 5; far["q"] = 8; far["r"] = 12; var hp0 = far["hp"]
	var w = wpn("doom", "F"); u["weapons"] = [w]
	B["tree"] = [{"k": "arcsWarm", "key": "t1560:arcsWarm", "n": 0.25}]; B["volleyMul"] = {"side": "player", "m": 1}
	var res = {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}
	R.landVolley(u, w, t, {"quad": R.shieldQuad(t, u), "shBefore": R.z0(t.get("shp")), "shots": [true], "called": null, "res": res})
	return [far["hp"] == hp0, "ship 7 hexes away lost " + str(hp0 - far["hp"])]
func c_16_attrib() -> Array:
	fresh(["penitent"], "meridian", ["h_picket", "h_picket"]); var u = P[0]; var t = E[0]; var nb = E[1]
	u["q"] = 5; u["r"] = 5; u["facing"] = 0; t["q"] = 8; t["r"] = 5; nb["q"] = 9; nb["r"] = 5
	var th0 = float(t["hp"]); var n0 = float(nb["hp"]) + float(R.z0(nb.get("shp")))
	var w = wpn("doom", "F"); u["weapons"] = [w]
	B["tree"] = [{"k": "arcsWarm", "key": "t1560:arcsWarm", "n": 0.25}]; B["volleyMul"] = {"side": "player", "m": 1}
	var res = {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}
	R.landVolley(u, w, t, {"quad": R.shieldQuad(t, u), "shBefore": R.z0(t.get("shp")), "shots": [true], "called": null, "res": res})
	var nLost = n0 - float(nb["hp"]) - float(R.z0(nb.get("shp")))
	return [int(R.hdist(t, nb)) == 1 and nLost > 0 and near(res.hull, th0 - float(t["hp"])), "target lost " + str(th0 - float(t["hp"])) + ", res.hull " + str(res.hull) + ", neighbour lost " + str(nLost)]
func c_17() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]
	u["moved"] = true; R.startSideTurn("player")
	return [u["moved"] == false and not R.canOrder(u, "full"), "moved " + str(u["moved"]) + ", full " + str(R.canOrder(u, "full"))]
func c_18_garrison() -> Array:
	fresh(["penitent", "harrow"], "meridian", ["h_picket"])
	P[0]["dead"] = true; P[1]["reinf"] = true
	return [R.survivorsP() == 0, "survivors " + str(R.survivorsP())]
func c_18_pivot() -> Array:
	fresh(["b_spitter"], "meridian", ["h_picket"], "chorus"); var u = P[0]
	u["mp"] = 0; u["turnsLeft"] = 1; u["pivotUsed"] = false; u["postFire"] = false
	var turned := 0
	for s in R.computeReach(u).states:
		if int(s.q) == int(u["q"]) and int(s.r) == int(u["r"]) and int(s.f) != int(u["facing"]): turned += 1
	return [turned > 0, "turned states " + str(turned)]
func c_18_move() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]
	api.phase = "player"; u["mp"] = 4; u["activated"] = false
	var q0 = u["q"]; var r0 = u["r"]
	var st = {"q": q0 + 9, "r": r0, "f": 0, "t": 0, "cost": 1, "path": [{"q": q0 + 9, "r": r0, "f": 0}]}
	var moved = api.move(u["id"], st)
	return [moved == false and u["q"] == q0, "move accepted " + str(moved) + ", now at q " + str(u["q"])]
func c_18_stale_path() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]
	api.phase = "player"; u["mp"] = 4; u["activated"] = false
	var real = null
	for s in R.computeReach(u, true).states:
		if float(s.cost) == 1.0 and int(s.t) == 0 and not (int(s.q) == int(u["q"]) and int(s.r) == int(u["r"])): real = s; break
	if real == null: return [false, "no one-step state"]
	var st = {"q": real.q, "r": real.r, "f": real.f, "t": 0, "cost": 3, "path": [{"q": int(u["q"]) + 1, "r": int(u["r"]) + 2, "f": 0}, {"q": real.q, "r": real.r, "f": real.f}]}
	var moved = api.move(u["id"], st)
	return [moved and int(u["q"]) == int(real.q) and int(u["r"]) == int(real.r) and int(u["mp"]) == 3, "moved " + str(moved) + ", at " + str(u["q"]) + "," + str(u["r"]) + ", mp " + str(u["mp"])]
func c_18_stale_cost() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]
	api.phase = "player"; u["mp"] = 4; u["activated"] = false
	var real = null
	for s in api.reach(u.id):
		if float(s.cost) == 1.0 and int(s.t) == 0 and not (int(s.q) == int(u["q"]) and int(s.r) == int(u["r"])): real = s; break
	if real == null: return [false, "no one-step state"]
	var st = real.duplicate(true); st["cost"] = 3
	var moved = api.move(u["id"], st)
	return [moved and int(u["q"]) == int(real.q) and int(u["mp"]) == 3, "moved " + str(moved) + ", mp " + str(u["mp"])]
func _r466_state(u: Dictionary, q: int, r: int, turns := 0) -> Dictionary:
	for st in api.reach(u["id"]):
		if st.q == q and st.r == r and st.f == u["facing"] and st.t == turns: return st
	return {}
func c_r466_raider() -> Array:
	fresh(["c_raider"], "meridian", ["h_picket"], "hullbreakers")
	var u: Dictionary = P[0]; u["mp"] = 6
	var start_q := int(u.q); var start_r := int(u.r)
	var st := _r466_state(u, start_q + 4, start_r + 2)
	if st.is_empty(): return [false, "zero-turn route missing"]
	var slips: Array = []
	for i in range(st.path.size()):
		if st.path[i].has("slip"): slips.append(i)
	var ok: bool = st.cost == 6 and st.path.size() == 6 and slips.size() == 2
	if ok: ok = slips[0] > 0 and slips[1] < 5 and slips[1] - slips[0] > 1
	return [ok, "slips at steps " + str(slips) + ", cost " + str(st.cost)]
func c_r466_ally() -> Array:
	fresh(["warden", "cathedral"], "meridian", ["h_picket"])
	var u: Dictionary = P[0]; var ally: Dictionary = P[1]
	u["mp"] = 3; u["activated"] = false; api.phase = "player"
	var q := int(u.q); var r := int(u.r); var id := str(u.id)
	var stale := _r466_state(u, q + 1, r + 1)
	ally["q"] = q + 1; ally["r"] = r
	var preview := _r466_state(u, q + 1, r + 1)
	if preview.is_empty() or stale.is_empty(): return [false, "zero-turn route missing"]
	var cheaper := _r466_state(u, q + 2, r)
	var live = api._reachable(u, preview)
	var fallback = api._reachable(u, stale)
	var at_r := int(preview.path[0].r)
	var ok: bool = preview.cost == 3 and preview.path.size() == 2 and at_r == r + 1
	ok = ok and not cheaper.is_empty() and cheaper.cost == 2 and cheaper.path[0].q == q + 1 and cheaper.path[0].r == r
	ok = ok and live != null and live.path == preview.path and fallback != null and fallback.path == preview.path
	R.events.clear()
	var moved: bool = api.move(id, stale)
	var played := false
	for ev in R.events:
		if ev.t == "move" and ev.unit == id and ev.path == preview.path: played = true
	ok = ok and moved and played and u.q == q + 1 and u.r == r + 1 and u.facing == 0 and u.mp == 0
	return [ok, "first hex " + str(preview.path[0]) + ", played preview " + str(played)]
func c_r466_ally_pivot() -> Array:
	fresh(["h_picket", "h_dominion"], "meridian", ["h_picket"], "meridian")
	var u: Dictionary = P[0]; var ally: Dictionary = P[1]
	var q := int(u.q); var r := int(u.r)
	u["mp"] = 6; u["turnsLeft"] = 2
	ally["q"] = q - 3; ally["r"] = r + 1
	var st := _r466_state(u, q - 4, r + 1, 2)
	if st.is_empty(): return [false, "two-turn route missing"]
	var entered := false
	for step in st.path:
		if not step.get("rot", false) and step.q == ally.q and step.r == ally.r: entered = true
	return [st.cost == 6 and not entered, "cost " + str(st.cost) + ", entered the allied hex " + str(entered)]
func _r466_travel(path: Array) -> Array[Vector2i]:
	var travel: Array[Vector2i] = []
	for p in path:
		if not p.get("rot", false): travel.append(Vector2i(int(p.q), int(p.r)))
	return travel
func _r466_picket_state(u: Dictionary) -> Dictionary:
	for st in api.reach(u.id):
		if st.q == 10 and st.r == 8 and st.f == 3 and st.t == 1: return st
	return {}
func _r466_picket() -> Dictionary:
	var u: Dictionary = P[0]
	u.q = 8; u.r = 10; u.facing = 4; u.mp = 5; u.turnsLeft = 1; u.activated = false
	api.phase = "player"
	return u
func c_r466_bend_angle() -> Array:
	# Vorn: both detours cross the ally (9,8). The other cost-5 route
	# travels (8,9), (8,8), pivots, then reverses through (9,8), (10,8).
	fresh(["h_picket", "h_dominion"], "meridian", ["h_picket"], "meridian")
	var u := _r466_picket()
	P[1].q = 9; P[1].r = 8
	E[0].q = 9; E[0].r = 9
	var st := _r466_picket_state(u)
	if st.is_empty(): return [false, "cost-5 detour missing"]
	var travel := _r466_travel(st.path)
	return [st.cost == 5 and travel == [Vector2i(8, 9), Vector2i(9, 8), Vector2i(10, 8)], str(travel)]
func c_r466_move_count() -> Array:
	# Sable: the straight two-hex slip crosses an ally. Flying the cost-5
	# three-hex curve must not grant the third hex of evasion.
	fresh(["h_picket", "h_dominion"], "meridian", ["h_picket"], "meridian")
	var u := _r466_picket()
	P[1].q = 9; P[1].r = 9
	var st := _r466_picket_state(u)
	if st.is_empty(): return [false, "cost-5 detour missing"]
	var travel := _r466_travel(st.path)
	var viewed = R.stateView(u, st).hexMoved
	R.events.clear()
	var moved: bool = api.move(u.id, st)
	var flew := false
	for ev in R.events:
		if ev.t == "move" and ev.unit == u.id: flew = ev.path == st.path
	var ok: bool = st.cost == 5 and travel == [Vector2i(8, 9), Vector2i(9, 8), Vector2i(10, 8)]
	ok = ok and moved and flew and viewed == 2 and u.hexMoved == 2 and u.mp == 0 and u.facing == 3
	return [ok, "flown %s, counted %s in preview and %s on commit" % [travel, viewed, u.hexMoved]]
func c_r466_scars() -> Array:
	fresh(["c_raider"], "meridian", ["h_picket"], "hullbreakers")
	var u: Dictionary = P[0]; u["mp"] = 2
	E[0]["q"] = u.q + 2; E[0]["r"] = u.r - 1
	B["tree"] = [{"k": "allScars", "key": "t2334:allScars"}]
	B["cmd"] = {"id": "surge", "side": "player", "round": B["round"], "tier": 0}
	var passed: Array = []
	for st in api.reach(u.id):
		if st.q == u.q + 1 and st.r == u.r + 1 and st.f == u.facing and st.t == 0 and st.cost == 2:
			passed.append(st.passed)
	var bonus := _r466_state(u, int(u.q) + 3, int(u.r))
	var ok: bool = passed.has([]) and passed.has([E[0].id]) and not bonus.is_empty() and bonus.cost == 3
	return [ok, "passed-enemy sets " + str(passed) + ", the bonus reaches three hexes " + str(not bonus.is_empty())]
func c_r466_standard_forward() -> Array:
	fresh(["h_picket", "h_dominion", "h_picket"], "meridian", ["h_picket"], "meridian")
	var u := _r466_picket()
	var flag: Dictionary = P[1]; u.pflag = false; flag.pflag = true
	flag.q = 10; flag.r = 10
	P[2].q = 9; P[2].r = 9
	u.mp = 4
	if not _r466_picket_state(u).is_empty(): return [false, "control could afford the move without Standard Forward"]
	B["tree"] = [{"k": "standardForward", "key": "t2334:standardForward"}]
	var st := _r466_picket_state(u)
	if st.is_empty(): return [false, "Standard Forward did not grant the fifth MP"]
	var travel := _r466_travel(st.path)
	var ok: bool = st.cost == 5 and R.treePathTowardFlag(u, st) and travel == [Vector2i(9, 9), Vector2i(10, 8)]
	var moved: bool = api.move(u.id, st)
	if not (ok and moved and R.jt(B.tr.logged.get("t2334:standardForward"))): return [false, "bonus route " + str(travel)]

	# The original equal-cost route leaves the radius. A route that stays
	# within and skips the ally must not switch on the lineage effect.
	fresh(["h_picket", "h_dominion", "h_picket"], "meridian", ["h_picket"], "meridian")
	u = P[0]; u.q = 10; u.r = 8; u.mp = 5; u.turnsLeft = 0; u.pflag = false; u.activated = false
	flag = P[1]; flag.q = 6; flag.r = 9; flag.pflag = true
	P[2].q = 10; P[2].r = 10
	var open := _r466_state(u, 9, 10)
	if open.is_empty() or not R.treePathTowardFlag(u, open): return [false, "control missed the smoother route inside the radius"]
	B["tree"] = [{"k": "standardForward", "key": "t2334:standardForward"}]
	var outside := _r466_state(u, 9, 10)
	if outside.is_empty(): return [false, "the original outside route is missing"]
	api.phase = "player"
	ok = outside.cost == open.cost and not R.treePathTowardFlag(u, outside) and api.move(u.id, outside)
	return [ok and not R.jt(B.tr.logged.get("t2334:standardForward")), "inside %s, outside %s" % [open.path, outside.path]]
func c_r466_mirror_aside() -> Array:
	fresh(["h_picket", "h_dominion"], "meridian", ["h_picket"], "meridian")
	var u: Dictionary = P[0]; u.mp = 3; u.turnsLeft = 0
	P[1].q = u.q; P[1].r = u.r + 1
	E[0].q = u.q + 1; E[0].r = u.r
	B["tree"] = [{"k": "mirrorAside", "key": "t2334:mirrorAside"}]
	B["cmd"] = {"id": "surge", "side": "player", "round": B["round"], "tier": 0}
	var used := {}; var unused := {}
	for st in api.reach(u.id):
		if st.q != u.q + 1 or st.r != u.r + 1 or st.f != u.facing or st.cost != 3: continue
		if st.dived == 1: used = st
		else: unused = st
	if used.is_empty() or unused.is_empty(): return [false, "a dive state is missing"]
	var ok: bool = used.path[0].get("dived", 0) == 1 and not unused.path[0].has("dived")
	ok = ok and _r466_travel(used.path)[0] == Vector2i(E[0].q, E[0].r)
	ok = ok and _r466_travel(unused.path)[0] == Vector2i(P[1].q, P[1].r)
	api.phase = "player"; u.activated = false
	return [ok and api.move(u.id, used) and R.jt(u.get("treeDiveUsed")), "used %s, unused %s" % [used.path, unused.path]]
func c_r466_squadron() -> Array:
	fresh(["h_vanguard", "h_picket"], "meridian", ["h_picket"], "meridian")
	P[0].r = 11; P[1].r = 12
	var wing: Dictionary = R.makeWing(P[0], {"q": 8, "r": 6}, R.wingKind(P[0]))
	wing.mp = 6; wing.facing = 0
	var st := _r466_state(wing, 12, 8)
	if st.is_empty(): return [false, "six-hex squadron route missing"]
	var travel := _r466_travel(st.path)
	if travel.size() != 6: return [false, str(travel)]
	var smooth := travel[1].y == 7 and travel[4].y == 8
	P[1].q = travel[1].x; P[1].r = travel[1].y
	var around := _r466_state(wing, 12, 8)
	if around.is_empty(): return [false, "ally blocked the squadron end state"]
	var reach: Dictionary = R.computeReach(wing, true, true)
	for s in reach.states:
		if s.q != 12 or s.r != 8 or s.f != 0: continue
		var deferred: bool = not s.has("path")
		var resolved: Dictionary = R.resolveReachRoute(reach, s)
		var detour := _r466_travel(around.path)
		return [smooth and around.cost == 6 and not detour.has(travel[1]) and deferred and resolved.path == around.path,
			"open %s, around ally %s" % [travel, detour]]
	return [false, "states-only search missed the squadron destination"]
func _preview_shield(t, pool: float) -> float:
	var u = P[0]
	t["shp"] = pool; R.syncShields(t)
	var w = wpn("autocannon", "F"); w["shots"] = 6; u["weapons"] = [w]
	var out = R.previewVolley(u, [0], t)
	return float(out[0]["shield"]) if out.has(0) else -1.0
func c_18_preview_route() -> Array:
	fresh(["penitent"], "meridian", ["h_dominion"]); var u = P[0]; var t = E[0]
	u["q"] = 5; u["r"] = 5; u["facing"] = 0; t["q"] = 8; t["r"] = 5; t["facing"] = 3
	var a = _preview_shield(t, 9.0); var b = _preview_shield(t, 9.4)
	return [absf(a - b) < 1e-6, "shield with a 9 pool " + str(a) + ", with 9.4 " + str(b)]
func c_18_preview_hunter() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"]); var u = P[0]; var t = E[0]
	u["q"] = 5; u["r"] = 5; u["facing"] = 0; t["q"] = 8; t["r"] = 5; t["facing"] = 3
	var w = wpn("torp", "F"); u["weapons"] = [w]
	var p0 = R.previewVolley(u, [0], t)
	if not p0.has(0): return [false, "no preview"]
	var plain = float(p0[0]["hit"])
	t["hunter"] = true; B["hunter"] = {"weak": ["torp"], "fac": "meridian"}
	var weak = float(R.previewVolley(u, [0], t)[0]["hit"])
	return [near(weak, minf(95.0, plain + 15.0)), "hit " + str(plain) + " plain, " + str(weak) + " with the weakness"]
