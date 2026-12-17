extends Control
## Packs the full plates and pip markers near their ships without covering the HUD.

const GS = preload("res://ui/theme/glass_shell.gd")
const H5 = preload("res://ui/theme/h5_theme.gd")
const Plate = preload("res://ui/battle/ship_plate.gd")

var plates := {}
var hidden_count := 0
var _target := Rect2()
var _target_firing := false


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
	p.wanted = not data.is_empty()
	if p.wanted:
		p.anchor = at
		# Issue 4054 A8: a compact plate keeps clear of its own hull too (its pips sat on the ship model).
		p.avoid = avoid
		p.priority = priority
		p.present(data, full, distance, k)
	else:
		p.hide()


func remove_ship(id: String) -> void:
	var p: Plate = plates.get(id)
	if p != null:
		p.hide()
		p.queue_free()
		plates.erase(id)


func reset_encounter() -> void:
	for id in plates.keys():
		remove_ship(id)
	hidden_count = 0
	_target = Rect2()
	queue_redraw()


func hovered_ship(at: Vector2) -> String:
	for id in plates:
		var p: Plate = plates[id]
		if p.visible and p.full and p.get_rect().has_point(at):
			return id
	return ""


# Screen rects of the plates on show, so the hover tip can stay off them (issue 3225 item 1).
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


func place(blockers: Array, viewport_size: Vector2, k: float, target_box := Rect2(), target_firing := false) -> void:
	var gap := maxf(3.0, 5.0 * k)
	var area := Rect2(Vector2.ONE * gap, viewport_size - Vector2.ONE * gap * 2.0)
	var taken := blockers.duplicate()
	if target_box.has_area():
		taken.append(target_box)
	var order: Array[String] = []
	for id in plates:
		if plates[id].wanted:
			order.append(id)
	order.sort_custom(func(a: String, b: String) -> bool:
		var pa: Plate = plates[a]
		var pb: Plate = plates[b]
		if pa.priority != pb.priority:
			return pa.priority > pb.priority
		var ra := roundi(pa.anchor.y / (12.0 * k))
		var rb := roundi(pb.anchor.y / (12.0 * k))
		return ra > rb if ra != rb else a.naturalnocasecmp_to(b) < 0)
	hidden_count = 0
	# Issue 4054 A8: compact pips also keep off every other ship's hull on screen, then fall back to their own hull only.
	var hulls: Array = []
	for id in order:
		if plates[id].avoid.has_area():
			hulls.append(plates[id].avoid)
	for id in order:
		var p: Plate = plates[id]
		var rect := Rect2()
		if not p.full and hulls.size() > 1:
			rect = _nearby(p, area, taken + hulls, gap)
		if not rect.has_area() and p.avoid.has_area():
			rect = _nearby(p, area, taken + [p.avoid], gap)
		if not rect.has_area():
			rect = _nearby(p, area, taken, gap)   # a hull that fills the screen leaves no room: place it as before
		if rect.has_area():
			p.position = rect.position
			p.show()
			taken.append(rect)
		else:
			p.hide()
			hidden_count += 1
	if _target != target_box or _target_firing != target_firing:
		_target = target_box
		_target_firing = target_firing
		queue_redraw()


# Search from the ship outward, with no reserved slots at the edges.
func _nearby(p: Plate, area: Rect2, taken: Array, gap: float) -> Rect2:
	if p.size.x > area.size.x or p.size.y > area.size.y:
		return Rect2()
	var best := Rect2()
	var best_cost := INF
	for direction: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		var axis := 0 if direction.x != 0.0 else 1
		var across := 1 - axis
		var sign_dir := direction[axis]
		for offset: float in [0.0, -0.5, 0.5]:
			var at := p.anchor - p.size * 0.5
			at[axis] += sign_dir * (p.size[axis] * 0.5 + gap)
			at[across] += offset * p.size[across]
			at = at.clamp(area.position, area.end - p.size)
			var candidate := _slide(Rect2(at, p.size), taken, area, axis, sign_dir, gap)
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


func _slide(r: Rect2, taken: Array, area: Rect2, axis: int, sign_dir: float, gap: float) -> Rect2:
	while area.encloses(r):
		var edge := r.position[axis]
		var padded := r.grow(gap - 0.01)
		for other: Rect2 in taken:
			if padded.intersects(other):
				if sign_dir < 0.0:
					edge = minf(edge, other.position[axis] - r.size[axis] - gap)
				else:
					edge = maxf(edge, other.end[axis] + gap)
		if edge == r.position[axis]:
			return r
		r.position[axis] = edge
	return Rect2()


func target_bracket_rect() -> Rect2:
	return _target


func is_target_bracket_firing() -> bool:
	return _target.has_area() and _target_firing


func _draw() -> void:
	if not _target.has_area():
		return
	var box := _target
	if box.size.x < 32.0 or box.size.y < 32.0:
		var sz := Vector2(maxf(32.0, box.size.x), maxf(32.0, box.size.y))
		box = Rect2(box.get_center() - sz * 0.5, sz)
	draw_style_box(H5.target_brackets_box(_target_firing), box)
