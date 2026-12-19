extends SceneTree
# Headless cannot draw a SubViewport. Supply pixels at that boundary only.
# The normal-renderer request, worker, null-device branch, queue and disk I/O are real.
# Issue 2103 port: the persistent worker hands a raster back through its mailbox, so there is no finalizer thread to
# fail; that case left with it. Saves are deferred to the worker's idle write, so the disk checks wait for `written`.
# Nov 29 (Board): rebuilt without Sky V2, so a small fixture bake shader stands in for the sky.

const BAKE := preload("res://world/world_bake.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const FIXTURE := """shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform vec2 full_size = vec2(16.0, 8.0);
uniform float strip_y0 = 0.0;
uniform float strip_h = 8.0;
uniform float seed = 0.0;
void fragment() { COLOR = vec4(UV, seed, 1.0); }
"""
const SIZE := Vector2i(16, 8)
const SAMPLE := Color8(24, 36, 48, 96)

class FailedDeviceBake extends BAKE:
	var device_attempts := 0
	var raster_calls := 0
	var fail_raster := false
	var renderer := "forward_plus"

	func _display_renderer() -> String:
		return renderer

	func _create_local_device() -> RenderingDevice:
		device_attempts += 1
		return null

	func _canvas(_code: String, _params: Dictionary, size: Vector2i, _job: Dictionary = {}) -> Image:
		raster_calls += 1
		await get_tree().process_frame
		if fail_raster: return null
		var img := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
		img.fill(SAMPLE)
		return img

class Warnings extends Logger:
	var device := 0
	var shader := 0

	func _log_error(_fn: String, _file: String, _line: int, code: String, why: String, _notify: bool,
			kind: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if kind != ERROR_TYPE_WARNING: return
		var message := code + why
		if message.contains("Local RenderingDevice is unavailable"): device += 1
		if message.contains("fixture shader failure"): shader += 1

var _failures := 0

func _init() -> void:
	GUARD.arm(self, "bake_recovery_check", 20.0)
	_run.call_deferred()

func _check(ok: bool, what: String) -> void:
	if not ok:
		_failures += 1
		printerr("FAIL: " + what)

func _run() -> void:
	var folder := OS.get_temp_dir().path_join("bake-recovery-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var old := OS.get_environment("VS_WORLD_CACHE")
	var had_override := OS.has_environment("VS_WORLD_CACHE")
	OS.set_environment("VS_WORLD_CACHE", folder)
	var warnings := Warnings.new()
	OS.add_logger(warnings)
	var svc := FailedDeviceBake.new()
	svc.name = "WorldBakes"
	root.add_child(svc)
	var params := {"seed": 0.5}
	var code := FIXTURE
	# A shader failure skips that source only. The unmodified shader below must still try the local device.
	var bad_code := code + "\n// another shader variant"
	var shader_failure := {"failure": "shader", "error": "fixture shader failure"}
	var shader_job := {"code": bad_code, "board": false}
	svc._compute_failure(shader_failure, shader_job)
	svc._compute_failure(shader_failure, shader_job)
	var same_variant := await svc.bake("same-variant", bad_code, params, SIZE, 32)
	_check(same_variant != null and svc.device_attempts == 0 and svc.raster_calls == 1 and warnings.shader == 1,
		"only the failed shader variant is suppressed and logged once")

	var key := svc.request_bake("cold", code, params, SIZE, 32)
	var same := svc.request_bake("cold", code, params, SIZE, 32)
	_check(key == BAKE.cache_key("cold", code, params, SIZE) and same == key,
		"a recovered bake keeps its normal disk key")
	var also := ["waiting"]
	var wait := func() -> void: also[0] = await svc.result(same)
	wait.call()
	var first := await svc.result(key)
	await process_frame
	_check(first != null and also[0] == first, "both waiters got the same recovered image")
	_check(first != null and first.get_format() == Image.FORMAT_RGBA8 and first.get_pixel(0, 0).is_equal_approx(SAMPLE),
		"raster keeps its pixels")
	_check(svc.device_attempts == 1 and svc.raster_calls == 2 and warnings.device == 1,
		"a different shader tries the device and recovers with one warning and one raster")
	var waited := 0
	while svc.written < 2 and waited < 600:
		await process_frame
		waited += 1
	_check(FileAccess.file_exists(folder.path_join(key + BAKE.BOARD_SUFFIX)) and not FileAccess.file_exists(folder.path_join(key + ".png")), "raster was saved to disk as binary .bake")
	BAKE._cache.erase(key)
	var from_disk := await svc.bake("cold", code, params, SIZE, 32)
	_check(from_disk != null and first != null and from_disk != first and from_disk.get_data() == first.get_data(),
		"second load comes back from disk with the same pixels")
	_check(svc.device_attempts == 1 and svc.raster_calls == 2, "disk load did not run either bake path")

	var next := await svc.bake("next-miss", code, params, SIZE, 32)
	_check(next != null and svc.raster_calls == 3 and svc.device_attempts == 1 and warnings.device == 1,
		"a new miss recovered without trying or logging the unavailable device again")

	svc.fail_raster = true
	var blank := await svc.bake("raster-failure", code, params, SIZE, 32)
	_check(blank == null and svc.raster_calls == 4, "an unsuccessful raster is not retried")
	svc.renderer = ""
	var headless := await svc.bake("headless-miss", code, params, SIZE, 32)
	_check(headless == null and svc.raster_calls == 4 and svc._jobs.is_empty(), "a headless miss did not call raster")
	svc.queue_free()
	await process_frame
	OS.remove_logger(warnings)
	if had_override: OS.set_environment("VS_WORLD_CACHE", old)
	else: OS.unset_environment("VS_WORLD_CACHE")
	for file in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(file))
	DirAccess.remove_absolute(folder)
	if _failures == 0: print("PASS: bake_recovery_check")
	quit(1 if _failures else 0)
