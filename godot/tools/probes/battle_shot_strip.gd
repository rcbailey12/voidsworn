extends SceneTree
# Shared capture plumbing for battle probes. Headless runs exercise the same four states without reading a dummy viewport.

const API := preload("res://rules/battle_api.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const PROVENANCE := preload("res://tools/picture_provenance.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const ShipViewS := preload("res://render/ship_view.gd")

var b
var out := ""
var stage := ""
var revision := ""
var label: Label
var failed := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	pass


func _arg(k: String, d := "") -> String:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--" + k)
	return a[i + 1] if i >= 0 and i + 1 < a.size() else d


func _fail(why: String) -> void:
	if failed == "":
		failed = why
	printerr("[", revision, "] FAIL ", why)


func _idle() -> void:
	var quiet := 0
	while quiet < 4:
		await process_frame
		if b.busy or b.warming or b._threat_busy or b.thinking or not b.batches.is_empty():
			quiet = 0
		else:
			quiet += 1


func _headless() -> bool:
	return DisplayServer.get_name() == "headless"


func _grab() -> Image:
	if _headless():
		await process_frame
		return null
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	if img == null or img.is_empty():
		_fail("viewport returned no picture")
		return null
	img.resize(640, maxi(1, int(640.0 * img.get_height() / img.get_width())), Image.INTERPOLATE_LANCZOS)
	return img


func _save(code: String, frames: Array) -> void:
	if failed != "":
		return
	if frames.size() != 4:
		_fail("%s: expected four panels, got %d" % [code, frames.size()])
		return
	if _headless():
		print("[", code, "] four panels checked, no images in headless mode")
		return
	var first: Image = frames[0]
	var size := first.get_size()
	var sheet := Image.create(size.x * 2, size.y * 2, false, first.get_format())
	for i in 4:
		if frames[i].get_size() != size:
			_fail("viewport resized between panels")
			return
		sheet.blit_rect(frames[i], Rect2i(Vector2i.ZERO, size), Vector2i((i % 2) * size.x, (i / 2) * size.y))
	if sheet.get_height() > 720:
		sheet.resize(int(sheet.get_width() * 720.0 / sheet.get_height()), 720, Image.INTERPOLATE_LANCZOS)
	var path := out.path_join("%s.jpg" % code)
	var err := preload("res://tools/picture_provenance.gd").save_jpg(sheet, path, 0.9, PROVENANCE.capture_stage())
	if err != OK:
		_fail("could not save %s (%s)" % [path, error_string(err)])
		return
	print("[", code, "] ", path)


func _tag(code: String, what: String) -> void:
	label.text = "%s   %s   (%s, %s)" % [code, what, revision, stage]
	print("[", code, "] ", what)


func _setup(rev: String, folder: String) -> void:
	revision = rev
	out = _arg("out", "user://" + folder)
	stage = _arg("stage", "headless state check" if _headless() else "cloud direction check")
	GUARD.arm(self, revision, 600.0)
	var cl := CanvasLayer.new()
	cl.layer = 120
	root.add_child(cl)
	label = Label.new()
	label.position = Vector2(40, 14)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 26)
	label.add_theme_color_override("font_color", Color(1, 0.85, 0.5))
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	cl.add_child(label)


func _start_fixture(scenario: Dictionary, seed_value: int) -> bool:
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		_fail(error)
		return false
	api.new_battle_scenario(scenario, seed_value)
	if api.phase != "player":
		_fail("battle did not open on the player turn: %s %s" % [api.phase, api.halted])
		return false
	b = BATTLE.instantiate()
	b.external = true
	b.tips_off = true
	# Skip the opening camera glide but do not start the battle's separate screenshot runner.
	b.args = {"shots": "", "no-tips": true}
	b.softlock_s = 3600.0
	root.add_child(b)
	b.cine = "off"
	b.cam.input_enabled = false
	await b._begin(api)
	await _idle()
	return true


func _frame(point: Vector3, radius: float) -> void:
	b._follow_ship = ""   # keep the capture's framing instead of the selection's automatic follow
	b.cam.focus(point, radius)
	b.cam.snap()


func _camera_radius() -> float:
	return float(_arg("cam", "170"))


func _finish() -> void:
	print("[", revision, "] ", "PASS" if failed == "" else "FAILED: " + failed)
	quit(0 if failed == "" else 1)
