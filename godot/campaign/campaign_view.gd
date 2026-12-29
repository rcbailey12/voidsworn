extends RefCounted
# Read-only views of the campaign for the screens (issue #344, UI rollout 1; outside audit pass 1, finding 12, Board verdict:
# "build the read-only view API with the Lime Tactical screen rollout, screen by screen").
#
# A screen asks one of these functions for what it shows and gets plain values back (numbers, strings, small dictionaries and
# arrays it may keep or change freely). Nothing here writes to the campaign, draws a random number or keeps state, so calling
# a view never changes a run, a save or parity. When a save field is renamed or reshaped, only this file has to follow it;
# the screens that read through it do not.
#
# The Hunter (Muse's check of PR 349, condition 1): every Hunter fact here starts from C.hunterRead() (issue 364, PR 399), the
# campaign's read with no side effect, and the commander it returns is handed to the campaign's own rules (hunterNodeIs,
# hunterBeh, hunterWarnLine, hunterPanelData, hunterFull, hunterMeetingLine), which resolve nothing when they are given one. This file
# never calls one of them without a commander, and never calls hunterActive or ensureHunter: those resolve the commander
# first (hunterActive migrates an old save and builds a missing record). The rules stay in campaign.gd; nothing is restated
# here. godot/campaign/test/map_readonly_test.gd proves the property itself: opening the map, the Dossier and the Map key
# never creates or changes the Hunter record, the run, the save or the random stream, even when the record is missing.
#
# The campaign map's Briefing layout (FINDINGS R165) reads: header, sector_notes, routes, stop_tip, hunter, hunter_dossier,
# purse, fleet_rows, faction_action and run_notes. Other readers move with their own screen groups.

const Rules := preload("res://rules/rules.gd")


static func finale_place_label(C, eff_map: String) -> String:
	return "Hollow Sun, " + str(C.MAP_NAME[eff_map]) if eff_map == "storm" and C.MAP_NAME.has(eff_map) else "Hollow Sun"


static func _jt(v) -> bool:
	return v != null and not (v is bool and v == false) and not (v is float and v == 0.0) and not (v is int and v == 0) and not (v is String and v == "")


# where the run is: sector, region, which jump of how many, fights so far, and who holds the sector
static func header(C) -> Dictionary:
	var R = C.RUN
	if R == null: return {}
	var m = R["map"]
	var here = C.findNode(R["pos"]) if R.get("pos") != null else null
	var region := ""
	if _jt(m.get("region")) and C.REGIONS.has(m["region"]): region = str(C.REGIONS[m["region"]]["n"])
	var F = C.FACTIONS.get(m["fac"], {})
	return {
		"sector": int(R["sector"]),
		"sector_roman": C.roman(R["sector"]),
		"region": region,
		"jump": (int(here["col"]) + 1) if here != null else 0,
		"jumps": int(m["cols"].size()),
		"fights": int(float(C.z0(R["stats"].get("battles")))),
		"map_trial": R.get("mapTrial") == true,
		"holder_fac": str(m["fac"]),
		"holder": str(F.get("n", "")),
		"holder_blurb": str(F.get("blurb", "")),
	}


# what the fleet can spend: credits and command points
static func purse(C) -> Dictionary:
	var R = C.RUN
	if R == null: return {}
	var out = {"credits": float(R["credits"]), "cp": float(C.fleetCP()), "cp_cap": C.commandCap()}
	if R.get("fac") == "chorus": out["bio"] = float(C.z0(R.get("bio")))   # issue 1178: the Chorus purse shows biomass too
	return out


# the admiral leading the run: id, doctrine
static func admiral(C) -> Dictionary:
	var R = C.RUN
	if R == null: return {}
	var A = C.ADMIRALS[R["admiral"]]
	return {"id": str(R["admiral"]), "name": str(A["n"]), "doc": str(A["doc"])}


# one row per ship in the fleet, in fleet order: the side panel's fleet list
static func fleet_rows(C) -> Array:
	var R = C.RUN
	var out: Array = []
	if R == null: return out
	var fs = C.flagshipOf()
	var hold := int(R["inventory"].size())
	for s in R["fleet"]:
		var d = C.derive(s); var T = C.HULLS[s["tpl"]]
		var hp := float(s["hp"]); var mx := maxf(1.0, float(d["maxHp"]))
		out.append({
			"uid": str(s["uid"]),
			"name": str(s["name"]),
			"flagship": fs != null and fs["uid"] == s["uid"],
			"hp": hp, "max_hp": float(d["maxHp"]), "frac": hp / mx,
			"cls": str(C.clsName(T["cls"])),
			"hull_code": _hull_code(T, str(R.get("fac", ""))),   # issue 3809: the map's fleet row silhouette
			"mk": C.roman(s["mk"]),
			"captain": str(C.rankName(s["cap"])) + " " + str(s["cap"]["full_name"]),
			"promotion": _jt(s["cap"].get("pending")),
			"free_slots": int(T["slots"]) - int(s["mods"].size()),
			"hold": hold,
			"wing_honors": C.wingHonors(s),
		})
	return out


static func _hull_code(T: Dictionary, run_fac: String) -> String:
	return str(load("res://render/hull_table.gd").code_for(str(T.get("fac", run_fac)), str(T.get("cls", ""))))


# refits waiting in the hold
static func hold_count(C) -> int:
	return int(C.RUN["inventory"].size()) if C.RUN != null else 0


# whether any captain has a promotion waiting (the fleet button then reads "Promote captains and refit")
static func promotion_waiting(C) -> bool:
	if C.RUN == null: return false
	return C.RUN["fleet"].any(func(s): return _jt(s["cap"].get("pending")))


# the flagship's aspect, or {} when the run has none
static func aspect(C) -> Dictionary:
	var R = C.RUN
	if R == null or not _jt(R.get("aspect")) or not C.ASPECTS.has(R["aspect"]): return {}
	var fs = C.flagshipOf()
	return {"ship": str(fs["name"]) if fs != null else "", "n": str(C.ASPECTS[R["aspect"]]["n"]), "d": str(C.ASPECTS[R["aspect"]]["d"])}


# ---------------------------------------------------------------- the Hunter, read only

# the commander the run is fighting now, or null (C.hunterRead: no migration, no creation, no cache write)
static func hunter_read(C) -> Variant:
	return C.hunterRead() if C.RUN != null else null


# is this stop his meeting? campaign.gd hunterNodeIs, asked of the commander already read (never without one)
static func hunter_node_is(C, n) -> bool:
	var N = hunter_read(C)
	return C.hunterNodeIs(n, N) if _jt(N) and n != null else false


# Issue 4388 (notes 015, 022, 032): read-only certainty for map diamonds without changing campaign.gd hunterNodeIs() rules or state.
# Simulates forward paths from C.availableNodes() with the same clock/strike rules as map_intel.gd hunter_walk:
# - "" when not a Hunter stop, unreachable/cut off, or every reachable path already met the Hunter earlier;
# - "certain" when immediately available (guaranteed next), or every forward path meets the Hunter at this exact stop (e.g. revived Eclipse boss);
# - "possible" when at least one forward path meets the Hunter here, but another path meets him elsewhere or earlier.
static func hunter_node_certainty(C, node, N0 = null) -> String:
	if C == null or C.RUN == null or node == null or _jt(node.get("done")):
		return ""
	var N = N0 if _jt(N0) else hunter_read(C)
	if not _jt(N) or _jt(N.get("dead")) or float(N.get("met", 0)) >= float(C.RUN["sector"]):
		return ""
	if not C.hunterNodeIs(node, N):
		return ""
	var nid := str(node["id"])
	var avail: Array = C.availableNodes()
	if avail.is_empty():
		return ""
	var by := {}
	for col in C.RUN["map"]["cols"]:
		for n in col:
			by[str(n["id"])] = n
	if not by.has(nid):
		return ""
	var next_by_id := {}
	for e in C.RUN["map"]["edges"]:
		var src := str(e[0])
		if not next_by_id.has(src):
			next_by_id[src] = []
		next_by_id[src].append(str(e[1]))
	var boss_only: bool = bool(C.hunterBossOnly(N))
	var mult: float = float(C.or_(hunter_beh(C, N).get("clock"), 1))
	var cmax := float(C.HUNTER_CLOCK)
	var start_clock := float(C.hunterClockGet())
	var start_strike := _jt(C.RUN.get("hunterStrike"))
	var c4 := float(C.RUN["map"]["cols"].size() - 3)
	var meeting_nodes := {}
	var unmet_path := false
	var visited := {}
	var queue: Array = []
	for sid in avail:
		var s := str(sid)
		if not by.has(s):
			continue
		var sk := "%s|%d|%d" % [s, int(round(start_clock * 2.0)), 1 if start_strike else 0]
		if not visited.has(sk):
			visited[sk] = true
			queue.append([s, start_clock, start_strike])
	while not queue.is_empty():
		var cur: Array = queue.pop_back()
		var cid: String = cur[0]
		var clk: float = cur[1]
		var strk: bool = cur[2]
		var cn: Dictionary = by[cid]
		var ct := str(cn["type"])
		var cdone := _jt(cn.get("done"))
		var meeting := false
		if not cdone:
			if boss_only:
				meeting = ct == "boss"
			elif ct != "boss":
				if ct != "battle" and ct != "elite":
					meeting = float(cn["col"]) == c4
				else:
					meeting = strk or float(cn["col"]) >= c4
		if meeting:
			meeting_nodes[cid] = true
			continue
		var next_clk := clk
		var next_strk := strk
		if not cdone and not boss_only and ct in ["battle", "elite"]:
			next_clk = float(C.clampv(C.jsround((clk + mult) * 2.0) / 2.0, 0, cmax))
			if next_clk >= cmax:
				next_strk = true
		var outs: Array = next_by_id.get(cid, [])
		if outs.is_empty() or ct == "boss":
			unmet_path = true
			continue
		for nxt in outs:
			var nx := str(nxt)
			if not by.has(nx):
				continue
			var nk := "%s|%d|%d" % [nx, int(round(next_clk * 2.0)), 1 if next_strk else 0]
			if not visited.has(nk):
				visited[nk] = true
				queue.append([nx, next_clk, next_strk])
	if not meeting_nodes.has(nid):
		return ""
	if avail.has(nid):
		return "certain"
	if meeting_nodes.size() == 1 and not unmet_path:
		return "certain"
	return "possible"


# his faction's behaviour table (campaign.gd hunterBeh for a commander already read)
static func hunter_beh(C, N) -> Dictionary:
	return C.hunterBeh(N) if _jt(N) else {}


# what the next win does when it fills his clock (campaign.gd hunterWarnLine); "" when it does not, or with no commander
static func hunter_warn(C, N) -> String:
	return str(C.hunterWarnLine(N)) if _jt(N) else ""


# Keep the outgoing Hunter's lesson with that commander, even if someone else
# leads the next sector. Do not imply a future encounter after the last one.
static func hunter_lesson(C, d: Dictionary) -> Array:
	var a = d.get("adapt")
	var fac = d.get("adaptFac")
	if a == null or fac == null or not C.hunterCanReturn(fac): return []
	var title := "%s adapted: %s" % [d.get("adaptWho", ""), C.hunterAdaptName(a, fac)]
	var reason := _lesson_reason(str(d.get("adaptWhy", "")))
	return [title, (reason + " " if reason != "" else "") + str(C.hunterAdaptDesc(a, fac))]


static func hunter_counter(C, N: Dictionary, a, rich := false) -> String:
	var title: String = C.hunterAdaptName(a, N["fac"])
	if rich: title = "[b]" + title + "[/b]"
	var why := _lesson_reason(C.hunterAdaptWhyLine(a, N))
	return (title + " " + str(C.hunterAdaptDesc(a, N["fac"])) + " " + why).strip_edges()


static func _lesson_reason(why: String) -> String:
	why = why.strip_edges().trim_suffix(".")
	if why == "": return ""
	if why.ends_with("own way of war"): return "Adapted from " + why + "."
	return "Learned from your fleet: " + why + "."


# The Hunter block of the briefing column: who hunts you this sector, in a name and two or three lines. {} when the run has
# no commander. status is the one line that changes: dead, his strike is coming, met this sector, or the warning that the
# next win fills his clock ("" when there is nothing to say).
static func hunter(C) -> Dictionary:
	var N = hunter_read(C)
	if not _jt(N): return {}
	var R = C.RUN
	var F = C.FACTIONS.get(N.get("fac"), {})
	var P = C.HUNTER_PERSONA.get(N.get("persona")) if N.get("persona") != null else null
	var dead := _jt(N.get("dead"))
	var met := float(C.z0(N.get("met"))) >= float(R["sector"])
	var strike := _jt(R.get("hunterStrike"))
	var status := ""
	if dead: status = str(C.hunterFull(N)) + " is dead."
	elif strike: status = str(C.hunterStrikeLine(N))
	elif met: status = "Met this sector."
	else: status = hunter_warn(C, N)
	return {
		"fac": str(N.get("fac", "")), "fac_name": str(F.get("n", "")),
		"full": str(C.hunterFull(N)), "dead": dead, "met": met, "strike": strike,
		"scars": int(float(C.z0(N.get("scars")))),
		"persona_n": str(P["n"]) if P != null else "", "persona_d": str(P["d"]) if P != null else "",
		"clock": C.hunterClockGet(), "clock_max": float(C.HUNTER_CLOCK),
		"status": status,
	}


# The Dossier: everything the old long Hunter block said, as lines of [kind, text] in the old order and wording. kind is
# "text", "warn" (what the next win will do), "head" (a caps head) or "name" (an earlier hunter's name line).
# His return, his lessons and the earlier hunters come from campaign.gd hunterPanelData (hunter_panel).
static func hunter_dossier(C) -> Array:
	var out: Array = []
	var N = hunter_read(C)
	if not _jt(N): return out
	var R = C.RUN
	var beh := hunter_beh(C, N)
	var D = hunter_panel(C, N)
	if _jt(N.get("dead")):
		out.append(["text", str(C.hunterFull(N)) + " is dead."])
		_hunter_earlier(out, D); return out
	if N.get("traits") is Array and N["traits"].size() > 0:
		var ts: Array = []
		for t in N["traits"]:
			var entry = C.BattleAPI.hunter_entry(C.HUNTER_TRAITS, t, N["fac"])
			if entry is Dictionary: ts.append("[b]" + str(entry["n"]) + "[/b] (" + str(entry["d"]).trim_suffix(".") + ")")
		if not ts.is_empty(): out.append(["text", "Strengths: " + ", ".join(PackedStringArray(ts))])
	if beh.get("strike") == "raid" and C._is_chorus():
		out.append(["text", "At full clock, raiders steal 25% of our biomass. Below 30 biomass, they can tow a non-flagship bio-ship under 25% carapace if we have at least three. Kill the commander to recover it all. Each escape adds a raider."])
	elif beh.get("d") != null: out.append(["text", str(C.hunterSay(str(beh["d"]), N))])
	var warn := hunter_warn(C, N)
	if warn != "": out.append(["warn", warn])
	var ck: float = C.hunterClockGet()
	var met := float(C.z0(N.get("met"))) >= float(R["sector"])
	var tail := (" " + str(C.hunterStrikeLine(N))) if _jt(R.get("hunterStrike")) else (" (met this sector)" if met else "")
	out.append(["text", "Hunting you: " + str(C.numstr(ck)) + "/" + str(C.numstr(C.HUNTER_CLOCK)) + tail])
	out.append(["text", str(C.hunterMeetingLine(N))])
	if _jt(beh.get("feeds")):
		var fd := int(float(C.z0(N.get("fed"))))
		out.append(["text", "Fed: " + str(fd) + " of 8" + str(C.hunterSay(" (his fleet has " + str(mini(32, 4 * fd)) + "% more hull, and every ship you lose feeds him)", N))])
	if beh.get("strike") == "raid":
		var rc := int(float(C.z0(N.get("riches"))))
		out.append(["text", "Riches: " + str(rc) + str(C.hunterSay(" (" + ("no extra ships yet" if rc == 0 else str(rc) + " extra ship" + ("s" if rc > 1 else "") + " in his fleet") + ", each escape or ship he tows adds one)", N))])
	if _jt(N.get("loot")) or _jt(N.get("held")):
		var hs: Array = []
		if _jt(N.get("loot")): hs.append(str(C.numstr(N["loot"])) + " of your " + C.hullWord())
		if _jt(N.get("held")): hs.append("the " + str(N["held"]["name"]))
		out.append(["text", str(C.hunterPr(N)["He"]) + " holds " + " and ".join(PackedStringArray(hs)) + ": it all comes back when " + str(C.hunterPr(N)["he"]) + " dies."])
	if beh.get("strike") == "duel" and _jt(N.get("honed")):
		var hn := mini(3, int(float(N["honed"])))
		out.append(["text", "Honed: " + str(hn) + " of 3" + str(C.hunterSay(" (his few ships aim " + str(3 * hn) + " better and carry " + str(10 * hn) + "% stronger shields)", N))])
	if _jt(beh.get("revive")):
		out.append(["text", "Comeback: " + ("spent, the next kill is final" if _jt(N.get("revived")) else str(C.hunterSay("his flagship rebuilds once. Destroy it again to end the chase.", N)))])
	var ws: Array = []; var unknown := 0
	for w in N["weak"]:
		if N["revealed"].has(w):
			var entry = C.BattleAPI.hunter_entry(C.HUNTER_WEAK, w, N["fac"])
			ws.append(("[b]" + str(entry["n"]) + "[/b] (" + str(entry["d"]).trim_suffix(".") + ")") if entry is Dictionary else ("[b]" + str(w) + "[/b]"))
		else: unknown += 1
	if unknown > 0: ws.append(("%d unknown" % unknown if ws.size() > 0 or unknown > 1 else "unknown") + " (win against %s to learn %s)" % [C.hunterPr(N)["him"], "one" if unknown > 1 else "it"])
	out.append(["text", "Weaknesses: " + ", ".join(PackedStringArray(ws))])
	if N["adapt"].size() > 0:
		var ad: Array = []
		for a in N["adapt"]: ad.append(hunter_counter(C, N, a, true))
		out.append(["text", "Adapted: " + " ".join(PackedStringArray(ad))])
	if _jt(N.get("last_beat")):
		out.append(["text", str(C.hunterPr(N)["He"]) + " remembers losing to your " + str(C.HUNTER_BEAT_WORD.get(N["last_beat"], N["last_beat"])) + "."])
	if str(D.get("back", "")) != "": out.append(["text", str(D["back"])])
	if D.get("lessons") is Array and D["lessons"].size() > 0: out.append(["text", "Lessons: " + " ".join(PackedStringArray(D["lessons"]))])
	_hunter_earlier(out, D)
	return out


static func _hunter_earlier(out: Array, D: Dictionary) -> void:
	if not (D.get("earlier") is Array) or D["earlier"].is_empty(): return
	out.append(["head", "Earlier hunters"])
	for E in D["earlier"]:
		out.append(["name", "[b]" + str(E["name"]) + "[/b] " + str(E["faction"])])
		out.append(["text", str(E["line"])])
		if E.get("lessons") is Array and E["lessons"].size() > 0: out.append(["text", "Lessons: " + " ".join(PackedStringArray(E["lessons"]))])


# his return, his lessons and the commanders of the sectors passed: campaign.gd hunterPanelData for a commander already read
# (the campaign decides what is shown, #122; this only asks without resolving anyone)
static func hunter_panel(C, N) -> Dictionary:
	if not _jt(N): return {}
	var D = C.hunterPanelData(N)
	return D if D is Dictionary else {}


# ---------------------------------------------------------------- the map's words

# Issue 4049 Package 2A: field repairs and the repair dock are one stop ("drydock"); old "field" nodes load as docks
const KIND_WORD := {"battle": "Fight", "elite": "Elite fight", "boss": "Flagship fight", "event": "Event", "shipyard": "Shipyard", "drydock": "Repair dock"}
const CHORUS_STOPS := {"shipyard": "Growth Cradle", "drydock": "Regrowth pool"}
const KIND_NOTE := {"shipyard": "buy, repair, upgrade", "drydock": "repair or overplate, take credits, or drill", "event": "anything can happen"}
const CHORUS_DOCK_NOTE := "regrow or overfeed, take biomass, or drill"

# The dock and the headless playtest show the same payouts, including a partial top-up at the cap.
static func repair_order(C, opt: Dictionary) -> Dictionary:
	var chorus: bool = C.RUN.get("fac") == "chorus"
	var title := ""
	var detail := ""
	match opt["order"]:
		"drill":
			title = "Synapse drill" if chorus else "Crew drill"
			detail = ("Every bio-mind gains " if chorus else "Every captain gains ") + C.numstr(opt["xp"]) + " experience."
		"overfeed":
			title = "Carapace overfeed" if chorus else "Emergency overplating"
			var layer := "temporary carapace" if chorus else "temporary hull"
			var cap: String = C.numstr(roundi(C.OVERFEED_CAP * 100)) + "%"
			if opt["overfeed"] > 0.0:
				detail = "+" + C.numstr(roundi(opt["overfeed"] * 100)) + "% " + layer + " for the next battle. Stacks up to " + cap + "."
			else:
				detail = "Already at " + cap + " " + layer + " for the next battle."
		"service", "stipend":
			title = "Full regrowth" if chorus else "Full service"
			if opt["hp"] > 0.0:
				detail = ("%s of each bio-ship's missing carapace. +%s carapace across the bio-fleet" if chorus else "%s of each ship's missing hull. +%s hull across the fleet") % [opt["rate"], C.numstr(opt["hp"])]
			if opt["order"] == "stipend":
				title = "Reserve stipend" if detail.is_empty() else ("Quick regrowth and biomass" if chorus else "Quick patch and stipend")
				detail += ("" if detail.is_empty() else " and ") + "+" + C.numstr(opt["credits"]) + " " + C.hullWord()
			detail += "."
	return {"title": title, "detail": detail}



# a faction's name inside a sentence ("the Glasswrights", "Ashfall Hullbreakers")
static func fac_in_sentence(C, fac) -> String:
	if not C.FACTIONS.has(fac): return ""
	var n := str(C.FACTIONS[fac]["n"])
	return ("the " + n.trim_prefix("The ")) if n.begins_with("The ") else n


static func _article(word: String) -> String:
	return "an" if word.substr(0, 1).to_lower() in ["a", "e", "i", "o", "u"] else "a"


# what a stop is called on the map: the encounter's name for a fight not yet fought, else its kind
static func stop_name(C, n) -> String:
	if n == null: return ""
	var t := str(n["type"])
	if t == "boss": return "Sector flagship"
	if _jt(n.get("enc")) and C.ENCOUNTERS.has(n["enc"]) and not _jt(n.get("done")): return str(C.ENCOUNTERS[n["enc"]]["n"])
	if C.RUN != null and str(C.RUN.get("fac", "")) == "chorus" and CHORUS_STOPS.has(t):
		return CHORUS_STOPS[t]
	return str(C.NODE_INFO[t]["n"]) if C.NODE_INFO.has(t) else t


# An encounter's own words with the 35% CP rout taken out, for the fights rules.gd checkEndRules never ends that way
# (issue 4482). Words that promise no rout come back unchanged: that objective still wins the fight.
static func _without_rout(d: String, win: String) -> String:
	return d.replace("Break their fleet by cutting enemy strength to 35% CP or less.", win) \
		.replace("Break their fleet (cut enemy strength to 35% CP or less).", win) \
		.replace("break their fleet (35% CP or less)", "destroy every enemy ship")


const NO_RETREAT := "You cannot retreat."   # campaign.gd can_retreat: a sector flagship fight has no way back

# One stop in words, for a route row or the map's hover tip. Everything the old fight card and the old hover card said
# about the stop itself is here; the screen decides what sits on the row and what waits one hover away.
#   kind: the stop's type; kind_word: "Fight", "Elite fight", "Flagship fight", "Event", "Shipyard", ...
#   what: one line, what it is and against whom ("Fight against a Glasswrights sliver flight", "Event: anything can happen")
#   fight: whether there is a fight; reward: the reward in words ("" when none); note: the one-line note of a stop with no fight
#   objective, arch, arch_d, mod, mod_d, shape, place: the old card's long words; hunter: the Hunter meets you here
static func stop(C, n) -> Dictionary:
	if n == null or C.RUN == null: return {}
	var t := str(n["type"])
	var done := _jt(n.get("done"))
	var h_cert := "" if done else hunter_node_certainty(C, n)
	var hunter_here := h_cert != ""   # issue 1175 / 4388: unmet Hunter on reachable, non-bypassed stops only
	var fight := t in ["battle", "elite", "boss"] or hunter_here
	var is_ch: bool = C.RUN != null and str(C.RUN.get("fac", "")) == "chorus"
	var kw: String = CHORUS_STOPS[t] if is_ch and CHORUS_STOPS.has(t) else str(KIND_WORD.get(t, t))
	var row := {"id": str(n["id"]), "kind": t, "kind_word": kw, "name": stop_name(C, n), "fight": fight, "done": done,
		"fac": "", "fac_name": "", "rival": false, "what": "", "note": "", "objective": "", "arch": "", "arch_d": "", "mod": "", "mod_d": "",
		"shape": "", "place": "", "reward": "", "reward_min": false, "hunter": false, "hunter_certain": false}
	if not fight:
		if is_ch and t == "shipyard":
			row["note"] = "grow, regrow, evolve"
			row["objective"] = "Grow bio-ships and grafts, regrow carapace, evolve Marks."
		elif is_ch and t == "drydock":
			row["note"] = CHORUS_DOCK_NOTE
			row["objective"] = "Choose regrowth, biomass or a synapse drill. At full carapace, take overfeed in place of regrowth."
		else:
			row["note"] = str(KIND_NOTE.get(t, ""))
			row["objective"] = str(C.NODE_INFO[t]["d"]) if C.NODE_INFO.has(t) else ""
		row["what"] = row["kind_word"] + ((": " + row["note"]) if row["note"] != "" else "")
		return row
	var fac = C.nodeFaction(n) if t != "boss" else C.RUN["map"]["fac"]
	row["fac"] = str(fac); row["fac_name"] = str(C.FACTIONS[fac]["n"]) if C.FACTIONS.has(fac) else ""
	row["rival"] = t == "battle" and str(fac) != str(C.RUN["map"]["fac"])
	row["hunter"] = hunter_here
	row["hunter_certain"] = h_cert == "certain"
	if t == "boss":
		# issue 1175: the flagship fight's objective and board are rolled with the map, so the stop says them before you commit
		if _jt(n.get("enc")) and C.ENCOUNTERS.has(n["enc"]):
			var d := _without_rout(str(C.ENCOUNTERS[n["enc"]]["d"]), "Destroy the command ship to win. Killing escorts does not end it.")
			row["boss_enc"] = str(C.ENCOUNTERS[n["enc"]]["n"])
			row["objective"] = str(row["boss_enc"]) + ": " + d.substr(0, 1).to_lower() + d.substr(1)
		else:
			row["objective"] = "The sector's command ship and its escort. Beat it to end the sector."
		row["objective"] += " " + NO_RETREAT
	elif not (t in ["battle", "elite"]):
		row["objective"] = str(C.hunterSay("You fight him here, then use the stop.", hunter_read(C)))
	elif _jt(n.get("enc")) and C.ENCOUNTERS.has(n["enc"]):
		row["objective"] = str(C.ENCOUNTERS[n["enc"]]["d"])
		var beh: Dictionary = C.hunterBeh(hunter_read(C)) if hunter_here else {}
		if _jt(beh.get("noFlee")) or _jt(beh.get("revive")):   # rules.gd hunterNoRout: this Hunter's fleet never breaks
			var d := _without_rout(row["objective"], "Destroy every enemy ship.")
			if d != row["objective"]: row["objective"] = "This Hunter fights to the last ship. " + d
		if n["enc"] == "break": row["objective"] += " Getting ships out pays a clean extraction bonus. Pursuers enter from the rear in rounds 3 and 5."
		if _jt(n.get("arch")) and C.ARCHETYPES.has(n["arch"]):
			var a = C.effArch(n["arch"], fac)
			if a != null and C.ARCHETYPES.has(a):
				var names = C.ARCHETYPES[a]["names"]
				row["arch"] = str(names.get(fac, names.get("meridian", "")))
				row["arch_d"] = str(C.ARCHETYPES[a]["d"])
		if _jt(n.get("mod")) and C.NODE_MODS.has(n["mod"]):
			row["mod"] = str(C.NODE_MODS[n["mod"]]["n"])
			var md_d := str(C.NODE_MODS[n["mod"]]["d"])
			row["mod_d"] = md_d.replace("credits", C.hullWord()) if is_ch else md_d
	if C.is_sector3_finale_stop(n):
		row["place"] = finale_place_label(C, C.finale_map_place(n))
	elif _jt(n.get("map")) and C.MAP_NAME.has(n["map"]): row["place"] = str(C.MAP_NAME[n["map"]])
	var who := fac_in_sentence(C, fac)
	if row["hunter"]:
		var h_read = hunter_read(C)
		if C.hunterBossOnly(h_read):
			row["what"] = "Hunter flagship rematch with " + str(C.hunterPr(h_read)["his"]) + " fleet"
			row["what_tip"] = "Flagship rematch against " + str(C.hunterFull(h_read)) + "'s fleet"
		else:
			row["what"] = "Hunter meeting: an elite fight with " + str(C.hunterPr(h_read)["his"]) + " fleet"
			row["what_tip"] = "Elite fight against " + str(C.hunterFull(h_read)) + "'s fleet"   # the tip says "The Hunter meets you here" on its own red line
	elif row["arch"] != "":
		var adj := str(row["fac_name"]).trim_prefix("The ")
		row["what"] = row["kind_word"] + " against " + _article(adj) + " " + adj + " " + str(row["arch"]).to_lower()
	else:
		row["what"] = row["kind_word"] + " against " + who
	if row["rival"] and not row["hunter"]: row["what"] += " (rival raiders)"
	# Issue 4565 (H2): the map's stop card shows this line from any stop, while a shipyard or a repair is still ahead.
	if t == "boss" and not done: row["what_tip"] = str(row["what_tip"] if row.has("what_tip") else row["what"]) + ". " + NO_RETREAT
	var rw = n.get("rw")
	if t == "boss" and not done and C.flagshipOffersKeystone():
		row["keystone"] = true
		row["reward"] = "Flagship Keystone"
	elif rw is Dictionary and not done:
		row["reward"] = reward_label(C, rw) + (" (rare or better)" if _jt(rw.get("min")) else "")
		row["reward_min"] = _jt(rw.get("min"))
		if t != "boss" or C.RUN["sector"] < 3:
			var hint := core_hint(C, rw)
			if hint != "": row["core_hint"] = hint
	if hunter_here and not (t in ["battle", "elite", "boss"]): row["reward"] = "A core's signal (rare or better)"; row["reward_min"] = true   # his elite fight pays rewardFlow's fallback: a random core's protocol, rare or better
	if (t == "elite" or (hunter_here and not (t in ["battle", "boss"]))) and not done: row["reward"] = (str(row["reward"]) + " and salvage") if row["reward"] != "" else "Salvage"
	if (t == "elite" or hunter_here) and not done:   # issue 4049 Package 3A: the elite's salvage pair, rolled with the map, or the one his fight here pays
		var names: Array = []
		for r in C.eliteRelicOffer(n): names.append(str(C.relicName(r)))
		if not names.is_empty(): row["salvage_offer"] = names
	return row


# Only describe live opportunities. A normal stop can build toward a legendary,
# but only a rare-or-better offer rolls it. A duo is possible, never promised.
static func core_hint(C, rw: Dictionary) -> String:
	var core = rw.get("p")
	if rw.get("k") != "boon" or not C.PATRONS.has(core) or core == C.RUN.get("eatenCore"): return ""
	var kit: Dictionary = C.fleetKit()
	var hints := PackedStringArray()
	var count: int = C.coreProtocolCount(core)
	var legendary = C.eligibleLegendary(core, kit) if count > 0 else null
	if legendary != null:
		if count == 1: hints.append("1 more %s opens legendary" % C.PATRONS[core]["short"])
		elif _jt(rw.get("min")): hints.append("Legendary live: " + str(C.BOONS[legendary]["n"]))
		else: hints.append("Legendary at a rare signal")
	var duos: Array = C.boonOfferDuos(core, kit)
	if not duos.is_empty():
		hints.append("Linked protocol live: " + " / ".join(PackedStringArray(duos.map(func(id): return C.BOONS[id]["n"]))))
	return " · ".join(hints)


# The elite salvage preview as one line ("" when the stop has none).
static func salvage_offer_line(row: Dictionary) -> String:
	var names: Array = row.get("salvage_offer", [])
	return ("Salvage offer: " + " or ".join(PackedStringArray(names))) if not names.is_empty() else ""


# The route rows of the briefing column: one per stop you can jump to now, numbered from the outer orbit inward (the
# stop's own place in its column, so 1, 2, 3 read across the map the way they read down the list; the number keys and the
# map markers use the same numbers). Each is stop() plus num and then: the names of the stops that route leads to, from
# the real map edges, each name once.
static func routes(C) -> Array:
	var out: Array = []
	if C.RUN == null or C.page.get("kind") != "map": return out
	var ids: Array = []
	for id in C.page["data"]["avail"]:
		if C.findNode(id) != null: ids.append(id)
	var order := {}
	for j in ids.size(): order[ids[j]] = j
	ids.sort_custom(func(a, b):
		var ya := float(C.z0(C.findNode(a).get("y"))); var yb := float(C.z0(C.findNode(b).get("y")))
		return ya < yb if ya != yb else int(order[a]) < int(order[b]))
	var i := 0
	for id in ids:
		var n = C.findNode(id)
		i += 1
		var row := stop(C, n)
		row["num"] = i
		var then: Array = []
		for e in C.RUN["map"]["edges"]:
			if e[0] != id: continue
			var nm := stop_name(C, C.findNode(e[1]))
			if nm != "" and not then.has(nm): then.append(nm)
		row["then"] = then
		out.append(row)
	return out


# where the fleet is, in words: the stop it holds, or "" before the first jump of a sector
static func here_name(C) -> String:
	if C.RUN == null or not _jt(C.RUN.get("pos")): return ""
	var n = C.findNode(C.RUN["pos"])
	if n == null: return ""
	if n["type"] != "boss" and _jt(n.get("enc")) and C.ENCOUNTERS.has(n["enc"]): return str(C.ENCOUNTERS[n["enc"]]["n"])   # issue 1175: the boss stop keeps its own name
	return stop_name(C, n)


static func condition_detail(C, cond) -> String:
	if cond == null: return ""
	if C._is_chorus():
		if cond == C.SECTOR_CONDS["scarce"]:
			return "Growth Cradle costs rise 20%. Regrowth restores 25% less. Battles yield 25% more biomass."
		return str(cond["d"]).replace("credits", "biomass")
	return str(cond["d"])

# The sector in words: who holds it, the sector condition, the rival raiders, the cores in range and the run's Heat rules.
# The header carries holder and cond; the rest sits in the Map key under "This sector".
static func sector_notes(C) -> Dictionary:
	var R = C.RUN
	if R == null: return {}
	var m = R["map"]; var F = C.FACTIONS.get(m["fac"], {})
	var cond = C.sectorCond()
	var rivals: Array = []
	if R.get("foes") is Array and R["foes"].size() >= 5:
		for f in [R["foes"][3], R["foes"][4]]:
			if C.FACTIONS.has(f): rivals.append(str(C.FACTIONS[f]["n"]).trim_prefix("The "))
	var cores: Array = []
	for p in R["patrons"]:
		if C.PATRONS.has(p):
			var sy: float = C.favourOf(p)
			var ti: int = C.favourTier(p)
			var tn: String = str(C.FAVOUR_TIERS[ti]["n"])
			var nx = C.FAVOUR_TIERS[ti + 1]["at"] if ti + 1 < C.FAVOUR_TIERS.size() else null
			cores.append({"id": p, "short": str(C.PATRONS[p]["short"]), "name": str(C.PATRONS[p]["n"]), "theme": str(C.PATRONS[p]["theme"]),
				"sync": sy, "tier": ti, "tier_name": tn, "next_at": nx, "hint": core_hint(C, {"k": "boon", "p": p})})
	var heat: Array = []
	if R.get("heat") is Array:
		for kk in R["heat"]:
			if C.HEAT.has(kk): heat.append({"n": str(C.HEAT[kk]["n"]), "d": str(C.HEAT[kk]["d"])})
	return {"holder": str(F.get("n", "")), "holder_blurb": str(F.get("blurb", "")),
		"cond_n": str(cond["n"]) if cond != null else "", "cond_d": condition_detail(C, cond),
		"rivals": rivals, "cores": cores, "heat": heat, "heat_level": float(C.heatLevel(R["heat"])) if R.get("heat") is Array and R["heat"].size() > 0 else 0.0}


# The faction action in one line: its name, what it does, its cost in short words, and whether it is used this sector or
# armed for the next battle. {} when the faction has none.
static func faction_action(C) -> Dictionary:
	var V = C.verbFor()
	if V == null: return {}
	var R = C.RUN
	var used := float(C.z0(R.get("verbUsed"))) >= float(R["sector"])
	var cost := str(C.verbCostText(V))
	var short := "Free" if cost.begins_with("Free") else cost.trim_prefix("Costs ")
	return {"n": str(V["n"]), "d": str(V["d"]), "cost": cost, "cost_short": short, "used": used, "armed": _jt(R.get("verbNext"))}


# What carries the run, for the Map key's "Your run": the admiral, the flagship's aspect, the protocols and the salvage.
static func run_notes(C) -> Dictionary:
	var R = C.RUN
	if R == null: return {}
	var boons: Array = []
	for b in R["boons"]:
		var B0 = C.BOONS[b["id"]]; var r := int(float(C.z0(b.get("r"))))
		boons.append({"n": str(B0["n"]), "tier": "Linked" if _jt(B0.get("duo")) else str(C.RARITY[r]["n"]), "d": str(C.BOON_D[b["id"]][r])})
	var relics: Array = []
	for r in R["relics"]: relics.append({"n": str(C.relicName(r)), "d": str(C.relicDesc(r))})
	var eaten = R.get("eatenCore")   # issue 4049 Package 4A: the eaten core's mutation, in words
	return {"admiral": admiral(C), "aspect": aspect(C), "boons": boons, "relics": relics, "hold": hold_count(C),
		"eaten": (str(C.PATRONS[eaten]["short"]) + ". " + str(C.coreEatText(eaten))) if (_jt(eaten) and C.PATRONS.has(eaten)) else ""}


# a reward in words ("Signal of Crucible", "Refit", "Credits", "Repairs")
static func reward_label(C, rw) -> String:
	if rw == null or not (rw is Dictionary): return ""
	if rw.get("k") == "boon" and C.PATRONS.has(rw.get("p")): return "Signal of " + str(C.PATRONS[rw["p"]]["short"])
	match rw.get("k"):
		"mod": return "Refit"
		"cred": return "Biomass" if C.RUN != null and C.RUN.get("fac") == "chorus" else "Credits"
		"repair": return "Repairs"
	return ""
