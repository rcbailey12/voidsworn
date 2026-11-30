# Issue 2463 D1 (playtest Nov 30): "turn doesnt end when you have an open weapon to fire but you can't turn or do anything
# with it". Shot b2_12: no move left, two guns fired, one gun Ready with no enemy in its arc, Focus fire still offered.
#   godot --headless --path godot --script res://scenes/battle/test/nothing_left_2463_test.gd
# The acting ship has fired (so no brace, no move, no turn: 7.9) and every enemy is out of reach:
#   1. Focus fire or Blood frenzy ready: nothing left, and the ship ends on its own after the toast;
#   2. a gun that can still hit someone keeps it open, Focus fire or not;
#   3. a nova keeps it open only with an enemy inside a blast; a self ability the rules call ready (Regrow on a hurt hull)
#      keeps it open.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")

const Battle := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")
const Sfx := preload("res://audio/sfx.gd")

class TestHud extends "res://ui/battle/hud.gd":
	var toasts := []
	func _ready() -> void:
		pass
	func toast(text: String) -> void:
		toasts.append(text)

class TestBattle extends Battle:
	var ended_how := ""
	var act_id := ""
	func _ready() -> void:
		pass
	func _process(_dt: float) -> void:
		pass
	func _refresh_ui() -> void:
		pass
	func _can_act() -> bool:
		return true
	func _active_id() -> String:
		return act_id
	func _end_ship(how: String) -> void:
		ended_how = how

var fails := 0
var api
var b
var ship: Dictionary


func check(ok: bool, message: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + message)
	if not ok: fails += 1


func _initialize() -> void:
	_run.call_deferred()


# s1 with the first player ship acting, out of moves, one gun fired, every enemy far off its bow
func _setup(ab: String) -> void:
	api.new_battle_scenario("s1")
	ship = api.R.alive("player")[0]
	ship["ab"] = ab
	ship["abCd"] = 0
	ship["mp"] = 0
	ship["turnsLeft"] = 0
	ship["postFire"] = true
	var fired := false
	for w in ship["weapons"]:
		if w["k"] != "flak" and not fired:
			w["fired"] = true
			fired = true
	var q := 30
	for e in api.R.alive("enemy"):
		e["q"] = q; e["r"] = -20
		q += 2
	api.R.B["activeUnit"] = ship
	api.version += 1
	b.V = api.view()
	b._index_view()
	b.act_id = str(ship["id"])
	b.sel = b.act_id


func _any_gun_can() -> bool:
	for w in b._ui(b.act_id).get("weapons", []):
		for t in w.get("targets", []):
			if t.get("can", false): return true
	return false


func _run() -> void:
	api = API.new()
	var error: String = api.load_rules()
	if error != "":
		printerr("FAIL: ", error)
		quit(1)
		return
	b = TestBattle.new()
	b.hud = TestHud.new()
	b.sfx = Sfx.new()
	b.api = api
	root.add_child(b)
	# 1. Focus fire and Blood frenzy with nothing to shoot
	for ab in ["focus", "frenzy"]:
		_setup(ab)
		var ui: Dictionary = b._ui(b.act_id)
		check(bool(ui.get("ability", {}).get("ready", false)), "%s: the rules still call the ability ready" % ab)
		check(not _any_gun_can() and not bool(ui.get("orders", {}).get("brace", false)) and int(b.VU[b.act_id].get("moveLeft", 0)) == 0,
			"%s: no gun can hit anyone, no brace, no move (the b2_12 state)" % ab)
		check(b._nothing_left(b.act_id), "%s: the ship has nothing left to do" % ab)
		b.ended_how = ""
		b.hud.toasts.clear()
		await b._auto_end(b.act_id)
		check(b.hud.toasts.size() == 1 and b.ended_how == "nothing_left", "%s: it ends on its own after the toast (%s)" % [ab, b.ended_how])
	# 2. a gun that bears keeps the ship open
	_setup("focus")
	var e0: Dictionary = api.R.alive("enemy")[0]
	var bears := false
	for dq in range(-8, 9):
		for dr in range(-8, 9):
			e0["q"] = int(ship["q"]) + dq; e0["r"] = int(ship["r"]) + dr
			api.version += 1
			b.V = api.view(); b._index_view()
			if _any_gun_can():
				bears = true
				break
		if bears: break
	check(bears and not b._nothing_left(b.act_id), "a gun that can still hit an enemy keeps the ship open")
	# 3. nova: open only with an enemy in a blast; Regrow on a hurt hull stays open
	_setup("nova")
	var hexes: Array = b._ui(b.act_id).get("ability", {}).get("hexes", [])
	check(b._nothing_left(b.act_id), "nova with every enemy out of every blast: nothing left")
	if hexes.size() > 0:
		e0 = api.R.alive("enemy")[0]
		e0["q"] = int(hexes[0]["q"]); e0["r"] = int(hexes[0]["r"])
		api.version += 1
		b.V = api.view(); b._index_view()
		check(not b._nothing_left(b.act_id), "nova with an enemy on a marked hex keeps the ship open")
	else:
		check(false, "nova marked no hexes in this setup")
	_setup("regrow")
	ship["hp"] = int(ship["maxHp"]) - 20
	api.version += 1
	b.V = api.view(); b._index_view()
	check(not b._nothing_left(b.act_id), "Regrow on a hurt hull keeps the ship open")
	b.queue_free()
	print("NOTHING_LEFT_2463 fails=%d" % fails)
	quit(1 if fails else 0)
