extends SceneTree
# R589 (issue 4069, Wave 3 Sub-PR 3.1): every old save the Wave 3 blueprint freezes (section 5) loads through SaveRename
# (godot/campaign/save_rename.gd). Each one must load, end with no old Hunter key, keep its Hunter registry and portrait ids
# exactly, write its pre-Wave-3 backup once, and change nothing on a second load. The text playtest bridge renames a version 1
# state and refuses one with a battle in progress.
# Run: godot --headless --path godot --script res://campaign/test/wave3_save_migrate_test.gd
@warning_ignore_start("unsafe_method_access", "unsafe_property_access", "unsafe_call_argument", "return_value_discarded")

const Campaign = preload("res://campaign/campaign.gd")
const Career = preload("res://story/career.gd")
const TextPlaytest = preload("res://rules/sim/text_playtest.gd")
const BattleSnap = preload("res://rules/battle_snapshot.gd")
const SaveRename = preload("res://campaign/save_rename.gd")
const FIX := "res://campaign/test/fixtures/"
const SAVES := ["issue_1125/boss_1", "issue_1125/boss_3", "issue_1125/prize", "issue_1125/story_boss"]
const OLD_KEYS := ["nem", "nems", "nemAssign", "nemClock", "nemStrike", "nemEscapes"]
const PORTRAIT_ID := "nem_ithar_4"   # the Hunter's portrait in the issue 1125 saves: an asset id, never renamed

var failures := 0
var checks := 0
var scratch := ""


func check(ok, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + message)


func _init() -> void:
	scratch = (OS.get_environment("TEMP") if OS.has_environment("TEMP") else "/tmp").path_join(
		"voidsworn_wave3_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(scratch)
	for name_ in SAVES: _campaign_save(name_)
	_heat_inline_save()
	_every_container()
	_old_yard()
	_case_fixtures()
	_career_fixture()
	_legacy_career()
	_text_playtest_bridge()
	if failures == 0: print("Wave 3 save migrate: PASS (%d checks)" % checks)
	else: printerr("Wave 3 save migrate: %d of %d checks failed" % [failures, checks])
	quit(1 if failures > 0 else 0)


func _text(path: String) -> String:
	var t := FileAccess.get_file_as_string(path)
	assert(not t.is_empty(), "missing " + path)
	return t


func _put(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _campaign() -> Campaign:
	var c := Campaign.new()
	var err: String = c.load_tables()
	assert(err == "", err)
	c.fixed_clock = true
	return c


static func _j(v) -> Variant:
	return JSON.parse_string(JSON.stringify(v))


static func _old_left(d: Dictionary, keys: Array) -> Array:
	return keys.filter(func(k): return d.has(k))


# The four issue 1125 saves: full campaign files from before Wave 3, each with a live Hunter registry.
func _campaign_save(name_: String) -> void:
	var text := _text(FIX + name_ + ".json")
	var old: Dictionary = JSON.parse_string(text)
	var old_run: Dictionary = old["run"]
	var dir := scratch.path_join(name_.replace("/", "_"))
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_campaign.json")
	var backup := dir.path_join("voidsworn_campaign.pre_wave3.json")
	_put(path, text)

	var c := _campaign()
	c.save_path = path
	c.persist_load()
	var r = c.SAVED_RUN
	check(r is Dictionary, name_ + ": the old save loads a run")
	if not (r is Dictionary): return
	check(_old_left(r, OLD_KEYS).is_empty(), name_ + ": no old Hunter key is left in the run (%s)" % str(_old_left(r, OLD_KEYS)))
	for k in OLD_KEYS:
		if old_run.has(k):
			var nk: String = SaveRename.HUNTER_RUN[k]
			check(r.get(nk) == old_run[k], "%s: run.%s carries run.%s unchanged" % [name_, nk, k])
	check(c.last_load_renamed.size() >= _old_left(old_run, OLD_KEYS).size(), name_ + ": the load lists every moved key")
	var after := JSON.stringify(r)
	check(after.count(PORTRAIT_ID) == JSON.stringify(old_run).count(PORTRAIT_ID) and after.count(PORTRAIT_ID) > 0,
		name_ + ": the portrait id " + PORTRAIT_ID + " is kept as written")
	check(not after.contains("\"nem\"") and not after.contains("\"nemAssign\""), name_ + ": no old key anywhere in the loaded run")
	check(FileAccess.get_file_as_string(backup) == text, name_ + ": the first load writes the pre-Wave-3 backup from the original file")

	# Playable: the Hunter registry resolves exactly as the old save described it.
	c.RUN = c.migrateRun(c.clone(c.SAVED_RUN))
	var N = c.hunterActive()
	check(N is Dictionary and str(N.get("fac", "")) == str(old_run["nem"].get("fac", "")),
		name_ + ": the active Hunter is the saved one (%s)" % str(N.get("fac", "") if N is Dictionary else N))
	check(c.hunterRead() is Dictionary, name_ + ": the Hunter panel can read the migrated run")

	# A second load of the same old file: same result, and the backup is not written again.
	_put(backup, "first backup kept")
	var c2 := _campaign()
	c2.save_path = path
	c2.persist_load()
	check(_j(c2.SAVED_RUN) == _j(c.SAVED_RUN), name_ + ": a second load of the old file gives the same run")
	check(FileAccess.get_file_as_string(backup) == "first backup kept", name_ + ": the backup is never overwritten")

	# The game's next save writes the new keys; loading that changes nothing.
	_put(path, c.save_text())
	var c3 := _campaign()
	c3.save_path = path
	c3.persist_load()
	check(c3.last_load_renamed.is_empty(), name_ + ": a save written since loads with nothing renamed")
	# Compared through JSON: a reload turns the ints the load wrote into floats, on main as well.
	check(_j(c3.SAVED_RUN) == _j(c.SAVED_RUN) and _j(c3.META) == _j(c.META), name_ + ": the saved run and profile come back unchanged")
	var notes := []
	SaveRename.hunter_run(c3.SAVED_RUN, notes)
	SaveRename.hunter_meta(c3.META, notes)
	check(notes.is_empty(), name_ + ": the rename is idempotent")


# The inline save in heat_test.gd: a profile-only save whose telemetry must stay as written.
func _heat_inline_save() -> void:
	var c := _campaign()
	var tel := [{"ev": "run_end", "victory": false, "abandoned": false, "nem": {"fac": "ithar", "met": 2}},
		{"ev": "run_end", "victory": false, "abandoned": false}, {"ev": "run_end", "victory": false, "abandoned": true},
		{"ev": "run_end", "victory": true, "abandoned": false}]
	var saved = {"format": "voidsworn-godot-campaign", "v": 1, "uid": 1, "meta": c.defaultMeta(), "run": {"none": true}, "tel": tel}
	c.load_save_text(JSON.stringify(saved))
	check(c.META["stats"].get("losses") == 2 and c.heatUnlocked(), "heat_test save: the pre-gate profile still back-fills its losses")
	check(c.SAVED_RUN == null and c.last_load_renamed.is_empty(), "heat_test save: a profile-only save has nothing to rename")
	check(c.tel_log[0].has("nem") and not c.tel_log[0].has("hunter"), "heat_test save: telemetry history keeps its old field names")


# Every container the shim names, in one run: renamed in place and in order; reward.rw.hunter (the boon flag) untouched.
func _every_container() -> void:
	var r := {"fac": "ithar", "nem": {"fac": "corsair", "portrait": "nem_corsair_2"}, "nems": {"corsair": {"fac": "corsair"}},
		"nemAssign": ["corsair"], "nemClock": 2, "nemStrike": true, "nemEscapes": 1, "sector": 2,
		"map": {"cols": [[{"id": "a", "nemEvent": true, "type": "battle"}], [{"id": "b", "nemCleared": true}]]},
		"reward": {"rw": {"hunter": true, "cred": 10},
			"summary": {"nem": {"fac": "corsair"}, "nemExploited": ["lance"], "nemFound": 1, "nemWarn": "x", "nemFeed": [], "cfg": {"nemesis": {"fac": "corsair"}, "kind": "battle"}},
			"victory": {"summary": {"nemesis": true}}},
		"last_battle_report": {"nem": {"fac": "corsair"}, "kills": 2},
		"carry": {"inheritance": {"nem": {"fac": "corsair"}, "ships": []}},
		"eventQueue": [{"evId": "broker", "nemIntel": 1, "state": {"nemClock": -1, "step": 1}}]}
	var notes := []
	SaveRename.hunter_run(r, notes)
	check(r.keys().slice(0, 8) == ["fac", "hunter", "hunters", "hunterAssign", "hunterClock", "hunterStrike", "hunterEscapes", "sector"],
		"containers: the run keeps its key order (%s)" % str(r.keys().slice(0, 8)))
	check(r["hunter"]["portrait"] == "nem_corsair_2", "containers: a portrait id inside the record is a value and stays")
	check(r["map"]["cols"][0][0].has("hunterEvent") and r["map"]["cols"][1][0].has("hunterCleared"), "containers: map nodes")
	var s: Dictionary = r["reward"]["summary"]
	check(_old_left(s, SaveRename.HUNTER_REPORT.keys()).is_empty() and s.has("hunterExploited") and s.has("hunterFeed"), "containers: reward summary")
	check(s["cfg"].has("hunter") and not s["cfg"].has("nemesis"), "containers: reward summary cfg")
	check(r["reward"]["victory"]["summary"].get("hunter") == true, "containers: victory summary")
	check(r["reward"]["rw"] == {"hunter": true, "cred": 10}, "containers: reward.rw (the boon flag) is never touched")
	check(r["last_battle_report"].has("hunter") and r["carry"]["inheritance"].has("hunter"), "containers: last report and run end debrief")
	check(r["eventQueue"][0].has("hunterIntel") and r["eventQueue"][0]["state"].get("hunterClock") == -1, "containers: queued event and its state")
	check(notes.size() == 19, "containers: one note per moved key (%d)" % notes.size())
	var again := []
	SaveRename.hunter_run(r, again)
	check(again.is_empty(), "containers: a second pass changes nothing")
	var both := {"nem": {"fac": "old"}, "hunter": {"fac": "new"}}
	var both_notes := []
	SaveRename.hunter_run(both, both_notes)
	check(both == {"hunter": {"fac": "new"}} and both_notes.size() == 1 and "both present" in str(both_notes[0]),
		"containers: when both keys are present the new one is kept and the clash is noted")
	var cfg := {"nemesis": {"fac": "corsair"}}
	SaveRename.hunter_cfg(cfg, [])
	check(cfg.has("hunter"), "containers: a battle cfg")
	var ev := {"id": "broker", "o": [{"r": {"cost": 60, "nemIntel": 1}}, {"r": {"nemClock": -1}}]}
	SaveRename.hunter_event(ev, [])
	check(ev["o"][0]["r"].has("hunterIntel") and ev["o"][1]["r"].has("hunterClock"), "containers: an event card's option results")
	var view := {"hunter": true, "summary": {"nem": {}}}
	SaveRename.hunter_view(view, [])
	check(view.get("hunter") == true and view["summary"].has("hunter"), "containers: screen data renames inside, never its own keys")


# issue 1290: a yard run with no Hunter key at all. The shim leaves it alone; the defaults then add an empty "hunter".
func _old_yard() -> void:
	var d: Dictionary = JSON.parse_string(_text(FIX + "issue_1290/old_yard.json"))
	var run: Dictionary = d["run"].duplicate(true)
	var notes := []
	SaveRename.hunter_run(run, notes)
	check(notes.is_empty() and run == d["run"], "old_yard: a run with no Hunter key is left unchanged")
	var c := _campaign()
	var m = c.migrateRun(d["run"].duplicate(true))
	check(m is Dictionary and m.has("hunter") and _old_left(m, OLD_KEYS).is_empty(), "old_yard: the migrated run has only the new key")


# issues 1449, 1480 and 1628: case files, not saves. Their runs are built fresh; the 1480 expectations keep their frozen
# nemClock and nemStrike keys, which the Godot twin reads through the same map the shim uses.
func _case_fixtures() -> void:
	for name_ in ["issue_1449/relic_trade", "issue_1628/event_fight_retreat"]:
		var d: Dictionary = JSON.parse_string(_text(FIX + name_ + ".json"))
		var notes := []
		for case in d["cases"]: SaveRename.hunter_run(case, notes)
		check(notes.is_empty(), name_ + ": no Hunter key in the case file")
	var r: Dictionary = JSON.parse_string(_text(FIX + "issue_1480/retreat_nemesis.json"))
	var seen := 0
	for case in r["cases"]:
		for k in ["nemClock", "nemStrike"]:
			var ex = case.get("expect", {})
			if ex is Dictionary and ex.has(k):
				seen += 1
				check(SaveRename.HUNTER_RUN.get(k, "") == k.replace("nem", "hunter"), "retreat_nemesis: %s maps to its run key" % k)
	check(seen >= 2, "retreat_nemesis: the frozen expectations still name nemClock and nemStrike (%d)" % seen)


# issue 1125 career: a version 1 profile with no Hunter medal. It loads, goes to version 2 and writes no backup.
func _career_fixture() -> void:
	var path := scratch.path_join("career_fixture.json")
	var text := _text(FIX + "issue_1125/career.json")
	_put(path, text)
	var k := Career.new()
	k.persist = true
	k.save_path = path
	k.load_profile()
	check(int(k.P["v"]) == 2 and k.P["medals"].has("first_blood"), "career fixture: loads as version 2 with its medals")
	check(not FileAccess.file_exists(scratch.path_join("career_fixture.pre_wave3.json")), "career fixture: nothing renamed, no backup")


# A legacy career that holds the old medal id, as a key and in the run's new-medal list.
func _legacy_career() -> void:
	var path := scratch.path_join("voidsworn_career.json")
	var backup := scratch.path_join("voidsworn_career.pre_wave3.json")
	var medal := {"count": 1, "first": 1795057381, "note": ""}
	var old := Career.default_profile()
	old["v"] = 1
	old["medals"] = {"first_blood": medal.duplicate(), "nemesis_slain": medal.duplicate()}
	old["live"] = {"key": "1:vex", "new_medals": ["nemesis_slain", "first_blood"]}
	var text := JSON.stringify(old, " ")
	_put(path, text)
	var k := Career.new()
	k.persist = true
	k.save_path = path
	k.load_profile()
	check(int(k.P["v"]) == 2, "legacy career: loads as version 2")
	check(k.P["medals"].keys() == ["first_blood", "hunter_slain"] and k.P["medals"]["hunter_slain"] == JSON.parse_string(JSON.stringify(medal)),
		"legacy career: nemesis_slain becomes hunter_slain with its count and date (%s)" % str(k.P["medals"].keys()))
	check(k.P["live"]["new_medals"] == ["hunter_slain", "first_blood"], "legacy career: the run's new-medal list follows")
	check(FileAccess.get_file_as_string(backup) == text, "legacy career: the first load writes the pre-Wave-3 backup")
	var ids: Array = k.all_medals().map(func(m): return m.get("id"))
	check(ids.has("hunter_slain") and not ids.has("nemesis_slain"), "legacy career: the medal id exists in the medal table")
	k.save_profile()
	_put(backup, "first backup kept")
	var k2 := Career.new()
	k2.persist = true
	k2.save_path = path
	k2.load_profile()
	check(k2.P["medals"] == k.P["medals"] and k2.P["live"] == k.P["live"], "legacy career: a second load changes nothing")
	check(FileAccess.get_file_as_string(backup) == "first backup kept", "legacy career: the backup is never overwritten")
	var both := {"v": 1, "medals": {"nemesis_slain": {"count": 1}, "hunter_slain": {"count": 3}}}
	var notes := []
	SaveRename.hunter_career(both, notes)
	check(both["medals"] == {"hunter_slain": {"count": 3}} and notes.size() == 1, "legacy career: both ids present keeps the new one")


# The text playtest bridge: a version 1 state renames its Hunter keys; one with a battle in progress is refused.
func _text_playtest_bridge() -> void:
	var state := scratch.path_join("bridge/state.json")
	var run := _cli(["start", "--state", state, "--seed", "4069", "--no-teaching"])
	check(run["code"] == 0, "bridge: a new playtest starts (%s)" % str(run["text"]).left(300))
	if run["code"] != 0: return
	var env: Dictionary = JSON.parse_string(_text(state))
	var root: Dictionary = _unpack(env)
	var cs: Dictionary = root["campaign"]
	var live = cs["RUN"] if cs["RUN"] is Dictionary else cs["SAVED_RUN"]
	check(live is Dictionary and live.has("hunter") and live.has("hunterAssign"), "bridge: a new state holds the new keys")
	if not (live is Dictionary): return
	var want: Dictionary = cs.duplicate(true)
	# Write it back as a version 1 state, every run key under its old name.
	var inverse := {}
	for k in SaveRename.HUNTER_RUN: inverse[SaveRename.HUNTER_RUN[k]] = k
	for key in ["RUN", "SAVED_RUN"]:
		if cs[key] is Dictionary: SaveRename.rename_keys(cs[key], inverse, [], "test")
	check(cs["RUN"] == null or cs["RUN"].has("nem"), "bridge: the old-build state names the Hunter nem")
	var notes: Array = TextPlaytest._wave3_rename(cs.duplicate(true))
	check(not notes.is_empty(), "bridge: the rename moves the old keys (%d)" % notes.size())
	var moved: Dictionary = cs.duplicate(true)
	TextPlaytest._wave3_rename(moved)
	check(moved["RUN"] == want["RUN"] and moved["SAVED_RUN"] == want["SAVED_RUN"], "bridge: renamed back, the state matches the new build's")
	root["v"] = 1
	env["version"] = 1
	env["meta"]["version"] = 1
	_pack(env, root)
	_put(state, JSON.stringify(env))
	var shown := _cli(["show", "--state", state])
	check(shown["code"] == 0 and not str(shown["text"]).contains("SCRIPT ERROR"), "bridge: a version 1 state with no battle loads (%s)" % str(shown["text"]).left(300))
	root["battle"] = {"B": {}}
	_pack(env, root)
	_put(state, JSON.stringify(env))
	var refused := _cli(["show", "--state", state])
	check(refused["code"] != 0 and str(refused["text"]).contains(TextPlaytest.OLD_BATTLE_STATE),
		"bridge: a version 1 state in a battle is refused with one plain line (%s)" % str(refused["text"]).left(300))


func _unpack(env: Dictionary) -> Dictionary:
	var snap: Dictionary = env["live_snapshot"]
	var u: Dictionary = BattleSnap.unpack(Marshalls.base64_to_raw(str(snap["data"])), int(snap["size"]))
	assert(not u.has("error"), str(u.get("error")))
	return u["root"]


func _pack(env: Dictionary, root: Dictionary) -> void:
	var p: Dictionary = BattleSnap.pack(root)
	assert(not p.has("error"), str(p.get("error")))
	env["live_snapshot"]["size"] = int(p["size"])
	env["live_snapshot"]["data"] = Marshalls.raw_to_base64(p["bytes"])


func _cli(args: Array) -> Dictionary:
	var full := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", "res://rules/sim/text_playtest.gd", "--"]
	full.append_array(args)
	var out := []
	var code := OS.execute(OS.get_executable_path(), full, out, true)
	return {"code": code, "text": str(out[0]) if not out.is_empty() else ""}
