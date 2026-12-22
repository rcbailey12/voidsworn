extends "res://ui/campaign/ship_offer_card.gd"
## A refit as a wide offer row (issue 4158): the ship it goes on, what the refit does, and what it changes on that ship.
## The figures come from a PreviewOp plan ("buyFitMod" for a market refit, "refit" for one in the hold), so the row shows
## exactly what the fit will do, and they need no bay or bench on the screen.

const FIGURE_NAMES := {"max_hull": "Max hull", "shield_pool": "Shield", "volley": "Volley", "speed": "Speed", "armor": "Armor",
	"shield_regen": "Shield recharge", "turns": "Turns", "evasion": "Evasion", "aim": "Aim", "crit": "Critical chance",
	"hangar": "Hangar", "hull_regen": "Hull repair", "reload": "Reload", "range": "Range"}
const CHORUS_NAMES := {"max_hull": "Max carapace", "hull_regen": "Regrowth"}
const MAX_FIGURES := 4
const Dialog := preload("res://ui/campaign/t3_dialog.gd")


## ship: the owned ship the refit is for. fit_plan: {} when there is nothing to project (already sold).
func setup_refit(campaign, scale_k: float, module: String, ship: Dictionary, fit_plan: Dictionary, yard_theme: SYTheme,
		art: Dictionary) -> void:
	_build(campaign, scale_k, ship, campaign.modName(module), "", yard_theme, art)
	_well.tooltip_text = str(ship["name"])
	_well.mouse_filter = MOUSE_FILTER_PASS
	var words := add_words(str(C.MODULES[module]["d"]), SYTheme.TEXT2, beside)
	beside.move_child(words, 0)
	if not fit_plan.is_empty():
		show_fit(fit_plan)


## A reward row (issue 4269): the refit, what it does and what it changes on the left, the host's order columns (`foot`) on
## the right. No ship picture: the fleet strip above already shows the picked ship, and three rows must fit the screen.
func setup_reward(campaign, scale_k: float, module: String, ship: Dictionary, fit_plan: Dictionary) -> void:
	C = campaign
	k = scale_k
	offer = ship
	size_flags_horizontal = SIZE_EXPAND_FILL
	var wide := HBoxContainer.new()
	wide.add_theme_constant_override("separation", Kit.px(20, k))
	add_child(wide)
	beside = _column(2)
	beside.size_flags_vertical = SIZE_SHRINK_CENTER
	wide.add_child(beside)
	title = Kit.role_label(campaign.modName(module), "Shipyard list", "stock name", k, SYTheme.TEXT, Kit.medium_font())
	beside.add_child(title)
	var does := Dialog.effect(str(C.MODULES[module]["d"]), k, SYTheme.TEXT2, 17.0)
	does.name = "RefitEffect"
	beside.add_child(does)
	figures = GridContainer.new()
	figures.name = "OfferFigures"
	figures.columns = 6   # two figures to a line
	figures.add_theme_constant_override("h_separation", Kit.px(8, k))
	figures.add_theme_constant_override("v_separation", 0)
	figures.hide()
	beside.add_child(figures)
	foot = _column(0)
	foot.size_flags_horizontal = SIZE_SHRINK_END
	foot.size_flags_vertical = SIZE_SHRINK_CENTER
	wide.add_child(foot)
	if not fit_plan.is_empty():
		show_fit(fit_plan)
		for part: Label in figures.get_children():
			part.size_flags_horizontal = SIZE_SHRINK_BEGIN
			part.autowrap_mode = TextServer.AUTOWRAP_OFF


func show_fit(fit_plan: Dictionary) -> void:
	var rows := []
	var seen := {}
	for change: Dictionary in PreviewOp.fit_changes(C, fit_plan):
		var key: String = change["stat_key"]
		var same := "%s %s %s" % [key, change["old"], change["new"]]
		if seen.has(same):
			continue   # two guns of one kind change alike: say it once
		seen[same] = true
		var caption: String = FIGURE_NAMES[key]
		if C._is_chorus() and CHORUS_NAMES.has(key):
			caption = CHORUS_NAMES[key]
		rows.append(figure(key, caption, float(change["new"]), float(change["delta"]), change["is_better"], change.get("gun", "")))
	show_figures(rows.slice(0, MAX_FIGURES))
