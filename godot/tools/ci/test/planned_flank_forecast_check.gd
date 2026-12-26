extends SceneTree
# Issue 3872. Exercise the rules, forecast text, pinned weapon tooltip and mixed terrain legend together.

const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")

class LegendHud extends "res://ui/battle/hud.gd":
	var rows: Array
	func set_legend(_title: String, _desc: String, data: Array) -> void:
		rows = data

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: ", message)


func _run() -> void:
	var api := API.new()
	api.load_rules()
	api.new_battle_scenario("s1")
	var ship: Dictionary = api.R.alive("player")[1]
	var foe: Dictionary = api.R.alive("enemy")[0]
	api.R.B.terrain.clear()
	ship.merge({"q": 3, "r": 6, "facing": 0, "hexMoved": 0}, true)
	ship.weapons = [api.R.mkWeapon("battery", "S", ship.fx)]
	ship.weapons[0].merge({"cdLeft": 0, "off": 0, "fired": false}, true)
	# An unarmoured target with no shields isolates the per-shot damage and hit odds.
	foe.merge({"q": 5, "r": 9, "facing": 4, "armor": 0, "shMax": 0, "shp": 0, "sh": [0, 0, 0, 0], "ev": 0}, true)
	var b := Battle.new()
	b.api = api
	b.TBL = b._api_tables()
	b.board = Battle.Board.new()
	var hud := LegendHud.new()
	b.hud = hud
	b.sel = ship.id
	b.target = foe.id
	b.V = api.view()
	b._index_view()
	for state in api.reach(ship.id):
		if state.q == 5 and state.r == 6 and state.f == 0 and api.R.moveHexCount(state) == 2:
			b.plan = state
			break
	if b.plan == null or b._firing_set(foe.id) != [0]:
		_check(false, "two-hex plan must bring the starboard battery to bear")
	else:
		b.aims = [{"tid": foe.id, "guns": [0]}]
		_check(_forecast(b, ship, foe), "forecast check completed")

	b.V.terrain = {"1,1": "rock", "2,1": "station", "3,1": "hulk", "4,1": "planet"}
	b._legend()
	var groups := {}
	for row in hud.rows:
		print(row[0], ": ", row[2])
		groups[row[2]] = row[0].split(", ")
	var crossable: PackedStringArray = groups.get("Ships can cross for 1 extra movement point. Blocks line of fire.", PackedStringArray())
	var solid: PackedStringArray = groups.get("Blocks movement and line of fire.", PackedStringArray())
	_check("Asteroids" in crossable and "Wreck" in crossable and crossable.size() == 2
		and "Station" in solid and "Planet" in solid and solid.size() == 2, "separate rows for distinct movement rules")
	hud.free()
	b.board.free()
	b.free()
	print("Planned flank and legend failures: ", failures)
	quit(1 if failures else 0)


func _forecast(b: Battle, ship: Dictionary, foe: Dictionary) -> bool:
	var gun: Dictionary = ship.weapons[0]
	var moved: Dictionary = b.api.R.stateView(ship, b.plan)
	var base: float = b.api.R.dmgMult(ship, gun, foe, false)
	var per: float = base + gun.dmg * 0.45
	var hit: float = b.api.R.hitChance(moved, gun, foe)
	var total := roundi(gun.shots * per * hit / 100.0)
	var figure := "%d\u00d7%d" % [gun.shots, roundi(per)]
	print("Sunward: stationary %s, moved %s, %s at %d%%, expected %d" % [base, per, figure, hit, total])
	var preview: Dictionary = b.api.preview_fire_at(ship.id, 0, foe.id, b.plan)
	var volley: Dictionary = b._volley_preview(ship.id, [0], foe.id, b.plan)[0]
	_check(is_equal_approx(preview.get("dmgMult", 0.0), per) and roundi(preview.hull) == total, "planned fire API")
	_check(is_equal_approx(volley.get("dmgMult", 0.0), per) and roundi(volley.hull) == total, "volley preview")
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.text = b._attack_tip(foe.id)
	var tip := label.get_parsed_text()
	label.free()
	print("Forecast: ", tip.get_slice("\n", 4), " / ", tip.get_slice("\n", 0))
	_check(tip.contains(figure) and tip.contains("About %d damage" % total), "forecast row and total")
	var card := TargetCard.new()
	root.add_child(card)
	card.set_pinned_ship(b._target_info(), Vector2.ZERO)
	var weapon_tip := ""
	for region in card.hits:
		if region.has("wrow"):   # the gun's own row (issue 4596: the return fire pill also says "to hit")
			weapon_tip = region.tip
	var footer := ""
	for region in card.hits:   # issue 4742: the volley's total is on the hover over its guns
		if str(region.tip).contains(" damage on average"):
			footer = region.tip
	print("Pinned: ", weapon_tip, " / ", footer)
	_check(weapon_tip.contains("fires %d shot" % gun.shots) and weapon_tip.contains(" of %d at %d%% to hit, for about %d damage" % [roundi(per), roundi(hit), total])
		and footer.begins_with("About %d damage on average" % total), "pinned weapon and volley total")
	card.free()
	return true
