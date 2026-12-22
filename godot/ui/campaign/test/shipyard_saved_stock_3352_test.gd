extends SceneTree
# Issue 3352 run 3 (Artoo REQUEST CHANGES on PR 3357, Dec 11): a saved yard whose stock names a hull id that no longer
# exists must not look released. HullAvailability.released_roster drops it once, for every caller, and keeps the valid
# offer. Opens the R6 shipyard on a loaded stop with one valid and one missing id in both "hulls" and "cap", checks the
# screen builds, the valid offer is on the Hull Broker tab with its buy button, the missing id is gone, and the faction
# rosters lose nothing to the stricter filter.
#   godot --headless --path godot --script res://ui/campaign/test/shipyard_saved_stock_3352_test.gd
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const HullAvailability := preload("res://rules/hull_availability.gd")

const MISSING := "retired_hull_3634"

var C := Campaign.new()
var ui: CampaignUI
var fails := 0

func check(ok: bool, message: String) -> void:
	if ok: print("ok    ", message)
	else: fails += 1; printerr("FAIL  ", message)

func _initialize() -> void: _run.call_deferred()

func _frames(n := 4) -> void:
	for i in n: await process_frame

func _yard() -> Yard:
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion(): return child
	return null

func _run() -> void:
	var err := C.load_tables()
	if not err.is_empty(): printerr(err); quit(1); return
	C.fixed_clock = true
	C.seed_rng(3352)
	C.newRun("vex", "sunward")
	C.RUN["credits"] = 900
	C.modal_d = null
	check(not C.HULLS.has(MISSING), "fixture: %s is not a hull" % MISSING)
	check(HullAvailability.released_roster(["warden", MISSING], C.HULLS) == ["warden"], "the shared filter keeps the valid id and drops the missing one")
	var lost := []
	for fid in C.FACTIONS:
		var roster = C.FACTIONS[fid].get("roster")
		if roster is Array and roster.size() != HullAvailability.released_roster(roster, C.HULLS).size(): lost.append(fid)
	check(lost.is_empty(), "no faction roster names a missing hull, so the stricter filter changes no roster (%s)" % str(lost))
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	ui._rescale()
	# A saved stop, as Continue restores it: the stock is already rolled and carries an id the tables no longer have.
	var node := {"id": "SY-3352-saved", "type": "shipyard", "stock": {"hulls": ["warden", MISSING], "mods": [], "sold": [], "cap": [MISSING, "d_scythe"]}}
	C.shipyardScreen(node)
	ui.render()
	await _frames()
	var yard := _yard()
	check(yard != null and C.page.get("kind") == "shipyard", "the loaded yard opens without a crash")
	if yard == null:
		quit(1); return
	var stock: Dictionary = yard.stock
	check(stock["hulls"] == ["warden"] and stock["cap"] == ["d_scythe"], "the missing id is dropped from offers and captures, valid ones stay: %s" % str(stock))
	yard._set_tab("broker")
	await _frames()
	var buys := yard._broker_box.find_children("*", "Button", true, false).filter(func(b): return b.is_visible_in_tree() and str(b.text).begins_with("Buy ") and b.get_meta("press_act", "") == "buyHull")
	check(buys.size() == 2, "the Hull Broker shows a buy button for the valid offer and the valid capture (%d)" % buys.size())
	var names := yard._broker_box.find_children("*", "Label", true, false).map(func(l): return str(l.text))
	check(names.has(str(C.HULLS["warden"]["n"])) and not names.any(func(t): return t.contains(MISSING)), "the valid hull is listed by name and the missing id never shows")
	check(not _preview_ok(MISSING), "buying the missing id is refused by the preview")
	print("Issue 3352 saved-stock check: ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(1 if fails > 0 else 0)

func _preview_ok(id: String) -> bool:
	var p: Dictionary = preload("res://campaign/preview_op.gd").plan(C, "buyHull", id, -1)
	return str(p["reason"]).is_empty()
