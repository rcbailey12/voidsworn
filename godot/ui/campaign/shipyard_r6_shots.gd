extends SceneTree
## Issue 3352: Shipyard R6 stills at 1920x1080 for Neon and Ryan.
## Captures:
##   (a) R6_screen_V17_37.png             Full 1920x1080 Shipyard R6 screen with V17_37 (cathedral) selected
##   (b) R6_screen_<OTHER_CODE>.png       Full 1920x1080 Shipyard R6 screen with one other installed hull selected
##   (c) R6_diagram_V17_37.png            Native-size crop (no scaling) of the firing-arc & range diagram for V17_37
##   (d) R6_armament_hover_V17_37.png     Full 1920x1080 screen with an armament row hover tooltip open
##       R6_armament_hover_crop_V17_37.png Native-size crop of the hovered armament row and its open tooltip
##   shots.txt                            Manifest of every file, ship, and drawn arc and range values
## Run:
##   godot --path godot --resolution 1920x1080 --script res://ui/campaign/shipyard_r6_shots.gd -- --out <folder>

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const ShipView := preload("res://render/ship_view.gd")
const HullTable := preload("res://render/hull_table.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const TARGET_TPL := "cathedral"
const TARGET_CODE := "V17_37"
const OTHER_PREFERENCE := [
	"penitent", "harrow", "warden", "reliquary",
	"c_marauder", "h_dominion", "i_song", "d_harvester", "b_razor",
]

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
	C.newRun("vex", "voidsworn")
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

	# Capture (c): native-size crop (no scaling) of the firing-arc diagram for V17_37.
	# Reserve 72px below the diagram so the bottom-left provenance stamp never covers bottom callout labels.
	var diag_base := yard.diagram.get_global_rect().grow(8.0)
	diag_base.size.y += 72.0
	var diag_rect := _clamp_rect(diag_base, img_v17.get_size())
	if not diag_rect.has_area():
		printerr("shipyard_r6_shots: FAIL diagram rect has no area")
		_finish(1)
		return
	var diag_crop := img_v17.get_region(diag_rect)
	var diag_name := "R6_diagram_%s.png" % TARGET_CODE
	if not _save_shot(diag_crop, diag_name, flag_ship, TARGET_CODE, v17_installed, "diagram_native_crop rect=%s" % str(diag_rect), geom_v17):
		_finish(1)
		return

	# Capture (d): hover an armament row, wait for native tooltip popup to open, capture full screen + native crop
	var weapon_rows := _find_weapon_rows(yard)
	if weapon_rows.is_empty():
		printerr("shipyard_r6_shots: FAIL no armament rows found on V17_37")
		_finish(1)
		return
	var hover_row: Control = weapon_rows[0]
	var hover_info: Dictionary = hover_row.get_meta("weapon_summary", {})
	var row_rect := hover_row.get_global_rect()
	var hover_pt := row_rect.get_center()
	_move_pointer(hover_pt)
	var tooltip_rect := await _wait_for_tooltip(hover_pt)
	if not tooltip_rect.has_area():
		printerr("shipyard_r6_shots: FAIL hover tooltip did not open for armament row 0")
		_finish(1)
		return
	await _frames(6)
	await RenderingServer.frame_post_draw
	# Artoo Dec 9: re-read the named RowHoverCard on the captured frame, never the first rect seen while it settled,
	# and fail when the settled card is not wholly inside the 1920x1080 viewport.
	var card: Control = yard._hover_card
	if not is_instance_valid(card) or not card.is_visible_in_tree():
		printerr("shipyard_r6_shots: FAIL RowHoverCard is not open on the captured frame")
		_finish(1)
		return
	tooltip_rect = card.get_global_rect()
	var view_rect := Rect2(Vector2.ZERO, Vector2(root.size))
	if not view_rect.encloses(tooltip_rect):
		printerr("shipyard_r6_shots: FAIL RowHoverCard %s is outside the viewport %s" % [str(tooltip_rect), str(view_rect)])
		_finish(1)
		return
	var img_hover := root.get_texture().get_image()
	var hover_note := "armament_hover_full_screen row=0 weapon=%s tooltip_rect=%s" % [str(hover_info.get("name", "row0")), str(Rect2i(tooltip_rect))]
	var hover_full_name := "R6_armament_hover_%s.png" % TARGET_CODE
	if not _save_shot(img_hover, hover_full_name, flag_ship, TARGET_CODE, v17_installed, hover_note, geom_v17):
		_finish(1)
		return

	# Reserve 72px below the row+tooltip union so the bottom-left provenance stamp never covers tooltip lines.
	var union_rect := row_rect.merge(tooltip_rect).grow(16.0)
	union_rect.size.y += 72.0
	var hover_crop_rect := _clamp_rect(union_rect, img_hover.get_size())
	if not hover_crop_rect.has_area():
		printerr("shipyard_r6_shots: FAIL armament hover crop rect has no area")
		_finish(1)
		return
	var hover_crop_img := img_hover.get_region(hover_crop_rect)
	var hover_crop_name := "R6_armament_hover_crop_%s.png" % TARGET_CODE
	var hover_crop_note := "armament_hover_native_crop row=0 weapon=%s row_rect=%s tooltip_rect=%s crop_rect=%s" % [
		str(hover_info.get("name", "row0")), str(Rect2i(row_rect)), str(Rect2i(tooltip_rect)), str(hover_crop_rect)]
	if not _save_shot(hover_crop_img, hover_crop_name, flag_ship, TARGET_CODE, v17_installed, hover_crop_note, geom_v17):
		_finish(1)
		return

	# Dismiss tooltip cleanly before selecting the second hull, and verify it cleared on mouse-out
	_move_pointer(Vector2(4.0, 4.0))
	await _frames(10)
	var stuck_rect := _find_tooltip_rect(root)
	if stuck_rect.has_area():
		printerr("shipyard_r6_shots: FAIL hover card stayed open after mouse-out: ", stuck_rect)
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
	if written_files.size() != 5:
		printerr("shipyard_r6_shots: FAIL expected 5 shots, wrote ", written_files.size())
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


func _save_shot(img: Image, filename: String, ship: Dictionary, code: String, installed: bool, note: String, geom: Dictionary) -> bool:
	var full_path := out.path_join(filename)
	var stage: String = preload("res://tools/picture_provenance.gd").capture_stage()
	if preload("res://tools/picture_provenance.gd").save_png(img, full_path, stage) != OK:
		printerr("shipyard_r6_shots: FAIL picture_provenance.save_png failed for ", filename)
		return false
	if not FileAccess.file_exists(full_path) or not FileAccess.file_exists(full_path + ".provenance.json"):
		printerr("shipyard_r6_shots: FAIL PNG or provenance sidecar missing after save for ", filename)
		return false
	written_files.append(filename)
	var hull: Dictionary = C.HULLS[ship["tpl"]]
	report_lines.append("shot %s | size=%dx%d | ship=%s | tpl=%s | class=%s | code=%s | installed=%s | stage=%s | %s" % [
		filename, img.get_width(), img.get_height(), str(ship["name"]), str(ship["tpl"]),
		str(hull.get("cls", "")), code, str(installed), stage, note])
	_append_diagram_lines(geom)
	return true


func _append_diagram_lines(geom: Dictionary) -> void:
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
		if child is Yard:
			return child
	return null


func _find_weapon_rows(yard: Yard) -> Array[Control]:
	var rows: Array[Control] = []
	if yard._live_stats == null:
		return rows
	for node in yard._live_stats.find_children("*", "Control", true, false):
		if node is Control and node.has_meta("yard_weapon_row"):
			rows.append(node)
	rows.sort_custom(func(a: Control, b: Control) -> bool:
		return int(a.get_meta("yard_weapon_row", 0)) < int(b.get_meta("yard_weapon_row", 0)))
	return rows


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
