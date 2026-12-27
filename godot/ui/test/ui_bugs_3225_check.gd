extends SceneTree
# Issue 3225: the UI bugs Neon found (contrib/neon/reviews/ui_ux_direction_1206.md rows 1, 2, 5, 7, 8, 10, 11, 12) that need
# no design pick. Each item has its own check here, at 2560x1440 unless it says otherwise:
#   1. the hover tip never covers a visible ship plate (hud.gd _place_tip);
#   2. the ship hover names its shield sides in words and never prints a raw "sides 0 0 0 0" (battle.gd _ship_tip);
#   3. with no ship up, one "pick a ship" prompt, not two (ledger.gd _ship_block and the status line);
#   4. no captain card floats on the shelf when the captain has no perk; the captain stays on the name's hover;
#   5 and 6 are the shipyard: covered in ui/campaign/test/shipyard_gantry_test.gd and in _yard() below;
#   7. every weapon name on the battle shelf shows whole (no "...") at 1440 and 1080.
# Issue 4830: 3, 4 and 7 have their rows on the live deck, whose hovers hold the names, and on the old deck, which stays until D6.
# Run: godot --headless --path godot --script res://ui/test/ui_bugs_3225_check.gd

const HUD := preload("res://ui/battle/hud.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const DeployGrid := preload("res://ui/battle/deploy_grid.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const C := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")

var fails := 0


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


func _initialize() -> void:
	_run.call_deferred()


func weapon_names() -> Array:
	var t: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	var names: Array = []
	for fac in t["tables"]["FAC_WNAMES"]:
		for kind in t["tables"]["FAC_WNAMES"][fac]:
			names.append(str(t["tables"]["FAC_WNAMES"][fac][kind]))
	return names


func gun(i: int, name: String) -> Dictionary:
	return Deck.with_specs([{"i": i, "name": name, "arc": "P", "kind": "battery", "range": 5, "distance": 6, "hit": -1, "why": "out of range",
		"ready": true, "cost": "free", "desc": "Port broadside, 3x6 damage, range 5"}])[0]


func ship(ws: Array, trait_line := "Concentrated fire improves weapon damage this turn.") -> Dictionary:
	return {"name": "Unyielding Oath", "cls": "Vigil-class cruiser", "side": "player", "flag": true, "hp": 135, "maxHp": 135,
		"sh": [12, 15, 20, 11], "shMax": 80, "shp": 73, "code": "V15_37", "stats": "Hull 135/135", "move": [0, 4], "turns": 1,
		"captain_data": {"full_name": "Ilsa Marr", "callsign": "Cinder", "trait_line": trait_line},
		"tag": "UP", "danger": 0, "flags": "", "weapons": ws, "orders": []}


func feed(h, panel: Dictionary, card: Dictionary) -> void:
	h.set_info({"foe_name": "Meridian Directorate", "foe_ships": 2, "heat": 3, "heat_tip": "Heat 3 of 9."})
	h.set_top(1, "Your turn (3 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)
	h.set_roster([{"id": "p0", "name": "Unyielding Oath", "cls": "Picket", "code": "V15_37", "hp": 135, "maxHp": 135, "shMax": 55,
		"shp": 43, "status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 0}])
	h.set_panel(panel)
	h.set_target({})
	h.set_card(card)
	h.set_phase("player", "", -1.0, {})
	h.hide_ask()


func _run() -> void:
	for sz in [Vector2i(2560, 1440), Vector2i(1920, 1080)]:
		root.size = sz
		root.content_scale_size = Vector2i.ZERO
		await process_frame
		var h = HUD.new()
		root.add_child(h)
		await process_frame
		await process_frame
		var tag := "%dx%d" % [sz.x, sz.y]
		await _weapon_names(h, tag)
		if sz.x == 2560:
			await _prompts(h, tag)
			await _captain(h, tag)
			await _tip_off_plates(h, tag)
		else:
			await _resize_overlays(h)
		h.queue_free()
		await process_frame
	_ship_tip()
	_reasons_once()
	print("%s: issue 3225 UI bugs: %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


# Issue 3706: a scale change replaces the HUD root, while Battle keeps its grid.
func _resize_overlays(h: HUD) -> void:
	var sizes := [Vector2i(1280, 720), Vector2i(1920, 1080)]
	var grid := DeployGrid.new()
	h.add_child(grid)
	var cells := [{"q": 0, "r": 0, "open": true}, {"q": 1, "r": 0, "open": false}]
	grid.show_zone({"picked": {"id": "p0"}, "hexes": cells}, {"hexes": cells, "units": []})
	h.show_ask({"kind": "skill_target", "key": "deploy", "id": "p0", "n": "Deploy", "q": "Choose a hex.",
		"opts": [{"id": "skip_skill_target", "n": "Skip"}]})
	for sz in sizes:
		var previous := h.root.get_instance_id()
		root.size = sz
		h._process(0.2)
		await process_frame
		await process_frame
		var tag := str(sz)
		check(h.root.get_instance_id() != previous and h.root.get_index() < grid.get_index() \
			and grid.is_visible_in_tree() and grid.size == Vector2(sz), tag + " grid stays above the replacement root")
		check(h.ask_panel == h.ledger and h.ledger.items.any(func(it): return it.t == "DEPLOY"),
			tag + " deployment prompt survives")
		var point := grid.centre(Vector2i.ZERO)
		grid.point_at(point)
		check(not h.ledger._has_point(point) and grid.hover == Vector2i.ZERO and grid.open_at(point) == Vector2i.ZERO \
			and grid.open_at(grid.centre(Vector2i.RIGHT)) == null, tag + " highlight and pick only the open hex")
	grid.free()
	h.hide_ask()

	var rows := []
	for i in 18:
		rows.append(["Debris %d" % i, "#887766", "Cover"])
	h.set_legend("Terrain", "", rows)
	h.toggle_legend()
	for i in 60:
		h.add_log("Turn %d" % i, "p")
	h.toggle_log()
	var actions := []
	h.action.connect(func(act: String, _arg: Variant): actions.append(act))
	for sz in sizes:
		h.show_menu("Menu", [["Resume", "back"]])
		var previous := h.root.get_instance_id()
		root.size = sz
		h._process(0.2)
		await process_frame
		await process_frame
		var tag := str(sz)
		check(h.root.get_instance_id() != previous and h.legend_open and h.legend.visible and h.log_panel.visible \
			and h.legend.get_index() < h.log_panel.get_index() and h.log_panel.get_index() < h.menu_block.get_index() \
			and h.menu_block.get_index() < h.menu.get_index(), tag + " history above terrain and below menu and blocker")
		h.hide_menu()
		await process_frame
		var overlap := h.log_text.get_global_rect().intersection(h.legend.get_global_rect())
		var bar := h.log_text.get_v_scroll_bar()
		bar.value = bar.max_value
		var before := bar.value
		await _mouse_button(overlap.get_center(), MOUSE_BUTTON_WHEEL_UP)
		check(overlap.has_area() and bar.value < before, tag + " history scrolls over the expanded terrain key")
		var close := h.log_panel.find_children("*", "Button", true, false).front() as Button
		var point := close.get_global_rect().get_center()
		actions.clear()
		await _mouse_button(point, MOUSE_BUTTON_LEFT)
		check(h.legend.get_global_rect().has_point(point) and h.legend_open and actions == ["log"],
			tag + " Close receives the click over the expanded terrain key")


func _mouse_button(point: Vector2, button: MouseButton) -> void:
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = button
		click.pressed = down
		click.position = point
		click.global_position = point
		root.push_input(click)
		await process_frame


# 7. weapon names whole: the six longest names in the game on one ship
func _weapon_names(h, tag: String) -> void:
	var names := weapon_names()
	var L = h.ledger
	names.sort_custom(func(a, b): return L._width(a, L.f_med, 17) > L._width(b, L.f_med, 17))
	var ws: Array = []
	for i in 6:
		ws.append(gun(i, names[i]))
	feed(h, ship(ws), {"name": "Unyielding Oath", "tag": "UP", "steps": [], "say": "", "buttons": [{"text": "End ship (Space)", "act": "end", "on": true, "big": true}]})
	await process_frame
	L.layout()
	var rows: Array = ws.map(func(g): return L.hits.filter(func(x): return str(x.tip).begins_with(str(g.name) + "\n") and L.weapons_r.encloses(x.r)))
	check(L.range_deck and rows.all(func(r): return r.size() == 1), "%s: on the live ruler each row's hover opens with its gun's whole name (%s)" % [tag, rows.map(func(r): return r.size())])
	check(not L.items.any(func(it): return str(it.t).ends_with("...")), "%s: nothing on the live deck ends in an ellipsis" % tag)
	L.range_deck = false
	L.layout()
	var texts: Array = L.items.map(func(it): return str(it["t"]))
	var cut: Array = texts.filter(func(t: String): return t.ends_with("..."))
	var whole: Array = ws.filter(func(g): return str(g["name"]) in texts)
	check(whole.size() == 6, "%s: all six of the longest weapon names show whole (longest: %s)" % [tag, names[0]])
	check(cut.is_empty(), "%s: nothing on the shelf ends in an ellipsis %s" % [tag, str(cut)])
	L.range_deck = true


# 3. one prompt with no ship up
func _prompts(h, tag: String) -> void:
	feed(h, {}, {"name": "Pick a ship", "tag": "YOUR TURN", "steps": [], "say": "Pick a ship: click one of yours or press Tab.",
		"hint": "Click one of your ships (green ring) or press Tab.", "buttons": [{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true}]})
	await process_frame
	var L = h.ledger
	L.layout()
	var lit: Array = L.marks.filter(func(m): return m.k == "order" and m.look == &"act")
	var said: Array = L.hits.filter(func(x): return str(x.tip).contains("Click one of your ships"))
	check(lit.size() == 1 and lit[0].shape == &"disc" and str(lit[0].words).to_lower() == "next ship" and L.hits[lit[0].hit].act == "next",
		"%s: with no ship up the live deck's one ember button is Next ship (%s)" % [tag, str(lit.map(func(m): return m.words))])
	check(said.size() == 1 and not L.items.any(func(it): return str(it.t).to_lower().contains("pick")), "%s: and one hover says how to pick a ship (%d)" % [tag, said.size()])
	L.range_deck = false
	L.layout()
	var picks: Array = h.ledger.items.filter(func(it): return str(it["t"]).to_lower().contains("pick"))
	check(picks.size() == 1, "%s: one pick-a-ship prompt on the shelf, not two: %s" % [tag, str(picks.map(func(it): return it["t"]))])
	L.range_deck = true


# 4. no floating captain card without a perk; the name's hover keeps the captain
func _captain(h, tag: String) -> void:
	var L = h.ledger
	for perk: String in ["", "Concentrated fire improves weapon damage this turn."]:
		feed(h, ship([gun(0, "Sear battery")], perk), {"name": "Unyielding Oath", "tag": "UP", "steps": [], "say": "", "buttons": []})
		await process_frame
		L.layout()
		var line := "Captain Ilsa Marr / Cinder. " + (perk if perk != "" else "No captain perk yet.")
		check(L.hits.filter(func(x): return x.act == "pick" and str(x.tip).contains(line)).size() == 1 and not L.marks.any(func(m): return m.k == "portrait"),
			"%s: on the live deck the picked tile's hover names the captain and the perk, with no card (%s)" % [tag, line])
	L.range_deck = false
	feed(h, ship([gun(0, "Sear battery")], ""), {"name": "Unyielding Oath", "tag": "UP", "steps": [], "say": "", "buttons": []})
	await process_frame
	L.layout()
	var texts: Array = L.items.map(func(it): return str(it["t"]))
	check(not L.marks.any(func(m): return m.k == "portrait") and not texts.has("No captain perk yet"),
		"%s: no captain card floats on the shelf when there is no perk" % tag)
	check(L.hits.any(func(x): return str(x.get("tip", "")).contains("Captain Ilsa Marr / Cinder. No captain perk yet.")),
		"%s: the ship name's hover still names the captain and says no perk yet" % tag)
	feed(h, ship([gun(0, "Sear battery")]), {"name": "Unyielding Oath", "tag": "UP", "steps": [], "say": "", "buttons": []})
	await process_frame
	L.layout()
	check(L.marks.any(func(m): return m.k == "portrait"), "%s: a captain with a perk keeps the card" % tag)
	L.range_deck = true
	L.mark()


# 1. the hover tip moves off a plate that sits where it would open
func _tip_off_plates(h, tag: String) -> void:
	var at := Vector2(1200, 600)
	h.show_tip("[b]Hullbreaker raider[/b]\nHull 80/80   Shield pool 40/40\nA second line of words\nAnd a third", at)
	await process_frame
	var free_rect: Rect2 = h.tip.get_global_rect()
	# Put a plate right where the tip just opened, then hover again at the same point.
	var data := {"name": "Resolve of the Reach", "friend": true, "disabled": false, "crippled": false, "spent": false,
		"shield": 20.0, "shield_max": 40.0, "generator_lost": false, "hunter": false, "hull_fraction": 1.0, "up": false, "sections": []}
	h.plates_root.set_ship("p9", free_rect.get_center(), data, false, 40.0, h.k, 1)
	var plate: Control = h.plates_root.plates["p9"]
	plate.show()
	plate.size = free_rect.size * Vector2(0.5, 0.5)
	plate.position = free_rect.position + free_rect.size * 0.25
	check(h.plates_root.visible_rects().size() == 1, "%s: the plate layer reports its visible plate" % tag)
	h.show_tip("[b]Hullbreaker raider[/b]\nHull 80/80   Shield pool 40/40\nA second line of words\nAnd a third", at)
	await process_frame
	var tip_rect: Rect2 = h.tip.get_global_rect()
	check(not tip_rect.intersects(plate.get_global_rect()), "%s: the hover tip does not cover a visible ship plate (tip %s, plate %s)" % [tag, str(tip_rect), str(plate.get_global_rect())])
	# Artoo on PR 3229: two plates stacked over the start, so one up-or-down pass bounces between them; the clear spot is
	# below the lower plate. Both plates span the right and the left candidate, and the tip stays above the shelf.
	h.plates_root.set_ship("p8", free_rect.get_center(), data, false, 40.0, h.k, 1)
	var upper: Control = h.plates_root.plates["p8"]
	upper.show()
	var y0 := free_rect.position.y
	var th := free_rect.size.y
	var span_x := at.x - free_rect.size.x - 60.0
	var span_w := free_rect.size.x * 2.0 + 120.0
	plate.position = Vector2(span_x, y0 - 30.0)
	plate.size = Vector2(span_w, 100.0)
	# the upper plate runs from the top of the board down to just past where "above the lower plate" would sit
	upper.position = Vector2(span_x, 10.0)
	upper.size = Vector2(span_w, y0 - 30.0 - th + 40.0 - 10.0)
	h.show_tip("[b]Hullbreaker raider[/b]\nHull 80/80   Shield pool 40/40\nA second line of words\nAnd a third", at)
	await process_frame
	tip_rect = h.tip.get_global_rect()
	h.ledger.ensure_layout()
	check(not tip_rect.intersects(plate.get_global_rect()) and not tip_rect.intersects(upper.get_global_rect()),
		"%s: with two plates stacked over the start the tip finds the clear spot (tip %s)" % [tag, str(tip_rect)])
	check(tip_rect.position.y >= 0.0 and tip_rect.end.y <= h.ledger.sheet_r.position.y,
		"%s: the moved tip stays on the board above the shelf (tip end %d, shelf %d)" % [tag, tip_rect.end.y, h.ledger.sheet_r.position.y])
	plate.hide()
	upper.hide()
	h.show_tip("x", at)
	await process_frame
	h.tip.visible = false
	h.plates_root.remove_ship("p9")
	h.plates_root.remove_ship("p8")


# 2. the ship hover's shield line in words
func _ship_tip() -> void:
	var b = Battle.new()
	b.disp = {}
	var u := {"id": "e1", "side": "enemy", "flagship": false, "name": "Hullbreaker raider", "cls": "Frigate", "hp": 80, "maxHp": 80,
		"sh": [0, 0, 0, 0], "shMax": 40, "shp": 40, "activated": false}
	var t: String = b._ship_tip(u)
	check(not t.contains("sides 0 0 0 0") and not t.contains("Sides catch"), "a ship whose sides catch nothing gets no raw side numbers: " + t.replace("\n", " | "))
	u["sh"] = [7, 3, 2, 4]
	t = b._ship_tip(u)
	var words := RegEx.create_from_string("\\[[^\\]]*\\]").sub(t, "", true)
	check(words.contains("Sides catch prow 7, port 4, starboard 3, rear 2"), "side numbers come with their names: " + words.replace("\n", " | "))
	b.free()


# 6. a disabled reason prints once per group (buttons under one heading); every button keeps it on hover
func _reasons_once() -> void:
	var y = Yard.new()
	var col := VBoxContainer.new()
	col.add_child(y._section("Hulls for sale"))
	var buttons: Array = []
	for i in 3:
		var b := Button.new()
		b.text = "Buy for %d" % (100 + i)
		buttons.append(b)
		y._with_reason(col, b, "Not enough command points.")
	col.add_child(y._section("Captured hulls"))
	var later := Button.new()
	later.text = "Buy for 90"
	y._with_reason(col, later, "Not enough command points.")
	var lines := 0
	for item in col.get_children():
		for c in item.get_children():
			if c is Label and c.text == "Not enough command points.":
				lines += 1
	check(lines == 2, "one disabled reason per heading group, not one per button (%d lines for 4 buttons under 2 headings)" % lines)
	check((buttons + [later]).all(func(b): return b.tooltip_text.contains("Not enough command points.")), "every button keeps its reason on hover")
	col.free()
	y.free()
