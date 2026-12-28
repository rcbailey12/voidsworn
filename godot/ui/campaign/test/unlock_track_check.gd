extends SceneTree
## Refs #4810. Exercise the Progression host, the last paid run and the debrief's entire purchase list. A win during the run
## has no track since issue 4864: its header pill keeps the Renown.

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Track := preload("res://ui/campaign/unlock_track.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Caches := preload("res://render/static_caches.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(1280, 1024)]
const MODES := ["Victory", "Progression   /   Active run", "Progression   /   No run", "Progression   /   All owned"]

var C := Campaign.new()
var ui := UI.new()
var checks := 0
var failures := 0


func _init() -> void:
	Guard.arm(self, "unlock_track_check", 120.0)
	_run.call_deferred()


func check(ok: bool, why: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		if failures <= 16: printerr("FAIL: " + why)


func _frames() -> void:
	for i in 7: await process_frame


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = SIZES[1]
	check(C.load_tables() == "", "campaign tables")
	C.fixed_clock = true
	C.teaching_tips = false
	C.persist_on = false
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = preload("res://ui/campaign/map_intel.gd").new(C)
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--shots":
		await _proof(args[1])
	else:
		_payouts()
		_nodes()
		_caps()
		_differential()
		await _omissions()
		for window in SIZES:
			for scale_k in [1.0, 1.3]:
				root.size = window
				Scale.set_player(scale_k)
				for mode in MODES.size(): await _layout(mode)
				if window == Vector2i(1280, 1024) and scale_k == 1.3:
					for mode in [0, 1]: await _layout(mode, "matriarch")
	Scale.set_player(1.0)
	ui.queue_free()
	await _frames()
	Caches.clear_all()
	print("unlock_track_check: %d checks, %d failed" % [checks, failures])
	quit(1 if failures else 0)


func _reset(playtest := false) -> void:
	C.RUN = null
	C.SAVED_RUN = null
	C.META = C.defaultMeta()
	C.META.opts.playtestAll = playtest
	C.seed_rng(4810)
	C.picked_admiral = "vex"


func _start(playtest := false, admiral := "vex") -> void:
	_reset(playtest)
	C.newRun(admiral, C.ADMIRALS[admiral].fac)
	C.mapScreen()


func _state() -> Array:
	return [JSON.stringify(C.RUN), JSON.stringify(C.META), C.rng.rng_s]


func _payouts() -> void:
	for threat in [0, 3]:
		for abandoned in [false, true]:
			_start()
			C.META.renown = 12
			C.META.mastery.vex = 17.25
			C.RUN.heat = [] if threat == 0 else ["h_flag", "h_hunted"]
			C.RUN.sector = 2
			C.RUN.stats.merge({"battles": 6, "elites": 2, "bosses": 1, "kills": 19}, true)
			var before := _state()
			var f := Track.facts(C)
			check(_state() == before, "facts are read only")
			check(f.banked == 12 and f.line.xp == 17.25, "banked amounts exclude pending")
			check(f.pending == (44 if threat == 0 else 57) and f.line.pending == 12, "Threat %d base earnings" % threat)
			C.endRun(false, abandoned)
			var paid: Dictionary = C.page.data.run.carry
			check(paid.hl == threat and paid.ren == f.pending and C.META.renown == f.banked + f.pending, "Threat %d paid Renown" % threat)
			# Settlement adds 2 XP per Threat only on a completed run, outside the battle XP preview.
			var bonus: int = 0 if abandoned else 2 * threat
			check(paid.mxGain - bonus == f.line.pending and C.masteryXP("vex") == f.line.xp + f.line.pending + bonus, "Threat %d paid battle XP" % threat)
			var after := Track.facts(C)
			check(after.banked == C.META.renown and after.line.xp == C.masteryXP("vex") and after.pending == 0 and after.line.pending == 0, "no second payment after run ends")
			C.RUN = C.page.data.run
			var over := Track.facts(C)
			check(over.pending == 0 and over.line.pending == 0, "over guard on a retained run")
	_start()
	C.RUN.last_battle_report = {"result": "loss"}
	var loss := Track.facts(C)
	check(loss.pending == 0 and loss.line.pending == 0, "no promised participation before Battle 1 loss settles")
	C.endRun(false)
	check(C.META.renown == 15 and C.masteryXP("vex") == 6, "actual participation settles on a first run's loss")
	print("Payouts: real Threat 0 and 3, abandoned, over, Battle 1 loss")


func _own_all() -> void:
	for id in C.LEGACY: C.META.unlocked[id] = true
	for id in C.HULL_VARIANTS:
		if not C.jt(C.HULL_VARIANTS[id].get("arc")): C.META.variants[id] = true
	for id in C.ADMIRALS: C.META.admirals[id] = true


func _nodes() -> void:
	_reset()
	var f := Track.facts(C)
	check(f.tip == "0 Renown to spend." and not f.all_owned and f.nodes.size() == 3, "fresh profile without a paid unlock")
	check(f.nodes.all(func(n): return n.state == "locked" and n.cost == 15 and n.tab == "variants"), "cheapest real offers without playtest")
	_start(true)
	C.META.renown = 35
	C.RUN.stats.battles = 2
	C.RUN.stats.kills = 4
	f = Track.facts(C)
	check(f.tip == "35 Renown is banked. This run has earned 5 so far. It is paid when the run ends.", "active hover")
	check(f.nodes.map(func(n): return n.n) == [C.LEGACY.u_dread.n, C.LEGACY.cmd1.n, C.LEGACY.chest1.n, C.LEGACY.wrights.n], "playtest sees owned hulls, variants and admirals")
	check(f.nodes.map(func(n): return n.state) == ["owned", "open", "soon", "locked"], "only banked can open, pending can only be soon")
	if f.nodes.size() == 4:
		check(f.nodes[1].tip == "You can unlock this now." and f.nodes[2].tip == "Enough when this run ends.", "now vs soon hovers")
	C.META.opts.playtestAll = false
	_own_all()
	C.META.unlocked.erase("u_battleship")
	C.META.unlocked.erase("u_dread")
	C.META.renown = 99999
	f = Track.facts(C)
	check(f.nodes.back().n == C.LEGACY.u_dread.n and f.nodes.back().state == "locked" and f.nodes.back().tip.contains("Battleship hulls"), "missing requirement overrides 99999 banked")
	check(Track.offers(C).size() == 1 and Track.offers(C)[0].n == C.LEGACY.u_battleship.n, "debrief filters unmet requirements")
	var track := Track.build(ui, C, true)
	var rail: Track.Rail = track.get_child(0).get_child(0).get_child(1)
	check(rail.bank == 1 and rail.total == 1, "99999 plus pending cannot overfill the bar")
	rail.size = Vector2(137, 12)
	_check_ink(rail, "99999")
	track.free()
	C.META.unlocked.u_battleship = true
	check(Track.facts(C).nodes.back().state == "open", "Dreadnought hulls open after Battleship hulls")
	C.META.unlocked.u_dread = true
	f = Track.facts(C)
	check(f.all_owned and f.nodes.is_empty() and Track.offers(C).is_empty(), "story variants do not count as purchases")


func _caps() -> void:
	_start()
	C.picked_admiral = "malek"
	C.RUN.stats.battles = 4
	C.META.mastery.vex = C.LINEAGE_XP[C.CAPSTONE_LEVEL] - 1
	var line: Dictionary = Track.facts(C).line
	check(line.id == "vex" and line.pending == 4 and line.credit == 1, "flown line, cap clips the credit")
	C.META.mastery.vex += 1
	line = Track.facts(C).line
	check(line.level == C.CAPSTONE_LEVEL and not line.hasCap and line.gated and line.next == null and line.credit == 0, "no XP past unchosen capstone")
	C.META.lineage = {"vex": {"picks": ["A:0:0", "B:0:0", "C:0:0"], "capstone": 0}}
	line = Track.facts(C).line
	check(line.hasCap and not line.gated and line.capLevel == 0 and line.next == C.capstoneMasteryXP(1) and line.next == line.capNext and line.credit == 4, "chosen capstone resumes XP")
	C.META.mastery.vex = C.LINEAGE_XP.back()
	line = Track.facts(C).line
	check(line.capLevel == C.capstoneMasterySteps() and line.next == null and line.credit == 0 and line.goal == "Fully mastered", "last mastery level")


func _differential() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4810
	var resets := 0
	for i in 200:
		_reset(rng.randi_range(0, 1) == 1)
		var m: Dictionary = C.META
		m.renown = rng.randi_range(0, 150)
		for pair in [[C.LEGACY, m.unlocked], [C.HULL_VARIANTS, m.variants], [C.ADMIRALS, m.admirals]]:
			for id in pair[0]:
				if rng.randi_range(0, 1): pair[1][id] = true
		var adm: String = C.ADMIRALS.keys()[rng.randi_range(0, C.ADMIRALS.size() - 1)]
		m.mastery[adm] = 100
		if rng.randi_range(0, 1):
			m.lineage = {adm: {"picks": ["A:0:0"], "respecs": rng.randi_range(0, 4)}}
		if C.lineageCanRespec(adm): resets += 1
		var run := {"admiral": adm, "carry": {"ren": rng.randi_range(0, m.renown), "inheritance": {"balance": m.renown}}}
		var expected := _reference(run)
		var actual := ui._end_afford(run)
		check(var_to_bytes(expected) == var_to_bytes(actual), "byte-identical debrief profile %d" % i)
	check(resets > 0 and resets < 200, "both respec paths")
	print("Debrief: 200 profiles seeded 4810, %d eligible resets" % resets)


# Frozen pre-V3 campaign_ui.gd at 56689db1f3.
func _reference(R: Dictionary) -> Array:
	var all = []; var balance := float(C.META.get("renown", 0))
	var before := float(R["carry"]["inheritance"]["balance"]) - float(R["carry"]["ren"])
	for id in C.LEGACY:
		var u = C.LEGACY[id]
		if not C.legacyHullOn(id) and (not C.jt(u.get("req")) or C.jt(C.META["unlocked"].get(u["req"]))): all.append({"n": u["n"], "cost": u["cost"], "tab": "legacy"})
	for id in C.HULL_VARIANTS:
		var u = C.HULL_VARIANTS[id]
		if not C.jt(u.get("arc")) and not C.variantOwned(id): all.append({"n": u["n"], "cost": u["cost"], "tab": "variants"})
	for id in C.ADMIRALS:
		var u = C.ADMIRALS[id]
		if not C.admiralOwned(id): all.append({"n": u["n"], "cost": u["cost"], "tab": "admiral", "fac": u.get("fac", "sunward")})
	if C.lineageCanRespec(R["admiral"]): all.append({"n": str(C.ADMIRALS[R["admiral"]]["n"]) + " line reset", "cost": C.lineageRespecCost(R["admiral"]), "tab": "mastery"})
	all.sort_custom(func(x, y): return float(x["cost"]) < float(y["cost"]))
	var affordable = all.filter(func(x): return float(x["cost"]) <= balance)
	var fresh = affordable.filter(func(x): return float(x["cost"]) > before)
	var next = all.filter(func(x): return float(x["cost"]) > balance and x["tab"] != "mastery")
	var goal: Dictionary = next[0] if not next.is_empty() else {}
	var target: Dictionary = goal if not goal.is_empty() else (all[0] if not all.is_empty() else {})
	return [fresh[0] if not fresh.is_empty() else target, fresh.size(), not fresh.is_empty(), goal, affordable]


func _win(finale := false) -> void:
	if finale: C.RUN.sector = 3
	var stop: Dictionary = C.RUN.map.cols.back()[0] if finale else C.RUN.map.cols[0][0]
	stop.rw = {"k": "cred"}
	C.RUN.pos = stop.id
	C.RUN.curNode = stop.id
	var wreck := {"name": "Cordon destroyer", "tpl": "h_picket_i", "fac": "meridian", "cp": 1, "cause": "blast", "wk": ["lance"], "by": "Bright Censure"}
	C.rewardFlow({"cfg": {"kind": "boss" if finale else "battle", "node": stop.id}, "kills": 1, "rounds": 4, "lost": [], "xp": [], "wrecks": [wreck]})


func _omissions() -> void:
	_start()
	_win(true)
	await _frames()
	check(C.modal_d.kind == "victory" and C.modal_d.data.finale and ui.modal_box.find_child("CampaignDialog", true, false) != null and _track(true) == null, "finale has its own payoff")
	_start()
	C.show_modal("defeat_report", {"summary": {}}, [["closeModal", "", 1]])
	await _frames()
	check(ui.modal_box.find_child("CampaignDialog", true, false) != null and _track(true) == null, "no track on defeat")


func _track(victory: bool) -> Control:
	return (ui.modal_box if victory else ui.page_box).find_child("UnlockTrack", true, false)


func _show(mode: int, admiral := "vex") -> void:
	if mode < 2:
		_start(admiral != "matriarch", admiral)
		if admiral == "matriarch":
			_own_all()
			C.META.variants.erase("vs_harrow_t")
			C.META.admirals.erase("sekhmar")
			C.META.admirals.erase("reyes")
		C.META.renown = 24 if mode == 0 else 35
		C.META.mastery[admiral] = 16.5
		C.RUN.stats.battles = 3 if mode == 0 else 2
		C.RUN.stats.elites = 1 if mode == 0 else 0
		C.RUN.stats.kills = 5
		if mode == 0:
			_win()
			return
	else:
		_reset()
		C.META.renown = 18
		C.META.mastery.vex = 27.25
		if mode == 3:
			_own_all()
			C.META.mastery.vex = C.LINEAGE_XP[C.CAPSTONE_LEVEL]
	C.act("progTab", "legacy")


func _layout(mode: int, admiral := "vex") -> void:
	_show(mode, admiral)
	var before := _state()
	await _frames()
	var tag := "%s %s %s at %s" % [MODES[mode], admiral, root.size, Scale.player]
	var track := _track(mode == 0)
	if mode == 0:
		# Issue 4864 (M1A): a win during the run shows no track. The header pill keeps the same figure and the payment time.
		var pill: Control = ui.modal_box.find_child("VictoryRenown", true, false)
		check(track == null, tag + " no track on a win during the run")
		check(ui.modal_box.find_child("WreckLedger", true, false) != null and pill != null and pill.is_visible_in_tree(), tag + " the Renown pill stays on the card")
		check(pill != null and pill.tooltip_text == "This run has earned %d Renown so far. It is paid when the run ends." % Track.facts(C).pending
			and Track.facts(C).pending == 13, tag + " the pill's hover gives the run's Renown")
		await process_frame
		check(_state() == before, tag + " opening preserves RUN, META and RNG")
		return
	check(track != null and track.is_visible_in_tree(), tag + " track visible")
	if track == null: return
	var scroll: ScrollContainer = ui._page_scroll
	scroll.ensure_control_visible(track)
	await _frames()
	var previous: Control = track.get_parent().get_child(track.get_index() - 1)
	check(previous.name == "ProgressionTabs", tag + " follows the tabs, got " + previous.name)
	var bounds := scroll.get_global_rect().intersection(root.get_visible_rect()).grow(1)
	check(bounds.encloses(track.get_global_rect()), "%s inside %s: %s" % [tag, bounds, track.get_global_rect()])
	check(track.find_children("*", "BaseButton", true, false).is_empty(), tag + " readout only")
	var f := Track.facts(C)
	var money: HBoxContainer = track.get_child(0).get_child(0)
	var line: HBoxContainer = track.find_child("LineageLane", true, false)
	var steps: HBoxContainer = track.find_child("UnlockNodes", true, false)
	check(money.tooltip_text == f.tip and line.tooltip_text.contains(f.line.admiral), tag + " lane hovers")
	if mode == 3:
		check(steps == null and money.get_child(1).text == "Every unlock owned", tag + " completion message")
	else:
		var rail: Track.Rail = money.get_child(1)
		check((rail.total > rail.bank) == (mode < 2), tag + " stripes only during active runs")
		check(rail.bank == clampf(f.banked / f.nodes[-1].cost, 0, 1) and rail.total == clampf((f.banked + f.pending) / f.nodes[-1].cost, 0, 1), tag + " last cost, clamped")
		var xp: Track.Rail = line.get_child(2)
		check(xp.bank == f.line.xp / f.line.next and xp.total == minf(1, (f.line.xp + f.line.credit) / f.line.next), tag + " XP stripes")
		var renown_tip := "18 Renown to spend."
		var xp_tip := "Admiral Roderic Vex has 27.25 mastery XP. Level 4 grants Flag captain."
		if mode < 2:
			renown_tip = "35 Renown is banked. This run has earned 5 so far. It is paid when the run ends."
			xp_tip = "%s has 16.5 mastery XP. This run adds 2 XP when it ends. Level 3 grants Second Command." % C.ADMIRALS[admiral].n
		_check_bar_hover(rail, renown_tip, tag + " Renown")
		_check_bar_hover(xp, xp_tip, tag + " Lineage")
		if admiral == "matriarch":
			check(line.get_child(1).text == "The Matriarch of Nine Throats", tag + " longest admiral")
			check(f.nodes.slice(1).map(func(n): return n.n) == [C.HULL_VARIANTS.vs_harrow_t.n, C.ADMIRALS.sekhmar.n, C.ADMIRALS.reyes.n], tag + " long unlock names")
		_check_ink(rail, tag + " Renown")
		_check_ink(xp, tag + " XP")
		check(steps.get_child_count() == f.nodes.size(), tag + " exact step count")
		for i in steps.get_child_count():
			var step: Control = steps.get_child(i)
			var node: Dictionary = f.nodes[i]
			var mark := "check" if node.state == "owned" else ("renown" if node.state == "open" else "lock")
			check(step.tooltip_text == node.tip and step.get_child(0).texture == Track.Keel.glyph(mark, ui.px(24) <= 18), tag + " " + node.state + " icon and hover")
			_hover(step)
	var leaves := []
	for child: Control in track.find_children("*", "Control", true, false):
		if child is Label:
			check(child.text != "Renown" and child.get_theme_font_size("font_size") >= ui.px(17) and not child.clip_text and child.get_visible_line_count() == child.get_line_count() and child.size.y + 1 >= child.get_combined_minimum_size().y, tag + " readable " + child.text)
			var lum := child.get_theme_color("font_color").srgb_to_linear().get_luminance()
			check((lum + 0.05) / (Color("#242934").srgb_to_linear().get_luminance() + 0.05) >= 4.5, tag + " contrast " + child.text)
		if child.get_child_count() != 0: continue
		var r := child.get_global_rect()
		check(track.get_global_rect().grow(1).encloses(r), tag + " stays within track " + child.name)
		for rect in leaves: check(not r.intersects(rect), tag + " no overlap " + child.name)
		leaves.append(r)
	_hover(money)
	_hover(line)
	await process_frame
	check(_state() == before, tag + " opening and hovering preserve RUN, META and RNG")


func _check_ink(rail: Track.Rail, tag: String) -> void:
	var bank := roundf(rail.bank * rail.size.x)
	var total := roundf(rail.total * rail.size.x)
	var stripes := 0
	var paid := false
	var pending := false
	var valid := true
	for piece in rail.pieces():
		if piece.kind == "track": continue
		var bounds := Rect2(piece.points[0], Vector2.ZERO)
		for p in piece.points: bounds = bounds.expand(p)
		match piece.kind:
			"bank": paid = bounds.position.x == 0 and bounds.end.x == bank
			"pending": pending = bounds.position.x == bank and bounds.end.x == total
			"stripe":
				stripes += 1
				valid = valid and bounds.position.x >= bank and bounds.end.x <= total
		valid = valid and Rect2(Vector2.ZERO, rail.size).grow(0.01).encloses(bounds)
	check(valid and paid == (bank > 0) and pending == (total > bank) and (stripes > 0) == pending, tag + " actual fill and stripes stay in their own spans")


func _hover(control: Control) -> Vector2:
	var motion := InputEventMouseMotion.new()
	motion.position = control.get_global_transform_with_canvas() * (control.size * 0.5)
	motion.global_position = motion.position
	root.push_input(motion, true)
	return motion.position


func _check_bar_hover(bar: Track.Rail, expected: String, tag: String) -> void:
	var center := _hover(bar)
	# Start with Godot's hit at the bar midpoint. A STOP control blocks the row's tooltip.
	var hit := root.gui_get_hovered_control()
	var tip := ""
	while hit != null:
		tip = hit.get_tooltip(hit.get_global_transform_with_canvas().affine_inverse() * center)
		if not tip.is_empty() or hit.mouse_filter == Control.MOUSE_FILTER_STOP or hit.top_level: break
		hit = hit.get_parent_control()
	check(tip == expected, "%s bar center expected '%s', got '%s'" % [tag, expected, tip])


# --shots <directory> on the software adapter. Crop the hosts at native scale with no resampling.
func _proof(folder: String) -> void:
	var adapter := RenderingServer.get_video_adapter_name()
	print("VC-A proof on ", adapter)
	check(adapter.contains("Microsoft Basic Render") and root.size == SIZES[1], "1:1 CPU proof requires the Windows software adapter at 1080p")
	if failures: return
	var sheet := VBoxContainer.new()
	var layer := CanvasLayer.new()
	layer.layer = 100
	root.add_child(layer)
	var bg := ColorRect.new()
	bg.color = Track.T3.colour(&"face")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(bg)
	layer.add_child(sheet)
	sheet.position = Vector2(16, 12)
	sheet.add_theme_constant_override("separation", 5)
	for mode in range(1, MODES.size()):
		layer.visible = false
		_show(mode)
		await _frames()
		var track := _track(false)
		var scroll: ScrollContainer = ui._page_scroll
		scroll.ensure_control_visible(track)
		await create_timer(0.5).timeout
		await RenderingServer.frame_post_draw
		var crop := root.get_texture().get_image().get_region(Rect2i(track.get_global_rect()))
		var title := Track.Kit.label(MODES[mode], 18, 1, Track.GS.TEXT2, Track.GS.sheet_medium(), false)
		sheet.add_child(title)
		var frame := TextureRect.new()
		frame.texture = ImageTexture.create_from_image(crop)
		frame.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		sheet.add_child(frame)
	layer.visible = true
	await _frames()
	await RenderingServer.frame_post_draw
	var area := Vector2i(sheet.size) + Vector2i(32, 24)
	var proof := root.get_texture().get_image().get_region(Rect2i(Vector2i.ZERO, area))
	check(Picture.save_png(proof, folder.path_join("V3_unlock_track.png"), "cloud direction check", true) == OK, "save software proof")
	layer.queue_free()
