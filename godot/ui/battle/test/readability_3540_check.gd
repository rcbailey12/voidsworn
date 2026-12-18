extends SceneTree
## Issue 3540 run 1 regression checks for the five small non-ship battle readability fixes.
## Run: godot --headless --path godot --script res://ui/battle/test/readability_3540_check.gd

const HUD := preload("res://ui/battle/hud.gd")
const Plate := preload("res://ui/battle/ship_plate.gd")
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
	# 1. KEEL plan key hint clears all order rows, and routed shield tags honor the 17 px floor.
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
			"maxHp": 135, "sh": [10, 10, 10, 10], "shMax": 40, "shp": 40, "routed": [0], "code": "V15_37", "move": [4, 4],
			"weapons": [{"i": 0, "name": "Oath lance", "arc": "F", "kind": "lance", "range": 7, "distance": 5, "hit": 68, "ready": true}],
			"orders": [{"text": "Brace (B)", "act": "brace", "on": true}, {"text": "Focus fire", "act": "ability", "ability": "focus", "on": true},
				{"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}]})
		h.set_target({"name": "Cordon destroyer", "bearing": 1, "hit": 68, "exp_shields": 5, "exp_hull": 7, "gun": "Oath lance", "kind": "lance", "gun_index": 0})
		h.set_card({"name": "Dawn of Cinders", "tag": "UP", "keys": "Enter plays · Backspace undoes · Esc clears", "say": "1 gun aimed.", "teach": true,
			"buttons": [{"text": "Fire the Oath lance (Enter)", "act": "confirm", "on": true, "primary": true},
				{"text": "Step back (Backspace)", "act": "undo", "on": true}, {"text": "Clear plan (Esc)", "act": "cancel", "on": true},
				{"text": "End ship (Space)", "act": "end", "on": true}, {"text": "Next ship (Tab)", "act": "next", "on": true}]})
		h.ledger.layout()
		var key_items: Array = h.ledger.items.filter(func(it): return it.role == "keys")
		_check(key_items.size() == 1, "%dx%d: plan keys line laid out" % [sz.x, sz.y])
		if key_items.size() == 1:
			var kr: Rect2 = h.ledger.item_rect(key_items[0])
			var hit_gap := 999.0
			for it in h.ledger.items:
				if it.y > kr.position.y and it.x >= kr.position.x - 40.0 and it.x <= kr.end.x + 40.0:
					hit_gap = minf(hit_gap, float(it.y) - kr.end.y)
			_check(hit_gap >= 1.5, "%dx%d: plan keys line clears first order row (gap %.1f px)" % [sz.x, sz.y, hit_gap])
		var routed_items: Array = h.ledger.items.filter(func(it): return str(it.t).contains("routed"))
		_check(routed_items.size() == 1 and float(routed_items[0].size) >= 17.0,
			"%dx%d: routed shield tag respects 17 px floor" % [sz.x, sz.y])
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
	print("READABILITY_3540 fails=%d" % fails)
	quit(1 if fails > 0 else 0)
