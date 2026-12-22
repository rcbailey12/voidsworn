extends RefCounted
## Issue 4299 (B2): what the run has built, always in sight: one small badge per protocol and per piece of salvage, on the
## map and in the shipyard. A badge says what it is on hover; the Map Key keeps the full words. It only reads the run.

const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const RewardCard := preload("res://ui/campaign/reward_card.gd")

const BADGE := 34.0      # design px
const SHOWN := 8         # badges of one kind before the rest fold into "+N"


## Null when the run carries nothing yet. scene: the strip lies over a live scene, so it stands on the kit's scrim.
static func make(C, k: float, scene := false, shown := SHOWN) -> Control:
	var groups := groups_of(C)
	if groups.is_empty(): return null
	var plate := PanelContainer.new()
	plate.name = "BuildStrip"
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_theme_stylebox_override("panel", T3.scrim_box(k, 10.0, 5.0) if scene else StyleBoxEmpty.new())
	var row := _row(16, k)
	plate.add_child(row)
	for group: Dictionary in groups:
		var part := _row(6, k)
		part.name = group["name"]
		row.add_child(part)
		var words := Kit.label(group["words"], 17, k, T3.colour(&"text_quiet"), GS.sheet_medium(), false)
		words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		part.add_child(words)
		var items: Array = group["items"]
		var whole := items.size() if items.size() <= shown else shown - 1
		for i in whole:
			part.add_child(_badge(items[i], k))
		if whole < items.size():
			part.add_child(_more(items.slice(whole), k))
	return plate


## [{"name", "words", "items": [{"kind", "glyph", "col", "tip"}]}], protocols first; a kind with nothing in it is left out.
static func groups_of(C) -> Array:
	var out := []
	if C.RUN == null: return out
	var protocols := []
	for b in C.RUN["boons"]:
		var kept: Dictionary = C.BOONS[b["id"]]
		var rank := int(float(C.z0(b.get("r"))))
		var pair: Variant = kept.get("duo")
		var cores: Array = pair if C.jt(pair) else [kept.get("p")]
		var glyph := ""
		var col := T3.colour(&"text")
		for core in cores:
			if C.PATRONS.has(core):
				glyph += str(C.PATRONS[core]["glyph"])
				col = Color(C.PATRONS[core]["col"])
		protocols.append({"kind": "core", "glyph": glyph, "col": col, "tip": "%s · %s\n%s" % [kept["n"],
			"Linked" if C.jt(pair) else str(C.RARITY[rank]["n"]), _wrap(str(C.BOON_D[b["id"]][rank]))]})
	if not protocols.is_empty():
		out.append({"name": "BuildProtocols", "words": "Protocols", "items": protocols})
	var salvage := []
	for r in C.RUN["relics"]:
		salvage.append({"kind": "salvage", "glyph": "", "col": T3.colour(&"text"), "tip": "%s\n%s" % [C.relicName(r), _wrap(str(C.relicDesc(r)))]})
	if not salvage.is_empty():
		out.append({"name": "BuildSalvage", "words": "Salvage", "items": salvage})
	return out


static func _badge(item: Dictionary, k: float) -> PanelContainer:
	var b := RewardCard.badge(item["kind"], k, item["col"], item["glyph"])
	b.name = "BuildBadge"
	b.custom_minimum_size = Vector2.ONE * T3.px(BADGE, k)
	for l in b.find_children("*", "Label", true, false):
		(l as Label).add_theme_font_size_override("font_size", T3.px(18.0, k))
	for mark in b.get_children():
		if mark.has_meta("reward_mark"): (mark as Control).custom_minimum_size = Vector2.ONE * T3.px(18.0, k)
	for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
		b.get_theme_stylebox("panel").set_content_margin(side, 0.0)
	return _hover(b, item["tip"])


# The ones there is no room for, as a count whose hover names them.
static func _more(rest: Array, k: float) -> Label:
	var l := Kit.label("+%d" % rest.size(), 17, k, T3.colour(&"text"), GS.num(), false)
	l.name = "BuildMore"
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return _hover(l, "\n".join(PackedStringArray(rest.map(func(item): return str(item["tip"]).get_slice("\n", 0)))))


static func _hover(c: Control, tip: String) -> Control:
	c.mouse_filter = Control.MOUSE_FILTER_PASS
	c.mouse_default_cursor_shape = Control.CURSOR_HELP
	c.tooltip_text = tip
	return c


static func _row(gap: float, k: float) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_theme_constant_override("separation", T3.px(gap, k))
	return h


# A tooltip does not wrap by itself.
static func _wrap(text: String, width := 60) -> String:
	var out := PackedStringArray()
	var line := ""
	for word in text.split(" "):
		if line != "" and line.length() + 1 + word.length() > width:
			out.append(line)
			line = word
		else:
			line = word if line == "" else line + " " + word
	out.append(line)
	return "\n".join(out)
