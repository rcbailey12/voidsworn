extends SceneTree
## Headless checks for SY-A. With a reviewed GPU checkout, add -- --shots DIR for the two labeled stills.

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const Podium := preload("res://ui/campaign/flagship_podium.gd")
const ShipView := preload("res://render/ship_view.gd")
const HullTable := preload("res://render/hull_table.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const Age := preload("res://render/hull_age.gd")

var C := Campaign.new()
var ui: CampaignUI
var fails := 0
var stop := {}

class CueEar extends Node:
	var heard: Array[String] = []

	func play(id: String) -> void:
		heard.append(id)


class SettingsHost extends Node:
	var settings := {"reduce_motion": true}


func _initialize() -> void: _run.call_deferred()


func _run() -> void:
	var err := C.load_tables()
	if not err.is_empty(): printerr(err); quit(1); return
	C.fixed_clock = true
	C.seed_rng(2080)
	C.newRun("vex", "voidsworn")
	C.RUN["credits"] = 650
	C.RUN["cpCap"] = 40
	C.RUN["inventory"] = ["prow"]
	C.RUN["fleet"].append(C.newShip("ascendant"))
	var s: Dictionary = C.flagshipOf()
	s["hp"] = 94.0
	s["yard_sections"] = {"prow": {"hp": 0.0, "max": 40.0, "broken": true}}
	C.modal_d = null
	stop = {"id": "SY-A", "type": "shipyard", "stock": {"hulls": ["warden"], "cap": [], "mods": [], "sold": []}}
	C.shipyardScreen(stop)
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	var args := OS.get_cmdline_user_args()
	var shot_arg := args.find("--shots")
	if shot_arg >= 0:
		if shot_arg + 1 >= args.size() or DisplayServer.get_name() == "headless":
			printerr("FAIL: --shots needs a folder and a reviewed GPU checkout"); quit(1); return
		await _capture(args[shot_arg + 1])
		quit(1 if fails > 0 else 0)
		return
	await _resize(Vector2i(1920, 1080), 1.0)
	var yard := _yard()
	var before := _snapshot()
	var uid: String = s["uid"]
	check(yard.selected["uid"] == uid, "flagship selected on entry")
	check(_labels(yard).any(func(l): return l.text == s["cap"]["callsign"].to_upper()), "inspector reads the saved captain callsign")
	check(_meter_keys(yard) == ["hull", "shield_pool"], "one hull meter and one shield pool meter in inspector")
	var repair := _button("repair", uid)
	var preview: Label
	_hover(repair)
	for rendered in _preview_labels(yard):
		if rendered.get_meta("preview_row")["stat_key"] == "hull": preview = rendered
	check(preview != null and preview.text == "Hull 94 to 135 (+41)", "repair hover writes the exact live old, new and delta")
	check(_snapshot() == before, "opening and hovering the yard leave the run, RNG and UID alone")
	_expect_preview(yard, "repair", uid)
	_expect_preview(yard, "upgradeMk", uid)
	_expect_preview(yard, "refit", uid, 0)
	_expect_preview(yard, "buyHull", "warden")
	var fit := _button("equip", "0:" + uid)
	check(not fit.disabled, "a compatible hold refit can be fitted directly in the yard")
	fit.pressed.emit()
	check(s["mods"] == ["prow"] and C.RUN["inventory"].is_empty() and C.page["kind"] == "shipyard", "fit uses the live commit and returns to the yard")
	_hover(repair)
	var target: float = PreviewOp.plan(C, "repair", uid, -1)["ship"]["hp"]
	repair.pressed.emit()
	check(s["hp"] == target and not s.has("yard_sections"), "committed repair exactly matches preview and clears battle damage")
	await _resize(Vector2i(1920, 1080), 1.0)
	yard = _yard()
	repair = _button("repair", uid)
	# issue 3225 item 6: "Fully repaired" already says why; the reason moves to the hover instead of a second line
	check(repair.disabled and repair.text == "Fully repaired" and not _reason_above(repair, "Hull already full.")
		and repair.tooltip_text.contains("Hull already full."), "a full hull says so once on Repair, with the reason on hover")
	_check_partial_repair(s)
	await _resize(Vector2i(1920, 1080), 1.0)
	yard = _yard()
	var other: Dictionary = C.RUN["fleet"].back()
	var before_select := _snapshot()
	_pick(other["uid"])
	await _frames()
	check(yard.selected["uid"] == other["uid"] and _snapshot() == before_select, "selecting a whole roster row changes only UI state")

	C.RUN["credits"] = 0
	C.shipyardScreen(stop)
	await _resize(Vector2i(1280, 720), 1.0)
	yard = _yard()
	var buy := _button("buyHull", "warden")
	check(buy.disabled and _reason_above(buy, "Not enough credits."), "unaffordable hull has its reason above it")
	_expect_preview(yard, "buyHull", "warden")
	_unhover(buy)
	await create_timer(0.22).timeout
	check(yard._preview_tpl.is_empty(), "a departed hover cannot replace the selected ship later")
	C.RUN["credits"] = 650
	C.shipyardScreen(stop)
	await _resize(Vector2i(1920, 1080), 1.0)
	var order := PreviewOp.plan(C, "buyHull", "warden", -1)
	var ear := CueEar.new()
	root.add_child(ear)
	var old_sound = Kit.sound
	Kit.sound = ear
	var funds: float = C.RUN["credits"]
	_button("buyHull", "warden").pressed.emit()
	Kit.sound = old_sound
	check(ear.heard == ["ui_reward"], "Buy Hull plays exactly one reward cue: " + str(ear.heard))
	ear.free()
	var bought: Dictionary = C.RUN["fleet"].back()
	var numbers := PreviewOp._stats(C, bought)
	check(order["rows"].all(func(row): return is_equal_approx(numbers[row["stat_key"]], row["new"])), "purchased hull has every previewed figure")
	check(funds - C.RUN["credits"] == order["rows"][0]["cost"], "the hull purchase charges the previewed price")
	await _resize(Vector2i(1920, 1080), 1.0)
	check(_yard().selected["uid"] == bought["uid"], "confirming a hull selects the real new ship")
	await _check_flagship_sale(uid)
	await _geometry()
	var damaged := Podium.damage_snapshot({"hp": 10, "yard_sections": {"eng": {"broken": true, "hp": 0, "max": 20}}}, 100)
	check(damaged["sec"]["eng"]["broken"] and damaged["sec"]["prow"].is_empty(), "wear never invents a broken section from total hull")
	_check_bay_span_null_batches()
	_check_glb_lossless_png_audit()
	await _check_loaded_mesh()
	print("SY-A Gantry: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


func _check_partial_repair(ship: Dictionary) -> void:
	ship["hp"] = C.derive(ship)["maxHp"] - 20.0
	C.RUN["credits"] = 9
	C.shipyardScreen(stop)
	ui.render()
	var uid: String = ship["uid"]
	var repair := _button("repair", uid)
	check(not repair.disabled and repair.text == "Repair 18 of 20 for 9", "the visible Repair label shows the partial quote")
	_hover(repair)
	var rows := _preview_labels(_yard()).map(func(l): return l.get_meta("preview_row"))
	var mark := _button("upgradeMk", uid)
	var quote: Dictionary = C.preview_op("upgradeMk", uid)[0]
	check(mark.text == "Mk II for " + C.numstr(quote["cost"]) and mark.disabled and _reason_above(mark, quote["disabled_reason"]), "Mark shows its previewed quote and disabled reason")
	repair.pressed.emit()
	check(rows.size() == 1 and ship["hp"] == rows[0]["new"] and 9.0 - C.RUN["credits"] == rows[0]["cost"], "the partial repair matches its visible hover row and bill")


func _check_flagship_sale(uid: String) -> void:
	_pick(uid)
	var sell := _button("sellShip", uid)
	check(not sell.disabled, "the flagship may be decommissioned with other ships in the fleet")
	if sell.disabled: return
	var previous_count: int = C.RUN["fleet"].size()
	sell.pressed.emit()
	await _resize(Vector2i(1920, 1080), 1.0)
	check(C.modal_d != null and C.modal_d["kind"] == "sell" and C.RUN["fleet"].size() == previous_count, "Decommission asks before selling the flagship")
	var confirm := _action_button(ui.modal_box, "sellConfirm", uid)
	check(confirm != null, "the sale modal offers a confirmation for the selected flagship")
	if confirm == null: return
	confirm.pressed.emit()
	var replacement = C.flagshipOf()
	check(C._ship(uid) == null and C.RUN["fleet"].size() == previous_count - 1, "the confirmed sale removes the old flagship")
	check(replacement != null and replacement["uid"] != uid, "Campaign hands the flag to a remaining ship")
	if replacement == null: return
	await _resize(Vector2i(1920, 1080), 1.0)
	check(_yard().selected["uid"] == replacement["uid"], "the Gantry selects the replacement flagship")
	C.RUN["fleet"] = [replacement]
	C.shipyardScreen(stop)
	await _resize(Vector2i(1920, 1080), 1.0)
	sell = _button("sellShip", replacement["uid"])
	check(sell.disabled and _reason_above(sell, "Keep at least one ship."), "the last ship cannot be decommissioned")


func _geometry() -> void:
	for i in 18:
		var s := C.newShip("warden")
		s["name"] = "A Very Long Ship Name For A Crowded Gantry Test " + str(i)
		C.RUN["fleet"].append(s)
	C.shipyardScreen(stop)
	for specimen in [[Vector2i(1920, 1080), 1.0], [Vector2i(1280, 720), 1.4], [Vector2i(1024, 768), 1.4], [Vector2i(800, 800), 1.4]]:
		await _resize(specimen[0], specimen[1])
		var yard := _yard()
		var screen := Rect2(Vector2.ZERO, Vector2(root.size))
		var bay: Rect2 = yard._stage.get_global_rect()
		# issue 3225 item 6 (RULEBOOK 9.8): the raw hull code is developer surface, shown only with --dev
		check(not yard._bay_code.text.is_empty() and not yard._bay_code.visible, "ship code stays behind the dev flag (--dev)")
		check(yard._roster.get_child_count() == C.RUN["fleet"].size(), "whole fleet reachable in roster at %s" % str(specimen))
		check(yard.market_scroll.get_v_scroll_bar().max_value > yard.market_scroll.size.y, "long roster scrolls at %s" % str(specimen))
		check(bay.size.x > ui.px(200) and bay.size.y > ui.px(220), "bay gets useful room at %s: %s" % [str(specimen), str(bay)])
		if not yard._compact:
			check(screen.encloses(bay) and not bay.intersects(yard._inspector.get_global_rect()), "bay and inspector do not overlap at %s" % str(specimen))
			# issue 3225 item 5: the rail and the inspector keep their own widths; the gantry gets the rest
			var left_w: float = yard.market_scroll.get_parent().size.x
			var insp_w: float = yard._inspector.size.x
			check(bay.size.x > left_w and bay.size.x > insp_w and absf(left_w - yard.market_scroll.get_parent().custom_minimum_size.x) <= 1.0
				and absf(insp_w - yard._inspector.custom_minimum_size.x) <= 1.0,
				"gantry is the widest column at %s (rail %d, bay %d, inspector %d)" % [str(specimen), left_w, bay.size.x, insp_w])
			var repair_box: Control = yard.repair_all.get_parent()
			check(repair_box.size.x <= ui.px(310) + 1.0, "the fleet repair button keeps its own width at %s (%d px)" % [str(specimen), repair_box.size.x])
		else:
			check(yard._narrow_scroll.get_v_scroll_bar().max_value > screen.size.y, "narrow stack remains scrollable")
		for l: Label in _labels(yard):
			check(l.get_theme_font_size("font_size") >= ui.px(17), "readable font floor for " + l.text)


func _capture(out: String) -> void:
	check(not Picture.capture_is_direction_check(), "captures need the real Forward+ GPU renderer")
	check(DirAccess.make_dir_recursive_absolute(out) == OK, "capture folder is writable")
	if fails > 0: return
	await _resize(Vector2i(1920, 1080), 1.0)
	for tpl in ["warden", "ascendant"]:
		var candidates: Array = C.RUN["fleet"].filter(func(s): return s["tpl"] == tpl)
		check(not candidates.is_empty(), tpl + " is in the capture fleet")
		if fails > 0: return
		_pick(candidates[0]["uid"])
		await _frames()
		var podium = _yard()._podium
		podium.spin = false
		check(podium.installed and Age.guard([podium.code]).is_empty(), "installed reviewed hull for " + tpl + " (" + podium.code + ")")
		if fails > 0: return
		_check_projection(podium, true)
		if fails > 0: return
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		check(absf(float(image.get_width()) / float(image.get_height()) - 16.0 / 9.0) < 0.01, "capture is 16:9")
		if fails > 0: return
		image.resize(1280, 720, Image.INTERPOLATE_LANCZOS)
		var file: String = "SY-A_" + podium.code + ".png"
		check(preload("res://tools/picture_provenance.gd").save_png(image, out.path_join(file), Picture.capture_stage()) == OK, "saved " + file)
		print("SY-A " + file)


func _check_bay_span_null_batches() -> void:
	var kit := Podium._bay_kit()
	var holder := Node3D.new()
	Podium._bay_span(holder, kit, "bay_truss_unit", Vector3.ZERO, Vector3(0.0, 2.0, 0.0), 0.26, 0.26, 2, null)
	Podium._bay_span(holder, kit, "bay_orbital_brace", Vector3.ZERO, Vector3(1.0, 1.0, 0.0), 0.16, 0.16, 1)
	var parts := holder.get_children().filter(func(n: Node): return n is MeshInstance3D)
	var truss_count := parts.filter(func(n: Node): return String(n.name).begins_with("bay_truss_unit")).size()
	var brace_count := parts.filter(func(n: Node): return String(n.name).begins_with("bay_orbital_brace")).size()
	check(parts.size() == 3 and truss_count == 2 and brace_count == 1,
		"_bay_span with null or omitted batches falls back cleanly to _bay_part (truss=%d, brace=%d)" % [truss_count, brace_count])
	holder.free()


func _check_loaded_mesh() -> void:
	# CI has no installed hulls. Let ShipView fit one mesh for each real hull class through the yard.
	var manifest := ShipView.manifest()
	var saved := manifest.duplicate(true)
	var codes := {}
	var hulls := {}
	var fleet := [C.newShip("warden"), C.newShip("ascendant")]
	for ship: Dictionary in fleet:
		var cls: String = C.HULLS[ship["tpl"]]["cls"]
		var code := HullTable.code_for(C.factionOfTpl(ship["tpl"]), cls)
		var box := BoxMesh.new()
		box.size = Vector3(10.0, 2.4, 3.8) if cls == "Dreadnought" else Vector3(10.0, 2.0, 3.0)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		var model := "user://gantry_2080_%s_%d.res" % [code, Time.get_ticks_usec()]
		var ok := ResourceSaver.save(mesh, model) == OK
		check(ok, "%s mesh fixture can be saved" % code)
		if ok: hulls[code] = {"res": model}
		codes[ship["uid"]] = code
	manifest.clear()
	manifest["hulls"] = hulls
	C.RUN["fleet"] = fleet
	C.RUN["credits"] = 9
	var escort: Dictionary = fleet[0]
	escort["hp"] = floorf(C.derive(escort)["maxHp"] * 0.35)
	escort["yard_sections"] = {"prow": {"hp": 0.0, "max": 40.0, "broken": true}}
	var settings := SettingsHost.new()
	settings.name = "Main"
	root.add_child(settings)
	C.ensureFlagship()
	C.shipyardScreen(stop)
	await _resize(Vector2i(1920, 1080), 1.0)
	var spans := []
	for ship: Dictionary in fleet:
		var uid: String = ship["uid"]
		_pick(uid)
		await _frames()
		var yard := _yard()
		var stage := yard._podium
		check(yard.selected["uid"] == uid and stage.installed and yard._bay_code.text == codes[uid], "%s selected in the bay" % codes[uid])
		if stage.installed:
			check(not stage.spin, "%s holds still with reduced motion" % codes[uid])
			_check_authored_bay(stage)
			spans.append(stage._bounds.get_longest_axis_size())
			for pitch in [4.0, 18.0, 44.0]:
				stage._pitch = pitch
				stage._frame()
				for yaw in range(-23, 337, 30):
					stage._pivot.rotation_degrees.y = float(yaw)
					_check_projection(stage, yaw == -23 and pitch == 18.0)
			if ship == escort: await _check_projected_wear(ship, stage)
			else:
				_check_bay_swept_clearance_and_corners(stage)
				_check_all_faction_bays(stage, C)
	# The size law (RULEBOOK 7.10a, R491) narrows the gap between an escort and a dreadnought; the yard draws both through it.
	var want := HullTable.drawn_length(codes[fleet[1]["uid"]], C.HULLS[fleet[1]["tpl"]]["cls"]) \
		/ HullTable.drawn_length(codes[fleet[0]["uid"]], C.HULLS[fleet[0]["tpl"]]["cls"])
	check(spans.size() == 2 and want > 1.5 and absf(spans[1] / spans[0] - want) < 0.1 * want,
		"the framing check covers distinct escort and dreadnought scales (%.2f to 1, the size law gives %.2f)"
		% [spans[1] / spans[0] if spans.size() == 2 else 0.0, want])
	settings.free()
	manifest.clear()
	manifest.merge(saved)
	for fixture: Dictionary in hulls.values(): DirAccess.remove_absolute(ProjectSettings.globalize_path(fixture["res"]))


func _check_projected_wear(ship: Dictionary, stage: Podium) -> void:
	var uid: String = ship["uid"]
	var dressing = stage._fx.ship(uid)
	var repair := _button("repair", uid)
	var before := _snapshot()
	var wear: float = dressing.hull_wear
	_hover(repair)
	var projected: float = dressing.hull_wear
	check(projected > 0.0 and projected < wear, "affordable partial repair previews less wear, not a pristine hull")
	check(_snapshot() == before, "model preview leaves the damaged ship, purse and RNG unchanged")
	_unhover(repair)
	check(is_equal_approx(dressing.hull_wear, wear), "leaving hover restores the original wear")
	_hover(repair)
	repair.pressed.emit()
	await _resize(Vector2i(1920, 1080), 1.0)
	var committed := _yard()._podium
	check(committed.installed and is_instance_valid(committed._fx) and is_equal_approx(committed._fx.ship(uid).hull_wear, projected), "committed partial repair has exactly the previewed wear")
	check(not ship.has("yard_sections"), "committed partial repair removes the recorded cutout")


func _check_authored_bay(stage: Podium) -> void:
	# Issue 3598 (refs 3296, 2910): every bay solid is an authored zero-G orbital drydock kit mesh,
	# with zero PrimitiveMesh fallbacks, zero gravity turntable/pedestal/hook crane parts, and Sunward Run 3B
	# recessed multi-tone smoked-glass viewports on both control towers and the service gallery.
	check(is_instance_valid(stage._bay_root), "shipyard bay root exists")
	if not is_instance_valid(stage._bay_root):
		return
	var meshes := stage._bay_root.find_children("*", "MeshInstance3D", true, false)
	var batches := stage._bay_root.find_children("*", "MultiMeshInstance3D", true, false)
	var total_instances := meshes.size()
	var seen := {}
	var bad_prim := 0
	var bad_mat := 0
	var forbidden_seen: Array[String] = []
	var families := [
		"bay_truss_unit", "bay_truss_joint", "bay_keel_rail", "bay_walkway_panel",
		"bay_control_tower", "bay_service_module", "bay_roof_plate",
		"bay_welder_gantry", "bay_umbilical_arm", "bay_mooring_pylon",
		"bay_outrigger_arm", "bay_orbital_brace",
		"bay_beacon_amber", "bay_beacon_red", "bay_floodlight",
	]
	var forbidden := [
		"bay_turntable", "bay_pedestal", "bay_deck_pad", "bay_strut",
		"bay_crane_trolley", "bay_hoist_cable", "bay_crane_hook",
	]
	var kit := Podium._bay_kit()
	for banned in forbidden:
		if kit.has(banned):
			forbidden_seen.append("kit:" + banned)
	var sun_win_parts := {}
	var bay_node := stage._bay_root.get_node_or_null("ShipyardBay") as Node3D
	var void_box := AABB(Vector3(-1.0, -1.65, -1.0), Vector3(2.0, 0.95, 2.0))
	var void_hits := 0
	for node in meshes:
		var mi := node as MeshInstance3D
		if mi.mesh == null or mi.mesh is PrimitiveMesh:
			bad_prim += 1
			continue
		var nm := String(mi.name)
		for banned in forbidden:
			if nm.begins_with(banned):
				forbidden_seen.append(nm)
		for k in families:
			if nm.begins_with(k):
				seen[k] = true
		if bay_node != null and mi.get_parent() == bay_node:
			var local_box: AABB = mi.transform * mi.mesh.get_aabb()
			if local_box.intersects(void_box):
				void_hits += 1
		for si in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(si)
			if not (mat is BaseMaterial3D) or not mat.has_meta("look_hull"):
				bad_mat += 1
			elif mat.resource_name == "p3_sun_window" or mat.resource_name.begins_with("p3_sun_window."):
				var bm := mat as BaseMaterial3D
				if bm.emission_enabled and bm.emission_texture != null and bm.emission_energy_multiplier <= 1.05:
					if nm.begins_with("bay_control_tower"):
						sun_win_parts["bay_control_tower"] = true
					elif nm.begins_with("bay_service_module"):
						sun_win_parts["bay_service_module"] = true
	for node in batches:
		var mmi := node as MultiMeshInstance3D
		var mm := mmi.multimesh
		if mm == null or mm.mesh == null or mm.mesh is PrimitiveMesh:
			bad_prim += 1
			continue
		total_instances += mm.instance_count
		var nm := String(mmi.name)
		for banned in forbidden:
			if nm.begins_with(banned):
				forbidden_seen.append(nm)
		for k in families:
			if nm.begins_with(k):
				seen[k] = true
		if bay_node != null and mmi.get_parent() == bay_node:
			var mesh_aabb := mm.mesh.get_aabb()
			for inst_xf: Transform3D in _batch_transforms(mmi):
				var inst_box: AABB = inst_xf * mesh_aabb
				if inst_box.intersects(void_box):
					void_hits += 1
		for si in mm.mesh.get_surface_count():
			var mat := mmi.material_override if mmi.material_override != null else mm.mesh.surface_get_material(si)
			if not (mat is BaseMaterial3D) or not mat.has_meta("look_hull"):
				bad_mat += 1
	check(total_instances >= 40, "shipyard bay places authored kit instances (%d)" % total_instances)
	check(not batches.is_empty(), "shipyard bay batches repeated authored trusses (%d batches)" % batches.size())
	check(bad_prim == 0, "shipyard bay contains zero PrimitiveMesh/BoxMesh fallbacks (%d)" % bad_prim)
	check(bad_mat == 0, "every shipyard bay surface carries an authored hull-finish material (%d missing)" % bad_mat)
	check(seen.size() == families.size(), "all zero-G orbital drydock part families are placed (%d/%d)" % [seen.size(), families.size()])
	check(forbidden_seen.is_empty(), "no gravity turntable pedestal or hook crane parts remain (%s)" % str(forbidden_seen))
	check(void_hits == 0, "central zero-G space void beneath the ship stays completely open (%d hits)" % void_hits)
	check(sun_win_parts.has("bay_control_tower") and sun_win_parts.has("bay_service_module"),
		"control tower and service gallery carry Run 3B multi-tone p3_sun_window emission textures (%s)" % str(sun_win_parts.keys()))
	# Framing check: all top-rail amber beacons and red tower beacons stay uncropped below y = 0 at rest pitch.
	var cam := stage._camera
	var rect := cam.get_viewport().get_visible_rect()
	if rect.size.x > 0.0 and rect.size.y > 0.0:
		var beacon_count := 0
		for node in meshes:
			var mi := node as MeshInstance3D
			if not (String(mi.name).begins_with("bay_beacon_amber") or String(mi.name).begins_with("bay_beacon_red")):
				continue
			beacon_count += 1
			var aabb := mi.mesh.get_aabb()
			var min_y := INF
			for ci in 8:
				var pt := cam.unproject_position(mi.global_transform * aabb.get_endpoint(ci))
				min_y = minf(min_y, pt.y)
			check(min_y >= 2.0, "%s stays below top border y=0 (min_y=%.1f)" % [String(mi.name), min_y])
		check(beacon_count == 5, "all five bay beacons checked for top-edge framing (%d)" % beacon_count)


func _batch_transforms(mmi: MultiMeshInstance3D) -> Array:
	if mmi.has_meta("instance_transforms"):
		return mmi.get_meta("instance_transforms") as Array
	var out: Array = []
	var mm := mmi.multimesh
	if mm != null:
		for idx in mm.instance_count:
			out.append(mm.get_instance_transform(idx))
	return out


func _check_bay_swept_clearance_and_corners(stage: Podium, bay_label := "industrial", check_walkways := true) -> void:
	# Issue 3598 & 3648:
	# 1) Deterministic 360-deg swept clearance of every transformed exported bay vertex against the
	#    dreadnought box (yaw 0..358 deg, every 2 deg) and continuous swept yaw cylinder at narrow and wide aspects.
	# 2) Zero coplanar deck/plate overlap at rear walkway corners (R549 edge-to-edge rule) and z=3.6 front rail.
	var saved_side := stage._bay_side
	var saved_top := stage._bay_top
	var k := stage._bounds.get_longest_axis_size() / Podium.BAY_SHIP
	var inv_k := 1.0 / maxf(k, 0.001)
	var box_center_world := stage._bounds.get_center()
	var box_half_world := stage._bounds.size * 0.5
	var ship_swept_r := Vector2(box_half_world.x, box_half_world.z).length() * inv_k
	var ship_half_h := box_half_world.y * inv_k
	var cos_tab := PackedFloat32Array()
	var sin_tab := PackedFloat32Array()
	cos_tab.resize(180)
	sin_tab.resize(180)
	for yi in 180:
		var rad := deg_to_rad(float(yi * 2))
		cos_tab[yi] = cos(rad)
		sin_tab[yi] = sin(rad)
	var mesh_verts_cache := {}
	var mesh_top_faces_cache := {}
	var aspects := [
		["narrow_0.816", Podium.BAY_ASPECT],
		["narrow_1.050", Podium.BAY_FIT_MAX],
		["wide_1044x771", 1044.0 / 771.0],
		["wide_16x9", 16.0 / 9.0],
	]
	for spec in aspects:
		var label: String = "%s/%s" % [bay_label, spec[0]]
		var aspect: float = spec[1]
		var fit := clampf(aspect, Podium.BAY_ASPECT, Podium.BAY_FIT_MAX)
		var side := Podium.BAY_SIDE * maxf(aspect, Podium.BAY_ASPECT) / fit
		var top := Podium.BAY_TOP * Podium.BAY_ASPECT / fit
		stage._build_gantry(stage._bay_world, side, top)
		var bay_node := stage._bay_root.get_node_or_null("ShipyardBay") as Node3D
		check(bay_node != null, "ShipyardBay exists for clearance check at " + label)
		if bay_node == null:
			continue
		var bay_xf := bay_node.transform
		var instances: Array = []
		for node in stage._bay_root.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			if mi.mesh != null and mi.get_parent() == bay_node:
				instances.append([String(mi.name), mi.mesh, mi.transform])
		for node in stage._bay_root.find_children("*", "MultiMeshInstance3D", true, false):
			var mmi := node as MultiMeshInstance3D
			if mmi.multimesh != null and mmi.multimesh.mesh != null and mmi.get_parent() == bay_node:
				var base_name := String(mmi.name)
				var xfs := _batch_transforms(mmi)
				for idx in xfs.size():
					instances.append(["%s[%d]" % [base_name, idx], mmi.multimesh.mesh, xfs[idx]])

		var min_cyl_all := INF
		var min_cyl_rig := INF
		var min_box_all := INF
		var worst_part := ""
		var worst_yaw := 0
		var worst_rig_part := ""
		var walkway_boxes: Array[AABB] = []
		var walkway_top_ys: Array = []
		var front_truss_x_ranges: Array = []

		for item in instances:
			var part_name: String = item[0]
			var mesh: Mesh = item[1]
			var inst_xf: Transform3D = item[2]
			var mid := mesh.get_instance_id()
			if not mesh_verts_cache.has(mid):
				var verts := PackedVector3Array()
				var top_ys := PackedFloat32Array()
				for si in mesh.get_surface_count():
					var arr := mesh.surface_get_arrays(si)
					if arr.is_empty():
						continue
					var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
					verts.append_array(sv)
					var idx_arr: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
					if check_walkways and part_name.begins_with("bay_walkway_panel"):
						var tri_count := (idx_arr.size() / 3) if not idx_arr.is_empty() else (sv.size() / 3)
						for ti in tri_count:
							var v0 := sv[idx_arr[ti * 3]] if not idx_arr.is_empty() else sv[ti * 3]
							var v1 := sv[idx_arr[ti * 3 + 1]] if not idx_arr.is_empty() else sv[ti * 3 + 1]
							var v2 := sv[idx_arr[ti * 3 + 2]] if not idx_arr.is_empty() else sv[ti * 3 + 2]
							var fn := (v1 - v0).cross(v2 - v0)
							if fn.length_squared() > 1e-10 and absf(fn.normalized().y) > 0.95:
								top_ys.append((v0.y + v1.y + v2.y) / 3.0)
				mesh_verts_cache[mid] = verts
				mesh_top_faces_cache[mid] = top_ys

			var verts: PackedVector3Array = mesh_verts_cache[mid]
			var is_rig := (
				part_name.begins_with("bay_umbilical_arm")
				or part_name.begins_with("bay_mooring_pylon")
				or part_name.begins_with("bay_welder_gantry")
				or part_name.begins_with("bay_outrigger_arm")
				or part_name.begins_with("chorus_feeder_tendril")
				or part_name.begins_with("chorus_bio_polyp")
				or part_name.begins_with("chorus_crown_cilia")
				or part_name.begins_with("chorus_tendon_bridge")
				or part_name.begins_with("chorus_cradle_rib")
				or part_name.begins_with("eclipse_tether_emitter")
				or part_name.begins_with("eclipse_grav_pylon")
				or part_name.begins_with("eclipse_crown_projector")
				or part_name.begins_with("eclipse_phase_arc")
				or part_name.begins_with("glass_filament_tether")
				or part_name.begins_with("glass_kiln_pylon")
				or part_name.begins_with("glass_prism_crown")
				or part_name.begins_with("glass_cantilever_cane")
				or part_name.begins_with("glass_kiln_arch")
			)
			for v_local in verts:
				var v_bay: Vector3 = inst_xf * v_local
				var dr := Vector2(v_bay.x, v_bay.z).length() - ship_swept_r
				var dy := absf(v_bay.y) - ship_half_h
				var cyl_d := maxf(dr, dy) if (dr <= 0.0 and dy <= 0.0) else Vector2(maxf(dr, 0.0), maxf(dy, 0.0)).length()
				if cyl_d < min_cyl_all:
					min_cyl_all = cyl_d
				if is_rig and cyl_d < min_cyl_rig:
					min_cyl_rig = cyl_d
					worst_rig_part = part_name
				if is_rig or cyl_d < 0.65:
					var w_pt: Vector3 = bay_xf * v_bay
					var qy := absf(w_pt.y - box_center_world.y) - box_half_world.y
					for yi in 180:
						var c := cos_tab[yi]
						var s := sin_tab[yi]
						var px := w_pt.x * c + w_pt.z * s
						var pz := -w_pt.x * s + w_pt.z * c
						var qx := absf(px - box_center_world.x) - box_half_world.x
						var qz := absf(pz - box_center_world.z) - box_half_world.z
						var bd: float
						if qx <= 0.0 and qy <= 0.0 and qz <= 0.0:
							bd = maxf(qx, maxf(qy, qz)) * inv_k
						else:
							bd = Vector3(maxf(qx, 0.0), maxf(qy, 0.0), maxf(qz, 0.0)).length() * inv_k
						if bd < min_box_all:
							min_box_all = bd
							worst_part = part_name
							worst_yaw = yi * 2

			if check_walkways:
				if part_name.begins_with("bay_walkway_panel"):
					walkway_boxes.append(inst_xf * mesh.get_aabb())
					var base_ys: PackedFloat32Array = mesh_top_faces_cache[mid]
					var world_ys := PackedFloat32Array()
					world_ys.resize(base_ys.size())
					for fi in base_ys.size():
						world_ys[fi] = (inst_xf * Vector3(0.0, base_ys[fi], 0.0)).y
					walkway_top_ys.append(world_ys)
				elif part_name.begins_with("bay_truss_unit"):
					var tbox := inst_xf * mesh.get_aabb()
					var tc := tbox.get_center()
					if absf(tc.z - 3.6) < 0.15 and absf(tc.y - (-1.72)) < 0.15:
						front_truss_x_ranges.append(Vector2(tbox.position.x, tbox.end.x))

		print("SY-A clearance %s: min_box=%.4f (part=%s yaw=%d) min_cyl_all=%.4f min_cyl_rig=%.4f (rig=%s)"
			% [label, min_box_all, worst_part, worst_yaw, min_cyl_all, min_cyl_rig, worst_rig_part])
		check(min_box_all >= 0.20, "dreadnought 360-deg yaw clearance >= 0.20 at %s (min=%.4f part=%s yaw=%d)" % [label, min_box_all, worst_part, worst_yaw])
		check(min_cyl_rig >= 0.20, "servicing rig swept clearance >= 0.20 at %s (min=%.4f part=%s)" % [label, min_cyl_rig, worst_rig_part])
		check(min_cyl_all >= 0.20, "all bay parts swept cylinder clearance >= 0.20 at %s (min=%.4f)" % [label, min_cyl_all])

		if check_walkways:
			# Rear corner walkway edge-to-edge zero coplanar overlap check (R549)
			var walkway_aabb_overlaps := 0
			var coplanar_deck_overlaps := 0
			var rear_max_z := -INF
			var flank_min_z := INF
			var rear_count := 0
			var flank_count := 0
			for i in walkway_boxes.size():
				var bi := walkway_boxes[i]
				if bi.get_center().z < -2.85:
					rear_count += 1
					rear_max_z = maxf(rear_max_z, bi.end.z)
				else:
					flank_count += 1
					flank_min_z = minf(flank_min_z, bi.position.z)
				for j in range(i + 1, walkway_boxes.size()):
					var bj := walkway_boxes[j]
					var ox := minf(bi.end.x, bj.end.x) - maxf(bi.position.x, bj.position.x)
					var oy := minf(bi.end.y, bj.end.y) - maxf(bi.position.y, bj.position.y)
					var oz := minf(bi.end.z, bj.end.z) - maxf(bi.position.z, bj.position.z)
					if ox > 0.002 and oy > 0.002 and oz > 0.002:
						walkway_aabb_overlaps += 1
						var yi_arr: PackedFloat32Array = walkway_top_ys[i]
						var yj_arr: PackedFloat32Array = walkway_top_ys[j]
						var found_coplanar := false
						for ya in yi_arr:
							for yb in yj_arr:
								if absf(ya - yb) < 0.005:
									found_coplanar = true
									break
							if found_coplanar:
								break
						if found_coplanar:
							coplanar_deck_overlaps += 1
			var front_truss_overlaps := 0
			for i in front_truss_x_ranges.size():
				var ri: Vector2 = front_truss_x_ranges[i]
				for j in range(i + 1, front_truss_x_ranges.size()):
					var rj: Vector2 = front_truss_x_ranges[j]
					if minf(ri.y, rj.y) - maxf(ri.x, rj.x) > 0.005:
						front_truss_overlaps += 1
			check(rear_count >= 4 and flank_count >= 8, "rear and flank walkway runs present at %s (rear=%d flank=%d)" % [label, rear_count, flank_count])
			check(walkway_aabb_overlaps == 0 and coplanar_deck_overlaps == 0,
				"zero overlapping rear corner deck plates at %s (aabb=%d coplanar=%d)" % [label, walkway_aabb_overlaps, coplanar_deck_overlaps])
			check(absf(flank_min_z - rear_max_z) <= 0.002,
				"flank and rear walkway runs meet edge-to-edge at %s (rear_max_z=%.4f flank_min_z=%.4f)" % [label, rear_max_z, flank_min_z])
			check(front_truss_overlaps == 0, "zero collinear truss overlap at z=3.6 for %s (%d)" % [label, front_truss_overlaps])

	stage._build_gantry(stage._bay_world, saved_side, saved_top)


func _check_glb_lossless_png_audit() -> void:
	# RULEBOOK 3.14: verify every normal, ORM (metallicRoughness), occlusion, and emissive texture
	# across all 4 shipyard bay GLBs exports strictly as lossless PNG (MIME + binary PNG magic bytes).
	var png_magic := PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
	for kit_id: String in ["industrial", "chorus", "eclipse", "glasswright"]:
		var res_path := str(Podium.BAY_KIT_PATHS[kit_id])
		check(FileAccess.file_exists(res_path), "shipyard GLB exists on disk: " + res_path)
		if not FileAccess.file_exists(res_path):
			continue
		var bytes := FileAccess.get_file_as_bytes(res_path)
		check(bytes.size() > 28, "GLB has valid length (%s: %d bytes)" % [kit_id, bytes.size()])
		var magic := bytes.decode_u32(0)
		var version := bytes.decode_u32(4)
		check(magic == 0x46546C67 and version == 2, "GLB v2 header valid for %s" % kit_id)
		var json_len := bytes.decode_u32(12)
		var json_type := bytes.decode_u32(16)
		check(json_type == 0x4E4F534A and 20 + json_len <= bytes.size(), "GLB JSON chunk valid for %s" % kit_id)
		var json_str := bytes.slice(20, 20 + json_len).get_string_from_utf8()
		var parsed: Variant = JSON.parse_string(json_str)
		check(parsed is Dictionary, "GLB JSON parses for %s" % kit_id)
		if not (parsed is Dictionary):
			continue
		var g: Dictionary = parsed
		var bin_off := 20 + json_len
		var bin_len := bytes.decode_u32(bin_off)
		var bin_type := bytes.decode_u32(bin_off + 4)
		check(bin_type == 0x004E4942 and bin_off + 8 + bin_len <= bytes.size(), "GLB BIN chunk valid for %s" % kit_id)
		var bin_start := bin_off + 8
		var textures: Array = g.get("textures", [])
		var images: Array = g.get("images", [])
		var views: Array = g.get("bufferViews", [])
		var mats: Array = g.get("materials", [])
		var lossless_img_idxs := {}
		for mat_v in mats:
			var m: Dictionary = mat_v
			var pbr: Dictionary = m.get("pbrMetallicRoughness", {})
			for tex_ref in [
				m.get("normalTexture", null),
				m.get("occlusionTexture", null),
				m.get("emissiveTexture", null),
				pbr.get("metallicRoughnessTexture", null),
			]:
				if tex_ref is Dictionary and tex_ref.has("index"):
					var t_idx := int(tex_ref["index"])
					if t_idx >= 0 and t_idx < textures.size():
						lossless_img_idxs[int((textures[t_idx] as Dictionary).get("source", -1))] = true
		var png_count := 0
		var jpg_count := 0
		var lossless_bad := 0
		var magic_bad := 0
		for ii in images.size():
			var img: Dictionary = images[ii]
			var mime := str(img.get("mimeType", ""))
			var bv_idx := int(img.get("bufferView", -1))
			check(bv_idx >= 0 and bv_idx < views.size(), "%s image %d has embedded bufferView" % [kit_id, ii])
			if bv_idx < 0 or bv_idx >= views.size():
				continue
			var bv: Dictionary = views[bv_idx]
			var off := bin_start + int(bv.get("byteOffset", 0))
			var hdr := bytes.slice(off, mini(off + 8, bytes.size()))
			var is_png := hdr == png_magic
			var is_jpg := hdr.size() >= 2 and hdr[0] == 0xFF and hdr[1] == 0xD8
			if mime == "image/png":
				png_count += 1
				if not is_png:
					magic_bad += 1
			elif mime == "image/jpeg":
				jpg_count += 1
				if not is_jpg:
					magic_bad += 1
			else:
				magic_bad += 1
			if lossless_img_idxs.has(ii) and (mime != "image/png" or not is_png):
				lossless_bad += 1
		print("SY-A GLB audit %s: bytes=%d images=%d png=%d jpg=%d lossless_data_maps=%d bad=%d"
			% [kit_id, bytes.size(), images.size(), png_count, jpg_count, lossless_img_idxs.size(), lossless_bad + magic_bad])
		check(lossless_img_idxs.size() >= 12, "%s GLB has >= 12 lossless normal/ORM/emissive maps (%d)" % [kit_id, lossless_img_idxs.size()])
		check(lossless_bad == 0 and magic_bad == 0,
			"%s GLB passes 100%% lossless PNG audit (lossless_bad=%d magic_bad=%d)" % [kit_id, lossless_bad, magic_bad])


func _check_all_faction_bays(stage: Podium, campaign) -> void:
	# Issue 3648: verify all 6 factions deterministically select their bay kit, distinct geometry,
	# distinct faction lighting/palette mood, >= 0.20 swept clearance on all 4 GLBs, uncropped beacons,
	# and zero orphan nodes across repeated live faction switching.
	var expected := {
		"voidsworn": {
			"kit": "industrial",
			"families": [
				"bay_truss_unit", "bay_truss_joint", "bay_keel_rail", "bay_walkway_panel",
				"bay_control_tower", "bay_service_module", "bay_roof_plate",
				"bay_welder_gantry", "bay_umbilical_arm", "bay_mooring_pylon",
				"bay_outrigger_arm", "bay_orbital_brace",
				"bay_beacon_amber", "bay_beacon_red", "bay_floodlight",
			],
			"forbidden": ["chorus_", "eclipse_", "glass_", "bay_turntable", "bay_pedestal", "bay_crane_hook"],
			"beacon_prefixes": ["bay_beacon_amber", "bay_beacon_red"],
		},
		"hegemony": {
			"kit": "industrial",
			"families": [
				"bay_truss_unit", "bay_truss_joint", "bay_keel_rail", "bay_walkway_panel",
				"bay_control_tower", "bay_service_module", "bay_roof_plate",
				"bay_welder_gantry", "bay_umbilical_arm", "bay_mooring_pylon",
				"bay_outrigger_arm", "bay_orbital_brace",
				"bay_beacon_amber", "bay_beacon_red", "bay_floodlight",
			],
			"forbidden": ["chorus_", "eclipse_", "glass_", "bay_turntable", "bay_pedestal", "bay_crane_hook"],
			"beacon_prefixes": ["bay_beacon_amber", "bay_beacon_red"],
		},
		"corsair": {
			"kit": "industrial",
			"families": [
				"bay_truss_unit", "bay_truss_joint", "bay_keel_rail", "bay_walkway_panel",
				"bay_control_tower", "bay_service_module", "bay_roof_plate",
				"bay_welder_gantry", "bay_umbilical_arm", "bay_mooring_pylon",
				"bay_outrigger_arm", "bay_orbital_brace",
				"bay_beacon_amber", "bay_beacon_red", "bay_floodlight",
			],
			"forbidden": ["chorus_", "eclipse_", "glass_", "bay_turntable", "bay_pedestal", "bay_crane_hook"],
			"beacon_prefixes": ["bay_beacon_amber", "bay_beacon_red"],
		},
		"chorus": {
			"kit": "chorus",
			"families": [
				"chorus_cradle_rib", "chorus_overhead_arch", "chorus_spine_segment", "chorus_root_node",
				"chorus_brood_pillar", "chorus_incubator_sac", "chorus_canopy_frond", "chorus_feeder_tendril",
				"chorus_bio_polyp", "chorus_tendon_bridge", "chorus_spore_lantern", "chorus_crown_cilia",
			],
			"forbidden": ["bay_truss", "bay_walkway", "bay_keel_rail", "bay_turntable", "bay_pedestal", "bay_crane_hook"],
			"beacon_prefixes": ["chorus_spore_lantern"],
		},
		"deathless": {
			"kit": "eclipse",
			"families": [
				"eclipse_phase_arc", "eclipse_overhead_ring", "eclipse_spine_bar", "eclipse_anchor_node",
				"eclipse_monolith_pillar", "eclipse_archive_vault", "eclipse_shade_baffle", "eclipse_tether_emitter",
				"eclipse_grav_pylon", "eclipse_crown_projector", "eclipse_phase_beacon", "eclipse_lens_projector",
			],
			"forbidden": ["bay_truss", "bay_walkway", "bay_keel_rail", "bay_turntable", "bay_pedestal", "bay_crane_hook"],
			"beacon_prefixes": ["eclipse_phase_beacon"],
		},
		"ithar": {
			"kit": "glasswright",
			"families": [
				"glass_kiln_arch", "glass_overhead_vault", "glass_prism_rib", "glass_lens_node",
				"glass_kiln_spire", "glass_refraction_gallery", "glass_canopy_lens", "glass_filament_tether",
				"glass_kiln_pylon", "glass_cantilever_cane", "glass_prism_crown", "glass_refraction_beacon",
				"glass_kiln_lamp",
			],
			"forbidden": ["bay_truss", "bay_walkway", "bay_keel_rail", "bay_turntable", "bay_pedestal", "bay_crane_hook"],
			"beacon_prefixes": ["glass_refraction_beacon"],
		},
	}
	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var lighting_sigs := {}
	var industrial_beacon_cols := {}
	var checked_clearance_kits := {"industrial": true}
	var void_box := AABB(Vector3(-1.0, -1.65, -1.0), Vector3(2.0, 0.95, 2.0))
	for fac: String in ["voidsworn", "hegemony", "corsair", "chorus", "deathless", "ithar"]:
		var spec: Dictionary = expected[fac]
		var want_kit: String = spec["kit"]
		check(Podium.bay_kit_id_for(fac) == want_kit, "%s maps to kit %s" % [fac, want_kit])
		check(Podium.bay_kit_path_for(fac) == Podium.BAY_KIT_PATHS[want_kit], "%s maps to GLB %s" % [fac, Podium.BAY_KIT_PATHS[want_kit]])
		stage.set_bay_faction(fac)
		stage._pitch = 18.0
		stage._frame()
		check(stage.bay_faction() == fac and stage.bay_kit_id() == want_kit, "stage swapped cleanly to %s (%s)" % [fac, want_kit])
		check(stage._bay_root.get_meta("bay_faction", "") == fac and stage._bay_root.get_meta("bay_kit_id", "") == want_kit,
			"%s bay root metadata matches" % fac)
		var preset := Podium.bay_preset_for(fac)
		check(stage._key.light_color.is_equal_approx(preset["key_color"]), "%s key light matches faction preset" % fac)
		check(stage._fill.light_color.is_equal_approx(preset["fill_color"]), "%s fill light matches faction preset" % fac)
		check(stage._env.ambient_light_color.is_equal_approx(preset["ambient_color"]), "%s ambient light matches faction preset" % fac)
		var lsig := "%s|%s|%s|%s" % [
			stage._key.light_color.to_html(),
			stage._fill.light_color.to_html(),
			stage._env.ambient_light_color.to_html(),
			(preset["rim_color"] as Color).to_html(),
		]
		check(not lighting_sigs.has(lsig), "%s has a unique lighting preset (%s)" % [fac, lsig])
		lighting_sigs[lsig] = fac

		var bay_node := stage._bay_root.get_node_or_null("ShipyardBay") as Node3D
		var meshes := stage._bay_root.find_children("*", "MeshInstance3D", true, false)
		var batches := stage._bay_root.find_children("*", "MultiMeshInstance3D", true, false)
		var spots := stage._bay_root.find_children("*", "SpotLight3D", true, false)
		check(spots.size() == 4, "%s bay installs 4 faction spotlights (%d)" % [fac, spots.size()])
		var seen := {}
		var bad_prim := 0
		var bad_mat := 0
		var bad_rim_layer := 0
		var forbidden_hits: Array[String] = []
		var void_hits := 0
		var total_instances := meshes.size()
		var families: Array = spec["families"]
		var forbidden: Array = spec["forbidden"]
		var beacon_prefixes: Array = spec["beacon_prefixes"]

		for node in meshes:
			var mi := node as MeshInstance3D
			if mi.mesh == null or mi.mesh is PrimitiveMesh:
				bad_prim += 1
				continue
			var nm := String(mi.name)
			for b in forbidden:
				if nm.begins_with(b):
					forbidden_hits.append(nm)
			for k in families:
				if nm.begins_with(k):
					seen[k] = true
			if bay_node != null and mi.get_parent() == bay_node:
				if (mi.transform * mi.mesh.get_aabb()).intersects(void_box):
					void_hits += 1
			for si in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(si)
				if not (mat is BaseMaterial3D) or not mat.has_meta("look_hull"):
					bad_mat += 1
				elif want_kit == "industrial" and nm.begins_with("bay_beacon_amber") and (mat.resource_name == "bay_glow_amber" or mat.resource_name.begins_with("bay_glow_amber.")):
					industrial_beacon_cols[fac] = (mat as BaseMaterial3D).emission.to_html()

		for node in batches:
			var mmi := node as MultiMeshInstance3D
			var mm := mmi.multimesh
			if mm == null or mm.mesh == null or mm.mesh is PrimitiveMesh:
				bad_prim += 1
				continue
			total_instances += mm.instance_count
			var nm := String(mmi.name)
			for b in forbidden:
				if nm.begins_with(b):
					forbidden_hits.append(nm)
			for k in families:
				if nm.begins_with(k):
					seen[k] = true
			if fac == "ithar" and (mmi.layers & Podium.Look.RIM_SOFT_LAYER) != 0:
				bad_rim_layer += 1
			if bay_node != null and mmi.get_parent() == bay_node:
				var mesh_aabb := mm.mesh.get_aabb()
				for inst_xf: Transform3D in _batch_transforms(mmi):
					if (inst_xf * mesh_aabb).intersects(void_box):
						void_hits += 1
			for si in mm.mesh.get_surface_count():
				var mat := mmi.material_override if mmi.material_override != null else mm.mesh.surface_get_material(si)
				if not (mat is BaseMaterial3D) or not mat.has_meta("look_hull"):
					bad_mat += 1

		check(total_instances >= 30, "%s bay places authored kit instances (%d)" % [fac, total_instances])
		check(not batches.is_empty(), "%s bay uses MultiMesh batching (%d batches)" % [fac, batches.size()])
		check(bad_prim == 0, "%s bay has zero PrimitiveMesh fallbacks (%d)" % [fac, bad_prim])
		check(bad_mat == 0, "%s bay has zero non-Look materials (%d)" % [fac, bad_mat])
		check(bad_rim_layer == 0, "%s Glasswright batch honors look_rim_none (%d)" % [fac, bad_rim_layer])
		check(seen.size() == families.size(), "%s bay places all authored part families (%d/%d)" % [fac, seen.size(), families.size()])
		check(forbidden_hits.is_empty(), "%s bay has zero forbidden/cross-faction parts (%s)" % [fac, str(forbidden_hits)])
		check(void_hits == 0, "%s bay keeps central zero-G void open (%d hits)" % [fac, void_hits])

		# Top-edge beacon framing check at rest pitch
		var cam := stage._camera
		var rect := cam.get_viewport().get_visible_rect()
		if rect.size.x > 0.0 and rect.size.y > 0.0:
			var beacon_count := 0
			for node in meshes:
				var mi := node as MeshInstance3D
				var nm := String(mi.name)
				var is_beacon := false
				for bp in beacon_prefixes:
					if nm.begins_with(bp):
						is_beacon = true
						break
				if not is_beacon:
					continue
				beacon_count += 1
				var aabb := mi.mesh.get_aabb()
				var min_y := INF
				for ci in 8:
					var pt := cam.unproject_position(mi.global_transform * aabb.get_endpoint(ci))
					min_y = minf(min_y, pt.y)
				check(min_y >= 2.0, "%s/%s stays below top border y=0 (min_y=%.1f)" % [fac, nm, min_y])
			check(beacon_count == 5, "%s bay checks all 5 beacons for top-edge framing (%d)" % [fac, beacon_count])

		# Full 360-degree dreadnought swept clearance check (>= 0.20) on each distinct GLB bay kit
		if not checked_clearance_kits.has(want_kit):
			checked_clearance_kits[want_kit] = true
			_check_bay_swept_clearance_and_corners(stage, want_kit, false)

	check(industrial_beacon_cols.size() == 3
		and industrial_beacon_cols["voidsworn"] != industrial_beacon_cols["hegemony"]
		and industrial_beacon_cols["voidsworn"] != industrial_beacon_cols["corsair"]
		and industrial_beacon_cols["hegemony"] != industrial_beacon_cols["corsair"],
		"industrial factions apply distinct beacon palettes (%s)" % str(industrial_beacon_cols))

	# Verify deterministic faction selection on fresh Podium.setup across all 6 faction hull templates
	var fac_templates := {
		"voidsworn": "ascendant",
		"hegemony": "h_picket",
		"corsair": "c_raider",
		"chorus": "b_drone",
		"deathless": "d_scythe",
		"ithar": "i_wisp",
	}
	var probe_manifest := ShipView.manifest()
	var added_codes: Array[String] = []
	var added_files: Array[String] = []
	for fac: String in fac_templates:
		var tpl: String = fac_templates[fac]
		if not campaign.HULLS.has(tpl):
			continue
		var cls := str(campaign.HULLS[tpl].get("cls", "Frigate"))
		var code := HullTable.code_for(fac, cls)
		if not probe_manifest["hulls"].has(code):
			var box := BoxMesh.new()
			box.size = Vector3(10.0, 2.0, 3.0)
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
			var fpath := "user://gantry_3648_%s_%d.res" % [code, Time.get_ticks_usec()]
			if ResourceSaver.save(mesh, fpath) == OK:
				probe_manifest["hulls"][code] = {"res": fpath}
				added_codes.append(code)
				added_files.append(fpath)
		var probe := Podium.new()
		probe.size = Vector2(960, 720)
		root.add_child(probe)
		probe.setup(campaign, campaign.newShip(tpl), Color.WHITE, true, true)
		check(probe.installed and probe.bay_faction() == fac and probe.bay_kit_id() == expected[fac]["kit"],
			"Podium.setup auto-selects %s bay (%s) for %s" % [fac, expected[fac]["kit"], tpl])
		root.remove_child(probe)
		probe.free()
	for c_code in added_codes:
		probe_manifest["hulls"].erase(c_code)
	for fp in added_files:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(fp))

	# Switch back to voidsworn and verify zero leaked orphan nodes
	stage.set_bay_faction("voidsworn")
	stage._frame()
	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	check(orphans_after <= orphans_before,
		"zero orphan nodes leaked across 6-faction bay swaps (before=%d after=%d)" % [orphans_before, orphans_after])


func _check_projection(stage: Podium, check_fill: bool) -> void:
	var camera := stage._camera
	var rect := camera.get_viewport().get_visible_rect()
	var points := Rect2(camera.unproject_position(stage._pivot.to_global(stage._bounds.get_endpoint(0))), Vector2.ZERO)
	for i in range(1, 8):
		points = points.expand(camera.unproject_position(stage._pivot.to_global(stage._bounds.get_endpoint(i))))
	check(rect.encloses(points), stage.code + " mesh bounds fit the bay")
	if check_fill and rect.size.x > 0.0 and rect.size.y > 0.0:
		check(maxf(points.size.x / rect.size.x, points.size.y / rect.size.y) > 0.6, stage.code + " fills the bay from the opening angle")


func _reason_above(button: Button, reason: String) -> bool:
	if button == null or button.get_index() == 0: return false
	var previous := button.get_parent().get_child(button.get_index() - 1)
	return previous is Label and previous.text == reason


func _expect_preview(yard: Yard, action: String, key: String, slot := -1) -> void:
	var cmd := "equip" if action == "refit" else action
	var arg := "%d:%s" % [slot, key] if action == "refit" else key
	var button := _button(cmd, arg)
	check(button != null, "candidate button for " + action)
	if button == null: return
	var before := _snapshot()
	_hover(button)
	var rows: Array = PreviewOp.plan(C, action, key, slot)["rows"]
	var expected := rows.filter(func(r): return not is_zero_approx(float(r["delta"])))
	var actual := _preview_labels(yard).map(func(l): return l.get_meta("preview_row"))
	check(actual == expected, action + " renders the PreviewOp rows exactly")
	check(_snapshot() == before, action + " preview is read-only")
	_unhover(button)


func _pick(uid: String) -> void:
	var matches: Array = _yard().find_children("*", "Button", true, false).filter(func(b): return b.get_meta("yard_ship", "") == uid)
	check(matches.size() == 1, "one fleet row for " + uid)
	if not matches.is_empty(): matches[0].pressed.emit()


func _hover(button: Button) -> void: button.get_parent().mouse_entered.emit()
func _unhover(button: Button) -> void: button.get_parent().mouse_exited.emit()
func _labels(n: Node) -> Array: return n.find_children("*", "Label", true, false)
func _preview_labels(yard: Yard) -> Array: return _labels(yard).filter(func(l): return l.has_meta("preview_row"))
func _meter_keys(yard: Yard) -> Array: return yard._meters.keys()
func _snapshot() -> String: return C.save_text() + "|" + str(C.rng.rng_s) + "|" + str(C.UID)


func _yard() -> Yard:
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion(): return child
	return null


func _button(action: String, arg: String) -> Button:
	return _action_button(_yard(), action, arg)


func _action_button(under: Node, action: String, arg: String) -> Button:
	for b in under.find_children("*", "Button", true, false):
		if b.get_meta("press_act", "") == action and b.get_meta("press_arg", "") == arg: return b
	return null


func _resize(res: Vector2i, scale: float) -> void:
	root.size = res
	UiScale.set_player(scale)
	ui._rescale()
	ui.render()
	await _frames()


func _frames() -> void:
	for i in 5: await process_frame


func check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + message)
