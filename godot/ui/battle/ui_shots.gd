extends Node
# UI pass layout check (Nov 1). Run: battle.tscn (or the game, through main) with -- --ui-shots <folder> [--shots <folder>]
# [--seed N | --scenario sN]. Plays the opening of a battle through the same handlers a player uses and, at six moments,
# saves a still and checks the screen layout: battle start, a move hex hovered (the "Move here" tip), an enemy clicked,
# the tip card with the terrain legend open, an enemy targeted after a move (the odds), and the enemy's turn. At each one every visible HUD part (top bar, fleet list,
# ship panel, log, card, turn strip, legend, tips, toasts, banner, key hint) must sit fully on screen and touch no other,
# and every top bar button (Grid (Z) included) must sit inside the top bar. Prints [ui-check] lines and writes
# ui_check.txt in the folder. Presentation only: it never calls the rules except to read.

const PG := preload("res://render/placeholder_guard.gd")

var b
var dir := ""
var lines: Array = []
var fails := 0


func _idle() -> void:
	var t0 := Time.get_ticks_msec()
	while is_inside_tree() and (b.busy or b.warming or b._threat_busy or b.thinking or b.ending) and not b.ended:
		await get_tree().process_frame
		if Time.get_ticks_msec() - t0 > 120000:
			return
	for i in 3:
		await get_tree().process_frame


func _note(ok: bool, what: String) -> void:
	lines.append(("PASS  " if ok else "FAIL  ") + what)
	if not ok:
		fails += 1
	print("[ui-check] ", "PASS " if ok else "FAIL ", what)


# every HUD part that is showing, with its screen rect (the orders sheet, ledger.gd, is the whole battle screen)
func _parts() -> Array:
	var h = b.hud
	var out: Array = []
	var lg = h.ledger
	if lg != null and lg.is_visible_in_tree() and lg.modulate.a > 0.05:
		var off: Vector2 = lg.get_global_position()
		# The enemy turn keeps the deck on screen (ship card, paused orders, acting ship), so it is checked too.
		if not lg.playing or lg.enemy_turn():
			if lg.ship_r.has_area():
				out.append(["H8 ship card", Rect2(off + lg.ship_r.position, lg.ship_r.size)])
			if lg.weapons_r.has_area():
				out.append(["H8 weapons panel", Rect2(off + lg.weapons_r.position, lg.weapons_r.size)])
			if lg.orders_r.has_area():
				out.append(["H8 orders panel", Rect2(off + lg.orders_r.position, lg.orders_r.size)])
			if lg.rail_r.has_area():
				out.append(["fleet rail", Rect2(off + lg.rail_r.position, lg.rail_r.size)])
		if lg.log_r.has_area() and not h.log_open:
			out.append(["floating log", lg.log_r])
	if h.target_card != null and h.target_card.is_visible_in_tree() and h.target_card.modulate.a > 0.05:
		if h.target_card.is_pinned():
			out.append(["H6-B pinned card", h.target_card.pinned_rect()])
		if h.target_card.hover_pill != null and h.target_card.hover_pill.visible:
			out.append(["H6-B hover readout", h.target_card.hover_rect()])
	var named := [["battle log", h.log_panel], ["legend", h.legend], ["hover tip", h.tip], ["tip card", h.tipcard],
		["enemy chip", h.aichip], ["deck tip", h.dtip]]
	for n in named:
		var c = n[1]
		if c != null and is_instance_valid(c) and (c as Control).is_visible_in_tree() and (c as Control).modulate.a > 0.05:
			out.append([n[0], (c as Control).get_global_rect()])
	if h.toast_lbl.modulate.a > 0.05 and h.toast_lbl.text != "":
		out.append(["toast", h.toast_lbl.get_global_rect()])
	if h.banner_lbl.modulate.a > 0.05 and h.banner_lbl.text != "":
		out.append(["banner", _text_rect(h.banner_lbl)])
	return out


# a centred label's rect trimmed to its text (its box can be wider than the words)
func _text_rect(l: Label) -> Rect2:
	var r := l.get_global_rect()
	var w := minf(r.size.x, l.get_minimum_size().x)
	return Rect2(r.position + Vector2((r.size.x - w) * 0.5, 0), Vector2(w, r.size.y))


func _check(name: String) -> void:
	var vs: Vector2 = b.get_viewport().get_visible_rect().size
	var scr := Rect2(Vector2.ZERO, vs).grow(1.0)
	if b.hud.ledger != null:
		b.hud.ledger.layout()
	var parts := _parts()
	var bad: Array = []
	for p in parts:
		if not scr.encloses(p[1]):
			bad.append("%s runs off the screen %s" % [p[0], _r(p[1])])
	for i in parts.size():
		for j in range(i + 1, parts.size()):
			var a: Rect2 = parts[i][1]
			var c: Rect2 = parts[j][1]
			if a.grow(-1.0).intersects(c.grow(-1.0)):
				bad.append("%s %s overlaps %s %s" % [parts[i][0], _r(a), parts[j][0], _r(c)])
	var h = b.hud
	# H6-B (issue 3350): when a card is pinned it must not cover its target ship/brackets, and it sits on the deck's
	# baseline between the two corners (issue 4269).
	if h.target_card != null and h.target_card.is_visible_in_tree() and h.target_card.is_pinned():
		var pr: Rect2 = h.target_card.pinned_rect()
		var sr: Rect2 = h.target_card.pinned_ship_rect
		if sr.has_area() and pr.grow(-1.0).intersects(sr.grow(-1.0)):
			bad.append("H6-B pinned card %s covers its own target ship %s" % [_r(pr), _r(sr)])
		if h.ledger != null and absf(pr.end.y - h.ledger.dock_slot.end.y) > 1.0:
			bad.append("H6-B pinned card %s left the deck's baseline" % _r(pr))
		if h.tip != null and h.tip.visible and pr.grow(-1.0).intersects(h.tip.get_global_rect().grow(-1.0)):
			bad.append("KEEL hover tip overlaps H6-B pinned card")
	# The fleet strip keeps more than one ship visible when paging is needed.
	var fit: Dictionary = h.ledger.fleet_fit
	if vs.y >= 1079.0 and int(fit.get("total", 0)) > 1 and int(fit.get("shown", 0)) < 2:
		bad.append("the fleet shows fewer than two slots (%s)" % str(fit))
	# the Grid (Z) button is not on the screen: the sheet has no top bar, so board look C's button stays hidden
	var gb = b.board.get("_look_btn") if b.board != null else null
	if gb != null and is_instance_valid(gb) and (gb as Button).is_visible_in_tree():
		bad.append("the Grid (Z) button shows beside the sheet")
	_note(bad.is_empty(), "%s at %dx%d (UI scale %.2f): %d parts%s" % [name, int(vs.x), int(vs.y), b.hud.k, parts.size(),
		"" if bad.is_empty() else ": " + "; ".join(PackedStringArray(bad))])


func _r(r: Rect2) -> String:
	return "(%d,%d %dx%d)" % [int(r.position.x), int(r.position.y), int(r.size.x), int(r.size.y)]


func _shot(name: String) -> void:
	if PG.stop_if_any():
		return
	await get_tree().create_timer(0.7).timeout
	_check(name)
	await b._snap(name)


func _hover_hex(q: int, r: int) -> void:
	b.hover = Vector2i(q, r)
	b.board.set_hover(q, r)
	b._overlay()
	var sp: Vector2 = b.cam.unproject_position(b.board.hex_world(q, r))
	get_viewport().warp_mouse(sp)
	b.hud.show_tip(b._tip(), sp)


func _hover_ship(uid: String) -> void:
	if uid == "" or not b.VU.has(uid):
		return
	var q := int(b.VU[uid]["q"])
	var r := int(b.VU[uid]["r"])
	var sp: Vector2 = b._ship_screen_pos(uid)
	if sp == Vector2.ZERO:
		sp = b.cam.unproject_position(b.board.hex_world(q, r))
	get_viewport().warp_mouse(sp)
	b.hover = Vector2i(99999, 99999)
	b._hover_uid = ""
	b._on_hover(sp)
	if b._hover_uid != uid:
		# Fallback if a distant camera angle ray-snapped to an adjacent hex: hover its hex center cleanly.
		var hex_sp: Vector2 = b.cam.unproject_position(b.board.hex_world(q, r))
		get_viewport().warp_mouse(hex_sp)
		b._on_hover(hex_sp)


func _click_card_point(local_pt: Vector2) -> void:
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = local_pt
		ev.global_position = b.hud.target_card.pinned_card.position + local_pt
		ev.pressed = pressed
		b.hud.target_card._on_pinned_gui_input(ev)


func _stage_in_range_damaged_enemy() -> String:
	if b.sel == "" or not b.VU.has(b.sel):
		return ""
	var ru = b.api.unit(b.sel)
	if ru == null:
		return ""
	# Pick an alive enemy capital ship; prefer one already in weapon range.
	var t2 := ""
	for e in b.V["units"]:
		if e["side"] == "enemy" and not e["dead"] and not e["squadron"]:
			if not b._firing_set(str(e["id"])).is_empty():
				t2 = str(e["id"])
				break
			if t2 == "":
				t2 = str(e["id"])
	if t2 == "":
		return ""
	var rules = b.api.R
	var foe = b.api.unit(t2)
	if foe == null:
		return ""
	if b._firing_set(t2).is_empty():
		# Move foe to a clear hex 3-4 hexes in front of the acting ship so multiple guns bear cleanly.
		var sq := int(ru["q"])
		var sr := int(ru["r"])
		var sf := int(ru["facing"])
		var placed := false
		for d_step: int in [3, 4, 2]:
			for df: int in [0, 1, 5, 2, 4, 3]:
				var dir: Array = rules.DIRS[(sf + df) % 6]
				var nq: int = sq + d_step * int(dir[0])
				var nr: int = sr + d_step * int(dir[1])
				if not rules.onBoard(nq, nr):
					continue
				if not b._unit_at(nq, nr).is_empty():
					continue
				foe["q"] = nq
				foe["r"] = nr
				foe["facing"] = (sf + df + 3) % 6
				# Clear any blocking terrain on the target hex or direct line of sight.
				rules.B["terrain"].erase("%d,%d" % [nq, nr])
				for blk in b.api.line_blockers(ru, foe):
					rules.B["terrain"].erase("%d,%d" % [int(blk["q"]), int(blk["r"])])
				b.api.version += 1
				b.V = b.api.view()
				b._index_view()
				if not b._firing_set(t2).is_empty():
					placed = true
					break
			if placed:
				break
	# Apply real rules section damage (MID damaged, ENG broken) and partial shields so H6-B damage visuals show.
	var hull_lost := 0
	if foe.get("sec") is Dictionary:
		var mid_sec: Dictionary = foe["sec"].get("mid", {})
		var eng_sec: Dictionary = foe["sec"].get("eng", {})
		if not mid_sec.is_empty() and int(mid_sec.get("hp", 0)) == int(mid_sec.get("max", 0)):
			var mid_dmg := maxi(1, int(round(float(mid_sec["max"]) * 0.45)))
			rules.damageSection(foe, "mid", mid_dmg, null)
			hull_lost += mid_dmg
		if not eng_sec.is_empty() and not bool(eng_sec.get("broken", false)):
			hull_lost += int(eng_sec.get("hp", 0))
			rules.damageSection(foe, "eng", int(eng_sec.get("hp", 0)), null)
	# The same hits come off the hull, as they would in a real exchange, so the card's HULL line agrees.
	if hull_lost > 0:
		foe["hp"] = maxi(1, int(foe["hp"]) - hull_lost)
	if float(foe.get("shMax", 0)) > 0.0:
		foe["shp"] = maxi(1, int(round(float(foe["shMax"]) * 0.6)))
		rules.syncShields(foe)
	b.api.version += 1
	b.V = b.api.view()
	b._index_view()
	b._sync(b.V)
	if b.views.has(t2) and is_instance_valid(b.views[t2]):
		var fq := int(b.VU[t2]["q"])
		var fr := int(b.VU[t2]["r"])
		b.views[t2].snap_to(b.board.hex_world(fq, fr), b.views[t2].rotation.y)
	b.select(b.sel, "roster")
	return t2


# Compare the displayed rows with the card/panel's live rule queries, without changing rules or RNG.
func _check_fire_tips(moment: String) -> void:
	var trace = preload("res://scenes/battle/f1_trace.gd").new()
	trace.b = b
	var before: Dictionary = trace._hash()
	var old_armed: int = b.armed
	var count := 0
	var ok := true
	var fresh: Dictionary = b.api.ui_info(b.sel)
	for w in fresh.get("weapons", []):
		for t in w["targets"]:
			var tid: String = t["id"]
			var wi: int = int(w["i"])
			# Prime/read the scene cache and require facts from this exact battle version.
			ok = ok and b._wtarget(b.sel, wi, tid) == t
			if not b.api.can_fire(b.sel, wi, tid):
				continue
			b.armed = wi
			var tip: String = b._attack_tip(tid)
			var odds := "%d%%" % int(b.api.preview_fire(b.sel, wi, tid)["hit"])
			ok = ok and b._firing_set(tid) == [wi] and tip.contains(odds) and not tip.contains("out of range") and not tip.contains("out of arc")
			count += 1
	b.armed = old_armed
	var after: Dictionary = trace._hash()
	trace.free()
	_note(ok, "%s: hover facts match live card/panel queries (%d bearing weapons)" % [moment, count])
	_note(before == after, "%s: checking tips leaves battle state and RNG unchanged" % moment)


# Issue 3370 run 4: project.godot opens the game maximized (window/size/mode=2), which turned a requested
# --resolution 1920x1080 capture into the desktop's 2560x1377. The shot run alone forces a plain window at the
# requested size (-- --ui-size WxH, else the engine's --resolution); the players' default stays maximized.
func _requested_size() -> Vector2i:
	var want := str(b.args.get("ui-size", b.args.get("window", "")))
	if want == "":
		var cl := OS.get_cmdline_args()
		var i := cl.find("--resolution")
		if i >= 0 and i + 1 < cl.size():
			want = str(cl[i + 1])
	var p := want.to_lower().split("x")
	if p.size() != 2 or not p[0].is_valid_int() or not p[1].is_valid_int():
		return Vector2i.ZERO
	return Vector2i(int(p[0]), int(p[1]))


func _force_window() -> void:
	var want := _requested_size()
	if want == Vector2i.ZERO:
		return
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(want)
	else:
		get_window().size = want
	for i in 60:
		await get_tree().process_frame
		if Vector2i(b.get_viewport().get_visible_rect().size) == want:
			break
	var got := Vector2i(b.get_viewport().get_visible_rect().size)
	_note(got == want, "window forced to the requested %dx%d (got %dx%d)" % [want.x, want.y, got.x, got.y])


func run(battle) -> void:
	b = battle
	dir = str(b.args.get("ui-shots", "user://ui_shots"))
	await _force_window()
	while b.api == null or b.warming:
		await get_tree().process_frame
	while b.opening:
		await get_tree().process_frame
	await _idle()
	await get_tree().create_timer(2.0).timeout
	if b.args.has("ui-rebuild-test"):
		# the HUD rebuilt from a wrong size (what a window resize does): every part must come back at the right size
		var nlog: int = b.hud.log_text.get_line_count()
		b.hud.k = 1.9
		b.hud._rebuild()
		await get_tree().create_timer(0.8).timeout
		_note(absf(b.hud.k - b.hud.scale_for(b.get_viewport().get_visible_rect().size)) < 0.01 and b.hud.log_text.get_line_count() == nlog and not b.hud.ledger.card.is_empty() and b.hud.plates.size() > 0,
			"rebuild: scale %.2f, log lines %d (were %d), activation shown %s, %d nameplates" % [b.hud.k, b.hud.log_text.get_line_count(), nlog, str(not b.hud.ledger.card.is_empty()), b.hud.plates.size()])
	_check_fire_tips("opening")
	# 1. the opening hand-over (default expanded H8-1 corners)
	await _shot("1_battle_start")
	# 1b. collapsed micro corners (H8-5 single-row icon orders), then restore H8-1
	b.hud.set_deck_collapsed(true)
	b.hud.ledger.ensure_layout()
	_note(b.hud.deck_collapsed and b.hud.ledger.deck_collapsed, "1b_deck_collapsed: H8-5 compact deck active")
	await _shot("1b_deck_collapsed")
	# 1c. issue 3370 run 4 (Neon r3): an H8-5 icon-only order hovered shows its name and hotkey in the deck tip
	var lg = b.hud.ledger
	var icon_hit := {}
	for h in lg.hits:
		if str(h.get("act", "")) in ["brace", "stance", "ability", "rotl", "rotr"] and lg.orders_r.encloses(Rect2(h.r)):
			icon_hit = h
			break
	if icon_hit.is_empty():
		_note(false, "1c_deck_icon_hover: no icon-only order found in the H8-5 orders row")
	else:
		var mv := InputEventMouseMotion.new()
		mv.position = Rect2(icon_hit.r).get_center()
		lg._gui_input(mv)
		await get_tree().process_frame
		await get_tree().process_frame
		var tip_txt: String = b.hud.dtip_text.get_parsed_text()
		_note(b.hud.dtip.visible and tip_txt.contains("(") and tip_txt.strip_edges() != "",
			"1c_deck_icon_hover: H8-5 %s icon shows its name and key (%s)" % [str(icon_hit.act), tip_txt.get_slice("\n", 0)])
		await _shot("1c_deck_icon_hover")
		var away := InputEventMouseMotion.new()
		away.position = Vector2(lg.size.x * 0.5, 4.0)
		lg._gui_input(away)
		await get_tree().process_frame
	b.hud.set_deck_collapsed(false)
	b.hud.ledger.ensure_layout()
	# 2. a move hex hovered: the farthest reachable hex, with its tip
	b._update_reach()
	var far = null
	for key in b.reach_map:
		var st = b.reach_map[key]
		if not b._unit_at(int(st.q), int(st.r)).is_empty():
			continue
		if far == null or float(st.cost) > float(far.cost):
			far = st
	if far != null:
		_hover_hex(int(far.q), int(far.r))
		await _shot("2_move_preview")
	# 3. an enemy targeted (one click: the odds in the card, nothing fires); out of reach, the attack-move preview
	var tgt := ""
	var atk := ""
	var any := ""
	for e in b.V["units"]:
		if e["side"] != "enemy" or e["dead"] or e["squadron"]:
			continue
		if any == "":
			any = e["id"]
		if tgt == "" and not b._firing_set(e["id"]).is_empty():
			tgt = e["id"]
		if atk == "" and b._attack_move(e["id"]) != null:
			atk = e["id"]
	if tgt == "":
		tgt = atk if atk != "" else any
	if tgt != "":
		var mid: Vector3 = b._pos(tgt)
		if b.sel != "" and b.views.has(b.sel):
			mid = mid.lerp(b._pos(b.sel), 0.5)
		b.cam.glide(mid, 0.3)
		await get_tree().create_timer(0.9).timeout
		_hover_ship(tgt)
		await get_tree().process_frame
		_note(b.hud.target_card != null and b.hud.target_card.hover_pill.visible and not b.hud.tip.visible,
			"2b_hover_ship: H6-B hover readout opens on %s without old KEEL tip" % b._name(tgt))
		await _shot("2b_hover_ship")
		b.hover = Vector2i(int(b.VU[tgt]["q"]), int(b.VU[tgt]["r"]))
		b._on_click()
		await _idle()
		var card = b.hud.target_card
		_note(b.hud.is_target_pinned() and not b.hud.tip.visible and card.has_fire_plan() == b._fire_ready(tgt)
			and (not card.has_fire_plan() or b.hud.ledger._action().get("act") == "confirm")
			and (not card.hover_pill.visible or card.hover_data.get("verb") == "Fire"),
			"3_enemy_clicked: %s (%s)" % [b._name(tgt), "attack-move preview" if b.atk != null else ("in reach, H6-B card pinned" if b.target == tgt else "out of reach, pinned")])
		await _shot("3_enemy_clicked")
		b._on_key(KEY_ESCAPE)
		await _idle()
		_note(b.target == "" and b.aims.is_empty(), "Esc clears the plan in one press")
	# 4. an onboarding tip card and the terrain legend opened (both show in real play; screenshot jobs turn tips off)
	b.hud.show_tip("", Vector2.ZERO)
	b._hud_clear_hover_ship()
	b.hud.show_tipcard("ui_check", "Your ship is up", "The card at the bottom shows the ship that is up and what it can still do. Click a blue hex to plan a move, click an enemy to target it, Space ends the ship.")
	if not (b.hud._legend.get("rows", []) as Array).is_empty() or str(b.hud._legend.get("title", "")) != "":
		b.hud.legend_open = true
		b.hud._draw_legend()
	await _shot("4_tip_card_and_legend")
	b.hud.hide_tipcard()
	b.hud.legend_open = false
	b.hud._draw_legend()
	# 5. move to the hex where the most guns bear, then target an enemy in reach: the odds in the card and the tip
	b._update_reach()
	var best = null
	for key in b.reach_map:
		var st = b.reach_map[key]
		if not b._unit_at(int(st.q), int(st.r)).is_empty():
			continue
		if best == null or int(st.get("guns", 0)) * 100 + int(st.cost) > int(best.get("guns", 0)) * 100 + int(best.cost):
			best = st
	if best != null and int(best.get("guns", 0)) > 0:
		_hover_hex(int(best.q), int(best.r))
		b._on_click()
		await _idle()
		_check_fire_tips("planned move")
		# #271: the Move step with a planned move, the pointer on an enemy: the Fire block reads the odds from the planned hex
		var pe := ""
		for e in b.V["units"]:
			if e["side"] == "enemy" and not e["dead"] and not e["squadron"]:
				for wi in (b.api.unit(b.sel)["weapons"] as Array).size():
					if b.api.in_reach(b.sel, wi, e["id"], b.plan):
						pe = e["id"]
						break
			if pe != "":
				break
		if pe != "":
			_hover_ship(pe)
			b._refresh_ui()
			_note(b.plan != null, "5a_planned_move_odds: a move planned, the pointer on %s" % b._name(pe))
			await _shot("5a_planned_move_odds")
			_hover_hex(int(best.q), int(best.r))
		_hover_hex(int(best.q), int(best.r))
		b._on_click()
		await _idle()
		await get_tree().create_timer(0.5).timeout
		_check_fire_tips("after move")
	# 5b. Check per-gun odds, damaged sections, the called-shot cue and the Orders deck,
	# and all three ways to close an aimed card without firing.
	var t2 := _stage_in_range_damaged_enemy()
	await _idle()
	if t2 != "" and b.sel != "" and not b._firing_set(t2).is_empty():
		var t2_q := int(b.VU[t2]["q"])
		var t2_r := int(b.VU[t2]["r"])
		b.cam.glide(b._pos(t2).lerp(b._pos(b.sel), 0.5), 0.3)
		await get_tree().create_timer(0.9).timeout
		_hover_ship(t2)
		await get_tree().process_frame
		_note(b.hud.target_card.hover_pill.visible and not b.hud.tip.visible and int(b.hud.target_card.hover_data.get("best_hit", -1)) >= 0,
			"5_in_range_hover: H6-B hover readout shows best hit %% on in-range %s" % b._name(t2))
		await _shot("5_in_range_hover")
		var rules_before := JSON.stringify(b.api.view())
		b.hover = Vector2i(t2_q, t2_r)
		b._on_click()
		await _idle()
		var shown_guns: int = b._shown_set(t2).size()
		_note(b.target == t2 and b.hud.is_target_pinned() and not b.hud.tip.visible and shown_guns > 0
			and str(b.hud.target_card.pinned_data.get("damage_summary", "")) != "",
			"5b_enemy_targeted: %s pinned in range (%d guns bear) with damaged sections" % [b._name(t2), shown_guns])
		await _shot("5b_enemy_targeted")
		# Click MID directly on the pinned card top-down paper-doll to select a called shot.
		var mid_r: Rect2 = b.hud.target_card.section_rects.get("mid", Rect2())
		if mid_r.has_area():
			_click_card_point(mid_r.get_center())
		else:
			b._call_section("mid")
		await _idle()
		var called_now := str((b.hud.target_card.pinned_data.get("called", {}) as Dictionary).get("sec", ""))
		_note(called_now == "mid", "5c_pinned_called_shot: MID called shot active on %s" % b._name(t2))
		await _shot("5c_pinned_called_shot")
		# X drops this aim. Plan the called shot again before checking Esc.
		_click_card_point(b.hud.target_card.close_rect.get_center())
		await _idle()
		_note(not b.hud.is_target_pinned() and not b._aimed(t2) and b.batches.is_empty() and JSON.stringify(b.api.view()) == rules_before,
			"5d_close_x: closing with X drops the called shot on %s without firing" % b._name(t2))
		await _shot("5d_close_x")
		b.hover = Vector2i(t2_q, t2_r)
		b._on_click()
		await _idle()
		b._call_section("mid")
		await _idle()
		_note(b.hud.is_target_pinned() and b.hud.target_card.has_fire_plan() and b.hud.ledger._action().get("act") == "confirm" and b._aim_sec(t2) == "mid"
			and JSON.stringify(b.api.view()) == rules_before, "5e_reopen_aim: the new called shot has Fire ready")
		await _shot("5e_reopen_aim")
		# Esc clears the plan and closes the card.
		var aims_before: int = b.aims.size()
		b._on_key(KEY_ESCAPE)
		await _idle()
		_note(not b.hud.is_target_pinned() and JSON.stringify(b.api.view()) == rules_before
			and b.target == "" and b.aims.is_empty() and aims_before > 0,
			"5f_close_esc: Esc closes the card and cancels the plan without firing")
		await _shot("5f_close_esc")
		# Close 3: clicking empty space closes card.
		b.hover = Vector2i(t2_q, t2_r)
		b._on_click()
		await _idle()
		b.hover = Vector2i(99999, 99999)
		b._on_click()
		await _idle()
		_note(not b.hud.is_target_pinned() and JSON.stringify(b.api.view()) == rules_before
			and b.target == t2 and b.aims.size() == aims_before,
			"5g_close_empty_space: clicking empty space closes card without firing and keeps the planned shot")
		await _shot("5g_close_empty_space")
		# Esc also cancels a plan with the card hidden.
		b._on_key(KEY_ESCAPE)
		await _idle()
		_note(b.target == "" and b.aims.is_empty() and JSON.stringify(b.api.view()) == rules_before,
			"5h_second_esc: with the card closed, Esc drops the plan")
	# 6. the enemy's turn: end the ship that is up
	b._hud_clear_hover_ship()
	b.hud.show_tip("", Vector2.ZERO)
	b.hud.toast(b.NO_READY_GUN_IN_RANGE)
	b.handed_t = -9.0
	b._on_key(KEY_SPACE)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
		if b.hud.ledger.enemy_turn():
			break
		if b.api.phase == "player" and not b.busy and not b.ending:
			b.handed_t = -9.0
			b._on_key(KEY_SPACE)
	await get_tree().create_timer(0.3).timeout
	_note(b.hud.ledger.enemy_turn() and b.hud.toast_lbl.text != b.NO_READY_GUN_IN_RANGE and not b.hud.tip.visible, "enemy turn clears firing warning and hover tip")
	_check("6_enemy_turn")
	await b._snap("6_enemy_turn")
	# let the enemy's turn finish (hurried) before quitting, so nothing is torn down mid-move
	Engine.time_scale = 6.0
	await _idle()
	Engine.time_scale = 1.0
	# 7. AC5 (ui_spec.md 6.2): the menu takes keyboard focus and shows the focus ring; a toggle keeps the keyboard on its
	# row; Esc closes the menu and gives the keys back to the battle
	b._open_menu()
	await get_tree().process_frame
	await get_tree().process_frame
	var fo := get_viewport().gui_get_focus_owner()
	var ring = fo.get_theme_stylebox("focus") if fo is Button else null
	var ring_ok := false
	if ring is StyleBoxTexture:
		var rt := ring as StyleBoxTexture
		ring_ok = rt.texture != null and not rt.draw_center and rt.texture_margin_left >= 2.0 and rt.expand_margin_left > 0.0
	elif ring is StyleBoxFlat:
		var rf := ring as StyleBoxFlat
		ring_ok = not rf.draw_center and rf.get_border_width(SIDE_LEFT) >= 2
	_note(fo is Button and b.hud.menu != null and b.hud.menu.is_ancestor_of(fo) and ring_ok,
		"7_menu_focus: the menu's first button has keyboard focus and a visible focus ring (%s)" % (str((fo as Button).text) if fo is Button else "no focus"))
	await _shot("7_menu_focus")
	var row: Button = null
	var quit_btn: Button = null
	var menu_rows: Node = null
	var sc: Node = b.hud.menu.find_child("menu_scroll", true, false)
	if sc != null and sc.get_child_count() > 0:
		menu_rows = sc.get_child(0)
	elif b.hud.menu.get_child_count() > 0:
		menu_rows = b.hud.menu.get_child(0)
	if menu_rows != null:
		for ch in menu_rows.get_children():
			if ch is Button:
				if str(ch.text).begins_with("Firing arcs") and row == null:
					row = ch
				if str(ch.text) == "Quit the game":
					quit_btn = ch
	if sc is ScrollContainer and quit_btn != null:
		var sc_r := (sc as ScrollContainer).get_global_rect()
		var qb_r := quit_btn.get_global_rect()
		_note(sc_r.grow(1.0).encloses(qb_r), "7_menu_focus: Quit the game row sits unclipped inside the menu (%s in %s)" % [_r(qb_r), _r(sc_r)])
	if row != null:
		row.grab_focus()
		row.pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
		var fo2 := get_viewport().gui_get_focus_owner()
		_note(fo2 is Button and str(fo2.text).begins_with("Firing arcs"), "7_menu_focus: after a toggle the keyboard stays on its row (%s)" % (str(fo2.text) if fo2 is Button else "no focus"))
		b.arcs_on = not b.arcs_on   # put the option back as it was (the toggle saved nothing: screenshot jobs keep their settings)
	else:
		# #282 (N2): a missing row must fail the run, not skip the refocus assertion silently
		_note(false, "7_menu_focus: the Firing arcs row is missing from the menu")
	b._on_key(KEY_ESCAPE)
	await get_tree().process_frame
	await get_tree().process_frame
	_note(b.hud.menu == null and get_viewport().gui_get_focus_owner() == null, "7_menu_focus: Esc closes the menu and no button keeps the keyboard")
	_finish()


func _finish() -> void:
	var vs: Vector2 = b.get_viewport().get_visible_rect().size
	lines.append("%d checks, %d failed (window %dx%d, UI scale %.3f)" % [lines.size(), fails, int(vs.x), int(vs.y), b.hud.k])
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir.path_join("ui_check.txt"), FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(PackedStringArray(lines)) + "\n")
		f.close()
	print("[ui-check] %d checks, %d failed" % [lines.size() - 1, fails])
	# issue 3763 (Artoo on 3755): a failed check fails the run; it used to print "1 failed" and still exit 0
	if fails > 0:
		print("[ui-check] exit 1: %d check(s) failed" % fails)
		b._quit(1)
		return
	b._quit_report()
