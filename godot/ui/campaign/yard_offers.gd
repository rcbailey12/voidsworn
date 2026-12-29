extends VBoxContainer
## A pick is local to this yard. Only an order below the grid can spend or fit.
const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const Deck := preload("res://ui/battle/deck_parts.gd")
const RewardFace := preload("res://ui/campaign/reward_face.gd")
const RewardCard := preload("res://ui/campaign/reward_card.gd")

var yard
var C
var k: float
var hexes: Array[Button] = []
var scroll: ScrollContainer
var grid := GridContainer.new()
var detail := VBoxContainer.new()
var stripes := TextureRect.new()
var picked: Button
var restoring_focus := false
var _row_height: float

func setup(host) -> void:
	name = "YardOffers"
	yard = host
	C = yard.C
	k = yard.k
	_hull_mask(yard.diagram)
	add_theme_constant_override("separation", Kit.px(5, k))
	add_child(yard._section("Grafts" if C._is_chorus() else "Offers"))
	scroll = yard._scroll()
	scroll.size_flags_vertical = SIZE_FILL
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", Kit.px(8, k))
	grid.add_theme_constant_override("v_separation", Kit.px(6, k))
	grid.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(grid)
	add_child(scroll)
	add_child(detail)
	for i in yard.stock.mods.size():
		_refit(yard.stock.mods[i], i, false)
	for i in C.RUN.inventory.size():
		_refit(C.RUN.inventory[i], i, true)
	for o: Dictionary in C.lateShopOffers():
		var cp: bool = o.kind == "cp"
		var face := {"icon": "command", "hover": "+1 command point for the rest of the run."} if cp else RewardCard.relic(C, o.r)
		_hex(face, "Command expansion" if cp else C.relicName(o.r), o.cost, o.done or C.jt(o.get("full")), o)
	if hexes.is_empty():
		if yard.state.erase("offer_focus"): yard._fleet_scroll.card_for(yard.selected.uid).grab_focus.call_deferred()
		return
	_row_height = Kit.px(88, k) + Kit.px(1, k) + Kit.px(T3.PILL_HEIGHT, k)
	scroll.custom_minimum_size.y = _row_height
	scroll.get_v_scroll_bar().custom_step = _row_height + grid.get_theme_constant("v_separation")
	if yard.state.has("offer_scroll"):
		scroll.set_deferred("scroll_vertical", yard.state.offer_scroll)
		if C.modal_d == null: yard.state.erase("offer_scroll")
	if yard.state.has("offer_focus") and C.modal_d == null:
		var at := mini(yard.state.offer_focus, hexes.size() - 1)
		yard.state.erase("offer_focus")
		if C.jt(C.page.get("confirmLateCp")): yard._offer_pick = at
		_focus_after_redraw.call_deferred(at)
	if yard._offer_pick >= 0 and yard._offer_pick < hexes.size():
		_pick(hexes[yard._offer_pick])

# Show complete extra rows in the idle plan. A pick needs the space for its figures and orders.
func fit_rows() -> void:
	if not is_inside_tree(): return
	await get_tree().process_frame
	if not is_visible_in_tree() or picked: return
	var step := scroll.get_v_scroll_bar().custom_step
	var height := _row_height
	var outer: ScrollContainer = yard._insp_outer_scroll
	if get_parent() == yard._plan_stack and is_instance_valid(outer):
		var room := outer.get_global_rect().end.y - scroll.global_position.y - outer.scroll_vertical - Kit.px(5, k)
		while height + step <= room and height + step <= grid.get_combined_minimum_size().y:
			height += step
	scroll.custom_minimum_size.y = height

func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey: return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo or ke.get_modifiers_mask() != 0: return
	if not is_visible_in_tree() or C.modal_d != null or yard.ModalFocus.covered(yard.ui): return
	var code: int = int(ke.keycode) if ke.keycode != KEY_NONE else int(ke.physical_keycode)
	var i: int = code - KEY_1
	if i < 0 or i >= 9: i = code - KEY_KP_1
	if i >= 0 and i < mini(9, hexes.size()) and not hexes[i].disabled:
		hexes[i].grab_focus()
		_pick(hexes[i])
		get_viewport().set_input_as_handled()

func _focus_after_redraw(at: int) -> void:
	if not is_inside_tree(): return
	await get_tree().process_frame
	if is_visible_in_tree() and C.modal_d == null and not get_viewport().gui_get_focus_owner():
		if picked and C.jt(C.page.get("confirmLateCp")):
			for order: Button in detail.find_children("*", "Button", true, false):
				if order.get_meta("press_act", "") == "lateBuy":
					order.grab_focus()
					return
		for i in hexes.size():
			var b := hexes[(at + i) % hexes.size()]
			if not b.disabled:
				# A purchase moves the cursor, but only a new input should project another offer.
				restoring_focus = true
				b.grab_focus()
				restoring_focus = false
				yard._go_to(b.get_parent(), scroll)
				return
		yard._fleet_scroll.card_for(yard.selected.uid).grab_focus()

func _refit(id: String, slot: int, held: bool) -> void:
	var quote: Dictionary = {} if held else yard._order_plan("buyMod", "", slot)
	var face := RewardFace.of(C, "refit", id)
	var title := T3.title_case(C.modName(id))
	var b := _hex(face, title, quote.get("price", 0), quote.get("sold", false), {"slot": slot, "mod": id, "held": held})
	if not b.disabled:
		yard._wire_preview(b, "refit" if held else "buyFitMod", yard.selected.uid, slot, title, b.get_parent())

func _hex(face: Dictionary, title: String, cost: float, sold: bool, data: Dictionary) -> Button:
	var cell: VBoxContainer = yard._column(1)
	grid.add_child(cell)
	var b := Button.new()
	b.name = "Offer%d" % hexes.size()
	b.custom_minimum_size = Vector2.ONE * Kit.px(88, k)
	b.size_flags_horizontal = SIZE_SHRINK_CENTER
	b.disabled = sold
	b.tooltip_text = title + "\n" + RewardCard.tip_lines(face.hover)
	b.set_meta("offer_hex", data.merged({"title": title, "face": face}))
	for style in ["normal", "hover", "pressed", "disabled", "focus"]:
		b.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	b.draw.connect(func():
		var look := &"off" if sold else (&"on" if b == picked or b.is_hovered() or b.has_focus() else &"rest")
		Deck.order_hex(b, b.size * 0.5, b.size.y * 0.5, face.icon, look, k)
		if b == picked or b.has_focus(): T3.draw_brackets(b, Rect2(Vector2.ZERO, b.size), T3.colour(&"text"), k, 10.0))
	Kit.wire_sound(b, "quiet")
	b.pressed.connect(_pick.bind(b))
	cell.add_child(b)
	hexes.append(b)
	var caption: Control
	if sold or data.get("held", false):
		caption = yard._line("Limit" if data.get("full", false) else ("Sold" if sold else "Hold"), T3.colour(&"text_dim" if sold else &"text"))
		caption.custom_minimum_size.y = Kit.px(T3.PILL_HEIGHT, k)
		caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	else:
		var tip := "This costs %s %s. You have %s." % [C.numstr(cost), "biomass" if C._is_chorus() else "credits", C.numstr(C.RUN[C.hullKey()])]
		caption = T3.icon_chip("bio_cost" if C._is_chorus() else "credit_cost", C.numstr(cost), "", &"money", k, tip)
	caption.size_flags_horizontal = SIZE_SHRINK_CENTER
	cell.add_child(caption)
	return b

func show_hold(slot: int) -> void:
	var b := hexes[yard.stock.mods.size() + slot]
	b.grab_focus()
	_pick(b)

func preview_pick() -> void:
	if picked != null and picked.has_meta("yard_preview_args"):
		yard._preview.callv(picked.get_meta("yard_preview_args"))

func _pick(b: Button) -> void:
	var index := hexes.find(b)
	if yard._offer_pick != index: C.page.erase("confirmLateCp")
	if picked: picked.queue_redraw()
	scroll.custom_minimum_size.y = _row_height
	picked = b
	b.queue_redraw()
	yard._offer_pick = index
	yard._clear(detail)
	yard._clear_preview(yard._preview_key)
	var data: Dictionary = b.get_meta("offer_hex", {})
	detail.add_child(yard._tipped(yard._word(data.title, T3.colour(&"text"), 20, Kit.medium_font()), b.tooltip_text))
	if not b.disabled:
		if data.has("kind"): _late(data)
		else:
			_fit(data)
			preview_pick()
		for order: Button in detail.find_children("*", "Button", true, false):
			order.add_theme_color_override("font_disabled_color", T3.colour(&"text_dim"))
			# Folding the grid can put an order under the second click on a hex.
			order.gui_input.connect(func(event: InputEvent):
				if event is InputEventMouseButton and event.double_click: order.accept_event())
	_reveal.call_deferred(b)

func _reveal(b: Button) -> void:
	if not is_inside_tree(): return
	await get_tree().process_frame
	if b != picked or not is_visible_in_tree(): return
	yard._go_to(b.get_parent(), scroll)
	var outer: ScrollContainer = yard._narrow_scroll if yard._compact else yard._insp_outer_scroll
	if is_instance_valid(outer): outer.ensure_control_visible(detail)

func _fit(data: Dictionary) -> void:
	var uid: String = yard.selected.uid
	var plan: Dictionary = yard._order_plan("refit" if data.held else "buyFitMod", uid, data.slot)
	var rows: Array = plan.rows.filter(func(r): return not is_zero_approx(r.delta) and r.stat_key != "refit_count")
	rows.sort_custom(func(a, b): return absf(a.delta) > absf(b.delta))
	var shown := {}
	for row: Dictionary in rows:
		# Full hull and capacity can move together. Identical gun mounts can also share one line.
		var label: String = "hull" if row.stat_key in ["hull", "max_hull"] else yard._stat_name(row, plan)
		var key := [label, row.old, row.new, row.is_better]
		if shown.has(key): continue
		shown[key] = true
		_change(row, plan)
		if shown.size() == 3: break
	if rows.is_empty() and plan.reason.is_empty(): _effect(data.face)
	if not data.held: _cost(plan.price, plan.purse)
	var b: Button = yard._campaign_button("Equip", "equip" if data.held else "buyFitMod", "%d:%s" % [data.slot, uid], data.mod)
	if data.held: b.disabled = not plan.reason.is_empty()
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.focus_entered.connect(preview_pick)
	yard._with_reason(detail, T3.go(b, k), plan.reason)
	if not data.held:
		var store: Button = yard._campaign_button("To hold", "buyMod", data.slot, data.mod)
		store.text = "Store graft" if C._is_chorus() else "To hold"
		store.tooltip_text = store.text
		yard._with_reason(detail, store, yard._order_plan("buyMod", "", data.slot).reason)

func _change(r: Dictionary, plan: Dictionary) -> void:
	var row: HBoxContainer = yard._row(6)
	var key: String = r.stat_key
	var caption: String = yard._stat_name(r, plan).replace(" " + String.chr(183), "")
	var label: Label = yard._word(caption, T3.colour(&"text_quiet"))
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(label)
	var high := maxf(absf(r.old), absf(r.new))
	var gauge := T3.smooth_gauge(k, minf(absf(r.old), absf(r.new)) / high, 1.0)
	gauge.size_flags_horizontal = SIZE_EXPAND_FILL
	gauge.size_flags_vertical = SIZE_SHRINK_CENTER
	row.add_child(gauge)
	row.add_child(yard._line(yard._fmt(key, r.new), T3.colour(&"text"), Kit.mono_font()))
	row.add_child(T3.stat_pill(("+" if r.delta > 0 else "") + yard._fmt(key, r.delta), "", &"good" if r.is_better else &"bad", "", k))
	detail.add_child(row)

func _cost(price: float, purse: String) -> void:
	var row: HBoxContainer = yard._row(6)
	row.name = "OfferCost"
	var label: Label = yard._line("Biomass" if purse == "bio" else "Credits", T3.colour(&"money"))
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(label)
	row.add_child(yard._line(C.numstr(C.RUN.get(purse, 0) - price), T3.colour(&"text"), Kit.mono_font()))
	row.add_child(T3.stat_pill("-" + C.numstr(price), "", &"bad", "", k))
	detail.add_child(row)

func _effect(face: Dictionary) -> void:
	detail.add_child(yard._word(RewardCard.line(face), T3.colour(&"text_quiet")))

func _late(o: Dictionary) -> void:
	var cp: bool = o.kind == "cp"
	var confirm: bool = cp and C.jt(C.page.get("confirmLateCp")) and not o.warning.is_empty()
	var effect: Control
	if cp: effect = yard._warn_word(o.warning) if confirm else yard._word(o.face.hover, T3.colour(&"text"))
	else: effect = yard._tipped(yard._word(RewardCard.line(o.face), T3.colour(&"text_quiet")), RewardCard.tip_lines(o.face.hover))
	detail.add_child(effect)
	_cost(o.cost, C.hullKey())
	var verb := ("Grow anyway for " if C._is_chorus() else "Buy anyway for ") if confirm else ("Grow for " if C._is_chorus() else "Buy for ")
	var b: Button = yard._campaign_button(verb + yard._price({"cost": o.cost, "currency": C.hullKey()}), "lateBuy", o.id)
	if not cp: RewardCard.for_keys(b, o.face.hover, k, effect)
	yard._with_reason(detail, T3.go(b, k), "" if o.ok else "Not enough funds.")

# Share the diagram's current texture, including its asynchronous replacement. Its alpha masks the entire hull.
func _hull_mask(diagram) -> void:
	stripes.mouse_filter = MOUSE_FILTER_IGNORE
	stripes.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	stripes.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	stripes.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
	var hatch := Control.new()
	hatch.mouse_filter = MOUSE_FILTER_IGNORE
	stripes.add_child(hatch)
	hatch.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	hatch.draw.connect(func(): T3.draw_hatch(hatch, Rect2(Vector2.ZERO, hatch.size), Color(T3.colour(&"good"), 0.7), k, 13.0, 2.5))
	stripes.hide()
	diagram.add_child(stripes)
	diagram.draw.connect(func():
		var lay: Dictionary = diagram._compute_layout()
		stripes.texture = diagram._ship_tex
		stripes.size = diagram._compute_ship_box(lay.px_per_hex, lay.max_radius)
		stripes.position = lay.center - stripes.size * 0.5)
