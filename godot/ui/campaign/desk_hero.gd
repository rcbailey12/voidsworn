extends RefCounted
## NRA-2 New Run, the right half (Refs #4829): the starting fleet, the picked admiral, Mastery and Launch.
## The longest words of all the admirals hold each place, so a pick moves nothing.
const Facts := preload("res://ui/campaign/desk_facts.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const StatusBar := preload("res://ui/campaign/map_status_bar.gd")
const DeckParts := preload("res://ui/battle/deck_parts.gd")
const WeaponCard := preload("res://ui/theme/t3/t3_weapon_card.gd")
const HullTable := preload("res://render/hull_table.gd")
const Derive := preload("res://rules/derive.gd")
const COMMAND_ICONS := {"barrage": "fire_effect", "hunt": "torpedo", "surge": "ram", "iron": "shield", "restore": "repair", "scramble": "wings"}
const PAD := 12
const RING := 1.42   # a shield ring is drawn round a hull this much larger. Past the square root of 2 it clears even the corners of its box
const MASTERY_ROOM := 340   # design px. "Mastery 10/11" and "Next: Seasoned Command" on one line, with room for rounded font sizes

static func build(ui, L: Dictionary) -> Control:
	var right: VBoxContainer = ui.vbox(16)
	right.name = "DeskRight"
	right.custom_minimum_size.x = L.right
	if ui.C.ADMIRALS.has(ui.C.picked_admiral):
		var card := _padded(T3.frame(PanelContainer.new(), T3.IDENTITY, ui.k), "DeskHero", ui.k)
		var body: VBoxContainer = ui.vbox(PAD)
		for part: Control in [_fleet(ui, L.right - Kit.px(PAD, ui.k) * 2), _admiral(ui, L.right - Kit.px(PAD, ui.k) * 2)]: body.add_child(part)
		card.add_child(body)
		right.add_child(card)
		ui._desk_enter(card)
	right.add_child(_footer(ui, L.right))
	return right

static func _padded(panel: PanelContainer, id: String, k: float) -> PanelContainer:
	panel.name = id
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for edge in 4: panel.get_theme_stylebox("panel").set_content_margin(edge, Kit.px(PAD, k))
	return panel

# A place that paints itself. The mouse goes on to the part behind it.
static func _area(id: String, room: Vector2, paint := Callable()) -> Control:
	var out := Control.new()
	out.name = id
	out.custom_minimum_size = room
	out.mouse_filter = Control.MOUSE_FILTER_PASS
	if paint.is_valid(): out.draw.connect(paint.bind(out))
	return out

# An icon and its word, or its figure in the mono face.
static func _tag(ui, id: String, icon: String, words: String, mark: Color, ink := GS.TEXT, figure := false) -> HBoxContainer:
	var row: HBoxContainer = ui.hbox(6)
	row.name = id
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(StatusBar._icon(icon, mark, ui.k * 20 / 24.0))
	row.add_child(Kit.label(words, 20 if figure else 17, ui.k, ink, Kit.mono_font() if figure else Kit.medium_font(), false))
	return row

# The ships newRun will build from this roster, worked out by the rules on a run that is thrown away. Nothing is rolled or saved.
static func built(ui, roster: Dictionary) -> Array:
	var C = ui.C
	var id := str(C.picked_admiral)
	var capstone = C.lineageBuild(id).capstone
	var run := {"relics": [], "boons": [], "admiral": id, "fac": C.picked_faction,
		"lineage": {"id": id, "capstone": capstone, "mastery": C.capstoneMasteryLevel(id) if capstone != null else 0}}
	var flag: int = roster.fleet.find(ui._desk_flag_hid(roster.fleet, roster.mod))
	var spare := [] if roster.mod == null else [roster.mod]   # the plan's part goes on the first ship that launches wings
	var out := []
	for i: int in roster.fleet.size():
		var mods := []
		if C.HULLS[roster.fleet[i]].get("ab") == "launch": mods.append_array(spare); spare = []
		var ship := {"uid": str(i), "tpl": roster.fleet[i], "mk": 2 if i == flag and C.masteryLevel(id) >= 4 else 1, "mods": mods, "cap": {"perks": []}}
		out.append(Derive.derive(ship, run, C.TB, C.HULLS, C.FACTIONS, C.MODULES, C.PERKS, C.ASPECTS, C.RELICS, C.ADMIRALS, C.W_, C.FAC_WNAMES, C.FAC_WTRAIT, C.RARITY))
	return out

static func _fleet(ui, width: float) -> Control:
	var C = ui.C
	var k: float = ui.k
	var roster: Dictionary = ui._desk_roster(C.ADMIRALS[C.picked_admiral])
	var fleet: Array = roster.fleet
	var flag_hid: String = ui._desk_flag_hid(fleet, roster.mod)
	var well := _padded(T3.recess(PanelContainer.new(), k), "StartingFleet", k)
	well.set_meta("flag_hid", flag_hid)
	well.set_meta("roster", fleet)
	well.tooltip_text = "{0} {1}fleet, {2} {1}ships: {3}.".format(["Alternate starting" if roster.alt else "Starting", "bio-" if str(C.picked_faction) == "chorus" else "",
		fleet.size(), ", ".join(PackedStringArray(fleet.map(func(hid): return str(C.HULLS[hid].n))))])
	if C.MODULES.has(roster.mod): well.tooltip_text += "\nThe carrier starts with a " + str(C.MODULES[roster.mod].n).to_lower() + "."
	well.tooltip_text += "\nFlagship: " + str(C.HULLS[flag_hid].n) + "."
	well.add_child(T3.hex_floor(k))
	var body: VBoxContainer = ui.vbox(0)
	var heads := Kit.px(Facts.RANGE_LABEL_WIDTH, k)
	var column := floorf((width - Kit.px(PAD, k) * 2 - heads) / fleet.size())
	var flag := _tag(ui, "FlagshipFlag", "war_banner", "Flagship", T3.colour(&"act"))
	flag.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	flag.custom_minimum_size.x = heads * 2 + column   # so its middle stands over the first ship's
	body.add_child(flag)
	var lane: HBoxContainer = ui.hbox(0)
	lane.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lane.custom_minimum_size.y = Kit.px(56, k) + Kit.px(6, k) * 2 + ceilf(Kit.mono_font().get_height(Kit.px(20, k))) * 2 + Kit.px(28, k)   # two rows of figures, so every fleet is as tall
	var label := _tag(ui, "RangeLabel", Facts.RANGE_ICON, Facts.RANGE_LABEL, GS.TEXT2)
	label.tooltip_text = Facts.RANGE_HOVER
	label.custom_minimum_size = Vector2(heads, Kit.px(28, k))
	label.size_flags_vertical = Control.SIZE_SHRINK_END
	lane.add_child(label)
	var figures := built(ui, roster)
	var hulls := range(fleet.size()).map(func(i):
		var code: String = HullTable.code_for(str(C.HULLS[fleet[i]].get("fac", C.picked_faction)), str(C.HULLS[fleet[i]].cls))
		var art: Texture2D = Kit.silhouette(code)
		var size: Vector2 = Vector2(1.0, 1.0 / art.get_size().aspect() if art != null else 0.33) * HullTable.drawn_length(code, str(C.HULLS[fleet[i]].cls))
		return {"art": art, "size": size, "room": size * (RING if figures[i].shMax > 0 else 1.0)})
	var first := fleet.find(flag_hid)   # the flagship stands under its flag
	for i: int in [first] + range(fleet.size()).filter(func(n): return n != first): lane.add_child(_ship(ui, i, fleet[i], figures[i], hulls, column))
	body.add_child(lane)
	well.add_child(body)
	return well

static func _ship(ui, i: int, hid: String, figures: Dictionary, hulls: Array, column: float) -> Control:
	var C = ui.C
	var k: float = ui.k
	var box: VBoxContainer = ui.vbox(6)
	box.name = "ShipColumn%d" % i
	box.tooltip_text = "%s\n%sHull %s." % [C.HULLS[hid].n, "Shields %s. " % C.numstr(figures.shMax) if figures.shMax > 0 else "", C.numstr(figures.maxHp)]
	var cell := _area("Hull", Vector2(0, Kit.px(56, k)), func(at): DeckParts._paint(at, at.get_meta("ring", [])))
	cell.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(cell)
	var hull := TextureRect.new()
	hull.name = "Ship%d" % i
	hull.texture = hulls[i].art
	hull.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hull.modulate = T3.colour(&"text")
	cell.add_child(hull)
	# One scale for the whole fleet: as large as the longest and the tallest hull allow, with room for the rings.
	cell.resized.connect(func():
		var scale := Vector2.ONE * 16 * k
		for each: Dictionary in hulls: scale = scale.min((cell.size - Vector2(26, 24) * k) / each.room)
		hull.size = (hulls[i].size * maxf(minf(scale.x, scale.y), 0.0)).round()
		hull.position = ((cell.size - hull.size) * 0.5).round()
		if figures.shMax > 0: cell.set_meta("ring", DeckParts.ring_marks(cell.size * 0.5, DeckParts.ring_radii(hull.size * RING, k), 1.0, k)))
	var row: BoxContainer = ui.vbox(0) if column < Kit.px(136, k) else ui.hbox(16)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(row)
	if figures.shMax > 0: row.add_child(_tag(ui, "ShieldFigure", "shield", C.numstr(figures.shMax), T3.colour(&"shield"), T3.colour(&"shield"), true))
	row.add_child(_tag(ui, "HullFigure", "hull", C.numstr(figures.maxHp), GS.TEXT, GS.TEXT, true))
	box.add_child(_strip(C, hid, column, k))
	return box

# How far the ship reaches: seven numbered hexes, or small ones and a figure, or one hex that holds the figure.
static func _strip(C, hid: String, column: float, k: float) -> Control:
	var reach: int = Facts.reach(C, hid).max
	var mode := Facts.strip_mode(column, k)
	var font := Kit.mono_font()
	var size := Kit.px(17, k)
	var digit := font.get_string_size("7", HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var tail := digit + 5 * k if mode == &"compact" else 0.0
	var hexes := {"n": 1, "w": 23.4 * k, "h": 27.0 * k} if mode == &"single" else WeaponCard.strip(reach, column - 12 * k - tail, k)
	var wide: float = DeckParts.hex_at(Vector2.ZERO, hexes, hexes.n, k).x + hexes.w * 0.5
	var at := Vector2((column - wide - tail) * 0.5, Kit.px(28, k) * 0.5)
	var marks := DeckParts.ruler_marks(at, hexes, reach if hexes.n > 1 else 1, 0, &"range", k)
	var words := [[reach, at.x + wide + tail - digit * 0.5, GS.TEXT]] if mode == &"compact" else ([[reach, at.x + wide * 0.5, WeaponCard.LIT[1]]] if mode == &"single" else
		range(1, int(hexes.n) + 1).map(func(n): return [n, DeckParts.hex_at(at, hexes, n, k).x, WeaponCard.LIT[1] if n <= reach else WeaponCard.DARK[1]]))
	for word: Array in words: marks.append({"kind": "words", "font": font, "words": str(word[0]), "size": size, "col": word[2],
		"at": Vector2(word[1] - digit * 0.5 * str(word[0]).length(), at.y + (font.get_ascent(size) - font.get_descent(size)) * 0.5)})
	var out := _area("RangeStrip", Vector2(column, Kit.px(28, k)), func(strip): DeckParts._paint(strip, marks))
	out.tooltip_text = Facts.reach_hover(C, hid)
	out.set_meta("marks", marks)
	return out

# A name over a paragraph. The name is 34, smaller down to 26 while it does not fit on one line. Past that it wraps.
# The tallest of all the admirals' pairs holds the place, and extra is the part above or below them.
static func _words(ui, pair: Array, all: Array, room: float, extra: Control = null, below := false) -> VBoxContainer:
	var out: VBoxContainer = ui.vbox(3)
	out.alignment = BoxContainer.ALIGNMENT_CENTER
	var size := 34
	for other: Array in all + [pair]:   # the shown pair comes last, so size is its own
		size = 34
		while size > 26 and Kit.head_font().get_string_size(other[0].to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.px(size, ui.k)).x > room: size -= 1
		var tall := 0.0
		for line: Array in [[other[0].to_upper(), Kit.head_font(), size], [other[1], Kit.body_font(), 18]]:
			var words := TextParagraph.new()
			words.width = room
			words.add_string(line[0], line[1], Kit.px(line[2], ui.k))
			tall += words.get_size().y + 3 * (words.get_line_count() - 1)   # 3 px is a label's line spacing at every scale
		out.custom_minimum_size.y = maxf(out.custom_minimum_size.y, ceilf(tall) + Kit.px(3, ui.k))
	for line: Label in [Kit.heading(pair[0], size, ui.k), Kit.label(pair[1], 18, ui.k)]:
		line.custom_minimum_size.x = room
		out.add_child(line)
	if extra == null: return out
	extra.custom_minimum_size.y = Kit.px(24, ui.k)
	out.custom_minimum_size.y += extra.custom_minimum_size.y + Kit.px(3, ui.k)
	extra.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	out.add_child(extra)
	if not below: out.move_child(extra, 0)
	return out

static func _admiral(ui, width: float) -> Control:
	var C = ui.C
	var k: float = ui.k
	var id := str(C.picked_admiral)
	var beside := width >= Kit.px(780, k)
	var gap := Kit.px(16, k)
	var share := floorf(width * 0.455) if beside else width
	var side := Kit.px(clampf(width / k * 0.4 - 229, 104, 176) if beside else clampf(width / k * 0.19, 88, 116), k)
	var band: BoxContainer = ui.hbox(16) if beside else ui.vbox(PAD)
	band.name = "AdmiralBand"
	var who: HBoxContainer = ui.hbox(16)
	var face: TextureRect = ui._admiral_portrait(id, side / k)
	face.name = "SelectedAdmiral"
	face.tooltip_text = ui._story_text()
	face.mouse_filter = Control.MOUSE_FILTER_PASS
	who.add_child(face)
	var says := func(other): return [ui._admiral_title(other), ui.desk_words(str(C.ADMIRALS[other].d))]
	who.add_child(_words(ui, says.call(id), C.ADMIRALS.keys().map(says), (width - share - gap if beside else width) - side - gap,
		ui.kbtn("Lineage", "lineage", id, "link", 17) if C.LINEAGE_TREES.has(id) and not ui._desk_fresh() else null, true))
	band.add_child(who)
	var other_command = C.page.data.opts.cmd2 if C.run_opt.cmdAlt else null
	var command: Dictionary = other_command if other_command != null else C.ADMIRALS[id].cmd   # the one the run gets
	var well := _padded(T3.recess(PanelContainer.new(), k), "CommandWell", k)
	well.tooltip_text = "Gets stronger each round you hold it."
	band.add_child(well)
	var row: HBoxContainer = ui.hbox(10)
	var radius := minf(Kit.px(44, k), floorf(side * 0.28))
	row.add_child(_area("CommandHex", Vector2(radius * 2, 0), func(hex): DeckParts.order_hex(hex, hex.size * 0.5, radius, COMMAND_ICONS.get(str(command.id), "command"), &"rest", k)))
	row.add_child(_words(ui, [str(command.n), ui._cmd_text(command, C.picked_faction)],
		C.ADMIRALS.values().map(func(other): return [str(other.cmd.n), ui._cmd_text(other.cmd, other.fac)]),
		share - Kit.px(PAD, k) * 2 - radius * 2 - Kit.px(10, k), Kit.label("Command", 18, k, T3.colour(&"act"), Kit.medium_font(), false)))
	well.add_child(row)
	return band

# Launch takes half the row where Mastery still fits on one line beside it.
static func _footer(ui, width: float) -> Control:
	var row: HBoxContainer = ui.hbox(16)
	row.name = "DeskFoot"
	row.custom_minimum_size.y = Kit.px(76, ui.k)
	var rest := width - Kit.px(16, ui.k)
	var wide := maxf(minf(floorf(width * 0.5), rest - Kit.px(MASTERY_ROOM, ui.k)), Kit.px(230, ui.k))
	row.add_child(ui.spacer() if ui._desk_fresh() else ui._desk_mastery(str(ui.C.picked_admiral), rest - wide >= Kit.px(MASTERY_ROOM, ui.k)))
	var go: Button = ui._desk_launch()
	if go != null: go.custom_minimum_size.x = wide
	ui.add(row, go)
	return row
