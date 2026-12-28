extends RefCounted
## ME-A. The route, resources and immediate threat share one readout over the chart.

const View := preload("res://campaign/campaign_view.gd")
const Frames := preload("res://ui/campaign/map_frames.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const Gauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")
const COND_INK := {"shield": &"shield", "coins": &"money", "shop_price": &"danger", "repair": &"danger", "war_banner": &"warn"}


# Issue 4907 (note_008): read-only 6A persistent-pursuit cue for the active living Hunter.
static func hunter_pursuit(C) -> String:
	var N = View.hunter_read(C)
	if not (N is Dictionary) or C.jt(N.get("dead")) or float(C.z0(N.get("met"))) >= 3.0: return ""
	if C.jt(View.hunter_beh(C, N).get("revive")):
		return "Final hunt" if C.jt(N.get("revived")) else "Rebuilds once when destroyed"
	return "Pursues until destroyed"


static func facts(C, fleet_hidden: bool, show_clock: bool) -> Dictionary:
	var header := View.header(C)
	var purse := View.purse(C)
	var bio := purse.has("bio")
	var amount: String = C.numstr(purse.bio if bio else purse.credits)
	for i in range(amount.get_slice(".", 0).length() - 3, 0, -3):
		amount = amount.insert(i, ",")
	var notes := View.sector_notes(C)
	var effects := []
	var rule: String = notes.cond_d
	for row: Dictionary in C.SECTOR_CONDS.values():
		if row.n != notes.cond_n: continue
		if row.has("war"): effects.append(["war_banner", ""])
		if row.has("regen"): effects.append(["shield", "-" + C.pct(1.0 - row.regen)])
		if row.has("price"): effects.append(["shop_price", "+" + C.pct(row.price - 1.0)])
		if row.has("repair"): effects.append(["repair", "-" + C.pct(1.0 - row.repair)])
		if row.has("cred"): effects.append(["coins", "+" + C.pct(row.cred)])
		# The two cover penalties live only in the parenthesized part of the table description.
		var terrain: String = row.get("terr", "")
		if terrain in ["neb", "debris"]:
			var aim := absi(str(row.d).get_slice("(", 1).get_slice(" ", 0).to_int())
			if terrain == "neb": effects.append(["nebula", ""])
			effects.append(["focus", "-%d" % aim])
			rule = "Thick nebulae cover every battlefield. Ships inside a nebula are %d harder to hit. They fire out normally." % aim
			if terrain == "debris":
				rule = "Every battlefield has more debris. Ships in debris are %d harder to hit. Battles pay %s more %s." % [aim, C.pct(row.cred), "biomass" if bio else "credits"]
		if row.has("war"):
			rule = "Route fights draw reinforcements for one side or the other. The gate fight draws none. Battles pay %s more %s." % [C.pct(row.cred), "biomass" if bio else "credits"]
		if row.has("regen"):
			rule = "Ion storms sweep every battlefield, and shields recharge %s slower on both sides." % C.pct(1.0 - row.regen)
		if row.has("price"):
			var prices: String = C.pct(row.price - 1.0)
			var repairs: String = C.pct(1.0 - row.repair)
			rule = "Growth Cradle costs rise %s. Regrowth restores %s less. Battles yield %s more biomass." % [prices, repairs, C.pct(row.cred)] if bio else \
				"Supply lines are cut: shipyards charge %s more and repairs restore %s less, but battles pay %s more credits." % [prices, repairs, C.pct(row.cred)]
		break
	var hunter := View.hunter(C) if show_clock and header.fights > 0 else {}
	return {"sector": "Sector " + header.sector_roman, "jump": "%d / %d" % [header.jump, header.jumps],
		"tip": "Sector %s\n%s\nJump %d of %d" % [header.sector_roman, header.region, header.jump, header.jumps],
		"effects": effects, "rule": notes.cond_n + "\n" + rule,
		"currency": "Biomass" if bio else "Credits", "money": amount,
		"cp": C.numstr(purse.cp) + " / " + C.numstr(purse.cp_cap),
		"hunter": hunter,
		"hunter_pursuit": hunter_pursuit(C) if not hunter.is_empty() else "",
		"fleet": View.fleet_rows(C) if fleet_hidden else []}


static func _icon(id: String, ink: Color, k: float) -> TextureRect:
	var mark := TextureRect.new()
	mark.name = id
	mark.custom_minimum_size = Vector2.ONE * Kit.px(24, k)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mark.texture = Icons.glyph(id, mark.custom_minimum_size.x <= 18)
	mark.self_modulate = ink
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return mark


static func _group(ui, row: HBoxContainer, id: String, tip: String) -> HBoxContainer:
	var group: HBoxContainer = ui.hbox(6)
	group.name = id
	group.tooltip_text = tip
	group.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(group)
	return group


static func build(ui, C, fleet_hidden: bool, show_clock: bool) -> Control:
	var f := facts(C, fleet_hidden, show_clock)
	var k: float = ui.k
	var bar := PanelContainer.new()
	bar.name = "MapStatusBar"
	bar.add_theme_stylebox_override("panel", Frames.well(k, 16, 10))
	var rows: VBoxContainer = ui.vbox(6)
	bar.add_child(rows)
	var row: HBoxContainer = ui.row0(22)
	rows.add_child(row)
	var sector := _group(ui, row, "SectorJump", f.tip)
	sector.add_child(ui._sheet_words(f.sector, 20, GS.TEXT, true))
	sector.add_child(ui.hgap(4))
	sector.add_child(ui._sheet_words("Jump", 17, GS.TEXT2))
	sector.add_child(ui.num(f.jump, 19, GS.TEXT))
	if not f.effects.is_empty():
		var marks: HBoxContainer = ui.row0(10)
		for effect: Array in f.effects:
			var ink: Color = Kit.colour(COND_INK[effect[0]]) if COND_INK.has(effect[0]) else GS.TEXT
			var pair: HBoxContainer = ui.row0(3)
			pair.add_child(_icon(effect[0], ink, k))
			if effect[1] != "": pair.add_child(ui.num(effect[1], 18, ink))
			marks.add_child(pair)
		var chip: Control = ui._condition_chip(marks, f.rule)
		chip.name = "SectorCondition"
		chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		chip.add_theme_stylebox_override("panel", Kit.art_box("t3_pill", k))
		row.add_child(chip)
	var money := _group(ui, row, "MapCurrency", f.currency)
	money.add_child(_icon("bio" if f.currency == "Biomass" else "credit_cost", Kit.colour(&"money"), k))
	money.add_child(ui._sheet_words(f.currency, 17, GS.TEXT2))
	money.add_child(ui.num(f.money, 21, Kit.colour(&"money")))
	var cp := _group(ui, row, "MapCP", "Command points")
	cp.add_child(_icon("cp_slot", GS.TEXT, k))
	cp.add_child(ui._sheet_words("CP", 17, GS.TEXT2))
	cp.add_child(ui.num(f.cp, 19, GS.TEXT))
	if not f.hunter.is_empty():
		var tip := "Hunter clock %s of %s" % [C.numstr(f.hunter.clock), C.numstr(f.hunter.clock_max)]
		if f.hunter_pursuit != "": tip += "\n" + f.hunter_pursuit
		var clock := _group(ui, row, "HunterClock", tip)
		clock.add_child(_icon("hunter_clock", GS.HUNTER, k))
		clock.add_child(GS.pips(k, f.hunter.clock, GS.HUNTER, 11, 11, 4, int(f.hunter.clock_max), GS.TEXT3))
		if f.hunter_pursuit != "":
			var cue: Label = ui._sheet_words(f.hunter_pursuit, 17, GS.TEXT2)
			cue.name = "HunterPursuit"
			cue.autowrap_mode = TextServer.AUTOWRAP_OFF
			clock.add_child(cue)
	if not f.fleet.is_empty():
		var ships := GridContainer.new()
		ships.name = "FleetOutlines"
		ships.columns = 5
		ships.add_theme_constant_override("v_separation", 0)
		row.add_child(ships)
		for ship: Dictionary in f.fleet:
			var hull := Gauge.new()
			hull.setup(k, {"code": ship.hull_code, "left": ship.frac, "flag": ship.flagship}, Vector2(52, 22))
			hull.tooltip_text = "%s\nHull %s / %s" % [ship.name, C.hull_text(ship.hp), C.hull_text(ship.max_hp)]
			hull.mouse_filter = Control.MOUSE_FILTER_PASS
			ships.add_child(hull)
	return bar


# Measure after attachment. Wrap whole groups, keeping each mark with its figure.
static func fit(ui, bar: Control, width: float) -> void:
	var rows := bar.get_child(0)
	var line: HBoxContainer = rows.get_child(0)
	var inner_w: float = width - float(ui.px(32))
	while line.get_combined_minimum_size().x > inner_w and line.get_child_count() > 1:
		var next: HBoxContainer = ui.row0(22)
		rows.add_child(next)
		while line.get_child_count() > 1:
			var group: Control = line.get_child(-1)
			var trailing: float = next.get_combined_minimum_size().x + group.get_combined_minimum_size().x + ui.px(22)
			if line.get_combined_minimum_size().x <= inner_w and trailing >= line.get_combined_minimum_size().x: break
			group.reparent(next, false)
			next.move_child(group, 0)
		line = next
	bar.reset_size()
