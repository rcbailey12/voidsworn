extends SceneTree
## Issue 4077: Pre-Playtest-5 UI craft cleanup regression check at 1.0x and 1.30x (1080p and 1440p).
## Covers PR #4079 follow-up notes (a-d), Tier 3 Kit key_hint/enter/drawer fixes, Battle HUD Reduce Motion,
## Admiral Desk Run Options drawer, Campaign Map slide-overs & toasts, Debrief read-only bench recesses,
## and modal action verbs.
## Run: godot --headless --path godot --script res://ui/test/ui_craft_4077_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const LABELS := ["Fire", "Fire 2 Guns", "Fire 12 Guns", "Move and Fire", "Turn and Fire", "Burn and Fire", "Move Here",
	"Fire Oath Lance", "Fire Heavy Plasma Siege Lance Mark Two"]

var fails := 0


class DeskUI extends CampaignUI:
	func _map() -> Control:
		return Control.new()


class AwardStory extends Node:
	const TITLE := "Medal: Defender of every crossing in the outer reaches of the Hollow Sun"

	func distinctions(_run) -> Array:
		return [TITLE + ". Hold all the crossings."]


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
	root.content_scale_size = Vector2i.ZERO
	for viewport in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.size = viewport
		UiScale.set_player(1.0)
		await _frames(2)
		await _check_kit_and_drawer()
		await _check_fit_action_rounding()
		await _check_verbs_help_and_hud_rm()
		await _check_campaign_ui_and_debrief()
		for sc in [1.0, 1.3]:
			UiScale.set_player(sc)
			await _check_live()
	UiScale.set_player(1.0)
	StaticCaches.clear_all()
	print("%s: ui_craft_4077_check (%d failures)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


func _check_kit_and_drawer() -> void:
	var stage := Control.new()
	stage.size = Vector2(root.size)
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
		var choice := Button.new()
		row.add_child(choice)
		T3.value(choice, k)
		var wired := choice.draw.get_connections().size()
		T3.value(choice, k)
		check(wired > 0 and choice.draw.get_connections().size() == wired, "restyling a value preserves the original pointer and chevron hooks")
		row.queue_free()
		var panel_host := Control.new()
		var panel := Kit.drawer(panel_host, k, 480.0, true, false)
		stage.add_child(panel_host)
		await _frames(3)
		check(panel.has_meta("t3_state") and panel.get_meta("t3_state") in [&"entering", &"entered"], "pre-tree drawer enters after layout")
		panel_host.queue_free()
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
	check(dr_rm.has_meta("t3_state") and dr_rm.get_meta("t3_state") == &"entered" and is_equal_approx(dr_rm.offset_right, 0.0),
		"drawer with Reduce Motion snaps immediately with no slide")
	dr_rm.queue_free()
	var dr_close := Kit.drawer(stage, 1.0, 480.0, true, false)
	dr_close.queue_free()
	await _frames(3)
	check(not is_instance_valid(dr_close), "drawer closed on same frame exits cleanly with no freed-capture error")
	stage.queue_free()
	await _frames(2)


static func _rect(it: Dictionary) -> Rect2:
	return Rect2(float(it.x), float(it.y), float(it.w), float(it.h))


func _check_rounding(h) -> void:
	var agree := true
	var fits_ok := true
	var worst := ""
	var font: Font = h.ledger.f_med
	for ki in range(60, 221):
		var kk := ki / 100.0
		for fs in [17.0, 18.0, 19.0, 20.0, 21.0]:
			if Ledger.font_px(fs, kk) != int(roundf(fs * kk)):
				agree = false
		for label in LABELS:
			for room in [120.0, 180.5, 233.4, 260.0, 311.7, 400.0]:
				var rk := roundf(room * kk)
				var fit: Dictionary = Ledger.fit_action(label, rk, font, kk)
				# a size above the floor is a fit fit_action found; at the floor it may be the fallback the caller trims
				if str(fit.t) == label and float(fit.fs) > Ledger.ACTION_FS_MIN:
					var w := ceilf(font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, Ledger.font_px(float(fit.fs), kk)).x)
					if w > floorf(rk):
						fits_ok = false
						worst = "(%s at k=%.2f room %.0f: %.0f px)" % [label, kk, rk, w]
	check(agree, "rounding: font_px matches the drawn size at every scale from 0.6 to 2.2")
	check(fits_ok, "rounding: every label fit_action accepts measures inside its room in whole pixels %s" % worst)


# Issue 4128 (#007): the single consolidated Fire CTA lives in the bottom-right Orders deck (never duplicated on
# target_card). Across Normal (1.0), Larger (1.3) and the scale ends, its verb always stands whole and centred in the button (issue 4320: no key beside it).
func _check_card_verb(h) -> void:
	var tc = h.target_card
	var L = h.ledger
	var worst := 99999.0
	var tag := ""
	var no_dup := true
	var no_keys := true
	h.set_top(1, "Your turn (2 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)
	# Issue 4830: on the live deck the big hex wears one short verb and its hover the whole order.
	var short := ""
	for kk in [0.6, 0.9, 1.0, 1.17, 1.3, 1.6, 1.9]:   # past 1.92 its three groups no longer fit this window
		L.k = kk
		for label in ["Fire", "Fire 2 guns", "Move and fire", "Burn and fire", "Turn here", "Fire Heavy Plasma Siege Lance Mark Two"]:
			h.set_card({"name": "Unyielding Oath", "planned": true, "say": "",
				"buttons": [{"text": label + " (Enter)", "act": "confirm", "on": true, "primary": true},
					{"text": "Clear plan (Esc)", "act": "cancel", "on": true}]})
			L.layout()
			var big := Deck.big_hex(L)
			var word: Array = L.items.filter(func(it): return str(it.role) == "deck_word" and str(it.t) == ("Turn" if label == "Turn here" else "Fire"))
			if big.is_empty() or word.size() != 1 or not str(big.hit.tip).begins_with(label + " (Enter or Space)") or big.hit.act != "confirm" \
				or not Rect2(big.hit.r).grow(1.0).encloses(_rect(word[0])) or absf(_rect(word[0]).get_center().x - big.mark.c.x) > 1.5 or L.items.any(func(it): return str(it.role) == "key"):
				short = "%s at k=%.2f: %s" % [label, kk, big]
	check(short == "", "live deck: one short verb stands whole and centred under the big hex, with the whole order on its hover and no key (%s)" % short)
	L.range_deck = false   # the old deck, until D6
	for kk in [0.6, 0.9, 1.0, 1.17, 1.3, 1.6, 2.2]:
		tc.set_scale_k(kk)
		L.k = kk
		for label in ["Fire", "Fire 2 guns", "Move and fire", "Burn and fire", "Fire Heavy Plasma Siege Lance Mark Two"]:
			tc.set_pinned_ship(_card({"verb": label, "tip": label + " (Enter)"}), Vector2(1100, 400), Rect2(1050, 360, 100, 80))
			if tc.fire_rect.has_area():
				no_dup = false
			h.set_card({"name": "Unyielding Oath", "planned": true, "say": "",
				"buttons": [{"text": label + " (Enter)", "act": "confirm", "on": true, "primary": true},
					{"text": "Clear plan (Esc)", "act": "cancel", "on": true}]})
			L.layout()
			var verb: Array = L.items.filter(func(it): return str(it.role) == "action")
			var button := Rect2(L.hits.filter(func(x): return x.act == "confirm")[0].r)
			no_keys = no_keys and not L.items.any(func(it): return str(it.role) == "key")
			if verb.is_empty():
				worst = -1.0
				tag = "%s at k=%.2f: missing Orders Fire CTA" % [label, kk]
				continue
			var gap: float = minf(_rect(verb[0]).position.x - button.position.x, button.end.x - _rect(verb[0]).end.x)
			if gap < worst:
				worst = gap
				tag = "%s at k=%.2f" % [label, kk]
	tc.unpin()
	tc.set_scale_k(1.0)
	L.k = 1.0
	L.range_deck = true
	check(no_dup, "card: target_card never renders a duplicate floating Fire button across scales 0.6 to 2.2")
	check(worst >= 1.0 and no_keys, "deck: the single Fire verb stays inside its button with no key beside it (closest %.1f px, %s)" % [worst, tag])


func _card(fire: Dictionary) -> Dictionary:
	return {"id": "e0", "name": "Hullbreaker Raider", "side": "enemy", "cls": "Raider", "code": "C13s_23", "hunter": false,
		"hp": 26.0, "maxHp": 26.0, "sh": [9, 4, 2, 4], "shp": 9.0, "shMax": 9.0, "arm": 20, "ev": 10,
		"sections": [{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 20, "max": 20},
			{"label": "MID", "fraction": 0.7, "lost": false, "hp": 21, "max": 30},
			{"label": "ENG", "fraction": 1.0, "lost": false, "hp": 18, "max": 18}],
		"damage_summary": "", "quad": 0, "routed": [], "called": {},
		"weapon_odds": [{"i": 0, "name": "Oath lance", "arc": "F", "ready_fire": true, "hit": 82, "dmg": 14, "shots": 1, "dmg_mult": 14,
			"why": "", "armed": false, "best": true, "sh_take": 6.0, "hl_take": 8.0,
			"sh_mark": &"full", "arm_mark": &"full", "sh_tip": "60% passes it.", "arm_tip": "cuts 5% of each hull hit."}],
		"bearing": 1, "hit": 82, "exp_shields": 9, "exp_hull": 14, "can_call": false, "los_blocked": false, "los_text": "",
		"line": "", "defenses": "armour 20%", "returns": {}, "fire": fire}


# ---------------------------------------------------------------- 3. the live battle

func _check_fit_action_rounding() -> void:
	var h := HUD.new()
	root.add_child(h)
	await _frames(2)
	_check_rounding(h)
	await _check_card_verb(h)
	var f_med: Font = h.ledger.f_med
	for sc in [0.9, 1.0, 1.15, 1.25, 1.3]:
		h.ledger.k = sc
		h.target_card.set_scale_k(sc)
		for fs in range(int(Ledger.ACTION_FS_MIN), int(Ledger.ACTION_FS) + 1):
			var fp: int = Ledger.font_px(float(fs), sc)
			check(fp == int(h.ledger.px(float(fs))) and fp == int(h.target_card.px(float(fs))),
				"fit_action rounding parity at k=%.2f fs=%d (%d)" % [sc, fs, fp])
		var probe := "Fire Oath Lance"
		var exact_w := f_med.get_string_size(probe, HORIZONTAL_ALIGNMENT_LEFT, -1, Ledger.font_px(19.0, sc)).x
		var fit := Ledger.fit_action(probe, exact_w, f_med, sc)
		var drawn_w: float = h.ledger._width(fit.t, f_med, float(fit.fs))
		check(drawn_w <= exact_w + 0.01,
			"fit_action at k=%.2f matches drawn width exactly (%.2f <= %.2f)" % [sc, drawn_w, exact_w])
	h.queue_free()
	await _frames(2)


func _check_verbs_help_and_hud_rm() -> void:
	check(TargetCard.click_phrase("Reopen") == "Click to reopen"
		and TargetCard.click_phrase("Ram") == "Click to ram"
		and TargetCard.click_phrase("Strike") == "Click to strike"
		and TargetCard.click_phrase("Guard") == "Click to guard",
		"TargetCard.click_phrase renders Reopen, Ram, Strike and Guard cleanly")
	var h := HUD.new()
	root.add_child(h)
	await _frames(2)
	var kt := h.keys_text(false)
	check(kt.contains("[b]Enter or Space[/b] plays the plan") and kt.contains("quick right-click clear plan"),
		"HUD keys_text says what plays the plan and what clears it")
	# Reduce Motion on HUD banner and toast
	h.comms_still = true
	h.banner("ROUND 2", HUD.BONE, 0.5)
	h._process(0.016)
	check(is_equal_approx(h.banner_lbl.modulate.a, 1.0), "Reduce Motion: battle banner snaps to full alpha without fading")
	h.toast("Hull braced.")
	h._process(0.016)
	check(is_equal_approx(h.toast_lbl.modulate.a, 1.0), "Reduce Motion: battle toast snaps to full alpha without fading")
	for verb in TargetCard.ORDER_VERBS:
		h.set_hover_ship({"id": "e0", "verb": verb}, Vector2(960, 420))
		var order: Array = h.target_card._hover_segments()
		check(order.size() == 1 and order[0].t == TargetCard.click_phrase(verb) and order[0].col == TargetCard.EMBER,
			"compact order prompt reads " + verb)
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
		var esc_hint: Button = dr.find_child("BackButton", true, false) if dr != null else null
		var done_btn: Button = null
		if dr != null:
			for b in dr.find_children("*", "Button", true, false):
				if (b as Button).text == "Done":
					done_btn = b
		check(dr != null and dr.has_meta("t3_style") and dr.get_meta("t3_style") == T3.UTILITY
			and esc_hint != null and done_btn != null
			and root.get_visible_rect().grow(1.0).encloses(dr.get_global_rect())
			and not esc_hint.get_global_rect().intersects(done_btn.get_global_rect()),
			"RunOptionsDrawer at %.1fx uses T3 utility frame with Esc Back and Done clear of each other" % sc)
		check(dr != null and dr.find_child("MapTrialToggle", true, false) is CheckBox, "map trial stays a checkbox")
		ui.close_run_options(false)
		await _frames(3)
		var strip = ui._live_child("FactionTabs")
		var picked := (strip as Control).get_children().filter(func(t): return t is Button and t.has_meta("t3_picked") and t.get_meta("t3_picked"))
		check(picked.size() == 1, "the desk has one selected faction")
		if picked.size() == 1:
			picked[0].disabled = true
			root.gui_release_focus()
			ui._focus_first()
			var fallback := root.gui_get_focus_owner()
			check(fallback != null and fallback != picked[0] and ui.page_box.is_ancestor_of(fallback),
				"an unavailable faction tab never takes keyboard focus")
			picked[0].disabled = false
			ui._focus_first()
			check(root.gui_get_focus_owner() == picked[0], "the selected tab takes focus when available")
		var overlay := ui._slide_over(Control.new(), -1.0)
		ui.add_child(overlay)
		await _frames(3)
		var panel := overlay.get_child(1) as PanelContainer
		check(panel.has_meta("t3_style") and panel.get_meta("t3_style") == T3.UTILITY and panel.has_meta("t3_state") and panel.get_meta("t3_state") == &"entered"
			and root.get_visible_rect().grow(1.0).encloses(panel.get_global_rect())
			and panel.find_child("BackButton", true, false) != null
			and panel.find_children("*", "Button", true, false).any(func(btn): return btn.text == "Done"),
			"map drawer uses utility frame, Back and Done with instant entry at %.1fx" % sc)
		overlay.queue_free()
		await _frames(2)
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
	# 3. Modal verbs: lineagePick
	for sc in [1.0, 1.3]:
		UiScale.set_player(sc)
		ui._rescale()
		c.show_modal("lineagePick", {"n": "Iron Line", "d": "Test skill.", "key": "vex:A:0:0"}, [["closeModal", "", 1], ["confirmLineage", "vex:A:0:0", 1]])
		ui.render()
		await _frames(3)
		var lin_btns: Array = _btn_words.call(ui.modal_box)
		check("Record Skill" in lin_btns and not ("Confirm Choice" in lin_btns),
			"lineagePick primary button says Record Skill (%s)" % str(lin_btns))
		c.newRun("vex", "sunward")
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
		var story := AwardStory.new()
		story.name = "Story"
		host.add_child(story)
		var narrow := VBoxContainer.new()
		narrow.size.x = 240
		L.add_child(narrow)
		L._build_distinctions(narrow)
		story.free()
		await _frames(2)
		var full := narrow.find_children("*", "Label", true, false).filter(func(l): return l.text == AwardStory.TITLE)
		check(full.size() == 1 and full[0].get_line_count() > 1 and not full[0].clip_text,
			"Debrief %.1fx: the full award name wraps inside a narrow column" % sc)
		narrow.queue_free()
		var all_recess: bool = not L.cards.is_empty() and L.cards.all(func(card):
			var sb = card.get_theme_stylebox("panel")
			return card.has_meta("t3_style") and card.get_meta("t3_style") == &"recess" and sb is StyleBoxTexture and sb.texture == T3.art_texture("t3_recess", L.k))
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


func _click_hex(b, q: int, r: int) -> void:
	b.hover = Vector2i(q, r)
	b._on_click()


func _check_cancel(b, label: String) -> void:
	var action: Dictionary = b.hud.ledger._action()
	var orders: Array = b.hud.ledger._collect_orders(action)
	check(action.get("label") == label and action.get("act") == "cancel"
		and not orders.any(func(o): return o.act == "cancel")
		and orders.any(func(o): return o.act == "end" and o.tip.begins_with("End ship (Space or G)")),
		label + " owns Esc once and End ship keeps Space")


func _point_at(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)


func _click_cancel(b) -> void:
	var deck = b.hud.ledger
	deck.ensure_layout()
	var hits: Array = deck.hits.filter(func(h): return h.act == "cancel")
	check(hits.size() == 1, "live: one clickable Cancel on the deck")
	if hits.size() != 1:
		return
	var point: Vector2 = hits[0].r.get_center()
	_point_at(point)
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		click.position = point
		click.global_position = point
		root.push_input(click, true)


func _check_live() -> void:
	var b = BattleScene.instantiate()
	b.external = true
	root.add_child(b)
	b.tips_off = true   # _ready loads the profile. Keep the teaching card clear of the pointer.
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	await _wait_idle(b, 120000)
	check(_battle_idle(b), "live: reached the player turn")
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
	b.cam.t = b._pos(foe_id)
	b.cam.r = 120.0
	b.cam.snap()
	await _wait_idle(b, 5000)
	var fq := int(foe["q"])
	var fr := int(foe["r"])

	# Test the published offer, even if this loadout does not roll a ram.
	var offers: Dictionary = b._ui(sid)
	var old_ram = offers.get("ram")
	offers.ram = {"target": foe_id, "path": [], "dmg": 5, "soak": 1, "recoil": 3, "section": "prow"}
	var card = b.hud.target_card
	_point_at(b._ship_screen_pos(foe_id))
	check(card.hover_pill.visible and card.hover_data.get("verb") == "Aim", "live: ordinary hover offers Aim")
	b._ram_press()
	check(b.mode == "ram" and b.hud.target_card.hover_data.get("verb") == "Ram" and b._click_verb(sid) == ""
		and b.hud.ledger._action().get("act") == "confirm", "live: X replaces Aim with Ram under a still pointer")
	b._on_action("confirm", foe_id)
	check(b.mode == "ram", "stale card Fire cannot confirm a ram")
	b._on_key(KEY_ESCAPE)
	offers.ram = old_ram
	check(b.mode == "" and card.hover_data.get("verb") == "Aim", "live ram: Esc restores Aim under a still pointer")
	b.hud.ledger.mouse_entered.emit()
	b._refresh_ui()
	check(not card.hover_pill.visible and card.hover_data.is_empty(), "live: refreshing over the deck leaves the last ship's pill hidden")
	_point_at(b._ship_screen_pos(foe_id))

	# b. Issue 4128: clicking aims and docks the target breakdown (single Fire CTA lives in bottom-right Orders deck);
	# empty-space click closes only the card (Reopen verb works), while Esc cleanly clears BOTH card and aim.
	var rules_before := JSON.stringify(b.api.view())
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
	check(b._aimed(foe_id) and b._pinned_uid == foe_id and b.hud.target_card.has_fire_plan() and not b.hud.target_card.fire_rect.has_area(),
		"live reopen: the first click aims and docks the card with consolidated Fire in Orders deck")
	b.cam.snap()   # the aim glides the camera until both ships are clear of the card
	await _frames(2)
	# The HUD runs another layout after the battle seats the plates.
	var seated: Rect2 = card.pinned_rect()
	b.hud._layout()
	check(card.pinned_rect() == seated, "live: final layout preserves the hull-safe pin")
	var hulls := []
	b.hud.plates_root.append_hulls(hulls)
	var clearance := float(b.hud.s(4))
	var pin: Rect2 = card.pinned_rect()
	var plates: Array = b.hud.plates_root.visible_rects()
	var clear := not hulls.is_empty() and pin.has_area() and not plates.is_empty()
	# Issue 4830: over the live deck the card has one seat, left of the middle, so a ship that is not in this fight can be under it.
	# The two that are must always be in the clear.
	var fighting := 0
	for hull: Rect2 in hulls:
		var fights: bool = [sid, foe_id].any(func(id): return hull.has_point(b._ship_screen_pos(id)))
		fighting += int(fights)
		if fights and hull.intersects(pin.grow(clearance)): clear = false
		for plate: Rect2 in plates:
			if hull.intersects(plate.grow(clearance)) or pin.intersects(plate.grow(clearance)): clear = false
	check(clear and fighting == 2, "live %s at %.2f: hulls clear of plates, and both ships of the fight clear of the pinned breakdown (%d)" % [root.size, b.hud.k, fighting])
	_click_hex(b, 99999, 99999)
	await _wait_idle(b, 5000)
	check(b._aimed(foe_id) and b._pinned_uid == "" and not b.hud.is_target_pinned(),
		"live reopen: empty-space click closes only the card and keeps the aim")
	var verb := str(b._hover_ship_info(foe_id).get("verb", ""))
	check(verb == "Reopen" and TargetCard.click_phrase(verb) == "Click to reopen",
		"live reopen: the closed aimed ship's hover says Click to reopen, never Pin (%s)" % verb)
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
	check(b._pinned_uid == foe_id and b.hud.is_target_pinned() and b._aimed(foe_id) and b.hud.target_card.has_fire_plan()
		and not b.hud.target_card.fire_rect.has_area()
		and str(b._hover_ship_info(foe_id).get("verb", "")) == "Fire" and JSON.stringify(b.api.view()) == rules_before,
		"live reopen: the click reopens the card with Fire ready and changes no rules state")
	b._on_key(KEY_ESCAPE)
	await _wait_idle(b, 5000)
	check(not b._aimed(foe_id) and b.target == "" and b._pinned_uid == "" and not b.hud.is_target_pinned(),
		"live Esc: Esc cleanly clears armed aim and closes card with zero hidden armed fire")

	# Issue 4128 FSM isolation: entering targeting mode (board / nova / blink) clears underlying plan/aim cleanly.
	offers = b._ui(sid)
	for special in ["nova", "blink"]:
		_click_hex(b, fq, fr)
		await _wait_idle(b, 5000)
		_point_at(b._ship_screen_pos(foe_id))
		b._enter_targeting_mode(special)
		b._refresh_ui()
		var expected := ""
		check(b.hud.target_card.hover_data.get("verb", "") == expected and b._click_verb(sid) == ""
			and b.aims.is_empty() and b.target == "" and b._pinned_uid == "",
			"live: " + special + " clears underlying aim/pin and rejects ineligible targets")
		_check_cancel(b, {"nova": "Cancel shell", "blink": "Cancel jump"}[special])
		b._on_action("confirm", foe_id)
		b._on_key(KEY_ENTER)
		if special == "nova":
			b.hud.toggle_legend()
			b._on_key(KEY_ESCAPE)
			check(not b.hud.legend_open and b.mode == "nova", "live: Esc closes the legend before cancelling Nova")
			b.hud.toggle_legend()
			_click_cancel(b)
			check(b.mode == "" and b.hud.legend_open, "live: Cancel Nova leaves the terrain legend open")
			b._on_key(KEY_ESCAPE)
			check(not card.hover_pill.visible, "live: cancelling from the deck leaves the hover pill hidden")
		else:
			b._on_action("cancel", null)
		check(b.mode == "" and b.aims.is_empty() and JSON.stringify(b.api.view()) == rules_before,
			"live: " + special + " blocks stale Fire and Enter, then Cancel returns cleanly to IDLE")

	# c. A picked wing: entering wing targeting clears underlying plan/aim cleanly; Esc closes Log first, then cancels wing.
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
	_point_at(b._ship_screen_pos(foe_id))
	b._enter_targeting_mode("", "wing_fixture")
	b._refresh_ui()
	await _frames(1)
	_check_cancel(b, "Cancel wing")
	check(card.hover_data.get("verb") == "Strike" and str(b._hover_ship_info(sid).get("verb", "")) == "Guard"
		and b.aims.is_empty() and not b.hud.is_target_pinned(),
		"live wing: a picked wing clears underlying aim and labels Strike/Guard")
	check(not b.hud.target_card.fire_rect.has_area() and (b._fire_cta(foe_id) as Dictionary).is_empty(),
		"live wing: no Fire CTA while the wing waits for an order")
	b._on_action("confirm", foe_id)
	await _wait_idle(b, 5000)
	check(JSON.stringify(b.api.view()) == rules_before and b.batches.is_empty(),
		"live wing: stale confirm during wing prompt commits nothing")
	b.hud.toggle_log()
	b._on_key(KEY_ESCAPE)
	check(not b.hud.log_open and b.wing_sel == "wing_fixture", "live: Esc closes the Log before cancelling the wing")
	b._on_key(KEY_ESCAPE)
	check(b.wing_sel == "" and card.hover_data.get("verb") == "Aim", "live: Esc returns cleanly to IDLE Aim under a still pointer")
	b._enter_targeting_mode("", "wing_fixture")
	b._refresh_ui()
	b.hud.toggle_log()
	_click_cancel(b)
	check(b.wing_sel == "" and b.hud.log_open, "live: Cancel wing leaves the Log open")
	check(not card.hover_pill.visible and card.hover_data.is_empty(), "live: a deck click cannot restore the last hover pill")
	b._ptr_stale = true
	b._ptr_refresh()
	check(not card.hover_pill.visible, "live: a delayed threat result cannot restore the pill over the deck")
	b._on_key(KEY_ESCAPE)
	await _frames(1)
	# Re-aim enemy and verify Clear plan (Esc) & delayed confirm guard
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
	b._on_action("confirm", "not_the_pinned_ship")
	await _wait_idle(b, 5000)
	check(JSON.stringify(b.api.view()) == rules_before and b._aimed(foe_id),
		"live card: a confirm naming a ship that is not the pinned one commits nothing")
	b._threat_busy = true
	b._on_action("confirm", foe_id)
	b._threat_busy = false
	check(b._threat_inputs.size() == 1, "confirm waits for the threat calculation")
	check(b.hud.ledger._button_data("cancel").get("text") == "Clear plan (Esc)", "live: the deck offers Clear plan (Esc)")
	b.hud.toggle_log()
	_click_cancel(b)
	check(b.hud.log_open and not b.hud.is_target_pinned() and not b._aimed(foe_id),
		"live: Clear plan keeps the Log open and cleanly clears aim and pin")
	b._on_key(KEY_ESCAPE)
	if not b._threat_inputs.is_empty():
		b._threat_inputs.pop_front().call()
	check(b._pinned_uid == "" and not b._aimed(foe_id) and JSON.stringify(b.api.view()) == rules_before,
		"clearing the plan before replay prevents the stale shot")
	_click_hex(b, fq, fr)
	await _wait_idle(b, 5000)
	b._threat_busy = true
	b._on_action("confirm", foe_id)
	b._threat_busy = false
	if not b._threat_inputs.is_empty():
		b._threat_inputs.pop_front().call()
	var saw_commit: bool = b.busy or not b.batches.is_empty() or JSON.stringify(b.api.view()) != rules_before
	await _wait_idle(b, 30000)
	check(saw_commit and JSON.stringify(b.api.view()) != rules_before and b.aims.is_empty(),
		"live card: confirming the pinned aimed ship fires the plan")
	b.free()
	await _frames(2)
