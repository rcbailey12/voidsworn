extends Control
## Tactical firing-arc and hex-range schematic for Shipyard R6 (issue #3352).
## Every cone angle is queried directly from godot/rules/rules.gd (_in_arc_angle and _wide_fixed_arc),
## and every range/optimal ring comes from Campaign.derive(ship)["weapons"] (tables.json).
## Zero hard-coded arc angles or weapon ranges.

const BattleAPI := preload("res://rules/battle_api.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")

# The bow points right, port up and starboard down, as in the bay, on the offer cards and in the battle's arc icons
# (issue 4299: the bench used to be the one place that faced left).
const BOW_SCREEN_RAD := 0.0

## Issue 4000 (Wave 2B, Option B): hovering a cone names its gun (the screen lights that armament row).
signal weapon_hovered(idx: int)

# The plan bay (issue 4760), sizes at scale 1.
const BAY_PAD := 12.0                 # bay edge to card, and card to card
const BAY_STEP := 6.0                 # between leaders that turn side by side
const BAY_LANE := 14.0                # between leaders that run side by side over the hull
const CARD_SIZE := Vector2(296.0, 112.0)
const CARD_SHORT := 52.0              # a card's height without its range strip
# The middle of each arc on the stand-in hull's outline, 0..1 on the picture. An all-round gun has no one side: amidships.
const ARC_PIN := {"F": Vector2(0.95, 0.5), "P": Vector2(0.5, 0.18), "S": Vector2(0.5, 0.82), "T": Vector2(0.5, 0.5)}

var k := 1.0
## Issue 4760: the big plan bay. The ship fills it and no words are drawn: pin_layout() gives each gun a card and pins instead.
var bay := false:
	set(v):
		bay = v
		queue_redraw()
var _rules = null
var _weapons: Array = []          # Array of normalized cone/ring records built from rules + derive()
var _overlaps: Array = []         # Array of computed Fore + Flank overlap wedges
var _key_ranges: Array[int] = []  # Sorted unique weapon ranges (e.g. [2, 5, 7])
var _max_hex := 7
var _ship_tex: Texture2D = null
var _ship_tex_flat := false           # it is the side silhouette, not a top-down render
var _shield_tex: Texture2D = null
var _is_two_hex := false
var _has_shield := false
var _highlight_idx := -1
var _hover_idx := -1
var _last_geometry := {}          # Exposed for headless rules verification
var _masks := {}                  # "arc:wide" -> PackedByteArray(360): 2 in the normal arc, 1 only in the swivel widening
# Issue 4000: the arc delta ghost. While a refit, a Mark upgrade or a Hull Broker offer is inspected, the proposed guns
# draw as cones, the current guns stay as a thin steel outline, gained reach is lit ember and lost reach is hatched, all on
# one hex scale. Cells are exact: one per whole degree (as arc_span probes rules.gd) per hex ring.
var _proposal := false
var _proposed: Array = []
var _proposed_max_hex := 0
var _proposed_tex: Texture2D = null
var _proposed_flat := false
var _proposed_shield := false     # the proposed ship carries shields (the Glacier ring follows it while inspected)
var _compare := true              # false: an offer stands alone (C Compare off), no outline and no ghost
var _delta := {}
var corner_note_h := 0.0:        # issue 4030 R3: room the yard's damage pill takes in the bottom-left corner
	set(v):
		corner_note_h = v
		queue_redraw()


func _ensure_rules():
	if _rules == null:
		_rules = BattleAPI.RulesScript.new()
	return _rules


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_PASS
	mouse_exited.connect(func() -> void: _set_hover(-1))


## Query rules.gd directly across [-180..179] degrees to obtain the exact firing arc span.
## Returns {"all_round": bool, "start_deg": float, "end_deg": float, "arc": String}.
static func arc_span_from_rules(rules, arc: String, chaser := false) -> Dictionary:
	return SYTheme.arc_span(rules, arc, chaser)   # one probe of rules.gd for the drawn cone and the hover words


func configure(C, ship: Dictionary, derived: Dictionary, scale_k: float, topdown_tex: Texture2D = null, flat_fallback := false, shield_tex: Texture2D = null) -> void:
	k = scale_k
	_ship_tex = topdown_tex
	_ship_tex_flat = flat_fallback
	_shield_tex = shield_tex
	if _shield_tex == null:
		var tmp_theme := SYTheme.new()
		_shield_tex = tmp_theme.shield_ring_texture()
	_highlight_idx = -1
	_hover_idx = -1
	_proposal = false
	_proposed.clear()
	_delta = {}
	var rules = _ensure_rules()
	var hull: Dictionary = C.HULLS[ship["tpl"]]
	var cls: String = str(hull.get("cls", ""))
	_is_two_hex = rules.TWO_HEX_CLS.has(cls)
	_has_shield = float(derived.get("shMax", 0.0)) > 0.0

	_overlaps.clear()
	_key_ranges.clear()
	_weapons = _records(C, derived)
	_max_hex = 2
	var seen_ranges := {}
	for w: Dictionary in _weapons:
		_max_hex = maxi(_max_hex, int(w["max_range"]))
		seen_ranges[int(w["max_range"])] = true

	for r_val in seen_ranges.keys():
		_key_ranges.append(int(r_val))
	_key_ranges.sort()

	# Compute exact angular overlaps between directional weapons on distinct arcs (e.g. Fore + Port, Fore + Starboard)
	var seen_ov := {}
	for i in _weapons.size():
		var a: Dictionary = _weapons[i]
		if a["all_round"]:
			continue
		for j in range(i + 1, _weapons.size()):
			var b: Dictionary = _weapons[j]
			if b["all_round"] or a["arc"] == b["arc"]:
				continue
			var ov_start := maxf(float(a["start_deg"]), float(b["start_deg"]))
			var ov_end := minf(float(a["end_deg"]), float(b["end_deg"]))
			if ov_end > ov_start + 0.5:
				var ov_range: int = mini(int(a["max_range"]), int(b["max_range"]))
				var key := "%d:%d:%d" % [int(round(ov_start)), int(round(ov_end)), ov_range]
				if not seen_ov.has(key):
					seen_ov[key] = true
					_overlaps.append({
						"start_deg": ov_start,
						"end_deg": ov_end,
						"max_range": ov_range,
						"arcs": [a["arc"], b["arc"]],
					})

	_rebuild_geometry()
	queue_redraw()


func set_highlight_weapon(idx: int) -> void:
	if _highlight_idx == idx:
		return
	_highlight_idx = idx
	queue_redraw()


func replace_ship_texture(old_tex: Texture2D, new_tex: Texture2D) -> void:
	if new_tex == null:
		return
	var changed := false
	if old_tex == null or _ship_tex == old_tex:
		_ship_tex = new_tex
		changed = true
	if old_tex != null and _proposed_tex == old_tex:
		_proposed_tex = new_tex
		changed = true
	if changed:
		queue_redraw()


func get_diagram_geometry() -> Dictionary:
	_rebuild_geometry()
	return _last_geometry.duplicate(true)


# One normalized record per gun, from Campaign.derive() and rules.gd. mask: one byte per whole degree off the bow
# (index deg + 180): 2 inside the normal arc, 1 only inside the Swivel Arc Mounts widening (reduced damage), 0 outside.
func _records(C, derived: Dictionary) -> Array:
	var rules = _ensure_rules()
	var fx: Dictionary = derived.get("fx", {}) if derived.get("fx") is Dictionary else {}
	var has_chaser: bool = C.jt(fx.get("chaser"))
	var long_aim: float = float(C.z0(fx.get("longAim")))
	var out := []
	var weapons: Array = derived.get("weapons", [])
	for i in weapons.size():
		var w: Dictionary = weapons[i]
		var arc := str(w.get("arc", "T"))
		var kind := str(w.get("k", "battery"))
		var wide := has_chaser and kind != "turret" and arc != "T"
		var span := arc_span_from_rules(rules, arc, wide)
		var r_hex: int = maxi(1, int(round(float(w.get("r", 1)))))
		var opt_hex: int = clampi(int(round(float(w.get("opt", r_hex)) + long_aim)), 1, r_hex)
		out.append({
			"index": i,
			"id": str(w.get("id", "")),
			"name": str(w.get("n", "Weapon")),
			"short_name": _short_weapon_name(str(w.get("n", "Weapon")), arc, kind),
			"arc": arc,
			"kind": kind,
			"all_round": bool(span["all_round"]),
			"start_deg": float(span["start_deg"]),
			"end_deg": float(span["end_deg"]),
			"max_range": r_hex,
			"opt_range": opt_hex,
			"chaser": wide,
			"mask": _arc_mask(arc, wide),
		})
	return out


func _arc_mask(arc: String, wide: bool) -> PackedByteArray:
	var key := "%s:%d" % [arc, int(wide)]
	if _masks.has(key):
		return _masks[key]
	var rules = _ensure_rules()
	var m := PackedByteArray()
	m.resize(360)
	for deg in range(-180, 180):
		var v := 0
		if arc == "T" or rules._in_arc_angle(float(deg), arc):
			v = 2
		elif wide and rules._wide_fixed_arc(float(deg), arc):
			v = 1
		m[deg + 180] = v
	_masks[key] = m
	return m


# Coverage on rings 1..max_hex: per cell the best effect any gun reaching that ring has there (2 full, 1 reduced).
static func _cover(records: Array, max_hex: int) -> PackedByteArray:
	var cov := PackedByteArray()
	cov.resize(max_hex * 360)
	for w: Dictionary in records:
		var m: PackedByteArray = w["mask"]
		for r in mini(int(w["max_range"]), max_hex):
			var base := r * 360
			for d in 360:
				if m[d] > cov[base + d]:
					cov[base + d] = m[d]
	return cov


## Inspect a proposed ship (a refit, a Mark upgrade or a Hull Broker offer) against the configured one. Read-only.
func set_proposal(C, derived_after: Dictionary, proposed_tex: Texture2D = null, flat := false, compare := true) -> void:
	_proposal = true
	_compare = compare
	_proposed = _records(C, derived_after)
	_proposed_max_hex = 2
	for w: Dictionary in _proposed:
		_proposed_max_hex = maxi(_proposed_max_hex, int(w["max_range"]))
	_proposed_tex = proposed_tex
	_proposed_flat = flat
	_proposed_shield = float(derived_after.get("shMax", 0.0)) > 0.0
	_compute_delta()
	_set_hover(-1)
	_rebuild_geometry()
	queue_redraw()


func clear_proposal() -> void:
	if not _proposal:
		return
	_proposal = false
	_proposed.clear()
	_proposed_tex = null
	_delta = {}
	_rebuild_geometry()
	queue_redraw()


func has_proposal() -> bool:
	return _proposal


func _scale_hex() -> int:
	return maxi(_max_hex, _proposed_max_hex) if _proposal else _max_hex


func _compute_delta() -> void:
	var m := maxi(_max_hex, _proposed_max_hex)
	if not _compare:
		_delta = {"max_hex": m, "compare": false, "paired": false, "gained": [], "lost": [], "reduced": [],
			"gained_cells": PackedInt32Array(), "lost_cells": PackedInt32Array(), "reduced_cells": PackedInt32Array()}
		return
	# Same guns on both sides (a refit or a Mark upgrade): each gun against itself, so a broadside that swivels wider
	# shows its new reach even where a turret already covers. Different guns (another hull): the fleet-eye union.
	var paired := _paired()
	var pairs := []
	if paired:
		for i in _weapons.size():
			pairs.append([_cover([_weapons[i]], m), _cover([_proposed[i]], m)])
	else:
		pairs.append([_cover(_weapons, m), _cover(_proposed, m)])
	var gained := PackedByteArray()
	var lost := PackedByteArray()
	var reduced := PackedByteArray()
	for arr in [gained, lost, reduced]:
		arr.resize(m * 360)
	for pair: Array in pairs:
		var was: PackedByteArray = pair[0]
		var now: PackedByteArray = pair[1]
		for i in m * 360:
			if now[i] > 0 and was[i] == 0:
				gained[i] = 1
			elif was[i] > 0 and now[i] == 0:
				lost[i] = 1
			if now[i] == 1:
				reduced[i] = 1
	_delta = {"max_hex": m, "compare": true, "paired": paired, "gained": _bands(gained, m), "lost": _bands(lost, m),
		"reduced": _bands(reduced, m), "gained_cells": _codes(gained), "lost_cells": _codes(lost), "reduced_cells": _codes(reduced)}


func _paired() -> bool:
	if _weapons.size() != _proposed.size():
		return false
	for i in _weapons.size():
		if _weapons[i]["id"] != _proposed[i]["id"] or _weapons[i]["arc"] != _proposed[i]["arc"]:
			return false
	return true


# Set cells as ring * 1000 + (deg + 180), ring from 1.
static func _codes(cells: PackedByteArray) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in cells.size():
		if cells[i] != 0:
			out.append((i / 360 + 1) * 1000 + i % 360)
	return out


# Runs of set cells on each ring (a run may wrap through the stern), merged across neighbouring rings that share the
# same run: {"from": first degree, "to": last degree (past 179 when it wraps), "r_lo": first ring, "r_hi": last ring}.
static func _bands(cells: PackedByteArray, max_hex: int) -> Array:
	var open := {}
	var out := []
	for r in range(1, max_hex + 1):
		var runs := []
		var base := (r - 1) * 360
		var d := 0
		while d < 360:
			if cells[base + d] == 0:
				d += 1
				continue
			var start := d
			while d < 360 and cells[base + d] != 0:
				d += 1
			runs.append([start, d - 1])
		if runs.size() >= 2 and runs[0][0] == 0 and runs[runs.size() - 1][1] == 359:
			var tail: Array = runs.pop_back()
			runs[0] = [tail[0], runs[0][1] + 360]   # one run through the stern
		var still := {}
		for run in runs:
			var key := "%d:%d" % [run[0], run[1]]
			if open.has(key):
				open[key]["r_hi"] = r
			else:
				open[key] = {"from": int(run[0]) - 180, "to": int(run[1]) - 180, "r_lo": r, "r_hi": r}
			still[key] = true
		for key in open.keys():
			if not still.has(key):
				out.append(open[key])
				open.erase(key)
	for key in open.keys():
		out.append(open[key])
	return out


## The arc delta of the inspected proposal (empty when none): bands to draw and the exact cell sets behind them.
func get_delta_geometry() -> Dictionary:
	if not _proposal:
		return {}
	var out := _delta.duplicate(true)
	out["baseline"] = _weapons.map(func(w): return {"index": w["index"], "arc": w["arc"], "all_round": w["all_round"],
		"start_deg": w["start_deg"], "end_deg": w["end_deg"], "max_range": w["max_range"]})
	out["proposed"] = _proposed.map(func(w): return {"index": w["index"], "arc": w["arc"], "all_round": w["all_round"],
		"start_deg": w["start_deg"], "end_deg": w["end_deg"], "max_range": w["max_range"], "chaser": w["chaser"]})
	out["px_per_hex"] = float(_compute_layout()["px_per_hex"])
	return out


## The gun whose cone holds a point (local px): the shortest reach that covers it, a directional cone before an
## all-round ring on a tie. -1 over the hull or outside every cone.
func weapon_at(pos: Vector2) -> int:
	var lay := _compute_layout()
	var v: Vector2 = pos - lay["center"]
	var pxh: float = lay["px_per_hex"]
	var ship_box := _compute_ship_box(pxh, lay["max_radius"])
	if absf(v.x) <= ship_box.x * 0.5 and absf(v.y) <= ship_box.y * 0.5:
		return -1
	var ring := int(ceil(v.length() / maxf(1.0, pxh)))
	if ring < 1 or ring > _max_hex:
		return -1
	var deg := int(round(wrapf(rad_to_deg(v.angle() - BOW_SCREEN_RAD), -180.0, 180.0)))
	deg = clampi(deg, -180, 179)
	var best := -1
	var best_r := 1 << 20
	var best_round := true
	for w: Dictionary in _weapons:
		if int(w["max_range"]) < ring or (w["mask"] as PackedByteArray)[deg + 180] == 0:
			continue
		var r := int(w["max_range"])
		var all_round: bool = w["all_round"]
		if r < best_r or (r == best_r and best_round and not all_round):
			best = int(w["index"])
			best_r = r
			best_round = all_round
	return best


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and not _proposal:
		_set_hover(weapon_at((event as InputEventMouseMotion).position))


func _set_hover(idx: int) -> void:
	if idx == _hover_idx:
		return
	_hover_idx = idx
	weapon_hovered.emit(idx)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_rebuild_geometry()
		queue_redraw()


func _compute_layout() -> Dictionary:
	var w := size.x if size.x > 4.0 else custom_minimum_size.x
	var h := size.y if size.y > 4.0 else custom_minimum_size.y
	if w <= 4.0:
		w = float(Kit.px(440.0, k))
	if h <= 4.0:
		h = float(Kit.px(250.0, k))
	# The callouts stand on the right, off the bow; the ring numbers run out astern, on the left.
	var left_pad := float(Kit.px(28.0, k))
	var right_pad := minf(w * 0.34, float(Kit.px(154.0, k)))
	var top_pad := float(Kit.px(12.0, k))
	var bot_pad := float(Kit.px(14.0, k))
	var avail_w := maxf(60.0, w - left_pad - right_pad)
	var avail_h := maxf(60.0, h - top_pad - bot_pad)
	var r_max := minf(avail_h * 0.49, avail_w * 0.49)
	var cx := left_pad + avail_w * 0.52
	var cy := top_pad + avail_h * 0.50
	if bay:
		cx = _bay_rect(w, h).get_center().x
		cy = h * 0.5
		r_max = maxf(30.0, minf(cx, cy) - float(Kit.px(BAY_PAD, k)))
	var px_per_hex := r_max / float(maxi(1, _scale_hex()))
	return {
		"width": w,
		"height": h,
		"center": Vector2(cx, cy),
		"max_radius": r_max,
		"max_hex": _scale_hex(),
		"px_per_hex": px_per_hex,
	}


func _bay_rect(w: float, h: float) -> Rect2:
	return bay_ship(Vector2(w, h), _weapons.any(func(g: Dictionary) -> bool: return not g["arc"] in ["P", "S"]), k)


func _compute_ship_box(px_per_hex: float, r_max: float) -> Vector2:
	if bay:
		var lay := _compute_layout()
		return _bay_rect(lay["width"], lay["height"]).size
	# Match Shipyard R6 concept proportions (~60x26 px at 1080p) while staying framed inside any 2-hex flak ring.
	var target_w := clampf(r_max * (0.58 if _is_two_hex else 0.54), float(Kit.px(54.0, k)), float(Kit.px(70.0, k)))
	for w: Dictionary in _weapons:
		if w["all_round"]:
			var pd_diam := float(w["max_range"]) * px_per_hex * 1.88
			target_w = minf(target_w, maxf(float(Kit.px(48.0, k)), pd_diam))
	var target_h := target_w * 0.50
	return Vector2(target_w, target_h)


func _rebuild_geometry() -> void:
	var lay := _compute_layout()
	var px_per_hex: float = lay["px_per_hex"]
	var r_max: float = lay["max_radius"]
	var ship_box := _compute_ship_box(px_per_hex, r_max)
	var drawn_weapons := []
	for w: Dictionary in _weapons:
		var item := w.duplicate()
		item["radius_px"] = float(w["max_range"]) * px_per_hex
		item["opt_radius_px"] = float(w["opt_range"]) * px_per_hex
		drawn_weapons.append(item)
	var drawn_overlaps := []
	for ov: Dictionary in _overlaps:
		var o := ov.duplicate()
		o["radius_px"] = float(ov["max_range"]) * px_per_hex
		drawn_overlaps.append(o)
	var rings := []
	for h_i in range(1, _scale_hex() + 1):
		rings.append({
			"hex": h_i,
			"radius_px": float(h_i) * px_per_hex,
			"is_key": h_i in _key_ranges,
		})
	_last_geometry = {
		"center": lay["center"],
		"max_hex": _scale_hex(),
		"px_per_hex": px_per_hex,
		"key_ranges": _key_ranges.duplicate(),
		"rings": rings,
		"weapons": drawn_weapons,
		"overlaps": drawn_overlaps,
		"ship_draw_size": ship_box,
		"nominal_two_hex": _is_two_hex,
		"shield_ring_authored": _has_shield and _shield_tex != null,
	}


func _draw() -> void:
	var lay := _compute_layout()
	var center: Vector2 = lay["center"]
	var px_per_hex: float = lay["px_per_hex"]
	var r_max: float = lay["max_radius"]
	var stroke := maxf(1.0, float(Kit.px(1.2, k)))
	var stroke_hi := maxf(1.5, float(Kit.px(1.8, k)))

	# 1. Faint concentric hex rings on one shared scale
	for h_i in range(1, _scale_hex() + 1):
		var rad := float(h_i) * px_per_hex
		var is_key := h_i in _key_ranges
		var col := SYTheme.HEX_RING_KEY if is_key else SYTheme.HEX_RING
		draw_arc(center, rad, 0.0, TAU, 72, col, stroke if is_key else maxf(1.0, stroke * 0.75), true)

	# 2. Directional weapon firing cones (one clean cone per weapon from rules.gd _in_arc_angle)
	var ship_box := _compute_ship_box(px_per_hex, r_max)
	var inner_r := minf(ship_box.x * 0.36, maxf(float(Kit.px(16.0, k)), px_per_hex * 1.40))
	# Issue 4000: while a proposal is inspected its guns are the cones; the current guns become the steel outline below.
	var guns: Array = _proposed if _proposal else _weapons
	for w: Dictionary in guns:
		if w["all_round"]:
			continue
		var hi := int(w["index"]) == _highlight_idx and not _proposal
		var rad := float(w["max_range"]) * px_per_hex
		var a0 := BOW_SCREEN_RAD + deg_to_rad(float(w["start_deg"]))
		var a1 := BOW_SCREEN_RAD + deg_to_rad(float(w["end_deg"]))
		var fill_col := Color(SYTheme.ARC_FILL, 0.62) if hi else SYTheme.ARC_FILL
		var edge_col := Color(SYTheme.ARC_OVERLAP_EDGE, 0.98) if hi else SYTheme.ARC_EDGE
		# A short-ranged cone never draws inside out: its inner edge stays within its own reach.
		_draw_sector(center, minf(inner_r, rad * 0.6), rad, a0, a1, fill_col, edge_col, stroke_hi if hi else stroke)
		var opt_hex := int(w["opt_range"])
		if opt_hex < int(w["max_range"]):
			var opt_r := float(opt_hex) * px_per_hex
			_draw_dashed_arc(center, opt_r, a0, a1, SYTheme.ARC_OPT_DASH, stroke_hi, 7.0, 5.0)

	# 3. Brighter warm-amber double layer for Fore + Flank overlap wedges (e.g. 30 to 60 deg)
	for ov: Dictionary in ([] if _proposal else _overlaps):
		var rad := float(ov["max_range"]) * px_per_hex
		var a0 := BOW_SCREEN_RAD + deg_to_rad(float(ov["start_deg"]))
		var a1 := BOW_SCREEN_RAD + deg_to_rad(float(ov["end_deg"]))
		_draw_sector(center, minf(inner_r, rad * 0.6), rad, a0, a1, SYTheme.ARC_OVERLAP_FILL, SYTheme.ARC_OVERLAP_EDGE, stroke_hi)

	# 4. All-round / point-defence flak rings (full 360 deg dashed ring clearing the hull)
	for w: Dictionary in guns:
		if not w["all_round"]:
			continue
		var hi := int(w["index"]) == _highlight_idx and not _proposal
		var rad := float(w["max_range"]) * px_per_hex
		draw_circle(center, rad, Color(SYTheme.FLAK_FILL, 0.22 if hi else 0.10))
		var edge := SYTheme.ARC_OVERLAP_EDGE if hi else SYTheme.FLAK_EDGE
		_draw_dashed_arc(center, rad, 0.0, TAU, edge, stroke_hi if hi else stroke, 6.0, 5.0)

	# 4b. Issue 4000, the arc delta ghost: lost reach hatched in steel, gained reach lit ember, the current guns as a thin
	# steel outline, and the kit's reduced-effect triangle on reach the Swivel Arc Mounts widening covers at reduced damage.
	if _proposal and _compare:
		_draw_delta(center, px_per_hex, inner_r)

	# 5. Center ship silhouette / top-down render + authored Glacier tactical shield perimeter texture
	var ship_len: float = ship_box.x
	var ship_h: float = ship_box.y
	if (_proposed_shield if _proposal else _has_shield) and _shield_tex != null:
		var ring_sz := Vector2(ship_len * 1.18, ship_h * 1.24)
		if bay:
			ring_sz.x = minf(ring_sz.x, (center.x - float(Kit.px(BAY_PAD, k))) * 2.0)   # inside the bay, clear of the cards
		draw_texture_rect(_shield_tex, Rect2(center - ring_sz * 0.5, ring_sz), false, Color.WHITE)
	if _proposal and _proposed_tex != null:
		# Hull to hull: the current hull stays as a dim ghost under the offer, both on one facing.
		if _compare:
			_draw_ship_center(center, ship_len, ship_h, _ship_tex, _ship_tex_flat, 0.32)
		_draw_ship_center(center, ship_len, ship_h, _proposed_tex, _proposed_flat)
	else:
		_draw_ship_center(center, ship_len, ship_h, _ship_tex, _ship_tex_flat)

	if bay:
		return   # the cards name the guns and their ranges

	# 6. Hex range labels astern, out along the left horizontal axis (e.g. 7  5  2)
	var mono := Kit.mono_font()
	var ring_fs := Kit.px(17.0, k)
	var next_end := center.x - ship_len * 0.54 - float(Kit.px(4.0, k))   # where the next label out has to end
	for h_i in _key_ranges:
		var text := str(h_i)
		var tw := mono.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, ring_fs).x
		var ring_x := center.x - float(h_i) * px_per_hex
		var rx := minf(next_end, ring_x - float(Kit.px(4.0, k))) - tw
		if rx < float(Kit.px(4.0, k)):
			rx = ring_x + float(Kit.px(4.0, k))
		var baseline := center.y + (mono.get_ascent(ring_fs) - mono.get_descent(ring_fs)) * 0.5
		draw_string(mono, Vector2(rx, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, ring_fs, SYTheme.TEXT2)
		next_end = rx - float(Kit.px(6.0, k))

	# 7. Crisp callout labels and leaders (17 px floor, dynamically derived from rules)
	_draw_callouts(lay, stroke, guns)


func _draw_delta(center: Vector2, px_per_hex: float, inner_r: float) -> void:
	var steel := T3.colour(&"edge_lit")
	var ember := T3.colour(&"act")
	var hair := maxf(1.0, float(Kit.px(T3.HAIRLINE, k)))
	for band: Dictionary in _delta.get("lost", []):
		var poly := _band_poly(center, band, px_per_hex, inner_r)
		if poly.size() >= 3:
			draw_colored_polygon(poly, Color(T3.colour(&"groove"), 0.55))
			T3.draw_hatch_poly(self, poly, Color(steel, 0.9), k)
			draw_polyline(_closed(poly), Color(steel, 0.85), hair, true)
	for band: Dictionary in _delta.get("gained", []):
		var poly := _band_poly(center, band, px_per_hex, inner_r)
		if poly.size() >= 3:
			draw_colored_polygon(poly, Color(ember, 0.42))
			draw_polyline(_closed(poly), ember, T3.wave_stroke(k), true)
	for w: Dictionary in _weapons:
		var rad := float(w["max_range"]) * px_per_hex
		if w["all_round"]:
			_draw_dashed_arc(center, rad, 0.0, TAU, steel, hair, 4.0, 4.0)
			continue
		var a0 := BOW_SCREEN_RAD + deg_to_rad(float(w["start_deg"]))
		var a1 := BOW_SCREEN_RAD + deg_to_rad(float(w["end_deg"]))
		var r_in := minf(inner_r, rad * 0.6)
		var outline := PackedVector2Array([center + Vector2(cos(a0), sin(a0)) * r_in])
		var steps := maxi(16, int(ceil(absf(a1 - a0) * 28.0)))
		for i in range(steps + 1):
			var a := lerpf(a0, a1, float(i) / float(steps))
			outline.append(center + Vector2(cos(a), sin(a)) * rad)
		outline.append(center + Vector2(cos(a1), sin(a1)) * r_in)
		draw_polyline(outline, Color(steel, 0.95), hair, true)
	# one reduced-effect mark per reduced band, at its outer middle, never under the 17 px glyph box
	for band: Dictionary in _delta.get("reduced", []):
		var mid := deg_to_rad((float(band["from"]) + float(band["to"])) * 0.5)
		var r_mid := (float(band["r_hi"]) - 0.5) * px_per_hex
		var at := center + Vector2(cos(BOW_SCREEN_RAD + mid), sin(BOW_SCREEN_RAD + mid)) * r_mid
		draw_circle(at, T3.MARK_SIZE * k * 0.62, Color(T3.colour(&"groove"), 0.86))
		T3.draw_mark(self, at, T3.MARK_PART, k)


# A band's polygon: the annular sector of its degree run (half a degree past each end, so neighbouring cells meet), from
# the inner edge of its first ring (the hull clearance on ring 1) to the outer edge of its last.
func _band_poly(center: Vector2, band: Dictionary, px_per_hex: float, inner_r: float) -> PackedVector2Array:
	var r_lo := int(band["r_lo"])
	var r_in := minf(inner_r, px_per_hex * 0.6) if r_lo <= 1 else float(r_lo - 1) * px_per_hex
	var r_out := float(band["r_hi"]) * px_per_hex
	var a0 := BOW_SCREEN_RAD + deg_to_rad(float(band["from"]) - 0.5)
	var a1 := BOW_SCREEN_RAD + deg_to_rad(float(band["to"]) + 0.5)
	var steps := maxi(4, int(ceil(absf(a1 - a0) * 28.0)))
	var pts := PackedVector2Array()
	for i in range(steps + 1):
		var a := lerpf(a0, a1, float(i) / float(steps))
		pts.append(center + Vector2(cos(a), sin(a)) * r_out)
	for i in range(steps, -1, -1):
		var a := lerpf(a0, a1, float(i) / float(steps))
		pts.append(center + Vector2(cos(a), sin(a)) * r_in)
	return pts


static func _closed(poly: PackedVector2Array) -> PackedVector2Array:
	var out := poly.duplicate()
	out.append(poly[0])
	return out


func _draw_sector(center: Vector2, r_in: float, r_out: float, a0: float, a1: float, fill: Color, edge: Color, width: float) -> void:
	var steps := maxi(16, int(ceil(absf(a1 - a0) * 28.0)))
	var pts := PackedVector2Array()
	for i in range(steps + 1):
		var a := lerpf(a0, a1, float(i) / float(steps))
		pts.append(center + Vector2(cos(a), sin(a)) * r_out)
	for i in range(steps, -1, -1):
		var a := lerpf(a0, a1, float(i) / float(steps))
		pts.append(center + Vector2(cos(a), sin(a)) * r_in)
	if pts.size() >= 3:
		draw_colored_polygon(pts, fill)
	var arc_pts := PackedVector2Array()
	for i in range(steps + 1):
		var a := lerpf(a0, a1, float(i) / float(steps))
		arc_pts.append(center + Vector2(cos(a), sin(a)) * r_out)
	draw_polyline(arc_pts, edge, width, true)
	draw_line(center + Vector2(cos(a0), sin(a0)) * r_in, center + Vector2(cos(a0), sin(a0)) * r_out, edge, width, true)
	draw_line(center + Vector2(cos(a1), sin(a1)) * r_in, center + Vector2(cos(a1), sin(a1)) * r_out, edge, width, true)


func _draw_dashed_arc(center: Vector2, radius: float, a0: float, a1: float, col: Color, width: float, dash_px: float, gap_px: float) -> void:
	if radius <= 2.0:
		return
	var span := absf(a1 - a0)
	var total_len := span * radius
	var step_px := maxf(4.0, (dash_px + gap_px) * k)
	var dash_len := maxf(2.0, dash_px * k)
	var count := maxi(4, int(floor(total_len / step_px)))
	var dir := 1.0 if a1 >= a0 else -1.0
	for i in count:
		var d0 := float(i) * step_px
		var d1 := minf(total_len, d0 + dash_len)
		if d1 <= d0:
			continue
		var s0 := a0 + dir * (d0 / radius)
		var s1 := a0 + dir * (d1 / radius)
		draw_arc(center, radius, s0, s1, 4, col, width, true)


# flat: the texture is the side silhouette (no top-down render is installed). It faces right already; it only takes the
# hull's bone ink.
func _draw_ship_center(center: Vector2, max_w: float, max_h: float, tex: Texture2D, flat: bool, alpha := 1.0) -> void:
	if tex != null:
		var native := tex.get_size()
		if native.x > 0.0 and native.y > 0.0:
			var sc := minf(max_w / native.x, max_h / native.y)
			var sz := native * sc
			var rect := Rect2(center - sz * 0.5, sz)
			draw_texture_rect(tex, rect, false, Color(SYTheme.HULL_BONE if flat else Color.WHITE, alpha))
			return
	# Fallback directional ship marker when no silhouette asset exists at all
	var hw := max_w * 0.45
	var hh := max_h * 0.34
	var hull_pts := PackedVector2Array([
		center + Vector2(hw, 0.0),
		center + Vector2(hw * 0.25, -hh),
		center + Vector2(-hw * 0.85, -hh * 0.72),
		center + Vector2(-hw, 0.0),
		center + Vector2(-hw * 0.85, hh * 0.72),
		center + Vector2(hw * 0.25, hh),
	])
	draw_colored_polygon(hull_pts, Color(SYTheme.HULL_BONE, alpha))


func _draw_callouts(lay: Dictionary, stroke: float, guns: Array) -> void:
	var center: Vector2 = lay["center"]
	var px_per_hex: float = lay["px_per_hex"]
	var w_box: float = lay["width"]
	var h_box: float = lay["height"]
	var body := Kit.body_font()
	var fs := Kit.px(17.0, k)
	var pad_x := float(Kit.px(8.0, k))
	var line_h := float(Kit.px(20.0, k))

	# Pick one representative weapon per arc side for clean non-overlapping callouts
	var rep := {}
	for w: Dictionary in guns:
		var key := "T" if w["all_round"] else str(w["arc"])
		if not rep.has(key) or int(w["max_range"]) > int(rep[key]["max_range"]):
			rep[key] = w

	# Every gun callout ends on the right edge, off the bow; its leader runs back to the cone it names.
	var edge := w_box - pad_x
	if rep.has("P"):   # top right, over the upper cone
		_side_callout(lay, rep["P"], Vector2(edge, float(Kit.px(22.0, k))), fs, stroke)

	# Under it: the Fore + Flank overlap wedge, on the port side when it has one
	if not _overlaps.is_empty() and not _proposal:
		var ov: Dictionary = _overlaps[0]
		for cand: Dictionary in _overlaps:
			if float(cand["end_deg"]) <= 0.0:
				ov = cand
				break
		var lo := int(round(minf(absf(float(ov["start_deg"])), absf(float(ov["end_deg"])))))
		var hi := int(round(maxf(absf(float(ov["start_deg"])), absf(float(ov["end_deg"])))))
		var ov_label := "%d-%d° overlap" % [lo, hi]   # issue 4054 B3: the degree sign
		var y_ov := float(Kit.px(48.0, k))
		var tw := body.get_string_size(ov_label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		_text_back(body, Vector2(edge - tw, y_ov), ov_label, fs)
		draw_string(body, Vector2(edge - tw, y_ov), ov_label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.OVERLAP_TEXT)
		var a_ov := BOW_SCREEN_RAD + deg_to_rad((float(ov["start_deg"]) + float(ov["end_deg"])) * 0.5)
		var target := center + Vector2(cos(a_ov), sin(a_ov)) * (float(ov["max_range"]) * px_per_hex * 0.72)
		var p0 := Vector2(edge - tw - float(Kit.px(8.0, k)), y_ov - float(Kit.px(5.0, k)))
		if p0.x > target.x:
			draw_line(p0, target, Color(SYTheme.OVERLAP_TEXT, 0.72), stroke, true)

	# Middle right: the Fore gun, dead ahead
	if rep.has("F"):
		var f: Dictionary = rep["F"]
		var label := "%s (%d)" % [f["short_name"], int(f["max_range"])]
		var tw := body.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var at := Vector2(edge - tw, center.y + float(Kit.px(5.0, k)))
		_text_back(body, at, label, fs)
		draw_string(body, at, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT)
		var anchor := center + Vector2(float(f["max_range"]) * px_per_hex, 0.0)
		var p0 := Vector2(at.x - float(Kit.px(8.0, k)), center.y)
		if p0.x > anchor.x:
			draw_line(p0, anchor, SYTheme.CALLOUT_LINE, stroke, true)

	if rep.has("S"):   # bottom right, under the lower cone
		_side_callout(lay, rep["S"], Vector2(edge, h_box - float(Kit.px(10.0, k))), fs, stroke)

	# Top left, for two-hex hulls: rules.gd measures distance from the nearest occupied hex (bow or stern)
	if _is_two_hex:
		var nom := "Nominal (2-hex hull)"
		var at := Vector2(float(Kit.px(4.0, k)), float(Kit.px(22.0, k)))
		_text_back(body, at, nom, fs)   # issue 4054 A3: the range ring never crosses it
		draw_string(body, at, nom, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT2)

	# Bottom left: the all-round or flak gun, above the yard's damage pill (issue 4030 R3)
	if rep.has("T"):
		var t_w: Dictionary = rep["T"]
		var fl_name := str(t_w["name"])
		var fl_sub := "%d hex point defense" % int(t_w["max_range"]) if t_w["kind"] == "flak" else "%d hex all-round" % int(t_w["max_range"])
		var lx := float(Kit.px(4.0, k))
		var y2 := h_box - float(Kit.px(4.0, k)) - corner_note_h
		var y1 := y2 - line_h
		var ring_r := float(t_w["max_range"]) * px_per_hex
		var target_pt := Vector2(lx + body.get_string_size(fl_name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + float(Kit.px(6.0, k)), y1 - float(Kit.px(5.0, k)))
		var dir := (target_pt - center).normalized()
		if target_pt.distance_to(center) > ring_r:
			draw_line(center + dir * ring_r, target_pt, SYTheme.FLAK_EDGE, stroke, true)
		# Issue 4054 A3: a quiet well-coloured backing under both lines, so the outer ring stops at the words.
		_text_back(body, Vector2(lx, y1), fl_name, fs)
		_text_back(body, Vector2(lx, y2), fl_sub, fs)
		draw_string(body, Vector2(lx, y1), fl_name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT)
		draw_string(body, Vector2(lx, y2), fl_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT2)


# One broadside's name, ending at `at` (its baseline's right end), with a leader along to its cone and down onto it.
func _side_callout(lay: Dictionary, w: Dictionary, at: Vector2, fs: int, stroke: float) -> void:
	var body := Kit.body_font()
	var label := "%s (%d)" % [w["short_name"], int(w["max_range"])]
	var from := Vector2(at.x - body.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, at.y)
	_text_back(body, from, label, fs)
	draw_string(body, from, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT)
	var a_mid := BOW_SCREEN_RAD + deg_to_rad((float(w["start_deg"]) + float(w["end_deg"])) * 0.5)
	var anchor: Vector2 = lay["center"] + Vector2(cos(a_mid), sin(a_mid)) * (float(w["max_range"]) * float(lay["px_per_hex"]))
	var start := Vector2(from.x - float(Kit.px(8.0, k)), at.y - float(Kit.px(5.0, k)))
	var elbow := Vector2(anchor.x, start.y)
	if elbow.x < start.x:
		draw_line(start, elbow, SYTheme.CALLOUT_LINE, stroke, true)
		draw_line(elbow, anchor, SYTheme.CALLOUT_LINE, stroke, true)


# Issue 4054 A3: a subtle dark plate behind a callout (baseline at pos), in the well's own colour, so hex range rings
# and cone edges break at the text instead of running through it.
func _text_back(font: Font, pos: Vector2, text: String, fs: int) -> void:
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pad := float(Kit.px(3.0, k))
	var asc := font.get_ascent(fs)
	var r := Rect2(pos.x - pad, pos.y - asc - pad * 0.5, sz.x + pad * 2.0, sz.y + pad)
	draw_rect(r, Color(SYTheme.WELL_BG, 0.86), true)


static func _short_weapon_name(full: String, arc: String, kind: String) -> String:
	var clean := full.replace(" flank battery", "").replace(" battery", "").replace(" array", "")
	if kind == "flak" or arc == "T":
		return clean
	if arc == "S":
		return clean + " Stbd"
	if arc == "P":
		return clean + " Port"
	return clean


# ---------------------------------------------------------------- the plan bay's pins and cards (issue 4760)

## The picture of the ship in the plan bay: up to 760 px and 0.66 of the bay wide. With a card column off the bow it stands left of
## the middle, and it is smaller where that lets the whole column stand clear of the bow, or two short cards fit over a ship too
## wide for that.
static func bay_ship(bay_size: Vector2, column: bool, k: float) -> Rect2:
	var cx := bay_size.x * (0.36 if column else 0.5)
	var w := minf(minf(float(Kit.px(760.0, k)), bay_size.x * 0.66), bay_size.y)
	var clear := 2.0 * (bay_size.x - float(Kit.px(CARD_SIZE.x + BAY_PAD + BAY_STEP * 7.0, k)) - cx)
	if clear < bay_size.x * 0.36:
		clear = 4.0 * (bay_size.y * 0.5 - title_rect(Rect2(), k).end.y - float(Kit.px(BAY_PAD, k) * 3 + Kit.px(CARD_SHORT, k) * 2 + 1))
	if column and clear >= bay_size.x * 0.36:
		w = minf(w, clear)
	return Rect2(cx - w * 0.5, bay_size.y * 0.5 - w * 0.25, w, w * 0.5)


## The ship's name and class, top left in the plan bay. No card comes here.
static func title_rect(box: Rect2, k: float) -> Rect2:
	return Rect2(box.position + Vector2(Kit.px(16.0, k), Kit.px(BAY_PAD, k)), Vector2(Kit.px(256.0, k), Kit.px(96.0, k)))


## Every gun has a pin: one without a mount on the picture gets the middle of its arc, and a second such gun steps aft.
static func fill_pins(guns: Array, pins: Dictionary) -> Dictionary:
	var out := pins.duplicate(true)
	var used := {}
	for i in guns.size():
		if (out.get(i, []) as Array).is_empty():
			var arc := str(guns[i]["arc"])
			out[i] = [ARC_PIN[arc if ARC_PIN.has(arc) else "T"] - Vector2(0.1 * int(used.get(arc, 0)), 0.0)] as Array[Vector2]
			used[arc] = int(used.get(arc, 0)) + 1
	return out


## Card, leader and pin places for a gun list, one row a gun in slot order: {"slot", "card": Rect2, "leader": one line from the card
## through a comb to each mount, "pins", "short": the card has no range strip}. Pure. pins is make_topdown's, box is the bay and
## ship is the picture on it. Port guns stand along the top, starboard along the bottom, fore and turret guns down the right.
static func pin_layout(guns: Array, pins: Dictionary, box: Rect2, ship: Rect2, k: float) -> Array:
	var all := fill_pins(guns, pins)
	var rows: Array = []
	var by := [[], [], []]
	for i in guns.size():
		var at := PackedVector2Array(all[i].map(func(uv: Vector2) -> Vector2: return ship.position + uv * ship.size))
		var span: Rect2 = Array(at).reduce(func(r: Rect2, p: Vector2) -> Rect2: return r.expand(p), Rect2(at[0], Vector2.ZERO))
		rows.append({"slot": i, "pins": at, "span": span})
		by[["P", "S"].find(str(guns[i]["arc"]))].append(rows[i])   # not found is -1, the last list: the right side
	# Full cards first, then a short column, then short edges, then both, until the cards fit and no comb crosses a lane. The last
	# stands even in a bay too small for that, and still reaches every mount.
	var tall := [float(Kit.px(CARD_SIZE.y, k)), float(Kit.px(CARD_SHORT, k))]
	for form in 4:
		if _place(by, box, ship, tall[form / 2], tall[form % 2], k):
			break
	return rows.map(func(g: Dictionary) -> Dictionary: return {"slot": g["slot"], "card": g["card"], "leader": g["leader"],
		"pins": g["pins"], "short": g["card"].size.y < tall[0]})


# One try at the whole bay. False when the side cards did not fit clear of the ship, or when two of their combs meet. Each side
# leader runs over the hull in its own lane, above or below all of these mounts, with the gun nearest the stern outermost.
static func _place(by: Array, box: Rect2, ship: Rect2, edge_h: float, h: float, k: float) -> bool:
	var gap := float(Kit.px(BAY_PAD, k))
	var step := float(Kit.px(BAY_STEP, k))
	var w := float(Kit.px(CARD_SIZE.x, k))
	var area := box.grow(-gap)
	var side: Array = by[2]
	# Beside the bow when there is room to turn there. Else over and under the ship, with the leaders round the column's right side.
	var edge: float = side.reduce(func(at: float, g: Dictionary) -> float: return maxf(at, g["span"].end.x), ship.end.x)
	var beside := side.is_empty() or area.end.x - w - edge >= step * float(side.size() + 1)
	var x := area.end.x - w - (0.0 if beside else step * float(side.size()))
	var title := title_rect(box, k)
	var y0 := title.end.y + gap if title.end.x + gap > x else area.position.y
	var y1 := area.end.y
	for s in 2:
		var ground := _edge_cards(by[s], s, area, title, area.end.x if beside else x - step, edge_h, k)
		if ground.end.x + gap > x:
			y0 = maxf(y0, ground.end.y + gap) if s == 0 else y0
			y1 = ground.position.y - gap if s == 1 else y1
	if side.is_empty():
		return true
	var room := [y1 - y0, y1 - y0] if beside else [ship.position.y - gap - y0, y1 - ship.end.y - gap]
	var fits := room.map(func(r: float) -> int: return maxi(0, floori((r + gap) / (h + gap))))
	var split := _split(side, ship, fits)
	for s in 2:
		var dir := -1.0 if s == 0 else 1.0
		var near := _face(_merged(side), 1 - s)
		var walls: Array = by[s].map(func(g: Dictionary) -> float: return _face(g["span"], s))
		for i in split[s].size():
			split[s][i]["card"] = Rect2(x, y0 + (h + gap) * i if s == 0 else y1 - h - (h + gap) * i, w, h)
			if not beside:
				walls.append(_face(split[s][i]["card"], s))
		var free: float = walls.reduce(func(least: float, y: float) -> float: return minf(least, dir * (y - near)), INF)
		var lane := clampf(free / float(split[s].size() + 1), 1.0, float(Kit.px(BAY_LANE, k)))
		for i in split[s].size():
			var g: Dictionary = split[s][i]
			g["lane"] = g["span"].get_center().y if g["ahead"] else near + dir * lane * float(i + 1)
			g["from"] = Vector2(x + w, g["card"].get_center().y)
			g["turn"] = x + w + step * float(split[s].size() - i)
	if beside:
		var order: Array = split[0].duplicate()
		order.reverse()
		order.append_array(split[1])
		var lanes := order.map(func(g: Dictionary) -> float: return g["lane"])
		var tall := float(order.size()) * (h + gap) - gap
		var y := clampf((lanes.min() + lanes.max() - tall) * 0.5, y0, maxf(y0, y1 - tall))
		for i in order.size():
			order[i]["card"] = Rect2(x, y + float(i) * (h + gap), w, h)
			order[i]["from"] = Vector2(x, clampf(lanes[i], order[i]["card"].position.y + gap, order[i]["card"].end.y - gap))
		var turn := _nest(lanes, order.map(func(g: Dictionary) -> float: return g["from"].y))
		for i in order.size():
			order[i]["turn"] = edge + step * float(turn[i] + 1)
	var apart := true
	for row: Array in split:
		var wall := INF
		for g: Dictionary in row:
			g["leader"] = _comb(PackedVector2Array([g["from"], Vector2(g["turn"], g["from"].y)]), g["lane"], g["pins"])
			apart = apart and g["span"].end.x < wall   # a tooth level with a mount nearer the bow would cross that gun's lane
			wall = minf(wall, g["span"].position.x)
	return apart and (side.size() <= fits[0] if beside else split[0].size() <= fits[0] and split[1].size() <= fits[1])


# Cards along the top (s 0) or the bottom (s 1) in the order of their pins, and the ground they take. They stand beside the ship's
# name, or clear of it where the bay is too narrow. Too many for one line stand short and two or more deep.
static func _edge_cards(row: Array, s: int, area: Rect2, title: Rect2, wall: float, h: float, k: float) -> Rect2:
	var ground := Rect2(area.position, Vector2.ZERO)
	if row.is_empty():
		return ground
	row.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["span"].get_center().x < b["span"].get_center().x)
	var gap := float(Kit.px(BAY_PAD, k))
	var w := float(Kit.px(CARD_SIZE.x, k))
	var beside := title.end.x + gap + w <= area.end.x and title.end.x + gap * 2.0 <= wall
	var x0 := title.end.x + gap if beside else area.position.x
	var deep := ceili(row.size() / maxf(1.0, floorf((area.end.x - x0 + gap) / (w + gap))))
	h = h if deep == 1 else float(Kit.px(CARD_SHORT, k))
	var wide := ceilf(row.size() / float(deep)) * (w + gap) - gap
	var pins := _merged(row)
	var x := clampf(pins.get_center().x - wide * 0.5, x0, maxf(x0, minf(area.end.x - wide, wall - gap)))
	var y := area.end.y - h if s == 1 else (area.position.y if beside else title.end.y + gap)
	var stems := []
	for i in row.size():
		var card := Rect2(x + float(i / deep) * (w + gap), y + float(i % deep) * (h + gap) * (1.0 if s == 0 else -1.0), w, h)
		row[i]["card"] = card
		ground = card if i == 0 else ground.merge(card)
		# A card with others between it and the ship sends its leader down their left side.
		var behind := mini(deep, row.size() - i + i % deep) - 1 - i % deep
		stems.append(card.position.x - gap * float(behind) / float(deep) if behind > 0
			else clampf(row[i]["span"].get_center().x, card.position.x + gap, maxf(card.position.x + gap, minf(card.end.x - gap, wall))))
	var near := _face(pins, 1 - s)
	var lane := clampf(absf(near - _face(ground, s)) / float(row.size() + 1), 1.0, float(Kit.px(BAY_LANE, k)))
	var turn := _nest(row.map(func(g: Dictionary) -> float: return g["span"].get_center().x), stems)
	for i in row.size():
		var card: Rect2 = row[i]["card"]
		var line := PackedVector2Array([Vector2(stems[i], _face(card, s))])
		if stems[i] < card.position.x:
			line = PackedVector2Array([Vector2(card.position.x, card.get_center().y), Vector2(stems[i], card.get_center().y)])
		row[i]["leader"] = _comb(line, near + lane * float(turn[i] + 1) * (-1.0 if s == 0 else 1.0), row[i]["pins"])
	return ground


# The side guns whose leaders run above the mounts, and those whose run below, each from the inside out (bow to stern). A mount well
# off the middle goes round its own side. The rest go where they meet no other comb, then where there is room, then evenly.
static func _split(side: Array, ship: Rect2, fits: Array) -> Array:
	var out := [[], []]
	var off := func(g: Dictionary) -> float: return snappedf((g["span"].get_center().y - ship.get_center().y) / ship.size.y, 0.08)
	var order := side.duplicate()
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return [-absf(off.call(a)), -a["span"].end.x, a["slot"]] < [-absf(off.call(b)), -b["span"].end.x, b["slot"]])
	for g: Dictionary in order:
		var span: Rect2 = g["span"]
		g["ahead"] = side.all(func(o: Dictionary) -> bool: return o == g or o["span"].end.x < span.position.x)
		var meets := func(row: Array) -> bool: return row.any(func(o: Dictionary) -> bool:
			return o["span"].position.x <= span.end.x and span.position.x <= o["span"].end.x)
		var s := int(out[0].size() > out[1].size()) if off.call(g) == 0.0 else int(off.call(g) > 0.0)
		if (meets.call(out[s]) and not meets.call(out[1 - s])) or (out[s].size() >= fits[s] and out[1 - s].size() < fits[1 - s]):
			s = 1 - s
		out[s].append(g)
	for row: Array in out:
		row.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return [-a["span"].position.x, a["slot"]] < [-b["span"].position.x, b["slot"]])
	return out


# Which leader turns first when several, already in order, move from one set of places to another. This nesting never crosses.
static func _nest(from: Array, to: Array) -> Array:
	var out := from.duplicate()
	var back := range(from.size()).filter(func(i: int) -> bool: return to[i] < from[i])
	var on := range(from.size() - 1, -1, -1).filter(func(i: int) -> bool: return to[i] >= from[i])
	for list: Array in [back, on]:
		for n in list.size():
			out[list[n]] = n
	return out


# The leader so far, then along its lane with a tooth to every mount, ending on one.
static func _comb(line: PackedVector2Array, lane: float, pins: PackedVector2Array) -> PackedVector2Array:
	var teeth := Array(pins)
	teeth.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x > b.x or (a.x == b.x and a.y < b.y))
	line.append(Vector2(line[-1].x, lane))
	for tooth: Vector2 in teeth:
		line.append_array([Vector2(tooth.x, lane), tooth, Vector2(tooth.x, lane)])
	return line.slice(0, -1)


# The edge of a box toward the ship, for a box above it (s 0) or below it (s 1).
static func _face(r: Rect2, s: int) -> float:
	return r.end.y if s == 0 else r.position.y


static func _merged(row: Array) -> Rect2:
	return row.reduce(func(sum: Rect2, g: Dictionary) -> Rect2: return sum.merge(g["span"]), row[0]["span"])
