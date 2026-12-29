# Refs #5083: Wave 3 R1 zero-parity-drift combat rules integrity tests (BUG-02/06/07/09/10).
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
var api
var R
var B: Dictionary
var P: Array
var E: Array
var checks := 0
var bad := 0

func _init() -> void:
	GUARD.arm(self, "rules_wave3_r1_integrity_test")
	api = API.new(); var err: String = api.load_rules()
	if err != "": printerr(err); quit(2); return
	R = api.R
	test_bug02_brood_tithe_hulk_ordering(); test_bug06_breakthrough_pivot_and_readonly_timeline()
	test_bug07_deploy_swap_two_hex_bow_overlap(); test_bug09_ram_splash_end_hold(); test_bug10_ion_storm_dead_unit_guard()
	print("Wave3 R1 integrity: %d checks, %d failures" % [checks, bad])
	quit(1 if bad > 0 else 0)
func want(ok: bool, msg: String) -> void:
	checks += 1
	if not ok: bad += 1; printerr("FAIL: ", msg)
func put(u: Dictionary, q: int, r: int, f: int, ex: Dictionary = {}) -> void:
	u["q"] = q; u["r"] = r; u["facing"] = f
	if not ex.is_empty(): u.merge(ex, true)
func fresh(adm: String, fleet: Array, enemies: Array, more: Dictionary = {}) -> void:
	var sc: Dictionary = {"seed": 7, "sector": 1, "admiral": adm, "fac_player": R.ADMIRALS[adm]["fac"], "fleet": fleet, "fac": "sunward", "enemies": enemies, "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "alt": true, "undo": true}
	sc.merge(more, true); api.new_battle_scenario(sc)
	B = R.B; B["terrain"] = {}; B["log"] = []; R._tc = {}; R._ter_was = null
	for u in B["units"]:
		if R.jt(u.get("isSq")): u["dead"] = true
	P = R.caps("player"); E = R.caps("enemy"); R.events_on = true; R.events.clear()
	want(api.halted.is_empty(), adm + " setup halted: " + api.halted)

func test_bug02_brood_tithe_hulk_ordering() -> void:
	for block_ring in [false, true]:
		fresh("matriarch", ["b_brood"], ["penitent", "penitent"], {"boons": [{"id": "h_brood", "r": 0}]})
		var carrier: Dictionary = P[0]; var foe: Dictionary = E[0]
		put(carrier, 8, 8, 0); put(foe, 9, 8, 3); put(E[1], 18, 8, 3)
		if block_ring:
			for idx in range(1, 6):
				var d: Array = R.DIRS[idx]; B["terrain"][R.hkey(8 + int(d[0]), 8 + int(d[1]))] = "rock"
			R._tc = {}; R._ter_was = null
		var before_n: int = B["units"].size()
		foe["hp"] = 0; R.killUnit(foe, carrier)
		want(R.terr(9, 8) == "hulk" and R.jt(foe.get("hulk")) and B["units"].size() > before_n, "BUG-02 hulk laid and wing spawned")
		if B["units"].size() > before_n:
			var sq: Dictionary = B["units"].back()
			want(R.jt(sq.get("isSq")) and not R.jt(sq.get("dead")) and (int(sq["q"]) != 9 or int(sq["r"]) != 8) and not R.blocks(R.terr(sq["q"], sq["r"])), "BUG-02 wing clear of hulk")
			if block_ring: want(int(R.hdist(carrier, sq)) == 2, "BUG-02 ring-1 blocked overflows wing to ring 2")

func test_bug06_breakthrough_pivot_and_readonly_timeline() -> void:
	for with_tree in [false, true]:
		fresh("sekhmar", ["d_boss", "d_scythe"], ["penitent", "penitent"], {"obj": "break", "lineage": {"id": "sekhmar", "picks": (["B:0:0"] if with_tree else []), "capstone": null}})
		want(R._turnsPlayTree() == with_tree and B["obj"]["type"] == "break" and int(B["obj"]["need"]) == 1, "BUG-06 fixture")
		B["legion"]["player"] = {"max": 1, "used": 0}; R.RUN["timeline"] = []
		var cap: Dictionary = P[0]; var riser: Dictionary = P[1]
		put(E[0], 3, 8, 3); put(E[1], 3, 11, 3); put(riser, 10, 8, 0)
		var fatal: Dictionary = R.CombatRecords.hit(B, R._combat_source(E[0], {}), riser, 0.0, float(riser["hp"]))
		riser["hp"] = 0; R.killUnit(riser, E[0], false, fatal); B["obj"]["exitC"] = 17
		want(R.jt(riser.get("dead")) and riser.get("riseAt") != null and R.RUN["timeline"].size() == 1, "BUG-06 riser timeline")
		put(cap, 12, 8, 5, {"postFire": true, "mp": 0, "postMp": 0, "turnsLeft": 0, "treeFreeTurn": 1, "abCd": 9})
		for w in cap["weapons"]: w["fired"] = true
		var ro_ok := func() -> bool: return R.RUN["timeline"].size() == 1 and R.end_cause == "" and not R.jt(B.get("over")) and R.jt(riser.get("dead"))
		want(bool(api.ui_info(cap["id"]).get("can_act", false)) and ro_ok.call(), "BUG-06 ui_info can_act and read-only (tree=%s)" % [with_tree])
		want(int(R.turnPlan(cap, 2)) == int(R.TurnPlan.STOPPED) and ro_ok.call(), "BUG-06 turnPlan read-only (tree=%s)" % [with_tree])
		want(api.rotate(cap["id"], 1) and R.jt(cap.get("exited")) and str(B.get("over")) == "win" and R.end_cause == "breakthrough" and not R.jt(riser.get("dead")) and R.RUN["timeline"].is_empty(), "BUG-06 real rotate wins")

func test_bug07_deploy_swap_two_hex_bow_overlap() -> void:
	fresh("vex", ["ascendant", "warden", "ascendant"], ["h_picket"], {"fac": "meridian"})
	var ship_a: Dictionary = P[0]; var ship_b: Dictionary = P[1]; var ship_c: Dictionary = P[2]
	put(ship_a, 3, 8, 0); put(ship_b, 6, 8, 0); put(ship_c, 8, 8, 3); put(E[0], 18, 8, 3)
	R._deploy_swap(ship_a, ship_b, "castCorrected")
	var fc: Array = R.footOf(ship_c)
	var overlap: bool = R.footOf(ship_a).any(func(ha): return fc.any(func(hc): return int(ha["q"]) == int(hc["q"]) and int(ha["r"]) == int(hc["r"])))
	want(not overlap and R.footFits(ship_a, ship_a["q"], ship_a["r"], ship_a["facing"]) and R.footFits(ship_c, ship_c["q"], ship_c["r"], ship_c["facing"]) and int(ship_c["q"]) == 8 and int(ship_c["r"]) == 8 and int(ship_c["facing"]) == 3, "BUG-07 swap settles without bow overlap")

func test_bug09_ram_splash_end_hold() -> void:
	fresh("sekhmar", ["penitent", "d_scythe"], ["warden", "penitent"], {"obj": "flagship", "boons": [{"id": "r_shock", "r": 2}]})
	var rammer: Dictionary = P[0]; var riser: Dictionary = P[1]
	var foe_flag: Dictionary = E[0] if R.jt(E[0].get("flagship")) else E[1]; var foe_esc: Dictionary = E[1] if is_same(foe_flag, E[0]) else E[0]
	want(foe_esc["tpl"] == "warden" and R.jt(foe_flag.get("flagship")) and float(R.g(rammer.get("fx"), "ramSplash")) > 0.0, "BUG-09 fixture")
	B["legion"]["player"] = {"max": 1, "used": 0}; put(riser, 10, 8, 0, {"hp": 0}); R.killUnit(riser, foe_flag)
	put(rammer, 7, 8, 0, {"hp": rammer["maxHp"], "mp": 4, "turnsLeft": 2, "rammed": false, "braced": false, "postFire": false})
	put(foe_esc, 10, 8, 3, {"hp": 5, "shp": 0}); R.syncShields(foe_esc); put(foe_flag, 11, 8, 3, {"hp": 3, "shp": 0}); R.syncShields(foe_flag); api.take_events()
	var ok: bool = api.ram(rammer["id"]); var evs: Array = api.take_events(); var dx := -1; var dt := -1; var dr := -1; var de := -1
	for i in evs.size():
		var ev: Dictionary = evs[i]; var kind := str(ev.get("t", ""))
		if kind == "death" and str(ev.get("unit", "")) == str(foe_flag["id"]): dx = i
		elif kind == "death" and str(ev.get("unit", "")) == str(foe_esc["id"]): dt = i
		elif kind == "risen" and str(ev.get("unit", "")) == str(riser["id"]): dr = i
		elif kind == "end" and de < 0: de = i
	want(ok and R.jt(foe_esc.get("dead")) and R.jt(foe_flag.get("dead")) and str(B.get("over")) == "win" and not R.jt(riser.get("dead")) and int(riser["q"]) == 10 and int(riser["r"]) == 8 and dx >= 0 and dt >= 0 and dr >= 0 and de >= 0 and dx < dr and dt < dr and dr < de, "BUG-09 ramSplash holds end-check")

func test_bug10_ion_storm_dead_unit_guard() -> void:
	fresh("vex", ["warden", "penitent"], ["h_picket"], {"fac": "meridian"})
	var u: Dictionary = P[0]; put(u, 8, 8, 0, {"hp": 2, "regen": 0, "hullRegen": 0, "shMax": 20, "shp": 20.0})
	u["st"]["acid"] = 1; R.syncShields(u); B["terrain"]["8,8"] = "storm"; R._tc = {}; R._ter_was = null; B["combat_events"] = []; R.events.clear()
	R.startSideTurn("player"); R.flush_deferred()
	want(R.jt(u.get("dead")) and is_equal_approx(float(u["shp"]), 20.0), "BUG-10 acid kills without storm drain")
	want(R.events.filter(func(ev): return ev.get("t") == "tick" and ev.get("kind") == "storm" and ev.get("unit") == u["id"]).is_empty(), "BUG-10 zero storm ticks")
	var cevs: Array = B.get("combat_events", [])
	want(cevs.any(func(c): return str(c.get("target_ship_id", "")) == str(u["id"]) and bool(c.get("is_killing_blow", false))) and not cevs.any(func(c): return str(c.get("target_ship_id", "")) == str(u["id"]) and str(c.get("hazard_name", "")) == "Ion storm"), "BUG-10 acid killing blow with zero Ion storm hit")
