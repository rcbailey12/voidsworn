# PT11 Edge Stress Suite (Refs #5070).
# Covers DAYBREAK-A Classic/Alt edges, full P3 + Hollow Sun + Ion Storm cold reload, and campaign edges.
extends SceneTree
@warning_ignore_start("unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignView := preload("res://campaign/campaign_view.gd")
const MapGen := preload("res://rules/map_gen.gd")
const JSM := preload("res://rules/jsm.gd")
const ALL_RELICS := ["b_daybreak", "b_mandate", "b_claim", "b_maw", "b_unfinished", "b_unsetting"]
const ALL_DUOS := ["d_jugg", "d_bastion", "d_ionlance", "d_burnswarm", "d_hunter", "d_inferno", "d_ironbrood", "d_deadlock", "d_arcswarm", "d_arcram", "d_arcflash", "d_predator", "d_apexrush", "d_solarlance", "d_burnrun"]

var _cache: API.TableCache = API.TableCache.new()
var _cam: Campaign = Campaign.new()
var _fails: int = 0
var _passed: int = 0

func _init() -> void: GUARD.arm(self, "pt11_edge_stress_test", 45.0); _run.call_deferred()
func _check(ok: bool, what: String) -> void:
	if ok: _passed += 1
	else: _fails += 1; printerr("FAIL: " + what)
func _make_api(use_cache: bool = true) -> API:
	var inst: API = API.new(); var err: String = inst.load_rules(API.TABLES_PATH, _cache if use_cache else null)
	_check(err == "", "load_rules ok (cache=%s, err=%s)" % [str(use_cache), err]); return inst
func _drain_enemy(inst: API) -> Array:
	var out: Array = []; var guard: int = 0
	while inst.phase == "enemy" and guard < 64: guard += 1; out.append_array(inst.step())
	return out
func _norm_keys(v: Variant) -> Variant:
	if v is Dictionary:
		var out: Dictionary = {}
		for k: Variant in (v as Dictionary).keys():
			var sk: String = String(k) if (k is String or k is StringName) else ("#" + str(typeof(k)) + ":" + str(k))
			out[sk] = _norm_keys((v as Dictionary)[k])
		return out
	if v is Array:
		var arr: Array = []
		for item: Variant in (v as Array): arr.append(_norm_keys(item))
		return arr
	return v
func _eq(a: Variant, b: Variant) -> bool: return JSM.canon(_norm_keys(a), "", {}, true) == JSM.canon(_norm_keys(b), "", {}, true)
func _cancel_reason(inst: API) -> String:
	var arr: Array = inst.R.B.get("blast_cancellations", [])
	return "" if arr.is_empty() else str((arr.back() as Dictionary).get("reason", ""))
func _battle_hash(game: API) -> String:
	var r: Variant = game.R; var units: Array = []
	for u_val: Variant in (r.B["units"] as Array): units.append(JSM.canon(u_val, "u", {"t": 1, "ship": 1}))
	var st: Array = [game.phase, game._alt, int(r.rng.rng_s), int(r.UID), JSM.canon(r.B, "b", {"units": 1, "cfg": 1, "prog": 1}), units, JSM.canon(r.SOLID, "", {}, true), JSM.canon(r.CUT, "", {}, true), JSM.canon(r.RUN, "", {}, true)]
	return JSM.sha256(JSM.canon(st, "", {}, true))
func _step_twin(game: API) -> Array:
	if game.phase == "enemy": return game.step()
	var r: Variant = game.R; var act_u: Variant = r.B.get("activeUnit"); var waiting: Array = game._pendingP()
	var pick_u: Variant = act_u if act_u is Dictionary else (waiting[0] if not waiting.is_empty() else null)
	if pick_u == null:
		if game._alt: game.end_activation()
		else: game.end_turn()
	else:
		var uid: String = str((pick_u as Dictionary)["id"]); var r0: int = int(r.B["round"]); game.ai_activate(uid)
		var after: Variant = game.unit(uid)
		if game._alt and game.phase == "player" and int(r.B["round"]) == r0 and after is Dictionary and not r.jt((after as Dictionary).get("activated")): game.end_activation(uid)
		elif not game._alt and game.phase == "player" and int(r.B["round"]) == r0: game.end_turn()
	return game.take_events()
func _end_player_r(inst: API, alt: bool, ps: Array) -> void:
	if not alt: inst.end_turn(); return
	for ship_val: Variant in ps:
		var ship: Dictionary = ship_val
		if inst.phase == "player" and not inst.R.jt(ship.get("dead")) and not inst.R.jt(ship.get("activated")): inst.end_activation(str(ship["id"]))
		if inst.phase == "enemy": return
func _restore_b64(snap: Dictionary, use_cache: bool) -> Dictionary:
	var fresh: API = _make_api(use_cache); var b64: String = Marshalls.raw_to_base64(snap["bytes"] as PackedByteArray)
	return {"api": fresh, "err": fresh.restore_round(Marshalls.base64_to_raw(b64), int(snap["size"]), str(snap["fp"]))}
func _snap_mut(snap: Dictionary, fn: Callable) -> Dictionary:
	var rd: Dictionary = API.Snap.unpack(snap["bytes"] as PackedByteArray, int(snap["size"]))["root"]
	fn.call(rd); return API.Snap.pack(rd)
func _u_of(rd: Dictionary, uid: String) -> Dictionary:
	for u_v: Variant in ((rd["B"] as Dictionary)["units"] as Array):
		var ud: Dictionary = u_v
		if str(ud.get("id", "")) == uid: return ud
	return {}
func _check_t1e_snaps(snap: Dictionary, se: Dictionary, p0_id: String, tag: String) -> void:
	var sid: String = str(se["shooter"]); var fp: String = str(snap["fp"])
	var recv: API = _restore_b64(snap, true)["api"]
	var rb: Dictionary = recv.R.B; var rph: String = recv.phase; var rh: String = _battle_hash(recv)
	var rrng: int = int(recv.R.rng.rng_s); var rshot: Dictionary = recv.view()["locked_blast"]
	var bad_cases: Array = [
		["scalar", func(rd: Dictionary) -> void: (rd["B"] as Dictionary)["locked_blast"] = "bad"],
		["no_shooter", func(rd: Dictionary) -> void: (rd["B"] as Dictionary)["locked_blast"] = {"center": {"q": 12, "r": 8}, "due_round": 2}],
		["empty_id", func(rd: Dictionary) -> void: _u_of(rd, sid)["id"] = ""; (rd["B"] as Dictionary)["locked_blast"] = {"shooter": "", "center": {"q": 12, "r": 8}, "due_round": 2}],
		["unknown_id", func(rd: Dictionary) -> void: (rd["B"] as Dictionary)["locked_blast"] = {"shooter": "missing", "center": {"q": 12, "r": 8}, "due_round": 2}],
		["player_id", func(rd: Dictionary) -> void: (rd["B"] as Dictionary)["locked_blast"] = {"shooter": p0_id, "center": {"q": 12, "r": 8}, "due_round": 2}],
		["wrong_side", func(rd: Dictionary) -> void: _u_of(rd, sid)["side"] = "player"],
		["no_nova", func(rd: Dictionary) -> void: _u_of(rd, sid)["ab"] = "surge"],
		["fled", func(rd: Dictionary) -> void: _u_of(rd, sid)["fled"] = true],
		["dead", func(rd: Dictionary) -> void: _u_of(rd, sid)["dead"] = true],
		["treeOff", func(rd: Dictionary) -> void: _u_of(rd, sid)["treeOff"] = true],
		["bad_cfg", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["cfg"] as Dictionary)["kind"] = "battle"],
		["due_0", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["due_round"] = 0],
		["due_neg", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["due_round"] = -1],
		["due_flt", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["due_round"] = 2.0],
		["miss_q", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"r": 8}],
		["miss_r", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"q": 12}],
		["nan_q", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"q": NAN, "r": 8}],
		["inf_r", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"q": 12, "r": INF}],
		["frac_pos", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"q": 12.5, "r": 8}],
		["frac_neg", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"q": 12, "r": -0.5}],
		["bad_row", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"q": 5, "r": int(recv.R.BH)}; (rd["hexes"] as Array).append({"q": 5, "r": int(recv.R.BH)})],
		["bad_col", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"q": -3, "r": 4}; (rd["hexes"] as Array).append({"q": -3, "r": 4})],
		["cut_only", func(rd: Dictionary) -> void: rd["cut"] = (rd["cut"] as Dictionary).merged({recv.R.hkey(12, 8): true}, true) if rd["cut"] is Dictionary else {recv.R.hkey(12, 8): true}],
		["no_hex", func(rd: Dictionary) -> void: rd["hexes"] = (rd["hexes"] as Array).filter(func(x: Variant) -> bool: return not (x is Dictionary and int((x as Dictionary).get("q", -99)) == 12 and int((x as Dictionary).get("r", -99)) == 8))],
		["cancel_dict", func(rd: Dictionary) -> void: (rd["B"] as Dictionary)["blast_cancellations"] = {}],
		["cancel_str", func(rd: Dictionary) -> void: (rd["B"] as Dictionary)["blast_cancellations"] = "bad"],
	]
	for row: Array in bad_cases:
		var rp: Dictionary = _snap_mut(snap, row[1] as Callable)
		var err: String = recv.restore_round(rp["bytes"] as PackedByteArray, int(rp["size"]), fp)
		_check(err == "the snapshot has the wrong shape" and is_same(recv.R.B, rb) and recv.phase == rph and _battle_hash(recv) == rh and int(recv.R.rng.rng_s) == rrng and _eq(recv.view()["locked_blast"], rshot) and recv.halted == "", "T1E %s reject %s (%s)" % [tag, str(row[0]), err])
	var rev_api: API = _restore_b64(snap, true)["api"]; rev_api.R.CUT = {rev_api.R.hkey(12, 8): true}
	var rev_err: String = rev_api.restore_round(snap["bytes"] as PackedByteArray, int(snap["size"]), fp)
	_check(rev_err == "" and _eq(rev_api.view()["locked_blast"], se), "T1E %s accept reverse cut (%s)" % [tag, rev_err])
	var ok_cases: Array = [
		["int_floats", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"q": 12.0, "r": 8.0}],
		["neg_q", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"q": -1, "r": 4}],
		["empty_hex", func(rd: Dictionary) -> void: ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["center"] = {"q": 9, "r": 6}],
		["overdue", func(rd: Dictionary) -> void: (rd["B"] as Dictionary)["round"] = 4; ((rd["B"] as Dictionary)["locked_blast"] as Dictionary)["due_round"] = 1],
	]
	for row: Array in ok_cases:
		var gp: Dictionary = _snap_mut(snap, row[1] as Callable); var g_api: API = _make_api(true)
		var g_err: String = g_api.restore_round(gp["bytes"] as PackedByteArray, int(gp["size"]), fp)
		_check(g_err == "" and not g_api.view()["locked_blast"].is_empty() and g_api.halted == "", "T1E %s accept %s (%s)" % [tag, str(row[0]), g_err])
func _daybreak_sc(alt: bool, fleet: Array) -> Dictionary: return {"seed": 5068, "admiral": "vex", "fac_player": "sunward", "fleet": fleet, "fac": "sunward", "enemies": ["ascendant"], "kind": "boss", "obj": "rout", "shape": "open", "map": "open", "dep": "line", "sector": 1, "alt": alt, "noStar": true}
func _lock_daybreak(alt: bool, fleet: Array) -> Dictionary:
	var inst: API = _make_api(true); inst.round_saves = true; inst.new_battle_scenario(_daybreak_sc(alt, fleet))
	var r: Variant = inst.R; r.B["terrain"].clear(); r.B["event"] = null; var ps: Array = r.caps("player"); var boss: Dictionary = r.caps("enemy")[0]
	for idx: int in range(ps.size()): (ps[idx] as Dictionary).merge({"q": 12, "r": 8 + idx * 4, "facing": 0, "speed": 4.0, "hp": 200.0, "maxHp": 200.0, "armor": 0.0, "shMax": 0.0, "shp": 0.0, "sh": [0, 0, 0, 0], "fx": {}, "weapons": []}, true)
	var bset: Dictionary = {"q": 5, "r": 8, "facing": 0, "mp": 0.0, "turnsLeft": 0.0, "ab": "nova", "abCd": int(alt), "crit": -1000.0, "dmg": 1.0, "weapons": []}
	if alt:
		boss.merge(bset, true); inst.take_events()
		for ship_val: Variant in ps: inst.end_activation(str((ship_val as Dictionary)["id"])); _drain_enemy(inst)
	else: inst.end_turn(); boss.merge(bset, true); inst.take_events(); _drain_enemy(inst)
	inst.take_events(); var shot: Dictionary = inst.view()["locked_blast"]
	_check(not shot.is_empty() and str(shot.get("shooter", "")) == str(boss["id"]) and int(shot.get("due_round", 0)) == 2 and not bool(boss.get("noNovaTarget", false)) and int(r.B["round"]) == 2 and inst.phase == "player", "daybreak alt=%s locked R2" % str(alt))
	return {"api": inst, "p": ps[0], "ps": ps, "u": boss, "shot": shot}
func _finish_midlock_r2(inst: API, alt: bool, p0_id: String, p1_id: String) -> Array:
	var evs: Array = []
	if alt:
		for pid: String in [p0_id, p1_id]: inst.end_activation(pid); evs.append_array(inst.take_events()); evs.append_array(_drain_enemy(inst))
	else: inst.end_turn(); evs.append_array(inst.take_events()); evs.append_array(_drain_enemy(inst))
	return evs

func _test_daybreak_modes() -> void:
	for alt: bool in [false, true]:
		var tag: String = "alt" if alt else "classic"
		# 1A: Simultaneous Sunward wrath Command + lethal locked blast reloads torps and stops activation cleanly.
		var fx: Dictionary = _lock_daybreak(alt, ["penitent"]); var g: API = fx["api"]
		var torp: Dictionary = g.R.mkWeapon("torp", "F", {}); torp.merge({"cdLeft": 1 if alt else 2, "off": 0, "fired": false, "r": 9, "opt": 9}, true)
		(fx["p"] as Dictionary)["hp"] = 35.0; g.R.B["cmdENext"] = 2; (fx["u"] as Dictionary)["weapons"] = [torp]
		_end_player_r(g, alt, fx["ps"]); var evs: Array = _drain_enemy(g)
		var ci: int = evs.find_custom(func(v: Variant) -> bool: return v is Dictionary and str((v as Dictionary).get("t", "")) == "command" and str((v as Dictionary).get("id", "")) == "hunt")
		var ni: int = evs.find_custom(func(v: Variant) -> bool: return v is Dictionary and str((v as Dictionary).get("t", "")) == "ability" and str((v as Dictionary).get("ab", "")) == "nova")
		var pf: bool = evs.slice(maxi(0, ni)).any(func(v: Variant) -> bool: return v is Dictionary and str((v as Dictionary).get("t", "")) == "fire")
		_check(ci >= 0 and ni > ci and int(torp["cdLeft"]) == 0 and not pf and str(g.R.B.get("over", "")) == "loss" and g.R.end_cause == "fleet_lost" and g.view()["locked_blast"].is_empty(), "T1A %s: Command before lethal blast" % tag)
		# 1B: firstThroat skips Daybreak only in Alternating (preserving lock into R3), never in Classic.
		fx = _lock_daybreak(alt, ["penitent"]); g = fx["api"]; var pb: Dictionary = fx["p"]; var sb: Dictionary = fx["shot"]
		g.R.B["tree"] = [{"k": "firstThroat", "key": "matriarch:C:0:0"}]; g.R.B["tr"]["firstThroatUsed"] = 0; _end_player_r(g, alt, fx["ps"]); _drain_enemy(g)
		if alt:
			_check(int(g.R.z0(g.R.B["tr"].get("firstThroatUsed"))) == 1 and _eq(g.view()["locked_blast"], sb) and not bool((fx["u"] as Dictionary).get("noNovaTarget", false)) and is_equal_approx(float(pb["hp"]), 200.0) and int(g.R.B["round"]) == 3, "T1B alt: firstThroat holds lock into R3")
			_end_player_r(g, alt, fx["ps"]); _drain_enemy(g); _check(g.view()["locked_blast"].is_empty() and is_equal_approx(float(pb["hp"]), 160.0), "T1B alt: held lock fires R3")
		else: _check(int(g.R.z0(g.R.B["tr"].get("firstThroatUsed"))) == 0 and g.view()["locked_blast"].is_empty() and is_equal_approx(float(pb["hp"]), 160.0), "T1B classic: firstThroat ignored, fires R2")
		# 1C: Mutual kill while locked_blast is armed wins (R579) and cancels lock with reason death.
		fx = _lock_daybreak(alt, ["penitent"]); g = fx["api"]; var pc: Dictionary = fx["p"]; var uc: Dictionary = fx["u"]
		pc.merge({"q": 8, "r": 8, "facing": 3, "hp": 1.0, "mp": 4.0}, true); uc.merge({"hp": 1.0, "shp": 0.0, "sh": [0, 0, 0, 0]}, true)
		_check(g.ram(str(pc["id"])) and g.R.jt(pc.get("dead")) and g.R.jt(uc.get("dead")) and str(g.R.B.get("over", "")) == "win" and g.R.end_cause == "boss" and g.view()["locked_blast"].is_empty() and _cancel_reason(g) == "death", "T1C %s: mutual-kill ram wins + cancels lock" % tag)
		# 1D: 2-hex bow-first straddle (center 40, splash 20), wing cancel, invalid_aim, braced/skipped noNovaTarget.
		for row: Array in [[11, 160.0], [10, 180.0]]:
			fx = _lock_daybreak(alt, ["penitent"]); g = fx["api"]; var pd: Dictionary = fx["p"]
			pd.merge({"cls": "Dreadnought", "q": int(row[0]), "r": 8, "facing": 0}, true); _end_player_r(g, alt, fx["ps"]); _drain_enemy(g)
			_check(is_equal_approx(float(pd["hp"]), float(row[1])) and g.view()["locked_blast"].is_empty(), "T1D %s: 2-hex bow straddle q=%d" % [tag, int(row[0])])
		fx = _lock_daybreak(alt, ["penitent"]); g = fx["api"]; (fx["p"] as Dictionary)["q"] = 14
		var wing: Dictionary = g.R.makeWing(fx["u"], {"q": 12, "r": 8}, "bomber"); wing.merge({"speed": 1.0, "mp": 1.0, "weapons": []}, true)
		_end_player_r(g, alt, fx["ps"]); evs = _drain_enemy(g)
		_check(_cancel_reason(g) == "wing" and int((fx["u"] as Dictionary)["abCd"]) == 0 and evs.any(func(v: Variant) -> bool: return v is Dictionary and str((v as Dictionary).get("t", "")) == "blast_cancel" and str((v as Dictionary).get("reason", "")) == "wing"), "T1D %s: wing cancels lock" % tag)
		fx = _lock_daybreak(alt, ["penitent"]); g = fx["api"]; (fx["u"] as Dictionary).merge({"facing": 3, "mp": 0.0, "speed": 0.0, "turns": 0.0, "turnsLeft": 0.0}, true)
		_end_player_r(g, alt, fx["ps"]); _drain_enemy(g); _check(_cancel_reason(g) == "invalid_aim", "T1D %s: invalid_aim cancels" % tag)
		g = _make_api(true); g.new_battle_scenario(_daybreak_sc(alt, ["penitent"])); g.R.B["terrain"].clear()
		(g.R.caps("player")[0] as Dictionary).merge({"q": 12, "r": 8, "facing": 0, "hp": 200.0, "maxHp": 200.0}, true)
		var bu: Dictionary = g.R.caps("enemy")[0]; bu.merge({"q": 5, "r": 8, "facing": 0, "mp": 0.0, "turnsLeft": 0.0, "ab": "nova", "abCd": 0, "braced": true, "weapons": []}, true)
		var had_tgt: bool = g.R._ai_nova_hex(bu) != null; g.R.aiUnit(bu); _check(had_tgt and g.view()["locked_blast"].is_empty() and bool(bu.get("noNovaTarget", false)), "T1D %s: braced boss sets noNovaTarget" % tag)
		if alt:
			bu.erase("noNovaTarget"); bu["braced"] = false; (g.R.caps("player")[0] as Dictionary)["activated"] = true
			g.R.B["tree"] = [{"k": "firstThroat", "key": "matriarch:C:0:0"}]; g.R.B["tr"]["firstThroatUsed"] = 0; g.R.aiUnit(bu)
			_check(int(g.R.z0(g.R.B["tr"].get("firstThroatUsed"))) == 1 and bool(bu.get("noNovaTarget", false)) and g.view()["locked_blast"].is_empty(), "T1D alt: skipped unlocked Daybreak sets noNovaTarget")
		# 1E: Mid-lock half-played Continue snapshot restore + parity + malformed snapshot shape rejection.
		fx = _lock_daybreak(alt, ["penitent", "warden"]); g = fx["api"]
		var p0_id: String = str((fx["p"] as Dictionary)["id"]); var p1_id: String = str(((fx["ps"] as Array)[1] as Dictionary)["id"]); var se: Dictionary = fx["shot"]
		_check(g.move(p0_id, {"q": 13, "r": 8, "f": 0, "cost": 1}), "T1E %s: mid-lock splash move" % tag)
		g._round_capture(); var snap: Dictionary = g.take_round_snapshot()
		if snap.is_empty(): _check(false, "T1E %s: empty snapshot" % tag); continue
		var res: Dictionary = _restore_b64(snap, true); var fresh: API = res["api"]
		var act_ok: bool = (not alt) or is_same(fresh.R.B.get("activeUnit"), fresh.unit(p0_id))
		_check(str(res["err"]) == "" and _eq(fresh.view()["locked_blast"], se) and fresh._alt == alt and act_ok and _battle_hash(g) == _battle_hash(fresh), "T1E %s: mid-lock restore parity" % tag)
		g.take_events(); fresh.take_events()
		var ev_a: Array = _finish_midlock_r2(g, alt, p0_id, p1_id); var ev_b: Array = _finish_midlock_r2(fresh, alt, p0_id, p1_id)
		_check(_eq(ev_a, ev_b) and _battle_hash(g) == _battle_hash(fresh) and g.view()["locked_blast"].is_empty() and is_equal_approx(float((fresh.unit(p0_id) as Dictionary)["hp"]), 180.0), "T1E %s: mid-lock twins match" % tag)
		_check_t1e_snaps(snap, se, p0_id, tag)

func _test_full_p3_env_reload() -> void:
	var inst: API = _make_api(true); inst.set_ai_level("veteran"); inst.round_saves = true; var r: Variant = inst.R; r.UID = 1; r.rng.rnd_seed(506802); var boons: Array = []
	for duo_id: String in ALL_DUOS: boons.append({"id": duo_id, "r": 0})
	var run: Dictionary = {"admiral": "vex", "fac": "sunward", "credits": 0.0, "cpCap": 40.0, "sector": 2.0, "relics": ALL_RELICS.duplicate(), "inventory": [], "fleet": [], "boons": boons, "keystone": "d_jugg", "keystoneII": true, "patrons": [], "map": {"cond": "ion"}, "stats": {"battles": 1.0, "elites": 0.0, "bosses": 0.0, "kills": 0.0}, "fallen": [], "mapHistory": []}
	r.RUN = run
	for pair: Array in [["ascendant", 3], ["reliquary", 2], ["penitent", 3]]:
		var sh: Dictionary = r.newShip(str(pair[0]), false); sh["mk"] = int(pair[1]); sh["hp"] = float(r.derive(sh)["maxHp"]); (run["fleet"] as Array).append(sh)
	run["flagUid"] = str(((run["fleet"] as Array)[0] as Dictionary)["uid"])
	inst.new_battle(run, {"kind": "boss", "fac": "meridian", "col": 3, "seed": 506802, "obj": "rout", "shape": "deadstar", "map": "storm", "arena": "round", "dep": "line", "alt": true, "storyMods": {"overfeed": 0.15}, "enemies": [{"tpl": "h_boss"}, {"tpl": "h_dominion"}, {"tpl": "h_vanguard"}]})
	var storm_cnt: int = (r.B["terrain"] as Dictionary).values().count("storm"); var p0: Dictionary = r.caps("player")[0]
	_check(inst.halted == "" and r.B.get("well") != null and storm_cnt >= 4 and float(r.z0(p0.get("overfeedHp"))) > 0.0 and r.jt(p0.get("fold")), "T2: 6 Relics + 15 Duos + Ion Storm (%d) + Hollow Sun live" % storm_cnt)
	if inst.can_command(): inst.command()
	_step_twin(inst); _drain_enemy(inst); _check(inst.phase == "player" and not inst._pendingP().is_empty(), "T2: mid-round reached")
	inst._round_capture(); var snap: Dictionary = inst.take_round_snapshot()
	if snap.is_empty(): _check(false, "T2: snapshot failed: " + inst.round_snap_error); return
	var res: Dictionary = _restore_b64(snap, false); var back: API = res["api"]
	_check(str(res["err"]) == "" and _battle_hash(inst) == _battle_hash(back) and _eq(back.R.B["well"], r.B["well"]) and (back.R.B["terrain"] as Dictionary).values().count("storm") == storm_cnt and bool(back.R.RUN["keystoneII"]) and is_same((back.R.caps("player")[0] as Dictionary)["ship"], (back.R.RUN["fleet"] as Array)[0]), "T2: uncached cold reload SHA-256 + env + identity parity")
	inst.take_events(); back.take_events(); var parity: bool = true; var steps: int = 0
	while parity and steps < 40 and inst.phase in ["player", "enemy"] and int(r.B["round"]) < 3:
		steps += 1
		if not _eq(_step_twin(inst), _step_twin(back)) or _battle_hash(inst) != _battle_hash(back): parity = false
	_check(parity and steps >= 4 and inst.halted == "" and back.halted == "", "T2: full P3 twins bit-identical (%d steps, R%d)" % [steps, int(r.B["round"])])

func _reset_cam(seed_n: int, fac: String, adm: String) -> Campaign: _cam.persist_on = false; _cam.fixed_clock = true; _cam.B = null; _cam.SAVED_RUN = null; _cam.saved_battle = null; _cam.modal_d = null; _cam.W.clear(); _cam.seed_rng(seed_n); _cam.META = _cam.migrateMeta(_cam.defaultMeta()); _cam.META["admirals"][adm] = true; _cam.newRun(adm, fac); return _cam
func _n0(c: Campaign) -> Dictionary: return ((c.RUN["map"]["cols"] as Array)[0] as Array)[0]
func _nboss(c: Campaign) -> Dictionary: return ((c.RUN["map"]["cols"] as Array).back() as Array)[0]
func _open_dry(c: Campaign, dn: Dictionary) -> void: dn.merge({"type": "drydock", "done": false}, true); c.RUN["curNode"] = dn["id"]; c.repairStopScreen(dn)
func _open_yard(c: Campaign, yn: Dictionary) -> void: yn.merge({"type": "shipyard", "done": false}, true); yn.erase("stock"); c.RUN.merge({"pos": yn["id"], "curNode": yn["id"]}, true); c.shipyardScreen(yn)
func _abandon_via_title(c: Campaign) -> void: c.act("saveQuit"); c.act("newRunScreen"); c.act("abandonRun")
func _open_boon(c: Campaign, pat: String) -> void: c.close_modal(); c.RUN["reward"] = {"kind": "story", "rw": {"k": "boon", "p": pat}, "stage": "pick", "relics": [], "wrecks": [], "prizes": [], "boonOffer": null, "modOffer": null}; c.W["rw"] = {"k": "boon", "p": pat}; c.boonStep(pat, 0)

func _test_campaign_edges() -> void:
	_check(_cam.load_tables() == "", "T3: campaign tables load")
	# 3A: Strict 0 credits / 0 biomass at Sector 3 Shipyard refuses all spending and leaves cleanly.
	for row: Array in [["sunward", "vex", "credits"], ["chorus", "matriarch", "bio"]]:
		var c: Campaign = _reset_cam(50683, str(row[0]), str(row[1]))
		c.RUN.merge({"sector": 3.0, "map": c.genSector(3), "credits": 0.0, "bio": 0.0}, true); c.RUN["map"]["cond"] = null
		var s0: Dictionary = (c.RUN["fleet"] as Array)[0]; s0["hp"] = 1.0; var yn: Dictionary = _n0(c); _open_yard(c, yn); var before: String = JSM.canon(c.RUN, "", {}, true)
		c.act("repair", str(s0["uid"])); c.act("repairAll"); c.act("buyMod", "0"); c.act("upgradeMk", str(s0["uid"])); c.act("lateBuy", "cp")
		if not (yn["stock"]["hulls"] as Array).is_empty(): c.act("buyHull", str((yn["stock"]["hulls"] as Array)[0]))
		if not (yn["stock"]["late"]["relics"] as Array).is_empty(): c.act("lateBuy", "relic:" + str((yn["stock"]["late"]["relics"] as Array)[0]))
		_check(is_zero_approx(float(c.repairPoints(float(c.derive(s0)["maxHp"]) - 1.0, c.priceMult(), 0.0))) and JSM.canon(c.RUN, "", {}, true) == before and is_zero_approx(float(c.RUN[str(row[2])])), "T3A %s: 0 purse blocks spending" % str(row[0]))
		c.act("leaveYard"); _check(str(c.page.get("kind", "")) == "map" and bool(yn["done"]), "T3A %s: leaveYard ok" % str(row[0]))
	# 3B: 1-HP last ship entering Boss (relief vs solo + pyrrhic win) and Drydock (service + OVERFEED_CAP).
	var c: Campaign = _reset_cam(50684, "sunward", "vex"); var solo: Dictionary = (c.RUN["fleet"] as Array)[0]; var bn: Dictionary = _nboss(c)
	c.RUN.merge({"fleet": [solo], "flagUid": solo["uid"], "pos": bn["id"], "curNode": bn["id"], "reinf": 0.0}, true); solo["hp"] = 1.0; c._enter_battle_node(bn)
	_check((c.RUN["fleet"] as Array).size() == 2 and not c.can_retreat(), "T3B: 1-HP boss gets relief + no retreat")
	c.B = null; c.RUN.merge({"fleet": [solo], "flagUid": solo["uid"], "reinf": float(c.RUN["sector"])}, true); solo["hp"] = 1.0; c._enter_battle_node(bn)
	_check((c.RUN["fleet"] as Array).size() == 1 and c.B != null, "T3B: spent relief enters boss solo at 1 HP")
	for bu_v: Variant in (c.B["units"] as Array):
		if str((bu_v as Dictionary)["side"]) == "player": (bu_v as Dictionary).merge({"dead": true, "hp": 0.0}, true)
	c.finish_battle("win"); _check(c.RUN != null and (c.RUN["fleet"] as Array).size() == 1 and c.RUN.get("reward") != null, "T3B: pyrrhic boss win spawns flagship")
	c = _reset_cam(50685, "sunward", "vex"); var sd: Dictionary = (c.RUN["fleet"] as Array)[0]; c.RUN.merge({"fleet": [sd], "flagUid": sd["uid"]}, true); c.RUN["map"]["cond"] = null
	var mxd: float = float(c.derive(sd)["maxHp"]); var dn: Dictionary = _n0(c); sd["hp"] = 1.0; _open_dry(c, dn); c.act("repairStop", "service")
	_check(is_equal_approx(float(sd["hp"]), minf(mxd, 1.0 + ceilf((mxd - 1.0) * 0.6))) and str(c.page.get("kind", "")) == "map", "T3B: 1-HP drydock heals 60%")
	sd["hp"] = mxd; c.RUN["storyNext"] = {"overfeed": 0.30}; _open_dry(c, dn); c.act("repairStop", "overfeed")
	_check(is_equal_approx(float((c.RUN["storyNext"] as Dictionary)["overfeed"]), 0.35), "T3B: overfeed clamps 0.35")
	_open_dry(c, dn); var ov: Array = c.screen_acts().filter(func(a: Variant) -> bool: return a is Array and str((a as Array)[0]) == "repairStop" and str((a as Array)[1]) == "overfeed")
	c.act("repairStop", "overfeed"); _check(ov.size() == 1 and int((ov[0] as Array)[2]) == 0 and c.modal_d != null, "T3B: capped overfeed disabled")
	c.act("repairStop", "drill"); _check(str(c.page.get("kind", "")) == "map" and c.modal_d == null, "T3B: drill exits capped drydock")
	# 3C: Abandon Run from Map vs Mid-Battle (saved_battle) vs Sector 3 Finale (#4477) vs Sector 1 victory.
	c = _reset_cam(50686, "sunward", "vex"); c.RUN["stats"]["battles"] = 1.0; c.saveRun(); _abandon_via_title(c)
	_check(c.SAVED_RUN == null and bool((c.page["data"] as Dictionary)["abandoned"]) and int(c.z0((c.META["stats"] as Dictionary).get("losses"))) == 0, "T3C: map abandon clean")
	c = _reset_cam(50687, "sunward", "vex"); var bn0: Dictionary = _n0(c); bn0["type"] = "battle"; c.act("enterNode", str(bn0["id"]))
	var sp: Dictionary = API.Snap.pack({"B": c.B, "run": c.RUN})
	_check(c.save_battle_round({"round": 2, "fp": API.snapshot_fingerprint(), "bytes": sp["bytes"], "size": sp["size"]}) and c.saved_battle != null, "T3C: saved_battle staged")
	_abandon_via_title(c); var ab_txt: String = c.save_text()
	_check(c.SAVED_RUN == null and c.saved_battle == null and bool((c.page["data"] as Dictionary)["abandoned"]), "T3C: mid-battle abandon wipes saved_battle")
	c.load_save_text(ab_txt); c.titleScreen(); _check(not c.screen_acts().any(func(a: Variant) -> bool: return a is Array and str((a as Array)[0]) == "continueRun"), "T3C: abandoned save has no Continue")
	c = _reset_cam(50688, "sunward", "vex"); c.RUN.merge({"sector": 3.0, "map": c.genSector(3)}, true); var b3: Dictionary = _nboss(c)
	c.RUN.merge({"pos": b3["id"], "curNode": b3["id"]}, true); c.rewardFlow({"cfg": {"kind": "boss", "node": b3["id"]}, "kills": 1, "rounds": 3, "lost": [], "xp": []})
	c.act("saveQuit"); c.act("newRunScreen"); _check(c.RUN != null and c.modal_d != null and str(c.modal_d["kind"]) == "victory" and bool((c.modal_d["data"] as Dictionary).get("finale", false)), "T3C: finale refuses abandon (#4477)")
	c.show_modal("abandon", {}, []); c.act("abandonRun"); _check(c.RUN != null and c.modal_d != null and str(c.modal_d["kind"]) == "victory", "T3C: forced abandonRun on finale continues")
	c = _reset_cam(50689, "sunward", "vex"); var v1n: Dictionary = _n0(c); c.RUN.merge({"pos": v1n["id"], "curNode": v1n["id"]}, true)
	c.rewardFlow({"cfg": {"kind": "battle", "node": v1n["id"]}, "kills": 1, "rounds": 2, "lost": [], "xp": []}); _abandon_via_title(c)
	_check(c.SAVED_RUN == null and bool((c.page["data"] as Dictionary)["abandoned"]), "T3C: S1 victory modal can abandon")
	# 3D: Chorus BIO_KILL & FEED_CAP caps, Glasswright CULLET cap + Ark fallback + bad tpl filter.
	c = _reset_cam(50690, "chorus", "matriarch"); c.RUN.merge({"bio": 0.0, "credits": 0.0}, true)
	var ec1: Dictionary = c.factionWinEcon(10.0, {"kills": 12, "lost": []}); c.RUN["relics"] = ["ledger2"]; var ec2: Dictionary = c.factionWinEcon(10.0, {"kills": 12, "lost": []})
	_check(is_equal_approx(float(ec1["bio"]), 50.0) and is_equal_approx(float(ec2["bio"]), 46.0) and is_zero_approx(float(c.RUN["credits"])), "T3D: Chorus BIO_KILL caps 40/36")
	var fapi: API = _make_api(true); fapi.new_battle_scenario({"seed": 50690, "admiral": "matriarch", "fac_player": "chorus", "fleet": ["b_brood"], "fac": "sunward", "enemies": ["warden"], "kind": "battle", "obj": "rout", "shape": "open", "map": "open", "dep": "line", "sector": 1})
	var bu0: Dictionary = fapi.R.caps("player")[0]; bu0["hp"] = float(bu0["maxHp"]) - 80.0; var cap_h: float = float(JSM.jsround(float(bu0["maxHp"]) * float(fapi.R.TB.FEED_CAP)))
	var f1: float = float(fapi.R.chorusRegrow(bu0, 999.0, "Feeds")); var f2: float = float(fapi.R.chorusRegrow(bu0, 999.0, "Feeds")); fapi.R.B["round"] = 2
	_check(is_equal_approx(f1, cap_h) and is_zero_approx(f2) and is_equal_approx(float(fapi.R.chorusRegrow(bu0, 999.0, "Feeds")), cap_h), "T3D: Chorus FEED_CAP R1 cap + R2 reset")
	c = _reset_cam(50691, "glasswrights", "aelith"); c.RUN["credits"] = 0.0
	var g0: Dictionary = c.factionWinEcon(0.0, {"kills": 0, "lost": []}); var g1: Dictionary = c.factionWinEcon(0.0, {"kills": 0, "lost": [{"tpl": "i_song"}, {"tpl": "i_song"}]})
	c.RUN["credits"] = 0.0; var g2: Dictionary = c.factionWinEcon(0.0, {"kills": 0, "lost": [{"tpl": "i_boss"}, {"tpl": "bad_tpl"}]})
	_check(not g0.has("cullet") and is_equal_approx(float(g1["cullet"]), 100.0) and is_equal_approx(float(g2["cullet"]), 20.0), "T3D: Glasswright CULLET cap 100 + Ark 20")
	# 3E: Protocol reroll exhaustion, 0-offer payout, keystone ban, and Sector 3 late-shop/shelf exhaustion.
	c = _reset_cam(50692, "sunward", "vex"); c.RUN["credits"] = 9999.0; c.ensurePatrons(); c.RUN["boonRerolls"] = 0.0
	var c0: float = float(c.boonRerollCost()); c.RUN["boonRerolls"] = 3.0; _check(is_equal_approx(c0, 25.0) and is_equal_approx(float(c.boonRerollCost()), 70.0), "T3E: reroll cost 25+15n")
	var p0: String = str((c.RUN["patrons"] as Array)[0]); var keep: Array = c.boonOfferCan(p0, 0).slice(0, 3); c.RUN["boons"] = []
	for bid: Variant in c.BOONS.keys():
		if not keep.has(bid) and not c.jt((c.BOONS[bid] as Dictionary).get("leg")): (c.RUN["boons"] as Array).append({"id": str(bid), "r": 0})
	_open_boon(c, p0); var cr_pre: float = float(c.RUN["credits"]); c.act("boonReroll", p0 + ":0")
	_check(c.modal_d != null and str(c.modal_d["kind"]) == "boon" and not c.boonRerollOk(p0, 0) and is_equal_approx(float(c.RUN["credits"]), cr_pre), "T3E: exhausted patron refuses reroll")
	var pre_ks: bool = c.boonRerollOk(); c.W["rw"] = {"k": "keystone"}; _check(pre_ks and not c.boonRerollOk(), "T3E: keystone forbids reroll")
	for kid: Variant in keep: (c.RUN["boons"] as Array).append({"id": str(kid), "r": 0})
	c.RUN["credits"] = 10.0; _open_boon(c, p0); _check(is_equal_approx(float(c.RUN["credits"]), 70.0) and c.modal_d == null and str(c.page.get("kind", "")) == "map", "T3E: 0-offer pays +60")
	c.RUN.merge({"sector": 3.0, "map": c.genSector(3), "credits": 9999.0, "relics": c.RELICS.keys()}, true); var y3: Dictionary = _n0(c); _open_yard(c, y3)
	c.RUN["lateCp"] = float((c.TB["LATE_SHOP"] as Dictionary)["cpMax"]); var cp_row: Dictionary = c.lateShopOffers().back(); var cr_cp: float = float(c.RUN["credits"]); c.act("lateBuy", "cp")
	_check((y3["stock"]["late"]["relics"] as Array).is_empty() and not bool(cp_row["ok"]) and bool(cp_row["full"]) and is_equal_approx(float(c.RUN["credits"]), cr_cp), "T3E: empty relicPool + maxed lateCp")
	var mods_n: int = (y3["stock"]["mods"] as Array).size()
	for i: int in range(mods_n): c.act("buyMod", str(i))
	var cr_s: float = float(c.RUN["credits"]); var inv_s: int = (c.RUN["inventory"] as Array).size(); c.act("buyMod", "0")
	_check(mods_n > 0 and (y3["stock"]["sold"] as Array).size() == mods_n and is_equal_approx(float(c.RUN["credits"]), cr_s) and (c.RUN["inventory"] as Array).size() == inv_s, "T3E: sold-out shelf refuses repeat")

func _test_hollow_sun_finale() -> void:
	# T4A: Real Sector 3 campaign finale (storm + replaced planet) cold reload parity in Classic and Alternating + old save parity.
	for row: Array in [[false, "planet", "graveyard", "Hollow Sun"], [true, "storm", "storm", "Hollow Sun, ion storm"]]:
		var alt: bool = bool(row[0]); var raw_map: String = str(row[1]); var exp_map: String = str(row[2]); var exp_place: String = str(row[3])
		var tag: String = "alt" if alt else "classic"
		var c: Campaign = Campaign.new(); _check(c.load_tables() == "", "T4A %s: campaign tables" % tag)
		var inst: API = _make_api(true); inst.set_ai_level("veteran"); inst.round_saves = true
		c.persist_on = false; c.fixed_clock = true; c.battle_mode = "external"
		c.battle_setup = func(run: Dictionary, cfg: Dictionary) -> Variant:
			inst.new_battle(run, cfg); return inst.R.B
		c.META = c.migrateMeta(c.defaultMeta()); c.seed_rng(51030 + int(alt)); c.set_teaching_tips(false)
		c.newRun("vex", "sunward", {}, false)
		c.RUN["sector"] = 3.0; c.RUN["stats"]["battles"] = 10.0; c.RUN["map"] = c.genSector(3); c.RUN["map"]["cond"] = "ion"
		var boss: Dictionary = ((c.RUN["map"]["cols"] as Array).back() as Array)[0]
		boss["map"] = raw_map; boss["shape"] = "ring"; boss["enc"] = "ambush" if alt else "rout"
		c.saveRun(); var saved_txt: String = c.save_text()
		var c2: Campaign = Campaign.new(); _check(c2.load_tables() == "", "T4A %s: reload tables" % tag)
		c2.persist_on = false; c2.fixed_clock = true; c2.battle_mode = "external"; c2.battle_setup = c.battle_setup
		c2.load_save_text(saved_txt); c2.titleScreen(); c2.act("continueRun")
		var boss2: Dictionary = ((c2.RUN["map"]["cols"] as Array).back() as Array)[0]
		_check(str(CampaignView.stop(c2, boss2)["place"]) == exp_place, "T4A %s: old unplayed save preview matches %s" % [tag, exp_place])
		c2.RUN["pos"] = boss2["id"]; c2.RUN["curNode"] = boss2["id"]
		c2.battleScreen({"kind": "boss", "node": boss2["id"], "col": boss2["col"], "fac": c2.RUN["map"]["fac"], "alt": alt})
		var r: Variant = inst.R
		_check(inst.halted == "" and r.B != null and r.B.get("well") != null and str(r.B["map"]["id"]) == "12" and str(r.B["map"]["map"]) == exp_map and MapGen.validate(r), "T4A %s: real S3 finale launches validated well (%s)" % [tag, exp_map])
		if r.B == null: continue
		if inst.can_command(): inst.command()
		_step_twin(inst); _drain_enemy(inst)
		_check(inst.phase == "player", "T4A %s: reached player phase before capture" % tag)
		inst._round_capture(); var snap: Dictionary = inst.take_round_snapshot()
		if snap.is_empty(): _check(false, "T4A %s: snapshot failed: %s" % [tag, inst.round_snap_error]); continue
		var res: Dictionary = _restore_b64(snap, false); var back: API = res["api"]
		_check(str(res["err"]) == "" and _battle_hash(inst) == _battle_hash(back) and _eq(back.R.B["well"], r.B["well"]), "T4A %s: uncached cold reload matches" % tag)
		inst.take_events(); back.take_events(); var parity: bool = true; var steps: int = 0
		while parity and steps < 20 and inst.phase in ["player", "enemy"] and int(r.B["round"]) < 4:
			steps += 1
			if not _eq(_step_twin(inst), _step_twin(back)) or _battle_hash(inst) != _battle_hash(back): parity = false
		_check(parity and steps >= 2 and inst.halted == "" and back.halted == "", "T4A %s: finale reload twins bit-identical (%d steps)" % [tag, steps])
		if alt:
			c2.finish_battle("win", inst.R.B)
			_check(c2.RUN != null and c2.RUN.get("reward") is Dictionary and str((c2.RUN["reward"] as Dictionary).get("stage", "")) == "finale" and c2.modal_d != null and str(c2.modal_d["kind"]) == "victory", "T4A alt: finale win opens victory payoff")
	# T4B: Active/restored in-progress non-well S3 boss battle from older save is left untouched.
	var leg_c: Campaign = Campaign.new(); _check(leg_c.load_tables() == "", "T4B: campaign tables")
	leg_c.persist_on = false; leg_c.fixed_clock = true; leg_c.battle_mode = "external"
	leg_c.battle_restore = func(sb: Dictionary) -> Dictionary:
		var fresh: API = _make_api(true)
		var err: String = fresh.restore_round(Marshalls.base64_to_raw(str(sb["data"])), int(sb["size"]), str(sb["fp"]))
		return {"error": err} if err != "" else {"B": fresh.R.B, "run": fresh.R.RUN}
	leg_c.META = leg_c.migrateMeta(leg_c.defaultMeta()); leg_c.seed_rng(51039); leg_c.newRun("vex", "sunward", {}, false)
	leg_c.RUN["sector"] = 3.0; leg_c.RUN["stats"]["battles"] = 10.0; leg_c.RUN["map"] = leg_c.genSector(3)
	var leg_b3: Dictionary = ((leg_c.RUN["map"]["cols"] as Array).back() as Array)[0]
	leg_c.RUN["curNode"] = leg_b3["id"]; leg_c.saveRun()
	var leg_api: API = _make_api(true); leg_api.round_saves = true
	leg_api.new_battle(leg_c.RUN, {"kind": "boss", "fac": "meridian", "col": 6, "seed": 51039, "obj": "rout", "shape": "open", "map": "station", "arena": "square", "dep": "line", "noStar": true, "campaign": true})
	leg_c.B = leg_api.R.B; leg_api._round_capture(); var leg_snap: Dictionary = leg_api.take_round_snapshot()
	_check(not leg_snap.is_empty() and leg_c.save_battle_round({"round": 1, "fp": str(leg_snap["fp"]), "bytes": leg_snap["bytes"], "size": int(leg_snap["size"])}), "T4B: legacy round save staged")
	leg_c.B = null
	_check(leg_c._resume_saved_battle() and leg_c.B != null and leg_c.B.get("well") == null and str(leg_c.B.get("shape", "")) != "deadstar", "T4B: restored in-progress non-well fight stays untouched")
	# T4C: Live well rings (assist/pinned, pull/blocked/no-same-tick-rim, rim 7 dmg before plating+grown, tidal kill, wing exempt).
	var wapi: API = _make_api(true)
	wapi.new_battle_scenario({"seed": 6, "sector": 3, "admiral": "vex", "fac_player": "sunward", "fleet": ["penitent", "harrow", "warden", "warden"], "fac": "meridian", "enemies": ["h_boss", "h_picket"], "kind": "boss", "obj": "rout", "shape": "deadstar", "map": "graveyard", "arena": "round", "dep": "line"})
	var wr: Variant = wapi.R; wr.B["terrain"].clear(); var well: Dictionary = wr.B["well"]; var wq: int = int(well["q"]); var wrr: int = int(well["r"])
	var ps: Array = wr.caps("player"); var u_r6: Dictionary = ps[0]; var u_r4: Dictionary = ps[1]; var u_r3: Dictionary = ps[2]; var u_blk: Dictionary = ps[3]
	u_r6.merge({"q": float(wq + 6), "r": float(wrr), "facing": 3, "mp": 4.0, "hp": 100.0, "maxHp": 100.0}, true)
	var dq: Array = []
	wr.wellTick(u_r6, dq); _check(bool(u_r6.get("gravAssist", false)) and is_equal_approx(float(u_r6["mp"]), 5.0), "T4C: ring 6 grants +1 MP")
	u_r6["m3Pin"] = wr.B["round"]; u_r6["mp"] = 4.0; wr.wellTick(u_r6, dq)
	_check(not bool(u_r6.get("gravAssist", false)) and is_equal_approx(float(u_r6["mp"]), 4.0), "T4C: pinned ring 6 gets no assist")
	u_r4.merge({"q": float(wq + 4), "r": float(wrr), "facing": 3, "mp": 4.0, "hp": 100.0, "maxHp": 100.0}, true)
	wr.wellTick(u_r4, dq); _check(int(wr.hdist(u_r4, well)) == 3 and is_equal_approx(float(u_r4["hp"]), 100.0), "T4C: ring 4 pulls to 3 with no same-tick damage")
	u_blk.merge({"q": float(wq + 4), "r": float(wrr), "facing": 3, "mp": 4.0, "hp": 100.0, "maxHp": 100.0}, true)
	wr.wellTick(u_blk, dq); _check(int(u_blk["q"]) == wq + 4 and int(u_blk["r"]) == wrr, "T4C: blocked pull stays put")
	u_r3.merge({"q": float(wq - 3), "r": float(wrr), "facing": 0, "mp": 4.0, "hp": 100.0, "maxHp": 100.0, "overfeedHp": 3.0, "tempHp": 2.0}, true)
	wr.wellTick(u_r3, dq)
	_check(int(u_r3["q"]) == wq - 3 and is_zero_approx(float(u_r3["overfeedHp"])) and is_zero_approx(float(u_r3["tempHp"])) and is_equal_approx(float(u_r3["hp"]), 98.0), "T4C: ring 3 deals 7 tidal dmg through plating+grown with no pull")
	u_r3["hp"] = 5.0; dq.clear(); var k_res: Variant = wr.wellTick(u_r3, dq)
	_check(str(k_res) == "dead" and str(u_r3.get("killCause", "")) == "tidal", "T4C: lethal rim tick sets killCause tidal")
	var wing: Dictionary = wr.makeWing(u_r6, {"q": float(wq), "r": float(wrr + 3)}, "fighter")
	wing["hp"] = 20.0; wing["mp"] = 5.0; wr.wellTick(wing, dq)
	_check(is_equal_approx(float(wing["hp"]), 20.0) and is_equal_approx(float(wing["mp"]), 5.0) and int(wing["r"]) == wrr + 3, "T4C: wings exempt from well")
	# T4D: Seed-6 2-hex interactive deployment guard end-to-end through BattleAPI.
	var s6_api: API = _make_api(true); s6_api.interactive_deployment = true
	var s6_r: Variant = s6_api.R; s6_r.UID = 1; s6_r.rng.rnd_seed(6); s6_r.AI_LEVEL = "veteran"
	var s6_run: Dictionary = {"admiral": "vex", "fac": "sunward", "credits": 0, "cpCap": 40, "sector": 3, "relics": [], "inventory": [], "fleet": [], "boons": [], "patrons": [], "stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0}, "fallen": [], "lineage": {"id": "vex", "picks": ["vex:B:0:0"], "capstone": null}}
	s6_r.RUN = s6_run; (s6_run["fleet"] as Array).append(s6_r.newShip("ascendant", false)); s6_run["flagUid"] = str((s6_run["fleet"][0] as Dictionary)["uid"])
	s6_api.new_battle(s6_run, {"kind": "boss", "fac": "meridian", "col": 3, "seed": 6, "obj": "rout", "shape": "deadstar", "map": "graveyard", "arena": "round", "dep": "line", "finaleWell": true, "enemies": [{"tpl": "h_boss"}, {"tpl": "h_picket"}]})
	var asc: Dictionary = s6_api.R.caps("player")[0]
	_check(s6_api.phase == "deployment" and s6_api.pick_skill_target(str(asc["id"])) and not s6_api.pick_skill_hex(5, 8) and s6_api.phase == "deployment", "T4D: seed 6 rejects (-5,-3) pull bow")
	var st_v: Dictionary = s6_api.view().get("skill_target", {})
	var safe_list: Array = (st_v.get("hexes", []) as Array).filter(func(h: Dictionary) -> bool: return bool(h["open"]))
	_check(not safe_list.is_empty() and s6_api.pick_skill_hex(int((safe_list[0] as Dictionary)["q"]), int((safe_list[0] as Dictionary)["r"])) and s6_api.phase == "player" and s6_api.R.hdist(asc, s6_api.R.B["well"]) > s6_api.R.WELL_PULL and MapGen.validate(s6_api.R), "T4D: seed 6 safe pick finishes outside pull")

func _run() -> void:
	var t0: int = Time.get_ticks_msec(); var orph0: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_test_daybreak_modes(); _test_full_p3_env_reload(); _test_campaign_edges(); _test_hollow_sun_finale()
	var orph1: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)); _check(orph1 <= orph0, "zero orphan nodes leaked (%d -> %d)" % [orph0, orph1])
	print("pt11_edge_stress_test: %s (%d passed, %d failed, %.2f s)" % ["PASS" if _fails == 0 else "FAIL", _passed, _fails, float(Time.get_ticks_msec() - t0) / 1000.0]); quit(0 if _fails == 0 else 1)
