# Issue #4049 Package 4A: sharpen build identity and signature payoffs, with no new systems. Every item is a rules or content
# change on the default run (no switch), so each one is checked on its own here:
#   1. Cores: a core's signal fills two cards from that core first; the ram protocols come only to a fleet that rams; the
#      flagship aspect brings its paired core into the run (no random draw, signals remapped, the opening gift's core kept);
#      the map's build lane lines, which only read the run.
#   2. Chorus: each eaten core grows its own mutation, the same in rules.gd and campaign.gd; the bladeback (b_razor) is its
#      own ship, no longer a big bud-drone; a second Carrier Pod at a Growth Cradle when the command cap has room; a shipyard
#      in the stop column before every Sector 3 flagship.
#   3. Salvage and doctrines: four pieces that bend a rule, three economy pieces retired from every drop but still kept and
#      applied when held, ten doctrines rewritten on effect keys the rules read.
#   4. The Hunter: the sector card says what he learned from your fleet; a win through one of his weaknesses pays a bonus
#      protocol offer from your strongest synced core, after the reward's own pick, kept across a save.
# Headless:
#   godot --headless --path godot --script res://campaign/test/pkg4a_4049_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const JSM := preload("res://rules/jsm.gd")
const Campaign := preload("res://campaign/campaign.gd")
const View := preload("res://campaign/campaign_view.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const CampaignTips := preload("res://ui/campaign/campaign_tips.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")

const RETIRED := ["ledger", "logbook", "salvage"]
const BENT := {"compass": ["turns", "momCrit"], "lattice": ["spill"], "armourweave": ["armor", "bracePlus"], "coils": ["critMul"]}
const DOCTRINES := ["thale", "maren", "khepra", "nekhet", "mending", "ashgrove", "reyes", "mott", "matriarch", "aelith"]
const CARRIER_DOCTRINES := ["ashgrove", "reyes", "mott", "matriarch", "aelith"]
const CHORUS_HULLS := ["b_razor", "b_drone", "b_brood"]

var fails := 0
var passed := 0
var rules_src := ""
var campaign_src := ""


func _initialize() -> void:
	GUARD.arm(self, "pkg4a_4049_check", 300.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
		print("PASS  " + what)
	else:
		fails += 1
		printerr("FAIL  " + what)


func _fresh(seed_val := 4049) -> Campaign:
	var c := Campaign.new()
	var err := c.load_tables()
	check(err == "", "campaign tables load cleanly (%s)" % err)
	c.persist_on = false
	c.fixed_clock = true
	c.rng.rnd_seed(seed_val)
	c.META = c.migrateMeta(c.defaultMeta())
	for id in c.ADMIRALS.keys():
		c.META["admirals"][id] = true
	return c


func _rules() -> Variant:
	var api := API.new()
	var err := api.load_rules()
	check(err == "", "rules load (%s)" % err)
	return api.R


func _texts(node: Node, out: Array) -> void:
	if node is Label or node is RichTextLabel or node is Button: out.append(str(node.text))
	for ch in node.get_children(): _texts(ch, out)


func _no_dash(text: String) -> bool:
	return not text.contains(String.chr(0x2014))


func _own(c: Campaign, p) -> Array:
	return c.BOONS.keys().filter(func(id): return c.BOONS[id].get("p") == p and not c.jt(c.BOONS[id].get("leg")))


func _boon_nodes(c: Campaign) -> Array:
	var out := []
	for col in c.RUN["map"]["cols"]:
		for n in col:
			if n.get("rw") is Dictionary and n["rw"].get("k") == "boon": out.append(n)
	return out


# ---------------------------------------------------------------- 1. cores
func _test_offer_floor() -> void:
	var bad := []; var seen := 0; var dupes := []
	for sd in range(1, 41):
		var c := _fresh(sd)
		c.newRun("vex", "voidsworn")
		for p in c.RUN["patrons"]:
			var own_n: int = c.boonOfferPool(p).filter(func(id): return c.BOONS[id].get("p") == p).size()
			var off: Array = c.rollBoonOffer(p, 0)
			var lead: int = off.slice(0, 2).filter(func(o): return c.BOONS[o["id"]].get("p") == p).size()
			if lead != mini(2, own_n): bad.append([sd, p, lead, own_n])
			var ids := off.map(func(o): return o["id"])
			for id in ids:
				if ids.count(id) > 1 and not dupes.has(id): dupes.append(id)
			seen += 1
	check(seen >= 100 and bad.is_empty(), "item 1: a signal's first two cards come from its own core when it has them (%d offers) %s" % [seen, str(bad.slice(0, 4))])
	check(dupes.is_empty(), "item 1: an offer never shows one protocol twice %s" % str(dupes))
	# with its legendary open, the legendary takes the third card; the two own cards stay
	var c := _fresh(4049)
	c.newRun("vex", "voidsworn")
	var lp = null
	for p in c.PATRONS.keys():
		var L = null
		for id in c.BOONS.keys():
			if c.jt(c.BOONS[id].get("leg")) and c.BOONS[id].get("p") == p: L = id
		if L != null and c.boonUseful(L, c.fleetKit()) and _own(c, p).filter(func(id): return c.boonUseful(id, c.fleetKit())).size() >= 4:
			lp = p; break
	check(lp != null, "item 1: a core with its legendary of use to the Crusade fleet")
	if lp == null: return
	c.RUN["patrons"] = [lp] + c.PATRONS.keys().filter(func(q): return q != lp).slice(0, 3)
	var useful := _own(c, lp).filter(func(id): return c.boonUseful(id, c.fleetKit()))
	c.RUN["boons"] = [{"id": useful[0], "r": 0}, {"id": useful[1], "r": 0}]
	check(c.legendaryFor(lp, 1) != null, "item 1: two held protocols open the legendary at a rare signal")
	var with_leg := 0; var bad_leg := []
	for i in range(30):
		var off: Array = c.rollBoonOffer(lp, 1)
		if off.size() >= 3 and c.jt(c.BOONS[off[2]["id"]].get("leg")): with_leg += 1
		if off.slice(0, 2).any(func(o): return c.BOONS[o["id"]].get("p") != lp): bad_leg.append(off)
	check(with_leg > 0 and bad_leg.is_empty(), "item 1: the legendary or linked slot replaces only the third card (%d of 30 legendary) %s" % [with_leg, str(bad_leg.slice(0, 2))])


func _kit_rams(c: Campaign) -> bool:
	if c.jt(c.TB["RAM_FAC"].get(c.RUN["fac"])): return true
	for s in c.RUN["fleet"]:
		if c.HULLS[s["tpl"]].get("ab") == "overburn": return true
	return false


func _test_ram_filter() -> void:
	var c := _fresh(11)
	for id in ["r_prow", "r_shock", "d_jugg", "L_rook"]:
		check(c.TB["BOON_NEED"].get(id) == "ram", "item 1: %s needs a fleet that rams" % id)
	var runs := [["vex", "voidsworn"], ["grax", "corsair"], ["matriarch", "chorus"], ["kassar", "hegemony"], ["aelith", "ithar"], ["nekhet", "deathless"]]
	for pair in runs:
		var r := _fresh(11)
		r.newRun(pair[0], pair[1])
		var rams := _kit_rams(r)
		check(r.fleetKit().has("ram") == rams, "item 1: the %s fleet %s" % [pair[1], "rams" if rams else "does not ram"])
		r.RUN["patrons"] = ["rook", "iron", "storm", "star"]; r.RUN["boons"] = []
		var pool: Array = r.boonOfferPool("rook")
		check(pool.has("r_prow") == rams and pool.has("r_shock") == rams, "item 1: the %s fleet %s the ram protocols %s" % [pair[1], "is offered" if rams else "is never offered", str(pool)])
		check(pool.has("r_burn") and pool.has("r_mom") and pool.has("r_jink"), "item 1: Rook still offers the %s fleet its other protocols" % pair[1])
	# the Ramming Rig makes any flagship a rammer
	var h := _fresh(11)
	h.newRun("kassar", "hegemony")
	h.RUN["patrons"] = ["rook", "iron", "storm", "star"]; h.RUN["boons"] = []
	h.ensureFlagship()
	h.RUN["aspect"] = "ram"
	check(h.fleetKit().has("ram") and h.boonOfferPool("rook").has("r_prow"), "item 1: the Ramming Rig opens the ram protocols to a Directorate fleet")


func _test_aspect_pairing() -> void:
	var c0 := _fresh(1)
	var aspects: Array = c0.ASPECTS.keys()
	check(aspects.size() == c0.ASPECT_CORE.size() and aspects.all(func(k): return c0.ASPECT_CORE.has(k) and c0.PATRONS.has(c0.ASPECT_CORE[k])),
		"item 1: every flagship aspect has a paired core %s" % str(c0.ASPECT_CORE))
	var i := 0
	for k in aspects:
		i += 1
		var core = c0.ASPECT_CORE[k]
		var c := _fresh(4100 + i)
		c.newRun("vex", "voidsworn")
		var others: Array = c.PATRONS.keys().filter(func(q): return q != core)
		c.RUN["patrons"] = others.slice(0, 4)
		var gift_core = c.RUN["patrons"][3]
		var gift = _own(c, gift_core)[0]
		c.RUN["giftBoon"] = gift; c.RUN["boons"] = [{"id": gift, "r": 0}]
		var gone = c.RUN["patrons"][2]
		var planted = c.RUN["map"]["cols"][1][0]
		planted["rw"] = {"k": "boon", "p": gone}
		var gift_nodes := _boon_nodes(c).filter(func(n): return n["rw"]["p"] == gift_core)
		var s0 = c.rng.rng_s
		var out = c.pairAspectCore(k)
		check(c.rng.rng_s == s0, "item 1: pairing %s draws no random number" % k)
		check(out == gone and c.RUN["patrons"][2] == core and c.RUN["patrons"].size() == 4, "item 1: %s brings %s in place of the last core that is not the gift's (%s for %s) %s" % [k, core, str(out), gone, str(c.RUN["patrons"])])
		check(c.RUN["patrons"].has(gift_core), "item 1: %s keeps the opening gift's core" % k)
		check(planted["rw"]["p"] == core and not _boon_nodes(c).any(func(n): return n["rw"]["p"] == gone), "item 1: %s moves the replaced core's signals to %s" % [k, core])
		check(gift_nodes.all(func(n): return n["rw"]["p"] == gift_core), "item 1: %s leaves other cores' signals alone" % k)
		var again: Array = c.RUN["patrons"].duplicate()
		check(c.pairAspectCore(k) == null and c.RUN["patrons"] == again, "item 1: %s with its core already in the run changes nothing" % k)
	# through the real pick: the core is in the run after Launch
	var j := 0
	for k in aspects:
		j += 1
		var p := _fresh(4200 + j)
		p.newRun("vex", "voidsworn")
		if not p._aspect_allowed(k, p.ensureFlagship()): continue
		p.ACT_pickAspect(k)
		check(p.RUN["aspect"] == k and p.RUN["patrons"].has(p.ASPECT_CORE[k]), "item 1: picking %s puts %s in the run %s" % [k, p.ASPECT_CORE[k], str(p.RUN["patrons"])])


func _test_lane_hints() -> void:
	var c := _fresh(77)
	c.newRun("vex", "voidsworn")
	var lp = null
	for p in c.PATRONS.keys():
		var L = null
		for id in c.BOONS.keys():
			if c.jt(c.BOONS[id].get("leg")) and c.BOONS[id].get("p") == p: L = id
		if L != null and c.boonUseful(L, c.fleetKit()) and _own(c, p).filter(func(id): return c.boonUseful(id, c.fleetKit())).size() >= 2:
			lp = p; break
	check(lp != null, "item 1: a lane core for the hints")
	if lp == null: return
	c.RUN["patrons"] = [lp] + c.PATRONS.keys().filter(func(q): return q != lp).slice(0, 3)
	var short := str(c.PATRONS[lp]["short"])
	var useful := _own(c, lp).filter(func(id): return c.boonUseful(id, c.fleetKit()))
	var L = null
	for id in c.BOONS.keys():
		if c.jt(c.BOONS[id].get("leg")) and c.BOONS[id].get("p") == lp: L = id
	c.RUN["boons"] = [{"id": useful[0], "r": 0}]
	check(c.laneHint(lp) == "1 more " + short + " opens its legendary", "item 1: one short of the legendary reads '%s'" % c.laneHint(lp))
	check(c.laneHints().has("1 more " + short + " opens its legendary"), "item 1: the map key carries the one-short line %s" % str(c.laneHints()))
	c.RUN["boons"].append({"id": useful[1], "r": 0})
	check(c.laneHint(lp, true) == "Can offer " + short + "'s legendary, " + str(c.BOONS[L]["n"]), "item 1: a rare signal with the legendary open names it '%s'" % c.laneHint(lp, true))
	check(not c.laneHint(lp, false).contains("legendary"), "item 1: an ordinary signal never promises the legendary '%s'" % c.laneHint(lp, false))
	check(c.laneHints().has(short + " legendary open at rare-or-better signals"), "item 1: the map key says where the legendary opens %s" % str(c.laneHints()))
	check(c.laneHints().size() <= 3 and c.laneHints().all(func(t): return _no_dash(t)), "item 1: at most three lane lines, no em dash")
	c.RUN["boons"].append({"id": L, "r": 3})
	check(not c.laneHint(lp, true).contains("legendary") and not c.laneHints().any(func(t): return t.begins_with(short + " legendary")), "item 1: a held legendary drops its lane line")
	c.RUN["eatenCore"] = lp
	check(c.laneHint(lp, true) == "", "item 1: an eaten core shows no lane")
	c.RUN["eatenCore"] = null
	c.RUN["boons"] = [{"id": useful[0], "r": 0}]
	# the route card carries the line, and reading lanes writes nothing and draws nothing
	var n = c.RUN["map"]["cols"][1][0]
	n["type"] = "battle"; n["rw"] = {"k": "boon", "p": lp}
	var before := JSM.canon(c.RUN); var s0 = c.rng.rng_s
	var row: Dictionary = View.stop(c, n)
	var notes: Dictionary = View.sector_notes(c)
	for p in c.PATRONS.keys():
		c.laneHint(p); c.laneHint(p, true)
	check(row.get("lane") == c.laneHint(lp, false), "item 1: the stop card shows its lane '%s'" % str(row.get("lane")))
	check(notes.get("lanes") == c.laneHints(), "item 1: the sector notes carry the lane lines")
	check(JSM.canon(c.RUN) == before and c.rng.rng_s == s0, "item 1: reading lanes changes no run state and draws no random number")
	# the map key shows the lines
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = c
	ui.teaching = CampaignTips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui.set_process(false)
	ui.use_3d_map = false
	ui.map3d.intel = MapIntel.new(c)
	c.mapScreen()
	ui.render()
	var key: Control = ui._map_key()
	var texts := []
	_texts(key, texts)
	var all := "\n".join(PackedStringArray(texts))
	check(all.contains("Build lanes") and all.contains("1 more " + short + " opens its legendary"), "item 1: the Map key shows the build lanes")
	key.free()
	ui.queue_free()


# ---------------------------------------------------------------- 2. Chorus
func _chorus(seed_val: int) -> Campaign:
	var c := _fresh(seed_val)
	c.newRun("matriarch", "chorus")
	return c


func _test_core_eat() -> void:
	var c := _chorus(5)
	var R = _rules()
	check(JSM.canon(c.TB["CORE_EAT_FX"]) == JSM.canon(R.TB["CORE_EAT_FX"]), "item 2: CORE_EAT_FX is the same in both table files")
	check(c.TB["CORE_EAT_FX"].size() == 6 and c.PATRONS.keys().all(func(p): return c.TB["CORE_EAT_FX"].has(p)), "item 2: every core has its mutation")
	var fxs := {}
	for p in c.TB["CORE_EAT_FX"].keys():
		var row: Dictionary = c.TB["CORE_EAT_FX"][p]
		fxs[JSM.canon(row["fx"])] = true
		for key in row["fx"].keys():
			check(rules_src.contains("\"" + key + "\""), "item 2: %s's mutation key %s is read by rules.gd" % [p, key])
		check(_no_dash(str(row["d"])) and _no_dash(str(row["n"])), "item 2: %s's mutation text has no em dash" % p)
		check(c.coreEatText(p) == str(row["n"]) + ": " + str(row["d"]), "item 2: the eat choice says %s's mutation" % p)
	check(fxs.size() == 6, "item 2: six different mutations")
	var want := {"iron": ["hpPct", "armor"], "storm": ["speed", "ev"], "hunger": ["sqPct", "hullRegenPct"], "star": ["aim", "longAim"], "rook": ["speed", "ramPct"], "ember": ["dmgPct", "crit"]}
	for p in want:
		var ks: Array = c.TB["CORE_EAT_FX"][p]["fx"].keys(); ks.sort()
		var w: Array = want[p].duplicate(); w.sort()
		check(ks == w, "item 2: %s grows %s %s" % [p, str(w), str(ks)])
	# both derives agree for every core on every Chorus hull, and each mutation changes the ship
	R.RUN = c.RUN
	for p in c.TB["CORE_EAT_FX"].keys():
		for tpl in CHORUS_HULLS:
			var ship: Dictionary = c.newShip(tpl)
			c.RUN["eatenCore"] = null
			var plain := JSM.canon(c.derive(ship))
			c.RUN["eatenCore"] = p
			var cd := JSM.canon(c.derive(ship)); var rd := JSM.canon(R.derive(ship))
			check(cd == rd, "item 2: rules and campaign derive agree for %s eaten on %s" % [p, tpl])
			check(cd != plain, "item 2: eating %s changes %s" % [p, tpl])
	c.RUN["eatenCore"] = "hunger"
	var brood: Dictionary = c.newShip("b_brood")
	var d: Dictionary = c.derive(brood)
	c.RUN["eatenCore"] = null
	var d0: Dictionary = c.derive(brood)
	check(float(d["maxHp"]) == float(d0["maxHp"]) and float(c.z0(d["fx"].get("sqPct"))) > float(c.z0(d0["fx"].get("sqPct"))), "item 2: Calyx's brood hunger feeds the spore wings, not the hull")
	# a non-Chorus ship never mutates
	c.RUN["eatenCore"] = "iron"
	var steel: Dictionary = c.newShip("penitent")
	var sd := JSM.canon(c.derive(steel))
	c.RUN["eatenCore"] = null
	check(sd == JSM.canon(c.derive(steel)), "item 2: a captured metal hull does not grow the mutation")
	# an unknown core keeps the old growth
	c.RUN["eatenCore"] = "nobody"
	var drone: Dictionary = c.newShip("b_drone")
	check(c.coreEatFx(drone) == [{"hpPct": float(c.TB["CORE_EAT_HULL"])}], "item 2: a core with no row keeps the old +10% carapace")
	c.RUN["eatenCore"] = null
	# Package 1A's protection stays: the gift's core and a synced core cannot be eaten
	var e := _chorus(6)
	e.RUN["sector"] = 3; e.RUN["patrons"] = ["iron", "storm", "hunger", "rook"]; e.RUN["boons"] = []
	e.META["favour"] = {"iron": 0.0, "storm": 0.0, "hunger": 0.0, "star": 0.0, "rook": 15.0, "ember": 0.0}
	e.RUN["giftBoon"] = _own(e, "iron")[0]
	var el: Array = e.coreEatEligible()
	check(not el.has("iron") and not el.has("rook") and el.has("storm") and el.has("hunger"), "item 2: the gift's core and a synced core stay off the menu %s" % str(el))


func _test_razor_and_pod() -> void:
	var c := _chorus(7)
	var R = _rules()
	var razor: Dictionary = c.HULLS["b_razor"]; var drone: Dictionary = c.HULLS["b_drone"]
	check(JSM.canon(razor) == JSM.canon(R.HULLS["b_razor"]), "item 2: the bladeback is the same in both table files")
	check(razor["ab"] == "overburn" and drone["ab"] == "frenzy", "item 2: the bladeback burns in (Overburn), the bud-drone frenzies")
	check(int(razor["tn"]) == 3 and float(razor["ar"]) == 0.25 and razor["cls"] != drone["cls"], "item 2: the bladeback is a turning, armored cruiser, not a big drone")
	check(JSM.canon(razor["w"]) == JSM.canon([["tendril", "T"], ["bioplasma", "F"]]), "item 2: the bladeback keeps its weapons and hard points")
	for vid in ["b_razor_s", "b_razor_e"]:
		if c.HULLS.has(vid): check(c.HULLS[vid].get("ab") == "frenzy", "item 2: the %s variant keeps its own Frenzy" % vid)
	# the second Carrier Pod: on when the command cap has room for it, after the draw
	var yard := {"id": "pkgyard", "type": "shipyard", "col": 2}
	var room := _chorus(31)
	var tight := _chorus(31)
	check(room.RUN["fleet"].any(func(s): return s["tpl"] == "b_brood"), "item 2: the Matriarch flies a Carrier Pod")
	room.RUN["cpCap"] = room.fleetCP() + 10.0
	tight.RUN["cpCap"] = tight.fleetCP() + 4.0
	var rs: Dictionary = room.shipyardStock(yard.duplicate())
	var ts: Dictionary = tight.shipyardStock(yard.duplicate())
	var rh: Array = rs["hulls"]; var th: Array = ts["hulls"]
	check(rh.has("b_brood") and rh.slice(0, rh.size() - 1) == th and not th.has("b_brood"), "item 2: room for 5 points adds a Carrier Pod, a tight cap does not %s %s" % [str(rh), str(th)])
	check(room.rng.rng_s == tight.rng.rng_s, "item 2: the extra pod costs no random number")
	var metal := _fresh(31)
	metal.newRun("vex", "voidsworn")
	metal.RUN["cpCap"] = metal.fleetCP() + 10.0
	check(not metal._second_pod_on(["warden"]), "item 2: only the Chorus grows a second pod")


func _test_s3_shipyard() -> void:
	var miss := []
	for sd in range(1, 61):
		var c := _fresh(sd)
		c.newRun("vex", "voidsworn")
		c.RUN["sector"] = 3
		var m: Dictionary = c.genSector(3)
		var cols: Array = m["cols"]
		var late: Array = cols[cols.size() - 2]
		if not late.any(func(n): return n["type"] == "shipyard"): miss.append(sd)
	check(miss.is_empty(), "item 2: every Sector 3 map has a shipyard in the column before the flagship (60 seeds) %s" % str(miss))


# ---------------------------------------------------------------- 3. salvage and doctrines
func _test_relics() -> void:
	var c := _fresh(9)
	var R = _rules()
	for r in BENT:
		var row: Dictionary = c.RELICS[r]
		var ks: Array = row["fx"].keys(); ks.sort()
		var w: Array = BENT[r].duplicate(); w.sort()
		check(ks == w, "item 3: %s bends a rule with %s %s" % [r, str(w), str(ks)])
		for key in ks:
			check(rules_src.contains("\"" + key + "\""), "item 3: %s's key %s is read by rules.gd" % [r, key])
		check(JSM.canon(row) == JSM.canon(R.TB["RELICS"][r]), "item 3: %s is the same in both table files" % r)
		check(_no_dash(str(row["d"])), "item 3: %s's text has no em dash" % r)
	check(c.RELICS["compass"]["fx"].get("speed") == null, "item 3: the compass no longer adds speed")
	c.newRun("kassar", "hegemony")
	check(c.relicUseful("coils"), "item 3: the coils serve any fleet, abilities or not")
	for r in RETIRED:
		check(c.RELICS.has(r) and R.TB["RELICS"].has(r), "item 3: %s stays in RELICS for runs that hold it" % r)
		check(not c.relicDrops(r), "item 3: %s never drops" % r)
		check(c.TB["LATE_SHOP"]["skip"].has(r), "item 3: the late market skips %s" % r)
	check(c.relicDrops("ledger2") or not c.relicUseful("ledger2"), "item 3: the Black Fleet Ledger still drops")
	# random relics, elite and flagship vaults never pay a retired piece
	var got := {}
	for sd in range(1, 41):
		var d := _fresh(sd)
		d.newRun("vex", "voidsworn")
		for i in range(6):
			var r = d.randomRelic()
			if r != null: got[r] = true; d.RUN["relics"].append(r)
		var n = d.RUN["map"]["cols"][2][0]
		d.RUN["pos"] = n["id"]; d.RUN["curNode"] = n["id"]
		d.RUN["relics"] = []
		d.rewardFlow({"cfg": {"kind": "elite", "node": n["id"], "col": n["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
		for r in d.W.get("relicChoice", []): got[r] = true
	check(not RETIRED.any(func(r): return got.has(r)) and got.has("ledger2"), "item 3: no retired piece drops across 40 runs, the Black Fleet Ledger does %s" % str(got.keys()))
	# a held piece still pays
	var h := _fresh(10)
	h.newRun("vex", "voidsworn")
	h.RUN["relics"] = ["logbook", "ledger"]
	var rf: Dictionary = h.runFx()
	check(is_equal_approx(float(rf.get("xpPct", 0)), 0.3) and is_equal_approx(float(rf.get("credPct", 0)), 0.25), "item 3: a held Logbook and Ledger still pay %s" % str(rf))


func _test_doctrines() -> void:
	var c := _fresh(12)
	var R = _rules()
	var seen := {}
	for id in c.ADMIRALS.keys():
		var key := JSM.canon(c.ADMIRALS[id]["fx"])
		check(not seen.has(key), "item 3: %s's doctrine is its own (%s matches %s)" % [id, key, str(seen.get(key, "-"))])
		seen[key] = id
	for id in DOCTRINES:
		var A: Dictionary = c.ADMIRALS[id]
		check(JSM.canon(A) == JSM.canon(R.TB["ADMIRALS"][id]), "item 3: %s is the same in both table files" % id)
		check(JSM.canon(c.TB["MASTERY_I_FX"][id]) == JSM.canon(R.TB["MASTERY_I_FX"][id]), "item 3: %s's first mastery is the same in both table files" % id)
		var ks: Array = A["fx"].keys(); ks.sort()
		var mk: Array = c.TB["MASTERY_I_FX"][id].keys(); mk.sort()
		check(ks == mk, "item 3: %s's first mastery sharpens the same doctrine %s %s" % [id, str(ks), str(mk)])
		for key in ks:
			check(rules_src.contains("\"" + key + "\"") or campaign_src.contains("\"" + key + "\""), "item 3: %s's key %s is read by the rules" % [id, key])
			var base := float(A["fx"][key]); var up := float(c.TB["MASTERY_I_FX"][id][key])
			check(up >= base, "item 3: %s's mastery never lowers %s (%s to %s)" % [id, key, str(base), str(up)])
		check(str(A["doc"]).length() <= 26 and _no_dash(str(A["doc"])) and _no_dash(str(A["d"])), "item 3: %s's doctrine reads short and clean '%s'" % [id, A["doc"]])
	check(JSM.canon(c.ADMIRALS["mending"]["fx"]) != JSM.canon(c.ADMIRALS["nekhet"]["fx"]), "item 3: the Mending Throng and Nekhet no longer share a doctrine")
	var carrier := {}
	for id in CARRIER_DOCTRINES: carrier[JSM.canon(c.ADMIRALS[id]["fx"])] = id
	check(carrier.size() == CARRIER_DOCTRINES.size(), "item 3: the five carrier doctrines differ")
	check(c.ADMIRALS["thale"]["fx"].has("bracePlus") and c.ADMIRALS["maren"]["fx"].has("lineGuard") and c.ADMIRALS["khepra"]["fx"].has("relayCover"), "item 3: the line holders each own a guard rule")


# ---------------------------------------------------------------- 4. the Hunter
func _test_hunter_trip() -> void:
	var R = _rules()
	R.B = {"nem": {"weak": ["torp", "slow"], "revealed": [], "fac": "hegemony"}, "log": [], "round": 2, "units": []}
	R.nemTrip("slow")
	check(R.B.get("nemUsed") == null, "item 4: slow is never a weakness you used")
	R.nemTrip("torp"); R.nemTrip("torp")
	check(R.B.get("nemUsed") == ["torp"], "item 4: the rules record a used weakness once %s" % str(R.B.get("nemUsed")))
	R.nemTrip("ion")
	check(R.B.get("nemUsed") == ["torp"], "item 4: a weakness he does not have is not recorded")
	# a known weakness counts too
	R.B = {"nem": {"weak": ["torp"], "revealed": ["torp"], "fac": "hegemony"}, "log": [], "round": 2, "units": []}
	R.nemTrip("torp")
	check(R.B.get("nemUsed") == ["torp"] and R.B.get("nemFound", []).is_empty(), "item 4: a weakness already known still counts as used, and is not found again")


func _hunter_run(seed_val: int) -> Campaign:
	var c := _fresh(seed_val)
	c.newRun("vex", "voidsworn")
	c.RUN["patrons"] = ["iron", "storm", "star", "ember"]
	c.META["favour"] = {"iron": 2.0, "storm": 9.0, "star": 9.0, "ember": 0.0}
	c.RUN["boons"] = [{"id": _own(c, "star")[0], "r": 0}]
	return c


func _test_hunter_payoff() -> void:
	var c := _hunter_run(21)
	check(c.nemBonusCore() == "star", "item 4: the strongest synced core answers, most protocols breaking a tie (%s)" % str(c.nemBonusCore()))
	c.RUN["eatenCore"] = "star"
	check(c.nemBonusCore() == "storm", "item 4: an eaten core never answers")
	c.RUN["eatenCore"] = null
	var N = c.nemActive()
	var w = N["weak"].filter(func(k): return k != "slow")[0]
	var lines: Array = c.nemAfterBattle("win", false, {"used": [w], "found": []})
	check(c.RUN.get("nemBonus") == "star" and lines.any(func(l): return str(l).begins_with("Weakness exploited: ") and str(l).contains("Astra")), "item 4: a win through his weakness earns a bonus offer %s" % str(lines))
	c.RUN.erase("nemBonus")
	c.nemAfterBattle("win", false, {"used": ["slow"], "found": []})
	check(c.RUN.get("nemBonus") == null, "item 4: slow alone earns nothing")
	c.nemAfterBattle("loss", false, {"used": [w], "found": []})
	check(c.RUN.get("nemBonus") == null, "item 4: a loss earns nothing")
	c.nemAfterBattle("win", false, {"used": [w], "found": [], "final": true})
	check(c.RUN.get("nemBonus") == null, "item 4: the run's last boss pays no offer the finale would skip")
	# the reward: its own pick, then the bonus offer, then on to the salvage
	var f := _hunter_run(22)
	f.mapScreen()
	var node = f.RUN["map"]["cols"][1][0]
	node["rw"] = {"k": "boon", "p": "iron"}
	f.RUN["pos"] = node["id"]; f.RUN["curNode"] = node["id"]
	f.RUN["nemBonus"] = "star"
	f.rewardFlow({"cfg": {"kind": "battle", "node": node["id"], "col": node["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(f.RUN.get("nemBonus") == null and f.RUN["reward"].get("nemBonus") == "star", "item 4: the payoff rides on the reward")
	check(str(f.RUN["reward"]["victory"].get("nemBonus", "")) == "Hunter payoff: a bonus Astra protocol offer follows.", "item 4: the victory card says the offer follows")
	f.act("rewardNext")
	check(f.modal_d != null and f.modal_d["kind"] == "boon" and f.modal_d["data"]["patron"] == "iron" and not f.modal_d["data"].get("bonus", false), "item 4: the reward's own protocol offer comes first")
	var boons0: int = f.RUN["boons"].size()
	f.act("takeBoon", "0")
	check(f.modal_d != null and f.modal_d["kind"] == "boon" and f.modal_d["data"]["patron"] == "star" and f.modal_d["data"].get("bonus", false), "item 4: then the bonus offer from Astra")
	check(f.RUN["reward"]["stage"] == "bonus" and f.RUN["reward"]["boonOffer"] is Array, "item 4: the bonus offer is kept on the reward")
	check(f.modal_d["data"]["offer"].all(func(o): return int(o["r"]) >= 1), "item 4: the bonus offer is rare or better")
	# a save in the middle shows the same cards
	var saved: Dictionary = f.RUN.duplicate(true)
	var offer_ids: Array = f.RUN["reward"]["boonOffer"].map(func(o): return o["id"])
	var g := _fresh(23)
	g.RUN = g.migrateRun(saved.duplicate(true))
	g.META["favour"] = f.META["favour"].duplicate(true)
	check(g.RUN["reward"]["stage"] == "bonus", "item 4: a save keeps the bonus stage")
	g.show_page("battle", {}, [])
	g.resumeReward()
	check(g.modal_d != null and g.modal_d["kind"] == "boon" and g.modal_d["data"].get("bonus", false) and g.modal_d["data"]["offer"].map(func(o): return o["id"]) == offer_ids,
		"item 4: Continue reopens the same bonus offer")
	f.act("takeBoon", "0")
	check(f.RUN["boons"].size() == boons0 + 2 and (f.RUN.get("reward") == null or f.RUN["reward"].get("nemBonus") == null), "item 4: both protocols are taken and the payoff is spent")
	check(f.modal_d == null or f.modal_d["kind"] != "boon", "item 4: the flow moves on past the bonus %s" % (str(f.modal_d["kind"]) if f.modal_d != null else "none"))
	# a reward that pays no protocol still reaches the bonus offer
	var m := _hunter_run(24)
	m.mapScreen()
	var mn = m.RUN["map"]["cols"][1][0]
	mn["rw"] = {"k": "cred"}
	m.RUN["pos"] = mn["id"]; m.RUN["curNode"] = mn["id"]
	m.RUN["nemBonus"] = "storm"
	m.rewardFlow({"cfg": {"kind": "battle", "node": mn["id"], "col": mn["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	m.act("rewardNext")
	check(m.modal_d != null and m.modal_d["kind"] == "boon" and m.modal_d["data"]["patron"] == "storm" and m.modal_d["data"].get("bonus", false), "item 4: a credits reward still pays the bonus offer")
	# the boon card's line, rendered
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = m
	ui.teaching = CampaignTips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui.set_process(false)
	ui.use_3d_map = false
	ui.map3d.intel = MapIntel.new(m)
	ui.render()
	var texts := []
	_texts(ui, texts)
	check("\n".join(PackedStringArray(texts)).contains("Hunter payoff: an extra offer for beating him through his weakness."), "item 4: the bonus offer card says why it is there")
	ui.queue_free()


func _test_hunter_learned() -> void:
	var c := _fresh(31)
	c.newRun("vex", "voidsworn")
	var N = c.nemActive()
	check(c.nemLearnedLine(null, N) == "", "item 4: no line when he did not adapt")
	var why := str(c.NEM_ADAPT["shields"]["why"])
	check(c.nemLearnedLine("shields", N) == c.nemSay("He learned it from your fleet: " + why + ".", N), "item 4: he says what he learned from your fleet '%s'" % c.nemLearnedLine("shields", N))
	var sp = c.NEM_ADAPT_FAC.get(N["fac"], {}).get("special")
	if sp is Dictionary:
		check(c.nemLearnedLine(sp["id"], N) == c.nemSay("He sharpened his own way of war.", N), "item 4: his faction's own adaptation reads as his own way of war")
	# the sector card carries the line
	c.RUN["sector"] = 1
	N["seen"] = {"lance": 4, "ion": 2}
	c.mapScreen()
	c._advance_sector()
	var d: Dictionary = c.modal_d["data"] if c.modal_d != null and c.modal_d["kind"] == "sector" else {}
	check(d.has("adaptLearned"), "item 4: the sector card has the learned line")
	if d.get("adapt") != null:
		check(str(d["adaptLearned"]) == c.nemLearnedLine(d["adapt"], N) and str(d["adaptLearned"]) != "", "item 4: the sector card says '%s'" % str(d["adaptLearned"]))
	else:
		check(false, "item 4: the outgoing Hunter adapted at the sector change %s" % str(d.keys()))


func _run() -> void:
	rules_src = FileAccess.get_file_as_string("res://rules/rules.gd")
	campaign_src = FileAccess.get_file_as_string("res://campaign/campaign.gd")
	check(rules_src.length() > 1000 and campaign_src.length() > 1000, "the rules sources read")
	_test_offer_floor()
	_test_ram_filter()
	_test_aspect_pairing()
	_test_lane_hints()
	_test_core_eat()
	_test_razor_and_pod()
	_test_s3_shipyard()
	_test_relics()
	_test_doctrines()
	_test_hunter_trip()
	_test_hunter_payoff()
	_test_hunter_learned()
	print("pkg4a_4049_check: %s (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(0 if fails == 0 else 1)
