extends RefCounted
## The broker's read-only FACTION CATALOG (issue 4269, Ryan's pick 2A): every released hull this faction's yards can sell
## that is not on this shelf, and why, folded under one quiet line so the offers you can buy lead (issue 4299). It reads
## the tables, the unlocks and the shelf it is handed. It never rolls stock, so the yard's random stream stays as it was
## (campaign.gd shipyardStock, which decides the shelf, is not called here).
## An unreleased hull never appears, in a row or in the count.

const HullAvailability := preload("res://rules/hull_availability.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Dialog := preload("res://ui/campaign/t3_dialog.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")

# The six standard hulls a yard draws from, each with the unlock it needs, cheapest first (campaign.gd shipyardStock).
# Every faction sells its own nearest hull for each one (campaign.gd equivHull).
const STANDARD := [["warden", ""], ["harrow", ""], ["penitent", ""], ["reliquary", "u_carrier"], ["cathedral", "u_battleship"],
	["ascendant", "u_dread"]]
const ALWAYS := ["i_song"]       # the Glasswright prism joins their draw whatever the mapping gives
const POD := "b_brood"           # the Chorus carrier pod: a fleet that flies one is offered a second, unlocked or not
const POD_CP := 10

const STOCKED := &"stocked"
const ELSEWHERE := &"elsewhere"  # open to this faction, but not on this shelf
const LOCKED := &"locked"


## [{"id", "state", "unlock" (its name in Progression), "cost" (renown), "story" (true: earned, never bought)}], hulls by
## roster order with each hull's variants after it.
static func entries(C, stocked: Array) -> Array:
	var fac: String = C.RUN["fac"]
	var needs := {}   # hull -> the unlock that puts it on a shelf, "" when it needs none
	for pair in STANDARD:
		var hull: String = C.equivHull(pair[0], fac)
		if not needs.has(hull):
			needs[hull] = pair[1]
		elif needs[hull] != "" and C.legacyHullOn(pair[1]):
			needs[hull] = pair[1]   # any of its unlocks opens it
	var pool: Array = C.FACTIONS[fac]["roster"].duplicate()
	for hull in needs:
		if not pool.has(hull):
			pool.append(hull)
	var out := []
	for hull: String in HullAvailability.released_roster(pool, C.HULLS):
		var unlock: String = "" if hull in ALWAYS else needs.get(hull, "")
		var open: bool = unlock == "" or C.legacyHullOn(unlock) or (hull == POD and _second_pod(C))
		var gate := {} if open else {"unlock": str(C.LEGACY[unlock]["n"]), "cost": float(C.LEGACY[unlock]["cost"]), "story": false}
		out.append(_entry(hull, stocked, gate))
		for vid: String in HullAvailability.released_roster(C.HULL_VARIANTS.keys(), C.HULLS):
			var variant: Dictionary = C.HULL_VARIANTS[vid]
			if variant["base"] != hull:
				continue
			var own := gate   # an owned variant still waits for its hull
			if not C.variantOwned(vid):
				own = {"unlock": str(variant["n"]), "cost": float(variant["cost"]), "story": C.jt(variant.get("arc"))}
			out.append(_entry(vid, stocked, own))
	return out


static func _second_pod(C) -> bool:
	return C.RUN["fac"] == "chorus" and C.commandCap() >= POD_CP and C.RUN["fleet"].any(func(ship): return ship["tpl"] == POD)


static func _entry(id: String, stocked: Array, gate: Dictionary) -> Dictionary:
	var state := STOCKED if stocked.has(id) else (ELSEWHERE if gate.is_empty() else LOCKED)
	return {"id": id, "state": state, "unlock": gate.get("unlock", ""), "cost": gate.get("cost", 0.0), "story": gate.get("story", false)}


## Under the offers: "Faction Catalog (4)", folded, with a plain row for each hull not on this shelf, or one closing line
## when they all are. memory: the yard's page state, so a redraw after a purchase keeps the list as the player left it.
static func build(C, stocked: Array, k: float, memory := {}) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = "FactionCatalog"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", T3.px(6, k))
	var all := entries(C, stocked)
	var absent := all.filter(func(e): return e["state"] != STOCKED)
	if absent.is_empty():
		var line := Kit.label(full_shelf_words(C, all.size()), 17, k, SYTheme.TEXT2, null, true, 80)
		line.name = "CatalogFull"
		box.add_child(line)
		return box
	var rows := Dialog.fold(box, "Faction Catalog (%d)" % absent.size(), "Shipyard list", k)
	rows.name = "CatalogRows"
	rows.add_theme_constant_override("separation", T3.px(8, k))
	var toggle := box.get_child(0) as Button
	toggle.name = "CatalogToggle"
	toggle.tooltip_text = "See which bio-ships to unlock or grow elsewhere." if C._is_chorus() else "See which hulls to unlock or buy elsewhere."
	for e: Dictionary in absent:
		rows.add_child(_row(C, e, k))
	rows.visible = bool(memory.get("catalog_open", false))
	toggle.set_pressed_no_signal(rows.visible)
	toggle.pressed.connect(func(): memory["catalog_open"] = rows.visible)
	return box


static func full_shelf_words(C, count: int) -> String:
	var offer := "This cradle grows all %d %s bio-ships." if C._is_chorus() else "This yard offers all %d %s hulls."
	return offer % [count, _short_name(C)]


## Why a hull is not on this shelf: [its state, what changes it].
static func words(C, e: Dictionary) -> Array:
	if e["state"] == ELSEWHERE:
		return ["Other growth cradles" if C._is_chorus() else "Other shipyards", ""]
	if e["story"]:
		return ["Locked", "Finish the %s story" % _short_name(C)]   # as Progression says it
	var what: String = "" if e["unlock"] == str(C.HULLS[e["id"]]["n"]) else e["unlock"] + " "   # a variant's unlock is its own name
	return ["Locked", "Unlock %sfor %s renown" % [what, C.numstr(e["cost"])]]


static func _short_name(C) -> String:
	return SYTheme.faction_display_name(C, C.RUN["fac"]).trim_prefix("The ")


# A plain row: nothing here is an order, so it takes no frame, no button art, no focus and no hover light.
static func _row(C, e: Dictionary, k: float) -> Control:
	var hull: Dictionary = C.HULLS[e["id"]]
	var said := words(C, e)
	var slot := MarginContainer.new()
	slot.name = "Catalog_" + str(e["id"])
	slot.set_meta("catalog", e)
	slot.mouse_filter = Control.MOUSE_FILTER_PASS
	slot.tooltip_text = str(C.HULL_VARIANTS[e["id"]]["d"]) if C.HULL_VARIANTS.has(e["id"]) else ""
	slot.add_theme_constant_override("margin_right", T3.px(4, k))
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 0)
	slot.add_child(column)
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_theme_constant_override("separation", T3.px(10, k))
	column.add_child(top)
	var name_label := Kit.label(str(hull["n"]), 17, k, SYTheme.TEXT2, Kit.medium_font(), true, 80)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	top.add_child(name_label)
	var state := Kit.label(said[0], 17, k, SYTheme.TEXT2 if e["state"] == LOCKED else T3.colour(&"text_dim"), null, false)
	state.name = "CatalogState"
	state.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	top.add_child(state)
	var details := "%s%s (%s CP)" % [C.clsName(hull["cls"]), " variant" if C.HULL_VARIANTS.has(e["id"]) else "", C.numstr(hull["cp"])]
	if said[1] != "":
		details += "  " + str(said[1])
	var about := Kit.label(details, 17, k, T3.colour(&"text_dim"), null, true, 90)
	about.name = "CatalogWhy"
	column.add_child(about)
	return slot
