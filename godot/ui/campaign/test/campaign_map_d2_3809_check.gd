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


func _write_pref(hidden: bool) -> void:
	var f = FileAccess.open(SCRATCH, FileAccess.WRITE)
	f.store_string(JSON.stringify({"quality": "low", "fleet_hidden": hidden}))
	f.close()


func _finish() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH))
	print("MAP_D2 fails=%d" % fails)
	quit(1 if fails else 0)
