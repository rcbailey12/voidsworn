extends RefCounted
## Phase 5A. Same seed, twenty hulls and four wings in both runs. Only the casualties and firing pairs change.
const HT := preload("res://render/hull_table.gd")
const WAVES := [5, 35, 65, 95, 125, 155]
const DEATH_FRAME := 20


static func scenario() -> Dictionary:
	return {"seed": 3068, "sector": 3, "admiral": "vex", "fac": "glasswrights", "obj": "rout",
		"shape": "deadstar", "map": "open", "dep": "line", "kind": "battle",
		"fleet": ["penitent", "ascendant", "cathedral", "reliquary", "harrow", "harrow",
			"warden", "warden", "warden", "warden"],
		"enemies": ["i_song", "c_boss", "c_raider", "h_interdictor", "h_picket",
			"b_spitter", "b_drone", "i_blade", "d_harvester", "d_jackal"]}


static func live(u: Dictionary, ship) -> bool:
	return float(u.get("hp", 0)) > 0 and not u.get("dead", false) and not u.get("fled", false) \
		and not u.get("squadron", false) and ship != null and not ship.dead and not ship.gone


static func capital(u: Dictionary, ship) -> bool:
	return HT.fx_band(str(u.cls)) == "capital" and ship.death_tier == "capital"


static func select(units: Dictionary, gfx, mode: String) -> Dictionary:
	var players := []
	var enemies := []
	var capitals := []
	for id in units:
		var u: Dictionary = units[id]
		var ship = gfx.ship(id)
		if not live(u, ship):
			continue
		if capital(u, ship):
			capitals.append(id)
		if u.side == "player":
			players.append(id)
		elif u.side == "enemy":
			enemies.append(id)
	var historical := mode == "historical"
	var victims := players.slice(0, 2) + enemies.slice(0, 2) if historical else capitals.slice(0, 4)
	var heroes := players.slice(0, 3) + enemies.slice(0, 3)
	# Preserve the original first wave in comparison mode. Replace its casualties before the next wave.
	var first := [players.slice(0, 6), enemies.slice(0, 6)]
	for id in victims:
		players.erase(id)
		enemies.erase(id)
	if victims.size() != 4 or players.size() < 6 or enemies.size() < 6:
		return {}
	var survivors := [players.slice(0, 6), enemies.slice(0, 6)]
	return {"heroes": heroes, "victims": victims, "opening": first if historical else survivors,
		"survivors": survivors}


static func wound(u: Dictionary) -> Dictionary:
	var d := u.duplicate(true)
	d.sh = [0, 0, 0, 0]
	d.shp = 0
	d.hp = float(d.maxHp) * 0.45
	if not d.get("sec") is Dictionary:
		d.sec = {}
	for section in ["prow", "mid", "eng"]:
		var part: Dictionary = d.sec.get(section, {"max": 30})
		part.hp = float(part.max) * 0.30
		d.sec[section] = part
	return d


static func pending(gfx, ids: Array) -> Array:
	var busy := []
	for id in ids:
		var ship = gfx.ship(id)
		if ship != null and ship.damage_pending():
			busy.append(id)
	return busy


static func combat(b, plan: Dictionary, frame: int) -> Dictionary:
	var events := {"deaths": [], "volleys": []}
	if frame == DEATH_FRAME:
		for id in plan.victims:
			var u: Dictionary = b.VU[id]
			var ship = b.gfx.ship(id)
			if not live(u, ship):
				continue
			b.gfx.death(id, "blast")
			if ship.dead and ship.get_meta("death_cause", "") == "blast":
				events.deaths.append({"id": id, "class": u.cls, "capital": capital(u, ship)})
	if frame in WAVES:
		var pairs: Array = plan.opening if frame < DEATH_FRAME else plan.survivors
		var hits := []
		for section in ["mid", "prow", "mid", "eng"]:
			hits.append({"shield": 0, "hull": 9, "section": section, "crit": false})
		for i in 6:
			var a: String = pairs[0][i]
			var t: String = pairs[1][i]
			if not live(b.VU[a], b.gfx.ship(a)) or not live(b.VU[t], b.gfx.ship(t)):
				continue
			var kind := "battery" if i % 2 == 0 else "lance"
			var result: Dictionary = b.gfx.volley(a, kind, t, {"slot": 0, "shots": [true, true, true, true],
				"hits": hits, "quad": 1})
			if result.get("fires", []).size() == 4 and result.get("impacts", []).size() == 4 and not result.get("skipped", 0):
				events.volleys.append({"shooter": a, "target": t, "kind": kind})
	return events
