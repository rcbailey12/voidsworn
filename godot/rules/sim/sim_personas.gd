extends RefCounted
## One pilot per campaign. Only this private stream supplies mistakes and tie noise.

const IDS := ["baseline", "novice", "casual", "tactician", "shark", "brawler", "kiter",
	"capital", "swarm", "gambler", "turtle"]

var id: String
var logging: bool
var noise := RandomNumberGenerator.new()
var decisions := {}
var pace := {"rounds": 0, "idle_rounds": 0, "positions": 0, "sheltered": 0, "unused_abilities": 0}


func _init(name: String, run_seed: int, log_decisions: bool) -> void:
	id = name
	logging = log_decisions
	noise.seed = ("%s/%d" % [id, run_seed]).hash()


func chance(probability: float) -> bool:
	return noise.randf() < probability


func mistake() -> float:
	match id:
		"novice": return noise.randf_range(-19, 19)
		"casual": return noise.randf_range(-5, 5)
	return 0.0


func disciplined() -> bool:
	return id in ["tactician", "shark"]


func uses_ability() -> bool:
	match id:
		"novice": return chance(0.35)
		"casual": return chance(0.75)
	return true


func command(due: bool, offensive: bool, near: int, hurt: bool, round_number: int) -> bool:
	match id:
		"novice": return due and chance(0.035)
		"casual": return due and chance(0.35)
		"tactician", "shark":
			if offensive:
				return near >= 2 or (near > 0 and round_number >= 3)
			return due or hurt
	return due


func retreat(players: Array, enemies: Array, round_number: int) -> bool:
	if round_number < 2 or id not in ["novice", "casual", "shark", "tactician", "turtle"]:
		return false
	var own := 0.0
	var opponent := 0.0
	var weakest := 1.0
	for ship in players:
		own += ship.hp
		weakest = minf(weakest, ship.hp / float(ship.maxHp))
	for ship in enemies:
		opponent += ship.hp
	match id:
		"novice": return weakest < 0.12 and chance(0.015)
		"casual": return weakest < 0.25 and opponent > own * 1.5 and chance(0.25)
		"shark": return opponent > own * 1.25 or (weakest < 0.22 and opponent > own * 0.65)
		"turtle": return opponent > own * 1.75 and weakest < 0.45
	return opponent > own * 2.0 and weakest < 0.2


func route(kind: String, hp: float, funds: float) -> float:
	match id:
		"novice": return mistake()
		"casual":
			if hp < 0.75 and kind in ["field", "drydock", "shipyard"]:
				return 80
			return -40 if kind in ["elite", "event"] else 0
		"turtle":
			return {"drydock": 68, "field": 64, "shipyard": 50, "event": 28, "elite": -60}.get(kind, 0)
		"brawler", "shark": return 45 if kind == "elite" else 0
		"gambler": return {"event": 110, "elite": 65, "drydock": -160, "field": -160}.get(kind, 0)
		"capital", "swarm", "tactician": return 28 if kind == "shipyard" and funds >= 150 else 0
	return 0


func risk(outcome) -> float:
	var r: Dictionary = outcome if outcome is Dictionary else {}
	var gamble: bool = outcome is String or r.has("gamble")
	var risky: bool = gamble or r.has("fight") or r.has("ambush") or r.has("dmgOne") \
		or r.has("dmgBig") or r.has("dmgAll") or r.has("payRelic") or r.has("loseMod")
	if id == "gambler":
		return (2000 if gamble else 1000 if risky else 0) + (250 if r.get("relic") else 0)
	if risky and id in ["turtle", "casual"]:
		return -1000
	return 0


func build_bonus(fx) -> float:
	if not fx is Dictionary:
		return 0
	match id:
		"brawler":
			if ["torpPct", "torpCd", "ramPct", "boardPct", "speed", "battShots"].any(func(k): return fx.has(k)):
				return 25
		"kiter":
			if ["lancePct", "range", "ev", "turns", "aim", "speed"].any(func(k): return fx.has(k)):
				return 25
		"turtle", "capital":
			if ["hpPct", "shPct", "armor", "regenPct", "hullRegenPct", "relayCover"].any(func(k): return fx.has(k)):
				return 20
		"swarm":
			if ["wingPct", "hangar", "wingHp", "wingDmg", "hive"].any(func(k): return fx.has(k)):
				return 35
	return 0


# Each offer counts a kind once, even when several ships, wrecks or nodes offer it.
# Tuples are [offered, chosen]. Combat opportunities can be declined independently.
func pick(group: String, options: Array, chosen: String) -> void:
	if not logging:
		return
	var seen := {}
	for option in options:
		if not seen.has(option):
			seen[option] = true
			count(group, option, option == chosen)


func count(group: String, option: String, chosen: bool) -> void:
	if logging:
		var totals: Array = decisions.get_or_add(group, {}).get_or_add(option, [0, 0])
		totals[0] += 1
		totals[1] += int(chosen)
