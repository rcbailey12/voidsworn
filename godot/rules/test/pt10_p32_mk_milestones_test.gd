# Issue 4940 (PT10 P3.2): Mk II gives each hull its class milestone and Mk III adds its faction masterwork.
#   godot --headless --path godot --script res://rules/test/pt10_p32_mk_milestones_test.gd
# CLS and FAC are the approved figures, written out by hand. The table, derive(), the battle hooks and the yard answer to them.
extends SceneTree
@warning_ignore_start("untyped_declaration", "inference_on_variant", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const CLS := {"Frigate": {"turns": 1.0, "burnEv": 10.0}, "Destroyer": {"aim": 6.0, "longAim": 1.0}, "Cruiser": {"aim": 5.0, "crit": 8.0},
	"Carrier": {"spareWings": 1.0, "sqPct": 0.15}, "Battleship": {"armor": 0.05, "bracePlus": 0.1}, "Dreadnought": {"armor": 0.05, "cdMod": 1.0}}
const FAC := {"sunward": {"lineGuard": 0.1, "riposte": 15.0}, "meridian": {"stillPct": 0.15, "longAim": 1.0},
	"hullbreakers": {"ramPct": 0.35, "ramGuard": 0.5}, "chorus": {"hullRegenPct": 0.04, "huntPct": 0.15},
	"glasswrights": {"ev": 6.0, "spill": 0.25}, "eclipse": {"cdMod": 1.0, "crit": 10.0}}
var api := preload("res://rules/battle_api.gd").new()
var C := Campaign.new()
var R
var u: Dictionary
var e: Dictionary
var fails := 0

func _init() -> void:
	preload("res://tools/ci/check_guard.gd").arm(self, "pt10_p32_mk_milestones_test")
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	if not ok: fails += 1
	print(("PASS " if ok else "FAIL ") + what)

func _ship(tpl: String, mk: int) -> Dictionary:
	return {"uid": "s1", "tpl": tpl, "name": "Test", "mk": mk, "hp": 9999, "mods": [], "cap": {"perks": []}}

func _table() -> void:
	var seen := {}
	var bad := []
	for tpl: String in R.HULLS:
		var h: Dictionary = R.HULLS[tpl]
		var cls: String = "Cruiser" if tpl == "c_hulk_g" else h["cls"]
		for mk in [1, 2, 3]:
			var want := {}
			var parts := [CLS.get(cls, {}), FAC[h["fac"]]].slice(0, mk - 1) if CLS.has(cls) else []
			for part: Dictionary in parts:
				for key: String in part: want[key] = want.get(key, 0.0) + part[key]
			var d: Dictionary = R.derive(_ship(tpl, mk))
			if d["fx"] != want or not is_equal_approx(d["dmg"], 0.8 + 0.2 * mk): bad.append([tpl, mk, d["fx"], want])
			if var_to_bytes(d) != var_to_bytes(C.derive(_ship(tpl, mk))): bad.append([tpl, mk, "campaign differs"])
			if not parts.is_empty(): seen.merge({cls: 1, h["fac"]: 1})
	check(bad.is_empty() and seen.size() == 12, "each hull gets its rows at each Mark, 6 classes and 6 factions, both derives alike: %s %s" % [seen.size(), bad])
	seen.clear()
	for row: Dictionary in R.TB.MK_TRAITS.cls.values() + R.TB.MK_TRAITS.fac.values():
		seen[row.n] = 1
		for key: String in row.fx:
			var v := float(row.fx[key])
			var figure := "halved" if key == "ramGuard" else str(roundi(v * 100.0)) + "%" if v < 1.0 else str(roundi(v))
			if RegEx.create_from_string("(?<![0-9])" + figure + "(?![0-9])").search(row.d) == null: bad.append([row.n, key, "unsaid"])
			if v >= float(R.TB.FX_CAPS.get(key, 0)): bad.append([row.n, key, "at its cap, or no such effect"])
		for word in [";", "\u2013", "\u2014", "\u2212", "relic", "credit"]:
			if str(row).to_lower().contains(word): bad.append([row.n, word])
	check(bad.is_empty() and seen.size() == 12, "12 names, every figure in its words, plain text, no effect at its cap: %s" % [bad])

func _board(tpl: String, mk: int, boons := []) -> void:
	api.new_battle_scenario({"seed": 4940, "admiral": "vex", "fac_player": "sunward", "fleet": [tpl, "warden"], "fac": "meridian", "enemies": ["h_dominion"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1, "boons": boons})
	R.B["terrain"] = {}
	for x in R.B["units"]: x["dead"] = R.jt(x.get("isSq"))
	var ours: Array = R.alive("player")
	u = ours[0]
	e = R.alive("enemy")[0]
	var made: Dictionary = R.makeUnit("player", tpl, {"ship": _ship(tpl, mk), "preview": true})
	u.merge(made.merged({"id": u["id"], "q": 8, "r": 8, "facing": 0, "hexMoved": 0}, true), true)
	ours[1].merge({"q": 8, "r": 9}, true)
	e.merge({"q": 11, "r": 8, "facing": 3, "shp": 0.0, "hexMoved": 0}, true)
	R.syncShields(e)

# One reading of a hull at two Marks: the hook answers only once the milestone is there.
func _step(tpl: String, from: int, want: float, read: Callable, what: String) -> void:
	_board(tpl, from)
	var was := float(read.call())
	_board(tpl, from + 1)
	var now := float(read.call())
	check(absf(now - was - want) < 0.001, "%s Mk %d to %d: %s moves by %s (%s to %s)" % [tpl, from, from + 1, what, want, was, now])

func _gain(host: Dictionary, change: Dictionary) -> float:   # the best damage bonus any gun gets from a change to the ship or its target
	var bonus := func(): return u["weapons"].map(func(w): return R.dmgMult(u, w.merged({"dmg": 1.0, "vsCap": 1.0}, true), e, false))
	var was: Array = bonus.call()
	host.merge(change, true)
	var now: Array = bonus.call()
	return range(was.size()).map(func(i): return now[i] - was[i]).max()

func _hooks() -> void:
	_step("warden", 1, -10.0, func(): u["hexMoved"] = 3; return R.hitChance(e, e["weapons"][0], u), "enemy aim at a ship that moved 3")
	_step("reliquary", 1, 1.0, func(): return R.wingSpare(u), "spare wings")
	_step("reliquary", 1, 0.15, func(): return R.wingUnit(u, "fighter", true)["sqPct"], "wing damage")
	_step("ascendant", 1, -1.0, func(): return R.abilityCd(u), "ability cooldown")
	_step("cathedral", 1, -0.1, func(): u["braced"] = true; return R.braceMul(u), "braced hull damage")
	_step("cathedral", 2, -0.1, func(): return R.guardMul(u), "hull damage beside an ally")
	_step("d_scythe", 2, -1.0, func(): return R.abilityCd(u), "ability cooldown")
	_step("h_vanguard", 2, 0.15, func(): u["hexMoved"] = 1; return _gain(u, {"hexMoved": 0}), "battery damage from holding still")
	_step("b_razor", 2, 0.15, func(): return _gain(e, {"hp": 1.0}), "damage to a target below half hull")
	_step("i_song", 2, 0.25, func(): u["shp"] = 5.0; R.syncShields(u); R.applyHit(e, e["weapons"][0], u, 20.0, 0); return _gain(u, {"spillReady": 1}) if u.erase("spillReady") else 0.0, "the attack after its shields empty")
	var rams := [2, 3].map(func(mk): _board("c_marauder", mk); return R.ramEstimate(u, e))
	check(absf(rams[1].dmg / rams[0].dmg - 1.35) < 0.03 and absf(rams[1].recoil / rams[0].recoil - 0.5) < 0.05, "c_marauder Mk 3 rams 35% harder for half the recoil: " + str(rams))

# SPARE-CAP-3 (Ryan, Dec 28 2026): Ashgrove's Mastery I already keeps 2 spare wings, so a cap of 3 has room for Deck Scramble.
# An Epic Spore Hatch adds 2 more and shows that the cap still holds. Rows: Mk II with the Hatch, then Mk I, II and III without.
func _spare_cap() -> void:
	var seen := []
	for port in [R, C]:
		for row in [[2, [{"id": "h_hatch", "r": 2}]], [1, []], [2, []], [3, []]]:
			port.RUN = {"admiral": "ashgrove", "relics": [], "boons": row[1], "lineage": {"capstone": "ashgrove:cap:0", "mastery": 1}}
			seen.append(int(port.derive(_ship("reliquary", row[0]))["fx"]["spareWings"]))
	var aboard := [1, 2].map(func(mk): return int(R.wingSpare(R.makeUnit("player", "reliquary", {"ship": _ship("reliquary", mk), "preview": true}))))
	check(seen == [3, 2, 3, 3, 3, 2, 3, 3] and aboard == [5, 6], "Ashgrove Mastery I and a Mk II Carrier keep 3 spare wings, never more: %s, aboard %s" % [seen, aboard])
	C.RUN = null

func _counter(boons: Array) -> Array:
	_board("cathedral", 3, boons)
	u["braced"] = true
	e["weapons"] = [R.mkWeapon("autocannon", "T", {}).merged({"shots": 4, "dmg": 2, "r": 8, "opt": 8, "acc": 999, "off": 0, "fired": false, "cdLeft": 0}, true)]
	var hull := float(e["hp"])
	R.events.clear()
	R.fireWeapon(e, 0, u)
	var said: Array = R.events.filter(func(x): return x["t"] == "float" and x["unit"] == e["id"]).map(func(x): return x["text"])
	return [hull - float(e["hp"]), R.z0(R.B.get("boonStats", {}).get("i_brace")), said.has("Counter-fire: -15")]

func _yard(admiral: String, faction: String, tpl: String, stat: String, names: Array) -> void:
	C.META["admirals"][admiral] = true
	C.newRun(admiral, faction)
	C.modal_d = null
	var ship: Dictionary = C.newShip(tpl)
	C.RUN.merge({"fleet": [ship], "flagUid": ship["uid"], C.hullKey(): 5000}, true)
	C.shipyardScreen({"id": "SY-4940", "type": "shipyard", "stock": {"hulls": [], "cap": [], "mods": [], "sold": []}})
	var ui := UI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	for mk in [1, 2, 3]:
		ui.render()
		for i in 5: await process_frame
		var yard: Node = ui.page_box.get_children().filter(func(n): return not n.is_queued_for_deletion())[0]
		var tag := yard.find_child("MarkMilestones", true, false) as Label
		var tip: String = yard.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "upgradeMk")[0].tooltip_text
		check(tag == null if mk == 1 else (tag.text == " / ".join(PackedStringArray(names.slice(0, mk - 1))) and tag.tooltip_text.count(": ") >= mk - 1), "%s Mk %d: the inspector names what it holds" % [tpl, mk])
		check(tip.contains("Unlocks %s:" % names[mk - 1]) if mk < 3 else not tip.contains("Unlocks"), "%s Mk %d: the order says what it unlocks" % [tpl, mk])
		if faction == "chorus": check(not tip.to_lower().contains("credit") and not tip.contains("relic") and (mk == 3 or tip.contains("+20% carapace")), "the Chorus order keeps its own words")
		if mk == 3: break
		check(mk > 1 or ui._preview_row(C.preview_op("upgradeMk", ship["uid"]), stat)["delta"] > 0.0, tpl + ": the yard previews the milestone's " + stat)
		C.act("upgradeMk", ship["uid"])
		check(ship["mk"] == mk + 1 and str(C.toasts.back()).ends_with(": %s." % names[mk - 1]), "the toast names it: " + str(C.toasts.back()))
	ui.free()

func _run() -> void:
	root.size = Vector2i(1920, 1080)
	check(api.load_rules() == "" and C.load_tables() == "", "both sealed tables load")
	R = api.R
	C.persist_on = false
	_table()
	_hooks()
	_spare_cap()
	var bare := _counter([])
	var held := _counter([{"id": "i_brace", "r": 0}])
	check(bare == [15.0, 0, true] and held[0] == 33.0 and held[1] == 1 and not held[2], "counter-fire is credited to Iron Discipline only when the run holds it: %s %s" % [bare, held])
	await _yard("vex", "sunward", "cathedral", "armor", ["Heavy Bulkheads", "Oath-Tempered Plate"])
	await _yard("matriarch", "chorus", "b_razor", "crit", ["Line Fire-Control", "Apex Carapace"])
	preload("res://render/static_caches.gd").clear_all()
	print("pt10_p32_mk_milestones_test: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(int(fails > 0))
