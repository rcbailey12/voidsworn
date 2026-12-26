extends SceneTree

const Reference := preload("res://ui/theme/rules_reference.gd")
const Yard := preload("res://ui/theme/shipyard_theme.gd")
const Campaign := preload("res://campaign/campaign.gd")

var failures := 0


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)


func _initialize() -> void:
	var r := Reference.rules()
	var campaign := Campaign.new()
	if r == null or not campaign.load_tables().is_empty():
		quit(1)
		return
	var rows := {}
	for row in Reference.sections(r)[0]["rows"]:
		rows[row[0]] = row[1] + " " + row[2]
	r.B = {"terrain": {}, "round": 2, "tr": {}, "units": []}
	var ship := {"q": 0, "r": 0, "side": "player", "id": "a", "aim": 3, "fx": {}, "hexMoved": 1}
	var target := {"q": 1, "r": 0, "side": "enemy", "id": "b", "ev": 0, "size": 0.6, "fac": "sunward", "hexMoved": 1}
	var gun := {"k": "battery", "arc": "T", "acc": 50, "r": 4, "opt": 2, "fall": 10}
	check(rows.get("Larger hulls", "").contains("up to +%d Aim" % r.targetSizeHit({"boss": true})), "Hull size")
	check(rows.get("Firing ship held still", "").contains("+%d Aim" % r.shooterAimHit({"hexMoved": 0})), "Shooter")
	for d in [1, 2]:
		check(rows.get("Ship against ship", "").contains("+%d Aim at %d hex" % [r.pointBlankHit(ship, gun, target, d), d]), "Point-blank %d" % d)
	var wing := target.duplicate()
	wing["isSq"] = true
	var penalty: int = int(r.hitChance(ship, gun, wing)) - gun["acc"] - ship["aim"]
	var wing_row: String = rows.get("Against Wings", "")
	check(penalty < 0 and wing_row.contains("%d Aim" % penalty) and wing_row.contains("except flak and Wing guns"), "Wing penalty")
	var board = r.B
	check(Reference._wing_penalty(r) == penalty and is_same(r.B, board), "Wing probe preserves the battle")
	for kind in ["flak", "sq"]:
		gun["k"] = kind
		check(r.hitChance(ship, gun, wing) == gun["acc"] + ship["aim"], kind + " exception")
	for sample in [["battery", 50, 2], ["battery", 400, 2], ["sq", 50, 1]]:
		gun["k"] = sample[0]
		gun["acc"] = sample[1]
		gun["opt"] = sample[2]
		ship["isSq"] = gun["k"] == "sq"
		gun["r"] = 1 if ship["isSq"] else 4
		var info := Yard.weapon_summary(campaign, ship, gun, r)
		var tip: String = info["tooltip"]
		var source := "Wing" if ship["isSq"] else "Moving ship"
		check(tip.contains(source + " vs. small hull before defense"), tip)
		for d in range(1, gun["opt"] + 1):
			target["q"] = d
			var expected := int(r.hitChance(ship, gun, target))
			check(tip.contains("%d%% at %d hex" % [expected, d]), "%s at %d needs %d%%: %s" % [sample, d, expected, tip])
	_check_flak(r, campaign, wing)
	Yard.clear_static()
	Reference.clear_static()
	if failures == 0:
		print("Aim help and Shipyard hit chances: PASS")
	quit(1 if failures else 0)


func _check_flak(r: RefCounted, campaign: RefCounted, wing: Dictionary) -> void:
	var count := 0
	for fac in r.FACTIONS:
		for id in r.FACTIONS[fac].get("roster", []):
			var ship := Reference.ship(r, id)
			var shooter := {"q": 0, "r": 0, "side": "player", "id": "a", "hexMoved": 1,
				"aim": ship["aim"], "fx": ship["fx"]}
			for w in ship["weapons"]:
				if w["k"] != "flak":
					continue
				count += 1
				var info := Yard.weapon_summary(campaign, ship, w, r)
				var tip: String = info["tooltip"]
				check(tip.contains("Moving ship vs. Wing before defense") and not tip.to_lower().contains("point-blank"), tip)
				for d in range(1, mini(2, w["r"]) + 1):
					wing["q"] = d
					var expected := int(r.hitChance(shooter, w, wing))
					check(tip.contains("%d%% at %d hex" % [expected, d]), "%s needs %d%% at %d: %s" % [id, expected, d, tip])
	check(count > 0, "No flak guns tested")
	print("Flak guns checked: ", count)
