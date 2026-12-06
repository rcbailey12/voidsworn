extends SceneTree
## Refs #3080 (Bet D). The destruct stand-in must not change what the player sees: on a dense synthetic hull (with kit
## plates, authored and plain), the wound rebuild draws the same triangles (positions, faces, normals, colours, the
## marks' data, cut lips and caps: bench/destruct_canon.gd) with the stand-in off and on, and with the wound pass in lane
## slices or serial; the death cut gives the same pieces triangle for triangle; and the stand-in is built once per
## surface and reused by the next rebuild of the session.

const GUARD := preload("res://tools/ci/check_guard.gd")
const PROXY := preload("res://fx/fx_destruct_proxy.gd")
const CANON := preload("res://bench/destruct_canon.gd")

var world: Node3D
var fails := 0


func _init() -> void:
	GUARD.arm(self, "destruct_proxy_3080_check", 300.0)
	_run.call_deferred()


func _ok(cond: bool, what: String) -> void:
	if cond:
		print("ok   ", what)
	else:
		fails += 1
		printerr("FAIL ", what)


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	for authored in [true, false]:
		await _case(authored)
	PROXY.enabled_override = -1
	PROXY.serial = false
	PROXY.lanes_override = -1
	PROXY.clear_session()
	if fails > 0:
		printerr("destruct_proxy_3080_check FAILED (%d)" % fails)
		quit(1)
		return
	print("destruct_proxy_3080_check PASS")
	quit()


func _case(authored: bool) -> void:
	var tag := "authored" if authored else "plain"
	var made: Array = CANON.synthetic_ship(world, 192, true, authored)
	var fx = made[0]
	var s = made[1]
	var L: float = s.hull.L
	_ok(PROXY.wants(s.hull.tri_count), "%s: the %d triangle hull is dense enough for the stand-in" % [tag, s.hull.tri_count])
	var ents: Array = CANON.ents(fx, s)
	_ok(ents.size() > 4, "%s: %d wound marks" % [tag, ents.size()])

	# the wound rebuild: stand-in off, on (lane slices), on (serial), then on again from the session's stand-in
	var canon := {}
	var removed := 0
	for mode in ["off", "on", "serial"]:
		PROXY.enabled_override = 0 if mode == "off" else 1
		PROXY.serial = mode == "serial"
		PROXY.lanes_override = 1   # the slices on free lanes (off by default until the PC timing run)
		PROXY.clear_session()
		s._orig = []
		var res: Dictionary = CANON.rebuild(s, ents)
		canon[mode] = CANON.wound_canon(res, L)
		if mode == "off":
			removed = int(canon[mode]["surf0"]["tris"])
	_ok(canon["off"].has("inside_lip") and canon["off"].has("skin") and canon["off"].has("inside"),
		"%s: the wound has cut lips, inside and overlay skin to compare" % tag)
	var d: Dictionary = CANON.diff(canon["off"], canon["on"])
	_ok(d.is_empty(), "%s: the wound with the stand-in draws the same triangles as the full mesh pass (%d kept hull faces) %s" % [tag, removed, str(d)])
	d = CANON.diff(canon["on"], canon["serial"])
	_ok(d.is_empty(), "%s: lane slices draw the same as the serial pass %s" % [tag, str(d)])
	PROXY.serial = false
	var built := PROXY.builds
	_ok(built > 0, "%s: the stand-in was built for the dense surface" % tag)
	d = CANON.diff(canon["off"], CANON.wound_canon(CANON.rebuild(s, ents), L))
	_ok(PROXY.builds == built, "%s: the next rebuild reuses the session's stand-in (built %d, now %d)" % [tag, built, PROXY.builds])
	_ok(d.is_empty(), "%s: the reused stand-in draws the same wound %s" % [tag, str(d)])

	# the death cut: the same pieces, triangle for triangle
	var pieces := {}
	for mode in ["off", "on"]:
		PROXY.enabled_override = 0 if mode == "off" else 1
		PROXY.clear_session()
		pieces[mode] = CANON.death_canon(await CANON.death_pieces(self, fx, s), L)
	_ok(not (pieces["off"] as Dictionary).is_empty(), "%s: the death cut made pieces (%d piece surfaces)" % [tag, pieces["off"].size()])
	d = CANON.diff(pieces["off"], pieces["on"])
	_ok(d.is_empty(), "%s: death pieces with the stand-in are the same triangles %s" % [tag, str(d)])
	PROXY.enabled_override = -1
	fx.queue_free()
	await process_frame
