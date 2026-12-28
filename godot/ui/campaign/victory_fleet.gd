extends RefCounted
## VC-A. Only ships in the settled report fought. Read the hull they take into the next fight from the fleet.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Gauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")
const Sections := preload("res://ui/battle/ship_section_state.gd")
const HullTable := preload("res://render/hull_table.gd")
const Keel := preload("res://ui/battle/icons/keel_icons.gd")
const Report := preload("res://ui/campaign/after_action_report.gd")
const RewardCard := preload("res://ui/campaign/reward_card.gd")


static func renown_gain(C, kind: String, kills: int) -> float:
	var was := {"sector": C.RUN["sector"], "stats": C.RUN["stats"].duplicate()}
	was["stats"]["battles"] -= 1.0
	was["stats"]["kills"] -= float(kills)
	if kind == "elite": was["stats"]["elites"] -= 1.0
	if kind == "boss": was["stats"]["bosses"] -= 1.0
	return float(C.runRenown()) - float(C.runRenownOf(was))


static func renown(ui, kind: String, kills: int) -> Control:
	var tip := "This run has earned %s Renown so far. It is paid when the run ends." % ui.C.numstr(ui.C.runRenown())
	var pill := T3.stat_pill("+%s" % ui.C.numstr(renown_gain(ui.C, kind, kills)), "Renown", &"money", "renown", ui.k, tip)
	pill.name = "VictoryRenown"
	return pill


static func build(ui, rows: Array, d: Dictionary) -> Control:
	var well := T3.recess(PanelContainer.new(), ui.k)
	well.name = "VictoryFleet"
	var flow: HFlowContainer = ui.flow(14)
	flow.alignment = FlowContainer.ALIGNMENT_CENTER
	# Five compact tiles fit the 1040 dialog, or six with less air, so 12 ships take two rows.
	flow.add_theme_constant_override("h_separation", Kit.px(24 if rows.size() == 6 or rows.size() > 10 else 40, ui.k))
	well.add_child(flow)
	var entries := []
	var classes := []
	for row in rows:
		var ship = ui.C._ship(row["ship_uid"])
		var tpl: String = ship["tpl"] if ship != null else row.get("ship_template", "")
		var hull: Dictionary = ui.C.HULLS.get(tpl, {})
		var cp := int(hull.get("cp", 0))
		var code := ""
		if not hull.is_empty():
			code = HullTable.template_code(ui.C.factionOfTpl(tpl), hull["cls"], tpl, HullTable.reviewed_ships())
		if not classes.has(cp): classes.append(cp)
		entries.append({"row": row, "ship": ship, "cp": cp, "code": code})
	classes.sort()
	classes.reverse()
	var width := 140 if rows.size() >= 4 else 188
	var patched := float(d.get("fieldPatch", 0.0)) > 0.0
	# Two rows of ships and a short window each take a lower berth, so the whole card fits one screen (issue 4864).
	var tall: int = [61, 40, 28][int(rows.size() > 6) + int(ui.get_viewport().get_visible_rect().size.y < Kit.px(1000, ui.k))]
	var best := Report.mvp(Report.with_fleet_facts(rows, ui.C))
	for entry in entries:
		var factor: float = [1.0, 0.86, 0.72][mini(2, classes.find(entry.cp))]
		flow.add_child(_tile(ui, entry.row, entry.ship, entry.code, factor, width, tall, patched, best))
	return well


static func _tile(ui, row: Dictionary, ship, code: String, factor: float, width: int, tall: int, patched: bool, best: Dictionary) -> Control:
	var k: float = ui.k
	var tile: VBoxContainer = ui.vbox(3)
	tile.custom_minimum_size.x = Kit.px(width, k)
	tile.set_meta("ship_uid", row["ship_uid"])
	var lost: bool = row["lost"]
	var title := Kit.label(str(row["ship_name"]).to_upper(), 19, k, T3.colour(&"text_dim" if lost else &"text"), GS.sheet_name(), true, width - 2)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var head: HFlowContainer = ui.flow(6)
	head.alignment = FlowContainer.ALIGNMENT_CENTER
	head.size_flags_vertical = Control.SIZE_EXPAND | Control.SIZE_SHRINK_END
	if row["ship_uid"] == best["ship_uid"]:
		var crown := RewardCard.mark("crown", k, T3.colour(&"money"), true)
		crown.custom_minimum_size = Vector2.ONE * Kit.px(18, k)
		head.add_child(crown)
		head.add_child(Kit.label("MVP", 17, k, T3.colour(&"money"), GS.sheet_medium(), false))
	head.add_child(title)
	tile.add_child(head)
	var berth := CenterContainer.new()
	berth.custom_minimum_size.y = Kit.px(tall, k)
	berth.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tile.add_child(berth)
	var outline := Outline.new()
	berth.add_child(outline)
	var box := Vector2(mini(170, width), tall) * factor
	tile.tooltip_text = "%s took %s damage, shields included." % [row["ship_name"], Report.figure(row["damage_taken"])]
	if lost or ship == null:
		outline.setup(k, {"code": code, "left": 1.0, "tone": &"text_dim"}, box)
		outline.modulate.a = 0.45
		if lost:
			var mark := T3.icon_chip("lost", "", "Lost", &"danger", k)
			mark.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			tile.add_child(mark)
		return tile

	var hp := int(ship["hp"])
	var full := int(ui.C.derive(ship)["maxHp"])
	var missing := maxi(0, full - hp)
	var patch := maxf(0, hp - float(row["hull_remaining"])) if patched else 0.0
	var low := GS.hull_tint(hp, full, GS.HULL) == GS.HULL_LOW or is_equal_approx(hp, full * GS.HULL_WARN_FRACTION)
	var tone := &"danger" if low else &"hull"
	var gone := float(missing) / full
	if Kit.silhouette(code) != null: outline.sections(ship.get("yard_sections"), missing, full)
	if not outline.cuts.is_empty(): gone = 0.0
	outline.setup(k, {"code": code, "left": 1.0 - gone, "gone": gone, "tone": tone}, box)
	var bar := HullBar.new()
	bar.setup(k, {"hp": hp, "full": full, "patch": patch, "tone": tone}, Vector2(width, 11))
	tile.add_child(bar)
	var figures: HBoxContainer = ui.hbox(4)
	var icon := TextureRect.new()
	icon.texture = Keel.glyph("hull", true)
	icon.self_modulate = T3.colour(tone)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size.x = Kit.px(20, k)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	figures.add_child(icon)
	figures.add_child(Kit.label(str(hp), 18, k, T3.colour(tone), GS.num_bold(), false))
	figures.add_spacer(false)
	if missing > 0:
		figures.add_child(Kit.label("-%d" % missing, 18, k, T3.colour(&"warn"), GS.num(), false))
	tile.add_child(figures)
	var xp := Experience.new()
	xp.setup(k, ship["cap"], row["captain_xp"], ui.C.RANK_XP, int(row["kills"]))
	tile.add_child(xp)
	var material := "carapace" if ui.C.RUN["fac"] == "chorus" else "hull"
	if missing > 0:
		tile.tooltip_text += "\n%s needs %d %s to be full." % [row["ship_name"], missing, material]
	tile.tooltip_text += "\n%s %s" % [ship["cap"]["full_name"], "holds the top rank." if ship["cap"]["xp"] >= ui.C.RANK_XP.back() else "gained %d XP." % row["captain_xp"]]
	return tile


# Section damage predates the patch. Share today's deficit, then the remaining hull, in stern to bow order.
class Outline extends Gauge:
	var cuts: Array[Vector2] = []

	func sections(saved, missing: int, full: int) -> void:
		if not saved is Dictionary or missing == 0: return
		var weight := PackedFloat64Array()
		var capacity := PackedFloat64Array()
		for key in ["eng", "mid", "prow"]:
			var part: Dictionary = saved.get(key, {})
			capacity.append(float(part.get("max", 0)))
			weight.append(maxf(0, capacity[-1] - float(part.get("hp", 0))))
		var damage := Sections.share(weight, missing)
		if damage == PackedInt32Array([0, 0, 0]): return
		for i in damage.size(): capacity[i] = maxf(0, capacity[i] - damage[i])
		var left := Sections.share(capacity, full - missing)
		var end := 0
		for i in damage.size():
			end += left[i] + damage[i]
			if damage[i] > 0: cuts.append(Vector2(end - damage[i], end) / full)

	func pieces() -> Array:
		var out := super.pieces()
		if cuts.is_empty() or out.is_empty(): return out
		var mask := OrdersKit.silhouette(spec.code)
		if mask == null: return out
		var body: PackedVector2Array = out.back().points
		var box := Rect2(body[0], Vector2.ZERO)
		for point in body: box = box.expand(point)
		var area := _area(spec.code)
		for cut in cuts:
			var x := _cut(area, cut.x)
			var strip := Rect2(box.position + Vector2.RIGHT * box.size.x * x, Vector2(box.size.x * (_cut(area, cut.y) - x), box.size.y))
			_add_stripes(out, "gone", _corners(strip), strip, box, mask)
		return out


class HullBar extends Gauge:
	func pieces() -> Array:
		var out := []
		var box := Rect2(Vector2.ZERO, size)
		var end: float = size.x * spec.hp / spec.full
		var start: float = end - size.x * spec.patch / spec.full
		_add(out, "left", T3.colour(spec.tone), _corners(Rect2(0, 0, start, size.y)), box, null)
		_add(out, "patch", GS.VERD, _corners(Rect2(start, 0, end - start, size.y)), box, null)
		if end < size.x:
			var strip := Rect2(end, 0, size.x - end, size.y)
			_add_stripes(out, "gone", _corners(strip), strip, box, null)
		var tick := float(Kit.px(2, k))
		_add(out, "tick", Color.WHITE, _corners(Rect2(clampf(end - tick / 2, 0, size.x - tick), 0, tick, size.y)), box, null)
		return out


class Experience extends HBoxContainer:
	var stack := Control.new()
	var track := HBoxContainer.new()

	func setup(k: float, cap: Dictionary, gain: int, levels: Array, kills: int) -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_theme_constant_override("separation", Kit.px(4, k))
		var xp := int(cap["xp"])
		var rank := int(cap["rank"])
		if xp >= levels.back():   # a full bar has no room for XP, so the top rank shows what the ship did (issue 4864)
			custom_minimum_size.y = Kit.px(24, k)
			add_child(Kit.label("RANK " + ["0", "I", "II", "III", "IV", "V", "VI"][rank], 17, k, GS.VERD if xp - gain < levels.back() else GS.TEXT, GS.sheet_medium(), false))
			add_spacer(false)
			add_child(Kit.label("MAX" if kills < 1 else "%d KILL%s" % [kills, "" if kills == 1 else "S"], 17, k, GS.TEXT2, GS.sheet_medium(), false))
			for unused in [stack, track]:   # in the tree, so they are freed with the tile
				unused.visible = false
				add_child(unused)
			return
		stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stack.custom_minimum_size = Vector2(Kit.px(18, k), Kit.px(24, k))
		stack.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(stack)
		for i in rank + 1:
			var mark := TextureRect.new()
			mark.texture = Keel.glyph("expand", true)
			mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			mark.size = Vector2.ONE * stack.custom_minimum_size.x
			mark.position.y = Kit.px(3 + (rank * 0.5 - i) * 4, k)
			mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
			mark.self_modulate = GS.VERD if xp - gain < levels[i] else GS.TEXT
			stack.add_child(mark)
		var span := float(levels[rank + 1] - levels[rank])
		var before := floori(10 * (xp - gain - levels[rank]) / span)
		var after := floori(10 * (xp - levels[rank]) / span)
		track.add_theme_constant_override("separation", Kit.px(1, k))
		track.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		track.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		track.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(track)
		for i in 10:
			var pip := ColorRect.new()
			pip.color = GS.TEXT if i < before else (GS.VERD if i < after else T3.colour(&"track"))
			pip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			pip.custom_minimum_size.y = Kit.px(13, k)
			pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
			track.add_child(pip)
		if gain > 0: add_child(Kit.label("+%d XP" % gain, 17, k, GS.VERD, GS.sheet_medium(), false))
