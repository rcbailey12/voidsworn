extends SceneTree
# R591 (issue 4266, superseding issue 1536): in a Hold battle the board stands the Navy relay beacon O3_11 upright (+Y)
# strictly centred beneath the hold hex (BEACON_TOP = -4.0, zero home_eye perspective offset), paired with a vertical
# signal column, overhead capture crown and warm local bounce light. GitHub has no built ship files, so the check points
# the props' manifest at a stub box scene (fixtures/beacon) and checks, on a small board:
#   a Hold battle (two hold hexes, one well off the camera's axis): exactly one relay_beacon node, strictly centred at
#     (h.x, h.z) with zero horizontal offset, no longer than BEACON_LEN and inside its hex, its top at BEACON_TOP <= -3.5
#     below all warship keels, its lens (+x) upright (+Y);
#   a battle with another objective: no beacon and no relay signal rig;
#   a Hold battle on a build without O3_11: no beacon and no error (relay signal rig and label still build);
#   a stale manifest row naming a missing file: no beacon, and no load is tried (PR 1561 review);
#   the threaded prefetch the battle starts (A4P.prefetch_beacon) is collected by the board build, none left pending;
#   Council item 23 (issue 1403): one RELAY label inside the hold hex, with or without the beacon, none in a Rout battle.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BOARD := preload("res://render/board.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const STUB := "res://render/test/fixtures/beacon/beacon_stub.tscn"

class StubRules extends RefCounted:
	var v := {}
	func view() -> Dictionary:
		return v

var failures := 0


func _init() -> void:
	GUARD.arm(self, "hold_beacon_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		print("FAIL: ", message)


const UNITS := [{"id": "p1", "side": "player", "q": 0, "r": 3}, {"id": "p2", "side": "player", "q": 1, "r": 2},
	{"id": "e1", "side": "enemy", "q": 0, "r": -3}, {"id": "e2", "side": "enemy", "q": -1, "r": -2}]


func _board(obj) -> Node3D:
	var hexes := []
	for q in range(-3, 4):
		for r in range(-3, 4):
			if absi(q + r) <= 3:
				hexes.append({"q": q, "r": r})
	var rules := StubRules.new()
	rules.v = {"hexes": hexes, "terrain": {}, "obj": obj, "units": UNITS}
	var board: Node3D = BOARD.new()
	root.add_child(board)
	board.build(rules)
	return board


func _beacons(board: Node3D) -> Array:
	return board.find_children("relay_beacon", "", true, false)


# Council item 23 (issue 1403): the hold hex is named RELAY on the board, inside its own hex, drawn over ships, with or
# without the beacon model
func _label_checks(board: Node3D, hx: Vector2i, why: String) -> void:
	var found := board.find_children("relay_label", "Label3D", true, false)
	_check(found.size() == 1, "%s: %d RELAY labels on the board, want 1" % [why, found.size()])
	if found.size() != 1:
		return
	var l := found[0] as Label3D
	var hex: Vector3 = board.hex_world(float(hx.x), float(hx.y))
	var off := Vector2(l.global_position.x - hex.x, l.global_position.z - hex.z).length()
	_check(l.text == "RELAY" and l.visible, "%s: the label reads '%s'" % [why, l.text])
	_check(off < BOARD.HS, "%s: the label sits %.1f from the hold hex centre, want inside the hex (%.1f)" % [why, off, BOARD.HS])
	_check(l.no_depth_test and l.fixed_size and l.billboard == BaseMaterial3D.BILLBOARD_ENABLED, "%s: the label is not drawn over ships at a fixed screen size" % why)
	_check(board.relay_label == l, "%s: board.relay_label does not point at the label" % why)


func _box(n: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var bb: AABB = (mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).get_aabb()
		box = bb if first else box.merge(bb)
		first = false
	return box


# R591: the beacon stands upright (+Y) strictly centred at (h.x, h.z) directly beneath the gold hex with BEACON_TOP = -4.0,
# zero horizontal perspective shift, and zero hull clipping.
func _beacon_checks(board: Node3D, hx: Vector2i) -> void:
	var found := _beacons(board)
	_check(found.size() == 1, "a Hold battle at %s draws %d relay beacons, want 1" % [str(hx), found.size()])
	if found.size() != 1:
		return
	var node := found[0] as Node3D
	var box := _box(node)
	var hex: Vector3 = board.hex_world(float(hx.x), float(hx.y))
	var horiz_off := Vector2(box.get_center().x - hex.x, box.get_center().z - hex.z).length()
	_check(horiz_off < 0.01, "R591: the beacon's centre is %.3f units off the hold hex %s (want strictly centred)" % [horiz_off, str(hx)])
	var longest := maxf(box.size.x, maxf(box.size.y, box.size.z))
	_check(longest <= BOARD.BEACON_LEN + 0.05 and longest > 0.5 * BOARD.BEACON_LEN, "the beacon's longest side is %.2f, want up to %.2f" % [longest, BOARD.BEACON_LEN])
	_check(box.end.y <= -3.5 and is_equal_approx(box.end.y, BOARD.BEACON_TOP), "R591: the beacon's top is at %.2f, want BEACON_TOP (%.2f)" % [box.end.y, BOARD.BEACON_TOP])
	_check(maxf(box.size.x, box.size.z) < 2.0 * BOARD.HS, "the beacon (%.2f) is wider than its hex" % maxf(box.size.x, box.size.z))
	var lens: Vector3 = node.global_transform.basis * Vector3.RIGHT
	_check(lens.y > 0.99 and Vector2(lens.x, lens.z).length() < 0.01, "R591: the lens points %s, want upright (+Y)" % str(lens.normalized()))
	_check(board.relay_fx != null and board.relay_beam != null and board.relay_crown != null and board.relay_light != null,
		"R591: Hold battle builds relay signal column, capture crown and local bounce light")


func _run() -> void:
	A4P._man = {"ships": {"O3_11": {"res": STUB}}}
	var hold := {"type": "hold", "hex": {"q": 1, "r": -1}, "score": 0, "escore": 0}
	A4P.prefetch_beacon()
	_check(A4P._pending.has(STUB), "the beacon prefetch did not start a threaded load")
	# Let the worker finish before the board builds. Headless checks run on Godot's dummy renderer, whose mesh store is not
	# thread safe: the stub's box mesh made on the loader thread while the board made its hex meshes on this one raced, gave
	# null meshes and aborted Godot (exit 134) about one run in six (PR 1698 CI). The real renderers allocate meshes thread
	# safely, so the game's own prefetch overlap is unchanged; the collect still goes through the board build below.
	while ResourceLoader.load_threaded_get_status(STUB) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		OS.delay_msec(1)
	var board := _board(hold)
	_check(A4P._pending.is_empty(), "the board build left the beacon prefetch uncollected")
	_beacon_checks(board, Vector2i(1, -1))
	_label_checks(board, Vector2i(1, -1), "a Hold battle")
	board.free()
	# An off-axis hold hex stays strictly centred at (h.x, h.z) too (zero home_eye shift)
	var far := {"type": "hold", "hex": {"q": -3, "r": 0}, "score": 0, "escore": 0}
	board = _board(far)
	_beacon_checks(board, Vector2i(-3, 0))
	board.free()
	board = _board({"type": "rout"})
	_check(_beacons(board).is_empty(), "a Rout battle draws a relay beacon")
	_check(board.relay_fx == null and board.relay_beam == null and board.relay_crown == null and board.relay_light == null,
		"a Rout battle draws no relay signal rig")
	_check(board.find_children("relay_label", "", true, false).is_empty() and board.relay_label == null, "a Rout battle draws a RELAY label")
	board.free()
	A4P._man = {"ships": {}}
	board = _board(hold)
	_check(_beacons(board).is_empty(), "a build without O3_11 draws a relay beacon")
	_check(board.relay_fx != null, "a Hold battle without O3_11 still draws the relay signal rig")
	_label_checks(board, Vector2i(1, -1), "a Hold battle without O3_11")
	board.free()
	A4P._man = {"ships": {"O3_11": {"res": "res://render/test/fixtures/beacon/missing_beacon.scn"}}}
	_check(A4P._res("O3_11") == "", "a stale manifest row still names a file to load")
	A4P.prefetch_beacon()
	_check(A4P._pending.is_empty(), "a stale manifest row started a threaded load")
	board = _board(hold)
	_check(_beacons(board).is_empty(), "a stale manifest row draws a relay beacon")
	board.free()
	A4P._man = null
	print("hold_beacon_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)
