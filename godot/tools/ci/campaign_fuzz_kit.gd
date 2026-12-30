extends RefCounted
# Issue 4690 (Burn 6, sprint E2): the shared kit for seeded campaign fuzz tests. tools/ci/fuzz_kit.gd is its twin for battles.
#   F1  campaign/test/fuzz_shipyard_economy_test.gd   yard and economy
#   F3  campaign/test/fuzz_save_schema_test.gd        damaged and old saves
# This file sits outside every test folder, so the check list never runs it by itself.
#
#   var kit := KIT.new("fuzz_name", "res://campaign/test/fuzz_name_test.gd")
#   kit.deal(case_n)                      the dice of one case. They are never the game's own stream, and nothing here reads the clock,
#                                         so one case number is one case on every machine
#   var c = KIT.fresh(); KIT.start(c, "chorus", 7, 3)
#   kit.fail(case_n, step, "E3: ...")     prints the broken law and the command that replays that case up to that step
#   quit(kit.finish(FLOORS))              floors: what the run must have reached, so a rules change cannot quietly empty the test
#
# Every suite takes "-- --cases <n>" for a longer run and "-- --replay <case> <step>" for one case.
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Portraits := preload("res://portraits/portraits.gd")
const FACTIONS := ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]
const ADMIRAL := {"sunward": "vex", "meridian": "kassar", "hullbreakers": "grax", "chorus": "razormaw", "glasswrights": "vaelen",
	"eclipse": "nekhet"}
const SHOWN := 10   # failures printed in full. The rest are only counted

# Every error the engine reports: script errors, failed asserts and plain ERROR lines, not warnings.
class Sink extends Logger:
	var _lock := Mutex.new()
	var _said: Array[String] = []
	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool,
			error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING: return
		_lock.lock()
		_said.append("%s at %s:%d (%s)" % [rationale if rationale != "" else code, file.get_file(), line, function])
		_lock.unlock()
	func _log_message(_message: String, _error: bool) -> void: pass
	func take() -> Array[String]:   # what was reported since the last call
		_lock.lock()
		var said := _said
		_said = []
		_lock.unlock()
		return said

var sink := Sink.new()
var lcg := 1
var fails := 0
var laws := {}   # law -> how many times it was broken
var seen := {}   # what the cases really did, for the floors
var trail: Array = []   # this case so far, for the failure line
var _suite: String
var _script: String
var _tables_were := ""

func _init(suite: String, script: String) -> void:
	_suite = suite
	_script = script
	OS.add_logger(sink)
	fresh()
	_tables_were = _tables_print()

# ---------------- dice ----------------
func deal(case_n: int) -> void:
	lcg = (case_n * 7919 + 4690) % 2147483648
	for i in 4: rand(2)   # neighbouring cases start far apart

func rand(n: int) -> int:   # the same generator as round_save_stress.gd
	lcg = (lcg * 1103515245 + 12345) % 2147483648
	return (lcg >> 8) % n

func pick(list: Array) -> Variant: return null if list.is_empty() else list[rand(list.size())]

# ---------------- campaigns ----------------
# Parsing and checking the tables takes most of a campaign's start, so they are read once and every campaign shares them. finish() proves
# that no case wrote to them.
static var _tables := {}

static func fresh() -> Variant:
	var c = Campaign.new()
	if _tables.is_empty():
		var names: Array = c.get_property_list().filter(func(p): return p["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE and p["name"] != "META").map(func(p): return p["name"])
		var before := names.map(func(p): return c.get(p))
		var err: String = c.load_tables()
		assert(err == "", err)
		# For every captain, every load asks the disk for each picture of the faction: two thirds of a load's time. No law here looks at a
		# face, so in this process there are none to choose from.
		var faces: Dictionary = Portraits._index()
		for list in faces: faces[list] = {}
		for i in names.size():
			if not is_same(before[i], c.get(names[i])): _tables[names[i]] = c.get(names[i])
	else:
		for p in _tables: c.set(p, _tables[p])
		c.META = c.defaultMeta()
		c.META["backfilled"] = 1
		c.META["wonFix41"] = 1
	c.persist_on = false
	c.fixed_clock = true
	return c

static func _tables_print() -> String: return API.JSM.sha256(canon(_tables["TB"]))

# A new run, with every admiral owned and these unlocks bought. A later sector brings its own map and command points.
static func start(c, fac: String, seed_n: int, sector := 1, unlocks: Array = []) -> void:
	c.META = c.defaultMeta()
	c.META["backfilled"] = 1
	c.META["wonFix41"] = 1
	for id in c.ADMIRALS: c.META["admirals"][id] = true
	for id in unlocks: c.META["unlocked"][id] = true
	c.set_teaching_tips(false)
	c.SAVED_RUN = null
	c.modal_d = null
	c.tel_log = []
	c.UID = 1
	c.rng.rnd_seed(seed_n)
	c.newRun(ADMIRAL[fac], fac, {}, false)
	if sector > 1:
		c.RUN["sector"] = float(sector)
		c.RUN["cpCap"] += 3.0 * (sector - 1)
		c.RUN["map"] = c.genSector(sector)
		c.RUN["pos"] = null

# Stands the fleet on a stop of this type: the first one after the opening stop, never one a Hunter holds.
static func stand_on(c, type: String) -> Dictionary:
	var first: Dictionary = c.RUN["map"]["cols"][0][0]
	first["done"] = true
	c.RUN["pos"] = first["id"]
	var stop: Dictionary = c.findNode(c.availableNodes()[0])
	stop["type"] = type
	c.RUN["pos"] = stop["id"]
	c.RUN["curNode"] = stop["id"]
	return stop

# A new launch: only the save text survives. The checkpoint does not hold the campaign's dice, on purpose, so a test that compares
# the two copies hands them over.
static func relaunch(c) -> Variant:
	var t = fresh()
	t.load_save_text(c.save_text())
	t.titleScreen()
	t.rng.rng_s = c.rng.rng_s
	t.act("continueRun")
	return t

static var _memo := {}   # the same keys and numbers come up all the time
static func canon(v) -> String: return API.JSM.canon(v, "", {}, true, _memo)
# Where two runs part, for a failure line.
static func parting(a, b, at := "run") -> String:
	if a is Dictionary and b is Dictionary:
		for k in a:
			if canon([a[k]]) != canon([b.get(k)]): return parting(a[k], b.get(k), "%s.%s" % [at, k])
		for k in b:
			if not a.has(k) and b[k] != null: return "%s.%s is new" % [at, k]
	if a is Array and b is Array:
		if a.size() != b.size(): return "%s had %d, now %d" % [at, a.size(), b.size()]
		for i in a.size():
			if canon([a[i]]) != canon([b[i]]): return parting(a[i], b[i], "%s.%d" % [at, i])
	return "%s was %s, now %s" % [at, str(a).left(80), str(b).left(80)]

static func enabled(c) -> Array: return c.screen_acts().filter(func(a): return a[2] == 1)
static func screen(c) -> String: return str(c.page["kind"]) if c.modal_d == null else "%s/%s" % [c.page["kind"], c.modal_d["kind"]]
static func purse_key(run: Dictionary) -> String: return "bio" if run["fac"] == "chorus" else "credits"
static func purse(run: Dictionary) -> float: return float(run[purse_key(run)]) if run.get(purse_key(run)) != null else 0.0

# The hull this ship is short of, with what it owes. It reads the save keys themselves, not the code under test.
static func debt(ship: Dictionary) -> float: return float(ship["hpOwed"][0]) if ship.has("hpOwed") else 0.0
static func owed(c, ship: Dictionary) -> float: return float(c.derive(ship)["maxHp"]) - float(ship["hp"]) + debt(ship)

# ---------------- command line ----------------
static func _parse_offset(raw: String) -> int:
	var text: String = raw.strip_edges()
	if text == "" or not text.is_valid_int(): return 0
	var val: int = text.to_int()
	return val if val >= 0 else 0

static func options(cases: int) -> Dictionary:
	var out: Dictionary = {"cases": cases, "case": -1, "step": -1, "seed_offset": _parse_offset(OS.get_environment("VS_FUZZ_SEED_OFFSET"))}
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		var arg: String = args[i]
		if arg == "--cases" and i + 1 < args.size():
			out["cases"] = int(args[i + 1]); i += 1
		elif arg == "--replay" and i + 2 < args.size():
			out["case"] = int(args[i + 1]); out["step"] = int(args[i + 2]); i += 2
		elif arg == "--seed-offset" and i + 1 < args.size() and not args[i + 1].begins_with("--"):
			out["seed_offset"] = _parse_offset(args[i + 1]); i += 1
		elif arg.begins_with("--seed-offset="):
			out["seed_offset"] = _parse_offset(arg.trim_prefix("--seed-offset="))
		i += 1
	return out

# ---------------- report ----------------
func count(what: String, n := 1) -> void: seen[what] = int(seen.get(what, 0)) + n

# The failing step is found as it happens, so the replay is already the shortest one.
func fail(case_n: int, step: int, said: String) -> void:
	fails += 1
	var law := said.get_slice(":", 0)
	laws[law] = int(laws.get(law, 0)) + 1
	if fails > SHOWN: return
	print("FAIL  %s case %d step %d, %s %s" % [_suite, case_n, step, said, trail.slice(-6)])
	print("REPLAY: godot --headless --path godot --script %s -- --replay %d %d" % [_script, case_n, step])

# For --replay: how the case got here, and the run on each side of its last step.
func replayed(before: String, after: String) -> void:
	print("LAST 5: %s\nBEFORE: %s\nAFTER: %s" % [trail.slice(-5), before, after])

# The exit code. With floors, every row must have been reached that many times: a case that never does a thing proves nothing about it.
func finish(floors: Dictionary, fingerprint := 0) -> int:
	if _tables_print() != _tables_were:
		fails += 1
		print("FAIL  %s: a case changed the game's own tables" % _suite)
	for what in floors:
		if int(seen.get(what, 0)) >= int(floors[what]): continue
		fails += 1
		print("FAIL  %s coverage: %s %d of %d" % [_suite, what, int(seen.get(what, 0)), int(floors[what])])
	var late := sink.take()
	if not late.is_empty():
		fails += 1
		print("FAIL  %s: the engine reported %s" % [_suite, late.slice(0, 3)])
	OS.remove_logger(sink)
	print("%s: %s (%d failed%s, fingerprint %08x)" % [_suite, "PASS" if fails == 0 else "FAIL", fails, "" if laws.is_empty() else ", laws %s" % laws, fingerprint])
	return 0 if fails == 0 else 1
