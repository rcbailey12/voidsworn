extends SceneTree
# Refs #4854. Exercise the first menu click and the real defend and planet boards.
const GUARD := preload("res://tools/ci/check_guard.gd")
const TITLE := preload("res://main/title.gd")
const BOARD := preload("res://render/board.gd")
const BV := preload("res://world/blocker_visuals.gd")
const API := preload("res://rules/battle_api.gd")

class MenuHost extends Node:
	var settings := {"reduce_motion": false}
	var starts := 0
	func has_campaign() -> bool: return false
	func new_run(_opts: Dictionary) -> void: starts += 1

var failures := 0


func _init() -> void:
	GUARD.arm(self, "pt10_world_title_bugs_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _run() -> void:
	root.size = Vector2i(2560, 1440)
	for returning in [false, true]:
		await _title(returning)
	for kind in ["station", "planet"]:
		await _board(kind)
	print("pt10_world_title_bugs_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


func _title(returning: bool) -> void:
	var label := "note_001 " + ("return" if returning else "launch")
	var host := MenuHost.new()
	root.add_child(host)
	var title := TITLE.new()
	title.returning = returning
	title.main = host
	host.add_child(title)
	await process_frame
	var bg: Control = title._bg
	_check(bg is ColorRect and bg.color.a == 1.0 and bg.color.get_luminance() < 0.05
		and bg.modulate.a == 1.0 and bg.get_global_rect() == root.get_visible_rect()
		and bg.mouse_filter == Control.MOUSE_FILTER_IGNORE, label + " needs an opaque dark cover without a panorama")
	var button := title.menu.get_child(0) as Button
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = button.get_global_rect().get_center()
		click.global_position = click.position
		click.pressed = down
		root.push_input(click, true)
	_check(host.starts == 1, label + " first click did not reach New run")
	title.reveal_showcase()
	title._reveal_tw.custom_step(0.1)
	_check(bg.modulate.a > 0.0 and bg.modulate.a < 1.0, label + " missing fade")
	title.cover_showcase()
	_check(bg.modulate.a == 1.0, label + " restart left the scene exposed")
	title.reveal_showcase()
	title._reveal_tw.custom_step(0.5 if returning else 3.0)
	_check(is_zero_approx(bg.modulate.a), label + " stranded cover")
	title.cover_showcase()
	title.reveal_showcase()
	title._rebuild()
	_check(is_zero_approx(title._bg.modulate.a), label + " resize stranded the cover")
	for i in 3: await process_frame
	host.free()


func _board(kind: String) -> void:
	var label := "note_026 " + kind
	var api := API.new()
	_check(api.load_rules() == "", label + " rules failed to load")
	var cfg := {"sector": 2, "admiral": "vex", "fleet": ["warden"], "fac": "sunward", "kind": "fight",
		"map": kind, "shape": "dense", "obj": "defend" if kind == "station" else "rout", "dep": "line"}
	api.new_battle_scenario(cfg, 4137)
	var board := BOARD.new()
	root.add_child(board)
	await board.build(api)
	var cells: Array = []
	for key in board.VW.terrain:
		if board.VW.terrain[key] == kind:
			cells.append(key)
	_check(not cells.is_empty(), label + " missing terrain")
	if cells.is_empty():
		board.free()
		return
	var idle := 0
	for node in board.blocker_visuals.get_children():
		var at := board.world_hex(node.position)
		if board.key(at.x, at.y) not in cells: continue
		for part in node.get_children():
			if part is MeshInstance3D and part.mesh is BoxMesh: idle += 1
	_check(idle == 0 and not board.solid_edges.visible, label + " drew %d idle hex segments" % idle)
	var qr: PackedStringArray = cells[0].split(",")
	var q := int(qr[0])
	var r := int(qr[1])
	if kind == "station":
		# Headless CI has no installed station. Its uncovered cells still need solid dock pieces.
		for key in cells:
			var pos: PackedStringArray = key.split(",")
			_check(BV.solid_at(board.props, board.hex_world(int(pos[0]), int(pos[1]))), label + " missing solid at " + key)
		_check("guard" in board.zone_of.values() and board.edges.visible and board.edges.mesh != null, label + " missing defend perimeter")
	else:
		_check(is_instance_valid(board.planet_node) and board.planet_node.mesh is SphereMesh, label + " missing planet")
	board.set_hover(q, r)
	var patch := board._hover_shown
	_check(patch != null and patch.visible and patch.mesh != null and cells.all(
		func(key): return board._hover_patch.has(key)), label + " missing hover footprint")
	board.toggle_tactical_grid()
	_check(board.solid_edges.visible and board.solid_edges.mesh != null and board._hover_shown == null, label + " missing Z footprint")
	board.toggle_tactical_grid()
	board.set_hover(99999, 99999)
	_check(not board.solid_edges.visible and (patch == null or not patch.visible), label + " outline stayed after hover and Z")
	var line := [{"q": q, "r": r}]
	board.show_blockers(line, api.blocker_area(line))
	_check(board.blocker_highlights.get_child_count() == (cells.size() if kind == "station" else 1), label + " missing obstruction")
	board.show_blockers([])
	_check(board.blocker_highlights.get_child_count() == 0, label + " obstruction stayed after targeting")
	board.free()
