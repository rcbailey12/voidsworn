extends Control
## H6-B target info layer (R570, issue 3350):
## Stage 1: compact pointer-transparent hover readout beside any hovered ship (hull, shield, best hit %, click action).
## Stage 2: pinned full target card for one ship, built round its real top-down silhouette, with clickable PROW/MID/ENG
## called shots and a visible Close button.
## Issue 4630 (Ryan's eye, Dec 25: blank silhouette left, the same figures in boxes beside it, then a wide void): the ship is
## the card. One frame holds the silhouette with everything about it drawn on it, as on the deck's own Ship Card: the shield
## arc over the hull with "22/34 -> 15" at its crown, each section's name and HP on its own slice, and "87/206 -> 77" over the
## hull's forecast bar on the frame's bottom lip. No figure prints twice. A called section wears ember corner brackets and
## carries its own "+15% crit". Beside the frame stand the guns that bear and the volley's E3 pills, and the card is as wide as
## those need, never the slot.
## Issue 4269 (Ryan's Playtest 7 pick U2A): the pinned card has one seat, the free slot on the bottom baseline between the
## Ship Card and the Orders deck (dock_slot, from ledger.gd). It never floats over the board and draws no wire; the
## brackets on the ship carry the link. In a slot too narrow for the guns the Orders deck's weapon rows beside it carry each
## gun, and the column holds the pills alone (under the frame where even those have no room beside it).
## Issue 4596 (UI-BIBLE-LOCK-1, Refs 4366, RULEBOOK 9.20): every decision figure is an E3 pill from the kit: the shield, the
## hull, "34 damage", what that should do ("Likely destroys"), "18 return fire" and "2 in arc". A gun's row leads with its
## weapon icon. The rest is on hover, one or two plain sentences a part.
## Issue 3999 (Wave 2A, Option B): the shield arc and the hull bar carry the volley forecast (dashed or hatched loss, an
## endpoint and the post-volley figure). The outcome pill says a thing is certain only when the rules make it certain, and
## likely only when the odds are better than even (issue 4630). The return fire pill shows only when this ship's own guns reach
## where your ship will stand.
## Issue 4030 (Ryan Dec 15: "does the information give the user a meaningful ability to change their decision"; Dec 16: "stop
## over-explaining, let visuals carry the info"): only the guns that bear get a row (their idle mates' reasons are a tip), a
## trait is an icon by the gun's name, no line repeats the cutaway's tint and breach hatch, and armor, evasion and the
## called-shot cost are on hover (the hit chances and damage already count them). Every number comes from the battle's rules
## reads (battle.gd _target_info); the card only arranges them.
## Issue 4073 (Ryan's Playtest 4): while this ship is aimed in your plan, the Orders deck's filled ember button fires it (issue
## 4128 moved it off the card), and the frame's hover says a called shot is optional.
## Issue 4457: words are Barlow and figures Azeret Mono, inside one label too (_runs).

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
var _doll_rect := Rect2()         # issue 4030 R3: the hull's band inside the ship frame
var section_chips := {}          # issue 4630: "prow" | "mid" | "eng" -> the section's label on the hull, a click target, card local
var section_plates: Array[Rect2] = []   # the labels that stand on a plate, not on the hull itself
var section_lanes := false       # issue 4630: the hull is narrower than its labels, so they stand above and below its centre line
var crit_badge := Rect2()         # issue 4030 R3: the called shot's crit line, inside its section's label, card local
var call_bracket := Rect2()       # issue 4630: what the ember corner brackets close round, the called section and its label (down to the label, in lanes)
var trait_icons: Array[Dictionary] = []   # issue 4030 R3: {"r": Rect2, "kind": "shield_pierce" | "armor_pierce"}
var gun_icons: Array[Dictionary] = []     # issue 4596: {"r": Rect2, "id": a KEEL weapon glyph, "col"}, one a gun row
# Issue 4596: the kit pills on the card, in reading order: {"kind", "r": card local, "tone", "icon", "node"}. kind is sh, hull,
# los, best, volley, outcome, returns or arc.
var pills: Array[Dictionary] = []
var _pill_pool := {}   # spec -> its node, so a refresh that changes nothing builds nothing
var _pill_used := {}
var _theme_k := 0.0
var fire_rect := Rect2()          # issue 4073: the Fire button, card local (Rect2() when hidden)
var call_cue_rect := Rect2()      # issue 4073: where the frame's hover says a called shot is optional, while no section is called
var regen_badge := Rect2()        # issue 4129 (#020): terse hull-regen / Eclipse-reassembly badge in header
var tag_row := false              # issue 4302: that badge has its own row under the name
var wide := false                 # issue 4269: the guns have rows on this card, else the Orders deck beside it lists them
# Issue 3999: what _draw_pinned_card paints beyond text, kept for tests: the meters ({"key", "meaning", "pill" the whole
# meter's rect, "chip", "now", "after", "word"}, plus "arrow" with a volley, "curve" for the shield, and for the hull its "bar"
# and "loss", the part of it the volley takes) and the forecast.
var meters: Array[Dictionary] = []
var forecast := {}

const PAD := Vector2(12.0, 8.0)   # design px: the card's edge to what it holds
const HEAD_H := 32.0          # design px: the name and the Close button's row
const HEAD_GAP := 3.0
const FRAME_W := 300.0        # design px: the ship's frame, and the least it narrows to in a tight slot
const FRAME_MIN := 236.0
const CARD_H := Ledger.DOCK_SHIP_MAX_H   # design px: level with the Ship Card at its tallest; only a taller column goes past it
const FRAME_LOW := 112.0      # design px: the frame on a raised slot with no height to spare
const COL_GAP := 16.0         # design px: the frame to the guns and pills
const WIDE_MIN := 600.0       # design px: a narrower slot leaves the guns to the Orders deck's rows
const NOTE_W := 220.0         # design px: the planned burn, which has no longest form, may not widen its column past this
const CLOSE_SZ := 32.0
const TAG_ROW_H := 30.0       # design px: issue 4302, the regen tag's own row, when the name needs the whole head row
const ROW_H := 26.0           # design px: a weapon row
const PCT_GAP := 16.0         # design px: the longest gun row to its hit chance
const RULE_GAP := 10.0        # design px: the guns to the pills, a thin rule in the middle
const FIG := 20.0             # design px: a decision figure (post-volley, hit chance), the size of a pill's own
const PILL_GAP := 8.0         # design px: one pill to the next, across and down
const PILLS_A_ROW := 3        # the UI bible's most in one row, so a row reads at a glance
const OUTCOMES := {           # forecast_for's word -> the outcome pill, for the hull and for the shield
	"hull": {"DESTROYED": "Destroys", "EXPECTED": "Likely destroys", "POSSIBLE": "May destroy"},
	"sh": {"BREAKS": "Breaks shields", "EXPECTED": "Likely breaks shields", "POSSIBLE": "May break shields"}}
const ARC_TIPS := {"P": "to port", "S": "to starboard", "F": "forward", "A": "aft", "R": "aft"}
# Hover text is plain ASCII: what a table or a rules word may still carry, by code point.
const ASCII_FOR := {0xB7: ",", 0xD7: "x", 0x2212: "-", 0x2013: "-", 0x2014: "-", 0x2018: "'", 0x2019: "'", 0x201C: "\"", 0x201D: "\"", 0x2192: "->", 0x2026: "..."}
const PILL_PAD := 8.0         # design px: a badge's side room
const CELL_PAD := Vector2(4.0, 1.0)   # design px: a section label to the edge of its cell
const CELL_GAP := 4.0         # design px: one section label to the next
const CENTRE_CLEAR := 4.0     # design px: a label keeps this far off the middle of another section's slice, where a click aims
const LANE_GAP := 6.0         # design px: the labels above the hull's centre line to the one below it, at the least: the middles of the slices lie in it
const LANES_PAST := 1.5       # a row of labels this many times as long as the hull would hide it, so they leave its centre line
const CRIT_GAP := 2.0         # design px: the called section's HP line to its crit line
const ARC_CLEAR := 7.0        # design px: the shield arc to the hull, above it and past both ends
const ARC_MIN_W := 150.0      # design px: the arc over a stubby hull still has room for its fraction
const STAT_BAR_H := 7.0       # design px: the hull bar
const FIGURE_CHARS := "0123456789+-−%/."   # what a mixed label prints in the number face
const SHIELD_STEPS := 40      # points along the shield curve
const SURE_HIT := 100        # a hit chance that makes an outcome certain; the rules cap every hit at HIT_CAP 95 today, so in play BREAKS waits on a rules-certain hit
const HIT_CAP := 95.0        # the rules' cap, where a hit chance has no fraction to lose
const LIKELY := 0.5          # issue 4630: "Likely" needs better odds than this, never only an average that reaches 0
const CERTAIN := 0.999999    # all of a volley's odds, less what adding them up loses
const DAMAGE_SWING := 0.15   # the rules roll every hit this far either way of its average (rules.gd fireWeapon)
const ODDS_ROLLS := 8        # the damage rolls the odds are counted at
const ODDS_STEPS := 10       # the parts of a point the odds are counted in
const EVERY_HIT := 1000      # `shield_meets`: no mark lets a hit of yours past this shield
const NOT_KNOWN := -1        # `shield_meets`: nobody has asked the battle, so nothing about this volley is better than possible
const PLENTY := 1000000.0    # a shield no hit empties, to read what a hit takes from it
const REBUILDS := 0.35       # a ship of a fleet that gets up again does so this often (rules.gd killUnit, "reanimate")
# The marks that let hits of yours pass one ship's shield (rules.gd applyHit), each with the note that its first hit has landed:
# The Vesper Roll, Sun Through One Lens and One Voice. The first two hold until the round ends. Every other way past a shield is
# already in a gun's average (a piercing gun, a lance that is sure) or belongs to a single hit of a Command (_treePierce).
const SHIELD_MARKS := {"grandTarget": "grandFirstDone", "sunTarget": "sunFirstDone", "firstStopTarget": "firstStopDone"}
const INK_CONTRAST := 4.5    # RULEBOOK 9.4: dark ink stays on the hull only where its damage tint is this bright against it
# Issue 3999 (hybrid, from Arm B): the planned spot on screen (hud.wave_ghost_box), Rect2() when none. The hover readout
# keeps off it with the hovered ship's priority; when nothing clears everything at a large UI scale, a HUD panel gives way
# first. The docked card never moves for it.
var keep_spot := Rect2()
# Issue 4269: the pinned card's seat and the Orders deck (which the hover readout never covers), from hud.gd set_dock().
var dock_slot := Rect2()
var dock_raised := false     # a narrow window: the slot is above the Ship Card, and the card lines up with it
var dock_room := INF         # issue 4596: the height that raised slot has under the fleet list (ledger.gd dock_room)
var squeeze := 0             # too tall for that room: 1 the best hit chance steps aside, 2 the ship's frame gives up height too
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
		_hover_at = Vector2.INF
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
	if not pinned_data.has("shield_meets"):   # a HUD rebuilt at a new size hands back what this card already asked
		pinned_data = _asked(pinned_data)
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
	_hover_at = Vector2.INF
	_set_weapon_hover(-1)
	_pressed_act = ""
	items.clear()
	hits.clear()
	meters.clear()
	pills.clear()
	section_plates.clear()
	rules.clear()
	trait_icons.clear()
	gun_icons.clear()
	forecast = {}
	close_rect = Rect2()
	crit_badge = Rect2()
	call_bracket = Rect2()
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
		pinned_card.position = _dock_position(pinned_card.size)
		_sync_hover()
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
	_sync_hover()
	queue_redraw()


func place(blockers: Array, viewport_size: Vector2) -> void:
	_blockers = blockers
	var margin := px(10)
	var gap := px(14)
	var area := Rect2(Vector2(margin, margin), viewport_size - Vector2(margin * 2.0, margin * 2.0))
	var taken: Array = blockers.duplicate()
	if pinned_card != null and pinned_card.visible:
		var seat := _dock_position(pinned_card.size)
		if pinned_card.position != seat:
			pinned_card.position = seat
			_sync_hover()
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
func _add_runs(x: float, cy: float, s: String, col: Color, role: String, bg := H5.DECK_BASE) -> void:
	var base := roundf(cy - _text_h(f_num, 17.0) * 0.5) + f_num.get_ascent(_fpx(17.0))
	for run in _runs(s, f_num):
		var f: Font = run[1]
		var word: String = run[0].strip_edges()
		var lead := _width(run[0].trim_suffix(" "), f, 17.0) - _width(word, f, 17.0)
		_add_item(x + lead, base - f.get_ascent(_fpx(17.0)), word, f, 17.0, col, role, bg)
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


# The hull itself fills `band`: its image carries a clear margin, which would waste a third of the height on a long ship.
func _compute_doll_layout(band: Rect2, code: String) -> Dictionary:
	var doll := H5.paper_doll(code)
	var hf: Rect2 = doll.get("hull_frac", Rect2(0.05, 0.1, 0.9, 0.8))
	var aspect := maxf(0.5, float(doll.get("aspect", 3.0)))
	var w := maxf(1.0, minf(band.size.x / hf.size.x, band.size.y / hf.size.y * aspect))
	var img := Vector2(w, w / aspect)
	var hull := Rect2(band.get_center() - img * hf.size * 0.5, img * hf.size)
	return {"doll": doll, "img_r": Rect2(hull.position - img * hf.position, img), "hull_r": hull}


# Issue 3999: the pinned card's post-volley forecast, read from the card data alone (never a rules call, so opening or
# hovering the card cannot touch the battle). Where the shield pool and the hull end after the shown volley on average, and
# the honest word for each:
#   BREAKS / DESTROYED  it ends at 0 however the damage rolls, and every bearing gun is sure to hit (the rules cap most
#                       chances at 95%, so these are rare by design; they never guess);
#   EXPECTED            it ends at 0 in more than half of all volleys (issue 4630). The card says this only where the least
#                       the odds can be (_least_odds, _follow) is already past half, never for an average alone: one 40%
#                       shot of 20 averages 8, and still leaves a ship on 5 hull alive six times in ten;
#   POSSIBLE            it can end at 0, at even odds or worse: the best the volley can do to the shield (_can_break, _follow),
#                       or to the hull if every shot lands with a high damage roll;
#   ""                  no word.
# "must": a POSSIBLE end is certain once every shot hits, down to the lowest damage roll. "by_mid": the shield falls with the MID section.
# The shield's average is over the shield each volley leaves (_follow), so a chance to break it never rounds a full pool to 0.
# Empty when no gun bears. What a volley does is followed on `hits`, one entry a shot (volley_of). Without them, or while
# `shield_meets` is NOT_KNOWN, each row's sh_take and hl_take stand in (the gun's average shield drain and hull damage, battle.gd
# _target_info), and without those the card's exp_shields and exp_hull, on which no odds can be counted.
static func forecast_for(pd: Dictionary) -> Dictionary:
	if int(pd.get("bearing", 0)) <= 0:
		return {}
	var hp := maxf(0.0, float(pd.get("hp", 0)))
	var shp := maxf(0.0, float(pd.get("shp", 0)))
	var sh_max := maxf(0.0, float(pd.get("shMax", 0)))
	var sure := true
	var firing: Array[Dictionary] = []
	var every: Array[Dictionary] = []   # the same guns if all their shots hit
	var have_take := true
	var es := 0.0
	var eh := 0.0
	var sh_all := 0.0
	var hl_all := 0.0
	var meets := int(pd.get("shield_meets", NOT_KNOWN))
	var catches := -1.0   # what the side this volley meets can catch: a whole number, so its share of the pool is only known to half a point
	var sides: Array = pd.get("sh", [])
	var quad := int(pd.get("quad", -1))
	if quad >= 0 and quad < sides.size():
		catches = float(sides[quad])
	for wo: Dictionary in pd.get("weapon_odds", []):
		if not _gun_ready(wo):
			continue
		firing.append(wo)
		every.append({"hits": _shots_of(wo).map(func(shot: Dictionary) -> Dictionary: return shot.merged({"hit": ceilf(shot.hit)}, true))})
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
	if firing.is_empty() or not have_take:
		es = maxf(0.0, float(pd.get("exp_shields", 0)))
		eh = maxf(0.0, float(pd.get("exp_hull", 0)))
		sh_all = es
		hl_all = eh
		sure = sure and not firing.is_empty()
		firing.clear()
		every.clear()
	var out := {"sure": sure}
	if sh_max > 0.0:
		var spec := pd.merged({"share": maxf(0.0, catches - 0.5) / maxf(1.0, shp)})
		var left := maxf(0.0, shp - es)
		var can := shp > 0.0 and sh_all >= shp
		var falls := false   # the MID section may go
		if shp > 0.0 and meets != NOT_KNOWN and not firing.is_empty() and firing.all(func(wo: Dictionary) -> bool: return wo.has("hits")):
			var way := _follow(firing, spec)
			left = way.left
			can = _can_break(firing, shp, float(spec.share), meets)
			falls = way.mid > 0.0
		var broken := _break_odds(firing, shp, float(spec.share), meets) if can else 0.0
		var odds := maxf(broken, _follow(firing, spec, true).mid) if falls else broken
		var word := ""
		if can or falls:
			word = "BREAKS" if sure and odds >= CERTAIN else ("EXPECTED" if odds > LIKELY else "POSSIBLE")
		out["sh"] = {"now": shp, "max": sh_max, "after": roundf(left), "take": shp - left, "word": word,
			"must": word == "POSSIBLE" and ((falls and _follow(every, spec, true).mid >= CERTAIN) or (can and _break_odds(every, shp, float(spec.share), meets) >= CERTAIN)),
			"by_mid": falls and (broken <= LIKELY if word == "EXPECTED" else not can)}
	var plating := float(pd.get("plating", 0.0))   # hull damage meets this before the hull
	eh = maxf(0.0, eh - plating)
	var h_word := ""
	var h_must := false
	if hp > 0.0 and hl_all * (1.0 + DAMAGE_SWING) >= hp + plating:
		var stays := 1.0 - float(pd.get("rebuilds", 0.0))
		var odds := _kill_odds(firing, hp + plating, shp if es > 0.0 else 0.0) * stays if meets != NOT_KNOWN else 0.0
		h_word = "DESTROYED" if sure and odds >= CERTAIN else ("EXPECTED" if odds > LIKELY else "POSSIBLE")
		h_must = meets != NOT_KNOWN and h_word == "POSSIBLE" and _kill_odds(every, hp + plating, shp if es > 0.0 else 0.0) * stays >= CERTAIN
	out["hull"] = {"now": hp, "max": maxf(1.0, float(pd.get("maxHp", 1))), "after": maxf(0.0, roundf(hp - eh)), "take": eh, "word": h_word, "must": h_must, "by_mid": false}
	return out


# Issue 4630, review round 3: how many more hits of yours the shield of ship `id` meets this round, from the rules' battle state:
# EVERY_HIT, 1 on a marked ship no hit has reached yet, and 0 after that. A marked shield stops only the first hit.
static func meets_left(battle: Variant, id: String) -> int:
	var marks: Variant = battle.get("tr") if battle is Dictionary else null
	var left := EVERY_HIT
	if marks is Dictionary:
		for mark: String in SHIELD_MARKS:
			if str(marks.get(mark)) == id:
				left = mini(left, 0 if HudModel._jt(marks.get(SHIELD_MARKS[mark])) else 1)
	return left


# The card's data with volley_of's answers for the pinned ship, asked of the battle this card hangs in. A card with no battle over it
# (a test, a picture) has nothing to ask. While a worker owns the rules nothing is read, and the battle refreshes the card when
# the worker is done.
func _asked(pd: Dictionary) -> Dictionary:
	var battle := get_parent()
	while battle != null and not battle.has_method("_r_owner"):
		battle = battle.get_parent()
	if battle == null or battle.get("api") == null:
		return pd.merged({"shield_meets": EVERY_HIT})
	if str(battle.call("_r_owner")) != "":
		return pd.merged({"shield_meets": NOT_KNOWN})
	var rules: Object = battle.call("_R")
	var ship: Variant = battle.api.unit(str(battle.get("sel")))
	var foe: Variant = battle.api.unit(pinned_id)
	var firing: Array = pd.get("weapon_odds", []).filter(_gun_ready)
	if rules == null or ship == null or foe == null or firing.is_empty():
		return pd.merged({"shield_meets": EVERY_HIT})
	var move: Variant = battle.call("_shot_state", pinned_id)
	var prior: Dictionary = battle.call("_prior_guns", str(ship["id"]), pinned_id, int(firing[0].i))
	var called := str(battle.call("_aim_sec", pinned_id))
	return volley_of(pd, rules, ship if move == null else rules.stateView(ship, move), foe, called if called != "" else null, prior.guns, prior.fold_spent)


# Issue 4630, review round 4: this volley as the rules will fire it, gun by gun and hit by hit. The rules' preview gives every gun the
# ship as it stands now. In the fight the first gun, or its first hit, spends some bonuses for good (_spend_gun, _spend_hit),
# and a marked shield stops only the first hit. So each shot is read alone, off copies that have already spent what the shots
# before it spend, and the volley is then followed through the shield and the section it strikes (_follow).
#   `ship`   the shooter's rules unit, where it will stand; `foe` the target's
#   `called`, `prior` and `fold_spent`   as rules.gd previewVolley takes them
# Writes `hits`, `loose` and `stopped_by` to each firing row, its new averages and words, and to the card what
# forecast_for follows: `shield_meets`, `share` (the part of the shield this side catches), the sections this volley can destroy
# (_in_reach), `plating` and `rebuilds`.
static func volley_of(pd: Dictionary, R: Object, ship: Dictionary, foe: Dictionary, called: Variant = null, prior: Array = [], fold_spent := false) -> Dictionary:
	var out := pd.duplicate()
	var rows: Array = pd.get("weapon_odds", []).map(func(wo: Dictionary) -> Dictionary: return wo.duplicate())
	var firing: Array[Dictionary] = []
	firing.assign(rows.filter(_gun_ready))
	var cov: Array = foe["cov"] if R.jt(foe.get("cov")) else R.shieldCov(foe["fac"], foe["cls"])
	var quad: int = R.shieldQuad(foe, ship)
	var meets := meets_left(R.B, str(foe["id"]))
	if called != null and not R.calledOk(foe, called):
		called = null
	_read_guns(R, ship, foe, firing, called, prior, fold_spent, "hits")
	for row in firing:
		row["stopped_by"] = _stopped_by(R, ship["weapons"][int(row.i)], foe)
		if meets == 0 and float(pd.get("shp", 0)) > 0.0:
			row.merge({"sh_mark": T3.MARK_FULL, "sh_tip": "your Command sends it past the shield"}, true)
		elif meets == 1 and float(pd.get("shp", 0)) > 0.0 and row.hits[0].drain > 0.0:   # a gun that passes shields anyway keeps its own words
			row.merge({"sh_mark": T3.MARK_PART, "sh_tip": "the shield stops only your first hit this round"}, true)
	out.merge({"weapon_odds": rows, "shield_meets": meets, "share": minf(float(R.TB.SHIELD_COV_MAX), float(cov[quad])),
		"plating": float(R.z0(foe.get("overfeedHp"))) + float(R.z0(foe.get("tempHp")))}, true)
	out.merge(_in_reach(firing, foe, "" if called == null else str(called), str(R.SEC_OF_QUAD[quad]), out.plating), true)
	if called != null and firing.size() > 1 and float(out.mid_hp if called == "mid" else out.called_hp) < INF:
		_read_guns(R, ship, foe, firing, null, prior, fold_spent, "loose")
	# The rules' preview rounds the shield to whole points after every hit. Where that is all that sets the two apart, its own
	# figures stay, so this card and the Orders deck agree.
	var takes: Array = _follow(firing, out, false, true).takes
	if range(firing.size()).any(func(n: int) -> bool: return not takes[n].is_equal_approx(Vector2(float(firing[n].get("sh_take", -9.0)), float(firing[n].get("hl_take", -9.0))))):
		takes = _follow(firing, out).takes
		for n in firing.size():
			firing[n].merge({"sh_take": takes[n].x, "hl_take": takes[n].y}, true)
	for row in firing:
		row["dmg"] = roundi(row.sh_take + row.hl_take)
	out["exp_shields"] = roundi(firing.reduce(func(sum: float, row: Dictionary) -> float: return sum + row.sh_take, 0.0))
	out["exp_hull"] = roundi(firing.reduce(func(sum: float, row: Dictionary) -> float: return sum + row.hl_take, 0.0))
	if R.jt(foe.get("reanimate")) and not R.jt(foe.get("reanimated")) and not R.jt(foe.get("pyre")) and not (foe.get("fac") == "eclipse" and R.jt(foe["t"].get("reanimate"))):
		out["rebuilds"] = REBUILDS
	return out


# Every shot of these guns, read in firing order, into `key` of each row. "loose" is the volley with nothing called: how the later
# guns fire once an earlier one has destroyed the called section (rules.gd fireWeapon drops the call).
static func _read_guns(R: Object, ship: Dictionary, foe: Dictionary, firing: Array[Dictionary], called: Variant, prior: Array, fold_spent: bool, key: String) -> void:
	var u := ship.duplicate()
	var t := foe.duplicate()
	var fired := prior.duplicate()
	for i in prior:
		_spend_hit(u, t if fold_spent else {})
		_spend_gun(R, u, u["weapons"][i])
	for row in firing:
		var gun: Dictionary = u["weapons"][int(row.i)]
		var hits := [_read_hit(R, u, int(row.i), t, called, fired, fold_spent)]
		_spend_hit(u, t)
		if int(gun["shots"]) > 1:
			var later := _read_hit(R, u, int(row.i), t, called, fired, fold_spent)
			for _shot in range(1, int(gun["shots"])):
				hits.append(later)
		row[key] = hits
		if key == "hits":
			var read: Dictionary = hits[0].read
			if int(read.hit) != int(row.hit):
				row.merge({"hit": int(read.hit), "why": R.hitWhyText(u, gun, foe, float(int(read.hit)))}, true)
			row.merge({"dmg_mult": roundi(read.dmgMult), "equation": HudModel.damage_equation(read)}, true)
		_spend_gun(R, u, gun)
		fired.append(int(row.i))
		fold_spent = true


# What can stop this shot after its hit roll, which leaves it out: a ship with flak in reach shoots rockets down (rules.gd
# rocketDefense) and a wing on Screen takes a torpedo (screenTorps). "" when nothing can.
static func _stopped_by(R: Object, gun: Dictionary, foe: Dictionary) -> String:
	var torp := str(gun.get("k", "")) == "torp"
	if (torp and R.riderOn("malek")) or R.jt(foe.get("isSq")):
		return ""
	var by := ""
	for near: Dictionary in R.alive(foe["side"]):
		if R.jt(near.get("isSq")):
			if torp and R.wingStance(near) == "screen" and R.hdist(near, foe) <= R.TB.WING_SCREEN_R:
				by = "screening wings"
		elif R.jt(gun.get("rockets")) and float(R.z0(near.get("intercepts"))) > 0.0 and (near.get("m3PdOff") == null or near["m3PdOff"] != R.B["round"]):
			var flak: Array = near["weapons"].filter(func(w: Dictionary) -> bool: return w["k"] == "flak" and not float(R.z0(w.get("off"))) > 0.0)
			if not flak.is_empty() and R.hdist(near, foe) <= flak[0]["r"]:
				return "point defense"
	return by


# The sections this volley can destroy that change the rest of it: the called one, since the call ends with it, and MID, which
# holds the shield generator (rules.gd damageSection). With nothing called, a hit damages the section it faces (`face_sec`).
# `called_hp` and `mid_hp` are the hull damage that takes, INF when this volley cannot do it.
static func _in_reach(firing: Array[Dictionary], foe: Dictionary, called: String, faces: String, plating: float) -> Dictionary:
	var most := 0.0
	for row in firing:
		for shot: Dictionary in row.hits:
			most += ceilf(shot.hit) * roundf(shot.hull * (1.0 + DAMAGE_SWING) * (shot.crit.y if shot.crit.x > 0.0 else 1.0))
	var left := func(sec: String) -> float:
		var part: Variant = foe["sec"].get(sec) if foe.get("sec") is Dictionary else null
		if not part is Dictionary or HudModel._jt(part.get("broken")) or HudModel._jt(part.get("treeLock")) or float(part["hp"]) <= 0.0 or float(part["hp"]) > most:
			return INF
		return float(part["hp"])
	return {"called_sec": called, "face_sec": faces, "called_hp": left.call(called) + plating if called != "mid" else INF,
		"mid_hp": left.call("mid") + (plating if called in ["", "mid"] else 0.0) if "mid" in [called, faces] else INF}


# What the first hit of a volley spends (rules.gd _landVolley_raw): The First Cut and Iteration Fire, Teeth at the Throat on a rear
# hit, and the target nobody has hit yet. A shot that misses keeps them for the next one, so this is the least the later shots do.
static func _spend_hit(ship: Dictionary, foe: Dictionary) -> void:
	ship.merge({"treeSmile": 0, "treeIterFire": 0, "treeTeethUsed": 1}, true)
	foe["treeHitBattle"] = 1


# What a gun spends when it has fired (rules.gd fireWeapon, torpSalvoOf, _landVolley_raw): a charged Bleed-Off Capacitor, the aim of
# Scent in the Dark, Knives in the Dark, the first shot of Red to the Throat (every shot at Mastery III), and a carried salvo.
static func _spend_gun(R: Object, ship: Dictionary, gun: Dictionary) -> void:
	for spent in ["spillReady", "treeScent", "treeHuntRearNext"]:
		ship.erase(spent)
	if not R.capM3("throatRed"):
		ship["treeRedFirst"] = 0
	if str(gun.get("k", "")) == "torp":
		ship["treeTorpCarry"] = 0


# One shot of gun `i`, alone: its chance to hit, and on an average roll the hull damage past the shield, the most it drains from a
# shield, and the hull damage each point it drains there saves.
static func _read_hit(R: Object, ship: Dictionary, i: int, foe: Dictionary, called: Variant, fired: Array, fold_spent: bool) -> Dictionary:
	var one := ship.duplicate()
	one["weapons"] = ship["weapons"].duplicate()
	one["weapons"][i] = (ship["weapons"][i] as Dictionary).merged({"shots": 1}, true)
	var bare: Dictionary = R.previewVolley(one, [i], foe.merged({"shp": 0.0}, true), called, fired, fold_spent)[i]
	var hit := float(bare.hit) / 100.0
	if hit <= 0.0:
		return {"hit": 0.0, "hull": 0.0, "drain": 0.0, "saves": 0.0, "crit": Vector2(0.0, 1.0), "read": bare}
	var kept: Dictionary = R.previewVolley(one, [i], foe.merged({"shp": PLENTY}, true), called, fired, fold_spent)[i]
	return {"hit": hit, "hull": bare.hull / hit, "drain": kept.shield / hit, "saves": (bare.hull - kept.hull) / kept.shield if kept.shield > 0.0 else 0.0,
		"crit": _critical(R, ship, ship["weapons"][i], bare.rear, called != null), "read": bare}


# The chance that a hit on the hull is a critical, and how much more it does (rules.gd applyHit). No average on this card counts one
# in, as the rules' preview does not. A section breaks on the whole blow, so _follow does count them there.
static func _critical(R: Object, ship: Dictionary, gun: Dictionary, rear: bool, called: bool) -> Vector2:
	var fx: Dictionary = R.ownerFx(ship)
	var odds := float(R.z0(gun.get("crit"))) + float(R.z0(ship.get("crit"))) + float(R.riderCrit(ship))
	odds += (15.0 if rear else 0.0) + (float(R.calledCrit()) if called else 0.0)
	odds += float(R.z0(fx.get("momCrit"))) if float(R.z0(ship.get("hexMoved"))) >= 3.0 else 0.0
	odds += 10.0 if R.capM3("outShadow") and (R.cmdActive("player", "hunt") or R.jt(ship.get("treeHuntCarry"))) else 0.0
	if R.capM3("darkKnives") and R.darkKnivesReady(ship, rear):
		odds = 100.0
	return Vector2(clampf(odds / 100.0, 0.0, 1.0), 1.5 + float(R.z0(fx.get("critMul"))))


# Issue 4630, review round 5: this volley followed hit by hit, as rules.gd applyHit spends it. A hit drains its own damage, or what
# the side it meets still catches (the rules round that share of the pool to whole points) if that is less, and a pool left
# under 1 point is empty. All its hull damage also goes to one section, and the MID section takes the shield generator with it:
# the pool is empty, and the later hits meet no shield.
#   `pd`     what volley_of writes to the card
#   `least`  the least the volley can do: no shot that can be stopped, no critical, and the shield drained at the lowest roll
#   `whole`  the shield rounded after every hit, as the rules' preview has it and the fight does not
# Returns "takes" (the average shield drain and hull damage of each gun, as Vector2), "left" (the average shield left) and "mid"
# (the chance that the MID section goes).
static func _follow(guns: Array[Dictionary], pd: Dictionary, least := false, whole := false) -> Dictionary:
	var share := float(pd.get("share", 0.0))
	var meets := int(pd.get("shield_meets", EVERY_HIT))
	var called := str(pd.get("called_sec", ""))
	var faces := str(pd.get("face_sec", ""))
	# [the shield left, how many hits it still meets, hull left in the called section, and in MID] -> its chance
	var ways := {Vector4(float(pd.get("shp", 0)), meets, float(pd.get("called_hp", INF)), float(pd.get("mid_hp", INF))): 1.0}
	var takes := []
	for wo in guns:
		var take := Vector2.ZERO
		var fired := {}
		for loose: bool in [false, true]:
			var going := {}
			for at: Vector4 in ways:
				if (called != "" and (at.w if called == "mid" else at.z) <= 0.0) == loose:
					going[at] = ways[at]
			if going.is_empty():
				continue
			var struck := faces if called == "" or loose else called
			for shot: Dictionary in (wo.get("loose", wo.hits) if loose else wo.hits):
				var lands: float = 0.0 if least and _can_be_stopped(wo) else shot.hit
				var blows := {}   # what the shield catches -> the hull damage a hit may still do
				var next := {}
				for at: Vector4 in going:
					var p: float = going[at]
					if lands < 1.0:
						next[at] = float(next.get(at, 0.0)) + p * (1.0 - lands)
					if lands <= 0.0:
						continue
					p *= lands
					var catches := roundf(at.x * share) if at.y > 0.0 else 0.0
					var took := minf(shot.drain * (1.0 - DAMAGE_SWING if least else 1.0), catches)
					take += Vector2(took, shot.hull - took * shot.saves) * p
					var to := Vector4(at.x - took if at.x - took >= 1.0 else 0.0, at.y if meets == EVERY_HIT else 0.0, at.z, at.w)
					if whole:
						to.x = roundf(to.x)
					var part := at.w if struck == "mid" else (at.z if struck == called else INF)
					if part <= 0.0 or part == INF:
						next[to] = float(next.get(to, 0.0)) + p
						continue
					if not blows.has(catches):
						blows[catches] = _blows(shot, catches, not least)
					for blow: float in blows[catches]:
						var after := to
						if struck == "mid":
							after.w = maxf(0.0, part - blow)
							after.x = to.x if after.w > 0.0 else 0.0
						else:
							after.z = maxf(0.0, part - blow)
						next[after] = float(next.get(after, 0.0)) + p * blows[catches][blow]
				going = next
			for at: Vector4 in going:
				fired[at] = float(fired.get(at, 0.0)) + going[at]
		ways = fired
		takes.append(take)
	var left := 0.0
	var mid := 0.0
	for at: Vector4 in ways:
		left += at.x * ways[at]
		mid += ways[at] if at.w <= 0.0 else 0.0
	return {"takes": takes, "left": left, "mid": mid}


# The hull damage of one hit behind a shield that catches `catches`, in the rules' whole points, each with its chance: the damage
# rolls evenly across its swing, and a critical does more.
static func _blows(shot: Dictionary, catches: float, critical: bool) -> Dictionary:
	var past := func(roll: float) -> float: return shot.hull * roll - minf(shot.drain * roll, catches) * shot.saves
	var out := {}
	var crit: Vector2 = shot.get("crit", Vector2.ZERO) if critical else Vector2.ZERO
	for kind: Vector2 in [Vector2(1.0 - crit.x, 1.0), crit]:
		if kind.x <= 0.0:
			continue
		var low: float = past.call(1.0 - DAMAGE_SWING) * kind.y
		var high: float = past.call(1.0 + DAMAGE_SWING) * kind.y
		for blow in range(roundi(low), roundi(high) + 1):
			var part := 1.0 if high - low < 0.0001 else (_roll_for(shot, catches, (blow + 0.5) / kind.y) - _roll_for(shot, catches, (blow - 0.5) / kind.y)) / (DAMAGE_SWING * 2.0)
			if part > 0.0:
				out[float(blow)] = float(out.get(float(blow), 0.0)) + part * kind.x
	return out


# The damage roll at which a hit does `hull` past a shield that catches `catches`, kept inside the swing.
static func _roll_for(shot: Dictionary, catches: float, hull: float) -> float:
	var free: float = shot.hull - shot.drain * shot.saves   # while the shield can take all it stops
	var roll := hull / free if free > 0.0 else INF
	if shot.drain > 0.0 and shot.drain * roll > catches:
		roll = (hull + catches * shot.saves) / shot.hull
	return clampf(roll, 1.0 - DAMAGE_SWING, 1.0 + DAMAGE_SWING)


# Point defense or a wing may stop this shot after it is sure to hit. A torpedo on a card that has not asked the battle may be stopped too.
static func _can_be_stopped(wo: Dictionary) -> bool:
	return str(wo.get("kind", "")) == "torp" or str(wo.get("stopped_by", "")) != ""


# Whether any run of hits and misses, at any damage roll, empties a shield of `pool`. The pools a volley can leave are spans: a hit
# takes what the side catches if that is less than its lowest roll, or anywhere up to its highest.
static func _can_break(guns: Array[Dictionary], pool: float, share: float, meets: int) -> bool:
	if pool <= 0.0 or meets < 1 or share <= 0.0:
		return false
	var spans: Array[Vector2] = [Vector2(pool, pool)]
	for wo in guns:
		for shot: Dictionary in _shots_of(wo):
			if shot.hit <= 0.0:
				continue
			var next: Array[Vector2] = []
			if shot.hit < 1.0:
				next.append_array(spans)
			for span in spans:
				for catches in range(roundi(span.x * share), roundi(span.y * share) + 1):
					var low := maxf(span.x, (catches - 0.5) / share)
					var high := minf(span.y, (catches + 0.5) / share - 0.0001)   # a pool right there is rounded up
					low -= minf(shot.drain * (1.0 + DAMAGE_SWING), catches)
					if low < 1.0:
						return true
					if meets != 1:   # a marked shield meets no other hit
						next.append(Vector2(low, high - minf(shot.drain * (1.0 - DAMAGE_SWING), catches)))
			next.sort()
			spans.clear()
			for span in next:
				if not spans.is_empty() and span.x <= spans[-1].y:
					spans[-1].y = maxf(spans[-1].y, span.y)
				else:
					spans.append(span)
	return false


# Issue 4630: the least chance that this volley breaks a shield of `pool`. A hit drains its own damage, or what the side it meets
# still catches (`share` of the pool left) if that is less, so every hit depends on the ones before it. `meets`: how many of the
# hits the shield meets (meets_left). A hit that passes it takes nothing from it, and still counts as the first one.
static func _break_odds(guns: Array[Dictionary], pool: float, share: float, meets: int) -> float:
	if meets < 1 or share <= 0.0:
		return 0.0
	var shots := []
	for wo in guns:
		_add_shots(shots, wo, func(shot: Dictionary, roll: float) -> int: return floori(shot.drain * roll * ODDS_STEPS))
	return _least_odds(shots, ceili(pool * ODDS_STEPS), ODDS_STEPS, share, meets == 1)


# Issue 4630: the least chance that this volley takes `hull`. The rules round every hit's hull damage, so six hits of 1.3 can
# do 6 and never 7. Behind a shield of `shield` no hit is known to land whole: together they may lose all that shield can save
# on top, and half a point each to rounding. A critical only adds.
static func _kill_odds(guns: Array[Dictionary], hull: float, shield: float) -> float:
	var shots := []
	var saves := 0.0
	for wo in guns:
		for shot: Dictionary in _shots_of(wo):
			saves = maxf(saves, shot.saves)
	var held := shield * saves
	var steps := ODDS_STEPS if held > 0.0 else 1
	for wo in guns:
		_add_shots(shots, wo, func(shot: Dictionary, roll: float) -> int: return floori((shot.hull * roll - 0.5) * steps) if held > 0.0 else floori(shot.hull * roll + 0.5))
	return _least_odds(shots, ceili((hull + held) * steps), 1, INF)


# The shots of a gun, as volley_of read them. A card that asked no battle has only the gun's averages over every shot, hit or miss,
# and a hit chance that has lost its fraction: the true one may be up to a point higher and the hit that much weaker. A gun the
# shield stops whole drains all of its damage.
static func _shots_of(wo: Dictionary) -> Array:
	if wo.has("hits"):
		return wo.hits
	var hit := clampf(float(wo.get("hit", 0)), 0.0, 100.0)
	var part := 100.0 / (maxi(1, int(wo.get("shots", 1))) * (hit if hit >= HIT_CAP else hit + 1.0))
	var drain := maxf(0.0, float(wo.get("sh_take", 0.0))) * part
	if drain > 0.0 and str(wo.get("sh_mark", "")) == "stop":
		drain = maxf(drain, float(wo.get("dmg_mult", 0)) - 0.5)
	var shots := []
	for _shot in maxi(1, int(wo.get("shots", 1))):
		shots.append({"hit": hit / 100.0, "hull": maxf(0.0, float(wo.get("hl_take", 0.0))) * part, "drain": drain, "saves": 1.0})
	return shots


# Every shot of a gun as [the least chance it lands, what a hit takes at each damage roll]. A torpedo is not known to land at all:
# point defense and wings can stop it, and its hit chance leaves that out. A hit that takes nothing stays in the order.
static func _add_shots(shots: Array, wo: Dictionary, takes_at: Callable) -> void:
	for shot: Dictionary in _shots_of(wo):
		var takes := PackedInt32Array()
		for r in ODDS_ROLLS:   # the bottom of each share of the swing
			takes.append(maxi(0, takes_at.call(shot, 1.0 - DAMAGE_SWING + DAMAGE_SWING * 2.0 * r / ODDS_ROLLS)))
		shots.append([0.0 if _can_be_stopped(wo) else float(shot.hit), takes])


# The least chance that these shots, in this order, bring a meter of `left` steps under `empty`. `share` is the part of the
# meter one hit can reach, in whole points as the rules round it (INF: all of it). Read from the last shot back: odds[i] is the
# chance with i steps left. Everything unknown is rounded the wrong way for the volley, and a fuller meter never reads better
# odds than an emptier one, so a hit that takes more than its shot says can only do better. `once`: the first hit to land is the
# only one that takes anything, so it must empty the meter alone. A hit that would waste it is taken to land.
static func _least_odds(shots: Array, left: int, empty: int, share: float, once := false) -> float:
	var odds := PackedFloat64Array()
	odds.resize(maxi(left + 1, empty))
	odds.fill(0.0)
	for i in empty:
		odds[i] = 1.0
	var spent := odds
	for s in range(shots.size() - 1, -1, -1):
		var p: float = shots[s][0]
		var takes: PackedInt32Array = shots[s][1]
		if not once and (p <= 0.0 or takes[-1] <= 0):
			continue
		var next := odds.duplicate()
		for i in range(empty, left + 1):
			var most := i if share == INF else mini(i, roundi(share * i / ODDS_STEPS) * ODDS_STEPS)
			var landed := 0.0
			for take in takes:
				landed += (spent if once else odds)[i - mini(take, most)]
			landed /= takes.size()
			next[i] = minf(next[i - 1], minf(landed, lerpf(odds[i], landed, p)))
		odds = next
	return odds[left]


# Issue 4596: one figure in the ship's frame, the kit's shield or hull chip, `align` of its width left of `at`. With a volley shown the forecast
# arrow and the post-volley figure stand beside it. A group wider than `room` drops the maximum, which the tip keeps (issue
# 4269). Returns the group's rect: its words go to items, its meter (the arc, the bar, the arrow, tests) to meters.
func _layout_figure(key: String, at: Vector2, align: float, room: float) -> Rect2:
	var is_sh := key == "sh"
	var now := float(pinned_data.get("shp" if is_sh else "hp", 0))
	var top := maxf(1.0, float(pinned_data.get("shMax" if is_sh else "maxHp", 1)))
	var now_t: String = "%d" % int(now) if is_sh else Campaign.hull_text(now)
	var top_t: String = "%d" % int(top) if is_sh else Campaign.hull_text(top)
	var icon := "shield" if is_sh else "hull"
	var tone := &"shield" if is_sh else &"neutral"
	var fk: Dictionary = forecast.get(key, {})
	var post := ("%d" % int(fk.after)) if float(fk.get("now", 0.0)) > 0.0 else ""   # a shield already down has nothing to lose
	var gap := px(6)
	var arrow_w := px(T3.MARK_SIZE)
	var tail := gap + arrow_w + gap + ceilf(_width(post, f_num, FIG)) if post != "" else 0.0
	var chip := _pill(key, icon, "%s/%s" % [now_t, top_t], "", tone)   # issue 4054 B1
	if chip.size.x + tail > room:
		chip = _pill(key, icon, now_t, "", tone)
	if chip.size.x + tail > room:   # four figures beside a shield in the lowest frame: the bar and the hover keep what is left
		post = ""
		tail = 0.0
	var group := Rect2(roundf(at.x - (chip.size.x + tail) * align), roundf(at.y), chip.size.x + tail, chip.size.y)
	var chip_r := _place_pill(chip, group.position, "figure", "label")
	var m := {"key": key, "meaning": &"shield" if is_sh else &"danger", "pill": group, "chip": chip_r, "bar": Rect2(), "loss": Rect2(),
		"now": clampf(now / top, 0.0, 1.0), "after": -1.0, "word": str(fk.get("word", ""))}
	if fk.get("now", 0.0) > 0.0:
		m.after = clampf(float(fk.after) / top, 0.0, 1.0)
	if post != "":
		m["arrow"] = Vector2(roundf(chip_r.end.x + gap + arrow_w * 0.5), roundf(chip_r.get_center().y))
		var post_col := GLACIER if is_sh else (DMG if float(fk.after) <= 0.0 else TEXT)
		_add_item(chip_r.end.x + gap + arrow_w + gap, chip_r.position.y + roundf((chip_r.size.y - _text_h(f_num, FIG)) * 0.5), post, f_num, FIG, post_col, "post", H5.WELL_BASE)
	meters.append(m)
	return group


# The hovers of one figure: the volley's words over its whole meter, and what the ship has now over its chip.
func _meter_hits(m: Dictionary, whole: Array[Rect2]) -> void:
	var state := _meter_tip(m.key, float(pinned_data.get("shp" if m.key == "sh" else "hp", 0)), float(pinned_data.get("shMax" if m.key == "sh" else "maxHp", 1)))
	for r in whole:
		hits.append({"r": r, "act": "", "arg": null, "tip": _forecast_tip(m.key, forecast[m.key]) if m.after >= 0.0 else state})
	hits.append({"r": m.chip, "act": "", "arg": null, "tip": state})


# The room a whole forecast pin needs above and below its bar, ink halo and all.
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
	if not hull and int(pinned_data.get("shield_meets", EVERY_HIT)) == 0 and str(fk.word) == "":
		return "Your Command sends every hit past this shield until the round ends."
	var ends := "destroy the ship" if hull else "break the shield"
	if str(fk.word) == "POSSIBLE" and float(fk.after) <= 0.0:
		return "This volley can %s, but misses or low damage can save it." % ends
	var before := _before_stopped()
	var leaves := "%s average volley leaves %d %s" % [_sentence(before.trim_prefix(" ")).trim_suffix(".") + ", an" if before != "" else "An", int(fk.after), "hull" if hull else "shield"]
	match str(fk.word):
		"BREAKS": return "This volley breaks the shield. Every gun is sure to hit."
		"DESTROYED": return "This volley destroys the ship. Every gun is sure to hit."
		"EXPECTED": return "Most volleys %s. Misses or low damage can save it." % ("destroy the MID section, and the shield goes down with it" if fk.by_mid else ends)
		"POSSIBLE":
			if fk.must:
				return "%s. %s if every shot hits." % [leaves, "The ship is destroyed" if hull else "The shield breaks"]
			return "%s. %s" % [leaves, "The shield goes down if the MID section is destroyed." if fk.by_mid else "A lucky volley can still %s." % ends]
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


# Issue 4630, review round 5: no average counts a shot that is shot down on its way, so a volley with such a shot says so.
func _before_stopped() -> String:
	for wo: Dictionary in pinned_data.get("weapon_odds", []):
		if _gun_ready(wo) and str(wo.get("stopped_by", "")) != "":
			return " before " + str(wo.stopped_by)
	return ""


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
func _pill_rows(all: Array[Dictionary], width: float, a_row := PILLS_A_ROW) -> Array[Array]:
	var rows: Array[Array] = []
	for pill in all:
		var seat := -1
		for i in rows.size():
			if seat < 0 and rows[i].size() < a_row and _pill_row_w(rows[i]) + px(PILL_GAP) + pill.size.x <= width:
				seat = i
		if seat < 0 and not pill.get("spare", false):
			seat = rows.size()
			rows.append([])
		if seat >= 0:
			rows[seat].append(pill)
	return rows


func _pill_row_w(row: Array) -> float:
	return row.reduce(func(sum: float, p: Dictionary) -> float: return sum + p.size.x + px(PILL_GAP), -px(PILL_GAP))


func _pill_rows_w(rows: Array[Array]) -> float:
	return rows.reduce(func(most: float, row: Array) -> float: return maxf(most, _pill_row_w(row)), 0.0)


func _pill_rows_h(rows: Array[Array]) -> float:
	return _pill_h() * rows.size() + px(PILL_GAP) * maxi(0, rows.size() - 1)


func _seat_pill_rows(rows: Array[Array], at: Vector2, gap: float) -> void:
	var y := at.y
	for row in rows:
		var x := at.x
		for pill: Dictionary in row:
			var r := _place_pill(pill, Vector2(x, y), pill.kind, pill.kind)
			hits.append({"r": r, "act": "", "arg": null, "tip": pill.tip})
			x += r.size.x + px(PILL_GAP)
		y += _pill_h() + gap


# Issue 4596: on a raised slot a card taller than its room gives up one thing at a time. First the best hit chance (the
# Orders deck lists every gun's beside it), then the height of the ship's frame.
func _layout_pinned_card() -> void:
	for step in 3:
		squeeze = step
		_layout_card()
		if not dock_raised or pinned_card.size.y <= dock_room:
			return


func _layout_card() -> void:
	items.clear()
	hits.clear()
	section_rects.clear()
	section_chips.clear()
	section_plates.clear()
	section_lanes = false
	meters.clear()
	pills.clear()
	rules.clear()
	trait_icons.clear()
	gun_icons.clear()
	close_rect = Rect2()
	crit_badge = Rect2()
	call_bracket = Rect2()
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

	# Issue 4630: what the frame and the column need sets the width, and the slot only caps it. The guns take rows here when
	# every name fits whole in the room; otherwise the Orders deck beside the card lists them.
	var pad := Vector2(px(PAD.x), px(PAD.y))
	var room := _slot().size.x - pad.x * 2.0
	var beside := room - px(FRAME_MIN) - px(COL_GAP)
	var top := pad.y + px(HEAD_H) + px(HEAD_GAP)
	var tall := minf(px(CARD_H), dock_room if squeeze > 1 else INF) - top - pad.y   # the frame's height with nothing else on the card
	var guns := _gun_rows()
	var col := {}
	if is_enemy:
		wide = not dock_raised and not guns.is_empty() and _slot().size.x >= px(WIDE_MIN)
		if wide:
			col = _plan_column(guns, beside, tall)
			wide = col.w <= beside
		if not wide:
			col = _plan_column([], beside, tall)
	var under: bool = is_enemy and col.w > beside
	if under:
		col = _plan_column([], room, 0.0, PILLS_A_ROW)
	var frame_w := maxf(px(FRAME_W), col.w) if under else px(FRAME_W)
	if is_enemy and not under:
		frame_w = clampf(room - px(COL_GAP) - col.w, px(FRAME_MIN), px(FRAME_W))
	frame_w = floorf(minf(frame_w, room))
	var inner_w: float = frame_w + (px(COL_GAP) + col.w if is_enemy and not under else 0.0)
	var w := ceilf(inner_w + pad.x * 2.0)

	close_rect = Rect2(w - pad.x - px(CLOSE_SZ), pad.y, px(CLOSE_SZ), px(CLOSE_SZ))
	var close_tip := "Close the card and clear its aim (Esc or quick right-click)." if has_fire_plan() \
		else "Close the card (Esc, quick right-click or click empty space)."
	hits.append({"r": close_rect, "act": "close", "arg": pinned_id, "tip": close_tip})
	var head_right := close_rect.position.x - px(10)
	tag_row = regen_needs_row(head_right - pad.x)
	top = maxf(top + (px(TAG_ROW_H) if tag_row else 0.0), _layout_name(pad.x, pad.y, head_right))

	var frame_h := tall
	if squeeze > 1:
		frame_h = clampf(floorf(dock_room - top - pad.y - (float(col.h) + px(RULE_GAP) if under else 0.0)), _frame_low(), maxf(_frame_low(), tall))
	if is_enemy and not under:
		frame_h = maxf(frame_h, ceilf(col.h))
	_layout_frame(Rect2(pad.x, top, frame_w, frame_h), is_enemy)
	var bottom := top + frame_h
	if under:
		rules.append(Rect2(pad.x, roundf(bottom + px(RULE_GAP) * 0.5), inner_w, maxf(1.0, px(1))))
		_layout_column(Rect2(pad.x, bottom + px(RULE_GAP), inner_w, col.h), col)
		bottom += px(RULE_GAP) + col.h
	elif is_enemy:
		_layout_column(Rect2(pad.x + frame_w + px(COL_GAP), top, col.w, frame_h), col)
	# Issue 4128 (#007): the one Fire button lives in the bottom-right Orders deck (ledger.gd), never here.
	pinned_card.size = Vector2(w, ceilf(bottom + pad.y))
	_drop_unused_pills()
	for hit in hits:
		hit.tip = _ascii(str(hit.tip)).strip_edges()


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


# Returns where the ship's frame may start. A name's line box can be taller than its row, and a long name takes two lines, so
# the tag's own row and the frame start under the words themselves, never at a fixed height (issue 4630).
func _layout_name(x: float, y: float, right: float) -> float:
	var row_h := px(HEAD_H)
	var regen_tag := str(pinned_data.get("regen_tag", ""))
	var tag_sz := Vector2(_regen_w(regen_tag), _badge_h()) if regen_tag != "" else Vector2.ZERO
	var name_w := right - x - (tag_sz.x + px(10) if regen_tag != "" and not tag_row else 0.0)
	var raw_nm := str(pinned_data.get("name", ""))
	var nm := raw_nm.to_upper()
	var name_col := HUNTER if bool(pinned_data.get("hunter", false)) else TEXT
	var name_fs := 30.0
	while name_fs > 28.0 and _width(nm, f_name, name_fs) > name_w:
		name_fs -= 1.0
	if _width(nm, f_name, name_fs) <= name_w:
		_add_item(x, y + roundf((row_h - _text_h(f_name, name_fs)) * 0.5), nm, f_name, name_fs, name_col, "name")
	else:
		var med_fs := 21.0
		while med_fs > 17.0 and _width(raw_nm, f_med, med_fs) > name_w:
			med_fs -= 1.0
		if _width(raw_nm, f_med, med_fs) <= name_w:
			_add_item(x, y + roundf((row_h - _text_h(f_med, med_fs)) * 0.5), raw_nm, f_med, med_fs, name_col, "name")
		else:
			_layout_long_name(x, y, raw_nm, name_w, name_col)
	var under := ceilf(float(items[-1].y) + float(items[-1].h)) + maxf(1.0, px(1)) if not items.is_empty() else y + row_h
	hits.append({"r": Rect2(x, y, name_w, maxf(row_h, under - y)), "act": "", "arg": null, "tip": _header_tip()})
	if regen_tag == "":
		return under
	regen_badge = Rect2(Vector2(x, maxf(roundf(y + row_h), under)) if tag_row else Vector2(floorf(right - tag_sz.x), roundf(y + (px(CLOSE_SZ) - tag_sz.y) * 0.5)), tag_sz)
	_add_runs(regen_badge.position.x + px(PILL_PAD), regen_badge.get_center().y, regen_tag, regen_col(), "regen_badge", H5.WELL_BASE)
	var rtip := str(pinned_data.get("regen_tip", ""))
	hits.append({"r": regen_badge, "act": "", "arg": null, "tip": rtip if rtip != "" else regen_tag})
	return regen_badge.end.y + px(HEAD_GAP) if tag_row else under


# A name too long for one line at 17 px takes two, so a real ship's name is never cut.
func _layout_long_name(x: float, y: float, nm: String, w: float, col: Color) -> void:
	var words := nm.split(" ", false)
	var first := ""
	var at := 0
	while at < words.size() - 1 and _width((first + " " + words[at]).strip_edges(), f_med, 17.0) <= w:
		first = (first + " " + words[at]).strip_edges()
		at += 1
	if first == "":
		_add_item(x, y + roundf((px(HEAD_H) - _text_h(f_med, 17.0)) * 0.5), _trim(nm, f_med, 17.0, w), f_med, 17.0, col, "name")
		return
	var top := y - px(3)
	_add_item(x, top, first, f_med, 17.0, col, "name")
	_add_item(x, top + floorf(_text_h(f_med, 17.0)), _trim(" ".join(words.slice(at)), f_med, 17.0, w), f_med, 17.0, col, "name")


# Issue 4630: the ship's frame, top to bottom: the shield figure, its arc, the hull with its sections on it, the hull figure
# and its bar along the bottom lip. A ship with no shield keeps the whole top for its hull.
func _layout_frame(well: Rect2, is_enemy: bool) -> void:
	_well_rect = well
	var called: Dictionary = pinned_data.get("called", {})
	var secs: Array = pinned_data.get("sections", [])
	var can_call := is_enemy and not called.is_empty() and not secs.is_empty() and bool(pinned_data.get("can_call", true))
	var picked := str(called.get("sec", "")) if can_call else ""
	if can_call and picked == "":
		# Issue 4073 (Ryan's Playtest 4: "fire without calling a shot"): the whole hull is already the aim, so a section reads as
		# an option, never a step before Fire.
		call_cue_rect = well
		hits.append({"r": well, "act": "", "arg": null,
			"tip": "Called shots are optional, and without one a hull hit can land anywhere. Click PROW, MID or ENG to aim there at -%d%% aim and +%d%% crit." % [
				int(called.get("aim", 0)), int(called.get("crit", 0))]})

	var mid := well.get_center().x
	var side := px(10)
	var pin := _pin_room()
	var bar := Rect2(well.position.x + side, well.end.y - px(1) - pin - px(STAT_BAR_H), well.size.x - side * 2.0, px(STAT_BAR_H))
	var row_y := bar.position.y - pin - _pill_h()
	var top := well.position.y + px(3)
	var shield := {}
	var low := false
	if float(pinned_data.get("shMax", 0)) > 0.0:
		# A frame too low for the shield's figure over two rows of section labels seats it in the hull figure's row.
		low = row_y - px(1) - (top + _pill_h() + px(2) + px(ARC_CLEAR)) < _lanes_h()
		var sh_r := _layout_figure("sh", Vector2(bar.position.x, row_y), 0.0, (bar.size.x - px(PILL_GAP)) * 0.5) if low else _layout_figure("sh", Vector2(mid, top), 0.5, bar.size.x)
		shield = meters[-1]
		top = (top if low else sh_r.end.y + px(2)) + px(ARC_CLEAR)
	var hull_r := _layout_figure("hull", Vector2(bar.end.x, row_y), 1.0, bar.end.x - shield.pill.end.x - px(PILL_GAP)) if low else _layout_figure("hull", Vector2(mid, row_y), 0.5, bar.size.x)
	var hull: Dictionary = meters[-1]
	hull.bar = bar
	hull.pill = hull_r if low else Rect2(bar.position.x, hull_r.position.y, bar.size.x, bar.end.y + pin - hull_r.position.y)
	if hull.after >= 0.0 and hull.now > hull.after:
		hull.loss = Rect2(bar.position.x + bar.size.x * hull.after, bar.position.y, bar.size.x * (hull.now - hull.after), bar.size.y)
	_meter_hits(hull, [hull.pill, Rect2(bar.position.x, bar.position.y - pin, bar.size.x, bar.size.y + pin * 2.0)] as Array[Rect2])

	_doll_rect = Rect2(well.position.x + px(11), top, well.size.x - px(22), row_y - px(1) - top)
	var band := Rect2(well.position.x + px(6), top, well.size.x - px(12), _doll_rect.size.y)   # where the section labels may stand
	var cells := _section_cells(secs, called, can_call, picked)
	var fit := _fit_hull(cells)
	_seat_sections(cells, band, fit.hull_r)
	var ship: Rect2 = fit.hull_r
	paper_doll_hull_rect = ship
	var zones: Dictionary = fit.zones
	if not shield.is_empty():
		# the bow ends as far down as the ends of the hull start, so it clears the silhouette from flank to flank
		var half := minf(maxf(ship.size.x * 0.5 + px(ARC_CLEAR), px(ARC_MIN_W) * 0.5), well.size.x * 0.5 - px(4))
		var over := ship.get_center().x
		var apex := ship.position.y - px(ARC_CLEAR)
		var drop := clampf(minf(zones.prow.position.y, zones.eng.position.y) - apex, px(10), maxf(px(10), ship.size.y * 0.5))
		shield["curve"] = _shield_curve(over - half, over + half, apex, apex + drop)
		_meter_hits(shield, [Rect2(over - half, apex - px(4), half * 2.0, px(ARC_CLEAR) + px(4)), shield.pill] as Array[Rect2])
	_draw_sections(cells, called)


# Issue 4630: PROW, MID and ENG with their HP, each on its own slice of the hull, in dark ink where the plating is whole and
# bright under it and on the authored section plate where it is broken, too narrow or missing. Labels wider than their slices
# spread apart along the frame, and stay in order. The called section prints hp/max and its crit bonus, and the ember
# brackets close round it. A click on a slice or on its label calls the shot there. A label always answers for its own section,
# and none lies on the middle of another one's slice.
func _section_cells(secs: Array, called: Dictionary, can_call: bool, picked: String) -> Array[Dictionary]:
	var calls := {}
	for co in called.get("secs", []):
		calls[str(co.get("id", ""))] = bool(co.get("ok", true))
	var cells: Array[Dictionary] = []
	for i in mini(secs.size(), 3):
		var zk: String = Sections.KEYS[i]
		var info: Dictionary = secs[i]
		var lost := bool(info.get("lost", false))
		var on := picked == zk and not lost
		var num := ""
		if info.has("hp") and info.has("max"):
			num = "%d/%d" % [int(info.hp), int(info.max)] if on else "%d" % (0 if lost else int(info.hp))
		var ok := bool(calls.get(zk, not lost))
		cells.append({"k": zk, "info": info, "lost": lost, "act": "called" if can_call and ok and not lost else "", "tip": _section_tip(zk, info, called, ok), "on": on, "num": num,
			"crit": "+%d%% crit" % int(called.get("crit", 0)) if on else "", "tint": _section_tint(info)})
		_measure_cell(cells[-1])
	return cells


# The hull fitted into _doll_rect, with its three slices ("zones"). Each label learns its slice and where on it a word sits best.
func _fit_hull(cells: Array[Dictionary]) -> Dictionary:
	var fit := _compute_doll_layout(_doll_rect, str(pinned_data.get("code", "")))
	var doll: Dictionary = fit.doll
	var ship: Rect2 = fit.hull_r
	var zones := {}
	for zk: String in Sections.KEYS:
		var zf: Rect2 = doll.get("zone_rects", {}).get(zk, Rect2(Sections.KEYS.find(zk) / 3.0, 0.0, 1.0 / 3.0, 1.0))
		zones[zk] = Rect2(fit.img_r.position + fit.img_r.size * zf.position, fit.img_r.size * zf.size)
	fit["zones"] = zones
	for c in cells:
		c["zone"] = zones[c.k]
		c["bare"] = doll.get("zone_solid", {}).get(c.k, false) and not c.lost and not c.on and T3.contrast(H5.SEC_INK, c.tint) >= INK_CONTRAST
		var at: Vector2 = c.zone.get_center()
		if doll.get("zone_centers", {}).has(c.k):
			at = fit.img_r.position + fit.img_r.size * (doll.zone_centers[c.k] as Vector2)
		if absf(at.y - ship.get_center().y) <= _line_h() * 0.5:
			at.y = ship.get_center().y   # one line across the hull
		c["at"] = at
	return fit


# Seats the labels in `band`: on their slices when they fit there, else in rows over and under the hull's centre line.
func _seat_sections(cells: Array[Dictionary], band: Rect2, ship: Rect2) -> void:
	# One line a section. The name goes over its HP only where that puts every sound section's label on its own plating, or where
	# three single lines are too long for the frame.
	var sound := cells.filter(func(c: Dictionary) -> bool: return c.bare).size()
	var stack := 1 if _cells_on_hull(cells, 0) < sound and _cells_on_hull(cells, 1) == sound else 0
	if stack == 0 and _row_w(cells, 0) > band.size.x:
		stack = 1
	for c in cells:
		var sz: Vector2 = c.sizes[stack]
		var x: float = clampf(c.at.x - sz.x * 0.5, c.zone.position.x, c.zone.end.x - sz.x) if sz.x <= c.zone.size.x else c.at.x - sz.x * 0.5
		var y: float = clampf(c.at.y - sz.y * 0.5, ship.position.y, ship.end.y - sz.y) if sz.y <= ship.size.y else ship.get_center().y - sz.y * 0.5
		c["r"] = Rect2(x, clampf(y, band.position.y, maxf(band.position.y, band.end.y - sz.y)), sz.x, sz.y)
		c["form"] = stack
	_spread_cells(cells, band)
	section_lanes = _row_w(cells, stack) > minf(band.size.x, ship.size.x * LANES_PAST) or cells.any(func(c: Dictionary) -> bool: return c.r.size.y > band.size.y or cells.any(func(o: Dictionary) -> bool: return _covers_centre(c, o)))
	if section_lanes:
		_lane_cells(cells, band)


# The seated labels and what they answer to. A label's words, its HP and its crit bonus come after every slice, so where a label
# lies on another section's slice the click is the label's.
func _draw_sections(cells: Array[Dictionary], called: Dictionary) -> void:
	var line := _line_h()
	for c in cells:
		section_rects[c.k] = c.zone
		hits.append({"r": c.zone, "act": c.act, "arg": c.k, "tip": c.tip})
	for c in cells:
		var r := Rect2(Rect2(c.r).position.round(), Rect2(c.r).size)
		var plate: bool = section_lanes or not (c.bare and _cell_fits(c, c.form) and r.position.x >= c.zone.position.x - 1.0 and r.end.x <= c.zone.end.x + 1.0)
		var bg: Color = H5.WELL_BASE if plate else c.tint
		var name_col: Color = EMBER if c.on else (TEXT if plate else H5.SEC_INK)
		var num_col: Color = name_col if not c.lost else DMG
		var y: float = r.position.y + (c.rise if section_lanes else px(CELL_PAD.y))
		var stacked: bool = not section_lanes and c.form == 1 and c.num != "" and not c.on
		var nx: float = r.position.x + px(CELL_PAD.x) if section_lanes else r.get_center().x - (c.name_w if stacked else c.one) * 0.5
		_add_item(roundf(nx), y + roundf((line - _text_h(f_med, 17.0)) * 0.5), c.k.to_upper(), f_med, 17.0, name_col, "section", bg)
		if c.num != "":
			var fx: float = r.get_center().x - c.num_w * 0.5 if stacked else nx + c.name_w + px(5)
			_add_item(roundf(fx), y + (line if stacked else 0.0) + roundf((line - _text_h(f_num, 17.0)) * 0.5), c.num, f_num, 17.0, num_col, "section_hp", bg)
		if plate:
			section_plates.append(r)
		section_chips[c.k] = r
		hits.append({"r": r, "act": c.act, "arg": c.k, "tip": c.tip})
		if c.on:
			# Issue 4030 R3 (Ryan: never a stray "+15% crit" in the corner): the bonus is the called section's own second line, or
			# runs on from its HP where the label has one line.
			if section_lanes:
				crit_badge = Rect2(r.end.x - px(CELL_PAD.x) - c.crit_w, r.position.y, c.crit_w + px(CELL_PAD.x), r.size.y)
				_add_runs(crit_badge.position.x, y + line * 0.5, c.crit, EMBER, "called_mod", bg)
				call_bracket = _slice_bracket(c.zone, r)
			else:
				crit_badge = Rect2(r.position.x, y + line, r.size.x, r.end.y - y - line)
				_add_runs(r.get_center().x - _runs_w(c.crit) * 0.5, y + line + px(CRIT_GAP) + _crit_up() + _text_h(f_num, 17.0) * 0.5, c.crit, EMBER, "called_mod", bg)
				call_bracket = Rect2(c.zone).merge(r).grow(px(3)).intersection(_well_rect)
			var where := "%s%s" % [c.k.to_upper(), " (%d of %d hull)" % [int(c.info.get("hp", 0)), int(c.info["max"])] if int(c.info.get("max", 0)) > 0 else ""]
			hits.append({"r": crit_badge, "act": c.act, "arg": c.k, "tip": "Hull hits aim at %s for +%d%% crit. The -%d%% aim is already in every hit chance." % [
				where, int(called.get("crit", 0)), int(called.get("aim", 0))]})


# Whether label `c` lies over the middle of another section's slice.
func _covers_centre(c: Dictionary, o: Dictionary) -> bool:
	return c.k != o.k and Rect2(c.r).grow(px(CENTRE_CLEAR)).has_point(Rect2(o.zone).get_center())


func _line_h() -> float:
	return ceilf(maxf(_text_h(f_med, 17.0), _text_h(f_num, 17.0)))


# The crit line under a called section's HP. Its words and figures share one baseline, so it is as tall as both faces: how far its
# words rise past its figures, and what the whole line takes.
func _crit_up() -> float:
	return ceilf(maxf(0.0, f_med.get_ascent(_fpx(17.0)) - f_num.get_ascent(_fpx(17.0))))


func _crit_h() -> float:
	return px(CRIT_GAP) + _crit_up() + ceilf(f_num.get_ascent(_fpx(17.0)) + maxf(f_med.get_descent(_fpx(17.0)), f_num.get_descent(_fpx(17.0))))


# The least height that holds two rows of section labels, one above the hull's centre line and one below it.
func _lanes_h() -> float:
	return _line_h() * 2.0 + px(LANE_GAP)


# The least height of a ship's frame: two rows of section labels, then the shield and hull figures in one row over the hull bar.
func _frame_low() -> float:
	return maxf(px(FRAME_LOW), px(3) + px(ARC_CLEAR) + _lanes_h() + px(1) + _pill_h() + _pin_room() * 2.0 + px(STAT_BAR_H) + px(1))


# What a section's label takes: on its own line (the called one with its crit line under it), with the HP under the name, and
# all on one line for a hull narrower than its labels.
func _measure_cell(c: Dictionary) -> void:
	var line := _line_h()
	c["name_w"] = ceilf(_width(c.k.to_upper(), f_med, 17.0))
	c["num_w"] = ceilf(_width(c.num, f_num, 17.0))
	c["crit_w"] = ceilf(_runs_w(c.crit))
	c["one"] = c.name_w + (px(5) + c.num_w if c.num != "" else 0.0)
	var sizes := [Vector2(c.one, line), Vector2(maxf(c.name_w, c.num_w), line * 2.0) if c.num != "" else Vector2(c.one, line), Vector2(c.one, line)]
	if c.on:
		sizes = [Vector2(maxf(c.one, c.crit_w), line + _crit_h()), Vector2(maxf(c.one, c.crit_w), line + _crit_h()), Vector2(c.one + px(8) + c.crit_w, line)]
	c["sizes"] = sizes.map(func(sz: Vector2) -> Vector2: return sz + Vector2(px(CELL_PAD.x), px(CELL_PAD.y)) * 2.0)
	# Off the hull a label is as low as its words, which leaves the hull's centre line in the open. "crit" rises past the figures.
	c["rise"] = ceilf(maxf(0.0, _crit_up() - (line - _text_h(f_num, 17.0)) * 0.5)) if c.on else 0.0
	c.sizes[2].y = line + c.rise


# These labels side by side, in one of their sizes.
func _row_w(cells: Array[Dictionary], form: int) -> float:
	return cells.reduce(func(sum: float, c: Dictionary) -> float: return sum + c.sizes[form].x + px(CELL_GAP), -px(CELL_GAP))


# Issue 4630: the labels of a hull too narrow for them, off its centre line so all three slices stay in the open. The called
# section's stands under the line, on one line of its own; the others stand over it, clear of the called slice when there is room.
# With none called, MID goes under where the three are too long for one row. Every section keeps its HP (review round 4); only
# the called one's maximum gives way, and its hover keeps that.
func _lane_cells(cells: Array[Dictionary], band: Rect2) -> void:
	var below := func(c: Dictionary) -> bool: return c.on
	if not cells.any(below) and _row_w(cells, 2) > band.size.x:
		below = func(c: Dictionary) -> bool: return c.k == "mid"
	var over: Array[Dictionary] = cells.filter(func(c: Dictionary) -> bool: return not below.call(c))
	var under: Array[Dictionary] = cells.filter(below)
	for c in under:
		if c.sizes[2].x > band.size.x:
			c.num = c.num.get_slice("/", 0)
			_measure_cell(c)
	var high := INF
	var low := -INF
	for c in cells:
		high = minf(high, Rect2(c.zone).get_center().y)
		low = maxf(low, Rect2(c.zone).get_center().y)
	var h := _line_h()
	var over_y := clampf(floorf(high - px(CENTRE_CLEAR) - h) - 1.0, band.position.y, maxf(band.position.y, band.end.y - h))
	var under_y := maxf(over_y + h + px(LANE_GAP), minf(ceilf(low + px(CENTRE_CLEAR)) + 1.0, band.end.y - h))
	for c in cells:
		c["r"] = Rect2(Vector2(c.at.x - c.sizes[2].x * 0.5, under_y - c.rise if c in under else over_y), c.sizes[2])
	for called in under:
		var keep := Rect2(called.zone).grow(px(3) + px(CELL_GAP))
		for left: bool in [true, false]:
			var side := Rect2(band.position, Vector2(keep.position.x - band.position.x, h)) if left else Rect2(keep.end.x, band.position.y, band.end.x - keep.end.x, h)
			var here: Array[Dictionary] = over.filter(func(c: Dictionary) -> bool: return (c.at.x < keep.get_center().x) == left)
			if not here.is_empty() and _row_w(here, 2) <= side.size.x:
				_spread_cells(here, side)
	_spread_cells(over, band)
	_spread_cells(under, band)


# The corner brackets of a slice whose label stands under it: they end where the label starts.
func _slice_bracket(zone: Rect2, label: Rect2) -> Rect2:
	var r := zone.grow(px(3))
	if label.intersects(r) and label.position.y > r.position.y and label.position.y < r.end.y:
		r.end.y = label.position.y
	return r.intersection(_well_rect)


# The tint of a section's plating: whole is ivory, and damage scorches it.
static func _section_tint(info: Dictionary) -> Color:
	var frac := clampf(float(info.get("fraction", 1.0)), 0.0, 1.0)
	return H5.SEC_INTACT if frac >= 0.999 else H5.SEC_DAMAGED_BG.lerp(H5.SEC_DAMAGED, clampf(frac, 0.2, 1.0))


# Two lines need a deeper slice than one: a hull tapers toward both ends, so the corners of a tall label hang off it first.
func _cell_fits(c: Dictionary, stack: int) -> bool:
	var sz: Vector2 = c.sizes[stack]
	return sz.x <= c.zone.size.x and sz.y <= c.zone.size.y * (0.66 if stack == 1 and c.num != "" else 0.9)


func _cells_on_hull(cells: Array[Dictionary], stack: int) -> int:
	return cells.filter(func(c: Dictionary) -> bool: return c.bare and _cell_fits(c, stack)).size()


# Pushes labels that touch apart, half each, and keeps the row inside the frame.
func _spread_cells(cells: Array[Dictionary], band: Rect2) -> void:
	var gap := px(CELL_GAP)
	for _pass in 12:
		for i in range(1, cells.size()):
			var over: float = cells[i - 1].r.end.x + gap - cells[i].r.position.x
			if over > 0.0:
				cells[i - 1].r.position.x -= over * 0.5
				cells[i].r.position.x += over * 0.5
		for c in cells:
			c.r.position.x = clampf(c.r.position.x, band.position.x, maxf(band.position.x, band.end.x - c.r.size.x))
	var edge := band.end.x
	for i in range(cells.size() - 1, -1, -1):   # what is left of a touch goes to the left, never past the frame's edge
		cells[i].r.position.x = minf(cells[i].r.position.x, edge - cells[i].r.size.x)
		edge = cells[i].r.position.x - gap


# ---------------------------------------------------------------- the guns and what comes of them

# Issue 4630: what stands beside the frame, and the least room it takes: note lines, gun rows, then the pills. The fewest pills
# in a row whose stack still fits the frame's height, so the column is as narrow as it can be and fills the height it has.
func _plan_column(guns: Array, room: float, tall: float, most := 2) -> Dictionary:
	var all := _outcome_pills()
	var notes := _column_notes()
	var gun_w: float = guns.reduce(func(widest: float, wo: Dictionary) -> float: return maxf(widest, _gun_parts(wo).w), 0.0)
	var top_w: float = notes.reduce(func(widest: float, n: Dictionary) -> float: return maxf(widest, minf(ceilf(_width(n.t, f_med, 17.0)), INF if n.whole else px(NOTE_W))), gun_w)
	var lines := px(ROW_H) * (guns.size() + notes.size())
	var plan := {}
	for a_row in range(1 if tall > 0.0 else most, most + 1):
		var rows := _pill_rows(all, room, a_row)
		var h := lines + _pill_rows_h(rows) + (px(RULE_GAP) if lines > 0.0 and not rows.is_empty() else 0.0)
		var w := maxf(top_w, _pill_rows_w(rows))
		if plan.is_empty() or (h < plan.h and w <= room):
			plan = {"w": w, "h": h, "rows": rows, "guns": guns, "gun_w": gun_w, "notes": notes}
		if plan.h <= tall:
			break
	# Astra Slice 3, P2 3: the count of guns in arc only fills a gap, so where it has no seat its reasons move to the volley.
	if not plan.rows.any(func(row: Array) -> bool: return row.any(func(p: Dictionary) -> bool: return p.kind == "arc")):
		for pill in all:
			if pill.kind == "volley" and _idle_line() != "":
				pill.tip += " " + _idle_line()
	return plan


# The lines over the rows: the planned burn, and (with no gun rows here) why a gun that looks like a bad shot must miss. "whole": the
# column makes room for all of the line (review round 3: the fold note lost its last word).
func _column_notes() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var burn := str(pinned_data.get("burn_line", ""))
	if burn != "":
		out.append({"t": burn, "whole": false, "col": TEXT2, "role": "", "act": "", "arg": null, "tip": burn})
	if not wide:
		for wo: Dictionary in _gun_rows():
			if bool(wo.get("folded", false)) and not _gun_excluded(wo):
				out.append({"t": HudModel.FOLD_NOTE, "whole": true, "col": TEXT, "role": "weapon", "act": "toggle_weapon" if _can_toggle() else "", "arg": int(wo.get("i", -1)), "tip": _gun_tip(wo)})
				break
	return out


# Height the column does not need opens the space between its parts a little, and the rest stays even above and below.
func _layout_column(r: Rect2, col: Dictionary) -> void:
	var parts: int = col.notes.size() + col.guns.size() + col.rows.size()
	var air := clampf(floorf((r.size.y - float(col.h)) / (parts + 1)), 0.0, px(8))
	var y := r.position.y + floorf((r.size.y - float(col.h) - air * maxi(0, parts - 1)) * 0.5)
	for note: Dictionary in col.notes:
		var shown := _trim(note.t, f_med, 17.0, r.size.x)
		var line_h := ceilf(_text_h(f_med, 17.0))
		var ty := y + roundf((px(ROW_H) - line_h) * 0.5)
		var note_w := _add_item(r.position.x, ty, shown, f_med, 17.0, note.col, note.role)
		if shown != note.t or note.act != "" or note.tip != note.t:
			hits.append({"r": Rect2(r.position.x, ty, note_w, line_h), "act": note.act, "arg": note.arg, "tip": note.tip})
		y += px(ROW_H) + air
	# The hit chances stand close after the longest name: a column much wider than its guns (long pills) leaves them there.
	var gun_w: float = r.size.x if r.size.x - col.gun_w <= px(40) else col.gun_w
	for wo: Dictionary in col.guns:
		_layout_gun_row(Rect2(r.position.x, y, gun_w, px(ROW_H)), wo)
		y += px(ROW_H) + air
	if col.rows.is_empty():
		return
	if parts > col.rows.size():
		rules.append(Rect2(r.position.x, roundf(y - air * 0.5 + px(RULE_GAP) * 0.5), r.size.x, maxf(1.0, px(1))))
		y += px(RULE_GAP)
	_seat_pill_rows(col.rows, Vector2(r.position.x, y), px(PILL_GAP) + air)


# The guns that bear, plus any bearing gun toggled out of the volley (issue 4128). A click on a row toggles it.
func _gun_rows() -> Array:
	return pinned_data.get("weapon_odds", []).filter(func(wo: Dictionary) -> bool: return _gun_ready(wo) or _gun_excluded(wo))


static func _gun_ready(wo: Dictionary) -> bool:
	return bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0))


func _gun_excluded(wo: Dictionary) -> bool:
	return _can_toggle() and bool(wo.get("excluded", false))


func _can_toggle() -> bool:
	return str(pinned_data.get("side", "")) == "enemy" and has_fire_plan() and str(pinned_data.get("burn_line", "")) == ""


# What one gun's row prints, and the width all of it needs: icon, name, Port or Stbd for a twin gun (issue 4302), its trait
# icons, then its hit chance or the word that stands for it.
func _gun_parts(wo: Dictionary) -> Dictionary:
	var all_guns: Array = pinned_data.get("weapon_odds", [])
	var off := _gun_excluded(wo)
	var folded := bool(wo.get("folded", false)) and not off
	var traits: Array[Dictionary] = []
	if not off and not folded:
		if StringName(str(wo.get("sh_mark", ""))) == T3.MARK_FULL and float(pinned_data.get("shp", 0)) > 0.0:
			traits.append({"kind": "shield_pierce", "word": "pierces shields", "why": str(wo.get("sh_tip", ""))})
		if StringName(str(wo.get("arm_mark", ""))) == T3.MARK_FULL and int(pinned_data.get("arm", 0)) >= 20:
			traits.append({"kind": "armor_pierce", "word": "ignores armor", "why": str(wo.get("arm_tip", ""))})
	var side: String = Ledger.gun_sides(all_guns)[all_guns.find(wo)]
	var end := "OFF" if off else (HudModel.FOLD_NOTE if folded else "%d%%" % int(wo.get("hit", 0)))
	var end_w := ceilf(_width(end, f_med, 17.0) if off or folded else _width(end, f_num, FIG))
	var icon := px(T3.MARK_SIZE)
	var w := icon + px(8) + ceilf(_width(str(wo.get("name", "")), f_med, 17.0)) + px(PCT_GAP) + end_w
	if side != "":
		w += px(8) + ceilf(_width(side, f_med, 17.0))
	if not traits.is_empty():
		w += px(10) + traits.size() * icon + (traits.size() - 1) * px(4)
	return {"off": off, "folded": folded, "traits": traits, "side": side, "end": end, "end_w": end_w, "w": w}


func _layout_gun_row(row: Rect2, wo: Dictionary) -> void:
	var parts := _gun_parts(wo)
	var nm := str(wo.get("name", ""))
	var wi := int(wo.get("i", -1))
	var y := row.position.y
	var word_y := y + roundf((row.size.y - _text_h(f_med, 17.0)) * 0.5)
	var icon_sz := px(T3.MARK_SIZE)
	var lead := Rect2(row.position.x, roundf(y + (row.size.y - icon_sz) * 0.5), icon_sz, icon_sz)
	gun_icons.append({"r": lead, "id": Icons.weapon(str(wo.get("kind", ""))), "col": TEXT3 if parts.off else TEXT2})
	var role := "weapon_off" if parts.off else "weapon"
	var col := TEXT2 if parts.off else TEXT
	var x := lead.end.x + px(8)
	x += _add_item(x, word_y, nm, f_med, 17.0, col, role)
	if parts.side != "":
		x += px(8) + _add_item(x + px(8), word_y, parts.side, f_med, 17.0, TEXT2, "gun_side")
	hits.append({"r": row, "act": "toggle_weapon" if _can_toggle() and wi >= 0 else "", "arg": wi, "wrow": wi, "tip": _gun_tip(wo)})
	if parts.off or parts.folded:
		_add_right(row.end.x, word_y, parts.end, f_med, 17.0, col, role if parts.off else "weapon_pct")
		return
	_add_right(row.end.x, y + roundf((row.size.y - _text_h(f_num, FIG)) * 0.5), parts.end, f_num, FIG,
		EMBER if bool(wo.get("best", false)) or bool(wo.get("armed", false)) else TEXT, "weapon_pct")
	# Issue 4596: the row's detail, a hover for each part of it ("part" names its gun; "wrow" stays the one row).
	hits.append({"r": Rect2(row.position.x, y, lead.end.x + px(8) - row.position.x, row.size.y), "act": "", "arg": null, "part": wi, "tip": _mark_tip(wo)})
	if _odds_tip(wo) != "":
		hits.append({"r": Rect2(row.end.x - parts.end_w - px(7), y, parts.end_w + px(7), row.size.y), "act": "", "arg": null, "part": wi, "tip": _odds_tip(wo)})
	x += px(10)
	for tr: Dictionary in parts.traits:
		var ir := Rect2(roundf(x), lead.position.y, icon_sz, icon_sz)
		trait_icons.append({"r": ir, "kind": tr.kind})
		hits.append({"r": ir.grow(px(3)), "act": "", "arg": null, "part": wi,
			"tip": "%s %s%s." % [nm, tr.word, ": " + str(tr.why).trim_suffix(".") if str(tr.why) != "" else ""]})
		x += icon_sz + px(4)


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
	var does := _about(int(wo.get("dmg", 0))) + (" before " + str(wo.stopped_by) if str(wo.get("stopped_by", "")) != "" else "")
	var s := "%s has %d%% to hit, for %s." % [nm, int(wo.get("hit", 0)), does]
	if wo.get("folded", false):
		s = "%s misses, because the target folds away from it%s." % [nm, ", though its spread can still splash" if str(wo.get("why", "")).contains("splash") else ""]
	elif wo.has("shots") and wo.has("dmg_mult"):
		s = "%s fires %d shot%s of %d at %d%% to hit, for %s." % [nm, int(wo.shots), "" if int(wo.shots) == 1 else "s", int(wo.dmg_mult), int(wo.get("hit", 0)), does]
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


# The total and its split.
func _volley_tip() -> String:
	var sh := int(pinned_data.get("exp_shields", 0))
	var hl := int(pinned_data.get("exp_hull", 0))
	if sh + hl <= 0:
		return "This volley does no direct damage."
	return "About %d damage on average%s%s%s" % [sh + hl, " from the planned hex" if pinned_data.get("planned", false) else "", _before_stopped(),
		(": %d to shields, %d to hull." % [sh, hl]) if sh > 0 else ", all to hull."]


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

	# Issue 4630: the one ship frame: silhouette and section damage, the shield arc over it, the section labels' plates, then the
	# hull's bar on the bottom lip. The words and the pills come on top.
	pinned_card.draw_style_box(H5.recess_box(k), _well_rect)
	_draw_paper_doll()
	for m: Dictionary in meters:
		if m.has("curve"):
			_paint_shield_curve(m.curve, float(m.now), float(m.after))
		if Rect2(m.bar).has_area():
			_draw_stat_bar(m)
		if m.has("arrow"):
			_draw_arrow(m.arrow, T3.colour(&"text_quiet"))
	_draw_brackets()
	for plate in section_plates:
		pinned_card.draw_style_box(H5.section_plate_box(), plate)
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


# The angular corner brackets: ember round the called section, quiet round the one under the pointer.
func _draw_brackets() -> void:
	if call_bracket.has_area():
		T3.draw_brackets(pinned_card, call_bracket, EMBER, k)
	if _hover_hit < 0 or _hover_hit >= hits.size() or str(hits[_hover_hit].act) != "called":
		return
	var over := str(hits[_hover_hit].arg)
	if over != str((pinned_data.get("called", {}) as Dictionary).get("sec", "")):
		var slice: Rect2 = section_rects[over]
		T3.draw_brackets(pinned_card, (slice if section_lanes else slice.merge(section_chips[over])).grow(px(2)).intersection(_well_rect), Color(TEXT, 0.75), k)


# Issue 4457: the hull's bar in the deck's own recessed track. The fill is what the ship has now; with a volley shown, the part it
# is expected to take is hatched and a pin marks where it ends (the kit's Wave 2 forecast).
func _draw_stat_bar(m: Dictionary) -> void:
	var bar: Rect2 = m.bar
	var loses := Rect2(m.loss).has_area()
	pinned_card.draw_style_box(H5.shield_bar_track_box(), bar)
	var fill := H5.SEC_INTACT if float(m.now) >= 0.35 else DMG
	T3.draw_fill(pinned_card, Rect2(bar.position, Vector2(roundf(bar.size.x * float(m.after if loses else m.now)), bar.size.y)), fill, 0.0)
	if loses:
		T3.draw_forecast(pinned_card, bar, float(m.now), float(m.after), m.meaning, k)


# Issue 4030 R3: the regen badge's square dark plate with a one pixel edge in its meaning's colour (never a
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


# The hull's three zones, clipped to the ship's real top-down silhouette: bone where whole, amber where damaged, the breach hatch
# where broken. A ship with no sections (a wing) is one silhouette, with no seams, in the tint of its whole hull.
func _draw_paper_doll() -> void:
	var fit := _compute_doll_layout(_doll_rect, str(pinned_data.get("code", "")))
	var doll: Dictionary = fit.doll
	if doll.is_empty():
		return
	var secs: Array = pinned_data.get("sections", [])
	if secs.is_empty():
		pinned_card.draw_texture_rect(doll.base, fit.img_r, false, _section_tint({"fraction": float(pinned_data.get("hp", 0)) / maxf(1.0, float(pinned_data.get("maxHp", 1)))}))
		return
	for i in 3:
		var info: Dictionary = secs[i] if i < secs.size() else {}
		var lost := bool(info.get("lost", false))
		var tex: Texture2D = doll["broken" if lost else "zones"].get(Sections.KEYS[i])
		if tex != null:
			pinned_card.draw_texture_rect(tex, fit.img_r, false, Color.WHITE if lost else _section_tint(info))


var _weapon_hover := -1
var _hover_at := Vector2.INF   # issue 4630: where the pointer last was over the card, in this layer; INF while it is elsewhere


func _set_weapon_hover(wi: int) -> void:
	if wi == _weapon_hover:
		return
	_weapon_hover = wi
	weapon_hover.emit(wi)


func _set_hover(idx: int) -> void:
	_hover_hit = idx
	var h: Dictionary = hits[idx] if idx >= 0 else {}
	var under := _click_hit(idx)
	pinned_card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if under >= 0 and str(hits[under].act) != "" else Control.CURSOR_ARROW
	_set_weapon_hover(int(h.get("wrow", h.get("part", -1))))
	var words := str(h.get("tip", ""))
	hover_tip.emit(words, pinned_card.position + Rect2(h.get("r", Rect2())).position if words != "" else Vector2.ZERO)
	pinned_card.queue_redraw()


# Issue 4630 (Astra Slice 3, P2 6): the card can change under a still pointer: a click takes a gun out of the volley, and its row
# now says how to add it back. So each layout asks again what the pointer is on, and says that part's words where it now stands.
func _sync_hover() -> void:
	if not _hover_at.is_finite() or not is_pinned():
		return
	var idx := _hit_at(_hover_at - pinned_card.position)
	if idx >= 0 or _hover_hit >= 0:
		_set_hover(idx)


func _on_pinned_gui_input(ev: InputEvent) -> void:
	if not pinned_card.visible:
		return
	if ev is InputEventMouseMotion:
		_hover_at = pinned_card.position + ev.position
		var idx := _hit_at(ev.position)
		if idx != _hover_hit:
			_set_hover(idx)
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
