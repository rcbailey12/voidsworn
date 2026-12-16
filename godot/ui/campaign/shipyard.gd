extends MarginContainer
## Shipyard R6 (issue #3352): the shared gunmetal Tier 3 drydock console with top tabs,
## live 3D gantry bay (issue #3296 untouched), bottom-left fleet cards,
## rules-exact firing-arc & hex-range diagram, and fully labelled armament rows.
## Campaign owns every transaction; opening or inspecting never mutates the run or save.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const Diagram := preload("res://ui/theme/shipyard_diagram.gd")
const Podium := preload("res://ui/campaign/flagship_podium.gd")
const YardPortrait := preload("res://ui/campaign/shipyard_portrait.gd")
const Portraits := preload("res://portraits/portraits.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const Manifest := preload("res://ui/campaign/fleet_manifest.gd")
const HT := preload("res://render/hull_table.gd")

const STAT_NAMES := {
	"hull": "Hull", "max_hull": "Hull capacity", "shield_pool": "Shield pool", "shield_regen": "Shield recharge",
	"armor": "Armor", "speed": "Speed", "turns": "Turns", "evasion": "Evasion", "aim": "Aim", "crit": "Critical chance",
	"weapon_damage_multiplier": "Weapon multiplier", "hangar": "Hangar", "hull_regen": "Hull repair",
	"mark": "Mark", "refit_count": "Fitted refits", "command_points": "Command points",
}
const WEAPON_NAMES := {"damage": "Damage", "shots": "Shots", "range": "Range", "optimal_range": "Optimal range", "reload": "Reload"}

var ui
var C
var k := 1.0
var sy_theme: SYTheme
var selected := {}
var state: Dictionary
var _generation: int
var _page: Dictionary
var stock: Dictionary
var market_scroll: ScrollContainer
var inspector_scroll: ScrollContainer
var tip_dock: HBoxContainer
var repair_all: Button
var diagram: Diagram
var _narrow_scroll: ScrollContainer
var _fleet_scroll: ScrollContainer
var _roster: BoxContainer
var _tab_drawer: PanelContainer
var _broker_box: VBoxContainer
var _market_box: VBoxContainer
var _refits: VBoxContainer
var _market: VBoxContainer
var _hull_offers: Control
var _first_offer: VBoxContainer
var _inspector_panel: PanelContainer
var _inspector: VBoxContainer
var _leave_slot: VBoxContainer
var _docked_leave: Button = null
var _stage: Control
var _podium: Control
var _bay_code: Label
var _bay_status: Label
var _live_stats: VBoxContainer
var _full_specs_box: VBoxContainer
var _delta_stats: VBoxContainer
var _delta_caption: Label
var _details_box: VBoxContainer
var _tab_buttons := {}
var _meters := {}
var _card_portraits := {}
var _topdown_portraits := {}
var _preview_key := ""
var _preview_tpl := ""
var _pending_model := 0
var _compact := false
var _active_tab := "drydock"
var _hover_card: PanelContainer = null
var _hover_label: Label = null
var _hover_row: Control = null
var _hover_weapon_idx := -1
var _hover_by_pointer := false
var _hover_width_limit := -1.0
var _hover_measured_size := Vector2.ZERO


func setup(owner_ui, shared_state: Dictionary) -> void:
	ui = owner_ui
	C = ui.C
	k = ui.k
	state = shared_state
	_generation = int(state.get("generation", 0)) + 1
	state["generation"] = _generation
	_page = C.page
	sy_theme = SYTheme.new()
	# The shared UI-F2 kit (issue 3531) with the opaque authored R6 frame on native tooltips, so no flat translucent tooltip appears.
	var tip_theme: Theme = load("res://ui/theme/ui_f2_theme.gd").build_theme(k)
	tip_theme.set_stylebox("panel", "TooltipPanel", sy_theme.tooltip_box(k, 12.0, 8.0))
	tip_theme.set_font("font", "TooltipLabel", Kit.body_font())
	tip_theme.set_font_size("font_size", "TooltipLabel", px(17))
	tip_theme.set_color("font_color", "TooltipLabel", SYTheme.TEXT)
	theme = tip_theme
	stock = _page["data"]["node"]["stock"]
	_active_tab = str(state.get("tab", "drydock"))
	if not (_active_tab in ["drydock", "broker", "market"]):
		_active_tab = "drydock"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	var available: float = ui.get_viewport().get_visible_rect().size.x / k - 32.0
	var avail_h: float = ui.get_viewport().get_visible_rect().size.y / k
	_compact = available < 1180.0
	var pad := px(12 if _compact else 16)
	for side in ["top", "left", "right", "bottom"]:
		add_theme_constant_override("margin_" + side, pad)
	draw.connect(func(): draw_rect(Rect2(Vector2.ZERO, size), SYTheme.SCREEN_BG))

	var page := _column(10)
	add_child(page)
	_build_head(page)

	var layout: BoxContainer
	if _compact:
		_narrow_scroll = _scroll()
		page.add_child(_narrow_scroll)
		layout = _column(14)
		_narrow_scroll.add_child(layout)
	else:
		layout = _row(14)
		layout.size_flags_vertical = SIZE_EXPAND_FILL
		page.add_child(layout)

	# Left/Center Workspace: Tab Console (Hull Broker / Refit Market) beside full-height 3D Gantry Bay
	# with the bottom-left Fleet Cards overlaid cleanly along the lower bay (Shipyard R6).
	var mid_area: BoxContainer = _column(12) if _compact else _row(12)
	mid_area.size_flags_horizontal = SIZE_EXPAND_FILL
	mid_area.size_flags_vertical = SIZE_EXPAND_FILL
	layout.add_child(mid_area)

	_tab_drawer = _panel(sy_theme.console_box(k, 14.0, 12.0))
	if not _compact:
		_tab_drawer.custom_minimum_size.x = px(500 if available >= 1500 else 390)
		_tab_drawer.size_flags_horizontal = SIZE_FILL
	_tab_drawer.size_flags_vertical = SIZE_EXPAND_FILL
	mid_area.add_child(_tab_drawer)

	market_scroll = _scroll()
	if _compact:
		market_scroll.custom_minimum_size.y = px(260)
	_tab_drawer.add_child(market_scroll)
	var drawer_body := _column(10)
	market_scroll.add_child(drawer_body)

	_broker_box = _column(8)
	drawer_body.add_child(_broker_box)
	_market_box = _column(8)
	drawer_body.add_child(_market_box)
	_refits = _column(6)
	_market_box.add_child(_refits)
	_market = _column(8)
	_market_box.add_child(_market)
	_build_market()

	var bay_host := Control.new()
	bay_host.size_flags_horizontal = SIZE_EXPAND_FILL
	bay_host.size_flags_vertical = SIZE_EXPAND_FILL
	bay_host.custom_minimum_size = Vector2(px(280), px(380) if _compact else px(240))
	mid_area.add_child(bay_host)

	var bay_col := _build_bay()
	bay_col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bay_host.add_child(bay_col)

	# Bottom-Left Fleet Cards Bar (the kit's gunmetal pick cards over the lower edge of the bay)
	_fleet_scroll = ScrollContainer.new()
	_fleet_scroll.name = "FleetCardScroll"
	_fleet_scroll.follow_focus = true
	_fleet_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_fleet_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_fleet_scroll.mouse_filter = MOUSE_FILTER_PASS
	var fleet_h := px(204 if avail_h >= 900.0 else 188)
	if _compact:
		_fleet_scroll.custom_minimum_size.y = fleet_h
		_fleet_scroll.size_flags_horizontal = SIZE_EXPAND_FILL
		layout.add_child(_fleet_scroll)
	else:
		_fleet_scroll.anchor_left = 0.0
		_fleet_scroll.anchor_right = 1.0
		_fleet_scroll.anchor_top = 1.0
		_fleet_scroll.anchor_bottom = 1.0
		_fleet_scroll.offset_left = px(8)
		_fleet_scroll.offset_right = -px(8)
		_fleet_scroll.offset_bottom = -px(8)
		_fleet_scroll.offset_top = _fleet_scroll.offset_bottom - fleet_h
		bay_host.add_child(_fleet_scroll)

	var roster_row := _row(12)
	roster_row.size_flags_vertical = SIZE_EXPAND_FILL
	_roster = roster_row
	_fleet_scroll.add_child(_roster)

	# Right Inspector Console (the kit's gunmetal UTILITY console, ~648 px at 1920x1080 matching R6)
	_inspector_panel = _panel(sy_theme.console_box(k, 14.0, 12.0))
	_inspector_panel.name = "InspectorConsole"
	if not _compact:
		var insp_w := 648.0 if available >= 1650 else (584.0 if available >= 1320 else 524.0)
		_inspector_panel.custom_minimum_size.x = px(insp_w)
		_inspector_panel.size_flags_horizontal = SIZE_FILL
	_inspector_panel.size_flags_vertical = SIZE_EXPAND_FILL
	layout.add_child(_inspector_panel)

	var outer_insp := _column(8)
	outer_insp.size_flags_horizontal = SIZE_EXPAND_FILL
	outer_insp.size_flags_vertical = SIZE_EXPAND_FILL
	_inspector_panel.add_child(outer_insp)

	_inspector = _column(6)
	_inspector.size_flags_horizontal = SIZE_EXPAND_FILL
	_inspector.size_flags_vertical = SIZE_EXPAND_FILL
	outer_insp.add_child(_inspector)

	_leave_slot = _column(0)
	_leave_slot.size_flags_horizontal = SIZE_EXPAND_FILL
	outer_insp.add_child(_leave_slot)

	_apply_tab(_active_tab)
	_build_hover_card()
	set_process(false)

	var first = C._ship(str(state.get("uid", "")))
	if first == null:
		first = C.flagshipOf()
	if first == null and not C.RUN["fleet"].is_empty():
		first = C.RUN["fleet"][0]
	if first != null:
		_select(first, false)
	else:
		_inspector.add_child(_word("No bio-ships in the bio-fleet." if C._is_chorus() else "No ships in the fleet.", GS.TEXT2))


func _build_head(page: VBoxContainer) -> void:
	var bar := _row(14)
	bar.size_flags_horizontal = SIZE_EXPAND_FILL
	page.add_child(bar)
	# Narrow windows and Larger text (issue 3005 sweep): the tabs take their own row under the title and purse.
	var tab_host: BoxContainer = bar
	if _compact:
		tab_host = _row(0)
		tab_host.alignment = BoxContainer.ALIGNMENT_CENTER
		page.add_child(tab_host)

	# Top-left: SHIPYARD machined title plate + Shipyard details disclosure trigger
	var title_plate := _panel(sy_theme.header_box(k, 16.0, 6.0))
	title_plate.size_flags_vertical = SIZE_SHRINK_BEGIN
	var title_col := _column(2)
	title_plate.add_child(title_col)
	var is_ch: bool = bool(C._is_chorus())
	var title_lbl := Kit.heading("Growth Cradle" if is_ch else "Shipyard", 34, k, SYTheme.TEXT)
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	title_col.add_child(title_lbl)
	_details_box = Kit.disclosure(title_col, "Growth Cradle details" if is_ch else "Shipyard details", "Shipyard list", k)
	var details_btn: Button = title_col.get_child(title_col.get_child_count() - 2)
	details_btn.add_theme_color_override("font_color", SYTheme.TEXT2)   # cool quiet ink on the gunmetal plate (Neon r7)
	var biomass: bool = C.hullKey() == "bio"
	if biomass:
		Kit.append_text(_details_box, "The Chorus pay everything in biomass: regrowth, new bio-ships, Marks, grafts, upgrade tracks, protocol rerolls, and the late market.", "Shipyard list", "detail", k)
	var pm: float = C.priceMult()
	var rate: String = C.numstr(snappedf(pm, 0.0001))
	var unit: String = "biomass" if biomass else ("credit" if pm == 1.0 else "credits")
	var rank: String = _fresh_rank_words()
	var hull_word: String = "bio-ships" if is_ch else "hulls"
	var service := "Regrowth costs" if is_ch else "Repairs cost"
	var plating := "carapace" if is_ch else "hull"
	Kit.append_text(_details_box, "%s %s %s per 2 %s, rounded up. A Mark upgrade adds 20%% %s and shields and 15%% damage. New %s come with a fresh %s." % [service, rate, unit, plating, plating, hull_word, rank], "Shipyard list", "detail", k)
	bar.add_child(title_plate)

	var left_sp := Control.new()
	left_sp.size_flags_horizontal = SIZE_EXPAND_FILL
	left_sp.mouse_filter = MOUSE_FILTER_IGNORE
	bar.add_child(left_sp)

	# Top-center: DRY DOCK | HULL BROKER | REFIT MARKET tabs
	var tab_strip := _row(2)
	tab_strip.size_flags_vertical = SIZE_SHRINK_BEGIN
	var tab_names: Array = [["drydock", "GROWTH BAY"], ["broker", "BIO-SHIP BROKER"], ["market", "GRAFT MARKET"]] if is_ch \
		else [["drydock", "DRY DOCK"], ["broker", "HULL BROKER"], ["market", "REFIT MARKET"]]
	for spec in tab_names:
		var tid: String = spec[0]
		var tb := Button.new()
		tb.text = spec[1]
		tb.set_meta("yard_tab", tid)
		sy_theme.style_tab_button(tb, k, tid == _active_tab)
		tb.pressed.connect(_set_tab.bind(tid))
		tab_strip.add_child(tb)
		_tab_buttons[tid] = tb
	tab_host.add_child(tab_strip)

	if not _compact:
		var right_sp := Control.new()
		right_sp.size_flags_horizontal = SIZE_EXPAND_FILL
		right_sp.mouse_filter = MOUSE_FILTER_IGNORE
		bar.add_child(right_sp)

	# Top-right: CREDITS / COMMAND POINTS plate + REPAIR FLEET / REFIT HOLD quick actions
	var right_col := _column(6)
	right_col.size_flags_horizontal = SIZE_SHRINK_END
	right_col.size_flags_vertical = SIZE_SHRINK_BEGIN
	bar.add_child(right_col)

	var res_plate := _panel(sy_theme.header_box(k, 14.0, 6.0))
	var res_row := HFlowContainer.new()
	res_row.alignment = FlowContainer.ALIGNMENT_END
	res_row.add_theme_constant_override("h_separation", px(18))
	res_row.add_theme_constant_override("v_separation", px(2))
	res_plate.add_child(res_row)
	if C.hullKey() == "bio":
		res_row.add_child(_inline_stat("BIOMASS", C.numstr(C.z0(C.RUN.get("bio")))))
	else:
		res_row.add_child(_inline_stat("CREDITS", C.numstr(C.RUN["credits"])))
	res_row.add_child(_inline_stat("COMMAND POINTS", C.numstr(C.fleetCP()) + "/" + C.numstr(C.commandCap())))
	right_col.add_child(res_plate)

	var quick_row := _row(8)
	quick_row.alignment = BoxContainer.ALIGNMENT_END
	right_col.add_child(quick_row)
	var repairs: Array = C.preview_op("repairAll")
	var hurt := repairs.any(func(row): return row["delta"] > 0)
	var rep_text: String = ("Regrow entire bio-fleet for " + _price(repairs[0], false) if hurt else "Bio-fleet fully regrown") if is_ch else ("Repair entire fleet for " + _price(repairs[0], false) if hurt else "Fleet fully repaired")
	repair_all = _campaign_button(rep_text, "repairAll")
	repair_all.alignment = HORIZONTAL_ALIGNMENT_CENTER
	repair_all.autowrap_mode = TextServer.AUTOWRAP_OFF
	var all_box := _with_reason(quick_row, repair_all, str(repairs[0]["disabled_reason"]), hurt)
	all_box.size_flags_horizontal = SIZE_FILL
	var rep_w := Kit.medium_font().get_string_size(repair_all.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(36)
	all_box.custom_minimum_size.x = minf(px(360), maxf(all_box.custom_minimum_size.x, rep_w))
	if hurt:
		_wire_preview(repair_all, "repairAll", "", -1, "Regrow bio-fleet" if is_ch else "Repair fleet", all_box)
	var hold_count: int = C.RUN["inventory"].size()
	var hold := _campaign_button(("GRAFT HOLD (%d)" if is_ch else "REFIT HOLD (%d)") % hold_count, "yardFleet")
	hold.alignment = HORIZONTAL_ALIGNMENT_CENTER
	hold.autowrap_mode = TextServer.AUTOWRAP_OFF
	quick_row.add_child(hold)


func _inline_stat(caption: String, value: String) -> HBoxContainer:
	var row := _row(8)
	var l := Kit.label(caption, 17, k, SYTheme.TEXT3, Kit.body_font(), false)
	var v := Kit.label(value, 18, k, SYTheme.TEXT, Kit.mono_font(), false)
	row.add_child(l)
	row.add_child(v)
	return row


func _set_tab(tab_id: String) -> void:
	_hide_weapon_hover()
	if _active_tab == tab_id:
		return
	_active_tab = tab_id
	state["tab"] = tab_id
	_apply_tab(tab_id)
	if tab_id == "broker":
		_open_first_offer()


# Opening the Hull Broker unfolds the first offer's details (main's old New hull link), without buying anything.
func _open_first_offer() -> void:
	if not is_instance_valid(_first_offer):
		return
	var toggle := _broker_box.get_child(_first_offer.get_index() - 1) as Button
	_first_offer.show()
	if toggle != null:
		toggle.set_pressed_no_signal(true)
	_go_to(_first_offer)


func _apply_tab(tab_id: String) -> void:
	for tid in _tab_buttons.keys():
		sy_theme.style_tab_button(_tab_buttons[tid], k, tid == tab_id)
	var drawer_open := tab_id != "drydock"
	if is_instance_valid(_tab_drawer):
		_tab_drawer.visible = drawer_open
	if is_instance_valid(_broker_box):
		_broker_box.visible = tab_id == "broker"
	if is_instance_valid(_market_box):
		_market_box.visible = tab_id == "market"
	if is_instance_valid(_fleet_scroll):
		_fleet_scroll.visible = tab_id == "drydock"


const PODIUM_HOLD := &"_shipyard_podium_hold"


# The UI owns this handle across page redraws. The podium stays parented to
# the current stage, and can be freed synchronously by this separate listener.
class PodiumHold extends RefCounted:
	var podium: Control
	var ui: CanvasLayer
	var run: Dictionary
	var sector: int
	var stop: Variant

	func _stop_key() -> Variant:
		var yard: Dictionary = ui.C.page.data.node
		# Fleet returns can supply only stock. Keep those yards distinct by reference.
		var id = yard.get("id")
		if id == null: return yard
		return str(id)

	func _init(owner_ui, bay: Control) -> void:
		ui = owner_ui
		podium = bay
		run = ui.C.RUN
		sector = run.sector
		stop = _stop_key()
		ui.C.changed.connect(check_stop)
		ui.tree_exiting.connect(release)

	func check_stop() -> void:
		if ui.C.page.get("kind") != "shipyard" or not is_same(run, ui.C.RUN) \
				or sector != run.sector or not is_same(stop, _stop_key()):
			release()

	func release() -> void:
		ui.remove_meta(PODIUM_HOLD)
		if is_instance_valid(podium): podium.free()


func _build_bay() -> Control:
	_stage = Control.new()
	_stage.name = "GantryBay"
	_stage.size_flags_horizontal = SIZE_EXPAND_FILL
	_stage.size_flags_vertical = SIZE_EXPAND_FILL
	_stage.custom_minimum_size = Vector2(px(280), px(360) if _compact else px(240))
	var backing := ColorRect.new()
	backing.color = SYTheme.WELL_BG
	backing.mouse_filter = MOUSE_FILTER_IGNORE
	backing.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.add_child(backing)

	var overlay := _row(10)
	overlay.mouse_filter = MOUSE_FILTER_IGNORE
	overlay.anchor_left = 0.0
	overlay.anchor_right = 1.0
	overlay.anchor_top = 0.0
	overlay.anchor_bottom = 0.0
	overlay.offset_left = px(10)
	overlay.offset_right = -px(10)
	overlay.offset_top = px(6)
	overlay.offset_bottom = px(30)
	_bay_status = _line("", GS.TEXT2)
	overlay.add_child(_bay_status)
	var fill := Control.new()
	fill.size_flags_horizontal = SIZE_EXPAND_FILL
	fill.mouse_filter = MOUSE_FILTER_IGNORE
	overlay.add_child(fill)
	_bay_code = _line("", GS.TEXT2, Kit.mono_font())
	_bay_code.visible = dev_codes()   # RULEBOOK 9.8: raw hull code stays behind --dev
	overlay.add_child(_bay_code)
	_stage.add_child(overlay)
	# issue 3763 run 2: the repair tip docks at the top of the gantry, never as a full-width row above the side columns.
	tip_dock = HBoxContainer.new()
	tip_dock.name = "TipDock"
	tip_dock.alignment = BoxContainer.ALIGNMENT_END
	tip_dock.anchor_left = 0.0
	tip_dock.anchor_right = 1.0
	tip_dock.offset_left = px(10)
	tip_dock.offset_right = -px(10)
	tip_dock.offset_top = px(34)
	tip_dock.hide()
	_stage.add_child(tip_dock)
	# Claim the bay synchronously. The old page can be deleted before deferred model setup.
	if ui.has_meta(PODIUM_HOLD):
		var held: PodiumHold = ui.get_meta(PODIUM_HOLD)
		held.check_stop()
		if is_instance_valid(held.podium):
			_podium = held.podium
			_podium.move_gantry(_stage)
			_stage.move_child(_podium, 1)
	return _stage


func _select(ship: Dictionary, keep_focus: bool) -> void:
	_hide_weapon_hover()
	_clear_preview(_preview_key, false)
	selected = ship
	state["uid"] = ship["uid"]
	_clear(_roster)
	var picked: Button = null
	for s: Dictionary in C.RUN["fleet"]:
		var slot := _roster_row(s)
		_roster.add_child(slot)
		if s["uid"] == ship["uid"]:
			picked = slot.get_meta("card_button", null) as Button
	if keep_focus and is_instance_valid(picked):
		picked.grab_focus()
	_build_inspector()
	_build_refits()
	_show_model(ship, false)


func _roster_row(ship: Dictionary) -> Control:
	var id: String = ship["uid"]
	var active: bool = id == selected["uid"]
	var d: Dictionary = C.derive(ship)
	var full: float = float(d["maxHp"])
	var hull: Dictionary = C.HULLS[ship["tpl"]]

	# Place ACTIVE tag cleanly above the selected card (matching Shipyard R6) so long ship names never truncate.
	var wrap := _column(2)
	wrap.size_flags_horizontal = SIZE_SHRINK_BEGIN
	wrap.size_flags_vertical = SIZE_SHRINK_END

	var tag_slot := Control.new()
	tag_slot.custom_minimum_size = Vector2(px(252), px(22))
	tag_slot.mouse_filter = MOUSE_FILTER_IGNORE
	if active:
		var badge := Kit.label("ACTIVE", 17, k, SYTheme.EMBER, Kit.head_font(), true)
		badge.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		badge.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		badge.mouse_filter = MOUSE_FILTER_IGNORE
		tag_slot.add_child(badge)
	wrap.add_child(tag_slot)

	var b := Button.new()
	b.text = ""
	sy_theme.style_fleet_card(b, k, active)
	b.set_meta("yard_ship", id)
	b.custom_minimum_size = Vector2(px(252), px(172))
	b.size_flags_vertical = SIZE_SHRINK_END
	b.pressed.connect(_select.bind(ship, true))
	var tip_lines := PackedStringArray([
		str(ship["name"]),
		"%s · Mark %s" % [hull["n"], C.roman(ship["mk"])],
		"%s %s/%s · Shield %s" % ["Carapace" if C._is_chorus() else "Hull", C.hull_text(ship["hp"]), C.hull_text(full), C.numstr(d["shMax"])],
	])
	var ab: Dictionary = C.ABILITIES.get(hull.get("ab"), {})
	if not ab.is_empty():
		tip_lines.append("%s: %s" % [str(ab["n"]), str(ab["d"])])
	var w_line := _wing_honors_line(ship, hull)
	if not w_line.is_empty():
		tip_lines.append(w_line)
	b.tooltip_text = "\n".join(tip_lines)
	wrap.add_child(b)
	wrap.set_meta("card_button", b)

	var inset := MarginContainer.new()
	inset.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right"]:   # clear of the kit command art's 12 px sides; its bottom keeps a 2 px drop shadow
		inset.add_theme_constant_override("margin_" + side, px(12))
	inset.add_theme_constant_override("margin_top", px(8))
	inset.add_theme_constant_override("margin_bottom", px(10))
	b.add_child(inset)

	var col := _column(2)
	inset.add_child(col)

	var name_line := Kit.role_label(str(ship["name"]).to_upper(), "Shipyard list", "name", k, SYTheme.TEXT, Kit.head_font())
	name_line.add_theme_font_size_override("font_size", px(22 if str(ship["name"]).length() <= 18 else 18))
	name_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_line.size_flags_horizontal = SIZE_EXPAND_FILL
	col.add_child(name_line)

	col.add_child(_word("%s · Mark %s" % [C.clsName(hull["cls"]), C.roman(ship["mk"])], SYTheme.TEXT2))

	# The 3/4 ship portrait (R3A/R6) filling its steel bezel edge-to-edge (no letterbox seams)
	var art_well := _panel(sy_theme.well_box(k, 2.0, 2.0))
	art_well.custom_minimum_size.y = px(60)
	art_well.size_flags_vertical = SIZE_EXPAND_FILL
	art_well.clip_contents = true
	col.add_child(art_well)
	var tr := TextureRect.new()
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var card_art := _get_card_portrait(ship)
	if card_art["texture"] != null:
		tr.texture = card_art["texture"]
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	else:
		var code := HT.code_for(C.factionOfTpl(ship["tpl"]), str(hull["cls"]))
		tr.texture = Kit.silhouette(code)
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.modulate = SYTheme.SILHOUETTE_TINT
	art_well.add_child(tr)

	# Compact Hull (bone / damaged) and Shield (Glacier) authored bars
	col.add_child(_card_bar("Carapace" if C._is_chorus() else "Hull", float(ship["hp"]), full, GS.hull_tint(float(ship["hp"]), full, SYTheme.HULL_BONE)))
	col.add_child(_card_bar("Shield", float(d["shMax"]), maxf(1.0, float(d["shMax"])), SYTheme.GLACIER))

	_ignore_input(inset)
	# A long name wraps to two lines (issue 3005: wrap, never truncate); the card grows to keep every line inside it.
	var fit_card := func():
		if is_instance_valid(b) and is_instance_valid(inset):
			b.custom_minimum_size.y = maxf(float(px(172)), inset.get_combined_minimum_size().y)
	inset.minimum_size_changed.connect(fit_card)
	inset.resized.connect(fit_card)
	return wrap


func _card_bar(label_text: String, val: float, full: float, tint: Color) -> HBoxContainer:
	var row := _row(8)
	var lbl := Kit.label(label_text, 17, k, SYTheme.TEXT2, Kit.body_font(), true)
	lbl.custom_minimum_size.x = px(78 if label_text == "Carapace" else 54)
	row.add_child(lbl)
	var bar := _meter(val, full, tint, 7)
	bar.size_flags_horizontal = SIZE_EXPAND_FILL
	bar.size_flags_vertical = SIZE_SHRINK_CENTER
	row.add_child(bar)
	return row


# The fallback side silhouette carries empty margins, so centred on the diagram it sat off the hull's middle and over
# the range labels. Crop it to its drawn pixels first (only when the installed top-down render is missing).
func _trimmed(tex: Texture2D) -> Texture2D:
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.is_empty():
		return tex
	if img.is_compressed():
		img = img.duplicate()
		if img.decompress() != OK:
			return tex
	var used := img.get_used_rect()
	if not used.has_area() or used.size == img.get_size():
		return tex
	return ImageTexture.create_from_image(img.get_region(used))


func _get_card_portrait(ship: Dictionary) -> Dictionary:
	var tpl := str(ship["tpl"])
	if not _card_portraits.has(tpl):
		_card_portraits[tpl] = YardPortrait.make_card_portrait(self, C, ship, Vector2i(px(280), px(80)))
	return _card_portraits[tpl]


func _get_topdown_portrait(ship: Dictionary) -> Dictionary:
	var tpl := str(ship["tpl"])
	if not _topdown_portraits.has(tpl):
		_topdown_portraits[tpl] = YardPortrait.make_topdown(self, C, ship, Vector2i(px(256), px(128)))
	return _topdown_portraits[tpl]


func _build_inspector() -> void:
	_clear(_inspector)
	_meters.clear()
	diagram = null
	var t: Dictionary = C.HULLS[selected["tpl"]]
	var d: Dictionary = C.derive(selected)
	var cap: Dictionary = selected["cap"]
	var fac: String = str(C.factionOfTpl(selected["tpl"]))

	# 1. Ship Title & Class/Mark/Faction subtitle
	var head_block := _column(2)
	var ship_name := Kit.role_label(str(selected["name"]).to_upper(), "Shipyard summary", "name", k, SYTheme.TEXT, Kit.head_font(), "display")
	ship_name.autowrap_mode = TextServer.AUTOWRAP_OFF
	ship_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head_block.add_child(ship_name)
	var sub_text := "%s · Mark %s · %s" % [str(t["n"]), C.roman(selected["mk"]), SYTheme.faction_display_name(C, fac)]
	var sub_lbl := Kit.role_label(sub_text, "Shipyard summary", "stats", k, SYTheme.TEXT2)
	sub_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	sub_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head_block.add_child(sub_lbl)
	_inspector.add_child(head_block)

	# 2. Scrollable inspector middle so any viewport height/scale fits cleanly without pushing the bay off-screen
	var insp_body_host: VBoxContainer = _inspector
	if not _compact:
		var outer_sc := _scroll()
		outer_sc.size_flags_vertical = SIZE_EXPAND_FILL
		_inspector.add_child(outer_sc)
		insp_body_host = _column(6)
		outer_sc.add_child(insp_body_host)

	# Captain portrait + Callsign/Name + 4 Machined Stat Tiles (ARMOR, SPEED, TURNS, COMMAND)
	_build_captain_and_tiles(insp_body_host, cap, t, d)

	# 3. Recessed Tactical Firing-Arc & Range Diagram Well + Right-side Hull / Shield readouts
	_build_diagram_well(insp_body_host, t, d)

	# 4. Damage / prize notes and live hover delta banner
	if float(selected["hp"]) < float(d["maxHp"]) and selected.get("yard_sections") is Dictionary:
		var cut := PackedStringArray()
		var recorded: Dictionary = Podium.damage_snapshot(selected, d["maxHp"])["sec"]
		for pair in [["prow", "Prow"], ["mid", "Mid"], ["eng", "Engines"]]:
			if recorded[pair[0]].get("broken") == true:
				cut.append(pair[1])
		if not cut.is_empty():
			insp_body_host.add_child(_word("Last battle damage · " + ", ".join(cut) + " lost", SYTheme.HULL_LOW))
	if C.jt(selected.get("ripped")):
		insp_body_host.add_child(_word("Captured prize, links ripped out.", SYTheme.TEXT2))

	_delta_caption = _word("", SYTheme.TEXT2, 17, Kit.medium_font())
	_delta_caption.hide()
	insp_body_host.add_child(_delta_caption)

	# 5. Lower Split: Armament rows (left) + Machined Action buttons (right)
	var lower := _row(12)
	lower.size_flags_horizontal = SIZE_EXPAND_FILL
	lower.size_flags_vertical = SIZE_EXPAND_FILL
	insp_body_host.add_child(lower)

	var arm_col := _column(6)
	arm_col.size_flags_horizontal = SIZE_EXPAND_FILL
	arm_col.size_flags_vertical = SIZE_EXPAND_FILL
	arm_col.size_flags_stretch_ratio = 1.65
	lower.add_child(arm_col)

	# Armament Header + Micro-legend
	var arm_head := _row(8)
	var arm_title := Kit.label("ARMAMENT", 22, k, SYTheme.TEXT, Kit.head_font(), false)
	arm_head.add_child(arm_title)
	var arm_sp := Control.new()
	arm_sp.size_flags_horizontal = SIZE_EXPAND_FILL
	arm_sp.mouse_filter = MOUSE_FILTER_IGNORE
	arm_head.add_child(arm_sp)
	var arm_legend := Kit.label("VOLLEY · RANGE · HIT AT RANGE", 17, k, SYTheme.TEXT3, Kit.body_font(), false)
	arm_legend.size_flags_horizontal = SIZE_SHRINK_END
	arm_legend.size_flags_vertical = SIZE_SHRINK_CENTER
	arm_head.add_child(arm_legend)
	arm_col.add_child(arm_head)
	arm_col.add_child(_divider())

	inspector_scroll = _scroll()
	inspector_scroll.custom_minimum_size.y = px(272)
	arm_col.add_child(inspector_scroll)

	var arm_body := _column(6)
	inspector_scroll.add_child(arm_body)
	_live_stats = _column(6)
	arm_body.add_child(_live_stats)
	_build_armament_rows(_live_stats, d)

	# Full Specs container (toggled by the FULL SPECS button in the right action stack)
	_full_specs_box = _column(4)
	_full_specs_box.hide()
	_live_stats.add_child(_full_specs_box)
	_populate_full_specs(_full_specs_box, t)

	_delta_stats = _column(4)
	_delta_stats.hide()
	arm_body.add_child(_delta_stats)

	var action_col := _column(6)
	action_col.custom_minimum_size.x = px(182 if not _compact else 164)
	action_col.size_flags_horizontal = SIZE_FILL
	action_col.size_flags_vertical = SIZE_EXPAND_FILL
	lower.add_child(action_col)
	_build_actions(action_col)

	# Bottom full-width Leave Shipyard bar lives in _leave_slot (docked by CampaignUI._page_finish)
	if not is_instance_valid(_docked_leave):
		var leave := _campaign_button(_leave_words(), "leaveYard")
		_style_leave_button(leave)
		_clear(_leave_slot)
		_leave_slot.add_child(leave)
		_docked_leave = leave


func dock_leave_button(b: Button) -> void:
	# CampaignUI passes its finishing Leave shipyard button here so R6 docks it full-width at the inspector foot.
	for ch in b.get_children():
		b.remove_child(ch)
		ch.queue_free()
	b.text = _leave_words()
	_style_leave_button(b)
	_clear(_leave_slot)
	_leave_slot.add_child(b)
	_docked_leave = b


func _leave_words() -> String:
	return "LEAVE GROWTH CRADLE" if C._is_chorus() else "LEAVE SHIPYARD"


func _style_leave_button(b: Button) -> void:
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	b.custom_minimum_size = Vector2(0, px(48))
	b.set_meta("finish", true)
	sy_theme.style_go_button(b, k, ui.cue_role("leaveYard", "primary"), 20.0)   # the kit's ember go action (T3.go)


func _build_captain_and_tiles(parent: VBoxContainer, cap: Dictionary, t: Dictionary, d: Dictionary) -> void:
	var row := _row(10)
	row.size_flags_horizontal = SIZE_EXPAND_FILL
	parent.add_child(row)

	var face_well := _panel(sy_theme.well_box(k, 2.0, 2.0))
	face_well.size_flags_vertical = SIZE_SHRINK_BEGIN
	face_well.add_child(_face(cap, 76))
	row.add_child(face_well)

	var right := _column(6)
	right.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(right)

	var cap_row := _row(8)
	var cs := Kit.role_label(str(cap["callsign"]).to_upper(), "Shipyard summary", "heading", k, SYTheme.TEXT, Kit.head_font())
	cs.add_theme_font_size_override("font_size", px(22))
	cs.autowrap_mode = TextServer.AUTOWRAP_OFF
	cap_row.add_child(cs)
	var full_cap := "%s %s" % [C.rankName(cap), str(cap["full_name"])]
	var cap_lbl := Kit.role_label("· " + full_cap, "Shipyard summary", "captain", k, SYTheme.TEXT2)
	cap_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	cap_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	cap_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
	cap_row.add_child(cap_lbl)
	right.add_child(cap_row)

	# Tooltip on captain details + promotion perk action if pending
	var rank := int(cap["rank"])
	var xp := float(cap["xp"])
	var next: float = C.RANK_XP[rank + 1] if rank + 1 < C.RANK_XP.size() else 0.0
	var cap_tip := PackedStringArray([full_cap])
	cap_tip.append("XP %s / %s" % [C.numstr(xp), C.numstr(next)] if next > 0 else "%s XP · Highest rank" % C.numstr(xp))
	var trait_line := str(cap["trait_line"])
	if not trait_line.is_empty():
		cap_tip.append(trait_line)
	for perk in cap["perks"]:
		cap_tip.append(str(C.PERKS[perk]["n"]) + ". " + str(C.PERKS[perk]["d"]))
	face_well.mouse_filter = MOUSE_FILTER_PASS
	face_well.tooltip_text = "\n".join(cap_tip)
	cap_lbl.mouse_filter = MOUSE_FILTER_PASS
	cap_lbl.tooltip_text = face_well.tooltip_text

	if C.jt(cap["pending"]):
		right.add_child(_campaign_button("Choose promotion perk", "promote", selected["uid"]))

	# The four ship stats: ARMOR, SPEED, TURNS, COMMAND (values from C.derive and tables.json, hover words from rules.gd).
	# Issue 3352 run 4 (Audit #4 check 4, "remove every card"): passive numbers get no frame; type and spacing carry them.
	var tiles := _row(18)
	tiles.size_flags_horizontal = SIZE_EXPAND_FILL
	right.add_child(tiles)
	var tips := SYTheme.stat_tips(C, sy_theme.rules(), selected, d)
	tiles.add_child(_stat_tile("ARMOR", C.pct(d["armor"]), tips["ARMOR"]))
	tiles.add_child(_stat_tile("SPEED", C.numstr(d["speed"]), tips["SPEED"]))
	tiles.add_child(_stat_tile("TURNS", C.numstr(d["turns"]), tips["TURNS"]))
	tiles.add_child(_stat_tile("COMMAND", C.numstr(t["cp"]), tips["COMMAND"]))


func _stat_tile(caption: String, value: String, tip: String) -> Control:
	var p := MarginContainer.new()
	for side in ["margin_left", "margin_right"]:
		p.add_theme_constant_override(side, 0)
	p.add_theme_constant_override("margin_top", px(4))
	p.add_theme_constant_override("margin_bottom", px(4))
	p.size_flags_horizontal = SIZE_EXPAND_FILL
	p.mouse_filter = MOUSE_FILTER_PASS
	p.tooltip_text = "%s: %s\n%s" % [caption, value, tip]
	p.set_meta("yard_stat_tile", caption)
	var v := _column(1)
	v.mouse_filter = MOUSE_FILTER_IGNORE
	p.add_child(v)
	var cl := Kit.label(caption, 17, k, SYTheme.TEXT3, Kit.body_font(), false)
	cl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var vl := Kit.label(value, 20, k, SYTheme.TEXT, Kit.mono_font(), false)
	vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(cl)
	v.add_child(vl)
	return p


func _build_diagram_well(parent: VBoxContainer, t: Dictionary, d: Dictionary) -> void:
	var well := _panel(sy_theme.bench_box(k, 8.0, 8.0))   # the arc bench: the yard's one IDENTITY frame (R578 check 5)
	well.size_flags_horizontal = SIZE_EXPAND_FILL
	well.custom_minimum_size.y = px(280)
	parent.add_child(well)

	var hbox := _row(8)
	hbox.size_flags_horizontal = SIZE_EXPAND_FILL
	hbox.size_flags_vertical = SIZE_EXPAND_FILL
	well.add_child(hbox)

	# Left: Real-rules firing arc & hex range schematic
	diagram = Diagram.new()
	diagram.name = "ShipyardArcDiagram"
	diagram.size_flags_horizontal = SIZE_EXPAND_FILL
	diagram.size_flags_vertical = SIZE_EXPAND_FILL
	diagram.custom_minimum_size = Vector2(px(280), px(262))
	var td := _get_topdown_portrait(selected)
	var td_tex: Texture2D = td["texture"]
	var flip_sil := false
	if td_tex == null:
		var code := HT.code_for(C.factionOfTpl(selected["tpl"]), str(t["cls"]))
		td_tex = _trimmed(Kit.silhouette(code))
		flip_sil = true
	diagram.configure(C, selected, d, k, td_tex, flip_sil, sy_theme.shield_ring_texture())
	hbox.add_child(diagram)

	# Right: Compact HULL & SHIELD numeric readouts + previewable authored meters
	var side := _column(6)
	side.custom_minimum_size.x = px(112)
	side.size_flags_horizontal = SIZE_FILL
	side.size_flags_vertical = SIZE_SHRINK_BEGIN
	hbox.add_child(side)

	var hull_tint := GS.hull_tint(float(selected["hp"]), float(d["maxHp"]), SYTheme.HULL_BONE)   # issue 3352 run 4: the battle HUD's 35% line
	if hull_tint == GS.HULL_LOW:
		hull_tint = SYTheme.HULL_LOW_BENCH   # 5.4:1 on the gunmetal bench (Neon r7)
	var hl := Kit.label("CARAPACE" if C._is_chorus() else "HULL", 17, k, SYTheme.TEXT2, Kit.body_font(), false)
	hl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	side.add_child(hl)
	var hv := Kit.label("%s/%s" % [C.hull_text(selected["hp"]), C.hull_text(d["maxHp"])], 22, k, hull_tint, Kit.head_font(), false)
	hv.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	side.add_child(hv)
	var hull_meter := _meter(float(selected["hp"]), float(d["maxHp"]), hull_tint, 7)
	hull_meter.set_meta("yard_meter", "hull")
	hull_meter.set_meta("full", float(d["maxHp"]))
	_meters["hull"] = hull_meter
	side.add_child(hull_meter)

	var sp := Control.new()
	sp.custom_minimum_size.y = px(6)
	sp.mouse_filter = MOUSE_FILTER_IGNORE
	side.add_child(sp)

	var sl := Kit.label("SHIELD", 17, k, SYTheme.TEXT2, Kit.body_font(), false)
	sl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	side.add_child(sl)
	var sv := Kit.label(C.numstr(d["shMax"]), 22, k, SYTheme.GLACIER, Kit.head_font(), false)
	sv.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	side.add_child(sv)
	var sh_meter := _meter(float(d["shMax"]), maxf(1.0, float(d["shMax"])), SYTheme.GLACIER, 7)
	sh_meter.set_meta("yard_meter", "shield_pool")
	sh_meter.set_meta("full", float(d["shMax"]))
	_meters["shield_pool"] = sh_meter
	side.add_child(sh_meter)


func _build_armament_rows(parent: VBoxContainer, d: Dictionary) -> void:
	var weapons: Array = d.get("weapons", [])
	if weapons.is_empty():
		parent.add_child(_word("No mounted weapons.", SYTheme.TEXT2))
		return
	for i in weapons.size():
		var w: Dictionary = weapons[i]
		var info := SYTheme.weapon_summary(C, d, w, sy_theme.rules())
		var row_wrap := _column(4)
		row_wrap.mouse_filter = MOUSE_FILTER_PASS
		row_wrap.set_meta("yard_weapon_row", i)
		row_wrap.set_meta("weapon_summary", info)
		row_wrap.mouse_entered.connect(_show_weapon_hover.bind(row_wrap, info, i))
		row_wrap.mouse_exited.connect(_hide_weapon_hover.bind(row_wrap))
		row_wrap.tree_exiting.connect(_hide_weapon_hover.bind(row_wrap))
		row_wrap.gui_input.connect(func(ev: InputEvent):
			if ev is InputEventMouseButton:
				_hide_weapon_hover(row_wrap))

		var hrow := _row(10)
		hrow.mouse_filter = MOUSE_FILTER_IGNORE
		row_wrap.add_child(hrow)

		var arc_rect := TextureRect.new()
		arc_rect.texture = sy_theme.arc_icon(info["arc"])
		arc_rect.custom_minimum_size = Vector2.ONE * px(32)
		arc_rect.size_flags_vertical = SIZE_SHRINK_CENTER
		arc_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		arc_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		arc_rect.mouse_filter = MOUSE_FILTER_IGNORE
		hrow.add_child(arc_rect)

		var text_col := _column(2)
		text_col.size_flags_horizontal = SIZE_EXPAND_FILL
		text_col.mouse_filter = MOUSE_FILTER_IGNORE
		hrow.add_child(text_col)

		var title_lbl := Kit.label("%s · %s" % [info["name"], info["arc_label"]], 17, k, SYTheme.TEXT, Kit.medium_font(), true, 220.0)
		title_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
		text_col.add_child(title_lbl)

		var detail_row := _row(6)
		detail_row.mouse_filter = MOUSE_FILTER_IGNORE
		text_col.add_child(detail_row)
		var btex := sy_theme.badge_icon(info["badge_kind"])
		if btex != null:
			var bicon := TextureRect.new()
			bicon.texture = btex
			bicon.custom_minimum_size = Vector2.ONE * px(17)
			bicon.size_flags_vertical = SIZE_SHRINK_CENTER
			bicon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			bicon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			bicon.mouse_filter = MOUSE_FILTER_IGNORE
			detail_row.add_child(bicon)
		var stat_lbl := Kit.label(info["summary_line"], 17, k, SYTheme.TEXT2, Kit.body_font(), true, 200.0)
		stat_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
		detail_row.add_child(stat_lbl)

		parent.add_child(row_wrap)
		if i < weapons.size() - 1:
			parent.add_child(_divider())


func _populate_full_specs(specs: VBoxContainer, t: Dictionary) -> void:
	specs.add_child(_divider())
	Manifest.append_specs(specs, C, selected, k)
	var is_ch: bool = bool(C._is_chorus())
	specs.add_child(_section("Fitted grafts" if is_ch else "Fitted refits"))
	var mods: Array = selected["mods"]
	if mods.is_empty():
		specs.add_child(_word("None fitted", SYTheme.TEXT2))
	for mod in mods:
		specs.add_child(Kit.role_label(C.modName(mod), "Full specs", "refit", k, SYTheme.TEXT))
		Kit.append_text(specs, str(C.MODULES[mod]["d"]), "Full specs", "refit_d", k)
	specs.add_child(_word("%d of %d slots used" % [mods.size(), int(C.z0(t.get("slots")))], SYTheme.TEXT2))
	var wing_line := _wing_honors_line(selected, t)
	if not wing_line.is_empty():
		specs.add_child(_section("Wing honors"))
		Kit.append_text(specs, wing_line, "Full specs", "refit_d", k)


func _wing_honors_line(ship: Dictionary, hull: Dictionary) -> String:
	var has_wings: bool = hull.get("ab") == "launch" or (C.flagshipOf() != null and C.flagshipOf()["uid"] == ship["uid"] and C.RUN.get("aspect") == "hive")
	var wperks: Array = C.or_(ship.get("wingPerks"), [])
	if not has_wings and wperks.is_empty():
		return ""
	var wxp := int(float(C.z0(ship.get("wingXp"))))
	var wnext := 0
	for th in C.or_(C.TB.get("WING_XP"), [3, 8, 15]):
		if wxp < int(th):
			wnext = int(th)
			break
	if not wperks.is_empty():
		var parts := PackedStringArray()
		for wk in wperks:
			var wp: Dictionary = C.TB.get("WING_PERKS", {}).get(wk, {})
			parts.append("%s (%s)" % [str(wp.get("n", wk)), str(wp.get("d", "")).trim_suffix(".")])
		var tail := (" · %d/%d kills to next honor" % [wxp, wnext]) if wnext > 0 else " · max honors"
		return "Wing honors: " + ", ".join(parts) + tail
	return "Wing honors: %d/%d wing kills to first honor" % [wxp, wnext] if wnext > 0 else ""


func _build_actions(action_col: VBoxContainer) -> void:
	var uid: String = selected["uid"]
	var repairs: Array = C.preview_op("repair", uid)
	var mark: Dictionary = ui._preview_row(C.preview_op("upgradeMk", uid), "mark")
	var mark_price: String = _price(mark, true)
	var is_ch: bool = bool(C._is_chorus())
	var plating := "Carapace" if is_ch else "Hull"
	var mark_label: String = "%s to Mk %s\n%s" % [plating, C.roman(mark["new"]), mark_price] if mark["old"] < 3 else "Max %s Mark" % plating

	var repair_label: String = ui._yard_repair_label(repairs, " biomass" if repairs[0]["currency"] == "bio" else "")
	var b := _campaign_button(repair_label, "repair", uid)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	var item := _with_reason(action_col, b, str(repairs[0]["disabled_reason"]), repair_label not in ["Fully repaired", "Fully regrown"])
	_wire_preview(b, "repair", uid, -1, "Regrow" if is_ch else "Repair", item)

	b = _campaign_button(mark_label, "upgradeMk", uid)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	if mark["old"] < 3:
		b.tooltip_text = "Upgrade %s to Mark %s (+20%% %s and shields, +15%% weapon damage) for %s" % ["bio-ship carapace" if is_ch else "ship hull", C.roman(mark["new"]), plating.to_lower(), mark_price]
	item = _with_reason(action_col, b, str(mark["disabled_reason"]))
	_wire_preview(b, "upgradeMk", uid, -1, plating + " to Mk " + C.roman(mark["new"]), item)

	var fit: Array = []
	for i in C.RUN["inventory"].size():
		if C.preview_op("refit", uid, i)[0]["disabled_reason"].is_empty():
			fit.append(i)
	var refit_reason := "The hold is empty." if C.RUN["inventory"].is_empty() else (("No compatible graft." if is_ch else "No compatible refit.") if fit.is_empty() else "")
	b = _order_button("FIT GRAFT" if is_ch else "FIT REFIT", func():
		_set_tab("market")
		_go_to(_refits))
	b.disabled = not refit_reason.is_empty()
	item = _with_reason(action_col, b, refit_reason, not C.RUN["inventory"].is_empty())
	if fit.size() == 1:
		_wire_preview(b, "refit", uid, fit[0], ("Graft " if is_ch else "Fit ") + C.modName(C.RUN["inventory"][fit[0]]), item)

	var specs_btn := _order_button("FULL SPECS", func():
		if is_instance_valid(_full_specs_box):
			_full_specs_box.visible = not _full_specs_box.visible
			if _full_specs_box.visible and is_instance_valid(inspector_scroll):
				inspector_scroll.ensure_control_visible.call_deferred(_full_specs_box))
	specs_btn.toggle_mode = true
	specs_btn.set_meta("disclosure", "Full specs")
	action_col.add_child(specs_btn)

	# Decommission stays apart from the work orders because its confirmation cannot be undone (issue #2029).
	var gap := Control.new()
	gap.custom_minimum_size.y = px(12)
	gap.size_flags_vertical = SIZE_EXPAND_FILL
	gap.mouse_filter = MOUSE_FILTER_IGNORE
	action_col.add_child(gap)
	action_col.add_child(_divider())
	var cash := _price({"cost": C.sellValue(selected), "currency": C.hullKey()})
	b = _campaign_button(("Reabsorb\n+" if is_ch else "Decommission\n+") + cash, "sellShip", uid)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	var apart := _with_reason(action_col, b, ("Keep at least one bio-ship." if is_ch else "Keep at least one ship.") if b.disabled else "")
	apart.name = "ApartRow"


func _build_refits() -> void:
	_clear(_refits)
	if C.RUN["inventory"].is_empty():
		return
	var is_ch: bool = bool(C._is_chorus())
	_refits.add_child(_section("Grafts in hold" if is_ch else "Refits in hold"))
	var uid: String = selected["uid"]
	for i in C.RUN["inventory"].size():
		var mod: String = C.RUN["inventory"][i]
		var name: String = ("Graft " if is_ch else "Fit ") + C.modName(mod)
		var rows: Array = C.preview_op("refit", uid, i)
		var b := _campaign_button(name, "equip", "%d:%s" % [i, uid], mod)
		b.disabled = not str(rows[0]["disabled_reason"]).is_empty()
		b.tooltip_text = str(C.MODULES[mod]["d"])
		var item := _with_reason(_refits, b, str(rows[0]["disabled_reason"]))
		_wire_preview(b, "refit", uid, i, name, item)


func _build_market() -> void:
	var is_ch: bool = bool(C._is_chorus())
	# Hull Broker tab contents: Hulls for sale, Captured hulls, Recovered cores
	_hull_offers = _section("Bio-ships to grow" if is_ch else "Hulls for sale")
	_broker_box.add_child(_hull_offers)
	for h: String in stock["hulls"]:
		_hull_for_sale(h, false)
	var captured := _captured()
	if not captured.is_empty():
		_broker_box.add_child(_section("Captured hulls"))
		_broker_box.add_child(_word("Links ripped out. No synchronized fire or Archive restore.", SYTheme.TEXT2))
	for h: String in captured:
		_hull_for_sale(h, true)
	var cores: Array = C.or_(C.RUN.get("cores"), [])
	if not cores.is_empty():
		_broker_box.add_child(_section("Recovered mind-stamps"))
		_broker_box.add_child(_word("Each mind-stamp rebuilds its ship at Mk I, full hull, no refits.", SYTheme.TEXT2))
	for i in cores.size():
		_broker_box.add_child(_word(str(C.HULLS[cores[i]]["n"]), SYTheme.TEXT, 18, Kit.medium_font()))
		ui._hull_summary(_broker_box, C.incoming_ship(cores[i]), "core:" + str(i))
		var b := _campaign_button("Rebuild for " + C.numstr(C.coreCost(cores[i])) + " credits", "restoreCore", i, cores[i])
		var reason := "Not enough credits." if float(C.RUN["credits"]) < float(C.coreCost(cores[i])) else "Not enough command points."
		_with_reason(_broker_box, b, reason if b.disabled else "")

	# Refit Market tab contents: Late market, Refits for sale, Class refits
	if stock.get("late") is Dictionary:
		_market.add_child(_section("Late market"))
		for o: Dictionary in C.lateShopOffers():
			var relic: bool = o["kind"] == "relic"
			var title: String = C.relicName(o["r"]) if relic else "Command expansion"
			_market.add_child(_word(title, SYTheme.TEXT, 18, Kit.medium_font()))
			_market.add_child(_word(C.relicText(o["r"]) if relic else "+1 command point for the rest of the run.", SYTheme.TEXT2))
			if C.jt(o["done"]):
				_market.add_child(_word("Grown" if is_ch else "Bought", SYTheme.TEXT2))
			elif C.jt(o.get("full")):
				_market.add_child(_word("Already at the limit", SYTheme.TEXT2))
			else:
				_with_reason(_market, _campaign_button(("Grow for " if is_ch else "Buy for ") + C.numstr(o["cost"]) + C.shopWord(o["cost"]), "lateBuy", o["id"]), "" if o["ok"] else "Not enough funds.")
	_market.add_child(_section("Grafts for sale" if is_ch else "Refits for sale"))
	for i in stock["mods"].size():
		var mod: String = stock["mods"][i]
		_market.add_child(_word(C.modName(mod), SYTheme.TEXT, 18, Kit.medium_font()))
		_market.add_child(_word(str(C.MODULES[mod]["d"]), SYTheme.TEXT2))
		if C._has_num(stock["sold"], i):
			_market.add_child(_word("Grafted" if is_ch else "Bought", SYTheme.TEXT2))
		else:
			var quote: Dictionary = C.preview_op("buyMod", "", i)[0]
			_with_reason(_market, _campaign_button(("Graft for " if is_ch else "Buy for ") + _price(quote), "buyMod", i, mod), str(quote["disabled_reason"]))
			var fit_ship = selected if (not selected.is_empty() and C.canFitModule(selected, mod)) else null
			if fit_ship == null:
				for fs in C.RUN["fleet"]:
					if C.canFitModule(fs, mod):
						fit_ship = fs
						break
			if fit_ship != null:
				var fit_verb := "Grow & graft on " if is_ch else "Buy & fit on "
				var fit_btn := _campaign_button(fit_verb + str(fit_ship["name"]), "buyFitMod", "%d:%s" % [i, str(fit_ship["uid"])], mod)
				fit_btn.tooltip_text = "%s%s for %s in one click." % [fit_verb, str(fit_ship["name"]), _price(quote)]
				_with_reason(_market, fit_btn, str(quote["disabled_reason"]), false)
	_market.add_child(_section("Class grafts" if is_ch else "Class refits"))
	_market.add_child(_word("A class graft upgrades every bio-ship of that class you own now or later. +6% carapace and +6% damage per level." if is_ch else "A class refit upgrades every ship of that class you own now or later. +6% hull and +6% damage per level.", SYTheme.TEXT2))
	for cls in C.fleetClasses():
		var lv := int(C.classTrack(cls))
		var mx := int(C.CLASS_TRACK_MAX)
		var price: float = C.classTrackCost(cls)
		var desc: String = C.clsName(cls) + " " + "●".repeat(lv) + "○".repeat(mx - lv)
		var b := _campaign_button(desc + (" (full)" if lv >= mx else " for " + C.numstr(price) + C.shopWord(price)), "buyTrack", cls)
		_with_reason(_market, b, ("Maximum refit level." if lv >= mx else "Not enough funds.") if b.disabled else "")


func _hull_for_sale(tpl: String, captured: bool) -> void:
	var hull: Dictionary = C.HULLS[tpl]
	var offer := PreviewOp.plan(C, "buyHull", tpl, -1)
	var quote: Dictionary = offer["rows"][0]
	var name: String = hull["n"]
	var name_lbl := Kit.role_label(name, "Shipyard list", "stock name", k, SYTheme.TEXT, Kit.medium_font())
	name_lbl.custom_minimum_size.x = px(380)
	name_lbl.size.x = float(px(380))
	_broker_box.add_child(name_lbl)
	var points: float = hull["cp"]
	var is_ch_hull := bool(C._is_chorus())
	_broker_box.add_child(Kit.role_label("%s · %s command point%s" % [C.clsName(hull["cls"]), C.numstr(points), "" if points == 1 else "s"], "Shipyard list", "stats", k, SYTheme.TEXT2))
	var derived_offer: Dictionary = C.derive(offer["ship"])
	var w_counts := {}
	var w_order := []
	for w in derived_offer.get("weapons", []):
		var wn := str(w.get("n", ""))
		if wn.is_empty(): continue
		if not w_counts.has(wn):
			w_counts[wn] = 0
			w_order.append(wn)
		w_counts[wn] = int(w_counts[wn]) + 1
	var w_parts := PackedStringArray()
	for wn in w_order:
		var cnt := int(w_counts[wn])
		w_parts.append(("%dx %s" % [cnt, wn]) if cnt > 1 else wn)
	if not w_parts.is_empty():
		Kit.append_text(_broker_box, "Weapons: " + ", ".join(w_parts), "Shipyard list", "detail", k, SYTheme.TEXT2)
	var ab_d: Dictionary = C.ABILITIES.get(hull.get("ab"), {})
	var ab_text: String = ("Ability: " + str(ab_d["n"])) if not ab_d.is_empty() else "No special ability"
	var slot_n := int(C.z0(hull.get("slots")))
	var slot_word := ("graft" if is_ch_hull else "refit") + (" slot" if slot_n == 1 else " slots")
	Kit.append_text(_broker_box, "%s · %d %s" % [ab_text, slot_n, slot_word], "Shipyard list", "detail", k, SYTheme.TEXT2)
	var summary := Kit.disclosure(_broker_box, "Offer details", "Shipyard list", k)
	if _first_offer == null:
		_first_offer = summary
	if C.jt(hull.get("variant")):
		Kit.append_text(summary, str(C.HULL_VARIANTS[hull["variant"]]["d"]), "Shipyard list", "detail", k)
	ui._hull_summary(summary, offer["ship"], ("cap:" if captured else "yard:") + tpl)
	var b := _campaign_button(("Grow for " if bool(C._is_chorus()) else "Buy for ") + _price(quote), "buyHull", tpl)
	var item := _with_reason(_broker_box, b, str(quote["disabled_reason"]))
	_wire_preview(b, "buyHull", tpl, -1, name, item)


# issue 3786: a bought hull's captain belongs to the hull's own faction (campaign.gd incoming_ship), not the run's.
# Name that rank 0 title when every hull on sale shares it; otherwise say it without a title.
func _fresh_rank_words() -> String:
	var titles := {}
	for h in stock.get("hulls", []) + _captured() + C.or_(C.RUN.get("cores"), []):
		titles[str(C.CAPTAINS[C.factionOfTpl(h)]["ranks"][0]).to_lower()] = true
	if titles.is_empty(): return str(C.CAPTAINS[C.RUN["fac"]]["ranks"][0]).to_lower()
	if titles.size() == 1: return str(titles.keys()[0])
	return "captain at their own faction's first rank"


func _captured() -> Array:
	return stock["cap"] if stock.get("cap") is Array else []


func _wire_preview(button: Button, action: String, key: String, slot: int, label: String, item: Control) -> void:
	var id := "%s:%s:%s:%s" % [action, key, slot, button.get_instance_id()]
	var show := _preview.bind(id, action, key, slot, label)
	var hide := _clear_preview.bind(id)
	item.mouse_entered.connect(show)
	item.mouse_exited.connect(hide)
	button.mouse_entered.connect(show)
	button.mouse_exited.connect(func():
		if not item.get_global_rect().has_point(item.get_global_mouse_position()):
			hide.call())
	button.focus_entered.connect(show)
	button.focus_exited.connect(hide)
	button.set_meta("yard_preview", id)


func _preview(id: String, action: String, key: String, slot: int, label: String) -> void:
	_hide_weapon_hover()
	if selected.is_empty() or not is_instance_valid(_delta_stats) or C.modal_d != null:
		return
	if _preview_key == id:
		return
	_reset_meters()
	_preview_key = id
	var plan := PreviewOp.plan(C, action, key, slot)
	var changes: Array = plan["rows"].filter(func(r): return not is_zero_approx(float(r["delta"])))
	_clear(_delta_stats)
	_delta_stats.add_child(_section("Preview"))
	var emphasis: Dictionary = {}
	for row: Dictionary in changes:
		if emphasis.is_empty():
			emphasis = row
		var name := _stat_name(row, plan)
		var val := _change_text(row)
		var rendered := _word(name + " " + val, GS.VERD if row["is_better"] else GS.BLOOD, 17, Kit.mono_font())
		rendered.set_meta("preview_row", row.duplicate())
		_delta_stats.add_child(rendered)
	if changes.is_empty():
		_delta_stats.add_child(_word("No stats change.", SYTheme.TEXT2))
	_live_stats.hide()
	_delta_stats.show()
	_delta_caption.text = "Preview · %s" % label
	if not emphasis.is_empty():
		_delta_caption.text = _stat_name(emphasis, plan) + " " + _change_text(emphasis)
		_delta_caption.add_theme_color_override("font_color", GS.VERD if emphasis["is_better"] else GS.BLOOD)
	else:
		_delta_caption.add_theme_color_override("font_color", SYTheme.TEXT2)
	_delta_caption.show()
	var uid: String = selected["uid"]
	var for_ship: Array = changes.filter(func(r): return r["ship_uid"] == uid or action == "buyHull")
	var projected_full: float = _meters["hull"].get_meta("full")
	for row: Dictionary in for_ship:
		if row["stat_key"] == "max_hull":
			projected_full = row["new"]
	for row: Dictionary in for_ship:
		var stat: String = row["stat_key"]
		if _meters.has(stat):
			var meter: Control = _meters[stat]
			meter.set_meta("next", row["new"])
			meter.set_meta("denom", maxf(float(meter.get_meta("full")), projected_full if stat == "hull" else float(row["new"])))
			meter.queue_redraw()
	_pending_model += 1
	if action == "buyHull" and is_inside_tree():
		if is_instance_valid(_podium):
			_podium.preview_repair()
		_preview_model_after(_pending_model, plan["ship"])
	else:
		if not _preview_tpl.is_empty():
			_show_model(selected, false)
		if is_instance_valid(_podium):
			var projected: Dictionary = {}
			if action in ["repair", "repairAll"] and plan["reason"].is_empty():
				for entry: Dictionary in plan["entries"]:
					if entry["after"]["uid"] == uid:
						projected = entry["after"]
						break
			_podium.preview_repair(projected)


func _preview_model_after(ticket: int, ship: Dictionary) -> void:
	await get_tree().create_timer(0.18).timeout
	if ticket == _pending_model and is_inside_tree() and not is_queued_for_deletion() and C.modal_d == null:
		_show_model(ship, true)


func _clear_preview(id: String, restore := true) -> void:
	if id.is_empty() or id != _preview_key:
		return
	_preview_key = ""
	_pending_model += 1
	_delta_caption.hide()
	_delta_stats.hide()
	_live_stats.show()
	_reset_meters()
	if not restore:
		_preview_tpl = ""
		return
	if not _preview_tpl.is_empty():
		_show_model(selected, false)
	elif is_instance_valid(_podium):
		_podium.preview_repair()


func _reset_meters() -> void:
	for meter: Control in _meters.values():
		if meter.has_meta("next"):
			meter.remove_meta("next")
		if meter.has_meta("denom"):
			meter.remove_meta("denom")
		meter.queue_redraw()


func _show_model(ship: Dictionary, candidate: bool) -> void:
	if C.page.get("kind") != "shipyard" or is_queued_for_deletion():
		return
	_preview_tpl = str(ship["tpl"]) if candidate else ""
	if not _stage.is_inside_tree():
		# ShipView's fitted mesh transforms are valid only after the bay has entered the tree.
		_show_initial_model.call_deferred(ship, candidate)
		return
	if not is_instance_valid(_podium):
		_podium = Podium.new()
		_podium.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_stage.add_child(_podium)
		_stage.move_child(_podium, 1)
		ui.set_meta(PODIUM_HOLD, PodiumHold.new(ui, _podium))
	_podium.modulate = Color(0.81, 0.9, 1.0) if candidate else Color.WHITE
	_podium.show_gantry_ship(C, ship, SYTheme.TEXT2, ui._reduce_motion(), candidate)
	_bay_code.text = _podium.code
	_bay_status.text = ("Offer preview · " if candidate else "") + ("Drag to orbit" if _podium.installed else "Model unavailable")


func _show_initial_model(ship: Dictionary, candidate: bool) -> void:
	if is_inside_tree() and not is_queued_for_deletion():
		_show_model(ship, candidate)


func _stat_name(row: Dictionary, plan: Dictionary) -> String:
	var key: String = row["stat_key"]
	if key.begins_with("weapon."):
		var parts := key.split(".")
		var guns: Array = C.derive(plan["ship"])["weapons"]
		return "%s · %s" % [guns[int(parts[1])]["n"], WEAPON_NAMES[parts[2]]]
	if plan["action"] == "repairAll":
		var ship = C._ship(row["ship_uid"])
		if ship != null and ship["uid"] != selected["uid"]:
			return ("%s carapace" if C._is_chorus() else "%s hull") % ship["name"]
	if C._is_chorus() and key in ["hull", "max_hull", "hull_regen"]:
		return {"hull": "Carapace", "max_hull": "Carapace capacity", "hull_regen": "Regrowth"}[key]
	return STAT_NAMES.get(key, key.capitalize())


func _change_text(row: Dictionary) -> String:
	var stat: String = row["stat_key"]
	return "%s to %s (%s%s)" % [_fmt(stat, row["old"]), _fmt(stat, row["new"]), "+" if row["delta"] > 0 else "", _fmt(stat, row["delta"])]


func _fmt(stat: String, value: float) -> String:
	if stat in ["armor", "crit"]:
		return C.pct(value)
	return C.numstr(snappedf(value, 0.01))


func _price(row: Dictionary, with_credits := true) -> String:
	var purse: String = row["currency"]
	return C.numstr(row["cost"]) + (" biomass" if purse == "bio" else (" credits" if purse == "credits" and with_credits else ""))


func _order_button(text: String, cb: Callable, role := "quiet") -> Button:
	var b := Button.new()
	b.text = text
	sy_theme.style_command_button(b, k, role, 17.0)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


func _campaign_button(text: String, action: String, arg = "", expected_item := "") -> Button:
	var role: String = "destructive" if action == "sellShip" else ui.cue_role(action, "quiet")
	var b := Button.new()
	b.text = text
	# Validate first so the kit plays the result of this press, even on a stale offer (issue 3703).
	b.pressed.connect(_activate.bind(b, _generation, action, arg, expected_item))
	# Decommission, the one order that cannot be undone, keeps the kit's command button and carries its warning in pale
	# rust words (SYTheme.DESTRUCTIVE_TEXT, 4.5:1 or better on the gunmetal face).
	sy_theme.style_command_button(b, k, role, 17.0)
	if action == "sellShip":
		Kit.wire_sound(b, ui.cue_role(action, "quiet"))
	Kit.set_text_role(b, "Shipyard list", "action", k, "hint")
	var found: Array = ui._find(C.page["acts"], action, arg)
	b.disabled = found.is_empty() or found[2] == 0
	ui.press_tag(b, action, arg)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.tooltip_text = text
	return b


func _disabled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		Kit.play("ui_cancel")


func _matches_slot(action: String, arg, expected_item: String) -> bool:
	var items: Variant
	match action:
		"restoreCore": items = C.RUN.get("cores")
		"equip": items = C.RUN.get("inventory")
		"buyMod", "buyFitMod": items = C.page["data"]["node"]["stock"].get("mods")
		_: return true
	var index := int(str(arg).get_slice(":", 0))
	return items is Array and index >= 0 and index < items.size() and items[index] == expected_item


# issue 3703: a press counts only on the live page generation and the same item in its slot, so a rapid double
# click charges once and an old button never buys whatever moved into its slot.
func _activate(button: Button, generation: int, action: String, arg, expected_item: String) -> void:
	var valid: bool = not button.disabled and button.is_inside_tree() and generation == state["generation"] \
		and C.page.get("kind") == "shipyard" and C.modal_d == null and is_same(C.page, _page) \
		and _matches_slot(action, arg, expected_item)
	Kit.wire_sound(button, ui.cue_role(action, "quiet") if valid else "back")
	if not valid:
		return
	# Consume the whole build before dispatch. Campaign changes immediately, UI redraws next frame.
	state["generation"] += 1
	var count: int = C.RUN["fleet"].size()
	ui._campaign_action(action, arg)
	if action == "buyHull" and C.RUN["fleet"].size() > count:
		state["uid"] = C.RUN["fleet"].back()["uid"]


static func dev_codes() -> bool:
	return "--dev" in OS.get_cmdline_user_args()


# A disabled reason prints once per group (the buttons under one section heading); the repeats keep it on hover.
# show_line false keeps it on hover only, for a button whose own words already say it (issue 3225 item 6).
func _with_reason(parent: Container, button: Button, reason: String, show_line := true) -> VBoxContainer:
	# Disabled buttons get pointer input but never emit the kit's pressed signal.
	if button.disabled:
		button.gui_input.connect(_disabled_input)
	var item := _column(1)
	if parent is HFlowContainer or parent is HBoxContainer:
		item.custom_minimum_size.x = minf(px(310), Kit.medium_font().get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(44))
		item.size_flags_horizontal = SIZE_FILL
	else:
		item.size_flags_horizontal = SIZE_EXPAND_FILL
	if not reason.is_empty():
		var said: Dictionary = _said_in(parent)
		if show_line and not said.has(reason):
			var why := Kit.role_label(reason, "Shipyard list", "hint", k, SYTheme.TEXT2)
			if parent is HFlowContainer or parent is HBoxContainer:
				item.custom_minimum_size.x = minf(px(310), maxf(item.custom_minimum_size.x, Kit.body_font().get_string_size(reason, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(4)))
			item.add_child(why)
			said[reason] = true
		var base_tip := button.tooltip_text if not button.tooltip_text.is_empty() else button.text
		button.tooltip_text = base_tip + "\n" + reason
		if reason in ["Not enough credits.", "Not enough biomass.", "Not enough funds."]:
			button.add_theme_color_override("font_disabled_color", GS.BLOOD)
	item.add_child(button)
	parent.add_child(item)
	return item


func _said_in(parent: Container) -> Dictionary:
	var group: Node = parent
	for i in range(parent.get_child_count() - 1, -1, -1):
		if parent.get_child(i).has_meta("yard_section"):
			group = parent.get_child(i)
			break
	if not group.has_meta("yard_said"):
		group.set_meta("yard_said", {})
	return group.get_meta("yard_said")


func _go_to(target: Control) -> void:
	if not is_instance_valid(target):
		return
	if _narrow_scroll != null:
		_narrow_scroll.ensure_control_visible(market_scroll)
	market_scroll.ensure_control_visible(target)


func _build_hover_card() -> void:
	_hover_card = PanelContainer.new()
	_hover_card.name = "RowHoverCard"
	_hover_card.top_level = true
	_hover_card.z_index = 40
	_hover_card.mouse_filter = MOUSE_FILTER_IGNORE
	_hover_card.add_theme_stylebox_override("panel", sy_theme.tooltip_box(k, 14.0, 10.0))
	_hover_label = Label.new()
	_hover_label.mouse_filter = MOUSE_FILTER_IGNORE
	_hover_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hover_label.add_theme_font_override("font", Kit.body_font())
	_hover_label.add_theme_font_size_override("font_size", px(17))
	_hover_label.add_theme_color_override("font_color", SYTheme.TEXT)
	_hover_card.add_child(_hover_label)
	_hover_card.hide()
	add_child(_hover_card)


func _show_weapon_hover(row: Control, info: Dictionary, weapon_idx: int) -> void:
	if not is_instance_valid(_hover_card) or not is_instance_valid(_hover_label) or C.modal_d != null:
		return
	_hover_row = row
	_hover_weapon_idx = weapon_idx
	_hover_by_pointer = row.get_global_rect().grow(4.0).has_point(get_global_mouse_position())
	if is_instance_valid(diagram):
		diagram.set_highlight_weapon(weapon_idx)
	var tip_text := str(info.get("tooltip", ""))
	if tip_text.is_empty():
		_hover_card.hide()
		return
	_hover_label.text = tip_text
	_hover_width_limit = -1.0
	_position_hover_card()
	_hover_card.show()
	set_process(true)


func _hide_weapon_hover(row: Control = null) -> void:
	if row != null and row != _hover_row:
		return
	_hover_row = null
	_hover_weapon_idx = -1
	_hover_by_pointer = false
	if is_instance_valid(_hover_card):
		_hover_card.hide()
	if is_instance_valid(diagram):
		diagram.set_highlight_weapon(-1)
	set_process(false)


func _process(_delta: float) -> void:
	if not is_instance_valid(_hover_row) or not _hover_row.is_visible_in_tree() or C.modal_d != null:
		_hide_weapon_hover()
		return
	if _hover_by_pointer and not _hover_row.get_global_rect().grow(3.0).has_point(get_global_mouse_position()):
		_hide_weapon_hover()
		return
	_position_hover_card()


func _measure_hover_card(width_limit: float) -> void:
	_hover_width_limit = width_limit
	var sb := _hover_card.get_theme_stylebox("panel")
	var pad := sb.get_minimum_size() if sb != null else Vector2(28.0, 20.0)
	var font := _hover_label.get_theme_font("font")
	var fs := _hover_label.get_theme_font_size("font_size")
	var nat_w := 0.0
	for line in _hover_label.text.split("\n"):
		nat_w = maxf(nat_w, ceilf(font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x))
	var card_w := minf(nat_w + pad.x + 2.0, width_limit)
	var text_w := maxf(float(px(160)), card_w - pad.x)
	var wrap_flags := TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	var text_h := ceilf(font.get_multiline_string_size(_hover_label.text, HORIZONTAL_ALIGNMENT_LEFT, text_w, fs, -1, wrap_flags).y)
	var line_sp := _hover_label.get_theme_constant("line_spacing")
	var line_count := maxi(1, roundi(text_h / maxf(1.0, font.get_height(fs))))
	var card_h := ceilf(text_h + float(maxi(0, line_count - 1) * line_sp) + pad.y + 4.0)
	_hover_label.custom_minimum_size = Vector2(text_w, 0.0)
	_hover_measured_size = Vector2(card_w, card_h)


func _position_hover_card() -> void:
	if not is_instance_valid(_hover_card) or not is_instance_valid(_hover_row):
		return
	var bounds := get_viewport_rect().grow(-float(px(12)))
	var gap := float(px(14))
	var max_card_w := minf(float(px(400)), maxf(float(px(240)), bounds.size.x * 0.42))
	var insp_rect := _inspector_panel.get_global_rect() if is_instance_valid(_inspector_panel) else Rect2()
	var left_avail := insp_rect.position.x - gap - bounds.position.x
	var place_left := not _compact and left_avail >= float(px(240))
	# Follow a scrolling row each frame, but only reflow text on a new tip or a change in available width.
	var width_limit := minf(max_card_w, left_avail if place_left else bounds.size.x)
	if width_limit != _hover_width_limit:
		_measure_hover_card(width_limit)
	# The container can force a taller first layout until the label wraps at its new width.
	if _hover_card.size != _hover_measured_size:
		_hover_card.size = _hover_measured_size
	var card_w := _hover_measured_size.x
	var card_h := _hover_measured_size.y
	var row_rect := _hover_row.get_global_rect()
	var pos := Vector2.ZERO
	if place_left:
		# Anchor cleanly beside the Inspector Console over the open right bay edge (never overlaps rows, buttons, or diagram).
		pos.x = insp_rect.position.x - card_w - gap
		var max_y := bounds.end.y - card_h
		if is_instance_valid(_fleet_scroll) and _fleet_scroll.is_visible_in_tree():
			var fleet_rect := _fleet_scroll.get_global_rect()
			if pos.x < fleet_rect.end.x + gap and pos.x + card_w > fleet_rect.position.x - gap:
				max_y = minf(max_y, fleet_rect.position.y - card_h - gap)
		pos.y = clampf(row_rect.position.y, bounds.position.y, maxf(bounds.position.y, max_y))
	else:
		# Compact fallback: flip above or below the hovered row, clamped inside viewport and clear of action buttons.
		pos.x = clampf(row_rect.position.x, bounds.position.x, maxf(bounds.position.x, bounds.end.x - card_w))
		var above_y := row_rect.position.y - card_h - gap
		var below_y := row_rect.end.y + gap
		if above_y >= bounds.position.y:
			pos.y = above_y
		else:
			pos.y = clampf(below_y, bounds.position.y, maxf(bounds.position.y, bounds.end.y - card_h))
	_hover_card.global_position = pos.round()


func _meter(value: float, full: float, tint: Color, height: float) -> Control:
	var bar := Control.new()
	bar.mouse_filter = MOUSE_FILTER_IGNORE
	bar.custom_minimum_size.y = px(height)
	var track_sb := sy_theme.bar_track_box(k)
	var fill_sb := sy_theme.bar_fill_box(tint)
	var gain_sb := sy_theme.bar_fill_box(Color(GS.VERD, 0.85))
	var loss_sb := sy_theme.bar_fill_box(Color(GS.BLOOD, 0.72))
	bar.set_meta("authored_meter", true)
	bar.draw.connect(func():
		var denom := maxf(float(bar.get_meta("denom")) if bar.has_meta("denom") else full, 1.0)
		var inset := 1.0
		var inner_w := maxf(0.0, bar.size.x - inset * 2.0)
		var inner_h := maxf(1.0, bar.size.y - inset * 2.0)
		var old := clampf(value / denom, 0.0, 1.0) * inner_w
		bar.draw_style_box(track_sb, Rect2(Vector2.ZERO, bar.size))
		if old > 0.5:
			bar.draw_style_box(fill_sb, Rect2(inset, inset, old, inner_h))
		if bar.has_meta("next"):
			var next := clampf(float(bar.get_meta("next")) / denom, 0.0, 1.0) * inner_w
			if next > old + 0.5:
				bar.draw_style_box(gain_sb, Rect2(inset + old, inset, next - old, inner_h))
			elif next < old - 0.5:
				bar.draw_style_box(loss_sb, Rect2(inset + next, inset, old - next, inner_h)))
	return bar


func _face(cap: Dictionary, side: float) -> Control:
	var texture := Portraits.captain_face(str(cap["portrait_id"]))
	if texture == null:
		texture = Portraits.faction_crest(str(cap["fac"]))
	var face := TextureRect.new()
	face.texture = texture
	face.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	face.custom_minimum_size = Vector2.ONE * px(side)
	face.size_flags_vertical = SIZE_SHRINK_BEGIN
	face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	face.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	face.mouse_filter = MOUSE_FILTER_IGNORE
	return face


func _panel(sb: StyleBox) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", sb)
	if sb.has_meta("t3_style"):   # the kit's role label (Utility or Identity) travels with its frame (R578 check 5)
		p.set_meta("t3_style", sb.get_meta("t3_style"))
	return p


func _divider() -> Control:
	var r := SYTheme.T3.tick_divider(k, SYTheme.T3.UTILITY)   # the kit's engraved groove, as on every Tier 3 screen
	r.mouse_filter = MOUSE_FILTER_IGNORE
	return r


func _word(value: String, tint: Color, size_px := 17, face: Font = null) -> Label:
	return Kit.label(value, size_px, k, tint, face, true, 58)


func _line(value: String, tint: Color, face: Font = null, trim := false) -> Label:
	var label := Kit.label(value, 17, k, tint, face, false)
	if trim:
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return label


func _section(value: String) -> Control:
	var c: Control = Kit.section(value, k)
	if value.length() > 14 and c.get_child_count() > 0 and c.get_child(0) is Label:
		var head := c.get_child(0) as Label
		head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		head.size_flags_horizontal = SIZE_EXPAND_FILL
	c.set_meta("yard_section", true)
	return c


func _row(gap: float) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", px(gap))
	return row


func _column(gap: float) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", px(gap))
	return col


func _scroll() -> ScrollContainer:
	var sc := ScrollContainer.new()
	sc.follow_focus = true
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = SIZE_EXPAND_FILL
	return sc


func _clear(box: Node) -> void:
	if box.has_meta("yard_said"):
		box.remove_meta("yard_said")
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()


func _ignore_input(node: Control) -> void:
	node.mouse_filter = MOUSE_FILTER_IGNORE
	for child in node.get_children():
		if child is Control:
			_ignore_input(child)


func px(value: float) -> int:
	return Kit.px(value, k)
