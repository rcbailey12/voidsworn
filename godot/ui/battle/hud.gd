extends CanvasLayer
# KEEL hands the battle's data to ledger.gd. This layer owns the full log,
# menus, hover tips, banners, toasts, floats and nameplates.

signal action(name: String, arg: Variant)
signal rescaled   # the HUD was rebuilt at a new size; the battle refreshes what it shows
signal weapon_hover(wi: int)   # issue 3999: the deck's weapon row under the pointer (-1 for none)
signal ui_hover_entered        # issue 4128: pointer entered HUD panels; battle clears stale board hover ghost

const Brand := preload("res://ui/battle/brand.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const WeaponCard := preload("res://ui/theme/t3/t3_weapon_card.gd")
const HoverMiniCard := preload("res://ui/battle/hover_mini_card.gd")
const ThreatPill := preload("res://ui/battle/threat_pill.gd")
const BattlePlanCard := preload("res://ui/battle/battle_plan_card.gd")
const BossFocus := preload("res://ui/battle/boss_focus.gd")
const OrdersKit := preload("res://ui/theme/orders_kit.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const KeyBindingsDrawer := preload("res://ui/theme/key_bindings_drawer.gd")

# the orders sheet palette (glass_shell.gd, R176; Glacier R210)
const S_EMBER := GS.MAP_EMBER
const S_TEXT := GS.TEXT
const S_TEXT2 := GS.TEXT2
const S_TEXT3 := GS.TEXT3
const S_GLACIER := GS.GLACIER
const S_HAIR := Kit.MEANING[&"edge"]

const INK := GS.INK
const IRON := GS.IRON
const IRON2 := GS.IRON2
const IRON3 := GS.IRON3
const BONE := GS.BONE
const BONE2 := GS.BONE2
const BONE3 := GS.BONE3
const GILT := GS.GILT
const GILT2 := GS.GILT2
const VERD := GS.VERD
const BLOOD := GS.BLOOD
const ALERT := GS.ALERT
const EMBER := GS.EMBER
const SHIELD := GS.SHIELD
const HULL := GS.HULL
const HULL_LOW := GS.HULL_LOW
const FRIEND := GS.FRIEND
const FOE := GS.FOE
const FOE_RING := GS.FOE_RING

# the layout at the 1080 design height
const M := 12.0          # screen margin
const COL_W := 440.0     # the tip card's offset from the sheet's margin
const LOG_W := 600.0     # the full log
const LEGEND_MAX_SHARE := 0.6   # the terrain key's tallest, as a share of the window's height
const LEGEND_READ := 190.0      # design px: a long encounter text and the first terrain row. The key covers the Log to keep this
const LEGEND_MIN := 100.0       # design px: four lines, the least to scroll in. Only under this may it cover the guns
# The battle log view keeps the newest 200 entries, the browser's own cap (ui3d.js log(): while el.childNodes.length > 200
# remove the first). Only the view is capped: the rules' own log array keeps every entry for saves, the debrief and parity.
const LOG_VIEW_MAX := 200
# Issue 5369 (Cold QA #6 / Tech #7): soft dark halo behind ledger's board-floating right-deck labels
# ("ROUND N", "N / M to act", "Turn", "Fire", "Brace", "Command") so text holds > 4.5:1 over bright clouds.
const DECK_WORD_HALO_ROLES := ["deck_round", "deck_count", "deck_word"]
const DECK_WORD_HALO_A := 0.80
const DECK_WORD_HALO_SHADOW_A := 0.42

var font: Font                      # sentences: Barlow Regular (the orders sheet, R176)
var font_semi: Font                 # buttons, short labels: Barlow Medium
var font_name: Font                 # names in capitals: Big Shoulders Display (banner, menu and end card titles)
var font_goth: Font                 # display (banner, end card): Big Shoulders Display, tracked caps
var font_caps: Font                 # section heads and tags: Big Shoulders Display, tracked caps
var font_num: Font                  # numbers that decide something (odds, damage, hull, keys): Azeret Mono
var font_num_b: Font                # the same, bold
var font_act: Font                  # the finish button's caps label
var k := 1.0                        # the UI scale (ui_scale.gd: window height / 1080, clamped, times the player scale)
var root: Control
# the last data the battle handed to the sheet (a contrib overlay tool reads _rows, _panel_info and _card_info)
var _rows: Array = []
var _info := {}
var _card_info := {}
var _phase_kind := ""
var log_panel: PanelContainer
var log_text: RichTextLabel
var _log_close_btn: Button = null
var log_open := false
var log_enabled := true
var log_collapsed := false
var deck_collapsed := false
var _log_follow_folded := false
var banner_lbl: Label
var tip: PanelContainer
var tip_text: RichTextLabel
var tip_card: HoverMiniCard; var _tip_card_data: Dictionary = {}
var dtip: PanelContainer            # the "more on hover" layer of the ship that is up
var dtip_text: RichTextLabel
var dtip_gun: WeaponCard             # issue 4788: a gun's hover, drawn, in place of its words
var aichip: Label
var threat_pill: ThreatPill         # issue 4799: the enemy flagship's Command or cannon, top centre
var _watch_hot := false             # the pointer is on it
var plan_card: BattlePlanCard
var _plan_spec := {}
var _plan_open := false
var boss_focus: BossFocus
const PlateLayer = preload("res://ui/battle/ship_plate_layer.gd")
var plates_root: PlateLayer


# Issue 4312: ship_plate_layer.gd's packing, worked out with less searching and the same answer to the bit
# (scenes/battle/test/battle_perf_4312_check.gd packs both side by side). Two things are saved. A plate keeps its seat while
# nothing changed inside the part of the screen its last search looked at. And a slot stops sliding once it is already
# further from the ship than the best one found, since a slide only ever moves away.
class PlatePack extends PlateLayer:
	const EVERYWHERE := Rect2(-1.0e7, -1.0e7, 2.0e7, 2.0e7)
	var _ranked: Array[Plate] = []          # the plates in packing order, with the seats and hulls of the last pass
	var _ranked_seats: Array[Rect2] = []
	var _ranked_hulls: Array[Rect2] = []
	var _stirred: Array[Rect2] = []         # where something appeared, moved or left since the last pass
	var _near: Array[Rect2] = []
	var _pack_area := Rect2()
	var _pack_gap := -1.0
	var _ranked_band := -1.0
	# Issue 4407: the player's Ship Plates switch. Off hides the plates and nothing else: the target's brackets are drawn by
	# this same layer and hovering a hull reads its box, so the layer itself stays up.
	var plates_off := false:
		set(off):
			if off == plates_off:
				return
			plates_off = off
			_pack_area = Rect2()   # back on: every plate looks for its seat again
			_layout_dirty = true

	# A parked stage waits a whole map visit for its next battle, so it lets go of this one's plates now.
	func reset_encounter() -> void:
		super()
		_ranked.clear()
		_ranked_seats.clear()
		_ranked_hulls.clear()
		_stirred.clear()
		_near.clear()
		_pack_area = Rect2()
		_pack_gap = -1.0
		_ranked_band = -1.0

	func place(blockers: Array, viewport_size: Vector2, k: float, target_box := Rect2(),
			target_firing := false, blockers_rev := -1) -> void:
		if not _layout_dirty and viewport_size == _last_vs and k == _last_k and target_box == _last_target_box:
			var blockers_same := (blockers_rev >= 0 and blockers_rev == _last_blockers_rev and is_same(blockers, _last_blockers_ref)) \
				or _blockers_equal(blockers, _last_blockers)
			if blockers_same:
				_show_target(target_box, target_firing)
				skipped_passes += 1
				return
		layout_passes += 1
		_layout_dirty = false
		if plates_off:
			for p: Plate in plates.values():
				p.hide()
			hidden_count = 0
			_last_vs = viewport_size
			_last_k = k
			_last_target_box = target_box
			_copy_blockers(blockers)
			_last_blockers_rev = blockers_rev
			_last_blockers_ref = blockers if blockers_rev >= 0 else null
			_show_target(target_box, target_firing)
			return
		var gap := maxf(3.0, 5.0 * k)
		var area := Rect2(Vector2.ONE * gap, viewport_size - Vector2.ONE * gap * 2.0)
		var afresh := area != _pack_area or gap != _pack_gap
		_pack_area = area
		_pack_gap = gap
		_stirred.clear()
		for r in _last_blockers:
			if not blockers.has(r):
				_stirred.append(r)
		for r: Rect2 in blockers:
			if not _last_blockers.has(r):
				_stirred.append(r)
		if target_box != _last_target_box:
			_stir(_last_target_box)
			_stir(target_box)
		_last_vs = viewport_size
		_last_k = k
		_last_target_box = target_box
		_copy_blockers(blockers)
		_last_blockers_rev = blockers_rev
		_last_blockers_ref = blockers if blockers_rev >= 0 else null
		_taken.clear()
		for b in blockers:
			_taken.append(b as Rect2)
		if target_box.has_area():
			_taken.append(target_box)
		_rank_plates(12.0 * k)
		_ranked_seats.resize(_ranked.size())
		hidden_count = 0
		for i in _ranked.size():
			var p := _ranked[i]
			var held := p._placed_seated and not afresh and p.anchor == p._placed_anchor and p.size == p._placed_size
			if held:
				for r in _stirred:
					if p._placed_reach.intersects(r):
						held = false
						break
			p._placed_anchor = p.anchor
			p._placed_size = p.size
			if not held:
				var before := p._placed_rect
				p._placed_rect = _find_seat(p, area, gap)
				p._placed_seated = true
				if p._placed_rect != before:
					_stir(before)
					_stir(p._placed_rect)
			var rect := p._placed_rect
			_ranked_seats[i] = rect
			if rect.has_area():
				if not held or not p.visible or p.position != rect.position:
					p.position = rect.position
					p.show()
				_taken.append(rect)
			else:
				p.hide()
				hidden_count += 1
		_show_target(target_box, target_firing)

	func _show_target(box: Rect2, firing: bool) -> void:
		if _target != box or _target_firing != firing:
			_target = box
			_target_firing = firing
			queue_redraw()

	func _stir(r: Rect2) -> void:
		if r.has_area():
			_stirred.append(r)

	# The layer's order (priority, then rows from the bottom up, then the name), starting from the last pass's: it is
	# nearly always still sorted. A plate whose place in the order changed looks for its seat again.
	func _rank_plates(band: float) -> void:
		if band == _ranked_band and _same_ranking(band):
			return
		_ranked_band = band
		for p: Plate in plates.values():
			p._placed_turn = layout_passes if p.wanted else -1
		var kept: Array[Plate] = []
		for i in _ranked.size():
			var p = _ranked[i]
			if is_instance_valid(p) and p._placed_turn == layout_passes:
				kept.append(p)
				p._placed_turn = -2
				continue
			_stir(_ranked_seats[i])
			_stir(_ranked_hulls[i])
			if is_instance_valid(p):
				p._placed_seated = false
		for id: String in plates:
			var p: Plate = plates[id]
			if p._placed_turn == layout_passes:
				p._placed_id = id
				p._placed_seated = false
				p._placed_rect = Rect2()    # its seat and hull are new to the others, wherever they were last
				p._placed_avoid = Rect2()
				kept.append(p)
		_ranked = kept.duplicate()
		_ranked_hulls.resize(kept.size())
		_hulls.clear()
		for i in kept.size():
			var p := kept[i]
			var row := roundi(p.anchor.y / band)
			p._placed_row = row
			p._placed_priority = p.priority
			var j := i
			while j > 0:
				var q := _ranked[j - 1]
				if q.priority > p.priority or (q.priority == p.priority and (q._placed_row > row
						or (q._placed_row == row and q._placed_id.naturalnocasecmp_to(p._placed_id) < 0))):
					break
				_ranked[j] = q
				j -= 1
			_ranked[j] = p
		# Every plate inside the reordered span may have other plates ahead of it now, even one still at its old index.
		var first := 0
		var last := kept.size() - 1
		while first <= last and _ranked[first] == kept[first]:
			first += 1
		while last > first and _ranked[last] == kept[last]:
			last -= 1
		for i in kept.size():
			var p := _ranked[i]
			if i >= first and i <= last:
				p._placed_seated = false
			if p.avoid != p._placed_avoid:
				_stir(p._placed_avoid)
				_stir(p.avoid)
				p._placed_avoid = p.avoid
			_ranked_hulls[i] = p.avoid
			if p.avoid.has_area():
				_hulls.append(p.avoid)

	# The usual pass: the same plates in the same rows. Only the hulls that moved are noted.
	func _same_ranking(band: float) -> bool:
		var count := 0
		for p: Plate in plates.values():
			if p.wanted:
				count += 1
		if count != _ranked.size():
			return false
		for i in count:
			var p = _ranked[i]
			if not is_instance_valid(p) or not p.wanted or plates.get(p._placed_id) != p or p.priority != p._placed_priority \
					or (p.anchor != p._placed_anchor and roundi(p.anchor.y / band) != p._placed_row):
				return false
		_hulls.clear()
		for i in count:
			var p := _ranked[i]
			var hull := p.avoid
			if hull != p._placed_avoid:
				_stir(p._placed_avoid)
				_stir(hull)
				p._placed_avoid = hull
				_ranked_hulls[i] = hull
			if hull.has_area():
				_hulls.append(hull)
		return true

	# ship_plate_layer.gd _nearby() and _slide(): outward from the ship on four sides, three offsets each.
	func _find_seat(p: Plate, area: Rect2, gap: float) -> Rect2:
		var size := p.size
		var anchor := p.anchor
		var home := Rect2(anchor - size * 0.5, size)
		p._placed_reach = home
		if size.x > area.size.x or size.y > area.size.y:
			return Rect2()
		# Only what stands near the ship can be in the way, unless a slot slides out of this window.
		var window := (home.merge(p.avoid) if p.avoid.has_area() else home).grow_individual(
			size.x + gap * 4.0, size.y + gap * 4.0, size.x + gap * 4.0, size.y + gap * 4.0)
		_near.clear()
		for r in _taken:
			if window.intersects(r):
				_near.append(r)
		for r in _hulls:
			if window.intersects(r):
				_near.append(r)
		var reach := home
		var best := Rect2()
		var best_cost := INF
		for side in 4:
			var axis := 1 if side < 2 else 0
			var across := 1 - axis
			var sign_dir := _DIRS[side][axis]
			for offset: float in _OFFSETS:
				var at := home.position
				at[axis] += sign_dir * (size[axis] * 0.5 + gap)
				at[across] += offset * size[across]
				at = at.clamp(area.position, area.end - size)
				var r := Rect2(at, size)
				var cost := INF
				while area.encloses(r):
					cost = (anchor - anchor.clamp(r.position, r.end)).length() + absf(r.get_center()[across] - anchor[across]) * 0.25
					if cost >= best_cost:
						break
					var padded := r.grow(gap - 0.01)
					if not window.encloses(padded):
						window = EVERYWHERE
						_near.assign(_taken)
						_near.append_array(_hulls)
					reach = reach.merge(padded)
					var edge := r.position[axis]
					for other in _near:
						if padded.intersects(other):
							if sign_dir < 0.0:
								edge = minf(edge, other.position[axis] - r.size[axis] - gap)
							else:
								edge = maxf(edge, other.end[axis] + gap)
					if edge == r.position[axis]:
						best = r
						best_cost = cost
						break
					r.position[axis] = edge
				if side == 0 and offset == 0.0 and best.has_area() and best.position.is_equal_approx(at):
					p._placed_reach = reach.grow(1.0)
					return best
		p._placed_reach = reach.grow(1.0)
		return best


var floats_root: Control
var plates: Dictionary:
	get:
		return plates_root.plates
var plates_hidden: int:
	get:
		return plates_root.hidden_count
var tipcard: PanelContainer
var endcard: PanelContainer
var end_block: Control
var _end_first: Button = null   # the end card's first button, for the keyboard trap (issue 1559 item 13)
var _banner_t := 0.0
var _banner_dur := 0.0
var toast_lbl: Label
var _toast_t := 0.0
var legend: PanelContainer
var legend_open := false
var _legend := {}                   # {title, desc, rows: [[name, colour, effect]]}

var ledger                          # the H8 split-corner deck and fleet rail (ledger.gd): what the player sees
var _deck_word_halo: Control = null
var _deck_word_halo_box: StyleBoxFlat = null
var _deck_word_halo_k := -1.0
var _deck_word_halo_rects: Array[Rect2] = []
var target_card: TargetCard         # the H6-B hover readout and pinned target card (target_card.gd)
const CommsBanner := preload("res://ui/battle/comms_banner.gd")
var comms: CommsBanner
var comms_still := false
var cinematic := false              # issue 4407: Cinematic view is on (set_cinematic_mode); never saved
var _edge_layer: Control
var _edge_guides: Array[Dictionary] = []
var _log_lines: Array = []          # the log as plain lines, for the sheet's last three
var ask_panel: Control              # issue 529: the sheet while a tree prompt is open in it, else null
var ask_key := ""

var _panel_info := {}               # the last ship info (set_panel)
var _round := 1
var _blockers_buf: Array[Rect2] = []
var _blockers_rev := 0
var _lb_simple := false
var _lb_k := -1.0
var _lb_ledger_on := false
var _lb_ledger_rev := -1
var _lb_ledger_ref: Variant = null
var target_card_anchor_searches := 0
var target_card_hull_searches := 0
var target_card_anchor_recomputes := 0
var _defer_tc_anchor := false
var _in_layout := false
var _tc_search_frame := -1
var _tc_scales := Vector2(-1.0, -1.0)
var _tc_key_cur: Array[int] = []
var _tc_key_last: Array[int] = []
var _tc_panels_buf: Array = []
var _tc_last_pin_pos := Vector2.INF
var _tc_last_hov_pos := Vector2.INF


func _ready() -> void:
	layer = 10
	visibility_changed.connect(func():
		if not visible: set_wave_marks({}); _sync_boss_focus())
	font = GS.sheet_body()
	font_semi = GS.sheet_medium()
	font_name = GS.sheet_name()
	k = scale_for(get_viewport().get_visible_rect().size)
	_scaled_fonts()
	_built_vs = get_viewport().get_visible_rect().size
	_build_all()


# the UI scale for a window: the one shared law (godot/ui/ui_scale.gd, ui_spec.md section 4)
static func scale_for(vs: Vector2) -> float:
	return UiScale.k_for(vs)


var _built_vs := Vector2.ZERO       # the window size the HUD was built for
var _resize_t := -1.0               # counts down to a rebuild after the window size changes
var _last := {}                     # the last call of each setter, replayed after a rebuild


# The stage keeps the layout, fonts and its existing signal wiring. Clear only the contents a fight filled.
func reset_encounter() -> void:
	hide_end()
	hide_menu()
	hide_tipcard()
	hide_ask()
	loading(false)
	if cinematic:
		set_cinematic_mode(false)
	if bool(_last.get("letterbox", false)):
		letterbox(false)
	_watch_hot = false
	set_watch({})
	set_plan({})
	_last.clear()
	_rows = []
	_info = {}
	_card_info = {}
	_panel_info = {}
	_phase_kind = ""
	_round = 1
	log_open = false
	_log_follow_folded = false
	_log_lines.clear()
	log_text.clear()
	log_panel.hide()
	root.move_child(log_panel, maxi(ledger.get_index(), target_card.get_index()) + 1)
	_log_bar()
	ledger.reset_encounter()   # keeps ledger.deck_collapsed: the H8-1 / H8-5 choice is the player's setting, not the battle's
	# PR 3386 merge-order note (issues 3350 / 3370): the next battle starts with no H6-B pin, hover or called-shot pick
	if target_card != null:
		target_card.unpin()
	invalidate_target_card_anchor_cache()
	ledger.log_follow_folded = false
	ledger.log_collapsed = log_collapsed
	legend_open = false
	_legend = {}
	_draw_legend()
	tip.hide()
	dtip.hide()
	_tip_at = Vector2.ZERO
	aichip.hide()
	banner_lbl.text = ""
	banner_lbl.modulate.a = 0.0
	_banner_t = 0.0
	_banner_dur = 0.0
	toast_lbl.text = ""
	toast_lbl.modulate.a = 0.0
	_toast_t = 0.0
	set_edge_guides([])
	set_wave_marks({})
	comms.clear()
	_lb_simple = false
	_lb_ledger_rev = -1
	_lb_ledger_ref = null
	plates_root.reset_encounter()
	for f in floats_root.get_children():
		f.hide()
		f.queue_free()
	_resize_t = -1.0
	if get_viewport().get_visible_rect().size != _built_vs or absf(scale_for(_built_vs) - k) >= 0.004:
		_rebuild()


func _build_all() -> void:
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = _theme()
	add_child(root)
	_edge_layer = Control.new()
	_edge_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_edge_layer)
	_edge_layer.draw.connect(_draw_edge_guides)
	# Issue 3999: the world marks sit over the board and under the ship plates, so a plate's name is never crossed.
	_wave_layer = Control.new()
	_wave_layer.name = "WaveMarks"
	_wave_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_wave_layer)
	_wave_layer.draw.connect(_draw_wave_marks)
	boss_focus = BossFocus.new(); root.add_child(boss_focus)
	if plates_root == null:
		plates_root = PlatePack.new()
	root.add_child(plates_root)
	if floats_root == null:
		floats_root = Control.new()
		floats_root.set_anchors_preset(Control.PRESET_FULL_RECT)
		floats_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(floats_root)
	_build_log()
	_build_ledger()
	_build_target_card()
	_build_banner()
	_build_watch()
	plan_card = BattlePlanCard.new()
	plan_card.name = "BattlePlan"
	plan_card.hide()
	root.add_child(plan_card)
	plan_card.close_requested.connect(_close_plan)
	plan_card.mouse_entered.connect(func() -> void:
		_hide_tips()
		clear_hover_ship()
		ui_hover_entered.emit())
	threat_pill.pressed.connect(_toggle_plan)
	_build_chip()
	_build_legend()
	_build_tip()
	if comms == null:
		comms = CommsBanner.new()
		comms.name = "TurnCorner"
	else:
		# Keep the active line and backlog when a scale change replaces the HUD root.
		comms.get_parent().remove_child(comms)
	root.add_child(comms)
	# the full log (L) sits over the sheet's corner and the H6-B card; the banner, toasts, tips and dialogs over everything
	if log_open:
		_raise_log()
	else:
		root.move_child(log_panel, maxi(ledger.get_index(), target_card.get_index()) + 1)


# the orders sheet: every setter hands it its data (ledger.gd lays it out and draws it)
func _build_ledger() -> void:
	_deck_word_halo = Control.new()
	_deck_word_halo.name = "DeckWordHalo"
	_deck_word_halo.set_anchors_preset(Control.PRESET_FULL_RECT)
	_deck_word_halo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_deck_word_halo.focus_mode = Control.FOCUS_NONE
	_deck_word_halo.draw.connect(_draw_deck_word_halo)
	root.add_child(_deck_word_halo)
	ledger = Ledger.new()
	ledger.name = "ledger"
	ledger.k = k
	root.add_child(ledger)
	ledger.draw.connect(_sync_deck_word_halo)
	ledger.log_lines = _log_lines
	ledger.log_enabled = log_enabled
	ledger.log_collapsed = log_collapsed or _log_follow_folded
	ledger.log_follow_folded = _log_follow_folded
	ledger.deck_collapsed = deck_collapsed
	ledger.act.connect(func(n: String, arg: Variant) -> void:
		if n == "plan":
			_toggle_plan()
			return
		# Opening the Log always puts the plan away (issue 4830), whether the player, the plan or the pinned card had folded it.
		var opens: bool = n == "log_collapse" and (log_collapsed or ledger.plan_folds_log or ledger.pin_log_open)
		if opens or (ledger.plan_compact and n == "deck_collapse"):
			if plan_card.visible: _close_plan()
			if not (deck_collapsed if n == "deck_collapse" else log_collapsed): return
		action.emit(n, arg))
	ledger.hover_tip.connect(_ledger_tip)
	# Issue 3999: hovering a weapon row is a look, never an action (action plays the click sound and acts), so it has its own
	# signal.
	ledger.weapon_hover.connect(func(wi: int) -> void: weapon_hover.emit(wi))
	# the board's hover tip belongs to the board: it goes when the pointer comes onto the sheet (the board gets no motion there)
	ledger.mouse_entered.connect(func() -> void:
		tip.visible = false
		clear_hover_ship()
		ui_hover_entered.emit())


func _build_target_card() -> void:
	target_card = TargetCard.new()
	target_card.name = "H6BTargetCard"
	target_card.k = k
	root.add_child(target_card)
	target_card.close_requested.connect(func(id: String) -> void: action.emit("close_target", id))
	target_card.called_selected.connect(func(sec: String) -> void: action.emit("called", sec))
	target_card.weapon_toggled.connect(func(wi: int) -> void: action.emit("toggle_weapon", wi))
	target_card.weapon_hover.connect(func(wi: int) -> void: weapon_hover.emit(wi))
	target_card.confirm_requested.connect(func() -> void: action.emit("confirm", target_card.pinned_id))
	target_card.hover_tip.connect(_ledger_tip)
	target_card.pinned_card.mouse_entered.connect(func() -> void: ui_hover_entered.emit())
	target_card.pin_changed.connect(func(on: bool) -> void:
		ledger.target_pinned = on
		ledger.pin_log_open = false
		ledger.mark())


# The window changed size: build every part again at the new scale and put back what each part showed. The battle log's
# text, floating callouts, plates and dialogs move across as they are.
func _rebuild() -> void:
	var vs := get_viewport().get_visible_rect().size
	_built_vs = vs
	var nk := scale_for(vs)
	if root == null:
		return
	if absf(nk - k) < 0.004:
		var was_in_layout := _in_layout
		_in_layout = true
		_layout_panels()
		_in_layout = was_in_layout
		var was_deferred := _defer_tc_anchor
		_defer_tc_anchor = true
		rescaled.emit()
		_defer_tc_anchor = was_deferred
		_layout()
		return
	var keep := {
		"banner": banner_lbl.text, "banner_col": banner_lbl.get_theme_color("font_color"), "banner_a": banner_lbl.modulate.a,
		"toast": toast_lbl.text, "toast_a": toast_lbl.modulate.a,
		"tip": tip_text.text if tip != null and tip.visible and tip_text != null and tip_text.visible else ""}
	var fleet_page: int = ledger.fleet_page
	var fleet_id: String = ledger._fleet_id
	var fleet_folded: bool = ledger.fleet_collapsed
	var keep_pin := target_card.pinned_data.duplicate(true) if target_card != null and target_card.is_pinned() else {}
	var keep_pin_at := target_card.pinned_anchor if target_card != null else Vector2.ZERO
	var keep_pin_box := target_card.pinned_ship_rect if target_card != null else Rect2()
	var keep_hov := target_card.hover_data.duplicate(true) if target_card != null and not target_card.hover_data.is_empty() else {}
	var keep_hov_at := target_card.hover_anchor if target_card != null else Vector2.ZERO
	var keep_hov_box := target_card.hovered_ship_rect if target_card != null else Rect2()
	# N5 (#282): a rebuild while the menu is open keeps its keyboard row. Read the row before the menu is thrown away.
	var keep_row := -1
	if menu != null and is_instance_valid(menu):
		var mfo := get_viewport().gui_get_focus_owner()
		if mfo != null and menu.is_ancestor_of(mfo): keep_row = maxi(0, mfo.get_index() - 1)
	var had_kb := is_key_bindings_open()
	var kb_rm := _kb_rm
	var kb_changed := _kb_on_changed
	var kb_close := _kb_on_close
	key_bindings_drawer = null
	plates_root.get_parent().remove_child(plates_root)
	floats_root.get_parent().remove_child(floats_root)
	log_text.get_parent().remove_child(log_text)
	# Battle owns the deployment grid as a sibling above the opaque ledger.
	# Replace the root in its original slot without detaching any live overlays.
	var root_index := root.get_index()
	remove_child(root)
	root.queue_free()
	menu = null
	menu_block = null
	menu_tag = ""
	endcard = null
	end_block = null
	tipcard = null
	bars = []
	load_cover = null
	ask_panel = null
	_deck_word_halo = null
	_deck_word_halo_rects.clear()
	k = nk
	_watch_hot = false
	_tip_card_data = {}
	_lb_simple = false
	_lb_ledger_rev = -1
	_lb_ledger_ref = null
	_tc_key_last.clear()
	_defer_tc_anchor = true
	_scaled_fonts()
	_build_all()
	move_child(root, root_index)
	ledger.fleet_page = fleet_page
	ledger._fleet_id = fleet_id
	ledger.fleet_collapsed = fleet_folded
	for key in ["set_crest", "set_info", "set_command", "set_top", "set_roster", "set_hunter", "set_plan", "set_watch", "set_panel", "set_target", "set_legend", "set_chip", "set_phase", "set_card", "set_retreat", "set_playing"]:
		if _last.has(key):
			callv(key, _last[key])
	if not keep_pin.is_empty():
		pin_target(keep_pin, keep_pin_at, keep_pin_box)
	if not keep_hov.is_empty():
		set_hover_ship(keep_hov, keep_hov_at, keep_hov_box)
	if _last.has("show_tipcard"):
		callv("show_tipcard", _last["show_tipcard"])
	if _last.has("show_end"):
		callv("show_end", _last["show_end"])
	if _last.has("show_menu"):
		var sm: Array = _last["show_menu"]
		show_menu(sm[0], sm[1], keep_row, str(sm[2]) if sm.size() > 2 else "", str(sm[3]) if sm.size() > 3 else "")
	_hold_card()   # the pause menu lives outside this root: it is still up after the rebuild
	if had_kb:
		open_key_bindings(kb_rm, kb_changed, kb_close)
	if _last.has("show_ask"):
		var sa: Array = _last["show_ask"]
		ask_panel = null   # the old sheet went with the old root
		ask_key = ""
		show_ask(sa[0])
	if bool(_last.get("letterbox", false)):
		letterbox(true)
	elif cinematic:
		_sync_panels()
	_sync_board_layers()
	if bool(_last.get("loading", false)):
		loading(true)
	banner_lbl.text = keep["banner"]
	banner_lbl.add_theme_color_override("font_color", keep["banner_col"])
	banner_lbl.modulate.a = keep["banner_a"]
	if banner_lbl.text != "":
		_fit_banner()   # issue 1559 item 29: the banner keeps its fitted size at the new scale
	if str(keep["tip"]) != "":
		show_tip(str(keep["tip"]), get_viewport().get_mouse_position())   # and the hover tip that was up stays up
	toast_lbl.text = keep["toast"]
	toast_lbl.modulate.a = keep["toast_a"]
	print("[hud] rebuilt for %d x %d (scale %.3f)" % [int(vs.x), int(vs.y), k])
	rescaled.emit()
	_defer_tc_anchor = false
	_layout()


# the faces whose letter spacing follows the UI scale (Lime Tactical type, glass_shell.gd): made again on a rebuild
func _scaled_fonts() -> void:
	font_goth = GS.display(k)
	font_caps = GS.caps(k)
	font_act = GS.action_font(k)
	font_num = GS.num()
	font_num_b = GS.num_bold()


func s(v: float) -> int:
	return int(round(v * k))


# the battle theme: the shared theme (glass_shell.gd make_theme, focus ring included) in the orders sheet faces, with the
# sheet's plain buttons: words only, ember while the pointer is on them; no fill, no edge, square (R176)
func _theme() -> Theme:
	var th := GS.make_theme(k, font, font_semi, 17)
	th.default_font_size = s(17)
	var plain := GS.flat(Color(0, 0, 0, 0), 10.0, 5.0, k)
	for st in ["normal", "hover", "pressed", "disabled"]:
		th.set_stylebox(st, "Button", plain)
	th.set_color("font_color", "Button", S_TEXT)
	th.set_color("font_hover_color", "Button", S_EMBER)
	th.set_color("font_pressed_color", "Button", S_EMBER)
	th.set_color("font_focus_color", "Button", S_TEXT)
	th.set_color("font_hover_pressed_color", "Button", S_EMBER)
	th.set_color("font_disabled_color", "Button", S_TEXT2)
	th.set_color("font_color", "Label", S_TEXT)
	th.set_color("default_color", "RichTextLabel", S_TEXT)
	th.set_stylebox("panel", "TooltipPanel", _tipbox())
	th.set_color("font_color", "TooltipLabel", S_TEXT)
	# AC5 (UI audit, ui_spec.md 6.2): the focus ring comes from the theme alone (glass_shell.gd focus_ring via make_theme),
	# one source for every screen (#314 check condition 4). Only the menu and the end card take keyboard focus (_button
	# keys); the board-time buttons stay out of it because Space, Enter and Tab belong to the battle there (F1 key scheme).
	th.set_font_size("font_size", "Button", s(19))
	th.set_font_size("normal_font_size", "RichTextLabel", s(18))
	th.set_font_size("bold_font_size", "RichTextLabel", s(18))
	th.set_font_size("font_size", "TooltipLabel", s(18))
	return th


# Hover tips, the full log, the terrain key and the tip card: the console's own steel frame (issue 4302).
func _tipbox(pad_x := 14.0, pad_y := 10.0) -> StyleBox:
	var box := Kit.frame_box(Kit.UTILITY, k)
	box.content_margin_left = s(pad_x)
	box.content_margin_right = s(pad_x)
	box.content_margin_top = s(pad_y)
	box.content_margin_bottom = s(pad_y)
	return box


# the HUD's palette translation: the battle still writes some of its words in the previous build's colours (bbcode and
# Color arguments). Lime and the old amber become the ember, the old shield cyan becomes Glacier (shield readouts only),
# every other old colour one of the three text strengths. Nothing lime reaches the screen.
const BB_MAP := {"#ffb23e": "#ff8a3a", "#4fc4ff": "#92b8e8", "#9fe2ff": "#92b8e8",
	"#a7b09d": "#c4beb0", "#7c8674": "#969084", "#e8eee0": "#f0eade", "#c4a4ff": "#f0eade", "#8d86a0": "#c4beb0",
	"#52f0c4": "#f0eade", "#59d6a8": "#f0eade", "#ffad3b": "#f0eade", "#ff8a72": "#f0eade", "#ff8a6a": "#f0eade",
	"#9fd4ff": "#f0eade", "#7fc4ff": "#f0eade", "#f08a4b": "#f0eade", "#f0c58b": "#c4beb0", "#d9f78a": "#f0eade"}


static func recol(t: String) -> String:
	var o := t
	for c in BB_MAP:
		o = o.replace("color=" + c, "color=" + str(BB_MAP[c]))
	return o


static func col_of(c: Color) -> Color:
	var h := "#" + c.to_html(false)
	if BB_MAP.has(h):
		return Color(str(BB_MAP[h]))
	if c.is_equal_approx(GILT) or c.is_equal_approx(Color(0.78, 0.96, 0.23)):
		return S_EMBER
	return c


# plain words over the scene: the map's dark halo, no strip (ui_style.md 3, the orders sheet exception)
func _halo(l: Label) -> void:
	l.add_theme_color_override("font_outline_color", Color(GS.HALO, 0.92))
	l.add_theme_constant_override("outline_size", maxi(3, s(6)))
	l.add_theme_stylebox_override("normal", StyleBoxEmpty.new())


# Issue 5369: tight halo rects behind ledger's unbacked board-floating right-deck words.
func deck_word_halo_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	if ledger == null or not is_instance_valid(ledger) or not ledger.visible or ledger.modulate.a <= 0.01:
		return out
	if cinematic or bool(_last.get("letterbox", false)):
		return out
	ledger.ensure_layout()
	var pad_x := float(s(4))
	var pad_y := float(s(2))
	var vs := root.get_viewport_rect().size if root != null and is_instance_valid(root) else Vector2.ZERO
	var bounds := Rect2(Vector2.ZERO, vs)
	for it_v in ledger.items:
		if not (it_v is Dictionary):
			continue
		var it: Dictionary = it_v
		if not bool(it.get("edge", false)) or not DECK_WORD_HALO_ROLES.has(str(it.get("role", ""))):
			continue
		var r: Rect2 = ledger.item_rect(it)
		if not r.has_area():
			continue
		var hr := r.grow_individual(pad_x, pad_y, pad_x, pad_y)
		if bounds.has_area():
			hr = hr.intersection(bounds)
		if hr.has_area():
			out.append(hr)
	return out


func _sync_deck_word_halo() -> void:
	if _deck_word_halo == null or not is_instance_valid(_deck_word_halo):
		return
	var next := deck_word_halo_rects()
	if next != _deck_word_halo_rects:
		_deck_word_halo_rects = next
		_deck_word_halo.queue_redraw()


func _draw_deck_word_halo() -> void:
	if _deck_word_halo == null or not is_instance_valid(_deck_word_halo) or _deck_word_halo_rects.is_empty():
		return
	if _deck_word_halo_box == null or not is_equal_approx(_deck_word_halo_k, k):
		_deck_word_halo_k = k
		var box := StyleBoxFlat.new()
		box.bg_color = Color(GS.HALO, DECK_WORD_HALO_A)
		box.set_corner_radius_all(maxi(2, s(4)))
		box.shadow_color = Color(GS.HALO, DECK_WORD_HALO_SHADOW_A)
		box.shadow_size = maxi(2, s(4))
		box.shadow_offset = Vector2.ZERO
		_deck_word_halo_box = box
	for hr: Rect2 in _deck_word_halo_rects:
		_deck_word_halo.draw_style_box(_deck_word_halo_box, hr)


func _label(txt: String, size := 17, col := BONE, f: Font = null) -> Label:
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size", s(size))
	l.add_theme_color_override("font_color", col)
	if f != null:
		l.add_theme_font_override("font", f)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


# keys: the button takes keyboard focus (Tab, the arrows, Enter or Space press it). Only for the menu and the end card,
# where the battle's own keys are not in play; everywhere else Space, Enter and Tab drive the battle (ui_spec.md 6.2).
func _button(txt: String, act: String, arg: Variant = null, primary := false, keys := false) -> Button:
	var b := Button.new()
	b.text = txt
	OrdersKit.show_title_case(b)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.focus_mode = Control.FOCUS_ALL if keys else Control.FOCUS_NONE
	if primary:
		# Primary dialog action on the locked UI-F2 Dual-Cap Obsidian CTA bar with crisp white text.
		var bx := GS.sheet_jump_boxes(k)
		for st in ["normal", "hover", "pressed", "disabled"]:
			b.add_theme_stylebox_override(st, bx[st])
		var ink := Color("#ffffff")
		b.add_theme_color_override("font_color", ink)
		b.add_theme_color_override("font_focus_color", ink)
		b.add_theme_color_override("font_hover_color", ink)
		b.add_theme_color_override("font_pressed_color", ink)
		b.add_theme_color_override("font_hover_pressed_color", ink)
		b.add_theme_font_override("font", font_semi)
	b.pressed.connect(func() -> void: action.emit(act, arg))
	H5.wire_button_offset(b, k)
	return b


# ---------------------------------------------------------------- the setters the battle calls (data goes to the sheet)

# the admiral's crest is not part of E1 LEDGER (the admiral's name is in the Command line); kept for the battle's call
func set_crest(_tex: Texture2D, _tip: String) -> void:
	_last["set_crest"] = [_tex, _tip]


# The action is a once-per-battle Command, not a point counter.
func set_command(label: String, ready: bool, available := false, armed := false, tip := "", reserve := false) -> void:
	_last["set_command"] = [label, ready, available, armed, tip, reserve]
	ledger.cmd = {"label": label, "id": label, "ready": ready, "available": available, "active": armed, "tip": tip, "reserve": reserve}
	ledger.mark()


func set_top(round_n: int, turn: String, objective: String, end_text: String, end_on: bool, speed_fast: bool, threat_on: bool, objective_rule := "") -> void:
	_last["set_top"] = [round_n, turn, objective, end_text, end_on, speed_fast, threat_on, objective_rule]
	ledger.top = {"round": round_n, "turn": turn, "objective": objective, "objective_rule": objective_rule, "end_text": end_text, "end_on": end_on}
	_sync_log_close_tip()
	ledger.mark()
	_round = round_n


# what the battle knows beyond the rows: the enemy's faction, its ship count, the run's Heat level
# info: {foe_name, foe_ships, heat (-1 hides the gauge), heat_tip}
func set_info(info: Dictionary) -> void:
	_last["set_info"] = [info]
	_info = info
	ledger.info = info
	ledger.mark()


# Retreat on the sheet: on when it can be used, off (dimmed) while it cannot
func set_retreat(on: bool, off: bool) -> void:
	_last["set_retreat"] = [on, off]
	ledger.retreat = {"on": on, "off": off}
	ledger.mark()


func set_roster(rows: Array) -> void:
	_last["set_roster"] = [rows]
	_rows = rows
	ledger.rows = rows
	ledger.mark()
	# rows: [{id, name, cls, hp, maxHp, sh: [4], shMax, status, sel, done, flag, new, danger}]


func _rich(bb: String, size := 17) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.text = bb
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_theme_font_size_override("normal_font_size", s(size))
	r.add_theme_font_size_override("bold_font_size", s(size))
	r.add_theme_font_size_override("mono_font_size", s(size))
	return r


# --- Hunter: who leads the enemy, what he adapted to, what you have found out about him
# info: {name, title, ship, flee, tex, adapted: [[name, effect, why]], weak: [[name, effect]], state ("" | fled | destroyed)}
func set_hunter(info: Dictionary) -> void:
	_last["set_hunter"] = [info]
	ledger.hunter = info
	ledger.mark()


# Issue 4799: what the enemy flagship is about to do (threat_watch.gd read()), {} for nothing. Only a threat that was not there
# before fades in: a new round, another ship picked or a new UI scale changes the pill at once.
func set_watch(info: Dictionary) -> void:
	var before: Array = _last.get("set_watch", [{}])
	_last["set_watch"] = [info]
	threat_pill.info = info
	if (before[0] as Dictionary).is_empty() and not info.is_empty():
		threat_pill.arrive(comms_still)
	_seat_watch()
	if _watch_hot:
		_say_watch()


# --- the ship that is up (or the one you inspect): name, class and captain, hull, shields, armour, move, turns
# issue 1708 (Ryan, Nov 22): the bottom sheet hides while an event plays and comes back when it ends
func set_playing(on: bool) -> void:
	_last["set_playing"] = [on]
	if ledger.playing == on:
		return
	ledger.playing = on
	ledger.mark()
	if on and target_card != null:
		target_card.clear_hover()
	_sync_boss_focus()


func set_panel(info: Dictionary) -> void:
	_last["set_panel"] = [info]
	_panel_info = info
	ledger.ship = info
	ledger.detail_bb = recol(_detail_bb(info)) if not info.is_empty() else ""
	ledger.mark()


func update_enemy_turn_hull(id: String, hp: float, shields: float) -> void:
	if _phase_kind == "enemy" and _panel_info.get("id", "") == id:
		_panel_info["hp"] = hp
		_panel_info["shp"] = shields
		ledger.mark()


func _detail_bb(info: Dictionary) -> String:
	var bb := "[b]%s[/b]  [color=#a7b09d]%s[/color]" % [str(info.get("name", "")), str(info.get("cls", ""))]
	if str(info.get("captain", "")) != "":
		bb += "\n" + str(info["captain"])
	bb += "\n" + str(info.get("stats", ""))
	if info.get("secs") is Array and not (info["secs"] as Array).is_empty():
		var parts := PackedStringArray()
		for sc in info["secs"]:
			parts.append("%s %d/%d" % [str(sc[0]), int(sc[1]), int(sc[2])])
		bb += "\n[color=#a7b09d]Sections:[/color] " + ", ".join(parts)
	for loss in info.get("section_losses", PackedStringArray()):
		bb += "\n" + loss
	if str(info.get("note", "")) != "":
		bb += "\n" + str(info["note"])
	for ex in info.get("extra", []):
		bb += "\n[b]%s[/b]\n%s" % [str(ex[0]), str(ex[1])]
	if info.get("side", "") == "player":
		# On hover the section headings separate the groups without blank lines.
		bb += "\n[font_size=%d]%s[/font_size]" % [s(17), keys_text().replace("\n\n", "\n")]
	return bb


# the ship's "more on hover" layer (the sheet shows it on hover over the ship's name; tools call this to show it at once)
func _show_dtip() -> void:
	if _panel_info.is_empty():
		return
	ledger.ensure_layout()
	_ledger_tip(recol(_detail_bb(_panel_info)), ledger.sheet_r.position + Vector2(s(Ledger.MARGIN), s(28)))


func keys_text(_unused: Variant = null) -> String:
	# Inherit the current font size so a Controls page restored after resize scales with the menu.
	var k_confirm := KeyBindings.confirm_keys()
	var k_end := KeyBindings.end_ship_keys()
	var k_next := KeyBindings.key_label(&"vs_next_ship")
	var k_undo := KeyBindings.key_label(&"vs_undo")
	var k_tl := KeyBindings.key_label(&"vs_turn_left")
	var k_tr := KeyBindings.key_label(&"vs_turn_right")
	var k_cmd := KeyBindings.key_label(&"vs_command")
	var k_brace := KeyBindings.key_label(&"vs_brace")
	var k_ab := KeyBindings.key_label(&"vs_ability")
	var k_ram := KeyBindings.key_label(&"vs_ram")
	var k_top := KeyBindings.key_label(&"vs_cam_topdown")
	var k_focus := KeyBindings.key_label(&"vs_cam_focus")
	var k_reset := KeyBindings.key_label(&"vs_cam_reset")
	var k_skip := KeyBindings.key_label(&"vs_cam_skip")
	var k_threat := KeyBindings.key_label(&"vs_threat_map")
	var k_arcs := KeyBindings.key_label(&"vs_firing_arcs")
	var k_grid := KeyBindings.key_label(&"vs_tactical_grid")
	var k_log := KeyBindings.key_label(&"vs_battle_log")
	var k_cine := KeyBindings.key_label(&"vs_cinematic_mode")
	return "\n".join([
		"[b][color=#ff8a3a]Planning[/color][/b]",
		"Click a blue hex to move the ghost. Click an enemy to aim.",
		"[b]%s[/b] plays the plan. So does clicking the planned hex or the aimed enemy again." % k_confirm,
		"Click weapon rows to toggle individual guns in the volley. Click [b]PROW[/b], [b]MID[/b] or [b]ENG[/b] to call a shot.",
		"[b]%s[/b] / [b]%s[/b] turn    %s pick a weapon    [b]%s[/b] Command" % [k_tl, k_tr, KeyBindings.weapon_keys_bbcode(), k_cmd],
		"[b]%s[/b] brace    [b]%s[/b] ship ability    [b]%s[/b] ram" % [k_brace, k_ab, k_ram],
		"[b]%s[/b] undo a step or the last move or turn before firing." % k_undo,
		"[b]Esc[/b] or quick right-click clear plan    [b]%s[/b] end ship when nothing is planned    [b]%s[/b] next ship" % [k_end, k_next],
		"",
		"[b][color=#ff8a3a]Camera[/color][/b]",
		"[b]%s[/b] or left-drag pan    Right-drag orbit    Wheel zoom" % KeyBindings.pan_keys_summary(),
		"[b]%s[/b] top-down    [b]%s[/b] focus    [b]%s[/b] reset view    [b]%s[/b] Cinematic view" % [k_top, k_focus, k_reset, k_cine],
		"[b]%s[/b] skip similar cut-ins or enemy follow for this battle." % k_skip,
		"",
		"[b][color=#ff8a3a]Utility[/color][/b]",
		"[b]%s[/b] threat map    [b]%s[/b] firing arcs    [b]%s[/b] tactical grid    [b]%s[/b] full log" % [k_threat, k_arcs, k_grid, k_log],
		"[b]%s[/b] speed up the enemy turn." % k_confirm
	])




# --- Target: the enemy you aim at (or hover), with what the volley is expected to take, hatched and labelled expected
# Side coverage is hover detail; the standing preview reads the two pooled damage amounts.
func set_target(info: Dictionary) -> void:
	_last["set_target"] = [info]
	ledger.target = info
	ledger.mark()
	if target_card != null and target_card.is_pinned():
		var tid := str(info.get("id", ""))
		if tid != "" and tid == target_card.pinned_id:
			_sync_target_card_dock()
			target_card.set_pinned_ship(info, target_card.pinned_anchor, target_card.pinned_ship_rect, false)
			update_target_card_anchors()


# ---------------------------------------------------------------- H6-B hover readout & pinned target card (R570)

# Issue 4269: the pinned card's seat comes from the deck's layout, also while the deck steps aside for a playing event, so
# the card stays on the baseline from the click to the volley.
func _sync_target_card_dock() -> void:
	if target_card == null or ledger == null:
		return
	ledger.ensure_layout()
	var shown: bool = ledger.is_visible_in_tree() and ledger.modulate.a > 0.5 and not ledger.playing
	target_card.over_ruler = ledger.range_deck
	target_card.set_dock(ledger.dock_slot, ledger.orders_r if shown else Rect2(), ledger.dock_raised, ledger.dock_room())
	# The deck makes room for the card: the fleet rail ends above one on the raised seat, the Log clears its top, the Ship
	# Card beside it takes its height (issue 4407), and the wide form's own gun rows replace the deck's (issue 4302). The
	# seat never depends on the card's height or form, so one more layout settles it.
	if target_card.is_pinned() and (target_card.pinned_card.size.y != ledger.dock_card_h or target_card.wide != ledger.target_wide):
		ledger.dock_card_h = target_card.pinned_card.size.y
		ledger.target_wide = target_card.wide
		ledger.mark()
		ledger.ensure_layout()
		target_card.set_dock(ledger.dock_slot, ledger.orders_r if shown else Rect2(), ledger.dock_raised, ledger.dock_room())
	if target_card.pinned_card != null and target_card.pinned_card.visible:
		var seat := target_card._dock_position(target_card.pinned_card.size)
		if target_card.pinned_card.position != seat:
			target_card.pinned_card.position = seat
			target_card._sync_hover()


func set_hover_ship(info: Dictionary, anchor: Vector2, ship_box := Rect2()) -> void:
	if target_card == null:
		return
	var hid := str(info.get("id", ""))
	if info.is_empty() or bool(_last.get("letterbox", false)) or cinematic or is_instance_valid(endcard) or ledger.playing or _menu_up() \
			or (hid != "" and hid == target_card.pinned_id and info.get("verb") not in TargetCard.ORDER_VERBS) \
			or target_card.is_pointer_over_card():
		target_card.clear_hover()
		return
	if tip != null:
		tip.visible = false
	_sync_target_card_dock()
	target_card.set_hover_ship(info, anchor, ship_box, false)
	update_target_card_anchors()


func clear_hover_ship() -> void:
	if target_card != null:
		target_card.clear_hover()


func pin_target(info: Dictionary, anchor: Vector2, ship_box := Rect2()) -> void:
	if target_card == null:
		return
	if info.is_empty():
		unpin_target()
		return
	if tip != null:
		tip.visible = false
	if dtip != null:
		dtip.visible = false
	_sync_target_card_dock()
	target_card.set_pinned_ship(info, anchor, ship_box, false)
	update_target_card_anchors()
	if dtip != null and dtip.visible: _place_dtip()   # a gun under a still pointer says its new odds again, so its hover makes way for the card


func unpin_target() -> void:
	if target_card != null:
		target_card.unpin()


func pinned_target_id() -> String:
	return target_card.pinned_id if target_card != null else ""


func is_target_pinned() -> bool:
	return target_card != null and target_card.is_pinned()


## H6-B ship click toggle: clicking a new ship pins its card (replacing any previous card);
## clicking it again commits an aimed volley or closes an inspection.
func click_ship(info: Dictionary, anchor: Vector2, ship_box := Rect2()) -> bool:
	if target_card == null:
		return false
	var uid := str(info.get("id", ""))
	if uid != "" and uid == target_card.pinned_id:
		if target_card.has_fire_plan():
			action.emit("confirm", uid)
			return target_card.is_pinned()
		unpin_target()
		return false
	pin_target(info, anchor, ship_box)
	return target_card.is_pinned()


func set_plan(spec: Dictionary) -> void:
	_last["set_plan"] = [spec]
	_plan_spec = spec
	var boss := str(spec.name) if spec.get("kind") == &"boss" else ""
	if ledger.boss_name != boss:
		ledger.boss_name = boss
		ledger.mark()
	if spec.is_empty():
		_plan_open = false
	_sync_plan()
	_sync_boss_focus()


func _toggle_plan() -> void:
	if _plan_spec.is_empty() or _menu_up() or is_key_bindings_open(): return
	if plan_card.visible:
		_close_plan()
		return
	_plan_open = true
	if _full_log_visible(): toggle_log()
	_hide_tips()
	_layout()


func _close_plan() -> void:
	_plan_open = false
	for entry in [threat_pill, ledger]:
		if entry.has_focus(): entry.release_focus()
	_sync_plan()


func _show_threats() -> bool:
	return not cinematic and not bool(_last.get("letterbox", false)) and not is_instance_valid(endcard) and ledger.ask.get("kind") != "skill_target"


func _sync_plan() -> void:
	if not is_instance_valid(plan_card): return
	var allowed := _show_threats()
	ledger.focus_mode = Control.FOCUS_ALL if allowed and not _plan_spec.is_empty() else Control.FOCUS_NONE
	var show_plan := _plan_open and allowed and not _full_log_visible()
	if show_plan and plan_card.spec != _plan_spec:
		plan_card.setup_spec(_plan_spec, k)
	plan_card.visible = show_plan
	if not show_plan: plan_card.hot = false
	if not plan_card.visible and ledger.plan_bottom > 0:
		ledger.plan_bottom = 0
		ledger.mark()


func _plan_rect() -> Rect2:
	return plan_card.get_global_rect() if is_instance_valid(plan_card) and plan_card.is_visible_in_tree() else Rect2()


func handle_escape() -> bool:
	if is_instance_valid(plan_card) and plan_card.visible:
		_close_plan()
		return true
	if target_card != null and target_card.is_pinned():
		unpin_target()
		return true
	return false


func handle_empty_click(p: Vector2) -> bool:
	if target_card != null and target_card.is_pinned() and not over_ui(p):
		unpin_target()
		return true
	return false


func invalidate_target_card_anchor_cache() -> void:
	_tc_key_last.clear()
	if is_instance_valid(target_card): target_card._place_key_last.clear()


func update_target_card_anchors(pinned_at := Vector2.INF, hovered_at := Vector2.INF, pinned_box := Rect2(), hovered_box := Rect2()) -> void:
	if target_card == null or not root:
		return
	if not target_card.is_pinned() and target_card.hover_data.is_empty():
		return
	# Issue 3999 (hybrid, from Arm B): the hover readout keeps off the planned spot too (target_card keep_spot), so its
	# ghost and the exposure tag beside it stay in view at every UI scale and deck size.
	target_card.keep_spot = wave_ghost_box()
	target_card.sync_anchor_inputs(pinned_at, hovered_at, pinned_box, hovered_box)
	if _defer_tc_anchor:
		_sync_target_card_dock()
		return
	if not _in_layout:
		var view_vs := get_viewport().get_visible_rect().size
		if view_vs != _built_vs and (Engine.get_process_frames() < 30 or (_resize_t >= 0.0 and _resize_t <= maxf(get_process_delta_time(), 1.0 / 60.0))):
			_resize_t = -1.0
			var old_card := target_card
			_rebuild()
			if target_card != old_card: return
		_in_layout = true
		_layout_panels()
		_in_layout = false
	var panels := _tc_panels_buf
	panels.clear()
	_append_target_card_blockers(panels)
	var vs := root.get_viewport_rect().size
	var place_ok := target_card.anchor_place_usable(panels, vs)
	_tc_key_cur.assign(target_card._place_key_cur)
	var pin_vis := target_card.pinned_card != null and target_card.pinned_card.visible
	var hov_vis := target_card.hover_pill != null and target_card.hover_pill.visible
	var has_plates := is_instance_valid(plates_root)
	_tc_key_cur.append(1 if has_plates else 0)
	if hov_vis and has_plates:
		var count_idx := _tc_key_cur.size()
		_tc_key_cur.append(0)
		var hull_count := 0
		for plate in plates_root.plates.values():
			if plate.wanted and plate.avoid.has_area():
				TargetCard.append_rect_key(_tc_key_cur, plate.avoid)
				hull_count += 1
		_tc_key_cur[count_idx] = hull_count
	var scales := Vector2(k, target_card.k)
	if place_ok and not _tc_key_last.is_empty() and scales == _tc_scales and _tc_key_cur == _tc_key_last \
			and (not pin_vis or target_card.pinned_card.position == _tc_last_pin_pos) \
			and (not hov_vis or target_card.hover_pill.position == _tc_last_hov_pos):
		return
	target_card_anchor_recomputes += 1
	var before := target_card.anchor_search_count
	target_card.place(panels, vs)
	var searched := target_card.anchor_search_count > before
	if searched: target_card_anchor_searches += 1
	if searched: _tc_search_frame = Engine.get_process_frames()
	_tc_key_last.assign(_tc_key_cur)
	_tc_scales = scales
	_tc_last_pin_pos = target_card.pinned_card.position if pin_vis else Vector2.INF
	_tc_last_hov_pos = target_card.hover_pill.position if hov_vis else Vector2.INF
	if not is_instance_valid(plates_root): return
	# Issue 4269: the pinned card is docked and never moves. Only the hover readout tries other hull-safe positions,
	# without feeding every ship through its expanding panel candidate list.
	var pill := target_card.hover_rect()
	if not pill.has_area(): return
	var avoid := panels.duplicate()
	plates_root.append_hulls(avoid)
	if target_card.keep_spot.has_area(): avoid.append(target_card.keep_spot)
	var bounds := Rect2(Vector2.ZERO, vs).grow(-s(10))
	var room := float(s(4))
	var pin := target_card.pinned_rect()
	if pin.has_area(): avoid.append(pin)
	if _tip_cover(pill.grow(room), avoid) > 0:
		target_card_hull_searches += 1
		if not searched: target_card_anchor_searches += 1
		_tc_search_frame = Engine.get_process_frames()
		var at := clear_tip_position(pill.position, pill.size, bounds, avoid, room)
		if at.is_finite():
			target_card.hover_pill.position = at
			_tc_last_hov_pos = at
			target_card.queue_redraw()


func _append_target_card_blockers(out: Array) -> void:
	if ledger != null and ledger.is_visible_in_tree() and ledger.modulate.a > 0.5:
		ledger.ensure_layout()
		out.append_array(ledger.blockers)
	if log_panel != null and is_instance_valid(log_panel) and log_panel.is_visible_in_tree():
		out.append(log_panel.get_global_rect())
	if tipcard != null and is_instance_valid(tipcard) and tipcard.is_visible_in_tree():
		out.append(tipcard.get_global_rect())
	if legend != null and is_instance_valid(legend) and legend.is_visible_in_tree():
		out.append(legend.get_global_rect())
	for p in bars:
		if p != null and is_instance_valid(p) and (p as Control).is_visible_in_tree():
			out.append((p as Control).get_global_rect())
	if is_instance_valid(comms) and comms.is_visible_in_tree() and comms.modulate.a > 0.5:
		out.append(comms.get_global_rect())
	if watch_rect().has_area():
		out.append(watch_rect())
	if is_instance_valid(plan_card) and plan_card.visible:
		out.append(_plan_rect())


func _append_hud_blockers(out: Array) -> void:
	_append_target_card_blockers(out)
	if target_card != null and is_instance_valid(target_card) and target_card.is_visible_in_tree() and target_card.modulate.a > 0.5:
		if target_card.pinned_card != null and target_card.pinned_card.visible:
			out.append(target_card.pinned_card.get_global_rect())
		if target_card.hover_pill != null and target_card.hover_pill.visible:
			out.append(target_card.hover_pill.get_global_rect())


func _target_card_blockers() -> Array:
	var out: Array = []
	_append_target_card_blockers(out)
	return out


# ---------------------------------------------------------------- 1 Move and 3 End (from the activation card)
# The card's data (battle.gd _card_info) is split across the blocks: the Move step and its plan go in 1 Move, the Fire
# step's state heads 2 Fire, the hint goes to the block of the step you are on, and Next ship and End ship sit in 3 End.
# info: {name, cls, flag, tag, more, steps: [{n, label, detail, st}], hint, buttons: [{text, act, arg, on, primary, big, tip}]}

func set_card(info: Dictionary) -> void:
	_last["set_card"] = [info]
	ledger.card = info
	ledger.mark()


# ---------------------------------------------------------------- log ticker, banner, tip, chip, hint

func _build_log() -> void:
	# L opens the full history. The shelf's separate ticker only shows recent outcomes.
	log_panel = PanelContainer.new()
	log_panel.name = "full_log"
	log_panel.add_theme_stylebox_override("panel", _tipbox(16, 12))
	log_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	log_panel.anchor_left = 1.0
	log_panel.anchor_right = 1.0
	log_panel.anchor_top = 1.0
	log_panel.anchor_bottom = 1.0
	log_panel.visible = _full_log_visible()
	root.add_child(log_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", s(8))
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	log_panel.add_child(v)
	var hh := HBoxContainer.new()
	hh.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ht := _label("Battle log", 19, S_TEXT, font_semi)
	ht.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hh.add_child(ht)
	_log_close_btn = _button("Close", "log")
	_sync_log_close_tip()
	hh.add_child(_log_close_btn)
	v.add_child(hh)
	if log_text != null and is_instance_valid(log_text):   # a rebuild keeps the log's text
		_log_text_style()
		v.add_child(log_text)
		_log_bar()
		return
	log_text = RichTextLabel.new()
	log_text.bbcode_enabled = true
	log_text.scroll_following = true
	log_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_text_style()
	v.add_child(log_text)
	_log_bar()


func _log_text_style() -> void:
	log_text.add_theme_font_override("normal_font", font)
	log_text.add_theme_font_override("bold_font", font_semi)
	log_text.add_theme_font_size_override("normal_font_size", s(18))
	log_text.add_theme_font_size_override("bold_font_size", s(18))
	log_text.add_theme_constant_override("line_separation", s(4))


# the scroll bar shows only when the full log is open
func _log_bar() -> void:
	var sb := log_text.get_v_scroll_bar()
	sb.self_modulate.a = 1.0 if log_open else 0.0
	sb.mouse_filter = Control.MOUSE_FILTER_STOP if log_open else Control.MOUSE_FILTER_IGNORE


func _sync_log_close_tip() -> void:
	if _log_close_btn != null and is_instance_valid(_log_close_btn):
		_log_close_btn.tooltip_text = "Close the full battle log (%s)" % KeyBindings.key_label(&"vs_battle_log")


# History covers the terrain key, including after a resize or follow mode.
func _raise_log() -> void:
	log_panel.move_to_front()
	for c in [end_block, endcard, menu_block, menu, key_bindings_drawer]:
		if is_instance_valid(c):
			c.move_to_front()


func toggle_log() -> void:
	if _log_follow_folded:
		return
	log_open = not log_open
	_sync_plan()
	log_panel.visible = _full_log_visible()
	if log_open:
		_sync_log_close_tip()
		_raise_log()
	_layout_log()
	_log_bar()
	log_text.scroll_to_line(maxi(0, log_text.get_line_count() - 1))


func set_log_preferences(enabled: bool, collapsed: bool) -> void:
	if log_enabled == enabled and log_collapsed == collapsed:
		return
	log_enabled = enabled
	log_collapsed = collapsed
	if ledger != null:
		ledger.log_enabled = enabled
		ledger.log_collapsed = collapsed or _log_follow_folded
		ledger.mark()


func set_deck_collapsed(collapsed: bool) -> void:
	if deck_collapsed == collapsed and (ledger == null or ledger.deck_collapsed == collapsed):
		return
	deck_collapsed = collapsed
	if ledger != null:
		ledger.deck_collapsed = collapsed
		ledger.mark()
	if root != null:
		_layout()


func _full_log_visible() -> bool:
	return log_open and not _log_follow_folded and not cinematic and not is_instance_valid(endcard) and not bool(_last.get("letterbox", false))


# Follow changes what is on screen, not the player's Log settings or open full history.
func fold_log_for_follow(on: bool) -> void:
	if _log_follow_folded == on:
		return
	_log_follow_folded = on
	if ledger != null:
		ledger.log_follow_folded = on
		ledger.log_collapsed = log_collapsed or on
		ledger.mark()
	if log_panel != null:
		log_panel.visible = _full_log_visible()
		if log_panel.visible:
			_raise_log()
		_layout()


# Issue 4596 (Ryan's pick 10A): the band the ledger's corners stand on, for the parts this file hangs off the same edges (the
# Log panel, the terrain key, the tip card). One rule, in ledger.gd, so the two files cannot disagree.
func _safe_band() -> Vector2:
	return Ledger.safe_band(root.get_viewport_rect().size, k)


func _layout_log() -> void:
	if not log_open:
		return
	ledger.ensure_layout()
	var vs := root.get_viewport_rect().size
	var right_top: float = ledger.right_deck_top()
	var bottom: float = minf(ledger.sheet_r.position.y, right_top) - s(Ledger.LOG_GAP)
	var h := minf(vs.y * 0.54, maxf(float(s(140)), bottom - s(154)))
	var safe := _safe_band()
	log_panel.offset_right = safe.y - s(Ledger.MARGIN) - vs.x
	log_panel.offset_left = log_panel.offset_right - minf(s(LOG_W), (safe.y - safe.x) * 0.75)
	if ledger.range_deck and target_card.is_pinned():   # the enemy card stands beside it over the deck
		log_panel.offset_left = maxf(log_panel.offset_left, target_card.pinned_rect().end.x + s(10) - vs.x)
	log_panel.offset_bottom = bottom - vs.y
	log_panel.offset_top = bottom - h - vs.y


# the log in the sheet's strengths: your side and the story in TEXT, the enemy and the system in TEXT2 (no colour codes
# for shield or hull damage: the words say it)
const LOG_COL := {"p": "#f0eade", "e": "#c4beb0", "s": "#f0eade", "x": "#c4beb0", "ember": "#f0eade"}


func add_log(m: String, c: String) -> void:
	var txt := m.replace("[", "(").replace("]", ")")
	var col: String = LOG_COL.get(c, "#f0eade")
	log_text.append_text("[color=#969084]R%d[/color]  [color=%s]%s[/color]\n" % [_round, col, txt])
	# Drop the oldest from the view only. Each entry ends in a newline, which leaves one empty paragraph after the last
	# entry, so 200 entries are 201 paragraphs. The rules log array is never touched here.
	while log_text.get_paragraph_count() > LOG_VIEW_MAX + 1:
		log_text.remove_paragraph(0)
	_log_lines.append(txt)
	if _log_lines.size() > LOG_VIEW_MAX:
		_log_lines = _log_lines.slice(_log_lines.size() - LOG_VIEW_MAX)
	if ledger != null:
		ledger.log_lines = _log_lines
		ledger.mark()


func _build_banner() -> void:
	# the banner ("Round 2", "Victory", a Command's name): a name in Big Shoulders over the scene with the dark halo
	banner_lbl = _label("", 46, S_TEXT, font_name)
	banner_lbl.set_anchors_preset(Control.PRESET_CENTER)
	banner_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_lbl.grow_horizontal = Control.GROW_DIRECTION_BOTH
	banner_lbl.grow_vertical = Control.GROW_DIRECTION_BOTH
	_halo(banner_lbl)
	banner_lbl.add_theme_constant_override("outline_size", maxi(4, s(12)))
	banner_lbl.modulate.a = 0.0
	root.add_child(banner_lbl)
	toast_lbl = _label("", 19, S_TEXT, font_semi)
	toast_lbl.set_anchors_preset(Control.PRESET_CENTER_TOP)
	toast_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_lbl.grow_horizontal = Control.GROW_DIRECTION_BOTH
	toast_lbl.offset_top = s(124)
	toast_lbl.offset_bottom = s(150)
	_halo(toast_lbl)
	toast_lbl.modulate.a = 0.0
	root.add_child(toast_lbl)


# ---------------------------------------------------------------- the boss warning pill (issue 4799)

func _build_watch() -> void:
	threat_pill = ThreatPill.new()
	threat_pill.name = "ThreatPill"
	threat_pill.visible = false
	root.add_child(threat_pill)
	threat_pill.mouse_entered.connect(func() -> void:   # as on the ledger: what the board said goes
		tip.visible = false
		clear_hover_ship()
		ui_hover_entered.emit()
		_watch_hot = true
		_say_watch())
	threat_pill.mouse_exited.connect(func() -> void:
		_watch_hot = false
		_say_watch())
	threat_pill.focus_entered.connect(_sync_boss_focus)
	threat_pill.focus_exited.connect(_sync_boss_focus)

func _sync_boss_focus() -> void:
	if not is_instance_valid(boss_focus) or ledger == null: return
	var on: bool = visible and root != null and root.is_visible_in_tree() and is_instance_valid(threat_pill) and threat_pill.visible and (_watch_hot or threat_pill.has_focus()) and _show_threats() and not _menu_up() and not is_key_bindings_open() and not bool(_last.get("loading", false)) and not ledger.playing and _phase_kind == "player"
	if not on: boss_focus.clear(); return
	var blockers: Array = hud_blockers()
	if is_instance_valid(dtip) and dtip.is_visible_in_tree(): blockers.append(dtip.get_global_rect())
	boss_focus.sync(threat_pill.info, _plan_spec, get_parent(), plates_root, blockers, root.get_viewport_rect().size, k)


func _say_watch() -> void:
	_ledger_tip(threat_pill.words() if _watch_hot else "", threat_pill.position + Vector2(0.0, threat_pill.size.y - s(20)))
	_sync_boss_focus()


# The pill's place on the screen, Rect2() while it is not on show.
func watch_rect() -> Rect2:
	return threat_pill.get_global_rect() if is_instance_valid(threat_pill) and threat_pill.is_visible_in_tree() else Rect2()


# What stands at the top centre starts under the pill while it shows.
func _under_watch(y: float) -> float:
	return maxf(y, watch_rect().end.y + float(s(8)))


# Centred on the top line, between the two corners. A window with no room for it there gives it the nearest clear place under both.
# A cut-in, Cinematic view and a result put it away with the rest of the HUD.
func _seat_watch() -> void:
	_sync_plan()
	threat_pill.visible = not threat_pill.info.is_empty() and _show_threats()
	_sync_boss_focus()
	if not threat_pill.visible:
		return
	_sync_target_card_dock()   # the enemy card moves with the deck, and the pill keeps off where it stands now
	var gap := float(s(8))
	var view := Rect2(Vector2.ZERO, root.get_viewport_rect().size).grow(-gap)
	var row := Rect2(0.0, ledger.menu_r.position.y if ledger.menu_r.has_area() else float(s(18)), view.end.x, float(s(ThreatPill.TALL)))
	var pin := target_card.pinned_rect()
	var panels: Array = (ledger.blockers + [pin]).filter(func(r: Rect2) -> bool: return r.has_area())
	var left := view.position.x
	var right := view.end.x
	for r: Rect2 in panels:
		if r.grow(gap).intersects(row):
			if r.get_center().x < view.get_center().x:
				left = maxf(left, r.end.x + gap)
			else:
				right = minf(right, r.position.x - gap)
	var corners := Rect2(0.0, 0.0, view.end.x, maxf(maxf(ledger.turn_r.end.y, ledger.menu_r.end.y), ledger.foe_r.end.y))
	var second_row := view.size.x
	if pin.has_area() and threat_pill.info.has("cannon"):
		# Swap axes to measure the widest clear seat below the corners at the pill's fixed height.
		var swap := func(r: Rect2) -> Rect2: return Rect2(r.position.y, r.position.x, r.size.y, r.size.x)
		second_row = clear_height(row.size.y, swap.call(view), (panels + [corners]).map(swap), gap)
	if threat_pill.fit(k, right - left, second_row):
		threat_pill.position = Vector2(clampf(view.get_center().x - threat_pill.size.x * 0.5, left, right - threat_pill.size.x), row.position.y).round()
		return
	var home := Vector2(view.get_center().x - threat_pill.size.x * 0.5, corners.end.y + gap)
	var at := clear_tip_position(home, threat_pill.size, view, panels + [corners], gap)
	if not at.is_finite():
		at = clear_tip_position(home, threat_pill.size, view.grow(gap), panels, s(6))
	threat_pill.position = (at if at.is_finite() else home).round()


func banner(text: String, col := BONE, dur := 0.9) -> void:
	banner_lbl.text = text.to_upper()
	var c := col_of(col)
	_fit_banner()
	banner_lbl.add_theme_color_override("font_color", S_EMBER if c == S_EMBER else S_TEXT)
	_banner_t = 0.0
	_banner_dur = dur
	if comms_still:
		banner_lbl.modulate.a = 1.0


func toast(text: String) -> void:
	toast_lbl.text = text
	_toast_t = 2.6 if text != "" else 0.0
	if text == "":
		toast_lbl.modulate.a = 0.0
	elif root != null:
		# issue 1559 item 29: placed now, so a new toast never draws one frame at the old toast's spot
		toast_lbl.modulate.a = 1.0 if comms_still else maxf(toast_lbl.modulate.a, 0.01)
		_layout()


# the banner's size: as large as fits the clear part (kept across a HUD rebuild, issue 1559 item 29)
func _fit_banner() -> void:
	banner_lbl.add_theme_font_size_override("font_size", maxi(s(28), Brand.fit_size(banner_lbl.text, font_name, s(64), _column().y - _column().x - s(80))))


func _build_tip() -> void:
	tip = PanelContainer.new()
	tip.add_theme_stylebox_override("panel", _tipbox())
	tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tip.visible = false
	tip_text = RichTextLabel.new()
	tip_text.bbcode_enabled = true
	tip_text.fit_content = true
	tip_text.scroll_active = false
	tip_text.custom_minimum_size = Vector2(s(340), 0)
	tip_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tip_text.add_theme_font_size_override("normal_font_size", s(18))
	tip_text.add_theme_font_size_override("bold_font_size", s(18))
	tip.add_child(tip_text)
	tip_card = HoverMiniCard.new(); tip_card.hide(); tip.add_child(tip_card)
	tip.visibility_changed.connect(func() -> void:
		if not tip.visible and (not _tip_card_data.is_empty() or (tip_card != null and tip_card.visible)): hide_tip())
	root.add_child(tip)
	# the sheet's hover layer: what moved off the sheet (the captain, armour, evasion and turns behind the ship's name; a
	# gun's damage and cost; the target's shields; the Hunter; the keys)
	dtip = PanelContainer.new()
	dtip.add_theme_stylebox_override("panel", _tipbox(16, 12))
	dtip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dtip.visible = false
	dtip_text = RichTextLabel.new()
	dtip_text.bbcode_enabled = true
	dtip_text.fit_content = true
	dtip_text.scroll_active = false
	dtip_text.custom_minimum_size = Vector2(s(420), 0)
	dtip_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dtip_text.add_theme_font_size_override("normal_font_size", s(18))
	dtip_text.add_theme_font_size_override("bold_font_size", s(18))
	dtip.add_child(dtip_text)
	dtip_gun = WeaponCard.new()
	dtip_gun.hide()
	dtip.add_child(dtip_gun)
	root.add_child(dtip)
	_tip_vp = Vector2.ZERO
	_dtip_vp = Vector2.ZERO


# Keep detail tips off the controls and off any pinned H6-B target card. Shelf tips open upward; corner tips face the board.
func _ledger_tip(t: String, at: Vector2, gun := {}) -> void:
	if t == "" or bool(_last.get("letterbox", false)) or cinematic or _menu_up():
		dtip.visible = false
		return
	var vs := root.get_viewport_rect().size
	var bb: String = recol(t)
	if dtip_text.text != bb or _dtip_vp != vs:
		_show_gun({})   # the words are fitted in their own box, also where a gun's card then covers them
		_fit_hover(dtip, dtip_text, bb, 420)
		_dtip_vp = vs
	elif not dtip.visible and dtip_text.scroll_active:
		dtip_text.scroll_to_line(0)
	_dtip_at = at
	dtip.visible = true
	_show_gun(gun)
	_place_dtip()
	if tipcard != null and is_instance_valid(tipcard) and tipcard.visible and tipcard.get_global_rect().intersects(dtip.get_global_rect()):
		dtip.visible = false


# Which of its two children the hover shows: a gun's card at this width, or the words with no gun.
func _show_gun(gun: Dictionary, width := WeaponCard.WIDTH) -> void:
	var on := not gun.is_empty()
	if on:
		dtip_gun.setup(gun, k, width * k)
	if dtip_gun.visible != on:
		dtip.add_theme_stylebox_override("panel", _tipbox(0, 0) if on else _tipbox(16, 12))
	dtip_gun.visible = on
	dtip_text.visible = not on
	dtip.reset_size()


func _place_dtip() -> void:
	ledger.ensure_layout()
	var vs := root.get_viewport_rect().size
	var pad := float(s(8))
	var gap := float(s(10))
	var max_x := maxf(pad, vs.x - dtip.size.x - pad)
	var max_y := maxf(pad, vs.y - dtip.size.y - pad)
	var p: Vector2
	var right_top: float = ledger.right_deck_top()
	if _dtip_at.x >= vs.x * 0.5 and _dtip_at.y >= right_top:
		var top_y: float = right_top
		if ledger.log_r.has_area() and _dtip_at.x + dtip.size.x > ledger.log_r.position.x:
			top_y = minf(top_y, ledger.log_r.position.y)
		p = Vector2(_dtip_at.x, top_y - dtip.size.y - gap)
	elif _dtip_at.y >= ledger.sheet_r.position.y:
		p = Vector2(_dtip_at.x, ledger.sheet_r.position.y - dtip.size.y - gap)
		if ledger.log_r.has_area() and p.x + dtip.size.x > ledger.log_r.position.x:
			p.y = minf(p.y, ledger.log_r.position.y - dtip.size.y - gap)
	elif _dtip_at.x < vs.x * 0.5:
		p = _dtip_at + Vector2(s(20), s(28))
	else:
		p = Vector2(_dtip_at.x - dtip.size.x - s(16), _dtip_at.y - s(6))
	p = p.clamp(Vector2.ONE * pad, Vector2(max_x, max_y)).round()
	var avoid := hud_blockers()
	if is_instance_valid(plates_root):
		plates_root.append_hulls(avoid)
		avoid.append_array(plates_root.visible_rects())
	var keep := wave_ghost_box()
	if keep.has_area(): avoid.append(keep)
	if ledger.range_deck: avoid.append(ledger.sheet_r)
	var room := float(s(4))
	var bounds := Rect2(Vector2.ONE * pad, vs - Vector2.ONE * pad * 2)
	var placed := clear_tip_position(p, dtip.size, bounds, avoid, room)
	if not placed.is_finite() and dtip_gun.visible:   # a drawn card cannot scroll, so it narrows once and then stays away
		_show_gun(dtip_gun.spec, WeaponCard.NARROW)
		placed = clear_tip_position(p, dtip.size, bounds, avoid, room)
	elif not placed.is_finite():
		# Large ship sheets can fill the whole viewport. Keep their existing wheel
		# route and fit a bounded reading window into the remaining clear space.
		var padding := dtip.get_theme_stylebox("panel").get_minimum_size()
		# Over the range deck's band the free board is wide and short, so a wide window comes first: it can show the whole card.
		var tall: float = (ledger.sheet_r.position.y - 2.0 * pad - padding.y) / k
		var windows := [Vector2(760, tall), Vector2(640, tall), Vector2(420, tall), Vector2(420, 240)] if ledger.range_deck else []
		var least := dtip_text.custom_minimum_size
		for window: Vector2 in windows + [Vector2(420, 120), Vector2(320, 120), Vector2(240, 120)]:
			var extent := Vector2(minf(s(window.x), bounds.size.x - padding.x), s(window.y))
			dtip_text.custom_minimum_size.x = extent.x
			dtip_text.size.x = extent.x
			extent.y = minf(extent.y, dtip_text.get_content_height())
			placed = clear_tip_position(p, extent + padding, bounds, avoid, room)
			if not placed.is_finite(): continue
			dtip_text.scroll_active = dtip_text.get_content_height() > extent.y
			dtip_text.fit_content = not dtip_text.scroll_active
			dtip_text.custom_minimum_size = extent
			dtip_text.size = extent
			dtip.reset_size()
			break
		if not placed.is_finite(): dtip_text.custom_minimum_size = least   # nothing fitted, so the next hover starts from its own width
	if placed.is_finite(): dtip.position = placed
	else: dtip.hide()


# A nearest free rectangle touches an obstacle edge, the screen margin or
# the preferred coordinate on each axis. Test edges before giving up.
static func clear_tip_position(preferred: Vector2, size: Vector2, bounds: Rect2, avoid: Array, room: float) -> Vector2:
	if size.x > bounds.size.x or size.y > bounds.size.y: return Vector2.INF
	var xs := [preferred.x, bounds.position.x, bounds.end.x - size.x]
	var ys := [preferred.y, bounds.position.y, bounds.end.y - size.y]
	for rect: Rect2 in avoid:
		xs.append(floorf(rect.position.x - size.x - room))
		xs.append(ceilf(rect.end.x + room))
		ys.append(floorf(rect.position.y - size.y - room))
		ys.append(ceilf(rect.end.y + room))
	var best := Vector2.INF
	var cost := INF
	for x: float in xs:
		if x < bounds.position.x or x + size.x > bounds.end.x: continue
		for y: float in ys:
			if y < bounds.position.y or y + size.y > bounds.end.y: continue
			var at := Vector2(x, y)
			var d := preferred.distance_squared_to(at)
			if d >= cost: continue
			var free := true
			var padded := Rect2(at, size).grow(room)
			for b: Rect2 in avoid:
				if padded.intersects(b):
					free = false
					break
			if free:
				if d == 0: return at
				best = at
				cost = d
	return best


func hide_tip() -> void:
	_tip_card_data = {}; _tip_vp = Vector2.ZERO
	if tip_card != null: tip_card.clear(); tip_card.hide()
	if tip_text != null: tip_text.scroll_active = false; tip_text.fit_content = true; tip_text.custom_minimum_size.y = 0; tip_text.get_v_scroll_bar().value = 0.0
	if tip != null and tip.visible: tip.visible = false
func show_tip(bb: String, at: Vector2) -> void: show_tip_card(bb, at, {})
func show_tip_card(bb: String, at: Vector2, card: Dictionary) -> void:
	if tip == null or root == null: return
	if (bb == "" and card.is_empty()) or bool(_last.get("letterbox", false)) or cinematic or is_instance_valid(endcard) or _menu_up(): hide_tip(); return
	var vs := root.get_viewport_rect().size
	if not card.is_empty() and tip_card != null and tip_card.setup(card, k, minf(float(s(HoverMiniCard.WIDTH)), maxf(float(s(220)), vs.x - tip.get_theme_stylebox("panel").get_minimum_size().x - float(s(20)))), self):
		_tip_card_data = card.duplicate(true); tip_text.scroll_active = false; tip_text.fit_content = true; tip_text.custom_minimum_size.y = 0; tip_text.get_v_scroll_bar().value = 0.0; tip_text.text = ""; tip_text.visible = false; tip_card.visible = true; _tip_vp = vs; tip.visible = true; tip.reset_size(); _tip_at = at; _place_tip(); return
	if bb == "": hide_tip(); return
	_tip_card_data = {}
	if tip_card != null: tip_card.clear(); tip_card.hide()
	var rb := recol(bb)
	if not tip_text.visible or tip_text.text != rb or _tip_vp != vs: tip_text.visible = true; _fit_hover(tip, tip_text, rb, 340); _tip_vp = vs
	elif not tip.visible and tip_text.scroll_active: tip_text.scroll_to_line(0)
	tip.visible = true; tip.reset_size(); _tip_at = at; _place_tip()
func _refit_hovers() -> void:
	if root == null: return
	var vs := root.get_viewport_rect().size
	if dtip != null and dtip.visible and dtip_text != null and dtip_text.text != "" and _dtip_vp != vs: _ledger_tip(dtip_text.text, _dtip_at, dtip_gun.spec if dtip_gun.visible else {})
	if tip != null and tip.visible and _tip_vp != vs:
		if tip_card != null and tip_card.visible: show_tip_card("", _tip_at, _tip_card_data)
		elif tip_text != null and tip_text.text != "": _fit_hover(tip, tip_text, tip_text.text, 340); _tip_vp = vs; tip.reset_size(); _place_tip()


func _input(e: InputEvent) -> void:
	if not (e is InputEventMouseButton):
		return
	var mb := e as InputEventMouseButton
	if not mb.pressed or (mb.button_index != MOUSE_BUTTON_WHEEL_UP and mb.button_index != MOUSE_BUTTON_WHEEL_DOWN):
		return
	if is_instance_valid(menu) or is_instance_valid(endcard) or is_key_bindings_open() or log_open:
		return
	if ledger != null and not ledger.playing \
		and int(ledger.fleet_fit.get("pages", 1)) > 1 \
		and ledger.rail_r.has_point(mb.position) \
		and not (ledger.range_deck and dtip.visible and dtip_text.visible and dtip_text.scroll_active):
		return   # the wheel pages the fleet, but over a ship whose card is too long to show whole it scrolls the card
	var dir := -1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1
	if dtip != null and dtip.visible and dtip_text != null and dtip_text.visible and dtip_text.scroll_active:
		if _scroll_tip(dtip_text, dir):
			get_viewport().set_input_as_handled()
			return
	if tip != null and tip.visible and tip_text != null and tip_text.visible and tip_text.scroll_active:
		if _scroll_tip(tip_text, dir):
			get_viewport().set_input_as_handled()


func _scroll_tip(label: RichTextLabel, dir: int) -> bool:
	if label == null or not label.scroll_active:
		return false
	var bar: VScrollBar = label.get_v_scroll_bar()
	if bar == null or bar.max_value <= bar.page:
		return false
	var step: float = maxf(float(s(48)), bar.page * 0.25)
	var max_scroll: float = maxf(0.0, bar.max_value - bar.page)
	bar.value = clampf(bar.value + float(dir) * step, 0.0, max_scroll)
	return true


# Let long forecasts and the ship's controls use more width before they reach the shelf.
func _fit_hover(panel: PanelContainer, label: RichTextLabel, bb: String, preferred: int) -> void:
	var padding: Vector2 = panel.get_theme_stylebox("panel").get_minimum_size()
	var vs := root.get_viewport_rect().size
	var available: Vector2 = vs - padding - Vector2.ONE * s(20)
	# H8 deck: a tip opens above the ship card's top edge (the corner decks are the bottom blockers), with its margins
	ledger.ensure_layout()
	var deck_top: float = ledger.sheet_r.position.y if ledger.sheet_r.has_area() else vs.y - s(Ledger.SHELF_H + Ledger.DECK_BOTTOM_PAD)
	available.y = minf(available.y, deck_top - padding.y - s(20))
	if panel == dtip and ledger.range_deck:   # a ship's card opens over its tile, so it stands between the turn plate and the deck
		available.y = minf(available.y, deck_top - ledger.turn_r.end.y - padding.y - s(24))
	label.fit_content = true
	label.scroll_active = false
	label.custom_minimum_size.y = 0
	label.text = bb
	for width: int in [preferred, 560, 760, 960]:
		label.custom_minimum_size.x = minf(s(width), available.x)
		label.size.x = label.custom_minimum_size.x
		if label.get_content_height() <= available.y or label.size.x >= available.x:
			break
	if label.get_content_height() > available.y:
		label.custom_minimum_size.x = available.x
		label.size.x = available.x
	if label.get_content_height() > available.y:
		var max_h: float = maxf(float(s(120)), available.y)
		label.fit_content = false
		label.scroll_active = true
		label.custom_minimum_size.y = max_h
		label.size.y = max_h
		label.scroll_to_line(0)


var _tip_at := Vector2.ZERO
var _tip_vp := Vector2.ZERO
var _dtip_at := Vector2.ZERO
var _dtip_vp := Vector2.ZERO


# the hover tip beside the cursor, kept inside the middle column (never over the fleet list or the shell) and off the
# log, the strip, the unacted set and the tip card (it moves above whichever it would cover, or below when no room)
func _place_tip() -> void:
	var vs := root.get_viewport_rect().size
	var col := _column()
	_refit(tip)
	var w := tip.size.x
	var h := tip.size.y
	var gap := float(s(8))
	var t := float(s(8))
	ledger.ensure_layout()
	var low: float = ledger.sheet_r.position.y - h - gap
	var avoid: Array = ledger.blockers.duplicate()
	var si := avoid.find(ledger.sheet_r)
	if si >= 0:
		avoid.remove_at(si)   # issue 1708: no sheet blocker while an event plays
	for c in [log_panel, tipcard, legend, aichip, threat_pill, plan_card]:
		if c != null and is_instance_valid(c) and c.visible and c.modulate.a >= 0.01:
			avoid.append(c.get_global_rect())
	# issue 3225 item 1: the ship plates on show are blockers too, so the tip never covers one
	if plates_root != null and is_instance_valid(plates_root) and plates_root.visible:
		avoid.append_array(plates_root.visible_rects())
	# issue 3350 / 3370 (R570): never draw the KEEL hover tip on top of the H6-B target card or hover readout. The card's
	# rects join the blockers, so tip_spot also tries just left and right of it; if no clear spot avoids it, hide the tip.
	var tc_rects: Array[Rect2] = []
	if target_card != null and is_instance_valid(target_card) and target_card.is_visible_in_tree() and target_card.modulate.a > 0.05:
		tc_rects = target_card.visible_rects()
		avoid.append_array(tc_rects)
	var chosen := tip_spot(_tip_at, Vector2(w, h), _column(), t, low, gap, float(s(18)), avoid)
	if not tc_rects.is_empty():
		var chosen_r := Rect2(chosen, Vector2(w, h))
		for tr: Rect2 in tc_rects:
			if chosen_r.grow(-1.0).intersects(tr.grow(-1.0)):
				if tip_card != null and tip_card.visible and tip_card.custom_minimum_size.x > float(s(HoverMiniCard.NARROW)) + 1.0 and not _tip_card_data.is_empty():
					tip_card.setup(_tip_card_data, k, float(s(HoverMiniCard.NARROW)), self); tip.reset_size(); chosen = tip_spot(_tip_at, tip.size, _column(), t, ledger.sheet_r.position.y - tip.size.y - gap, gap, float(s(18)), avoid); chosen_r = Rect2(chosen, tip.size)
					if not tc_rects.any(func(r: Rect2) -> bool: return chosen_r.grow(-1.0).intersects(r.grow(-1.0))): break
				hide_tip(); return
	tip.position = chosen


# Where the hover tip goes (issue 3763: pure, so ui/battle/test/tip_place_check.gd can drive it with real rects).
# at = the cursor, size = the tip, col = the middle column (x from, x to), t..low = the tip's allowed tops, off = the
# cursor offset. Try the cursor's right side, then its left. At each, the candidate tops are the start and the spots
# just above and just below every blocker, kept inside the board (t to low). The nearest clear one wins; least covered
# only when no clear spot exists (Artoo on PR 3229: a single up-or-down pass could bounce between two plates).
static func tip_spot(at: Vector2, size: Vector2, col: Vector2, t: float, low: float, gap: float, off: float,
		avoid: Array) -> Vector2:
	var w := size.x
	var h := size.y
	var p := at + Vector2(off, off)
	if p.x + w > col.y:
		p.x = at.x - w - off
	p.x = clampf(p.x, col.x, maxf(col.x, col.y - w))
	p.y = clampf(p.y, t, maxf(t, low))
	var xs: Array = [p.x]
	var left_x := clampf(at.x - w - off, col.x, maxf(col.x, col.y - w))
	if absf(left_x - p.x) > 1.0:
		xs.append(left_x)
	# issue 3763: with the ship on the right both sides fall on the same x, and a blocker in that span (the Terrain key)
	# can leave no clear top there; so also try just left and just right of every blocker the tip's span overlaps
	var n_base := xs.size()
	for cr: Rect2 in avoid:
		var spans := false
		for i in n_base:
			if cr.position.x < float(xs[i]) + w and cr.end.x > float(xs[i]):
				spans = true
		if not spans:
			continue
		for ex: float in [cr.position.x - w - gap, cr.end.x + gap]:
			var cx := clampf(ex, col.x, maxf(col.x, col.y - w))
			var fresh := true
			for o: float in xs:
				if absf(o - cx) <= 1.0:
					fresh = false
			if fresh:
				xs.append(cx)
	var hi := maxf(t, low)
	var best := p
	var best_cost := INF
	var least := p
	var least_cover := INF
	for x: float in xs:
		var ys: Array = [p.y]
		for cr: Rect2 in avoid:
			if cr.position.x < x + w and cr.end.x > x:
				ys.append(cr.position.y - h - gap)
				ys.append(cr.end.y + gap)
		for y: float in ys:
			var q := Vector2(x, clampf(y, t, hi))
			var cover := _tip_cover(Rect2(q, size), avoid)
			if cover <= 0.0:
				var cost := q.distance_to(p)
				if cost < best_cost:
					best = q
					best_cost = cost
			elif cover < least_cover:
				least = q
				least_cover = cover
	return (best if best_cost < INF else least).round()


static func _tip_cover(r: Rect2, avoid: Array) -> float:
	var total := 0.0
	for cr: Rect2 in avoid:
		total += r.intersection(cr).get_area()
	return total


# The clear board now spans the full width.
func _column() -> Vector2:
	var vs := root.get_viewport_rect().size
	var l := float(s(M))
	var r := vs.x - s(M)
	return Vector2(l, maxf(l + s(200), r))


func _build_chip() -> void:
	aichip = _label("", 19, S_TEXT2, font_semi)
	aichip.set_anchors_preset(Control.PRESET_CENTER_TOP)
	aichip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	aichip.grow_horizontal = Control.GROW_DIRECTION_BOTH
	aichip.offset_top = s(70)
	_halo(aichip)
	aichip.visible = false
	root.add_child(aichip)


func set_chip(txt: String) -> void:
	_last["set_chip"] = [txt]
	aichip.text = txt
	aichip.visible = txt != "" and not cinematic


# ---------------------------------------------------------------- terrain legend (ui3d.js refreshLegend)
# The closed key shows named swatches for this battlefield under the Hunter. A click opens the encounter and terrain effects.

func _build_legend() -> void:
	legend = PanelContainer.new()
	legend.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	legend.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(legend)
	legend.visible = false
	legend.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	legend.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			toggle_legend()
			legend.accept_event())


func toggle_legend() -> void:
	legend_open = not legend_open
	_draw_legend()


func set_legend(title: String, desc: String, rows: Array) -> void:
	_last["set_legend"] = [title, desc, rows]
	_legend = {"title": title, "desc": desc, "rows": rows}
	_draw_legend()


func _swatch(col: String) -> Control:
	var c := ColorRect.new()
	c.color = Color(col)
	c.custom_minimum_size = Vector2(s(12), s(12))
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _legend_swatch(col: String, style: String) -> Control:
	if style == "": return _swatch(col)
	var sw := Control.new()
	sw.custom_minimum_size = Vector2(s(12), s(12)); sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER; sw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sw.set_meta("swatch_style", style)
	var tint := Color(col)
	sw.draw.connect(func() -> void:
		var lw: float = maxf(1.5, 1.5 * k); var r := Rect2(Vector2.ZERO, sw.size); var h: float = lw * 0.5
		sw.draw_rect(r, Color(tint, 0.42 if style == "solid" else 0.22))
		if style == "solid": sw.draw_rect(r.grow(-h), tint, false, lw)
		else:
			var d: float = maxf(2.5, r.size.x * 0.34); var w: float = r.size.x; var ht: float = r.size.y
			for seg: Array in [[Vector2(0, h), Vector2(d, h)], [Vector2(w - d, h), Vector2(w, h)], [Vector2(0, ht - h), Vector2(d, ht - h)], [Vector2(w - d, ht - h), Vector2(w, ht - h)],
					[Vector2(h, 0), Vector2(h, d)], [Vector2(h, ht - d), Vector2(h, ht)], [Vector2(w - h, 0), Vector2(w - h, d)], [Vector2(w - h, ht - d), Vector2(w - h, ht)]]:
				sw.draw_line(seg[0], seg[1], tint, lw))
	return sw


func _legend_icon(id: String, col: Color) -> TextureRect:
	var ir := TextureRect.new()
	ir.texture = Icons.glyph(id, true); ir.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; ir.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ir.custom_minimum_size = Vector2(s(18), s(18)); ir.self_modulate = col
	ir.size_flags_vertical = Control.SIZE_SHRINK_CENTER; ir.mouse_filter = Control.MOUSE_FILTER_IGNORE; ir.set_meta("icon_id", id)
	return ir


func _legend_pair(icon_id: String, col: Color, right: Control) -> HBoxContainer:
	var g := HBoxContainer.new()
	g.add_theme_constant_override("separation", s(4)); g.size_flags_vertical = Control.SIZE_SHRINK_CENTER; g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	g.add_child(_legend_icon(icon_id, col)); g.add_child(right)
	return g


func _legend_mapped_row(r: Array, meta: Dictionary) -> Control:
	var solid: bool = bool(meta.get("solid", false)); var kv: Variant = meta.get("kinds", [])
	var k0: String = str((kv as Array)[0]) if kv is Array and not (kv as Array).is_empty() else ""
	if not solid and not (k0 in ["neb", "debris", "storm", "rock", "hulk"]): return null
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", s(4)); col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL; col.custom_minimum_size.x = s(356); col.set_meta("terrain_row_meta", meta)
	var ttl := _label(str(r[0]), 18, S_TEXT, font_semi)
	ttl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; ttl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; col.add_child(ttl)
	var strip := HFlowContainer.new()
	strip.add_theme_constant_override("h_separation", s(6)); strip.add_theme_constant_override("v_separation", s(4))
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE; strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if solid:
		col.set_meta("swatch_style", "solid")
		strip.add_child(_legend_pair("no_move", S_TEXT2, _label("Move", 17, S_TEXT2)))
		strip.add_child(_legend_pair("no_fire", S_TEXT2, _label("Line of fire", 17, S_TEXT2)))
	elif k0 == "neb": strip.add_child(_legend_pair("reticle", S_TEXT2, Kit.stat_pill("-15%", "hit into cover", &"neutral", "nebula", k)))
	elif k0 == "debris": strip.add_child(_legend_pair("reticle", S_TEXT2, Kit.stat_pill("-10%", "hit into cover", &"neutral", "breach", k)))
	elif k0 == "storm":
		strip.add_child(_legend_pair("storm_eye", Kit.colour(&"warn"), Kit.stat_pill("-10%", "aim", &"warn", "reticle", k)))
		strip.add_child(_legend_pair("hunter_clock", S_TEXT2, Kit.stat_pill("-10", "shield", &"shield", "shield", k)))
	else:
		col.set_meta("swatch_style", "dashed")
		var cm: String = str(meta.get("cross_mode", "none"))
		if cm == "all_ordinary": strip.add_child(Kit.stat_pill("+1", "to cross", &"neutral", "move", k))
		elif cm == "mixed": strip.add_child(_legend_icon("move", S_TEXT2))
		strip.add_child(_legend_pair("no_move", S_TEXT2, _label("End move", 17, S_TEXT2)))
		strip.add_child(_legend_pair("no_fire", S_TEXT2, _label("Line of fire", 17, S_TEXT2)))
	col.add_child(strip)
	return col


func _draw_legend() -> void:
	for c in legend.get_children():
		legend.remove_child(c)
		c.queue_free()
	var rows: Array = _legend.get("rows", [])
	var title: String = _legend.get("title", "")
	if rows.is_empty() and title == "":
		legend.visible = false
		return
	# issue 4407: the Terrain key also steps aside for a won battle's compact card, which a narrow window seats beside it
	legend.visible = not cinematic and not (is_instance_valid(endcard) and endcard.has_meta("brief"))
	if not legend_open:
		legend.add_theme_stylebox_override("panel", _tipbox(10, 6))
		var key := VBoxContainer.new()
		key.add_theme_constant_override("separation", s(2))
		key.mouse_filter = Control.MOUSE_FILTER_IGNORE
		key.add_child(_label("Terrain key", 19, S_TEXT, font_name))
		for r in rows:
			var h := HBoxContainer.new()
			h.add_theme_constant_override("separation", s(8))
			h.mouse_filter = Control.MOUSE_FILTER_IGNORE
			h.add_child(_swatch(str(r[1])))
			h.add_child(_label(str(r[0]), 17, S_TEXT2))
			key.add_child(h)
		_seat_legend(key)
		return
	legend.add_theme_stylebox_override("panel", _tipbox(14, 10))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", s(6))
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var hb := "[b]%s[/b]" % (title if title != "" else "Terrain")
	if str(_legend.get("desc", "")) != "":
		hb += "\n[color=#c4beb0]%s[/color]" % str(_legend["desc"])
	var head := _rich(recol(hb), 18)
	head.custom_minimum_size.x = s(380)
	v.add_child(head)
	for r in rows:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", s(8))
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var meta: Dictionary = r[3] as Dictionary if r.size() >= 4 and r[3] is Dictionary else {}
		var mapped: Control = _legend_mapped_row(r, meta) if not meta.is_empty() else null
		h.add_child(_legend_swatch(str(r[1]), str(mapped.get_meta("swatch_style", "")) if mapped != null else ""))
		if mapped != null:
			h.add_child(mapped)
		else:
			var t := _rich(recol("[b]%s:[/b] %s" % [str(r[0]), str(r[2]) if r.size() > 2 else ""]), 18)   # issue 4054 A9: "Debris: Ships...", never "Debris Ships..."
			t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			t.custom_minimum_size.x = s(356)
			h.add_child(t)
		v.add_child(h)
	_seat_legend(v)


# Issue 4596 (P2-11): the key is never taller than 60% of the window. With every hazard listed at a large UI scale its rows
# scroll inside it, so it cannot run off the bottom or down onto the Orders deck. The wheel scrolls and a click still closes.
func _seat_legend(rows: Control) -> void:
	var scroll := ScrollContainer.new()
	scroll.name = "legend_scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.add_child(rows)
	legend.add_child(scroll)
	_fit_legend()


# The key's size at no more than this height. Rows that do not fit scroll, with room for the bar beside them.
func _legend_size(most := INF) -> Vector2:
	var scroll: ScrollContainer = legend.get_child(0)
	var frame := legend.get_theme_stylebox("panel").get_minimum_size()
	var want := (scroll.get_child(0) as Control).get_combined_minimum_size()
	var room := minf(most, floorf(root.get_viewport_rect().size.y * LEGEND_MAX_SHARE)) - frame.y
	if want.y > room + 0.5:   # half a pixel, so rounding never cuts a key that fits
		want = Vector2(want.x + scroll.get_v_scroll_bar().get_combined_minimum_size().x, room)
	return want + frame


# Run on every layout as well: a wrapped line reports its real height only once its width has settled.
func _fit_legend(most := INF) -> void:
	if legend.get_child_count() > 0:
		var scroll: ScrollContainer = legend.get_child(0)
		var view := _legend_size(most) - legend.get_theme_stylebox("panel").get_minimum_size()
		var tall := (scroll.get_child(0) as Control).get_combined_minimum_size().y > view.y + 0.5
		scroll.mouse_filter = Control.MOUSE_FILTER_PASS if tall else Control.MOUSE_FILTER_IGNORE
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if tall else ScrollContainer.SCROLL_MODE_DISABLED
		scroll.custom_minimum_size = view
	_refit(legend)


# ---------------------------------------------------------------- ship state plates

# screen rects of the HUD panels a ship name must not sit under
func hud_blockers() -> Array:
	var out: Array = []
	_append_hud_blockers(out)
	return out


# Issue 3540: hud_blockers() plus label-only pads, so ship plates and pip markers stay out of the dark top-corner
# veils (above Menu / Round 1, under Objective) and the seam beside the comms banner. Labels only: camera framing
# (battle_frame) and the sky clearance check keep the real panel rects from hud_blockers().
# Reuses _blockers_buf in place to avoid per-frame allocations in battle._ship_plates(); callers must not retain it.
func label_blockers() -> Array:
	if root == null or not root.visible or not root.is_visible_in_tree():
		if _lb_simple and not _lb_ledger_on and _blockers_buf.is_empty():
			return _blockers_buf
		_blockers_buf.clear()
		_lb_simple = true
		_lb_ledger_on = false
		_lb_ledger_rev = -1
		_lb_ledger_ref = null
		_lb_k = k
		_blockers_rev += 1
		return _blockers_buf
	var ledger_on: bool = ledger != null and ledger.visible and ledger.modulate.a > 0.5 and ledger.is_visible_in_tree()
	if ledger_on:
		ledger.ensure_layout()
	var log_on := log_panel != null and is_instance_valid(log_panel) and log_panel.visible and log_panel.is_visible_in_tree()
	var tip_on := tipcard != null and is_instance_valid(tipcard) and tipcard.visible and tipcard.is_visible_in_tree()
	var legend_on := legend != null and is_instance_valid(legend) and legend.visible and legend.is_visible_in_tree()
	var comms_on := comms != null and is_instance_valid(comms) and comms.visible and comms.modulate.a > 0.5 and comms.is_visible_in_tree()
	var tc_on := target_card != null and is_instance_valid(target_card) and target_card.visible and target_card.modulate.a > 0.5 and target_card.is_visible_in_tree()
	var tc_pin_on := tc_on and target_card.pinned_card != null and target_card.pinned_card.visible
	var tc_hov_on := tc_on and target_card.hover_pill != null and target_card.hover_pill.visible
	var bars_on := false
	for p in bars:
		if p != null and is_instance_valid(p) and (p as Control).visible and (p as Control).is_visible_in_tree():
			bars_on = true
			break
	var watch_on := watch_rect().has_area()
	var plan_on := _plan_rect().has_area()
	var simple := not (log_on or tip_on or legend_on or comms_on or tc_pin_on or tc_hov_on or bars_on or watch_on or plan_on)
	var lrev: int = ledger.blockers_rev if ledger_on else -1
	if simple and _lb_simple and ledger_on == _lb_ledger_on and lrev == _lb_ledger_rev \
			and is_same(ledger, _lb_ledger_ref) and k == _lb_k:
		return _blockers_buf
	_blockers_buf.clear()
	if ledger_on:
		_blockers_buf.append_array(ledger.blockers)
	if log_on:
		_blockers_buf.append(log_panel.get_global_rect())
	if tip_on:
		_blockers_buf.append(tipcard.get_global_rect())
	if legend_on:
		_blockers_buf.append(legend.get_global_rect())
	if bars_on:
		for p in bars:
			if p != null and is_instance_valid(p) and (p as Control).visible and (p as Control).is_visible_in_tree():
				_blockers_buf.append((p as Control).get_global_rect())
	var cr := Rect2()
	if comms_on:
		cr = comms.get_global_rect()
		_blockers_buf.append(cr)
	if watch_on:
		_blockers_buf.append(watch_rect())
	if plan_on:
		_blockers_buf.append(_plan_rect())
	if tc_pin_on:
		_blockers_buf.append(target_card.pinned_card.get_global_rect())
	if tc_hov_on:
		_blockers_buf.append(target_card.hover_pill.get_global_rect())
	if ledger_on:
		var corner_pad := float(s(14))
		var y_lim := float(s(90))
		for r: Rect2 in ledger.blockers:
			if r != ledger.sheet_r and r != ledger.log_r and r.position.y < y_lim:
				_blockers_buf.append(Rect2(maxf(0.0, r.position.x - corner_pad), 0.0, r.size.x + corner_pad * 2.0, r.end.y + corner_pad))
	if comms_on:
		_blockers_buf.append(Rect2(0.0, 0.0, cr.end.x + float(s(8)), cr.end.y + float(s(6))))
	_lb_simple = simple
	_lb_ledger_on = ledger_on
	_lb_ledger_rev = lrev
	_lb_ledger_ref = ledger
	_lb_k = k
	_blockers_rev += 1
	return _blockers_buf


func label_blockers_rev() -> int:
	return _blockers_rev


# A camera can use the space beside a Log or corner panel as well as the space above it. The shelf
# spans the window, so its top is a hard bottom edge. Reserve it when framing for the player's next turn.
func battle_frame(reserve_shelf := false, padded := true) -> Dictionary:
	var pad := s(28) if padded else 0
	var area := get_viewport().get_visible_rect().grow(-pad)
	var covers: Array[Rect2] = []
	# Fixed HUD panels only. The pinned enemy card is one of them (issue 4269: it has one seat on the deck's baseline), so
	# framing keeps ships and guides clear of it; the floating hover readout is not.
	var panels := _target_card_blockers()
	var docked := target_card.pinned_rect() if is_instance_valid(target_card) else Rect2()
	if docked.has_area():
		panels.append(docked)
	if reserve_shelf:
		panels.append(ledger.sheet_r)
	for rect: Rect2 in panels:
		if rect == ledger.sheet_r:
			area.end.y = minf(area.end.y, rect.position.y - pad)
		else:
			var by := _fight_reach() if rect == docked and ledger.range_deck else Vector2.ONE * s(24)
			covers.append(rect.grow_individual(by.x, by.y, by.x, by.y) if padded else rect)
	return {"area": area, "covers": covers}


# Framing moves a ship's centre. The enemy card stands over the board on the range deck, so it asks for half a hull more, read from
# the two ships in this fight. The cap keeps some board to frame in when the camera is close.
func _fight_reach() -> Vector2:
	var reach := Vector2.ONE * s(24)
	for id: String in [str(_panel_info.get("id", "")), target_card.pinned_id]:
		if is_instance_valid(plates_root) and plates_root.plates.has(id):
			reach = reach.max(plates_root.plates[id].avoid.size * 0.5 + Vector2.ONE * s(6))
	return reach.min(Vector2(s(120), s(64)))


func set_edge_guides(guides: Array[Dictionary]) -> void:
	var keep: Array[Rect2] = []
	var limit := 0.0
	if not guides.is_empty():
		keep = edge_keep_outs()
		limit = edge_floor()
	if guides == _edge_guides and keep == _edge_keep and limit == _edge_limit:
		return
	_edge_guides = guides
	_edge_keep = keep
	_edge_limit = limit
	_edge_layer.queue_redraw()


# Issue 4054 A8 and issue 4302 (3A): where each off-screen marker was drawn last (centres; empty when a marker had no
# clear spot), for the headless check. A marker never sits on a HUD panel, stays EDGE_GAP apart from the others and above
# the bottom dock, and keeps its count inside its own disc. Every enemy marker carries one hostile red ring and the
# objective one gold ring with a diamond, so the two never read alike and no faction colour reaches the HUD (9.6).
var edge_guide_spots: Array[Vector2] = []
var _edge_keep: Array[Rect2] = []
var _edge_limit := 0.0
const EDGE_R := 18.0     # design px: a marker disc's radius
const EDGE_GAP := 44.0   # design px: the least distance between two marker centres
const EDGE_PAD := 6.0    # design px: the least air between a marker and a HUD panel
const EDGE_FOE := Kit.MEANING[&"danger"]
const EDGE_GOAL := Color("#ffc759")   # the relay beacon's gold


# The panels a marker keeps off: every fixed HUD panel on show, the pinned target card, and the hover readout.
func edge_keep_outs() -> Array[Rect2]:
	var out: Array[Rect2] = []
	if ledger != null and is_instance_valid(ledger):
		ledger.ensure_layout()
	for r: Rect2 in hud_blockers():
		if r.has_area() and not out.has(r):
			out.append(r)
	var card := target_card.pinned_rect() if target_card != null and is_instance_valid(target_card) else Rect2()
	if card.has_area() and not out.has(card):
		out.append(card)
	return out


# The lowest a marker's disc may reach: one line just above the Ship Card and the pinned enemy card beside it, whichever
# stands higher. The taller guns and orders column at the right is a keep-out like any other panel, so it never lifts the
# whole line into the middle of the board. With the dock out of the way the screen's own edge is the limit.
func edge_floor() -> float:
	var bottom := get_viewport().get_visible_rect().size.y
	var top := bottom
	if ledger.ship_r in ledger.blockers:
		top = ledger.ship_r.position.y
	var card := target_card.pinned_rect() if target_card != null and is_instance_valid(target_card) else Rect2()
	if card.has_area():
		top = minf(top, card.position.y)
	return maxf(top - float(s(EDGE_PAD)), bottom * 0.4) if top < bottom else bottom


func edge_guide_layout(guides: Array[Dictionary], keep_outs: Array[Rect2], view: Rect2) -> Array[Vector2]:
	var out: Array[Vector2] = []
	var r := float(s(EDGE_R))
	var gap := float(s(EDGE_GAP))
	var pads: Array[Rect2] = []
	for keep in keep_outs:
		if keep.has_area():
			pads.append(keep.grow(float(s(EDGE_PAD))))
	var inside := view.grow(-r)
	for guide in guides:
		var at: Vector2 = (guide.at as Vector2).clamp(inside.position, inside.end)
		var dir: Vector2 = guide.dir
		var side := dir.orthogonal()
		var spot := Vector2.INF
		# slide along the edge first, then step inward and slide again
		for depth in 7:
			for i in 13:
				var c := at - dir * gap * float(depth) + side * float(int((i + 1) / 2.0)) * gap * (1.0 if i % 2 == 1 else -1.0)
				if not inside.grow(0.5).has_point(c):
					continue
				var box := Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0)
				if pads.any(func(p: Rect2) -> bool: return p.intersects(box)):
					continue
				if out.any(func(o: Vector2) -> bool: return o.is_finite() and o.distance_to(c) < gap):
					continue
				spot = c
				break
			if spot.is_finite():
				break
		out.append(spot)
	return out


# One marker's marks around its centre, in screen pixels: the chevron on the rim pointing out, the objective's diamond
# behind it with clear air between, and the middle of the count. Pure, so the check can measure it.
func edge_glyph(at: Vector2, dir: Vector2, objective: bool, counted: bool) -> Dictionary:
	var side := dir.orthogonal()
	var rim := objective or counted
	var tip := at + dir * float(s(12.5 if rim else 7.0))   # 2 px of dark between the stroke and the ring
	var wing := float(s(4.5 if rim else 6.0))
	var back := tip - dir * float(s(4.5 if rim else 8.0))
	var out := {"chevron": PackedVector2Array([back - side * wing, tip, back + side * wing]), "count": at - dir * float(s(4)), "icon": PackedVector2Array()}
	if objective:
		var c := at - dir * float(s(4))
		var d := float(s(6))
		out["icon"] = PackedVector2Array([c + dir * d, c + side * d, c - dir * d, c - side * d])
	return out


# Issue 4054 A8 (from arm B): the count each marker draws. A marker with no clear spot hands its ships to the nearest
# drawn marker of its kind (enemy or objective), so crowding never hides a ship from the count. Reads the guides only:
# laying out the same guides again never adds up twice. A marker that is not drawn counts 0.
func edge_guide_counts(guides: Array[Dictionary], spots: Array[Vector2]) -> Array[int]:
	var counts: Array[int] = []
	for gi in guides.size():
		counts.append(int(guides[gi].get("count", 1)) if gi < spots.size() and spots[gi].is_finite() else 0)
	for gi in guides.size():
		if gi < spots.size() and spots[gi].is_finite():
			continue
		var objective := bool(guides[gi].get("objective", false))
		var best := -1
		var best_d := INF
		for gj in guides.size():
			if gj >= spots.size() or not spots[gj].is_finite() or bool(guides[gj].get("objective", false)) != objective:
				continue
			var dist := (guides[gi].at as Vector2).distance_to(spots[gj])
			if dist < best_d:
				best_d = dist
				best = gj
		if best >= 0:
			counts[best] += int(guides[gi].get("count", 1))
	return counts


func _draw_edge_guides() -> void:
	var view := Rect2(Vector2.ZERO, _edge_layer.size) if _edge_layer.size.x > 0.0 else get_viewport().get_visible_rect()
	if _edge_limit > 0.0:
		view.end.y = minf(view.end.y, _edge_limit)
	edge_guide_spots = edge_guide_layout(_edge_guides, _edge_keep, view)
	var counts := edge_guide_counts(_edge_guides, edge_guide_spots)
	for gi in _edge_guides.size():
		var guide: Dictionary = _edge_guides[gi]
		var at: Vector2 = edge_guide_spots[gi]
		if not at.is_finite():
			continue   # no clear spot beside the panels or the other markers: its ships join the nearest marker's count
		var objective: bool = guide.get("objective", false)
		var count: int = counts[gi]
		var counted := not objective and count > 1
		var ring := EDGE_GOAL if objective else EDGE_FOE
		var glyph := edge_glyph(at, guide.dir, objective, counted)
		_edge_layer.draw_circle(at, s(EDGE_R), Color(GS.INK, 0.94), true, -1.0, true)
		_edge_layer.draw_arc(at, float(s(EDGE_R)) - 1.0, 0.0, TAU, 40, ring, maxf(1.5, float(s(2))), true)
		_edge_layer.draw_polyline(glyph.chevron, ring, maxf(1.5, float(s(2.5))), true)
		if objective:
			_edge_layer.draw_colored_polygon(glyph.icon, ring)
		if counted:
			var fs := s(17)
			var label := str(count)
			var c: Vector2 = glyph.count
			var p := Vector2(c.x - font_num.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x * 0.5,
				c.y + (font_num.get_ascent(fs) - font_num.get_descent(fs)) * 0.5)
			_edge_layer.draw_string(font_num, p, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, S_TEXT)


# ---------------------------------------------------------------- Issue 3999: world consequence marks (Wave 2A)
# What the battle hands over each frame (battle.gd _wave_marks), all in screen pixels:
#   ghost    the planned (or hovered) spot's centre, Vector2.INF when there is none
#   arcs     [{from, lethal}]: a thin steel arc from each enemy whose guns reach the spot next turn; a lethal one takes the
#            danger colour and the warning shape on its middle (shape and colour together, never colour alone)
#   tag      the spot's exposure words ("2 enemies bear · was 1"); lethal puts the warning shape in it
#   bracket  the acting enemy's box: four ivory corner brackets, never a ring (R570)
# Drawing only: nothing here reads or changes the battle.
#   ghost_box  the spot on screen (its hexes and the plan's ghost hull): the pinned card and the tag keep off it
var _wave_layer: Control
var _wave := {}
var wave_tag_rect := Rect2()   # where the tag sits (place_wave_tag; tests read it)
const TAG_MAX_W := 480.0        # design px: the widest a tag may be, so "2 → 4 enemies can fire" fits beside a rear warning
const TAG_MAX_SHARE := 0.45     # and never more than this share of the window (s(360), its old limit, in the narrowest)
const TAG_GAPS := [8.0, 30.0, 64.0, 110.0, 170.0]   # design px: how far from the spot each round of tag spots stands
const TAG_DIRS := [Vector2.UP, Vector2.DOWN, Vector2.RIGHT, Vector2.LEFT, Vector2(1, -1), Vector2(-1, -1), Vector2(1, 1), Vector2(-1, 1)]


# The enemy ship acting now (set_phase's actor), "" outside the enemy turn.
func phase_actor_id() -> String:
	if _phase_kind != "enemy" or ledger == null:
		return ""
	return str((ledger.phase.get("actor", {}) as Dictionary).get("id", ""))


func set_wave_marks(m: Dictionary) -> void:
	if not visible or cinematic or is_instance_valid(endcard): m = {}
	if m == _wave:
		return
	_wave = m
	if target_card != null and is_instance_valid(target_card):
		target_card.keep_spot = wave_ghost_box()   # every later card placement keeps off the spot
	place_wave_tag()
	if _wave_layer != null and is_instance_valid(_wave_layer):
		_wave_layer.queue_redraw()


func wave_marks() -> Dictionary:
	return _wave


# Issue 3999 (hybrid, from Arm B): the planned spot's screen keep-out: the battle's projected footprint and ghost, at least a
# hex-sized box round its centre, with a small margin. Rect2() when no spot shows.
func wave_ghost_box() -> Rect2:
	var g: Vector2 = _wave.get("ghost", Vector2.INF)
	if not g.is_finite():
		return _wave.get("ghost_box", Rect2())
	var half := Vector2.ONE * float(s(22))
	var box := Rect2(g - half, half * 2.0).merge(Rect2(_wave.get("ghost_box", Rect2(g, Vector2.ZERO))))
	return box.grow(float(s(6)))


# What the exposure tag keeps clear of: the deck and every HUD panel, the pinned card and the hover readout (hud_blockers),
# the acting enemy's brackets, and any tip or banner on show.
func wave_tag_avoid() -> Array:
	var out: Array = hud_blockers()
	var br: Rect2 = _wave.get("bracket", Rect2())
	if br.has_area():
		out.append(br)
	for node in [tip, dtip, toast_lbl, banner_lbl]:
		if is_instance_valid(node) and (node as Control).is_visible_in_tree() and (node as Control).modulate.a > 0.05:
			out.append((node as Control).get_global_rect())
	return out


var _visible_tag := ""
var _visible_exp := ""; var _visible_exp_neutral := false
var _arrival_rect := Rect2()
const BLAST_ICON := 20.0
const EXP_DIAMOND_R := 5.0

static func _exp_fig(exp: Dictionary, has_warn: bool, compact := false) -> Dictionary:
	if exp.is_empty() or bool(exp.get("pending", false)): return {}
	var now: int = int(exp.get("now", 0)); var was: int = int(exp.get("was", 0)); var move: bool = bool(exp.get("move", false))
	if now > 0: return {"text": "%d → %d" % [was, now] if move and not compact and was != now else str(now), "neutral": false}
	return {"text": "0", "neutral": true} if now == 0 and move and was > 0 and not has_warn else {}

func wave_tag_accessible() -> String:
	if not wave_tag_rect.has_area(): return ""
	var parts := PackedStringArray()
	if _visible_exp != "":
		var pair: PackedStringArray = _visible_exp.split(" → ")
		parts.append("%s to %s enemies can fire" % [pair[0], pair[1]] if pair.size() == 2 else ("1 enemy can fire" if _visible_exp == "1" else "%s enemies can fire" % _visible_exp))
	if bool(_wave.get("lethal", false)): parts.append("lethal")
	var tag_clean: String = _visible_tag.strip_edges().trim_suffix(String.chr(183)).strip_edges()
	var zone: String = str(_wave.get("blast", ""))
	if tag_clean != "": parts.append(tag_clean)
	if zone != "" and not tag_clean.contains(zone): parts.append(zone)
	return ", ".join(parts)

func place_wave_tag() -> void:
	var r := Rect2()
	var arrival := Rect2()
	var tag := str(_wave.get("tag", ""))
	var exp_text := ""; var exp_neutral := false
	var ghost: Vector2 = _wave.get("ghost", Vector2.INF)
	var rear: Vector2 = _wave.get("rear", Vector2.INF)
	var zone: String = str(_wave.get("blast", "")); var warn: bool = bool(_wave.get("lethal", false))
	var chips: PackedStringArray = PackedStringArray(_wave["chips"]) if _wave.has("chips") and _wave["chips"] != null else (PackedStringArray([tag]) if tag != "" else PackedStringArray())
	var exp: Dictionary = _wave["exp"] if _wave.get("exp") is Dictionary else {}; var has_warn: bool = warn or zone != ""
	for c: String in chips: has_warn = has_warn or c.contains("DEAD STAR")
	var fig: Dictionary = _exp_fig(exp, has_warn, false); var has_badge: bool = ghost.is_finite() and (not fig.is_empty() or not chips.is_empty() or zone != "")
	if has_badge or rear.is_finite():
		var avoid := wave_tag_avoid()
		if is_instance_valid(plates_root):
			plates_root.append_hulls(avoid)
			avoid.append_array(plates_root.visible_rects())
		var keep := wave_ghost_box()
		if has_badge:
			exp_text = str(fig.get("text", "")); exp_neutral = bool(fig.get("neutral", false))
			var compact_text: String = str(_exp_fig(exp, has_warn, true).get("text", "")) if exp_text != "" else ""
			while exp_text != "" or not chips.is_empty() or zone != "":
				tag = " · ".join(chips)
				r = wave_tag_box(ghost, tag, warn, avoid, [], keep, zone != "", exp_text)
				if r.has_area(): break
				if exp_text != "":
					var drop := -1
					for i in range(chips.size() - 1, -1, -1):
						if not chips[i].begins_with("DEAD STAR") and (zone == "" or chips[i] != zone): drop = i; break
					if drop >= 0: chips.remove_at(drop); continue
					if compact_text != exp_text: exp_text = compact_text; continue
				if zone != "" and not chips.is_empty() and chips[-1] == zone:
					# Keep higher priority warnings and replace only the cannon word with its glyph.
					tag = tag.trim_suffix(zone); var saved_exp := exp_text
					r = wave_tag_box(ghost, tag, warn, avoid, [], keep, true, exp_text)
					if not r.has_area() and not warn and exp_text != "" and tag != "": exp_text = ""; r = wave_tag_box(ghost, tag, warn, avoid, [], keep, true)
					if not r.has_area() and tag != "": tag = ""; exp_text = saved_exp; r = wave_tag_box(ghost, "", warn, avoid, [], keep, true, exp_text)
					if not r.has_area() and exp_text != "": exp_text = ""; exp_neutral = false; r = wave_tag_box(ghost, "", warn, avoid, [], keep, true)
					break
				if not warn and exp_text != "" and not chips.is_empty() and chips[0].begins_with("DEAD STAR"): exp_text = ""; exp_neutral = false
				elif not chips.is_empty():
					chips.remove_at(0 if exp_text == "" and warn and chips.size() == 2 and chips[0].begins_with("DEAD STAR") else chips.size() - 1)
					if chips.is_empty() and exp_text == "" and not warn and compact_text != "": exp_text = compact_text
				elif exp_text != "" and zone != "": exp_text = ""; exp_neutral = false
				else: break
		if rear.is_finite() and Rect2(Vector2.ZERO, root.get_viewport_rect().size).has_point(rear):
			if keep.has_area(): avoid.append(keep)
			if r.has_area(): avoid.append(r)
			arrival = wave_tag_box(rear, _wave.arrival, false, avoid)
	if not r.has_area(): tag = ""; exp_text = ""; exp_neutral = false
	if r != wave_tag_rect or tag != _visible_tag or exp_text != _visible_exp or exp_neutral != _visible_exp_neutral or arrival != _arrival_rect:
		_visible_tag = tag
		_visible_exp = exp_text; _visible_exp_neutral = exp_neutral
		_arrival_rect = arrival
		wave_tag_rect = r
		if is_instance_valid(_wave_layer): _wave_layer.queue_redraw()


func _wave_tag_size(text: String, warn: bool, blast := false, exp_text := "") -> Vector2:
	var fs := s(17)
	var tw := font_semi.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var mark := float(s(Kit.MARK_SIZE)) + float(s(8)) if warn else 0.0
	if not exp_text.is_empty(): mark += float(s(EXP_DIAMOND_R)) * 2.0 + float(s(6)) + font_num.get_string_size(exp_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + (float(s(10)) if blast or not text.is_empty() else 0.0)
	var icon := float(s(BLAST_ICON)) if blast else 0.0
	if blast: mark += icon + (0 if text.is_empty() or text.ends_with(" ") else s(6))
	return Vector2(ceilf(tw + mark + float(s(10)) * 2.0), ceilf(maxf(maxf(font_semi.get_height(fs), font_num.get_height(fs) if not exp_text.is_empty() else 0.0), icon)) + s(10))


# Prefer the nearest clear position. Both panels and plate rectangles are hard exclusions.
func wave_tag_box(at: Vector2, text: String, warn: bool, avoid: Array = [], soft: Array = [], spot := Rect2(), blast := false, exp_text := "") -> Rect2:
	var sz := _wave_tag_size(text, warn, blast, exp_text)
	var vs := get_viewport().get_visible_rect().size
	var screen := Rect2(Vector2.ONE * float(s(M)), vs - Vector2.ONE * float(s(M)) * 2.0)
	var keep := spot if spot.has_area() else Rect2(at, Vector2.ZERO).grow(float(s(22)))
	var room := float(s(4))
	if sz.x > minf(float(s(TAG_MAX_W)), maxf(vs.x * TAG_MAX_SHARE, s(360))): return Rect2()
	for gap: float in TAG_GAPS:
		for d: Vector2 in TAG_DIRS:
			var c := keep.get_center() + Vector2(d.x * (keep.size.x + sz.x), d.y * (keep.size.y + sz.y)) * 0.5 + d * float(s(gap))
			var p := (c - sz * 0.5).clamp(screen.position, (screen.end - sz).max(screen.position)).round()
			var r := Rect2(p, sz)
			if not screen.encloses(r) or r.grow(room).intersects(keep):
				continue
			if _tip_cover(r.grow(room), avoid) == 0 and _tip_cover(r.grow(room), soft) == 0:
				return r
	return Rect2()

func _draw_dashed_arc(ci: CanvasItem, from: Vector2, to: Vector2, col: Color) -> Vector2:
	var pts: PackedVector2Array = Kit.threat_arc_points(from, to, k)
	if pts.size() < 2: return Vector2.INF
	var tip: Vector2 = pts[pts.size() - 1]; var d: Vector2 = tip - pts[pts.size() - 2]; var chev := PackedVector2Array()
	if d.length_squared() > 0.0001:
		var a: Vector2 = d.normalized() * (Kit.ARC_CHEVRON * k)
		chev = PackedVector2Array([tip - a + a.orthogonal() * 0.62, tip, tip - a - a.orthogonal() * 0.62])
	for p in 2:
		var lc: Color = Color(GS.INK, 0.72) if p == 0 else col; var lw: float = Kit._halo(k) if p == 0 else Kit.wave_stroke(k)
		for i in range(pts.size() - 2, -1, -2): ci.draw_line(pts[i], pts[i + 1], lc, lw, true)
		if not chev.is_empty(): ci.draw_polyline(chev, lc, lw, true)
	return pts[pts.size() >> 1]


func _draw_blast_icon(ci: CanvasItem, center: Vector2, zone: String, col: Color) -> void:
	var w := Kit.wave_stroke(k)
	var r := (float(s(BLAST_ICON)) - w) * 0.5
	if zone == "DIRECT":
		ci.draw_arc(center, r * 0.69, 0, TAU, 32, col, w, true)
		for d: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
			ci.draw_line(center + d * r * 0.52, center + d * r, col, w, true)
	else:
		center.x -= r * 0.78
		for radius: float in [0.64, 1.13, 1.62]:
			ci.draw_arc(center, r * radius, -0.66, 0.66, 16, col, w, true)
	ci.draw_circle(center, r * 0.22, col, true, -1.0, true)


func _draw_wave_marks() -> void:
	if _wave.is_empty():
		return
	var ci := _wave_layer
	var steel := Kit.colour(&"edge_lit")
	var danger := Kit.colour(&"danger")
	var ghost: Vector2 = _wave.get("ghost", Vector2.INF)
	var has_ghost := ghost.is_finite()
	if has_ghost:
		for a: Dictionary in _wave.get("arcs", []):
			var lethal := bool(a.get("lethal", false))
			var from_pt: Vector2 = a.get("from", Vector2.INF); var mid: Vector2 = _draw_dashed_arc(ci, from_pt, ghost, danger if lethal else steel) if from_pt.is_finite() else Vector2.INF
			if lethal and mid.is_finite():
				Kit.draw_warn(ci, mid, k)
	var br: Rect2 = _wave.get("bracket", Rect2())
	if br.has_area():
		Kit.draw_brackets(ci, br, S_TEXT, k)
	var focus: Rect2 = _wave.get("focus", Rect2())
	if focus.has_area(): Kit.draw_brackets(ci, focus, danger, k)
	if _arrival_rect.has_area():
		ci.draw_rect(_arrival_rect, Color(GS.INK, 0.92))
		var ay := _arrival_rect.get_center().y - font_semi.get_height(s(17)) * 0.5 + font_semi.get_ascent(s(17))
		ci.draw_string(font_semi, Vector2(_arrival_rect.position.x + s(10), roundf(ay)), _wave.arrival, HORIZONTAL_ALIGNMENT_LEFT, -1, s(17), danger)
	var tag := _visible_tag
	var zone := str(_wave.get("blast", ""))
	if has_ghost and (_visible_exp != "" or tag != "" or zone != "") and wave_tag_rect.has_area():
		var warn := bool(_wave.get("lethal", false))
		var r := wave_tag_rect
		ci.draw_rect(r, Color(GS.INK, 0.92))
		ci.draw_rect(r, danger if warn else steel, false, maxf(1.0, k))
		var fs := s(17)
		var x := r.position.x + float(s(10))
		var base := roundf(r.get_center().y - font_semi.get_height(fs) * 0.5 + font_semi.get_ascent(fs))
		if _visible_exp != "":
			var cy: float = r.get_center().y
			if warn: Kit.draw_warn(ci, Vector2(x + float(s(Kit.MARK_SIZE)) * 0.5, cy), k); x += float(s(Kit.MARK_SIZE)) + float(s(8))
			var da := Vector2(float(s(EXP_DIAMOND_R)), 0.0); var dc := Vector2(x + da.x, cy)
			ci.draw_colored_polygon(PackedVector2Array([dc + da, dc + da.orthogonal(), dc - da, dc - da.orthogonal()]), Kit.colour(&"text_quiet") if _visible_exp_neutral else GS.FOE)
			x += da.x * 2.0 + float(s(6))
			ci.draw_string(font_num, Vector2(x, roundf(cy - font_num.get_height(fs) * 0.5 + font_num.get_ascent(fs))), _visible_exp, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, S_TEXT)
			x += font_num.get_string_size(_visible_exp, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + (float(s(10)) if zone != "" or tag != "" else 0.0)
		if zone != "":
			var at := tag.find(zone)
			var prefix := tag.left(at) if at >= 0 else tag
			if prefix != "":
				ci.draw_string(font_semi, Vector2(x, base), prefix, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, S_TEXT)
				x += font_semi.get_string_size(prefix, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
				tag = tag.trim_prefix(prefix)
				if tag == "" and not prefix.ends_with(" "): x += float(s(6))
		if warn and _visible_exp == "":
			Kit.draw_warn(ci, Vector2(x + float(s(Kit.MARK_SIZE)) * 0.5, r.get_center().y), k)
			x += float(s(Kit.MARK_SIZE)) + float(s(8))
		if zone != "":
			var icon_center := Vector2(x + s(BLAST_ICON) * 0.5, r.get_center().y)
			_draw_blast_icon(ci, icon_center, zone, danger if warn else Kit.colour(&"warn"))
			x += s(BLAST_ICON) + s(6)
		ci.draw_string(font_semi, Vector2(x, base), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, S_TEXT)


# for the trace: visible ship plates that sit under a HUD panel
func plate_names_under_panels() -> int:
	var blockers := hud_blockers()
	var n := 0
	for id in plates:
		var c: Control = plates[id]
		if c.visible and blockers.any(func(r: Rect2) -> bool: return c.get_rect().intersects(r)):
			n += 1
	return n


# Issue 4302 (B7): a combat callout says what happened by its colour and how much it matters by its size. Shields are
# Glacier, hull knocked off an enemy is gold, hull you lost is the kit's danger orange, a gain is green (Eclipse keeps its
# own violet: no green on Eclipse, issue 1641) and every other word is plain ivory. An enemy's section loss keeps the foe
# ring violet it was given (issue 4054 A7).
# Issue 4407: the three sizes sit close together, so a volley reads as a tally and not as a shout. A callout with a number
# is set in the HUD's figures, a plain word in its text face.
const FLOAT_SIZE: Array[int] = [17, 19, 22]   # light, solid, heavy
const FLOAT_SOLID := 10   # damage from which a callout is solid
const FLOAT_HEAVY := 25   # and heavy
const FLOAT_DEALT := Color("#ffd27a")
const FLOAT_TAKEN := Kit.MEANING[&"danger"]
const FLOAT_GAIN := Color("#a8f5b8")
const FLOAT_ECLIPSE := Color("#ddc4ff")
const FLOAT_GAIN_INKS: Array[Color] = [Color("#8ff0a0"), Color("#7dff9b"), Color("#ddc4ff")]   # the rules' own gain colours


# The biggest signed number a callout carries ("Critical −31 hull" is 31), 0 when it carries none.
static func float_amount(text: String) -> int:
	var best := 0
	for i in text.length():
		if text[i] in ["−", "-", "+"]:
			var word := text.substr(i + 1).get_slice("\n", 0).get_slice(" ", 0)
			if word.is_valid_int():
				best = maxi(best, word.to_int())
	return best


# shield, dealt, taken, gain or note, plus foe_loss for an enemy's lost section. ours: the struck ship is the player's.
static func float_role(text: String, col: Color, ours: bool) -> StringName:
	if text.to_lower().contains("shield") and not text.ends_with(" destroyed"):
		return &"shield"
	if text.ends_with(" destroyed"):
		return &"taken" if ours else &"foe_loss"
	if FLOAT_GAIN_INKS.any(func(ink: Color) -> bool: return ink.is_equal_approx(col)):
		return &"gain"
	if float_amount(text) > 0 and not text.contains("%"):
		if text.contains("+"):
			return &"gain"
		return &"taken" if ours else &"dealt"
	if text.begins_with("Critical"):
		return &"taken" if ours else &"dealt"
	return &"note"


static func float_tier(text: String, role: StringName, shield_break := false) -> int:
	if role == &"note":
		return 0
	var amount := float_amount(text)
	if role == &"foe_loss" or text.ends_with(" destroyed") or (text.begins_with("Critical") and amount > 0):
		return 2
	var tier := 2 if amount >= FLOAT_HEAVY else 1 if amount >= FLOAT_SOLID else 0
	if role == &"gain":
		return mini(tier, 1)   # a repair never outshouts a hit
	return maxi(tier, 1) if shield_break or text.begins_with("Shields down") or text.begins_with("Critical") else tier


static func float_colour(role: StringName, col: Color) -> Color:
	match role:
		&"shield": return GS.GLACIER
		&"dealt": return FLOAT_DEALT
		&"taken": return FLOAT_TAKEN
		&"gain": return FLOAT_ECLIPSE if col.is_equal_approx(FLOAT_ECLIPSE) else FLOAT_GAIN
		&"foe_loss": return col_of(col)
	return S_TEXT


# a floating callout over a ship ("-12 shield", "Miss", "Critical"); the battle scene moves and fades it
func make_float(text: String, col: Color, ours := false, shield_break := false) -> Label:
	var l := _label(text, FLOAT_SIZE[0], S_TEXT, font_semi)
	_halo(l)
	floats_root.add_child(l)
	style_float(l, text, col, ours, shield_break)
	return l


# A running total grows as its volley lands, so its words, colour and size are set together each time.
func style_float(l: Label, text: String, col: Color, ours: bool, shield_break := false) -> void:
	var role := float_role(text, col, ours)
	var ink := float_colour(role, col)
	var shield := role == &"shield"
	var broken := shield and (shield_break or text.begins_with("Shields down"))
	var style := [role, ink, k, broken]
	if l.text == text and l.get_meta(&"float_style", []) == style:
		return
	l.set_meta(&"float_style", style)
	var tier := float_tier(text, role, broken)
	l.text = text
	l.add_theme_font_override("font", font_num if float_amount(text) > 0 else font_semi)
	l.add_theme_font_size_override("font_size", s(FLOAT_SIZE[tier]))
	l.add_theme_color_override("font_color", ink)
	var heavy := not shield and (tier == 2 or text.begins_with("Critical"))
	var plate: StyleBoxFlat
	if shield:
		plate = GS.flat(Color(0.035, 0.055, 0.086, 0.86), 10, 4, k)
	elif heavy:
		plate = GS.flat(Color(0.055, 0.043, 0.031, 0.90), 11, 4, k)
	else:
		plate = GS.flat(Color(0.035, 0.047, 0.063, 0.80), 9, 4, k)
	plate.set_corner_radius_all(s(3))
	plate.set_border_width_all(maxi(2, s(2)) if heavy else maxi(1, s(1)))
	plate.border_color = ink if heavy else Color(ink, 0.45)
	if heavy and role == &"dealt":
		plate.border_color = Color("#ffb860")
	if broken:
		plate.border_width_bottom = maxi(2, s(2))
	plate.shadow_color = Color(Color.BLACK, 0.88 if heavy else 0.65)
	plate.shadow_size = s(8 if heavy else 4)
	plate.shadow_offset = Vector2(0, s(4 if heavy else 2))
	l.add_theme_stylebox_override("normal", plate)
	l.reset_size()

	# StyleBoxFlat shares one tint across all edges. Only the break's lower edge is solid.
	var bar := l.get_node_or_null(^"ShieldBreak") as ColorRect
	if broken:
		if bar == null:
			bar = ColorRect.new()
			bar.name = &"ShieldBreak"
			bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
			bar.color = GS.GLACIER
			l.add_child(bar)
		bar.position = Vector2(s(3), l.size.y - plate.border_width_bottom)
		bar.size = Vector2(l.size.x - 2 * s(3), plate.border_width_bottom)
	elif bar != null:
		bar.free()


func remove_plate(id: String) -> void:
	plates_root.remove_ship(id)


# ---------------------------------------------------------------- onboarding tip card and end card

func show_tipcard(id: String, title: String, body: String) -> void:
	hide_tipcard()
	dtip.visible = false   # issue 4030: a deck button's hover tip never sits over a teaching card
	_last["show_tipcard"] = [id, title, body]
	# the orders sheet's one kind of box besides the action (R191, screens.md 2): a near-black square with a hairline edge;
	# the name in Big Shoulders, the sentences in the second strength, "Got it" a quiet secondary button so End ship keeps the one ember CTA (issue 5236). No frame marks.
	tipcard = PanelContainer.new()
	tipcard.name = "tipcard"
	tipcard.add_theme_stylebox_override("panel", _tipbox(20, 16))
	tipcard.mouse_filter = Control.MOUSE_FILTER_STOP
	# the battle's place: top right, the sheet's margin plus the tip column in from the edge (the campaign moves it, campaign_tips.gd)
	tipcard.anchor_left = 1.0
	tipcard.anchor_right = 1.0
	tipcard.anchor_top = 0.0
	tipcard.anchor_bottom = 0.0
	tipcard.offset_left = -s(M + COL_W + 22 + 380)
	tipcard.offset_right = -s(M + COL_W + 22)
	tipcard.offset_top = s(86)
	tipcard.offset_bottom = s(86)
	tipcard.grow_vertical = Control.GROW_DIRECTION_END
	root.add_child(tipcard)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", s(12))
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tipcard.add_child(v)
	var tl := _label(title.to_upper(), 28, S_TEXT, font_name)
	tl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tl.custom_minimum_size = Vector2(s(340), 0)
	v.add_child(tl)
	var b := _rich("[color=#%s]%s[/color]" % [S_TEXT2.to_html(false), recol(body)], 18)
	b.custom_minimum_size = Vector2(s(340), 0)
	v.add_child(b)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", s(12))
	var ok: Button = _button("Got it", "tip_ok", id, false)
	row.add_child(ok)
	var off := _button("Disable Tips", "tip_off")   # issue 3999 (R177, from Arm B): the full words moved to its tip
	off.tooltip_text = "Turn off all teaching tips."
	off.add_theme_color_override("font_color", S_TEXT2)
	row.add_child(off)
	v.add_child(row)
	# Issue 5236: keep the button row at its pre-change CTA height so tipcard placement stays unchanged at tight scales.
	var cta_min_y: float = root.theme.get_stylebox("normal", UiF2.VAR_BTN_CTA).get_minimum_size().y
	row.custom_minimum_size.y = ok.get_minimum_size().y + maxf(0.0, cta_min_y - ok.get_theme_stylebox("normal").get_minimum_size().y)
	_sync_tipcard()
	if tipcard.visible:
		H5.panel_arrive(tipcard, k, comms_still, false)


func hide_tipcard() -> void:
	_last.erase("show_tipcard")
	if tipcard != null:
		tipcard.queue_free()
		tipcard = null


# issue 1559 item 13: the card holds the keyboard through the shared trap (ui/theme/modal_focus.gd), so a menu opened over
# it (Esc) hands focus back to the card when it closes and Enter or Space work again. While another overlay is open (Esc
# pressed inside the 0.75 s beat) the card waits; hide_menu calls this again at once.
# Issue 1482: the timers hold a weak reference, never the button itself: an end card closed (or a battle left) inside the
# beat frees the button, and a lambda that captured it logs "Lambda capture at index 0 was freed" when it fires.
func _grab_end_focus(first_ref: WeakRef) -> void:
	var first = first_ref.get_ref()
	if not is_inside_tree() or endcard == null or not is_instance_valid(endcard) or first != _end_first or not is_instance_valid(first) \
		or not (first as Button).is_visible_in_tree():
		return
	if endcard.get_node_or_null("modal_focus") != null:
		return   # already holds it
	if ModalFocus.any_open():
		get_tree().create_timer(0.25).timeout.connect(_grab_end_focus.bind(first_ref), CONNECT_ONE_SHOT)
		return
	ModalFocus.attach(endcard, first)


# Keep the menu's indexed rows and the end card inside the same authored frame.
func _modal(pad_x: float, pad_y: float) -> Array:
	var p := PanelContainer.new()
	UiF2.style_panel(p, UiF2.VAR_MODAL, k, pad_x, pad_y)
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	# A deployment grid draws above root but ignores GUI input.
	p.z_index = 1
	root.add_child(p)
	return [p, p]


# Issues 4302 (A6) and 4407: a won campaign battle's result is a compact card near the top of the board, because its prize
# screen follows at once. Every other result keeps the centred card.
var end_brief := false
const BRIEF_W := 540.0       # design px: the card's width...
const BRIEF_MIN_W := 440.0   # ...the least it narrows to...
const BRIEF_SHARE := 0.56    # ...and the most of the window it may take
const BRIEF_Y := 76.0        # design px: its top
const BRIEF_PAD := 28.0
const BRIEF_CTA := Vector2(280, 50)


# The compact card's place. A window with less room for it between the turn block and the enemy's block narrows it; one
# without even its least width there (1280 wide at 1.3) seats it whole under those blocks instead.
func _seat_brief() -> void:
	if not is_instance_valid(endcard) or not endcard.has_meta("brief"):
		return
	ledger.ensure_layout()
	var vs := get_viewport().get_visible_rect().size
	var half := vs.x * 0.5
	var gap := float(s(10))
	var corners: Array[Rect2] = []
	for r: Rect2 in [ledger.turn_r, ledger.rail_r, ledger.menu_r, ledger.foe_r]:
		if r.has_area() and not (ledger.range_deck and r == ledger.rail_r):   # the fleet strip is at the foot, far under the card
			corners.append(r)
	var room := vs.x
	for r in corners:
		room = minf(room, maxf(r.position.x - half, half - r.end.x) * 2.0 - gap * 2.0)
	var least := float(s(BRIEF_MIN_W))
	var want := clampf(float(s(BRIEF_W)), least, maxf(vs.x * BRIEF_SHARE, least))
	if room >= least:
		want = minf(want, room)
	var words: Control = endcard.get_meta("brief", null)
	words.custom_minimum_size.x = roundf(want - (endcard.get_theme_stylebox("panel").get_minimum_size().x))
	var card := Rect2(half - want * 0.5, float(s(BRIEF_Y)), want, endcard.get_combined_minimum_size().y)
	for r in corners:   # each side's lower block comes after the one above it
		if card.intersects(r):
			card.position.y = r.end.y + gap
	endcard.offset_top = card.position.y
	endcard.offset_bottom = card.position.y


# The result in the brief card's order: why it was won, the count, then the admiral's word.
func _brief_words(body: String) -> Array[Label]:
	var out: Array[Label] = []
	var parts := body.split("\n\n", false, 1)
	if parts.is_empty():
		return out
	for line in parts[0].split("\n", false):
		out.append(_label(line, 18, S_TEXT))
	if parts.size() > 1:
		out.append(_label(parts[1], 17, S_TEXT2))
	for l in out:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return out


func show_end(title: String, body: String, win: bool, external := false, continue_label := "Continue") -> void:
	hide_end()
	_last["show_end"] = [title, body, win, external, continue_label]
	end_block = ModalFocus.blocker(root)
	end_block.mouse_force_pass_scroll_events = false
	var brief := end_brief and win and external
	var mw := _modal(BRIEF_PAD, 18) if brief else _modal(40, 30)
	endcard = mw[0]
	for c in [menu_block, menu]:
		if is_instance_valid(c) and root.is_ancestor_of(c):
			c.move_to_front()
	# Issue 4407: the fight is over, so nothing it left hovering or pinned may sit over the board behind the result.
	tip.visible = false
	dtip.visible = false
	if target_card != null:
		target_card.clear_hover()
		target_card.unpin()
	_sync_board_layers()
	_sync_tipcard()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", s(8 if brief else 14))
	(mw[1] as Control).add_child(v)
	var t := _label(title.to_upper(), 36 if brief else 56, S_EMBER if win else S_TEXT, font_name)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	if brief:
		for l in _brief_words(body):
			v.add_child(l)
	else:
		var b := _label(body, 19, S_TEXT2)
		b.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.custom_minimum_size = Vector2(s(520), 0)
		v.add_child(b)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", s(14))
	if external:
		var next := _button(continue_label, "continue", null, true, true)
		next.name = &"BattleResultContinue"
		if brief:
			Kit.go(next, k)
		row.add_child(next)
	else:
		row.add_child(_button("Fight again", "restart", null, true, true))
		row.add_child(_button("Quit", "quit", null, false, true))
	for c in row.get_children():
		(c as Button).custom_minimum_size = Vector2(s(BRIEF_CTA.x), s(BRIEF_CTA.y)) if brief else Vector2(s(180), s(56))
	if brief:
		var air := Control.new()   # the button stands off the words by more than one of their lines does
		air.custom_minimum_size.y = s(2)
		v.add_child(air)
	v.add_child(row)
	if brief:
		endcard.set_meta("brief", v)
		endcard.anchor_top = 0.0
		endcard.anchor_bottom = 0.0
		endcard.grow_vertical = Control.GROW_DIRECTION_END
		_draw_legend()
		_seat_brief()
	# keyboard focus on the first button, after a beat: a Space still held down to hurry the last enemy turn must not
	# press Continue the moment the card appears (the battle's own 0.5 s guard on Space, battle.gd _on_key)
	var first := row.get_child(0) as Button
	_end_first = first
	H5.panel_arrive(endcard, k, comms_still, false)
	get_tree().create_timer(0.75).timeout.connect(_grab_end_focus.bind(weakref(first)), CONNECT_ONE_SHOT)


# the in-battle menu (Esc with nothing to cancel, or Menu on the sheet): items are [text, action, arg]. body, when given,
# is a paragraph under the title (the Keys page).
var menu: PanelContainer
var menu_block: Control = null   # issue 1559 item 1: the clear sheet under the menu that keeps clicks off the board
var menu_tag := ""
# Issue 4302 (B1): under main.gd the battle's menu is the game's one pause menu (ui/pause_menu.gd), on its own layer.
# While it is up its card stands in as `menu`, so every "is the menu up" gate (orders, camera keys, Retreat, a playtest
# note's screen name) holds without a second flag.
var menu_host: CanvasLayer = null
var key_bindings_drawer: Control = null
var _kb_rm := false
var _kb_on_changed := Callable()
var _kb_on_close := Callable()


func is_key_bindings_open() -> bool:
	return key_bindings_drawer != null and is_instance_valid(key_bindings_drawer)


func open_key_bindings(rm := false, on_changed := Callable(), on_close := Callable()) -> void:
	if is_key_bindings_open():
		return
	hide_menu()
	if plates_root != null and is_instance_valid(plates_root):
		plates_root.visible = false
	_kb_rm = rm
	_kb_on_changed = on_changed
	_kb_on_close = on_close
	key_bindings_drawer = KeyBindingsDrawer.open(root, k, rm, true, _on_kb_changed, _on_kb_closed)
	_sync_boss_focus()


func _on_kb_changed(overrides: Dictionary) -> void:
	_sync_log_close_tip()
	if ledger != null and is_instance_valid(ledger):
		ledger.mark()
	if target_card != null and is_instance_valid(target_card) and target_card.is_pinned():
		target_card.set_pinned_ship(target_card.pinned_data, target_card.pinned_anchor, target_card.pinned_ship_rect)
	if _kb_on_changed.is_valid():
		_kb_on_changed.call(overrides)


func _on_kb_closed() -> void:
	key_bindings_drawer = null
	var cb := _kb_on_close
	_kb_on_close = Callable()
	_kb_on_changed = Callable()
	if cb.is_valid():
		cb.call()
	_sync_board_layers()


func show_menu(title: String, items: Array, row := -1, body := "", tag := "") -> void:
	# a toggle in the menu builds it again: keep the keyboard on the same row
	var refocus := row if row >= 0 else 0
	if row < 0 and menu != null and is_instance_valid(menu):
		var fo := get_viewport().gui_get_focus_owner()
		if fo != null and menu.is_ancestor_of(fo):
			refocus = maxi(0, fo.get_index() - 1)   # row 0 is the title label
	hide_menu()
	clear_hover_ship()   # issue 4357: no hover readout behind the menu; set_hover_ship stays quiet until hide_menu
	_hide_tips()
	menu_tag = tag
	_last["show_menu"] = [title, items, body, tag]
	# issue 1559 item 1: the menu is modal. A clear sheet under it eats every click (the board, the sheet, the log), the
	# keyboard stays inside it (ui/theme/modal_focus.gd), and battle.gd lets only Esc through to the battle.
	menu_block = ModalFocus.blocker(root)
	# Issue 4054 B4: a 50% dark scrim under the menu, so the board's plates and floats behind it go quiet.
	var scrim := ColorRect.new()
	scrim.name = "menu_scrim"
	scrim.color = Color(GS.INK, MENU_SCRIM_A)
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	menu_block.add_child(scrim)
	# Issue 4054 B4 (from arm C): the floating ship plates step out while the menu is up, so no name or pip row reads
	# through the scrim; hide_menu brings them back.
	if plates_root != null and is_instance_valid(plates_root):
		plates_root.visible = false
	var mw := _modal(30, 22)
	menu = mw[0]
	_sync_boss_focus()
	ModalFocus.attach(menu)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", s(2))
	v.custom_minimum_size = Vector2(s(360), 0)
	# issue 1559 item 2: the rows scroll inside a box no taller than the screen (about 20 rows ran off the top and bottom at
	# Large and Larger, and the UI scale toggle lives in this menu). The keyboard scrolls it (follow_focus); row 0 is still
	# the title, so the rows keep their indices.
	var sc := ScrollContainer.new()
	sc.name = "menu_scroll"
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.follow_focus = true
	(mw[1] as Control).add_child(sc)
	sc.add_child(v)
	var t := _label(title.to_upper(), 40, S_TEXT, font_name)
	v.add_child(t)
	for it in items:
		if str(it[1]) == "---":
			v.add_child(_menu_divider())   # issue 4054 B4: a section divider (never a button, never focused)
			continue
		var bt := _button(str(it[0]), str(it[1]), it[2] if it.size() > 2 else null, it == items[0], true)
		bt.alignment = HORIZONTAL_ALIGNMENT_LEFT
		bt.custom_minimum_size.y = s(42)   # issue 3763: 21 rows at s(44) ran 20 px past the box at 2560x1377
		v.add_child(bt)
	if body != "":
		var bl := _rich(recol(body), 18)
		bl.custom_minimum_size = Vector2(s(560), 0)
		v.add_child(bl)
	var want := v.get_combined_minimum_size()
	var room: float = get_viewport().get_visible_rect().size.y - float(s(22)) * 2.0 - float(s(16)) * 2.0
	var tall := want.y > room
	sc.custom_minimum_size = Vector2(want.x + (float(sc.get_v_scroll_bar().get_combined_minimum_size().x) + s(6) if tall else 0.0), minf(want.y, maxf(room, float(s(120)))))
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if tall else ScrollContainer.SCROLL_MODE_DISABLED
	if items.size() > 0:
		var at := 1 + mini(refocus, v.get_child_count() - 2)
		while at < v.get_child_count() - 1 and not (v.get_child(at) is Button):
			at += 1   # a divider holds no focus: the next row takes it
		if v.get_child(at) is Button:
			_focus_menu_button.call_deferred(v.get_child(at))


const MENU_SCRIM_A := 0.5


# Issue 4054 B4: a menu section divider: a hairline with a little air above and below.
func _menu_divider() -> Control:
	var d := Control.new()
	d.name = "menu_divider"
	d.set_meta("menu_divider", true)   # a second divider in the same list is renamed by the engine; the meta stays
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	d.focus_mode = Control.FOCUS_NONE
	d.custom_minimum_size = Vector2(0, s(4))   # with the row gaps, two of these still fit every row at 2560x1377 unscrolled
	d.draw.connect(func() -> void:
		var y := roundf(d.size.y * 0.5)
		d.draw_line(Vector2(s(6), y), Vector2(d.size.x - s(6), y), Color(S_HAIR, 0.9), maxf(1.0, float(s(1)))))
	return d


func _focus_menu_button(button: Button) -> void:
	# A scale change can replace this menu before deferred focus runs.
	if is_instance_valid(button) and button.is_inside_tree() and is_instance_valid(menu) and menu.is_ancestor_of(button):
		button.grab_focus()


# cut-in letterbox bars
var bars: Array = []


func letterbox(on: bool) -> void:
	_last["letterbox"] = on
	if bars.is_empty():
		for top_bar in [true, false]:
			var b := ColorRect.new()
			b.color = Color(0, 0, 0, 1)
			b.mouse_filter = Control.MOUSE_FILTER_IGNORE
			b.anchor_left = 0.0
			b.anchor_right = 1.0
			b.anchor_top = 0.0 if top_bar else 0.91
			b.anchor_bottom = 0.09 if top_bar else 1.0
			b.visible = false
			root.add_child(b)
			bars.append(b)
	for b in bars:
		(b as ColorRect).visible = on
	_sync_board_layers()
	_sync_panels()


# The marks the HUD draws over the board: ship plates, the planned spot's arcs and tag, off-screen markers, callouts. One
# place decides each, so closing a menu can never bring the plates back over a result or into Cinematic view (issue 4407).
func _sync_board_layers() -> void:
	if plates_root == null or not is_instance_valid(plates_root):
		return
	_seat_watch()
	var clear := cinematic or is_instance_valid(endcard)
	if clear: set_wave_marks({})
	plates_root.visible = not clear and not _menu_up() and not is_key_bindings_open()
	_wave_layer.visible = not clear
	_edge_layer.visible = not clear and not bool(_last.get("letterbox", false))
	floats_root.visible = not cinematic
	# the open full log's own Close and scroll bar would still take clicks under a transparent parent: it steps out of a
	# cut-in, Cinematic view and a result card whole, and comes back open (Artoo on PR 1601)
	if log_panel != null:
		log_panel.visible = _full_log_visible()


func show_ship_plates(on: bool) -> void:
	(plates_root as PlatePack).plates_off = not on


# Issue 4407: Cinematic view. Everything the HUD owns steps aside, as for a cut-in but without the bars; the toast lane
# stays, since it names the key that brings the HUD back. Menus, a result card and the loading cover still open over it.
func set_cinematic_mode(on: bool) -> void:
	if on == cinematic:
		return
	cinematic = on
	_sync_board_layers()
	_sync_panels()


func _sync_panels() -> void:
	var cut := bool(_last.get("letterbox", false))
	var on := cut or cinematic
	banner_lbl.visible = not on
	toast_lbl.visible = not cut
	# issue 1559 item 12: the faded sheet, log and legend let the mouse through to the cut-in (a click skips it, no hover
	# tips pop over it, a hidden fleet slot cannot pick a ship); item 19: the teaching tip card steps out of the cut-in too
	for c in [ledger, log_panel, legend]:
		if c != null:
			c.modulate.a = 0.0 if on else 1.0
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE if on else Control.MOUSE_FILTER_STOP
	if _deck_word_halo != null and is_instance_valid(_deck_word_halo):
		_deck_word_halo.modulate.a = 0.0 if on else 1.0
		_sync_deck_word_halo()
	if target_card != null:
		target_card.visible = not cinematic
		target_card.modulate.a = 0.0 if on else 1.0
		if target_card.pinned_card != null:
			target_card.pinned_card.mouse_filter = Control.MOUSE_FILTER_IGNORE if on else Control.MOUSE_FILTER_STOP
		if on:
			target_card.clear_hover()
	aichip.visible = aichip.text != "" and not cinematic
	_draw_legend()
	if on and tip != null:
		tip.visible = false
		dtip.visible = false
	_sync_tipcard()
	if not on:
		_layout()


# issue 1559 item 19: the teaching tip card is hidden (kept, not dismissed) under the end card, during a cut-in and in
# Cinematic view
func _sync_tipcard() -> void:
	if tipcard != null and is_instance_valid(tipcard):
		tipcard.visible = not cinematic and not bool(_last.get("letterbox", false)) and (endcard == null or not is_instance_valid(endcard))


# the loading cover while the battle warms up its shaders
var load_cover: ColorRect


func loading(on: bool) -> void:
	_last["loading"] = on
	if on and load_cover == null:
		load_cover = ColorRect.new()
		load_cover.color = Color(GS.INK, 1.0)
		load_cover.set_anchors_preset(Control.PRESET_FULL_RECT)
		load_cover.mouse_filter = Control.MOUSE_FILTER_STOP
		var l := _label("PREPARING THE BATTLE", 40, S_TEXT, font_name)
		l.set_anchors_preset(Control.PRESET_CENTER)
		l.grow_horizontal = Control.GROW_DIRECTION_BOTH
		l.grow_vertical = Control.GROW_DIRECTION_BOTH
		load_cover.add_child(l)
		# issue 1434: a count under the title while the ships are built a few per frame, so the cover visibly moves
		load_count = _label("", 22, S_TEXT, font_name)
		load_count.set_anchors_preset(Control.PRESET_CENTER)
		load_count.grow_horizontal = Control.GROW_DIRECTION_BOTH
		load_count.grow_vertical = Control.GROW_DIRECTION_BOTH
		load_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		load_count.offset_top = s(56)
		load_count.offset_bottom = s(56)
		load_count.modulate.a = 0.75
		load_cover.add_child(load_count)
		root.add_child(load_cover)
	elif not on and load_cover != null:
		load_cover.queue_free()
		load_cover = null
		load_count = null
	_sync_boss_focus()


var load_count: Label


# issue 1434: "SHIPS READY 7 / 24" on the cover; a total of 0 clears it (the warm-up after the ships are built)
func loading_count(n: int, total: int) -> void:
	if load_count == null or not is_instance_valid(load_count):
		return
	load_count.text = "SHIPS READY %d / %d" % [n, total] if total > 0 else ""


# Issue 529 (PR 533): a tree prompt (a "you may" skill's yes or no, a Chorus role) takes the shot's place in the sheet,
# with the skill's name, one line that says what the choice does, and its choices numbered. Keys 1 to 3 pick (battle.gd),
# so does a click. It stays until answered: the rules hold the open prompt (view().ask). ask_panel is the sheet while a
# prompt is open, so battle.gd's "a prompt is open" test (hud.ask_panel != null) reads as before.
func show_ask(a: Dictionary) -> void:
	var key := "%s|%s|%s" % [str(a.get("kind")), str(a.get("key")), str(a.get("id", ""))]
	if ask_panel != null and ask_key == key:
		return
	_last["show_ask"] = [a]
	ask_key = key
	ledger.ask = a
	ledger.mark()
	ask_panel = ledger
	_seat_watch()


func hide_ask() -> void:
	_last.erase("show_ask")
	ask_key = ""
	if ledger != null:
		ledger.ask = {}
		ledger.mark()
	ask_panel = null
	_seat_watch()


# the menu row the keyboard is on (row 0 is the first item), or -1 with no menu or no focus in it
func menu_row() -> int:
	if menu == null or not is_instance_valid(menu):
		return -1
	var fo := get_viewport().gui_get_focus_owner()
	if fo != null and menu.is_ancestor_of(fo):
		return maxi(0, fo.get_index() - 1)   # row 0 is the title label
	return -1


# Null means no menu may open now, and the host already held needs nothing: hiding first would close the very menu asked for.
func hold_menu(host: CanvasLayer) -> void:
	if host == null or (is_instance_valid(menu_host) and host == menu_host):
		return
	hide_menu()
	clear_hover_ship()   # issue 4357: as show_menu does
	_hide_tips()
	menu_host = host
	menu = host.card
	host.closed.connect(hide_menu, CONNECT_ONE_SHOT)
	host.rebuilt.connect(_hold_card)
	if plates_root != null and is_instance_valid(plates_root):
		plates_root.visible = false
	_sync_boss_focus()


# Issue 4741: a menu over the battle hides the pointer's words, and show_tip and _ledger_tip stay quiet until it closes. The
# next move of the pointer after Resume asks for them again.
func _hide_tips() -> void:
	tip.visible = false
	dtip.visible = false


func _hold_card() -> void:
	if is_instance_valid(menu_host) and not menu_host.is_queued_for_deletion():
		menu = menu_host.card


func _menu_up() -> bool:
	return is_instance_valid(menu) or is_instance_valid(menu_host)


func hide_menu() -> void:
	_last.erase("show_menu")
	menu_tag = ""
	var host := menu_host
	menu_host = null
	if is_instance_valid(host):
		menu = null
		host.close()
	if menu != null:
		menu.queue_free()
		menu = null
	if menu_block != null and is_instance_valid(menu_block):
		menu_block.queue_free()
	menu_block = null
	_sync_board_layers()   # issue 4054 B4: the plates come back with the board
	if endcard != null and is_instance_valid(endcard) and _end_first != null and is_instance_valid(_end_first):
		_grab_end_focus.call_deferred(weakref(_end_first))


func hide_end() -> void:
	_last.erase("show_end")
	if endcard != null:
		endcard.queue_free()
		endcard = null
	_end_first = null
	if is_instance_valid(end_block):
		end_block.queue_free()
	end_block = null
	_draw_legend()
	_sync_board_layers()
	_sync_tipcard()


func _process(dt: float) -> void:
	var vs := get_viewport().get_visible_rect().size
	if vs != _built_vs:
		if _resize_t < 0.0:
			_resize_t = 0.12
		_resize_t = maxf(0.0, _resize_t - dt)
		if (_resize_t <= 0.0 or Engine.get_process_frames() < 30) and _tc_search_frame != Engine.get_process_frames():
			_resize_t = -1.0
			_rebuild()
	if _banner_dur > 0.0:
		_banner_t += dt
		var a := 1.0
		if comms_still:
			a = 1.0 if _banner_t <= _banner_dur else 0.0
		elif _banner_t < 0.18:
			a = _banner_t / 0.18
		elif _banner_t > _banner_dur:
			a = maxf(0.0, 1.0 - (_banner_t - _banner_dur) / 0.3)
		banner_lbl.modulate.a = a
		if _banner_t > _banner_dur + (0.0 if comms_still else 0.3):
			_banner_dur = 0.0
	if _toast_t > 0.0:
		_toast_t -= dt
		toast_lbl.modulate.a = (1.0 if _toast_t > 0.0 else 0.0) if comms_still else clampf(_toast_t / 0.4, 0.0, 1.0)
	if root != null:
		_layout()
	_tc_search_frame = -1


# Issue 4302: at the larger UI scales the deck fills the right side up to the enemy's block, so the terrain key or a tip
# card under that block would cover the folded Log, the gun list or the orders. It then stands left of the corner blocks,
# and a card too tall for that stands left of the deck, at the top, where the ship you picked seldom is. The full Log,
# while open, covers that whole side by design.
# Issue 4741: none of those three seats may cover any other panel. With all three taken it goes to the nearest clear spot on
# the screen, and only when there is none may it cover something (see _keep_off).
func _clear_of_deck(at: Vector2, size: Vector2, also: Rect2, card := Rect2()) -> Vector2:
	if _full_log_visible():
		return at.round()
	for avoid: Array in _keep_off(also, card):
		var seat := _seat_off(avoid, at, size, also)
		if seat.is_finite():
			return seat
	# Issue 4596 (P2-11): a part too big for all that still stays whole on screen, its bottom edge included.
	return at.clamp(Vector2.ZERO, (root.get_viewport_rect().size - size).max(Vector2.ZERO)).round()


# A seat clear of these panels: one of the three beside the deck, or else the nearest there is. INF when there is none.
func _seat_off(avoid: Array, at: Vector2, size: Vector2, also: Rect2) -> Vector2:
	# deck is what a part may stand beside. The round and the fleet are at the far left, so in deck they would put the seat
	# beside it off the screen.
	var deck: Array = [ledger.weapons_r, ledger.orders_r, ledger.end_r, ledger.log_r, also].filter(func(r: Rect2) -> bool: return r.has_area())
	var corner := minf(ledger.foe_r.position.x if ledger.foe_r.has_area() else at.x + size.x,
		ledger.menu_r.position.x if ledger.menu_r.has_area() else at.x + size.x)
	var side := corner
	for r: Rect2 in deck:
		side = minf(side, r.position.x)
	var gap := float(s(10))
	var window := Rect2(Vector2.ZERO, root.get_viewport_rect().size)
	var spots: Array[Vector2] = [at, Vector2(corner - size.x - gap, ledger.menu_r.position.y), Vector2(side - size.x - gap, ledger.menu_r.position.y)]
	for spot in spots:
		if window.encloses(Rect2(spot, size)) and not avoid.any(func(r: Rect2) -> bool: return r.intersects(Rect2(spot, size))):
			return spot.round()
	var seat := clear_tip_position(at.round(), size, window.grow(-gap), avoid, gap)
	return seat if seat.is_finite() else clear_tip_position(at.round(), size, window, avoid, 0.0)   # touching its neighbours


# Issue 4741: what a part keeps off, best first. It starts with every panel and gives them up in turn, the Log first: its one
# button is a setting too. The key (also is empty) then gives up the guns, then the rest, and never the round, the fleet, the
# Orders deck or a tip card seated before it (card). A tip card gives up the round and the fleet, but not the fleet's head, where
# Hide Fleet and Show Fleet stand. Then the ship and the enemy, which take no clicks, then the rest, the head last. It never
# covers the open key or the Orders deck, nor any of the range deck's strip.
func _keep_off(also: Rect2, card := Rect2()) -> Array[Array]:
	var has_area := func(r: Rect2) -> bool: return r.has_area()
	var panels: Array = (ledger.blockers + [also, card, target_card.pinned_rect(), watch_rect(), _plan_rect()]).filter(has_area)
	var off := func(gone: Array) -> Array: return panels.filter(func(r: Rect2) -> bool: return not r in gone)
	var lists: Array[Array] = []
	if comms.visible and watch_rect().has_area():   # issue 4799: the pill leaves less room, so look first for a seat off the captain's banner too
		lists = [panels + [_comms_home()], off.call([ledger.log_r]) + [_comms_home()]]
	if not also.has_area():
		lists.append_array([panels, off.call([ledger.log_r]), off.call([ledger.log_r, ledger.weapons_r]), [ledger.orders_r, ledger.end_r, ledger.turn_r, ledger.rail_r, card, watch_rect(), _plan_rect()].filter(has_area)])
		return lists
	var left := [ledger.log_r, ledger.turn_r, ledger.rail_r]
	var tall: float = ledger.rail_r.size.y if ledger.range_deck else minf(ledger.rail_r.size.y, s(44))   # every tile of the strip picks a ship
	var head := [Rect2(ledger.rail_r.position, Vector2(ledger.rail_r.size.x, tall))].filter(has_area)
	var never := [ledger.orders_r, ledger.end_r, also, watch_rect(), _plan_rect()].filter(has_area)
	var most: Array = off.call(left + [ledger.ship_r, ledger.foe_r])
	lists.append_array([panels, off.call([ledger.log_r]), off.call(left) + head, most + head])
	if ledger.range_deck:   # the enemy card gives way, then the guns. The strip never does: it is how the player picks a ship
		lists.append_array([most.filter(func(r: Rect2) -> bool: return r != target_card.pinned_rect()) + head, never + head])
	else:
		lists.append_array([never + head, never])
	return lists


# Issue 4741: the terrain key's seat. A long one at a large UI scale can be too tall for any clear spot, so it is cut to the
# tallest clear column and its rows scroll. Its rows are measured afresh each time, so it is whole again as soon as it fits.
func _key_seat(right: float, below: float, card := Rect2()) -> Rect2:
	var size := _legend_size()
	if not _full_log_visible():
		var least := _legend_size(float(s(LEGEND_READ)))
		var gap := float(s(10))
		var bounds := Rect2(Vector2.ZERO, root.get_viewport_rect().size).grow(-gap)
		for avoid: Array in _keep_off(Rect2(), card):
			if _seat_off(avoid, Vector2(right - size.x, below), size, Rect2()).is_finite():
				break
			var tallest := minf(size.y, clear_height(least.x, bounds, avoid, gap))
			if tallest >= least.y:
				size = Vector2(least.x, tallest)
				break
			least = _legend_size(float(s(LEGEND_MIN)))
	return Rect2(_clear_of_deck(Vector2(right - size.x, below), size, Rect2(), card), size)


# The key and the tip card stand under the corner's words on the right. A key seated first can take the one place the card had. The
# card then tries first and the key goes round it, scrolling if it must. On the range deck they stay so when that covers less.
func _seat_key_and_card(right: float, below: float) -> void:
	var key := _key_seat(right, below) if legend != null and legend.visible else Rect2()
	if is_instance_valid(tipcard):
		_refit(tipcard)
		var size := tipcard.size
		var under := key.end.y + s(10) if key.has_area() and key.position.y >= below - 1.0 else below
		var card := Rect2(_clear_of_deck(Vector2(right - size.x, under + s(6)), size, key), size)
		var panels: Array = ledger.blockers.filter(func(r: Rect2) -> bool: return r != ledger.log_r) + [target_card.pinned_rect()]
		var covers := func(a: Rect2, b: Rect2) -> int:
			return 99 * int(a.intersects(b)) + panels.reduce(func(n: int, r: Rect2) -> int: return n + int(r.intersects(a)) + int(r.intersects(b)), 0)
		if ledger.range_deck and key.has_area() and not _full_log_visible() and covers.call(key, card) > 0:
			var first := Rect2(_clear_of_deck(Vector2(right - size.x, below + s(6)), size, Rect2()), size)
			var after := _key_seat(right, below, first)
			if covers.call(after, first) < covers.call(key, card):
				card = first
				key = after
		tipcard.position = card.position
	if key.has_area():
		_fit_legend(key.size.y)
		legend.position = key.position


# The height of the tallest clear column this wide. Its top touches the bounds or the foot of a panel, and its side a panel's side.
static func clear_height(width: float, bounds: Rect2, avoid: Array, room: float) -> float:
	var pads := avoid.map(func(r: Rect2) -> Rect2: return r.grow(room))
	var xs := [bounds.position.x, bounds.end.x - width]
	var ys := [bounds.position.y]
	for pad: Rect2 in pads:
		xs.append_array([floorf(pad.position.x - width), ceilf(pad.end.x)])
		ys.append(ceilf(pad.end.y))
	var best := 0.0
	for x: float in xs:
		if x < bounds.position.x or x + width > bounds.end.x: continue
		for y: float in ys:
			if y < bounds.position.y: continue
			var foot := bounds.end.y
			for pad: Rect2 in pads:
				if pad.position.x < x + width and pad.end.x > x and pad.end.y > y:
					foot = minf(foot, pad.position.y)
			best = maxf(best, floorf(foot - y))
	return best


# Issue 4799: the captain's banner takes the ledger's slot, or the nearest clear one under a pill on the second line and the round
# banner's line below it.
func _comms_home() -> Rect2:
	var slot: Rect2 = ledger.comms_slot
	var pill := watch_rect()
	if not pill.has_area() or not slot.grow(float(s(4))).intersects(pill):
		return slot
	var view := Rect2(Vector2.ZERO, root.get_viewport_rect().size)
	var lane := Rect2(0.0, pill.position.y, view.size.x, pill.size.y + float(s(96)))
	for avoid: Array in [ledger.blockers + [lane, target_card.pinned_rect()], ledger.blockers + [pill]]:
		var at := clear_tip_position(slot.position, slot.size, view, avoid, float(s(8)))
		if at.is_finite():
			return Rect2(at.round(), slot.size)
	return slot


# Every frame: keep each part in its region (see the top of this file). Cheap: a handful of rects.


func _layout_panels() -> void:
	var vs := root.get_viewport_rect().size
	_refit_hovers()
	_sync_plan()
	_sync_target_card_dock()
	var col := _column()
	_layout_log()
	_seat_watch()
	if not comms.current.is_empty() or not comms.pending.is_empty():
		ledger.ensure_layout()
		comms.place(_comms_home(), k, comms_still, ledger.visible and not log_open and not cinematic
			and not is_instance_valid(menu) and not is_instance_valid(endcard) and not is_key_bindings_open()
			and not bool(_last.get("loading", false)) and ledger.ask.is_empty())
	# top right, under the enemy faction card: the terrain key, right aligned at the sheet's right margin
	ledger.ensure_layout()
	var right := _safe_band().y - s(Ledger.MARGIN)
	var below: float = (float(ledger.foe_r.end.y) + float(s(10))) if ledger.foe_r.has_area() else float(s(140))
	var under_foe := below
	below = _under_watch(below)
	if is_instance_valid(plan_card) and plan_card.visible:
		for _p in 2:
			var bottom := below + plan_card.full_height + s(6)
			if ledger.plan_bottom == bottom:
				break
			ledger.plan_bottom = bottom
			ledger.mark()
			_sync_target_card_dock()
			_layout_log()
			_seat_watch()
			under_foe = (float(ledger.foe_r.end.y) + float(s(10))) if ledger.foe_r.has_area() else float(s(140))
			below = _under_watch(under_foe)
		var top: float = ledger.stack_top() - s(6)
		# A second row can cost the armed ship its diagram. Try the space above the enemy panel.
		if below > under_foe and top - below < BattlePlanCard.TIGHT_HEIGHT * k:
			var band := Rect2(0, 0, vs.x, under_foe)
			var high := clear_tip_position(threat_pill.position, threat_pill.size, band, ledger.blockers, s(6))
			if high.is_finite():
				threat_pill.position = high
				below = _under_watch(under_foe)
		var card := target_card.pinned_rect()
		var avoid: Array = ledger.blockers + [watch_rect(), card]
		var home := Vector2.ZERO
		var at := Vector2.INF
		# With no clear seat for the whole plan, its short form tries, no wider than the room beside an aimed enemy's card.
		var short := minf(plan_card.full_height - 1.0, (right - card.end.x - s(6)) * BattlePlanCard.TIGHT_HEIGHT / 500.0)
		for room: float in [top - below, minf(top - below, short)]:
			plan_card.fit_above_deck(room, k, _plan_spec.threat.is_empty() or (threat_pill.visible and threat_pill.info == _plan_spec.threat))
			home = Vector2(right - plan_card.size.x, below).round()
			at = clear_tip_position(home, plan_card.size, Rect2(Vector2.ZERO, vs), avoid, s(6))
			if at.is_finite(): break
		plan_card.position = at if at.is_finite() else home.clamp(Vector2.ZERO, (vs - plan_card.size).max(Vector2.ZERO))
		below = plan_card.get_global_rect().end.y + s(10)
	_seat_key_and_card(right, below)
	if aichip.visible:
		_refit(aichip)
		aichip.position = Vector2(clampf((col.x + col.y) * 0.5 - aichip.size.x * 0.5, col.x, maxf(col.x, col.y - aichip.size.x)), _under_watch(float(s(40)))).round()
	if is_instance_valid(tipcard) and _full_log_visible() and log_panel != null and tipcard.get_global_rect().intersects(log_panel.get_global_rect()):
		tipcard.position.x = roundf(maxf(col.x, log_panel.get_global_rect().position.x - tipcard.size.x - s(16)))   # item 10
	# toasts: centred in the clear part, near the top, below the tip card if they would meet
	# the big banner: centred in the clear part
	var banner_up := banner_lbl.visible and banner_lbl.modulate.a > 0.0 and banner_lbl.text != ""
	if banner_up:
		_refit(banner_lbl)
		var w := banner_lbl.size.x
		# Issue 4338: sit cleanly above beside-list comms_slot so Round Banner + 2-line toast never touches comms_slot.
		var banner_y := maxf(float(s(48)), aichip.get_global_rect().end.y + float(s(8))) if aichip.visible else _under_watch(float(s(48)))
		banner_lbl.position = Vector2(clampf((col.x + col.y) * 0.5 - w * 0.5, col.x, maxf(col.x, col.y - w)), banner_y).round()
	if toast_lbl.visible and toast_lbl.modulate.a > 0.0:
		_place_toast(vs, col, banner_up)
	_seat_brief()
	# the menu and the end card: centred in the clear part
	for m in [menu, endcard]:
		if m != null and is_instance_valid(m):
			(m as Control).position.x = roundf(clampf((col.x + col.y) * 0.5 - (m as Control).size.x * 0.5, col.x, maxf(col.x, col.y - (m as Control).size.x)))


func _layout() -> void:
	_in_layout = true
	_layout_panels()
	# Reuse the last projected anchors. A panel-only re-dock here would undo
	# hull clearance after battle has already seated the plates.
	update_target_card_anchors()
	_in_layout = false
	if tip.visible:
		_place_tip()
	_sync_deck_word_halo()
	_sync_boss_focus()


# Issue 4030 R2: _layout runs every frame, so a part is re-fitted only when its minimum size moved (its words, its wrap
# width or the UI scale changed), never as a matter of course.
static func _refit(c: Control) -> void:
	if c.size != c.get_combined_minimum_size():
		c.reset_size()


# Issue 4338: size toast_lbl to exact wrapped height for cw (including Label line_spacing) before placing so narrowed
# toasts at 1.3x never clip lines or under-report their height to clear_tip_position().
func _fit_toast_width(cw: float, natural: float) -> void:
	if cw < natural:
		toast_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		toast_lbl.custom_minimum_size = Vector2(cw, 0.0)
		toast_lbl.size.x = cw
		var lines := maxi(1, toast_lbl.get_line_count())
		var ls := toast_lbl.get_theme_constant("line_spacing")
		var h_lines := float(lines * toast_lbl.get_line_height() + maxi(0, lines - 1) * ls)
		var h_font := font_semi.get_multiline_string_size(
			toast_lbl.text, HORIZONTAL_ALIGNMENT_CENTER, cw, s(19), -1,
			TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE).y
		var h := ceilf(maxf(h_lines, h_font)) + float(s(8))
		toast_lbl.custom_minimum_size = Vector2(cw, h)
		toast_lbl.size = Vector2(cw, h)
	else:
		toast_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
		toast_lbl.custom_minimum_size = Vector2.ZERO
		_refit(toast_lbl)


# Issue 4338: reset wrap state cleanly each frame, keep multi-line toasts clear of every active HUD obstacle (comms_slot,
# banner, tipcard, terrain legend, full/folded log, pinned target card, and all ledger blockers), and narrow wrap width
# when obstacles compete so 3-line toasts at 1.3x never overlap the log or terrain key or clip lines.
func _place_toast(vs: Vector2, col: Vector2, banner_up: bool) -> void:
	toast_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	toast_lbl.custom_minimum_size = Vector2.ZERO
	var room := clampf(col.y - col.x - s(40), float(s(200)), float(s(720)))
	var natural := font_semi.get_string_size(toast_lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1, s(19)).x + s(4)
	var base_w := minf(natural, room)
	_fit_toast_width(base_w, natural)
	var w := toast_lbl.size.x
	var top_y := _under_watch(float(s(96)))
	if banner_up:
		top_y = maxf(top_y, banner_lbl.get_global_rect().end.y + float(s(12)))
	var pref := Vector2(clampf((col.x + col.y) * 0.5 - w * 0.5, col.x, maxf(col.x, col.y - w)), top_y)

	var avoid: Array[Rect2] = []
	if is_instance_valid(plan_card) and plan_card.visible:
		avoid.append(_plan_rect())
	for r_var in ledger.blockers:
		var r: Rect2 = r_var
		if r.has_area():
			avoid.append(r)
	for extra_r in [ledger.log_r, ledger.turn_r, ledger.rail_r, ledger.foe_r, ledger.menu_r, ledger.ship_r, ledger.weapons_r, ledger.orders_r, ledger.end_r]:
		var er: Rect2 = extra_r
		if er.has_area() and not (er in avoid):
			avoid.append(er)
	if target_card != null and is_instance_valid(target_card):
		var pin_r: Rect2 = target_card.pinned_rect()
		if pin_r.has_area():
			avoid.append(pin_r)
	var comms_slot_r := _comms_home()
	var comms_active: bool = comms_slot_r.has_area() and (comms.visible or not comms.current.is_empty() or not comms.pending.is_empty())
	if comms_active:
		avoid.append(comms_slot_r)
	if tipcard != null and is_instance_valid(tipcard) and tipcard.visible:
		avoid.append(tipcard.get_global_rect())
	if legend != null and is_instance_valid(legend) and legend.visible:
		avoid.append(legend.get_global_rect())
	if _full_log_visible() and log_panel != null and is_instance_valid(log_panel):
		avoid.append(log_panel.get_global_rect())
	if banner_up:
		avoid.append(banner_lbl.get_global_rect())
	if aichip != null and is_instance_valid(aichip) and aichip.visible:
		avoid.append(aichip.get_global_rect())

	var bounds := Rect2(col.x, top_y, maxf(1.0, col.y - col.x), maxf(1.0, vs.y - top_y - float(s(M))))
	var pref_rect := Rect2(pref, toast_lbl.size)
	var pref_ok := bounds.grow(1.0).encloses(pref_rect) and not avoid.any(func(b: Rect2) -> bool: return pref_rect.intersects(b))
	if pref_ok:
		toast_lbl.position = pref.round()
		return

	var gap := float(s(8))
	var widths: Array[float] = [base_w]
	# Measure the clear horizontal gap between left obstacles and right obstacles in the upper band.
	var left_edge := col.x
	var right_edge := col.y
	for ob: Rect2 in avoid:
		if ob.end.y <= top_y or ob.position.y >= vs.y * 0.62:
			continue
		if ob.get_center().x < vs.x * 0.5:
			left_edge = maxf(left_edge, ob.end.x + gap)
		else:
			right_edge = minf(right_edge, ob.position.x - gap)
	var mid_span := right_edge - left_edge
	if mid_span >= float(s(220)) and mid_span < base_w - 1.0:
		widths.append(mid_span)
	for step_w in [560.0, 460.0, 380.0, 300.0, 240.0]:
		var cw := float(s(step_w))
		if cw < base_w - 1.0 and cw <= bounds.size.x:
			widths.append(cw)

	# A full screen may have no clear spot. The range deck's groups are the last thing a toast may cover.
	var deck: Array = ledger.blockers.filter(func(r: Rect2) -> bool: return r.end.y > ledger.sheet_r.position.y) if ledger.range_deck else []
	for pass_: Array in [[avoid, gap], [avoid, float(s(2))], [avoid, 0.0], [deck, gap]]:
		for cw: float in widths if not pass_[0].is_empty() else []:
			_fit_toast_width(cw, natural)
			var want := Vector2(clampf((col.x + col.y) * 0.5 - toast_lbl.size.x * 0.5, col.x, maxf(col.x, col.y - toast_lbl.size.x)), top_y)
			var spot := clear_tip_position(want, toast_lbl.size, bounds, pass_[0], pass_[1])
			if spot.is_finite():
				toast_lbl.position = spot.round()
				return

	# Final fallback if a degenerate window leaves zero clear pixels at any width.
	_fit_toast_width(base_w, natural)
	var p := tip_spot(pref, toast_lbl.size, col, top_y, maxf(top_y, vs.y - toast_lbl.size.y - float(s(M))), gap, 0.0, avoid)
	toast_lbl.position = p.round()


func over_ui(p: Vector2) -> bool:
	if is_instance_valid(menu) or is_instance_valid(endcard) or is_key_bindings_open():
		return true
	if target_card != null and target_card.is_visible_in_tree() and target_card.modulate.a > 0.5 and target_card.is_pinned_point(p):
		return true
	if ledger != null and ledger.is_visible_in_tree() and ledger.modulate.a > 0.5 and ledger._has_point(p):
		return true
	for c in [log_panel, tipcard, legend, threat_pill, plan_card]:
		if c != null and is_instance_valid(c) and c.is_visible_in_tree() and c.modulate.a > 0.5 and c.get_global_rect().has_point(p):
			return true
	return false


# ---------------------------------------------------------------- the turn strip (the enemy's turn)



# kind: "player", "enemy" or "" (hidden); bb: the strip's text; progress 0..1 (enemy turn only, negative hides the bar)
func set_phase(kind: String, bb: String, progress := -1.0, actor := {}) -> void:
	if kind != _phase_kind and _wave.has("ghost"): set_wave_marks({})
	_last["set_phase"] = [kind, bb, progress, actor]
	_phase_kind = kind
	ledger.phase = {"kind": kind, "text": bb, "p": progress, "actor": actor}
	ledger.mark()
	_sync_boss_focus()


func set_enemy_fire(id: String, weapon: String) -> void:
	var actor: Dictionary = ledger.phase.get("actor", {})
	if actor.get("id", "") == id and actor.get("firing", "") != weapon:
		actor["firing"] = weapon
		ledger.mark()
