extends SceneTree
## End-to-end CLI verification for the Headless Text-Mode Playtest Bridge (#4049 Track C).
## Invokes res://rules/sim/text_playtest.gd across separate OS processes via OS.execute
## to verify exact persistence, campaign + tactical battle flow, salvage/rewards, shipyard,
## rating, summary, auto-battle fallback, invalid-pick rejection, and JSONL log integrity.
##
## Run:
##   godot --headless --path godot --script res://rules/test/text_playtest_test.gd

const PLAYTEST_SCRIPT := "res://rules/sim/text_playtest.gd"
const Playtest := preload("res://rules/sim/text_playtest.gd")
const REQUIRED_DECISION_KEYS := [
	"record_type", "step_num", "phase", "screen_kind", "options_count", "option_labels",
	"picked_idx", "picked_label", "why", "alts", "confusion",
	"sector", "jump", "credits", "fleet_hp_pct",
]

var _godot_exe := ""
var _project_dir := ""
var _tmp_dir := ""
var _failures: Array = []
var _sample_battle_frame := ""


class FrameAPISpy extends RefCounted:
	var view_calls := 0; var threat_calls := 0
	var fallback_view: Dictionary = {"round": 1, "units": []}
	var fallback_threat: Dictionary = {"dmg": {"1,1": 5.0}, "n": {}}
	func view() -> Dictionary: view_calls += 1; return fallback_view
	func threat_both() -> Dictionary: threat_calls += 1; return fallback_threat


func _init() -> void:
	_godot_exe = OS.get_executable_path()
	_project_dir = ProjectSettings.globalize_path("res://")
	_tmp_dir = OS.get_user_data_dir().replace("\\", "/") + "/text_playtest_test_tmp"
	DirAccess.make_dir_recursive_absolute(_tmp_dir)

	var t0 := Time.get_ticks_msec()
	_test_frame_accessors()
	_test_full_e2e_flow()
	_test_multi_round_and_auto_battle_and_errors()
	_cleanup_tmp()

	var elapsed := (Time.get_ticks_msec() - t0) / 1000.0
	if _failures.is_empty():
		print("PASS: text_playtest_test completed in %.1fs with 0 errors." % elapsed)
		if _sample_battle_frame != "":
			print("--- SAMPLE BATTLE FRAME ---")
			print(_sample_battle_frame)
		quit(0)
	else:
		printerr("FAIL: text_playtest_test had %d failure(s):" % _failures.size())
		for f in _failures:
			printerr("  - " + str(f))
		quit(1)


func _fail(msg: String) -> void:
	_failures.append(msg)
	printerr("FAIL: " + msg)


func _cleanup_tmp() -> void:
	var dir := DirAccess.open(_tmp_dir)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not dir.current_is_dir():
			dir.remove(name)
		name = dir.get_next()
	dir.list_dir_end()


func _run_cli(args: Array, expect_ok := true) -> Dictionary:
	var full_args := ["--headless", "--path", _project_dir, "--script", PLAYTEST_SCRIPT, "--"]
	for a in args:
		full_args.append(str(a))
	var out := []
	var code := OS.execute(_godot_exe, full_args, out, true)
	var text := str(out[0]) if not out.is_empty() else ""
	if expect_ok:
		if code != 0:
			_fail("CLI exited with %d for %s:\n%s" % [code, str(args), text.left(600)])
		_check_output_clean(text, str(args))
	return {"code": code, "text": text, "options": _parse_options(text), "screen": _parse_screen_kind(text)}


func _check_output_clean(text: String, ctx: String) -> void:
	for bad in ["SCRIPT ERROR", "ERROR:", "BATTLE HALTED", "NOT PORTED", "Parse Error"]:
		if text.contains(bad):
			_fail("Engine error '%s' in output for %s" % [bad, ctx])
	if text.contains("\u2014"):
		_fail("Found forbidden em dash in output for %s" % ctx)
	var opts := _parse_options(text)
	for o in opts:
		var lbl := str(o["label"]).strip_edges()
		if lbl.is_empty():
			_fail("Empty option label in %s" % ctx)
		if lbl.contains("<null>") or lbl.contains("null |"):
			_fail("Broken null label '%s' in %s" % [lbl, ctx])
	# Check frame line budget (excluding Godot banner)
	var lines := text.split("\n")
	if text.contains("=== EMBERS OF THE HOLLOW SUN") and lines.size() > 85:
		_fail("Decision frame exceeded line budget (%d lines) in %s" % [lines.size(), ctx])


func _parse_options(text: String) -> Array:
	var out := []
	var in_opts := false
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.begins_with("--- OPTIONS"):
			in_opts = true
			continue
		if in_opts and line.begins_with("Next:"):
			break
		if in_opts and line.begins_with("["):
			var rb := line.find("]")
			if rb > 1:
				var idx_s := line.substr(1, rb - 1)
				if idx_s.is_valid_int():
					out.append({"idx": int(idx_s), "label": line.substr(rb + 1).strip_edges()})
	return out


func _parse_screen_kind(text: String) -> String:
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line.begins_with("=== EMBERS OF THE HOLLOW SUN"):
			var lp := line.rfind("(")
			var rp := line.rfind(")")
			if lp > 0 and rp > lp:
				return line.substr(lp + 1, rp - lp - 1)
		if line.begins_with("RUN_ENDED:"):
			return "run_ended"
	return ""


func _find_opt(opts: Array, contains_text: String) -> int:
	for o in opts:
		if str(o["label"]).to_lower().contains(contains_text.to_lower()):
			return int(o["idx"])
	return -1


func _test_frame_accessors() -> void:
	var cases: Array = [[{"round": 2}, {"dmg": {"2,2": 9.0}}, "populated"], [{}, {}, "empty"]]
	for row: Array in cases:
		var v_in: Dictionary = row[0]; var t_in: Dictionary = row[1]; var tag: String = row[2]
		var combos: Array = [
			[{"view": v_in, "threat": t_in}, 0, 0, true, true, "both"], [{"view": v_in}, 0, 1, true, false, "view-only"],
			[{"threat": t_in}, 1, 0, false, true, "threat-only"], [{}, 1, 1, false, false, "neither"],
		]
		for c: Array in combos:
			var spy := FrameAPISpy.new(); var frame: Dictionary = c[0]
			var exp_v: Dictionary = v_in if bool(c[3]) else spy.fallback_view
			var exp_t: Dictionary = t_in if bool(c[4]) else spy.fallback_threat
			var got_v: Dictionary = Playtest._board_view(frame, spy)
			if spy.view_calls != int(c[1]) or spy.threat_calls != 0 or not is_same(got_v, exp_v):
				_fail("view spy %s/%s mismatch (%d,%d)" % [tag, str(c[5]), spy.view_calls, spy.threat_calls])
			var got_t: Dictionary = Playtest._board_threat(frame, spy)
			if spy.view_calls != int(c[1]) or spy.threat_calls != int(c[2]) or not is_same(got_t, exp_t):
				_fail("threat spy %s/%s mismatch (%d,%d)" % [tag, str(c[5]), spy.view_calls, spy.threat_calls])


func _test_full_e2e_flow() -> void:
	var st := _tmp_dir + "/e2e_run1.json"
	var log_path := st + ".log.jsonl"

	# 1. Start at faction/admiral setup screen (zero-meta fresh profile)
	var r := _run_cli([
		"start", "--state", st, "--seed", "42",
		"--faction", "sunward", "--admiral", "vex",
		"--difficulty", "standard", "--persona", "tactical-e2e", "--setup"
	])
	if r["screen"] != "admiral":
		_fail("Expected 'admiral' setup screen with --setup, got: " + str(r["screen"]))
		return
	if r["options"].size() < 2:
		_fail("Expected multiple options on admiral screen, got %d" % r["options"].size())
		return

	# Switch faction to Ashfall Hullbreakers, then back to Sunward Crusade, then launch
	var sw_corsair := _find_opt(r["options"], "ashfall hullbreakers")
	if sw_corsair < 0:
		_fail("Could not find Ashfall Hullbreakers switch option on setup screen")
		return
	r = _run_cli(["step", "--state", st, "--pick", str(sw_corsair), "--why", "Inspect Corsair roster", "--alts", "Launch immediately"])
	if r["screen"] != "admiral" or not r["text"].contains("Ashfall Hullbreakers"):
		_fail("Faction switch to Ashfall Hullbreakers did not persist cleanly")
		return

	var sw_vs := _find_opt(r["options"], "sunward crusade")
	r = _run_cli(["step", "--state", st, "--pick", str(sw_vs), "--why", "Return to Sunward Crusade for test run"])
	var launch_i := _find_opt(r["options"], "launch run")
	if launch_i < 0:
		_fail("Could not find Launch run option")
		return
	r = _run_cli(["step", "--state", st, "--pick", str(launch_i), "--why", "Launch Sunward Crusade with Vex"])
	if r["screen"] != "aspect":
		_fail("Expected 'aspect' screen after launch, got: " + str(r["screen"]))
		return

	# Verify exact persistence via 'show' in a separate process
	var show_r := _run_cli(["show", "--state", st])
	if show_r["screen"] != "aspect" or show_r["options"].size() != r["options"].size():
		_fail("show did not reproduce identical aspect frame/options")
		return

	# 2. Pick Flagship Aspect -> Story Beat 1 -> Sector 1 Map
	r = _run_cli(["step", "--state", st, "--pick", "0", "--why", "Command Hull for stronger Command", "--alts", "Storm Array"])
	if r["screen"] == "event":
		r = _run_cli(["step", "--state", st, "--pick", "0", "--why", "Take shard and vault salvage", "--confusion", "Checking hunter clock tradeoff"])
	if r["screen"] != "map":
		_fail("Expected 'map' screen after Aspect/Story Beat 1, got: " + str(r["screen"]))
		return

	# 3. Enter Battle 1
	var b1_i := _find_opt(r["options"], "jump to [0-0]")
	if b1_i < 0:
		b1_i = _find_opt(r["options"], "jump to")
	r = _run_cli(["step", "--state", st, "--pick", str(b1_i), "--why", "Enter opening Battle 1"])
	if r["screen"] != "battle_turn":
		_fail("Expected 'battle_turn' on entering Battle 1, got: " + str(r["screen"]))
		return
	_sample_battle_frame = r["text"].strip_edges()
	if r["options"].size() < 6:
		_fail("Expected rich tactical battle options (>= 6), got %d" % r["options"].size())
		return

	# Verify real tactical battle options include Strike, Called Shot, Brace, Ability, Command
	for expected_tag in ["strike", "called shot", "brace", "ability:", "command:"]:
		if _find_opt(r["options"], expected_tag) < 0:
			_fail("Battle 1 frame missing expected tactical option category: " + expected_tag)

	# Use hull ability (Concentrated fire) first and verify activation stays on Iron Dusk
	var ab_i := _find_opt(r["options"], "ability: concentrated fire")
	if ab_i >= 0:
		r = _run_cli(["step", "--state", st, "--pick", str(ab_i), "--why", "Boost volley damage +30% before striking", "--alts", "Fire immediately"])
		if r["screen"] != "battle_turn" or not r["text"].contains("Iron Dusk activated Concentrated fire"):
			_fail("Ability step did not keep ship active or log ability recap")
			return

	# Play Battle 1 interactively to victory
	var battle_steps := 0
	while r["screen"] in ["battle_turn", "battle_prompt", "battle_deployment"] and battle_steps < 30:
		battle_steps += 1
		var pick_i := _find_opt(r["options"], "strike ")
		if pick_i < 0:
			pick_i = _find_opt(r["options"], "advance")
		if pick_i < 0:
			pick_i = 0
		r = _run_cli(["step", "--state", st, "--pick", str(pick_i), "--why", "Interactive tactical battle action #%d" % battle_steps])

	if r["screen"] in ["battle_turn", "battle_prompt", "battle_deployment", "run_ended"]:
		_fail("Battle 1 did not end in victory rewards; landed on: " + str(r["screen"]))
		return

	# 4. Handle Salvage, Rewards (Refit/Boon/Relic), and Promotions until back on Map
	var saw_salvage_or_reward := false
	var reward_guard := 0
	while r["screen"] in ["victory", "boon", "mod", "relic", "promotions", "promote"] and reward_guard < 12:
		reward_guard += 1
		saw_salvage_or_reward = true
		r = _run_cli(["step", "--state", st, "--pick", "0", "--why", "Take post-battle salvage/reward (%s)" % r["screen"]])
	if not saw_salvage_or_reward:
		_fail("Did not encounter salvage/reward screens after Battle 1 victory")
	if r["screen"] != "map":
		_fail("Expected 'map' after Battle 1 rewards, got: " + str(r["screen"]))
		return

	# 5. Navigate to Shipyard in Sector 1 (seed 42 jump 2 offers shipyard directly!)
	var saw_shipyard := false
	var nav_guard := 0
	while not saw_shipyard and nav_guard < 16:
		nav_guard += 1
		if r["screen"] == "shipyard":
			saw_shipyard = true
			break
		elif r["screen"] == "map":
			var yard_i := _find_opt(r["options"], "shipyard")
			var pick_i := yard_i if yard_i >= 0 else _find_opt(r["options"], "jump to")
			r = _run_cli(["step", "--state", st, "--pick", str(maxi(0, pick_i)), "--why", "Navigate toward Sector 1 shipyard"])
		elif r["screen"] == "battle_turn":
			# Fast-forward intermediate fight if needed via auto-battle fallback
			r = _run_cli(["step", "--state", st, "--pick", "0", "--mode", "auto-battle", "--why", "Advance to shipyard"])
		else:
			r = _run_cli(["step", "--state", st, "--pick", "0", "--why", "Resolve intermediate screen"])
	if not saw_shipyard:
		_fail("Did not reach a Sector 1 shipyard within navigation budget; ended at: " + str(r["screen"]))
		return

	# Perform a real shipyard action (buy refit/hull/track/repair) if affordable, then leave shipyard
	var buy_i := _find_opt(r["options"], "buy refit:")
	if buy_i < 0:
		buy_i = _find_opt(r["options"], "class refit:")
	if buy_i < 0:
		buy_i = _find_opt(r["options"], "buy hull:")
	if buy_i >= 0:
		r = _run_cli(["step", "--state", st, "--pick", str(buy_i), "--why", "Purchase upgrade at Sector 1 shipyard"])
		if r["screen"] == "bought_refit":
			r = _run_cli(["step", "--state", st, "--pick", "0", "--why", "Fit purchased refit"])
	var leave_i := _find_opt(r["options"], "leave shipyard")
	if leave_i < 0:
		_fail("Could not find Leave Shipyard option")
		return
	r = _run_cli(["step", "--state", st, "--pick", str(leave_i), "--why", "Leave shipyard and return to Sector 1 map"])
	if r["screen"] != "map":
		_fail("Expected 'map' after leaving shipyard, got: " + str(r["screen"]))
		return

	# 6. Rate Sector 1 checkpoint & verify summary
	var rate_r := _run_cli([
		"rate", "--state", st, "--checkpoint", "sector1",
		"--hook", "4", "--worthwhile", "5",
		"--notes", "Fast tactical decisions, clean salvage, clear shipyard choices."
	])
	if not rate_r["text"].contains("RATING_SAVED: checkpoint=sector1 hook=4/5 worthwhile=5/5"):
		_fail("Unexpected rate output: " + rate_r["text"])

	var sum_r := _run_cli(["summary", "--state", st])
	for needle in ["=== PLAYTEST SUMMARY ===", "Decisions logged:", "Confusion entries: 1", "sector1: Hook 4/5 | Worthwhile 5/5"]:
		if not sum_r["text"].contains(needle):
			_fail("Summary missing expected text '%s':\n%s" % [needle, sum_r["text"]])

	# 7. Validate JSONL log file structure strictly
	_verify_jsonl(log_path, true)


func _test_multi_round_and_auto_battle_and_errors() -> void:
	var st := _tmp_dir + "/e2e_run2.json"
	var log_path := st + ".log.jsonl"

	# Direct start (non-voidsworn faction, veteran difficulty, auto cost-0 admiral grax)
	var r := _run_cli([
		"start", "--state", st, "--seed", "7",
		"--faction", "hullbreakers", "--difficulty", "veteran", "--persona", "corsair-vet"
	])
	if r["screen"] != "aspect" or not r["text"].contains("Ashfall Hullbreakers"):
		_fail("Direct start for corsair did not land on Ashfall Hullbreakers aspect screen: " + str(r["screen"]))
		return

	# Test invalid pick rejection (must exit non-zero and NOT corrupt log/state)
	var bad_r := _run_cli(["step", "--state", st, "--pick", "999", "--why", "Invalid index test"], false)
	if bad_r["code"] == 0:
		_fail("Expected non-zero exit for out-of-range --pick 999")

	# Pick aspect -> handle story beat -> enter Battle 1
	r = _run_cli(["step", "--state", st, "--pick", "0", "--why", "Pick Corsair aspect"])
	if r["screen"] == "event":
		r = _run_cli(["step", "--state", st, "--pick", "0", "--why", "Resolve Corsair Beat 1"])
	if r["screen"] != "map":
		_fail("Expected map for Corsair run, got: " + str(r["screen"]))
		return
	var j_i := _find_opt(r["options"], "jump to")
	r = _run_cli(["step", "--state", st, "--pick", str(maxi(0, j_i)), "--why", "Enter Corsair Battle 1"])
	if r["screen"] != "battle_turn":
		_fail("Expected battle_turn in Corsair Battle 1, got: " + str(r["screen"]))
		return

	# Take Brace on first ship so enemy activation executes cleanly across process boundary!
	var br_i := _find_opt(r["options"], "brace for impact")
	if br_i < 0:
		br_i = _find_opt(r["options"], "hold position")
	r = _run_cli(["step", "--state", st, "--pick", str(maxi(0, br_i)), "--why", "Test defensive activation + enemy response persistence"])
	if r["screen"] != "battle_turn":
		_fail("Expected battle_turn after first ship acted and enemy responded, got: " + str(r["screen"]))
		return

	# Test optional --mode auto-battle fallback to finish the battle
	r = _run_cli(["step", "--state", st, "--pick", "0", "--mode", "auto-battle", "--why", "Test auto-battle fallback"])
	if r["screen"] == "battle_turn":
		_fail("Expected auto-battle fallback to complete battle, still in battle_turn")

	_verify_jsonl(log_path, false)


func _verify_jsonl(log_path: String, expect_rating: bool) -> void:
	if not FileAccess.file_exists(log_path):
		_fail("JSONL log file missing: " + log_path)
		return
	var f := FileAccess.open(log_path, FileAccess.READ)
	if f == null:
		_fail("Cannot open JSONL log: " + log_path)
		return
	var line_no := 0
	var saw_start := false
	var saw_rating := false
	var expected_step := 0
	while not f.eof_reached():
		var raw := f.get_line().strip_edges()
		if raw.is_empty():
			continue
		line_no += 1
		var d = JSON.parse_string(raw)
		if not (d is Dictionary):
			_fail("Invalid JSON on line %d of %s" % [line_no, log_path])
			continue
		var rtype := str(d.get("record_type", ""))
		if rtype == "start":
			saw_start = true
		elif rtype == "decision":
			expected_step += 1
			for k in REQUIRED_DECISION_KEYS:
				if not d.has(k):
					_fail("Decision line %d missing required key '%s'" % [line_no, k])
			if int(d.get("step_num", -1)) != expected_step:
				_fail("Non-sequential step_num %d (expected %d) on line %d" % [int(d.get("step_num", -1)), expected_step, line_no])
			var labels: Array = d.get("option_labels", [])
			if int(d.get("options_count", 0)) != labels.size() or labels.is_empty():
				_fail("Mismatched or empty option_labels on line %d" % line_no)
			var pidx := int(d.get("picked_idx", -1))
			if pidx < 0 or pidx >= labels.size() or str(d.get("picked_label", "")) != str(labels[pidx]):
				_fail("picked_label mismatch on line %d" % line_no)
		elif rtype == "rating":
			saw_rating = true
			if int(d.get("hook", 0)) < 1 or int(d.get("hook", 0)) > 5:
				_fail("Invalid hook rating on line %d" % line_no)
			if int(d.get("worthwhile", 0)) < 1 or int(d.get("worthwhile", 0)) > 5:
				_fail("Invalid worthwhile rating on line %d" % line_no)
		else:
			_fail("Unknown record_type '%s' on line %d" % [rtype, line_no])
	f.close()
	if not saw_start:
		_fail("Missing 'start' record in " + log_path)
	if expected_step < 3:
		_fail("Expected at least 3 decision records in %s, got %d" % [log_path, expected_step])
	if expect_rating and not saw_rating:
		_fail("Expected at least 1 rating record in " + log_path)
