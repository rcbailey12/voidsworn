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
#   8. The tooltip group (issue 4663), stepped by hand: the first card waits, the next opens at once, the group goes cold
#      after its idle time, a press, a scrolled row, the keyboard and a teardown each close cleanly, and no row ever moves.
#      When the window loses the pointer or the focus nothing opens until the mouse moves, but the keyboard's card stays,
#      also with the pointer on that very row. A row's callbacks run whole, whatever the engine re-sends from inside them.
#      A row, its parent or the whole page moved in the tree keeps its cards; one that is freed is forgotten.
#   9. Its safe triangle: the near corners from every side, a diagonal to the card that wakes no row on the way, and a
#      pointer that stops, turns away, clicks or comes back. All of it with and without the keyboard's focus on the row.
#  10. Concentric corners share their centres at every UI scale; the baked hex chamfers are untouched.
#  11. The staged focus: the lens on the render server rises with the dim, starts from the owner's own blur, is shared by
#      stacked overlays and is handed back exactly; the camera node is never written to; Reduce Motion is instant; no
#      camera, an orthographic one, physical attributes and the Compatibility renderer get the dim alone; only live views
#      behind the overlay are touched.
#  12. A rolling figure (issue 4721): counts to exactly its value and never back, a rebuilt label carries on from the number
#      on the screen, settle ends it now, and a label settled, moved or freed on the way leaves nothing behind.
#  13. The tab bar: slides along one row, turns half way, survives rebuilt tabs, snaps on a resize and across rows.
#  14. A fold: only ever taller on the way open and shorter on the way shut, never past its full height, and the row under
#      it is clicked where it is drawn on every frame. The block's own flag flips in the click's frame.
#  15. A refusal: a click shakes and marks a blocked button, twenty quick ones leave it exactly home, and one with no room
#      or under Reduce Motion is only marked.
#  16. A hold (issue 4766) must be continuous and fires once, even when its handler steps it again.
#  17. Three hundred seeded walks compare each hold with the length of an unbroken press.
#  18. Offers keep their layout and only safe presses get through the deal. Sections 12 to 18 log no engine error.
# Run: godot --headless --path godot --script res://ui/theme/test/t3_kit_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")

var fails := 0
var finished := 0   # sections 12 to 18 that ran to their end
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
	_check_tips()
	await _check_tips_teardown()
	_check_tips_lost()
	_check_tips_keyboard()
	await _check_tips_moved()
	_check_safe_triangle()
	_check_far_edge()
	_check_trips()
	_check_twin_walks()
	_check_tip_walks()
	_check_concentric()
	await _check_stage()
	_check_stage_views()
	var errors := AllErrors.new()
	OS.add_logger(errors)
	Engine.time_scale = 0.25   # a quarter of the speed, so one slow frame on a busy PC cannot skip a whole motion
	await process_frame   # this frame still runs at full speed
	await _check_roll()
	await _check_tab_slide()
	await _check_fold()
	await _check_refuse()
	Engine.time_scale = 1.0
	await _check_hold()
	_check_hold_walks()
	await _check_deal()
	OS.remove_logger(errors)
	check(errors.read().is_empty(), "12 to 18: the engine logged no error (%s)" % [errors.read().slice(0, 3)])
	check(finished == 7, "sections 12 to 18 all ran to their end (%d of 7)" % finished)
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
	var say := func(v) -> String: return str(int(v))
	Kit.roll(l, {"n": 3.0}, "n", 8.0, say)
	check(l.text == "8" and not l.has_meta("t3_roll"), "setting on: a figure is there at once")
	var box := Control.new(); box.custom_minimum_size.y = 50.0; box.hide()
	var clip := Kit.fold(stage, box)
	Kit.set_fold(box, true)
	check(clip.share == 1.0, "setting on: a fold is open at once")
	var strip := HBoxContainer.new(); stage.add_child(strip)
	var tabs := _tabs(strip)
	var bar := Kit.tab_slide(strip)
	bar.to(tabs[0])
	await process_frame
	await process_frame
	bar.to(tabs[2])
	await process_frame
	await process_frame
	check(bar.bar == _under(tabs[2]), "setting on: the tab bar is there at once")
	var no := _blocked(1.0, Vector2(600, 600))
	Kit.refuse(no)
	check(_marked(no) and not no.offset_transform_enabled, "setting on: a refusal is only marked")
	main.settings["reduce_motion"] = false
	check(not Kit.reduce_motion_for(p), "setting off: motion plays")
	# switched on half way: what runs may finish, and what starts next is instant
	Kit.roll(l, {"n": 8.0}, "n", 90.0, say)
	Kit.set_fold(box, false)
	main.settings["reduce_motion"] = true
	check(await _until(func(): return l.text == "90" and not clip.visible), "setting on half way: the figure and the fold still end where they should")
	Kit.set_fold(box, true)
	check(clip.share == 1.0, "setting on half way: and the next fold is instant")
	for n in [clip, strip, no]: n.queue_free()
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


# ---------------------------------------------------------------- 8 and 9: the tooltip group and its safe triangle
# Three rows in a column with a card to their right. `move` pushes one mouse motion through the window, so the engine
# itself sends the rows their signals; `step` is one frame of the group's clock.
class Hover extends RefCounted:
	var host := Control.new()
	var rows: Array[Control] = []
	var card := Rect2(420, 200, 200, 120)
	var group: Kit.TooltipGroup
	var said: Array[String] = []
	var at := Vector2(2, 2)
	var shown := ""

	var echoes := false   # lighting a row and putting it out changes the cursor's shape, so the engine re-sends the mouse

	func _init(parent: Node, count := 3, from := Vector2(2, 2)) -> void:
		parent.add_child(host)
		host.size = Vector2(800, 800)
		group = Kit.tooltip_group(host, func() -> Rect2: return card if shown != "" else Rect2())
		group.manual = true
		at = from
		if from == Vector2(2, 2): move(at)
		for i in count:
			var row := Control.new()
			row.name = "ABCDEFGH"[i]
			row.position = Vector2(100, 200 + i * 60)
			row.size = Vector2(300, 52)
			host.add_child(row)
			rows.append(row)
			group.add(row, _open.bind(str(row.name)), _close.bind(str(row.name)), _say.bind("arm " + row.name), _say.bind("disarm " + row.name))

	func _say(words: String) -> void:
		said.append(words)
		if echoes: host.get_window().update_mouse_cursor_state()
	func _open(id: String) -> void: shown = id; said.append("open " + id)
	func _close(id: String) -> void:
		if shown == id: shown = ""
		said.append("close " + id)

	func move(to: Vector2) -> void:
		at = to
		var motion := InputEventMouseMotion.new()
		motion.position = to
		motion.global_position = to
		Input.parse_input_event(motion)   # through the whole input path, so the engine's own idea of the mouse agrees
		Input.flush_buffered_events()

	func step(sec: float) -> void: group.advance(sec)

	func press() -> void:
		for down in [true, false]:
			var click := InputEventMouseButton.new()
			click.button_index = MOUSE_BUTTON_LEFT
			click.pressed = down
			click.position = at
			click.global_position = at
			Input.parse_input_event(click)
			Input.flush_buffered_events()

	func under() -> Control:
		for row in rows:
			if row.is_visible_in_tree() and row.get_global_rect().has_point(at): return row
		return null

	# A straight sweep at `speed` px a second, one 60 Hz frame at a time; returns every card shown on the way.
	func sweep(to: Vector2, speed := 900.0) -> Array[String]:
		var seen: Array[String] = []
		while at != to:
			move(at.move_toward(to, speed / 60.0))
			step(1.0 / 60.0)
			if seen.is_empty() or seen.back() != shown: seen.append(shown)
		return seen

	func rest_on(i: int) -> void:
		move(rows[i].get_global_rect().get_center())
		step(Kit.TIP_INITIAL_DELAY + 0.001)

	func free_all() -> void: host.free()


func _check_tips() -> void:
	root.size = Vector2i(1920, 1080)
	var h := Hover.new(stage)
	var places := h.rows.map(func(r: Control) -> Rect2: return r.get_global_rect())
	h.move(h.rows[0].get_global_rect().get_center())
	check(h.said == ["arm A"] and h.shown == "", "8: a row lights as the pointer arrives, before any card (%s)" % [h.said])
	h.step(Kit.TIP_INITIAL_DELAY - 0.01)
	check(h.shown == "" and not h.group.is_warm(), "8: the first card in a group waits out the delay")
	h.step(0.02)
	check(h.shown == "A" and h.group.is_warm(), "8: the first card opens after %.2f s" % Kit.TIP_INITIAL_DELAY)
	h.said.clear()
	h.move(h.rows[1].get_global_rect().get_center())
	check(h.shown == "B" and h.said == ["close A", "disarm A", "arm B", "open B"], "8: the next row's card opens on the pointer's own event, after the last one closed (%s)" % [h.said])
	h.move(Vector2(20, 230))
	check(h.shown == "" and h.group.current() == null, "8: leaving the rows for open ground closes the card")
	h.step(Kit.TIP_RESET_DELAY - 0.01)
	h.move(h.rows[2].get_global_rect().get_center())
	check(h.shown == "C", "8: back inside %.2f s, the group is still warm" % Kit.TIP_RESET_DELAY)
	h.move(Vector2(20, 230))
	h.step(Kit.TIP_RESET_DELAY + 0.01)
	check(not h.group.is_warm() and not h.group.is_processing(), "8: %.2f s on no row and the group is cold, with nothing left running" % Kit.TIP_RESET_DELAY)
	h.move(h.rows[0].get_global_rect().get_center())
	check(h.shown == "", "8: a cold group waits again")
	h.step(0.1)
	h.move(Vector2(20, 230))
	h.step(0.3)
	h.move(h.rows[1].get_global_rect().get_center())
	check(h.shown == "" and not h.said.slice(-3).has("open A"), "8: a row crossed too fast opens nothing and warms nothing")
	# a press gets the card out of the way; the row keeps its light until the pointer goes
	h.step(0.3)
	h.said.clear()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	h.rows[1].gui_input.emit(press)
	h.step(1.0)
	check(h.shown == "" and h.said == ["close B"] and h.group.current() == h.rows[1], "8: a press closes the card, keeps the row lit and does not bring it back (%s)" % [h.said])
	h.move(h.rows[0].get_global_rect().get_center())
	h.move(h.rows[1].get_global_rect().get_center())
	check(h.shown == "B", "8: the card opens again when the pointer comes back")
	# a row that slides out from under a still pointer sends no exit
	h.rows[1].position.y += 400.0
	h.step(0.016)
	check(h.shown == "", "8: a row that scrolls away takes its card along")
	h.rows[1].position.y -= 400.0
	check(h.rows.map(func(r: Control) -> Rect2: return r.get_global_rect()) == places, "8: no row moved or grew at any step")
	# signals with no pointer behind them: the keyboard, or a screen showing a row itself
	h.move(Vector2(20, 230))
	h.step(1.0)
	h.rows[2].mouse_entered.emit()
	check(h.shown == "C", "8: a hover that did not come from the pointer opens at once")
	h.rows[2].mouse_exited.emit()
	check(h.shown == "", "8: and closes at once")
	h.rows[2].hide()
	h.group.show_now(h.rows[0])
	h.rows[0].hide()
	h.step(0.016)
	check(h.shown == "", "8: a hidden row drops its card")
	# another card is being read elsewhere on the screen: this one swaps with it
	h.rows[2].show()
	h.step(1.0)
	var elsewhere := [true]
	h.group.at_once = func() -> bool: return elsewhere[0]
	h.move(h.rows[2].get_global_rect().get_center())
	check(h.shown == "C", "8: a cold group with another card already up on the screen does not wait")
	h.move(Vector2(20, 230))
	h.step(1.0)
	elsewhere[0] = false
	h.move(h.rows[2].get_global_rect().get_center())
	check(h.shown == "", "8: and waits as usual once that card is gone")
	h.free_all()


func _check_tips_teardown() -> void:
	var h := Hover.new(stage)
	h.rest_on(0)
	h.said.clear()
	var kept := h.rows[0]
	h.host.remove_child(kept)
	check(h.shown == "" and h.said == ["close A", "disarm A"], "8: a row leaving the tree takes its card and its light with it (%s)" % [h.said])
	h.step(1.0)
	h.rest_on(1)
	h.said.clear()
	var outside := Control.new()
	stage.add_child(outside)
	h.group.add(outside, h._open.bind("X"), h._close.bind("X"))
	h.group.free()
	check(h.shown == "" and h.said == ["close B", "disarm B"], "8: the group puts out its card and the row's light on the way out (%s)" % [h.said])
	check([outside, h.rows[1], kept].all(func(row: Control) -> bool: return row.mouse_entered.get_connections().is_empty() and row.gui_input.get_connections().is_empty() and row.tree_exiting.get_connections().is_empty()), "8: a freed group leaves no wire on any row, in the tree or out of it")
	outside.free()
	# letting go of a row can move the pointer on from inside the callback (the engine re-sends the mouse on a cursor change)
	var n := Hover.new(stage)
	n.group.add(n.rows[0], n._open.bind("A"), n._close.bind("A"), Callable(), n.move.bind(Vector2(20, 230)))
	n.rest_on(0)
	n.move(n.rows[1].get_global_rect().get_center())
	n.step(0.016)
	check(n.shown == "" and n.group.current() == null, "8: a row the pointer has already left by the time its turn comes never opens (%s)" % n.shown)
	n.free_all()
	kept.free()
	h.host.free()
	# keyboard focus holds a card the pointer leaves
	var f := Hover.new(stage, 1)
	f.rows[0].focus_mode = Control.FOCUS_ALL
	f.group.add(f.rows[0], f._open.bind("A"), f._close.bind("A"), Callable(), Callable(), true)
	f.rows[0].grab_focus()
	check(f.shown == "A", "8: keyboard focus opens the card with no wait")
	f.move(f.rows[0].get_global_rect().get_center())
	f.move(Vector2(20, 230))
	f.step(0.5)
	check(f.shown == "A", "8: the pointer passing over a focused row does not take its card")
	f.rows[0].release_focus()
	check(f.shown == "", "8: the card goes with the focus")
	f.free_all()
	# the game's own clock: real seconds, whatever the battle's time scale
	var r := Hover.new(stage)
	r.group.manual = false
	Engine.time_scale = 0.1
	var began := Time.get_ticks_msec()
	r.move(r.rows[0].get_global_rect().get_center())
	while r.shown == "" and Time.get_ticks_msec() - began < 4000:
		await process_frame
	var took := (Time.get_ticks_msec() - began) / 1000.0
	Engine.time_scale = 1.0
	check(r.shown == "A" and took >= Kit.TIP_INITIAL_DELAY - 0.02 and took < 2.0, "8: slowed time does not slow a hover (%.2f s at a tenth of the speed)" % took)
	r.free_all()


# A row or a whole page that is only moved keeps its cards. One that is freed, in whatever way, is forgotten.
func _moved_rows() -> Hover:
	var h := Hover.new(stage)
	var box := Control.new()
	h.host.add_child(box)
	box.size = h.host.size
	for row in h.rows:
		row.focus_mode = Control.FOCUS_ALL
		var id := str(row.name)
		h.group.add(row, h._open.bind(id), h._close.bind(id), h._say.bind("arm " + id), h._say.bind("disarm " + id), true)
		row.reparent(box)
	return h


# The rows whose own card opens, with the pointer and then with the keyboard's focus.
func _answering(h: Hover) -> String:
	var got := ""
	for by in ["pointer", "focus"]:
		for row in h.rows:
			if not is_instance_valid(row) or not row.is_inside_tree(): continue
			h.move(Vector2(20, 230))
			h.step(Kit.TIP_RESET_DELAY + 0.01)
			if by == "pointer": h.move(row.get_global_rect().get_center())
			else: row.grab_focus()
			h.step(Kit.TIP_INITIAL_DELAY + 0.001)
			got += h.shown
			if h.shown != row.name: got += "?"
			row.release_focus()
	h.move(Vector2(20, 230))
	h.step(Kit.TIP_RESET_DELAY + 0.01)
	h.said.clear()
	return got


func _check_tips_moved() -> void:
	for what in ["one row", "their parent", "their parent, put back later", "the whole page", "the whole page, put back later"]:
		for state in ["idle", "waiting", "open", "open with the focus", "on the way to its card"]:
			var h := _moved_rows()
			var box: Control = h.rows[0].get_parent()
			check(_answering(h) == "ABCABC", "8: every row answers before the move")
			if state == "open with the focus": h.rows[0].grab_focus()
			elif state != "idle": h.move(Vector2(330, 250))
			if state.begins_with("o"): h.step(Kit.TIP_INITIAL_DELAY + 0.001)
			if state == "on the way to its card": h.move(Vector2(345, 262))
			check(h.shown == ("A" if state.begins_with("o") else "") and h.group.is_holding() == (state == "on the way to its card"), "8: the first row is %s" % state)
			h.said.clear()
			var place := Control.new()
			stage.add_child(place)
			var moving: Control = h.rows[0] if what == "one row" else (box if what.begins_with("their") else h.host)
			var home := moving.get_parent()
			if what.ends_with("later"):
				home.remove_child(moving)
				check(h.shown == "" and h.group.current() == null, "8: %s out of the tree, no card is up (%s)" % [what, state])
				await process_frame
				await process_frame
				home.add_child(moving)
			else: moving.reparent(place)
			var closed := h.said.duplicate()
			check(closed.count("close A") == int(state != "idle") and closed.count("disarm A") == int(state != "idle") and not closed.has("open A"), "8: moving %s closes the card once (%s: %s)" % [what, state, closed])
			await process_frame
			h.move(Vector2(20, 230))
			check(_answering(h) == "ABCABC" and h.group._triggers.size() == 3, "8: every row still answers the pointer and the focus after %s moved (%s)" % [what, state])
			h.rest_on(0)
			h.press()
			check(h.shown == "", "8: and a press still closes it (%s, %s)" % [what, state])
			h.move(Vector2(20, 230))
			h.rest_on(1)
			h.said.clear()
			root.notify_mouse_exited()
			check(h.said == ["close B", "disarm B"], "8: and so does a lost window, once (%s, %s: %s)" % [what, state, h.said])
			if moving != h.host: moving.free()
			h.free_all()
			place.free()
	for way in ["queue_free", "free", "parent queue_free", "parent free", "taken out, then free", "moved, then queue_free"]:
		for state in ["idle", "open", "waiting its turn", "waiting its turn behind the focus"]:
			var h := _moved_rows()
			var parent := Control.new()
			h.host.add_child(parent)
			h.rows[1].reparent(parent)
			await process_frame
			var ears := h.group.get_incoming_connections().size()
			if state == "open": h.rest_on(1)
			if state.begins_with("waiting"):
				if state.ends_with("focus"): h.rows[0].grab_focus()
				h.card = Rect2(420, 200, 200, 300)
				h.move(Vector2(330, 250))
				h.step(Kit.TIP_INITIAL_DELAY + 0.001)
				h.move(Vector2(345, 268))
				check(h.shown == "A" and h.group.is_holding() and h.under() == h.rows[1], "8: the second row waits its turn")
			var row := h.rows[1]
			var id := row.get_instance_id()
			match way:
				"queue_free":
					row.queue_free()
					parent.remove_child(row)
					check(not h.group._triggers.has(id) and row.mouse_entered.get_connections().is_empty() and row.tree_exiting.get_connections().is_empty(), "8: a row on its way to be freed is forgotten as it leaves the tree (%s)" % state)
				"free": row.free()
				"parent queue_free": parent.queue_free()
				"parent free": parent.free()
				"taken out, then free":
					parent.remove_child(row)
					await process_frame
					row.free()
				"moved, then queue_free":
					row.reparent(h.host)
					row.queue_free()
			for i in 3: await process_frame
			check(way == "taken out, then free" or not h.group._triggers.has(id), "8: and one freed any other way a frame later, with no hover to remind the group (%s, %s)" % [way, state])
			h.rows.remove_at(1)
			if state.begins_with("waiting"):
				h.step(Kit.TIP_DWELL + 0.01)
				check(h.shown == ("A" if state.ends_with("focus") else ""), "8: the trip it was waiting on ends, and only the keyboard's card stays (%s, %s: '%s')" % [way, state, h.shown])
				h.rows[0].release_focus()
			h.move(Vector2(20, 230))
			h.step(Kit.TIP_DWELL + 0.01)
			h.step(Kit.TIP_RESET_DELAY + 0.01)
			check(not is_instance_id_valid(id) and h.shown == "" and h.group.current() == null and not h.group.is_processing(), "8: a freed row leaves no card up and nothing running (%s, %s)" % [way, state])
			check(h.group._triggers.size() == 2 and not h.group._triggers.has(id) and h.group.get_incoming_connections().size() == ears - 6, "8: and the group has forgotten it (%s, %s: %d rows, %d ears of %d)" % [way, state, h.group._triggers.size(), h.group.get_incoming_connections().size(), ears])
			check(_answering(h) == "ACAC", "8: its neighbours still answer (%s, %s)" % [way, state])
			h.free_all()
	# a row on its way out whose goodbye moves the pointer off it and back: it does not light again
	for way in ["moved", "freed"]:
		var h := _moved_rows()
		var a := h.rows[0]
		h.group.add(a, h._open.bind("A"), h._close.bind("A"), h._say.bind("arm A"), func() -> void:
			h._say("disarm A")
			h.move(Vector2(20, 230))
			h.move(a.get_global_rect().get_center()))
		h.rest_on(0)
		h.said.clear()
		if way == "moved": a.reparent(h.host)
		else: a.queue_free()
		await process_frame
		check(h.said == ["close A", "disarm A"] and h.shown == "" and h.group.current() == null, "8: a row on its way out never lights again (%s: %s)" % [way, h.said])
		h.free_all()
	# a row freed while its page is out of the tree
	var out := _moved_rows()
	stage.remove_child(out.host)
	out.rows[1].free()
	out.rows.remove_at(1)
	stage.add_child(out.host)
	check(out.group._triggers.size() == 2 and _answering(out) == "ACAC", "8: a page put back without one of its rows forgets that row and keeps the others")
	out.free_all()


# Counts the mouse events a script's _input hears.
class Ear extends Node:
	var heard := 0

	func _input(event: InputEvent) -> void:
		if event is InputEventMouse: heard += 1


func _lose_window(way: String) -> void:
	if way in ["focus", "focus, then note"]: root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	if way == "focus": return
	if way == "focus, then note": way = "note"
	# Windows sends "exit": the rows' own exits, the window's signal, then the notification. Each half must do alone too.
	if way != "note": root.notify_mouse_exited()
	if way != "signal": root.propagate_notification(Node.NOTIFICATION_WM_MOUSE_EXIT)


func _check_tips_lost() -> void:
	var ear := Ear.new()
	stage.add_child(ear)
	var h := Hover.new(stage)
	h.move(h.rows[0].get_global_rect().get_center())
	ear.heard = 0
	h.rows[0].hide()
	h.rows[0].show()
	h.said.clear()
	root.update_mouse_cursor_state()
	var echoed := h.said.duplicate()
	check(echoed == ["arm A"] and ear.heard == 0, "8: the engine repeating the mouse's place enters a row, but no script's _input hears it (%s, %d)" % [echoed, ear.heard])
	h.move(h.at + Vector2(1, 0))
	check(ear.heard == 1, "8: a real move is heard (%d)" % ear.heard)
	ear.free()
	h.free_all()
	for way in ["focus", "note", "signal", "exit"]:
		# the keyboard's card stays, wherever the pointer was; the pointer's goes, and comes back when the mouse moves
		for pointed in ["elsewhere", "on another row"]:
			h = Hover.new(stage)
			h.rows[0].focus_mode = Control.FOCUS_ALL
			h.group.add(h.rows[0], h._open.bind("A"), h._close.bind("A"), h._say.bind("arm A"), h._say.bind("disarm A"), true)
			if pointed == "on another row": h.rest_on(1)
			h.rows[0].grab_focus()
			_lose_window(way)
			root.update_mouse_cursor_state()
			for i in 60: h.step(0.016)
			check(h.shown == "A" and h.group.current() == h.rows[0], "8: a card the keyboard holds stays when the window is lost (%s), the pointer %s" % [way, pointed])
			h.move(h.at + Vector2(1, 0))
			h.step(1.0)
			check(h.shown == ("B" if way in ["signal", "exit"] and pointed == "on another row" else "A"), "8: and a pointer that moves on where it was does not take it (%s, %s)" % [way, pointed])
			h.rows[0].release_focus()
			h.free_all()
		h = Hover.new(stage)
		h.rest_on(0)
		h.said.clear()
		_lose_window(way)
		_lose_window(way)   # and once more: the notification can follow the signal, or the focus follow the pointer
		check(h.said == ["close A", "disarm A"], "8: a lost window closes the card and puts the row out once (%s: %s)" % [way, h.said])
		h.group.show_now(h.rows[2])
		check(h.shown == "C", "8: the keyboard still opens a card meanwhile (%s)" % way)
		h.group.dismiss()
		h.step(Kit.TIP_RESET_DELAY + 0.01)
		h.move(h.at + Vector2(1, 0))
		check(h.shown == "" and h.group.current() == h.rows[0], "8: the mouse moves again on the same row: it lights at once (%s)" % way)
		h.step(Kit.TIP_INITIAL_DELAY + 0.001)
		check(h.shown == "A", "8: and its card waits as usual (%s)" % way)
		# the page is rebuilt with the pointer away: its new group must not take the engine's word for a hover either
		_lose_window(way)
		h.free_all()
		h = Hover.new(stage, 0)   # makes no rows yet, and moves the mouse to a corner
		h.free_all()
		h = Hover.new(stage)
		h.rest_on(1)
		var at := h.at
		_lose_window(way)
		h.free_all()
		var page := Hover.new(stage, 3, at)
		root.update_mouse_cursor_state()
		for i in 60: page.step(0.016)
		check(page.said.is_empty() and page.group.current() == null, "8: a page rebuilt while the window is lost opens nothing (%s: %s)" % [way, page.said])
		page.move(at + Vector2(1, 0))
		page.step(Kit.TIP_INITIAL_DELAY + 0.001)
		check(page.shown == "B", "8: until the mouse moves on it (%s: %s)" % [way, page.shown])
		page.free_all()
	# a row crossed and left again while another says goodbye
	h = Hover.new(stage)
	h.group.add(h.rows[0], h._open.bind("A"), h._close.bind("A"), h._say.bind("arm A"), func() -> void:
		h._say("disarm A")
		h.move(h.rows[2].get_global_rect().get_center())
		h.move(Vector2(20, 230)))
	h.rest_on(0)
	h.said.clear()
	h.move(h.rows[1].get_global_rect().get_center())
	h.step(0.016)
	check(h.said == ["close A", "disarm A"] and h.shown == "", "8: a row the pointer has crossed and left by then never lights (%s)" % [h.said])
	h.free_all()
	# a callback that takes the whole page out, with the pointer moving on in the same breath
	h = Hover.new(stage)
	var page_host := h.host
	h.group.add(h.rows[0], h._open.bind("A"), h._close.bind("A"), h._say.bind("arm A"), func() -> void:
		h._say("disarm A")
		h.move(h.rows[2].get_global_rect().get_center())
		stage.remove_child(page_host))
	h.rest_on(0)
	h.said.clear()
	h.move(h.rows[1].get_global_rect().get_center())
	h.rows[1].mouse_entered.emit()
	check(h.said == ["close A", "disarm A"] and h.group.current() == null, "8: a row whose goodbye takes the page out lights nothing after it (%s)" % [h.said])
	h.free_all()
	# hovered before the page is on the screen: a group with no window yet says nothing and breaks nothing
	var early := Control.new()
	var early_row := Control.new()
	stage.add_child(early_row)
	var early_group := Kit.tooltip_group(early)
	early_group.add(early_row, Callable(), Callable())
	early_row.mouse_entered.emit()
	check(early_group.current() == null, "8: a group outside the tree takes no hover")
	early.free()
	early_row.free()
	# the pointer moves on from inside each callback in turn: that callback ends before the next row hears a thing
	for step in ["arm", "open", "close", "disarm"]:
		h = Hover.new(stage)
		var said := h.said
		var calls := {}
		for what in ["arm", "open", "close", "disarm"]:
			calls[what] = func() -> void:
				said.append(what + " A")
				if what in ["open", "close"]: h.shown = "A" if what == "open" else ""
				if what == step: h.move(h.rows[2].get_global_rect().get_center())
				said.append(what + "ed A")
		h.group.add(h.rows[0], calls["open"], calls["close"], calls["arm"], calls["disarm"])
		h.rest_on(0)
		h.move(h.rows[1].get_global_rect().get_center() if step in ["close", "disarm"] else h.at)
		for i in 3: h.step(0.016)
		var whole := range(0, said.size() - 1).all(func(i: int) -> bool: return not said[i].ends_with(" A") or said[i].get_slice(" ", 0).ends_with("ed") or said[i + 1] == said[i].replace(" ", "ed "))
		whole = whole and said.find("arm C") > said.find("disarmed A")
		check(whole and said.count("arm A") == said.count("disarm A") and h.group.current() == h.rows[2], "8: a pointer that moves on inside a row's %s waits for it to end, then lights its own row (%s)" % [step, said])
		h.step(Kit.TIP_INITIAL_DELAY)
		check(h.shown == "C", "8: and that row's card is the one that opens (%s: '%s')" % [step, h.shown])
		h.free_all()


# Tab opens a card and the pointer then comes onto that same control: the card is still the keyboard's. The two kinds are
# wired as the Shipyard wires them.
func _check_tips_keyboard() -> void:
	for kind in ["gun row", "stat tile"]:
		for way in ["focus", "note", "focus, then note", "signal", "exit"]:
			var h := _focused_row(Callable() if kind == "stat tile" else func() -> void: pass)
			h.move(h.rows[0].get_global_rect().get_center())
			h.step(0.016)
			h.said.clear()
			_lose_window(way)
			var on_its_way := h.group.is_holding()
			root.update_mouse_cursor_state()
			for i in 60: h.step(0.016)
			check(h.rows[0].has_focus() and h.shown == "A" and h.said.is_empty() and not on_its_way, "8: a %s opened with Tab keeps its card with the pointer on it when the window is lost (%s: %s)" % [kind, way, h.said])
			root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
			h.move(h.at + Vector2(1, 0))
			h.move(Vector2(20, 230))
			h.step(1.0)
			check(h.shown == "A" and h.said.is_empty(), "8: and when the pointer moves off it afterwards (%s, %s: %s)" % [kind, way, h.said])
			h.rows[0].release_focus()
			check(h.shown == "" and h.said == ["close A"] and h.group.current() == null, "8: the card then goes with the focus, once (%s, %s: %s)" % [kind, way, h.said])
			h.step(Kit.TIP_RESET_DELAY + 0.01)
			check(not h.group.is_warm() and not h.group.is_processing(), "8: and the group cools (%s, %s)" % [kind, way])
			h.free_all()
	# the same card, met by the pointer in other ways
	var back := _focused_row()
	back.move(back.rows[1].get_global_rect().get_center())
	check(back.shown == "B", "8: another row under the pointer takes the card from a focused one")
	back.move(back.rows[0].get_global_rect().get_center())
	_lose_window("focus")
	check(back.shown == "A" and back.rows[0].has_focus(), "8: back on the focused row, its card is the keyboard's again and stays when the window is lost")
	back.free_all()
	var scrolled := _focused_row()
	scrolled.move(scrolled.rows[0].get_global_rect().get_center())
	scrolled.rows[0].position.y += 400.0
	scrolled.step(0.016)
	check(scrolled.shown == "A", "8: a focused row that scrolls out from under the pointer keeps its card")
	scrolled.free_all()
	for way in ["focus", "note"]:
		var pressed := _focused_row(Callable(), true)
		pressed.move(pressed.rows[0].get_global_rect().get_center())
		pressed.press()
		check(pressed.shown == "" and pressed.group.current() == pressed.rows[0], "8: a press on a focused row closes its card and leaves the row lit")
		pressed.said.clear()
		_lose_window(way)
		check(pressed.said == ["close A", "disarm A"] and pressed.group.current() == null, "8: with its card closed the row's light has only the pointer, and goes with the window (%s: %s)" % [way, pressed.said])
		pressed.move(pressed.at + Vector2(1, 0))
		check(pressed.group.current() == pressed.rows[0], "8: and comes back when the mouse moves on the row again (%s)" % way)
		pressed.press()
		pressed.said.clear()
		pressed.move(Vector2(20, 230))
		check(pressed.said == ["close A", "disarm A"] and pressed.rows[0].has_focus(), "8: a pressed row goes out when the pointer leaves it, focused or not (%s)" % [pressed.said])
		pressed.free_all()
		# a row the keyboard could open but is not on (any gun row under the pointer): the pointer's alone
		var hovered := _focused_row()
		hovered.rows[0].release_focus()
		hovered.rest_on(0)
		check(hovered.shown == "A" and not hovered.rows[0].has_focus(), "8: the pointer opens a card the keyboard has left")
		_lose_window(way)
		check(hovered.shown == "" and hovered.group.current() == null, "8: which goes with the window (%s)" % way)
		hovered.free_all()
		# a control that has the focus but was not added with it (the map's route rows): its card is only ever the pointer's
		var plain := Hover.new(stage)
		plain.rows[0].focus_mode = Control.FOCUS_ALL
		plain.rows[0].grab_focus()
		plain.rest_on(0)
		check(plain.shown == "A" and plain.rows[0].has_focus(), "8: the pointer opens the card of a focused control the keyboard does not open")
		_lose_window(way)
		check(plain.shown == "" and plain.group.current() == null, "8: and it goes with the window (%s)" % way)
		plain.free_all()


# Three rows with the keyboard on the first and its card open.
func _focused_row(arm := Callable(), lights := false) -> Hover:
	var h := Hover.new(stage)
	h.rows[0].focus_mode = Control.FOCUS_ALL
	h.group.add(h.rows[0], h._open.bind("A"), h._close.bind("A"), arm, h._say.bind("disarm A") if lights else Callable(), true)
	h.rows[0].grab_focus()
	check(h.shown == "A" and h.group.current() == h.rows[0], "8: the keyboard opens the first row's card")
	return h


func _check_safe_triangle() -> void:
	const Tips := Kit.TooltipGroup
	var card := Rect2(400, 200, 200, 100)
	for row: Array in [
		["left of it", Vector2(100, 250), Vector2(400, 200), Vector2(400, 300)],
		["right of it", Vector2(900, 250), Vector2(600, 200), Vector2(600, 300)],
		["above it", Vector2(500, 50), Vector2(400, 200), Vector2(600, 200)],
		["below it", Vector2(500, 700), Vector2(400, 300), Vector2(600, 300)],
		["off its upper left corner", Vector2(100, 50), Vector2(600, 200), Vector2(400, 300)],
		["off its lower right corner", Vector2(900, 700), Vector2(400, 300), Vector2(600, 200)],
	]:
		var got := Tips.near_corners(row[1], card)
		check(got.has(row[2]) and got.has(row[3]), "9: the near corners seen from %s are the two its outline ends at (%s)" % [row[0], got])
	var apex := Vector2(100, 250)
	check(Tips.in_safe_triangle(Vector2(250, 250), apex, card) and Tips.in_safe_triangle(Vector2(250, 226), apex, card) and Tips.in_safe_triangle(Vector2(250, 274), apex, card), "9: points between the apex and both corners are safe")
	check(not Tips.in_safe_triangle(Vector2(250, 220), apex, card) and not Tips.in_safe_triangle(Vector2(250, 280), apex, card) and not Tips.in_safe_triangle(Vector2(60, 250), apex, card), "9: points past either edge or behind the apex are not")
	check(Tips.in_safe_triangle(Vector2(550, 290), apex, card), "9: the card itself is safe")
	# the trip: from row A down and right across B to a card that hangs low
	var h := Hover.new(stage)
	h.card = Rect2(420, 200, 200, 300)
	h.rest_on(0)
	h.move(Vector2(330, 250))
	h.step(0.016)
	h.said.clear()
	var seen := h.sweep(Vector2(500, 380))
	check(seen == ["A"] and h.said.is_empty(), "9: a diagonal to the card keeps it open and wakes no row on the way (%s, %s)" % [seen, h.said])
	h.step(2.0)
	check(h.shown == "A", "9: resting on the card keeps it open")
	h.move(Vector2(500, 700))
	h.step(0.016)
	check(h.shown == "", "9: leaving the card for open ground closes it")
	# straight down the list: every row in turn, none held back
	h.rest_on(0)
	seen = h.sweep(h.rows[2].get_global_rect().get_center())
	check(seen.filter(func(s: String) -> bool: return s != "") == ["A", "B", "C"], "9: straight down the list opens each row in turn (%s)" % [seen])
	h.move(h.rows[1].get_global_rect().get_center())
	h.step(0.016)
	check(h.shown == "B", "9: a jump from row to row is never taken for a trip to the card")
	# changing one's mind on the way
	h.move(h.rows[0].get_global_rect().get_center())
	h.move(Vector2(330, 250))
	h.step(0.016)
	h.move(Vector2(345, 268))
	h.step(0.016)
	check(h.shown == "A" and h.group.is_holding(h.rows[0]), "9: on row B, still travelling, A's card stays")
	h.step(Kit.TIP_DWELL - 0.03)
	check(h.shown == "A", "9: a short pause on the way is not a change of mind")
	h.step(0.05)
	check(h.shown == "B" and not h.group.is_holding(), "9: stopping on B for %.2f s opens B with no further wait" % Kit.TIP_DWELL)
	h.move(h.rows[0].get_global_rect().get_center())
	h.move(Vector2(330, 250))
	h.step(0.016)
	h.move(Vector2(345, 268))
	h.step(0.016)
	h.move(Vector2(300, 285))
	h.step(0.016)
	check(h.shown == "B", "9: turning away from the card opens the row under the pointer at once")
	h.move(h.rows[0].get_global_rect().get_center())
	h.move(Vector2(330, 250))
	h.step(0.016)
	h.move(Vector2(345, 268))
	h.move(Vector2(330, 245))
	h.step(1.0)
	check(h.shown == "A" and not h.group.is_holding(), "9: back on its own row, the card simply stays")
	h.move(Vector2(345, 268))
	h.shown = ""   # the screen took the card away under the pointer
	h.step(0.016)
	check(h.shown == "B", "9: with no card left to reach, the row under the pointer has its turn")
	h.move(h.rows[0].get_global_rect().get_center())
	h.move(Vector2(330, 250))
	h.step(0.016)
	h.move(Vector2(345, 268))
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	h.rows[1].gui_input.emit(press)
	h.step(0.5)
	check(h.shown == "" and h.group.current() == null, "9: a click on a row crossed on the way ends the trip with no card in its way")
	for way in ["hidden", "taken out"]:
		h.rest_on(0)
		h.move(Vector2(330, 250))
		h.step(0.016)
		h.move(Vector2(345, 268))
		var held := h.shown == "A" and h.group.is_holding()
		if way == "hidden": h.rows[0].hide()
		else: h.host.remove_child(h.rows[0])
		h.step(0.016)
		check(held and h.shown == "B", "9: when the open card's row is %s, the row under the pointer has its turn (%s)" % [way, h.shown])
		h.rows[0].show()
	h.rows[0].free()
	h.free_all()
	# turning round on the way, and leaving the window: both end the trip on the mouse's own event
	h = Hover.new(stage)
	h.rest_on(0)
	h.move(Vector2(330, 250))
	h.move(Vector2(390, 262))
	h.move(Vector2(390 - Kit.TIP_SLOP * 0.5, 262))
	check(h.shown == "A" and h.group.is_holding(), "9: a tremble of the hand is not a turn")
	h.move(Vector2(360, 262))
	check(h.shown == "B" and not h.group.is_holding(), "9: turning back onto B opens B on the pointer's own event (%s)" % h.shown)
	h.move(h.rows[0].get_global_rect().get_center())
	h.move(h.card.position + Vector2(30, 30))
	h.step(1.0)
	h.move(Vector2(h.card.position.x - Kit.TIP_SLOP * 2.0, 230))
	check(h.shown == "A", "9: from the card back over open ground to its own row, the card does not blink")
	h.move(h.card.position + Vector2(30, 30))
	h.step(1.0)
	root.notify_mouse_exited()
	check(h.shown == "" and h.group.current() == null, "9: a pointer that leaves the window from the card takes the card with it")
	h.step(Kit.TIP_RESET_DELAY + 0.01)
	check(not h.group.is_warm() and not h.group.is_processing(), "9: and the group cools down")
	h.free_all()


# A row's far edges are not part of it. A pointer that came by an event nobody else heard and leaves on that very pixel has
# still come nearer the card.
func _check_far_edge() -> void:
	for scrap in [Vector2(300, 52), Vector2(0.5, 0.5)]:
		var h := Hover.new(stage)
		h.rows[0].size = scrap
		h.group.set_process_input(false)
		h.move(h.rows[0].position + scrap * 0.5)
		h.group.set_process_input(true)
		h.step(Kit.TIP_INITIAL_DELAY + 0.001)
		check(h.shown == "A", "9: the row opens (%s)" % scrap)
		h.move(Vector2(h.rows[0].position.x + scrap.x, 226) if scrap.x > 1.0 else h.rows[0].position + Vector2(1, 1))
		h.step(0.016)
		check(h.under() == null and h.shown == "A" and h.group.is_holding(), "9: leaving a row on its far edge's own pixel is a trip to the card (%s: '%s')" % [scrap, h.shown])
		check(h.rows[0].get_global_rect().has_point(h.group._apex), "9: and the trip is measured from a point on the row (%s in %s)" % [h.group._apex, h.rows[0].get_global_rect()])
		h.free_all()


# The trip from a row to its card belongs to the pointer, whoever opened the card: the same paths with the pointer alone and
# with the keyboard's focus on the row, however the two came together there.
const MET := ["the pointer alone", "Tab, then the pointer", "Tab, then the pointer at rest", "the pointer, then Tab", "Tab before the card opens", "another row and back",
	"a click, away and back", "Tab, the focus lost and back", "Tab, the window left and back"]


func _met(how: String) -> Hover:
	var h := Hover.new(stage)
	h.card = Rect2(420, 200, 200, 300)
	h.rows[0].focus_mode = Control.FOCUS_ALL
	h.group.add(h.rows[0], h._open.bind("A"), h._close.bind("A"), h._say.bind("arm A"), h._say.bind("disarm A"), true)
	if how.begins_with("Tab") and how != "Tab before the card opens" or how == "another row and back": h.rows[0].grab_focus()
	if how == "another row and back": h.move(h.rows[1].get_global_rect().get_center())
	if how == "a click, away and back":
		h.rest_on(0)
		h.press()
		check(h.shown == "" and h.group.current() == h.rows[0] and h.rows[0].has_focus(), "9: a click on a row takes the focus and closes its card")
		h.move(Vector2(20, 230))
	if how.ends_with("lost and back") or how.ends_with("left and back"):
		h.move(Vector2(200, 230))
		_lose_window("focus" if how.contains("focus") else "exit")
	h.move(Vector2(330, 250))   # one event on the row, and no more
	if not how in ["Tab, then the pointer", "Tab before the card opens"]: h.step(Kit.TIP_INITIAL_DELAY + 0.001)
	if how in ["the pointer, then Tab", "Tab before the card opens"]: h.rows[0].grab_focus()
	check(h.shown == "A" and h.rows[0].has_focus() == (how != MET[0]), "9: the first row's card is open (%s)" % how)
	h.said.clear()
	return h


func _check_trips() -> void:
	for how: String in MET:
		var focused := how != MET[0]
		var h := _met(how)
		h.move(Vector2(345, 268))
		h.step(0.016)
		check(h.shown == "A" and h.group.is_holding(h.rows[0]) and h.under() == h.rows[1], "9: on row B, on the way to A's card, the card stays (%s: '%s')" % [how, h.shown])
		var seen := h.sweep(Vector2(500, 300))
		h.step(2.0)
		check(seen == ["A"] and h.said.is_empty() and h.shown == "A", "9: the whole way there and while it is read, no other row wakes (%s: %s, %s)" % [how, seen, h.said])
		h.move(Vector2(700, 30))
		h.step(0.016)
		check(h.shown == ("A" if focused else "") and not h.group.is_holding(), "9: off the card onto open ground it stays for the keyboard alone (%s: '%s')" % [how, h.shown])
		h.move(h.rows[2].get_global_rect().get_center())
		check(h.shown == "C", "9: and with the trip over the next row opens at once (%s: '%s')" % [how, h.shown])
		h.free_all()
		# each way a trip can end on the row it is crossing
		h = _met(how)
		h.move(Vector2(345, 268))
		h.step(Kit.TIP_DWELL - 0.03)
		check(h.shown == "A", "9: a short pause on the way keeps the card (%s)" % how)
		h.step(0.05)
		check(h.shown == "B" and not h.group.is_holding(), "9: stopping on B opens B (%s: '%s')" % [how, h.shown])
		h.free_all()
		h = _met(how)
		h.move(Vector2(345, 268))
		h.move(Vector2(300, 285))
		check(h.shown == "B", "9: turning away opens the row under the pointer on that event (%s: '%s')" % [how, h.shown])
		h.free_all()
		h = _met(how)
		h.move(Vector2(390, 262))
		h.move(Vector2(360, 262))
		check(h.shown == "B", "9: and so does turning back (%s: '%s')" % [how, h.shown])
		h.free_all()
		h = _met(how)
		h.move(Vector2(345, 268))
		h.move(Vector2(330, 245))
		h.step(1.0)
		check(h.shown == "A" and h.said.is_empty() and not h.group.is_holding(), "9: back on its own row the card never blinked (%s: %s)" % [how, h.said])
		h.move(Vector2(345, 268))
		h.step(0.016)
		check(h.shown == "A" and h.group.is_holding(), "9: and it can set out again (%s: '%s')" % [how, h.shown])
		h.press()
		h.step(0.5)
		check(h.shown == "" and h.group.current() == null, "9: a click on the row it crosses ends the trip with no card in its way (%s: '%s')" % [how, h.shown])
		h.free_all()
		h = _met(how)
		h.move(Vector2(410, 262))   # open ground between the rows and the card
		h.step(0.016)
		check(h.shown == "A" and h.group.is_holding(), "9: open ground on the way is part of it (%s)" % how)
		h.step(Kit.TIP_DWELL + 0.01)
		check(h.shown == ("A" if focused else "") and not h.group.is_holding(), "9: resting there ends the trip, and only the keyboard's card stays (%s: '%s')" % [how, h.shown])
		h.free_all()
		# a screen uses up the event that brings the pointer back onto its row: the way out from there is still a trip
		h = _met(how)
		h.move(Vector2(20, 230))
		h.step(0.016)
		h.group.set_process_input(false)
		h.move(Vector2(390, 240))
		h.group.set_process_input(true)
		h.step(0.016)
		h.move(Vector2(410, 262))
		h.step(0.016)
		check(h.shown == "A" and h.group.is_holding(), "9: a trip that sets out after an event nobody else heard is as safe (%s: '%s')" % [how, h.shown])
		h.free_all()
		# the focus goes while the pointer is on its way: the card goes with it, and the row under the pointer has its turn
		if focused:
			h = _met(how)
			h.move(Vector2(345, 268))
			h.rows[0].release_focus()
			h.step(0.016)
			check(h.shown == "B", "9: when the focus leaves on the way, the row under the pointer has its turn (%s: '%s')" % [how, h.shown])
			h.free_all()
		else:   # and the focus arrives on the way
			for to: Vector2 in [Vector2(345, 268), Vector2(500, 260)]:
				h = _met(how)
				h.move(Vector2(345, 268))
				h.move(to)
				h.rows[0].grab_focus()
				h.step(0.016)
				check(h.shown == "A" and h.said.is_empty() and h.group.is_holding(), "9: Tab onto the row whose card the pointer is going to changes nothing (%s)" % [h.said])
				h.move(Vector2(700, 30))
				h.step(0.016)
				check(h.shown == "A", "9: but the card is the keyboard's when the pointer leaves it ('%s')" % h.shown)
				h.free_all()
			h = _met(how)
			h.shown = ""   # the screen took its card away and told nobody
			h.rows[0].grab_focus()
			check(h.shown == "A", "9: the focus brings back a card the screen had hidden ('%s')" % h.shown)
			h.free_all()
		# the window is lost on the way: the trip is over, and what the keyboard holds stays
		for way in ["focus", "note", "focus, then note", "signal", "exit"]:
			for to: Vector2 in [Vector2(345, 268), Vector2(500, 260)]:
				h = _met(how)
				h.move(Vector2(345, 268))
				h.move(to)
				h.step(0.016)
				check(h.shown == "A" and h.group.is_holding(), "9: on the way when the window is lost (%s, %s)" % [how, way])
				_lose_window(way)
				root.update_mouse_cursor_state()
				for i in 60: h.step(0.016)
				check(h.shown == ("A" if focused else "") and not h.group.is_holding() and not h.said.has("arm B"), "9: a window lost on the way to the card leaves only the keyboard's (%s, %s: '%s' %s)" % [how, way, h.shown, h.said])
				root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
				h.free_all()


# The same random path twice, once with the pointer alone and once with the keyboard's focus on the third of five rows. With no
# waits the two must agree on every step: the same row's card, and the same answer to "is the pointer on its way to it".
# They may differ in one way: where the pointer alone would have no card, the focused row keeps the one it has open.
func _check_twin_walks() -> void:
	var dice := RandomNumberGenerator.new()
	var faults: Array[String] = []
	var trips := 0
	var kept := 0
	for walk in 60:
		var told: Array[Array] = []
		for focused in [false, true]:
			dice.seed = hash("twin %d" % walk)
			var h := Hover.new(stage, 5)
			h.card = Rect2(420, 260, 200, 200) if walk % 2 == 0 else Rect2(10, 180, 80, 300)
			h.group.initial_delay = 0.0
			var own := h.rows[2]
			if focused: own.focus_mode = Control.FOCUS_ALL
			h.group.add(own, h._open.bind("C"), h._close.bind("C"), Callable(), Callable(), true)
			if focused: own.grab_focus()
			var tale: Array = []
			var expect := "C"   # what the focused walk has to show, told from the pointer's own walk
			for turn in 40:
				var path: Array[Vector2] = []
				var does := dice.randi() % 12
				if does < 3: path = [own.get_global_rect().position + Vector2(dice.randf_range(5.0, 295.0), dice.randf_range(2.0, 50.0))]
				elif does < 8:
					var to := h.card.position + h.card.size * Vector2(dice.randf(), dice.randf())
					var from := h.at
					for i in dice.randi_range(1, 12):
						from = from.move_toward(to, dice.randf_range(3.0, 40.0))
						path.append(from)
				elif does < 10: path = [Vector2(dice.randf_range(2.0, 780.0), dice.randf_range(150.0, 560.0))]
				elif does == 10: path = [h.at]
				else: path = [h.at, h.at]   # the window is lost, then the mouse moves again where it was
				var way: String = ["focus", "note", "signal", "exit"][dice.randi() % 4]
				for i in path.size():
					var closes: bool = does == 10 and (h.shown != "" or h.under() == own)
					if does == 10: h.press()
					elif does == 11 and i == 0: _lose_window(way)
					else: h.move(path[i])
					h.step(dice.randf_range(0.0, 0.04))
					tale.append([h.shown, h.group.is_holding(), closes])
			if focused:
				for i in tale.size():
					var alone: Array = told[0][i]
					if alone[0] != "": expect = alone[0]
					elif alone[2] or expect != "C": expect = ""   # a press closed it, or it was another row's and went with the pointer
					if tale[i][0] != expect or (alone[0] != "" and tale[i][1] != alone[1]):
						faults.append("walk %d step %d: '%s' (on its way %s), the pointer alone '%s' (%s), wanted '%s'" % [walk, i, tale[i][0], tale[i][1], alone[0], alone[1], expect])
						break
					trips += int(tale[i][1] and tale[i][0] == "C")
					kept += int(alone[0] == "" and expect == "C")
				own.release_focus()
			told.append(tale)
			h.free_all()
	check(faults.is_empty(), "9: %d twin walks, with and without the keyboard's focus, take the same trips (%d differ: %s)" % [60, faults.size(), faults.slice(0, 3)])
	check(trips > 200 and kept > 200, "9: the twin walks met what they are for (%d steps on the way from the focused row, %d with only the keyboard's card)" % [trips, kept])


# Random walks (seeded, so the same every run): drifts, jumps, trips to the card, presses, rows that hide or scroll, and
# a window that loses the pointer or the focus, in half of them with the engine re-sending the mouse from inside each row's
# callbacks. While the window is lost nothing opens. After every step at most one row is lit, at most one card is up, and the card belongs
# to the lit row. A pointer that comes to rest has the card of the row under it, or none. One that has turned back from
# the card never stands on a row while another row's card is up.
func _check_tip_walks() -> void:
	const CARDS := [Rect2(420, 200, 200, 120), Rect2(420, 420, 240, 160), Rect2(10, 180, 80, 200), Rect2(150, 40, 220, 120), Rect2(420, 60, 180, 90)]
	var dice := RandomNumberGenerator.new()
	var faults: Array[String] = []
	var held := 0
	var rests := 0
	var up_at_rest := 0
	var turns := 0
	var lost := 0
	for walk in 120:
		dice.seed = hash("walk %d" % walk)
		var h := Hover.new(stage, 5)
		h.card = CARDS[walk % CARDS.size()]
		h.echoes = walk % 2 == 1
		var lit := ""
		var up := ""
		var pressed: Control = null   # its card stays away until the pointer leaves it
		var from_row: Control = null   # the row whose card the pointer has left, and the nearest it has come to it since
		var nearest := INF
		for turn in 60:
			var path: Array[Vector2] = []
			var does := dice.randi() % 10
			match does:
				0: path = [h.at + Vector2.from_angle(dice.randf() * TAU) * dice.randf_range(1.0, 40.0)]
				1, 2: path = [h.rows[dice.randi() % 5].get_global_rect().get_center() + Vector2(dice.randf_range(-160.0, 160.0), dice.randf_range(-30.0, 30.0))]
				3, 4, 5:
					var to := h.card.position + h.card.size * Vector2(dice.randf(), dice.randf())
					var from := h.at
					for i in dice.randi_range(1, 14):
						from = from.move_toward(to, dice.randf_range(3.0, 40.0))
						path.append(from)
					if dice.randi() % 2 == 0: path.append(from.lerp(h.at, dice.randf_range(0.2, 0.9)))   # and part of the way back
				6:
					h.press()
					pressed = h.under()
				7:
					if h.group.current() != null and dice.randi() % 2 == 0: h.group.current().hide()
					else: for row in h.rows: row.show()
				8:
					var by := dice.randf_range(-70.0, 70.0)
					for row in h.rows: row.position.y += by
				9:
					var way: String = ["focus", "note", "signal", "exit"][dice.randi() % 4]
					lost += int(h.group.current() != null)
					_lose_window(way)
					for i in dice.randi_range(1, 40):
						if h.shown != "" or h.group.current() != null: faults.append("walk %d turn %d: '%s' up in a lost window (%s)" % [walk, turn, h.shown, way])
						if dice.randi() % 4 == 0: root.update_mouse_cursor_state()
						h.step(1.0 / 60.0)
			if path.is_empty(): path = [h.at]
			for to in path:
				var was := h.under()
				var held_by := h.group.current()
				if held_by != from_row or was == held_by: nearest = INF
				from_row = held_by
				h.move(to.clamp(Vector2.ONE, Vector2(790, 790)))
				if h.under() != was or was == null or does >= 7: pressed = null
				var on := h.under()
				if held_by != null and on != held_by:
					var gap := h.at.distance_to(h.at.clamp(h.card.position, h.card.end))
					if on != null and gap > nearest + Kit.TIP_SLOP + 1.0:
						turns += 1
						if h.group.current() != on: faults.append("walk %d turn %d: back on '%s' with the card of '%s'" % [walk, turn, on.name, h.shown])
					nearest = minf(nearest, gap)
				h.step(dice.randf_range(0.0, 0.03))
				held += int(h.group.is_holding())
			if does >= 7:   # whatever moved under the pointer, start the next turn from open ground
				h.move(Vector2(795, 795))
			if dice.randi() % 3 == 0:
				for i in 30: h.step(1.0 / 60.0)
				rests += 1
				up_at_rest += int(h.shown != "")
				var want := "" if h.under() == null or h.under() == pressed else str(h.under().name)
				if h.shown != want and not (h.shown != "" and h.card.has_point(h.at)):
					faults.append("walk %d turn %d: at rest on '%s' with the card of '%s'" % [walk, turn, want, h.shown])
			for words in h.said:
				var id := words.get_slice(" ", 1)
				match words.get_slice(" ", 0):
					"arm":
						if lit != "": faults.append("walk %d turn %d: %s lit over %s" % [walk, turn, id, lit])
						lit = id
					"disarm": lit = "" if lit == id else lit
					"open":
						if up != "" or lit != id: faults.append("walk %d turn %d: %s opened over '%s' with '%s' lit" % [walk, turn, id, up, lit])
						up = id
					"close": up = "" if up == id else up
			h.said.clear()
			if up != h.shown or h.group.is_open() != (up != "") or (h.group.current() == null and lit != ""):
				faults.append("walk %d turn %d: '%s' up, '%s' lit, the group on %s" % [walk, turn, up, lit, h.group.current()])
		h.free_all()
	check(faults.is_empty(), "9: %d random walks keep one lit row and its one card (%d faults, first: %s)" % [120, faults.size(), faults.slice(0, 2)])
	check(held > 500 and rests > 500 and up_at_rest > 100 and turns > 50 and lost > 100, "9: the walks held a card %d times, turned back %d times, lost the window with a row lit %d times and rested %d times, %d of them on a card" % [held, turns, lost, rests, up_at_rest])


# ---------------------------------------------------------------- 10: concentric corners
func _check_concentric() -> void:
	check(Kit.concentric_radius(6.0, 10.0) == 16.0 and Kit.concentric_radius(16.0, -10.0) == 6.0 and Kit.concentric_radius(4.0, -10.0) == 0.0, "10: the outer radius is the inner radius plus the gap, inward too, and never below a sharp corner")
	var inner := StyleBoxFlat.new()
	inner.set_corner_radius(CORNER_TOP_LEFT, 6)
	inner.set_corner_radius(CORNER_TOP_RIGHT, 12)
	inner.set_corner_radius(CORNER_BOTTOM_RIGHT, 3)
	for k: float in [0.6, 0.9, 1.0, 1.3, 1.5, 2.2]:
		var box := Kit.concentric_box(inner, 9.0, k, Color.BLACK, Color.WHITE, 1.0)
		var shared := true
		for corner: int in [CORNER_TOP_LEFT, CORNER_TOP_RIGHT, CORNER_BOTTOM_RIGHT]:
			# the distance from the outer edge to the arc's centre, seen from the outer box and through the inner one
			shared = shared and is_equal_approx(box.get_corner_radius(corner), box.get_margin(SIDE_LEFT) + inner.get_corner_radius(corner))
		check(shared, "10: k %.1f: each outer arc shares its inner arc's centre" % k)
		check(box.get_corner_radius(CORNER_BOTTOM_LEFT) == 0, "10: k %.1f: a square inner corner keeps a square outer one" % k)
	var flush := Kit.concentric_box(inner, -4.0, 1.0, Color.BLACK, Color.WHITE, -3.0)
	check(flush.get_margin(SIDE_LEFT) == 0.0 and flush.get_corner_radius(CORNER_TOP_LEFT) == 6, "10: a negative gap is no gap")
	check(flush.border_width_left == 0 and flush.border_width_bottom == 0, "10: a negative edge is no edge (%d)" % flush.border_width_left)
	check(inner.get_corner_radius(CORNER_TOP_LEFT) == 6 and inner.get_margin(SIDE_LEFT) == 0.0, "10: the inner box is read, never changed")
	for name: String in Kit.ART_SPECS:
		if not Kit.ART_SPECS[name].get("tile", false) and not Kit.art_box(name, 1.0) is StyleBoxTexture:
			check(false, "10: %s is still the baked hex-chamfer art" % name)
	check(Kit.frame_box(Kit.IDENTITY, 1.0) is StyleBoxTexture and Kit.frame_box(Kit.UTILITY, 1.0) is StyleBoxTexture, "10: the kit's frames keep their baked 60-degree chamfers")


# ---------------------------------------------------------------- 11: stage the focus
class Backdrop extends RefCounted:
	var box := Node.new()
	var world := Node3D.new()
	var camera := Camera3D.new()
	var sent := {}   # camera instance id -> the attributes the render server was last given

	func _init(parent: Node) -> void:
		parent.add_child(box)
		box.add_child(world)
		world.add_child(camera)
		camera.current = true

	func overlay(rm: Variant = false) -> Control:
		var panel := Control.new()
		panel.size = Vector2(1920, 1080)
		box.add_child(panel)
		stage_on(panel, rm)
		return panel

	func stage_on(panel: Node, rm: Variant = false) -> Kit.StageFocus:
		var s := Kit.stage_focus(panel, rm)
		s.manual = true
		s.renderer = "forward_plus"
		s.lens_sent.connect(func(cam: Camera3D, attributes: CameraAttributes) -> void: sent[cam.get_instance_id()] = attributes)
		s.advance(0.0)
		return s

	func last(cam: Camera3D = null) -> CameraAttributes: return sent.get((cam if cam != null else camera).get_instance_id())
	func lens(cam: Camera3D = null) -> CameraAttributesPractical: return Kit.StageFocus.lens_on(cam if cam != null else camera)

	func view(parent: Node, area: Rect2, mode := SubViewport.UPDATE_ALWAYS) -> Camera3D:
		var holder := SubViewportContainer.new()
		holder.stretch = true
		holder.position = area.position
		holder.size = area.size
		var vp := SubViewport.new()
		vp.own_world_3d = true
		var cam := Camera3D.new()
		vp.add_child(cam)
		holder.add_child(vp)
		parent.add_child(holder)
		vp.render_target_update_mode = mode   # after entering: the container switches its viewport on as it appears
		cam.current = true
		return cam


func _settings_of(lens: CameraAttributes) -> Dictionary:
	var out := {}
	for p in lens.get_property_list():
		if int(p["usage"]) & PROPERTY_USAGE_STORAGE:
			out[p["name"]] = lens.get(p["name"])
	return out


func _check_stage() -> void:
	var b := Backdrop.new(root)
	var panel := b.overlay()
	var s := Kit.stage_focus(panel)
	check(panel.get_child_count() == 0 and panel.get_child_count(true) == 1 and Kit.stage_focus(panel) == s, "11: one stage per overlay, out of the way of its own children")
	var scrim := ColorRect.new()
	scrim.color = Color(0, 0, 0, 0.55)
	panel.add_child(scrim)
	s.dim(scrim)
	check(scrim.self_modulate.a == 0.0 and s.level() == 0.0, "11: the dim starts from nothing")
	s.advance(Kit.STAGE_TIME * 0.5)
	var half := b.lens().dof_blur_amount
	var whole := Kit.StageFocus.amount_for(b.camera, Kit.STAGE_BLUR)
	check(half > 0.0 and half < whole and scrim.self_modulate.a > 0.0 and scrim.self_modulate.a < 1.0, "11: blur and dim rise together (%.3f, %.2f)" % [half, scrim.self_modulate.a])
	s.advance(Kit.STAGE_TIME)
	check(b.last() == b.lens() and b.lens().dof_blur_far_enabled and is_equal_approx(b.lens().dof_blur_amount, whole) and scrim.self_modulate.a == 1.0, "11: %.2f s later the picture is out of focus" % Kit.STAGE_TIME)
	check(b.camera.attributes == null and scrim.color == Color(0, 0, 0, 0.55), "11: the camera node and the scrim's colour are never written to")
	panel.free()
	check(b.sent.has(b.camera.get_instance_id()) and b.last() == null and not b.camera.has_meta(Kit.StageFocus.LENS), "11: closing gives the camera back with no attributes, as it was")

	# a camera whose owner already drives a lens
	var own := CameraAttributesPractical.new()
	own.exposure_multiplier = 1.4
	own.dof_blur_far_enabled = true
	own.dof_blur_far_distance = 90.0
	own.dof_blur_far_transition = 40.0
	own.dof_blur_amount = 0.075
	own.dof_blur_near_enabled = true
	own.dof_blur_near_distance = 3.0
	b.camera.attributes = own
	var before := _settings_of(own)
	panel = b.overlay()
	s = Kit.stage_focus(panel)
	check(b.lens() != own and is_equal_approx(b.lens().dof_blur_far_distance, 90.0) and is_equal_approx(b.lens().dof_blur_amount, 0.075), "11: the pull starts from the owner's own blur, so nothing jumps")
	s.advance(1.0)
	check(is_equal_approx(b.lens().exposure_multiplier, 1.4) and b.lens().dof_blur_near_enabled and is_equal_approx(b.lens().dof_blur_near_distance, 3.0) and is_equal_approx(b.lens().dof_blur_amount, 0.075) and b.lens().dof_blur_far_distance < 1.0, "11: staged, the picture keeps the owner's exposure and near blur and never gets sharper than it was")
	own.exposure_multiplier = 0.7   # the owner's cut goes on under the menu
	s.advance(0.016)
	check(is_equal_approx(b.lens().exposure_multiplier, 0.7), "11: what the owner changes meanwhile shows the same frame")
	b.camera.attributes = null   # and an owner that takes its lens off leaves nothing of it on the picture
	s.advance(0.016)
	check(is_equal_approx(b.lens().exposure_multiplier, 1.0) and not b.lens().dof_blur_near_enabled and b.lens().dof_blur_far_enabled, "11: an owner that takes its lens off meanwhile leaves none of its settings behind")
	b.camera.attributes = own
	own.exposure_multiplier = 1.4
	panel.free()
	check(b.camera.attributes == own and b.last() == own and _settings_of(own) == before, "11: closing hands back the owner's very lens with every setting as it was")

	# Settings over Pause, closed in either order
	for first_out in [0, 1]:
		var panels := [b.overlay(), null]
		Kit.stage_focus(panels[0]).advance(1.0)
		var full := b.lens().dof_blur_far_distance
		panels[1] = b.overlay()
		check(is_equal_approx(b.lens().dof_blur_far_distance, full) and Kit.stage_focus(panels[1]).level() == 1.0, "11: a second overlay starts at the blur already up")
		panels[first_out].free()
		check(b.last() == b.lens() and b.lens() != null and is_equal_approx(b.lens().dof_blur_far_distance, full), "11: with one of the two gone (%d) the picture holds" % first_out)
		panels[1 - first_out].free()
		check(b.last() == own and b.lens() == null, "11: the last one out gives the lens back")

	# the scene leaves the tree while two overlays share its lens
	var pair := [b.overlay(), b.overlay()]
	for panel_n: Node in pair: Kit.stage_focus(panel_n).advance(1.0)
	var home := b.camera.get_parent()
	home.remove_child(b.camera)
	b.sent.clear()
	pair[0].free()
	check(b.sent.is_empty() and Kit.StageFocus.amount_for(b.camera, 1.0) == 0.0 and b.lens() != null, "11: a camera out of the tree is sent no new lens, and the overlay still up keeps its hold")
	pair[1].free()
	check(b.last() == own and b.lens() == null and b.camera.attributes == own, "11: the last one out gives a detached camera its lens back too")
	home.add_child(b.camera)
	b.camera.current = true

	# a host that starts with nothing open
	panel = Control.new()
	panel.size = Vector2(1920, 1080)
	b.box.add_child(panel)
	s = Kit.stage_focus(panel, false, false)
	check(not s.on and b.lens() == null and s._views.is_empty(), "11: a stage that starts off looks for no picture and touches no camera")
	b.stage_on(panel)
	s.on = true
	s.advance(1.0)
	check(b.lens() != null, "11: and works once it is switched on")
	panel.free()

	# hidden, shown, switched off
	panel = b.overlay()
	s = Kit.stage_focus(panel)
	s.advance(1.0)
	panel.hide()
	s.advance(0.016)
	check(b.last() == own and s.level() == 0.0, "11: a hidden overlay lets go")
	s.through_hide = true
	s.advance(1.0)
	check(b.last() == b.lens() and b.lens() != null, "11: unless another panel is standing in for it")
	s.on = false
	s.advance(0.016)
	check(b.last() == own and not s.is_processing() and not node_added.is_connected(s._on_node_added), "11: a stage switched off runs nothing")
	s.on = true
	s.advance(1.0)
	check(b.last() == b.lens() and b.lens() != null, "11: and comes back when switched on")

	# the camera changes hands, and goes, while staged
	var other := Camera3D.new()
	b.world.add_child(other)
	other.current = true
	s.advance(0.016)
	check(b.last() == own and b.lens() == null and b.last(other) == b.lens(other) and b.lens(other) != null, "11: the blur follows the camera in use and frees the last one")
	other.free()
	b.camera.current = true
	s.advance(0.016)
	check(b.last() == b.lens() and b.lens() != null, "11: a camera freed under the menu is no trouble")
	panel.free()
	check(b.last() == own, "11: and its successor comes back whole")

	# Reduce Motion
	panel = b.overlay(true)
	check(Kit.stage_focus(panel).level() == 1.0, "11: Reduce Motion has it all in the opening frame")
	panel.free()
	Kit.force_reduce_motion = true
	panel = b.overlay(null)
	check(Kit.stage_focus(panel).level() == 1.0, "11: also when it is read from the player's setting")
	Kit.force_reduce_motion = null
	panel.free()

	# where the blur has no place, the dim still does its work
	var physical := CameraAttributesPhysical.new()
	for why: String in ["the Compatibility renderer", "an orthographic camera", "physical attributes", "no camera"]:
		b.sent.clear()
		panel = Control.new()
		b.box.add_child(panel)
		if why == "an orthographic camera": b.camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		if why == "physical attributes": b.camera.attributes = physical
		if why == "no camera": b.camera.current = false
		scrim = ColorRect.new()
		panel.add_child(scrim)
		s = Kit.stage_focus(panel, false)
		s.manual = true
		s.renderer = "gl_compatibility" if why == "the Compatibility renderer" else "forward_plus"
		s.advance(0.0)   # the opening step ran before the renderer had its stand-in name
		s.lens_sent.connect(func(cam: Camera3D, attributes: CameraAttributes) -> void: b.sent[cam.get_instance_id()] = attributes)
		s.dim(scrim)
		s.advance(1.0)
		check(b.sent.is_empty() and b.lens() == null and scrim.self_modulate.a == 1.0, "11: %s: dim only, no lens" % why)
		panel.free()
		b.camera.projection = Camera3D.PROJECTION_PERSPECTIVE
		b.camera.attributes = own
		b.camera.current = true

	# a CanvasLayer overlay with the game paused, on its own clock
	var menu := CanvasLayer.new()
	menu.layer = 60
	b.box.add_child(menu)
	s = b.stage_on(menu)
	s.manual = false
	paused = true
	var began := Time.get_ticks_msec()
	while s.level() < 1.0 and Time.get_ticks_msec() - began < 4000:
		await process_frame
	check(s.level() == 1.0, "11: the pull finishes while the game is paused")
	paused = false
	menu.visible = false
	await process_frame
	await process_frame
	check(b.last() == own, "11: a menu layer that is put away lets go")
	menu.free()
	b.box.free()


# The other pictures: 3D views drawn inside the interface (the sector map, the shipyard's bay).
func _check_stage_views() -> void:
	root.size = Vector2i(1920, 1080)
	var b := Backdrop.new(root)
	var layer := CanvasLayer.new()
	layer.layer = 20
	b.box.add_child(layer)
	var page := Control.new()
	page.size = root.get_visible_rect().size
	layer.add_child(page)
	var all := Rect2(Vector2.ZERO, page.size)
	var map := b.view(page, all)
	var portrait := b.view(page, Rect2(0, 0, 120, 90))
	var still := b.view(page, all, SubViewport.UPDATE_ONCE)
	var parked := b.view(page, all, SubViewport.UPDATE_DISABLED)
	var dialog := Control.new()
	dialog.size = page.size
	layer.add_child(dialog)
	var inside := b.view(dialog, all)
	var after := Control.new()
	layer.add_child(after)
	var in_front := b.view(after, all)
	var above := CanvasLayer.new()
	above.layer = 40
	b.box.add_child(above)
	var over := b.view(above, all)
	var s := b.stage_on(dialog)
	s.advance(1.0)
	check(b.lens(map) != null and b.lens() != null, "11: the live view behind a dialog goes out of focus with the main picture")
	var at_1080 := b.lens().dof_blur_amount
	root.size = Vector2i(3840, 2160)
	s.advance(0.016)
	check(is_equal_approx(at_1080, Kit.STAGE_BLUR) and is_equal_approx(b.lens().dof_blur_amount, at_1080 * 2.0), "11: a 4K picture is blurred over twice the pixels, so it looks as soft as at 1080 (%.3f, %.3f)" % [at_1080, b.lens().dof_blur_amount])
	root.size = Vector2i(1920, 1080)
	check(b.lens(portrait) == null and b.lens(still) == null and b.lens(parked) == null, "11: a small portrait, a one-shot picture and a parked view are left alone")
	check(b.lens(inside) == null and b.lens(in_front) == null and b.lens(over) == null, "11: a view inside the dialog, after it or on a higher layer stays sharp")
	var late := b.view(page, all)
	s.advance(0.016)
	check(b.lens(late) != null, "11: a view that arrives while the dialog is up joins in")
	var holder := map.get_viewport().get_parent()
	var watched: int = s._views.size()
	for i in 3: holder.reparent(b.box if i % 2 == 0 else page)
	holder.reparent(page)
	page.move_child(holder, 0)
	s.advance(0.016)
	check(s._views.size() == watched and b.lens(map) != null, "11: a view that moves to another parent is watched once (%d, %d)" % [watched, s._views.size()])
	holder.hide()
	s.advance(0.016)
	check(b.lens(map) == null and b.lens(late) != null, "11: a view that is put away is let go")
	dialog.free()
	check([map, late, b.camera].all(func(c: Camera3D) -> bool: return b.lens(c) == null and b.last(c) == null), "11: closing the dialog gives every picture back")
	b.box.free()


# ---------------------------------------------------------------- issue 4721: figures, tabs, folds and refusals
class AllErrors extends Logger:   # Logger calls come from any thread, so the count has a lock
	var _lock := Mutex.new()
	var _said := PackedStringArray()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor: bool, error_type: int, _traces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING: return
		_lock.lock()
		_said.append("%s at %s:%d" % [rationale if rationale != "" else code, file, line])
		_lock.unlock()

	func read() -> PackedStringArray:
		_lock.lock()
		var copy := _said.duplicate()
		_lock.unlock()
		return copy


# Waits for a state, never for a guessed time. each runs once a frame on the way.
func _until(done: Callable, each := Callable(), limit_ms := 3000) -> bool:
	var began := Time.get_ticks_msec()
	while not done.call():
		if Time.get_ticks_msec() - began > limit_ms: return false
		await process_frame
		if each.is_valid(): each.call()
	return true


func _click_at(at: Vector2, down_only := false, now := true) -> void:   # now false: it is heard with the next frame's events, as a real one is
	for down in ([true] if down_only else [true, false]):
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		Input.parse_input_event(e)
	if now: Input.flush_buffered_events()


# ---------------------------------------------------------------- 12: a changed figure counts to its new value
func _check_roll() -> void:
	Kit.force_reduce_motion = false
	var say := func(v) -> String: return "%d cr" % int(v)
	var seen := {}
	var l := Label.new()
	stage.add_child(l)
	Kit.roll(l, seen, "credits", 900.0, say, &"money")
	check(l.text == "900 cr" and not l.has_meta("t3_roll") and l.self_modulate == Color.WHITE, "12: a first showing prints at once")
	Kit.roll(l, seen, "credits", 650.0, say, &"money")
	check(l.text == "900 cr" and l.offset_transform_visual_only and l.offset_transform_scale.x > 1.0 and l.offset_transform_scale.x < 1.1 and l.self_modulate == Kit.colour(&"money"),
		"12: a changed figure starts from the old value with one light pulse in its own colour (%.2f)" % l.offset_transform_scale.x)
	var read := {}
	var walk := {"before": 900, "back": false}
	var ended := await _until(func(): return not l.has_meta("t3_roll"), func():
		walk.back = walk.back or l.text.to_int() > walk.before
		walk.before = l.text.to_int()
		read[l.text] = true)
	check(ended and l.text == "650 cr" and seen["credits"] == 650.0 and not walk.back and read.size() >= 4, "12: it counts down to exactly 650 and never back (%d values)" % read.size())
	check(l.self_modulate == Color.WHITE and l.offset_transform_scale == Vector2.ONE and not l.offset_transform_enabled and not l.has_meta("t3_roll_end"), "12: nothing is left on the label")
	# an order lands half way and the whole yard is rebuilt around a new label
	Kit.roll(l, seen, "credits", 1050.0, say)
	await _until(func(): return l.text != "650 cr")
	var shown := l.text
	l.free()
	var next := Label.new()
	next.text = "1050 cr"
	Kit.roll(next, seen, "credits", 1050.0, say)
	stage.add_child(next)
	check(shown != "650 cr" and shown != "1050 cr" and next.text == shown and next.has_meta("t3_roll"), "12: a rebuilt label carries on from %s (got %s)" % [shown, next.text])
	# out of the tree and back, as _sync_head_layout moves the yard's head
	stage.remove_child(next)
	var parked := next.text
	await process_frame
	await process_frame
	var held := next.text == parked
	stage.add_child(next)
	check(held and await _until(func(): return next.text == "1050 cr"), "12: a figure moved in the tree waits outside it (%s) and ends inside it" % parked)
	Kit.roll(next, seen, "credits", 200.0, say)
	Kit.settle(next)
	check(next.text == "200 cr" and seen["credits"] == 200.0 and not next.has_meta("t3_roll"), "12: settle prints the true value now")
	Kit.settle(next)
	check(next.text == "200 cr", "12: settling a still figure changes nothing")
	Kit.roll(next, seen, "credits", 12.5, func(v) -> String: return str(v), &"", true)
	check(next.text == "12.5" and not next.has_meta("t3_roll") and not next.offset_transform_enabled and next.self_modulate == Color.WHITE, "12: under Reduce Motion the figure is there at once, fraction and all")
	# a hull is written rounded up, and a repair can start and end between two whole numbers
	var hull := func(v) -> String: return str(ceili(v))
	for row: Array in [[100.2, 101.0, 101, 101], [100.3, 117.8, 101, 118], [117.8, 100.3, 118, 101]]:
		seen["hull"] = row[0]
		Kit.roll(next, seen, "hull", row[1], hull)
		var opened := next.text
		var ends := [next.text.to_int()]
		await _until(func(): return not next.has_meta("t3_roll"), func(): ends.append(next.text.to_int()))
		ends.sort()
		check(opened == str(row[2]) and ends[0] == 101 and ends[-1] == maxi(row[2], row[3]) and next.text == str(row[3]) and seen["hull"] == row[1], "12: a hull from %s to %s starts at %s and never leaves its two ends (%d to %d)" % [row[0], row[1], opened, ends[0], ends[-1]])
	# the order that changes a figure rebuilds its screen first: those long frames are no part of the count
	Engine.time_scale = 1.0
	var order := Button.new()
	order.size = Vector2(120, 40)
	stage.add_child(order)
	order.pressed.connect(func():
		Kit.roll(next, seen, "credits", 900.0, say)
		OS.delay_msec(200)
		(func(): OS.delay_msec(200)).call_deferred())
	var first := 1.0
	for attempt in 3:   # a busy PC can add a long frame of its own, so one clean run is the proof
		Kit.settle(next)
		seen["credits"] = 200.0
		next.text = "200 cr"
		_click_at(order.get_global_rect().get_center(), false, false)
		await _until(func(): return next.text != "200 cr")
		first = minf(first, (next.text.to_int() - 200) / 700.0)
		if first < 0.4: break
	check(first > 0.0 and first < 0.4, "12: a count behind a long rebuild starts from its start (first step %.2f of the way)" % first)
	order.free()
	Engine.time_scale = 0.25
	await process_frame
	# settled while it waits for the tree, then shown: it must not start
	var waits := Label.new()
	Kit.roll(waits, {"n": 5.0}, "n", 9.0, func(v) -> String: return str(int(v)))
	Kit.settle(waits)
	stage.add_child(waits)
	check(waits.text == "9" and not waits.has_meta("t3_roll"), "12: a figure settled before it is shown stays settled")
	Kit.roll(next, seen, "credits", 400.0, say)
	next.free()   # freed mid-count
	waits.free()
	await process_frame
	Kit.force_reduce_motion = null
	finished += 1


# ---------------------------------------------------------------- 13: the ember bar under the open tab
func _tabs(strip: Container) -> Array:
	var made: Array = []
	for i in 3:
		var b := Button.new()
		b.text = "Tab %d" % i
		b.custom_minimum_size = Vector2(120, 40)
		strip.add_child(b)
		made.append(b)
	return made


func _under(tab: Control) -> Rect2:   # at 100%: 10 px in from each side of the tab, 3 px tall, on its lower edge
	return Rect2(tab.position.x + 10.0, tab.position.y + tab.size.y - 3.0, tab.size.x - 20.0, 3.0)


func _check_tab_slide() -> void:
	Kit.force_reduce_motion = false
	for kind in ["row", "flow"]:
		var strip: Container = HBoxContainer.new() if kind == "row" else HFlowContainer.new()
		strip.position = Vector2(40, 40)
		strip.size = Vector2(600, 40)
		stage.add_child(strip)
		var tabs := _tabs(strip)
		var bar := Kit.tab_slide(strip, 1.0)
		bar.to(tabs[0])
		await process_frame
		await process_frame
		check(bar.bar == _under(tabs[0]) and strip.get_children().size() == 3, "13 %s: the first showing is under the open tab at once and is no tab itself (%s)" % [kind, bar.bar])
		var places: Array = tabs.map(func(t): return t.get_global_rect())
		var steps := {}
		var seen := {"right": 0.0, "level": true, "still": true, "back": false}
		var watch := func():
			steps[bar.bar] = true
			seen.back = seen.back or bar.bar.position.x < seen.right
			seen.right = bar.bar.position.x
			seen.level = seen.level and bar.bar.position.y == _under(tabs[0]).position.y
			seen.still = seen.still and tabs.map(func(t): return t.get_global_rect()) == places
		bar.to(tabs[2])
		var there := await _until(func(): return bar.bar == _under(tabs[2]), watch)
		check(there and steps.size() > 3 and seen.level and not seen.back, "13 %s: a pick slides the bar along the strip (%d places)" % [kind, steps.size()])
		check(seen.still, "13 %s: only the bar moves" % kind)
		# another pick while it slides: it leaves from where it is
		bar.to(tabs[0])
		await _until(func(): return bar.bar.position.x < _under(tabs[2]).position.x - 20.0)
		var left_from := bar.bar.position.x
		bar.to(tabs[1])
		var first := [INF]
		there = await _until(func(): return bar.bar == _under(tabs[1]), func(): first[0] = bar.bar.position.x if first[0] == INF else first[0])
		check(there and absf(first[0] - left_from) < 60.0, "13 %s: a pick half way turns from %.0f (next %.0f) and ends exactly under its tab" % [kind, left_from, first[0]])
		# Career frees and rebuilds its tabs on every pick
		for t in strip.get_children():
			strip.remove_child(t)
			t.queue_free()
		tabs = _tabs(strip)
		bar.to(tabs[2])
		steps.clear()
		there = await _until(func(): return bar.bar == _under(tabs[2]), func(): steps[bar.bar] = true)
		var in_line := steps.keys().all(func(r: Rect2): return r.position.x >= _under(tabs[1]).position.x and r.position.x <= _under(tabs[2]).position.x and r.size.y == 3.0 and r.position.y == 37.0)
		check(there and is_instance_valid(bar) and steps.size() > 3 and in_line, "13 %s: rebuilt tabs keep the bar and it slides between them (%d places)" % [kind, steps.size()])
		# moved in the tree half way, as the yard's head is when the window changes
		bar.to(tabs[0])
		await _until(func(): return bar.bar.position.x < _under(tabs[2]).position.x - 5.0)
		stage.remove_child(strip)
		await process_frame
		stage.add_child(strip)
		check(await _until(func(): return bar.bar == _under(tabs[0])), "13 %s: a strip moved in the tree half way still ends under its tab" % kind)
		bar.to(tabs[2])
		await _until(func(): return bar.bar == _under(tabs[2]))
		# a tab that moves or grows by itself snaps, and so does another row
		bar.to(tabs[0])
		await _until(func(): return bar.bar.position.x < _under(tabs[2]).position.x - 5.0)
		strip.size.x = 560.0 if kind == "row" else 130.0
		tabs[0].custom_minimum_size.x = 124.0
		await process_frame
		await process_frame
		check(bar.bar == _under(tabs[0]) and not bar._slide.is_valid(), "13 %s: a tab resized during a slide has the bar under it at once" % kind)
		if kind == "flow":
			steps.clear()
			bar.to(tabs[2])
			await _until(func(): return bar.bar.position.y > 40.0, func(): steps[bar.bar] = true, 500)
			check(tabs[2].position.y > 40.0 and bar.bar == _under(tabs[2]) and steps.keys().all(func(r): return r == _under(tabs[0]) or r == _under(tabs[2])), "13 flow: on another row it snaps and never crosses on a diagonal (%s)" % [steps.keys()])
		Kit.force_reduce_motion = true
		bar.to(tabs[1])
		await process_frame
		await process_frame
		check(bar.bar == _under(tabs[1]), "13 %s: Reduce Motion puts it there at once" % kind)
		Kit.force_reduce_motion = false
		bar.to(tabs[0])
		await process_frame
		strip.free()   # freed mid-slide
	await process_frame
	Kit.force_reduce_motion = null
	finished += 1


# ---------------------------------------------------------------- 14: a block that opens and shuts by its height
func _check_fold() -> void:
	Kit.force_reduce_motion = false
	var page := VBoxContainer.new()
	page.position = Vector2(100, 100)
	page.size = Vector2(400, 0)
	page.add_theme_constant_override("separation", 6)
	stage.add_child(page)
	var link := Button.new()
	link.text = "Details"
	page.add_child(link)
	var box := VBoxContainer.new()
	var words := Label.new()
	words.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.text = "A block of words that wraps over a few lines. ".repeat(7).left(300)
	box.add_child(words)
	var within := Button.new()
	within.text = "Inside"
	box.add_child(within)
	box.hide()
	var clip := Kit.fold(page, box)
	var landed: Array = []
	clip.settled.connect(func(open): landed.append(open))
	var row := Button.new()
	row.text = "The row under it"
	page.add_child(row)
	var clicks := [0, 0]
	row.pressed.connect(func(): clicks[0] += 1)
	await process_frame
	await process_frame
	check(not clip.visible and box.get_parent() == clip and row.position.y == link.position.y + link.size.y + 6.0, "14: a shut block takes no room and no gap")
	var shut_y := row.position.y
	var log := {"heights": [], "joined": true, "sent": 0, "cut": true}
	var watch := func():
		log.heights.append(clip.size.y if clip.visible else 0.0)
		log.cut = log.cut and (clip.clip_contents or not clip.visible or clip.share == 1.0)
		log.joined = log.joined and row.position.y == (clip.position.y + clip.size.y + 6.0 if clip.visible else shut_y)
		_click_at(row.get_global_rect().get_center())
		log.sent += 1
	Kit.set_fold(box, true)
	check(box.visible and clip.visible and clip.share == 0.0, "14: the block is open in the click's own frame, with no room yet")
	await _until(func(): return landed == [true], watch)
	for i in 3:
		await process_frame
		watch.call()
	var full := box.get_combined_minimum_size().y
	var rises: bool = range(1, log.heights.size()).all(func(i): return log.heights[i] >= log.heights[i - 1])
	check(landed == [true] and rises and log.heights.max() == full and full < 400.0 and log.heights.filter(func(h): return h > 0.0 and h < full).size() >= 3, "14: it opens in steps, only ever taller, to its full height and no further (%s, full %.0f)" % [log.heights.max(), full])
	check(log.joined and clicks[0] == log.sent, "14: the row below stands under it on every frame, and each click lands on the row where it is drawn (%d of %d)" % [clicks[0], log.sent])
	check(not clip.clip_contents and within.is_visible_in_tree(), "14: an open block's focus rings may stand out past its edge")
	# shut: nothing in the block answers once it is shut, and the room glides
	landed.clear()
	log.heights.clear()
	within.grab_focus()
	Kit.set_fold(box, false)
	check(not box.visible and not within.has_focus() and clip.visible and clip.size.y == full, "14: a shut block takes no focus from its first frame while its room is still there")
	await _until(func(): return landed == [false], watch)
	for i in 2:
		await process_frame
		watch.call()
	var falls: bool = range(1, log.heights.size()).all(func(i): return log.heights[i] <= log.heights[i - 1])
	check(landed == [false] and falls and not clip.visible and row.position.y == shut_y and log.joined and clicks[0] == log.sent, "14: it shuts only ever shorter and leaves no gap (%d of %d clicks)" % [clicks[0], log.sent])
	check(log.heights.filter(func(h): return h > 0.0 and h < full).size() >= 3, "14: and it shuts in steps")
	check(log.cut, "14: whatever has no room yet is cut off, never drawn over the row below")
	# two quick presses
	landed.clear()
	Kit.set_fold(box, true)
	await _until(func(): return clip.share > 0.2)
	var turned: float = clip.share
	Kit.set_fold(box, false)
	check(not box.visible and clip.share == turned, "14: a second press turns it from where it is (%.2f)" % turned)
	await _until(func(): return landed == [false])
	check(landed == [false] and clip.share == 0.0 and not clip.visible, "14: and it ends shut")
	Kit.set_fold(box, true)
	Kit.set_fold(box, false)
	await _until(func(): return not clip.visible)
	check(not box.visible and not clip.visible and clip.share == 0.0, "14: open and shut in one frame is shut")
	# a screen that writes the block's own flag, half way and at rest
	landed.clear()
	Kit.set_fold(box, true)
	await _until(func(): return clip.share > 0.2)
	box.visible = false
	check(not clip.visible and clip.share == 0.0 and landed == [false], "14: a plain write shuts the clip in the same frame")
	box.visible = true
	check(clip.visible and clip.share == 1.0 and landed == [false, true], "14: and opens it")
	page.hide()
	page.show()
	stage.remove_child(page)
	stage.add_child(page)
	await process_frame
	check(landed == [false, true] and clip.share == 1.0 and box.visible, "14: hiding or moving the whole page at rest changes nothing")
	Kit.set_fold(box, false)
	page.hide()
	check(await _until(func(): return not clip.visible), "14: a page put away half way still shuts its block")
	page.show()
	check(not clip.visible and clip.share == 0.0 and not box.visible, "14: and comes back with it shut")
	for how in ["moved in the tree", "put away"]:
		landed.clear()
		Kit.set_fold(box, true)
		await _until(func(): return clip.share > 0.2)
		if how == "put away": page.hide()
		else: stage.remove_child(page)
		await process_frame
		if how == "put away": page.show()
		else: stage.add_child(page)
		check(await _until(func(): return landed == [true]) and clip.share == 1.0 and box.visible and not clip.clip_contents, "14: a page %s half way still opens its block" % how)
		Kit.set_fold(box, false)
		await _until(func(): return not clip.visible)
	landed.clear()
	Kit.force_reduce_motion = true
	Kit.set_fold(box, true)
	check(landed == [true] and clip.share == 1.0 and not (clip._glide != null and clip._glide.is_valid()), "14: under Reduce Motion it is open at once")
	Kit.set_fold(box, false)
	check(landed == [true, false] and not clip.visible, "14: and shut at once")
	Kit.force_reduce_motion = false
	var plain := Control.new()
	stage.add_child(plain)
	Kit.set_fold(plain, false)
	check(not plain.visible, "14: a block with no clip still opens and shuts")
	Kit.set_fold(box, true)
	page.free()   # freed mid-glide
	plain.free()
	await process_frame
	Kit.force_reduce_motion = null
	finished += 1


# ---------------------------------------------------------------- 15: a blocked press
func _blocked(k: float, at: Vector2, parent: Control = null) -> Button:
	var b := Button.new()
	b.text = "Buy"
	Kit.button(b, k)
	b.disabled = true
	b.position = at
	b.size = Vector2(180, 44) * k
	(parent if parent != null else stage).add_child(b)
	Kit.wire_refuse(b)
	return b


func _marked(b: Control) -> bool:
	var mark := b.get_node_or_null("T3Refused") as Node2D
	return mark != null and mark.visible


func _check_refuse() -> void:
	Kit.force_reduce_motion = false
	for k: float in [1.0, 1.15, 1.3]:
		var b := _blocked(k, Vector2(400, 300))
		Kit.wire_refuse(b)   # wired twice, answered once
		await process_frame
		var home := b.get_global_rect()
		var most := [0.0, 0.0]
		var held := [true]
		var watch := func():
			most[0] = maxf(most[0], absf(b.offset_transform_position.x))
			most[1] = maxf(most[1], absf(b.offset_transform_position.y))
			held[0] = held[0] and b.get_global_rect() == home and b.offset_transform_visual_only
		check(not b.has_meta("t3_ot_tween") and not _marked(b), "15: a blocked button is still until it is pressed (%.2f)" % k)
		for i in 20:
			_click_at(home.get_center())
			var began := Time.get_ticks_msec()
			while Time.get_ticks_msec() - began < 10:
				await process_frame
				watch.call()
		check(b.has_meta("t3_ot_tween") and _marked(b), "15: twenty quick presses shake it and mark it (%.2f)" % k)
		await _until(func(): return not b.has_meta("t3_ot_tween"), watch)
		var limit: float = {1.0: 3.0, 1.15: 3.0, 1.3: 4.0}[k]
		check(b.offset_transform_position == Vector2.ZERO and not b.offset_transform_enabled and held[0], "15: then it is exactly home, and its place and hit area never moved (%.2f)" % k)
		check(most[0] > 1.0 and most[0] <= limit and most[1] == 0.0, "15: the shake is level and at most %d px (%.2f at %.2f)" % [limit, most[0], k])
		check(await _until(func(): return not _marked(b)) and not b.has_meta("t3_refuse"), "15: the mark goes out (%.2f)" % k)
		b.free()
	# one owner of the offset: a shake during a hover poise and during a press rebound
	var b := _blocked(1.0, Vector2(400, 300))
	await process_frame
	for how in ["hover", "press"]:
		b.disabled = false
		if how == "hover": Kit._settle_offset_hover(b, true)
		else: Kit.press_detent(b)
		await process_frame
		var old: Tween = b.get_meta("t3_ot_tween", null)
		b.disabled = true
		Kit.refuse(b)
		check(not old.is_valid() and b.get_meta("t3_ot_tween", null).is_valid(), "15: a shake takes over from a %s" % how)
		await _until(func(): return not b.has_meta("t3_ot_tween"))
		check(b.offset_transform_position == Vector2.ZERO and b.offset_transform_scale == Vector2.ONE and not b.offset_transform_enabled and not b.get_meta("t3_ot_holding", false), "15: and leaves nothing of the %s" % how)
	Kit.enter_offset(b)
	Kit.refuse(b)
	check(_marked(b) and not b.has_meta("t3_ot_tween"), "15: a button still dropping into place is marked and not shaken")
	await _until(func(): return not b.has_meta("t3_motion"))
	# who may refuse: a click, or Enter and Space that a screen passes on, once for a held key
	await _until(func(): return not _marked(b))
	b.grab_focus()
	var heard := [0]
	b.gui_input.connect(func(e): if e is InputEventKey: heard[0] += 1)
	for echo in [false, true, true]:
		var key := InputEventKey.new()
		key.keycode = KEY_ENTER
		key.pressed = true
		key.echo = echo
		Input.parse_input_event(key)
		Input.flush_buffered_events()
	check(heard[0] == 3 and not _marked(b), "15: Enter belongs to the screen first")
	for row: Array in [[KEY_ENTER, false, true], [KEY_ENTER, true, false], [KEY_SPACE, false, true], [KEY_KP_ENTER, false, true], [KEY_A, false, false]]:
		if b.has_node("T3Refused"): (b.get_node("T3Refused") as Node2D).hide()
		var key := InputEventKey.new()
		key.keycode = row[0]
		key.pressed = true
		key.echo = row[1]
		Kit.refused(b, key)
		check(_marked(b) == row[2], "15: a passed on %s%s %s" % [OS.get_keycode_string(row[0]), " echo" if row[1] else "", "refuses" if row[2] else "does nothing"])
	Kit.reset_offset_transform(b)
	(b.get_node("T3Refused") as Node2D).hide()
	b.disabled = false
	_click_at(b.get_global_rect().get_center())
	check(not _marked(b), "15: a live button never refuses")
	b.free()
	# flush with its scroll's edge, and Reduce Motion: the still mark alone
	var sc := ScrollContainer.new()
	sc.position = Vector2(400, 300)
	sc.size = Vector2(180, 100)
	stage.add_child(sc)
	var flush := _blocked(1.0, Vector2.ZERO, sc)
	var free_one := _blocked(1.0, Vector2(700, 300))
	await process_frame
	Kit.force_reduce_motion = false
	Kit.refuse(flush)
	check(_marked(flush) and not flush.offset_transform_enabled and not flush.has_meta("t3_ot_tween"), "15: a button flush with its scroll's edge is marked and stays put")
	Kit.force_reduce_motion = true
	Kit.refuse(free_one)
	check(_marked(free_one) and not free_one.offset_transform_enabled and not free_one.has_meta("t3_ot_tween"), "15: under Reduce Motion there is the mark and no shake")
	check(await _until(func(): return not _marked(flush) and not _marked(free_one)) and not free_one.has_meta("t3_refuse"), "15: and the mark goes out")
	Kit.force_reduce_motion = false
	Kit.refuse(free_one)
	free_one.hide()
	Kit.refuse(free_one)
	check(not free_one.offset_transform_enabled, "15: a hidden button is home and refuses nothing")
	free_one.show()
	Kit.refuse(free_one)
	free_one.free()   # freed mid-shake
	sc.free()
	await process_frame
	Kit.force_reduce_motion = null
	finished += 1


# ---------------------------------------------------------------- 16: one uninterrupted press
const ModalFocus := preload("res://ui/theme/modal_focus.gd")


func _hold_button(parent: Node = stage) -> Button:
	var b := Kit.button(Button.new())
	b.position = Vector2(240, 260)
	b.size = Vector2(180, 60)
	parent.add_child(b)
	b.set_meta("fires", 0)
	var h := Kit.hold(b)
	h.manual = true
	h.filled.connect(func(): b.set_meta("fires", int(b.get_meta("fires", -1)) + 1))
	b.grab_focus()
	return b


func _key_event(code: Key, down := true, echo := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = down
	e.echo = echo
	return e


func _mouse_event(at: Vector2, button := MOUSE_BUTTON_LEFT, down := true) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.position = at
	e.global_position = at
	e.pressed = down
	return e


func _press_hold(b: Button, by: String, down: bool) -> void:
	if by == "mouse": Input.parse_input_event(_mouse_event(b.get_global_rect().get_center(), MOUSE_BUTTON_LEFT, down))
	else: Input.parse_input_event(_key_event(KEY_ENTER, down))
	Input.flush_buffered_events()


func _move_held(at: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(motion)
	Input.flush_buffered_events()


func _steps(h: Kit.Hold, count: int) -> void:
	for i in count: h.advance(0.02)


func _check_hold() -> void:
	Kit.force_reduce_motion = false
	var other := Button.new()
	other.position = Vector2(20, 20)
	stage.add_child(other)
	for way in ["taps", "leave", "tab", "window", "app", "pause", "cover", "move", "queue", "disable", "hide", "both"]:
		var host := Control.new()
		stage.add_child(host)
		var b := _hold_button(host)
		var h := Kit.hold_of(b)
		var by := "mouse" if way in ["leave", "both", "taps"] else "key"
		for tap in (10 if way == "taps" else 1):
			_press_hold(b, by, true)
			_steps(h, 8)
			check(is_equal_approx(h.fill, 0.16), "16: %s starts empty and fills" % way)
			if way == "taps": _press_hold(b, by, false)
		match way:
			"leave":
				_move_held(Vector2(30, 30))
				_move_held(b.get_global_rect().get_center())
			"tab":
				root.push_input(_key_event(KEY_TAB))
				root.push_input(_key_event(KEY_TAB, false))
				check(other.has_focus(), "16: Tab leaves the held button")
			"window": h.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
			"app": h.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
			"pause": h.notification(Node.NOTIFICATION_PAUSED)
			"cover":
				ModalFocus.attach(other)
				h.advance(0.02)
				other.get_node("modal_focus").free()
			"move":
				stage.remove_child(host)
				await process_frame
				stage.add_child(host)
				b.grab_focus()
			"queue": host.queue_free()
			"disable": b.disabled = true
			"hide": host.hide()
			"both":
				_press_hold(b, "key", true)
				_press_hold(b, "mouse", false)
		_steps(h, 60)
		check(b.get_meta("fires", -1) == 0 and h.fill == 0.0 and not h.is_processing(), "16: %s cancels completely" % way)
		_press_hold(b, "key" if way == "both" else by, false)
		host.free()
	other.free()
	var btn := _hold_button()
	var hold := Kit.hold_of(btn)
	check(Kit.hold(btn) == hold and btn.get_children().is_empty(), "16: one internal hold even if wired twice")
	_press_hold(btn, "key", true)
	hold.advance(0.4)
	check(is_equal_approx(hold.fill, 0.05), "16: a 400 ms hitch fills only 50 ms")
	_steps(hold, 42)
	_press_hold(btn, "key", false)
	_steps(hold, 4)
	check(is_equal_approx(hold.fill, 0.49), "16: release drains at one bar per 0.2 s")
	_steps(hold, 6)
	check(hold.fill == 0.0 and btn.get_meta("fires", -1) == 0, "16: drain ends empty")
	Kit.force_reduce_motion = true
	_press_hold(btn, "key", true)
	_steps(hold, 49)
	check(hold.fill > 0.97 and btn.get_meta("fires", -1) == 0, "16: Reduce Motion keeps the full second")
	_press_hold(btn, "key", false)
	check(hold.fill == 0.0, "16: Reduce Motion resets on release")
	hold.filled.connect(func():
		if btn.get_meta("fires", -1) == 1:
			for i in 30: hold.advance(0.05))
	_press_hold(btn, "mouse", true)
	_steps(hold, 150)
	check(btn.get_meta("fires", -1) == 1 and hold.fill == 0.0 and not hold.is_processing(), "16: re-entrant advance and another two seconds fire once")
	_press_hold(btn, "mouse", false)
	_press_hold(btn, "key", true)
	_steps(hold, 20)
	btn.free()
	Input.parse_input_event(_key_event(KEY_ENTER, false))
	Input.flush_buffered_events()
	await process_frame
	Kit.force_reduce_motion = null
	finished += 1


# ---------------------------------------------------------------- 17: an oracle based on the press lengths alone
func _break_hold(b: Button, by: String, way: String) -> void:
	match way:
		"leave": _move_held(Vector2(10, 10))
		"focus": b.release_focus()
		"disable": b.disabled = true
		"hide": b.hide()
		"window": Kit.hold_of(b).notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	Kit.hold_of(b).advance(0.0)
	_press_hold(b, by, false)


func _mend_hold(b: Button) -> void:
	b.disabled = false
	b.show()
	b.grab_focus()


func _check_hold_walks() -> void:
	Kit.force_reduce_motion = false
	var rng := RandomNumberGenerator.new()
	rng.seed = 4676
	var bad := 0
	var reached := {}
	for walk in 300:
		var b := _hold_button()   # a kit button at a fixed place, T3.hold wired, manual, fires counted in a meta
		var h := Kit.hold_of(b)
		var want := 0
		var line := PackedStringArray()
		for press in rng.randi_range(1, 6):
			var by := "key" if rng.randf() < 0.5 else "mouse"
			var long := rng.randf() < 0.4
			var length := rng.randf_range(1.06, 1.6) * Kit.HOLD_TIME if long else rng.randf_range(0.0, 0.94) * Kit.HOLD_TIME
			var end: String = ["release", "leave", "focus", "disable", "hide", "window"][rng.randi_range(0, 5)]
			want += int(long)
			line.append("%s %.2f %s" % [by, length, end])
			_press_hold(b, by, true)
			var left := length
			while left > 0.0:
				var dt := minf(left, rng.randf_range(0.004, 0.05))
				h.advance(dt)
				left -= dt
			_break_hold(b, by, end)     # does the breaking act, then lets go of the button or key
			h.advance(rng.randf_range(0.0, 0.05))
			_mend_hold(b)               # enabled, visible and focused again, the pointer back over it
			reached[by + (" full " if long else " short ") + end] = true
		if int(b.get_meta("fires", -1)) != want:
			bad += 1
			print("walk %d: wanted %d, fired %d: %s" % [walk, want, b.get_meta("fires", -1), " | ".join(line)])
		b.free()
	check(bad == 0, "17: 300 random walks fire once for each unbroken full hold and never else (%d wrong)" % bad)
	check(reached.size() == 24, "17: the walks met every press, length and break (%d of 24)" % reached.size())
	Kit.force_reduce_motion = null
	finished += 1


# ---------------------------------------------------------------- 18: a deal skips before a dangerous press reaches the GUI
class DealEar extends Node:
	var heard := false

	func _input(_event: InputEvent) -> void:
		heard = true


func _landed(cards: Array) -> bool:
	return cards.all(func(c: Button) -> bool: return c.modulate.a == 1.0 and c.offset_transform_position == Vector2.ZERO)


func _check_deal() -> void:
	var host := Node.new()
	stage.add_child(host)
	var ear := DealEar.new()
	host.add_child(ear)
	var cards: Array[Button] = []
	for i in 12:
		var b := Button.new()
		b.size = Vector2(90, 60)
		b.position = Vector2(100 + i * 110, 200)
		stage.add_child(b)
		cards.append(b)
	var first := cards[0].get_global_rect().get_center()
	var next := cards[1].get_global_rect().get_center()
	var footer := Button.new()
	footer.position = Vector2(300, 320)
	footer.size = Vector2(200, 60)
	stage.add_child(footer)
	var clicks := [0]
	for b in [cards[0], cards[1], footer]:
		b.pressed.connect(func(): clicks[0] += 1)
	var three := cards.slice(0, 3)
	check(Kit.deal(host, [cards[0]]) == null and Kit.deal(host, three, 1.0, true) == null and _landed(cards), "18: a lone card or Reduce Motion shows everything now")
	for group: Array in [three, cards]:
		var rects := group.map(func(c: Button) -> Rect2: return c.get_global_rect())
		var d := Kit.deal(host, group)
		d.manual = true
		for step in mini(group.size(), 8):
			if step > 0:
				d.advance(0.049)
				check(group[step].modulate.a == 0.0, "18: card %d waits its turn" % (step + 1))
				d.advance(0.001)
			var right := true
			for i in group.size():
				right = right and group[i].visible and group[i].get_global_rect() == rects[i] and group[i].modulate.a == float(mini(i, 7) <= step)
			check(right, "18: %d cards at %.2f s have the right alpha and fixed rects" % [group.size(), step * 0.05])
		check(await _until(func(): return _landed(group)), "18: all %d cards settle" % group.size())
	var events := [
		[_mouse_event(first), true, true], [_mouse_event(next), true, false],
		[_mouse_event(footer.get_global_rect().get_center()), true, false], [_mouse_event(Vector2(20, 20)), true, false],
		[_mouse_event(first, MOUSE_BUTTON_RIGHT), true, false], [_mouse_event(first, MOUSE_BUTTON_MIDDLE), true, false],
		[_mouse_event(first, MOUSE_BUTTON_WHEEL_UP), false, true], [InputEventMouseMotion.new(), false, true],
		[_mouse_event(first, MOUSE_BUTTON_LEFT, false), false, true], [_key_event(KEY_ENTER, false), false, true],
		[_key_event(KEY_ENTER, true, true), false, true]]
	for code: Key in [KEY_0, KEY_9, KEY_KP_0, KEY_KP_9, KEY_TAB, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_ESCAPE]:
		events.append([_key_event(code), true, true])
	for code: Key in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_R, KEY_H, KEY_A]:
		events.append([_key_event(code), true, false])
	for code: Key in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META, KEY_CAPSLOCK, KEY_F1, KEY_F35]:
		events.append([_key_event(code), false, true])
	for row: Array in events:
		var e: InputEvent = row[0]
		var d := Kit.deal(host, three)
		d.manual = true
		ear.heard = false
		clicks[0] = 0
		root.push_input(e, true)
		var heard := ear.heard
		if e.is_pressed():
			var up := e.duplicate() as InputEvent
			up.set("pressed", false)
			root.push_input(up, true)
		check(heard == row[2] and (_landed(three) if row[1] else three[1].modulate.a == 0.0) and clicks[0] == int(row == events[0]),
			"18: %s lands=%s through=%s" % [e.as_text(), row[1], row[2]])
		if not row[1]: d.finish()
	for what in [Node.NOTIFICATION_APPLICATION_FOCUS_OUT, Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT, Node.NOTIFICATION_PAUSED, Node.NOTIFICATION_EXIT_TREE]:
		var d := Kit.deal(host, three)
		d.manual = true
		d.advance(0.4)
		check(cards[1].modulate.a == 1.0 and cards[2].modulate.a == 0.0, "18: a hitch advances one card")
		if what == Node.NOTIFICATION_EXIT_TREE: host.free()
		else: d.notification(what)
		check(_landed(three), "18: interruption %d leaves no invisible card" % what)
	for b in cards: b.free()
	footer.free()
	await process_frame
	finished += 1
