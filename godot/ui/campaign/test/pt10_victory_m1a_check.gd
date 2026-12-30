extends SceneTree
## Issue 4864, pick M1A: the Victory card on one screen. Every card here is settled by the campaign's own finishBattle, then
## given known wrecks, so each row reads what a player sees. With a picture folder:
##   godot --path godot --script res://ui/campaign/test/pt10_victory_m1a_check.gd -- --shots DIR

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Caches := preload("res://render/static_caches.gd")
const Records := preload("res://rules/combat_records.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Keel := preload("res://ui/battle/icons/keel_icons.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const SIZES := [Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.3]
const ROUNDS := 48
const BOONS := {"s_arc": 6, "e_chain": 3, "d_hunter": 2, "r_burn": 1}

var C: Campaign
var ui: UI
var checks := 0
var failures := 0
var done := 0


func _init() -> void:
	Guard.arm(self, "pt10_victory_m1a_check", 170.0)
	_run.call_deferred()


func check(ok: bool, why: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	if failures <= 24: printerr("FAIL: " + why)


func _frames(n := 6) -> void:
	for i in n: await process_frame


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = SIZES[0]
	C = Campaign.new()
	check(C.load_tables() == "", "campaign tables load")
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	var loose := _orphans()
	ui = UI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = preload("res://ui/campaign/map_intel.gd").new(C)
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--shots":
		await _shots(args[1])
	else:
		for part in [_header, _build_strip, _captains, _auto_scrap, _preview_refit, _change, _wreck_picks, _tow, _chorus, _edges, _resume, _defeat, _no_orphans, _fits, _real_names]:
			await part.call()
			done += 1
		check(done == 15, "every part finished (%d)" % done)
	Scale.set_player(1.0)
	ui.queue_free()
	await _frames()
	check(_orphans() == loose, "no part leaves a node behind: %s" % str(_orphan_kinds()))
	Caches.clear_all()
	print("pt10_victory_m1a_check: %d checks in %d parts, %d failed" % [checks, done, failures])
	quit(1 if failures else 0)


# n ships fight and win. opt: fac, kind, kills, mine (kills per ship), boons, trees, xp (one figure per ship), lost (how many), mods (a refit
# list for every ship), hold, wrecks ([mod, cred, tow] each), defeat (the battle is lost)
func _win(n: int, opt := {}) -> void:
	var fac: String = opt.get("fac", "sunward")
	C.RUN = null
	C.SAVED_RUN = null
	C.META = C.migrateMeta(C.defaultMeta())
	C.seed_rng(4864)
	var admiral: String = C.ADMIRALS.keys().filter(func(a): return C.ADMIRALS[a].get("fac", "sunward") == fac)[0]
	C.META.admirals[admiral] = true
	C.newRun(admiral, fac)
	C.RUN.fleet.clear()
	for i in n:
		var ship := C.newShip(["penitent", "harrow", "warden"][i % 3] if fac == "sunward" else C.cheapHull(fac))
		C.addXp(ship, opt.get("xp", [0, 31, 90])[i % 3])
		if opt.has("mods"): ship.mods = opt.mods.duplicate()
		if opt.has("names"): ship.name = opt.names[i]
		C.RUN.fleet.append(ship)
	C.RUN.flagUid = C.RUN.fleet[0].uid
	C.RUN.cpCap = C.fleetCP() + opt.get("room", 9)
	C.RUN.credits = 696
	if fac == "chorus": C.RUN.bio = 77
	C.RUN.inventory = opt.get("hold", []).duplicate()
	C.mapScreen()
	var kind: String = opt.get("kind", "battle")
	var stop: Dictionary = C.RUN.map.cols.back()[0] if kind == "boss" else C.RUN.map.cols[0][0]
	stop.rw = opt.get("rw", {"k": "cred"})
	C.RUN.pos = stop.id
	C.RUN.curNode = stop.id
	C.stub_start({"kind": kind, "node": stop.id, "seed": 7, "campaign": true, "fac": "meridian", "obj": "rout", "budgetMult": 1.2})
	C.B.combat_events = []
	if opt.has("names"):
		for i in n: C.B.units[i].name = opt.names[i]
	C.B.boonStats = opt.get("boons", {}).duplicate()
	C.B.treeStats = opt.get("trees", {}).duplicate()
	var kills: int = opt.get("kills", 4)
	for i in C.B.units.size():
		var u: Dictionary = C.B.units[i]
		if i < n:
			u.hp = roundi(u.maxHp * [0.4, 0.8, 1.0][i % 3])
			u.dead = i >= n - int(opt.get("lost", 0))
			if u.dead: u.hp = 0
		else:
			u.dead = i - n < kills
			if u.dead:
				u.hp = 0
				u.killer_uid = C.B.units[0].get("uid")
	for i in opt.get("mine", []).size(): Records.ship_rollup(C.B, C.B.units[i].id)["kills"] = opt.mine[i]
	C.finishBattle("loss" if opt.has("defeat") else "win")
	if opt.has("defeat"):
		await _frames()
		return
	var wrecks := []
	for row in opt.get("wrecks", []):
		wrecks.append({"name": opt.get("wreck_names", ["The Unfinished", "Meridian Picket", "Cordon Warden"])[wrecks.size() % 3], "tpl": opt.get("tpl", "h_picket_i"),
			"fac": opt.get("wreck_fac", "meridian"), "cp": 1, "cause": "blast", "by": C.RUN.fleet[0].name, "yield": {"mod": row[0], "cred": row[1], "tow": row[2]}})
	C.W.wrecks = wrecks
	C.RUN.reward.wrecks = wrecks
	if not wrecks.is_empty(): C.RUN.reward.stage = "salvage"
	C.victoryCard()
	await _frames()


func _find(id: String) -> Control:
	return ui.modal_box.find_child(id, true, false) as Control


func _words(host: Node) -> Array:
	var out := []
	for l in host.find_children("*", "Label", true, false):
		if l.is_visible_in_tree(): out.append(l.text)
	for l in host.find_children("*", "RichTextLabel", true, false):
		if l.is_visible_in_tree(): out.append(l.get_parsed_text())
	return out


func _orphans() -> int:
	return int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))


# What the loose nodes are, for a failure's own line.
func _orphan_kinds() -> Dictionary:
	var out := {}
	for id in Node.get_orphan_node_ids():
		var kind := "%s %s" % [instance_from_id(id).get_class(), instance_from_id(id).name]
		out[kind] = out.get(kind, 0) + 1
	return out


func _state() -> Array:
	return [JSON.stringify(C.RUN), JSON.stringify(C.META), C.save_text(), C.rng.rng_s]


func _key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		root.push_input(e)
	await _frames(3)


func _click(target: Control) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = target.get_global_rect().get_center()
		e.global_position = e.position
		root.push_input(e, true)
	await _frames(3)


func _go() -> String:
	return ui._wreck_ledger.confirm.get_meta("go_text", "")


# ---------------------------------------------------------------- the header and the build
func _header() -> void:
	await _win(3, {"kind": "boss", "kills": 4})
	var tally := _find("VictoryTally")
	var pills := tally.get_children().map(func(p): return _words(p))
	check(pills.size() == 4 and pills[0] == ["4", "kills"] and pills[1] == ["1", "round"] and pills[2].back() == "cr" and pills[3].back() == "Renown",
		"the header reads kills, rounds, pay and Renown: %s" % str(pills))
	check(tally.get_children().all(func(p): return p.get_meta("t3_e3_pill", false)), "every header figure is a stat pill")
	check(_find("VictoryRenown") != null and _find("VictoryRenown").get_parent() == tally, "Renown sits in the header")
	check(_find("VictoryPay").tooltip_text.begins_with("Battle pay +"), "the pay split is the pill's hover")
	check(_words(ui.modal_box).has("Flagship destroyed"), "a flagship win says so")
	check(_find("UnlockTrack") == null, "no Renown track on a win during the run")
	check(_find("MvpReason") == null or not _find("MvpReason").is_visible_in_tree(), "the MVP reason stays in the folded report")
	await _win(1, {"kills": 1})
	check(_words(_find("VictoryTally")).slice(0, 4) == ["1", "kill", "1", "round"], "one kill and one round")
	check(not _words(ui.modal_box).has("Flagship destroyed"), "a plain win names no flagship")


func _build_strip() -> void:
	await _win(3, {"boons": BOONS, "trees": {"vex:A:0:0": 9}})
	var strip := _find("BuildStrip")
	check(strip != null, "the build strip shows")
	if strip == null: return
	check(_words(strip) == ["YOUR BUILD", C.BOONS.s_arc.n, "x6", C.BOONS.e_chain.n, "x3", C.BOONS.d_hunter.n, "x2"], "the 3 protocols that fired most, in order: %s" % str(_words(strip)))
	var line: Node = strip.get_child(0)
	for i in 3:
		var id: String = BOONS.keys()[i]
		var mark: TextureRect = line.get_child(i + 1).get_child(0)
		var icon: String = preload("res://ui/campaign/reward_card.gd").RewardFace.of(C, "boon", id)["icon"]
		var boon: Dictionary = C.BOONS[id]
		var col := Color(str(C.PATRONS[boon.p if C.jt(boon.get("p")) else boon.duo[0]].col))
		check(mark.texture == Keel.glyph(icon, true) and (mark.self_modulate.is_equal_approx(col) or mark.modulate.is_equal_approx(col)), "%s wears its icon in its patron's colour" % id)
	for id in BOONS: check(strip.tooltip_text.contains("%s: %d" % [C.BOONS[id].n, BOONS[id]]), "the hover counts " + id)
	check(strip.tooltip_text.contains(ui._tree_name("vex:A:0:0") + ": 9"), "the hover counts the lineage skill")
	var link := _find("BattleReportDetails").get_parent().get_child(_find("BattleReportDetails").get_index() - 1) as Button
	check(link.is_visible_in_tree() and absf(link.get_global_rect().get_center().y - strip.get_global_rect().get_center().y) <= 2.0
		and link.global_position.x >= strip.get_global_rect().end.x, "the battle report link stands beside the strip")
	check(not _words(ui.modal_box).any(func(t): return t.begins_with("Lineage in action")), "lineage reads once")
	await _win(3, {"boons": {"s_arc": 1}, "trees": {"vex:A:0:0": 4, "vex:B:0:0": 2, "vex:C:0:0": 1}})
	check(_words(_find("BuildStrip")).size() == 7 and _words(_find("BuildStrip"))[1] == C.BOONS.s_arc.n, "a protocol leads and skills fill the strip")
	await _win(3, {"trees": {"vex:A:0:0": 2}})
	check(_words(_find("BuildStrip")) == ["YOUR BUILD", ui._tree_name("vex:A:0:0"), "x2"], "skills alone still make a strip")
	for quiet in [{}, {"boons": {"s_arc": 0, "gone_id": 5}}, {"trees": {"vex:A:0:0": 0}}]:
		await _win(3, quiet)
		check(_find("BuildStrip") == null and not _words(ui.modal_box).has("YOUR BUILD"), "nothing fired, so no strip: %s" % str(quiet))
		check(_find("SalvageSummary") != null, "the report link stays without a strip")


func _captains() -> void:
	var top: int = C.RANK_XP.back()
	await _win(3, {"xp": [top + 40, 95, top - 1], "mine": [3, 2, 1]})
	var tiles: Array = _find("VictoryFleet").get_child(0).get_children()
	var said: Array = tiles.map(func(t): return _words(t.get_child(4)))
	check(said[0] == ["RANK IV", "3 KILLS"], "a captain at the top rank shows the kills: %s" % str(said[0]))
	check(said[2] == ["RANK IV", "1 KILL"], "a captain who just got there shows them too: %s" % str(said[2]))
	check(tiles[2].get_child(4).get_child(0).get_theme_color("font_color") == GS.VERD and tiles[0].get_child(4).get_child(0).get_theme_color("font_color") == GS.TEXT, "only the new top rank is green")
	check(said[1].size() == 1 and said[1][0].begins_with("+") and said[1][0].ends_with(" XP"), "a captain with room still shows the XP: %s" % str(said[1]))
	check(tiles[1].get_child(4).track.get_child_count() == 10, "and the bar under it")
	check(tiles[0].tooltip_text.ends_with("holds the top rank.") and not tiles[0].tooltip_text.contains(" XP") and tiles[1].tooltip_text.contains(" XP."), "the hovers agree")
	var crowned: Array = tiles.filter(func(t): return _words(t).has("MVP"))
	check(crowned == [tiles[0]] and _words(tiles[0]).slice(0, 2) == ["MVP", C.RUN.fleet[0].name.to_upper()], "one crown, on the best ship")
	await _win(2, {"xp": [top, top, 0], "mine": [0, 1]})
	tiles = _find("VictoryFleet").get_child(0).get_children()
	check(_words(tiles[0].get_child(4)) == ["RANK IV", "MAX"] and _words(tiles[1].get_child(4)) == ["RANK IV", "1 KILL"], "no kills reads MAX")
	check(not _words(_find("VictoryFleet")).any(func(t): return t.contains("XP")), "a fleet of top captains earns no XP line")


# ---------------------------------------------------------------- 4C: one line, the richest wreck, one click
func _auto_scrap() -> void:
	await _win(3, {"wrecks": [["chaser", 31.0, null], ["relay", 52.0, null], [null, 44.0, null]], "rw": {"k": "boon", "p": "storm"}})
	var l = ui._wreck_ledger
	var before := _state()
	check(l.selected == 1 and l.best == 1 and l.pick == "cred" and not l.open and not l.detail.is_visible_in_tree(), "opens on the richest wreck, scrap picked, cards shut")
	check(_words(l.line) == ["AUTO-SCRAP", "Meridian Picket", "+52", "cr", "Credits", C.numstr(C.RUN.credits), C.numstr(C.RUN.credits + 52)], "the line gives the wreck, its pay and the purse: %s" % str(_words(l.line)))
	check(l.change.is_visible_in_tree() and l.change.text == "Change" and l.said.text == "Fleet purse: %s cr" % C.numstr(C.RUN.credits + 52), "Change is offered and the footer agrees")
	check(_go() == "Continue to Protocols" and l.confirm.has_focus(), "the button names the next screen and holds the focus")
	check(l.rows.size() == 3 and l.rows.map(func(b): return _words(b)) == [["1"], ["2"], ["3"]] and not l.preview_refit.is_visible_in_tree() and l.change.icon == null, "three wrecks, three number chips, no single-wreck preview")
	check(_state() == before, "opening the card writes nothing")
	var purse: float = C.RUN.credits
	await _click(l.confirm)
	check(C.RUN.credits == purse + 52 and C.RUN.inventory.is_empty(), "one click pays the shown scrap: %s" % C.RUN.credits)
	check(C.modal_d == null or C.modal_d.kind != "victory", "and moves on")
	for row in [[{"k": "mod"}, "Continue to Refits"], [{"k": "cred"}, "Continue"], [{"k": "repair"}, "Continue"]]:
		await _win(1, {"wrecks": [["chaser", 31.0, null]], "rw": row[0]})
		check(_go() == row[1], "%s leads to %s, got %s" % [row[0], row[1], _go()])
	await _win(1, {"wrecks": [["chaser", 40.0, null], ["relay", 40.0, null]]})
	check(ui._wreck_ledger.selected == 0, "a tie keeps the first wreck")
	purse = C.RUN.credits
	await _key(KEY_ENTER)
	check(C.RUN.credits == purse + 40 and _find("WreckLedger") == null, "Enter settles the shown choice")


func _preview_refit() -> void:
	await _win(3, {"wrecks": [["crystal", 109.0, null]]})
	var l = ui._wreck_ledger
	var before: Array = _state()
	var refit_name: String = l.T3.title_case(C.modName("crystal"))
	var icon_id: String = str(l.RewardCard.RewardFace.of(C, "refit", "crystal").get("icon", ""))
	var p: Button = l.preview_refit
	var bar_r: Rect2 = l.find_child("SalvageBar", true, false).get_global_rect()
	var lr: Rect2 = l.line.get_global_rect(); var pr: Rect2 = p.get_global_rect(); var cr: Rect2 = l.change.get_global_rect()
	var p_fs: int = p.get_theme_font_size("font_size")
	var p_need: float = p.get_theme_font("font").get_string_size(p.text, HORIZONTAL_ALIGNMENT_LEFT, -1, p_fs).x + p.get_theme_stylebox("normal").get_minimum_size().x + float(p.get_theme_constant("icon_max_width")) + float(p.get_theme_constant("h_separation"))
	check(p.is_visible_in_tree() and p.name == "PreviewRefit" and p.text == refit_name and p.icon == Keel.glyph(icon_id, true) and p.tooltip_text == "%s (R)" % refit_name and not p.get_meta("commit", false) and not p.get_meta("finish", false) and l.change.icon == null and l.change.tooltip_text == "", "collapsed 1-wreck bar shows 2A PreviewRefit cleanly")
	check(l.line.get_line_count() == 1 and bar_r.encloses(lr) and bar_r.encloses(pr) and bar_r.encloses(cr) and absf(lr.get_center().y - pr.get_center().y) <= 2.0 and absf(pr.get_center().y - cr.get_center().y) <= 2.0 and lr.end.x <= pr.position.x + 0.5 and pr.end.x <= cr.position.x + 0.5 and p_fs >= ui.px(17) and p_need <= p.size.x + 1.0 and p.get_combined_minimum_size().x <= p.size.x + 1.0 and not p.clip_text and p.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING, "2A sits on one row with zero overlap or clipping")
	await _click(p)
	check(l.open and l.pick == "mod" and l.dest == "" and not p.is_visible_in_tree() and l.change.text == "Hide" and l.change.icon == null and _words(l.line) == ["SALVAGE REFIT:", refit_name] and _go() == "Send to Hold" and l.confirm.has_focus() and _state() == before, "clicking PreviewRefit previews once without mutating state")
	await _key(KEY_C); await _click(l.change)
	check(not l.open and l.pick == "cred" and p.is_visible_in_tree() and _state() == before, "collapsing scrap restores 2A")
	for accept_key: Key in [KEY_ENTER, KEY_SPACE]:
		p.grab_focus(); await _frames(2); await _key(accept_key)
		check(l.open and l.pick == "mod" and _go() == "Send to Hold" and l.confirm.has_focus() and _state() == before, "focused %s previews once without committing" % OS.get_keycode_string(accept_key))
		if accept_key == KEY_ENTER: await _key(KEY_C); await _click(l.change)
	var fit_uid: String = str(l.fit_ships("crystal")[0]["uid"]); var fit_name: String = str(l.fit_ships("crystal")[0]["name"])
	await _click(l.dest_cards[fit_uid]); await _key(KEY_C); await _click(l.change); await _click(p)
	check(l.open and l.pick == "mod" and l.dest == fit_uid and _words(l.line) == ["SALVAGE REFIT:", refit_name, "for " + fit_name] and _go() == "Fit on " + fit_name and _state() == before, "PreviewRefit preserves valid prior destination")
	await _click(l.dest_cards[""]); await _key(KEY_ENTER)
	check(C.RUN.inventory == ["crystal"] and _find("WreckLedger") == null, "second Enter commits refit to Hold")
	await _win(1, {"fac": "chorus", "wrecks": [["regen", 38.0, null]]})
	l = ui._wreck_ledger
	var ch_icon: String = str(l.RewardCard.RewardFace.of(C, "refit", "regen").get("icon", ""))
	check(l.preview_refit.is_visible_in_tree() and l.change.icon == null and l.line.get_line_count() == 1, "Chorus single wreck starts in 2A")
	var sc_w: float = ui._modal_scroll.custom_minimum_size.x
	ui._modal_scroll.custom_minimum_size.x = sc_w - float(ui.px(190)); await _frames(4)
	check(not l.preview_refit.is_visible_in_tree() and l.change.icon == Keel.glyph(ch_icon, true) and l.line.get_line_count() == 1, "shrinking width falls back live to 2B")
	ui._modal_scroll.custom_minimum_size.x = sc_w; await _frames(4)
	check(l.preview_refit.is_visible_in_tree() and l.change.icon == null and l.line.get_line_count() == 1, "widening width restores 2A live")
	for _s in 16:
		if not l.preview_refit.visible: break
		l.wrecks[0]["name"] = str(l.wrecks[0]["name"]) + " Spore"; l._refresh(); await _frames(2)
	check(not l.preview_refit.is_visible_in_tree() and l.change.icon == Keel.glyph(ch_icon, true) and l.change.text == "Change" and l.change.tooltip_text.contains(l.T3.title_case(C.modName("regen"))) and l.line.get_line_count() == 1, "long Chorus name falls back to 2B")
	for _s in 24:
		if l.change.icon == null: break
		l.wrecks[0]["name"] = str(l.wrecks[0]["name"]) + " a"; l._refresh(); await _frames(2)
	check(not l.preview_refit.is_visible_in_tree() and l.change.icon == null and l.change.tooltip_text == "" and l.change.text == "Change" and l.line.get_line_count() == 1, "extra-long Chorus name falls back to 2C")
	l.wrecks[0]["name"] = "The Unfinished"; l._refresh(); await _frames(2)
	check(l.preview_refit.is_visible_in_tree() and l.change.icon == null and l.change.tooltip_text == "" and l.line.get_line_count() == 1, "shortening Chorus name restores 2A")
	await _win(2, {"wrecks": [[null, 44.0, null]]})
	check(not ui._wreck_ledger.preview_refit.is_visible_in_tree() and ui._wreck_ledger.change.icon == null, "cash-only wreck hides PreviewRefit")
	await _win(2, {"fac": "hullbreakers", "wreck_fac": "hullbreakers", "tpl": "c_reaver", "wrecks": [[null, 31.0, true]]})
	ui._find(C.modal_d["acts"], "takeSalvage", "0:cred")[2] = 0; ui.render(); await _frames()
	check(ui._wreck_ledger.options(0) == ["tow"] and not ui._wreck_ledger.preview_refit.is_visible_in_tree() and ui._wreck_ledger.change.icon == null, "tow-only wreck hides PreviewRefit")
	await _win(2, {"wrecks": [["crystal", 60.0, null]]})
	ui._find(C.modal_d["acts"], "takeSalvage", "0:mod")[2] = 0; ui.render(); await _frames()
	check(not ("mod" in ui._wreck_ledger.options(0)) and not ui._wreck_ledger.preview_refit.is_visible_in_tree() and ui._wreck_ledger.change.icon == null, "disabled refit hides PreviewRefit")


# ---------------------------------------------------------------- 4A: the prize cards
func _change() -> void:
	await _win(3, {"wrecks": [["crystal", 109.0, null]]})
	var l = ui._wreck_ledger
	var before := _state()
	check(l.rows.is_empty() and _words(l.find_child("WreckList", true, false)).is_empty(), "a single wreck has no wreck tabs")
	await _click(l.change)
	check(l.open and l.change.text == "Hide" and l.detail.is_visible_in_tree() and l.pick == "cred", "Change opens the cards and keeps the pick")
	var cards: Array = l.find_child("WreckChoices", true, false).get_children()
	check(cards.size() == 2 and cards[0].position.y == cards[1].position.y and cards[0].size.y == cards[1].size.y, "Keep and Scrap stand in one row")
	var keep := _words(cards[0])
	var scrap := _words(cards[1])
	check(keep[0] == "Keep " + l.T3.title_case(C.modName("crystal")) and keep.has(C.MODULES.crystal.d), "Keep names the refit and its effect: %s" % str(keep))
	check(scrap[0] == "Scrap The Unfinished" and scrap.has("+109") and scrap.has("cr") and scrap.any(func(t): return t.begins_with("Wreck scrap: ") and t.ends_with(" hull yield")), "Scrap labels the pay as the wreck's hull yield: %s" % str(scrap))
	check(not keep.any(func(t): return t == "cr" or t.contains("109") or t.to_lower().contains("credit")), "the refit shows no price")
	check(_words(l.detail)[0] == "SALVAGE PRIZE (1 CHOICE FROM THE UNFINISHED)", "the heading says one choice: " + _words(l.detail)[0])
	# One click on a ship picks the refit and its place.
	var fits: Array = l.fit_ships("crystal")
	check(l.dest_cards.size() == fits.size() + 1 and not fits.is_empty(), "the Hold and every ship that can mount it")
	var uid: String = fits[0].uid
	await _click(l.dest_cards[uid])
	check(l.pick == "mod" and l.dest == uid and _go() == "Fit on " + fits[0].name and _words(l.line) == ["SALVAGE REFIT:", l.T3.title_case(C.modName("crystal")), "for " + fits[0].name], "a ship pill picks the refit and the ship in one click")
	await _click(l.dest_cards[""])
	check(l.pick == "mod" and l.dest == "" and _go() == "Send to Hold" and _words(l.line) == ["SALVAGE REFIT:", l.T3.title_case(C.modName("crystal"))], "the Hold pill does the same")
	await _click(cards[1])
	check(l.pick == "cred" and _go() == "Continue", "the Scrap card takes the pick back")
	await _click(cards[0])
	check(l.pick == "mod" and l.said.text == "Fleet purse: %s cr" % C.numstr(C.RUN.credits), "keeping the refit pays nothing")
	await _click(l.change)
	check(not l.detail.is_visible_in_tree() and l.pick == "mod" and _go() == "Send to Hold", "Hide folds the cards and keeps the pick on the line")
	check(_state() == before, "every pick is a preview")
	await _key(KEY_F)
	check(l.dest != "" and _words(l.line).back() == "for " + C._ship(l.dest).name, "F picks the next ship and the line names it")
	var ship: Dictionary = C._ship(l.dest)
	var purse: float = C.RUN.credits
	await _click(l.confirm)
	check(ship.mods == ["crystal"] and C.RUN.inventory.is_empty() and C.RUN.credits == purse, "the button fits the refit on that ship and pays no scrap")


func _wreck_picks() -> void:
	await _win(3, {"wrecks": [["chaser", 31.0, null], ["chaser", 52.0, null], [null, 44.0, null]]})
	var l = ui._wreck_ledger
	var before := _state()
	await _key(KEY_1)
	check(l.selected == 0 and l.open and l.pick == "cred" and _words(l.line)[0] == "SCRAP", "a digit opens that wreck, and only the default says AUTO")
	l.send_to(l.dest_cards.keys()[1])
	var place: String = l.dest
	await _click(l.rows[1])
	check(l.selected == 1 and l.pick == "mod" and l.dest == place, "the same refit on another wreck keeps its ship")
	await _click(l.rows[2])
	check(l.selected == 2 and l.pick == "cred" and l.options(2) == ["cred"], "a wreck without a refit falls back to scrap")
	check(l.find_child("WreckChoices", true, false).get_child_count() == 1, "and shows one card")
	await _click(l.rows[1])
	check(l.pick == "cred" and _words(l.line)[0] == "AUTO-SCRAP", "back on the richest wreck")
	for code in [KEY_4, KEY_9]:
		await _key(code)
		check(l.selected == 1 and _state() == before, "a digit without a wreck does nothing")
	await _key(KEY_R)
	check(l.pick == "mod", "R keeps")
	await _key(KEY_C)
	check(l.pick == "cred" and l.confirm.has_focus() and _state() == before, "C scraps, and the button keeps the focus")
	l.confirm.release_focus()
	l.change.grab_focus()
	var seen := {}
	for i in 14:
		await _key(KEY_TAB)
		var at := root.gui_get_focus_owner()
		if at != null: seen[at.name] = true
	check(seen.has("Pick_mod") and seen.has("Pick_cred") and seen.has("ConfirmSalvage") and seen.has("Wreck1"), "Tab reaches the chips, the cards and the button: %s" % str(seen.keys()))
	check(l.pick == "cred" and _state() == before, "Tab picks nothing")


func _tow() -> void:
	var ask := {"fac": "hullbreakers", "wreck_fac": "hullbreakers", "tpl": "c_reaver", "wrecks": [["prow", 31.0, true]]}
	await _win(2, ask)
	var l = ui._wreck_ledger
	check(l.options(0) == ["mod", "cred", "tow"] and l.pick == "cred", "a tow is offered and never the default")
	await _click(l.change)
	await _click(l.find_child("Pick_tow", true, false))
	check(l.pick == "tow" and _go() == "Tow It Home" and _words(l.line) == ["TOW", "The Unfinished", "35% hull"], "the Tow card picks the tow: %s" % str(_words(l.line)))
	var gauge: Control = l.consequence.find_child("CpGauge", true, false)
	check(gauge != null and is_equal_approx(gauge.get_meta("t3_fill", -1.0), (C.fleetCP() + C.HULLS.c_reaver.cp) / C.commandCap()), "the gauge shows the fleet with it")
	var purse: float = C.RUN.credits
	await _key(KEY_ENTER)
	check(C.RUN.fleet.size() == 3 and C.RUN.fleet[2].tpl == "c_reaver" and C.RUN.credits == purse and C.RUN.inventory.is_empty(), "the tow joins the fleet and pays nothing else")
	ask.room = 0
	await _win(2, ask)
	l = ui._wreck_ledger
	check(l.options(0) == ["mod", "cred"] and not l.choose("tow") and l.pick == "cred", "no command points, no tow")
	await _key(KEY_T)
	check(l.pick == "cred", "T cannot pick it either")
	await _click(l.change)
	check(_words(l.detail).has("No command points left to tow this wreck.") and l.find_child("Pick_tow", true, false) == null, "the open cards say why")


func _chorus() -> void:
	await _win(3, {"fac": "chorus", "wrecks": [["regen", 38.0, null], [null, 20.0, null]]})
	var l = ui._wreck_ledger
	var bio: float = C.RUN.bio
	var credits: float = C.RUN.credits
	check(_words(l.line) == ["AUTO-DIGEST", "The Unfinished", "+38", "biomass", "Biomass", C.numstr(bio), C.numstr(bio + 38)], "the Chorus digests for biomass: %s" % str(_words(l.line)))
	check(l.said.text == "Fleet purse: %s biomass" % C.numstr(bio + 38) and _words(_find("VictoryPay")).back() == "biomass", "one purse on the whole card")
	await _click(l.change)
	var digest := _words(l.find_child("Pick_cred", true, false))
	check(digest[0] == "Digest The Unfinished" and digest[1] == "Wreck biomass: Frigate hull yield", "the card says Digest and names the biomass: %s" % str(digest))
	check(not _words(ui.modal_box).any(func(t): return t.to_lower().contains("credit") or t == "cr"), "no credits on a Chorus card")
	await _click(l.confirm)
	check(C.RUN.bio == bio + 38 and C.RUN.credits == credits, "biomass is paid, credits are not")


func _edges() -> void:
	# No wreck, and a win whose only wreck is scrap: the campaign pays that itself.
	await _win(3)
	check(_find("WreckLedger") == null and ui._wreck_ledger == null, "no wreck, no salvage line")
	var next: Array = ui.modal_box.find_children("*", "Button", true, false).filter(func(b): return b.is_visible_in_tree() and b.has_focus())
	check(next.size() == 1, "the finish button has the focus")
	# A wreck of no known class still reads as one clean label.
	await _win(1, {"wrecks": [["chaser", 31.0, null]], "tpl": ""})
	ui._wreck_ledger.change.pressed.emit()
	check(_words(ui._wreck_ledger.find_child("Pick_cred", true, false))[1] == "Wreck scrap: hull yield", "no class, no gap in the label")
	# Nobody can mount it: the refit still goes to a hold that has no limit in the rules.
	await _win(3, {"wrecks": [["crystal", 60.0, null]], "mods": ["chaser", "relay"], "hold": ["chaser", "chaser", "relay", "relay", "crystal", "crystal", "crystal", "crystal"]})
	var l = ui._wreck_ledger
	await _click(l.change)
	check(l.fit_ships("crystal").is_empty() and l.dest_cards.is_empty(), "no ship pills when no ship can mount it")
	await _click(l.find_child("Pick_mod", true, false))
	check(_words(l.consequence).has("No free refit slot in the fleet now") and _go() == "Send to Hold", "the card says why, and the Hold takes it")
	check(_words(l.consequence.find_child("ConsequenceTop", true, false)) == ["Hold", "8", "9"], "the Hold count rises by one")
	await _click(l.confirm)
	check(C.RUN.inventory.size() == 9 and C.RUN.inventory.count("crystal") == 5, "the ninth refit is kept")


func _resume() -> void:
	await _win(3, {"boons": BOONS, "wrecks": [["chaser", 31.0, null], ["relay", 52.0, null]]})
	var strip := _words(_find("BuildStrip"))
	var line := _words(ui._wreck_ledger.line)
	ui._wreck_ledger.select(0)
	ui._wreck_ledger.choose("mod")
	C.saveRun()
	var saved := C.save_text()
	C.RUN = null
	C.load_save_text(saved)
	C.act("continueRun")
	var before := _state()
	await _frames()
	var l = ui._wreck_ledger
	check(l != null and l.selected == 1 and l.pick == "cred" and not l.open and _words(l.line) == line, "Continue opens on the same default")
	check(_find("BuildStrip") != null and _words(_find("BuildStrip")) == strip and _state() == before, "with the same build strip, and writes nothing")
	var purse: float = C.RUN.credits
	await _key(KEY_ENTER)
	check(C.RUN.credits == purse + 52, "and still pays once")


# ---------------------------------------------------------------- a lost battle, and what a closed card leaves
# Defeat counts the build too. Every lineage skill that acted stays on its face, however many protocols fired.
func _defeat() -> void:
	var trees := {"vex:A:0:0": 4, "vex:B:0:0": 2, "vex:C:0:0": 1, "vex:A:1:0": 0}
	var skills := []
	for key in trees.keys().slice(0, 3): skills.append_array([ui._tree_name(key), "x%d" % trees[key]])
	var top := [C.BOONS.s_arc.n, "x6", C.BOONS.e_chain.n, "x3", C.BOONS.d_hunter.n, "x2"]
	for row in [[{}, skills], [BOONS, top + skills], [{"s_arc": 6}, top.slice(0, 2) + skills]]:
		await _win(3, {"defeat": true, "boons": row[0], "trees": trees})
		var strip := _find("BuildStrip")
		check(C.modal_d.kind == "defeat_report" and strip != null and strip.is_visible_in_tree(), "Defeat shows the build strip: %s" % str(row[0]))
		if strip == null: continue
		check(_words(strip) == ["YOUR BUILD"] + row[1], "Defeat counts every lineage skill beside the protocols: %s" % str(_words(strip)))
		for key in trees: check(strip.tooltip_text.contains("%s: " % ui._tree_name(key)) == (trees[key] > 0), "the hover lists a skill only when it acted: " + key)
		check(_find("SpotlightReport") != null and strip.get_global_rect().end.y <= _find("SpotlightReport").global_position.y, "the report follows the strip")
	await _win(3, {"defeat": true, "trees": {"vex:A:0:0": 0}})
	check(C.modal_d.kind == "defeat_report" and _find("BuildStrip") == null, "a skill that never acted makes no strip")
	# Every admiral's whole tree beside 3 protocols: each skill and its count is on the face, and the card still fits its screen.
	var i := 0
	for id in C.LINEAGE_TREES:
		var tree: Dictionary = C.LINEAGE_TREES[id]
		var all := {}
		for branch in tree.branches:
			for tier in tree.branches[branch].tiers.size(): all["%s:%s:%d:%d" % [id, branch, tier, i % 2]] = all.size() + 1
		for cap in tree.capstones.size(): all["%s:cap:%d" % [id, cap]] = all.size() + 1
		root.size = SIZES[i % 2]
		Scale.set_player([1.0, 1.0, 1.3, 1.3, 1.15][i % 5])
		ui._rescale()
		await _win(3, {"defeat": true, "boons": BOONS, "trees": all})
		var strip := _find("BuildStrip")
		var face := _words(strip) if strip != null else []
		for key in all:
			var at := face.find(ui._tree_name(key))
			check(at > 0 and face[at + 1] == "x%d" % all[key], "%s: Defeat shows %s x%d: %s" % [id, ui._tree_name(key), all[key], str(face)])
		check(all.size() >= 6 and face.size() == 7 + 2 * all.size(), "%s: 3 protocols and every skill, once each" % id)
		_whole("Defeat, %s at %.2f, %s" % [root.size, Scale.player, id])
		i += 1
	check(i >= 24, "every lineage tree came up (%d)" % i)
	root.size = SIZES[0]
	Scale.set_player(1.0)
	ui._rescale()


# Every node a card makes is in the tree or freed. Each card opens, redraws 3 times and closes, and the loose nodes stay level.
func _no_orphans() -> void:
	var skills := {"vex:A:0:0": 2}
	var cards := {
		"3 captains at the top rank": [3, {"xp": [290, 290, 290], "mine": [2, 0, 1]}],
		"Defeat": [3, {"defeat": true, "xp": [290, 95, 170], "boons": BOONS, "trees": skills}],
		"a quiet Defeat": [2, {"defeat": true}],
		"salvage": [3, {"boons": BOONS, "lost": 1, "wrecks": [["crystal", 60.0, null], [null, 44.0, null]]}],
		"a tow": [2, {"fac": "hullbreakers", "wreck_fac": "hullbreakers", "tpl": "c_reaver", "wrecks": [["prow", 31.0, true]]}],
	}
	for id in cards:
		var was := _orphans()
		await _win(cards[id][0], cards[id][1])
		check(_orphans() == was, "%s opens with no loose node: %s" % [id, str(_orphan_kinds())])
		for i in 3:
			var old := _find("CampaignDialog").get_instance_id()
			if ui._wreck_ledger != null and cards[id][1].has("wrecks"): ui._wreck_ledger.choose(ui._wreck_ledger.options(0).back())
			ui._dirty = true
			await _frames()
			check(_find("CampaignDialog").get_instance_id() != old, id + " is drawn again")
			check(_orphans() == was, "%s, redraw %d, leaves no loose node: %s" % [id, i + 1, str(_orphan_kinds())])
		C.modal_d = null
		ui._dirty = true
		await _frames()
		check(_find("CampaignDialog") == null and _orphans() == was, "%s closes and leaves no loose node" % id)


# ---------------------------------------------------------------- the whole card on one screen
func _fits() -> void:
	var cards := [
		[3, {"kills": 2}],
		[3, {"kind": "boss", "boons": BOONS, "xp": [290, 95, 170], "mine": [3, 1, 0], "wrecks": [["crystal", 109.0, null]], "rw": {"k": "boon", "p": "storm"}}],
		[6, {"boons": BOONS, "wrecks": [["chaser", 31.0, null], ["relay", 52.0, null], [null, 44.0, null]]}],
		[2, {"fac": "hullbreakers", "wreck_fac": "hullbreakers", "tpl": "c_reaver", "wrecks": [["prow", 31.0, true], ["prow", 20.0, true], ["chaser", 25.0, true]], "trees": {"vex:A:0:0": 2}}],
		[2, {"fac": "hullbreakers", "wreck_fac": "hullbreakers", "tpl": "c_reaver", "wrecks": [["prow", 31.0, true]], "room": 0}],
		[10, {"fac": "chorus", "boons": BOONS, "lost": 1, "wrecks": [["regen", 38.0, null], ["regen", 20.0, null], [null, 44.0, null]]}],
	]
	for window: Vector2i in SIZES:
		for scale_k: float in SCALES:
			root.size = window
			Scale.set_player(scale_k)
			ui._rescale()
			for card in cards:
				await _win(card[0], card[1])
				var tag := "%s at %.1f, %d ships" % [window, scale_k, card[0]]
				_whole(tag + ", shut")
				var l = ui._wreck_ledger
				if l == null: continue
				l.change.pressed.emit()
				for i in l.wrecks.size():
					l.select(i)
					for kind in l.options(i):
						l.choose(kind)
						await _frames(3)
						_whole("%s, wreck %d %s" % [tag, i + 1, kind])
	root.size = SIZES[0]
	Scale.set_player(1.0)
	ui._rescale()


# Property test: whatever a real win leaves (any faction, 1 to 12 ships, the longest names the tables hold, losses, any refit
# on any wreck), the whole card stays on one screen, shut and with each prize open.
func _real_names() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4864
	var font := GS.sheet_name()
	var longest := {}
	for fac in C.RUN_FACTIONS + ["meridian"]:
		var names: Array = C.SHIP_NAMES.duplicate() if fac == "sunward" else C.or_(C.FNAMES.get(fac), []) + C.or_(C.MORE_SHIP_NAMES.get(fac), [])
		if names.is_empty(): names = C.SHIP_NAMES.duplicate()
		names.sort_custom(func(a, b): return font.get_string_size(a).x > font.get_string_size(b).x)
		longest[fac] = names
	var seen := {}
	for i in ROUNDS:
		root.size = SIZES[i % 2]
		Scale.set_player([1.3, 1.0, 1.15, 1.3][rng.randi_range(0, 3)])
		ui._rescale()
		var fac: String = C.RUN_FACTIONS[i % C.RUN_FACTIONS.size()]
		var n := rng.randi_range(1, 12)
		var tow := fac == "hullbreakers"
		var wrecks := []
		for j in rng.randi_range(1, 3):
			wrecks.append([C.MODULES.keys()[rng.randi_range(0, C.MODULES.size() - 1)] if j == 0 or rng.randi_range(0, 1) else null, float(rng.randi_range(20, 130)), true if tow else null])
		var opt := {"fac": fac, "names": longest[fac].slice(0, n), "wreck_names": longest["hullbreakers" if tow else "meridian"].slice(0, 3),
			"boons": BOONS, "xp": [290, 95, 170], "wrecks": wrecks, "room": rng.randi_range(0, 6)}
		if tow: opt.merge({"wreck_fac": "hullbreakers", "tpl": "c_reaver"})
		if n > 1 and rng.randi_range(0, 1): opt.lost = rng.randi_range(1, mini(3, n - 1))
		await _win(n, opt)
		var tag := "round %d, %s at %.2f, %s, %d ships%s" % [i, root.size, Scale.player, fac, n, ", %d lost" % opt.lost if opt.has("lost") else ""]
		_whole(tag + ", shut")
		seen["n%d" % n] = true
		seen[fac] = true
		var l = ui._wreck_ledger
		l.change.pressed.emit()
		for j in l.wrecks.size():
			l.select(j)
			for kind in l.options(j):
				l.choose(kind)
				await _frames(3)
				seen[kind] = true
				_whole("%s, %s %s" % [tag, wrecks[j][0], kind])
	check(range(1, 13).all(func(n): return seen.has("n%d" % n)) and C.RUN_FACTIONS.all(func(f): return seen.has(f)) and seen.has("tow"), "every fleet size, faction and prize came up: %s" % str(seen.keys()))
	root.size = SIZES[0]
	Scale.set_player(1.0)
	ui._rescale()


# The page inside its window, the window inside the screen, every word whole, readable and clear of the others.
func _whole(tag: String) -> void:
	var sc: ScrollContainer = ui._modal_scroll
	var page := sc.get_child(0) as Control
	check(page.get_combined_minimum_size().y <= sc.size.y + 0.5 and not sc.get_v_scroll_bar().visible, "%s: no scroll (%d in %d)" % [tag, page.get_combined_minimum_size().y, sc.size.y])
	var dialog := _find("CampaignDialog").get_global_rect()
	check(root.get_visible_rect().encloses(dialog), "%s: the dialog is on screen %s" % [tag, dialog])
	check(_find("UnlockTrack") == null, tag + ": no unlock track")
	var spots := []
	for l: Control in _find("CampaignDialog").find_children("*", "Label", true, false) + _find("CampaignDialog").find_children("*", "RichTextLabel", true, false):
		if not l.is_visible_in_tree(): continue
		var r := l.get_global_rect()
		var text: String = l.text if l is Label else l.get_parsed_text()
		check(dialog.encloses(r), tag + ": inside the dialog: " + text)
		if l is Label:
			check(l.get_theme_font_size("font_size") >= ui.px(17) and l.get_visible_line_count() == l.get_line_count() and l.size.x + 1 >= l.get_combined_minimum_size().x, tag + ": whole and readable: " + text)
		for other in spots: check(not r.grow(-1).intersects(other[0]), "%s: %s is clear of %s" % [tag, text, other[1]])
		spots.append([r.grow(-1), text])


func _shots(dir: String) -> void:
	if DisplayServer.get_name() == "headless":
		check(false, "pictures need a window")
		return
	DisplayServer.window_set_position(Vector2i(-6000, 0))
	for scale_k in SCALES:
		Scale.set_player(scale_k)
		ui._rescale()
		var at := "%d" % roundi(scale_k * 100)
		await _win(3, {"kind": "boss", "boons": BOONS, "xp": [290, 95, 170], "mine": [3, 1, 0], "wrecks": [["crystal", 109.0, null]], "rw": {"k": "boon", "p": "storm"}})
		await _shoot(dir, "one_wreck_" + at)
		ui._wreck_ledger.change.pressed.emit()
		await _shoot(dir, "one_wreck_open_" + at)
		await _win(6, {"boons": {"s_arc": 6}, "xp": [290, 95, 170], "wrecks": [["chaser", 31.0, null], ["relay", 52.0, null], [null, 44.0, null]]})
		await _shoot(dir, "three_wrecks_" + at)
		ui._wreck_ledger.rows[0].pressed.emit()
		ui._wreck_ledger.choose("mod")
		await _shoot(dir, "three_wrecks_open_" + at)
		await _win(2, {"fac": "hullbreakers", "wreck_fac": "hullbreakers", "tpl": "c_reaver", "wrecks": [["prow", 31.0, true]], "trees": {"vex:A:0:0": 2}})
		ui._wreck_ledger.choose("tow")
		await _shoot(dir, "tow_" + at)
		await _win(10, {"fac": "chorus", "wrecks": [["regen", 38.0, null]], "lost": 1})
		await _shoot(dir, "ten_" + at)
		await _win(3, {"defeat": true, "boons": BOONS, "trees": {"vex:A:0:0": 4, "vex:B:0:0": 2, "vex:cap:0": 1}})
		await _shoot(dir, "defeat_" + at)


func _shoot(dir: String, id: String) -> void:
	await create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	check(Picture.save_png(root.get_texture().get_image(), dir.path_join(id + ".png"), Picture.capture_stage()) == OK, "saved " + id)
