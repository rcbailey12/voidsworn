extends SceneTree

const Rules = preload("res://rules/rules.gd")
const MapGen = preload("res://rules/map_gen.gd")
const Words = preload("res://rules/terrain_words.gd")
const Guard = preload("res://tools/ci/check_guard.gd")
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
