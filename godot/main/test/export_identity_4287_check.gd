extends SceneTree
# Issue 4287 (audit PR 4A). What the Windows package is called, what it leaves out, and what a playtest leaves behind:
#   1. the EXE carries the game's name, version and icon, and the icon files match the crest art they are drawn from;
#   2. the unused portrait alternates and dev-only scripts stay out of the package, and nothing in it asks for them;
#   3. an F9 note keeps a copy of this run's engine log beside it;
#   4. a session that did not close cleanly is named in the next session's log;
#   5. the package check asks for every HUD icon, H5 frame, portrait and font the game has.
# Run: godot --headless --path godot --script res://main/test/export_identity_4287_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const GRAPH := preload("res://main/ship_export_graph.gd")
const REACH := preload("res://tools/ci/test/runtime_imports_check.gd")   # its file walk, comment stripper and packed job roots
const BAKE := preload("res://main/icon/bake_app_icon.gd")
const Main := preload("res://main/main.gd")
const PlaytestNotes := preload("res://ui/playtest_notes.gd")
const Portraits := preload("res://portraits/portraits.gd")
const OrdersKit := preload("res://ui/theme/orders_kit.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")

const ALTS := "res://portraits/alts"
const PORTRAIT_INDEX := "res://portraits/index.json"
# Dev-only scripts. The first three are left out of the package. PC jobs start the other two from inside the .pck
# (REACH.PACK_JOB_ROOTS), so they stay packed, and still no other packed file may use them.
const LEFT_OUT := ["res://tools/ci/fx_pictures.gd", "res://tools/ci/vertex_probe.gd", "res://main/icon/bake_app_icon.gd"]
const PACKED_FOR_JOBS := ["res://tools/ci/check_guard.gd", "res://ui/campaign/shipyard_r6_shots.gd"]


# The real Main with nothing launched, so only its start and its close run. windowed stands in for the player's window:
# without it this is the plain headless run it looks like, which must not touch the session mark.
class TestMain extends Main:
	var windowed := true

	func _has_window() -> bool:
		return windowed or super()

	func _finish_launch(_prefetch := false) -> void:
		pass

	func _wait_for_first_draw() -> bool:
		return false


class LogLines extends Logger:
	var _lock := Mutex.new()
	var _lines := PackedStringArray()

	func _log_message(message: String, _error: bool) -> void:
		_lock.lock()
		_lines.append(message)
		_lock.unlock()

	func take(part: String) -> PackedStringArray:
		_lock.lock()
		var out := PackedStringArray()
		for line in _lines:
			if line.contains(part):
				out.append(line)
		_lines.clear()
		_lock.unlock()
		return out


# Stands in for the engine's own log file: every printed line goes into the file while on is true.
class FileTee extends Logger:
	var file: FileAccess
	var on := true

	func _log_message(message: String, _error: bool) -> void:
		if on:
			file.store_string(message)
			file.flush()


var failures := 0
var _log := LogLines.new()
var _work := ""


func _init() -> void:
	GUARD.arm(self, "export_identity_4287_check")
	if OS.get_cmdline_user_args().has("--note-child"):
		_note_child.call_deferred()
	elif OS.get_cmdline_args().has("crash-child"):   # an engine argument: a user one would make this a job run
		_crash_child.call_deferred()
	else:
		_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print("  ok: " if ok else "FAIL: ", what)
	if not ok:
		failures += 1


func _run() -> void:
	if not ProjectSettings.globalize_path("user://").replace("\\", "/").contains("/godot_checks/xdg/"):
		printerr("FAIL: refusing to write a session mark or notes outside the game check sandbox")
		quit(1)
		return
	_work = ProjectSettings.globalize_path("user://export_identity_4287_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(_work)
	OS.add_logger(_log)
	var preset := ConfigFile.new()
	check(preset.load("res://export_presets.cfg") == OK, "export_presets.cfg loads")
	_check_identity(preset)
	_check_excludes(preset)
	_check_gate_lists()
	await _check_note_logs()
	_check_real_engine_logs()
	await _check_session_mark()
	_check_real_headless_run()
	_check_real_crash_logs()
	await _check_real_quit()


# ---------------------------------------------------------------- 1. the EXE's name, version and icon

func _check_identity(preset: ConfigFile) -> void:
	var opt := func(key: String) -> Variant: return preset.get_value("preset.0.options", "application/" + key, null)
	var version := str(ProjectSettings.get_setting("application/config/version"))
	check(opt.call("modify_resources") == true, "the export writes the EXE's own details")
	check(opt.call("product_name") == ProjectSettings.get_setting("application/config/name") and str(opt.call("file_description")) != "",
			"the EXE is named after the game (%s)" % opt.call("product_name"))
	for key in ["file_version", "product_version"]:
		check(str(opt.call(key)).begins_with(version + "."), "%s %s is the game's version %s" % [key, opt.call(key), version])
	check(opt.call("icon") == ProjectSettings.get_setting("application/config/windows_native_icon"), "the EXE and the running window use one icon file")
	var sizes := _ico_sizes(FileAccess.get_file_as_bytes(str(opt.call("icon"))))
	check(sizes == BAKE.SIZES, "the .ico holds readable pictures at %s (found %s)" % [str(BAKE.SIZES), str(sizes)])
	check(_ico_sizes("not an icon at all".to_utf8_buffer()).is_empty(), "a file that is not an icon reads as no pictures")
	var icon := _png(str(ProjectSettings.get_setting("application/config/icon")))
	check(icon != null and icon.get_size() == Vector2i(256, 256), "config/icon is a 256 px picture")
	var splash := _png(str(ProjectSettings.get_setting("application/boot_splash/image")))
	check(splash != null and splash.get_width() == BAKE.SPLASH, "the boot splash is a %d px picture" % BAKE.SPLASH)
	check(BAKE.crest_rays().size() == BAKE.RAY_COUNT, "the crest still has the %d rays the mark is drawn from" % BAKE.RAY_COUNT)
	var off := _difference(icon, BAKE.raster(BAKE.icon_svg(256), 256))
	check(off < 0.01, "the icon matches the crest art it is baked from (average difference %.4f); else run bake_app_icon.gd again" % off)


static func _png(path: String) -> Image:
	var im := Image.new()
	return im if im.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) == OK else null


# The width of each picture in an .ico whose data is where its table says and is that size.
static func _ico_sizes(b: PackedByteArray) -> Array:
	var out := []
	if b.size() < 6 or b.decode_u16(0) != 0 or b.decode_u16(2) != 1:
		return out
	for i in b.decode_u16(4):
		var row := 6 + 16 * i
		if row + 16 > b.size():
			return []
		var px := b[row] if b[row] > 0 else 256
		var size := b.decode_u32(row + 8)
		var at := b.decode_u32(row + 12)
		if size < 40 or at + size > b.size():
			return []
		if px == 256:
			var im := Image.new()
			if im.load_png_from_buffer(b.slice(at, at + size)) != OK or im.get_width() != px:
				return []
		elif b.decode_u32(at) != 40 or b.decode_s32(at + 4) != px or b.decode_s32(at + 8) != px * 2 or b.decode_u16(at + 14) != 32:
			return []
		out.append(px)
	return out


static func _difference(a: Image, b: Image) -> float:
	if a == null or b == null or a.get_size() != b.get_size():
		return 1.0
	a.convert(Image.FORMAT_RGBA8)
	b.convert(Image.FORMAT_RGBA8)
	var x := a.get_data()
	var y := b.get_data()
	var sum := 0
	for i in x.size():
		sum += absi(x[i] - y[i])
	return float(sum) / float(x.size()) / 255.0


# ---------------------------------------------------------------- 2. what the package leaves out

func _check_excludes(preset: ConfigFile) -> void:
	var patterns := str(preset.get_value("preset.0", "exclude_filter", "")).split(",", false)
	var alts := []
	for f in DirAccess.get_files_at(ALTS):
		if not f.ends_with(".import"):
			alts.append(ALTS.path_join(f))
	var packed_alts := alts.filter(func(p: String) -> bool: return not GRAPH.excluded(p, patterns))
	check(alts.size() > 0 and packed_alts.is_empty(), "all %d portrait alternates stay out of the package %s" % [alts.size(), str(packed_alts)])
	for p in LEFT_OUT:
		check(FileAccess.file_exists(p) and GRAPH.excluded(p, patterns), "%s stays out of the package" % p.get_file())
	for p in PACKED_FOR_JOBS:
		check(REACH.PACK_JOB_ROOTS.has(p) and not GRAPH.excluded(p, patterns), "%s stays packed: a PC job starts it from the .pck" % p.get_file())
	var files := {}
	REACH._walk_repo_files("res://", files)
	var found := _wrong_references(files, patterns)
	check(found.is_empty(), "no packed file uses a portrait alternate or a dev-only script %s" % str(found))
	var index: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PORTRAIT_INDEX))
	var picks := _alts_in_use(index)
	check(picks.is_empty(), "no portrait in use is an alternate (move a new pick to portraits/painted/ first) %s" % str(picks))
	# the same two scans on planted mistakes
	var planted := index.duplicate(true)
	planted["painted"]["aelith"]["pick"] = "alts/aelith_r7.webp"
	check(_alts_in_use(planted) == ["painted/aelith/pick"], "a pick pointed at an alternate is caught")
	var host := "res://main/main.gd"
	for line in ['var t := load("res://portraits/alts/kora_r7.webp")', 'const G := preload("res://tools/ci/check_guard.gd")',
			'var p := "res://tools/ci/" + "fx_pictures.gd"', 'load("res://tools/ci/vertex_probe.gd")', 'load("res://ui/campaign/shipyard_r6_shots.gd")']:
		check(_wrong_references({host: true}, patterns, {host: "extends Node\n" + line + "\n"}).size() == 1, "caught in a packed script: " + line)
	check(_wrong_references({host: true}, patterns, {host: "extends Node   # see check_guard.gd and portraits/alts/\n"}).is_empty(), "a comment that names one is fine")


# "file uses name" for each packed text file that names an alternate or a dev-only script. planted: path -> text to read instead.
static func _wrong_references(files: Dictionary, patterns: PackedStringArray, planted := {}) -> Array:
	var names := ["portraits/alts", "\"alts/"]
	for p: String in LEFT_OUT + PACKED_FOR_JOBS:
		names.append(p.get_file())
	var out := []
	for path: String in files:
		# the portrait index lists its alternates by name, which _alts_in_use reads properly
		if not path.get_extension() in ["gd", "tscn", "tres", "json", "gdshader"] or path == PORTRAIT_INDEX or GRAPH.excluded(path, patterns):
			continue
		var text: String = planted[path] if planted.has(path) else FileAccess.get_file_as_string(path)
		var stripped := false
		for name: String in names:
			if path.get_file() == name or not text.contains(name):
				continue
			if path.ends_with(".gd") and not stripped:
				text = REACH._strip_gd_comments(text)
				stripped = true
			if text.contains(name):
				out.append("%s uses %s" % [path, name])
	return out


# Every place in the portrait index, other than the lists of alternates, that names a file in alts/.
static func _alts_in_use(node: Variant, at := "") -> Array:
	var out := []
	if node is Dictionary:
		for key in node:
			if not key in ["alts", "source", "note"]:
				out += _alts_in_use(node[key], at + "/" + str(key))
	elif node is Array:
		for i in node.size():
			out += _alts_in_use(node[i], "%s/%d" % [at, i])
	elif node is String and node.contains("alts/"):
		out.append(at.trim_prefix("/"))
	return out


# ---------------------------------------------------------------- 5. the package check's lists

func _check_gate_lists() -> void:
	check(_names(H5.ICON_DIR, "svg") == Main.HUD_ICONS, "the package check asks for every HUD icon on disk")
	check(_names(H5.THEME_DIR, "svg") == Main.H5_FRAMES, "the package check asks for every H5 frame on disk")
	var fonts := Main.font_files()
	for dir: String in OrdersKit.FONT_DIRS:
		for name in _names(dir, "ttf"):
			check(fonts.has(dir + name + ".ttf"), "the package check asks for the font %s" % name)
	var bad := []
	Main._check_hud(["brace", "no_such_icon"], ["deck_frame", "no_such_frame"], ["NO_SHIP"], bad)
	check(bad.size() == 4 and str(bad).contains("no_such_icon") and str(bad).contains("no_such_frame") and str(bad).contains("ships_top/NO_SHIP"),
			"a lost icon, frame and ship picture each fail the package check %s" % str(bad))
	var index: Dictionary = Portraits._index().duplicate(true)
	var shown := Portraits.shown_files()
	check(shown.size() > 250 and shown.has("res://portraits/painted/aelith.webp") and shown.has("res://portraits/crests/vex.svg")
			and shown.has("res://portraits/nemesis/pool/nem_corsair_1_burn_patch.webp") and shown.has("res://portraits/nemesis/scars/scar_burn.png")
			and shown.has("res://portraits/nemesis/frame_corsair.png") and shown.has("res://portraits/crests/faction_hegemony.svg"),
			"the package check asks for every painting, crest, Hunter, scar and frame (%d pictures)" % shown.size())
	# a lost picture of each kind, and a faction with no Hunters
	index["painted"]["aelith"]["pick"] = "painted/lost.webp"
	for id in Portraits.hunter_ids("chorus"):
		index["nemesis"].erase(id)
	Portraits.clear_static()
	Portraits._idx = index
	Portraits._sc = {"kinds": {"lost": {}}}
	for file in shown:   # known good from export_ship_check_test, so only the planted ones are loaded here
		Portraits._cache[file] = PlaceholderTexture2D.new()
		Portraits._cache[file].size = Vector2(8, 8)
	Portraits._cache["res://portraits/crests/vex.svg"] = null
	bad = []
	Main._check_portraits(bad)
	check(bad.size() == 4 and str(bad).contains("painted/lost.webp") and str(bad).contains("crests/vex.svg") and str(bad).contains("scar_lost.png")
			and str(bad).contains("Hunter portraits listed for chorus"), "a lost painting, crest and scar, and an empty Hunter list, each fail the package check %s" % str(bad))


static func _names(dir: String, ext: String) -> Array:
	var out := []
	for f in DirAccess.get_files_at(dir):
		if f.get_extension() == ext:
			out.append(f.get_basename())
	out.sort()
	return out


# ---------------------------------------------------------------- 3. the engine log beside the notes

func _check_note_logs() -> void:
	check(ProjectSettings.get_setting_with_override("debug/file_logging/max_log_files") == 50, "Godot keeps the last 50 engine logs")
	var had := OS.get_environment("PLAYTEST_NOTES_DIR")
	var notes_root := _work.path_join("notes")
	OS.set_environment("PLAYTEST_NOTES_DIR", notes_root)
	var source := _work.path_join("engine.log")
	var tee := FileTee.new()
	tee.file = FileAccess.open(source, FileAccess.WRITE)   # held open all through, as the engine holds its own log
	OS.add_logger(tee)
	print("line one")
	var notes := PlaytestNotes.new()
	notes.engine_log_override = source
	notes.capture_image_override = func() -> Image: return Image.create_empty(64, 36, false, Image.FORMAT_RGBA8)
	root.add_child(notes)
	await process_frame
	notes.open_note()
	notes.cancel_note()
	check(not DirAccess.dir_exists_absolute(notes_root), "opening and cancelling the note box leaves no folder behind")

	notes.open_note()
	var saved: Dictionary = notes.save_note()
	var copy: String = notes.get_session_dir().path_join("godot.log")
	check(saved.get("ok") == true and FileAccess.get_file_as_string(copy).begins_with("line one\n"), "saving a note copies the running engine log into its session folder")
	var json = JSON.parse_string(FileAccess.get_file_as_string(notes.get_session_dir().path_join("note_001.json")))
	check(json is Dictionary and json.get("engine_log") == "godot.log", "the note's data names the log")
	check(FileAccess.get_file_as_string(notes.get_session_dir().path_join("notes.md")).contains("[godot.log](godot.log)"), "notes.md links the log")

	print("line two")
	notes.open_note()
	check(FileAccess.get_file_as_string(copy).contains("\nline two\n"), "opening the box again brings the copy up to date")
	print("line three, long and with letters of two bytes: ", "é".repeat(40000))   # the copy is still known by its last lines
	notes.save_note()
	check(FileAccess.get_file_as_string(copy).contains("\nline three"), "the next save does too")

	notes.engine_log_override = _work.path_join("no_such.log")
	notes.open_note()
	saved = notes.save_note()
	check(saved.get("ok") == true and saved["record"]["engine_log"] == "", "a run with no engine log still saves its note")
	# file logging off, or sent elsewhere: a log still lies at the usual path, and it is another run's
	notes.engine_log_override = source
	DirAccess.remove_absolute(copy)
	tee.on = false
	notes.open_note()
	saved = notes.save_note()
	check(saved.get("ok") == true and saved["record"]["engine_log"] == "" and not FileAccess.file_exists(copy) and not FileAccess.file_exists(copy + ".tmp"),
			"a log this run does not write to is never attached")
	tee.on = true
	DirAccess.make_dir_absolute(copy)   # something else has the name
	notes.open_note()
	saved = notes.save_note()
	check(saved.get("ok") == true and saved["record"]["engine_log"] == "" and notes.get_note_count() == 5, "a log that cannot be copied still saves its note")
	DirAccess.remove_absolute(copy)

	print("last line")
	var session: String = notes.get_session_dir()
	notes.free()
	check(FileAccess.get_file_as_string(copy).contains("\nlast line\n"), "closing the game brings the copy up to the end of the run")
	check(not FileAccess.file_exists(copy + ".tmp") and DirAccess.get_directories_at(notes_root).size() == 1 and session.begins_with(notes_root.replace("\\", "/")),
			"one session folder, and no half-written copy left in it")
	OS.remove_logger(tee)
	tee.file.close()
	OS.set_environment("PLAYTEST_NOTES_DIR", had)


# The real engine log, in a second Godot: one run on the default log, then one with --log-file, which leaves the first
# run's log lying at the usual path.
func _check_real_engine_logs() -> void:
	var had := OS.get_environment("PLAYTEST_NOTES_DIR")
	OS.set_environment("PLAYTEST_NOTES_DIR", _work.path_join("child_notes"))
	var usual := ProjectSettings.globalize_path(str(ProjectSettings.get_setting_with_override("debug/file_logging/log_path")))
	var first := _child_note([])
	check(first.get("engine_log") == "godot.log" and str(first.get("copy")).contains("the child says hello"), "a real run's note keeps its real engine log %s" % str(first.get("engine_log")))
	var elsewhere := _work.path_join("elsewhere.log")
	var second := _child_note(["--log-file", elsewhere])
	check(FileAccess.get_file_as_string(elsewhere).contains("the child says hello") and FileAccess.get_file_as_string(usual).contains("the child says hello"),
			"with --log-file the run logs elsewhere, and an older log still lies at the usual path")
	check(second.get("ok") == true and second.get("engine_log") == "" and second.get("copy") == "", "that older log is not attached to the note")
	OS.set_environment("PLAYTEST_NOTES_DIR", had)


func _godot(args: Array) -> String:
	var out := []
	var rc := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://")] + args, out, true)
	return "rc %d\n%s" % [rc, "\n".join(out)]


func _child_note(engine_args: Array) -> Dictionary:
	var said := _godot(engine_args + ["--script", (get_script() as Script).resource_path, "--", "--note-child"])
	for line in said.split("\n"):
		if line.begins_with("CHILD_NOTE "):
			return JSON.parse_string(line.trim_prefix("CHILD_NOTE "))
	print(said)
	return {}


func _note_child() -> void:
	print("the child says hello")
	var notes := PlaytestNotes.new()
	notes.capture_image_override = func() -> Image: return Image.create_empty(64, 36, false, Image.FORMAT_RGBA8)
	root.add_child(notes)
	await process_frame
	notes.open_note()
	var saved: Dictionary = notes.save_note()
	var copy: String = notes.get_session_dir().path_join("godot.log")
	print("CHILD_NOTE ", JSON.stringify({"ok": saved.get("ok"), "engine_log": saved.get("record", {}).get("engine_log"),
			"copy": FileAccess.get_file_as_string(copy) if FileAccess.file_exists(copy) else ""}))
	notes.free()
	quit(0)


# ---------------------------------------------------------------- 4. the open session's mark

const NOTICE := "PREVIOUS SESSION DID NOT CLOSE CLEANLY"
const NO_LOG := "No log of it was found."


func _start(flags := {}, windowed := true) -> TestMain:
	var main := TestMain.new()
	main.args = flags.duplicate()
	main.windowed = windowed
	root.add_child(main)
	return main


static func _mark() -> String:
	return FileAccess.get_file_as_string(Main.SESSION_OPEN_PATH) if FileAccess.file_exists(Main.SESSION_OPEN_PATH) else ""


static func _leave_mark(text: String) -> void:
	var f := FileAccess.open(Main.SESSION_OPEN_PATH, FileAccess.WRITE)
	f.store_string(text)
	f.close()


# The one report of a start that finds this mark and these kept logs, "" for none or more than one. The start replaces the
# mark with its own, and its close takes that away.
func _report(mark: String, logs: Dictionary) -> String:
	var dir := str(ProjectSettings.get_setting_with_override("debug/file_logging/log_path")).get_base_dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(dir.path_join(f)))
	for f: String in logs:
		FileAccess.open(dir.path_join(f), FileAccess.WRITE).store_string(logs[f])
	_leave_mark(mark)
	return _start_and_close()


func _start_and_close() -> String:
	_log.take(NOTICE)
	var main := _start()
	var said := _log.take(NOTICE)
	var ours := int(JSON.parse_string(_mark())["pid"]) == OS.get_process_id()
	main.free()
	return said[0] if said.size() == 1 and ours and _mark() == "" else ""


func _check_session_mark() -> void:
	if _mark() != "":
		DirAccess.remove_absolute(ProjectSettings.globalize_path(Main.SESSION_OPEN_PATH))
	_log.take(NOTICE)
	var main := _start()
	var mine = JSON.parse_string(_mark())
	check(mine is Dictionary and int(mine["pid"]) == OS.get_process_id() and str(mine["started"]).length() >= 19 and str(mine["id"]).length() == 16,
			"an open session leaves its mark (%s)" % _mark())
	check(_log.take("[session]") == PackedStringArray([Main._session_line(mine["id"]) + "\n"]), "a first start writes its own line into its log, and reports no crash")
	main.free()
	check(_mark() == "", "a clean close takes the mark away")
	main = _start()
	check(JSON.parse_string(_mark())["id"] != mine["id"], "each session has its own id")
	check(_log.take(NOTICE).is_empty(), "the start after a clean close reports no crash")
	main.free()

	# a session that never closed: its mark is still there, and its log is among the kept ones. Astra on PR 4293: the times
	# prove nothing. Here a tool run was renamed two seconds from the lost session, both in or after its first second.
	var id := "00c0ffee00c0ffee"
	var its := "engine start\n" + Main._session_line(id) + "\nRUN_crash\n"
	var tool := "engine start\nRUN_tool\n"
	var other_player := "engine start\n" + Main._session_line("00c0ffee00c0ffe0") + "\nRUN_other\n"
	var left := JSON.stringify({"id": id, "pid": 4242, "started": "2026-12-20T18:51:03"})
	var said := _report(left, {"godot2026-12-20T18.51.03.log": its, "godot2026-12-20T18.51.05.log": tool, "godot2099-01-02T03.04.05.log": other_player})
	check(said.contains("2026-12-20T18:51:03, process 4242.") and said.contains("/godot2026-12-20T18.51.03.log"),
			"a session that did not close is reported once, with its start, its process and its own log")   # never print the notice here: _log would count it
	check(_report(left, {"godot2026-12-20T18.51.03.log": tool, "godot2026-12-20T18.51.05.log": its}).contains("/godot2026-12-20T18.51.05.log"), "its log is found by its line, whichever was renamed first")
	check(_report(left, {"godot.log": its, "godot2026-12-20T18.51.05.log": tool}).contains("/godot.log"), "a log Godot has not renamed yet is found too")
	check(_report(left, {"godot2026-12-20T18.51.05.log": tool, "godot2099-01-02T03.04.05.log": other_player}).contains(NO_LOG), "no other run's log is ever named for it")
	check(_report(left, {}).contains(NO_LOG), "with no logs at all there is none to name")
	check(_report(left, {"unrelated.log": its, "zz2026-12-20T18.51.03.log": its, "godot_notes.log": its, "godot2026-12-20T18.51.03.txt": its,
			"godot2026-12-20T18.51.03-copy.log": its}).contains(NO_LOG), "only files with Godot's own log names are read")
	for damaged in ["", "{\"pid\":", "[1, 2]", "{\"id\":null,\"pid\":null,\"started\":null}", "{\"id\":7,\"pid\":[7],\"started\":7}", "{\"id\":\"\",\"pid\":\"x\"}",
			"{\"id\":\"00c0ffee\"}"]:
		said = _report(damaged, {"godot2026-12-20T18.51.03.log": its})
		check(said.contains("at an unknown time, process 0.") and said.contains(NO_LOG), "a damaged mark (%s) is still reported, and the game starts" % (damaged if damaged != "" else "empty"))

	main = _start()
	# Issue 4420: never our own pid. This was 4242, and a hosted runner's pids are low enough that the check was sometimes
	# process 4242 itself: the close then rightly took the mark away as its own, and every row below failed after it.
	var other := JSON.stringify({"pid": OS.get_process_id() + 1, "started": "2026-12-20T21:15:00"})
	_leave_mark(other)
	main.free()
	check(_mark() == other, "closing one copy of the game leaves another copy's mark alone")
	main = _start({}, false)
	check(_mark() == other and _log.take(NOTICE).is_empty(), "a plain headless run neither reads nor writes the mark")
	main.free()
	check(_mark() == other, "a plain headless run leaves it at its close")
	for flag in ["bot-runs", "check-export", "player-path", "quit-after", "shots", "seed"]:
		main = _start({flag: "600"})
		check(_mark() == other and _log.take(NOTICE).is_empty(), "--%s neither reads nor writes the mark" % flag)
		main.free()
		check(_mark() == other, "--%s leaves it at its close" % flag)
	await process_frame


# Both of Astra's cases with real engine logs: a second Godot opens a session and is killed in it.
func _check_real_crash_logs() -> void:
	var me: String = (get_script() as Script).resource_path
	_godot(["--script", me, "crash-child"])
	var tool := ["--script", "res://tools/ci/print_temp_dir.gd"]   # any other run: its start puts the last run's log aside
	_godot(tool)
	var said := _start_and_close()
	var named := said.get_slice("Its log: ", 1).strip_edges()
	check(said.contains("Its log: ") and FileAccess.get_file_as_string(named).contains("RUN_crash"), "a killed session's own log is named after a tool ran in between (%s)" % named.get_file())
	var elsewhere := _work.path_join("crash_elsewhere.log")
	_godot(["--log-file", elsewhere, "--script", me, "crash-child"])
	check(_mark() != "" and FileAccess.get_file_as_string(elsewhere).contains("RUN_crash"), "a killed session with --log-file leaves its mark, and its log elsewhere")
	_godot(tool)
	check(_start_and_close().contains(NO_LOG), "that session is not given one of the logs kept at the usual place")


func _crash_child() -> void:
	var main := TestMain.new()
	root.add_child(main)
	printerr("RUN_crash")
	OS.kill(OS.get_process_id())


# The whole game started headless and closed by the engine, with the mark of a crash still waiting for the player.
func _check_real_headless_run() -> void:
	var waiting := _mark()
	var said := _godot(["--quit-after", "2"])
	check(waiting != "" and said.begins_with("rc 0") and _mark() == waiting and not said.contains(NOTICE),
			"a real headless run of the game leaves a waiting mark as it was (%s)" % said.get_slice("\n", 0))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Main.SESSION_OPEN_PATH))


# The game's own way out: the mark stands until the scenes are gone, so a crash on the way out is still reported.
func _check_real_quit() -> void:
	var main := _start()
	await process_frame
	root.tree_exiting.connect(_at_exit)
	main.quit_clean(0)
	check(_mark() != "", "the mark stands while the game is still closing")


func _at_exit() -> void:
	check(_mark() == "", "the game's own quit has taken the mark away by the time the process ends")
	OS.remove_logger(_log)
	_remove(_work)
	print("EXPORT_IDENTITY_4287 failures=%d" % failures)
	quit(1 if failures else 0)


static func _remove(dir: String) -> void:
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		_remove(dir.path_join(d))
	DirAccess.remove_absolute(dir)
