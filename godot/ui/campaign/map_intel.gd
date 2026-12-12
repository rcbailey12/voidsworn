extends RefCounted
# Map intel for the 3D sector map (G3, R38): the numbers behind the route planner and the danger bands. Presentation only:
# it reads the campaign state and never draws from the rules' random numbers.
#
# Danger estimates the strength of the enemy fleet against yours. The rules supply the command-point budget.
# The map accounts for unit scaling and the Nemesis without rolling a roster.

const View = preload("res://campaign/campaign_view.gd")   # the Nemesis is read through the view (C.nemRead): an estimate never resolves or creates him
const BattleAPI = preload("res://rules/battle_api.gd")
# The bands are words, shown with one to four pips (the Briefing build, FINDINGS R165): two channels, neither of them a colour
# (ui_spec.md 5.2). The band colours left with the tags that wore them. The cut points are unchanged (U-D re-rules them).
const BANDS := [[0.8, "Easy"], [1.05, "Even"], [1.4, "Hard"], [99.0, "Deadly"]]

var C
var ai_level := "standard"     # the battle setting (godot/main settings "ai")

func _init(campaign) -> void: C = campaign

func fleet_power() -> float:
	return BattleAPI.RulesScript.fleet_power_for(C.RUN, C.HULLS, C.RARITY, C.derive)

func _meeting(n: Dictionary) -> bool:
	return not C.jt(n.get("done")) and View.nem_node_is(C, n)

func danger(n: Dictionary) -> Dictionary:
	return _danger(n, _meeting(n))

func _danger(n: Dictionary, nem: bool) -> Dictionary:
	var t = n["type"]
	if not (t in ["battle", "elite", "boss"]) and not nem: return {}   # issue 1175: he can hold a rest or event stop in column 4
	var R = C.TB["RAMP"]; var s = int(C.RUN["sector"]); var kind = C.battle_node_kind(n, nem)
	var P = fleet_power()
	var mod = n.get("mod") if kind != "boss" else null
	var teaching := BattleAPI.RulesScript.is_teaching_encounter(C.node_teaching_battle(n, kind))
	var why := []   # what moved the number, for the hover card: [label, factor]
	var budget := BattleAPI.RulesScript.encounter_budget(R, C.RUN, s, float(n["col"]), kind, ai_level, func(): return P, mod, teaching, why)
	var boss_part = 0.0
	if kind == "boss":
		var fac = C.RUN["map"]["fac"]; var btpl = C.FACTIONS[fac].get("boss")
		var bcp = float(C.or_(C.HULLS[btpl].get("cp"), 6)) if btpl != null and C.HULLS.has(btpl) else 6.0
		var fit = max(0.55, min(1.0, P / [0.0, 6.0, 9.0, 12.0][s]))
		boss_part = bcp * float(C.TB["BOSS_SCALE"][s]) * fit * float(C.TB["BOSS_FAC"].get(fac, 1.0)) * float(C.TB["BOSS_DMG"][s]) * (1.2 if C.heatOn("h_flag") else 1.0) * 1.6
	var tough = (1.0 + 0.12 * (s - 1)) * (1.0 + 0.08 * (s - 1)) * float(R["thin"][s]) * (float(R["escort"]) if kind == "boss" else 1.0)
	var threat = budget * tough + boss_part
	if kind == "elite": threat *= 1.25            # the bigger half of an elite fleet are elites
	if mod == "veteran": threat *= 1.08; why.append(["veteran crews", 1.08])
	if C.heatOn("h_elite"): threat *= 1.08; why.append(["Threat: Veteran escorts", 1.08])
	if nem: threat = _nem_threat(threat, tough, why)
	var ratio = threat / max(0.5, P)
	for i in BANDS.size():
		var b = BANDS[i]
		if ratio < b[0]: return {"ratio": ratio, "band": b[1], "level": i + 1, "budget": budget, "threat": threat, "power": P, "why": why}
	return {}
# The Nemesis's own growth (battle.js applyNemesis): damage per scar, each adaptation, his strength traits, the Chorus feeding on your
# losses (hull), Corsair riches (one cheap hull each) and the Ithar duel fleet (fewer ships, all elite: about even).
func _nem_threat(threat: float, tough: float, why: Array) -> float:
	var N = View.nem(C); var t = threat
	if not C.jt(N): return t
	var sc = float(C.z0(N.get("scars")))
	if sc > 0: t *= 1.0 + 0.1 * sc; why.append(["his scars", 1.0 + 0.1 * sc])
	var ad = N["adapt"].size()
	if ad > 0: t *= 1.0 + 0.06 * ad; why.append(["his adaptations", 1.0 + 0.06 * ad])
	var tr = N.get("traits") if N.get("traits") is Array else []
	if tr.size() > 0:
		var k = 1.0
		for x in tr: k *= 1.12 if x == "veterans" else 1.05
		t *= k; why.append(["his strengths", k])
	var fed = min(0.32, 0.04 * float(C.z0(N.get("fed"))))
	if fed > 0: t *= 1.0 + fed; why.append(["fed on your losses", 1.0 + fed])
	var hn = min(3.0, float(C.z0(N.get("honed"))))
	if hn > 0: t *= 1.0 + 0.06 * hn; why.append(["honed", 1.0 + 0.06 * hn])
	var raid = View.nem_beh(C, N).get("strike") == "raid"   # R49: only a raider brings extra ships
	var rich = (float(C.z0(N.get("riches"))) if raid else 0.0) + (1.0 if N["adapt"].has("riches") else 0.0)
	if rich > 0:
		var add = rich * 1.2 * tough   # a cheap hull is about 1.2 command points, at this sector's toughness
		why.append(["riches: %d extra ship%s" % [int(rich), "s" if rich > 1 else ""], (t + add) / max(0.01, t)]); t += add
	return t

func band_index(name: String) -> int:
	for i in BANDS.size():
		if BANDS[i][1] == name: return i
	return -1

# ---------------- routes ----------------
func _by_id() -> Dictionary:
	var by = {}
	for c in C.RUN["map"]["cols"]:
		for n in c: by[n["id"]] = n
	return by
func _next(id: String) -> Array:
	var out = []
	for e in C.RUN["map"]["edges"]:
		if e[0] == id: out.append(e[1])
	return out
# every path from the nodes you can jump to now to the sector flagship
func all_paths() -> Array:
	var starts = C.availableNodes()
	var out = []
	for s in starts: _walk([s], out)
	return out
func _walk(p: Array, out: Array) -> void:
	var nx = _next(p[p.size() - 1])
	if nx.is_empty():
		out.append(p.duplicate()); return
	for x in nx:
		p.append(x); _walk(p, out); p.pop_back()
func is_repair(n: Dictionary) -> bool: return n["type"] in ["shipyard", "drydock", "field"] or (n.get("rw") is Dictionary and n["rw"].get("k") == "repair")
func path_stats(p: Array) -> Dictionary:
	var by = _by_id()
	var N = View.nem(C)
	var sector := float(C.RUN["sector"])
	var hunter_live: bool = bool(C.jt(N)) and not bool(C.jt(N.get("dead"))) and float(N["met"]) < sector and not bool(C.nemBossOnly(N))
	var hunter_met: bool = not hunter_live
	var clock: float = float(C.nemClockGet())
	var strike: bool = bool(C.jt(C.RUN.get("nemStrike")))
	var clock_mult := float(C.or_(View.nem_beh(C, N).get("clock"), 1)) if hunter_live else 1.0
	var c4 := float(C.RUN["map"]["cols"].size() - 3)
	var st = {"fights": 0, "elites": 0, "repairs": 0, "shops": 0, "events": 0, "boons": 0, "refits": 0, "credits": 0, "relics": 0, "danger": 0.0, "worst": 0, "worst_name": "None", "running": [], "repair_before_boss": false}
	for id in p:
		var n = by[id]; var t = n["type"]
		# Project the hunter clock and pending strike along this route (campaign.gd nemNodeIs / nemClockProjection).
		var meeting := false
		if not hunter_met and not C.jt(n.get("done")) and t != "boss":
			var col := float(n["col"])
			if t != "battle" and t != "elite":
				meeting = col == c4
			else:
				meeting = strike or col >= c4
		if t != "boss" and (meeting or t in ["battle", "elite"]):
			if meeting:
				hunter_met = true
				strike = false
			elif not hunter_met and not C.jt(n.get("done")):
				clock = float(C.clampv(C.jsround((clock + clock_mult) * 2.0) / 2.0, 0, C.NEM_CLOCK))
				if clock >= float(C.NEM_CLOCK):
					strike = true
			st["fights"] += 1
			if t == "elite" or meeting: st["elites"] += 1; st["relics"] += 1
			var d := _danger(n, meeting)
			if not d.is_empty():
				st["danger"] += d["ratio"]; var bi = band_index(d["band"])
				if bi > st["worst"] or st["worst_name"] == "None":
					st["worst"] = bi; st["worst_name"] = d["band"]
		if t == "shipyard": st["shops"] += 1
		if t == "event": st["events"] += 1
		if is_repair(n) and t != "boss": st["repairs"] += 1; st["repair_before_boss"] = true
		var rw = n.get("rw")
		if rw is Dictionary and t != "boss":
			match rw.get("k"):
				"boon": st["boons"] += 1
				"mod": st["refits"] += 1
				"cred": st["credits"] += 1
		st["running"].append({"id": id, "fights": st["fights"], "repairs": st["repairs"], "danger": st["danger"]})
	st["value"] = st["boons"] * 3 + st["relics"] * 4 + st["refits"] * 2 + st["credits"] + st["shops"] * 2 + st["events"]
	return st
# the routes through one node: the safest and the richest (one when they are the same path)
func routes_through(id: String) -> Array:
	var ps = all_paths().filter(func(p): return p.has(id))
	if ps.is_empty(): return []
	var scored = []
	for p in ps: scored.append({"path": p, "st": path_stats(p)})
	var safe = scored[0]; var rich = scored[0]
	for x in scored:
		var a = x["st"]; var b = safe["st"]
		if a["worst"] < b["worst"] or (a["worst"] == b["worst"] and (a["danger"] - a["repairs"] * 0.3) < (b["danger"] - b["repairs"] * 0.3)): safe = x
		if x["st"]["value"] > rich["st"]["value"] or (x["st"]["value"] == rich["st"]["value"] and x["st"]["danger"] < rich["st"]["danger"]): rich = x
	var out = [{"name": "Safest", "path": safe["path"], "st": safe["st"]}]
	if rich["path"] != safe["path"]: out.append({"name": "Richest", "path": rich["path"], "st": rich["st"]})
	return out
# the fleet's condition: average hull, the most damaged ship, and whether that calls for a repair stop
func fleet_condition() -> Dictionary:
	var tot = 0.0; var n = 0; var low = 1.0
	for sh in C.RUN["fleet"]:
		var f = float(sh["hp"]) / max(1.0, float(C.derive(sh)["maxHp"])); tot += f; n += 1; low = min(low, f)
	var avg = tot / max(1, n)
	return {"avg": avg, "low": low, "hurt": avg < 0.65 or low < 0.4}
