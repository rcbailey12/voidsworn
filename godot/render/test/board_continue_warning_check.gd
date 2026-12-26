extends SceneTree
# Issue 4632: Continue can request the same three strips on a board kept between encounters.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BOARD := preload("res://render/board.gd")

class StubRules extends RefCounted:
	func view() -> Dictionary:
		return {"hexes": [{"q": -1, "r": 0}, {"q": 0, "r": 0}, {"q": 1, "r": 0}], "terrain": {}}

var failures := 0


func _init() -> void:
	GUARD.arm(self, "board_continue_warning_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: ", message)


func _request(board: BOARD) -> void:
	board.set_arrival({"1,0": true}, "enemy")
	board.set_pursuit({"-1,0": true})
	board.set_reach({"0,0": true, "1,0": true})


func _expect_strips(board: BOARD, step: String) -> void:
	var counts := {}
	for child in board.get_children():
		if child.has_meta("edge_kind"):
			var kind: String = child.get_meta("edge_kind")
			counts[kind] = counts.get(kind, 0) + 1
	var strips := {"ArrivalEdge": board.arrival_edge, "ArrivalEdgeRear": board.pursuit_edge, "ReachEdge": board.reach_edge}
	for kind in strips:
		var edge = strips[kind]
		_check(counts.get(kind, 0) == 1 and is_instance_valid(edge) and edge.get_parent() == board
			and not edge.is_queued_for_deletion() and edge.is_visible_in_tree() and edge.mesh != null
			and edge.mesh.get_surface_count() > 0 and edge.mesh.surface_get_array_len(0) > 0,
			"%s needs one visible, non-empty %s" % [step, kind])


func _run() -> void:
	var rules := StubRules.new()
	var board := BOARD.new()
	root.add_child(board)
	board.build(rules)
	_request(board)
	_expect_strips(board, "initial battle")

	# battle.gd frees stage_encounter_nodes(), including all board children, before reset.
	for child in board.get_children():
		child.free()
	board.reset_encounter()
	_check(board.arrival_key == "" and board.pursuit_key == "" and board.reach_key == "", "reset clears strip keys")
	board.build(rules)
	_request(board)
	_expect_strips(board, "Continue")
	if failures == 0:
		# A second build queues the children itself. Reuse the keys before the frees drain.
		board.build(rules)
		_check(board.arrival_key == "" and board.pursuit_key == "" and board.reach_key == "", "build clears strip keys")
		_request(board)
		await process_frame
		_expect_strips(board, "direct rebuild")
		# Exercise stale cache hits independently of the board's reset paths.
		board.arrival_edge.free()
		board.pursuit_edge.queue_free()
		board.reach_edge.mesh = null
		_request(board)
		await process_frame
		_expect_strips(board, "lost meshes")
		var enemy := board.arrival_edge
		board.set_arrival({"1,0": true}, "player")
		_check(board.arrival_edge != enemy, "changing side replaces the arrival strip")
		await process_frame
		_expect_strips(board, "allied arrival")
		for i in 2:
			board.set_arrival({})
			board.set_pursuit({})
			board.set_reach({})
		await process_frame
		_check(board.arrival_edge == null and board.pursuit_edge == null and board.reach_edge == null, "empty strips stay clear")
	board.free()
	print("board_continue_warning_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)
