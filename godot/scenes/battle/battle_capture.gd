# Issue 4093 (Tech Debt Wave 3A): the battle scene's test-run harness, moved out of battle.gd. The bot (both sides on AI,
# for test runs and --bot) and the screenshot jobs (--shots, --breach-shots, --move-frames, --planet-shot, --sheet-check,
# --tree-shots) plus the end-of-job report. battle.gd loads this file only when one of them runs (battle.gd _capture), so
# a battle a person plays never loads it.
# Every function is static and takes the battle node b. The state these jobs keep (bot_tried, shot_n, fire_shots,
# _taking_shots, hold, move_frames, shots_dir) stays on battle.gd, so the battle stage's reset_encounter puts it back. The
# overridable entry points stay on battle.gd too (_bot_step, _snap, _quit_report): checks subclass the battle and call
# super, so the jobs here call b._snap and b._quit_report, never these functions directly.
extends RefCounted

const PG := preload("res://render/placeholder_guard.gd")
const PROV := preload("res://tools/picture_provenance.gd")
const ShipView := preload("res://render/ship_view.gd")
const CamRig := preload("res://render/camera_rig.gd")


# ---------------------------------------------------------------- the bot (both sides on AI, for test runs)

# A simple player for test runs through the same commands a person uses: each ship takes the move that brings the most
# guns onto the weakest enemy in reach, fires everything that bears, braces when nothing can, and ends its activation.
static func bot_step(b) -> void:
	var rules = b.api
	var u_id := ""
	for u in b.V["units"]:
		if u["active"]:
			u_id = u["id"]
	if u_id == "":
		for u in b.V["units"]:
			if b._usable(u) and not u["squadron"] and b.bot_tried.get(u["id"], -1) != b.V.get("round"):
				u_id = u["id"]
				break
	if u_id == "":
		if b._classic():
			bot_command(b, rules.end_turn)
		else:
			bot_command(b, rules.end_activation)
		return
	b.sel = u_id
	# the game's own player-side AI (sim3d.js botUnit, G1 ai_activate) when the rules have it
	if rules.has_method("ai_activate"):
		var aid := u_id
		b.bot_tried[aid] = b.V.get("round")
		bot_command(b, func() -> void:
			var r0 = rules.R.B["round"]
			rules.ai_activate(aid)
			# a ship the AI leaves idle (nothing in reach, nothing to launch) never starts its activation: pass it, as the
			# player's Pass does, or the bot would pick it forever (a Corsair carrier fleet softlocked the battle at round 1).
			# Only in the same round: if the AI's action ended the round, the rules reset every activation flag and gave the
			# turn back to the player, so a pass now would spend this ship's first move of the new round (issue 1499)
			if rules.R.B["round"] == r0 and rules.phase == "player":
				var unit = rules.unit(aid)
				if unit != null and not b._jt(unit.get("activated")):
					rules.end_activation(aid))
		return
	# (rules without ai_activate: just end the activation)
	bot_command(b, rules.end_activation)


static func bot_command(b, action: Callable) -> void:
	if not b._api_join() or b.busy or b.ended or b.api.phase != "player":
		return
	b._click_q = {}
	var rules = b.api
	var batch = await b._think_batch(func() -> Dictionary:
		action.call()
		return {"events": rules.take_events(), "view": rules.view()})
	if batch != null:
		b._play_command_batch(batch)


# ---------------------------------------------------------------- screenshot job (--shots <folder>)

static func snap(b, name: String) -> void:
	if b.shots_dir != "" and PG.stop_if_any():
		return
	if DisplayServer.get_name() == "headless":
		if b.move_frames == "":
			print("[shots] (headless, not saved) ", name)
		else:
			b.shot_n += 1
		await b.get_tree().process_frame
		return
	await RenderingServer.frame_post_draw
	var img: Image = b.get_viewport().get_texture().get_image()
	if b.move_frames != "":
		# move captures: small JPGs per frame in a folder per ship
		DirAccess.make_dir_recursive_absolute(b.move_frames)
		b.shot_n += 1
		PROV.save_jpg(img, str(b.move_frames).path_join("%04d.jpg" % b.shot_n), 0.85, PROV.capture_stage())
		return
	DirAccess.make_dir_recursive_absolute(b.shots_dir)
	b.shot_n += 1
	var p := str(b.shots_dir).path_join("%02d_%s.png" % [b.shot_n, name])
	# Issue 3370 run 4 (Neon r3): UI stills put the provenance strip in a footer under the frame, so it never
	# covers the bottom deck (ship card shield bar, MOVE strip) the look has to read.
	PROV.save_png(img, p, PROV.capture_stage(), b.args.has("ui-shots"))
	print("[shots] ", p)


static func hover_unit(b, id: String) -> void:
	var p: Vector2 = b.cam.unproject_position(b._pos(id))
	b.get_viewport().warp_mouse(p)
	b._on_hover(p)


static func shots(b) -> void:
	# fixed moments for the screenshot-verdict skill: the opening board, a selected ship with its move range, the move
	# preview, the attack tip on an enemy, the threat map, top-down, mid-battle fire, and the end card
	b._taking_shots = true
	while b.busy or b.warming or b.api == null:
		await b.get_tree().process_frame
	await b.get_tree().create_timer(2.5).timeout
	await b._snap("start")
	var mine := ""
	var foe := ""
	for u in b.V["units"]:
		if u["side"] == "player" and mine == "":
			mine = u["id"]
		if u["side"] == "enemy" and foe == "":
			foe = u["id"]
	b.select(mine)
	b.cam.focus(b._pos(mine), 170.0)
	await b.get_tree().create_timer(1.2).timeout
	var far = null
	for k in b.reach_map:
		var st = b.reach_map[k]
		if far == null or float(st.cost) > float(far.cost):
			far = st
	if far != null:
		var p: Vector2 = b.cam.unproject_position(b.board.hex_world(far.q, far.r))
		b.get_viewport().warp_mouse(p)
		b._on_hover(p)
	await b.get_tree().create_timer(0.4).timeout
	await b._snap("move_preview")
	hover_unit(b, foe)
	await b.get_tree().create_timer(0.4).timeout
	await b._snap("attack_tip")
	b.threat_on = true
	b._refresh_ui()
	b.cam.toggle_top()
	await b.get_tree().create_timer(1.5).timeout
	await b._snap("threat_topdown")
	b.threat_on = false
	b.cam.toggle_top()
	b.cam.reset_view()
	if b.args.has("quick"):
		b._quit_report()
		return
	b.hud.show_tip("", Vector2.ZERO)
	b._refresh_ui()
	await b.get_tree().create_timer(1.0).timeout
	b.bot = true
	# _end_flow sets ended before the final banner. Wait for the settled result and end card before the last still.
	while b.result.is_empty():
		await b.get_tree().process_frame
	await b.get_tree().create_timer(2.0).timeout
	await b._snap("end")
	b._quit_report()


# --breach-shots <dir>: close-ups of real hull damage in play. Both sides on AI; whenever a ship (an A4 kit ship first)
# reaches a holed section (stage 3 or 4 by the fx thresholds), the battle holds, the camera closes in from both sides and
# above, then play goes on; up to three ships. After the battle, survivors are shown forced to stages 3 and 4 (file
# names say "forced"). Also prints the A4 ship check: skins, heavy skins, hard points per ship on the board.
static func breach_shots(b) -> void:
	while b.busy or b.warming or b.api == null:
		await b.get_tree().process_frame
	await b.get_tree().create_timer(2.0).timeout
	for id in b.views:
		var sv = b.views[id]
		var c := {"skin": 0, "heavy": 0, "hp": 0}
		for n in (sv as Node).find_children("*", "", true, false):
			var nm := str(n.name)
			if nm.begins_with("skin_"):
				c["heavy" if nm.ends_with("_heavy") else "skin"] += 1
			elif nm.begins_with("hp_"):
				c["hp"] += 1
		print("[breach] ship %s %s a4=%s L=%.1f skins=%d heavy=%d hardpoints=%d" % [id, str(b.VU.get(id, {}).get("cls", "?")), str(sv.a4), float(sv.L), c["skin"], c["heavy"], c["hp"]])
	await b._snap("board_start")
	b.user_speed = 0.45  # the game's Fast speed: the job fits its time and the pictures are the same
	b.bot = true
	var done := {}
	while not b.ended and done.size() < 3:
		await b.get_tree().process_frame
		if b.hold:
			continue
		var pick := ""
		for u in b.V.get("units", []):
			if u["dead"] or u["squadron"] or done.has(u["id"]) or not b.views.has(u["id"]):
				continue
			if sec_stage(u) >= 3 and (pick == "" or (b.views[u["id"]].a4 and not b.views[pick].a4)):
				pick = u["id"]
		if pick != "":
			b.hold = true
			done[pick] = true
			await b.get_tree().create_timer(2.5).timeout  # the shots in flight land and the hole opens
			if b.VU.has(pick) and not b.VU[pick]["dead"]:
				await closeups(b, pick, "inplay")
			b.hold = false
	while not b.ended:
		await b.get_tree().process_frame
	await b.get_tree().create_timer(2.0).timeout
	var forced := 0
	for u in b.V.get("units", []):
		if forced >= 2 or u["dead"] or u["squadron"] or done.has(u["id"]) or not b.views.has(u["id"]) or not b.views[u["id"]].a4:
			continue
		forced += 1
		for st in [[0.3, "forced3"], [0.1, "forced4"]]:
			var su: Dictionary = u.duplicate(true)
			if su.get("sec") is Dictionary:
				for k in su["sec"]:
					su["sec"][k]["hp"] = float(su["sec"][k].get("max", 1.0)) * float(st[0])
			su["hp"] = float(su["maxHp"]) * float(st[0])
			if b.gfx != null and b.gfx.has_method("sync_ship"):
				b.gfx.sync_ship(str(u["id"]), su)
			await b.get_tree().create_timer(3.5).timeout  # the hull rebuild runs on a worker (section 14)
			await closeups(b, u["id"], st[1])
	print("[breach] in play: %d ships, forced: %d ships" % [done.size(), forced])
	b._quit_report()


# --move-frames <dir> [--movement cinematic|brisk]: the player's biggest and smallest ship each make a long burn with a
# turn, from a fixed camera; a JPG per rendered frame (run with --fixed-fps 30 for even timing), through the settle
static func move_frames(b) -> void:
	while b.busy or b.warming or b.api == null:
		await b.get_tree().process_frame
	await b.get_tree().create_timer(1.5).timeout
	var mine: Array = []
	for u in b.V["units"]:
		if u["side"] == "player" and not u["dead"] and not u["squadron"]:
			mine.append(u)
	mine.sort_custom(func(x, y): return float(x["size"]) > float(y["size"]))
	var picks: Array = []
	if b.args.has("cls"):
		# --cls Dreadnought,Cruiser: the first of your ships of each class, in that order
		for c in str(b.args["cls"]).split(","):
			for u2 in mine:
				if str(u2["cls"]) == c and not (u2["id"] in picks):
					picks.append(u2["id"])
					break
	elif not mine.is_empty():
		picks.append(mine[0]["id"])
		if mine.size() > 1:
			picks.append(mine[-1]["id"])
	b.follow = false  # the camera stays on the burn
	b.tips_off = true
	b.hud.hide_tipcard()
	b.hud.visible = false  # the panels and the battle log covered ships at the frame's edges (R55 A/B)
	print("[moves] movement %s, ships %s" % [b.movement, str(picks)])
	for id in picks:
		while not b._can_act():
			await b.get_tree().process_frame
		var states: Array = b.api.reach(id)
		var u: Dictionary = b.VU[id]
		var best = null
		var bsc := -1e9
		var want := str(b.args.get("maneuver", ""))
		for st in states:
			var turn := absf(angle_difference(ShipView.yaw_of(u["facing"]), ShipView.yaw_of(st.f)))
			var sc := float(st.cost) * 1.0 + (3.0 if turn > 1.0 else (1.5 if turn > 0.5 else 0.0))
			if want != "":
				sc = maneuver_score(b, st.path, want)
			if sc > bsc:
				bsc = sc
				best = st
		if want != "" and bsc <= -1e8:
			print("[moves] %s: no %s move in reach" % [str(id), want])
			best = null
		elif best != null:
			print("[moves] %s (%s) path: %d steps, score %.1f" % [str(id), str(u["cls"]), (best.path as Array).size(), bsc])
		if best == null:
			continue
		# frame the whole burn: every hex on the path plus the hull's length, with a wide margin (R55: wider framing)
		var a: Vector3 = b.views[id].position
		var lo := Vector2(a.x, a.z)
		var hi := lo
		for st in best.path:
			var pp: Vector3 = b.board.hex_world(st["q"], st["r"])
			lo = Vector2(minf(lo.x, pp.x), minf(lo.y, pp.z))
			hi = Vector2(maxf(hi.x, pp.x), maxf(hi.y, pp.z))
		var hl := float(b.views[id].L)
		var ext := (hi - lo) + Vector2(hl, hl) * 1.2
		b.cam.a = -PI / 2.0
		b.cam.b = 0.85
		# about 1.47 r of board shows across a 16:9 frame and 1.26 r deep at this pitch; keep the burn in the middle 60%
		b.cam.r = clampf(maxf(ext.x / 1.47, ext.y / 1.26) / 0.6, 50.0, 320.0)
		var mid2 := (lo + hi) * 0.5
		b.cam.t = Vector3(mid2.x, 0, mid2.y)
		b.cam.snap()
		await b.get_tree().create_timer(0.4).timeout
		var end_pos: Vector3 = b.board.hex_world(best.q, best.r)
		var vs: Vector2 = b.get_viewport().get_visible_rect().size
		print("[moves] %s frame r %.0f, start on screen %s, end %s (of %s)" % [str(id), b.cam.r, str(b.cam.unproject_position(a).round()), str(b.cam.unproject_position(end_pos).round()), str(vs)])
		b.move_frames = str(b.shots_dir).path_join(str(id))
		var n0: int = b.shot_n
		var sid: String = id
		var st0 = best
		b._cmd(func(): return b.api.move(sid, st0))
		while b.busy or b.views[id].burning():
			await b.get_tree().process_frame
		for k in 42:  # the settle, 1.4 s at 30 frames a second
			await b._snap("f")
		b.move_frames = ""
		print("[moves] %s done: %d frames, at rest on screen %s, camera target %s r %.0f" % [str(id), b.shot_n - n0, str(b.cam.unproject_position(b.views[id].position).round()), str(b.cam.t.round()), b.cam.r])
		if b._can_act():
			if b._classic():
				b._cmd(func(): b.api.end_turn(); return true)
			else:
				b._cmd(func(): b.api.end_activation(); return true)
		while b.busy:
			await b.get_tree().process_frame
	b._quit_report()


# --planet-shot <png> (with --map planet): the board planet framed from the battle camera's height, then quit
static func planet_shot(b) -> void:
	while b.busy or b.warming or b.api == null:
		await b.get_tree().process_frame
	b.hud.visible = false
	if b.board.planet_node == null:
		print("[planet] no planet on this board")
		b._quit_report()
		return
	var p: Vector3 = b.board.planet_node.position
	var rad: float = (b.board.planet_node.mesh as SphereMesh).radius
	b.cam.t = Vector3(p.x, 0, p.z)
	b.cam.r = rad * 3.2
	b.cam.b = 1.15
	b.cam.snap()
	await b.get_tree().create_timer(1.0).timeout
	await RenderingServer.frame_post_draw
	if PG.stop_if_any():
		return
	PROV.save_png(b.get_viewport().get_texture().get_image(), str(b.args["planet-shot"]), PROV.capture_stage())
	print("[planet] shot saved ", b.args["planet-shot"])
	b._quit_report()


# --sheet-check: build the ship sheet for every ship on the board (yours selected, theirs inspected), print a summary
static func sheet_check(b) -> void:
	while b.busy or b.warming or b.api == null:
		await b.get_tree().process_frame
	var n := 0
	var lines := 0
	for u in b.V["units"]:
		if u["dead"]:
			continue
		b.sel = u["id"] if u["side"] == "player" else ""
		b.inspect = "" if u["side"] == "player" else u["id"]
		var info: Dictionary = b._panel_info()
		n += 1
		lines += (info.get("extra", []) as Array).size() + (1 if info.has("note") else 0) + (1 if info.has("captain") else 0)
		b.hud.set_panel(info)
	b.sel = ""
	b.inspect = ""
	print("[sheet] %d ships, %d extra parts" % [n, lines])
	b._quit_report()


# --tree-shots <dir> --tree-shot role|may|callout (issue 529 pictures, with --scenario): "role" the Chorus role prompt at
# battle start and then a ship's role order; "may" Vex's Debt Comes Due yes or no prompt after the Command (C, C);
# "callout" the bot plays until a Roles callout floats over a ship, then the log and the ship's lineage count.
static func tree_shots(b, kind: String) -> void:
	while b.busy or b.warming or b.api == null:
		await b.get_tree().process_frame
	await b.get_tree().create_timer(2.0).timeout
	b._end_opening()
	await b.get_tree().create_timer(1.6).timeout
	b._refresh_ui()
	await b.get_tree().create_timer(0.8).timeout
	if kind == "role":
		for i in 120:
			if b.hud.ask_panel != null: break
			await b.get_tree().process_frame
		await b._snap("tree_role_prompt")
		while b.hud.ask_panel != null and is_instance_valid(b.hud.ask_panel):
			var a: Dictionary = b.V.get("ask") if b.V.get("ask") is Dictionary else {}
			b._on_action("ask", "strike" if str(a.get("id", "")) != b._first_player() else "screen")
			await b.get_tree().create_timer(0.6).timeout
		b.select(b._first_player())
		b.cam.focus(b._pos(b._first_player()), 170.0)
		await b.get_tree().create_timer(1.2).timeout
		await b._snap("tree_role_order")
	elif kind == "may":
		b.select(b._first_player())
		await b.get_tree().create_timer(0.6).timeout
		b._on_action("command", null)
		await b.get_tree().create_timer(0.3).timeout
		b._on_action("command", null)
		for i in 120:
			if b.hud.ask_panel != null: break
			await b.get_tree().process_frame
		await b.get_tree().create_timer(0.6).timeout
		await b._snap("tree_may_prompt")
	else:
		for i in 120:
			if b.hud.ask_panel != null: break
			await b.get_tree().process_frame
		while b.hud.ask_panel != null and is_instance_valid(b.hud.ask_panel):
			b._on_action("ask", "strike")
			for i in 30:
				var shown := false
				for f in b.floats:
					var l: Label = f["lbl"]
					if is_instance_valid(l) and l.text.begins_with("Roles Assigned") and f["t"] > 0.3:
						shown = true
				if shown: break
				await b.get_tree().process_frame
			if b.hud.ask_panel == null or not is_instance_valid(b.hud.ask_panel):
				break
		await b._snap("tree_role_callout")   # the callout over the ship and the log line (bottom left)
		await b.get_tree().create_timer(1.5).timeout
		b.select(b._first_player())
		await b.get_tree().create_timer(1.0).timeout
		b.hud._show_dtip()   # the "more on hover" layer: the Admiral lineage block counts each skill this battle
		await b.get_tree().create_timer(0.5).timeout
		await b._snap("tree_role_count")
	b._quit_report()


# --maneuver straight|turn|side|back|long (with --move-frames): how well a path shows one maneuver; -1e9 when it does not
#   straight: ahead only, the longer the better; turn: turns in place then ahead (rotate, then burn);
#   side: sidesteps only; back: backing off only
static func maneuver_score(b, path: Array, want: String) -> float:
	var n_rot := 0
	var n_slip := 0
	var n_rev := 0
	var n_fwd := 0
	var rot_after_move := false
	var mid_turn := false        # a turn with runs both before and after it
	for st in path:
		if b._jt(st.get("rot")):
			n_rot += 1
			if n_fwd + n_slip + n_rev > 0:
				rot_after_move = true
		elif rot_after_move:
			mid_turn = true
		elif b._jt(st.get("slip")):
			n_slip += 1
		elif b._jt(st.get("rev")):
			n_rev += 1
		else:
			n_fwd += 1
		if st.get("over") != null and float(st.get("over")) != 0.0:
			return -1e9
	match want:
		"straight":
			return float(n_fwd) if n_fwd > 0 and n_rot + n_slip + n_rev == 0 else -1e9
		"turn":
			return float(n_rot) * 2.0 + float(n_fwd) if n_rot > 0 and n_fwd > 0 and n_slip + n_rev == 0 and not rot_after_move else -1e9
		"side":
			return float(n_slip) if n_slip > 0 and n_rot + n_fwd + n_rev == 0 else -1e9
		"back":
			return float(n_rev) if n_rev > 0 and n_rot + n_fwd + n_slip == 0 else -1e9
		"long":
			# F2: the longest move with turns, a turn between two runs counting most (a straight run when the ship has
			# no turn to spare)
			if n_rev > 0 or n_fwd + n_slip == 0:
				return -1e9
			return float(n_fwd) + float(n_slip) * 0.8 + float(n_rot) * 1.5 + (6.0 if mid_turn else 0.0)
	return -1e9


static func sec_stage(u: Dictionary) -> int:
	# the fx ladder (fx/API.md section 2): the worst section's stage
	var best := 0
	var sec = u.get("sec")
	if sec is Dictionary:
		for k in sec:
			var sd = sec[k]
			if sd is Dictionary:
				var f := float(sd.get("hp", 1.0) if sd.get("hp") != null else 1.0) / maxf(float(sd.get("max", 1.0) if sd.get("max") != null else 1.0), 1.0)
				var st := 0 if f > 0.8 else (1 if f > 0.6 else (2 if f > 0.4 else (3 if f > 0.2 else 4)))
				if sd.get("broken") == true:
					st = 4
				best = maxi(best, st)
	return best


static func closeups(b, id: String, tag: String) -> void:
	var sv = b.views[id]
	var save := [b.cam.a, b.cam.b, b.cam.r, b.cam.t]
	var yaw: float = sv.rotation.y
	var rr := clampf(float(sv.L) * 1.5, b.cam.min_r, 140.0)
	var nm := "%s_%s_%s" % [tag, str(b.VU.get(id, {}).get("cls", "ship")).replace(" ", ""), id]
	var use_dof: bool = b._death_dof and not b.reduce_motion and rr < CamRig.DOF_CLOSE_LIMIT
	if use_dof:
		b.cam.set_close_dof(true, float(sv.L))
	for v in [[yaw + PI / 2.0, 0.35, "port"], [yaw - PI / 2.0, 0.35, "starboard"], [yaw + PI * 0.75, 0.9, "above"]]:
		b.cam.a = float(v[0]); b.cam.b = float(v[1]); b.cam.r = rr; b.cam.t = sv.visual_position()
		b.cam.snap()
		await b.get_tree().create_timer(0.5).timeout
		await b._snap(nm + "_" + str(v[2]))
	b.cam.a = save[0]; b.cam.b = save[1]; b.cam.r = save[2]; b.cam.t = save[3]
	if use_dof:
		b.cam.set_close_dof(false)
	b.cam.snap()


# ---------------------------------------------------------------- the end of a job: the battle's report, then quit

static func quit_report(b) -> void:
	print("[battle] report: ", JSON.stringify({"result": b.result.get("result", "unfinished"), "round": b.V.get("round"), "errors": b.errors, "secs": Time.get_ticks_msec() / 1000.0 - b.t_start,
		"pipeline_compiles_in_play": b._pipe_count() - b.pipe_base if b.pipe_base >= 0 else -1, "pace": b.pace_stats()}))
	b._quit()
