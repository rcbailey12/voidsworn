extends SceneTree

const API = preload("res://rules/battle_api.gd")
const Campaign = preload("res://campaign/campaign.gd")
const CaptainData = preload("res://rules/captain_data.gd")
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
	_steady_gate()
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
	_order_activation()
	_reassembly_credit()
	print("rules_2205: ", failures, " failures")
	quit(0 if failures == 0 else 1)


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
	print(("PASS " if ok else "FAIL ") + label)


func setup(admiral: String, fac: String, fleet: Array, picks: Array = [], capstone = null,
		enemies: Array = ["h_picket", "h_vanguard"], foe := "meridian") -> void:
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
	c.newRun("aelith", "glasswrights", {})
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
		c.newRun("aelith", "glasswrights", {})
		var flag: Dictionary = c.flagshipOf()
		for perk in flag.cap.perks:
			if perk == "stubborn" or (perk == "rapid" and c.HULLS[flag.tpl].ab == "launch"): good = false
	check(good and not c._captain_perk_pool(c.newShip("b_drone")).has("deflector"), "W1 veteran and promotion offers exclude dead perks")
	c.RUN.fleet = [c.newShip("i_wisp")]
	c.RUN.patrons = ["iron", "storm"]
	check(not c.boonOfferPool("iron").has("i_brace") and not c.boonOfferPool("iron").has("i_wall"), "W7 a Glasswright fleet cannot use Brace boons")
	c.RUN.fleet.append(c.newShip("warden"))
	check(c.boonOfferPool("iron").has("i_brace"), "W7 an allied ship can make a Brace offer useful")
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


func _steady_ref_pool(sh: Dictionary) -> Array:
	var hull: Dictionary = c.HULLS[sh["tpl"]]; var d: Dictionary = c.derive(sh)
	var owned: Array = (sh["cap"] as Dictionary)["perks"]; var ab: Variant = hull.get("ab")
	var ab_row: Dictionary = c.TB.ABILITIES[ab] if c.TB.ABILITIES.has(ab) else {}
	var cd: float = float(ab_row.get("cd", 0)) - float(c.z0((d["fx"] as Dictionary).get("cdMod")))
	if ab != "launch" and float(c.z0(c.runFx().get("coolant"))) > 0.0: cd -= 1.0
	var ws: Array = d["weapons"]; var out: Array = []
	for id in CaptainData.offer_ids(c.PERKS):
		if owned.has(id) or (id == "rapid" and cd <= 1.0) or (id == "laststand" and c.hasBoon("L_iron")) or (id == "wing" and not (ab == "launch" and float(d["hangar"]) > 0.0)): continue
		if id == "broad" and not ws.any(func(w: Dictionary) -> bool: return w["arc"] in ["P", "S"]): continue
		if id == "lanceadept" and not ws.any(func(w: Dictionary) -> bool: return w["k"] in ["lance", "torp"]): continue
		if id == "steady" and not ws.any(func(w: Dictionary) -> bool: return w["k"] != "flak" and float(w["r"]) > float(w["opt"]) and float(w["fall"]) > 0.0): continue
		out.append(id)
	return out


func _steady_gate() -> void:
	var prev_clock: bool = c.fixed_clock; var step: float = float(r.TB.RANGE_STEP)
	c.fixed_clock = true; c.B = null; r.RUN = null; c.newRun("vex", "sunward", {})
	c.RUN["relics"] = []; c.RUN["boons"] = []; c.RUN["aspect"] = null; c.RUN["reserve"] = []
	var rcost := func(w: Dictionary, dist: int, la: float) -> float:
		var best: float = float(w["opt"]) + la
		return maxf(0.0, minf(float(dist), best) - 1.0) * step + maxf(0.0, float(dist) - best) * float(w["fall"])
	var tpls: Array = c.HULLS.keys().filter(func(k): return not (c.HULLS[k] as Dictionary).has("sq") and not bool((c.HULLS[k] as Dictionary).get("boss", false)))
	tpls.sort()
	var mounts := 0; var dists := 0; var fall_ok := true; var pool_ok := true; var gain_ok := true; var ineligible: Array = []
	for tpl in tpls:
		var sh: Dictionary = c.newShip(tpl, false); var dws: Array = c.derive(sh)["weapons"]; var struct_ok := false; var range_gain := false
		for w: Dictionary in dws:
			if w["k"] == "flak": continue
			var wr: int = int(w["r"]); var wo: float = float(w["opt"]); var wf: float = float(w["fall"]); mounts += 1; dists += wr
			if float(wr) > wo and wf > 0.0: struct_ok = true; fall_ok = fall_ok and wf > step
			for dist in range(1, wr + 1):
				if float(rcost.call(w, dist, 2.0)) < float(rcost.call(w, dist, 0.0)): range_gain = true
		var pool: Array = c._captain_perk_pool(sh)
		pool_ok = pool_ok and pool == _steady_ref_pool(sh) and pool.has("steady") == struct_ok; gain_ok = gain_ok and struct_ok == range_gain
		if not pool.has("steady"): ineligible.append(tpl)
	check(tpls.size() == 43 and mounts == 97 and dists == 465 and fall_ok and pool_ok and gain_ok and ineligible == ["b_razor_s", "vs_harrow_t"],
		"S1 43-hull sweep gates Steady hand on derived range and falloff > RANGE_STEP")
	var w_ac: Dictionary = c.derive(c.newShip("warden", false))["weapons"][0]; var h_tur: Dictionary = c.derive(c.newShip("harrow", false))["weapons"][1]
	var prow_sh: Dictionary = c.newShip("vs_harrow_t", false); c.RUN["flagUid"] = prow_sh["uid"]; c.RUN["aspect"] = "lancer"
	var prow_w: Dictionary = c.derive(prow_sh)["weapons"][0]
	var reach_ok: bool = int(prow_w["r"]) == 7 and int(prow_w["opt"]) == 7 and not c._captain_perk_pool(prow_sh).has("steady")
	c.RUN["aspect"] = null; c.RUN["boons"] = [{"id": "a_long", "r": 2}]
	var lance_sh: Dictionary = c.newShip("i_wisp_l", false); var lance_w: Dictionary = c.derive(lance_sh)["weapons"][0]
	reach_ok = reach_ok and int(lance_w["r"]) == 7 and int(lance_w["opt"]) == 6 and c._captain_perk_pool(lance_sh).has("steady")
	c.RUN["boons"] = []; c.RUN["flagUid"] = c.RUN["fleet"][0]["uid"]
	var syn := func(ws: Array) -> bool: return CaptainData.perk_pool(["steady"], [], {"weapons": ws}, true, 3.0, false).has("steady")
	check(is_equal_approx(float(rcost.call(w_ac, 3, 0.0)) - float(rcost.call(w_ac, 3, 2.0)), 2.0)
		and is_equal_approx(float(rcost.call(w_ac, 4, 0.0)) - float(rcost.call(w_ac, 4, 2.0)), 4.0)
		and is_equal_approx(float(rcost.call(h_tur, 5, 0.0)) - float(rcost.call(h_tur, 5, 2.0)), 4.0) and reach_ok
		and not bool(syn.call([{"k": "flak", "arc": "T", "r": 4, "opt": 2, "fall": 10}]))
		and not bool(syn.call([{"k": "battery", "arc": "F", "r": 5, "opt": 3, "fall": 0}, {"k": "battery", "arc": "F", "r": 5, "opt": 5, "fall": 8}]))
		and bool(syn.call([{"k": "battery", "arc": "F", "r": 5, "opt": 4, "fall": 4}])), "S1 range gains, reach, and mount predicate")
	var legal_by: Dictionary = {"vs_harrow_t": _steady_ref_pool(c.newShip("vs_harrow_t", false)), "b_razor_s": _steady_ref_pool(c.newShip("b_razor_s", false))}
	var vet_ok := true; var saw_r := false; var saw_c := false
	for sd in range(32):
		for tpl in ["vs_harrow_t", "b_razor_s"]:
			var legal: Array = legal_by[tpl]
			r.rng.rnd_seed(sd); var rp: Array = r.newShip(tpl, true)["cap"]["perks"]
			c.seed_rng(sd); var cp: Array = c.newShip(tpl, true)["cap"]["perks"]
			var psh: Dictionary = c.newShip(tpl, false); psh["cap"]["pending"] = 1.0
			var dealt: bool = c._offer_perks(psh); var poff: Array = psh["cap"]["offer"]
			vet_ok = vet_ok and dealt and rp.size() == 1 and cp.size() == 1 and poff.size() == 2 and poff[0] != poff[1] and legal.has(rp[0]) and legal.has(cp[0]) and legal.has(poff[0]) and legal.has(poff[1])
		r.rng.rnd_seed(sd)
		if (r.newShip("harrow", true)["cap"]["perks"] as Array).has("steady"): saw_r = true
		c.seed_rng(sd); var hsh: Dictionary = c.newShip("harrow", false); hsh["cap"]["pending"] = 1.0
		if c._offer_perks(hsh) and (hsh["cap"]["offer"] as Array).has("steady"): saw_c = true
	r.rng.rnd_seed(17); var rt1: Dictionary = r.newShip("vs_harrow_t", true); var rs1: int = r.rng.rng_u32()
	r.rng.rnd_seed(17); var rt2: Dictionary = r.newShip("vs_harrow_t", true); var rs2: int = r.rng.rng_u32()
	c.UID = 100; c.seed_rng(17); var ct1: Dictionary = c.newShip("b_razor_s", true); var cd1: bool = c._offer_perks(ct1); var cs1: int = c.rng.rng_u32()
	c.UID = 100; c.seed_rng(17); var ct2: Dictionary = c.newShip("b_razor_s", true); var cd2: bool = c._offer_perks(ct2); var cs2: int = c.rng.rng_u32()
	var uh: Dictionary = c.newShip("harrow", false); uh["cap"]["pending"] = 1.0
	c.seed_rng(29); var ud: bool = c._offer_perks(uh); var unext: float = c.rnd()
	c.seed_rng(29); var uref: Array = c.shuffle(_steady_ref_pool(uh)).slice(0, 2); var unext_ref: float = c.rnd()
	check(vet_ok and saw_r and saw_c and rt1["cap"]["perks"] == rt2["cap"]["perks"] and rs1 == rs2
		and cd1 and cd2 and ct1["cap"]["perks"] == ct2["cap"]["perks"] and ct1["cap"]["offer"] == ct2["cap"]["offer"] and cs1 == cs2
		and ud and uh["cap"]["offer"] == uref and unext == unext_ref, "S2 veteran/promotion gates, twins, and unaffected RNG")
	var s: Dictionary = c.newShip("vs_harrow_t", false); var scap: Dictionary = s["cap"]
	c.RUN["fleet"] = [s]; c.RUN["flagUid"] = s["uid"]; c.promote_after = Callable(); scap["perks"] = ["flanker", "hunter"]
	var owned_ok: bool = c._captain_perk_pool(s) == ["lanceadept", "laststand", "rapid"]
	scap["perks"] = ["steady"]; owned_ok = owned_ok and c._captain_perk_pool(s) == ["flanker", "hunter", "lanceadept", "laststand", "rapid"]
	scap["perks"] = []; scap["rank"] = 2.0; scap["pending"] = 1.0; scap["offer"] = ["rapid", "flanker"]; var rng0: int = c.rng.rng_u32()
	var cache_ok: bool = not c._offer_perks(s) and scap["offer"] == ["rapid", "flanker"] and c.rng.rng_u32() == rng0
	scap["offer"] = ["steady", "rapid"]
	var stale_ok: bool = c._offer_perks(s) and (scap["offer"] as Array).size() == 2 and not (scap["offer"] as Array).has("steady")
	scap["perks"] = ["flanker", "hunter", "lanceadept", "laststand"]; scap["offer"] = null; scap["pending"] = 1.0
	var one_ok: bool = c._offer_perks(s) and scap["offer"] == ["rapid"]
	c.ACT_takePerk(str(s["uid"]) + ":rapid")
	one_ok = one_ok and (scap["perks"] as Array).has("rapid") and float(scap["pending"]) == 0.0 and scap["offer"] == null
	scap["rank"] = 4.0; scap["pending"] = 1.0; scap["offer"] = ["steady"]; var rng_e: int = c.rng.rng_u32(); var moved := [false]
	c.promoteModal(str(s["uid"]), func() -> void: moved[0] = true)
	var empty_ok: bool = moved[0] and c.modal_d == null and c.rng.rng_u32() == rng_e and float(scap["pending"]) == 0.0 and int(scap["rank"]) == 4 and (scap["offer"] as Array).is_empty()
	check(owned_ok and cache_ok and stale_ok and one_ok and empty_ok, "S3 owned, cached, stale, 1-choice, and empty-pool exit")
	var tm_cap: Dictionary = CaptainData.make("captain:c18", "sunward", "Thessaly Morrow", c.RANK_XP[2], 2, ["steady"])
	CaptainData.update_trait(tm_cap, c.PERKS); CaptainData.assign_portrait(tm_cap, {})
	var buy_case := func(res: Array) -> Array:
		c.UID = 200; c.seed_rng(77); c.newRun("vex", "sunward", {}); c.RUN["credits"] = 500.0; c.RUN["cpCap"] = 20.0; c.RUN["reserve"] = res
		c.shipyardScreen({"id": "yard_5161", "type": "shipyard", "col": 1, "stock": {"hulls": ["vs_harrow_t"], "cap": [], "mods": [], "sold": []}})
		c.seed_rng(42); c.ACT_buyHull("vs_harrow_t")
		return [c.RUN["fleet"][-1], c.rng.rng_u32(), float(c.RUN["credits"])]
	var ctrl: Array = buy_case.call([]); var rec: Array = buy_case.call([{"cap": tm_cap.duplicate(true), "from": "Harrow"}])
	var bought: Dictionary = rec[0]; var bcap: Dictionary = bought["cap"]; bcap["pending"] = 1.0; bcap["offer"] = null
	var p_dealt: bool = c._offer_perks(bought); var p_off: Array = bcap["offer"]
	c.RUN["reserve"] = [{"cap": tm_cap.duplicate(true), "from": "Harrow"}]
	var via_new: Dictionary = c.newShip("vs_harrow_t", false)
	check(bcap["full_name"] == "Thessaly Morrow" and bcap["captain_id"] == "captain:c18" and bcap["callsign"] == tm_cap["callsign"]
		and bcap["portrait_id"] == tm_cap["portrait_id"] and int(bcap["rank"]) == 2 and bcap["perks"] == ["steady"]
		and bought["name"] == (ctrl[0] as Dictionary)["name"] and rec[1] == ctrl[1] and is_equal_approx(float(rec[2]), float(ctrl[2]))
		and p_dealt and p_off.size() == 2 and not p_off.has("steady") and via_new["cap"]["perks"] == ["steady"],
		"S4 reserve transfer onto vs_harrow_t keeps owned Steady hand, identity, cost and seeded draw")
	var prop_ok := true; var all_ids: Array = CaptainData.offer_ids(c.PERKS); c.promote_after = func() -> void: pass
	for s_idx in range(60):
		c.seed_rng(5161 + s_idx)
		var tpl: String = "vs_harrow_t" if s_idx % 7 == 0 else ("b_razor_s" if s_idx % 7 == 1 else str(tpls[(s_idx * 13) % tpls.size()]))
		c.RUN["boons"] = [{"id": "L_iron", "r": 3}] if s_idx % 5 == 0 else []; c.RUN["relics"] = ["coolant"] if s_idx % 4 == 2 else []
		c.RUN["aspect"] = "lancer" if s_idx % 4 == 0 else null; c.RUN["reserve"] = []
		var sh: Dictionary = c.newShip(tpl, false); sh["mk"] = 1 + (s_idx % 3); c.RUN["fleet"] = [sh]; c.RUN["flagUid"] = sh["uid"]
		var owned: Array = (["steady"] if s_idx % 3 == 0 else []) + (["stubborn"] if s_idx % 8 == 0 else [])
		for id in c.shuffle(all_ids.duplicate()).slice(0, s_idx % 7):
			if not owned.has(id): owned.append(id)
		var cap: Dictionary = sh["cap"]; cap["perks"] = owned.duplicate(); cap["pending"] = 1.0; cap["offer"] = null
		var pool: Array = c._captain_perk_pool(sh); var ref: Array = _steady_ref_pool(sh); var snap_rng: int = c.rng.rng_s
		var dealt: bool = c._offer_perks(sh); var off1: Array = (cap["offer"] as Array).duplicate(); var rng1: int = c.rng.rng_u32()
		cap["offer"] = null; cap["pending"] = 1.0; c.rng.rng_s = snap_rng; var dealt2: bool = c._offer_perks(sh)
		prop_ok = prop_ok and pool == ref and dealt == dealt2 and cap["offer"] == off1 and c.rng.rng_u32() == rng1 and cap["perks"] == owned
		if pool.is_empty(): prop_ok = prop_ok and not dealt and off1.is_empty() and float(cap["pending"]) == 0.0
		else:
			prop_ok = prop_ok and dealt and off1.size() == mini(2, pool.size()) and (off1.size() < 2 or off1[0] != off1[1]) and off1.all(func(p: String) -> bool: return pool.has(p) and not owned.has(p))
			c.ACT_takePerk(str(sh["uid"]) + ":" + str(off1[0]))
			prop_ok = prop_ok and (cap["perks"] as Array).has(off1[0]) and not c._captain_perk_pool(sh).has(off1[0]) and float(cap["pending"]) == 0.0
	c.RUN["boons"] = []; c.RUN["relics"] = []; c.RUN["aspect"] = null; c.yard_node = null; c.promote_after = Callable(); c.fixed_clock = prev_clock
	check(prop_ok, "S5 Tier 2 seeded property sequences preserve pool parity, owned perks, offers and determinism")


func _warlord() -> void:
	setup("grax", "hullbreakers", ["c_marauder"], [], 1)
	var p: Dictionary = r.caps("player")[0]
	var e: Array = r.caps("enemy")
	at(p, 8, 8)
	at(e[0], 9, 9)
	at(e[1], 11, 8, 3)
	var used := api.command()
	var first := api_move_to(p, 9, 8)
	var second := api_move_to(p, 10, 8)
	r.B.round += 1
	r.startSideTurn("player")
	check(used and first and second and not p.has("treeWarlord"),
		"W2 two moves, then a clean next round")


func _wall() -> void:
	setup("maren", "meridian", ["h_picket"], ["A:1:0"])
	var p: Dictionary = r.caps("player")[0]
	var e: Dictionary = r.caps("enemy")[0]
	r.useCommand("player")
	var w := r.mkWeapon("laser", "F", {})
	r.applyHit(e, w, p, 1.0, 0)
	var intact: bool = not r.jt(r.B.tr.bellUsed)
	p.shp = 0.0; r.syncShields(p)
	var hit := r.applyHit(e, w, p, 50.0, 0)
	check(intact and r.jt(r.B.tr.bellUsed) and hit.hull == 0, "W3 a shield-only hit does not spend the Chime")

	setup("khepra", "eclipse", ["d_jackal", "d_jackal"], ["A:0:0"])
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
	setup("vorn", "meridian", ["h_picket"], ["A:2:1"])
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
	setup("vex", "sunward", ["warden"])
	var p: Dictionary = r.caps("player")[0]
	var ok := true
	for ab in ["evasive", "overburn", "phase"]:
		p.merge({"ab": ab, "abCd": 0, "postFire": true, "mp": 10, "postMp": 0}, true)
		ok = ok and not r.canAbility(p)
		p.postMp = 1
		ok = ok and r.useAbility(p) and r.postFireMp(p) > 1
	check(ok, "W8 movement abilities do not spend a cooldown for movement the ship cannot use")


func _orders() -> void:
	setup("vex", "sunward", ["warden"])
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
	setup("vex", "sunward", ["penitent", "warden"], ["C:0:0"])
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
			["vorn", "meridian", "h_picket", [], 1, "vorn:cap:1"],
			["vesh", "hullbreakers", "c_hulk", ["A:1:1"], null, "vesh:A:1:1"]]:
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
	setup("vex", "sunward", ["warden"])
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
	setup("ashgrove", "sunward", ["reliquary"], [], null, ["reliquary"], "sunward")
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
	setup("vex", "sunward", ["warden"], [], null, ["warden"], "sunward")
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
	setup("mirelle", "glasswrights", ["i_carrier", "i_wisp"], ["A:0:0"])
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
	setup("nekhet", "eclipse", ["d_jackal"], [], null, ["h_picket", "h_picket"])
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
		setup("vex", "sunward", ["warden"])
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
	# Classic mode: an allied ship becoming the sole survivor must reset activated on the next round.
	api.new_battle_scenario({"seed": 7, "fac": "meridian", "enemies": ["h_picket", "h_picket"], "fac_player": "sunward",
		"fleet": ["warden"], "admiral": "vex", "lineage": {"id": "vex", "picks": [], "capstone": null},
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1, "undo": true, "alt": false})
	r.B.terrain.clear()
	var survivor: Dictionary = r.caps("player")[0]
	survivor.activated = true
	survivor.mp = 0
	survivor.turnsLeft = 0
	api.end_turn()
	for i in 12:
		if api.phase != "enemy": break
		api.step()
	check(api.phase == "player" and not survivor.activated and api._pendingP().size() == 1 and api._pendingP()[0].id == survivor.id,
		"Classic mode resets a sole survivor's activation at the next round")


func _escapes() -> void:
	for escorts in [0, 1]:
		for objective in ["hunt", "intercept"]:
			setup("vex", "sunward", ["warden"])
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
	setup("vex", "sunward", ["warden"], [], null, ["warden"], "sunward")
	var warden: Dictionary = r.caps("enemy")[0]
	warden.weapons[0].off = 2
	var threat := api.threat_both(warden.id)
	check(warden.weapons[1].k == "flak" and r.weaponReady(warden.weapons[1]) and threat.dmg.is_empty()
		and threat.n.is_empty() and threat.attackers.is_empty(), "A Warden with only flak threatens no capital")
	setup("vex", "sunward", ["warden"], [], null, ["reliquary"], "sunward")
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
	setup("maren", "meridian", ["h_picket", "h_picket", "h_picket"], ["B:0:0"])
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
	setup("sable", "hullbreakers", ["c_reaver"])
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
	setup("grax", "hullbreakers", ["c_reaver"], ["A:1:0"])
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
		setup("vex", "sunward", ["penitent"])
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


func _order_activation() -> void:
	setup("vex", "sunward", ["warden", "warden"])
	var fleet := r.caps("player")
	var target: Dictionary = r.caps("enemy")[0]
	at(fleet[0], 7, 8)
	at(fleet[1], 9, 8)
	at(target, 10, 8, 3)
	api.take_events()
	check(not api.ram("missing") and r.B.get("activeUnit") == null
		and api.take_events().is_empty(), "Rejected ram claims no activation")
	check(api.order(fleet[1].id, "brace"), "A different ship can immediately brace")


func _reassembly_credit() -> void:
	setup("vex", "sunward", ["warden", "harrow"], [], null, ["d_jackal"], "eclipse")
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
	c.newRun("vex", "sunward", {})
	c.RUN.fleet = r.RUN.fleet
	c.B = r.B
	c.finishBattle("win")
	for i in 2:
		var row: Dictionary = r.B.ship_rollups[fleet[i].id]
		check(row.kills == i and fleet[i].ship.car.kills == i and row.captain_xp == 8 + i * 12,
			"Report, career and captain XP agree for attacker %d" % i)

	# Fire can retain an origin in the report, but queueDeath passes no attacker.
	setup("vex", "sunward", ["warden"], [], null, ["d_jackal"], "eclipse")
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
	setup("vex", "sunward", ["warden"], [], null, ["d_jackal"], "eclipse")
	attacker = r.caps("player")[0]
	wreck = r.caps("enemy")[0]
	r.B.legion.enemy.max = 1
	r.killUnit(wreck, attacker)
	r.B.round += 1
	r.legionTurn("enemy")
	check(not wreck.dead and attacker.kills == 0, "A kill without a fatal hit also reverses on reassembly")

	# Wing kills roll up to the carrier in the report and to the wing on the board.
	setup("ashgrove", "sunward", ["reliquary"], [], null, ["d_jackal"], "eclipse")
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
	setup("vex", "sunward", ["warden"], [], null, ["d_jackal"], "eclipse")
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
