extends Control
## H6-B target info layer (R570, issue 3350):
## Stage 1: compact pointer-transparent hover readout beside any hovered ship (hull, shield, best hit %, click action).
## Stage 2: pinned full target card for one ship with top-down real-silhouette paper-doll,
## latest section damage, clickable PROW/MID/ENG called-shot aiming, and a visible Close button.
## Issue 4269 (Ryan's Playtest 7 pick U2A): the pinned card has one seat, the free slot on the bottom baseline between the
## Ship Card and the Orders deck (dock_slot, from ledger.gd). It never floats over the board and draws no wire; the
## brackets on the ship carry the link. With room (UI scale 1.0) it is one wide row: the ship on the left, the guns, the
## volley and the return fire on the right. At a larger UI scale it is the ship alone over one line of outcomes, and the
## Orders deck's weapon rows beside it carry each gun. The section figures sit in three PROW | MID | ENG buttons beside
## the silhouette, so they stay readable on the narrowest hull.
## Issue 4596 (UI-BIBLE-LOCK-1, Refs 4366, RULEBOOK 9.20): every decision figure is an E3 pill from the kit: "13 / 20
## shield" and "37 / 71 hull" over their bars, then "34 damage", what that should do ("Likely destroys"), "18 return fire" and
## "2 in arc". A gun's row leads with its weapon icon. The rest is on hover, one or two plain sentences a part.
## Issue 3999 (Wave 2A, Option B): the shield and hull meters beside the silhouette carry the volley forecast (hatched loss,
## an endpoint pin and the post-volley figure). The outcome pill says a thing is certain only when the rules make it certain,
## and the return fire pill shows only when this ship's own guns reach where your ship will stand.
## Issue 4030 (Ryan Dec 15: "does the information give the user a meaningful ability to change their decision"): only
## the guns that bear get a row (the rest fold into one quiet line), a plain trait word replaces the SH / ARM marks, and
## armour, evasion and the called-shot cost moved to hover (the hit chances and damage already count them). Every number comes from the battle's
## rules reads (battle.gd _target_info); the card only arranges them.
## Issue 4030 R2 (Ryan: "eng broken is obvious based on the visual. That's exactly what I mean by not repeating info"): no
## section damage line (the cutaway's tint and breach hatch show it, each section's figures are its tip), the called shot
## is one line, and every decision figure (post-volley SH and HULL, each gun's hit chance, the volley) stands in one
## right-hand column, the card's three blocks split by thin rules. (Since 4596 the hit chances keep that column; the rest are pills.)
## Issue 4030 R3 (Ryan's Option 1B, Dec 16: "stop over-explaining, let visuals carry the info"): one ship frame holds the
## shield, the hull and every section's HP. A Glacier shield curve bows over the silhouette with its "SH now/max > after"
## pill on top (solid for what stays, dashed for the expected loss; none without a shield), each PROW | MID | ENG slice
## prints its own HP, and "HULL now/max > after" sits in the frame's bottom edge: no stat bars or called-shot row below.
## (Issue 4269 moved the pills and the section figures beside the frame; the curve and the silhouette stay in it.) Only the guns that can fire get a row (their idle mates'
## reasons are the volley tip) and a trait is an icon by the gun's name, its words the icon's tip.
## Issue 4073 (Ryan's Playtest 4, Dec 17 2026: no way to fire from the card without calling a shot): while this ship is
## aimed in your plan, the Orders deck's filled ember button fires it (issue 4128 moved it off the card). With no section
## called, one quiet line under the silhouette says a called shot is optional.
## Issue 4457 (Playtest 9 notes 009 and 007): SH and HULL are bars under their figures (the fill, the hatched part the volley
## is expected to take and a pin where it ends), each section button carries its condition strip, and the volley and the
## return fire each lead with an icon (pills since 4596). Words are Barlow and figures Azeret Mono, inside one label too (_runs).

signal close_requested(ship_id: String)
signal called_selected(section_id: String)
signal weapon_toggled(wi: int) # issue 4128: clicking a weapon row toggles that gun in/out of the aimed volley
signal weapon_hover(wi: int)    # issue 4302: the gun row under the pointer (-1 for none), as on the deck this card stands in for
signal hover_tip(bb: String, at: Vector2)
signal pin_changed(on: bool)   # issue 4030: the deck makes room while a card is pinned
signal confirm_requested()     # legacy signal kept for API stability; primary Fire lives in bottom-right Orders deck

const HudModel := preload("res://ui/battle/hud_model.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const Sections := preload("res://ui/battle/ship_section_state.gd")
const Brand := preload("res://ui/battle/brand.gd")
const Campaign := preload("res://campaign/campaign.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")

const EMBER := GS.MAP_EMBER
const TEXT := GS.TEXT
const TEXT2 := GS.TEXT2
const TEXT3 := GS.TEXT3
const HUNTER := GS.HUNTER
const GLACIER := GS.GLACIER
const DMG := GS.HULL_LOW
const Plate := preload("res://ui/battle/ship_plate.gd")   # the regen and reassembly colours by side (issue 4302)
const QUAD_WORDS := ["Prow", "Starboard", "Rear", "Port"]

var k := 1.0
var hover_data := {}
var hover_anchor := Vector2.ZERO
var hovered_ship_rect := Rect2()
var pinned_data := {}
var pinned_anchor := Vector2.ZERO
var pinned_ship_rect := Rect2()
var pinned_id := ""

var hover_pill: Control
var pinned_card: Control
var _blockers: Array = []
var _pointer_over_card := false

var f_name: Font
var f_body: Font
var f_med: Font
var f_num: Font

# Exposed for readability & headless tests.
var items: Array[Dictionary] = []
var hits: Array[Dictionary] = []
var close_rect := Rect2()
var section_rects := {}         # "prow" | "mid" | "eng" -> Rect2 in pinned_card local coords
var paper_doll_hull_rect := Rect2()
var _hover_hit := -1
var _pressed_act := ""
var rules: Array[Rect2] = []    # issue 4030 R2: the thin rules between the card's blocks, card local
var _well_rect := Rect2()
var _doll_rect := Rect2()         # issue 4030 R3: the silhouette's band inside the ship frame
var section_chips := {}          # issue 4269: "prow" | "mid" | "eng" -> the section's button, card local
var crit_badge := Rect2()         # issue 4030 R3: the called shot's crit badge, hung under its section bracket, card local
var crit_stem := PackedVector2Array()   # issue 4030 R3: the line from the bracket down to its badge
var trait_icons: Array[Dictionary] = []   # issue 4030 R3: {"r": Rect2, "kind": "shield_pierce" | "armor_pierce"}
var gun_icons: Array[Dictionary] = []     # issue 4596: {"r": Rect2, "id": a KEEL weapon glyph, "col"}, one a gun row
# Issue 4596: the kit pills on the card, in reading order: {"kind", "r": card local, "tone", "icon", "node"}. kind is sh, hull,
# los, best, volley, outcome, returns or arc.
var pills: Array[Dictionary] = []
var _pill_pool := {}   # spec -> its node, so a refresh that changes nothing builds nothing
var _pill_used := {}
var _theme_k := 0.0
var fire_rect := Rect2()          # issue 4073: the Fire button, card local (Rect2() when hidden)
var call_cue_rect := Rect2()      # issue 4073: the quiet "called shot optional" line while no section is called
var regen_badge := Rect2()        # issue 4129 (#020): terse hull-regen / Eclipse-reassembly badge in header
var tag_row := false              # issue 4302: that badge has its own row under the name
var wide := false                 # issue 4269: the wide form (guns in their own column), else the stacked one
# Issue 3999: what _draw_pinned_card paints beyond text, kept for tests: the meters (issue 4030 R3: {"key", "meaning",
# "pill", "now", "after", "word"}, plus "arrow" with a volley and "curve" for the shield; issue 4457: the "bar" in the pill and
# "loss", the part of it the volley takes) and the forecast.
var meters: Array[Dictionary] = []
var section_pips := {}           # issue 4457: "prow" | "mid" | "eng" -> {"r": its strip's track, "fill": share left, "lost"}
var forecast := {}

const WIDE_MIN := 900.0       # design px: a narrower slot takes the stacked form. Either form fills its slot (issue 4302)
const DOLL_W := 172.0         # design px: the silhouette's frame
const DOLL_MIN_FACTS := 280.0 # design px: the name, pills and section buttons need this beside the frame, else no frame
const FACTS_W := 318.0        # design px: the facts beside the frame in the wide form
const IDENT_H := 144.0        # design px: the least height of the ship block (frame and facts)
const COL_GAP := 12.0         # design px: the frame to the facts
const BLOCK_GAP := 22.0       # design px: the ship block to the guns, a thin rule in the middle
const CLOSE_SZ := 32.0
const NAME_H := 40.0          # design px: the name's row
const TAG_ROW_H := 32.0       # design px: issue 4302, the regen tag's own row, when the name needs the whole head row
const CHIP_H := 34.0          # design px: a PROW | MID | ENG button
const ROW_H := 26.0           # design px: a weapon row
const FIG := 20.0             # design px: a decision figure (post-volley, hit chance), the size of a pill's own
const PILL_GAP := 8.0         # design px: one pill to the next, across and down
const PILLS_A_ROW := 3        # the UI bible's most in one row, so a row reads at a glance
const OUTCOMES := {           # forecast_for's word -> the outcome pill, for the hull and for the shield
	"hull": {"DESTROYED": "Destroys", "EXPECTED": "Likely destroys", "POSSIBLE": "May destroy"},
	"sh": {"BREAKS": "Breaks shields", "EXPECTED": "Likely breaks shields", "POSSIBLE": "May break shields"}}
const ARC_TIPS := {"P": "to port", "S": "to starboard", "F": "forward", "A": "aft", "R": "aft"}
# Hover text is plain ASCII: what a table or a rules word may still carry, by code point.
const ASCII_FOR := {0xB7: ",", 0xD7: "x", 0x2212: "-", 0x2013: "-", 0x2014: "-", 0x2018: "'", 0x2019: "'", 0x201C: "\"", 0x201D: "\"", 0x2192: "->", 0x2026: "..."}
const CURVE_BAND := 20.0      # design px: issue 4030 R3, the frame's top band for the shield curve
const PILL_PAD := 8.0         # design px: a badge's and a section button's side room
const STAT_MIN := 200.0       # design px: the narrowest a stat's pill and bar stand side by side with the other's
const STAT_BAR_H := 8.0       # design px: the shield and hull bars
const FIGURE_CHARS := "0123456789+-−%/."   # what a mixed label prints in the number face
const SHIELD_STEPS := 40      # points along the shield curve
const CALL_CUE := "Called shot optional"   # issue 4073
const SURE_HIT := 100        # a hit chance that makes an outcome certain; the rules cap every hit at HIT_CAP 95 today, so in play BREAKS waits on a rules-certain hit
# Issue 3999 (hybrid, from Arm B): the planned spot on screen (hud.wave_ghost_box), Rect2() when none. The hover readout
# keeps off it with the hovered ship's priority; when nothing clears everything at a large UI scale, a HUD panel gives way
# first. The docked card never moves for it.
var keep_spot := Rect2()
# Issue 4269: the pinned card's seat and the Orders deck (which the hover readout never covers), from hud.gd set_dock().
var dock_slot := Rect2()
var dock_raised := false     # a narrow window: the slot is above the Ship Card, and the card lines up with it
var dock_room := INF         # issue 4596: the height that raised slot has under the fleet list (ledger.gd dock_room)
var squeeze := 0             # too tall for that room: 1 the best hit chance steps aside, 2 the silhouette's frame does too
var dock_orders_rect := Rect2()
var leader := PackedVector2Array()   # what _draw() last ran from the hover readout to its ship; empty while only a card is pinned


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	_ensure_fonts()
	hover_pill = Control.new()
	hover_pill.name = "H6BHoverReadout"
	hover_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hover_pill.visible = false
	hover_pill.draw.connect(_draw_hover_pill)
	add_child(hover_pill)

	pinned_card = Control.new()
	pinned_card.name = "H6BPinnedCard"
	pinned_card.mouse_filter = Control.MOUSE_FILTER_STOP
	pinned_card.visible = false
	pinned_card.draw.connect(_draw_pinned_card)
	pinned_card.gui_input.connect(_on_pinned_gui_input)
	pinned_card.mouse_entered.connect(func() -> void:
		_pointer_over_card = true
		_sync_visibility()
		queue_redraw())
	pinned_card.mouse_exited.connect(func() -> void:
		_pointer_over_card = false
		_hover_hit = -1
		_set_weapon_hover(-1)
		_pressed_act = ""
		pinned_card.mouse_default_cursor_shape = Control.CURSOR_ARROW
		pinned_card.queue_redraw()
		_sync_visibility()
		hover_tip.emit("", Vector2.ZERO)
		queue_redraw())
	add_child(pinned_card)


func _ensure_fonts() -> void:
	if f_name == null:
		var faces := Brand.keel_faces()
		f_name = faces[0]
		f_body = faces[1]
		f_med = faces[2]
		f_num = faces[3]


func px(v: float) -> float:
	return roundf(v * k)


func _fpx(fs: float) -> int:
	return Ledger.font_px(fs, k)   # issue 4077: the deck's one rounding rule for font sizes


func _width(s: String, f: Font, fs: float) -> float:
	return f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, _fpx(fs)).x


func _text_h(f: Font, fs: float) -> float:
	return f.get_height(_fpx(fs))


func _trim(s: String, f: Font, fs: float, w: float) -> String:
	if _width(s, f, fs) <= w:
		return s
	var text := s
	while not text.is_empty() and _width(text + "...", f, fs) > w:
		text = text.left(-1).strip_edges()
	return text + "..." if not text.is_empty() else ""


func set_scale_k(new_k: float) -> void:
	k = new_k
	_rebuild_layout()


func set_hover_ship(data: Dictionary, anchor: Vector2, ship_box := Rect2()) -> void:
	hover_data = data
	hover_anchor = anchor
	hovered_ship_rect = ship_box
	_sync_visibility()
	_rebuild_layout()


func clear_hover() -> void:
	if hover_data.is_empty():
		return
	hover_data = {}
	hover_anchor = Vector2.ZERO
	hovered_ship_rect = Rect2()
	_sync_visibility()
	queue_redraw()


func set_pinned_ship(data: Dictionary, anchor: Vector2, ship_box := Rect2()) -> void:
	if data.is_empty():
		unpin()
		return
	var was := pinned_id
	pinned_data = data.duplicate()
	if data.get("sections") is Array:   # issue 4302: PROW + MID + ENG add up to the hull this card prints
		pinned_data["sections"] = Sections.to_total(data["sections"], data.get("hp"), data.get("maxHp"))
	pinned_id = str(data.get("id", ""))
	if was == "":
		pin_changed.emit(true)
	pinned_anchor = anchor
	pinned_ship_rect = ship_box
	hover_data = {}
	hover_anchor = Vector2.ZERO
	hovered_ship_rect = Rect2()
	_sync_visibility()
	_rebuild_layout()


func update_anchors(pinned_at: Vector2, hovered_at: Vector2, blockers: Array, vs: Vector2,
		pinned_box := Rect2(), hovered_box := Rect2()) -> void:
	if pinned_id != "" and pinned_at.is_finite():
		pinned_anchor = pinned_at
		if pinned_box.has_area():
			pinned_ship_rect = pinned_box
	if not hover_data.is_empty() and hovered_at.is_finite():
		hover_anchor = hovered_at
		if hovered_box.has_area():
			hovered_ship_rect = hovered_box
	_blockers = blockers
	place(blockers, vs)


func unpin() -> void:
	var was := pinned_id
	pinned_data = {}
	pinned_id = ""
	pinned_ship_rect = Rect2()
	hover_data = {}
	hover_anchor = Vector2.ZERO
	hovered_ship_rect = Rect2()
	_pointer_over_card = false
	_hover_hit = -1
	_set_weapon_hover(-1)
	_pressed_act = ""
	items.clear()
	hits.clear()
	meters.clear()
	pills.clear()
	section_pips.clear()
	rules.clear()
	trait_icons.clear()
	gun_icons.clear()
	forecast = {}
	close_rect = Rect2()
	crit_badge = Rect2()
	fire_rect = Rect2()
	call_cue_rect = Rect2()
	regen_badge = Rect2()
	section_rects.clear()
	section_chips.clear()
	paper_doll_hull_rect = Rect2()
	_sync_visibility()
	if was != "":
		hover_tip.emit("", Vector2.ZERO)
		pin_changed.emit(false)
	queue_redraw()


func is_pinned() -> bool:
	return pinned_id != "" and not pinned_data.is_empty()


func has_fire_plan() -> bool:
	if not is_pinned() or str(pinned_data.get("side", "")) != "enemy":
		return false
	var fire: Variant = pinned_data.get("fire", {})
	return fire is Dictionary and str((fire as Dictionary).get("verb", "")) != ""


func is_pointer_over_card() -> bool:
	return _pointer_over_card and pinned_card != null and pinned_card.visible


func is_pinned_point(p: Vector2) -> bool:
	return pinned_card != null and pinned_card.visible and pinned_card.get_global_rect().has_point(p)


func pinned_rect() -> Rect2:
	return pinned_card.get_global_rect() if pinned_card != null and pinned_card.visible else Rect2()


func hover_rect() -> Rect2:
	return hover_pill.get_global_rect() if hover_pill != null and hover_pill.visible else Rect2()


func visible_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	if pinned_card != null and pinned_card.visible:
		out.append(pinned_card.get_global_rect())
	if hover_pill != null and hover_pill.visible:
		out.append(hover_pill.get_global_rect())
	return out


func _sync_visibility() -> void:
	if pinned_card != null:
		pinned_card.visible = is_pinned()
	if hover_pill != null:
		var hid := str(hover_data.get("id", ""))
		hover_pill.visible = not hover_data.is_empty() and not _pointer_over_card \
			and (hid == "" or hid != pinned_id or hover_data.get("verb") in ORDER_VERBS)


# Issue 4269: hud.gd passes the slot on every deck layout; a changed slot (the deck folded, the window or the UI scale
# changed) fits the card to it again.
func set_dock(slot: Rect2, orders: Rect2, raised := false, room := INF) -> void:
	dock_orders_rect = orders
	dock_raised = raised
	if slot == dock_slot and room == dock_room:
		return
	dock_slot = slot
	dock_room = room
	if is_pinned():
		_ensure_fonts()
		_layout_pinned_card()
		pinned_card.queue_redraw()


func _view_size() -> Vector2:
	var vs := get_viewport_rect().size if is_inside_tree() else Vector2.ZERO
	return vs if vs.x >= 100.0 and vs.y >= 100.0 else Vector2(1920, 1080) * k


# With no deck on screen (a bare card in a test) the seat is the whole bottom edge.
func _slot() -> Rect2:
	if dock_slot.has_area():
		return dock_slot
	return Rect2(Vector2.ZERO, _view_size()).grow(-px(10))


func _rebuild_layout() -> void:
	_ensure_fonts()
	if hover_pill != null and hover_pill.visible:
		hover_pill.size = _measure_hover_pill()
		hover_pill.queue_redraw()
	if pinned_card != null and pinned_card.visible:
		_layout_pinned_card()
		pinned_card.queue_redraw()
	place(_blockers, _view_size())
	queue_redraw()


func place(blockers: Array, viewport_size: Vector2) -> void:
	_blockers = blockers
	var margin := px(10)
	var gap := px(14)
	var area := Rect2(Vector2(margin, margin), viewport_size - Vector2(margin * 2.0, margin * 2.0))
	var taken: Array = blockers.duplicate()
	if pinned_card != null and pinned_card.visible:
		pinned_card.position = _dock_position(pinned_card.size)
		taken.append(Rect2(pinned_card.position, pinned_card.size))
	if hover_pill != null and hover_pill.visible:
		var hr := _place_rect(hover_pill.size, hover_anchor, hovered_ship_rect, area, taken, gap)
		hover_pill.position = hr.position.round()
	queue_redraw()


# Issue 4269: centred in the slot, its bottom edge on the deck's baseline (on a raised slot, over the Ship Card's left edge).
# No other place exists, so the card never flies over the board, whatever stands under it.
func _dock_position(sz: Vector2) -> Vector2:
	var slot := _slot()
	return Vector2(slot.position.x if dock_raised else floorf(slot.get_center().x - sz.x * 0.5), floorf(slot.end.y - sz.y))


func _effective_ship_keepout(anchor: Vector2, ship_box: Rect2) -> Rect2:
	var min_w := px(88)
	var min_h := px(64)
	if ship_box.has_area():
		var grown := ship_box.grow(px(10))
		if grown.size.x < min_w or grown.size.y < min_h:
			var sz := Vector2(maxf(min_w, grown.size.x), maxf(min_h, grown.size.y))
			return Rect2(grown.get_center() - sz * 0.5, sz)
		return grown
	return Rect2(anchor - Vector2(min_w, min_h) * 0.5, Vector2(min_w, min_h))


func _place_rect(sz: Vector2, anchor: Vector2, ship_box: Rect2, area: Rect2, taken: Array, gap: float) -> Rect2:
	var a := anchor
	if a == Vector2.ZERO:
		a = area.get_center()
	var keep := _effective_ship_keepout(a, ship_box)
	var candidates: Array[Vector2] = [
		Vector2(a.x - sz.x * 0.5, keep.position.y - sz.y - gap),
		Vector2(keep.end.x + gap, a.y - sz.y * 0.5),
		Vector2(keep.position.x - sz.x - gap, a.y - sz.y * 0.5),
		Vector2(a.x - sz.x * 0.5, keep.end.y + gap),
		Vector2(keep.position.x - sz.x - gap, keep.position.y - sz.y - gap),
		Vector2(keep.end.x + gap, keep.position.y - sz.y - gap),
	]
	var all_avoid: Array = taken.duplicate()
	all_avoid.append(keep)
	if keep_spot.has_area():
		all_avoid.append(keep_spot)
	if dock_orders_rect.has_area():
		all_avoid.append(dock_orders_rect)
	var expanded: Array[Vector2] = candidates.duplicate()
	# Always generate candidates snapped directly clear of every blocker and keepout (handles stacked blockers like shelf + floating log).
	for b: Rect2 in all_avoid:
		expanded.append(Vector2(a.x - sz.x * 0.5, b.position.y - sz.y - gap))
		expanded.append(Vector2(a.x - sz.x * 0.5, b.end.y + gap))
		expanded.append(Vector2(b.position.x - sz.x - gap, a.y - sz.y * 0.5))
		expanded.append(Vector2(b.end.x + gap, a.y - sz.y * 0.5))
		expanded.append(Vector2(b.position.x - sz.x - gap, b.position.y - sz.y - gap))
		expanded.append(Vector2(b.end.x + gap, b.position.y - sz.y - gap))
	# Two passes of shifting any colliding candidate around the blocker it touches.
	var wave: Array[Vector2] = expanded.duplicate()
	for _pass in 2:
		var next_wave: Array[Vector2] = []
		for base_p in wave:
			var c := _clamp_to(base_p, sz, area)
			var cr := Rect2(c, sz)
			for b: Rect2 in all_avoid:
				if cr.grow(gap * 0.4).intersects(b):
					var shifts: Array[Vector2] = [
						Vector2(c.x, b.position.y - sz.y - gap),
						Vector2(c.x, b.end.y + gap),
						Vector2(b.position.x - sz.x - gap, c.y),
						Vector2(b.end.x + gap, c.y),
					]
					for sp in shifts:
						expanded.append(sp)
						if _pass == 0:
							next_wave.append(sp)
		wave = next_wave
	var hard: Array[Rect2] = []
	if ship_box.has_area():
		hard.append(ship_box)
	if keep_spot.has_area():
		hard.append(keep_spot)
	# Issue 4128 (#007): the single Fire CTA lives in dock_orders_rect; never cover it.
	if dock_orders_rect.has_area():
		hard.append(dock_orders_rect)
	var best_pos := Vector2.ZERO
	var best_cost := INF
	var least_pos := Vector2.ZERO
	var least_hard_hit := true
	var least_hard_cover := INF
	var least_keep_cover := INF
	var least_hud_cover := INF
	var least_dist := INF
	for raw_p in expanded:
		var p := _clamp_rounded(raw_p, sz, area)
		var r := Rect2(p, sz)
		var hard_hit := false
		var hard_cover := 0.0
		for hb: Rect2 in hard:
			if r.intersects(hb):
				hard_hit = true
				hard_cover += r.intersection(hb).get_area()
		var keep_hit := r.intersects(keep)
		var keep_cover := r.intersection(keep).get_area() if keep_hit else 0.0
		var hud_margin := 0.0
		var hud_cover := 0.0
		for b: Rect2 in taken:
			hud_margin += r.grow(gap * 0.2).intersection(b).get_area()
			hud_cover += r.intersection(b).get_area()
		var dist := r.get_center().distance_to(a)
		if not hard_hit and not keep_hit and hud_margin <= 0.01:
			if dist < best_cost:
				best_cost = dist
				best_pos = p
		else:
			if _better_fallback(hard_hit, hard_cover, keep_cover, hud_cover, dist,
					least_hard_hit, least_hard_cover, least_keep_cover, least_hud_cover, least_dist):
				least_hard_hit = hard_hit
				least_hard_cover = hard_cover
				least_keep_cover = keep_cover
				least_hud_cover = hud_cover
				least_dist = dist
				least_pos = p
	if best_cost == INF:
		# Issue 4030 R3: no candidate is fully clear (a large UI scale with the deck, a planned spot and the target all in
		# play). Try every integer-pixel place whose edges sit flush on a keepout, blocker or area edge (any clear place
		# slides to one of these): the nearest fully clear place wins. If no place clears every HUD panel, enforce both
		# hard keepouts (the target ship and the planned spot) strictly across the same grid so a HUD panel gives way
		# before the card ever touches either keepout.
		var solid: Array[Rect2] = [keep]
		solid.append_array(hard)
		for b: Rect2 in taken:
			solid.append(b.grow(-2.0))
		var min_gx := maxf(0.0, floorf(area.position.x - 2.0))
		var max_gx := maxf(min_gx, ceilf(area.end.x - sz.x + 2.0))
		var min_gy := maxf(0.0, floorf(area.position.y - 2.0))
		var max_gy := maxf(min_gy, ceilf(area.end.y - sz.y + 2.0))
		var xs_set := {}
		var ys_set := {}
		for raw_x: float in [ceilf(area.position.x), floorf(area.end.x - sz.x), roundf(a.x - sz.x * 0.5), min_gx, max_gx]:
			if raw_x >= min_gx and raw_x <= max_gx:
				xs_set[raw_x] = true
		for raw_y: float in [ceilf(area.position.y), floorf(area.end.y - sz.y), roundf(a.y - sz.y * 0.5), min_gy, max_gy]:
			if raw_y >= min_gy and raw_y <= max_gy:
				ys_set[raw_y] = true
		for b: Rect2 in solid:   # whole pixels, snapped outward, so place()'s rounding never steps back onto a blocker
			for raw_x: float in [ceilf(b.end.x), floorf(b.position.x - sz.x)]:
				if raw_x >= min_gx and raw_x <= max_gx:
					xs_set[raw_x] = true
			for raw_y: float in [ceilf(b.end.y), floorf(b.position.y - sz.y)]:
				if raw_y >= min_gy and raw_y <= max_gy:
					ys_set[raw_y] = true
		for gx: float in xs_set.keys():
			for gy: float in ys_set.keys():
				var r := Rect2(Vector2(gx, gy), sz)
				var dist := r.get_center().distance_to(a)
				var hard_hit := false
				var hard_cover := 0.0
				for hb: Rect2 in hard:
					if r.intersects(hb):
						hard_hit = true
						hard_cover += r.intersection(hb).get_area()
				var keep_hit := r.intersects(keep)
				var clear := not hard_hit and not keep_hit
				if clear:
					for b: Rect2 in taken:
						if r.intersects(b.grow(-2.0)):
							clear = false
							break
				if clear:
					if dist < best_cost:
						best_cost = dist
						best_pos = r.position
				elif best_cost == INF:
					var keep_cover := r.intersection(keep).get_area() if keep_hit else 0.0
					var hud_cover := 0.0
					for b: Rect2 in taken:
						hud_cover += r.intersection(b).get_area()
					if _better_fallback(hard_hit, hard_cover, keep_cover, hud_cover, dist,
							least_hard_hit, least_hard_cover, least_keep_cover, least_hud_cover, least_dist):
						least_hard_hit = hard_hit
						least_hard_cover = hard_cover
						least_keep_cover = keep_cover
						least_hud_cover = hud_cover
						least_dist = dist
						least_pos = r.position
	return Rect2(best_pos if best_cost < INF else least_pos, sz)


func _better_fallback(hard_hit: bool, hard_cover: float, keep_cover: float, hud_cover: float, dist: float,
		best_hard_hit: bool, best_hard_cover: float, best_keep_cover: float, best_hud_cover: float, best_dist: float) -> bool:
	if hard_hit != best_hard_hit:
		return not hard_hit
	if not is_equal_approx(hard_cover, best_hard_cover):
		return hard_cover < best_hard_cover
	if not is_equal_approx(keep_cover, best_keep_cover):
		return keep_cover < best_keep_cover
	if not is_equal_approx(hud_cover, best_hud_cover):
		return hud_cover < best_hud_cover
	return dist < best_dist


func _clamp_rounded(p: Vector2, sz: Vector2, area: Rect2) -> Vector2:
	var lo_x := ceilf(area.position.x)
	var hi_x := floorf(area.end.x - sz.x)
	var lo_y := ceilf(area.position.y)
	var hi_y := floorf(area.end.y - sz.y)
	var cx := clampf(roundf(p.x), lo_x, hi_x) if hi_x >= lo_x else roundf(area.position.x)
	var cy := clampf(roundf(p.y), lo_y, hi_y) if hi_y >= lo_y else roundf(area.position.y)
	return Vector2(cx, cy)


func _clamp_to(p: Vector2, sz: Vector2, area: Rect2) -> Vector2:
	var max_x := maxf(area.position.x, area.end.x - sz.x)
	var max_y := maxf(area.position.y, area.end.y - sz.y)
	return Vector2(clampf(p.x, area.position.x, max_x), clampf(p.y, area.position.y, max_y))


func _leader_points(card_r: Rect2, anchor: Vector2, ship_box: Rect2) -> Array[Vector2]:
	if anchor == Vector2.ZERO or card_r.has_point(anchor):
		return []
	var target_pt := anchor
	if ship_box.has_area():
		var card_c := card_r.get_center()
		target_pt = Vector2(
			clampf(card_c.x, ship_box.position.x, ship_box.end.x),
			clampf(card_c.y, ship_box.position.y, ship_box.end.y))
	var edge_pt := Vector2(
		clampf(target_pt.x, card_r.position.x + px(14), card_r.end.x - px(14)),
		clampf(target_pt.y, card_r.position.y + px(14), card_r.end.y - px(14)))
	# Snap edge_pt onto the nearest outer edge of card_r facing target_pt.
	var dx_l := absf(target_pt.x - card_r.position.x)
	var dx_r := absf(target_pt.x - card_r.end.x)
	var dy_t := absf(target_pt.y - card_r.position.y)
	var dy_b := absf(target_pt.y - card_r.end.y)
	if target_pt.x < card_r.position.x:
		edge_pt.x = card_r.position.x
	elif target_pt.x > card_r.end.x:
		edge_pt.x = card_r.end.x
	elif target_pt.y < card_r.position.y:
		edge_pt.y = card_r.position.y
	elif target_pt.y > card_r.end.y:
		edge_pt.y = card_r.end.y
	else:
		var m := minf(minf(dx_l, dx_r), minf(dy_t, dy_b))
		if m == dx_l: edge_pt.x = card_r.position.x
		elif m == dx_r: edge_pt.x = card_r.end.x
		elif m == dy_t: edge_pt.y = card_r.position.y
		else: edge_pt.y = card_r.end.y
	var d := edge_pt.distance_to(target_pt)
	if d < px(4) or d > px(1600):
		return []
	return [edge_pt, target_pt]


func _draw() -> void:
	# The hover readout floats beside its ship, so a quiet line ties the two. The docked card draws none (issue 4269).
	leader = PackedVector2Array()
	if hover_pill != null and hover_pill.visible and hover_anchor != Vector2.ZERO:
		_draw_leader(hover_pill.get_rect(), hover_anchor, hovered_ship_rect, Color(TEXT2, 0.55))


func _draw_leader(card_r: Rect2, anchor: Vector2, ship_box: Rect2, col: Color) -> void:
	var pts := _leader_points(card_r, anchor, ship_box)
	if pts.size() != 2:
		return
	leader = PackedVector2Array(pts)
	draw_line(pts[0], pts[1], Color(GS.INK, 0.85), maxf(2.5, px(3.5)))
	draw_line(pts[0], pts[1], col, maxf(1.2, px(1.6)))


# ---------------------------------------------------------------- Stage 1: Hover Readout

const ORDER_VERBS := ["Fire", "Ram", "Strike", "Guard"]


func _hover_segments() -> Array[Dictionary]:
	var segs: Array[Dictionary] = []
	if hover_data.is_empty():
		return segs
	var verb := str(hover_data.get("verb", ""))
	var phrase := click_phrase(verb)
	if verb in ORDER_VERBS:
		segs.append({"t": phrase, "f": f_med, "fs": 17.0, "col": EMBER})
		return segs
	var nm := str(hover_data.get("name", "")).to_upper()
	var is_hunter := bool(hover_data.get("hunter", false))
	segs.append({"t": nm, "f": f_med, "fs": 17.0, "col": HUNTER if is_hunter else TEXT})
	var hp := float(hover_data.get("hp", 0))
	var mx := maxf(1.0, float(hover_data.get("maxHp", 1)))
	var hull_col := DMG if hp / mx < 0.35 else TEXT
	segs.append({"t": "HULL %s/%s" % [Campaign.hull_text(hp), Campaign.hull_text(mx)], "f": f_num, "fs": 17.0, "col": hull_col})
	var sh_max := float(hover_data.get("shMax", 0))
	if sh_max > 0.0:
		var shp := float(hover_data.get("shp", 0))
		segs.append({"t": "SH %d/%d" % [roundi(shp), roundi(sh_max)], "f": f_num, "fs": 17.0, "col": GLACIER})
	var best_hit := int(hover_data.get("best_hit", -1))
	if str(hover_data.get("side", "")) == "enemy":
		if best_hit >= 0:
			segs.append({"t": "BEST %d%%" % best_hit, "f": f_num, "fs": 17.0, "col": EMBER})
		elif str(hover_data.get("no_shot", "")) != "":
			segs.append({"t": str(hover_data.get("no_shot", "")), "f": f_med, "fs": 17.0, "col": TEXT2})
	if phrase != "":
		segs.append({"t": phrase, "f": f_med if verb == "Reopen" else f_body, "fs": 17.0, "col": EMBER if verb == "Reopen" else TEXT2})
	return segs


# Issue 4073: a click verb (battle.gd _click_verb) as the readout's words.
static func click_phrase(verb: String) -> String:
	if verb == "":
		return ""
	if verb == "Fire":
		return "Click again to fire"
	return "Click to " + verb.to_lower()


func _measure_hover_pill() -> Vector2:
	var segs := _hover_segments()
	var sep_w := _width("  ·  ", f_body, 17.0)
	var total_w := px(26)
	for i in segs.size():
		if i > 0:
			total_w += sep_w
		for run in _runs(segs[i].t, segs[i].f):
			total_w += _width(run[0], run[1], segs[i].fs)
	var h := ceilf(_text_h(f_med, 17.0)) + px(18)
	return Vector2(ceilf(total_w), maxf(px(38), h))


func _draw_hover_pill() -> void:
	if hover_data.is_empty():
		return
	var r := Rect2(Vector2.ZERO, hover_pill.size)
	hover_pill.draw_style_box(H5.console_box(k), r)
	var segs := _hover_segments()
	var sep := "  ·  "
	var sep_w := _width(sep, f_body, 17.0)
	var x := px(13)
	var cy := r.size.y * 0.5
	for i in segs.size():
		if i > 0:
			var sy := roundf(cy - _text_h(f_body, 17.0) * 0.5) + f_body.get_ascent(_fpx(17.0))
			hover_pill.draw_string(f_body, Vector2(x, sy), sep, HORIZONTAL_ALIGNMENT_LEFT, -1, _fpx(17.0), TEXT3)
			x += sep_w
		var sg := segs[i]
		var fs := _fpx(float(sg.fs))
		var y := roundf(cy - (sg.f as Font).get_height(fs) * 0.5) + (sg.f as Font).get_ascent(fs)
		for run in _runs(sg.t, sg.f):
			hover_pill.draw_string(run[1], Vector2(x, y), run[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, sg.col)
			x += _width(run[0], run[1], float(sg.fs))


# ---------------------------------------------------------------- Stage 2: Pinned Target Card

# Issue 4457 (R436): a label set in the number face, cut into [text, font] runs so its words print in Barlow:
# "+3/rd · RISES" is "+3/" in mono and "rd · RISES" in Barlow. A label in any other face stays whole.
func _runs(s: String, f: Font) -> Array:
	if f != f_num:
		return [[s, f]]
	var out := []
	for c in s:
		var face := f_num if FIGURE_CHARS.contains(c) else f_med
		if out.is_empty() or out[-1][1] != face:
			out.append(["", face])
		out[-1][0] += c
	return out


func _runs_w(s: String) -> float:
	return _runs(s, f_num).reduce(func(sum: float, run: Array) -> float: return sum + _width(run[0], run[1], 17.0), 0.0)


# The runs on one baseline, centred on cy.
func _add_runs(x: float, cy: float, s: String, col: Color, role: String) -> void:
	var base := roundf(cy - _text_h(f_num, 17.0) * 0.5) + f_num.get_ascent(_fpx(17.0))
	for run in _runs(s, f_num):
		var f: Font = run[1]
		var word: String = run[0].strip_edges()
		var lead := _width(run[0].trim_suffix(" "), f, 17.0) - _width(word, f, 17.0)
		_add_item(x + lead, base - f.get_ascent(_fpx(17.0)), word, f, 17.0, col, role)
		x += _width(run[0], f, 17.0)


func _add_item(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "",
		bg := H5.DECK_BASE) -> float:
	if s == "":
		return 0.0
	var n := _fpx(fs)
	var w := _width(s, f, fs)
	var face := "BigShoulders" if f == f_name else ("AzeretMono" if f == f_num else "Barlow")
	items.append({"t": s, "x": x, "y": y, "w": w, "h": _text_h(f, fs), "asc": f.get_ascent(n), "size": fs,
		"f": f, "face": face, "col": col, "role": role, "bg": bg})
	return w


func _add_right(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "",
		bg := H5.DECK_BASE) -> float:
	return _add_item(x - _width(s, f, fs), y, s, f, fs, col, role, bg)


# Issue 4030 R3: `inner` is the silhouette's band itself (_doll_rect), so the frame's shield and hull bands stay clear.
func _compute_doll_layout(inner: Rect2, code: String) -> Dictionary:
	var doll := H5.paper_doll(code)
	var aspect := float(doll.get("aspect", 3.0))
	var draw_w := inner.size.x
	var draw_h := draw_w / maxf(0.5, aspect)
	if draw_h > inner.size.y:
		draw_h = inner.size.y
		draw_w = draw_h * aspect
	var img_r := Rect2(inner.get_center() - Vector2(draw_w, draw_h) * 0.5, Vector2(draw_w, draw_h))
	var hf: Rect2 = doll.get("hull_frac", Rect2(0.05, 0.1, 0.9, 0.8))
	var hull_r := Rect2(
		img_r.position.x + img_r.size.x * hf.position.x,
		img_r.position.y + img_r.size.y * hf.position.y,
		img_r.size.x * hf.size.x,
		img_r.size.y * hf.size.y)
	return {"doll": doll, "img_r": img_r, "hull_r": hull_r}


# Issue 3999: the pinned card's post-volley forecast, read from the card data alone (never a rules call, so opening or
# hovering the card cannot touch the battle). Where the shield pool and the hull end after the shown volley, and the
# honest word for each:
#   BREAKS / DESTROYED  the end point is 0 and every bearing gun is sure to hit (the rules cap most chances at 95%, so
#                       these are rare by design; they never guess);
#   EXPECTED            the expected end point is 0;
#   POSSIBLE            the expected end point is above 0, but it reaches 0 if every shot lands (each gun's expected
#                       damage divided by its hit chance: an estimate, said as "if every shot lands" in the tip);
#   ""                  no word.
# Empty when no gun bears. Each row's sh_take and hl_take are the gun's expected shield drain and hull damage (battle.gd
# _target_info); without them the card's exp_shields and exp_hull stand in, with no POSSIBLE.
static func forecast_for(pd: Dictionary) -> Dictionary:
	if int(pd.get("bearing", 0)) <= 0:
		return {}
	var hp := maxf(0.0, float(pd.get("hp", 0)))
	var shp := maxf(0.0, float(pd.get("shp", 0)))
	var sh_max := maxf(0.0, float(pd.get("shMax", 0)))
	var sure := true
	var rows := 0
	var have_take := true
	var es := 0.0
	var eh := 0.0
	var sh_all := 0.0
	var hl_all := 0.0
	for wo: Dictionary in pd.get("weapon_odds", []):
		if not bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0)):
			continue
		rows += 1
		var hit := clampi(int(wo.get("hit", 0)), 0, 100)
		sure = sure and hit >= SURE_HIT
		if not (wo.has("sh_take") and wo.has("hl_take")):
			have_take = false
			continue
		es += maxf(0.0, float(wo.sh_take))
		eh += maxf(0.0, float(wo.hl_take))
		if hit > 0:
			sh_all += maxf(0.0, float(wo.sh_take)) * 100.0 / hit
			hl_all += maxf(0.0, float(wo.hl_take)) * 100.0 / hit
	if rows == 0 or not have_take:
		es = maxf(0.0, float(pd.get("exp_shields", 0)))
		eh = maxf(0.0, float(pd.get("exp_hull", 0)))
		sh_all = 0.0
		hl_all = 0.0
		sure = sure and rows > 0
	var out := {"sure": sure}
	if sh_max > 0.0:
		var after := shp - es
		after = 0.0 if after < 1.0 else roundf(after)
		var word := ""
		if shp > 0.0 and after <= 0.0:
			word = "BREAKS" if sure else "EXPECTED"
		elif shp > 0.0 and sh_all >= shp:
			word = "POSSIBLE"
		out["sh"] = {"now": shp, "max": sh_max, "after": minf(after, shp), "take": es, "word": word}
	var h_after := hp - eh
	h_after = 0.0 if h_after < 1.0 else roundf(h_after)
	var h_word := ""
	if hp > 0.0 and h_after <= 0.0:
		h_word = "DESTROYED" if sure else "EXPECTED"
	elif hp > 0.0 and hl_all >= hp:
		h_word = "POSSIBLE"
	out["hull"] = {"now": hp, "max": maxf(1.0, float(pd.get("maxHp", 1))), "after": minf(h_after, hp), "take": eh, "word": h_word}
	return out


# Issue 4596: one stat, the kit's "13 / 20 shield" or "37 / 71 hull" pill over its bar (issue 4457). With a volley shown the
# forecast arrow and the post-volley figure stand beside the pill. A pair wider than `room` drops the maximum, which the tip
# keeps (issue 4269). Returns the stat's rect: its words go to items, its meter (the curve, the arrow, tests) to meters.
func _layout_stat_pill(key: String, at: Vector2, room: float, hp: float, mx: float, sh_max: float) -> Rect2:
	var is_sh := key == "sh"
	var now := float(pinned_data.get("shp", 0)) if is_sh else hp
	var top := sh_max if is_sh else mx
	var now_t: String = "%d" % int(now) if is_sh else Campaign.hull_text(now)
	var top_t: String = "%d" % int(top) if is_sh else Campaign.hull_text(top)
	var icon := "shield" if is_sh else "hull"
	var tone := &"shield" if is_sh else &"neutral"
	var fk: Dictionary = forecast.get(key, {})
	var post := ("%d" % int(fk.after)) if not fk.is_empty() else ""
	var gap := px(6)
	var arrow_w := px(T3.MARK_SIZE)
	var tail := gap + arrow_w + gap + _width(post, f_num, FIG) if post != "" else 0.0
	var chip := _pill(key, icon, "%s / %s" % [now_t, top_t], icon, tone)   # issue 4054 B1
	if chip.size.x + tail > room:
		chip = _pill(key, icon, now_t, icon, tone)
	var stat := Rect2(roundf(at.x), roundf(at.y), floorf(room), _stat_h())
	var bar := Rect2(stat.position.x, stat.end.y - _pin_room() - px(STAT_BAR_H), stat.size.x, px(STAT_BAR_H))
	var chip_r := _place_pill(chip, stat.position, "figure", "label")
	var m := {"key": key, "meaning": &"shield" if is_sh else &"danger", "pill": stat, "chip": chip_r, "bar": bar, "loss": Rect2(),
		"now": clampf(now / maxf(1.0, top), 0.0, 1.0), "after": -1.0, "word": str(fk.get("word", ""))}
	var state := _meter_tip(key, now, top)
	if post != "":
		m["arrow"] = Vector2(roundf(chip_r.end.x + gap + arrow_w * 0.5), roundf(chip_r.get_center().y))
		var post_col := GLACIER if is_sh else (DMG if float(fk.after) <= 0.0 else TEXT)
		_add_item(chip_r.end.x + gap + arrow_w + gap, chip_r.position.y + roundf((chip_r.size.y - _text_h(f_num, FIG)) * 0.5), post, f_num, FIG, post_col, "post")
		m.after = clampf(float(fk.after) / maxf(1.0, top), 0.0, 1.0)
		if m.now > m.after:
			m.loss = Rect2(bar.position.x + bar.size.x * m.after, bar.position.y, bar.size.x * (m.now - m.after), bar.size.y)
	meters.append(m)
	hits.append({"r": stat, "act": "", "arg": null, "tip": _forecast_tip(key, fk) if post != "" else state})
	hits.append({"r": chip_r, "act": "", "arg": null, "tip": state})
	return stat


# A stat's row: its pill, then its bar with room above and below for the whole forecast pin, ink halo and all, so the pin
# never touches the pill, the next row or the section buttons.
func _stat_h() -> float:
	return _pill_h() + px(STAT_BAR_H) + _pin_room() * 2.0


func _pin_room() -> float:
	return ceilf(maxf((T3.PIN_OVERHANG + 2.0) * k, T3.PIN_OVERHANG * k + T3._halo(k) * 0.5))


func _badge_h() -> float:
	return ceilf(_text_h(f_num, 17.0)) + px(6)


# Issue 4030 R3: the shield curve, a shallow quadratic bow from one flank of the silhouette over the top to the other. Never a ring: it stops at both flanks and never closes under the ship (R570).
func _shield_curve(left: float, right: float, apex_y: float, end_y: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var cx := (left + right) * 0.5
	var ctrl_y := 2.0 * apex_y - end_y
	for i in SHIELD_STEPS + 1:
		var t := float(i) / SHIELD_STEPS
		var a := Vector2(left, end_y)
		var b := Vector2(cx, ctrl_y)
		var c := Vector2(right, end_y)
		pts.append(a.lerp(b, t).lerp(b.lerp(c, t), t))
	return pts


# The line from the called section's bracket down to its badge.
func _crit_badge_stem(bracket: Rect2, badge: Rect2) -> PackedVector2Array:
	var x := roundf(clampf(bracket.get_center().x, badge.position.x + px(2), badge.end.x - px(2)))
	return PackedVector2Array([Vector2(x, bracket.end.y), Vector2(x, badge.position.y)])


func _meter_tip(key: String, now: float, top: float) -> String:
	if key == "hull":
		var def := _defense_words()
		return "%s of %s hull left%s." % [Campaign.hull_text(now), Campaign.hull_text(top), ", with " + def if def != "" else ""]
	match str(pinned_data.get("shield_status", "")):
		"GEN LOST": return "The shield generator is lost, so the shield stays down."
		"GEN OFF": return "The shield generator is off, so the shield is down for now."
	var s := "The shield is down" if now <= 0.0 else "%d of %d shield left" % [int(now), int(top)]
	if str(pinned_data.get("shield_status", "")) == "NO RECHARGE":
		return s + ", and it cannot recharge."
	if now <= 0.0:
		return s + "."
	# R177: what each side catches, and the side this volley meets.
	var sh: Array = pinned_data.get("sh", [0, 0, 0, 0])
	var quad := int(pinned_data.get("quad", -1))
	if quad >= 0 and quad < QUAD_WORDS.size():
		s += ", and your shot meets the %s side" % str(QUAD_WORDS[quad]).to_lower()
	var sides := PackedStringArray()
	for i in mini(sh.size(), 4):
		sides.append("%s %d" % [str(QUAD_WORDS[i]).to_lower(), int(sh[i])])
	return s + (". Its sides catch %s." % _list(sides) if not sides.is_empty() else ".")


# What the volley leaves of one meter, for its bar and for the outcome pill.
func _forecast_tip(key: String, fk: Dictionary) -> String:
	var hull := key == "hull"
	var leaves := "An average volley leaves %d %s" % [int(fk.after), "hull" if hull else "shield"]
	match str(fk.word):
		"BREAKS": return "This volley breaks the shield. Every gun is sure to hit."
		"DESTROYED": return "This volley destroys the ship. Every gun is sure to hit."
		"EXPECTED": return "An average volley is enough to %s. Misses can save it." % ("destroy it" if hull else "break the shield")
		"POSSIBLE": return "%s. %s if every shot hits." % [leaves, "The ship is destroyed" if hull else "The shield breaks"]
	if roundi(float(fk.take)) <= 0:
		return "This volley does under 1 damage to the %s." % ("hull" if hull else "shield")
	return "%s, about %d less than now." % [leaves, roundi(float(fk.take))]


# How one gun meets this target's defenses (hud_model.gd gun_marks), for its weapon icon.
func _mark_tip(wo: Dictionary) -> String:
	var parts := PackedStringArray()
	for key in ["sh_tip", "arm_tip"]:
		var words := str(wo.get(key, "")).trim_suffix(".")
		if words != "":
			parts.append(words)
	var way := str(ARC_TIPS.get(str(wo.get("arc", "")).to_upper(), "in every direction"))
	var s := "%s fires %s." % [str(wo.get("name", "")), way]
	return s + (" " + _sentence(_list(parts)) if not parts.is_empty() else "")


# "armor 20% and evasion 10", from the rules' own defense words (hud_model.gd target_defenses).
func _defense_words() -> String:
	return str(pinned_data.get("defenses", "")).trim_suffix(".").replace("Armor", "armor").replace(", evasion", " and evasion")


# A rounded average in words: a figure of 0 may still be a small chance of damage.
static func _about(dmg: int) -> String:
	return "about %d damage" % dmg if dmg > 0 else "under 1 damage"


static func _sentence(s: String) -> String:
	return s.left(1).to_upper() + s.substr(1) + "."


static func _list(words: PackedStringArray) -> String:
	if words.size() < 2:
		return "".join(words)
	return ", ".join(words.slice(0, -1)) + " and " + words[-1]


static func _ascii(s: String) -> String:
	for code: int in ASCII_FOR:
		if s.contains(String.chr(code)):
			s = s.replace(" " + String.chr(code) + " ", ASCII_FOR[code] + " " if ASCII_FOR[code] == "," else " " + ASCII_FOR[code] + " ").replace(String.chr(code), ASCII_FOR[code])
	return s


# ---------------------------------------------------------------- the E3 pills (issue 4596)

# One pill from the kit, unplaced and hidden until _place_pill seats it. It takes no mouse: the card's own hit areas answer
# for it, as they do for every drawn part.
func _pill(kind: String, icon: String, value: String, caption: String, tone: StringName, tip := "") -> Dictionary:
	var spec := "%s|%s|%s|%s|%s|%s" % [kind, icon, value, caption, tone, k]
	var node: PanelContainer = _pill_pool.get(spec)
	if node == null:
		node = T3.icon_chip(icon, value, caption, tone, k) if kind in ["sh", "hull", "los", "arc"] else T3.stat_pill(value, caption, tone, icon, k)
		pinned_card.add_child(node)
		_pill_pool[spec] = node
		node.reset_size()
		# Both boxes place their words now, not at the end of the frame, so `items` can hold where each word really stands.
		node.notification(Container.NOTIFICATION_SORT_CHILDREN)
		node.get_child(0).notification(Container.NOTIFICATION_SORT_CHILDREN)
	node.visible = false
	_pill_used[spec] = true
	return {"kind": kind, "tone": tone, "icon": icon, "node": node, "size": node.size, "tip": tip}


# Seats a pill and mirrors its words into `items`, where the overlap, size and contrast checks read every word on the card.
func _place_pill(pill: Dictionary, at: Vector2, figure_role: String, caption_role: String) -> Rect2:
	var node: PanelContainer = pill.node
	var row: Control = node.get_child(0)
	pill["r"] = Rect2(at.round(), pill.size)
	node.position = pill.r.position
	node.visible = true
	for word in row.get_children():
		if word is Label:
			var figure := word.name == &"PillFigure"
			var spot: Vector2 = pill.r.position + row.position + word.position
			_add_item(spot.x, spot.y, word.text, f_num if figure else f_body, T3.PILL_FIGURE_SIZE if figure else T3.PILL_CAPTION_SIZE,
				T3.colour(pill.tone if figure else &"text"), figure_role if figure else caption_role)
			items[-1]["pill"] = true   # the kit's own label prints it, so _draw_pinned_card does not
	pills.append(pill)
	return pill.r


func _drop_unused_pills() -> void:
	for spec: String in _pill_pool.keys():
		if not _pill_used.has(spec):
			_pill_pool[spec].free()
			_pill_pool.erase(spec)


func _pill_h() -> float:
	return ceilf(maxf(px(T3.PILL_HEIGHT), T3.art_box("t3_pill", k).get_minimum_size().y + maxf(_text_h(f_num, T3.PILL_FIGURE_SIZE), _text_h(f_body, T3.PILL_CAPTION_SIZE))))


# Seats pills left to right, each in the first row with room for it, so a short pill fills the gap a long one left. A spare
# pill never opens a row of its own.
func _pill_rows(all: Array[Dictionary], width: float) -> Array[Array]:
	var rows: Array[Array] = []
	for pill in all:
		var seat := -1
		for i in rows.size():
			var used: float = rows[i].reduce(func(sum: float, p: Dictionary) -> float: return sum + p.size.x + px(PILL_GAP), 0.0)
			if seat < 0 and rows[i].size() < PILLS_A_ROW and used + pill.size.x <= width:
				seat = i
		if seat < 0 and not pill.get("spare", false):
			seat = rows.size()
			rows.append([])
		if seat >= 0:
			rows[seat].append(pill)
	return rows


func _pill_rows_h(rows: Array[Array]) -> float:
	return _pill_h() * rows.size() + px(PILL_GAP) * maxi(0, rows.size() - 1)


func _seat_pill_rows(rows: Array[Array], at: Vector2) -> void:
	var y := at.y
	for row in rows:
		var x := at.x
		for pill: Dictionary in row:
			var r := _place_pill(pill, Vector2(x, y), pill.kind, pill.kind)
			hits.append({"r": r, "act": "", "arg": null, "tip": pill.tip})
			x += r.size.x + px(PILL_GAP)
		y += _pill_h() + px(PILL_GAP)


# Issue 4596: on a raised slot a card taller than its room gives up what the screen already shows, one thing at a time. First
# the best hit chance (the Orders deck lists every gun's beside it), then the silhouette's frame (its three slices are the
# section buttons again), with the shield and the hull side by side in its place.
func _layout_pinned_card() -> void:
	for step in 3:
		squeeze = step
		_layout_card()
		if not dock_raised or pinned_card.size.y <= dock_room or (step == 1 and pinned_card.size.x - px(24) < px(STAT_MIN * 2.0 + COL_GAP)):
			return


func _layout_card() -> void:
	items.clear()
	hits.clear()
	section_rects.clear()
	section_chips.clear()
	meters.clear()
	pills.clear()
	section_pips.clear()
	rules.clear()
	trait_icons.clear()
	gun_icons.clear()
	close_rect = Rect2()
	crit_badge = Rect2()
	crit_stem = PackedVector2Array()
	fire_rect = Rect2()
	call_cue_rect = Rect2()
	regen_badge = Rect2()
	paper_doll_hull_rect = Rect2()
	wide = false
	if pinned_data.is_empty():
		return
	_pill_used.clear()
	if _theme_k != k:
		_theme_k = k
		pinned_card.theme = UiF2.build_theme(k)   # the pills' own type variations live in it
	var is_enemy := str(pinned_data.get("side", "enemy")) == "enemy"
	forecast = forecast_for(pinned_data) if is_enemy and int(pinned_data.get("bearing", 0)) > 0 else {}

	# Issue 4269: the slot's width picks the form. The guns' column opens only when a gun has a row to put in it.
	var pad := px(12)
	var room := _slot().size.x
	var guns := _gun_rows()
	wide = room >= px(WIDE_MIN) and is_enemy and not guns.is_empty()
	var w := minf(room, px(Ledger.DOCK_CARD_MAX))
	var inner_w := w - pad * 2.0
	close_rect = Rect2(w - pad - px(CLOSE_SZ), pad, px(CLOSE_SZ), px(CLOSE_SZ))
	var close_tip := "Close the card and clear its aim (Esc or quick right-click)." if has_fire_plan() \
		else "Close the card (Esc, quick right-click or click empty space)."
	hits.append({"r": close_rect, "act": "close", "arg": pinned_id, "tip": close_tip})

	var bottom: float
	var head_x := pad + (px(DOLL_W + COL_GAP) if wide or _framed(inner_w) else 0.0)
	var head_end := pad + px(DOLL_W + COL_GAP + FACTS_W) if wide else close_rect.position.x - px(10)
	tag_row = regen_needs_row(head_end - head_x)
	var stats := 2 if float(pinned_data.get("shMax", 0)) > 0.0 else 1
	var ident_h := px(NAME_H) + _stat_h() * (1 if squeeze > 1 else stats) + px(CHIP_H)
	ident_h = (ident_h if squeeze > 1 else maxf(px(IDENT_H), ident_h)) + (px(TAG_ROW_H) if tag_row else 0.0)
	if wide:
		var ident_w := px(DOLL_W + COL_GAP + FACTS_W)
		var gx := pad + ident_w + px(BLOCK_GAP)
		var gun_r := Rect2(gx, pad, close_rect.position.x - px(10) - gx, 0.0)
		var outcome_rows := _pill_rows(_outcome_pills(), gun_r.size.x)
		var column_h := _gun_column_h(guns, outcome_rows)
		var block_h := maxf(column_h, maxf(ident_h, _slot().size.y - pad * 2.0) if dock_slot.has_area() else ident_h)
		_layout_ident(Rect2(pad, pad, ident_w, block_h), pad + ident_w)
		gun_r.position.y += floorf((block_h - column_h) * 0.5)
		_layout_gun_column(gun_r, guns, outcome_rows)
		rules.append(Rect2(roundf(gx - px(BLOCK_GAP) * 0.5), pad, maxf(1.0, px(1)), block_h))
		bottom = pad + block_h
	else:
		# issue 4407: a card with no outcomes under it (your own ship's) is never shorter than the Ship Card beside it
		if not is_enemy and dock_slot.has_area() and not dock_raised:
			ident_h = maxf(ident_h, dock_slot.size.y - pad * 2.0)
		_layout_ident(Rect2(pad, pad, inner_w, ident_h), close_rect.position.x - px(10))
		bottom = pad + ident_h
		if is_enemy:
			bottom = _layout_outcome_strip(Rect2(pad, bottom, inner_w, 0.0))
	# Issue 4128 (#007): the one Fire button lives in the bottom-right Orders deck (ledger.gd), never here.
	pinned_card.size = Vector2(w, ceilf(bottom + pad))
	_drop_unused_pills()
	for hit in hits:
		hit.tip = _ascii(str(hit.tip)).strip_edges()


func _framed(w: float) -> bool:
	return squeeze < 2 and w - px(DOLL_W + COL_GAP) >= px(DOLL_MIN_FACTS)


# The ship block: the silhouette in its frame, and beside it the name, the shield and hull pills and the section buttons.
# `head_right` ends the name's row (the stacked form keeps the Close button there).
func _layout_ident(r: Rect2, head_right: float) -> void:
	var hp := float(pinned_data.get("hp", 0))
	var mx := maxf(1.0, float(pinned_data.get("maxHp", 1)))
	var sh_max := float(pinned_data.get("shMax", 0))
	var framed := _framed(r.size.x)
	var fx := r.position.x + (px(DOLL_W + COL_GAP) if framed else 0.0)
	var fw := r.end.x - fx
	_layout_name(fx, r.position.y, head_right)
	var head_h := px(NAME_H) + (px(TAG_ROW_H) if tag_row else 0.0)

	var stats := ["sh", "hull"] if sh_max > 0.0 else ["hull"]
	var chip_y := r.end.y - px(CHIP_H)
	var paired := squeeze > 1
	var stat_rows := 1 if paired else stats.size()
	var stat_w := floorf((fw - px(COL_GAP) * (stats.size() - 1)) / stats.size()) if paired else fw
	var free := chip_y - (r.position.y + head_h) - _stat_h() * stat_rows
	var step := floorf(free / float(stat_rows + 1))
	var at := Vector2(fx, r.position.y + head_h + step)
	for key: String in stats:
		_layout_stat_pill(key, at, stat_w, hp, mx, sh_max)
		at += Vector2(stat_w + px(COL_GAP), 0.0) if paired else Vector2(0.0, _stat_h() + step)

	var called: Dictionary = pinned_data.get("called", {})
	var ok_map := {}
	for co in called.get("secs", []):
		ok_map[str(co.get("id", ""))] = bool(co.get("ok", true))
	var can_call := str(pinned_data.get("side", "enemy")) == "enemy" and not called.is_empty() and bool(pinned_data.get("can_call", true))
	_layout_chips(Rect2(fx, chip_y, fw, px(CHIP_H)), called, ok_map, can_call)
	if framed:
		_layout_frame(Rect2(r.position.x, r.position.y, px(DOLL_W), r.size.y), called, ok_map, can_call, sh_max > 0.0)
	else:
		_well_rect = Rect2()
		_doll_rect = Rect2()


# Issue 4302: the tag is never dropped. It shares the name's row only when the name still fits there at its full size;
# otherwise (long names, and 115% or 130% UI scale) it takes a row of its own under the name.
func regen_needs_row(row_w: float) -> bool:
	var tag := str(pinned_data.get("regen_tag", ""))
	return tag != "" and _width(str(pinned_data.get("name", "")).to_upper(), f_name, 28.0) > row_w - _regen_w(tag) - px(10)


func _regen_w(tag: String) -> float:
	return ceilf(_runs_w(tag) + px(PILL_PAD) * 2.0)


# An enemy that mends or rises again is a warning; your own ship's is good news (ship_plate.gd holds the four colours).
func regen_col() -> Color:
	var rises := bool(pinned_data.get("reassembly", false)) and int(pinned_data.get("hull_regen", 0)) <= 0
	if str(pinned_data.get("side", "enemy")) == "enemy":
		return Plate.REASSEMBLE_COL if rises else Plate.REGEN_COL
	return Plate.FRIEND_REASSEMBLE_COL if rises else Plate.FRIEND_REGEN_COL


func _layout_name(x: float, y: float, right: float) -> void:
	var regen_tag := str(pinned_data.get("regen_tag", ""))
	if regen_tag != "":
		var rb_h := _badge_h()
		var rb_w := _regen_w(regen_tag)
		if tag_row:
			regen_badge = Rect2(x, roundf(y + px(NAME_H)), rb_w, rb_h)
		else:
			regen_badge = Rect2(floorf(right - rb_w), roundf(y + (px(36) - rb_h) * 0.5), rb_w, rb_h)
			right = regen_badge.position.x - px(10)
		_add_runs(regen_badge.position.x + px(PILL_PAD), regen_badge.get_center().y, regen_tag, regen_col(), "regen_badge")
		var rtip := str(pinned_data.get("regen_tip", ""))
		hits.append({"r": regen_badge, "act": "", "arg": null, "tip": rtip if rtip != "" else regen_tag})
	var name_w := right - x
	var raw_nm := str(pinned_data.get("name", ""))
	var nm := raw_nm.to_upper()
	var name_col := HUNTER if bool(pinned_data.get("hunter", false)) else TEXT
	var name_fs := 30.0
	while name_fs > 28.0 and _width(nm, f_name, name_fs) > name_w:
		name_fs -= 1.0
	if _width(nm, f_name, name_fs) <= name_w:
		_add_item(x, y, nm, f_name, name_fs, name_col, "name")
	else:
		var med_fs := 21.0
		while med_fs > 17.0 and _width(raw_nm, f_med, med_fs) > name_w:
			med_fs -= 1.0
		if _width(raw_nm, f_med, med_fs) <= name_w:
			_add_item(x, y + roundf((px(36) - _text_h(f_med, med_fs)) * 0.5), raw_nm, f_med, med_fs, name_col, "name")
		else:
			_layout_long_name(x, y, raw_nm, name_w, name_col)
	hits.append({"r": Rect2(x, y, name_w, px(38)), "act": "", "arg": null, "tip": _header_tip()})


# A name too long for one line at 17 px takes two, so a real ship's name is never cut.
func _layout_long_name(x: float, y: float, nm: String, w: float, col: Color) -> void:
	var words := nm.split(" ", false)
	var first := ""
	var at := 0
	while at < words.size() - 1 and _width((first + " " + words[at]).strip_edges(), f_med, 17.0) <= w:
		first = (first + " " + words[at]).strip_edges()
		at += 1
	if first == "":
		_add_item(x, y + roundf((px(36) - _text_h(f_med, 17.0)) * 0.5), _trim(nm, f_med, 17.0, w), f_med, 17.0, col, "name")
		return
	var top := y - px(2)
	_add_item(x, top, first, f_med, 17.0, col, "name")
	_add_item(x, top + floorf(_text_h(f_med, 17.0)), _trim(" ".join(words.slice(at)), f_med, 17.0, w), f_med, 17.0, col, "name")


# Issue 4269: PROW | MID | ENG as three buttons, bow first, each with its own HP: a click calls the shot there. The called
# one prints hp/max and sits engaged; a lost section prints 0 and cannot be called.
func _layout_chips(r: Rect2, called: Dictionary, ok_map: Dictionary, can_call: bool) -> void:
	var secs: Array = pinned_data.get("sections", [])
	var picked := str(called.get("sec", ""))
	var gap := px(6)
	var cells: Array[Dictionary] = []
	for full in [true, false]:
		cells.clear()
		var used := gap * 2.0
		for i in 3:
			var zk: String = Sections.KEYS[i]
			var si: Dictionary = secs[i] if i < secs.size() else {}
			var lost := bool(si.get("lost", false))
			var num := ""
			if si.has("hp") and si.has("max"):
				var hp := 0 if lost else int(si["hp"])
				num = "%d/%d" % [hp, int(si["max"])] if full and picked == zk and not lost else "%d" % hp
			var need := px(PILL_PAD) * 2.0 + _width(zk.to_upper(), f_med, 17.0) + (px(6) + _width(num, f_num, 17.0) if num != "" else 0.0)
			cells.append({"k": zk, "info": si, "lost": lost, "num": num, "need": ceilf(need)})
			used += ceilf(need)
		if used <= r.size.x:
			var spare := floorf((r.size.x - used) / 3.0)
			for c in cells:
				c.need += spare
			break
	var x := r.position.x
	for c: Dictionary in cells:
		var chip := Rect2(roundf(x), r.position.y, c.need, r.size.y)
		var zk: String = c.k
		var ok := bool(ok_map.get(zk, not c.lost))
		var col := EMBER if picked == zk else TEXT
		var lw := _width(zk.to_upper(), f_med, 17.0)
		var nw := px(6) + _width(c.num, f_num, 17.0) if c.num != "" else 0.0
		var tx := roundf(chip.get_center().x - (lw + nw) * 0.5)
		var cy := chip.position.y + (chip.size.y - px(7)) * 0.5   # its condition strip runs under the words
		_add_item(tx, roundf(cy - _text_h(f_med, 17.0) * 0.5), zk.to_upper(), f_med, 17.0, EMBER if picked == zk else TEXT2, "section")
		if c.num != "":
			_add_item(tx + lw + px(6), roundf(cy - _text_h(f_num, 17.0) * 0.5), c.num, f_num, 17.0, DMG if c.lost else col, "section_hp")
		section_chips[zk] = chip
		section_pips[zk] = {"r": Rect2(chip.position.x + px(PILL_PAD), chip.end.y - px(8), chip.size.x - px(PILL_PAD) * 2.0, px(3)),
			"fill": 0.0 if c.lost else clampf(float(c.info.get("fraction", 1.0)), 0.0, 1.0), "lost": c.lost}
		hits.append({"r": chip, "act": "called" if can_call and ok and not c.lost else "", "arg": zk, "tip": _section_tip(zk, c.info, called, ok)})
		x += c.need + gap


# The silhouette's frame: the shield curve over the hull, the three hull zones (a click calls the shot there too), and
# under them either the quiet cue or the called shot's crit badge.
func _layout_frame(well: Rect2, called: Dictionary, ok_map: Dictionary, can_call: bool, has_sh: bool) -> void:
	_well_rect = well
	var foot := _badge_h() + px(8) if can_call else px(8)
	var top := well.position.y + (px(CURVE_BAND) if has_sh else px(8))
	_doll_rect = Rect2(well.position.x + px(8), top, well.size.x - px(16), well.end.y - foot - top)
	var dlay := _compute_doll_layout(_doll_rect, str(pinned_data.get("code", "")))
	var doll: Dictionary = dlay["doll"]
	var img_r: Rect2 = dlay["img_r"]
	var hull_r: Rect2 = dlay["hull_r"]
	paper_doll_hull_rect = hull_r
	if has_sh:
		var left := maxf(well.position.x + px(12), minf(img_r.position.x, hull_r.position.x) - px(4))
		var right := minf(well.end.x - px(12), maxf(img_r.end.x, hull_r.end.x) + px(4))
		meters[0]["curve"] = _shield_curve(left, right, well.position.y + px(9), top + px(12))

	var secs: Array = pinned_data.get("sections", [])
	var picked := str(called.get("sec", ""))
	var zrects: Dictionary = doll.get("zone_rects", {})
	for i in 3:
		var zk: String = Sections.KEYS[i]
		var zr: Rect2
		if zrects.has(zk):
			var zf: Rect2 = zrects[zk]
			zr = Rect2(img_r.position + img_r.size * zf.position, img_r.size * zf.size)
		else:
			var zw := hull_r.size.x / 3.0
			zr = Rect2(hull_r.position.x + zw * i, hull_r.position.y, zw, hull_r.size.y)
		section_rects[zk] = zr
		var si: Dictionary = secs[i] if i < secs.size() else {}
		var lost := bool(si.get("lost", false))
		var ok := bool(ok_map.get(zk, not lost))
		hits.append({"r": zr, "act": "called" if can_call and ok and not lost else "", "arg": zk, "tip": _section_tip(zk, si, called, ok)})
	if not can_call:
		return
	var foot_y := well.end.y - _badge_h() - px(5)
	if picked == "":
		# Issue 4073 (Ryan's Playtest 4: "fire without calling a shot"): the whole hull is already the aim, so the sections
		# read as an option, never a step before Fire.
		var cw := _width(CALL_CUE, f_body, 17.0)
		call_cue_rect = Rect2(roundf(well.get_center().x - cw * 0.5), foot_y, ceilf(cw), _badge_h())
		_add_item(call_cue_rect.position.x, foot_y + roundf((_badge_h() - _text_h(f_body, 17.0)) * 0.5), CALL_CUE, f_body, 17.0, TEXT2, "call_cue")
		hits.append({"r": call_cue_rect, "act": "", "arg": null,
			"tip": "Called shots are optional, and without one a hull hit can land anywhere. Click PROW, MID or ENG to aim there at -%d%% aim and +%d%% crit." % [
				int(called.get("aim", 0)), int(called.get("crit", 0))]})
	elif section_rects.has(picked):
		# Issue 4030 R3 (Ryan: never a stray "+15% crit" in the corner): the crit bonus is one badge hung under the called
		# section and tied to its bracket by a line; the aim cost and the rest are its tip.
		var si: Dictionary = secs[Sections.KEYS.find(picked)] if Sections.KEYS.find(picked) < secs.size() else {}
		var where := picked.to_upper()
		if int(si.get("max", 0)) > 0:
			where = "%s (%d of %d hull)" % [where, int(si.get("hp", 0)), int(si["max"])]
		var txt := "+%d%% crit" % int(called.get("crit", 0))
		var bw := ceilf(_runs_w(txt) + px(PILL_PAD) * 2.0)
		var bracket: Rect2 = Rect2(section_rects[picked]).grow(px(2)).intersection(well)
		crit_badge = Rect2(roundf(clampf(bracket.get_center().x - bw * 0.5, well.position.x + px(5), well.end.x - bw - px(5))), foot_y, bw, _badge_h())
		crit_stem = _crit_badge_stem(bracket, crit_badge)
		_add_runs(crit_badge.position.x + px(PILL_PAD), crit_badge.get_center().y, txt, EMBER, "called_mod")
		hits.append({"r": crit_badge, "act": "", "arg": null, "tip": "Hull hits aim at %s for +%d%% crit. The -%d%% aim is already in every hit chance." % [
			where, int(called.get("crit", 0)), int(called.get("aim", 0))]})


# ---------------------------------------------------------------- the guns and what comes of them

# The guns that bear, plus any bearing gun toggled out of the volley (issue 4128). A click on a row toggles it.
func _gun_rows() -> Array:
	return pinned_data.get("weapon_odds", []).filter(func(wo: Dictionary) -> bool: return _gun_ready(wo) or _gun_excluded(wo))


static func _gun_ready(wo: Dictionary) -> bool:
	return bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0))


func _gun_excluded(wo: Dictionary) -> bool:
	return _can_toggle() and bool(wo.get("excluded", false))


func _can_toggle() -> bool:
	return str(pinned_data.get("side", "")) == "enemy" and has_fire_plan() and str(pinned_data.get("burn_line", "")) == ""


# Every gun without a row and its reason, as one sentence: "Spark flak is point defense and Sear lance is reloading (2)."
func _idle_line() -> String:
	var out := PackedStringArray()
	for wo: Dictionary in pinned_data.get("weapon_odds", []):
		if not _gun_ready(wo) and not _gun_excluded(wo):
			var why := str(wo.get("reason", "Cannot fire"))
			why = why.left(1).to_lower() + why.substr(1)
			out.append("%s %s%s" % [str(wo.get("name", "")), "has " if why.begins_with("no ") else ("" if why.begins_with("cannot") else "is "), why])
	return _sentence(_list(out)) if not out.is_empty() else ""


func _gun_tip(wo: Dictionary) -> String:
	var nm := str(wo.get("name", ""))
	if _gun_excluded(wo):
		return "%s is out of this volley. Click to add it back." % nm
	var s := "%s has %d%% to hit, for %s." % [nm, int(wo.get("hit", 0)), _about(int(wo.get("dmg", 0)))]
	if wo.get("folded", false):
		s = "%s misses, because the target folds away from it%s." % [nm, ", though its spread can still splash" if str(wo.get("why", "")).contains("splash") else ""]
	elif wo.has("shots") and wo.has("dmg_mult"):
		s = "%s fires %d shot%s of %d at %d%% to hit, for %s." % [nm, int(wo.shots), "" if int(wo.shots) == 1 else "s", int(wo.dmg_mult), int(wo.get("hit", 0)), _about(int(wo.get("dmg", 0)))]
	return s + (" Click to remove it from this volley." if _can_toggle() and int(wo.get("i", -1)) >= 0 else "")


# Where a gun's hit chance and damage come from (the rules' own breakdown), for the figure at the end of its row.
func _odds_tip(wo: Dictionary) -> String:
	var parts := PackedStringArray()
	if str(wo.get("why", "")) != "" and not wo.get("folded", false):
		parts.append("Hit chance: %s." % _why(wo))
	if str(wo.get("equation", "")) != "":
		parts.append("Damage a shot: %s." % str(wo.equation).trim_prefix("DMG "))
	return " ".join(parts)


# The rules' reason for a hit chance, in the game's own term for it.
static func _why(wo: Dictionary) -> String:
	return str(wo.get("why", "")).replace("accuracy", "aim")


func _no_shot() -> bool:
	return bool(pinned_data.get("los_blocked", false)) or not pinned_data.get("weapon_odds", []).any(_gun_ready)


# What blocks the line, or why no gun fires, then each gun's own reason when there is room for a second sentence.
func _no_shot_tip() -> String:
	var why := _strip_bb(str(pinned_data.get("los_text", "")))
	if why == "":
		why = _strip_bb(str(pinned_data.get("line", "")))
	if why == "":
		why = "No gun can fire from here"
	why = why.trim_suffix(".") + "."
	var idle := _idle_line()
	return why + " " + idle if idle != "" and why.count(". ") == 0 else why


# The total and its split. Issue 4596: the split was words on the stat rows; the bars draw it now.
func _volley_tip() -> String:
	var sh := int(pinned_data.get("exp_shields", 0))
	var hl := int(pinned_data.get("exp_hull", 0))
	if sh + hl <= 0:
		return "This volley does no direct damage."
	return "About %d damage on average%s%s" % [sh + hl, " from the planned hex" if pinned_data.get("planned", false) else "",
		(": %d to shields, %d to hull." % [sh, hl]) if sh > 0 else ". All to hull."]


func _volley_total() -> int:
	return int(pinned_data.get("exp_shields", 0)) + int(pinned_data.get("exp_hull", 0))


func _returns_tip(ret: Dictionary) -> String:
	var more := int(ret.get("guns", 1)) - 1
	return "Its %s reaches you next turn at %d%% to hit, for %s.%s" % [
		str(ret.get("gun", "")), int(ret.get("hit", 0)), _about(int(ret.get("dmg", 0))),
		" %d more gun%s in arc too." % [more, " is" if more == 1 else "s are"] if more > 0 else ""]


# The strongest thing the volley may do, as [words, its meter's key], or [] when the figures say it all. The hull outranks the
# shield: a ship that dies takes its shield with it.
func _outcome() -> Array:
	for key: String in ["hull", "sh"]:
		var said := str((OUTCOMES[key] as Dictionary).get(str((forecast.get(key, {}) as Dictionary).get("word", "")), ""))
		if said != "":
			return [said, key]
	return []


# Issue 4596: what the volley does and what it costs you, as pills, the gain first. The stacked form adds the best hit chance,
# since its guns are listed in the Orders deck beside it.
func _outcome_pills() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _no_shot():
		out.append(_pill("los", "no_fire", "", "Line blocked" if bool(pinned_data.get("los_blocked", false)) else "No shot", &"warn", _no_shot_tip()))
	var bearing := int(pinned_data.get("bearing", 0))
	if bearing > 0:
		var best := {}
		var best_pill := {}
		var firing := PackedStringArray()
		for wo: Dictionary in _gun_rows():
			if _gun_ready(wo) and not _gun_excluded(wo):
				firing.append(str(wo.get("name", "")))
				if not bool(wo.get("folded", false)) and int(wo.get("hit", 0)) > int(best.get("hit", -1)):
					best = wo
		if not wide and not best.is_empty():
			best_pill = _pill("best", "focus", "%d%%" % int(best.get("hit", 0)), "to hit", &"neutral", "%s has the best aim%s. The Orders deck shows every gun." % [
				str(best.get("name", "")), ": " + _why(best) if _why(best) != "" else " at %d%% to hit" % int(best.get("hit", 0))])
			out.append(best_pill)
		out.append(_pill("volley", "blast", "%d" % _volley_total(), "damage", &"neutral", _volley_tip()))
		var call := _outcome()
		if not call.is_empty():
			if squeeze > 0:
				out.erase(best_pill)
			out.append(_pill("outcome", "breach" if call[1] == "hull" else "shield_break", "", call[0], &"good" if call[1] == "hull" else &"shield", _forecast_tip(call[1], forecast[call[1]])))
		var arc := _pill("arc", "arc", "%d" % bearing, "in arc", &"neutral",
			(_list(firing) + (" is in arc. " if firing.size() == 1 else " are in arc. ") if not firing.is_empty() else "") + _idle_line())
		arc["spare"] = true
		out.append(arc)
	# Issue 3999: only when this ship's own guns (ready on its next turn) reach where your ship will stand (the ghost, else its
	# hex). Its tip names the gun and its hit chance (4457).
	var ret: Dictionary = pinned_data.get("returns", {})
	if not ret.is_empty():
		var hurts := int(ret.get("dmg", 0)) > 0
		var cost := _pill("returns", "warn", "%d" % int(ret.dmg) if hurts else "%d%%" % int(ret.get("hit", 0)), "return fire", &"bad", _returns_tip(ret))
		out.insert(out.size() - (1 if bearing > 0 else 0), cost)   # before the arc count, which fills whatever room is left
	return out


func _gun_column_h(guns: Array, outcome_rows: Array[Array]) -> float:
	var h := px(ROW_H) * guns.size()
	if str(pinned_data.get("burn_line", "")) != "":
		h += px(ROW_H)
	if not outcome_rows.is_empty():
		h += px(12) + _pill_rows_h(outcome_rows)
	return h


# The wide form's right side: one row a gun, its weapon icon first and its hit chance in one right-hand column (issue 4030 R2),
# then the outcome pills under a rule.
func _layout_gun_column(r: Rect2, guns: Array, outcome_rows: Array[Array]) -> void:
	var y := r.position.y
	var row_h := px(ROW_H)
	var word_y := roundf((row_h - _text_h(f_med, 17.0)) * 0.5)
	var fig_y := roundf((row_h - _text_h(f_num, FIG)) * 0.5)
	if _layout_burn_line(r, y + word_y):
		y += row_h
	var icon_sz := px(T3.MARK_SIZE)
	var all_guns: Array = pinned_data.get("weapon_odds", [])
	var sides := Ledger.gun_sides(all_guns)
	for wo: Dictionary in guns:
		var nm := str(wo.get("name", ""))
		var side := sides[all_guns.find(wo)]   # issue 4302: Port or Stbd after the name of a twin gun
		var side_w := _width(side, f_med, 17.0) + px(8) if side != "" else 0.0
		var wi := int(wo.get("i", -1))
		var row := Rect2(r.position.x, y, r.size.x, row_h)
		var folded := bool(wo.get("folded", false))
		var off := _gun_excluded(wo)
		var lead := Rect2(row.position.x, roundf(y + (row_h - icon_sz) * 0.5), icon_sz, icon_sz)
		var name_x := lead.end.x + px(8)
		gun_icons.append({"r": lead, "id": Icons.weapon(str(wo.get("kind", ""))), "col": TEXT3 if off else TEXT2})
		if off or folded:
			var word := HudModel.FOLD_NOTE if folded and not off else "OFF"
			var role := "weapon_off" if word == "OFF" else "weapon"
			var col := TEXT2 if word == "OFF" else TEXT
			var off_w := _add_item(name_x, y + word_y, _trim(nm, f_med, 17.0, row.end.x - name_x - _width(word, f_med, 17.0) - px(12) - side_w), f_med, 17.0, col, role)
			_add_item(name_x + off_w + px(8), y + word_y, side, f_med, 17.0, TEXT2, "gun_side")
			_add_right(row.end.x, y + word_y, word, f_med, 17.0, col, role if word == "OFF" else "weapon_pct")
			hits.append({"r": row, "act": "toggle_weapon" if _can_toggle() else "", "arg": wi, "wrow": wi, "tip": _gun_tip(wo)})
			y += row_h
			continue
		var pct := "%d%%" % int(wo.get("hit", 0))
		var traits: Array[Dictionary] = []
		if StringName(str(wo.get("sh_mark", ""))) == T3.MARK_FULL and float(pinned_data.get("shp", 0)) > 0.0:
			traits.append({"kind": "shield_pierce", "word": "pierces shields", "why": str(wo.get("sh_tip", ""))})
		if StringName(str(wo.get("arm_mark", ""))) == T3.MARK_FULL and int(pinned_data.get("arm", 0)) >= 20:
			traits.append({"kind": "armor_pierce", "word": "ignores armor", "why": str(wo.get("arm_tip", ""))})
		var icons_w := (px(10) + traits.size() * icon_sz + (traits.size() - 1) * px(4)) if not traits.is_empty() else 0.0
		var pct_w := _width(pct, f_num, FIG)
		var name_room := row.end.x - name_x - pct_w - px(14) - icons_w - side_w
		var nw := _add_item(name_x, y + word_y, _trim(nm, f_med, 17.0, name_room), f_med, 17.0, TEXT, "weapon")
		nw += side_w if _add_item(name_x + nw + px(8), y + word_y, side, f_med, 17.0, TEXT2, "gun_side") > 0.0 else 0.0
		_add_right(row.end.x, y + fig_y, pct, f_num, FIG, EMBER if bool(wo.get("best", false)) or bool(wo.get("armed", false)) else TEXT, "weapon_pct")
		hits.append({"r": row, "act": "toggle_weapon" if _can_toggle() and wi >= 0 else "", "arg": wi, "wrow": wi, "tip": _gun_tip(wo)})
		# Issue 4596: the row's detail, a hover for each part of it ("part" names its gun; "wrow" stays the one row).
		hits.append({"r": Rect2(row.position.x, y, name_x - row.position.x, row_h), "act": "", "arg": null, "part": wi, "tip": _mark_tip(wo)})
		if _odds_tip(wo) != "":
			hits.append({"r": Rect2(row.end.x - pct_w - px(7), y, pct_w + px(7), row_h), "act": "", "arg": null, "part": wi, "tip": _odds_tip(wo)})
		var ix := name_x + nw + px(10)
		for tr: Dictionary in traits:
			var ir := Rect2(roundf(ix), roundf(y + (row_h - icon_sz) * 0.5), icon_sz, icon_sz)
			trait_icons.append({"r": ir, "kind": tr.kind})
			hits.append({"r": ir.grow(px(3)), "act": "", "arg": null, "part": wi,
				"tip": "%s %s%s." % [nm, tr.word, ": " + str(tr.why).trim_suffix(".") if str(tr.why) != "" else ""]})
			ix += icon_sz + px(4)
		y += row_h

	if not outcome_rows.is_empty():
		rules.append(Rect2(r.position.x, roundf(y + px(6)), r.size.x, maxf(1.0, px(1))))
		_seat_pill_rows(outcome_rows, Vector2(r.position.x, y + px(12)))


# The planned burn's line, never wider than its column: a cut one shows whole on hover.
func _layout_burn_line(r: Rect2, y: float) -> bool:
	var line := str(pinned_data.get("burn_line", ""))
	if line == "":
		return false
	var shown := _trim(line, f_med, 17.0, r.size.x)
	var w := _add_item(r.position.x, y, shown, f_med, 17.0, TEXT2)
	if shown != line:
		hits.append({"r": Rect2(r.position.x, y, w, ceilf(_text_h(f_med, 17.0))), "act": "", "arg": null, "tip": line})
	return true


# The stacked form's outcome pills under the ship: the best hit chance and the volley (or the one pill that says there is no
# shot), what it should do and the return fire. The Orders deck's weapon rows stand beside the card with each gun, so none
# repeats here.
func _layout_outcome_strip(r: Rect2) -> float:
	var y := r.position.y
	if _layout_burn_line(r, y + px(4)):
		y += px(4) + ceilf(_text_h(f_med, 17.0))
	for wo: Dictionary in _gun_rows():
		if not bool(wo.get("folded", false)) or _gun_excluded(wo):
			continue
		# A gun that must miss looks the same as a bad shot in the figures below, so its one reason keeps a line here.
		var fw := _add_item(r.position.x, y + px(4), HudModel.FOLD_NOTE, f_med, 17.0, TEXT, "weapon")
		hits.append({"r": Rect2(r.position.x, y + px(4), fw, ceilf(_text_h(f_med, 17.0))),
			"act": "toggle_weapon" if _can_toggle() else "", "arg": int(wo.get("i", -1)), "tip": _gun_tip(wo)})
		y += px(4) + ceilf(_text_h(f_med, 17.0))
		break
	var rows := _pill_rows(_outcome_pills(), r.size.x)
	if rows.is_empty():
		return y
	rules.append(Rect2(r.position.x, roundf(y + px(6)), r.size.x, maxf(1.0, px(1))))
	_seat_pill_rows(rows, Vector2(r.position.x, y + px(12)))
	return y + px(12) + _pill_rows_h(rows)


func _draw_pinned_card() -> void:
	if pinned_data.is_empty():
		return
	var r := Rect2(Vector2.ZERO, pinned_card.size)
	pinned_card.draw_style_box(H5.console_box(k), r)

	# Visible Close button: the Tier 3 kit's ST-3 command button (issue 3370 run 5) + X icon on its face.
	var hovered := str(hits[_hover_hit].act) if _hover_hit >= 0 and _hover_hit < hits.size() else ""
	var close_state := "pressed" if _pressed_act == "close" else ("hover" if hovered == "close" else "normal")
	pinned_card.draw_style_box(T3.cmd_box("cmd", close_state, k), close_rect)
	var close_tex := H5.icon_tex("close")
	if close_tex != null:
		var ic := px(16)
		var face_c := Vector2(close_rect.get_center().x, close_rect.position.y + (close_rect.size.y - px(2)) * 0.5)
		var ic_r := Rect2((face_c - Vector2(ic, ic) * 0.5).round(), Vector2(ic, ic))
		pinned_card.draw_texture_rect(close_tex, ic_r, false, EMBER if hovered == "close" else TEXT)

	# Issue 4030 R3: the one ship frame. Silhouette and section damage, the shield curve over it, then the shield and hull
	# bars, the section buttons and the crit badge.
	if _well_rect.has_area():
		pinned_card.draw_style_box(H5.recess_box(k), _well_rect)
		_draw_paper_doll()
	_draw_chips()
	for m: Dictionary in meters:
		if m.has("curve"):
			_paint_shield_curve(m.curve, float(m.now), float(m.after))
	for m: Dictionary in meters:
		_draw_stat_bar(m)
		if m.has("arrow"):
			_draw_arrow(m.arrow, T3.colour(&"text_quiet"))
	if crit_stem.size() >= 2:
		pinned_card.draw_polyline(crit_stem, Color(EMBER, 0.85), maxf(1.0, px(1)), false)
	if crit_badge.has_area():
		_draw_plate(crit_badge, EMBER)
	if regen_badge.has_area():
		_draw_plate(regen_badge, Color(regen_col(), 0.72))

	# Weapon trait icons beside the gun's name (issue 4030 R3: the icon stays, its words are the tip).
	for ti: Dictionary in trait_icons:
		var tex := _trait_tex(str(ti.kind))
		if tex != null:
			pinned_card.draw_texture_rect(tex, ti.r, false)

	for gi: Dictionary in gun_icons:
		pinned_card.draw_texture_rect(Icons.glyph(gi.id, true), gi.r, false, gi.col)

	# Issue 4030 R2: the block rules.
	for rule: Rect2 in rules:
		pinned_card.draw_rect(rule, Color(TEXT3, 0.45))

	# Subtle row hover cue on clickable weapon toggle rows.
	var row_under := _click_hit(_hover_hit)
	if row_under >= 0 and str(hits[row_under].act) == "toggle_weapon":
		pinned_card.draw_rect(Rect2(hits[row_under].r), Color(TEXT, 0.08), true)

	for it in items:
		if it.get("pill", false):
			continue
		pinned_card.draw_string(it.f, Vector2(float(it.x), float(it.y) + float(it.asc)), it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, _fpx(float(it.size)), it.col)


# The section buttons: the kit's command button when a click calls the shot there, a plain plate when it cannot.
func _draw_chips() -> void:
	var picked := str((pinned_data.get("called", {}) as Dictionary).get("sec", ""))
	var over := str(hits[_hover_hit].arg) if _hover_hit >= 0 and _hover_hit < hits.size() and str(hits[_hover_hit].act) == "called" else ""
	for zk: String in section_chips:
		var chip: Rect2 = section_chips[zk]
		if hits.any(func(h: Dictionary) -> bool: return str(h.act) == "called" and str(h.arg) == zk):
			var state := "active" if picked == zk else ("hover" if over == zk else "normal")
			pinned_card.draw_style_box(T3.cmd_box("cmd", state, k), chip)
		else:
			_draw_plate(Rect2(chip.position, chip.size - Vector2(0.0, px(2))), Color(TEXT3, 0.45))
		var pip: Dictionary = section_pips[zk]
		var track: Rect2 = pip.r
		pinned_card.draw_rect(track, Color(DMG, 0.6) if pip.lost else T3.colour(&"groove"))
		pinned_card.draw_rect(Rect2(track.position, Vector2(track.size.x * pip.fill, track.size.y)), H5.SEC_INTACT if pip.fill >= 0.999 else H5.SEC_DAMAGED)


# Issue 4457: a stat's bar in the deck's own recessed track. The fill is what the ship has now; with a volley shown, the part it
# is expected to take is hatched and a pin marks where it ends (the kit's Wave 2 forecast).
func _draw_stat_bar(m: Dictionary) -> void:
	var bar: Rect2 = m.bar
	var loses := Rect2(m.loss).has_area()
	pinned_card.draw_style_box(H5.shield_bar_track_box(), bar)
	var fill := H5.SEC_INTACT if float(m.now) >= 0.35 else DMG
	T3.draw_fill(pinned_card, Rect2(bar.position, Vector2(roundf(bar.size.x * float(m.after if loses else m.now)), bar.size.y)),
		GLACIER if m.key == "sh" else fill, 0.0)
	if loses:
		T3.draw_forecast(pinned_card, bar, float(m.now), float(m.after), m.meaning, k)


# Issue 4030 R3: the regen or crit badge's square dark plate with a one pixel edge in its meaning's colour (never a
# rounded pill button, rule 9.2).
func _draw_plate(r: Rect2, edge: Color) -> void:
	pinned_card.draw_rect(r, H5.WELL_BASE, true)
	pinned_card.draw_rect(r.grow(-0.5), edge, false, maxf(1.0, px(1)))


# Issue 4030 R3: the shield curve. A dim track for the empty pool, a solid Glacier line (and its soft edge) for what stays
# after the shown volley, and a dashed line for what the volley is expected to take.
func _paint_shield_curve(pts: PackedVector2Array, now: float, after: float) -> void:
	if pts.size() < 2:
		return
	pinned_card.draw_polyline(pts, Color(GLACIER, 0.22), maxf(1.0, px(2)), true)
	var keep := _curve_part(pts, 0.0, after if after >= 0.0 else now)
	if keep.size() >= 2:
		pinned_card.draw_polyline(keep, Color(GLACIER, 0.2), maxf(3.0, px(7)), true)
		pinned_card.draw_polyline(keep, GLACIER, maxf(1.5, px(2.5)), true)
	if after >= 0.0 and now > after:
		_dash_line(_curve_part(pts, after, now), Color(GLACIER, 0.8), maxf(1.5, px(2.5)), px(6), px(5))


static func _curve_part(pts: PackedVector2Array, from_f: float, to_f: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := pts.size() - 1
	var a := clampf(from_f, 0.0, 1.0) * n
	var b := clampf(to_f, 0.0, 1.0) * n
	if b - a <= 0.001:
		return out
	out.append(pts[int(a)].lerp(pts[mini(int(a) + 1, n)], a - floorf(a)))
	for i in range(int(a) + 1, int(ceilf(b))):
		out.append(pts[i])
	out.append(pts[int(b)].lerp(pts[mini(int(b) + 1, n)], b - floorf(b)))
	return out


func _dash_line(pts: PackedVector2Array, col: Color, width: float, on: float, off: float) -> void:
	var drawing := true
	var left := on
	for i in range(1, pts.size()):
		var a := pts[i - 1]
		var b := pts[i]
		var seg := a.distance_to(b)
		while seg > 0.001:
			var step := minf(seg, left)
			var c := a.move_toward(b, step)
			if drawing:
				pinned_card.draw_line(a, c, col, width, true)
			a = c
			seg -= step
			left -= step
			if left <= 0.001:
				drawing = not drawing
				left = on if drawing else off


static var _trait_cache := {}   # issue 4209: shipyard trait icon textures, cleared at quit via static_caches.gd


static func clear_static() -> void:
	_trait_cache.clear()


static func _trait_tex(kind: String) -> Texture2D:
	if _trait_cache.has(kind):
		return _trait_cache[kind]
	var path := "res://ui/theme/shipyard_art/ico_%s.png" % kind
	var tex: Texture2D = null
	if ResourceLoader.exists(path, "Texture2D"):
		tex = load(path)
	elif FileAccess.file_exists(path):
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img != null:
			tex = ImageTexture.create_from_image(img)
	_trait_cache[kind] = tex
	return tex


# A forecast arrow drawn as geometry (the HUD's Barlow faces have no arrow glyph): a shaft and a two-stroke head.
func _draw_arrow(c: Vector2, col: Color) -> void:
	var h := px(T3.MARK_SIZE) * 0.5
	var w := T3.wave_stroke(k)
	pinned_card.draw_line(c - Vector2(h * 0.8, 0.0), c + Vector2(h * 0.7, 0.0), col, w, true)
	pinned_card.draw_polyline(PackedVector2Array([c + Vector2(h * 0.2, -h * 0.5), c + Vector2(h * 0.75, 0.0),
		c + Vector2(h * 0.2, h * 0.5)]), col, w, true)


func _draw_paper_doll() -> void:
	var code := str(pinned_data.get("code", ""))
	var dlay := _compute_doll_layout(_doll_rect, code)
	var doll: Dictionary = dlay["doll"]
	if doll.is_empty():
		return
	var img_r: Rect2 = dlay["img_r"]

	# 1. Three hull zones clipped to the ship's top-down real silhouette (intact bone, damaged amber, broken breach hatch).
	var secs_arr: Array = pinned_data.get("sections", [])
	var zones: Dictionary = doll.get("zones", {})
	var broken: Dictionary = doll.get("broken", {})
	var keys := Sections.KEYS
	for i in 3:
		var zk: String = keys[i]
		var sinfo: Dictionary = secs_arr[i] if i < secs_arr.size() else {"fraction": 1.0, "lost": false}
		var lost := bool(sinfo.get("lost", false))
		var frac := clampf(float(sinfo.get("fraction", 1.0)), 0.0, 1.0)
		if lost:
			var btex: Texture2D = broken.get(zk)
			if btex != null:
				pinned_card.draw_texture_rect(btex, img_r, false)
		else:
			var ztex: Texture2D = zones.get(zk)
			if ztex != null:
				var col := H5.SEC_INTACT if frac >= 0.999 else H5.SEC_DAMAGED_BG.lerp(H5.SEC_DAMAGED, clampf(frac, 0.2, 1.0))
				pinned_card.draw_texture_rect(ztex, img_r, false, col)

	# 2. Hover reticle & active called-shot angular corner brackets tightly framing the hull section.
	var called: Dictionary = pinned_data.get("called", {})
	var picked := str(called.get("sec", ""))
	var ret := H5.theme_tex("reticle_called")
	if _hover_hit >= 0 and _hover_hit < hits.size() and str(hits[_hover_hit].act) == "called":
		var hsec := str(hits[_hover_hit].arg)
		if hsec != picked and ret != null and section_rects.has(hsec):
			var hr: Rect2 = section_rects[hsec]
			pinned_card.draw_texture_rect(ret, hr.grow(px(2)), false, Color(TEXT, 0.6))
	if picked != "" and ret != null and section_rects.has(picked):
		var sr: Rect2 = section_rects[picked]
		pinned_card.draw_texture_rect(ret, sr.grow(px(2)), false, EMBER)


var _weapon_hover := -1


func _set_weapon_hover(wi: int) -> void:
	if wi == _weapon_hover:
		return
	_weapon_hover = wi
	weapon_hover.emit(wi)


func _on_pinned_gui_input(ev: InputEvent) -> void:
	if not pinned_card.visible:
		return
	if ev is InputEventMouseMotion:
		var idx := _hit_at(ev.position)
		if idx != _hover_hit:
			_hover_hit = idx
			var h: Dictionary = hits[idx] if idx >= 0 else {}
			var under := _click_hit(idx)
			pinned_card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if under >= 0 and str(hits[under].act) != "" else Control.CURSOR_ARROW
			_set_weapon_hover(int(h.get("wrow", h.get("part", -1))))
			var tip_txt := str(h.get("tip", ""))
			hover_tip.emit(tip_txt, pinned_card.position + Rect2(h.get("r", Rect2())).position if tip_txt != "" else Vector2.ZERO)
			pinned_card.queue_redraw()
	elif ev is InputEventMouseButton:
		pinned_card.accept_event()
		if ev.button_index != MOUSE_BUTTON_LEFT:
			return
		var idx := _click_hit(_hit_at(ev.position))
		if ev.pressed:
			if idx >= 0:
				var h: Dictionary = hits[idx]
				var act := str(h.get("act", ""))
				_pressed_act = act
				pinned_card.queue_redraw()
				if act == "close":
					var closed_id := pinned_id
					unpin()
					close_requested.emit(closed_id)
				elif act == "called":
					called_selected.emit(str(h.get("arg", "")))
				elif act == "toggle_weapon":
					weapon_toggled.emit(int(h.get("arg", -1)))
		else:
			_pressed_act = ""
			pinned_card.queue_redraw()


func _hit_at(p: Vector2) -> int:
	for i in range(hits.size() - 1, -1, -1):
		if Rect2(hits[i].r).has_point(p):
			return i
	return -1


# Issue 4596: the hit a click answers to. A part of a gun's row has its own words on hover, and its click is the row's.
func _click_hit(i: int) -> int:
	if i < 0 or i >= hits.size():
		return -1
	if hits[i].has("part"):
		for row in i:
			if int(hits[row].get("wrow", -1)) == int(hits[i].part):
				return row
	return i


# The name's words: what kind of ship it is, then its faction's one line of advice.
func _header_tip() -> String:
	var cls := str(pinned_data.get("cls", ""))
	var def := _defense_words()
	var s := "This %s%s." % [cls if cls != "" else "ship", " has " + def if def != "" else " is " + str(pinned_data.get("name", ""))]
	var advice := str(pinned_data.get("trait", ""))
	return s + (" " + advice.trim_suffix(".") + "." if advice != "" else "")


func _section_tip(zk: String, sinfo: Dictionary, called: Dictionary, ok: bool) -> String:
	var nice := str(pinned_data.get("section_names", {}).get(zk, {"prow": "Prow", "mid": "Midship", "eng": "Engines"}.get(zk, zk.to_upper())))
	var lost := bool(sinfo.get("lost", false))
	if lost:
		var loss := str(sinfo.get("loss", ""))
		return "%s: already destroyed.%s" % [nice, (" " + _strip_bb(loss)) if loss != "" else ""]
	var hp_line := ""
	if sinfo.has("hp") and sinfo.has("max"):
		var hp := int(sinfo["hp"])
		var pool := int(sinfo.get("pool", hp))
		hp_line = ": %d of %d hull" % [hp, int(sinfo["max"])]
		if pool > hp + 1:
			hp_line += ", breaks after %d damage" % pool
	if called.is_empty() or not ok:
		return "%s%s." % [nice, hp_line]
	if called.get("sec") == zk:
		return "%s%s. Click %s again to aim at the whole hull." % [nice, hp_line, zk.to_upper()]
	return "%s%s. Click to aim hull hits here at -%d%% aim and +%d%% crit." % [nice, hp_line, int(called.get("aim", 0)), int(called.get("crit", 0))]


static var _bb_re: RegEx = null   # not GPU: compiled text pattern


static func _strip_bb(t: String) -> String:
	if _bb_re == null:
		_bb_re = RegEx.create_from_string("\\[[^\\]]*\\]")
	return _bb_re.sub(t, "", true).strip_edges()
