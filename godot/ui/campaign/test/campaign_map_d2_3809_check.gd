extends SceneTree
# Issue 3809 (campaign map D2) headless check, on the real campaign UI and 3D map at 1920x1080:
# D1 the left column's boxes (sector header, YOUR FLEET, the Hunter strip, the route block) never cover a stop on the map,
#    its icon or a next jump's caption, with the fleet shown (3 and 10 ships) and hidden;
# D2 every route row carries only its name, its fight and risk line and its reward line, and the picked row's number is
#    ivory (no ember outline);
# D3 Hide fleet folds the fleet away, the choice is written to the map prefs and a fresh UI opens folded;
# D4 a stop the Hunter holds opens the one hover card, which names him (issue 4781: his own callout box is gone), and hovering
#    never changes the picked jump;
# D5 the Hunter strip is in the column only when a next jump meets him.
#   godot --headless --path godot --script res://ui/campaign/test/campaign_map_d2_3809_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const UiScale = preload("res://ui/ui_scale.gd")
const View = preload("res://campaign/campaign_view.gd")
const Frames = preload("res://ui/campaign/map_frames.gd")

var fails := 0
var c
var ui
const SCRATCH := "user://campaign_map_3809_check.json"   # never the player's own map prefs


func _initialize() -> void:
	UI.prefs_path = SCRATCH
	GUARD.arm(self, "campaign_map_d2_3809_check", 240.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: fails += 1


func _frames(n := 4) -> void:
	for i in n: await process_frame


func _new_ui() -> void:
	ui = UI.new()
	root.add_child(ui)
	ui.bind(c)
	await _frames()
	var deadline := Time.get_ticks_msec() + 60000
	while ui.map3d.loading and Time.get_ticks_msec() < deadline:
		await process_frame
	if ui.map3d._arrival_tween != null: ui.map3d._arrival_tween.kill()
	ui.map3d._cam_focus = Vector3.ZERO
	ui.map3d._cam_zoom = 1.0
	ui.map3d._live_frame(0.5)
	await _frames(6)


func _boxes() -> Array:
	var out: Array = []
	for nm in ["SectorHeader", "FleetBlock", "HunterStrip", "RouteBlock"]:
		var n: Control = ui._rail_host.find_child(nm, true, false)
		if n != null and n.is_visible_in_tree(): out.append([nm, n.get_global_rect()])
	return out


func _covered(tag: String) -> void:
	ui.map3d.overlay.queue_redraw()
	await _frames(4)
	var boxes := _boxes()
	_check(boxes.size() >= 3, "%s the column shows its header, fleet and route boxes (%d)" % [tag, boxes.size()])
	var bar: Control = ui._rail_host.find_child("MapStatusBar", true, false)
	_check(bar != null and bar in ui.map3d.chrome and bar.is_visible_in_tree(), tag + ": the map reserves the status bar")
	if bar != null:
		_check(not boxes.any(func(box): return box[1].intersects(bar.get_global_rect())), tag + ": the column clears the bar")
		_check(bar.find_children("FleetOutlines", "", true, false).size() == int(ui.fleet_hidden), tag + ": only folded fleets have outlines")
		boxes.append([bar.name, bar.get_global_rect()])
	var hits: Array = []
	var chart = ui.map3d
	for id in chart._nodes:
		if chart.cam.is_position_behind(chart._nodes[id]["pos"]): continue
		var spots: Array = [Rect2(chart._screen(chart._nodes[id]["pos"]) - Vector2(2, 2), Vector2(4, 4))]
		if chart._icon_hits.has(id): spots.append(chart._icon_hits[id])
		if chart._caption_hits.has(id): spots.append(chart._caption_hits[id])
		for sp in spots:
			for b in boxes:
				if (sp as Rect2).intersects(b[1]): hits.append("%s under %s" % [id, b[0]])
	_check(hits.is_empty(), "%s D1 no stop, icon or caption sits under the column %s" % [tag, str(hits)])


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	c = Campaign.new()
	var err: String = c.load_tables()
	if err != "":
		_check(false, err); quit(1); return
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	for seed_value in range(1, 40):
		c.rng.rnd_seed(seed_value)
		c.newRun("vex", "sunward")
		c.ACT_enterNode(c.availableNodes()[0])
		if c.availableNodes().size() >= 2: break
	c.mapScreen()
	_write_pref(false)
	await _new_ui()
	if ui.map3d.loading or ui._routes.size() < 2:
		_check(false, "the seeded map loads with at least two routes"); _finish(); return
	await _covered("3 ships")
	await _rows()
	# D3: Hide fleet folds the fleet and is remembered
	var hide_b: Button = ui._rail_host.find_child("HideFleet", true, false)
	_check(hide_b != null and hide_b.text == "Hide Fleet", "D3 the fleet block has its Hide Fleet control")
	if hide_b != null: hide_b.pressed.emit()
	await create_timer(0.4).timeout   # the kit's shutter closes, then the column rebuilds folded
	await _frames(4)
	var fs: Control = ui._rail_host.find_child("FleetScroll", true, false)
	_check(fs != null and not fs.visible, "D3 Hide fleet folds the fleet rows away")
	var shown_b: Button = ui._rail_host.find_child("HideFleet", true, false)
	_check(shown_b != null and shown_b.text == "Show Fleet", "D3 the control then reads Show Fleet")
	var j = UI.read_map_prefs()
	_check(j.get("fleet_hidden") == true and j.has("quality"), "D3 the choice is written to the map prefs and keeps the map detail")
	# order 1: fold, then change the map detail; the fold must survive the detail save
	ui.set_map_quality("high")
	j = UI.read_map_prefs()
	_check(j.get("fleet_hidden") == true and j.get("quality") == "high", "D3 changing the map detail after folding keeps the fold")
	await _covered("fleet hidden")
	ui.queue_free()
	await _frames()
	await _new_ui()
	fs = ui._rail_host.find_child("FleetScroll", true, false)
	_check(fs != null and not fs.visible and ui.fleet_hidden and ui.map_quality == "high", "D3 a fresh map opens with the fleet still folded and the detail kept")
	ui.set_fleet_hidden(false)
	await _frames(4)
	fs = ui._rail_host.find_child("FleetScroll", true, false)
	_check(fs != null and fs.visible, "D3 Show fleet brings the rows back")
	# order 2: change the detail, then fold; both choices survive a fresh UI
	ui.set_map_quality("low")
	ui.set_fleet_hidden(true)
	ui.queue_free()
	await _frames()
	await _new_ui()
	_check(ui.fleet_hidden and ui.map_quality == "low", "D3 detail then fold: a fresh map keeps both choices")
	ui.set_fleet_hidden(false)
	await _frames(4)
	# press Hide, then rebuild the column at once (a new pick does this): the click still counts
	hide_b = ui._rail_host.find_child("HideFleet", true, false)
	if hide_b != null: hide_b.pressed.emit()
	ui._rebuild_rail()
	await create_timer(0.4).timeout
	await _frames(4)
	fs = ui._rail_host.find_child("FleetScroll", true, false)
	_check(ui.fleet_hidden and UI.read_map_prefs().get("fleet_hidden") == true and fs != null and not fs.visible, "D3 a rebuild right after Hide keeps the fleet folded and saved")
	ui.set_fleet_hidden(false)
	await _frames(4)
	# a big fleet: the rows scroll, the routes stay whole, nothing on the map goes under the column
	for i in 7: c.RUN["fleet"].append(c.newShip("penitent"))
	ui._rebuild_rail()
	await _frames(6)
	await _covered("10 ships")
	var orders: ScrollContainer = ui._rail_host.find_child("OrdersScroll", true, false)
	_check(orders != null and orders.get_child(0).get_combined_minimum_size().y <= orders.size.y + 1.0, "D1 every route row fits with ten ships")
	await _hunter()
	await _hunter_strip_and_bevel_cases()
	_accessibility()
	ui.queue_free()
	await _frames()
	UiScale.set_player(1.3)
	await _new_ui()
	await _covered("10 ships, Larger")
	_rows()
	orders = ui._rail_host.find_child("OrdersScroll", true, false)
	_check(orders != null and orders.get_child(0).get_combined_minimum_size().y <= orders.size.y + 1.0, "D1 every route row fits with ten ships at Larger")
	_accessibility()
	UiScale.set_player(1.0)
	_finish()


func _accessibility() -> void:
	var chart = ui.map3d
	var light := OmniLight3D.new()
	chart._sync_lights.append([light, 2.0])
	chart.set_accessibility(false, true)
	chart._live_frame(0.2)
	_check(is_equal_approx(light.light_energy, 1.4), "Reduce Flashing alone holds synchronized lights steady")
	chart._sync_lights.pop_back()
	light.free()
	chart.set_accessibility(true, true)
	chart._wake_samples.append({"time": chart._t})
	chart._uz_t = 1.1
	chart._live_frame(0.1)
	var position: Vector3 = chart.cam.position
	var clock: float = chart._t
	chart._pointer_offset = Vector2(0.5, -0.5)
	chart._live_frame(0.5)
	_check(chart.cam.position.is_equal_approx(position) and chart._t == clock, "Reduce Motion stops pointer drift and idle orbits")
	_check(chart._wake_samples.is_empty() and is_equal_approx(chart._uz, chart._uz_t), "Reduce Motion clears the wake and snaps zoom")


func _rows() -> void:
	for r in ui._routes:
		var b: Button = ui._rail_host.find_child("Route%d" % int(r["num"]), true, false)
		if b == null:
			_check(false, "D2 route %d has a row" % int(r["num"])); continue
		var words: Array = []
		_labels(b, words)
		var want: Array = [str(r["num"]), str(r["name"]).to_upper(), ui.route_fight_line(r)]
		if ui.route_reward_line(r) != "": want.append(ui.route_reward_line(r))
		_check(words == want, "D2 route %d shows only its name, fight and risk, reward %s" % [int(r["num"]), str(words)])
	var picked_row = ui._rows.filter(func(row): return row["id"] == ui.picked)
	_check(picked_row.size() == 1 and (picked_row[0]["num"] as Label).get_theme_color("font_color") == Frames.IVORY, "D2 the picked row's number is ivory, not ember")


func _labels(n: Node, out: Array) -> void:
	if n is Label and n.is_visible_in_tree() and n.text != "": out.append(n.text)
	for ch in n.get_children(): _labels(ch, out)


func _hunter() -> void:
	var chart = ui.map3d
	c.ensureHunter()["met"] = 0
	c.RUN["hunterStrike"] = false
	chart.sync()
	ui._rebuild_rail()
	await _frames(6)
	var hunter_id := ""; var plain_id := ""
	for id in chart._nodes:
		if chart.cam.is_position_behind(chart._nodes[id]["pos"]): continue
		if chart._nodes[id]["hunter"] and hunter_id == "": hunter_id = id
		elif not chart._nodes[id]["hunter"] and id != str(c.RUN.get("pos")) and plain_id == "": plain_id = id
	_check(hunter_id != "", "D4 the seeded run has a stop the Hunter holds")
	if hunter_id == "": return
	var picked_before := str(ui.picked)
	chart._set_hot(plain_id)
	chart.overlay.queue_redraw()
	await _frames(4)
	_check(not chart.hunter_callout_rect.has_area(), "D4 no Hunter card over a stop he does not hold")
	chart._set_hot(hunter_id)
	chart.overlay.queue_redraw()
	await _frames(4)
	chart._update_card()
	var r: Rect2 = chart.hunter_callout_rect
	_check(r.has_area(), "D4 the Hunter card shows over his stop")
	_check(str(ui.picked) == picked_before, "D4 hovering his stop leaves the picked jump alone")
	_check(chart.card.visible and r == Rect2(chart.card.position, chart.card.size), "D4 one popup: the stop's card is the only box over his stop, %s against %s" % [str(r), str(chart.card.get_rect())])
	var said := []
	_labels(chart.card, said)
	_check(said.has(str(View.hunter(c)["full"])), "D4 the card names the Hunter %s" % str(said))
	var col_edge := float(ui.px(UI.COL_W))
	_check(r.position.x >= col_edge and r.end.x <= 1920.0 and r.position.y >= 0.0 and r.end.y <= 1080.0, "D4 his card sits on the map, clear of the column %s" % str(r))
	chart._set_hot("")
	chart.overlay.queue_redraw()
	await _frames(4)
	_check(not chart.hunter_callout_rect.has_area() and not chart.card.visible, "D4 his card goes when the pointer leaves")
	# D5: the strip follows whether a next jump meets him
	var meets: bool = ui._routes.any(func(rr): return rr.get("hunter", false))
	var strip = ui._rail_host.find_child("HunterStrip", true, false)
	_check((strip != null) == meets, "D5 the Hunter strip shows only when a next jump meets him (meets=%s)" % str(meets))
	var key = ui._map_key()
	var dossier_in_key := key.find_child("Dossier", true, false) != null
	_check(dossier_in_key, "D5 the Dossier stays one click away in the Map key")
	key.free()


func _snap_rects(nodes: Array) -> Array:
	var out: Array = []
	for n in nodes:
		out.append((n as Control).get_global_rect() if is_instance_valid(n) and (n as Control).is_visible_in_tree() else Rect2())
	return out


func _same_rects(a: Array, b: Array) -> bool:
	if a.size() != b.size(): return false
	for i in a.size():
		var ra: Rect2 = a[i]; var rb: Rect2 = b[i]
		if ra.position.distance_to(rb.position) > 0.5 or ra.size.distance_to(rb.size) > 0.5: return false
	return true


func _tap_key(code: Key, settle := 4) -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code; e.physical_keycode = code
		e.unicode = 32 if code == KEY_SPACE else 0
		e.pressed = down
		root.push_input(e, true)
		await process_frame
	await _frames(settle)


func _tap_action(action: String, settle := 4) -> void:
	for down: bool in [true, false]:
		var e := InputEventAction.new()
		e.action = action; e.pressed = down
		root.push_input(e)
		await process_frame
	await _frames(settle)


func _check_raised_button(b: Button, tag: String) -> void:
	_check(b != null and b.is_visible_in_tree(), tag + ": raised button is visible")
	if b == null or not b.is_visible_in_tree(): return
	_check(b.alignment == HORIZONTAL_ALIGNMENT_CENTER and b.size_flags_vertical == Control.SIZE_SHRINK_CENTER,
		tag + ": centered text and SIZE_SHRINK_CENTER")
	var min_h := maxf(float(ui.px(40)), b.get_combined_minimum_size().y)
	_check(b.size.y >= min_h - 0.5 and b.size.x >= b.get_combined_minimum_size().x - 0.5,
		tag + ": height >= max(40 scaled px, min) and natural width (%s vs %.1f)" % [str(b.size), min_h])
	var f: Font = b.get_theme_font("font")
	var fs: int = b.get_theme_font_size("font_size")
	_check(fs >= ui.px(17), tag + ": font size >= 17 scaled px (%d vs %d)" % [fs, ui.px(17)])
	var tw: float = f.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var fh: float = f.get_height(fs)
	for st: String in ["normal", "hover", "pressed"]:
		var sb: StyleBox = b.get_theme_stylebox(st)
		_check(sb is StyleBoxTexture, tag + " " + st + ": uses T3 command StyleBoxTexture")
		if sb == null: continue
		var ml := sb.get_margin(SIDE_LEFT); var mr := sb.get_margin(SIDE_RIGHT)
		var mt := sb.get_margin(SIDE_TOP); var mb := sb.get_margin(SIDE_BOTTOM)
		var cw := b.size.x - ml - mr; var ch := b.size.y - mt - mb
		var cy := (mt + (b.size.y - mb)) * 0.5
		var ty0 := cy - fh * 0.5; var ty1 := cy + fh * 0.5
		var min_mb := float(ui.px(7)) - 1.5 if st == "pressed" else float(ui.px(8)) - 0.5
		_check(tw <= cw + 0.5 and fh <= ch + 0.5 and ty0 >= mt - 0.5 and ty1 <= b.size.y - mb + 0.5 and mb >= min_mb,
			tag + " " + st + ": text clears inner face and bottom lip (tw=%.1f/%.1f fh=%.1f/%.1f mt=%.1f mb=%.1f h=%.1f)" % [tw, cw, fh, ch, mt, mb, b.size.y])
	var sb_n: StyleBox = b.get_theme_stylebox("normal")
	var sb_p: StyleBox = b.get_theme_stylebox("pressed")
	var sb_f: StyleBox = b.get_theme_stylebox("focus")
	_check(sb_f != null, tag + ": focus stylebox present")
	if sb_n != null and sb_p != null:
		var sum_n := sb_n.get_margin(SIDE_TOP) + sb_n.get_margin(SIDE_BOTTOM)
		var sum_p := sb_p.get_margin(SIDE_TOP) + sb_p.get_margin(SIDE_BOTTOM)
		_check(absf(sum_n - sum_p) <= 0.5, tag + ": pressed vertical padding preserves normal total (%.1f vs %.1f)" % [sum_n, sum_p])
		var cn := (sb_n.get_margin(SIDE_TOP) + (b.size.y - sb_n.get_margin(SIDE_BOTTOM))) * 0.5
		var cp := (sb_p.get_margin(SIDE_TOP) + (b.size.y - sb_p.get_margin(SIDE_BOTTOM))) * 0.5
		_check(cp > cn and absf((cp - cn) - float(ui.px(1))) <= 1.0,
			tag + ": press center inset is 1 design px (delta=%.1f, px1=%d)" % [cp - cn, ui.px(1)])


func _check_strip_layout(tag: String, expect_portrait: bool) -> void:
	var strip: Control = ui._rail_host.find_child("HunterStrip", true, false)
	_check(strip != null and strip.is_visible_in_tree(), tag + ": HunterStrip visible")
	if strip == null: return
	_check(strip.size.x <= float(ui.px(460)) + 1.0, tag + ": HunterStrip fits 460 design px rail (%s)" % str(strip.size))
	var port: Control = strip.find_child("HunterPortrait", true, false)
	var bar: Control = strip.find_child("HunterBar", true, false)
	if expect_portrait:
		_check(port is TextureRect and port.is_visible_in_tree() and port.size == Vector2(ui.px(44), ui.px(44))
			and port.mouse_filter == Control.MOUSE_FILTER_IGNORE and port.focus_mode == Control.FOCUS_NONE
			and (port as TextureRect).stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_COVERED
			and (port as TextureRect).texture == ui.hunter_portrait(),
			tag + ": 44x44 non-interactive portrait matches hunter_portrait (%s)" % [str(port.size) if port != null else "null"])
		_check(bar == null, tag + ": portrait replaces old 3 px bar")
	else:
		_check(port == null and bar is ColorRect and is_equal_approx(bar.size.x, float(ui.px(3))),
			tag + ": missing texture falls back to 3 px bar")
	var nm: Label = strip.find_child("HunterName", true, false)
	var dossier: Button = strip.find_child("Dossier", true, false)
	var hide_b: Button = ui._rail_host.find_child("HideFleet", true, false)
	var jump_b: Control = ui._rail_host.find_child("JumpAction", true, false)
	_check(nm != null and nm.clip_text and nm.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS and nm.get_theme_font_size("font_size") >= ui.px(17),
		tag + ": HunterName ellipsizes at >= 17 px")
	_check_raised_button(dossier, tag + " Dossier")
	_check_raised_button(hide_b, tag + " " + (hide_b.text if hide_b != null else "HideFleet"))
	if dossier != null and dossier.get_parent() is Control:
		var row_c: Control = dossier.get_parent()
		_check(absf(dossier.get_global_rect().get_center().y - row_c.get_global_rect().get_center().y) <= 1.5,
			tag + ": Dossier vertically centered in portrait row")
		if nm != null:
			_check(not nm.get_global_rect().intersects(dossier.get_global_rect()), tag + ": HunterName clears Dossier")
		if port != null:
			_check(not port.get_global_rect().intersects(dossier.get_global_rect()) and not port.get_global_rect().intersects(nm.get_global_rect()),
				tag + ": portrait clears name and Dossier")
	# Plain links keep wrapper metadata, chevrons, and vertical fit.
	for lname: String in ["FleetRefits", "RouteDetails"]:
		var wrap_c: Control = ui._rail_host.find_child(lname, true, false)
		var lb: Button = wrap_c.get_meta("button", null) if wrap_c != null else null
		_check(lb != null and lb.has_meta("link_cue") and lb.size.y >= lb.get_theme_font("font").get_height(lb.get_theme_font_size("font_size")) - 0.5,
			tag + ": plain link " + lname + " keeps wrapper, chevron and fit")
	var vp_rect := Rect2(Vector2.ZERO, Vector2(root.size))
	_check(jump_b != null and jump_b.is_visible_in_tree() and ui._can_jump() and vp_rect.grow(1.0).encloses(jump_b.get_global_rect()),
		tag + ": Jump remains visible and accessible inside viewport")


func _hunter_strip_and_bevel_cases() -> void:
	var saved_size := root.size
	var saved_edges: Array = c.RUN["map"]["edges"].duplicate(true)
	var saved_assign = c.RUN["hunterAssign"].duplicate(true)
	var saved_hunters = c.RUN["hunters"].duplicate(true)
	var saved_hunter = c.RUN.get("hunter")
	var saved_strike = c.RUN.get("hunterStrike")
	var saved_hidden: bool = bool(ui.fleet_hidden)

	var h: Dictionary = c.ensureHunter()
	h["met"] = 0; h["dead"] = false; h["scars"] = 0; h["scarKinds"] = []
	c.RUN["hunterStrike"] = true
	ui.set_fleet_hidden(false)
	ui.render()
	await _frames(6)

	# 1) Empty vs scarred portrait (preserving #5101 defensive copy) + new commander succession + missing texture fallback.
	_check_strip_layout("unscarred", true)
	var tex_clean: Texture2D = (ui._rail_host.find_child("HunterPortrait", true, false) as TextureRect).texture
	h["scars"] = 2; h["scarKinds"] = []
	ui._rebuild_rail()
	await _frames(4)
	_check_strip_layout("scarred fallback", true)
	var tex_scarred: Texture2D = (ui._rail_host.find_child("HunterPortrait", true, false) as TextureRect).texture
	_check(tex_scarred != null and tex_scarred != tex_clean and h["scarKinds"] == [],
		"P6-01 scarred portrait updates texture without mutating empty scarKinds")
	h["scarKinds"] = ["cut", "melt"]
	ui._rebuild_rail()
	await _frames(4)
	_check_strip_layout("scarred explicit", true)
	var tex_ordered: Texture2D = (ui._rail_host.find_child("HunterPortrait", true, false) as TextureRect).texture
	_check(tex_ordered != null and tex_ordered != tex_clean and h["scarKinds"] == ["cut", "melt"],
		"P6-01 explicit scarKinds portrait renders without mutating order")
	var next_fac := "hullbreakers" if str(h["fac"]) != "hullbreakers" else "meridian"
	var succ: Dictionary = c.newHunter(next_fac)
	succ["met"] = 0; succ["scars"] = 0; succ["scarKinds"] = []
	c.RUN["hunterAssign"] = [next_fac, next_fac, next_fac]
	c.RUN["hunters"] = {next_fac: succ}
	c.RUN["hunter"] = succ
	ui._rebuild_rail()
	await _frames(4)
	_check_strip_layout("new commander", true)
	var tex_succ: Texture2D = (ui._rail_host.find_child("HunterPortrait", true, false) as TextureRect).texture
	_check(tex_succ != null and tex_succ != tex_scarred, "P6-01 new commander replaces previous Hunter portrait")
	var keep_fac := str(succ["fac"])
	succ["fac"] = "unknown_no_art"
	ui._hunter_key = ""
	ui._rebuild_rail()
	await _frames(4)
	_check_strip_layout("missing texture", false)
	succ["fac"] = keep_fac
	ui._hunter_key = ""

	# 2) Clipped long name keeps Hunter unclipped, Dossier natural width, full name in Dossier overlay.
	var keep_name := str(succ["name"])
	succ["name"] = "Valkorion Imperator Dreadblade Sovereign of the Ashfall Reaches"
	ui._rebuild_rail()
	await _frames(4)
	_check_strip_layout("long name", true)
	var strip: Control = ui._rail_host.find_child("HunterStrip", true, false)
	var tag_lbl: Label = strip.find_children("*", "Label", true, false)[0]
	var tag_w := tag_lbl.get_theme_font("font").get_string_size(tag_lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1, tag_lbl.get_theme_font_size("font_size")).x
	_check(tag_lbl.text == "Hunter" and not tag_lbl.clip_text and tag_lbl.size.x >= tag_w - 1.0,
		"P6-01 Hunter label stays unclipped beside long commander name")

	# 3) Pointer, keyboard, and controller activation + stable sibling rects across rest, hover, focus, press.
	var dossier: Button = strip.find_child("Dossier", true, false)
	var siblings := [
		ui._rail_host.find_child("SectorHeader", true, false),
		ui._rail_host.find_child("FleetBlock", true, false),
		strip,
		ui._rail_host.find_child("RouteBlock", true, false),
		strip.find_child("HunterPortrait", true, false),
		strip.find_child("HunterName", true, false),
		dossier,
		ui._rail_host.find_child("HideFleet", true, false),
	]
	var rest_rects := _snap_rects(siblings)
	var d_center := dossier.get_global_rect().get_center()
	var hov := InputEventMouseMotion.new(); hov.position = d_center; hov.global_position = d_center
	root.push_input(hov, true)
	await _frames(2)
	_check(_same_rects(rest_rects, _snap_rects(siblings)), "P6-01 hover on Dossier keeps sibling rects steady")
	dossier.grab_focus()
	await _frames(2)
	_check(_same_rects(rest_rects, _snap_rects(siblings)), "P6-01 keyboard focus on Dossier keeps sibling rects steady")
	var m_down := InputEventMouseButton.new()
	m_down.button_index = MOUSE_BUTTON_LEFT; m_down.pressed = true; m_down.position = d_center; m_down.global_position = d_center
	root.push_input(m_down, true)
	await _frames(2)
	_check(_same_rects(rest_rects, _snap_rects(siblings)), "P6-01 pressed Dossier keeps sibling rects steady")
	var m_up := InputEventMouseButton.new()
	m_up.button_index = MOUSE_BUTTON_LEFT; m_up.pressed = false; m_up.position = d_center; m_up.global_position = d_center
	root.push_input(m_up, true)
	await _frames(4)
	_check(ui._overlay == "dossier", "P6-01 pointer click on Dossier opens overlay")
	var dos_words := []
	if is_instance_valid(ui._map_overlay_panel): _labels(ui._map_overlay_panel, dos_words)
	_check(dos_words.any(func(w): return str(w).to_upper().contains(succ["name"].to_upper())),
		"P6-01 Dossier overlay retains full long commander name")
	await _tap_key(KEY_ESCAPE)
	_check(ui._overlay == "", "P6-01 Esc closes Dossier overlay")
	dossier = ui._rail_host.find_child("Dossier", true, false)
	dossier.grab_focus()
	await _frames(2)
	await _tap_key(KEY_ENTER)
	_check(ui._overlay == "dossier" and not ui.map3d._flying, "P6-01 keyboard Enter on Dossier opens overlay without jumping")
	await _tap_key(KEY_ESCAPE)
	dossier = ui._rail_host.find_child("Dossier", true, false)
	dossier.grab_focus()
	await _frames(2)
	_check(ui._overlay == "" and root.gui_get_focus_owner() == dossier, "P6-01 Dossier holds focus before ui_accept")
	await _tap_action("ui_accept")
	_check(ui._overlay == "dossier" and not ui.map3d._flying, "P6-01 ui_accept action on Dossier opens overlay without jumping")
	ui._close_overlay()
	await _frames(4)
	var reset_m := InputEventMouseMotion.new(); reset_m.position = Vector2(1, 1); reset_m.global_position = Vector2(1, 1)
	root.push_input(reset_m, true)
	succ["name"] = keep_name

	# 4) 1080p and 1440p across 1.0, 1.15, 1.3 scales with shown/hidden fleet, 3 routes, closed and open overlay.
	var saved_pos = c.RUN.get("pos")
	var cols: Array = c.RUN["map"]["cols"]
	var three_pos := str(saved_pos)
	var three_next_col: Array = cols[int(c.findNode(three_pos)["col"]) + 1]
	if three_next_col.size() < 3:
		for ci in range(cols.size() - 2):
			if cols[ci + 1].size() >= 3:
				three_pos = str(cols[ci][0]["id"])
				three_next_col = cols[ci + 1]
				break
	c.RUN["pos"] = three_pos
	for cand in three_next_col:
		if c.availableNodes().size() >= 3: break
		if not c.availableNodes().has(cand["id"]):
			c.RUN["map"]["edges"].append([three_pos, cand["id"]])
	c.mapScreen()
	for win: Vector2i in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.size = win
		for sc: float in [1.0, 1.15, 1.3]:
			UiScale.set_player(sc)
			ui._rescale()
			for fold: bool in [false, true]:
				ui._store_fleet_hidden(fold)
				ui.render()
				await _frames(6)
				var mtag := "%dx%d %.2f %s" % [win.x, win.y, sc, "hidden" if fold else "shown"]
				_check_strip_layout(mtag, true)
				_check(ui._routes.size() >= 3, mtag + ": three route rows rendered (%d)" % ui._routes.size())
				ui._open_overlay("dossier")
				await _frames(4)
				_check(ui._overlay == "dossier" and is_instance_valid(ui._map_overlay_panel) and ui._can_jump(),
					mtag + ": open Dossier overlay keeps Jump accessible")
				ui._close_overlay()
				await _frames(2)

	# Restore window, scale, fleet fold, pos, edges, and Hunter state.
	c.RUN["pos"] = saved_pos
	c.RUN["map"]["edges"] = saved_edges
	c.RUN["hunterAssign"] = saved_assign
	c.RUN["hunters"] = saved_hunters
	c.RUN["hunter"] = saved_hunter
	c.RUN["hunterStrike"] = saved_strike
	c.mapScreen()
	ui._store_fleet_hidden(saved_hidden)
	root.size = saved_size
	UiScale.set_player(1.0)
	ui._rescale()
	ui.render()
	await _frames(6)


func _write_pref(hidden: bool) -> void:
	var f = FileAccess.open(SCRATCH, FileAccess.WRITE)
	f.store_string(JSON.stringify({"quality": "low", "fleet_hidden": hidden}))
	f.close()


func _finish() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH))
	print("MAP_D2 fails=%d" % fails)
	quit(1 if fails else 0)
