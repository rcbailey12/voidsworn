extends MarginContainer
## Shipyard R6 (issue #3352): the shared gunmetal Tier 3 drydock console with top tabs,
## live 3D gantry bay (issue #3296 untouched), fleet cards,
## rules-exact firing-arc & hex-range diagram, and fully labelled armament rows.
## Campaign owns every transaction; opening or inspecting never mutates the run or save.
## Issue 4000 (Wave 2B, Option B "Tactical Instruments"): hovering an order projects its consequence in the kit's Wave 2
## grammar: four aligned, unboxed tracks (Hull, Shield, Volley, Speed: old dim, the shape, new bright; only changed stats
## move), forecast pins and hatches on their bars, the CP and refit-slot cells, the funds left and one warning line, the
## arc delta ghost on the bench, and C Compare for Hull Broker offers against an owned ship. Hovering a cone lights its
## armament row and the reverse. Every projection reads PreviewOp plans only (RULEBOOK 9.9).
## The fleet stays on both tabs. Picking a ship rebuilds its Dry Dock offers. Each card can repair its own ship.
## Issue 4805 (Pack 2 F1b, picks FR-A and FR-B): Dry Dock opens on the plan bay. The bench's own arc diagram fills it, and each gun
## is a card pinned to its mounts. The gantry waits behind the 3D view button, and a narrow window keeps the gantry and the bench.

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
const T3 := preload("res://ui/theme/t3_kit.gd")
const WeaponCard := preload("res://ui/theme/t3/t3_weapon_card.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const FleetCardStrip := preload("res://ui/campaign/fleet_card_strip.gd")
const YardFleetColumn := preload("res://ui/campaign/yard_fleet_column.gd")
const ShipOfferCard := preload("res://ui/campaign/ship_offer_card.gd")
const FactionCatalog := preload("res://ui/campaign/faction_catalog.gd")
const Dialog := preload("res://ui/campaign/t3_dialog.gd")
const BuildStrip := preload("res://ui/campaign/build_strip.gd")
const YardOffers := preload("res://ui/campaign/yard_offers.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")

const TRACK_W := 176.0           # design px: the compare tracks' column beside the 280 px arc diagram on the bench
const TRACKS := ["hull", "shield", "volley", "speed"]
# Issue 4597: the caps below are for ultrawide windows only, and the window's shape decides that. Design px cannot: at the
# Small UI scale a 16:9 window already holds 2133 of them. 21:9 starts at 2.33, and a maximized window on a 16:9 screen
# reaches about 1.92 once its title bar and the taskbar take their height.
const ULTRAWIDE := 2.0        # window width over height
const YARD_W := 2240.0        # design px: the widest page
const INSPECTOR_MAX := {"drydock": 760.0, "offers": 860.0}   # design px: past this, gun names and their figures drift apart
const HULL_OFFERS := ["buyHull", "restoreCore"]   # the orders that bring in a hull: each reads as a whole ship on the bench
const LEAD_ORDERS := ["buyHull", "restoreCore", "buyFitMod"]   # the offer on the bench lights its order: the yard's one ember
const PURCHASES := LEAD_ORDERS + ["buyMod", "lateBuy"]   # all the yard sells: each is centred
const PAID_ORDERS := PURCHASES + ["repair", "repairAll", "upgradeMk"]   # all that spend: each names its keys on its hover while picked
const KEYS_SAID := " (Enter or Space)"
const PLAIN_ORDERS := ["repairAll", "buyFitMod"]   # their words stay as checks outside the UI's own files read them
const CP_CELLS_MAX := 12         # one cell per command point up to this many; past it one continuous bar (issue 4299)
const CP_BAR_W := 140.0          # design px: that bar
const CAPTURED_WORDS := "Links ripped out. No synchronized fire or Archive restore."
const CORE_WORDS := "Each mind-stamp rebuilds its ship at Mk I, full hull, no refits."
const FUNDS_SHORT := ["Not enough credits.", "Not enough biomass.", "Not enough funds.", "Not enough command points."]

const STAT_NAMES := {
	"hull": "Hull", "max_hull": "Hull capacity", "shield_pool": "Shield pool", "shield_regen": "Shield recharge",
	"armor": "Armor", "speed": "Speed", "turns": "Turns", "evasion": "Evasion", "aim": "Aim", "crit": "Critical chance",
	"weapon_damage_multiplier": "Weapon multiplier", "hangar": "Hangar", "hull_regen": "Hull repair",
	"mark": "Mark", "refit_count": "Fitted refits", "command_points": "Command points",
	"volley": "Volley", "reach": "Reach",
}
# Compact labels for the one-line PreviewTags strip; full STAT_NAMES stay in its hover.
const TAG_NAMES := {
	"shield_regen": "SH regen", "hull_regen": "Hull regen", "crit": "Crit", "weapon_damage_multiplier": "Weapon dmg",
}
const WEAPON_NAMES := {"damage": "Damage", "shots": "Shots", "range": "Range", "optimal_range": "Optimal range", "reload": "Reload"}
# Issue 4030: preview rows a stat chip, a compare track, the strip or the bench already shows; only the rest become tags.
const SHOWN_ELSEWHERE := ["hull", "max_hull", "shield_pool", "volley", "speed", "armor", "turns", "command_points", "mark",
	"refit_count", "reach"]
const TILES := ["ARMOR", "TURNS", "COMMAND"]   # issue 4030 R2: SPEED reads once, on its compare track
const GUN_CELLS := [74.0, 62.0, 60.0, 72.0]   # design px: damage, range, hit and a tag, one column each down the gun list
const GUN_LINE_W := 304.0   # those four, the gaps between them and a little for rounding
const PLAN_MIN_W := 700.0   # design px: a bay narrower than this has no room for the gun cards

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
var _fleet_column: VBoxContainer
var _fleet_dock: VBoxContainer     # the strip with its one-line read-out under it (issue 4269)
var _fleet_read_row: HBoxContainer
var _summary_plate: PanelContainer
var _pager_plate: PanelContainer
var _roster: BoxContainer
var _backdrop: Control
var _workspace_col: VBoxContainer
var _mid_area: BoxContainer
var _bay_host: Control
var _bottom_dock_host: VBoxContainer
var _tab_drawer: PanelContainer
var _broker_box: VBoxContainer
var _hull_offers: Control
var _hull_cards: Array[ShipOfferCard] = []
var _inspector_panel: PanelContainer
var _inspector: VBoxContainer
var _insp_outer_scroll: ScrollContainer
var _insp_body_host: VBoxContainer
var _head_v: VBoxContainer
var _head_h: HBoxContainer
var _name_row: HBoxContainer
var _ship_name_lbl: Label
var _ship_sub_lbl: Label
var _cap_wide_row: HBoxContainer
var _cap_face_ctrl: Control
var _cap_right_col: VBoxContainer
var _cap_chips_col: VBoxContainer
var _cap_tiles_row: HBoxContainer
var _bench_well: PanelContainer
var _plan_stack: VBoxContainer
var _offers: YardOffers
var _offer_pick := -1
var _compare_tracks: VBoxContainer
var _funds_slot: Control
var _arm_well: PanelContainer
var _arm_col: VBoxContainer
var _action_well: PanelContainer
var _rail_host: VBoxContainer
var _full_specs_btn: Button = null
var _leave_slot: VBoxContainer
var _docked_leave: Button = null
var _stage: Control
var _podium: Control
var _bay_code: Label
var _bay_status: Label
var _live_stats: VBoxContainer
var _full_specs_box: VBoxContainer
var _damage_cut := PackedStringArray()   # issue 4030 R3: sections lost last battle, shown as the pill in the arc bench's corner
var _delta_stats: Label            # issue 4030: the changes no chip or track shows, on one line; the full list on hover
var _tiles := {}                  # stat chip caption -> {"value", "mark", "rest"} (issue 4030: inline preview deltas)
var _details_box: VBoxContainer
var _tab_buttons := {}
var _tab_bar: T3.TabSlide   # the ember bar under the open tab (issue 4721)
var _meters := {}
var _card_portraits := {}
var _offer_portraits := {}
var _topdown_portraits := {}
var _preview_key := ""
var _preview_tpl := ""
var _pending_model := 0
var _compact := false
var _narrow_specs := false
var _available := 1888.0
var _insp_w := 648.0
var _pad := 16
var _ultrawide := false
var _side_pad := 16           # window px left and right of the page: _pad, plus the centring margin on an ultrawide window
var _active_tab := "drydock"
var _hover_card: PanelContainer = null
var _hover_label: Label = null
var _hover_head: Label = null   # issue 4054 B3: the weapon's name and key stats, in the medium face, above the detail
var _hover_gun: WeaponCard = null   # issue 4801: a gun's hover, drawn. Its words stay in the two labels, hidden behind it
var _hover_row: Control = null
var _hover_crew: HBoxContainer
var _hover_weapon_idx := -1
var _tips: T3.TooltipGroup = null   # issue 4663: one hover clock for the gun rows and the stat tiles, which share the card
var _hover_width_limit := -1.0
var _hover_measured_size := Vector2.ZERO
var _hover_place_below := false   # issue 4054 B3: a stat tile's card sits under the stat row, clear of ARMOR and the captain
var _damage_pill: Control = null   # issue 4054 B3: faded out while a broker offer is compared, so its loss never reads as the offer's
# issue 4000: the consequence read
var _tracks := {}                 # TRACKS key -> {"bar", "mark", "now", "rest", "ink", "full"}
var _strip: VBoxContainer
var _cp_view: Control
var _slot_view: Control
var _sale_flagship: HBoxContainer
var _sale_btn: Button = null
var _sale_flags := 0
var _funds_row: VBoxContainer
var _funds: Dictionary = {}
var _strip_warn: Label
var _compare := true
var _compare_words: Label
var _compare_pill: Button         # C, "Compare: On" or "Compare: Off": the kit's lit pick while it is on
var _preview_args: Array = []
var _preview_buttons := {}
var _inspected: Button = null
var _row_by_weapon := {}          # each gun's control on this screen: its pin card while the plan bay is up, else its bench row
var _bench_rows := {}
var _plan_rows := {}
var _plan_on := false
var _plan_bay: PanelContainer
var _plan_field: ColorRect          # the diagram, then the leaders and pins, then the gun cards
var _plan_ink: Control
var _plan_lay: Array = []         # ShipyardDiagram.pin_layout for the ship on show, and where its picture stands
var _plan_ship := Rect2()
var _bay3d: Button
var _row_stat_labels := {}
var _row_layouts: Array[Dictionary] = []
var _head_bar: HBoxContainer = null
var _head_title: Control = null
var _head_tab_col: Control = null
var _head_right_col: Control = null
var _head_right_sp: Control = null
var _head_tab_row: HBoxContainer = null
var _arm_auto_scrolled := false
var _arm_scroll_before := 0


static func is_ultrawide(view: Vector2) -> bool:
	return view.x > view.y * ULTRAWIDE


func setup(owner_ui, shared_state: Dictionary) -> void:
	ui = owner_ui
	C = ui.C
	C.changed.connect(_on_campaign_changed)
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
	_compare = bool(state.get("compare", true))
	if not (_active_tab in ["drydock", "broker"]):
		if _active_tab == "market": _reveal_offers.call_deferred()
		_active_tab = "drydock"
		state["tab"] = _active_tab
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	var view: Vector2 = ui.get_viewport().get_visible_rect().size
	var view_w := view.x
	_ultrawide = is_ultrawide(view)
	var page_w := minf(view_w, float(px(YARD_W))) if _ultrawide else view_w
	var available: float = page_w / k - 32.0
	_available = available
	_compact = available < 1180.0
	_narrow_specs = available < 1320.0
	_insp_w = 468.0 if _narrow_specs else 512.0   # proportional stretch ratios govern Dry Dock (38%) and Broker (45%)
	for side in ["top", "left", "right", "bottom"]:
		add_theme_constant_override("margin_" + side, 0)
	draw.connect(func(): draw_rect(Rect2(Vector2.ZERO, size), SYTheme.SCREEN_BG))

	# Dedicated Tier 3 gunmetal backdrop behind Broker (visible while the 3D bay is closed).
	_backdrop = T3.console_backdrop(k)
	_backdrop.visible = _active_tab != "drydock"
	add_child(_backdrop)

	var content_margin := MarginContainer.new()
	content_margin.name = "YardContentMargin"
	content_margin.mouse_filter = MOUSE_FILTER_IGNORE
	content_margin.size_flags_horizontal = SIZE_EXPAND_FILL
	content_margin.size_flags_vertical = SIZE_EXPAND_FILL
	var pad := px(12 if _compact else 16)
	_pad = pad
	_side_pad = pad + roundi((view_w - page_w) * 0.5)
	for side in ["top", "bottom"]:
		content_margin.add_theme_constant_override("margin_" + side, pad)
	for side in ["left", "right"]:
		content_margin.add_theme_constant_override("margin_" + side, _side_pad)
	add_child(content_margin)

	var page := _column(10)
	content_margin.add_child(page)
	# Two layout gaps and a fixed gutter for the scrollbar. Dry Dock keeps its 61% of the rest.
	var room := view_w - 2 * _side_pad - 2 * px(14) - px(YardFleetColumn.WIDTH)
	if floorf(room * 0.61) >= px(860):
		_available = (room + px(14)) / k
		_fleet_column = _column(8)
		_fleet_column.name = "FleetColumn"
		_fleet_column.size_flags_horizontal = SIZE_FILL
		_fleet_column.custom_minimum_size.x = px(YardFleetColumn.WIDTH)
		_fleet_scroll = YardFleetColumn.new()
		_fleet_scroll.setup(self)
		_fleet_column.add_child(_fleet_scroll)
	_build_head(page)

	var workspace_col: VBoxContainer = null
	var layout: BoxContainer
	if _compact:
		_narrow_scroll = _scroll()
		page.add_child(_narrow_scroll)
		layout = _column(14)
		_narrow_scroll.add_child(layout)
	else:
		workspace_col = _column(10)
		workspace_col.name = "YardWorkspace"
		workspace_col.size_flags_horizontal = SIZE_EXPAND_FILL
		workspace_col.size_flags_vertical = SIZE_EXPAND_FILL
		_workspace_col = workspace_col
		page.add_child(workspace_col)
		layout = _row(14)
		layout.size_flags_vertical = SIZE_EXPAND_FILL
		workspace_col.add_child(layout)
		if _fleet_column:
			layout.add_child(_fleet_column)

	# Hull Broker closes the bay and moves the fleet strip below the drawer and inspector.
	_mid_area = _column(12) if _compact else _row(12)
	_mid_area.size_flags_horizontal = SIZE_EXPAND_FILL
	_mid_area.size_flags_vertical = SIZE_EXPAND_FILL
	layout.add_child(_mid_area)

	_tab_drawer = _panel(sy_theme.console_box(k, 14.0, 12.0))
	if not _compact:
		_tab_drawer.custom_minimum_size.x = px(460)
		_tab_drawer.size_flags_horizontal = SIZE_EXPAND_FILL
	_tab_drawer.size_flags_vertical = SIZE_EXPAND_FILL
	_mid_area.add_child(_tab_drawer)

	market_scroll = _scroll()
	if _compact:
		market_scroll.custom_minimum_size.y = px(260)
	_tab_drawer.add_child(market_scroll)
	_broker_box = _column(8)
	market_scroll.add_child(_broker_box)
	_build_broker()

	_bay_host = Control.new()
	_bay_host.name = "BayHost"
	_bay_host.size_flags_horizontal = SIZE_EXPAND_FILL
	_bay_host.size_flags_vertical = SIZE_EXPAND_FILL
	_bay_host.custom_minimum_size = Vector2(px(280), px(380) if _compact else px(240))
	_mid_area.add_child(_bay_host)

	var bay_col := _build_bay()
	bay_col.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bay_host.add_child(bay_col)

	if not _fleet_column:
		_build_fleet_strip(layout)
	_fleet_scroll.ship_picked.connect(_select.bind(true))
	_roster = _fleet_scroll.row

	# Right Inspector Console (the kit's gunmetal UTILITY console)
	_inspector_panel = _panel(sy_theme.console_box(k, 14.0, 12.0))
	_inspector_panel.name = "InspectorConsole"
	if not _compact:
		_inspector_panel.custom_minimum_size.x = px(_insp_w)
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
	(_fleet_column if _fleet_column else outer_insp).add_child(_leave_slot)

	if not _compact and not _fleet_column:
		_bottom_dock_host = _column(1)
		_bottom_dock_host.name = "BottomFleetDockHost"
		_bottom_dock_host.mouse_filter = MOUSE_FILTER_IGNORE
		_bottom_dock_host.size_flags_horizontal = SIZE_EXPAND_FILL
		_bottom_dock_host.size_flags_vertical = SIZE_SHRINK_END
		_bottom_dock_host.add_child(_divider())
		_bottom_dock_host.visible = false
		workspace_col.add_child(_bottom_dock_host)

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


func _build_fleet_strip(layout: BoxContainer) -> void:
	_fleet_scroll = FleetCardStrip.new()
	_fleet_scroll.name = "FleetCardScroll"
	_fleet_scroll.over_scene = not _compact
	_fleet_scroll.hover_only = not _compact
	_fleet_scroll.setup(C, k, sy_theme, _get_card_portrait)
	_fleet_scroll.resized.connect(_sync_fleet_read_height)
	_fleet_scroll.size_flags_horizontal = SIZE_EXPAND_FILL
	_fleet_dock = _column(2)
	_fleet_dock.name = "FleetDock"
	_fleet_dock.mouse_filter = MOUSE_FILTER_IGNORE
	if _compact:
		var pages := _row(0)
		pages.alignment = BoxContainer.ALIGNMENT_END
		pages.add_child(_fleet_scroll.pager)
		_fleet_dock.add_child(pages)
		_fleet_dock.add_child(_fleet_scroll)
		_fleet_dock.add_child(_fleet_scroll.summary)
		layout.add_child(_fleet_dock)
	else:
		_fleet_read_row = _fleet_read()
		_fleet_dock.add_child(_fleet_read_row)
		_fleet_dock.add_child(_fleet_scroll)
		_fleet_dock.sort_children.connect(_settle_dock, CONNECT_DEFERRED)
		_bay_host.add_child(_fleet_dock)
		_fleet_scroll.resized.connect(_seat_plan)
		_pager_plate.visibility_changed.connect(_seat_plan)


# The dock hangs from the bay's bottom edge at its least height on Dry Dock. The engine keeps the taller size when that
# height rises and falls back within one frame, which left the cards floating a line above the edge.
func _settle_dock() -> void:
	if _active_tab != "drydock" or _compact:
		return
	if is_instance_valid(_fleet_dock) and _fleet_dock.size.y > _fleet_dock.get_combined_minimum_size().y + 0.5:
		_fleet_dock.set_anchor_and_offset(SIDE_TOP, 1.0, -px(8))


# The strip's read-out and its pager, each on the kit's scrim. They stand over the cards, and the dock grows up, so pointing
# at a ship never moves a card; at rest the room is the gantry's.
func _fleet_read() -> HBoxContainer:
	var line := _row(8)
	line.name = "FleetRead"
	line.alignment = BoxContainer.ALIGNMENT_END
	line.mouse_filter = MOUSE_FILTER_IGNORE
	for part: Control in [_fleet_scroll.summary, _fleet_scroll.pager]:
		var plate := _panel(T3.scrim_box(k, 8.0, 1.0 if part == _fleet_scroll.pager else 4.0))
		plate.name = str(part.name) + "Plate"
		plate.mouse_filter = MOUSE_FILTER_IGNORE
		plate.size_flags_vertical = SIZE_SHRINK_END
		if part == _fleet_scroll.summary:
			plate.size_flags_horizontal = SIZE_EXPAND_FILL
			_summary_plate = plate
		else:
			_pager_plate = plate
		plate.visible = part.visible
		plate.add_child(part)
		part.visibility_changed.connect(func(): plate.visible = part.visible)
		line.add_child(plate)
	return line


func _sync_fleet_read_height() -> void:
	if _compact or not is_instance_valid(_fleet_read_row) or not is_instance_valid(_fleet_scroll):
		return
	if _active_tab == "drydock":
		_fleet_read_row.custom_minimum_size.y = 0.0
		return
	var dock_w: float = _fleet_scroll.size.x
	if dock_w <= 1.0:
		dock_w = maxf(float(px(320)), ui.get_viewport().get_visible_rect().size.x - float(_side_pad * 2))
	var sum_h: float = _fleet_scroll.summary_min_height(dock_w)
	var plate_pad_y := 0.0
	if is_instance_valid(_summary_plate):
		var sb: StyleBox = _summary_plate.get_theme_stylebox("panel")
		if sb != null:
			plate_pad_y = sb.get_margin(SIDE_TOP) + sb.get_margin(SIDE_BOTTOM)
	var pager_h := 0.0
	if is_instance_valid(_pager_plate) and _fleet_scroll.pager != null and _fleet_scroll.pager.visible:
		pager_h = _pager_plate.get_combined_minimum_size().y
	_fleet_read_row.custom_minimum_size.y = ceilf(maxf(sum_h + plate_pad_y, pager_h))


func _build_head(page: VBoxContainer) -> void:
	var bar := _row(14)
	bar.name = "YardHead"
	bar.size_flags_horizontal = SIZE_EXPAND_FILL
	page.add_child(bar)

	# Top-left: SHIPYARD machined title plate + Shipyard details disclosure trigger
	var title_plate := _panel(sy_theme.header_box(k, 16.0, 6.0))
	title_plate.size_flags_vertical = SIZE_SHRINK_BEGIN
	var title_col := _column(2)
	title_plate.add_child(title_col)
	var is_ch: bool = bool(C._is_chorus())
	var title_lbl := Kit.heading("Growth Cradle" if is_ch else "Shipyard", 34, k, SYTheme.TEXT)
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	title_col.add_child(title_lbl)
	_details_box = Dialog.fold(title_col, "Growth Cradle details" if is_ch else "Shipyard details", "Shipyard list", k)
	var details_btn: Button = title_col.get_child(title_col.get_child_count() - 2)
	details_btn.add_theme_color_override("font_color", SYTheme.TEXT2)   # cool quiet ink on the gunmetal plate (Neon r7)
	var biomass: bool = C.hullKey() == "bio"
	if biomass:
		Kit.append_text(_details_box, "The Chorus pay everything in biomass: regrowth, new bio-ships, Marks, grafts, protocol rerolls, and the late market.", "Shipyard list", "detail", k)
	var pm: float = C.priceMult()
	var rate: String = C.numstr(snappedf(pm, 0.0001))
	var unit: String = "biomass" if biomass else ("credit" if pm == 1.0 else "credits")   # a sentence says the word; an order says "cr"
	var rank: String = _fresh_rank_words()
	var hull_word: String = "bio-ships" if is_ch else "hulls"
	var service := "Regrowth costs" if is_ch else "Repairs cost"
	var plating := "carapace" if is_ch else "hull"
	var gains := "carapace and damage" if is_ch else "hull, shields and damage"   # issue 4597: no bio-ship has shields
	Kit.append_text(_details_box, "%s %s %s per 2 %s, rounded up. A Mark upgrade adds 20%% %s. New %s come with a fresh %s." % [service, rate, unit, plating, gains, hull_word, rank], "Shipyard list", "detail", k)

	# Top-center: DRY DOCK and HULL BROKER
	var tab_col := _column(8)
	tab_col.size_flags_horizontal = SIZE_SHRINK_CENTER
	tab_col.size_flags_vertical = SIZE_SHRINK_BEGIN
	var tab_strip := _row(2)
	tab_strip.alignment = BoxContainer.ALIGNMENT_CENTER
	tab_col.add_child(tab_strip)
	var broker_n := _broker_offer_count()
	var offer_n := _offer_count()
	var dock := "GROWTH BAY" if is_ch else "DRY DOCK"
	var broker := "BIO-SHIP BROKER" if is_ch else "HULL BROKER"
	var tab_names: Array = [
		["drydock", "%s (%d)" % [dock, offer_n] if offer_n > 0 else dock, dock],
		["broker", "%s (%d)" % [broker, broker_n] if broker_n > 0 else broker, broker],
	]
	for spec in tab_names:
		var tid: String = spec[0]
		var tb := Button.new()
		tb.text = spec[1]
		tb.set_meta("yard_tab", tid)
		tb.set_meta("link_text", spec[2])
		sy_theme.style_tab_button(tb, k, tid == _active_tab)
		tb.pressed.connect(_set_tab.bind(tid))
		tab_strip.add_child(tb)
		_tab_buttons[tid] = tb
	_tab_bar = T3.tab_slide(tab_strip, k)
	# Issue 4299 (B2): what the run has built, in the room under the tabs.
	var build := BuildStrip.make(C, k)
	if build != null:
		build.size_flags_horizontal = SIZE_SHRINK_CENTER
		tab_col.add_child(build)

	# Top-right: CREDITS / COMMAND POINTS plate + REPAIR FLEET / REFIT HOLD quick actions
	var right_col := _column(6)
	right_col.size_flags_horizontal = SIZE_SHRINK_END
	right_col.size_flags_vertical = SIZE_SHRINK_BEGIN

	var res_plate := _panel(sy_theme.header_box(k, 14.0, 6.0))
	res_plate.name = "PursePlate"
	# Issue 4054 A2: one locked row (never a flow that wraps), each value in a fixed digit column, so repairing the fleet
	# (fewer credits, a shorter repair button) never wraps the plate or slides the tabs sideways.
	var res_row := HBoxContainer.new()
	res_row.alignment = BoxContainer.ALIGNMENT_END
	res_row.add_theme_constant_override("separation", px(12))
	res_plate.add_child(res_row)
	var stats: Array = []   # caption, figure, digit column, how it is written
	if C.hullKey() == "bio":
		stats.append(["BIOMASS", C.z0(C.RUN.get("bio")), 5, C.numstr])
	else:
		stats.append(["CREDITS", C.RUN["credits"], 5, C.numstr])   # issue 4049: the Chorus trades in biomass, so no Credits 0
	stats.append(["COMMAND POINTS", C.fleetCP(), 7, func(v) -> String: return C.numstr(v) + " / " + C.numstr(C.commandCap())])
	for i in stats.size():
		if i > 0:
			res_row.add_child(_stat_divider())
		res_row.add_child(_inline_stat(str(stats[i][0]), float(stats[i][1]), int(stats[i][2]), stats[i][3]))
	right_col.add_child(res_plate)

	var quick_row := _row(8)
	quick_row.alignment = BoxContainer.ALIGNMENT_END
	right_col.add_child(quick_row)
	var repairs: Array = C.preview_op("repairAll")
	var hurt := repairs.any(func(row): return row["delta"] > 0)
	var rep_text: String = ("Regrow entire bio-fleet for " + _price(repairs[0]) if hurt else "Bio-fleet fully regrown") if is_ch else ("Repair entire fleet for " + _price(repairs[0]) if hurt else "Fleet fully repaired")
	repair_all = _campaign_button(rep_text, "repairAll")
	repair_all.alignment = HORIZONTAL_ALIGNMENT_CENTER
	repair_all.autowrap_mode = TextServer.AUTOWRAP_OFF
	var all_box := _with_reason(_fleet_column if _fleet_column else quick_row, repair_all, str(repairs[0]["disabled_reason"]), hurt)
	all_box.size_flags_horizontal = SIZE_FILL
	# Issue 4054 A2: size the button for its widest wording (a four-digit repair bill), repaired or not, so the column
	# keeps one width. Issue 4311: 4 is the widest digit in this face, and the side room matches _with_reason.
	var widest: String = "Regrow entire bio-fleet for 4444 biomass" if is_ch else "Repair entire fleet for 4444 cr"
	var rep_w := Kit.medium_font().get_string_size(widest, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(44)
	rep_w = maxf(rep_w, Kit.medium_font().get_string_size(repair_all.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(44))
	if _fleet_column:
		repair_all.autowrap_mode = TextServer.AUTOWRAP_WORD
	else:
		all_box.custom_minimum_size.x = minf(px(360), maxf(all_box.custom_minimum_size.x, rep_w))
	if hurt:
		_wire_preview(repair_all, "repairAll", "", -1, "Regrow bio-fleet" if is_ch else "Repair fleet", all_box)
	var hold_count: int = C.RUN["inventory"].size()
	var hold := _campaign_button(("Graft hold (%d)" if is_ch else "Refit hold (%d)") % hold_count, "yardFleet")
	hold.alignment = HORIZONTAL_ALIGNMENT_CENTER
	hold.autowrap_mode = TextServer.AUTOWRAP_OFF
	quick_row.add_child(hold)

	# Narrow windows, Larger text, or long faction headers (e.g. Chorus at 1280x1024): mount first so all three groups
	# inherit the yard's theme and fonts, then measure actual minimum width plus all four HBox gaps against padded page width.
	bar.add_child(title_plate)
	var left_sp := Control.new()
	left_sp.size_flags_horizontal = SIZE_EXPAND_FILL
	left_sp.mouse_filter = MOUSE_FILTER_IGNORE
	bar.add_child(left_sp)
	bar.add_child(tab_col)
	var right_sp := Control.new()
	right_sp.size_flags_horizontal = SIZE_EXPAND_FILL
	right_sp.mouse_filter = MOUSE_FILTER_IGNORE
	bar.add_child(right_sp)
	bar.add_child(right_col)

	var tab_row := _row(0)
	tab_row.alignment = BoxContainer.ALIGNMENT_CENTER
	tab_row.visible = false
	page.add_child(tab_row)

	_head_bar = bar
	_head_title = title_plate
	_head_tab_col = tab_col
	_head_right_col = right_col
	_head_right_sp = right_sp
	_head_tab_row = tab_row
	_sync_head_layout()
	tree_entered.connect(_sync_head_layout)
	resized.connect(_sync_head_layout)
	bar.minimum_size_changed.connect(_sync_head_layout)


func _sync_head_layout() -> void:
	if not is_instance_valid(_head_bar) or not is_instance_valid(_head_title) \
			or not is_instance_valid(_head_tab_col) or not is_instance_valid(_head_right_col) \
			or not is_instance_valid(_head_tab_row):
		return
	var view_w: float = ui.get_viewport().get_visible_rect().size.x
	var head_room: float = view_w - float(_side_pad * 2)
	var gap := float(_head_bar.get_theme_constant("separation"))
	var single_row_w: float = _head_title.get_combined_minimum_size().x \
		+ _head_tab_col.get_combined_minimum_size().x \
		+ _head_right_col.get_combined_minimum_size().x \
		+ gap * 4.0
	if not _head_tab_row.visible:
		single_row_w = maxf(single_row_w, _head_bar.get_combined_minimum_size().x)
	var stack_tabs: bool = _compact or single_row_w > head_room
	if stack_tabs:
		_reparent(_head_tab_col, _head_tab_row)
		if is_instance_valid(_head_right_sp):
			_head_right_sp.visible = false
		_head_tab_row.visible = true
	else:
		_reparent(_head_tab_col, _head_bar)
		_head_bar.move_child(_head_tab_col, 2)
		if is_instance_valid(_head_right_sp):
			_head_right_sp.visible = true
		_head_tab_row.visible = false


func _inline_stat(caption: String, figure: float, digits: int, say: Callable) -> HBoxContainer:
	var value := str(say.call(figure))
	var row := _row(8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	var l := Kit.label(caption, 17, k, T3.colour(&"text_dim"), Kit.body_font(), false)
	var v := Kit.label(value, 18, k, SYTheme.TEXT, Kit.mono_font(), false)
	# Issue 4054 B3: caption and value sit on one baseline (the face with the shorter ascent drops by the difference),
	# and the value keeps a fixed mono column.
	if digits > 0:
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var cell := Kit.mono_font().get_string_size("8".repeat(maxi(digits, value.length())), HORIZONTAL_ALIGNMENT_LEFT, -1, px(18)).x
		v.custom_minimum_size.x = ceilf(cell)
	var asc_l := Kit.body_font().get_ascent(px(17))
	var asc_v := Kit.mono_font().get_ascent(px(18))
	row.add_child(_on_baseline(l, asc_v - asc_l))
	row.add_child(_on_baseline(v, asc_l - asc_v))
	T3.roll(v, _figures(), caption, figure, say, &"" if caption == "COMMAND POINTS" else &"money")
	return row


func _on_baseline(l: Label, drop: float) -> Control:
	l.size_flags_vertical = SIZE_SHRINK_BEGIN
	var m := MarginContainer.new()
	m.mouse_filter = MOUSE_FILTER_IGNORE
	m.size_flags_vertical = SIZE_SHRINK_CENTER
	m.add_theme_constant_override("margin_top", maxi(0, roundi(drop)))
	m.add_theme_constant_override("margin_bottom", maxi(0, roundi(-drop)))
	m.add_child(l)
	return m


# Issue 4054 B3: a thin quiet divider between the header plate's stats.
func _stat_divider() -> ColorRect:
	var d := ColorRect.new()
	d.color = Color(SYTheme.TEXT3, 0.35)
	d.custom_minimum_size = Vector2(maxf(1.0, px(1)), px(18))
	d.size_flags_vertical = SIZE_SHRINK_CENTER
	d.mouse_filter = MOUSE_FILTER_IGNORE
	return d


func _broker_offer_count() -> int:
	var hulls = stock.get("hulls", [])
	var cores = C.RUN.get("cores", [])
	return (hulls.size() if hulls is Array else 0) + _captured().size() + (cores.size() if cores is Array else 0)


func _offer_count() -> int:
	var count := 0
	var mods: Array = stock.get("mods", [])
	var sold: Array = stock.get("sold", [])
	for i in mods.size():
		if not C._has_num(sold, i):
			count += 1
	if stock.get("late") is Dictionary:
		for o: Dictionary in C.lateShopOffers():
			if not C.jt(o.get("done")) and not C.jt(o.get("full")):
				count += 1
	return count


func _reveal_offers() -> void:
	if not is_inside_tree(): return
	await get_tree().process_frame
	if is_instance_valid(_offers) and _offers.is_visible_in_tree():
		var outer := _narrow_scroll if _compact else _insp_outer_scroll
		if is_instance_valid(outer): outer.ensure_control_visible(_offers.scroll)


func _set_tab(tab_id: String) -> void:
	_hide_weapon_hover()
	if tab_id == "market":
		_reveal_offers.call_deferred()
		tab_id = "drydock"
	if not _tab_buttons.has(tab_id): return
	if _active_tab == tab_id:
		return
	if _page.erase("confirmLateCp") and is_instance_valid(_offers) and _offers.picked:
		_offers._pick(_offers.picked)
	var was_drydock := _active_tab == "drydock"
	_clear_preview(_preview_key, was_drydock)
	_active_tab = tab_id
	state["tab"] = tab_id
	if tab_id != "drydock" and is_instance_valid(market_scroll):
		market_scroll.scroll_vertical = 0
	if is_instance_valid(_insp_outer_scroll):
		_insp_outer_scroll.scroll_vertical = 0
	if is_instance_valid(inspector_scroll):
		inspector_scroll.scroll_vertical = 0
	_arm_auto_scrolled = false
	_apply_tab(tab_id)
	if tab_id == "drydock" and not selected.is_empty() and not _preview_tpl.is_empty():
		_show_model(selected, false)
	if not selected.is_empty():
		_fleet_scroll.reveal(str(selected["uid"]))
	if tab_id == "broker" and _narrow_scroll != null:
		_narrow_scroll.ensure_control_visible(market_scroll)


func _mount_fleet_dock(host: Control) -> void:
	if not is_instance_valid(_fleet_dock) or not is_instance_valid(host):
		return
	var old_parent := _fleet_dock.get_parent()
	if old_parent == host:
		return
	if old_parent != null:
		old_parent.remove_child(_fleet_dock)
	host.add_child(_fleet_dock)


func _sync_bay_active() -> void:
	var show_bay := _active_tab == "drydock"
	if is_instance_valid(_bay_host):
		_bay_host.visible = show_bay
	if is_instance_valid(_stage):
		_stage.visible = show_bay
	if is_instance_valid(_backdrop):
		_backdrop.visible = not show_bay
	if is_instance_valid(_podium) and _podium._vp != null:
		var live := show_bay and not _plan_up()   # under the plan the gantry is put away, and costs nothing
		_podium.visible = live
		_podium._vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if live else SubViewport.UPDATE_DISABLED
		_podium.set_process(live and (_podium.spin or _podium._fx != null))


func _apply_tab(tab_id: String) -> void:
	var is_drydock := tab_id == "drydock"
	for tid in _tab_buttons.keys():
		sy_theme.style_tab_button(_tab_buttons[tid], k, tid == tab_id)
	if is_instance_valid(_tab_bar) and _tab_buttons.has(tab_id):
		_tab_bar.to(_tab_buttons[tab_id])
	if is_instance_valid(_tab_drawer):
		_tab_drawer.visible = not is_drydock
	if is_instance_valid(_broker_box):
		_broker_box.visible = tab_id == "broker"
	if is_instance_valid(_action_well):
		_action_well.visible = is_drydock
	if not is_drydock:
		if is_instance_valid(_full_specs_box):
			_full_specs_box.visible = false
		if is_instance_valid(_full_specs_btn):
			_full_specs_btn.set_pressed_no_signal(false)
		if is_instance_valid(inspector_scroll):
			inspector_scroll.scroll_vertical = 0
	_sync_bay_active()
	if not _compact:
		if is_instance_valid(_workspace_col):
			_workspace_col.add_theme_constant_override("separation", px(10 if is_drydock else 4))
		if is_instance_valid(_summary_plate):
			_summary_plate.add_theme_stylebox_override("panel", T3.scrim_box(k, 8.0, 4.0 if is_drydock else 2.0))
		if is_instance_valid(_bottom_dock_host):
			_bottom_dock_host.visible = not is_drydock
		if is_instance_valid(_mid_area) and is_instance_valid(_inspector_panel):
			var share := 0.39 if is_drydock else 0.45
			if _ultrawide:   # issue 4597 (P1-10): the console stops growing there
				share = minf(share, float(INSPECTOR_MAX["drydock" if is_drydock else "offers"]) / _available)
			_mid_area.size_flags_stretch_ratio = (1.0 - share) * 100.0
			_inspector_panel.size_flags_horizontal = SIZE_EXPAND_FILL
			_inspector_panel.size_flags_stretch_ratio = share * 100.0
			_inspector_panel.custom_minimum_size.x = px(_insp_w)
		if is_instance_valid(_fleet_dock):
			_fleet_dock.add_theme_constant_override("separation", px(2 if is_drydock else 1))
			if is_drydock:
				_mount_fleet_dock(_bay_host)
				_fleet_dock.size_flags_horizontal = SIZE_FILL
				_fleet_dock.size_flags_vertical = SIZE_FILL
				_fleet_dock.grow_vertical = Control.GROW_DIRECTION_BEGIN
				_fleet_dock.anchor_left = 0.0
				_fleet_dock.anchor_right = 1.0
				_fleet_dock.anchor_top = 1.0
				_fleet_dock.anchor_bottom = 1.0
				_fleet_dock.offset_left = px(8)
				_fleet_dock.offset_right = -px(8)
				_fleet_dock.offset_top = -px(8)
				_fleet_dock.offset_bottom = -px(8)
				# On shorter plans the low strip leaves room for the full set of weapon callouts.
				_fleet_scroll.set_dock_compact(_plan_up() and ui.get_viewport().get_visible_rect().size.y < px(1000))
				_sync_fleet_read_height()
				_settle_dock.call_deferred()
			else:
				_mount_fleet_dock(_bottom_dock_host)
				_fleet_dock.grow_vertical = Control.GROW_DIRECTION_END
				_fleet_dock.anchor_left = 0.0
				_fleet_dock.anchor_right = 0.0
				_fleet_dock.anchor_top = 0.0
				_fleet_dock.anchor_bottom = 0.0
				_fleet_dock.offset_left = 0.0
				_fleet_dock.offset_right = 0.0
				_fleet_dock.offset_top = 0.0
				_fleet_dock.offset_bottom = 0.0
				_fleet_dock.size_flags_horizontal = SIZE_EXPAND_FILL
				_fleet_dock.size_flags_vertical = SIZE_SHRINK_END
				_fleet_scroll.set_dock_compact(true)
				_sync_fleet_read_height()
				_sync_fleet_read_height.call_deferred()
	_mount_plan(_plan_up())


# Worked out from the window, so nothing that stands in the bay can turn the plan on or off.
func _plan_fits() -> bool:
	return not _compact and minf((_available - 14.0) * 0.61, _available - 14.0 - _insp_w) >= PLAN_MIN_W


func _plan_up() -> bool:
	return _active_tab == "drydock" and _plan_fits() and not bool(state.get("bay3d", false))


# The one diagram stands in the plan bay or on the bench, and the damage pill, the arc ghost and the cone light go with it.
func _mount_plan(on: bool) -> void:
	_plan_on = on
	_sync_inspector_density()   # first, so the bench's least height is off the diagram before the plan is laid out
	_plan_bay.visible = on
	_dress(_plan_bay, sy_theme.bench_box(k, 1.0, 1.0) if on else sy_theme.well_box(k))
	_bay_status.visible = not on
	_bay3d.visible = _plan_fits()
	T3.wire_pick(_bay3d, not on, k)
	if not is_instance_valid(diagram):
		return
	if on and _plan_rows.is_empty():
		_build_pins()
	_row_by_weapon = _plan_rows if on else _bench_rows
	_reparent(diagram, _plan_field if on else _compare_tracks.get_parent(), 0)
	diagram.bay = on
	var art := _get_topdown_portrait(selected)
	if art["texture"] != null:
		diagram.replace_ship_texture(null, art["texture"])
		YardPortrait.bind_target(art, diagram)
	if is_instance_valid(_damage_pill):
		_damage_pill.free()
		_add_damage_pill(diagram)
	var lower: Control = _plan_stack.get_parent()
	_mount_orders(lower, on)
	lower.size_flags_vertical = SIZE_FILL if on else SIZE_EXPAND_FILL
	_plan_stack.visible = on
	_reparent(_bench_well, _plan_stack if on else _insp_body_host, 0 if on else _strip.get_index() + 1)
	_reparent(_arm_well, _insp_body_host if on else lower, -1 if on else 0)
	if _active_tab == "drydock" and _offers == null:
		_offers = YardOffers.new()
		_offers.setup(self)
	if is_instance_valid(_offers):
		_reparent(_offers, _plan_stack if on and _available >= 1400 else _insp_body_host)
		_offers.visible = _active_tab == "drydock" and not _offers.hexes.is_empty()
		if _offers.visible:
			_offers.preview_pick()
			_offers.fit_rows.call_deferred()
	_seat_plan()
	_lay_plan()


func _build_pins() -> void:
	for i: int in _bench_rows:
		var card := WeaponCard.new()
		card.mouse_filter = MOUSE_FILTER_STOP
		for key in ["yard_weapon_row", "weapon_summary", "row_line"]:
			card.set_meta(key, _bench_rows[i].get_meta(key, {}))
		var face := sy_theme.tooltip_box(k)
		card.draw.connect(func():   # under the card's own marks
			card.draw_style_box(face, Rect2(Vector2.ZERO, card.size))
			if not card.has_focus() and card.get_meta("lit", false):
				T3.draw_brackets(card, Rect2(Vector2.ZERO, card.size), T3.colour(&"edge_lit"), k, 10.0))
		_wire_inspection(card, _show_weapon_hover.bind(card, card.get_meta("weapon_summary", {}), i), _point_at_weapon.bind(card, i))
		_plan_field.add_child(card)
		_plan_rows[i] = card


# A pin card shows its gun as it is, or as a preview leaves it. Only a volley that moves changes its colour.
func _draw_pin(card: WeaponCard, info: Dictionary) -> void:
	var step: float = info["volley"] - card.get_meta("weapon_summary", info)["volley"]
	card.set_meta("shown", info)
	card.setup(info.merged({"pin": card.get_meta("pin", "full"), "tone": &"warn" if is_zero_approx(step) else (&"good" if step > 0.0 else &"bad"),
		"arc_art": sy_theme.arc_icon(info["arc"]), "pierce_art": sy_theme.badge_icon("shield_pierce")}), k, 0.0)
	card.size = card.art.size


# Keep the orders clear of the fleet strip, including its hover readout.
func _seat_plan() -> void:
	if not _plan_on: return
	var dock := 0.0
	if not _fleet_column:
		var words: float = _fleet_scroll.summary_min_height(_fleet_scroll.size.x) + px(8)
		var pager := _pager_plate.get_combined_minimum_size().y if _pager_plate.visible else 0.0
		dock = _fleet_scroll.size.y + px(16) + maxf(words, pager)
	var height := maxf(px(94), _rail_host.get_combined_minimum_size().y)
	_rail_host.offset_bottom = -dock
	_rail_host.offset_top = -dock - height
	_plan_bay.offset_bottom = _rail_host.offset_top - px(6)
	_seat_toasts(_plan_bay.offset_bottom - _pad)


# A purchase message at the foot of the window would swallow clicks on the next order.
func _seat_toasts(bottom := 0.0) -> void:
	if not is_inside_tree() or not is_instance_valid(ui.toast_box): return
	ui.toast_box.offset_bottom = bottom
	ui.toast_box.offset_top = bottom
	ui.toast_box.set_meta("yard_owner", get_instance_id())


func _exit_tree() -> void:
	if C != null and C.changed.is_connected(_on_campaign_changed): C.changed.disconnect(_on_campaign_changed)
	if is_instance_valid(ui.toast_box) and ui.toast_box.get_meta("yard_owner", 0) == get_instance_id():
		_seat_toasts()
		ui.toast_box.remove_meta("yard_owner")


# Seats the ship, its pins and the gun cards. Where a card would meet the ship or the 3D view button the ship is drawn a little smaller,
# and then the bay starts under the button. A docked tip gets room of its own at the top where the cards still fit under it.
func _lay_plan() -> void:
	var field := _plan_field.size
	if not _plan_on or not is_instance_valid(diagram) or field.y < px(200):
		return
	var guns := _plan_rows.values().map(func(card: WeaponCard) -> Dictionary: return card.get_meta("weapon_summary", {}))
	var column := guns.any(func(gun: Dictionary) -> bool: return not gun["arc"] in ["P", "S"])
	var pins: Dictionary = _get_topdown_portrait(selected)["pins"]
	var from := _plan_field.global_position
	var button := Rect2(_bay3d.global_position - from, _bay3d.size).grow(1.0)
	# Where the bay starts (at the top, well under the button, or right under it) and how many steps smaller the ship is.
	var tries := range(21).map(func(i: int) -> Array: return [[0.0, button.end.y - px(7), button.end.y - px(12)][i % 3], i / 3])
	if tip_dock.visible:
		tries = range(7).map(func(i: int) -> Array: return [tip_dock.global_position.y + tip_dock.size.y - from.y, i]) + tries
	var under := func(what: Rect2, line: PackedVector2Array) -> bool: return range(line.size() - 1).any(func(i: int) -> bool:
		return Rect2(line[i], line[i + 1] - line[i]).abs().grow(1.0).intersects(what))
	for i in tries.size():
		var box := Rect2(0.0, tries[i][0], field.x, field.y - tries[i][0])
		var room := box.grow_individual(0.0, box.size.y * -0.04 * tries[i][1], 0.0, box.size.y * -0.04 * tries[i][1])
		var ship := Diagram.bay_ship(room.size, column, k)
		ship.position += room.position
		var lay := Diagram.pin_layout(guns, pins, box, ship, k)
		var clear := lay.all(func(gun: Dictionary) -> bool: return (box.encloses(gun["card"]) and not gun["card"].intersects(ship) and not gun["card"].intersects(button)
			and not under.call(button, gun["leader"]) and lay.all(func(other: Dictionary) -> bool: return other == gun or not under.call(gun["card"], other["leader"]))))
		if clear or i == tries.size() - 21:
			_plan_lay = lay
			_plan_ship = ship
			diagram.position = room.position
			diagram.size = room.size
		if clear:
			break
	for gun: Dictionary in _plan_lay:
		var card: WeaponCard = _plan_rows[gun["slot"]]
		card.position = gun["card"].position.round()
		card.set_meta("pin", "short" if gun["short"] else "full")
		_draw_pin(card, card.get_meta("shown", card.get_meta("weapon_summary", {})))
	_plan_ink.queue_redraw()


func _draw_plan_ink() -> void:
	for gun: Dictionary in _plan_lay:   # the lit gun's leader is the brighter one
		var ink := SYTheme.ARC_OVERLAP_EDGE if _plan_rows[gun["slot"]].get_meta("lit", false) else SYTheme.ARC_EDGE
		WeaponCard.draw_leader(_plan_ink, gun, Color(ink, 1.0), SYTheme.WELL_BG, k)


# Expand over the pin, towards whichever edge leaves more of the other mounts and the ship visible.
func _over_pin(size: Vector2) -> Vector2:
	var from := _plan_field.global_position
	var bay := Rect2(Vector2.ZERO, (_plan_field.size - size).max(Vector2.ZERO))
	var pin := _hover_row.get_rect()
	var taken: Array = _plan_lay.map(func(gun: Dictionary) -> Rect2: return gun["card"]) + [_plan_ship, _bay3d.get_global_rect() * Transform2D(0, from)]
	var hides := func(at: Vector2) -> float: return taken.reduce(func(sum: float, r: Rect2) -> float:
		return sum + Rect2(at, size).intersection(r).get_area(), 0.0)
	var spots := [pin.position, pin.end - size, Vector2(pin.position.x, pin.end.y - size.y),
		Vector2(pin.end.x - size.x, pin.position.y)].map(func(at: Vector2) -> Vector2: return at.clamp(bay.position, bay.end))
	return from + spots.reduce(func(best: Vector2, at: Vector2) -> Vector2: return at if hides.call(at) < hides.call(best) else best)


const PODIUM_HOLD := &"_shipyard_podium_hold"


# The UI owns this handle across page redraws. The podium stays parented to
# the current stage, and can be freed synchronously by this separate listener.
class PodiumHold extends RefCounted:
	var podium: Control
	var ui: CanvasLayer
	var run: Dictionary
	var sector: int
	var stop: Variant
	var _released := false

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
		if _released: return
		_released = true
		if is_instance_valid(ui) and ui.has_meta(PODIUM_HOLD): ui.remove_meta(PODIUM_HOLD)
		if is_instance_valid(podium): podium.free()
		if ResourceLoader.has_cached("res://render/ship_view.gd"): load("res://render/ship_view.gd").clear_look_cache()
		if ResourceLoader.has_cached("res://fx/fx_hull.gd"): load("res://fx/fx_hull.gd").prune_dead.call_deferred()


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
	_plan_bay = _panel(sy_theme.well_box(k))
	_plan_bay.name = "PlanBay"
	_plan_bay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.add_child(_plan_bay)
	_rail_host = _column(0)
	_rail_host.set_anchors_and_offsets_preset(PRESET_BOTTOM_WIDE)
	_rail_host.grow_vertical = GROW_DIRECTION_BEGIN
	_rail_host.minimum_size_changed.connect(_seat_plan)
	_rail_host.ready.connect(_seat_plan)
	_stage.add_child(_rail_host)
	_plan_field = ColorRect.new()
	_plan_field.color = SYTheme.WELL_BG
	_plan_field.mouse_filter = MOUSE_FILTER_IGNORE
	_plan_field.resized.connect(_lay_plan)
	_plan_field.draw.connect(func(): _plan_field.draw_texture_rect(T3.art_texture("t3_hex_floor", k), Rect2(Vector2.ZERO, _plan_field.size), true))
	_plan_bay.add_child(_plan_field)
	_bay3d = T3.wire_pick(Button.new(), false, k)
	_bay3d.name = "Bay3D"
	_bay3d.text = "3D view"
	_bay3d.pressed.connect(func():
		_hide_weapon_hover()
		_clear_preview(_preview_key)
		state["bay3d"] = _plan_on   # the page's own state, never the run's or the save's
		_apply_tab(_active_tab))
	Kit.wire_sound(_bay3d, "quiet")
	_bay3d.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, px(10))
	_bay3d.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	var beside := px(108 if _plan_fits() else 10)   # what stands along the top of the bay ends before the button

	var overlay := _row(10)
	overlay.mouse_filter = MOUSE_FILTER_IGNORE
	overlay.anchor_left = 0.0
	overlay.anchor_right = 1.0
	overlay.anchor_top = 0.0
	overlay.anchor_bottom = 0.0
	overlay.offset_left = px(10)
	overlay.offset_right = -beside
	overlay.offset_top = px(6)
	overlay.offset_bottom = px(30)
	# Words over the live gantry stand on the kit's scrim (issue 4299).
	_bay_status = _line("", GS.TEXT)
	_bay_status.name = "BayStatus"
	_bay_status.add_theme_stylebox_override("normal", T3.scrim_box(k, 8.0, 2.0))
	overlay.add_child(_bay_status)
	var fill := Control.new()
	fill.size_flags_horizontal = SIZE_EXPAND_FILL
	fill.mouse_filter = MOUSE_FILTER_IGNORE
	overlay.add_child(fill)
	_bay_code = _line("", GS.TEXT, Kit.mono_font())
	_bay_code.add_theme_stylebox_override("normal", T3.scrim_box(k, 8.0, 2.0))
	_bay_code.visible = dev_codes()   # RULEBOOK 9.8: raw hull code stays behind --dev
	overlay.add_child(_bay_code)
	_stage.add_child(overlay)
	# issue 3763 run 2: the repair tip docks at the top of the gantry, never as a full-width row above the side columns.
	tip_dock = HBoxContainer.new()
	tip_dock.name = "TipDock"
	tip_dock.alignment = BoxContainer.ALIGNMENT_END
	tip_dock.mouse_filter = MOUSE_FILTER_IGNORE   # only the tip in it takes the pointer
	tip_dock.anchor_left = 0.0
	tip_dock.anchor_right = 1.0
	tip_dock.offset_left = px(10)
	tip_dock.offset_right = -beside
	tip_dock.offset_top = px(34)
	tip_dock.hide()
	tip_dock.resized.connect(_lay_plan)
	tip_dock.visibility_changed.connect(_lay_plan)
	_stage.add_child(tip_dock)
	_stage.add_child(_bay3d)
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
	if state.get("uid", ship.uid) != ship.uid:
		_page.erase("confirmLateCp")
	selected = ship
	state["uid"] = ship["uid"]
	var uid := str(ship["uid"])
	_fleet_scroll.show_fleet(C.RUN["fleet"], uid, str(C.RUN.get("flagUid")))
	_sync_fleet_read_height()
	if keep_focus:
		_fleet_scroll.card_for(uid).grab_focus()
	_fleet_scroll.reveal(uid)
	_build_inspector()
	_sync_compare_words()
	_show_model(ship, false)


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


# The offer rows' picture: twice as wide as it is tall, with the whole ship in it (issue 4299).
func _get_offer_portrait(ship: Dictionary) -> Dictionary:
	var tpl := str(ship["tpl"])
	if not _offer_portraits.has(tpl):
		_offer_portraits[tpl] = YardPortrait.make_card_portrait(self, C, ship, Vector2i(px(248), px(124)))
	return _offer_portraits[tpl]


func _get_topdown_portrait(ship: Dictionary) -> Dictionary:
	var pixels := Vector2i(1024, 512) if _plan_up() else Vector2i(px(256), px(128))   # the plan bay's ship is up to 760 px long
	var key := [str(ship["tpl"]), pixels]
	if not _topdown_portraits.has(key):
		_topdown_portraits[key] = YardPortrait.make_topdown(self, C, ship, pixels)
	return _topdown_portraits[key]


func _build_inspector() -> void:
	_offers = null
	_clear(_hover_crew)
	_clear(_rail_host)
	_action_well = null
	_clear(_plan_field)   # with the old ship's diagram, pins and cards
	_plan_lay = []
	_plan_ink = Control.new()
	_plan_ink.mouse_filter = MOUSE_FILTER_IGNORE
	_plan_ink.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_plan_ink.draw.connect(_draw_plan_ink)
	_plan_field.add_child(_plan_ink)
	_meters.clear()
	_tracks.clear()
	_tiles.clear()
	_plan_rows.clear()
	_bench_rows.clear()
	_row_by_weapon = _bench_rows
	_row_stat_labels.clear()
	_row_layouts.clear()
	_arm_auto_scrolled = false
	_arm_scroll_before = 0
	_damage_pill = null
	_sale_flagship = null; _sale_btn = null; _sale_flags = 0
	_full_specs_btn = null
	_insp_outer_scroll = null
	_insp_body_host = null
	_head_v = null
	_head_h = null
	_ship_name_lbl = null
	_ship_sub_lbl = null
	_cap_wide_row = null
	_cap_face_ctrl = null
	_cap_right_col = null
	_cap_chips_col = null
	_cap_tiles_row = null
	_bench_well = null
	_compare_tracks = null
	_funds_slot = null
	_arm_well = null
	_arm_col = null
	# the broker's orders outlive an inspector rebuild; only the buttons being freed leave the map
	for id in _preview_buttons.keys():
		var b = _preview_buttons[id]
		if not is_instance_valid(b) or not is_ancestor_of(b) or _inspector.is_ancestor_of(b):
			_preview_buttons.erase(id)
	_clear(_inspector)
	_inspected = null
	diagram = null
	var t: Dictionary = C.HULLS[selected["tpl"]]
	var d: Dictionary = C.derive(selected)
	var cap: Dictionary = selected["cap"]
	var fac: String = str(C.factionOfTpl(selected["tpl"]))

	# 1. Ship Title & Class/Mark/Faction subtitle (stacked on Dry Dock; single baseline row on wide Broker).
	_head_v = _column(2)
	_inspector.add_child(_head_v)
	_head_h = _row(10)
	_head_h.size_flags_horizontal = SIZE_EXPAND_FILL
	_head_h.visible = false
	_inspector.add_child(_head_h)
	var ship_name := Kit.role_label(str(selected["name"]).to_upper(), "Shipyard summary", "name", k, SYTheme.TEXT, Kit.head_font(), "display")
	ship_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ship_name_lbl = ship_name
	_name_row = _row(10)
	_head_v.add_child(_name_row)
	_name_row.add_child(ship_name)
	_wire_inspection(ship_name, _show_captain)
	var sub_text := "%s · Mk %s · %s" % [str(t["n"]), C.roman(selected["mk"]), SYTheme.faction_display_name(C, fac)]
	var sub_lbl := Kit.role_label(sub_text, "Shipyard summary", "stats", k, SYTheme.TEXT2)
	sub_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ship_sub_lbl = sub_lbl
	_head_v.add_child(sub_lbl)
	var milestones: Array = C.mk_traits(selected)
	if not milestones.is_empty():   # issue 4940: the Mark milestones by name, their rules on the hover. Mk I keeps its height.
		var names := milestones.map(func(m: Dictionary) -> String: return m["n"])
		var tag := Kit.role_label(" / ".join(PackedStringArray(names)), "Shipyard summary", "stats", k, SYTheme.TEXT)
		tag.name = "MarkMilestones"
		_head_v.add_child(tag)
		var rules_said := milestones.map(func(m: Dictionary) -> String: return ui._wrap_words("%s: %s" % [m["n"], m["d"]]))
		for l: Label in [sub_lbl, tag]:   # the wide broker's one-row head shows the first alone
			l.mouse_filter = MOUSE_FILTER_PASS
			l.tooltip_text = "\n".join(PackedStringArray(rules_said))

	# 2. Scrollable inspector middle so any viewport height/scale fits cleanly without pushing the bay off-screen
	var insp_body_host: VBoxContainer = _inspector
	if not _compact:
		var outer_sc := _scroll()
		outer_sc.name = "InspectorOuterScroll"
		outer_sc.size_flags_vertical = SIZE_EXPAND_FILL
		_inspector.add_child(outer_sc)
		_insp_outer_scroll = outer_sc
		insp_body_host = _column(6)
		outer_sc.add_child(insp_body_host)
	_insp_body_host = insp_body_host

	# Captain portrait + Callsign/Name + the stat chips (ARMOR, TURNS, COMMAND) and a preview's trade-off tags
	_build_captain_and_tiles(insp_body_host, cap, t, d)

	# 3. issue 4000: the consequence strip (CP and refit-slot cells, funds left, one warning line) right above the bench,
	# then the recessed firing-arc bench with the four aligned compare tracks beside the diagram. Issue 4030 R3 (Option
	# 2B): a section lost last battle is a compact warning pill in the bench's bottom-left corner, never a stray line.
	_damage_cut = PackedStringArray()
	if float(selected["hp"]) < float(d["maxHp"]) and selected.get("yard_sections") is Dictionary:
		var recorded: Dictionary = Podium.damage_snapshot(selected, d["maxHp"])["sec"]
		for pair in [["prow", "Prow"], ["mid", "Mid"], ["eng", "Engines"]]:
			if recorded[pair[0]].get("broken") == true:
				_damage_cut.append(pair[1])
	_build_strip(insp_body_host, t)
	_build_diagram_well(insp_body_host, t, d)

	# 4. Prize note
	if C.jt(selected.get("ripped")):
		var prize := _word("Recovered hull", SYTheme.TEXT2)
		prize.mouse_filter = MOUSE_FILTER_PASS
		prize.tooltip_text = "Recovered hull, links ripped out."
		insp_body_host.add_child(prize)

	# 5. Lower Split: the ship's Armament in its own recessed well (left), then the Ship Orders in a matching well (right).
	# Issue 4030 R2 (Ryan: "armament seems like it's lining up or part of the right hand rail"): the well frames what the
	# ship carries. Issue 4030 R3 (Option 2B): the orders get the same frame, the same bold header and the same divider,
	# so both columns read balanced and intentional.
	var lower := _row(8 if _narrow_specs else 12)
	lower.name = "LowerSplit"
	lower.size_flags_horizontal = SIZE_EXPAND_FILL
	lower.size_flags_vertical = SIZE_EXPAND_FILL
	insp_body_host.add_child(lower)
	_plan_stack = _column(6)
	lower.add_child(_plan_stack)

	var arm_well := _panel(sy_theme.well_box(k, 10.0, 8.0))
	arm_well.name = "ArmamentWell"
	arm_well.size_flags_horizontal = SIZE_EXPAND_FILL
	arm_well.size_flags_vertical = SIZE_EXPAND_FILL
	arm_well.size_flags_stretch_ratio = 1.65
	_arm_well = arm_well
	lower.add_child(arm_well)
	var arm_col := _column(6)
	arm_col.size_flags_vertical = SIZE_EXPAND_FILL
	_arm_col = arm_col
	arm_well.add_child(arm_col)

	var arm_title := Kit.label("ARMAMENT", 22, k, SYTheme.TEXT, Kit.head_font(), false)
	arm_title.name = "ArmamentTitle"
	# R177: the column legend moved to this hover; each row already names its figures (dmg, Range, hit at)
	arm_title.mouse_filter = MOUSE_FILTER_PASS
	arm_title.tooltip_text = "Each row: volley damage · range · hit chance.\nHover a row or its cone on the bench for the full figures."
	arm_col.add_child(arm_title)
	arm_col.add_child(_divider())

	inspector_scroll = _scroll()
	inspector_scroll.custom_minimum_size.y = px(272)
	arm_col.add_child(inspector_scroll)

	var arm_body := _column(6)
	inspector_scroll.add_child(arm_body)
	_live_stats = _column(6)
	arm_body.add_child(_live_stats)
	_build_armament_rows(_live_stats, d)

	# Full specs opens below the tracks without moving the orders.
	_full_specs_box = _column(4)
	_full_specs_box.hide()
	T3.fold(_live_stats, _full_specs_box).settled.connect(func(open: bool) -> void:
		_arm_well.visible = open or not _plan_on
		if open and is_instance_valid(inspector_scroll):
			inspector_scroll.ensure_control_visible.call_deferred(_full_specs_box))
	_populate_full_specs(_full_specs_box, t)

	_full_specs_btn = _order_button("Full specs", func():
		if is_instance_valid(_full_specs_box):
			_arm_well.show()
			T3.set_fold(_full_specs_box, not _full_specs_box.visible)
			_show_picked_offer())
	_full_specs_btn.toggle_mode = true
	_full_specs_btn.set_meta("disclosure", "Full specs")

	# Bottom full-width Leave Shipyard bar lives in _leave_slot (docked by CampaignUI._page_finish)
	if not is_instance_valid(_docked_leave):
		var leave := _campaign_button(_leave_words(), "leaveYard")
		_style_leave_button(leave)
		_clear(_leave_slot)
		_leave_slot.add_child(leave)
		_docked_leave = leave
	_mount_plan(_plan_up())


static func _reparent(child: Node, target: Node, at := -1) -> void:
	if child.get_parent() == target:
		return
	if child.get_parent() != null:
		child.get_parent().remove_child(child)
	target.add_child(child)
	target.move_child(child, at)


# Hull Broker closes the 3D bay and hides ActionWell, giving InspectorConsole 45% width above the docked FleetDock.
# Reflowing the header, captain/tiles band, compare bench, and ArmamentWell uses that extra width so 100% of the bench,
# all four compare tracks, the warning slot, and the gun rows stay visible without scrolling at 1.0x, 1.15x and 1.3x.
func _sync_inspector_density() -> void:
	var wide_compare := (not _compact) and (_active_tab != "drydock")
	var wide_tiles := wide_compare and _available >= 1340.0
	if is_instance_valid(_inspector):
		_inspector.add_theme_constant_override("separation", px(4 if wide_compare else 6))
	if is_instance_valid(_insp_body_host):
		_insp_body_host.add_theme_constant_override("separation", px(4 if wide_compare else 6))
		# Issue 4439: the bench keeps its height and the guns take the rest of the console, so no gun is cut over empty room.
		_insp_body_host.size_flags_vertical = SIZE_EXPAND_FILL if wide_compare or _plan_on else SIZE_FILL
	if is_instance_valid(_head_v) and is_instance_valid(_head_h) and is_instance_valid(_ship_name_lbl) and is_instance_valid(_ship_sub_lbl):
		var name_w: float = Kit.head_font().get_string_size(_ship_name_lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1, _ship_name_lbl.get_theme_font_size("font_size")).x
		var one_row_head: bool = wide_tiles and name_w <= float(px(330))
		if one_row_head:
			_head_v.visible = false
			_head_h.visible = true
			_ship_name_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
			_ship_name_lbl.size_flags_horizontal = SIZE_SHRINK_BEGIN
			_ship_sub_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
			_ship_sub_lbl.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
			_reparent(_ship_name_lbl, _head_h)
			_reparent(_ship_sub_lbl, _head_h)
		else:
			_head_h.visible = false
			_head_v.visible = true
			_ship_name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			_ship_name_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
			_ship_sub_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
			_ship_sub_lbl.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			_reparent(_ship_name_lbl, _name_row)
			_reparent(_ship_sub_lbl, _head_v, 1)
		_ship_name_lbl.mouse_filter = MOUSE_FILTER_STOP if _plan_on else MOUSE_FILTER_IGNORE
		_ship_name_lbl.focus_mode = FOCUS_ALL if _plan_on else FOCUS_NONE
	if is_instance_valid(_cap_face_ctrl):
		_cap_face_ctrl.custom_minimum_size = Vector2.ONE * px(50 if wide_tiles else 76)
		_reparent(_cap_face_ctrl.get_parent(), _hover_crew if _plan_on else _cap_wide_row, 0)
		for key in ["TURNS", "COMMAND"]:
			var tile: Control = _tiles[key].tile
			_reparent(tile, _hover_crew if _plan_on else _cap_tiles_row)
			tile.focus_mode = FOCUS_NONE if _plan_on else FOCUS_ALL
			tile.mouse_filter = MOUSE_FILTER_IGNORE if _plan_on else MOUSE_FILTER_PASS
		var armor: Control = _tiles.ARMOR.tile
		_reparent(armor, _cap_wide_row if _plan_on else _cap_tiles_row, -1 if _plan_on else 0)
		armor.size_flags_horizontal = SIZE_SHRINK_END if _plan_on else SIZE_EXPAND_FILL
		_cap_tiles_row.visible = not _plan_on
	if is_instance_valid(_cap_chips_col) and is_instance_valid(_cap_tiles_row) and is_instance_valid(_cap_wide_row) and is_instance_valid(_cap_right_col):
		if wide_tiles:
			_cap_tiles_row.add_theme_constant_override("separation", px(12))
			_cap_tiles_row.size_flags_horizontal = SIZE_EXPAND_FILL
			_cap_tiles_row.size_flags_vertical = SIZE_SHRINK_BEGIN
			_cap_chips_col.visible = true
			_cap_chips_col.custom_minimum_size.x = px(280)
			_reparent(_cap_tiles_row, _cap_chips_col)
			if is_instance_valid(_delta_stats):
				_reparent(_delta_stats, _cap_chips_col)
		else:
			_cap_chips_col.visible = false
			_cap_tiles_row.add_theme_constant_override("separation", px(18))
			_cap_tiles_row.size_flags_horizontal = SIZE_EXPAND_FILL
			_cap_tiles_row.size_flags_vertical = SIZE_FILL
			_reparent(_cap_tiles_row, _cap_right_col)
			if is_instance_valid(_delta_stats):
				_reparent(_delta_stats, _cap_right_col)
		for cap_key in _tiles:
			var tile: Control = _tiles[cap_key].get("tile")
			if is_instance_valid(tile):
				tile.add_theme_constant_override("margin_top", px(1 if wide_tiles else 4))
				tile.add_theme_constant_override("margin_bottom", px(1 if wide_tiles else 4))
	if is_instance_valid(_bench_well):
		_dress(_bench_well, sy_theme.well_box(k, 10.0, 8.0) if _plan_on else sy_theme.bench_box(k, 8.0, 5.0 if wide_compare else 8.0))
		_bench_well.custom_minimum_size.y = 0.0 if _plan_on else float(px(188 if wide_compare else 260))
	if is_instance_valid(diagram):
		var diag_w := 260.0 if wide_compare else (262.0 if _narrow_specs else 280.0)
		diagram.custom_minimum_size = Vector2.ZERO if _plan_on else Vector2(px(diag_w), px(176 if wide_compare else 242))
	if is_instance_valid(_compare_tracks):
		_compare_tracks.size_flags_horizontal = SIZE_EXPAND_FILL if _plan_on else SIZE_FILL
		_compare_tracks.add_theme_constant_override("separation", px(4 if wide_compare else 10))
		for key in _tracks:
			var col: VBoxContainer = _tracks[key].get("col")
			if is_instance_valid(col):
				col.add_theme_constant_override("separation", px(2 if wide_compare else 4))
	if is_instance_valid(_funds_slot) and is_instance_valid(_funds_row):
		var warn_h := ceilf(Kit.body_font().get_height(px(17))) * 2.0 if wide_compare else float(px(24)) * 2.0
		_funds_slot.custom_minimum_size.y = maxf(_funds_row.get_combined_minimum_size().y, warn_h)
	if is_instance_valid(_arm_well):
		_arm_well.add_theme_stylebox_override("panel", sy_theme.well_box(k, 10.0, 5.0 if wide_compare else 8.0))
		_arm_well.visible = not _plan_on or _full_specs_box.visible
	if is_instance_valid(_arm_col):
		_arm_col.add_theme_constant_override("separation", px(4 if wide_compare else 6))
	var single_line_guns := wide_compare and _available >= 1340.0
	if is_instance_valid(_live_stats):
		_live_stats.add_theme_constant_override("separation", px(2 if single_line_guns else 6))
	for r: Dictionary in _row_layouts:
		var wrap: VBoxContainer = r["wrap"]
		var hrow: HBoxContainer = r["hrow"]
		var arc: TextureRect = r["arc"]
		var text_col: VBoxContainer = r["text_col"]
		var title: Label = r["title"]
		var detail: HFlowContainer = r["detail"]
		var edge: Control = r["edge"]
		if not is_instance_valid(wrap) or not is_instance_valid(hrow):
			continue
		wrap.visible = not _plan_on   # the gun's pin card stands in for it
		if single_line_guns:
			wrap.add_theme_constant_override("separation", px(1))
			hrow.add_theme_constant_override("separation", px(8))
			arc.custom_minimum_size = Vector2.ONE * px(22)
			text_col.size_flags_vertical = SIZE_SHRINK_CENTER
			title.size_flags_vertical = SIZE_SHRINK_CENTER
			detail.size_flags_horizontal = SIZE_SHRINK_END
			detail.size_flags_vertical = SIZE_SHRINK_CENTER
			detail.custom_minimum_size.x = px(GUN_LINE_W)   # one line, on the same columns for every gun
			_reparent(detail, hrow)
			hrow.move_child(edge, hrow.get_child_count() - 1)
		else:
			wrap.add_theme_constant_override("separation", px(4))
			hrow.add_theme_constant_override("separation", px(10))
			arc.custom_minimum_size = Vector2.ONE * px(24 if _tight() else 32)
			text_col.size_flags_vertical = SIZE_FILL
			title.size_flags_vertical = SIZE_FILL
			detail.size_flags_horizontal = SIZE_EXPAND_FILL
			detail.size_flags_vertical = SIZE_FILL
			detail.custom_minimum_size.x = 0.0
			_reparent(detail, text_col)
		_seat_gun_stats(detail)
		# A tight console leaves the arc's word to its icon and hover, and one-line guns the rules to their columns.
		r["arc_word"].visible = not _tight()
		if r["rule"] != null: r["rule"].visible = not _plan_on and not (single_line_guns and _tight())
	if is_instance_valid(inspector_scroll):
		inspector_scroll.custom_minimum_size.y = px(92 if wide_compare else (200 if _plan_on else 272))


func dock_leave_button(b: Button) -> void:
	# CampaignUI passes its finishing button here after the first inspector is built.
	_style_leave_button(b)
	_clear(_leave_slot)
	_leave_slot.add_child(b)
	_docked_leave = b


func _leave_words() -> String:
	return "Leave Growth Cradle" if C._is_chorus() else "Leave Shipyard"


func _style_leave_button(b: Button) -> void:
	# Folding the offers grid can slide Leave under the second click on a held refit.
	YardFleetColumn.guard_double_click(b)
	# Leaving is always there and never the point of the visit: the kit's plain command face, so a Buy leads (issue 4299).
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	b.set_meta("finish", true)
	Dialog.order_words(b, _leave_words(), k)
	Kit.wire_sound(b, ui.cue_role("leaveYard", "primary"))


func _build_captain_and_tiles(parent: VBoxContainer, cap: Dictionary, t: Dictionary, d: Dictionary) -> void:
	var row := _row(10)
	row.size_flags_horizontal = SIZE_EXPAND_FILL
	_cap_wide_row = row
	parent.add_child(row)

	var face_well := _panel(sy_theme.well_box(k, 2.0, 2.0))
	face_well.size_flags_vertical = SIZE_SHRINK_BEGIN
	var face_ctrl := _face(cap, 76)
	_cap_face_ctrl = face_ctrl
	face_well.add_child(face_ctrl)
	row.add_child(face_well)

	var right := _column(2)
	right.size_flags_horizontal = SIZE_EXPAND_FILL
	_cap_right_col = right
	row.add_child(right)

	var cap_row := _row(8)
	var cs := Kit.role_label(str(cap["callsign"]).to_upper(), "Shipyard summary", "heading", k, SYTheme.TEXT, Kit.head_font())
	cs.add_theme_font_size_override("font_size", px(22))
	cs.autowrap_mode = TextServer.AUTOWRAP_OFF
	cap_row.add_child(cs)
	var full_cap := "%s %s" % [C.rankName(cap), str(cap["full_name"])]
	var cap_lbl := Kit.role_label("· " + full_cap, "Shipyard summary", "captain", k, SYTheme.TEXT2)
	cap_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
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

	# The ship stats no track shows: ARMOR, TURNS, COMMAND (values from C.derive and tables.json, hover words from
	# rules.gd; SPEED reads once, on its compare track, issue 4030 R2).
	# Issue 3352 run 4 (Audit #4 check 4, "remove every card"): passive numbers get no frame; type and spacing carry them.
	var tiles := _row(18)
	tiles.size_flags_horizontal = SIZE_EXPAND_FILL
	_cap_tiles_row = tiles
	right.add_child(tiles)
	var tips := SYTheme.stat_tips(C, sy_theme.rules(), selected, d)
	var vals := _tile_values(selected)
	for cap_key in TILES:
		tiles.add_child(_stat_tile(cap_key, _tile_text(cap_key, vals[cap_key]), tips[cap_key]))
	# A preview's other trade-offs (no chip or track shows them) on their own line under the chips, in room kept for it
	# (issue 4269: they used to hang at the end of the chips' row). The hover lists every change.
	_delta_stats = _line("", SYTheme.TEXT, Kit.mono_font())
	_delta_stats.name = "PreviewTags"
	_delta_stats.size_flags_horizontal = SIZE_EXPAND_FILL
	_delta_stats.custom_minimum_size.y = ceilf(Kit.mono_font().get_height(px(17)))
	_delta_stats.clip_text = true   # its words never widen the inspector; _tag_line keeps them inside it
	_show_delta("", "")
	right.add_child(_delta_stats)

	var chips_col := _column(1)
	chips_col.size_flags_horizontal = SIZE_EXPAND_FILL
	chips_col.size_flags_stretch_ratio = 1.18
	chips_col.size_flags_vertical = SIZE_SHRINK_CENTER
	chips_col.visible = false
	_cap_chips_col = chips_col
	row.add_child(chips_col)


func _stat_tile(caption: String, value: String, tip: String) -> Control:
	var p := StatTileBox.new()
	for side in ["margin_left", "margin_right"]:
		p.add_theme_constant_override(side, 0)
	p.add_theme_constant_override("margin_top", px(4))
	p.add_theme_constant_override("margin_bottom", px(4))
	p.size_flags_horizontal = SIZE_EXPAND_FILL
	p.mouse_filter = MOUSE_FILTER_PASS
	p.tooltip_text = "%s: %s\n%s" % [caption, value, tip]
	p.set_meta("yard_stat_tile", caption)
	# Issue 4054 B3: the yard's own hover card replaces the engine tooltip (StatTileBox returns none), placed below the row.
	p.set_meta("tile_tip", tip)
	_wire_inspection(p, _show_tile_hover.bind(p, caption))
	var v := _column(1)
	v.mouse_filter = MOUSE_FILTER_IGNORE
	p.add_child(v)
	var cl := Kit.label(caption, 17, k, T3.colour(&"text_dim"), Kit.body_font(), false)
	cl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var vl := Kit.label(value, 20, k, SYTheme.TEXT, Kit.mono_font(), false)
	var mark := DeltaMark.new(k, Kit.mono_font())
	mark.size_flags_vertical = SIZE_SHRINK_CENTER
	mark.hide()
	var val_row := _row(4)
	val_row.alignment = BoxContainer.ALIGNMENT_CENTER
	val_row.mouse_filter = MOUSE_FILTER_IGNORE
	val_row.add_child(vl)
	val_row.add_child(mark)
	v.add_child(cl)
	v.add_child(val_row)
	_tiles[caption] = {"value": vl, "mark": mark, "rest": value, "tile": p}
	return p


# Issue 4030: a preview's chip figures: the new value with the delta shape beside it; old == new stays at rest.
func _tile_values(ship: Dictionary, derived := {}) -> Dictionary:
	var d: Dictionary = derived if not derived.is_empty() else C.derive(ship)
	return {"ARMOR": float(d["armor"]), "TURNS": float(d["turns"]), "COMMAND": float(C.HULLS[ship["tpl"]]["cp"])}


func _tile_text(caption: String, v: float) -> String:
	return C.pct(v) if caption == "ARMOR" else C.numstr(snappedf(v, 0.01))


func _set_tile(caption: String, old, new, alone := false) -> void:
	var t: Dictionary = _tiles.get(caption, {})
	if t.is_empty():
		return
	var mark: DeltaMark = t["mark"]
	var vl: Label = t["value"]
	mark.hide()
	vl.text = t["rest"]
	t["tile"].set_meta("tile_state", "rest")
	if old == null or new == null or (is_equal_approx(float(old), float(new)) and not alone):
		return
	vl.text = _tile_text(caption, float(new))
	if alone:
		t["tile"].set_meta("tile_state", "alone")
		return
	# Turns and armour: more is better; a dearer hull's command cost is worse.
	var up := float(new) > float(old)
	var step := absf(float(new) - float(old))
	mark.set_dir(up, up != (caption == "COMMAND"), C.pct(step) if caption == "ARMOR" else C.numstr(snappedf(step, 0.01)))
	mark.show()
	t["tile"].set_meta("tile_state", "gain" if up else "loss")


# Issue 4054 B3: a bought hull adds its command points to the fleet's, so the COMMAND chip shows the fleet's total after
# buying against the limit ("12 / 14", with the rise as the delta shape), not the hull against the selected ship.
func _set_fleet_cp_tile(cp: float) -> void:
	var used: float = C.fleetCP()
	var after := used + cp
	_set_tile("COMMAND", used, after)
	var t: Dictionary = _tiles.get("COMMAND", {})
	if t.is_empty():
		return
	(t["value"] as Label).text = "%s / %s" % [C.numstr(after), C.numstr(C.commandCap())]
	t["tile"].set_meta("fleet_cp_after", after)


func _build_diagram_well(parent: VBoxContainer, t: Dictionary, d: Dictionary) -> void:
	var well := _panel(sy_theme.bench_box(k, 8.0, 8.0))   # the arc bench: the yard's one IDENTITY frame (R578 check 5)
	well.size_flags_horizontal = SIZE_EXPAND_FILL
	well.size_flags_stretch_ratio = 1.65
	well.custom_minimum_size.y = px(260)   # the bench gives its spare height to the change line above it (issue 4269)
	_bench_well = well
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
	diagram.custom_minimum_size = Vector2(px(280), px(242))
	var td := _get_topdown_portrait(selected)
	var td_tex: Texture2D = td["texture"]
	var flat_sil := false
	if td_tex == null:
		var code := HT.code_for(C.factionOfTpl(selected["tpl"]), str(t["cls"]))
		td_tex = _trimmed(Kit.silhouette(code))
		flat_sil = true
	diagram.configure(C, selected, d, k, td_tex, flat_sil, sy_theme.shield_ring_texture())
	if td["texture"] != null:
		YardPortrait.bind_target(td, diagram)
	diagram.weapon_hovered.connect(_on_wedge_hover)
	hbox.add_child(diagram)
	if not _damage_cut.is_empty():
		_add_damage_pill(diagram)

	# Right (issue 4000, Option B): four aligned, unboxed compare tracks. The engraved groove is the bar; the words sit
	# above it. At rest each shows today's figure; a preview moves only the stats that change.
	var side := _column(10)
	side.name = "CompareTracks"
	side.custom_minimum_size.x = px(TRACK_W)
	side.size_flags_horizontal = SIZE_FILL
	side.size_flags_vertical = SIZE_SHRINK_CENTER
	_compare_tracks = side
	hbox.add_child(side)

	var hull_tint := GS.hull_tint(float(selected["hp"]), float(d["maxHp"]), SYTheme.HULL_BONE)   # issue 3352 run 4: the battle HUD's 35% line
	if hull_tint == GS.HULL_LOW:
		hull_tint = SYTheme.HULL_LOW_BENCH   # 5.4:1 on the gunmetal bench (Neon r7)
	var is_ch: bool = bool(C._is_chorus())
	var hull_meter := _meter(float(selected["hp"]), float(d["maxHp"]), hull_tint, 7, &"hull")
	hull_meter.set_meta("yard_meter", "hull")
	hull_meter.set_meta("full", float(d["maxHp"]))
	_meters["hull"] = hull_meter
	_add_track(side, "hull", "CARAPACE" if is_ch else "HULL", "%s / %s" % [C.hull_text(selected["hp"]), C.hull_text(d["maxHp"])],   # issue 4054 B1: a / b
		hull_tint, hull_meter, float(d["maxHp"]), "%s now / full. Below 35%% it turns the warning colour, as on the battle plate." % ("Carapace" if is_ch else "Hull"))
	var seen := _figures()
	for ship: Dictionary in C.RUN["fleet"]:
		if str(ship["uid"]) != str(selected["uid"]):
			seen["hull:" + str(ship["uid"])] = float(ship["hp"])   # repaired off screen: it shows its new hull at once when picked
	var hull_key := "hull:" + str(selected["uid"])
	var mended: bool = float(selected["hp"]) > float(seen.get(hull_key, INF)) and hull_tint == SYTheme.HULL_BONE   # green says a gain, and muddies the low red
	T3.roll(_tracks["hull"]["now"], seen, hull_key, float(selected["hp"]),
		func(v) -> String: return "%s / %s" % [C.hull_text(v), C.hull_text(d["maxHp"])], &"good" if mended else &"")
	var sh_meter := _meter(float(d["shMax"]), maxf(1.0, float(d["shMax"])), SYTheme.GLACIER, 7, &"shield")
	sh_meter.set_meta("yard_meter", "shield_pool")
	sh_meter.set_meta("full", float(d["shMax"]))
	_meters["shield_pool"] = sh_meter
	_add_track(side, "shield", "SHIELD", C.numstr(d["shMax"]), SYTheme.GLACIER, sh_meter, maxf(1.0, float(d["shMax"])),
		"Shield pool: absorbs damage before the hull and recharges each round.")
	# Volley and Speed read against the best in your fleet, so a bar says where this ship stands among yours.
	var best_volley := 1.0
	var best_speed := 1.0
	for s: Dictionary in C.RUN["fleet"]:
		var sd: Dictionary = C.derive(s)
		best_volley = maxf(best_volley, PreviewOp.volley(sd))
		best_speed = maxf(best_speed, float(sd["speed"]))
	var volley := PreviewOp.volley(d)
	var steel := T3.colour(&"edge_lit")
	_add_track(side, "volley", "VOLLEY", _track_text("volley", volley), SYTheme.TEXT, _meter(volley, best_volley, steel, 7, &"edge_lit"),
		best_volley, "Every gun's volley summed (shots x damage). The bar reads against the strongest volley in your fleet.")
	_add_track(side, "speed", "SPEED", C.numstr(d["speed"]), SYTheme.TEXT, _meter(float(d["speed"]), best_speed, steel, 7, &"edge_lit"),
		best_speed, "Movement points each activation. The bar reads against the fastest ship in your fleet.")
	_build_funds_slot(side)


# Issue 4030 R3 (Option 2B): the sections lost last battle as one compact warning pill overlaid on the arc bench's
# bottom-left corner (the kit's warning shape and "Prow lost"); the repair note is its tip. The diagram lifts its
# bottom-left callout clear of it.
func _add_damage_pill(host: Control) -> void:
	var cut := ", ".join(_damage_cut)
	var pill := _panel(sy_theme.well_box(k, 6.0, 2.0))
	pill.name = "DamagePill"
	pill.mouse_filter = MOUSE_FILTER_PASS
	var owner := str(selected.get("name", ""))
	pill.tooltip_text = "Last battle damage on %s: %s lost. Any paid repair restores %s." % [owner, cut, "it" if _damage_cut.size() == 1 else "them"]
	# Unwrapped label so the pill takes its natural single-line width (plus the warning triangle's left room). Issue 4054
	# B3: the owned ship's name leads, so the loss never reads as the broker offer's while one is compared on the bench.
	# The plan bay holds that ship alone, so there the pill is short enough for the corner pin_layout keeps clear of cards and lines.
	var hurt := _line(("%s: %s lost" % [owner, cut]) if owner != "" and not _plan_on else cut + " lost", SYTheme.TEXT2)
	_warn_prefix(hurt)
	hurt.name = "DamageWords"
	hurt.mouse_filter = MOUSE_FILTER_IGNORE
	pill.add_child(hurt)
	host.add_child(pill)
	_damage_pill = pill
	var inset := float(px(6))
	pill.set_anchors_and_offsets_preset(PRESET_TOP_LEFT if _plan_on else PRESET_BOTTOM_LEFT, PRESET_MODE_MINSIZE, int(inset))
	pill.grow_vertical = Control.GROW_DIRECTION_END if _plan_on else Control.GROW_DIRECTION_BEGIN
	var sync_note := func() -> void:
		if is_instance_valid(host) and is_instance_valid(pill) and "corner_note_h" in host:
			host.set("corner_note_h", maxf(pill.size.y, pill.get_combined_minimum_size().y) + inset * 2.0)
	sync_note.call()
	pill.resized.connect(sync_note)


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
		_bench_rows[i] = row_wrap
		# issue 4000: the row its cone names (or the pointer) lights wears the kit's steel brackets, never a ring (R570)
		row_wrap.draw.connect(func():
			if not row_wrap.has_focus() and row_wrap.get_meta("lit", false):
				T3.draw_brackets(row_wrap, Rect2(Vector2.ZERO, row_wrap.size), T3.colour(&"edge_lit"), k, 10.0))
		_wire_inspection(row_wrap, _show_weapon_hover.bind(row_wrap, info, i), _point_at_weapon.bind(row_wrap, i))

		var hrow := _row(10)
		hrow.mouse_filter = MOUSE_FILTER_IGNORE
		row_wrap.add_child(hrow)

		var arc_rect := TextureRect.new()
		arc_rect.texture = sy_theme.arc_icon(info["arc"])
		arc_rect.flip_h = true   # the yard's arc art is painted bow left, port down: half a turn puts it bow right, port up,
		arc_rect.flip_v = true   # as the bench draws the same cones (issue 4299)
		arc_rect.custom_minimum_size = Vector2.ONE * px(32)
		arc_rect.size_flags_vertical = SIZE_SHRINK_CENTER
		arc_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		arc_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		arc_rect.mouse_filter = MOUSE_FILTER_IGNORE
		hrow.add_child(arc_rect)
		var role := TextureRect.new()   # what the gun is for: volley, shield or armour pierce, reload, point defence
		role.name = "GunRole"
		role.texture = sy_theme.badge_icon(info["badge_kind"])
		role.custom_minimum_size = Vector2.ONE * px(20)
		role.size_flags_vertical = SIZE_SHRINK_CENTER
		role.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		role.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		role.mouse_filter = MOUSE_FILTER_IGNORE
		hrow.add_child(role)

		var text_col := _column(2)
		text_col.size_flags_horizontal = SIZE_EXPAND_FILL
		text_col.mouse_filter = MOUSE_FILTER_IGNORE
		hrow.add_child(text_col)

		var title_lbl := Kit.label(str(info["name"]), 17, k, SYTheme.TEXT, Kit.medium_font(), true, 100.0)
		title_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
		var name_row := _row(8)
		name_row.mouse_filter = MOUSE_FILTER_IGNORE
		name_row.add_child(title_lbl)
		var arc_word := _line(str(info["arc_label"]), SYTheme.TEXT2)
		arc_word.name = "GunArc"
		name_row.add_child(arc_word)
		text_col.add_child(name_row)

		var line := _row_line(info)
		row_wrap.set_meta("row_line", line)
		var stats := HFlowContainer.new()
		stats.name = "GunStats"
		stats.mouse_filter = MOUSE_FILTER_IGNORE
		stats.add_theme_constant_override("h_separation", px(10))
		text_col.add_child(stats)
		_fill_gun_stats(stats, line)
		_row_stat_labels[i] = {"stats": stats, "rest": line}
		# Issue 4030: the lit row's corner bracket keeps clear of the row's last figure.
		var edge := Control.new()
		edge.custom_minimum_size.x = px(14)
		edge.mouse_filter = MOUSE_FILTER_IGNORE
		hrow.add_child(edge)
		var rule: Control = _divider() if i < weapons.size() - 1 else null
		_row_layouts.append({
			"wrap": row_wrap, "hrow": hrow, "arc": arc_rect, "text_col": text_col,
			"title": title_lbl, "detail": stats, "edge": edge, "rule": rule, "arc_word": arc_word,
		})

		parent.add_child(row_wrap)
		if rule != null: parent.add_child(rule)


# Issue 4030: an armament row reads three figures ("35 dmg · Range 5 · 72% hit"), then a plain tag only for what sets
# the gun apart. The nominal range, falloff and exact pierce figures stay in the row's hover (weapon_summary tooltip).
# Issue 4030 R3 (Option 2B): no "Pierces shields" or "Pierces armor" words; the row's pierce icon shows it and its hover
# names it (weapon_summary: "Shield pierce", "Armor pierce", "Ion").
# Issue 4439: the row shows each figure in its own column (_fill_gun_stats), so guns compare down the list.
func _row_line(info: Dictionary) -> String:
	var parts := PackedStringArray(["%s dmg" % C.numstr(snappedf(float(info["volley"]), 0.1)), "Range %d" % int(info["max_range"]),
		"%d%% hit" % int(info["best_hit"])])
	if float(info["vs_sq"]) > 1.0:
		parts.append("Anti-wing")
	if int(info["reload"]) > 0:
		parts.append("Reload %d" % int(info["reload"]))
	return " · ".join(parts)


# One cell per part of a row line. Against another line, only the figures that moved are tinted: gain, loss, or a new tag.
func _fill_gun_stats(host: Container, line: String, was := "") -> void:
	_clear(host)
	var old := was.split(" · ", false)
	var parts := line.split(" · ")
	for i in parts.size():
		var ink := SYTheme.TEXT if i < 3 else SYTheme.TEXT2
		if was != "" and not parts[i] in old:
			var step := _first_number(parts[i]) - (_first_number(old[i]) if i < old.size() else _first_number(parts[i]))
			if parts[i].begins_with("Reload"): step = -step
			ink = SYTheme.TEXT if is_zero_approx(step) else (GS.VERD if step > 0.0 else SYTheme.HULL_LOW_BENCH)
		var cell := _line(parts[i], ink)
		host.add_child(cell)
	_seat_gun_stats(host)


# The figures' columns. On one line they line up on their right; under a name the first starts where the name does, and a
# console with no room for columns (Larger, _tight) lets each figure keep its own width.
func _seat_gun_stats(host: Container) -> void:
	var one_line := host.custom_minimum_size.x > 0.0
	for i in host.get_child_count():
		var cell: Label = host.get_child(i)
		cell.custom_minimum_size.x = px(GUN_CELLS[mini(i, 3)]) if one_line or not _tight() else 0.0
		cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if i < 3 and (one_line or i > 0) else HORIZONTAL_ALIGNMENT_LEFT


func _tight() -> bool:
	return _available < 1600.0


static func _first_number(words: String) -> float:
	for word in words.split(" "):
		if word.to_float() > 0.0: return word.to_float()
	return 0.0


func _populate_full_specs(specs: VBoxContainer, t: Dictionary) -> void:
	specs.add_child(_divider())
	Manifest.append_specs(specs, C, selected, k, _narrow_specs)
	# A gun's drawn hover has no words for its chance to crit (issue 4801), so it ends the line of the gun's name here, with every bonus the ship has.
	var names := specs.get_children().filter(func(label): return label.get_meta("text_role", "") == "weapon")
	for i in names.size():
		var crit: int = _bench_rows[i].get_meta("weapon_summary", {}).get("crit", 0)
		if crit > 0:
			var line := _row(8)
			names[i].replace_by(line)
			names[i].size_flags_horizontal = SIZE_EXPAND_FILL
			line.add_child(names[i])
			line.add_child(_line("crit %d%%" % crit, SYTheme.TEXT2))
	var is_ch: bool = bool(C._is_chorus())
	specs.add_child(_section("Fitted grafts" if is_ch else "Fitted refits"))
	var mods: Array = selected["mods"]
	if mods.is_empty():
		specs.add_child(_word("None fitted", SYTheme.TEXT2))
	for mod in mods:
		specs.add_child(Kit.role_label(T3.title_case(C.modName(mod)), "Full specs", "refit", k, SYTheme.TEXT))
		Kit.append_text(specs, str(C.MODULES[mod]["d"]), "Full specs", "refit_d", k)
	specs.add_child(_word("%d of %d slots used" % [mods.size(), int(C.z0(t.get("slots")))], SYTheme.TEXT2))
	var wing_line: String = C.wingHonors(selected)
	if not wing_line.is_empty():
		specs.add_child(_section("Wing honors"))
		Kit.append_text(specs, wing_line, "Full specs", "refit_d", k)


func _mount_orders(lower: Control, on: bool) -> void:
	_rail_host.visible = on
	if not on: _seat_toasts()
	var host: Control = _rail_host if on else lower
	if _action_well and _action_well.get_parent() == host: return
	_reparent(_full_specs_btn, _name_row)
	_full_specs_btn.custom_minimum_size.x = px(110) if on else 0
	_full_specs_btn.size_flags_vertical = SIZE_SHRINK_CENTER if on else SIZE_FILL
	if _action_well:
		if (_sale_flags & 4) != 0: _clear_sale_preview(true)
		for id in _preview_buttons.keys():
			if is_instance_valid(_preview_buttons[id]) and _action_well.is_ancestor_of(_preview_buttons[id]):
				_preview_buttons.erase(id)
		_action_well.get_parent().remove_child(_action_well)
		_action_well.queue_free()
	_action_well = _panel(sy_theme.well_box(k, 10.0, 8.0))
	_action_well.name = "ActionWell"
	_action_well.visible = _active_tab == "drydock"
	_action_well.size_flags_vertical = SIZE_EXPAND_FILL
	host.add_child(_action_well)
	var rail: BoxContainer = _row(8) if on else _column(6)
	rail.name = "ActionRail"
	rail.size_flags_vertical = SIZE_EXPAND_FILL
	_action_well.add_child(rail)
	if not on:
		rail.custom_minimum_size.x = px(182 if not (_compact or _narrow_specs) else 164)
		var title := Kit.label("SHIP ORDERS", 22, k, SYTheme.TEXT, Kit.head_font(), false)
		title.name = "ActionRailTitle"
		rail.add_child(title)
		rail.add_child(_divider())
		var orders := _column(6)
		orders.size_flags_vertical = SIZE_EXPAND_FILL
		rail.add_child(orders)
		rail = orders
	_build_actions(rail)


func _build_actions(action_col: BoxContainer) -> void:
	var uid: String = selected["uid"]
	var repairs: Array = C.preview_op("repair", uid)
	var mark: Dictionary = ui._preview_row(C.preview_op("upgradeMk", uid), "mark")
	var mark_price: String = _price(mark)
	var is_ch: bool = bool(C._is_chorus())
	var plating := "Carapace" if is_ch else "Hull"
	var mark_label: String = "%s to Mk %s\n%s" % [plating, C.roman(mark["new"]), mark_price] if mark["old"] < 3 else "Max %s Mark" % plating

	var repair_label: String = _repair_words(repairs)
	var b := _campaign_button(repair_label, "repair", uid)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	var hull: Dictionary = ui._preview_row(repairs, "hull")
	if _plan_on and hull.cost > 0:
		var gain: String = " +" + C.hull_text(hull.delta) if hull.delta > 0 else ""
		b.text = "%s%s\n%s" % ["Regrow" if is_ch else "Repair", gain, _price(hull)]
	var item := _with_reason(action_col, b, str(repairs[0]["disabled_reason"]), repair_label not in ["Fully repaired", "Fully regrown"])
	if _plan_on:
		var full: float = ui._preview_row(repairs, "max_hull").old
		var bar := T3.smooth_gauge(k, hull.old / full, hull.new / full, 10)
		if hull.delta > 0:
			bar.draw.connect(func():
				var inset := Vector2.ONE * maxi(1, px(2))
				var room := bar.size - 2.0 * inset
				var start := inset + Vector2(room.x * hull.old / full, 0)
				T3.draw_fill(bar, Rect2(start, Vector2(room.x * hull.delta / full, room.y)),
					T3.colour(&"progress").lerp(T3.colour(&"text"), 0.45), k))
		item.add_child(bar)
	_wire_preview(b, "repair", uid, -1, "Regrow" if is_ch else "Repair", item)

	b = _campaign_button(mark_label, "upgradeMk", uid)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	if mark["old"] < 3:
		var derived: Dictionary = C.derive(selected)
		var has_shields: bool = float(derived.get("shMax", 0.0)) > 0.0
		var defense_words := "carapace" if is_ch else ("hull and shields" if has_shields else "hull")
		b.tooltip_text = "Upgrade %s to Mk %s (+20%% %s, +20%% weapon damage) for %s" % ["bio-ship carapace" if is_ch else "ship hull", C.roman(mark["new"]),
			defense_words, mark_price]
		var won: Array = C.mk_traits({"tpl": selected["tpl"], "mk": mark["new"]})
		if not won.is_empty(): b.tooltip_text += "\n" + ui._wrap_words("Unlocks %s: %s" % [won.back()["n"], won.back()["d"]])
	item = _with_reason(action_col, b, str(mark["disabled_reason"]))
	if _plan_on:
		var ranks := _row(3)
		ranks.name = "MarkChevrons"
		ranks.alignment = BoxContainer.ALIGNMENT_CENTER
		for level in range(1, 4):
			var chevron := TextureRect.new()
			chevron.texture = Icons.glyph("expand", true)
			chevron.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			chevron.custom_minimum_size = Vector2.ONE * px(18)
			chevron.mouse_filter = MOUSE_FILTER_IGNORE
			chevron.modulate = T3.colour(&"text" if level <= mark.old else (&"act" if level == mark.new else &"edge"))
			ranks.add_child(chevron)
		item.add_child(ranks)
	_wire_preview(b, "upgradeMk", uid, -1, plating + " to Mk " + C.roman(mark["new"]), item)

	var fit: Array = []
	for i in C.RUN["inventory"].size():
		if C.preview_op("refit", uid, i)[0]["disabled_reason"].is_empty():
			fit.append(i)
	var refit_reason := "The hold is empty." if C.RUN["inventory"].is_empty() else (("No compatible graft." if is_ch else "No compatible refit.") if fit.is_empty() else "")
	b = _order_button("Fit graft" if is_ch else "Fit refit", func():   # issue 4054 B3: sentence case orders
		if not fit.is_empty() and is_instance_valid(_offers): _offers.show_hold(fit[0]))
	b.disabled = not refit_reason.is_empty()
	item = _with_reason(action_col, b, refit_reason, _plan_on or not C.RUN["inventory"].is_empty())
	if _plan_on: item.size_flags_stretch_ratio = 0.9
	if fit.size() == 1:
		_wire_preview(b, "refit", uid, fit[0], ("Graft " if is_ch else "Fit ") + T3.title_case(C.modName(C.RUN["inventory"][fit[0]])), item)

	# Issue 4158: any ship can take the flag. The order stays in place on the flagship itself, muted, so nothing moves.
	var is_flag: bool = C.RUN.get("flagUid") == uid
	b = _campaign_button("Make flagship" if not is_flag else ("Keep as flagship" if C.jt(C.RUN.get("flagFallback")) else "Flagship"), "setFlagship", uid)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.tooltip_text = _flag_tip(is_flag)
	if _plan_on:
		b.icon = Icons.glyph("war_banner")
		b.expand_icon = true
		b.add_theme_constant_override("icon_max_width", px(26))
	_with_reason(action_col, b, "")

	if _plan_on:
		var divider := _stat_divider()
		divider.size_flags_vertical = SIZE_FILL
		action_col.add_child(divider)
	else:
		_reparent(_full_specs_btn, action_col)
		var gap := Control.new()
		gap.custom_minimum_size.y = px(12)
		gap.size_flags_vertical = SIZE_EXPAND_FILL
		gap.mouse_filter = MOUSE_FILTER_IGNORE
		action_col.add_child(gap)
		action_col.add_child(_divider())
	var cash := _price({"cost": C.sellValue(selected), "currency": C.hullKey()})
	b = _campaign_button(("Reabsorb\n+" if is_ch else "Decommission\n+") + cash, "sellShip", uid)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.tooltip_text = ui.sale_words(selected, C.sellValue(selected), C.hullWord())
	var how := "Hold to reabsorb." if is_ch else "Hold to decommission."
	if _plan_on:
		how = "Hold to reabsorb." if is_ch else "Hold to scrap."
		b.text = how.trim_suffix(".") + "\n+" + cash
	var apart := _with_reason(action_col, b, ("Keep at least one bio-ship." if is_ch else "Keep at least one ship.") if b.disabled else how, b.disabled)
	apart.name = "ApartRow"
	if _plan_on: apart.size_flags_stretch_ratio = 1.2
	_sale_btn = b; _sale_flags = 0; b.set_meta("sale_base_tip", b.tooltip_text)
	if not b.disabled:
		b.mouse_entered.connect(_on_sale_signal.bind(uid, 1, true)); b.mouse_exited.connect(_on_sale_signal.bind(uid, 1, false))
		b.focus_entered.connect(_on_sale_signal.bind(uid, 2, true)); b.focus_exited.connect(_on_sale_signal.bind(uid, 2, false))
		b.visibility_changed.connect(_on_campaign_changed)


# The flagship carries the run's aspect (rules/derive.gd), so the order says what moves with the flag.
func _flag_tip(is_flag: bool) -> String:
	var aspect: Dictionary = C.ASPECTS.get(C.RUN.get("aspect"), {})
	var carries := "" if aspect.is_empty() else "\n%s: %s" % [aspect["n"], aspect["d"]]
	if is_flag:
		return "%s is the flagship.%s" % [selected["name"], carries]
	return "%s takes the flag%s.%s" % [selected["name"], "" if aspect.is_empty() else " and its aspect", carries]


func _build_broker() -> void:
	var is_ch: bool = bool(C._is_chorus())
	# Hull Broker tab contents: Hulls for sale, Captured hulls, Recovered cores
	# issue 4000: C Compare. An offer compares against the selected owned ship (the default) or stands alone.
	var cmp := _row(10)
	cmp.name = "CompareRow"
	_compare_pill = Button.new()
	_compare_pill.name = "CompareToggle"
	_compare_pill.pressed.connect(toggle_compare)
	_compare_pill.set_meta("toggle", true)
	cmp.add_child(_compare_pill)
	# Two ship names can take two lines: the room is kept, so naming the inspected offer never moves the list.
	_compare_words = _word("", SYTheme.TEXT2)
	_compare_words.size_flags_horizontal = SIZE_EXPAND_FILL
	_compare_words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_compare_words.custom_minimum_size.y = ceilf(Kit.body_font().get_height(px(17)) * 2.0) + _compare_words.get_theme_constant("line_spacing")
	_compare_words.resized.connect(_fit_compare_words)   # it is first written before it has a width
	cmp.add_child(_compare_words)
	_broker_box.add_child(cmp)
	_hull_offers = _section(("Bio-ships to grow (%d)" if is_ch else "Hulls in stock (%d)") % stock["hulls"].size())
	_broker_box.add_child(_hull_offers)
	for h: String in stock["hulls"]:
		_hull_for_sale(h, false, _hull_offers)
	var captured := _captured()
	if not captured.is_empty():
		# R177: the helper sentence moved to this heading's hover and each captured offer's Buy hover
		var head := _tipped(_section("Captured hulls (%d)" % captured.size()), CAPTURED_WORDS)
		_broker_box.add_child(head)
		for h: String in captured:
			_hull_for_sale(h, true, head)
	var cores: Array = C.or_(C.RUN.get("cores"), [])
	if not cores.is_empty():
		var head := _tipped(_section("Recovered mind-stamps (%d)" % cores.size()), CORE_WORDS)
		_broker_box.add_child(head)
		for i in cores.size():
			var card := _hull_card(C.incoming_ship(cores[i]), "core:" + str(i), head, float(C.coreCost(cores[i])), "credits")
			var b := _campaign_button("Rebuild %s cr" % C.numstr(C.coreCost(cores[i])), "restoreCore", i, cores[i])
			b.tooltip_text = "Rebuild for %s cr\n%s" % [C.numstr(C.coreCost(cores[i])), CORE_WORDS]
			_with_reason(card.foot, b, _core_block(cores[i]))
			_wire_offer(card, b, "restoreCore", cores[i], i)
	_broker_box.add_child(FactionCatalog.build(C, stock["hulls"] + captured, k, state))


# Puts a wide offer row in a list, with the kit's divider between it and the row above. Its orders share the heading's
# reasons, so one reason prints once for the whole group (_with_reason).
func _add_offer(list: VBoxContainer, card: ShipOfferCard, head: Control) -> void:
	if list.get_child(-1) != head:
		list.add_child(_divider())
	list.add_child(card)
	card.foot.set_meta("yard_group", head)


# What an offer costs, as framed figures under its name: the command points it takes and its price (issue 4597). The meter
# in the head and the bench still show what the purchase changes.
func _cost_pills(card: ShipOfferCard, points: float, cost: float, currency: String, at := 0) -> void:
	var pad := MarginContainer.new()
	pad.name = "OfferCosts"
	pad.mouse_filter = MOUSE_FILTER_IGNORE
	pad.add_theme_constant_override("margin_top", px(4))
	pad.add_theme_constant_override("margin_bottom", px(4))
	var row := HFlowContainer.new()
	row.mouse_filter = MOUSE_FILTER_IGNORE
	pad.add_child(row)
	row.add_theme_constant_override("h_separation", px(8))
	row.add_theme_constant_override("v_separation", px(4))
	if points > 0.0:
		var used: float = C.fleetCP()
		var cap: float = C.commandCap()
		var fits := used + points <= cap
		var tip := "%s takes %s command point%s. Your fleet uses %s of %s now." % ["This bio-ship" if C._is_chorus() else "This ship",
			C.numstr(points), "" if points == 1.0 else "s", C.numstr(used), C.numstr(cap)]
		if not fits:
			tip += " It does not fit under your limit."
		var cp := T3.stat_pill(C.numstr(points), "CP", &"neutral" if fits else &"bad", "cp_slot", k, tip)
		cp.name = "CpPill"
		row.add_child(cp)
	var bio := currency == "bio"
	var funds := float(C.or_(C.RUN.get("bio" if bio else "credits"), 0))
	var unit := "biomass" if bio else "credits"
	var price := T3.stat_pill(C.numstr(cost), "biomass" if bio else "cr", &"money", "bio_cost" if bio else "credit_cost", k,
		"This costs %s %s. You have %s." % [C.numstr(cost), unit, C.numstr(funds)])
	price.name = "PricePill"
	row.add_child(price)
	card.beside.add_child(pad)
	card.beside.move_child(pad, at)


func _hull_card(ship: Dictionary, key: String, head: Control, cost: float, currency: String) -> ShipOfferCard:
	var card := ShipOfferCard.new()
	card.setup_ship(C, k, ship, sy_theme, _get_offer_portrait(ship), _available < 520.0)
	var hull: Dictionary = C.HULLS[ship["tpl"]]
	var slots := int(hull.get("slots", 0))
	card.line.text = "%s, %d %s slot%s" % [C.clsName(hull["cls"]), slots, "graft" if C._is_chorus() else "refit", "" if slots == 1 else "s"]
	_cost_pills(card, float(hull["cp"]), cost, currency)
	_add_offer(_broker_box, card, head)
	_hull_cards.append(card)
	# The facts the bench does not hold stay folded under the row: the variant's note, the ability's rule, the captain and
	# the full specs.
	if C.jt(hull.get("variant")):
		Kit.append_text(card.details, str(C.HULL_VARIANTS[hull["variant"]]["d"]), "Shipyard list", "detail", k)
	var ability: Dictionary = C.ABILITIES.get(hull.get("ab"), {})
	if not ability.is_empty():
		Kit.append_text(card.details, "%s: %s" % [ability["n"], ability["d"]], "Shipyard list", "detail", k)
	ui._hull_summary(card.details, ship, key)
	return card


func _hull_for_sale(tpl: String, captured: bool, head: Control) -> void:
	var offer := PreviewOp.plan(C, "buyHull", tpl, -1)
	var quote: Dictionary = offer["rows"][0]
	var card := _hull_card(offer["ship"], ("cap:" if captured else "yard:") + tpl, head, float(quote["cost"]), str(quote["currency"]))
	var verb := "Grow" if bool(C._is_chorus()) else "Buy"
	var b := _campaign_button("%s %s %s" % [verb, C.numstr(quote["cost"]), "biomass" if quote["currency"] == "bio" else "cr"], "buyHull", tpl)
	b.tooltip_text = "%s for %s" % [verb, _price(quote)]
	if captured:
		b.tooltip_text += "\n" + CAPTURED_WORDS
	_with_reason(card.foot, b, str(quote["disabled_reason"]))
	_wire_offer(card, b, "buyHull", tpl, -1)


# Pointing anywhere on a hull's row reads the offer on the bench; a click on it picks the offer (its order takes the focus).
func _wire_offer(card: ShipOfferCard, order: Button, action: String, tpl: String, slot: int) -> void:
	order.set_meta("offer_card", card)
	_wire_preview(order, action, tpl, slot, str(C.HULLS[tpl]["n"]), card)
	card.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed:
			order.grab_focus())


# Why a mind-stamp cannot be rebuilt now, or "" (the two tests of campaign.gd ACT_restoreCore).
func _core_block(tpl: String) -> String:
	if float(C.RUN["credits"]) < float(C.coreCost(tpl)):
		return "Not enough credits."
	return "Not enough command points." if C.fleetCP() + float(C.or_(C.HULLS[tpl].get("cp"), 1)) > C.commandCap() else ""


# What an order would do. A Rebuild reads on the bench as any hull offer does, but it is a purchase of its own: the core's
# price, always in credits, for a hull that never takes the flag (campaign.gd ACT_restoreCore).
func _order_plan(action: String, key: String, slot: int) -> Dictionary:
	var baseline := compare_baseline(action)
	if action != "restoreCore":
		return PreviewOp.plan(C, action, key, slot, baseline)
	var ship: Dictionary = C.incoming_ship(key)
	var plan := PreviewOp._blank(action, key, slot)
	plan["purse"] = "credits"
	plan["price"] = float(C.coreCost(key))
	plan["reason"] = _core_block(key)
	plan["baseline_uid"] = baseline
	plan["after_derive"] = C.derive(ship)
	PreviewOp._entry(plan, C, {}, ship, {} if baseline.is_empty() else selected)
	return PreviewOp._finish(plan)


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
	var leave := func():
		if item.get_global_rect().has_point(item.get_global_mouse_position()):
			return   # onto another part of the same item
		if not (action in HULL_OFFERS and button.has_focus()):   # a picked offer stays on the bench
			hide.call()
			_show_picked_offer()
	item.mouse_entered.connect(show)
	item.mouse_exited.connect(leave)
	button.mouse_entered.connect(show)
	button.mouse_exited.connect(leave)
	button.focus_entered.connect(func():
		if button.has_meta("offer_hex") and (not is_instance_valid(_offers) or _offers.restoring_focus): return
		show.call())
	button.focus_exited.connect(hide)
	button.set_meta("yard_preview", id)
	button.set_meta("yard_preview_args", [id, action, key, slot, label])
	_preview_buttons[id] = button
	# issue 4000: the inspected candidate wears the bright steel rim (the kit's brackets, drawn over its face). A hull offer
	# wears it round its whole row (ship_offer_card.gd).
	button.draw.connect(func():
		if button == _inspected and not button.has_meta("offer_card") and not button.has_meta("offer_hex"):
			T3.draw_brackets(button, Rect2(Vector2.ZERO, button.size).grow(-float(px(3))), T3.colour(&"edge_lit"), k, 10.0))


# Back to the offer picked in the broker, if one holds the focus, once the pointer leaves another order.
func _show_picked_offer() -> void:
	if is_instance_valid(_offers) and _offers.is_visible_in_tree():
		_offers.preview_pick()
		return
	var held := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if held != null and held.has_meta("offer_card") and held.has_meta("yard_preview_args"):
		_preview.callv(held.get_meta("yard_preview_args"))


func _preview(id: String, action: String, key: String, slot: int, label: String, force := false) -> void:
	_hide_weapon_hover()
	if selected.is_empty() or not is_instance_valid(_delta_stats) or C.modal_d != null:
		return
	if _preview_key == id and not force:
		return
	_reset_meters()
	_preview_key = id
	_preview_args = [id, action, key, slot, label]
	_sync_compare_words()
	var plan := _order_plan(action, key, slot)
	var changes: Array = plan["rows"].filter(func(r): return not is_zero_approx(float(r["delta"])))
	var incoming_compare: bool = action in HULL_OFFERS and not str(plan["baseline_uid"]).is_empty()
	var tags := PackedStringArray()
	var full := PackedStringArray()
	for row: Dictionary in changes:
		var sk := str(row["stat_key"])
		# Issue 5145: incoming hull comparisons read derived max_hull, so drop current-hp noise from the visible list.
		if incoming_compare and sk == "hull":
			continue
		full.append(_stat_name(row, plan) + " " + _change_text(row))
		if sk not in SHOWN_ELSEWHERE or (_plan_on and sk == "turns"):
			var tag_lbl := str(TAG_NAMES.get(sk, _stat_name(row, plan)))
			var delta_val := float(row["delta"])
			var sign_s := "+" if delta_val > 0.0 else "\u2212"
			tags.append("%s %s%s" % [tag_lbl, sign_s, _fmt(sk, absf(delta_val))])
	_show_delta(_tag_line(tags), "\n".join(full) if not full.is_empty() else "No stats change.")
	_delta_stats.set_meta("preview_rows", changes.duplicate(true))
	_set_inspected(_preview_buttons.get(id))
	_project(plan, action)
	var uid: String = selected["uid"]
	_pending_model += 1
	if action in HULL_OFFERS and is_inside_tree():
		if is_instance_valid(_podium):
			_podium.preview_repair()
		if is_instance_valid(_stage) and _stage.visible:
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


# The change line keeps its room but fades out when it has nothing to say, and then its hover list goes with it.
func _show_delta(words: String, list: String) -> void:
	_delta_stats.text = words
	_delta_stats.tooltip_text = list
	_delta_stats.modulate.a = 0.0 if words.is_empty() else 1.0
	_delta_stats.mouse_filter = MOUSE_FILTER_IGNORE if words.is_empty() else MOUSE_FILTER_PASS


# As many whole tags as the line holds, then how many more its hover lists. A tag is never cut.
func _tag_line(tags: PackedStringArray) -> String:
	var face := _delta_stats.get_theme_font("font")
	var room := _delta_stats.size.x if _delta_stats.size.x > 1.0 else INF   # not laid out yet
	for shown in range(tags.size(), 0, -1):
		var words := " · ".join(tags.slice(0, shown)) + (" · +%d more" % (tags.size() - shown) if shown < tags.size() else "")
		if face.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, _delta_stats.get_theme_font_size("font_size")).x <= room:
			return words
	return "" if tags.is_empty() else "%d more changes" % tags.size()


func _preview_model_after(ticket: int, ship: Dictionary) -> void:
	await get_tree().create_timer(0.18).timeout
	if ticket == _pending_model and is_inside_tree() and not is_queued_for_deletion() and C.modal_d == null:
		_show_model(ship, true)


func _clear_preview(id: String, restore := true) -> void:
	if id.is_empty() or id != _preview_key:
		return
	_preview_key = ""
	if id.begins_with("sale:"): _sale_flags = 0
	_preview_args = []
	_sync_compare_words()
	_pending_model += 1
	_show_delta("", "")
	if _delta_stats.has_meta("preview_rows"):
		_delta_stats.remove_meta("preview_rows")
	_reset_meters()
	_set_inspected(null)
	if not restore:
		_preview_tpl = ""
		return
	if not _preview_tpl.is_empty():
		_show_model(selected, false)
	elif is_instance_valid(_podium):
		_podium.preview_repair()


func _reset_meters() -> void:
	if is_instance_valid(_offers): _offers.stripes.hide()
	for meter: Control in _meters.values():
		for m in ["next", "denom", "override"]:
			if meter.has_meta(m):
				meter.remove_meta(m)
		meter.queue_redraw()
	for key in _tracks:
		_set_track(key, null, null)
	for cap_key in _tiles:
		_set_tile(cap_key, null, null)
	_reset_armament_preview()
	_reset_strip()
	_fade_damage_pill(false)
	if is_instance_valid(diagram):
		diagram.clear_proposal()


func _reset_armament_preview() -> void:
	for idx in _row_stat_labels:
		var entry: Dictionary = _row_stat_labels[idx]
		var row_wrap: Control = _row_by_weapon.get(idx)
		if is_instance_valid(row_wrap) and row_wrap.has_meta("row_line_preview"):
			row_wrap.remove_meta("row_line_preview")
			_fill_gun_stats(entry["stats"], str(entry["rest"]))
			if row_wrap is WeaponCard:
				_draw_pin(row_wrap, row_wrap.get_meta("weapon_summary", {}))
	if _arm_auto_scrolled and is_instance_valid(inspector_scroll):
		inspector_scroll.scroll_vertical = _arm_scroll_before
	_arm_auto_scrolled = false


func _project_armament_preview(after_d: Dictionary) -> void:
	var weapons: Array = after_d.get("weapons", [])
	var first_changed: Control = null
	for idx in _row_stat_labels:
		var wi := int(idx)
		if wi < 0 or wi >= weapons.size():
			continue
		var entry: Dictionary = _row_stat_labels[idx]
		if not is_instance_valid(entry["stats"]):
			continue
		var info := SYTheme.weapon_summary(C, after_d, weapons[wi], sy_theme.rules())
		var after_line := _row_line(info)
		if after_line == str(entry["rest"]):
			continue
		_fill_gun_stats(entry["stats"], after_line, str(entry["rest"]))
		var row_wrap: Control = _row_by_weapon.get(idx)
		if is_instance_valid(row_wrap):
			row_wrap.set_meta("row_line_preview", after_line)
			if row_wrap is WeaponCard:
				_draw_pin(row_wrap, info)
			if first_changed == null:
				first_changed = row_wrap
	if first_changed != null and is_instance_valid(inspector_scroll) and _active_tab != "drydock":
		if not _arm_auto_scrolled:
			_arm_scroll_before = inspector_scroll.scroll_vertical
			_arm_auto_scrolled = true
		inspector_scroll.ensure_control_visible(first_changed)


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
	_sync_bay_active()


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
	var step: String = ("" if row["delta"] > 0 else "-") + ShipOfferCard.change_text(C, stat, row["old"], row["new"]) if stat == "volley" else _fmt(stat, row["delta"])
	return "%s to %s (%s%s)" % [_fmt(stat, row["old"]), _fmt(stat, row["new"]), "+" if row["delta"] > 0 else "", step]


func _fmt(stat: String, value: float) -> String:
	if stat in ["armor", "crit", "volley"]:
		return ShipOfferCard.figure_text(C, stat, value)
	return C.numstr(snappedf(value, 0.01))


# Issue 4054 B3: the ship's repair order names what it buys and what it costs, "Repair +165 hull · 83 cr" (a part
# repair: "+18 of 20 hull"), from the same preview rows the hover reads. The fleet-wide repair keeps its sentence.
func _repair_words(rows: Array) -> String:
	var hull: Dictionary = ui._preview_row(rows, "hull")
	var max_hull: Dictionary = ui._preview_row(rows, "max_hull")
	var is_ch: bool = bool(C._is_chorus())
	var verb := "Regrow" if is_ch else "Repair"
	if hull.is_empty() or max_hull.is_empty():
		return verb
	var missing: float = float(max_hull["old"]) - float(hull["old"])
	if missing <= 0.0:
		return "Fully regrown" if is_ch else "Fully repaired"
	var points: float = float(hull["delta"])
	var shown_missing: int = maxi(1, int(C.hull_text(max_hull["old"])) - int(C.hull_text(hull["old"])))
	var part: String = C.hull_text(points) + " of " if points > 0.0 and points < missing else ""
	var purse := " biomass" if str(rows[0].get("currency", "")) == "bio" else " cr"
	return "%s +%s%d %s · %s%s" % [verb, part, shown_missing, "carapace" if is_ch else "hull", C.numstr(hull["cost"]), purse]


# A price as every yard order prints it: "83 cr", or biomass for the Chorus.
func _price(row: Dictionary) -> String:
	var purse: String = row["currency"]
	return C.numstr(row["cost"]) + (" biomass" if purse == "bio" else (" cr" if purse == "credits" else ""))


func _order_button(text: String, cb: Callable, role := "quiet") -> Button:
	var b := Button.new()
	b.text = T3.title_case(text)
	sy_theme.style_command_button(b, k, role, 17.0)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


func _campaign_button(text: String, action: String, arg = "", expected_item := "") -> Button:
	var role: String = "destructive" if action == "sellShip" else ui.cue_role(action, "quiet")
	var b := Button.new()
	b.text = text if action in PLAIN_ORDERS else T3.title_case(text)
	# Validate first so the kit plays the result of this press, even on a stale offer (issue 3703).
	if action != "sellShip":
		b.pressed.connect(_activate.bind(b, _generation, action, arg, expected_item))
	# Decommission, the one order that cannot be undone, keeps the kit's command button and carries its warning in pale
	# rust words (SYTheme.DESTRUCTIVE_TEXT, 4.5:1 or better on the gunmetal face).
	sy_theme.style_command_button(b, k, role, 17.0)
	if action == "sellShip":
		b.add_theme_color_override("font_hover_color", b.get_theme_color("font_pressed_color"))   # washed rust reads only 3.43:1
		T3.hold(b, k).filled.connect(_sell_held.bind(b, _generation, arg))
	Kit.set_text_role(b, "Shipyard list", "action", k, "hint")
	var found: Array = ui._find(C.page["acts"], action, arg)
	b.disabled = found.is_empty() or found[2] == 0
	ui.press_tag(b, action, arg)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.tooltip_text = b.text
	if action in PURCHASES:
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	if action in PAID_ORDERS:
		b.focus_entered.connect(_say_keys.bind(b, true))
		b.focus_exited.connect(_say_keys.bind(b, false))
	return b


# Enter and Space buy what the keyboard holds, not what the pointer is on, so only the picked order's hover names them:
# after its first line, before any detail or reason under it.
func _say_keys(b: Button, on: bool) -> void:
	var lines := b.tooltip_text.replace(KEYS_SAID, "").split("\n")
	if on and not b.disabled:
		var stop := "." if lines[0].ends_with(".") else ""
		lines[0] = lines[0].trim_suffix(".") + KEYS_SAID + stop
	b.tooltip_text = "\n".join(lines)
	for up in b.get_children(true):   # a hover already open still shows the old words: it closes, and the next move opens it anew
		if up is Popup:
			up.hide()


func _matches_slot(action: String, arg, expected_item: String) -> bool:
	var items: Variant
	match action:
		"restoreCore": items = C.RUN.get("cores")
		"equip": items = C.RUN.get("inventory")
		"buyMod", "buyFitMod": items = C.page["data"]["node"]["stock"].get("mods")
		_: return true
	var index := int(str(arg).get_slice(":", 0))
	if action in ["buyMod", "buyFitMod"] and C._has_num(stock.sold, index): return false
	return items is Array and index >= 0 and index < items.size() and items[index] == expected_item


# Issue 4158: a fit goes on the ship picked in the strip or nowhere. An order still bound to another ship does nothing.
func _targets_selected(action: String, arg) -> bool:
	if action == "sellConfirm": return C.RUN.fleet.size() > 1 and selected.get("uid") == arg
	if action not in ["equip", "buyFitMod"]:
		return true
	return not selected.is_empty() and str(arg).get_slice(":", 1) == str(selected["uid"])


func _sell_held(b: Button, generation: int, uid: String) -> void:
	var before: int = state["generation"]
	_activate(b, generation, "sellConfirm", uid, "")
	Kit.play(Kit.press_cue("purchase" if state["generation"] != before else "back"))


# issue 3703: a press counts only on the live page generation and the same item in its slot, so a rapid double
# click charges once and an old button never buys whatever moved into its slot.
func _activate(button: Button, generation: int, action: String, arg, expected_item: String) -> void:
	var valid: bool = not button.disabled and button.is_inside_tree() and generation == state["generation"] \
		and C.page.get("kind") == "shipyard" and C.modal_d == null and is_same(C.page, _page) \
		and _matches_slot(action, arg, expected_item) and _targets_selected(action, arg)
	if action != "sellConfirm": Kit.wire_sound(button, ui.cue_role(action, "quiet") if valid else "back")
	if not valid:
		return
	# Consume the whole build before dispatch. Campaign changes immediately, UI redraws next frame.
	if is_instance_valid(_offers) and _offers.is_ancestor_of(button):
		state["offer_focus"] = _offer_pick
		if action == "buyMod": state["offer_scroll"] = _offers.scroll.scroll_vertical
	state["generation"] += 1
	var count: int = C.RUN["fleet"].size()
	ui._campaign_action(action, arg)
	if action == "buyHull" and C.RUN["fleet"].size() > count:
		state["uid"] = C.RUN["fleet"].back()["uid"]


static func dev_codes() -> bool:
	return "--dev" in OS.get_cmdline_user_args()


# The rail puts each reason under its order. Elsewhere repeated reasons in a group stay on hover.
# show_line false keeps it on hover only, for a button whose own words already say it (issue 3225 item 6).
func _with_reason(parent: Container, button: Button, reason: String, show_line := true) -> VBoxContainer:
	# Disabled buttons get pointer input but never emit the kit's pressed signal.
	if button.disabled:
		T3.wire_refuse(button)
	var item := _column(1)
	var rail := parent is HBoxContainer and parent.name == "ActionRail"
	if rail:
		button.custom_minimum_size.y = px(56)
		item.add_child(button)
	elif parent is HFlowContainer or parent is HBoxContainer:
		item.custom_minimum_size.x = minf(px(310), Kit.medium_font().get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(44))
		item.size_flags_horizontal = SIZE_FILL
	else:
		item.size_flags_horizontal = SIZE_EXPAND_FILL
	if not reason.is_empty():
		var said: Dictionary = _said_in(parent)
		if show_line and (rail or not said.has(reason)):
			var why := Kit.role_label(reason, "Shipyard list", "hint", k, SYTheme.TEXT2)
			if reason in FUNDS_SHORT:
				_warn_prefix(why)   # issue 4000: shape plus colour, never the warm-red ink alone (GS.BLOOD retired here)
			if rail:
				# Give a wrapping reason room before the row's first sort, even on a same-frame ship pick.
				why.size.x = px(120)
				why.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			elif parent is HFlowContainer or parent is HBoxContainer:
				item.custom_minimum_size.x = minf(px(310), maxf(item.custom_minimum_size.x, Kit.body_font().get_string_size(reason, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(4)))
			item.add_child(why)
			said[reason] = true
		var base_tip := button.tooltip_text if not button.tooltip_text.is_empty() else button.text
		button.tooltip_text = base_tip + "\n" + reason
	if not rail: item.add_child(button)
	parent.add_child(item)
	return item


func _said_in(parent: Container) -> Dictionary:
	if parent.has_meta("yard_group"):
		return _said_under(parent.get_meta("yard_group"))
	var group: Node = parent
	for i in range(parent.get_child_count() - 1, -1, -1):
		if parent.get_child(i).has_meta("yard_section"):
			group = parent.get_child(i)
			break
	return _said_under(group)


func _said_under(group: Node) -> Dictionary:
	if not group.has_meta("yard_said"):
		group.set_meta("yard_said", {})
	return group.get_meta("yard_said")


func _go_to(target: Control, scroll: ScrollContainer = market_scroll) -> void:
	if not is_instance_valid(target):
		return
	scroll.ensure_control_visible(target)
	var outer := _narrow_scroll if _compact else _insp_outer_scroll
	if is_instance_valid(outer) and outer.is_ancestor_of(scroll): outer.ensure_control_visible(scroll)


func _build_hover_card() -> void:
	_hover_card = PanelContainer.new()
	_hover_card.name = "RowHoverCard"
	_hover_card.top_level = true
	_hover_card.z_index = 40
	_hover_card.mouse_filter = MOUSE_FILTER_IGNORE
	_hover_card.add_theme_stylebox_override("panel", sy_theme.tooltip_box(k, 14.0, 10.0))
	var stack := VBoxContainer.new()
	stack.mouse_filter = MOUSE_FILTER_IGNORE
	stack.add_theme_constant_override("separation", px(4))
	_hover_card.add_child(stack)
	_hover_crew = _row(12)
	_hover_crew.mouse_filter = MOUSE_FILTER_IGNORE
	_hover_crew.hide()
	stack.add_child(_hover_crew)
	_hover_head = Label.new()
	_hover_head.name = "HoverHead"
	_hover_head.mouse_filter = MOUSE_FILTER_IGNORE
	_hover_head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hover_head.add_theme_font_override("font", Kit.medium_font())
	_hover_head.add_theme_font_size_override("font_size", px(17))
	_hover_head.add_theme_color_override("font_color", SYTheme.TEXT)
	stack.add_child(_hover_head)
	_hover_label = Label.new()
	_hover_label.mouse_filter = MOUSE_FILTER_IGNORE
	_hover_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hover_label.add_theme_font_override("font", Kit.body_font())
	_hover_label.add_theme_font_size_override("font_size", px(17))
	_hover_label.add_theme_color_override("font_color", SYTheme.TEXT2)
	stack.add_child(_hover_label)
	_hover_gun = WeaponCard.new()
	_hover_gun.draw.connect(func():
		if _hover_row is WeaponCard and _hover_row.has_focus():
			_hover_gun.draw_style_box(GS.focus_ring(k), Rect2(Vector2.ZERO, _hover_gun.size)))
	_hover_gun.hide()
	stack.add_child(_hover_gun)
	_hover_card.hide()
	add_child(_hover_card)


# The shared card shows a gun with its own margins, a stat, or the captain and crew.
func _show_gun(gun: Dictionary) -> void:
	_hover_crew.visible = _hover_row == _ship_name_lbl
	_hover_gun.spec = gun
	_hover_gun.visible = not gun.is_empty()
	_hover_head.visible = gun.is_empty()
	_hover_label.visible = gun.is_empty() and not _hover_label.text.is_empty()
	var box := sy_theme.tooltip_box(k, 14.0, 10.0)
	if _hover_gun.visible:
		box.set_content_margin_all(0.0)
	_hover_card.add_theme_stylebox_override("panel", box)
	_hover_width_limit = -1.0


func _show_captain() -> void:
	if not _plan_on or C.modal_d != null: return
	_hover_row = _ship_name_lbl
	_hover_weapon_idx = -1
	_hover_place_below = true
	var details: PackedStringArray = _cap_face_ctrl.get_parent().tooltip_text.split("\n")
	_hover_head.text = details[0]
	_hover_label.text = "\n".join(details.slice(1))
	for key in ["TURNS", "COMMAND"]:
		_hover_label.text += "\n" + _tiles[key].tile.get_meta("tile_tip", "")
	_show_gun({})
	_position_hover_card()
	_hover_card.show()
	set_process(true)


func _hover_card_rect() -> Rect2:
	return _hover_card.get_global_rect() if is_instance_valid(_hover_card) and _hover_card.visible else Rect2()


# The keys are on a button whose whole rule stands beside it (RewardCard.for_keys). That rule leaves when a card of the
# yard's own opens, so a pointer on a row swaps one for the other instead of leaving the wrong one up for the wait.
func _rule_open() -> bool:
	return find_children("RewardFull*", "PanelContainer", true, false).any(func(rule): return rule.is_processing())


# Tab exposes the same details as pointing. The inspector already scrolls to its focused child.
# Issue 4663: `point` runs as the pointer arrives (a gun row lights its cone); `reveal` opens the card on the group's clock.
func _wire_inspection(row: Control, reveal: Callable, point := Callable()) -> void:
	row.focus_mode = FOCUS_ALL
	var ring := GS.focus_ring(k)
	row.draw.connect(func():
		if row.has_focus(): row.draw_style_box(ring, Rect2(Vector2.ZERO, row.size)))
	row.focus_entered.connect(row.queue_redraw)
	row.focus_exited.connect(row.queue_redraw)
	if _tips == null:
		_tips = T3.tooltip_group(self, _hover_card_rect, k)
		_tips.at_once = _rule_open
	_tips.add(row, reveal, _hide_weapon_hover.bind(row), point, Callable(), true)


# The row and its cone on the diagram light together, before any card.
func _point_at_weapon(row: Control, weapon_idx: int) -> void:
	if C.modal_d != null:
		return
	_hover_row = row
	_hover_weapon_idx = weapon_idx
	_hover_place_below = false
	_light_row(weapon_idx)
	if is_instance_valid(diagram):
		diagram.set_highlight_weapon(weapon_idx)


func _show_weapon_hover(row: Control, info: Dictionary, weapon_idx: int) -> void:
	if not is_instance_valid(_hover_card) or not is_instance_valid(_hover_label) or C.modal_d != null:
		return
	_point_at_weapon(row, weapon_idx)
	if row is WeaponCard: info = row.get_meta("shown", info)
	var tip_text := str(info.get("tooltip", ""))
	if tip_text.is_empty():
		_hover_card.hide()
		return
	# Issue 4054 B3: the first two lines (name, then the key stats) read first, in the medium face; the rest is detail.
	var tip_lines := tip_text.split("\n")
	var head_n := mini(2, tip_lines.size())
	_hover_head.text = "\n".join(tip_lines.slice(0, head_n))
	_hover_label.text = "\n".join(tip_lines.slice(head_n))
	_show_gun(info.merged({"arc_art": sy_theme.arc_icon(info["arc"])}))
	# Keep the original hit area and focus. Only the expanded card paints this gun.
	if row is WeaponCard: row.self_modulate.a = 0.0
	_position_hover_card()
	_hover_card.show()
	set_process(true)


# Issue 4054 B3: a stat tile's hover, in the same card as a weapon row's, but strictly below the stat row so TURNS never
# covers ARMOR or the captain portrait. The tile keeps tooltip_text for checks and captures; StatTileBox shows no popup.
func _show_tile_hover(tile: Control, caption: String) -> void:
	if not is_instance_valid(_hover_card) or not is_instance_valid(_hover_label) or C.modal_d != null:
		return
	var tip := str((tile.get_meta("tile_tip") if tile.has_meta("tile_tip") else ""))
	if tip.is_empty():
		return
	var val_lbl = _tiles.get(caption, {}).get("value")
	var val_txt: String = val_lbl.text if val_lbl is Label and is_instance_valid(val_lbl) else ""
	_hover_row = tile
	_hover_weapon_idx = -1
	_hover_place_below = true
	_light_row(-1)
	if is_instance_valid(diagram):
		diagram.set_highlight_weapon(-1)
	if is_instance_valid(_hover_head):
		_hover_head.text = "%s: %s" % [caption, val_txt]
		_hover_label.text = tip
	else:
		_hover_label.text = "%s: %s\n%s" % [caption, val_txt, tip]
	_show_gun({})
	_position_hover_card()
	_hover_card.show()
	set_process(true)


func _hide_weapon_hover(row: Control = null) -> void:
	if row != null and row != _hover_row:
		return
	if is_instance_valid(_hover_row) and _hover_row is WeaponCard: _hover_row.self_modulate.a = 1.0
	_hover_row = null
	_hover_weapon_idx = -1
	_hover_place_below = false
	if is_instance_valid(_hover_card):
		_hover_card.hide()
	_light_row(-1)
	if is_instance_valid(diagram):
		diagram.set_highlight_weapon(-1)
	set_process(false)
	if row == null and is_instance_valid(_tips):   # the yard changed under the pointer: the group lets go too
		_tips.dismiss()


func _process(_delta: float) -> void:
	if not is_instance_valid(_hover_row) or not _hover_row.is_visible_in_tree() or C.modal_d != null:
		_hide_weapon_hover()
		return
	_position_hover_card()


func _measure_hover_card(width_limit: float) -> void:
	_hover_width_limit = width_limit
	if _hover_gun.visible:   # a drawn gun knows its size before anything is laid out
		_hover_gun.setup(_hover_gun.spec, k, width_limit, true)
		_hover_measured_size = _hover_gun.art.size
		return
	var sb := _hover_card.get_theme_stylebox("panel")
	var pad := sb.get_minimum_size() if sb != null else Vector2(28.0, 20.0)
	var nat_w := 0.0
	var parts: Array = [_hover_head, _hover_label] if is_instance_valid(_hover_head) else [_hover_label]
	for lbl: Label in parts:
		var font := lbl.get_theme_font("font")
		var fs := lbl.get_theme_font_size("font_size")
		for line in lbl.text.split("\n"):
			nat_w = maxf(nat_w, ceilf(font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x))
	var card_w := minf(nat_w + pad.x + 2.0, width_limit)
	if _hover_crew.visible: card_w = width_limit
	var text_w := maxf(float(px(160)), card_w - pad.x)
	var wrap_flags := TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	var text_h := 0.0
	var shown := 0
	for lbl: Label in parts:
		if lbl.text.is_empty():
			continue
		var font := lbl.get_theme_font("font")
		var fs := lbl.get_theme_font_size("font_size")
		var h := ceilf(font.get_multiline_string_size(lbl.text, HORIZONTAL_ALIGNMENT_LEFT, text_w, fs, -1, wrap_flags).y)
		var line_sp := lbl.get_theme_constant("line_spacing")
		var line_count := maxi(1, roundi(h / maxf(1.0, font.get_height(fs))))
		text_h += h + float(maxi(0, line_count - 1) * line_sp)
		lbl.custom_minimum_size = Vector2(text_w, 0.0)
		# A wrapping label counts its lines by the width it has, and the card keeps the old count until it is told. Without
		# this the first card of a new yard opens thousands of px tall for one frame.
		lbl.size = Vector2(text_w, 0.0)
		lbl.update_minimum_size()
		shown += 1
	text_h += float(maxi(0, shown - 1) * px(4))
	var card_h := ceilf(text_h + pad.y + 4.0)
	if _hover_crew.visible: card_h += _hover_crew.get_combined_minimum_size().y + px(4)
	_hover_measured_size = Vector2(card_w, card_h)


func _position_hover_card() -> void:
	if not is_instance_valid(_hover_card) or not is_instance_valid(_hover_row):
		return
	var bounds := get_viewport_rect().grow(-float(px(12)))
	var gap := float(px(14))
	var max_card_w := minf(float(px(400)), maxf(float(px(240)), bounds.size.x * 0.42))
	var insp_rect := _inspector_panel.get_global_rect() if is_instance_valid(_inspector_panel) else Rect2()
	if _hover_place_below:
		# Issue 4054 B3: centred under the hovered tile, its top below the whole stat row (the tile's parent), so the
		# card never covers a neighbouring tile's figure or the captain portrait beside the row.
		var tile_rect := _hover_row.get_global_rect()
		var parent_ctrl := _hover_row.get_parent() as Control
		var row_bottom := maxf(tile_rect.end.y, parent_ctrl.get_global_rect().end.y) if parent_ctrl != null else tile_rect.end.y
		var below_limit := minf(max_card_w, bounds.size.x)
		if below_limit != _hover_width_limit:
			_measure_hover_card(below_limit)
		if _hover_card.size != _hover_measured_size:
			_hover_card.size = _hover_measured_size
		var below := Vector2(
			clampf(tile_rect.get_center().x - _hover_measured_size.x * 0.5, bounds.position.x, maxf(bounds.position.x, bounds.end.x - _hover_measured_size.x)),
			clampf(row_bottom + float(px(6)), bounds.position.y, maxf(bounds.position.y, bounds.end.y - _hover_measured_size.y)))
		_hover_card.global_position = below.round()
		return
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
	if _hover_row is WeaponCard:
		pos = _over_pin(_hover_measured_size)
	elif place_left:
		# Anchor cleanly beside the Inspector Console over the open right bay edge (never overlaps rows, buttons, or diagram).
		pos.x = insp_rect.position.x - card_w - gap
		var max_y := bounds.end.y - card_h
		var dock_node: Control = _fleet_dock if is_instance_valid(_fleet_dock) and _fleet_dock.is_visible_in_tree() else _fleet_scroll
		if is_instance_valid(dock_node) and dock_node.is_visible_in_tree():
			var fleet_rect := dock_node.get_global_rect()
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


# A track's bar on the kit's grammar: the authored groove and fill at rest. A preview never tints by colour alone: a gain
# lights its new reach ember (T3.draw_fill) to an ivory endpoint pin; a loss hatches what goes (T3.draw_forecast) to the
# pin. meaning names the hatch colour (hull, shield, or steel for volley and speed).
func _meter(value: float, full: float, tint: Color, height: float, meaning: StringName = &"hull") -> Control:
	var bar := Control.new()
	bar.mouse_filter = MOUSE_FILTER_IGNORE
	bar.custom_minimum_size.y = px(height)
	var track_sb := sy_theme.bar_track_box(k)
	var fill_sb := sy_theme.bar_fill_box(tint)
	var base_sb := sy_theme.bar_fill_box(SYTheme.HULL_BONE) if meaning == &"hull" and tint != SYTheme.HULL_BONE else fill_sb
	bar.set_meta("authored_meter", true)
	bar.set_meta("meaning", meaning)
	bar.draw.connect(func():
		var denom := maxf(float(bar.get_meta("denom")) if bar.has_meta("denom") else full, 1.0)
		var inset := 1.0
		var inner := Rect2(inset, inset, maxf(0.0, bar.size.x - inset * 2.0), maxf(1.0, bar.size.y - inset * 2.0))
		var shown: float = float(bar.get_meta("override")) if bar.has_meta("override") else value
		var was := clampf(shown / denom, 0.0, 1.0)
		bar.draw_style_box(track_sb, Rect2(Vector2.ZERO, bar.size))
		if was * inner.size.x > 0.5:
			bar.draw_style_box(base_sb if bar.has_meta("override") else fill_sb, Rect2(inner.position, Vector2(was * inner.size.x, inner.size.y)))
		if not bar.has_meta("next"):
			return
		var now := clampf(float(bar.get_meta("next")) / denom, 0.0, 1.0)
		var o := T3.PIN_OVERHANG * k
		if now > was + 0.002:
			var x0 := inner.position.x + inner.size.x * was
			var x1 := inner.position.x + inner.size.x * now
			T3.draw_fill(bar, Rect2(x0, inner.position.y, x1 - x0, inner.size.y), T3.colour(&"act"), k)
			T3.draw_pin(bar, roundf(x1), inner.position.y - o, inner.end.y + o, k)
		elif now < was - 0.002:
			var m: StringName = (bar.get_meta("meaning") if bar.has_meta("meaning") else &"edge_lit")
			T3.draw_forecast(bar, inner, was, now, m if m in [&"hull", &"shield"] else &"edge_lit", k))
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
	_dress(p, sb)
	return p


func _dress(p: PanelContainer, sb: StyleBox) -> void:
	p.add_theme_stylebox_override("panel", sb)
	if sb.has_meta("t3_style"):   # the kit's role label (Utility or Identity) travels with its frame (R578 check 5)
		p.set_meta("t3_style", sb.get_meta("t3_style"))


func _divider() -> Control:
	var r := SYTheme.T3.tick_divider(k, SYTheme.T3.UTILITY)   # the kit's engraved groove, as on every Tier 3 screen
	r.mouse_filter = MOUSE_FILTER_IGNORE
	return r


func _word(value: String, tint: Color, size_px := 17, face: Font = null) -> Label:
	return Kit.label(value, size_px, k, tint, face, true, 58)


func _line(value: String, tint: Color, face: Font = null) -> Label:
	return Kit.label(value, 17, k, tint, face, false)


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


# ---------------------------------------------------------------- issue 4000: the consequence read (Wave 2B, Option B)
## The owned ship a Hull Broker offer compares against: the selected ship while C Compare is on, otherwise none.
func compare_baseline(action: String) -> String:
	if action not in HULL_OFFERS or not _compare or selected.is_empty():
		return ""
	return str(selected["uid"])


## C Compare: an offer reads against the selected ship, or alone. UI state only (the shared page state, never the run).
func toggle_compare() -> void:
	_compare = not _compare
	state["compare"] = _compare
	_sync_compare_words()
	if _preview_args.size() == 5 and _preview_args[1] in HULL_OFFERS:
		_preview(_preview_args[0], _preview_args[1], _preview_args[2], _preview_args[3], _preview_args[4], true)


func _sync_compare_words() -> void:
	if not is_instance_valid(_compare_words):
		return
	_dress_compare()
	_fit_compare_words()


# Issue 4054 B3: the broker strip says what reads against what: the inspected offer (or every offer) and the ship. Two lines
# are kept for it. A third would push the whole list down as an offer is pointed at, so then the ship, named on the bench
# already, reads "this ship" (issue 4299).
func _fit_compare_words() -> void:
	var offer := "offers"
	if _preview_args.size() >= 3 and _preview_args[1] in HULL_OFFERS and C.HULLS.has(str(_preview_args[2])):
		offer = str(C.HULLS[str(_preview_args[2])]["n"])
	var said := ("Comparing %s with %s" % [offer, str(selected["name"])]) if _compare and not selected.is_empty() else "Offers stand alone"
	var face := _compare_words.get_theme_font("font")
	var tall := face.get_multiline_string_size(said, HORIZONTAL_ALIGNMENT_LEFT, maxf(_compare_words.size.x, 1.0), _compare_words.get_theme_font_size("font_size")).y
	if said != "Offers stand alone" and _compare_words.size.x > 1.0 and tall > _compare_words.custom_minimum_size.y + 1.0:
		said = "Comparing %s with this ship" % offer
	_compare_words.text = said


# The toggle says its own state, and keeps one width for both words so nothing beside it moves.
func _dress_compare() -> void:
	_compare_pill.text = "Compare: Off"
	T3.wire_pick(_compare_pill, _compare, k)
	_compare_pill.custom_minimum_size = Vector2(maxf(_compare_pill.custom_minimum_size.x, _compare_pill.get_combined_minimum_size().x), px(T3.CONTROL_H))
	_compare_pill.text = "Compare: On" if _compare else "Compare: Off"
	_compare_pill.tooltip_text = "Compare the offer on the bench with the selected ship (C)"
	Kit.wire_sound(_compare_pill, "quiet")


func _unhandled_key_input(e: InputEvent) -> void:
	var key := e as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_ESCAPE and (_sale_flags & 4) != 0: _clear_sale_preview(true); return
	if key == null or not key.pressed or key.echo or key.keycode != KEY_C:
		return
	if key.ctrl_pressed or key.alt_pressed or key.meta_pressed or key.shift_pressed:
		return
	if not is_visible_in_tree() or C.modal_d != null or C.page.get("kind") != "shipyard" or ModalFocus.covered(ui):
		return
	toggle_compare()
	Kit.play("ui_click")
	get_viewport().set_input_as_handled()


# One compare track: caption at the left; at the right the figure (today's at rest; the new one, bright, with its signed
# change after it while an order is inspected); the bar under them. Unboxed: the engraved groove is the bar.
func _add_track(parent: VBoxContainer, key: String, caption: String, rest: String, ink: Color, bar: Control, full: float,
		tip: String) -> void:
	var col := _column(4)
	col.name = "Track_" + key
	col.mouse_filter = MOUSE_FILTER_PASS
	col.tooltip_text = tip
	col.set_meta("yard_track", key)
	col.set_meta("track_state", "rest")
	var head := _row(6)
	head.mouse_filter = MOUSE_FILTER_IGNORE
	var cap := _line(caption, SYTheme.TEXT2)
	cap.size_flags_horizontal = SIZE_EXPAND_FILL
	head.add_child(cap)
	var now := _line(rest, ink, Kit.mono_font())
	head.add_child(now)
	var mark := DeltaMark.new(k, Kit.mono_font())
	mark.size_flags_vertical = SIZE_SHRINK_CENTER
	mark.hide()
	head.add_child(mark)
	col.add_child(head)
	bar.size_flags_horizontal = SIZE_EXPAND_FILL
	col.add_child(bar)
	parent.add_child(col)
	_tracks[key] = {"bar": bar, "mark": mark, "now": now, "rest": rest, "ink": ink, "full": full, "col": col}


# New bright with its signed change; only a changed stat moves (old == new stays quiet); the bar's ghost shows the old.
# alone: an offer without a baseline (C Compare off) shows its own figure and bar, with no delta. null, null: at rest.
# override_base: anchor base fill and equal readout on old (issue 5145: incoming hull offers compare derived max_hull).
func _set_track(key: String, old, new, denom := 0.0, alone := false, override_base := false) -> void:
	var t: Dictionary = _tracks.get(key, {})
	if t.is_empty():
		return
	var mark: DeltaMark = t["mark"]
	var now: Label = t["now"]
	var bar: Control = t["bar"]
	for m in ["next", "denom", "override"]:
		if bar.has_meta(m):
			bar.remove_meta(m)
	bar.queue_redraw()
	mark.hide()
	if not now.has_meta("t3_roll_end"):   # at rest a figure that is still counting is left to finish
		now.text = t["rest"]
	now.add_theme_color_override("font_color", t["ink"])
	t["col"].set_meta("track_state", "rest")
	if old == null or new == null:
		return
	var o := float(old)
	var n := float(new)
	var bright: Color = SYTheme.GLACIER if key == "shield" else SYTheme.TEXT
	if alone or override_base or not is_equal_approx(o, n):
		T3.settle(now)   # a preview is newer than the count: end it first, or its next step writes over the preview
	if alone:
		now.text = _track_text(key, n)
		now.add_theme_color_override("font_color", bright)
		bar.set_meta("override", n)
		bar.set_meta("denom", maxf(denom, 1.0))
		t["col"].set_meta("track_state", "alone")
		return
	if override_base:
		bar.set_meta("override", o)
		bar.set_meta("denom", maxf(denom, 1.0))
	if is_equal_approx(o, n):
		if override_base:
			now.text = _track_text(key, n)
			now.add_theme_color_override("font_color", SYTheme.HULL_BONE if key == "hull" else t["ink"])
		return
	mark.set_dir(n > o, n > o, ShipOfferCard.change_text(C, "volley", o, n) if key == "volley" else _track_text(key, absf(n - o)))
	mark.show()
	now.text = _track_text(key, n)
	now.add_theme_color_override("font_color", bright)
	bar.set_meta("next", n)
	bar.set_meta("denom", maxf(denom, 1.0))
	t["col"].set_meta("track_state", "gain" if n > o else "loss")


# What each counting figure last said, kept across the rebuild every order makes (issue 4721). A new stop starts clean, so
# opening a yard counts nothing: a stop's id repeats in the next sector. The yard's own state is never saved.
func _figures() -> Dictionary:
	var stop := "%s|%s" % [C.RUN.get("sector"), _page["data"]["node"].get("id", "")]
	if state.get("figures_at") != stop:
		state["figures_at"] = stop
		state["figures"] = {}
	return state["figures"]


func _track_text(key: String, v: float) -> String:
	match key:
		"hull":
			return C.hull_text(v)
		"volley":
			return ShipOfferCard.figure_text(C, "volley", v)
	return C.numstr(snappedf(v, 0.01))


func _track_values(ship: Dictionary, derived := {}) -> Dictionary:
	var d: Dictionary = derived if not derived.is_empty() else C.derive(ship)
	return {"hull": float(ship["hp"]), "max_hull": float(d["maxHp"]), "shield": float(d["shMax"]),
		"volley": PreviewOp.volley(d), "speed": float(d["speed"])}


# Projects a PreviewOp plan onto the tracks, the bench's arc ghost and the strip. Reads only (RULEBOOK 9.9).
func _project(plan: Dictionary, action: String) -> void:
	var uid: String = selected["uid"]
	var after: Dictionary = {}
	match action:
		"repair", "repairAll":
			for entry: Dictionary in plan["entries"]:
				if str(entry["after"].get("uid", "")) == uid:
					after = entry["after"]
		"upgradeMk", "refit", "buyFitMod", "buyHull", "restoreCore":
			after = plan["ship"]
	var incoming := action in HULL_OFFERS
	if not after.is_empty() and not _tracks.is_empty():
		var alone: bool = incoming and str(plan["baseline_uid"]).is_empty()
		# issue 4212: a bought hull reads as the plan derived it (under the flagship Aspect when it takes the flag)
		var after_d: Dictionary = plan.get("after_derive", {}) if incoming else {}
		var was := _track_values(selected)
		var now := _track_values(after, after_d)
		var hull_was: float = float(was["max_hull"] if incoming else was["hull"])
		var hull_now: float = float(now["max_hull"] if incoming else now["hull"])
		_set_track("hull", hull_was, hull_now, maxf(was["max_hull"], now["max_hull"]), alone, incoming)
		_set_track("shield", was["shield"], now["shield"], maxf(was["shield"], now["shield"]), alone)
		_set_track("volley", was["volley"], now["volley"], maxf(float(_tracks["volley"]["full"]), now["volley"]), alone)
		_set_track("speed", was["speed"], now["speed"], maxf(float(_tracks["speed"]["full"]), now["speed"]), alone)
		var tw := _tile_values(selected)
		var tn := _tile_values(after, after_d)
		for cap_key in tw:
			if incoming and cap_key == "COMMAND":
				_set_fleet_cp_tile(float(tn[cap_key]))   # issue 4054 B3: a purchase reads as the fleet's total after it
			else:
				_set_tile(cap_key, tw[cap_key], tn[cap_key], alone)
		if not incoming and action in ["refit", "buyFitMod", "upgradeMk"]:
			_project_armament_preview(C.derive(after))
		if is_instance_valid(diagram) and (incoming or action in ["refit", "buyFitMod", "upgradeMk"]):
			var tex: Texture2D = null
			var flat := false
			if incoming:
				var after_td := _get_topdown_portrait(after)
				tex = after_td["texture"]
				if tex != null:
					YardPortrait.bind_target(after_td, diagram)
				else:
					tex = _trimmed(Kit.silhouette(HT.code_for(C.factionOfTpl(after["tpl"]), str(C.HULLS[after["tpl"]]["cls"]))))
					flat = true
			diagram.set_proposal(C, C.derive(after), tex, flat, not alone)
			if is_instance_valid(_offers) and action in ["refit", "buyFitMod"]:
				_offers.stripes.visible = now["max_hull"] > was["max_hull"]
	_fade_damage_pill(incoming and not after.is_empty())
	_project_strip(plan, action, after)


# Issue 4054 B3: the owned ship's damage pill fades out (alpha only, so the inspector keeps its height) while a broker
# offer is previewed, and comes back on any other preview or the rest state.
func _fade_damage_pill(hidden: bool) -> void:
	if not is_instance_valid(_damage_pill):
		return
	_damage_pill.modulate.a = 0.0 if hidden else 1.0
	_damage_pill.mouse_filter = MOUSE_FILTER_IGNORE if hidden else MOUSE_FILTER_PASS


# ---------------------------------------------------------------- the consequence strip
# CP cells (fleet command points against the limit) and the selected ship's refit-slot cells, on one line whose height
# never changes. The CP figure stands beside its bar (issue 4299); an inspected hull's change reads on the COMMAND chip. The
# funds left and the one warning line live in the bench (_build_funds_slot) in room kept for them, so
# hovering an order never moves the inspector (issue 4000; ui_overflow_3005 at 1280x1024).
func _build_strip(parent: VBoxContainer, t: Dictionary) -> void:
	_strip = _column(2)
	_strip.name = "ConsequenceStrip"
	var line := _row(18)
	line.name = "StripRow"
	line.mouse_filter = MOUSE_FILTER_IGNORE
	_strip.add_child(line)
	var is_ch: bool = bool(C._is_chorus())
	var cap: float = C.commandCap()
	var used: float = C.fleetCP()
	_cp_view = _gauge_group(line, "CP", used, cap,
		"Command points: your fleet uses %s of %s. A new hull takes its own%s." % [C.numstr(used), C.numstr(cap),
		"; each cell is one point" if cap <= CP_CELLS_MAX else ""])
	var slots := int(C.z0(t.get("slots")))
	_slot_view = null
	if slots > 0:
		var mods: Array = selected["mods"]
		var names := PackedStringArray(mods.map(func(m): return T3.title_case(C.modName(m)) + "\n" + C.MODULES[m]["d"]))
		_slot_view = _gauge_group(line, "GRAFTS" if is_ch else "REFITS", float(mods.size()), float(slots),
			"%s slots: %d of %d used. %s work hull-wide, never on one gun.%s" % ["Graft" if is_ch else "Refit", mods.size(), slots,
			"Grafts" if is_ch else "Refits", ("\n" + "\n".join(names)) if not names.is_empty() else ""])
	_sale_flagship = _row(6); _sale_flagship.name = "SaleFlagship"; _sale_flagship.size_flags_vertical = SIZE_SHRINK_CENTER
	var sil := TextureRect.new(); sil.name = "SaleFlagSil"; sil.custom_minimum_size = Vector2(px(30), px(18)); sil.size_flags_vertical = SIZE_SHRINK_CENTER
	sil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; sil.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED; sil.self_modulate = Color(SYTheme.TEXT, 0.9)
	var crest := Control.new(); crest.name = "SaleFlagDiamond"; crest.custom_minimum_size = Vector2.ONE * px(12); crest.size_flags_vertical = SIZE_SHRINK_CENTER
	crest.draw.connect(func(): GS.diamond(crest, crest.size * 0.5, float(px(6)), GS.INK); GS.diamond(crest, crest.size * 0.5, float(px(5)), T3.colour(&"act_core")))
	var fn := _line("", SYTheme.TEXT); fn.name = "SaleFlagName"; fn.size_flags_vertical = SIZE_SHRINK_CENTER
	for part: Control in [sil, crest, fn]: _sale_flagship.add_child(part)
	_ignore_input(_sale_flagship); _sale_flagship.hide(); line.add_child(_sale_flagship); line.resized.connect(_fit_sale_flagship)
	if is_instance_valid(_insp_outer_scroll): _insp_outer_scroll.resized.connect(_fit_sale_flagship); _insp_outer_scroll.get_v_scroll_bar().visibility_changed.connect(_fit_sale_flagship)
	parent.add_child(_strip)


# Under the four tracks: what a priced order leaves in the purse while it is inspected or, in the same kept room, the one
# warning line when the order cannot be afforded or passes the CP limit. Empty at rest: the page head holds today's funds.
func _build_funds_slot(side: VBoxContainer) -> void:
	var slot := Control.new()
	slot.name = "ConsequenceSlot"
	slot.mouse_filter = MOUSE_FILTER_IGNORE
	_funds_slot = slot
	side.add_child(slot)
	_funds_row = _column(4)
	_funds_row.name = "FundsLeft"
	_funds_row.mouse_filter = MOUSE_FILTER_PASS
	_funds_row.tooltip_text = "What is left after the inspected order, and its price."
	# Issue 4054 (review polish): a thin divider, then the caption and the figure on one baseline; an inspected order's
	# price mark joins the figure on that same line, so the funds never stack onto a second line at rest.
	var rule := ColorRect.new()
	rule.name = "FundsDivider"
	rule.color = Color(SYTheme.TEXT3, 0.35)
	rule.custom_minimum_size = Vector2(0.0, maxf(1.0, px(1)))
	rule.mouse_filter = MOUSE_FILTER_IGNORE
	_funds_row.add_child(rule)
	var line := _row(8)
	line.name = "FundsLine"
	line.mouse_filter = MOUSE_FILTER_IGNORE
	var bio: bool = C.hullKey() == "bio"
	var fl := _line("BIOMASS" if bio else "CREDITS", SYTheme.TEXT2)
	var fn := _line(C.numstr(C.z0(C.RUN.get("bio" if bio else "credits"))), SYTheme.TEXT, Kit.mono_font())
	var asc_l := Kit.body_font().get_ascent(px(17))
	var asc_v := Kit.mono_font().get_ascent(px(17))
	line.add_child(_on_baseline(fl, asc_v - asc_l))
	var gap := Control.new()
	gap.size_flags_horizontal = SIZE_EXPAND_FILL
	gap.mouse_filter = MOUSE_FILTER_IGNORE
	line.add_child(gap)
	var figures := _row(6)
	figures.mouse_filter = MOUSE_FILTER_IGNORE
	figures.alignment = BoxContainer.ALIGNMENT_END
	figures.size_flags_vertical = SIZE_SHRINK_CENTER
	figures.add_child(_on_baseline(fn, asc_l - asc_v))
	var fm := DeltaMark.new(k, Kit.mono_font())
	fm.size_flags_vertical = SIZE_SHRINK_CENTER
	fm.hide()
	figures.add_child(fm)
	line.add_child(figures)
	_funds_row.add_child(line)
	_funds = {"mark": fm, "now": fn, "caption": fl, "rest": fn.text}
	slot.add_child(_funds_row)
	_funds_row.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_funds_row.hide()
	_strip_warn = _warn_word("")
	_strip_warn.name = "StripWarn"
	_strip_warn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_strip_warn.hide()
	slot.add_child(_strip_warn)
	_strip_warn.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	# the kept room: the taller of the funds block and a two-line warning, so either fits and nothing moves
	var line_h := float(px(24))
	slot.custom_minimum_size.y = maxf(_funds_row.get_combined_minimum_size().y, line_h * 2.0)


func _gauge_group(flow: HBoxContainer, caption: String, used: float, cap: float, tip: String) -> Control:
	var grp := _row(8)
	grp.name = "Strip_" + caption
	grp.mouse_filter = MOUSE_FILTER_PASS
	grp.tooltip_text = tip
	var cl := _line(caption, SYTheme.TEXT2)
	cl.size_flags_vertical = SIZE_SHRINK_CENTER
	grp.add_child(cl)
	var cells: int = maxi(1, int(ceil(cap)) if cap <= CP_CELLS_MAX else 1)
	var view := Control.new()
	view.name = "Gauge_" + caption
	view.mouse_filter = MOUSE_FILTER_IGNORE
	view.size_flags_vertical = SIZE_SHRINK_CENTER
	var gauge := T3.level_gauge(k, cells, 0.0, 12.0, 3.0)
	view.custom_minimum_size = gauge.get_combined_minimum_size()
	if cap > CP_CELLS_MAX:   # one cell the bar runs along, true at every point (issue 4299: ten cells of 2.4 points lied)
		(gauge.get_child(0) as Control).size_flags_horizontal = SIZE_EXPAND_FILL
		view.custom_minimum_size.x = px(CP_BAR_W)   # on the view: outside the tree a gauge keeps the first size it was asked for
	view.add_child(gauge)
	gauge.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var over := GaugeOverlay.new()
	over.k = k
	over.view = view
	over.gauge = gauge
	view.add_child(over)
	over.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	view.set_meta("used", used)
	view.set_meta("cap", cap)
	view.set_meta("per", maxf(cap, 1.0) / float(cells))
	grp.add_child(view)
	var rest := "%s / %s" % [C.numstr(used), C.numstr(cap)]
	var now := _line(rest, SYTheme.TEXT, Kit.mono_font())
	grp.add_child(now)
	var sale_ro: HBoxContainer = null
	if caption == "CP":
		sale_ro = _row(0); sale_ro.name = "SaleCpReadout"; sale_ro.size_flags_vertical = SIZE_SHRINK_CENTER
		var sa := _line("", GS.VERD, Kit.mono_font()); sa.name = "SaleCpAfter"; var sc := _line("", SYTheme.TEXT, Kit.mono_font()); sc.name = "SaleCpCap"
		sale_ro.add_child(sa); sale_ro.add_child(sc); _ignore_input(sale_ro); sale_ro.hide(); grp.add_child(sale_ro)
	var mark := DeltaMark.new(k, Kit.mono_font())
	mark.size_flags_vertical = SIZE_SHRINK_CENTER
	mark.hide()
	grp.add_child(mark)
	view.set_meta("readout", {"mark": mark, "now": now, "rest": rest, "overlay": over, "sale_ro": sale_ro})
	flow.add_child(grp)
	return view


func _set_gauge(view: Control, after: float) -> void:
	if not is_instance_valid(view) or not view.has_meta("readout"):
		return
	var used := float((view.get_meta("used") if view.has_meta("used") else 0.0))
	var cap := float((view.get_meta("cap") if view.has_meta("cap") else 0.0))
	if is_equal_approx(after, used):
		return
	var ro: Dictionary = view.get_meta("readout")
	view.set_meta("after", after)
	var sale_ro: Control = ro.get("sale_ro") as Control
	if view == _cp_view and after < used and is_instance_valid(sale_ro):
		ro["mark"].hide(); ro["now"].hide(); (sale_ro.get_child(0) as Label).text = C.numstr(after); (sale_ro.get_child(1) as Label).text = "/%s" % C.numstr(cap)
		sale_ro.show(); ro["overlay"].queue_redraw(); return
	if is_instance_valid(sale_ro): sale_ro.hide(); ro["now"].show()
	ro["mark"].set_dir(after > used, after <= cap, C.numstr(absf(after - used)))
	ro["mark"].visible = view != _cp_view
	ro["now"].text = "%s / %s" % [C.numstr(after), C.numstr(cap)]
	ro["overlay"].queue_redraw()


func _reset_strip() -> void:
	_sale_flags &= ~4
	if is_instance_valid(_sale_flagship): _sale_flagship.hide()
	if is_instance_valid(_slot_view) and is_instance_valid(_slot_view.get_parent()): (_slot_view.get_parent() as Control).show()
	if is_instance_valid(_sale_btn) and _sale_btn.has_meta("sale_base_tip"): _sale_btn.tooltip_text = str(_sale_btn.get_meta("sale_base_tip", ""))
	for view in [_cp_view, _slot_view]:
		if not is_instance_valid(view) or not view.has_meta("readout"):
			continue
		var ro: Dictionary = view.get_meta("readout")
		if view.has_meta("after"):
			view.remove_meta("after")
		ro["mark"].hide()
		var sale_ro: Control = ro.get("sale_ro") as Control
		if is_instance_valid(sale_ro): sale_ro.hide(); ro["now"].show()
		ro["now"].text = ro["rest"]
		ro["overlay"].queue_redraw()
	if is_instance_valid(_funds_row):
		_funds_row.hide()
		_funds["mark"].hide()
		_funds["now"].text = _funds["rest"]
		_funds_row.set_meta("funds_state", "rest")
	if is_instance_valid(_strip_warn):
		_strip_warn.hide()


func _sale_successor(ship: Dictionary) -> Dictionary:
	var flag: Variant = C.flagshipOf(); var fleet: Array = C.RUN["fleet"] if C.RUN is Dictionary and C.RUN.has("fleet") else []
	var uid: String = str(ship.get("uid", ""))
	if not (flag is Dictionary) or str((flag as Dictionary).get("uid", "")) != uid or fleet.size() <= 1: return {}
	var best: Dictionary = {}; var best_cp := -INF; var best_hp := -INF
	for cand: Dictionary in fleet:
		if str(cand.get("uid", "")) == uid: continue
		var cp: float = float(C.or_(C.HULLS[cand["tpl"]].get("cp"), 1)); var hp: float = float(C.derive(cand)["maxHp"])
		if best.is_empty() or cp > best_cp or (cp == best_cp and hp > best_hp): best = cand; best_cp = cp; best_hp = hp
	return best
func _on_sale_signal(uid: String, bit: int, on: bool) -> void:
	_sale_flags = (_sale_flags | bit) if on else (_sale_flags & ~bit)
	if (_sale_flags & 3) != 0: _preview_sale(uid)
	else: _clear_sale_preview()
func _on_campaign_changed() -> void:
	if (_sale_flags & 4) != 0 and (C.modal_d != null or _generation != int(state.get("generation", -1)) or not is_same(C.page, _page) or not is_instance_valid(_sale_btn) or _sale_btn.disabled or not _sale_btn.is_visible_in_tree()): _clear_sale_preview(true)
func _preview_sale(uid: String) -> void:
	var fleet: Array = C.RUN["fleet"] if C.RUN is Dictionary and C.RUN.has("fleet") else []
	if not is_instance_valid(_sale_btn) or _sale_btn.disabled or not _sale_btn.is_visible_in_tree() or selected.is_empty() or str(selected.get("uid", "")) != uid or _generation != int(state.get("generation", -1)) or C.modal_d != null or not is_same(C.page, _page) or fleet.size() <= 1:
		_clear_sale_preview(true); return
	_hide_weapon_hover(); var key := "sale:" + uid
	if not _preview_key.is_empty() and _preview_key != key: _clear_preview(_preview_key)
	_preview_key = key; _sale_flags |= 4
	_set_gauge(_cp_view, maxf(0.0, C.fleetCP() - float(C.HULLS[selected["tpl"]]["cp"])))
	if is_instance_valid(_slot_view) and is_instance_valid(_slot_view.get_parent()): (_slot_view.get_parent() as Control).hide()
	var succ: Dictionary = _sale_successor(selected); var base_tip: String = str(_sale_btn.get_meta("sale_base_tip", _sale_btn.tooltip_text))
	var asp: Dictionary = C.ASPECTS.get(C.RUN.get("aspect"), {}) if not succ.is_empty() else {}
	_sale_btn.tooltip_text = base_tip if succ.is_empty() else "%s\nNext flagship: %s takes the flag%s.%s" % [base_tip, str(succ["name"]), "" if asp.is_empty() else " and its aspect", "" if asp.is_empty() else "\n%s: %s" % [asp["n"], asp["d"]]]
	if is_instance_valid(_sale_flagship):
		var sil: TextureRect = _sale_flagship.get_child(0) as TextureRect; var nm: Label = _sale_flagship.get_child(2) as Label
		var tpl: String = str(succ.get("tpl", "")); var tex: Texture2D = null if tpl.is_empty() else Kit.silhouette(HT.code_for(C.factionOfTpl(tpl), str(C.HULLS[tpl]["cls"])))
		sil.texture = tex; sil.visible = tex != null; nm.text = str(succ.get("name", "")); _fit_sale_flagship()
func _clear_sale_preview(drop_flags := false) -> void:
	if drop_flags: _sale_flags = 0
	if _preview_key.begins_with("sale:"): _clear_preview(_preview_key)
	elif (_sale_flags & 4) != 0: _reset_strip()
	if not drop_flags: _show_picked_offer()
func _fit_sale_flagship() -> void:
	if not is_instance_valid(_sale_flagship) or not is_instance_valid(_cp_view) or not is_instance_valid(_strip): return
	var row: HBoxContainer = _strip.get_child(0) as HBoxContainer; var nm: Label = _sale_flagship.get_child(2) as Label
	if (_sale_flags & 4) == 0 or nm.text.is_empty() or row == null: _sale_flagship.hide(); return
	var cp_grp: Control = _cp_view.get_parent() as Control; var sil: TextureRect = _sale_flagship.get_child(0) as TextureRect
	var font: Font = nm.get_theme_font("font"); var gap: float = float(_sale_flagship.get_theme_constant("separation"))
	var nw: float = maxf(ceilf(font.get_string_size(nm.text, HORIZONTAL_ALIGNMENT_LEFT, -1, nm.get_theme_font_size("font_size")).x) if font != null else 0.0, nm.get_combined_minimum_size().x)
	var fw: float = (sil.custom_minimum_size.x if sil.visible else 0.0) + float(px(12)) + nw + gap * (2.0 if sil.visible else 1.0)
	var room: float = row.size.x if row.size.x > 1.0 else INF
	if is_instance_valid(_insp_outer_scroll) and _insp_outer_scroll.size.x > 1.0:
		var sb: VScrollBar = _insp_outer_scroll.get_v_scroll_bar(); room = minf(room, _insp_outer_scroll.size.x - (sb.size.x if sb != null and sb.visible else 0.0))
	elif is_instance_valid(_inspector) and _inspector.size.x > 1.0: room = minf(room, _inspector.size.x)
	_sale_flagship.visible = room < INF and room > 1.0 and ((cp_grp.get_combined_minimum_size().x if cp_grp != null else 0.0) + float(row.get_theme_constant("separation")) + fw) <= room - 1.0


func _project_strip(plan: Dictionary, action: String, after: Dictionary) -> void:
	if not is_instance_valid(_strip):
		return
	var warn := ""
	if action in HULL_OFFERS and C.HULLS.has(str(plan["key"])):
		var cp_after: float = C.fleetCP() + float(C.HULLS[str(plan["key"])]["cp"])
		_set_gauge(_cp_view, cp_after)
		if cp_after > C.commandCap():
			warn = "Over the CP limit by %s" % C.numstr(cp_after - C.commandCap())
	if action in ["refit", "buyFitMod"] and str(plan["reason"]).is_empty() and not after.is_empty():
		_set_gauge(_slot_view, float(after["mods"].size()))
	if is_instance_valid(_offers) and _inspected != null and _inspected == _offers.picked:
		return   # the picked offer already shows the balance and cost below its gauges
	var purse := str(plan["purse"])
	var price := float(plan["price"])
	if purse in ["credits", "bio"] and price > 0.0:
		var funds := float(C.z0(C.RUN.get(purse)))
		var left := funds - price
		_funds["caption"].text = "BIOMASS" if purse == "bio" else "CREDITS"
		_funds["mark"].set_dir(false, false, C.numstr(price))
		_funds["mark"].show()
		_funds["now"].text = C.numstr(left)
		_funds_row.set_meta("funds_state", "preview")
		_funds_row.show()
		if left < 0.0 and warn.is_empty():
			warn = "Short %s %s" % [C.numstr(-left), "biomass" if purse == "bio" else "cr"]
	if not warn.is_empty():
		# one crisp line in the funds' kept room
		_funds_row.hide()
		_strip_warn.text = warn
		_strip_warn.show()


# ---------------------------------------------------------------- inspected candidates and the row <-> cone link
func _set_inspected(b) -> void:
	var old = _inspected
	_inspected = b if (b is Button and is_instance_valid(b)) else null
	for card in _hull_cards:
		card.inspected = _inspected != null and _inspected.has_meta("offer_card") and _inspected.get_meta("offer_card") == card
	if old != null and is_instance_valid(old) and old != _inspected:
		_light_order(old, false)
		old.queue_redraw()
	if _inspected != null:
		_light_order(_inspected, true)
		_inspected.queue_redraw()


# The offer on the bench lights its own Buy, the yard's one ember. The bench follows the pointer; the focus ring does not: it
# stays on the order the keyboard holds, for that is the one Enter or Space buys.
func _light_order(b: Button, on: bool) -> void:
	if b.has_meta("offer_hex"): return
	var args: Array = b.get_meta("yard_preview_args", [])
	if args.size() < 2 or not (args[1] in LEAD_ORDERS) or b.disabled:
		return
	T3.button(b, k, "ember" if on else "cmd", 17.0)


func _light_row(idx: int) -> void:
	for i in _row_by_weapon:
		var r: Control = _row_by_weapon[i]
		if not is_instance_valid(r):
			continue
		var on := int(i) == idx
		if bool((r.has_meta("lit") and r.get_meta("lit"))) != on:
			r.set_meta("lit", on)
			r.queue_redraw()
			_plan_ink.queue_redraw()


# A cone under the pointer lights its armament row; a row hover keeps the light it owns. No auto-scroll: the bench sits
# in the same scroll as the rows, so scrolling would pull the cone out from under the pointer.
func _on_wedge_hover(idx: int) -> void:
	if is_instance_valid(_hover_row):
		return
	_light_row(idx)
	if is_instance_valid(diagram):
		diagram.set_highlight_weapon(idx)


# ---------------------------------------------------------------- the warning shape on words
# The kit's warning triangle before a line of words, in room the label's own margin keeps (its text is unchanged).
func _warn_prefix(l: Label) -> void:
	var room := float(px(T3.MARK_SIZE + 7.0))
	var sb := StyleBoxEmpty.new()
	sb.content_margin_left = room
	l.add_theme_stylebox_override("normal", sb)
	l.set_meta("yard_warn", true)
	l.draw.connect(func():
		var f := l.get_theme_font("font")
		var line_h := f.get_height(l.get_theme_font_size("font_size")) if f != null else float(px(20))
		T3.draw_warn(l, Vector2(room * 0.5 - float(px(2)), line_h * 0.5), k))


func _warn_word(text: String) -> Label:
	var l := _word(text, SYTheme.TEXT2)
	_warn_prefix(l)
	l.mouse_filter = MOUSE_FILTER_PASS
	return l


func _tipped(c: Control, tip: String) -> Control:
	c.tooltip_text = tip
	c.mouse_filter = MOUSE_FILTER_PASS
	return c


# Issue 4030 R2 (Ryan: "so many arrows"): a change reads as its signed figure after the new value ("+41", "−12"),
# verd when the change is better and the bench's warm red when worse. The sign carries the direction and the colour the
# judgement, so colour is never alone; the bar's ghost and the arc bench show the old figure.
class DeltaMark extends Label:
	var k := 1.0
	var up := true
	var better := true

	func _init(scale_k := 1.0, face: Font = null) -> void:
		k = scale_k
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size.x = float(T3.px(T3.MARK_SIZE, k))
		if face != null:
			add_theme_font_override("font", face)
		add_theme_font_size_override("font_size", T3.px(17.0, k))

	func set_dir(is_up: bool, is_better: bool, figure := "") -> void:
		up = is_up
		better = is_better
		set_meta("delta_up", up)
		set_meta("delta_better", better)
		text = ("+" if up else "−") + figure
		add_theme_color_override("font_color", GS.VERD if better else SYTheme.HULL_LOW_BENCH)


# Draws over a level gauge's recessed cells: the used part in steel (T3.draw_fill), cells an order would take lit ember,
# cells it would free hatched, and the kit's ivory pin where it ends.
# Issue 4054 B3: a stat tile whose engine tooltip is silenced; the yard's own hover card shows its words below the row.
class StatTileBox extends MarginContainer:
	func _get_tooltip(_at_position: Vector2) -> String:
		return ""


class GaugeOverlay extends Control:
	var k := 1.0
	var view: Control
	var gauge: HBoxContainer

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if view == null or gauge == null:
			return
		var per := maxf(0.0001, float((view.get_meta("per") if view.has_meta("per") else 1.0)))
		var used := float((view.get_meta("used") if view.has_meta("used") else 0.0))
		var after := float((view.get_meta("after") if view.has_meta("after") else used))
		var cells := gauge.get_child_count()
		var rim := maxf(2.0, 3.0 * k)
		var pin_x := -1.0
		var top := 0.0
		var bottom := 0.0
		for i in cells:
			var cell := gauge.get_child(i) as Control
			var r := cell.get_rect().grow(-rim)
			if r.size.x < 1.0 or r.size.y < 1.0:
				continue
			top = r.position.y
			bottom = r.end.y
			var c0 := float(i) * per
			var span := func(a: float, b: float) -> Rect2:
				var f0 := clampf((a - c0) / per, 0.0, 1.0)
				var f1 := clampf((b - c0) / per, 0.0, 1.0)
				return Rect2(r.position.x + r.size.x * f0, r.position.y, r.size.x * (f1 - f0), r.size.y)
			var keep: Rect2 = span.call(0.0, minf(used, after))
			if keep.size.x >= 1.0:
				T3.draw_fill(self, keep, SYTheme.TEXT if after < used else T3.colour(&"text_quiet"), k)
			if after > used:
				var add: Rect2 = span.call(used, after)
				if add.size.x >= 1.0:
					T3.draw_fill(self, add, T3.colour(&"act"), k)
			elif after < used:
				var gone: Rect2 = span.call(after, used)
				if gone.size.x >= 1.0:
					T3.draw_fill(self, gone, GS.VERD, k)
			if after > used and after >= c0 and (after <= c0 + per or i == cells - 1):
				if pin_x < 0.0:
					pin_x = r.position.x + r.size.x * clampf((after - c0) / per, 0.0, 1.0)
		if pin_x >= 0.0:
			var o := T3.PIN_OVERHANG * k
			T3.draw_pin(self, roundf(pin_x), top - o, bottom + o, k)


func px(value: float) -> int:
	return Kit.px(value, k)
