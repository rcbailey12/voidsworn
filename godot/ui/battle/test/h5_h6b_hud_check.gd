extends SceneTree
## Issues 3350 & 3370 (R570): headless check for the H8-1 / H8-5 collapsible split-corner battle HUD
## and the H6-B hover-then-pin target card.
## Opens the real HUD with rules-derived 6 vs 6 fleet data and live battle.tscn, verifying:
##   1. Default H8-1 compact corners (ship card bottom-left, weapons stacked over orders bottom-right,
##      open bottom center >= 50%, authored SVG art, zero circles/rings);
##   2. Collapse toggle switches to H8-5 micro corners (smaller ship card, tighter weapons list,
##      single-row icon-only orders with name + hotkey on hover) and expands back to H8-1;
##   3. Settings save & reload persistence (battle_deck_collapsed defaults to false, survives save + reload);
##   4. H6-B Stage 1 hover readout & Stage 2 pinned target card (called-shot picking, inspection toggle,
##      X, Esc and empty-space close paths, Fire commits, zero rings on fire);
##   5. Zero overlaps at 6 vs 6 in both H8-1 and H8-5 states, plus 17 px text floor and 4.5:1 contrast.
## Run: godot --headless --path godot --script res://ui/battle/test/h5_h6b_hud_check.gd

const HUD := preload("res://ui/battle/hud.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Main := preload("res://main/main.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const ShipSections := preload("res://ui/battle/ship_section_state.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails := 0


func _init() -> void:
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


static func _lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.722 * 0.0 + 0.0722 * f.call(c.b)


static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func _make_6v6_api() -> API:
	var camp := Campaign.new()
	camp.persist_on = false
	camp.fixed_clock = true
	var cerr := camp.load_tables()
	var api := API.new()
	var err := api.load_rules()
	check(cerr == "" and err == "", "loaded godot/rules and campaign tables cleanly (%s %s)" % [cerr, err])
	camp.seed_rng(3350)
	camp.newRun("vex", "sunward")
	# Grow the starting 3-ship fleet to 6 real hulls through campaign rules.
	var extra_hulls := [["cathedral", "Resolve of the Reach"], ["penitent", "Ash Vigil"], ["harrow", "Pale Ember"]]
	for item in extra_hulls:
		var s: Dictionary = camp.newShip(item[0])
		s["name"] = item[1]
		camp.RUN["fleet"].append(s)
	# Put the cathedral battleship first so active ship matches H5's Bastion silhouette and rules speed.
	var fleet: Array = camp.RUN["fleet"]
	var cath_idx := -1
	for i in fleet.size():
		if str(fleet[i].get("tpl", "")) == "cathedral":
			cath_idx = i
			break
	if cath_idx > 0:
		var cath = fleet[cath_idx]
		fleet.remove_at(cath_idx)
		fleet.push_front(cath)
	var enemy_fleet := [
		{"tpl": "c_raider"},
		{"tpl": "c_raider"},
		{"tpl": "c_raider"},
		{"tpl": "c_raider"},
		{"tpl": "c_raider"},
		{"tpl": "c_raider"},
	]
	api.new_battle(camp.RUN,
		{"campaign": true, "seed": 3350, "kind": "battle", "obj": "rout", "col": 1, "map": "open", "shape": "open", "arena": "strip",
			"fac": "hullbreakers", "enemies": enemy_fleet})
	return api


func _click_event(p: Vector2, pressed := true) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.position = p
	e.global_position = p
	e.pressed = pressed
	return e


func _run() -> void:
	var api := _make_6v6_api()
	var view := api.view()
	var players: Array = []
	var enemies: Array = []
	for u in view["units"]:
		if u["squadron"] or u["dead"]:
			continue
		if u["side"] == "player":
			players.append(u)
		else:
			enemies.append(u)
	check(players.size() == 6 and enemies.size() == 6, "6 vs 6 rules battle created (%d vs %d)" % [players.size(), enemies.size()])

	# Wound active ship's MID and break ENG in rules to verify paper-doll + crippled move pips from real rules values.
	var p0_id := str(players[0]["id"])
	var p0_ru: Dictionary = api.unit(p0_id)
	p0_ru["sec"]["mid"]["hp"] = int(round(float(p0_ru["sec"]["mid"]["max"]) * 0.65))
	p0_ru["sec"]["eng"]["hp"] = 0
	p0_ru["sec"]["eng"]["broken"] = true
	p0_ru["st"]["engine"] = maxi(0, int(p0_ru["speed"]) - 1)
	p0_ru["mp"] = maxi(1, int(p0_ru["speed"]) - int(p0_ru["st"]["engine"]))
	p0_ru["shp"] = int(round(float(p0_ru["shMax"]) * 0.7))

	# Damage enemy 0's ENG to broken so called-shot testing verifies broken section cannot be called.
	var e0_id := str(enemies[0]["id"])
	var e1_id := str(enemies[1]["id"])
	var e0_ru: Dictionary = api.unit(e0_id)
	var e1_ru: Dictionary = api.unit(e1_id)
	e0_ru["sec"]["eng"]["hp"] = 0
	e0_ru["sec"]["eng"]["broken"] = true
	view = api.view()
	var by_id := {}
	for u in view["units"]:
		by_id[str(u["id"])] = u

	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	await process_frame

	var h := HUD.new()
	root.add_child(h)
	await process_frame
	await process_frame

	# Feed H5 deck + left fleet rail from real rules values.
	h.set_info({"foe_name": "Ashfall Hullbreakers", "foe_ships": enemies.size(), "heat": 2, "heat_tip": "Threat 2 of 9."})
	h.set_command("Fire for Effect", true, true, false, "+15 aim this round.")
	h.set_top(2, "Your turn (6 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)

	var roster: Array = []
	var ship_codes := ["V17_37", "V15_37", "V14_23", "V14_23", "V15_37", "V14_23"]
	for i in players.size():
		var pu: Dictionary = by_id[str(players[i]["id"])]
		roster.append({
			"id": str(pu["id"]), "name": str(pu["name"]), "cls": str(pu["cls"]), "code": ship_codes[i % ship_codes.size()],
			"hp": float(pu["hp"]), "maxHp": float(pu["maxHp"]), "shMax": float(pu["shMax"]), "shp": float(pu["shp"]),
			"status": "Acting" if i == 0 else "Ready", "sel": i == 0, "done": false, "flag": i == 0, "new": false, "danger": 0,
		})
	h.set_roster(roster)

	var p0_v: Dictionary = by_id[p0_id]
	var p0_secs := ShipSections.read(p0_v)
	var p0_weapons: Array = []
	for w in p0_v["weapons"]:
		var wi := int(w["i"])
		var rw: Dictionary = p0_ru["weapons"][wi]
		p0_weapons.append({
			"i": wi, "name": str(w["name"]), "kind": str(w["kind"]), "arc": str(w["arc"]),
			"range": int(rw["r"]), "distance": 4, "hit": 44 if wi == 0 else (54 if wi == 2 else -1),
			"why": "ready" if wi in [0, 2] else ("no enemy in arc" if wi == 1 else "out of range"),
			"ready": true, "armed": false, "dmg": 12, "cost": "free", "desc": str(w["name"]),
		})
	h.set_panel({
		"id": p0_id, "name": str(p0_v["name"]), "cls": str(p0_v["cls"]), "side": "player", "flag": true,
		"code": "V17_37", "hp": float(p0_v["hp"]), "maxHp": float(p0_v["maxHp"]),
		"sh": p0_v["sh"], "shMax": float(p0_v["shMax"]), "shp": float(p0_v["shp"]),
		"sections": p0_secs, "section_losses": ShipSections.losses(p0_secs),
		"move": [int(p0_ru["mp"]), maxi(1, int(p0_ru["speed"]) - int(p0_ru["st"]["engine"]))],
		"base_speed": int(p0_ru["speed"]),
		"arm": int(round(float(p0_ru["armor"]) * 100.0)), "turns": int(p0_v["turnsLeft"]),
		"stats": "Hull %d/%d   Armor %d%%   Evasion %d" % [int(p0_v["hp"]), int(p0_v["maxHp"]), int(round(float(p0_ru["armor"]) * 100.0)), int(p0_ru["ev"])],
		"captain": "Captain Vex", "weapons": p0_weapons,
		"orders": [
			{"text": "Brace (B)", "act": "brace", "on": true, "tip": "Brace."},
			{"text": "Surge", "act": "ability", "ability": "surge", "on": true, "tip": "Surge shields."},
			{"text": "Turn left (Q)", "act": "rotl", "on": true, "tip": "Turn left."},
			{"text": "Turn right (E)", "act": "rotr", "on": true, "tip": "Turn right."},
		],
	})
	h.set_card({
		"name": str(p0_v["name"]), "say": "", "hint": "Pick a target or end ship.",
		"buttons": [
			{"text": "Undo (Backspace)", "act": "undo", "on": true},
			{"text": "End ship (Space)", "act": "end", "on": true, "big": true},
			{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true},
		],
	})
	h.add_log("Contact: Ashfall Hullbreakers, 6 ships on scanners.", "e")
	h.ledger.ensure_layout()
	await process_frame

	# 1. Verify default H8-1 split-corner deck, open bottom center, authored SVGs, zero circles, and H8-5 collapse toggle.
	check(not h.deck_collapsed and not h.ledger.deck_collapsed, "Default battle deck starts expanded (H8-1)")
	check(h.ledger.ship_r.has_area() and h.ledger.weapons_r.has_area() and h.ledger.orders_r.has_area() and h.ledger.has_method("_orders"),
		"1080p H8-1: split-corner ship, weapons, and orders panels are laid out and _orders is exposed")
	var h8_1_ship: Rect2 = h.ledger.ship_r
	var h8_1_weapons: Rect2 = h.ledger.weapons_r
	var h8_1_orders: Rect2 = h.ledger.orders_r
	var open_center_1: float = h8_1_orders.position.x - h8_1_ship.end.x
	check(h8_1_weapons.end.y <= h8_1_orders.position.y and absf(h8_1_ship.end.y - h8_1_orders.end.y) <= 2.0,
		"1080p H8-1: weapons stack above orders on the right and both corners snap to the bottom baseline")
	check(open_center_1 >= 960.0 and not h.over_ui(Vector2(960.0, 1020.0)),
		"1080p H8-1: bottom center stays wide open (%.0f px clear, %.1f%% of width)" % [open_center_1, open_center_1 / 1920.0 * 100.0])
	var led_src := FileAccess.get_file_as_string("res://ui/battle/ledger.gd")
	check(not led_src.contains("shield_ring") and not led_src.contains("draw_circle") and not led_src.contains("draw_arc"),
		"H8 bottom deck draws zero circles or shield rings")
	# Issue 3370 run 4 (Neon r3): no code-drawn box behind section labels, labels inside the hull, no mipmaps on 9-patch
	# frames, and the H8-5 section tile is light authored metal (intact must not read near-black).
	check(not led_src.contains("WELL_BASE, 0.86"), "H8 ship card draws no flat code box behind its section labels")
	var sec_out := 0
	var sec_n := 0
	for it in h.ledger.items:
		if str(it.role) == "section":
			sec_n += 1
			if not h.ledger.ship_doll_hull_rect.grow(1.0).encloses(h.ledger.item_rect(it)):
				sec_out += 1
	check(sec_n == 0 or (h.ledger.ship_doll_hull_rect.has_area() and sec_out == 0),
		"H8-1 PROW/MID/ENG labels sit inside the hull outline (%d labels, %d outside)" % [sec_n, sec_out])
	var parts: Array = h.ledger.items.filter(func(it): return str(it.role) == "section")
	parts.sort_custom(func(a, b): return float(a.x) < float(b.x))
	check(parts.map(func(it): return str(it.t)) == ShipSections.CELLS,
		"H8-1 player cutaway reads PROW | MID | ENG left-to-right like the floating plate")
	var frame_tex: Texture2D = H5.card_box().texture
	check(frame_tex != null and not frame_tex.get_image().has_mipmaps(), "9-patch frames load without mipmaps (crisp bevels)")
	var tile_img: Image = H5.theme_tex("section_tile").get_image()
	var c := tile_img.get_pixel(tile_img.get_width() / 2, tile_img.get_height() / 5)
	check(c.get_luminance() > 0.7, "H8-5 section tile's state plate is light metal, so the intact tint reads as intact (luminance %.2f)" % c.get_luminance())
	check(H5.deck_box().texture != null and H5.ember_box("normal").texture != null and H5.theme_tex("pip_move_lit") != null
		and H5.theme_tex("pip_move_crippled") != null and Icons.glyph("deck_collapse") != null and Icons.glyph("deck_expand") != null
		and Icons.glyph("brace") != null and Icons.glyph("surge") != null and Icons.glyph("turn_left") != null
		and Icons.glyph("turn_right") != null and Icons.glyph("undo") != null and Icons.glyph("arc_fore") != null,
		"Authored H8/H5 SVG frames, move pips, arc icons, and order icons load cleanly")

	# Verify clicking the collapse toggle button emits deck_collapse and switches cleanly to H8-5 micro corners.
	var toggle_seen: Array = []
	var tog_cb := func(n: String, _arg: Variant) -> void:
		if n == "deck_collapse":
			toggle_seen.append(n)
			h.set_deck_collapsed(not h.deck_collapsed)
	h.action.connect(tog_cb)
	check(h.ledger.toggle_r.has_area(), "1080p H8-1: collapse toggle control has a clickable rect")
	h.ledger._gui_input(_click_event(h.ledger.toggle_r.get_center(), true))
	h.ledger._gui_input(_click_event(h.ledger.toggle_r.get_center(), false))
	h.ledger.ensure_layout()
	var h8_5_ship: Rect2 = h.ledger.ship_r
	var h8_5_weapons: Rect2 = h.ledger.weapons_r
	var h8_5_orders: Rect2 = h.ledger.orders_r
	var open_center_5: float = h8_5_orders.position.x - h8_5_ship.end.x
	check(toggle_seen.size() == 1 and h.deck_collapsed and h.ledger.deck_collapsed,
		"Clicking collapse control switches deck to H8-5 compact mode")
	check(h8_5_ship.get_area() < h8_1_ship.get_area() and h8_5_weapons.size.y < h8_1_weapons.size.y
		and h8_5_orders.size.y < h8_1_orders.size.y and open_center_5 > open_center_1,
		"H8-5 micro corners shrink ship, weapons, and orders while widening open center (%.0f -> %.0f px)" % [open_center_1, open_center_5])
	# H8-5 orders above End Ship (the commit row, issue 4030) are icon-only on one row, with full name and hotkey in hover tips.
	var order_acts := ["brace", "ability", "rotl", "rotr", "command", "undo", "next"]
	var h8_5_order_hits: Array = h.ledger.hits.filter(func(hit): return str(hit.act) in order_acts)
	var h8_5_ys := {}
	var h8_5_tips_ok := true
	var h8_5_icon_only := true
	for hit in h8_5_order_hits:
		var hr: Rect2 = hit.r
		h8_5_ys[int(round(hr.position.y))] = true
		var tip := str(hit.tip)
		if hit.act == "brace" and not tip.contains("Brace (B)"):
			h8_5_tips_ok = false
		if hit.act == "rotl" and not tip.contains("Turn left (Q)"):
			h8_5_tips_ok = false
		if hit.act == "rotr" and not tip.contains("Turn right (E)"):
			h8_5_tips_ok = false
		if hit.act == "undo" and not tip.contains("Backspace"):
			h8_5_tips_ok = false
		for it in h.ledger.items:
			if hr.grow(-1.0).intersects(h.ledger.item_rect(it)):
				h8_5_icon_only = false
	check(h8_5_order_hits.size() >= 5 and h8_5_ys.size() == 1,
		"H8-5 places orders on a single horizontal row above End Ship (%d buttons, %d row(s))" % [h8_5_order_hits.size(), h8_5_ys.size()])
	check(h8_5_icon_only, "H8-5 order row is icon-only with zero text clutter on the buttons")
	check(h8_5_tips_ok, "H8-5 icon-only order buttons expose full name and hotkey on hover")

	# Issue 4128 (#003): H8-5 merges PROW | MID | ENG directly into the 3-section paper-doll silhouette (zero duplicate section_tile marks).
	check(not h.ledger.marks.any(func(m): return str(m.get("k", "")) == "section_tile"),
		"H8-5 merges section readout into paper-doll silhouette with zero duplicate section_tile blocks")
	var h5_sec_out := 0
	var h5_sec_n := 0
	for it in h.ledger.items:
		if str(it.role) == "section":
			h5_sec_n += 1
			if not h.ledger.ship_doll_hull_rect.grow(2.0).encloses(h.ledger.item_rect(it)):
				h5_sec_out += 1
	check(h5_sec_n == 3 and h.ledger.ship_doll_hull_rect.has_area() and h5_sec_out == 0,
		"H8-5 PROW/MID/ENG labels sit cleanly on the merged hull silhouette (%d labels, %d outside)" % [h5_sec_n, h5_sec_out])
	# Click toggle again to expand back to H8-1.
	h.ledger._gui_input(_click_event(h.ledger.toggle_r.get_center(), true))
	h.ledger._gui_input(_click_event(h.ledger.toggle_r.get_center(), false))
	h.ledger.ensure_layout()
	h.action.disconnect(tog_cb)
	check(toggle_seen.size() == 2 and not h.deck_collapsed and not h.ledger.deck_collapsed
		and h.ledger.ship_r == h8_1_ship and h.ledger.orders_r == h8_1_orders,
		"Clicking toggle again expands cleanly back to H8-1 default corners")

	# 2. Build rules-derived H6-B hover & pinned payloads for enemies 0 and 1.
	var e0_v: Dictionary = by_id[e0_id]
	var e1_v: Dictionary = by_id[e1_id]
	var e0_secs := ShipSections.read(e0_v)
	var e1_secs := ShipSections.read(e1_v)
	var aim_cost := int(api.R.calledAim())
	var crit_bonus := int(api.R.calledCrit())
	var e0_hover := {
		"id": e0_id, "name": str(e0_v["name"]), "side": "enemy", "hunter": false,
		"hp": float(e0_v["hp"]), "maxHp": float(e0_v["maxHp"]), "shp": float(e0_v["shp"]), "shMax": float(e0_v["shMax"]),
		"best_hit": 54, "no_shot": "",
	}
	var e0_card := {
		"id": e0_id, "name": str(e0_v["name"]), "side": "enemy", "cls": str(e0_v["cls"]), "code": "C13s_23", "hunter": false,
		"hp": float(e0_v["hp"]), "maxHp": float(e0_v["maxHp"]), "sh": e0_v["sh"], "shp": float(e0_v["shp"]), "shMax": float(e0_v["shMax"]),
		"arm": int(round(float(e0_ru["armor"]) * 100.0)), "ev": int(e0_ru["ev"]), "sections": e0_secs,
		"damage_summary": "ENG BROKEN", "defenses": "Armor 20% -> 11%, evasion 4",
		"called": {"sec": "", "aim": aim_cost, "crit": crit_bonus, "secs": [
			{"id": "prow", "name": "Weapons", "ok": true},
			{"id": "mid", "name": "Midship", "ok": true},
			{"id": "eng", "name": "Engines", "ok": false},
		]},
		"weapon_odds": [
			{"i": 0, "name": "Heavy sear flank battery", "arc": "P", "ready_fire": true, "hit": 44, "dmg": 11, "armed": false, "best": false},
			{"i": 1, "name": "Heavy sear flank battery", "arc": "S", "ready_fire": false, "hit": -1, "dmg": 0, "reason": "Out of arc", "armed": false, "best": false},
			{"i": 2, "name": "Oath lance", "arc": "F", "ready_fire": true, "hit": 54, "dmg": 14, "armed": false, "best": true},
			{"i": 3, "name": "Spark flak", "arc": "T", "ready_fire": false, "hit": -1, "dmg": 0, "reason": "Point defense", "armed": false, "best": false},
		],
		"bearing": 2, "hit": 54, "exp_shields": 7, "exp_hull": 18, "can_call": true,
		"los_blocked": false, "los_text": "", "line": "Both guns in arc: about 25 damage: 7 to shields, 18 to hull.",
	}
	var e1_card := {
		"id": e1_id, "name": str(e1_v["name"]), "side": "enemy", "cls": str(e1_v["cls"]), "code": "C14s_23", "hunter": false,
		"hp": float(e1_v["hp"]), "maxHp": float(e1_v["maxHp"]), "sh": e1_v["sh"], "shp": float(e1_v["shp"]), "shMax": float(e1_v["shMax"]),
		"arm": int(round(float(e1_ru["armor"]) * 100.0)), "ev": int(e1_ru["ev"]), "sections": e1_secs,
		"damage_summary": "",
		"called": {},
		"weapon_odds": [
			{"i": 0, "name": "Sear battery", "arc": "P", "ready_fire": false, "hit": -1, "dmg": 0, "reason": "Out of range (16 hexes, range 5)", "armed": false, "best": false},
			{"i": 1, "name": "Oath lance", "arc": "F", "ready_fire": false, "hit": -1, "dmg": 0, "reason": "No line of sight", "armed": false, "best": false},
		],
		"bearing": 0, "hit": -1, "exp_shields": 0, "exp_hull": 0, "can_call": false,
		"los_blocked": true, "los_text": "Blocked by station.", "line": "Blocked by station.",
	}

	# 3. Stage 1 Hover Readout check (labelled hull/shield/best hit %, pointer-transparent, hides old KEEL tip).
	h.show_tip("Stale ship tip", Vector2(960, 420))
	h.set_hover_ship(e0_hover, Vector2(960, 420), Rect2(910, 385, 100, 70))
	await process_frame
	check(h.target_card.hover_pill.visible and not h.is_target_pinned(), "H6-B Stage 1: hovering a ship shows floating hover readout without pinning")
	check(not h.tip.visible, "H6-B Stage 1: opening hover readout hides old KEEL hover tip")
	check(h.target_card.hover_pill.mouse_filter == Control.MOUSE_FILTER_IGNORE, "H6-B Stage 1: hover readout never consumes board clicks")
	await process_frame
	check(h.target_card.leader.size() == 2, "H6-B Stage 1: the floating hover readout ties to its ship with one short line")
	var hov_texts := PackedStringArray()
	for sg in h.target_card._hover_segments():
		hov_texts.append(str(sg.get("t", "")))
	var hov_joined := " | ".join(hov_texts)
	check(hov_joined.contains("HULL ") and hov_joined.contains("SH ") and hov_joined.contains("BEST 54%"),
		"H6-B Stage 1: hover readout labels HULL, SH, and BEST hit %% (%s)" % hov_joined)

	# 4. Stage 2 Pin on Click + Top-Down Paper-Doll + Labelled Numbers + Ship Clear + Single-Card Switch.
	var actions_seen: Array = []
	h.action.connect(func(n: String, arg: Variant) -> void: actions_seen.append([n, arg]))

	# A ship near the far right edge (Run 1's 04_3_enemy_clicked.png): the docked card stays clear of it on its own baseline.
	var right_edge_ship := Rect2(1720, 420, 140, 84)
	check(h.click_ship(e0_card, right_edge_ship.get_center(), right_edge_ship), "H6-B Stage 2: clicking enemy 0 pins full target card")
	await process_frame
	check(h.is_target_pinned() and h.pinned_target_id() == e0_id and h.target_card.pinned_card.visible, "Pinned card is visible for enemy 0")
	check(not h.target_card.hover_pill.visible and not h.tip.visible, "Hover readout and KEEL tip hide when ship is pinned")
	check(not h.target_card.pinned_rect().intersects(right_edge_ship),
		"Docked card stays clear of a target ship box at the right edge (%s vs %s)" % [str(h.target_card.pinned_rect()), str(right_edge_ship)])
	# Issue 4269 (Ryan's pick 2A): one seat on the deck's shared baseline, and no wire across the board.
	check(is_equal_approx(h.target_card.pinned_rect().end.y, h.ledger.orders_r.end.y) and is_equal_approx(h.target_card.pinned_rect().end.y, h.ledger.ship_r.end.y),
		"Docked card shares the bottom baseline of the Ship Card and the Orders deck")
	h.target_card.queue_redraw()
	await process_frame
	await process_frame
	check(h.target_card.leader.is_empty(), "Docked card draws no leader wire to its ship")
	# Even if a terrain/move tip opens near the pinned card, KEEL tip must never overlap the pinned card!
	h.show_tip("Move here\n4 movement.", h.target_card.pinned_rect().get_center())
	await process_frame
	check(not h.tip.visible or not h.tip.get_global_rect().grow(-1.0).intersects(h.target_card.pinned_rect().grow(-1.0)),
		"KEEL hover tip never overlaps the pinned H6-B target card")
	h.show_tip("", Vector2.ZERO)

	check(h.target_card.close_rect.size.x >= 28.0 and h.target_card.close_rect.size.y >= 28.0, "Pinned card has a visible >= 28x28 close button")
	# Issue 3370 run 5 (Ryan Dec 13: "the over explaining via text. Esc and x to close"): the X button is the visible close
	# path. The tip still names Esc and empty space.
	check(not h.target_card.items.any(func(it): return str(it.get("role", "")) == "close_hint" or str(it.get("t", "")).begins_with("Close:")),
		"Pinned card prints no close how-to footer (the X button shows how to close)")
	check(h.target_card.hits.any(func(hit): return hit.act == "close" and "Esc" in hit.tip and "right-click" in hit.tip and "ship again" not in hit.tip),
		"Pinned card's X button tip names Esc and quick right-click")
	check(not h.target_card.fire_rect.has_area() and not h.target_card.hits.any(func(hit): return str(hit.act) == "fire"),
		"Issue 4128 (#007): target card never renders a duplicate floating Fire button")
	var tc_src := FileAccess.get_file_as_string("res://ui/battle/target_card.gd")
	check(not tc_src.contains("shield_ring") and not tc_src.contains("draw_circle") and not tc_src.contains("draw_arc"),
		"H6-B target card draws no circle or ring shield halo around the target")
	var arm_svg := FileAccess.get_file_as_string("res://ui/battle/icons/h5/stat_armor.svg")
	check(arm_svg.contains("<circle") and not arm_svg.contains("C26 22.5"),
		"Armour icon is an authored riveted armour plate, not a heraldic shield")
	check(FileAccess.file_exists("res://ui/battle/icons/ships_top/C14s_23.png") and FileAccess.file_exists("res://ui/battle/icons/ships_top/V17_37.png"),
		"Top-down real ship silhouettes exist under icons/ships_top/")
	check(H5.target_brackets_box(false).texture != null and H5.target_brackets_box(true).texture != null
		and H5.shield_bar_track_box().texture != null and H5.shield_bar_fill_box().texture != null,
		"Authored SVG textures load for angular corner brackets and Glacier shield bar")

	# What the volley takes from the shield and the hull it leaves print once, each by its icon (issue 4742).
	var labels_seen := {}
	var plate_overhang := false
	var doll_hull_r: Rect2 = h.target_card.paper_doll_hull_rect
	var chips: Dictionary = h.target_card.section_chips
	for it in h.target_card.items:
		labels_seen[str(it.t)] = true
		if str(it.role) == "loss":
			var plate_item := Rect2(float(it.x), float(it.y), float(it.w), float(it.h))
			if not h.target_card.impact.tags.any(func(tag): return Rect2(tag.r).encloses(plate_item)):
				plate_overhang = true
	# The live defense figures are on the hull meter.
	var hull_tip := str(h.target_card._meter_tip("hull", 40, 80))
	var figures: Array = h.target_card.impact.marks.map(func(m): return m.id)
	check(figures.size() == 2 and figures[0] in ["shield", "shield_break"] and figures[1] in ["hull", "skull"] and h.target_card.items.any(func(it): return str(it.role) == "sh_loss") and not labels_seen.has("ARM") and not labels_seen.has("EVD")
		and hull_tip == "40 of 80 hull left, with armor 20% -> 11% and evasion 4.",
		"Pinned card leads its shield and hull figures with their icons; armor and evasion live in the hull tip (%s)" % hull_tip)
	check(not labels_seen.has("ENG BROKEN") and h.target_card.section_rects.prow.end.x <= h.target_card.section_rects.mid.position.x,
		"Pinned cutaway shows damage once without ENG BROKEN repeat and keeps PROW on the left")
	check(doll_hull_r.has_area() and h.target_card._well_rect.encloses(doll_hull_r) and chips.size() == 3 and not plate_overhang and h.target_card.impact.tags.size() > 0,
		"Each loss figure sits strictly inside its plate and the hull outline inside its frame (no overhang)")

	# Click PROW, MID, and broken ENG on the pinned target's silhouette (RULEBOOK 9.5), then on the top of each slice.
	var tops := {}
	for sec in h.target_card.section_rects:
		tops[sec] = Rect2(Rect2(h.target_card.section_rects[sec]).position, Vector2(h.target_card.section_rects[sec].size.x, 8.0))
	for rects: Dictionary in [h.target_card.section_rects, tops]:
		actions_seen.clear()
		var where := "slice's edge" if rects == tops else "paper-doll"
		for sec in ["prow", "mid", "eng"]:
			var sr: Rect2 = rects.get(sec, Rect2())
			check(sr.has_area(), "Target %s exposes clickable rect for %s" % [where, sec.to_upper()])
			h.target_card._on_pinned_gui_input(_click_event(sr.get_center(), true))
			h.target_card._on_pinned_gui_input(_click_event(sr.get_center(), false))
		var called_emitted := actions_seen.filter(func(a): return a[0] == "called").map(func(a): return a[1])
		check(called_emitted == ["prow", "mid"], "Clicking PROW and MID on the %s emits called shots; broken ENG cannot be called (%s)" % [where, str(called_emitted)])

	# Verify pinned card text floor >= 17 px, contrast >= 4.5:1 (against actual drawn bg), and zero internal text overlap.
	var card_items: Array = h.target_card.items
	var card_overlaps := 0
	var card_min_fs := 999.0
	var card_min_c := 99.0
	for i in card_items.size():
		var it: Dictionary = card_items[i]
		card_min_fs = minf(card_min_fs, float(it.size))
		var r := Rect2(float(it.x), float(it.y), float(it.w), float(it.h))
		var bg: Color = it.get("bg", H5.DECK_BASE)
		card_min_c = minf(card_min_c, _contrast(it.col, bg))
		for j in range(i + 1, card_items.size()):
			var r2 := Rect2(float(card_items[j].x), float(card_items[j].y), float(card_items[j].w), float(card_items[j].h))
			if r.grow(-1.0).intersects(r2.grow(-1.0)):
				card_overlaps += 1
	check(card_min_fs >= 17.0, "Pinned card text meets 17 px floor (smallest %.0f)" % card_min_fs)
	check(card_min_c >= 4.5, "Pinned card contrast >= 4.5:1 (lowest %.2f)" % card_min_c)
	check(card_overlaps == 0, "Pinned card has zero text overlaps (%d)" % card_overlaps)

	# Selecting another enemy moves the single pinned card to enemy 1 and shows labelled per-gun reach reasons.
	check(h.click_ship(e1_card, Vector2(1280, 360), Rect2(1220, 320, 120, 80)), "Selecting a second enemy moves the pinned card to enemy 1")
	check(h.pinned_target_id() == e1_id and h.target_card.pinned_card.visible, "Only one card is pinned at a time, now showing enemy 1")
	# Issue 4030 R3: only guns that can fire get a row (no "+N can't fire" line); with none, the No shot pill's tip names each
	# gun's reason and reach.
	check(not h.target_card.items.any(func(it): return str(it.t).contains("can't fire") or str(it.role) == "weapon_idle")
		and not h.target_card.items.any(func(it): return str(it.role) == "weapon")
		and h.target_card.items.any(func(it): return str(it.role) == "los" and str(it.t) in ["No shot", "Line blocked"])
		and h.target_card.hits.any(func(x): return str(x.get("tip", "")).contains("Sear battery is out of range (16 hexes, range 5)")),
		"No gun can fire: no idle line, the No shot or Line blocked pill names each gun's reason ('16 hexes, range 5') on hover")

	# 5. Test ALL FOUR ways to close the pinned card!
	# Way 1: Visible Close button on the pinned card.
	actions_seen.clear()
	var close_pt := h.target_card.close_rect.get_center()
	h.target_card._on_pinned_gui_input(_click_event(close_pt, true))
	h.target_card._on_pinned_gui_input(_click_event(close_pt, false))
	check(not h.is_target_pinned() and not h.target_card.pinned_card.visible and actions_seen.any(func(a): return a[0] == "close_target"),
		"Close way 1: clicking visible Close button closes the pinned card")

	# Way 2: Esc key.
	h.click_ship(e0_card, Vector2(1050, 420))
	check(h.is_target_pinned(), "Re-pinned enemy 0 for Esc close check")
	check(h.handle_escape() and not h.is_target_pinned() and not h.target_card.pinned_card.visible,
		"Close way 2: pressing Esc closes the pinned card")

	# Way 3: Clicking empty space (outside HUD & outside card).
	h.click_ship(e0_card, Vector2(1050, 420))
	var inside_card := h.target_card.pinned_rect().get_center()
	check(h.over_ui(inside_card) and not h.handle_empty_click(inside_card), "Clicking inside pinned card is caught by UI and does not treat as empty space")
	var empty_spot := Vector2(600, 260)
	if h.over_ui(empty_spot):
		empty_spot = Vector2(960, 120)
	check(not h.over_ui(empty_spot) and h.handle_empty_click(empty_spot) and not h.is_target_pinned(),
		"Close way 3: clicking empty space closes the pinned card")

	# Way 4: Clicking an inspected enemy again.
	h.click_ship(e1_card, Vector2(1050, 420))
	check(h.is_target_pinned(), "Pinned out-of-range enemy for same-ship click close check")
	check(not h.click_ship(e1_card, Vector2(1050, 420)) and not h.is_target_pinned() and not h.target_card.pinned_card.visible,
		"Close way 4: clicking an un-aimed ship again closes the pinned card")

	# 6. Full 6 vs 6 no-overlap check with pinned card + hover readout + all 12 ship plates active!
	h.click_ship(e0_card, Vector2(1180, 420))
	h.set_hover_ship({"id": str(players[1]["id"]), "name": str(players[1]["name"]), "side": "player", "hunter": false,
		"hp": float(players[1]["hp"]), "maxHp": float(players[1]["maxHp"]), "shp": float(players[1]["shp"]), "shMax": float(players[1]["shMax"]),
		"best_hit": -1, "no_shot": ""}, Vector2(720, 380))
	h.ledger.ensure_layout()
	h._layout()

	var vs := Vector2(1920, 1080)
	var scr := Rect2(Vector2.ZERO, vs)
	var pin_r := h.target_card.pinned_rect()
	var hov_r := h.target_card.hover_rect()
	check(scr.encloses(pin_r) and scr.encloses(hov_r), "6v6: pinned card and hover readout stay fully on screen")
	check(not pin_r.intersects(hov_r), "6v6: hover readout and pinned target card do not overlap")
	var card_hits_hud := false
	for b: Rect2 in h._target_card_blockers():
		if pin_r.grow(-1.0).intersects(b) or hov_r.grow(-1.0).intersects(b):
			card_hits_hud = true
			print("  overlap with HUD blocker: ", b)
	check(not card_hits_hud, "6v6: pinned card and hover readout overlap no HUD deck, rail, corner or log")

	# Place 12 ship plates (6 player + 6 enemy) across the 6v6 battlefield and verify zero overlaps with HUD or each other.
	for i in 6:
		var pu: Dictionary = by_id[str(players[i]["id"])]
		var p_at := Vector2(540 + (i % 3) * 140, 260 + floori(float(i) / 3.0) * 180)
		h.plates_root.set_ship(str(pu["id"]), p_at, {
			"name": str(pu["name"]), "friend": true, "hunter": false, "up": i == 0,
			"shield": float(pu["shp"]), "shield_max": float(pu["shMax"]),
			"hull_fraction": float(pu["hp"]) / maxf(1.0, float(pu["maxHp"])),
			"sections": ShipSections.read(pu), "disabled": false, "crippled": false, "spent": false, "generator_lost": false,
		}, i == 0, 120.0, h.k, 3 if i == 0 else 0)
		var eu: Dictionary = by_id[str(enemies[i]["id"])]
		var e_at := Vector2(1060 + (i % 3) * 160, 250 + floori(float(i) / 3.0) * 190)
		h.plates_root.set_ship(str(eu["id"]), e_at, {
			"name": str(eu["name"]), "friend": false, "hunter": false, "up": false,
			"shield": float(eu["shp"]), "shield_max": float(eu["shMax"]),
			"hull_fraction": float(eu["hp"]) / maxf(1.0, float(eu["maxHp"])),
			"sections": ShipSections.read(eu), "disabled": false, "crippled": false, "spent": false, "generator_lost": false,
		}, false, 120.0, h.k, 0)
	h.plates_root.place(h.hud_blockers(), vs, h.k)
	check(h.plate_names_under_panels() == 0, "6v6 H8-1: zero ship plates sit under the H8-1 deck, rail, corners, or H6-B cards")
	check(h.plates_root.overlap_count() == 0, "6v6 H8-1: zero ship plates overlap each other")

	# Re-verify 6v6 no-overlap with deck collapsed to H8-5 as well.
	h.set_deck_collapsed(true)
	h.ledger.ensure_layout()
	h._layout()
	h.plates_root.place(h.hud_blockers(), vs, h.k)
	var pin_r5 := h.target_card.pinned_rect()
	var hov_r5 := h.target_card.hover_rect()
	var card_hits_hud_5 := false
	for b5: Rect2 in h._target_card_blockers():
		if pin_r5.grow(-1.0).intersects(b5) or hov_r5.grow(-1.0).intersects(b5):
			card_hits_hud_5 = true
	check(not card_hits_hud_5 and h.plate_names_under_panels() == 0 and h.plates_root.overlap_count() == 0,
		"6v6 H8-5: zero overlaps among collapsed deck, H6-B cards, and all 12 ship plates")

	# 6b. Multi-scale hover-tip vs pinned target-card clearance check (issue 3370 run 2):
	# At every UI scale (Small 0.9, Normal 1.0, Large 1.15, Larger 1.3 at 1920x1080, plus 2560x1377 at k=1.275),
	# and in both H8-1 and H8-5 deck states, neither KEEL hover tip nor deck detail tip may ever overlap a pinned card.
	var scale_cases := [
		[Vector2i(1920, 1080), 0.9],
		[Vector2i(1920, 1080), 1.0],
		[Vector2i(1920, 1080), 1.15],
		[Vector2i(1920, 1080), 1.3],
		[Vector2i(2560, 1377), 1.0],
	]
	for sc_case in scale_cases:
		var wsz: Vector2i = sc_case[0]
		var pscale: float = float(sc_case[1])
		root.size = wsz
		UiScale.set_player(pscale)
		h._rebuild()
		await process_frame
		for collapsed in [false, true]:
			h.set_deck_collapsed(collapsed)
			h.ledger.ensure_layout()
			h.pin_target(e0_card, Vector2(wsz.x * 0.85, wsz.y * 0.48), Rect2(wsz.x * 0.82, wsz.y * 0.44, 140.0 * h.k, 84.0 * h.k))
			await process_frame
			var pr_s := h.target_card.pinned_rect()
			var pinned := h.is_target_pinned() and pr_s.has_area()
			check(pinned, "Scale %s at %.2f collapsed=%s: target card is pinned and has area" % [wsz, pscale, collapsed])
			if not pinned:
				h.unpin_target()
				continue
			var tip_pts := [
				pr_s.get_center(),
				Vector2(pr_s.position.x - 120.0, pr_s.get_center().y),
				Vector2(pr_s.end.x - 40.0, pr_s.get_center().y),
			]
			var tip_clear := true
			for tp: Vector2 in tip_pts:
				h.show_tip("[b]Move here[/b]\n4 movement.\nA longer hover tip line to test clearance at every UI scale.", tp)
				if h.tip.visible and h.tip.get_global_rect().grow(-1.0).intersects(pr_s.grow(-1.0)):
					tip_clear = false
					print("  overlap at %dx%d k=%.3f collapsed=%s: tip %s vs card %s" % [wsz.x, wsz.y, h.k, str(collapsed), str(h.tip.get_global_rect()), str(pr_s)])
			h.show_tip("", Vector2.ZERO)
			h._ledger_tip("[b]Brace (B)[/b]\nHull damage -40% until next turn.", pr_s.position + Vector2(20, 20))
			var dtip_clear := not h.dtip.visible or not h.dtip.get_global_rect().grow(-1.0).intersects(pr_s.grow(-1.0))
			h._ledger_tip("", Vector2.ZERO)
			check(tip_clear and dtip_clear,
				"Scale %dx%d (player %.2f, k=%.3f, %s): hover tips never overlap pinned H6-B target card" % [
					wsz.x, wsz.y, pscale, h.k, "H8-5" if collapsed else "H8-1"])
			h.unpin_target()
	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	h._rebuild()
	await process_frame

	# PR 3386 merge-order note (issues 3350 / 3370): leaving a battle on the kept stage clears the H6-B pin, hover and
	# called-shot pick, while the player's H8-5 choice stays.
	h.set_deck_collapsed(true)
	h.click_ship(e0_card, Vector2(1630, 520), Rect2(1570, 470, 140.0 * h.k, 84.0 * h.k))
	h.set_hover_ship(e0_card, Vector2(1630, 520), Rect2(1570, 470, 140.0 * h.k, 84.0 * h.k))
	await process_frame
	var pinned_before: bool = h.is_target_pinned()
	h.reset_encounter()
	await process_frame
	check(pinned_before and not h.is_target_pinned() and h.pinned_target_id() == "" and h.target_card.hover_data.is_empty()
		and h.target_card.pinned_data.is_empty() and h.deck_collapsed and h.ledger.deck_collapsed,
		"reset_encounter: no stale H6-B pin, hover or called shot; the H8-5 choice is kept")
	h.set_deck_collapsed(false)

	h.queue_free()
	await process_frame

	# 7. Real battle.tscn verification: settings save & reload persistence for deck collapse,
	# all 4 close paths on an in-range enemy (no accidental fire on 2nd click),
	# explicit Fire action still commits, and zero ring or circle node is drawn anywhere on fire
	# (hex highlight + authored angular corner brackets only).
	await _verify_deck_settings_persistence()
	await _verify_live_battle_close_and_fire()
	_verify_packaged_h5_assets()

	StaticCaches.clear_all()
	print("%s: H8/H6-B battle HUD check: %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


static func _image_has_pattern(im: Image) -> bool:
	if im == null or im.is_empty():
		return false
	var first := im.get_pixel(0, 0)
	for y in im.get_height():
		for x in im.get_width():
			var px := im.get_pixel(x, y)
			if absf(px.r - first.r) > 0.05 or absf(px.g - first.g) > 0.05 or absf(px.b - first.b) > 0.05 or absf(px.a - first.a) > 0.05:
				return true
	return false


func _has_keep_import(svg_path: String) -> bool:
	var imp_path := svg_path + ".import"
	if not FileAccess.file_exists(imp_path):
		return false
	var cfg := ConfigFile.new()
	if cfg.load(imp_path) != OK:
		return false
	return str(cfg.get_value("remap", "importer", "")) == "keep" and not cfg.has_section_key("deps", "dest_files")


func _verify_packaged_h5_assets() -> void:
	# Issue 4118 / Issue 4297: authored H5 icons and theme SVGs use tracked importer="keep" sidecars so both
	# checkouts and exported Voidsworn.pck pack raw SVG bytes and rasterize crisp 2x textures via FileAccess.
	const H5_ICON_IDS := [
		"arc_aft", "arc_fore", "arc_port", "arc_stbd", "arc_turret",
		"brace", "close", "deck_collapse", "deck_expand", "hull_mark",
		"pin", "shield_mark", "stat_armor", "stat_evasion", "surge",
		"turn_left", "turn_right", "undo", "warn",
	]
	var h5_dir := DirAccess.open(Icons.DIR + "h5")
	if h5_dir != null:
		var disk_ids := PackedStringArray()
		for fn in h5_dir.get_files():
			if fn.ends_with(".svg"):
				disk_ids.append(fn.trim_suffix(".svg"))
		if not disk_ids.is_empty():
			disk_ids.sort()
			var expected_ids := PackedStringArray(H5_ICON_IDS)
			expected_ids.sort()
			check(disk_ids == expected_ids,
				"Issue 4297: H5_ICON_IDS covers every authored SVG in ui/battle/icons/h5/ (%d vs %d)" % [disk_ids.size(), expected_ids.size()])
	var missing_raw := PackedStringArray()
	var missing_keep := PackedStringArray()
	var bad_scale := PackedStringArray()
	for id: String in H5_ICON_IDS:
		var svg_path := Icons.DIR + "h5/" + id + ".svg"
		if not _has_keep_import(svg_path):
			missing_keep.append(id)
		var raw_tex := Icons.glyph(id)
		var theme_ic := H5.icon_tex(id)
		if raw_tex == null or raw_tex.get_width() <= 0 or raw_tex.get_height() <= 0 or theme_ic == null:
			missing_raw.append(id)
		else:
			var base_im := Image.new()
			if base_im.load_svg_from_string(FileAccess.get_file_as_string(svg_path), 1.0) != OK \
					or raw_tex.get_width() != base_im.get_width() * 2 or raw_tex.get_height() != base_im.get_height() * 2 \
					or theme_ic.get_width() != base_im.get_width() * 2 or theme_ic.get_height() != base_im.get_height() * 2:
				bad_scale.append(id)
	check(missing_raw.is_empty(),
		"Issue 4297: all %d authored H5 icons load via Icons.glyph() and H5.icon_tex() (missing: %s)" % [H5_ICON_IDS.size(), ", ".join(missing_raw)])
	check(missing_keep.is_empty(),
		"Issue 4297: all %d authored H5 icons have importer='keep' sidecars (missing: %s)" % [H5_ICON_IDS.size(), ", ".join(missing_keep)])
	check(bad_scale.is_empty(),
		"Issue 4297: all %d authored H5 icons rasterize at crisp 2x resolution (bad: %s)" % [H5_ICON_IDS.size(), ", ".join(bad_scale)])
	var proc_tex := Icons.glyph("battery")
	check(proc_tex != null and proc_tex.get_width() > 0 and proc_tex.get_height() > 0,
		"Issue 4118: procedural PATHS glyph ('battery') still loads cleanly")
	var unknown_tex := Icons.glyph("nonexistent_test_glyph")
	var unknown_tex_2 := Icons.glyph("nonexistent_test_glyph")
	check(unknown_tex != null and unknown_tex.get_width() >= 1 and unknown_tex.get_height() >= 1 and unknown_tex == unknown_tex_2,
		"Issue 4118: unknown glyph id returns a cached safe non-null Texture2D without crashing")
	var raw_hatch := H5._load_hatch_image()
	var cached_hatch := H5._hatch()
	check(_has_keep_import(H5.THEME_DIR + "breach_hatch.svg"),
		"Issue 4297: breach_hatch.svg has an importer='keep' sidecar")
	check(raw_hatch != null and raw_hatch.get_format() == Image.FORMAT_RGBA8 and not raw_hatch.is_compressed() and _image_has_pattern(raw_hatch),
		"Issue 4297: H5Theme raw breach_hatch loads a non-flat RGBA8 hatch image")
	check(cached_hatch != null and cached_hatch.get_format() == Image.FORMAT_RGBA8 and _image_has_pattern(cached_hatch),
		"Issue 4297: H5Theme._hatch() returns a non-flat RGBA8 hatch image")
	var card_tex := H5.card_box().texture
	check(_has_keep_import(H5.THEME_DIR + "card_frame.svg") and card_tex != null and card_tex.get_width() == 192 and card_tex.get_height() == 192,
		"Issue 4297: card_frame.svg keeps raw SVG bytes and rasterizes at 2x (192x192)")


func _verify_deck_settings_persistence() -> void:
	# Back up any existing user://settings.json and .bak so local runs never clobber Ryan's settings.
	var p := Main.SETTINGS_PATH
	var bak_p := p + ".bak"
	var had_p := FileAccess.file_exists(p)
	var prev_p := FileAccess.get_file_as_string(p) if had_p else ""
	var had_bak := FileAccess.file_exists(bak_p)
	var prev_bak := FileAccess.get_file_as_string(bak_p) if had_bak else ""

	# Start from an old settings file lacking battle_deck_collapsed: must default to expanded (H8-1).
	var f0 := FileAccess.open(p, FileAccess.WRITE)
	if f0 != null:
		f0.store_string('{"sound": true, "ui_scale": 1.0}')
		f0.close()
	var m1 := Main.new()
	m1._load_settings()
	var b1 = BattleScene.instantiate()
	b1.tips_off = true
	b1.external = true
	b1.hud = HUD.new()
	root.add_child(b1.hud)
	await process_frame
	m1._settings_to_battle(b1)
	check(not bool(m1.settings.get("battle_deck_collapsed", true)) and not b1.hud.deck_collapsed and not b1.hud.ledger.deck_collapsed,
		"Settings persistence: missing battle_deck_collapsed defaults to expanded H8-1")

	# Simulate clicking deck collapse through the real battle -> Main option_changed -> save_settings path.
	b1.hud.set_deck_collapsed(true)
	b1.option_changed.emit("battle_deck_collapsed", true)
	check(m1.last_settings_ok and bool(m1.settings.get("battle_deck_collapsed", false)),
		"Settings persistence: toggling deck collapse writes battle_deck_collapsed=true to settings.json")

	# Reload settings in a brand-new Main + HUD instance and verify H8-5 survives restart.
	var m2 := Main.new()
	m2._load_settings()
	var b2 = BattleScene.instantiate()
	b2.tips_off = true
	b2.external = true
	b2.hud = HUD.new()
	root.add_child(b2.hud)
	await process_frame
	m2._settings_to_battle(b2)
	check(bool(m2.settings.get("battle_deck_collapsed", false)) and b2.hud.deck_collapsed and b2.hud.ledger.deck_collapsed,
		"Settings persistence: collapsed H8-5 deck choice survives a settings save and reload")

	# Toggle back to expanded H8-1, save, and reload again.
	b2.hud.set_deck_collapsed(false)
	b2.option_changed.emit("battle_deck_collapsed", false)
	var m3 := Main.new()
	m3._load_settings()
	check(not bool(m3.settings.get("battle_deck_collapsed", true)),
		"Settings persistence: expanding back to H8-1 persists across reload")

	b1.hud.queue_free()
	b2.hud.queue_free()
	b1.free()
	b2.free()
	m1.free()
	m2.free()
	m3.free()
	await process_frame

	# Restore original user://settings.json and .bak cleanly.
	if had_p:
		var rf := FileAccess.open(p, FileAccess.WRITE)
		if rf != null:
			rf.store_string(prev_p)
			rf.close()
	elif FileAccess.file_exists(p):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	if had_bak:
		var rb := FileAccess.open(bak_p, FileAccess.WRITE)
		if rb != null:
			rb.store_string(prev_bak)
			rb.close()
	elif FileAccess.file_exists(bak_p):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(bak_p))


func _battle_idle(b) -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player" \
		and not b._threat_busy


func _wait_battle_idle(b, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	for _i in 2:
		await process_frame
	while not _battle_idle(b) and Time.get_ticks_msec() - t0 < ms:
		await process_frame
	for _i in 4:
		await process_frame
	while not _battle_idle(b) and Time.get_ticks_msec() - t0 < ms:
		await process_frame


func _click_battle_hex(b, q: int, r: int) -> void:
	b.hover = Vector2i(q, r)
	b._on_click()


# Bound to a static function, the queued task itself holds the gate. A bare gate.wait would not (issue 4335).
static func _wait_at(gate: Semaphore) -> void:
	gate.wait()


func _confirm_during_threat_update(b) -> void:
	# Issue 3945: finish any real update before holding the worker slot through Confirm.
	if b._threat_tid >= 0:
		b._threat_reap()
	var gate := Semaphore.new()
	b._threat_tid = WorkerThreadPool.add_task(_wait_at.bind(gate))
	var held: int = b._threat_tid
	b._threat_busy = true
	b._threat_gen = b._gen
	b._threat_pending_version = int(b.api.version)
	b._threat_out = [{}]
	b._threat_wait(b._threat_tid)
	# Issue 4128 (#007): single primary Fire CTA lives in the bottom-right Orders deck.
	b.hud.ledger.ensure_layout()
	var conf_hits: Array = b.hud.ledger.hits.filter(func(hit): return str(hit.act) == "confirm")
	check(conf_hits.size() == 1 and not b.hud.target_card.fire_rect.has_area(),
		"Single primary Fire CTA lives in bottom-right Orders deck (never duplicated on target_card)")
	if not conf_hits.is_empty():
		var fire: Rect2 = Rect2(conf_hits[0].r)
		b.hud.ledger._gui_input(_click_event(fire.get_center(), true))
		b.hud.ledger._gui_input(_click_event(fire.get_center(), false))
	gate.post()
	var give_up := Time.get_ticks_msec() + 10000
	while not WorkerThreadPool.is_task_completed(held) and Time.get_ticks_msec() < give_up:
		OS.delay_msec(1)
	check(WorkerThreadPool.is_task_completed(held), "The held threat update ends once its gate opens")
	check(b._threat_inputs.size() == 1 and not b.busy and b.batches.is_empty() and b._fire_aim.is_empty(),
		"Explicit Fire queues behind the threat update without starting playback")


func _verify_live_battle_close_and_fire() -> void:
	var b = BattleScene.instantiate()
	b.tips_off = true
	b.external = true
	root.add_child(b)
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	await _wait_battle_idle(b, 120000)
	check(_battle_idle(b), "Live battle: reached player turn cleanly")
	if not _battle_idle(b):
		b.free()
		return
	b.cine = "off"
	b.follow = false
	var rules = b.api.R
	var shooter: Dictionary = rules.caps("player")[0]
	var foe: Dictionary = rules.caps("enemy")[0]
	rules.B["terrain"].clear()
	var dir: Array = rules.DIRS[int(shooter["facing"])]
	foe["q"] = int(shooter["q"]) + 3 * int(dir[0])
	foe["r"] = int(shooter["r"]) + 3 * int(dir[1])
	foe["hp"] = foe["maxHp"]
	b.V = b.api.view()
	b._index_view()
	b._sync(b.V)
	b.select(str(shooter["id"]), "roster")
	await _wait_battle_idle(b, 10000)
	var foe_id := str(foe["id"])
	var foe_q := int(foe["q"])
	var foe_r := int(foe["r"])
	var foe_key: String = b.board.key(foe_q, foe_r)
	check(not b._firing_set(foe_id).is_empty(), "Live battle: enemy stands in weapon range (%s)" % str(b._firing_set(foe_id)))
	b.cam.t = b._pos(foe_id).lerp(b._pos(str(shooter["id"])), 0.5)
	b.cam.r = 120.0
	b.cam.snap()
	await _wait_battle_idle(b, 5000)

	# Find a non-reachable empty hex on the board for empty-space close test.
	var empty_hex := Vector2i(99999, 99999)
	for c in b.board.cells:
		var ck: String = b.board.key(int(c.q), int(c.r))
		if not b.reach_map.has(ck) and b._unit_at(int(c.q), int(c.r)).is_empty():
			empty_hex = Vector2i(int(c.q), int(c.r))
			break
	check(empty_hex.x != 99999, "Live battle: found an unreachable empty hex for empty-space click test")

	var rules_before := JSON.stringify(b.api.view())

	# Live hover check: hovering an enemy opens H6-B hover readout and hides old KEEL tip (even if b.hover already equals hex).
	var foe_sp: Vector2 = b._ship_screen_pos(foe_id)
	b.hover = Vector2i(foe_q, foe_r)
	b.hud.show_tip("Stale old tip", foe_sp)
	b._on_hover(foe_sp)
	await _wait_battle_idle(b, 5000)
	check(b.hud.target_card.hover_pill.visible and not b.hud.tip.visible,
		"Live battle: hovering enemy shows H6-B hover readout and suppresses old KEEL tip")

	# Live close way 1: visible X button on the pinned H6-B card.
	_click_battle_hex(b, foe_q, foe_r)
	await _wait_battle_idle(b, 5000)
	b._ship_plates(Vector2(root.size), Vector2.ZERO, true)
	check(b.hud.is_target_pinned() and b._pinned_uid == foe_id and not b.hud.tip.visible,
		"Live battle: clicking in-range enemy pins H6-B card without KEEL tip overlap")
	check(not b.hud.target_card.pinned_rect().intersects(b.hud.target_card.pinned_ship_rect),
		"Live battle: pinned card stays clear of its own target ship and corner brackets")
	check(is_equal_approx(b.hud.target_card.pinned_rect().end.y, b.hud.ledger.orders_r.end.y),
		"Live battle: pinned card sits on the Orders deck's baseline")
	check(b.board.ring_over.has(foe_key), "Live battle: pinned/aimed enemy shows hex highlight")
	check(b.hud.plates_root.target_bracket_rect().has_area(), "Live battle: pinned/aimed enemy shows authored angular corner brackets")
	var x_pt: Vector2 = b.hud.target_card.close_rect.get_center()
	b.hud.target_card._on_pinned_gui_input(_click_event(x_pt, true))
	b.hud.target_card._on_pinned_gui_input(_click_event(x_pt, false))
	await _wait_battle_idle(b, 5000)
	check(not b.hud.is_target_pinned() and b._pinned_uid == "" and b.batches.is_empty() and not b._aimed(foe_id),
		"Live close 1: clicking visible X button closes card and clears aim cleanly without committing fire")

	# Live close way 2: Esc key (issue 4128: clears armed target/aims cleanly, no hidden invisible armed fire).
	_click_battle_hex(b, foe_q, foe_r)
	await _wait_battle_idle(b, 5000)
	check(b.hud.is_target_pinned() and b._aimed(foe_id), "Live battle: re-aimed and pinned enemy for Esc test")
	b._on_key(KEY_ESCAPE)
	await _wait_battle_idle(b, 5000)
	check(not b.hud.is_target_pinned() and b._pinned_uid == "" and b.batches.is_empty() and not b._aimed(foe_id),
		"Live close 2 (issue 4128): Esc closes card and clears armed aim cleanly without committing fire")

	# Live close way 3: clicking empty space (both on-board empty hex and off-board empty space).
	_click_battle_hex(b, foe_q, foe_r)
	await _wait_battle_idle(b, 5000)
	check(b.hud.is_target_pinned(), "Live battle: re-pinned enemy for empty-hex click test")
	_click_battle_hex(b, empty_hex.x, empty_hex.y)
	await _wait_battle_idle(b, 5000)
	check(not b.hud.is_target_pinned() and b._pinned_uid == "" and b.batches.is_empty(),
		"Live close 3a: clicking empty board hex closes card without committing fire")
	check(b._aimed(foe_id), "Live close 3a (issue 4054 A1): an empty-hex click keeps the planned shot")
	_click_battle_hex(b, foe_q, foe_r)
	await _wait_battle_idle(b, 5000)
	_click_battle_hex(b, 99999, 99999)
	await _wait_battle_idle(b, 5000)
	check(not b.hud.is_target_pinned() and b._pinned_uid == "" and b.batches.is_empty() and b._aimed(foe_id),
		"Live close 3b: clicking off-board empty space closes card without committing fire")

	# Issue 4073 & 4128: after empty-space close, reopen shows odds in docked target card; single primary Fire CTA sits in Orders deck.
	_click_battle_hex(b, foe_q, foe_r)
	await _wait_battle_idle(b, 5000)
	b.hud.ledger.ensure_layout()
	check(b.hud.is_target_pinned() and b._aimed(foe_id) and b.batches.is_empty() and JSON.stringify(b.api.view()) == rules_before,
		"Live: reopening an aimed card shows the odds again without firing")
	check(b.hud.target_card.has_fire_plan() and not b.hud.target_card.fire_rect.has_area()
		and b._aim_sec(foe_id) == "" and b._click_verb(foe_id) == "Fire"
		and b.hud.ledger.items.any(func(it): return it.role == "action" and str(it.t).begins_with("Fire")),
		"Live: the aimed hull shot offers ONE Fire CTA in bottom-right Orders deck without choosing a section")
	b._on_hover(b._ship_screen_pos(foe_id))
	check(b.hud.target_card.hover_pill.visible and b.hud.target_card._hover_segments().any(func(s): return s.t == "Click again to fire"),
		"Live: the hover readout explains the second click over the pinned ship")

	# Explicit Fire action commits, and while firing NO circle or ring node is visible anywhere
	# (target is marked ONLY by its hex highlight and authored angular corner brackets).
	var saw_firing := false
	var any_ring_visible_on_fire := false
	var saw_hex_highlight_on_fire := false
	var saw_brackets_on_fire := false
	_confirm_during_threat_update(b)
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		# The worker can finish a frame before its deferred Confirm starts playback.
		var waiting_for_fire: bool = not saw_firing and (b._threat_busy or not b._threat_inputs.is_empty())
		if not waiting_for_fire and not b.busy and b.batches.is_empty() and b._fire_aim.is_empty():
			break
		if not b._fire_aim.is_empty():
			saw_firing = true
			b._board_marks(false)
			b._ship_plates(Vector2(root.size), Vector2.ZERO, false)
			for sv in b.views.values():
				if is_instance_valid(sv):
					if sv.ring != null and sv.ring.visible:
						any_ring_visible_on_fire = true
					if sv.marker != null and sv.marker.visible:
						any_ring_visible_on_fire = true
			if b.board.ring_over.has(foe_key):
				saw_hex_highlight_on_fire = true
			if b.hud.plates_root.target_bracket_rect().has_area() and b.hud.plates_root.is_target_bracket_firing():
				saw_brackets_on_fire = true
		await process_frame
	check(saw_firing and JSON.stringify(b.api.view()) != rules_before,
		"Clicking Fire on the reopened card commits the volley")
	check(not any_ring_visible_on_fire,
		"Zero ring or circle nodes (fx_ring / fx_marker) are visible anywhere while firing on an enemy")
	check(saw_hex_highlight_on_fire,
		"Enemy target is marked with its hex highlight while firing")
	check(saw_brackets_on_fire,
		"Enemy target is marked with authored angular corner brackets while firing")
	check(not b.busy and b.batches.is_empty() and b._fire_aim.is_empty(),
		"Firing marker clears cleanly once the volley finishes")

	# Menu check at 2560x1377 (UI scale 1.275): Firing arcs row present inside ScrollContainer > VBoxContainer,
	# and Quit the game row fits unclipped inside the menu scroll viewport.
	root.size = Vector2i(2560, 1377)
	await process_frame
	b.hud._rebuild()
	b._open_menu()
	await process_frame
	await process_frame
	var m_scroll: ScrollContainer = b.hud.menu.get_child(0) as ScrollContainer
	var m_vbox: Node = m_scroll.get_child(0) if m_scroll != null and m_scroll.get_child_count() > 0 else null
	var firing_btn: Button = null
	var quit_btn: Button = null
	if m_vbox != null:
		for ch in m_vbox.get_children():
			if ch is Button:
				if str(ch.text).begins_with("Firing arcs"):
					firing_btn = ch
				if str(ch.text) == "Quit the game":
					quit_btn = ch
	check(firing_btn != null, "Menu 2560x1377 (k=%.3f): Firing arcs row found inside menu VBoxContainer" % b.hud.k)
	if firing_btn != null:
		var was_arcs: bool = b.arcs_on
		var firing_idx := firing_btn.get_index()
		firing_btn.grab_focus()
		firing_btn.pressed.emit()
		await process_frame
		await process_frame
		var fo_after := root.gui_get_focus_owner()
		check(fo_after is Button and str((fo_after as Button).text).begins_with("Firing arcs") and fo_after.get_index() == firing_idx and b.arcs_on != was_arcs,
			"Menu 2560x1377 (k=%.3f): toggling Firing arcs updates setting and keeps keyboard focus on its row (%s)" % [
				b.hud.k, str((fo_after as Button).text) if fo_after is Button else "no focus"])
		b.arcs_on = was_arcs
		b._open_menu()
		await process_frame
		await process_frame
		m_scroll = b.hud.menu.get_child(0) as ScrollContainer
		m_vbox = m_scroll.get_child(0) if m_scroll != null and m_scroll.get_child_count() > 0 else null
		quit_btn = null
		if m_vbox != null:
			for ch in m_vbox.get_children():
				if ch is Button and str(ch.text) == "Quit the game":
					quit_btn = ch
	check(quit_btn != null and m_scroll != null and m_scroll.get_global_rect().grow(1.0).encloses(quit_btn.get_global_rect()),
		"Menu 2560x1377 (k=%.3f): Quit the game row sits unclipped inside scroll viewport (%s in %s)" % [
			b.hud.k, str(quit_btn.get_global_rect()) if quit_btn != null else "null", str(m_scroll.get_global_rect()) if m_scroll != null else "null"])
	b.hud.hide_menu()
	root.size = Vector2i(1920, 1080)
	await _wait_battle_idle(b, 5000)

	b._retire()
	# The last pointer refresh can start a threat read. Drain the worker and
	# let its process_frame continuation observe retirement before freeing.
	b._api_join()
	await process_frame
	await process_frame
	b.free()
	await process_frame
