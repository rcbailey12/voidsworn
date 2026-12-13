extends MarginContainer
## SY-A Gantry. The yard owns selection and preview display. Campaign owns every transaction.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const Podium := preload("res://ui/campaign/flagship_podium.gd")
const Portraits := preload("res://portraits/portraits.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")

const STAT_NAMES := {
	"hull": "Hull", "max_hull": "Hull capacity", "shield_pool": "Shield pool", "shield_regen": "Shield recharge",
	"armor": "Armor", "speed": "Speed", "turns": "Turns", "evasion": "Evasion", "aim": "Aim", "crit": "Critical chance",
	"weapon_damage_multiplier": "Weapon multiplier", "hangar": "Hangar", "hull_regen": "Hull repair",
	"mark": "Mark", "refit_count": "Fitted refits", "command_points": "Command points",
}
const WEAPON_NAMES := {"damage": "Damage", "shots": "Shots", "range": "Range", "optimal_range": "Optimal range", "reload": "Reload"}
const Manifest := preload("res://ui/campaign/fleet_manifest.gd")

var ui
var C
var k := 1.0
var selected := {}
var state: Dictionary
var _generation: int
var _page: Dictionary
var stock: Dictionary
var market_scroll: ScrollContainer
var inspector_scroll: ScrollContainer
var tip_dock: HBoxContainer
var repair_all: Button
var _narrow_scroll: ScrollContainer
var _roster: VBoxContainer
var _market: VBoxContainer
var _refits: VBoxContainer
var _hull_offers: Control
var _first_offer: VBoxContainer
var _inspector: VBoxContainer
var _stage: Control
var _podium: Control
var _bay_code: Label
var _bay_status: Label
var _live_stats: VBoxContainer
var _delta_stats: VBoxContainer
var _delta_caption: Label
var _meters := {}
var _preview_key := ""
var _preview_tpl := ""
var _pending_model := 0
var _compact := false


func setup(owner_ui, shared_state: Dictionary) -> void:
	ui = owner_ui
	C = ui.C
	k = ui.k
	state = shared_state
	_generation = int(state.get("generation", 0)) + 1
	state["generation"] = _generation
	_page = C.page
	stock = _page["data"]["node"]["stock"]
	theme = load("res://ui/theme/ui_f2_theme.gd").build_theme(k)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	for side in ["top", "left", "right"]:
		add_theme_constant_override("margin_" + side, px(24))
	add_theme_constant_override("margin_bottom", px(86))
	draw.connect(func(): draw_rect(Rect2(Vector2.ZERO, size), Color(Color("#0d1015"), 0.96)))
	var page := _column(10)
	add_child(page)
	var available: float = ui.get_viewport().get_visible_rect().size.x / k - 48.0
	_compact = available < 970.0
	_build_head(page)
	var layout: BoxContainer
	if _compact:
		_narrow_scroll = _scroll()
		page.add_child(_narrow_scroll)
		layout = _column(18)
		_narrow_scroll.add_child(layout)
	else:
		layout = _row(20)
		layout.size_flags_vertical = SIZE_EXPAND_FILL
		page.add_child(layout)
	var is_ch: bool = bool(C._is_chorus())
	var left := _column(9)
	left.add_child(_section("Bio-ships in your bio-fleet" if is_ch else "Ships in your fleet"))
	if not _compact:
		left.custom_minimum_size.x = px(306 if available >= 1350 else (290 if available >= 1220 else (276 if available >= 1100 else 268)))
		left.size_flags_horizontal = SIZE_FILL   # issue 3225 item 5: the rail keeps its width; the gantry takes the room
	layout.add_child(left)
	market_scroll = _scroll()
	if _compact: market_scroll.custom_minimum_size.y = px(230)
	left.add_child(market_scroll)
	var listing := _column(8)
	market_scroll.add_child(listing)
	_roster = _column(6)
	listing.add_child(_roster)
	_refits = _column(4)
	listing.add_child(_refits)
	_market = _column(7)
	listing.add_child(_market)
	_build_market()
	layout.add_child(_build_bay())
	_inspector = _column(7)
	if not _compact:
		_inspector.custom_minimum_size.x = px(482 if available >= 1450 else (408 if available >= 1220 else (376 if available >= 1100 else 326)))
		_inspector.size_flags_horizontal = SIZE_FILL
	layout.add_child(_inspector)
	var first = C._ship(str(state.get("uid", "")))
	if first == null: first = C.flagshipOf()
	if first == null and not C.RUN["fleet"].is_empty(): first = C.RUN["fleet"][0]
	if first != null: _select(first, false)
	else: _inspector.add_child(_word("No bio-ships in the bio-fleet." if is_ch else "No ships in the fleet.", GS.TEXT2))


func _build_head(page: VBoxContainer) -> void:
	var is_ch: bool = bool(C._is_chorus())
	var head := HFlowContainer.new()
	head.add_theme_constant_override("h_separation", px(24))
	head.add_theme_constant_override("v_separation", px(6))
	head.add_child(Kit.heading("Growth Cradle" if is_ch else "Shipyard", 42, k))
	var gap := Control.new()
	gap.size_flags_horizontal = SIZE_EXPAND_FILL
	head.add_child(gap)
	if C.hullKey() == "bio": head.add_child(ui._readout("Biomass", C.numstr(C.z0(C.RUN.get("bio"))), GS.TEXT, true))
	head.add_child(ui._readout("Credits", C.numstr(C.RUN["credits"]), GS.TEXT, true))
	head.add_child(ui._readout("Command points", C.numstr(C.fleetCP()) + "/" + C.numstr(C.commandCap()), GS.TEXT, true))
	page.add_child(head)
	var offers := HFlowContainer.new()
	offers.add_theme_constant_override("h_separation", px(10))
	offers.add_theme_constant_override("v_separation", px(6))
	page.add_child(offers)
	var repairs: Array = C.preview_op("repairAll")
	var hurt := repairs.any(func(row): return row["delta"] > 0)
	var rep_all_lbl: String = ("Regrow entire bio-fleet for " + _price(repairs[0], false) if hurt else "Bio-fleet fully regrown") if is_ch else ("Repair entire fleet for " + _price(repairs[0], false) if hurt else "Fleet fully repaired")
	repair_all = _campaign_button(rep_all_lbl, "repairAll")
	# issue 3225 item 6: "Fleet fully repaired" already says why it is off; the reason stays on hover
	var all := _with_reason(offers, repair_all, str(repairs[0]["disabled_reason"]), hurt)
	if hurt: _wire_preview(repair_all, "repairAll", "", -1, "Regrow bio-fleet" if is_ch else "Repair fleet", all)
	var hold := _campaign_button("Manage grafts" if is_ch else "Manage refits", "yardFleet")
	# clip_text gives the button no width of its own; without this the full-width repair button squeezes it to a blank square.
	hold.custom_minimum_size.x = Kit.medium_font().get_string_size(hold.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(44)
	offers.add_child(hold)
	var info := Kit.disclosure(page, "Growth Cradle details" if is_ch else "Shipyard details", "Shipyard list", k)
	var biomass: bool = C.hullKey() == "bio"
	if biomass:
		Kit.append_text(info, "The Chorus pay everything in biomass: regrowth, new bio-ships, Marks, grafts, upgrade tracks, protocol rerolls, and the late market.", "Shipyard list", "detail", k)
	var pm: float = C.priceMult()
	var rate: String = C.numstr(snappedf(pm, 0.0001))
	var unit: String = "biomass" if biomass else ("credit" if pm == 1.0 else "credits")
	var rank: String = _fresh_rank_words()
	var hull_word: String = "bio-ships" if is_ch else "hulls"
	var service := "Regrowth costs" if is_ch else "Repairs cost"
	var plating := "carapace" if is_ch else "hull"
	Kit.append_text(info, "%s %s %s per 2 %s, rounded up. A Mark upgrade adds 20%% %s and shields and 15%% damage. New %s come with a fresh %s." % [service, rate, unit, plating, plating, hull_word, rank], "Shipyard list", "detail", k)


const PODIUM_HOLD := &"_shipyard_podium_hold"


# The UI owns this handle across page redraws. The podium stays parented to
# the current stage, and can be freed synchronously by this separate listener.
class PodiumHold extends RefCounted:
	var podium: Control
	var ui: CanvasLayer
	var run: Dictionary
	var sector: int
	var stop: Variant

	func _stop_key() -> Variant:
		var yard: Dictionary = ui.C.page.data.node
		# Fleet returns can supply only stock. Keep those yards distinct by reference.
		var id = yard.get("id")
		if id == null: return yard
		return str(id)

	func _init(owner_ui, bay: Control) -> void:
		ui = owner_ui
		podium = bay
		run = ui.C.RUN
		sector = run.sector
		stop = _stop_key()
		ui.C.changed.connect(check_stop)
		ui.tree_exiting.connect(release)

	func check_stop() -> void:
		if ui.C.page.get("kind") != "shipyard" or not is_same(run, ui.C.RUN) \
				or sector != run.sector or not is_same(stop, _stop_key()):
			release()

	func release() -> void:
		ui.remove_meta(PODIUM_HOLD)
		if is_instance_valid(podium): podium.free()


func _build_bay() -> Control:
	var bay := _column(6)
	bay.size_flags_horizontal = SIZE_EXPAND_FILL
	var log := _row(10)
	log.add_child(_section("Growth bay" if bool(C._is_chorus()) else "Gantry"))
	var fill := Control.new()
	fill.size_flags_horizontal = SIZE_EXPAND_FILL
	log.add_child(fill)
	_bay_code = _line("", GS.TEXT2, Kit.mono_font())
	_bay_code.visible = dev_codes()   # issue 3225 item 6: the raw hull code is developer surface (RULEBOOK 9.8)
	log.add_child(_bay_code)
	bay.add_child(log)
	# issue 3763 run 2: the repair tip docks at the top of the gantry column. Its old full-width row above all three
	# columns left ~1900x280 px empty and squeezed the market and inspector scroll columns until rows were cut to slivers.
	tip_dock = HBoxContainer.new()
	tip_dock.name = "TipDock"
	tip_dock.alignment = BoxContainer.ALIGNMENT_END
	tip_dock.hide()
	bay.add_child(tip_dock)
	_stage = Control.new()
	_stage.name = "GantryBay"
	_stage.size_flags_vertical = SIZE_EXPAND_FILL
	_stage.custom_minimum_size.y = px(370) if _compact else 0
	var backing := ColorRect.new()
	backing.color = Color("#0d1218")
	backing.mouse_filter = MOUSE_FILTER_IGNORE
	backing.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage.add_child(backing)
	bay.add_child(_stage)
	# Claim the bay synchronously. The old page can be deleted before deferred model setup.
	if ui.has_meta(PODIUM_HOLD):
		var held: PodiumHold = ui.get_meta(PODIUM_HOLD)
		held.check_stop()
		if is_instance_valid(held.podium):
			_podium = held.podium
			_podium.move_gantry(_stage)
	_bay_status = _word("", GS.TEXT2)
	bay.add_child(_bay_status)
	return bay


func _select(ship: Dictionary, keep_focus: bool) -> void:
	_clear_preview(_preview_key, false)
	selected = ship
	state["uid"] = ship["uid"]
	_clear(_roster)
	var picked: Button
	for s: Dictionary in C.RUN["fleet"]:
		var row := _roster_row(s)
		_roster.add_child(row)
		if s["uid"] == ship["uid"]: picked = row.get_child(0) as Button
	if keep_focus and is_instance_valid(picked): picked.grab_focus()
	_build_inspector()
	_build_refits()
	_show_model(ship, false)


func _roster_row(ship: Dictionary) -> Control:
	var id: String = ship["uid"]
	var active: bool = id == selected["uid"]
	var full: float = C.derive(ship)["maxHp"]
	var hurt := float(ship["hp"]) < full
	var hull: Dictionary = C.HULLS[ship["tpl"]]
	var slot := MarginContainer.new()
	slot.size_flags_horizontal = SIZE_EXPAND_FILL
	var b := Kit.button("", k, "tab_active" if active else "quiet")
	b.flat = not active
	b.set_meta("yard_ship", id)
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	b.size_flags_vertical = SIZE_EXPAND_FILL
	b.custom_minimum_size.y = px(74)
	b.pressed.connect(_select.bind(ship, true))
	b.tooltip_text = "%s\n%s\n%s %s/%s" % [
		Kit.preview(ship["name"], Kit.text_cap("Tooltip", "name")[0]),
		Kit.preview("%s · Mk %s" % [hull["n"], C.roman(ship["mk"])], Kit.text_cap("Tooltip", "label")[0]),
		"Carapace" if C._is_chorus() else "Hull", C.hull_text(ship["hp"]), C.hull_text(full)]
	slot.add_child(b)
	var inset := MarginContainer.new()
	inset.size_flags_horizontal = SIZE_EXPAND_FILL
	inset.size_flags_vertical = SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		inset.add_theme_constant_override("margin_" + side, px(8))
	slot.add_child(inset)
	var line := _row(8)
	line.size_flags_horizontal = SIZE_EXPAND_FILL
	inset.add_child(line)
	line.add_child(_face(ship["cap"], 34))
	var words := _column(2)
	words.size_flags_horizontal = SIZE_EXPAND_FILL
	line.add_child(words)
	var name_line := Kit.role_label(ship["name"], "Shipyard list", "name", k, GS.MAP_EMBER if active else GS.TEXT, Kit.medium_font())
	name_line.size_flags_horizontal = SIZE_EXPAND_FILL
	words.add_child(name_line)
	var class_line := _word("%s · Mk %s" % [C.clsName(hull["cls"]), C.roman(ship["mk"])], GS.TEXT2)
	class_line.size_flags_horizontal = SIZE_EXPAND_FILL
	words.add_child(class_line)
	words.add_child(_meter(float(ship["hp"]), full, GS.HULL_LOW if hurt else GS.HULL, 3))
	if hurt:
		var pip := _line("●", GS.HULL_LOW)
		pip.size_flags_vertical = SIZE_SHRINK_CENTER
		pip.tooltip_text = "Carapace damaged" if C._is_chorus() else "Hull damaged"
		line.add_child(pip)
	_ignore_input(inset)
	return slot


func _build_inspector() -> void:
	_clear(_inspector)
	_meters.clear()
	var t: Dictionary = C.HULLS[selected["tpl"]]
	var d: Dictionary = C.derive(selected)
	var cap: Dictionary = selected["cap"]
	_inspector.add_child(Kit.role_label(str(selected["name"]).to_upper(), "Shipyard summary", "name", k, GS.TEXT, Kit.head_font(), "display"))
	_inspector.add_child(Kit.role_label(t["n"], "Shipyard summary", "class", k, GS.TEXT2))
	inspector_scroll = _scroll()
	if _compact: inspector_scroll.custom_minimum_size.y = px(370)
	_inspector.add_child(inspector_scroll)
	var details := _column(6)
	inspector_scroll.add_child(details)
	_add_meter(details, "hull", "Carapace" if C._is_chorus() else "Hull", selected["hp"], d["maxHp"], GS.HULL_LOW if selected["hp"] < d["maxHp"] else GS.HULL)
	_build_actions(details, t)
	_add_meter(details, "shield_pool", "Shield pool", d["shMax"], d["shMax"], GS.GLACIER)
	if float(selected["hp"]) < float(d["maxHp"]) and selected.get("yard_sections") is Dictionary:
		var cut := PackedStringArray()
		var recorded: Dictionary = Podium.damage_snapshot(selected, d["maxHp"])["sec"]
		for pair in [["prow", "Prow"], ["mid", "Mid"], ["eng", "Engines"]]:
			if recorded[pair[0]].get("broken") == true: cut.append(pair[1])
		if not cut.is_empty(): details.add_child(_word("Last battle damage · " + ", ".join(cut) + " lost", GS.HULL_LOW))
	if C.jt(selected.get("ripped")): details.add_child(_word("Captured prize, links ripped out.", GS.TEXT2))
	_captain(details, cap)
	_live_stats = _column(4)
	details.add_child(_live_stats)
	_add_row(_live_stats, "Command points", C.numstr(t["cp"]), GS.TEXT)
	_add_row(_live_stats, "Speed", C.numstr(d["speed"]), GS.TEXT)
	_add_row(_live_stats, "Turns", C.numstr(d["turns"]), GS.TEXT)
	var specs := Kit.disclosure(_live_stats, "Full specs", "Full specs", k)
	Manifest.append_specs(specs, C, selected, k)
	specs.add_child(_section("Fitted refits"))
	var mods: Array = selected["mods"]
	if mods.is_empty(): specs.add_child(_word("None fitted", GS.TEXT2))
	for mod in mods:
		specs.add_child(Kit.role_label(C.modName(mod), "Full specs", "refit", k, GS.TEXT))
		Kit.append_text(specs, str(C.MODULES[mod]["d"]), "Full specs", "refit_d", k)
	specs.add_child(_word("%d of %d slots used" % [mods.size(), int(C.z0(t.get("slots")))], GS.TEXT2))
	_delta_stats = _column(4)
	_delta_stats.hide()
	details.add_child(_delta_stats)
	_delta_caption = _word("", GS.TEXT2, 17, Kit.medium_font())
	_delta_caption.hide()
	_inspector.add_child(_delta_caption)
	_build_decommission()


func _captain(parent: VBoxContainer, cap: Dictionary) -> void:
	var row := _row(12)
	row.add_child(_face(cap, 76))
	var identity := _column(2)
	identity.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(identity)
	identity.add_child(Kit.role_label(str(cap["callsign"]).to_upper(), "Shipyard summary", "heading", k, GS.TEXT, Kit.head_font()))
	identity.add_child(Kit.role_label("Captain: " + str(cap["full_name"]), "Shipyard summary", "captain", k, GS.TEXT2))
	var details := Kit.disclosure(identity, "Captain details", "Shipyard summary", k)
	details.add_child(_word("%s %s" % [C.rankName(cap), cap["full_name"]], GS.TEXT2))
	var rank := int(cap["rank"])
	var xp := float(cap["xp"])
	var next: float = C.RANK_XP[rank + 1] if rank + 1 < C.RANK_XP.size() else 0.0
	details.add_child(_word("XP %s / %s" % [C.numstr(xp), C.numstr(next)] if next > 0 else "%s XP · Highest rank" % C.numstr(xp), GS.TEXT2))
	if next > 0:
		var start: float = C.RANK_XP[rank]
		details.add_child(_meter(xp - start, next - start, GS.VERD, 3))
	var trait_line: String = str(cap["trait_line"])
	if not trait_line.is_empty(): Kit.append_text(details, trait_line, "Shipyard summary", "detail", k)
	for perk in cap["perks"]:
		Kit.append_text(details, str(C.PERKS[perk]["n"]) + ". " + str(C.PERKS[perk]["d"]), "Shipyard summary", "detail", k)
	if C.jt(cap["pending"]):
		identity.add_child(_campaign_button("Choose promotion perk", "promote", selected["uid"]))
	parent.add_child(row)


func _build_actions(actions: VBoxContainer, hull: Dictionary) -> void:
	var uid: String = selected["uid"]
	var repairs: Array = C.preview_op("repair", uid)
	var mark: Dictionary = ui._preview_row(C.preview_op("upgradeMk", uid), "mark")
	var mark_label: String = "Mk " + C.roman(mark["new"]) + " for " + _price(mark, false) if mark["old"] < 3 else "Max Mark"
	var repair_label: String = ui._yard_repair_label(repairs, " biomass" if repairs[0]["currency"] == "bio" else "")
	var b := _campaign_button(repair_label, "repair", uid)
	var item := _with_reason(actions, b, str(repairs[0]["disabled_reason"]), repair_label not in ["Fully repaired", "Fully regrown"])
	_wire_preview(b, "repair", uid, -1, "Regrow" if C._is_chorus() else "Repair", item)
	_add_row(actions, "Mark", C.roman(selected["mk"]), GS.TEXT)
	b = _campaign_button(mark_label, "upgradeMk", uid)
	item = _with_reason(actions, b, str(mark["disabled_reason"]))
	_wire_preview(b, "upgradeMk", uid, -1, mark_label, item)
	var fit: Array = []
	for i in C.RUN["inventory"].size():
		if C.preview_op("refit", uid, i)[0]["disabled_reason"].is_empty(): fit.append(i)
	var is_ch: bool = bool(C._is_chorus())
	var refit_reason := "The hold is empty." if C.RUN["inventory"].is_empty() else (("No compatible graft." if is_ch else "No compatible refit.") if fit.is_empty() else "")
	_add_row(actions, "Graft slots" if is_ch else "Refit slots", "%d / %d" % [selected.mods.size(), int(C.z0(hull.get("slots")))], GS.TEXT)
	b = Kit.button("Graft" if is_ch else "Refit", k, "quiet", func(): _go_to(_refits), 17)
	b.disabled = not refit_reason.is_empty()
	item = _with_reason(actions, b, refit_reason)
	if fit.size() == 1: _wire_preview(b, "refit", uid, fit[0], ("Graft " if is_ch else "Fit ") + C.modName(C.RUN["inventory"][fit[0]]), item)

func _build_decommission() -> void:
	var uid: String = selected["uid"]
	var is_ch: bool = C._is_chorus()
	# issue 3763 run 2: no spacer above the rule; the column's own gap is enough and the inspector keeps the room
	_inspector.add_child(HSeparator.new())
	var cash := _price({"cost": C.sellValue(selected), "currency": C.hullKey()})
	var b := _campaign_button(("Reabsorb · +" if is_ch else "Decommission · +") + cash, "sellShip", uid)
	var apart := _with_reason(_inspector, b, ("Keep at least one bio-ship." if is_ch else "Keep at least one ship.") if b.disabled else "")
	apart.name = "ApartRow"


func _build_refits() -> void:
	_clear(_refits)
	if C.RUN["inventory"].is_empty(): return
	var is_ch: bool = bool(C._is_chorus())
	_refits.add_child(_section("Grafts in hold" if is_ch else "Refits in hold"))
	var uid: String = selected["uid"]
	for i in C.RUN["inventory"].size():
		var mod: String = C.RUN["inventory"][i]
		var name: String = ("Graft " if is_ch else "Fit ") + C.modName(mod)
		var rows: Array = C.preview_op("refit", uid, i)
		var b := _campaign_button(name, "equip", "%d:%s" % [i, uid], mod)
		b.disabled = not str(rows[0]["disabled_reason"]).is_empty()
		b.tooltip_text = str(C.MODULES[mod]["d"])
		var item := _with_reason(_refits, b, str(rows[0]["disabled_reason"]))
		_wire_preview(b, "refit", uid, i, name, item)


func _build_market() -> void:
	var is_ch: bool = bool(C._is_chorus())
	if stock.get("late") is Dictionary:
		_market.add_child(_section("Late market"))
		for o: Dictionary in C.lateShopOffers():
			var relic: bool = o["kind"] == "relic"
			var title: String = C.relicName(o["r"]) if relic else "Command expansion"
			_market.add_child(_word(title, GS.TEXT, 18, Kit.medium_font()))
			_market.add_child(_word(C.relicText(o["r"]) if relic else "+1 command point for the rest of the run.", GS.TEXT2))
			if C.jt(o["done"]): _market.add_child(_word("Grown" if is_ch else "Bought", GS.TEXT2))
			elif C.jt(o.get("full")): _market.add_child(_word("Already at the limit", GS.TEXT2))
			else: _with_reason(_market, _campaign_button(("Grow for " if is_ch else "Buy for ") + C.numstr(o["cost"]) + C.shopWord(o["cost"]), "lateBuy", o["id"]), "" if o["ok"] else "Not enough funds.")
	_hull_offers = _section("Bio-ships to grow" if is_ch else "Hulls for sale")
	_market.add_child(_hull_offers)
	_build_hull_link(is_ch)
	for h: String in stock["hulls"]: _hull_for_sale(h, false)
	var captured := _captured()
	if not captured.is_empty():
		_market.add_child(_section("Captured hulls"))
		_market.add_child(_word("Links ripped out. No synchronized fire or Archive restore.", GS.TEXT2))
	for h: String in captured: _hull_for_sale(h, true)
	var cores: Array = C.or_(C.RUN.get("cores"), [])
	if not cores.is_empty():
		_market.add_child(_section("Recovered mind-stamps"))
		_market.add_child(_word("Each mind-stamp rebuilds its ship at Mk I, full hull, no refits.", GS.TEXT2))
	for i in cores.size():
		_market.add_child(_word(str(C.HULLS[cores[i]]["n"]), GS.TEXT, 18, Kit.medium_font()))
		ui._hull_summary(_market, C.incoming_ship(cores[i]), "core:" + str(i))
		var b := _campaign_button("Rebuild for " + C.numstr(C.coreCost(cores[i])) + " credits", "restoreCore", i, cores[i])
		var reason := "Not enough credits." if float(C.RUN["credits"]) < float(C.coreCost(cores[i])) else "Not enough command points."
		_with_reason(_market, b, reason if b.disabled else "")
	_market.add_child(_section("Grafts for sale" if is_ch else "Refits for sale"))
	for i in stock["mods"].size():
		var mod: String = stock["mods"][i]
		_market.add_child(_word(C.modName(mod), GS.TEXT, 18, Kit.medium_font()))
		_market.add_child(_word(str(C.MODULES[mod]["d"]), GS.TEXT2))
		if C._has_num(stock["sold"], i): _market.add_child(_word("Grafted" if is_ch else "Bought", GS.TEXT2))
		else:
			var quote: Dictionary = C.preview_op("buyMod", "", i)[0]
			_with_reason(_market, _campaign_button(("Graft for " if is_ch else "Buy for ") + _price(quote), "buyMod", i, mod), str(quote["disabled_reason"]))
	_market.add_child(_section("Class grafts" if is_ch else "Class refits"))
	_market.add_child(_word("A class graft upgrades every bio-ship of that class you own now or later. +6% carapace and +6% damage per level." if is_ch else "A class refit upgrades every ship of that class you own now or later. +6% hull and +6% damage per level.", GS.TEXT2))
	for cls in C.fleetClasses():
		var lv := int(C.classTrack(cls))
		var mx := int(C.CLASS_TRACK_MAX)
		var price: float = C.classTrackCost(cls)
		var desc: String = C.clsName(cls) + " " + "●".repeat(lv) + "○".repeat(mx - lv)
		var b := _campaign_button(desc + (" (full)" if lv >= mx else " for " + C.numstr(price) + C.shopWord(price)), "buyTrack", cls)
		_with_reason(_market, b, ("Maximum refit level." if lv >= mx else "Not enough funds.") if b.disabled else "")


func _build_hull_link(is_ch: bool) -> void:
	var b := Kit.button("Grow bio-ship" if is_ch else "New hull", k, "quiet", _inspect_stock, 17)
	var hulls: Array = stock["hulls"] + _captured()
	b.disabled = hulls.is_empty()
	var item := _with_reason(_market, b, ("No bio-ships in stock." if is_ch else "No hulls in stock.") if b.disabled else "")
	if hulls.size() == 1:
		_wire_preview(b, "buyHull", hulls[0], -1, C.HULLS[hulls[0]]["n"], item)

func _inspect_stock() -> void:
	if not is_instance_valid(_first_offer): return
	var button := _market.get_child(_first_offer.get_index() - 1) as Button
	if button == null: return
	_first_offer.show()
	button.set_pressed_no_signal(true)
	_go_to(button)
	button.grab_focus()

func _hull_for_sale(tpl: String, captured: bool) -> void:
	var hull: Dictionary = C.HULLS[tpl]
	var offer := PreviewOp.plan(C, "buyHull", tpl, -1)
	var quote: Dictionary = offer["rows"][0]
	var name: String = hull["n"]
	_market.add_child(Kit.role_label(name, "Shipyard list", "stock name", k, GS.TEXT, Kit.medium_font()))
	var points: float = hull["cp"]
	_market.add_child(Kit.role_label("%s · %s command point%s" % [C.clsName(hull["cls"]), C.numstr(points), "" if points == 1 else "s"], "Shipyard list", "stats", k, GS.TEXT2))
	var summary := Kit.disclosure(_market, "Offer details", "Shipyard list", k)
	if _first_offer == null: _first_offer = summary
	if C.jt(hull.get("variant")):
		Kit.append_text(summary, str(C.HULL_VARIANTS[hull["variant"]]["d"]), "Shipyard list", "detail", k)
	ui._hull_summary(summary, offer["ship"], ("cap:" if captured else "yard:") + tpl)
	var b := _campaign_button(("Grow for " if bool(C._is_chorus()) else "Buy for ") + _price(quote), "buyHull", tpl)
	var item := _with_reason(_market, b, str(quote["disabled_reason"]))
	_wire_preview(b, "buyHull", tpl, -1, name, item)


# issue 3786: a bought hull's captain belongs to the hull's own faction (campaign.gd incoming_ship), not the run's.
# Name that rank 0 title when every hull on sale shares it; otherwise say it without a title.
func _fresh_rank_words() -> String:
	var titles := {}
	for h in stock.get("hulls", []) + _captured() + C.or_(C.RUN.get("cores"), []):
		titles[str(C.CAPTAINS[C.factionOfTpl(h)]["ranks"][0]).to_lower()] = true
	if titles.is_empty(): return str(C.CAPTAINS[C.RUN["fac"]]["ranks"][0]).to_lower()
	if titles.size() == 1: return str(titles.keys()[0])
	return "captain at their own faction's first rank"


func _captured() -> Array:
	return stock["cap"] if stock.get("cap") is Array else []


func _wire_preview(button: Button, action: String, key: String, slot: int, label: String, item: Control) -> void:
	var id := "%s:%s:%s:%s" % [action, key, slot, button.get_instance_id()]
	var show := _preview.bind(id, action, key, slot, label)
	var hide := _clear_preview.bind(id)
	item.mouse_entered.connect(show)
	item.mouse_exited.connect(hide)
	button.mouse_entered.connect(show)
	button.mouse_exited.connect(func():
		if not item.get_global_rect().has_point(item.get_global_mouse_position()): hide.call())
	button.focus_entered.connect(show)
	button.focus_exited.connect(hide)
	button.set_meta("yard_preview", id)


func _preview(id: String, action: String, key: String, slot: int, label: String) -> void:
	if selected.is_empty() or not is_instance_valid(_delta_stats) or C.modal_d != null: return
	if _preview_key == id: return
	_reset_meters()
	_preview_key = id
	var plan := PreviewOp.plan(C, action, key, slot)
	var changes: Array = plan["rows"].filter(func(r): return not is_zero_approx(float(r["delta"])))
	_clear(_delta_stats)
	_delta_stats.add_child(_section("Preview"))
	var emphasis: Dictionary = {}
	for row: Dictionary in changes:
		if emphasis.is_empty(): emphasis = row
		var name := _stat_name(row, plan)
		var val := _change_text(row)
		var rendered := _word(name + " " + val, GS.VERD if row["is_better"] else GS.BLOOD, 17, Kit.mono_font())
		rendered.set_meta("preview_row", row.duplicate())
		_delta_stats.add_child(rendered)
	if changes.is_empty(): _delta_stats.add_child(_word("No stats change.", GS.TEXT2))
	_live_stats.hide()
	_delta_stats.show()
	_delta_caption.text = "Preview · %s" % label
	if not emphasis.is_empty():
		_delta_caption.text = _stat_name(emphasis, plan) + " " + _change_text(emphasis)
		_delta_caption.add_theme_color_override("font_color", GS.VERD if emphasis["is_better"] else GS.BLOOD)
	else: _delta_caption.add_theme_color_override("font_color", GS.TEXT2)
	_delta_caption.show()
	var uid: String = selected["uid"]
	var for_ship: Array = changes.filter(func(r): return r["ship_uid"] == uid or action == "buyHull")
	var projected_full: float = _meters["hull"].get_meta("full")
	for row: Dictionary in for_ship:
		if row["stat_key"] == "max_hull": projected_full = row["new"]
	for row: Dictionary in for_ship:
		var stat: String = row["stat_key"]
		if _meters.has(stat):
			var meter: Control = _meters[stat]
			meter.set_meta("next", row["new"])
			meter.set_meta("denom", maxf(float(meter.get_meta("full")), projected_full if stat == "hull" else float(row["new"])))
			meter.queue_redraw()
	_pending_model += 1
	if action == "buyHull" and is_inside_tree():
		if is_instance_valid(_podium): _podium.preview_repair()
		_preview_model_after(_pending_model, plan["ship"])
	else:
		if not _preview_tpl.is_empty(): _show_model(selected, false)
		if is_instance_valid(_podium):
			var projected: Dictionary = {}
			if action in ["repair", "repairAll"] and plan["reason"].is_empty():
				for entry: Dictionary in plan["entries"]:
					if entry["after"]["uid"] == uid:
						projected = entry["after"]
						break
			_podium.preview_repair(projected)


func _preview_model_after(ticket: int, ship: Dictionary) -> void:
	await get_tree().create_timer(0.18).timeout
	if ticket == _pending_model and is_inside_tree() and not is_queued_for_deletion() and C.modal_d == null: _show_model(ship, true)


func _clear_preview(id: String, restore := true) -> void:
	if id.is_empty() or id != _preview_key: return
	_preview_key = ""
	_pending_model += 1
	_delta_caption.hide()
	_delta_stats.hide()
	_live_stats.show()
	_reset_meters()
	if not restore:
		_preview_tpl = ""
		return
	if not _preview_tpl.is_empty(): _show_model(selected, false)
	elif is_instance_valid(_podium): _podium.preview_repair()


func _reset_meters() -> void:
	for meter: Control in _meters.values():
		if meter.has_meta("next"): meter.remove_meta("next")
		if meter.has_meta("denom"): meter.remove_meta("denom")
		meter.queue_redraw()


func _show_model(ship: Dictionary, candidate: bool) -> void:
	if C.page.get("kind") != "shipyard" or is_queued_for_deletion(): return
	_preview_tpl = str(ship["tpl"]) if candidate else ""
	if not _stage.is_inside_tree():
		# ShipView's fitted mesh transforms are valid only after the bay has entered the tree.
		_show_initial_model.call_deferred(ship, candidate)
		return
	if not is_instance_valid(_podium):
		_podium = Podium.new()
		_podium.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_stage.add_child(_podium)
		ui.set_meta(PODIUM_HOLD, PodiumHold.new(ui, _podium))
	_podium.modulate = Color(0.81, 0.9, 1.0) if candidate else Color.WHITE
	_podium.show_gantry_ship(C, ship, GS.TEXT2, ui._reduce_motion(), candidate)
	_bay_code.text = _podium.code
	_bay_status.text = ("Offer preview · " if candidate else "") + ("Drag to orbit" if _podium.installed else "Model unavailable")


func _show_initial_model(ship: Dictionary, candidate: bool) -> void:
	if is_inside_tree() and not is_queued_for_deletion(): _show_model(ship, candidate)


func _stat_name(row: Dictionary, plan: Dictionary) -> String:
	var key: String = row["stat_key"]
	if key.begins_with("weapon."):
		var parts := key.split(".")
		var guns: Array = C.derive(plan["ship"])["weapons"]
		return "%s · %s" % [guns[int(parts[1])]["n"], WEAPON_NAMES[parts[2]]]
	if plan["action"] == "repairAll":
		var ship = C._ship(row["ship_uid"])
		if ship != null and ship["uid"] != selected["uid"]: return ("%s carapace" if C._is_chorus() else "%s hull") % ship["name"]
	if C._is_chorus() and key in ["hull", "max_hull", "hull_regen"]:
		return {"hull": "Carapace", "max_hull": "Carapace capacity", "hull_regen": "Regrowth"}[key]
	return STAT_NAMES.get(key, key.capitalize())


func _change_text(row: Dictionary) -> String:
	var stat: String = row["stat_key"]
	return "%s to %s (%s%s)" % [_fmt(stat, row["old"]), _fmt(stat, row["new"]), "+" if row["delta"] > 0 else "", _fmt(stat, row["delta"])]


func _fmt(stat: String, value: float) -> String:
	if stat in ["armor", "crit"]: return C.pct(value)
	return C.numstr(snappedf(value, 0.01))


func _price(row: Dictionary, with_credits := true) -> String:
	var purse: String = row["currency"]
	return C.numstr(row["cost"]) + (" biomass" if purse == "bio" else (" credits" if purse == "credits" and with_credits else ""))


func _campaign_button(text: String, action: String, arg = "", expected_item := "") -> Button:
	var b := Button.new()
	b.text = text
	# Validate first so the kit plays the result of this press, even on a stale offer.
	b.pressed.connect(_activate.bind(b, _generation, action, arg, expected_item))
	Kit.style_button(b, k, "destructive" if action == "sellShip" else ui.cue_role(action, "quiet"), 17)
	if action == "sellShip": Kit.wire_sound(b, ui.cue_role(action, "quiet"))
	Kit.set_text_role(b, "Shipyard list", "action", k, "hint")
	var found: Array = ui._find(C.page["acts"], action, arg)
	b.disabled = found.is_empty() or found[2] == 0
	ui.press_tag(b, action, arg)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	b.tooltip_text = text
	return b


func _disabled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		Kit.play("ui_cancel")


func _matches_slot(action: String, arg, expected_item: String) -> bool:
	var items: Variant
	match action:
		"restoreCore": items = C.RUN.get("cores")
		"equip": items = C.RUN.get("inventory")
		"buyMod": items = C.page["data"]["node"]["stock"].get("mods")
		_: return true
	var index := int(str(arg).get_slice(":", 0))
	return items is Array and index >= 0 and index < items.size() and items[index] == expected_item


func _activate(button: Button, generation: int, action: String, arg, expected_item: String) -> void:
	var valid: bool = not button.disabled and button.is_inside_tree() and generation == state["generation"] \
		and C.page.get("kind") == "shipyard" and C.modal_d == null and is_same(C.page, _page) \
		and _matches_slot(action, arg, expected_item)
	Kit.wire_sound(button, ui.cue_role(action, "quiet") if valid else "back")
	if not valid:
		return
	# Consume the whole build before dispatch. Campaign changes immediately, UI redraws next frame.
	state["generation"] += 1
	var count: int = C.RUN["fleet"].size()
	ui._campaign_action(action, arg)
	if action == "buyHull" and C.RUN["fleet"].size() > count:
		state["uid"] = C.RUN["fleet"].back()["uid"]


# The hull code beside the gantry is developer surface: shown only with --dev on the command line.
static func dev_codes() -> bool:
	return "--dev" in OS.get_cmdline_user_args()


# A disabled reason prints once per group (the buttons under one section heading); the repeats keep it on hover.
# show_line false keeps it on hover only, for a button whose own words already say it (issue 3225 item 6).
func _with_reason(parent: Container, button: Button, reason: String, show_line := true) -> VBoxContainer:
	# Disabled buttons get pointer input but never emit the kit's pressed signal.
	if button.disabled:
		button.gui_input.connect(_disabled_input)
	var item := _column(1)
	if parent is HFlowContainer:
		# the button's own padding is about 44 px (as "Manage refits" measures it), so the label never wraps in its own box
		item.custom_minimum_size.x = minf(px(310), Kit.medium_font().get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(44))
		item.size_flags_horizontal = SIZE_FILL   # issue 3225 item 5: a flow row never stretches one button across the screen
	else: item.size_flags_horizontal = SIZE_EXPAND_FILL
	if not reason.is_empty():
		var said: Dictionary = _said_in(parent)
		if show_line and not said.has(reason):
			var why := Kit.role_label(reason, "Shipyard list", "hint", k, GS.TEXT2)
			if parent is HFlowContainer:   # a short reason stays on one line over its button
				item.custom_minimum_size.x = minf(px(310), maxf(item.custom_minimum_size.x, Kit.body_font().get_string_size(reason, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(4)))
			item.add_child(why)
			said[reason] = true
		button.tooltip_text = button.text + "\n" + reason
		if reason in ["Not enough credits.", "Not enough biomass.", "Not enough funds."]:
			button.add_theme_color_override("font_disabled_color", GS.BLOOD)
	item.add_child(button)
	parent.add_child(item)
	return item


# The reasons already printed in this parent since its last section heading.
func _said_in(parent: Container) -> Dictionary:
	var group: Node = parent
	for i in range(parent.get_child_count() - 1, -1, -1):
		if parent.get_child(i).has_meta("yard_section"):
			group = parent.get_child(i)
			break
	if not group.has_meta("yard_said"):
		group.set_meta("yard_said", {})
	return group.get_meta("yard_said")


func _go_to(target: Control) -> void:
	if not is_instance_valid(target): return
	if _narrow_scroll != null: _narrow_scroll.ensure_control_visible(market_scroll)
	market_scroll.ensure_control_visible(target)


func _add_meter(parent: VBoxContainer, key: String, label: String, value: float, full: float, tint: Color) -> void:
	_add_row(parent, label, "%s / %s" % [C.hull_text(value), C.hull_text(full)] if key == "hull" else C.numstr(value), tint)
	var meter := _meter(value, full, tint, 6)
	meter.set_meta("yard_meter", key)
	meter.set_meta("full", full)
	_meters[key] = meter
	parent.add_child(meter)


func _add_row(parent: VBoxContainer, label: String, value: String, tint: Color) -> void:
	var row := _row(6)
	var word := Kit.role_label(label, "Shipyard summary", "stat label", k, GS.TEXT2, GS.medium(), "hint")
	word.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(word)
	var figure := Kit.role_label(value, "Shipyard summary", "number", k, tint, Kit.mono_font())
	figure.autowrap_mode = TextServer.AUTOWRAP_OFF
	row.add_child(figure)
	parent.add_child(row)


func _meter(value: float, full: float, tint: Color, height: float) -> Control:
	var bar := Control.new()
	bar.mouse_filter = MOUSE_FILTER_IGNORE
	bar.custom_minimum_size.y = px(height)
	bar.draw.connect(func():
		var denom := maxf(float(bar.get_meta("denom")) if bar.has_meta("denom") else full, 1.0)
		var old := clampf(value / denom, 0.0, 1.0) * bar.size.x
		bar.draw_rect(Rect2(Vector2.ZERO, bar.size), GS.BAR_TRACK)
		if old > 0.0: bar.draw_rect(Rect2(0, 0, old, bar.size.y), tint)
		if bar.has_meta("next"):
			var next := clampf(float(bar.get_meta("next")) / denom, 0.0, 1.0) * bar.size.x
			if next > old: bar.draw_rect(Rect2(old, 0, next - old, bar.size.y), Color(GS.VERD, 0.7))
			elif next < old:
				bar.draw_rect(Rect2(next, 0, old - next, bar.size.y), Color(GS.BLOOD, 0.5))
				var x := next
				while x < old:
					var run := minf(bar.size.y, old - x)
					bar.draw_line(Vector2(x, bar.size.y), Vector2(x + run, bar.size.y - run), GS.BLOOD)
					x += px(5))
	return bar


func _face(cap: Dictionary, side: float) -> Control:
	var texture := Portraits.captain_face(str(cap["portrait_id"]))
	if texture == null: texture = Portraits.faction_crest(str(cap["fac"]))
	var face := TextureRect.new()
	face.texture = texture
	face.custom_minimum_size = Vector2.ONE * px(side)
	face.size_flags_vertical = SIZE_SHRINK_BEGIN
	face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	face.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	face.mouse_filter = MOUSE_FILTER_IGNORE
	return face


func _word(value: String, tint: Color, size_px := 17, face: Font = null) -> Label:
	return Kit.label(value, size_px, k, tint, face, true, 58)


func _line(value: String, tint: Color, face: Font = null, trim := false) -> Label:
	var label := Kit.label(value, 17, k, tint, face, false)
	if trim: label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return label


func _section(value: String) -> Control:
	var c: Control = Kit.section(value, k)
	if value.length() > 14 and c.get_child_count() > 0 and c.get_child(0) is Label:
		var head := c.get_child(0) as Label
		head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		head.size_flags_horizontal = SIZE_EXPAND_FILL
	c.set_meta("yard_section", true)
	return c


func _row(gap: float) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", px(gap))
	return row


func _column(gap: float) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", px(gap))
	return col


func _scroll() -> ScrollContainer:
	var sc := ScrollContainer.new()
	sc.follow_focus = true
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = SIZE_EXPAND_FILL
	sc.follow_focus = true
	return sc


func _clear(box: Node) -> void:
	if box.has_meta("yard_said"): box.remove_meta("yard_said")
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()


func _ignore_input(node: Control) -> void:
	node.mouse_filter = MOUSE_FILTER_IGNORE
	for child: Control in node.get_children(): _ignore_input(child)


func px(value: float) -> int:
	return Kit.px(value, k)
