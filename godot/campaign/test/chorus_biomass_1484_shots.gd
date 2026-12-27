# Issue 1484: a Sector 3 Growth Bay. Verify the biomass prices for the Mark, a late offer and a graft.
# CHO-1 and CHO-2 show the selected offers and their orders.
#   godot --path godot --rendering-method gl_compatibility --resolution 1280x720 --script res://campaign/test/chorus_biomass_1484_shots.gd -- <out folder>
extends SceneTree

const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const CampaignTips = preload("res://ui/campaign/campaign_tips.gd")
const JSM = preload("res://rules/battle_api.gd").JSM
const MapIntel = preload("res://ui/campaign/map_intel.gd")

var campaign = Campaign.new()
var ui: CampaignUI
var out := ""
var headless := false

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	headless = DisplayServer.get_name() == "headless"
	if not headless:
		if args.is_empty(): _fail("supply a picture output folder after --"); return
		out = args[0]
		if DirAccess.make_dir_recursive_absolute(out) != OK: _fail("cannot create " + out); return
	var err: String = campaign.load_tables()
	if err != "": _fail(err); return
	campaign.fixed_clock = true
	campaign.rng.rnd_seed(1484)
	campaign.META["admirals"]["matriarch"] = true
	campaign.newRun("matriarch", "chorus")
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = campaign
	ui.teaching = CampaignTips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui.set_process(false)
	ui.use_3d_map = false
	ui.map3d.intel = MapIntel.new(campaign)

	campaign.RUN["sector"] = 3; campaign.RUN["bio"] = 640.0; campaign.RUN["credits"] = 0.0
	var n = campaign.RUN["map"]["cols"][0][0]
	n["type"] = "shipyard"; n.erase("stock")
	campaign.modal_d = null
	campaign.RUN["curNode"] = n["id"]
	campaign.shipyardScreen(n)
	for k in ["buyMod", "upgradeMk", "lateBuy"]:
		if not campaign.screen_acts().any(func(a): return a[0] == k and a[2] == 1): _fail("no open " + k + " button with 640 biomass and 0 credits"); return
	ui.render()
	for i in range(4): await process_frame
	var offers = ui.find_child("YardOffers", true, false)
	if offers == null or not offers.is_visible_in_tree(): _fail("no Growth Bay offers"); return
	var mark := campaign.numstr(campaign.mkCost(offers.yard.selected)) + " biomass"
	if not ui.find_children("*", "Button", true, false).any(func(b): return b.get_meta("press_act", "") == "upgradeMk" and b.is_visible_in_tree() and not b.disabled and b.text.begins_with("Carapace to Mk") and b.text.ends_with(mark)):
		_fail("no Carapace order at " + mark); return
	for late in [true, false]:
		var act := "lateBuy" if late else "buyMod"
		var found := false
		for hex: Button in offers.hexes:
			var data: Dictionary = hex.get_meta("offer_hex", {})
			if hex.disabled or data.has("kind") != late or data.get("held", false): continue
			hex.pressed.emit()
			for i in 4: await process_frame
			var price: float = data.cost if late else campaign.jsround(float(campaign.MODULES[data.mod].cost) * campaign.priceMult())
			var cost := campaign.numstr(price)
			var words: Array = offers.detail.get_node("OfferCost").find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text)
			if "Biomass" not in words or "-" + cost not in words or campaign.numstr(640 - price) not in words:
				_fail(act + " has the wrong biomass price or balance: " + str(words)); return
			var order := "grow for " + cost + " biomass" if late else "store graft"
			found = offers.detail.find_children("*", "Button", true, false).any(func(b): return b.get_meta("press_act", "") == act and b.is_visible_in_tree() and not b.disabled and b.text.to_lower() == order)
			if found: break
		if not found: _fail("no open " + act + " order with the biomass price"); return
		if not headless and not await _shot("CHO-1_chorus_late_market" if late else "CHO-2_chorus_grafts"): return
	print("PASS: built CHO-1 and CHO-2 with biomass prices for grafts, Mark upgrades and late offers")
	quit(0)

func _fail(reason: String) -> void:
	printerr("FAIL: " + reason)
	quit(1)

func _shot(code: String) -> bool:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	if img.get_height() > 720:
		img.resize(roundi(img.get_width() * 720.0 / img.get_height()), 720, Image.INTERPOLATE_LANCZOS)
	if preload("res://tools/picture_provenance.gd").save_png(img, out.path_join(code + ".png"), preload("res://tools/picture_provenance.gd").capture_stage()) != OK:
		_fail("could not write " + code)
		return false
	return true
