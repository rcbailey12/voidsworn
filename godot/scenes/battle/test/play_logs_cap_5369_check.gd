extends SceneTree
# Issue 5369: verify battle play-log retention cap (MAX_PLAY_LOGS = 50),
# strict timestamped filename validation, tel_battle* preservation, and same-second write protection.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Battle := preload("res://scenes/battle/battle.gd")

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "play_logs_cap_5369_check")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)


func _touch(dir_path: String, fname: String) -> void:
	var f := FileAccess.open(dir_path.path_join(fname), FileAccess.WRITE)
	if f != null:
		f.store_string("{}")
		f.close()


func _list_files(dir_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	var d := DirAccess.open(dir_path)
	if d == null:
		return out
	d.include_hidden = false
	d.include_navigational = false
	if d.list_dir_begin() != OK:
		return out
	var fn := d.get_next()
	while fn != "":
		if not d.current_is_dir():
			out.append(fn)
		fn = d.get_next()
	d.list_dir_end()
	out.sort()
	return out


func _rm_tree(dir_path: String) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.include_hidden = false
	d.include_navigational = false
	if d.list_dir_begin() == OK:
		var fn := d.get_next()
		while fn != "":
			if d.current_is_dir():
				_rm_tree(dir_path.path_join(fn))
				d.remove(fn)
			else:
				d.remove(fn)
			fn = d.get_next()
		d.list_dir_end()
	DirAccess.remove_absolute(dir_path)


func _run() -> void:
	_check(Battle.MAX_PLAY_LOGS == 50, "MAX_PLAY_LOGS is 50 (got %d)" % Battle.MAX_PLAY_LOGS)

	# 1. Strict timestamped play-log filename validation.
	_check(Battle._play_log_stamp("battle_2027-01-01T12-34-56.json") == "2027-01-01T12-34-56",
		"valid ISO battle play-log timestamp accepted")
	_check(Battle._play_log_stamp("battle_2027-01-01T12-34-56_2.json") == "2027-01-01T12-34-56",
		"valid same-second suffixed battle play-log accepted")
	for bad in [
		"tel_battle.json",
		"tel_battle_2027-01-01T12-34-56.json",
		"battle_notes.json",
		"battle_2027-01-01T12-34-56.txt",
		"battle_2027-01-01T12-34-56_abc.json",
		"battle_2027-01-01_12-34-56.json",
		"other.json",
	]:
		_check(Battle._play_log_stamp(bad) == "", "non-play-log filename rejected: %s" % bad)

	var base_dir := OS.get_temp_dir().path_join("vs_play_logs_5369_%d" % OS.get_process_id())
	_rm_tree(base_dir)
	DirAccess.make_dir_recursive_absolute(base_dir)

	# 2. Prune 60 distinct timestamped logs -> keep 50 newest, preserve tel_battle* & unrelated files/dirs.
	var d1 := base_dir.path_join("cap50")
	DirAccess.make_dir_recursive_absolute(d1)
	DirAccess.make_dir_recursive_absolute(d1.path_join("battle_2026-01-01T00-00-00.json"))
	for i in 60:
		_touch(d1, "battle_2027-01-01T00-%02d-00.json" % i)
	var keep_misc := [
		"tel_battle.json",
		"tel_battle_2026-01-01T00-00-00.json",
		"battle_custom_keep.json",
		"notes.txt",
	]
	for k in keep_misc:
		_touch(d1, k)
	var newest := "battle_2027-01-01T00-59-00.json"
	var removed := Battle._prune_play_logs(d1, Battle.MAX_PLAY_LOGS, newest)
	var remaining := _list_files(d1)
	var remaining_logs := 0
	for fn in remaining:
		if Battle._play_log_stamp(fn) != "":
			remaining_logs += 1
	_check(removed == 10 and remaining_logs == 50,
		"pruned 10 oldest of 60 logs leaving 50 newest (removed=%d remaining=%d)" % [removed, remaining_logs])
	_check(not FileAccess.file_exists(d1.path_join("battle_2027-01-01T00-00-00.json"))
		and not FileAccess.file_exists(d1.path_join("battle_2027-01-01T00-09-00.json")),
		"oldest 10 logs removed")
	_check(FileAccess.file_exists(d1.path_join("battle_2027-01-01T00-10-00.json"))
		and FileAccess.file_exists(d1.path_join(newest)),
		"newest 50 logs retained including just-written log")
	for k in keep_misc:
		_check(FileAccess.file_exists(d1.path_join(k)), "non-play-log preserved: %s" % k)
	_check(DirAccess.dir_exists_absolute(d1.path_join("battle_2026-01-01T00-00-00.json")),
		"subdirectory with battle_*.json name untouched")

	# 3. Same-second write protection and explicit keep_name protection.
	var d2 := base_dir.path_join("same_sec")
	DirAccess.make_dir_recursive_absolute(d2)
	_touch(d2, "battle_2027-01-01T01-00-00.json")
	_touch(d2, "battle_2027-01-01T01-00-01.json")
	_touch(d2, "battle_2027-01-01T01-00-02.json")
	_touch(d2, "battle_2027-01-01T01-00-02_1.json")
	_touch(d2, "battle_2027-01-01T01-00-02_2.json")
	var rem2 := Battle._prune_play_logs(d2, 2, "battle_2027-01-01T01-00-02_2.json")
	_check(rem2 == 2
		and not FileAccess.file_exists(d2.path_join("battle_2027-01-01T01-00-00.json"))
		and not FileAccess.file_exists(d2.path_join("battle_2027-01-01T01-00-01.json"))
		and FileAccess.file_exists(d2.path_join("battle_2027-01-01T01-00-02.json"))
		and FileAccess.file_exists(d2.path_join("battle_2027-01-01T01-00-02_1.json"))
		and FileAccess.file_exists(d2.path_join("battle_2027-01-01T01-00-02_2.json")),
		"older logs pruned while all same-second writes matching the just-written log stay intact (rem=%d)" % rem2)

	# 4. At or below cap -> zero deletions.
	var rem3 := Battle._prune_play_logs(d1, Battle.MAX_PLAY_LOGS, newest)
	_check(rem3 == 0, "second prune at cap removes 0 files (got %d)" % rem3)

	_rm_tree(base_dir)
	print("play_logs_cap_5369_check: %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
