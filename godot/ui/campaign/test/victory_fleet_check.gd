extends SceneTree
## VC-A, issue 4782. Settle stub battles through finishBattle and rewardFlow, then inspect the live dialog.

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Records := preload("res://rules/combat_records.gd")
const Fleet := preload("res://ui/campaign/victory_fleet.gd")
const Report := preload("res://ui/campaign/after_action_report.gd")
const Keel := preload("res://ui/battle/icons/keel_icons.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Caches := preload("res://render/static_caches.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(1280, 1024)]
const LONG_NAME := "WWWWWWWWWWWWWWWWWWWWWWWW"

var C: Campaign
var ui: UI
var failures := 0
var checks := 0
var xp_before := {}


func _init() -> void:
	Guard.arm(self, "victory_fleet_check", 150.0)
	_run.call_deferred()


func check(ok: bool, why: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		if failures <= 20: printerr("FAIL: " + why)


func _frames() -> void:
	for i in 6: await process_frame


func _bind() -> void:
	if is_instance_valid(ui):
		root.remove_child(ui)
		ui.queue_free()
	C = Campaign.new()
	check(C.load_tables() == "", "campaign tables load")
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	ui = UI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = preload("res://ui/campaign/map_intel.gd").new(C)


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = SIZES[1]
	_bind()
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--shots":
		if DisplayServer.get_name() == "headless":
			check(false, "VC-A pictures require a window")
		else:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_set_size(SIZES[1])
			ui.use_3d_map = true
			await _fight(3, "battle", 3, {"shot": args[1].path_join("VC-A_win")})
			await _fight(3, "boss", 4, {"shot": args[1].path_join("VC-A_flagship")})
	else:
		await _checks()
	Scale.set_player(1.0)
	ui.queue_free()
	await _frames()
	Caches.clear_all()
	print("victory_fleet_check: %d checks, %d failed" % [checks, failures])
	quit(1 if failures else 0)


func _checks() -> void:
	await _fight(1, "battle", 3)
	await _fight(3, "battle", 4, {"repair": true})
	await _resume()
	await _fight(6, "elite", 4)
	await _fight(10, "boss", 4)
	await _sizes()
	await _fight(3, "battle", 1, {"fac": "chorus"})
	await _fight(3, "battle", 0, {"fac": "eclipse", "unhurt": true})
	await _fight(3, "battle", 2, {"loss": true})
	await _fight(3, "boss", 3, {"finale": true})
	await _fight(3, "battle", 0, {"defeat": true})
	await _fight(3, "battle", 1, {"legacy": true})


func _capture(path: String) -> void:
	await create_timer(0.6).timeout
	await RenderingServer.frame_post_draw
	check(not Picture.capture_is_direction_check(), "VC-A needs the game renderer and built ships")
	if failures: return
	var image := root.get_texture().get_image()
	var crop := image.get_region(Rect2i(_find("CampaignDialog").get_global_rect()))
	check(Picture.save_png(crop, path + "_1to1.png", Picture.capture_stage()) == OK, "VC-A full-size crop")
	image.resize(1280, 720, Image.INTERPOLATE_LANCZOS)
	check(Picture.save_png(image, path + ".png", Picture.capture_stage()) == OK, "VC-A 720 picture")


func _state() -> Array:
	return [JSON.stringify(C.RUN), JSON.stringify(C.META), C.save_text()]


func _find(id: String) -> Control:
	return ui.modal_box.find_child(id, true, false) as Control


func _labels(host: Node) -> Array:
	return host.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text)


func _prepare(n: int, fac: String) -> void:
	C.RUN = null
	C.SAVED_RUN = null
	C.META = C.migrateMeta(C.defaultMeta())
	C.seed_rng(4782)
	var admiral: String = C.ADMIRALS.keys().filter(func(a): return C.ADMIRALS[a].get("fac", "sunward") == fac)[0]
	C.META.admirals[admiral] = true
	C.newRun(admiral, fac)
	C.RUN.fleet.clear()
	xp_before.clear()
	for i in n:
		var tpl: String = ["penitent", "harrow", "warden"][i % 3] if fac == "sunward" else C.cheapHull(fac)
		if i == 3: tpl = "cathedral"
		var ship := C.newShip(tpl)
		C.RUN.fleet.append(ship)
		if i == 9: ship.name = LONG_NAME
		if fac == "eclipse": ship.regrown = true
		C.addXp(ship, [0, C.RANK_XP[1] - 1, C.RANK_XP.back()][i % 3])
		xp_before[ship.uid] = ship.cap.xp
	C.RUN.flagUid = C.RUN.fleet[0].uid
	C.RUN.cpCap = C.fleetCP() + 5
	C.RUN.relics.append("logbook")
	check(C.runFx().xpPct > 0, "XP bonus is on")
	C.mapScreen()


func _fight(n: int, kind: String, kills: int, opt := {}) -> void:
	var fac: String = opt.get("fac", "sunward")
	_prepare(n, fac)
	var label := "%s %s, %d ships, %d kills %s" % [fac, kind, n, kills, opt]
	if opt.has("finale"): C.RUN.sector = 3
	var stop: Dictionary = C.RUN.map.cols.back()[0] if kind == "boss" else C.RUN.map.cols[0][0]
	stop.rw = {"k": "repair" if opt.has("repair") else "cred"}
	C.RUN.pos = stop.id
	C.RUN.curNode = stop.id
	C.stub_start({"kind": kind, "node": stop.id, "seed": 7, "campaign": true, "fac": "meridian", "obj": "rout", "budgetMult": 1.2})
	var units: Array = C.B.units
	if not opt.has("legacy"): C.B.combat_events = []
	for i in units.size():
		var u: Dictionary = units[i]
		if i >= n:
			u.dead = i - n < kills
			if u.dead: u.hp = 0
			continue
		if not opt.has("unhurt"):
			u.hp = 1 if i == 0 else roundi(u.maxHp * 0.55)
			if i == 3: u.hp = roundi(u.maxHp * 0.35) - C.jsround(u.maxHp * C.PKG3A_PATCH)
			if opt.has("loss") and i == n - 1:
				u.dead = true
				u.hp = 0
			if i == 1 and fac == "sunward":
				u.sec = {"eng": {"max": 21, "hp": 0, "broken": true}, "mid": {"max": 38, "hp": 38}, "prow": {"max": 26, "hp": 9}}
			if C.B.has("combat_events"):
				Records.hit(C.B, Records.source(units[n], {}), u, 17, u.maxHp - u.hp)
	if opt.has("defeat"): C.B.treeStats = {"vex:A:0:0": 2}
	var before := C.runRenown()
	C.seed_rng(7)   # The first lost ship's captain escapes.
	C.finishBattle("loss" if opt.has("defeat") else "win")
	var state := _state()
	await _frames()
	check(_state() == state, label + ": opening preserves the run, profile and save")
	if opt.has("defeat") or opt.has("legacy"):
		check(C.modal_d.kind == ("defeat_report" if opt.has("defeat") else "victory"), label + ": expected card opens")
		check(_find("VictoryFleet") == null, label + ": no tiles")
		check((_find("SpotlightReport") != null) == opt.has("defeat"), label + ": only defeat has a report")
		if opt.has("defeat"): check(_find("BuildStrip") != null and _labels(_find("BuildStrip")) == ["YOUR BUILD", ui._tree_name("vex:A:0:0"), "x2"], label + ": the lineage count stays on Defeat")
		return
	check(C.modal_d.kind == "victory" and C.modal_d.data.summary.kills == kills, label + ": real win")
	_renown(C.runRenown() - before, label)
	if _find("VictoryFleet") == null:
		check(false, label + ": missing fleet")
		return
	_tiles(n, label, not opt.has("unhurt") and not opt.has("finale"))
	if opt.has("shot"): await _capture(opt.shot)
	var words := _labels(ui.modal_box)
	if opt.has("finale"):
		var choices := ui.modal_box.find_children("*", "Control", true, false).filter(func(c): return c.get_meta("press_act", "") == "rewardNext")
		check(choices.size() == 1 and choices[0].get_global_rect().end.y <= _find("VictoryFleet").global_position.y, "finale choice comes first")
	else:
		var patch := words.filter(func(s): return s.begins_with("Field patch:"))
		check(patch.size() == int(not opt.has("unhurt")), label + ": zero patch has no line")
		check(C.modal_d.data.summary.xp[0].xp < C.RUN.fleet[0].cap.xp - xp_before[C.RUN.fleet[0].uid], label + ": the XP bonus matters")
		if fac == "chorus":
			check(_labels(_find("VictoryPay")).has("biomass") and patch[0].contains(" carapace "), "Chorus pay and patch")
		if fac == "eclipse":
			check(C.RUN.fleet[0].has("corePaid") and not C.RUN.fleet[0].has("regrown"), "regrown ship settled")
		if opt.has("loss"):
			var loss: Dictionary = C.modal_d.data.summary.lost[0]
			check(loss.escaped and words.has(ui._escape_line(fac) % loss.cap.full_name), "escaped captain keeps the fate line")
	var tile: Control = _find("VictoryFleet").get_child(0).get_child(0)
	var hover := InputEventMouseMotion.new()
	hover.position = tile.get_global_rect().get_center()
	root.push_input(hover, true)
	var fold := _find("BattleReportDetails")
	var link := fold.get_parent().get_child(fold.get_index() - 1) as Button
	link.pressed.emit()
	await _frames()
	check(fold.is_visible_in_tree() and _state() == state, label + ": hover and report are read only")
	link.pressed.emit()
	await _frames()


func _renown(delta: float, label: String) -> void:
	var pill := _find("VictoryRenown")
	check(pill != null and pill.get_meta("t3_e3_pill", false) and pill.find_child("PillIcon", true, false).texture == Keel.glyph("renown", true), label + ": Renown star")
	if pill == null: return
	check(_labels(pill) == ["+" + C.numstr(delta), "Renown"], label + ": exact Renown change %s" % delta)
	check(pill.tooltip_text == "This run has earned %s Renown so far. It is paid when the run ends." % C.numstr(C.runRenown()), "Renown hover gives the payment time")
	# Issue 4864: the pill names its own figure. Nothing else on the card may.
	var words := ui.modal_box.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree() and not pill.is_ancestor_of(l)).map(func(l): return l.text)
	for l in ui.modal_box.find_children("*", "RichTextLabel", true, false):
		if l.is_visible_in_tree(): words.append(l.get_parsed_text())
	if C.modal_d.data.get("finale", false):
		# The one finale choice offers a separate payoff. It names Renown without claiming a payment.
		var reward: Dictionary = C.VICTORY_REWARDS[C.VICTORY_REWARD_ID]
		var offer := [Fleet.T3.title_case(reward.n)]
		offer.append_array(Array(Fleet.Kit.text_blocks(reward.d, Fleet.Kit.text_cap("Modals", "consequence")[0])))
		for text in offer:
			check(words.has(text), "finale keeps the original offer")
			words.erase(text)
	for line in words:
		check(not line.to_lower().contains("renown"), "no total or payment claim on the card: " + line)


func _tiles(n: int, label: String, patched: bool) -> Array:
	var flow := _find("VictoryFleet").get_child(0) as HFlowContainer
	var rows := Report.fleet_rows(C.RUN.last_battle_report.ship_rollups)
	check(rows.size() == n and flow.get_child_count() == n, label + ": every report ship has one tile")
	var seen := []
	var best: Dictionary = Report.mvp(Report.with_fleet_facts(rows, C))
	for i in mini(rows.size(), flow.get_child_count()):
		var row: Dictionary = rows[i]
		var tile: Control = flow.get_child(i)
		var tag := "%s tile %d" % [label, i + 1]
		var words := _labels(tile)
		# Issue 4864: the best ship wears the crown and MVP before its name.
		check(words.has("MVP") == (row.ship_uid == best.ship_uid), tag + ": the MVP mark")
		words.erase("MVP")
		var outline: Fleet.Outline = tile.get_child(1).get_child(0)
		check(tile.get_meta("ship_uid", "") == row.ship_uid and words[0] == row.ship_name.to_upper(), tag + ": report order and identity")
		if C.RUN.fac == "sunward" and n == 3:
			check(outline.size.x == ui.px(170 * [1.0, 0.86, 0.72][i]), tag + ": class size follows command points")
		check(tile.size.x == ui.px(188 if n <= 3 else 140), tag + ": tile width")
		check(tile.tooltip_text.contains("took %s damage, shields included." % Report.figure(row.damage_taken)), tag + ": shield damage on hover")
		_prow(outline, tag)
		if row.lost:
			var icon := tile.find_child("PillIcon", true, false) as TextureRect
			check(icon != null and icon.texture == Keel.glyph("lost", true) and outline.modulate.a < 1 and words.has("Lost"), tag + ": dim loss with mark")
			continue
		var ship: Dictionary = C._ship(row.ship_uid)
		var hp := int(ship.hp)
		var full := int(C.derive(ship).maxHp)
		var patch := maxf(0, hp - row.hull_remaining) if patched else 0.0
		var bar: Fleet.HullBar = tile.get_child(2)
		var pieces := bar.pieces()
		var want := [str(hp)]
		if hp < full: want.append("-%d" % (full - hp))
		# Issue 4864: a captain with no room for XP shows the rank and what the ship did.
		var capped: bool = ship.cap.xp >= C.RANK_XP.back()
		if capped: want.append_array(["RANK IV", "MAX" if row.kills < 1 else "%d KILL%s" % [row.kills, "" if row.kills == 1 else "S"]])
		elif row.captain_xp > 0: want.append("+%d XP" % row.captain_xp)
		check(words.slice(1) == want, tag + ": current hull, missing hull and bonus XP")
		check(bar.spec.hp == hp and bar.spec.full == full and bar.spec.patch == patch, tag + ": post-patch hull and patch")
		check((bar.spec.tone == &"danger") == (hp <= full * 0.35), tag + ": danger threshold")
		var green := pieces.filter(func(p): return p.col == GS.VERD)
		check(green.size() == int(patch > 0), tag + ": patch ink")
		if not green.is_empty():
			check(is_equal_approx(green[0].uv[1].x - green[0].uv[0].x, patch / full), tag + ": green width")
		if hp < full:
			var part := "carapace" if C.RUN.fac == "chorus" else "hull"
			check(tile.tooltip_text.contains("needs %d %s to be full." % [full - hp, part]), tag + ": current repair need")
			check(outline.pieces().any(func(p): return p.kind == "gone_ink"), tag + ": striped")
			if ship.has("yard_sections"):
				var cuts := outline.cuts
				var shared := Fleet.Sections.share(PackedFloat64Array([21, 0, 17]), full - hp)
				check(cuts.size() == 2 and is_equal_approx(cuts[1].y, 1) and cuts[0].y < cuts[1].x, tag + ": hit engines and prow, clear mid")
				for j in cuts.size():
					check(roundi((cuts[j].y - cuts[j].x) * full) == shared[2 * j], tag + ": missing share for each section")
			else:
				check(outline.cuts.is_empty() and is_equal_approx(outline.spec.gone, float(full - hp) / full), tag + ": one missing share from bow")
		var xp: Fleet.Experience = tile.get_child(4)
		var pips := xp.track.get_children().map(func(p): return p.color)
		var chevrons := xp.stack.get_children().map(func(m): return m.self_modulate)
		_progress(pips, chevrons, ship, row, tag)
		seen.append([row.ship_uid, words, outline.spec, outline.cuts, pips, chevrons])
	return seen


func _prow(outline: Fleet.Outline, tag: String) -> void:
	var body := outline.pieces().filter(func(p): return p.kind == "hollow")
	check(body.size() == 1 and body[0].tex != null, tag + ": real silhouette")
	if body.is_empty(): return
	var pts: PackedVector2Array = body[0].points
	var uv: PackedVector2Array = body[0].uv
	var transform := outline.get_global_transform()
	check(((transform * pts[1]).x - (transform * pts[0]).x) * (uv[1].x - uv[0].x) > 0, tag + ": prow faces right")


func _progress(pips: Array, chevrons: Array, ship: Dictionary, row: Dictionary, tag: String) -> void:
	var start: int = xp_before[ship.uid]
	var end: int = ship.cap.xp
	var rank := int(ship.cap.rank)
	check(row.captain_xp == end - start, tag + ": captain XP")
	if rank == C.RANK_XP.size() - 1:
		check(pips.is_empty() and chevrons.is_empty(), tag + ": the top rank draws no bar and no chevrons")
		return
	check(chevrons.size() == rank + 1, tag + ": captain rank")
	check((chevrons.back() == GS.VERD) == (start < C.RANK_XP[rank]), tag + ": new chevron on promotion")
	check(pips.size() == 10, tag + ": ten pips")
	for i in 10:
		var threshold := lerpf(C.RANK_XP[rank], C.RANK_XP[rank + 1], (i + 1) / 10.0)
		check((pips[i] == GS.TEXT) == (start >= threshold) and (pips[i] == GS.VERD) == (start < threshold and threshold <= end), tag + ": XP pip %d" % i)


func _resume() -> void:
	var seen := _tiles(3, "before save", true)
	C.RUN.fleet.append(C.newShip("warden"))
	C.RUN.fleet[0].cap.full_name = "Ada North"
	C.saveRun()
	var saved := C.save_text()
	_bind()
	C.load_save_text(saved)
	C.act("continueRun")
	var state := _state()
	await _frames()
	check(_find("VictoryFleet") != null and C.RUN.fleet.size() == 4, "cold Continue with an extra ship")
	if _find("VictoryFleet") == null: return
	check(_tiles(3, "resume", false) == seen, "same report tiles on resume, no tile for new ship")
	check(_find("VictoryFleet").get_child(0).get_child(0).tooltip_text.contains("Ada North"), "renamed captain on same hull")
	check(not _labels(ui.modal_box).any(func(s): return s.begins_with("Field patch:")), "no patch line on resume")
	check(_state() == state, "opening the resumed card writes nothing")


func _sizes() -> void:
	var state := _state()
	for window: Vector2i in SIZES:
		for scale_k: float in [1.0, 1.15, 1.3]:
			root.size = window
			Scale.set_player(scale_k)
			ui._dirty = true
			await _frames()
			var tag := "%s at %.2f" % [window, scale_k]
			var well := _find("VictoryFleet")
			var flow := well.get_child(0) as HFlowContainer
			check(flow.get_child_count() == 10 and flow.get_line_count() == 2, tag + ": ten ships in two rows")
			if flow.get_child_count() != 10: continue
			check(_labels(flow.get_child(9)).has(LONG_NAME), tag + ": 24-letter name on ship ten")
			ui._modal_scroll.ensure_control_visible(well)
			await _frames()
			var bounds := well.get_global_rect().intersection(ui._modal_scroll.get_global_rect()).intersection(root.get_visible_rect()).grow(1)
			for i in 10:
				var tile: Control = flow.get_child(i)
				var rect := tile.get_global_rect()
				check(tile.is_visible_in_tree() and bounds.encloses(rect), "%s: whole tile %d inside the well and viewport" % [tag, i + 1])
				check(tile.position.y == flow.get_child(0 if i < 5 else 5).position.y, tag + ": five per row")
				var xp: Fleet.Experience = tile.get_child(4)
				var room: int = 0 if i % 3 == 2 else 10   # every third captain is at the top rank
				check(xp.track.get_child_count() == room and xp.track.get_children().all(func(p): return p.size.x >= ui.px(3)), tag + ": all pips have space")
				for l: Label in tile.find_children("*", "Label", true, false):
					check(l.is_visible_in_tree() and rect.grow(1).encloses(l.get_global_rect()) and not l.clip_text and l.get_visible_line_count() == l.get_line_count()
						and l.get_theme_font_size("font_size") >= ui.px(17) and l.size.y + 1 >= l.get_combined_minimum_size().y, tag + ": whole text " + l.text)
			check(_state() == state, tag + ": resize is read only")
	root.size = SIZES[1]
	Scale.set_player(1.0)
