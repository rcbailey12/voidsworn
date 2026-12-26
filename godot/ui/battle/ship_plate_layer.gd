extends Control
## Packs the full plates and pip markers near their ships without covering the HUD.

const GS = preload("res://ui/theme/glass_shell.gd")
const H5 = preload("res://ui/theme/h5_theme.gd")
const Plate = preload("res://ui/battle/ship_plate.gd")
const _DIRS: Array[Vector2] = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
const _OFFSETS: Array[float] = [0.0, -0.5, 0.5]
const _EMPTY_RECTS: Array[Rect2] = []
const SWAY_PX := 1.5

var plates := {}
var hidden_count := 0
var _target := Rect2()
var _target_firing := false
var layout_passes := 0
var skipped_passes := 0
var _layout_dirty := true
var _last_vs := Vector2(-1.0, -1.0)
# HUD.PlatePack has its own place() but both layers store the scale before updating the target.
var _last_k := -1.0:
	set(value):
		if value != _last_k:
			_last_k = value
			if _target.has_area():
				queue_redraw()
var _last_target_box := Rect2()
var _last_blockers: Array[Rect2] = []
var _last_blockers_ref: Variant = null
var _last_blockers_rev := -1
var _taken: Array[Rect2] = []
var _order: Array[String] = []
var _hulls: Array[Rect2] = []
var _sort_band := 12.0
var _sort_cb := Callable(self, "_sort_plates")


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


# avoid: the ship's own hull on screen (issue 3102: up close a full plate sat over Destroyer 3's turret); a full plate
# is placed clear of it, an empty rect places it as before
func set_ship(id: String, at: Vector2, data: Dictionary, full: bool, distance: float, k: float, priority: int,
		avoid := Rect2()) -> void:
	var p: Plate = plates.get(id)
	if p == null:
		if data.is_empty():
			return
		p = Plate.new()
		add_child(p)
		plates[id] = p
		_layout_dirty = true
	var want := not data.is_empty()
	if want:
		var prev_wanted := p.wanted
		var prev_full := p.full
		var prev_priority := p.priority
		var prev_redraws := p.redraw_count
		p.wanted = true
		p.anchor = at
		# Issue 4054 A8: a compact plate keeps clear of its own hull too (its pips sat on the ship model).
		p.avoid = avoid
		p.priority = priority
		p.present(data, full, distance, k)
		if not _layout_dirty:
			var pa := p._placed_anchor
			if not prev_wanted or p.full != prev_full or p.priority != prev_priority \
					or (p.redraw_count != prev_redraws and p.size != p._placed_size) \
					or (at != pa and (absf(at.x - pa.x) >= 0.5 or absf(at.y - pa.y) >= 0.5)) \
					or (avoid != p._placed_avoid and _rect_moved(avoid, p._placed_avoid)):
				_layout_dirty = true
	else:
		if p.wanted:
			p.wanted = false
			p.hide()
			_layout_dirty = true
		elif p.visible:
			p.hide()


# Allocation-free per-frame ship plate update for battle._ship_plates().
func set_ship_live(id: String, at: Vector2, base: Dictionary, up: bool, disabled: bool, crippled: bool,
		spent: bool, shield: float, hull_fraction: float, odds: int, full: bool, distance: float,
		k: float, priority: int, avoid := Rect2()) -> void:
	var p: Plate = plates.get(id)
	if p == null:
		if base.is_empty():
			return
		p = Plate.new()
		add_child(p)
		plates[id] = p
		_layout_dirty = true
	var want := not base.is_empty()
	if want:
		var prev_wanted := p.wanted
		var prev_full := p.full
		var prev_priority := p.priority
		var prev_redraws := p.redraw_count
		p.wanted = true
		p.anchor = at
		# Issue 4054 A8: a compact plate keeps clear of its own hull too (its pips sat on the ship model).
		p.avoid = avoid
		p.priority = priority
		p.present_live(base, up, disabled, crippled, spent, shield, hull_fraction, odds, full, distance, k)
		if not _layout_dirty:
			if not prev_wanted or p.full != prev_full or p.priority != prev_priority \
					or (p.redraw_count != prev_redraws and p.size != p._placed_size) \
					or _live_moved(p):
				_layout_dirty = true
	else:
		if p.wanted:
			p.wanted = false
			p.hide()
			_layout_dirty = true
		elif p.visible:
			p.hide()


func remove_ship(id: String) -> void:
	var p: Plate = plates.get(id)
	if p != null:
		p.hide()
		p.queue_free()
		plates.erase(id)
		_layout_dirty = true


func reset_encounter() -> void:
	for id in plates.keys():
		remove_ship(id)
	hidden_count = 0
	_target = Rect2()
	_target_firing = false
	_layout_dirty = true
	_last_vs = Vector2(-1.0, -1.0)
	_last_k = -1.0
	_last_target_box = Rect2()
	_last_blockers.clear()
	_last_blockers_ref = null
	_last_blockers_rev = -1
	queue_redraw()


func hovered_ship(at: Vector2) -> String:
	for id in plates:
		var p: Plate = plates[id]
		if p.visible and p.full and p.get_rect().has_point(at):
			return id
	return ""


# Screen rects of the plates on show, so the hover tip can stay off them (issue 3225 item 1).
func append_hulls(out: Array) -> void:
	for plate: Plate in plates.values():
		if plate.wanted and plate.avoid.has_area(): out.append(plate.avoid)


func visible_rects() -> Array:
	var out: Array = []
	for p: Plate in plates.values():
		if p.visible and p.is_visible_in_tree():
			out.append(p.get_global_rect())
	return out


func overlap_count() -> int:
	var rects: Array[Rect2] = []
	for p: Plate in plates.values():
		if p.visible:
			rects.append(p.get_rect())
	var count := 0
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if rects[i].intersects(rects[j]):
				count += 1
	return count


# Compare with the last packing, so a slow pan still accumulates. A rigid shift of just the
# hull or just its anchor changes their clearance and keeps the half-pixel placement rule.
static func _live_moved(p: Plate) -> bool:
	var at := p._placed_anchor
	var box := p._placed_avoid
	if at == p.anchor and box == p.avoid:
		return false
	var rigid := box.has_area() and box.size == p.avoid.size and (at == p.anchor or box == p.avoid)
	var threshold := 0.5 if rigid else SWAY_PX
	return _vec_moved(at, p.anchor, threshold) or _rect_moved(box, p.avoid, threshold)


static func _vec_moved(a: Vector2, b: Vector2, threshold: float) -> bool:
	return absf(a.x - b.x) >= threshold or absf(a.y - b.y) >= threshold


static func _rect_moved(a: Rect2, b: Rect2, threshold := 0.5) -> bool:
	var ha := a.has_area()
	if ha != b.has_area():
		return true
	if not ha:
		return false
	return _vec_moved(a.position, b.position, threshold) or _vec_moved(a.size, b.size, threshold)


static func _blockers_equal(a: Array, b: Array[Rect2]) -> bool:
	var n := a.size()
	if n != b.size():
		return false
	for i in n:
		if (a[i] as Rect2) != b[i]:
			return false
	return true


func _copy_blockers(blockers: Array) -> void:
	var n := blockers.size()
	_last_blockers.resize(n)
	for i in n:
		_last_blockers[i] = blockers[i] as Rect2


func _sort_plates(a: String, b: String) -> bool:
	var pa: Plate = plates[a]
	var pb: Plate = plates[b]
	if pa.priority != pb.priority:
		return pa.priority > pb.priority
	var ra := roundi(pa.anchor.y / _sort_band)
	var rb := roundi(pb.anchor.y / _sort_band)
	return ra > rb if ra != rb else a.naturalnocasecmp_to(b) < 0


func place(blockers: Array, viewport_size: Vector2, k: float, target_box := Rect2(),
		target_firing := false, blockers_rev := -1) -> void:
	if not _layout_dirty and viewport_size == _last_vs and k == _last_k and target_box == _last_target_box:
		var blockers_same := (blockers_rev >= 0 and blockers_rev == _last_blockers_rev and is_same(blockers, _last_blockers_ref)) \
			or _blockers_equal(blockers, _last_blockers)
		if blockers_same:
			if _target != target_box or _target_firing != target_firing:
				_target = target_box
				_target_firing = target_firing
				queue_redraw()
			skipped_passes += 1
			return
	layout_passes += 1
	_layout_dirty = false
	_last_vs = viewport_size
	_last_k = k
	_last_target_box = target_box
	_copy_blockers(blockers)
	_last_blockers_rev = blockers_rev
	_last_blockers_ref = blockers if blockers_rev >= 0 else null
	var gap := maxf(3.0, 5.0 * k)
	var area := Rect2(Vector2.ONE * gap, viewport_size - Vector2.ONE * gap * 2.0)
	_taken.clear()
	for b in blockers:
		_taken.append(b as Rect2)
	if target_box.has_area():
		_taken.append(target_box)
	_order.clear()
	for id in plates:
		if (plates[id] as Plate).wanted:
			_order.append(id)
	_sort_band = 12.0 * k
	_order.sort_custom(_sort_cb)
	hidden_count = 0
	# All visible hulls stay clear. Suppress a marker when there is no safe position.
	_hulls.clear()
	for id in _order:
		var p: Plate = plates[id]
		p._placed_anchor = p.anchor
		p._placed_avoid = p.avoid
		p._placed_size = p.size
		if p.avoid.has_area():
			_hulls.append(p.avoid)
	for id in _order:
		var p: Plate = plates[id]
		var rect := _nearby(p, area, _taken, _hulls, Rect2(), gap)
		if rect.has_area():
			p.position = rect.position
			p.show()
			_taken.append(rect)
		else:
			p.hide()
			hidden_count += 1
	if _target != target_box or _target_firing != target_firing:
		_target = target_box
		_target_firing = target_firing
		queue_redraw()


# Search from the ship outward, with no reserved slots at the edges.
func _nearby(p: Plate, area: Rect2, taken: Array[Rect2], extra_hulls: Array[Rect2], extra_single: Rect2, gap: float) -> Rect2:
	if p.size.x > area.size.x or p.size.y > area.size.y:
		return Rect2()
	var best := Rect2()
	var best_cost := INF
	for direction: Vector2 in _DIRS:
		var axis := 0 if direction.x != 0.0 else 1
		var across := 1 - axis
		var sign_dir := direction[axis]
		for offset: float in _OFFSETS:
			var at := p.anchor - p.size * 0.5
			at[axis] += sign_dir * (p.size[axis] * 0.5 + gap)
			at[across] += offset * p.size[across]
			at = at.clamp(area.position, area.end - p.size)
			var candidate := _slide(Rect2(at, p.size), taken, extra_hulls, extra_single, area, axis, sign_dir, gap)
			if not candidate.has_area():
				continue
			if direction == Vector2.UP and offset == 0.0 and candidate.position.is_equal_approx(at):
				return candidate
			var delta := p.anchor - p.anchor.clamp(candidate.position, candidate.end)
			var cost := delta.length() + absf(candidate.get_center()[across] - p.anchor[across]) * 0.25
			if cost < best_cost:
				best = candidate
				best_cost = cost
	return best


func _slide(r: Rect2, taken: Array[Rect2], extra_hulls: Array[Rect2], extra_single: Rect2,
		area: Rect2, axis: int, sign_dir: float, gap: float) -> Rect2:
	var has_hulls := not extra_hulls.is_empty()
	var has_single := extra_single.has_area()
	while area.encloses(r):
		var edge := r.position[axis]
		var padded := r.grow(gap - 0.01)
		for other: Rect2 in taken:
			if padded.intersects(other):
				if sign_dir < 0.0:
					edge = minf(edge, other.position[axis] - r.size[axis] - gap)
				else:
					edge = maxf(edge, other.end[axis] + gap)
		if has_hulls:
			for other: Rect2 in extra_hulls:
				if padded.intersects(other):
					if sign_dir < 0.0:
						edge = minf(edge, other.position[axis] - r.size[axis] - gap)
					else:
						edge = maxf(edge, other.end[axis] + gap)
		if has_single and padded.intersects(extra_single):
			if sign_dir < 0.0:
				edge = minf(edge, extra_single.position[axis] - r.size[axis] - gap)
			else:
				edge = maxf(edge, extra_single.end[axis] + gap)
		if edge == r.position[axis]:
			return r
		r.position[axis] = edge
	return Rect2()


func target_bracket_rect() -> Rect2:
	if not _target.has_area():
		return _target
	var minimum := 32.0 * maxf(1.0, _last_k)
	if _target.size.x >= minimum and _target.size.y >= minimum:
		return _target
	var sz := _target.size.max(Vector2.ONE * minimum)
	return Rect2(_target.get_center() - sz * 0.5, sz)


func is_target_bracket_firing() -> bool:
	return _target.has_area() and _target_firing


func _draw() -> void:
	if not _target.has_area():
		return
	var k := maxf(1.0, _last_k)
	draw_style_box(H5.target_brackets_box(_target_firing, k), target_bracket_rect())
