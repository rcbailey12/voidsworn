extends Control
## H6-B floating target info layer (R570, issue 3350):
## Stage 1: compact pointer-transparent hover readout beside any hovered ship (hull, shield, best hit %, click action).
## Stage 2: pinned full target card beside one ship with top-down real-silhouette paper-doll,
## latest section damage, clickable PROW/MID/ENG called-shot aiming, and a visible Close button.
## Issue 3999 (Wave 2A, Option B): the SH and HULL meters under the silhouette carry the volley forecast (hatched loss,
## an endpoint pin, the post-volley figure and BREAKS / DESTROYED only when the rules make it certain, EXPECTED or
## POSSIBLE otherwise), and one RETURNS FIRE row shows when this ship's own guns reach where your ship will stand.
## Issue 4030 (Ryan Dec 15: "does the information give the user a meaningful ability to change their decision"): only
## the guns that bear get a row (the rest fold into one quiet line), a plain trait word replaces the SH / ARM marks, and
## armour, evasion and the called-shot cost moved to hover (the hit chances and damage already count them). Every number comes from the battle's
## rules reads (battle.gd _target_info); the card only arranges them.
## Issue 4030 R2 (Ryan: "eng broken is obvious based on the visual. That's exactly what I mean by not repeating info"): no
## section damage line (the cutaway's tint and breach hatch show it, each section's figures are its tip), the called shot
## is one line, and every decision figure (post-volley SH and HULL, each gun's hit chance, the volley) stands in one
## right-hand column, the card's three blocks split by thin rules.
## Issue 4030 R3 (Ryan's Option 1B, Dec 16: "stop over-explaining, let visuals carry the info"): one ship frame holds the
## shield, the hull and every section's HP. A Glacier shield curve bows over the silhouette with its "SH now/max > after"
## pill on top (solid for what stays, dashed for the expected loss; none without a shield), each PROW | MID | ENG slice
## prints its own HP, and "HULL now/max > after" sits in the frame's bottom edge: no stat bars or called-shot row below.
## The crit badge sits flush on the called section's bracket. Only the guns that can fire get a row (their idle mates'
## reasons are the volley tip) and a trait is an icon by the gun's name, its words the icon's tip.
## Issue 4073 (Ryan's Playtest 4, Dec 17 2026: no way to fire from the card without calling a shot): while this ship is
## aimed in your plan, the card ends in the deck's filled ember go button with the commit's own verb and its Enter keycap
## (FIRE THE OATH LANCE, FIRE 2 GUNS, MOVE AND FIRE). A press fires the whole plan, as Enter does. With no section
## called, one quiet line in the frame's bottom band says the whole hull is already the aim, so a called shot reads as optional.

signal close_requested(ship_id: String)
signal called_selected(section_id: String)
signal weapon_toggled(wi: int) # issue 4128: clicking a weapon row toggles that gun in/out of the aimed volley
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

const EMBER := GS.MAP_EMBER
const TEXT := GS.TEXT
const TEXT2 := GS.TEXT2
const TEXT3 := GS.TEXT3
const HUNTER := GS.HUNTER
const GLACIER := GS.GLACIER
const DMG := GS.HULL_LOW
const REGEN_COL := Color("#a8f5b8")
const REASSEMBLE_COL := Color("#ddc4ff")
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
var leader_from := Vector2.ZERO
var leader_to := Vector2.ZERO
var _hover_hit := -1
var _pressed_act := ""
var _los_bar_rect := Rect2()
var rules: Array[float] = []    # issue 4030 R2: the thin block rules' y, card local
var _well_rect := Rect2()
var _doll_rect := Rect2()         # issue 4030 R3: the silhouette's band inside the ship frame
var crit_badge := Rect2()         # issue 4030 R3: the called shot's crit badge on its section bracket, card local
var crit_stem := PackedVector2Array()   # issue 4030 R3: bracket extension line when a slim hull moves the crit badge off its edge
var trait_icons: Array[Dictionary] = []   # issue 4030 R3: {"r": Rect2, "kind": "shield_pierce" | "armor_pierce"}
var fire_rect := Rect2()          # issue 4073: the Fire button, card local (Rect2() when hidden)
var fire_key_rect := Rect2()      # issue 4073: its Enter keycap
var call_cue_rect := Rect2()      # issue 4073: the quiet "whole hull" line while no section is called
var regen_badge := Rect2()        # issue 4129 (#020): terse hull-regen / Eclipse-reassembly badge in header
# Issue 3999: what _draw_pinned_card paints beyond text, kept for tests: the meters (issue 4030 R3: {"key", "meaning",
# "pill", "now", "after", "word"}, plus "arrow" with a volley and "curve" for the shield), the warning shapes (centres) and
# the forecast.
var meters: Array[Dictionary] = []
var warns: Array[Vector2] = []
var forecast := {}

const CARD_W := 468.0        # design px: fits cleanly beside bottom-right Orders deck at 1.0x and 1.3x
const ROW_H := 26.0          # design px: a weapon row, the volley row and the returns row
const FIG := 20.0            # design px: a decision figure in the right-hand column (post-volley, hit chance, volley)
const WELL_SH_BAND := 46.0   # design px: issue 4030 R3, the frame's top band for the shield curve and its SH pill
const WELL_DOLL := 112.0      # design px: the silhouette's band in the frame
const PILL_PAD := 8.0         # design px: a stat pill's and the crit badge's side room
const SHIELD_STEPS := 40      # points along the shield curve
# Issue 4073: the called-shot cue, longest first (_layout_pinned_card keeps the first that fits beside the HULL pill).
const CALL_CUES := ["Hull aimed · called shot optional", "Called shot optional"]
const SURE_HIT := 100        # a hit chance that makes an outcome certain; the rules cap every hit at HIT_CAP 95 today, so in play BREAKS waits on a rules-certain hit
# Issue 3999 (hybrid, from Arm B): the planned spot on screen (hud.wave_ghost_box), Rect2() when none. The card and the
# hover readout keep off it with the target ship's priority, so the plan you are making and the ship you are reading both
# stay in view; when nothing clears everything at a large UI scale, a HUD panel gives way first.
var keep_spot := Rect2()
var _compact_well := false
# Issue 4128 (#007): bottom-deck anchor rects supplied by hud.gd so the target card docks cleanly beside Orders.
var dock_orders_rect := Rect2()
var dock_ship_rect := Rect2()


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
	if was != str(data.get("id", "")): _compact_well = false
	pinned_data = data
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
	_pressed_act = ""
	items.clear()
	hits.clear()
	meters.clear()
	warns.clear()
	rules.clear()
	trait_icons.clear()
	forecast = {}
	close_rect = Rect2()
	crit_badge = Rect2()
	fire_rect = Rect2()
	fire_key_rect = Rect2()
	call_cue_rect = Rect2()
	regen_badge = Rect2()
	section_rects.clear()
	paper_doll_hull_rect = Rect2()
	leader_from = Vector2.ZERO
	leader_to = Vector2.ZERO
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


# When there is no full-height slot, use the shallower silhouette for the
# lifetime of this pin. Type, hit rows and the deck action stay unchanged.
func compact_well() -> bool:
	if _compact_well or not is_pinned(): return false
	_compact_well = true
	_layout_pinned_card()
	pinned_card.queue_redraw()
	return true


func _rebuild_layout() -> void:
	_ensure_fonts()
	if hover_pill != null and hover_pill.visible:
		hover_pill.size = _measure_hover_pill()
		hover_pill.queue_redraw()
	if pinned_card != null and pinned_card.visible:
		_layout_pinned_card()
		pinned_card.queue_redraw()
	var vs := get_viewport_rect().size if is_inside_tree() else Vector2(1920, 1080) * k
	if vs.x < 100.0 or vs.y < 100.0:
		vs = Vector2(1920, 1080) * k
	place(_blockers, vs)
	queue_redraw()


func place(blockers: Array, viewport_size: Vector2) -> void:
	_blockers = blockers
	var margin := px(10)
	var gap := px(14)
	var area := Rect2(Vector2(margin, margin), viewport_size - Vector2(margin * 2.0, margin * 2.0))
	var taken: Array = blockers.duplicate()
	if pinned_card != null and pinned_card.visible:
		var pr := _docked_pinned_rect(pinned_card.size, area, taken, gap)
		if not pr.has_area():
			pr = _place_rect(pinned_card.size, pinned_anchor, pinned_ship_rect, area, taken, gap, true)
		pinned_card.position = pr.position.round()
		taken.append(Rect2(pinned_card.position, pinned_card.size))
		_update_leader_endpoints(Rect2(pinned_card.position, pinned_card.size), pinned_anchor, pinned_ship_rect)
	else:
		leader_from = Vector2.ZERO
		leader_to = Vector2.ZERO
	if hover_pill != null and hover_pill.visible:
		var hr := _place_rect(hover_pill.size, hover_anchor, hovered_ship_rect, area, taken, gap, false)
		hover_pill.position = hr.position.round()
	queue_redraw()


# Issue 4128 (#007): dock the pinned target breakdown cleanly beside the bottom-right Orders deck (aligned to the
# bottom baseline) so the target info and the single Fire CTA sit side-by-side without dodging across the center board.
# Falls back to Rect2() (smart _place_rect) only when obstructed by the target ship, planned spot, or tight viewport.
func _docked_pinned_rect(sz: Vector2, area: Rect2, taken: Array, _gap: float) -> Rect2:
	if not dock_orders_rect.has_area():
		return Rect2()
	var dgap := px(10)
	var by := floorf(dock_orders_rect.end.y - sz.y)
	var cands: Array[Vector2] = [
		Vector2(floorf(dock_orders_rect.position.x - dgap - sz.x), by),
	]
	if dock_ship_rect.has_area():
		var mid_x := floorf((dock_ship_rect.end.x + dock_orders_rect.position.x - sz.x) * 0.5)
		cands.append(Vector2(mid_x, by))
	for raw_p: Vector2 in cands:
		var r := Rect2(raw_p, sz)
		if not area.encloses(r):
			continue
		if pinned_ship_rect.has_area() and r.intersects(pinned_ship_rect):
			continue
		if keep_spot.has_area() and r.intersects(keep_spot):
			continue
		var blocked := false
		for b: Rect2 in taken:
			if r.intersects(b.grow(-2.0)):
				blocked = true
				break
		if not blocked:
			return r
	return Rect2()


func _effective_ship_keepout(anchor: Vector2, ship_box: Rect2, prefer_right: bool) -> Rect2:
	var min_w := px(116 if prefer_right else 88)
	var min_h := px(84 if prefer_right else 64)
	if ship_box.has_area():
		var grown := ship_box.grow(px(14 if prefer_right else 10))
		if grown.size.x < min_w or grown.size.y < min_h:
			var sz := Vector2(maxf(min_w, grown.size.x), maxf(min_h, grown.size.y))
			return Rect2(grown.get_center() - sz * 0.5, sz)
		return grown
	return Rect2(anchor - Vector2(min_w, min_h) * 0.5, Vector2(min_w, min_h))


func _place_rect(sz: Vector2, anchor: Vector2, ship_box: Rect2, area: Rect2, taken: Array, gap: float, prefer_right: bool) -> Rect2:
	var a := anchor
	if a == Vector2.ZERO:
		a = area.get_center()
	var keep := _effective_ship_keepout(a, ship_box, prefer_right)
	var candidates: Array[Vector2] = []
	if prefer_right:
		candidates = [
			Vector2(keep.end.x + gap, a.y - sz.y * 0.45),
			Vector2(keep.position.x - sz.x - gap, a.y - sz.y * 0.45),
			Vector2(a.x - sz.x * 0.5, keep.position.y - sz.y - gap),
			Vector2(a.x - sz.x * 0.5, keep.end.y + gap),
			Vector2(keep.position.x - sz.x - gap, keep.position.y - sz.y * 0.25),
			Vector2(keep.position.x - sz.x - gap, keep.end.y - sz.y * 0.75),
			Vector2(keep.end.x + gap, keep.position.y - sz.y * 0.25),
			Vector2(keep.end.x + gap, keep.end.y - sz.y * 0.75),
			Vector2(keep.position.x - sz.x - gap, keep.position.y - sz.y - gap),
			Vector2(keep.end.x + gap, keep.position.y - sz.y - gap),
			Vector2(keep.position.x - sz.x - gap, keep.end.y + gap),
			Vector2(keep.end.x + gap, keep.end.y + gap),
		]
	else:
		candidates = [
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
	# Issue 4128 (#007): the single Fire CTA lives in dock_orders_rect; never cover it in undocked fallback.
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


func _update_leader_endpoints(card_r: Rect2, anchor: Vector2, ship_box: Rect2) -> void:
	var pts := _leader_points(card_r, anchor, ship_box)
	if pts.size() == 2:
		leader_from = pts[0]
		leader_to = pts[1]
	else:
		leader_from = Vector2.ZERO
		leader_to = Vector2.ZERO


func _draw() -> void:
	# Subtle crisp leader line tying the floating readout/card to its ship anchor.
	if hover_pill != null and hover_pill.visible and hover_anchor != Vector2.ZERO:
		_draw_leader(hover_pill.get_rect(), hover_anchor, hovered_ship_rect, Color(TEXT2, 0.55))
	if pinned_card != null and pinned_card.visible and pinned_anchor != Vector2.ZERO:
		_draw_leader(pinned_card.get_rect(), pinned_anchor, pinned_ship_rect, Color(EMBER, 0.72))


func _draw_leader(card_r: Rect2, anchor: Vector2, ship_box: Rect2, col: Color) -> void:
	var pts := _leader_points(card_r, anchor, ship_box)
	if pts.size() != 2:
		return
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
		total_w += _width(segs[i].t, segs[i].f, segs[i].fs)
	var h := ceilf(_text_h(f_med, 17.0)) + px(18)
	return Vector2(ceilf(total_w), maxf(px(38), h))


func _draw_hover_pill() -> void:
	if hover_data.is_empty():
		return
	var r := Rect2(Vector2.ZERO, hover_pill.size)
	hover_pill.draw_style_box(H5.card_box(), r)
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
		var f: Font = sg.f
		var fs := _fpx(float(sg.fs))
		var y := roundf(cy - f.get_height(fs) * 0.5) + f.get_ascent(fs)
		hover_pill.draw_string(f, Vector2(x, y), sg.t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, sg.col)
		x += _width(sg.t, f, float(sg.fs))


# ---------------------------------------------------------------- Stage 2: Pinned Target Card

func _add_item(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "",
		bg := H5.DECK_BASE, plate := false) -> float:
	if s == "":
		return 0.0
	var n := _fpx(fs)
	var w := _width(s, f, fs)
	var face := "BigShoulders" if f == f_name else ("AzeretMono" if f == f_num else "Barlow")
	items.append({"t": s, "x": x, "y": y, "w": w, "h": _text_h(f, fs), "asc": f.get_ascent(n), "size": fs,
		"f": f, "face": face, "col": col, "role": role, "bg": bg, "plate": plate})
	return w


func _add_right(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "",
		bg := H5.DECK_BASE, plate := false) -> float:
	return _add_item(x - _width(s, f, fs), y, s, f, fs, col, role, bg, plate)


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


# Issue 4030 R3 (Ryan's Option 1B: "let visuals carry the info"): one stat pill on the ship frame, "SH 13/22 > 7" on the
# shield curve above the silhouette or "HULL 65/119 > 58" tucked in the frame's bottom edge. The label and its figure,
# then, when a volley is shown, the forecast arrow, the post-volley figure and its honest word (only when there is one).
# Returns the pill's rect: its words go to items, its meter (the curve, the arrow, tests) to meters.
func _layout_stat_pill(key: String, at: Vector2, centred: bool, hp: float, mx: float, sh_max: float) -> Rect2:
	var is_sh := key == "sh"
	var now := float(pinned_data.get("shp", 0)) if is_sh else hp
	var top := sh_max if is_sh else mx
	var label := "SH" if is_sh else "HULL"
	var fig := ("%d / %d" % [int(now), int(top)]) if is_sh else ("%s / %s" % [Campaign.hull_text(now), Campaign.hull_text(top)])   # issue 4054 B1
	var fk: Dictionary = forecast.get(key, {})
	var word := str(fk.get("word", "")) if not fk.is_empty() else ""
	var wf := f_name if word == "DESTROYED" else f_med
	var post := ("%d" % int(fk.after)) if not fk.is_empty() else ""
	var gap := px(6)
	var arrow_w := px(T3.MARK_SIZE)
	var w := px(PILL_PAD) * 2.0 + _width(label, f_med, 17.0) + gap + _width(fig, f_num, 17.0)
	if post != "":
		w += gap + arrow_w + gap + _width(post, f_num, 17.0)
	if word != "":
		w += px(8) + _width(word, wf, 17.0)
	var h := _pill_h()
	var pill := Rect2(roundf(at.x - w * 0.5) if centred else roundf(at.x), roundf(at.y), ceilf(w), h)
	var cx := pill.position.x + px(PILL_PAD)
	var ty := pill.position.y + roundf((h - _text_h(f_num, 17.0)) * 0.5)
	var ly := pill.position.y + roundf((h - _text_h(f_med, 17.0)) * 0.5)
	var col := GLACIER if is_sh else TEXT2
	cx += _add_item(cx, ly, label, f_med, 17.0, col, "label") + gap
	cx += _add_item(cx, ty, fig, f_num, 17.0, col, "figure")
	var m := {"key": key, "meaning": &"shield" if is_sh else &"danger", "pill": pill,
		"now": clampf(now / maxf(1.0, top), 0.0, 1.0), "after": -1.0, "word": word}
	var tip := _meter_tip(key, now, top)
	if post != "":
		cx += gap
		m["arrow"] = Vector2(roundf(cx + arrow_w * 0.5), roundf(pill.position.y + h * 0.5))
		cx += arrow_w + gap
		var post_col := GLACIER if is_sh else (DMG if float(fk.after) <= 0.0 else TEXT)
		cx += _add_item(cx, ty, post, f_num, 17.0, post_col, "post")
		m.after = clampf(float(fk.after) / maxf(1.0, top), 0.0, 1.0)
		if word != "":
			cx += px(8)
			_add_item(cx, pill.position.y + roundf((h - _text_h(wf, 17.0)) * 0.5), word, wf, 17.0,
				GLACIER if is_sh else DMG, "forecast_word")
		tip += _forecast_tip(key, fk)
	meters.append(m)
	hits.append({"r": pill, "act": "", "arg": null, "tip": tip})
	return pill


func _pill_h() -> float:
	return ceilf(_text_h(f_num, 17.0)) + px(6)


# Issue 4030 R3: the shield curve, a shallow quadratic bow from one flank of the silhouette over the top (through the SH
# pill's centre) to the other. Never a ring: it stops at both flanks and never closes under the ship (R570).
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


# Issue 4030 R3: where the called-shot crit badge sits, flush on an edge of the orange section bracket; when a slim hull's
# stacked section text covers all four flush edges, extend cleanly off the bracket into open space inside the frame and
# anchor the badge back to the bracket with a 1 px ember stem.
func _place_crit_badge(bracket: Rect2, sz: Vector2) -> Rect2:
	crit_stem = PackedVector2Array()
	var min_x := ceilf(_well_rect.position.x + px(4))
	var max_x := maxf(min_x, floorf(_well_rect.end.x - sz.x - px(4)))
	var lo := ceilf(_well_rect.position.y + px(2))
	var hi := maxf(lo, floorf(_well_rect.end.y - sz.y - px(2)))
	var cx := clampf(roundf(bracket.get_center().x - sz.x * 0.5), min_x, max_x)
	var ys := [bracket.end.y - sz.y * 0.5, bracket.position.y - sz.y * 0.5, bracket.end.y - sz.y, bracket.position.y]
	var taken: Array[Rect2] = []
	for it in items:
		var ir := Rect2(float(it.x), float(it.y), float(it.w), float(it.h))
		taken.append(ir)
		if str(it.role) in ["section", "section_hp"] and bool(it.get("plate", false)):
			var bg_r := Rect2(ir.position.x - px(3), ir.position.y - px(1), ir.size.x + px(6), ir.size.y + px(2))
			if paper_doll_hull_rect.has_area():
				bg_r = bg_r.intersection(paper_doll_hull_rect)
			if bg_r.has_area():
				taken.append(bg_r)
	for m: Dictionary in meters:
		taken.append(Rect2(m.pill))
	var is_clear := func(r: Rect2) -> bool:
		return _well_rect.encloses(r) and not taken.any(func(t: Rect2) -> bool: return t.grow(px(1)).intersects(r))
	for raw_y in ys:
		var r := Rect2(cx, roundf(clampf(float(raw_y), lo, hi)), sz.x, sz.y)
		if is_clear.call(r):
			return r
	# Bracket extension search: gather integer-pixel candidates clear of every word and pill inside the ship frame.
	var xs_set := {}
	var ys_set := {}
	for raw_x: float in [cx, clampf(roundf(bracket.end.x + px(4)), min_x, max_x),
			clampf(roundf(bracket.position.x - sz.x - px(4)), min_x, max_x), min_x, max_x]:
		xs_set[clampf(roundf(raw_x), min_x, max_x)] = true
	for raw_y: float in [bracket.end.y + px(3), bracket.position.y - sz.y - px(3),
			bracket.get_center().y - sz.y * 0.5, hi, lo]:
		ys_set[clampf(roundf(raw_y), lo, hi)] = true
	for t: Rect2 in taken:
		for raw_x: float in [ceilf(t.end.x + px(2)), floorf(t.position.x - sz.x - px(2))]:
			xs_set[clampf(raw_x, min_x, max_x)] = true
		for raw_y: float in [ceilf(t.end.y + px(2)), floorf(t.position.y - sz.y - px(2))]:
			ys_set[clampf(raw_y, lo, hi)] = true
	var best_r := Rect2()
	var best_edge := INF
	var best_ctr := INF
	var fallback_r := Rect2(cx, roundf(clampf(float(ys[0]), lo, hi)), sz.x, sz.y)
	var fallback_ov := INF
	var bc := bracket.get_center()
	for gx: float in xs_set.keys():
		for gy: float in ys_set.keys():
			var r := Rect2(gx, gy, sz.x, sz.y)
			if not _well_rect.encloses(r):
				continue
			var ov := 0.0
			for t: Rect2 in taken:
				var tg := t.grow(px(1))
				if tg.intersects(r):
					ov += tg.intersection(r).get_area()
			var edge_d := _rect_edge_dist(bracket, r)
			var ctr_d := r.get_center().distance_to(bc)
			if ov <= 0.0:
				if edge_d < best_edge - 0.01 or (absf(edge_d - best_edge) <= 0.01 and ctr_d < best_ctr):
					best_edge = edge_d
					best_ctr = ctr_d
					best_r = r
			elif best_edge == INF and ov < fallback_ov:
				fallback_ov = ov
				fallback_r = r
	var chosen := best_r if best_edge < INF else fallback_r
	if not chosen.grow(px(1)).intersects(bracket):
		crit_stem = _crit_badge_stem(bracket, chosen)
	return chosen


static func _rect_edge_dist(a: Rect2, b: Rect2) -> float:
	var dx := maxf(0.0, maxf(a.position.x - b.end.x, b.position.x - a.end.x))
	var dy := maxf(0.0, maxf(a.position.y - b.end.y, b.position.y - a.end.y))
	return Vector2(dx, dy).length()


func _crit_badge_stem(bracket: Rect2, badge: Rect2) -> PackedVector2Array:
	var x_lo := maxf(bracket.position.x, badge.position.x)
	var x_hi := minf(bracket.end.x, badge.end.x)
	var y_lo := maxf(bracket.position.y, badge.position.y)
	var y_hi := minf(bracket.end.y, badge.end.y)
	if x_hi - x_lo >= px(2):
		var sx := roundf(clampf(bracket.get_center().x, x_lo + px(1), x_hi - px(1)))
		var y0 := bracket.end.y if badge.position.y >= bracket.end.y else bracket.position.y
		var y1 := badge.position.y if badge.position.y >= bracket.end.y else badge.end.y
		return PackedVector2Array([Vector2(sx, y0), Vector2(sx, y1)])
	if y_hi - y_lo >= px(2):
		var sy := roundf(clampf(bracket.get_center().y, y_lo + px(1), y_hi - px(1)))
		var x0 := bracket.end.x if badge.position.x >= bracket.end.x else bracket.position.x
		var x1 := badge.position.x if badge.position.x >= bracket.end.x else badge.end.x
		return PackedVector2Array([Vector2(x0, sy), Vector2(x1, sy)])
	var sx2 := roundf(bracket.get_center().x)
	var sy2 := roundf(badge.get_center().y)
	var by := bracket.end.y if sy2 >= bracket.get_center().y else bracket.position.y
	var bx := clampf(sx2, badge.position.x, badge.end.x)
	return PackedVector2Array([Vector2(sx2, by), Vector2(sx2, sy2), Vector2(bx, sy2)])


func _meter_tip(key: String, now: float, top: float) -> String:
	if key == "hull":
		var s := "Hull %s of %s." % [Campaign.hull_text(now), Campaign.hull_text(top)]
		var def := str(pinned_data.get("defenses", ""))
		if def != "":
			s += " " + def + "."
		var rtip := str(pinned_data.get("regen_tip", ""))
		if rtip != "":
			s += "\n" + rtip
		return s
	# R177: the side catch that sat in the well moved here.
	var s := "Shield pool %d of %d." % [int(now), int(top)]
	var status := str(pinned_data.get("shield_status", ""))
	if status != "": return s + " " + status
	if now <= 0.0:
		return s + " Shields down."
	var sh: Array = pinned_data.get("sh", [0, 0, 0, 0])
	var quad := int(pinned_data.get("quad", -1))
	if quad >= 0 and quad < mini(sh.size(), 4):
		s += "\n%s shield catches %d." % [QUAD_WORDS[quad], int(sh[quad])]
	return s


func _forecast_tip(key: String, fk: Dictionary) -> String:
	var what := "shield pool" if key == "sh" else "hull"
	var s := "\nAfter the volley: %d (about %d to the %s)." % [int(fk.after), roundi(float(fk.take)), what]
	match str(fk.word):
		"BREAKS":
			s += "\nBREAKS: every gun is sure to hit, so the shields go down."
		"DESTROYED":
			s += "\nDESTROYED: every gun is sure to hit, so the ship is destroyed."
		"EXPECTED":
			s += "\nEXPECTED: on average the %s reaches 0; misses can save it." % what
		"POSSIBLE":
			s += "\nPOSSIBLE: the %s reaches 0 if every shot lands." % what
	return s


func _mark_tip(wo: Dictionary) -> String:
	var s := ""
	var sh_t := str(wo.get("sh_tip", ""))
	var arm_t := str(wo.get("arm_tip", ""))
	if sh_t != "":
		s += "\nvs shield: " + sh_t
	if arm_t != "":
		s += "\nvs armour: " + arm_t
	return s


func _layout_pinned_card() -> void:
	items.clear()
	hits.clear()
	section_rects.clear()
	meters.clear()
	warns.clear()
	rules.clear()
	trait_icons.clear()
	close_rect = Rect2()
	crit_badge = Rect2()
	crit_stem = PackedVector2Array()
	fire_rect = Rect2()
	fire_key_rect = Rect2()
	call_cue_rect = Rect2()
	regen_badge = Rect2()
	paper_doll_hull_rect = Rect2()
	_los_bar_rect = Rect2()
	if pinned_data.is_empty():
		return
	var pad := px(12)
	var w := px(CARD_W)
	var inner_w := w - pad * 2.0
	var y := pad

	# --- Header Row: Name (left) | Close button (far right)
	var close_sz := px(32)
	close_rect = Rect2(w - pad - close_sz, y + px(2), close_sz, close_sz)
	var close_tip := "Close the card and clear its aim (X, Esc or quick right-click)." if has_fire_plan() \
		else "Close the card (X, Esc or quick right-click)."
	hits.append({"r": close_rect, "act": "close", "arg": pinned_id, "tip": close_tip})

	var hp := float(pinned_data.get("hp", 0))
	var mx := maxf(1.0, float(pinned_data.get("maxHp", 1)))
	var sh_max := float(pinned_data.get("shMax", 0))
	var name_right := close_rect.position.x - px(10)
	var regen_tag := str(pinned_data.get("regen_tag", ""))
	if regen_tag != "":
		var rcol := REASSEMBLE_COL if bool(pinned_data.get("reassembly", false)) and int(pinned_data.get("hull_regen", 0)) <= 0 else REGEN_COL
		var rb_h := _pill_h()
		var rb_w := ceilf(_width(regen_tag, f_num, 17.0) + px(PILL_PAD) * 2.0)
		var rb_x := floorf(close_rect.position.x - px(8) - rb_w)
		if rb_x - pad - px(10) >= px(120):
			regen_badge = Rect2(rb_x, roundf(y + (px(36) - rb_h) * 0.5), rb_w, rb_h)
			_add_item(regen_badge.position.x + px(PILL_PAD), regen_badge.position.y + roundf((rb_h - _text_h(f_num, 17.0)) * 0.5),
				regen_tag, f_num, 17.0, rcol, "regen_badge")
			var rtip := str(pinned_data.get("regen_tip", ""))
			hits.append({"r": regen_badge, "act": "", "arg": null, "tip": rtip if rtip != "" else regen_tag})
			name_right = regen_badge.position.x - px(10)
	var name_w := maxf(px(120), name_right - pad)
	var raw_nm := str(pinned_data.get("name", ""))
	var nm := raw_nm.to_upper()
	var name_col := HUNTER if bool(pinned_data.get("hunter", false)) else TEXT
	var name_fs := 30.0
	while name_fs > 28.0 and _width(nm, f_name, name_fs) > name_w:
		name_fs -= 1.0
	if _width(nm, f_name, name_fs) <= name_w:
		_add_item(pad, y, nm, f_name, name_fs, name_col, "name")
	else:
		var med_fs := 21.0
		while med_fs > 17.0 and _width(raw_nm, f_med, med_fs) > name_w:
			med_fs -= 1.0
		var ny_med := y + roundf((px(36) - _text_h(f_med, med_fs)) * 0.5)
		_add_item(pad, ny_med, _trim(raw_nm, f_med, med_fs, name_w), f_med, med_fs, name_col, "name")
	hits.append({"r": Rect2(pad, y, name_w, px(38)), "act": "", "arg": null, "tip": str(pinned_data.get("trait", "")) if pinned_data.get("trait", "") != "" else _header_tip()})

	y += px(46)

	var is_enemy := str(pinned_data.get("side", "enemy")) == "enemy"
	var bearing := int(pinned_data.get("bearing", 0))
	forecast = forecast_for(pinned_data) if is_enemy and bearing > 0 else {}

	# --- Issue 4030 R3 (Option 1B): one ship frame holds the shield, the hull and every section's HP. The shield curve and
	# its SH pill ride above the silhouette (skipped with no shield), each PROW | MID | ENG slice carries its own HP, and
	# the HULL pill sits in the frame's bottom edge. No separate stat bars below.
	var has_sh := sh_max > 0.0
	var pill_h := _pill_h()
	var well_top := y
	var doll_top := well_top + (px(WELL_SH_BAND) if has_sh else px(8))
	_doll_rect = Rect2(pad + px(8), doll_top, inner_w - px(16), px(80 if _compact_well else WELL_DOLL))
	var hull_y := _doll_rect.end.y + px(4)
	_well_rect = Rect2(pad, well_top, inner_w, hull_y + pill_h + px(8) - well_top)

	var called: Dictionary = pinned_data.get("called", {})
	var secs_arr: Array = pinned_data.get("sections", [])
	var called_map := {}
	for co in called.get("secs", []):
		called_map[str(co.get("id", ""))] = co
	var can_call := is_enemy and not called.is_empty() and bool(pinned_data.get("can_call", true))

	var code := str(pinned_data.get("code", ""))
	var dlay := _compute_doll_layout(_doll_rect, code)
	var doll: Dictionary = dlay["doll"]
	var img_r: Rect2 = dlay["img_r"]
	var hull_r: Rect2 = dlay["hull_r"]
	paper_doll_hull_rect = hull_r

	if has_sh:
		var sh_pill := _layout_stat_pill("sh", Vector2(_well_rect.get_center().x, well_top + px(6)), true, hp, mx, sh_max)
		var left := maxf(_well_rect.position.x + px(12), minf(img_r.position.x, hull_r.position.x) - px(4))
		var right := minf(_well_rect.end.x - px(12), maxf(img_r.end.x, hull_r.end.x) + px(4))
		var m_sh: Dictionary = meters[meters.size() - 1]
		m_sh["curve"] = _shield_curve(left, right, sh_pill.get_center().y, doll_top + px(12))

	var zrects: Dictionary = doll.get("zone_rects", {})
	var zcenters: Dictionary = doll.get("zone_centers", {})
	var zsolid: Dictionary = doll.get("zone_solid", {})
	var picked_sec := str(called.get("sec", ""))
	var sec_lh := _text_h(f_med, 17.0)
	var num_h := _text_h(f_num, 17.0)
	for i in 3:
		var zk: String = Sections.KEYS[i]
		var zr: Rect2
		if zrects.has(zk):
			var zf: Rect2 = zrects[zk]
			zr = Rect2(
				img_r.position.x + img_r.size.x * zf.position.x,
				img_r.position.y + img_r.size.y * zf.position.y,
				img_r.size.x * zf.size.x,
				img_r.size.y * zf.size.y)
		else:
			var zw := hull_r.size.x / 3.0
			zr = Rect2(hull_r.position.x + zw * i, hull_r.position.y, zw, hull_r.size.y)
		section_rects[zk] = zr
		var sinfo: Dictionary = secs_arr[i] if i < secs_arr.size() else {}
		var lost := bool(sinfo.get("lost", false))
		var frac := clampf(float(sinfo.get("fraction", 1.0)), 0.0, 1.0)
		var ok := bool(called_map.get(zk, {}).get("ok", not lost))
		var clickable := can_call and ok and not lost
		var lab := zk.to_upper()
		# Issue 4030 R3: the section's HP sits in its own slice: its figure alone ("35"), hp/max on the called section
		# ("30/54"), 0 once lost.
		var num := ""
		if sinfo.has("hp") and sinfo.has("max"):
			var shp_i := 0 if lost else int(sinfo["hp"])
			num = ("%d/%d" % [shp_i, int(sinfo["max"])]) if picked_sec == zk and not lost else "%d" % shp_i
		var lw := _width(lab, f_med, 17.0)
		var nw := _width(num, f_num, 17.0) if num != "" else 0.0
		var stacked := num != "" and sec_lh + num_h + px(2) <= hull_r.size.y
		var bw := maxf(lw, nw) if stacked else (lw + (px(6) + nw if num != "" else 0.0))
		var bh := (sec_lh + num_h) if stacked else maxf(sec_lh, num_h if num != "" else 0.0)
		var center_pt := zr.get_center()
		if zcenters.has(zk):
			var zc: Vector2 = zcenters[zk]
			center_pt = Vector2(img_r.position.x + img_r.size.x * zc.x, img_r.position.y + img_r.size.y * zc.y)
		# Clamp the block strictly inside its hull zone and inside the outer hull outline (never overhanging!). Issue
		# 3370 run 5 (Neon r4 note 1): 6 px clear of the outline, so a tapering prow never touches the first letter.
		var min_bx := maxf(hull_r.position.x + px(6), zr.position.x + px(4))
		var max_bx := minf(hull_r.end.x - bw - px(6), zr.end.x - bw - px(4))
		var bx := roundf(clampf(center_pt.x - bw * 0.5, min_bx, maxf(min_bx, max_bx)))
		var min_by := hull_r.position.y + px(1)
		var max_by := hull_r.end.y - bh - px(1)
		var by := roundf(clampf(center_pt.y - bh * 0.5, min_by, maxf(min_by, max_by)))

		# A word that cannot sit in its zone with that room gets its dark plate, so it never rides a silhouette edge.
		var roomy := bw + px(12) <= zr.size.x
		var use_plate := lost or picked_sec == zk or not bool(zsolid.get(zk, false)) or not roomy
		var lcol: Color
		var lbg: Color
		if picked_sec == zk:
			lcol = EMBER
			lbg = H5.DECK_BASE
		elif use_plate:
			lcol = TEXT
			lbg = H5.DECK_BASE
		else:
			lcol = H5.SEC_INK
			lbg = H5.SEC_INTACT if frac >= 0.999 else H5.SEC_DAMAGED_BG.lerp(H5.SEC_DAMAGED, clampf(frac, 0.2, 1.0))
		if stacked:
			_add_item(roundf(bx + (bw - lw) * 0.5), by, lab, f_med, 17.0, lcol, "section", lbg, use_plate)
			_add_item(roundf(bx + (bw - nw) * 0.5), by + roundf(sec_lh), num, f_num, 17.0, lcol, "section_hp", lbg, use_plate)
		else:
			_add_item(bx, by + roundf((bh - sec_lh) * 0.5), lab, f_med, 17.0, lcol, "section", lbg, use_plate)
			if num != "":
				_add_item(bx + lw + px(6), by + roundf((bh - num_h) * 0.5), num, f_num, 17.0, lcol, "section_hp", lbg, use_plate)
		var tip := _section_tip(zk, sinfo, called, ok)
		hits.append({"r": zr, "act": "called" if clickable else "", "arg": zk, "tip": tip})

	var hull_pill := _layout_stat_pill("hull", Vector2(_well_rect.position.x + px(8), hull_y), false, hp, mx, sh_max)

	# Issue 4073 (Ryan's Playtest 4: "fire without calling a shot"): aimed with no section called, one quiet line at the
	# frame's bottom right says the whole hull is already the aim, so PROW | MID | ENG read as an option, never a step
	# before Fire. The longest form that fits beside the HULL pill; else a short line under the frame.
	var cue_below := ""
	if can_call and picked_sec == "":
		var cue_tip := "Hull hits can land anywhere on the ship. Called shots are optional.\nClick PROW, MID or ENG to aim hull hits there (-%d%% aim, +%d%% crit)." % [
			int(called.get("aim", 0)), int(called.get("crit", 0))]
		var cue_right := _well_rect.end.x - px(10)
		var cue_room := cue_right - (hull_pill.end.x + px(16))
		var placed := false
		for cue: String in CALL_CUES:
			var cw := _width(cue, f_body, 17.0)
			if cw <= cue_room:
				call_cue_rect = Rect2(roundf(cue_right - cw), hull_y, ceilf(cw), pill_h)
				_add_item(call_cue_rect.position.x, hull_y + roundf((pill_h - _text_h(f_body, 17.0)) * 0.5), cue, f_body, 17.0, TEXT2, "call_cue")
				hits.append({"r": call_cue_rect, "act": "", "arg": null, "tip": cue_tip})
				placed = true
				break
		if not placed:
			cue_below = cue_tip

	# Issue 4030 R3 (Ryan: never a stray "+15% crit" in the corner): the called shot's crit bonus is one compact badge flush
	# on the orange bracket of the section it picks; the aim cost and the rest are its tip.
	if picked_sec != "" and not called.is_empty() and section_rects.has(picked_sec):
		var sec_idx := Sections.KEYS.find(picked_sec)
		var picked_info: Dictionary = secs_arr[sec_idx] if sec_idx >= 0 and sec_idx < secs_arr.size() else {}
		var called_label := picked_sec.to_upper()
		if picked_info.has("hp") and picked_info.has("max") and int(picked_info["max"]) > 0:
			called_label = "%s %d/%d" % [picked_sec.to_upper(), int(picked_info["hp"]), int(picked_info["max"])]
		var crit_txt := "+%d%% crit" % int(called.get("crit", 0))
		var bsz := Vector2(ceilf(_width(crit_txt, f_num, 17.0) + px(PILL_PAD) * 2.0), pill_h)
		var bracket: Rect2 = Rect2(section_rects[picked_sec]).grow(px(2)).intersection(_well_rect)
		crit_badge = _place_crit_badge(bracket, bsz)
		_add_item(crit_badge.position.x + px(PILL_PAD), crit_badge.position.y + roundf((pill_h - _text_h(f_num, 17.0)) * 0.5),
			crit_txt, f_num, 17.0, EMBER, "called_mod")
		hits.append({"r": crit_badge, "act": "", "arg": null,
			"tip": "%s: hull hits aim here, +%d%% crit. The -%d%% aim is already in every hit chance." % [
				called_label, int(called.get("crit", 0)), int(called.get("aim", 0))]})

	y = _well_rect.end.y + px(8)
	if cue_below != "":
		var full: String = _trim(CALL_CUES[0], f_body, 17.0, inner_w)
		call_cue_rect = Rect2(pad, y, ceilf(_width(full, f_body, 17.0)), ceilf(_text_h(f_body, 17.0)))
		_add_item(pad, y, full, f_body, 17.0, TEXT2, "call_cue")
		hits.append({"r": call_cue_rect, "act": "", "arg": null, "tip": cue_below})
		y += ceilf(_text_h(f_body, 17.0)) + px(4)

	var burn_line := str(pinned_data.get("burn_line", ""))
	if burn_line != "":
		_add_item(pad, y + px(2), _trim(burn_line, f_med, 17.0, inner_w), f_med, 17.0, TEXT2)
		y += ceilf(_text_h(f_med, 17.0)) + px(4)

	# --- Weapon rows: bearing guns plus any bearing gun toggled out of the current volley (issue 4128).
	# Clicking a bearing or excluded weapon row toggles it in or out of the aimed volley.
	var wodds: Array = pinned_data.get("weapon_odds", [])
	var row_h := px(ROW_H)
	var pct_right := pad + inner_w
	var idle := PackedStringArray()
	var can_toggle := is_enemy and has_fire_plan() and burn_line == ""
	var ready_rows := 0
	var shown_rows := 0
	for wo: Dictionary in wodds:
		var is_ready := bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0))
		var is_excl := can_toggle and bool(wo.get("excluded", false))
		if is_ready:
			ready_rows += 1
		if is_ready or is_excl:
			shown_rows += 1
	if shown_rows > 0:
		y = _add_rule(y)
	var icon_sz := px(T3.MARK_SIZE)
	for wo: Dictionary in wodds:
		var wlabel := str(wo.get("name", ""))
		var arc := str(wo.get("arc", ""))
		var arc_tip := ("\nArc: %s." % arc) if arc != "" else ""
		var wi := int(wo.get("i", -1))
		var is_ready := bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0))
		var is_excl := can_toggle and bool(wo.get("excluded", false))
		if not is_ready and not is_excl:
			idle.append("%s: %s.%s" % [wlabel, str(wo.get("reason", "Cannot fire")), arc_tip])
			continue
		if is_excl:
			var ny_off := y + roundf((row_h - _text_h(f_med, 17.0)) * 0.5)
			var off_w := _width("OFF", f_med, 17.0)
			var name_room_off := maxf(px(120), inner_w - off_w - px(20))
			_add_item(pad, ny_off, _trim(wlabel, f_med, 17.0, name_room_off), f_med, 17.0, TEXT2, "weapon_off")
			_add_right(pct_right, ny_off, "OFF", f_med, 17.0, TEXT2, "weapon_off")
			hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "toggle_weapon", "arg": wi,
				"tip": "%s: removed from this volley.\nClick to add back to volley.%s" % [wlabel, arc_tip]})
			y += row_h
			continue
		if wo.get("folded", false):
			var label := HudModel.FOLD_NOTE
			var note := str(wo.get("why", label))
			var room := inner_w - _width(label, f_med, 17.0) - px(12)
			var top := y + roundf((row_h - _text_h(f_med, 17.0)) * 0.5)
			_add_item(pad, top, _trim(wlabel, f_med, 17.0, room), f_med, 17.0, TEXT, "weapon")
			_add_right(pct_right, top, label, f_med, 17.0, TEXT, "weapon_pct")
			var instruction := "\nClick to remove from volley." if can_toggle else ""
			hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "toggle_weapon" if can_toggle else "", "arg": wi,
				"tip": wlabel + ": " + note + instruction + arc_tip})
			y += row_h
			continue
		var hit_v := int(wo.get("hit", 0))
		var pct_str := "%d%%" % hit_v
		var is_best := bool(wo.get("best", false)) or bool(wo.get("armed", false))
		var traits: Array[Dictionary] = []
		if is_enemy and StringName(str(wo.get("sh_mark", ""))) == T3.MARK_FULL and float(pinned_data.get("shp", 0)) > 0.0:
			traits.append({"kind": "shield_pierce", "word": "Pierces shields", "why": str(wo.get("sh_tip", ""))})
		if is_enemy and StringName(str(wo.get("arm_mark", ""))) == T3.MARK_FULL and int(pinned_data.get("arm", 0)) >= 20:
			traits.append({"kind": "armor_pierce", "word": "Ignores armour", "why": str(wo.get("arm_tip", ""))})
		var icons_w := (px(10) + traits.size() * icon_sz + (traits.size() - 1) * px(4)) if not traits.is_empty() else 0.0
		var name_room := maxf(px(120), inner_w - _width(pct_str, f_num, FIG) - px(20) - icons_w)
		var ny := y + roundf((row_h - _text_h(f_med, 17.0)) * 0.5)
		var nw := _add_item(pad, ny, _trim(wlabel, f_med, 17.0, name_room), f_med, 17.0, TEXT, "weapon")
		_add_right(pct_right, y + roundf((row_h - _text_h(f_num, FIG)) * 0.5), pct_str, f_num, FIG, EMBER if is_best else TEXT, "weapon_pct")
		var tip_w := "%s: %d%% to hit" % [wlabel, hit_v]
		if wo.has("shots") and wo.has("dmg_mult"):
			tip_w += ", %d×%d" % [wo.shots, wo.dmg_mult]
		tip_w += " (about %d damage)." % int(wo.get("dmg", 0))
		if is_enemy:
			tip_w += _mark_tip(wo)
		var why_txt := str(wo.get("why", ""))
		if why_txt != "":
			tip_w += "\n" + why_txt
		var equation := str(wo.get("equation", ""))
		if equation != "": tip_w += "\n" + equation
		if can_toggle and wi >= 0:
			tip_w += "\nClick to remove from volley."
		hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "toggle_weapon" if (can_toggle and wi >= 0) else "", "arg": wi, "tip": tip_w + arc_tip})
		var ix := pad + nw + px(10)
		for tr: Dictionary in traits:
			var ir := Rect2(roundf(ix), roundf(y + (row_h - icon_sz) * 0.5), icon_sz, icon_sz)
			trait_icons.append({"r": ir, "kind": tr.kind})
			hits.append({"r": ir.grow(px(3)), "act": "", "arg": null,
				"tip": "%s: %s%s" % [wlabel, tr.word, (" (" + str(tr.why).trim_suffix(".") + ").") if str(tr.why) != "" else "."]})
			ix += icon_sz + px(4)
		y += row_h

	# --- Bottom Strip: Expected volley damage (when guns bear) OR LOS warning badge (when blocked)
	var los_blocked := bool(pinned_data.get("los_blocked", false))
	var los_text := str(pinned_data.get("los_text", ""))
	var idle_tip := ("\nNot firing:\n" + "\n".join(idle)) if not idle.is_empty() else ""
	if is_enemy and bearing > 0:
		# Issue 3999 (R177): the total only. Its shield and hull split is on the SH and HULL pills and in this line's tip.
		var exp_sh := int(pinned_data.get("exp_shields", 0))
		var exp_hl := int(pinned_data.get("exp_hull", 0))
		var total_dmg := exp_sh + exp_hl
		y = _add_rule(y)
		# Issue 4030 R2: the label left, the total in the figure column under the hit chances.
		_add_item(pad, y + roundf((row_h - _text_h(f_med, 17.0)) * 0.5), "EXPECTED VOLLEY", f_med, 17.0, TEXT2, "volley")
		_add_right(pad + inner_w, y + roundf((row_h - _text_h(f_num, FIG)) * 0.5), "%d" % total_dmg, f_num, FIG, TEXT, "volley")
		var split := ("%d to shields, %d to hull." % [exp_sh, exp_hl]) if exp_sh > 0 else ("All to hull." if exp_hl > 0 else "No direct damage expected.")
		hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "", "arg": null,
			"tip": "Expected volley: %d damage. %s\n%s%s" % [total_dmg, split, _header_tip(), idle_tip]})
		y += row_h

	# --- Issue 3999: RETURNS FIRE, only when this ship's own guns (ready on its next turn) reach where your ship will
	# stand (the ghost, else its hex): the warning shape and colour together, its best gun, hit chance and damage.
	var ret: Dictionary = pinned_data.get("returns", {})
	if is_enemy and not ret.is_empty():
		var ret_y := y + roundf((row_h - _text_h(f_med, 17.0)) * 0.5)
		var wx := pad + px(T3.MARK_SIZE) * 0.5
		warns.append(Vector2(roundf(wx), roundf(ret_y + _text_h(f_med, 17.0) * 0.5)))
		var lw := _add_item(pad + px(T3.MARK_SIZE) + px(8), ret_y, "RETURNS FIRE", f_med, 17.0, DMG, "returns")
		var fig := "%s %d%%" % [str(ret.get("gun", "")), int(ret.get("hit", 0))]
		if int(ret.get("dmg", 0)) > 0:
			fig += " · −%d" % int(ret.get("dmg", 0))
		var fig_room := inner_w - px(T3.MARK_SIZE) - px(8) - lw - px(14)
		_add_right(pad + inner_w, ret_y, _trim(fig, f_num, 17.0, fig_room), f_num, 17.0, TEXT, "returns")
		var more := int(ret.get("guns", 1))
		hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "", "arg": null,
			"tip": "Returns fire: on its next turn its %s can reach where your ship will stand: %d%% hit chance, about %d damage%s." % [
				str(ret.get("gun", "")), int(ret.get("hit", 0)), int(ret.get("dmg", 0)),
				(" and %d more gun%s bear" % [more - 1, "" if more == 2 else "s"]) if more > 1 else ""]})
		y += row_h
	if is_enemy and (los_blocked or ready_rows == 0):
		var warn_msg := los_text if los_text != "" else str(pinned_data.get("line", "No line of sight"))
		if warn_msg == "":
			warn_msg = "No line of sight"
		warn_msg = _strip_bb(warn_msg)
		var bar_h := px(30)
		y += px(6)
		_los_bar_rect = Rect2(pad, y, inner_w, bar_h)
		var text_x := _los_bar_rect.position.x + px(30)
		# Issue 3999 (R177, from Arm B): two words on the bar; the full reason (what blocks the line, or why no gun
		# bears, each gun's own reason) is the bar's tip.
		_add_item(text_x, _los_bar_rect.position.y + roundf((bar_h - _text_h(f_med, 17.0)) * 0.5),
			_trim("Line blocked" if los_blocked else "No shot", f_med, 17.0, inner_w - px(38)), f_med, 17.0, TEXT, "los", H5.LOS_BG)
		hits.append({"r": _los_bar_rect, "act": "", "arg": null, "tip": warn_msg + ("\n" + "\n".join(idle) if not idle.is_empty() else "")})
		y = _los_bar_rect.end.y + px(4)

	# Issue 4128 (#007): one primary Fire Confirm CTA per screen lives in the bottom-right Orders deck (ledger.gd).
	# The target card stays a clean, docked target breakdown + called-shot + weapon-toggle panel with zero duplicate Fire button.
	pinned_card.size = Vector2(w, ceilf(y + pad))


# Issue 4030 R2: a thin rule between the card's blocks (state, guns, outcome), with even room above and below.
func _add_rule(y: float) -> float:
	rules.append(roundf(y + px(6)))
	return y + px(12)


func _draw_pinned_card() -> void:
	if pinned_data.is_empty():
		return
	var r := Rect2(Vector2.ZERO, pinned_card.size)
	pinned_card.draw_style_box(H5.card_box(), r)

	var pad := px(12)
	var inner_w := r.size.x - pad * 2.0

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

	# Issue 4030 R3: the one ship frame. Silhouette and section damage, the shield curve over it, then the SH and HULL
	# pills and the crit badge on top.
	pinned_card.draw_style_box(H5.well_box(), _well_rect)
	_draw_paper_doll()
	for m: Dictionary in meters:
		if m.has("curve"):
			_paint_shield_curve(m.curve, float(m.now), float(m.after))
	for m: Dictionary in meters:
		var pr: Rect2 = m.pill
		_draw_plate(pr, Color(GLACIER, 0.55) if m.key == "sh" else Color(TEXT3, 0.6))
		if m.has("arrow"):
			_draw_arrow(m.arrow, T3.colour(&"text_quiet"))
	if crit_stem.size() >= 2:
		pinned_card.draw_polyline(crit_stem, Color(EMBER, 0.85), maxf(1.0, px(1)), false)
	if crit_badge.has_area():
		_draw_plate(crit_badge, EMBER)
	if regen_badge.has_area():
		var rcol := REASSEMBLE_COL if bool(pinned_data.get("reassembly", false)) and int(pinned_data.get("hull_regen", 0)) <= 0 else REGEN_COL
		_draw_plate(regen_badge, Color(rcol, 0.72))

	# Weapon trait icons beside the gun's name (issue 4030 R3: the icon stays, its words are the tip).
	for ti: Dictionary in trait_icons:
		var tex := _trait_tex(str(ti.kind))
		if tex != null:
			pinned_card.draw_texture_rect(tex, ti.r, false)

	# Issue 3999: the RETURNS FIRE warning shape.
	for wp: Vector2 in warns:
		T3.draw_warn(pinned_card, wp, k)

	# Issue 4030 R2: the block rules.
	for ry: float in rules:
		pinned_card.draw_line(Vector2(pad, ry), Vector2(pad + inner_w, ry), Color(TEXT3, 0.45), maxf(1.0, px(1)))

	# LOS warning strip background + icon.
	if _los_bar_rect.has_area():
		pinned_card.draw_style_box(H5.los_box(), _los_bar_rect)
		var warn_ic := H5.icon_tex("warn")
		if warn_ic != null:
			var ws := px(18)
			pinned_card.draw_texture_rect(warn_ic, Rect2(_los_bar_rect.position.x + px(8), _los_bar_rect.position.y + roundf((_los_bar_rect.size.y - ws) * 0.5), ws, ws), false, TEXT)

	# Subtle row hover cue on clickable weapon toggle rows.
	if _hover_hit >= 0 and _hover_hit < hits.size() and str(hits[_hover_hit].act) == "toggle_weapon":
		pinned_card.draw_rect(Rect2(hits[_hover_hit].r), Color(TEXT, 0.08), true)

	# Section label and HP inset plates (strictly inside hull outline when needed) + all text items.
	for it in items:
		var p := Vector2(float(it.x), float(it.y) + float(it.asc))
		var fs := _fpx(float(it.size))
		if str(it.role) in ["section", "section_hp"] and bool(it.get("plate", false)):
			var bg_r := Rect2(float(it.x) - px(3), float(it.y) - px(1), float(it.w) + px(6), float(it.h) + px(2))
			if paper_doll_hull_rect.has_area():
				bg_r = bg_r.intersection(paper_doll_hull_rect)
			if bg_r.has_area():
				pinned_card.draw_style_box(H5.section_plate_box(), bg_r)
		pinned_card.draw_string(it.f, p, it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, it.col)


# Issue 4030 R3: a stat pill's or the crit badge's square dark plate with a one pixel edge in its meaning's colour (never a
# rounded pill button, rule 9.2).
func _draw_plate(r: Rect2, edge: Color) -> void:
	pinned_card.draw_rect(r, H5.DECK_BASE, true)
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


func _on_pinned_gui_input(ev: InputEvent) -> void:
	if not pinned_card.visible:
		return
	if ev is InputEventMouseMotion:
		var idx := _hit_at(ev.position)
		if idx != _hover_hit:
			_hover_hit = idx
			var h: Dictionary = hits[idx] if idx >= 0 else {}
			pinned_card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if str(h.get("act", "")) != "" else Control.CURSOR_ARROW
			var tip_txt := str(h.get("tip", ""))
			hover_tip.emit(tip_txt, pinned_card.position + Rect2(h.get("r", Rect2())).position if tip_txt != "" else Vector2.ZERO)
			pinned_card.queue_redraw()
	elif ev is InputEventMouseButton:
		pinned_card.accept_event()
		if ev.button_index != MOUSE_BUTTON_LEFT:
			return
		var idx := _hit_at(ev.position)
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


func _header_tip() -> String:
	var hp := float(pinned_data.get("hp", 0))
	var mx := float(pinned_data.get("maxHp", 0))
	var cls := str(pinned_data.get("cls", ""))
	var s := "%s%s\nHull %s / %s" % [str(pinned_data.get("name", "")), (", " + cls) if cls != "" else "", Campaign.hull_text(hp), Campaign.hull_text(mx)]
	var def := str(pinned_data.get("defenses", ""))
	if def != "":
		s += ", " + def
	s += "."
	if float(pinned_data.get("shMax", 0)) > 0.0:
		var sh: Array = pinned_data.get("sh", [0, 0, 0, 0])
		var words := ["prow", "starboard", "rear", "port"]
		var parts := PackedStringArray()
		for i in mini(sh.size(), 4):
			parts.append("%s %d" % [words[i], int(sh[i])])
		s += "\nShield pool %d of %d. Sides catch: %s." % [int(pinned_data.get("shp", 0)), int(pinned_data.get("shMax", 0)), ", ".join(parts)]
	var rtip := str(pinned_data.get("regen_tip", ""))
	if rtip != "":
		s += "\n" + rtip
	if str(pinned_data.get("line", "")) != "":
		s += "\n" + _strip_bb(str(pinned_data.get("line", "")))
	return s


func _section_tip(zk: String, sinfo: Dictionary, called: Dictionary, ok: bool) -> String:
	var nice := str(pinned_data.get("section_names", {}).get(zk, {"prow": "Prow", "mid": "Midship", "eng": "Engines"}.get(zk, zk.to_upper())))
	var lost := bool(sinfo.get("lost", false))
	if lost:
		var loss := str(sinfo.get("loss", ""))
		return "%s: already destroyed.%s" % [nice, (" " + loss) if loss != "" else ""]
	var hp_line := ""
	if sinfo.has("hp") and sinfo.has("max"):
		hp_line = " (%d / %d hull)" % [int(sinfo["hp"]), int(sinfo["max"])]
	if called.is_empty() or not ok:
		return "%s%s." % [nice, hp_line]
	if called.get("sec") == zk:
		return "%s%s. Click %s again to aim at the hull." % [nice, hp_line, zk.to_upper()]
	return "%s%s: click to aim hull hits here (-%d%% aim, +%d%% crit)." % [nice, hp_line, int(called.get("aim", 0)), int(called.get("crit", 0))]


static var _bb_re: RegEx = null   # not GPU: compiled text pattern


static func _strip_bb(t: String) -> String:
	if _bb_re == null:
		_bb_re = RegEx.create_from_string("\\[[^\\]]*\\]")
	return _bb_re.sub(t, "", true).strip_edges()
