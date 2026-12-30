extends VBoxContainer
## Issue 4864 (Ryan's M1A pick, 4A + 4C): one Auto-Scrap line with the richest wreck already picked. Change opens that wreck's
## prizes as a row of cards. Picking is preview only: nothing is taken until the footer's button (or Enter).
## Keys: 1 to 9 pick a wreck, R refit, C scrap, T tow, F the ship it goes on, Enter confirms.
## Issue 4299: a refit's destination (the hold, or a ship with a slot for it) is a pick too, so the footer keeps one button.
## Wave 2D (issue 4015): each card shows what its prize does to the fleet before Confirm. Read only, like picking.

const HT = preload("res://render/hull_table.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const ChoiceScript = preload("res://ui/campaign/choice_button.gd")
const Rules = preload("res://rules/rules.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const RewardCard = preload("res://ui/campaign/reward_card.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")
const FleetCardStrip = preload("res://ui/campaign/fleet_card_strip.gd")
const SYTheme = preload("res://ui/theme/shipyard_theme.gd")
const YardPortrait = preload("res://ui/campaign/shipyard_portrait.gd")
const NAME_LIMIT := 30   # a longer ship name would push the footer past the dialog, so the button says "Fit on This Ship"

var ui
var C
var wrecks: Array = []
var acts: Array = []
var selected := 0
var pick := ""
var rows: Array = []
var best := 0        # the wreck that pays the most scrap
var open := false    # the prize cards show under the line
var line: HFlowContainer
var preview_refit: Button
var change: Button
var _across: HBoxContainer
var bodies := {}     # prize -> the body of its card, for the picked wreck
var detail: VBoxContainer
var confirm: Button
var said: Label
var dest := ""             # the picked refit's destination: a ship's uid, or "" for the hold
var dest_cards := {}       # uid (or "") -> its card
var yard_theme := SYTheme.new()
var footer := HBoxContainer.new()
var consequence: VBoxContainer
var aside: Control         # the fleet: it steps aside for the open cards on a short window, or when it takes two rows
const CP_CELLS := 10       # past CP_ONE_CELL_MAX the command point gauge shows ten cells, each a tenth of the cap
const CP_ONE_CELL_MAX := 12   # issue 4054 A4: up to this cap, one cell per command point (7 / 9 lights 7 of 9 cells)


func build(owner_ui, wreck_list: Array, modal_acts: Array) -> void:
	ui = owner_ui; C = owner_ui.C; wrecks = wreck_list; acts = modal_acts
	name = "WreckLedger"
	add_theme_constant_override("separation", ui.px(8))
	footer.set_meta("modal_actions", true)
	footer.add_theme_constant_override("separation", ui.px(12))
	var bar := T3.recess(PanelContainer.new(), ui.k)
	bar.name = "SalvageBar"
	add_child(bar)
	var edge: Array = Dialog.accent(T3.colour(&"money"), ui.k)
	bar.add_child(edge[0])
	var across := ui.hbox(12) as HBoxContainer
	_across = across; across.resized.connect(_fit_refit_action)
	edge[1].add_child(across)
	line = ui.flow(10)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	across.add_child(line)
	var list := ui.hbox(8) as HBoxContainer
	list.name = "WreckList"
	list.visible = wrecks.size() > 1
	across.add_child(list)
	var most := -1.0
	for i in range(wrecks.size()):
		if wrecks.size() > 1: rows.append(_row(i)); list.add_child(rows[i])
		if "cred" in options(i) and float(wrecks[i]["yield"]["cred"]) > most: most = float(wrecks[i]["yield"]["cred"]); best = i
	preview_refit = T3.button(Kit.button("", ui.k, "quiet", choose.bind("mod")), ui.k)
	preview_refit.name = "PreviewRefit"; preview_refit.mouse_filter = Control.MOUSE_FILTER_STOP; preview_refit.visible = false
	across.add_child(preview_refit)
	change = T3.button(Kit.button("", ui.k, "quiet", func(): open = not open; _refresh()), ui.k)
	change.name = "ChangeSalvage"
	change.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	across.add_child(change)
	for b: Button in [preview_refit, change]:
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER; b.add_theme_color_override("icon_normal_color", ui.BONE)
		b.add_theme_constant_override("icon_max_width", ui.px(18)); b.add_theme_constant_override("h_separation", ui.px(6))
	detail = ui.vbox(8)
	detail.name = "WreckDetail"
	add_child(detail)
	_build_footer()
	select(best)


func options(i: int) -> Array:
	# The choices this wreck offers, in the order the campaign lists them.
	var out := []
	for kind in ["mod", "cred", "tow"]:
		var found: Array = ui._find(acts, "takeSalvage", str(i) + ":" + kind)
		if not found.is_empty() and int(found[2]) == 1: out.append(kind)
	# (Confirm would scrap the wreck, not crew it). The detail says why.
	if "tow" in out and C.wreck_tow_over_cap(wrecks[i]): out.erase("tow")
	return out


# One slot per possible prize. Only enabled actions count, including the command cap on a tow.
func offers(i: int) -> Array:
	var kinds: Array = options(i)
	var y: Dictionary = wrecks[i]["yield"]
	return [T3.title_case(C.modName(y["mod"])) if "mod" in kinds else "",
		"+%s %s" % [C.numstr(y["cred"]), C.hullWord()] if "cred" in kinds else "",
		"a tow" if "tow" in kinds else ""]


# The same prize on the new wreck when it has one, else its scrap. The same refit keeps its place too.
func select(i: int) -> void:
	if i < 0 or i >= wrecks.size(): return
	if wrecks[i]["yield"].get("mod") != wrecks[selected]["yield"].get("mod"): dest = ""
	selected = i
	var kinds: Array = options(i)
	if not pick in kinds: pick = "cred" if "cred" in kinds else ("" if kinds.is_empty() else kinds[0])
	_draw_detail()
	_refresh()


func choose(kind: String) -> bool:
	if not kind in options(selected): return false
	open = open or kind != pick
	pick = kind
	_refresh()
	return true


func confirm_pick() -> bool:
	if pick == "": return false
	var act := commit_act()
	ui._campaign_action(act[0], act[1])
	return true


# The action Enter and the button take: the fit when the refit goes on a ship, else the salvage itself.
func commit_act() -> Array:
	if pick == "mod" and dest != "": return ["fitWreckRefit", str(selected) + ":" + dest]
	return ["takeSalvage", str(selected) + ":" + pick]


# Where the refit goes. One click picks the refit and its place. A preview, like every pick here.
func send_to(uid: String) -> void:
	if not dest_cards.has(uid): return
	dest = uid
	choose("mod")


func _next_dest() -> bool:
	if dest_cards.size() < 2: return false
	var order := dest_cards.keys()
	send_to(order[(order.find(dest) + 1) % order.size()])
	return true


func handle_key(e: InputEventKey) -> bool:
	var n := e.keycode - KEY_1
	if n < 0 or n >= 9: n = e.keycode - KEY_KP_1
	if n >= 0 and n < 9:
		# Digits only preview wrecks. Even a missing row owns its key.
		open = open or n < wrecks.size()
		select(n)
		return true
	match e.keycode:
		KEY_R: return choose("mod")
		KEY_C: return choose("cred")
		KEY_T: return choose("tow")
		KEY_F: return _next_dest()
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE: return confirm_pick()
	return false


# Issue 4077: the commit's words for a pick, from the choice row's own title (pick_words).
func confirm_words(kind: String) -> String:
	if kind == "mod":
		var ship = C._ship(dest) if dest != "" else null
		if ship == null: return "Send to Hold"
		return "Fit on " + (str(ship["name"]) if str(ship["name"]).length() <= NAME_LIMIT else "This Ship")
	if kind != "cred": return "Tow It Home" if kind == "tow" else "Choose Salvage"   # disabled: the summary says why
	var next = C.modal_d["data"].get("rw") if C.modal_d != null else null   # scrap is the shown default: name the next screen
	return {"boon": "Continue to Protocols", "mod": "Continue to Refits"}.get(next.get("k") if next is Dictionary else "", "Continue")


func pick_words(kind: String) -> String:
	var w: Dictionary = wrecks[selected]
	if kind == "mod": return "Keep " + T3.title_case(C.modName(w["yield"]["mod"]))
	return ("Tow " if kind == "tow" else ("Digest " if C._is_chorus() else "Scrap ")) + str(w["name"])


func summary() -> String:
	if pick == "": return "Nothing to salvage."
	var after: float = C.hullFunds() + (float(wrecks[selected]["yield"]["cred"]) if pick == "cred" else 0.0)
	return "Fleet purse: %s %s" % [C.numstr(after), "biomass" if C._is_chorus() else "cr"]


func _wreck_class(w: Dictionary) -> String:
	return str(w.get("cls", C.HULLS.get(w.get("tpl", ""), {}).get("cls", "")))


func _row(i: int) -> Control:
	var w: Dictionary = wrecks[i]
	var b = _button("Wreck%d" % (i + 1), 10.0, 4.0)
	b.set_meta("wreck", i)
	var prizes := offers(i).filter(func(word): return word != "")
	var who := str(w["name"])
	var cls := _wreck_class(w)
	if cls != "": who += " (%s)" % C.clsName(cls)
	b.tooltip_text = who + (" has nothing to salvage." if prizes.is_empty() else " offers " + " or ".join(prizes) + ".")
	var words := _line_row()
	_fig(words, str(i + 1), ui.BONE)
	var icon := "lock" if prizes.is_empty() else ("bio_cost" if C._is_chorus() else "credit_cost")
	if "mod" in options(i): icon = RewardCard.RewardFace.of(C, "refit", w["yield"]["mod"])["icon"]
	words.add_child(RewardCard.mark(icon, ui.k, ui.BONE2, true))
	b.add_child(words)
	b.pressed.connect(func(): open = true; select(i))
	return b


# One choice in the kit's command art. The picked one is the lit ember box.
func _button(id: String, pad_x: float, pad_y: float) -> Control:
	var b = ChoiceScript.new()
	b.name = id
	var plain := Dialog.pick_boxes(false, ui.k, pad_x, pad_y)
	b.setup(plain["normal"], plain["hover"], plain["pressed"], false)
	b.sb_selected = Dialog.pick_boxes(true, ui.k, pad_x, pad_y)["normal"]
	b.ring = UiF2.focus_box(ui.k)
	return b


# The wreck as she looks in the yard: her 3/4 render, or her side outline in the yard's tint while no model is installed.
func _picture(fac: String, cls: String, tpl: String) -> Control:
	var ship := {"tpl": tpl, "uid": "wreck-" + tpl}
	var art := YardPortrait.make_card_portrait(self, C, ship, Vector2i(ui.px(280), ui.px(80))) if C.HULLS.has(tpl) else {}
	var outline: Texture2D = Kit.silhouette(HT.template_code(fac, cls, tpl, HT.reviewed_ships()))
	var well := FleetCardStrip.art_well(C, ship, art, yard_theme, ui.k, outline)
	well.get_child(0).name = "Hull"
	well.custom_minimum_size = Vector2(ui.px(140), ui.px(44))
	well.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return well


func _style_row(b, on: bool) -> void:
	# Choice buttons lock on press. A preview must accept the next click, even on the same wreck.
	b.disabled = false
	b.taken = false
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.set_meta("selected", on)
	b.set_selected(on)


# Issue 4054 B6: one radio square for the salvage choices, drawn at one fixed size whether picked or
# not (so rows never shift), never depending on a font's square glyphs. Picked fills in the kit's "picked thing" colour.
func _radio(on: bool) -> Control:
	var m := Control.new()
	m.name = "Mark"
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.custom_minimum_size = Vector2(ui.px(14), ui.px(14))
	m.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	m.set_meta("on", on)
	m.draw.connect(func() -> void: T3.draw_radio(m, float(ui.px(10)), bool(m.get_meta("on", false)), ui.k, ui.BONE, ui.BONE2))
	return m


func _cause(w: Dictionary) -> String:
	var y: Dictionary = w["yield"]
	var cause := str(w.get("impact", C.CAUSE_WORD.get(w.get("cause"), "destroyed")))
	if w.get("cause") == "tidal":
		cause = cause.replace("Hollow Sun", Rules.dead_star_name(C.RUN, true))
	cause = cause.substr(0, 1).to_upper() + cause.substr(1)
	var by: String = " by " + C.ship_with_article(str(w["by"])) if C.jt(w.get("by")) else ""
	# "Destroyed." alone tells a player nothing they did not see (issue 4299): only a cause or a killer earns the line.
	var said_cause := cause + by + "." if by != "" or cause.to_lower() != "destroyed" else ""
	return (said_cause + (" No refit recoverable." if y.get("mod") == null else "")).strip_edges()


func _draw_detail() -> void:
	for child in detail.get_children():
		detail.remove_child(child)
		child.queue_free()
	var w: Dictionary = wrecks[selected]; var y: Dictionary = w["yield"]
	detail.add_child(ui.lbl(("Salvage prize (1 choice from %s)" % C.ship_with_article(str(w["name"]))).to_upper(), 17, ui.BONE2, GS.sheet_medium()))
	if C.jt(y.get("tow")) and C.wreck_tow_over_cap(w):
		detail.add_child(_tow_blocked(w))
	var choices := ui.hbox(8) as HBoxContainer
	choices.name = "WreckChoices"
	detail.add_child(choices)
	bodies = {}; dest_cards = {}
	for kind in options(selected):
		choices.add_child(_option(kind, w, y))
	if not dest_cards.has(dest): dest = ""


# A pick only restyles what is there. Nothing is rebuilt, so the mouse never loses the card under it.
func _refresh() -> void:
	for i in rows.size(): _style_row(rows[i], i == selected)
	for kind in bodies:
		_style_row(bodies[kind].get_parent(), kind == pick)
		var mark: Control = bodies[kind].find_child("Mark", true, false)
		mark.set_meta("on", kind == pick)
		mark.queue_redraw()
	for uid in dest_cards: dest_cards[uid].set_selected(pick == "mod" and uid == dest)
	consequence = bodies.get(pick)
	detail.visible = open
	if aside != null: aside.visible = not open or (ui.get_viewport().get_visible_rect().size.y >= ui.px(1000) and aside.get_child(0).get_child_count() <= 6)
	change.text = "Hide" if open else "Change"
	_dress_line()
	_fit_refit_action()
	said.text = summary()
	_dress_confirm()
	# Enter always confirms: a clicked row or choice would otherwise keep the focus and take Enter for itself.
	if not confirm.disabled: _focus_confirm.call_deferred()


# The one line: what the button below takes, and what that leaves in the purse.
func _dress_line() -> void:
	for child in line.get_children(): child.free()
	var y: Dictionary = wrecks[selected]["yield"]
	var verb: String = {"mod": "SALVAGE REFIT:", "tow": "TOW", "": "SALVAGE"}.get(pick, "DIGEST" if C._is_chorus() else "SCRAP")
	if pick == "cred" and selected == best: verb = "AUTO-" + verb
	line.add_child(ui.lbl(verb, 17, T3.colour(&"money"), GS.sheet_medium(), false))
	var title := ui.lbl(T3.title_case(C.modName(y["mod"])) if pick == "mod" else str(wrecks[selected]["name"]), 20, ui.BONE, ui.font_semi, false) as Label
	title.name = "WreckTitle"
	line.add_child(title)
	if pick == "cred": line.add_child(_pay(y))
	if pick == "mod" and dest == "": return
	var after := _line_row()
	line.add_child(after)
	match pick:
		"cred": _cred_preview(y, after, null)
		"mod": _word(after, "for " + str(C._ship(dest)["name"]), ui.BONE2)
		"tow": _word(after, "35% hull", ui.BONE2)


func _hide_preview() -> void:
	if preview_refit.has_focus():
		preview_refit.release_focus()
		if is_instance_valid(confirm) and not confirm.disabled: _focus_confirm.call_deferred()
	preview_refit.visible = false; preview_refit.text = ""; preview_refit.icon = null; preview_refit.tooltip_text = ""

func _btn_width(b: Button, text_str: String, tex: Texture2D) -> float:
	var style: StyleBox = b.get_theme_stylebox("normal"); var font: Font = b.get_theme_font("font")
	var w: float = (style.get_minimum_size().x if style != null else 0.0) + (ceilf(font.get_string_size(text_str, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x) if font != null and text_str != "" else 0.0)
	if tex != null:
		var max_icon: float = float(b.get_theme_constant("icon_max_width"))
		w += (minf(tex.get_size().x, max_icon) if max_icon > 0.0 else tex.get_size().x) + (float(b.get_theme_constant("h_separation")) if text_str != "" else 0.0)
	return w

func _across_room() -> float:
	var edge_row: HBoxContainer = _across.get_parent().get_parent() as HBoxContainer
	var bar_sb: StyleBox = (edge_row.get_parent() as PanelContainer).get_theme_stylebox("panel")
	var inset: float = (bar_sb.get_minimum_size().x if bar_sb != null else float(ui.px(32))) + (edge_row.get_child(0) as Control).custom_minimum_size.x + float(edge_row.get_theme_constant("separation"))
	var cap: float = 0.0
	if is_instance_valid(ui._modal_scroll):
		var sc: ScrollContainer = ui._modal_scroll; var lane: float = sc.get_v_scroll_bar().get_combined_minimum_size().x
		var sc_w: float = sc.size.x if sc.size.x > 1.0 else sc.custom_minimum_size.x
		if sc_w > lane + 1.0: cap = sc_w - lane - inset
	return (minf(_across.size.x, cap) if cap > 1.0 else _across.size.x) if _across.size.x > 1.0 else cap

func _fit_refit_action() -> void:
	if wrecks.is_empty() or not is_instance_valid(_across) or not _across.is_inside_tree() or not is_instance_valid(preview_refit) or not is_instance_valid(change): return
	var want_icon: Texture2D = null; var want_tip: String = ""
	if wrecks.size() == 1 and not open and pick == "cred" and "mod" in options(selected):
		var y: Dictionary = wrecks[selected]["yield"]
		var refit_name: String = T3.title_case(C.modName(y["mod"]))
		var icon_id: String = str(RewardCard.RewardFace.of(C, "refit", str(y["mod"])).get("icon", ""))
		var icon_tex: Texture2D = RewardCard.Icons.glyph(icon_id, true) if icon_id != "" else null
		var room: float = _across_room(); var sep: float = float(_across.get_theme_constant("separation"))
		var hsep: float = float(line.get_theme_constant("h_separation")); var line_w: float = 0.0; var seen: int = 0
		for child: Node in line.get_children():
			if child is Control and (child as Control).visible:
				line_w += (hsep if seen > 0 else 0.0) + ceilf((child as Control).get_combined_minimum_size().x); seen += 1
		var list_node: Control = _across.get_node("WreckList") as Control
		var base_w: float = line_w + ((list_node.get_combined_minimum_size().x + sep) if list_node.visible else 0.0) + maxf(4.0, float(ui.px(4)))
		if room > 1.0 and base_w + sep + _btn_width(preview_refit, refit_name, icon_tex) + sep + _btn_width(change, "Change", null) <= room:
			preview_refit.text = refit_name; preview_refit.icon = icon_tex; preview_refit.tooltip_text = "%s (R)" % refit_name; preview_refit.visible = true
		else:
			_hide_preview()
			if room > 1.0 and icon_tex != null and base_w + sep + _btn_width(change, "Change", icon_tex) <= room:
				want_icon = icon_tex; want_tip = "Refit available: %s (R)" % refit_name
	else: _hide_preview()
	change.icon = want_icon; change.tooltip_text = want_tip


# The scrap a wreck pays for its hull. Never a price for its refit.
func _pay(y: Dictionary) -> Control:
	return T3.stat_pill("+" + C.numstr(y["cred"]), "biomass" if C._is_chorus() else "cr", &"money", "bio_cost" if C._is_chorus() else "credit_cost", ui.k)


# The hold first (nothing to decide), then every ship with a slot for the refit and how many of its slots are used.
func _destinations(ships: Array) -> Control:
	var box := ui.flow(6) as HFlowContainer
	box.name = "WreckDestinations"
	box.add_child(ui.lbl("Goes to", 17, ui.BONE2, null, false))
	box.add_child(_dest_card("", "Hold"))
	for ship in ships:
		box.add_child(_dest_card(str(ship["uid"]), str(ship["name"]), "%d/%d" % [ship["mods"].size(), int(C.HULLS[ship["tpl"]]["slots"])]))
	return box


func _dest_card(uid: String, title: String, slots := "") -> Control:
	var b = _button("Dest_" + (uid if uid != "" else "hold"), 12.0, 3.0)
	b.focus_mode = Control.FOCUS_CLICK   # Tab passes the pills without picking one. F picks them from the keyboard.
	b.selecting = true
	b.on_confirm = confirm_pick
	b.chosen.connect(send_to.bind(uid))
	b.set_meta("dest", uid)
	b.tooltip_text = "%s (F for the next)" % title
	if uid != "":
		ui.press_tag(b, "fitWreckRefit", str(selected) + ":" + uid)
		b.pressed.connect(ui._campaign_action.bind("fitWreckRefit", str(selected) + ":" + uid))
	Kit.wire_sound(b, ui.cue_role("fitWreckRefit", "quiet"))
	var words := _line_row()
	_word(words, title, ui.BONE)
	if slots != "": _fig(words, slots, ui.BONE2)
	b.add_child(words)
	dest_cards[uid] = b
	return b


func _build_footer() -> void:
	said = ui.lbl("", 17, ui.BONE, null) as Label
	said.name = "WreckSummary"
	said.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	said.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer.add_child(said)
	confirm = Button.new()
	confirm.name = "ConfirmSalvage"
	confirm.set_meta("commit", true)
	Kit.wire_sound(confirm, ui.cue_role("takeSalvage", "primary"))
	confirm.pressed.connect(confirm_pick)
	footer.add_child(confirm)


# The one commit names exactly what Enter does (issues 4077, 4299): the kit's ember go button.
func _dress_confirm() -> void:
	confirm.disabled = pick == ""
	if pick == "": Dialog.quiet(confirm, confirm_words(pick), ui.k)
	else:
		Dialog.go(confirm, confirm_words(pick), ui.k)
		var act := commit_act()
		ui.press_tag(confirm, act[0], act[1])


func _focus_confirm() -> void:
	# The dialog can close before the deferred focus runs.
	if is_instance_valid(confirm) and confirm.is_visible_in_tree() and not confirm.disabled:
		confirm.grab_focus()


func _option(kind: String, w: Dictionary, y: Dictionary) -> Control:
	var on := kind == pick
	var b = _button("Pick_" + kind, 14.0, 9.0)
	b.set_meta("salvage_pick", kind)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.size_flags_stretch_ratio = (2.0 if fit_ships(y["mod"]).size() > 6 else 1.5) if kind == "mod" else 1.0
	var box := _consequence(kind, w, y)
	b.add_child(box)
	bodies[kind] = box
	var row := ui.hbox(8) as HBoxContainer
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_radio(on))
	row.custom_minimum_size.y = ui.px(28)   # the Keep card's mark, so the titles share one line
	box.add_child(row)
	box.move_child(row, 0)
	var pick_title: String = pick_words(kind)
	if kind == "mod": row.add_child(RewardCard.mark(RewardCard.RewardFace.of(C, "refit", y["mod"])["icon"], ui.k, ui.BONE, true))
	row.add_child(ui.lbl(pick_title, 19, ui.BONE, ui.font_semi))
	match kind:
		# R177 (issue 4015): the tow's terms are the choice's hover; the face keeps the name. The refit's effect is on
		# the dialog in full (issue 4269), so its hover keeps only the hold and fit counts.
		"mod":
			# Issue 4030 R3: the hold count and the ships that can mount it now are this choice's hover too (the consequence
			# row drops them when the Fit on buttons already show the choice).
			var hold: int = C.RUN["inventory"].size()
			var fleet: Array = C.RUN["fleet"]
			b.tooltip_text = "Hold %d \u2192 %d. Fits %d of %d ship%s now." % [hold, hold + 1, fit_ships(y["mod"]).size(), fleet.size(), "" if fleet.size() == 1 else "s"]
		"cred": b.tooltip_text = _cause(w)
		"tow":
			# Issue 4054 B6: the hull she actually arrives with, as campaign.gd tows her (35% of her fresh maximum).
			var th := tow_hull(str(w.get("tpl", "")))
			b.tooltip_text = ("Joins your fleet at 35%% hull (%s / %s). Repair it at a shipyard." % [C.numstr(th.x), C.numstr(th.y)]) if th.y > 0.0 \
				else "Joins your fleet at 35% hull. Repair it at a shipyard."
	b.tooltip_text = ("%s (%s). %s" % [pick_title, {"mod": "R", "cred": "C", "tow": "T"}[kind], b.tooltip_text]).strip_edges()
	b.pressed.connect(choose.bind(kind))
	return b


# ---------------------------------------------------------------- Wave 2D (issue 4015): fleet-fit consequences
# The ships in the fleet that can mount the refit right now: a free slot and a legal fit (C.fitBlock(ship, mod) == "").
func fit_ships(mod) -> Array:
	return C.RUN["fleet"].filter(func(ship): return C.fitBlock(ship, mod) == "")


# Ships with a refit slot still free, whether or not this refit suits them.
func free_slot_ships() -> Array:
	return C.RUN["fleet"].filter(func(ship):
		var hull: Dictionary = C.HULLS.get(ship.get("tpl"), {})
		return ship.get("mods") is Array and ship["mods"].size() < int(C.z0(hull.get("slots"))))


func _line_row() -> HBoxContainer:
	var row := ui.hbox(6) as HBoxContainer
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	return row


func _word(row: Control, text: String, col: Color) -> Label:
	var l := ui.lbl(text, 17, col, null, false) as Label
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	return l


func _fig(row: Control, text: String, col: Color) -> Label:
	var l := ui.num(text, 17, col) as Label
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	return l


# was > now in the kit's grammar: the delta shape (up and better: a solid ember triangle), the figure before, the
# chevron, the figure after.
func _projection(row: Control, label: String, was: String, now: String, kind: StringName = &"up_better") -> void:
	_word(row, label, ui.BONE2)
	row.add_child(T3.glyph(ui.k, kind))
	_fig(row, was, ui.BONE2).name = "Was"
	row.add_child(T3.glyph(ui.k, &"chevron"))
	_fig(row, now, ui.BONE).name = "Now"


func _consequence(kind: String, w: Dictionary, y: Dictionary) -> VBoxContainer:
	var box := ui.vbox(6) as VBoxContainer
	box.name = "WreckConsequence"
	box.set_meta("pick", kind)
	# Issue 4269 (Playtest 7 note 009): the whole effect, drawbacks marked, whether or not a ship can mount it now.
	if kind == "mod":
		var effect := Dialog.effect(str(C.MODULES.get(y.get("mod"), {}).get("d", "")), ui.k, T3.colour(&"text"))
		effect.name = "RefitEffect"
		box.add_child(effect)
		var pills := ui.flow(6) as HFlowContainer
		for pill in RewardCard.RewardFace.of(C, "refit", y["mod"])["pills"]: pills.add_child(RewardCard.pill(pill["text"], pill["tone"], ui.k))
		box.add_child(pills)
	elif kind == "cred":
		var cls := _wreck_class(w); var tpl := str(w.get("tpl", ""))
		var yard := ui.flow(8) as HFlowContainer
		if cls != "": yard.add_child(_picture(str(w.get("fac", C.factionOfTpl(tpl) if tpl != "" else "")), cls, tpl))
		var yields := "Wreck %s: %s hull yield" % ["biomass" if C._is_chorus() else "scrap", C.clsName(cls)]
		yard.add_child(ui.lbl(yields.replace("  ", " "), 17, ui.BONE2))
		box.add_child(yard)
		box.add_child(_pay(y))
		box.get_child(-1).size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var top := _line_row()
	top.name = "ConsequenceTop"
	var low := _line_row()
	low.name = "ConsequenceLow"
	box.add_child(top)
	box.add_child(low)
	match kind:
		"tow": _tow_preview(w, top, low)
		"mod": _mod_preview(y, top, low)
		"cred": _cred_preview(y, top, low)
	return box


func _tow_preview(w: Dictionary, top: HBoxContainer, low: HBoxContainer) -> void:
	var hull: Dictionary = C.HULLS.get(w.get("tpl"), {})
	var cp := float(C.or_(hull.get("cp"), 1))
	var used: float = C.fleetCP()
	var cap: float = C.commandCap()
	_projection(top, "Command points", C.numstr(used), C.numstr(used + cp) + " / " + C.numstr(cap))
	# One cell per point while the cap is small; past that one smooth bar, since a tenth of 24 points is no true cell (4299).
	var share := (used + cp) / maxf(1.0, cap)
	var gauge: Control = T3.level_gauge(ui.k, cp_cells(cap), share, 12.0, 3.0) if cap <= CP_ONE_CELL_MAX else T3.smooth_gauge(ui.k, share, 0.0, 12.0)
	gauge.name = "CpGauge"
	gauge.custom_minimum_size.x = ui.px(150)
	gauge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_sibling(gauge)   # under its figures, so three cards still fit side by side
	top.set_meta("used", used); top.set_meta("after", used + cp); top.set_meta("cap", cap)
	top.tooltip_text = "Towing %s uses %s command points: the fleet uses %s of %s now, %s after." % [C.ship_with_article(str(w["name"])), C.numstr(cp), C.numstr(used), C.numstr(cap), C.numstr(used + cp)]
	# Issue 4054 B6: the hull she arrives with (35% of her fresh maximum), not the template's full figure.
	var th := tow_hull(str(w.get("tpl", "")))
	var hull_word: String = ("%s / %s hull (35%%)" % [C.numstr(th.x), C.numstr(th.y)]) if th.y > 0.0 else "Hull " + C.numstr(hull.get("hp", 0))
	var stats := PackedStringArray([C.clsName(str(hull.get("cls", w.get("cls", "")))), hull_word, "Speed " + C.numstr(hull.get("sp", 0))])
	if float(C.z0(hull.get("sh"))) > 0: stats.append("Shield " + C.numstr(hull["sh"]))
	stats.append(C.numstr(C.z0(hull.get("slots"))) + (" refit slot" if int(C.z0(hull.get("slots"))) == 1 else " refit slots"))
	low.add_child(ui.lbl(" · ".join(stats), 17, ui.BONE2))
	low.get_child(0).name = "TowStats"
	low.tooltip_text = str(hull.get("n", "")) + ". Joins at 35% hull. Repair it at a shipyard."


# Issue 4054 B6: (arriving hull, full hull) for a towed wreck, read-only: campaign.gd's tow makes newShip(tpl), which
# hands command to the first recovered reserve captain when one waits (an Iron hull captain raises the full hull), then
# sets max(1, round(maxHp * 0.35)). C.incoming_ship(tpl) is that same ship (the broker preview's), so the figures match.
func tow_hull(tpl: String) -> Vector2:
	if tpl == "" or not C.HULLS.has(tpl):
		return Vector2.ZERO
	var full := float(C.derive(C.incoming_ship(tpl))["maxHp"])
	return Vector2(maxf(1.0, C.jsround(full * 0.35)), full)


# Issue 4054 A4: the gauge's cell count, one per command point while the cap is small, so cells match the figures.
static func cp_cells(cap: float) -> int:
	var whole := int(round(cap))
	return maxi(1, whole) if whole <= CP_ONE_CELL_MAX and is_equal_approx(cap, float(whole)) else CP_CELLS


func _mod_preview(y: Dictionary, top: HBoxContainer, low: HBoxContainer) -> void:
	var mod = y.get("mod")
	var hold: int = C.RUN["inventory"].size()
	var fits := fit_ships(mod)
	var free := free_slot_ships()
	var fleet: Array = C.RUN["fleet"]
	top.set_meta("hold", hold)
	top.tooltip_text = "Goes to the hold: %d item%s now, %d after." % [hold, "" if hold == 1 else "s", hold + 1]
	low.set_meta("fits", fits.size()); low.set_meta("free", free.size())
	var lines := PackedStringArray()
	for ship in fleet:
		var why: String = Dialog.refit_names(C, C.fitBlock(ship, mod))
		lines.append(str(ship["name"]) + ": " + ("free slot, fits" if why == "" else why))
	low.tooltip_text = "\n".join(lines) + ("\nIt waits in the hold until a slot frees up." if fits.is_empty() else "")
	# Issue 4030 R3: the ships that can mount it already show the choice, so the hold and fit counts stay in its hover.
	if not fits.is_empty():
		top.visible = false
		low.visible = false
		top.get_parent().add_child(_destinations(fits))
		return
	_projection(top, "Hold", str(hold), str(hold + 1))
	var mark := T3.glyph(ui.k, &"warn")
	mark.name = "FitMark"
	low.add_child(mark)
	_word(low, "No free refit slot in the fleet now" if free.is_empty() else "No ship can mount it now", ui.BONE2).name = "FitWords"


func _cred_preview(y: Dictionary, top: HBoxContainer, low: HBoxContainer) -> void:
	var funds: float = C.hullFunds()
	var gain := float(y["cred"])
	var purse := "Biomass" if C._is_chorus() else "Credits"
	_projection(top, purse, C.numstr(funds), C.numstr(funds + gain))
	top.set_meta("funds", funds); top.set_meta("after", funds + gain); top.set_meta("purse", C.hullKey())
	top.tooltip_text = "%s: %s now, %s after (+%s)." % [purse, C.numstr(funds), C.numstr(funds + gain), C.numstr(gain)]


# A tow the fleet has no command points for: the kit's warning shape, the reason, and the exact figures.
func _tow_blocked(w: Dictionary) -> HBoxContainer:
	var hull: Dictionary = C.HULLS.get(w.get("tpl"), {})
	var cp := float(C.or_(hull.get("cp"), 1))
	var row := _line_row()
	row.name = "TowBlocked"
	row.add_child(T3.glyph(ui.k, &"warn"))
	_word(row, "No command points left to tow this wreck.", ui.BONE2)
	_fig(row, "%s / %s CP, needs %s" % [C.numstr(C.fleetCP()), C.numstr(C.commandCap()), C.numstr(cp)], ui.BONE2).name = "TowNeed"
	row.tooltip_text = "Towing %s needs %s command points; the fleet uses %s of %s. Take another prize, or free command points first." % [C.ship_with_article(str(w["name"])), C.numstr(cp), C.numstr(C.fleetCP()), C.numstr(C.commandCap())]
	return row
