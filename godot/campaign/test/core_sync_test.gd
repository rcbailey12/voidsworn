# Optional second argument saves UI shots.
# Saved from contrib/opus/tools/core_sync_tests.js at the R405 cutover.
# Replay the saved baseline with -- res://campaign/test/core_sync_cases.json.
extends SceneTree
# Optional second argument saves UI shots.
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const JSM = preload("res://rules/jsm.gd")
var failures := 0
var c
var ui

func check(value, message: String) -> void:
	if not value: failures += 1; printerr("FAIL: " + message)

func _initialize() -> void:
	c = Campaign.new(); var error = c.load_tables()
	if error != "": printerr(error); quit(1); return
	c.fixed_clock = true
	_offer_rarity()
	_run()

func _offer_rarity() -> void:
	c.seed_rng(3730)
	c.newRun("vex", "sunward")
	c.RUN.relics = ["ram"]   # The Iron Ram Charter makes the Juggernaut duo eligible for Vex.
	c.RUN.patrons = ["iron", "rook"]
	c.RUN.boons = [{"id": "i_plate", "r": 0}]
	c.META.favour = {"iron": 100}
	var cross := false
	var common := false
	var duo := false
	for offering in ["rook", "iron"]:
		for roll in 80:
			for pick in c.rollBoonOffer(offering, 0):
				var b = c.BOONS[pick.id]
				if b.get("p") == "iron":
					check(pick.r >= 1, "iron's own floor applies in either offer")
					if offering == "rook": cross = true
				if offering == "iron" and b.get("p") == "rook" and pick.r == 0: common = true
				if pick.id == "d_jugg":
					duo = true
					check(pick.r >= 1, "duo honours the synced partner")
	check(cross and common and duo, "saw a synced guest, an unsynced common guest and their duo")
	c.RUN = null
	c.SAVED_RUN = null

func shot(dir: String, name: String) -> void:
	for i in range(8): await process_frame
	if name.begins_with("core_sync_debrief"):
		for toast in ui.toast_box.get_children(): toast.queue_free()
		for label in ui.page_box.find_children("*", "Label", true, false):
			if label.text == "CORE SYNC":
				for scroll in ui.page_box.find_children("*", "ScrollContainer", true, false): scroll.ensure_control_visible(label)
		for i in range(4): await process_frame
	await RenderingServer.frame_post_draw
	check(preload("res://tools/picture_provenance.gd").save_png(root.get_texture().get_image(), dir.path_join(name + ".png"), preload("res://tools/picture_provenance.gd").capture_stage()) == OK, "save " + name)

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	if args.is_empty(): printerr("Expected browser fixture path"); quit(1); return
	var shots = args.size() > 1 and DisplayServer.get_name() != "headless"
	if shots:
		DirAccess.make_dir_recursive_absolute(args[1])
		ui = UI.new(); root.add_child(ui); ui.bind(c)
		ui.use_3d_map = false
	var fixtures = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	for f in fixtures:
		c.META = c.migrateMeta(f["meta"].duplicate(true)); c.SAVED_RUN = null; c.newRun("vex", "sunward"); c.toasts.clear()
		var notices = []
		for i in range(f["picks"].size()):
			var o = f["picks"][i]; var b = c.BOONS[o["id"]]; var p = b.get("p", b.get("duo", [""])[0])
			c.RUN["reward"] = {"kind": "story", "rw": {"k": "boon", "p": p}, "stage": "pick"}; c.W["boonOffer"] = [o]
			c.show_modal("boon", {}, [])
			c.ACT_takeBoon("0")
			for msg in c.toasts:
				if msg.begins_with("Core sync: "): notices.append(msg)
			if shots and f["name"] == "tier 4":
				c.fleetScreen("map")
				await shot(args[1], "core_sync_tier_up")
			c.toasts.clear()
			if f.get("resume", false) and i == 0:
				var baseline = c.RUN["coreSync"].duplicate(true)
				c.load_save_text(c.save_text()); c.RUN = c.SAVED_RUN.duplicate(true)
				check(c.RUN["coreSync"] == baseline, "baseline survives reopening")
		c.endRun(f.get("victory", false), f.get("abandoned", false))
		var cores = c.page["data"]["run"]["carry"]["inheritance"]["cores"]
		check(JSM.canon(cores) == JSM.canon(f["cores"]), f["name"] + ": exact debrief parity")
		check(notices == f["notices"], f["name"] + ": exact announcement parity")
		if shots and f["name"] in ["tier 4", "duo tiers", "past full sync"]:
			await shot(args[1], "core_sync_debrief_" + str(f["name"]).replace(" ", "_"))
	print("PASS: core sync announcements and inheritance match the saved cases." if failures == 0 else "FAIL: %d checks" % failures)
	quit(0 if failures == 0 else 1)
