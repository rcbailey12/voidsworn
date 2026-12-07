extends SceneTree
# Issue 3111 run 2: Ryan's station-blocked shot (Dec 6 playtest shots 5 and 6) as two in-game stills. It loads test
# scenario s983_station_plain (the R314 station map: the big station blocks every hex within 2 of its centre), puts
# the player fleet on one side of the station and an enemy tucked against its far edge, selects a player ship whose
# line to that enemy crosses the station, and hovers the enemy so the whole station body is outlined (faint), the
# on-line station hexes are bright, and the hover tip names the blocker. Saves 01_game_cam.png (the battle's own
# camera, framed between the two ships) and 02_cam26.png (look_bench's camera 26 on the same midpoint), plus
# blocked_shot.txt with the blocker facts and PASS or FAIL.
# Run on the PC with installed hulls (a window, not headless), from the repo root:
#   godot --path godot --script <abs path>/contrib/opus/tools/issue3111/blocked_shot_capture.gd -- --out <abs dir>
# Optional: --quality high|max (default max). Exits 0 on PASS, 1 on FAIL.

const BATTLE := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")


class Cap extends "res://scenes/battle/battle.gd":
	var blocked_id := ""

	func start_default() -> void:
		var a = API.new()
		var e: String = a.load_rules()
		if e != "":
			_stop_before_battle(e)
			return
		a.interactive_deployment = false
		a.new_battle_scenario("s983_station_plain", 98322)
		var R = a.R
		var c: Dictionary = R.TERRAIN_META["station"]
		var cq := int(c.q); var cr := int(c.r)
		# the player fleet west of the station, the first enemy hugging its east edge, the rest out of the way to the south
		var spots := [[cq - 4, cr + 3], [cq - 5, cr + 3], [cq - 4, cr + 4], [cq - 5, cr + 4]]
		var i := 0
		for u in R.alive("player"):
			if R.jt(u.get("isSq")): continue
			var s: Array = spots[mini(i, spots.size() - 1)]
			u.merge({"q": s[0], "r": s[1], "facing": 0, "hexMoved": 0}, true)
			i += 1
		var foes: Array = R.alive("enemy").filter(func(x): return not R.jt(x.get("isSq")))
		foes[0].merge({"q": cq + 2, "r": cr - 1, "facing": 3, "hexMoved": 0}, true)
		blocked_id = str(foes[0]["id"])
		var far := [[cq + 3, cr + 3], [cq + 1, cr + 5]]
		for j in range(1, foes.size()):
			var s: Array = far[mini(j - 1, far.size() - 1)]
			foes[j].merge({"q": s[0], "r": s[1], "facing": 3, "hexMoved": 0}, true)
		a.set_undo(true)
		begin_with(a)


var b: Cap
var out := ""
var lines: Array = []
var fails := 0


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	for k in a.size():
		if a[k] == "--out" and k + 1 < a.size(): out = a[k + 1]
	if out == "":
		printerr("usage: -- --out <abs dir>")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()


func _note(ok: bool, what: String) -> void:
	lines.append(("PASS  " if ok else "FAIL  ") + what)
	if not ok: fails += 1
	print("[blocked-shot] ", "PASS " if ok else "FAIL ", what)


func _idle() -> void:
	var t0 := Time.get_ticks_msec()
	while (b.busy or b.warming or b._threat_busy or b.thinking or b.ending or b.opening) and not b.ended:
		await process_frame
		if Time.get_ticks_msec() - t0 > 180000: return
	for i in 3: await process_frame


func _save(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		print("[blocked-shot] (headless, not saved) ", name)
		return
	await create_timer(0.8).timeout
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var p := out.path_join(name)
	preload("res://tools/picture_provenance.gd").save_png(img, p, preload("res://tools/picture_provenance.gd").capture_stage())
	print("[blocked-shot] saved ", p)


func _hover(q: int, r: int) -> void:
	b.hover = Vector2i(q, r)
	b.board.set_hover(q, r)
	b._overlay()
	var sp: Vector2 = b.cam.unproject_position(b.board.hex_world(q, r))
	root.warp_mouse(sp)
	b.hud.show_tip(b._tip(), sp)


func _run() -> void:
	b = Cap.new()
	b.args["no-tips"] = true
	b.args["quality"] = "max"
	var a := OS.get_cmdline_user_args()
	for k in a.size():
		if a[k] == "--quality" and k + 1 < a.size(): b.args["quality"] = a[k + 1]
	root.add_child(b)
	while b.api == null or b.warming:
		await process_frame
	await _idle()
	await create_timer(2.0).timeout
	# whichever player ship is up: pick it, or the first one whose line to the hugging enemy crosses the station
	var tid := b.blocked_id
	var pick := ""
	for e in b.V["units"]:
		if e["side"] != "player" or e["dead"] or e["squadron"]: continue
		var lb: Array = b.api.line_blockers(b.api.unit(str(e["id"])), b.api.unit(tid))
		if lb.any(func(h): return str(h.kind) == "station"):
			if str(e["id"]) == b.sel or pick == "": pick = str(e["id"])
	_note(pick != "", "a player ship's line to %s crosses the station" % tid)
	if pick == "":
		_finish(); return
	if b.sel != pick:
		b.sel = pick
		b._refresh_ui()
		await _idle()
	var t: Dictionary = b.VU[tid]
	var mid: Vector3 = b._pos(tid).lerp(b._pos(b.sel), 0.5)
	b.cam.glide(mid, 0.3)
	await create_timer(1.0).timeout
	_hover(int(t["q"]), int(t["r"]))
	var lb2: Array = b._shot_blockers(t)
	var area: Array = b.api.blocker_area(lb2)
	var text: String = b._blocker_text(t)
	var tip: String = b._tip()
	lines.append("shooter %s (%s) at %s (%s); %d station hexes on the line, %d outlined" % [b._name(b.sel), b.sel, b._name(tid), tid, lb2.size(), area.size()])
	lines.append("blocker text: " + text)
	_note(area.size() == 19, "the whole station body is outlined (%d hexes)" % area.size())
	_note(text.begins_with("Blocked by the marked station.") and text.contains("whole outlined area"), "the blocker text names one station and its whole area")
	_note(tip.contains("station"), "the hover tip names the station")
	await _save("01_game_cam.png")
	# look_bench camera 26 on the same midpoint (bench/look_bench.gd _cam)
	b.cam.a = -PI / 2.0
	b.cam.b = 0.98
	b.cam.r = 26.0
	b.cam.t = Vector3(mid.x, 0, mid.z)
	b.cam.snap()
	await create_timer(0.5).timeout
	_hover(int(t["q"]), int(t["r"]))
	await _save("02_cam26.png")
	_finish()


func _finish() -> void:
	lines.append("%d checks, %d failed" % [lines.filter(func(l): return str(l).begins_with("PASS") or str(l).begins_with("FAIL")).size(), fails])
	var f := FileAccess.open(out.path_join("blocked_shot.txt"), FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(PackedStringArray(lines)) + "\n")
		f.close()
	quit(1 if fails > 0 else 0)
