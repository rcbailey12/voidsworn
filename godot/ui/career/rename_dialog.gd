extends Control
# "Name your flagship" (R37 step 1). story.gd opens it once at the start of each run (over the sector I intro), and any
# screen can open it again with story.open_rename(). Enter or Rename saves; Esc or Keep the name closes.

signal closed

const Kit := preload("res://ui/theme/orders_kit.gd")   # issue 1448: the shared ui cues
const INK := Color("#0f1626")
const IRON := Color("#182133")
const IRON3 := Color("#2d3a56")
const BONE := Color("#e6dcc4")
const BONE2 := Color("#b3aa95")
const GILT := Color("#d0a64b")
const GILT2 := Color("#8c6d2c")

var story = null
var edit: LineEdit
var k := 1.0


static func _font(p: String) -> Font:
	if ResourceLoader.exists(p):
		return load(p)
	var f := FontFile.new()
	if FileAccess.file_exists(p):
		f.load_dynamic_font(p)
	return f


func px(v: float) -> int:
	return int(round(v * k))


func _sb(bg: Color, border: Color, bw := 1, rad := 4, pad := 10.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(bw)
	s.set_corner_radius_all(rad)
	s.set_content_margin_all(px(pad))
	return s


var _trap: Node = null
var _relayout_t := -1.0


func open(st) -> void:
	story = st
	_build(story.flagship_name())
	edit.grab_focus.call_deferred()
	edit.select_all.call_deferred()
	# issue 1559 item 22: modal for the keyboard (Tab cannot reach the intro or fleet buttons behind the dim)
	_trap = load("res://ui/theme/modal_focus.gd").attach(self, edit)
	get_viewport().size_changed.connect(_on_resize)


func _on_resize() -> void:
	_relayout_t = 0.12


# issue 1559 item 28: a window resize lays the dialog out again at the new scale, keeping the name typed so far
func _process(dt: float) -> void:
	if _relayout_t < 0.0:
		return
	_relayout_t -= dt
	if _relayout_t <= 0.0:
		_relayout_t = -1.0
		relayout()


func relayout() -> void:
	if absf(load("res://ui/ui_scale.gd").k_for(get_viewport_rect().size) - k) < 0.004:
		return
	var typed := edit.text
	var caret := edit.caret_column
	for c in get_children():   # the keyboard trap is an internal child and stays
		remove_child(c)
		c.queue_free()
	_build(typed)
	edit.caret_column = caret
	if _trap != null and is_instance_valid(_trap):
		_trap.set("first", edit)
	edit.grab_focus()   # the dialog's one field keeps the keyboard (on_edit or not: the buttons it had were rebuilt)


func _build(name_text: String) -> void:
	k = load("res://ui/ui_scale.gd").k_for(get_viewport_rect().size)   # the one shared law (ui_spec.md section 4); its ceiling was 2.0 here
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var regular := _font("res://ui/theme/fonts/Barlow-Regular.ttf")
	var semi := _font("res://ui/theme/fonts/Barlow-Medium.ttf")
	var goth: Font = load("res://ui/battle/brand.gd").display()  # Big Shoulders Display (R436 C28)
	var dimr := ColorRect.new()
	dimr.color = Color(0.024, 0.035, 0.063, 0.7)
	dimr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dimr)
	var cc := CenterContainer.new()
	cc.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(cc)
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", _sb(IRON, GILT2, 1, 6, 24))
	cc.add_child(box)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", px(12))
	v.custom_minimum_size.x = px(560)
	box.add_child(v)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", px(14))
	var crest = load("res://ui/career/crest.gd").new()
	crest.fac = str(story.C.RUN.get("fac", "")) if story.C != null and story.C.RUN is Dictionary else ""
	crest.custom_minimum_size = Vector2(px(60), px(60))
	h.add_child(crest)
	var t := Label.new()
	t.text = "Name your flagship"
	t.add_theme_font_override("font", goth)
	t.add_theme_font_size_override("font_size", px(28))
	t.add_theme_color_override("font_color", BONE)
	h.add_child(t)
	v.add_child(h)
	var p := Label.new()
	var _rename_sub := {
		"voidsworn": "This hull leads the push toward the Hollow Sun. Your crews are chalking its name along the flank plating before jump.",
		"hegemony": "Your command vessel anchors every synchronized volley this campaign. Confirm its official Directorate designation before departure.",
		"corsair": "Every pack in the belt will know this flagship by its transponder and bow plate. Stamp the name you want them cursing.",
		"chorus": "This primary brood-hull guides the swarm's thermal pulse across the dark. Set the designation Memory keeps for it.",
		"ithar": "Your flagship carries your family's optical standard toward Ardent. Confirm the name etched into its forward crystal spine.",
		"deathless": "This chassis anchors the Homecoming and holds your command uplink. Register its vessel name in the Archive."
	}
	p.text = _rename_sub.get(crest.fac, "This hull carries your Command into every battle this run. Confirm its flagship name before jump.")
	p.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	p.add_theme_font_override("font", regular)
	p.add_theme_font_size_override("font_size", px(17))
	p.add_theme_color_override("font_color", BONE2)
	v.add_child(p)
	edit = LineEdit.new()
	edit.text = name_text
	edit.max_length = 28
	edit.select_all_on_focus = true
	edit.add_theme_font_override("font", semi)
	edit.add_theme_font_size_override("font_size", px(22))
	edit.add_theme_color_override("font_color", BONE)
	edit.add_theme_stylebox_override("normal", _sb(INK, IRON3, 1, 4, 10))
	edit.add_theme_stylebox_override("focus", _sb(INK, GILT, 1, 4, 10))
	edit.text_submitted.connect(func(_t: String) -> void: _save())
	v.add_child(edit)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", px(10))
	row.alignment = BoxContainer.ALIGNMENT_END
	var keep := _btn("Keep the name", _close, semi, false)
	Kit.wire_sound(keep, "back")
	row.add_child(keep)
	var save := _btn("Rename", _save, semi, true)
	Kit.wire_sound(save, "primary")
	row.add_child(save)
	v.add_child(row)


func _btn(txt: String, cb: Callable, f: Font, primary: bool) -> Button:
	var b := Button.new()
	b.text = txt
	b.add_theme_font_override("font", f)
	b.add_theme_font_size_override("font_size", px(18))
	b.add_theme_color_override("font_color", INK if primary else BONE)
	b.add_theme_color_override("font_hover_color", INK if primary else GILT)
	b.add_theme_color_override("font_focus_color", INK if primary else BONE)
	b.add_theme_color_override("font_pressed_color", INK if primary else GILT)
	b.add_theme_color_override("font_hover_pressed_color", INK if primary else GILT)
	b.add_theme_stylebox_override("normal", _sb(GILT if primary else IRON, GILT2 if primary else IRON3, 1, 4, 10))
	b.add_theme_stylebox_override("hover", _sb(Color("#e0b85c") if primary else IRON, GILT, 1, 4, 10))
	b.add_theme_stylebox_override("pressed", _sb(GILT.lerp(GILT2, 0.45) if primary else INK, GILT, 1, 4, 10))
	b.add_theme_stylebox_override("focus", _sb(Color(0, 0, 0, 0), GILT, 1, 4, 10))
	b.pressed.connect(cb)
	return b


func _save() -> void:
	if story != null:
		story.rename_flagship(edit.text)
	_close()


func _close() -> void:
	closed.emit()
	queue_free()


# Issue 2463: Esc is read before the controls get it (_input, not _unhandled_input), because the name box eats the first
# Esc while it is being typed in, which took one Esc per keystroke mode before the dialog closed. Only while this dialog
# is the top overlay, so a screen opened over it keeps its own Esc.
func _input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and (e as InputEventKey).keycode == KEY_ESCAPE:
		if is_queued_for_deletion() or load("res://ui/theme/modal_focus.gd").top_panel() != self:
			return
		get_viewport().set_input_as_handled()
		Kit.play("ui_cancel")
		_close()
