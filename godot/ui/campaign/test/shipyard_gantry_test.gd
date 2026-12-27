extends SceneTree
## Headless checks for SY-A. With a reviewed GPU checkout, add -- --shots DIR for the two labeled stills.

const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const Podium := preload("res://ui/campaign/flagship_podium.gd")
const Portrait := preload("res://ui/campaign/fleet_portrait.gd")
const FleetManifest := preload("res://ui/campaign/fleet_manifest.gd")
const Ledger := preload("res://ui/campaign/ledger_ship.gd")
const ShipView := preload("res://render/ship_view.gd")
const HullTable := preload("res://render/hull_table.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const Age := preload("res://render/hull_age.gd")
const WorldBake := preload("res://world/world_bake.gd")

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
	C.newRun("vex", "sunward")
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
	if "--real-hulls" in args or OS.get_environment("VS_REAL_HULLS") == "1":
		_check_glb_lossless_png_audit()
		_check_triangle_cylinder_negative_controls()
		await _check_real_installed_xl_hulls()
		WorldBake.begin_shutdown(self)
		print("SY-A Gantry (--real-hulls): " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
		quit(1 if fails > 0 else 0)
		return
	await _resize(Vector2i(1920, 1080), 1.0)
	var yard := _yard()
	var before := _snapshot()
	var uid: String = s["uid"]
	check(yard.selected["uid"] == uid, "flagship selected on entry")
	check(_labels(yard).any(func(l): return l.text == s["cap"]["callsign"].to_upper()), "inspector reads the saved captain callsign")
	check(_meter_keys(yard) == ["hull", "shield_pool"], "one hull meter and one shield pool meter in inspector")
	# Shipyard R6 (issue 3352): the HULL BROKER tab replaces the old New hull link and opens at the first offer, its details
	# folded (issue 4269).
	var broker: Button = yard._tab_buttons.get("broker")
	check(broker != null and not yard._hull_cards[0].is_visible_in_tree(), "the first offer waits behind the Hull Broker tab")
	if broker != null:
		broker.pressed.emit()
		check(yard._hull_cards[0].is_visible_in_tree() and yard._hull_cards.all(func(card): return not card.details.is_visible_in_tree())
			and _snapshot() == before, "Hull Broker shows the first offer, every offer folded, without a purchase")
		yard._tab_buttons["drydock"].pressed.emit()
	var rows := yard._inspector.find_children("*", "HBoxContainer", true, false).filter(func(row): return row.has_meta("weapon_row"))
	check(rows.size() > 1 and rows.all(func(row): return row.get_child_count() == 4), "Full specs shares the weapon table")
	# R6: the work orders lead the action column, Repair then the Mark upgrade, beside the hull meter's armament block.
	var repair_item := _button("repair", uid).get_parent()
	var mark_item := _button("upgradeMk", uid).get_parent()
	check(repair_item.get_index() == 0 and mark_item.get_parent() == repair_item.get_parent() and mark_item.get_index() == 1,
		"Repair heads the action column and the Mark upgrade follows it")
	var repair := _button("repair", uid)
	_hover(repair)
	check(yard._delta_stats.tooltip_text.split("\n").has("Hull 94 to 135 (+41)") and yard._tracks["hull"]["col"].get_meta("track_state") == "gain",
		"repair hover moves the Hull track and its change list says the exact live old, new and delta")
	check(_snapshot() == before, "opening and hovering the yard leave the run, RNG and UID alone")
	_expect_preview(yard, "repair", uid)
	_expect_preview(yard, "upgradeMk", uid)
	_expect_preview(yard, "refit", uid, 0)
	_expect_preview(yard, "buyHull", "warden")
	yard._offers.show_hold(0)
	var fit := _button("equip", "0:" + uid)
	check(not fit.disabled, "a compatible hold refit can be fitted directly in the yard")
	C.RUN["inventory"][0] = "auspex"
	var shifted := _snapshot()
	fit.pressed.emit()
	check(_snapshot() == shifted, "an old Fit button cannot equip a different module in the same slot")
	C.RUN["inventory"][0] = "prow"
	fit.pressed.emit()
	check(s["mods"] == ["prow"] and C.RUN["inventory"].is_empty() and C.page["kind"] == "shipyard", "fit uses the live commit and returns to the yard")
	var fitted := _snapshot()
	repair.pressed.emit()
	check(_snapshot() == fitted, "a refit consumes the other work orders until redraw")
	await _resize(Vector2i(1920, 1080), 1.0)
	repair = _button("repair", uid)
	_hover(repair)
	var target: float = PreviewOp.plan(C, "repair", uid, -1)["ship"]["hp"]
	repair.pressed.emit()
	check(s["hp"] == target and not s.has("yard_sections"), "committed repair exactly matches preview and clears battle damage")
	await _resize(Vector2i(1920, 1080), 1.0)
	yard = _yard()
	repair = _button("repair", uid)
	# issue 3225 item 6: "Fully repaired" already says why; the reason moves to the hover instead of a second line
	check(repair.disabled and repair.text == "Fully Repaired" and not _reason_above(repair, "Hull already full.")
		and repair.tooltip_text.contains("Hull already full."), "a full hull says so once on Repair, with the reason on hover")
	_check_press(repair, "ui_cancel")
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
	await _check_rapid_orders()
	var damaged := Podium.damage_snapshot({"hp": 10, "yard_sections": {"eng": {"broken": true, "hp": 0, "max": 20}}}, 100)
	check(damaged["sec"]["eng"]["broken"] and damaged["sec"]["prow"].is_empty(), "wear never invents a broken section from total hull")
	_check_bay_span_null_batches()
	_check_glb_lossless_png_audit()
	_check_campaign_previews()
	await _check_loaded_mesh()
	print("SY-A Gantry: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)


func _check_rapid_orders() -> void:
	var yard_stop := stop.duplicate(true)
	yard_stop["stock"]["mods"] = ["prow"]
	C.RUN["credits"] = 1000
	C.RUN["cpCap"] = 100
	C.RUN["cores"] = ["d_scythe", "d_jackal"]
	C.shipyardScreen(yard_stop)
	await _resize(Vector2i(1920, 1080), 1.0)
	# Render synchronously so the old page is still in the tree until the frame ends.
	var old := _button("restoreCore", "0")
	var unchanged := _snapshot()
	ui.render()
	old.pressed.emit()
	check(_snapshot() == unchanged, "redrawing the same offers invalidates the previous page's buttons")
	var rebuild := _button("restoreCore", "0")
	_yard()._set_tab("drydock")
	_yard()._offers.hexes[0].pressed.emit()
	var buy := _button("buyMod", "0")
	check(rebuild != null and not rebuild.disabled and buy != null and not buy.disabled, "both indexed offers are available")
	if rebuild == null or buy == null: return

	yard_stop["stock"]["mods"][0] = "auspex"
	C.RUN["cores"].reverse()
	var shifted := _snapshot()
	_check_press(buy, "ui_cancel")
	_check_press(rebuild, "ui_cancel")
	check(_snapshot() == shifted and C.modal_d == null, "changed refit and core slots reject their original buttons")
	yard_stop["stock"]["mods"][0] = "prow"
	C.RUN["cores"].reverse()

	var count: int = C.RUN["fleet"].size()
	var cost: float = C.coreCost("d_scythe")
	rebuild.pressed.emit()
	rebuild.pressed.emit()
	check(C.RUN["fleet"].size() == count + 1 and C.RUN["fleet"].back()["tpl"] == "d_scythe"
		and C.RUN["cores"] == ["d_jackal"] and C.RUN["credits"] == 1000 - cost,
		"two Rebuild clicks before redraw charge once and leave the shifted Jackal in the yard")

	await _resize(Vector2i(1920, 1080), 1.0)
	rebuild = _button("restoreCore", "0")
	check(rebuild != null and not rebuild.disabled, "the next core has a fresh Rebuild button after redraw")
	if rebuild == null: return
	C.act("sellShip", C.flagshipOf()["uid"])
	var before := _snapshot()
	rebuild.pressed.emit()
	check(C.modal_d != null and C.modal_d["kind"] == "sell" and _snapshot() == before,
		"an open confirmation blocks a stale Rebuild")
	C.close_modal()
	await _resize(Vector2i(1920, 1080), 1.0)
	rebuild = _button("restoreCore", "0")
	C.act("leaveYard")
	before = _snapshot()
	rebuild.pressed.emit()
	check(C.page["kind"] == "map" and _snapshot() == before, "Leave blocks the old Rebuild before redraw")
	C.RUN.erase("cores")


func _check_press(button: Button, cue: String) -> void:
	var ear := CueEar.new()
	var old_sound = Kit.sound
	Kit.sound = ear
	if button.disabled:
		for down in [true, false]:
			var click := InputEventMouseButton.new()
			click.button_index = MOUSE_BUTTON_LEFT
			click.pressed = down
			click.position = button.get_global_rect().get_center()
			root.push_input(click, true)
	else:
		button.pressed.emit()
	Kit.sound = old_sound
	check(ear.heard == [cue], "%s plays only %s, heard %s" % [button.text, cue, ear.heard])
	ear.free()


func _check_partial_repair(ship: Dictionary) -> void:
	C.RUN["map"]["cond"] = null   # Standard repair pricing regardless of rolled sector condition.
	ship["hp"] = C.derive(ship)["maxHp"] - 20.0
	C.RUN["credits"] = 9
	C.shipyardScreen(stop)
	ui.render()
	var uid: String = ship["uid"]
	var repair := _button("repair", uid)
	check(not repair.disabled and repair.text == "Repair +18 of 20 Hull \u00b7 9 cr", "the visible Repair label shows the partial quote with its purse (issue 4054 B3)")
	_hover(repair)
	var rows := _preview_rows(_yard())
	var mark := _button("upgradeMk", uid)
	var quote: Dictionary = C.preview_op("upgradeMk", uid)[0]
	check(mark.text == "Hull to Mk II\n" + C.numstr(quote["cost"]) + " cr" and mark.disabled and _reason_above(mark, quote["disabled_reason"]), "Mark shows its previewed quote with unit and disabled reason")
	_check_press(repair, "ui_module_install")
	check(rows.size() == 1 and ship["hp"] == rows[0]["new"] and 9.0 - C.RUN["credits"] == rows[0]["cost"], "the partial repair matches its visible hover row and bill")


func _check_flagship_sale(uid: String) -> void:
	_pick(uid)
	var sell := _button("sellShip", uid)
	check(not sell.disabled, "the flagship may be decommissioned with other ships in the fleet")
	if sell.disabled: return
	var previous_count: int = C.RUN["fleet"].size()
	var hold := T3.hold_of(sell)
	hold.manual = true
	sell.grab_focus()
	var ear := CueEar.new()
	var old_sound = Kit.sound
	Kit.sound = ear
	for down in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_ENTER
		key.pressed = down
		Input.parse_input_event(key)
		Input.flush_buffered_events()
		if down:
			for i in 49: hold.advance(0.02)
			check(hold.fill > 0.9 and C.modal_d == null and C.RUN["fleet"].size() == previous_count and ear.heard.is_empty(), "a partial hold sells nothing")
			hold.advance(0.02)
	Kit.sound = old_sound
	check(C.modal_d == null and ear.heard.count("ui_purchase") == 1, "one purchase cue and no second dialog on a full hold")
	ear.free()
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
	for specimen in [[Vector2i(1920, 1080), 1.0], [Vector2i(1600, 1080), 1.0], [Vector2i(1280, 720), 1.4], [Vector2i(1024, 768), 1.4], [Vector2i(800, 800), 1.4]]:
		await _resize(specimen[0], specimen[1])
		var yard := _yard()
		var screen := Rect2(Vector2.ZERO, Vector2(root.size))
		var bay: Rect2 = yard._stage.get_global_rect()
		# issue 3225 item 6 (RULEBOOK 9.8): the raw hull code is developer surface, shown only with --dev
		check(not yard._bay_code.text.is_empty() and not yard._bay_code.visible, "ship code stays behind the dev flag (--dev)")
		check(yard._roster.get_child_count() == C.RUN["fleet"].size(), "whole fleet reachable in roster at %s" % str(specimen))
		if specimen[0].x == 1920:
			check(yard._fleet_scroll is Yard.YardFleetColumn and yard._fleet_scroll.get_v_scroll_bar().max_value > yard._fleet_scroll.size.y,
				"long roster scrolls vertically beside the gantry")
			yard._fleet_scroll.reveal(C.RUN.fleet.back().uid)
			await _frames()
			check(yard._fleet_scroll.get_global_rect().encloses(yard._fleet_scroll.card_for(C.RUN.fleet.back().uid).get_global_rect()),
				"last ship in a long roster is reachable")
		else:
			check(yard._fleet_scroll.get_h_scroll_bar().max_value > yard._fleet_scroll.size.x, "long roster scrolls at %s" % str(specimen))
		check(bay.size.x > ui.px(200) and bay.size.y > ui.px(220), "bay gets useful room at %s: %s" % [str(specimen), str(bay)])
		if not yard._compact:
			check(screen.encloses(bay) and not bay.intersects(yard._inspector_panel.get_global_rect()), "bay and inspector do not overlap at %s" % str(specimen))
			# Issue 4383 R3: Dry Dock splits proportionally (62% bay / 38% inspector, strictly 60%..64% / 36%..40%).
			var insp_w: float = yard._inspector_panel.size.x
			var insp_share: float = insp_w / maxf(1.0, bay.size.x + insp_w)
			check(bay.size.x > insp_w and insp_share >= 0.36 and insp_share <= 0.40,
				"gantry is the widest column at %s (bay %d, inspector %d, share %.1f%%)" % [str(specimen), bay.size.x, insp_w, insp_share * 100.0])
			var repair_box: Control = yard.repair_all.get_parent()
			if yard._fleet_column:
				check(yard._fleet_column.get_global_rect().encloses(repair_box.get_global_rect()), "repair stays within the fleet column")
			else:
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


func _portrait_scene(code: String, upright: bool) -> String:
	# Exercise the installed variant path and the real battle lift in asset-free CI.
	var model := Node3D.new()
	var shape := BoxMesh.new()
	shape.size = Vector3(10, 8 if upright else 0.8, 1.5)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shape.get_mesh_arrays())
	for side: float in [-1.0, 1.0, 0.0]:
		var part := Node3D.new()
		model.add_child(part)
		part.owner = model
		part.position = Vector3(2 + side * 2.5, 3, -4)
		part.visible = side != 0.0
		if not part.visible: part.position.y += 14.0
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.scale.x = 0.5
		mi.rotation_degrees.y = side * 6.0
		part.add_child(mi)
		mi.owner = model
	var packed := PackedScene.new()
	var path := "user://portrait_3710_%s.scn" % code
	check(packed.pack(model) == OK and ResourceSaver.save(packed, path) == OK, code + " portrait fixture")
	model.free()
	return path


func _check_agx(vp: SubViewport, label: String) -> void:
	var env: Environment = vp.find_children("*", "WorldEnvironment", true, false)[0].environment
	check(env.tonemap_mode == Environment.TONE_MAPPER_AGX and is_equal_approx(env.tonemap_agx_white, 12.0)
		and is_equal_approx(env.tonemap_agx_contrast, 1.25) and is_equal_approx(env.tonemap_exposure, 1.0)
		and env.ambient_light_color.b > env.ambient_light_color.r, label + " battle AgX and cool ambient")


func _check_framing(vp: SubViewport, code: String, display_rect: TextureRect = null) -> void:
	var tag := code + " at " + str(vp.size)
	_check_agx(vp, tag)
	var camera := vp.get_camera_3d()
	var view := vp.find_child("hull_pivot", true, false).get_parent() as ShipView
	check(view.code == code and is_equal_approx(view.hull_lift, 0.0 if code == "V14_23" else 5.15), tag + " fitted asset and lift")
	var bounds := AABB()
	for mi: MeshInstance3D in view.meshes:
		if mi.is_visible_in_tree():
			var bb := mi.global_transform * mi.get_aabb()
			bounds = bb if bounds.size == Vector3.ZERO else bounds.merge(bb)
	var lo := Vector2.ONE
	var hi := Vector2.ZERO
	for i in 8:
		var corner := bounds.get_endpoint(i)
		var point := camera.unproject_position(corner) / Vector2(vp.size)
		lo = lo.min(point)
		hi = hi.max(point)
		check(camera.is_position_in_frustum(corner), tag + " visible corner " + str(i))
	check(lo.x >= 0.04 and lo.y >= 0.04 and hi.x <= 0.96 and hi.y <= 0.96
		and (lo + hi).distance_to(Vector2.ONE) < 0.002 and maxf(hi.x - lo.x, hi.y - lo.y) > 0.86,
		tag + " centered and fills the limiting axis with padding " + str([lo, hi]))
	if display_rect != null:
		check(display_rect.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_CENTERED,
			tag + " fleet row keeps full portrait centered without cropping")
		var tex_sz := Vector2(vp.size)
		var disp_sz := display_rect.size
		var sc := minf(disp_sz.x / maxf(1.0, tex_sz.x), disp_sz.y / maxf(1.0, tex_sz.y))
		var drawn := tex_sz * sc
		var off := (disp_sz - drawn) * 0.5
		var dlo := off + lo * drawn
		var dhi := off + hi * drawn
		check(dlo.x >= 0.5 and dlo.y >= 0.5 and dhi.x <= disp_sz.x - 0.5 and dhi.y <= disp_sz.y - 0.5,
			tag + " displayed fleet row keeps hull inside rect " + str([dlo, dhi, disp_sz]))


func _check_campaign_previews() -> void:
	var manifest := ShipView.manifest()
	var saved := manifest.duplicate(true)
	manifest.clear()
	manifest["ships"] = {}
	var cases := {"d_jackal": "D20_23", "d_jackal_h": "d_jackal_h", "warden": "V14_23"}
	for tpl: String in cases:
		var code: String = cases[tpl]
		manifest["ships"][code] = {"res": _portrait_scene(code, tpl != "warden")}
		var ship := {"uid": "portrait", "tpl": tpl}
		for pixels: Vector2i in [Vector2i(144, 72), Vector2i(1536, 768)]:
			var art := Portrait.make(root, C, ship, pixels)
			_check_framing(art.viewport, code)
			art.viewport.free()
		var ledger := Ledger.new()
		ledger.size = Vector2(160, 120)
		ledger.setup(C, ship)
		root.add_child(ledger)
		for pixels: Vector2i in [Vector2i(160, 120), Vector2i(640, 300), Vector2i(1440, 540)]:
			ledger.size = pixels
			var vp := ledger.get_child(0) as SubViewport
			check(vp.size == pixels, "ledger viewport follows layout")
			_check_framing(vp, code)
		ledger.free()
		if tpl == "warden":
			var podium := Podium.new()
			podium.size = Vector2(640, 480)
			root.add_child(podium)
			podium.setup(C, ship, Color.GOLD, true)
			_check_agx(podium._vp, "standalone podium")
			podium.free()
	var saved_fleet: Array = C.RUN["fleet"].duplicate(true)
	var saved_flag := str(C.RUN.get("flagUid", ""))
	var saved_win := root.size
	var saved_k := ui.k
	C.RUN["fleet"] = [C.newShip("d_jackal"), C.newShip("d_jackal_h"), C.newShip("warden")]
	C.RUN["flagUid"] = str(C.RUN["fleet"][0]["uid"])
	for cfg in [[Vector2i(1280, 720), UiScale.K_MIN * UiScale.PLAYER_MIN], [Vector2i(3840, 2160), UiScale.K_MAX * UiScale.PLAYER_MAX]]:
		root.size = cfg[0]
		ui.k = float(cfg[1])
		var page := FleetManifest.new()
		root.add_child(page)
		page.setup(ui, {"back": ""}, {"uid": str(C.RUN["fleet"][0]["uid"]), "mode": "ship", "held": {}})
		for row_info: Dictionary in page.rows:
			var ship: Dictionary = row_info["ship"]
			var tpl := str(ship["tpl"])
			var art: Dictionary = page.portraits[tpl]
			var trs: Array = (row_info["button"] as Control).find_children("*", "TextureRect", true, false)
			check(trs.size() == 1, tpl + " fleet row renders one portrait rect at scale " + str(cfg[1]))
			if trs.size() == 1:
				_check_framing(art["viewport"], cases[tpl], trs[0] as TextureRect)
		page.free()
	root.size = saved_win
	ui.k = saved_k
	C.RUN["fleet"] = saved_fleet
	C.RUN["flagUid"] = saved_flag
	for item: Dictionary in manifest["ships"].values():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(item["res"]))
	manifest.clear()
	manifest.merge(saved)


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
			# The previous hull's orbit now survives redraws. Check beacons at rest pitch.
			stage._pitch = 18.0
			stage._frame()
			_check_authored_bay(stage)
			spans.append(stage._bounds.get_longest_axis_size())
			for pitch in [4.0, 18.0, 44.0]:
				stage._pitch = pitch
				stage._frame()
				for yaw in range(-23, 337, 30):
					stage._pivot.rotation_degrees.y = float(yaw)
					_check_projection(stage, yaw == -23 and pitch == 18.0)
			if ship == escort:
				_check_bay_quality(yard, stage, settings, escort)
				await _check_podium_reuse(yard, stage, escort, fleet[1])
				await _check_projected_wear(ship, stage)
			else:
				_check_bay_swept_clearance_and_corners(stage)
				_check_all_faction_bays(stage, C)
	# The size law (RULEBOOK 7.10a, R491) narrows the gap between an escort and a dreadnought; the yard draws both through it.
	var want := HullTable.drawn_length(codes[fleet[1]["uid"]], C.HULLS[fleet[1]["tpl"]]["cls"]) \
		/ HullTable.drawn_length(codes[fleet[0]["uid"]], C.HULLS[fleet[0]["tpl"]]["cls"])
	check(spans.size() == 2 and want > 1.5 and absf(spans[1] / spans[0] - want) < 0.1 * want,
		"the framing check covers distinct escort and dreadnought scales (%.2f to 1, the size law gives %.2f)"
		% [spans[1] / spans[0] if spans.size() == 2 else 0.0, want])
	var leaving: Podium = _yard()._podium
	var viewport := leaving._vp
	var orphans := Node.get_orphan_node_ids()
	C.show_page("map", {}, [])
	check(not ui.has_meta(Yard.PODIUM_HOLD) and not is_instance_valid(leaving) and not is_instance_valid(viewport),
		"leaving the shipyard immediately frees the held podium and viewport")
	await _frames()
	check(Node.get_orphan_node_ids().all(func(id): return id in orphans), "departure leaves no new orphan nodes")
	C.shipyardScreen(stop)
	await _resize(Vector2i(1920, 1080), 1.0)
	leaving = _yard()._podium
	viewport = leaving._vp
	var other_stop: Dictionary = stop.duplicate(true)
	other_stop.id = "SY-B"
	C.shipyardScreen(other_stop)
	check(not ui.has_meta(Yard.PODIUM_HOLD) and not is_instance_valid(leaving) and not is_instance_valid(viewport),
		"changing stops releases the old bay before rendering the next one")
	await _resize(Vector2i(1920, 1080), 1.0)
	var stock_only := {"stock": other_stop["stock"]}
	C.shipyardScreen(stock_only)
	await _resize(Vector2i(1920, 1080), 1.0)
	leaving = _yard()._podium
	C.shipyardScreen(stock_only)
	await _resize(Vector2i(1920, 1080), 1.0)
	check(is_instance_valid(leaving) and _yard()._podium == leaving,
		"a stock-only shipyard keeps its podium on redraw")
	C.shipyardScreen(stock_only.duplicate(true))
	check(not is_instance_valid(leaving), "a different stock-only yard releases the old podium")
	await _resize(Vector2i(1920, 1080), 1.0)
	leaving = _yard()._podium
	viewport = leaving._vp
	root.remove_child(ui)
	check(not ui.has_meta(Yard.PODIUM_HOLD) and not is_instance_valid(leaving) and not is_instance_valid(viewport),
		"UI tree exit releases the bay even while the shipyard page is active")
	ui.free()
	settings.free()
	manifest.clear()
	manifest.merge(saved)
	for fixture: Dictionary in hulls.values(): DirAccess.remove_absolute(ProjectSettings.globalize_path(fixture["res"]))


func _check_bay_quality(yard: Yard, stage: Podium, settings: SettingsHost, escort: Dictionary) -> void:
	var viewport := stage._vp
	var sky := stage._env.sky
	for preset in ["", "low", "high", "max"]:
		if preset != "":
			settings.settings["quality"] = preset
			yard._show_model(escort, false)
		var expected := "max" if preset == "" else str(preset)
		var splits := DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if expected == "low" else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		check(stage._vp == viewport and stage._env.sky == sky and stage._env.tonemap_mode == Environment.TONE_MAPPER_AGX
			and stage._env.ssao_enabled == (expected == "max")
			and stage._key.directional_shadow_mode == splits, "bay lighting honors %s on the same viewport" % expected)
		check(is_instance_valid(stage._fx) and stage._fx.reduce_flashing
			and stage._fx.quality == ("low" if stage._fx.compat else expected), "bay wear honors %s and reduces flashing" % expected)
	settings.settings.erase("quality")


func _check_podium_reuse(yard: Yard, stage: Podium, escort: Dictionary, other: Dictionary) -> void:
	var viewport := stage._vp
	var camera := stage._camera
	var lights := stage._bay_root.find_children("*", "SpotLight3D", true, false)
	var key := stage._key
	var fill := stage._fill
	var sky := stage._env.sky
	var bay := stage._bay_root.get_node("ShipyardBay")
	var orbit := stage._pivot.basis
	var old_fx := stage._fx
	var old_view := stage._pivot.get_child(0)
	var offer := _button("buyHull", "warden")
	# Issue 4383: opening Broker closes the 3D bay, pauses its SubViewport and hides ActionWell; Dry Dock resumes it.
	yard._set_tab("broker")
	check(not yard._stage.visible and not yard._action_well.visible and stage._vp.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"Broker closes the 3D bay, hides ActionWell and pauses the SubViewport")
	yard._set_tab("drydock")
	check(yard._stage.visible and yard._action_well.visible and stage._vp.render_target_update_mode == SubViewport.UPDATE_WHEN_VISIBLE,
		"returning to Dry Dock restores the 3D bay, ActionWell and SubViewport updates")
	_hover(offer)
	await create_timer(0.22).timeout
	check(yard._preview_tpl == "warden" and yard._podium == stage and stage._vp == viewport,
		"offer hover keeps the same podium and viewport")
	check(not is_instance_valid(old_fx) and not is_instance_valid(old_view) and stage._fx == null,
		"the previous damage worker owner and hull leave the bay together")
	check(stage.modulate != Color.WHITE and stage._bay_root.get_node("ShipyardBay") == bay,
		"same-sized preview keeps the geometry and tints only the offer")
	_unhover(offer)
	check(yard._podium == stage and stage._vp == viewport and stage.modulate == Color.WHITE
		and stage._ship_key == escort["uid"] and stage._damage["hp"] == escort["hp"],
		"leaving the offer restores the selected ship's damage and clears the tint")
	offer.focus_entered.emit()
	await create_timer(0.22).timeout
	var added: Array = []
	var record := func(node): added.append(node.get_instance_id())
	stage._pivot.child_entered_tree.connect(record)
	_pick(other["uid"])
	stage._pivot.child_entered_tree.disconnect(record)
	offer.focus_exited.emit()
	check(added.size() == 1 and yard._preview_tpl.is_empty() and yard._preview_key.is_empty()
		and stage.modulate == Color.WHITE and stage._fx == null, "selection skips the outgoing hull restore")
	check(yard._podium == stage and stage._vp == viewport and stage._camera == camera and stage._env.sky == sky,
		"new dimensions keep the same podium, viewport, camera and sky")
	check(stage._key == key and stage._fill == fill and stage._bay_root.find_children("*", "SpotLight3D", true, false) == lights,
		"new dimensions reposition the same lamps")
	check(stage._pivot.basis.is_equal_approx(orbit), "the displayed orientation survives the swap")
	_hover(offer)
	_pick(escort["uid"])
	await create_timer(0.22).timeout
	check(yard._preview_tpl.is_empty() and stage._ship_key == escort["uid"] and stage._pivot.get_child_count() == 1
		and yard._stage.find_children("*", "SubViewport", true, false).size() == 1,
		"switch during a pending preview leaves one hull and one viewport")
	var hulls: Dictionary = ShipView.manifest()["hulls"]
	var entry: Dictionary = hulls[stage.code]
	hulls.erase(stage.code)
	yard._show_model(escort, true)
	check(not stage.installed and not viewport.get_parent().visible and stage._pivot.get_child_count() == 0,
		"missing model hides the 3D bay without leaving the old hull visible")
	hulls[stage.code] = entry
	yard._show_model(escort, false)
	check(stage.installed and stage._vp == viewport and viewport.get_parent().visible and not is_instance_valid(stage._outline)
		and stage._ship_key == escort["uid"], "return from the fallback restores one damaged hull in the same viewport")


func _check_projected_wear(ship: Dictionary, stage: Podium) -> void:
	var uid: String = ship["uid"]
	var viewport := stage._vp
	var camera := stage._camera
	var orbit := stage._pivot.basis
	var sky := stage._env.sky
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
	check(committed == stage and committed._vp == viewport, "partial repair keeps the exact podium and viewport")
	await _resize(Vector2i(1600, 900), 1.0)
	committed = _yard()._podium
	check(committed == stage and committed._vp == viewport and committed._camera == camera
		and committed._pivot.basis.is_equal_approx(orbit) and committed._env.sky == sky,
		"window resize keeps the exact podium, viewport, camera, orbit and sky")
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


static func _hypot2_f64(x: float, y: float) -> float:
	var ax := absf(x)
	var ay := absf(y)
	var hi := maxf(ax, ay)
	if hi <= 0.0:
		return 0.0
	var lo := minf(ax, ay) / hi
	return hi * sqrt(1.0 + lo * lo)


static func _hypot3_f64(x: float, y: float, z: float) -> float:
	var ax := absf(x)
	var ay := absf(y)
	var az := absf(z)
	var hi := maxf(ax, maxf(ay, az))
	if hi <= 0.0:
		return 0.0
	var sx := ax / hi
	var sy := ay / hi
	var sz := az / hi
	return hi * sqrt(sx * sx + sy * sy + sz * sz)


static func _ry_cyl_dist(r: float, y: float, radius: float, half_h: float) -> float:
	var dr := r - radius
	var dy := absf(y) - half_h
	return maxf(dr, dy) if (dr <= 0.0 and dy <= 0.0) else _hypot2_f64(maxf(dr, 0.0), maxf(dy, 0.0))


static func _point_cyl_dist(p: Vector3, radius: float, half_h: float) -> float:
	return _ry_cyl_dist(_hypot2_f64(float(p.x), float(p.z)), float(p.y), radius, half_h)


static func _aabb_cyl_lower_bound(box: AABB, radius: float, half_h: float) -> float:
	var lo := box.position
	var hi := box.end
	var qx := 0.0 if (lo.x <= 0.0 and hi.x >= 0.0) else minf(absf(lo.x), absf(hi.x))
	var qz := 0.0 if (lo.z <= 0.0 and hi.z >= 0.0) else minf(absf(lo.z), absf(hi.z))
	var dr := maxf(0.0, _hypot2_f64(float(qx), float(qz)) - radius)
	var dy := maxf(0.0, maxf(float(lo.y) - half_h, -half_h - float(hi.y)))
	return _hypot2_f64(dr, dy)


const _DEKKER_SPLIT := 134217729.0  # 2^27 + 1 for exact float64 Dekker two-product


static func _cross2d_dd(ax: float, ay: float, bx: float, by: float) -> float:
	# 106-bit double-double evaluation of ax * by - ay * bx in float64.
	# Eliminates catastrophic cancellation for all float32 vertex coordinates without overflow.
	var p1 := ax * by
	var c1 := _DEKKER_SPLIT * ax
	var ax_hi := c1 - (c1 - ax)
	var ax_lo := ax - ax_hi
	var c2 := _DEKKER_SPLIT * by
	var by_hi := c2 - (c2 - by)
	var by_lo := by - by_hi
	var e1 := ((ax_hi * by_hi - p1) + ax_hi * by_lo + ax_lo * by_hi) + ax_lo * by_lo
	var p2 := ay * bx
	var c3 := _DEKKER_SPLIT * ay
	var ay_hi := c3 - (c3 - ay)
	var ay_lo := ay - ay_hi
	var c4 := _DEKKER_SPLIT * bx
	var bx_hi := c4 - (c4 - bx)
	var bx_lo := bx - bx_hi
	var e2 := ((ay_hi * bx_hi - p2) + ay_hi * bx_lo + ay_lo * bx_hi) + ay_lo * bx_lo
	var s := p1 - p2
	var bb := s - p1
	var err := (p1 - (s - bb)) - (p2 + bb)
	return s + (err + (e1 - e2))


static func _dot2d_dd(ax: float, ay: float, bx: float, by: float) -> float:
	# 106-bit double-double evaluation of ax * bx + ay * by.
	return _cross2d_dd(ax, -ay, by, bx)


static func _orient2d_dd(ox: float, oy: float, ax: float, ay: float, bx: float, by: float) -> float:
	# Exact error-free TwoSum split of (a - o) and (b - o) combined with 106-bit Dekker cross products.
	# Prevents subtraction loss when |a|, |b| >> |o| (e.g. oblique 1e20 triangles near small points).
	var ux := ax - ox
	var ubb := ux - ax
	var ux_lo := (ax - (ux - ubb)) - (ox + ubb)
	var uy := ay - oy
	var vbb := uy - ay
	var uy_lo := (ay - (uy - vbb)) - (oy + vbb)
	var vx := bx - ox
	var wbb := vx - bx
	var vx_lo := (bx - (vx - wbb)) - (ox + wbb)
	var vy := by - oy
	var zbb := vy - by
	var vy_lo := (by - (vy - zbb)) - (oy + zbb)
	var t_hh := _cross2d_dd(ux, uy, vx, vy)
	var t_hl := _cross2d_dd(ux, uy, vx_lo, vy_lo) + _cross2d_dd(ux_lo, uy_lo, vx, vy)
	var t_ll := _cross2d_dd(ux_lo, uy_lo, vx_lo, vy_lo)
	return (t_hh + t_hl) + t_ll


static func _dot2d_diff_dd(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
	# Exact 106-bit evaluation of dot(p, b - a) = px * (bx - ax) + py * (by - ay) using Knuth TwoSum.
	var dx := bx - ax
	var dbb := dx - bx
	var dx_lo := (bx - (dx - dbb)) - (ax + dbb)
	var dy := by - ay
	var ebb := dy - by
	var dy_lo := (by - (dy - ebb)) - (ay + ebb)
	return _dot2d_dd(px, py, dx, dy) + _dot2d_dd(px, py, dx_lo, dy_lo)


static func _tri_unit_normal_f64(ax: float, ay: float, az: float, bx: float, by: float, bz: float, cx: float, cy: float, cz: float) -> Array[float]:
	var nx := _orient2d_dd(ay, az, by, bz, cy, cz)
	var ny := _orient2d_dd(az, ax, bz, bx, cz, cx)
	var nz := _orient2d_dd(ax, ay, bx, by, cx, cy)
	var n_max := maxf(absf(nx), maxf(absf(ny), absf(nz)))
	if n_max <= 0.0:
		return []
	var snx := nx / n_max
	var sny := ny / n_max
	var snz := nz / n_max
	var n_len := sqrt(snx * snx + sny * sny + snz * snz)
	return [snx / n_len, sny / n_len, snz / n_len]


static func _closest_point_on_seg_f64(px: float, py: float, pz: float, ax: float, ay: float, az: float, bx: float, by: float, bz: float) -> Array[float]:
	var dx := bx - ax
	var dy := by - ay
	var dz := bz - az
	var seg_len := _hypot3_f64(dx, dy, dz)
	if seg_len <= 0.0:
		return [ax, ay, az]
	var ux := dx / seg_len
	var uy := dy / seg_len
	var uz := dz / seg_len
	var mx := 0.5 * (ax + bx)
	var my := 0.5 * (ay + by)
	var mz := 0.5 * (az + bz)
	var da := _hypot3_f64(px - ax, py - ay, pz - az)
	var db := _hypot3_f64(px - bx, py - by, pz - bz)
	var dm := _hypot3_f64(px - mx, py - my, pz - mz)
	if da <= db and da <= dm:
		var sa := (px - ax) * ux + (py - ay) * uy + (pz - az) * uz
		if sa <= 0.0:
			return [ax, ay, az]
		if sa >= seg_len:
			return [bx, by, bz]
		return [ax + sa * ux, ay + sa * uy, az + sa * uz]
	if db <= da and db <= dm:
		var sb := (px - bx) * ux + (py - by) * uy + (pz - bz) * uz
		if sb >= 0.0:
			return [bx, by, bz]
		if sb <= -seg_len:
			return [ax, ay, az]
		return [bx + sb * ux, by + sb * uy, bz + sb * uz]
	var sm := (px - mx) * ux + (py - my) * uy + (pz - mz) * uz
	var half_len := 0.5 * seg_len
	if sm <= -half_len:
		return [ax, ay, az]
	if sm >= half_len:
		return [bx, by, bz]
	return [mx + sm * ux, my + sm * uy, mz + sm * uz]


static func _closest_point_on_tri(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	# 64-bit plane projection + 106-bit dominant-plane containment + 3-anchor 64-bit edge fallback.
	# Avoids 32-bit Vector3.dot overflow and cancellation on large, oblique, or extreme skinny triangles.
	var px := float(p.x)
	var py := float(p.y)
	var pz := float(p.z)
	var ax := float(a.x)
	var ay := float(a.y)
	var az := float(a.z)
	var bx := float(b.x)
	var by := float(b.y)
	var bz := float(b.z)
	var cx := float(c.x)
	var cy := float(c.y)
	var cz := float(c.z)
	var n := _tri_unit_normal_f64(ax, ay, az, bx, by, bz, cx, cy, cz)
	if not n.is_empty():
		var nx := n[0]
		var ny := n[1]
		var nz := n[2]
		# Anchor plane distance to the vertex closest to p so (p - ref) stays small.
		var da := _hypot3_f64(px - ax, py - ay, pz - az)
		var db := _hypot3_f64(px - bx, py - by, pz - bz)
		var dc := _hypot3_f64(px - cx, py - cy, pz - cz)
		var rx := ax
		var ry := ay
		var rz := az
		if db < da and db <= dc:
			rx = bx
			ry = by
			rz = bz
		elif dc < da and dc < db:
			rx = cx
			ry = cy
			rz = cz
		var dist_n := (px - rx) * nx + (py - ry) * ny + (pz - rz) * nz
		var qx := px - nx * dist_n
		var qy := py - ny * dist_n
		var qz := pz - nz * dist_n
		var anx := absf(nx)
		var any := absf(ny)
		var anz := absf(nz)
		var inside := false
		if anx >= any and anx >= anz:
			inside = _point_in_tri_2d_f64(qy, qz, ay, az, by, bz, cy, cz)
		elif any >= anx and any >= anz:
			inside = _point_in_tri_2d_f64(qx, qz, ax, az, bx, bz, cx, cz)
		else:
			inside = _point_in_tri_2d_f64(qx, qy, ax, ay, bx, by, cx, cy)
		if inside:
			return Vector3(qx, qy, qz)
	var e1 := _closest_point_on_seg_f64(px, py, pz, ax, ay, az, bx, by, bz)
	var e2 := _closest_point_on_seg_f64(px, py, pz, bx, by, bz, cx, cy, cz)
	var e3 := _closest_point_on_seg_f64(px, py, pz, cx, cy, cz, ax, ay, az)
	var d1 := _hypot3_f64(px - e1[0], py - e1[1], pz - e1[2])
	var d2 := _hypot3_f64(px - e2[0], py - e2[1], pz - e2[2])
	var d3 := _hypot3_f64(px - e3[0], py - e3[1], pz - e3[2])
	var best_e := e1
	var best_d := d1
	if d2 < best_d:
		best_d = d2
		best_e = e2
	if d3 < best_d:
		best_e = e3
	return Vector3(best_e[0], best_e[1], best_e[2])


static func _seg_eval_y(s: float, s_a: float, ay: float, s_b: float, by: float, s_mid: float, y_mid: float, slope_y: float) -> float:
	var da := absf(s - s_a)
	var db := absf(s - s_b)
	var dm := absf(s - s_mid)
	if da <= db and da <= dm:
		return ay + (s - s_a) * slope_y
	if db <= da and db <= dm:
		return by + (s - s_b) * slope_y
	return y_mid + (s - s_mid) * slope_y


static func _origin_to_seg_xz_dist(ax: float, az: float, bx: float, bz: float) -> float:
	# Exact cancellation-free distance from origin (0, 0) to 2D segment A -> B in XZ.
	var dx := bx - ax
	var dz := bz - az
	var seg_len := _hypot2_f64(dx, dz)
	if seg_len <= 0.0:
		return _hypot2_f64(ax, az)
	# Endpoint A is closest iff dot(0 - A, B - A) <= 0, i.e. dot(A, B - A) >= 0.
	if _dot2d_diff_dd(ax, az, ax, az, bx, bz) >= 0.0:
		return _hypot2_f64(ax, az)
	# Endpoint B is closest iff dot(0 - B, A - B) <= 0, i.e. dot(B, B - A) <= 0.
	if _dot2d_diff_dd(bx, bz, ax, az, bx, bz) <= 0.0:
		return _hypot2_f64(bx, bz)
	# Interior foot: exact perpendicular line distance |A x B| / |B - A| without point reconstruction.
	return absf(_cross2d_dd(ax, az, bx, bz)) / seg_len


static func _seg_cyl_min_dist(a: Vector3, b: Vector3, radius: float, half_h: float) -> float:
	var ax := float(a.x)
	var ay := float(a.y)
	var az := float(a.z)
	var bx := float(b.x)
	var by := float(b.y)
	var bz := float(b.z)
	var best := minf(_point_cyl_dist(a, radius, half_h), _point_cyl_dist(b, radius, half_h))
	var dx := bx - ax
	var dy := by - ay
	var dz := bz - az
	var len_xz := _hypot2_f64(dx, dz)
	if len_xz <= 0.0:
		var r_const := _hypot2_f64(ax, az)
		var y_lo := minf(ay, by)
		var y_hi := maxf(ay, by)
		var y_best := 0.0 if (y_lo <= 0.0 and y_hi >= 0.0) else (y_lo if y_lo > 0.0 else y_hi)
		return minf(best, _ry_cyl_dist(r_const, y_best, radius, half_h))
	# Orthogonal XZ decomposition: r(s) = hypot(d_perp, s) for signed arc-length s from the foot of (0, 0).
	# Zero point-reconstruction cancellation on oblique large-coordinate segments (e.g. (-1e20,-1e20) -> (1000,1008)).
	var d_perp := absf(_cross2d_dd(ax, az, bx, bz)) / len_xz
	var s_a := _dot2d_diff_dd(ax, az, ax, az, bx, bz) / len_xz
	var s_b := _dot2d_diff_dd(bx, bz, ax, az, bx, bz) / len_xz
	var s_lo := minf(s_a, s_b)
	var s_hi := maxf(s_a, s_b)
	var s_mid := 0.5 * (s_a + s_b)
	var y_mid := 0.5 * (ay + by)
	var slope_y := dy / len_xz
	# 1) Closest radial foot clamped to segment.
	var s_foot := clampf(0.0, s_lo, s_hi)
	var y_foot := _seg_eval_y(s_foot, s_a, ay, s_b, by, s_mid, y_mid, slope_y)
	best = minf(best, _ry_cyl_dist(_hypot2_f64(d_perp, s_foot), y_foot, radius, half_h))
	if absf(slope_y) <= 0.0:
		return best
	# 2) Exact crossings of y = -half_h, 0, +half_h anchored to the closest endpoint/midpoint in Y.
	for yh: float in [-half_h, 0.0, half_h]:
		var da_y := absf(yh - ay)
		var db_y := absf(yh - by)
		var dm_y := absf(yh - y_mid)
		var s_yh := s_mid + (yh - y_mid) / slope_y
		if da_y <= db_y and da_y <= dm_y:
			s_yh = s_a + (yh - ay) / slope_y
		elif db_y <= da_y and db_y <= dm_y:
			s_yh = s_b + (yh - by) / slope_y
		if s_yh > s_lo and s_yh < s_hi:
			best = minf(best, _ry_cyl_dist(_hypot2_f64(d_perp, s_yh), yh, radius, half_h))
	# 3) Exact tight brackets of width <= 2*radius for top-cap, bottom-cap, and interior minimizers.
	#    For f(s) = (r(s)-R)^2 + (y(s)-yh)^2, any stationary point satisfies |s* - s_axis(yh)| <= R / (1 + m^2) <= R.
	var s_ref := s_mid
	var y_ref := y_mid
	var da_0 := absf(s_a)
	var db_0 := absf(s_b)
	var dm_0 := absf(s_mid)
	if da_0 <= db_0 and da_0 <= dm_0:
		s_ref = s_a
		y_ref = ay
	elif db_0 <= da_0 and db_0 <= dm_0:
		s_ref = s_b
		y_ref = by
	var k := maxf(1.0, absf(slope_y))
	var im := 1.0 / k
	var sm := slope_y * im
	var denom := im * im + sm * sm
	var s_axis_top := s_ref - (s_ref * im * im + sm * im * (y_ref - half_h)) / denom
	var s_axis_bot := s_ref - (s_ref * im * im + sm * im * (y_ref + half_h)) / denom
	for s_cand: float in [clampf(s_axis_top, s_lo, s_hi), clampf(s_axis_bot, s_lo, s_hi)]:
		best = minf(best, _ry_cyl_dist(_hypot2_f64(d_perp, s_cand), _seg_eval_y(s_cand, s_a, ay, s_b, by, s_mid, y_mid, slope_y), radius, half_h))
	var brackets: Array = []
	var top_lo := maxf(s_lo, s_axis_top - radius)
	var top_hi := minf(s_hi, s_axis_top + radius)
	if top_hi > top_lo:
		var yt0 := _seg_eval_y(top_lo, s_a, ay, s_b, by, s_mid, y_mid, slope_y)
		var yt1 := _seg_eval_y(top_hi, s_a, ay, s_b, by, s_mid, y_mid, slope_y)
		if maxf(yt0, yt1) > half_h:
			brackets.append([top_lo, top_hi])
	var bot_lo := maxf(s_lo, s_axis_bot - radius)
	var bot_hi := minf(s_hi, s_axis_bot + radius)
	if bot_hi > bot_lo:
		var yb0 := _seg_eval_y(bot_lo, s_a, ay, s_b, by, s_mid, y_mid, slope_y)
		var yb1 := _seg_eval_y(bot_hi, s_a, ay, s_b, by, s_mid, y_mid, slope_y)
		if minf(yb0, yb1) < -half_h:
			brackets.append([bot_lo, bot_hi])
	if d_perp < radius:
		var chord := sqrt(maxf(0.0, radius * radius - d_perp * d_perp))
		var in_lo := maxf(s_lo, -chord)
		var in_hi := minf(s_hi, chord)
		if in_hi > in_lo:
			brackets.append([in_lo, in_hi])
	var inv_phi := 0.6180339887498949
	for br in brackets:
		var lo: float = br[0]
		var hi: float = br[1]
		var c1 := hi - (hi - lo) * inv_phi
		var c2 := lo + (hi - lo) * inv_phi
		var f1 := _ry_cyl_dist(_hypot2_f64(d_perp, c1), _seg_eval_y(c1, s_a, ay, s_b, by, s_mid, y_mid, slope_y), radius, half_h)
		var f2 := _ry_cyl_dist(_hypot2_f64(d_perp, c2), _seg_eval_y(c2, s_a, ay, s_b, by, s_mid, y_mid, slope_y), radius, half_h)
		for _it in 32:
			if f1 < f2:
				hi = c2
				c2 = c1
				f2 = f1
				c1 = hi - (hi - lo) * inv_phi
				f1 = _ry_cyl_dist(_hypot2_f64(d_perp, c1), _seg_eval_y(c1, s_a, ay, s_b, by, s_mid, y_mid, slope_y), radius, half_h)
			else:
				lo = c1
				c1 = c2
				f1 = f2
				c2 = lo + (hi - lo) * inv_phi
				f2 = _ry_cyl_dist(_hypot2_f64(d_perp, c2), _seg_eval_y(c2, s_a, ay, s_b, by, s_mid, y_mid, slope_y), radius, half_h)
		best = minf(best, minf(f1, f2))
	return best


static func _clip_poly_y_plane_f64(poly: Array, y_plane: float, keep_above: bool) -> Array:
	var out: Array = []
	var n := poly.size()
	if n == 0:
		return out
	for i in n:
		var curr: Array = poly[i]
		var prev: Array = poly[(i + n - 1) % n]
		var py: float = prev[1]
		var cy: float = curr[1]
		var curr_in := (cy >= y_plane) if keep_above else (cy <= y_plane)
		var prev_in := (py >= y_plane) if keep_above else (py <= y_plane)
		if curr_in != prev_in:
			var px: float = prev[0]
			var pz: float = prev[2]
			var cx: float = curr[0]
			var cz: float = curr[2]
			var dy := cy - py
			var ix := px
			var iz := pz
			if absf(dy) > 0.0:
				var dx := cx - px
				var dz := cz - pz
				var my := 0.5 * (py + cy)
				var dp := absf(y_plane - py)
				var dc := absf(y_plane - cy)
				var dm := absf(y_plane - my)
				if dp <= dc and dp <= dm:
					var tp := (y_plane - py) / dy
					ix = px + tp * dx
					iz = pz + tp * dz
				elif dc <= dp and dc <= dm:
					var tc := (y_plane - cy) / dy
					ix = cx + tc * dx
					iz = cz + tc * dz
				else:
					var tm := (y_plane - my) / dy
					ix = 0.5 * (px + cx) + tm * dx
					iz = 0.5 * (pz + cz) + tm * dz
			out.append([ix, y_plane, iz])
		if curr_in:
			out.append(curr)
	return out


static func _clip_poly_y_plane(poly: Array[Vector3], y_plane: float, keep_above: bool) -> Array[Vector3]:
	var pts: Array = []
	for v in poly:
		pts.append([float(v.x), float(v.y), float(v.z)])
	var clipped := _clip_poly_y_plane_f64(pts, y_plane, keep_above)
	var out: Array[Vector3] = []
	for p in clipped:
		out.append(Vector3(p[0], p[1], p[2]))
	return out


static func _point_in_tri_2d_f64(px: float, py: float, ax: float, ay: float, bx: float, by: float, cx: float, cy: float) -> bool:
	# Exact 64-bit AABB reject + TwoSum/106-bit Dekker half-space orientation test around p.
	# No area/scale_sq cutoff: keeps (a-p)x(b-p), (b-p)x(c-p), (c-p)x(a-p) exact even for extreme
	# skinny or oblique 1e20 triangles while collinear faces off p fail AABB or have opposite signs.
	if px < minf(ax, minf(bx, cx)) or px > maxf(ax, maxf(bx, cx)):
		return false
	if py < minf(ay, minf(by, cy)) or py > maxf(ay, maxf(by, cy)):
		return false
	var ux := ax - px
	var uy := ay - py
	var vx := bx - px
	var vy := by - py
	var wx := cx - px
	var wy := cy - py
	var s1 := _orient2d_dd(px, py, ax, ay, bx, by)
	var s2 := _orient2d_dd(px, py, bx, by, cx, cy)
	var s3 := _orient2d_dd(px, py, cx, cy, ax, ay)
	var e1 := 1e-28 * (absf(ux * vy) + absf(uy * vx))
	var e2 := 1e-28 * (absf(vx * wy) + absf(vy * wx))
	var e3 := 1e-28 * (absf(wx * uy) + absf(wy * ux))
	return (s1 >= -e1 and s2 >= -e2 and s3 >= -e3) or (s1 <= e1 and s2 <= e2 and s3 <= e3)


static func _point_in_tri_2d(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> bool:
	return _point_in_tri_2d_f64(float(p.x), float(p.y), float(a.x), float(a.y), float(b.x), float(b.y), float(c.x), float(c.y))


static func _origin_to_poly_xz_dist_f64(poly: Array) -> float:
	var n := poly.size()
	if n == 0:
		return INF
	if n == 1:
		return _hypot2_f64(float(poly[0][0]), float(poly[0][2]))
	var p0x: float = poly[0][0]
	var p0z: float = poly[0][2]
	for i in range(1, n - 1):
		if _point_in_tri_2d_f64(0.0, 0.0, p0x, p0z, float(poly[i][0]), float(poly[i][2]), float(poly[i + 1][0]), float(poly[i + 1][2])):
			return 0.0
	var best := INF
	for i in n:
		var a_pt: Array = poly[i]
		var b_pt: Array = poly[(i + 1) % n]
		best = minf(best, _origin_to_seg_xz_dist(float(a_pt[0]), float(a_pt[2]), float(b_pt[0]), float(b_pt[2])))
	return best


static func _origin_to_poly_xz_dist(poly: Array[Vector3]) -> float:
	var pts: Array = []
	for v in poly:
		pts.append([float(v.x), float(v.y), float(v.z)])
	return _origin_to_poly_xz_dist_f64(pts)


static func _tri_cyl_min_dist(a: Vector3, b: Vector3, c: Vector3, radius: float, half_h: float) -> float:
	# Exact minimum signed Euclidean distance between triangle (a, b, c) and the solid vertical swept
	# cylinder {(x, y, z) : x^2 + z^2 <= radius^2, |y| <= half_h} across vertices, edges, and interior.
	var tri_f64: Array = [
		[float(a.x), float(a.y), float(a.z)],
		[float(b.x), float(b.y), float(b.z)],
		[float(c.x), float(c.y), float(c.z)],
	]
	var band := _clip_poly_y_plane_f64(_clip_poly_y_plane_f64(tri_f64, -half_h, true), half_h, false)
	var best := INF
	if not band.is_empty():
		var d_band := _origin_to_poly_xz_dist_f64(band) - radius
		if d_band <= 0.0:
			return d_band
		best = minf(best, d_band)
	best = minf(best, _seg_cyl_min_dist(a, b, radius, half_h))
	best = minf(best, _seg_cyl_min_dist(b, c, radius, half_h))
	best = minf(best, _seg_cyl_min_dist(c, a, radius, half_h))
	var n_arr := _tri_unit_normal_f64(
		float(a.x), float(a.y), float(a.z),
		float(b.x), float(b.y), float(b.z),
		float(c.x), float(c.y), float(c.z)
	)
	if not n_arr.is_empty():
		var nx := n_arr[0]
		var ny := n_arr[1]
		var nz := n_arr[2]
		var r_dir := _hypot2_f64(nx, nz)
		if r_dir <= 0.0:
			if _origin_to_poly_xz_dist_f64(tri_f64) <= radius:
				best = minf(best, absf(float(a.y)) - half_h)
		else:
			for sgn: float in [-1.0, 1.0]:
				var dx := nx * sgn
				var dy := ny * sgn
				var dz := nz * sgn
				var q_sup := Vector3(
					dx / r_dir * radius,
					half_h if dy >= 0.0 else -half_h,
					dz / r_dir * radius
				)
				var p_tri := _closest_point_on_tri(q_sup, a, b, c)
				best = minf(best, _point_cyl_dist(p_tri, radius, half_h))
	return best


func _check_triangle_cylinder_negative_controls() -> void:
	# Codex PR #3651 Blocker #2: prove exact triangle-vs-cylinder catches triangles whose 3 vertices
	# are all >= 0.25 bay units clear of ship_swept_r while an edge chord or interior breaches < 0.20.
	var r := 2.7814
	var hh := 0.624
	# 1. Edge chord piercing swept cylinder while all 3 vertices sit >= 0.33 clear
	var ea := Vector3(2.20, 0.0, -2.20)
	var eb := Vector3(2.20, 0.0, 2.20)
	var ec := Vector3(3.30, 0.0, 0.0)
	var v_min_edge := minf(_point_cyl_dist(ea, r, hh), minf(_point_cyl_dist(eb, r, hh), _point_cyl_dist(ec, r, hh)))
	var t_min_edge := _tri_cyl_min_dist(ea, eb, ec, r, hh)
	check(v_min_edge >= 0.25 and t_min_edge < 0.0,
		"negative control 1 (chord crossing): vertices clear (%.3f >= 0.25) but triangle check rejects (%.3f < 0.20)" % [v_min_edge, t_min_edge])
	# 2. Pure interior piercing cylinder axis while all 3 vertices (>= 4.21) and all 3 edges (>= 0.71) stay clear
	var ia := Vector3(7.0, 0.0, 0.0)
	var ib := Vector3(-3.5, 0.0, 6.0622)
	var ic := Vector3(-3.5, 0.0, -6.0622)
	var v_min_int := minf(_point_cyl_dist(ia, r, hh), minf(_point_cyl_dist(ib, r, hh), _point_cyl_dist(ic, r, hh)))
	var e_min_int := minf(_seg_cyl_min_dist(ia, ib, r, hh), minf(_seg_cyl_min_dist(ib, ic, r, hh), _seg_cyl_min_dist(ic, ia, r, hh)))
	var t_min_int := _tri_cyl_min_dist(ia, ib, ic, r, hh)
	check(v_min_int >= 0.25 and e_min_int >= 0.25 and t_min_int < -2.7,
		"negative control 2 (interior piercing): vertices/edges clear (%.3f/%.3f) but triangle check rejects (%.3f)" % [v_min_int, e_min_int, t_min_int])
	# 3. Pure interior hovering 0.10 above top cap while all 3 vertices and all 3 edges stay >= 0.72 clear
	var ca := Vector3(7.0, hh + 0.10, 0.0)
	var cb := Vector3(-3.5, hh + 0.10, 6.0622)
	var cc := Vector3(-3.5, hh + 0.10, -6.0622)
	var e_min_cap := minf(_seg_cyl_min_dist(ca, cb, r, hh), minf(_seg_cyl_min_dist(cb, cc, r, hh), _seg_cyl_min_dist(cc, ca, r, hh)))
	var t_min_cap := _tri_cyl_min_dist(ca, cb, cc, r, hh)
	check(e_min_cap >= 0.25 and absf(t_min_cap - 0.10) < 0.002 and t_min_cap < 0.20,
		"negative control 3 (top-cap interior hover): edges clear (%.3f) but triangle check rejects (%.4f < 0.20)" % [e_min_cap, t_min_cap])
	# 4. Positive control strictly clear by 0.3186 >= 0.20
	var pa := Vector3(3.10, 0.0, -0.50)
	var pb := Vector3(3.10, 0.0, 0.50)
	var pc := Vector3(3.50, 0.0, 0.0)
	var t_min_pos := _tri_cyl_min_dist(pa, pb, pc, r, hh)
	check(absf(t_min_pos - (3.10 - r)) < 0.002 and t_min_pos >= 0.20,
		"positive control triangle matches exact radial clearance (%.4f)" % t_min_pos)
	# 5. Positive control (Issue 3648 H4_11 regression): vertical constant-Z truss face at z=-3.4408
	#    has zero XZ area; collinear projection must never falsely report origin-containment (-2.8084).
	var h4_r := 2.808405
	var h4_hh := 0.372167
	var va_h4 := Vector3(0.117689185, -0.068342924, -3.440766096)
	var vb_h4 := Vector3(-0.122308619, -0.071644485, -3.440766096)
	var vc_h4 := Vector3(-0.117694840, -0.068342924, -3.440766096)
	var t_min_h4 := _tri_cyl_min_dist(va_h4, vb_h4, vc_h4, h4_r, h4_hh)
	check(absf(t_min_h4 - (3.440766096 - h4_r)) < 0.002 and t_min_h4 >= 0.20,
		"positive control 5 (vertical constant-Z truss face): exact radial clearance without Gram cancellation (%.4f)" % t_min_h4)
	# 6. Negative control (vertical face piercing cylinder): vertical constant-Z face at z=0 and z=-2.0 must still reject.
	var vp_a := Vector3(-0.12, -0.50, 0.0)
	var vp_b := Vector3(0.12, 0.50, 0.0)
	var vp_c := Vector3(0.12, -0.50, 0.0)
	var t_min_vp0 := _tri_cyl_min_dist(vp_a, vp_b, vp_c, h4_r, h4_hh)
	var t_min_vp2 := _tri_cyl_min_dist(vp_a + Vector3(0, 0, -2.0), vp_b + Vector3(0, 0, -2.0), vp_c + Vector3(0, 0, -2.0), h4_r, h4_hh)
	check(t_min_vp0 < -2.80 and absf(t_min_vp2 - (2.0 - h4_r)) < 0.002 and t_min_vp2 < 0.0,
		"negative control 4 (vertical face piercing cylinder): still rejects z=0 (%.4f) and z=-2.0 (%.4f)" % [t_min_vp0, t_min_vp2])
	# 7. Negative control (Codex PR #3658 Run 1 counterexample): extreme skinny piercing triangle
	#    with all edges >= 3.19 clear while interior contains cylinder axis (0, 0).
	var sk_a := Vector3(-1e14, 0.0, -6.0)
	var sk_b := Vector3(1e14, 0.0, -6.0)
	var sk_c := Vector3(0.0, 0.0, 6.0)
	var e_min_sk := minf(_seg_cyl_min_dist(sk_a, sk_b, h4_r, h4_hh), minf(_seg_cyl_min_dist(sk_b, sk_c, h4_r, h4_hh), _seg_cyl_min_dist(sk_c, sk_a, h4_r, h4_hh)))
	var t_min_sk := _tri_cyl_min_dist(sk_a, sk_b, sk_c, h4_r, h4_hh)
	check(e_min_sk >= 0.25 and t_min_sk < -2.80,
		"negative control 5 (extreme skinny piercing triangle): edges clear (%.3f) but interior rejects (%.4f)" % [e_min_sk, t_min_sk])
	# 8. Negative control (rotated skinny piercing + gently tilted huge hover above top cap) + slanted collinear positive control:
	#    exercises 106-bit Dekker cross products, r_dir=1e-9 rim support, and 64-bit plane projection in _closest_point_on_tri.
	var sr_a := Vector3(-1e18, 0.0, -1e18)
	var sr_b := Vector3(1e18, 0.0, 1e18)
	var sr_c := Vector3(-6.0, 0.0, 6.0)
	var t_min_sr := _tri_cyl_min_dist(sr_a, sr_b, sr_c, h4_r, h4_hh)
	var sh_a := Vector3(-1e14, h4_hh + 1e5, -6.0)
	var sh_b := Vector3(5e7, h4_hh + 0.05, -6.0)
	var sh_c := Vector3(5e7, h4_hh + 0.05, 6.0)
	var e_min_sh := minf(_seg_cyl_min_dist(sh_a, sh_b, h4_r, h4_hh), minf(_seg_cyl_min_dist(sh_b, sh_c, h4_r, h4_hh), _seg_cyl_min_dist(sh_c, sh_a, h4_r, h4_hh)))
	var t_min_sh := _tri_cyl_min_dist(sh_a, sh_b, sh_c, h4_r, h4_hh)
	var sc_min := _tri_cyl_min_dist(Vector3(4.5, 0.0, 0.0), Vector3(0.0, 0.0, -4.5), Vector3(2.25, 0.0, -2.25), h4_r, h4_hh)
	check(t_min_sr < -2.80 and e_min_sh >= 0.25 and absf(t_min_sh - 0.10) < 0.002 and absf(sc_min - (4.5 / sqrt(2.0) - h4_r)) < 0.002,
		"negative control 6 (rotated skinny + 1e-9 tilted hover + slanted collinear): rot=%.4f hover=%.4f (edges %.3f) slant=%.4f" % [t_min_sr, t_min_sh, e_min_sh, sc_min])
	# 9. Positive & negative controls (Codex PR #3658 Run 2 counterexample): oblique large-coordinate face
	#    A=(-1e20, 0, -1e20), B=(1000, 0, 1008), C=(1000, 0, 1012) sits 8/sqrt(2)=5.6569 from axis (clearance 2.8484);
	#    plus tilted 3D oblique clear variants (both crossing Y and hovering above cap) and a piercing tilted oblique variant.
	var ob_a := Vector3(-1e20, 0.0, -1e20)
	var ob_b := Vector3(1000.0, 0.0, 1008.0)
	var ob_c := Vector3(1000.0, 0.0, 1012.0)
	var ob_expected := 8.0 / sqrt(2.0) - h4_r
	var ob_seg := _seg_cyl_min_dist(ob_a, ob_b, h4_r, h4_hh)
	var ob_tri := _tri_cyl_min_dist(ob_a, ob_b, ob_c, h4_r, h4_hh)
	check(absf(ob_seg - ob_expected) < 0.002 and absf(ob_tri - ob_expected) < 0.002 and ob_tri > 2.80,
		"positive control 6 (Codex Run 2 oblique 1e20 face): seg=%.4f tri=%.4f expected=%.4f" % [ob_seg, ob_tri, ob_expected])
	var obt_a := Vector3(-1e20, 0.50, -1e20)
	var obt_b := Vector3(1000.0, 0.50, 1008.0)
	var obt_c := Vector3(1000.0, 0.60, 1012.0)
	var obt_expected := _hypot2_f64(ob_expected, 0.50 - h4_hh)
	var obt_tri := _tri_cyl_min_dist(obt_a, obt_b, obt_c, h4_r, h4_hh)
	var ob3_a := Vector3(-1e20, -1e20, -1e20)
	var ob3_b := Vector3(1000.0, 1000.0, 1008.0)
	var ob3_c := Vector3(1000.0, 1000.0, 1012.0)
	var ob3_seg := _seg_cyl_min_dist(ob3_a, ob3_b, h4_r, h4_hh)
	var ob3_tri := _tri_cyl_min_dist(ob3_a, ob3_b, ob3_c, h4_r, h4_hh)
	var obp_tri := _tri_cyl_min_dist(Vector3(-1e20, -1e20, -1e20), Vector3(1000.0, 1000.0, 1002.0), Vector3(1000.0, 1000.0, 998.0), h4_r, h4_hh)
	check(absf(obt_tri - obt_expected) < 0.002 and absf(ob3_seg - ob3_tri) < 0.002 and ob3_tri > 3.80 and ob3_tri < 3.90 and obp_tri < -2.80,
		"positive/negative control 7 (tilted 3D oblique 1e20): hover=%.4f (exp %.4f) diag_seg=%.4f diag_tri=%.4f pierce=%.4f" % [obt_tri, obt_expected, ob3_seg, ob3_tri, obp_tri])


func _check_bay_swept_clearance_and_corners(stage: Podium, bay_label := "industrial", check_walkways := true) -> void:
	# Issue 3598 & 3648 (Codex/Artoo review):
	# 1) Exact triangle-vs-cylinder minimum distance (vertices, edges, and interior) of every transformed
	#    exported bay triangle against the ship's swept yaw cylinder (radius ship_swept_r, height band +-ship_half_h),
	#    plus 360-deg discrete yaw box check (every 2 deg), at narrow and wide aspects.
	# 2) Zero coplanar deck/plate overlap at rear walkway corners (R549 edge-to-edge rule) and z=3.6 front rail.
	var saved_side := stage._bay_side
	var saved_top := stage._bay_top
	var k := stage._bounds.get_longest_axis_size() / Podium.BAY_SHIP
	var inv_k := 1.0 / maxf(k, 0.001)
	var box_center_world := stage._bounds.get_center()
	var box_half_world := stage._bounds.size * 0.5
	# Actual yaw-pivot swept cylinder around world (0, box_center_world.y, 0) expressed in bay units.
	# When a real installed hull is off-center from _pivot, shift bay triangles by pivot_shift so
	# _tri_cyl_min_dist measures exact distance to the true rotating yaw cylinder.
	var pivot_shift := Vector3(box_center_world.x, 0.0, box_center_world.z) * inv_k
	var ship_swept_r := Vector2(box_half_world.x, box_half_world.z).length() * inv_k
	for ci in 8:
		var ep := stage._bounds.get_endpoint(ci)
		ship_swept_r = maxf(ship_swept_r, Vector2(ep.x, ep.z).length() * inv_k)
	var ship_half_h := box_half_world.y * inv_k
	var floor_y := minf(-1.72, -(ship_half_h + 1.02))
	var cos_tab := PackedFloat32Array()
	var sin_tab := PackedFloat32Array()
	cos_tab.resize(180)
	sin_tab.resize(180)
	for yi in 180:
		var rad := deg_to_rad(float(yi * 2))
		cos_tab[yi] = cos(rad)
		sin_tab[yi] = sin(rad)
	var mesh_tris_cache := {}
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

		var min_tri_cyl_all := INF
		var min_tri_cyl_rig := INF
		var min_box_all := INF
		var worst_part := ""
		var worst_tri_part := ""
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
			if not mesh_tris_cache.has(mid):
				var tris := PackedVector3Array()
				var top_ys := PackedFloat32Array()
				for si in mesh.get_surface_count():
					var arr := mesh.surface_get_arrays(si)
					if arr.is_empty():
						continue
					var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
					var idx_arr: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
					var tri_count := (idx_arr.size() / 3) if not idx_arr.is_empty() else (sv.size() / 3)
					var base_off := tris.size()
					tris.resize(base_off + tri_count * 3)
					var check_top := check_walkways and part_name.begins_with("bay_walkway_panel")
					for ti in tri_count:
						var v0 := sv[idx_arr[ti * 3]] if not idx_arr.is_empty() else sv[ti * 3]
						var v1 := sv[idx_arr[ti * 3 + 1]] if not idx_arr.is_empty() else sv[ti * 3 + 1]
						var v2 := sv[idx_arr[ti * 3 + 2]] if not idx_arr.is_empty() else sv[ti * 3 + 2]
						tris[base_off + ti * 3] = v0
						tris[base_off + ti * 3 + 1] = v1
						tris[base_off + ti * 3 + 2] = v2
						if check_top:
							var fn := (v1 - v0).cross(v2 - v0)
							if fn.length_squared() > 1e-10 and absf(fn.normalized().y) > 0.95:
								top_ys.append((v0.y + v1.y + v2.y) / 3.0)
				mesh_tris_cache[mid] = tris
				mesh_top_faces_cache[mid] = top_ys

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
			var inst_box := inst_xf * mesh.get_aabb()
			var piv_box := AABB(inst_box.position + pivot_shift, inst_box.size)
			var inst_lb := _aabb_cyl_lower_bound(piv_box, ship_swept_r, ship_half_h)
			if inst_lb < min_tri_cyl_all or (is_rig and inst_lb < min_tri_cyl_rig) or inst_lb < min_box_all:
				var tris: PackedVector3Array = mesh_tris_cache[mid]
				var tri_count := tris.size() / 3
				for ti in tri_count:
					var va_bay := inst_xf * tris[ti * 3]
					var vb_bay := inst_xf * tris[ti * 3 + 1]
					var vc_bay := inst_xf * tris[ti * 3 + 2]
					var va := va_bay + pivot_shift
					var vb := vb_bay + pivot_shift
					var vc := vc_bay + pivot_shift
					var lx := minf(va.x, minf(vb.x, vc.x))
					var hx := maxf(va.x, maxf(vb.x, vc.x))
					var ly := minf(va.y, minf(vb.y, vc.y))
					var hy := maxf(va.y, maxf(vb.y, vc.y))
					var lz := minf(va.z, minf(vb.z, vc.z))
					var hz := maxf(va.z, maxf(vb.z, vc.z))
					var qx := 0.0 if (lx <= 0.0 and hx >= 0.0) else minf(absf(lx), absf(hx))
					var qz := 0.0 if (lz <= 0.0 and hz >= 0.0) else minf(absf(lz), absf(hz))
					var tri_lb := Vector2(maxf(0.0, Vector2(qx, qz).length() - ship_swept_r), maxf(0.0, maxf(ly - ship_half_h, -ship_half_h - hy))).length()
					if tri_lb >= min_tri_cyl_all and (not is_rig or tri_lb >= min_tri_cyl_rig) and tri_lb >= min_box_all:
						continue
					var td := _tri_cyl_min_dist(va, vb, vc, ship_swept_r, ship_half_h)
					if td < min_tri_cyl_all:
						min_tri_cyl_all = td
						worst_tri_part = part_name
					if is_rig and td < min_tri_cyl_rig:
						min_tri_cyl_rig = td
						worst_rig_part = part_name
					if td < min_box_all:
						for sample_pt: Vector3 in [va_bay, vb_bay, vc_bay, (va_bay + vb_bay + vc_bay) / 3.0]:
							var w_pt: Vector3 = bay_xf * sample_pt
							var qy := absf(w_pt.y - box_center_world.y) - box_half_world.y
							for yi in 180:
								var c := cos_tab[yi]
								var s := sin_tab[yi]
								var px := w_pt.x * c + w_pt.z * s
								var pz := -w_pt.x * s + w_pt.z * c
								var bqx := absf(px - box_center_world.x) - box_half_world.x
								var bqz := absf(pz - box_center_world.z) - box_half_world.z
								var bd: float
								if bqx <= 0.0 and qy <= 0.0 and bqz <= 0.0:
									bd = maxf(bqx, maxf(qy, bqz)) * inv_k
								else:
									bd = Vector3(maxf(bqx, 0.0), maxf(qy, 0.0), maxf(bqz, 0.0)).length() * inv_k
								if bd < min_box_all:
									min_box_all = bd
									worst_part = part_name
									worst_yaw = yi * 2

			if check_walkways:
				if part_name.begins_with("bay_walkway_panel"):
					walkway_boxes.append(inst_box)
					var base_ys: PackedFloat32Array = mesh_top_faces_cache[mid]
					var world_ys := PackedFloat32Array()
					world_ys.resize(base_ys.size())
					for fi in base_ys.size():
						world_ys[fi] = (inst_xf * Vector3(0.0, base_ys[fi], 0.0)).y
					walkway_top_ys.append(world_ys)
				elif part_name.begins_with("bay_truss_unit"):
					var tc := inst_box.get_center()
					if absf(tc.z - 3.6) < 0.15 and absf(tc.y - floor_y) < 0.15:
						front_truss_x_ranges.append(Vector2(inst_box.position.x, inst_box.end.x))

		print("SY-A tri-clearance %s: min_tri_all=%.4f (part=%s) min_tri_rig=%.4f (rig=%s) min_box=%.4f (part=%s yaw=%d)"
			% [label, min_tri_cyl_all, worst_tri_part, min_tri_cyl_rig, worst_rig_part, min_box_all, worst_part, worst_yaw])
		check(min_tri_cyl_all >= 0.20, "exact triangle-vs-cylinder clearance >= 0.20 at %s (min=%.4f part=%s)" % [label, min_tri_cyl_all, worst_tri_part])
		check(min_tri_cyl_rig >= 0.20, "servicing rig triangle-vs-cylinder clearance >= 0.20 at %s (min=%.4f part=%s)" % [label, min_tri_cyl_rig, worst_rig_part])
		check(min_box_all >= 0.20, "dreadnought 360-deg yaw clearance >= 0.20 at %s (min=%.4f part=%s yaw=%d)" % [label, min_box_all, worst_part, worst_yaw])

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
		"sunward": {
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
		"meridian": {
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
		"hullbreakers": {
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
		"eclipse": {
			"kit": "eclipse",
			"families": [
				"eclipse_phase_arc", "eclipse_overhead_ring", "eclipse_spine_bar", "eclipse_anchor_node",
				"eclipse_monolith_pillar", "eclipse_archive_vault", "eclipse_shade_baffle", "eclipse_tether_emitter",
				"eclipse_grav_pylon", "eclipse_crown_projector", "eclipse_phase_beacon", "eclipse_lens_projector",
			],
			"forbidden": ["bay_truss", "bay_walkway", "bay_keel_rail", "bay_turntable", "bay_pedestal", "bay_crane_hook"],
			"beacon_prefixes": ["eclipse_phase_beacon"],
		},
		"glasswrights": {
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
	_check_triangle_cylinder_negative_controls()
	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var lighting_sigs := {}
	var industrial_beacon_cols := {}
	var checked_clearance_kits := {"industrial": true}
	var void_box := AABB(Vector3(-1.0, -1.65, -1.0), Vector3(2.0, 0.95, 2.0))
	for fac: String in ["sunward", "meridian", "hullbreakers", "chorus", "eclipse", "glasswrights"]:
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
			if fac == "glasswrights" and (mmi.layers & Podium.Look.RIM_SOFT_LAYER) != 0:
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
		and industrial_beacon_cols["sunward"] != industrial_beacon_cols["meridian"]
		and industrial_beacon_cols["sunward"] != industrial_beacon_cols["hullbreakers"]
		and industrial_beacon_cols["meridian"] != industrial_beacon_cols["hullbreakers"],
		"industrial factions apply distinct beacon palettes (%s)" % str(industrial_beacon_cols))

	# Verify Artoo Blocker #1 (bay belongs to C.RUN["fac"] when active; falls back to ship faction only when C.RUN == null)
	# and Artoo Note #2 (exact triangle-vs-cylinder clearance across all 6 factions' real XL dreadnought HullTable bounds).
	var fac_small_templates := {
		"sunward": "warden",
		"meridian": "h_picket",
		"hullbreakers": "c_raider",
		"chorus": "b_drone",
		"eclipse": "d_scythe",
		"glasswrights": "i_wisp",
	}
	var faction_dreadnoughts := [
		{"fac": "sunward", "tpl": "ascendant", "dims": Vector3(27.00, 5.50, 7.14)},
		{"fac": "meridian", "tpl": "h_boss", "dims": Vector3(31.20, 4.49, 12.76)},
		{"fac": "meridian", "tpl": "h_boss", "dims": Vector3(34.641, 4.958548, 14.14508), "pivot_center": Vector3(-0.000002, 0.0, 0.0), "tag": "hegemony_XL_H4_11_exact"},
		{"fac": "hullbreakers", "tpl": "c_boss", "dims": Vector3(26.14, 9.39, 9.80)},
		{"fac": "chorus", "tpl": "b_boss", "dims": Vector3(28.47, 8.48, 7.20)},
		{"fac": "eclipse", "tpl": "d_boss", "dims": Vector3(28.07, 6.44, 11.08)},
		{"fac": "glasswrights", "tpl": "i_boss", "dims": Vector3(25.99, 6.99, 8.47)},
	]
	var probe_manifest := ShipView.manifest()
	var added_codes: Array[String] = []
	var added_files: Array[String] = []
	var ensure_fixture := func(code: String, dims: Vector3) -> void:
		if probe_manifest["hulls"].has(code):
			return
		var box := BoxMesh.new()
		box.size = dims
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		var fpath := "user://gantry_3648_%s_%d.res" % [code, Time.get_ticks_usec()]
		if ResourceSaver.save(mesh, fpath) == OK:
			probe_manifest["hulls"][code] = {"res": fpath}
			added_codes.append(code)
			added_files.append(fpath)
	for fac: String in fac_small_templates:
		var tpl: String = fac_small_templates[fac]
		if campaign.HULLS.has(tpl):
			var cls := str(campaign.HULLS[tpl].get("cls", "Frigate"))
			ensure_fixture.call(HullTable.code_for(fac, cls), Vector3(10.0, 2.0, 3.0))

	var saved_run = campaign.RUN
	var saved_run_fac := str(campaign.RUN.get("fac", "sunward")) if campaign.RUN is Dictionary else "sunward"
	# 1. Active run lock: captured foreign prize hulls keep the player's C.RUN["fac"] bay while swapping the ship model.
	for run_fac: String in ["sunward", "glasswrights"]:
		campaign.RUN["fac"] = run_fac
		var want_kit: String = expected[run_fac]["kit"]
		for prize_fac: String in ["eclipse", "meridian"]:
			var prize_tpl: String = fac_small_templates[prize_fac]
			var prize_cls := str(campaign.HULLS[prize_tpl].get("cls", "Frigate"))
			var prize_code := HullTable.code_for(prize_fac, prize_cls)
			var probe := Podium.new()
			probe.size = Vector2(960, 720)
			root.add_child(probe)
			probe.setup(campaign, campaign.newShip(prize_tpl), Color.WHITE, true, true)
			check(probe.installed and probe.code == prize_code
				and probe.bay_faction() == run_fac and probe.bay_kit_id() == want_kit,
				"C.RUN['fac']=%s locks bay to %s (%s) while displaying captured %s hull (%s)"
				% [run_fac, run_fac, want_kit, prize_fac, probe.code])
			root.remove_child(probe)
			probe.free()
	# 2. No active run (C.RUN == null, e.g. front-end faction selection preview): bay follows previewed hull faction.
	campaign.RUN = null
	for fac: String in fac_small_templates:
		var tpl: String = fac_small_templates[fac]
		var preview_ship := {"uid": "preview_" + fac, "tpl": tpl}
		var probe := Podium.new()
		probe.size = Vector2(960, 720)
		root.add_child(probe)
		probe.setup(campaign, preview_ship, Color.WHITE, true, true)
		check(probe.installed and probe.bay_faction() == fac and probe.bay_kit_id() == expected[fac]["kit"],
			"C.RUN==null front-end preview selects %s bay (%s) for %s" % [fac, expected[fac]["kit"], tpl])
		root.remove_child(probe)
		probe.free()
	campaign.RUN = saved_run

	# 3. Real per-faction XL dreadnought HullTable bounds checked against each faction's bay kit (exact triangle clearance >= 0.20).
	var saved_asc_fixture: Variant = probe_manifest["hulls"].get("V1b_r_23", null)
	for fd: Dictionary in faction_dreadnoughts:
		var fac: String = fd["fac"]
		var tpl: String = fd["tpl"]
		var dims: Vector3 = fd["dims"]
		check(campaign.HULLS.has(tpl), "XL flagship template exists: " + tpl)
		if not campaign.HULLS.has(tpl):
			continue
		var cls := str(campaign.HULLS[tpl].get("cls", "Dreadnought"))
		var code := HullTable.code_for(fac, cls)
		var drawn_l := HullTable.drawn_length(code, cls)
		check(drawn_l >= HullTable.TWO_HEX_LEN - 0.1, "%s (%s) uses real HullTable XL drawn length (%.2f)" % [code, cls, drawn_l])
		var box := BoxMesh.new()
		box.size = dims
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
		var fpath := "user://gantry_3648_xl_%s_%d.res" % [code, Time.get_ticks_usec()]
		check(ResourceSaver.save(mesh, fpath) == OK, "saved XL fixture for %s" % code)
		probe_manifest["hulls"][code] = {"res": fpath}
		if code != "V1b_r_23" and not (code in added_codes):
			added_codes.append(code)
		added_files.append(fpath)
		campaign.RUN["fac"] = fac
		var probe := Podium.new()
		probe.size = Vector2(960, 720)
		root.add_child(probe)
		probe.setup(campaign, campaign.newShip(tpl), Color.WHITE, true, true)
		check(probe.installed and probe.bay_faction() == fac and probe.bay_kit_id() == expected[fac]["kit"],
			"XL flagship %s (%s) loads into %s bay (%s)" % [code, cls, fac, expected[fac]["kit"]])
		if probe.installed:
			if fd.has("pivot_center"):
				var pc: Vector3 = fd["pivot_center"]
				probe._bounds = AABB(pc - probe._bounds.size * 0.5, probe._bounds.size)
			var bay_tag: String = str(fd.get("tag", "%s_XL_%s" % [fac, code]))
			_check_bay_swept_clearance_and_corners(probe, bay_tag, expected[fac]["kit"] == "industrial")
		root.remove_child(probe)
		probe.free()
	if saved_asc_fixture != null:
		probe_manifest["hulls"]["V1b_r_23"] = saved_asc_fixture
	campaign.RUN["fac"] = saved_run_fac
	for c_code in added_codes:
		probe_manifest["hulls"].erase(c_code)
	for fp in added_files:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(fp))

	# Switch back to voidsworn and verify zero leaked orphan nodes
	stage.set_bay_faction("sunward")
	stage._frame()
	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	check(orphans_after <= orphans_before,
		"zero orphan nodes leaked across 6-faction bay swaps (before=%d after=%d)" % [orphans_before, orphans_after])


func _check_real_installed_xl_hulls() -> void:
	# Codex PR #3651 Run 2: fail-closed check against real installed XL hulls on disk.
	# Never overwrites ShipView.manifest() with BoxMesh stand-ins; fails closed naming every missing hull.
	var xl_specs := [
		{"fac": "sunward", "tpl": "ascendant", "code": "V1b_r_23"},
		{"fac": "meridian", "tpl": "h_boss", "code": "H4_11"},
		{"fac": "hullbreakers", "tpl": "c_boss", "code": "C19_51"},
		{"fac": "chorus", "tpl": "b_boss", "code": "B16_23"},
		{"fac": "eclipse", "tpl": "d_boss", "code": "D22_23"},
		{"fac": "glasswrights", "tpl": "i_boss", "code": "I8_37"},
	]
	var live_manifest := ShipView.manifest()
	var saved_run_fac := str(C.RUN.get("fac", "sunward")) if C.RUN is Dictionary else "sunward"
	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var missing_hulls: Array[String] = []
	for spec: Dictionary in xl_specs:
		var fac: String = spec["fac"]
		var tpl: String = spec["tpl"]
		var code: String = spec["code"]
		var want_kit := Podium.bay_kit_id_for(fac)
		var lookup_code := tpl if (live_manifest.get("ships", {}) as Dictionary).has(tpl) else code
		var found_res := ""
		for kind: String in ["ships", "hi", "hulls"]:
			var bucket: Dictionary = live_manifest.get(kind, {})
			if bucket.has(lookup_code):
				var candidate_res := str((bucket[lookup_code] as Dictionary).get("res", ""))
				if not candidate_res.is_empty() and ResourceLoader.exists(candidate_res):
					found_res = candidate_res
					break
		if found_res.is_empty():
			missing_hulls.append("%s (%s/%s)" % [code, fac, tpl])
			check(false, "real installed XL hull missing on disk: %s (%s/%s)" % [code, fac, tpl])
			continue
		C.RUN["fac"] = fac
		var probe := Podium.new()
		probe.size = Vector2(960, 720)
		root.add_child(probe)
		probe.setup(C, C.newShip(tpl), Color.WHITE, true, true)
		if not probe.installed:
			missing_hulls.append("%s (%s/%s: failed to load %s)" % [code, fac, tpl, found_res])
			check(false, "real installed XL hull failed to load: %s (%s)" % [code, found_res])
		else:
			check(probe.bay_faction() == fac and probe.bay_kit_id() == want_kit,
				"real XL hull %s loads in %s bay (%s)" % [code, fac, want_kit])
			var ship_view := probe._pivot.get_child(0) as ShipView if probe._pivot != null and probe._pivot.get_child_count() > 0 else null
			var real_mesh_count := 0
			var prim_mesh_count := 0
			if ship_view != null:
				for mi: MeshInstance3D in ship_view.meshes:
					if mi.mesh is PrimitiveMesh:
						prim_mesh_count += 1
					elif mi.mesh != null:
						real_mesh_count += 1
			check(real_mesh_count > 0 and prim_mesh_count == 0,
				"real XL hull %s uses authored mesh (real=%d prim=%d)" % [code, real_mesh_count, prim_mesh_count])
			var k := probe._bounds.get_longest_axis_size() / Podium.BAY_SHIP
			var inv_k := 1.0 / maxf(k, 0.001)
			var c_world := probe._bounds.get_center()
			var piv_r := 0.0
			for ci in 8:
				var ep := probe._bounds.get_endpoint(ci)
				piv_r = maxf(piv_r, Vector2(ep.x, ep.z).length() * inv_k)
			print("SY-A real-hull %s (%s/%s): res=%s bounds_size=%s pivot_center=%s pivot_swept_r=%.4f half_h=%.4f"
				% [code, fac, tpl, found_res, str(probe._bounds.size), str(c_world), piv_r, (probe._bounds.size.y * 0.5) * inv_k])
			_check_bay_swept_clearance_and_corners(probe, "real_%s_%s" % [fac, code], want_kit == "industrial")
		root.remove_child(probe)
		probe.free()
	if C.RUN is Dictionary:
		C.RUN["fac"] = saved_run_fac
	if not missing_hulls.is_empty():
		printerr("FAIL: --real-hulls missing or unloadable XL hulls (%d/6): %s" % [missing_hulls.size(), ", ".join(missing_hulls)])
	# Flush WorldBakes's deferred root attach (world_bake.gd _attach.call_deferred) before
	# checking orphan count; genuine leaked nodes remain unparented after a frame.
	await process_frame
	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	if orphans_after > orphans_before:
		root.print_orphan_nodes()
	check(orphans_after <= orphans_before,
		"zero orphan nodes leaked in --real-hulls check (before=%d after=%d)" % [orphans_before, orphans_after])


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
	var button := yard._offers.hexes[yard.stock.mods.size() + slot] if action == "refit" else _button(cmd, arg)
	check(button != null, "candidate button for " + action)
	if button == null: return
	var before := _snapshot()
	_hover(button)
	# Wave 2B (issue 4000): a Hull Broker offer is compared against the selected ship, as the yard shows it.
	var rows: Array = PreviewOp.plan(C, action, key, slot, yard.compare_baseline(action))["rows"]
	var expected := rows.filter(func(r): return not is_zero_approx(float(r["delta"])))
	var actual := _preview_rows(yard)
	check(actual == expected, action + " renders the PreviewOp rows exactly")
	check(_snapshot() == before, action + " preview is read-only")
	_unhover(button)


func _pick(uid: String) -> void:
	var matches: Array = _yard().find_children("*", "Button", true, false).filter(func(b): return b.get_meta("yard_ship", "") == uid)
	check(matches.size() == 1, "one fleet row for " + uid)
	if not matches.is_empty(): matches[0].pressed.emit()


# A hull offer's whole row reads on the bench (issue 4269); any other order reads from its own item.
func _item(button: Button) -> Control: return button.get_meta("offer_card") if button.has_meta("offer_card") else button.get_parent()
func _hover(button: Button) -> void: _item(button).mouse_entered.emit()
func _unhover(button: Button) -> void: _item(button).mouse_exited.emit()
func _labels(n: Node) -> Array: return n.find_children("*", "Label", true, false)
# Issue 4030: the full change list is the preview tags' hover (the chips and tracks show the moved figures).
func _preview_rows(yard: Yard) -> Array: return yard._delta_stats.get_meta("preview_rows", [])
func _meter_keys(yard: Yard) -> Array: return yard._meters.keys()
func _snapshot() -> String: return C.save_text() + "|" + str(C.rng.rng_s) + "|" + str(C.UID)


func _yard() -> Yard:
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion(): return child
	return null


func _button(action: String, arg: String) -> Button:
	if action == "repair": return _action_button(_yard()._action_well, action, arg)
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
	if _yard()._plan_on: _yard()._bay3d.pressed.emit()   # issue 4805: the gantry stands behind the 3D view button
	await _frames()


func _frames() -> void:
	for i in 5: await process_frame


func check(ok: bool, message: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + message)
