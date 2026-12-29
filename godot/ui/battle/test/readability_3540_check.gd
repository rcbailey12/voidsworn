extends SceneTree
## Issue 3540 run 1 regression checks for the five small non-ship battle readability fixes.
## Run: godot --headless --path godot --script res://ui/battle/test/readability_3540_check.gd

const HUD := preload("res://ui/battle/hud.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const Plate := preload("res://ui/battle/ship_plate.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const CamRig := preload("res://render/camera_rig.gd")

var fails := 0


func _init() -> void:
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + msg)
	if not ok:
		fails += 1


func _run() -> void:
	# 1. KEEL plan key hint clears all order rows.
	for sz in [Vector2i(1920, 1080), Vector2i(2560, 1377)]:
		root.size = sz
		var h := HUD.new()
		root.add_child(h)
		await process_frame
		h.set_top(1, "Your turn (3 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)
		h.set_info({"foe_name": "Meridian Directorate", "foe_ships": 3, "heat": 1})
		h.set_command("Fire for effect", true)
		h.set_roster([{"id": "p0", "name": "Dawn of Cinders", "cls": "Cruiser", "code": "V15_37", "hp": 135, "maxHp": 135,
			"shMax": 40, "shp": 40, "status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 0}])
		h.set_panel({"name": "Dawn of Cinders", "cls": "Vigil-class cruiser", "side": "player", "flag": true, "hp": 135,
			"maxHp": 135, "sh": [10, 10, 10, 10], "shMax": 40, "shp": 40, "code": "V15_37", "move": [4, 4],
			"weapons": Deck.with_specs([{"i": 0, "name": "Oath lance", "arc": "F", "kind": "lance", "range": 7, "distance": 5, "hit": 68, "ready": true}]),
			"orders": [{"text": "Brace (B)", "act": "brace", "on": true}, {"text": "Focus fire", "act": "ability", "ability": "focus", "on": true},
				{"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}]})
		h.set_target({"name": "Cordon destroyer", "bearing": 1, "hit": 68, "exp_shields": 5, "exp_hull": 7, "gun": "Oath lance", "kind": "lance", "gun_index": 0})
		h.set_card({"name": "Dawn of Cinders", "tag": "UP", "planned": true, "say": "1 gun aimed.",
			"buttons": [{"text": "Fire the Oath lance (Enter)", "act": "confirm", "on": true, "primary": true},
				{"text": "Step back (Backspace)", "act": "undo", "on": true}, {"text": "Clear plan (Esc)", "act": "cancel", "on": true},
				{"text": "End ship (Space)", "act": "end", "on": true}, {"text": "Next ship (Tab)", "act": "next", "on": true}]})
		h.ledger.layout()
		# Issue 4320 (R593): the console prints no key at all; each plan button names its own on hover.
		_check(not h.ledger.items.any(func(it): return it.role in ["key", "keys"]), "%dx%d: no key on the console" % [sz.x, sz.y])
		for pair in [["confirm", "(Enter or Space)"], ["undo", "(Backspace)"], ["cancel", "(Esc)"]]:
			var btn: Array = h.ledger.hits.filter(func(x): return x.act == pair[0])
			_check(btn.size() == 1 and str(btn[0].tip).contains(pair[1]), "%dx%d: %s names its key on hover" % [sz.x, sz.y, pair[0]])
		# 3. label_blockers() covers top-corner veil margin up to y=0 (labels only; hud_blockers() stays the real panels).
		var blockers := h.label_blockers()
		var covers_top_right: bool = blockers.any(func(r: Rect2): return r.position.y <= 0.5 and r.end.x > float(sz.x) * 0.85)
		var covers_top_left: bool = blockers.any(func(r: Rect2): return r.position.y <= 0.5 and r.position.x < float(sz.x) * 0.15)
		_check(covers_top_left and covers_top_right, "%dx%d: label_blockers shields top-left and top-right corners to y=0" % [sz.x, sz.y])
		h.queue_free()
		await process_frame

	# 2. Enemy ship markers with odds expand vertically so 17 px numerals stay inside the box.
	for k in [1.0, 1.275]:
		var plate := Plate.new()
		root.add_child(plate)
		var data := {"name": "Destroyer 1", "friend": false, "disabled": false, "crippled": false, "spent": false,
			"shield": 28.0, "shield_max": 28.0, "generator_lost": false, "hunter": false, "hull_fraction": 1.0,
			"up": false, "sections": [], "odds": 68}
		plate.present(data, false, 170.0, k)
		var need_h := plate._row_h(plate._num, 17) + plate._px(2)
		_check(plate.size.y >= ceilf(need_h), "k=%.3f: marker with odds fits 17 px text inside box (%.0f >= %.0f)" % [k, plate.size.y, ceilf(need_h)])
		plate.queue_free()

	# 4. Firing arcs fade out smoothly at cam 26 and stay full strength at cam 170.
	var b := Battle.new()
	b.external = true
	b.tips_off = true
	b.args = {"shots": "", "no-tips": true}
	root.add_child(b)
	b.set_process(false)
	b.set_physics_process(false)
	b._fan_edge_mat = StandardMaterial3D.new()
	b.fan_root = Node3D.new()
	b.efan_root = Node3D.new()
	b.add_child(b.fan_root)
	b.add_child(b.efan_root)
	b.cam._cr = 170.0
	b._board_marks(true)
	_check(is_equal_approx(b._fan_edge_mat.albedo_color.a, 1.0) and b.fan_root.visible and b.efan_root.visible,
		"cam 170: firing arcs stay full alpha and visible")
	b.cam._cr = 26.0
	b._board_marks(true)
	_check(b._fan_edge_mat.albedo_color.a <= 0.001 and not b.fan_root.visible and not b.efan_root.visible,
		"cam 26: firing arcs fade out and hide cleanly")

	# 5. Simultaneous combat floats on the same ship do not overlap after _float_step.
	await process_frame
	b.cam.focus(Vector3.ZERO, 170.0)
	b.cam.snap()
	b._float_at(Vector3.ZERO, "-19 hull", Color("#ffad3b"), 0.0)
	b._float_at(Vector3.ZERO, "-12 shield", Color("#92b8e8"), Battle.FLOAT_LANE_SHIELD)
	b._float_at(Vector3.ZERO, "Fire on deck", Color("#f08a4b"), -24.0)
	for f in b.floats:
		var lbl: Label = f["lbl"]
		if lbl.size.y < 1.0:
			lbl.size = Vector2(120, 26)
	b._float_step(0.016)
	var float_ov := 0
	for i in b.floats.size():
		var ra := Rect2((b.floats[i]["lbl"] as Label).position, (b.floats[i]["lbl"] as Label).size)
		for j in range(i + 1, b.floats.size()):
			var rb := Rect2((b.floats[j]["lbl"] as Label).position, (b.floats[j]["lbl"] as Label).size)
			if ra.intersects(rb):
				float_ov += 1
	_check(float_ov == 0, "combat floats de-overlap vertically (%d overlaps)" % float_ov)
	b.queue_free()
	await process_frame

	# 6. Compact marker status glyphs separate ACID, FIRE, FOLDED and MARKED by shape and WCAG contrast.
	var acid := Plate.urgent_glyph_spec(Plate.ACID)
	var fire := Plate.urgent_glyph_spec(Plate.FIRE)
	var folded := Plate.urgent_glyph_spec(Plate.FOLDED)
	var marked := Plate.urgent_glyph_spec(Plate.MARKED)
	var folded_lethal := Plate.urgent_glyph_spec(Plate.FOLDED | Plate.LETHAL)
	var specs: Array[Dictionary] = [acid, fire, folded, marked]
	_check(acid.get("kind", "") == "acid" and fire.get("kind", "") == "fire"
		and folded.get("kind", "") == "folded" and marked.get("kind", "") == "marked"
		and Plate.urgent_glyph_spec(0).is_empty(), "urgent_glyph_spec classifies urgent statuses")
	var distinct_shapes := true
	var bounds_ok := true
	var contrast_ok := UiF2.contrast_ratio(folded_lethal["color"] as Color, Plate.MARKER_INK) >= 4.5
	for i in specs.size():
		var pts: Array[Vector2] = specs[i]["points"]
		bounds_ok = bounds_ok and pts.size() >= 5 and pts.all(func(v: Vector2) -> bool: return v.x >= 0.0 and v.x <= 9.0 and v.y >= 3.0 and v.y <= 15.0)
		contrast_ok = contrast_ok and UiF2.contrast_ratio(specs[i]["color"] as Color, Plate.MARKER_INK) >= 4.5
		for j in range(i + 1, specs.size()):
			if specs[i]["points"] == specs[j]["points"]:
				distinct_shapes = false
	_check(distinct_shapes and bounds_ok, "ACID, FIRE, FOLDED and MARKED have distinct compact silhouettes")
	var acid_col: Color = acid["color"]
	var fire_col: Color = fire["color"]
	var lum_gap := absf(UiF2.relative_luminance(acid_col) - UiF2.relative_luminance(fire_col))
	_check(contrast_ok and acid_col != fire_col and acid_col != (folded["color"] as Color) and fire_col != (folded["color"] as Color)
		and acid_col != (marked["color"] as Color) and fire_col != (marked["color"] as Color) and lum_gap >= 0.2,
		"ACID and FIRE colors stay distinct, WCAG >= 4.5:1 on MARKER_INK, and luminance-separated (dL=%.2f)" % lum_gap)
	var both := Plate.urgent_glyph_spec(Plate.ACID | Plate.FIRE)
	var lethal_fire := Plate.urgent_glyph_spec(Plate.FOLDED | Plate.LETHAL | Plate.FIRE)
	var nonlethal_fire := Plate.urgent_glyph_spec(Plate.FOLDED | Plate.FIRE)
	_check(both["kind"] == "acid" and both["points"] == acid["points"] and both["color"] == acid_col
		and lethal_fire["kind"] == "fire" and lethal_fire["points"] == fire["points"] and lethal_fire["color"] == fire_col
		and nonlethal_fire["kind"] == "folded" and nonlethal_fire["color"] == folded["color"]
		and folded_lethal["kind"] == "folded" and folded_lethal["points"] == folded["points"] and folded_lethal["color"] == Plate.LOST,
		"urgent_glyph_spec priority matches urgent_tags (ACID > FIRE, LETHAL FIRE > FOLDED, fallback LOST)")
	var mplate := Plate.new()
	mplate.visible = true
	root.add_child(mplate)
	var base_data := {"name": "Destroyer 1", "friend": false, "disabled": false, "crippled": false, "spent": false,
		"shield": 28.0, "shield_max": 28.0, "generator_lost": false, "hunter": false, "hull_fraction": 1.0,
		"up": false, "sections": [], "odds": -1}
	var parity_ok := true
	for mask: int in [Plate.ACID, Plate.FIRE, Plate.ACID | Plate.FIRE, Plate.FOLDED | Plate.LETHAL | Plate.FIRE, Plate.FOLDED | Plate.FIRE, Plate.MARKED]:
		var d := base_data.duplicate()
		d["urgent"] = mask
		mplate.present(d, false, 170.0, 1.0)
		var tags := mplate.urgent_tags()
		parity_ok = parity_ok and not tags.is_empty() and tags[0] == str(Plate.urgent_glyph_spec(mask)["kind"]).to_upper() and mplate.size.is_equal_approx(Vector2(62.0, 19.0))
		await process_frame
	mplate.present(base_data, false, 170.0, 1.0)
	await process_frame
	_check(parity_ok and mplate.size.is_equal_approx(Vector2(50.0, 19.0)), "compact plate layout and live draw match urgent_tags priority")
	mplate.queue_free()
	await process_frame
	print("READABILITY_3540 fails=%d" % fails)
	quit(1 if fails > 0 else 0)
