extends SceneTree
## Issue 4869: M3A plates follow the real battle label through a volley.

const Guard := preload("res://tools/ci/check_guard.gd")
const HUD := preload("res://ui/battle/hud.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const NORMAL := Color(0.035, 0.047, 0.063, 0.80)
const HEAVY := Color(0.055, 0.043, 0.031, 0.90)
const SHIELD := Color(0.035, 0.055, 0.086, 0.86)
const GOLD := Color("#ffb860")
var failures := 0


func _init() -> void:
	Guard.arm(self, "pt10_floaters_m3a_check")
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: %s x%.2f %s" % [root.size, UiScale.player, what])


func _plate(h: HUD, l: Label, rim: Color, face := NORMAL, broken := false) -> void:
	var box := l.get_theme_stylebox("normal") as StyleBoxFlat
	_check(l.has_theme_stylebox_override("normal") and box != null, l.text + " needs a normal StyleBoxFlat")
	if box == null:
		return
	var heavy := face == HEAVY
	var edge := maxi(2, h.s(2)) if heavy else maxi(1, h.s(1))
	var pad := h.s(11 if heavy else 10 if face == SHIELD else 9)
	_check(box.bg_color.is_equal_approx(face) and box.shadow_size > 0, l.text + " fill and shadow")
	_check(box.border_color.is_equal_approx(rim if heavy else Color(rim, 0.45)), l.text + " role border")
	_check(box.border_width_top == edge and box.corner_radius_top_left == h.s(3), l.text + " edge and radius")
	_check(box.border_width_bottom == (maxi(2, h.s(2)) if broken else edge), l.text + " bottom edge")
	var bar := l.get_node_or_null(^"ShieldBreak") as ColorRect
	var accent := Rect2(h.s(3), l.size.y - box.border_width_bottom, l.size.x - 2 * h.s(3), box.border_width_bottom)
	_check((bar != null and bar.color == HUD.S_GLACIER and bar.get_rect() == accent) if broken else bar == null,
		l.text + " solid Glacier only on a break")
	_check(box.get_minimum_size() == Vector2(2 * pad, 2 * h.s(4)), l.text + " scaled padding")
	_check(l.size == l.get_combined_minimum_size(), l.text + " fitted after styling")


func _run() -> void:
	for size in [Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(1280, 1024), Vector2i(1440, 900), Vector2i(1024, 768)]:
		root.size = size
		for scale in [1.0, 1.15, 1.3]:
			UiScale.set_player(scale)
			var h := HUD.new()
			root.add_child(h)
			_check(is_equal_approx(h.k, HUD.scale_for(size)), "window scale")
			_volley(h)
			h.queue_free()
			await process_frame
	UiScale.set_player(1.0)
	print("pt10_floaters_m3a_check: %d failed" % failures)
	quit(1 if failures else 0)


func _volley(h: HUD) -> void:
	var hit := Color("#ffad3b")
	var tally := h.make_float("-3 hull", hit)
	_plate(h, tally, HUD.FLOAT_DEALT)
	var small := tally.size
	h.style_float(tally, "Critical -8 hull", hit, false)
	_plate(h, tally, GOLD, HEAVY)
	_check(tally.size.x > small.x and tally.size.y > small.y, "critical grows in place")
	h.style_float(tally, "Critical -8 hull", hit, true)
	_plate(h, tally, HUD.FLOAT_TAKEN, HEAVY)
	h.style_float(tally, "-31 hull", hit, true)
	_plate(h, tally, HUD.FLOAT_TAKEN, HEAVY)
	_plate(h, h.make_float("-12 hull", hit, true), HUD.FLOAT_TAKEN)
	_plate(h, h.make_float("Critical", hit), GOLD, HEAVY)
	_plate(h, h.make_float("Engines destroyed", HUD.FOE_RING), HUD.FOE_RING, HEAVY)
	_plate(h, h.make_float("+30 hull", hit), HUD.FLOAT_GAIN)
	_plate(h, h.make_float("Fire on deck", hit), HUD.S_TEXT)
	var shield := h.make_float("-31 shield", hit)
	_plate(h, shield, HUD.S_GLACIER, SHIELD)
	var first := shield.get_theme_stylebox("normal")
	h.style_float(shield, "-31 shield", hit, true)
	_check(shield.get_theme_stylebox("normal") == first, "identical shield plate reused")
	h.style_float(shield, "Shields down\n-31 shield", hit, false)
	_plate(h, shield, HUD.S_GLACIER, SHIELD, true)
	h.style_float(shield, "-3 shield", hit, false)
	_plate(h, shield, HUD.S_GLACIER, SHIELD)
