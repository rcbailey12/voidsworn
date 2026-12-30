extends RefCounted
## Issues 4299 (A4), 4545 and 4595: the one card for a reward you choose: a protocol, a piece of salvage, a captain's perk,
## a refit. Its number key stands alone in a gutter at the left (Ryan's pick 1A), then its mark, its name, one short line and
## who it helps. The figures that decide it are one or two framed pills at the right, so three cards compare down one column.
## The whole rule is on the hover, or beside the card a key has the focus on. It is
## a choice_button.gd, so it selects by click, Tab or digit and never commits by itself (reward_pick.gd). The marks,
## figures and words are read from the campaign's tables: reward_face.gd, and relic() here. Checked by
## ui/test/reward_cards_4a2_check.gd.

const ChoiceScript = preload("res://ui/campaign/choice_button.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const Icons = preload("res://ui/battle/icons/keel_icons.gd")
const RewardFace = preload("res://ui/campaign/reward_face.gd")
const ProtocolScope := preload("res://ui/campaign/protocol_scope.gd")
const DeckParts := preload("res://ui/battle/deck_parts.gd")

# Design px. The key's gutter and the pills' rail are one width on every card, so names, tags and pills line up down a list.
const GUTTER := 26.0
const RAIL := 232.0   # the widest pill, a Rare "+37.5% torpedo damage"
const PILL_GAP := 6.0
# Ryan's Look A, design px: one large mark in a well, and a small heavy one in its corner for what the reward works on.
const BADGE := 48.0
const HERO := 34.0
const CORNER := 18.0
const GOLD := Color("#e8cf6a")
const TIERS := {"common": [1, Color("#8998ab")], "rare": [2, Color("#62ccff")], "epic": [3, Color("#c58bff")],
	"linked": [2, GOLD], "legendary": [4, GOLD]}
static var _scope_pattern := RegEx.create_from_string("(?i)^(fleet-wide|ships?|ships? only) *\\(([0-9]+)\\)$")


class RarityPips extends Control:
	var count: int
	var ink: Color
	var pair: Array

	func _init(tier: String, cores: Array, k: float) -> void:
		name = "RewardTag"
		mouse_filter = MOUSE_FILTER_IGNORE
		size_flags_horizontal = SIZE_SHRINK_END
		count = TIERS[tier][0]
		ink = TIERS[tier][1]
		if tier == "linked": pair = cores if cores.size() == 2 else [GOLD, GOLD]
		custom_minimum_size = Vector2(4, 1) * T3.px(12, k)

	func _draw() -> void:
		var unit := size.y
		if pair.size() == 2:
			for i in 2:
				var centre := Vector2(size.x - unit * (1.75 - i * 1.25), unit * 0.5)
				GS.diamond(self, centre, unit * 0.5, GOLD)
				GS.diamond(self, centre, unit * 0.38, pair[i])
			return
		var side := roundf(unit * 0.65)
		var slots := maxi(3, count)
		var start := Vector2(size.x - side - (slots - 1) * unit, (unit - side) * 0.5).round()
		GS.draw_pips(self, start, 1.0, count, ink, side, side, unit - side, slots, Color("#536170"))


class HexStrip extends Control:
	var solid: int
	var ghosts: int
	var ramp: bool
	var ink: Color

	func _init(steps: Dictionary, col: Color, k: float) -> void:
		name = "RewardHexes"
		mouse_filter = MOUSE_FILTER_IGNORE
		solid = steps["solid"]
		ghosts = steps.get("ghosts", 0)
		ramp = steps.has("peak")
		ink = T3.colour(&"text_quiet") if ghosts else col
		custom_minimum_size = Vector2(T3.px(24 * (solid + ghosts), k), T3.px(26, k))

	func _draw() -> void:
		DeckParts._paint(self, marks())

	func marks() -> Array:
		var out := []
		var pitch := size.x / (solid + ghosts)
		var stroke := maxf(1.0, pitch * 0.075)
		for i in solid + ghosts:
			var centre := Vector2((i + 0.5) * pitch, size.y * 0.5)
			var points := DeckParts.hexagon(centre, pitch * 0.44)
			var col := ink if i < solid else T3.colour(&"good")
			DeckParts._fill(out, "step" if i < solid else "ghost", points, Color(col, 0.25 + 0.22 * i if ramp else 0.28))
			# The fill keeps six colours. Only the outline repeats its first vertex.
			points = DeckParts._closed(points)
			if i < solid:
				DeckParts._line(out, "edge", points, col, stroke, 1.0)
			else:
				for j in 6:
					for t in [0.0, 0.5]:
						var dash := [points[j].lerp(points[j + 1], t), points[j].lerp(points[j + 1], t + 0.3)]
						DeckParts._line(out, "dash", dash, col, stroke, 1.0)
				for v in [Vector2.UP, Vector2.RIGHT]:
					DeckParts._line(out, "plus", [centre - v * pitch * 0.15, centre + v * pitch * 0.15], col, stroke, 1.0)
		return out


# Cache the painter's polygons across hover, selection and focus changes. A HUD badge only wears the gold frame.
static func tier_trim(b: Control, k: float, tier: String) -> void:
	var layout := func(): b.set_meta("reward_trim", _trim_marks(b.size, k, tier))
	layout.call()
	b.resized.connect(layout)
	b.draw.connect(func(): DeckParts._paint(b, b.get_meta("reward_trim", [])))


static func _trim_marks(size: Vector2, k: float, tier: String) -> Array:
	const STROKE := 1.4
	var out := []
	var badge := tier == "badge"
	var ink: Color = GOLD if badge else TIERS[tier][1]
	# bake_t3_art.gd: the command face drops 1 px on press and leaves 2 px below when raised.
	# Keep even the soft edge of the stroke's 60 degree joins inside both silhouettes.
	var pad := ceilf(DeckParts._edge(STROKE, k) / cos(PI / 6.0) + (0.0 if badge else k) + 0.25)
	var bottom := size.y - pad - (0.0 if badge else 2.0 * k)
	var right := size.x - pad
	var run := (12.0 if badge else 9.0) * k - pad * 0.5
	var rise := run * T3.CHAMFER_SLOPE
	if right - pad <= 2.0 * run or bottom - pad <= 2.0 * rise: return out
	if ink == GOLD:
		var frame := PackedVector2Array([
			Vector2(pad + run, pad), Vector2(right - run, pad),
			Vector2(right, pad + rise), Vector2(right, bottom - rise),
			Vector2(right - run, bottom), Vector2(pad + run, bottom),
			Vector2(pad, bottom - rise), Vector2(pad, pad + rise)])
		DeckParts._fill(out, "GildedTint", frame, Color("#a5603221"))
		DeckParts._line(out, "GildedFrame", DeckParts._closed(frame), GOLD, STROKE, k)
	if badge: return out
	# Cut the rim on the same two diagonals. The glow starts at its inner edge and fades only to the right.
	var width := T3.px(5, k)
	var inset := (run - width) * T3.CHAMFER_SLOPE
	var top := Vector2(pad + width, pad + inset)
	var foot := Vector2(pad + width, bottom - inset)
	var rim := PackedVector2Array([Vector2(pad, pad + rise), top, foot, Vector2(pad, bottom - rise)])
	DeckParts._fill(out, "RarityRim", rim, ink)
	if tier != "common":
		var fade := Vector2(T3.px(7, k), 0)
		var lit := Color(ink, 0.48)
		var clear := Color(ink, 0.0)
		out.append({"kind": "RarityGlow", "points": PackedVector2Array([top, top + fade, foot + fade, foot]),
			"cols": PackedColorArray([lit, clear, clear, lit]), "uv": PackedVector2Array(), "tex": null})
	return out


# The hover's words for a player on the keys. It is open while three things hold: the keys are on its control, some of that
# control is in sight, and the mouse is reading no hover. It takes no space, and covers neither its control nor a button.
class FullText extends PanelContainer:
	var _on: Control   # the control it speaks for
	var _words: Label
	var _scroll: ScrollContainer
	var _k := 1.0
	var _keys := true   # the last press was a key, not a click
	var _pointer := false   # the pointer has moved since
	var _found := []   # what the last place was found among
	var _hover_host: Node
	var _hover_cards: Array[Control] = []
	var _hover_dirty := true
	var _hover_scans := 0
	var _buttons_page: Control
	var _page_buttons: Array[BaseButton] = []
	var _buttons_dirty := true
	var _button_scans := 0
	var _tree: SceneTree

	func _init(on: Control, words: String, k: float, scope := "") -> void:
		_on = on
		_k = k
		name = "RewardFull"
		visible = false
		top_level = true
		z_index = 1
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_theme_stylebox_override("panel", GS.tip(k))
		_words = Kit.label(words, 17, k, GS.TEXT)
		if scope.is_empty(): add_child(_words)
		else:
			var detail := Dialog.column(4, k)
			add_child(detail)
			detail.add_child(_words)
			detail.add_child(Kit.label(scope.to_upper(), 17, k, T3.colour(&"text_quiet"), GS.medium(), false))
		on.focus_entered.connect(_refresh)
		on.focus_exited.connect(_refresh)

	func _ready() -> void:
		var up := get_parent()
		while up != null and not up is ScrollContainer: up = up.get_parent()
		_scroll = up as ScrollContainer
		_refresh()

	func _input(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			_pointer = true
		elif event is InputEventKey and event.pressed:
			_keys = true
			_pointer = false
			_refresh()
		elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_keys = false
			_refresh()

	func _exit_tree() -> void:
		_clear_caches()

	func _refresh() -> void:
		set_process(_keys and is_instance_valid(_on) and _on.has_focus())
		if is_processing(): _process(0.0)
		else:
			_clear_caches()
			hide()

	func _process(_delta: float) -> void:
		var card := _in_sight(_on) if is_instance_valid(_on) else Rect2()
		visible = card.has_area() and not _mouse_reads()
		if visible: _place(card)

	# The part of a control that its scroll boxes show.
	static func _in_sight(c: Control) -> Rect2:
		var part := c.get_global_rect() if c.is_visible_in_tree() else Rect2()
		while c != null:
			if c is ScrollContainer: part = part.intersection(c.get_global_rect())
			c = c.get_parent_control()
		return part

	# The pointer has moved onto something with a hover, or a hover is still up from before the last key. A pointer at rest
	# does not count: a dialog often opens under it.
	func _mouse_reads() -> bool:
		var c := get_viewport().gui_get_hovered_control()
		while c != null and c.tooltip_text == "":
			c = null if c.top_level or c.mouse_filter == MOUSE_FILTER_STOP else c.get_parent_control()
		if c != null and (_pointer or c.get_children().any(func(n): return n is PopupPanel and n.visible)): return true
		# A rail's own hover card, which the yard hangs beside its page.
		return _has_visible_row_hover()

	func _bind_tree() -> void:
		var tree := get_tree()
		if tree != null and not tree.node_added.is_connected(_on_tree_node_added):
			tree.node_added.connect(_on_tree_node_added)
			_tree = tree

	func _clear_caches() -> void:
		if is_instance_valid(_tree) and _tree.node_added.is_connected(_on_tree_node_added):
			_tree.node_added.disconnect(_on_tree_node_added)
		_tree = null
		_hover_host = null
		_hover_cards.clear()
		_hover_dirty = true
		_buttons_page = null
		_page_buttons.clear()
		_buttons_dirty = true

	func _on_tree_node_added(node: Node) -> void:
		if node.name == &"RowHoverCard":
			_hover_dirty = true
		if node is BaseButton:
			_buttons_dirty = true

	func _refresh_hover_cards(host: Node) -> void:
		_hover_cards.clear()
		_hover_host = host
		_hover_dirty = false
		_hover_scans += 1
		if host == null:
			return
		for node: Node in host.find_children("RowHoverCard", "Control", true, false):
			if node is Control:
				_hover_cards.append(node as Control)

	func _refresh_page_buttons(page: Control) -> void:
		_page_buttons.clear()
		_buttons_page = page
		_buttons_dirty = false
		_button_scans += 1
		if page == null:
			return
		for node: Node in page.find_children("*", "BaseButton", true, false):
			if node is BaseButton and node != _on:
				_page_buttons.append(node as BaseButton)

	func _get_page_buttons(page: Control) -> Array[BaseButton]:
		_bind_tree()
		if _buttons_dirty or page != _buttons_page:
			_refresh_page_buttons(page)
		for i in _page_buttons.size():
			var item: Variant = _page_buttons[i]
			if not is_instance_valid(item):
				_refresh_page_buttons(page)
				break
			var b: BaseButton = item as BaseButton
			if b == null or not b.is_inside_tree() or not page.is_ancestor_of(b):
				_refresh_page_buttons(page)
				break
		return _page_buttons

	func _has_visible_row_hover() -> bool:
		var page := _page()
		var host: Node = page.get_parent() if page != null else null
		if host == null:
			_hover_host = null
			_hover_cards.clear()
			_hover_dirty = true
			return false
		_bind_tree()
		if _hover_dirty or host != _hover_host:
			_refresh_hover_cards(host)
		var stale := false
		for i in _hover_cards.size():
			var item: Variant = _hover_cards[i]
			if not is_instance_valid(item):
				stale = true
				break
			var card: Control = item as Control
			if card == null or not card.is_inside_tree() or not host.is_ancestor_of(card) or card.name != &"RowHoverCard":
				stale = true
				break
			if card.is_visible_in_tree():
				return true
		if stale:
			_refresh_hover_cards(host)
			for card: Control in _hover_cards:
				if is_instance_valid(card) and card.is_visible_in_tree():
					return true
		return false

	# The dialog or the page the control is on.
	func _page() -> Control:
		if not is_instance_valid(_on): return null
		var page := _on
		while page.get_parent_control() != null and not page.get_global_rect().encloses(get_viewport_rect()): page = page.get_parent_control()
		return page

	# Finds its place again only when something moved. A panel with no clear place tries a wider, shorter shape, up to the
	# whole window's width.
	func _place(card: Rect2) -> void:
		var page := _page()
		if page == null: return
		var bounds := get_viewport_rect().grow(-10.0 * _k)
		var taken := [card]
		for b: BaseButton in _get_page_buttons(page):
			var part := _in_sight(b)
			if part.has_area(): taken.append(part)
		if _found == [bounds, taken]: return
		_found = [bounds, taken]
		var edge := (_scroll.get_global_rect() if is_instance_valid(_scroll) and _scroll.is_inside_tree() else card).end.x + 20.0 * _k
		var pad := get_theme_stylebox("panel").get_minimum_size().x
		var room := floorf(bounds.end.x - edge - pad) - 1.0
		for wide: float in [minf(room, 280.0 * _k) if room >= 240.0 * _k else 280.0 * _k, 420.0 * _k, 560.0 * _k, floorf(bounds.size.x - pad) - 1.0]:
			_words.custom_minimum_size.x = wide
			_words.size.x = wide
			_words.update_minimum_size()
			reset_size()
			var spot := _clear_spot(card, taken, bounds, edge)
			if spot.is_finite():
				global_position = spot.round()
				return
		global_position = Vector2(card.position.x, card.end.y + 10.0 * _k).clamp(bounds.position, bounds.end - size).round()

	# Beside the dialog when there is room, else over or under the card: the nearest place clear of the card and every button.
	func _clear_spot(card: Rect2, taken: Array, bounds: Rect2, edge: float) -> Vector2:
		var gap := 10.0 * _k
		var beside := maxf(edge, minf(edge + 2.0 * gap, bounds.end.x - size.x))
		var best := Vector2.INF
		var least := INF
		var ys := [card.position.y, bounds.position.y, bounds.end.y - size.y]
		for r: Rect2 in taken: ys.append_array([r.end.y + gap, r.position.y - gap - size.y])
		for x: float in [beside, card.position.x, card.end.x - size.x, bounds.position.x]:
			for y: float in ys:
				var spot := Rect2(x, y, size.x, size.y)
				var far := absf(y - card.position.y) if x == beside else bounds.size.y + absf(spot.get_center().y - card.get_center().y)
				if far < least and bounds.encloses(spot) and not taken.any(spot.intersects):
					least = far
					best = spot.position
		return best


## The whole rule behind a short line, on the control's hover and for the keys.
static func full_text(on: Control, words: String, k: float, scope := "") -> void:
	on.tooltip_text = tip_lines(words)
	if words != "": for_keys(on, words, k, null, scope)


## The whole rule in sight while the keys are on this control: see FullText.
## by: the control that holds the rule, when it is not this one (a plain button holds no words but its own).
static func for_keys(on: Control, words: String, k: float, by: Control = null, scope := "") -> void:
	on.accessibility_description = words if scope.is_empty() else words + "\n" + scope
	(on if by == null else by).add_child(FullText.new(on, words, k, scope))


## Words broken into lines for a tooltip, which does not wrap by itself.
static func tip_lines(text: String, width := 64) -> String:
	var out := PackedStringArray()
	for paragraph in text.split("\n"):
		var line := ""
		for word in paragraph.split(" "):
			if line != "" and line.length() + 1 + word.length() > width:
				out.append(line)
				line = word
			else:
				line = word if line == "" else line + " " + word
		out.append(line)
	return "\n".join(out)


## A piece of salvage as reward_face.gd gives a protocol: {icon, on, figure, pills, short, hover}. The Chorus are paid in
## biomass (relicFigure) and mend carapace, so what Scrap Rig repairs says so.
static func relic(C, id) -> Dictionary:
	var row: Dictionary = C.RELIC_CARDS[id].merged({"fig": C.relicFigure(id)}, true)
	if id == "salvage" and C._is_chorus(): row["fig2"] = str(row["fig2"]).replace("hull", "carapace")
	var pills: Array = RewardFace.pills(row, func(fig: String) -> String: return fig)
	return {"icon": row["icon"], "on": "", "figure": pills[0]["text"], "pills": pills, "short": row["short"], "hover": C.relicDesc(id) + "\n" + C.relicFlavour(id)}


## A reward's figures and short line in words, where there is no card: "+2 movement, +1 turn. Round 1 only."
static func line(face: Dictionary) -> String:
	var parts := PackedStringArray([", ".join(face["pills"].map(func(p): return p["text"])), str(face["short"]).trim_suffix(".")])
	return " ".join(Array(parts).filter(func(p): return p != "").map(func(p): return p + "."))


## The part of a make() spec that comes from a reward's face, in its core's or its kind's colour.
static func dress(face: Dictionary, k: float, col: Color) -> Dictionary:
	return {"mark": badge(face["icon"], k, col, "", face["on"]), "pills": face["pills"], "effect": face["short"], "role": "short",
		"tip": face["hover"], "steps": face.get("steps", {}), "pair": face.get("pair", [])}


# The campaign sends one tag for the tier, core names, eligibility and any other notes.
static func _metadata(raw: String, who: String) -> Dictionary:
	var data := {"tier": "", "scope": "", "count": "", "icon": "hull", "notes": raw.to_upper()}
	var notes := PackedStringArray()
	for field in raw.split("·", false):
		var part := field.strip_edges()
		var key := part.to_lower().get_slice(":", 0).trim_suffix(" duo")
		var scope := _scope_pattern.search(part)
		if TIERS.has(key):
			data.tier = key
			if part.contains(":"): notes.append(part.split(":", true, 1)[1].strip_edges())
		elif scope:
			data.scope = part
			data.count = scope.get_string(2)
			if scope.get_string(1).to_lower() == "fleet-wide": data.icon = "fleet_pill"
		elif part.to_lower() == "0 eligible ships":
			data.scope = part
			data.count = "0"
		else: notes.append(part)
	if data.tier != "" or data.count != "":
		data.notes = "  ".join(notes)
		if data.count == "" and who.begins_with("Affects "): data.count = who.get_slice(" ", 1)
	return data


static func _scope(meta: Dictionary, k: float) -> PanelContainer:
	var chip := PanelContainer.new()
	chip.name = "RewardScope"
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	chip.add_theme_stylebox_override("panel", T3.art_box("t3_pill", k))
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", T3.px(4, k))
	chip.add_child(row)
	var icon := mark(meta.icon, k, T3.colour(&"text_quiet"), true)
	icon.custom_minimum_size = Vector2.ONE * T3.px(22, k)
	row.add_child(icon)
	row.add_child(Kit.label(meta.count, 17, k, T3.colour(&"text"), GS.num(), false))
	return chip


## spec: name, effect ("" leaves no line), and optionally role (the effect's text role), tag, tag_col, who, mark (a Control
## for the badge), key (the digit; "" still holds its gutter, so a card past the ninth lines up), pills ([{text, tone}]; none
## keeps no rail), extra (more rows), off and tip (the whole rule, see full_text()).
static func make(k: float, spec: Dictionary) -> PanelContainer:
	var off := bool(spec.get("off", false))
	var b := ChoiceScript.new()
	b.name = "RewardCard"
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var plain := Dialog.pick_boxes(false, k, 16.0, 11.0)
	b.setup(plain["normal"], plain["hover"], plain["pressed"], off)
	if not off: b.sb_selected = Dialog.pick_boxes(true, k, 16.0, 11.0)["normal"]
	b.ring = GS.focus_ring(k)
	b.set_meta("reward_card", true)
	var meta := _metadata(str(spec.get("tag", "")), str(spec.get("who", "")))
	var tier: String = meta.tier
	if tier != "":
		tier_trim(b, k, tier)
		b.accessibility_name = "%s, %s" % [spec["name"], tier.capitalize()]
	full_text(b, str(spec.get("tip", "")), k, meta.scope)
	var rec_v: Variant = spec.get("recipients", {})
	var rec: Dictionary = rec_v if rec_v is Dictionary else {}
	var strip: Control = ProtocolScope.build(k, rec, meta) if not rec.is_empty() else null
	var hide_effect: bool = strip != null and bool(rec.get("all_ships", false)) and str(spec.get("effect", "")) == "All ships"
	if strip != null:
		var rnames: PackedStringArray = strip.get_meta("recipient_names", PackedStringArray())
		if not rnames.is_empty():
			var affect: String = "Affects: " + ", ".join(rnames)
			b.accessibility_description = affect if b.accessibility_description.is_empty() else b.accessibility_description + "\n" + affect
	var row := HBoxContainer.new()
	row.name = "RewardRow"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", T3.px(16, k))
	b.add_child(row)
	b.tree_entered.connect(_level_soon.bind(b))
	row.minimum_size_changed.connect(_level_soon.bind(b))   # its words have wrapped again
	if spec.has("key"): row.add_child(_gutter(str(spec["key"]), k))
	if spec.get("mark") is Control:
		var mark: Control = spec["mark"]
		mark.name = "RewardMark"
		mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(mark)
	var words := Dialog.column(3, k)
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(words)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", T3.px(12, k))
	words.add_child(head)
	var title := Kit.role_label(T3.title_case(str(spec["name"])), "Modals", "choice", k, T3.colour(&"disabled") if off else UiF2.TEXT_BRIGHT, GS.semi())
	title.name = "RewardName"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	if meta.count != "":
		title.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		Kit.wrap_safe(title, GS.semi(), Kit.role_px("choice", k), T3.px(300, k))
		head.add_child(_scope(meta, k))
	if meta.notes != "":
		var tag := Kit.role_label(meta.notes, "Modals", "requirement", k, T3.text_safe(spec.get("tag_col", T3.colour(&"text_quiet"))), GS.medium(), "hint")
		tag.name = "RewardTag" if tier == "" else "RewardNotes"
		tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if tier == "":
			tag.autowrap_mode = TextServer.AUTOWRAP_OFF
			head.add_child(tag)
		else: words.add_child(tag)
	var said := str(spec["effect"])
	if said != "" and not hide_effect:
		var effect: Control = Dialog.effect(said, k, T3.colour(&"text")) if Dialog.has_drawback(said) \
			else Kit.role_label(said, "Modals", str(spec.get("role", "detail")), k, T3.colour(&"text"), GS.sheet_body(), "detail")
		effect.name = "RewardEffect"
		effect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.add_child(effect)
	var steps: Dictionary = spec.get("steps", {})
	if not steps.is_empty():
		var diagram := HBoxContainer.new()
		diagram.mouse_filter = Control.MOUSE_FILTER_IGNORE
		diagram.add_theme_constant_override("separation", T3.px(10, k))
		diagram.add_child(HexStrip.new(steps, TIERS[tier][1] if tier != "" else T3.colour(&"text"), k))
		if steps.has("peak"): diagram.add_child(Kit.label(steps.peak, 17, k, T3.colour(&"good"), GS.num(), false))
		words.add_child(diagram)
	if strip != null:
		words.add_child(strip)
	elif str(spec.get("who", "")) != "":
		var who := Kit.role_label(str(spec["who"]), "Modals", "fleet fit", k, T3.colour(&"text_quiet"), GS.sheet_medium(), "hint")
		who.name = "RewardWho"
		who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.add_child(who)
	for extra in spec.get("extra", []): words.add_child(extra)
	var pills: Array = spec.get("pills", [])
	var holder: BoxContainer = row
	if tier != "":
		var stack := Dialog.column(4, k)
		stack.size_flags_horizontal = Control.SIZE_SHRINK_END
		stack.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(stack)
		stack.add_child(RarityPips.new(tier, spec.get("pair", []), k))
		holder = stack
	if not pills.is_empty():
		var rail := Dialog.column(int(PILL_GAP), k)
		rail.name = "RewardRail"
		rail.alignment = BoxContainer.ALIGNMENT_CENTER
		rail.size_flags_horizontal = Control.SIZE_SHRINK_END
		rail.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		# Room for two pills on every card that has one, so a card is no shorter for having one. Its text can round a pill up
		# by a pixel.
		rail.custom_minimum_size = Vector2(T3.px(RAIL, k), 2 * (T3.px(T3.PILL_HEIGHT, k) + 1) + T3.px(PILL_GAP, k))
		holder.add_child(rail)
		for p: Dictionary in pills:
			var one := pill(str(p["text"]), &"neutral" if off else StringName(p["tone"]), k)
			one.size_flags_horizontal = Control.SIZE_SHRINK_END
			rail.add_child(one)
	return b


# One offer's cards all stand as tall as its tallest, whatever each has to say, so no choice looks like the lesser one. A
# card's own height is known only once its lines have wrapped, so every card asks again when that changes. The list answers
# once for all of them, later in the same frame.
static func _level_soon(card: Control) -> void:
	var list := card.get_parent()
	if list == null or list.has_meta("leveling"): return
	list.set_meta("leveling", true)
	_level.call_deferred(list)


static func _level(list) -> void:   # untyped: the list may be gone by now
	if not is_instance_valid(list): return
	list.remove_meta("leveling")
	var cards: Array = list.get_children().filter(func(c): return c.has_meta("reward_card") and not c.is_queued_for_deletion())
	if cards.is_empty(): return
	var tall: float = cards.map(own_height).max()
	for c: Control in cards: c.custom_minimum_size.y = tall


## What a card needs for its own words and pills.
static func own_height(card: Control) -> float:
	return card.get_node("RewardRow").get_combined_minimum_size().y + card.sb_normal.get_minimum_size().y


## Words as the kit's framed pill. A first word with a number in it is the figure ("+15%" of "+15% hull"). Words with none
## ("No recoil") are all caption.
static func pill(text: String, tone: StringName, k: float, icon := "") -> PanelContainer:
	var parts := text.split(" ", true, 1)
	var counted := RegEx.create_from_string("[0-9]").search(parts[0]) != null
	return T3.stat_pill(parts[0] if counted else "", parts[1] if counted and parts.size() > 1 else ("" if counted else text), tone, icon, k)


# The number key's own column at the card's left, centred on its height, clear of everything the card says.
static func _gutter(key: String, k: float) -> CenterContainer:
	var lane := CenterContainer.new()
	lane.name = "RewardGutter"
	lane.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lane.custom_minimum_size.x = T3.px(GUTTER, k)
	if key != "": lane.add_child(digit(key, k))
	return lane


# The number key as the kit's keycap, sized so one digit and the next line up down a column of cards.
static func digit(key: String, k: float) -> PanelContainer:
	var cap := T3.keycap(key, k)
	cap.name = "keycap"
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return cap


## The badge at a card's left: a recessed well with a reward's mark (see mark()), and in its corner the heavy small one
## that says what the reward works on (on). A core's own letter (glyph) stands only in its dialog's head and on the card
## that eats it.
static func badge(kind: String, k: float, col := UiF2.TEXT_BRIGHT, glyph := "", on := "") -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	T3.recess(p, k)
	p.custom_minimum_size = Vector2.ONE * T3.px(BADGE, k)
	for s in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]: p.get_theme_stylebox("panel").set_content_margin(s, 0.0 if on == "" else float(T3.px(2, k)))
	if glyph != "":
		var l := Kit.label(glyph, 20, k, T3.text_safe(col), GS.semi(), false)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		p.add_child(l)
		return p
	var hero := mark(kind, k, T3.text_safe(col))
	hero.custom_minimum_size = Vector2.ONE * T3.px(HERO, k)
	p.add_child(hero)
	if on != "":
		var corner := mark(on, k, T3.text_safe(col), true)
		corner.name = "RewardCorner"
		corner.custom_minimum_size = Vector2.ONE * T3.px(CORNER, k)
		p.add_child(corner)
		for way in ["size_flags_horizontal", "size_flags_vertical"]:
			hero.set(way, Control.SIZE_SHRINK_BEGIN)
			corner.set(way, Control.SIZE_SHRINK_END)
	return p


## One bare mark: the kit's own drawing for a crate, a perk or a refit, else the KEEL glyph of that name. heavy: the thicker
## cut that an 18 px mark needs.
static func mark(kind: String, k: float, col: Color, heavy := false) -> Control:
	if kind in ["salvage", "perk", "refit"]: return T3.reward_mark(kind, k, col)
	var t := TextureRect.new()
	t.texture = Icons.glyph(kind, heavy)
	t.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.custom_minimum_size = Vector2.ONE * T3.px(28, k)
	t.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.modulate = col
	t.set_meta("reward_mark", kind)
	return t
