# Issue 4049 Package 4A (Sharpen Build Identity & Signature Payoffs): headless verification of all four items:
#   1. Core offer floor (up to 2 speaker cards first), ram protocol filtering, Aspect-to-Core pairing & Sector 1 remap, map lane hints
#   2. Chorus Eat-a-Core 6 unique mutations (rules.derive == campaign.derive), b_razor predator identity, 2nd b_brood at high CP, late-S3 Growth Cradle
#   3. 4 rewritten tactical relics (compass, lattice, armourweave, coils), 3 retired economy relics (ledger, logbook, salvage) with ledger2 kept, 10 rewritten admiral doctrines + Mastery I
#   4. Hunter sector-transition adaptation announcements & revealed-weakness bonus protocol payoff from strongest synced Core (including save/resume)
# Run:
#   godot --headless --path godot --script res://campaign/test/pkg4a_4049_check.gd
extends SceneTree

const BattleAPI = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
const Campaign = preload("res://campaign/campaign.gd")
const View = preload("res://campaign/campaign_view.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const CampaignTips = preload("res://ui/campaign/campaign_tips.gd")
const MapIntel = preload("res://ui/campaign/map_intel.gd")
const JSM = preload("res://rules/jsm.gd")
const CheckGuard = preload("res://tools/ci/check_guard.gd")

var fails := 0


func check(ok: bool, msg: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + msg)


func _new_campaign(seed_val := 4049, fac := "voidsworn", adm := "vex", pack := false) -> Campaign:
	var c := Campaign.new()
	var err := c.load_tables()
	if err != "":
		check(false, "load_tables failed: " + err)
		return c
	c.fixed_clock = true
	c.persist_on = false
	c.arcs_on = false
	c.rng.rnd_seed(seed_val)
	c.picked_faction = fac
	c.picked_admiral = adm
	c.balance_pack_choice = pack
	c.META = c.migrateMeta(c.defaultMeta())
	c.META["admirals"][adm] = true
	c.newRun(adm, fac)
	if pack: c.RUN["balancePack"] = Rules.BALANCE_PACK_ID
	return c


func _battle(cfg: Dictionary, run_state: Dictionary = {}) -> BattleAPI:
	var api := BattleAPI.new()
	var err: String = str(api.load_rules())
	check(err == "", "rules load_rules: " + err)
	var R = api.R
	R.UID = 1; R.rng.rnd_seed(int(cfg.get("seed", 4049)))
	R.RUN = run_state if not run_state.is_empty() else {"fac": cfg.get("fac_player", "voidsworn"), "admiral": cfg.get("admiral", "vex"), "relics": [], "boons": [], "sector": cfg.get("sector", 1)}
	var fleet: Array = []
	for i in range(cfg.get("fleet", ["penitent"]).size()):
		var tpl := str(cfg["fleet"][i])
		var sh := {"uid": "p%d" % i, "name": "Ship %d" % i, "tpl": tpl, "mk": 1, "mods": [], "cap": {"name": "Cap", "full_name": "Cap %d" % i, "rank": 0, "xp": 0, "perks": []}}
		sh["hp"] = R.derive(sh)["maxHp"]
		fleet.append(sh)
	R.RUN["fleet"] = fleet
	R.RUN["flagUid"] = fleet[0]["uid"]
	var enemy_list: Array = []
	for e_tpl in cfg.get("enemies", ["h_picket"]):
		enemy_list.append(e_tpl if e_tpl is Dictionary else {"tpl": str(e_tpl), "mk": 1})
	var bcfg := {
		"seed": cfg.get("seed", 4049), "fac": cfg.get("fac", "hegemony"), "enemies": enemy_list,
		"obj": cfg.get("obj", "rout"), "shape": "open", "map": "open", "dep": "line", "kind": cfg.get("kind", "battle"),
		"sector": cfg.get("sector", 1), "alt": true,
	}
	if cfg.has("nemesis"): bcfg["nemesis"] = cfg["nemesis"]
	R.startBattle(bcfg)
	return api


func _texts(node: Node, out: Array) -> void:
	if node is Label:
		out.append(str((node as Label).text))
	elif node is RichTextLabel:
		out.append(str((node as RichTextLabel).text))
	for ch in node.get_children():
		_texts(ch, out)


func _test_item1_core_floor_pairing_and_hints() -> void:
	# 1a. Core offer floor: speaker Core always occupies at least 2 slots whenever >= 2 eligible protocols exist
	var c := _new_campaign(40491, "voidsworn", "vex")
	c.RUN["patrons"] = ["iron", "rook", "star"]
	c.RUN["boons"] = []
	var misses := 0
	var rolls := 0
	for p in ["iron", "rook", "star", "storm", "hunger", "ember"]:
		c.RUN["patrons"] = [p, "iron" if p != "iron" else "ember", "star" if p != "star" else "storm"]
		var own_count: int = c.boonOfferPool(p).filter(func(id): return c.BOONS[id].get("p") == p).size()
		if own_count < 2: continue
		for _i in range(15):
			var off: Array = c.rollBoonOffer(p, 0)
			rolls += 1
			var own_hits := 0
			for o in off:
				if c.BOONS[o["id"]].get("p") == p: own_hits += 1
			if own_hits < 2: misses += 1
	check(rolls >= 60 and misses == 0, "item 1: Core offer floor had %d/%d offers with <2 speaker protocols" % [misses, rolls])

	# 1b. Dead ram protocol filtering: non-ram fleets exclude ram protocols; ram fleets include them
	var ram_ids := ["r_prow", "r_shock", "d_jugg", "L_rook"]
	for fac_adm in [["ithar", "vaelen"], ["hegemony", "kassar"], ["deathless", "sekhmar"]]:
		var nr := _new_campaign(40492, fac_adm[0], fac_adm[1])
		nr.RUN["patrons"] = ["rook", "iron", "star"]
		nr.RUN["boons"] = [{"id": "i_plate", "r": 0}, {"id": "r_burn", "r": 0}, {"id": "r_mom", "r": 0}]
		var pool_nr: Array = nr.boonOfferPool("rook") + nr.boonOfferDuos("rook")
		var leg_nr = nr.legendaryFor("rook", 1)
		if leg_nr != null: pool_nr.append(leg_nr)
		var leaked := ram_ids.filter(func(id): return pool_nr.has(id))
		check(leaked.is_empty(), "item 1: %s fleet filters dead ram protocols (leaked %s)" % [fac_adm[0], str(leaked)])
		# Picking Ramming Rig aspect enables ram protocols on that fleet
		nr.ACT_pickAspect("ram")
		var pool_after: Array = nr.boonOfferPool("rook") + nr.boonOfferDuos("rook")
		check(pool_after.has("r_prow") and pool_after.has("d_jugg"), "item 1: %s fleet with Ramming Rig opens ram protocols" % fac_adm[0])
	var rc := _new_campaign(40493, "corsair", "grax")
	rc.RUN["patrons"] = ["rook", "iron", "ember"]
	check(rc.boonOfferPool("rook").has("r_prow") and rc.boonOfferPool("rook").has("r_shock"), "item 1: Hullbreaker fleet keeps ram protocols")

	# 1c. Aspect-to-Core pairing + Sector 1 map signal remap
	var pairs := {"ram": "rook", "lancer": "star", "hive": "hunger", "storm": "storm", "bulwark": "iron", "admiral": "ember"}
	for asp in pairs.keys():
		var want_core: String = pairs[asp]
		var pc := _new_campaign(40494, "voidsworn", "vex")
		# Force patrons without want_core and force Sector 1 boon nodes onto the displaced last patron
		var others: Array = pc.PATRONS.keys().filter(func(p): return p != want_core)
		pc.RUN["patrons"] = [others[0], others[1], others[2]]
		var displaced: String = others[2]
		pc.RUN["giftBoon"] = null
		var remapped_nodes: Array = []
		for col in pc.RUN["map"]["cols"]:
			for n in col:
				if n.get("rw") is Dictionary and n["rw"].get("k") == "boon":
					n["rw"]["p"] = displaced
					remapped_nodes.append(n)
		# Make sure flagship allows this aspect for test
		if asp == "hive":
			pc.RUN["fleet"][0] = pc.newShip("reliquary"); pc.RUN["flagUid"] = pc.RUN["fleet"][0]["uid"]
		elif asp == "lancer":
			pc.RUN["fleet"][0] = pc.newShip("penitent"); pc.RUN["flagUid"] = pc.RUN["fleet"][0]["uid"]
		pc.ACT_pickAspect(asp)
		check(pc.RUN["patrons"].has(want_core), "item 1: aspect %s guarantees Core %s in RUN.patrons (%s)" % [asp, want_core, str(pc.RUN["patrons"])])
		check(not pc.RUN["patrons"].has(displaced), "item 1: displaced Core %s swapped out cleanly" % displaced)
		check(not remapped_nodes.is_empty() and remapped_nodes.all(func(n): return n["rw"]["p"] == want_core),
			"item 1: Sector 1 map signals pointing to %s remapped to %s" % [displaced, want_core])

	# 1d. Map lane hints (read-only view + UI + text playtest)
	var hc := _new_campaign(40495, "voidsworn", "vex", true)
	hc.RUN["patrons"] = ["rook", "iron", "ember"]
	hc.RUN["boons"] = [{"id": "r_burn", "r": 0}]
	var rng_before: int = hc.rng.rng_s
	var n_battle := {"id": "1-0", "col": 1, "type": "battle", "done": false, "rw": {"k": "boon", "p": "rook"}}
	var n_elite := {"id": "4-0", "col": 4, "type": "elite", "done": false, "rw": {"k": "boon", "p": "rook", "min": 1}, "relicOffer": ["beacon", "mirror"]}
	var n_iron := {"id": "1-1", "col": 1, "type": "battle", "done": false, "rw": {"k": "boon", "p": "iron"}}
	var s1 := View.stop(hc, n_battle)
	check(View.lane_hint_line(s1) == "1 more Rook opens legendary", "item 1: 1 Rook boon shows '1 more Rook opens legendary' (got '%s')" % View.lane_hint_line(s1))
	hc.RUN["boons"].append({"id": "r_mom", "r": 0})
	hc.RUN["boons"].append({"id": "i_plate", "r": 0})
	var s_iron := View.stop(hc, n_iron)
	check("1 more Kovar opens legendary" in View.lane_hint_line(s_iron) and "Juggernaut" in View.lane_hint_line(s_iron),
		"item 1: 1 Kovar + Rook shows '1 more Kovar opens legendary' and Juggernaut duo (got '%s')" % View.lane_hint_line(s_iron))
	var s2 := View.stop(hc, n_battle)
	var s2e := View.stop(hc, n_elite)
	check("Rook legendary on elites" in View.lane_hint_line(s2) and "Juggernaut" in View.lane_hint_line(s2),
		"item 1: 2 Rook + Iron shows legendary on elites and Juggernaut duo (got '%s')" % View.lane_hint_line(s2))
	check("Rook legendary live" in View.lane_hint_line(s2e) and "Juggernaut" in View.lane_hint_line(s2e),
		"item 1: elite Rook stop shows legendary live + duo (got '%s')" % View.lane_hint_line(s2e))
	var sn := View.sector_notes(hc)
	check(not sn.get("lane_hints", []).is_empty(), "item 1: sector_notes exposes lane_hints")
	check(hc.rng.rng_s == rng_before, "item 1: lane hints are 100% read-only (zero RNG draw)")

	# UI route_reward_line & _route_fields (preserving pkg3a salvage_offer_line on elites!)
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = hc
	ui.teaching = CampaignTips.new(); ui.teaching.disabled = true; ui.add_child(ui.teaching)
	ui.set_process(false); ui.use_3d_map = false
	if ui.map3d != null: ui.map3d.intel = MapIntel.new(hc)
	check("Rook legendary on elites" in ui.route_reward_line(s2), "item 1: route_reward_line shows lane hint on boon stop")
	check(ui.route_reward_line(s2e) == View.salvage_offer_line(s2e), "item 1: elite route_reward_line preserves pkg3a salvage_offer_line verbatim")
	var efields := " ".join(ui._route_fields(s2e))
	check("Rook legendary live" in efields and "Salvage offer:" in efields, "item 1: elite _route_fields shows both salvage offer and lane hint")
	ui.free()


func _test_item2_chorus_identity_and_cradle() -> void:
	var rt: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))["tables"]
	var ct: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))["tables"]
	check(rt.has("CORE_EAT_FX") and ct.has("CORE_EAT_FX"), "item 2: CORE_EAT_FX exists in both table files")
	check(JSM.canon(rt["CORE_EAT_FX"]) == JSM.canon(ct["CORE_EAT_FX"]), "item 2: CORE_EAT_FX matches bit-for-bit between tables.json and campaign_tables.json")

	# 2a. All 6 eaten Cores have unique fx, verified FX_CAPS keys, zero shield/lance keys, and bit-for-bit rules.derive == campaign.derive parity
	var c := _new_campaign(40496, "chorus", "matriarch")
	var r := Rules.new()
	check(r.load_tables("res://rules/data/tables.json") == "", "item 2: rules load_tables ok")
	var seen_fx := {}
	var bad_keys := ["shPct", "regenPct", "stormRegen", "lancePct", "lanceRange", "lanceSure", "ionLance"]
	for p in ["iron", "storm", "hunger", "star", "rook", "ember"]:
		var row: Dictionary = c.CORE_EAT_FX[p]
		var fx: Dictionary = row["fx"]
		var sig := JSM.canon(fx)
		check(not seen_fx.has(sig), "item 2: CORE_EAT_FX[%s] is distinct" % p)
		seen_fx[sig] = true
		for k in fx.keys():
			check(rt["FX_CAPS"].has(k), "item 2: CORE_EAT_FX[%s].fx.%s exists in FX_CAPS" % [p, k])
			check(not bad_keys.has(k), "item 2: CORE_EAT_FX[%s] avoids dead Chorus key %s" % [p, k])
		c.RUN["eatenCore"] = p
		r.RUN = c.RUN
		var ch_ship := c.newShip("b_razor")
		var non_ship := c.newShip("penitent")
		var cd := c.derive(ch_ship)
		var rd := r.derive(ch_ship)
		check(JSM.canon(cd) == JSM.canon(rd), "item 2: rules.derive == campaign.derive for eatenCore=%s on Chorus ship" % p)
		var cd_n := c.derive(non_ship)
		var rd_n := r.derive(non_ship)
		check(JSM.canon(cd_n) == JSM.canon(rd_n), "item 2: rules.derive == campaign.derive for eatenCore=%s on non-Chorus ship" % p)
		# Non-Chorus ship receives none of the eaten core's bonus
		c.RUN["eatenCore"] = null
		var base_ch := c.derive(ch_ship)
		var base_non := c.derive(non_ship)
		check(JSM.canon(cd) != JSM.canon(base_ch), "item 2: eatenCore=%s changes Chorus ship derive" % p)
		check(JSM.canon(cd_n) == JSM.canon(base_non), "item 2: eatenCore=%s does not alter non-Chorus ship" % p)

	# Pkg 1A already-synced / gifted Core protection still intact + UI shows exact mutation
	c = _new_campaign(40497, "chorus", "matriarch")
	c.RUN["sector"] = 3; c.RUN["giftBoon"] = "i_plate"
	c.META["favour"] = {"iron": 0.0, "storm": 6.0, "hunger": 0.0, "star": 0.0, "rook": 0.0, "ember": 0.0}
	var elig: Array = c.coreEatEligible()
	check(not elig.has("iron") and not elig.has("storm") and elig.has("hunger"), "item 2: gifted Core (iron) and synced Core (storm) remain protected")
	c.showCoreEatOffer()
	var eat_ui := CampaignUI.new()
	root.add_child(eat_ui)
	eat_ui.C = c; eat_ui.teaching = CampaignTips.new(); eat_ui.teaching.disabled = true; eat_ui.add_child(eat_ui.teaching)
	eat_ui.set_process(false); eat_ui.use_3d_map = false
	eat_ui.render()
	var eat_lines := []
	_texts(eat_ui.modal_box, eat_lines)
	var opt_labels := "\n".join(PackedStringArray(eat_lines))
	check("Spore Marrow" in opt_labels and "Battering Horn" in opt_labels and "Cinder Bile" in opt_labels and "bio-ship" in opt_labels,
		"item 2: eatCore UI lists exact Core mutations")
	eat_ui.free()

	# 2b. b_razor differentiated from b_drone and variants
	var drone: Dictionary = c.HULLS["b_drone"]
	var razor: Dictionary = c.HULLS["b_razor"]
	var razor_s: Dictionary = c.HULLS["b_razor_s"]
	var razor_e: Dictionary = c.HULLS["b_razor_e"]
	check(razor["w"] != drone["w"] and razor["ab"] != drone["ab"], "item 2: b_razor has distinct weapons and ability from b_drone")
	check(razor["ab"] == "overburn" and razor["w"].size() == 3, "item 2: b_razor is 3-weapon overburn close-assault predator")
	check(razor["w"].all(func(pair): return pair[1] in ["F", "T"]), "item 2: b_razor keeps F/T arcs only (no flank overlap)")
	check(razor["w"] != razor_s["w"] and razor["w"] != razor_e["w"] and razor_s["w"] != razor_e["w"], "item 2: b_razor, b_razor_s, b_razor_e remain distinct")
	check(JSM.canon(rt["HULLS"]["b_razor"]) == JSM.canon(ct["HULLS"]["b_razor"]), "item 2: b_razor synced across both table files")

	# 2c. 2nd Carrier Pod (b_brood) at high CP on fresh profile + Late-S3 Shipyard / Growth Cradle guaranteed
	var ch_yard := _new_campaign(40498, "chorus", "matriarch")
	ch_yard.META["unlocked"] = {}   # fresh profile: u_carrier NOT unlocked!
	ch_yard.RUN["sector"] = 3; ch_yard.RUN["cpCap"] = 14.0; ch_yard.RUN["bio"] = 999.0
	var ynode := {"id": "5-0", "col": 5, "type": "shipyard"}
	var st: Dictionary = ch_yard.shipyardStock(ynode)
	check(st["hulls"].has("b_brood"), "item 2: Sector 3 Growth Cradle stocks b_brood without u_carrier unlock (%s)" % str(st["hulls"]))
	ch_yard.shipyardScreen(ynode)
	var before_broods: int = ch_yard.RUN["fleet"].filter(func(s): return s["tpl"] == "b_brood").size()
	ch_yard.ACT_buyHull("b_brood")
	var after_broods: int = ch_yard.RUN["fleet"].filter(func(s): return s["tpl"] == "b_brood").size()
	check(before_broods == 1 and after_broods == 2, "item 2: Chorus player can field a 2nd Carrier Pod (%d -> %d)" % [before_broods, after_broods])

	var missing_s3_yard := 0
	for sd in range(1, 201):
		var sc := _new_campaign(sd, "chorus", "matriarch")
		sc.RUN["sector"] = 3
		var m := sc.genSector(3)
		var c5: Array = m["cols"][m["cols"].size() - 2]
		if not c5.any(func(n): return n["type"] == "shipyard"):
			missing_s3_yard += 1
	check(missing_s3_yard == 0, "item 2: 200 Sector 3 maps guarantee late-S3 Shipyard / Growth Cradle (misses=%d)" % missing_s3_yard)


func _test_item3_relics_and_doctrines() -> void:
	var rt: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))["tables"]
	var ct: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))["tables"]

	# 3a. 4 rewritten relics verified in battle
	for rid in ["compass", "lattice", "armourweave", "coils"]:
		check(JSM.canon(rt["RELICS"][rid]) == JSM.canon(ct["RELICS"][rid]), "item 3: RELICS[%s] synced across tables" % rid)
		check(rt["RELICS"][rid].has("run") and not rt["RELICS"][rid].has("fx"), "item 3: %s is a tactical run rule-bender (not flat fx)" % rid)

	# compass: +2 mp and +1 turn when >3 hexes from enemies; 0 when <=3 hexes
	var b_comp := _battle({"fleet": ["penitent"], "enemies": ["h_picket"]}, {"fac": "voidsworn", "admiral": "vex", "relics": ["compass"], "boons": [], "sector": 1})
	var p_c: Dictionary = b_comp.R.caps("player")[0]
	var e_c: Dictionary = b_comp.R.caps("enemy")[0]
	p_c["q"] = 0; p_c["r"] = 0; e_c["q"] = 6; e_c["r"] = 0
	b_comp.R.startSideTurn("player")
	check(int(p_c["mp"]) == int(p_c["speed"]) + 2 and int(p_c["turnsLeft"]) == int(p_c["turns"]) + 1, "item 3: compass grants +2 mp and +1 turn when clear (>3 hexes)")
	e_c["q"] = 2; e_c["r"] = 0
	b_comp.R.startSideTurn("player")
	check(int(p_c["mp"]) == int(p_c["speed"]) and int(p_c["turnsLeft"]) == int(p_c["turns"]), "item 3: compass does not grant bonus when an enemy is within 3 hexes")

	# lattice: once per battle per ship, breaking shields rebounds 25% of shMax
	var b_lat := _battle({"fleet": ["penitent"], "enemies": ["h_picket"]}, {"fac": "voidsworn", "admiral": "vex", "relics": ["lattice"], "boons": [], "sector": 1})
	var p_l: Dictionary = b_lat.R.caps("player")[0]
	var e_l: Dictionary = b_lat.R.caps("enemy")[0]
	p_l["shp"] = 5.0; b_lat.R.syncShields(p_l)
	b_lat.R.applyHit(e_l, {"id": "laser", "k": "battery", "dmg": 20, "pierce": 0.0}, p_l, 20.0, 0)
	var rebound := float(b_lat.R.JSM.jsround(float(p_l["shMax"]) * 0.25))
	check(is_equal_approx(float(p_l["shp"]), rebound) and int(p_l.get("latticeUsed", 0)) == 1, "item 3: lattice rebounds shields to 25%% on first break (got %s vs %s)" % [str(p_l["shp"]), str(rebound)])
	p_l["shp"] = 5.0; b_lat.R.syncShields(p_l)
	b_lat.R.applyHit(e_l, {"id": "laser", "k": "battery", "dmg": 20, "pierce": 0.0}, p_l, 20.0, 0)
	check(float(p_l["shp"]) <= 0.01, "item 3: lattice triggers only once per battle per ship")

	# armourweave: first hull hit each round takes 25% less hull damage; second takes full; resets next round
	var b_aw := _battle({"fleet": ["b_razor"], "enemies": ["h_picket"], "fac_player": "chorus", "admiral": "voice"}, {"fac": "chorus", "admiral": "voice", "relics": ["armourweave"], "boons": [], "sector": 1})
	var p_a: Dictionary = b_aw.R.caps("player")[0]
	var e_a: Dictionary = b_aw.R.caps("enemy")[0]
	p_a["armor"] = 0.0; p_a["hp"] = 100.0; p_a["maxHp"] = 100.0
	var r1: Dictionary = b_aw.R.applyHit(e_a, {"id": "laser", "k": "battery", "dmg": 20, "pierce": 0.0, "crit": 0}, p_a, 20.0, 0)
	var r2: Dictionary = b_aw.R.applyHit(e_a, {"id": "laser", "k": "battery", "dmg": 20, "pierce": 0.0, "crit": 0}, p_a, 20.0, 0)
	check(is_equal_approx(float(r1["hull"]), 15.0) and is_equal_approx(float(r2["hull"]), 20.0), "item 3: armourweave cuts 1st hull hit by 25%% (15) and leaves 2nd full (20), got %s / %s" % [str(r1["hull"]), str(r2["hull"])])
	b_aw.R.B["round"] += 1
	var r3: Dictionary = b_aw.R.applyHit(e_a, {"id": "laser", "k": "battery", "dmg": 20, "pierce": 0.0, "crit": 0}, p_a, 20.0, 0)
	check(is_equal_approx(float(r3["hull"]), 15.0), "item 3: armourweave resets on next round (got %s)" % str(r3["hull"]))

	# coils: active ability grants +20% weapon damage this turn and clears next turn
	var b_co := _battle({"fleet": ["warden"], "enemies": ["h_picket"]}, {"fac": "voidsworn", "admiral": "vex", "relics": ["coils"], "boons": [], "sector": 1})
	var p_co: Dictionary = b_co.R.caps("player")[0]
	var e_co: Dictionary = b_co.R.caps("enemy")[0]
	var w_co: Dictionary = p_co["weapons"][0]
	var d0: float = b_co.R.dmgMult(p_co, w_co, e_co, false)
	check(b_co.R.useAbility(p_co), "item 3: warden uses evasive ability")
	var d1: float = b_co.R.dmgMult(p_co, w_co, e_co, false)
	check(d1 > d0 + 0.19 * float(w_co["dmg"]), "item 3: coils grants +20%% weapon damage after active ability (%s -> %s)" % [str(d0), str(d1)])
	b_co.R.startSideTurn("player")
	var d2: float = b_co.R.dmgMult(p_co, w_co, e_co, false)
	check(is_equal_approx(d2, d0), "item 3: coils surge expires at next turn start")

	# 3b. 3 pure-economy relics retired from drop pools, kept in RELICS for old saves, ledger2 stays in elite/boss pools
	var c := _new_campaign(40499, "voidsworn", "vex", true)
	for retired in ["ledger", "logbook", "salvage"]:
		check(c.RELICS.has(retired), "item 3: retired %s stays in RELICS for old saves" % retired)
		check(not c.relicInDropPool(retired), "item 3: %s excluded from drop pools" % retired)
	check(c.relicInDropPool("ledger2"), "item 3: ledger2 remains eligible in drop pools")
	var found_retired := false
	var saw_ledger2 := false
	for _k in range(80):
		var rr = c.randomRelic()
		if rr in ["ledger", "logbook", "salvage"]: found_retired = true
		if rr == "ledger2": saw_ledger2 = true
	check(not found_retired and saw_ledger2, "item 3: randomRelic excludes ledger/logbook/salvage and keeps ledger2")
	# Old save carrying ledger still receives +25% credPct in runFx
	c.RUN["relics"] = ["ledger", "logbook", "salvage"]
	var rf := c.runFx()
	check(is_equal_approx(float(rf.get("credPct", 0.0)), 0.25) and is_equal_approx(float(rf.get("xpPct", 0.0)), 0.30) and int(rf.get("salvage", 0)) == 1,
		"item 3: old save carrying ledger/logbook/salvage keeps full runFx")

	# 3c. 10 rewritten admiral doctrines + MASTERY_I_FX synced, verified keys, pairwise distinct, firing in rules.gd
	var adms := ["mending", "nekhet", "ashgrove", "reyes", "mott", "matriarch", "aelith", "thale", "maren", "khepra"]
	var fx_sigs := {}
	for a in adms:
		check(JSM.canon(rt["ADMIRALS"][a]["fx"]) == JSM.canon(ct["ADMIRALS"][a]["fx"]), "item 3: ADMIRALS[%s].fx synced" % a)
		check(JSM.canon(rt["MASTERY_I_FX"][a]) == JSM.canon(ct["MASTERY_I_FX"][a]), "item 3: MASTERY_I_FX[%s] synced" % a)
		var afx: Dictionary = c.ADMIRALS[a]["fx"]
		var m1: Dictionary = c.MASTERY_I_FX[a]
		var sig := JSM.canon(afx)
		check(not fx_sigs.has(sig), "item 3: admiral %s doctrine fx is unique among rewritten admirals" % a)
		fx_sigs[sig] = true
		for k in afx.keys(): check(rt["FX_CAPS"].has(k), "item 3: ADMIRALS[%s].fx.%s in FX_CAPS" % [a, k])
		for k in m1.keys(): check(rt["FX_CAPS"].has(k), "item 3: MASTERY_I_FX[%s].%s in FX_CAPS" % [a, k])
	# Verify live battle firing for key rewritten doctrines (thale bastion/bracePlus/riposte, maren stillPct/relayCover, khepra guardAura/wallBrace, nekhet huntPct/pyre)
	var b_th := _battle({"fleet": ["penitent"], "enemies": ["h_picket"], "admiral": "thale"}, {"fac": "voidsworn", "admiral": "thale", "relics": [], "boons": [], "sector": 1})
	var p_th: Dictionary = b_th.R.caps("player")[0]
	p_th["shp"] = 0.0; b_th.R.syncShields(p_th)
	b_th.R.giveOrder(p_th, "brace")
	check(is_equal_approx(float(p_th["shp"]), float(p_th["shMax"])) and b_th.R.braceMul(p_th) < 0.55,
		"item 3: Thale brace refills shields (bastion) and cuts +10%% more (bracePlus)")
	var b_ma := _battle({"fleet": ["h_dominion", "h_picket"], "enemies": ["penitent"], "fac_player": "hegemony", "admiral": "maren", "fac": "voidsworn"}, {"fac": "hegemony", "admiral": "maren", "relics": [], "boons": [], "sector": 1})
	var p_m0: Dictionary = b_ma.R.caps("player")[0]; var p_m1: Dictionary = b_ma.R.caps("player")[1]
	p_m0["q"] = 0; p_m0["r"] = 0; p_m1["q"] = 2; p_m1["r"] = 0; p_m1["hp"] = 10.0
	b_ma.R.giveOrder(p_m0, "brace")
	check(p_m1.get("relayBy") is Dictionary and b_ma.R.braceMul(p_m1) < 0.85, "item 3: Maren brace triggers relayCover on hurt ally within 2 hexes")
	var b_kh := _battle({"fleet": ["d_jackal", "d_scythe"], "enemies": ["penitent"], "fac_player": "deathless", "admiral": "khepra", "fac": "voidsworn"}, {"fac": "deathless", "admiral": "khepra", "relics": [], "boons": [], "sector": 1})
	var p_k0: Dictionary = b_kh.R.caps("player")[0]; var p_k1: Dictionary = b_kh.R.caps("player")[1]
	p_k0["q"] = 0; p_k0["r"] = 0; p_k1["q"] = 1; p_k1["r"] = 0
	check(b_kh.R.guardMul(p_k1) < 0.9, "item 3: Khepra projects guardAura to adjacent ally")


func _test_item4_hunter_adapt_and_weakness_payoff() -> void:
	# 4a. Sector transition adaptation announcement (UI + Dossier + text playtest)
	var c := _new_campaign(40490, "voidsworn", "vex")
	c.RUN["nemAssign"] = ["hegemony", "corsair", "hegemony"]
	c.RUN["nems"] = {}; c.RUN["nem"] = null; c.RUN["sector"] = 1
	var N1 = c.nemActive()
	N1["seen"] = {"lance": 12, "ion": 8}
	c._advance_sector()
	check(c.modal_d != null and c.modal_d["kind"] == "sector", "item 4: _advance_sector opens sector modal")
	var md: Dictionary = c.modal_d["data"]
	check(md.get("adapt") == "shields" and "lances and ion fire" in str(md.get("adaptWhy", "")),
		"item 4: sector modal carries adapt='shields' and adaptWhy (got %s / %s)" % [str(md.get("adapt")), str(md.get("adaptWhy"))])
	check("lances and ion fire" in str(md.get("adaptAnnounce", "")) and c.nemAdaptName("shields", "hegemony") in str(md.get("adaptAnnounce", "")),
		"item 4: adaptAnnounce names both adaptation and fleet cause (%s)" % str(md.get("adaptAnnounce", "")))
	# Check UI renders ADAPTED TO YOU + Learned from your fleet when Hunter can return
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = c; ui.teaching = CampaignTips.new(); ui.teaching.disabled = true; ui.add_child(ui.teaching)
	ui.set_process(false); ui.use_3d_map = false
	ui.render()
	var lines := []
	_texts(ui.modal_box, lines)
	var joined := "\n".join(PackedStringArray(lines))
	check("ADAPTED TO YOU" in joined and "Learned from your fleet:" in joined and "lances and ion fire" in joined,
		"item 4: sector modal UI clearly announces what Hunter learned from fleet")
	ui.free()
	# Dossier shows learned reason on adapted Hunter
	c.RUN["sector"] = 3; c.nemActive()
	var dossier := View.nem_dossier(c)
	var ad_rows := dossier.filter(func(x): return str(x[1]).begins_with("Adapted:"))
	check(not ad_rows.is_empty() and "learned:" in str(ad_rows[0][1]), "item 4: Hunter dossier explains why he adapted")

	# 4b. Revealed weakness battle tracking + guaranteed bonus protocol payoff from strongest synced Core
	var bc := _new_campaign(40499, "voidsworn", "vex")
	bc.RUN["patrons"] = ["iron", "rook", "star"]
	bc.META["favour"] = {"iron": 4.0, "rook": 14.0, "star": 7.0, "storm": 20.0, "hunger": 0.0, "ember": 0.0}
	check(bc.strongestSyncedCore() == "rook", "item 4: strongestSyncedCore picks highest-sync active Core (rook, not out-of-range storm)")
	bc.RUN["nemAssign"] = ["hegemony", "corsair", "hegemony"]
	bc.RUN["nems"] = {}; bc.RUN["nem"] = null
	var N = bc.nemActive()
	N["weak"] = ["flank", "ion"]
	N["revealed"] = ["flank"]

	# Live battle triggers already-revealed weakness 'flank' -> B["nemExploited"] records it even though already revealed!
	var b_nem := _battle({"fleet": ["penitent"], "enemies": ["h_picket"], "nemesis": bc.nemBattleCfg()}, bc.RUN)
	b_nem.R.nemTrip("flank")
	check(b_nem.R.B.get("nemExploited", []).has("flank"), "item 4: nemTrip records already-revealed weakness in B.nemExploited")
	check(not b_nem.R.B.get("nemFound", []).has("flank"), "item 4: nemTrip does not re-log already-revealed weakness as newly found")

	# Beat Hunter via revealed weakness -> rewardFlow queues bonusBoon from strongest synced Core (rook), survives save/resume!
	var node: Dictionary = bc.RUN["map"]["cols"][1][0]
	node["type"] = "battle"; node["rw"] = {"k": "boon", "p": "iron"}
	bc.RUN["pos"] = node["id"]; bc.RUN["curNode"] = node["id"]
	b_nem.R.B["cfg"] = {"kind": "elite", "node": node["id"], "col": node["col"], "fac": "hegemony", "nemesis": {"fac": "hegemony"}}
	bc.B = b_nem.R.B
	bc.finishBattle("win")
	check(bc.RUN.get("reward") is Dictionary and bc.RUN["reward"].get("bonusBoon") is Dictionary and bc.RUN["reward"]["bonusBoon"]["p"] == "rook",
		"item 4: beating Hunter via revealed weakness queues bonusBoon from strongest synced Core (rook)")
	check("Bonus protocol:" in str(bc.RUN["reward"]["victory"].get("extra", "")), "item 4: victory receipt announces bonus protocol")
	# Walk reward flow: victory -> primary boon (iron) -> bonus boon (rook) -> save/reload mid-bonus -> take bonus -> relic
	bc.act("rewardNext")
	check(bc.modal_d["kind"] == "boon" and bc.modal_d["data"]["patron"] == "iron" and not bc.modal_d["data"].get("bonus", false),
		"item 4: primary protocol modal opens first")
	bc.act("takeBoon", "0")
	check(bc.modal_d["kind"] == "boon" and bc.modal_d["data"]["patron"] == "rook" and bc.modal_d["data"].get("bonus", false),
		"item 4: guaranteed bonus protocol modal opens from strongest synced Core (rook)")
	var saved_offer: Array = bc.RUN["reward"]["bonusBoonOffer"].duplicate(true)
	bc.saveRun()
	var reloaded := _new_campaign(1, "voidsworn", "vex")
	reloaded.RUN = null
	reloaded.load_save_text(bc.save_text())
	reloaded.act("continueRun")
	check(reloaded.RUN != null and reloaded.modal_d != null and reloaded.modal_d["kind"] == "boon" and reloaded.modal_d["data"].get("bonus", false) and JSM.canon(reloaded.modal_d["data"]["offer"]) == JSM.canon(saved_offer),
		"item 4: bonus protocol stage and offer survive save/Continue")
	reloaded.act("takeBoon", "0")
	check(reloaded.modal_d == null or reloaded.modal_d["kind"] in ["relic", "promotions"], "item 4: claiming bonus protocol advances cleanly to relic/promotions")

	# Negative case: winning WITHOUT triggering a revealed weakness grants NO bonus protocol
	var neg := _new_campaign(40500, "voidsworn", "vex")
	neg.RUN["nemAssign"] = ["hegemony", "corsair", "hegemony"]
	neg.RUN["nems"] = {}; neg.RUN["nem"] = null
	var Nn = neg.nemActive()
	Nn["weak"] = ["flank", "ion"]
	Nn["revealed"] = ["flank"]
	neg.W.erase("nemWeakPayoff")
	neg.nemAfterBattle("win", true, {"exploited": ["ion"], "found": ["ion"]})
	check(not neg.W.has("nemWeakPayoff"), "item 4: triggering only an UNREVEALED weakness grants no bonus payoff yet")
	neg.nemAfterBattle("win", true, {"exploited": []})
	check(not neg.W.has("nemWeakPayoff"), "item 4: winning without exploiting a revealed weakness grants no bonus payoff")


func _test_copy_hygiene() -> void:
	var rt: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))["tables"]
	var ct: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))["tables"]
	var texts := []
	for p in rt["CORE_EAT_FX"].keys():
		texts.append(str(rt["CORE_EAT_FX"][p]["n"]) + " " + str(rt["CORE_EAT_FX"][p]["d"]))
	for r in ["compass", "lattice", "armourweave", "coils"]:
		texts.append(str(rt["RELICS"][r]["n"]) + " " + str(rt["RELICS"][r]["d"]))
	for a in ["mending", "nekhet", "ashgrove", "reyes", "mott", "matriarch", "aelith", "thale", "maren", "khepra"]:
		texts.append(str(ct["ADMIRALS"][a]["doc"]))
	for v in ["b_razor_s", "b_razor_e"]:
		texts.append(str(ct["HULL_VARIANTS"][v]["d"]))
	var bad_words := ["Voidsworn", "Hegemony", "Corsair", "Ithar", "Deathless", "Nemesis", "\u2014"]
	for t in texts:
		for bw in bad_words:
			check(not (bw in t), "copy hygiene: forbidden token '%s' found in '%s'" % [bw, t])


func _initialize() -> void:
	CheckGuard.arm(self, "pkg4a_4049_check", 60.0)
	call_deferred("_run_all")


func _run_all() -> void:
	_test_item1_core_floor_pairing_and_hints()
	_test_item2_chorus_identity_and_cradle()
	_test_item3_relics_and_doctrines()
	_test_item4_hunter_adapt_and_weakness_payoff()
	_test_copy_hygiene()
	print("pkg4a_4049_check: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
