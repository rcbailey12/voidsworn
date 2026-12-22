extends RefCounted
## Recovered Refits: the "mod" reward dialog, and the dialog a refit bought at the yard opens (moved out of campaign_ui.gd
## by issue 4259). Issue 4299: both are the one refit picker (refit_pick.gd) under their own heading: a refit, a ship and
## one Fit or Keep pair in the footer.

const RefitPick := preload("res://ui/campaign/refit_pick.gd")
const Dialog := preload("res://ui/campaign/t3_dialog.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS = preload("res://ui/theme/glass_shell.gd")



static func build(ui, v: VBoxContainer, md: Dictionary, _width: float) -> void:
	var opts: Array = md["data"]["opts"]
	_head(ui, v, opts.size())
	_picker(ui, v, md, opts, false)


static func build_bought(ui, v: VBoxContainer, md: Dictionary, module) -> void:
	_picker(ui, v, md, [module], true)


static func _picker(ui, v: VBoxContainer, md: Dictionary, opts: Array, bought: bool) -> void:
	var picker := RefitPick.new()
	picker.setup(ui, md, opts, bought)
	v.add_child(picker)
	v.add_child(picker.footer)
	ui._dialog_keys = picker


static func _head(ui, v: VBoxContainer, offered: int) -> void:
	var k: float = ui.k
	var head := Dialog.column(2, k)
	head.set_meta("keep", true)
	var kicker := "BATTLE REWARD" + (" · CHOOSE 1 OF %d" % offered if offered > 1 else "")
	head.add_child(Kit.role_label(kicker, "Modals", "kicker", k, T3.colour(&"act"), GS.sheet_medium(), "hint"))
	head.add_child(Kit.role_label("RECOVERED REFITS", "Modals", "title", k, UiF2.TEXT_BRIGHT, ui.font_goth, "display"))
	v.add_child(head)
