# Count the cards after the first win on 30 seeded runs. --report records the baseline on main.
extends SceneTree

const Campaign = preload("res://campaign/campaign.gd")
const JSM = preload("res://rules/battle_api.gd").JSM
const RUNS := 30
const NEXT := ["prizeConfirm", "prizeStep", "salvageStep", "takeSalvage", "rewardNext", "takeBoon", "takeMod", "takeRelic", "takePerk"]

func _init() -> void:
	var counts := {}
	var totals := {}
	var bad := 0
	for seed in range(1, RUNS + 1):
		var trace := _count(seed)
		if trace.is_empty():
			bad += 1
			continue
		for card in trace: counts[card] = counts.get(card, 0) + 1
		totals[trace.size()] = totals.get(trace.size(), 0) + 1
	print("post-win cards on %d seeded runs: %s" % [RUNS, JSON.stringify(counts)])
	print("cards per win (cards: runs): %s" % JSON.stringify(totals))
	var ok: bool = bad == 0 and counts.get("victory", 0) == RUNS
	if not OS.get_cmdline_user_args().has("--report"):
		ok = _check_repairs() and _check_batched_promotions() and ok and not counts.has("salvage") and not counts.has("promote")
	print("PASS" if ok else "FAIL")
	quit(0 if ok else 1)

func _count(seed: int, primed := false) -> Array[String]:
	var c = Campaign.new()
	var err: String = c.load_tables()
	if err != "":
		printerr(err)
		return []
	c.fixed_clock = true
	c.rng.rnd_seed(seed)
	c.newRun("vex", "voidsworn")
	if primed:   # every captain one XP short of rank 2, the first perk rank since issue 4049 Package 2A
		for s in c.RUN["fleet"]:
			s["cap"]["rank"] = 1.0; s["cap"]["xp"] = float(c.RANK_XP[2]) - 1.0
	c.mapScreen()
	c.act("enterNode", c.availableNodes()[0])
	if c.page.get("kind") != "battle":
		printerr("seed %d did not open the first battle" % seed)
		return []
	c.act("battle", "win")
	var trace: Array[String] = []
	var last := ""
	for step in range(30):
		if c.modal_d == null and c.page.get("kind") == "map" and not c.availableNodes().is_empty():
			if trace.count("promotions") > 1 or c.RUN["fleet"].any(func(s): return s["cap"]["pending"] > 0): break
			return trace
		if c.modal_d == null: break
		var kind: String = c.modal_d["kind"]
		var key := kind
		if kind == "promote":
			var ship = c.modal_d["data"]["ship"]
			key += str(ship["uid"]) + ":" + str(ship["cap"]["pending"])
		if kind == "promotions" and c.modal_d["data"]["ships"].size() != c.RUN["fleet"].filter(func(s): return s["cap"]["pending"] > 0).size(): break
		if key != last: trace.append(kind)
		last = key
		var acts: Array = c.screen_acts().filter(func(a): return a[2] == 1 and a[0] in NEXT)
		acts.sort_custom(func(a, b): return NEXT.find(a[0]) < NEXT.find(b[0]))
		if acts.is_empty(): break
		c.act(acts[0][0], acts[0][1])
	printerr("seed %d did not return to a route choice: %s" % [seed, trace])
	return []

# Issue 4049 Package 2A: one repair stop (the drydock) with three orders. An older map's "field" stop opens as the same stop.
func _check_repairs() -> bool:
	var c = Campaign.new()
	if c.load_tables() != "": return false
	c.fixed_clock = true
	var failures := 0
	for kind in ["drydock", "field"]:
		for choice in ["service", "stipend", "drill"]:
			c.rng.rnd_seed(1177)
			c.newRun("vex", "voidsworn")
			var n = c.RUN["map"]["cols"][0][0]
			n["type"] = kind
			var id: String = n["id"]
			var credits: float = c.RUN["credits"]
			var expected := []
			var hp_before := []
			var xp_before := []
			var rate: float = c.REPAIR_STOP_RATE * c.repairMult()
			if choice == "stipend": rate /= 2
			for s in c.RUN["fleet"]:
				var mx: float = c.derive(s)["maxHp"]
				s["hp"] = floor(mx / 2)
				hp_before.append(s["hp"])
				xp_before.append(float(s["cap"]["xp"]))
				expected.append(s["hp"] if choice == "drill" else s["hp"] + minf(mx - s["hp"], ceil((mx - s["hp"]) * rate)))
			c.mapScreen(); c.act("enterNode", id)
			if kind == "field":   # an older save: reopen it from its saved text so the load migrates the stop
				var txt: String = c.save_text()
				c = Campaign.new(); c.load_tables(); c.fixed_clock = true
				c.load_save_text(txt)
			c.titleScreen(); c.act("continueRun")
			if c.modal_d == null or c.modal_d["kind"] != "repair_stop" or c.screen_acts().size() != 3 or c.RUN["credits"] != credits or _fleet_hp(c) != hp_before:
				failures += 1; printerr("%s did not restore all three unpaid orders" % kind); continue
			if c.findNode(id)["type"] != "drydock":
				failures += 1; printerr("%s did not load as the one repair stop" % kind)
			c.act("repairStop", choice)
			c.act("repairStop", choice)
			var payout: int = c.REPAIR_STOP_STIPEND if choice == "stipend" else 0
			var modal_ok: bool = c.modal_d == null or (choice == "drill" and c.modal_d["kind"] == "promotions")
			if _fleet_hp(c) != expected or c.RUN["credits"] != credits + payout or not c.jt(c.findNode(id).get("done")) or not modal_ok:
				failures += 1; printerr("%s %s did not apply the expected hull and credits exactly once" % [kind, choice])
			if choice == "drill":
				for i in range(c.RUN["fleet"].size()):
					if float(c.RUN["fleet"][i]["cap"]["xp"]) != xp_before[i] + c.REPAIR_DRILL_XP:
						failures += 1; printerr("%s drill did not give captain %d exactly %d experience" % [kind, i, c.REPAIR_DRILL_XP])
	# a fleet at full hull still has a real order: full service is off, the drill is open
	c.rng.rnd_seed(1178)
	c.newRun("vex", "voidsworn")
	var m = c.RUN["map"]["cols"][0][0]
	m["type"] = "drydock"
	c.mapScreen(); c.act("enterNode", m["id"])
	var live: Array = c.screen_acts().filter(func(a): return a[0] == "repairStop" and a[2] == 1).map(func(a): return a[1])
	if c.modal_d == null or not c.jt(c.modal_d["data"].get("full")) or live.has("service") or not live.has("drill"):
		failures += 1; printerr("a full-hull fleet at the repair stop did not get the drill as its live order: %s" % str(live))
	print("repair stops: all three orders at the drydock and an old field stop, including reload and repeat click (%d failed)" % failures)
	return failures == 0

# Issue 4049 Package 2A: perks come at ranks 2 and 4, so a first win from a fresh fleet promotes nobody; a fleet one XP short
# of rank 2 gets every captain's perk on one batched promotions card.
func _check_batched_promotions() -> bool:
	var failures := 0
	for seed in range(1, 6):
		var trace := _count(seed, true)
		if trace.count("promotions") != 1:
			failures += 1; printerr("seed %d primed for rank 2 did not show exactly one promotions card: %s" % [seed, trace])
	print("batched promotions: a fleet crossing rank 2 together promotes on one card (%d failed)" % failures)
	return failures == 0

func _fleet_hp(c) -> Array:
	return c.RUN["fleet"].map(func(s): return s["hp"])
