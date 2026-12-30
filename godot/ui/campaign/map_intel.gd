extends RefCounted
# Map intel for the 3D sector map (G3, R38): the numbers behind the route planner and the danger bands. Presentation only:
# it reads the campaign state and never draws from the rules' random numbers.
#
# Danger estimates the strength of the enemy fleet against yours. The rules supply the command-point budget.
# The map accounts for unit scaling and the Hunter without rolling a roster.

const View = preload("res://campaign/campaign_view.gd")   # the Hunter is read through the view (C.hunterRead): an estimate never resolves or creates him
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
	return not C.jt(n.get("done")) and View.hunter_node_certainty(C, n) != ""

func danger(n: Dictionary) -> Dictionary:
	var hunter: bool = _meeting(n)
	var kind: String = ("elite" if _ambush_can_hit(n) else "battle") if (str(n.get("type", "")) == "battle" and not hunter and bool(C.jt(C.RUN.get("ambush")))) else ""
	return _danger(n, hunter, kind)

func _danger(n: Dictionary, hunter: bool, projected_kind: String = "") -> Dictionary:
	var t = n["type"]
	if not (t in ["battle", "elite", "boss"]) and not hunter: return {}   # issue 1175: he can hold a rest or event stop in column 4
	var R = C.TB["RAMP"]; var s = int(C.RUN["sector"])
	var kind: String = projected_kind if projected_kind != "" else str(C.battle_node_kind(n, hunter))
	var P = fleet_power()
	var mod = n.get("mod") if kind != "boss" else null
	var teaching := BattleAPI.RulesScript.is_teaching_encounter(C.node_teaching_battle(n, kind))
	var why := []   # what moved the number, for the hover card: [label, factor]
	var budget := BattleAPI.RulesScript.encounter_budget(R, C.RUN, s, float(n["col"]), kind, ai_level, func(): return P, mod, teaching, why)
	var boss_part = 0.0
	if kind == "boss":
		var fac = C.RUN["map"]["fac"]; var btpl = C.FACTIONS[fac].get("boss")
		var bcp = float(C.or_(C.HULLS[btpl].get("cp"), 6)) if btpl != null and C.HULLS.has(btpl) else 6.0
		boss_part = bcp * float(C.TB["BOSS_SCALE"][s]) * float(C.TB["BOSS_FAC"].get(fac, 1.0)) * float(C.TB["BOSS_DMG"][s]) * (1.2 if C.heatOn("h_flag") else 1.0) * 1.6
		var bm: Array = BattleAPI.RulesScript.pkg3a_boss_mult(s)
		if bm[0] != 1.0 or bm[1] != 1.0: boss_part *= float(bm[0]) * float(bm[1])
	var tough = (1.0 + 0.12 * (s - 1)) * (1.0 + 0.08 * (s - 1)) * float(R["thin"][s]) * (float(R["escort"]) if kind == "boss" else 1.0)
	var threat = budget * tough + boss_part
	if kind == "elite":
		threat *= 1.25            # the bigger half of an elite fleet are elites
		var eh := BattleAPI.RulesScript.pkg3a_elite_hull(s)
		if eh != 1.0: threat *= eh
	if mod == "veteran": threat *= 1.08; why.append(["veteran crews", 1.08])
	if C.heatOn("h_elite"): threat *= 1.08; why.append(["Threat: Veteran escorts", 1.08])
	if hunter: threat = _hunter_threat(threat, tough, why)
	var ratio = threat / max(0.5, P)
	# Issue 4907 (note_021, note_027): keep "Easy" for ordinary battles, but floor elite, boss and Hunter stops at "Even".
	var min_band := 1 if (hunter or kind in ["elite", "boss"] or t in ["elite", "boss"]) else 0
	for i in range(min_band, BANDS.size()):
		var b = BANDS[i]
		if ratio < b[0]: return {"ratio": ratio, "band": b[1], "level": i + 1, "budget": budget, "threat": threat, "power": P, "why": why}
	return {}
# The Hunter's own growth (battle.js applyHunter): damage per scar, each adaptation, his strength traits, the Chorus feeding on your
# losses (hull), Corsair riches (one cheap hull each) and the Ithar duel fleet (fewer ships, all elite: about even).
func _hunter_threat(threat: float, tough: float, why: Array) -> float:
	var N = View.hunter_read(C); var t = threat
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
	var raid = View.hunter_beh(C, N).get("strike") == "raid"   # R49: only a raider brings extra ships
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
func is_repair(n: Dictionary) -> bool: return n["type"] in ["shipyard", "drydock"] or (n.get("rw") is Dictionary and n["rw"].get("k") == "repair")
func _hunter_init() -> Dictionary:
	var N = View.hunter_read(C)
	var live: bool = bool(C.jt(N)) and not bool(C.jt(N.get("dead"))) and float(N.get("met", 0)) < float(C.RUN["sector"]) and not bool(C.hunterBossOnly(N))
	return {"met": not live, "clock": float(C.hunterClockGet()) if live else 0.0, "strike": bool(C.jt(C.RUN.get("hunterStrike"))) if live else false, "mult": float(C.or_(View.hunter_beh(C, N).get("clock"), 1)) if live else 1.0, "c4": float(C.RUN["map"]["cols"].size() - 3)}
func _hunter_step(n: Dictionary, met: bool, clock: float, strike: bool, h: Dictionary) -> Array:
	var t: String = str(n.get("type", "")); var done: bool = bool(C.jt(n.get("done"))); var meeting: bool = false
	if not met and not done and t != "boss":
		var c4: float = float(h["c4"]); var col: float = float(n["col"])
		meeting = (col == c4) if (t != "battle" and t != "elite") else (strike or col >= c4)
	if t != "boss" and (meeting or t in ["battle", "elite"]):
		if meeting: return [true, true, 0.0, false]
		if not met and not done:
			clock = float(C.clampv(C.jsround((clock + float(h["mult"])) * 2.0) / 2.0, 0, C.HUNTER_CLOCK))
			if clock >= float(C.HUNTER_CLOCK): strike = true
	return [meeting, met, clock, strike]
func _ambush_can_hit(n: Dictionary) -> bool:
	if not bool(C.jt(C.RUN.get("ambush"))) or str(n.get("type", "")) != "battle" or bool(C.jt(n.get("done"))): return false
	var target_id: String = str(n.get("id", "")); var by: Dictionary = _by_id()
	if target_id == "" or not by.has(target_id): return false
	var h: Dictionary = _hunter_init(); var visited: Dictionary = {}; var queue: Array = []; var head: int = 0
	var start_key: String = "|%d|%d|%d" % [1 if bool(h["met"]) else 0, int(round(float(h["clock"]) * 2.0)), 1 if bool(h["strike"]) else 0]
	for sid in C.availableNodes():
		var s: String = str(sid); var sk: String = s + start_key
		if by.has(s) and not visited.has(sk): visited[sk] = true; queue.append([s, bool(h["met"]), float(h["clock"]), bool(h["strike"])])
	while head < queue.size():
		var cur: Array = queue[head]; head += 1
		var cid: String = str(cur[0]); var cn: Dictionary = by[cid]; var ct: String = str(cn.get("type", ""))
		var step: Array = _hunter_step(cn, bool(cur[1]), float(cur[2]), bool(cur[3]), h)
		var consumes: bool = not bool(step[0]) and not bool(C.jt(cn.get("done"))) and ct == "battle"
		if cid == target_id and consumes: return true
		if consumes or ct == "boss": continue
		var tail: String = "|%d|%d|%d" % [1 if bool(step[1]) else 0, int(round(float(step[2]) * 2.0)), 1 if bool(step[3]) else 0]
		for nxt in _next(cid):
			var nx: String = str(nxt); var nk: String = nx + tail
			if by.has(nx) and not visited.has(nk): visited[nk] = true; queue.append([nx, bool(step[1]), float(step[2]), bool(step[3])])
	return false
func path_stats(p: Array) -> Dictionary:
	var by = _by_id()
	var h: Dictionary = _hunter_init(); var hunter_met: bool = bool(h["met"]); var clock: float = float(h["clock"]); var strike: bool = bool(h["strike"])
	var pending_ambush: bool = bool(C.jt(C.RUN.get("ambush")))
	var st = {"fights": 0, "elites": 0, "repairs": 0, "shops": 0, "events": 0, "boons": 0, "refits": 0, "credits": 0, "relics": 0, "danger": 0.0, "worst": 0, "worst_name": "None", "running": [], "repair_before_boss": false}
	for id in p:
		var n = by[id]; var t = n["type"]
		# Project the hunter clock and pending strike along this route (campaign.gd hunterNodeIs / hunterClockProjection).
		var step: Array = _hunter_step(n, hunter_met, clock, strike, h)
		var meeting: bool = bool(step[0]); hunter_met = bool(step[1]); clock = float(step[2]); strike = bool(step[3])
		if t != "boss" and (meeting or t in ["battle", "elite"]):
			# Issue 5153: one armed ambush promotes only the first unfinished non-Hunter ordinary patrol.
			var promoted: bool = pending_ambush and not meeting and not C.jt(n.get("done")) and t == "battle"
			if promoted:
				pending_ambush = false
			var kind: String = "elite" if (t == "elite" or meeting or promoted) else str(t)
			st["fights"] += 1
			if kind == "elite": st["elites"] += 1; st["relics"] += 1
			var d := _danger(n, meeting, kind)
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

# ---------------- the before-you-jump look-ahead (issue 4012, Wave 2C) ----------------
# For one stop you could jump to (or any stop still ahead): the safest and the richest way on, where the Hunter meets you,
# what the hunt clock reads after the jump, and whether a hurt fleet passes a repair stop before the flagship. Pure
# presentation (RULEBOOK 9.9): it reads the run and the Hunter through the view (C.hunterRead), never resolves or creates
# him, never draws a random number and never writes a field.

# every stop reachable from id, id included
func descendants(id: String) -> Dictionary:
	var out := {}; var pending: Array = [id]
	while not pending.is_empty():
		var x = pending.pop_back()
		if out.has(x): continue
		out[x] = true
		pending.append_array(_next(str(x)))
	return out

# The Hunter along a path, stop by stop, by campaign.gd's own rules: hunterNodeIs decides a meeting, a won fight steps the
# clock as hunterClockAdd(1) does (hunterClockProjection: his faction's pace, rounded to halves, capped at HUNTER_CLOCK, a full clock
# arms the strike while he is unmet this sector), and a meeting resets the clock and the strike (hunterAfterBattle). It assumes
# every fight is won and does not guess a meeting's result; events that move the clock are not projected. The walk ends at
# the sector flagship.
func hunter_walk(path: Array) -> Dictionary:
	var by = _by_id()
	var N = View.hunter_read(C)
	var sector := float(C.RUN["sector"])
	var alive: bool = bool(C.jt(N)) and not bool(C.jt(N.get("dead")))
	var met: float = float(N["met"]) if alive else sector
	var boss_only: bool = alive and bool(C.hunterBossOnly(N))
	var mult: float = float(C.or_(View.hunter_beh(C, N).get("clock"), 1)) if alive else 1.0
	var cmax := float(C.HUNTER_CLOCK)
	var clock: float = float(C.hunterClockGet())
	var strike: bool = bool(C.jt(C.RUN.get("hunterStrike")))
	var c4 := float(C.RUN["map"]["cols"].size() - 3)
	var out := {"steps": [], "hunter_node_id": "", "armed_id": "", "clock_now": clock, "clock_max": cmax, "alive": alive,
		"hunting": alive and met < sector}
	for id in path:
		if not by.has(id): break
		var n = by[id]; var t = str(n["type"])
		var meeting := false
		var armed := false
		if not C.jt(n.get("done")):
			if alive and met < sector:
				if boss_only: meeting = t == "boss"
				elif t != "boss":
					if t != "battle" and t != "elite": meeting = float(n["col"]) == c4
					else: meeting = strike or float(n["col"]) >= c4
			if meeting:
				if out["hunter_node_id"] == "": out["hunter_node_id"] = id
				met = sector; strike = false; clock = 0.0
			elif alive and t in ["battle", "elite"]:
				var value := float(C.clampv(C.jsround((clock + mult) * 2.0) / 2.0, 0, cmax))
				armed = value >= cmax and met < sector and not strike and not boss_only
				clock = value
				if armed:
					strike = true
					if out["armed_id"] == "": out["armed_id"] = id
		out["steps"].append({"id": id, "clock": clock, "strike": strike, "meeting": meeting, "armed": armed})
		if t == "boss": break
	return out

# Everything the map and the route rail show for one stop before you commit. {} when no way on passes it.
#   routes        routes_through(id): Safest first, Richest when it differs; each also carries its "hunter" walk
#   clock_now / clock_after / clock_max    the hunt clock now and after this stop (won), out of HUNTER_CLOCK
#   arms          this stop fills the clock and arms his strike (your next fight is his)
#   hunter_here      the Hunter meets you at this very stop (the map's filled diamond)
#   hunter_node_id   where he meets you on the safest way on ("" when he does not); hunter_ahead: that is further on
#   hunter_jumps     how many jumps from now to the meeting (this stop is jump 1 when it is a next jump)
#   repair_before_boss   a way on from here passes a repair stop before the flagship
#   hurt / warn_repair   the fleet is hurt, and no way on has a repair stop before the flagship
#   lanes         "a>b" for every lane of the shown ways (from your position); keep: every stop still reachable after it
func lookahead(id: String) -> Dictionary:
	var by = _by_id()
	if id == "" or not by.has(id): return {}
	var routes := routes_through(id)
	if routes.is_empty(): return {}
	var pos = C.RUN.get("pos")
	var lanes := {}
	var keep := descendants(id)
	var repair := false
	for did in keep:
		var dn = by.get(did)
		if dn != null and str(dn["type"]) != "boss" and not C.jt(dn.get("done")) and is_repair(dn):
			repair = true
			break
	for r in routes:
		r["hunter"] = hunter_walk(r["path"])
		var p: Array = ([pos] + r["path"]) if pos != null else r["path"]
		for i in range(p.size() - 1): lanes[str(p[i]) + ">" + str(p[i + 1])] = true
	var walk: Dictionary = routes[0]["hunter"]
	var at: int = (routes[0]["path"] as Array).find(id)
	var step: Dictionary = walk["steps"][at] if at >= 0 and at < walk["steps"].size() else {}
	var hunter_id := str(walk["hunter_node_id"])
	var hunter_at: int = (routes[0]["path"] as Array).find(hunter_id) if hunter_id != "" else -1
	var fc := fleet_condition()
	return {"id": id, "routes": routes, "clock_now": float(walk["clock_now"]), "clock_max": float(walk["clock_max"]),
		"clock_after": float(step.get("clock", walk["clock_now"])), "arms": bool(step.get("armed", false)),
		"hunter_here": bool(step.get("meeting", false)), "hunter_node_id": hunter_id, "hunter_ahead": hunter_id != "" and hunter_id != id and hunter_at > at,
		"hunter_jumps": hunter_at + 1 if hunter_at >= 0 else 0, "hunting": bool(walk["hunting"]), "alive": bool(walk["alive"]),
		"repair_before_boss": repair, "hurt": bool(fc["hurt"]), "warn_repair": bool(fc["hurt"]) and not repair,
		"fleet": fc, "lanes": lanes, "keep": keep}
