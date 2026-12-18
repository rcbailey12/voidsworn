extends VBoxContainer
## Issue 1402, reward card layout A "Wreck ledger list" (Ryan's pick, Nov 29 2026; mock-up PR 2259).
## One row per wreck (hull outline, name, class, what it can give, its number key), then the picked wreck's
## cause and its choices, then Confirm salvage. Picking is preview only: nothing is taken until Confirm (or Enter).
## Keys: 1 to 9 pick a wreck, R refit, C credits, T tow, Enter confirms. Fit onto a ship stays a one-press action.
## Wave 2D (issue 4015): before Confirm, the picked wreck and choice show what they do to the fleet (consequence()):
## a tow's command points, a refit's hold and the ships that can mount it now, a strip's purse. Read only, like picking.

const HT = preload("res://render/hull_table.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const ChoiceScript = preload("res://ui/campaign/choice_button.gd")
const Rules = preload("res://rules/rules.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const PICK_WORDS := {"mod": "Strip for refit", "cred": "Strip for credits", "tow": "Tow it home"}

var ui
var C
var wrecks: Array = []
var acts: Array = []
var selected := 0
var pick := ""
var rows: Array = []
var detail: VBoxContainer
var confirm: Button
var footer := HBoxContainer.new()
var consequence: VBoxContainer
const CONSEQ_H := 52.0     # design px: two 17 px rows in every pick, so switching R, C and T never moves the card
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
	select(0)


func options(i: int) -> Array:
	# The choices this wreck offers, in the order the campaign lists them.
	var out := []
	for kind in ["mod", "cred", "tow"]:
		var found: Array = ui._find(acts, "takeSalvage", str(i) + ":" + kind)
		if not found.is_empty() and int(found[2]) == 1: out.append(kind)
	# The offer was recorded before a prize may have used the last command points: a blocked tow is never offered
	# (Confirm would scrap the wreck, not crew it). The detail says why.
	if "tow" in out and C.wreck_tow_over_cap(wrecks[i]): out.erase("tow")
	return out


func availability(i: int) -> String:
	var kinds: Array = options(i)
	if kinds.is_empty(): return "Unavailable"
	var words := []
	if "mod" in kinds: words.append("Refit")
	if "cred" in kinds: words.append(C.hullWord())
	if "tow" in kinds: words.append("tow")
	if words.size() == 1: return words[0].capitalize() + " only"
	var text: String = ", ".join(PackedStringArray(words.slice(0, words.size() - 1))) + " or " + words.back()
	return text.substr(0, 1).to_upper() + text.substr(1)


func select(i: int) -> void:
	if i < 0 or i >= wrecks.size(): return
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
	ui._campaign_action("takeSalvage", str(selected) + ":" + pick)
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
		KEY_ENTER, KEY_KP_ENTER: return confirm_pick()
	return false


# Issue 4077: the commit's words for a pick, from the choice row's own title (pick_words).
func confirm_words(kind: String) -> String:
	if kind == "mod":
		return "KEEP IN HOLD"
	return pick_words(kind).to_upper() if kind != "" else "CONFIRM SALVAGE"   # disabled: the summary says why


func pick_words(kind: String) -> String:
	return "Digest for biomass" if (kind == "cred" and C._is_chorus()) else str(PICK_WORDS.get(kind, ""))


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
	var tex: Texture2D = Kit.silhouette(HT.code_for(fac, cls)) if cls != "" else null
	var art := TextureRect.new()
	art.name = "Hull"
	art.texture = tex
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.custom_minimum_size = Vector2(ui.px(96), ui.px(30))
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(art)
	var who := ui.vbox(2) as VBoxContainer
	who.mouse_filter = Control.MOUSE_FILTER_IGNORE
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.add_child(ui.lbl(str(w["name"]), 18, ui.BONE, ui.font_semi, false))
	who.add_child(ui.lbl(C.clsName(cls), 17, ui.BONE2, null, false))
	row.add_child(who)
	var can := ui.lbl(availability(i), 17, ui.BONE2, null, false) as Label
	can.name = "Availability"
	can.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(can)
	if i < 9: row.add_child(ui.keycap(str(i + 1)))
	b.add_child(row)
	b.pressed.connect(select.bind(i))
	return b


func _style_row(b, on: bool) -> void:
	var boxes := UiF2.button_boxes("tab_active" if on else "secondary", ui.k, 10.0, 6.0)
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
	var bonus: int = C.wreck_credit_bonus(w.get("cause"))
	if bonus > 0:
		return "%s: no module or hull recovered, +%d%% %s." % [cause, bonus, C.hullWord()]
	var by: String = " by " + C.ship_with_article(str(w["by"])) if C.jt(w.get("by")) else ""
	return cause + by + "." + (" No refit recoverable." if y.get("mod") == null else "")


func _draw_detail() -> void:
	for child in detail.get_children():
		detail.remove_child(child)
		child.queue_free()
	var w: Dictionary = wrecks[selected]; var y: Dictionary = w["yield"]
	var title := ui.lbl(str(w["name"]), 20, ui.BONE, ui.font_semi) as Label
	title.name = "WreckTitle"
	detail.add_child(title)
	var cause := ui.lbl(_cause(w), 17, ui.BONE2) as Label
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
	if pick == "mod" and C.jt(y.get("mod")) and not fit_ships(y["mod"]).is_empty():
		# Fit buttons belong only to this preview. Never append them to the modal shortcuts. When no ship can take the
		# refit, the reasons ship by ship are the consequence row's hover (R177), not a line per ship.
		ui._refit_fit_choices(detail, y["mod"], "fitWreckRefit", str(selected) + ":", acts.duplicate())
	for child in footer.get_children():
		footer.remove_child(child)
		child.queue_free()
	var said := ui.lbl(summary(), 17, ui.BONE, null) as Label
	said.name = "WreckSummary"
	said.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(said)
	confirm = Button.new()
	confirm.name = "ConfirmSalvage"
	# Issue 4054 B1/B6: the kit's solid ember commit in display caps, as the debrief's CONFIRM PRIORITY (issue 4030 R3 words).
	# Issue 4077 (the label is the verb): it names the picked salvage, as its choice row does (KEEP IN HOLD for a refit, whose
	# Fit on buttons above fit it straight onto a ship), never a bare CONFIRM SALVAGE.
	confirm.text = confirm_words(pick)
	confirm.disabled = pick == ""
	T3.go(confirm, ui.k, UiF2.CTA_SIZE)
	Kit.wire_sound(confirm, ui.cue_role("takeSalvage", "primary"))
	# Issue 4054 B1/B6: the Enter keycap rides inside the primary button, at its right end, not beside it.
	var enter := ui.keycap("Enter", not confirm.disabled) as Label
	enter.name = "EnterKeycap"
	enter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var inset := float(ui.px(10))
	# The kit's own state boxes (T3 builds fresh ones per button, and its press hold swaps between them), so the room
	# kept for the keycap survives every state.
	var boxes: Dictionary = confirm.get_meta("t3_boxes", {})
	var base_margin := {}
	for st in boxes:
		if st != "focus" and boxes[st] is StyleBox:
			base_margin[st] = maxf((boxes[st] as StyleBox).content_margin_right, 0.0)
	# The keycap's true size is known only once it sits in the tree with its theme, so the button's right margin and
	# width follow it whenever it changes, and the keycap grows leftward from the inset: it never spills past the edge.
	var fit_keycap := func() -> void:
		var kw := enter.get_combined_minimum_size()
		for st in base_margin:
			(boxes[st] as StyleBox).content_margin_right = float(base_margin[st]) + kw.x + inset
		confirm.custom_minimum_size = Vector2(ui.px(236) + kw.x + inset, ui.px(44))
		enter.offset_left = -kw.x - inset; enter.offset_right = -inset
		enter.offset_top = -kw.y * 0.5; enter.offset_bottom = kw.y * 0.5
	if pick != "": ui.press_tag(confirm, "takeSalvage", str(selected) + ":" + pick)
	confirm.pressed.connect(confirm_pick)
	footer.add_child(confirm)
	confirm.add_child(enter)
	enter.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	enter.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	enter.grow_vertical = Control.GROW_DIRECTION_BOTH
	fit_keycap.call()
	enter.minimum_size_changed.connect(fit_keycap)
	# Enter always confirms: a clicked row or choice would otherwise keep the focus and take Enter for itself.
	if not confirm.disabled: _focus_confirm.call_deferred()


func _focus_confirm() -> void:
	# Two picks in one frame can detach the first button before deferred focus runs.
	if is_instance_valid(confirm) and confirm.is_visible_in_tree() and not confirm.disabled:
		confirm.grab_focus()


func _option(kind: String, w: Dictionary, y: Dictionary) -> Control:
	var on := kind == pick
	var b = ChoiceScript.new()
	b.name = "Pick_" + kind
	b.set_meta("salvage_pick", kind)
	b.set_meta("selected", on)
	var opt_boxes := UiF2.button_boxes("tab_active" if on else "secondary", ui.k, 12.0, 8.0)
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
		# R177 (issue 4015): the refit's effect and the tow's terms are the choice's hover; the face keeps the name.
		"mod":
			value = C.modName(y["mod"])
			# Issue 4030 R3: the hold count and the ships that can mount it now are this choice's hover too (the consequence
			# row drops them when the Fit on buttons already show the choice).
			var hold: int = C.RUN["inventory"].size()
			var fleet: Array = C.RUN["fleet"]
			b.tooltip_text = C.modName(y["mod"]) + ": " + str(C.MODULES[y["mod"]]["d"]) \
				+ "\nHold %d \u2192 %d. Fits %d of %d ship%s now." % [hold, hold + 1, fit_ships(y["mod"]).size(), fleet.size(), "" if fleet.size() == 1 else "s"]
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
	row.add_child(ui.keycap({"mod": "R", "cred": "C", "tow": "T"}[kind]))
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
	var top := _line_row()
	top.name = "ConsequenceTop"
	box.add_child(top)
	var low := _line_row()
	low.name = "ConsequenceLow"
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
	var gauge := T3.level_gauge(ui.k, cp_cells(cap), (used + cp) / maxf(1.0, cap), 12.0, 3.0)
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
	var mod_desc := str(C.MODULES.get(mod, {}).get("d", ""))
	top.set_meta("hold", hold)
	# Issue 4054 B6: the refit's full effect leads the hover, since the face keeps only its first clause.
	top.tooltip_text = C.modName(mod) + ": " + mod_desc + "\nGoes to the hold: %d item%s now, %d after." % [hold, "" if hold == 1 else "s", hold + 1]
	low.set_meta("fits", fits.size()); low.set_meta("free", free.size())
	var lines := PackedStringArray()
	for ship in fleet:
		var why: String = C.fitBlock(ship, mod)
		lines.append(str(ship["name"]) + ": " + ("free slot, fits" if why == "" else why))
	low.tooltip_text = "\n".join(lines) + ("\nIt waits in the hold until a slot frees up." if fits.is_empty() else "")
	# Issue 4030 R3: when a ship can mount it, the Fit on <Ship> buttons and Keep in hold already make the choice clear,
	# so the hold count and the fit count stay in the choice's hover; the block keeps its height (nothing moves).
	if not fits.is_empty():
		top.set_meta("trimmed", true)
		# Issue 4054 B6: one line says what the refit does, and the Fit onto buttons sit right under it (the empty band
		# the reserved second row left above them is gone). The whole effect stays the choice's hover (R177).
		var gist := _word(top, refit_gist(mod), ui.BONE2)
		gist.name = "RefitEffect"
		gist.mouse_filter = Control.MOUSE_FILTER_PASS
		gist.tooltip_text = C.modName(mod) + ": " + mod_desc
		gist.clip_text = true
		gist.text_overrun_behavior = TextServer.OVERRUN_TRIM_WORD_ELLIPSIS
		gist.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		gist.custom_minimum_size.x = ui.px(120)
		low.visible = false
		(top.get_parent() as Control).custom_minimum_size.y = 0.0
		return
	_projection(top, "Hold", str(hold), str(hold + 1))
	var mark := T3.glyph(ui.k, &"warn")
	mark.name = "FitMark"
	low.add_child(mark)
	_word(low, "No free refit slot in the fleet now" if free.is_empty() else "No ship can mount it now", ui.BONE2).name = "FitWords"


# Issue 4054 B6: a refit's effect in one short clause for the face (its first clause, at most REFIT_GIST_MAX letters on
# a word boundary); the full description is the choice's hover.
const REFIT_GIST_MAX := 48
static func gist_of(d: String) -> String:
	var t := d.strip_edges()
	for sep in [". ", "; ", ", "]:
		var cut := t.find(sep)
		if cut > 0: t = t.left(cut)
	t = t.trim_suffix(".")
	if t.length() > REFIT_GIST_MAX:
		var room := t.left(REFIT_GIST_MAX)
		var sp := room.rfind(" ")
		t = (room.left(sp) if sp > 12 else room).strip_edges()
	return t


func refit_gist(mod) -> String:
	return gist_of(str(C.MODULES.get(mod, {}).get("d", "")))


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
