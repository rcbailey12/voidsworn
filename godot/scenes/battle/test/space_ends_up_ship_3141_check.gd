extends SceneTree
# Issue 3141 (Ryan's Dec 6 playtest telemetry): a ship ended with Space came back for a second turn in the same round, and
# a ship had no play log entry for a round it played. Both start from a fleet list pick: it can point the card at a ship
# that is done (Space then ended no ship and the enemy took a free step), or, during the enemy's step, keep a ship up with
# no hand-over (so its turn was never logged). Real rules, real hand-over, s1.

const Battle := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")
const Hud := preload("res://ui/battle/hud.gd")
const Sfx := preload("res://audio/sfx.gd")

class CueRecorder extends Sfx:
	var heard := []
	func play(cue: String, _options := {}) -> void:
		heard.append(cue)


class TestBattle extends Battle:
	var enemy_steps := 0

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

	func _play_batch(bt: Dictionary) -> void:
		for event: Dictionary in bt["events"]:
			if event["t"] == "activation" and event["side"] == "enemy":
				enemy_steps += 1
		await get_tree().process_frame

	func _sync(view: Dictionary) -> void:
		V = view
		_index_view()


var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _battle() -> TestBattle:
	var b := TestBattle.new()
	b.api = API.new()
	var err: String = b.api.load_rules()
	if err != "":
		printerr("FAIL: ", err)
		b.free()
		return null
	b.api.new_battle_scenario("s1")
	b.PACE = b._api_tables()["PACE"]
	b.V = b.api.view()
	b._index_view()
	b.handed_t = -1.0
	b.hud = Hud.new()
	b.sfx = CueRecorder.new()
	b.board = Battle.Board.new()
	b.cam = Battle.CamRig.new()
	b.add_child(b.hud)
	b.add_child(b.board)
	b.add_child(b.cam)
	root.add_child(b)
	b.set_process(true)
	b.opening = true   # skip only the camera glide; the rules and the hand-over are real
	b._hand_over()
	return b


func _settle(b: TestBattle) -> void:
	for i in 600:
		if not b.busy and b.api.phase == "player" and not b._threat_busy:
			return
		await process_frame


func _space(b: TestBattle) -> void:
	b.handed_t = -1.0
	b._on_key(KEY_SPACE)
	await process_frame
	await _settle(b)


func _entries(b: TestBattle, round_n: int) -> Array:
	var out: Array = []
	for e: Dictionary in b.plog.acts:
		if int(e["r"]) == round_n:
			out.append(str(e["ship"]))
	if b.plog.is_open() and int(b.plog.cur["r"]) == round_n:
		out.append(b.plog.open_for())
	return out


func _player_ships(b: TestBattle) -> Array:
	var out: Array = []
	for u in b.api.R.alive("player"):
		if not b.api.R.jt(u.get("isSq")):
			out.append(str(u["id"]))
	return out


func _free(b: TestBattle) -> void:
	b.sfx.free()
	b.free()


func _run() -> void:
	for how: String in ["fleet list pick of a done ship", "no ship on the card"]:
		var b := _battle()
		if b == null:
			quit(1)
			return
		var first := b.sel
		b.sfx.heard.clear()
		if how == "no ship on the card":
			b._on_action("end", "")
		else:
			b.handed_t = -1.0
			b._on_key(KEY_SPACE)
		_check(b.sfx.heard == ["ui_confirm"], "End Ship and Space each play one confirm: %s" % [b.sfx.heard])
		await process_frame
		await _settle(b)
		var up := b.sel
		_check(up != "" and up != first, how + ": the next ship is handed over")
		var steps := b.enemy_steps
		if how == "no ship on the card":
			b.sel = ""
		else:
			b._on_action("pick", first)
			_check(b.sel == first and b.plog.open_for() == up, how + ": the card shows the done ship, the log keeps the ship that is up")
		await _space(b)
		_check(b.api.R.jt(b.api.unit(up).get("activated")), how + ": Space ends the ship that is up")
		_check(b.enemy_steps - steps <= 1, how + ": the enemy takes one step for one ended ship")
		# play out round 1 and check every ship opened once
		for i in 6:
			if int(b.V.get("round", 1)) != 1 or b.sel == "":
				break
			await _space(b)
		var seen := _entries(b, 1)
		for id in _player_ships(b):
			_check(seen.count(id) == 1, "%s: ship %s has one round 1 entry (entries %s)" % [how, id, seen])
		_free(b)
	# with no ship up (no open log entry, nothing on the card) Space does nothing: no guessed ship, no pass to the enemy
	var d := _battle()
	if d == null:
		quit(1)
		return
	var before: Array = _player_ships(d).filter(func(id): return d.api.R.jt(d.api.unit(id).get("activated")))
	d.plog.close("switched")
	d.sel = ""
	await _space(d)
	var after: Array = _player_ships(d).filter(func(id): return d.api.R.jt(d.api.unit(id).get("activated")))
	_check(after.size() == before.size() and d.enemy_steps == 0 and d.api.phase == "player",
		"no ship up: Space ends no ship and the enemy takes no step")
	# repeated batches with the same ship up add no second entry
	var up := str(_player_ships(d)[0])
	d.select(up)
	var logged: int = d.plog.acts.size()
	d._after_batches()
	d._after_batches()
	_check(d.plog.acts.size() == logged and d.plog.open_for() == up, "repeated batches keep one open entry for the ship that is up")
	_free(d)
	# a ship picked in the fleet list while the enemy steps stays up next round and still gets its log entry
	var c := _battle()
	if c == null:
		quit(1)
		return
	var picked := c.sel
	for i in 6:
		if int(c.V.get("round", 1)) != 1:
			break
		if c.sel == "":
			await process_frame
			continue
		c.handed_t = -1.0
		c._on_key(KEY_SPACE)
		if c.api.phase == "enemy":
			c._on_action("pick", picked)
		await process_frame
		await _settle(c)
	_check(int(c.V.get("round", 1)) == 2 and c.sel == picked, "the fleet list pick stays up into round 2")
	_check(c.plog.is_open() and c.plog.open_for() == picked and int(c.plog.cur["r"]) == 2, "the picked ship has its round 2 log entry")
	_free(c)
	if failures == 0:
		print("PASS: Space ends the ship that is up, once per round, does nothing with no ship up, and a fleet list pick keeps its log entry")
	quit(1 if failures else 0)
