extends SceneTree
# Issue 678: Map Key and Save and Quit must read 4.5 to 1 or better whatever star, glow or planet is behind them (RULEBOOK
# 9.4). The PC capture measured Map Key at 2.68 to 1 at 1440 when the words sat straight on the chart, so they were given a
# dark halo. Issue 4299 frames both as the kit's quiet buttons instead. This check builds the real campaign map page at
# 1080 and 1440 and tests the property:
#   1. both links are framed buttons whose own face, not the chart, is behind the words;
#   2. their words are 4.5 to 1 or better on the brightest part of that face, in every state;
#   3. neither is the ember go button: Jump is the one ember action on the map.
# Run: godot --headless --path godot --script res://ui/campaign/test/map_key_halo_test.gd

const CampaignScript = preload("res://campaign/campaign.gd")
const UIScript = preload("res://ui/campaign/campaign_ui.gd")
const JSM = preload("res://rules/battle_api.gd").JSM

var fails := 0
var C
var ui


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


static func lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)


static func contrast(a: Color, b: Color) -> float:
	var la := lum(a)
	var lb := lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func _initialize() -> void:
	_run.call_deferred()


# The brightest and the least opaque a button's face gets inside its rim, as one colour.
static func face_of(box: StyleBox) -> Color:
	if box is StyleBoxFlat: return (box as StyleBoxFlat).bg_color
	if not box is StyleBoxTexture: return Color(0, 0, 0, 0)
	var tex := box as StyleBoxTexture
	var img := tex.texture.get_image()
	if img.is_compressed(): img.decompress()
	var out := Color(0, 0, 0, 1)
	var inner := Rect2i(Vector2i.ZERO, img.get_size()).grow(-int(minf(img.get_width(), img.get_height()) * 0.3))
	for y in range(inner.position.y, inner.end.y, 2):
		for x in range(inner.position.x, inner.end.x, 2):
			var p := img.get_pixel(x, y) * tex.modulate_color
			var a := minf(out.a, p.a)
			if lum(p) > lum(out): out = p
			out.a = a
	return out


static func box_art(b: Button) -> Texture2D:
	var box := b.get_theme_stylebox("normal") as StyleBoxTexture
	return box.texture if box != null else null


func buttons(n: Node, out: Dictionary) -> void:
	if n is Button and not (n as Button).text.is_empty():
		out[(n as Button).text] = n
	for c in n.get_children():
		buttons(c, out)


func _run() -> void:
	C = CampaignScript.new()
	var err = C.load_tables()
	if err != "":
		printerr(err)
		quit(1)
		return
	C.fixed_clock = true
	C.persist_on = false
	C.UID = 1
	C.rng.rnd_seed(678)
	C.META = C.defaultMeta()
	C.SAVED_RUN = null
	C.RUN = null
	C.B = null
	C.picked_admiral = "vex"
	C.picked_faction = "sunward"
	C.run_opt = {"alt": false, "cmdAlt": false, "heat": []}
	C.titleScreen()
	C.act("newRunScreen")
	C.act("startRun")
	if C.page.get("kind") == "aspect":
		C.act("pickAspect", C.W["aspOffer"][0])
	C.act("closeModal")
	for sz in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.size = sz
		root.content_scale_size = Vector2i.ZERO
		await process_frame
		ui = UIScript.new()
		root.add_child(ui)
		ui.bind(C)
		await process_frame
		await process_frame
		var t0 := Time.get_ticks_msec()
		while ui.map3d != null and ui.map3d.loading and Time.get_ticks_msec() - t0 < 60000:
			await process_frame
		ui.render()
		await process_frame
		var tag := "%dx%d" % [sz.x, sz.y]
		var found := {}
		buttons(ui, found)
		var go: Button = ui._jump_btn
		for word in ["Map Key", "Save and Quit"]:
			check(found.has(word), "%s: the map page has '%s'" % [tag, word])
			if not found.has(word):
				continue
			var b: Button = found[word]
			for state in [["normal", "font_color"], ["hover", "font_hover_color"], ["pressed", "font_pressed_color"], ["normal", "font_focus_color"]]:
				var face := face_of(b.get_theme_stylebox(state[0]))
				check(face.a >= 0.9, "%s: '%s' has its own face when %s (alpha %.2f)" % [tag, word, state[0], face.a])
				var c := contrast(b.get_theme_color(state[1]), Color(face, 1.0))
				check(c >= 4.5, "%s: '%s' %s on its face is %.2f to 1 (4.5 or more)" % [tag, word, state[1], c])
			check(go != null and box_art(b) != null and box_art(b) != box_art(go), "%s: '%s' does not wear the go button's ember face" % [tag, word])
		ui.queue_free()
		await process_frame
	print("Map key halo: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
