extends "res://ui/campaign/ship_offer_card.gd"
## A refit as a wide offer row (issue 4158): the ship it goes on, what the refit does, and what it changes on that ship.
## The figures come from a PreviewOp plan ("buyFitMod" for a market refit, "refit" for one in the hold), including
## standing weapon-class and arc damage multipliers in Volley, so the row shows exactly what the fit will do with no bay
## or bench required.

const FIGURE_NAMES := {"max_hull": "Max hull", "shield_pool": "Shield", "volley": "Volley", "speed": "Speed", "armor": "Armor",
	"shield_regen": "Shield recharge", "turns": "Turns", "evasion": "Evasion", "aim": "Aim", "crit": "Critical chance",
	"hangar": "Hangar", "hull_regen": "Hull repair", "reload": "Reload", "range": "Range"}
const CHORUS_NAMES := {"max_hull": "Max carapace", "hull_regen": "Regrowth"}
const MAX_FIGURES := 4


## ship: the owned ship the refit is for. fit_plan: {} when there is nothing to project (already sold).
func setup_refit(campaign, scale_k: float, module: String, ship: Dictionary, fit_plan: Dictionary, yard_theme: SYTheme,
		art: Dictionary) -> void:
	_build(campaign, scale_k, ship, T3.title_case(campaign.modName(module)), "", yard_theme, art)
	_well.tooltip_text = str(ship["name"])
	_well.mouse_filter = MOUSE_FILTER_PASS
	var words := add_words(str(C.MODULES[module]["d"]), SYTheme.TEXT2, beside)
	beside.move_child(words, 0)
	if not fit_plan.is_empty():
		show_fit(fit_plan)


## Only what a refit changes on one ship, two figures to a line, for a card that already names the refit (refit_pick.gd).
func setup_changes(campaign, scale_k: float, ship: Dictionary, fit_plan: Dictionary) -> void:
	C = campaign
	k = scale_k
	offer = ship
	size_flags_horizontal = SIZE_EXPAND_FILL
	mouse_filter = MOUSE_FILTER_IGNORE
	figures = GridContainer.new()
	figures.name = "OfferFigures"
	figures.columns = 6
	figures.mouse_filter = MOUSE_FILTER_IGNORE
	figures.add_theme_constant_override("h_separation", Kit.px(8, k))
	figures.add_theme_constant_override("v_separation", 0)
	add_child(figures)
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
