extends SceneTree
## Issue 4307: enemy AI think time, old rules against new, with every step compared.
##
##   godot --headless --path godot --script res://bench/ai_turn_4307_bench.gd --
##       [--base <full path to an older rules.gd>] [--only s4,boss_ark] [--runs 3] [--rounds 12] [--out times.json]
##
## Get the older file with: git show origin/main:godot/rules/rules.gd > <folder outside the repo>/rules_base.gd
## Both rule sets play the same seeded battle in one process and take turns on every activation, so other work on the
## PC slows both alike. The lane that goes first swaps each step. A different dice state or ship state stops the run.
## Without --base only the current rules are timed.

const API = preload("res://rules/battle_api.gd")
const RULES := "res://rules/rules.gd"
const TABLES := "res://rules/data/tables.json"
const SCENARIOS := "res://rules/test/scenarios.json"
## Two-hex bosses with escorts, sector 3 size. s4 and s5 are the 10 against 10 timing battles in scenarios.json.
const BOSSES := {
	"boss_ark": {"seed": 43071, "sector": 3, "admiral": "vex", "fleet": ["ascendant", "cathedral", "penitent", "reliquary", "harrow", "warden"],
		"fac": "glasswrights", "enemies": ["i_boss", "i_carrier", "i_wisp", "i_wisp", "i_wisp"], "obj": "rout", "shape": "open",
		"map": "belt", "dep": "line", "kind": "boss"},
	"boss_tomb": {"seed": 43072, "sector": 3, "admiral": "malek", "fleet": ["ascendant", "cathedral", "penitent", "penitent", "harrow", "harrow"],
		"fac": "eclipse", "enemies": ["d_boss", "d_harvester", "d_jackal", "d_scythe", "d_scythe"], "obj": "rout", "shape": "open",
		"map": "station", "dep": "line", "kind": "boss"},
}
const DEFAULT := ["s4", "s5", "boss_ark", "boss_tomb"]


## One battle played by one rules script.
class Lane:
	var api := API.new()
	var rules: RefCounted

	func _init(script: Script, battle: Dictionary) -> void:
		var error: String = api.load_rules()
		assert(error == "", error)
		rules = script.new()
		error = rules.load_tables(TABLES)
		assert(error == "", error)
		api.R = rules
		api.new_battle_scenario(battle.duplicate(true))
		rules.think.clear()

	func live(rounds: int) -> bool:
		return api.phase in ["player", "enemy"] and not rules.jt(rules.B.get("over")) and int(rules.B["round"]) <= rounds

	## One enemy activation, or one of your ships' whole turn.
	func step() -> void:
		if api.phase == "enemy":
			api.step()
			return
		var waiting: Array = api._pendingP()
		if waiting.is_empty():
			api.end_activation(null)
		else:
			api.ai_activate(waiting[0]["id"])

	func state() -> int:
		return hash([rules.rng.rng_s, rules.UID, rules.B["round"], rules.B["terrain"],
			rules.B["units"].map(func(u: Dictionary) -> Array: return [u["id"], u["q"], u["r"], u["facing"], u["hp"], u.get("shp"), u.get("mp"), u.get("dead")])])


var _failed := false


func _initialize() -> void:
	var opts := _options()
	var scripts := {"after": _timed(RULES)}
	if opts.base != "":
		scripts["before"] = _timed(opts.base)
	var shipped: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SCENARIOS))
	var report := {}
	for name: String in opts.only:
		var battle: Dictionary = BOSSES.get(name, shipped.get(name, {}))
		if battle.is_empty():
			printerr("unknown battle ", name)
			quit(2)
			return
		report[name] = []
		for run in range(opts.runs):
			var times := _play(name, battle, scripts, opts.rounds, run)
			if _failed:
				quit(1)
				return
			report[name].append(times)
			for lane: String in times:
				print("%-10s run %d %-6s %s" % [name, run + 1, lane, _line(times[lane])])
	_totals(report)
	if opts.out != "":
		var file := FileAccess.open(opts.out, FileAccess.WRITE)
		file.store_string(JSON.stringify(report))
		file.close()
	quit(0)


func _options() -> Dictionary:
	var o := {"base": "", "only": DEFAULT, "runs": 3, "rounds": 12, "out": ""}
	var args := OS.get_cmdline_user_args()
	for i in range(0, args.size() - 1, 2):
		match args[i]:
			"--base": o.base = args[i + 1]
			"--only": o.only = Array(args[i + 1].split(","))
			"--runs": o.runs = int(args[i + 1])
			"--rounds": o.rounds = int(args[i + 1])
			"--out": o.out = args[i + 1]
	return o


## The rules with a stopwatch round aiUnit, for warships only (a wing's turn is not a think).
func _timed(path: String) -> Script:
	var script := GDScript.new()
	script.source_code = """extends "%s"
var think := PackedFloat64Array()
func aiUnit(u) -> void:
	if u.get("isSq"):
		super(u)
		return
	var from := Time.get_ticks_usec()
	super(u)
	think.append((Time.get_ticks_usec() - from) / 1000.0)
""" % path
	var error := script.reload()
	assert(error == OK, "cannot load " + path)
	return script


func _play(name: String, battle: Dictionary, scripts: Dictionary, rounds: int, run: int) -> Dictionary:
	var lanes := {}
	for key: String in scripts:
		lanes[key] = Lane.new(scripts[key], battle)
	var order: Array = lanes.keys()
	if run % 2 == 1:
		order.reverse()
	var steps := 0
	while lanes[order[0]].live(rounds) and steps < 3000:
		for key: String in order:
			lanes[key].step()
		steps += 1
		if lanes.size() == 2 and lanes[order[0]].state() != lanes[order[1]].state():
			printerr("FAIL: %s differs from the older rules at step %d, round %d" % [name, steps, lanes[order[0]].rules.B["round"]])
			_failed = true
			break
		order.reverse()
	var times := {}
	for key: String in scripts:
		times[key] = Array(lanes[key].rules.think)
	return times


func _stats(values: Array) -> Dictionary:
	var sorted := values.duplicate()
	sorted.sort()
	var total := 0.0
	for v: float in sorted:
		total += v
	return {"n": sorted.size(), "total": total, "mean": total / maxi(1, sorted.size()),
		"p95": sorted[mini(sorted.size() - 1, int(sorted.size() * 0.95))], "worst": sorted[-1]}


func _line(values: Array) -> String:
	var s := _stats(values)
	return "%4d turns  mean %7.2f  p95 %7.2f  worst %7.2f  total %8.1f ms" % [s.n, s.mean, s.p95, s.worst, s.total]


## The middle run of each figure, so one busy moment on the PC cannot decide the table.
func _totals(report: Dictionary) -> void:
	print("\nMiddle of the runs, ms per enemy ship turn")
	for name: String in report:
		var row := {}
		for lane: String in report[name][0]:
			row[lane] = {}
			for key: String in ["mean", "p95", "worst", "total"]:
				var values: Array = report[name].map(func(run: Dictionary) -> float: return _stats(run[lane])[key])
				values.sort()
				row[lane][key] = values[values.size() / 2]
			print("%-10s %-6s mean %7.2f  p95 %7.2f  worst %7.2f  total %8.1f" % [name, lane, row[lane].mean, row[lane].p95, row[lane].worst, row[lane].total])
		if row.has("before"):
			print("%-10s faster mean %.2fx  p95 %.2fx  worst %.2fx  total %.2fx" % [name, row.before.mean / row.after.mean,
				row.before.p95 / row.after.p95, row.before.worst / row.after.worst, row.before.total / row.after.total])
