extends SceneTree
## Issue #4054 (Wave 2 UI Craft Polish Pass, Blind Arm C, Neon):
## Focused headless regression check verifying Bucket A & Bucket B fixes across
## Battle HUD/input, Shipyard, Fleet Manifest, Campaign Map, Admiral Desk, Debrief and Wreck Ledger.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const Manifest := preload("res://ui/campaign/fleet_manifest.gd")
const WreckLedger := preload("res://ui/campaign/wreck_ledger.gd")
const DebriefLedger := preload("res://ui/campaign/debrief_ledger.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const ShipSections := preload("res://ui/battle/ship_section_state.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const PlateLayer := preload("res://ui/battle/ship_plate_layer.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails := 0
var passed := 0


func _initialize() -> void:
	GUARD.arm(self, "ui_craft_4054_check", 240.0)
	_run.call_deferred()


func check(ok: bool, msg: String) -> void:
	if ok:
		passed += 1
		print("PASS: " + msg)
	else:
		fails += 1
		printerr("FAIL: " + msg)


func frames(n := 4) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	await _check_battle()
	await _check_shipyard_and_manifest()
	await _check_map_and_desk()
	await _check_debrief_and_wreck()
	StaticCaches.clear_all()
	print("UI Craft 4054: %d passed, %d failed" % [passed, fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- 1. Battle HUD & Input
func _check_battle() -> void:
	# Brace SVG is a shield (not double chevrons), ENG HIT, compact plate avoid rect, Ability key U
	var brace_svg := FileAccess.get_file_as_string("res://ui/battle/icons/h5/brace.svg")
	check(brace_svg.contains("C26 22") and not brace_svg.contains("L16 17 L26 8"),
		"B4: brace.svg is a distinct shield icon")
	var broken_u := {
		"sec": {
			"prow": {"hp": 20, "max": 20, "broken": false},
			"mid": {"hp": 20, "max": 20, "broken": false},
			"eng": {"hp": 0, "max": 20, "broken": true},
		},
		"weapons": [], "shMax": 0.0, "shieldOff": false,
	}
	var secs := ShipSections.read(broken_u)
	check(secs.size() == 3 and secs[2]["cell"] == "ENG HIT",
		"B2: broken engine section uses ENG HIT")
	var pl := PlateLayer.new()
	root.add_child(pl)
	var hull_box := Rect2(100, 100, 80, 40)
	pl.set_ship("s1", Vector2(140, 120), {"name": "Ship", "friend": true, "hull_fraction": 0.9, "sections": [], "disabled": false, "crippled": false, "spent": false}, false, 150.0, 1.0, 1, hull_box)
	check(pl.plates["s1"].avoid == hull_box, "A8: compact ship plate retains hull avoid rect")
	pl.queue_free()
	check(Ledger.ORDER_KEYS.get("ability", "") == "U", "B4: Focus fire / ability bound to non-conflicting key U")

	# Live battle scene checks
	var b = BattleScene.instantiate()
	b.args = {"scenario": "s1", "no_tips": true}
	root.add_child(b)
	var deadline := Time.get_ticks_msec() + 15000
	while (b.api == null or b.warming) and Time.get_ticks_msec() < deadline:
		await process_frame
	b._end_opening()
	while not b._can_act() and Time.get_ticks_msec() < deadline:
		await process_frame
	await frames(4)
	check(b.CALLED_NAME["prow"] == "PROW" and b.CALLED_NAME["mid"] == "MID" and b.CALLED_NAME["eng"] == "ENG",
		"B2: CALLED_NAME aligned with PROW / MID / ENG")

	# One enemy ship, one name across plate & view
	var eid := ""
	for u in b.V["units"]:
		if u["side"] == "enemy" and not u["dead"] and not u["squadron"]:
			eid = str(u["id"])
			check(str(b._plate_state[eid]["name"]) == str(u["name"]),
				"B2: enemy plate name matches unit display name (%s)" % str(u["name"]))
			break

	# Layered Esc & empty-space click preserve planned shot
	if b.sel == "":
		for u in b.V["units"]:
			if u["side"] == "player" and not u["dead"] and not u["squadron"]:
				b.select(str(u["id"]), "roster")
				await frames(3)
				break
	check(eid != "" and b.sel != "", "A1 fixture: battle has living player (%s) and enemy (%s)" % [str(b.sel), eid])
	if eid != "" and b.sel != "":
		var su = b.api.unit(b.sel)
		var eu = b.api.unit(eid)
		if su != null and eu != null:
			var rules = b.api.R
			var sq := int(su["q"])
			var sr := int(su["r"])
			var sf := int(su["facing"])
			var placed := false
			for d_step: int in [3, 4, 2]:
				for df: int in [0, 1, 5, 2, 4, 3]:
					var dir: Array = rules.DIRS[(sf + df) % 6]
					var nq: int = sq + d_step * int(dir[0])
					var nr: int = sr + d_step * int(dir[1])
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
			var aimed_before: bool = b.target == eid and not b.aims.is_empty()
			check(aimed_before and b.hud.is_target_pinned(),
				"A1: enemy click pins card and plans shot (placed=%s target=%s aims=%d pinned=%s)" % [str(placed), str(b.target), b.aims.size(), str(b.hud.is_target_pinned())])
			b._on_key(KEY_ESCAPE)
			await frames(3)
			check(not b.hud.is_target_pinned() and b.target == eid and not b.aims.is_empty(),
				"A1: 1st Esc closes only pinned card and keeps planned shot intact")
			# Re-pin and click empty space
			b.hover = Vector2i(int(b.VU[eid]["q"]), int(b.VU[eid]["r"]))
			b._on_click()
			await frames(3)
			check(b.hud.is_target_pinned(), "A1: re-clicking enemy re-pins card")
			b.hover = Vector2i(99999, 99999)
			b._on_click()
			await frames(3)
			check(not b.hud.is_target_pinned() and b.target == eid and not b.aims.is_empty(),
				"A1: clicking empty space closes only pinned card and keeps planned shot intact")
			# 2nd Esc clears plan
			b._on_key(KEY_ESCAPE)
			await frames(3)
			check(b.target == "" and b.aims.is_empty(), "A1: 2nd Esc clears planned shot")

			# Enemy float callout tint & plate attachment
			b._float(eid, "Engines destroyed", Color("#f0b35a"), -36.0)
			b._float_step(0.1)
			var flt_lbl: Label = b.floats[-1]["lbl"]
			check(flt_lbl.get_theme_color("font_color").is_equal_approx(GS.NEM),
				"A7: enemy section-loss float uses enemy red tint (GS.NEM)")

	# Edge guides clear pinned target card and enforce minimum spacing
	if eid != "":
		b._hud_pin_target(b._ship_card_info(eid), Vector2(960, 540), Rect2(940, 520, 40, 40))
		await frames(2)
		var card_rects: Array = b.hud.target_card.visible_rects()
		if not card_rects.is_empty():
			var cr: Rect2 = card_rects[0]
			var g1 := {"at": cr.get_center(), "dir": Vector2.RIGHT, "count": 2, "objective": false}
			var g2 := {"at": Vector2(1890, 400), "dir": Vector2.RIGHT, "count": 1, "objective": false}
			var g3 := {"at": Vector2(1890, 405), "dir": Vector2.RIGHT, "count": 3, "objective": false}
			var guides: Array[Dictionary] = [g1, g2, g3]
			b.hud.set_edge_guides(guides)
			var resolved: Array[Dictionary] = b.hud.resolved_edge_guides()
			var hits_card := false
			for g in resolved:
				var r := Rect2((g.at as Vector2) - Vector2.ONE * float(g.radius), Vector2.ONE * float(g.radius) * 2.0)
				if cr.intersects(r):
					hits_card = true
			var min_dist := INF
			for i in resolved.size():
				for j in range(i + 1, resolved.size()):
					min_dist = minf(min_dist, (resolved[i].at as Vector2).distance_to(resolved[j].at as Vector2))
			check(not hits_card and min_dist >= float(b.hud.s(44)) - 0.5,
				"A8: edge guides clear pinned card and enforce min spacing (min_dist=%.1f)" % min_dist)
		b._hud_unpin_target()

	# Pause menu scrim, dividers, lowercase UI scale, Top-down view status
	b._open_menu()
	await frames(3)
	var scrim: ColorRect = b.hud.menu_block.find_child("menu_scrim", true, false) if b.hud.menu_block != null else null
	check(scrim != null and scrim.color.a >= 0.5 and not b.hud.plates_root.visible,
		"B4: pause menu shows 50%+ dark scrim and hides floating nameplates")
	var m_vbox: Node = b.hud.menu.find_child("menu_scroll", true, false).get_child(0)
	var divs := 0
	var has_scale_low := false
	var has_topdown := false
	for ch in m_vbox.get_children():
		if str(ch.name).begins_with("menu_divider"):
			divs += 1
		elif ch is Button:
			if str((ch as Button).text) == "UI scale: normal":
				has_scale_low = true
			if str((ch as Button).text).begins_with("Top-down view: off (T)"):
				has_topdown = true
	check(divs >= 2 and has_scale_low and has_topdown,
		"B4: pause menu has %d dividers, lowercase UI scale, and Top-down view state" % divs)
	b.hud.hide_menu()
	await frames(2)
	check(b.hud.plates_root.visible, "B4: closing pause menu restores floating nameplates")

	# Turn panel fixed height (no 6 px jump on enemy turn) + label font on OUT OF RANGE + Battle log damage tail
	b.hud.ledger.ensure_layout()
	var top_h_player := (b.hud.ledger.blockers[0] as Rect2).size.y
	b.hud.set_phase("enemy", "[b]ENEMY TURN[/b]  ·  Meridian  ·  ship 1 of 2", 0.5, {"name": "Cordon", "cls": "Destroyer", "weapons": PackedStringArray()})
	b.hud.ledger.ensure_layout()
	var top_h_enemy := (b.hud.ledger.blockers[0] as Rect2).size.y
	check(absf(top_h_player - top_h_enemy) < 1.0,
		"A8: top-left turn panel keeps stable height across player/enemy turn (%.1f vs %.1f)" % [top_h_player, top_h_enemy])
	var trimmed_log: String = b.hud.ledger._trim_log_entry("Meridian Dreadnought fires Heavy Macro Battery at Reliant: 24 hull, critical.", b.hud.ledger.f_body, 17.0, 260.0)
	check(trimmed_log.ends_with("24 hull, critical."), "B4: battle log trimming preserves damage type at end (%s)" % trimmed_log)
	# Terrain legend colon
	b.hud.set_legend("Test", "", [["Asteroids", "#888888", "Blocks fire."]])
	b.hud.legend_open = true
	b.hud._draw_legend()
	var leg_rtl: Array = b.hud.legend.find_children("*", "RichTextLabel", true, false)
	check(leg_rtl.any(func(r): return (r as RichTextLabel).get_parsed_text().contains("Asteroids: Blocks fire.")),
		"A9: terrain legend includes colon after terrain name")

	b.quitting = true
	b.queue_free()
	await frames(4)


# ---------------------------------------------------------------- 2. Shipyard & Fleet Manifest
func _check_shipyard_and_manifest() -> void:
	var C := Campaign.new()
	check(C.load_tables().is_empty(), "Shipyard: tables load")
	C.fixed_clock = true
	C.seed_rng(4054)
	C.newRun("vex", "voidsworn")
	C.RUN["credits"] = 800
	C.RUN["cpCap"] = 12
	C.RUN["inventory"] = ["prow"]
	var flag: Dictionary = C.flagshipOf()
	flag["yard_sections"] = {"prow": {"hp": 0.0, "max": 40.0, "broken": true}}
	var stop := {"id": "SY-4054", "type": "shipyard", "stock": {"hulls": ["warden"], "cap": [], "mods": ["prow"], "sold": []}}
	C.shipyardScreen(stop)
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui._rescale()
	ui.render()
	await frames(6)
	var yard: Yard = ui.page_box.find_children("*", "MarginContainer", true, false).filter(func(n): return n is Yard)[0]
	var tab_x_full: float = (yard._tab_buttons["drydock"] as Button).global_position.x
	var repair_btn_full: Button = yard.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "repair")[0]
	check(yard.find_children("*", "Button", true, false).any(func(b): return b.text == "Fit refit")
		and yard.find_children("*", "Button", true, false).any(func(b): return b.text == "Full specs")
		and yard.find_children("*", "Button", true, false).any(func(b): return b.text.begins_with("Refit hold (")),
		"B3: SHIP ORDERS and header buttons use sentence case")
	# Inject damage, refresh shipyard actions (A11), check header stability (A2) and currency on repair button (B3)
	var max_hp := float(C.derive(flag)["maxHp"])
	flag["hp"] = floor(max_hp * 0.25)
	C.shipyardScreen(stop)
	ui.render()
	await frames(6)
	yard = ui.page_box.find_children("*", "MarginContainer", true, false).filter(func(n): return n is Yard)[0]
	var tab_x_dmg: float = (yard._tab_buttons["drydock"] as Button).global_position.x
	check(absf(tab_x_full - tab_x_dmg) < 1.0,
		"A2: shipyard tabs do not shift sideways when toggling repaired/damaged (%.1f vs %.1f)" % [tab_x_full, tab_x_dmg])
	var repair_btn: Button = yard.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "repair")[0]
	check(not repair_btn.disabled and repair_btn.text.contains("hull · ") and repair_btn.text.ends_with(" cr"),
		"B3/A11: damaged repair button is enabled and includes currency (%s)" % repair_btn.text)
	check(yard.repair_all.text.begins_with("Repair entire fleet for ") and yard.repair_all.tooltip_text.contains("credits"),
		"B3: fleet repair button preserves truth_pass label and quotes credits on tooltip (%s)" % yard.repair_all.text)

	# Broker compare strip + hide DamagePill + FLEET CP caption
	var buy_btn: Button = yard.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "buyHull")[0]
	var dp: Control = yard.find_child("DamagePill", true, false)
	check(dp != null and dp.visible, "B3: DamagePill visible on damaged owned ship at rest")
	buy_btn.mouse_entered.emit()
	await frames(2)
	var sub_lbl: Label = yard.find_child("InspectorSubtitle", true, false)
	check(sub_lbl != null and sub_lbl.text.begins_with("Comparing ") and sub_lbl.text.contains(" with " + str(flag["name"])),
		"B3: Broker compare shows 'Comparing <offer> with <ship>' (%s)" % (sub_lbl.text if sub_lbl != null else "null"))
	check(dp != null and dp.modulate.a < 0.05, "B3: DamagePill hides during Broker offer preview")
	check(yard.find_child("Strip_FLEET CP", true, false) != null, "B3: CP delta gauge labeled FLEET CP")
	buy_btn.mouse_exited.emit()
	await frames(2)
	check(dp != null and dp.modulate.a > 0.95, "B3: DamagePill restores when leaving Broker offer")

	# CREDITS baseline + divider; TURNS tooltip strictly below stat row clear of ARMOR
	check(yard.find_child("FundsDivider", true, false) != null and yard._funds["caption"].get_parent() == yard._funds["now"].get_parent(),
		"B3: CREDITS label and value share one baseline under a divider")
	var turns_tile: Control = yard._tiles["TURNS"]["tile"]
	var armor_tile: Control = yard._tiles["ARMOR"]["tile"]
	turns_tile.mouse_entered.emit()
	await frames(2)
	var hover_card: Control = yard.find_child("RowHoverCard", true, false)
	check(hover_card != null and hover_card.visible and not hover_card.get_global_rect().intersects(armor_tile.get_global_rect())
		and hover_card.get_global_rect().position.y >= turns_tile.get_global_rect().end.y - 1.0,
		"B3: TURNS tooltip sits below stat row, clear of ARMOR")
	turns_tile.mouse_exited.emit()

	# Weapon tooltip: US spelling, degree symbol, true minus, space before (always, bold BBCode
	var w_info := SYTheme.weapon_summary(C, C.derive(flag), {"n": "Test PD", "k": "flak", "arc": "T", "r": 5, "opt": 3, "acc": 80, "fall": 10, "shots": 2, "dmg": 4, "vsSq": 3.0})
	var tip_s: String = w_info["tooltip"]
	check(tip_s.contains("Point defense:") and not tip_s.contains("Point defence")
		and tip_s.contains("360°") and tip_s.contains("−10%/hex out to 5 (always ") and str(w_info["tooltip_bb"]).contains("[b]Volley:[/b]"),
		"A9/B1/B3: weapon tooltip uses US defense, degree symbol, true minus, space before (always, bold stats first")

	# Fleet Manifest: 12 px right gutter, Starboard flank 1 line, low-hull bar warning color
	C.act("yardFleet", "")
	ui.render()
	await frames(4)
	var mf: Control = ui.page_box.find_child("FL5", true, false)
	var gutter: MarginContainer = mf.find_child("SpecGutter", true, false) if mf != null else null
	var hull_meter_host: Control = mf.find_child("SpecHullMeter", true, false) if mf != null else null
	var bar_col: Color = hull_meter_host.get_child(0).get_meta("meter_color", Color.WHITE) if hull_meter_host != null and hull_meter_host.get_child_count() > 0 else Color.WHITE
	check(gutter != null and gutter.get_theme_constant("margin_right") >= ui.px(12) and bar_col.is_equal_approx(GS.HULL_LOW),
		"A10: Fleet Manifest adds 12 px right scrollbar gutter and passes low-hull red to large hull bar")
	var stbd_ok := true
	for l: Label in mf.find_children("*", "Label", true, false):
		if l.text == "Starboard flank":
			stbd_ok = stbd_ok and l.autowrap_mode == TextServer.AUTOWRAP_OFF and l.get_line_count() <= 1
	check(stbd_ok, "A10: Fleet Manifest keeps 'Starboard flank' on one line")

	ui.queue_free()
	await frames(4)


# ---------------------------------------------------------------- 3. Campaign Map & Admiral Desk
func _check_map_and_desk() -> void:
	var C := Campaign.new()
	C.load_tables()
	C.fixed_clock = true
	C.persist_on = false
	C.seed_rng(4054)
	C.newRun("vex", "voidsworn")
	# Give ships different digit counts (55 / 55 vs 135 / 135) to verify fleet health bar alignment (A6)
	C.RUN["fleet"][0]["hp"] = 120.0
	C.RUN["fleet"].append(C.newShip("warden"))
	C.RUN["fleet"][1]["hp"] = 40.0
	C.mapScreen()
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.use_3d_map = false
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui.bind(C)
	await frames(6)
	var bars := ui._rail_host.find_children("FleetHullBar", "Control", true, false)
	var bx0 := (bars[0] as Control).global_position.x if bars.size() >= 1 else -1.0
	var bx1 := (bars[1] as Control).global_position.x if bars.size() >= 2 else -2.0
	check(bars.size() >= 2 and absf(bx0 - bx1) < 0.5,
		"A6: Campaign Map fleet health bars align to exact same x across 2-digit and 3-digit hull rows (n=%d x0=%.1f x1=%.1f)" % [bars.size(), bx0, bx1])
	var link_btns := ui._rail_host.find_children("*", "Button", true, false).filter(func(b): return b.has_meta("link_cue"))
	check(link_btns.size() >= 2, "B5: quiet map links (Refits, Route details) carry subtle chevron/hover cues")

	# Admiral Desk: Level 8 Evolution available + Lineage link, Tamsa NBSP, no "before rounding", benched XP copy, Glasswrights side silhouettes
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["stats"]["runs"] = 2
	C.META["mastery"]["vex"] = float(C.masteryThresholds("vex").back()) + 10.0
	C.act("newRunScreen")
	C.act("pickFaction", "voidsworn")
	C.act("pickAdmiral", "vex")
	ui.render()
	await frames(4)
	var to_go: Label = ui.page_box.find_child("MasteryToGo", true, false)
	var evo_link: Button = ui.page_box.find_child("EvolutionLineageLink", true, false)
	check(to_go != null and to_go.text == "Evolution available" and evo_link != null and evo_link.text == "Lineage",
		"B7: pending Level 8 Command evolution shows 'Evolution available' + Lineage link")
	var all_desk_txt := "\n".join(PackedStringArray(ui.page_box.find_children("*", "Label", true, false).map(func(l): return (l as Label).text)))
	check(not all_desk_txt.contains("before rounding"), "B7: 'before rounding' dev phrasing removed from Sunward battle rule")
	check(all_desk_txt.contains("Benched admirals earn 25% XP") and not all_desk_txt.contains("Shadow: 25%"),
		"B7: bench XP copy reads 'Benched admirals earn 25% XP'")
	check(CampaignUI._bind_short_tokens("Squadron hull +25%.").contains("\u00a0+25%."),
		"B7: Tamsa '+25%.' bound with non-breaking space against orphan wrap")
	# Glasswrights side-profile silhouettes
	for code in ["I11_37", "I14_23", "I15_11", "I16_11"]:
		var img := Image.load_from_file(ProjectSettings.globalize_path("res://ui/battle/icons/ships/%s.png" % code))
		check(img != null and img.get_width() == 256 and float(img.get_width()) / maxf(1.0, float(img.get_height())) >= 1.5,
			"B7: Glasswrights %s silhouette is crisp side-profile (%dx%d)" % [code, img.get_width() if img != null else 0, img.get_height() if img != null else 0])

	ui.queue_free()
	await frames(4)


# ---------------------------------------------------------------- 4. Debrief & Wreck Ledger
func _check_debrief_and_wreck() -> void:
	var C := Campaign.new()
	C.load_tables()
	C.fixed_clock = true
	C.persist_on = false
	C.seed_rng(4054)
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["renown"] = 40
	C.META["mastery"]["vex"] = 12.25
	var heirs: Array = C.shadowAdmirals("voidsworn", "vex")
	for i in heirs.size():
		C.META["mastery"][heirs[i]] = 3.25 + i * 1.25
	C.META["heirs"]["voidsworn"] = heirs[0]
	C.newRun("vex", "voidsworn")
	C.RUN["stats"] = {"battles": 4, "elites": 1, "bosses": 0, "kills": 12, "lost": 0}
	C.tel("battle_end", {"kind": "battle", "result": "win", "lost": 0})
	# Force defeat with 0 ships lost & living fleet -> verify A11 copy guard!
	C.endRun(false)
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.use_3d_map = false
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui.bind(C)
	await frames(6)
	var db := ui.debrief
	var db_texts := "\n".join(PackedStringArray(db.find_children("*", "Label", true, false).map(func(l): return (l as Label).text)))
	check(not db_texts.contains("THE FLEET IS LOST") and db_texts.contains("EXPEDITION FAILED"),
		"A11: Debrief defeat copy guard never pairs 'THE FLEET IS LOST' with '0 SHIPS LOST'")
	var tl_leg := db.find_child("TimelineLegend", true, false)
	check(tl_leg != null and tl_leg.find_child("LegendMark_battle", true, false) != null
		and tl_leg.find_child("LegendMark_boss", true, false) != null and tl_leg.find_child("LegendMark_loss", true, false) != null,
		"B6: Debrief timeline legend draws real marks instead of typed |, O, x")
	check(db_texts.contains("Renown earned this run") and db_texts.contains("Renown in vault"),
		"B6: Debrief includes 'Renown' next to earned and vault totals")
	check(db_texts.contains("ACTIVE FOCUS · 50% XP") and db_texts.contains("25% XP"),
		"B6: Priority Training cards show 50% XP and 25% XP")
	check(not db_texts.contains(".25") and not db_texts.contains(".75"),
		"B6: Debrief rounds fractional XP to at most 1 decimal")

	# Wreck Ledger: CP gauge 7/9 -> 9 cells, 7 lit; solid amber Confirm with Enter inside; refit summary; exact tow hull; uniform radio squares
	C.newRun("vex", "voidsworn")
	C.RUN["fac"] = "corsair"
	C.RUN["credits"] = 300
	C.RUN["inventory"] = []
	var ship := C.newShip("c_raider")
	ship["mods"] = []
	C.RUN["fleet"] = [ship, C.newShip("c_raider"), C.newShip("c_raider"), C.newShip("c_raider"), C.newShip("c_raider")]
	# 5 x 1 CP = 5 CP used, cap = 9; towing a 2 CP hull brings CP to 7 / 9!
	C.RUN["cpCap"] = 9
	C.ensureFlagship()
	var tow_tpl := ""
	for id in C.HULLS:
		if C.HULLS[id].get("fac") == "corsair" and int(C.HULLS[id].get("cp", 0)) == 2 and C.factionGate("corsair", id) == null:
			tow_tpl = id
			break
	if tow_tpl == "":
		tow_tpl = "c_raider"
	var node = C.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	C.RUN["pos"] = node["id"]; C.RUN["curNode"] = node["id"]
	C.rewardFlow({"cfg": {"kind": "battle", "node": node["id"]}, "kills": 2, "rounds": 4, "lost": [], "xp": [],
		"wrecks": [{"name": "Cinder Tooth", "tpl": tow_tpl, "fac": "corsair", "cp": C.HULLS[tow_tpl]["cp"], "cause": "blast", "wk": ["battery"]}]})
	await frames(6)
	var wl: WreckLedger = ui.modal_box.find_child("WreckLedger", true, false)
	check(wl != null, "Wreck Ledger opens")
	if wl != null:
		wl.choose("tow")
		await frames(3)
		var cp_gauge: HBoxContainer = wl.consequence.find_child("CpGauge", true, false)
		var lit_cells := 0
		if cp_gauge != null:
			for ch in cp_gauge.get_children():
				if float(ch.get_meta("t3_fill", 0.0)) > 0.001:
					lit_cells += 1
		var expected_cp := int(round(C.fleetCP() + float(C.HULLS[tow_tpl]["cp"])))
		check(cp_gauge != null and cp_gauge.get_child_count() == 9 and lit_cells == expected_cp,
			"A4: Wreck Ledger CP gauge (%d / 9) draws 9 cells with exactly %d lit" % [expected_cp, lit_cells])
		var th: Vector2i = wl._tow_hull(wl.wrecks[0])
		var tow_stats: Label = wl.consequence.find_child("TowStats", true, false)
		check(tow_stats != null and tow_stats.text.contains("%d / %d hull (35%%)" % [th.x, th.y]),
			"B6: Wreck Ledger tow shows actual arriving hull (%s)" % (tow_stats.text if tow_stats != null else "null"))
		check(wl.confirm.text == "CONFIRM SALVAGE" and wl.confirm.find_child("ConfirmEnterKeycap", true, false) != null,
			"B1/B6: Confirm Salvage uses display caps with [Enter] keycap inside")
		# Check uniform radio squares
		var marks := wl.find_children("Mark", "Control", true, false)
		check(marks.size() >= 2 and (marks[0] as Control).size == (marks[1] as Control).size,
			"B6: Wreck Ledger radio squares are uniform custom-drawn controls")
		# Check 1-line refit summary & no 74 px dead gap
		if wl.choose("mod"):
			await frames(3)
			var eff: Label = wl.consequence.find_child("RefitEffect", true, false)
			var low: Control = wl.consequence.find_child("ConsequenceLow", true, false)
			check(eff != null and not eff.text.is_empty() and low != null and not low.visible and wl.consequence.size.y < float(ui.px(44)),
				"B6: salvage refit shows 1-line effect summary without 74 px dead gap (h=%.1f)" % wl.consequence.size.y)

	ui.queue_free()
	await frames(4)
