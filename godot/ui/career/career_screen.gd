extends Control
# The Career screen (R37 step 1): records across runs, medals, the titles you can earn, the run history and the
# Chronicle of faction arcs. It reads story.career.P (godot/story/career.gd) and never changes campaign state.
# Open it with story.open_career() (from a campaign screen) or Story.open_standalone(parent) (from the title screen).
# Esc or Close emits `closed` and frees it.
# Tier 3 kit (issue 3894 run 1, R585): frames, dividers, tabs and Close come from godot/ui/theme/t3_kit.gd, and the text
# colours are the kit's three meanings (text, text_quiet, text_dim), so Career reads as one grammar with Settings and the
# Admiral Desk.

signal closed

const GS := preload("res://ui/theme/glass_shell.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Portraits := preload("res://portraits/portraits.gd")
const PAGE_W := 1730.0   # design px: the widest page, as on the Admiral Desk
# The kit's colour meanings (t3_kit.gd MEANING): groove for the page, text, text_quiet and text_dim for the three strengths.
const INK := UiF2.TROUGH_BG
const IRON := INK
const IRON3 := UiF2.STEEL_BORDER
const BONE := UiF2.TEXT_PRIMARY
const BONE2 := UiF2.TEXT_SECONDARY
const BONE3 := UiF2.TEXT_MUTED
const GILT := BONE
const GILT2 := IRON3
const BLOOD := BONE
const TABS := [["records", "Records"], ["medals", "Medals"], ["titles", "Titles"], ["history", "History"], ["chronicle", "Chronicle"]]
const ROMAN := ["0", "I", "II", "III", "IV", "V"]
const Crest := preload("res://ui/career/crest.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")   # issue 1559
const Kit := preload("res://ui/theme/orders_kit.gd")   # issue 1448: the shared ui cues (watch_sound)

var story = null
var tab := "records"
var k := 1.0
var regular: Font
var semi: Font
var goth: Font
var figures: Font
var body: VBoxContainer
var tab_row: Container
var tab_bar: T3.TabSlide   # the ember bar under the open tab (issue 4721)
var service_record: PanelContainer
var scroll: ScrollContainer
var _close_btn: Button
var _layout_size := Vector2.ZERO


func px(v: float) -> int:
	return int(round(v * k))


func lbl(t: String, size := 17.0, col := BONE, f: Font = null, wrap := true) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_override("font", f if f != null else regular)
	l.add_theme_font_size_override("font_size", px(size))
	l.add_theme_color_override("font_color", col)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


# A tab is a kit command button; the open tab rests on the kit's active art (the ember rim), the same call PR 3909 names
# T3.wire_pick. Close is the kit's one ember-barred primary.
func _btn(txt: String, cb: Callable, sel := false, action := false) -> Button:
	var b := Button.new()
	b.text = txt
	if action:
		T3.primary(b, k, 18)
	else:
		T3.button(b, k, "cmd", 18)
		if sel:
			var boxes: Dictionary = b.get_meta("t3_boxes")
			for st in ["normal", "hover"]:
				boxes[st] = T3.cmd_box("cmd", "active", k)
				b.add_theme_stylebox_override(st, boxes[st])
		b.set_meta("t3_picked", sel)
	Kit.wire_sound(b, "back" if action else "tab")
	b.pressed.connect(cb)
	return b


# An entry the player has earned sits in the kit's quiet utility frame; one not earned yet has no frame at all (Tier 3
# check 4: a frame only where it says something), with the same padding so the grid lines up.
func _panel(lit: bool, pad := 10.0) -> PanelContainer:
	var p := PanelContainer.new()
	if lit:
		T3.frame(p, T3.UTILITY, k)
	else:
		p.add_theme_stylebox_override("panel", GS.flat(Color.TRANSPARENT, pad + 4.0, 0, k))
	return p


var _trap: Node = null
var _relayout_t := -1.0


func open(st) -> void:
	story = st
	Kit.watch_sound(self)   # issue 1448: tabs and buttons click like every other screen
	var close := _build()
	# issue 1559 items 4, 14, 15: Career is modal for the keyboard. Focus starts on Close, stays inside (the title menu
	# or the Progression tab behind cannot take Enter), and goes back to what had it when Career closes.
	_trap = ModalFocus.attach(self, close)
	get_viewport().size_changed.connect(_on_resize)


# issue 1559 item 28: a window resize lays Career out again at the new scale (k was worked out once, on open), on the same
# tab and scroll, with the keyboard on the same control when it is still there
func _on_resize() -> void:
	_relayout_t = 0.12


func _process(dt: float) -> void:
	if _relayout_t < 0.0:
		return
	_relayout_t -= dt
	if _relayout_t > 0.0:
		return
	_relayout_t = -1.0
	relayout()


func relayout() -> void:
	if get_viewport_rect().size == _layout_size and absf(load("res://ui/ui_scale.gd").k_for(get_viewport_rect().size) - k) < 0.004:
		return
	var fo := get_viewport().gui_get_focus_owner()
	var keep := str(fo.name) if fo != null and is_ancestor_of(fo) and not str(fo.name).begins_with("@") else ""   # the tabs and Close are named
	var sv := scroll.scroll_vertical if scroll != null else 0
	for c in get_children():   # the keyboard trap is an internal child and stays
		remove_child(c)
		c.queue_free()
	var close := _build()
	if _trap != null and is_instance_valid(_trap):
		_trap.set("first", close)
	scroll.set_deferred("scroll_vertical", sv)
	var back: Node = find_child(keep, true, false) if keep != "" else null
	if back is Control and (back as Control).focus_mode != Control.FOCUS_NONE:
		(back as Control).grab_focus()
	else:
		close.grab_focus()


# the whole screen at the current scale; returns the Close button
func _build() -> Button:
	_layout_size = get_viewport_rect().size
	k = load("res://ui/ui_scale.gd").k_for(get_viewport_rect().size)   # the one shared law (ui_spec.md section 4); its ceiling was 2.0 here
	regular = GS.sheet_body()
	semi = GS.sheet_medium()
	goth = GS.sheet_name()
	figures = GS.num()
	theme = GS.ledger_theme(k)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := ColorRect.new()
	bg.color = INK  # opaque: the title's decorative battle must not show through
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.name = "CareerMargin"
	var side_pad := int(maxf(px(72), (_layout_size.x - px(PAGE_W)) * 0.5))   # issue 4597 (P2-14): the Admiral Desk's widest page
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, side_pad)
	for side in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, px(40))
	add_child(margin)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", px(14))
	margin.add_child(v)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", px(16))
	var title := Kit.role_label("CAREER", "Career", "title", k, BONE, goth)
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	head.add_child(title)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(sp)
	var close := _btn("Close", _close, false, true)
	close.name = "Close"
	_close_btn = close
	Kit.set_text_role(close, "Career", "action", k)
	close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	close.tooltip_text = "Close (Esc)"
	head.add_child(close)
	v.add_child(head)
	tab_row = HFlowContainer.new() if _layout_size.x / k < 860 else HBoxContainer.new()
	tab_row.add_theme_constant_override("h_separation" if tab_row is HFlowContainer else "separation", px(18))
	if tab_row is HFlowContainer:
		tab_row.add_theme_constant_override("v_separation", px(8))
	v.add_child(tab_row)
	tab_bar = T3.tab_slide(tab_row, k)
	service_record = _service_record()
	v.add_child(service_record)
	v.add_child(_lifetime())
	v.add_child(_rule())
	var sc := ScrollContainer.new()
	sc.name = "CareerScroll"
	scroll = sc
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.follow_focus = true
	sc.focus_mode = Control.FOCUS_ALL
	sc.gui_input.connect(_on_scroll_gui_input)
	v.add_child(sc)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", px(12))
	sc.add_child(body)
	render()
	return close


func set_tab(t: String) -> void:
	tab = t
	scroll.scroll_vertical = 0
	render()
	var selected := ModalFocus.find_focus_key(tab_row, "name:" + t)
	if selected != null:
		selected.grab_focus()


func render() -> void:
	service_record.visible = tab == "records"
	for c in tab_row.get_children():
		tab_row.remove_child(c)
		c.queue_free()
	for i in TABS.size():
		var t: Array = TABS[i]
		var b := _btn(t[1], set_tab.bind(t[0]), tab == t[0])
		b.custom_minimum_size.x = px(64)
		Kit.set_text_role(b, "Career", "heading", k, "action")
		b.name = str(t[0])
		tab_row.add_child(b)
		if tab == t[0]: tab_bar.to(b)
	for c in body.get_children():
		body.remove_child(c)
		c.queue_free()
	match tab:
		"records": _records()
		"medals": _medals()
		"titles": _titles()
		"history": _history()
		"chronicle": _chronicle()
	_wire_focus_neighbors()


# ---------------------------------------------------------------- tabs

func _P() -> Dictionary:
	return story.career.P if story != null and story.career != null and story.career.P is Dictionary else {}


func _tile(label: String, value: String, col := BONE) -> Control:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.custom_minimum_size.x = px(144)
	v.add_theme_constant_override("separation", px(4))
	var number := Kit.role_label(value, "Career", "value", k, col, figures)
	number.autowrap_mode = TextServer.AUTOWRAP_OFF
	v.add_child(number)
	v.add_child(Kit.role_label(label.to_upper(), "Career", "label", k, BONE3))
	return v


func _safe_int(x) -> int:
	return int(x) if (x is int or x is float) and is_finite(x) else 0


func _titles_of(entry: Variant) -> Dictionary:
	return entry["titles"] if entry is Dictionary and entry.get("titles") is Dictionary else {}


func _n(x) -> String:
	return str(_safe_int(x))


func _service_record() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = "ServiceRecord"
	T3.frame(panel, T3.IDENTITY, k)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", px(28))
	panel.add_child(row)
	var heading := lbl("SERVICE RECORD", 34, BONE, goth, false)
	heading.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(heading)
	var raw_admirals = _P().get("admirals")
	var admirals: Dictionary = raw_admirals if raw_admirals is Dictionary else {}
	var leader := ""
	var battles := 0
	if story != null:
		for id in story.ADM:
			var entry = admirals.get(id)
			var count := _safe_int(entry.get("battles")) if entry is Dictionary else 0
			if count > battles:
				leader = id
				battles = count
	var detail := VBoxContainer.new()
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.size_flags_stretch_ratio = 2.0
	detail.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	detail.add_theme_constant_override("separation", 0)
	row.add_child(detail)
	if leader.is_empty() or story == null:
		detail.add_child(lbl("No service records yet.", 19, BONE2))
	else:
		var fac: String = story.admiral_fac(leader)
		var fac_entry = story.FAC.get(fac)
		var fac_name: String = str(fac_entry.get("n", fac)) if fac_entry is Dictionary else fac
		detail.add_child(lbl("MOST BATTLES   /   " + fac_name.to_upper(), 19, BONE2))
		detail.add_child(lbl(story.admiral_name(leader).to_upper(), 28, BONE, goth))
		row.add_child(_tile("Battles led", str(battles)))
	row.add_child(_tile("Medals earned", str(_medal_count())))
	return panel


func _lifetime() -> Control:
	var raw_t = _P().get("totals")
	var T: Dictionary = raw_t if raw_t is Dictionary else {}
	var f: Container = HFlowContainer.new() if _layout_size.x / k < 1300 else HBoxContainer.new()
	f.name = "Lifetime"
	f.add_theme_constant_override("h_separation" if f is HFlowContainer else "separation", px(24))
	if f is HFlowContainer:
		f.add_theme_constant_override("v_separation", px(10))
	f.add_child(_tile("Runs", _n(T.get("runs"))))
	f.add_child(_tile("Victories", _n(T.get("wins")), GILT))
	f.add_child(_tile("Battles", _n(T.get("battles"))))
	f.add_child(_tile("Enemy kills", _n(T.get("kills"))))
	f.add_child(_tile("Flagship kills", _n(T.get("flag_kills")), GILT))
	f.add_child(_tile("Ships lost", _n(T.get("lost")), BLOOD))
	return f


func _rule() -> Control:
	var r := T3.tick_divider(k, T3.UTILITY)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


func _served(a) -> bool:
	return a is Dictionary and (_safe_int(a.get("runs")) > 0 or _safe_int(a.get("battles")) > 0)


func _grid(columns: int, gap := 40.0, min_col_w := 355.0) -> GridContainer:
	var g := GridContainer.new()
	var available := _layout_size.x / k - 144.0
	g.columns = mini(columns, maxi(1, int(available / min_col_w)))
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_theme_constant_override("h_separation", px(gap))
	g.add_theme_constant_override("v_separation", px(24))
	return g


func _records() -> void:
	if story == null:
		return
	var raw_adm = _P().get("admirals")
	var adm: Dictionary = raw_adm if raw_adm is Dictionary else {}
	var served: Array = []
	var unserved: Array = []
	for fac in story.FACS:
		for id in story.ADM:
			if story.admiral_fac(id) != fac:
				continue
			if _served(adm.get(id)):
				served.append(id)
			else:
				unserved.append(id)
	body.add_child(lbl("SERVED  %d" % served.size(), 28, BONE, goth, false))
	var heroes := _grid(3)
	heroes.name = "Heroes"
	for id in served:
		heroes.add_child(_admiral_card(id, adm[id]))
	body.add_child(heroes)
	if unserved.is_empty():
		return
	body.add_child(_rule())
	body.add_child(lbl("NO SERVICE YET  %d" % unserved.size(), 28, BONE2, goth, false))
	var roster := _grid(3)
	roster.name = "Unserved"
	for fac in story.FACS:
		var ids: Array = unserved.filter(func(id): return story.admiral_fac(id) == fac)
		if ids.is_empty():
			continue
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_theme_constant_override("separation", px(4))
		v.add_child(lbl(str(story.FAC.get(fac, {}).get("n", fac)).to_upper(), 28, BONE2, goth))
		for id in ids:
			v.add_child(_unserved_admiral(id))
		roster.add_child(v)
	body.add_child(roster)


# Rank stays beneath the name, as in CR4. Unusual names stay whole.
func _name_parts(id: String) -> Array:
	var full: String = story.admiral_name(id)
	for rank in ["First Admiral", "High Admiral", "Oath-Captain", "Fleet Marshal", "Line Admiral", "Commodore", "Admiral", "Warlord"]:
		if full.begins_with(rank + " "):
			return [full.trim_prefix(rank + " "), rank]
	return [full, ""]


func _unserved_admiral(id: String) -> Control:
	var row := HBoxContainer.new()
	row.name = "Unserved_" + id
	row.set_meta("admiral", id)
	row.add_theme_constant_override("separation", px(12))
	if story.admiral_fac(id) == "sunward":
		var crest := TextureRect.new()
		crest.name = "Crest"
		crest.texture = Portraits.crest(id)
		crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		crest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		crest.custom_minimum_size = Vector2(px(32), px(40))
		row.add_child(crest)
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override("separation", 0)
	words.add_child(lbl(story.admiral_name(id), 18, BONE2))
	words.add_child(lbl(str(story.ADM[id].get("doc", "")), 17, BONE3))
	row.add_child(words)
	return row


func _admiral_card(id: String, a: Dictionary) -> Control:
	var v := VBoxContainer.new()
	v.name = "Hero_" + id
	v.set_meta("admiral", id)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", px(6))
	var fl: Array = a["flagships"].filter(func(x): return x is String) if a.get("flagships") is Array else []
	var picture := PanelContainer.new()
	picture.name = "PictureBand"
	picture.custom_minimum_size.y = px(132)
	T3.frame(picture, T3.UTILITY, k)
	if id == "vex" and Portraits.has_painting(id):
		var portrait := TextureRect.new()
		var face := Portraits.face(id)
		var crop := AtlasTexture.new()
		crop.atlas = face
		# The wide strip centres on Vex's face in the upper part of the painting.
		crop.region = Rect2(0, 0, face.get_width(), face.get_height() * 0.72)
		portrait.texture = crop
		portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		picture.add_child(portrait)
	else:
		var band := MarginContainer.new()
		for side in ["left", "right", "top", "bottom"]:
			band.add_theme_constant_override("margin_" + side, px(20))
		var words := VBoxContainer.new()
		words.add_child(lbl("FLAGSHIP", 17, BONE3))
		words.add_child(lbl(str(fl.back()).to_upper() if not fl.is_empty() else "Name not recorded", 34, BONE, goth))
		band.add_child(words)
		picture.add_child(band)
	v.add_child(picture)
	var parts := _name_parts(id)
	v.add_child(lbl(str(parts[0]).to_upper(), 34, BONE, goth))
	var fac: String = story.admiral_fac(id)
	v.add_child(lbl((str(parts[1]) + " · " if parts[1] != "" else "") + str(story.FAC.get(fac, {}).get("n", fac)), 17, BONE2))
	var best := _safe_int(a.get("best"))
	var available := _layout_size.x / k - 144.0
	var hero_cols := mini(3, maxi(1, int(available / 355.0)))
	var card_w := (available - 40.0 * float(hero_cols - 1)) / float(hero_cols)
	var stats := GridContainer.new()
	stats.name = "Figures"
	stats.columns = 3 if card_w >= 390.0 else 2
	stats.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stats.add_theme_constant_override("h_separation", px(16))
	stats.add_theme_constant_override("v_separation", px(12))
	for stat in [["RUNS", _n(a.get("runs"))], ["WON", _n(a.get("wins"))], ["BEST SECTOR", ROMAN[clampi(best, 0, 5)]], ["BATTLES", _n(a.get("battles"))], ["KILLS", _n(a.get("kills"))], ["SHIPS LOST", _n(a.get("lost"))]]:
		var group := VBoxContainer.new()
		group.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		group.custom_minimum_size.x = px(82)
		group.add_theme_constant_override("separation", 0)
		group.add_child(lbl(stat[1], 34, BONE, figures, false))
		group.add_child(lbl(stat[0], 17, BONE3))
		stats.add_child(group)
	v.add_child(stats)
	var detail := Kit.disclosure(v, "Full record", "Career", k)
	var tl := _titles_of(a)
	for t in tl:
		if _safe_int(tl[t]) > 0:
			detail.add_child(Kit.role_label("%s (%d)" % [story.career.title_name(str(t), fac), _safe_int(tl[t])], "Career", "alias", k))
	var arc: String = story.career.arc_title(fac, id)
	if not arc.is_empty(): Kit.append_text(detail, arc, "Career", "rule", k)
	detail.add_child(Kit.role_label("Flagships", "Career", "heading", k, BONE, semi, "label"))
	if fl.is_empty(): detail.add_child(Kit.role_label("Name not recorded", "Career", "empty", k, BONE2))
	for ship in fl: detail.add_child(Kit.role_label(str(ship), "Career", "name", k, BONE2))
	return v


func _medals_map() -> Dictionary:
	var raw_have = _P().get("medals")
	return raw_have if raw_have is Dictionary else {}


func _medal_entry(have: Dictionary, id: String) -> Dictionary:
	var raw = have.get(id)
	if not (raw is Dictionary):
		return {}
	var entry: Dictionary = raw
	if entry.is_empty():
		return {}
	if entry.has("count") and _safe_int(entry.get("count")) <= 0:
		return {}
	return entry


func _medal_count() -> int:
	if story == null or story.career == null:
		return 0
	var have := _medals_map()
	var n := 0
	for m in story.career.all_medals():
		if not _medal_entry(have, str(m["id"])).is_empty():
			n += 1
	return n


func _medals() -> void:
	if story == null or story.career == null:
		return
	var have := _medals_map()
	body.add_child(lbl("%d of %d medals earned." % [_medal_count(), story.career.all_medals().size()], 17, BONE2))
	var g := _grid(3, 10)
	g.add_theme_constant_override("h_separation", px(10))
	g.add_theme_constant_override("v_separation", px(10))
	for m in story.career.all_medals():
		var got := _medal_entry(have, str(m["id"]))
		var count := _safe_int(got.get("count"))
		var p := _panel(not got.is_empty())
		p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", px(12))
		var cr = Crest.new()
		cr.glyph = str(m.get("glyph", "?"))
		cr.col = Color(str(m.get("col", "#d0a64b")))
		cr.dim = got.is_empty()
		cr.font = semi
		cr.custom_minimum_size = Vector2(px(58), px(58))
		h.add_child(cr)
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_child(lbl(str(m["n"]) + ("" if got.is_empty() or count <= 1 else "  x%d" % count), 18, BONE if not got.is_empty() else BONE3, semi))
		v.add_child(lbl(str(m["d"]), 17, BONE2 if not got.is_empty() else BONE3))
		h.add_child(v)
		p.add_child(h)
		g.add_child(p)
	body.add_child(g)


func _titles() -> void:
	var TD: Dictionary = story.career.titles_data
	body.add_child(Kit.role_label("The strongest fighting style earns a title after %d or more battles." % int(TD.get("min_battles", 3)), "Career", "lead", k, BONE2))
	var history := _valid_history()
	var faction := str(history.back().get("fac", "sunward")) if not history.is_empty() else "sunward"
	if story.C != null and story.C.RUN is Dictionary: faction = str(story.C.RUN.get("fac", faction))
	var earned := {}
	var admirals: Variant = _P().get("admirals")
	for entry in (admirals.values() if admirals is Dictionary else []):
		var tl := _titles_of(entry)
		for t in tl:
			earned[t] = int(earned.get(t, 0)) + maxi(0, _safe_int(tl[t]))
	var rows: Array = TD.get("titles", []).duplicate()
	rows.append(TD.get("fallback", {}))
	for t in rows:
		if not (t is Dictionary) or t.is_empty():
			continue
		var cnt := int(earned.get(str(t["id"]), 0))
		var p := _panel(cnt > 0)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", px(2))
		var aliases: Dictionary = t.get("n", {})
		v.add_child(Kit.role_label(str(aliases.get(faction, aliases.get("sunward", ""))), "Career", "alias", k, GILT if cnt > 0 else BONE2, semi))
		Kit.append_text(v, str(t.get("rule", "")), "Career", "rule", k)
		if cnt > 0: v.add_child(Kit.role_label("Earned %d time%s" % [cnt, "" if cnt == 1 else "s"], "Career", "count", k, BONE2))
		var names := Kit.disclosure(v, "Faction titles", "Career", k)
		for fac in story.FACS:
			names.add_child(Kit.role_label(str(story.FAC.get(fac, {}).get("n", fac)), "Career", "faction", k, BONE))
			names.add_child(Kit.role_label(str(aliases.get(fac, "")), "Career", "alias", k, BONE2))
		p.add_child(v)
		body.add_child(p)


func _valid_history() -> Array:
	var raw: Variant = _P().get("history")
	return raw.filter(preload("res://story/career.gd").valid_history_row) if raw is Array else []


func _history() -> void:
	var h := _valid_history()
	if h.is_empty():
		body.add_child(lbl("No runs recorded yet.", 17, BONE3))
		return
	for i in range(h.size() - 1, -1, -1):
		var r: Dictionary = h[i]
		var p := _panel(true)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", px(12))
		var cr = Crest.new()
		cr.fac = str(r.get("fac", ""))
		cr.custom_minimum_size = Vector2(px(44), px(44))
		row.add_child(cr)
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var sector: String = ROMAN[clampi(int(r.get("sector", 1)), 0, 5)]
		var res: String = "Victory" if bool(r.get("victory", false)) else "Fell in sector " + sector
		if r.get("abandoned", false): res = "Stood down in sector " + sector
		var who: String = str(r.get("admiral_name", "")) if str(r.get("admiral_name", "")) != "" else story.admiral_name(str(r.get("admiral", "")))
		v.add_child(lbl("%s %s: %s" % [who, str(r.get("title_name", "")), res], 18, GILT if bool(r.get("victory", false)) else BONE, semi))
		var flag := str(r.get("flagship", ""))
		var date := Time.get_date_string_from_unix_time(int(r.get("t", 0)))
		var flag_label := ""
		if flag != "":
			var flag_text := flag if (flag.begins_with("The ") or flag.begins_with("MDV ") or flag.begins_with("HNS ")) else ("the " + flag)
			flag_label = ". Flagship: " + flag_text
		v.add_child(lbl("%s. %d battles, %d kills, %d ships lost%s%s." % [date, int(r.get("battles", 0)), int(r.get("kills", 0)), int(r.get("lost", 0)),
			flag_label, (", %d minutes" % int(r.get("mins", 0))) if int(r.get("mins", 0)) > 0 else ""], 17, BONE2))
		row.add_child(v)
		p.add_child(row)
		body.add_child(p)


func _chronicle() -> void:
	var ch: Array = _P()["chronicle"] if _P().get("chronicle") is Array else []
	body.add_child(lbl("Each faction tells its own story across a run's three sectors, settled against your Hunter.", 17, BONE2))
	var g := _grid(3, 10)
	g.add_theme_constant_override("h_separation", px(10))
	g.add_theme_constant_override("v_separation", px(10))
	for fac in story.FACS:
		var done: Array = ch.filter(func(e): return e is Dictionary and str(e.get("fac", "")) == fac)
		var p := _panel(not done.is_empty(), 12.0)
		p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", px(10))
		var cr = Crest.new()
		cr.fac = fac
		cr.dim = done.is_empty()
		cr.custom_minimum_size = Vector2(px(54), px(54))
		h.add_child(cr)
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_child(lbl(str(story.FAC.get(fac, {}).get("n", fac)), 18, BONE if not done.is_empty() else BONE3, semi))
		var A: Dictionary = story.career.arcs().get(fac, {})
		var rw: Dictionary = story.career.arc_reward(fac)
		v.add_child(lbl(str(A.get("arc", "")), 17, GILT if not rw.is_empty() else BONE3))
		if done.is_empty():
			v.add_child(lbl("Not yet told.", 17, BONE3))
		else:
			var last: Dictionary = done[done.size() - 1]
			var rival: String = last["rival"] if last.get("rival") is String else ""
			if last.get("rival_fac") is String and last["rival_fac"] != "": rival += " of " + last["rival_fac"]
			v.add_child(lbl("%s. Rival: %s." % ["Finished" if last.get("won") == true else "Fell at the Hollow Sun", rival], 17, BONE2))
			var said: Dictionary = last.get("said", {}) if last.get("said") is Dictionary else {}
			if not said.is_empty():
				var ks: Array = said.keys()
				ks.sort()
				var parts: Array = []
				for k in ks:
					if said[k] is String: parts.append(str(said[k]).trim_suffix("."))
				if not parts.is_empty(): v.add_child(lbl(". ".join(PackedStringArray(parts)) + ".", 17, BONE3))
			if last.get("first_lost") is String and last["first_lost"] != "":
				v.add_child(lbl("First ship lost: the " + str(last["first_lost"]) + ".", 17, BONE3))
		if not rw.is_empty():
			if rw.get("title") is String: v.add_child(lbl("Title: " + str(rw["title"]), 17, GILT))
			if rw.get("unlock") is String and not rw["unlock"].is_empty():
				v.add_child(lbl("Hull unlocked: " + str(A.get("unlock_name", rw.get("unlock"))), 17, BONE3))
		h.add_child(v)
		p.add_child(h)
		g.add_child(p)
	body.add_child(g)


func _close() -> void:
	closed.emit()
	queue_free()


func _focusable_body_children() -> Array[Control]:
	var out: Array[Control] = []
	if not is_instance_valid(body):
		return out
	var in_tree := is_inside_tree()
	for node: Node in body.find_children("*", "Control", true, false):
		var ctrl := node as Control
		if ctrl == null or ctrl.is_queued_for_deletion() or ctrl.focus_mode == Control.FOCUS_NONE:
			continue
		if not (ctrl.is_visible_in_tree() if in_tree else ctrl.visible):
			continue
		if ctrl is BaseButton and (ctrl as BaseButton).disabled:
			continue
		out.append(ctrl)
	return out


func _first_focusable_body_child() -> Control:
	var items := _focusable_body_children()
	return items[0] if not items.is_empty() else null


func _has_focusable_body_child() -> bool:
	return _first_focusable_body_child() != null


func _wire_focus_neighbors() -> void:
	if not is_instance_valid(tab_row) or not is_instance_valid(scroll):
		return
	var tabs: Array[Control] = []
	for node: Node in tab_row.get_children():
		var ctrl := node as Control
		if ctrl != null and not ctrl.is_queued_for_deletion() and ctrl.focus_mode != Control.FOCUS_NONE:
			tabs.append(ctrl)
	var active_tab: Control = null
	for ctrl: Control in tabs:
		if str(ctrl.name) == tab:
			active_tab = ctrl
			break
	if active_tab == null and not tabs.is_empty():
		active_tab = tabs[0]
	var body_items := _focusable_body_children()
	var first_body: Control = body_items[0] if not body_items.is_empty() else null
	var down_target: Control = first_body if first_body != null else scroll
	if is_instance_valid(_close_btn):
		var close_left: Control = tabs[-1] if not tabs.is_empty() else _close_btn
		_close_btn.focus_neighbor_left = _close_btn.get_path_to(close_left)
		_close_btn.focus_neighbor_right = _close_btn.get_path_to(_close_btn)
		_close_btn.focus_neighbor_top = _close_btn.get_path_to(_close_btn)
		_close_btn.focus_neighbor_bottom = _close_btn.get_path_to(down_target)
	for i in tabs.size():
		var btn: Control = tabs[i]
		var left_target: Control = tabs[i - 1] if i > 0 else btn
		var right_target: Control = tabs[i + 1] if i + 1 < tabs.size() else (_close_btn if is_instance_valid(_close_btn) else btn)
		var top_target: Control = _close_btn if is_instance_valid(_close_btn) else btn
		btn.focus_neighbor_left = btn.get_path_to(left_target)
		btn.focus_neighbor_right = btn.get_path_to(right_target)
		btn.focus_neighbor_top = btn.get_path_to(top_target)
		btn.focus_neighbor_bottom = btn.get_path_to(down_target)
	var top_back: Control = active_tab if active_tab != null else (_close_btn if is_instance_valid(_close_btn) else scroll)
	scroll.focus_neighbor_top = scroll.get_path_to(top_back)
	scroll.focus_neighbor_bottom = scroll.get_path_to(first_body if first_body != null else scroll)
	scroll.focus_neighbor_left = scroll.get_path_to(scroll)
	scroll.focus_neighbor_right = scroll.get_path_to(scroll)
	if not body_items.is_empty():
		var cols := 1
		var heroes := body.get_node_or_null("Heroes") as GridContainer
		if heroes != null:
			cols = maxi(1, heroes.columns)
		for i in body_items.size():
			var item: Control = body_items[i]
			var next_row_start: int = i - (i % cols) + cols
			var up_target: Control = top_back if i < cols else body_items[i - cols]
			var dn_target: Control = body_items[mini(body_items.size() - 1, i + cols)] if next_row_start < body_items.size() else item
			var lt_target: Control = body_items[i - 1] if (i % cols) > 0 else item
			var rt_target: Control = body_items[i + 1] if ((i + 1) % cols) > 0 and i + 1 < body_items.size() else item
			item.focus_neighbor_top = item.get_path_to(up_target)
			item.focus_neighbor_bottom = item.get_path_to(dn_target)
			item.focus_neighbor_left = item.get_path_to(lt_target)
			item.focus_neighbor_right = item.get_path_to(rt_target)


func _can_arrow_scroll() -> bool:
	if not is_instance_valid(scroll):
		return false
	if scroll.has_focus():
		return true
	var vp: Viewport = get_viewport()
	var fo: Control = vp.gui_get_focus_owner() if vp != null else null
	return fo == null and not _has_focusable_body_child()


func _scroll_by_key(key: int) -> bool:
	if not is_instance_valid(scroll):
		return false
	var bar: VScrollBar = scroll.get_v_scroll_bar()
	var max_y: int = maxi(0, int(ceilf(bar.max_value - bar.page))) if bar != null else 0
	var page_step: int = maxi(px(72.0), int(roundf(scroll.size.y * 0.8)))
	var line_step: int = maxi(1, px(72.0))
	match key:
		KEY_HOME:
			scroll.scroll_vertical = 0
			return true
		KEY_END:
			scroll.scroll_vertical = max_y
			return true
		KEY_PAGEUP:
			scroll.scroll_vertical = clampi(scroll.scroll_vertical - page_step, 0, max_y)
			return true
		KEY_PAGEDOWN:
			scroll.scroll_vertical = clampi(scroll.scroll_vertical + page_step, 0, max_y)
			return true
		KEY_UP:
			scroll.scroll_vertical = clampi(scroll.scroll_vertical - line_step, 0, max_y)
			return true
		KEY_DOWN:
			scroll.scroll_vertical = clampi(scroll.scroll_vertical + line_step, 0, max_y)
			return true
	return false


func _on_scroll_gui_input(e: InputEvent) -> void:
	if is_queued_for_deletion() or not (e is InputEventKey):
		return
	var ke := e as InputEventKey
	if not ke.pressed or ke.ctrl_pressed or ke.alt_pressed or ke.meta_pressed:
		return
	if ModalFocus.covered(self) or not is_instance_valid(scroll) or not scroll.has_focus():
		return
	var key: int = int(ke.keycode) if ke.keycode != KEY_NONE else int(ke.physical_keycode)
	if key == KEY_UP and scroll.scroll_vertical <= 0:
		if ke.echo:
			scroll.accept_event()
		return
	if _scroll_by_key(key):
		scroll.accept_event()


func _unhandled_input(e: InputEvent) -> void:
	if is_queued_for_deletion() or not (e is InputEventKey):
		return
	var ke := e as InputEventKey
	if not ke.pressed or ke.ctrl_pressed or ke.alt_pressed or ke.meta_pressed:
		return
	if ModalFocus.covered(self): return   # a dialog opened over Career has the keys
	var vp: Viewport = get_viewport()
	var key: int = int(ke.keycode) if ke.keycode != KEY_NONE else int(ke.physical_keycode)
	if key == KEY_ESCAPE:
		if ke.echo:
			return
		if vp != null: vp.set_input_as_handled()
		Kit.play("ui_cancel")
		_close()
		return
	var tab_idx := -1
	if key >= KEY_1 and key < KEY_1 + TABS.size():
		tab_idx = key - KEY_1
	elif key >= KEY_KP_1 and key < KEY_KP_1 + TABS.size():
		tab_idx = key - KEY_KP_1
	if tab_idx >= 0:
		if ke.echo:
			return
		if vp != null: vp.set_input_as_handled()
		Kit.play("ui_select")
		set_tab(str(TABS[tab_idx][0]))
		return
	if (key == KEY_UP or key == KEY_DOWN) and not _can_arrow_scroll():
		return
	if _scroll_by_key(key) and vp != null:
		vp.set_input_as_handled()
