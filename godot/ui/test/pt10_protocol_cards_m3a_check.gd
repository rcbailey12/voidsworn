extends SceneTree
## Refs #4882. Exercise the real face, card and HUD badge at the offer's 820 design px.
const Card := preload("res://ui/campaign/reward_card.gd")
const Strip := preload("res://ui/campaign/build_strip.gd")
const Scale := preload("res://ui/ui_scale.gd")
const C := preload("res://campaign/campaign.gd")
const GOLD := Color("#e8cf6a")
const CASES := [
	# Protocol, rank, incoming tag, lit pips, rim, solid steps, extra steps, peak
	["d_hunter", 0, "Linked: Astra + Rook", 2, GOLD, 3, 0, ""],
	["r_mom", 1, "RARE", 2, Color("#62ccff"), 4, 0, "+30% max dmg"],
	["r_burn", 1, "Rare", 2, Color("#62ccff"), 3, 1, ""],
	["r_jink", 0, "COMMON", 1, Color("#8998ab"), 3, 0, ""],
	["r_burn", 2, "Epic", 3, Color("#c58bff"), 3, 2, ""],
	["L_iron", 3, "Legendary", 4, GOLD, 0, 0, ""],
	["r_mom", 0, "Common", 1, Color("#8998ab"), 4, 0, "+20% max dmg"],
	["r_mom", 2, "Epic", 3, Color("#c58bff"), 4, 0, "+40% max dmg"],
]
var failures := 0
var at := ""

func _initialize() -> void:
	preload("res://tools/ci/check_guard.gd").arm(self, "pt10_protocol_cards_m3a_check", 60.0)
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("FAIL ", at, " ", what)

func _run() -> void:
	var c := C.new()
	check(c.load_tables() == "", "campaign tables")
	root.content_scale_size = Vector2i.ZERO
	for window: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(1280, 1024), Vector2i(2560, 1440)]:
		root.size = window
		for scale: float in [1.0, 1.15, 1.3]:
			Scale.set_player(scale)
			var k := Scale.k_for(Vector2(window))
			var list := VBoxContainer.new()
			list.theme = Card.UiF2.build_theme(k)
			list.size.x = Scale.px(820, k)
			root.add_child(list)
			for row: Array in CASES:
				var spec := Card.dress(Card.RewardFace.of(c, "boon", row[0], row[1]), k, Color.WHITE)
				var scope := "FLEET-WIDE (3)" if row[2] == "COMMON" else "Fleet-wide (3)"
				list.add_child(Card.make(k, spec.merged({"key": "1", "name": c.BOONS[row[0]].n, "tag": row[2] + "  ·  " + scope})))
			for frame in 4: await process_frame
			for i in CASES.size():
				at = "%s x%.2f %s" % [window, scale, CASES[i][0]]
				_inspect(list.get_child(i), CASES[i], k)
			check(list.size.x <= Scale.px(820, k) and list.get_child(2).get_global_rect().end.y <= window.y, "offer fits")
			list.free()
	# A ship-specific scope keeps the eligibility line and any unrelated tag words.
	for n in [0, 1, 2, 9, 12]:
		var scope := "0 eligible ships" if n == 0 else "Ships (%d)" % n
		var who := "Affects %d of 12 ships" % n
		for tag in ["Epic · " + scope + " · Reserve", "EPIC · Reserve"]:
			at = tag + " " + who
			var card := Card.make(1.0, {"name": "Silent Aim", "effect": "Ship weapons", "tag": tag, "who": who})
			var chip := card.find_child("RewardScope", true, false)
			check(chip != null and chip.find_children("*", "Label", true, false)[0].text == str(n) and
				chip.find_children("*", "TextureRect", true, false)[0].texture == Card.Icons.glyph("hull", true), "ship scope")
			check(card.find_children("*", "Label", true, false).any(func(l): return l.text == "Reserve"), "note retained")
			card.free()
	c.RUN = {"boons": [{"id": "d_hunter"}, {"id": "L_iron", "r": 3}, {"id": "r_mom", "r": 1}], "relics": []}
	var badges := Strip.make(c, 1.0)
	var group := badges.find_child("BuildProtocols", true, false)
	for i in 3: check(group.get_child(i + 1).has_theme_stylebox_override("GildedFrame") == (i < 2), "HUD rim %d" % i)
	badges.free()
	Scale.set_player(1.0)
	preload("res://render/static_caches.gd").clear_all()
	print("M3A protocol cards: ", failures, " failures")
	quit(int(failures > 0))

func _inspect(card: Control, row: Array, k: float) -> void:
	var labels := card.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree())
	var words := " ".join(labels.map(func(l): return l.text))
	check(not words.to_upper().contains("FLEET-WIDE") and not words.contains("COMMON") and not words.contains("RARE"), "raw tag on face")
	if row[0] == "d_hunter": check(words.contains("Astra + Rook"), "paired cores")
	if row[7] != "": check(words.contains(row[7]), "peak " + row[7])
	var rim := card.get_theme_stylebox("RarityRim") as StyleBoxFlat
	check(rim != null and rim.bg_color == row[4] and (row[1] != 1 or rim.shadow_size > 0), "rarity rim and glow")
	var frame := card.get_theme_stylebox("GildedFrame") as StyleBoxFlat
	check((frame != null and frame.border_color == GOLD and frame.border_width_top > 0) == (row[4] == GOLD), "gold frame")
	var chip := card.find_child("RewardScope", true, false)
	check(chip != null and chip.find_children("*", "Label", true, false)[0].text == "3" and
		chip.find_children("*", "TextureRect", true, false)[0].texture == Card.Icons.glyph("fleet_pill", true), "fleet icon and count")
	var pips = card.find_child("RewardTag", true, false)
	var rail: Control = card.find_child("RewardRail", true, false)
	check(pips != null and "count" in pips and pips.count == row[3] and pips.ink == row[4] and pips.get_global_rect().end.y < rail.global_position.y and
		absf(pips.get_global_rect().end.x - rail.get_global_rect().end.x) <= 1.0, "corner pips over stats")
	var steps = card.find_child("RewardHexes", true, false)
	check((steps == null) == (row[5] == 0), "movement diagram")
	if steps != null:
		var marks: Array = steps.marks()
		var fills := marks.filter(func(m): return m.has("cols"))
		check(fills.size() == row[5] + row[6] and marks.filter(func(m): return m.kind == "edge").size() == row[5], "solid hex count")
		for i in fills.size():
			var fill: Dictionary = fills[i]
			check(fill.points.size() == 6 and Array(fill.points).all(func(p): return Rect2(Vector2.ZERO, steps.size).has_point(p)), "hex inside strip")
			if row[7] != "" and i > 0: check(fill.cols[0].a > fills[i - 1].cols[0].a, "ramp rises")
			if i >= row[5]: check(fill.kind == "ghost" and fill.cols[0].g > fill.cols[0].r, "green ghost")
		check(marks.filter(func(m): return m.kind == "plus").size() == row[6] * 2 and
			marks.filter(func(m): return m.kind == "dash").size() >= row[6] * 6, "dashed speed delta")
	# The two marks in the existing well form one composite icon.
	var pieces := labels + [card.find_child("RewardMark", true, false)]
	if chip != null: pieces.append_array(chip.find_children("*", "TextureRect", true, false))
	if steps != null: pieces.append(steps)
	if pips != null and not pips is Label: pieces.append(pips)
	for piece: Control in pieces:
		var rect := piece.get_global_rect()
		check(rect.has_area() and card.get_global_rect().encloses(rect), "inside card " + piece.name)
		if piece is Label: check(piece.get_line_count() == piece.get_visible_line_count() and piece.get_theme_font_size("font_size") >= Scale.px(17, k), piece.text)
		check(not pieces.any(func(other): return other != piece and rect.intersects(other.get_global_rect())), "clear of neighbours " + piece.name)
