extends "res://world/world_shots.gd"
# Issue 1454 CB-1 picture: the same battle and the same board rings with Colorblind mode off, then on. A target ring, two
# "in reach from the plan" rings, a danger ring and the hovered hex sit around one ship's move hexes, at the close (r 60)
# and battle (r 140) cameras. Presentation only: the overlay is set straight on the board (what battle.gd's _overlay draws).
#   godot --path godot --resolution 1920x1080 res://render/colorblind_capture.tscn -- --out DIR --only open_iron --looks x --tag <sha>
# VS_1374_HIDE_SHIPS=1 hides the ships (the cloud copy has no built hulls). Writes <case>_cb1_<tag>_<off|on>_c<r>.jpg.

const BoardScript := preload("res://render/board.gd")


func _looks(b, name: String, _home: Dictionary) -> void:
	var cam = b.cam
	var board = b.board
	var T: Dictionary = b.V.get("terrain", {})
	# the open hex nearest the centre with open hexes all round it
	var focus := Vector2i(0, 0)
	var best := 1 << 30
	for h in board.cells:
		var k := "%d,%d" % [h.q, h.r]
		if T.has(k): continue
		var open := 0
		for g in board.cells:
			var d: int = board._hdist(h.q, h.r, g.q, g.r)
			if d <= 5 and not T.has("%d,%d" % [g.q, g.r]): open += 1
		var score: int = -open * 4 + board._hdist(h.q, h.r, 0, 0)
		if score < best:
			best = score
			focus = Vector2i(h.q, h.r)
	if OS.get_environment("VS_1374_HIDE_SHIPS") == "1":
		for id in b.views: b.views[id].visible = false
		PG.count = 0
		PG.codes.clear()
	for id in b.views: b.views[id].set_process(false)
	var fills := {}
	var rings := {}
	var styles := {}
	var picks := {"target": "", "plan1": "", "plan2": "", "danger": "", "hover": ""}
	for h in board.cells:
		var k := "%d,%d" % [h.q, h.r]
		if T.has(k): continue
		var d: int = board._hdist(h.q, h.r, focus.x, focus.y)
		if d >= 1 and d <= 2:
			fills[k] = board.REACH_FILL
			styles[k] = 1
			if d == 2 and picks["hover"] == "": picks["hover"] = k
		elif d == 4:
			for p in ["target", "plan1", "plan2", "danger"]:
				if picks[p] == "" and _apart(board, k, picks):
					picks[p] = k
					break
	rings[picks["target"]] = BoardScript.TARGET_RING
	rings[picks["plan1"]] = BoardScript.LS.ROLE["target_plan"]
	rings[picks["plan2"]] = BoardScript.LS.ROLE["target_plan"]
	rings[picks["danger"]] = BoardScript.LS.ROLE["danger"]
	print("[cb1] %s: focus %s, %s" % [name, focus, picks])
	var fc: Vector3 = board.hex_world(focus.x, focus.y)
	var tag := str(args.get("tag", "now"))
	BL.set_look("cine", false)
	for r in [60.0, 140.0]:
		for on in [false, true]:
			board.set_colorblind(on)
			board.set_overlay(fills, rings, styles)
			board.set_focus(fc)
			var hq: PackedStringArray = str(picks["hover"]).split(",")
			board.set_hover(int(hq[0]), int(hq[1]))
			cam.b = 0.95
			cam.r = r
			cam.t = fc + Vector3(0, 0, -10)
			cam.snap()
			await _settle()
			await _snap("%s_cb1_%s_%s_c%d" % [name, tag, "on" if on else "off", int(r)])
	board.set_colorblind(false)


func _apart(board, k: String, picks: Dictionary) -> bool:
	var q: PackedStringArray = k.split(",")
	for p in picks:
		if str(picks[p]) == "": continue
		var o: PackedStringArray = str(picks[p]).split(",")
		if board._hdist(int(q[0]), int(q[1]), int(o[0]), int(o[1])) < 2: return false
	return true
