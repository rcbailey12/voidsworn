extends SceneTree
# Issue 3775 (Artoo on PR 3771): the rules close every volley with their own summary floats ("−N shield",
# "Shields down", "−N hull", "Critical"), and the scene already drew each of those numbers as the hits landed. This
# plays a real rules stream through the real battle loop (_play_batch, which hands each volley to _play_fire and the
# rest to _play_event) and counts every label over the target:
#   volley 1: shield damage that ends in shield_down, so "Shields down" and the shield total ride in the fire group;
#   volley 2: a critical hit ("Critical −N hull" in the scene, "−N hull" plus "Critical" from the rules);
#   volleys 3 and 4: two real hits of the same size on the same ship, both of which must show;
#   then an Arcs Warm Corona arc (Artoo at f0b7f954): its splash hit on a neighbour comes before the target's summary,
#   so the target's number must still show once and the neighbour must show its own splash number once.
# Every real number shows exactly once and no rules summary float shows on top of it.
# Real battle scene on rules scenario s1, like battle_feedback_1481_check.gd.

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")

class Probe extends "res://scenes/battle/battle.gd":
	var shown: Array = []   # every float label the scene made: {id, text}; a running total keeps its last text

	func _float(id, text: String, col: Color, dy := 0.0) -> void:
		var made := views.has(id)
		super._float(id, text, col, dy)
		if made and not floats.is_empty():
			shown.append({"id": str(id), "text": text})
			floats[-1]["rec"] = shown.size() - 1

	func _float_tally(f, id, text: String, col: Color, dy: float, quiet := false):
		var r = super._float_tally(f, id, text, col, dy, quiet)
		if r is Dictionary and r.has("rec"):
			shown[int(r["rec"])]["text"] = text
		return r

var failures := 0


func _init() -> void:
	GUARD.arm(self, "volley_float_echo_3775_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)
	else:
		print("ok    ", message)


func _done() -> void:
	print("volley_float_echo_3775_check: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


func _sum(evs: Array, key: String) -> float:
	var s := 0.0
	for e in evs:
		if e["t"] == "hit":
			s += float(e[key])
	return s


func _run() -> void:
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		_check(false, error)
		_done()
		return
	api.new_battle_scenario("s1", 3776)
	api.R.B["terrain"].clear()
	var me: Dictionary = api.R.alive("player")[0]
	var foe: Dictionary = api.R.alive("enemy")[0]
	me.merge({"q": 2, "r": 6, "facing": 0}, true)
	foe.merge({"q": 5, "r": 6, "facing": 3}, true)
	var nb: Dictionary = api.R.alive("enemy")[1]
	nb.merge({"q": 6, "r": 6, "facing": 3}, true)   # next to the target, for the Arcs Warm splash
	var b := Probe.new()
	b.cine = "off"
	b.follow = false
	b.external = true
	root.add_child(b)
	await b._begin(api)
	var t := str(foe["id"])

	# Four real volleys from the rules, one batch, as the scene gets them after a turn.
	var R = api.R
	foe["hp"] = 99999; foe["maxHp"] = 99999; foe["ev"] = 0; foe["armor"] = 0
	for s in foe["sec"]:
		foe["sec"][s]["hp"] = 99999; foe["sec"][s]["broken"] = false
	foe["shp"] = float(foe["shMax"]) * 0.08; R.syncShields(foe)   # little enough that volley 1 empties it
	var w = R.mkWeapon("battery", "F", {}); w["shots"] = 3; w["pierce"] = 0.5
	me["weapons"].append(w); me["aim"] = 300; me["dead"] = false
	var wi: int = me["weapons"].size() - 1
	var evs: Array = []
	var vols: Array = []
	R.events_on = true
	for n in 4:
		me["crit"] = 1000 if n == 1 else -1000   # no crit on 1, 3 and 4, a sure one on 2
		# volley 4 must match volley 3's hull total; each shot rolls 0.85 to 1.15 damage, so fire real volleys until one
		# does and keep only that one
		for attempt in (400 if n == 3 else 1):
			w["fired"] = false; w["cdLeft"] = 0; w["off"] = 0
			R.events.clear()
			R.fireWeapon(me, wi, foe)
			var v: Array = api.take_events()
			if n == 3 and _sum(v, "hull") != _sum(vols[2], "hull"):
				continue
			vols.append(v)
			evs.append_array(v)
			break
	if vols.size() < 4:
		_check(false, "a real volley matching volley 3's hull total turns up within 400 tries")
		b.free()
		_done()
		return
	me["crit"] = 0
	var types: Array = vols.map(func(v): return v.map(func(x): return str(x["t"]) + ("" if x["t"] != "float" else ":" + str(x["text"]))))
	print("streams: ", types)
	_check(vols[0].any(func(x): return x["t"] == "shield_down") and _sum(vols[0], "shield") > 0.0, "volley 1 drains shield and ends in shield_down")
	_check(vols[1].any(func(x): return x["t"] == "hit" and x["crit"]), "volley 2 lands a critical hit")
	var h3 := _sum(vols[2], "hull")
	_check(h3 > 0.0 and h3 == _sum(vols[3], "hull") and _sum(vols[2], "shield") == 0.0 and _sum(vols[3], "shield") == 0.0,
		"volleys 3 and 4 are two hull hits of the same size (%s and %s)" % [h3, _sum(vols[3], "hull")])
	_check(evs.filter(func(x): return x["t"] == "float" and str(x["unit"]) == t).size() >= 7, "the rules send their summary floats for every volley")

	# The pick itself: each volley claims only its own summary floats.
	var claimed := {}
	var at := 0
	for v in vols:
		var e2: Dictionary = BATTLE.volley_echoes(evs, at, BATTLE.volley_end(evs, at))
		for k in e2:
			claimed[int(k)] = e2[k]
		at += (v as Array).size()
	var kinds: Array = claimed.values()
	kinds.sort()
	_check(kinds == ["crit", "down", "hull", "hull", "hull", "hull", "shield"], "each volley claims its own summary floats once (got %s)" % str(kinds))

	# Play the batch through the real loop.
	b.shown = []
	await b._play_batch({"events": evs, "view": api.view()})
	await b.wait(3000.0)
	var over: Array = b.shown.filter(func(r): return r["id"] == t).map(func(r): return r["text"])
	print("labels over the target: ", over)
	var sh1 := int(_sum(vols[0], "shield"))
	var h1 := int(_sum(vols[0], "hull"))
	var h2 := int(_sum(vols[1], "hull"))
	var hulls: Array = over.filter(func(x): return str(x).ends_with(" hull"))
	_check(over.count("Shields down\n−%d shield" % sh1) == 1, "volley 1 shows its break and shield total once, in one label")
	_check(not over.has("Shields down") and not over.has("−%d shield" % sh1), "no second shield label from the rules summary")
	_check(over.filter(func(x): return str(x).contains("shield")).size() == 1, "one shield label in all")
	_check(hulls == ["−%d hull" % h1, "Critical −%d hull" % h2, "−%d hull" % int(h3), "−%d hull" % int(h3)],
		"each volley's hull total shows once, the critical in its own label, both real repeats kept (got %s)" % str(hulls))
	_check(not over.has("Critical") and not over.has("−%d hull" % h2), "the rules' plain critical number and Critical callout do not show on top")
	_check(over.size() == 5, "five labels in all over the target (got %d: %s)" % [over.size(), str(over)])

	# Arcs Warm: a real Corona arc volley whose splash hits the neighbour inside the volley.
	var n := str(nb["id"])
	for x in [foe, nb]:
		x["hp"] = 99999; x["maxHp"] = 99999; x["ev"] = 0; x["armor"] = 0; x["shp"] = 0.0; R.syncShields(x)
		for s in x["sec"]:
			x["sec"][s]["hp"] = 99999; x["sec"][s]["broken"] = false
	var doom = R.mkWeapon("doom", "F", {}); doom["shots"] = 1; doom["fired"] = false; doom["cdLeft"] = 0; doom["off"] = 0
	me["weapons"].append(doom); me["crit"] = -1000
	R.B["tree"] = [{"k": "arcsWarm", "key": "t3775:arcsWarm", "n": 0.25}]; R.B["volleyMul"] = {"side": "player", "m": 1}
	R.events.clear()
	R.fireWeapon(me, me["weapons"].size() - 1, foe)
	var av: Array = api.take_events()
	R.B["tree"] = []; R.B["volleyMul"] = null; me["crit"] = 0
	print("arcs warm stream: ", av.map(func(x): return str(x["t"]) + ("" if x["t"] != "float" else ":" + str(x["unit"]) + ":" + str(x["text"]))))
	var th := 0.0
	var nh := 0.0
	var splash_at := -1
	var sum_at := -1
	for k in av.size():
		var x: Dictionary = av[k]
		if x["t"] == "hit" and str(x["target"]) == t: th += float(x["hull"])
		if x["t"] == "hit" and str(x["target"]) == n:
			nh += float(x["hull"]); splash_at = k
		if x["t"] == "float" and str(x["unit"]) == t and str(x["text"]) == "−%d hull" % int(th): sum_at = k
	_check(th > 0.0 and nh > 0.0 and splash_at >= 0 and splash_at < sum_at,
		"the neighbour's splash hit comes inside the volley, before the target's summary (target %s, neighbour %s)" % [th, nh])
	b.shown = []
	await b._play_batch({"events": av, "view": api.view()})
	await b.wait(3000.0)
	var on_t: Array = b.shown.filter(func(r): return r["id"] == t).map(func(r): return r["text"])
	var on_n: Array = b.shown.filter(func(r): return r["id"] == n).map(func(r): return r["text"])
	print("labels over the target: ", on_t, " over the neighbour: ", on_n)
	_check(on_t.filter(func(x): return str(x).ends_with(" hull")) == ["−%d hull" % int(th)], "the target's hull number shows once after the splash (got %s)" % str(on_t))
	_check(on_n.filter(func(x): return str(x).ends_with(" hull")) == ["−%d hull" % int(nh)], "the neighbour shows its own splash number once (got %s)" % str(on_n))
	b.free()
	_done()
