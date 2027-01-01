extends SceneTree
# Issue 4617: one act makes one sound, in the right voice.
#   1  a repair ability (Rapid regrowth, Spare frame link) is heard once, on the hull it mends. One with no repair to show
#      keeps its own sound, and two ships' repairs in one batch are two sounds
#   2  the last answer before an Admiral's Command has only the Command's call, by button or number key. A role answer still
#      clicks once, and an answer the rules refuse is silent
#   3  with no effects running, a ship that goes dark vents once in its own faction's sound, for all six factions
# The real battle.gd, rules and sound table. Items 1 and 2 count what the battle asks for, before the mixer's gaps can hide a
# double. Item 3 reads the clip that starts.
# Run: godot --headless --path godot --script res://scenes/battle/test/audio_slice5_p2_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Hud := preload("res://ui/battle/hud.gd")
const Sfx := preload("res://audio/sfx.gd")
const SV := preload("res://render/ship_view.gd")
const PlayLog := preload("res://scenes/battle/play_log.gd")
const FactionIds := preload("res://rules/faction_ids.gd")
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const SECTIONS := 4


class Heard extends Sfx:
	var battle: Bare
	var asked: Array[Dictionary] = []

	func play(cue: String, o := {}) -> void:
		asked.append({"cue": cue, "pos": o.get("pos"), "ms": battle.clock_ms, "variant": str(o.get("variant", "")), "gain": float(o.get("gain", 1.0)), "gap_key": str(o.get("gap_key", "")), "rate": float(o.get("rate", 1.0))})


# The real battle with no board, effects or picture waits. Its clock counts the waits it was asked for.
class Bare extends Battle:
	var clock_ms := 0.0

	func _ready() -> void:
		set_process(false)

	func _refresh_ui() -> void:
		pass

	func _overlay() -> void:
		pass

	func _clear_overlay() -> void:
		pass

	func _frame_planning() -> void:
		pass

	func _save_opts() -> void:
		pass   # the real save writes the player's profile

	func _flash(_p: Vector3, _size: float, _col: Color, _dur := 0.35, _delay := 0.0, _light := true) -> void:
		pass

	func _sync(view: Dictionary) -> void:
		V = view
		_index_view()

	func _play_fire(_e: Dictionary, _grp: Array) -> void:
		pass   # a Command's volley has its own checks

	func wait(ms: float, _skippable_cut := false) -> void:
		clock_ms += ms * speed
		await get_tree().process_frame


class Host extends Node3D:
	func option(_key: String, fallback: Variant = null) -> Variant:
		return fallback


var failures := 0
var finished := 0


func _init() -> void:
	GUARD.arm(self, "audio_slice5_p2_check", 170.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		failures += 1


func _run() -> void:
	var b := _bare()
	await _repairs(b)
	await _answers(b)
	b.sfx.free()
	b.get_parent().free()
	await _dark_ships()
	await _passive_pd_intercepts()
	_check(finished == SECTIONS, "every section ran to its end (%d of %d)" % [finished, SECTIONS])
	print("audio_slice5_p2_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures else 0)


func _bare() -> Bare:
	var host := Host.new()
	root.add_child(host)
	var b := Bare.new()
	b.api = API.new()
	var err: String = b.api.load_rules()
	_check(err == "", "the rules load %s" % err)
	b.api.structured_events = true
	b.TBL = b._api_tables()
	b.PACE = b.TBL["PACE"]
	b.danger_on = false
	b.hud = Hud.new()
	b.sfx = Heard.new()
	b.sfx.battle = b
	b.board = Battle.Board.new()
	b.cam = Battle.CamRig.new()
	for part: Node in [b.hud, b.board, b.cam]:
		b.add_child(part)
	host.add_child(b)
	b.opening = true   # skips only the camera glide
	return b


# A new fight on the same battle, at its first ship, with a hull in view for every ship.
func _deal(b: Bare, scenario: String) -> void:
	b.api.new_battle_scenario(scenario)
	b.api.R.B["terrain"].clear()
	b.api.take_events()   # the battle's own start is over
	b._sync(b.api.view())
	for old in b.views.values():
		old.free()
	b.views.clear()
	for u: Dictionary in b.V["units"]:
		b.disp[u["id"]] = {"hp": float(u["hp"]), "shp": float(b._z0(u.get("shp")))}   # a shield shown empty would be heard coming back
		if not u["squadron"]:
			b.views[u["id"]] = _hull(b, Vector3(b.views.size() * 20.0, 0, 0))
	b.plog = PlayLog.new()
	b.sel = ""
	b.up_idx = -1
	b.busy = false
	b._hand_over()
	b.handed_t = -1.0
	b.sfx.asked.clear()


func _hull(b: Node, at: Vector3, length := 12.0) -> Battle.ShipView:
	var sv := SV.new()
	b.add_child(sv)
	sv.set_process(false)
	sv.position = at
	sv.L = length
	sv._ring()
	sv.hull = Node3D.new()
	sv.add_child(sv.hull)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	mesh.material_override = StandardMaterial3D.new()
	sv.hull.add_child(mesh)
	sv.meshes = [mesh]
	sv._remember_live_hull()
	return sv


func _settle(b: Battle) -> void:
	var limit := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < limit and (b.busy or b.thinking or b._threat_busy or not b.batches.is_empty() or not b._threat_inputs.is_empty()):
		await process_frame


# ---------------------------------------------------------------- 1

func _repairs(b: Bare) -> void:
	for ab: String in ["regrow", "reclaim"]:
		var id := _hurt(b, ab)
		b._on_action("ability", null)
		await _settle(b)
		_check(float(b.api.unit(id)["hp"]) > 10.0, "%s mends its own ship" % ab)
		_one_repair(b, [id], "%s on its own hull" % ab)
	# Spare frame link on another ship: the sound is at the ship it mends
	var caster := _hurt(b, "reclaim")
	var other: Dictionary = b.api.R.caps("player").filter(func(u): return u["id"] != caster)[0]
	b.api.unit(caster)["hp"] = b.api.unit(caster)["maxHp"]
	other["q"] = int(b.api.unit(caster)["q"]) + 1
	other["r"] = int(b.api.unit(caster)["r"])
	other["hp"] = 5.0
	b._sync(b.api.view())
	b.api.version += 1
	b._on_action("ability", null)
	await _settle(b)
	_check(float(other["hp"]) > 5.0, "reclaim mends the other ship")
	_one_repair(b, [str(other["id"])], "reclaim on another hull")
	# batches as the enemy's turn sends them
	var ids: Array = b.views.keys().slice(0, 2)
	var use_a := {"t": "ability", "unit": ids[0], "ab": "regrow"}
	var use_b := {"t": "ability", "unit": ids[1], "ab": "regrow"}
	var mend_a := {"t": "heal", "unit": ids[0], "amount": 6.0, "source": "regrow", "hp": 16.0}
	var mend_b := {"t": "heal", "unit": ids[1], "amount": 6.0, "source": "regrow", "hp": 16.0}
	await _batch(b, [use_a, mend_a, use_b, mend_b])
	_one_repair(b, ids, "two ships' repairs in one batch")
	await _batch(b, [use_a, use_b, mend_b])
	_one_repair(b, ids, "a repair with no mend of its own, before one that has it")
	await _batch(b, [use_a, mend_a.merged({"amount": 0.0}, true)])
	_one_repair(b, [ids[0]], "a repair that mends nothing")
	await _batch(b, [use_a, mend_b.merged({"unit": "nobody"}, true)])
	_one_repair(b, [ids[0]], "a repair of a ship that is not in view")
	await _bare_repairs(b)
	finished += 1


# The ship that is up, badly hurt and alone in it, with `ab` ready.
func _hurt(b: Bare, ab: String) -> String:
	_deal(b, "s1")
	var u: Dictionary = b.api.unit(b.sel)
	u["ab"] = ab
	u["abCd"] = 0
	u["hp"] = 10.0
	b._sync(b.api.view())
	b.api.version += 1   # the ship was changed behind the rules' back
	return b.sel


func _batch(b: Bare, events: Array) -> void:
	b.sfx.asked.clear()
	await b._play_batch({"events": events, "view": b.V})


# One repair sound at each of these ships, in this order, and nothing else.
func _one_repair(b: Bare, ids: Array, what: String) -> void:
	var got: Array = b.sfx.asked.filter(func(x): return x["cue"] in ["shd_raise", "hull_mend"])
	var clicks: Array = b.sfx.asked.filter(func(x): return x["cue"] == "ui_click")
	var at := got.map(func(x): return x["pos"])
	var want := ids.map(func(id): return b._pos(id))
	_check(at == want and got.all(func(x): return x["cue"] == "shd_raise") and clicks.is_empty(), "%s: %d repair sound%s (heard %s)" % [what, ids.size(), "" if ids.size() == 1 else "s",
		str(got.map(func(x): return "%s at %d ms" % [str(x["pos"]), int(x["ms"])]))])

func _setup_bare(b: Bare, specs: Array) -> void:
	for old in b.views.values(): old.free()
	b.views.clear(); b.disp.clear(); var units: Array = []
	for i in specs.size():
		var sp: Dictionary = specs[i]; var id := str(sp["id"])
		var u: Dictionary = {"id": id, "name": id, "fac": str(sp["fac"]), "side": str(sp.get("side", "player")), "cls": "Cruiser", "size": 0.8, "squadron": false, "flagship": false, "dead": false, "fled": false, "q": i, "r": 0, "facing": 0, "hp": float(sp.get("hp", 10.0)), "maxHp": 40.0, "sh": [0, 0, 0, 0], "shMax": sp["shMax"] if sp.get("shMax") is int or sp.get("shMax") is float else 0, "shp": float(sp.get("shp", 0.0)), "shieldOff": false}
		units.append(u); b.disp[id] = {"hp": float(u["hp"]), "shp": float(u["shp"]), "sh": [0, 0, 0, 0]}
		if not bool(sp.get("hidden", false)): b.views[id] = _hull(b, Vector3((i + 1) * 20.0, 0.0, 0.0))
	b._sync({"round": 1, "units": units})
	for sp: Dictionary in specs:
		if not sp.has("shMax"): (b.VU[str(sp["id"])] as Dictionary).erase("shMax")
		elif not (sp["shMax"] is int or sp["shMax"] is float): b.VU[str(sp["id"])]["shMax"] = sp["shMax"]

func _expect_mends(b: Bare, want: Array, what: String) -> void:
	var got: Array = b.sfx.asked.filter(func(x: Dictionary) -> bool: return x["cue"] in ["hull_mend", "shd_raise"])
	var ok: bool = got.size() == want.size() and b.sfx.asked.filter(func(x: Dictionary) -> bool: return x["cue"] == "ui_click").is_empty()
	for i in mini(got.size(), want.size()):
		var g: Dictionary = got[i]; var w: Array = want[i]
		ok = ok and str(g["cue"]) == str(w[0]) and g["pos"] == b._pos(str(w[1])) and str(g["variant"]) == str(w[2]) and is_equal_approx(float(g["gain"]), float(w[3])) and str(g["gap_key"]) == str(w[4])
	_check(ok, "%s (heard %s)" % [what, str(got)])

func _bare_repairs(b: Bare) -> void:
	var roster: Array = [{"id": "c0", "fac": "chorus", "side": "player", "shMax": 0}, {"id": "c1", "fac": "chorus", "side": "player", "shMax": 0}, {"id": "c2", "fac": "chorus", "side": "player", "shMax": 0}, {"id": "c3", "fac": "chorus", "side": "player", "shMax": 0}, {"id": "e0", "fac": "eclipse", "side": "enemy", "shMax": 0.0}, {"id": "e1", "fac": "eclipse", "side": "enemy", "shMax": 0.0}, {"id": "e2", "fac": "eclipse", "side": "enemy", "shMax": 0.0}, {"id": "e3", "fac": "eclipse", "side": "enemy", "shMax": 0.0}, {"id": "off", "fac": "chorus", "side": "player", "shMax": 0, "hidden": true}]
	var hl := func(id: String, amt: float, src: String, hp := 14.0) -> Dictionary: return {"t": "heal", "unit": id, "amount": amt, "source": src, "hp": hp}
	for grp: Array in [[["c0", "c1", "c2", "c3"], "spore_regen", "chorus", 14.0], [["e0", "e1", "e2", "e3"], "eclipse_regen", "eclipse", 15.0]]:
		_setup_bare(b, roster); var gids: Array = grp[0]
		await _batch(b, gids.map(func(id: String) -> Dictionary: return hl.call(id, 4.0, str(grp[1]), float(grp[3]))))
		_expect_mends(b, [["hull_mend", str(gids[0]), str(grp[2]), 0.25, "turn_mend"]], "5293 four %s %s -> one quiet hull_mend" % [str(grp[2]), str(grp[1])])
		_check(gids.all(func(id: String) -> bool: return is_equal_approx(float(b.disp[id]["hp"]), float(grp[3]))), "5293 all four %s displayed HP updated" % str(grp[2]))
	_setup_bare(b, roster)
	for row: Array in [[[hl.call("c1", 4.0, "spore_regen"), hl.call("e1", 4.0, "eclipse_regen")], [["hull_mend", "c1", "chorus", 0.25, "turn_mend"]], "mixed order"],
			[[hl.call("e1", 4.0, "eclipse_regen"), hl.call("c1", 4.0, "spore_regen")], [["hull_mend", "e1", "eclipse", 0.25, "turn_mend"]], "reversed new batch reset"],
			[[hl.call("off", 4.0, "spore_regen"), hl.call("c0", 0.0, "spore_regen"), hl.call("c2", 4.0, "spore_regen")], [["hull_mend", "c2", "chorus", 0.25, "turn_mend"]], "off-view and zero first"],
			[[hl.call("e2", 3.0, "khepra_rider"), hl.call("c2", 3.0, "m3_repay"), hl.call("c3", 3.0, "m3_regrow"), hl.call("e3", 3.0, "hull_regen"), hl.call("c0", 3.0, "damcon")], [["hull_mend", "e2", "eclipse", 0.25, "turn_mend"]], "stacked Khepra/M3"],
			[[hl.call("off", 4.0, "spore_regen"), hl.call("c0", 0.0, "spore_regen")], [], "no valid repairs"]]:
		await _batch(b, row[0] as Array); _expect_mends(b, row[1] as Array, "5293 passive %s" % str(row[2]))
	for src: String in ["regrow", "ram_heal", "maw_feed", "feast"]:
		await _batch(b, [hl.call("c0", 6.0, src, 16.0)])
		_expect_mends(b, [["hull_mend", "c0", "chorus", 0.45, "c0"]], "5293 deliberate %s" % src)
	await _batch(b, [{"t": "ability", "unit": "c0", "ab": "reclaim"}, hl.call("c1", 6.0, "reclaim", 16.0), hl.call("c2", 6.0, "reclaim", 16.0)])
	_expect_mends(b, [["hull_mend", "c1", "chorus", 0.45, "c1"], ["hull_mend", "c2", "chorus", 0.45, "c2"]], "5293 two reclaim links, quiet full caster")
	await _batch(b, [hl.call("c0", 4.0, "spore_regen"), hl.call("c0", 6.0, "regrow", 20.0)])
	_expect_mends(b, [["hull_mend", "c0", "chorus", 0.25, "turn_mend"], ["hull_mend", "c0", "chorus", 0.45, "c0"]], "5293 passive plus active on one ship")
	for evs: Array in [[{"t": "ability", "unit": "c0", "ab": "regrow"}], [{"t": "ability", "unit": "c0", "ab": "reclaim"}, hl.call("c0", 0.0, "reclaim")], [{"t": "ability", "unit": "e0", "ab": "repair"}, hl.call("off", 6.0, "repair")]]:
		await _batch(b, evs); _expect_mends(b, [], "5293 bare ability without visible positive heal is silent")
	await _batch(b, [{"t": "death_save", "unit": "e0", "kind": "reanimate", "hp": 10.0}])
	_expect_mends(b, [["hull_mend", "e0", "eclipse", 0.45, "e0"]], "5293 standalone positive reanimate")
	await _batch(b, [{"t": "death_save", "unit": "e0", "kind": "reanimate", "hp": 0.0}])
	_expect_mends(b, [], "5293 zero-hp reanimate is silent")
	await _batch(b, [{"t": "risen", "unit": "e0", "q": 0, "r": 0}, {"t": "death_save", "unit": "e0", "kind": "reanimate", "hp": 10.0}, {"t": "death_save", "unit": "e1", "kind": "reanimate", "hp": 10.0}])
	_expect_mends(b, [["hull_mend", "e1", "eclipse", 0.45, "e1"]], "5293 risen suppresses paired save, preserves other unit")
	_check(b.sfx.asked.any(func(x: Dictionary) -> bool: return x["cue"] == "phase") and b.sfx.asked.any(func(x: Dictionary) -> bool: return x["cue"] == "arrive_jump"), "5293 risen keeps phase and arrive_jump")
	for dk: String in ["last_stand", "phylactery", "fold_miss"]:
		await _batch(b, [{"t": "death_save", "unit": "e0", "kind": dk, "hp": 1.0}])
		_expect_mends(b, [] if dk == "fold_miss" else [["shd_raise", "e0", "", 0.60, ""]], "5293 preserve %s" % dk)
		if dk == "fold_miss": _check(b.sfx.asked.any(func(x: Dictionary) -> bool: return x["cue"] == "phase" and is_equal_approx(float(x["gain"]), 0.70)), "5293 fold_miss keeps phase")
	for sc: Array in [[0.0, 1.0, [["shd_raise", "s0", "", 0.55, ""]], "empty to 1"], [1.0, 4.0, [], "top-up"], [0.0, 0.5, [], "sub-point"]]:
		_setup_bare(b, [{"id": "s0", "fac": "sunward", "shMax": 20, "shp": float(sc[0])}])
		var va: Dictionary = {"round": 1, "units": [(b.V["units"][0] as Dictionary).merged({"shp": float(sc[1])}, true)]}
		b.sfx.asked.clear(); await b._play_batch({"events": [{"t": "shield_regen", "unit": "s0", "amount": float(sc[1]) - float(sc[0]), "shp": float(sc[1])}], "view": va})
		_expect_mends(b, sc[2] as Array, "5293 shield_regen %s" % str(sc[3]))
	var edge: Array = [{"id": "no_cap", "fac": "chorus"}, {"id": "null_cap", "fac": "chorus", "shMax": null}, {"id": "bool_cap", "fac": "eclipse", "shMax": false}, {"id": "str_cap", "fac": "eclipse", "shMax": "0"}, {"id": "dr_c", "fac": "chorus", "shMax": 20, "shp": 0.0}, {"id": "dr_e", "fac": "eclipse", "shMax": 20, "shp": 0.0}, {"id": "sun0", "fac": "sunward", "shMax": 0}, {"id": "mer0", "fac": "meridian", "shMax": 0}, {"id": "hb0", "fac": "hullbreakers", "shMax": 0}, {"id": "gw0", "fac": "glasswrights", "shMax": 0}, {"id": "dl_i", "fac": "deathless", "shMax": 0}, {"id": "dl_f", "fac": "deathless", "shMax": 0.0}]
	_setup_bare(b, edge)
	for sp: Dictionary in edge:
		var uid := str(sp["id"]); await _batch(b, [hl.call(uid, 4.0, "spore_regen")])
		_expect_mends(b, [["hull_mend", uid, "eclipse", 0.25, "turn_mend"]] if uid.begins_with("dl_") else [["shd_raise", uid, "", 0.45, ""]], "5293 edge %s" % uid)


# ---------------------------------------------------------------- 2

func _answers(b: Bare) -> void:
	for ans: String in ["yes", "no"]:
		for by_key: bool in [false, true]:
			_deal(b, "t7a_debtdue")
			b._on_action("command", null)
			b._on_action("command", null)
			await _settle(b)
			var open: Dictionary = b.api.ask()
			_check(open.get("then") == "command" and _presses(b) == ["ui_click", "ui_click"], "Command arms and opens its question with a click each (%s)" % [_presses(b)])
			b.sfx.asked.clear()
			if by_key:
				b._sync(b.api.view())
				b._sync_ask()
				b._on_key(KEY_1 if ans == "yes" else KEY_2)
			else:
				b._on_action("ask", ans)
			await _settle(b)
			_check(b.api.ask().is_empty() and not b.api.can_command(), "%s gives the Command" % ans)
			_check(_presses(b) == ["ui_command_issue"], "the last answer, %s by %s, has only the Command's call (%s)" % [ans, "key" if by_key else "button", _presses(b)])
	_deal(b, "t529_roles_strike")
	b._open_roles()
	await _settle(b)
	_check(b.api.ask().get("kind") == "role", "the role question opens")
	b.sfx.asked.clear()
	b._on_action("ask", "no such role")
	await _settle(b)
	_check(_presses(b).is_empty() and b.api.ask().get("kind") == "role", "an answer the rules refuse is silent (%s)" % [_presses(b)])
	for role: String in ["screen", "mend"]:
		b.sfx.asked.clear()
		b._on_action("ask", role)
		await _settle(b)
		_check(_presses(b) == ["ui_click"], "a role answer clicks once (%s)" % [_presses(b)])
	_check(b.api.ask().is_empty() and b.api.can_command(), "the last role answer gives no Command")
	finished += 1


func _presses(b: Bare) -> Array:
	return b.sfx.asked.map(func(x): return x["cue"]).filter(func(c): return c in ["ui_click", "ui_command_issue", "ui_confirm"])


# ---------------------------------------------------------------- 3

func _dark_ships() -> void:
	var b := Bare.new()
	root.add_child(b)
	b.V = {"round": 1, "units": []}
	b.hud = Hud.new()
	b.sfx = Sfx.new()
	b.add_child(b.hud)
	b.add_child(b.sfx)
	var heard: Array[Array] = []
	b.sfx.cue_started.connect(func(cue: String, o: Dictionary) -> void: heard.append([cue, str(o.get("variant", ""))]))
	var api := API.new()
	_check(api.load_rules() == "", "the faction list loads")
	b.PACE = api.R.TB.PACE
	var factions: Array = api.R.TB.FACTIONS.keys()
	_check(factions.size() == 6, "six factions (%s)" % str(factions))
	for fac: String in factions:
		var stem := FactionIds.stem(fac)
		for cause: String in ["dark", "hulk"]:
			var id := "%s %s" % [fac, cause]
			b.views[id] = _hull(b, Vector3.ZERO)
			b.VU[id] = {"id": id, "name": id, "side": "enemy", "fac": fac, "cls": "Cruiser", "size": 0.8, "squadron": false,
				"flagship": false, "hp": 10.0, "maxHp": 100.0, "dead": false}
			b.sfx.stop_all()
			heard.clear()
			b._start_death({"unit": id, "cause": cause}, {}, true)
			var row: Dictionary = b.sfx.cues["hulk_vent"]["variants"].get(stem, {})
			var voices: Array = b.sfx.by_cue.get("hulk_vent", [])
			var streams: Array = voices[0]["players"].map(func(p): return p.stream) if voices.size() == 1 else []
			var own: bool = not row.is_empty() and row["layers"].all(func(l): return streams.any(func(st): return st in b.sfx.clips.get(l["s"], [])))
			_check(heard == [["hulk_vent", stem]] and own, "%s (%s) vents once in its own sound, with no blast (%s, own clip %s)" % [fac, cause, str(heard), own])
			await create_timer(0.05).timeout   # past the cue's own 0.04 s gap
	b._gen += 1
	b.sfx.stop_all()
	b.free()
	await process_frame
	finished += 1


# ---------------------------------------------------------------- 4 (Issues 5329/5336: 6-faction passive escort PD)

func _passive_pd_intercepts() -> void:
	var b := Bare.new()
	root.add_child(b)
	b.V = {"round": 1, "units": []}
	b.hud = Hud.new()
	b.sfx = Sfx.new()
	b.add_child(b.hud)
	b.add_child(b.sfx)
	var fx := FX.new()
	b.add_child(fx)
	b.gfx = fx
	fx.manual = true
	fx.setup({"quality": "low"})
	fx.torpedo_shot_down.connect(b._on_torpedo_shot_down)
	fx.pd_intercept_fired.connect(b._on_pd_intercept_fired)
	var heard: Array[Dictionary] = []
	b.sfx.cue_started.connect(func(cue: String, o: Dictionary) -> void:
		var streams: Array = []
		var voices: Array = b.sfx.by_cue.get(cue, [])
		if not voices.is_empty():
			var last_v: Dictionary = voices[voices.size() - 1]
			for p in (last_v["players"] as Array):
				streams.append(p.stream)
		heard.append({"cue": cue, "gap_key": str(o.get("gap_key", "")), "variant": str(o.get("variant", "")),
			"pos": o.get("pos"), "t": fx.now, "streams": streams}))
	var add_ship := func(id: String, fac: String, at: Vector3, hp := 40.0, dead_vu := false, dead_fx := false, in_vu := true, fled_vu := false, vu_fac := "") -> void:
		var sv := _hull(b, at, 14.0)
		var box := BoxMesh.new()
		box.size = Vector3(14.0, 2.5, 4.2)
		(sv.meshes[0] as MeshInstance3D).mesh = box
		b.views[id] = sv
		if in_vu:
			var rec_fac: String = fac if vu_fac == "" else ("" if vu_fac == "__EMPTY__" else vu_fac)
			b.VU[id] = {"id": id, "name": id, "side": "enemy" if id == "raider" else "player", "fac": rec_fac,
				"cls": "Frigate", "size": 0.7, "squadron": false, "flagship": false, "hp": hp, "maxHp": 40.0,
				"dead": dead_vu, "fled": fled_vu}
		var info := {"cls": "Frigate", "size": 0.7, "meshes": sv.meshes, "shielded": false}
		if in_vu:
			info["faction"] = fac
		fx.add_ship(id, sv, info)
		if dead_fx:
			fx.ship(id).dead = true
	add_ship.call("raider", "hullbreakers", Vector3(-70.0, 0.0, 0.0))
	add_ship.call("target", "sunward", Vector3(70.0, 0.0, 0.0))
	add_ship.call("sun1", "sunward", Vector3(35.0, 0.0, 22.0))
	add_ship.call("sun2", "sunward", Vector3(35.0, 0.0, -22.0))
	add_ship.call("merid", "meridian", Vector3(35.0, 0.0, 44.0))
	add_ship.call("ash1", "hullbreakers", Vector3(45.0, 0.0, 22.0))
	add_ship.call("cho1", "chorus", Vector3(45.0, 0.0, -22.0))
	add_ship.call("gla1", "glasswrights", Vector3(25.0, 0.0, 22.0))
	add_ship.call("ecl1", "eclipse", Vector3(25.0, 0.0, -22.0))
	add_ship.call("ecl_stem", "eclipse", Vector3(25.0, 0.0, 44.0), 40.0, false, false, true, false, "deathless")
	add_ship.call("dead_fx", "sunward", Vector3(35.0, 0.0, -44.0), 0.0, true, true)
	add_ship.call("dead_vu", "meridian", Vector3(35.0, 0.0, -66.0), 0.0, true, false)
	add_ship.call("fled_vu", "chorus", Vector3(45.0, 0.0, -44.0), 40.0, false, false, true, true)
	add_ship.call("zero_hp", "eclipse", Vector3(25.0, 0.0, -44.0), 0.0, false, false, true, false)
	add_ship.call("no_fac", "sunward", Vector3(45.0, 0.0, 44.0), 40.0, false, false, true, false, "__EMPTY__")
	add_ship.call("ghost", "sunward", Vector3(35.0, 0.0, 66.0), 40.0, false, false, false)

	var run_volley := func(kind: String, wid: String, shots: Array, pd_by_shot: Dictionary, pd := 0, full_puffs := false) -> Dictionary:
		b._gen += 1
		b._audio_gen += 1
		b.sfx.stop_all()
		heard.clear()
		fx._later.clear()
		fx.dstate["proj"] = []
		fx.dstate["pd_puff_ends"] = []
		if full_puffs:
			var ends: Array = []
			for _k in WEAP.PD_PUFF_CAP:
				ends.append(fx.now + 10.0)
			fx.dstate["pd_puff_ends"] = ends
		var r: Dictionary = fx.volley("raider", kind, "target", {
			"weapon_id": wid, "shots": shots, "hits": [], "quad": 0, "pd": pd, "pd_by_shot": pd_by_shot,
		})
		var stop_t: float = fx.now + maxf(float(r.get("done", 0.0)), 1.2) + 0.25
		while fx.now < stop_t:
			fx.step(0.05)
		return {
			"pd": heard.filter(func(x: Dictionary) -> bool: return str(x["cue"]) == "pd_spark_release"),
			"intercepts": heard.filter(func(x: Dictionary) -> bool: return str(x["cue"]) == "evt_torp_intercept"),
		}

	# All 6 factions (plus legacy stem in VU): 1 defender across 2 intercepted rocket shots plays 1 faction-routed
	# pd_spark_release at/before evt_torp_intercept using exclusively that faction's clip set.
	var faction_cases: Array = [
		["sun1", "sunward", "voidsworn", "wep_sunward_pd"],
		["merid", "meridian", "hegemony", "pd_release_directorate_2c"],
		["ash1", "hullbreakers", "corsair", "pd_release_hullbreaker_2c"],
		["cho1", "chorus", "chorus", "pd_release_chorus_2c"],
		["gla1", "glasswrights", "ithar", "pd_release_glasswright_2c"],
		["ecl1", "eclipse", "deathless", "pd_release_eclipse_2c"],
		["ecl_stem", "deathless", "deathless", "pd_release_eclipse_2c"],
	]
	for spec_v in faction_cases:
		var spec: Array = spec_v
		var def_id: String = str(spec[0])
		var fac: String = str(spec[1])
		var stem: String = str(spec[2])
		var clip_set: String = str(spec[3])
		var rf: Dictionary = run_volley.call("torp", "htorp", [false, false], {0: def_id, 1: def_id}, 2)
		var pdf: Array = rf["pd"]
		var intf: Array = rf["intercepts"]
		var streams_f: Array = (pdf[0] as Dictionary).get("streams", []) if pdf.size() == 1 else []
		var expected_takes: Array = b.sfx.clips.get(clip_set, [])
		_check(pdf.size() == 1 and str(pdf[0]["gap_key"]) == def_id and str(pdf[0]["variant"]) == stem
			and (pdf[0]["pos"] as Vector3).is_finite() and streams_f.size() == 1 and expected_takes.has(streams_f[0])
			and not intf.is_empty() and float(pdf[0]["t"]) <= float(intf[0]["t"]),
			"5336 %s defender (%s) plays 1 %s pd_spark_release from %s at/before evt_torp_intercept (pd=%d, int=%d)" % [
				fac, def_id, stem, clip_set, pdf.size(), intf.size()])

	# 2-defender intercepts: same-faction (Sunward x2) and cross-faction (Meridian + Eclipse) play 2 distinct releases.
	var r2: Dictionary = run_volley.call("torp", "htorp", [false, false], {0: "sun1", 1: "sun2"}, 2)
	var pd2: Array = r2["pd"]
	var keys2: Array = pd2.map(func(x: Dictionary) -> String: return str(x["gap_key"]))
	keys2.sort()
	_check(pd2.size() == 2 and keys2 == ["sun1", "sun2"] and not (r2["intercepts"] as Array).is_empty(),
		"5329 2 Sunward defenders play 2 distinct pd_spark_release cues (%s)" % str(keys2))

	var r2m: Dictionary = run_volley.call("torp", "htorp", [false, false], {0: "merid", 1: "ecl1"}, 2)
	var pd2m: Array = r2m["pd"]
	var by_key: Dictionary = {}
	for ev in pd2m:
		by_key[str((ev as Dictionary)["gap_key"])] = ev
	var mer_ev: Dictionary = by_key.get("merid", {})
	var ecl_ev: Dictionary = by_key.get("ecl1", {})
	var mer_st: Array = mer_ev.get("streams", [])
	var ecl_st: Array = ecl_ev.get("streams", [])
	_check(pd2m.size() == 2 and str(mer_ev.get("variant", "")) == "hegemony" and str(ecl_ev.get("variant", "")) == "deathless"
		and mer_st.size() == 1 and (b.sfx.clips.get("pd_release_directorate_2c", []) as Array).has(mer_st[0])
		and ecl_st.size() == 1 and (b.sfx.clips.get("pd_release_eclipse_2c", []) as Array).has(ecl_st[0])
		and not (r2m["intercepts"] as Array).is_empty(),
		"5336 2 mixed-faction defenders (merid + ecl1) play 2 distinct faction-routed pd_spark_release cues")

	# Screen-only / empty-ID stops: 0 releases, intact endpoint.
	var r3a: Dictionary = run_volley.call("torp", "htorp", [false], {}, 1)
	var r3b: Dictionary = run_volley.call("torp", "htorp", [false], {0: ""}, 1)
	_check((r3a["pd"] as Array).is_empty() and not (r3a["intercepts"] as Array).is_empty()
		and (r3b["pd"] as Array).is_empty() and not (r3b["intercepts"] as Array).is_empty(),
		"5329 screen-only / empty-ID stops play 0 pd_spark_release while keeping evt_torp_intercept")

	# Negatives: absent-from-VU, dead (FX & VU), fled, hp<=0, empty fac, zero puff budget,
	# non-rocket torpedo, active flak, invalid pos/time/id, craft death (fx.pd_flak), and stale generation.
	var r_ghost: Dictionary = run_volley.call("torp", "htorp", [false], {0: "ghost"}, 1)
	var r_dead_fx: Dictionary = run_volley.call("torp", "htorp", [false], {0: "dead_fx"}, 1)
	var r_dead_vu: Dictionary = run_volley.call("torp", "htorp", [false], {0: "dead_vu"}, 1)
	var r_fled: Dictionary = run_volley.call("torp", "htorp", [false], {0: "fled_vu"}, 1)
	var r_zero_hp: Dictionary = run_volley.call("torp", "htorp", [false], {0: "zero_hp"}, 1)
	var r_no_fac: Dictionary = run_volley.call("torp", "htorp", [false], {0: "no_fac"}, 1)
	var r_budget: Dictionary = run_volley.call("torp", "htorp", [false], {0: "merid"}, 1, true)
	var r_star: Dictionary = run_volley.call("torp", "startorp", [false], {0: "gla1"}, 1)
	var r_flak: Dictionary = run_volley.call("flak", "flak", [false, false], {}, 0)
	_check((r_ghost["pd"] as Array).is_empty() and (r_dead_fx["pd"] as Array).is_empty()
		and (r_dead_vu["pd"] as Array).is_empty() and (r_fled["pd"] as Array).is_empty()
		and (r_zero_hp["pd"] as Array).is_empty() and (r_no_fac["pd"] as Array).is_empty()
		and (r_budget["pd"] as Array).is_empty() and (r_star["pd"] as Array).is_empty()
		and (r_flak["pd"] as Array).is_empty(),
		"5336 absent-VU, dead, fled, hp<=0, empty-fac, zero-puff-budget, non-rocket and active-flak produce 0 pd_spark_release")

	# Direct guard checks: empty defender_id, non-finite muzzle, non-finite release_at.
	b.sfx.stop_all()
	heard.clear()
	fx._later.clear()
	b._on_pd_intercept_fired("", Vector3.ZERO, fx.now)
	b._on_pd_intercept_fired("merid", Vector3(NAN, 0.0, 0.0), fx.now)
	b._on_pd_intercept_fired("merid", Vector3.INF, fx.now)
	b._on_pd_intercept_fired("merid", Vector3.ZERO, NAN)
	b._on_pd_intercept_fired("merid", Vector3.ZERO, INF)
	fx.step(0.05)
	_check(heard.filter(func(x: Dictionary) -> bool: return str(x["cue"]) == "pd_spark_release").is_empty(),
		"5336 empty defender_id or non-finite muzzle/release_at produces 0 pd_spark_release")

	# Craft-death PD call path (battle.gd calls gfx.pd_flak directly): 0 releases.
	b.sfx.stop_all()
	heard.clear()
	fx._later.clear()
	fx.dstate["pd_puff_ends"] = []
	fx.pd_flak("merid", Vector3.ZERO)
	fx.step(0.05)
	fx.step(0.05)
	_check(heard.filter(func(x: Dictionary) -> bool: return str(x["cue"]) == "pd_spark_release").is_empty(),
		"5329 craft-death fx.pd_flak path produces 0 pd_spark_release")

	# Stale generation suppresses booked pd_spark_release callback.
	b._gen += 1
	b._audio_gen += 1
	b.sfx.stop_all()
	heard.clear()
	fx._later.clear()
	fx.dstate["proj"] = []
	fx.dstate["pd_puff_ends"] = []
	var r_stale: Dictionary = fx.volley("raider", "torp", "target", {
		"weapon_id": "htorp", "shots": [false], "hits": [], "quad": 0, "pd": 1, "pd_by_shot": {0: "merid"},
	})
	b._audio_gen += 1
	var stale_end: float = fx.now + maxf(float(r_stale.get("done", 0.0)), 1.2) + 0.25
	while fx.now < stale_end:
		fx.step(0.05)
	_check(heard.filter(func(x: Dictionary) -> bool: return str(x["cue"]) == "pd_spark_release").is_empty(),
		"5329 stale _audio_gen suppresses booked pd_spark_release")

	b._gen += 1
	fx._later.clear()
	b.sfx.stop_all()
	b.free()
	await process_frame
	finished += 1
