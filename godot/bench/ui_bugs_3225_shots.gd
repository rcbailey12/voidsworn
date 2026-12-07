extends SceneTree
# Issue 3225 stills at 2560x1440: the battle shelf (long weapon names, captain with no perk), the empty-selection
# prompt, the hover tip beside a ship plate (its box outlined in ember), and the shipyard with a damaged fleet and a
# CP-blocked hull list. The battle shots are the KEEL HUD alone, fed the same data battle.gd hands it (no 3D board).
# The PC bat (project files board/1207/3225/pc/UI3225R1.bat) runs it on the PR head and on main for before and after:
#   godot --path godot --rendering-method forward_plus --windowed --resolution 2560x1440 \
#     --script res://bench/ui_bugs_3225_shots.gd -- <out prefix>
# Pictures save through the shared stamp (tools/picture_provenance.gd); a cloud or compatibility run says so on it.

const HUD := preload("res://ui/battle/hud.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Picture := preload("res://tools/picture_provenance.gd")

var out := ""
var failed := 0


func _initialize() -> void:
	_run.call_deferred()


func gun(i: int, name: String, arc: String, kind: String, rng: int) -> Dictionary:
	return {"i": i, "name": name, "arc": arc, "kind": kind, "range": rng, "distance": 6, "hit": -1, "why": "out of range",
		"ready": true, "cost": "free", "desc": name}


func ship_panel(trait_line: String) -> Dictionary:
	return {"name": "Resolve of the Reach", "cls": "Daybreak-class dreadnought", "side": "player", "flag": true, "hp": 370, "maxHp": 370,
		"sh": [9, 7, 5, 7], "shMax": 32, "shp": 32, "code": "V18_51", "stats": "Hull 370/370", "move": [0, 2], "turns": 1,
		"captain_data": {"full_name": "Ilsa Marr", "callsign": "Cinder", "trait_line": trait_line}, "tag": "UP", "danger": 0, "flags": "",
		"weapons": [gun(0, "Heavy sear flank battery", "P", "battery", 6), gun(1, "Heavy sear flank battery", "S", "battery", 6),
			gun(2, "Sear turret", "T", "turret", 5), gun(3, "Spark flak", "T", "flak", 2)], "orders": [
			{"text": "Brace (B)", "act": "brace", "on": true}, {"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}]}


func feed(h, panel: Dictionary, card: Dictionary) -> void:
	h.set_info({"foe_name": "Ashfall Hullbreakers", "foe_ships": 3, "heat": 3, "heat_tip": "Heat 3 of 9."})
	h.set_top(1, "Your turn (2 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)
	h.set_roster([{"id": "p0", "name": "Resolve of the Reach", "cls": "Dreadnought", "code": "V18_51", "hp": 370, "maxHp": 370, "shMax": 32,
		"shp": 32, "status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 0},
		{"id": "p1", "name": "Cinder Vow", "cls": "Frigate", "code": "V16_37", "hp": 50, "maxHp": 50, "shMax": 10,
		"shp": 10, "status": "Ready", "sel": false, "done": false, "flag": false, "new": false, "danger": 0}])
	h.set_panel(panel)
	h.set_target({})
	h.set_card(card)
	h.set_phase("player", "", -1.0, {})
	h.hide_ask()


func snap(name: String) -> void:
	for i in 6: await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var err := preload("res://tools/picture_provenance.gd").save_png(img, out + name + ".png", Picture.capture_stage())
	print(("saved " if err == OK else "FAILED to save ") + out + name + ".png " + str(img.get_size()))
	if err != OK or not FileAccess.file_exists(out + name + ".png"):
		failed += 1   # Artoo on PR 3229: every capture counts toward the exit code


func _run() -> void:
	var argv := OS.get_cmdline_user_args()
	if argv.is_empty():
		printerr("usage: -- <out prefix>")
		quit(2)
		return
	out = argv[0]
	root.size = Vector2i(2560, 1440)
	root.content_scale_size = Vector2i.ZERO
	RenderingServer.set_default_clear_color(Color("#10141a"))
	await process_frame
	var h = HUD.new()
	root.add_child(h)
	await process_frame
	feed(h, ship_panel(""), {"name": "Resolve of the Reach", "tag": "UP", "steps": [], "say": "", "buttons": [{"text": "End ship (Space)", "act": "end", "on": true, "big": true}]})
	# a ship plate where the hover tip opens, as in Neon's shot5
	var data := {"name": "Resolve of the Reach", "friend": true, "disabled": false, "crippled": false, "spent": false, "shield": 32.0,
		"shield_max": 32.0, "generator_lost": false, "nemesis": false, "hull_fraction": 1.0, "up": true, "sections": []}
	var at := Vector2(1150, 560)
	h.plates_root.set_ship("p0", at + Vector2(140, 150), data, false, 40.0, h.k, 3)
	var plate: Control = h.plates_root.plates["p0"]
	plate.show()
	plate.size = Vector2(506, 131)
	plate.position = Vector2(1240, 640)
	var outline := ReferenceRect.new()
	outline.border_color = Color("#ff8a3a")
	outline.border_width = 3
	outline.editor_only = false
	outline.position = plate.position
	outline.size = plate.size
	outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.plates_root.add_child(outline)
	var b := preload("res://scenes/battle/battle.gd").new()
	b.disp = {}
	var tip: String = b._ship_tip({"id": "e1", "side": "enemy", "flagship": false, "name": "Hullbreaker raider", "cls": "Frigate", "hp": 80,
		"maxHp": 80, "sh": [0, 0, 0, 0], "shMax": 40, "shp": 40, "activated": false})
	b.free()
	h.show_tip(tip + "\nA second line of hover words\nAnd a third line", at)
	await snap("battle_shelf_tip")
	h.tip.visible = false
	plate.hide()
	outline.hide()
	feed(h, {}, {"name": "Pick a ship", "tag": "YOUR TURN", "steps": [], "say": "Pick a ship: click one of yours or press Tab.",
		"hint": "Click one of your ships (green ring) or press Tab.", "buttons": [{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true}]})
	await snap("battle_pick_a_ship")
	h.queue_free()
	await process_frame
	# the shipyard: full fleet, three hulls blocked by command points
	var C := Campaign.new()
	C.load_tables()
	C.fixed_clock = true
	C.seed_rng(3225)
	C.newRun("vex", "voidsworn")
	C.RUN["credits"] = 650
	C.RUN["fleet"].append(C.newShip("ascendant"))
	C.RUN["cpCap"] = int(C.fleetCP())
	# a damaged fleet: the flagship down a third with its prow broken, a second ship at half hull
	var flag: Dictionary = C.flagshipOf()
	flag["hp"] = floorf(C.derive(flag)["maxHp"] * 0.66)
	flag["yard_sections"] = {"prow": {"hp": 0.0, "max": 40.0, "broken": true}}
	var second: Dictionary = C.RUN["fleet"][1] if C.RUN["fleet"][0] == flag else C.RUN["fleet"][0]
	second["hp"] = floorf(C.derive(second)["maxHp"] * 0.5)
	C.modal_d = null
	C.shipyardScreen({"id": "SY-A", "type": "shipyard", "stock": {"hulls": ["warden", "harrow", "penitent"], "cap": [], "mods": [], "sold": []}})
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	UiScale.set_player(1.0)
	ui._rescale()
	ui.render()
	await snap("shipyard")
	print("%d of 3 captures failed" % failed)
	quit(1 if failed > 0 else 0)
