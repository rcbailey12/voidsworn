extends SceneTree
# Issue 2336: hold an actual ResourceLoader request across recovery, title and a second battle.
const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const MAIN := preload("res://main/main.gd")
const TITLE := preload("res://main/title.gd")
const SV := preload("res://render/ship_view.gd")
const HULL_TABLE := preload("res://render/hull_table.gd")
const HULL_FIXTURE := "res://render/test/fixtures/T560_fx/T560_fx.glb"
const SKY := "user://retry.held_sky"
const HULL := "user://sky_retry_hull.scn"
const MANIFEST := "user://sky_retry_manifest.json"
const RETRY_MS := 10_000


class HeldSkyLoader extends ResourceFormatLoader:
	var release := Semaphore.new()
	var texture := GradientTexture2D.new()

	func _get_recognized_extensions() -> PackedStringArray:
		return PackedStringArray(["held_sky"])

	func _exists(path: String) -> bool:
		return path == SKY

	func _load(_path: String, _original_path: String, _sub_threads: bool, _cache_mode: int) -> Variant:
		release.wait()
		return texture


class TitleMain extends MAIN:
	func _ready() -> void:
		settings["quality"] = "low"
		settings["tips"] = false
		show_title()

	# A headless title has no drawn frames. Do not leave renderer telemetry connected at exit.
	func _time_title_return(_t_leave: int, _parts := {}) -> void:
		pass


func _init() -> void:
	GUARD.arm(self, "sky_retry_2336_check", 35)
	_run.call_deferred()


func _run() -> void:
	if not ProjectSettings.globalize_path("user://").replace("\\", "/").contains("/godot_checks/xdg/"):
		printerr("FAIL: use the game check sandbox for the hull fixture")
		quit(1)
		return
	Engine.max_fps = 120
	# Use the checked-in hull rather than depend on which ships are installed on this machine.
	if not _pack_hull():
		printerr("FAIL: could not save the hull fixture")
		quit(1)
		return
	var hulls := {}
	for code in HULL_TABLE.AI_HULLS.values():
		hulls[code] = {"res": HULL}
	var manifest := FileAccess.open(MANIFEST, FileAccess.WRITE)
	if manifest == null:
		printerr("FAIL: could not save the manifest fixture")
		quit(1)
		return
	manifest.store_string(JSON.stringify({"sky": SKY, "ships": hulls}))
	manifest.close()
	SV.manifest_path = MANIFEST
	TITLE._sky_manifest_path = MANIFEST
	var loader := HeldSkyLoader.new()
	ResourceLoader.add_resource_format_loader(loader)
	BATTLE.prefetch_sky()
	var main := TitleMain.new()
	root.add_child(main)
	for i in 2:
		await process_frame
	var error := await _retry_from_title(main)
	loader.release.post()
	if error.is_empty():
		# Only the game's frame reaper may collect the request.
		var deadline := Time.get_ticks_msec() + 3_000
		while ResourceLoader.load_threaded_get_status(SKY) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			if Time.get_ticks_msec() >= deadline:
				error = "released sky request was not reaped"
				break
			await process_frame
	if error.is_empty():
		ResourceLoader.remove_resource_format_loader(loader)
		print("PASS: sky_retry_2336_check collected the retired read after release")
	else:
		printerr("FAIL: sky_retry_2336_check " + error)
	main.quit_clean(0 if error.is_empty() else 1)


func _pack_hull() -> bool:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var data := FileAccess.get_file_as_bytes(HULL_FIXTURE)
	if data.is_empty() or doc.append_from_buffer(data, HULL_FIXTURE.get_base_dir(), state) != OK:
		return false
	var hull := doc.generate_scene(state)
	var packed := PackedScene.new()
	var ok := packed.pack(hull) == OK and ResourceSaver.save(packed, HULL) == OK
	hull.free()
	return ok


func _retry_from_title(main: MAIN) -> String:
	if not is_instance_valid(main.title):
		return "first title did not open"
	if ResourceLoader.load_threaded_get_status(SKY) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return "sky read was not held in progress"
	main.quick_battle_from_title()
	var first := main.battle as BATTLE
	if first == null:
		return "first battle did not open from title"
	var first_id := first.get_instance_id()
	var deadline := Time.get_ticks_msec() + BATTLE.HULL_WORKER_LIMIT_MS + 2_000
	while first.errors.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not first._rules_halt_shown or not first.errors.has("Battle worker timed out during sky load " + SKY + "."):
		return "first battle did not enter sky timeout recovery: %s" % [first.errors]
	for i in 2:
		await process_frame
	first._on_action("halt_exit", null)
	for i in 2:
		await process_frame
	if not is_instance_valid(main.title) or main.battle != null:
		return "sky timeout recovery did not return to title"
	if main.title._bg.texture != null:
		return "recovery title used the held sky instead of its fallback"
	print("SKY_RETRY first sky load timed out and returned to title")

	var retry_start := Time.get_ticks_msec()
	deadline = retry_start + RETRY_MS
	main.quick_battle_from_title()
	var second := main.battle as BATTLE
	if second == null or second.get_instance_id() == first_id:
		return "second battle did not open from title"
	while (second.warming or second.busy) and second.errors.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	if Time.get_ticks_msec() >= deadline or second.warming or second.busy or not second.errors.is_empty() or second.views.is_empty():
		return "same-sky retry did not load in %d ms: phase=%s, errors=%s" % [RETRY_MS, second.load_phase, second.errors]
	if second.world == null or second.world._pano != null:
		return "same-sky retry did not select the fallback sky"
	if ResourceLoader.load_threaded_get_status(SKY) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		return "first sky request stopped being pending before the retry loaded"
	print("SKY_RETRY same-sky battle loaded in %d ms with the first read still pending" % (Time.get_ticks_msec() - retry_start))
	second._on_action("to_title", null)
	for i in 2:
		await process_frame
	return ""
