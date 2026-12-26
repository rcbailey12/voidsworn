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
const SECTIONS := 3


class Heard extends Sfx:
	var battle: Bare
	var asked: Array[Dictionary] = []

	func play(cue: String, o := {}) -> void:
		asked.append({"cue": cue, "pos": o.get("pos"), "ms": battle.clock_ms})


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
	var got: Array = b.sfx.asked.filter(func(x): return x["cue"] == "shd_raise")
	var clicks: Array = b.sfx.asked.filter(func(x): return x["cue"] == "ui_click")
	var at := got.map(func(x): return x["pos"])
	var want := ids.map(func(id): return b._pos(id))
	_check(at == want and clicks.is_empty(), "%s: %d repair sound%s (heard %s)" % [what, ids.size(), "" if ids.size() == 1 else "s",
		str(got.map(func(x): return "%s at %d ms" % [str(x["pos"]), int(x["ms"])]))])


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
