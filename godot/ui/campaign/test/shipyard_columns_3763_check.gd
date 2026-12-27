extends SceneTree
## Refs #3763 run 2. The R1 shipyard's side columns (the market rail and the inspector) must show every row whole, or show a
## visible scroll bar thumb when the column truly overflows. Neon's look (PR 3780) found "Full specs" cut to a 3 px stub
## and the last market row cut to a sliver, because the repair tip took a full-width row above the columns and the
## VScrollBar track was a bare StyleBoxEmpty (0 px, no thumb).
## Builds the R1 shipyard (Sunward Crusade start fleet, repair tip on) at 2560x1377 (UI scale 1.275), 1920x1080 and
## 1280x1024, with 3 and then 4 fleet ships, and fails when:
##   - the theme's VScrollBar is 0 px wide, or a shown column bar is under 4 px;
##   - a button or label inside a column is clipped by its column while that column shows no bar;
##   - at 2560x1377 and 1920x1080, the "Full specs" row is not whole without scrolling;
##   - the repair tip is shown but does not sit in the gantry column (its old full-width row squeezed both columns).
## godot --headless --path godot --script res://ui/campaign/test/shipyard_columns_3763_check.gd

const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Teaching := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const UiScale := preload("res://ui/ui_scale.gd")

const SIZES := [Vector2i(2560, 1377), Vector2i(1920, 1080), Vector2i(1280, 1024)]
const WHOLE_SPECS_AT := [Vector2i(2560, 1377), Vector2i(1920, 1080)]

var c := Campaign.new()
var ui: CanvasLayer
var fails := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, msg: String) -> void:
	if ok:
		print("ok   " + msg)
		return
	fails += 1
	printerr("FAIL " + msg)


func settle(n := 6) -> void:
	for i in n:
		await process_frame


func _yard() -> Yard:
	for ch in ui.page_box.get_children():
		if ch is Yard and not ch.is_queued_for_deletion():
			return ch
	return null


# Leaf controls the player reads or presses: a clipped one is what Neon saw as a sliver.
func _leaves(sc: ScrollContainer) -> Array:
	var out := []
	if sc.get_child_count() == 0:
		return out
	for n in (sc.get_child(0) as Node).find_children("*", "", true, false):
		if not (n is Button or n is Label or n is RichTextLabel):
			continue
		var cn := n as Control
		if not cn.is_visible_in_tree() or cn.size.y < 1.0:
			continue
		if n is Label and (n as Label).text.strip_edges().is_empty():
			continue
		out.append(cn)
	return out


func _column(sc: ScrollContainer, name: String, tag: String) -> void:
	if sc == null or not is_instance_valid(sc):
		check(false, "%s: %s exists" % [tag, name])
		return
	var view := sc.get_global_rect()
	var bar := sc.get_v_scroll_bar()
	var thumb := bar.is_visible_in_tree() and bar.size.x >= 4.0
	if bar.is_visible_in_tree():
		check(bar.size.x >= 4.0, "%s: %s scroll bar is shown and %.0f px wide (needs >= 4)" % [tag, name, bar.size.x])
	var clipped := []
	for cn: Control in _leaves(sc):
		var r := cn.get_global_rect()
		if not r.intersects(view):
			continue   # wholly below the fold: the bar says it is there
		if view.grow(0.5).encloses(r):
			continue
		var shown := r.intersection(view).size.y
		clipped.append("%s (%.0f of %.0f px)" % [_name(cn), shown, r.size.y])
	check(clipped.is_empty() or thumb,
		"%s: %s rows are whole, or the column shows its bar (clipped: %s)" % [tag, name, ", ".join(clipped) if not clipped.is_empty() else "none"])
	print("     %s: %s view %s, bar %s %.0f px, %d clipped" % [tag, name, str(view.size), "shown" if bar.is_visible_in_tree() else "hidden", bar.size.x, clipped.size()])


func _name(cn: Control) -> String:
	var t := ""
	if cn is Button: t = (cn as Button).text
	elif cn is Label: t = (cn as Label).text
	elif cn is RichTextLabel: t = (cn as RichTextLabel).get_parsed_text()
	t = t.strip_edges().replace("\n", " ")
	return "\"%s\"" % (t.substr(0, 32) if t.length() > 32 else t)


func _specs_whole(yard: Yard, tag: String) -> void:
	# Shipyard R6 (issue 3352): FULL SPECS sits in the inspector console's action column, beside the armament scroll.
	var sc: Control = yard._inspector_panel
	if sc == null or not is_instance_valid(sc):
		check(false, "%s: the inspector console exists for the Full specs check" % tag)
		return
	var specs: Button = null
	for n in sc.find_children("*", "Button", true, false):
		var b := n as Button
		if b.is_visible_in_tree() and (b.text == "Full specs" or b.get_meta("disclosure", "") == "Full specs"):
			specs = b
			break
	check(specs != null, "%s: the Full specs row is in the inspector" % tag)
	if specs == null:
		return
	var r := specs.get_global_rect()
	check(sc.get_global_rect().grow(0.5).encloses(r),
		"%s: Full specs row is whole without scrolling (row %s, column %s)" % [tag, str(r), str(sc.get_global_rect())])


func _tip(yard: Yard, tag: String) -> void:
	if ui.teaching.current != "c_shipyard":
		check(false, "%s: the repair tip is shown on the R1 shipyard (current %s)" % [tag, ui.teaching.current])
		return
	var card: Control = ui.teaching.hud.tipcard
	var bay := yard._stage.get_parent() as Control
	check(card != null and card.is_visible_in_tree() and bay.is_ancestor_of(card),
		"%s: the repair tip sits in the gantry column, not a full-width row above the side columns" % tag)
	if card == null:
		return
	var tr := card.get_global_rect()
	for pair in [[yard.market_scroll, "broker"], [yard.inspector_scroll, "inspector"]]:
		var sc := pair[0] as ScrollContainer
		if sc == null or not is_instance_valid(sc):
			check(false, "%s: the %s scroll exists for the tip check" % [tag, pair[1]])
			continue
		check(not tr.grow(-1.0).intersects(sc.get_global_rect()), "%s: the repair tip clears the %s column" % [tag, pair[1]])


func _pass(ships: int) -> void:
	for res: Vector2i in SIZES:
		root.size = res
		ui._rescale()
		ui.render()
		ui._teaching_screen()
		await settle()
		var tag := "%d ships %dx%d k%.3f" % [ships, res.x, res.y, ui.k]
		var yard := _yard()
		check(yard != null, tag + ": shipyard mounted")
		if yard == null:
			continue
		_tip(yard, tag)
		_column(yard.inspector_scroll, "inspector", tag)
		if res in WHOLE_SPECS_AT:
			check(yard._fleet_scroll is Yard.YardFleetColumn and yard._fleet_scroll.get_global_rect().end.x <= yard._stage.global_position.x,
				tag + ": the fleet stands beside the bay")
			_column(yard._fleet_scroll, "fleet", tag)
			_specs_whole(yard, tag)
		else:
			check(yard._fleet_scroll is Yard.FleetCardStrip and yard._stage.get_global_rect().encloses(yard._fleet_scroll.get_global_rect()),
				tag + ": the fleet strip is in the bay")
		yard._set_tab("broker")
		await settle(4)
		var fleet := yard._fleet_scroll.get_global_rect()
		if res in WHOLE_SPECS_AT:
			check(fleet.end.x <= yard._tab_drawer.global_position.x, tag + ": fleet left of Broker")
		else:
			check(fleet.position.y >= maxf(yard._tab_drawer.get_global_rect().end.y, yard._inspector_panel.get_global_rect().end.y),
				tag + ": strip below Broker and inspector")
		_column(yard.market_scroll, "broker", tag)
		yard._set_tab("drydock")
		await settle(4)


func _run() -> void:
	var err := c.load_tables()
	if not err.is_empty():
		printerr("table load error: " + err)
		quit(2)
		return
	c.persist_on = false
	c.fixed_clock = true
	c.save_path = "user://shipyard_columns_3763_save.json"
	# Tips on with a fresh profile, held in memory only: the R1 shots' first shipyard shows the repair tip.
	Teaching._opts = {"tipsOff": false, "tips": {"start": true, "turns": true}}
	Teaching._opts_loaded = true
	Teaching._opts_migrate = false
	UiScale.set_player(1.0)
	root.content_scale_size = Vector2i.ZERO
	root.size = SIZES[0]

	# The theme itself: an empty track gave every scroll column 0 px and no thumb.
	var th: Theme = UiF2.build_theme(1.275)
	var track := th.get_stylebox("scroll", &"VScrollBar")
	var grab := th.get_stylebox("grabber", &"VScrollBar")
	check(track != null and track.get_minimum_size().x >= 4.0,
		"theme VScrollBar track is at least 4 px wide (%s)" % (str(track.get_minimum_size().x) if track != null else "none"))
	check(grab != null and not (grab is StyleBoxEmpty), "theme VScrollBar thumb draws something")

	ui = UI.new()
	root.add_child(ui)
	ui.bind(c)
	ui.use_3d_map = false
	ui.teaching.disabled = false
	await settle()

	# The R1 shot profile (campaign/test/r1_ui_shots.gd): Sunward Crusade start fleet, then a sector flagship hull added.
	c.rng.rnd_seed(4242)
	var M = c.META
	M["renown"] = 100; M["admirals"] = {"vex": true}; M["unlocked"] = {"chest1": true}
	c.titleScreen(); c.act("newRunScreen"); c.act("pickFaction", "sunward")
	c.act("startRun"); c.act("pickAspect", c.W["aspOffer"][0]); c.act("closeModal")
	await settle()
	var yard_node := {"id": "r1y", "type": "shipyard", "col": 3, "row": 0}
	c.shipyardScreen(yard_node)
	await settle()
	check(c.RUN["fleet"].size() == 3, "R1 start fleet has 3 ships (%d)" % c.RUN["fleet"].size())
	await _pass(c.RUN["fleet"].size())
	c.RUN["fleet"].append(c.newShip("c_boss"))
	c.shipyardScreen(yard_node)
	await settle()
	await _pass(c.RUN["fleet"].size())

	UiScale.set_player(1.0)
	ui.queue_free()
	await settle()
	preload("res://render/static_caches.gd").clear_all()
	print("SHIPYARD COLUMNS 3763 " + ("PASS" if fails == 0 else "FAIL: %d" % fails))
	quit(0 if fails == 0 else 1)
