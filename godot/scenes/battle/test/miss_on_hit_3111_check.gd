extends SceneTree
# Issue 3111 (Ryan, Dec 6 2026 playtest): "i had a weapon effect say miss when it hit and did damage" and "sometimes the
# longest and furthest ship is easiest and it's not always clear why".
#   1. The battle scene groups a volley's own events after its fire event (volley_end). An ignite callout before the first
#      hit, a shooter's rider callout ("+10% flank") or a system hit between two hits ended that group early, so the volley
#      played with no hits ("Miss") while its hits landed afterwards one by one. Real rules streams, then live fires.
#   2. A torpedo volley that misses but bursts (Spread Pattern) still damages the target: it reads "Near miss", and the
#      burst's own hits stay outside the volley.
#   3. The target hover's hit breakdown (rules hitWhy) adds up to the hit chance for every gun and target on many boards.
# A bot scan of 43 rules scenarios found 25 split volleys in 3084 before the fix, one with all its hits shown as a miss.

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")

var failures := 0


func _init() -> void:
	GUARD.arm(self, "miss_on_hit_3111_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)
	else:
		print("ok    ", message)


func _hits(evs: Array, i: int) -> int:
	var n := 0
	for g in evs.slice(i + 1, BATTLE.volley_end(evs, i)):
		if g["t"] == "hit" and not g.get("shield_short", false):
			n += 1
	return n


func _hit(by: String, tgt: String, hull := 9.0) -> Dictionary:
	return {"t": "hit", "unit": by, "target": tgt, "quad": 0, "section": "prow", "shield": 0.0, "hull": hull, "crit": false}


func _run() -> void:
	# 1. Event streams copied from the bot scan (rules scenarios s10, s5, s2), cut to the volley and what follows it.
	var fire_a := {"t": "fire", "unit": "x06", "target": "x018", "kind": "battery", "shots": [true, false, true, false], "quad": 0}
	var ignite := [fire_a, {"t": "float", "unit": "x018", "text": "Flank Inferno: ignited", "color": "#ff9f3a", "dy": -28},
		{"t": "burning", "unit": "x018"}, _hit("x06", "x018"), _hit("x06", "x018", 10.0),
		{"t": "section_down", "unit": "x018", "section": "prow"}, {"t": "float", "unit": "x018", "text": "Fore destroyed"},
		{"t": "log", "text": "Chorus drone-spawn: fore destroyed."}, {"t": "float", "unit": "x018", "text": "−19 hull"},
		{"t": "log", "text": "fires Sear battery: 19 hull."}, {"t": "activation", "unit": "x07", "side": "enemy"}]
	_check(_hits(ignite, 0) == 2, "an ignite callout before the first hit keeps both hits in the volley, no Miss (got %d)" % _hits(ignite, 0))
	var fire_b := {"t": "fire", "unit": "x012", "target": "x025", "kind": "battery", "shots": [true, true, true, false], "quad": 1}
	var rider := [fire_b, _hit("x012", "x025"), {"t": "float", "unit": "x012", "text": "+10% flank", "color": "#e8c66a", "dy": -52},
		_hit("x012", "x025", 11.0), _hit("x012", "x025"), {"t": "float", "unit": "x025", "text": "−29 hull"},
		{"t": "log", "text": "Black Anvil fires Sear battery at Hullbreaker gutship: 29 hull."}, {"t": "move", "unit": "x03", "path": []}]
	_check(_hits(rider, 0) == 3, "the shooter's rider callout between hits keeps all 3 hits in the volley (got %d)" % _hits(rider, 0))
	var fire_c := {"t": "fire", "unit": "x09", "target": "x05", "kind": "battery", "shots": [true, true], "quad": 2}
	var system := [fire_c, _hit("x09", "x05", 8.0), {"t": "section_down", "section": "eng", "unit": "x05"},
		{"t": "float", "unit": "x05", "text": "Engines destroyed"}, {"t": "log", "text": "Unpaid Debt: engines destroyed."},
		{"t": "system", "text": "Engines hit", "unit": "x05"}, _hit("x09", "x05", 5.0), {"t": "float", "unit": "x05", "text": "−13 hull"},
		{"t": "fire", "unit": "x09", "target": "x08", "kind": "battery", "shots": [true], "quad": 2}]
	_check(_hits(system, 0) == 2, "a system hit after a section loss keeps the second hit in the volley (got %d)" % _hits(system, 0))
	var fire_t := {"t": "fire", "unit": "x08", "target": "x012", "kind": "torp", "shots": [false], "quad": 3, "burst": true}
	var burst := [fire_t, {"t": "float", "unit": "x012", "text": "Near miss"}, {"t": "log", "text": "all shots miss."},
		{"t": "log", "text": "Cinder torpedo burst against Cordon destroyer, catching 2 ships."}, _hit("x08", "x012", 3.0),
		{"t": "float", "unit": "x012", "text": "Spread Pattern: −3"}]
	_check(_hits(burst, 0) == 0 and BATTLE.volley_end(burst, 0) == 1, "a torpedo burst after a miss is not taken into the missed volley (end %d)" % BATTLE.volley_end(burst, 0))
	var plain := [fire_c, _hit("x09", "x05"), _hit("x09", "x05"), {"t": "float", "unit": "x05", "text": "−18 hull"}, _hit("x02", "x05")]
	_check(BATTLE.volley_end(plain, 0) == 3, "a volley never takes more hits than its shots that landed (end %d)" % BATTLE.volley_end(plain, 0))

	# Live rules: a broadside that ignites on its first hit (the s10 stream above, made certain).
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		_check(false, error)
		_done()
		return
	var R = api.R
	api.new_battle_scenario("s1", 3111)
	R.B["terrain"].clear()
	var me: Dictionary = R.alive("player")[0]
	var foe: Dictionary = R.alive("enemy")[0]
	me.merge({"q": 2, "r": 6, "facing": 0, "dead": false, "braced": false}, true)
	foe.merge({"q": 5, "r": 6, "facing": 3}, true)
	foe["hp"] = 99999; foe["maxHp"] = 99999; foe["ev"] = 0; foe["armor"] = 0; foe["shp"] = 0; R.syncShields(foe); foe["st"].erase("fire")
	var w = R.mkWeapon("battery", "F", {}); w["fired"] = false; w["cdLeft"] = 0; w["off"] = 0; w["shots"] = 3
	me["weapons"].append(w); me["aim"] = 300; me["fx"]["igniteCh"] = 1.0
	R.events_on = true; R.events.clear()
	R.fireWeapon(me, me["weapons"].size() - 1, foe)
	var evs: Array = R.events.duplicate()
	var fi := _first_fire(evs)
	var types := evs.map(func(x): return x["t"])
	var ign := fi >= 0 and str(evs[fi + 1].get("text", "")).contains("ignited")
	_check(fi >= 0 and ign and _hits(evs, fi) == 3, "a live broadside that ignites on hit 1 plays all 3 hits in its volley (ignite first %s, hits %d, events %s)" % [str(ign), _hits(evs, fi) if fi >= 0 else -1, str(evs) if not ign else str(types)])
	me["fx"].erase("igniteCh")

	# Live rules: a torpedo that misses and bursts reads "Near miss" in the rules and the battle scene alike.
	foe["st"].erase("fire")
	var tw = R.mkWeapon("torp", "F", {}); tw["fired"] = false; tw["cdLeft"] = 0; tw["off"] = 0; tw["shots"] = 1
	me["weapons"].append(tw); me["aim"] = -500; me["fx"]["spread"] = 0.5
	R.events.clear()
	R.fireWeapon(me, me["weapons"].size() - 1, foe)
	evs = R.events.duplicate()
	fi = _first_fire(evs)
	var near := evs.filter(func(x): return x["t"] == "float" and x.get("text") == "Near miss").size()
	var plain_miss := evs.filter(func(x): return x["t"] == "float" and x.get("text") == "Miss").size()
	var burst_hit := evs.filter(func(x): return x["t"] == "hit" and str(x.get("target")) == str(foe["id"])).size()
	_check(fi >= 0 and evs[fi].get("burst", false) and near == 1 and plain_miss == 0 and burst_hit == 1,
		"a missed torpedo that bursts on its target says Near miss, not Miss (burst %s, near %d, miss %d, burst hits %d)" % [str(evs[fi].get("burst") if fi >= 0 else null), near, plain_miss, burst_hit])
	me["fx"].erase("spread")
	var src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	_check(src.contains('"Near miss" if e.get("burst", false) else "Miss"'), "the battle scene's own volley label reads the burst flag")

	# 3. The hover breakdown adds up to the hit chance, for every ready gun at every enemy on 12 boards.
	var pairs := 0
	var bad := []
	var texts_bad := []
	for sc in ["s1", "s2", "s3", "s5", "s8", "s10", "s12", "s17", "s23", "s29", "s33", "s40"]:
		api.new_battle_scenario(sc, 3111)
		R = api.R
		for u in R.alive("player"):
			for x in R.alive("enemy"):
				for wpn in u["weapons"]:
					if wpn["k"] == "flak":
						continue
					var hc: float = R.hitChance(u, wpn, x)
					var sum := 0.0
					for p in R.hitWhy(u, wpn, x):
						sum += float(p["v"])
					pairs += 1
					if absf(sum - hc) > 0.5 and bad.size() < 5:
						bad.append("%s %s>%s %s: parts %.1f, hit %.1f" % [sc, u["name"], x["name"], wpn["id"], sum, hc])
					var tsum := _text_sum(R.hitWhyText(u, wpn, x))
					if tsum != int(hc) and texts_bad.size() < 5:
						texts_bad.append("%s %s: %s" % [sc, wpn["id"], R.hitWhyText(u, wpn, x)])
	_check(pairs > 200 and bad.is_empty(), "the hover breakdown adds up to the hit chance for %d gun and target pairs %s" % [pairs, str(bad)])
	_check(texts_bad.is_empty(), "the hover text's whole numbers add up to the chance it shows, for every pair %s" % str(texts_bad))

	# A worked example in the words the hover uses: a torpedo at a still frigate in a nebula.
	api.new_battle_scenario("s1", 3111)
	R = api.R
	R.B["terrain"].clear()
	var sh: Dictionary = R.alive("player")[0]
	var tg: Dictionary = R.alive("enemy")[0]
	sh.merge({"q": 2, "r": 6, "facing": 0, "aim": 0, "hexMoved": 0}, true)
	tg.merge({"q": 6, "r": 6, "facing": 3, "ev": 20, "evBuff": 0, "hexMoved": 0, "cls": "Frigate", "isSq": false}, true)
	R.B["terrain"][R.hkey(6, 6)] = "neb"
	var tq = R.mkWeapon("torp", "F", {})
	var txt: String = R.hitWhyText(sh, tq, tg)
	print("      example: ", txt)
	# Artoo on PR 3132 (d50d507a): fractional parts. Aim 1.4 and evasion 0.3 over 20 (torpedo: 0.6) show as whole numbers that add up.
	sh["aim"] = 1.4; tg["evBuff"] = 0.3
	var frac: String = R.hitWhyText(sh, tq, tg)
	print("      fractional: ", frac)
	_check(_text_sum(frac) == int(R.hitChance(sh, tq, tg)), "fractional parts still add up on screen (%s)" % frac)
	# Artoo on PR 3132 (33cb6861): the sure-hit lance against a fleet on Surge names no 95 and shows the Surge cut.
	sh["aim"] = 0; tg["evBuff"] = 0
	var lw = R.mkWeapon("lance", "F", {})
	sh["fx"]["lanceSure"] = 1
	R.B["cmdE"] = {"id": "surge", "round": R.B["round"]}
	var stxt: String = R.hitWhyText(sh, lw, tg)
	print("      sure lance on surge: ", stxt)
	_check(R.hitChance(sh, lw, tg) == 75.0 and not stxt.contains("95") and stxt.contains("Surge -20") and stxt.ends_with("= 75%") and _text_sum(stxt) == 75,
		"the sure-hit lance against a Surge fleet reads 75%% with the Surge cut named (%s)" % stxt)
	R.B.erase("cmdE"); sh["fx"].erase("lanceSure")
	_check(txt.contains("Target evasion (frigate, x1.5 against this weapon) -30") and txt.contains("Distance 4 hexes -6") and txt.contains("Target in nebula -15") and txt.contains("Target has not moved +10"),
		"the example names distance, evasion (x1.5 for torpedoes, R560), nebula and a still target in plain words")
	# run 2 (Ryan's station shot): a line through the station map's big station outlines all 19 station hexes, not one
	var sapi = API.new(); sapi.load_rules()
	sapi.new_battle_scenario("s983_station_plain", 98322)
	var SR = sapi.R
	var c: Dictionary = SR.TERRAIN_META["station"]
	var a: Dictionary = SR.alive("player")[0]; var b: Dictionary = SR.alive("enemy")[0]
	a.merge({"q": int(c.q) - 4, "r": int(c.r) + 3}, true); b.merge({"q": int(c.q) + 2, "r": int(c.r) - 1}, true)
	var lb: Array = sapi.line_blockers(a, b)
	var area: Array = sapi.blocker_area(lb)
	_check(not lb.is_empty() and lb.all(func(h): return str(h.kind) == "station") and lb.size() < 19 and area.size() == 19,
		"a shot past the station names the station and outlines its whole 19-hex body (%d on the line, %d outlined)" % [lb.size(), area.size()])
	_done()


# the whole numbers in a breakdown line before " = N%", added up
func _text_sum(txt: String) -> int:
	var body := txt.substr(0, txt.rfind(" = "))
	var sum := 0
	for bit in body.split(", "):
		var words := bit.split(" ")
		sum += int(words[words.size() - 1])
	return sum


func _first_fire(evs: Array) -> int:
	for i in evs.size():
		if evs[i]["t"] == "fire":
			return i
	return -1


func _done() -> void:
	print("miss_on_hit_3111_check: %s" % ("PASS" if failures == 0 else "%d FAIL" % failures))
	quit(1 if failures > 0 else 0)
