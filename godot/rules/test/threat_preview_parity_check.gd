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
	_check_two_hex_bow_storm()
	_check_chaser_ui_info()
	_check_preview_fire_at()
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
