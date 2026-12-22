extends RefCounted
## Recovered Refits: the "mod" reward dialog (moved out of campaign_ui.gd by issue 4259). Issue 4269 (Playtest 7 note 010):
## the ship you pick sits in the fleet strip once, and each refit is one row under it: what it does on the left, Fit and
## Keep in two columns on the right. The offers write the host's _modal_acts in the order the screen shows them, so the
## number keys run 1 to N down the rows; the dialog keys and the parity check read that one list.

const FleetCardStrip := preload("res://ui/campaign/fleet_card_strip.gd")
const RefitOfferCard := preload("res://ui/campaign/refit_offer_card.gd")
const Dialog := preload("res://ui/campaign/t3_dialog.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS = preload("res://ui/theme/glass_shell.gd")

const FIT_W := 300.0    # design px: the two order columns, the same on every row
const KEEP_W := 190.0
const COUNT := ["", "one", "two", "three", "four"]


static func build(ui, v: VBoxContainer, md: Dictionary, _width: float) -> void:
	var C = ui.C
	var fleet: Array = C.RUN["fleet"]
	_head(ui, v, md["data"]["opts"].size())
	var top := Dialog.column(6, ui.k)
	top.set_meta("keep", true)
	v.add_child(top)
	var strip := FleetCardStrip.new()
	# Use the shared silhouette fallback even when ship models are installed over the battle.
	strip.setup(C, ui.k, null, func(_ship): return {})
	top.add_child(strip)
	top.add_child(strip.summary)
	var offers := Dialog.column(10, ui.k)
	offers.name = "RefitOffers"
	offers.set_meta("keep", true)
	v.add_child(offers)
	var pick := func(ship: Dictionary):
		if not is_same(C.modal_d, md) or not strip.is_inside_tree(): return
		var focus: Control = ui.get_viewport().gui_get_focus_owner()
		var restore := focus != null and strip.is_ancestor_of(focus)
		ui._reward_target = str(ship["uid"])
		strip.show_fleet(fleet, ui._reward_target, str(C.RUN.get("flagUid", "")))
		strip.reveal(ui._reward_target)
		if restore: strip.card_for(ui._reward_target).grab_focus()
		reward_offers(ui, offers, md, ship)
	strip.ship_picked.connect(pick)
	if fleet.is_empty():
		reward_offers(ui, offers, md, {})
		return
	var target = C._ship(ui._reward_target)
	if target == null:
		target = fleet[0]
		for ship in fleet:
			if md["data"]["opts"].any(func(m): return C.canFitModule(ship, m)):
				target = ship
				break
	pick.call(target)


static func _head(ui, v: VBoxContainer, offered: int) -> void:
	var k: float = ui.k
	var head := Dialog.column(2, k)
	head.set_meta("keep", true)
	var kicker := "BATTLE REWARD" + (" · CHOOSE 1 OF %d" % offered if offered > 1 else "")
	head.add_child(Kit.role_label(kicker, "Modals", "kicker", k, T3.colour(&"act"), GS.sheet_medium(), "hint"))
	head.add_child(Kit.role_label("RECOVERED REFITS", "Modals", "title", k, UiF2.TEXT_BRIGHT, ui.font_goth, "display"))
	var rest := ""
	if offered == 2:
		rest = " You leave the other one behind."
	elif offered > 2:
		rest = " You leave the other %s behind." % (COUNT[offered - 1] if offered - 1 < COUNT.size() else str(offered - 1))
	head.add_child(Kit.role_label("Fit one onto the selected ship or keep it in the hold." + rest, "Modals", "body", k, T3.colour(&"text_quiet")))
	v.add_child(head)


# One row per refit for the picked ship. A refit that cannot go on it says why where its Fit order would be, and its keys
# close up: the numbers never skip.
static func reward_offers(ui, offers: VBoxContainer, md: Dictionary, ship: Dictionary) -> void:
	var C = ui.C
	var k: float = ui.k
	for old in offers.get_children():
		offers.remove_child(old)
		old.queue_free()
	var plans := {}
	var acts := []
	var rest: Array = md["acts"].duplicate()
	for module in md["data"]["opts"]:
		# A reward has no hold or market slot. Fit a detached ship with the
		# campaign operation. RefitOfferCard reads PreviewOp.fit_changes.
		var projected := ship.duplicate(true)
		if not ship.is_empty() and C._fit_module(projected, module):
			plans[module] = {"entries": [{"before": ship, "after": projected}]}
			C.A(acts, "fitRewardRefit", str(module) + ":" + str(ship["uid"]))
		for act in rest.filter(func(a): return a[0] == "takeMod" and str(a[1]) == str(module)):
			acts.append(act)
			rest.erase(act)
	acts.append_array(rest)
	ui._modal_acts = acts
	for module in md["data"]["opts"]:
		offers.add_child(T3.tick_divider(k, T3.IDENTITY, true))
		var card := RefitOfferCard.new()
		card.setup_reward(C, k, module, ship, plans.get(module, {}))
		var orders := HBoxContainer.new()
		orders.add_theme_constant_override("separation", T3.px(12, k))
		card.foot.add_child(orders)
		if plans.has(module):
			var fit: Button = Dialog.order(ui.abtn("Fit onto " + str(ship["name"]), "fitRewardRefit", str(module) + ":" + str(ship["uid"]), false, true, acts), k, true)
			fit.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			fit.custom_minimum_size.x = T3.px(FIT_W, k)
			_grow(fit, k)
			orders.add_child(fit)
		else:
			var why := Kit.label("" if ship.is_empty() else C.fitBlock(ship, module), 17, k, T3.colour(&"text_dim"), null, true, FIT_W)
			why.custom_minimum_size.x = T3.px(FIT_W, k)
			why.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			why.set_meta("fit_block", true)
			orders.add_child(why)
		var stow: Button = Dialog.order(ui.abtn("Keep in hold", "takeMod", module, false, true, acts), k)
		if stow != null:
			stow.custom_minimum_size.x = T3.px(KEEP_W, k)
			stow.size_flags_vertical = Control.SIZE_FILL
			orders.add_child(stow)
		offers.add_child(card)


# A long ship name wraps inside the Fit order, clear of its number key.
static func _grow(b: Button, k: float) -> void:
	var cap := b.get_node_or_null("keycap") as Label
	var face := b.get_theme_font("font")
	var font_px := b.get_theme_font_size("font_size")
	var box := b.get_theme_stylebox("normal")
	var key_w := cap.get_combined_minimum_size().x + T3.px(14, k) if cap != null else 0.0
	var room := b.custom_minimum_size.x - box.get_margin(SIDE_LEFT) - box.get_margin(SIDE_RIGHT) - key_w
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var own := b.get_theme_stylebox(st).duplicate() as StyleBox
		own.content_margin_right = own.get_margin(SIDE_RIGHT) + key_w
		b.add_theme_stylebox_override(st, own)
	var tall := face.get_multiline_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, room, font_px).y
	b.custom_minimum_size.y = maxf(T3.px(44, k), tall + box.get_margin(SIDE_TOP) + box.get_margin(SIDE_BOTTOM))
