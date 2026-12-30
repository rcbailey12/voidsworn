extends SceneTree

const Battle := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")

class TestBoard extends "res://render/board.gd":
	func refresh() -> void:
		pass

class TestHUD extends Battle.HUD:
	func place_wave_tag() -> void: pass

class TestBattle extends Battle:
	func _ready() -> void:
		set_process(false)
	func _overlay() -> void:
		board.set_danger(_danger_bands()); _rest_threat = _rest_threat_for(_sel_unit())
	func _screen_at(_p: Vector3) -> Vector2: return Vector2(960.0, 540.0)
	func _refresh_ui() -> void:
		pass


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		printerr("FAIL: ", error)
		quit(1)
		return
	# Native Glasswright fade leaves movement after firing, so hatching stays visible.
	api.new_battle_scenario({"seed": 1001, "sector": 1, "admiral": "aelith", "fac_player": "glasswrights",
		"fleet": ["i_blade", "i_wisp", "i_wisp"], "fac": "meridian", "enemies": ["h_interdictor", "h_picket", "h_picket"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle"})
	var shot: Dictionary = api.R.alive("player")[1]
	var foe: Dictionary = api.R.alive("enemy")[0]
	var other: Dictionary = api.R.alive("enemy")[1]
	shot.merge({"q": 2, "r": 6, "facing": 0}, true)
	foe.merge({"q": 4, "r": 6, "facing": 3, "shp": 0}, true)
	other.merge({"q": 3, "r": 7}, true)
	api.R.syncShields(foe)
	foe["sec"]["prow"]["hp"] = 1
	for e in api.R.alive("enemy"):
		for w in e["weapons"]: w["off"] = 99
	var gun: Dictionary = foe["weapons"][0]
	gun.merge({"off": 0, "cdLeft": 0, "arc": "F", "r": 5}, true)
	other["weapons"][0].merge({"off": 0, "cdLeft": 0, "arc": "T", "r": 5}, true)
	shot["weapons"][0]["shots"] = 8
	var b := TestBattle.new()
	b.api = api
	b.V = api.view()
	b._index_view()
	b.sel = shot["id"]
	b.board = TestBoard.new(); b.add_child(b.board); b.cam = Camera3D.new(); b.add_child(b.cam)
	b.hud = TestHUD.new()
	b.hud.log_text = RichTextLabel.new()
	b.hud.add_child(b.hud.log_text)
	root.add_child(b)
	b._threat_request()
	b._api_join()
	b._overlay(); b._wave_marks(Vector2(1920, 1080))
	var hex: String = b.board.key(shot["q"], shot["r"]); var exp0: Dictionary = b.hud.wave_marks().get("exp", {})
	var ok: bool = b.board.danger_over.get(hex) == 2 and b._danger_at(shot) == 2 and int(b._rest_threat.get("now", -1)) == 2 and int(exp0.get("now", -1)) == 2 and not bool(exp0.get("move", true))
	if not ok: printerr("FAIL: two live enemy guns did not warn on the player's hex")
	var round_before: int = b.V["round"]
	var pose := Vector3i(foe["q"], foe["r"], foe["facing"])
	api.fire(shot["id"], 0, foe["id"], "prow")
	b.V = api.view()
	b._index_view()
	if gun["off"] <= 1 or foe["dead"] or b.V["round"] != round_before or api.phase != "player" or Vector3i(foe["q"], foe["r"], foe["facing"]) != pose:
		printerr("FAIL: fixture did not disable a stationary enemy gun during the same player turn")
		ok = false
	b._threat_request()
	b._api_join()
	b._overlay(); b._wave_marks(Vector2(1920, 1080))
	var fresh := api.threat_both(); var exp1: Dictionary = b.hud.wave_marks().get("exp", {})
	if b.board.danger_over.get(hex) != 1 or b._danger_at(shot) != 1 or b._threat_cache != fresh["dmg"] or int(b._rest_threat.get("now", -1)) != 1 or int(exp1.get("now", -1)) != 1:
		printerr("FAIL: disabled gun was not removed from hatching, badge, rest exposure or threat map (band %s, count %d, rest %d, exp %d, map current %s)" % [str(b.board.danger_over.get(hex)), b._danger_at(shot), int(b._rest_threat.get("now", -1)), int(exp1.get("now", -1)), str(b._threat_cache == fresh["dmg"])])
		ok = false
	b.hud.free()
	b.free()
	if ok: print("PASS: a gun knocked out mid-turn is removed from hatching, badges and threat fills")
	quit(0 if ok else 1)
