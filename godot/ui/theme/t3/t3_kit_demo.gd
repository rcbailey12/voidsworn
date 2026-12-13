extends SceneTree
## Tier 3 kit demo capture (issue 3808): one 1080 frame of every kit piece, with each motion frozen mid-way so the
## still shows it. Not wired into any screen. Needs a display (xvfb in the cloud):
##   godot --path godot --script res://ui/theme/t3/t3_kit_demo.gd -- <out.png> <commit> [k]
## k 1 renders 1920x1080; k 2 renders 3840x2160 for full-size close crops.

const Kit := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")

var k := 1.0
var out := "user://t3_kit_demo.png"
var commit := "local"


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() > 0: out = a[0]
	if a.size() > 1: commit = a[1]
	if a.size() > 2: k = float(a[2])
	var vs := Vector2i(int(1920 * k), int(1080 * k))
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	DisplayServer.window_set_size(vs)
	root.size = vs
	Kit.force_reduce_motion = false
	_build.call_deferred(Vector2(vs))


func P(v: float) -> int:
	return Kit.px(v, k)


func _label(text: String, size: float, col: Color, f: Font = null) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", f if f != null else GS.sheet_body())
	l.add_theme_font_size_override("font_size", P(size))
	l.add_theme_color_override("font_color", col)
	return l


func _panel(parent: Control, style: StringName, at: Vector2, w: float, h := 0.0) -> VBoxContainer:
	var p := PanelContainer.new()
	Kit.frame(p, style, k)
	p.position = at * k
	p.custom_minimum_size = Vector2(w, h) * k
	parent.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", P(10))
	p.add_child(v)
	return v


func _row(parent: Control, sep := 12.0) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", P(sep))
	parent.add_child(h)
	return h


func _well(parent: Control, word: String, style: StringName, disabled := false) -> Button:
	var b := Button.new()
	b.text = word
	b.disabled = disabled
	b.custom_minimum_size = Vector2(112, 0) * k if style == Kit.IDENTITY else Vector2(0, 0)
	Kit.wire_press(b, style, k, 20.0 if style == Kit.IDENTITY else 18.0)
	parent.add_child(b)
	return b


func _bar_row(parent: Control, word: String, meaning: StringName, from: float, to: float) -> Array:
	var h := _row(parent, 14)
	var l := _label(word, 18, Kit.colour(&"text_quiet"), GS.sheet_medium())
	l.custom_minimum_size = Vector2(84, 0) * k
	h.add_child(l)
	var b: Control = Kit.scar_bar(k, meaning, from, 12, 10)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(b)
	return [b, to]


func _caption(parent: Control, text: String) -> void:
	parent.add_child(_label(text, 17, Kit.colour(&"text_dim"), GS.sheet_medium()))


func _build(vs: Vector2) -> void:
	var bg := ColorRect.new()
	bg.color = Color("#07090c")
	bg.size = vs
	root.add_child(bg)
	var stage := Control.new()
	stage.size = vs
	root.add_child(stage)

	# heading: what this is, plainly
	var head := _label("TIER 3 KIT, NOT WIRED", 34, Kit.colour(&"text"), GS.sheet_name())
	head.position = Vector2(48, 22) * k
	stage.add_child(head)
	var sub := _label("Issue 3808 demo  ·  %s  ·  %dx%d  ·  motions frozen mid-way; all instant under Reduce Motion" % [commit, int(vs.x), int(vs.y)], 17, Kit.colour(&"text_dim"), GS.sheet_medium())
	sub.position = Vector2(48, 70) * k
	stage.add_child(sub)

	# ---- identity: pinned target card
	var card := _panel(stage, Kit.IDENTITY, Vector2(48, 112), 560)
	card.add_child(_label("IDENTITY  ·  pinned target card", 17, Kit.colour(&"act"), GS.sheet_medium()))
	card.add_child(_label("VX-31 LANCER", 34, Kit.colour(&"text"), GS.sheet_name()))
	card.add_child(_label("Meridian Directorate  ·  Escort  ·  Range 3", 18, Kit.colour(&"text_quiet")))
	card.add_child(Kit.tick_divider(k, Kit.IDENTITY))
	var hull := _bar_row(card, "HULL", &"hull", 0.82, 0.46)
	var shield := _bar_row(card, "SHIELD", &"shield", 0.6, 0.15)
	var nums := _row(card, 28)
	var readouts := []
	for pair in [["HIT", 72.0, "%d%%"], ["DMG", 18.0, "%d"], ["ARMOUR", 4.0, "%d"]]:
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 0)
		col.add_child(_label(pair[0], 17, Kit.colour(&"text_dim"), GS.sheet_medium()))
		var r := _label("0", 34, Kit.colour(&"text"))
		r.add_theme_font_size_override("font_size", P(34))
		col.add_child(r)
		nums.add_child(col)
		readouts.append([r, pair[1], pair[2]])
	card.add_child(Kit.tick_divider(k, Kit.IDENTITY))
	var wells := _row(card, 12)
	var fire := _well(wells, "FIRE", Kit.IDENTITY)
	_well(wells, "AIM", Kit.IDENTITY)
	_well(wells, "HOLD", Kit.IDENTITY)
	_well(wells, "RAM", Kit.IDENTITY, true)
	_caption(card, "FIRE: recessed press held  ·  HIT: readout mid-tick  ·  bars: scar lag")

	# ---- identity: arc bench with hex wedges and the calibration ring
	var bench := _panel(stage, Kit.IDENTITY, Vector2(640, 112), 560)
	bench.add_child(_label("IDENTITY  ·  arc bench  ·  sector jump", 17, Kit.colour(&"act"), GS.sheet_medium()))
	var art := _row(bench, 24)
	var wheel := Control.new()
	wheel.custom_minimum_size = Vector2(264, 264) * k
	art.add_child(wheel)
	for i in 6:
		var lit := i == 0 or i == 5
		var w := Kit.arc_wedge(k, 128.0, i * 60.0 + 2.0, (i + 1) * 60.0 - 2.0, lit, 34.0, false)
		w.position = Vector2.ZERO
		wheel.add_child(w)
	var inner := Kit.arc_wedge(k, 86.0, -60.0, 60.0, true, 16.0)
	inner.position = Vector2(42, 42) * k
	wheel.add_child(inner)
	var side := VBoxContainer.new()
	side.add_theme_constant_override("separation", P(10))
	art.add_child(side)
	var ring: Control = Kit.calibration_ring(k, 56.0, 0.0)
	side.add_child(ring)
	side.add_child(_label("JUMP CALIBRATION", 18, Kit.colour(&"text_quiet"), GS.sheet_medium()))
	var lock := _label("0", 28, Kit.colour(&"text"))
	side.add_child(lock)
	_caption(bench, "Arc wedges on 60-degree hex steps; Hollow Sun ticks step on")

	# ---- utility: settings, key hints, raw hit table
	var util := _panel(stage, Kit.UTILITY, Vector2(1232, 112), 640)
	util.add_child(_label("UTILITY  ·  Settings, key hints, save and load, hit tables", 17, Kit.colour(&"text_dim"), GS.sheet_medium()))
	util.add_child(_label("Settings", 28, Kit.colour(&"text"), GS.sheet_name()))
	for pair in [["Reduce motion", ["On", "Off"]], ["Reduce flashing", ["On", "Off"]], ["UI scale", ["0.9", "1.0", "1.2"]]]:
		var h := _row(util, 8)
		var l := _label(pair[0], 18, Kit.colour(&"text"))
		l.custom_minimum_size = Vector2(260, 0) * k
		h.add_child(l)
		for word in pair[1]:
			_well(h, word, Kit.UTILITY)
	util.add_child(Kit.tick_divider(k, Kit.UTILITY))
	var keys := _row(util, 8)
	for pair in [["Esc", "Back"], ["Space", "End turn"], ["F5", "Save"]]:
		_well(keys, pair[0], Kit.UTILITY)
		keys.add_child(_label(pair[1] + "   ", 18, Kit.colour(&"text_quiet")))
	util.add_child(Kit.tick_divider(k, Kit.UTILITY))
	var mono := GS.num()
	util.add_child(_label("RANGE   HIT   CRIT   COVER", 18, Kit.colour(&"text_dim"), mono))
	for r in [["1", 92, 14, "-"], ["2", 81, 11, "-"], ["3", 72, 8, "-10"], ["4", 58, 5, "-10"]]:
		util.add_child(_label("%-7s %3d%%  %3d%%   %s" % [r[0], r[1], r[2], r[3]], 18, Kit.colour(&"text"), mono))

	# ---- motion strip: enter and leave frozen at moments, each labelled
	var strip_y := 700.0
	var strip_head := _label("MOTION  ·  enter lock-in with ember scan  ·  sharp shutter leave (no fades)", 17, Kit.colour(&"act"), GS.sheet_medium())
	strip_head.position = Vector2(48, strip_y - 30) * k
	stage.add_child(strip_head)
	var moments := [["ENTER t 0.00", 0.0, "enter"], ["ENTER t 0.05", 0.05, "enter"], ["ENTER t 0.10", 0.10, "enter"],
		["ENTER done", 1.0, "enter"], ["LEAVE t 0.05", 0.05, "leave"], ["LEAVE t 0.08", 0.08, "leave"]]
	var mnodes := []
	for i in moments.size():
		var x := 48.0 + i * 304.0
		var cap := _label(moments[i][0], 17, Kit.colour(&"text_quiet"), GS.sheet_medium())
		cap.position = Vector2(x, strip_y + 236) * k
		stage.add_child(cap)
		var v := _panel(stage, Kit.IDENTITY, Vector2(x, strip_y + 14), 280, 200)
		v.add_child(_label("ACTIVE SHIP", 17, Kit.colour(&"text_dim"), GS.sheet_medium()))
		v.add_child(_label("SUNWARD VIGIL", 26, Kit.colour(&"text"), GS.sheet_name()))
		v.add_child(Kit.tick_divider(k, Kit.IDENTITY))
		var b: Control = Kit.scar_bar(k, &"hull", 0.7, 10, 8)
		v.add_child(b)
		mnodes.append(v.get_parent())

	await process_frame
	await process_frame
	# freeze each motion at its moment (Tween.custom_step on paused tweens: the frame is exact, not timing luck)
	for i in moments.size():
		var node: Control = mnodes[i]
		var t: float = moments[i][1]
		var tw: Tween = Kit.enter(node, k) if moments[i][2] == "enter" else Kit.leave(node, k)
		var scan_tw: Tween = null
		if node.has_meta("t3_scan"):
			scan_tw = node.get_meta("t3_scan").get_meta("t3_scan_tween")
		for x in [tw, scan_tw]:
			if x != null:
				x.pause()
				x.custom_step(t)
	for pair in [hull, shield]:
		var tw: Tween = pair[0].set_value(pair[1])
		tw.pause(); tw.custom_step(0.10)
	for i in readouts.size():
		var r = readouts[i]
		var tw := Kit.readout(r[0], r[1], k, null, r[2], 0.0)
		tw.pause()
		tw.custom_step(Kit.READOUT_TICK * (3.2 if i == 0 else 10.0))
	fire.pressed.emit()
	(fire.get_meta("t3_press_tween") as Tween).pause()
	var ct := Kit.calibrate(ring, 1.0)
	ct.pause(); ct.custom_step(Kit.CALIB_TIME * 0.55)
	var lt := Kit.readout(lock, 100.0, k, null, "%d%%", 0.0)
	lt.pause(); lt.custom_step(Kit.READOUT_TICK * 3.2)
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var err: Error = preload("res://tools/picture_provenance.gd").save_png(img, out, preload("res://tools/picture_provenance.gd").capture_stage())   # stage: cloud direction check under xvfb, installed in game never (not wired)
	print("t3_kit_demo: %s %s %dx%d" % ["saved" if err == OK else "FAILED", out, img.get_width(), img.get_height()])
	quit(0 if err == OK else 1)
