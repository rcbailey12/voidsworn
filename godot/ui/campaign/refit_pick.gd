extends VBoxContainer
## Issue 4299: pick a refit, pick the ship, then one Fit or Keep pair. The refit cards take the digits 1 to N, the fleet
## strip takes the ship (its cards show the open slots), and the footer names what Enter does: Fit on <Ship> when the ship
## can take it, Send to Hold when she cannot, with the reason beside it. It replaces a Fit and a Keep button on every row.
## Selecting is a preview: the run changes only on the footer's button or Enter. Used for a battle's recovered refits and
## for a refit bought at the yard (one refit, already paid for).

const FleetCardStrip := preload("res://ui/campaign/fleet_card_strip.gd")
const RefitOfferCard := preload("res://ui/campaign/refit_offer_card.gd")
const RewardCard := preload("res://ui/campaign/reward_card.gd")
const RewardFace := preload("res://ui/campaign/reward_face.gd")
const Dialog := preload("res://ui/campaign/t3_dialog.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")

const NAME_LIMIT := 30   # a longer ship name would push the footer past the dialog, so the button says "Fit on This Ship"

var ui
var C
var k := 1.0
var md: Dictionary
var opts: Array = []
var bought := false
var module := ""              # the picked refit; "" until one is picked
var target := {}              # the picked ship
var strip: FleetCardStrip
var cards := {}               # refit id -> its card
var footer: HBoxContainer
var fit: Button
var keep: Button
var why: Label
var _notes := {}              # refit id -> the column on its card that follows the picked ship


func setup(owner_ui, dialog: Dictionary, refits: Array, already_bought := false) -> void:
	ui = owner_ui
	C = ui.C
	k = ui.k
	md = dialog
	opts = refits
	bought = already_bought
	name = "RefitPick"
	set_meta("keep", true)
	size_flags_horizontal = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", T3.px(10, k))
	var offers := Dialog.column(8, k)
	offers.name = "RefitOffers"
	add_child(offers)
	for i in opts.size():
		offers.add_child(_card(i))
	add_child(T3.tick_divider(k, T3.IDENTITY, true))

	strip = FleetCardStrip.new()
	strip.setup(C, k)
	var where := HBoxContainer.new()
	where.mouse_filter = MOUSE_FILTER_IGNORE
	var caption := Kit.role_label("PICK THE SHIP", "Modals", "kicker", k, T3.colour(&"text_quiet"), GS.sheet_medium(), "hint")
	caption.size_flags_horizontal = SIZE_EXPAND_FILL
	caption.size_flags_vertical = SIZE_SHRINK_CENTER
	where.add_child(caption)
	where.add_child(strip.pager)
	where.custom_minimum_size.y = T3.px(30, k)
	add_child(where)
	add_child(strip)
	add_child(strip.summary)
	strip.ship_picked.connect(pick_ship)

	_build_footer()
	var fleet: Array = C.RUN["fleet"]
	var first = C._ship(ui._reward_target)
	if first == null and not fleet.is_empty():
		first = fleet[0]
		for ship in fleet:
			if opts.any(func(m): return C.canFitModule(ship, m)):
				first = ship
				break
	target = first if first != null else {}
	if opts.size() == 1:
		module = str(opts[0])
	elif is_same(ui._pick_kept[1], md):   # the dialog was rebuilt (a resize): keep the refit that was picked
		module = str(ui._pick_kept[0])
	_show_ship(false)


func _build_footer() -> void:
	footer = HBoxContainer.new()
	footer.name = "RefitFooter"
	footer.set_meta("modal_actions", true)
	footer.add_theme_constant_override("separation", T3.px(12, k))
	why = Kit.label("", 17, k, T3.colour(&"text_quiet"), null, true)
	why.name = "FitReason"
	why.size_flags_horizontal = SIZE_EXPAND_FILL
	why.size_flags_vertical = SIZE_SHRINK_CENTER
	footer.add_child(why)
	keep = Button.new()
	keep.name = "KeepRefit"
	keep.pressed.connect(keep_refit)
	Kit.wire_sound(keep, ui.cue_role("takeMod", "primary"))
	footer.add_child(keep)
	fit = Button.new()
	fit.name = "FitRefit"
	fit.set_meta("commit", true)
	Kit.wire_sound(fit, "tab")
	fit.pressed.connect(func() -> void:
		if module == "": confirm(true)
		else: fit_refit())
	footer.add_child(fit)


func _card(i: int) -> Control:
	var id := str(opts[i])
	var note := Dialog.column(2, k)
	_notes[id] = note
	var card: Control = RewardCard.make(k, RewardCard.dress(RewardFace.of(C, "refit", id), k, GS.HULL).merged({"name": C.modName(id),
		"extra": [note], "key": str(i + 1) if opts.size() > 1 else ""}))
	card.selecting = true
	card.on_confirm = confirm
	card.chosen.connect(pick_refit.bind(i))
	card.set_meta("refit", id)
	if not bought:
		# The recorder and the sound checks press a reward by its own action: a card on its own keeps the refit in the hold.
		ui.press_tag(card, "takeMod", id)
		card.pressed.connect(func(): _act("takeMod", id))
		Kit.wire_sound(card, ui.cue_role("takeMod", "quiet"))
	cards[id] = card
	return card


func _is_live() -> bool:
	return is_inside_tree() and is_same(C.modal_d, md) and (not is_instance_valid(ui._dialog_keys) or is_same(ui._dialog_keys, self))


func pick_refit(i: int, already_voiced := false) -> void:
	if not _is_live(): return
	if i < 0 or i >= opts.size(): return
	var id := str(opts[i])
	if module == id: return
	module = id
	ui._pick_kept = [id, md]
	_show()
	if not already_voiced: Kit.play("ui_select")


func pick_ship(ship: Dictionary) -> void:
	if not is_same(C.modal_d, md) or not is_inside_tree(): return
	var focus: Control = get_viewport().gui_get_focus_owner()
	target = ship
	ui._reward_target = str(ship["uid"])
	_show_ship(focus != null and strip.is_ancestor_of(focus))


func can_fit() -> bool:
	return module != "" and not target.is_empty() and C.canFitModule(target, module)


func _show_ship(restore_focus: bool) -> void:
	var uid := str(target.get("uid", ""))
	strip.show_fleet(C.RUN["fleet"], uid, str(C.RUN.get("flagUid", "")))
	strip.reveal(uid)
	if strip.card_for(uid) != null: strip.card_for(uid).set_meta("commit", true)   # Enter on the ship already picked confirms, as on a card
	if restore_focus: strip.card_for(uid).grab_focus()
	for id: String in _notes:
		var note: VBoxContainer = _notes[id]
		for old in note.get_children():
			note.remove_child(old)
			old.queue_free()
		if target.is_empty(): continue
		# What this refit changes on the picked ship, or what is in its way. The projection fits a detached copy with the
		# campaign's own operation, so it says exactly what the fit will do.
		var projected := target.duplicate(true)
		if C._fit_module(projected, id):
			var changes := RefitOfferCard.new()
			changes.setup_changes(C, k, target, {"entries": [{"before": target, "after": projected}]})
			note.add_child(changes)
		else:
			var block := Kit.label(Dialog.refit_names(C, C.fitBlock(target, id)), 17, k, T3.colour(&"text_dim"), null, true)
			block.set_meta("fit_block", true)
			note.add_child(block)
	_show()


func _show() -> void:
	for id: String in cards: cards[id].set_selected(id == module)
	var ship_name := str(target.get("name", ""))
	var on := "Fit on " + (ship_name if ship_name.length() <= NAME_LIMIT else "This Ship")
	var fits := can_fit()
	fit.visible = not target.is_empty()
	fit.disabled = module != "" and not fits
	keep.disabled = module == ""
	why.text = "" if module == "" or fits or target.is_empty() else Dialog.refit_names(C, C.fitBlock(target, module))
	if module == "":
		Dialog.quiet(fit, "Choose a Refit", k)
		Dialog.order_words(keep, "Send to Hold", k, "H")
	elif fits:
		Dialog.go(fit, on, k)
		Dialog.order_words(keep, "Send to Hold", k, "H")
	else:   # she cannot take it: keeping it is what Enter does
		Dialog.order_words(fit, on, k, "")
		Dialog.go(keep, "Send to Hold", k)
	Kit.wire_sound(fit, "tab" if module == "" else ui.cue_role("fitBoughtRefit" if bought else "fitRewardRefit", "primary"))
	fit.set_meta("finish", fits)
	keep.set_meta("finish", module != "" and not fits)
	for b in [fit, keep]:
		for tagged in ["press_act", "press_arg"]:
			if b.has_meta(tagged): b.remove_meta(tagged)
	if fits: ui.press_tag(fit, "fitBoughtRefit" if bought else "fitRewardRefit", _fit_arg())
	if module != "": ui.press_tag(keep, "keepBoughtRefit" if bought else "takeMod", "" if bought else module)


func _fit_arg() -> String:
	return str(target["uid"]) if bought else module + ":" + str(target["uid"])


func fit_refit() -> void:
	if can_fit(): _act("fitBoughtRefit" if bought else "fitRewardRefit", _fit_arg())


func keep_refit() -> void:
	if module != "": _act("keepBoughtRefit" if bought else "takeMod", "" if bought else module)


# A press can arrive after the reward was claimed (a double click): only the dialog on screen may claim it.
func _act(act: String, arg: String) -> void:
	if is_inside_tree() and is_same(C.modal_d, md): ui._campaign_action(act, arg)


func confirm(already_voiced := false) -> void:
	if not _is_live(): return
	if module == "":
		if opts.is_empty(): return
		pick_refit(0, already_voiced)
		cards[str(opts[0])].grab_focus()   # off the button: the same Enter coming up must not fit what it only selected
	else:
		var go := fit if can_fit() else keep
		if go.has_focus(): go.release_focus()   # off the button: the same Enter coming up must not press it twice
		go.pressed.emit()


func first_focus() -> Control:
	return keep if module != "" and not can_fit() else fit


func handle_key(e: InputEventKey) -> bool:
	if not _is_live(): return false
	var n := e.keycode - KEY_1
	if n < 0 or n >= 9: n = e.keycode - KEY_KP_1
	if n >= 0 and n < 9:
		if n < opts.size():
			pick_refit(n)
			cards[str(opts[n])].grab_focus()   # off Keep or Fit: the next Enter does what the footer now says (reward_pick.gd)
		return true
	match e.keycode:
		KEY_H:
			if not keep.disabled: keep.pressed.emit()
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			confirm()
			return true
	return false
