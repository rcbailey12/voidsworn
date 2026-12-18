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
	_backup_once_atomic()
	_campaign_blocked_backup()
	_career_blocked_backup()
	_backup_state_classes()
	_campaign_failed_reload()
	_campaign_two_pending()
	_career_failed_reload()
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
	check(int(k.P["v"]) == 2 and k.P["medals"].has("hunter_slain") and not k.P["medals"].has("nemesis_slain"), name_ + ": the old profile still loads and migrates")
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
