extends VBoxContainer
## Issue 1402, reward card layout A "Wreck ledger list" (Ryan's pick, Nov 29 2026; mock-up PR 2259).
## One row per wreck (ship picture, name, class, its refit and its credits, its number key), then the picked wreck's
## cause and its choices, then one button that names the pick. Picking is preview only: nothing is taken until that
## button (or Enter). Keys: 1 to 9 pick a wreck, R refit, C credits, T tow, F the ship it goes on, Enter confirms.
## Issue 4299: a refit's destination (the hold, or a ship with a slot for it) is a pick too, so the footer keeps one button.
## Wave 2D (issue 4015): before Confirm, the picked wreck and choice show what they do to the fleet (consequence()):
## a tow's command points, a refit's hold and the ships that can mount it now, a strip's purse. Read only, like picking.

const HT = preload("res://render/hull_table.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const ChoiceScript = preload("res://ui/campaign/choice_button.gd")
const Rules = preload("res://rules/rules.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")
const FleetCardStrip = preload("res://ui/campaign/fleet_card_strip.gd")
const SYTheme = preload("res://ui/theme/shipyard_theme.gd")
const YardPortrait = preload("res://ui/campaign/shipyard_portrait.gd")
const PICK_WORDS := {"mod": "Strip for Refit", "cred": "Strip for Credits", "tow": "Tow It Home"}
const NAME_LIMIT := 30   # a longer ship name would push the footer past the dialog, so the button says "Fit on This Ship"

var ui
var C
var wrecks: Array = []
var acts: Array = []
var selected := 0
var pick := ""
var rows: Array = []
var detail: VBoxContainer
var confirm: Button
var said: Label
var dest := ""             # the picked refit's destination: a ship's uid, or "" for the hold
var dest_cards := {}       # uid (or "") -> its card
var yard_theme := SYTheme.new()
var footer := HBoxContainer.new()
var consequence: VBoxContainer
const CONSEQ_H := 58.0     # design px: the refit's effect and one row under it, in every pick, so R, C and T never move the card
const CP_CELLS := 10       # past CP_ONE_CELL_MAX the command point gauge shows ten cells, each a tenth of the cap
const CP_ONE_CELL_MAX := 12   # issue 4054 A4: up to this cap, one cell per command point (7 / 9 lights 7 of 9 cells)


func build(owner_ui, wreck_list: Array, modal_acts: Array) -> void:
	ui = owner_ui; C = owner_ui.C; wrecks = wreck_list; acts = modal_acts
	name = "WreckLedger"
	add_theme_constant_override("separation", ui.px(12))   # issue 4030 R2: room between the list, the pick and its footer
	var head := ui.hbox(8) as HBoxContainer
	footer.set_meta("modal_actions", true)
	footer.add_theme_constant_override("separation", ui.px(12))
	head.add_child(ui.lbl("SALVAGE ONE WRECK", 24, ui.BONE, ui.font_goth, false))
	head.add_child(ui.spacer())
	head.add_child(ui.lbl("%d wreck%s" % [wrecks.size(), "" if wrecks.size() == 1 else "s"], 17, ui.BONE2, null, false))
	add_child(head)
	var list := ui.vbox(6) as VBoxContainer
	list.name = "WreckList"
	add_child(list)
	for i in range(wrecks.size()):
		var row := _row(i)
		rows.append(row)
		list.add_child(row)
	add_child(T3.tick_divider(ui.k, T3.UTILITY))
	detail = ui.vbox(10)
	detail.name = "WreckDetail"
	add_child(detail)
	_build_footer()
	select(0)


func options(i: int) -> Array:
	# The choices this wreck offers, in the order the campaign lists them.
	var out := []
	for kind in ["mod", "cred", "tow"]:
		var found: Array = ui._find(acts, "takeSalvage", str(i) + ":" + kind)
		if not found.is_empty() and int(found[2]) == 1: out.append(kind)
	# (Confirm would scrap the wreck, not crew it). The detail says why.
	if "tow" in out and C.wreck_tow_over_cap(wrecks[i]): out.erase("tow")
	return out


# What the wreck holds, as a row says it: [the refit's own name, the credits and the tow]. "" where it has none.
func offers(i: int) -> Array:
	var kinds: Array = options(i)
	var y: Dictionary = wrecks[i]["yield"]
	var rest := PackedStringArray()
	if "cred" in kinds: rest.append("+%s %s" % [C.numstr(y["cred"]), C.hullWord()])
	if "tow" in kinds: rest.append("Tow")
	return [T3.title_case(C.modName(y["mod"])) if "mod" in kinds else "", " \u00b7 ".join(rest)]


func select(i: int) -> void:
	if i < 0 or i >= wrecks.size(): return
	if i != selected: dest = ""
	selected = i
	var kinds: Array = options(i)
	pick = kinds[0] if not kinds.is_empty() else ""
	for r in range(rows.size()):
		_style_row(rows[r], r == i)
	_draw_detail()


func choose(kind: String) -> bool:
	if not kind in options(selected): return false
	pick = kind
	_draw_detail()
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


# Where the picked refit goes. A preview, like every pick here.
func send_to(uid: String) -> void:
	if not dest_cards.has(uid): return
	dest = uid
	for id in dest_cards: dest_cards[id].set_selected(id == uid)
	_dress_confirm()


func _next_dest() -> bool:
	if pick != "mod" or dest_cards.size() < 2: return false
	var order := dest_cards.keys()
	send_to(order[(order.find(dest) + 1) % order.size()])
	return true


func handle_key(e: InputEventKey) -> bool:
	var n := e.keycode - KEY_1
	if n < 0 or n >= 9: n = e.keycode - KEY_KP_1
	if n >= 0 and n < 9:
		# Digits only preview wrecks. Even a missing row owns its key.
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
		if ship == null: return "Keep in Hold"
		return "Fit on " + (str(ship["name"]) if str(ship["name"]).length() <= NAME_LIMIT else "This Ship")
	return pick_words(kind) if kind != "" else "Choose Salvage"   # disabled: the summary says why


func pick_words(kind: String) -> String:
	return "Digest for Biomass" if (kind == "cred" and C._is_chorus()) else str(PICK_WORDS.get(kind, ""))


func summary() -> String:
	var w: Dictionary = wrecks[selected]; var y: Dictionary = w["yield"]
	match pick:
		# Issue 4030 R3 (Ryan: stop over-explaining): no "<Refit> goes to the hold." line; the confirm says it.
		"mod": return ""
		"cred": return ("+" + C.numstr(y["cred"]) + " biomass goes to your bio-fleet.") if C._is_chorus() else ("+" + C.numstr(y["cred"]) + " credits go to your fleet.")
		"tow": return C.ship_with_article(str(w["name"]), true) + " joins your fleet at 35% hull."
	return "Nothing to salvage."


func _row(i: int) -> Control:
	var w: Dictionary = wrecks[i]
	var b = ChoiceScript.new()
	b.name = "Wreck%d" % (i + 1)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.ring = GS.focus_ring(ui.k)
	b.set_meta("wreck", i)
	var row := ui.hbox(10) as HBoxContainer
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_radio(false))
	var tpl: String = str(w.get("tpl", ""))
	var cls: String = str(w.get("cls", C.HULLS.get(tpl, {}).get("cls", "")))
	var fac: String = str(w.get("fac", C.factionOfTpl(tpl) if tpl != "" else ""))
	if cls != "": row.add_child(_picture(fac, cls, tpl))
	var who := ui.vbox(2) as VBoxContainer
	who.mouse_filter = Control.MOUSE_FILTER_IGNORE
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.add_child(ui.lbl(str(w["name"]), 18, ui.BONE, ui.font_semi, false))
	who.add_child(ui.lbl(C.clsName(cls), 17, ui.BONE2, null, false))
	row.add_child(who)
	var gives := ui.vbox(2) as VBoxContainer
	gives.name = "WreckGives"
	gives.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gives.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var holds: Array = offers(i)
	if holds[0] == "" and holds[1] == "": holds[1] = "Nothing to salvage"
	for n in holds.size():
		if holds[n] == "": continue
		var l := (ui.lbl(holds[n], 17, ui.BONE, ui.font_semi, false) if n == 0 else ui.lbl(holds[n], 17, ui.BONE2, null, false)) as Label
		l.name = ["WreckRefit", "WreckPays"][n]
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		gives.add_child(l)
	row.add_child(gives)
	if i < 9: row.add_child(Dialog.cap(ui.keycap(str(i + 1)), ui.k))
	b.add_child(row)
	b.pressed.connect(select.bind(i))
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
	var boxes := Dialog.pick_boxes(on, ui.k, 12.0, 7.0)
	var n: StyleBox = boxes["normal"]
	var h: StyleBox = boxes["hover"]
	var p: StyleBox = boxes["pressed"]
	if b.sb_normal == null: b.setup(n, h, p, false)
	else:
		# A row is a preview control, never a one-shot action: undo the press lock so it can be picked again.
		b.disabled = false; b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.sb_normal = n; b.sb_hover = h; b.sb_pressed = p; b._style()
	b.set_meta("selected", on)
	var mark: Control = b.find_child("Mark", true, false)
	if mark != null:
		mark.set_meta("on", on)
		mark.queue_redraw()


# Issue 4054 B6: one radio square for the wreck rows and the choices alike, drawn at one fixed size whether picked or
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
	var title := ui.lbl(str(w["name"]), 20, ui.BONE, ui.font_semi) as Label
	title.name = "WreckTitle"
	detail.add_child(title)
	var why := _cause(w)
	if why != "":
		var cause := ui.lbl(why, 17, ui.BONE2) as Label
		cause.name = "WreckCause"
		detail.add_child(cause)
	if C.jt(y.get("tow")) and C.wreck_tow_over_cap(w):
		detail.add_child(_tow_blocked(w))
	var choices := ui.flow(8) as HFlowContainer
	choices.name = "WreckChoices"
	detail.add_child(choices)
	for kind in options(selected):
		choices.add_child(_option(kind, w, y))
	consequence = _consequence(w, y)
	detail.add_child(consequence)
	dest_cards = {}
	if pick == "mod" and C.jt(y.get("mod")) and not fit_ships(y["mod"]).is_empty():
		# The destinations belong only to this preview, never to the dialog's own shortcuts. When no ship can take the
		# refit, the reasons ship by ship are the consequence row's hover (R177), not a line per ship.
		detail.add_child(_destinations(fit_ships(y["mod"])))
	if not dest_cards.has(dest): dest = ""
	said.text = summary()
	_dress_confirm()
	# Enter always confirms: a clicked row or choice would otherwise keep the focus and take Enter for itself.
	if not confirm.disabled: _focus_confirm.call_deferred()


# The hold first (nothing to decide), then every ship with a slot for the refit, her open slots on her card.
func _destinations(ships: Array) -> Control:
	var box := ui.vbox(6) as VBoxContainer
	box.name = "WreckDestinations"
	var head := ui.hbox(8) as HBoxContainer
	var caption := ui.lbl("WHERE IT GOES", 17, ui.BONE2, GS.sheet_medium(), false) as Label
	caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(caption)
	box.add_child(head)
	var row := ui.flow(8) as HFlowContainer
	box.add_child(row)
	row.add_child(_dest_card("", "Hold", ui.lbl("Fit it later", 17, ui.BONE2, null, false)))
	for ship in ships:
		row.add_child(_dest_card(str(ship["uid"]), str(ship["name"]), FleetCardStrip.slot_row(C, ship, ui.k, ui.BONE2)))
	return box


func _dest_card(uid: String, title: String, under: Control) -> Control:
	var b = ChoiceScript.new()
	b.name = "Dest_" + (uid if uid != "" else "hold")
	var plain := Dialog.pick_boxes(false, ui.k, 14.0, 8.0)
	b.setup(plain["normal"], plain["hover"], plain["pressed"], false)
	b.sb_selected = Dialog.pick_boxes(true, ui.k, 14.0, 8.0)["normal"]
	b.ring = GS.focus_ring(ui.k)
	b.selecting = true
	b.on_confirm = confirm_pick
	b.chosen.connect(send_to.bind(uid))
	b.set_meta("dest", uid)
	b.tooltip_text = "%s (F for the next)" % title
	if uid != "":
		ui.press_tag(b, "fitWreckRefit", str(selected) + ":" + uid)
		b.pressed.connect(ui._campaign_action.bind("fitWreckRefit", str(selected) + ":" + uid))
	Kit.wire_sound(b, ui.cue_role("fitWreckRefit", "quiet"))
	var words := ui.vbox(3) as VBoxContainer
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.custom_minimum_size.x = ui.px(150)
	words.add_child(ui.lbl(title, 18, ui.BONE, ui.font_semi, false))
	words.add_child(under)
	b.add_child(words)
	dest_cards[uid] = b
	b.set_selected(uid == dest)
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
	var b = ChoiceScript.new()
	b.name = "Pick_" + kind
	b.set_meta("salvage_pick", kind)
	b.set_meta("selected", on)
	var opt_boxes := Dialog.pick_boxes(on, ui.k, 14.0, 9.0)
	b.setup(opt_boxes["normal"], opt_boxes["hover"], opt_boxes["pressed"], false)
	b.ring = UiF2.focus_box(ui.k)
	var row := ui.hbox(8) as HBoxContainer
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_radio(on))
	var words := ui.vbox(3) as VBoxContainer
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pick_title: String = pick_words(kind)
	words.add_child(ui.lbl(pick_title, 18, ui.BONE, ui.font_semi, false))
	var value := ""
	match kind:
		# R177 (issue 4015): the tow's terms are the choice's hover; the face keeps the name. The refit's effect is on
		# the dialog in full (issue 4269), so its hover keeps only the hold and fit counts.
		"mod":
			value = T3.title_case(C.modName(y["mod"]))
			# Issue 4030 R3: the hold count and the ships that can mount it now are this choice's hover too (the consequence
			# row drops them when the Fit on buttons already show the choice).
			var hold: int = C.RUN["inventory"].size()
			var fleet: Array = C.RUN["fleet"]
			b.tooltip_text = "Hold %d \u2192 %d. Fits %d of %d ship%s now." % [hold, hold + 1, fit_ships(y["mod"]).size(), fleet.size(), "" if fleet.size() == 1 else "s"]
		"cred": value = "+" + C.numstr(y["cred"]) + " " + C.hullWord()
		"tow":
			# Issue 4054 B6: the hull she actually arrives with, as campaign.gd tows her (35% of her fresh maximum).
			var th := tow_hull(str(w.get("tpl", "")))
			value = "%s / %s hull (35%%)" % [C.numstr(th.x), C.numstr(th.y)] if th.y > 0.0 else "35% hull"
			b.tooltip_text = ("Joins your fleet at 35%% hull (%s / %s). Patch her up at a shipyard." % [C.numstr(th.x), C.numstr(th.y)]) if th.y > 0.0 \
				else "Joins your fleet at 35% hull. Patch her up at a shipyard."
	var small := ui.lbl(value, 17, ui.BONE2, null) as Label
	small.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	small.custom_minimum_size.x = ui.px(200)
	words.add_child(small)
	row.add_child(words)
	b.tooltip_text = ("%s (%s). %s" % [pick_title, {"mod": "R", "cred": "C", "tow": "T"}[kind], b.tooltip_text]).strip_edges()
	b.add_child(row)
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


func _consequence(w: Dictionary, y: Dictionary) -> VBoxContainer:
	var box := ui.vbox(4) as VBoxContainer
	box.name = "WreckConsequence"
	box.custom_minimum_size.y = ui.px(CONSEQ_H)
	box.set_meta("pick", pick)
	# Issue 4269 (Playtest 7 note 009): the whole effect, drawbacks marked, whether or not a ship can mount it now.
	if pick == "mod":
		var effect := Dialog.effect(str(C.MODULES.get(y.get("mod"), {}).get("d", "")), ui.k, T3.colour(&"text"))
		effect.name = "RefitEffect"
		box.add_child(effect)
	var top := _line_row()
	top.name = "ConsequenceTop"
	var low := _line_row()
	low.name = "ConsequenceLow"
	if pick == "mod":
		var line := ui.hbox(28) as HBoxContainer
		line.name = "ConsequenceLine"
		line.add_child(top)
		line.add_child(low)
		box.add_child(line)
	else:
		box.add_child(top)
		box.add_child(low)
	match pick:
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
	top.add_child(gauge)
	top.set_meta("used", used); top.set_meta("after", used + cp); top.set_meta("cap", cap)
	top.tooltip_text = "Towing %s uses %s command points: the fleet uses %s of %s now, %s after." % [C.ship_with_article(str(w["name"])), C.numstr(cp), C.numstr(used), C.numstr(cap), C.numstr(used + cp)]
	# Issue 4054 B6: the hull she arrives with (35% of her fresh maximum), not the template's full figure.
	var th := tow_hull(str(w.get("tpl", "")))
	var hull_word: String = ("%s / %s hull (35%%)" % [C.numstr(th.x), C.numstr(th.y)]) if th.y > 0.0 else "Hull " + C.numstr(hull.get("hp", 0))
	var stats := PackedStringArray([C.clsName(str(hull.get("cls", w.get("cls", "")))), hull_word, "Speed " + C.numstr(hull.get("sp", 0))])
	if float(C.z0(hull.get("sh"))) > 0: stats.append("Shield " + C.numstr(hull["sh"]))
	stats.append(C.numstr(C.z0(hull.get("slots"))) + (" refit slot" if int(C.z0(hull.get("slots"))) == 1 else " refit slots"))
	_word(low, " · ".join(stats), ui.BONE2).name = "TowStats"
	low.tooltip_text = str(hull.get("n", "")) + ". She joins at 35% hull; patch her up at a shipyard."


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
	# Issue 4030 R3: when a ship can mount it, the destination cards already make the choice clear, so the hold count and
	# the fit count stay in the choice's hover, and the cards sit right under the effect.
	if not fits.is_empty():
		top.set_meta("trimmed", true)
		low.visible = false
		var line := top.get_parent() as Control
		line.visible = false
		(line.get_parent() as Control).custom_minimum_size.y = 0.0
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
	row.tooltip_text = "Towing %s needs %s command points; the fleet uses %s of %s. Strip it instead, or free command points first." % [C.ship_with_article(str(w["name"])), C.numstr(cp), C.numstr(C.fleetCP()), C.numstr(C.commandCap())]
	return row
