extends SceneTree
## Issue 3352: Shipyard R6 stills at 1920x1080 for Neon and Ryan.
## Every still keeps its provenance strip in a footer below the picture, never over the screen (issue 3352 run 5).
## Captures:
##   (a) R6_screen_V17_37.png               Full 1920x1080 Shipyard R6 screen with V17_37 (cathedral) selected
##   (b) R6_screen_<OTHER_CODE>.png         Full 1920x1080 Shipyard R6 screen with one other installed hull selected
##   (c) R6_diagram_V17_37.png              Native-size crop (no scaling) of the firing-arc & range diagram for V17_37
##   (d) R6_armament_hover_V17_37.png       Full 1920x1080 screen with an armament row hover tooltip open
##       R6_armament_hover_crop_V17_37.png  Native-size crop of the hovered armament row and its open tooltip
## Run 5 (the run 4 fixes, pictured):
##   (e) R6_turns_hover_V17_37.png          Full screen with the TURNS readout's hover open (each turn costs movement)
##       R6_turns_hover_crop_V17_37.png     Native-size crop of the TURNS readout and its hover
##   (f) R6_swivel_hover_V17_37.png         Full screen, Swivel Arc Mounts fitted, the Fore weapon's hover open
##       R6_swivel_hover_crop_V17_37.png    Native-size crop of the Fore row and its hover (-90 to +90, the -20% line)
##       R6_swivel_diagram_V17_37.png       Native-size crop of the diagram with the widened swivel arcs
##   (g) R6_damaged_V17_37.png              Full screen, damaged fleet: V17_37 at 25% hull (under the 35% line, warning red)
##       R6_damaged_crop_V17_37.png         Native-size crop: fleet repair order, hull readout, the selected ship's repair order
##       R6_damaged_fleet_V17_37.png        Native-size crop of the three fleet cards (25%, 90% and 40% hull)
##       R6_damaged_<OTHER_CODE>.png        Full screen with the 90% ship selected (damaged, not warning red)
##       R6_damaged_manifest.png            Full screen of the fleet manifest (REFIT HOLD) with the damaged fleet
##   shots.txt                              Manifest of every file, ship, drawn arc and range values and hull states
## Run:
##   godot --path godot --resolution 1920x1080 --script res://ui/campaign/shipyard_r6_shots.gd -- --out <folder>

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const ShipView := preload("res://render/ship_view.gd")
const HullTable := preload("res://render/hull_table.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const Provenance := preload("res://tools/picture_provenance.gd")

const TARGET_TPL := "cathedral"
const TARGET_CODE := "V17_37"
const OTHER_PREFERENCE := [
	"penitent", "harrow", "warden", "reliquary",
	"c_marauder", "h_dominion", "i_song", "d_harvester", "b_razor",
]
# Run 5 damaged fleet: flagship under the 35% warning line, the other two above it (one far, one just above).
const HULL_SHARE_FLAG := 0.25
const HULL_SHARE_OTHER := 0.90
const HULL_SHARE_THIRD := 0.40
const EXPECTED_SHOTS := 15

var C := Campaign.new()
var ui: CampaignUI
var out := "user://shipyard_r6_shots"
var written_files: Array[String] = []
var report_lines: PackedStringArray = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var allow_fallback := false
	for i in args.size():
		if args[i] == "--out" and i + 1 < args.size():
			out = args[i + 1]
		elif args[i] == "--allow-fallback":
			allow_fallback = true
	if DirAccess.make_dir_recursive_absolute(out) != OK:
		printerr("shipyard_r6_shots: FAIL cannot create output folder: ", out)
		_finish(1)
		return

	var err := C.load_tables()
	if not err.is_empty():
		printerr("shipyard_r6_shots: FAIL load_tables: ", err)
		_finish(1)
		return

	C.fixed_clock = true
	C.seed_rng(3352)
	C.newRun("vex", "sunward")
	C.RUN["credits"] = 650
	C.RUN["cpCap"] = 40
	C.RUN["aspect"] = null

	var manifest := ShipView.manifest()
	var v17_res := _installed_hull_res(manifest, TARGET_TPL, TARGET_CODE)
	var v17_installed := not v17_res.is_empty()
	var other_pick := _pick_other_hull(manifest)
	var other_tpl: String = other_pick["tpl"]
	var other_code: String = other_pick["code"]
	var other_installed: bool = other_pick["installed"]
	var other_res: String = str(other_pick.get("res", ""))
	if not allow_fallback and (not v17_installed or not other_installed):
		printerr("shipyard_r6_shots: FAIL acceptance run requires installed hulls (V17_37 installed=%s res=%s, other %s installed=%s res=%s)" % [
			str(v17_installed), v17_res, other_code, str(other_installed), other_res])
		_finish(1)
		return
	report_lines.append("models: V17_37=%s | %s=%s" % [v17_res if v17_installed else "fallback", other_code, other_res if other_installed else "fallback"])

	# Build a 3-ship fleet: V17_37 flagship, the second installed hull, and a third companion ship for the fleet strip
	var flag_ship: Dictionary = C.newShip(TARGET_TPL)
	flag_ship["mods"] = []
	flag_ship["cap"]["perks"] = []
	var other_ship: Dictionary = C.newShip(other_tpl)
	other_ship["mods"] = []
	other_ship["cap"]["perks"] = []
	var third_tpl := "harrow" if other_tpl != "harrow" else "warden"
	var third_ship: Dictionary = C.newShip(third_tpl)
	third_ship["mods"] = []
	third_ship["cap"]["perks"] = []

	C.RUN["fleet"] = [flag_ship, other_ship, third_ship]
	C.RUN["flagUid"] = flag_ship["uid"]

	var stop := {"id": "SY-R6", "type": "shipyard", "stock": {"hulls": ["warden", "penitent"], "cap": [], "mods": ["prow"], "sold": []}}
	C.shipyardScreen(stop)

	root.gui_embed_subwindows = true
	root.size = Vector2i(1920, 1080)

	ui = CampaignUI.new()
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
	await _frames(40)

	var yard := _find_yard()
	if yard == null or yard._podium == null or yard.diagram == null:
		printerr("shipyard_r6_shots: FAIL shipyard screen did not mount bay and diagram")
		_finish(1)
		return

	# Ensure pointer is parked away from interactive controls before clean screen captures
	_move_pointer(Vector2(4.0, 4.0))
	await _frames(4)

	if not await _wait_bay_ready(yard, TARGET_CODE):
		_finish(1)
		return

	# Capture (a): full 1920x1080 Shipyard R6 screen with V17_37 selected
	await RenderingServer.frame_post_draw
	var img_v17 := root.get_texture().get_image()
	var geom_v17: Dictionary = yard.diagram.get_diagram_geometry()
	var screen_v17_name := "R6_screen_%s.png" % TARGET_CODE
	if not _save_shot(img_v17, screen_v17_name, flag_ship, TARGET_CODE, v17_installed, "full_screen_1920x1080", geom_v17):
		_finish(1)
		return

	# Capture (c): native-size crop (no scaling) of the firing-arc diagram for V17_37 (provenance in the footer).
	if not _save_crop(img_v17, yard.diagram.get_global_rect().grow(8.0), "R6_diagram_%s.png" % TARGET_CODE, flag_ship, TARGET_CODE, v17_installed, "diagram_native_crop", geom_v17):
		_finish(1)
		return

	# Capture (d): hover an armament row, wait for the RowHoverCard, capture full screen + native crop
	var weapon_rows := _find_weapon_rows(yard)
	if weapon_rows.is_empty():
		printerr("shipyard_r6_shots: FAIL no armament rows found on V17_37")
		_finish(1)
		return
	var hover_row: Control = weapon_rows[0]
	var hover_info: Dictionary = hover_row.get_meta("weapon_summary", {})
	if not await _hover_shots(yard, hover_row, "armament_hover", "row=0 weapon=%s" % str(hover_info.get("name", "row0")),
			"R6_armament_hover_%s.png" % TARGET_CODE, "R6_armament_hover_crop_%s.png" % TARGET_CODE,
			flag_ship, TARGET_CODE, v17_installed, geom_v17, true, ""):
		_finish(1)
		return

	# Capture (e), run 5: the TURNS readout's hover (Astra's fix: every turn in place costs movement, never "free").
	var turns_tile := _find_stat_tile(yard, "TURNS")
	if turns_tile == null:
		printerr("shipyard_r6_shots: FAIL no TURNS readout on V17_37")
		_finish(1)
		return
	var turn_words: String = SYTheme.stat_tips(C, yard.sy_theme.rules(), yard.selected, C.derive(yard.selected))["TURNS"]
	var cost_words := "Each turn costs %d movement point" % int(yard.sy_theme.rules().TURN_MP_COST)
	if not turns_tile.tooltip_text.contains(cost_words) or turns_tile.tooltip_text.to_lower().contains("free 60"):
		printerr("shipyard_r6_shots: FAIL TURNS hover words disagree with rules.gd: ", turns_tile.tooltip_text)
		_finish(1)
		return
	if not await _hover_shots(yard, turns_tile, "turns_hover", "stat=TURNS words=%s" % _one_line(turn_words),
			"R6_turns_hover_%s.png" % TARGET_CODE, "R6_turns_hover_crop_%s.png" % TARGET_CODE,
			flag_ship, TARGET_CODE, v17_installed, geom_v17, false, cost_words):
		_finish(1)
		return

	# Capture (b): select the second installed hull and capture full 1920x1080 screen
	var other_btn := _find_roster_button(yard, str(other_ship["uid"]))
	if other_btn == null:
		printerr("shipyard_r6_shots: FAIL fleet card button not found for ", other_code)
		_finish(1)
		return
	other_btn.pressed.emit()
	await _frames(30)

	if not await _wait_bay_ready(yard, other_code):
		_finish(1)
		return

	await RenderingServer.frame_post_draw
	var img_other := root.get_texture().get_image()
	var geom_other: Dictionary = yard.diagram.get_diagram_geometry()
	var screen_other_name := "R6_screen_%s.png" % other_code
	if not _save_shot(img_other, screen_other_name, other_ship, other_code, other_installed, "full_screen_1920x1080", geom_other):
		_finish(1)
		return

	# Capture (f), run 5: Swivel Arc Mounts fitted on V17_37 (a legal fit), the Fore weapon's hover and the widened diagram.
	var swivel := _swivel_module()
	if swivel.is_empty() or not C.canFitModule(flag_ship, swivel):
		printerr("shipyard_r6_shots: FAIL Swivel Arc Mounts module missing or cannot fit V17_37 (module=%s)" % swivel)
		_finish(1)
		return
	flag_ship["mods"] = [swivel]
	yard = await _remount(str(flag_ship["uid"]), TARGET_CODE)
	if yard == null:
		_finish(1)
		return
	var geom_swivel: Dictionary = yard.diagram.get_diagram_geometry()
	var fore_row: Control = null
	for row in _find_weapon_rows(yard):
		var info: Dictionary = row.get_meta("weapon_summary", {})
		if str(info.get("arc", "")) == "F" and bool(info.get("swivel", false)):
			fore_row = row
			break
	if fore_row == null:
		printerr("shipyard_r6_shots: FAIL no swivel-widened Fore weapon row on V17_37 with ", swivel)
		_finish(1)
		return
	var fore_info: Dictionary = fore_row.get_meta("weapon_summary", {})
	var wide_words := "Arc: Fore (%s)" % SYTheme.arc_words(fore_info["arc_span"])
	var pen_words := "%s: \u2212%d%% damage outside the normal %s" % [str(C.MODULES[swivel]["n"]),
		int(round(float(C.derive(flag_ship)["fx"]["chaser"]) * 100.0)), SYTheme.arc_words(fore_info["normal_arc_span"])]
	if not str(fore_info["tooltip"]).contains(wide_words) or not str(fore_info["tooltip"]).contains(pen_words):
		printerr("shipyard_r6_shots: FAIL swivel Fore hover words are not the rules probe's: ", _one_line(str(fore_info["tooltip"])))
		_finish(1)
		return
	_move_pointer(Vector2(4.0, 4.0))
	await _frames(6)
	await RenderingServer.frame_post_draw
	var img_swivel := root.get_texture().get_image()
	if not _save_crop(img_swivel, yard.diagram.get_global_rect().grow(8.0), "R6_swivel_diagram_%s.png" % TARGET_CODE, flag_ship, TARGET_CODE, v17_installed,
			"swivel_diagram_native_crop module=%s" % swivel, geom_swivel):
		_finish(1)
		return
	if not await _hover_shots(yard, fore_row, "swivel_hover", "module=%s weapon=%s words=%s | %s" % [swivel, str(fore_info.get("name", "")), wide_words, pen_words],
			"R6_swivel_hover_%s.png" % TARGET_CODE, "R6_swivel_hover_crop_%s.png" % TARGET_CODE,
			flag_ship, TARGET_CODE, v17_installed, geom_swivel, true, pen_words):
		_finish(1)
		return
	flag_ship["mods"] = []

	# Capture (g), run 5: a damaged fleet. V17_37 under the 35% line (warning), the other ship at 90% and the third just above.
	var shares := {str(flag_ship["uid"]): HULL_SHARE_FLAG, str(other_ship["uid"]): HULL_SHARE_OTHER, str(third_ship["uid"]): HULL_SHARE_THIRD}
	for ship: Dictionary in C.RUN["fleet"]:
		var full := float(C.derive(ship)["maxHp"])
		ship["hp"] = float(round(full * float(shares[str(ship["uid"])])))
	# Issue 4054 A11: the yard's orders are enabled from C.page["acts"], which shipyardScreen built for the repaired
	# fleet; rebuild them for the damaged one so the repair orders render enabled, as after any real battle.
	C.shipyardScreen(C.yard_node)
	yard = await _remount(str(flag_ship["uid"]), TARGET_CODE)
	if yard == null:
		_finish(1)
		return
	if not _check_hull_state(yard, flag_ship, true):
		_finish(1)
		return
	await RenderingServer.frame_post_draw
	var img_damaged := root.get_texture().get_image()
	var geom_damaged: Dictionary = yard.diagram.get_diagram_geometry()
	var dmg_note := "damaged_fleet_full_screen %s | repair_all=%s | repair=%s" % [_hull_states(), _one_line(yard.repair_all.text), _one_line(_repair_text(yard))]
	if not _save_shot(img_damaged, "R6_damaged_%s.png" % TARGET_CODE, flag_ship, TARGET_CODE, v17_installed, dmg_note, geom_damaged):
		_finish(1)
		return
	var readout_rect := _hull_readout_rect(yard)
	var repair_btn := _repair_button(yard)
	if not readout_rect.has_area() or repair_btn == null:
		printerr("shipyard_r6_shots: FAIL damaged state has no hull readout or repair order to crop")
		_finish(1)
		return
	# One crop from the fleet repair order (top right) down through the hull readout to the selected ship's repair order.
	var dmg_crop := readout_rect.merge(repair_btn.get_global_rect()).merge(yard.repair_all.get_global_rect()).grow(16.0)
	if not _save_crop(img_damaged, dmg_crop, "R6_damaged_crop_%s.png" % TARGET_CODE, flag_ship, TARGET_CODE, v17_installed,
			"damaged_readout_native_crop hull=%s/%s repair_all=%s repair=%s" % [C.hull_text(flag_ship["hp"]), C.hull_text(C.derive(flag_ship)["maxHp"]),
			_one_line(yard.repair_all.text), _one_line(repair_btn.text)], geom_damaged):
		_finish(1)
		return
	if not _save_crop(img_damaged, yard._fleet_scroll.get_global_rect().grow(8.0), "R6_damaged_fleet_%s.png" % TARGET_CODE, flag_ship, TARGET_CODE, v17_installed,
			"damaged_fleet_cards_native_crop %s" % _hull_states(), geom_damaged):
		_finish(1)
		return

	var other_dmg_btn := _find_roster_button(yard, str(other_ship["uid"]))
	if other_dmg_btn == null:
		printerr("shipyard_r6_shots: FAIL damaged fleet card button not found for ", other_code)
		_finish(1)
		return
	other_dmg_btn.pressed.emit()
	await _frames(30)
	if not await _wait_bay_ready(yard, other_code) or not _check_hull_state(yard, other_ship, false):
		_finish(1)
		return
	await RenderingServer.frame_post_draw
	var img_other_dmg := root.get_texture().get_image()
	if not _save_shot(img_other_dmg, "R6_damaged_%s.png" % other_code, other_ship, other_code, other_installed,
			"damaged_fleet_full_screen %s | repair=%s" % [_hull_states(), _one_line(_repair_text(yard))], yard.diagram.get_diagram_geometry()):
		_finish(1)
		return

	# The fleet manifest the REFIT HOLD order opens (campaign.gd yardFleet), with the same damaged fleet.
	C.fleetScreen("shipyard")
	ui.render()
	await _frames(40)
	_move_pointer(Vector2(4.0, 4.0))
	await _frames(6)
	if C.page.get("kind") != "fleet" or not is_instance_valid(ui.fleet_manifest) or not ui.fleet_manifest.is_visible_in_tree():
		printerr("shipyard_r6_shots: FAIL the fleet manifest did not open")
		_finish(1)
		return
	await RenderingServer.frame_post_draw
	if not _save_shot(root.get_texture().get_image(), "R6_damaged_manifest.png", flag_ship, TARGET_CODE, v17_installed,
			"fleet_manifest_full_screen %s" % _hull_states(), {}):
		_finish(1)
		return

	# Write shots.txt manifest
	var shots_txt_path := out.path_join("shots.txt")
	var txt_file := FileAccess.open(shots_txt_path, FileAccess.WRITE)
	if txt_file == null:
		printerr("shipyard_r6_shots: FAIL cannot open shots.txt for writing: ", shots_txt_path)
		_finish(1)
		return
	txt_file.store_string("\n".join(report_lines) + "\n")
	txt_file.close()

	# Final verification: every expected PNG, its provenance sidecar, and shots.txt exist on disk
	if written_files.size() != EXPECTED_SHOTS:
		printerr("shipyard_r6_shots: FAIL expected %d shots, wrote %d" % [EXPECTED_SHOTS, written_files.size()])
		_finish(1)
		return
	for rel_name in written_files:
		var png_path := out.path_join(rel_name)
		var prov_path := png_path + ".provenance.json"
		if not FileAccess.file_exists(png_path) or not FileAccess.file_exists(prov_path):
			printerr("shipyard_r6_shots: FAIL missing shot or provenance for ", rel_name)
			_finish(1)
			return
	if not FileAccess.file_exists(shots_txt_path):
		printerr("shipyard_r6_shots: FAIL missing shots.txt")
		_finish(1)
		return

	print("shipyard_r6_shots: PASS wrote ", written_files.size(), " shots + shots.txt to ", out, " (V17_37 + ", other_code, ")")
	_finish(0)


## Hover a control, wait for its hover (the RowHoverCard or a native tooltip), check it on the captured frame, save the full
## screen and a native crop of the control plus its hover, then move away and prove the hover cleared.
func _hover_shots(yard: Yard, target: Control, tag: String, what: String, full_name: String, crop_name: String,
		ship: Dictionary, code: String, installed: bool, geom: Dictionary, row_card: bool, want_words: String) -> bool:
	var target_rect := target.get_global_rect()
	var hover_pt := target_rect.get_center()
	_move_pointer(hover_pt)
	var tooltip_rect := await _wait_for_tooltip(hover_pt)
	if not tooltip_rect.has_area():
		printerr("shipyard_r6_shots: FAIL %s did not open (%s)" % [tag, what])
		return false
	await _frames(6)
	await RenderingServer.frame_post_draw
	# Artoo Dec 9: re-read the hover on the captured frame, never the first rect seen while it settled,
	# and fail when the settled hover is not wholly inside the 1920x1080 viewport.
	if row_card:
		var card: Control = yard._hover_card
		if not is_instance_valid(card) or not card.is_visible_in_tree():
			printerr("shipyard_r6_shots: FAIL RowHoverCard is not open on the captured frame (%s)" % tag)
			return false
		tooltip_rect = card.get_global_rect()
	else:
		tooltip_rect = _find_tooltip_rect(root)
		if not tooltip_rect.has_area():
			printerr("shipyard_r6_shots: FAIL %s closed before the captured frame" % tag)
			return false
	var view_rect := Rect2(Vector2.ZERO, Vector2(root.size))
	if not view_rect.encloses(tooltip_rect):
		printerr("shipyard_r6_shots: FAIL %s hover %s is outside the viewport %s" % [tag, str(tooltip_rect), str(view_rect)])
		return false
	var shown := _find_tooltip_text(root)
	if not want_words.is_empty() and not shown.contains(want_words):
		printerr("shipyard_r6_shots: FAIL %s hover does not show \"%s\": %s" % [tag, want_words, _one_line(shown)])
		return false
	var img := root.get_texture().get_image()
	var note := "%s_full_screen %s tooltip_rect=%s shows=%s" % [tag, what, str(Rect2i(tooltip_rect)), _one_line(shown)]
	if not _save_shot(img, full_name, ship, code, installed, note, geom):
		return false
	var crop_note := "%s_native_crop %s target_rect=%s tooltip_rect=%s" % [tag, what, str(Rect2i(target_rect)), str(Rect2i(tooltip_rect))]
	if not _save_crop(img, target_rect.merge(tooltip_rect).grow(16.0), crop_name, ship, code, installed, crop_note, geom):
		return false
	_move_pointer(Vector2(4.0, 4.0))
	await _frames(10)
	var stuck_rect := _find_tooltip_rect(root)
	if stuck_rect.has_area():
		printerr("shipyard_r6_shots: FAIL %s hover stayed open after mouse-out: %s" % [tag, str(stuck_rect)])
		return false
	return true


## Rebuild the shipyard page (as after any yard order) with one ship selected, and wait for its bay.
func _remount(uid: String, label: String) -> Yard:
	ui._yard_state["uid"] = uid
	ui.render()
	await _frames(40)
	var yard := _find_yard()
	if yard == null or yard._podium == null or yard.diagram == null or str(yard.selected.get("uid", "")) != uid:
		printerr("shipyard_r6_shots: FAIL shipyard did not remount with ", label, " selected")
		return null
	_move_pointer(Vector2(4.0, 4.0))
	await _frames(4)
	if not await _wait_bay_ready(yard, label):
		return null
	return yard


func _swivel_module() -> String:
	for id in C.MODULES:
		var fx = C.MODULES[id].get("fx")
		if fx is Dictionary and C.jt(fx.get("chaser")):
			return str(id)
	return ""


## The selected ship's hull readout must be warning red exactly when it is under the 35% line (GS.hull_tint).
func _check_hull_state(yard: Yard, ship: Dictionary, want_low: bool) -> bool:
	var full := float(C.derive(ship)["maxHp"])
	var text := "%s / %s" % [C.hull_text(ship["hp"]), C.hull_text(full)]
	var lbl := _hull_readout(yard)
	if lbl == null or lbl.text != text:
		printerr("shipyard_r6_shots: FAIL hull readout %s not found for %s" % [text, str(ship["name"])])
		return false
	var ink: Color = lbl.get_theme_color("font_color")
	var low: bool = ink == GS.HULL_LOW or ink == SYTheme.HULL_LOW_BENCH   # r8: the gunmetal bench draws warning in HULL_LOW_BENCH (5.4:1)
	if low != want_low:
		printerr("shipyard_r6_shots: FAIL %s hull %s (%d%%) reads warning=%s, expected %s" % [str(ship["name"]), text, int(round(float(ship["hp"]) / full * 100.0)), str(low), str(want_low)])
		return false
	if _repair_text(yard).begins_with("Fully") or yard.repair_all.text.begins_with("Fleet fully"):
		printerr("shipyard_r6_shots: FAIL damaged fleet still reads fully repaired: ", _one_line(yard.repair_all.text))
		return false
	if yard.repair_all.disabled and str(C.preview_op("repairAll")[0]["disabled_reason"]).is_empty():
		printerr("shipyard_r6_shots: FAIL damaged fleet repair order is disabled (stale page actions): ", _one_line(yard.repair_all.text))
		return false
	return true


func _hull_readout(yard: Yard) -> Label:
	var full := float(C.derive(yard.selected)["maxHp"])
	var text := "%s / %s" % [C.hull_text(yard.selected["hp"]), C.hull_text(full)]
	for node in yard._inspector_panel.find_children("*", "Label", true, false):
		if node is Label and (node as Label).text == text and node.is_visible_in_tree():
			return node
	return null


## The readout column at the diagram's side: HULL caption, value and meter, then SHIELD.
func _hull_readout_rect(yard: Yard) -> Rect2:
	var lbl := _hull_readout(yard)
	var meter: Control = yard._meters.get("hull")
	if lbl == null or not is_instance_valid(meter) or not (lbl.get_parent() is Control):
		return Rect2()
	return (lbl.get_parent() as Control).get_global_rect().merge(meter.get_global_rect())


func _repair_button(yard: Yard) -> Button:
	for node in yard._inspector_panel.find_children("*", "Button", true, false):
		if node is Button and node.is_visible_in_tree() and ((node as Button).text.begins_with("Repair") or (node as Button).text.begins_with("Fully")):
			return node
	return null


func _repair_text(yard: Yard) -> String:
	var b := _repair_button(yard)
	return b.text if b != null else ""


func _hull_states() -> String:
	var parts := PackedStringArray()
	for ship: Dictionary in C.RUN["fleet"]:
		var full := float(C.derive(ship)["maxHp"])
		var share := float(ship["hp"]) / full if full > 0.0 else 0.0
		parts.append("%s %s/%s %d%% %s" % [str(ship["tpl"]), C.hull_text(ship["hp"]), C.hull_text(full), int(round(share * 100.0)),
			"warning" if GS.hull_tint(float(ship["hp"]), full, Color.WHITE) == GS.HULL_LOW else "normal"])
	return "hulls=[" + ", ".join(parts) + "]"


func _save_shot(img: Image, filename: String, ship: Dictionary, code: String, installed: bool, note: String, geom: Dictionary) -> bool:
	var full_path := out.path_join(filename)
	var stage: String = Provenance.capture_stage()
	# Run 5: the provenance strip goes in a footer under the picture, so it never covers screen content.
	if preload("res://tools/picture_provenance.gd").save_png(img, full_path, stage, true) != OK:
		printerr("shipyard_r6_shots: FAIL picture_provenance.save_png failed for ", filename)
		return false
	if not FileAccess.file_exists(full_path) or not FileAccess.file_exists(full_path + ".provenance.json"):
		printerr("shipyard_r6_shots: FAIL PNG or provenance sidecar missing after save for ", filename)
		return false
	written_files.append(filename)
	var hull: Dictionary = C.HULLS[ship["tpl"]]
	report_lines.append("shot %s | size=%dx%d (+ provenance footer) | ship=%s | tpl=%s | class=%s | code=%s | installed=%s | stage=%s | %s" % [
		filename, img.get_width(), img.get_height(), str(ship["name"]), str(ship["tpl"]),
		str(hull.get("cls", "")), code, str(installed), stage, note])
	_append_diagram_lines(geom)
	return true


func _save_crop(img: Image, rect: Rect2, filename: String, ship: Dictionary, code: String, installed: bool, note: String, geom: Dictionary) -> bool:
	var crop_rect := _clamp_rect(rect, img.get_size())
	if not crop_rect.has_area():
		printerr("shipyard_r6_shots: FAIL crop rect has no area for ", filename)
		return false
	return _save_shot(img.get_region(crop_rect), filename, ship, code, installed, "%s crop_rect=%s" % [note, str(crop_rect)], geom)


func _append_diagram_lines(geom: Dictionary) -> void:
	if geom.is_empty():
		return
	var max_hex := int(geom.get("max_hex", 0))
	var px_per_hex := float(geom.get("px_per_hex", 0.0))
	report_lines.append("  scale: max_hex=%d px_per_hex=%.2f key_ranges=%s max_radius=%.2f" % [
		max_hex, px_per_hex, str(geom.get("key_ranges", [])), float(max_hex) * px_per_hex])
	var weapons: Array = geom.get("weapons", [])
	for w in weapons:
		var span_str := "all_round(-180..180)" if bool(w.get("all_round", false)) else "%.0f..%.0f deg" % [float(w.get("start_deg", 0.0)), float(w.get("end_deg", 0.0))]
		report_lines.append("  weapon[%d]: %s | arc=%s | span=%s | max_range=%d | opt_range=%d | radius_px=%.1f | opt_radius_px=%.1f" % [
			int(w.get("index", 0)), str(w.get("name", "")), str(w.get("arc", "")), span_str,
			int(w.get("max_range", 0)), int(w.get("opt_range", 0)),
			float(w.get("radius_px", 0.0)), float(w.get("opt_radius_px", 0.0))])
	var overlaps: Array = geom.get("overlaps", [])
	for i in overlaps.size():
		var ov: Dictionary = overlaps[i]
		report_lines.append("  overlap[%d]: arcs=%s | span=%.0f..%.0f deg | max_range=%d | radius_px=%.1f" % [
			i, str(ov.get("arcs", [])), float(ov.get("start_deg", 0.0)), float(ov.get("end_deg", 0.0)),
			int(ov.get("max_range", 0)), float(ov.get("radius_px", 0.0))])


func _wait_bay_ready(yard: Yard, label: String) -> bool:
	if yard._podium == null:
		printerr("shipyard_r6_shots: FAIL no podium for ", label)
		return false
	yard._podium.spin = false
	if yard._podium.installed and yard._podium.has_method("sky_pending"):
		var waited := 0
		while yard._podium.sky_pending() and waited < 3000:
			await process_frame
			waited += 1
		if yard._podium.sky_pending():
			printerr("shipyard_r6_shots: FAIL bay sky never finished baking for ", label)
			return false
		if not yard._podium.sky_installed():
			printerr("shipyard_r6_shots: FAIL bay sky bake returned no nebula map for ", label)
			return false
	await _frames(30)
	return true


func _installed_hull_res(manifest: Dictionary, tpl: String, code: String) -> String:
	for kind in ["ships", "hi", "hulls"]:
		var bucket = manifest.get(kind, {})
		if not (bucket is Dictionary):
			continue
		for key in [tpl, code]:
			if bucket.has(key):
				var entry = bucket[key]
				var res := str(entry.get("res", "")) if entry is Dictionary else ""
				if not res.is_empty() and ResourceLoader.exists(res):
					return res
	return ""


func _pick_other_hull(manifest: Dictionary) -> Dictionary:
	var candidates: Array[String] = []
	for tpl in OTHER_PREFERENCE:
		if C.HULLS.has(tpl) and not (tpl in candidates):
			candidates.append(tpl)
	var rest: Array = C.HULLS.keys()
	rest.sort()
	for tpl in rest:
		var t := str(tpl)
		if t != TARGET_TPL and not (t in candidates):
			candidates.append(t)
	for tpl in candidates:
		var cls := str(C.HULLS[tpl].get("cls", ""))
		var code := HullTable.code_for(C.factionOfTpl(tpl), cls)
		if code == TARGET_CODE or code.is_empty():
			continue
		var res := _installed_hull_res(manifest, tpl, code)
		if not res.is_empty():
			return {"tpl": tpl, "code": code, "installed": true, "res": res}
	var fallback_tpl := "penitent"
	var fallback_code := HullTable.code_for(C.factionOfTpl(fallback_tpl), str(C.HULLS[fallback_tpl].get("cls", "")))
	return {"tpl": fallback_tpl, "code": fallback_code, "installed": false, "res": ""}


func _find_yard() -> Yard:
	if ui == null or ui.page_box == null:
		return null
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion():
			return child
	return null


## Each gun's control that is on the screen, by slot: the plan bay's pin cards, or the bench's rows (issue 4805).
static func _find_weapon_rows(yard: Yard) -> Array[Control]:
	var rows: Array[Control] = []
	var guns: Array = yard._row_by_weapon.values()
	if guns.is_empty() and yard._live_stats != null:
		guns = yard._live_stats.find_children("*", "Control", true, false)
	for node: Control in guns:
		if node.has_meta("yard_weapon_row") and node.is_visible_in_tree():
			rows.append(node)
	rows.sort_custom(func(a: Control, b: Control) -> bool:
		return int(a.get_meta("yard_weapon_row", 0)) < int(b.get_meta("yard_weapon_row", 0)))
	return rows


func _find_stat_tile(yard: Yard, caption: String) -> Control:
	for node in yard.find_children("*", "Control", true, false):
		if node is Control and str(node.get_meta("yard_stat_tile", "")) == caption and node.is_visible_in_tree():
			return node
	return null


func _find_roster_button(yard: Yard, uid: String) -> Button:
	if yard._roster == null:
		return null
	for node in yard._roster.find_children("*", "Button", true, false):
		if node is Button and str(node.get_meta("yard_ship", "")) == uid:
			return node
	return null


func _move_pointer(point: Vector2) -> void:
	Input.warp_mouse(point)
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion)


func _wait_for_tooltip(hover_pt: Vector2) -> Rect2:
	var delay := float(ProjectSettings.get_setting("gui/timers/tooltip_delay_sec", 0.5))
	var deadline := Time.get_ticks_msec() + int(round((delay + 2.5) * 1000.0))
	var re_nudged := false
	var start_ms := Time.get_ticks_msec()
	while Time.get_ticks_msec() < deadline:
		await process_frame
		var rect := _find_tooltip_rect(root)
		if rect.has_area():
			return rect
		# If the first motion landed while layout was settling, nudge once by 1px after 0.8s
		if not re_nudged and Time.get_ticks_msec() - start_ms > int(round((delay + 0.35) * 1000.0)):
			re_nudged = true
			_move_pointer(hover_pt + Vector2(1.0, 0.0))
	return Rect2()


func _find_tooltip_rect(node: Node) -> Rect2:
	for child in node.get_children(true):
		if child is PopupPanel and child.visible:
			return Rect2(Vector2(child.position), Vector2(child.size))
		if child is Control and child.name == "RowHoverCard" and child.is_visible_in_tree():
			return (child as Control).get_global_rect()
		var nested := _find_tooltip_rect(child)
		if nested.has_area():
			return nested
	return Rect2()


## The words of the open hover: the RowHoverCard's label or the native tooltip's label.
func _find_tooltip_text(node: Node) -> String:
	for child in node.get_children(true):
		if (child is PopupPanel and child.visible) or (child is Control and child.name == "RowHoverCard" and child.is_visible_in_tree()):
			# Issue 4054 B3: the row card holds a head label and a detail label; read them as one text.
			var texts := PackedStringArray()
			for l in child.find_children("*", "Label", true, false):
				if not (l as Label).text.is_empty():
					texts.append((l as Label).text)
			if not texts.is_empty():
				return "\n".join(texts)
			for r in child.find_children("*", "RichTextLabel", true, false):
				return (r as RichTextLabel).get_parsed_text()
		var nested := _find_tooltip_text(child)
		if not nested.is_empty():
			return nested
	return ""


func _one_line(text: String) -> String:
	return text.replace("\n", " / ")


func _clamp_rect(r: Rect2, img_size: Vector2i) -> Rect2i:
	var x0 := clampi(int(floor(r.position.x)), 0, img_size.x)
	var y0 := clampi(int(floor(r.position.y)), 0, img_size.y)
	var x1 := clampi(int(ceil(r.end.x)), 0, img_size.x)
	var y1 := clampi(int(ceil(r.end.y)), 0, img_size.y)
	return Rect2i(x0, y0, maxi(0, x1 - x0), maxi(0, y1 - y0))


func _frames(count: int) -> void:
	for _i in count:
		await process_frame


func _finish(code: int) -> void:
	if is_instance_valid(ui):
		ui.queue_free()
		for _i in 6:
			await process_frame
	StaticCaches.clear_all()
	quit(code)
