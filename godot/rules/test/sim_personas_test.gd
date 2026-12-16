extends "res://rules/sim/balance_sim.gd"
## Headless full-run smoke. The Node reporter reads the exact matrix stdout records.

class Capture extends Logger:
	var lines := PackedStringArray()

	func _log_message(message: String, error: bool) -> void:
		var line := message.strip_edges()
		if not error and (line.begins_with("RUN ") or line.begins_with("RUNS_COMPLETE ")):
			lines.append(line)


func _sample(pilot: String, logging: bool) -> PackedStringArray:
	if pilot.is_empty():
		OS.unset_environment("PERSONA")
	else:
		OS.set_environment("PERSONA", pilot)
	OS.set_environment("DECISION_LOG", "1" if logging else "0")
	var capture := Capture.new()
	OS.add_logger(capture)
	_full_runs(1, "veteran", 0)
	OS.remove_logger(capture)
	return capture.lines


func _check_choices() -> bool:
	# Exercise choices that a fresh Veteran Vex profile cannot encounter.
	var rules := Campaign.new()
	if not rules.load_tables().is_empty():
		return false
	rules.META = rules.defaultMeta()
	var policy := SimRun.Policy.new(rules)
	var pilot := Personas.new("novice", 4049, true)
	var replay := Personas.new("novice", 4049, false)
	var state: int = rules.rng.rng_s
	for i in range(10):
		pilot.pick("map", ["event", "event", "battle"], "event")
		if pilot.mistake() != replay.mistake():
			return false
	if state != rules.rng.rng_s or pilot.decisions.map != {"event": [10, 10], "battle": [10, 0]}:
		return false
	rules.RUN = {"fac": "chorus", "boons": []}
	var cores := rules.coreEatEligible()
	if cores.is_empty() or policy.pick_core(cores) != "refuse":
		return false
	for name in ["gambler", "shark"]:
		policy.persona = Personas.new(name, 4049, true)
		if policy.pick_core(cores) not in cores:
			return false
	rules.RUN = null
	rules.playtest_default = true
	policy.lineage("vex")
	var build := rules.lineageBuild("vex")
	return build.picks.size() == 3 and build.capstone != null and policy.persona.decisions.has("tree")


func _initialize() -> void:
	if not _check_choices():
		_fail("Expected isolated pilot noise, deduplicated forks, Chorus cores and unlocked tree picks.")
		return
	var error := battle.load_tables("res://rules/data/tables.json")
	if error.is_empty():
		error = campaign.load_tables()
	if not error.is_empty():
		_fail(error)
		return
	OS.set_environment("PFACTION", "voidsworn")
	OS.set_environment("SIM_ARM", "smoke")
	var control := _sample("", false)
	if failed: return
	var campaign_state: int = campaign.rng.rng_s
	var battle_state: int = battle.rng.rng_s
	var reference := _sample("baseline", false)
	if failed: return
	if control != reference or reference.size() != 2 or campaign.rng.rng_s != campaign_state or battle.rng.rng_s != battle_state:
		_fail("Explicit baseline changed the RUN record or RNG state.")
		return
	# Untouched main a00604c7, Veteran Vex seed 1, before the persona harness.
	var golden: Dictionary = JSON.parse_string(control[0].substr(4))
	if golden.has("persona") or golden.has("decisions") or golden.terminal_reason != "lost" \
			or golden.sector != 1 or golden.battles_fought != 4 or golden.retreats != 0 \
			or golden.abilities_fired != {"evasive": 5.0, "focus": 5.0, "reload": 4.0}:
		_fail("Default pilot drifted from the pre-matrix campaign.")
		return
	var lines := _sample("matrix", true)
	if failed: return
	if lines.size() != Personas.IDS.size() + 1 or lines[-1] != "RUNS_COMPLETE %d" % Personas.IDS.size():
		_fail("Missing persona runs or incorrect matrix footer.")
		return
	for i in range(Personas.IDS.size()):
		var row: Dictionary = JSON.parse_string(lines[i].substr(4))
		if row.persona != Personas.IDS[i] or row.terminal_reason == "engine_error" \
				or row.pace.rounds <= 0 or not row.decisions.has("combat"):
			_fail("Bad persona row: " + lines[i])
			return
		if row.persona == "baseline":
			for field in ["persona", "pace", "decisions"]:
				row.erase(field)
			if row != golden:
				_fail("Telemetry changed the baseline result.")
				return
	var path := "user://persona_smoke.log"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_fail("Could not write smoke log.")
		return
	file.store_line("\n".join(lines))
	file.close()
	var output := []
	var status := OS.execute("node", [ProjectSettings.globalize_path("res://rules/sim/persona_report.js"),
		ProjectSettings.globalize_path(path)], output, true)
	if status != 0 or not "Decision Convergence" in str(output) or not "Skill Gradient" in str(output):
		_fail("Node report failed: " + str(output))
		return
	print("PASS: baseline record and RNG, full 11-pilot matrix, decision counts and Node report")
	quit()
