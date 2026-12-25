extends SceneTree
# Issue 3808: headless check of the Tier 3 UI kit (godot/ui/theme/t3_kit.gd).
#   1. The ten baked frame and well PNGs load at 3x their design size; art boxes scale exactly with k (1080 and 4K).
#   2. Every motion call reaches its end state: enter (detent drop, settle, ember scan kept on the frame face, never
#      faded), leave (clip aperture closes at full scale, then hidden with the clip restored), readout (discrete ticks to the exact text), scar bar (scar holds then drops), press hold
#      (the deeper well holds, then returns) and calibrate (ticks step to full).
#   3. Reduce Motion makes each call instant, both when passed and when read from main.settings["reduce_motion"].
#   4. Identity and utility frames build at 1080 (k 1) and 4K (k 2) with nothing clipped and text at or over the floor.
#   5. The settings controls (issue 3892, R585) at k 1 and 2: the thin icons load at 3x; the value box keeps its chevron
#      inside its face and clear of the longest value, and hides it when disabled; the slide switch's knob sits in its
#      slot at the right (on) or left (off); the slider takes its track, fill, thumb and tick art from the kit; a settings
#      row has its hairline and dims its words when the control is disabled; the key hint's keycap fits and a click runs it.
#   6. The level gauge (issue 3891 run 2): steel-rimmed recessed cells that stand off the identity face, VERD fill.
#   7. The scale caches stay bounded through a slow window resize, and a scale still in use is never dropped (issue 4478).
# Run: godot --headless --path godot --script res://ui/theme/test/t3_kit_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")

var fails := 0
var stage: Control


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


func _initialize() -> void:
	GUARD.arm(self, "t3_kit_check")
	_run.call_deferred()


func _wait(sec: float) -> void:
	await create_timer(sec).timeout
	await process_frame


func _run() -> void:
	stage = Control.new()
	stage.size = Vector2(3840, 2160)
	root.add_child(stage)
	Kit.force_reduce_motion = null
	_check_art()
	_check_pill_art()
	_check_scale_caches()
	await _check_enter()
	await _check_leave()
	await _check_readout()
	await _check_scar()
	await _check_press()
	await _check_calibrate()
	await _check_setting()
	_check_desk_pieces()
	await _check_gauge()
	await _check_frames(1.0, Vector2(1920, 1080))
	await _check_frames(1.3, Vector2(1920, 1080))
	await _check_frames(2.0, Vector2(3840, 2160))
	await _check_controls(1.0)
	await _check_controls(1.3)
	await _check_controls(2.0)
	print("t3_kit_check: %s (%d failures)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


func _lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)


func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


# issue 3891 run 2 (Neon FIX FIRST on PR 3909: the flat Mastery bar was 1.03:1 on the dossier face): the level gauge is
# one recessed cell per level on the slot art, each cell's steel rim stands off the identity frame's face on every side
# and its floor sits darker than the face; earned levels fill whole cells, the next one is cut at its fraction, and the
# fill is the kit's progress colour, at k 1 and 2.
func _check_gauge() -> void:
	var slot: Image = Kit._image("t3_gauge_slot")
	var fill: Image = Kit._image("t3_gauge_fill")
	var frame: Image = Kit._image("t3_frame_identity")
	if slot == null or fill == null or frame == null:
		check(false, "the gauge art and the identity frame load")
		return
	var face := frame.get_pixel(frame.get_width() / 2, frame.get_height() / 2)
	var w := slot.get_width()
	var h := slot.get_height()
	var rims := {"top": slot.get_pixel(w / 2, 1), "bottom": slot.get_pixel(w / 2, h - 2), "left": slot.get_pixel(1, h / 2), "right": slot.get_pixel(w - 2, h / 2)}
	var worst := INF
	for side in rims:
		worst = minf(worst, _contrast(rims[side], face))
	var floor_ := slot.get_pixel(w / 2, h / 2)
	check(worst >= 1.8 and _lum(rims.bottom) > _lum(rims.top) and _lum(floor_) < _lum(face),
		"a gauge cell's steel rim stands off the dossier face on every side (worst %.2f:1), lit lower lip, floor below the face (%.2f:1)" % [worst, _contrast(floor_, face)])
	var fc := fill.get_pixel(fill.get_width() / 2, fill.get_height() / 2)
	check(absf(fc.h - Kit.colour(&"progress").h) < 0.05 and _contrast(fc, floor_) >= 4.5, "the gauge fill is the progress colour and reads on the floor (%.1f:1)" % _contrast(fc, floor_))
	for k in [1.0, 2.0]:
		var g := Kit.level_gauge(k, 8, 3.55 / 8.0)
		g.position = Vector2(40, 40)
		g.size = Vector2(UiScale.px(640.0, k), 0)
		stage.add_child(g)
		await process_frame
		await process_frame
		var cells := g.get_children()
		var on_art := cells.all(func(c): return (c.get_theme_stylebox("panel") as StyleBoxTexture).texture == Kit.art_texture("t3_gauge_slot", k))
		var full := cells.filter(func(c): return float(c.get_meta("t3_fill")) >= 0.999).size()
		var part: Control = cells[3]
		var clip: Control = part.get_node_or_null("Fill")
		var face_ok: bool = clip != null and clip.clip_contents and absf(clip.size.x - part.size.x * 0.55) <= 1.0 and absf((clip.get_child(0) as Control).size.x - part.size.x) <= 1.0
		check(cells.size() == 8 and on_art and full == 3 and face_ok and cells[4].get_node_or_null("Fill") == null
			and cells.all(func(c): return c.size.y >= UiScale.px(14.0, k) and c.size.x > UiScale.px(12.0, k)),
			"a level gauge: 8 slot cells, 3 full, the fourth cut at 55%%, the rest empty (k %.0f)" % k)
		g.free()


# issue 3891: the Admiral Desk's pieces. A pick is the command button; while picked it rests and hovers on the active
# art and still sinks into the pressed art; a recess and a hex floor are the kit's art at the design size times k; a calibration edge has its size.
func _check_desk_pieces() -> void:
	for k in [1.0, 2.0]:
		var on := Kit.wire_pick(Button.new(), true, k)
		var off := Kit.wire_pick(Button.new(), false, k)
		var lit: Texture2D = Kit.art_texture("t3_cmd_active", k)
		check((on.get_theme_stylebox("normal") as StyleBoxTexture).texture == lit and (on.get_theme_stylebox("hover") as StyleBoxTexture).texture == lit
			and (on.get_theme_stylebox("pressed") as StyleBoxTexture).texture == Kit.art_texture("t3_cmd_pressed", k)
			and (off.get_theme_stylebox("normal") as StyleBoxTexture).texture == Kit.art_texture("t3_cmd_normal", k)
			and (off.get_theme_stylebox("hover") as StyleBoxTexture).texture == Kit.art_texture("t3_cmd_hover", k)
			and on.get_meta("t3_style") == &"command" and on.get_meta("t3_picked") and not off.get_meta("t3_picked"),
			"a picked command button rests on the active art, a plain one on the normal art, both press into the pressed art (k %.0f)" % k)
		var p := Kit.recess(PanelContainer.new(), k)
		check((p.get_theme_stylebox("panel") as StyleBoxTexture).texture == Kit.art_texture("t3_recess", k) and p.get_meta("t3_style") == &"recess",
			"a recess wears the recess art (k %.0f)" % k)
		var fl := Kit.hex_floor(k)
		check(fl.texture != null and fl.stretch_mode == TextureRect.STRETCH_TILE and fl.texture_repeat == CanvasItem.TEXTURE_REPEAT_ENABLED,
			"the hex floor repeats (k %.0f)" % k)
		var e := Kit.calibration_edge(k, 60.0, -1)
		check(e.custom_minimum_size.y == roundi(60.0 * k) and e.side == -1, "a calibration edge takes its height and side (k %.0f)" % k)
		for n in [on, off, p, fl, e]: n.free()


func _check_art() -> void:
	for name in Kit.ART_SPECS:
		var img: Image = Kit._image(name)
		var sz: Vector2 = Kit.ART_SPECS[name]["size"]
		check(img != null, "%s.png loads" % name)
		if img == null:
			continue
		check(img.get_size() == Vector2i(sz * Kit.ART_SCALE), "%s is baked at 3x (%s)" % [name, str(img.get_size())])
		if Kit.ART_SPECS[name].get("tile", false):   # a repeating floor: clear cell middles, engraved lines, no seam
			var w := img.get_width()
			var h := img.get_height()
			var seam := 0.0
			var line := 0.0
			for y in h:
				seam = maxf(seam, absf(img.get_pixel(0, y).a - img.get_pixel(w - 1, y).a))
				line = maxf(line, img.get_pixel(0, y).a)
			check(img.get_pixel(w / 2, h / 2).a < 0.05 and line > 0.1 and seam < 0.02,
				"%s repeats with no seam (cell %.2f, line %.2f, seam %.3f)" % [name, img.get_pixel(w / 2, h / 2).a, line, seam])
			var tex: Texture2D = Kit.art_texture(name, 2.0)
			check(tex != null and tex.get_size() == (sz * 2.0).round(), "%s repeats at the design size times k" % name)
			continue
		check(img.get_pixel(0, 0).a < 0.05 and img.get_pixel(img.get_width() / 2, img.get_height() / 2).a > 0.99,
			"%s has a cut corner and a solid face" % name)
		var ip := "res://ui/theme/t3/%s.png.import" % name
		if FileAccess.file_exists(ip):
			var t := FileAccess.get_file_as_string(ip)
			check(t.contains("compress/mode=0") and t.contains("mipmaps/generate=false"), "%s imports lossless, no mipmaps" % name)
		for k in [1.0, 2.0]:
			var sb: StyleBoxTexture = Kit.art_box(name, k)
			var m: Array = Kit.ART_SPECS[name]["margins"]
			check(sb.texture != null and sb.texture.get_size() == (sz * k).round(), "%s texture reports %s at k %.0f" % [name, str(sz * k), k])
			check(is_equal_approx(sb.texture_margin_left, round(float(m[0]) * k)) and sb.texture_margin_left + sb.texture_margin_right < sz.x * k,
				"%s corners scale with k %.0f and fit" % [name, k])
	# the corner grammar: a 60-degree hex cut (30 degrees off horizontal) on the identity frame's top-left corner
	var img: Image = Kit._image("t3_frame_identity")
	if img != null:
		var s := Kit.ART_SCALE
		var c := 18.0 * s
		var on_cut := img.get_pixel(int(c * 0.5), int(c * 0.5 * Kit.CHAMFER_SLOPE + 3)).a
		var off_cut := img.get_pixel(int(c * 0.5), int(c * 0.5 * Kit.CHAMFER_SLOPE - 3)).a
		check(on_cut > 0.9 and off_cut < 0.1, "identity corner is cut at the hex slope (inside %.2f, outside %.2f)" % [on_cut, off_cut])


# Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A, Refs 4366): the E3 stat pill wears the authored t3_pill 9-patch, builds
# cleanly with the kit's T3.stat_pill() factory, and marks itself with the "t3_e3_pill" meta so invariant tests find it.
# The deep craft check (every tone, every scale, every KEEL icon) is in godot/ui/test/t3_pill_and_icon_craft_check.gd;
# the kit check guards only what the kit itself owns: the art, the factory and the meta tag.
func _check_pill_art() -> void:
	var pill: PanelContainer = Kit.stat_pill("+25%", "battle pay", &"money", "coins", 1.0)
	check(pill.get_meta("t3_e3_pill", false), "T3.stat_pill() tags itself with t3_e3_pill meta")
	var sb: StyleBox = pill.get_theme_stylebox("panel")
	check(sb is StyleBoxTexture and (sb as StyleBoxTexture).texture == Kit.art_texture("t3_pill", 1.0),
		"T3.stat_pill() wears the t3_pill 9-patch texture")
	var chip: PanelContainer = Kit.icon_chip("coins", "70", "credits", &"money", 1.0)
	check(chip.get_meta("t3_e3_pill", false) and String(chip.get_meta("t3_pill_tone", "")) == "money",
		"T3.icon_chip() carries the same meta and the right tone")
	pill.queue_free()
	chip.queue_free()


# issue 4478: a slow window drag asks for art at every 0.01 step. Old scales must go (and free their textures), while a
# scale that is still drawn keeps the same texture and box, so a steady screen never uploads again.
func _check_scale_caches() -> void:
	Kit.clear_static()
	var art := "t3_frame_identity"
	var sz: Vector2 = Kit.ART_SPECS[art]["size"]
	var steady: Texture2D = Kit.art_texture(art, 2.0)
	var steady_box := Kit.shared_box(art, 2.0)
	var first: WeakRef = weakref(Kit.art_texture(art, 1.0))
	var most := 0
	var valid := true
	var kept := true
	for i in 51:
		var k := snappedf(1.0 + i * 0.01, 0.01)
		var tex: Texture2D = Kit.art_texture(art, k)
		var box := Kit.shared_box(art, k)
		valid = valid and tex != null and tex.get_size() == Vector2(roundi(sz.x * k), roundi(sz.y * k)) and box.texture == tex
		kept = kept and Kit.shared_box(art, 2.0) == steady_box and Kit.art_texture(art, 2.0) == steady and Kit.shared_box(art, k) == box
		most = maxi(most, maxi(Kit._scaled.size(), Kit._shared.size()))
	check(most <= 8, "a resize from k 1.00 to 1.50 keeps at most 8 scales cached (most %d)" % most)
	check(first.get_ref() == null, "a dropped scale frees its texture")
	check(valid, "every step of the resize still gets art at its own size, and the shared box wears that same texture")
	check(kept, "a scale still in use keeps its texture and box through the whole resize")
	Kit.clear_static()
	check(Kit._scaled.is_empty() and Kit._shared.is_empty() and Kit.art_texture(art, 1.0) != null, "clear_static empties the scale caches and art loads again")


func _box(at := Vector2(200, 300)) -> Control:
	var p := PanelContainer.new()
	Kit.frame(p, Kit.IDENTITY, 1.0)
	p.position = at
	p.size = Vector2(320, 180)
	stage.add_child(p)
	return p


func _check_enter() -> void:
	var p := _box()
	var home := p.position
	var tw := Kit.enter(p, 1.0, false)
	check(tw != null, "enter starts a motion")
	check(p.position.y < home.y, "enter starts above its place (detent drop)")
	check(p.modulate.a == 1.0, "enter never fades (alpha 1 on the first frame)")
	check(p.has_meta("t3_scan") and is_instance_valid(p.get_meta("t3_scan")), "enter draws the ember scan rule")
	var old: Node2D = p.get_meta("t3_scan")
	var sweep: Tween = old.get_meta("t3_scan_tween")
	Kit.enter(p, 1.0, false)
	check(not old.visible and not sweep.is_valid() and p.get_meta("t3_scan") != old, "a quick re-entry retires only the old sweep")
	await _wait(0.07)
	var scan = p.get_meta("t3_scan") if p.has_meta("t3_scan") else null
	check(scan != null and scan.position.y > 0.0 and scan.position.y < p.size.y, "the scan rule is crossing the node mid-enter")
	# the scan never leaves the frame's face: inside the groove, clear of the 60-degree chamfers
	var top := Kit.face_span(p, 2.0, 1.0)
	var near_top := Kit.face_span(p, 10.0, 1.0)
	var mid := Kit.face_span(p, p.size.y * 0.5, 1.0)
	check(top.y <= top.x, "no scan face on the outer bevel (y 2)")
	check(near_top.x > mid.x and mid.x >= 7.0 and mid.y <= p.size.x - 7.0, "the scan span narrows at the chamfer (%s at y 10, %s mid)" % [str(near_top), str(mid)])
	# a node without a kit frame (no t3_style meta) gives its full width, with no engine error (map D2, issue 3809)
	var plain := Control.new(); plain.size = Vector2(200, 80)
	check(Kit.face_span(plain, 40.0, 1.0) == Vector2(0.0, 200.0) and Kit.face_span(plain, 90.0, 1.0) == Vector2.ZERO,
		"a plain node's face is its full width inside its height")
	plain.free()
	var cut_x := 18.0 - 10.0 / Kit.CHAMFER_SLOPE
	check(near_top.x > cut_x + 6.0, "at y 10 the scan starts inside the cut (x %.1f past the outline at %.1f)" % [near_top.x, cut_x])
	await _wait(Kit.SCAN_TIME + 0.15)
	check(p.position == home, "enter settles exactly home")
	check(p.get_meta("t3_state", &"") == &"entered", "enter reaches its end state")
	check(not p.has_meta("t3_scan"), "the scan rule is gone after enter")
	var q := _box(Vector2(600, 300))
	var tq := Kit.enter(q, 1.0, true)
	check(tq == null and q.position == Vector2(600, 300) and q.get_meta("t3_state", &"") == &"entered" and not q.has_meta("t3_scan"),
		"Reduce Motion: enter is instant, no drop, no scan")
	p.queue_free(); q.queue_free()


func _check_leave() -> void:
	var p := _box()
	var tw := Kit.leave(p, 1.0, false)
	check(tw != null and p.visible, "leave starts a shutter")
	await _wait(Kit.LEAVE_TIME * 0.6)
	var ap: float = p.get_meta("t3_aperture", -1.0)
	check(ap > 0.0 and ap < 1.0 and p.scale == Vector2.ONE and p.modulate.a == 1.0,
		"mid-leave the shutter aperture is closing (%.2f) at full scale, never squashing or fading" % ap)
	await _wait(Kit.LEAVE_TIME + 0.1)
	check(not p.visible and p.scale == Vector2.ONE and not p.has_meta("t3_aperture") and p.get_meta("t3_state", &"") == &"left",
		"leave ends hidden with its clip restored")
	Kit.enter(p, 1.0, false)
	await _wait(0.4)
	check(p.visible and p.get_meta("t3_state", &"") == &"entered", "a left node enters again whole")
	var q := _box(Vector2(600, 300))
	check(Kit.leave(q, 1.0, true) == null and not q.visible and q.scale == Vector2.ONE, "Reduce Motion: leave is instant")
	var f := _box(Vector2(900, 300))
	Kit.leave(f, 1.0, true, true)
	await process_frame
	check(not is_instance_valid(f), "leave can free the node")
	p.queue_free(); q.queue_free()


func _check_readout() -> void:
	var l := Label.new()
	stage.add_child(l)
	var seen := {}
	var tw := Kit.readout(l, 120.0, 1.0, false, "%d", 0.0)
	check(tw != null and l.text == "0", "readout starts from its old value")
	check(l.get_theme_font("font") == GS.num(), "readout uses the monospace number face")
	for i in 12:
		await process_frame
		await create_timer(Kit.READOUT_TICK * 0.5).timeout
		seen[l.text] = true
	await _wait(Kit.READOUT_TICK * Kit.READOUT_STEPS + 0.1)
	check(l.text == "120", "readout ends on the exact value (got %s)" % l.text)
	var allowed := {}
	for i in range(0, Kit.READOUT_STEPS + 1):
		allowed["%d" % (120.0 * i / Kit.READOUT_STEPS)] = true
	var discrete := true
	for t in seen:
		discrete = discrete and allowed.has(t)
	check(discrete and seen.size() >= 3, "readout ticks in discrete steps, never a smooth roll (%s)" % str(seen.keys()))
	Kit.readout(l, 45.0, 1.0, true)
	check(l.text == "45" and not l.has_meta("t3_readout"), "Reduce Motion: readout is instant")
	l.queue_free()


func _check_scar() -> void:
	for meaning in [&"hull", &"shield"]:
		var b: Control = Kit.scar_bar(1.0, meaning, 1.0)
		b.size = Vector2(300, 10)
		stage.add_child(b)
		var tw: Tween = b.set_value(0.4, false)
		check(tw != null and is_equal_approx(b.value, 0.4) and is_equal_approx(b.scar, 1.0), "%s bar: the fill drops at once, the scar stays" % meaning)
		await _wait(Kit.SCAR_HOLD * 0.6)
		check(is_equal_approx(b.scar, 1.0), "%s bar: the scar holds" % meaning)
		if meaning == &"shield":
			var live: Color = b.fill_colour()
			var lost: Color = b.scar_colour()
			var lr := UiF2.relative_luminance(lost) / maxf(0.0001, UiF2.relative_luminance(live))
			check(lost.v < live.v * 0.5 and lr < 0.5 and absf(lost.h - live.h) < 0.02,
				"shield bar: the lost scar is a dimmer Glacier than the live shield (value %.2f vs %.2f, luminance ratio %.2f)" % [lost.v, live.v, lr])
		await _wait(Kit.SCAR_HOLD + Kit.SCAR_DROP + 0.1)
		check(is_equal_approx(b.scar, 0.4) and not b.get_meta("t3_scar", true), "%s bar: the scar drops to the value" % meaning)
		b.set_value(0.1, true)
		check(is_equal_approx(b.scar, 0.1) and is_equal_approx(b.value, 0.1), "Reduce Motion: %s bar shows no scar" % meaning)
		b.set_value(0.8, false)
		check(is_equal_approx(b.scar, 0.8), "%s bar: a gain never scars" % meaning)
		b.queue_free()


func _check_press() -> void:
	for style in [Kit.IDENTITY, Kit.UTILITY]:
		var b := Button.new()
		b.text = "FIRE"
		stage.add_child(b)
		Kit.wire_press(b, style, 1.0)
		var boxes: Dictionary = b.get_meta("t3_boxes")
		check(b.get_theme_stylebox("pressed") == boxes["pressed"] and b.get_theme_stylebox("pressed").content_margin_top > b.get_theme_stylebox("normal").content_margin_top,
			"%s well: the pressed art sits deeper (content shifts down)" % style)
		Kit.force_reduce_motion = false
		b.pressed.emit()
		check(b.get_meta("t3_press_hold", false) and b.get_theme_stylebox("normal") == boxes["pressed"], "%s well: a click holds the recessed press" % style)
		await _wait(Kit.PRESS_HOLD + 0.1)
		check(not b.get_meta("t3_press_hold", true) and b.get_theme_stylebox("normal") == boxes["normal"], "%s well: the press returns" % style)
		b.pressed.emit()
		Kit.force_reduce_motion = true
		b.pressed.emit()
		check(not b.get_meta("t3_press_hold", true) and b.get_theme_stylebox("normal") == boxes["normal"], "Reduce Motion: %s well press is instant" % style)
		Kit.force_reduce_motion = null
		b.queue_free()


func _check_calibrate() -> void:
	var r: Control = Kit.calibration_ring(1.0, 40.0, 0.0)
	stage.add_child(r)
	var tw := Kit.calibrate(r, 1.0, false)
	check(tw != null and r.lit_ticks() == 0, "calibrate starts dark")
	await _wait(Kit.CALIB_TIME * 0.5)
	check(r.lit_ticks() > 0 and r.lit_ticks() < r.TICKS, "calibrate lights ticks one step at a time (%d)" % r.lit_ticks())
	await _wait(Kit.CALIB_TIME + 0.15)
	check(r.lit_ticks() == r.TICKS, "calibrate reaches full")
	Kit.calibrate(r, 0.25, true)
	check(r.lit_ticks() == r.TICKS / 4, "Reduce Motion: calibrate is instant")
	r.queue_free()


# The setting path: a stand-in /root/Main with settings["reduce_motion"] = true turns every call instant with no rm passed.
func _check_setting() -> void:
	var s := GDScript.new()
	s.source_code = "extends Node\nvar settings := {\"reduce_motion\": true}\n"
	s.reload()
	var main := Node.new()
	main.set_script(s)
	main.name = "Main"
	root.add_child(main)
	var p := _box()
	check(Kit.reduce_motion_for(p), "the kit reads main.settings reduce_motion")
	check(Kit.enter(p, 1.0) == null and Kit.leave(p, 1.0) == null, "setting on: enter and leave are instant")
	var l := Label.new(); stage.add_child(l)
	check(Kit.readout(l, 9.0, 1.0, null, "%d", 1.0) == null and l.text == "9", "setting on: readout is instant")
	var b: Control = Kit.scar_bar(1.0); stage.add_child(b)
	check(b.set_value(0.2) == null, "setting on: no scar")
	var r: Control = Kit.calibration_ring(1.0); stage.add_child(r)
	check(Kit.calibrate(r) == null and r.lit_ticks() == r.TICKS, "setting on: calibrate is instant")
	main.settings["reduce_motion"] = false
	check(not Kit.reduce_motion_for(p), "setting off: motion plays")
	main.queue_free(); p.queue_free(); l.queue_free(); b.queue_free(); r.queue_free()
	await process_frame


func _inside(child: Control, outer: Rect2, what: String) -> void:
	var r := child.get_global_rect()
	check(outer.grow(0.5).encloses(r), "%s fits (%s in %s)" % [what, str(r), str(outer)])


func _check_frames(k: float, vs: Vector2) -> void:
	var screen := Control.new()
	screen.size = vs
	stage.add_child(screen)
	var row := HBoxContainer.new()
	row.position = Vector2(UiScale.px(48, k), UiScale.px(48, k))
	row.add_theme_constant_override("separation", UiScale.px(24, k))
	screen.add_child(row)
	var built := []
	for style in [Kit.IDENTITY, Kit.UTILITY]:
		var p := PanelContainer.new()
		Kit.frame(p, style, k)
		row.add_child(p)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", UiScale.px(10, k))
		p.add_child(v)
		var t := Label.new()
		t.text = "PINNED TARGET  VX-31 LANCER" if style == Kit.IDENTITY else "Settings  Reduce motion"
		t.add_theme_font_override("font", GS.sheet_name())
		t.add_theme_font_size_override("font_size", UiScale.px(24, k))
		v.add_child(t)
		v.add_child(Kit.tick_divider(k, style))
		var bar: Control = Kit.scar_bar(k, &"hull", 0.7)
		v.add_child(bar)
		var h := HBoxContainer.new()
		v.add_child(h)
		for word in ["FIRE", "HOLD"]:
			var b := Button.new(); b.text = word
			Kit.wire_press(b, style, k)
			h.add_child(b)
		var ro := Label.new(); v.add_child(ro)
		Kit.readout(ro, 87.0, k, true, "%d%%")
		built.append([p, [t, bar, h, ro]])
	var wedge := Kit.arc_wedge(k, 60.0, -60.0, 60.0, true)
	row.add_child(wedge)
	var ring := Kit.calibration_ring(k, 40.0, 0.5)
	row.add_child(ring)
	await process_frame
	await process_frame
	var screen_r := screen.get_global_rect()
	for pair in built:
		var p: PanelContainer = pair[0]
		var sb: StyleBox = p.get_theme_stylebox("panel")
		_inside(p, screen_r, "%s frame at k %.0f" % [p.get_meta("t3_style"), k])
		var content := Rect2(p.global_position + Vector2(sb.content_margin_left, sb.content_margin_top),
			p.size - Vector2(sb.content_margin_left + sb.content_margin_right, sb.content_margin_top + sb.content_margin_bottom))
		for c in pair[1]:
			_inside(c, content, "%s %s inside its frame at k %.0f" % [p.get_meta("t3_style"), c.get_class(), k])
		var tb: StyleBoxTexture = sb
		check(tb.texture_margin_left + tb.texture_margin_right < p.size.x and tb.texture_margin_top + tb.texture_margin_bottom < p.size.y,
			"%s frame corners fit at k %.0f" % [p.get_meta("t3_style"), k])
		for c in pair[1]:
			if c is Label:
				check(c.get_theme_font_size("font_size") >= UiScale.px(UiScale.MIN_TEXT, k), "text at or over the 17 px floor at k %.0f" % k)
	_inside(wedge, screen_r, "arc wedge at k %.0f" % k)
	_inside(ring, screen_r, "calibration ring at k %.0f" % k)
	screen.set_meta("k", k)
	if k == 1.0:
		set_meta("w1", (built[0][0] as Control).size.x)
	else:
		var w1: float = get_meta("w1", 0.0)
		var w2: float = (built[0][0] as Control).size.x
		check(w1 > 0.0 and absf(w2 / w1 - k) < 0.12, "the identity frame scales at %.2fx (%.0f vs %.0f)" % [k, w2, w1])
	screen.queue_free()
	await process_frame


# 5. The settings controls (issue 3892).
func _check_controls(k: float) -> void:
	if k == 1.0:
		for name in Kit.ICON_SPECS:
			var img: Image = Kit._image(name)
			var sz: Vector2 = Kit.ICON_SPECS[name]["size"]
			check(img != null and img.get_size() == Vector2i(sz * Kit.ART_SCALE), "%s icon is baked at 3x" % name)
			var tex := Kit.art_texture(name, 2.0)
			check(tex != null and tex.get_size() == (sz * 2.0).round(), "%s icon reports its design size times k" % name)
	var screen := VBoxContainer.new()
	screen.position = Vector2(UiScale.px(40, k), UiScale.px(40, k))
	screen.custom_minimum_size.x = UiScale.px(520, k)
	screen.add_theme_constant_override("separation", UiScale.px(8, k))
	stage.add_child(screen)
	var w := float(UiScale.px(220, k))
	var head := Kit.section_head("Sound and music", k)
	screen.add_child(head)
	var box := Button.new(); box.text = "FSR 2.2 Native AA"
	Kit.value(box, k)
	screen.add_child(Kit.setting_row("Battle AA", box, k, w))
	var off_box := Button.new(); off_box.text = "Off"
	Kit.value(off_box, k)
	off_box.disabled = true
	var dim_row := Kit.setting_row("World texture compression", off_box, k, w, null, Kit.ROW_PITCH, false)
	screen.add_child(dim_row)
	var sw := Kit.toggle_switch(true, k)
	screen.add_child(Kit.setting_row("Sound", sw, k, w))
	var sl := Kit.slider(k)
	sl.value = 0.8
	var pct := Label.new(); pct.text = "80%"
	screen.add_child(Kit.setting_row("Volume", sl, k, w, pct))
	var ran := [0]
	var hint := Kit.key_hint("Esc", "Back", k, func() -> void: ran[0] += 1)
	screen.add_child(hint)
	await process_frame
	await process_frame
	await process_frame
	# the value box: its chevron inside the face, clear of the longest value text, hidden when disabled
	var chev := box.get_node("NextChoice") as TextureRect
	var tw := box.get_theme_font("font").get_string_size(box.text, HORIZONTAL_ALIGNMENT_LEFT, -1, box.get_theme_font_size("font_size")).x
	_inside(chev, box.get_global_rect(), "value chevron at k %.0f" % k)
	check(chev.position.x >= (box.size.x + tw) * 0.5, "the chevron clears the centred value at k %.0f" % k)
	check(chev.texture != null and box.get_theme_font_size("font_size") >= UiScale.px(UiScale.MIN_TEXT, k), "value box text over the floor at k %.0f" % k)
	check(not (off_box.get_node("NextChoice") as Control).visible, "a disabled value box hides its chevron at k %.0f" % k)
	var dim_label: Label = (dim_row.get_meta("row") as HBoxContainer).get_child(0)
	check(dim_label.get_theme_color("font_color").is_equal_approx(Kit.colour(&"disabled")), "a disabled row dims its words at k %.0f" % k)
	check((dim_row.get_theme_stylebox("panel") as StyleBoxFlat).border_width_bottom == 0
		and (screen.get_child(1).get_theme_stylebox("panel") as StyleBoxFlat).border_width_bottom >= 1, "rows carry a hairline unless they end a section at k %.0f" % k)
	# the switch: knob in its slot, ember at the right when on, steel at the left when off; the words follow
	var slot := sw.get_node("Switch") as Control
	var knob := sw.get_node("Switch/Knob") as Control
	_inside(knob, slot.get_global_rect(), "switch knob (on) at k %.0f" % k)
	var on_x := knob.position.x
	check(sw.text == "On" and on_x > slot.size.x * 0.5 - knob.size.x * 0.5, "an on switch shows On with the knob at the right at k %.0f" % k)
	Kit.set_switch(sw, false)
	_inside(knob, slot.get_global_rect(), "switch knob (off) at k %.0f" % k)
	check(sw.text == "Off" and knob.position.x < on_x and (knob.get_theme_stylebox("panel") as StyleBoxTexture).texture != null, "an off switch shows Off with the knob at the left at k %.0f" % k)
	check(sw.get_theme_stylebox("normal").content_margin_left >= slot.size.x, "On and Off sit beside the slot, not over it at k %.0f" % k)
	# the slider: all kit art, track as tall as its box, nine ticks between the ends
	check(sl.get_theme_icon("tick") != null and sl.get_theme_icon("grabber") != null and sl.tick_count == Kit.SLIDER_TICKS and not sl.ticks_on_borders,
		"the slider draws the kit's ticks and thumb at k %.0f" % k)
	check(is_equal_approx(sl.get_theme_stylebox("slider").get_minimum_size().y, UiScale.px(12, k)), "the slider track is 12 design px tall at k %.0f" % k)
	check(pct.get_global_rect().end.x <= sl.global_position.x, "a slider's readout sits before its track at k %.0f" % k)
	# the key hint: keycap inside, a press runs it
	var cap := hint.find_child("T3Keycap", true, false) as Control
	check(cap != null, "the key hint has its keycap pill")
	if cap != null:
		_inside(cap, hint.get_global_rect(), "key hint keycap at k %.0f" % k)
	hint.pressed.emit()
	check(ran[0] == 1, "a key hint press runs its action at k %.0f" % k)
	check((head.get_child(1) as Control).custom_minimum_size.y >= UiScale.px(8, k) - 1, "the section head carries its fine tick rule at k %.0f" % k)
	screen.queue_free()
	await process_frame
