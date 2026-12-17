extends Control
# DB1, The Ledger Page. Presentation only: the paid receipt remains the source.
# Tier 3 kit (issue 3894 run 1, R585): the go action, heir picks, key hints, exits, meters, the detail frame and the
# dividers come from godot/ui/theme/t3_kit.gd, and text takes the kit's three meanings (text, text_quiet, text_dim).
const GS = preload("res://ui/theme/glass_shell.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const Portraits = preload("res://portraits/portraits.gd")
const ShipPortrait = preload("res://ui/campaign/ledger_ship.gd")
const Killmail = preload("res://ui/campaign/killmail.gd")
const HT = preload("res://render/hull_table.gd")
const TXT := UiF2.TEXT_PRIMARY     # T3 meaning "text"
const TXT2 := UiF2.TEXT_SECONDARY  # T3 meaning "text_quiet"
const TXT3 := UiF2.TEXT_MUTED      # T3 meaning "text_dim"
const LINK_KEYS := ["S", "L", "R", "P", "B", "V", "A", "F", "Esc"]
const KEYS := {KEY_S: "cores", KEY_L: "nemesis", KEY_R: "record", KEY_P: "spend", KEY_B: "renown", KEY_V: "hulls", KEY_A: "lineage", KEY_F: "fleet"}
var ui
var C
var d: Dictionary
var R: Dictionary
var receipt: Dictionary
var k := 1.0
var width := 1920.0
var ink: Array = []
var cards: Array = []
var exits: Array = []
var primary: Button
var overlay: Control
var section := ""
var timeline: Array = []
var loss_records: Array = []
var flagship: Dictionary = {}
var ship_portrait: Control
var sheet_scroll: ScrollContainer
var sheet_content: Control
var _compact := false
# Wave 2D (issue 4015): the design widths the page gives its right column (heir cards) and the fleet row's middle box
# (the named loss spotlight), worked from the same widths _build uses, so a row decides what fits before it is drawn.
var _right_w := 1920.0
var _mid_w := 1920.0
const HEIR_RULE := "The named admiral earns 50% XP while benched; the others earn 25%."   # issue 4054 B6: the real shares

func setup(host, data: Dictionary) -> void:
	ui = host; C = ui.C; d = data; R = d["run"]; receipt = R["carry"]["inheritance"]
	# Issue #3005 (Astra UX07): keep the full debrief sheet intact at Large and Larger
	# on 1080p and 1280x1024 without clamping ui.k; reflow through containers and scroll vertically when needed.
	var vs: Vector2 = ui.get_viewport().get_visible_rect().size
	_compact = vs.x < 1200 or vs.y < 700
	k = ui.k
	width = vs.x / k
	name = "DB1"; set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); theme = GS.ledger_theme(k)
	var veil := TextureRect.new()
	veil.texture = GS.ledger_veil()
	veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	veil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	veil.stretch_mode = TextureRect.STRETCH_SCALE
	veil.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(veil)
	if _compact: _build_compact()
	else: _build()
	if C.save_failure_open():
		primary.disabled = true
		for exit in exits: exit.disabled = true

func px(v: float) -> int: return int(round(v * k))

func _font_px(v: float) -> int: return int(ceil(v * k))

func _words_in(parent: Control, t: String, size_px := 18, col := TXT2, face: Font = null, wrap := true, record_ink := true) -> Label:
	var l := Label.new()
	l.text = t
	l.mouse_filter = MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", GS.sheet_body() if face == null else face)
	l.add_theme_font_size_override("font_size", _font_px(size_px))
	l.add_theme_color_override("font_color", col)
	var should_wrap := wrap and not (t in ["S", "L", "R", "P", "V", "A", "F", "Esc", "Enter"])
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if should_wrap else TextServer.AUTOWRAP_OFF
	if should_wrap:
		l.size_flags_horizontal = SIZE_EXPAND_FILL
	parent.add_child(l)
	if record_ink:
		ink.append({"node": l, "size": size_px, "color": col, "text": t})
	return l

func _heading_in(parent: Control, t: String, size_px := 30, wrap := true, record_ink := true) -> Label:
	return _words_in(parent, t.to_upper(), size_px, TXT, GS.sheet_name(), wrap, record_ink)

# A link that has a key is the kit's key hint: the keycap pill teaches the key, the words say what it opens ("S  Core
# sync"). A link with no key stays plain words. The words are what the readability check measures.
func _link_in(parent: Control, t: String, cb: Callable, tip := "", record_ink := true) -> Button:
	var parts := t.strip_edges().rsplit(" ", true, 1)
	if parts.size() == 2 and parts[1] in LINK_KEYS:
		var words := parts[0].strip_edges()
		var hint := T3.key_hint(parts[1], words, k, cb, "link")
		hint.tooltip_text = tip
		hint.size_flags_horizontal = SIZE_SHRINK_BEGIN
		hint.set_meta("link_text", words)
		var w := hint.get_node("Hint/Words") as Label
		w.add_theme_font_size_override("font_size", _font_px(18))   # before the tree, so _fit_hint measures this size
		w.add_theme_color_override("font_color", TXT2)
		hint.custom_minimum_size.y = px(28)   # the 26 px keycap plus a hairline each side: a link row, not a control row
		_fit_hint(hint)
		parent.add_child(hint)
		if record_ink:
			ink.append({"node": w, "size": 18, "color": TXT2, "text": words})
		return hint
	var b := Button.new()
	b.text = t
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	GS.plain_button(b, k, 18, GS.sheet_body())
	b.add_theme_font_size_override("font_size", _font_px(18))
	b.add_theme_color_override("font_color", TXT2)
	b.add_theme_color_override("font_disabled_color", T3.colour(&"disabled"))
	for state in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(state, TXT)
	b.add_theme_stylebox_override("focus", UiF2.focus_box(k))
	b.tooltip_text = tip
	b.size_flags_horizontal = SIZE_SHRINK_BEGIN
	b.custom_minimum_size.y = px(30)
	b.pressed.connect(cb)
	parent.add_child(b)
	if record_ink:
		ink.append({"node": b, "size": 18, "color": TXT2, "text": b.text})
	return b

# T3.key_hint sizes itself before it is in the tree, where its words measure narrower than they draw (the keycap then
# runs into the next hint). Size it again from its row once the theme applies. A kit fix is reported to the Board.
func _fit_hint(hint: Button) -> void:
	hint.ready.connect(func() -> void:
		var row := hint.get_node("Hint") as Control
		hint.custom_minimum_size.x = maxf(hint.custom_minimum_size.x, row.get_combined_minimum_size().x), CONNECT_ONE_SHOT)

# An exit is a kit command button (dim words and an arrow cursor while the heir is unconfirmed).
func _exit_in(parent: Control, t: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = t
	T3.button(b, k, "cmd", 18)
	Kit.wire_sound(b, "quiet")
	b.size_flags_horizontal = SIZE_SHRINK_BEGIN
	b.pressed.connect(cb)
	parent.add_child(b)
	ink.append({"node": b, "size": 18, "color": TXT, "text": t})
	return b

func hover(node: Control, text: String) -> void:
	node.mouse_filter = MOUSE_FILTER_PASS; node.tooltip_text = text

# A meter is the kit's recessed slider track with its ember fill (the ST-4 slider's own art, read-only here) and engraved
# ticks for thresholds. The track keeps value, total and ticks as meta for the checks.
const METER_H := 10.0   # the kit slider track's 9-patch rims (5 px top and bottom) with no squeeze

func _meter_box(name_: String) -> StyleBoxTexture:
	var sb := T3.art_box(name_, k)
	sb.content_margin_top = 0; sb.content_margin_bottom = 0; sb.content_margin_left = 0; sb.content_margin_right = 0
	return sb

func _meter_in(parent: Control, value: float, total: float, h := METER_H, ticks: Array = []) -> Control:
	var track := Panel.new()
	track.add_theme_stylebox_override("panel", _meter_box("t3_slider_track"))
	track.mouse_filter = MOUSE_FILTER_IGNORE
	track.custom_minimum_size = Vector2(px(40), px(maxf(h, METER_H)))
	track.size_flags_horizontal = SIZE_EXPAND_FILL
	track.size_flags_vertical = SIZE_SHRINK_CENTER
	track.set_meta("value", value)
	track.set_meta("total", total)
	track.set_meta("ticks", ticks)
	var denom := maxf(1.0, total)
	var ratio_v := clampf(value / denom, 0.0, 1.0)
	var fill := Panel.new()
	fill.name = "Fill"
	fill.add_theme_stylebox_override("panel", _meter_box("t3_slider_fill"))
	fill.mouse_filter = MOUSE_FILTER_IGNORE
	fill.anchor_left = 0.0
	fill.anchor_top = 0.0
	fill.anchor_right = ratio_v
	fill.anchor_bottom = 1.0
	fill.visible = ratio_v > 0.0
	track.add_child(fill)
	var tick_w := maxf(1.0, k)
	var tick_pad := float(px(5))
	for tick in ticks:
		var ratio := clampf(float(tick) / denom, 0.0, 1.0)
		var mark := ColorRect.new()
		mark.color = T3.colour(&"edge_lit")
		mark.mouse_filter = MOUSE_FILTER_IGNORE
		mark.anchor_left = ratio
		mark.anchor_right = ratio
		mark.anchor_top = 0.0
		mark.anchor_bottom = 1.0
		mark.offset_left = -tick_w * 0.5
		mark.offset_right = tick_w * 0.5
		mark.offset_top = -tick_pad
		mark.offset_bottom = tick_pad
		track.add_child(mark)
	if ticks.is_empty():
		parent.add_child(track)
	else:
		var pad := MarginContainer.new()
		pad.mouse_filter = MOUSE_FILTER_IGNORE
		pad.size_flags_horizontal = SIZE_EXPAND_FILL
		pad.add_theme_constant_override("margin_top", px(5))
		pad.add_theme_constant_override("margin_bottom", px(5))
		pad.add_child(track)
		parent.add_child(pad)
	return track

func _vbox(sep: float) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", px(sep))
	return v

func _hbox(sep: float) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.size_flags_horizontal = SIZE_EXPAND_FILL
	h.add_theme_constant_override("separation", px(sep))
	return h

func _flow(h_sep: float, v_sep := 4.0) -> HFlowContainer:
	var f := HFlowContainer.new()
	f.size_flags_horizontal = SIZE_EXPAND_FILL
	f.add_theme_constant_override("h_separation", px(h_sep))
	f.add_theme_constant_override("v_separation", px(v_sep))
	return f

func _headline() -> String:
	if _lossless_defeat(): return "Run over"
	return str(C.WIN_TITLE.get(R["fac"], "Victory")) if d["victory"] else ("Run abandoned" if d["abandoned"] else "The fleet is lost")

# Issue 4054 A11: a defeat whose record counts no ship lost (a clean-run capture fixture, or a saved record from before
# losses were counted) never pairs "The fleet is lost" with "0 SHIPS LOST": the copy says only that the run is over.
func _lossless_defeat() -> bool:
	var st = R.get("stats")
	return not d["victory"] and not d["abandoned"] and st is Dictionary and int(C.z0(st.get("lost"))) == 0

func _empty_fleet() -> String:
	return "No bio-ships survive." if R.get("fac") == "chorus" else "No ships still flying."

func _outcome() -> String:
	if d["victory"]: return "Flagship defeated. Sector " + C.roman(R["sector"]) + " secured."
	if d["abandoned"]: return "The fleet stands down. Its deeds are recorded."
	if _lossless_defeat(): return "The expedition ends in Sector " + C.roman(R["sector"]) + "."
	return ("The last bio-ship falls silent in Sector " if R.get("fac") == "chorus" else "The last hull goes dark in Sector ") + C.roman(R["sector"]) + "."

func _first_loss() -> String:
	if d["victory"] or d["abandoned"] or int(C.META["stats"].get("losses", 0)) != 1: return ""
	return "FIRST EXPEDITION LOST. THE LESSONS STAY." if R["fac"] == "voidsworn" else "FIRST RUN COMPLETE. KNOWLEDGE CARRIES FORWARD."

func _figures() -> Array:
	var s: Dictionary = R["stats"]
	var figures := [[C.numstr(s["battles"]), "BATTLES WON"], [C.numstr(s["bosses"]), "FLAGSHIPS DESTROYED"], [C.numstr(s["kills"]), "ENEMY SHIPS DESTROYED"], [C.numstr(s.get("lost", 0)), "SHIPS LOST"]]
	if d.get("mins") != null: figures.append([C.numstr(d["mins"]) + "m", "PLAYED"])
	return figures

func _build() -> void:
	sheet_scroll = ScrollContainer.new()
	sheet_scroll.name = "DebriefScroll"
	sheet_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sheet_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# Defer follow_focus until after initial layout/focus so opening at Large/Larger
	# keeps the headline visible at the top while Tab navigation still scrolls smoothly.
	sheet_scroll.follow_focus = false
	add_child(sheet_scroll)
	_enable_scroll_follow_focus.call_deferred()

	var outer_margin := MarginContainer.new()
	outer_margin.name = "DebriefContent"
	outer_margin.size_flags_horizontal = SIZE_EXPAND_FILL
	var side_pad := 72.0 if width >= 1560.0 else (48.0 if width >= 1220.0 else 32.0)
	outer_margin.add_theme_constant_override("margin_left", px(side_pad))
	outer_margin.add_theme_constant_override("margin_right", px(side_pad))
	# Neon on PR 3931: the whole page, flagship slot and exits included, fits one 1080 screen (debrief_ledger_test checks it)
	outer_margin.add_theme_constant_override("margin_top", px(10))
	outer_margin.add_theme_constant_override("margin_bottom", px(10))
	sheet_scroll.add_child(outer_margin)
	sheet_content = outer_margin

	var two_col := width >= 1340.0
	var page_w := width - 2.0 * side_pad
	_right_w = (page_w - (48.0 if width >= 1560.0 else 32.0)) / 2.2 if two_col else page_w
	_mid_w = (page_w - 48.0) * 0.9 / 3.1 if two_col else page_w
	# Issue 4030 R2 (Ryan: "things are kinda squished together, especially text"): each band gets real room and a rule
	# between bands; the seven detail keys left the reading flow for one quiet row at the foot (_build_fleet).
	var page := _vbox(10.0 if two_col else 20.0)
	outer_margin.add_child(page)

	# 1. Header: first-loss notice, headline, outcome, and run ending.
	var header := _vbox(4.0)
	page.add_child(header)
	var first := _first_loss()
	if first != "":
		_words_in(header, first, 17, TXT2)
	var title := _headline()
	var h := _heading_in(header, title, 56)
	var context: String = ui._story_text() + "\nVictories so far: " + str(C.META["stats"].get("wins", 0)) + ".\nWon with: "
	var facs := []
	for fac in C.META["stats"].get("wonFacs", []): facs.append(str(C.FACTIONS[fac]["n"]))
	context += ", ".join(PackedStringArray(facs)) + "."
	hover(h, context)
	var outcome := _words_in(header, _outcome(), 22, TXT)
	Kit.set_text_role(outcome, "Run debrief", "outcome", k, "heading")
	var ending: String = C.runEnding(R, d["victory"], bool(d["abandoned"]))
	if ending != "":
		var end_lbl := _words_in(header, ending, 18, TXT2)
		Kit.set_text_role(end_lbl, "Run debrief", "ending", k, "body")

	page.add_child(T3.tick_divider(k, T3.IDENTITY))

	# 2. Middle band: What it bought + Admiral on the left, Priority training + Heirs on the right.
	var middle: BoxContainer = _hbox(48.0 if width >= 1560.0 else 32.0) if two_col else _vbox(18.0)
	page.add_child(middle)
	var left_col := _vbox(22.0)
	left_col.name = "LeftCol"
	var right_col := _vbox(10.0)
	right_col.name = "RightCol"
	if two_col: left_col.size_flags_stretch_ratio = 1.2   # the longer column (receipt, admiral, new this run) gets the width
	middle.add_child(left_col)
	middle.add_child(right_col)
	_build_renown(left_col)
	_build_admiral(left_col)
	_build_distinctions(left_col)
	_build_heirs(right_col)

	# 3. Recap figures + Run timeline.
	page.add_child(T3.tick_divider(k, T3.UTILITY))
	var recap := _vbox(6.0)
	page.add_child(recap)
	var figures := _figures()
	var fig_grid := GridContainer.new()
	fig_grid.size_flags_horizontal = SIZE_EXPAND_FILL
	fig_grid.columns = figures.size() if width >= 1120.0 else 3
	fig_grid.add_theme_constant_override("h_separation", px(18))
	fig_grid.add_theme_constant_override("v_separation", px(8))
	recap.add_child(fig_grid)
	for i in figures.size():
		var cell := _vbox(0.0)
		_words_in(cell, figures[i][0], 52, TXT, GS.num(), false)
		var caption := _words_in(cell, figures[i][1], 17, TXT3)
		if i == 3: hover(caption, _fallen_text())
		fig_grid.add_child(cell)
	_build_timeline(recap)

	# 4. Fleet record + Next run + Exits.
	page.add_child(T3.tick_divider(k, T3.UTILITY))
	_build_fleet(page, two_col)

func _enable_scroll_follow_focus() -> void:
	for _i in 2:
		if not is_inside_tree(): return
		await get_tree().process_frame
	if is_instance_valid(sheet_scroll):
		sheet_scroll.scroll_vertical = 0
		sheet_scroll.follow_focus = true
		# Issue 4030: no kit entry on this long page; its ember scan rule crossed the text (it read as a divider through
		# NEW THIS RUN).

func _compact_words(parent: Control, value: String, role: String, tint := TXT2, face: Font = null, style := "") -> Label:
	var l := Kit.role_label(value, "Run debrief", role, k, tint, face, style)
	parent.add_child(l)
	return l

func _build_compact() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, px(24))
	add_child(margin)
	var page = ui.vbox(10)
	margin.add_child(page)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	page.add_child(scroll)
	var body = ui.vbox(12)
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(body)
	if _first_loss() != "": _compact_words(body, _first_loss(), "hint")
	_compact_words(body, _headline().to_upper(), "title", TXT, GS.sheet_name())
	_compact_words(body, _outcome(), "outcome")
	var ending: String = C.runEnding(R, d["victory"], bool(d["abandoned"]))
	if ending != "": Kit.append_text(body, ending, "Run debrief", "ending", k)
	_compact_words(body, "WHAT IT BOUGHT", "heading", TXT, GS.sheet_name(), "heading")
	_compact_words(body, "Renown +" + C.numstr(R["carry"]["ren"]), "receipt", TXT)
	_unlock_progress(body, ui._end_afford(R))
	_mastery_progress(body, receipt.flown)
	_build_distinctions(body)
	var reward = ui.flow(10)
	for entry in [["Full receipt B", "renown"], ["The record R", "record"], ["View hull rewards V", "hulls"], ["View admiral line A", "lineage"]]:
		_link_in(reward, entry[0], open_detail.bind(entry[1]))
	body.add_child(reward)
	var training := _compact_words(body, "PRIORITY TRAINING", "heading", TXT, GS.sheet_name(), "heading")
	hover(training, HEIR_RULE)   # R177 (issue 4015): the rule is a hover, the cards carry it too
	var heirs = ui.flow(8)
	var current := str(C.META["heirs"].get(R["fac"], ""))
	for id in C.shadowAdmirals(R["fac"], R["admiral"]):
		var card := Button.new()
		card.text = ui._end_heir_label(id)
		card.pressed.connect(choose_heir.bind(str(id)))
		card.name = "Heir_" + str(id)
		card.set_meta("id", id)
		card.disabled = ui._end_confirmed
		_heir_style(card, ui._end_heir_pick == id)
		_set_heir_tip(card, str(id), current)   # issue 4054 B6: the compact card's hover follows the pick too
		cards.append(card)
		heirs.add_child(card)
	body.add_child(heirs)
	_compact_words(body, "RUN RECAP", "heading", TXT, GS.sheet_name(), "heading")
	for row in _figures():
		_compact_words(body, row[0] + "  " + row[1], "receipt", TXT2)
	timeline = _run_events()
	loss_records = _saved_losses()
	_mid_w = width - 48.0
	_build_loss_spotlight(body)
	var recap = ui.flow(10)
	for entry in [["Run timeline / Ship losses", "losses"], ["Full fleet F", "fleet"], ["Core sync S", "cores"], ["Hunter lesson L", "nemesis"]]:
		_link_in(recap, entry[0], open_detail.bind(entry[1]))
	body.add_child(recap)
	if not ui._end_confirmed: _compact_words(body, "Confirm priority training first.", "note")
	_compact_words(body, "NEXT RUN", "heading", TXT, GS.sheet_name(), "heading")
	var footer = ui.flow(12)
	page.add_child(footer)
	var next := "Confirm priority" if not ui._end_confirmed else ("Play as " + str(C.FACTIONS[d["next"]]["n"]) if d["next"] != null else "Pick the next faction")
	primary = Button.new()
	primary.text = next
	T3.go(primary, k, 20)
	Kit.wire_sound(primary, "primary")
	primary.pressed.connect(advance)
	primary.name = "ConfirmHeir"
	primary.set_meta("end_primary", true)
	footer.add_child(primary)
	for entry in [["Pick a faction", "newRunScreen"], ["Title screen", "title"]]:
		var b := _exit_in(footer, entry[0], ui._campaign_action.bind(entry[1]))
		b.disabled = not ui._end_confirmed
		b.tooltip_text = "Confirm priority training first." if b.disabled else ""
		exits.append(b)

func _run_events(kind := "battle_end") -> Array:
	# Stop at this run's end and start, never include events from a previous run.
	var events := []; var found_end := false
	for i in range(C.tel_log.size() - 1, -1, -1):
		if not C.tel_log[i] is Dictionary: continue
		var event: Dictionary = C.tel_log[i]
		if event.get("ev") == "run_end":
			if found_end: break
			found_end = true
		if event.get("ev") == "run_start": break
		if event.get("ev") == kind: events.push_front(event)
	return events

func _saved_losses() -> Array:
	var history = R.get("timeline")
	if not history is Array: return []
	return history.filter(func(record):
		if not record is Dictionary or record.get("kind") != "lost_ship": return false
		if not record.get("captain") is Dictionary or not record.get("assists") is Array: return false
		if not record.captain.has_all(["portrait_id", "full_name", "callsign"]): return false
		for key in ["battle", "round", "final_damage"]:
			if typeof(record.get(key)) not in [TYPE_INT, TYPE_FLOAT]: return false
		if record.has("sector") and typeof(record.sector) not in [TYPE_INT, TYPE_FLOAT]: return false
		if not record.has_all(["ship_name", "ship_class", "killer_ship_name", "killer_ship_class", "weapon_name", "hazard_name", "round", "battle", "final_damage"]): return false
		return record.assists.all(func(a): return a is Dictionary and a.has_all(["ship_name", "ship_class"]) and typeof(a.get("damage_share")) in [TYPE_INT, TYPE_FLOAT]))

# Combat records use settled battles + 1. Retreats do not advance that counter.
# For repeated attempts, only link a complete, ordered set of losses.
func _loss_groups() -> Array:
	var groups := []
	var battle := 1
	var first := 0
	for i in timeline.size():
		groups.append([])
		var event: Dictionary = timeline[i]
		if event.get("result") == "retreat" and i + 1 < timeline.size(): continue
		var records := loss_records.filter(func(r): return int(r.battle) == battle)
		var offset := 0
		for j in range(first, i + 1):
			var count := maxi(0, int(timeline[j].get("lost", 0)))
			groups[j] = records.slice(offset, offset + count)
			offset += count
		if offset != records.size():
			for j in range(first, i + 1): groups[j] = []
		first = i + 1
		battle += 1
	return groups

func _loss_link(chart: Control, x: float, records: Array) -> void:
	if records.is_empty(): return
	var link := Button.new()
	link.name = "LossCross"
	GS.plain_button(link, k, 17, GS.medium())
	link.add_theme_stylebox_override("focus", GS.ledger_focus(k))
	link.anchor_left = x
	link.anchor_right = x
	link.offset_left = -px(11)
	link.offset_right = px(11)
	link.offset_top = px(27)
	link.offset_bottom = px(49)
	link.tooltip_text = "View loss record: " + str(records[0].captain.full_name) if records.size() == 1 else "Choose a captain from this battle"
	link.gui_input.connect(func(event: InputEvent):
		if event is InputEventKey and event.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			link.accept_event()
			if event.pressed and not event.echo: link.pressed.emit())
	link.pressed.connect(func():
		if records.size() == 1: _open_killmail(records[0])
		else: open_detail("losses", records))
	Kit.wire_sound(link, "link")
	chart.add_child(link)

func _build_timeline(parent: VBoxContainer) -> void:
	var block := _vbox(3.0)
	parent.add_child(block)
	# The caption and the legend share the chart's head row (Neon on PR 3931: the page fits 1080 with a row to spare).
	var footer_row := _hbox(16.0)
	block.add_child(footer_row)
	var cap := _words_in(footer_row, "RUN TIMELINE", 17, TXT3, null, false)
	cap.size_flags_vertical = SIZE_SHRINK_CENTER
	timeline = _run_events()
	loss_records = _saved_losses()
	var groups := _loss_groups()
	var sectors_row := _hbox(8.0)
	block.add_child(sectors_row)
	for sector in range(1, 4):
		var label: String = "SECTOR " + C.roman(sector) if sector <= int(R["sector"]) else "UNREACHED"
		var caption := _words_in(sectors_row, label, 17, TXT3, GS.sheet_medium(), true)   # issue 4054 A11: words, not figures
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var chart := Control.new()
	chart.mouse_filter = MOUSE_FILTER_PASS
	chart.name = "RunTimeline"
	# #3005: the boss ring (radius 15) must stay inside the chart, not over the sector labels.
	chart.custom_minimum_size = Vector2(px(120), px(50))   # ring top 2 px, loss link bottom 49 px
	chart.size_flags_horizontal = SIZE_EXPAND_FILL
	var tips := []
	for event in timeline: tips.append("Sector " + C.roman(event.get("sector", 1)) + ": " + str(event.get("kind", "battle")) + ", " + str(event.get("result", "")) + ", " + C.numstr(event.get("lost", 0)) + (" bio-ships lost." if R.get("fac") == "chorus" else " ships lost."))
	if timeline.is_empty(): tips.append("The older run has no battle sequence recorded. Totals above are its saved figures.")
	chart.tooltip_text = "\n".join(PackedStringArray(tips))
	var nodes := []
	for sector in range(1, 4):
		var indices := range(timeline.size()).filter(func(i): return int(timeline[i].get("sector", 1)) == sector)
		for i in indices.size():
			var index: int = indices[i]
			var x := ((sector - 1) + float(i + 1) / (indices.size() + 1)) / 3.0
			nodes.append({"x": x, "event": timeline[index]})
			var records: Array = groups[index]
			if records.all(func(r): return int(r.get("sector", sector)) == sector):
				_loss_link(chart, x, records)
	chart.set_meta("events", nodes)
	var cy := 17.0
	chart.set_meta("mark_span", Vector2((cy - 16.0) * k, (cy + 26.0) * k))
	chart.draw.connect(func():
		chart.draw_line(Vector2(0, cy * k), Vector2(chart.size.x, cy * k), T3.colour(&"edge"), maxf(1, k))
		for sector in mini(3, int(R["sector"])):
			chart.draw_circle(Vector2(chart.size.x * sector / 3.0, cy * k), 7 * k, TXT2, false, maxf(1, k), true)
		for node in nodes:
			var x: float = chart.size.x * float(node["x"]); var e: Dictionary = node["event"]
			chart.draw_line(Vector2(x, (cy - 7) * k), Vector2(x, (cy + 7) * k), TXT2, maxf(1, k))
			if e.get("kind") == "boss" and e.get("result") == "win": chart.draw_circle(Vector2(x, cy * k), 15 * k, TXT, false, maxf(1, k), true)
			if int(e.get("lost", 0)) > 0:
				chart.draw_line(Vector2(x - 5 * k, (cy + 16) * k), Vector2(x + 5 * k, (cy + 26) * k), T3.colour(&"danger"), maxf(1, k))
				chart.draw_line(Vector2(x - 5 * k, (cy + 26) * k), Vector2(x + 5 * k, (cy + 16) * k), T3.colour(&"danger"), maxf(1, k)))
	chart.resized.connect(func(): chart.queue_redraw())
	block.add_child(chart)
	# Issue 4054 B6: the legend draws the chart's own marks (the battle tick, the flagship ring, the loss cross) in place of
	# the typed stand-ins |, O and x.
	if timeline.is_empty():
		var leg_lbl := _words_in(footer_row, "Battle sequence unavailable for this older run. Saved totals above.", 17, TXT2)
		leg_lbl.size_flags_vertical = SIZE_SHRINK_CENTER
	else:
		var leg := _hbox(6.0)
		leg.name = "TimelineLegend"
		leg.size_flags_vertical = SIZE_SHRINK_CENTER
		footer_row.add_child(leg)
		for pair in [["tick", "Battle"], ["ring", "Flagship kill"], ["cross", "Loss"]]:
			leg.add_child(_legend_mark(str(pair[0])))
			var w := _words_in(leg, str(pair[1]), 17, TXT2, null, false)
			w.size_flags_vertical = SIZE_SHRINK_CENTER
			var gap := Control.new()
			gap.mouse_filter = MOUSE_FILTER_IGNORE
			gap.custom_minimum_size.x = px(8)
			leg.add_child(gap)
		# Issue 4054 A11: a defeat with no ship lost ends the run without claiming the fleet was lost.
		var end_text := "HOME" if d["victory"] else ("STOOD DOWN" if d["abandoned"] else ("RUN ENDED" if _lossless_defeat() else "FLEET LOST"))
		var end_word := _words_in(leg, end_text, 17, TXT2, null, false)
		end_word.name = "TimelineOutcome"
		end_word.size_flags_vertical = SIZE_SHRINK_CENTER
	if not loss_records.is_empty():
		var open_losses := func():
			if loss_records.size() == 1: _open_killmail(loss_records[0])
			else: open_detail("losses")
		var tip := str(loss_records[0]["ship_name"]) if loss_records.size() == 1 else "Open the record of each lost ship."
		var losses := _link_in(footer_row, "Loss records (%d)" % loss_records.size(), open_losses, tip)
		losses.name = "TimelineLossRecords"
		losses.size_flags_vertical = SIZE_SHRINK_CENTER
	else:
		var tl_link := _link_in(footer_row, "Run timeline", open_detail.bind("losses"))
		tl_link.size_flags_vertical = SIZE_SHRINK_CENTER

# One legend mark, drawn as the timeline draws it, in a 17 px box (the text floor).
func _legend_mark(kind: String) -> Control:
	var m := Control.new()
	m.name = "Legend_" + kind
	m.mouse_filter = MOUSE_FILTER_IGNORE
	m.custom_minimum_size = Vector2(px(17), px(17))
	m.size_flags_vertical = SIZE_SHRINK_CENTER
	m.draw.connect(_draw_legend_mark.bind(m, kind))
	return m

func _draw_legend_mark(m: Control, kind: String) -> void:
	T3.draw_legend_mark(m, m.size * 0.5, minf(m.size.x, m.size.y) * 0.42, kind, maxf(1, k), TXT2, TXT)

func _open_killmail(record: Dictionary) -> void:
	Killmail.open(self, record, k, C.clsName)

# ---------------------------------------------------------------- Wave 2D (issue 4015): the named loss spotlight
# Lost ships by name on the page itself, not only behind a link: the latest loss as a chip (the captain's face, the ship's
# name, its hull silhouette and when it went), earlier losses as faces, then "+N" for any the row has no room for. One
# constant-height row in every state: no losses is the kit's O mark and "No ships lost". Nothing here writes the run; a
# face with a saved loss record opens that record (the same read-only card as the timeline's cross).
const SPOT_H := 48.0                  # design px: one row, a 40 x 48 face beside two 17 px lines
const SPOT_FACE := Vector2(40, 48)
const SPOT_HULL := Vector2(48, 18)
const SPOT_GAP := 8.0
const SPOT_PLUS := 44.0               # design px kept for the "+N" figure

func _spot_entries() -> Array:
	# The latest first. A saved loss record (issue 2078) when the run has them, else the fallen captains (older runs).
	var out := []
	for record in loss_records:
		out.push_front(_spot_from_record(record))
	if not out.is_empty(): return out
	for f in R.get("fallen", []):
		if not (f is Dictionary) or not (f.get("cap") is Dictionary): continue
		var saved = f.get("loss")
		if saved is Dictionary and saved.get("captain") is Dictionary and saved.has_all(["ship_name", "battle", "round"]):
			out.push_front(_spot_from_record(saved))
			continue
		var cap: Dictionary = f["cap"]
		out.push_front({"ship": str(f.get("ship", "")), "cls": "", "tpl": "", "face": str(cap.get("portrait_id", "")),
			"captain": str(cap.get("full_name", "")), "when": "Sector " + C.roman(int(f.get("sector", R.get("sector", 1)))),
			"cause": "", "record": {}})
	return out

func _spot_from_record(record: Dictionary) -> Dictionary:
	var cap: Dictionary = record["captain"]
	return {"ship": str(record["ship_name"]), "cls": str(record.get("ship_class", "")), "tpl": str(record.get("ship_template", "")),
		"face": str(cap.get("portrait_id", "")), "captain": str(cap.get("full_name", "")),
		"when": "Battle %d, round %d" % [int(record["battle"]), int(record["round"])],
		"cause": Killmail.cause_line(record, C.clsName), "record": record}

func _spot_hull(e: Dictionary) -> Texture2D:
	var tpl: String = e["tpl"]
	var cls: String = e["cls"] if e["cls"] != "" else str(C.HULLS.get(tpl, {}).get("cls", ""))
	if cls == "": return null
	var fac: String = str(C.factionOfTpl(tpl)) if C.HULLS.has(tpl) else str(R.get("fac", ""))
	return Kit.silhouette(HT.code_for(fac, cls))

func _spot_tip(e: Dictionary) -> String:
	var lines := [str(e["ship"]) + ((", " + str(C.clsName(e["cls"]))) if e["cls"] != "" else "")]
	if e["captain"] != "": lines.append("Captain " + str(e["captain"]))
	lines.append(str(e["when"]))
	if e["cause"] != "": lines.append(str(e["cause"]))
	if not e["record"].is_empty(): lines.append("Click for the loss record.")
	return "\n".join(PackedStringArray(lines))

func _spot_text_w(t: String) -> float:
	return GS.sheet_body().get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_px(17)).x / k

func _spot_click(node: Control, record: Dictionary) -> void:
	if record.is_empty(): return
	node.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	node.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			node.accept_event()
			_open_killmail(record))

func _build_loss_spotlight(parent: Control) -> HBoxContainer:
	var entries := _spot_entries()
	var lost := maxi(entries.size(), int(R["stats"].get("lost", 0)))
	var noun := "bio-ship" if R.get("fac") == "chorus" else "ship"
	var spot := HBoxContainer.new()
	spot.name = "LossSpotlight"
	spot.add_theme_constant_override("separation", px(SPOT_GAP))
	spot.custom_minimum_size.y = px(SPOT_H)
	spot.size_flags_horizontal = SIZE_EXPAND_FILL
	spot.set_meta("losses", lost)
	spot.set_meta("named", entries.size())
	parent.add_child(spot)
	hover(spot, _fallen_text())   # R177: the captains-lost line is this row's hover
	if entries.is_empty():
		spot.add_child(T3.glyph(k, &"full" if lost == 0 else &""))
		var words: String = ("No " + noun + "s lost") if lost == 0 else (C.numstr(lost) + " " + noun + ("" if lost == 1 else "s") + " lost")
		_words_in(spot, words, 17, TXT2, null, false).size_flags_vertical = SIZE_SHRINK_CENTER
		spot.set_meta("faces", 0)
		return spot
	# The latest loss, named.
	var e: Dictionary = entries[0]
	var chip := HBoxContainer.new()
	chip.name = "LossSpot"
	chip.add_theme_constant_override("separation", px(SPOT_GAP))
	chip.tooltip_text = _spot_tip(e)
	chip.mouse_filter = MOUSE_FILTER_PASS
	spot.add_child(chip)
	_spot_click(chip, e["record"])
	var face := Killmail.face(str(e["face"]), k, SPOT_FACE)
	face.name = "SpotFace"
	face.size_flags_vertical = SIZE_SHRINK_CENTER
	chip.add_child(face)
	var words := VBoxContainer.new()
	words.mouse_filter = MOUSE_FILTER_IGNORE
	words.add_theme_constant_override("separation", 0)
	words.size_flags_vertical = SIZE_SHRINK_CENTER
	chip.add_child(words)
	var name_w := _spot_text_w(e["ship"])
	var line_w := SPOT_HULL.x + 6.0 + _spot_text_w(e["when"])
	var chip_w := SPOT_FACE.x + SPOT_GAP + maxf(name_w, line_w)
	var ship_lbl := _words_in(words, str(e["ship"]), 17, TXT, null, chip_w > _mid_w)
	ship_lbl.name = "SpotShip"
	var line := HBoxContainer.new()
	line.mouse_filter = MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", px(6))
	words.add_child(line)
	var hull := TextureRect.new()
	hull.name = "SpotHull"
	hull.texture = _spot_hull(e)
	hull.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	hull.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hull.custom_minimum_size = Vector2(px(SPOT_HULL.x), px(SPOT_HULL.y))
	hull.size_flags_vertical = SIZE_SHRINK_CENTER
	hull.mouse_filter = MOUSE_FILTER_IGNORE
	line.add_child(hull)
	_words_in(line, str(e["when"]), 17, TXT2, null, false).name = "SpotWhen"
	# Earlier losses as faces, as many as the row has room for, then "+N".
	var room := _mid_w - chip_w - SPOT_GAP
	var faces := 0
	for i in range(1, entries.size()):
		var left_after := lost - 1 - (faces + 1)
		var need := SPOT_FACE.x + SPOT_GAP + ((SPOT_PLUS + SPOT_GAP) if left_after > 0 else 0.0)
		if room < need: break
		room -= SPOT_FACE.x + SPOT_GAP
		faces += 1
		var other: Dictionary = entries[i]
		var thumb := Killmail.face(str(other["face"]), k, SPOT_FACE)
		thumb.name = "LossFace%d" % i
		thumb.size_flags_vertical = SIZE_SHRINK_CENTER
		thumb.mouse_filter = MOUSE_FILTER_PASS
		thumb.tooltip_text = _spot_tip(other)
		_spot_click(thumb, other["record"])
		spot.add_child(thumb)
	var rest := lost - 1 - faces
	if rest > 0:
		var more := _words_in(spot, "+" + C.numstr(rest), 17, TXT2, GS.num(), false)
		more.name = "SpotMore"
		more.size_flags_vertical = SIZE_SHRINK_CENTER
		var names := []
		for i in range(1 + faces, entries.size()): names.append(str(entries[i]["ship"]) + ", " + str(entries[i]["when"]))
		if lost > entries.size(): names.append(C.numstr(lost - entries.size()) + " more " + noun + ("" if lost - entries.size() == 1 else "s") + " lost; their captains escaped or were not recorded.")
		hover(more, "\n".join(PackedStringArray(names)) + "\nRun timeline / Ship losses lists every loss.")
	spot.set_meta("faces", 1 + faces)
	return spot

# Issue 4030: each unlock is one line ("Torben Hark · Alternate fleet unlocked"); what it grants (the hull list, the
# command, the perk's effect) is that line's hover.
func _build_distinctions(parent: VBoxContainer) -> void:
	var story = ui._story()
	var badges: Array = []   # [line, hover]
	for text in (story.distinctions(R) if story != null else []):   # "Medal: Oath Kept. Burn out ..." -> the title, then hover
		badges.append([str(text).get_slice(". ", 0).trim_suffix("."), str(text)])
	var hulls := []
	for event in _run_events("arc_unlock"): hulls.append(event.id)
	for id in C.META.variants:
		if C.jt(C.META.variants[id]) and not C.jt(ui._end_owned.variants.get(id)): hulls.append(id)
	for id in hulls:
		if C.HULL_VARIANTS.has(id):
			var hull: Dictionary = C.HULL_VARIANTS[id]
			badges.append(["%s · Hull variant unlocked" % hull.n, str(hull.d)])
	for id in C.META.admirals:
		if C.ADMIRALS.has(id) and C.jt(C.META.admirals[id]) and not C.jt(ui._end_owned.admirals.get(id)):
			badges.append(["%s · Admiral unlocked" % C.ADMIRALS[id].n, str(C.ADMIRALS[id].d)])
	_perks(badges, receipt.flown, float(R.carry.mxGain))
	for row in receipt.shadow:
		if float(row.xp) > 0: _perks(badges, row, float(row.xp))
	if badges.is_empty(): return
	var awards := _vbox(5)
	parent.add_child(awards)
	_heading_in(awards, "New this run", 28)
	for badge: Array in badges:
		var l := _words_in(awards, badge[0], 17, TXT2, null, false)   # DB1's 17 detail size
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.size_flags_horizontal = SIZE_EXPAND_FILL
		hover(l, badge[1] if badge[1].begins_with(badge[0]) else badge[0] + "\n" + badge[1])

func _perks(badges: Array, line: Dictionary, gain: float) -> void:
	var id: String = line.id
	var total := float(line.get("total", line.xp))
	var thresholds: Array = C.masteryThresholds(id)
	var who: String = C.ADMIRALS[id].n
	for level in range(1, int(line.level) + 1):
		if float(thresholds[level]) <= total - gain: continue
		var perk: Dictionary = C.masteryPerk(level)
		var effect: String = perk.d
		if level == 1:
			var plan: Dictionary = C.altFleetPlan(id, R.fac)
			var ships := PackedStringArray()
			for tpl in plan.fleet: ships.append(C.HULLS[tpl].n)
			if plan.mod != null: ships.append(C.MODULES[plan.mod].n)
			effect += " " + ", ".join(ships) + "."
		elif level == 3:
			var cmd = C.altCommand(id)
			if cmd != null: effect += " %s. %s" % [cmd.n, ui._cmd_text(cmd, R.fac)]
		badges.append(["%s · %s unlocked" % [who, perk.n], effect])
	for i in int(line.capLevel):
		if float(C.CAPSTONE_MASTERY_XP[i]) <= total - gain: continue
		var perk: Dictionary = C.CAPSTONE_MASTERY_PERKS[i]
		var sig = C.capstoneSignature(id) if i == 2 else null
		badges.append(["%s · %s unlocked" % [who, perk.n], ("%s. %s" % [sig.n, sig.d]) if sig != null else str(perk.d)])

func _unlock_progress(block: VBoxContainer, aff: Array) -> Control:
	var balance := float(C.META.get("renown", 0))
	var next: Dictionary = aff[3]
	var target: Dictionary = aff[0]
	if R.carry.has("victoryReward"):
		_words_in(block, "Victory reward: " + str(C.VICTORY_REWARDS[R.carry.victoryReward].n), 20, TXT)
	if not target.is_empty() and balance >= float(target.cost):
		_words_in(block, "Affordable now: %s (%s Renown)" % [target.n, C.numstr(target.cost)], 17)
	# Wave 2D (issue 4015): the meter and its exact threshold share one row, vault before this run > vault now / next unlock.
	var meter_row := _hbox(10.0)
	meter_row.name = "RenownThresholdRow"
	block.add_child(meter_row)
	var bar := _meter_in(meter_row, balance, float(next.get("cost", maxf(1, balance))))
	bar.name = "NextUnlock"
	if not next.is_empty():
		var was := float(receipt.get("balance", balance)) - float(R.carry.get("ren", 0))
		var readout := _threshold(meter_row, was, balance, float(next.cost), "")
		readout.name = "RenownThreshold"
		hover(readout, "Vault before this run: %s Renown.\nVault now: %s Renown.\nNext unlock: %s at %s Renown." % [C.numstr(maxf(0.0, was)), C.numstr(balance), next.n, C.numstr(next.cost)])
	if not next.is_empty():
		_words_in(block, "Next unlock: %s. %s Renown to go." % [next.n, C.numstr(float(next.cost) - balance)], 18, TXT)
	else:
		_words_in(block, "All rewards owned" if target.is_empty() else "All rewards within reach", 17)
	return bar

# ---------------------------------------------------------------- Wave 2D (issue 4015): the threshold readout
# A figure before this run, the kit's chevron, the figure now and the next threshold ("26 > 34 / 60"), led by the kit's
# delta shape when the figure moved (solid ember up when it grew, a hollow steel outline down when it fell, an empty
# glyph box when it held, so the row keeps its width). Words in the kit's quiet and full text; the details are a hover.
# compact drops the figure before this run when the row would not fit its column.
func _threshold(parent: Control, was: float, now: float, next: float, unit: String, compact := false, record_ink := true) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", px(4))
	row.size_flags_horizontal = SIZE_SHRINK_CENTER
	row.size_flags_vertical = SIZE_SHRINK_CENTER
	row.mouse_filter = MOUSE_FILTER_IGNORE
	parent.add_child(row)
	was = maxf(0.0, was)
	var moved := not is_equal_approx(was, now)
	row.add_child(T3.glyph(k, (&"up_better" if now > was else &"down_worse") if moved else &""))
	var tail: String = C.numstr(snapped(now, 0.1)) + " / " + C.numstr(snapped(next, 0.1)) + ((" " + unit) if unit != "" else "")   # issue 4054 B6: one decimal at most
	if moved and not compact:
		var w := _words_in(row, C.numstr(snapped(was, 0.1)), 17, TXT2, GS.num(), false, record_ink)
		w.name = "Was"
		row.add_child(T3.glyph(k, &"chevron"))
	var t := _words_in(row, tail, 17, TXT, GS.num(), false, record_ink)
	t.name = "NowNext"
	row.set_meta("was", was)
	row.set_meta("now", now)
	row.set_meta("next", next)
	return row

# The design width a threshold readout needs at 17 px (two glyph boxes, its figures and its gaps).
func _threshold_w(was: float, now: float, next: float, unit: String, with_was: bool) -> float:
	var f := GS.num(); var fs := _font_px(17)
	var tail: String = C.numstr(snapped(now, 0.1)) + " / " + C.numstr(snapped(next, 0.1)) + ((" " + unit) if unit != "" else "")
	var w := f.get_string_size(tail, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x / k + T3.MARK_SIZE + 4.0
	if with_was: w += f.get_string_size(C.numstr(snapped(was, 0.1)), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x / k + T3.MARK_SIZE + 8.0
	return w + 2.0

func _mastery_progress(parent: VBoxContainer, line: Dictionary) -> void:
	var xp_row := _hbox(12.0)
	parent.add_child(xp_row)
	var lv := _words_in(xp_row, "LEVEL " + str(line.level), 17, TXT3, GS.sheet_medium(), false)
	lv.size_flags_vertical = SIZE_SHRINK_CENTER
	var total := float(line.next) if line.next != null else maxf(1, float(line.xp))
	_meter_in(xp_row, float(line.xp), total).name = "NextMastery"
	# Issue 4054 A11: XP figures at most one decimal place, and the threshold spaced as everywhere else ("a / b").
	var text: String = "+%s Mastery XP" % C.numstr(snappedf(float(R.carry.mxGain), 0.1))
	if line.next != null:
		var perk: Dictionary = C.capstoneMasteryPerk(int(line.capLevel) + 1) if C.inheritanceNextIsCap(line) else C.masteryPerk(int(line.level) + 1)
		text += " (%s / %s). Next perk: %s in %s XP." % [C.numstr(snappedf(float(line.xp), 0.1)), C.numstr(snappedf(float(line.next), 0.1)), perk.n, C.numstr(snappedf(float(line.remaining), 0.1))]
	else:
		text += ". Full mastery." if line.hasCap else ". Current level cap reached."
	_words_in(parent, text, 18, TXT)

func _build_renown(parent: VBoxContainer) -> void:
	var block := _vbox(6.0)
	parent.add_child(block)
	_heading_in(block, "What it bought", 30)
	var cy: Dictionary = R["carry"]; var balance := float(C.META.get("renown", receipt["balance"]))
	var nums_row := _hbox(12.0)
	block.add_child(nums_row)
	var left_pair := HBoxContainer.new()
	left_pair.add_theme_constant_override("separation", px(12))
	nums_row.add_child(left_pair)
	var earned := _words_in(left_pair, C.numstr(cy["ren"]), 48, TXT, GS.num(), false)
	var earned_cap := _words_in(left_pair, "Renown earned this run", 20, TXT2, null, false)   # issue 4054 B6: name the currency
	earned_cap.size_flags_vertical = SIZE_SHRINK_CENTER
	var nums_gap := Control.new()
	nums_gap.size_flags_horizontal = SIZE_EXPAND_FILL
	nums_gap.mouse_filter = MOUSE_FILTER_IGNORE
	nums_row.add_child(nums_gap)
	var right_pair := HBoxContainer.new()
	right_pair.add_theme_constant_override("separation", px(12))
	nums_row.add_child(right_pair)
	var vault_cap := _words_in(right_pair, "Renown in the vault", 20, TXT2, null, false)
	vault_cap.size_flags_vertical = SIZE_SHRINK_CENTER
	_words_in(right_pair, C.numstr(balance), 48, TXT, GS.num(), false)
	var breakdown: String = "What this " + ("victory" if d["victory"] else "death") + " bought:\n" + C.numstr(float(R["stats"]["battles"]) * 2) + " from battles, " + C.numstr(float(R["stats"]["elites"]) * 4) + " from elites, " + C.numstr(float(R["stats"]["bosses"]) * 15) + " from flagships, " + C.numstr(floor(float(R["stats"]["kills"]) / 4)) + " from kills, " + C.numstr((float(R["sector"]) - 1) * 5) + " for sectors reached.\n"
	# issue 3786: endRun pays round(base x Threat) first, then lifts a settled combat loss to 8. Show both steps in that
	# order so the hover sums to the headline; the figures are worked the same way endRun works them.
	var hl := float(C.z0(cy.get("hl")))
	if hl > 0:
		var base := float(C.runRenownOf(R))
		var threat_add := float(C.jsround(base * (1.0 + 0.1 * hl))) - base
		if threat_add != 0: breakdown += "%s%s for Threat %s (x%s, rounded).\n" % ["+" if threat_add > 0 else "", C.numstr(threat_add), C.numstr(hl), C.numstr(1 + 0.1 * hl)]
	if float(C.z0(cy.get("participation"))) > 0: breakdown += "+%s Renown for combat participation.\n" % C.numstr(cy["participation"])
	breakdown += "Full receipt B."
	hover(earned, breakdown)
	var aff: Array = ui._end_afford(R); var target: Dictionary = aff[0]; var next: Dictionary = aff[3]; var affordable_now: Array = aff[4]
	var bar := _unlock_progress(block, aff)
	var detail: String = (str(target.get("n", "")) + " - " + C.numstr(target["cost"])) if not target.is_empty() else ("Playtest: everything unlocked. Earnings recorded." if C.playtestAll() else "All rewards owned")
	var reward_lines := [detail, str(next.get("n", "")), str(aff[1]) + " rewards newly within reach."]
	for item in affordable_now: reward_lines.append(str(item["n"]) + ": " + C.numstr(item["cost"]) + " renown")
	if float(cy["hl"]) > 0: reward_lines.append("Threat " + C.numstr(cy["hl"]) + ": renown paid at x" + C.numstr(1 + 0.1 * float(cy["hl"])) + ".")
	if float(cy["ren"]) == 0: reward_lines.append("No renown earned this run.")
	hover(bar, "\n".join(PackedStringArray(reward_lines)) + "\nSpend renown P. Full receipt B. View hull rewards V.")
	earned.tooltip_text += "\n" + bar.tooltip_text

func _build_admiral(parent: VBoxContainer) -> void:
	var id := str(R["admiral"]); var line: Dictionary = receipt["flown"]
	var row := _hbox(16.0)
	parent.add_child(row)
	var portrait := TextureRect.new()
	portrait.texture = Portraits.face(id, int(line["level"]), int(line.get("capLevel", 0)))
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait.name = "DebriefAdmiral"
	portrait.custom_minimum_size = Vector2.ONE * px(104)
	portrait.size_flags_vertical = SIZE_SHRINK_BEGIN
	row.add_child(portrait)
	hover(portrait, "View admiral line A.\n+" + C.numstr(snappedf(float(R["carry"]["mxGain"]), 0.1)) + " XP this run.\nRecorded skills: " + ", ".join(PackedStringArray(line["chosen"])))
	portrait.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT: open_detail("lineage"))
	var info := _vbox(5.0)
	row.add_child(info)
	_heading_in(info, str(C.ADMIRALS[id]["n"]), 30)
	_mastery_progress(info, line)

func _build_heirs(parent: VBoxContainer) -> void:
	var heading := _heading_in(parent, "Priority training", 30)
	var ids: Array = C.shadowAdmirals(R["fac"], R["admiral"])
	var current := str(C.META["heirs"].get(R["fac"], ""))
	if not ids.is_empty():
		var card_row := _hbox(12.0)
		parent.add_child(card_row)
		for i in ids.size():
			var id := str(ids[i])
			var slot := MarginContainer.new()
			slot.size_flags_horizontal = SIZE_EXPAND_FILL
			slot.size_flags_vertical = SIZE_FILL
			card_row.add_child(slot)

			var card := Button.new()
			card.disabled = ui._end_confirmed
			GS.button_pointer(card)
			card.name = "Heir_" + id
			card.set_meta("id", id)
			_heir_style(card, ui._end_heir_pick == id)
			card.size_flags_horizontal = SIZE_EXPAND_FILL
			card.size_flags_vertical = SIZE_EXPAND_FILL
			card.custom_minimum_size.y = px(252)
			slot.add_child(card)
			cards.append(card)
			card.pressed.connect(func(): choose_heir(id))

			var pad := MarginContainer.new()
			pad.mouse_filter = MOUSE_FILTER_IGNORE
			pad.size_flags_horizontal = SIZE_EXPAND_FILL
			pad.size_flags_vertical = SIZE_EXPAND_FILL
			for side in ["left", "right"]:
				pad.add_theme_constant_override("margin_" + side, px(10))
			pad.add_theme_constant_override("margin_top", px(13))   # clear of the kit button's 11 px lit top rim
			pad.add_theme_constant_override("margin_bottom", px(8))
			slot.add_child(pad)

			var cv := _vbox(3.0)
			cv.mouse_filter = MOUSE_FILTER_IGNORE
			pad.add_child(cv)
			# Issue 4054 A11: every card names its training rate (the named heir 50%, the rest 25%), and the active focus
			# keeps its tag; the line follows the pick before Confirm. text_quiet: 4.5:1 on the raised face (Neon).
			var rate_lbl := _words_in(cv, _heir_rate_text(id, current), 17, TXT2, null, false)
			rate_lbl.name = "TrainingRate"
			rate_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			rate_lbl.clip_text = true
			rate_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			card.set_meta("rate_label", rate_lbl)
			card.set_meta("current", current)
			var crest := TextureRect.new()
			crest.texture = Portraits.crest(id)
			crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			crest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			crest.mouse_filter = MOUSE_FILTER_IGNORE
			crest.custom_minimum_size = Vector2(px(112), px(96))
			crest.size_flags_horizontal = SIZE_SHRINK_CENTER
			cv.add_child(crest)
			var ranked: String = ui._end_heir_label(id); var comma := ranked.rfind(", ")
			var name_lbl := _heading_in(cv, ranked.substr(0, comma), 28)
			name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			var rank := _words_in(cv, ranked.substr(comma + 2), 17, TXT2)
			rank.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			var stretch := Control.new()
			stretch.size_flags_vertical = SIZE_EXPAND_FILL
			stretch.mouse_filter = MOUSE_FILTER_IGNORE
			cv.add_child(stretch)
			var line: Dictionary = C.inheritanceLine(id)
			var total := float(line["next"]) if line["next"] != null else maxf(1.0, float(line["xp"]))
			_meter_in(cv, float(line["xp"]), total)
			var gain := 0.0
			for row in receipt["shadow"]:
				if str(row["id"]) == id: gain = float(row["xp"])
			if line["next"] != null:
				# Wave 2D (issue 4015): the next heir threshold up front, shadow XP before this run > now / next level.
				var now_xp := float(line["xp"]); var next_xp := float(line["next"])
				var card_w := (_right_w - 12.0 * (ids.size() - 1)) / float(ids.size()) - 20.0
				var narrow := _threshold_w(now_xp - gain, now_xp, next_xp, "XP", true) > card_w
				var heir_row := _threshold(cv, now_xp - gain, now_xp, next_xp, "XP", narrow)
				heir_row.name = "HeirThreshold"
			else:
				var shadow: String = C.numstr(snapped(float(line["xp"]), 0.1)) + " shadow XP"
				var shadow_lbl := _words_in(cv, shadow, 17, TXT2, GS.num())
				shadow_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_set_heir_tip(card, str(id), current)
	else:
		_words_in(parent, "No benched admirals to name. Confirm to continue.", 20, TXT2)
	# R177 (issue 4015): the standing rule ("Whoever is named earns double for this line.") is the heading's hover; the
	# note line keeps only a status (named, or none set) and its room, so Confirm never moves the page.
	hover(heading, HEIR_RULE + "\nPick a card or press 1 to 3, then confirm.")
	var note := "Named: " + str(C.ADMIRALS[ui._end_heir_pick]["n"]) if ui._end_confirmed and ui._end_heir_pick != "" else ""
	if current == "" and not ui._end_confirmed: note = "No priority admiral set. Confirm selection to continue."
	if note != "":
		_words_in(parent, note, 17, TXT2)
	else:
		var room := Control.new()
		room.name = "HeirNoteRoom"
		room.mouse_filter = MOUSE_FILTER_IGNORE
		room.custom_minimum_size.y = ceilf(GS.sheet_body().get_height(_font_px(17)))
		parent.add_child(room)
	# The one ember box (DB1): the kit's filled go button. Long faction names wrap inside it rather than squeeze.
	primary = Button.new()
	primary.name = "ConfirmHeir"
	primary.set_meta("end_primary", true)
	primary.text = "CONFIRM PRIORITY" if not ui._end_confirmed else ("PLAY AS " + str(C.FACTIONS[d["next"]]["n"]).to_upper() if d["next"] != null else "PICK THE NEXT FACTION")
	T3.go(primary, k, UiF2.CTA_SIZE)
	Kit.wire_sound(primary, "primary")
	primary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	primary.size_flags_horizontal = SIZE_EXPAND_FILL
	primary.custom_minimum_size.y = px(56)
	parent.add_child(primary)
	primary.pressed.connect(advance)

func choose_heir(id: String) -> void:
	if ui._end_confirmed: return
	ui._end_heir_pick = id
	for card in cards:
		_heir_style(card, card.get_meta("id") == id)
		if card.has_meta("rate_label"):   # compact cards have no rate line (get_meta with a null default logs an error)
			var rate_lbl = card.get_meta("rate_label")
			if rate_lbl is Label and is_instance_valid(rate_lbl):
				rate_lbl.text = _heir_rate_text(str(card.get_meta("id")), str(card.get_meta("current", "")))
		if card.has_meta("tip_base"):
			card.tooltip_text = str(card.get_meta("tip_base")) + "\n" + _heir_tip_rate(str(card.get_meta("id")), str(card.get_meta("current", "")))

# Issue 4054 A11: an heir card's rate line: whoever is named (the pick, else the standing heir) trains at 50%.
func _heir_rate_text(id: String, current: String) -> String:
	var named: String = str(ui._end_heir_pick) if str(ui._end_heir_pick) != "" else current
	return ("ACTIVE FOCUS · " if id == current else "") + ("50% XP" if id == named else "25% XP")

# Issue 4054 B6: an heir card's hover, full or compact: its fixed facts (rank, shadow XP, this run's share) kept as
# tip_base, then the rate line for the pick on screen, which choose_heir rebuilds when the pick changes.
func _set_heir_tip(card: Control, id: String, current: String) -> void:
	var line: Dictionary = C.inheritanceLine(id)
	var tip: String = str(ui._end_heir_label(id)) + ". Total " + C.numstr(snapped(float(line["xp"]), 0.1)) + " shadow XP. " + ("Fully mastered." if line["next"] == null else C.numstr(snapped(float(line["remaining"]), 0.1)) + " XP to next level.")
	for row in receipt["shadow"]:
		if str(row["id"]) == id: tip += "\n+" + C.numstr(snapped(float(row["xp"]), 0.1)) + " shadow XP this run (Level " + C.numstr(row["level"]) + ")." + (" Priority training: 50%." if float(row["rate"]) == 0.5 else " Benched: 25%.")
	card.set_meta("current", current)
	card.set_meta("tip_base", tip)
	card.tooltip_text = tip + "\n" + _heir_tip_rate(id, current)

# Issue 4054 B6: the heir card's hover line on its rate, true for the pick on screen: only the named admiral is promised 50%.
func _heir_tip_rate(id: String, current: String) -> String:
	var named: String = str(ui._end_heir_pick) if str(ui._end_heir_pick) != "" else current
	if id == named:
		return "Active focus. Confirming keeps this admiral on 50% shadow XP." if id == current else "Picked. Confirming names this admiral for 50% shadow XP."
	if id == current:
		return "Active focus until you confirm. Another admiral is picked, so this one drops to 25% shadow XP."
	return "Benched at 25% shadow XP. Pick this card to name this admiral for 50%."

# An heir crest card is a kit command button; the named heir rests on the kit's active art (the ember rim) in every
# state, so the pick still reads once the cards lock after Confirm. The same call PR 3909 names T3.wire_pick.
func _heir_style(card: Button, selected: bool) -> void:
	if not card.has_meta("t3_boxes"): T3.button(card, k, "cmd", 18)
	var boxes: Dictionary = card.get_meta("t3_boxes")
	for st in ["normal", "hover", "disabled"]:
		boxes[st] = T3.cmd_box("cmd", "active" if selected else st, k)
		card.add_theme_stylebox_override(st, boxes[st])
	card.set_meta("t3_picked", selected)

func advance() -> void:
	if C.save_failure_open(): return
	if not ui._end_confirmed: ui._end_confirm(); return
	ui._campaign_action("nextFac", d["next"]) if d["next"] != null else ui._campaign_action("newRunScreen")

func _fallen_text() -> String:
	var names := []
	for f in R["fallen"]: names.append(str(f["cap"]["full_name"]))
	return "Captains lost: " + (", ".join(PackedStringArray(names)) if not names.is_empty() else "None")

func _fleet_tip() -> String:
	var lines := ["The fleet that finished it (full record F):"]
	for ship in R["fleet"]:
		var car: Dictionary = ship.get("car", {})
		lines.append(str(ship["name"]) + ", " + str(C.HULLS[ship["tpl"]]["n"]) + ": " + C.numstr(car.get("kills", 0)) + " kills, " + C.numstr(car.get("dealt", 0)) + " damage. " + str(C.rankName(ship["cap"])) + " " + str(ship["cap"]["full_name"]))
	if R["fleet"].is_empty(): lines.append(_empty_fleet())
	lines.append(_fallen_text())
	return "\n".join(PackedStringArray(lines))

func _build_fleet(parent: VBoxContainer, two_col: bool) -> void:
	for ship in R["fleet"]:
		if ship.get("uid") == R.get("flagUid"): flagship = ship; break
	if flagship.is_empty() and not ui._end_last_flagship.is_empty() and is_same(ui._end_live_run, R): flagship = ui._end_last_flagship
	var block := _vbox(8.0)
	parent.add_child(block)
	_words_in(block, "THE FLEET THAT FINISHED IT" if d["victory"] else ("LAST FLAGSHIP - LOST" if R["fleet"].is_empty() and not flagship.is_empty() else "THE FLEET'S LAST RECORD"), 17, TXT3)
	var bottom: BoxContainer = _hbox(24.0) if two_col else _vbox(14.0)
	block.add_child(bottom)

	# Left: Flagship portrait and service line.
	var flag_box := _hbox(16.0)
	flag_box.size_flags_stretch_ratio = 1.35
	bottom.add_child(flag_box)
	if not flagship.is_empty():
		var port_wrap := MarginContainer.new()
		port_wrap.custom_minimum_size = Vector2(px(236), px(96))
		port_wrap.size_flags_vertical = SIZE_SHRINK_BEGIN
		flag_box.add_child(port_wrap)
		ship_portrait = ShipPortrait.new()
		ship_portrait.size_flags_horizontal = SIZE_EXPAND_FILL
		ship_portrait.size_flags_vertical = SIZE_EXPAND_FILL
		port_wrap.add_child(ship_portrait)
		ship_portrait.setup(C, flagship)
		hover(ship_portrait, _fleet_tip())
		ship_portrait.gui_input.connect(func(e):
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT: open_detail("fleet"))
		if not ship_portrait.installed:
			var unavail := _words_in(port_wrap, "Hull render unavailable", 17, TXT2)
			unavail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			unavail.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			unavail.size_flags_vertical = SIZE_EXPAND_FILL
		var flag_info := _vbox(2.0)
		flag_box.add_child(flag_info)
		var name_label := _heading_in(flag_info, str(flagship["name"]), 30)
		var car: Dictionary = flagship.get("car", {})
		var caption: String = C.numstr(car.get("kills", 0)) + " KILLS · " + C.numstr(car.get("dealt", 0)) + " DMG"
		hover(name_label, "Flagship: " + str(flagship["name"]) + ", " + caption + " across " + C.numstr(car.get("battles", 0)) + " battles.\nFull fleet F.")
		_words_in(flag_info, str(C.HULLS[flagship["tpl"]]["n"]) + " · " + str(C.rankName(flagship["cap"])) + " " + str(flagship["cap"]["full_name"]), 17, TXT2)
		_words_in(flag_info, caption, 17, TXT2, GS.num())
	else:
		var none := _words_in(flag_box, _empty_fleet(), 20, TXT2)
		hover(none, "The fleet and its losses are recorded.\nFull fleet F.")   # R177 (issue 4015)

	# Middle: Fallen captains + deep detail links.
	var mid_box := _vbox(6.0)
	mid_box.size_flags_stretch_ratio = 0.9
	bottom.add_child(mid_box)
	_build_loss_spotlight(mid_box)

	# Right: Next run + gated exits.
	var next_box := _vbox(4.0)
	next_box.size_flags_stretch_ratio = 0.85
	bottom.add_child(next_box)
	_words_in(next_box, "NEXT RUN", 17, TXT3)
	var next_name := str(C.FACTIONS[d["next"]]["n"]) if d["next"] != null else str(C.FACTIONS[R["fac"]]["n"])
	var next_label := _heading_in(next_box, next_name, 30)
	hover(next_label, str(C.FACTIONS[d["next"] if d["next"] != null else R["fac"]].get("blurb", "")))
	var exit_links := _flow(20.0, 4.0)
	next_box.add_child(exit_links)
	var pick := _exit_in(exit_links, "Pick a faction", func(): ui._campaign_action("newRunScreen"))
	var title := _exit_in(exit_links, "Title screen", func(): ui._campaign_action("title"))
	for exit in [pick, title]:
		exit.disabled = not ui._end_confirmed; exit.tooltip_text = "Confirm priority training first." if exit.disabled else ""; exits.append(exit)

	# Issue 4030 R2: every detail key in one quiet row at the foot, out of the reading flow (each key still works anywhere).
	var records := _flow(24.0, 4.0)
	records.name = "DetailKeys"
	block.add_child(records)
	for entry in [["Full receipt B", "renown"], ["The record R", "record"], ["View hull rewards V", "hulls"], ["View admiral line A", "lineage"],
			["Core sync S", "cores"], ["Hunter lesson L", "nemesis"], ["Full fleet F", "fleet"]]:
		_link_in(records, entry[0], open_detail.bind(entry[1]))

func open_detail(which: String, battle_losses: Array = []) -> void:
	if is_instance_valid(overlay): overlay.queue_free()
	section = which
	if which == "spend": ui._campaign_action("progTab", "legacy"); return
	if which == "hulls": ui._campaign_action("progTab", "variants"); return
	overlay = Control.new()
	overlay.name = "LedgerDetail"
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(overlay)
	var shade := ColorRect.new()
	shade.color = Color(GS.INK, 0.96)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(center)
	var panel := PanelContainer.new()
	T3.frame(panel, T3.UTILITY, k)
	var vs := get_viewport_rect().size
	var panel_w := minf(vs.x - float(px(48)), float(px(1080)))
	var panel_h := minf(vs.y - float(px(48)), float(px(860)))
	panel.custom_minimum_size = Vector2(panel_w, panel_h)
	center.add_child(panel)
	var col = ui.vbox(16)
	col.size_flags_horizontal = SIZE_EXPAND_FILL
	col.size_flags_vertical = SIZE_EXPAND_FILL
	panel.add_child(col)
	var close := T3.key_hint("Esc", "Close", k, close_detail)
	_fit_hint(close)
	close.size_flags_horizontal = SIZE_SHRINK_BEGIN
	col.add_child(close)
	var titles := {"cores": "Core sync", "nemesis": "Hunter lesson", "record": "The record", "renown": "What it bought", "lineage": "Admiral line", "fleet": "The fleet", "admirals": "Admiral rewards", "losses": "Run timeline / Ship losses"}
	var title = ui.lbl(str(titles.get(which, which)).to_upper(), 32, TXT, GS.sheet_name()); col.add_child(title)
	var sc := ScrollContainer.new(); sc.size_flags_vertical = SIZE_EXPAND_FILL; sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; col.add_child(sc)
	sc.follow_focus = true
	var body = ui.vbox(8) if which == "losses" else ui._end_detail_body(d, which)
	body.size_flags_horizontal = SIZE_EXPAND_FILL; sc.add_child(body)
	if which == "losses":
		for event in timeline if battle_losses.is_empty() else []:
			Kit.append_text(body, ("Sector %s · %s · %s · %s bio-ships lost" if R.get("fac") == "chorus" else "Sector %s · %s · %s · %s ships lost") % [C.roman(event.get("sector", 1)), event.get("kind", "battle"), event.get("result", ""), C.numstr(event.get("lost", 0))], "Run debrief", "event", k)
		for record in loss_records if battle_losses.is_empty() else battle_losses:
			var label := "Battle %d  |  %s  |  %s" % [int(record["battle"]), record["ship_name"], record.captain.full_name]
			var entry := Button.new()
			entry.text = label
			T3.button(entry, k, "cmd", 17)
			entry.alignment = HORIZONTAL_ALIGNMENT_LEFT
			entry.pressed.connect(_open_killmail.bind(record))
			entry.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			body.add_child(entry)
	if which == "fleet" and R["fleet"].is_empty(): body.add_child(ui.lbl(_empty_fleet(), 18, TXT2))
	# issue 1559 item 16: modal for the keyboard (Tab cannot reach the heir cards or Confirm behind the shade)
	load("res://ui/theme/modal_focus.gd").attach(overlay, close)

func close_detail() -> void:
	if is_instance_valid(overlay): overlay.queue_free()
	overlay = null; section = ""

func handle_key(e: InputEventKey) -> bool:
	if is_instance_valid(overlay):
		if e.keycode != KEY_ESCAPE: return false
		close_detail()
		return true
	if KEYS.has(e.keycode): open_detail(KEYS[e.keycode]); return true
	if e.keycode >= KEY_1 and e.keycode <= KEY_3:
		var i := int(e.keycode - KEY_1)
		if i < cards.size(): choose_heir(str(cards[i].get_meta("id")))
		return true
	if e.keycode in [KEY_ENTER, KEY_KP_ENTER]: advance(); return true
	return false
