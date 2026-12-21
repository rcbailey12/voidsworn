extends RefCounted
## Recovered Refits: the "mod" reward dialog's fleet strip and refit offers. Moved out of campaign_ui.gd unchanged
## (issue 4259). Every node goes straight onto the host's dialog column. The offers write the host's _modal_acts, never a
## local copy, so the dialog keys and the parity check read one list. _refit_fit_choices stays on the host.

const FleetCardStrip := preload("res://ui/campaign/fleet_card_strip.gd")
const RefitOfferCard := preload("res://ui/campaign/refit_offer_card.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const BONE := GS.TEXT
const BONE2 := GS.TEXT2
const BONE3 := GS.TEXT3


static func build(ui, v: VBoxContainer, md: Dictionary) -> void:
	var C = ui.C
	var fleet: Array = C.RUN["fleet"]
	var strip := FleetCardStrip.new()
	# Use the shared silhouette fallback even when ship models are installed over the battle.
	strip.setup(C, ui.k, null, func(_ship): return {})
	v.add_child(strip)
	var offers: VBoxContainer = ui.vbox(10)
	v.add_child(offers)
	var pick := func(ship: Dictionary):
		if not is_same(C.modal_d, md) or not strip.is_inside_tree(): return
		var focus: Control = ui.get_viewport().gui_get_focus_owner()
		var restore := focus != null and strip.is_ancestor_of(focus)
		ui._reward_target = str(ship["uid"])
		strip.show_fleet(fleet, ui._reward_target, str(C.RUN.get("flagUid", "")))
		strip.reveal(ui._reward_target)
		if restore: strip.card_for(ui._reward_target).grab_focus()
		reward_offers(ui, offers, md, ship, strip)
	strip.ship_picked.connect(pick)
	if fleet.is_empty():
		reward_offers(ui, offers, md, {}, strip)
		return
	var target = C._ship(ui._reward_target)
	if target == null:
		target = fleet[0]
		for ship in fleet:
			if md["data"]["opts"].any(func(m): return C.canFitModule(ship, m)):
				target = ship
				break
	pick.call(target)


# Keep the original stow shortcuts. Only the picked ship's fits need numbers,
# so the last ship in a long fleet has exactly the same keys as the first.
static func reward_offers(ui, offers: VBoxContainer, md: Dictionary, ship: Dictionary, strip: FleetCardStrip) -> void:
	var C = ui.C
	for old in offers.get_children():
		offers.remove_child(old)
		old.queue_free()
	ui._modal_acts = md["acts"].duplicate()
	for module in md["data"]["opts"]:
		if offers.get_child_count(): offers.add_child(ui._modal_rule())
		var orders: HFlowContainer = ui.flow(8)
		if ship.is_empty():
			offers.add_child(ui.lbl(C.modName(module), 20, BONE, ui.font_semi))
			offers.add_child(ui.lbl(C.MODULES[module]["d"], 17, BONE2))
			offers.add_child(orders)
		else:
			# A reward has no hold or market slot. Fit a detached ship with the
			# campaign operation. RefitOfferCard reads PreviewOp.fit_changes.
			var projected := ship.duplicate(true)
			var plan := {}
			if C._fit_module(projected, module):
				plan = {"entries": [{"before": ship, "after": projected}]}
				var arg := str(module) + ":" + str(ship["uid"])
				C.A(ui._modal_acts, "fitRewardRefit", arg)
				orders.add_child(ui.abtn("Fit onto " + str(ship["name"]), "fitRewardRefit", arg, false, true, ui._modal_acts))
			var card := RefitOfferCard.new()
			card.setup_refit(C, ui.k, module, ship, plan, strip.sy_theme, {})
			if plan.is_empty(): card.add_words(C.fitBlock(ship, module), BONE3)
			card.foot.add_child(orders)
			offers.add_child(card)
		var stow: Control = ui.choice("Keep in hold", "", "takeMod", module, ui._modal_acts)
		stow.custom_minimum_size.x = ui.px(240)
		orders.add_child(stow)
