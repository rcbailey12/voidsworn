extends SceneTree
# Issue 2501 (R497, RULEBOOK 7.10b): pictures of a two-hex ship in the real battle scene, at the battle camera.
#   MOV-2501  (default: your Sunward Dreadnought with a destroyer and a frigate)
#             1 at rest, selected: hull two hexes long on its stern and bow hexes, the capsule footprint
#             2 the plan ghost on a planned hex (blue reach: where the stern can end)
#             3 the move played: both hexes moved
#             4 a turn in place played: the bow swung around the stern
#   TGT-2501  (--target: scenario s2, the Directorate super-dreadnought)
#             1 the enemy super-dreadnought brought near your ship: two-hex broken outline
#             2 your ship selected: the red target ring on both of its hexes
#             3 aimed at it (the pick holds on either hex)
#             4 a ship of yours parked where its bow would swing: its turn is refused (rules check, printed)
# Each strip is 2 by 2, no taller than 720 px, its code name and stage on every frame. Exits 1 and names the step when a
# picture or a check fails.
# usage (needs a window): godot --path godot --script res://tools/probes/two_hex_2501_shots.gd -- --out <folder>
#   [--cam 170] [--stage "PC, installed in game"] [--seed 2501] [--target]

var b
const ShipViewS := preload("res://render/ship_view.gd")
var out := ""
var stage := ""
var label: Label
var failed := ""


func _initialize() -> void:
	_run.call_deferred()


func _arg(k: String, d := "") -> String:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--" + k)
	return a[i + 1] if i >= 0 and i + 1 < a.size() else d


func _fail(why: String) -> void:
	if failed == "":
		failed = why
	print("[two-hex-2501] FAIL ", why)


func _idle() -> void:
	var t0 := Time.get_ticks_msec()
	while b.warming and Time.get_ticks_msec() - t0 < 600000:
		await process_frame
	while b.busy or b.warming or b._threat_busy or b.thinking or not b.batches.is_empty():
		await process_frame
		if Time.get_ticks_msec() - t0 > 120000:
			break
	for i in 4:
		await process_frame


func _sync() -> void:
	b.api.version += 1
	b.V = b.api.view()
	b._index_view()
	for u in b.V["units"]:
		var sv = b.views.get(u["id"])
		if sv != null and not u["dead"]:
			sv.position = b.board.hex_world(int(u["q"]), int(u["r"]))
			sv.rotation.y = ShipViewS.yaw_of(int(u["facing"]))
			sv.cur_yaw = sv.rotation.y
			b._set_rest_band(u, sv)
	b.reach_map.clear()
	b._refresh_ui()


func _grab() -> Image:
	await RenderingServer.frame_post_draw
	var img: Image = root.get_viewport().get_texture().get_image()
	img.resize(640, int(640.0 * img.get_height() / img.get_width()), Image.INTERPOLATE_LANCZOS)
	return img


func _save(code: String, frames: Array) -> void:
	if frames.size() < 4:
		_fail("%s: only %d frames" % [code, frames.size()]); return
	var w: int = (frames[0] as Image).get_width()
	var h: int = (frames[0] as Image).get_height()
	var sheet := Image.create(w * 2, h * 2, false, (frames[0] as Image).get_format())
	for i in 4:
		sheet.blit_rect(frames[i], Rect2i(0, 0, w, h), Vector2i((i % 2) * w, (i / 2) * h))
	if sheet.get_height() > 720:
		sheet.resize(int(sheet.get_width() * 720.0 / sheet.get_height()), 720, Image.INTERPOLATE_LANCZOS)
	var p := out.path_join("%s.jpg" % code)
	preload("res://tools/picture_provenance.gd").save_jpg(sheet, p, 0.9, preload("res://tools/picture_provenance.gd").capture_stage())
	print("[two-hex-2501] ", p)


func _tag(code: String, what: String) -> void:
	label.text = "%s   %s   (2501 r1, %s)" % [code, what, stage]


func _two_hex(side: String) -> Variant:
	for u in b.api.R.alive(side):
		if b.api.R.hx2(u): return u
	return null


func _focus(u) -> void:
	b.cam.focus(b._pos(str(u["id"])), float(_arg("cam", "170")))
	await create_timer(1.2).timeout


func _move_strip() -> void:
	var R = b.api.R
	var me = _two_hex("player")
	if me == null:
		_fail("no two-hex ship in the player fleet"); return
	# clear room around it: every other ship at least 4 hexes away (the enemy starts far apart in a line deployment)
	var frames: Array = []
	b.select(str(me["id"]), "pick")
	await _idle()
	b._update_reach()
	b._overlay()
	await _focus(me)
	_tag("MOV-2501", "1 at rest: stern %d,%d bow %d,%d" % [int(me.q), int(me.r), int(R.bowOf(me).q), int(R.bowOf(me).r)])
	frames.append(await _grab())
	var best: Variant = null
	for k in b.reach_map:
		var st = b.reach_map[k]
		if R.hdist(st, {"q": me.q, "r": me.r}) >= 2 and int(st.f) == int(me["facing"]) and (best == null or int(st.cost) > int(best.cost)): best = st
	if best == null:
		print("[two-hex-2501] can_act %s phase %s busy %s think %s warm %s threat %s ended %s halt %s usable %s" % [b._can_act(), b.api.phase, b.busy, b.thinking, b.warming, b._threat_busy, b.ended, b._rules_halt_shown, b._usable(b._sel_unit())])
		print("[two-hex-2501] reach %d, sel %s, me %s mp %s act %s, side %s, states %d" % [b.reach_map.size(), b.sel, me.id, me.mp, me.get("activated"), R.B.side, R.computeReach(me, true).states.size()])
		_fail("no reachable hex two away"); return
	b.hover = Vector2i(int(best.q), int(best.r))
	b._on_click()
	b._overlay()
	await create_timer(0.6).timeout
	_tag("MOV-2501", "2 plan ghost: stern to %d,%d" % [int(best.q), int(best.r)])
	frames.append(await _grab())
	b._on_click()   # a second click on the planned hex commits
	await _idle()
	if int(me.q) != int(best.q) or int(me.r) != int(best.r):
		_fail("the move did not land on the planned hex"); return
	await _focus(me)
	_tag("MOV-2501", "3 move played: stern %d,%d bow %d,%d" % [int(me.q), int(me.r), int(R.bowOf(me).q), int(R.bowOf(me).r)])
	frames.append(await _grab())
	var f0 := int(me["facing"])
	var dir := 1 if R.turnRoom(me, 1) else -1
	if not R.canRotate(me):
		me["mp"] = max(1, me["mp"]); me["turnsLeft"] = max(1, me["turnsLeft"])   # a fixture turn: the picture shows the swing
	b._cmd(func(): return b.api.rotate(str(me["id"]), dir))
	await _idle()
	await create_timer(1.5).timeout
	if int(me["facing"]) == f0:
		_fail("the turn in place did not happen"); return
	_tag("MOV-2501", "4 turned in place: bow swung to %d,%d around the stern" % [int(R.bowOf(me).q), int(R.bowOf(me).r)])
	frames.append(await _grab())
	_save("MOV-2501", frames)


func _target_strip() -> void:
	var R = b.api.R
	var boss = _two_hex("enemy")
	var me: Variant = null
	for u in R.alive("player"):
		if not R.jt(u.get("isSq")) and not R.jt(u.get("activated")):
			me = u; break
	if boss == null or me == null:
		_fail("no enemy two-hex ship or no ready ship"); return
	# bring the boss four hexes ahead of my ship, facing it, on open board
	var f := int(me["facing"])
	var d: Array = R.DIRS[f]
	boss["q"] = int(me.q) + d[0] * 5; boss["r"] = int(me.r) + d[1] * 5; boss["facing"] = (f + 3) % 6
	R.settleFoot(boss)
	_sync()
	await _idle()
	var frames: Array = []
	var mid: Vector3 = b._pos(str(me["id"])).lerp(b._pos(str(boss["id"])), 0.5)
	b.cam.focus(mid, float(_arg("cam", "170")))
	await create_timer(1.2).timeout
	_tag("TGT-2501", "1 enemy super-dreadnought: stern %d,%d bow %d,%d" % [int(boss.q), int(boss.r), int(R.bowOf(boss).q), int(R.bowOf(boss).r)])
	frames.append(await _grab())
	b.select(str(me["id"]), "pick")
	await _idle()
	b._overlay()
	await create_timer(0.6).timeout
	_tag("TGT-2501", "2 your ship up: the red ring on both enemy hexes")
	frames.append(await _grab())
	var bow = R.bowOf(boss)
	var picked: Dictionary = b._unit_at(int(bow.q), int(bow.r))
	if picked.get("id", "") != boss["id"]:
		_fail("the bow hex does not pick the ship"); return
	b._target(str(boss["id"]))
	await create_timer(0.6).timeout
	_tag("TGT-2501", "3 aimed at it (%d gun(s)); the bow hex picks it too" % b.aims.size())
	frames.append(await _grab())
	# a friendly ship parked where the boss's bow would swing: its turn is refused
	var swing: Array = R.footAt(boss.q, boss.r, (int(boss.facing) + 1) % 6)
	var other: Variant = null
	for u in R.alive("player"):
		if not is_same(u, me) and not R.jt(u.get("isSq")): other = u; break
	if other != null:
		other["q"] = int(swing[1].q); other["r"] = int(swing[1].r)
		_sync()
		await _idle()
	var refused: bool = not R.turnRoom(boss, 1)
	print("[two-hex-2501] turn with a ship on the swing hex refused: ", refused)
	if not refused:
		_fail("the boss could turn into an occupied hex")
	b.cam.focus(b._pos(str(boss["id"])), float(_arg("cam", "170")))
	await create_timer(1.2).timeout
	_tag("TGT-2501", "4 a ship on its swing hex: its turn that way is refused")
	frames.append(await _grab())
	_save("TGT-2501", frames)


func _run() -> void:
	out = _arg("out", "user://two_hex_2501")
	stage = _arg("stage", "cloud, software renderer, no installed hulls")
	DirAccess.make_dir_recursive_absolute(out)
	var scene: PackedScene = load("res://scenes/battle/battle.tscn")
	b = scene.instantiate()
	var target := OS.get_cmdline_user_args().has("--target")
	if target:
		b.args["scenario"] = "s2"
	else:
		b.args = {"fleet": "ascendant,harrow,warden", "fac": "hegemony", "map": "open"}
	b.args["seed"] = int(_arg("seed", "2501"))
	b.softlock_s = 3600.0   # a software renderer warms its shaders for minutes; the watchdog is for the game, not this probe
	root.add_child(b)
	var cl := CanvasLayer.new(); cl.layer = 120; root.add_child(cl)
	label = Label.new(); label.position = Vector2(40, 14)
	label.add_theme_font_size_override("font_size", 26)
	label.add_theme_color_override("font_color", Color(1, 0.85, 0.5))
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	cl.add_child(label)
	while b.api == null or b.V.is_empty():
		await process_frame
	await create_timer(2.5).timeout
	await _idle()
	b.tips_off = true
	if target:
		await _target_strip()
	else:
		await _move_strip()
	await create_timer(1.0).timeout
	print("[two-hex-2501] ", "PASS" if failed == "" else "FAILED: " + failed)
	quit(0 if failed == "" else 1)
