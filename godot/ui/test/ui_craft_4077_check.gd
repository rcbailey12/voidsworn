extends SceneTree
## Issue 4077: Pre-Playtest-5 UI craft cleanup regression check at 1.0x and 1.30x (1920x1080).
## Covers PR #4079 follow-up notes (a-d), Tier 3 Kit key_hint/enter/drawer fixes, Battle HUD Reduce Motion,
## Admiral Desk Run Options drawer, Campaign Map slide-overs & toasts, Debrief read-only bench recesses,
## and modal action verbs.
## Run: godot --headless --path godot --script res://ui/test/ui_craft_4077_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails := 0


class DeskUI extends CampaignUI:
	func _map() -> Control:
		return Control.new()


class Prefs extends Node:
	var settings := {"reduce_motion": true}


func _init() -> void:
	Guard.arm(self, "ui_craft_4077_check", 180.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


func _frames(n := 3) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	await _frames(2)
	await _check_kit_and_drawer()
	await _check_fit_action_rounding()
	await _check_verbs_help_and_hud_rm()
	await _check_campaign_ui_and_debrief()
	await _check_live_battle_verbs()
	UiScale.set_player(1.0)
	StaticCaches.clear_all()
	print("%s: ui_craft_4077_check (%d failures)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


func _check_kit_and_drawer() -> void:
	var stage := Control.new()
	stage.size = Vector2(1920, 1080)
	root.add_child(stage)
	for k in [1.0, 1.3]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", T3.px(12, k))
		stage.add_child(row)
		var h1 := T3.key_hint("Esc", "Back", k)
		var h2 := T3.key_hint("C", "Compare", k)
		row.add_child(h1)
		row.add_child(h2)
		await _frames(3)
		for h in [h1, h2]:
			var inner := h.get_node("Hint") as Control
			var cap := h.find_child("T3Keycap", true, false) as Control
			var words := h.find_child("Words", true, false) as Label
			check(h.size.x >= inner.get_combined_minimum_size().x - 0.5
				and h.get_global_rect().grow(1.0).encloses(cap.get_global_rect())
				and h.get_global_rect().grow(1.0).encloses(words.get_global_rect()),
				"kit k=%.1f %s sizes cleanly to fit keycap and words (%.1f vs %.1f)" % [k, h.name, h.size.x, inner.get_combined_minimum_size().x])
		check(not h1.get_global_rect().grow(-0.5).intersects(h2.get_global_rect().grow(-0.5)),
			"kit k=%.1f adjacent key_hints do not overlap" % k)
		row.queue_free()
	# Scan tween cleanup on interrupted enter
	var p := PanelContainer.new()
	T3.frame(p, T3.UTILITY, 1.0)
	p.position = Vector2(100, 100)
	p.size = Vector2(240, 140)
	stage.add_child(p)
	T3.enter(p, 1.0, false)
	var scan = p.get_meta("t3_scan") if p.has_meta("t3_scan") else null
	check(scan != null and is_instance_valid(scan) and scan.has_meta("t3_scan_tween"), "kit enter binds t3_scan_tween to scan node")
	T3.leave(p, 1.0, true, true)
	await _frames(2)
	check(not is_instance_valid(p) and not is_instance_valid(scan), "interrupting enter with leave frees panel and scan cleanly")
	# Kit.drawer Reduce Motion instant snap and same-frame close without errors
	var dr_rm := Kit.drawer(stage, 1.0, 480.0, true, true)
	check(dr_rm.get_meta("t3_state", &"") == &"entered" and is_equal_approx(dr_rm.offset_right, 0.0),
		"drawer with Reduce Motion snaps immediately with no slide")
	dr_rm.queue_free()
	var dr_close := Kit.drawer(stage, 1.0, 480.0, true, false)
	dr_close.queue_free()
	await _frames(3)
	check(not is_instance_valid(dr_close), "drawer closed on same frame exits cleanly with no freed-capture error")
	stage.queue_free()
	await _frames(2)


func _check_fit_action_rounding() -> void:
	var h := HUD.new()
	root.add_child(h)
	await _frames(2)
	var f_name: Font = h.ledger.f_name
	for sc in [0.9, 1.0, 1.15, 1.25, 1.3]:
		h.ledger.k = sc
		h.target_card.set_scale_k(sc)
		for fs in range(int(Ledger.ACTION_FS_MIN), int(Ledger.ACTION_FS) + 1):
			var fp: int = Ledger.font_px(float(fs), sc)
			check(fp == int(h.ledger.px(float(fs))) and fp == int(h.target_card.px(float(fs))),
				"fit_action rounding parity at k=%.2f fs=%d (%d)" % [sc, fs, fp])
		var probe := "FIRE THE OATH LANCE"
		var exact_w := f_name.get_string_size(probe, HORIZONTAL_ALIGNMENT_LEFT, -1, Ledger.font_px(25.0, sc)).x
		var fit := Ledger.fit_action(probe, exact_w, f_name, sc)
		var drawn_w: float = h.ledger._width(fit.t, f_name, float(fit.fs))
		check(drawn_w <= exact_w + 0.01,
			"fit_action at k=%.2f matches drawn width exactly (%.2f <= %.2f)" % [sc, drawn_w, exact_w])
	h.queue_free()
	await _frames(2)


func _check_verbs_help_and_hud_rm() -> void:
	check(TargetCard.click_phrase("Reopen") == "Click to reopen"
		and TargetCard.click_phrase("Ram") == "Click to ram"
		and TargetCard.click_phrase("Board") == "Click to board"
		and TargetCard.click_phrase("Strike") == "Click to strike"
		and TargetCard.click_phrase("Guard") == "Click to guard",
		"TargetCard.click_phrase renders Reopen, Ram, Board, Strike and Guard cleanly")
	var h := HUD.new()
	root.add_child(h)
	await _frames(2)
	var kt := h.keys_text(false)
	check(kt.contains("click a closed aimed enemy to reopen it") and kt.contains("close card, then clear plan"),
		"HUD keys_text documents reopening a closed aimed enemy and layered Esc")
	# Reduce Motion on HUD banner and toast
	h.comms_still = true
	h.banner("ROUND 2", HUD.BONE, 0.5)
	h._process(0.016)
	check(is_equal_approx(h.banner_lbl.modulate.a, 1.0), "Reduce Motion: battle banner snaps to full alpha without fading")
	h.toast("Hull braced.")
	h._process(0.016)
	check(is_equal_approx(h.toast_lbl.modulate.a, 1.0), "Reduce Motion: battle toast snaps to full alpha without fading")
	# Hover readout for closed aimed enemy ("Reopen")
	h.set_hover_ship({"id": "e0", "name": "Raider", "side": "enemy", "hunter": false, "hp": 20.0, "maxHp": 26.0,
		"shp": 6.0, "shMax": 9.0, "best_hit": 78, "no_shot": "", "verb": "Reopen"}, Vector2(960, 420))
	var segs: Array = h.target_card._hover_segments()
	check(segs.any(func(sg): return sg.t == "Click to reopen" and sg.col == TargetCard.EMBER),
		"hover readout for closed aimed enemy shows Click to reopen in ember")
	h.queue_free()
	await _frames(2)
	# Help copy check
	var help_all := ""
	for entry in CampaignUI.HELP:
		help_all += str(entry[1]) + "\n"
	check(not help_all.contains("closes its card without firing")
		and help_all.contains("reopen its card")
		and help_all.contains("PROW, MID, or ENG")
		and not help_all.contains("Any, Weapons, Midship or Engines"),
		"CampaignUI.HELP removes pre-#4079 contradictions and old section labels")


func _check_campaign_ui_and_debrief() -> void:
	var prefs := Prefs.new()
	prefs.name = "Main"
	root.add_child(prefs)
	var c := Campaign.new()
	check(c.load_tables() == "", "campaign tables load")
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.playtest_default = true
	var host := Node.new()
	root.add_child(host)
	var ui := DeskUI.new()
	ui.use_3d_map = false
	host.add_child(ui)
	ui.bind(c)
	await _frames(3)
	# 1. Run options drawer at 1.0x and 1.30x
	c.act("newRunScreen")
	await _frames(3)
	for sc in [1.0, 1.3]:
		UiScale.set_player(sc)
		ui._rescale()
		ui.desk_opts_open = true
		ui.render()
		await _frames(5)
		var dr: PanelContainer = ui.page_box.find_child("RunOptionsDrawer", true, false)
		var esc_hint: Button = dr.find_child("KeyHint_Esc", true, false) if dr != null else null
		var done_btn: Button = null
		if dr != null:
			for b in dr.find_children("*", "Button", true, false):
				if (b as Button).text == "Done":
					done_btn = b
		check(dr != null and dr.get_meta("t3_style", &"") == T3.UTILITY
			and esc_hint != null and done_btn != null
			and root.get_visible_rect().grow(1.0).encloses(dr.get_global_rect())
			and not esc_hint.get_global_rect().intersects(done_btn.get_global_rect()),
			"RunOptionsDrawer at %.1fx uses T3 utility frame with Esc Back and Done clear of each other" % sc)
		ui.close_run_options(false)
		await _frames(3)
	# 2. Campaign _toast burst under Reduce Motion
	for i in 5:
		ui._toast("Toast check %d" % i)
	await _frames(2)
	check(ui.toast_box.get_child_count() <= 3, "Campaign _toast caps at 3 visible strips and handles burst cleanly")
	var _btn_words := func(scope: Node) -> Array:
		var out := []
		for b in scope.find_children("*", "Button", true, false):
			var txt := (b as Button).text.strip_edges()
			if txt != "":
				out.append(txt)
			for l in b.find_children("*", "Label", true, false):
				var lt := (l as Label).text.strip_edges()
				if lt != "":
					out.append(lt)
		return out
	# 3. Modal verbs: lineagePick & prize
	UiScale.set_player(1.0)
	ui._rescale()
	c.show_modal("lineagePick", {"n": "Iron Line", "d": "Test skill.", "key": "vex:A:0:0"}, [["closeModal", "", 1], ["confirmLineage", "vex:A:0:0", 1]])
	ui.render()
	await _frames(3)
	var lin_btns: Array = _btn_words.call(ui.modal_box)
	check("RECORD SKILL" in lin_btns and not ("CONFIRM CHOICE" in lin_btns),
		"lineagePick primary button says RECORD SKILL (%s)" % str(lin_btns))
	c.newRun("vex", "sunward")
	var prize := {"tpl": "c_raider", "name": "RVD Plain", "cp": 1, "hpf": 0.7, "wk": ["autocannon"], "ab": null, "regen": 0, "sh": 8}
	c.RUN["reward"] = {"kind": "elite", "stage": "prize", "prizes": [prize], "prizeSel": ["add"], "wrecks": []}
	c.resumeReward()
	ui.render()
	await _frames(3)
	var prz_btns: Array = _btn_words.call(ui.modal_box)
	check("CONFIRM PRIZE" in prz_btns and not ("CONFIRM" in prz_btns),
		"prize primary button says CONFIRM PRIZE (%s)" % str(prz_btns))
	c.close_modal()
	# 4. Debrief bench cards use T3 recess and clickable portraits have pointing hand cursor
	for sc in [1.0, 1.3]:
		UiScale.set_player(sc)
		ui._rescale()
		c.rng.rnd_seed(4077)
		c.newRun("vex", "sunward")
		c.RUN["stats"] = {"battles": 3, "elites": 1, "bosses": 0, "kills": 9, "lost": 1}
		c.endRun(false, false)
		ui.render()
		await _frames(5)
		var L = ui.debrief
		var all_recess: bool = not L.cards.is_empty() and L.cards.all(func(card):
			var sb = card.get_theme_stylebox("panel")
			return card.get_meta("t3_style", &"") == &"recess" and sb is StyleBoxTexture and sb.texture == T3.art_texture("t3_recess", L.k))
		check(all_recess, "Debrief %.1fx: read-only bench cards wear T3 recess art (never clickable button art)" % sc)
		var adm_port: Control = L.find_child("DebriefAdmiral", true, false)
		check(adm_port != null and adm_port.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND
			and L.ship_portrait != null and L.ship_portrait.mouse_default_cursor_shape == Control.CURSOR_POINTING_HAND,
			"Debrief %.1fx: clickable admiral and flagship portraits show pointing hand cursor" % sc)
	host.queue_free()
	prefs.queue_free()
	await _frames(3)


func _battle_idle(b) -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player" \
		and not b._threat_busy


func _wait_idle(b, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	var stable := 0
	while stable < 6 and Time.get_ticks_msec() - t0 < ms:
		await process_frame
		stable = stable + 1 if _battle_idle(b) else 0


func _check_live_battle_verbs() -> void:
	var b = BattleScene.instantiate()
	b.tips_off = true
	b.external = true
	root.add_child(b)
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	await _wait_idle(b, 120000)
	check(_battle_idle(b), "live battle: reached player turn")
	if not _battle_idle(b):
		b.free()
		return
	b._end_opening()
	b._sync_ask()
	await _frames(2)
	await _wait_idle(b, 10000)
	b.cine = "off"
	b.follow = false
	var rules = b.api.R
	var shooter: Dictionary = rules.caps("player")[0]
	var foe: Dictionary = rules.caps("enemy")[0]
	rules.B["terrain"].clear()
	var dir: Array = rules.DIRS[int(shooter["facing"])]
	foe["q"] = int(shooter["q"]) + 3 * int(dir[0])
	foe["r"] = int(shooter["r"]) + 3 * int(dir[1])
	foe["hp"] = foe["maxHp"]
	b.V = b.api.view()
	b._index_view()
	b._sync(b.V)
	var sid := str(shooter["id"])
	var foe_id := str(foe["id"])
	b.select(sid, "roster")
	await _wait_idle(b, 10000)
	var before := JSON.stringify(b.api.view())
	# Aim enemy -> pins card, verb is Fire
	b.hover = Vector2i(int(foe["q"]), int(foe["r"]))
	b._on_click()
	await _wait_idle(b, 5000)
	check(b._pinned_uid == foe_id and b._fire_ready(foe_id) and b._click_verb(foe_id) == "Fire",
		"live reopen: first click aims and pins with verb Fire")
	# Esc closes card while keeping aim -> verb becomes Reopen
	b._on_key(KEY_ESCAPE)
	await _wait_idle(b, 5000)
	check(b._pinned_uid == "" and b._fire_ready(foe_id)
		and b._click_verb(foe_id) == "Reopen"
		and str(b._hover_ship_info(foe_id).get("verb", "")) == "Reopen"
		and TargetCard.click_phrase(b._click_verb(foe_id)) == "Click to reopen",
		"live reopen: closed aimed enemy reports Reopen / Click to reopen")
	# Clicking closed aimed enemy reopens card without firing (rules unchanged)
	b.hover = Vector2i(int(foe["q"]), int(foe["r"]))
	b._on_click()
	await _wait_idle(b, 5000)
	check(b._pinned_uid == foe_id and b._fire_ready(foe_id) and b._click_verb(foe_id) == "Fire"
		and JSON.stringify(b.api.view()) == before,
		"live reopen: clicking closed aimed enemy reopens card without firing and restores Fire verb")
	# Clear plan, test ram mode verb and wing_sel verb
	b._on_key(KEY_ESCAPE)
	b._on_key(KEY_ESCAPE)
	await _wait_idle(b, 5000)
	var rm = b._ui(sid).get("ram")
	if rm is Dictionary:
		b.mode = "ram"
		check(b._click_verb(str(rm["target"])) == "Ram", "live ram: _click_verb reports Ram on ram target")
		b.mode = ""
	else:
		# Move foe dead ahead 2 hexes to verify ram verb when offered
		foe["q"] = int(shooter["q"]) + 2 * int(dir[0])
		foe["r"] = int(shooter["r"]) + 2 * int(dir[1])
		b.V = b.api.view(); b._index_view(); b._sync(b.V)
		b._ui_cache.clear()
		var rm2 = b._ui(sid).get("ram")
		if rm2 is Dictionary:
			b.mode = "ram"
			check(b._click_verb(str(rm2["target"])) == "Ram", "live ram: _click_verb reports Ram on dead-ahead ram target")
			b.mode = ""
	# Wing order hover verbs
	b.wing_sel = "wing_test"
	check(b._click_verb(foe_id) == "Strike" and b._click_verb(sid) == "Guard",
		"live wing_sel: _click_verb reports Strike on enemy and Guard on friendly")
	b.wing_sel = ""
	b.free()
	await _frames(2)
