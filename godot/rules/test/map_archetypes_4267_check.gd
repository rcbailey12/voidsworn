extends SceneTree

const Rules = preload("res://rules/rules.gd")
const MapGen = preload("res://rules/map_gen.gd")
const Words = preload("res://rules/terrain_words.gd")
const Guard = preload("res://tools/ci/check_guard.gd")
const Campaign = preload("res://campaign/campaign.gd")
const View = preload("res://campaign/campaign_view.gd")
const Briefing = preload("res://ui/campaign/sector_briefing.gd")
const FIT = {
	"break": ["02", "01", "04", "06", "09", "11"],
	"hold": ["03", "01", "05", "07", "08"],
	"defend": ["05", "02", "04"],
	"intercept": ["11", "04", "06", "02"],
	"hunt": ["04", "06", "09", "11", "07"],
	"ambush": ["10", "12", "08"],
}
const SEEDS := 10   # per encounter; each seed is built in every shape
const SHAPES := ["strip", "square", "round"]
var failed := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		if failed < 15: printerr("FAIL ", label)
		failed += 1


func exercise_controller(r: Rules, f: Dictionary) -> void:
	r.RUN = f.run.duplicate(true)
	r.RUN.sector = 3
	var layouts := {}
	for i in 16:
		var cfg: Dictionary = f.cfg.duplicate(true)
		cfg.seed += i
		cfg.noStar = false
		var history: Array = r.RUN.get("mapHistory", []).duplicate()
		r.startBattle(cfg)
		check(r.B != null, "variety run %d" % i)
		if r.B == null: return
		var m: Dictionary = r.B.map
		check(history.is_empty() or history.back().family != m.family, "family repeat")
		for prev in history:
			check(prev.arena != m.arena or prev.axis != m.axis, "arena and axis repeat")
		layouts[m.id] = true
		for side in ["player", "enemy"]:
			var edge = r.edgeHex(side)
			check(edge != null and r.onBoard(edge.q, edge.r) and r.unitAt(edge.q, edge.r) == null, "entry " + side)
	check(layouts.size() >= 5, "run variety")
	# Negative controls ensure the validators can actually reject a bad map.
	var ship: Dictionary = r.caps("player")[0]
	var k: String = r.hkey(ship.q, ship.r)
	r.B.terrain[k] = "storm"
	check(not MapGen.validate(r), "storm on a spawn pad")
	r.B.terrain.erase(k)
	r.B.map.holes.append({"kind": "hulk", "cells": [[0, 0], [1, 0], [2, 0], [3, 0], [4, 0]]})
	check(not MapGen.validate(r), "oversized wreck")
	r.B.map.holes.pop_back()
	for h in r.boardHexes():
		if h.r != 11: r.B.terrain[r.hkey(h.q, h.r)] = "rock"
	check(not MapGen.capital_routes(r), "one-cell bottleneck")


func check_opening(r: Rules, label: String) -> void:
	var m = r.B.map
	if r.B.cfg.get("edgeFeature") == true:
		check(r.B.arena == "strip", label + " teaching strip")
	if r.B.cfg.get("map") == "planet" and m.enc != "defend":
		check(m.has("planet") and m.arena != "round" and m.id != "11", label + " planet edge")
	if r.B.cfg.get("map") == "station":
		check(m.has("station") and r.B.terrain.values().count("station") == 19, label + " station footprint")
	var gap := 99
	for a in r.caps("player"):
		for b in r.caps("enemy"):
			for p in r.footOf(a):
				for q in r.footOf(b): gap = mini(gap, int(r.hdist(p, q)))
	check(gap >= 4, label + " fleets %d" % gap)
	var terrain = r.B.terrain.values()
	var required = r.g(r.sectorCond(), "terr")
	if r.B.cfg.get("edgeFeature") == true:
		check(not "storm" in terrain, label + " storm on a teaching strip")
		if required == "storm": required = null
	elif m.map == "storm": check("storm" in terrain, label + " no storm")
	if required != null: check(required in terrain, label + " missing " + required)
	if m.id == "04" and m.map == "planet" and m.mx < 0:
		check(m.planet.q + floori(m.planet.r / 2.0) == 29 - m.slide, label + " mirrored bay")
	if m.enc == "hunt":
		var quarry = r.caps("enemy").filter(func(u): return r.jt(u.get("flagship")))[0]
		var distance := 99
		for ship in r.caps("player"): distance = mini(distance, int(r.hdist(ship, quarry)))
		# Issue 4397: a Hunt's quarry waits behind its escorts. A map trial keeps its approved, closer opening.
		var near := 4 if r.RUN.get("mapTrial") == true else 8
		var far := 7 if r.RUN.get("mapTrial") == true else 10
		check(distance >= near and distance <= far, label + " quarry %d" % distance)
		if r.RUN.get("mapTrial") == true:
			var goal = r.B.mapTrialBearing
			check(goal.q + floori(goal.r / 2.0) > quarry.q + floori(quarry.r / 2.0) + 5, label + " hunt escape")
	if m.enc == "ambush" and r.caps("enemy").size() > 1:
		var ends = MapGen._ends(r, m)
		for side in [1, 2]:
			check(r.caps("enemy").any(func(u): return MapGen._cloud_distance(MapGen._cell(u) - ends[side]) <= 3), label + " ambush group")
	if m.enc == "break" and r.caps("enemy").size() >= 3:
		check(r.caps("enemy").any(func(u): return u.q + floori(u.r / 2.0) < 8), label + " rear pursuit")
	if m.enc == "defend": check(terrain.count("station") == 19, label + " guard body")


func exercise_retries(r: Rules, fixtures: Array) -> void:
	for i in fixtures.size():
		var f = fixtures[i]
		var cfg = f.cfg.duplicate(true)
		cfg.seed += 71000
		cfg.erase("enemies")
		cfg.map = "planet" if i % 2 == 0 else "storm"
		if cfg.obj == "ambush" and i % 3 == 0: cfg.edgeFeature = true
		r.RUN = f.run.duplicate(true)
		r.RUN.map = {"cond": ["ion", "wreck", "dark"][i % 3]}
		r.RUN.mapTrial = true
		var label := "generated %s %d" % [f.enc, cfg.seed]
		r.startBattle(cfg)
		check(r.B != null, label + " " + r.not_ported)
		if r.B == null: continue
		check_opening(r, label)
		if i % 6 != 0: continue
		r.RUN = f.run.duplicate(true)
		r.RUN.map = {"cond": "ion"}
		cfg.map = "station" if i % 12 == 0 or cfg.obj == "defend" else "planet"
		r._start_on_layout(cfg, false, cfg.seed, MapGen.FALLBACK)
		check(r.B != null and MapGen.validate(r), label + " fallback")
		if r.B != null: check_opening(r, label + " fallback")


func exercise_campaign(api) -> void:
	var c := preload("res://campaign/campaign.gd").new()
	check(c.load_tables() == "", "campaign tables")
	c.battle_mode = "external"
	c.battle_setup = func(run, cfg):
		api.new_battle(run, cfg)
		return api.R.B
	var stops := {"planet": 0, "station": 0}
	for sd in range(1, 43):
		c.META = c.defaultMeta()
		c.rng.rnd_seed(sd)
		c.set_teaching_tips(false)
		c.newRun("vex", "sunward", {}, false)
		var first_sector = c.RUN.map
		for sector in [1, 2, 3]:
			c.RUN.sector = sector
			if sector > 1: c.RUN.map = c.genSector(sector)
			for col in c.RUN.map.cols:
				for n in col:
					if n.type not in ["battle", "elite", "boss"] or not stops.has(n.get("map")): continue
					c.battleScreen({"kind": n.type, "node": n.id, "col": n.col, "fac": c.nodeFaction(n)})
					var label := "campaign %d sector %d %s %s" % [sd, sector, n.id, n.map]
					if sector == 3 and n.type == "boss":
						check(c.B != null and c.B.get("well") != null and c.B.map.id == "12" and c.B.map.arena == "round" and c.B.map.map == "graveyard", label + " finale well")
						check(str(View.stop(c, n)["place"]) == "Hollow Sun", label + " finale preview")
						if c.B != null:
							check(MapGen.validate(api.R), label + " finale validate")
							check_opening(api.R, label)
						continue
					check(c.B != null and c.B.map.has(n.map), label)
					if c.B == null: continue
					stops[n.map] += 1
					check_opening(api.R, label)
		# Run the real Battle 2 override for both types of named landmark.
		c.RUN.sector = 1
		c.RUN.map = first_sector
		c.RUN.teachingGate = true
		c.teachingBattle({"node": "0-0", "kind": "battle"})
		var lesson = c.teachingBattle({"node": "1-0", "col": 1, "kind": "battle", "seed": sd,
			"obj": "ambush", "map": "planet" if sd % 2 == 0 else "station"})
		c.start_battle(lesson)
		check(lesson.get("teachingBattle") == 2 and c.B != null and c.B.arena == "strip", "Battle 2 ambush %d" % sd)
		if c.B != null: check_opening(api.R, "lesson %d" % sd)
	check(stops.planet > 0 and stops.station > 0, "campaign landmark coverage")
	print("4267 campaign stops: ", stops)


func exercise_skills(api) -> void:
	var scenarios = JSON.parse_string(FileAccess.get_file_as_string("res://rules/test/scenarios.json"))
	for name in ["t_sworndeploy", "t_deployread"]:
		for objective in ["hold", "defend"]:
			var sc = scenarios[name].duplicate(true)
			sc.obj = objective
			sc.arena = "square"
			for interactive in [false, true]:
				api.interactive_deployment = interactive
				api.new_battle_scenario(sc)
				var r = api.R
				check(r.B != null, name + " " + objective)
				if r.B == null: continue
				if interactive:
					check(r.B.has("skillTarget"), name + " targeting")
					var focus = r.B.map.station if objective == "defend" else r.B.map.relay
					for h in r.B.get("skillDeployZone", []):
						check(r.hdist(h, focus) >= 6, name + " objective guard")
				check(MapGen.validate(r), name + " pads")
	api.interactive_deployment = false
	var chase = scenarios.t_sworndeploy.duplicate(true)
	chase.obj = "hold"
	chase.fleet = ["warden"]
	chase.enemies = ["ascendant"]
	api.new_battle_scenario(chase)
	check(api.R.B != null and MapGen.validate(api.R), "one-hex relay lead against a two-hex bow")
	var compact = scenarios.s1.duplicate(true)
	compact.shape = "compact"
	api.new_battle_scenario(compact)
	check(api.R.B != null and api.R.B.shape == "compact" and api.R.boardBounds().c0 == 6 and api.R.boardBounds().c1 == 23, "compact strip")


func _check_finale_well(r: Rules, label: String, expect_map: String, pre_swarm_valid: Variant = null) -> void:
	check(r.B != null, label + " built")
	if r.B == null: return
	var m: Dictionary = r.B["map"]
	check(m["id"] == "12" and m["arena"] == "round" and r.B["shape"] == "deadstar" and r.B.get("well") != null, label + " well 12 round")
	check(str(m["map"]) == expect_map, label + " map " + expect_map)
	var holes: Array = (m["holes"] as Array).filter(func(h: Dictionary) -> bool: return str(h["kind"]) == "deadstar")
	check(holes.size() == 1 and (holes[0]["cells"] as Array).size() == 19, label + " 19-hex core")
	if not holes.is_empty():
		for qr: Array in holes[0]["cells"]:
			check(r.SOLID.has(r.hkey(qr[0], qr[1])) and not r.onBoard(qr[0], qr[1]), label + " core blocked")
	for u: Dictionary in r.alive():
		check(r.jt(u.get("isSq")) or r.hdist(u, r.B["well"]) > r.WELL_PULL, label + " outside pull")
	var valid_start: bool = bool(pre_swarm_valid) if pre_swarm_valid != null else MapGen.validate(r)
	check(valid_start and MapGen.capital_routes(r) and MapGen.separated(r), label + " validated")
	check_opening(r, label)


func _start_well_deploy(api, adm: String, fac_p: String, fleet: Array, lineage: Dictionary, finale_well: bool, seed_n: int = 6) -> void:
	var r: Rules = api.R
	r.UID = 1; r.rng.rnd_seed(seed_n); r.AI_LEVEL = "veteran"
	var run: Dictionary = {"admiral": adm, "fac": fac_p, "credits": 0, "cpCap": 40, "sector": 3,
		"relics": [], "inventory": [], "fleet": [], "boons": [], "patrons": [],
		"stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0}, "fallen": [],
		"lineage": lineage.duplicate(true)}
	r.RUN = run
	for tpl_v: Variant in fleet: (run["fleet"] as Array).append(r.newShip(str(tpl_v), false))
	run["flagUid"] = str((run["fleet"][0] as Dictionary)["uid"])
	var cfg: Dictionary = {"kind": "boss", "fac": "meridian", "col": 3, "seed": seed_n, "obj": "rout",
		"shape": "deadstar", "map": "graveyard", "arena": "round", "dep": "line",
		"enemies": [{"tpl": "h_boss"}, {"tpl": "h_picket"}]}
	if finale_well: cfg["finaleWell"] = true
	api.new_battle(run, cfg)


func _capitals_safe_on_well(r: Rules) -> bool:
	if r.B == null or not (r.B.get("well") is Dictionary): return false
	if not MapGen.separated(r) or not MapGen.capital_routes(r): return false
	var occ: Dictionary = r.occMap()
	for u_val: Variant in r.caps("player") + r.caps("enemy"):
		var u: Dictionary = u_val
		if not r.footFits(u, u["q"], u["r"], u["facing"], occ): return false
		if r.hdist(u, r.B["well"]) <= r.WELL_PULL: return false
		for h_val: Variant in r.footOf(u):
			var h: Dictionary = h_val
			if not r._deploy_pad_clear(int(h["q"]), int(h["r"])): return false
	return true


func exercise_finale_well(api) -> void:
	var c := Campaign.new()
	check(c.load_tables() == "", "finale campaign tables")
	c.persist_on = false
	c.fixed_clock = true
	c.battle_mode = "external"
	var start_valid: Array[bool] = [false]
	api.R.hook_cb = func(kind: String, _u: Variant) -> void:
		if kind == "start": start_valid[0] = MapGen.validate(api.R)
	c.battle_setup = func(run: Dictionary, cfg: Dictionary) -> Variant:
		start_valid[0] = false
		api.new_battle(run, cfg)
		return api.R.B
	api.interactive_deployment = false
	# 1. Six opposing factions x both objectives x both turn modes + Hunter present/absent + all 6 well offsets.
	var facs: Array[String] = ["meridian", "hullbreakers", "chorus", "glasswrights", "eclipse", "sunward"]
	var fb_seeds: Array[int] = [7, 9, 14, 1, 2, 4]
	var offsets: Dictionary = {}
	var seed_idx: int = 0
	for fac: String in facs:
		var pfac: String = "meridian" if fac == "sunward" else "sunward"
		var padm: String = "kassar" if pfac == "meridian" else "vex"
		for obj: String in ["rout", "ambush"]:
			for alt: bool in [false, true]:
				seed_idx += 1
				c.META = c.migrateMeta(c.defaultMeta())
				c.META["admirals"][padm] = true
				c.rng.rnd_seed(5103 + seed_idx)
				c.set_teaching_tips(false)
				c.newRun(padm, pfac, {}, false)
				c.RUN["sector"] = 3
				c.RUN["map"] = c.genSector(3)
				c.RUN["map"]["fac"] = fac
				var boss: Dictionary = (c.RUN["map"]["cols"] as Array).back()[0]
				check(str(boss.get("shape", "")) != "deadstar", "genSector(3) preserves original boss node shape")
				boss["enc"] = obj
				boss["map"] = "storm" if seed_idx % 3 == 0 else ("planet" if seed_idx % 3 == 1 else "station")
				if seed_idx <= 6: boss["seed"] = float(fb_seeds[seed_idx - 1])
				var exp_map: String = "storm" if str(boss["map"]) == "storm" else "graveyard"
				var exp_place: String = "Hollow Sun, ion storm" if exp_map == "storm" else "Hollow Sun"
				var preview: Dictionary = View.stop(c, boss)
				check(str(preview["place"]) == exp_place, "finale preview %s/%s/%s" % [fac, obj, str(alt)])
				var cfg: Dictionary = {"kind": "boss", "node": boss["id"], "col": boss["col"], "fac": fac, "alt": alt}
				if seed_idx % 2 == 0:
					c.ensureHunter()
					cfg["hunter"] = c.hunterBattleCfg()
				c.battleScreen(cfg)
				var label: String = "finale %s/%s/alt=%s" % [fac, obj, str(alt)]
				_check_finale_well(api.R, label, exp_map, start_valid[0])
				if api.R.B != null and api.R.B.get("well") != null:
					offsets[MapGen._cell(api.R.B["well"])] = true
	check(offsets.size() == 6, "finale covers all 6 well offsets (%d)" % offsets.size())
	# 2. Exclusions: S1/S2 boss, S3 non-boss, S3 boss-grade event, queued follow-up on S3 boss, authored fight.
	c.META = c.migrateMeta(c.defaultMeta())
	c.rng.rnd_seed(51039)
	c.set_teaching_tips(false)
	c.newRun("vex", "sunward", {}, false)
	for sec: int in [1, 2]:
		c.RUN["sector"] = sec
		c.RUN["map"] = c.genSector(sec)
		var b_early: Dictionary = (c.RUN["map"]["cols"] as Array).back()[0]
		b_early["map"] = "station"
		b_early["shape"] = "open"
		check(not c.is_sector3_finale_stop(b_early) and str(View.stop(c, b_early)["place"]) == "orbital station", "S%d boss excluded" % sec)
		c.battleScreen({"kind": "boss", "node": b_early["id"], "col": b_early["col"], "fac": c.RUN["map"]["fac"]})
		check(c.B != null and not bool(c.B["cfg"].get("finaleWell", false)) and c.B["map"]["id"] != "12", "S%d boss not forced" % sec)
	c.RUN["sector"] = 3
	c.RUN["map"] = c.genSector(3)
	var b3: Dictionary = (c.RUN["map"]["cols"] as Array).back()[0]
	var n0: Dictionary = (c.RUN["map"]["cols"] as Array)[0][0]
	n0["type"] = "elite"; n0["map"] = "station"; n0["shape"] = "open"
	check(not c.is_sector3_finale_stop(n0), "S3 non-boss excluded")
	c.battleScreen({"kind": "elite", "node": n0["id"], "col": n0["col"], "fac": c.nodeFaction(n0)})
	check(c.B != null and not bool(c.B["cfg"].get("finaleWell", false)) and c.B["map"]["id"] != "12", "S3 non-boss not forced")
	var ev_cfg: Dictionary = c._event_battle_cfg(n0, {"fight": "eclipse", "fightGrade": "boss"})
	c.battleScreen(ev_cfg)
	check(c.B != null and not bool(c.B["cfg"].get("finaleWell", false)), "S3 boss-grade event excluded")
	var qf_cfg: Dictionary = c._event_battle_cfg(b3, {"fight": "eclipse", "fightGrade": "boss"})
	qf_cfg["queuedFollowup"] = true
	c.battleScreen(qf_cfg)
	check(c.B != null and not bool(c.B["cfg"].get("finaleWell", false)), "S3 queued follow-up on boss stop excluded")
	b3["map"] = "station"; b3["shape"] = "open"
	c.battleScreen({"kind": "boss", "node": b3["id"], "col": b3["col"], "fac": "meridian", "enemies": [{"tpl": "h_boss"}, {"tpl": "h_picket"}]})
	check(c.B != null and not bool(c.B["cfg"].get("finaleWell", false)) and c.B["map"]["id"] != "12", "S3 authored boss excluded")
	# 3. Old unplayed save preview/launch parity (both stale planet/ring and missing map in nebula).
	for old_case: Array in [["world", "planet", "ring", "graveyard", "Hollow Sun"], ["nebula", null, null, "storm", "Hollow Sun, ion storm"]]:
		c.META = c.migrateMeta(c.defaultMeta())
		c.rng.rnd_seed(51040)
		c.newRun("vex", "sunward", {}, false)
		c.RUN["sector"] = 3
		c.RUN["stats"]["battles"] = 10.0
		c.RUN["map"] = c.genSector(3)
		c.RUN["map"]["region"] = str(old_case[0])
		var ob: Dictionary = (c.RUN["map"]["cols"] as Array).back()[0]
		if old_case[1] == null: ob.erase("map")
		else: ob["map"] = str(old_case[1])
		if old_case[2] == null: ob.erase("shape"); ob.erase("enc")
		else: ob["shape"] = str(old_case[2])
		c.saveRun()
		var txt: String = c.save_text()
		var c2 := Campaign.new()
		check(c2.load_tables() == "", "old save reload tables")
		c2.persist_on = false; c2.fixed_clock = true; c2.battle_mode = "external"; c2.battle_setup = c.battle_setup
		c2.load_save_text(txt); c2.titleScreen(); c2.act("continueRun")
		var ob2: Dictionary = (c2.RUN["map"]["cols"] as Array).back()[0]
		check(str(View.stop(c2, ob2)["place"]) == str(old_case[4]), "old save preview " + str(old_case[0]))
		c2.battleScreen({"kind": "boss", "node": ob2["id"], "col": ob2["col"], "fac": c2.RUN["map"]["fac"]})
		_check_finale_well(api.R, "old save launch " + str(old_case[0]), str(old_case[3]), start_valid[0])
	api.R.hook_cb = null
	# 4. Forced finale fallback across all 6 well offsets, wide/2-hex fleets, storm/graveyard/conds, and deploy skills.
	c.META = c.migrateMeta(c.defaultMeta()); c.rng.rnd_seed(51041); c.newRun("vex", "sunward", {}, false)
	c.RUN["sector"] = 3; c.ensureHunter()
	var real_hunter: Dictionary = c.hunterBattleCfg()
	var r: Rules = api.R
	var fb_offsets: Dictionary = {}
	var conds: Array[String] = ["ion", "wreck", "dark"]
	for idx: int in range(fb_seeds.size()):
		var sd: int = fb_seeds[idx]
		for obj: String in ["rout", "ambush"]:
			for interactive: bool in [false, true]:
				r.UID = 1; r.rng.rnd_seed(sd)
				var run: Dictionary = {"admiral": "vex", "fac": "sunward", "credits": 0.0, "cpCap": 40.0, "sector": 3,
					"relics": [], "inventory": [], "fleet": [], "boons": [], "patrons": [], "map": {"cond": conds[idx % 3]},
					"stats": {"battles": 12.0, "elites": 3.0, "bosses": 2.0, "kills": 30.0}, "fallen": [], "mapHistory": [],
					"lineage": {"id": "vex", "picks": ["vex:B:0:0"], "capstone": null}}
				r.RUN = run
				for tpl: String in ["ascendant", "ascendant", "reliquary", "cathedral", "penitent", "harrow", "warden", "warden"]:
					(run["fleet"] as Array).append(r.newShip(tpl, false))
				run["flagUid"] = str((run["fleet"][0] as Dictionary)["uid"])
				var place_in: String = "storm" if idx % 2 == 0 else "graveyard"
				var fcfg: Dictionary = {"kind": "boss", "fac": facs[idx], "col": 6, "seed": sd, "obj": obj,
					"shape": "deadstar", "map": place_in, "arena": "round", "dep": "line", "finaleWell": true,
					"hunter": real_hunter.duplicate(true)}
				r._start_on_layout(fcfg, interactive, sd, MapGen.FALLBACK)
				var flabel: String = "finale fallback dir=%d/%s/int=%s" % [idx, obj, str(interactive)]
				check(r.B != null and bool(r.B["map"].get("finaleFallback", false)), flabel + " active")
				if r.B == null: continue
				fb_offsets[MapGen._cell(r.B["well"])] = true
				if interactive:
					check(r.B.has("skillTarget"), flabel + " skillTarget offered")
					var lead: Dictionary = r.caps("player")[0]
					check(r.pickSkillTarget(str(lead["id"])), flabel + " pick lead")
					var hexes: Array = r.skillTargetView()["hexes"]
					var open_hexes: Array = hexes.filter(func(h: Dictionary) -> bool: return bool(h["open"]))
					check(not open_hexes.is_empty(), flabel + " safe open hexes")
					if not open_hexes.is_empty():
						var pick_h: Dictionary = open_hexes[0]
						check(r.pickSkillHex(int(pick_h["q"]), int(pick_h["r"])), flabel + " commit safe hex")
				_check_finale_well(r, flabel, place_in)
	check(fb_offsets.size() == 6, "finale fallback covers all 6 well offsets (%d)" % fb_offsets.size())
	# 4b. Pre-finish m.deadstar fallback in _deploy_well() (B.well == null during auto-deploy on finaleFallback) and malformed guard.
	r.UID = 1; r.rng.rnd_seed(7)
	var sw_fb_run: Dictionary = {"admiral": "vaelen", "fac": "glasswrights", "credits": 0.0, "cpCap": 40.0, "sector": 3,
		"relics": [], "inventory": [], "fleet": [], "boons": [], "patrons": [], "map": {"cond": "ion"},
		"stats": {"battles": 12.0, "elites": 3.0, "bosses": 2.0, "kills": 30.0}, "fallen": [], "mapHistory": [],
		"lineage": {"id": "vaelen", "picks": ["vaelen:B:0:1"], "capstone": null}}
	r.RUN = sw_fb_run
	for tpl: String in ["i_boss", "i_wisp", "i_wisp"]: (sw_fb_run["fleet"] as Array).append(r.newShip(tpl, false))
	sw_fb_run["flagUid"] = str((sw_fb_run["fleet"][0] as Dictionary)["uid"])
	var sw_fb_cfg: Dictionary = {"kind": "boss", "fac": "meridian", "col": 6, "seed": 7, "obj": "rout",
		"shape": "deadstar", "map": "graveyard", "arena": "round", "dep": "line", "finaleWell": true}
	r._start_on_layout(sw_fb_cfg, false, 7, MapGen.FALLBACK)
	_check_finale_well(r, "finale fallback auto-swap deadstar", "graveyard")
	if r.B != null:
		var saved_w: Variant = r.B["well"]
		var saved_ds: Variant = r.B["map"]["deadstar"]
		r.B["well"] = null
		check(r._deploy_well() == saved_ds, "_deploy_well reads m.deadstar Dictionary when B.well is null")
		var d_ship: Dictionary = r.caps("player")[0]
		var ds_cell: Vector2i = MapGen._cell(saved_ds)
		var empty_occ: Dictionary = {}
		check(not r._deploy_foot_ok(d_ship, ds_cell.x, ds_cell.y - 6, 1, empty_occ), "_deploy_foot_ok guards 2-hex bow via m.deadstar before B.well")
		check(r._deploy_foot_ok(d_ship, ds_cell.x, ds_cell.y - 7, 1, empty_occ), "_deploy_foot_ok accepts safe 2-hex pad via m.deadstar before B.well")
		r.B["map"]["deadstar"] = "12,10"
		check(r._deploy_well() == null, "_deploy_well ignores malformed non-Dictionary deadstar")
		r.B["map"]["deadstar"] = saved_ds
		r.B["well"] = saved_w
		r.B["cfg"]["finaleWell"] = false
		check(r._deploy_well() == saved_w, "_deploy_well protects Dead Star even without finaleWell")
		r.B["well"] = null
		r.B["map"].erase("deadstar")
		check(r._deploy_well() == null, "_deploy_well returns null without well or deadstar")
		r.B["map"]["deadstar"] = saved_ds
		r.B["well"] = saved_w
		r.B["cfg"]["finaleWell"] = true
	# 5. Seed-6 2-hex deployment-in-pull guard (flagged finaleWell vs unflagged non-finale control, move, skip, and 2-hex swap).
	var vex_lin: Dictionary = {"id": "vex", "picks": ["vex:B:0:0"], "capstone": null}
	var vaelen_lin: Dictionary = {"id": "vaelen", "picks": ["vaelen:B:0:1"], "capstone": null}
	api.interactive_deployment = true
	_start_well_deploy(api, "vex", "sunward", ["ascendant"], vex_lin, true)
	var r6: Rules = api.R
	var asc: Dictionary = r6.caps("player")[0]
	check(api.phase == "deployment" and r6.B["well"] == {"q": 9.0, "r": 10.0} and int(asc["q"]) == 3 and int(asc["r"]) == 11 and int(asc["facing"]) == 1, "seed6 finale fixture geometry")
	check(api.pick_skill_target(str(asc["id"])), "seed6 finale pick ascendant")
	var v6: Dictionary = api.view()["skill_target"]
	var bad_found: bool = false
	var safe_hex: Dictionary = {}
	for h_val: Variant in (v6["hexes"] as Array):
		var h: Dictionary = h_val
		if int(h["q"]) == 5 and int(h["r"]) == 8:
			bad_found = true
			check(not bool(h["open"]), "seed6 finale (-5,-3) pull bow hex closed")
		elif bool(h["open"]):
			check(r6.hdist(r6.posView(asc, int(h["q"]), int(h["r"]), int(asc["facing"])), r6.B["well"]) > r6.WELL_PULL, "seed6 finale open hex outside pull")
			if safe_hex.is_empty() and (int(h["q"]) != int(asc["q"]) or int(h["r"]) != int(asc["r"])): safe_hex = h
	check(bad_found and not safe_hex.is_empty(), "seed6 finale bad hex seen and safe alternative offered")
	check(not api.pick_skill_hex(5, 8) and api.phase == "deployment" and r6.B["well"] == {"q": 9.0, "r": 10.0} and int(asc["q"]) == 3 and int(asc["r"]) == 11 and int(asc["facing"]) == 1, "seed6 finale bad hex rejected without moving well or rotating")
	check(api.pick_skill_hex(int(safe_hex["q"]), int(safe_hex["r"])) and api.phase == "player", "seed6 finale safe hex committed")
	check(r6.B["well"] == {"q": 9.0, "r": 10.0} and int(asc["facing"]) == 1 and r6.hdist(asc, r6.B["well"]) > r6.WELL_PULL and MapGen.validate(r6), "seed6 finale post-pick validated outside pull")
	# Non-finale control on Seed 6: Dead Star well still blocks pull-hazard move to (5, 8).
	_start_well_deploy(api, "vex", "sunward", ["ascendant"], vex_lin, false)
	var r6u: Rules = api.R
	var ascu: Dictionary = r6u.caps("player")[0]
	check(api.phase == "deployment" and r6u._deploy_well() == {"q": 9.0, "r": 10.0} and r6u.B["well"] == {"q": 9.0, "r": 10.0}, "seed6 non-finale Dead Star enables deploy well guard")
	check(api.pick_skill_target(str(ascu["id"])), "seed6 non-finale pick ascendant")
	var v6u: Dictionary = api.view()["skill_target"]
	var ctrl_open: bool = false
	var safe_u: Dictionary = {}
	for hu_val: Variant in (v6u["hexes"] as Array):
		var hu: Dictionary = hu_val
		if int(hu["q"]) == 5 and int(hu["r"]) == 8: ctrl_open = bool(hu["open"])
		elif bool(hu["open"]) and safe_u.is_empty(): safe_u = hu
	check(not ctrl_open and not api.pick_skill_hex(5, 8) and api.phase == "deployment" and not safe_u.is_empty(), "seed6 non-finale Dead Star blocks move to (5,8)")
	check(api.pick_skill_hex(int(safe_u["q"]), int(safe_u["r"])) and api.phase == "player" and r6u.hdist(ascu, r6u.B["well"]) > r6u.WELL_PULL and MapGen.validate(r6u), "seed6 non-finale Dead Star commits safe hex outside pull")
	# Skip path on Seed 6 finale
	_start_well_deploy(api, "vex", "sunward", ["ascendant"], vex_lin, true)
	check(api.phase == "deployment" and api.pick_skill_target("") and api.phase == "player" and MapGen.validate(api.R), "seed6 finale skip validated")
	# Interactive 2-hex swap guard on flagged finale well vs unflagged control
	_start_well_deploy(api, "vaelen", "glasswrights", ["i_boss", "i_wisp", "i_wisp"], vaelen_lin, true)
	var rs: Rules = api.R
	var w0: Dictionary = (rs.B["well"] as Dictionary).duplicate()
	var w_cell: Vector2i = MapGen._cell(w0)
	var ps: Array = rs.caps("player")
	var big: Dictionary = ps[0]; var w1: Dictionary = ps[1]; var w2: Dictionary = ps[2]
	big["q"] = 3.0; big["r"] = 11.0; big["facing"] = 0
	w1["q"] = float(w_cell.x - 6); w1["r"] = float(w_cell.y)   # stern dist 6 from well, big's bow at w_cell.x - 5 would be dist 5 (pull)
	w2["q"] = 1.0; w2["r"] = 11.0  # stern dist >= 8, bow (2,11) dist >= 7, clear of well and terrain
	check(api.pick_skill_target(str(big["id"])), "well swap pick 2-hex first")
	var sw_targets: Array = api.view()["skill_target"]["targets"]
	check(not sw_targets.any(func(t: Dictionary) -> bool: return str(t["id"]) == str(w1["id"])), "well swap hides pull-hazard target")
	check(not api.pick_skill_target(str(w1["id"])) and api.phase == "deployment" and rs.B["well"] == w0, "well swap rejects pull-hazard target")
	check(api.pick_skill_target(str(w2["id"])) and api.phase == "player" and rs.B["well"] == w0 and int(big["facing"]) == 0 and MapGen.validate(rs), "well swap commits safe target")
	_start_well_deploy(api, "vaelen", "glasswrights", ["i_boss", "i_wisp", "i_wisp"], vaelen_lin, false)
	var rsu: Rules = api.R
	var w0u: Dictionary = (rsu.B["well"] as Dictionary).duplicate()
	var w_cellu: Vector2i = MapGen._cell(w0u)
	var psu: Array = rsu.caps("player")
	var bigu: Dictionary = psu[0]; var w1u: Dictionary = psu[1]; var w2u: Dictionary = psu[2]
	bigu["q"] = 3.0; bigu["r"] = 11.0; bigu["facing"] = 0
	w1u["q"] = float(w_cellu.x - 6); w1u["r"] = float(w_cellu.y)
	w2u["q"] = 1.0; w2u["r"] = 11.0
	check(rsu._deploy_well() == w0u and api.pick_skill_target(str(bigu["id"])), "non-finale well swap pick 2-hex first")
	var sw_targetsu: Array = api.view()["skill_target"]["targets"]
	check(not sw_targetsu.any(func(t: Dictionary) -> bool: return str(t["id"]) == str(w1u["id"])), "non-finale well swap hides pull-hazard target")
	check(not api.pick_skill_target(str(w1u["id"])) and api.phase == "deployment" and rsu.B["well"] == w0u, "non-finale well swap rejects pull-hazard target")
	check(api.pick_skill_target(str(w2u["id"])) and api.phase == "player" and rsu.B["well"] == w0u and int(bigu["facing"]) == 0 and MapGen.validate(rsu), "non-finale well swap commits safe target")
	# 6. Seed-10 crowded carrier finale (wings exempt from well core): Skip + every offered swap succeed with B intact.
	var aelith_lin: Dictionary = {"id": "aelith", "picks": ["aelith:B:0:1"], "capstone": null}
	var c10_fleet: Array = ["i_carrier", "i_carrier", "i_carrier", "i_wisp"]
	_start_well_deploy(api, "aelith", "glasswrights", c10_fleet, aelith_lin, true, 10)
	check(api.phase == "deployment" and api.pick_skill_target("") and api.halted == "" and api.R.B != null and api.phase == "player" and _capitals_safe_on_well(api.R), "seed10 carrier finale skip succeeds with wings near core")
	_start_well_deploy(api, "aelith", "glasswrights", c10_fleet, aelith_lin, true, 10)
	var first_ids: Array[String] = []
	for t_val: Variant in (api.view()["skill_target"]["targets"] as Array):
		first_ids.append(str((t_val as Dictionary)["id"]))
	check(first_ids.size() == 4, "seed10 carrier finale offers all 4 ships as first swap pick")
	var swaps_tested: int = 0
	for fid: String in first_ids:
		_start_well_deploy(api, "aelith", "glasswrights", c10_fleet, aelith_lin, true, 10)
		check(api.pick_skill_target(fid), "seed10 carrier pick first " + fid)
		var sec_ids: Array[String] = []
		for t2_val: Variant in (api.view()["skill_target"]["targets"] as Array):
			sec_ids.append(str((t2_val as Dictionary)["id"]))
		for sid: String in sec_ids:
			_start_well_deploy(api, "aelith", "glasswrights", c10_fleet, aelith_lin, true, 10)
			check(api.pick_skill_target(fid) and api.pick_skill_target(sid) and api.halted == "" and api.R.B != null and api.phase == "player" and _capitals_safe_on_well(api.R), "seed10 carrier swap %s/%s succeeds" % [fid, sid])
			swaps_tested += 1
	check(swaps_tested >= 6, "seed10 carrier finale tested offered swaps (%d)" % swaps_tested)
	# 7. Sector 3 briefing gate_field names Hollow Sun across all 5 regions while Sectors 1-2 stay unchanged.
	c.META = c.migrateMeta(c.defaultMeta()); c.rng.rnd_seed(51042); c.newRun("vex", "sunward", {}, false)
	for sec_b: int in [1, 2, 3]:
		c.RUN["sector"] = sec_b
		check(Briefing.gate_field(c, "") == "", "S%d briefing empty region returns empty" % sec_b)
		for reg_v: Variant in c.REGIONS.keys():
			var reg: String = str(reg_v)
			var leg: String = str(c.regionMap(reg, Briefing.JUMPS - 1, Briefing.JUMPS))
			var got_gf: String = Briefing.gate_field(c, reg)
			if sec_b < 3:
				check(got_gf == "Gate battlefield: %s. " % c.MAP_NAME[leg], "S%d briefing %s keeps %s" % [sec_b, reg, leg])
			else:
				var exp_s3: String = "Gate battlefield: Hollow Sun, ion storm. " if reg == "nebula" else "Gate battlefield: Hollow Sun. "
				check(got_gf == exp_s3, "S3 briefing %s names finale (%s)" % [reg, got_gf])
	api.interactive_deployment = false


func _init() -> void:
	Guard.arm(self, "map_archetypes_4267_check")
	var r := Rules.new()
	if r.load_tables(Rules.TABLES_PATH) != "":
		quit(1)
		return
	for k in ["moon", "comet", "rock", "asteroid", "station", "hulk", "planet"]:
		check(Words.hole_does(r.TB, k) == "Blocks movement and line of fire.", k)
	for k in ["rock", "hulk"]:
		check(Words.does(r.TB, k).contains("cross for 1 extra movement point"), k)
	var data := FileAccess.get_file_as_bytes("res://rules/test/map_trial_cases.json.gz")
	var fixtures: Array = JSON.parse_string(data.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP).get_string_from_utf8())
	exercise_controller(r, fixtures[0])
	# Riches adds three raiders after the main deployment. Their edge pads
	# have to be reserved before the islands are placed too.
	var api = preload("res://rules/battle_api.gd").new()
	check(api.load_rules() == "", "Hunter tables")
	exercise_skills(api)
	exercise_campaign(api)
	exercise_finale_well(api)
	exercise_retries(r, fixtures)
	api.new_battle_scenario("s35")
	check(api.R.B != null and MapGen.validate(api.R), "Hunter raid sanctuaries")
	var seen := {}
	var axes := {}
	var unlocks := {}
	var attempts := {}
	var cases := 0
	var seeds := {}
	for f in fixtures:
		if not seeds.has(f.enc): seeds[f.enc] = {}
		if seeds[f.enc].size() >= SEEDS: continue
		seeds[f.enc][f.seed] = true
		for arena in SHAPES:
			var cfg: Dictionary = f.cfg.duplicate(true)
			cfg.arena = arena
			r.RUN = f.run.duplicate(true)
			r.startBattle(cfg)
			var label := "%s/%s/%s" % [f.enc, f.seed, arena]
			check(r.B != null, label + " " + r.not_ported)
			if r.B == null: continue
			var m: Dictionary = r.B.map
			seen[m.id] = true
			axes[m.axis] = true
			unlocks[cfg.obj + "/" + m.arena] = true
			attempts[m.attempt] = attempts.get(m.attempt, 0) + 1
			cases += 1
			check_opening(r, label)
			check(not FIT.has(cfg.obj) or m.id in FIT[cfg.obj], label + " objective fit")
			check(m.id != "12" or r.RUN.sector >= 2, label + " sector")
			check(r.B.spawnCleared == 0 and r.settleAllFeet().is_empty(), label + " pads")
			check(MapGen.validate(r), label + " lanes and sanctuaries")
			for u in r.alive():
				for pad in r.footOf(u):
					for delta in MapGen._disk(2):
						var key := r.hkey(pad.q + delta.x, pad.r + delta.y)
						check(not r.SOLID.has(key) and not r.B.terrain.has(key), label + " unsafe " + key)
			if cfg.obj == "hold":
				check(absi(MapGen.relay_cost(r, "player") - MapGen.relay_cost(r, "enemy")) <= 1, label + " relay")
			for hole in m.holes:
				var n: int = hole.cells.size()
				var cap: int = {"hulk": 4, "comet": 3, "deadstar": 19}.get(hole.kind, 7)
				check(n <= cap and (hole.kind != "hulk" or n >= 2), label + " " + hole.kind)
				for qr in hole.cells:
					check(r.SOLID.has(r.hkey(qr[0], qr[1])) and not r.onBoard(qr[0], qr[1]), label + " footprint")
	for pairing in ["defend/square", "intercept/round", "ambush/round"]:
		check(unlocks.has(pairing), "missing " + pairing)
	check(axes.size() == 8, "deployment axes")
	check(seen.size() == 12 and cases == 14 * SEEDS * SHAPES.size() and seeds.size() == 14, "coverage")
	print("4267: ", cases, " maps, ", seen.size(), " archetypes, attempts ", attempts, ", failures ", failed)
	quit(int(failed > 0))
