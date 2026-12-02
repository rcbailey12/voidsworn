extends SceneTree
# Shared receipt and native viewport setup for the #2691 measurements.

const SIZE_4K := Vector2i(3840, 2160)
const MANIFEST := "res://gen/manifest.json"
const STATIC_CACHES := preload("res://render/static_caches.gd")
const TEXTURES := preload("res://bench/perf_texture_inventory.gd")

var _reported_textures: Dictionary


func argument(key: String, fallback := "") -> String:
	var args := OS.get_cmdline_user_args()
	var i := args.find(key)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback


func is_dry() -> bool:
	return "--dry-run" in OS.get_cmdline_user_args()


func ready_for_gpu() -> bool:
	if DisplayServer.get_name() == "headless" or RenderingServer.get_current_rendering_method() != "forward_plus":
		fail("Use --dry-run for headless checks. Measurements need Forward+ through perf_measure_1202.bat.")
		return false
	if argument("--out").is_empty() or not FileAccess.file_exists(MANIFEST):
		fail("Pass --out and run from a checkout with the installed hull manifest.")
		return false
	OS.low_processor_usage_mode = false
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	AudioServer.set_bus_mute(0, true)
	return true


func viewport_4k() -> SubViewport:
	var vp := SubViewport.new()
	vp.size = SIZE_4K
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	return vp


func drawn_frames(count: int) -> void:
	for i in count:
		await process_frame
		await RenderingServer.frame_post_draw


func texture_details(rows: Dictionary) -> Dictionary:
	_reported_textures = {}
	RenderingServer.call_on_render_thread(func(): _accept_textures.call_deferred(TEXTURES.describe(rows)))
	while _reported_textures.is_empty():
		await process_frame
	return _reported_textures


func _accept_textures(value: Dictionary) -> void:
	_reported_textures = value


func median(values: Array) -> float:
	if values.is_empty():
		return NAN
	var ordered := values.duplicate()
	ordered.sort()
	var i := ordered.size() >> 1
	return float(ordered[i]) if ordered.size() % 2 else (float(ordered[i - 1]) + float(ordered[i])) * 0.5


func fail(message: String) -> void:
	printerr("PERF2691 FAIL ", message)
	quit(1)


func finish(item: String, data: Dictionary) -> void:
	var dry := is_dry()
	var out := argument("--out")
	var receipt := {"item": item, "mode": "dry" if dry else "gpu", "results": data}
	if not dry:
		receipt.merge({
			"commit": argument("--commit"), "engine": Engine.get_version_info(),
			"gpu": RenderingServer.get_video_adapter_name(), "driver": OS.get_video_adapter_driver_info(),
			"renderer": RenderingServer.get_current_rendering_method(),
			"ship_manifest_sha256": FileAccess.get_sha256(MANIFEST),
		})
	if not out.is_empty():
		var file := FileAccess.open(out, FileAccess.WRITE)
		if file == null:
			fail("Cannot write " + out)
			return
		file.store_string(JSON.stringify(receipt, "\t") + "\n")
		file.close()
	print("PERF2691_DONE ", item, " ", receipt["mode"])
	quit(0)
