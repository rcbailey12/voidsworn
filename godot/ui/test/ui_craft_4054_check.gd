# Issue 4054 (Wave 2 UI craft polish, Buckets A and B; the three-arm hybrid of arms A, B and C): the polish pass, checked
# through the real code. Pure pieces first (no save, no battle), then a live battle, the shipyard and manifest, the map
# and desk, and the debrief and wreck ledger, each from its own fixture. Read-only: it never writes the player profile.
#   godot --headless --path godot --script res://ui/test/ui_craft_4054_check.gd
#   A1  layered Esc and an empty click close the pinned card first and keep the planned shot; a second Esc clears it;
#   A4  the wreck ledger's CP gauge has one cell per command point while the cap is whole and small (7 of 9 lights 7);
#   A6  the map's fleet hull bars start at one x for 2 and 3 digit hulls at every UI scale;
#   A7  an enemy's "destroyed" float renders in the foe ring violet (R575: red is the Hunter's) and pins under its plate;
#   A8  off-screen markers keep off the pinned card and apart, and a crowded marker's ships fold into a drawn one;
#       the turn panel keeps its height on the enemy turn; a long log line keeps its result, and a long point-defense
#       or knockout result its damage and criticals before its system words or names;
#   A9  the terrain legend reads "Name: effect";
#   A10 the manifest's 12 px gutter, low-hull bar colour, bottom fade and one-line "Starboard flank";
#   A11 a defeat with no ship lost never says the fleet was lost; XP at most one decimal; bench shares and hovers (issue 4049 Package 2A)
#       the pick;
#   B1  arc words carry the degree sign and a true minus; spaced "a / b" readouts;
#   B2  the engine section reads ENG HIT and the called shot names PROW, MID and ENG;
#   B3  shipyard Title Case (issue 4299), steady tabs, repair words with the price unit, the TURNS hover under the stat row,
#       the owned DamagePill fading out while a broker offer is compared;
#   B4  the battle menu's 50% scrim hides the ship plates and its dividers never take focus; H is the ship ability;
#       Brace is a shield glyph;
#   B5  the quiet link cue; the parked fleet's rim light; the larger hollow Hunter diamond;
#   B6  the refit's one-line effect; the tow's previewed hull is the ship the confirmed salvage awards, with and without
#       an Iron hull reserve captain;
#       uniform radio squares; the ember confirm (named for the pick, issue 4077) with Enter strictly inside it;
#   B7  desk words (no "before rounding", no orphaned "+25%."), the bench copy, Evolution available, the Glasswright
#       side-profile silhouettes.
#   Polish: the Chorus shipyard head fits 1280x1024; the bench funds sit on one baseline under a thin divider.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access", "unsafe_cast")
const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const Manifest := preload("res://ui/campaign/fleet_manifest.gd")
const Wreck := preload("res://ui/campaign/wreck_ledger.gd")
const Debrief := preload("res://ui/campaign/debrief_ledger.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const ShipSections := preload("res://ui/battle/ship_section_state.gd")
const PlateLayer := preload("res://ui/battle/ship_plate_layer.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const CaptainData := preload("res://rules/captain_data.gd")
const NBSP := " "

var fails := 0
var passed := 0


func _initialize() -> void:
	GUARD.arm(self, "ui_craft_4054_check", 240.0)
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	if ok:
		passed += 1
		print("PASS  " + message)
	else:
		fails += 1
		print("FAIL  " + message)


func frames(n := 3) -> void:
	for i in n: await process_frame


func run() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	_wreck_words()
	_grammar()
	_desk_words()
	_order_keys()
	_edge_counts()
	await _link_cue()
	await _battle_menu()
	await _fleet_bars_scaled()
	await _live_battle()
	await _shipyard_and_manifest()
	await _chorus_header_fit()
	await _map_and_desk()
	await _debrief_and_wreck()
	StaticCaches.clear_all()
	print("UI_CRAFT_4054 passed=%d fails=%d" % [passed, fails])
	quit(1 if fails else 0)


# ---------------------------------------------------------------- pure pieces
func _wreck_words() -> void:
	check(Wreck.cp_cells(7.0) == 7 and Wreck.cp_cells(9.0) == 9 and Wreck.cp_cells(12.0) == 12 and Wreck.cp_cells(1.0) == 1,
		"A4: a whole cap of 12 or less draws one CP cell per point (7, 9, 12, 1)")
	check(Wreck.cp_cells(13.0) == Wreck.CP_CELLS and Wreck.cp_cells(7.5) == Wreck.CP_CELLS,
		"A4: a large or fractional cap keeps the fixed cell count")
	var gauge: Control = T3.level_gauge(1.0, Wreck.cp_cells(9.0), 7.0 / 9.0)
	var lit: int = gauge.get_children().filter(func(c): return float(c.get_meta("t3_fill", 0.0)) >= 0.999).size()
	check(gauge.get_child_count() == 9 and lit == 7, "A4: 7 of 9 command points lights 7 cells of 9 (lit %d of %d)" % [lit, gauge.get_child_count()])
	gauge.free()


func _grammar() -> void:
	var fore := SYTheme.arc_words({"all_round": false, "start_deg": -60.0, "end_deg": 60.0})
	check(fore == "−60 to +60° off bow", "B1: arc words use the degree sign and a true minus (%s)" % fore)
	check(SYTheme.arc_words({"all_round": true}) == "all round, 360°", "B1: the all-round arc reads 360 with the degree sign")
	check(SYTheme._minus(-25.0) == "−25" and SYTheme._minus(4.5) == "4.5", "B1: a penalty uses U+2212, never a hyphen")
	check(not fore.contains("deg") and not fore.contains("-"), "B1: no 'deg' and no ASCII hyphen in the arc words")
	check(Manifest.SHEET_GUTTER == 12.0, "A10: the specification sheet keeps a 12 px gutter for its scroll bar")
	check(Map3D.GHOST_DIAMOND_R >= 9.0, "B5: the hollow Hunter diamond is about 1.5x its old 6 px radius (%s)" % Map3D.GHOST_DIAMOND_R)
	check(Map3D.TOKEN_RIM_ENERGY > 0.0, "B5: the parked fleet keeps a rim and fill light")
	var unit := {"sec": {"prow": {"hp": 20, "max": 20, "broken": false}, "mid": {"hp": 20, "max": 20, "broken": false},
		"eng": {"hp": 0, "max": 20, "broken": true}}, "weapons": [], "shMax": 0.0, "shieldOff": false}
	var secs := ShipSections.read(unit)
	check(secs.size() == 3 and str(secs[2]["cell"]) == "ENG HIT", "B2: a broken engine section reads ENG HIT")


func _desk_words() -> void:
	var rule := "After moving 2 or more hexes, flank guns deal 45% more damage. Brace covers one adjacent ally facing the same way."
	check(CampaignUI.desk_words(rule) == rule, "B7: the desk keeps Sunward's movement, damage and Brace wording")
	var tamsa := CampaignUI.desk_words("Squadrons deal +25% damage and launch ships hold +1 wing. Squadron hull +25%.")
	check(tamsa.ends_with("hull" + NBSP + "+25%."), "B7: Tamsa's '+25%.' never wraps onto a line of its own")
	var mid := CampaignUI.desk_words("Escorts gain hull +25%. Then they also hold the line against rocket salvos.")
	check(mid.contains("hull" + NBSP + "+25%. Then"), "B7: a signed figure ending a sentence mid-text holds on to its word (arm C)")
	check(CampaignUI.desk_words("Their bio-hulls have no shields.") == "Their bio-hulls have no shields.", "B7: a plain last word keeps its space")


func _order_keys() -> void:
	var caps := Ledger.ORDER_ACTIONS.keys().map(func(id: String) -> String: return Ledger._order_key(id))
	check(Ledger._order_key("ability") == "H" and not caps.has("F") and not caps.has(""),
		"B4: the ship ability's keycap is H; every order has a key and none takes F, the camera focus key (%s)" % str(caps))
	var brace := FileAccess.get_file_as_string("res://ui/battle/icons/h5/brace.svg")
	var collapse := FileAccess.get_file_as_string("res://ui/battle/icons/h5/deck_collapse.svg")
	check(brace != "" and brace != collapse and brace.contains("C26 22") and brace.contains("Z") and not brace.contains("L16 17 L26 8"),
		"B4: the Brace glyph is a closed heraldic shield, not the deck's double chevron")


func _edge_counts() -> void:
	var h = HUD.new()
	var guides: Array[Dictionary] = [
		{"at": Vector2(1890, 500), "dir": Vector2.RIGHT, "count": 2},
		{"at": Vector2(1890, 510), "dir": Vector2.RIGHT, "count": 3},
		{"at": Vector2(1890, 900), "dir": Vector2.RIGHT, "count": 1},
		{"at": Vector2(1890, 520), "dir": Vector2.RIGHT, "count": 4, "objective": true}]
	var spots: Array[Vector2] = [Vector2(1890, 500), Vector2.INF, Vector2(1890, 900), Vector2.INF]
	var counts: Array[int] = h.edge_guide_counts(guides, spots)
	check(str(counts) == "[5, 0, 1, 0]", "A8: a crowded marker's ships fold into the nearest drawn marker of its kind (%s)" % str(counts))
	var again: Array[int] = h.edge_guide_counts(guides, spots)
	check(again == counts and int(guides[0]["count"]) == 2 and int(guides[1]["count"]) == 3,
		"A8: laying out the same markers again never adds the counts up twice (arm B)")
	h.free()


func _link_cue() -> void:
	var b := Button.new()
	b.text = "Route details"
	GS.plain_button(b, 1.0)
	root.add_child(b)
	var hooks := b.draw.get_connections().size()
	GS.link_cue(b, 1.0)
	check(b.has_meta("link_cue") and b.get_meta("link_cue") == false and b.draw.get_connections().size() == hooks + 1,
		"B5: a quiet link gets the underline cue once")
	GS.link_cue(b, 1.0, true)
	check(b.get_meta("link_cue") == true and b.draw.get_connections().size() == hooks + 1,
		"B5: a second call adds the chevron without a second draw hook")
	await frames()
	b.queue_free()


func _battle_menu() -> void:
	var h = HUD.new()
	root.add_child(h)
	await frames()
	check(h.keys_text(false).contains("[b]H[/b] ship ability"), "B4: the Controls page lists H for the ship ability")
	h.show_menu("Menu", [["Resume", "menu_close"], ["", "---"], ["Sound: on", "opt", "sound"], ["", "---"], ["Quit the game", "quit"]])
	await frames()
	var scrim: ColorRect = h.menu_block.find_child("menu_scrim", true, false) if h.menu_block != null else null
	check(scrim != null and is_equal_approx(scrim.color.a, HUD.MENU_SCRIM_A) and is_equal_approx(HUD.MENU_SCRIM_A, 0.5)
		and scrim.mouse_filter == Control.MOUSE_FILTER_IGNORE, "B4: the menu lays a 50% scrim over the battle")
	check(not h.plates_root.visible, "B4: the open menu hides the floating ship plates (arm C)")
	var dividers: Array = h.menu.find_children("*", "Control", true, false).filter(func(n): return n.has_meta("menu_divider")) if h.menu != null else []
	check(dividers.size() == 2 and dividers.all(func(d): return d.focus_mode == Control.FOCUS_NONE and not (d is Button)),
		"B4: each '---' row is a quiet divider that never takes focus (%d)" % dividers.size())
	var fo := root.gui_get_focus_owner()
	check(fo is Button and (fo as Button).text == "Resume", "B4: the keyboard lands on Resume, not on a divider")
	h.hide_menu()
	check(h.plates_root.visible, "B4: closing the menu brings the ship plates back")
	h.queue_free()
	await frames()
	# A8: the off-screen markers keep clear of the pinned card and of each other
	var h2 = HUD.new()
	root.add_child(h2)
	await frames()
	var view := Rect2(0, 0, 1920, 1080)
	var card := Rect2(1500, 300, 400, 500)
	var guides: Array[Dictionary] = []
	for y in [520.0, 540.0, 560.0, 900.0]:
		guides.append({"at": Vector2(1890, y), "dir": Vector2.RIGHT, "count": 2})
	var keep: Array[Rect2] = [card]
	var spots: Array[Vector2] = h2.edge_guide_layout(guides, keep, view)
	check(spots.size() == guides.size() and _spots_clear(h2, spots, card), "A8: no off-screen marker sits on the pinned card")
	check(_spots_apart(h2, spots), "A8: the off-screen markers keep their spacing")
	h2.queue_free()
	await frames()


func _spots_clear(h, spots: Array[Vector2], card: Rect2) -> bool:
	var r := float(h.s(HUD.EDGE_R))
	for spot in spots:
		if spot.is_finite() and card.grow(float(h.s(6))).intersects(Rect2(spot - Vector2(r, r), Vector2(r, r) * 2.0)):
			return false
	return true


func _spots_apart(h, spots: Array[Vector2]) -> bool:
	for i in spots.size():
		for j in i:
			if spots[i].is_finite() and spots[j].is_finite() and spots[j].distance_to(spots[i]) < float(h.s(HUD.EDGE_GAP)) - 0.5:
				return false
	return true


# A6 (arm B): two and three digit hulls share one figures column at every UI scale, so the hull bars start at one x.
func _fleet_bars_scaled() -> void:
	var campaign := Campaign.new()
	check(campaign.load_tables().is_empty(), "A6 fixture: campaign tables load")
	campaign.persist_on = false
	campaign.RUN = {"fac": "sunward"}
	var ui := CampaignUI.new()
	ui.C = campaign
	ui.font_num = GS.num()
	for scale in [0.9, 1.0, 1.3]:
		ui.k = scale
		var fig_w: float = ui._hull_fig_w("888", "888")
		var ships: Array = []
		for hp in [7, 135, 64]:
			ships.append({"hp": hp, "max_hp": hp, "frac": 1.0, "flagship": false, "name": "Ship", "cls": "Cruiser", "mk": "I",
				"captain": "", "promotion": false, "wing_honors": ""})
			fig_w = maxf(fig_w, ui._hull_fig_w(str(hp), str(hp)))
		var xs: Array = []
		for s in ships:
			var row: Control = ui._fleet_line(s, 42, fig_w)
			root.add_child(row)
			row.size = Vector2(520, 62) * scale
			await frames(2)
			var bar: Control = row.find_child("FleetHullBar", true, false)
			xs.append(bar.position.x if bar != null else -1.0)
			row.free()
		check(xs[0] > 0.0 and xs.all(func(x): return absf(x - xs[0]) < 0.5), "A6: fleet hull bars align at UI scale %s (%s)" % [scale, str(xs)])
	ui.free()


# ---------------------------------------------------------------- the live battle
func _live_battle() -> void:
	var pl := PlateLayer.new()
	root.add_child(pl)
	var hull_box := Rect2(100, 100, 80, 40)
	pl.set_ship("s1", Vector2(140, 120), {"name": "Ship", "friend": true, "hull_fraction": 0.9, "sections": [], "disabled": false,
		"crippled": false, "spent": false}, false, 150.0, 1.0, 1, hull_box)
	check(pl.plates["s1"].avoid == hull_box, "A8: a compact ship plate keeps its hull's avoid box")
	pl.queue_free()

	var b = BattleScene.instantiate()
	b.args = {"scenario": "s1", "no_tips": true}
	root.add_child(b)
	var deadline := Time.get_ticks_msec() + 20000
	while (b.api == null or b.warming) and Time.get_ticks_msec() < deadline:
		await process_frame
	b._end_opening()
	while not b._can_act() and Time.get_ticks_msec() < deadline:
		await process_frame
	await frames(4)
	check(b.CALLED_NAME["prow"] == "PROW" and b.CALLED_NAME["mid"] == "MID" and b.CALLED_NAME["eng"] == "ENG",
		"B2: the called shot names the sections PROW, MID and ENG, as the plate does")
	var eid := ""
	for u in b.V["units"]:
		if u["side"] == "enemy" and not u["dead"] and not u["squadron"]:
			eid = str(u["id"])
			check(b._plate_state.has(eid) and str(b._plate_state[eid]["name"]) == str(u["name"]),
				"B2: an enemy plate carries the ship's one display name (%s)" % str(u["name"]))
			break
	if b.sel == "":
		for u in b.V["units"]:
			if u["side"] == "player" and not u["dead"] and not u["squadron"]:
				b.select(str(u["id"]), "roster")
				await frames(3)
				break
	check(eid != "" and b.sel != "", "A1 fixture: the battle has a living player ship (%s) and enemy (%s)" % [str(b.sel), eid])
	if eid != "" and b.sel != "":
		await _layered_esc(b, eid, deadline)
		# A7: an enemy's "destroyed" float pins under its plate in the foe ring colour, never the Hunter's red
		b._rules_float(eid, "Engines destroyed", "#f0b35a", -36.0)
		var flt: Dictionary = b.floats[-1]
		var col: Color = (flt["lbl"] as Label).get_theme_color("font_color")
		# The label's final font colour itself, against the literal foe ring violet: not ivory (HUD.FOE through col_of), not HUNTER.
		check(col.is_equal_approx(Color("#a06bff")) and not col.is_equal_approx(Color("#f0eade"))
			and not col.is_equal_approx(GS.HUNTER) and bool(flt.get("under", false)),
			"A7: an enemy section-loss float renders in the foe ring violet #a06bff (R575) and pins under the plate (%s)" % col.to_html(false))
		# A8: live markers against the real pinned card
		b._hud_pin_target(b._ship_card_info(eid), Vector2(960, 540), Rect2(940, 520, 40, 40))
		await frames(2)
		var card: Rect2 = b.hud.target_card.pinned_rect()
		if card.has_area():
			var guides: Array[Dictionary] = [
				{"at": card.get_center(), "dir": Vector2.RIGHT, "count": 2, "objective": false},
				{"at": Vector2(1890, 400), "dir": Vector2.RIGHT, "count": 1, "objective": false},
				{"at": Vector2(1890, 405), "dir": Vector2.RIGHT, "count": 3, "objective": false}]
			# The battle sets its own guides each frame, so the layout is read straight against the live pinned card.
			var keep: Array[Rect2] = [card]
			var spots: Array[Vector2] = b.hud.edge_guide_layout(guides, keep, Rect2(Vector2.ZERO, Vector2(root.size)))
			check(spots.size() == 3 and _spots_clear(b.hud, spots, card) and _spots_apart(b.hud, spots),
				"A8: live markers keep off the pinned card and apart (%s)" % str(spots))
			var shown := 0
			for c in b.hud.edge_guide_counts(guides, spots): shown += c
			check(shown == 6, "A8: every off-screen enemy is still counted on a drawn marker (%d of 6)" % shown)
		b._hud_unpin_target()
		await frames(2)
	# B4: the pause menu
	b._open_menu()
	await frames(3)
	var scrim: ColorRect = b.hud.menu_block.find_child("menu_scrim", true, false) if b.hud.menu_block != null else null
	check(scrim != null and scrim.color.a >= 0.5 and not b.hud.plates_root.visible,
		"B4: the battle pause menu lays its scrim and hides the floating plates")
	var divs := 0
	var scale_word := false
	var top_word := false
	for n in b.hud.menu.find_children("*", "Control", true, false):
		if n.has_meta("menu_divider"): divs += 1
		elif n is Button:
			if (n as Button).text == "UI scale: normal": scale_word = true
			if (n as Button).text == "Top-down view: off": top_word = true
	check(divs >= 2 and scale_word and top_word, "B4: the pause menu has %d dividers, 'UI scale: normal' and 'Top-down view: off'" % divs)
	b.hud.hide_menu()
	await frames(2)
	check(b.hud.plates_root.visible, "B4: closing the pause menu brings the plates back")
	# A8: nothing under the turn panel moves when the turn changes hands; a long log line keeps its result
	# Issue 4830: on the live deck the round and the count stand on the right rail on your turn, so the enemy's turn has two lines more.
	# The fleet no longer hangs from that panel. The old deck keeps one height until D6.
	for live: bool in [true, false]:
		var L = b.hud.ledger
		L.range_deck = live
		b.hud.set_phase("player", "", -1.0, {})
		L.layout()
		var on_player := [L.turn_r, L.rail_r, L.foe_r]
		b.hud.set_phase("enemy", "[b]ENEMY TURN[/b]  \u00b7  Meridian  \u00b7  ship 1 of 2", 0.5, {"name": "Cordon", "cls": "Destroyer", "weapons": PackedStringArray()})
		L.layout()
		var on_enemy := [L.turn_r, L.rail_r, L.foe_r]
		check(on_player[0].has_area() and on_player[1].has_area() and on_player.slice(1) == on_enemy.slice(1) and on_player[0].position == on_enemy[0].position and on_player[0].size.x == on_enemy[0].size.x,
			"A8: the fleet and both corners keep their places on the player and enemy turns, %s deck (%s vs %s)" % ["live" if live else "old", on_player, on_enemy])
		check(live or absf(on_player[0].size.y - on_enemy[0].size.y) < 1.0, "A8: the old deck's turn panel keeps one height on the player and enemy turns (%s vs %s)" % [on_player[0], on_enemy[0]])
	b.hud.ledger.range_deck = true
	b.hud.ledger.layout()
	var trimmed: String = b.hud.ledger._trim_keep_tail("Meridian Dreadnought fires Heavy Macro Battery at Reliant: 24 hull, critical.", b.hud.ledger.f_body, 17.0, 260.0)
	check(trimmed.ends_with("24 hull, critical."), "A8: a long log line trims the names and keeps its result (%s)" % trimmed)
	# B4 (review): a point-defense result too long for 72% of the row still ends on its damage and criticals
	var pd_line := "Meridian Dreadnought intercepts with Heavy Flak Battery at Ashfall Lancer Wing: 3 shot down by point defense, 12 to shields, 24 hull, 2 criticals. Engine hit!"
	var lw := 360.0
	var pd_tail_w: float = b.hud.ledger._width(pd_line.substr(pd_line.find(": ")), b.hud.ledger.f_body, 17.0)
	var pd_trim: String = b.hud.ledger._trim_keep_tail(pd_line, b.hud.ledger.f_body, 17.0, lw)
	check(pd_tail_w > lw * 0.72, "B4: the point-defense fixture's result is wider than 72%% of the row (%.0f of %.0f)" % [pd_tail_w, lw])
	check(pd_trim.contains("12 to shields, 24 hull, 2 criticals.") and pd_trim.contains("...") and pd_trim.begins_with("Meridian")
		and b.hud.ledger._width(pd_trim, b.hud.ledger.f_body, 17.0) <= lw,
		"B4: a long point-defense log line keeps its damage and criticals and fits its row (%s)" % pd_trim)
	# B4 (review R2): knockouts at 360 px. The damage and criticals are reserved first, even when they open the result,
	# and the system words or the names give way; the longest still keeps every figure whole.
	var knockouts := [
		["Meridian Dreadnought fires Heavy Macro Battery at Ashfall Lancer Wing: 24 hull, 2 criticals. Shield generator down!", "24 hull, 2 criticals."],
		["Meridian Dreadnought intercepts with Heavy Flak Battery at Ashfall Lancer Wing: 3 shot down by point defense, 18 to shields, 124 hull, 3 criticals. Shield generator and prow battery knocked out!", "18 to shields, 124 hull, 3 criticals."],
	]
	for ko in knockouts:
		var ko_trim: String = b.hud.ledger._trim_keep_tail(str(ko[0]), b.hud.ledger.f_body, 17.0, lw)
		check(ko_trim.contains(str(ko[1])) and ko_trim.begins_with("Meridian") and b.hud.ledger._width(ko_trim, b.hud.ledger.f_body, 17.0) <= lw,
			"B4: a long knockout keeps '%s' whole and fits 360 px (%s)" % [str(ko[1]), ko_trim])
	# B4 (review R3): a row with room for the figures but not "... " before them shows the figures alone
	var tight_w: float = b.hud.ledger._width("24 hull, 2 criticals.", b.hud.ledger.f_body, 17.0) + 1.0
	var tight: String = b.hud.ledger._trim_keep_tail(str(knockouts[0][0]), b.hud.ledger.f_body, 17.0, tight_w)
	check(tight == "24 hull, 2 criticals.", "B4: at %.0f px a knockout shows its figures alone (%s)" % [tight_w, tight])
	b.hud.set_legend("Test", "", [["Asteroids", "#888888", "Blocks fire."]])
	b.hud.legend_open = true
	b.hud._draw_legend()
	var rtl: Array = b.hud.legend.find_children("*", "RichTextLabel", true, false)
	check(rtl.any(func(r): return (r as RichTextLabel).get_parsed_text().contains("Asteroids: Blocks fire.")), "A9: the terrain legend reads 'Asteroids: Blocks fire.'")
	b.quitting = true
	b.queue_free()
	await frames(4)


# A1 (arm C): Esc and an empty click close only the pinned card; the planned shot stays until a second Esc.
func _layered_esc(b, eid: String, deadline: int) -> void:
	var su = b.api.unit(b.sel)
	var eu = b.api.unit(eid)
	if su == null or eu == null:
		check(false, "A1 fixture: the selected ship and the enemy resolve")
		return
	var rules = b.api.R
	var placed := false
	for d_step: int in [3, 4, 2]:
		for df: int in [0, 1, 5, 2, 4, 3]:
			var dir: Array = rules.DIRS[(int(su["facing"]) + df) % 6]
			var nq: int = int(su["q"]) + d_step * int(dir[0])
			var nr: int = int(su["r"]) + d_step * int(dir[1])
			if not rules.onBoard(nq, nr) or not b._unit_at(nq, nr).is_empty():
				continue
			eu["q"] = nq
			eu["r"] = nr
			rules.B["terrain"].erase("%d,%d" % [nq, nr])
			for blk in b.api.line_blockers(su, eu):
				rules.B["terrain"].erase("%d,%d" % [int(blk["q"]), int(blk["r"])])
			b.api.version += 1
			b.V = b.api.view()
			b._index_view()
			if not b._firing_set(eid).is_empty():
				placed = true
				break
		if placed:
			break
	b._sync(b.V)
	if b.views.has(eid) and is_instance_valid(b.views[eid]):
		b.views[eid].snap_to(b.board.hex_world(int(b.VU[eid]["q"]), int(b.VU[eid]["r"])), b.views[eid].rotation.y)
	b.cam.glide(b._pos(eid).lerp(b._pos(b.sel), 0.5), 0.0)
	b.cam.snap()
	b.select(b.sel, "roster")
	while not b._can_act() and Time.get_ticks_msec() < deadline:
		await process_frame
	await frames(4)
	b.hover = Vector2i(int(b.VU[eid]["q"]), int(b.VU[eid]["r"]))
	b._on_click()
	while not b._can_act() and Time.get_ticks_msec() < deadline:
		await process_frame
	await frames(4)
	check(b.target == eid and not b.aims.is_empty() and b.hud.is_target_pinned(),
		"A1: clicking the enemy pins its card and plans the shot (placed=%s aims=%d)" % [str(placed), b.aims.size()])
	# Issue 4128: Esc cleanly clears both the pinned card AND the armed aim (no hidden invisible armed fire left behind).
	b._on_key(KEY_ESCAPE)
	await frames(3)
	check(not b.hud.is_target_pinned() and b.target == "" and b.aims.is_empty(),
		"A1 (4128): Esc closes the card and clears the armed shot cleanly")
	b.hover = Vector2i(int(b.VU[eid]["q"]), int(b.VU[eid]["r"]))
	b._on_click()
	while b._threat_busy and Time.get_ticks_msec() < deadline:
		await process_frame
	await frames(3)
	check(b.hud.is_target_pinned() and b.target == eid and not b.aims.is_empty(),
		"A1: clicking the enemy again re-aims and pins the card (pin=%s target=%s aims=%d uid=%s mode=%s sel=%s can=%s)" % [
			str(b.hud.is_target_pinned()), str(b.target), b.aims.size(), str(b._pinned_uid), str(b.mode), str(b.sel), str(b._can_act())])
	b.hover = Vector2i(99999, 99999)
	b._on_click()
	await frames(3)
	check(not b.hud.is_target_pinned() and b.target == eid and not b.aims.is_empty(), "A1: an empty click closes only the pinned card")
	b._on_key(KEY_ESCAPE)
	await frames(3)
	check(b.target == "" and b.aims.is_empty(), "A1: Esc clears the remaining planned shot")


# ---------------------------------------------------------------- the shipyard and the fleet manifest
func _campaign_ui(C) -> CampaignUI:
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.use_3d_map = false
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	return ui


func _labels(host: Node) -> String:
	return "\n".join(PackedStringArray(host.find_children("*", "Label", true, false).map(func(l): return (l as Label).text)))


# Review polish: at 1280x1024 the Chorus shipyard head fits its purse (Biomass and command points: issue 4049 hides the
# Credits 0) with nothing past the head or the window, and the bench funds read caption and figure on one baseline under
# a thin divider instead of stacking the figure on a second line.
func _chorus_header_fit() -> void:
	root.size = Vector2i(1280, 1024)
	var C := Campaign.new()
	check(C.load_tables().is_empty(), "Polish fixture: campaign tables load")
	C.fixed_clock = true
	C.persist_on = false
	C.seed_rng(4054)
	C.newRun("matriarch", "chorus")
	C.RUN["bio"] = 8888
	C.RUN["cpCap"] = 12
	C.shipyardScreen({"id": "SY-4054C", "type": "shipyard", "stock": {"hulls": [], "cap": [], "mods": [], "sold": []}})
	var ui := _campaign_ui(C)
	ui.C = C
	ui.set_process(false)
	ui._rescale()
	ui.render()
	await frames(6)
	var yards: Array = ui.page_box.find_children("*", "MarginContainer", true, false).filter(func(n): return n is Yard)
	check(not yards.is_empty(), "Polish fixture: the Chorus shipyard opens at 1280x1024")
	if not yards.is_empty():
		var yard: Yard = yards[0]
		var head: Control = yard.find_child("YardHead", true, false)
		var plate: Control = yard.find_child("PursePlate", true, false)
		var words: Array = plate.find_children("*", "Label", true, false).map(func(l): return (l as Label).text) if plate != null else []
		check(words.has("BIOMASS") and words.has("COMMAND POINTS") and not words.has("CREDITS"),
			"Polish: the Chorus purse holds Biomass and command points, no Credits 0 (%s)" % str(words))
		var screen := Rect2(Vector2.ZERO, Vector2(root.size))
		var spill := PackedStringArray()
		if head != null:
			var hr := head.get_global_rect()
			if not screen.grow(0.5).encloses(hr): spill.append("YardHead %s" % str(hr))
			for n in head.find_children("*", "Control", true, false):
				var c := n as Control
				if not c.is_visible_in_tree() or c.size.x <= 0.0 or c.size.y <= 0.0: continue
				if not hr.grow(0.5).encloses(c.get_global_rect()): spill.append(str(c.name))
				if c is Label and c.get_minimum_size().x > c.size.x + 0.5: spill.append(str(c.name) + " clipped")
			var kids: Array = head.get_children().filter(func(x): return x is Control and (x as Control).visible and (x as Control).size.x > 0.0)
			for i in kids.size():
				for j in range(i + 1, kids.size()):
					if (kids[i] as Control).get_global_rect().grow(-0.5).intersects((kids[j] as Control).get_global_rect().grow(-0.5)):
						spill.append("%s over %s" % [kids[i].name, kids[j].name])
		check(head != null and spill.is_empty(), "Polish: the Chorus shipyard head fits 1280x1024 with no overflow (%s)" % ", ".join(spill))
		# Issue 4269: the bench keeps this room empty at rest and names the purse only while a priced order is inspected.
		var mark_order: Array = yard.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "upgradeMk")
		check(not yard._funds_row.visible and not mark_order.is_empty(), "Polish: at rest the purse reads once, in the head")
		if not mark_order.is_empty(): (mark_order[0] as Button).mouse_entered.emit()
		await frames(2)
		check(yard._funds_row.visible, "Polish: an inspected order names what it leaves in the purse")
		var rule: Control = yard.find_child("FundsDivider", true, false)
		var cap_l: Label = yard._funds.get("caption") if not yard._funds.is_empty() else null
		var now_l: Label = yard._funds.get("now") if not yard._funds.is_empty() else null
		if cap_l != null and now_l != null and rule != null:
			var base_c := cap_l.global_position.y + cap_l.get_theme_font("font").get_ascent(cap_l.get_theme_font_size("font_size"))
			var base_n := now_l.global_position.y + now_l.get_theme_font("font").get_ascent(now_l.get_theme_font_size("font_size"))
			check(cap_l.text == "BIOMASS" and absf(base_c - base_n) <= 1.0 and now_l.global_position.x > cap_l.get_global_rect().end.x
				and rule.get_global_rect().end.y <= minf(cap_l.global_position.y, now_l.global_position.y) + 0.5,
				"Polish: the bench funds read caption and figure on one baseline (%.1f vs %.1f) under a thin divider" % [base_c, base_n])
		else:
			check(false, "Polish: the bench funds have a divider, caption and figure")
	ui.queue_free()
	await frames(3)
	root.size = Vector2i(1920, 1080)


func _shipyard_and_manifest() -> void:
	var C := Campaign.new()
	check(C.load_tables().is_empty(), "B3 fixture: campaign tables load")
	C.fixed_clock = true
	C.persist_on = false
	C.seed_rng(4054)
	C.newRun("vex", "sunward")
	C.RUN["credits"] = 800
	C.RUN["cpCap"] = 12
	C.RUN["inventory"] = ["prow"]
	var flag: Dictionary = C.flagshipOf()
	flag["yard_sections"] = {"prow": {"hp": 0.0, "max": 40.0, "broken": true}}
	var stop := {"id": "SY-4054", "type": "shipyard", "stock": {"hulls": ["warden"], "cap": [], "mods": ["prow"], "sold": []}}
	C.shipyardScreen(stop)
	var ui := _campaign_ui(C)
	ui.C = C
	ui.set_process(false)
	ui._rescale()
	ui.render()
	await frames(6)
	var yard: Yard = ui.page_box.find_children("*", "MarginContainer", true, false).filter(func(n): return n is Yard)[0]
	var tab_x_full: float = (yard._tab_buttons["drydock"] as Button).global_position.x
	var texts: Array = yard.find_children("*", "Button", true, false).map(func(x): return (x as Button).text)
	check(texts.has("Fit Refit") and texts.has("Full Specs") and texts.any(func(t): return str(t).begins_with("Refit Hold")),
		"A2 (issue 4299): ship orders and header buttons use Title Case")
	flag["hp"] = floor(float(C.derive(flag)["maxHp"]) * 0.25)
	C.shipyardScreen(stop)
	ui.render()
	await frames(6)
	yard = ui.page_box.find_children("*", "MarginContainer", true, false).filter(func(n): return n is Yard)[0]
	var tab_x_dmg: float = (yard._tab_buttons["drydock"] as Button).global_position.x
	check(absf(tab_x_full - tab_x_dmg) < 1.0, "A2: the shipyard tabs keep their x when the ship is damaged (%.1f vs %.1f)" % [tab_x_full, tab_x_dmg])
	var repairs: Array = yard._action_well.find_children("*", "Button", true, false).filter(func(x): return x.get_meta("press_act", "") == "repair")
	var quote: Dictionary = ui._preview_row(C.preview_op("repair", flag.uid), "hull")
	check(repairs.size() == 1 and not repairs[0].disabled and repairs[0].text == "Repair +%s\n%s cr" % [C.hull_text(quote.delta), C.numstr(quote.cost)]
		and repairs[0].tooltip_text.contains(" Hull "), "B3: the repair shows its exact gain and price, with hull details on hover")
	check(yard.repair_all.text.begins_with("Repair entire fleet for "), "B3: the fleet repair keeps its truth_pass label (%s)" % yard.repair_all.text)
	# B3: the owned DamagePill fades out (alpha only) while a broker offer is compared
	var buys: Array = yard.find_children("*", "Button", true, false).filter(func(x): return x.get_meta("press_act", "") == "buyHull")
	var pill: Control = yard.find_child("DamagePill", true, false)
	check(pill != null and pill.visible and pill.modulate.a > 0.95, "B3: the owned ship's DamagePill shows at rest")
	if not buys.is_empty() and pill != null:
		var insp_h: float = yard._inspector_panel.size.y if is_instance_valid(yard._inspector_panel) else 0.0
		(buys[0] as Button).mouse_entered.emit()
		await frames(2)
		check(pill.modulate.a < 0.05 and pill.mouse_filter == Control.MOUSE_FILTER_IGNORE, "B3: the DamagePill fades out while a broker offer is previewed")
		check(not is_instance_valid(yard._inspector_panel) or absf(yard._inspector_panel.size.y - insp_h) < 1.0, "B3: the fade keeps the inspector's height")
		check(yard._compare_words.text.begins_with("Comparing ") or yard._compare_words.text.begins_with("Offers stand alone"),
			"B3: the broker strip says what reads against what (%s)" % yard._compare_words.text)
		(buys[0] as Button).mouse_exited.emit()
		await frames(2)
		check(pill.modulate.a > 0.95 and pill.mouse_filter == Control.MOUSE_FILTER_PASS, "B3: the DamagePill comes back when the offer is left")
	# B3: on the 3D bench the TURNS hover sits under the whole stat row, clear of ARMOR.
	yard._bay3d.pressed.emit()
	await frames(4)
	var turns: Control = yard._tiles["TURNS"]["tile"]
	var armor: Control = yard._tiles["ARMOR"]["tile"]
	check(turns._get_tooltip(Vector2.ZERO) == "" and turns.tooltip_text.contains("TURNS"), "B3: a stat tile keeps its words but shows no engine tooltip")
	turns.mouse_entered.emit()
	await frames(2)
	var card: Control = yard.find_child("RowHoverCard", true, false)
	var row_end: float = (turns.get_parent() as Control).get_global_rect().end.y
	check(card != null and card.visible and not card.get_global_rect().intersects(armor.get_global_rect())
		and card.get_global_rect().position.y >= row_end - 1.0 and yard._hover_head.text.begins_with("TURNS: "),
		"B3: the TURNS hover sits under the stat row, clear of ARMOR (top %.0f, row end %.0f)" % [card.get_global_rect().position.y if card != null else -1.0, row_end])
	turns.mouse_exited.emit()
	await frames(1)
	check(card != null and not card.visible, "B3: leaving the tile hides its hover")
	var info := SYTheme.weapon_summary(C, C.derive(flag), {"n": "Test PD", "k": "flak", "arc": "T", "r": 5, "opt": 3, "acc": 80, "fall": 10, "shots": 2, "dmg": 4, "vsSq": 3.0})
	var tip: String = info["tooltip"]
	check(tip.contains("Point defense") and not tip.contains("efence") and tip.contains("360°") and tip.contains("−10%") and tip.contains(" (always "),
		"A9/B1/B3: the weapon hover says defense, 360°, a true minus and a space before (always")
	# A10: the fleet manifest
	C.act("yardFleet", "")
	ui.render()
	await frames(4)
	var mf: Control = ui.page_box.find_child("FL5", true, false)
	var gutter: MarginContainer = mf.find_child("SpecGutter", true, false) if mf != null else null
	var meter_host: Control = mf.find_child("SpecHullMeter", true, false) if mf != null else null
	var bar_col: Color = meter_host.get_child(0).get_meta("meter_color", Color.WHITE) if meter_host != null and meter_host.get_child_count() > 0 else Color.WHITE
	check(gutter != null and gutter.get_theme_constant("margin_right") >= ui.px(12), "A10: the manifest keeps a 12 px gutter for its scroll bar")
	check(bar_col.is_equal_approx(GS.HULL_LOW), "A10: the large hull bar takes the low-hull warning colour")
	check(mf != null and mf.find_child("SpecBottomFade", true, false) != null, "A10: the specification sheet has its bottom fade (arm C)")
	var one_line := true
	if mf != null:
		for l: Label in mf.find_children("*", "Label", true, false):
			if l.text == "Starboard flank": one_line = one_line and l.get_line_count() <= 1
	check(one_line, "A10: 'Starboard flank' stays on one line")
	ui.queue_free()
	await frames(4)


# ---------------------------------------------------------------- the campaign map and the admiral desk
func _map_and_desk() -> void:
	var C := Campaign.new()
	C.load_tables()
	C.fixed_clock = true
	C.persist_on = false
	C.seed_rng(4054)
	C.newRun("vex", "sunward")
	C.RUN["fleet"][0]["hp"] = 120.0
	C.RUN["fleet"].append(C.newShip("warden"))
	C.RUN["fleet"][1]["hp"] = 40.0
	C.mapScreen()
	var ui := _campaign_ui(C)
	ui.bind(C)
	await frames(6)
	var bars: Array = ui._rail_host.find_children("FleetHullBar", "Control", true, false) if is_instance_valid(ui._rail_host) else []
	var x0: float = (bars[0] as Control).global_position.x if bars.size() >= 1 else -1.0
	var x1: float = (bars[1] as Control).global_position.x if bars.size() >= 2 else -2.0
	check(bars.size() >= 2 and absf(x0 - x1) < 0.5, "A6: the map's fleet hull bars start at one x (n=%d, %.1f vs %.1f)" % [bars.size(), x0, x1])
	var links: Array = ui._rail_host.find_children("*", "Button", true, false).filter(func(x): return x.has_meta("link_cue")) if is_instance_valid(ui._rail_host) else []
	check(links.size() >= 2, "B5: the map's quiet links carry the link cue (%d)" % links.size())
	# B7: the desk at Level 8 with no evolution picked yet
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["stats"]["runs"] = 2
	C.META["mastery"]["vex"] = float(C.masteryThresholds("vex").back()) + 10.0
	C.act("newRunScreen")
	C.act("pickFaction", "sunward")
	C.act("pickAdmiral", "vex")
	ui.render()
	await frames(4)
	var to_go: Label = ui.page_box.find_child("MasteryToGo", true, false)
	var lineage: Array = ui.page_box.find_children("*", "Button", true, false).filter(func(x): return (x as Button).text == "Lineage")
	check(to_go != null and to_go.text == "Evolution available" and not lineage.is_empty(),
		"B7: a lineage admiral at Level 8 reads 'Evolution available', with the admiral's Lineage link (%s)" % (to_go.text if to_go != null else "none"))
	var words := _labels(ui.page_box)
	check(not words.contains("before rounding"), "B7: the desk never shows the shop-only 'before rounding'")
	var mastery_tip: String = ui.page_box.find_child("Mastery", true, false).tooltip_text
	check(mastery_tip.begins_with("Benched admirals earn 25% XP") or mastery_tip.begins_with("Priority: 50% XP while benched"), "B7: the Mastery hover says who earns what")
	for code in ["I11_37", "I14_23", "I15_11", "I16_11"]:
		var img := Image.load_from_file(ProjectSettings.globalize_path("res://ui/battle/icons/ships/%s.png" % code))
		check(img != null and img.get_width() == 256 and float(img.get_width()) / maxf(1.0, float(img.get_height())) >= 1.5,
			"B7: the Glasswright %s silhouette is a side profile (%dx%d)" % [code, img.get_width() if img != null else 0, img.get_height() if img != null else 0])
	const HT := preload("res://render/hull_table.gd")
	const H5 := preload("res://ui/theme/h5_theme.gd")
	var ships := HT.reviewed_ships()
	for id in ships:
		for folder in ["ships", "ships_top"]:
			var image := Image.load_from_file(ProjectSettings.globalize_path("res://ui/battle/icons/%s/%s.png" % [folder, id]))
			check(image != null and image.get_width() == 256 and image.get_used_rect().has_area(), "%s covers %s" % [folder, id])
		var row: Dictionary = ships[id]
		if row.has("wing_role"):
			var wing_key := "%s|%s" % [row.faction, row.wing_role]
			check(H5.Icons.silhouette_id(wing_key) == id and not H5.paper_doll(wing_key).is_empty(),
				"wing key %s loads its own reviewed craft" % wing_key)
		if row.has("game_ship") and row.cls not in ["station", "beacon", "transport"]:
			check(HT.template_code(row.faction, row.cls, row.game_ship, ships) == id, "reviewed model for %s" % id)
	for tpl in C.HULLS:
		var data: Dictionary = C.HULLS[tpl]
		var id := HT.template_code(str(data.get("fac", "craft")), data.cls, tpl, ships)
		check(ships.has(id) and ships[id].cls == data.cls, "template %s has its own class silhouette" % tpl)
	var twin := Image.load_from_file(ProjectSettings.globalize_path("res://ui/battle/icons/ships_top/I15_11.png"))
	check(twin.get_pixel(128, twin.get_height() / 2).a < 0.1 and twin.get_pixel(128, twin.get_height() / 4).a > 0.9
		and twin.get_pixel(128, 3 * twin.get_height() / 4).a > 0.9, "I15_11 shows two hulls and the gap between them")
	check(H5.paper_doll("").is_empty() and H5.paper_doll("missing").is_empty(), "unknown ships never borrow a Sunward hull")
	ui.queue_free()
	await frames(4)


# ---------------------------------------------------------------- the debrief and the wreck ledger
func _debrief_and_wreck() -> void:
	var C := Campaign.new()
	C.load_tables()
	C.fixed_clock = true
	C.persist_on = false
	C.seed_rng(4054)
	# A11 (arm B): the headline and legend read from the record alone
	var report := Debrief.new()
	report.C = C
	report.d = {"victory": false, "abandoned": false}
	report.R = {"stats": {"lost": 0}, "sector": 2, "fac": "sunward"}
	check(report._headline() == "Run over", "A11: a defeat with no ship lost never says the fleet was lost (%s)" % report._headline())
	report.R["stats"]["lost"] = 2
	check(report._headline() == "The fleet is lost", "A11: a defeat with losses still says so")
	report.free()
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["renown"] = 40
	C.META["mastery"]["vex"] = 12.25
	var bench: Array = C.benchAdmirals("sunward", "vex")
	for i in bench.size():
		C.META["mastery"][bench[i]] = 3.25 + i * 1.25
	C.newRun("vex", "sunward")
	C.RUN["stats"] = {"battles": 4, "elites": 1, "bosses": 0, "kills": 12, "lost": 0}
	C.tel("battle_end", {"kind": "battle", "result": "win", "lost": 0})
	C.endRun(false)
	var ui := _campaign_ui(C)
	ui.bind(C)
	await frames(6)
	var db = ui.debrief
	check(db != null and is_instance_valid(db), "A11 fixture: the debrief opens")
	if db != null and is_instance_valid(db):
		var texts := _labels(db)
		check(db._headline() == "Run over" and not texts.to_lower().contains("the fleet is lost"), "A11: the live debrief says 'Run over', never 'The fleet is lost'")
		var outcome: Label = db.find_child("TimelineOutcome", true, false)
		check(outcome != null and outcome.text == "RUN ENDED", "A11: the timeline legend ends 'RUN ENDED' (%s)" % (outcome.text if outcome != null else "none"))
		var legend: Node = db.find_child("TimelineLegend", true, false)
		check(legend != null and legend.find_child("Legend_tick", true, false) != null and legend.find_child("Legend_ring", true, false) != null
			and legend.find_child("Legend_cross", true, false) != null, "B6: the timeline legend draws its marks, not typed |, O, x")
		var keep_ren: Control = db.find_child("KeepRenown", true, false) as Control
		var ren_fig: Label = keep_ren.find_child("PillFigure", true, false) as Label if keep_ren != null else null
		var ren_cap: Label = keep_ren.find_child("PillCaption", true, false) as Label if keep_ren != null else null
		check(keep_ren != null and ren_fig != null and ren_cap != null and ren_fig.text == "+" + str(C.numstr(C.page["data"]["run"]["carry"]["ren"]))
			and ren_cap.text == "Renown" and keep_ren.tooltip_text.begins_with("What this death bought:\n")
			and texts.contains("Renown in the vault") and not texts.contains("Renown earned this run"),
			"B6: lossless defeat names Renown on KeepRenown and the vault without the lower duplicate")
		# Issue 4049 Package 2A: the heir cards became read-only bench cards, each on the flat 25% share
		var rates: Array = db.find_children("BenchShare", "Label", true, false).map(func(l): return (l as Label).text)
		check(rates.size() == bench.size() and rates.all(func(t): return t == "25% XP"), "A11: every bench card names the flat 25%% share (%s)" % str(rates))
		# B6 (review): each bench card's hover names this run's share
		var tips: Array = db.cards.map(func(cd): return (cd as Control).tooltip_text)
		check(not tips.is_empty() and tips.all(func(t): return t.contains("while benched (25% share)")),
			"B6: every bench card's hover names this run's 25%% share (%s)" % str(tips.map(func(t): return t.get_slice("\n", t.get_slice_count("\n") - 1))))
		check(not texts.contains(".25") and not texts.contains(".75"), "A11: XP figures show at most one decimal place")
	# B6 (review R2): the compact debrief (a page under 1000 x 700 design px) gives its bench rows the same hover
	root.size = Vector2i(800, 1000)
	var cui := _campaign_ui(C)
	cui.bind(C)
	await frames(6)
	var cdb = cui.debrief
	check(cdb != null and is_instance_valid(cdb) and cdb._compact, "B6 fixture: the debrief opens compact at 800x1000")
	if cdb != null and is_instance_valid(cdb) and cdb._compact:
		var ckeep: Control = cdb.find_child("KeepRenown", true, false) as Control
		check(ckeep != null and ckeep.tooltip_text.begins_with("What this death bought:\n") and not _labels(cdb).contains("Renown +"),
			"B6: compact lossless defeat keeps KeepRenown breakdown and drops the lower duplicate")
		var rows: Array = cdb.find_children("Bench_*", "Control", true, false)
		check(rows.size() == bench.size() and rows.all(func(r): return (r as Control).tooltip_text.contains("while benched (25% share)")),
			"B6: compact bench rows carry the share hover (%d rows)" % rows.size())
	cui.queue_free()
	await frames(3)
	root.size = Vector2i(1920, 1080)
	await frames(2)
	# the wreck ledger: a 9 CP cap, five 1 CP ships and a 2 CP tow
	C.newRun("vex", "sunward")
	C.RUN["fac"] = "hullbreakers"
	C.RUN["credits"] = 300
	C.RUN["inventory"] = []
	var ship := C.newShip("c_raider")
	ship["mods"] = []
	C.RUN["fleet"] = [ship, C.newShip("c_raider"), C.newShip("c_raider"), C.newShip("c_raider"), C.newShip("c_raider")]
	C.RUN["cpCap"] = 9
	C.ensureFlagship()
	var tow_tpl := ""
	for id in C.HULLS:
		if C.HULLS[id].get("fac") == "hullbreakers" and int(C.HULLS[id].get("cp", 0)) == 2 and C.factionGate("hullbreakers", id) == null:
			tow_tpl = id
			break
	if tow_tpl == "": tow_tpl = "c_raider"
	var node = C.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	C.RUN["pos"] = node["id"]; C.RUN["curNode"] = node["id"]
	C.rewardFlow({"cfg": {"kind": "battle", "node": node["id"]}, "kills": 2, "rounds": 4, "lost": [], "xp": [],
		"wrecks": [{"name": "Cinder Tooth", "tpl": tow_tpl, "fac": "hullbreakers", "cp": C.HULLS[tow_tpl]["cp"], "cause": "blast", "wk": ["battery"]}]})
	await frames(6)
	var wl = ui.modal_box.find_child("WreckLedger", true, false) if is_instance_valid(ui.modal_box) else null
	check(wl != null, "B6 fixture: the wreck ledger opens")
	if wl != null:
		var marks: Array = wl.find_children("Mark", "Control", true, false)
		check(marks.size() >= 2 and marks.all(func(m): return (m as Control).custom_minimum_size == (marks[0] as Control).custom_minimum_size and m.has_meta("on")),
			"B6: the radio squares are one drawn size, picked or not (%d)" % marks.size())
		wl.choose("tow")
		await frames(3)
		var gauge: Control = wl.consequence.find_child("CpGauge", true, false)
		var lit := 0
		if gauge != null:
			for c in gauge.get_children():
				if float(c.get_meta("t3_fill", 0.0)) > 0.001: lit += 1
		var expect := int(round(C.fleetCP() + float(C.HULLS[tow_tpl]["cp"])))
		check(gauge != null and gauge.get_child_count() == 9 and lit == expect, "A4: the tow's CP gauge (%d / 9) draws 9 cells with %d lit" % [expect, lit])
		var th: Vector2 = wl.tow_hull(tow_tpl)
		var stats: Label = wl.consequence.find_child("TowStats", true, false)
		check(stats != null and th.y > 0.0 and stats.text.contains("%s / %s hull (35%%)" % [C.numstr(th.x), C.numstr(th.y)]) and stats.text.contains(" · "),
			"B6: the tow shows the hull she arrives with (%s)" % (stats.text if stats != null else "none"))
		wl.choose("tow")
		await frames(2)
		# B1/B6 (review): the confirm is the solid ember primary with display caps, and wears no key (issue 4320)
		check(wl.confirm.get_meta("go_text", "") == "Tow It Home" and wl.confirm.get_meta("t3_style", &"") == &"command"
			and wl.confirm.get_theme_color("font_color").is_equal_approx(Color("#100c08"))
			and wl.confirm.get_theme_stylebox("normal") == (wl.confirm.get_meta("t3_boxes", {}) as Dictionary).get("normal"),
			"B1/B6: the confirm is the ember primary naming the tow, Tow It Home (%s)" % wl.confirm.get_meta("go_text", ""))
		check(wl.confirm.find_child("T3Keycap*", true, false) == null and wl.confirm.tooltip_text == "Tow It Home (Enter or Space)",
			"B1/B6: the confirm wears no key and names both on its hover (%s)" % wl.confirm.tooltip_text)
		if wl.choose("mod"):
			await frames(3)
			var eff: RichTextLabel = wl.consequence.find_child("RefitEffect", true, false)
			var low: Control = wl.consequence.find_child("ConsequenceLow", true, false)
			check(eff != null and eff.get_parsed_text() == str(C.MODULES[wl.wrecks[wl.selected]["yield"]["mod"]]["d"]) and low != null and not low.visible,
				"issue 4269: the refit's whole effect shows, with no empty second row")
		# B6 (review R2): the tow the ledger previews is the ship the real salvage awards. Confirm it (ACT_takeSalvage;
		# persist_on is off, so nothing is written) and read the new ship's own hull back out of the fleet.
		var plain := await _tow_and_read(C, wl, "Cinder Tooth", "no reserve captain")
		# The same tow with an Iron hull captain waiting in the reserve: she takes command, and her perk raises the full hull.
		if plain.y > 0.0:
			C.RUN["reserve"] = [{"cap": CaptainData.make("iron_4054", "hullbreakers", "Mara Vell", 0, 1, ["ironhull"])}]
			C.RUN["cpCap"] = 12
			C.rewardFlow({"cfg": {"kind": "battle", "node": node["id"]}, "kills": 1, "rounds": 3, "lost": [], "xp": [],
				"wrecks": [{"name": "Ash Tooth", "tpl": tow_tpl, "fac": "hullbreakers", "cp": C.HULLS[tow_tpl]["cp"], "cause": "blast", "wk": ["battery"]}]})
			await frames(6)
			var wl2 = ui.modal_box.find_child("WreckLedger", true, false) if is_instance_valid(ui.modal_box) else null
			check(wl2 != null, "B6 fixture: a second wreck ledger opens for the Iron hull case")
			if wl2 != null:
				var iron := await _tow_and_read(C, wl2, "Ash Tooth", "Iron hull reserve captain")
				var awarded: Dictionary = C.RUN["fleet"][C.RUN["fleet"].size() - 1]
				check(str(awarded["cap"]["full_name"]) == "Mara Vell" and (awarded["cap"]["perks"] as Array).has("ironhull")
					and iron.y > plain.y and (C.RUN["reserve"] as Array).is_empty(),
					"B6: the Iron hull reserve captain took the tow's command and raised her full hull (%s over %s)" % [C.numstr(iron.y), C.numstr(plain.y)])
	ui.queue_free()
	await frames(4)


# Issue 4054 B6 (review R2): pick the tow on an open wreck ledger, note the hull it previews, confirm the real salvage, and
# check the awarded ship's own hull and full hull against that preview. Returns (awarded hull, awarded full hull).
func _tow_and_read(C, wl, wreck_name: String, case: String) -> Vector2:
	wl.choose("tow")
	await frames(2)
	var stats: Label = wl.consequence.find_child("TowStats", true, false)
	var preview: String = stats.text if stats != null else ""
	var before: int = (C.RUN["fleet"] as Array).size()
	check(wl.confirm_pick(), "B6 fixture (%s): the tow confirms" % case)
	await frames(4)
	var fleet: Array = C.RUN["fleet"]
	if fleet.size() != before + 1 or str(fleet[fleet.size() - 1].get("name", "")) != wreck_name:
		check(false, "B6 (%s): the confirmed tow joins the fleet as %s (%d -> %d ships)" % [case, wreck_name, before, fleet.size()])
		return Vector2.ZERO
	var sh: Dictionary = fleet[fleet.size() - 1]
	var hp := float(sh["hp"])
	var full := float(C.derive(sh)["maxHp"])
	check(preview.contains("%s / %s hull (35%%)" % [C.numstr(hp), C.numstr(full)]),
		"B6 (%s): the tow previewed '%s' and the salvage awarded %s / %s hull" % [case, preview, C.numstr(hp), C.numstr(full)])
	return Vector2(hp, full)
