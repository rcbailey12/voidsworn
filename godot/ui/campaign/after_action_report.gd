extends RefCounted
## AR-A Spotlight Report. Reads the settled battle, not the post-repair fleet.

const GS = preload("res://ui/theme/glass_shell.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const UiScale = preload("res://ui/ui_scale.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const KILL_POINTS := 150
const TAKEN_WEIGHT := 0.25
const SCORE_KEYS := ["kills", "damage_dealt", "damage_taken"]
const HEADERS := ["Ship / captain", "Kills", "Damage dealt", "Damage taken", "Hull left", "Captain XP"]
const WIDTHS := [188, 48, 116, 116, 72, 128]
const TABLE_WIDTH := 760.0


static func source(summary: Dictionary, run) -> Dictionary:
	# The settled battle report on the run (issue 2078) owns the rollups and LostShipRecords.
	# Only trust it when this summary came from the same settlement; older saves keep their summary.
	var report := summary.duplicate()
	var saved = run.get("last_battle_report") if run is Dictionary else null
	if summary.has("ship_rollups") and saved is Dictionary and saved.has("ship_rollups"):
		report["ship_rollups"] = saved["ship_rollups"]
		report["lost_ship_records"] = saved.get("lost_ship_records", [])
	return report


static func with_fleet_facts(rows: Array, C) -> Array:
	# Flagship and maximum hull are not on 2078's rollup. Read them from the run without
	# writing to the saved report. A lost ship has no hull left, so it needs no maximum.
	var out := []
	var flag_uid: String = str(C.RUN.get("flagUid", "")) if C != null and C.RUN is Dictionary else ""
	var fleet: Array = C.RUN.get("fleet", []) if C != null and C.RUN is Dictionary else []
	for row in rows:
		var copy: Dictionary = row.duplicate()
		copy["flagship"] = not flag_uid.is_empty() and str(row["ship_uid"]) == flag_uid
		for ship in fleet:
			if ship.get("uid") == row["ship_uid"]:
				copy["hull_max"] = float(C.derive(ship)["maxHp"])
				break
		out.append(copy)
	return out


static func fleet_rows(rollups: Dictionary) -> Array:
	var ids := rollups.keys()
	# Unit ids follow deployment order. Keep that order after save JSON sorts the keys as text.
	ids.sort_custom(func(a, b): return str(a).naturalnocasecmp_to(str(b)) < 0)
	var rows := []
	for id in ids:
		var row: Dictionary = rollups[id]
		if row.get("side") == "player" and row.get("ship_uid", "") != "":
			rows.append(row)
	return rows


static func score(row: Dictionary) -> float:
	return KILL_POINTS * float(row["kills"]) + float(row["damage_dealt"]) + TAKEN_WEIGHT * float(row["damage_taken"])


static func mvp(rows: Array) -> Dictionary:
	var best := {}
	for row in rows:
		if best.is_empty() or _beats(row, best):
			best = row
	return best


static func _beats(a: Dictionary, b: Dictionary) -> bool:
	var delta := score(a) - score(b)
	if delta != 0.0:
		return delta > 0.0
	for key in SCORE_KEYS:
		if a[key] != b[key]:
			return a[key] > b[key]
	# Keep fleet order if even the flagship tie-break is tied.
	return a.get("flagship", false) and not b.get("flagship", false)


static func append(ui, parent: VBoxContainer, report: Dictionary, width: float, open_loss: Callable) -> bool:
	var rows := fleet_rows(report.get("ship_rollups", {}))
	if rows.is_empty():
		return false
	rows = with_fleet_facts(rows, ui.C)
	var table := ui.vbox(5) as VBoxContainer
	table.name = "SpotlightReport"
	parent.add_child(table)
	var k: float = ui.k
	var best := mvp(rows)
	var strip := PanelContainer.new()
	strip.theme_type_variation = UiF2.VAR_PANEL
	strip.add_theme_stylebox_override("panel", UiF2.make_stylebox("tab_active_normal.png", k, 12.0, 10.0))
	var spotlight := ui.vbox(2) as VBoxContainer
	strip.add_child(spotlight)
	var captain: Dictionary = best["captain"]
	var spotlight_name := "%s / %s" % [best["ship_name"], captain["full_name"]]
	spotlight.add_child(Kit.label(spotlight_name.to_upper(), 28, k, GS.TEXT, GS.sheet_name()))
	var kills := int(best["kills"])
	var why := "MVP: %d %s, %s damage dealt" % [kills, "kill" if kills == 1 else "kills", figure(best["damage_dealt"])]
	var reason := Kit.label(why, 18, k, GS.TEXT)
	reason.name = "MvpReason"
	# R177 (issue 4015): how the MVP is scored is this line's hover, not two lines under the table.
	reason.tooltip_text = formula_text()
	reason.mouse_filter = Control.MOUSE_FILTER_PASS
	spotlight.add_child(reason)
	table.add_child(strip)

	var losses := {}
	for loss in report.get("lost_ship_records", []):
		losses[loss["ship_id"]] = loss
	var dealt_max := 1.0
	var taken_max := 1.0
	for row in rows:
		dealt_max = maxf(dealt_max, float(row["damage_dealt"]))
		taken_max = maxf(taken_max, float(row["damage_taken"]))
	var wide := width >= TABLE_WIDTH
	if wide:
		var headers := ui.hbox(8) as HBoxContainer
		headers.name = "ReportHeaders"
		for i in HEADERS.size():
			var header: Label = Kit.label(HEADERS[i], 17, k, GS.TEXT2, GS.sheet_medium(), false)
			if i > 0:
				header.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			_cell(headers, header, i, k)
		table.add_child(headers)
	for row in rows:
		table.add_child(GS.thin_bar(k, 0.0, GS.SHEET_HAIR, 0.0, 1.0, GS.SHEET_HAIR))
		var line: BoxContainer = ui.hbox(8) if wide else ui.vbox(4)
		line.set_meta("ship_uid", row["ship_uid"])
		line.set_meta("lost", row["lost"])
		table.add_child(line)
		var col := T3.colour(&"danger") if row["lost"] else GS.TEXT   # the kit's one loss meaning; "(Lost)" carries it too
		var identity := ui.vbox(2) as VBoxContainer
		identity.add_child(Kit.label(str(row["ship_name"]) + ("  (Lost)" if row["lost"] else ""), 19, k, col, GS.sheet_medium()))
		identity.add_child(Kit.label(str(row["captain"]["full_name"]), 17, k, GS.TEXT2))
		if row["lost"] and losses.has(row["ship_uid"]):
			var link := Kit.button("View loss record", k, "quiet", open_loss.bind(losses[row["ship_uid"]]), 17)
			link.name = "ViewKillmail"
			link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			identity.add_child(link)
		var stats: Array[Control] = [
			_value(ui, str(int(row["kills"])), col, -1.0, GS.TEXT2, wide),
			_value(ui, figure(row["damage_dealt"]), col, float(row["damage_dealt"]) / dealt_max, Color(GS.MAP_EMBER, 0.40), wide),
			_value(ui, figure(row["damage_taken"]), col, float(row["damage_taken"]) / taken_max, Color(GS.TEXT2, 0.36), wide),
			_value(ui, _hull(ui, row), col, -1.0, GS.TEXT2, wide),
			_value(ui, "+" + figure(row["captain_xp"]), col, -1.0, GS.TEXT2, wide),
		]
		if _promoted(row, report.get("xp", [])):
			var rank: String = ui.C.rankName(row["captain"])
			var promoted_lbl: Label = Kit.label("Promoted", 17, k, GS.TEXT2)
			var promotion: Label = Kit.label(rank, 17, k, GS.TEXT2, GS.sheet_medium(), true, WIDTHS[5] - 2.0)
			if wide:
				promoted_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
				promotion.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			promotion.name = "Promotion"
			promotion.tooltip_text = "Promoted to " + rank
			promotion.mouse_filter = Control.MOUSE_FILTER_PASS
			stats[4].add_child(promoted_lbl)
			stats[4].add_child(promotion)
		if wide:
			_cell(line, identity, 0, k)
			for i in stats.size():
				_cell(line, stats[i], i + 1, k)
		else:
			line.add_child(identity)
			var grid := GridContainer.new()
			grid.columns = 2
			grid.add_theme_constant_override("h_separation", UiScale.px(8, k))
			grid.add_theme_constant_override("v_separation", UiScale.px(4, k))
			for i in stats.size():
				var stat := ui.vbox(2) as VBoxContainer
				stat.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				stat.add_child(Kit.label(HEADERS[i + 1], 17, k, GS.TEXT2))
				stat.add_child(stats[i])
				grid.add_child(stat)
			line.add_child(grid)
	table.add_child(GS.thin_bar(k, 0.0, GS.SHEET_HAIR, 0.0, 1.0, GS.SHEET_HAIR))
	return true


static func formula_text() -> String:
	return "MVP score = %d per kill + damage dealt + %d%% of damage taken.\nTies go to kills, then damage dealt, damage taken and flagship." % [KILL_POINTS, roundi(TAKEN_WEIGHT * 100)]


static func _cell(line: BoxContainer, cell: Control, column: int, k: float) -> void:
	cell.custom_minimum_size.x = maxf(cell.custom_minimum_size.x, UiScale.px(WIDTHS[column], k))
	if column in [0, 2, 3, 5]:
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.size_flags_stretch_ratio = WIDTHS[column]
	line.add_child(cell)


static func _value(ui, text: String, col: Color, share := -1.0, tint := GS.TEXT2, right_align := false) -> VBoxContainer:
	var value := ui.vbox(2) as VBoxContainer
	var number: Label = Kit.label(text, 17, ui.k, col, GS.num(), false)
	if right_align:
		number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.add_child(number)
	if share >= 0.0:
		value.add_child(GS.thin_bar(ui.k, share, tint, 0.0, 3.0, Color(GS.SHEET_HAIR, 0.5)))
	return value


static func _hull(ui, row: Dictionary) -> String:
	var hp := float(row["hull_remaining"])
	if hp <= 0:
		return "0%"
	var mx := float(row.get("hull_max", 0))
	if mx > 0:
		return "%d%%" % clampi(roundi(hp / mx * 100), 1, 100)
	# A survivor no longer in the fleet has hull points but no maximum to compare.
	return "%s HP" % ui.C.hull_text(hp)


static func _promoted(row: Dictionary, xp: Array) -> bool:
	# The settled XP lines own promotion; match them by the captain's stable id.
	for entry in xp:
		if entry["cap"].get("captain_id") == row["captain"]["captain_id"]:
			return entry["up"]
	return false


static func figure(value: float) -> String:
	var parts := ("%.2f" % value).split(".")
	var whole: String = parts[0]
	var grouped := ""
	while whole.length() > 3:
		grouped = "," + whole.right(3) + grouped
		whole = whole.left(-3)
	var fraction: String = parts[1].rstrip("0")
	return whole + grouped + ("" if fraction.is_empty() else "." + fraction)
