extends VBoxContainer
## Issue 1402, reward card layout A "Wreck ledger list" (Ryan's pick, Nov 29 2026; mock-up PR 2259).
## One row per wreck (hull outline, name, class, what it can give, its number key), then the picked wreck's
## cause and its choices, then Confirm salvage. Picking is preview only: nothing is taken until Confirm (or Enter).
## Keys: 1 to 9 pick a wreck, R refit, C credits, T tow, Enter confirms. Fit onto a ship stays a one-press action.

const HT = preload("res://render/hull_table.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const ChoiceScript = preload("res://ui/campaign/choice_button.gd")
const Rules = preload("res://rules/rules.gd")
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


func build(owner_ui, wreck_list: Array, modal_acts: Array) -> void:
	ui = owner_ui; C = owner_ui.C; wrecks = wreck_list; acts = modal_acts
	name = "WreckLedger"
	add_theme_constant_override("separation", ui.px(6))
	var head := ui.hbox(8) as HBoxContainer
	footer.set_meta("modal_actions", true)
	footer.add_theme_constant_override("separation", ui.px(12))
	head.add_child(ui.lbl("SALVAGE ONE WRECK", 24, ui.BONE, ui.font_goth, false))
	head.add_child(ui.spacer())
	head.add_child(ui.lbl("%d wreck%s" % [wrecks.size(), "" if wrecks.size() == 1 else "s"], 17, ui.BONE2, null, false))
	add_child(head)
	var list := ui.vbox(2) as VBoxContainer
	list.name = "WreckList"
	add_child(list)
	for i in range(wrecks.size()):
		var row := _row(i)
		rows.append(row)
		list.add_child(row)
	detail = ui.vbox(6)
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
		"mod": return C.modName(y["mod"]) + " goes to the hold."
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
	var who := ui.vbox(0) as VBoxContainer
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
		detail.add_child(ui.lbl("No command points left to tow this wreck.", 17, ui.BONE3))
	var choices := ui.flow(8) as HFlowContainer
	choices.name = "WreckChoices"
	detail.add_child(choices)
	for kind in options(selected):
		choices.add_child(_option(kind, w, y))
	if pick == "mod" and C.jt(y.get("mod")):
		# Fit buttons belong only to this preview. Never append them to the modal shortcuts.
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
	confirm.text = "Confirm salvage"
	confirm.disabled = pick == ""
	UiF2.style_button(confirm, "cta", ui.k, UiF2.CTA_SIZE, ui.cue_role("takeSalvage", "primary"))
	var enter := ui.keycap("Enter") as Label
	enter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	confirm.custom_minimum_size = Vector2(ui.px(236), ui.px(44))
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
	var words := ui.vbox(1) as VBoxContainer
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pick_title: String = "Digest for biomass" if (kind == "cred" and C._is_chorus()) else PICK_WORDS[kind]
	words.add_child(ui.lbl(pick_title, 18, ui.BONE, ui.font_semi, false))
	var value := ""
	match kind:
		"mod": value = C.modName(y["mod"]) + ": " + str(C.MODULES[y["mod"]]["d"])
		"cred": value = "+" + C.numstr(y["cred"]) + " " + C.hullWord()
		"tow": value = "Joins your fleet at 35% hull"
	var small := ui.lbl(value, 17, ui.BONE2, null) as Label
	small.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	small.custom_minimum_size.x = ui.px(200)
	words.add_child(small)
	row.add_child(words)
	row.add_child(ui.keycap({"mod": "R", "cred": "C", "tow": "T"}[kind]))
	b.add_child(row)
	b.pressed.connect(choose.bind(kind))
	return b
