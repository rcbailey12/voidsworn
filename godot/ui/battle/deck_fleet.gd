extends RefCounted
## The fleet strip uses roster order, including losses. Only the page and the last pick live on the ledger.

const DeckParts := preload("res://ui/battle/deck_parts.gd")
const T3HullGauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const PITCH := 100.0
const ARROWS := 34.0
const LENGTH := {"Frigate": 54, "Wing": 54, "Destroyer": 66, "Cruiser": 72, "Carrier": 72, "Battleship": 88, "Dreadnought": 88.0}


static func width(count: int) -> float:
	return count * PITCH + 20.0 - 2.0   # 20 extra for the pick, no gap after the last tile


static func build(ledger, capacity: int) -> void:
	var rows: Array = ledger.rows
	var picked := rows.find_custom(func(row: Dictionary) -> bool: return row.get("sel", false) and row.get("status") != "Lost")
	if picked < 0:
		picked = rows.find_custom(func(row: Dictionary) -> bool: return row.get("status") == "Acting")
	var id := str(rows[picked].id) if picked >= 0 else ""
	var pages := ceili(float(rows.size()) / capacity)
	var page: int = ledger.fleet_page
	if picked >= 0 and (id != ledger._fleet_id or capacity != ledger._fleet_rows):
		page = floori(float(picked) / capacity)
	page = clampi(page, 0, maxi(0, pages - 1))
	# If the selected ship just died, hold its wider seat until the next pick.
	if picked < 0 and rows.any(func(row): return row.get("status") == "Lost" and str(row.id) == ledger._fleet_id):
		id = ledger._fleet_id
	ledger._fleet_id = id
	ledger._fleet_rows = capacity
	ledger.fleet_page = page
	var first := page * capacity
	var shown := mini(capacity, rows.size() - first)
	ledger.fleet_fit = {"shown": shown, "total": rows.size(), "page": page, "pages": pages}
	var strip: Rect2 = ledger.rail_r
	var x := strip.position.x
	for i in range(first, first + shown):
		var row: Dictionary = rows[i]
		var w: float = (118.0 if str(row.id) == id else 98.0) * ledger.k
		_tile(ledger, Rect2(x, strip.position.y, w, strip.size.y), row, i == picked)
		x += w + 2.0 * ledger.k
	if pages > 1:
		_arrow(ledger, -1, page > 0, "Previous")
		_arrow(ledger, 1, page + 1 < pages, "Next")


static func _arrow(ledger, step: int, enabled: bool, label: String) -> void:
	var rail: Rect2 = ledger.rail_r
	var k: float = ledger.k
	var box := Rect2(rail.end.x - 32 * k, rail.position.y + (49 * k if step > 0 else 0.0), 32 * k, 47 * k)
	var tip := "%s fleet page (%d / %d)." % [label, ledger.fleet_page + 1, ledger.fleet_fit.pages]
	var hi: int = ledger._hit(box, "fleet_page" if enabled else "", step, tip)
	ledger._panel(box, "btn" if enabled else "btn_disabled", false, hi)
	ledger._glyph("next" if step > 0 else "back", box.get_center() - Vector2.ONE * ledger.px(11), 22, ledger.TEXT if enabled else ledger.TEXT3)


static func _tile(ledger, box: Rect2, row: Dictionary, picked: bool) -> void:
	var lost: bool = row.get("status") == "Lost"
	var done := bool(row.get("done", false))
	var tip: String = ledger._fleet_tip(row)
	if picked:
		tip += "\n" + ledger.detail_bb + ledger._captain_hover()
	var hi: int = ledger._hit(box, "pick" if ledger._pickable(row) else "", row.id, tip)
	ledger._panel(box, "fleet", false, hi)
	var hp := float(row.get("hp", 0))
	var share := clampf(hp / maxf(1.0, float(row.get("maxHp", 1))), 0.0, 1.0)
	_hull(ledger, box, row, share, done, lost)
	var k: float = ledger.k
	var cy := box.position.y + 72.0 * k
	if lost:
		var w: float = ledger._width("Lost", ledger.f_med, 17)
		ledger._text(box.get_center().x - w * 0.5, cy - ledger._text_h(ledger.f_med, 17) * 0.5, "Lost", ledger.f_med, 17, ledger.TEXT2, "fleet_lost")
		return
	var figures := [["", Campaign.hull_text(hp), ledger.DMG if share < 0.35 else (ledger.TEXT2 if done else ledger.TEXT)]]
	if int(row.get("burn", 0)) > 0:
		figures.append(["flame", str(row.burn), ledger.T3.colour(&"warn")])
	if done:
		figures.append(["check", "", ledger.TEXT2])
	elif not ledger.enemy_turn() and row.get("status") in ["Acting", "Up"] and row.has("move"):
		figures.append(["move", str(row.move), ledger.TEXT])
	_figures(ledger, box, figures, cy, picked)
	if picked or row.get("status") == "Acting":
		ledger._rect(Rect2(box.get_center().x - 34 * k, box.end.y - 7 * k, 68 * k, 3.4 * k), ledger.EMBER)


static func _figures_width(ledger, figures: Array, icon: float) -> float:
	var total := 0.0
	for figure: Array in figures:
		total += float(ledger._width(figure[1], ledger.f_num, 17))
		if figure[0] != "":
			total += icon
	return total


static func _figures(ledger, box: Rect2, figures: Array, cy: float, picked := false) -> void:
	var k: float = ledger.k
	var room := box.size.x - 4.0 * k
	var icon_px := 20.0
	var icon: float = ledger.px(icon_px)
	var total := _figures_width(ledger, figures, icon)
	if total > room:
		icon_px = 16.0
		icon = ledger.px(icon_px)
		total = _figures_width(ledger, figures, icon)
	if not picked and total > room and figures.any(func(f: Array) -> bool: return f[0] == "flame") and figures.any(func(f: Array) -> bool: return f[0] == "move"):
		figures = figures.filter(func(f: Array) -> bool: return f[0] != "move")
		total = _figures_width(ledger, figures, icon)
	var gap := clampf((room - total) / maxi(1, figures.size() - 1), 0.0, 5.0 * k)
	var x := box.get_center().x - (total + gap * (figures.size() - 1)) * 0.5
	for figure: Array in figures:
		if figure[0] != "":
			ledger._glyph(figure[0], Vector2(x + gap, cy - icon * 0.5), icon_px, figure[2])
			x += gap + icon
		x += ledger._text(x, cy - ledger._text_h(ledger.f_num, 17) * 0.5, figure[1],
			ledger.f_num, 17, figure[2], "fleet_" + (figure[0] if figure[0] != "" else "hull"), figure[2] == ledger.DMG)


static func _hull(ledger, box: Rect2, row: Dictionary, share: float, done: bool, lost: bool) -> void:
	var k: float = ledger.k
	var c := Vector2(box.get_center().x, box.position.y + 31 * k)
	var code := Icons.silhouette_id(str(row.get("code", "")))
	var length := float(LENGTH.get(row.get("cls", ""), 72))
	var full := float(row.get("shMax", 0))
	# Reserve 15 design px at each end for the ring, its stroke and the tile rim.
	if full > 0:
		length = minf(length, box.size.x / k - 30.0)
	var gauge := T3HullGauge.new()
	gauge.k = k
	gauge.spec = {"code": code, "left": 0.0 if lost else share, "gone": 0.0 if lost else 1.0 - share,
		"tone": &"edge_lit" if done else &"hull"}
	var edge := maxf(1.0, roundf(k))
	gauge.size = Vector2(length, 26) * k + Vector2.ONE * 2.0 * edge
	var shift := Transform2D(0.0, c - gauge.size * 0.5)
	var pieces := gauge.pieces()
	gauge.free()
	var hull_size := Vector2(length, 1.0) * k
	# Keep the gauge's area cuts and UVs. DeckParts paints these polygons with one colour per piece.
	for piece: Dictionary in pieces:
		if piece.kind == "hollow":   # The gauge fits the whole silhouette inside its box.
			var bounds := Rect2(piece.points[0], Vector2.ZERO)
			for point: Vector2 in piece.points:
				bounds = bounds.expand(point)
			hull_size = bounds.size
		piece.points = shift * piece.points
		piece.cols = PackedColorArray([piece.col])
	ledger.marks.append({"k": "part", "fn": DeckParts._paint, "args": [pieces]})
	if not lost and full > 0:
		var radii := DeckParts.ring_radii(hull_size, k)
		ledger.marks.append({"k": "part", "fn": DeckParts.ring,
			"args": [c, radii, float(row.get("shp", 0)) / full, k, done]})
