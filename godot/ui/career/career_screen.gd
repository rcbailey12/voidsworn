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
const Career := preload("res://story/career.gd")
const Keel := preload("res://ui/battle/icons/keel_icons.gd")
const HullTable := preload("res://render/hull_table.gd")
const HISTORY_PAGE := 10
static var _catalog: Dictionary = {}   # not GPU: immutable JSON only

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
var _hist := {"filter": "all", "shown": HISTORY_PAGE, "open": -1, "sgen": 0, "lfn": Callable(), "lhops": 0, "all": [], "idx": [], "openers": {}, "list": null, "more": null, "count": null}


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
	if t == "history" and tab != "history": _hist.merge({"filter": "all", "shown": HISTORY_PAGE, "open": -1}, true)
	tab = t
	scroll.scroll_vertical = 0
	render()
	var selected := ModalFocus.find_focus_key(tab_row, "name:" + t)
	if selected != null:
		selected.grab_focus()


func render() -> void:
	_hist["sgen"] = int(_hist["sgen"]) + 1; _hist["lfn"] = Callable(); _hist["lhops"] = 0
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
	return raw.filter(Career.valid_history_row) if raw is Array else []
static func _tables() -> Dictionary:
	if _catalog.is_empty():
		for pair in [["res://rules/data/tables.json", ["HULLS", "MODULES", "MOD_NAMES", "ASPECTS", "BOONS", "RELICS", "RELIC_NAMES"]], ["res://campaign/data/campaign_tables.json", ["REWARD_FACE", "RELIC_CARDS"]]]:
			var src: Variant = Career._json(str(pair[0])).get("tables", {})
			for key: String in pair[1]: _catalog[key] = (src as Dictionary).get(key, {}) if src is Dictionary and (src as Dictionary).get(key) is Dictionary else {}
	return _catalog
static func _fac_label(fm: Dictionary, bm: Dictionary, fac: String, id: String) -> String:
	var f: Variant = fm.get(fac); var b: Variant = bm.get(id); var n := str((f as Dictionary).get(id, "")) if f is Dictionary else ""; return n if n != "" else (str((b as Dictionary).get("n", id)) if b is Dictionary else id)
static func _icon_of(t: Dictionary, key: String, fb: String) -> String:
	var e: Variant = t.get(key); return str((e as Dictionary).get("icon", fb)) if e is Dictionary else fb
func _box(kind: int, sep: float, kids: Array = [], expand := false) -> Container:
	var b: Container = HFlowContainer.new() if kind == 2 else (HBoxContainer.new() if kind == 1 else VBoxContainer.new())
	b.add_theme_constant_override("h_separation" if kind == 2 else "separation", px(sep)); b.size_flags_horizontal = Control.SIZE_EXPAND_FILL if expand else b.size_flags_horizontal
	if kind == 2: b.add_theme_constant_override("v_separation", px(4 if sep <= 10 else 8))
	for kid in kids:
		if kid is Node: b.add_child(kid)
	return b
func _keel_icon(id: String, col: Color) -> TextureRect:
	var tr := TextureRect.new(); tr.texture = Keel.glyph(id if Keel.has_glyph(id) else "refit", true); tr.self_modulate = col; tr.mouse_filter = Control.MOUSE_FILTER_IGNORE; tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED; tr.custom_minimum_size = Vector2(px(18), px(18)); tr.size_flags_vertical = Control.SIZE_SHRINK_CENTER; return tr
func _glyph_line(icon_id: String, text: String, col: Color, tail: Control = null) -> HBoxContainer:
	var w := lbl(text, 17, col, regular, true); w.size_flags_horizontal = Control.SIZE_EXPAND_FILL; w.size_flags_vertical = Control.SIZE_SHRINK_CENTER; return _box(1, 8, [_keel_icon(icon_id, BONE2 if col == BONE else col), w, tail]) as HBoxContainer
func _seal_mark(kind: String) -> Control:
	var c := Control.new(); c.custom_minimum_size = Vector2(px(28), px(28)); c.size_flags_vertical = Control.SIZE_SHRINK_CENTER; c.mouse_filter = Control.MOUSE_FILTER_IGNORE; c.set_meta("seal", kind); var col: Color = {"bronze": Color("#cf8f50"), "silver": Color("#c9d3e0"), "gold": Color("#ecc34d"), "crown": Color("#d3a6ff")}.get(kind, BONE2)
	c.draw.connect(func() -> void:
		var o := c.size * 0.5; var r := minf(c.size.x, c.size.y) * 0.45; var hex := PackedVector2Array(); var inner := PackedVector2Array()
		for i in 6: hex.append(o + Vector2.from_angle(deg_to_rad(60.0 * float(i) - 90.0)) * r); inner.append(o + Vector2.from_angle(deg_to_rad(60.0 * float(i) - 90.0)) * (r * 0.42))
		c.draw_colored_polygon(hex, col.darkened(0.72)); hex.append(hex[0]); c.draw_polyline(hex, col, maxf(1.5, 1.8 * k), true)
		if kind == "crown": c.draw_texture_rect(Keel.glyph("crown", true), Rect2(o - Vector2.ONE * r * 0.58, Vector2.ONE * r * 1.16), false, col)
		else: c.draw_colored_polygon(inner, col))
	return c
func _history() -> void:
	var all_rows := _valid_history(); var matches: Array = []; var wins := 0; var filt := str(_hist["filter"])
	for i in range(all_rows.size() - 1, -1, -1):
		var r: Dictionary = all_rows[i]; var won: bool = r.get("victory", false) == true and r.get("abandoned", false) != true; wins += int(won)
		if filt == "all" or won: matches.append(i)
	var cnt := lbl("", 17, BONE2, regular, false); cnt.size_flags_vertical = Control.SIZE_SHRINK_CENTER; cnt.visible = false; _hist.merge({"all": all_rows, "idx": matches, "openers": {}, "list": null, "more": null, "count": cnt}, true); var b_all := _btn("All  %d" % all_rows.size(), _set_history_filter.bind("all"), filt == "all"); var b_win := _btn("Victories  %d" % wins, _set_history_filter.bind("victories"), filt == "victories"); b_all.name = "HistoryFilterAll"; b_win.name = "HistoryFilterVictories"; var bar := _box(2, 12, [b_all, b_win, cnt]); bar.name = "HistoryFilters"; body.add_child(bar)
	if all_rows.is_empty() or matches.is_empty(): body.add_child(lbl("No runs recorded yet." if all_rows.is_empty() else "No victories in recent history.", 17, BONE3)); return
	var list := _box(0, 10, [], true) as VBoxContainer; list.name = "HistoryRows"; _hist["list"] = list; body.add_child(list); var more := _btn("", _load_more_history.bind(false)); more.name = "HistoryLoadMore"; more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN; _hist["more"] = more; body.add_child(more)
	more.gui_input.connect(func(e: InputEvent) -> void:
		if not is_queued_for_deletion() and not ModalFocus.covered(self) and e is InputEventKey and more.visible:
			var ke := e as InputEventKey; var key: int = int(ke.keycode) if ke.keycode != KEY_NONE else int(ke.physical_keycode)
			if ke.pressed and not ke.echo and not ke.ctrl_pressed and not ke.alt_pressed and not ke.meta_pressed and key == KEY_DOWN:
				if is_instance_valid(scroll) and scroll.get_global_rect().intersects(more.get_global_rect()): _load_more_history(true)
				elif is_instance_valid(scroll): scroll.grab_focus(); _scroll_by_key(KEY_DOWN)
				more.accept_event())
	_append_history_to(maxi(HISTORY_PAGE, int(_hist["shown"])), false); var op_box: Variant = (_hist["openers"] as Dictionary).get(int(_hist["open"]), null)
	if int(_hist["open"]) >= 0 and op_box is Control and is_instance_valid(op_box): T3.set_fold(op_box as Control, true, true)
func _set_history_filter(mode: String) -> void:
	if str(_hist["filter"]) == mode: return
	_hist.merge({"filter": mode, "shown": HISTORY_PAGE, "open": -1, "sgen": int(_hist["sgen"]) + 1}, true); scroll.scroll_vertical = 0; render(); var btn := body.find_child("HistoryFilterVictories" if mode == "victories" else "HistoryFilterAll", true, false) as Control
	if btn != null: btn.grab_focus()
func _append_history_to(target: int, rewire := true) -> void:
	var list := _hist["list"] as VBoxContainer; var matches: Array = _hist["idx"]; var all_rows: Array = _hist["all"]
	if not is_instance_valid(list): return
	for pos in range(list.get_child_count(), mini(target, matches.size())): list.add_child(_history_row(all_rows[int(matches[pos])] as Dictionary, int(matches[pos])))
	var shown := list.get_child_count(); _hist["shown"] = maxi(HISTORY_PAGE, shown); var left := matches.size() - shown; var step := mini(HISTORY_PAGE, left); var cnt := _hist["count"] as Label; var more := _hist["more"] as Button
	if is_instance_valid(cnt): cnt.visible = not matches.is_empty(); cnt.text = "Showing %d of %d" % [shown, matches.size()]
	if is_instance_valid(more): more.visible = left > 0; more.text = "Show %d more (%d left)" % [step, left] if left > step else "Show %d more" % step
	if rewire: _wire_focus_neighbors()
func _opener_at(pos: int) -> Control:
	var m: Array = _hist["idx"]; var box: Variant = (_hist["openers"] as Dictionary).get(int(m[pos]), null) if pos >= 0 and pos < m.size() else null; var op: Variant = (box as Control).get_meta("opener", null) if box is Control and is_instance_valid(box) else null; return op as Control if op is Control and is_instance_valid(op) else null
func _queue_layout(fn: Callable, hops := 2) -> void:
	_hist["lfn"] = fn; _hist["lhops"] = hops
	if is_inside_tree() and not get_tree().process_frame.is_connected(_on_layout_frame): get_tree().process_frame.connect(_on_layout_frame)
func _on_layout_frame() -> void:
	var h := int(_hist["lhops"]) - 1; _hist["lhops"] = h
	if h > 0: return
	var fn: Callable = _hist["lfn"]; _hist["lfn"] = Callable()
	if is_inside_tree() and get_tree().process_frame.is_connected(_on_layout_frame): get_tree().process_frame.disconnect(_on_layout_frame)
	if not is_queued_for_deletion() and is_instance_valid(scroll) and fn.is_valid(): fn.call()
func _load_more_history(from_key := false) -> void:
	var list := _hist["list"] as VBoxContainer; var more := _hist["more"] as Button
	if not is_instance_valid(list): return
	var prev_n := list.get_child_count(); var sv := scroll.scroll_vertical; var had_focus := is_instance_valid(more) and more.has_focus(); _append_history_to(prev_n + HISTORY_PAGE)
	var ops: Array = range(prev_n, list.get_child_count()).map(_opener_at).filter(func(c): return c != null); var first_new: Control = ops[0] if not ops.is_empty() else null
	if from_key or had_focus:
		var first_row: Control = list.get_child(prev_n) as Control if prev_n < list.get_child_count() else null; var focus_t: Control = first_new if first_new != null else scroll; var reveal_t: Control = first_new if first_new != null else (first_row if first_row != null else scroll)
		var land := func() -> void:
			if is_instance_valid(focus_t) and focus_t.is_visible_in_tree() and not focus_t.has_focus(): focus_t.grab_focus()
			if is_instance_valid(reveal_t) and reveal_t.is_visible_in_tree(): scroll.ensure_control_visible(reveal_t)
		_queue_layout(land, 2); return
	scroll.scroll_vertical = sv
func _on_history_toggle(box: Control, opening: bool, orig_idx: int) -> void:
	var cur := int(_hist["open"]); var prev: Variant = (_hist["openers"] as Dictionary).get(cur, null); var op: Variant = box.get_meta("opener", null)
	if opening:
		var gen := int(_hist["sgen"]) + 1; _hist["sgen"] = gen; _hist["open"] = orig_idx; var done: Array[bool] = [false]
		var show_op := func() -> void:
			if tab == "history" and int(_hist["open"]) == orig_idx and op is Control and is_instance_valid(op) and is_instance_valid(scroll): scroll.ensure_control_visible(op as Control)
		var on_settled := func(_on: bool) -> void:
			done[0] = true
			if int(_hist["sgen"]) == gen and int(_hist["open"]) == orig_idx: _queue_layout(show_op, 2)
		if cur >= 0 and cur != orig_idx and prev is Control and is_instance_valid(prev) and (prev as Control).visible:
			var clip := (prev as Control).get_parent()
			if clip != null and clip.has_signal("settled"): clip.settled.connect(on_settled, CONNECT_ONE_SHOT)
			T3.set_fold(prev as Control, false)
		if not done[0]: _queue_layout(show_op, 2)
	elif cur == orig_idx: _hist["open"] = -1
	_wire_focus_neighbors()
func _history_row(r: Dictionary, orig_idx: int) -> PanelContainer:
	var p := _panel(true); p.name = "HistoryRow_%d" % orig_idx; p.set_meta("history_row_idx", orig_idx); var card := _box(0, 8); p.add_child(card); var cr = Crest.new(); cr.fac = str(r.get("fac", "")); cr.custom_minimum_size = Vector2(px(44), px(44)); cr.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var won: bool = r.get("victory", false) == true and r.get("abandoned", false) != true; var sector: String = ROMAN[clampi(int(r.get("sector", 1)), 0, 5)]; var tname := str(r.get("title_name", "")); var who: String = str(r.get("admiral_name", "")) if str(r.get("admiral_name", "")) != "" else (story.admiral_name(str(r.get("admiral", ""))) if story != null else str(r.get("admiral", "")))
	var flag := str(r.get("flagship", "")); var lost_n := int(r.get("lost", 0)); var fl := "" if flag == "" else (". Flagship: " + (flag if (flag.begins_with("The ") or flag.begins_with("MDV ") or flag.begins_with("HNS ")) else ("the " + flag)))
	var title_c: Control = _box(2, 10, [Kit.label((who + " " + tname).strip_edges(), 18, k, GILT, semi, true, 220.0), T3.icon_chip("check", "", "Victory", &"good", k)]) if won else lbl("%s %s: %s" % [who, tname, "Stood down in sector " + sector if r.get("abandoned", false) == true else "Fell in sector " + sector], 18, BONE, semi); var sub := lbl("%s. %d battles, %d kills, %d ship%s lost%s%s." % [Time.get_date_string_from_unix_time(int(r.get("t", 0))), int(r.get("battles", 0)), int(r.get("kills", 0)), lost_n, "" if lost_n == 1 else "s", fl, (", %d minutes" % int(r.get("mins", 0))) if int(r.get("mins", 0)) > 0 else ""], 17, BONE2)
	if won: (title_c.get_child(0) as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var raw_b: Variant = r.get("build"); var build := Career.build_of(r); var has_v := raw_b is Dictionary and int(build.get("v", 0)) > 0; var hv: Variant = (raw_b as Dictionary).get("heat") if has_v else null; var sv: Variant = (hv as Dictionary).get("score") if hv is Dictionary and (hv as Dictionary).has("score") else null; var sc := int(sv) if (sv is int or sv is float) and is_finite(float(sv)) and float(sv) >= 0.0 and float(sv) == floor(float(sv)) else -1; var diff := str(build.get("difficulty", "")) if has_v else ""; var pt := has_v and bool(build.get("playtest_all", false))
	var mr: Control = _box(1, 8, [_seal_mark(Career.threat_seal(sc)) if sc >= 0 else null, _box(0, 0, [lbl(diff.capitalize(), 17, BONE, semi, false) if diff in ["standard", "veteran"] else null, lbl("Threat %d" % sc, 17, T3.colour(&"money") if sc >= 6 else BONE2, regular, false) if sc >= 0 else null, lbl("Playtest", 17, BONE2, regular, false) if pt else null])]) if won and (sc >= 0 or diff in ["standard", "veteran"] or pt) else null
	if mr != null: mr.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	card.add_child(_box(1, 12, [cr, _box(0, 4, [title_c, sub], true), mr])); var raw_f: Variant = build.get("fleet", []); var fleet: Array = (raw_f as Array).filter(func(s): return s is Dictionary and (str(s.get("hull", "")) != "" or str(s.get("name", "")) != "")) if has_v and raw_f is Array else []
	if won and not fleet.is_empty():
		var detail := Kit.disclosure_lazy(card, "Fleet and refits", "Career", k, _fill_history_build.bind(r, build, fleet), _on_history_toggle.bind(orig_idx)); detail.set_meta("history_row_idx", orig_idx); var opener := detail.get_meta("opener", null) as Button; (_hist["openers"] as Dictionary)[orig_idx] = detail
		if opener != null: opener.name = "HistoryOpen_%d" % orig_idx; opener.set_meta("history_row_idx", orig_idx)
	return p
func _history_ship_row(s: Dictionary, fac: String, is_flag: bool, lost: bool, T: Dictionary) -> Control:
	var wide := _layout_size.x / k >= 960.0; var hull_id := str(s.get("hull", "")); var hulls_t: Dictionary = T["HULLS"]; var hd: Dictionary = hulls_t[hull_id] if hulls_t.get(hull_id) is Dictionary else {}; var hcls := str(hd.get("cls", s.get("cls", ""))); var code := HullTable.template_code(str(hd.get("fac", fac)), hcls, hull_id, HullTable.reviewed_ships()) if hcls != "" or hull_id != "" else ""
	var berth := Control.new(); berth.custom_minimum_size = Vector2(px(108), px(38)); berth.size_flags_vertical = Control.SIZE_SHRINK_CENTER; berth.mouse_filter = Control.MOUSE_FILTER_IGNORE; var tex := Kit.silhouette(code)
	berth.draw.connect(func() -> void:
		if tex != null:
			var ts := tex.get_size(); var ds := ts * minf(berth.size.x / maxf(1.0, ts.x), berth.size.y / maxf(1.0, ts.y)); berth.draw_texture_rect(tex, Rect2((berth.size - ds) * 0.5, ds), false, Color(BONE3, 0.7) if lost else BONE)
		if is_flag: berth.draw_texture_rect(Keel.glyph("crown", true), Rect2(Vector2(px(2), px(2)), Vector2.ONE * float(px(16))), false, T3.colour(&"money"))
		if lost: berth.draw_line(Vector2(berth.size.x * 0.65, float(px(6))), Vector2(berth.size.x * 0.35, berth.size.y - float(px(6))), T3.colour(&"danger"), T3.wave_stroke(maxf(0.1, k)), true))
	var sname := str(s.get("name", "")) if str(s.get("name", "")) != "" else str(hd.get("n", hull_id)); var mk: String = ROMAN[clampi(_safe_int(s.get("mk", 1)), 1, 5)]; var hlabel := str(hd.get("n", hull_id)); var sl := Kit.label(sname, 18, k, BONE2 if lost else BONE, semi, true, 130.0); sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var info := _box(0, 0, [_box(2, 8, [sl, T3.icon_chip("", "", "Flagship", &"money", k) if is_flag else null]), lbl(("%s  Mark %s" % [hlabel, mk]) if hlabel != "" else ("Mark " + mk), 17, BONE3 if lost else BONE2)], true); var refits: Array = (s.get("refits", []) as Array).filter(func(m): return str(m) != "") if s.get("refits") is Array else []; var rv: Control = _box(0, 2, refits.map(func(m): return _glyph_line("refit", _fac_label(T["MOD_NAMES"] as Dictionary, T["MODULES"] as Dictionary, fac, str(m)), BONE3 if lost else BONE2)), true) if not refits.is_empty() else null
	if rv != null: rv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return _box(1 if wide else 0, 12 if wide else 4, [berth, info, rv])
func _fill_history_build(box: VBoxContainer, r: Dictionary, build: Dictionary, fleet: Array) -> void:
	var T := _tables(); var fac := str(r.get("fac", "")); var left := _box(0, 6, [], true); left.size_flags_stretch_ratio = 1.4; var right := _box(0, 6, [], true); var survivors: Array = fleet.filter(func(s): return (s as Dictionary).get("survived", true) != false); var lost_ships: Array = fleet.filter(func(s): return (s as Dictionary).get("survived", true) == false); var flag_name := str(r.get("flagship", "")); var unique_flag := flag_name != "" and survivors.filter(func(s): return str((s as Dictionary).get("name", "")) == flag_name).size() == 1
	if not survivors.is_empty():
		left.add_child(lbl("SURVIVING FLEET", 17, BONE2, semi, false))
		for s in survivors: left.add_child(_history_ship_row(s as Dictionary, fac, unique_flag and str((s as Dictionary).get("name", "")) == flag_name, false, T))
	if not lost_ships.is_empty():
		left.add_child(_box(1, 6, [_keel_icon("lost", T3.colour(&"danger")), lbl("LOST", 17, T3.colour(&"danger"), semi, false)]))
		for s in lost_ships: left.add_child(_history_ship_row(s as Dictionary, fac, false, true, T))
	var trig := func(c: int, tone: StringName) -> Control: return T3.icon_chip("", "", "Triggered %d time%s" % [c, "" if c == 1 else "s"], tone, k)
	var top_b: Dictionary = build.get("top_boon", {}) if build.get("top_boon") is Dictionary else {}; var top_id := str(top_b.get("id", "")); var top_cnt := _safe_int(top_b.get("count", 0)); var shown_top := false; var faces_t: Dictionary = T["REWARD_FACE"]; var boons_t: Dictionary = T["BOONS"]; var b_rows: Array = []; var aspect_id := str(build.get("aspect", ""))
	for b in (build.get("boons", []) if build.get("boons") is Array else []):
		if not (b is Dictionary) or str((b as Dictionary).get("id", "")) == "": continue
		var bid := str((b as Dictionary).get("id", "")); var pill: Control = trig.call(top_cnt, &"good") if bid == top_id and top_cnt > 0 and not shown_top else null; shown_top = shown_top or pill != null; b_rows.append(_glyph_line(_icon_of(faces_t, "boon:" + bid, "nova"), _fac_label({}, boons_t, fac, bid), BONE, pill))
	var secs: Array = [["FLAGSHIP LOADOUT", [_glyph_line("refit", _fac_label({}, T["ASPECTS"] as Dictionary, fac, aspect_id), BONE)] if aspect_id != "" else []], ["PROTOCOLS", b_rows], ["EARLIER PROTOCOL", [_glyph_line(_icon_of(faces_t, "boon:" + top_id, "nova"), _fac_label({}, boons_t, fac, top_id), BONE2, trig.call(top_cnt, &"neutral"))] if top_id != "" and top_cnt > 0 and not shown_top else []], ["SALVAGE", (build.get("relics", []) as Array).filter(func(x): return str(x) != "").map(func(x): return _glyph_line(_icon_of(T["RELIC_CARDS"] as Dictionary, str(x), "crate"), _fac_label(T["RELIC_NAMES"] as Dictionary, T["RELICS"] as Dictionary, fac, str(x)), BONE)) if build.get("relics") is Array else []]]
	for sec in secs:
		if not (sec[1] as Array).is_empty():
			right.add_child(lbl(str(sec[0]), 17, BONE2, semi, false))
			for item in sec[1]: right.add_child(item as Node)
	box.add_child(_box(1 if _layout_size.x / k >= 960.0 else 0, 20, [left, right if right.get_child_count() > 0 else null], true))
	if right.get_child_count() == 0: right.free()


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
		var filters := body.get_node_or_null("HistoryFilters")
		if filters != null: _wire_history_focus(filters, body_items, top_back); return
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


func _wire_history_focus(filters: Node, body_items: Array[Control], top_back: Control) -> void:
	var fbtns: Array[Control] = []; var rbtns: Array[Control] = []
	for item: Control in body_items: (fbtns if filters.is_ancestor_of(item) else rbtns).append(item)
	var af: Control = fbtns[1] if str(_hist["filter"]) == "victories" and fbtns.size() > 1 else (fbtns[0] if not fbtns.is_empty() else top_back); var fr: Control = rbtns[0] if not rbtns.is_empty() else scroll
	for i in fbtns.size():
		var fb: Control = fbtns[i]; fb.focus_neighbor_top = fb.get_path_to(top_back); fb.focus_neighbor_bottom = fb.get_path_to(fr); fb.focus_neighbor_left = fb.get_path_to(fbtns[i - 1] if i > 0 else fb); fb.focus_neighbor_right = fb.get_path_to(fbtns[i + 1] if i + 1 < fbtns.size() else fb)
	for i in rbtns.size():
		var rb: Control = rbtns[i]; rb.focus_neighbor_top = rb.get_path_to(af if i == 0 else rbtns[i - 1]); rb.focus_neighbor_bottom = rb.get_path_to(rbtns[i + 1] if i + 1 < rbtns.size() else rb); rb.focus_neighbor_left = rb.get_path_to(rb); rb.focus_neighbor_right = rb.get_path_to(rb)
func _scroll_max_y(recheck := false) -> int:
	var bar: VScrollBar = scroll.get_v_scroll_bar() if is_instance_valid(scroll) else null; var m := (bar.max_value - bar.page) if bar != null else 0.0; return maxi(0, int(ceilf(maxf(m, body.get_combined_minimum_size().y - scroll.size.y) if recheck and is_instance_valid(scroll) and is_instance_valid(body) else m)))
func _set_scroll_y(target_y: int, to_end: bool) -> void:
	if tab == "history" and is_instance_valid(scroll): scroll.scroll_vertical = _scroll_max_y() if to_end else clampi(target_y, 0, _scroll_max_y())
func _hist_scroll_key(key: int, max_y: int, page_step: int, line_step: int) -> bool:
	var list := _hist["list"] as VBoxContainer; var matches: Array = _hist["idx"]; var more := _hist["more"] as Button; var hist_more := is_instance_valid(list) and list.get_child_count() < matches.size(); _hist["sgen"] = int(_hist["sgen"]) + 1; _hist["lfn"] = Callable(); _hist["lhops"] = 0
	var vp: Viewport = get_viewport(); var fo: Control = vp.gui_get_focus_owner() if vp != null else null; var in_body := fo != null and is_instance_valid(body) and body.is_ancestor_of(fo); var to_end := key == KEY_END
	if key == KEY_HOME:
		var tgt: Control = (_opener_at(0) if _opener_at(0) != null else body.find_child("HistoryFilterVictories" if str(_hist["filter"]) == "victories" else "HistoryFilterAll", true, false) as Control) if in_body else null
		if tgt != null: tgt.grab_focus()
		scroll.scroll_vertical = 0; return true
	if not to_end and not (hist_more and ((key == KEY_PAGEDOWN and scroll.scroll_vertical + page_step >= max_y - line_step) or (key == KEY_DOWN and scroll.scroll_vertical >= max_y))):
		if fo == more and key in [KEY_PAGEUP, KEY_PAGEDOWN, KEY_UP, KEY_DOWN]: scroll.grab_focus()
		return false
	var target_y := scroll.scroll_vertical + (page_step if key == KEY_PAGEDOWN else line_step)
	if hist_more: _append_history_to(matches.size() if to_end else list.get_child_count() + HISTORY_PAGE); max_y = _scroll_max_y(true)
	if to_end and in_body and not matches.is_empty(): (_opener_at(matches.size() - 1) if _opener_at(matches.size() - 1) != null else scroll).grab_focus()
	elif not to_end and fo == more: scroll.grab_focus()
	scroll.scroll_vertical = max_y if to_end else clampi(target_y, 0, max_y); _queue_layout(_set_scroll_y.bind(target_y, to_end), 2); return true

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
	if tab == "history" and _hist_scroll_key(key, max_y, page_step, line_step): return true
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
