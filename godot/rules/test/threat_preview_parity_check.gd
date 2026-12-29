# Refs #5023: verify threat_preview.gd and battle_api.gd preview, brace and chaserArc parity.
# Run: godot --headless --path godot --script res://rules/test/threat_preview_parity_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Rules := preload("res://rules/rules.gd")
const Preview := preload("res://rules/threat_preview.gd")
const Snap := preload("res://rules/battle_snapshot.gd")

var tables := API.TableCache.new()
var failures := 0


class AttackPlanProbe extends Rules:
	var reach_calls := 0

	func computeReach(u, states_only: bool = false, defer_routes: bool = false, extra_mp = 0) -> Dictionary:
		reach_calls += 1
		var base := super.computeReach(u, states_only, defer_routes, extra_mp)
		if ramBraced(u):
			var st := {"q": u["q"] + 1, "r": u["r"], "f": u["facing"], "t": 0, "cost": 1, "move_hexes": 1,
				"path": [{"q": u["q"] + 1, "r": u["r"], "f": u["facing"]}]}
			base["states"] = [st]
		return base


func _init() -> void:
	GUARD.arm(self, "threat_preview_parity_check")


func _initialize() -> void:
	_check_ram_setup()
	_check_juggernaut_brace()
	_check_activated_pose_weight()
	_check_two_hex_bow_storm()
	_check_chaser_ui_info()
	_check_preview_fire_at()
	_check_generated_sequences()
	print("THREAT_PREVIEW_PARITY ", "PASS" if failures == 0 else "FAIL %d" % failures)
	quit(0 if failures == 0 else 1)


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		push_error("THREAT_PREVIEW_PARITY " + msg)


func _deal(spec: Dictionary, use_probe := false) -> API:
	var api := API.new()
	if use_probe:
		var probe := AttackPlanProbe.new()
		_check(probe.load_tables(API.TABLES_PATH, tables) == "", "probe rules load")
		api.R = probe
	else:
		_check(api.load_rules(API.TABLES_PATH, tables) == "", "rules load")
	var base := {"seed": 5023, "sector": 1, "admiral": "vex", "obj": "rout", "shape": "open",
		"map": "open", "dep": "line", "kind": "battle", "ai": "standard", "alt": true}
	api.new_battle_scenario(base.merged(spec, true))
	var r = api.R
	r.B["terrain"] = {}
	r.B["cp0"] = null
	r.CUT = null
	r.SOLID = null
	r._ob.clear()
	r._tc = {}
	return api


func _ready_gun(r, id: String, arc: String, reach: int, dmg := 7, opt := -1) -> Dictionary:
	var w: Dictionary = r.mkWeapon(id, arc, {})
	w.merge({"r": reach, "opt": reach if opt < 0 else opt, "dmg": dmg, "shots": 1, "acc": 95,
		"fired": false, "cdLeft": 0, "off": 0}, true)
	return w


func _ids(group: Array) -> Array:
	return group.map(func(u): return u["id"])


func _view(api: API) -> Dictionary:
	var r = api.R
	return {"B": r.B, "run": r.RUN, "meta": r.META, "tables": r.TB, "board_size": Vector2i(r.BW, r.BH),
		"cut": r.CUT, "solid": r.SOLID, "level": r.AI_LEVEL, "phase": api.phase,
		"queue": _ids(api._queue), "classic_order": _ids(api._c_order),
		"classic_index": api._c_i, "classic_done": _ids(api._c_done)}


func _ui_target(info: Dictionary, wi: int, tid: String) -> Dictionary:
	for row in info["weapons"][wi]["targets"]:
		if row["id"] == tid:
			return row
	return {}


func _check_ram_setup() -> void:
	var api := _deal({"fleet": ["penitent", "penitent"], "fac": "hullbreakers", "enemies": ["c_reaver"]})
	var r = api.R
	var p_ram: Dictionary = r.caps("player")[0]
	var p_port: Dictionary = r.caps("player")[1]
	var u: Dictionary = r.caps("enemy")[0]
	p_ram.merge({"q": 11, "r": 8, "facing": 3, "hp": 100.0, "maxHp": 200.0, "shp": 0.0, "shMax": 0.0,
		"sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0, "ev": 0, "weapons": [], "pflag": false}, true)
	p_port.merge({"q": 8, "r": 5, "facing": 1, "hp": 500.0, "maxHp": 500.0, "shp": 0.0, "shMax": 0.0,
		"sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0, "ev": 0, "weapons": [], "pflag": false}, true)
	u.merge({"q": 8, "r": 8, "facing": 1, "mp": 3, "speed": 3, "turns": 1, "turnsLeft": 1, "size": 1.0,
		"hp": 200.0, "maxHp": 200.0, "shp": 0.0, "shMax": 0.0, "sh": [0.0, 0.0, 0.0, 0.0], "ab": null,
		"activated": false, "braced": false, "rammed": false, "order": null, "postFire": false,
		"st": {"fire": 0, "shieldOff": 0, "engine": 0}, "weapons": [_ready_gun(r, "laser", "P", 4, 4)]}, true)
	var before: PackedByteArray = Snap.pack({"B": r.B, "RUN": r.RUN})["bytes"]
	var rng0: int = r.rng.rng_s
	var order := _ids(r.B["units"])
	var view := _view(api)
	var scored := Preview.score(view, "", order)
	var reader := Preview.ScoringRead.new(view, "", order)
	var pose: Dictionary = reader._firing_pose(u, reader.readyList(u), null)
	_check(int(pose["q"]) == 8 and int(pose["r"]) == 8 and int(pose["facing"]) == 0,
		"Hullbreaker ram setup picks facing 0 pose, got %s" % [pose])
	var rows: Array = scored.get(u["id"], [])
	_check(not rows.is_empty() and rows[0]["id"] == p_port["id"],
		"Hullbreaker ram setup flips port gun target to p_port, got %s" % [rows])
	_check(Snap.pack({"B": r.B, "RUN": r.RUN})["bytes"] == before and r.rng.rng_s == rng0,
		"ram setup preview leaves battle state and RNG unchanged")
	u["hp"] = 1.0
	p_ram["hp"] = 50.0
	var trade := Preview.score(_view(api), "", order).get(u["id"], [])
	_check(not trade.is_empty() and trade[0]["id"] == p_port["id"],
		"fatal-recoil ram trade scores cleanly with HULLS bound, got %s" % [trade])


func _check_juggernaut_brace() -> void:
	var jugg := [{"id": "d_jugg", "r": 0}]
	var api := _deal({"admiral": "grax", "fac_player": "hullbreakers", "fleet": ["c_marauder"],
		"fac": "hullbreakers", "enemies": ["c_reaver"], "boons": jugg})
	var r = api.R
	var p: Dictionary = r.caps("player")[0]
	var e: Dictionary = r.caps("enemy")[0]
	p.merge({"q": 6, "r": 8, "facing": 0, "hp": 200.0, "maxHp": 200.0, "shp": 0.0, "shMax": 0.0,
		"sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0, "ev": 0, "activated": false,
		"weapons": [_ready_gun(r, "laser", "T", 6)]}, true)
	e.merge({"q": 9, "r": 8, "facing": 3, "hp": 200.0, "maxHp": 200.0, "shp": 0.0, "shMax": 0.0,
		"sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0, "ev": 0, "ab": null, "activated": false, "mp": 0,
		"braced": true, "rammed": true, "order": null, "weapons": [_ready_gun(r, "laser", "T", 6)]}, true)
	e["fx"]["juggBrace"] = 1
	var order := _ids(r.B["units"])
	_check(r.ramBraced(e) and not r.braceBlocksFire(e), "enemy d_jugg ram-brace state")
	var live_rows: Array = Preview.score(_view(api), "", order).get(e["id"], [])
	_check(not live_rows.is_empty() and live_rows[0]["id"] == p["id"],
		"d_jugg ram-braced enemy stays in threat preview, got %s" % [live_rows])
	e["order"] = "brace"
	_check(Preview.score(_view(api), "", order).get(e["id"], []).is_empty(),
		"Brace-ordered enemy stays hidden from threat preview")
	e["order"] = null
	e["fx"].erase("juggBrace")
	_check(Preview.score(_view(api), "", order).get(e["id"], []).is_empty(),
		"non-juggernaut braced enemy stays hidden from threat preview")
	e["braced"] = false
	e["rammed"] = false
	p.merge({"braced": true, "rammed": true, "order": null}, true)
	_check(r.ramBraced(p) and not r.braceBlocksFire(p), "player d_jugg ram-brace state")
	var inc_jugg: float = Preview.ScoringRead.new(_view(api), "", order)._incoming(e, false)
	_check(inc_jugg > 0.0, "d_jugg ram-braced player counts in _incoming")
	p["order"] = "brace"
	_check(Preview.ScoringRead.new(_view(api), "", order)._incoming(e, false) == 0.0,
		"Brace-ordered player is excluded from _incoming")
	p.merge({"braced": false, "rammed": false, "order": null, "activated": true}, true)
	p["weapons"][0]["fired"] = true
	var rd_act := Preview.ScoringRead.new(_view(api), "", order)
	_check(rd_act._incoming(e, false, false) == 0.0 and is_equal_approx(rd_act._incoming(e, false, true), inc_jugg * Rules.AI_NEXT_ROUND_W),
		"activated player uses AI_NEXT_ROUND_W for positioning only")
	p.merge({"activated": false, "braced": true, "rammed": true, "order": null}, true)
	p["weapons"][0]["fired"] = false
	_check(api.attack_plan(p["id"], e["id"]) == null, "real Rules ram-braced ship still holds its hex")
	var probe_api := _deal({"admiral": "grax", "fac_player": "hullbreakers", "fleet": ["c_marauder"],
		"fac": "meridian", "enemies": ["h_picket"], "boons": jugg}, true)
	var pr = probe_api.R
	var ps: Dictionary = pr.caps("player")[0]
	var pt: Dictionary = pr.caps("enemy")[0]
	ps.merge({"q": 6, "r": 8, "facing": 0, "braced": true, "rammed": true, "order": null,
		"weapons": [_ready_gun(pr, "laser", "F", 5)]}, true)
	pt.merge({"q": 9, "r": 8, "facing": 3}, true)
	pr.reach_calls = 0
	var plan = probe_api.attack_plan(ps["id"], pt["id"])
	_check(plan != null and int(plan["guns"]) == 1 and pr.reach_calls == 1,
		"attack_plan accepts d_jugg ram-braced ship with live guns")
	ps["order"] = "brace"
	pr.reach_calls = 0
	_check(probe_api.attack_plan(ps["id"], pt["id"]) == null and pr.reach_calls == 0,
		"attack_plan rejects Brace-ordered ship before reach search")
	ps.merge({"braced": false, "order": null, "risen": pr.B["round"]}, true)
	pr.reach_calls = 0
	_check(probe_api.attack_plan(ps["id"], pt["id"]) == null and pr.reach_calls == 0,
		"attack_plan rejects disarmed ship before reach search")


func _check_two_hex_bow_storm() -> void:
	var api := _deal({"fleet": ["warden"], "fac": "sunward", "enemies": ["ascendant"]})
	var r = api.R
	var p: Dictionary = r.caps("player")[0]
	var e: Dictionary = r.caps("enemy")[0]
	p.merge({"q": 5, "r": 8, "facing": 0, "weapons": [], "shp": 0.0, "shMax": 0.0, "sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0}, true)
	var gun: Dictionary = _ready_gun(r, "laser", "T", 6, 6, 3)
	gun["acc"] = 200
	e.merge({"q": 8, "r": 8, "facing": 0, "shMax": 32.0, "shp": 20.0, "hp": 370.0, "maxHp": 370.0,
		"mp": 1, "turns": 1, "turnsLeft": 1, "ab": null, "weapons": [gun]}, true)
	_check(r.hx2(e) and int(r.bowOf(e)["q"]) == 9 and int(r.bowOf(e)["r"]) == 8, "2-hex bow sits at (9,8)")
	r.B["terrain"]["9,8"] = "storm"
	var order := _ids(r.B["units"])
	var storm_in: float = Preview.ScoringRead.new(_view(api), "", order)._incoming(e, false)
	_check(is_equal_approx(storm_in, 2.0) and is_equal_approx(storm_in, r.aiStormCost(e)),
		"2-hex bow storm drains 2.0 in threat_preview, got %s" % [storm_in])
	r.B["terrain"]["10,8"] = "storm"
	var rd := Preview.ScoringRead.new(_view(api), "", order)
	var pose: Dictionary = rd._firing_pose(e, rd.readyList(e), null)
	_check(not r._foot_has_terrain(pose, "storm"), "2-hex ship clears bow storm in _firing_pose")
	r.B["terrain"].clear()
	_check(is_equal_approx(Preview.ScoringRead.new(_view(api), "", order)._incoming(e, false), 0.0),
		"clearing bow storm restores 0.0 incoming threat")


func _check_chaser_ui_info() -> void:
	var api := _deal({"fleet": ["harrow"], "mods": [["chaser"]], "fac": "meridian", "enemies": ["h_picket"]})
	var r = api.R
	var u: Dictionary = r.caps("player")[0]
	var t: Dictionary = r.caps("enemy")[0]
	u.merge({"q": 8, "r": 8, "facing": 0}, true)
	t.merge({"q": 7, "r": 11, "facing": 3}, true)
	api.version += 1
	_check(not r.inArc(u, t, u["weapons"][0]["arc"]) and r.chaserArc(u, u["weapons"][0], t),
		"target sits strictly in widened chaserArc band")
	var row := _ui_target(api.ui_info(u["id"]), 0, t["id"])
	_check(bool(row.get("inArc", false)) and bool(row.get("can", false)),
		"ui_info reports inArc true for Swivel Arc Mounts shot, got %s" % [row])
	u["fx"].erase("chaser")
	api.version += 1
	var plain := _ui_target(api.ui_info(u["id"]), 0, t["id"])
	_check(not bool(plain.get("inArc", true)) and not bool(plain.get("can", true)),
		"ui_info reports inArc false without chaser, got %s" % [plain])


func _check_preview_fire_at() -> void:
	var api := _deal({"fleet": ["harrow"], "relics": ["quiet"], "fac": "meridian", "enemies": ["h_picket"]})
	var r = api.R
	var u: Dictionary = r.caps("player")[0]
	var t: Dictionary = r.caps("enemy")[0]
	u.merge({"q": 6, "r": 8, "facing": 0, "weapons": [_ready_gun(r, "laser", "F", 8)]}, true)
	t.merge({"q": 10, "r": 8, "facing": 3, "weapons": [_ready_gun(r, "laser", "T", 8)]}, true)
	var st := {"q": 6, "r": 8, "f": 0, "cost": 0, "move_hexes": 0}
	var base := api.preview_fire_at(u["id"], 0, t["id"], st)
	_check(base["bears"] and base["reject"] == "", "baseline preview_fire_at bears cleanly")
	t["m3Deep"] = r.B["round"]
	var st_blk := api.preview_fire_at(u["id"], 0, t["id"], st)
	_check(not st_blk["bears"] and st_blk["reject"] == "stealth" and st_blk["inRange"] and st_blk["inArc"] and not st_blk["blocked"],
		"stealthed target rejects with stealth, got %s" % [st_blk])
	var st_close := api.preview_fire_at(u["id"], 0, t["id"], {"q": 7, "r": 8, "f": 0, "cost": 0, "move_hexes": 0})
	_check(st_close["bears"] and st_close["reject"] == "", "stealthed target at dist 3 still bears")
	t.erase("m3Deep")
	t.merge({"q": 12, "r": 8}, true)
	var q_blk := api.preview_fire_at(t["id"], 0, u["id"], {"q": 12, "r": 8, "f": 3, "cost": 0, "move_hexes": 0})
	_check(not q_blk["bears"] and q_blk["reject"] == "quiet" and q_blk["inRange"] and q_blk["inArc"] and not q_blk["blocked"],
		"quiet relic rejects round-1 long shot with quiet, got %s" % [q_blk])
	var q_near := api.preview_fire_at(t["id"], 0, u["id"], {"q": 11, "r": 8, "f": 3, "cost": 0, "move_hexes": 0})
	_check(q_near["bears"] and q_near["reject"] == "", "quiet relic allows shot inside threshold")
	t["q"] = 9
	u["risen"] = r.B["round"]
	_check(not api.preview_fire_at(u["id"], 0, t["id"], st)["bears"], "disarmed ship cannot bear in preview_fire_at")
	u.erase("risen")
	u.merge({"braced": true, "order": "brace"}, true)
	_check(not api.preview_fire_at(u["id"], 0, t["id"], st)["bears"], "fire-blocked braced ship cannot bear in preview_fire_at")
	u.merge({"braced": true, "rammed": true, "order": null}, true)
	u["fx"]["juggBrace"] = 1
	var jb := api.preview_fire_at(u["id"], 0, t["id"], st)
	_check(jb["bears"] and jb["reject"] == "", "d_jugg ram-braced ship still bears in preview_fire_at")


func _check_activated_pose_weight() -> void:
	# Pins threat_preview.gd _firing_pose calling _incoming(pose, vet, true):
	# meridian h_picket has no move-damage bonus and zero range cost at dist >= 3,
	# so reverting positioning:=true keeps it at (7,8) instead of stepping out of half-weight fire.
	for level in ["standard", "veteran"]:
		var api := _deal({"fleet": ["warden"], "fac": "meridian", "enemies": ["h_picket"], "ai": level, "alt": true})
		var r: Rules = api.R
		r.B["obj"] = null
		r.B["well"] = null
		var p: Dictionary = r.caps("player")[0]
		var e: Dictionary = r.caps("enemy")[0]
		var p_gun: Dictionary = _ready_gun(r, "laser", "T", 3, 40, 3)
		p_gun["acc"] = 200
		p_gun["fired"] = true
		p.merge({"q": 4, "r": 8, "facing": 0, "speed": 2, "turns": 1, "hp": 500.0, "maxHp": 500.0,
			"shp": 0.0, "shMax": 0.0, "sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0, "ev": 0,
			"pflag": false, "activated": true, "weapons": [p_gun]}, true)
		var e_gun: Dictionary = _ready_gun(r, "laser", "T", 8, 6, 8)
		e_gun["acc"] = 200
		e.merge({"q": 7, "r": 8, "facing": 0, "mp": 2, "speed": 2, "turns": 0, "turnsLeft": 0, "noTurn": true,
			"hp": 200.0, "maxHp": 200.0, "shp": 0.0, "shMax": 0.0, "sh": [0.0, 0.0, 0.0, 0.0],
			"armor": 0.0, "ev": 0, "ab": null, "activated": false, "braced": false, "rammed": false,
			"order": null, "postFire": false, "weapons": [e_gun]}, true)
		var before: PackedByteArray = Snap.pack({"B": r.B, "RUN": r.RUN})["bytes"]
		var rng0: int = r.rng.rng_s
		var order := _ids(r.B["units"])
		var view := _view(api)
		var rd := Preview.ScoringRead.new(view, "", order)
		var vet: bool = level == "veteran"
		var pose: Dictionary = rd._firing_pose(e, rd.readyList(e), rd._refreshed_focus())
		var min_dist := 5 if vet else 4
		_check(r.hdist(pose, p) >= min_dist,
			"%s _firing_pose steps clear of activated half-weight threat (dist %s, want >= %d)" % [level, r.hdist(pose, p), min_dist])
		_check(rd._incoming(e, vet, true) > 0.0 and rd._incoming(pose, vet, true) == 0.0,
			"%s _firing_pose leaves activated threat zone" % level)
		_check(rd._incoming(e, false, false) == 0.0,
			"%s activation pick still ignores activated foe" % level)
		var scored := Preview.score(view, "", order)
		_check(not scored.get(e["id"], []).is_empty() and scored[e["id"]][0]["id"] == p["id"],
			"%s Preview.score still targets player from safe pose" % level)
		_check(Snap.pack({"B": r.B, "RUN": r.RUN})["bytes"] == before and r.rng.rng_s == rng0,
			"%s activated pose check leaves battle and RNG unchanged" % level)


func _ref_firing_pose(r: Rules, rd, u: Dictionary, ready: Array, focus, vet: bool, foes: Array) -> Dictionary:
	var hulls: Array = foes.filter(func(t): return not r.jt(t.get("isSq")))
	var ref_foes: Array = foes.map(func(p): return p.merged({"braced": false}, true) if r.ramBraced(p) else p)
	var base_prof: Dictionary = r.FACTION_AI[u["fac"]] if r.FACTION_AI.has(u["fac"]) else r.FACTION_AI["sunward"]
	var prof: Dictionary = r.hunterProf(u, base_prof)
	var hp_f: float = float(u["hp"]) / maxf(1.0, float(u["maxHp"]))
	var hurt: bool = hp_f < 0.3 or (hp_f <= 0.45 and r.jt(u.get("aiHurt")))
	var k: float = 1.0 if hurt else clampf((0.6 - hp_f) / 0.3, 0.0, 1.0)
	var tw: float = (0.65 if vet and r.jt(u.get("flagship")) else lerpf(0.32, 0.6 * float(prof["hurt"]), k * k * (3.0 - 2.0 * k))) * float(prof["tw"])
	var cliff: float = 25.0 + 3.0 * (clampf(float(r.z0(u["t"].get("cp"))), 1.0, 7.0) - 3.0)
	var field: Dictionary = r.pathField(hulls)
	var min_r := INF
	for w in ready:
		min_r = minf(min_r, float(w["opt"]))
	var may_ram: bool = not r._ai_runner(u) and not r._ai_on_relay(u)
	var ram_budget: float = float(r.aiRamLeft(u, ready, u["mp"])) if may_ram else 0.0
	var score_ram: bool = ram_budget >= 2.0 and r._mind(u, hulls, 99) <= float(u["mp"]) + 1.0 + (1.0 if r._fp2(u) else 0.0)
	var ram_w: float = float(prof.get("rs", 0.1))
	var ram_occ: Variant = r.unitMap() if score_ram else null
	var move_rules: Dictionary = r.moveRules(u)
	var burn_ev: bool = r.jt(r.g(u.get("fx"), "burnEv"))
	var line_ev: bool = r.jt(r.g(u.get("fx"), "lineEv"))
	var threat_guns: Array[Rules.AiThreatSource] = []
	if vet:
		threat_guns = r._ai_threat_guns(ref_foes, u)
	var best_pose: Dictionary = u
	var best_sc := -INF
	var second_sc := -INF
	var scores := {}
	var ram_hit := false
	for state in r.computeReach(u, true)["states"]:
		var pose: Dictionary = r.stateView(u, state)
		var off: float = r.evalOffenseVet(pose, ready, foes, focus) if vet else r.evalOffense(pose, ready, foes)
		var thr: float = r.evalThreatVet(pose, threat_guns, {}, move_rules, burn_ev, line_ev) if vet else r.evalThreat(pose, ref_foes, true)
		var got_thr: float = rd._incoming(pose, vet, true)
		_check(absf(got_thr - thr) < 1e-6, "threat parity mismatch: got %.6f ref %.6f" % [got_thr, thr])
		var sc: float = off - thr * tw
		if vet and thr >= float(u["hp"]):
			sc -= cliff
		var dist: float = r._mind(pose, hulls, 99)
		if r.jt(prof.get("range")):
			var pref: float = float(prof["range"])
			sc -= maxf(0.0, pref - dist if pref > 0.0 else dist + pref) * float(prof["rw"])
		var mp_left: float = float(u["mp"]) - float(state["cost"])
		if score_ram and mp_left >= 2.0 and not r._ai_on_relay(pose):
			var rdmg: float = r.ramSetup(pose, u, minf(ram_budget, mp_left), ram_occ)
			if rdmg > 0.0:
				ram_hit = true
			sc += rdmg * ram_w
		if r.jt(prof.get("rear")):
			sc += r.aiRearScore(pose, ready, hulls) * float(prof["rear"])
		if off <= 0.0:
			sc -= maxf(0.0, r.fieldDist(field, pose, dist) - min_r) * 4.0
		sc -= float(state["cost"]) * 0.05
		sc -= r.syncPull(u, pose) * (2.0 if vet else 1.2)
		var key := Vector3i(int(pose["q"]), int(pose["r"]), int(pose["facing"]))
		if not scores.has(key) or sc > float(scores[key]):
			scores[key] = sc
		if sc > best_sc:
			second_sc = best_sc
			best_sc = sc
			best_pose = pose
		elif sc > second_sc:
			second_sc = sc
	return {"best": best_pose, "best_sc": best_sc, "second_sc": second_sc, "scores": scores, "ram_hit": ram_hit}


func _verify_generated_state(api: API, seen: Dictionary) -> void:
	var r: Rules = api.R
	var before: PackedByteArray = Snap.pack({"B": r.B, "RUN": r.RUN})["bytes"]
	var rng0: int = r.rng.rng_s
	var order := _ids(r.B["units"])
	var view := _view(api)
	var cur_focus = r.B.get("aiFocus")
	var focus_id: String = "" if cur_focus == null else str(cur_focus["id"])
	var scored := Preview.score(view, focus_id, order)
	var scored2 := Preview.score(view, focus_id, order)
	_check(var_to_bytes(scored) == var_to_bytes(scored2), "Preview.score is deterministic")
	var rd := Preview.ScoringRead.new(view, focus_id, order)
	var vet: bool = r.AI_LEVEL == "veteran"
	var focus = rd._refreshed_focus()
	var players: Array = r.caps("player")
	var enemies: Array = r.caps("enemy")
	var foes: Array = r.alive("player")
	seen["steps"] += 1
	for e in enemies:
		var ready: Array = r.readyList(e).filter(func(w): return w["k"] != "flak")
		var spent: bool = r.jt(e.get("activated")) or r.braceBlocksFire(e) or ready.is_empty()
		if spent:
			_check(scored.get(e["id"], []).is_empty(), "spent or fire-blocked enemy yields empty preview")
			continue
		seen["poses"] += 1
		var picked: Dictionary = rd._firing_pose(e, ready, focus)
		var ref := _ref_firing_pose(r, rd, e, ready, focus, vet, foes)
		var pkey := Vector3i(int(picked["q"]), int(picked["r"]), int(picked["facing"]))
		var bkey := Vector3i(int(ref["best"]["q"]), int(ref["best"]["r"]), int(ref["best"]["facing"]))
		_check(ref["scores"].has(pkey) and absf(float(ref["scores"][pkey]) - float(ref["best_sc"])) < 1e-6,
			"picked pose matches optimal reference score (got %s vs best %s)" % [pkey, bkey])
		if float(ref["best_sc"]) - float(ref["second_sc"]) > 1e-5:
			_check(pkey == bkey, "unique winning pose matches reference (%s vs %s)" % [pkey, bkey])
		if ref["ram_hit"]:
			seen["ram_active"] += 1
		if r.hx2(e) and r._foot_has_terrain(e, "storm") and r.terr(e["q"], e["r"]) != "storm":
			seen["bow_storm"] += 1
		if rd._incoming(e, vet, true) > rd._incoming(e, vet, false) + 1e-6:
			seen["half_weight"] += 1
	for p in players:
		var ui := api.ui_info(p["id"])
		for wi in p["weapons"].size():
			var w: Dictionary = p["weapons"][wi]
			for e in enemies:
				var row := _ui_target(ui, wi, e["id"])
				var want_arc: bool = r.inArc(p, e, w["arc"]) or r.chaserArc(p, w, e)
				_check(bool(row.get("inArc", false)) == want_arc and bool(row.get("can", false)) == r.canFire(p, w, e),
					"ui_info inArc/can parity failed for %s gun %d vs %s" % [p["id"], wi, e["id"]])
				if not r.inArc(p, e, w["arc"]) and r.chaserArc(p, w, e):
					seen["chaser_hits"] += 1
	for pair in [[players, enemies], [enemies, players]]:
		for u in pair[0]:
			if u["weapons"].is_empty():
				continue
			var st := {"q": u["q"], "r": u["r"], "f": u["facing"], "cost": 0, "move_hexes": 0}
			var v: Dictionary = r.stateView(u, st)
			var w: Dictionary = u["weapons"][0]
			for t in pair[1]:
				var pf := api.preview_fire_at(u["id"], 0, t["id"], st)
				var d: float = r.hdist(v, t)
				var in_r: bool = d >= 1.0 and d <= float(w["r"])
				var in_a: bool = r.inArc(v, t, w["arc"]) or r.chaserArc(v, w, t)
				var blk: bool = not api.line_blockers(v, t).is_empty()
				var exp_rej := "range" if not in_r else ("arc" if not in_a else ("blocked" if blk else ("stealth" if r.treeDeepBlocks(v, t) else ("quiet" if r.quietBlocks(v, t) else ""))))
				var exp_bears: bool = r.inReach(v, w, t) and r.weaponReady(w) and not r.unitDisarmed(u) and not r.braceBlocksFire(u)
				_check(bool(pf["bears"]) == exp_bears and str(pf["reject"]) == exp_rej and bool(pf["inRange"]) == in_r and bool(pf["inArc"]) == in_a and bool(pf["blocked"]) == blk,
					"preview_fire_at parity failed: got %s want bears=%s rej=%s" % [pf, exp_bears, exp_rej])
				if exp_rej == "stealth":
					seen["stealth_rej"] += 1
				elif exp_rej == "quiet":
					seen["quiet_rej"] += 1
				if r.unitDisarmed(u) and r.inReach(v, w, t) and not exp_bears:
					seen["disarmed_no_bear"] += 1
				if r.braceBlocksFire(u) and r.inReach(v, w, t) and not exp_bears:
					seen["braced_no_bear"] += 1
				if r.ramBraced(u) and exp_bears:
					seen["jugg_bears"] += 1
	_check(Snap.pack({"B": r.B, "RUN": r.RUN})["bytes"] == before and r.rng.rng_s == rng0,
		"generated verification pass left battle state and RNG unchanged")


func _check_generated_sequences() -> void:
	var seen := {"steps": 0, "poses": 0, "ram_active": 0, "bow_storm": 0, "half_weight": 0,
		"chaser_hits": 0, "stealth_rej": 0, "quiet_rej": 0, "disarmed_no_bear": 0, "braced_no_bear": 0, "jugg_bears": 0}
	var specs := [
		["hullbreakers", ["c_reaver", "c_reaver"]],
		["sunward", ["ascendant", "warden"]],
		["meridian", ["h_picket", "h_picket"]],
		["hullbreakers", ["c_reaver", "c_reaver"]],
	]
	var arcs := ["F", "P", "S", "T"]
	for s in range(24):
		var rng := RandomNumberGenerator.new()
		rng.seed = 502302 + s * 97
		var vet: bool = (s % 2) == 1
		var fac: String = specs[s % 4][0]
		var e_tpls: Array = specs[s % 4][1]
		var relics: Array = ["quiet"] if s % 3 == 0 else []
		var api := _deal({"seed": 5023 + s, "admiral": "grax", "fac_player": "hullbreakers",
			"fleet": ["harrow", "c_marauder"], "mods": [["chaser"], []], "boons": [{"id": "d_jugg", "r": 0}],
			"relics": relics, "fac": fac, "enemies": e_tpls, "ai": "veteran" if vet else "standard", "alt": true})
		var r: Rules = api.R
		r.B["obj"] = null
		r.B["well"] = null
		r.B.erase("mapTrialQuarry")
		var ps: Array = r.caps("player")
		var es: Array = r.caps("enemy")
		var p0: Dictionary = ps[0]
		var p1: Dictionary = ps[1]
		var e0: Dictionary = es[0]
		var e1: Dictionary = es[1]
		var ef0 := rng.randi_range(0, 5)
		e0.merge({"q": 10, "r": 8, "facing": ef0, "hp": 240.0, "maxHp": 240.0, "ab": null, "size": 1.0,
			"mp": 3 if s % 4 == 0 else rng.randi_range(1, 2), "speed": 3, "turns": 2, "turnsLeft": 1,
			"shMax": 32.0 if r.hx2(e0) else 0.0, "shp": 20.0 if r.hx2(e0) else 0.0}, true)
		r.syncShields(e0)
		e1.merge({"q": 14, "r": 6 + (s % 3), "facing": rng.randi_range(0, 5), "hp": 200.0, "maxHp": 200.0,
			"ab": null, "mp": rng.randi_range(1, 2), "speed": 3, "turns": 1, "turnsLeft": 1}, true)
		var p0q := 7
		var p0r := 8
		var p0f := rng.randi_range(0, 5)
		if s % 4 == 0:
			var d: Array = r.DIRS[(ef0 + 5) % 6]
			p0q = 10 + 3 * int(d[0])
			p0r = 8 + 3 * int(d[1])
		elif s % 4 == 2:
			p0q = 11
			p0r = 5
			p0f = 0
		else:
			var d0: Array = r.DIRS[rng.randi_range(2, 4)]
			p0q = 10 + 3 * int(d0[0])
			p0r = 8 + 3 * int(d0[1])
		p0.merge({"q": p0q, "r": p0r, "facing": p0f, "hp": 90.0 if s % 4 == 0 else 200.0, "maxHp": 200.0,
			"shp": 0.0, "shMax": 0.0, "sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0, "ev": 0, "ab": null,
			"mp": 2, "speed": 3, "turns": 2, "turnsLeft": 1}, true)
		p1.merge({"q": 3 if s % 3 == 0 else 6, "r": 8 if s % 3 == 0 else 6 + (s % 4), "facing": rng.randi_range(0, 5),
			"hp": 200.0, "maxHp": 200.0, "shp": 0.0, "shMax": 0.0, "sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0,
			"ev": 0, "ab": null, "mp": 2, "speed": 3, "turns": 2, "turnsLeft": 1}, true)
		var e0_arc: String = "T" if s % 3 == 0 else arcs[rng.randi_range(0, 3)]
		var e0_r: int = 7 if s % 3 == 0 else rng.randi_range(4, 6)
		e0["weapons"] = [_ready_gun(r, "laser", e0_arc, e0_r, rng.randi_range(5, 10))]
		e1["weapons"] = [_ready_gun(r, "laser", arcs[rng.randi_range(0, 3)], rng.randi_range(4, 6), rng.randi_range(5, 10))]
		p0["weapons"] = [_ready_gun(r, "laser", "F" if s % 4 == 2 else "T", rng.randi_range(5, 7), rng.randi_range(8, 16))]
		p1["weapons"] = [_ready_gun(r, "laser", "T", 7 if s % 3 == 0 else rng.randi_range(6, 7), rng.randi_range(8, 16))]
		if r.hx2(e0):
			var bow: Dictionary = r.bowOf(e0)
			r.B["terrain"][r.hkey(bow["q"], bow["r"])] = "storm"
		api.version += 1
		_verify_generated_state(api, seen)
		match s % 4:
			0:
				var moves: Array = api.reach(p0["id"]).filter(func(st): return not st["path"].is_empty())
				if not moves.is_empty():
					api.move(p0["id"], moves[rng.randi_range(0, moves.size() - 1)])
			1:
				api.rotate(p0["id"], 1 if rng.randi_range(0, 1) == 0 else -1)
			2:
				if api.can_fire(p0["id"], 0, e0["id"]):
					api.fire(p0["id"], 0, e0["id"])
				else:
					api.rotate(p0["id"], 1)
			3:
				api.order(p0["id"], "brace")
		if api.phase == "player" and not r.jt(p0.get("activated")) and not r.jt(p0.get("dead")):
			api.end_activation(p0["id"])
		if s % 4 == 1:
			e0["m3Deep"] = r.B["round"]
		elif s % 4 == 2:
			p1["risen"] = r.B["round"]
		elif s % 4 == 3:
			p1.merge({"braced": true, "rammed": true, "order": null}, true)
		api.version += 1
		if api.phase in ["player", "enemy"] and not r.caps("player").is_empty() and not r.caps("enemy").is_empty():
			_verify_generated_state(api, seen)
		if api.phase == "enemy":
			api.step()
		if api.phase == "player" and not r.jt(p1.get("dead")) and not r.jt(p1.get("activated")) and not r.jt(p1.get("braced")):
			api.rotate(p1["id"], 1 if rng.randi_range(0, 1) == 0 else -1)
		api.version += 1
		if api.phase in ["player", "enemy"] and not r.caps("player").is_empty() and not r.caps("enemy").is_empty():
			_verify_generated_state(api, seen)
	var mins := {"steps": 40, "poses": 30, "ram_active": 4, "bow_storm": 4, "half_weight": 10,
		"chaser_hits": 4, "stealth_rej": 4, "quiet_rej": 4, "disarmed_no_bear": 4, "braced_no_bear": 4, "jugg_bears": 4}
	for k in mins:
		_check(int(seen[k]) >= int(mins[k]), "generated floor %s: got %d, want >= %d" % [k, int(seen[k]), int(mins[k])])
