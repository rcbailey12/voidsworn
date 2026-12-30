extends SceneTree
## Issue 4158 (Wave 3B Phase 3A-A): the persistent shipyard bench, headless.
##   1. PreviewOp "buyFitMod" is pure (run, save, RNG, UID, stock and the live ship alone) and equals the real purchase.
##   2. The fleet strip stays on both tabs; strip, drawer, bay and inspector never overlap or clip at 1920x1080 and
##      2560x1440 at Normal (1.0) and Larger (1.3), nothing reads under 17 design px, no em dash, no boarding or crew words.
##   3. The ship picked in the strip is the only target of a market fit: every pick rebuilds the offers for it, a ship that
##      cannot take a refit says why, and an order left over from another ship does nothing.
##   4. Hull offers carry their change against the picked ship; C Compare off leaves the figures alone.
##   5. Make flagship runs setFlagship with the confirm cue; both campaign bots count it as a stay action.
##   6. The strip and the refit row work on a screen with no shipyard and no bay (Phase 3A-B, Recovered Refits).
## Pictures (a reviewed GPU checkout, after green checks): add -- --shots DIR.

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const FleetCardStrip := preload("res://ui/campaign/fleet_card_strip.gd")
const ShipOfferCard := preload("res://ui/campaign/ship_offer_card.gd")
const RefitOfferCard := preload("res://ui/campaign/refit_offer_card.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Host := preload("res://main/campaign_host.gd")
const Scene := preload("res://scenes/campaign/campaign_scene.gd")
const Picture := preload("res://tools/picture_provenance.gd")

const SIZES := [Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.15, 1.3]
const TABS := ["drydock", "broker"]

var C := Campaign.new()
var ui: CampaignUI
var fails := 0
var stop := {}

class CueEar extends Node:
	var heard: Array[String] = []
	func play(id: String) -> void: heard.append(id)


func _initialize() -> void: _run.call_deferred()


func _run() -> void:
	var err := C.load_tables()
	if not err.is_empty(): printerr(err); quit(1); return
	C.fixed_clock = true
	_check_preview_pure("vex", "sunward")
	_check_preview_pure("matriarch", "chorus")
	_start()
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	root.content_scale_size = Vector2i.ZERO
	var args := OS.get_cmdline_user_args()
	if "--shots" in args:
		await _capture(args[args.find("--shots") + 1])
	else:
		await _check_layout()
		await _check_r2_visibility_and_stability()
		await _check_six_faction_stress()
		await _check_retarget()
		await _check_hull_offers()
		await _check_flagship()
		await _check_flag_offer()
		_check_bots()
		await _check_without_bay()
	ui.queue_free()
	await _frames()
	UiScale.set_player(1.0)
	preload("res://render/static_caches.gd").clear_all()
	print("Shipyard bench 4158: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


# The flagship is a cruiser (no torpedo tube, no flak), with a long-named ship and enough of a fleet to scroll.
func _start() -> void:
	C.seed_rng(4158)
	C.newRun("vex", "sunward")
	C.RUN["credits"] = 900
	C.RUN["cpCap"] = 60
	C.RUN["cores"] = ["warden"]
	for tpl in ["ascendant", "cathedral", "warden", "harrow"]:
		C.RUN["fleet"].append(C.newShip(tpl))
	C.RUN["fleet"][1]["name"] = "Sunward Martyr of the Ninth Pyre"
	C.flagshipOf()["hp"] = 94.0
	C.modal_d = null
	stop = {"id": "SY-4158", "type": "shipyard", "stock": {"hulls": ["warden", "harrow", "penitent"], "cap": ["c_hulk"],
		"mods": ["prow", "magazine", "flakplus", "chaser"], "sold": []}}
	C.shipyardScreen(stop)


# ---------------------------------------------------------------- 1: the pure projection
func _check_preview_pure(admiral: String, faction: String) -> void:
	C.seed_rng(4158)
	C.newRun(admiral, faction)
	C.RUN["credits"] = 5000
	C.RUN["bio"] = 5000
	for ship in C.RUN["fleet"]:
		ship["hp"] = floorf(float(C.derive(ship)["maxHp"]) * 0.6)
	C.RUN["fleet"][0]["flagOwed"] = 5.0   # a real fit pays this back first; the projection must too, on its copy only
	var yard := {"id": "SY-P", "type": "shipyard", "stock": {"hulls": [], "cap": [], "mods": C.MODULES.keys(), "sold": []}}
	C.modal_d = null
	C.shipyardScreen(yard)
	var before := _snapshot()
	var fits := []
	for ship: Dictionary in C.RUN["fleet"]:
		for slot in yard["stock"]["mods"].size():
			var plan := PreviewOp.plan(C, "buyFitMod", ship["uid"], slot)
			var module: String = yard["stock"]["mods"][slot]
			check(plan["reason"] == C.fitBlock(ship, module), "%s on %s: the plan's reason is fitBlock's" % [module, ship["tpl"]])
			check(plan["rows"][0]["cost"] == C.preview_op("buyMod", "", slot)[0]["cost"], module + " costs its market price")
			if plan["reason"].is_empty():
				fits.append([ship["uid"], slot, plan])
			PreviewOp.fit_changes(C, plan)
			# Nothing in a plan is the live ship: writing all over one leaves the fleet alone.
			var scratch := PreviewOp.plan(C, "buyFitMod", ship["uid"], slot)
			for copy: Dictionary in [scratch["ship"], scratch["entries"][0]["before"]]:
				copy["hp"] = 1.0
				copy["mods"].append("scribble")
				copy["cap"]["callsign"] = "scribble"
	check(_snapshot() == before, "%s: projecting every market refit on every ship changes nothing" % faction)
	check(fits.size() > 10, "%s: plenty of refits fit (%d)" % [faction, fits.size()])
	for bad in [["missing", 0], [C.RUN["fleet"][0]["uid"], -1], [C.RUN["fleet"][0]["uid"], 999]]:
		check(not PreviewOp.plan(C, "buyFitMod", bad[0], bad[1])["reason"].is_empty(), "an unknown ship or offer has a reason: " + str(bad))

	# Each projection is what the purchase does, from the same start.
	var start: Dictionary = C.RUN.duplicate(true)
	for fit in fits:
		C.RUN = start.duplicate(true)
		yard["stock"]["sold"].clear()
		C.modal_d = null
		C.shipyardScreen(yard)
		var purse: String = fit[2]["purse"]
		var funds := float(C.RUN[purse])
		C.act("buyFitMod", "%d:%s" % [fit[1], fit[0]])
		var live: Dictionary = C._ship(fit[0])
		var want: Dictionary = fit[2]["ship"]
		var same: bool = ["hp", "mods", "hpOwed", "flagOwed"].all(func(key): return live.get(key) == want.get(key))
		check(same and funds - float(C.RUN[purse]) == fit[2]["price"], "%s: buying %s matches its projection" % [faction, fit[2]["key"]])
		check(str(PreviewOp._stats(C, live)) == str(PreviewOp._stats(C, want)), "%s: every figure after %s is the projected one" % [faction, fit[2]["key"]])

	C.RUN = start.duplicate(true)
	var uid: String = C.RUN["fleet"][0]["uid"]
	yard["stock"]["sold"].assign([0])
	var gone := PreviewOp.plan(C, "buyFitMod", uid, 0)
	check(gone["sold"] and gone["reason"] == "Refit already sold.", "a sold refit says so")
	yard["stock"]["sold"].clear()
	C.RUN["credits"] = 0
	C.RUN["bio"] = 0
	var broke := PreviewOp.plan(C, "buyFitMod", fits[0][0], fits[0][1])
	check(broke["reason"] == ("Not enough biomass." if faction == "chorus" else "Not enough credits."), "an empty purse says so: " + broke["reason"])
	check(not PreviewOp.fit_changes(C, fits[0][2]).is_empty(), "a fit lists what it changes")


# ---------------------------------------------------------------- 2: every tab, size and scale
func _check_layout() -> void:
	var mods: Array = stop["stock"]["mods"]
	# The second stock once widened the drawer (review round 1: the Targeting reckoner's change read "1000% +1000%").
	for stock in [mods, ["cogitator", "prow", "magazine"]]:
		stop["stock"]["mods"] = stock
		for size in SIZES:
			for scale in SCALES:
				await _resize(size, scale)
				var yard := _yard()
				yard.state["tab"] = "drydock"
				for uid in [C.RUN["fleet"][0]["uid"], C.RUN["fleet"].back()["uid"]]:
					_pick(uid)
					for tab in TABS:
						yard._tab_buttons[tab].pressed.emit()
						await _frames()
						_check_screen(yard, uid, "%s, %s, %dx%d @ %.1f" % [tab, stock[0], size.x, size.y, scale])
	await _resize(Vector2i(1920, 1080), 1.0)
	_check_crit(_yard())
	stop["stock"]["mods"] = mods


# Critical chance is stored in percentage points, armor as a share: the row and the bench both say +10%.
func _check_crit(yard: Yard) -> void:
	var ship: Dictionary = C.RUN["fleet"][1]
	_pick(ship["uid"])
	check(C.derive(ship)["crit"] == 0 and C.MODULES["cogitator"]["fx"]["crit"] == 10, "the fixture ship gains 10 points of critical chance")
	yard._set_tab("drydock")
	yard._offers.hexes[0].pressed.emit()
	var labels := yard._offers.detail.find_children("*", "Label", true, false).map(func(l): return l.text)
	check("10%" in labels and "+10%" in labels, "the Targeting reckoner row reads 10%% +10%% (%s)" % [labels])
	check(yard._delta_stats.text.contains("+10%") and not yard._delta_stats.text.contains("1000%"), "the bench says +10% too: " + yard._delta_stats.text)
	yard._clear_preview(yard._preview_key)
	var row := {"stat_key": "crit", "old": 5.0, "new": 15.0, "delta": 10.0}
	check(yard._change_text(row) == "5% to 15% (+10%)", "a critical change in words: " + yard._change_text(row))
	check(yard._fmt("armor", 0.25) == "25%", "armor still reads its share")


func _check_screen(yard: Yard, uid: String, tag: String) -> void:
	var screen := Rect2(Vector2.ZERO, Vector2(root.size))
	var strip: Rect2 = yard._fleet_scroll.get_global_rect()
	var wide := yard._fleet_scroll is Yard.YardFleetColumn
	var dock := (yard._fleet_column if wide else yard._fleet_dock).get_global_rect()
	var insp: Rect2 = yard._inspector_panel.get_global_rect()
	var is_drydock := yard._active_tab == "drydock"
	check(yard._stage.visible == is_drydock, "%s: 3D bay visibility matches tab (%s)" % [tag, yard._active_tab])
	check(yard._action_well.visible == is_drydock, "%s: Dry Dock ActionWell visibility matches tab (%s)" % [tag, yard._active_tab])
	check(yard._backdrop.visible == not is_drydock, "%s: solid Tier 3 backdrop visibility matches tab (%s)" % [tag, yard._active_tab])
	check(yard._tab_drawer.visible == not is_drydock, "%s: tab drawer visibility matches tab (%s)" % [tag, yard._active_tab])
	var panels := {"inspector": insp}
	if wide:
		panels["fleet"] = dock
		check(yard._fleet_scroll.is_visible_in_tree() and dock.encloses(strip) and dock.end.x <= yard._mid_area.global_position.x,
			tag + ": the fleet column sits left of the work area")
		check(dock.encloses(yard._docked_leave.get_global_rect()) and dock.encloses(yard.repair_all.get_global_rect()),
			tag + ": Leave and fleet repair stay in the column")
	if is_drydock:
		var bay: Rect2 = yard._stage.get_global_rect()
		panels["bay"] = bay
		check(yard._bottom_dock_host == null or not yard._bottom_dock_host.visible, tag + ": bottom dock host hides on drydock")
		if wide:
			check(bay.size.x >= ui.px(860), tag + ": the bay keeps 860 design px")
		else:
			check(yard._fleet_scroll.is_visible_in_tree() and bay.encloses(dock) and dock.encloses(strip), "%s: the strip sits inside the bay (%s in %s)" % [tag, dock, bay])
			check(absf(bay.end.y - dock.end.y) <= ui.px(12), tag + ": the strip runs along the bay's bottom edge")
			check(dock.size.y < bay.size.y * 0.4, "%s: the strip leaves the model most of the bay (%.0f of %.0f)" % [tag, dock.size.y, bay.size.y])
		if not yard._compact:
			var row_w: float = bay.size.x + insp.size.x
			if row_w > 1.0:
				var insp_share: float = insp.size.x / row_w
				var bay_share: float = bay.size.x / row_w
				check(insp_share >= 0.36 and insp_share <= 0.40, "%s: Dry Dock inspector share in 36%%..40%% (%.1f%%)" % [tag, insp_share * 100.0])
				check(bay_share >= 0.60 and bay_share <= 0.64, "%s: Dry Dock 3D bay share in 60%%..64%% (%.1f%%)" % [tag, bay_share * 100.0])
	else:
		var drawer: Rect2 = yard._tab_drawer.get_global_rect()
		panels["drawer"] = drawer
		check(yard._podium == null or yard._podium._vp == null or yard._podium._vp.render_target_update_mode == SubViewport.UPDATE_DISABLED,
			tag + ": 3D bay SubViewport pauses when closed")
		if not wide:
			panels["dock"] = dock
			check(yard._bottom_dock_host != null and yard._bottom_dock_host.visible, tag + ": bottom dock host shows on " + yard._active_tab)
			check(yard._fleet_scroll.is_visible_in_tree() and dock.encloses(strip), "%s: full-width bottom dock holds the fleet strip (%s)" % [tag, dock])
			check(dock.position.y >= drawer.end.y - 1.0 and dock.position.y >= insp.end.y - 1.0,
				"%s: bottom dock sits cleanly below drawer and inspector (dock y=%.1f, drawer end=%.1f, insp end=%.1f)" % [tag, dock.position.y, drawer.end.y, insp.end.y])
			check(dock.size.x >= screen.size.x * 0.85, "%s: bottom dock spans the workspace width (%.0f of %.0f)" % [tag, dock.size.x, screen.size.x])
		if yard._workspace_col != null:
			var ws_h: float = yard._workspace_col.get_global_rect().size.y
			if ws_h > 1.0:
				var col_share: float = insp.size.y / ws_h
				check(col_share >= 0.78, "%s: Broker columns hold >= 78%% of workspace height (%.1f%%, dock=%.0f of %.0f)" % [tag, col_share * 100.0, dock.size.y, ws_h])
	if yard._active_tab == "drydock":
		check(yard._ship_name_lbl.is_visible_in_tree() and yard._ship_name_lbl.text == yard.selected.name.to_upper()
			and yard._offers.is_visible_in_tree(), tag + ": Dry Dock offers name the picked ship")
	# Issue 4299: the read-out names another ship on demand, over the cards, and the cards hold still under the pointer.
	if not wide:
		check(not yard._fleet_scroll.summary.is_visible_in_tree(), tag + ": at rest the read-out leaves the room clear")
	for a in panels:
		check(screen.encloses(panels[a]), "%s: the %s fits the window (%s)" % [tag, a, panels[a]])
		for b in panels:
			check(a == b or not panels[a].grow(-0.5).intersects(panels[b].grow(-0.5)), "%s: the %s and the %s do not overlap (%s vs %s)" % [tag, a, b, panels[a], panels[b]])
	check(yard._roster.get_child_count() == C.RUN["fleet"].size(), tag + ": every ship has a card")
	var picked: Button = yard._fleet_scroll.card_for(uid)
	check(picked.get_meta("t3_picked", false) and strip.grow(1.0).encloses(picked.get_global_rect()), tag + ": the picked ship's card is lit and whole")
	_check_strip(yard._fleet_scroll, tag)

	for card in _offer_cards(yard):
		_check_offer(card, yard.market_scroll.get_global_rect(), tag + ", " + card.title.text)
	var floor_px := ui.px(17)
	for c: Control in yard.find_children("*", "Control", true, false):
		if not c.is_visible_in_tree() or not (c is Label or c is Button) or c.text.is_empty():
			continue
		check(c.get_theme_font_size("font_size") >= floor_px, "%s: 17 design px floor for \"%s\"" % [tag, c.text])
		for words: String in [c.text, c.tooltip_text]:
			check(not words.contains("\u2014") and not words.contains("\u2013"), "%s: no em or en dash in \"%s\"" % [tag, words])
			check(not words.to_lower().contains("boarding") and not words.to_lower().contains("marines"), "%s: no boarding words in \"%s\"" % [tag, words])


# Issue 4383 R2+R3: explicit ScrollContainer viewport-clipping visibility of bench / 4 tracks / warning slot / guns,
# automatic inner+outer scroll reset after scrolled Full Specs (without manual test zeroing), affected gun visibility on
# damage-changing refits, and zero hover layout shift on both tabs (1.0x, 1.15x, 1.3x).
func _check_r2_visibility_and_stability() -> void:
	# 1A. Sunward 5-ship fleet (3-gun flagship): leave scrolled Full Specs -> Broker with NO manual scroll reset.
	_start()
	for size: Vector2i in SIZES:
		for scale: float in SCALES:
			await _resize(size, scale)
			var yard := _yard()
			for tab: String in ["broker"]:
				yard.state["tab"] = "drydock"
				yard._tab_buttons["drydock"].pressed.emit()
				await _frames()
				# Open Full Specs and scroll BOTH inspector scroll containers down before leaving Dry Dock
				if is_instance_valid(yard._full_specs_btn) and is_instance_valid(yard._full_specs_box):
					yard._full_specs_btn.pressed.emit()
					await _frames()
					check(yard._full_specs_box.visible, "R3 %dx%d @ %.2f %s: Full specs opens on Dry Dock" % [size.x, size.y, scale, tab])
				if is_instance_valid(yard._insp_outer_scroll):
					yard._insp_outer_scroll.scroll_vertical = 9999
				if is_instance_valid(yard.inspector_scroll):
					yard.inspector_scroll.scroll_vertical = 9999
				await _frames()
				# Switch directly to Broker WITHOUT zeroing scrollbars in the test
				yard._tab_buttons[tab].pressed.emit()
				await _frames()
				var tag := "R3 vis %s %dx%d @ %.2f" % [tab, size.x, size.y, scale]
				if is_instance_valid(yard._full_specs_box):
					check(not yard._full_specs_box.visible, tag + ": Full specs auto-closed away from Dry Dock")
				check(yard._insp_outer_scroll.scroll_vertical == 0 and yard.inspector_scroll.scroll_vertical == 0,
					"%s: both outer (%d) and inner (%d) inspector scrollbars auto-reset on page switch" % [tag, yard._insp_outer_scroll.scroll_vertical, yard.inspector_scroll.scroll_vertical])
				var offer_btn: Button = null
				for b: Button in yard.find_children("*", "Button", true, false):
					if b.is_visible_in_tree() and b.has_meta("yard_preview_args") and yard._tab_drawer.is_ancestor_of(b):
						offer_btn = b
						break
				check(offer_btn != null, tag + ": has an offer button to hover")
				if offer_btn != null:
					var args: Array = offer_btn.get_meta("yard_preview_args", [])
					yard._preview(str(args[0]), str(args[1]), str(args[2]), int(args[3]), str(args[4]), false)
					await _frames()
				var outer_view: Rect2 = yard._insp_outer_scroll.get_global_rect().grow(1.0)
				var bench_rect: Rect2 = yard._bench_well.get_global_rect()
				check(outer_view.encloses(bench_rect), "%s: 100%% of compare bench in scroll viewport (%s in %s)" % [tag, bench_rect, outer_view])
				for track_key: String in ["hull", "shield", "volley", "speed"]:
					var t_col: Control = yard._tracks[track_key]["col"]
					check(outer_view.encloses(t_col.get_global_rect()), "%s: track %s fully in viewport (%s in %s)" % [tag, track_key, t_col.get_global_rect(), outer_view])
				check(outer_view.encloses(yard._funds_slot.get_global_rect()), "%s: funds/CP warning slot fully in viewport (%s in %s)" % [tag, yard._funds_slot.get_global_rect(), outer_view])
				var arm_view: Rect2 = yard.inspector_scroll.get_global_rect().intersection(outer_view).grow(1.0)
				var gun_rows: Array = yard._live_stats.find_children("*", "Control", true, false).filter(func(n): return n.has_meta("yard_weapon_row"))
				check(gun_rows.size() >= 3, "%s: fixture flagship carries >= 3 weapons (got %d)" % [tag, gun_rows.size()])
				if not gun_rows.is_empty():
					check(arm_view.encloses((gun_rows[0] as Control).get_global_rect()), "%s: gun row 0 visible above the fold after leaving scrolled Full specs" % tag)
				var guns_in_view := 0
				for r: Control in gun_rows:
					if arm_view.encloses(r.get_global_rect()):
						guns_in_view += 1
				var need_guns := gun_rows.size() if scale < 1.25 else mini(gun_rows.size(), 2)
				check(guns_in_view >= need_guns, "%s: %d of %d gun rows fully in viewport without scrolling (need >= %d, arm_view=%s)" % [tag, guns_in_view, gun_rows.size(), need_guns, arm_view])
				yard._clear_preview(yard._preview_key)

	# 1B. 4-gun Cathedral: scrolled Full Specs -> Dry Dock plan (no manual scroll reset) + damage-changing refit (crystal) hover
	#     must show the affected lance gun row strictly inside the visible viewport at 1.0x, 1.15x, and 1.3x.
	_start()
	stop["stock"]["mods"] = ["crystal", "prow", "magazine"]
	C.shipyardScreen(stop)
	var cath_uid := ""
	for sh: Dictionary in C.RUN["fleet"]:
		if str(sh["tpl"]) == "cathedral":
			cath_uid = str(sh["uid"])
			break
	check(not cath_uid.is_empty(), "R3 cath: fixture fleet contains cathedral")
	for size: Vector2i in SIZES:
		for scale: float in SCALES:
			await _resize(size, scale)
			var yard := _yard()
			_pick(cath_uid)
			await _frames()
			yard._tab_buttons["drydock"].pressed.emit()
			await _frames()
			if yard._plan_on: yard._bay3d.pressed.emit()   # issue 4805: with the plan up Full specs opens whole, so scroll the bench form
			await _frames()
			if is_instance_valid(yard._full_specs_btn):
				yard._full_specs_btn.pressed.emit()
				await _frames()
			yard.inspector_scroll.scroll_vertical = 9999
			await _frames()
			var tag := "R3 cath %dx%d @ %.2f" % [size.x, size.y, scale]
			check(yard.inspector_scroll.scroll_vertical > 0, tag + ": Full specs scrolled inner gun list on Cathedral")
			yard._set_tab("broker")
			yard._set_tab("drydock")
			if not yard._plan_on: yard._bay3d.pressed.emit()
			await _frames()
			check(yard.inspector_scroll.scroll_vertical == 0 and yard._insp_outer_scroll.scroll_vertical == 0,
				tag + ": leaving scrolled Cathedral Full specs auto-resets inner & outer scrollbars")
			var fb := yard._offers.hexes[0]
			check(fb.get_meta("offer_hex", {}).get("mod") == "crystal", tag + ": the first offer is the crystal")
			check(fb != null, tag + ": crystal fit button present")
			if fb != null:
				var fargs: Array = fb.get_meta("yard_preview_args", [])
				yard._preview(str(fargs[0]), str(fargs[1]), str(fargs[2]), int(fargs[3]), str(fargs[4]), false)
				await _frames()
				var arm_view: Rect2 = yard._plan_bay.get_global_rect().grow(1.0)
				var gun_rows: Array = yard._row_by_weapon.values()
				var affected: Array = gun_rows.filter(func(n): return n.has_meta("row_line_preview"))
				check(affected.size() == 1, "%s: hovering crystal projects live damage preview onto Cathedral lance row (got %d)" % [tag, affected.size()])
				for r: Control in affected:
					check(arm_view.encloses(r.get_global_rect()),
						"%s: affected gun row visible above the fold during damage-changing fit (%s in %s)" % [tag, r.get_global_rect(), arm_view])
				yard._clear_preview(yard._preview_key)

	# 2. Zero hover layout shift across Dry Dock hover -> exit -> Broker switch -> first hover -> exit
	for fac_case: Dictionary in [
		{"fac": "chorus", "adm": "matriarch", "hulls": ["b_razor_e", "b_brood", "b_razor_s"]},
		{"fac": "sunward", "adm": "vex", "hulls": ["cathedral", "ascendant", "warden", "harrow", "penitent"]},
	]:
		C.seed_rng(4383)
		C.META["admirals"][fac_case["adm"]] = true
		C.newRun(fac_case["adm"], fac_case["fac"])
		C.RUN["credits"] = 900
		C.RUN["bio"] = 900
		C.RUN["cpCap"] = 60
		C.RUN["fleet"].clear()
		for tpl: String in fac_case["hulls"]:
			C.RUN["fleet"].append(C.newShip(tpl))
		C.RUN["flagUid"] = C.RUN["fleet"][0]["uid"]
		C.modal_d = null
		C.shipyardScreen({"id": "SY-SHIFT-" + fac_case["fac"], "type": "shipyard", "stock": {
			"hulls": fac_case["hulls"].slice(0, 3), "cap": [], "mods": ["prow", "crystal"], "sold": []}})
		var second_uid := str(C.RUN["fleet"][1]["uid"])
		for size: Vector2i in SIZES:
			for scale: float in SCALES:
				await _resize(size, scale)
				var yard := _yard()
				for shop_tab: String in ["broker", "drydock"]:
					yard.state["tab"] = "drydock"
					yard._tab_buttons["drydock"].pressed.emit()
					await _frames()
					# Hover second ship card on Dry Dock, then move off
					var card: Button = yard._fleet_scroll.card_for(second_uid)
					card.mouse_entered.emit()
					await _frames()
					card.mouse_exited.emit()
					await _frames()
					# Switch to tabs and record resting bounds before first hover
					yard._tab_buttons[shop_tab].pressed.emit()
					await _frames()
					var rest_insp: Rect2 = yard._inspector_panel.get_global_rect()
					var rest_draw: Rect2 = yard._tab_drawer.get_global_rect()
					var host := yard._fleet_column if yard._fleet_column else yard._bottom_dock_host
					var rest_dock := host.get_global_rect()
					var rest_leave: Rect2 = yard._docked_leave.get_global_rect()
					var tag := "R3 shift %s %s %dx%d @ %.2f" % [fac_case["fac"], shop_tab, size.x, size.y, scale]
					# First hover on shopping page -> 0 px shift
					card.mouse_entered.emit()
					await _frames()
					if yard._fleet_column:
						check(card.tooltip_text.contains(C.RUN.fleet[1].name), tag + ": column hover names the ship")
					else:
						check(yard._fleet_scroll.summary.is_visible_in_tree(), tag + ": summary shows on hover")
					check(rest_insp.is_equal_approx(yard._inspector_panel.get_global_rect()), "%s: inspector holds still on first hover (%s vs %s)" % [tag, rest_insp, yard._inspector_panel.get_global_rect()])
					check(rest_draw.is_equal_approx(yard._tab_drawer.get_global_rect()), "%s: drawer holds still on first hover (%s vs %s)" % [tag, rest_draw, yard._tab_drawer.get_global_rect()])
					check(rest_dock.is_equal_approx(host.get_global_rect()), "%s: fleet holds still on first hover (%s vs %s)" % [tag, rest_dock, host.get_global_rect()])
					check(rest_leave.is_equal_approx(yard._docked_leave.get_global_rect()), "%s: Leave button holds still on first hover (%s vs %s)" % [tag, rest_leave, yard._docked_leave.get_global_rect()])
					# Exit hover -> still 0 px shift
					card.mouse_exited.emit()
					await _frames()
					check(rest_leave.is_equal_approx(yard._docked_leave.get_global_rect()), "%s: Leave button holds still on hover exit (%s vs %s)" % [tag, rest_leave, yard._docked_leave.get_global_rect()])
					check(rest_insp.is_equal_approx(yard._inspector_panel.get_global_rect()), "%s: inspector holds still on hover exit" % tag)
	_start()
	await _resize(Vector2i(1920, 1080), 1.0)


# 6-faction longest-name stress check across 1080p/1440p (1.0x/1.15x/1.3x) and 1280x1024 (1.0x) on both pages (issue 4383).
func _check_six_faction_stress() -> void:
	var stress_specs := [
		{"fac": "sunward", "adm": "vex", "hulls": ["ascendant", "cathedral", "vs_harrow_t"], "ship_name": "Sunward Martyr of the Ninth Pyre"},
		{"fac": "chorus", "adm": "matriarch", "hulls": ["b_razor_e", "b_brood", "b_razor_s"], "ship_name": "Shrieking Coil"},
		{"fac": "meridian", "adm": "vorn", "hulls": ["h_dominion", "h_interdictor_e", "h_picket"], "ship_name": "MDV Unflinching"},
		{"fac": "hullbreakers", "adm": "grax", "hulls": ["c_reaver", "c_marauder", "c_raider"], "ship_name": "Chain of Teeth"},
		{"fac": "glasswrights", "adm": "vaelen", "hulls": ["i_carrier", "i_wisp", "i_blade"], "ship_name": "Last Reflection"},
		{"fac": "eclipse", "adm": "sekhmar", "hulls": ["d_jackal_h", "d_harvester_t", "d_harvester"], "ship_name": "Silent Procession"},
	]
	for spec: Dictionary in stress_specs:
		C.seed_rng(4383)
		C.META["admirals"][spec["adm"]] = true
		C.newRun(spec["adm"], spec["fac"])
		C.RUN["credits"] = 900
		C.RUN["bio"] = 900
		C.RUN["cpCap"] = 60
		C.RUN["fleet"].clear()
		for tpl: String in spec["hulls"]:
			var sh: Dictionary = C.newShip(tpl)
			C.RUN["fleet"].append(sh)
		C.RUN["fleet"][0]["name"] = spec["ship_name"]
		C.RUN["flagUid"] = C.RUN["fleet"][0]["uid"]
		C.modal_d = null
		var stress_stop := {"id": "SY-4383-" + spec["fac"], "type": "shipyard", "stock": {
			"hulls": spec["hulls"].duplicate(), "cap": [], "mods": ["prow", "crystal", "magazine"], "sold": []}}
		C.shipyardScreen(stress_stop)
		var combos: Array = [[Vector2i(1280, 1024), 1.0]]
		for size: Vector2i in SIZES:
			for scale: float in SCALES:
				combos.append([size, scale])
		for combo: Array in combos:
			var size: Vector2i = combo[0]
			var scale: float = combo[1]
			await _resize(size, scale)
			var yard := _yard()
			yard.state["tab"] = "drydock"
			var uid := str(C.RUN["fleet"][0]["uid"])
			# Verify top header fits strictly inside the padded page width (especially Chorus at 1280x1024)
			var head_node: Control = yard.find_child("YardHead", true, false)
			if head_node != null:
				var padded := Rect2(Vector2(float(yard._pad), 0.0), Vector2(float(root.size.x) - float(yard._pad) * 2.0, float(root.size.y)))
				check(padded.grow(1.0).encloses(head_node.get_global_rect()) and head_node.size.x <= float(root.size.x) - float(yard._pad) * 2.0 + 0.5,
					"stress %s %dx%d @ %.2f: YardHead fits inside padded page (%s in %s)" % [spec["fac"], size.x, size.y, scale, head_node.get_global_rect(), padded])
			for tab: String in TABS:
				yard._tab_buttons[tab].pressed.emit()
				await _frames()
				_check_screen(yard, uid, "stress %s %s %dx%d @ %.2f" % [spec["fac"], tab, size.x, size.y, scale])
	_start()
	await _resize(Vector2i(1920, 1080), 1.0)


# Two cards and the gap between them fit the strip whole, and every word fits its card.
func _check_strip(strip: ScrollContainer, tag: String) -> void:
	var first: Rect2 = strip.card_for(C.RUN["fleet"][0]["uid"]).get_global_rect()
	var second: Rect2 = strip.card_for(C.RUN["fleet"][1]["uid"]).get_global_rect()
	if strip is FleetCardStrip:
		check(second.end.x - first.position.x <= strip.size.x + 1.0, "%s: the strip shows two whole ships (%.0f of %.0f)" % [tag, second.end.x - first.position.x, strip.size.x])
	else:
		check(second.position.y >= first.end.y and second.end.y - first.position.y <= strip.size.y + 1, tag + ": column shows two whole ships")
	for ship in C.RUN["fleet"]:
		var card: Button = strip.card_for(ship["uid"])
		var slot: Control = card.get_parent() if strip is FleetCardStrip else card
		for l: Label in slot.find_children("*", "Label", true, false):
			var box := card if card.is_ancestor_of(l) else slot
			check(box.get_global_rect().grow(1.0).encloses(l.get_global_rect()), "%s: \"%s\" fits its fleet card" % [tag, l.text])
			if l.name == "CardTag" and strip.get_global_rect().grow(1.0).encloses(card.get_global_rect()):
				check(strip.get_global_rect().grow(1.0).encloses(l.get_global_rect()), "%s: CardTag \"%s\" stays inside FleetCardScroll (%s in %s)" % [tag, l.text, l.get_global_rect(), strip.get_global_rect()])
			for word in l.text.split(" "):
				check(l.get_theme_font("font").get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x <= l.size.x + 1.0,
					"%s: \"%s\" has room on its fleet card" % [tag, word])


# An offer row: inside its column, with no two of its parts over each other, and no word wider than its place.
func _check_offer(card: ShipOfferCard, column: Rect2, tag: String) -> void:
	var r := card.get_global_rect()
	check(r.position.x >= column.position.x - 1.0 and r.end.x <= column.end.x + 1.0, tag + ": the row fits its column")
	var parts: Array = [card.title, card.line, card._well, card.beside, card.body, card.foot].filter(func(c): return c.is_visible_in_tree())
	_check_apart(parts, tag)
	if card.figures != null:
		_check_apart(card.figures.get_children(), tag + " figures")
	for l: Label in card.find_children("*", "Label", true, false):
		if not l.is_visible_in_tree() or l.text.is_empty():
			continue
		check(r.grow(1.0).encloses(l.get_global_rect()), "%s: \"%s\" stays inside the row" % [tag, l.text])
		var font := l.get_theme_font("font")
		for word in (l.text.split(" ") if l.autowrap_mode != TextServer.AUTOWRAP_OFF else PackedStringArray([l.text])):
			check(font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x <= l.size.x + 2.0,
				"%s: \"%s\" has room in \"%s\"" % [tag, word, l.text])


func _check_apart(parts: Array, tag: String) -> void:
	parts = parts.filter(func(c): return c.size.x > 1.0 and c.size.y > 1.0)   # an empty change label has no room to lose
	for i in parts.size():
		for j in range(i + 1, parts.size()):
			check(not parts[i].get_global_rect().grow(-0.5).intersects(parts[j].get_global_rect().grow(-0.5)),
				"%s: %s and %s do not overlap" % [tag, parts[i].name, parts[j].name])


# ---------------------------------------------------------------- 3: the picked ship is the only target
func _check_retarget() -> void:
	await _resize(Vector2i(1920, 1080), 1.0)
	var yard := _yard()
	yard._set_tab("drydock")
	await _frames()
	var before := _snapshot()
	var refused := 0
	for ship: Dictionary in C.RUN["fleet"]:
		_pick(ship["uid"])
		var slots: int = yard.stock.mods.size()
		check(slots == 4 and yard._offers.hexes.size() >= slots, "four refit offers for %s" % ship.name)
		for i in slots:
			var b := _fit(yard, i)
			var module: String = stop["stock"]["mods"][i]
			check(b.text == "Equip" and b.get_meta("press_arg", "") == "%d:%s" % [i, ship.uid] and yard._ship_name_lbl.text == ship.name.to_upper(), "Equip targets the named ship")
			var can: bool = C.canFitModule(ship, module)
			check(b.disabled != can, "%s on %s is offered exactly when it fits" % [module, ship["name"]])
			if not can:
				refused += 1
				check(b.tooltip_text.contains(C.fitBlock(ship, module)), "%s: a refused fit says why" % b.text)
			var gauges := yard._offers.detail.find_children("SmoothGauge*", "Panel", true, false)
			check((not gauges.is_empty()) == (can and module != "chaser"), "%s on %s: the row carries its change only when there is one" % [module, ship.name])
	check(refused >= 2, "the fixture has ships that cannot take an offer (%d)" % refused)
	check(_snapshot() == before, "picking every ship leaves the run alone")

	# The old bug: pick ship A, keep its order, pick ship B, press. Nothing may move; then B's own order fits B.
	var a: Dictionary = C.RUN["fleet"][0]
	var b_ship: Dictionary = C.RUN["fleet"][3]
	_pick(a["uid"])
	var stale: Button = _fit(yard, 0)
	var fresh_wrong := yard._campaign_button("Equip", "buyFitMod", "0:" + str(a["uid"]), "prow")
	yard.add_child(fresh_wrong)
	_pick(b_ship["uid"])
	before = _snapshot()
	stale.pressed.emit()
	fresh_wrong.pressed.emit()
	check(_snapshot() == before, "an order bound to another ship than the picked one does nothing")
	fresh_wrong.queue_free()
	var order: Button = _fit(yard, 0)
	var cost := yard._offers.detail.get_node("OfferCost")
	check(yard._tracks.hull.col.get_meta("track_state", "") == "gain" and cost.is_visible_in_tree() and not yard._funds["mark"].visible, "picking the offer projects hull and shows its price once")
	check(_snapshot() == before, "and the hover changes nothing")
	var want := PreviewOp.plan(C, "buyFitMod", b_ship["uid"], 0)
	var funds := float(C.RUN["credits"])
	order.pressed.emit()
	check(b_ship["mods"] == ["prow"] and a["mods"].is_empty() and funds - float(C.RUN["credits"]) == want["price"], "the picked ship gets the refit, once, at the quoted price")
	check(is_equal_approx(b_ship["hp"], want["ship"]["hp"]), "with the projected hull")
	await _resize(Vector2i(1920, 1080), 1.0)
	yard = _yard()
	check(yard.selected["uid"] == b_ship["uid"] and yard._active_tab == "drydock", "the same ship stays picked after the purchase")
	check(yard._offers.hexes[0].disabled and yard._offers.hexes.filter(func(b): return not b.disabled).size() == 3, "a sold offer keeps its row and loses its orders")


# ---------------------------------------------------------------- 4: hull offers against the picked ship, on the bench
func _check_hull_offers() -> void:
	await _resize(Vector2i(1920, 1080), 1.0)
	var yard := _yard()
	yard._tab_buttons["broker"].pressed.emit()
	await _frames()
	check(yard.market_scroll.scroll_vertical == 0, "the broker opens at its first offer")
	check(yard._hull_cards.size() == 5, "three hulls, a captured hull and a mind-stamp are wide rows (%d)" % yard._hull_cards.size())
	# Issue 4269: the rows carry no figures. Each offer's stats and changes read once, on the bench, while it is inspected.
	check(yard._hull_cards.all(func(card): return card.figures == null and card.find_children("*", "Label", true, false).all(func(l):
		return not l.has_meta("offer_figure") and not l.has_meta("offer_delta"))), "no stat or change is repeated on the left")
	var orders := yard._hull_cards.map(func(card): return card.foot.find_children("*", "Button", true, false)[0])
	for ship: Dictionary in [C.RUN["fleet"][0], C.RUN["fleet"][1]]:
		_pick(ship["uid"])
		await _frames()
		var was := PreviewOp.compare_stats(C, ship)
		var rest_hull: String = yard._tracks["hull"]["rest"]
		for i in yard._hull_cards.size():
			var card: ShipOfferCard = yard._hull_cards[i]
			var act := str(orders[i].get_meta("press_act", ""))
			if act not in Yard.HULL_OFFERS:
				continue
			card.mouse_entered.emit()
			check(card.inspected and yard._hull_cards.filter(func(c): return c.inspected).size() == 1, card.title.text + ": pointing at the row lights it alone")
			var now := PreviewOp.compare_stats(C, card.offer) if act == "restoreCore" else PreviewOp.offer_stats(C, card.offer)
			for pair in [["max_hull", "hull"], ["shield_pool", "shield"], ["volley", "volley"], ["speed", "speed"]]:
				var track: Dictionary = yard._tracks[pair[1]]
				var new_text := ShipOfferCard.figure_text(C, pair[0], float(now[pair[0]]))
				var moved: bool = track["mark"].visible
				var text := "" if not moved else ("+" if now[pair[0]] > was[pair[0]] else "\u2212") + ShipOfferCard.change_text(C, pair[0], float(was[pair[0]]), float(now[pair[0]]))
				check(track["now"].text == new_text and moved == not is_equal_approx(float(now[pair[0]]), float(was[pair[0]]))
					and (not moved or track["mark"].text == text), "%s %s reads against %s on the bench (%s %s)" % [card.title.text, pair[0], ship["name"], track["now"].text, track["mark"].text])
			var hbar: Control = yard._tracks["hull"]["bar"]
			var hull_moved: bool = not is_equal_approx(float(now["max_hull"]), float(was["max_hull"]))
			check(is_equal_approx(float(hbar.get_meta("override", -1.0)), float(was["max_hull"])) and hbar.has_meta("next") == hull_moved
				and (not hull_moved or is_equal_approx(float(hbar.get_meta("next", -1.0)), float(now["max_hull"]))),
				"%s hull bar anchors on max_hull (%s vs %s)" % [card.title.text, hbar.get_meta("override", -1.0), hbar.get_meta("next", -1.0)])
			check(not _has_hp_tip(yard._delta_stats.tooltip_text),
				"%s incoming compare tooltip drops current-hp noise (%s)" % [card.title.text, yard._delta_stats.tooltip_text])
			card.mouse_exited.emit()
			check(not card.inspected and yard._tracks["hull"]["now"].text == rest_hull and not hbar.has_meta("override") and not hbar.has_meta("next")
				and yard._tracks.values().all(func(t): return t["col"].get_meta("track_state", "") == "rest"), card.title.text + ": leaving the row puts the bench back")
	yard.toggle_compare()
	yard._hull_cards[0].mouse_entered.emit()
	check(yard._tracks.values().all(func(t): return t["col"].get_meta("track_state", "") == "alone" and not t["mark"].visible), "with C Compare off the figures stand alone")
	yard._hull_cards[0].mouse_exited.emit()
	yard.toggle_compare()
	# A click anywhere on a row picks its offer: the bench keeps it when the pointer moves off, and another order's hover
	# gives the bench back to it.
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	yard._hull_cards[1].gui_input.emit(click)
	yard._hull_cards[1].mouse_exited.emit()
	check(orders[1].has_focus() and yard._hull_cards[1].inspected and yard._preview_args[2] == yard._hull_cards[1].offer["tpl"], "a picked offer stays on the bench")
	yard._hull_cards[2].mouse_entered.emit()
	yard._hull_cards[2].mouse_exited.emit()
	check(yard._hull_cards[1].inspected and not yard._hull_cards[2].inspected, "and returns to it after another row was looked at")
	orders[1].release_focus()
	check(yard._preview_args.is_empty(), "leaving the picked offer clears the bench")
	# Issue 5145: lower max_hull despite higher current hp, low-hull tint restore, repair current-hp, and interrupted roll.
	var flag: Dictionary = C.RUN["fleet"][0]
	var kept_hp := float(flag["hp"])
	var flag_max := float(C.derive(flag)["maxHp"])
	flag["hp"] = 40.0
	yard.state["uid"] = flag["uid"]
	yard.state.erase("figures_at")
	ui.render()
	await _frames()
	yard = _yard()
	var hull_t: Dictionary = yard._tracks["hull"]
	var harrow_card: ShipOfferCard = yard._hull_cards[1]
	var penitent_card: ShipOfferCard = yard._hull_cards[2]
	var core_card: ShipOfferCard = yard._hull_cards[4]
	check(float(C.derive(harrow_card.offer)["maxHp"]) > float(flag["hp"]) and float(C.derive(harrow_card.offer)["maxHp"]) < flag_max,
		"fixture sets harrow max_hull between damaged hp and flagship max_hull")
	harrow_card.mouse_entered.emit()
	check(hull_t["col"].get_meta("track_state", "") == "loss" and hull_t["now"].text == "85" and hull_t["mark"].text == "\u221250"
		and is_equal_approx(float(hull_t["bar"].get_meta("override", -1.0)), flag_max)
		and is_equal_approx(float(hull_t["bar"].get_meta("next", -1.0)), 85.0)
		and yard._delta_stats.tooltip_text.split("\n").has("Hull capacity 135 to 85 (-50)")
		and not _has_hp_tip(yard._delta_stats.tooltip_text),
		"lower max_hull despite higher current hp reads as loss on track, bar and tooltip")
	harrow_card.mouse_exited.emit()
	check(hull_t["now"].text == "40 / 135" and hull_t["now"].get_theme_color("font_color").is_equal_approx(SYTheme.HULL_LOW_BENCH)
		and not hull_t["bar"].has_meta("override") and not hull_t["bar"].has_meta("next"),
		"blurring lower max_hull restores damaged hp and low-hull tint")
	core_card.mouse_entered.emit()
	check(hull_t["col"].get_meta("track_state", "") == "loss" and hull_t["now"].text == "50" and hull_t["mark"].text == "\u221285"
		and is_equal_approx(float(hull_t["bar"].get_meta("override", -1.0)), flag_max)
		and yard._delta_stats.tooltip_text.split("\n").has("Hull capacity 135 to 50 (-85)")
		and not _has_hp_tip(yard._delta_stats.tooltip_text),
		"restoreCore with lower max_hull despite higher current hp reads as loss")
	core_card.mouse_exited.emit()
	penitent_card.mouse_entered.emit()
	check(hull_t["col"].get_meta("track_state", "") == "rest" and hull_t["now"].text == "135" and not hull_t["mark"].visible
		and hull_t["now"].get_theme_color("font_color").is_equal_approx(SYTheme.HULL_BONE)
		and is_equal_approx(float(hull_t["bar"].get_meta("override", -1.0)), flag_max) and not hull_t["bar"].has_meta("next")
		and yard._delta_stats.tooltip_text == "No stats change.",
		"equal max_hull on critically damaged ship shows capacity with no change pin or hp noise")
	penitent_card.mouse_exited.emit()
	yard._preview("t5145_rep", "repair", flag["uid"], -1, "Repair", true)
	check(hull_t["col"].get_meta("track_state", "") == "gain" and hull_t["mark"].text == "+95"
		and not hull_t["bar"].has_meta("override") and is_equal_approx(float(hull_t["bar"].get_meta("next", -1.0)), flag_max)
		and yard._delta_stats.tooltip_text.split("\n").has("Hull 40 to 135 (+95)")
		and _has_hp_tip(yard._delta_stats.tooltip_text),
		"repair preview still uses actual damaged hp without overriding the base fill")
	yard._clear_preview("t5145_rep")
	# Interrupted rolling count: partial mend rolls 40 to 94, and equal max_hull must settle it and hold "135".
	flag["hp"] = kept_hp
	ui.render()
	await process_frame
	yard = _yard()
	hull_t = yard._tracks["hull"]
	var hull_now: Label = hull_t["now"]
	check(hull_now.has_meta("t3_roll") and hull_now.has_meta("t3_roll_end"), "partial hull change starts a rolling count")
	yard._hull_cards[2].mouse_entered.emit()
	check(not hull_now.has_meta("t3_roll") and not hull_now.has_meta("t3_roll_end") and hull_now.text == "135"
		and not hull_t["mark"].visible and is_equal_approx(float(hull_t["bar"].get_meta("override", -1.0)), flag_max)
		and not hull_t["bar"].has_meta("next"), "equal max_hull settles an active rolling count immediately")
	await _frames()
	await process_frame
	check(hull_now.text == "135" and not hull_now.has_meta("t3_roll"), "no late roll step writes over equal max_hull")
	yard._hull_cards[2].mouse_exited.emit()
	check(hull_now.text == "94 / 135" and not hull_t["bar"].has_meta("override")
		and hull_t["col"].get_meta("track_state", "") == "rest", "exiting after settled roll restores damaged hp")


# ---------------------------------------------------------------- 5: the flag
func _check_flagship() -> void:
	await _resize(Vector2i(1600, 1080), 1.0)
	var yard := _yard()
	var old: Dictionary = C.flagshipOf()
	var heir: Dictionary = C.RUN["fleet"][1]
	check(_tag(yard, old["uid"]).contains("FLAGSHIP") and not _tag(yard, heir["uid"]).contains("FLAGSHIP"), "the strip marks the flagship")
	_pick(old["uid"])
	check(_order(yard, "setFlagship").disabled, "the flagship cannot be made flagship again")
	_pick(heir["uid"])
	var order := _order(yard, "setFlagship")
	check(not order.disabled and order.text == "Make Flagship", "another ship can take the flag")
	var ear := CueEar.new()
	var old_sound = Kit.sound
	Kit.sound = ear
	order.pressed.emit()
	Kit.sound = old_sound
	check(ear.heard == ["ui_confirm"], "the order latches with the confirm cue: " + str(ear.heard))
	ear.free()
	check(C.RUN["flagUid"] == heir["uid"] and C.page["kind"] == "shipyard", "the flag moves and the yard stays open")
	await _resize(Vector2i(1600, 1080), 1.0)
	yard = _yard()
	check(yard.selected["uid"] == heir["uid"] and _tag(yard, heir["uid"]) == "ACTIVE · FLAGSHIP", "the strip follows the flag")
	await _resize(Vector2i(1920, 1080), 1.0)
	yard = _yard()
	for ship in [old, heir]:
		var card: Button = yard._fleet_scroll.card_for(ship.uid)
		check(card.get_meta("t3_picked", null) == (ship == heir) and card.get_node("HullGauge").spec.flag == (ship == heir),
			"wide cards follow the new flagship")
	C.RUN["flagFallback"] = true
	C.shipyardScreen(stop)
	await _resize(Vector2i(1920, 1080), 1.0)
	order = _order(_yard(), "setFlagship")
	check(not order.disabled and order.text == "Keep as Flagship", "a stand-in flagship can be confirmed")
	order.pressed.emit()
	check(C.RUN["flagUid"] == heir["uid"] and not C.RUN.has("flagFallback"), "confirming keeps the flag where it is")


# Issue 4212 (Astra on PR 4214): a stand-in Warden flagship under the Bulwark Frame, and a Penitent on offer that would take
# the flag. The Warden reads with its own Aspect, the Penitent with the Aspect it will fly with, on the plan's rows and the
# bench alike, and none of it changes the run.
func _check_flag_offer() -> void:
	var kept := {"fleet": C.RUN["fleet"], "flagUid": C.RUN.get("flagUid"), "aspect": C.RUN.get("aspect")}
	var warden: Dictionary = C.newShip("warden")
	C.RUN["fleet"] = [warden]
	C.RUN["flagUid"] = warden["uid"]
	C.RUN["flagFallback"] = true
	C.RUN["aspect"] = "bulwark"
	warden["hp"] = C.derive(warden)["maxHp"]
	C.shipyardScreen(stop)
	await _resize(Vector2i(1920, 1080), 1.0)
	var yard := _yard()
	_pick(warden["uid"])
	var incoming: Dictionary = C.incoming_ship("penitent")
	var was: float = PreviewOp.compare_stats(C, warden)["shield_pool"]
	var plain: float = PreviewOp.compare_stats(C, incoming)["shield_pool"]
	var bought: float = PreviewOp.offer_stats(C, incoming)["shield_pool"]
	var was_hull: float = float(PreviewOp.compare_stats(C, warden)["max_hull"])
	var plain_hull: float = float(PreviewOp.compare_stats(C, incoming)["max_hull"])
	var bought_hull: float = float(PreviewOp.offer_stats(C, incoming)["max_hull"])
	C.RUN["flagUid"] = null
	var bare: float = PreviewOp.compare_stats(C, warden)["shield_pool"]
	C.RUN["flagUid"] = warden["uid"]
	check(C.buy_takes_flag(incoming) and was > bare and bought > plain,
		"the Bulwark lifts the stand-in Warden (%s over %s) and the Penitent once it holds the flag (%s over %s)" % [was, bare, bought, plain])
	var before := _snapshot()
	var p := PreviewOp.plan(C, "buyHull", "penitent", -1, warden["uid"])
	var row: Array = p["rows"].filter(func(r): return r["stat_key"] == "shield_pool")
	check(p["takes_flag"] and row.size() == 1 and is_equal_approx(float(row[0]["old"]), was) and is_equal_approx(float(row[0]["new"]), bought),
		"the plan reads the Warden under today's flag and the Penitent under its own (%s)" % [row])
	var cards: Array = yard._hull_cards.filter(func(card): return str(card.offer["tpl"]) == "penitent")
	check(cards.size() == 1, "the broker offers one Penitent")
	yard._preview("t4212", "buyHull", "penitent", -1, "Penitent", true)
	check(yard._tracks["shield"]["now"].text == yard._track_text("shield", bought) and yard._tracks["shield"]["col"].get_meta("track_state", "") == "gain",
		"the bench shield track lands on the Penitent's shields as bought (%s)" % yard._tracks["shield"]["now"].text)
	check(_snapshot() == before and C.RUN["flagUid"] == warden["uid"], "and reading it changes nothing")
	# Issue 5145: damaged Aspect flagship compares derived max_hull on both sides using after_derive for incoming flagship.
	yard._clear_preview("t4212")
	warden["hp"] = 40.0
	yard.state.erase("figures_at")
	ui.render()
	await _frames()
	yard = _yard()
	var dmg_before := _snapshot()
	var fhull: Dictionary = yard._tracks["hull"]
	yard._preview("t5145_flag", "buyHull", "penitent", -1, "Penitent", true)
	check(bought_hull > plain_hull and fhull["now"].text == yard._track_text("hull", bought_hull)
		and fhull["col"].get_meta("track_state", "") == "gain"
		and fhull["mark"].text == "+" + ShipOfferCard.change_text(C, "max_hull", was_hull, bought_hull)
		and is_equal_approx(float(fhull["bar"].get_meta("override", -1.0)), was_hull),
		"damaged Bulwark flagship compares derived max_hull against incoming flagship (%s %s)" % [fhull["now"].text, fhull["mark"].text])
	yard._preview("t5145_core", "restoreCore", "harrow", 0, "Harrow", true)
	check(is_equal_approx(float(C.derive(C.incoming_ship("harrow"))["maxHp"]), was_hull)
		and fhull["now"].text == yard._track_text("hull", was_hull) and not fhull["mark"].visible
		and fhull["col"].get_meta("track_state", "") == "rest"
		and is_equal_approx(float(fhull["bar"].get_meta("override", -1.0)), was_hull) and not fhull["bar"].has_meta("next"),
		"damaged Bulwark flagship vs equal-max_hull restoreCore shows capacity with no gain pin")
	yard._clear_preview("t5145_core")
	check(fhull["now"].text == "%s / %s" % [C.hull_text(40.0), C.hull_text(was_hull)] and not fhull["bar"].has_meta("override")
		and _snapshot() == dmg_before and C.RUN["flagUid"] == warden["uid"],
		"clearing Aspect flagship compare restores damaged hp and changes nothing")
	C.RUN.erase("flagFallback")
	for key: String in kept:
		C.RUN[key] = kept[key]
	C.shipyardScreen(stop)
	await _resize(Vector2i(1920, 1080), 1.0)


func _check_bots() -> void:
	check(Host.STAY.has("setFlagship"), "the campaign host's bot counts setFlagship as a stay action")
	check(Scene.STAY.has("setFlagship"), "the campaign scene's bot counts setFlagship as a stay action")


# ---------------------------------------------------------------- 6: no shipyard, no bay
func _check_without_bay() -> void:
	ui.hide()
	var page := VBoxContainer.new()
	page.size = Vector2(900, 700)
	root.add_child(page)
	var heard := []
	var strip := FleetCardStrip.new()
	strip.setup(C, 1.0)
	strip.ship_picked.connect(func(ship): heard.append(ship["uid"]))
	page.add_child(strip)
	var last: Dictionary = C.RUN["fleet"].back()
	strip.show_fleet(C.RUN["fleet"], last["uid"], C.RUN["flagUid"])
	strip.reveal(last["uid"])
	C.RUN["inventory"] = ["prow"]
	var before := _snapshot()
	var card := RefitOfferCard.new()
	card.setup_refit(C, 1.0, "prow", last, PreviewOp.plan(C, "refit", last["uid"], 0), SYTheme.new(), {})
	page.add_child(card)
	await _frames()
	check(strip.get_global_rect().grow(1.0).encloses(strip.card_for(last["uid"]).get_global_rect()), "a bare strip brings the picked ship into view")
	strip.card_for(C.RUN["fleet"][0]["uid"]).pressed.emit()
	check(heard == [C.RUN["fleet"][0]["uid"]], "a bare strip says which ship was pressed")
	check(_figure(card, "offer_delta", "max_hull").begins_with("+") and _figure(card, "offer_delta", "armor") == "+5%", "a refit from the hold shows its change with no bench")
	_check_offer(card, page.get_global_rect(), "bare refit row")
	check(_snapshot() == before, "neither changes the run")
	page.remove_child(strip)
	root.add_child(strip)
	for width in [380, 396, 405, 420, 460, 516, 560, 700]:
		strip.size = Vector2(width, 204)
		await _frames()
		_check_strip(strip, "a strip %d design px wide" % width)
	strip.queue_free()
	page.queue_free()
	ui.show()


# ---------------------------------------------------------------- pictures
func _capture(out: String) -> void:
	check(not Picture.capture_is_direction_check(), "captures need the real Forward+ GPU renderer")
	check(DirAccess.make_dir_recursive_absolute(out) == OK, "capture folder is writable")
	if fails > 0: return
	for size in SIZES:
		for scale in SCALES:
			await _resize(size, scale)
			var yard := _yard()
			for tab in TABS:
				yard._tab_buttons[tab].pressed.emit()
				_pick(C.RUN["fleet"][3 if tab == "drydock" else 0]["uid"])
				if tab == "drydock": yard._offers.hexes[0].pressed.emit()
				await create_timer(1.0).timeout
				await RenderingServer.frame_post_draw
				var file := "SY4158_%s_%d_%d.png" % [tab, size.y, int(scale * 100.0)]
				check(Picture.save_png(root.get_texture().get_image(), out.path_join(file), Picture.capture_stage()) == OK, "saved " + file)
				print("SHOT " + file)


# ---------------------------------------------------------------- helpers
func _offer_cards(yard: Yard) -> Array:
	return yard._tab_drawer.find_children("*", "VBoxContainer", true, false).filter(func(n): return n is ShipOfferCard and n.is_visible_in_tree())


func _fit(yard: Yard, slot: int) -> Button:
	yard._offers.hexes[slot].pressed.emit()
	var orders := yard._offers.detail.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "buyFitMod")
	check(orders.size() == 1, "each offered refit has one direct fit order")
	return orders[0]


func _order(yard: Yard, act: String) -> Button:
	return yard._action_well.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == act)[0]


func _figure(card: ShipOfferCard, kind: String, key: String) -> String:
	for l in card.figures.get_children():
		if l.has_meta(kind) and l.get_meta(kind) == key:
			return l.text
	return "missing"


func _tag(yard: Yard, uid: String) -> String:
	var tag := yard._fleet_scroll.card_for(uid).get_parent().find_child("CardTag", true, false) as Label
	return tag.text if tag != null else ""


func _pick(uid: String) -> void:
	_yard()._fleet_scroll.card_for(uid).pressed.emit()


func _yard() -> Yard:
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion():
			return child
	return null


func _resize(size: Vector2i, scale: float) -> void:
	root.size = size
	UiScale.set_player(scale)
	ui._rescale()
	ui.render()
	await _frames()


func _frames() -> void:
	for i in 4:
		await process_frame


func _has_hp_tip(tooltip: String) -> bool:
	return Array(tooltip.split("\n")).any(func(l): return str(l).begins_with("Hull ") and not str(l).begins_with("Hull capacity ") and not str(l).begins_with("Hull repair "))


func _snapshot() -> String:
	return C.save_text() + "|" + str(C.rng.rng_s) + "|" + str(C.UID) + "|" + str(C.RUN) + "|" + str(C.yard_node.get("stock"))


func check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + message)
