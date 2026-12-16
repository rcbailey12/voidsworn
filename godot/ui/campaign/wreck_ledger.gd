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
const CP_CELLS := 10       # the command point gauge shows ten cells; each is a tenth of the cap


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


func summary() -> String:
	var w: Dictionary = wrecks[selected]; var y: Dictionary = w["yield"]
	match pick:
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
	var mark := ui.lbl("", 17, ui.BONE, null, false) as Label
	mark.name = "Mark"
	mark.custom_minimum_size.x = ui.px(14)
	row.add_child(mark)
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
	var mark: Label = b.find_child("Mark", true, false)
	if mark != null: mark.text = "■" if on else "□"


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
	var sum_txt := summary()
	if sum_txt != "":
		var said := ui.lbl(sum_txt, 17, ui.BONE, null) as Label
		said.name = "WreckSummary"
		said.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		footer.add_child(said)
	else:
		footer.add_child(ui.spacer())
	confirm = Button.new()
	confirm.name = "ConfirmSalvage"
	confirm.text = "Keep in hold · Confirm" if pick == "mod" else "Confirm salvage"
	confirm.disabled = pick == ""
	if pick == "mod" and C.jt(y.get("mod")):
		var hold_n: int = C.RUN["inventory"].size()
		confirm.tooltip_text = "%s goes to the hold (%d -> %d)." % [C.modName(y["mod"]), hold_n, hold_n + 1]
	UiF2.style_button(confirm, "cta", ui.k, UiF2.CTA_SIZE, ui.cue_role("takeSalvage", "primary"))
	var enter := ui.keycap("Enter") as Label
	enter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	confirm.custom_minimum_size = Vector2(ui.px(252 if pick == "mod" else 236), ui.px(44))
	if pick != "": ui.press_tag(confirm, "takeSalvage", str(selected) + ":" + pick)
	confirm.pressed.connect(confirm_pick)
	footer.add_child(confirm)
	enter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer.add_child(enter)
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
	row.add_child(ui.lbl("■" if on else "□", 17, ui.BONE, null, false))
	var words := ui.vbox(3) as VBoxContainer
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pick_title: String = "Digest for biomass" if (kind == "cred" and C._is_chorus()) else PICK_WORDS[kind]
	words.add_child(ui.lbl(pick_title, 18, ui.BONE, ui.font_semi, false))
	var value := ""
	match kind:
		# R177 (issue 4015 / 4030 R3): the refit's effect, hold count and ship fit breakdown live on the choice's hover.
		"mod":
			value = C.modName(y["mod"])
			var hold_now: int = C.RUN["inventory"].size()
			var fits_list := fit_ships(y["mod"])
			var fleet_arr: Array = C.RUN["fleet"]
			var mod_tip: String = str(C.modName(y["mod"])) + ": " + str(C.MODULES[y["mod"]]["d"])
			mod_tip += "\nHold: %d -> %d. Fits %d of %d ship%s now." % [hold_now, hold_now + 1, fits_list.size(), fleet_arr.size(), "" if fleet_arr.size() == 1 else "s"]
			for ship in fleet_arr:
				var why: String = C.fitBlock(ship, y["mod"])
				mod_tip += "\n" + str(ship["name"]) + ": " + ("free slot, fits" if why == "" else why)
			b.tooltip_text = mod_tip
		"cred": value = "+" + C.numstr(y["cred"]) + " " + C.hullWord()
		"tow":
			value = "35% hull"
			b.tooltip_text = "Joins your fleet at 35% hull. Patch her up at a shipyard."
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
		"mod": _mod_preview(box, y, top, low)
		"cred": _cred_preview(y, top, low)
	return box


func _tow_preview(w: Dictionary, top: HBoxContainer, low: HBoxContainer) -> void:
	var hull: Dictionary = C.HULLS.get(w.get("tpl"), {})
	var cp := float(C.or_(hull.get("cp"), 1))
	var used: float = C.fleetCP()
	var cap: float = C.commandCap()
	_projection(top, "Command points", C.numstr(used), C.numstr(used + cp) + " / " + C.numstr(cap))
	var gauge := T3.level_gauge(ui.k, CP_CELLS, (used + cp) / maxf(1.0, cap), 12.0, 3.0)
	gauge.name = "CpGauge"
	gauge.custom_minimum_size.x = ui.px(150)
	gauge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(gauge)
	top.set_meta("used", used); top.set_meta("after", used + cp); top.set_meta("cap", cap)
	top.tooltip_text = "Towing %s uses %s command points: the fleet uses %s of %s now, %s after." % [C.ship_with_article(str(w["name"])), C.numstr(cp), C.numstr(used), C.numstr(cap), C.numstr(used + cp)]
	var stats := PackedStringArray([C.clsName(str(hull.get("cls", w.get("cls", "")))), "Hull " + C.numstr(hull.get("hp", 0)), "Speed " + C.numstr(hull.get("sp", 0))])
	if float(C.z0(hull.get("sh"))) > 0: stats.append("Shield " + C.numstr(hull["sh"]))
	stats.append(C.numstr(C.z0(hull.get("slots"))) + (" refit slot" if int(C.z0(hull.get("slots"))) == 1 else " refit slots"))
	_word(low, ", ".join(stats), ui.BONE2).name = "TowStats"
	low.tooltip_text = str(hull.get("n", "")) + ". She joins at 35% hull; patch her up at a shipyard."


func _mod_preview(box: VBoxContainer, y: Dictionary, top: HBoxContainer, low: HBoxContainer) -> void:
	var mod = y.get("mod")
	var hold: int = C.RUN["inventory"].size()
	top.set_meta("hold", hold)
	top.tooltip_text = C.modName(mod) + " goes to the hold: %d item%s now, %d after." % [hold, "" if hold == 1 else "s", hold + 1]
	top.visible = false
	var fits := fit_ships(mod)
	var free := free_slot_ships()
	var fleet: Array = C.RUN["fleet"]
	low.set_meta("fits", fits.size()); low.set_meta("free", free.size())
	var lines := PackedStringArray()
	for ship in fleet:
		var why: String = C.fitBlock(ship, mod)
		lines.append(str(ship["name"]) + ": " + ("free slot, fits" if why == "" else why))
	low.tooltip_text = "\n".join(lines) + ("\nIt waits in the hold until a slot frees up." if fits.is_empty() else "")
	if not fits.is_empty():
		# Issue 4030 R3: when compatible ships are shown via direct Fit buttons right below, trim redundant
		# "Hold 0 > 1" and "Fits N of M ships now" boilerplate; the details live on Pick_mod and Confirm tooltips.
		low.visible = false
		box.visible = false
		box.custom_minimum_size.y = 0
		return
	var mark := T3.glyph(ui.k, &"warn")
	mark.name = "FitMark"
	low.add_child(mark)
	var words := "No free refit slot in the fleet now" if free.is_empty() else "No ship can mount it now"
	_word(low, words, ui.BONE2).name = "FitWords"
	box.custom_minimum_size.y = ui.px(26)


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
