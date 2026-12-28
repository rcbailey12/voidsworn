extends SceneTree

const Guard = preload("res://tools/ci/check_guard.gd")
const MapGen = preload("res://rules/map_gen.gd")
const COVE := 1197483706
var api := preload("res://rules/battle_api.gd").new()
var failed := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		if failed < 10: printerr("FAIL ", label)
		failed += 1


# Use a clear rectangle so the first cell exposes the target before any snap.
# Replay growth from the expected cell to account for its variable frontier draws.
func targets(r) -> void:
	r.RUN.mapHistory = []
	var m := MapGen.prepare(r, {"map": "station", "arena": "square"}, "hold", COVE, 0)
	check(MapGen._cell(m.relay) == MapGen.CENTER, "target probe needs the central relay")
	var free := {}
	for h in r.boardHexes(): free[MapGen._cell(h)] = true
	for mode in ["rout", "hold", "strip", "round", "fallback", "dark", "wreck"]:
		m.enc = "rout" if mode == "rout" else "hold"
		m.arena = mode if mode in ["strip", "round"] else "square"
		m.attempt = MapGen.FALLBACK if mode == "fallback" else 0
		r.RUN.map = {"cond": mode if mode in ["dark", "wreck"] else "ion"}
		var kind: String = r.sectorCond().terr
		for sd in 100:
			r.rng.rnd_seed(sd)
			var col := int(r.ri(6, 23))
			var u: float = r.rnd()
			var row := 3 if u < 0.5 else 18
			# Four bands of 8.125% on each side, then 17.5% on that rim.
			var band := floori(fmod(u, 0.5) / 0.08125)
			if mode in ["rout", "hold"] and band < 4:
				row = 5 + band if u < 0.5 else 16 - band
				if mode == "hold": col = 12 if col < 15 else 18
			var n := 4 if mode == "fallback" else int(r.ri(16, 22))
			var expected := MapGen._grow_cloud(r, free, MapGen._offset(col, row), n)
			var state: int = r.rng.rng_s
			r.rng.rnd_seed(sd)
			r.B.terrain.clear()
			check(MapGen._clouds(r, m, {}) and r.rng.rng_s == state, "%s draws %d" % [mode, sd])
			var cells := expected.keys().map(func(p): return MapGen._key(r, p))
			check(r.B.terrain.keys() == cells and r.B.terrain.values().count(kind) == n, "%s target %d" % [mode, sd])


func reserves(r) -> void:
	check(MapGen.validate(r), "map validation %d" % r.B.seed)
	check("storm" in r.B.terrain.values(), "missing storm %d" % r.B.seed)
	for p in MapGen._reserve(r, r.B.map):
		check(r.terr(p.x, p.y) != "storm", "reserved %s seed %d" % [p, r.B.seed])


func other_reserves(r, run: Dictionary, cfg: Dictionary, skill: Dictionary) -> void:
	for objective in ["defend", "break", "intercept", "rout"]:
		r.RUN = run.duplicate(true)
		r.RUN.sector = 3
		r.RUN.map = {"cond": "ion"}
		cfg.merge({"obj": objective, "map": "storm", "arena": "square",
			"shape": "deadstar" if objective == "rout" else "open"}, true)
		r.startBattle(cfg)
		if objective == "rout": check(r.B.map.id == "12", "well control")
		reserves(r)
	skill.merge({"obj": "hold", "map": "storm", "arena": "square"}, true)
	api.interactive_deployment = true
	api.new_battle_scenario(skill)
	api.interactive_deployment = false
	check(r.B.has("skillTarget") and not r.B.skillDeployZone.is_empty(), "deployment control")
	reserves(r)


# A cell is on a shortest approach if its distances to ship and relay sum to
# the shortest length. Include every tie, ignoring occupants and movement costs.
func relay_gap(r) -> int:
	reserves(r)
	var clear := {}
	var storms := []
	for h in r.boardHexes():
		var kind = r.terr(h.q, h.r)
		if kind == "storm": storms.append(MapGen._cell(h))
		elif not r.blocks(kind): clear[MapGen._cell(h)] = true
	var relay = r.B.map.relay
	var goal: Dictionary = r.pathField([relay])
	var gap := 99
	check(r.caps("player").size() == 3, "Hold sample %d" % r.B.seed)
	for ship in r.caps("player"):
		var steps: int = goal[r.hexId(ship.q, ship.r)]
		var route := MapGen._route(clear, MapGen._cell(ship), MapGen._cell(relay))
		check(route.size() == steps + 1, "forced detour %d %s" % [r.B.seed, ship.id])
		var start: Dictionary = r.pathField([ship])
		for p in clear.keys() + storms:
			var key: int = r.hexId(p.x, p.y)
			if start.get(key, 999) + goal.get(key, 999) != steps: continue
			for s in storms: gap = mini(gap, MapGen._cloud_distance(p - s))
	return gap


func sample(r, run: Dictionary, cfg: Dictionary) -> void:
	var near := []
	for k in 200:
		r.RUN = run.duplicate(true)
		r.RUN.sector = 1 + k % 3
		r.RUN.map = {"cond": ["ion", "dark", "wreck", "war", "scarce"][k % 5]}
		cfg.merge({"obj": "hold", "seed": k + 1, "noStar": r.RUN.sector == 1, "edgeFeature": false,
			"map": MapGen.BIOMES[floori(k / 5.0) % 5] if k % 5 == 0 else "storm"}, true)
		r.startBattle(cfg)
		if relay_gap(r) <= 2: near.append(cfg.seed)
		cfg.merge({"obj": "rout", "edgeFeature": true, "map": "belt"}, true)
		r.RUN.map.cond = "war"
		r.startBattle(cfg)
		var lesson: Dictionary = r.B.terrain
		r.RUN.map.cond = "ion"
		r.startBattle(cfg)
		check(r.B.terrain == lesson and not "storm" in lesson.values(), "lesson %d" % cfg.seed)
	print("Hold storms within two hexes of a shortest approach: ", near.size(), "/200 (previously 23/200)")
	check(near.size() == 63, "Hold proximity seeds " + str(near))


func cove(r, sc: Dictionary) -> void:
	# The note lacks history. A preceding open layout selects the Cove at attempt zero.
	sc.merge({"admiral": "sekhmar", "fac_player": "eclipse", "fac": "sunward",
		"fleet": ["d_harvester", "d_totality", "d_totality"], "enemies": ["cathedral", "cathedral", "penitent", "warden"]}, true)
	api.new_battle_scenario(sc)
	r.RUN.map = {"cond": "ion"}
	var cfg: Dictionary = r.B.cfg.duplicate(true)
	cfg.merge({"obj": "hold", "seed": COVE, "map": "belt"}, true)
	r.startBattle(cfg)
	check(r.B.map.id == "05" and r.B.map.attempt == 0 and MapGen._cell(r.B.map.relay) == Vector2i(6, 13), "Cove")
	check(relay_gap(r) == 2, "note_025 was 11 hexes from the nearest approach")


func _init() -> void:
	Guard.arm(self, "pt10_note025_storm_placement_check")
	check(api.load_rules() == "", "tables")
	var scenarios = JSON.parse_string(FileAccess.get_file_as_string("res://rules/test/scenarios.json"))
	api.new_battle_scenario(scenarios.s1)
	var r = api.R
	var run: Dictionary = r.RUN.duplicate(true)
	run.mapHistory = []
	var cfg: Dictionary = r.B.cfg.duplicate(true)
	targets(r)
	sample(r, run, cfg.duplicate(true))
	other_reserves(r, run, cfg, scenarios.t_sworndeploy)
	cove(r, scenarios.s1)
	quit(int(failed > 0))
