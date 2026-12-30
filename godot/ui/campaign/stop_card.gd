extends RefCounted
## Issue 4781 (Pack 2 M2, Ryan's ME-A pick): the one hover card on the sector map. The picture comes first: the stop, how dangerous it is,
## the ships waiting there, an arrow and what beating them pays. Under it stand only the lines a picture cannot say. The Hunter's stops use
## this card too. It draws the facts map3d.gd hands it and changes nothing (RULEBOOK 9.9).

const GS := preload("res://ui/theme/glass_shell.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Frames := preload("res://ui/campaign/map_frames.gd")
const View := preload("res://campaign/campaign_view.gd")
const Keel := preload("res://ui/battle/icons/keel_icons.gd")
const HullGauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")

const WIDTH := 372.0        # design px, the text's width
const HEX := 56.0
const GAP := 12.0
const SHIP_PX := 14.0       # design px for each unit of a ship's length on the map
const SHIP_TALL := 0.42     # the room an outline gets, as a share of its length
const MARK := 24.0
const REWARD_MARKS := {"boon": "command", "mod": "refit", "cred": "coins", "repair": "repair"}
const SALVAGE_MARK := "crate"


## Fills box with the card for stop n, and frees the last one at once.
## facts: "danger" (map_intel.gd), "ships" [{code, length}] as the map drew them, "next" (a jump away), "cut_off", "routes" (the ways on), and
## "no_repair" (the warning's words for a hurt fleet, else "").
static func fill(box: Container, ui, n: Dictionary, facts: Dictionary) -> void:
	for old in box.get_children():
		box.remove_child(old)
		old.free()
	var C = ui.C
	var stop := View.stop(C, n)
	var card := _spaced(VBoxContainer.new(), ui.k, 8)
	card.name = "StopCard"
	card.custom_minimum_size.x = ui.px(WIDTH)
	box.add_child(card)
	var add := func(text: String, col: Color, font: Font = null, size := 17.0) -> void:
		card.add_child(ui.para(text, size, 24, col, WIDTH, 3, font)[0])
	card.add_child(_head(ui, stop, facts["danger"]))
	if stop["done"]:
		return
	var pays := marks(C, n, stop)
	if stop["fight"]:
		card.add_child(_well(ui, facts["ships"], pays, stop))
	var later: bool = stop["fight"] and not facts["next"]   # a next jump's route says who, where and how good. Further off only this card can
	if stop["hunter"]:
		add.call(str(C.hunterFull(View.hunter_read(C))), GS.HUNTER, GS.sheet_medium(), 19)
		add.call(hunter_line(C, stop, facts["next"]), GS.TEXT)
	elif later:
		add.call("Against " + str(stop["what"]).get_slice(" against ", 1), GS.TEXT)
	if stop["kind"] == "boss":
		add.call(View.NO_RETREAT, GS.TEXT)
	var grade := "rare or better signal" if later and stop["reward_min"] and not pays.is_empty() else ""
	var about := ", ".join(PackedStringArray([stop["mod"], stop["place"] if later else "", grade].filter(func(fact: String) -> bool: return fact != "")))
	if about != "":
		add.call(_capital(about), GS.TEXT2)
	var offer: Array = stop.get("salvage_offer", [])
	if not offer.is_empty():   # the names stay in sight: this card goes when the pointer leaves the stop, so nothing on it can have a hover
		add.call(("You pick one: " if offer.size() > 1 else "Salvage: ") + " or ".join(PackedStringArray(offer)), GS.TEXT)
	if stop.has("core_hint"):
		add.call(stop["core_hint"], GS.TEXT)
	if facts["cut_off"]:
		add.call("Cut off: no route leads here now", GS.TEXT2)
		return
	var shown_no_repair := false
	for way: Dictionary in facts["routes"]:
		add.call(way_line(ui, way), GS.TEXT2)
		if facts["no_repair"] != "" and not way["st"]["repair_before_boss"]:
			shown_no_repair = true
	if shown_no_repair:   # issue 4012 (R177): the warning shape and a few words, once per card
		var warn := _spaced(HBoxContainer.new(), ui.k, 8)
		warn.name = "NoRepair"
		warn.add_child(Frames.mark(ui.k, &"warn"))
		warn.add_child(ui.tl(facts["no_repair"], 17, 24, GS.TEXT))
		card.add_child(warn)


## What the stop pays, as [mark, word]: the facts that View.stop puts in words. The word is a core's name, which no mark can say.
static func marks(C, n: Dictionary, stop: Dictionary) -> Array:
	var out := []
	if stop["done"] or stop["kind"] == "boss" and C.RUN["sector"] >= 3:   # the last flagship wins the run, and no signal follows it
		return out
	var rw = n.get("rw")
	if stop.get("keystone", false):
		out.append([REWARD_MARKS["boon"], "Keystone"])
	elif stop["hunter"] and not stop["kind"] in ["battle", "elite", "boss"]:
		out.append([REWARD_MARKS["boon"], ""])   # his fight at a yard or an event pays a core's signal, and which core is not known yet
	elif rw is Dictionary and View.reward_label(C, rw) != "":   # an old save can have none
		var biomass: bool = rw["k"] == "cred" and C.RUN.get("fac") == "chorus"
		out.append(["bio_cost" if biomass else REWARD_MARKS[rw["k"]], str(C.PATRONS[rw["p"]]["short"]) if rw["k"] == "boon" else ""])
	var offer: Array = stop.get("salvage_offer", [])
	for i in maxi(offer.size(), int(str(stop["reward"]).to_lower().contains("salvage"))):
		out.append([SALVAGE_MARK, ""])
	return out


## The one line about the meeting. The diamond says the same: filled for certain, hollow for possible.
static func hunter_line(C, stop: Dictionary, next: bool) -> String:
	if not stop["hunter_certain"]:
		return "Possible Hunter intercept (1 meeting per sector)"
	if stop["kind"] in ["shipyard", "drydock", "event"]:
		return "Hunter fight, then use the stop"
	return ("Hunter flagship rematch" if C.hunterBossOnly(View.hunter_read(C)) else "Hunter meeting") + (" (guaranteed next)" if next else " (confirmed)")


## The safest or the richest way on from here to the flagship. The richest names what it pays, and leaves out the zeros.
static func way_line(ui, way: Dictionary) -> String:
	var st: Dictionary = way["st"]
	var parts := [_count(st["fights"], "fight")]
	if way["name"] == "Richest":
		if st["boons"] > 0: parts.append("%d %s" % [st["boons"], ui.term("boon" if st["boons"] == 1 else "boons")])
		if st["refits"] > 0: parts.append(_count(st["refits"], "refit"))
		if st["relics"] > 0: parts.append("%d %s" % [st["relics"], ui.term("relic")])
		if st["shops"] > 0: parts.append(_count(st["shops"], "shipyard"))
	else:
		if st["elites"] > 0: parts[0] += " (%d elite)" % st["elites"]
		parts.append_array([_count(st["repairs"], "repair stop"), _count(st["shops"], "shipyard")])
	parts.append("worst " + str(st["worst_name"]))
	return "%s way on: %s" % [way["name"], ", ".join(PackedStringArray(parts))]


static func _capital(text: String) -> String:
	return text.left(1).to_upper() + text.substr(1)


static func _count(n: int, word: String) -> String:
	return "%d %s%s" % [n, word, "" if n == 1 else "s"]


# The stop's sign, its name, then its danger, its note or that it is behind you. The Hunter's diamond closes the row.
static func _head(ui, stop: Dictionary, danger: Dictionary) -> Control:
	var head := _spaced(HBoxContainer.new(), ui.k, GAP)
	head.add_child(_hex(ui.k, stop["kind"], stop["hunter"]))
	var wide := WIDTH - HEX - GAP - 4.0   # the parts round one by one, so leave them room: the card never grows past WIDTH
	if stop["hunter"]:
		wide -= T3.MARK_SIZE + GAP
	var words := _spaced(VBoxContainer.new(), ui.k, 2)
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(words)
	words.add_child(ui.para(stop["name"], 21, 26, GS.TEXT, wide, 2, GS.sheet_medium())[0])
	if stop["done"]:
		words.add_child(ui.para("Passed", 17, 24, GS.TEXT2, wide)[0])
	elif stop["fight"] and not danger.is_empty():
		var threat := _spaced(HBoxContainer.new(), ui.k, 8)
		var squares := GS.sheet_pips(ui.k, float(danger["level"]), GS.TEXT)
		squares.name = "Threat"
		squares.set_meta("lit", float(danger["level"]))
		threat.add_child(squares)
		threat.add_child(ui.tl("%s (estimate)" % danger["band"], 17, 24, GS.TEXT))
		words.add_child(threat)
	elif stop["note"] != "":
		words.add_child(ui.para(_capital(stop["note"]), 17, 24, GS.TEXT2, wide)[0])
	if stop["hunter"]:
		head.add_child(_diamond(ui.k, stop))
	return head


# The Hunter's diamond as the map draws it: filled for certain, hollow for possible.
static func _diamond(k: float, stop: Dictionary) -> Control:
	return Frames.mark(k, &"hunter" if stop["hunter_certain"] else &"hunter_hollow")


# Who is there, an arrow, what it pays. The ships are the map's own estimate. At a yard or an event the map draws no ships, so the Hunter's
# diamond stands for him.
static func _well(ui, ships: Array, pays: Array, stop: Dictionary) -> Control:
	var well := PanelContainer.new()
	well.name = "Well"
	well.mouse_filter = Control.MOUSE_FILTER_IGNORE
	well.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS   # the outlines are drawn at a third of their size and less
	well.add_theme_stylebox_override("panel", Frames.well(ui.k, 10, 10))
	var row := _spaced(HBoxContainer.new(), ui.k, 6)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	well.add_child(row)
	for ship: Dictionary in ships:
		var outline := HullGauge.new()
		outline.setup(ui.k, {"code": ship["code"], "left": 1.0, "tone": &"neutral"}, Vector2(ship["length"], ship["length"] * SHIP_TALL) * SHIP_PX)
		outline.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		outline.set_meta("length", ship["length"])
		row.add_child(outline)
	if ships.is_empty() and stop["hunter"]:
		row.add_child(_diamond(ui.k, stop))
	if not pays.is_empty():
		row.add_child(Frames.mark(ui.k, &"arrow"))
	for i in pays.size():
		if i > 0 and pays[i][0] == SALVAGE_MARK and pays[i - 1][0] == SALVAGE_MARK:
			row.add_child(ui.tl("/", 17, 24, GS.TEXT2))
		row.add_child(_reward(ui.k, pays[i][0]))
		if pays[i][1] != "":
			row.add_child(ui.tl(pays[i][1], 17, 24, GS.TEXT))
	return well


static func _reward(k: float, id: String) -> Control:
	var mark := TextureRect.new()
	mark.texture = Keel.glyph(id, T3.px(MARK, k) <= 18)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.custom_minimum_size = Vector2.ONE * T3.px(MARK, k)
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mark.self_modulate = T3.colour(&"money" if id in ["coins", "bio_cost"] else &"text")
	mark.set_meta("reward_mark", id)
	return mark


# A recessed hex with the map's own sign for this kind of stop. Its rim is the Hunter's colour where he waits. The hex is a small vector
# picture like the KEEL marks, made at the size it is shown.
static func _hex(k: float, kind: String, his: bool) -> Control:
	var rim: Color = GS.HUNTER if his else T3.colour(&"edge_lit")
	var art := Image.new()
	art.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="56" height="56"><path d="M28 1L51.4 14.5V41.5L28 55L4.6 41.5V14.5Z" fill="#%s" stroke="#%s" stroke-width="1.5"/></svg>' % [
		T3.colour(&"groove").to_html(false), rim.to_html(false)], T3.px(HEX, k) / HEX)
	var hex := TextureRect.new()
	hex.name = "Hex"
	hex.texture = ImageTexture.create_from_image(art)
	hex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hex.custom_minimum_size = Vector2.ONE * T3.px(HEX, k)
	hex.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hex.draw.connect(func() -> void: GS.stop_icon(hex, hex.size * 0.5, kind, k * 1.2))
	return hex


static func _spaced(box: BoxContainer, k: float, gap: float) -> BoxContainer:
	box.add_theme_constant_override("separation", T3.px(gap, k))
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return box
