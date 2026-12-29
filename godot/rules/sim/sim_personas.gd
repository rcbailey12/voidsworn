extends RefCounted
## One pilot per campaign. Only this private stream supplies mistakes and tie noise.

const IDS := ["baseline", "novice", "casual", "tactician", "shark", "brawler", "kiter",
	"capital", "swarm", "gambler", "turtle", "aggro", "kite", "minmax", "econ_hoard", "econ_spend"]
const RYAN_MATRIX := ["baseline", "novice", "aggro", "kite", "minmax", "econ_hoard", "econ_spend"]
static func is_valid(name: String) -> bool: return name in ["", "all", "matrix"] or name in IDS
static func resolve(name: String) -> Array: return RYAN_MATRIX if name == "all" else (IDS if name == "matrix" else [name if not name.is_empty() else "baseline"])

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
	return id in ["tactician", "shark", "minmax"]


func uses_ability() -> bool:
	match id:
		"novice": return chance(0.35)
		"casual": return chance(0.75)
	return true


func command(due: bool, offensive: bool, near: int, hurt: bool, round_number: int) -> bool:
	match id:
		"novice": return due and chance(0.035)
		"casual": return due and chance(0.35)
		"tactician", "shark", "minmax":
			if offensive:
				return near >= 2 or (near > 0 and round_number >= 3)
			return due or hurt
		"aggro": return (near >= 1 or round_number >= 2) if offensive else due
		"kite": return due if offensive else (due or hurt or near >= 1)
	return due


func retreat(players: Array, enemies: Array, round_number: int) -> bool:
	if round_number < 2 or id not in ["novice", "casual", "shark", "tactician", "turtle", "kite", "minmax"]:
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
		"kite": return round_number >= 3 and (weakest < 0.40 or opponent > own * 1.50)
		"minmax": return opponent > own * 2.2 and weakest < 0.18
	return opponent > own * 2.0 and weakest < 0.2


func route(kind: String, hp: float, funds: float) -> float:
	match id:
		"novice": return mistake() + (-35.0 if hp < 0.60 and kind == "drydock" else 0.0)
		"casual":
			if hp < 0.75 and kind in ["drydock", "shipyard"]:
				return 80
			return -40 if kind in ["elite", "event"] else 0
		"turtle":
			return {"drydock": 68, "shipyard": 50, "event": 28, "elite": -60}.get(kind, 0)
		"brawler", "shark": return 45 if kind == "elite" else 0
		"gambler": return {"event": 110, "elite": 65, "drydock": -160}.get(kind, 0)
		"capital", "swarm", "tactician": return 28 if kind == "shipyard" and funds >= 150 else 0
		"aggro": return float({"elite": 80.0, "battle": 35.0, "drydock": -60.0 if hp >= 0.35 else 20.0}.get(kind, 0.0))
		"kite": return float({"drydock": 75.0, "shipyard": 55.0, "event": 20.0, "elite": -55.0}.get(kind, 0.0))
		"minmax": return 65.0 if kind == "elite" and hp >= 0.65 else (55.0 if kind == "shipyard" and funds >= 110.0 else 0.0)
		"econ_hoard": return -25.0 if hp >= 0.45 and kind in ["shipyard", "drydock"] else 0.0
		"econ_spend": return (60.0 if funds >= 80.0 else 0.0) if kind == "shipyard" else (70.0 if kind == "drydock" and hp < 0.80 else 0.0)
	return 0


func risk(outcome, hp := 1.0) -> float:
	var r: Dictionary = outcome if outcome is Dictionary else {}
	var gamble: bool = outcome is String or r.has("gamble")
	var risky: bool = gamble or r.has("fight") or r.has("ambush") or r.has("dmgOne") \
		or r.has("dmgBig") or r.has("dmgAll") or r.has("payRelic") or r.has("loseMod")
	if id == "gambler":
		return (2000 if gamble else 1000 if risky else 0) + (250 if r.get("relic") else 0)
	if risky and id in ["turtle", "casual", "kite"]:
		return -1000
	if id == "aggro": return (120.0 if hp >= 0.40 and (bool(r.get("fight")) or bool(r.get("ambush"))) else 0.0) + (90.0 if bool(r.get("dmgPctUp")) or bool(r.get("power")) or bool(r.get("upgradeOne")) else 0.0)
	if id == "econ_hoard": return (-500.0 if float(r.get("cost", 0)) > 0.0 else 0.0) + float(r.get("cred", 0))
	return 0


func build_bonus(fx) -> float:
	if not fx is Dictionary:
		return 0
	match id:
		"brawler":
			if ["torpPct", "torpCd", "ramPct", "ramGuard", "speed", "battShots"].any(func(k): return fx.has(k)):
				return 25
		"kiter":
			if ["lancePct", "range", "ev", "turns", "aim", "speed"].any(func(k): return fx.has(k)):
				return 25
		"turtle", "capital":
			if ["hpPct", "shPct", "armor", "regenPct", "hullRegen", "hullRegenPct", "relayCover"].any(func(k): return fx.has(k)):
				return 20
		"swarm":
			if ["wingPct", "hangar", "wingHp", "wingDmg", "hive"].any(func(k): return fx.has(k)):
				return 35
		"aggro": return 35 if ["ramPct", "ramGuard", "ramHeal", "ramArc", "juggBrace", "torpPct", "torpCd", "battShots", "broadPct", "speed", "hpPct", "momPct", "momIgnite", "broadIgnite"].any(func(k): return fx.has(k)) else 0
		"kite": return 30 if ["lancePct", "lanceRange", "longAim", "ev", "turns", "aim", "shPct", "regenPct", "bracePlus", "relayCover", "lineGuard", "bastion", "sqPct", "hangar", "hullRegenPct"].any(func(k): return fx.has(k)) else 0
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
