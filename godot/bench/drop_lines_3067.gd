extends SceneTree
# Issue 3067 (R554, RULEBOOK 7.10): the PC look for hover-only drop-lines and the quieter hex grid, in the live test battle.
# One launch per commit (tools/pc/jobs/OPUS3067_DROPLINES.bat runs this file from the head checkout against both the
# control and the head project, so the control commit needs nothing new):
#   --part shots --out <dir> --commit <sha> --seed <n> --no-tips
#     boots the real battle on the given seed (the battle scene reads --seed and --no-tips itself; both commits get the
#     same battle, fleets and sky; Neon look r1 caught two random battles), waits for the player's turn, then shoots four states at the battle camera (170 out, 0.98
#     from vertical, fov 45) and the close camera (26 out), framed on the state's subject ship:
#       plan      the highest raised player ship selected with a move planned on its ghost (its drop-line shown)
#       rest      nothing selected or hovered (the plan cleared)
#       hover     the pointer on the highest other raised hull or wing (enemy first) through the real pointer pick
#       tactical  rest with Z's full tactical grid on
#     writes <state>_c170.png and <state>_c26.png, and summary.md / summary.json with the drop-lines drawn per state,
#     what the pointer pick actually hovered and whether a move is really planned at each frame; a mismatch, or no move
#     planned for the plan frames (INCOMPLETE), fails the run (Artoo on 1a2ea63b)
#   --part compare --before <control dir> --after <head dir> --out <dir>
#     control left, head right, one picture per state and camera (headless), scaled so the stamped picture stays under
#     720 px tall (RULEBOOK 1)
# Pictures save only through res://tools/picture_provenance.gd. A look only: no rules change.
const BattleScene = preload("res://scenes/battle/battle.tscn")
const PICTURE := preload("res://tools/picture_provenance.gd")
const STATES := ["plan", "rest", "hover", "tactical"]
const CAMS := [170, 26]
var b
var args := {}
var lines: Array = []
var data := {}


func _init() -> void:
	var ua := OS.get_cmdline_user_args()
	var i := 0
	while i < ua.size():
		var k := str(ua[i])
		if k.begins_with("--") and i + 1 < ua.size() and not str(ua[i + 1]).begins_with("--"):
			args[k.substr(2)] = str(ua[i + 1])
			i += 2
		else:
			args[k.trim_prefix("--")] = "1"
			i += 1
	_run.call_deferred()


func _run() -> void:
	var part := str(args.get("part", "shots"))
	var ok := false
	if part == "compare":
		ok = _compare()
	else:
		ok = await _shots()
	print("[drop_lines_3067] %s %s" % [part, "PASS" if ok else "FAIL"])
	if b != null and is_instance_valid(b):
		b.queue_free()
		await process_frame
	quit(0 if ok else 1)


func _idle() -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player"


func _rules_free() -> void:
	for i in 1800:
		if not b.thinking and not b._worker_owns_rules() and b._threat_tid < 0 and b._threat_current():
			return
		await process_frame


func _raised() -> Array:
	var out: Array = []
	for id in b.views:
		var sv = b.views[id]
		if is_instance_valid(sv) and sv.drop != null and not sv.dead and not sv.wreck and sv.visible:
			out.append(str(id))
	out.sort()
	return out


func _shown() -> Array:
	var out: Array = []
	for id in b.views:
		var sv = b.views[id]
		if is_instance_valid(sv) and sv.drop != null and (sv.drop.visible or (sv.drop_dot != null and sv.drop_dot.visible)):
			out.append(str(id))
	out.sort()
	return out


func _away() -> void:
	b._on_hover(Vector2(2.0, 2.0))
	if str(b._hover_uid) != "":
		b._on_hover(Vector2(-4000.0, -4000.0))


func _frame(subject: String, r: float) -> void:
	var cam = b.cam
	var p: Vector3 = b.views[subject].visual_position() if b.views.has(subject) else cam.home
	cam.t = Vector3(p.x, 0.0, p.z)
	cam.r = r
	cam.b = 0.98
	cam.snap()


func _shoot(state: String, subject: String, hover_id: String, out: String) -> bool:
	var ok := true
	for c in CAMS:
		_frame(subject, float(c))
		for i in 4:
			await process_frame
		if hover_id != "":
			b._on_hover(b.cam.unproject_position(b.views[hover_id].visual_position()))
		else:
			_away()
		# Artoo on 1a2ea63b: the receipt names what the pick actually hovered, never the request
		var picked := str(b._hover_uid)
		var hover_ok := picked == hover_id
		var plan_ok := true
		if state == "plan":
			plan_ok = b.plan != null and str(b.sel) == subject
		for id in b.views:
			var sv = b.views[id]
			if is_instance_valid(sv) and sv.drop != null:
				sv._drop_step(1.0)
		for i in 20:
			await process_frame
		var headless := DisplayServer.get_name() == "headless"
		if not headless:
			await RenderingServer.frame_post_draw
		var img: Image = null if headless else root.get_texture().get_image()
		var path := out.path_join("%s_c%d.png" % [state, c])
		var drawn := _shown()
		if img == null:
			lines.append("- %s cam %d: no picture (headless dry run)" % [state, c])
		elif preload("res://tools/picture_provenance.gd").save_png(img, path, PICTURE.capture_stage(), true) != OK:
			ok = false
			lines.append("- %s cam %d: picture FAILED to save" % [state, c])
		var verdict := "ok"
		if not hover_ok:
			verdict = "FAIL: pick hovered %s, wanted %s" % [picked if picked != "" else "none", hover_id if hover_id != "" else "none"]
			ok = false
		elif not plan_ok:
			verdict = "FAIL: no planned move on %s at this frame" % subject
			ok = false
		lines.append("- %s cam %d: subject %s, selected %s, move planned %s, pick hovered %s, drop-lines drawn %d %s (%s)" % [state, c, subject,
			str(b.sel) if str(b.sel) != "" else "none", "yes" if b.plan != null else "no", picked if picked != "" else "none",
			drawn.size(), str(drawn), verdict])
		data["%s_c%d" % [state, c]] = {"subject": subject, "selected": str(b.sel), "planned": b.plan != null,
			"hover_wanted": hover_id, "hover_picked": picked, "drawn": drawn, "verdict": verdict}
	return ok


func _shots() -> bool:
	var out := str(args.get("out", "user://drop_lines_3067"))
	DirAccess.make_dir_recursive_absolute(out)
	b = BattleScene.instantiate()
	b.tips_off = true
	root.add_child(b)
	var t0 := Time.get_ticks_msec()
	while not _idle() and Time.get_ticks_msec() - t0 < 600000:
		await process_frame
	if not _idle():
		lines.append("- the battle never reached the player's turn in 600 s")
		_write(out)
		return false
	await _rules_free()
	if b.has_method("_tip_dismiss"):
		b._tip_dismiss("bench")   # Neon look r1: no tip card over the board
	b._refresh_ui()
	var raised := _raised()
	# Neon look r1: stage clearly raised subjects (a short stem under a low cruiser hides behind its hull at cam 170)
	var plan_id := ""
	var hover_id := ""
	var best := -INF
	for id in raised:
		var u: Dictionary = b.VU.get(id, {})
		var y: float = b.views[id].visual_position().y
		if str(u.get("side", "")) == "player" and not bool(u.get("squadron", false)) and b._usable(u) and y > best:
			plan_id = id
			best = y
	best = -INF
	for id in raised:
		var y: float = b.views[id].visual_position().y + (100.0 if str(b.VU.get(id, {}).get("side", "")) == "enemy" else 0.0)
		if id != plan_id and y > best:
			hover_id = id
			best = y
	data["commit"] = str(args.get("commit", ""))
	data["seed"] = str(b.args.get("seed", ""))
	data["raised"] = raised
	if not b.args.has("seed"):
		lines.append("- FAIL: no --seed given, so control and head would roll different battles")
		_write(out)
		return false
	var heights: Array = []
	for id in raised:
		heights.append("%s %+.2f" % [id, b.views[id].visual_position().y])
	lines.append("Seed %s, map %s, tips %s" % [str(b.args.get("seed")), str(b.api.world_info().get("biome", "")), "off" if b.tips_off else "ON"])
	lines.append("Raised hulls and wings with a drop-line built: %d %s" % [raised.size(), ", ".join(heights)])
	if plan_id == "" or hover_id == "":
		lines.append("- no raised player ship to plan or no second raised ship to hover (plan %s, hover %s)" % [plan_id, hover_id])
		_write(out)
		return false
	var ok := true
	print("[drop_lines_3067] player turn reached; plan %s, hover %s" % [plan_id, hover_id])
	# plan: select the raised player ship and plan a move on its ghost
	b.select(plan_id)
	await _rules_free()
	b._refresh_ui()
	if b.reach_map.is_empty():
		b._update_reach()
	var here := Vector2i(int(b.VU[plan_id]["q"]), int(b.VU[plan_id]["r"]))
	var planned_to := ""
	for k in b.reach_map:
		var kp: PackedStringArray = str(k).split(",")
		var h := Vector2i(int(kp[0]), int(kp[1]))
		if h != here and b._unit_at(h.x, h.y).is_empty():
			b.hover = h
			b._on_click()
			await _rules_free()
			if b.plan != null:
				planned_to = str(k)
				break
	# Artoo on 1a2ea63b: a frame is labelled plan only when a real move is planned on the ghost
	if planned_to == "":
		lines.append("Plan: INCOMPLETE, no move could be planned for %s; no plan frames shot" % plan_id)
		data["plan"] = "INCOMPLETE"
		ok = false
	else:
		lines.append("Planned move for %s to %s" % [plan_id, planned_to])
		ok = await _shoot("plan", plan_id, "", out) and ok
	# rest: the plan cleared, nothing selected or hovered
	b._plan_clear()
	b.sel = ""
	b._refresh_ui()
	ok = await _shoot("rest", plan_id, "", out) and ok
	# hover: the pointer on a raised hull through the real pick
	ok = await _shoot("hover", hover_id, hover_id, out) and ok
	# tactical: rest with Z's full grid (it keeps the full line width)
	_away()
	var bl = load("res://world/board_look.gd")
	var was: bool = bl.tactical
	if not was:
		b.board.toggle_tactical_grid()
	lines.append("Z tactical grid on for the tactical frames: %s" % ("yes" if bl.tactical else "NO (look is not cine)"))
	ok = await _shoot("tactical", plan_id, "", out) and ok
	if bl.tactical != was:
		b.board.toggle_tactical_grid()
	_write(out)
	return ok


func _write(out: String) -> void:
	var md := "# Issue 3067 drop-lines look, commit %s\n\n%s\n" % [str(args.get("commit", "?")), "\n".join(lines)]
	var f := FileAccess.open(out.path_join("summary.md"), FileAccess.WRITE)
	if f != null:
		f.store_string(md)
		f.close()
	var j := FileAccess.open(out.path_join("summary.json"), FileAccess.WRITE)
	if j != null:
		j.store_string(JSON.stringify(data, "  "))
		j.close()
	print(md)


func _compare() -> bool:
	var before := str(args.get("before", ""))
	var after := str(args.get("after", ""))
	var out := str(args.get("out", ""))
	DirAccess.make_dir_recursive_absolute(out)
	var ok := true
	for s in STATES:
		for c in CAMS:
			var name := "%s_c%d.png" % [s, c]
			var l := Image.load_from_file(before.path_join(name))
			var r := Image.load_from_file(after.path_join(name))
			if l == null or r == null or l.is_empty() or r.is_empty():
				print("[drop_lines_3067] compare: missing ", name)
				ok = false
				continue
			l.convert(Image.FORMAT_RGB8)
			r.convert(Image.FORMAT_RGB8)
			if r.get_size() != l.get_size():
				r.resize(l.get_width(), l.get_height())
			var pair := Image.create(l.get_width() * 2 + 8, l.get_height(), false, Image.FORMAT_RGB8)
			pair.fill(Color(0.16, 0.16, 0.16))
			pair.blit_rect(l, Rect2i(Vector2i.ZERO, l.get_size()), Vector2i.ZERO)
			pair.blit_rect(r, Rect2i(Vector2i.ZERO, r.get_size()), Vector2i(l.get_width() + 8, 0))
			# 600 px tall, so with the provenance strips the picture stays under 720 px (RULEBOOK 1; Neon look r1: 835 at half)
			pair.resize(int(round(pair.get_width() * 600.0 / pair.get_height())), 600, Image.INTERPOLATE_LANCZOS)
			if preload("res://tools/picture_provenance.gd").save_png(pair, out.path_join("control_left_head_right_" + name), PICTURE.capture_stage(), true) != OK:
				ok = false
	return ok
