# Issue 5052 (FRESH1-P3-AI-SOFTLOCK-FUZZER): Deterministic headless fuzzer covering all 15 Linked Duos,
# all 12 Mk II/III milestones (including Carrier Mk II SPARE-CAP-3), all 6 Boss Relics, and inner-flank
# nebula storms across all 6 canonical factions through live AI turns, abilities, rams, wing launches,
# and mid-battle battle_snapshot save/cold-reload checkpoints to battle completion.
# Run: godot --headless --path godot --script res://rules/test/pt11_p3_ai_softlock_fuzz_test.gd
extends SceneTree
@warning_ignore_start("unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Derive := preload("res://rules/derive.gd")
const MapGen := preload("res://rules/map_gen.gd")

const ALL_FACTIONS: Array[String] = [
	"sunward",
	"meridian",
	"hullbreakers",
	"chorus",
	"glasswrights",
	"eclipse",
]
const ALL_DUOS: Array[String] = [
	"d_jugg",
	"d_bastion",
	"d_ionlance",
	"d_burnswarm",
	"d_hunter",
	"d_inferno",
	"d_ironbrood",
	"d_deadlock",
	"d_arcswarm",
	"d_arcram",
	"d_arcflash",
	"d_predator",
	"d_apexrush",
	"d_solarlance",
	"d_burnrun",
]
const ALL_MK_CLASSES: Array[String] = [
	"Frigate",
	"Destroyer",
	"Cruiser",
	"Carrier",
	"Battleship",
	"Dreadnought",
]
const ALL_BOSS_RELICS: Array[String] = [
	"b_daybreak",
	"b_mandate",
	"b_claim",
	"b_maw",
	"b_unfinished",
	"b_unsetting",
]
const UNIT_NUM_KEYS: Array[String] = [
	"hp",
	"maxHp",
	"shp",
	"shMax",
	"mp",
	"postMp",
	"turnsLeft",
	"evBuff",
	"ev",
	"aim",
	"dmg",
	"armor",
	"shredded",
	"tempHp",
	"overfeedHp",
	"abCd",
	"q",
	"r",
	"facing",
]
const GUN_NUM_KEYS: Array[String] = ["cdLeft", "off", "dmg", "acc", "r"]
const MAX_ACTIONS_PER_BATTLE: int = 1200
const MAX_ROUNDS_PER_BATTLE: int = 60
const MAX_STALL_STREAK: int = 3
const COVE_SEED: int = 1197483706

var _table_cache := API.TableCache.new()
var _fails: int = 0
var _passed: int = 0
var _fail_log: Array[String] = []
var _stats: Dictionary = {}
var _duos_exercised: Dictionary = {}
var _mk_cls_exercised: Dictionary = {}
var _mk_fac_exercised: Dictionary = {}
var _relics_exercised: Dictionary = {}
var _player_facs_exercised: Dictionary = {}
var _enemy_facs_exercised: Dictionary = {}
var _boon_triggers: Dictionary = {}


func _init() -> void:
	GUARD.arm(self, "pt11_p3_ai_softlock_fuzz_test", 120.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok:
		_passed += 1
	else:
		_fails += 1
		if _fail_log.size() < 40:
			_fail_log.append(what)
		printerr("FAIL: " + what)


func _inc(key: String, delta: int = 1) -> void:
	_stats[key] = int(_stats.get(key, 0)) + delta


func _inc_map(table: Dictionary, key: String, delta: int = 1) -> void:
	table[key] = int(table.get(key, 0)) + delta


func _hx(v: Variant) -> int:
	return int(roundf(float(v)))


func _scenarios() -> Array:
	return [
		{
			"name": "s00_sunward_storm_jugg_bastion",
			"seed": 505200,
			"pfac": "sunward",
			"admiral": "vex",
			"fleet": [["cathedral", 3], ["penitent", 2], ["warden", 2]],
			"efac": "meridian",
			"enemies": ["h_dominion", "h_picket", "h_interdictor"],
			"kind": "battle",
			"obj": "rout",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": true,
			"duos": ["d_jugg", "d_bastion", "d_inferno"],
			"relics": ["b_daybreak"],
			"reload_round": 2,
		},
		{
			"name": "s01_sunward_carrier_spare_cap3",
			"seed": 505201,
			"pfac": "sunward",
			"admiral": "ashgrove",
			"lineage": {"id": "ashgrove", "picks": [], "capstone": 0, "mastery": 1},
			"fleet": [["reliquary", 2], ["harrow", 2], ["ascendant", 2]],
			"efac": "eclipse",
			"enemies": ["d_harvester", "d_scythe", "d_jackal"],
			"kind": "battle",
			"obj": "hold",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": true,
			"duos": ["d_arcswarm", "d_burnswarm", "d_predator"],
			"relics": ["b_mandate"],
			"reload_round": 2,
			"check_spare_cap3": true,
		},
		{
			"name": "s02_sunward_dread_mk3_boss",
			"seed": 505202,
			"pfac": "sunward",
			"admiral": "thale",
			"fleet": [["ascendant", 3], ["penitent", 3], ["reliquary", 3]],
			"efac": "hullbreakers",
			"enemies": ["c_boss", "c_raider"],
			"kind": "boss",
			"obj": "rout",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "dark",
			"sector": 1,
			"alt": true,
			"duos": ["d_ionlance", "d_solarlance", "d_ironbrood"],
			"relics": ["b_daybreak", "b_unfinished"],
			"reload_round": 2,
		},
		{
			"name": "s03_meridian_gunline_storm",
			"seed": 505203,
			"pfac": "meridian",
			"admiral": "kassar",
			"fleet": [["h_dominion", 3], ["h_interdictor", 3], ["h_picket", 2]],
			"efac": "sunward",
			"enemies": ["penitent", "warden", "harrow"],
			"kind": "battle",
			"obj": "hold",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": true,
			"duos": ["d_deadlock", "d_arcflash", "d_bastion"],
			"relics": ["b_mandate"],
			"reload_round": 2,
		},
		{
			"name": "s04_meridian_carrier_classic",
			"seed": 505204,
			"pfac": "meridian",
			"admiral": "reyes",
			"fleet": [["h_vanguard", 3], ["h_picket", 3], ["h_interdictor", 2]],
			"efac": "glasswrights",
			"enemies": ["i_song", "i_wisp", "i_blade"],
			"kind": "battle",
			"obj": "rout",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": false,
			"duos": ["d_arcswarm", "d_ironbrood", "d_ionlance"],
			"relics": ["b_unsetting"],
			"reload_round": 2,
		},
		{
			"name": "s05_hullbreakers_ram_rush",
			"seed": 505205,
			"pfac": "hullbreakers",
			"admiral": "grax",
			"fleet": [["c_marauder", 3], ["c_raider", 3], ["c_reaver", 2]],
			"efac": "meridian",
			"enemies": ["h_vanguard", "h_picket", "h_interdictor"],
			"kind": "battle",
			"obj": "rout",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": true,
			"duos": ["d_arcram", "d_apexrush", "d_jugg"],
			"relics": ["b_claim"],
			"reload_round": 2,
		},
		{
			"name": "s06_hullbreakers_carrier_burnrun",
			"seed": 505206,
			"pfac": "hullbreakers",
			"admiral": "mott",
			"fleet": [["c_hulk", 3], ["c_marauder", 2], ["c_raider", 2]],
			"efac": "chorus",
			"enemies": ["b_razor", "b_drone", "b_spitter"],
			"kind": "battle",
			"obj": "rout",
			"shape": "compact",
			"map": "open",
			"arena": "strip",
			"cond": "",
			"sector": 1,
			"alt": true,
			"duos": ["d_burnrun", "d_burnswarm", "d_hunter"],
			"relics": ["b_claim"],
			"reload_round": 2,
		},
		{
			"name": "s07_chorus_overfeed_storm",
			"seed": 505207,
			"pfac": "chorus",
			"admiral": "matriarch",
			"fleet": [["b_brood", 3], ["b_razor", 3], ["b_drone", 2]],
			"efac": "sunward",
			"enemies": ["cathedral", "warden", "reliquary"],
			"kind": "battle",
			"obj": "hold",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": true,
			"duos": ["d_predator", "d_apexrush", "d_ironbrood"],
			"relics": ["b_maw"],
			"storyMods": {"overfeed": 0.15},
			"reload_round": 2,
		},
		{
			"name": "s08_chorus_spitter_boss",
			"seed": 505208,
			"pfac": "chorus",
			"admiral": "mending",
			"fleet": [["b_spitter", 3], ["b_razor", 3], ["b_brood", 2]],
			"efac": "meridian",
			"enemies": ["h_boss", "h_picket"],
			"kind": "boss",
			"obj": "rout",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "dark",
			"sector": 1,
			"alt": true,
			"duos": ["d_burnswarm", "d_hunter", "d_burnrun"],
			"relics": ["b_maw", "b_claim"],
			"reload_round": 2,
		},
		{
			"name": "s09_glasswrights_prism_storm",
			"seed": 505209,
			"pfac": "glasswrights",
			"admiral": "vaelen",
			"fleet": [["i_song", 3], ["i_blade", 3], ["i_wisp", 2]],
			"efac": "eclipse",
			"enemies": ["d_totality", "d_scythe", "d_jackal"],
			"kind": "battle",
			"obj": "rout",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": true,
			"duos": ["d_ionlance", "d_solarlance", "d_arcflash"],
			"relics": ["b_unfinished"],
			"reload_round": 2,
		},
		{
			"name": "s10_glasswrights_carrier_cove",
			"seed": COVE_SEED,
			"pfac": "glasswrights",
			"admiral": "aelith",
			"fleet": [["i_carrier", 3], ["i_song", 2], ["i_wisp", 3]],
			"efac": "sunward",
			"enemies": ["penitent", "harrow", "warden"],
			"kind": "battle",
			"obj": "hold",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": true,
			"duos": ["d_arcswarm", "d_burnrun", "d_deadlock"],
			"relics": ["b_unfinished", "b_unsetting"],
			"reload_round": 2,
		},
		{
			"name": "s11_eclipse_reanimate_storm",
			"seed": 505211,
			"pfac": "eclipse",
			"admiral": "sekhmar",
			"fleet": [["d_totality", 3], ["d_harvester", 3], ["d_scythe", 2]],
			"efac": "glasswrights",
			"enemies": ["i_carrier", "i_song", "i_wisp"],
			"kind": "battle",
			"obj": "rout",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": true,
			"duos": ["d_solarlance", "d_deadlock", "d_inferno"],
			"relics": ["b_unsetting"],
			"reload_round": 2,
		},
		{
			"name": "s12_eclipse_jackal_boss",
			"seed": 505212,
			"pfac": "eclipse",
			"admiral": "khepra",
			"fleet": [["d_harvester", 3], ["d_jackal", 3], ["d_totality", 2]],
			"efac": "eclipse",
			"enemies": ["d_boss", "d_scythe"],
			"kind": "boss",
			"obj": "rout",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "dark",
			"sector": 1,
			"alt": true,
			"duos": ["d_bastion", "d_arcflash", "d_arcram"],
			"relics": ["b_unsetting", "b_daybreak"],
			"reload_round": 2,
		},
		{
			"name": "s13_all_six_relics_stack_boss",
			"seed": 505213,
			"pfac": "sunward",
			"admiral": "malek",
			"fleet": [["cathedral", 3], ["reliquary", 2], ["harrow", 3]],
			"efac": "chorus",
			"enemies": ["b_boss", "b_drone"],
			"kind": "boss",
			"obj": "rout",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": true,
			"duos": ["d_jugg", "d_bastion", "d_ionlance", "d_burnswarm", "d_hunter", "d_inferno"],
			"relics": ["b_daybreak", "b_mandate", "b_claim", "b_maw", "b_unfinished", "b_unsetting"],
			"reload_round": 2,
		},
		{
			"name": "s14_all_nine_new_duos_gauntlet",
			"seed": 505214,
			"pfac": "hullbreakers",
			"admiral": "vesh",
			"fleet": [["c_hulk", 3], ["c_marauder", 3], ["c_reaver", 3]],
			"efac": "glasswrights",
			"enemies": ["i_boss", "i_wisp"],
			"kind": "boss",
			"obj": "rout",
			"shape": "open",
			"map": "storm",
			"arena": "square",
			"cond": "ion",
			"sector": 1,
			"alt": true,
			"duos": [
				"d_ironbrood",
				"d_deadlock",
				"d_arcswarm",
				"d_arcram",
				"d_arcflash",
				"d_predator",
				"d_apexrush",
				"d_solarlance",
				"d_burnrun",
			],
			"relics": ["b_claim", "b_maw", "b_unfinished"],
			"reload_round": 2,
		},
	]


func _make_api(use_cache: bool = true) -> API:
	var inst: API = API.new()
	var err: String = inst.load_rules(API.TABLES_PATH, _table_cache if use_cache else null)
	_check(err == "", "load_rules succeeded (cache=%s, err=%s)" % [str(use_cache), err])
	return inst


func _build_run_and_cfg(R: Variant, spec: Dictionary) -> Dictionary:
	var seed_val: int = int(spec["seed"])
	R.UID = 1
	R.rng.rnd_seed(seed_val)
	var boons: Array = []
	var duos: Array = spec.get("duos", [])
	for duo_val in duos:
		boons.append({"id": str(duo_val), "r": 0})
	var extra_boons: Array = spec.get("extra_boons", [])
	for eb_val in extra_boons:
		var eb: Dictionary = eb_val
		boons.append(eb.duplicate(true))
	var relics: Array = []
	for r_val in (spec.get("relics", []) as Array):
		relics.append(str(r_val))
	var run: Dictionary = {
		"admiral": str(spec["admiral"]),
		"fac": str(spec["pfac"]),
		"credits": 0,
		"cpCap": 40,
		"sector": int(spec.get("sector", 1)),
		"relics": relics,
		"inventory": [],
		"fleet": [],
		"boons": boons,
		"patrons": [],
		"stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0},
		"fallen": [],
		"mapHistory": [],
	}
	var cond: String = str(spec.get("cond", ""))
	if cond != "":
		run["map"] = {"cond": cond}
	if spec.has("lineage"):
		var lin: Dictionary = spec["lineage"]
		run["lineage"] = lin.duplicate(true)
	R.RUN = run
	var fleet_list: Array = run["fleet"]
	var spec_fleet: Array = spec["fleet"]
	for pair_val in spec_fleet:
		var pair: Array = pair_val
		var tpl: String = str(pair[0])
		var mk_val: int = int(pair[1])
		var ship: Dictionary = R.newShip(tpl, false)
		ship["mk"] = mk_val
		var derived: Dictionary = R.derive(ship)
		ship["hp"] = float(derived["maxHp"])
		fleet_list.append(ship)
	if not fleet_list.is_empty():
		var flag_ship: Dictionary = fleet_list[0]
		run["flagUid"] = str(flag_ship["uid"])
	var enemy_entries: Array = []
	for etpl_val in (spec["enemies"] as Array):
		enemy_entries.append({"tpl": str(etpl_val)})
	var cfg: Dictionary = {
		"kind": str(spec["kind"]),
		"fac": str(spec["efac"]),
		"col": 3,
		"seed": seed_val,
		"obj": str(spec["obj"]),
		"shape": str(spec["shape"]),
		"map": str(spec["map"]),
		"dep": "line",
		"enemies": enemy_entries,
		"alt": bool(spec.get("alt", true)),
	}
	var arena: String = str(spec.get("arena", ""))
	if arena != "":
		cfg["arena"] = arena
	if spec.has("storyMods"):
		var sm: Dictionary = spec["storyMods"]
		cfg["storyMods"] = sm.duplicate(true)
	return {"run": run, "cfg": cfg}


func _start_scenario_api(spec: Dictionary, use_cache: bool = true) -> API:
	var inst: API = _make_api(use_cache)
	if inst.halted != "":
		return inst
	inst.set_ai_level("veteran")
	inst.round_saves = true
	var built: Dictionary = _build_run_and_cfg(inst.R, spec)
	inst.new_battle(built["run"] as Dictionary, built["cfg"] as Dictionary)
	return inst


func _verify_pre_swarm_map_validate(spec: Dictionary) -> void:
	# MapGen.validate() checks radius-2 clear rings around every deployed unit including wings,
	# before battle_api._prep() runs Round 1 swarmPhase("player") and flies wings into terrain.
	var inst: API = _make_api(true)
	if inst.halted != "":
		return
	var R: Variant = inst.R
	var built: Dictionary = _build_run_and_cfg(R, spec)
	var cfg: Dictionary = (built["cfg"] as Dictionary).duplicate(true)
	cfg.erase("alt")
	R.RUN = built["run"]
	R.startBattle(cfg, false)
	_check(R.B != null and MapGen.validate(R), "%s: pre-swarm MapGen.validate passes on storm board" % str(spec["name"]))


func _verify_tables(R: Variant) -> void:
	var missing_duos: Array[String] = []
	for duo_id: String in ALL_DUOS:
		if not R.TB.BOONS.has(duo_id) or not R.jt((R.TB.BOONS[duo_id] as Dictionary).get("duo")):
			missing_duos.append(duo_id)
	_check(missing_duos.is_empty(), "all 15/15 Linked Duos exist in tables (%s)" % [missing_duos])

	var missing_cls: Array[String] = []
	var cls_tbl: Dictionary = R.TB.MK_TRAITS["cls"]
	for cls_name: String in ALL_MK_CLASSES:
		if not cls_tbl.has(cls_name):
			missing_cls.append(cls_name)
	var missing_fac: Array[String] = []
	var fac_tbl: Dictionary = R.TB.MK_TRAITS["fac"]
	for fac_name: String in ALL_FACTIONS:
		if not fac_tbl.has(fac_name):
			missing_fac.append(fac_name)
	_check(missing_cls.is_empty() and missing_fac.is_empty(), "all 12/12 Mk II/III milestones exist in tables (%s, %s)" % [missing_cls, missing_fac])

	var missing_relics: Array[String] = []
	for relic_id: String in ALL_BOSS_RELICS:
		if not R.TB.RELICS.has(relic_id):
			missing_relics.append(relic_id)
	_check(missing_relics.is_empty(), "all 6/6 Boss Relics exist in tables (%s)" % [missing_relics])


func _tally_events(evs: Array, wing_ids_seen: Dictionary) -> void:
	for ev_val in evs:
		if not (ev_val is Dictionary):
			continue
		var ev: Dictionary = ev_val
		var t: String = str(ev.get("t", ""))
		match t:
			"move":
				_inc("moves")
			"fire":
				_inc("shots")
			"ability":
				_inc("abilities")
			"blink":
				_inc("abilities")
			"ram":
				_inc("rams")
			"order":
				if str(ev.get("order", "")) == "brace":
					_inc("braces")
			"command":
				_inc("commands")
			"wing":
				_inc("wing_events")
				var wid: String = str(ev.get("unit", ""))
				if wid != "":
					wing_ids_seen[wid] = true
			"tick":
				if str(ev.get("kind", "")) == "storm":
					_inc("storm_ticks")
			"risen":
				_inc("risen")
			"death":
				_inc("deaths")
			"halt":
				_check(false, "unexpected halt event: %s" % str(ev.get("why", "")))


func _verify_deployment_features(inst: API, spec: Dictionary) -> void:
	var R: Variant = inst.R
	var sname: String = str(spec["name"])
	_check(inst.halted == "", "%s: battle started without halt (%s)" % [sname, inst.halted])
	_check(inst.cfg_errors.is_empty(), "%s: zero cfg_errors (%s)" % [sname, inst.cfg_errors])
	_check(inst.phase in ["player", "enemy", "over"], "%s: valid opening phase (%s)" % [sname, inst.phase])

	var p_caps: Array = R.caps("player")
	_check(not p_caps.is_empty(), "%s: player capitals deployed" % sname)
	var sample_u: Dictionary = p_caps[0]
	var sample_fx: Dictionary = sample_u["fx"]

	# Verify every configured Linked Duo is live in player unit fx.
	var duos: Array = spec.get("duos", [])
	for duo_val in duos:
		var duo_id: String = str(duo_val)
		var duo_fx: Dictionary = Derive.boon_fx(duo_id, 1.0)
		var all_present: bool = not duo_fx.is_empty()
		for k_val in duo_fx.keys():
			var k: String = str(k_val)
			if float(R.z0(sample_fx.get(k))) <= 0.0:
				all_present = false
		_check(R.hasBoon(duo_id) and all_present, "%s: Linked Duo %s active on live fleet" % [sname, duo_id])
		if R.hasBoon(duo_id) and all_present:
			_inc_map(_duos_exercised, duo_id)

	# Verify every configured Boss Relic is live in RUN and active in battle rules.
	var relics: Array = spec.get("relics", [])
	for r_val in relics:
		var relic_id: String = str(r_val)
		var rrow: Dictionary = R.TB.RELICS[relic_id]
		var relic_ok: bool = (R.RUN["relics"] as Array).has(relic_id)
		var r_fx: Variant = rrow.get("fx")
		if r_fx is Dictionary:
			for k_val in (r_fx as Dictionary).keys():
				if float(R.z0(sample_fx.get(str(k_val)))) <= 0.0:
					relic_ok = false
		var r_run: Variant = rrow.get("run")
		if r_run is Dictionary:
			for k_val in (r_run as Dictionary).keys():
				if R.rfx(str(k_val)) <= 0.0:
					relic_ok = false
		if relic_id == "b_unsetting":
			for u_val in p_caps:
				var pu: Dictionary = u_val
				if not R.jt(pu.get("fold")):
					relic_ok = false
		if relic_id == "b_daybreak":
			if float(R.cmdTier()) < 1.0:
				relic_ok = false
		_check(relic_ok, "%s: Boss Relic %s active in live battle" % [sname, relic_id])
		if relic_ok:
			_inc_map(_relics_exercised, relic_id)

	# Verify every Mk II class milestone and Mk III faction masterwork on live player ships.
	for u_val in p_caps:
		var pu: Dictionary = u_val
		if not (pu.get("ship") is Dictionary):
			continue
		var ship: Dictionary = pu["ship"]
		var mk_val: int = int(R.z0(ship.get("mk")))
		var traits: Array = Derive.mk_traits(ship, R.HULLS, R.FACTIONS, R.TB)
		var pu_fx: Dictionary = pu["fx"]
		var u_cls: String = str(pu.get("cls", ""))
		var u_fac: String = str(pu.get("fac", ""))
		if mk_val >= 2:
			_check(traits.size() >= 1, "%s: %s Mk %d carries class milestone" % [sname, str(pu["tpl"]), mk_val])
			var cls_row: Dictionary = R.TB.MK_TRAITS["cls"][u_cls]
			var cls_fx: Dictionary = cls_row["fx"]
			var cls_ok: bool = true
			for k_val in cls_fx.keys():
				if float(R.z0(pu_fx.get(str(k_val)))) <= 0.0:
					cls_ok = false
			_check(cls_ok, "%s: %s Mk %d class %s fx live" % [sname, str(pu["tpl"]), mk_val, u_cls])
			if cls_ok:
				_inc_map(_mk_cls_exercised, u_cls)
		if mk_val >= 3:
			_check(traits.size() >= 2, "%s: %s Mk 3 carries faction masterwork" % [sname, str(pu["tpl"])])
			var fac_row: Dictionary = R.TB.MK_TRAITS["fac"][u_fac]
			var fac_fx: Dictionary = fac_row["fx"]
			var fac_ok: bool = true
			for k_val in fac_fx.keys():
				if float(R.z0(pu_fx.get(str(k_val)))) <= 0.0:
					fac_ok = false
			_check(fac_ok, "%s: %s Mk 3 faction %s fx live" % [sname, str(pu["tpl"]), u_fac])
			if fac_ok:
				_inc_map(_mk_fac_exercised, u_fac)

	# Verify Carrier Mk II SPARE-CAP-3 in Scenario 1 (Ashgrove Mastery I + Reliquary Mk II = 3 spareWings, 6 wingSpare).
	if bool(spec.get("check_spare_cap3", false)):
		var rel: Dictionary = {}
		for u_val in p_caps:
			var pu: Dictionary = u_val
			if str(pu["tpl"]) == "reliquary":
				rel = pu
				break
		_check(not rel.is_empty(), "%s: reliquary deployed for SPARE-CAP-3 check" % sname)
		if not rel.is_empty():
			var sw: int = int(R.z0((rel["fx"] as Dictionary).get("spareWings")))
			var aboard: int = int(R.wingSpare(rel))
			_check(sw == 3 and aboard == 6, "%s: SPARE-CAP-3 holds live (spareWings=%d want 3, wingSpare=%d want 6)" % [sname, sw, aboard])
			_inc("spare_cap3_verified")

	# Verify Chorus overfeedHp when configured.
	if spec.has("storyMods"):
		var sm: Dictionary = spec["storyMods"]
		if float(sm.get("overfeed", 0.0)) > 0.0:
			var has_overfeed: bool = false
			for u_val in p_caps:
				var pu: Dictionary = u_val
				if float(R.z0(pu.get("overfeedHp"))) > 0.0:
					has_overfeed = true
			_check(has_overfeed, "%s: Chorus overfeedHp deployed > 0" % sname)
			if has_overfeed:
				_inc("overfeed_battles")

	# Verify Glasswrights cannot Brace (FAC_GATES.glasswrights.noBrace).
	if str(spec["pfac"]) == "glasswrights":
		_check(not R.canOrder(sample_u, "brace"), "%s: Glasswright ship refuses Brace" % sname)

	# Verify storm terrain and inner-flank storm placement on storm scenarios.
	var terrain: Dictionary = R.B["terrain"]
	var storm_count: int = 0
	var inner_flank_count: int = 0
	var neb_count: int = 0
	for key_val in terrain.keys():
		var t_kind: String = str(terrain[key_val])
		if t_kind == "neb":
			neb_count += 1
		elif t_kind == "storm":
			storm_count += 1
			var parts: PackedStringArray = str(key_val).split(",")
			if parts.size() == 2:
				var row_r: int = int(parts[1])
				if row_r >= 5 and row_r <= 16:
					inner_flank_count += 1
	var has_player_wings: bool = false
	for u_val in (R.B["units"] as Array):
		var u: Dictionary = u_val
		if str(u["side"]) == "player" and R.jt(u.get("isSq")) and not R.jt(u.get("dead")):
			has_player_wings = true
			break
	if str(spec["map"]) == "storm" or str(spec.get("cond", "")) == "ion":
		# api.new_battle() runs MapGen.validate() inside startBattle() before _prep() flies player wings
		# in Round 1 swarmPhase("player"). Post-prep, check board/capital invariants for all storm boards
		# and full MapGen.validate() directly when no player wings have moved yet.
		var board_ok: bool = int(R.B.get("spawnCleared", -1)) == 0 and MapGen.separated(R) and MapGen.capital_routes(R)
		if not has_player_wings:
			board_ok = board_ok and MapGen.validate(R)
		_check(board_ok, "%s: storm board invariants pass (player_wings=%s)" % [sname, str(has_player_wings)])
		_check(storm_count >= 4, "%s: storm hexes present (%d)" % [sname, storm_count])
		_inc("storm_battles")
		_inc("storm_hexes", storm_count)
		if inner_flank_count > 0:
			_inc("inner_flank_storm_battles")
			_inc("inner_flank_storm_hexes", inner_flank_count)
	if neb_count > 0:
		_inc("nebula_hexes", neb_count)

	# Record canonical factions exercised.
	_inc_map(_player_facs_exercised, str(spec["pfac"]))
	_inc_map(_enemy_facs_exercised, str(spec["efac"]))


func _check_invariants(inst: API, sname: String, tag: String) -> bool:
	var R: Variant = inst.R
	var B: Dictionary = R.B
	var label: String = "%s [%s]" % [sname, tag]
	if inst.halted != "":
		_check(false, "%s: battle halted: %s" % [label, inst.halted])
		return false
	if R.not_ported != "":
		_check(false, "%s: not_ported set: %s" % [label, R.not_ported])
		return false
	if not (inst.phase in ["player", "enemy", "over"]):
		_check(false, "%s: invalid phase %s" % [label, inst.phase])
		return false
	var side_str: String = str(B.get("side", ""))
	if not (side_str in ["player", "enemy"]):
		_check(false, "%s: invalid B.side %s" % [label, side_str])
		return false
	var round_n: int = int(B.get("round", 0))
	if round_n < 1:
		_check(false, "%s: invalid round %d" % [label, round_n])
		return false
	if not R.deferred.is_empty():
		_check(false, "%s: deferred queue not empty (%d)" % [label, R.deferred.size()])
		return false
	if R._end_hold or R._loss_waits or R._evc or int(R._volleyDepth) != 0 or B.get("volleyMul") != null:
		_check(false, "%s: open volley/hold/eval state after settle" % label)
		return false
	if B.get("mirrorQ") != null:
		_check(false, "%s: mirrorQ left open after settle" % label)
		return false

	var seats: Dictionary = {}
	var units: Array = B["units"]
	for u_val in units:
		var u: Dictionary = u_val
		var uid: String = str(u.get("id", "?"))
		var who: String = "%s %s(%s)" % [label, str(u.get("tpl", "?")), uid]
		for k: String in UNIT_NUM_KEYS:
			var v: Variant = u.get(k)
			if v is float and not is_finite(float(v)):
				_check(false, "%s: non-finite %s=%s" % [who, k, str(v)])
				return false
		var weapons: Array = u.get("weapons", [])
		for w_val in weapons:
			var w: Dictionary = w_val
			for gk: String in GUN_NUM_KEYS:
				var gv: Variant = w.get(gk)
				if gv is float and not is_finite(float(gv)):
					_check(false, "%s: non-finite weapon %s=%s" % [who, gk, str(gv)])
					return false

		var hp: float = float(u["hp"])
		var max_hp: float = float(u["maxHp"])
		var shp: float = float(R.z0(u.get("shp")))
		var sh_max: float = float(R.z0(u.get("shMax")))
		var overfeed: float = float(R.z0(u.get("overfeedHp")))
		var temp_hp: float = float(R.z0(u.get("tempHp")))
		var dead: bool = R.jt(u.get("dead"))
		var fled: bool = R.jt(u.get("fled"))
		var exited: bool = R.jt(u.get("exited"))
		var tree_off: bool = R.jt(u.get("treeOff"))
		var is_sq: bool = R.jt(u.get("isSq"))

		if max_hp <= 0.0 or hp < 0.0 or hp > max_hp + 1e-6:
			_check(false, "%s: corrupt HP hp=%s maxHp=%s" % [who, str(hp), str(max_hp)])
			return false
		if overfeed < 0.0 or temp_hp < 0.0:
			_check(false, "%s: negative overfeedHp/tempHp (%s, %s)" % [who, str(overfeed), str(temp_hp)])
			return false
		if not dead and hp <= 0.0:
			_check(false, "%s: zombie unit dead==false with hp=%s" % [who, str(hp)])
			return false
		if dead and not fled and not exited and absf(hp) > 1e-6:
			_check(false, "%s: dead non-fled unit still has hp=%s" % [who, str(hp)])
			return false

		var sh_top: float = float(R.JSM.jsround(sh_max * 1.5)) if str(u["side"]) == "player" else sh_max
		if sh_max < 0.0 or shp < -1e-6 or shp > sh_top + 1e-6:
			_check(false, "%s: corrupt shields shp=%s shMax=%s top=%s" % [who, str(shp), str(sh_max), str(sh_top)])
			return false
		var sh_arr: Variant = u.get("sh")
		if not (sh_arr is Array) or (sh_arr as Array).size() != 4:
			_check(false, "%s: invalid sh array" % who)
			return false
		for sv in (sh_arr as Array):
			if not (sv is int or (sv is float and is_finite(float(sv)))) or float(sv) < -1e-6:
				_check(false, "%s: invalid sh entry %s" % [who, str(sv)])
				return false

		for mk_k: String in ["mp", "postMp", "turnsLeft"]:
			if float(R.z0(u.get(mk_k))) < -1e-6:
				_check(false, "%s: negative %s=%s" % [who, mk_k, str(u.get(mk_k))])
				return false

		var shredded: float = float(R.z0(u.get("shredded")))
		if shredded < -1e-6 or shredded > 0.15 + 1e-6:
			_check(false, "%s: shredded out of bounds %s" % [who, str(shredded)])
			return false
		var ev_buff: float = float(R.z0(u.get("evBuff")))
		if ev_buff < -1e-6 or ev_buff > float(R.TB.FX_CAPS.ev) + 1e-6:
			_check(false, "%s: evBuff out of bounds %s" % [who, str(ev_buff)])
			return false

		var spare_val: Variant = u.get("spare")
		if spare_val != null and int(spare_val) < 0:
			_check(false, "%s: negative spare wings %d" % [who, int(spare_val)])
			return false

		var sec_val: Variant = u.get("sec")
		if sec_val is Dictionary:
			var sec_dict: Dictionary = sec_val
			for sk_val in sec_dict.keys():
				var srow: Dictionary = sec_dict[sk_val]
				var s_hp: float = float(srow["hp"])
				var s_max: float = float(srow["max"])
				if not is_finite(s_hp) or not is_finite(s_max) or s_hp < -1e-6 or s_hp > s_max + 1e-6:
					_check(false, "%s: section %s hp=%s max=%s" % [who, str(sk_val), str(s_hp), str(s_max)])
					return false
				if (s_hp <= 0.0) != R.jt(srow.get("broken")):
					_check(false, "%s: section %s broken mismatch (hp=%s broken=%s)" % [who, str(sk_val), str(s_hp), str(srow.get("broken"))])
					return false

		if not dead and not tree_off:
			var qf: float = float(u["q"])
			var rf: float = float(u["r"])
			if absf(qf - roundf(qf)) > 1e-6 or absf(rf - roundf(rf)) > 1e-6:
				_check(false, "%s: non-integer coords (%s, %s)" % [who, str(qf), str(rf)])
				return false
			var qi: int = int(roundf(qf))
			var ri: int = int(roundf(rf))
			if not R.onBoard(qi, ri):
				_check(false, "%s: living unit off board (%d, %d)" % [who, qi, ri])
				return false
			if not is_sq:
				var foot: Array = R.footOf(u)
				for fh_val in foot:
					var fh: Dictionary = fh_val
					var fq: int = _hx(fh["q"])
					var fr: int = _hx(fh["r"])
					if not R.onBoard(fq, fr):
						_check(false, "%s: footprint hex off board (%d, %d)" % [who, fq, fr])
						return false
					var hk: String = R.hkey(fq, fr)
					if seats.has(hk):
						_check(false, "%s: overlapping hex %s with %s" % [who, hk, str(seats[hk])])
						return false
					seats[hk] = uid

	var is_over: bool = R.jt(B.get("over"))
	if inst.phase == "over" and not is_over:
		_check(false, "%s: phase is over but B.over is falsy" % label)
		return false
	if is_over and inst.phase != "over":
		_check(false, "%s: B.over=%s but phase=%s" % [label, str(B.get("over")), inst.phase])
		return false
	if is_over and not (str(B.get("over")) in ["win", "loss"]):
		_check(false, "%s: invalid B.over value %s" % [label, str(B.get("over"))])
		return false
	if inst.phase == "player" and inst._alt:
		var act_u: Variant = B.get("activeUnit")
		if act_u is Dictionary and R.jt((act_u as Dictionary).get("dead")):
			_check(false, "%s: activeUnit is dead while phase is player" % label)
			return false
	return true


func _state_sig(inst: API, classic_done_count: int) -> int:
	var R: Variant = inst.R
	var B: Dictionary = R.B
	var act_id: String = ""
	var act_u: Variant = B.get("activeUnit")
	if act_u is Dictionary:
		act_id = str((act_u as Dictionary).get("id", ""))
	var rows: Array = [
		int(B["round"]),
		inst.phase,
		str(B.get("side", "")),
		str(B.get("over", "")),
		act_id,
		inst._queue.size(),
		int(R.rng.rng_s),
		classic_done_count,
	]
	for u_val in (B["units"] as Array):
		var u: Dictionary = u_val
		rows.append([
			str(u["id"]),
			int(roundf(float(u["q"]))),
			int(roundf(float(u["r"]))),
			int(u["facing"]),
			float(u["hp"]),
			float(R.z0(u.get("shp"))),
			float(R.z0(u.get("mp"))),
			float(R.z0(u.get("postMp"))),
			R.jt(u.get("activated")),
			R.jt(u.get("dead")),
			R.jt(u.get("braced")),
			int(R.z0(u.get("abCd"))),
			int(R.z0(u.get("spare"))),
		])
	return hash(rows)


func _battle_digest(inst: API, actions: int) -> Dictionary:
	var R: Variant = inst.R
	var B: Dictionary = R.B
	var unit_rows: Array = []
	for u_val in (B["units"] as Array):
		var u: Dictionary = u_val
		unit_rows.append([
			str(u["id"]),
			str(u["tpl"]),
			str(u["side"]),
			float(u["hp"]),
			float(R.z0(u.get("shp"))),
			int(roundf(float(u["q"]))),
			int(roundf(float(u["r"]))),
			int(u["facing"]),
			R.jt(u.get("dead")),
			R.jt(u.get("fled")),
			R.jt(u.get("exited")),
			float(R.z0(u.get("dealt"))),
			int(R.z0(u.get("kills"))),
		])
	return {
		"outcome": str(B.get("over", "")),
		"end_cause": str(R.end_cause),
		"round": int(B["round"]),
		"actions": actions,
		"rng_s": int(R.rng.rng_s),
		"units": unit_rows,
	}


func _pick_player_unit(inst: API, classic_done: Dictionary) -> Variant:
	var R: Variant = inst.R
	var B: Dictionary = R.B
	if inst._alt:
		var act_u: Variant = B.get("activeUnit")
		if act_u is Dictionary:
			return act_u
		for u_val in (B["units"] as Array):
			var u: Dictionary = u_val
			if str(u["side"]) == "player" and not R.jt(u.get("dead")) and not R.jt(u.get("isSq")) and not R.jt(u.get("treeOff")) and not R.jt(u.get("activated")):
				return u
		return null
	for u_val in (B["units"] as Array):
		var u: Dictionary = u_val
		if str(u["side"]) == "player" and not R.jt(u.get("dead")) and not R.jt(u.get("isSq")) and not R.jt(u.get("treeOff")):
			if not classic_done.has(str(u["id"])):
				return u
	return null


func _issue_wing_orders(inst: API) -> void:
	var R: Variant = inst.R
	var enemies: Array = R.alive("enemy")
	if enemies.is_empty():
		return
	var target: Dictionary = enemies[0]
	var target_id: String = str(target["id"])
	for u_val in (R.B["units"] as Array):
		var u: Dictionary = u_val
		if str(u["side"]) == "player" and R.jt(u.get("isSq")) and not R.jt(u.get("dead")) and u.get("wingOrder") == null:
			if inst.wing_order(str(u["id"]), target_id):
				_inc("wing_orders")


func _cold_reload_round(inst: API, sname: String, use_cache: bool, count_telemetry: bool = true) -> API:
	var snap: Dictionary = inst.take_round_snapshot()
	_check(not snap.is_empty() and inst.round_snap_error == "", "%s: round snapshot captured cleanly (err=%s)" % [sname, inst.round_snap_error])
	if snap.is_empty():
		return inst
	var bytes: PackedByteArray = snap["bytes"]
	var snap_size: int = int(snap["size"])
	var snap_fp: String = str(snap["fp"])
	var snap_round: int = int(snap["round"])
	var unpacked: Dictionary = API.Snap.unpack(bytes, snap_size)
	_check(not unpacked.has("error"), "%s: battle_snapshot.unpack succeeded (%s)" % [sname, str(unpacked.get("error", ""))])
	var before_sig: int = _state_sig(inst, 0)

	var fresh: API = _make_api(use_cache)
	var restore_err: String = fresh.restore_round(bytes, snap_size, snap_fp)
	_check(restore_err == "", "%s: restore_round succeeded (%s)" % [sname, restore_err])
	if restore_err != "":
		return inst
	fresh.round_saves = true
	var after_sig: int = _state_sig(fresh, 0)
	_check(int(fresh.R.B["round"]) == snap_round and fresh.phase == "player" and after_sig == before_sig,
		"%s: cold-reloaded state matches pre-save round %d (sig %d vs %d)" % [sname, snap_round, after_sig, before_sig])
	fresh.take_events()
	if count_telemetry:
		_inc("snapshot_reloads")
	return fresh


func _play_scenario(spec: Dictionary, do_reload: bool, cold_uncached_reload: bool = false, count_telemetry: bool = true) -> Dictionary:
	var sname: String = str(spec["name"])
	var inst: API = _start_scenario_api(spec, not cold_uncached_reload)
	if inst.halted != "":
		return {"ok": false, "digest": {}}
	var wing_ids_seen: Dictionary = {}
	if count_telemetry:
		_verify_deployment_features(inst, spec)
	var init_evs: Array = inst.take_events()
	if count_telemetry:
		_tally_events(init_evs, wing_ids_seen)
	if not _check_invariants(inst, sname, "start"):
		return {"ok": false, "digest": {}}

	var reload_round: int = int(spec.get("reload_round", 2))
	var reloaded: bool = false
	var actions: int = 0
	var stall_streak: int = 0
	var classic_done: Dictionary = {}
	var classic_round: int = int(inst.R.B["round"])
	var prev_sig: int = _state_sig(inst, 0)

	while inst.phase != "over":
		actions += 1
		if actions > MAX_ACTIONS_PER_BATTLE:
			_check(false, "%s: exceeded max actions (%d) at round %d phase %s" % [sname, MAX_ACTIONS_PER_BATTLE, int(inst.R.B["round"]), inst.phase])
			return {"ok": false, "digest": {}}
		var cur_round: int = int(inst.R.B["round"])
		if cur_round > MAX_ROUNDS_PER_BATTLE:
			_check(false, "%s: infinite turn loop exceeded %d rounds" % [sname, MAX_ROUNDS_PER_BATTLE])
			return {"ok": false, "digest": {}}

		if do_reload and not reloaded and inst.phase == "player" and inst.round_snap_round >= reload_round:
			inst = _cold_reload_round(inst, sname, not cold_uncached_reload, count_telemetry)
			reloaded = true
			classic_done.clear()
			classic_round = int(inst.R.B["round"])
			prev_sig = _state_sig(inst, 0)
			if not _check_invariants(inst, sname, "post_reload"):
				return {"ok": false, "digest": {}}

		var R: Variant = inst.R
		if inst.phase == "player":
			_check(str(R.B.get("side", "")) == "player", "%s: B.side is player during player phase" % sname)
			if not inst._alt and int(R.B["round"]) != classic_round:
				classic_done.clear()
				classic_round = int(R.B["round"])

			var me_val: Variant = _pick_player_unit(inst, classic_done)
			if me_val == null:
				if inst._alt:
					_check(false, "%s: SOFTLOCK in alternating player phase with zero pending player ships at round %d" % [sname, int(R.B["round"])])
					return {"ok": false, "digest": {}}
				inst.end_turn()
				var end_evs: Array = inst.take_events()
				if count_telemetry:
					_tally_events(end_evs, wing_ids_seen)
			else:
				var me: Dictionary = me_val
				var uid: String = str(me["id"])
				var r0: int = int(R.B["round"])
				if count_telemetry:
					_issue_wing_orders(inst)
				else:
					var foes_r: Array = R.alive("enemy")
					if not foes_r.is_empty():
						var tgt_r: Dictionary = foes_r[0]
						for u_val in (R.B["units"] as Array):
							var sq: Dictionary = u_val
							if str(sq["side"]) == "player" and R.jt(sq.get("isSq")) and not R.jt(sq.get("dead")) and sq.get("wingOrder") == null:
								inst.wing_order(str(sq["id"]), str(tgt_r["id"]))

				# Exercise Admiral Command cleanly (round 1 with Daybreak, round 2+ otherwise).
				if inst.can_command() and ((r0 == 1 and (R.RUN["relics"] as Array).has("b_daybreak")) or r0 >= 2):
					inst.command()

				# Exercise explicit Brace with Bastion / Sunward Mk III when shields are damaged.
				if inst.phase == "player" and int(R.B["round"]) == r0:
					var me_b: Variant = inst.unit(uid)
					if me_b is Dictionary:
						var mb: Dictionary = me_b
						var mb_mk: int = int(R.z0((mb["ship"] as Dictionary).get("mk"))) if mb.get("ship") is Dictionary else 1
						var wants_brace: bool = R.hasBoon("d_bastion") or (str(mb["fac"]) == "sunward" and mb_mk >= 3)
						if wants_brace and R.canOrder(mb, "brace") and float(R.z0(mb.get("shp"))) < float(R.z0(mb.get("shMax"))) and (r0 + actions) % 2 == 0:
							inst.order(uid, "brace")

				# Exercise explicit Ram when ram Duos or Hullbreakers Mk III line up a legal ram.
				if inst.phase == "player" and int(R.B["round"]) == r0:
					var me_r: Variant = inst.unit(uid)
					if me_r is Dictionary:
						var mr: Dictionary = me_r
						var wants_ram: bool = R.hasBoon("d_jugg") or R.hasBoon("d_arcram") or R.hasBoon("d_apexrush") or str(mr["fac"]) == "hullbreakers"
						if wants_ram and not R.jt(mr.get("dead")) and not R.jt(mr.get("activated")) and R.ramInfo(mr) != null:
							inst.ram(uid)

				# Hand off remaining activation decisions to live player AI (move, abilities, fire, fade).
				if inst.phase == "player" and int(R.B["round"]) == r0:
					var me_a: Variant = inst.unit(uid)
					if me_a is Dictionary:
						var ma: Dictionary = me_a
						if not R.jt(ma.get("dead")) and not R.jt(ma.get("activated")):
							inst.ai_activate(uid)

				# Close out any idle activation cleanly so turns always advance.
				if inst._alt:
					if inst.phase == "player" and int(R.B["round"]) == r0:
						var me_e: Variant = inst.unit(uid)
						if me_e is Dictionary and not R.jt((me_e as Dictionary).get("activated")):
							inst.end_activation(uid)
				else:
					classic_done[uid] = true

				var p_evs: Array = inst.take_events()
				if count_telemetry:
					_tally_events(p_evs, wing_ids_seen)
		elif inst.phase == "enemy":
			_check(str(R.B.get("side", "")) == "enemy", "%s: B.side is enemy during enemy phase" % sname)
			var e_evs: Array = inst.step()
			if count_telemetry:
				_inc("enemy_steps")
				_tally_events(e_evs, wing_ids_seen)
		else:
			_check(false, "%s: unexpected phase %s" % [sname, inst.phase])
			return {"ok": false, "digest": {}}

		if not _check_invariants(inst, sname, "a%d_r%d" % [actions, int(inst.R.B["round"])]):
			return {"ok": false, "digest": {}}

		var cur_sig: int = _state_sig(inst, classic_done.size())
		if cur_sig == prev_sig:
			stall_streak += 1
			if stall_streak >= MAX_STALL_STREAK:
				_check(false, "%s: SOFTLOCK detected (state unchanged for %d consecutive actions at round %d phase %s)" % [sname, stall_streak, int(inst.R.B["round"]), inst.phase])
				return {"ok": false, "digest": {}}
		else:
			stall_streak = 0
			prev_sig = cur_sig

	if count_telemetry:
		_inc("battles_completed")
		_inc("total_actions", actions)
		_inc("total_rounds", int(inst.R.B["round"]))
		_inc("unique_wings", wing_ids_seen.size())
		var bstats: Variant = inst.R.B.get("boonStats")
		if bstats is Dictionary:
			for bk_val in (bstats as Dictionary).keys():
				var bk: String = str(bk_val)
				var cnt: int = int(inst.R.z0((bstats as Dictionary).get(bk)))
				if cnt > 0:
					_inc_map(_boon_triggers, bk, cnt)
					_inc("boon_triggers_total", cnt)
	return {"ok": true, "reloaded": reloaded, "digest": _battle_digest(inst, actions)}


func _run_crucible_spare_cap3_and_wing_launch() -> void:
	# Crucible A: Verify SPARE-CAP-3 under Epic Spore Hatch overflow AND live Round 2 replacement wing launch.
	var spec: Dictionary = {
		"name": "crucible_a_spare_cap3_wing_launch",
		"seed": 505291,
		"pfac": "sunward",
		"admiral": "ashgrove",
		"lineage": {"id": "ashgrove", "picks": [], "capstone": 0, "mastery": 1},
		"fleet": [["reliquary", 2], ["warden", 2]],
		"efac": "meridian",
		"enemies": ["h_dominion", "h_vanguard", "h_interdictor"],
		"kind": "battle",
		"obj": "rout",
		"shape": "open",
		"map": "storm",
		"arena": "square",
		"cond": "ion",
		"sector": 2,
		"alt": true,
		"duos": ["d_arcswarm", "d_burnswarm"],
		"extra_boons": [{"id": "h_hatch", "r": 2}],
		"relics": ["b_mandate"],
	}
	var inst: API = _start_scenario_api(spec, true)
	if inst.halted != "":
		return
	var R: Variant = inst.R
	var wing_ids: Dictionary = {}
	_tally_events(inst.take_events(), wing_ids)
	_check(_check_invariants(inst, "crucible_a", "start"), "crucible_a: start invariants")

	var carrier: Dictionary = {}
	for u_val in R.caps("player"):
		var pu: Dictionary = u_val
		if str(pu["tpl"]) == "reliquary":
			carrier = pu
			break
	_check(not carrier.is_empty(), "crucible_a: Mk II reliquary deployed")
	if carrier.is_empty():
		return
	var capped_spare_fx: int = int(R.z0((carrier["fx"] as Dictionary).get("spareWings")))
	var capped_aboard: int = int(R.wingSpare(carrier))
	_check(capped_spare_fx == 3 and capped_aboard == 7,
		"crucible_a: SPARE-CAP-3 clamps Ashgrove Mastery I + Carrier Mk II + Epic Hatch to spareWings=3 (got %d, aboard %d)" % [capped_spare_fx, capped_aboard])

	# Also verify Mk I -> Mk II without Hatch moves Ashgrove Mastery I from 2 to 3 spare wings.
	var probe_run: Dictionary = {
		"admiral": "ashgrove",
		"fac": "sunward",
		"relics": [],
		"boons": [],
		"lineage": {"id": "ashgrove", "picks": [], "capstone": 0, "mastery": 1},
	}
	var saved_run: Variant = R.RUN
	R.RUN = probe_run
	var sh_mk1: Dictionary = {"uid": "p1", "tpl": "reliquary", "name": "Probe1", "mk": 1, "hp": 9999, "mods": [], "cap": {"perks": []}}
	var sh_mk2: Dictionary = {"uid": "p2", "tpl": "reliquary", "name": "Probe2", "mk": 2, "hp": 9999, "mods": [], "cap": {"perks": []}}
	var sw1: int = int(R.z0((R.derive(sh_mk1)["fx"] as Dictionary).get("spareWings")))
	var sw2: int = int(R.z0((R.derive(sh_mk2)["fx"] as Dictionary).get("spareWings")))
	R.RUN = saved_run
	_check(sw1 == 2 and sw2 == 3, "crucible_a: Ashgrove Mastery I Reliquary Mk 1->2 spareWings=%d->%d" % [sw1, sw2])

	# Shoot down one player wing and advance cleanly to Round 2 to verify live replacement wing launch.
	var p_wings: Array = []
	for u_val in (R.B["units"] as Array):
		var u: Dictionary = u_val
		if str(u["side"]) == "player" and R.jt(u.get("isSq")) and not R.jt(u.get("dead")):
			p_wings.append(u)
	var foe_caps: Array = R.caps("enemy")
	_check(not p_wings.is_empty() and not foe_caps.is_empty(), "crucible_a: player wings and enemies alive")
	if p_wings.is_empty() or foe_caps.is_empty():
		return
	var spare_before: int = int(R.z0(carrier.get("spare")))
	R.killUnit(p_wings[0], foe_caps[0])
	R.flush_deferred()
	inst.take_events()
	_check(_check_invariants(inst, "crucible_a", "after_wing_loss"), "crucible_a: invariants after wing loss")

	var replaced: bool = false
	var guard: int = 0
	while inst.phase != "over" and int(R.B["round"]) < 2 and guard < 60:
		guard += 1
		if inst.phase == "player":
			var next_u: Variant = _pick_player_unit(inst, {})
			if next_u is Dictionary:
				inst.end_activation(str((next_u as Dictionary)["id"]))
			else:
				inst.end_activation()
			_tally_events(inst.take_events(), wing_ids)
		elif inst.phase == "enemy":
			var evs: Array = inst.step()
			_inc("enemy_steps")
			for ev_val in evs:
				if ev_val is Dictionary:
					var ev: Dictionary = ev_val
					if str(ev.get("t", "")) == "wing" and str(ev.get("parent", "")) == str(carrier["id"]):
						replaced = true
			_tally_events(evs, wing_ids)
		_check_invariants(inst, "crucible_a", "r1_step_%d" % guard)

	var spare_after: int = int(R.z0(carrier.get("spare")))
	_check(int(R.B["round"]) == 2 and replaced and spare_after == spare_before - 1,
		"crucible_a: Round 2 replacement wing launched (round=%d, replaced=%s, spare %d->%d)" % [int(R.B["round"]), str(replaced), spare_before, spare_after])
	if replaced:
		_inc("replacement_wing_launches")

	# Negative control: invalid gun indices are cleanly refused without halting or mutating battle.
	var bad_fire: bool = inst.fire(str(carrier["id"]), -1, str(foe_caps[0]["id"]))
	var bad_fire2: bool = inst.fire(str(carrier["id"]), 99, str(foe_caps[0]["id"]))
	_check(not bad_fire and not bad_fire2 and inst.halted == "", "crucible_a: out-of-range fire calls refused cleanly without halt")


func _find_open_ram_lane(R: Variant, rammer: Dictionary, target: Dictionary) -> Dictionary:
	var occ: Dictionary = R.occMap()
	occ.erase(R.hkey(_hx(rammer["q"]), _hx(rammer["r"])))
	occ.erase(R.hkey(_hx(target["q"]), _hx(target["r"])))
	for h_val in R.boardHexes():
		var h: Dictionary = h_val
		var q0: int = _hx(h["q"])
		var r0: int = _hx(h["r"])
		for f: int in range(6):
			var d: Array = R.DIRS[f]
			var dq: int = int(d[0])
			var dr: int = int(d[1])
			var q1: int = q0 + dq
			var r1: int = r0 + dr
			var q2: int = q0 + 2 * dq
			var r2: int = r0 + 2 * dr
			if not R.footFits(rammer, q0, r0, f, occ):
				continue
			if not R.onBoard(q1, r1) or R.blocks(R.terr(q1, r1)) or occ.has(R.hkey(q1, r1)):
				continue
			if not R.footFits(target, q2, r2, (f + 3) % 6, occ):
				continue
			return {"q0": q0, "r0": r0, "f": f, "q2": q2, "r2": r2, "tf": (f + 3) % 6}
	return {}


func _run_crucible_storm_ram_brace_reload() -> void:
	# Crucible B: Real storm map + live BattleAPI ram (d_jugg + d_arcram + d_apexrush + post-ram fire)
	# + live BattleAPI Brace (d_bastion + Sunward Mk III) + Round 2 storm shield-drain tick + snapshot cold-reload.
	var spec: Dictionary = {
		"name": "crucible_b_storm_ram_brace_reload",
		"seed": 505292,
		"pfac": "sunward",
		"admiral": "thale",
		"fleet": [["penitent", 3], ["cathedral", 3]],
		"efac": "meridian",
		"enemies": ["h_dominion", "h_dominion", "h_vanguard"],
		"kind": "battle",
		"obj": "rout",
		"shape": "open",
		"map": "storm",
		"arena": "square",
		"cond": "ion",
		"sector": 2,
		"alt": true,
		"duos": ["d_jugg", "d_bastion", "d_arcram", "d_apexrush"],
		"relics": ["b_claim", "b_maw", "b_unsetting"],
	}
	var inst: API = _start_scenario_api(spec, true)
	if inst.halted != "":
		return
	var R: Variant = inst.R
	var wing_ids: Dictionary = {}
	_tally_events(inst.take_events(), wing_ids)
	_check(_check_invariants(inst, "crucible_b", "start"), "crucible_b: start invariants")

	var p_caps: Array = R.caps("player")
	var e_caps: Array = R.caps("enemy")
	_check(p_caps.size() == 2 and e_caps.size() == 3, "crucible_b: 2 player vs 3 enemy capitals deployed")
	if p_caps.size() < 2 or e_caps.size() < 1:
		return
	var pen: Dictionary = {}
	var cat: Dictionary = {}
	for u_val in p_caps:
		var pu: Dictionary = u_val
		if str(pu["tpl"]) == "penitent":
			pen = pu
		elif str(pu["tpl"]) == "cathedral":
			cat = pu
	_check(not pen.is_empty() and not cat.is_empty(), "crucible_b: penitent and cathedral found by tpl")
	if pen.is_empty() or cat.is_empty():
		return
	var dom: Dictionary = e_caps[0]
	var pen_id: String = str(pen["id"])
	var cat_id: String = str(cat["id"])

	# 1. Line up penitent on an open lane on the real storm board and execute live api.ram().
	var lane: Dictionary = _find_open_ram_lane(R, pen, dom)
	_check(not lane.is_empty(), "crucible_b: open straight ram lane found on storm board")
	if lane.is_empty():
		return
	pen["q"] = float(lane["q0"])
	pen["r"] = float(lane["r0"])
	pen["facing"] = int(lane["f"])
	pen["mp"] = maxf(float(R.z0(pen.get("mp"))), 4.0)
	pen["hp"] = maxf(20.0, float(pen["maxHp"]) - 35.0)
	pen["pyre"] = false
	dom["q"] = float(lane["q2"])
	dom["r"] = float(lane["r2"])
	dom["facing"] = int(lane["tf"])
	dom["shp"] = float(dom["shMax"])
	R.syncShields(dom)

	var ram_ok: bool = inst.ram(pen_id)
	var ram_evs: Array = inst.take_events()
	_tally_events(ram_evs, wing_ids)
	var bstats_val: Variant = R.B.get("boonStats")
	var bstats: Dictionary = bstats_val if bstats_val is Dictionary else {}
	_check(ram_ok and R.jt(pen.get("braced")) and float(dom["shp"]) == 0.0
		and int(R.z0(bstats.get("d_jugg"))) >= 1 and int(R.z0(bstats.get("d_arcram"))) >= 1 and int(R.z0(bstats.get("d_apexrush"))) >= 1,
		"crucible_b: live api.ram exercised d_jugg + d_arcram + d_apexrush cleanly (ok=%s, dom_shp=%s, stats=%s)" % [str(ram_ok), str(dom["shp"]), str(bstats)])
	_check_invariants(inst, "crucible_b", "post_ram")

	# With d_jugg (juggBrace), penitent stays able to fire after ramming; finish activation cleanly.
	if inst.phase == "player" and int(R.B["round"]) == 1:
		for wi: int in range((pen["weapons"] as Array).size()):
			if inst.phase != "player":
				break
			if inst.can_fire(pen_id, wi, str(dom["id"])):
				inst.fire(pen_id, wi, str(dom["id"]))
				break
		if inst.phase == "player" and int(R.B["round"]) == 1 and not R.jt(pen.get("activated")):
			inst.end_activation(pen_id)
	_tally_events(inst.take_events(), wing_ids)
	_check_invariants(inst, "crucible_b", "post_pen_act")

	# Step enemy response in Round 1.
	var e_guard: int = 0
	while inst.phase == "enemy" and e_guard < 30:
		e_guard += 1
		var e_evs: Array = inst.step()
		_inc("enemy_steps")
		_tally_events(e_evs, wing_ids)
		_check_invariants(inst, "crucible_b", "r1_enemy_%d" % e_guard)

	# 2. Seat cathedral on a real storm hex, damage its shields, Brace with d_bastion, then advance to Round 2 storm tick.
	_check(inst.phase == "player" and int(R.B["round"]) == 1 and not R.jt(cat.get("dead")),
		"crucible_b: cathedral ready for storm + Bastion brace in round 1 (phase=%s, round=%d)" % [inst.phase, int(R.B["round"])])
	if inst.phase != "player" or int(R.B["round"]) != 1 or R.jt(cat.get("dead")):
		return
	var occ_cat: Dictionary = R.occMap()
	occ_cat.erase(R.hkey(_hx(cat["q"]), _hx(cat["r"])))
	var seated_storm: bool = false
	var terrain: Dictionary = R.B["terrain"]
	for k_val in terrain.keys():
		if str(terrain[k_val]) != "storm":
			continue
		var parts: PackedStringArray = str(k_val).split(",")
		if parts.size() != 2:
			continue
		var sq: int = int(parts[0])
		var sr: int = int(parts[1])
		if R.footFits(cat, sq, sr, int(cat["facing"]), occ_cat):
			cat["q"] = float(sq)
			cat["r"] = float(sr)
			seated_storm = true
			break
	_check(seated_storm and R._foot_has_terrain(cat, "storm"), "crucible_b: cathedral seated on real storm hex")
	cat["shp"] = floorf(float(cat["shMax"]) * 0.4)
	R.syncShields(cat)
	var brace_ok: bool = inst.order(cat_id, "brace")
	_tally_events(inst.take_events(), wing_ids)
	var bstats_b_val: Variant = R.B.get("boonStats")
	bstats = bstats_b_val if bstats_b_val is Dictionary else {}
	_check(brace_ok and is_equal_approx(float(cat["shp"]), float(cat["shMax"])) and int(R.z0(bstats.get("d_bastion"))) >= 1,
		"crucible_b: d_bastion Brace refilled shields inside storm (ok=%s, shp=%s/%s)" % [str(brace_ok), str(cat["shp"]), str(cat["shMax"])])
	_check_invariants(inst, "crucible_b", "post_brace")

	# Step remaining Round 1 enemy turns into Round 2 and confirm live storm shield-drain tick.
	var storm_tick_hit: bool = false
	var r2_guard: int = 0
	while inst.phase != "over" and int(R.B["round"]) < 2 and r2_guard < 40:
		r2_guard += 1
		if inst.phase == "enemy":
			var evs: Array = inst.step()
			_inc("enemy_steps")
			for ev_val in evs:
				if ev_val is Dictionary:
					var ev: Dictionary = ev_val
					if str(ev.get("t", "")) == "tick" and str(ev.get("kind", "")) == "storm":
						storm_tick_hit = true
			_tally_events(evs, wing_ids)
		else:
			var next_u: Variant = _pick_player_unit(inst, {})
			if next_u is Dictionary:
				inst.end_activation(str((next_u as Dictionary)["id"]))
			else:
				inst.end_activation()
			_tally_events(inst.take_events(), wing_ids)
		_check_invariants(inst, "crucible_b", "to_r2_%d" % r2_guard)

	_check(int(inst.R.B["round"]) == 2 and storm_tick_hit, "crucible_b: Round 2 storm shield-drain tick fired cleanly (round=%d, storm_tick=%s)" % [int(inst.R.B["round"]), str(storm_tick_hit)])

	# 3. Cold-reload Round 2 snapshot and finish battle cleanly via live AI.
	if inst.phase == "player" and inst.round_snap_round >= 2:
		inst = _cold_reload_round(inst, "crucible_b", true)
		_check_invariants(inst, "crucible_b", "r2_post_reload")
	var finish_steps: int = 0
	while inst.phase != "over" and finish_steps < MAX_ACTIONS_PER_BATTLE:
		finish_steps += 1
		if inst.phase == "player":
			var u_next: Variant = _pick_player_unit(inst, {})
			if u_next is Dictionary:
				var uid: String = str((u_next as Dictionary)["id"])
				var r0: int = int(inst.R.B["round"])
				inst.ai_activate(uid)
				var u_after: Variant = inst.unit(uid)
				if inst.phase == "player" and int(inst.R.B["round"]) == r0 and u_after is Dictionary and not inst.R.jt((u_after as Dictionary).get("activated")):
					inst.end_activation(uid)
			else:
				_check(false, "crucible_b: SOFTLOCK in finish loop")
				break
			_tally_events(inst.take_events(), wing_ids)
		elif inst.phase == "enemy":
			var evs: Array = inst.step()
			_inc("enemy_steps")
			_tally_events(evs, wing_ids)
		if not _check_invariants(inst, "crucible_b", "finish_%d" % finish_steps):
			break
	_check(inst.phase == "over", "crucible_b: battle finished cleanly after cold reload (phase=%s, steps=%d)" % [inst.phase, finish_steps])
	var cb_stats: Variant = inst.R.B.get("boonStats")
	if cb_stats is Dictionary:
		for bk_val in (cb_stats as Dictionary).keys():
			var bk: String = str(bk_val)
			var cnt: int = int(inst.R.z0((cb_stats as Dictionary).get(bk)))
			if cnt > 0:
				_inc_map(_boon_triggers, bk, cnt)
				_inc("boon_triggers_total", cnt)


func _verify_deterministic_replay_parity(ref_spec: Dictionary) -> void:
	# Run the same seeded reference scenario 3 times:
	#   A: fresh run without reload
	#   B: fresh run without reload (same seed -> exact deterministic replay parity)
	#   C: fresh run WITH uncached cold battle_snapshot reload at round 2 (exact snapshot parity)
	var res_a: Dictionary = _play_scenario(ref_spec, false, false, false)
	var res_b: Dictionary = _play_scenario(ref_spec, false, false, false)
	var res_c: Dictionary = _play_scenario(ref_spec, true, true, false)
	_check(bool(res_a["ok"]) and bool(res_b["ok"]) and bool(res_c["ok"]) and bool(res_c.get("reloaded", false)),
		"replay parity: all 3 reference runs completed cleanly with uncached cold reload (reloaded=%s)" % str(res_c.get("reloaded", false)))
	if not (bool(res_a["ok"]) and bool(res_b["ok"]) and bool(res_c["ok"])):
		return
	var da: String = JSON.stringify(res_a["digest"])
	var db: String = JSON.stringify(res_b["digest"])
	var dc: String = JSON.stringify(res_c["digest"])
	_check(da == db, "replay parity: two fresh runs with seed %d are bit-for-bit identical" % int(ref_spec["seed"]))
	_check(da == dc, "replay parity: uncached cold battle_snapshot reload matches fresh run identically")


func _verify_coverage_floors() -> void:
	var missing_duos: Array[String] = []
	for d: String in ALL_DUOS:
		if int(_duos_exercised.get(d, 0)) < 1:
			missing_duos.append(d)
	_check(missing_duos.is_empty(), "coverage: all 15/15 Linked Duos exercised in completed battles (missing=%s)" % [missing_duos])

	var missing_cls: Array[String] = []
	for c: String in ALL_MK_CLASSES:
		if int(_mk_cls_exercised.get(c, 0)) < 1:
			missing_cls.append(c)
	var missing_fac: Array[String] = []
	for f: String in ALL_FACTIONS:
		if int(_mk_fac_exercised.get(f, 0)) < 1:
			missing_fac.append(f)
	_check(missing_cls.is_empty() and missing_fac.is_empty(),
		"coverage: all 12/12 Mk II/III milestones exercised (missing cls=%s, fac=%s)" % [missing_cls, missing_fac])

	var missing_relics: Array[String] = []
	for r: String in ALL_BOSS_RELICS:
		if int(_relics_exercised.get(r, 0)) < 1:
			missing_relics.append(r)
	_check(missing_relics.is_empty(), "coverage: all 6/6 Boss Relics exercised in completed battles (missing=%s)" % [missing_relics])

	var missing_pfac: Array[String] = []
	var missing_efac: Array[String] = []
	for f: String in ALL_FACTIONS:
		if int(_player_facs_exercised.get(f, 0)) < 1:
			missing_pfac.append(f)
		if int(_enemy_facs_exercised.get(f, 0)) < 1:
			missing_efac.append(f)
	_check(missing_pfac.is_empty() and missing_efac.is_empty(),
		"coverage: all 6/6 canonical factions exercised as player and enemy (missing p=%s, e=%s)" % [missing_pfac, missing_efac])

	var floors: Dictionary = {
		"battles_completed": 15,
		"total_rounds": 30,
		"enemy_steps": 30,
		"moves": 25,
		"shots": 25,
		"abilities": 8,
		"rams": 1,
		"braces": 1,
		"commands": 6,
		"wing_events": 10,
		"wing_orders": 6,
		"replacement_wing_launches": 1,
		"spare_cap3_verified": 1,
		"overfeed_battles": 1,
		"storm_battles": 12,
		"inner_flank_storm_battles": 4,
		"inner_flank_storm_hexes": 16,
		"storm_ticks": 1,
		"snapshot_reloads": 10,
		"boon_triggers_total": 4,
	}
	var short_floors: Array[String] = []
	for k_val in floors.keys():
		var k: String = str(k_val)
		var got: int = int(_stats.get(k, 0))
		var need: int = int(floors[k])
		if got < need:
			short_floors.append("%s=%d<%d" % [k, got, need])
	_check(short_floors.is_empty(), "coverage floors met (%s)" % [short_floors])


func _run() -> void:
	var started_ms: int = Time.get_ticks_msec()
	var orphans_before: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))

	var probe_api: API = _make_api(true)
	if probe_api.halted == "":
		_verify_tables(probe_api.R)
	probe_api = null

	var all_scenarios: Array = _scenarios()
	_verify_pre_swarm_map_validate(all_scenarios[8] as Dictionary)
	for sc_val in all_scenarios:
		var sc: Dictionary = sc_val
		var res: Dictionary = _play_scenario(sc, true, false, true)
		_check(bool(res["ok"]), "scenario %s completed cleanly" % str(sc["name"]))

	_run_crucible_spare_cap3_and_wing_launch()
	_run_crucible_storm_ram_brace_reload()
	_verify_deterministic_replay_parity(all_scenarios[0] as Dictionary)
	_verify_coverage_floors()

	var orphans_after: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans_after <= orphans_before, "zero orphan nodes leaked (%d before, %d after)" % [orphans_before, orphans_after])

	var elapsed_s: float = float(Time.get_ticks_msec() - started_ms) / 1000.0
	print("pt11_p3_ai_softlock_fuzz_test: %s (%d passed, %d failed, %.2f s)" % ["PASS" if _fails == 0 else "FAIL", _passed, _fails, elapsed_s])
	print("  stats: battles=%d rounds=%d actions=%d enemy_steps=%d moves=%d shots=%d abilities=%d rams=%d braces=%d commands=%d wings=%d repl_wings=%d reloads=%d storm_battles=%d inner_flank_hexes=%d storm_ticks=%d" % [
		int(_stats.get("battles_completed", 0)),
		int(_stats.get("total_rounds", 0)),
		int(_stats.get("total_actions", 0)),
		int(_stats.get("enemy_steps", 0)),
		int(_stats.get("moves", 0)),
		int(_stats.get("shots", 0)),
		int(_stats.get("abilities", 0)),
		int(_stats.get("rams", 0)),
		int(_stats.get("braces", 0)),
		int(_stats.get("commands", 0)),
		int(_stats.get("wing_events", 0)),
		int(_stats.get("replacement_wing_launches", 0)),
		int(_stats.get("snapshot_reloads", 0)),
		int(_stats.get("storm_battles", 0)),
		int(_stats.get("inner_flank_storm_hexes", 0)),
		int(_stats.get("storm_ticks", 0)),
	])
	print("  coverage: duos=%d/15 mk_cls=%d/6 mk_fac=%d/6 relics=%d/6 pfac=%d/6 efac=%d/6 boon_triggers=%d" % [
		_duos_exercised.size(),
		_mk_cls_exercised.size(),
		_mk_fac_exercised.size(),
		_relics_exercised.size(),
		_player_facs_exercised.size(),
		_enemy_facs_exercised.size(),
		int(_stats.get("boon_triggers_total", 0)),
	])
	quit(0 if _fails == 0 else 1)
