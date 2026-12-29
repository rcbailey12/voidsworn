extends Control
# FL5, The Manifest (R285). Selection and held refits are local UI state.
# All changes still go through the campaign's existing equip, unequip and verb actions.
const GS = preload("res://ui/theme/glass_shell.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const KeyBindings = preload("res://ui/theme/key_bindings.gd")
const RewardPick = preload("res://ui/campaign/reward_pick.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")
const View = preload("res://campaign/campaign_view.gd")
const Portrait = preload("res://ui/campaign/fleet_portrait.gd")
const RowHover = preload("res://ui/campaign/row_hover.gd")
const SYTheme = preload("res://ui/theme/shipyard_theme.gd")
const ULTRAWIDE := 2.0        # aspect threshold matching shipyard.gd so 16:9 stays identical at every UI scale
const PAGE_W := 1920.0        # design px: widest manifest page on 21:9 and wider monitors
var ui
var C
var state: Dictionary
var back := ""
var k := 1.0
var width := 1920.0
var height := 1080.0
var page_x := 72.0
var page_w := 1920.0
var manifest_w: float
var middle_x: float
var middle_w: float
var sheet_x: float
var sheet_w: float
var rows: Array = []
var ink: Array = []
var portraits := {}
var workspace: Control
var detail: Control
var primary: Button
var manifest_scroll: ScrollContainer
var row_hover: RowHover

func setup(host, data: Dictionary, local_state: Dictionary) -> void:
	ui = host; C = ui.C; state = local_state; back = str(data.get("back", "")); k = ui.k
	var raw_size: Vector2 = ui.get_viewport().get_visible_rect().size
	var size: Vector2 = raw_size / k; width = size.x; height = size.y
	page_w = minf(width, PAGE_W) if raw_size.x > raw_size.y * ULTRAWIDE else width
	page_x = (width - page_w) * 0.5 + 72.0
	var usable := page_w - 144.0 - 2.0 * 32.0
	manifest_w = usable * 0.32
	middle_x = page_x + manifest_w + 32.0
	middle_w = usable * 0.42
	sheet_x = middle_x + middle_w + 32.0
	sheet_w = usable * 0.26
	name = "FL5"; set_anchors_preset(Control.PRESET_FULL_RECT); theme = GS.ledger_theme(k)
	var veil = TextureRect.new(); veil.texture = GS.ledger_veil(); veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	veil.mouse_filter = MOUSE_FILTER_IGNORE; add_child(veil)
	if C._ship(state["uid"]) == null:
		var flag = C.flagshipOf(); state["uid"] = str(flag["uid"]) if flag != null else (str(C.RUN["fleet"][0]["uid"]) if not C.RUN["fleet"].is_empty() else "")
	build()

func at(n: Control, rect: Rect2, parent: Control = self) -> Control:
	parent.add_child(n); n.position = rect.position * k; n.size = rect.size * k; return n

func words(t: String, rect: Rect2, fs := 18, col := GS.TEXT2, face: Font = null, parent: Control = self) -> Label:
	var l = Label.new(); l.text = t; l.mouse_filter = MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", GS.sheet_body() if face == null else face)
	l.add_theme_font_size_override("font_size", ui.px(fs)); l.add_theme_color_override("font_color", col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; at(l, rect, parent)
	ink.append(l); return l

func head(t: String, rect: Rect2, fs := 28, parent: Control = self) -> Label:
	return words(t.to_upper(), rect, fs, GS.TEXT, GS.sheet_name(), parent)

func style_link(b: Button) -> void:
	GS.plain_button(b, k, 18, GS.sheet_body()); b.add_theme_stylebox_override("focus", GS.ledger_focus(k))
	b.add_theme_color_override("font_color", GS.TEXT2)
	b.add_theme_color_override("font_disabled_color", GS.TEXT3)
	for st in ["font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, GS.TEXT)

func link(t: String, rect: Rect2, cb: Callable, parent: Control = self, tip := "") -> Button:
	var b = Button.new(); b.text = t; b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	style_link(b)
	b.tooltip_text = tip; b.pressed.connect(cb); at(b, rect, parent); ink.append(b); return b

const SHEET_GUTTER := 12.0   # design px: the specification sheet's right gutter for its scroll bar (issue 4054 A10)
const ARC_WIDEST := "Starboard flank"   # the longest arc name (campaign_tables ARC_NAME), reserved in the weapon table
const WEAPON_COL_MINS := [ARC_WIDEST, "damage", "range", "reload"]


func meter(parent: Control, rect: Rect2, hp: float, total: float, col := GS.TEXT2) -> void:
	var bar = Control.new(); bar.mouse_filter = MOUSE_FILTER_IGNORE
	bar.set_meta("meter_color", col)   # issue 4054 A10: checks read the fill colour (low hull tint)
	bar.draw.connect(func():
		bar.draw_rect(Rect2(Vector2.ZERO, bar.size), GS.SHEET_HAIR)
		bar.draw_rect(Rect2(Vector2.ZERO, Vector2(bar.size.x * clampf(hp / maxf(1, total), 0, 1), bar.size.y)), col))
	at(bar, rect, parent)

func picture(ship: Dictionary, rect: Rect2, parent: Control) -> void:
	var tpl = str(ship["tpl"])
	var render_w := minf(middle_w, 1000.0)   # issue 4597 (P1-9): an ultrawide column never asks for a 4000 px render
	if not portraits.has(tpl): portraits[tpl] = Portrait.make(self, C, ship, Vector2i(ui.px(render_w * 2), ui.px(render_w)))
	var art = portraits[tpl]
	if art["texture"] == null:
		words("Model unavailable", rect, 17, GS.TEXT2, null, parent); return
	var tr = TextureRect.new(); tr.texture = art["texture"]; tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED; tr.mouse_filter = MOUSE_FILTER_IGNORE; at(tr, rect, parent)
	Portrait.bind_target(art, tr)

func build() -> void:
	head("Fleet", Rect2(page_x, 38, 400, 78), 52)
	var damaged = C.RUN["fleet"].filter(func(s): return float(s["hp"]) < float(C.derive(s)["maxHp"]))
	words(str(C.RUN["fleet"].size()), Rect2(middle_x + middle_w * 0.2, 48, 150, 56), 40, GS.TEXT, GS.num_bold())
	words("SHIPS", Rect2(middle_x + middle_w * 0.2, 108, 150, 26), 17, GS.TEXT_DIM)
	words(str(damaged.size()), Rect2(middle_x + middle_w * 0.55, 48, 150, 56), 40, GS.TEXT, GS.num_bold())
	words("DAMAGED", Rect2(middle_x + middle_w * 0.55, 108, 160, 26), 17, GS.TEXT_DIM)
	var rule_y := 184.0
	var fa = View.faction_action(C)
	if not fa.is_empty():
		var cost = str(fa["cost_short"]).replace("credits", "CR").replace("experience from your flagship captain", "XP")
		if cost.ends_with(" from the hold"): cost = "1 graft"   # Full name on hover and in Fleet doctrine.
		if cost.begins_with("Free"): cost = "Free"
		var change_text := "Change"
		var change_w := ceilf(GS.sheet_body().get_string_size(change_text, HORIZONTAL_ALIGNMENT_LEFT, -1, ui.px(18)).x / k) + 8.0
		var cost_w := minf(manifest_w * 0.34, ceilf(GS.num().get_string_size(cost, HORIZONTAL_ALIGNMENT_LEFT, -1, ui.px(17)).x / k) + 8.0)
		var title_w := maxf(120.0, manifest_w - cost_w - change_w - 20.0)
		var title_text := str(fa["n"]).to_upper()
		var measured_h := ceilf(GS.sheet_name().get_multiline_string_size(title_text, HORIZONTAL_ALIGNMENT_LEFT, title_w * k, ui.px(28)).y / k)
		var title_h := maxf(38.0, measured_h + 4.0)
		var title = head(fa["n"], Rect2(page_x, 140, title_w, title_h))
		title.set_meta("fa_title", true)
		title.mouse_filter = MOUSE_FILTER_PASS; title.tooltip_text = fa["d"] + "\n" + fa["cost"]
		var cost_h := maxf(28.0, ceilf(GS.num().get_multiline_string_size(cost, HORIZONTAL_ALIGNMENT_RIGHT, cost_w * k, ui.px(17)).y / k) + 4.0)
		var price_x := page_x + manifest_w - change_w - 10.0 - cost_w
		var price = words(cost, Rect2(price_x, 148, cost_w, cost_h), 17, GS.TEXT2, GS.num())
		price.set_meta("fa_price", true)
		price.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		price.mouse_filter = MOUSE_FILTER_PASS; price.tooltip_text = fa["cost"]
		var change := link(change_text, Rect2(page_x + manifest_w - change_w, 142, change_w, 36), func(): mode("doctrine"))
		change.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		change.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		change.position.x = (page_x + manifest_w) * k - change.size.x
		rule_y = maxf(184.0, maxf(140.0 + title_h, 148.0 + cost_h) + 6.0)
	var extra_y := rule_y - 184.0
	var rule = ColorRect.new(); rule.color = GS.SHEET_HAIR; rule.mouse_filter = MOUSE_FILTER_IGNORE
	rule.set_meta("fa_rule", true)
	at(rule, Rect2(page_x, rule_y, page_w - 144.0, 1))
	manifest_scroll = ScrollContainer.new(); manifest_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	at(manifest_scroll, Rect2(page_x - 22.0, 210 + extra_y, manifest_w + 22, height - 314 - extra_y))
	row_hover = RowHover.new()
	row_hover.column = manifest_scroll
	row_hover.gap = ui.px(12)
	var list = VBoxContainer.new(); list.size_flags_horizontal = Control.SIZE_EXPAND_FILL; list.add_theme_constant_override("separation", 0)
	manifest_scroll.add_child(list)
	for group in [damaged, C.RUN["fleet"].filter(func(s): return not damaged.has(s))]:
		if group.is_empty(): continue
		var tight := manifest_w < 310.0   # issue 4597 (P1-11): a 5:4 or 4:3 column has no room for both on one line
		var heading = Control.new(); heading.custom_minimum_size.y = ui.px(66 if tight else 40); list.add_child(heading)
		head(("Damaged" if group == damaged else "Full hull") + "  " + str(group.size()), Rect2(22, 0, manifest_w - 22.0, 36), 28, heading)
		var cp_head := words("Command points", Rect2(22.0 if tight else manifest_w - 148.0, 36.0 if tight else 4.0, 148, 28), 17, GS.TEXT2, null, heading)
		if not tight: cp_head.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		for ship in group: row(ship, group == damaged, list)
	if C.RUN["fleet"].is_empty():
		var empty_lbl := words("No ships in the fleet.", Rect2(page_x, 216 + extra_y, manifest_w, 40))
		empty_lbl.set_meta("fa_empty", true)
	workspace = Control.new(); at(workspace, Rect2(middle_x, 216 + extra_y, middle_w, height - 330 - extra_y))
	detail = Control.new(); at(detail, Rect2(sheet_x, 210 + extra_y, sheet_w, height - 330 - extra_y))
	primary = link("", Rect2(sheet_x, height - 80, sheet_w, 56), done)
	primary.theme_type_variation = UiF2.VAR_BTN_CTA
	var boxes := GS.sheet_jump_boxes(k)
	for style in UiF2.BUTTON_STATES: primary.add_theme_stylebox_override(style, boxes[style])
	var footer := HBoxContainer.new()
	footer.mouse_filter = MOUSE_FILTER_IGNORE
	primary.add_child(footer)
	footer.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	footer.offset_left = ui.px(24)
	footer.offset_right = -ui.px(15)
	var label := words("DONE", Rect2(), UiF2.CTA_SIZE, GS.TEXT, GS.action_font(k), footer)
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	Kit.wire_feedback(primary, boxes["hover"])
	GS.bind_sheet_label(primary, label, GS.TEXT)
	refresh()
	add_child(row_hover)

func row(ship: Dictionary, damaged: bool, parent: Control) -> void:
	var hull = C.HULLS[ship["tpl"]]; var derived = C.derive(ship)
	var name_w = GS.sheet_name().get_string_size(str(ship["name"]).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, ui.px(28)).x / k
	var cls_w = GS.sheet_body().get_string_size(hull["n"], HORIZONTAL_ALIGNMENT_LEFT, -1, ui.px(17)).x / k
	var cp_w := 40.0
	var cp_x := manifest_w - cp_w
	var start := clampf(manifest_w * 0.22, 82, 138)
	var available := maxf(40.0, cp_x - start - 12)
	var wrap_class: bool = name_w + cls_w + 24 > available
	var name_height := maxf(38, ceilf(GS.sheet_name().get_multiline_string_size(str(ship["name"]).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, available * k, ui.px(28)).y / k) + 4)
	# issue 4597: in a narrow column a long class name takes two lines, and the row grows with it
	var cls_font := GS.sheet_body()
	var cls_lines := roundf(cls_font.get_multiline_string_size(hull["n"], HORIZONTAL_ALIGNMENT_LEFT, available * k, ui.px(17)).y / cls_font.get_height(ui.px(17)))
	var cls_height := 24.0 * maxf(cls_lines, 1.0) if wrap_class else 0.0
	var rh := maxf(54, name_height + cls_height + (28 if damaged else 0))
	var b = Button.new(); b.text = ""; style_link(b)
	b.custom_minimum_size.y = ui.px(rh); parent.add_child(b)
	b.pressed.connect(func(): select_ship(str(ship["uid"])))
	# issue 1559 item 9: a mouse click picks the row without keeping the keyboard on it, so Enter is the screen's Done
	b.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and not (ev as InputEventMouseButton).pressed:
			(func() -> void: if is_instance_valid(b) and b.has_focus(): b.release_focus()).call_deferred())
	var ability = C.ABILITIES.get(hull.get("ab"), {})
	var tip := [str(ship["name"]),
		str(hull["n"]) + " · Mk " + C.roman(ship["mk"]),
		"Hull " + C.hull_text(ship["hp"]) + " / " + C.hull_text(derived["maxHp"])]
	if not ability.is_empty(): tip.append(str(ability["n"]) + ": " + str(ability["d"]))
	var wing_tip: String = C.wingHonors(ship)
	if not wing_tip.is_empty(): tip.append(wing_tip)
	b.tooltip_text = "\n".join(PackedStringArray(tip))
	row_hover.watch(b)
	picture(ship, Rect2(22, 5, start - 32, 40), b)
	head(ship["name"], Rect2(start, 0, available if wrap_class else name_w + 2, name_height), 28, b)
	words(hull["n"], Rect2(start if wrap_class else start + 18 + name_w, name_height - 4 if wrap_class else 9, available if wrap_class else cls_w + 3, 26), 17, GS.TEXT2, null, b)
	var cp_lbl := words(C.numstr(hull["cp"]), Rect2(cp_x, 9, cp_w, 28), 17, GS.TEXT2, GS.num(), b)
	cp_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	if damaged:
		var y = name_height + cls_height
		var hull_col := GS.hull_tint(float(ship["hp"]), float(derived["maxHp"]), GS.TEXT2)   # issue 3352 run 4: the battle HUD's warning line
		meter(b, Rect2(start, y + 9, available * 0.36, 5), ship["hp"], derived["maxHp"], hull_col)
		words(C.hull_text(ship["hp"]) + " / " + C.hull_text(derived["maxHp"]), Rect2(start + available * 0.4, y - 2, available * 0.6, 28), 17, hull_col, GS.num(), b)
	b.draw.connect(func():
		if state["uid"] == ship["uid"]: b.draw_rect(Rect2(Vector2(0, 18) * k, Vector2(10, 10) * k), GS.TEXT))
	rows.append({"ship": ship, "button": b, "damaged": damaged})

func clear_region(region: Control) -> void:
	for ch in region.get_children(): region.remove_child(ch); ch.queue_free()
	ink = ink.filter(func(n): return is_instance_valid(n) and n.is_inside_tree())

func mode(which: String) -> void:
	state["mode"] = which; state["held"] = {}; state.erase("move_error"); state.erase("spend_graft"); refresh()

func select_ship(uid: String) -> void:
	var held = state["held"]
	state.erase("move_error")
	if not held.is_empty() and held["uid"] != uid:
		var source = C._ship(held["uid"]); var target = C._ship(uid)
		if source != null and target != null and int(held["slot"]) < source["mods"].size():
			var m = source["mods"][held["slot"]]
			if not C.canFitModule(target, m):
				state["move_error"] = str(target["name"]) + ": " + Dialog.refit_names(C, C.fitBlock(target, m))
				refresh()
				return
			var inventory_index = C.RUN["inventory"].size()
			C.act("unequip", held["uid"] + ":" + str(held["slot"]))
			C.act("equip", str(inventory_index) + ":" + uid)
		state["held"] = {}
	state["uid"] = uid
	if state["held"].is_empty(): state["mode"] = ""
	refresh()

func refresh() -> void:
	if state["mode"] != "doctrine": state.erase("spend_graft")   # picking a ship drops an open question
	clear_region(workspace); clear_region(detail)
	for r in rows: r["button"].queue_redraw()
	var ship = C._ship(state["uid"])
	if ship != null: specification(ship)
	if state["mode"] == "doctrine": doctrine(); return
	if ship == null: words("Select a ship to inspect its refits.", Rect2(0, 40, middle_w, 60), 18, GS.TEXT2, null, workspace); return
	if state["mode"] == "hold": hold(ship); return
	var sc = ScrollContainer.new(); sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.set_anchors_preset(PRESET_FULL_RECT); workspace.add_child(sc)
	var v = VBoxContainer.new(); v.size_flags_horizontal = SIZE_EXPAND_FILL; v.add_theme_constant_override("separation", ui.px(8)); sc.add_child(v)
	v.add_child(ui.gap(24))
	if not state["held"].is_empty():
		var source = C._ship(state["held"]["uid"])
		if source != null and int(state["held"]["slot"]) < source["mods"].size():
			v.add_child(body("Moving " + T3.title_case(C.modName(source["mods"][state["held"]["slot"]])), 18, GS.MAP_EMBER))
		v.add_child(body(state.get("move_error", "Choose a ship with a free compatible slot."), 18, GS.TEXT))
		var cancel := Button.new()
		cancel.text = "Cancel Move"
		cancel.alignment = HORIZONTAL_ALIGNMENT_LEFT
		style_link(cancel)
		cancel.pressed.connect(func(): mode(""))
		v.add_child(cancel)
	# Issue 4597 (P1-9): the art follows the column's width but never takes the refit slots' room. 16:9 is unchanged.
	var art_h := minf(middle_w * 0.54, (height - 330.0) * 0.58)
	var art = Control.new(); art.name = "ShipArt"; art.custom_minimum_size.y = ui.px(art_h); v.add_child(art)
	picture(ship, Rect2(0, 0, middle_w, art_h), art)
	v.add_child(ui.gap(16))
	var hull = C.HULLS[ship["tpl"]]
	v.add_child(body("REFITS", 17, GS.TEXT_DIM, GS.medium()))
	for i in int(C.z0(hull.get("slots"))):
		var line = HBoxContainer.new(); line.add_theme_constant_override("separation", ui.px(16)); v.add_child(line)
		var filled = i < ship["mods"].size() and C.jt(ship["mods"][i])
		var t = T3.title_case(C.modName(ship["mods"][i])) if filled else "Empty Refit Slot"
		var slot = Button.new(); slot.text = t; style_link(slot); slot.alignment = HORIZONTAL_ALIGNMENT_LEFT; slot.size_flags_horizontal = SIZE_EXPAND_FILL
		for st in ["normal", "hover", "pressed", "disabled", "focus"]:
			var box := slot.get_theme_stylebox(st).duplicate() as StyleBox
			box.content_margin_left = ui.px(38)
			slot.add_theme_stylebox_override(st, box)
		var held_here = not state["held"].is_empty() and state["held"]["uid"] == ship["uid"] and state["held"]["slot"] == i
		if held_here:
			for st in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color", "font_disabled_color"]:
				slot.add_theme_color_override(st, GS.MAP_EMBER)
		slot.draw.connect(func(): slot.draw_rect(Rect2(Vector2(1, 4) * k, Vector2(24, 24) * k), GS.MAP_EMBER if held_here else GS.TEXT2, false, maxf(1, k)))
		slot.set_meta("slot", i); slot.set_meta("uid", ship["uid"]); slot.custom_minimum_size.y = ui.px(32)
		slot.tooltip_text = str(C.MODULES[ship["mods"][i]]["d"]) + "\nClick to move it to another ship, free." if filled else "Choose a refit from the hold."
		slot.pressed.connect(func():
			if filled: state["held"] = {"uid": ship["uid"], "slot": i}; state.erase("move_error"); refresh()
			else: mode("hold"))
		line.add_child(slot)
		if filled:
			var remove = Button.new(); remove.text = "Remove"; style_link(remove)
			remove.set_meta("remove_slot", i); remove.pressed.connect(func(): state["held"] = {}; C.act("unequip", ship["uid"] + ":" + str(i))); line.add_child(remove)
	if int(C.z0(hull.get("slots"))) == 0: v.add_child(body("This hull has no refit slots."))
	var hold_button = Button.new(); hold_button.text = "In the Hold  " + str(C.RUN["inventory"].size()); style_link(hold_button); hold_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	hold_button.pressed.connect(func(): mode("hold")); v.add_child(hold_button)

func body(t: String, fs := 18, col := GS.TEXT2, face: Font = null) -> Label:
	var l = Label.new(); l.text = t; l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_override("font", GS.sheet_body() if face == null else face); l.add_theme_font_size_override("font_size", ui.px(fs)); l.add_theme_color_override("font_color", col)
	l.mouse_filter = MOUSE_FILTER_IGNORE; ink.append(l); return l

func specification(ship: Dictionary) -> void:
	var sc = ScrollContainer.new(); sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; sc.set_anchors_preset(PRESET_FULL_RECT); detail.add_child(sc)
	sc.follow_focus = true
	# Issue 4054 A10: a right gutter keeps the scroll bar off the words, and bottom room lets the last line scroll fully
	# clear instead of stopping half cut at the edge.
	var gut = MarginContainer.new(); gut.name = "SpecGutter"; gut.size_flags_horizontal = SIZE_EXPAND_FILL; gut.mouse_filter = MOUSE_FILTER_IGNORE
	gut.add_theme_constant_override("margin_right", ui.px(SHEET_GUTTER)); gut.add_theme_constant_override("margin_bottom", ui.px(18)); sc.add_child(gut)
	var v = VBoxContainer.new(); v.add_theme_constant_override("separation", ui.px(10)); v.size_flags_horizontal = SIZE_EXPAND_FILL; gut.add_child(v)
	var hull = C.HULLS[ship["tpl"]]; var d = C.derive(ship); var cap = ship["cap"]
	v.add_child(body(str(ship["name"]).to_upper(), 32, GS.TEXT, GS.sheet_name()))
	v.add_child(body("Mk " + C.roman(ship["mk"]) + " · " + str(hull["n"]) + " · Command points: " + C.numstr(hull["cp"]), 17))
	var st = ui._story()
	if st != null and C.flagshipOf() != null and C.flagshipOf()["uid"] == ship["uid"]:
		var rename = Button.new(); rename.text = "Rename Flagship"; style_link(rename); rename.pressed.connect(func(): st.open_rename()); v.add_child(rename)
	if C.jt(ship.get("ripped")): v.add_child(body("Recovered hull, links ripped out.", 17))
	v.add_child(body(C.hull_text(ship["hp"]) + " / " + C.hull_text(d["maxHp"]), 30, GS.hull_tint(float(ship["hp"]), float(d["maxHp"]), GS.TEXT), GS.num_bold()))
	# issue 4054 A10: the large hull bar takes the same low-hull warning colour as the figures above it
	var hp = Control.new(); hp.name = "SpecHullMeter"; hp.custom_minimum_size.y = ui.px(10); v.add_child(hp)
	meter(hp, Rect2(0, 0, sheet_w - 14 - SHEET_GUTTER, 8), ship["hp"], d["maxHp"], GS.hull_tint(float(ship["hp"]), float(d["maxHp"]), GS.TEXT2))
	append_specs(v, C, ship, k, sheet_w - SHEET_GUTTER < 290.0)   # issue 4597 (P1-12): four columns need about 284
	var wing_honors: String = C.wingHonors(ship)
	if not wing_honors.is_empty():
		v.add_child(body("WING HONORS", 17, GS.TEXT_DIM, GS.medium()))
		v.add_child(body(wing_honors.trim_prefix("Wing honors: "), 17))
	v.add_child(body(str(cap["full_name"]).to_upper(), 28, GS.TEXT, GS.sheet_name()))
	var rank = int(cap["rank"]); var next = C.RANK_XP[rank + 1] if rank + 1 < C.RANK_XP.size() else null
	var xp = C.rankName(cap) + " · " + C.numstr(cap["xp"])
	if next != null:
		var promoted = cap.duplicate(); promoted["rank"] = rank + 1
		xp += " of " + C.numstr(next) + " to " + C.rankName(promoted)
	else: xp += " experience, highest rank"
	v.add_child(body(xp, 17))
	if next != null:
		var progress = Control.new(); progress.custom_minimum_size.y = ui.px(8); v.add_child(progress)
		var start = float(C.RANK_XP[rank]); meter(progress, Rect2(0, 0, sheet_w - 14 - SHEET_GUTTER, 5), float(cap["xp"]) - start, float(next) - start)
	if cap["perks"].is_empty(): v.add_child(body("No perks yet.", 17))
	for p in cap["perks"]:
		v.add_child(body(str(C.PERKS[p]["n"]) + ". " + str(C.PERKS[p]["d"]), 17))
	if C.jt(cap.get("pending")):
		var promote = Button.new(); promote.text = "Choose Promotion Perk"; style_link(promote)
		promote.pressed.connect(func(): C.act("promote", ship["uid"])); v.add_child(promote)
	_spec_bottom_fade(sc)


# Issue 4054 A10: a soft ink fade over the sheet's bottom edge while more lines sit below it, so a half line never reads
# as sliced off; it hides once the sheet is scrolled to the end or fits without a scroll bar.
func _spec_bottom_fade(sc: ScrollContainer) -> void:
	var fade := TextureRect.new()
	fade.name = "SpecBottomFade"
	fade.mouse_filter = MOUSE_FILTER_IGNORE
	var grad := GradientTexture2D.new()
	grad.fill_from = Vector2(0.5, 0.0)
	grad.fill_to = Vector2(0.5, 1.0)
	grad.width = 4
	grad.height = 32
	var g := Gradient.new()
	g.set_color(0, Color(GS.INK, 0.0))
	g.set_color(1, Color(GS.INK, 0.96))
	grad.gradient = g
	fade.texture = grad
	fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fade.stretch_mode = TextureRect.STRETCH_SCALE
	fade.anchor_left = 0.0
	fade.anchor_right = 1.0
	fade.anchor_top = 1.0
	fade.anchor_bottom = 1.0
	fade.offset_top = -ui.px(26)
	fade.offset_bottom = 0
	fade.offset_right = -ui.px(SHEET_GUTTER)
	detail.add_child(fade)
	var vbar := sc.get_v_scroll_bar()
	var fade_ref := weakref(fade)
	var vbar_ref := weakref(vbar)
	var sync_fade := func(_val = 0.0) -> void:
		var f_live = fade_ref.get_ref()
		var v_live = vbar_ref.get_ref()
		if f_live == null or v_live == null or not is_instance_valid(f_live) or not is_instance_valid(v_live):
			return
		var bar := v_live as ScrollBar
		(f_live as Control).visible = bar.visible and bar.value + bar.page < bar.max_value - 2.0
	vbar.value_changed.connect(sync_fade)
	vbar.changed.connect(sync_fade)
	sync_fade.call_deferred()
# Issue 1449: the one full specification, shared by this sheet and the shipyard's "Full specs" drawer (shop, captured and
# regrown hulls). Each line is {"t": text, "k": shield | stat | ability | ability_d | weapon | gun}; callers pick the type.
# A stat or gun line also has "cells", its facts one by one for the columns.
# Weapon names take a full line. Matching stretch ratios keep the four readouts
# aligned even when the inspector scrollbar appears or a name wraps.
static func append_specs(parent: VBoxContainer, campaign, ship: Dictionary, scale: float, narrow := false) -> void:
	var has_header := false
	for line in spec_lines(campaign, ship):
		var role := str(line["k"])
		if role == "weapon":
			if not has_header and not narrow:
				_weapon_row(parent, ["arc", "damage", "range", "reload"], scale, true)
				has_header = true
			parent.add_child(Kit.role_label(line.t, "Full specs", role, scale, GS.TEXT, GS.medium()))
		elif role == "gun":
			if narrow:
				# Stock and prize disclosures have room for two columns per line.
				_weapon_row(parent, [line.cells[0], line.cells[1] + " damage"], scale, false, line.summary)
				_weapon_row(parent, [line.t, "reload " + line.cells[3]], scale, false, line.summary)
			else:
				_weapon_row(parent, line.cells, scale, false, line.summary)
		elif line.has("cells"):
			_stat_row(parent, line.cells, scale)
		else:
			var tint: Color = {"shield": GS.GLACIER, "captain": GS.VERD, "ability": GS.TEXT}.get(role, GS.TEXT2)
			Kit.append_text(parent, line.t, "Full specs", role, scale, tint)

# Two short facts side by side in equal columns, so the facts of each row line up down the sheet (issue 4346).
static func _stat_row(parent: VBoxContainer, facts: Array, scale: float) -> void:
	var row := HBoxContainer.new()
	row.set_meta("stat_row", true)
	row.add_theme_constant_override("separation", Kit.px(12, scale))
	parent.add_child(row)
	for fact in facts:
		var cell := Kit.role_label(str(fact), "Full specs", "stat", scale, GS.TEXT2)
		cell.size_flags_horizontal = SIZE_EXPAND_FILL
		row.add_child(cell)

static func _weapon_row(parent: VBoxContainer, values: Array, scale: float, header: bool, tip := "") -> void:
	var row := HBoxContainer.new()
	row.set_meta("weapon_row", true)
	row.add_theme_constant_override("separation", Kit.px(4, scale))
	parent.add_child(row)
	var font_px := Kit.px(17, scale)
	for i in values.size():
		var face := GS.medium() if header or i == 0 or values.size() == 2 else GS.num()
		var cell := Kit.label(str(values[i]), 17, scale, GS.TEXT_DIM if header else GS.TEXT2, face, false)
		cell.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cell.size_flags_horizontal = SIZE_EXPAND_FILL
		# Issue 4054 A10 + 4383 R4: reserve every 4-column header's measured width at `scale` so "Starboard flank",
		# "damage", "range", and "reload" stay whole on one line without mid-word wrapping and stay aligned down the table.
		cell.size_flags_stretch_ratio = [34, 24, 20, 22][i]
		if values.size() == 4:
			cell.custom_minimum_size.x = ceilf(GS.medium().get_string_size(WEAPON_COL_MINS[i], HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x) + 2.0
		if not header:
			cell.tooltip_text = tip
			cell.mouse_filter = MOUSE_FILTER_PASS
		if i > 0: cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(cell)

static func spec_lines(c, ship: Dictionary) -> Array:
	var hull = c.HULLS[ship["tpl"]]; var d = c.derive(ship); var out = []
	if ship["uid"] == "" and not ship["cap"].get("full_name", "").is_empty():   # a preview with a recovered captain: say whose perks the numbers include
		out.append({"k": "captain", "t": "Comes with " + c.rankName(ship["cap"]) + " " + str(ship["cap"]["full_name"]) + ", recovered from the reserve. The numbers include their perks."})
		for p in ship["cap"]["perks"]:
			out.append({"k": "refit", "t": str(c.PERKS[p]["n"])})
			out.append({"k": "refit_d", "t": str(c.PERKS[p]["d"])})
	if float(c.z0(d.get("shMax"))) > 0.0:
		out.append({"k": "shield", "t": "Shields " + c.numstr(d["shMax"]) + "  +" + c.numstr(d["regen"]) + "/turn"})
	for facts in [["Armor " + c.pct(d["armor"]), "Speed " + c.numstr(d["speed"])], ["Turns " + c.numstr(d["turns"]), "Evasion " + c.numstr(d["ev"])]]:
		out.append({"k": "stat", "cells": facts, "t": ", ".join(PackedStringArray(facts))})
	var ability = c.ABILITIES.get(hull.get("ab"), {})
	if not ability.is_empty():
		out.append({"k": "ability", "t": str(ability["n"])}); out.append({"k": "ability_d", "t": str(ability["d"])})
	for w in d["weapons"]:
		out.append({"k": "weapon", "t": str(w["n"])})
		var arc = "Turret" if w["arc"] == "T" else str(c.ARC_NAME.get(w["arc"], w["arc"]))
		var per_shot := snappedf(float(w.dmg) * SYTheme.weapon_dmg_mult(d, w), 0.1)
		var damage := "%s × %s" % [c.numstr(w.shots), c.numstr(per_shot)]
		var cells := [arc, damage, c.numstr(w.r), c.numstr(w.get("cd", 0))]
		out.append({"k": "gun", "cells": cells, "t": "range " + cells[2],
			"summary": "%s · %s damage · range %s · reload %s" % cells})
	return out
# A hull as it would arrive (Mk I, no refits), for spec_lines only: never added to the run. Its captain is the one newShip
# would really install: the nth recovered captain in the reserve when newShip would take one (same test as newShip: no
# battle running, a reserve to draw from), else a fresh lieutenant. The reserve is read, never popped (issue 1449, Artoo).
static func preview_ship(c, tpl: String, ripped := false, nth := 0) -> Dictionary:
	return c.incoming_ship(tpl, ripped, nth)

func chooser(title: String) -> VBoxContainer:
	head(title, Rect2(0, 0, middle_w, 60), 32, workspace)
	link("Back", Rect2(0, 66, middle_w, 36), func(): mode(""), workspace, "Back (Esc)")
	var sc := ScrollContainer.new()
	sc.name = "ChooserScroll"
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var sc_h := maxf(0.0, workspace.size.y / maxf(k, 0.001) - 130.0)
	at(sc, Rect2(0, 120, middle_w, sc_h), workspace)
	var v = VBoxContainer.new(); v.add_theme_constant_override("separation", ui.px(16)); v.size_flags_horizontal = SIZE_EXPAND_FILL; sc.add_child(v)
	return v

func hold(ship: Dictionary) -> void:
	var v = chooser("In the hold")
	v.add_child(body("Fit to " + str(ship["name"]), 20, GS.TEXT))
	if C.RUN["inventory"].is_empty(): v.add_child(body("No refits in the hold."))
	for i in C.RUN["inventory"].size():
		var m = C.RUN["inventory"][i]
		v.add_child(body(T3.title_case(C.modName(m)), 20, GS.TEXT, GS.sheet_medium())); v.add_child(body(C.MODULES[m]["d"]))
		var b = Button.new(); b.text = "Fit Refit" if C.canFitModule(ship, m) else Dialog.refit_names(C, C.fitBlock(ship, m))
		b.disabled = not C.canFitModule(ship, m); style_link(b); b.alignment = HORIZONTAL_ALIGNMENT_LEFT; b.set_meta("inventory_index", i)
		b.pressed.connect(func(): state["mode"] = ""; C.act("equip", str(i) + ":" + ship["uid"])); v.add_child(b)

func doctrine() -> void:
	var v = chooser("Faction action"); var fa = View.faction_action(C)
	if fa.is_empty(): v.add_child(body("No faction action available.")); return
	v.add_child(body(str(fa["n"]).to_upper(), 32, GS.TEXT, GS.sheet_name())); v.add_child(body(fa["d"]))
	var asked := str(state.get("spend_graft", ""))
	if asked != "" and asked == _graft_spent(): _confirm_graft(v, asked); return
	state.erase("spend_graft")   # the hold changed under the question
	v.add_child(body(fa["cost"], 18, GS.TEXT))
	if fa["armed"]: v.add_child(body("Armed for the next battle."))
	var b = Button.new(); b.text = "Used This Sector" if fa["used"] else "Use Faction Action"
	b.disabled = not C.verbCanUse(); style_link(b); b.alignment = HORIZONTAL_ALIGNMENT_LEFT; b.set_meta("faction_action", true)
	var graft := _graft_spent()
	if graft != "": b.pressed.connect(func(): state["spend_graft"] = graft; refresh())
	else: b.pressed.connect(func(): state["mode"] = ""; C.act("factionVerb", ""))
	v.add_child(b)

# Recheck the price when confirming in case the cheapest graft changed.
func _graft_spent() -> String:
	var V = C.verbFor()
	if V == null or not C.verbCanUse() or C.verbFree(V) or not (V.get("cost") is Dictionary) or not C.jt(V["cost"].get("mod")): return ""
	var idx: int = C.gorgeGraftIndex(C.RUN["inventory"])
	return "" if idx < 0 else str(C.RUN["inventory"][idx])

# Issue 4546: a graft is gone for good, so the page names it and asks first, with the safe answer in front.
func _confirm_graft(v: VBoxContainer, graft: String) -> void:
	var graft_name: String = T3.title_case(C.modName(graft))
	v.add_child(body("Consume %s from the hold?" % graft_name, 20, GS.TEXT, GS.sheet_medium()))
	v.add_child(body(C.MODULES[graft]["d"]))
	var keep := Button.new(); keep.text = "Keep It"; keep.name = "KeepGraft"; keep.set_meta("keep_graft", true)
	keep.pressed.connect(func(): mode("doctrine"))
	var spend := Button.new(); spend.text = "Consume " + graft_name; spend.name = "SpendGraft"; spend.set_meta("spend_graft", graft)
	spend.pressed.connect(func():
		if _graft_spent() != graft: mode("doctrine"); return   # never a graft other than the one named
		state["mode"] = ""; state.erase("spend_graft"); C.act("factionVerb", ""))
	for b: Button in [keep, spend]:
		style_link(b); b.alignment = HORIZONTAL_ALIGNMENT_LEFT; b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; v.add_child(b)
	# A redraw builds the page before it is on screen. There campaign_ui gives the keyboard back to the button by its name.
	if keep.is_inside_tree(): keep.grab_focus()

func done() -> void:
	state["held"] = {}; state["mode"] = ""; state.erase("spend_graft"); C.act("backShipyard" if back == "shipyard" else "backMap", "")

func handle_key(e: InputEventKey) -> bool:
	if e.keycode == KEY_C: mode("doctrine"); return true
	if e.keycode == KEY_H: mode("hold"); return true
	if e.keycode == KEY_ESCAPE:
		if state.has("spend_graft"): mode("doctrine")   # back out of the question, not of the page
		elif state["mode"] != "" or not state["held"].is_empty(): mode("")
		else: done()
		return true
	if KeyBindings.is_menu_confirm(e.keycode):
		if RewardPick.enter_is_spoken_for(get_viewport()): return false   # Enter and Space press the highlighted button (9.3a)
		if state.has("spend_graft"):   # an open question is answered, never walked out of
			var keep := workspace.find_child("KeepGraft", true, false) as Button
			if keep != null: keep.grab_focus()
			return true
		done(); return true
	return false
