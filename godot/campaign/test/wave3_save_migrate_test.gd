extends SceneTree
# R589 (issue 4069, Wave 3 Sub-PR 3.1): every old save the Wave 3 blueprint freezes (section 5) loads through SaveRename
# (godot/campaign/save_rename.gd). Each one must load, end with no old Hunter key, keep its Hunter registry and portrait ids
# exactly, write its pre-Wave-3 backup once, and change nothing on a second load. The text playtest bridge renames a version 1
# state and refuses one with a battle in progress.
# R590 (issue 4070, Wave 3 Sub-PR 3.2): the same fixtures also name factions by the old ids (voidsworn, corsair, ithar,
# deathless, hegemony). Each one must end with no bare old faction id, keep its compound ids (nem_<stem>_<n>, arc_<stem>_<n>)
# exactly, write its backup once and reload unchanged; a version 2 career and a version 2 text playtest state move to 3.
# Run: godot --headless --path godot --script res://campaign/test/wave3_save_migrate_test.gd
@warning_ignore_start("unsafe_method_access", "unsafe_property_access", "unsafe_call_argument", "return_value_discarded")

const Campaign = preload("res://campaign/campaign.gd")
const Career = preload("res://story/career.gd")
const TextPlaytest = preload("res://rules/sim/text_playtest.gd")
const BattleSnap = preload("res://rules/battle_snapshot.gd")
const SaveRename = preload("res://campaign/save_rename.gd")
const FactionIds = preload("res://rules/faction_ids.gd")
const Story = preload("res://story/story.gd")
# R590: a compound id that carries a faction stem (portrait ids, arc flags, the rival's memory ids). These keep the stem.
const COMPOUND := "(?:nem_|arc_|nem:)(?:voidsworn|corsair|ithar|deathless|hegemony)[_:][A-Za-z0-9_:]*"
# The same ids spelt with a game id: the rename must never make one.
const COMPOUND_NEW := "(?:nem_|arc_|nem:)(?:sunward|hullbreakers|glasswrights|eclipse|meridian)[_:]"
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
	_old_profile_save()
	_every_container()
	_hunter_orders()
	_old_yard()
	_case_fixtures()
	_career_fixture()
	_legacy_career()
	_career_factions()
	_player_names_legacy()
	_player_names_current()
	_player_names_career()
	_hash_names()
	_hash_name_records()
	_text_keys_round3()
	_wreck_credits_current()
	_wreck_credits_legacy()
	_backup_once_atomic()
	_campaign_blocked_backup()
	_career_blocked_backup()
	_backup_state_classes()
	_campaign_failed_reload()
	_campaign_two_pending()
	_career_failed_reload()
	_text_playtest_bridge()
	_decided_outcome_migration_and_guards()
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


# R590: the bare old faction ids left anywhere in a tree, as whole keys or whole values (one note per kind of rename;
# compound ids such as nem_ithar_4 do not count).
static func _old_facs(v) -> Array:
	var notes := []
	FactionIds.migrate_tree(v, notes, "left")
	return notes


static func _compound(text: String) -> int:
	return RegEx.create_from_string(COMPOUND).search_all(text).size()


# True when every compound id in `before` is still in `after` as often, and `after` spells none with a game id. A load may
# add new ones (a captain's portrait id, made from the stem), so the counts need not match.
static func _compounds_kept(before: String, after: String) -> bool:
	for m in RegEx.create_from_string(COMPOUND).search_all(before):
		if after.count(m.get_string()) < before.count(m.get_string()):
			return false
	return RegEx.create_from_string(COMPOUND_NEW).search(after) == null


# The rename run backwards (game id to stem), to write a tree as a build before Sub-PR 3.2 did.
static func _to_old(v) -> Variant:
	if v is String: return FactionIds.stem(v)
	if v is Array: return (v as Array).map(func(x): return _to_old(x))
	if v is Dictionary:
		var out := {}
		for k in v: out[_to_old(k) if k is String else k] = _to_old(v[k])
		return out
	return v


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
			var expected = FactionIds.migrate_tree(old_run[k])
			if nk == "hunter": c._migrate_hunter_orders(expected)
			if nk == "hunters" and expected is Dictionary:
				for hunter in expected.values(): c._migrate_hunter_orders(hunter)
			check(r.get(nk) == expected, "%s: run.%s carries run.%s after content migration" % [name_, nk, k])
	check(c.last_load_renamed.size() >= _old_left(old_run, OLD_KEYS).size(), name_ + ": the load lists every moved key")
	var after := JSON.stringify(r)
	check(after.count(PORTRAIT_ID) == JSON.stringify(old_run).count(PORTRAIT_ID) and after.count(PORTRAIT_ID) > 0,
		name_ + ": the portrait id " + PORTRAIT_ID + " is kept as written")
	check(not after.contains("\"nem\"") and not after.contains("\"nemAssign\""), name_ + ": no old key anywhere in the loaded run")
	check(FileAccess.get_file_as_string(backup) == text, name_ + ": the first load writes the pre-Wave-3 backup from the original file")
	# R590: every bare old faction id moves to its game id; compound ids keep their stems.
	check(not _old_facs(old_run).is_empty(), name_ + ": the fixture names factions by the old ids")
	check(_old_facs(r).is_empty() and _old_facs(c.META).is_empty(),
		name_ + ": no bare old faction id is left in the run or profile (%s)" % str(_old_facs(r) + _old_facs(c.META)))
	check(_compound(JSON.stringify(old_run)) > 0 and _compounds_kept(JSON.stringify(old_run), after),
		name_ + ": compound ids (nem_<stem>_<n>, arc_<stem>_<n>) are kept as written (%d before, %d after)" % [_compound(JSON.stringify(old_run)), _compound(after)])
	check(c.last_load_renamed.any(func(n): return "faction ids renamed" in str(n)), name_ + ": the load lists the faction rename")

	# Playable: the Hunter registry resolves exactly as the old save described it.
	c.RUN = c.migrateRun(c.clone(c.SAVED_RUN))
	var N = c.hunterActive()
	check(N is Dictionary and str(N.get("fac", "")) == FactionIds.canon(old_run["nem"].get("fac", "")),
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
	SaveRename.faction_run(c3.SAVED_RUN, notes)
	SaveRename.faction_meta(c3.META, notes)
	check(notes.is_empty(), name_ + ": the rename is idempotent (%s)" % str(notes))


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
	check(c.tel_log[0]["nem"]["fac"] == "ithar", "heat_test save: telemetry history keeps its old faction ids as written (R590)")


# R590: a profile-only save from before Sub-PR 3.2 whose profile names factions by the old ids. It loads exactly as the same
# profile written with game ids, writes its backup once, and a second load or a save written since changes nothing.
func _old_profile_save() -> void:
	var ref := _campaign()
	var meta: Dictionary = ref.defaultMeta()
	meta["unlocked"] = {"sunward": true, "glasswrights": true}
	meta["stats"]["wonFacs"] = ["eclipse", "chorus", "meridian"]
	meta["opts"] = {"lastFac": "hullbreakers"}
	var saved_new := {"format": "voidsworn-godot-campaign", "v": 1, "uid": 1, "meta": meta, "run": {"none": true}, "tel": []}
	var saved_old: Dictionary = _to_old(saved_new)
	check(saved_old["format"] == "voidsworn-godot-campaign" and saved_old["meta"]["stats"]["wonFacs"] == ["deathless", "chorus", "hegemony"],
		"old profile: the fixture is written with the old ids and the format tag is kept")
	var dir := scratch.path_join("old_profile")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_campaign.json")
	var backup := dir.path_join("voidsworn_campaign.pre_wave3.json")
	var text := JSON.stringify(saved_old)
	_put(path, text)
	var c := _campaign()
	c.save_path = path
	c.persist_load()
	var want := _campaign()
	want.load_save_text(JSON.stringify(saved_new))
	check(_j(c.META) == _j(want.META), "old profile: loads exactly as the same profile written with game ids")
	check(_old_facs(c.META).is_empty(), "old profile: no bare old faction id is left (%s)" % str(_old_facs(c.META)))
	check(c.last_load_renamed.any(func(n): return str(n).begins_with("meta: ") and "faction ids renamed" in str(n)),
		"old profile: the load lists the META faction rename (%s)" % str(c.last_load_renamed))
	check(FileAccess.get_file_as_string(backup) == text, "old profile: the faction rename writes the pre-Wave-3 backup from the original file")
	_put(backup, "first backup kept")
	var c2 := _campaign()
	c2.save_path = path
	c2.persist_load()
	check(_j(c2.META) == _j(c.META), "old profile: a second load of the old file gives the same profile")
	check(FileAccess.get_file_as_string(backup) == "first backup kept", "old profile: the backup is never overwritten")
	_put(path, c.save_text())
	var c3 := _campaign()
	c3.save_path = path
	c3.persist_load()
	check(c3.last_load_renamed.is_empty() and _j(c3.META) == _j(c.META), "old profile: a save written since loads with nothing renamed")


# Every container the shim names, in one run: renamed in place and in order; reward.rw.hunter (the boon flag) untouched.
func _every_container() -> void:
	var r := {"fac": "glasswrights", "nem": {"fac": "hullbreakers", "portrait": "nem_corsair_2"}, "nems": {"hullbreakers": {"fac": "hullbreakers"}},
		"nemAssign": ["hullbreakers"], "nemClock": 2, "nemStrike": true, "nemEscapes": 1, "sector": 2,
		"map": {"cols": [[{"id": "a", "nemEvent": true, "type": "battle"}], [{"id": "b", "nemCleared": true}]]},
		"reward": {"rw": {"hunter": true, "cred": 10},
			"summary": {"nem": {"fac": "hullbreakers"}, "nemExploited": ["lance"], "nemFound": 1, "nemWarn": "x", "nemFeed": [], "cfg": {"nemesis": {"fac": "hullbreakers"}, "kind": "battle"}},
			"victory": {"summary": {"nemesis": true}}},
		"last_battle_report": {"nem": {"fac": "hullbreakers"}, "kills": 2},
		"carry": {"inheritance": {"nem": {"fac": "hullbreakers"}, "ships": []}},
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
	var cfg := {"nemesis": {"fac": "hullbreakers"}}
	SaveRename.hunter_cfg(cfg, [])
	check(cfg.has("hunter"), "containers: a battle cfg")
	var ev := {"id": "broker", "o": [{"r": {"cost": 60, "nemIntel": 1}}, {"r": {"nemClock": -1}}]}
	SaveRename.hunter_event(ev, [])
	check(ev["o"][0]["r"].has("hunterIntel") and ev["o"][1]["r"].has("hunterClock"), "containers: an event card's option results")
	var view := {"hunter": true, "summary": {"nem": {}}}
	SaveRename.hunter_view(view, [])
	check(view.get("hunter") == true and view["summary"].has("hunter"), "containers: screen data renames inside, never its own keys")


func _hunter_orders() -> void:
	var c := _campaign()
	var run: Dictionary = JSON.parse_string(_text(FIX + "issue_1290/old_yard.json"))["run"]
	run["hunter"] = {"seen": {"board": 2, "ram": 1}, "adaptSeen": {"armor": ["board", "ram"]}}
	var migrated = c.migrateRun(run)
	check(migrated["hunter"]["seen"] == {"ram": 1}, "Hunter forgets retired order counts")
	check(migrated["hunter"]["adaptSeen"] == {"armor": ["ram"]}, "Hunter keeps only live orders in adaptation history")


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
	check(m is Dictionary and _old_facs(m).is_empty() and str(m.get("fac", "")) == FactionIds.canon(d["run"].get("fac", "sunward")),
		"old_yard: the migrated run names its faction by game id (%s)" % str(m.get("fac", "") if m is Dictionary else m))


# issues 1449, 1480 and 1628: case files, not saves, so no save load runs on them here. This only checks that the 1449 and
# 1628 cases hold no Hunter key and that the frozen 1480 expectation keys nemClock and nemStrike are in the run rename map.
# How each case plays is checked by its own Godot twin (relic_trade_1449.gd, retreat_hunter_1480.gd,
# event_fight_retreat_1628.gd); retreat_hunter_1480.gd compares RUN.hunterClock and hunterStrike to those frozen keys.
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
				check(SaveRename.HUNTER_RUN.get(k, "") == k.replace("nem", "hunter"), "retreat_nemesis: the frozen expectation key %s is in the run rename map" % k)
	check(seen >= 2, "retreat_nemesis: the frozen expectations still name nemClock and nemStrike (%d)" % seen)
	# R590: each case file and the event distribution baseline name factions by old ids; the shim renames each whole id
	# and leaves compound ids alone.
	for name_ in ["issue_1449/relic_trade", "issue_1480/retreat_nemesis", "issue_1628/event_fight_retreat", "event_distribution_a3b9f555"]:
		var d: Dictionary = JSON.parse_string(_text(FIX + name_ + ".json"))
		var before := JSON.stringify(d)
		check(not _old_facs(d).is_empty(), name_ + ": the case file names a faction by an old id")
		var fnotes := []
		SaveRename.faction_tree(d, fnotes, name_)
		check(_old_facs(d).is_empty() and not fnotes.is_empty(), name_ + ": every old faction id moves to its game id")
		check(_compound(JSON.stringify(d)) == _compound(before) and _compounds_kept(before, JSON.stringify(d)), name_ + ": compound ids are kept")
		var again := []
		SaveRename.faction_tree(d, again, name_)
		check(again.is_empty(), name_ + ": a second pass changes nothing")


# issue 1125 career: a version 1 profile with no Hunter medal and no faction id. It loads, goes to version 3 and writes no backup.
func _career_fixture() -> void:
	var path := scratch.path_join("career_fixture.json")
	var text := _text(FIX + "issue_1125/career.json")
	_put(path, text)
	var k := Career.new()
	k.persist = true
	k.save_path = path
	k.load_profile()
	check(int(k.P["v"]) == 3 and k.P["medals"].has("first_blood"), "career fixture: loads as version 3 with its medals")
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
	check(int(k.P["v"]) == 3, "legacy career: loads as version 3")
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


# R590: a version 2 career (written by Sub-PR 3.1) names factions by the old ids. It loads as version 3 with the game ids,
# keeps its medals, writes the backup once, and a second load changes nothing.
func _career_factions() -> void:
	var dir := scratch.path_join("career_v2")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_career.json")
	var backup := dir.path_join("voidsworn_career.pre_wave3.json")
	var old := Career.default_profile()
	old["v"] = 2
	old["medals"] = {"hunter_slain": {"count": 1, "first": 1795057381, "note": ""}}
	old["won_facs"] = ["voidsworn", "ithar", "chorus"]
	old["arc_rewards"] = {"hegemony": {"title": "Holder of the Anchorage", "admirals": ["kassar"]}}
	old["paint_on"] = {"hegemony": true, "corsair": false}
	var text := JSON.stringify(old, " ", false)   # unsorted, so the key order on disk is the order written here
	_put(path, text)
	var k := Career.new()
	k.persist = true
	k.save_path = path
	k.load_profile()
	check(int(k.P["v"]) == 3, "career v2: loads as version 3")
	check(k.P["won_facs"] == ["sunward", "glasswrights", "chorus"], "career v2: won factions move to game ids in order (%s)" % str(k.P["won_facs"]))
	check(k.P["arc_rewards"].keys() == ["meridian"] and k.P["paint_on"].keys() == ["meridian", "hullbreakers"],
		"career v2: arc rewards and paint keys move to game ids in order (%s, %s)" % [str(k.P["arc_rewards"].keys()), str(k.P["paint_on"])])
	check(k.P["medals"].has("hunter_slain") and _old_facs(k.P).is_empty(), "career v2: medals kept and no bare old faction id left")
	check(FileAccess.get_file_as_string(backup) == text, "career v2: the first load writes the pre-Wave-3 backup")
	k.save_profile()
	_put(backup, "first backup kept")
	var k2 := Career.new()
	k2.persist = true
	k2.save_path = path
	k2.load_profile()
	check(_j(k2.P) == _j(k.P), "career v2: a second load changes nothing")
	check(FileAccess.get_file_as_string(backup) == "first backup kept", "career v2: the backup is never overwritten")


static func _ship(run: Dictionary, uid) -> Dictionary:
	for s in run.get("fleet", []):
		if s is Dictionary and str(s.get("uid", "")) == str(uid): return s
	return {}


# PR 4080 round 2: a name the player typed is never a faction id. An old campaign save whose flagship the player named
# "corsair" (and another ship "deathless", and a fallen record naming the flagship) loads with those names as written, and the
# faction rename it reports is exactly the one the same save without the names reports.
func _player_names_legacy() -> void:
	var text := _text(FIX + "issue_1125/boss_1.json")
	var base: Dictionary = JSON.parse_string(text)
	var named: Dictionary = base.duplicate(true)
	var flag_uid = named["run"]["flagUid"]
	var other: Dictionary = named["run"]["fleet"][1]
	_ship(named["run"], flag_uid)["name"] = "corsair"
	other["name"] = "deathless"
	named["run"]["fallen"].append({"cap": {"full_name": "Ilse Varro", "rank": 1}, "ship": "corsair", "sector": 1})
	var loads := {}
	for kind in ["base", "named"]:
		var dir := scratch.path_join("names_legacy_" + kind)
		DirAccess.make_dir_recursive_absolute(dir)
		var path := dir.path_join("voidsworn_campaign.json")
		_put(path, text if kind == "base" else JSON.stringify(named))
		var c := _campaign()
		c.save_path = path
		c.persist_load()
		loads[kind] = c
	var r = loads["named"].SAVED_RUN
	check(r is Dictionary and r.get("fac") == "sunward", "names legacy: the old save loads and its faction moves to the game id")
	if not (r is Dictionary): return
	var fallen: Array = r.get("fallen", [])
	check(_ship(r, flag_uid).get("name") == "corsair" and _ship(r, other["uid"]).get("name") == "deathless"
		and not fallen.is_empty() and fallen[fallen.size() - 1].get("ship") == "corsair",
		"names legacy: the flagship, another ship and the fallen record keep the names the player gave (%s, %s)" % [str(_ship(r, flag_uid).get("name")), str(_ship(r, other["uid"]).get("name"))])
	check(loads["named"].last_load_renamed == loads["base"].last_load_renamed and not loads["named"].last_load_renamed.is_empty(),
		"names legacy: the names are not counted as faction renames (%s, base %s)" % [str(loads["named"].last_load_renamed), str(loads["base"].last_load_renamed)])
	var back: Dictionary = loads["named"].clone(r)
	_ship(back, flag_uid)["name"] = _ship(base["run"], flag_uid)["name"]
	_ship(back, other["uid"])["name"] = str(base["run"]["fleet"][1]["name"])
	(back["fallen"] as Array).pop_back()
	check(_j(back) == _j(loads["base"].SAVED_RUN), "names legacy: apart from the names, the run loads exactly as the save without them")


# PR 4080 round 2: a current campaign (game ids). The player renames the flagship "corsair" through Story.rename_flagship (the
# name dialog's call); the name reaches a fallen record. Saved and reloaded, the name is kept, nothing is reported renamed and
# no pre-Wave-3 backup is written.
func _player_names_current() -> void:
	var c := _campaign()
	c.newRun("vex", "hullbreakers")
	c.saveRun()
	var plain_text := c.save_text()   # the same run before the rename, to compare against
	var flag_uid = c.RUN["flagUid"]
	var first_name := str(_ship(c.RUN, flag_uid).get("name", ""))
	var st = Story.new()
	st.C = c
	check(st.rename_flagship("corsair") == "corsair" and first_name != "corsair", "names current: the flagship is renamed corsair")
	st.free()
	c.RUN["fallen"].append({"cap": {"full_name": "Ilse Varro", "rank": 1}, "ship": "corsair", "sector": 1})
	c.saveRun()
	var loads := {}
	for kind in ["plain", "named"]:
		var dir := scratch.path_join("names_current_" + kind)
		DirAccess.make_dir_recursive_absolute(dir)
		var path := dir.path_join("voidsworn_campaign.json")
		_put(path, plain_text if kind == "plain" else c.save_text())
		var cl := _campaign()
		cl.save_path = path
		cl.persist_load()
		loads[kind] = cl
		check(cl.last_load_renamed.is_empty(), "names current %s: the reload reports no faction migration (%s)" % [kind, str(cl.last_load_renamed)])
		check(not FileAccess.file_exists(dir.path_join("voidsworn_campaign.pre_wave3.json")), "names current %s: no pre-Wave-3 backup is written" % kind)
	var r = loads["named"].SAVED_RUN
	check(r is Dictionary and _ship(r, flag_uid).get("name") == "corsair" and r.get("fac") == "hullbreakers",
		"names current: the reloaded flagship is still named corsair (%s)" % str(_ship(r, flag_uid).get("name") if r is Dictionary else r))
	if not (r is Dictionary): return
	check((r["fallen"] as Array).back().get("ship") == "corsair", "names current: the fallen record keeps the name")
	var back: Dictionary = loads["named"].clone(r)
	_ship(back, flag_uid)["name"] = first_name
	(back["fallen"] as Array).pop_back()
	check(_j(back) == _j(loads["plain"].SAVED_RUN), "names current: apart from the name, the run reloads exactly as before the rename")


# Issue 4477: the save writes a fraction as "#d:" and 16 digits. A name the player types that looks the same stays text.
func _hash_names() -> void:
	var c := _campaign()
	c.newRun("vex", "sunward")
	var st = Story.new()
	st.C = c
	c.save_path = scratch.path_join("hash_names.json")
	for typed in ["#d:Dawn", "#d:", "#d:3ff0000000000000", "#d:zz", "#1 Dawn", "a#d:b", "#text Dawn"]:
		var used: String = st.rename_flagship(typed)
		_put(c.save_path, c.save_text())
		var cl := _campaign()
		cl.save_path = c.save_path
		cl.persist_load()
		cl.act("continueRun")
		var got = cl.flagshipOf()["name"]
		check(got is String and got == used and used == typed, "hash names: %s reloads as %s" % [typed, str(got)])
	# An older save wrote the same names bare. All but a full 16 digit number still read as text.
	for bare in ["#d:Dawn", "#d:", "#d:zz", "#1 Dawn", "#d:Grey Wolf of Dawn"]:
		check(typeof(Campaign._dec(bare)) == TYPE_STRING and Campaign._dec(bare) == bare, "hash names: an older save's %s stays text" % bare)
	check(Campaign._dec("#d:3ff8000000000000") == 1.5, "hash names: an older save's fraction still reads as a number")

	var rng := RandomNumberGenerator.new()
	rng.seed = 4477
	var bad := []
	var typed_names := []
	for i in 1000:   # one save holds them all, as names of lost ships. The last one is the flagship's too.
		var used := Story.clean_name(_hash_text(rng, 4))
		if used == "": continue
		typed_names.append(used)
		c.RUN["fallen"].append({"cap": {"full_name": "Ilse Varro", "rank": 1}, "ship": used, "sector": 1})
	st.rename_flagship(typed_names.back())
	st.free()
	var back := _campaign()
	back.load_save_text(c.save_text())
	var got_names: Array = back.SAVED_RUN["fallen"].map(func(f): return f["ship"]) + [_ship(back.SAVED_RUN, c.RUN["flagUid"]).get("name")]
	typed_names.append(typed_names.back())
	for i in typed_names.size():
		if not _is_text(got_names[i], typed_names[i]): bad.append([typed_names[i], got_names[i]])
	check(bad.is_empty() and got_names.size() == typed_names.size() and typed_names.size() > 900,
		"hash names: 1000 typed names reload as typed (%d wrong, first %s)" % [bad.size(), str(bad.slice(0, 1))])
	bad.clear()
	for i in 1000:
		var tree := {"root": _hash_tree(rng, 4)}
		if not _same_leaves(tree, Campaign._dec(JSON.parse_string(JSON.stringify(c._enc(tree))))): bad.append(tree)
	check(bad.is_empty(), "hash names: 1000 trees keep every text and fraction (%d wrong, first %s)" % [bad.size(), str(bad.slice(0, 1)).left(200)])


static func _hash_text(rng: RandomNumberGenerator, one_in: int) -> String:
	const CHARS := "abcdefXYZ0123456789 #:d.-'"
	var out := "#d:" if rng.randi_range(1, one_in) == 1 else ""
	for i in rng.randi_range(1, 28 - out.length()): out += CHARS[rng.randi_range(0, CHARS.length() - 1)]
	return out


static func _hash_tree(rng: RandomNumberGenerator, depth: int) -> Variant:
	match rng.randi_range(0 if depth > 0 else 2, 6):
		0: return range(rng.randi_range(0, 4)).map(func(_i): return _hash_tree(rng, depth - 1))
		1:
			var d := {}
			for i in rng.randi_range(0, 4): d["k%d" % i] = _hash_tree(rng, depth - 1)
			return d
		2: return rng.randi_range(-100000, 100000)
		3: return rng.randf_range(-1000.0, 1000.0)
		4: return rng.randi_range(0, 1) == 1
		5: return "#[text]" + _hash_text(rng, 8)   # the save's own mark, as text
	return _hash_text(rng, 8)


static func _same_leaves(a, b) -> bool:
	if a is Dictionary: return b is Dictionary and a.size() == b.size() and a.keys().all(func(k): return b.has(k) and _same_leaves(a[k], b[k]))
	if a is Array: return b is Array and a.size() == b.size() and range(a.size()).all(func(i): return _same_leaves(a[i], b[i]))
	if a is int: return b is float and float(a) == b   # JSON reads every number as a float
	return typeof(a) == typeof(b) and var_to_bytes(a) == var_to_bytes(b)


# Issue 4477: the lost ship's name is copied into records no repair touches (the run's fallen list, then the profile's).
func _hash_name_records() -> void:
	const TYPED := "#d:Dawn"
	for battle_seed in range(1, 21):
		var c := _campaign()
		c.newRun("vex", "sunward")
		var st = Story.new()
		st.C = c
		st.rename_flagship(TYPED)
		st.free()
		c.mapScreen()
		c.act("enterNode", c.RUN["map"]["cols"][0][0]["id"])
		for u in c.B["units"]:
			if u["side"] == "enemy" or (u.get("ship") is Dictionary and u["ship"].get("uid") == c.RUN["flagUid"]): u["dead"] = true
		c.B["round"] = 3
		c.B["usage"] = {"kind": {}, "ion": 0, "ram": 0, "fire": {}}
		c.B["over"] = "win"
		c.rng.rnd_seed(battle_seed)   # six captains in ten escape and leave no fallen record
		c.ACT_c3continue()
		if c.RUN["fallen"].is_empty(): continue
		c.saveRun()
		var run_back := _campaign()
		run_back.load_save_text(c.save_text())
		var summary: Dictionary = run_back.SAVED_RUN["reward"]["victory"]["summary"]
		check(_is_text(run_back.SAVED_RUN["fallen"].back()["ship"], TYPED) and _is_text(summary["lost"][0]["ship"], TYPED),
			"hash records: the run's fallen and lost rows keep the name (%s, %s)" % [run_back.SAVED_RUN["fallen"].back()["ship"], summary["lost"][0]["ship"]])
		run_back.RUN = run_back.clone(run_back.SAVED_RUN)
		run_back.endRun(false)
		var profile := _campaign()
		profile.load_save_text(run_back.save_text())
		check(_is_text(profile.META["fallen"].back()["ship"], TYPED), "hash records: the profile's fallen row keeps the name (%s)" % str(profile.META["fallen"].back()["ship"]))
		return
	check(false, "hash records: a stub battle lost the renamed flagship with its captain")


static func _is_text(v, text: String) -> bool:
	return v is String and v == text


# PR 4080 round 2: career v2 profiles. History rows (flagship, first_lost), the admiral flagship lists and the chronicle and
# live first_lost hold flagship names the player typed. They stay as written while the faction ids beside them move; a v2
# profile whose only old-looking strings are names loads with nothing renamed and writes no backup.
func _player_names_career() -> void:
	var old := Career.default_profile()
	old["v"] = 2
	old["won_facs"] = ["corsair"]
	old["history"] = [{"t": 1795057381, "admiral": "grax", "admiral_name": "Grax", "fac": "corsair", "victory": true, "abandoned": false,
		"sector": 3, "battles": 9, "kills": 20, "lost": 1, "captures": 0, "title": "t_x", "title_name": "Reaver", "flagship": "corsair", "mins": 40}]
	old["admirals"] = {"grax": {"runs": 1, "wins": 1, "best": 3, "battles": 9, "kills": 20, "lost": 1, "titles": {}, "last_title": "",
		"flagships": ["corsair", "deathless", "Iron Wake"]}}
	old["chronicle"] = [{"t": 1795057381, "fac": "deathless", "arc": "x", "admiral": "nekhet", "rival": "Talos", "choices": {}, "won": true,
		"said": {}, "first_lost": "ithar", "rival_fac": "ithar"}]
	old["live"] = {"fac": "corsair", "first_lost": "hegemony"}
	var dir := scratch.path_join("names_career")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_career.json")
	var backup := dir.path_join("voidsworn_career.pre_wave3.json")
	var text := JSON.stringify(old, " ", false)
	_put(path, text)
	var k := Career.new()
	k.persist = true
	k.save_path = path
	k.load_profile()
	var h: Dictionary = k.P["history"][0]
	check(h.get("fac") == "hullbreakers" and h.get("flagship") == "corsair", "names career: the history row's faction moves and its flagship name stays (%s)" % str(h))
	check(k.P["admirals"]["grax"]["flagships"] == ["corsair", "deathless", "Iron Wake"], "names career: the admiral's flagship list stays as written (%s)" % str(k.P["admirals"]["grax"]["flagships"]))
	var ch: Dictionary = k.P["chronicle"][0]
	check(ch.get("fac") == "eclipse" and ch.get("rival_fac") == "glasswrights" and ch.get("first_lost") == "ithar",
		"names career: the chronicle's factions move and its first loss name stays (%s)" % str(ch))
	check(k.P["live"].get("fac") == "hullbreakers" and k.P["live"].get("first_lost") == "hegemony", "names career: live first_lost stays (%s)" % str(k.P["live"]))
	check(k.P["won_facs"] == ["hullbreakers"] and FileAccess.get_file_as_string(backup) == text, "names career: real faction ids still move and back the file up")
	# Only names look like old ids: nothing to rename, no backup.
	var dir2 := scratch.path_join("names_career_only")
	DirAccess.make_dir_recursive_absolute(dir2)
	var path2 := dir2.path_join("voidsworn_career.json")
	var backup2 := dir2.path_join("voidsworn_career.pre_wave3.json")
	var only: Dictionary = old.duplicate(true)
	only["won_facs"] = ["chorus"]
	only["history"][0]["fac"] = "chorus"
	only["chronicle"][0]["fac"] = "chorus"
	only["chronicle"][0]["rival_fac"] = "chorus"
	only["live"]["fac"] = "chorus"
	var text2 := JSON.stringify(only, " ", false)
	_put(path2, text2)
	var k2 := Career.new()
	k2.persist = true
	k2.save_path = path2
	var notes := []
	SaveRename.faction_career(JSON.parse_string(text2), notes)
	check(notes.is_empty(), "names career only: the rename finds nothing to move (%s)" % str(notes))
	k2.load_profile()
	check(int(k2.P["v"]) == 3 and k2.P["history"][0].get("flagship") == "corsair" and k2.P["admirals"]["grax"]["flagships"] == ["corsair", "deathless", "Iron Wake"]
		and k2.P["chronicle"][0].get("first_lost") == "ithar" and k2.P["live"].get("first_lost") == "hegemony",
		"names career only: loads as version 3 with every name as written")
	check(not FileAccess.file_exists(backup2), "names career only: no pre-Wave-3 backup is written")


# PR 4080 round 3: every key the audit added to SaveRename.TEXT_KEYS keeps a name that looks like an old faction id, while
# the faction id beside it still moves and is the only rename counted. A record under "by" (the rules hand a volley its
# shooter there) is still walked by its own keys, so its faction id moves and its name stays.
func _text_keys_round3() -> void:
	var cases := {"by": "corsair", "prior_flagship": "corsair", "callsign": "ithar", "escaped": ["deathless", "Ilse Varro"],
		"you": "hegemony"}
	for key in cases:
		var tree := {"fac": "voidsworn", key: _j(cases[key])}
		var notes := []
		SaveRename.faction_tree(tree, notes, "round 3")
		check(tree["fac"] == "sunward" and _j(tree[key]) == _j(cases[key]) and notes.size() == 1
			and "1 faction ids renamed" in str(notes[0]),
			"text key %s: the name stays as written and only the faction id beside it moves (%s, %s)" % [key, str(tree), str(notes)])
	var vol := {"by": {"id": "x01", "fac": "corsair", "name": "corsair"}, "fac": "corsair"}
	var vnotes := []
	SaveRename.faction_tree(vol, vnotes, "volley")
	check(vol["fac"] == "hullbreakers" and vol["by"]["fac"] == "hullbreakers" and vol["by"]["name"] == "corsair"
		and vol["by"]["id"] == "x01", "text key by: a unit record under it still moves its faction id and keeps its name (%s)" % str(vol))


# PR 4080 round 3 (Astra 6.3 R2): a won battle leaves wreck credits whose "by" names the ship that sank each wreck
# (campaign.gd finishBattle, RUN.reward.wrecks, shown by the wreck ledger). A current campaign (game ids) whose flagship the
# player renamed "corsair" wins a stub battle in which the flagship makes every kill, saves on the reward stage and comes back
# through Continue: every credit still reads "by": "corsair", nothing is reported renamed and no pre-Wave-3 backup is written.
func _wreck_credits_current() -> void:
	var c := _campaign()
	c.newRun("vex", "hullbreakers")
	var st = Story.new()
	st.C = c
	check(st.rename_flagship("corsair") == "corsair", "wreck credits current: the flagship is renamed corsair")
	st.free()
	c.mapScreen()
	var node: Dictionary = c.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	c.act("enterNode", node["id"])
	check(c.B != null and c.page.get("kind") == "battle", "wreck credits current: the stub battle starts")
	if c.B == null: return
	var flag_unit = null
	for u in c.B["units"]:
		if u["side"] == "player" and u.get("ship") is Dictionary and u["ship"].get("uid") == c.RUN["flagUid"]: flag_unit = u
	check(flag_unit != null and flag_unit["name"] == "corsair", "wreck credits current: the flagship fights as corsair")
	if flag_unit == null: return
	# stub_resolve("win") picks each killer at random; here the flagship sinks every enemy, so every credit names it.
	for u in c.B["units"]:
		if u["side"] == "enemy":
			u["dead"] = true
			u["killCause"] = "blast"
			u["killedBy"] = flag_unit["name"]
	c.B["round"] = 3
	c.B["usage"] = {"kind": {}, "ion": 0, "ram": 0, "fire": {}}
	c.B["over"] = "win"
	c.ACT_c3continue()
	var wrecks = c.RUN["reward"].get("wrecks") if c.RUN.get("reward") is Dictionary else null
	check(wrecks is Array and wrecks.size() >= 2 and wrecks.all(func(w): return w.get("by") == "corsair"),
		"wreck credits current: the win leaves wreck credits made by corsair (%s)" % str(wrecks))
	if not (wrecks is Array) or wrecks.is_empty(): return
	var facs: Array = wrecks.map(func(w): return str(w.get("fac")))
	check(facs.all(func(f): return FactionIds.canon(f) == f and f != ""), "wreck credits current: the wrecks carry game ids (%s)" % str(facs))
	c.saveRun()
	var dir := scratch.path_join("wreck_credits_current")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_campaign.json")
	_put(path, c.save_text())
	var cl := _campaign()
	cl.save_path = path
	cl.persist_load()
	check(cl.last_load_renamed.is_empty(), "wreck credits current: the reload reports no faction migration (%s)" % str(cl.last_load_renamed))
	check(not FileAccess.file_exists(dir.path_join("voidsworn_campaign.pre_wave3.json")), "wreck credits current: no pre-Wave-3 backup is written")
	# Compared on the credits alone: a load also fills run defaults a save made without a load never had (v, verbUsed).
	check(cl.SAVED_RUN is Dictionary and _j(cl.SAVED_RUN["reward"]["wrecks"]) == _j(c.SAVED_RUN["reward"]["wrecks"]),
		"wreck credits current: the wreck credits reload exactly as saved")
	cl.act("continueRun")
	var back = cl.W.get("wrecks")
	check(back is Array and back.size() == wrecks.size() and back.all(func(w): return w.get("by") == "corsair")
		and back.map(func(w): return str(w.get("fac"))) == facs,
		"wreck credits current: after Continue every credit still names corsair and keeps its faction (%s)" % str(back))


# PR 4080 round 3 (Astra 6.3 R2): an old save waiting on salvage (issue_1125/prize: its flagship x01 sank a hegemony picket,
# so the credit reads "by": "Relentless Ember"), with a second credit for a Corsair hull the flagship also sank. Named
# "corsair", the flagship and both credits keep the name, while every real old faction id moves to its game id, the second
# wreck's own "fac": "corsair" included. The renames reported are exactly those of the same save with the fixture's name,
# the backup holds the original bytes, and Continue hands the wreck ledger both credits still naming corsair.
func _wreck_credits_legacy() -> void:
	var base: Dictionary = JSON.parse_string(_text(FIX + "issue_1125/prize.json"))
	var wrecks: Array = base["run"]["reward"]["wrecks"]
	var w1: Dictionary = (wrecks[0] as Dictionary).duplicate(true)
	w1["fac"] = "corsair"
	wrecks.append(w1)
	var named: Dictionary = base.duplicate(true)
	var flag_uid = named["run"]["flagUid"]
	var old_name := str(_ship(named["run"], flag_uid).get("name", ""))
	check(old_name == "Relentless Ember" and wrecks[0].get("by") == old_name and wrecks[0].get("fac") == "hegemony",
		"wreck credits legacy: the fixture's credit names its flagship as the killer of a hegemony hull")
	_ship(named["run"], flag_uid)["name"] = "corsair"
	for w in named["run"]["reward"]["wrecks"]: w["by"] = "corsair"
	var texts := {"base": JSON.stringify(base), "named": JSON.stringify(named)}
	var loads := {}
	for kind in ["base", "named"]:
		var dir := scratch.path_join("wreck_credits_legacy_" + kind)
		DirAccess.make_dir_recursive_absolute(dir)
		var path := dir.path_join("voidsworn_campaign.json")
		_put(path, texts[kind])
		var c := _campaign()
		c.save_path = path
		c.persist_load()
		loads[kind] = c
		check(FileAccess.get_file_as_string(dir.path_join("voidsworn_campaign.pre_wave3.json")) == texts[kind],
			"wreck credits legacy %s: the backup holds the original file byte for byte" % kind)
	var cn: Campaign = loads["named"]
	var r = cn.SAVED_RUN
	check(r is Dictionary and r.get("fac") == "sunward", "wreck credits legacy: the old save loads and its faction moves to the game id")
	if not (r is Dictionary): return
	var ws: Array = r["reward"]["wrecks"]
	check(ws.size() == 2 and ws.all(func(w): return w.get("by") == "corsair") and _ship(r, flag_uid).get("name") == "corsair",
		"wreck credits legacy: the flagship and both credits keep the name corsair (%s)" % str(ws.map(func(w): return w.get("by"))))
	check(ws[0].get("fac") == "meridian" and ws[1].get("fac") == "hullbreakers",
		"wreck credits legacy: each wreck's own faction id moves (%s)" % str(ws.map(func(w): return w.get("fac"))))
	var left := []
	FactionIds.migrate_tree(r, left, "run", SaveRename.TEXT_KEYS)
	FactionIds.migrate_tree(cn.META, left, "meta", SaveRename.TEXT_KEYS)
	check(left.is_empty(), "wreck credits legacy: no bare old faction id is left outside the names (%s)" % str(left))
	check(cn.last_load_renamed == loads["base"].last_load_renamed and not cn.last_load_renamed.is_empty(),
		"wreck credits legacy: the names are not counted as faction renames (%s, base %s)" % [str(cn.last_load_renamed), str(loads["base"].last_load_renamed)])
	var back: Dictionary = cn.clone(r)
	_ship(back, flag_uid)["name"] = old_name
	for w in back["reward"]["wrecks"]: w["by"] = old_name
	check(_j(back) == _j(loads["base"].SAVED_RUN), "wreck credits legacy: apart from the names, the run loads exactly as the save without them")
	cn.act("continueRun")
	var shown = cn.W.get("wrecks")
	check(shown is Array and shown.size() == 2 and shown.all(func(w): return w.get("by") == "corsair"),
		"wreck credits legacy: after Continue the wreck ledger's credits still name corsair (%s)" % str(shown))


static func _tmp_left(dir: String) -> Array:
	return Array(DirAccess.get_files_at(dir)).filter(func(f): return str(f).ends_with(".tmp"))


# The pending backups read through get(), so a build without the field fails these checks instead of stopping the run.
static func _pending_all(o: Object) -> Dictionary:
	var p = o.get("_pre_wave3_backups")
	return p if p is Dictionary else {"missing": {"missing": "_pre_wave3_backups"}}


# The pending backup for the object's current save file, or {}.
static func _pending(o: Object, save := "") -> Dictionary:
	var all := _pending_all(o)
	if all.has("missing"): return all["missing"]
	var e = all.get(SaveRename.pending_key(save if save != "" else str(o.get("save_path"))))
	return e if e is Dictionary else {}


static func _unreadable(path: String) -> bool:
	return FileAccess.file_exists(path) and FileAccess.open(path, FileAccess.READ) == null


# Makes `path` a file this process can see but not open for reading, the case Astra 6.3 R2 found. Windows: a PowerShell child
# holds it open sharing only delete, as another program can. Elsewhere: mode 000. Returns the child's pid, 0 for mode 000, or
# -1 when the state could not be made (as root every file reads); callers then fail a check instead of passing blind.
func _make_unreadable(path: String) -> int:
	if OS.get_name() == "Windows":
		var full := ProjectSettings.globalize_path(path).replace("/", "\\").replace("'", "''")
		var pid := OS.create_process("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command",
			"$h = [IO.File]::Open('%s', 'Open', 'Read', 'Delete'); Start-Sleep -Seconds 60; $h.Close()" % full])
		for i in 300:
			if pid > 0 and _unreadable(path): return pid
			OS.delay_msec(100)
		if pid > 0: OS.kill(pid)
		return -1
	if FileAccess.set_unix_permissions(path, 0) == OK and _unreadable(path): return 0
	FileAccess.set_unix_permissions(path, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	return -1


func _make_readable(path: String, pid: int) -> void:
	if pid == 0: FileAccess.set_unix_permissions(path, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)
	if pid <= 0: return
	OS.kill(pid)
	for i in 300:
		if not _unreadable(path): return
		OS.delay_msec(100)


# PR 4072 round 2 (Astra 6.3 R1): backup_once publishes the whole original or nothing, and never replaces a backup on disk.
func _backup_once_atomic() -> void:
	var dir := scratch.path_join("backup_once")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_campaign.pre_wave3.json")
	var tmp := path + ".tmp"
	var text := "{\"name\": \"Ä ✶ 漢字 é\"}"   # multi-byte UTF-8, so a check that counted characters instead of bytes would fail
	var bytes := text.to_utf8_buffer()
	check(bytes.size() > text.length(), "backup_once: the test text is multi-byte")
	check(not SaveRename.backup_once(path, ""), "backup_once: empty text is refused")
	check(not FileAccess.file_exists(path) and _tmp_left(dir).is_empty(), "backup_once: a refused write leaves no backup and no .tmp")
	check(SaveRename.backup_once(path, text), "backup_once: the first write succeeds")
	check(FileAccess.get_file_as_bytes(path) == bytes, "backup_once: the backup holds the exact UTF-8 bytes")
	check(_tmp_left(dir).is_empty(), "backup_once: no .tmp is left after publishing")
	check(SaveRename.backup_once(path, "a newer save") and FileAccess.get_file_as_bytes(path) == bytes,
		"backup_once: an existing backup counts as written and is never overwritten")
	_put(path, "")
	check(SaveRename.backup_once(path, text) and FileAccess.get_file_as_bytes(path) == bytes,
		"backup_once: an empty file is not a backup and is replaced by the whole original")
	# A real short write needs a full disk, so the byte check it would trip is driven directly on a truncated staged copy.
	_put(tmp, text.left(5))
	check(not SaveRename.staged_matches(tmp, bytes), "backup_once: a short staged copy fails the byte check")
	check(SaveRename.staged_matches(path, bytes), "backup_once: a whole copy passes the byte check")
	DirAccess.remove_absolute(tmp)
	# A folder at the backup path: the rename fails, the .tmp is removed, the folder is left alone.
	var blocked := dir.path_join("blocked.pre_wave3.json")
	DirAccess.make_dir_recursive_absolute(blocked)
	check(not SaveRename.backup_once(blocked, text), "backup_once: a folder at the backup path fails the write")
	check(DirAccess.dir_exists_absolute(blocked) and _tmp_left(dir).is_empty(), "backup_once: a failed rename leaves no .tmp")
	# A folder at the .tmp path: the open fails, nothing is published, and the folder (not ours) is not removed.
	var held := dir.path_join("held.pre_wave3.json")
	DirAccess.make_dir_recursive_absolute(held + ".tmp")
	check(not SaveRename.backup_once(held, text), "backup_once: an unwritable .tmp fails the write")
	check(not FileAccess.file_exists(held) and DirAccess.dir_exists_absolute(held + ".tmp"), "backup_once: a failed open publishes nothing and removes nothing")
	# The pending retry: another save path is never held back; this one clears once the write succeeds.
	var pending := {}
	SaveRename.keep_pending(pending, "user://a.json", {"save": "user://a.json", "bak": dir.path_join("pending.pre_wave3.json"), "text": text})
	SaveRename.keep_pending(pending, "user://a.json", {"save": "user://a.json", "bak": dir.path_join("pending.pre_wave3.json"), "text": "a later load"})
	check(pending.size() == 1 and pending.values()[0].get("text") == text, "backup_once: a second record for the same file keeps the first original")
	check(SaveRename.pending_backup_ready(pending, "user://b.json") and not pending.is_empty(), "backup_once: a pending backup never holds back another save path")
	check(SaveRename.pending_backup_ready(pending, "user://a.json") and pending.is_empty(), "backup_once: the retry writes the backup and clears the pending entry")
	check(FileAccess.get_file_as_bytes(dir.path_join("pending.pre_wave3.json")) == bytes, "backup_once: the retried backup holds the exact bytes")


# Astra 6.3 R1, campaign: the backup path is blocked (a folder sits there) during the first load of an old save. The save
# still loads and migrates; the backup stays pending; every save while it is blocked is refused, so the original file is
# never rotated away. Once the path is free, the next save writes the backup from the original bytes before it saves.
func _campaign_blocked_backup() -> void:
	var name_ := "blocked campaign backup"
	var text := _text(FIX + "issue_1125/boss_1.json")
	var dir := scratch.path_join("blocked_campaign")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_campaign.json")
	var backup := dir.path_join("voidsworn_campaign.pre_wave3.json")
	_put(path, text)
	DirAccess.make_dir_recursive_absolute(backup)
	var c := _campaign()
	c.save_path = path
	c.persist_on = true
	c.persist_load()
	check(c.SAVED_RUN is Dictionary and c.SAVED_RUN.has("hunter") and _old_left(c.SAVED_RUN, OLD_KEYS).is_empty(), name_ + ": the old save still loads and migrates")
	check(not c.last_load_renamed.is_empty() and _pending(c).get("text") == text, name_ + ": the backup is kept pending with the original text")
	for i in 2:
		c.persist_save()
		check(not c.last_save_ok, name_ + ": save %d is refused while the backup is blocked" % (i + 1))
	check(c.toasts.any(func(t): return str(t).contains("could not save")), name_ + ": the player is told the game was not saved")
	# The battle round writer rotates the same file, so it is refused too.
	c.RUN = c.clone(c.SAVED_RUN)
	c.RUN["curNode"] = "blocked"
	c.B = {}
	check(not c.save_battle_round({"round": 1, "fp": "fp", "size": 1, "bytes": PackedByteArray([1])}) and c._writer == null,
		name_ + ": a battle round save is refused too")
	c.B = null
	c.RUN = null
	check(FileAccess.get_file_as_string(path) == text, name_ + ": the original save is untouched")
	check(not FileAccess.file_exists(path + ".bak"), name_ + ": nothing was rotated into .bak")
	check(_tmp_left(dir).is_empty(), name_ + ": no .tmp is left while blocked")
	DirAccess.remove_absolute(backup)
	c.persist_save()
	check(c.last_save_ok and _pending(c).is_empty(), name_ + ": the first save after the path is free writes the backup and saves")
	c.UID += 1   # the second save must differ from the first, or the .bak rotation is skipped and the case passes by accident
	c.persist_save()
	check(c.last_save_ok, name_ + ": the second save succeeds")
	check(FileAccess.get_file_as_bytes(backup) == text.to_utf8_buffer(), name_ + ": the backup holds the exact original bytes")
	var bak := FileAccess.get_file_as_string(path + ".bak")
	check(bak != text and not bak.contains("\"nemAssign\""), name_ + ": .bak holds a migrated save, so the backup is the only copy of the original")
	check(_tmp_left(dir).is_empty(), name_ + ": no .tmp is left")
	var c2 := _campaign()
	c2.save_path = path
	c2.persist_load()
	check(c2.SAVED_RUN is Dictionary and c2.last_load_renamed.is_empty() and _pending(c2).is_empty(), name_ + ": the migrated save reloads with nothing renamed")


# Astra 6.3 R1, career: the same case for the career profile.
func _career_blocked_backup() -> void:
	var name_ := "blocked career backup"
	var dir := scratch.path_join("blocked_career")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_career.json")
	var backup := dir.path_join("voidsworn_career.pre_wave3.json")
	var old := Career.default_profile()
	old["v"] = 1
	old["medals"] = {"nemesis_slain": {"count": 2, "first": 1795057381, "note": ""}}
	var text := JSON.stringify(old, " ")
	_put(path, text)
	DirAccess.make_dir_recursive_absolute(backup)
	var k := Career.new()
	k.persist = true
	k.save_path = path
	k.load_profile()
	check(int(k.P["v"]) == 3 and k.P["medals"].has("hunter_slain") and not k.P["medals"].has("nemesis_slain"), name_ + ": the old profile still loads and migrates")
	check(_pending(k).get("text") == text, name_ + ": the backup is kept pending with the original text")
	for i in 2:
		k.P["totals"]["runs"] = i + 1
		k.save_profile()
	check(FileAccess.get_file_as_string(path) == text, name_ + ": two saves while blocked leave the original profile untouched")
	check(not FileAccess.file_exists(path + ".bak"), name_ + ": nothing was rotated into .bak")
	check(_tmp_left(dir).is_empty(), name_ + ": no .tmp is left while blocked")
	DirAccess.remove_absolute(backup)
	k.P["totals"]["runs"] = 3
	k.save_profile()
	check(_pending(k).is_empty() and FileAccess.get_file_as_bytes(backup) == text.to_utf8_buffer(),
		name_ + ": the first save after the path is free writes the backup from the exact original bytes")
	k.P["totals"]["runs"] = 4
	k.save_profile()
	check(FileAccess.get_file_as_bytes(backup) == text.to_utf8_buffer(), name_ + ": the backup still holds the exact original bytes")
	var saved = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(saved is Dictionary and int(saved["totals"]["runs"]) == 4 and saved["medals"].has("hunter_slain"), name_ + ": the migrated profile is saved")
	var bak = JSON.parse_string(FileAccess.get_file_as_string(path + ".bak"))
	check(bak is Dictionary and int(bak["totals"]["runs"]) == 3, name_ + ": .bak holds a migrated profile, so the backup is the only copy of the original")
	check(_tmp_left(dir).is_empty(), name_ + ": no .tmp is left")
	var k2 := Career.new()
	k2.persist = true
	k2.save_path = path
	k2.load_profile()
	check(_pending(k2).is_empty() and int(k2.P["totals"]["runs"]) == 4, name_ + ": the migrated profile reloads with nothing pending")


# PR 4072 round 3 (Astra 6.3 R2): backup_state names the five cases, and backup_once never writes over a backup it cannot
# read. A file that exists but will not open for reading used to count as no backup, so the rename replaced it.
func _backup_state_classes() -> void:
	var dir := scratch.path_join("backup_state")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_campaign.pre_wave3.json")
	check(SaveRename.backup_state(path) == "missing", "backup_state: no file is missing")
	_put(path, "")
	check(SaveRename.backup_state(path) == "empty", "backup_state: a zero-byte file is empty")
	_put(path, "the kept backup")
	check(SaveRename.backup_state(path) == "present", "backup_state: a readable file with bytes is present")
	var folder := dir.path_join("folder.pre_wave3.json")
	DirAccess.make_dir_recursive_absolute(folder)
	check(SaveRename.backup_state(folder) == "blocked" and SaveRename.backup_state("") == "blocked", "backup_state: a folder, or no path, is blocked")
	var key := SaveRename.pending_key("user://saves/../voidsworn_campaign.json")
	check(key == SaveRename.pending_key(ProjectSettings.globalize_path("user://voidsworn_campaign.json")) and not key.contains(".."),
		"pending_key: user:// and its absolute form, with .. folded, name the same file (%s)" % key)
	var pid := _make_unreadable(path)
	check(pid >= 0, "backup_state: the test could make a file that exists but cannot be read (as root on Linux every file reads)")
	if pid >= 0:
		check(SaveRename.backup_state(path) == "unreadable" and not SaveRename.has_backup(path), "backup_state: a file that will not open is unreadable")
		check(not SaveRename.backup_once(path, "a newer original"), "backup_once: an unreadable backup is refused, not replaced")
		check(_tmp_left(dir).is_empty(), "backup_once: a refused unreadable backup leaves no .tmp")
		var pending := {}
		SaveRename.keep_pending(pending, "user://unreadable.json", {"save": "user://unreadable.json", "bak": path, "text": "a newer original"})
		check(not SaveRename.pending_backup_ready(pending, "user://unreadable.json") and pending.size() == 1,
			"backup_once: a save waiting on an unreadable backup is refused and the entry kept")
		_make_readable(path, pid)
	check(FileAccess.get_file_as_string(path) == "the kept backup", "backup_once: the unreadable backup was never written over")


# Astra 6.3 R2, campaign: a reload that cannot read the save (gone, or held open by another program) keeps the pending
# backup, so the saves after it are still refused and the original file stays until its backup is written.
func _campaign_failed_reload() -> void:
	var name_ := "failed campaign reload"
	var text := _text(FIX + "issue_1125/boss_1.json")
	var dir := scratch.path_join("failed_reload_campaign")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_campaign.json")
	var backup := dir.path_join("voidsworn_campaign.pre_wave3.json")
	_put(path, text)
	DirAccess.make_dir_recursive_absolute(backup)
	var c := _campaign()
	c.save_path = path
	c.persist_on = true
	c.persist_load()
	check(_pending(c).get("text") == text, name_ + ": the first load keeps the backup pending")
	DirAccess.rename_absolute(path, path + ".away")
	c.persist_load()
	DirAccess.rename_absolute(path + ".away", path)
	check(c.SAVED_RUN == null and _pending(c).get("text") == text, name_ + ": a reload that finds no save keeps the pending backup")
	var pid := _make_unreadable(path)
	check(pid >= 0, name_ + ": the test could make the save unreadable for the reload")
	if pid >= 0:
		c.persist_load()
		_make_readable(path, pid)
		check(_pending(c).get("text") == text, name_ + ": a reload that cannot read the save keeps the pending backup")
	for i in 2:
		c.UID += 1
		c.last_save_ok = true   # so a save that never reached the writer cannot pass as refused
		c.persist_save()
		check(not c.last_save_ok, name_ + ": save %d after the failed reload is refused while the backup is blocked" % (i + 1))
	check(FileAccess.get_file_as_string(path) == text and not FileAccess.file_exists(path + ".bak"), name_ + ": the original save is untouched and nothing rotated")
	DirAccess.remove_absolute(backup)
	c.persist_save()
	check(c.last_save_ok and _pending_all(c).is_empty(), name_ + ": the first save after the path is free writes the backup and saves")
	check(FileAccess.get_file_as_bytes(backup) == text.to_utf8_buffer(), name_ + ": the backup holds the exact original bytes")


# Astra 6.3 R2, campaign: loading two old saves whose backups are both blocked, on one instance, keeps both pending. Freeing
# one backup lets only that file save; the other stays refused with its original on disk.
func _campaign_two_pending() -> void:
	var name_ := "two blocked campaign saves"
	var files := {}
	for key in ["a", "b"]:
		var dir := scratch.path_join("two_pending_" + key)
		DirAccess.make_dir_recursive_absolute(dir)
		var text := _text(FIX + ("issue_1125/boss_1.json" if key == "a" else "issue_1125/boss_3.json"))
		var path := dir.path_join("voidsworn_campaign.json")
		var backup := dir.path_join("voidsworn_campaign.pre_wave3.json")
		_put(path, text)
		DirAccess.make_dir_recursive_absolute(backup)
		files[key] = {"path": path, "backup": backup, "text": text}
	check(files["a"]["text"] != files["b"]["text"], name_ + ": the two saves differ")
	var c := _campaign()
	c.persist_on = true
	for key in ["a", "b"]:
		c.save_path = files[key]["path"]
		c.persist_load()
	check(_pending_all(c).size() == 2, name_ + ": both backups are pending (%d)" % _pending_all(c).size())
	for key in ["a", "b"]:
		check(_pending(c, files[key]["path"]).get("text") == files[key]["text"], name_ + ": file %s keeps its own original" % key)
	c.save_path = files["a"]["path"]
	c.last_save_ok = true
	c.persist_save()
	check(not c.last_save_ok and FileAccess.get_file_as_string(files["a"]["path"]) == files["a"]["text"], name_ + ": the first file is still refused")
	DirAccess.remove_absolute(files["a"]["backup"])
	c.persist_save()
	check(c.last_save_ok and FileAccess.get_file_as_bytes(files["a"]["backup"]) == files["a"]["text"].to_utf8_buffer(),
		name_ + ": freeing the first backup writes its exact original and saves")
	check(_pending_all(c).size() == 1 and _pending(c, files["b"]["path"]).get("text") == files["b"]["text"], name_ + ": the second stays pending")
	c.save_path = files["b"]["path"]
	c.last_save_ok = true
	c.persist_save()
	check(not c.last_save_ok and FileAccess.get_file_as_string(files["b"]["path"]) == files["b"]["text"], name_ + ": the second file is still refused and untouched")


# Astra 6.3 R2, career: a reload of a damaged profile keeps the pending original (by then the only copy), and a second old
# profile loaded on the same instance keeps its own entry.
func _career_failed_reload() -> void:
	var name_ := "failed career reload"
	var dir := scratch.path_join("failed_reload_career")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("voidsworn_career.json")
	var backup := dir.path_join("voidsworn_career.pre_wave3.json")
	var other := dir.path_join("other_career.json")
	var texts := []
	for runs in [5, 7]:
		var old := Career.default_profile()
		old["v"] = 1
		old["totals"]["runs"] = runs
		old["medals"] = {"nemesis_slain": {"count": 1, "first": 1795057381, "note": ""}}
		texts.append(JSON.stringify(old, " "))
	_put(path, texts[0])
	_put(other, texts[1])
	DirAccess.make_dir_recursive_absolute(backup)
	DirAccess.make_dir_recursive_absolute(dir.path_join("other_career.pre_wave3.json"))
	var k := Career.new()
	k.persist = true
	k.save_path = path
	k.load_profile()
	check(_pending(k).get("text") == texts[0], name_ + ": the first load keeps the backup pending")
	_put(path, "{ damaged")
	k.load_profile()
	check(_pending(k).get("text") == texts[0], name_ + ": a reload of a damaged profile keeps the pending original")
	k.save_path = other
	k.load_profile()
	check(_pending_all(k).size() == 2 and _pending(k, other).get("text") == texts[1] and _pending(k, path).get("text") == texts[0],
		name_ + ": a second old profile on the same instance keeps both pending (%d)" % _pending_all(k).size())
	k.save_path = path
	for i in 2:
		k.P["totals"]["runs"] = 10 + i
		k.save_profile()
	check(FileAccess.get_file_as_string(path) == "{ damaged" and not FileAccess.file_exists(path + ".bak"),
		name_ + ": saves after the failed reload write nothing while the backup is blocked")
	DirAccess.remove_absolute(backup)
	k.save_profile()
	check(FileAccess.get_file_as_bytes(backup) == texts[0].to_utf8_buffer(), name_ + ": the backup holds the exact original, kept through the failed reload")
	check(_pending_all(k).size() == 1 and _pending(k, other).get("text") == texts[1], name_ + ": the other profile stays pending")
	check(FileAccess.get_file_as_string(other) == texts[1], name_ + ": the other profile is untouched")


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

	# R590: a version 2 state (Sub-PR 3.1) names factions by the old ids. Renamed, it matches the new build's state.
	root.erase("battle")
	root["campaign"] = want.duplicate(true)
	var old_cs: Dictionary = _to_old(want)
	check(not _old_facs(old_cs).is_empty(), "bridge v2: the old-build state names factions by the old ids")
	var meta2 := {"faction": FactionIds.stem(str(env["meta"].get("faction", "sunward")))}
	var fnotes: Array = TextPlaytest._wave3_factions(old_cs, meta2)
	check(not fnotes.is_empty() and old_cs == want, "bridge v2: renamed, the state matches the new build's")
	check(meta2["faction"] == FactionIds.canon(meta2["faction"]) and not FactionIds.is_legacy(meta2["faction"]), "bridge v2: the meta faction is a game id")
	root["campaign"] = _to_old(want)
	root["v"] = 2
	env["version"] = 2
	env["meta"]["version"] = 2
	if env["meta"].has("faction"): env["meta"]["faction"] = FactionIds.stem(str(env["meta"]["faction"]))
	_pack(env, root)
	_put(state, JSON.stringify(env))
	var shown2 := _cli(["show", "--state", state])
	check(shown2["code"] == 0 and not str(shown2["text"]).contains("SCRIPT ERROR"), "bridge v2: a version 2 state with no battle loads (%s)" % str(shown2["text"]).left(300))
	root["battle"] = {"B": {}}
	_pack(env, root)
	_put(state, JSON.stringify(env))
	var refused2 := _cli(["show", "--state", state])
	check(refused2["code"] != 0 and str(refused2["text"]).contains(TextPlaytest.OLD_BATTLE_STATE),
		"bridge v2: a version 2 state in a battle is refused with one plain line (%s)" % str(refused2["text"]).left(300))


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


# Issue 5071: a decided-outcome battle snapshot from before Wave 3 migrates B.cfg (legacy nemesis and old faction stems)
# and B.units faction stems, while malformed decided-outcome snapshots are rejected cleanly back to the checkpoint.
func _decided_outcome_migration_and_guards() -> void:
	var c := _campaign()
	c.rng.rnd_seed(5071)
	c.newRun("vex", "sunward")
	c.RUN["hunterAssign"] = ["meridian", "hullbreakers", "glasswrights"]
	var h: Dictionary = c.newHunter("meridian")
	c.RUN["hunter"] = h
	c.RUN["hunters"] = {"meridian": h}
	c.mapScreen()
	var node: Dictionary = c.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	c.RUN["pos"] = node["id"]
	c.RUN["curNode"] = node["id"]
	c.saveRun()
	c.battleScreen({"kind": "battle", "fac": "meridian", "col": 0, "node": node["id"], "hunter": c.hunterBattleCfg()})
	for u in c.B["units"]:
		if u["side"] == "enemy":
			u["dead"] = true
			u["killCause"] = "blast"
	c.B["round"] = 3
	c.B["usage"] = {"kind": {}, "ion": 0, "ram": 0, "fire": {}}
	c.B["over"] = "win"
	c.B["campaign"] = true
	var hcfg = c.B["cfg"]["hunter"]
	c.B["cfg"].erase("hunter")
	hcfg["fac"] = "hegemony"
	c.B["cfg"]["nemesis"] = hcfg
	c.B["cfg"]["fac"] = "hegemony"
	for u in c.B["units"]:
		if u["side"] == "enemy": u["fac"] = "hegemony"
	var packed := BattleSnap.pack({"B": c.B, "run": c.RUN})
	check(not packed.has("error"), "decided outcome legacy: snapshot packs cleanly")
	if packed.has("error"): return
	var save_dict: Dictionary = JSON.parse_string(c.save_text())
	save_dict["battle"] = {"campaignRng": c.rng.rng_s, "node": node["id"], "t0": Campaign._id_text(c.RUN.get("t0")),
		"round": 1, "fp": "pre_wave3", "size": packed["size"], "data": Marshalls.raw_to_base64(packed["bytes"]), "outcome": "win"}
	var c_peek := _campaign()
	c_peek.load_save_text(JSON.stringify(save_dict))
	var unpacked_legacy: Dictionary = c_peek._unpack_outcome(c_peek.saved_battle)
	check(not unpacked_legacy.has("error"), "decided outcome legacy: _unpack_outcome succeeds on pre-Wave-3 snapshot")
	if not unpacked_legacy.has("error"):
		var ub: Dictionary = unpacked_legacy["B"]
		var ucfg: Dictionary = ub["cfg"]
		check(ucfg.get("fac") == "meridian" and ucfg.has("hunter") and not ucfg.has("nemesis")
			and ucfg["hunter"].get("fac") == "meridian",
			"decided outcome legacy: _unpack_outcome migrates B.cfg fac and legacy nemesis key")
		var enemy_units: Array = ub["units"].filter(func(u): return u.get("side") == "enemy")
		check(not enemy_units.is_empty() and enemy_units.all(func(u): return u.get("fac") == "meridian"),
			"decided outcome legacy: _unpack_outcome migrates B.units faction stems")
	var c2 := _campaign()
	c2.load_save_text(JSON.stringify(save_dict))
	c2.titleScreen()
	c2.act("continueRun")
	var rcfg = c2.W.get("rewardCfg")
	check(c2.RUN is Dictionary and int(c2.RUN["hunter"].get("beaten", 0)) == 1,
		"decided outcome legacy: cfg.nemesis migrates to cfg.hunter and settles the Hunter fight")
	check(rcfg is Dictionary and rcfg.get("fac") == "meridian" and rcfg.has("hunter") and not rcfg.has("nemesis"),
		"decided outcome legacy: B.cfg migrates old faction stems and legacy nemesis key")
	var wrecks: Array = c2.W.get("wrecks", [])
	check(wrecks.all(func(w): return w.get("fac") == "meridian"),
		"decided outcome legacy: any surviving wrecks carry migrated faction ids (%s)" % str(wrecks.map(func(w): return w.get("fac"))))

	var bad_cases := [
		["non-dict unit", func(b, _r): b["units"] = [123]],
		["bad unit ship", func(b, _r): b["units"] = [{"side": "player", "ship": "not_a_dict"}]],
		["missing cfg.kind", func(b, _r): b["cfg"].erase("kind")],
		["bad B.round", func(b, _r): b["round"] = "bad"],
		["unplayable run", func(_b, r): r["fleet"] = []],
	]
	for item in bad_cases:
		var label: String = item[0]
		var mut: Callable = item[1]
		var cb := _campaign()
		cb.rng.rnd_seed(5072)
		cb.newRun("vex", "sunward")
		cb.mapScreen()
		var st: Dictionary = cb.RUN["map"]["cols"][0][0]
		cb.RUN["pos"] = st["id"]
		cb.RUN["curNode"] = st["id"]
		cb.saveRun()
		cb.battleScreen({"kind": "battle", "fac": "meridian", "col": 0, "node": st["id"]})
		cb.B["round"] = 2
		cb.B["over"] = "win"
		mut.call(cb.B, cb.RUN)
		var bp := BattleSnap.pack({"B": cb.B, "run": cb.RUN})
		check(not bp.has("error"), "decided outcome malformed (%s): fixture packs" % label)
		if bp.has("error"): continue
		var sd: Dictionary = JSON.parse_string(cb.save_text())
		sd["battle"] = {"campaignRng": cb.rng.rng_s, "node": st["id"], "t0": Campaign._id_text(cb.RUN.get("t0")),
			"round": 1, "fp": "older", "size": bp["size"], "data": Marshalls.raw_to_base64(bp["bytes"]), "outcome": "win"}
		var r := _campaign()
		r.load_save_text(JSON.stringify(sd))
		var unpacked := r._unpack_outcome(r.saved_battle)
		check(unpacked.has("error"), "decided outcome malformed (%s): _unpack_outcome rejects it" % label)
		r.titleScreen()
		r.act("continueRun")
		check(r.saved_battle == null and r.RUN is Dictionary and int(r.RUN["stats"].get("battles", 0)) == 0,
			"decided outcome malformed (%s): Continue falls back cleanly to SAVED_RUN" % label)
