extends SceneTree
## Headless rules-verification check for Shipyard R6 (issue #3352).
## Compares every drawn firing cone angle, overlap wedge, hex range ring, stat tile,
## and labelled armament row directly against godot/rules/rules.gd (_in_arc_angle and
## _wide_fixed_arc) and godot/rules/data/tables.json for Sunward Bastion (cathedral / V17_37)
## and one multi-weapon hull of each other faction.

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const YardPortrait := preload("res://ui/campaign/shipyard_portrait.gd")
const ShipyardDiagram := preload("res://ui/theme/shipyard_diagram.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const BattleAPI := preload("res://rules/battle_api.gd")
const UiScale := preload("res://ui/ui_scale.gd")

const TEST_HULLS := [
	{"fac": "sunward", "tpl": "cathedral", "expect_overlap": true, "expect_armor": "30%"},
	{"fac": "sunward", "tpl": "ascendant", "expect_overlap": false, "expect_two_hex": true},
	{"fac": "hullbreakers", "tpl": "c_marauder", "expect_overlap": true},
	{"fac": "meridian", "tpl": "h_dominion", "expect_overlap": false},
	{"fac": "glasswrights", "tpl": "i_song", "expect_overlap": false},
	{"fac": "eclipse", "tpl": "d_harvester", "expect_overlap": false},
	{"fac": "chorus", "tpl": "b_razor", "expect_overlap": false},
]

var C := Campaign.new()
var ui: CampaignUI
var rules
var tables: Dictionary = {}
var fails := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var err := C.load_tables()
	if not err.is_empty():
		printerr("FAIL: load_tables: " + err)
		quit(1)
		return
	var raw_tables = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	if not (raw_tables is Dictionary) or not (raw_tables.get("tables") is Dictionary):
		printerr("FAIL: cannot parse tables.json")
		quit(1)
		return
	tables = raw_tables["tables"]
	rules = BattleAPI.RulesScript.new()
	var rerr: String = rules.load_tables("res://rules/data/tables.json")
	if not rerr.is_empty():
		printerr("FAIL: rules.load_tables: " + rerr)
		quit(1)
		return

	C.fixed_clock = true
	C.seed_rng(3352)
	C.newRun("vex", "sunward")
	C.RUN["credits"] = 212
	C.RUN["cpCap"] = 40
	C.RUN["inventory"] = ["prow"]

	# Build a test fleet containing Bastion (cathedral / V17_37) plus one hull of each other faction
	C.RUN["fleet"].clear()
	for spec in TEST_HULLS:
		var sh: Dictionary = C.newShip(spec["tpl"])
		sh["mods"] = []
		sh["cap"]["perks"] = []
		C.RUN["fleet"].append(sh)
	C.RUN["flagUid"] = C.RUN["fleet"][0]["uid"]
	C.RUN["aspect"] = null

	var stop := {"id": "R6-CHECK", "type": "shipyard", "stock": {"hulls": ["warden", "penitent"], "cap": [], "mods": ["prow"], "sold": []}}
	C.shipyardScreen(stop)

	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)

	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	ui._rescale()
	ui.render()
	await _frames()

	var yard := _yard()
	check(yard != null, "Shipyard R6 mounted cleanly")
	if yard == null:
		quit(1)
		return

	var snap_before := _snapshot()

	# 1. Verify every ship across all 6 factions
	for idx in TEST_HULLS.size():
		var spec: Dictionary = TEST_HULLS[idx]
		var ship: Dictionary = C.RUN["fleet"][idx]
		_pick_ship(yard, ship["uid"])
		await _frames()
		_verify_ship(yard, ship, spec)

	# 2. Verify Swivel Arc Mounts (chaser) widens cones to match rules.gd _wide_fixed_arc
	var chaser_mod := _find_chaser_mod()
	check(not chaser_mod.is_empty(), "tables.json has a chaser (Swivel Arc Mounts) module")
	if not chaser_mod.is_empty():
		var bastion: Dictionary = C.RUN["fleet"][0]
		bastion["mods"] = [chaser_mod]
		_pick_ship(yard, bastion["uid"])
		await _frames()
		var geom: Dictionary = yard.diagram.get_diagram_geometry()
		var d: Dictionary = C.derive(bastion)
		check(C.jt(d["fx"].get("chaser")), "chaser module activates fx.chaser on Bastion")
		for wi in geom["weapons"].size():
			var dw: Dictionary = geom["weapons"][wi]
			var arc: String = dw["arc"]
			var wide: bool = dw["kind"] != "turret" and arc != "T"
			var mismatch := _arc_degree_mismatch(dw, arc, wide)
			check(mismatch.is_empty(), "Swivel Arc Mounts weapon %s matches rules.gd _wide_fixed_arc (%s)" % [dw["id"], mismatch])
		bastion["mods"] = []
		_pick_ship(yard, bastion["uid"])
		await _frames()

	# 3. Switching between Dry Dock and Hull Broker leaves the run, save and RNG untouched (RULEBOOK 9.9).
	for tab_id in ["broker", "drydock"]:
		_click_tab(yard, tab_id)
		await _frames()
		var is_drydock: bool = tab_id == "drydock"
		check(yard._active_tab == tab_id, "tab switched to " + tab_id)
		check(yard._tab_drawer.visible == (not is_drydock), "tab drawer visibility matches " + tab_id)
		check(yard._stage.visible == is_drydock, "3D bay visibility matches " + tab_id)
		check(yard._action_well.visible == is_drydock, "Dry Dock ActionWell visibility matches " + tab_id)
		var beside: Control = yard._stage if is_drydock else yard._tab_drawer
		check(yard._fleet_scroll is Yard.YardFleetColumn and yard._fleet_scroll.is_visible_in_tree()
			and yard._fleet_scroll.get_global_rect().end.x <= beside.global_position.x, "wide fleet column beside " + tab_id)
	root.size = Vector2i(1600, 1080)
	ui._rescale()
	ui.render()
	await _frames()
	yard = _yard()
	for tab_id in ["broker", "drydock"]:
		_click_tab(yard, tab_id)
		await _frames()
		var strip: Rect2 = yard._fleet_scroll.get_global_rect()
		if tab_id == "drydock":
			check(yard._fleet_scroll.is_visible_in_tree() and yard._stage.get_global_rect().encloses(strip),
				"the fleet strip stays along the bay on drydock")
		else:
			var drawer_r: Rect2 = yard._tab_drawer.get_global_rect()
			var insp_r: Rect2 = yard._inspector_panel.get_global_rect()
			check(yard._fleet_scroll.is_visible_in_tree() and not strip.grow(-0.5).intersects(drawer_r)
				and not strip.grow(-0.5).intersects(insp_r) and strip.position.y >= drawer_r.end.y - 1.0,
				"the full-width bottom FleetDock sits clear below the 2-column workspace on " + tab_id)
	root.size = Vector2i(1920, 1080)
	ui._rescale()
	ui.render()
	await _frames()
	yard = _yard()

	check(_snapshot() == snap_before, "inspecting all 6 factions and switching tabs leaves run, RNG and UID untouched")

	# 4. Verify 1920x1080 readability floor (>= 17 px), authored chrome, hover card clearance, and zero overlaps
	var screen := Rect2(Vector2.ZERO, Vector2(root.size))
	var bay_rect: Rect2 = yard._stage.get_global_rect()
	var insp_rect: Rect2 = yard._inspector_panel.get_global_rect()
	check(screen.encloses(bay_rect), "bay fits inside 1920x1080 viewport")
	check(screen.encloses(insp_rect), "inspector fits inside 1920x1080 viewport")
	check(not bay_rect.intersects(insp_rect), "bay and inspector do not overlap at 1920x1080")
	for l: Label in yard.find_children("*", "Label", true, false):
		if l.is_visible_in_tree():
			check(l.get_theme_font_size("font_size") >= ui.px(17), "font floor >= 17 px for label: " + l.text)

	# 5. Verify Run 2 look fixes on Bastion (cathedral):
	#    (a) hover card opens on authored opaque StyleBoxTexture, clear of all armament rows, action buttons, diagram, and fleet cards, and clears on mouse-out
	#    (b) diagram ship size matches R6 concept (~54-70 px wide) with authored shield_ring.png and kit-track/authored bar_fill meters
	#    (c) both Port and Starboard flank battery rows are visible inside inspector_scroll with their numbers
	#    (d) Hull to Mk II button carries its credits unit and active fleet card has no white focus ring
	_pick_ship(yard, C.RUN["fleet"][0]["uid"])
	yard._bay3d.pressed.emit()   # issue 4805: the bench stands on Dry Dock behind the 3D view, and always on Hull Broker (below)
	await _frames()
	var bastion_geom: Dictionary = yard.diagram.get_diagram_geometry()
	var ship_sz: Vector2 = bastion_geom.get("ship_draw_size", Vector2.ZERO)
	check(ship_sz.x >= 50.0 and ship_sz.x <= 74.0 and ship_sz.y >= 24.0,
		"Bastion diagram ship scales to R6 concept proportion (~60x26 px, got %.1fx%.1f)" % [ship_sz.x, ship_sz.y])
	check(bool(bastion_geom.get("shield_ring_authored", false)), "Bastion diagram uses authored shield_ring.png (no code blur halo)")
	check(not bool(bastion_geom.get("nominal_two_hex", true)), "1-hex Bastion is not marked as two-hex nominal")

	var rows := yard._live_stats.find_children("*", "Control", true, false).filter(func(n): return n.has_meta("yard_weapon_row"))
	var scroll_rect: Rect2 = yard.inspector_scroll.get_global_rect()
	var saw_port := false
	var saw_stbd := false
	for r_node in rows:
		var rc: Control = r_node
		var r_info: Dictionary = rc.get_meta("weapon_summary")
		if str(r_info["arc"]) == "P": saw_port = true
		if str(r_info["arc"]) == "S": saw_stbd = true
		check(scroll_rect.encloses(rc.get_global_rect().grow(-1.0)),
			"Bastion weapon row %s fits visibly without clipping at 1920x1080" % str(r_info["name"]))
	check(saw_port and saw_stbd, "Bastion lists both Port and Starboard flank battery rows")

	# Hover Row 0 and check RowHoverCard frame, placement, zero overlap with live controls, and mouse-out clear
	var row0: Control = rows[0]
	row0.mouse_entered.emit()
	await _frames()
	var card: PanelContainer = yard._hover_card
	check(card != null and card.is_visible_in_tree(), "RowHoverCard opens when hovering armament row 0")
	var card_sb := card.get_theme_stylebox("panel")
	check(card_sb is StyleBoxTexture and (card_sb as StyleBoxTexture).texture != null, "RowHoverCard uses authored StyleBoxTexture (not plain StyleBoxFlat)")
	if card_sb is StyleBoxTexture and (card_sb as StyleBoxTexture).texture != null:
		var img: Image = (card_sb as StyleBoxTexture).texture.get_image()
		var center_a: float = img.get_pixel(img.get_width() / 2, img.get_height() / 2).a if img != null else 0.0
		check(center_a >= 0.99, "RowHoverCard frame texture is fully opaque (alpha=%.2f)" % center_a)
	var card_rect := card.get_global_rect()
	check(screen.encloses(card_rect), "RowHoverCard stays inside 1920x1080 viewport (%s)" % str(card_rect))
	# Artoo Dec 9: the settled card must still fit, not only its first frame (UI3352R2 logged a 346x4433 rect).
	await _frames()
	await _frames()
	await _frames()
	card_rect = card.get_global_rect()
	check(card.is_visible_in_tree() and screen.encloses(card_rect) and card_rect.size.y <= float(ui.px(420)),
		"RowHoverCard still fits the viewport after settling 15 more frames (%s)" % str(card_rect))
	check(not card_rect.intersects(insp_rect), "RowHoverCard sits clear of InspectorConsole rows and action buttons (%s vs %s)" % [str(card_rect), str(insp_rect)])
	check(not card_rect.intersects(yard.diagram.get_global_rect()), "RowHoverCard never covers firing-arc diagram")
	check(not card_rect.intersects(yard._fleet_scroll.get_global_rect()), "RowHoverCard never covers fleet card strip")
	for btn: Button in yard.find_children("*", "Button", true, false):
		if btn.is_visible_in_tree():
			check(not card_rect.intersects(btn.get_global_rect()), "RowHoverCard never covers button: " + btn.text.replace("\n", " "))
	row0.mouse_exited.emit()
	await _frames()
	check(not card.is_visible_in_tree(), "RowHoverCard clears immediately on mouse-out")
	yard._bay3d.pressed.emit()
	_click_tab(yard, "broker")
	await _frames()
	var broker_geom: Dictionary = yard.diagram.get_diagram_geometry()
	check(yard._bench_well.is_ancestor_of(yard.diagram) and is_equal_approx(broker_geom["ship_draw_size"].x, 48.0)
		and bool(broker_geom.get("shield_ring_authored", false)), "from the plan bay the same diagram goes back to Hull Broker's shorter bench, its ship 48 px long as before the plan bay (%s)" % broker_geom["ship_draw_size"])
	_click_tab(yard, "drydock")
	await _frames()

	# Verify authored meters and Hull to Mk II unit label
	check(yard._meters.has("hull") and yard._meters["hull"].get_meta("authored_meter", false), "Hull meter uses the kit track and authored bar_fill art")
	check(yard._meters.has("shield_pool") and yard._meters["shield_pool"].get_meta("authored_meter", false), "Shield meter uses the kit track and authored bar_fill art")
	var mk_btn: Button = null
	for b: Button in yard.find_children("*", "Button", true, false):
		if b.get_meta("press_act", "") == "upgradeMk":
			mk_btn = b
			break
	check(mk_btn != null and mk_btn.text.contains("Hull to Mk II") and mk_btn.text.ends_with(" cr"),
		"Upgrade Mark button names hull upgrade and its price in cr (%s)" % (mk_btn.text.replace("\n", " ") if mk_btn != null else "null"))
	var active_card_btn: Button = null
	for b: Button in yard._roster.find_children("*", "Button", true, false):
		if b.get_meta("yard_ship", "") == C.RUN["fleet"][0]["uid"]:
			active_card_btn = b
			break
	check(active_card_btn != null and active_card_btn.get_theme_stylebox("focus") is StyleBoxEmpty,
		"Active fleet card has no stark white focus box doubling over its ember border")

	# 6. Verify Spec M2 shared-variant pin recovery through live derive + pins_of + pin_layout
	_verify_shared_variant_pins()

	ui.queue_free()
	await _frames()
	preload("res://render/static_caches.gd").clear_all()
	print("Shipyard R6 arcs & rules check: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


func _verify_ship(yard: Yard, ship: Dictionary, spec: Dictionary) -> void:
	var tpl: String = spec["tpl"]
	var fac: String = spec["fac"]
	var hull_tbl: Dictionary = tables["HULLS"][tpl]
	var w_tbl: Dictionary = tables["W"]
	var derived: Dictionary = C.derive(ship)
	var weapons: Array = derived["weapons"]
	var geom: Dictionary = yard.diagram.get_diagram_geometry()

	check(yard.selected["uid"] == ship["uid"], "%s (%s) selected" % [tpl, fac])
	check(geom["weapons"].size() == hull_tbl["w"].size() and geom["weapons"].size() == weapons.size(),
		"%s draws one cone/ring per rules weapon (%d vs %d)" % [tpl, geom["weapons"].size(), weapons.size()])

	var px_per_hex: float = float(geom["px_per_hex"])
	check(px_per_hex > 1.0, "%s diagram has positive shared hex scale (%.2f px/hex)" % [tpl, px_per_hex])

	var expected_max_hex := 2
	for i in weapons.size():
		var w: Dictionary = weapons[i]
		var dw: Dictionary = geom["weapons"][i]
		var tbl_entry: Array = hull_tbl["w"][i]
		var tbl_w: Dictionary = w_tbl[tbl_entry[0]]
		var expected_arc: String = str(tbl_entry[1])
		var expected_r: int = int(round(float(w["r"])))
		var expected_opt: int = int(round(float(w["opt"])))
		expected_max_hex = maxi(expected_max_hex, expected_r)

		# Compare range against tables.json (no range refits fitted on these base hulls)
		check(expected_r == int(round(float(tbl_w["r"]))),
			"%s weapon %s range matches tables.json (%d vs %d)" % [tpl, w["id"], expected_r, int(round(float(tbl_w["r"])))])
		check(int(dw["max_range"]) == expected_r and int(dw["opt_range"]) == expected_opt,
			"%s weapon %s drawn range/opt (%d/%d) equals rules (%d/%d)" % [tpl, w["id"], int(dw["max_range"]), int(dw["opt_range"]), expected_r, expected_opt])
		check(absf(float(dw["radius_px"]) - float(expected_r) * px_per_hex) < 0.5,
			"%s weapon %s drawn radius scales linearly on shared hex grid" % [tpl, w["id"]])
		check(absf(float(dw["opt_radius_px"]) - float(expected_opt) * px_per_hex) < 0.5,
			"%s weapon %s optimal arc scales linearly on shared hex grid" % [tpl, w["id"]])

		# Compare drawn cone angle against rules.gd _in_arc_angle across all 360 degrees
		var mismatch := _arc_degree_mismatch(dw, expected_arc, false)
		check(mismatch.is_empty(), "%s weapon %s (%s) drawn arc matches rules.gd _in_arc_angle (%s)" % [tpl, w["id"], expected_arc, mismatch])

		# Flak must draw as full 360 deg point-defence ring at its real range (2 hexes)
		if w["k"] == "flak":
			check(dw["all_round"] and int(dw["max_range"]) == int(round(float(tbl_w["r"]))),
				"%s flak draws as full %d-hex all-round point-defence ring" % [tpl, int(round(float(tbl_w["r"])))])

	# Verify shared concentric hex rings
	check(int(geom["max_hex"]) == expected_max_hex, "%s shared hex scale max (%d) matches furthest weapon (%d)" % [tpl, int(geom["max_hex"]), expected_max_hex])
	check(geom["rings"].size() == expected_max_hex, "%s draws %d concentric hex rings" % [tpl, expected_max_hex])
	for ring: Dictionary in geom["rings"]:
		check(absf(float(ring["radius_px"]) - float(ring["hex"]) * px_per_hex) < 0.5,
			"%s hex ring %d lies on exact shared scale" % [tpl, int(ring["hex"])])

	# Verify Fore + Flank 30-60 deg overlap wedges
	var overlaps: Array = geom["overlaps"]
	if spec["expect_overlap"]:
		check(overlaps.size() == 2, "%s computes both Fore+Starboard and Fore+Port overlap wedges (got %d)" % [tpl, overlaps.size()])
		for ov: Dictionary in overlaps:
			var lo := int(round(minf(absf(float(ov["start_deg"])), absf(float(ov["end_deg"])))))
			var hi := int(round(maxf(absf(float(ov["start_deg"])), absf(float(ov["end_deg"])))))
			check(lo == 30 and hi == 60, "%s overlap wedge spans exact 30-60 deg (got %d-%d)" % [tpl, lo, hi])
	else:
		check(overlaps.is_empty(), "%s has no false overlap wedges (got %d)" % [tpl, overlaps.size()])

	# Verify armament rows have labelled figures matching rules (no unlabelled raw numbers)
	var rows := yard._live_stats.find_children("*", "Control", true, false).filter(func(n): return n.has_meta("yard_weapon_row"))
	check(rows.size() == weapons.size(), "%s has %d labelled armament rows" % [tpl, weapons.size()])
	for i in mini(rows.size(), weapons.size()):
		var w: Dictionary = weapons[i]
		var summary: Dictionary = rows[i].get_meta("weapon_summary")
		var line: String = str(summary["summary_line"])
		var fx: Dictionary = derived.get("fx", {}) if derived.get("fx") is Dictionary else {}
		var standing_mult: float = float(derived["dmg"])
		if str(w["arc"]) in ["P", "S"]: standing_mult += float(C.z0(fx.get("broadPct")))
		if str(w["k"]) == "lance": standing_mult += float(C.z0(fx.get("lancePct")))
		if str(w["k"]) == "torp": standing_mult += float(C.z0(fx.get("torpPct")))
		if str(w["arc"]) == "F": standing_mult += float(C.z0(fx.get("prowPct")))
		check(is_equal_approx(SYTheme.weapon_dmg_mult(derived, w), standing_mult),
			"%s row %d standing multiplier matches rules (%.3f vs %.3f)" % [tpl, i, SYTheme.weapon_dmg_mult(derived, w), standing_mult])
		var expected_per_shot: float = float(w["dmg"]) * standing_mult
		var expected_volley: String = C.numstr(snappedf(float(w["shots"]) * expected_per_shot, 0.1))
		# issue 3352 run 4: the row prints the hit at best range, held to the battle's HIT_FLOOR..HIT_CAP (Astra: 99% was allowed)
		var expected_hit: int = int(summary["best_hit"])
		check(expected_hit >= int(rules.HIT_FLOOR) and expected_hit <= int(rules.HIT_CAP), "%s row %d hit %d%% inside the battle limits" % [tpl, i, expected_hit])
		check(line.contains(expected_volley + " dmg"), "%s row %d labels volley damage (%s)" % [tpl, i, line])
		check(line.contains("Range %d" % int(round(float(w["r"])))), "%s row %d labels range (%s)" % [tpl, i, line])
		check(line.contains("%d%% hit at %d" % [expected_hit, int(summary["opt_range"])]), "%s row %d labels hit %% at best range (%s)" % [tpl, i, line])
		if tpl == "cathedral" and w["id"] == "lance":
			check(line.contains("60% shield pierce"), "cathedral Oath lance labels 60% shield pierce (not armor pierce): " + line)
		if tpl == "cathedral" and w["id"] == "flak":
			check(line.contains("3x vs wings") and not line.contains("wings/torp"),
				"cathedral Spark flak labels 3x vs wings (never wings/torp): " + line)
			var tip_s: String = str(summary["tooltip"])
			check(tip_s.contains("Vs wings: 3x damage") and tip_s.contains("Point defense: %d intercepts a round" % int(rules.PD_INTERCEPTS)) and not tip_s.contains("fighters and torpedoes"),
				"cathedral Spark flak tooltip separates wings damage multiplier from torpedo/rocket interception: " + tip_s.replace("\n", " | "))
	if bool(spec.get("expect_two_hex", false)):
		check(bool(geom.get("nominal_two_hex", false)), "%s marks diagram as nominal range for two-hex hull" % tpl)

	# Verify stat tiles match derived/tables values (specifically ARMOR 30% on cathedral, never 20%)
	var tiles := _stat_tiles(yard)
	check(tiles.get("ARMOR", "") == C.pct(derived["armor"]), "%s ARMOR tile equals rules (%s)" % [tpl, tiles.get("ARMOR", "")])
	# Issue 4030 R2: SPEED reads once, on its compare track (no SPEED chip).
	check(not tiles.has("SPEED") and yard._tracks["speed"]["now"].text == C.numstr(derived["speed"]),
		"%s SPEED reads once, on its track, equal to rules (%s)" % [tpl, yard._tracks["speed"]["now"].text])
	check(tiles.get("TURNS", "") == C.numstr(derived["turns"]), "%s TURNS tile equals rules (%s)" % [tpl, tiles.get("TURNS", "")])
	check(tiles.get("COMMAND", "") == C.numstr(hull_tbl["cp"]), "%s COMMAND tile equals rules (%s)" % [tpl, tiles.get("COMMAND", "")])
	if spec.has("expect_armor"):
		check(tiles.get("ARMOR", "") == spec["expect_armor"], "%s ARMOR tile is exact %s (got %s)" % [tpl, spec["expect_armor"], tiles.get("ARMOR", "")])


func _verify_shared_variant_pins() -> void:
	var cases := [
		{
			"tpl": "i_song_w",
			"points": {
				"0_pulsar_F": [[0.985, 0.269]],
				"1_pulsar_F": [[0.985, 0.73]],
				"2_turret_T": [[0.639, 0.5]],
			},
			"recovered": {1: [Vector2(0.639, 0.5)]},
		},
		{
			"tpl": "c_hulk_g",
			"points": {
				"0_turret_T": [[0.817, 0.604], [0.817, 0.562]],
				"1_turret_T": [[0.313, 0.509], [0.313, 0.469]],
			},
			"recovered": {2: [Vector2(0.817, 0.604), Vector2(0.817, 0.562), Vector2(0.313, 0.509), Vector2(0.313, 0.469)]},
		},
		{
			"tpl": "h_vanguard_g",
			"points": {
				"0_turbo_T": [[0.717, 0.262], [0.717, 0.223]],
				"1_turbo_T": [[0.717, 0.777], [0.717, 0.738]],
				"2_ion_F": [[0.961, 0.5]],
			},
			"recovered": {3: [Vector2(0.961, 0.5)]},
		},
		{
			"tpl": "vs_penitent_l",
			"points": {
				"0_battery_P": [[0.604, 0.226], [0.518, 0.222], [0.432, 0.217], [0.346, 0.211]],
				"1_battery_S": [[0.604, 0.774], [0.518, 0.778], [0.432, 0.783], [0.346, 0.789]],
				"2_lance_F": [[0.915, 0.5]],
			},
			"recovered": {
				0: [Vector2(0.915, 0.5)],
				2: [
					Vector2(0.604, 0.226), Vector2(0.518, 0.222), Vector2(0.432, 0.217), Vector2(0.346, 0.211),
					Vector2(0.604, 0.774), Vector2(0.518, 0.778), Vector2(0.432, 0.783), Vector2(0.346, 0.789),
				],
			},
		},
		{
			"tpl": "b_razor_e",
			"points": {
				"0_tendril_T": [[0.661, 0.059], [0.661, 0.941], [0.474, 0.135], [0.473, 0.9], [0.304, 0.218], [0.304, 0.797]],
				"1_tendril_F": [[0.917, 0.341]],
				"2_bioplasma_F": [[0.917, 0.668]],
			},
			"recovered": {1: [Vector2(0.917, 0.668)]},
		},
	]
	var box := Rect2(Vector2.ZERO, Vector2(1148.0, 972.0))
	for spec: Dictionary in cases:
		var tpl: String = str(spec["tpl"])
		var hull := Node3D.new()
		var pts_map: Dictionary = spec["points"]
		for label: String in pts_map:
			var coords: Array = pts_map[label]
			for ci in coords.size():
				var uv: Array = coords[ci]
				var marker := Node3D.new()
				marker.name = "hp_w%s_%d" % [label, ci]
				marker.position = Vector3((float(uv[0]) - 0.5) * 20.0, 1.0, (float(uv[1]) - 0.5) * 10.0)
				hull.add_child(marker)
		var weapons: Array = C.derive(C.newShip(tpl))["weapons"]
		var pins := YardPortrait.pins_of(hull, Vector3.ZERO, 20.0, 0.5, weapons)
		var outline := YardPortrait.pins_of(null, Vector3.ZERO, 1.0, 0.5, weapons)
		hull.free()
		var recovered: Dictionary = spec["recovered"]
		for slot: int in recovered:
			var want: Array = recovered[slot]
			var got: Array = pins.get(slot, [])
			var same_want: bool = got.size() == want.size()
			if same_want:
				for wi in want.size():
					if not (got[wi] as Vector2).is_equal_approx(want[wi] as Vector2):
						same_want = false
						break
			var in_bounds := not got.is_empty()
			for p: Vector2 in got:
				if p.x < 0.01 or p.x > 0.99 or p.y < 0.01 or p.y > 0.99:
					in_bounds = false
					break
			var out_pins: Array = outline.get(slot, [])
			var same_outline: bool = got.size() == out_pins.size()
			if same_outline:
				for oi in out_pins.size():
					if not (got[oi] as Vector2).is_equal_approx(out_pins[oi] as Vector2):
						same_outline = false
						break
			check(same_want and in_bounds and not same_outline,
				"%s slot %d recovers real non-outline pins %s (got %s)" % [tpl, slot, want, got])
		var has_col: bool = weapons.any(func(g: Dictionary) -> bool: return not (str(g["arc"]) in ["P", "S"]))
		var ship_rect := ShipyardDiagram.bay_ship(box.size, has_col, 1.0)
		var rows := ShipyardDiagram.pin_layout(weapons, pins, box, ship_rect, 1.0)
		check(rows.size() == weapons.size(), "%s pin_layout returns %d rows (got %d)" % [tpl, weapons.size(), rows.size()])
		for i in rows.size():
			var card_i: Rect2 = rows[i]["card"]
			check(box.encloses(card_i) and not card_i.intersects(ship_rect),
				"%s pin_layout card %d fits inside bay clear of ship (%s)" % [tpl, i, card_i])
			for j in i:
				var card_j: Rect2 = rows[j]["card"]
				check(not card_i.intersects(card_j),
					"%s pin_layout cards %d and %d do not overlap (%s vs %s)" % [tpl, j, i, card_j, card_i])


func _arc_degree_mismatch(dw: Dictionary, arc: String, chaser: bool) -> String:
	for deg in range(-180, 180):
		var rules_ok: bool = rules._in_arc_angle(float(deg), arc)
		if not rules_ok and chaser:
			rules_ok = rules._wide_fixed_arc(float(deg), arc)
		var drawn_ok: bool = bool(dw["all_round"]) or (float(deg) >= float(dw["start_deg"]) - 0.01 and float(deg) <= float(dw["end_deg"]) + 0.01)
		if rules_ok != drawn_ok:
			return "deg=%d rules=%s drawn=%s [%.1f..%.1f]" % [deg, str(rules_ok), str(drawn_ok), float(dw["start_deg"]), float(dw["end_deg"])]
	return ""


func _stat_tiles(yard: Yard) -> Dictionary:
	var out := {}
	for p in yard.find_children("*", "Control", true, false):
		if not p.has_meta("yard_stat_tile"):
			continue
		var labels := p.find_children("*", "Label", true, false)
		if labels.size() >= 2:
			out[str(p.get_meta("yard_stat_tile"))] = str(labels[1].text)
	return out


func _find_chaser_mod() -> String:
	for id in C.MODULES.keys():
		var fx = C.MODULES[id].get("fx")
		if fx is Dictionary and C.jt(fx.get("chaser")):
			return str(id)
	return ""


func _pick_ship(yard: Yard, uid: String) -> void:
	for b in yard.find_children("*", "Button", true, false):
		if b.get_meta("yard_ship", "") == uid:
			b.pressed.emit()
			return


func _click_tab(yard: Yard, tab_id: String) -> void:
	for b in yard.find_children("*", "Button", true, false):
		if b.get_meta("yard_tab", "") == tab_id:
			b.pressed.emit()
			return


func _yard() -> Yard:
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion():
			return child
	return null


func _snapshot() -> String:
	return C.save_text() + "|" + str(C.rng.rng_s) + "|" + str(C.UID)


func _frames() -> void:
	for i in 5:
		await process_frame


func check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + message)
