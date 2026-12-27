extends SceneTree
# Issue 4873: the board keeps the camera unless the player asks to see deaths up close.
const GUARD := preload("res://tools/ci/check_guard.gd")
const MAIN := preload("res://main/main.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const SHIP := preload("res://render/ship_view.gd")
const HT := preload("res://render/hull_table.gd")
const PAUSE := preload("res://ui/pause_menu.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "pt10_kill_cam_7ab_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _run() -> void:
	if not preload("res://main/test/title_settings_test.gd").isolated_profile():
		_check(false, "run in the isolated Godot checks profile")
		quit(1)
		return
	root.size = Vector2i(1920, 1080)
	var main := MAIN.new()
	var b = BATTLE.instantiate()
	b.external = true
	b.args.merge({"quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.set_process(false)
	b.cam.set_process(false)
	main.battle = b
	_check(main.settings.get("kill_cam") == false and b.get("kill_cam") == false, "fresh settings and battle default off")
	main.settings.erase("kill_cam")
	main._settings_to_battle(b)
	var ship := SHIP.new()
	ship.L = HT.drawn_length("", "Cruiser")
	ship.position = Vector3(20, 0, 10)
	b.add_child(ship)
	ship.set_process(false)
	b.views["mark"] = ship
	b.VU["mark"] = {"name": "Mark", "cls": "Cruiser", "side": "enemy"}
	var board: Dictionary = b.cam.cut_pose()
	_check(not b._kill_frame("mark") and b.cine_saved.is_empty() and b.cam.cut_pose() == board,
		"an older profile keeps the board pose")
	b._cine_release()
	b.cine = "all"
	b._cine_frame("mark", "mark", "kill")
	_check(b.cine_saved.is_empty(), "a direct kill shot cannot bypass Off")
	b._cine_release()
	_check(not b._open_kill_cut({"unit": "mark"}) and b.cine_saved.is_empty(), "Every Attack cannot bypass Off")
	b._cine_release()
	b._cine_frame("mark", "mark", "lance")
	_check(not b.cine_saved.is_empty() and not b._kill_cut_follows(null, "mark"), "a shot cannot hand off to a disabled cut")
	b._cine_release()
	b.cine = "key"
	var drawer := PAUSE.SettingsDrawer.new()
	drawer.main = main
	drawer.root = Control.new()
	root.add_child(drawer.root)
	drawer.root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	drawer.layout = MAIN.Title.SETTINGS_LAYOUT
	drawer.choices = MAIN.Title.SETTINGS_CHOICES
	drawer.k = 1.3
	var panel := drawer.open()
	for i in 5:
		await process_frame
	var list := panel.find_child("SettingsScroll", true, false) as ScrollContainer
	_check(list.get_v_scroll_bar().max_value <= list.size.y + 1.0, "Settings fits at Larger without scrolling")
	var toggle: Button
	for button in panel.find_children("*", "Button", true, false):
		if button.get_meta("setting_key", "") == "kill_cam":
			toggle = button
	_check(toggle != null and toggle.text == "Off", "Settings offers Death camera Off for an older profile")
	if toggle != null:
		toggle.pressed.emit()
	var restored := MAIN.new()
	restored._load_settings()
	_check(b.get("kill_cam") == true and restored.settings.get("kill_cam") == true, "the switch applies live and reloads On")
	_check(b._kill_frame("mark") and b.cam.t == ship.visual_position() and b.cam.r < board.r, "On frames the victim")
	b._cine_release()
	ship.L = HT.drawn_length("", "Dreadnought")
	b.VU["mark"]["cls"] = "Dreadnought"
	b._death_dof = true
	_check(b._open_kill_cut({"unit": "mark"}) and b.cam._close_dof, "a two-hex kill keeps the lens sharp")
	b._cine_release()
	b._apply_opt("kill_cam")
	_check(b.get("kill_cam") == false and MAIN.PlayerSettings.read_saved().get("kill_cam") == false,
		"the battle option saves Off again")
	var span := 2.0 * tan(deg_to_rad(b.cam.fov) * 0.5)
	for cls: String in ["Frigate", "Cruiser", "Battleship", "Dreadnought"]:
		var length := HT.drawn_length("", cls)
		var capital := HT.fx_band(cls) == "capital"
		var old_r := maxf(34.0, length / (span * (0.48 if capital else 0.44)))
		var pose: Dictionary = b.cam.impact_cut(ship.position, length, capital, [], false)
		var ratio := float(pose.r) / old_r
		_check(absf(ratio - 1.5) < 0.03 and pose.t == ship.position, "%s radius %.3fx" % [cls, ratio])
	drawer.root.queue_free()
	b.queue_free()
	restored.free()
	main.free()
	await process_frame
	await _lethal_shot_off()
	quit(1 if failures else 0)


# A small Chorus hull breaks faster than the flight back from a shot. Check the drawn pose at the split.
func _lethal_shot_off() -> void:
	var b := preload("res://scenes/battle/test/kill_cam_hold_pt9_check.gd").Stage.new()
	root.add_child(b)
	b.kill_cam = false
	for id: String in ["gun", "mark"]:
		var gun := id == "gun"
		var sv := SHIP.new()
		b.add_child(sv)
		sv.set_process(false)
		sv.position.x = -30.0 if gun else 30.0
		sv.L = 12.0
		sv._ring()
		sv.hull = Node3D.new()
		sv.add_child(sv.hull)
		var mesh := MeshInstance3D.new()
		mesh.mesh = BoxMesh.new()
		mesh.mesh.size = Vector3(12, 3, 4)
		mesh.mesh.subdivide_width = 11
		mesh.material_override = StandardMaterial3D.new()
		sv.hull.add_child(mesh)
		sv.meshes = [mesh]
		sv._remember_live_hull()
		b.views[id] = sv
		var fac := "meridian" if gun else "chorus"
		b.VU[id] = {"id": id, "name": id, "side": "player" if gun else "enemy", "fac": fac, "cls": "Frigate",
			"size": 0.5, "squadron": false, "flagship": false, "hp": 10.0, "maxHp": 100.0, "dead": false}
		b.gfx.add_ship(id, sv, {"faction": fac, "cls": "Frigate", "size": 0.5, "meshes": [mesh]})
	var mark = b.gfx.ship("mark")
	_check(b.gfx.kill_cut_ready("mark"), "the Chorus wreck is ready before the shot")
	b.cam.snap()
	var board: Dictionary = b.cam.applied_pose()
	b.play({"view": b.V, "events": [
		{"t": "fire", "unit": "gun", "target": "mark", "kind": "lance", "weapon_id": "lance", "weapon": null, "shots": [true], "quad": 0, "name": "Lance"},
		{"t": "hit", "unit": "gun", "target": "mark", "shield": 0.0, "hull": 40.0, "section": "mid", "crit": false, "killed": true},
		{"t": "death", "unit": "mark", "by": "gun", "weapon": "lance", "cause": "cut"}]})
	var home_at_split := false
	while b.game_t < 15.0 and (not b.played or not mark.has_meta("death_hidden")):
		await process_frame
		var whole: bool = not mark.has_meta("death_hidden")
		b.step(b.get_process_delta_time())
		if whole and mark.has_meta("death_hidden"):
			home_at_split = b.cam.applied_pose() == board and b.cine_saved.is_empty()
	_check(b.played and b.cues == ["cut_start lance", "cut_end"] and b.cam.returns == [board] and b.waits == [320.0, 80.0],
		"Off releases the lethal lance after the hit without a shot tail (waits %s)" % str(b.waits))
	_check(home_at_split and mark.dead and b.gfx.death_core_at("mark") >= 0.0, "Off shows the Chorus breakup on the board")
	b._gen += 1
	b.free()
