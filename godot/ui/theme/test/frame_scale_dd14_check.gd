extends SceneTree
## DD14 B9A: nine-patch corners and the smallest target follow the UI above 1080p.

const GUARD := preload("res://tools/ci/check_guard.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const Layer := preload("res://ui/battle/ship_plate_layer.gd")
const HUD := preload("res://ui/battle/hud.gd")
const RING := "res://ui/theme/ui_f2/focus_ring.png"

var fails := 0
var draws := 0


func _initialize() -> void:
	GUARD.arm(self, "frame_scale_dd14_check")
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		fails += 1
		print("FAIL: ", label)


func _frame(box: StyleBoxTexture, pixels: int, margin: int, label: String) -> void:
	var size := box.texture.get_size() if box.texture != null else Vector2.ZERO
	check(size == Vector2(pixels, pixels), "%s expected %d px, got %s" % [label, pixels, size])
	check(not box.draw_center, label + " open center")
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		check(box.get_texture_margin(side) == margin, "%s side %d margin %d" % [label, side, margin])
		check(box.get_content_margin(side) == 0.0, label + " zero padding")


func _rings() -> void:
	var base := load(RING)
	for k in [0.6, 0.99, 1.0]:
		var ring := UiF2.focus_box(k)
		_frame(ring, 64, 12, "ring at %s" % k)
		check(ring.texture == base and ring.texture.resource_path == RING, "original ring at %s" % k)
	var a := UiF2.focus_box(1.33)
	var b := UiF2.focus_box(1.34)
	_frame(a, 85, 16, "ring at 1.33")
	_frame(b, 86, 16, "ring at 1.34")
	check(a.texture != b.texture, "neighboring ring scales stay distinct")
	check(a.texture == UiF2.focus_box(1.334).texture, "same hundredth shares a live ring")
	_frame(UiF2.focus_box(2.0), 128, 24, "ring at 2")
	_frame(UiF2.focus_box(2.2), 141, 26, "ring at 2.2")


func _brackets() -> void:
	for firing in [false, true]:
		var base := H5.target_brackets_box(firing)
		_frame(base, 48, 15, "default brackets")
		for k in [0.6, 0.99, 1.0]:
			check(H5.target_brackets_box(firing, k) == base, "unchanged brackets at %s" % k)
		var a := H5.target_brackets_box(firing, 1.33)
		var b := H5.target_brackets_box(firing, 1.34)
		_frame(a, 64, 20, "brackets at 1.33")
		_frame(b, 64, 20, "brackets at 1.34")
		check(a.texture != b.texture, "neighboring bracket scales stay distinct")
		check(b == H5.target_brackets_box(firing, 1.341), "same hundredth reuses the box")
		_frame(H5.target_brackets_box(firing, 2.0), 96, 30, "brackets at 2")
		_frame(H5.target_brackets_box(firing, 2.2), 106, 33, "brackets at 2.2")


func _resize() -> void:
	var held := UiF2.focus_box(2.0)
	for i in 60:
		var k := 1.01 + i * 0.01
		UiF2.focus_box(k)
		var normal := H5.target_brackets_box(false, k)
		var firing := H5.target_brackets_box(true, k)
		check(normal.texture != firing.texture, "firing and normal have separate art")
		check(H5.target_brackets_box(false, k) == normal, "both states stay cached")
	check(UiF2._rings.size() <= 2, "released rings pruned during resize")
	check(UiF2.focus_box(2.0).texture == held.texture, "held ring survives 60 scales")
	check(H5._brackets.size() == 2, "only one pair of brackets retained")
	var last := H5.target_brackets_box(false, 1.6)
	H5.clear_static()
	check(H5._brackets.is_empty() and H5._brackets_k == 0.0, "quit drops both brackets and scale")
	var rebuilt := H5.target_brackets_box(false, 1.6)
	check(rebuilt != last and rebuilt.texture != last.texture, "brackets rebuilt after clear")


func _layer(layer: Layer, label: String) -> void:
	root.add_child(layer)
	layer.draw.connect(func() -> void: draws += 1)
	var target := Rect2(1, 1, 10, 10)
	var viewport := Vector2(1920, 1080)
	layer.place([], viewport, 1.0)
	await process_frame
	var before := draws
	layer.place([], viewport, 2.0)
	await process_frame
	check(draws == before, label + " scale change without a target skips redraw")
	before = draws
	H5.clear_static()
	layer.place([], viewport, 1.0, target)
	await process_frame
	check(draws == before + 1 and H5._brackets_k == 1.0, label + " new target draws at the new scale")
	check(layer.target_bracket_rect() == Rect2(-10, -10, 32, 32), "32 px centered on a tiny target")
	before = draws
	layer.place([], viewport, 2.0, target)
	await process_frame
	check(draws == before + 1, label + " scale alone redraws a still target at 4K")
	check(H5._brackets_k == 2.0, label + " draw uses 4K brackets")
	check(layer.target_bracket_rect() == Rect2(-26, -26, 64, 64), "64 px centered on a tiny target at 4K")
	before = draws
	layer.place([], viewport, 1.0, target)
	await process_frame
	check(draws == before + 1, label + " scale alone redraws back at 1080p")
	check(H5._brackets_k == 1.0, label + " draw restores 1080p brackets")
	before = draws
	layer.place([], viewport, 1.0, target)
	await process_frame
	check(draws == before, label + " unchanged target and scale skip redraw")
	before = draws
	layer.place([], viewport, 2.0)
	await process_frame
	check(draws == before + 1 and not layer.target_bracket_rect().has_area(), label + " resize clears a lost target")
	layer.place([], viewport, 2.0, target)
	await process_frame
	layer.place([], viewport, 2.0, target, true)
	await process_frame
	check(H5._brackets.has(true), "firing alone redraws with firing art")
	var large := Rect2(1, 1, 120, 72)
	layer.place([], viewport, 2.0, large)
	check(layer.target_bracket_rect() == large, "large target keeps its bounds")
	layer.reset_encounter()
	check(not layer.target_bracket_rect().has_area(), "reset removes the target")
	layer._target = target
	check(layer.target_bracket_rect() == Rect2(-10, -10, 32, 32), "reset restores the 32 px minimum")
	layer.free()


func _run() -> void:
	_rings()
	_brackets()
	_resize()
	await _layer(Layer.new(), "ShipPlateLayer")
	for off in [false, true]:
		var pack := HUD.PlatePack.new()
		pack.plates_off = off
		await _layer(pack, "HUD.PlatePack plates_off=%s" % off)
	H5.clear_static()
	print("frame_scale_dd14_check: %d failures" % fails)
	quit(1 if fails else 0)
