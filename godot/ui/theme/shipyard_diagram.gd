extends Control
## Tactical firing-arc and hex-range schematic for Shipyard R6 (issue #3352).
## Every cone angle is queried directly from godot/rules/rules.gd (_in_arc_angle and _wide_fixed_arc),
## and every range/optimal ring comes from Campaign.derive(ship)["weapons"] (tables.json).
## Zero hard-coded arc angles or weapon ranges.

const BattleAPI := preload("res://rules/battle_api.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")

const BOW_SCREEN_RAD := PI   # Bow points left into the Fore cone (matches Shipyard R6)

## Issue 4000 (Wave 2B, Option B): hovering a cone names its gun (the screen lights that armament row).
signal weapon_hovered(idx: int)

var k := 1.0
var _rules = null
var _weapons: Array = []          # Array of normalized cone/ring records built from rules + derive()
var _overlaps: Array = []         # Array of computed Fore + Flank overlap wedges
var _key_ranges: Array[int] = []  # Sorted unique weapon ranges (e.g. [2, 5, 7])
var _max_hex := 7
var _ship_tex: Texture2D = null
var _ship_tex_flip_h := false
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
var _proposed_flip := false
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


func configure(C, ship: Dictionary, derived: Dictionary, scale_k: float, topdown_tex: Texture2D = null, flip_fallback := false, shield_tex: Texture2D = null) -> void:
	k = scale_k
	_ship_tex = topdown_tex
	_ship_tex_flip_h = flip_fallback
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
func set_proposal(C, derived_after: Dictionary, proposed_tex: Texture2D = null, flip := false, compare := true) -> void:
	_proposal = true
	_compare = compare
	_proposed = _records(C, derived_after)
	_proposed_max_hex = 2
	for w: Dictionary in _proposed:
		_proposed_max_hex = maxi(_proposed_max_hex, int(w["max_range"]))
	_proposed_tex = proposed_tex
	_proposed_flip = flip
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
	# Reserve left margin for callout labels and right margin for ring numbers
	var left_pad := minf(w * 0.34, float(Kit.px(154.0, k)))
	var right_pad := float(Kit.px(28.0, k))
	var top_pad := float(Kit.px(12.0, k))
	var bot_pad := float(Kit.px(14.0, k))
	var avail_w := maxf(60.0, w - left_pad - right_pad)
	var avail_h := maxf(60.0, h - top_pad - bot_pad)
	var r_max := minf(avail_h * 0.49, avail_w * 0.49)
	var cx := left_pad + avail_w * 0.48
	var cy := top_pad + avail_h * 0.50
	var px_per_hex := r_max / float(maxi(1, _scale_hex()))
	return {
		"width": w,
		"height": h,
		"center": Vector2(cx, cy),
		"max_radius": r_max,
		"max_hex": _scale_hex(),
		"px_per_hex": px_per_hex,
	}


func _compute_ship_box(px_per_hex: float, r_max: float) -> Vector2:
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
		draw_texture_rect(_shield_tex, Rect2(center - ring_sz * 0.5, ring_sz), false, Color.WHITE)
	if _proposal and _proposed_tex != null:
		# Hull to hull: the current hull stays as a dim ghost under the offer, both bow left on one facing.
		if _compare:
			_draw_ship_center(center, ship_len, ship_h, _ship_tex, _ship_tex_flip_h, 0.32)
		_draw_ship_center(center, ship_len, ship_h, _proposed_tex, _proposed_flip)
	else:
		_draw_ship_center(center, ship_len, ship_h, _ship_tex, _ship_tex_flip_h)

	# 6. Hex range labels along the right horizontal axis (e.g. 2  5  7)
	var mono := Kit.mono_font()
	var ring_fs := Kit.px(17.0, k)
	var last_x := center.x + ship_len * 0.54 + float(Kit.px(4.0, k))
	for h_i in _key_ranges:
		var text := str(h_i)
		var tw := mono.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, ring_fs).x
		var rx := maxf(last_x, center.x + float(h_i) * px_per_hex + float(Kit.px(4.0, k)))
		if rx + tw > lay["width"] - float(Kit.px(4.0, k)):
			rx = center.x + float(h_i) * px_per_hex - tw - float(Kit.px(4.0, k))
		var baseline := center.y + (mono.get_ascent(ring_fs) - mono.get_descent(ring_fs)) * 0.5
		draw_string(mono, Vector2(rx, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, ring_fs, SYTheme.TEXT2)
		last_x = rx + tw + float(Kit.px(6.0, k))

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


func _draw_ship_center(center: Vector2, max_w: float, max_h: float, tex: Texture2D, flip: bool, alpha := 1.0) -> void:
	if tex != null:
		var native := tex.get_size()
		if native.x > 0.0 and native.y > 0.0:
			var sc := minf(max_w / native.x, max_h / native.y)
			var sz := native * sc
			var rect := Rect2(center - sz * 0.5, sz)
			var tint := Color(Color.WHITE if not flip else SYTheme.HULL_BONE, alpha)
			if flip:
				# Flip horizontally so bow points left (Keel side silhouettes face right)
				# A negative rect width is not honoured by every renderer (OpenGL drew it shifted a full width right,
				# over the range labels); mirror through the canvas transform instead.
				draw_set_transform(Vector2(center.x * 2.0, 0.0), 0.0, Vector2(-1.0, 1.0))
				draw_texture_rect(tex, rect, false, tint)
				draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			else:
				draw_texture_rect(tex, rect, false, tint)
			return
	# Fallback directional ship marker when no silhouette asset exists at all
	var hw := max_w * 0.45
	var hh := max_h * 0.34
	var hull_pts := PackedVector2Array([
		center + Vector2(-hw, 0.0),
		center + Vector2(-hw * 0.25, -hh),
		center + Vector2(hw * 0.85, -hh * 0.72),
		center + Vector2(hw, 0.0),
		center + Vector2(hw * 0.85, hh * 0.72),
		center + Vector2(-hw * 0.25, hh),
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

	# Top-left: Starboard weapon (upper cone)
	if rep.has("S"):
		var s: Dictionary = rep["S"]
		var label := "%s (%d)" % [s["short_name"], int(s["max_range"])]
		var y_top := float(Kit.px(22.0, k))
		_text_back(body, Vector2(pad_x, y_top), label, fs)
		draw_string(body, Vector2(pad_x, y_top), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT)
		var tw := body.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var a_mid := BOW_SCREEN_RAD + deg_to_rad((float(s["start_deg"]) + float(s["end_deg"])) * 0.5)
		var anchor := center + Vector2(cos(a_mid), sin(a_mid)) * (float(s["max_range"]) * px_per_hex)
		var start_pt := Vector2(pad_x + tw + float(Kit.px(8.0, k)), y_top - float(Kit.px(5.0, k)))
		var elbow := Vector2(anchor.x, start_pt.y)
		if elbow.x > start_pt.x:
			draw_line(start_pt, elbow, SYTheme.CALLOUT_LINE, stroke, true)
			draw_line(elbow, anchor, SYTheme.CALLOUT_LINE, stroke, true)

	# Upper-left sub-callout: Fore + Flank overlap wedge
	if not _overlaps.is_empty() and not _proposal:
		var ov: Dictionary = _overlaps[0]
		# Prefer positive (Starboard/upper) overlap wedge for the top-left callout
		for cand: Dictionary in _overlaps:
			if float(cand["start_deg"]) >= 0.0:
				ov = cand
				break
		var lo := int(round(minf(absf(float(ov["start_deg"])), absf(float(ov["end_deg"])))))
		var hi := int(round(maxf(absf(float(ov["start_deg"])), absf(float(ov["end_deg"])))))
		var ov_label := "%d-%d° overlap" % [lo, hi]   # issue 4054 B3: the degree sign
		var y_ov := float(Kit.px(48.0, k))
		draw_string(body, Vector2(pad_x, y_ov), ov_label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.OVERLAP_TEXT)
		var tw := body.get_string_size(ov_label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var a_ov := BOW_SCREEN_RAD + deg_to_rad((float(ov["start_deg"]) + float(ov["end_deg"])) * 0.5)
		var target := center + Vector2(cos(a_ov), sin(a_ov)) * (float(ov["max_range"]) * px_per_hex * 0.72)
		var p0 := Vector2(pad_x + tw + float(Kit.px(8.0, k)), y_ov - float(Kit.px(5.0, k)))
		draw_line(p0, target, Color(SYTheme.OVERLAP_TEXT, 0.72), stroke, true)

	# Mid-left: Fore weapon
	if rep.has("F"):
		var f: Dictionary = rep["F"]
		var label := "%s (%d)" % [f["short_name"], int(f["max_range"])]
		var y_mid := center.y + float(Kit.px(5.0, k))
		_text_back(body, Vector2(pad_x, y_mid), label, fs)
		draw_string(body, Vector2(pad_x, y_mid), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT)
		var tw := body.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var anchor := center + Vector2(-float(f["max_range"]) * px_per_hex, 0.0)
		var p0 := Vector2(pad_x + tw + float(Kit.px(8.0, k)), center.y)
		if anchor.x > p0.x:
			draw_line(p0, anchor, SYTheme.CALLOUT_LINE, stroke, true)

	# Bottom-left: Port weapon (lower cone)
	if rep.has("P"):
		var p_w: Dictionary = rep["P"]
		var label := "%s (%d)" % [p_w["short_name"], int(p_w["max_range"])]
		var y_bot := h_box - float(Kit.px(10.0, k)) - corner_note_h   # issue 4030 R3: clear of the yard's damage pill
		_text_back(body, Vector2(pad_x, y_bot), label, fs)
		draw_string(body, Vector2(pad_x, y_bot), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT)
		var tw := body.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var a_mid := BOW_SCREEN_RAD + deg_to_rad((float(p_w["start_deg"]) + float(p_w["end_deg"])) * 0.5)
		var anchor := center + Vector2(cos(a_mid), sin(a_mid)) * (float(p_w["max_range"]) * px_per_hex)
		var start_pt := Vector2(pad_x + tw + float(Kit.px(8.0, k)), y_bot - float(Kit.px(5.0, k)))
		var elbow := Vector2(anchor.x, start_pt.y)
		if elbow.x > start_pt.x:
			draw_line(start_pt, elbow, SYTheme.CALLOUT_LINE, stroke, true)
			draw_line(elbow, anchor, SYTheme.CALLOUT_LINE, stroke, true)

	# Top-right note for two-hex hulls: rules.gd measures distance from nearest occupied hex (bow or stern)
	if _is_two_hex:
		var nom := "Nominal (2-hex hull)"
		var nom_w := body.get_string_size(nom, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var nx := maxf(center.x + float(Kit.px(20.0, k)), w_box - nom_w - float(Kit.px(4.0, k)))
		_text_back(body, Vector2(nx, float(Kit.px(22.0, k))), nom, fs)   # issue 4054 A3: the range ring never crosses it
		draw_string(body, Vector2(nx, float(Kit.px(22.0, k))), nom, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT2)

	# Bottom-right: All-round / Flak weapon
	if rep.has("T"):
		var t_w: Dictionary = rep["T"]
		var fl_name := str(t_w["name"])
		var fl_sub := "%d hex point defense" % int(t_w["max_range"]) if t_w["kind"] == "flak" else "%d hex all-round" % int(t_w["max_range"])
		var w1 := body.get_string_size(fl_name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var w2 := body.get_string_size(fl_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var block_w := maxf(w1, w2)
		var rx := maxf(center.x + float(Kit.px(26.0, k)), w_box - block_w - float(Kit.px(4.0, k)))
		var y2 := h_box - float(Kit.px(4.0, k))
		var y1 := y2 - line_h
		var ring_r := float(t_w["max_range"]) * px_per_hex
		var target_pt := Vector2(rx - float(Kit.px(6.0, k)), y1 - float(Kit.px(5.0, k)))
		var dir := (target_pt - center).normalized()
		var p_ring := center + dir * ring_r
		draw_line(p_ring, target_pt, SYTheme.FLAK_EDGE, stroke, true)
		# Issue 4054 A3: a quiet well-coloured backing under both lines, so the outer ring stops at the words.
		_text_back(body, Vector2(rx, y1), fl_name, fs)
		_text_back(body, Vector2(rx, y2), fl_sub, fs)
		draw_string(body, Vector2(rx, y1), fl_name, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT)
		draw_string(body, Vector2(rx, y2), fl_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, SYTheme.TEXT2)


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
