extends CanvasLayer
# The campaign screens (G3): draws the campaign's current page and modal (godot/campaign/campaign.gd) the way today's game
# lays them out (campaign_run.js, campaign_meta.js, head.html): the same wording, the same buttons in the same order.
# Every button calls campaign.act(name, arg); the UI never changes campaign state itself.
# PC only: mouse, plus keys: Esc closes a dialog that has a close button, 1 to 9 pick a dialog's choices in order,
# Tab and the arrow keys move between buttons and map nodes, Enter or Space presses the focused one.
# Colours and fonts match the battle HUD (godot/ui/battle/hud.gd). Sizes scale with the window height (designed at 1080).

const Rules = preload("res://rules/rules.gd")
const RulesRef = preload("res://ui/theme/rules_reference.gd")   # issue 1454 REF-1: the rules reference topic in How to play
const CampaignTips = preload("res://ui/campaign/campaign_tips.gd")
const RowHover = preload("res://ui/campaign/row_hover.gd")
var teaching: Node
const Map3D = preload("res://ui/campaign/map3d.gd")
const LoadClock = preload("res://main/load_clock.gd")
const ChoiceScript = preload("res://ui/campaign/choice_button.gd")
const ExplainChip := preload("res://ui/campaign/explain_chip.gd")
const Equation := preload("res://ui/campaign/event_equation.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const KeyBindingsDrawer := preload("res://ui/theme/key_bindings_drawer.gd")
const Crest = preload("res://ui/campaign/crest.gd")
const FactionIds = preload("res://rules/faction_ids.gd")   # R590: asset data (scars.json kinds) keeps the old faction ids
const CaptainFace := preload("res://ui/captain_face.gd")
const UiScale = preload("res://ui/ui_scale.gd")
const ModalFocus = preload("res://ui/theme/modal_focus.gd")   # issue 1559

const GS = preload("res://ui/theme/glass_shell.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")   # issue 1217: the shared front-end kit (wrap-safe labels, sound)
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const Frames = preload("res://ui/campaign/map_frames.gd")   # issue 3809: the map column's frames and motion, one place
const View = preload("res://campaign/campaign_view.gd")   # read-only views of the run for the screens (audit pass 1, finding 12)
# The colours come from glass_shell.gd. Keep the existing campaign text roles and use the orders-sheet strengths.
const INK := GS.INK
const IRON := GS.IRON
const IRON2 := GS.IRON2
const IRON3 := GS.IRON3
const BONE := GS.TEXT
const BONE2 := GS.TEXT2
const BONE3 := GS.TEXT_DIM
const VERD := GS.VERD
const BLOOD := GS.BLOOD
const EMBER := GS.EMBER
const ALERT := GS.HUNTER
const HULL := GS.HULL
const HULL_LOW := GS.HULL_LOW
const FRIEND := GS.FRIEND
const GLASS := GS.SHELL
const BLUE := GS.BLUE            # B4 blue event options (ui_spec.md 5.1 BLUE)
# The approved words (lore round 8, R59; rename_map_final.md): core, signal, protocol, sync, and salvage for the relic
# item type (Opus's veto of V14). The map screen's own strings read these. Ids never change.
const TERMS := {"patron": "core", "patrons": "cores", "sigil": "signal", "boon": "protocol", "boons": "protocols", "favour": "sync", "relic": "salvage", "relics": "salvage"}
static func term(k: String, cap: bool = false) -> String:
	var t: String = TERMS.get(k, k)
	return (t.substr(0, 1).to_upper() + t.substr(1)) if cap else t

var C                      # the campaign (campaign.gd)
var k := 1.0
var font: Font
var font_semi: Font
var font_goth: Font                   # the display face for page and dialog titles: Big Shoulders Display caps, tracked (GS.display)
var font_caps: Font                    # section heads and tags: Big Shoulders Display caps, tracked (GS.caps)
var font_act: Font                     # the finishing action's label (GS.action_font)
var font_num: Font                     # numbers that decide something: Azeret Mono (GS.num)
var font_num_b: Font
var root: Control
var bg: ColorRect
var page_box: Control
var map3d: Control                    # the 3D sector map, kept alive between renders (it animates)
var use_3d_map := true                # always true: the flat map (map_view.gd) is retired (R51 audit); kept for the shot harness
var ai_level := "standard"             # the battle setting the shell uses (godot/main settings "ai"); the map's danger bands follow it
var map_quality := "high"             # the 3D map's detail, "high" or "low" (R51): from the game's Graphics setting, then the map's own toggle
var modal_box: Control
var toast_box: VBoxContainer
var theme_main: Theme
var extra_title_buttons: Array = []   # [label, Callable] added under the title menu by the game shell (skirmish, settings ...)
var hide_on_battle := false           # the game shell shows its own battle scene on the battle page
var _acts: Array = []                 # the buttons the current screen allows
var _modal_acts: Array = []
var _reward_target := ""
var _modal_scroll: ScrollContainer
var _modal_kind := ""
var _shown_modal
var _page_scroll: ScrollContainer
var _page_key: Array = []
var _figures := {}   # what this page's counting figures last said (issue 4721)
var _page_focus_key := ""
var _page_focus_point := Vector2.INF
var _dirty := false
var _yard_bar: Button = null
var _yard_tip_dock: HBoxContainer
var _fs_name := ""
var _map_overlay_host: Control
var _map_overlay_panel: Control
var _map_focus_key := ""
var _sector_detail_run
var _sector_detail_number := 0
var _sector_extra := PackedStringArray()
const ROUTE_TEACHING := "Cut through to the command fleet holding the jump gate. Stops carrying a Lattice core signal award run-long system protocols."


func _plain(value: String, screen: String, role: String, col := BONE, face: Font = null, style := "") -> Label:
	return Kit.role_label(value, screen, role, k, col, face, style)

func _ready() -> void:
	layer = 20
	font = GS.body(); font_semi = GS.semi(); font_num = GS.num(); font_num_b = GS.num_bold()   # Lime Tactical faces (ui_style.md 4)
	root = Control.new(); root.set_anchors_preset(Control.PRESET_FULL_RECT); add_child(root)
	bg = ColorRect.new(); bg.color = INK; bg.set_anchors_preset(Control.PRESET_FULL_RECT); root.add_child(bg)
	map3d = Map3D.new(); map3d.ui = self; map3d.visible = false; root.add_child(map3d)
	page_box = Control.new(); page_box.set_anchors_preset(Control.PRESET_FULL_RECT); page_box.mouse_filter = Control.MOUSE_FILTER_IGNORE; root.add_child(page_box)
	modal_box = Control.new(); modal_box.set_anchors_preset(Control.PRESET_FULL_RECT); modal_box.mouse_filter = Control.MOUSE_FILTER_IGNORE; root.add_child(modal_box)
	toast_box = VBoxContainer.new(); toast_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM); toast_box.grow_horizontal = Control.GROW_DIRECTION_BOTH; toast_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE; toast_box.alignment = BoxContainer.ALIGNMENT_END; root.add_child(toast_box)
	get_viewport().size_changed.connect(func(): _rescale(); _dirty = true)
	_rescale()
	map_quality = _load_map_quality()
	Kit.watch_sound(self)   # issue 1448: every button and choice on every campaign screen and dialog plays the ui cues

const MAP_PREFS := "user://campaign_map.json"
static var prefs_path := MAP_PREFS   # checks point this at a scratch file before they build a UI
# One read and one merge-write for the map's remembered choices (detail, fleet folded), so saving one never drops another.
static func read_map_prefs() -> Dictionary:
	if FileAccess.file_exists(prefs_path):
		var j := JSON.new()
		if j.parse(FileAccess.get_file_as_string(prefs_path)) == OK and j.data is Dictionary: return j.data
	return {}
static func write_map_prefs(patch: Dictionary) -> void:
	var data := read_map_prefs()
	data.merge(patch, true)
	var f = FileAccess.open(prefs_path, FileAccess.WRITE)
	if f != null: f.store_string(JSON.stringify(data))
func _load_map_quality() -> String:   # the map's own toggle wins; otherwise the game's Graphics setting (Low -> low)
	var pq = read_map_prefs().get("quality")
	if pq in ["high", "low"]: return pq
	var saved := preload("res://main/player_settings.gd").read_saved()
	return "low" if saved.get("quality") == "low" else "high"


func set_map_quality(qv: String) -> void:
	map_quality = qv
	write_map_prefs({"quality": qv})
	if map3d != null: map3d.set_quality(qv)
	_dirty = true
func _font(p: String) -> Font:
	if ResourceLoader.exists(p): return load(p)
	var f = FontFile.new()
	if FileAccess.file_exists(p): f.load_dynamic_font(p)
	return f

func bind(campaign) -> void:
	C = campaign
	teaching = CampaignTips.new(); add_child(teaching); teaching.bind(C); teaching.clock_shown = hunter_strip_shown; teaching.legend_rect = stop_legend_rect
	if "playtest_default" in C: C.playtest_default = true   # R1 (Ryan, Nov 1): the real game opens with everything unlocked for playtests; the player can switch it off
	C.changed.connect(func(): _dirty = true)
	var story := _story()
	if story != null:
		story.title_earned.connect(func(_row): _dirty = true)
		story.medal_earned.connect(func(_id, _name): _dirty = true)
	_dirty = true

func _rescale() -> void:
	k = UiScale.k_for(get_viewport().get_visible_rect().size)   # the one shared law (ui_spec.md section 4); its ceiling was 2.5 here
	font_goth = GS.display(k); font_caps = GS.caps(k); font_act = GS.action_font(k)   # tracked faces follow k (ui_style.md 4)
	theme_main = _make_theme(); root.theme = theme_main

func px(v: float) -> int: return int(round(v * k))

func _process(delta: float) -> void:
	if C == null: return
	if not is_equal_approx(k, UiScale.k_for(get_viewport().get_visible_rect().size)):
		_rescale()
		_dirty = true
	if C.RUN != null:
		if not is_same(_end_live_run, C.RUN): _end_live_run = C.RUN; _end_last_flagship = {}
		var fs = C.flagshipOf()
		if fs != null: _end_last_flagship = fs # Keep the real dictionary, which applyBattle updates before removing a lost hull.
	if not C.has_arc_source() and _story() != null:
		C.bind_story_arcs(_story())
	if _dirty:
		_dirty = false; render()
	if C.RUN != null and _story() != null:   # a rename in the story dialog changes the flagship's name without a campaign signal
		var fs = C.flagshipOf(); var nm = str(fs["name"]) if fs != null else ""
		if nm != _fs_name:
			_fs_name = nm; _dirty = true
	# The battle can hide either the page or this whole layer. Wait to start the toast timer until it can be seen.
	if visible and root.visible and not C.toasts.is_empty():
		for t in C.toasts: _toast(t)
		C.toasts.clear()

# ---------------- theme ----------------
# The existing campaign shapes and metrics take their colours from the orders sheet.
func _sb(bgc: Color, border: Color, bw: int = 1, rad: int = 0, pad: float = 8.0) -> StyleBoxFlat:   # a plain square box (rare: a few bars)
	var s = StyleBoxFlat.new(); s.bg_color = bgc; s.border_color = border
	s.set_border_width_all(bw); s.set_corner_radius_all(0)
	s.content_margin_left = px(pad * 1.4); s.content_margin_right = px(pad * 1.4); s.content_margin_top = px(pad); s.content_margin_bottom = px(pad)
	return s
# A backing with an accent bar on its left (the old "glass" panels): a solid well, its left bar in the accent colour.
# Kept by name for the map's hover card and the older pages; side, aw, rad and shadow are no longer used (square, flat).
func _glass(_bgc: Color, accent: Color, _side: String = "left", _aw: int = 3, _rad: int = 3, pad: float = 10.0, _shadow: float = 10.0) -> StyleBox:
	return GS.well(k, Color(0, 0, 0, 0), pad * 1.2, pad, accent)
func _make_theme() -> Theme:
	var t = GS.make_theme(k, font, font_semi, 17)   # locked UI-F2 9-patch theme kit via GS.make_theme at base 17
	t.set_font_size("font_size", "Button", px(17))
	for f in ["normal_font_size", "bold_font_size", "mono_font_size"]: t.set_font_size(f, "RichTextLabel", px(17))
	t.set_font_size("font_size", "TooltipLabel", px(17))
	var sep = StyleBoxLine.new(); sep.color = UiF2.STEEL_MUTED; sep.thickness = max(1, px(1))
	t.set_stylebox("separator", "HSeparator", sep)
	return t

# ---------------- small builders ----------------
func hexs(c: Color) -> String: return "#" + c.to_html(false)
func esc(s) -> String: return str(s).replace("[", "[lb]")
func lbl(text: String, size: float = 17, col: Color = BONE, f: Font = null, wrap: bool = true) -> Label:
	var l = Label.new(); l.text = text; l.add_theme_font_size_override("font_size", px(size)); l.add_theme_color_override("font_color", col)
	if f != null: l.add_theme_font_override("font", f)
	# issue 1217: every label wraps inside its container (the kit's wrap_safe). A short label keeps its natural width; a
	# longer one starts at LBL_CAP and wraps to whatever room it is given, so a long admiral name no longer widens its card
	# (the old rule wrapped only past 30 characters).
	if wrap: Kit.wrap_safe(l, f if f != null else font, px(size), px(LBL_CAP))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
const LBL_CAP := 200.0
func num(text: String, size: float = 17, col: Color = BONE, bold: bool = true) -> Label:   # a number that decides something: Azeret Mono
	return lbl(text, size, col, font_num_b if bold else font_num, false)
func rich(bb: String, size: float = 17) -> RichTextLabel:
	var r = RichTextLabel.new(); r.bbcode_enabled = true; r.fit_content = true; r.scroll_active = false; r.text = bb
	r.add_theme_font_size_override("normal_font_size", px(size)); r.add_theme_font_size_override("bold_font_size", px(size)); r.add_theme_font_size_override("mono_font_size", px(size))
	r.mouse_filter = Control.MOUSE_FILTER_PASS; r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return r
func rich_inline(bb: String, size: float = 17) -> RichTextLabel:   # one line, as wide as its text (for flow rows)
	var r = rich(bb, size); r.autowrap_mode = TextServer.AUTOWRAP_OFF; r.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN; r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r
func c(text: String, col: Color) -> String: return "[color=" + hexs(col) + "]" + text + "[/color]"
func n_(text: String, col: Color = BONE) -> String: return "[code]" + c(text, col) + "[/code]"   # a number in rich text: the number face
# a page or dialog title: Big Shoulders Display caps, tracked (GS.display); the size argument keeps the old scale (x 0.7)
func gothic(text: String, size: float = 52) -> Label: return lbl(text.to_upper(), size * 0.7, BONE, font_goth, true)
func _readout(label: String, value: String, col: Color, right: bool = false) -> Control:   # a big number: Azeret Mono, its label in caps
	var v = vbox(0); var a = caps(label, 17, BONE3); var b = num(value, 28, col)   # label 17: the text floor (RULEBOOK 9.4)
	if right: a.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT; b.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v.add_child(a); v.add_child(b); return v

func vbox(sep: float = 8) -> VBoxContainer:
	var v = VBoxContainer.new(); v.add_theme_constant_override("separation", px(sep)); return v
func hbox(sep: float = 10) -> HBoxContainer:
	var h = HBoxContainer.new(); h.add_theme_constant_override("separation", px(sep)); return h
func spacer() -> Control:
	var s = Control.new(); s.size_flags_horizontal = Control.SIZE_EXPAND_FILL; return s
func flow(sep: float = 14) -> HFlowContainer:
	var f = HFlowContainer.new(); f.add_theme_constant_override("h_separation", px(sep)); f.add_theme_constant_override("v_separation", px(sep)); return f
# A block of text on a solid well (ui_style.md 3). The border colour, when it is not the quiet IRON3, becomes the well's left
# bar (for example a core's colour). A box filled with its own border colour is a tag.
func panel(border: Color = IRON3, bgc: Color = IRON, pad: float = 14) -> PanelContainer:
	var p = PanelContainer.new()
	var sb: StyleBox
	if bgc.a > 0.9 and bgc == border: sb = GS.tag(k, border, true); sb.content_margin_left = px(pad); sb.content_margin_right = px(pad)
	elif border == IRON3 or border.a == 0.0:
		p.theme_type_variation = UiF2.VAR_TROUGH
		sb = UiF2.trough_box(k, pad, pad * 0.7)
	else:
		p.theme_type_variation = UiF2.VAR_PANEL
		sb = UiF2.panel_box(k, pad, pad * 0.7)
	p.add_theme_stylebox_override("panel", sb); return p
# A card on the locked UI-F2 obsidian kit (selected cards take the full thin warm-orange perimeter outline).
func card(sel: bool = false, width: float = 300) -> Array: # [PanelContainer, VBoxContainer]
	var p = PanelContainer.new(); p.custom_minimum_size.x = px(width)
	p.theme_type_variation = UiF2.VAR_PANEL
	p.add_theme_stylebox_override("panel", UiF2.make_stylebox("tab_active_normal.png", k, 14.0, 12.0) if sel else UiF2.panel_box(k, 14.0, 12.0))
	var v = vbox(6); p.add_child(v); return [p, v]
# One modal panel per region on the locked UI-F2 modal frame.
func shell_panel(pad: float = 14) -> PanelContainer:
	var p = PanelContainer.new()
	UiF2.style_panel(p, UiF2.VAR_MODAL, k, pad, pad)
	return p
# A section head inside a panel: neutral tracked caps (GS.caps).
func sec_head(t: String, right: String = "", right_col: Color = BONE3) -> Control:
	var h = hbox(8); h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(lbl(t.to_upper(), 17, BONE, GS.medium(), false))
	if right != "": h.add_child(spacer()); h.add_child(lbl(right, 17, right_col, GS.medium(), false))
	return h
# A small square tag (UP, HUNTER, ELITE, LOCKED): filled for a state, outlined for a side or a kind
func tagl(t: String, col: Color, filled: bool = false, size: float = 17) -> Label:
	var l = lbl(t.to_upper(), size, INK if filled else col, GS.medium(), false)
	l.add_theme_stylebox_override("normal", GS.tag(k, col, filled)); l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return l
# A key cap beside an action ("1", "Esc"): the key always shows next to what it does
func keycap(key: String, on_ember: bool = false) -> Label:
	var l = lbl(key, 17, GS.ON_EMBER if on_ember else BONE2, font_num_b, false)
	l.add_theme_stylebox_override("normal", GS.keycap_on_ember(k) if on_ember else GS.keycap(k))
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER; l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l
func bar(f: float, w: float = 0) -> Control:   # a hull bar: segmented, HULL_LOW under the one hull-low line (HD9)
	var b = GS.seg_bar(k, f, HULL_LOW if f < 0.35 else HULL, GS.BAR_TRACK, 6, 10)
	b.custom_minimum_size.x = px(w); b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return b
# A button for one of the screen's allowed actions; returns null when the screen does not offer it.
func _find(list: Array, act: String, arg) -> Array:
	var a = "" if arg == null else str(arg)
	for x in list:
		if x[0] == act and x[1] == a: return x
	return []
func _arg_of(list: Array, act: String) -> String:   # the arg of the first button with this action ("" when none)
	for x in list:
		if x[0] == act: return x[1]
	return ""
# Issue 4299 (A5): a number key only ever selects one of these options; Enter or the dialog's own button confirms it
# (reward_pick.gd). Everything else in a dialog (Back, Reroll, Continue) has its own button, so no digit commits anything.
# Keep the hints and dispatch on the same rule.
const PICK_ACTS := ["takeBoon", "takePerk", "takeRelic", "eatCore", "eventChoice", "repairStop"]
const RewardPick = preload("res://ui/campaign/reward_pick.gd")
const RewardCard = preload("res://ui/campaign/reward_card.gd")
const RewardFace = preload("res://ui/campaign/reward_face.gd")
var _pick: RewardPick = null
var _pick_cards: Array = []      # [card, its name] in digit order, gathered while a dialog builds
var _pick_kept := ["", null]     # the option selected before a rebuild of the same dialog (a resize must not lose it)

func _is_pick(act: String, arg) -> bool:
	return act in PICK_ACTS or (act == "rewardNext" and str(arg) == str(C.VICTORY_REWARD_ID))

func _number_actions(list: Array) -> Array:
	if C.modal_d == null: return []
	return list.filter(func(a): return a[2] == 1 and _is_pick(str(a[0]), a[1]))

# A choice in the open dialog becomes one of its options.
func _offer_pick(card: Control, act: String, arg, title: String, list) -> void:
	if C.modal_d != null and is_same(list, _modal_acts) and _is_pick(act, arg) and not card.disabled: _pick_cards.append([card, title])

# The number key that picks this action in a dialog (1 to 9 pick the numbered actions in order).
func _key_for(list, act: String, arg) -> String:
	if list == null or C.modal_d == null or list != _modal_acts: return ""
	if act == "boonReroll": return "R"
	var on := _number_actions(list)
	var a0 = "" if arg == null else str(arg)
	for i in range(min(9, on.size())):
		if on[i][0] == act and on[i][1] == a0: return str(i + 1)
	return ""
const HOLD_ACTS := ["abandonRun", "sellConfirm"]

# A highlighted button either confirms an action (ember) or shows the current selection (bone).
func abtn(text: String, act: String, arg = "", primary: bool = false, small: bool = false, list = null) -> Button:
	var found = _find(list if list != null else _acts, act, arg)
	if found.is_empty(): return null
	var b = Button.new(); b.text = T3.title_case("Back to ledger" if _end_return and act == "title" else text); b.disabled = found[2] == 0; b.focus_mode = Control.FOCUS_ALL
	GS.button_pointer(b)
	if small: b.add_theme_font_size_override("font_size", px(17))
	if primary:
		var ui_role := "tab_active" if act in ["pickFaction", "pickAdmiral", "progTab"] else "primary"
		UiF2.style_button(b, ui_role, k, 17.0 if small else 18.0, cue_role(act, "primary" if ui_role == "primary" else "tab"))
	# issue 1559 item 7: in a dialog its number key shows after the label, as on the choices and the finishing action (a
	# boon's Reroll ran with no cap shown; Decline was cut in issue 4049 Package 2A)
	var kk = _key_for(list, act, arg)
	if act == "boonReroll": Dialog.order_words(b, b.text, k, kk)   # the footer's quiet order, as Keep in Hold is
	elif kk != "":
		var cap = keycap(kk); cap.mouse_filter = Control.MOUSE_FILTER_IGNORE; cap.name = "keycap"
		cap.anchor_left = 1.0; cap.anchor_right = 1.0; cap.anchor_top = 0.5; cap.anchor_bottom = 0.5
		cap.offset_left = -px(10); cap.offset_right = -px(10); cap.offset_top = 0; cap.offset_bottom = 0
		cap.grow_horizontal = Control.GROW_DIRECTION_BEGIN; cap.grow_vertical = Control.GROW_DIRECTION_BOTH
		b.add_child(cap)
		var tw = b.get_theme_font("font").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x
		var cw = font_num_b.get_string_size(kk, HORIZONTAL_ALIGNMENT_LEFT, -1, px(17)).x + px(20)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size.x = maxf(b.custom_minimum_size.x, ceil(tw) + cw + px(44))
	var aa = found[1]
	press_tag(b, act, aa)
	var go := func() -> void:
		# A selection can retire this row before the end of the input frame.
		if act == "fitRewardRefit" and (not b.is_inside_tree() or not is_same(_shown_modal, C.modal_d)): return
		_campaign_action(act, aa)
	var role := cue_role(act, "primary" if primary and not act in ["pickFaction", "pickAdmiral", "progTab"] else "quiet")
	if act in HOLD_ACTS:
		Kit.wire_sound(b, "quiet")
		T3.hold(b, k).filled.connect(func() -> void:
			if not is_same(_shown_modal, C.modal_d): return
			Kit.play(Kit.press_cue(role))
			go.call())
	else:
		b.pressed.connect(go)
		Kit.wire_sound(b, role)
	T3.wire_refuse(b)
	return b

# The screen's finishing action (Continue, Confirm, Plot a Course, Done, Leave Shipyard): the filled ember button.
# It sits at the bottom right of its screen or dialog.
func fin(text: String, act: String, arg = "", list = null) -> Button:
	if act in HOLD_ACTS:
		var danger := abtn(text, act, arg, false, false, list)
		if danger != null: UiF2.style_button(danger, "destructive", k, 18, "quiet")
		return danger
	var found = _find(list if list != null else _acts, act, arg)
	if found.is_empty(): return null
	var b = Button.new(); b.disabled = found[2] == 0; b.focus_mode = Control.FOCUS_ALL; b.set_meta("finish", true)
	# Issue 4299 (A2): one commit button everywhere, the battle HUD's: Title Case on the kit's ember face. A dialog that opens
	# on its safe answer (Keep It, Back) names no key on the hover, for Enter and Space do not press this one there.
	var enters: bool = list != null and C.modal_d != null and not C.modal_d["kind"] in SAFE_FIRST
	Dialog.go(b, T3.title_case(text), k, "Enter" if enters else "")
	var aa = found[1]
	press_tag(b, act, aa)
	b.pressed.connect(func(): _campaign_action(act, aa))
	Kit.wire_sound(b, cue_role(act, "primary"))
	T3.wire_refuse(b)
	return b
const SAFE_FIRST := ["abandon", "brokenRun", "sell", "lineagePick", "lineageRespec", "retreat"]   # these open on their safe answer
# A footer row: the other buttons on the left of the finishing action, the finishing action last, at the right edge.
func foot(buttons: Array) -> HBoxContainer:
	var r = hbox(10); r.add_child(spacer())
	r.set_meta("modal_actions", true)
	for b in buttons:
		if b != null: b.size_flags_vertical = Control.SIZE_SHRINK_END; r.add_child(b)
	return r
# A choice (the browser's .choice): a bold line and a small line under it on a well. The selected one is lit; an accent
# (a core's colour, BLUE for a requirement you meet) is the well's left bar; in a dialog its number key shows on the right, and on the left of an event.
# Disabled (MN12): the words dim and a LOCKED tag says so; the backing keeps its alpha (ui_style.md 3), no 50% fade.
func choice(title: String, small: String, act: String, arg = "", list = null, accent = null, tag_t: String = "", tagcol: Color = BONE2, sel: bool = false, chips: Array = []) -> Control:
	var found = _find(list if list != null else _acts, act, arg)
	if found.is_empty(): return null
	var off = found[2] == 0
	var b = ChoiceScript.new(); b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var screen := "Modals"
	var role := "tab_active" if sel and not off else ("primary" if accent != null and not off else "secondary")
	var eq: bool = act == "eventChoice" and not chips.is_empty() and chips[0].size() > 4   # issue 4780: an event row ends in its equation
	var pad_x := -1.0 if role == "primary" and not eq else 18.0
	var pad_y := 12.0
	var cb := UiF2.button_boxes(role, k, pad_x, pad_y)
	b.setup(cb["disabled"] if off else cb["normal"], cb["hover"], cb["pressed"], off)
	if _is_pick(act, arg) and not off:
		b.sb_selected = UiF2.button_boxes("tab_active", k, pad_x, pad_y)["normal"]
	b.ring = GS.focus_ring(k)
	var row = hbox(12); row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var v = vbox(6); v.mouse_filter = Control.MOUSE_FILTER_IGNORE; v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var top: Control = v
	if eq and off: top = hbox(8); top.add_child(tagl("Locked", BONE3)); v.add_child(top)
	if tag_t != "": add(top, _plain(tag_t.to_upper(), screen, "requirement", BONE3 if off else tagcol, GS.medium(), "hint")); top.get_child(-1).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var title_col := BONE3 if off else UiF2.TEXT_BRIGHT
	var words: Control = _plain(title if act in ["repairStop", "eventChoice"] else T3.title_case(title), screen, "choice", title_col, font_semi)   # these are sentences: they print as the rules write them
	var kk := "" if off else _key_for(list, act, arg)
	if eq:   # its number, or a lock, stands on the left. Nothing stands between the equation and the row's edge.
		var lead: Control = RewardCard.digit(kk, k) if kk != "" else T3._pill_icon("lock", &"neutral", k)
		lead.custom_minimum_size.x = px(Equation.LEAD)
		row.add_child(lead)
		words = Equation.head(self, words, chips, small, off, _modal_scroll.custom_minimum_size.x - _modal_scroll.get_v_scroll_bar().get_combined_minimum_size().x - px(18) * 2 - px(Equation.LEAD) - px(12))
	v.add_child(words)
	var detail_col := BONE3 if off else BONE2
	if small != "":
		var c_role := "consequence"
		if screen == "Modals":
			for block in Kit.text_blocks(small, Kit.text_cap(screen, c_role)[0]):
				var cl := _plain(block, screen, c_role, detail_col, null, "hint")
				cl.add_theme_constant_override("line_spacing", px(3))
				v.add_child(cl)
		else:
			Kit.append_text(v, small, screen, c_role, k, detail_col)
	for l in v.get_children():
		if l is Label:
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(v)
	if off and not eq: row.add_child(tagl("Locked", BONE3))
	elif kk != "" and not eq: row.add_child(RewardCard.digit(kk, k))
	b.add_child(row)
	var aa = found[1]
	press_tag(b, act, aa)
	b.pressed.connect(func(): _campaign_action(act, aa))
	Kit.wire_sound(b, cue_role(act, "quiet"))
	_offer_pick(b, act, aa, title, list)
	return b
# One reward to choose (a protocol, a piece of salvage, a perk) on the shared card (reward_card.gd, issue 4299 A4).
func reward_card(act: String, arg, list: Array, spec: Dictionary) -> Control:
	var found = _find(list, act, arg)
	if found.is_empty(): return null
	spec["off"] = found[2] == 0
	spec["key"] = _key_for(list, act, arg)
	var b := RewardCard.make(k, spec)
	var aa = found[1]
	press_tag(b, act, aa)
	b.pressed.connect(func(): _campaign_action(act, aa))
	Kit.wire_sound(b, cue_role(act, "quiet"))
	_offer_pick(b, act, aa, str(spec["name"]), list)
	return b
func add(parent: Node, child) -> void:
	if child != null: parent.add_child(child)
func _boon_fleet_line(id: String, rarity: int) -> String:
	var relevance: Dictionary = C.boonFleetRelevance(id, rarity)
	if relevance.get("brace_blocked", false): return "No effect on this fleet: none of its ships can Brace."
	var kit: String = {
		"lance": "with lances", "torp": "with torpedoes", "broad": "with flank guns",
		"still": "with flank guns or batteries", "shields": "with shields",
		"brace": "that can Brace", "ram": "built to ram",
		"carrier": "with hangars", "sq": "with squadrons",
	}.get(relevance.get("need"), "")
	if kit == "": return ""
	var ships: PackedStringArray = relevance["ships"]
	var count := ships.size()
	if count > 0:
		var condition := " that have not moved" if relevance["need"] == "still" else ""
		if count == 1 and condition != "": condition = " that has not moved"
		var names := ", ".join(ships.slice(0, 3))
		if count > 3: names += " and %d more" % (count - 3)
		return "Affects %d %s %s%s: %s" % [count, "ship" if count == 1 else "ships", kit, condition, names]
	if relevance["capped"]: return "No added benefit: ships %s are already at the limit." % kit
	if relevance.has("refit"):
		return "No ship %s now. Could use later with the %s refit in your hold." % [kit, C.modName(relevance["refit"])]
	if relevance.has("hull"): return "No ship %s now. Could use later on a fitting hull." % kit
	return "No current ship %s." % kit

func _boon_fleet_gain(id: String, rarity: int) -> PackedStringArray:
	var out := PackedStringArray()
	if C == null or C.RUN == null: return out
	var fx_tiers = C.BOON_FX.get(id)
	var fx: Dictionary = fx_tiers[rarity] if (fx_tiers is Array and rarity >= 0 and rarity < fx_tiers.size() and fx_tiers[rarity] is Dictionary) else {}
	for sh in C.RUN["fleet"]:
		if fx.is_empty() or C._boon_has_room(C.derive(sh), fx):
			out.append(str(sh["name"]))
	return out

func _toast(msg: String) -> void:   # a strip with a calm VERD bar (ui_style.md 3): toasts here are news, not warnings
	var p = PanelContainer.new(); var sb = GS.strip(k, VERD); sb.content_margin_left = px(14); sb.content_margin_right = px(18); sb.content_margin_top = px(8); sb.content_margin_bottom = px(8)
	p.add_theme_stylebox_override("panel", sb); p.add_child(lbl(msg, 18, BONE)); p.custom_minimum_size.x = px(min(900, 260 + msg.length() * 7))
	toast_box.add_child(p)
	while toast_box.get_child_count() > 3: var o = toast_box.get_child(0); toast_box.remove_child(o); o.queue_free()
	var tw := p.create_tween()
	tw.tween_interval(clamp(msg.length() * 0.06, 2.2, 9.0))
	tw.tween_callback(func(): T3.leave(p, k, _reduce_motion(), true))
# ---------------- render ----------------
func render() -> void:
	_route_click_id = ""
	var pg = C.page
	var page_key: Array = [pg["kind"]]
	match pg["kind"]:
		"shipyard": page_key.append(pg["data"]["node"].get("id", ""))
		"legacy": page_key.append(C.prog_tab)
		"lineage": page_key.append(pg["data"]["id"])
		"admiral": page_key.append(desk_opts_open)
	var modal_kind := str(C.modal_d["kind"]) if C.modal_d != null else ""
	var focus := get_viewport().gui_get_focus_owner()
	_focus_hidden = focus == null or not focus.has_focus(true)   # a mouse pick keeps its ring hidden through the redraw
	var page_scroll := 0
	if page_key != _page_key:
		_figures = {}   # a new store: the old page's last count still writes to its own until that page is freed
		_page_focus_key = ""
		_page_focus_point = Vector2.INF
	else:
		if is_instance_valid(_page_scroll): page_scroll = _page_scroll.scroll_vertical
		if focus != null and page_box.is_ancestor_of(focus):
			_page_focus_key = ModalFocus.focus_key(focus)
			_page_focus_point = _scroll_focus_point(_page_scroll, focus) if is_instance_valid(_page_scroll) else Vector2.INF
	var modal_scroll := 0
	var modal_focus_key := ""
	var modal_focus_point := Vector2.INF
	# Only the same offer keeps its place: focus carried to a new one of its kind (a reroll) would pick from it unasked.
	if modal_kind == _modal_kind and is_same(_shown_modal, C.modal_d) and is_instance_valid(_modal_scroll):
		modal_scroll = _modal_scroll.scroll_vertical
		if focus != null and modal_box.is_ancestor_of(focus):
			modal_focus_key = ModalFocus.focus_key(focus)
			modal_focus_point = _scroll_focus_point(_modal_scroll, focus)
	_page_key = page_key
	if modal_kind == "event" and _modal_kind != "event" and _modal_kind != "relic_pick":
		Kit.play("ui_event_comm")
	_modal_kind = modal_kind
	if not is_same(_shown_modal, C.modal_d): _reward_target = ""
	_shown_modal = C.modal_d
	_page_scroll = null
	_modal_scroll = null
	_hunter_strip = null
	_legend = null
	if is_instance_valid(_row_tips): _row_tips.dismiss()   # issue 4663: the old page puts out its route before the new one is drawn
	for ch in page_box.get_children(): ch.queue_free()
	for ch in modal_box.get_children(): ch.queue_free()
	_acts = pg["acts"]
	if pg["kind"] != "admiral": desk_opts_open = false; _drawer_shown = false; _focus_opener = false
	if pg["kind"] != "aspect": aspect_pick = ""; podium = null
	if pg["kind"] != "admiral": _desk_podium = null   # issue 4019: the desk's live flagship leaves with its page (freed with it)
	var battle = pg["kind"] == "battle"
	root.visible = not (battle and hide_on_battle and (C.modal_d == null or C.modal_d["kind"] == "retreat"))   # rewards after a fight show over the battle scene
	bg.color = INK
	var on_map = pg["kind"] == "map" and use_3d_map and C.RUN != null
	if pg["kind"] != "map" or C.modal_d != null: _overlay = ""   # a slide-over belongs to the open map
	# in a run, the fleet and battle pages sit over the star system, dimmed (R51 panels pass). The shipyard is opaque, so
	# the map behind it only cost frame time (issue 4269).
	var behind = (not on_map) and use_3d_map and C.RUN != null and C.RUN.get("map") != null and pg["kind"] in ["fleet", "battle"]
	map3d.visible = on_map or behind; bg.visible = not on_map
	if behind: bg.color = Color(INK, 0.86)
	if map3d.visible: map3d.backdrop = behind; map3d.sync()
	var body: Control = null
	_yard_tip_dock = null
	match pg["kind"]:
		"title": body = _title()
		"admiral": body = _desk()
		"aspect": body = _podium()
		"map": body = _map()
		"fleet": body = _fleet(pg["data"])
		"shipyard": body = _shipyard()
		"battle":   # the test battle's panel; a dialog over the battle (the rewards) shows over the scene alone, as in the game shell
			body = _battle_stub(pg["data"]) if (C.modal_d == null or C.modal_d["kind"] == "retreat") else Control.new()
		"legacy": body = _kit_page(_legacy(), 1440, [kbtn("Back", "title", "", "back")])
		"lineage": body = _lineage_page(pg["data"]["id"])
		"help": body = _kit_page(_help(), 1120, [kbtn("Back", "title", "", "back")], false)
		"end": body = _end(pg["data"])
		_: body = lbl("")
	page_box.add_child(body)
	_page_finish(str(pg["kind"]))
	if C.modal_d != null: _modal(C.modal_d)
	var in_dialog := C.modal_d != null
	T3.stage_focus(modal_box, null, in_dialog).on = in_dialog   # issue 4663: the map, the bay or the battle behind a dialog softens
	_teaching_screen()
	var in_modal := not modal_kind.is_empty()
	_restore_view.call_deferred(body, page_scroll, modal_scroll, _modal_scroll if in_modal else _page_scroll,
		modal_focus_key if in_modal else _page_focus_key, modal_focus_point if in_modal else _page_focus_point)

func _scroll_focus_point(sc: ScrollContainer, focus: Control) -> Vector2:
	return focus.get_global_rect().get_center() if sc.is_ancestor_of(focus) else Vector2.INF

func _restore_view(body: Control, page_scroll: int, modal_scroll: int, sc: ScrollContainer, key: String, point: Vector2) -> void:
	if page_scroll > 0 or modal_scroll > 0 or point.is_finite():
		await get_tree().process_frame
	if not is_instance_valid(body) or body.is_queued_for_deletion(): return
	if _page_scroll != null: _page_scroll.scroll_vertical = page_scroll
	if _modal_scroll != null: _modal_scroll.scroll_vertical = modal_scroll
	_focus_first(key, sc, point)
	# ScrollContainer follows focus during keyboard travel. A render restores the
	# old placement as well as focus, including when a bought choice is now disabled.
	# A long page also opens at its top: focus lands on its first button before the words above have wrapped (issue 4299).
	if (page_scroll > 0 or C.page.get("kind") in ["legacy", "lineage"]) and is_instance_valid(_page_scroll):
		_page_scroll.set_deferred("scroll_vertical", page_scroll)
	if modal_scroll > 0 and is_instance_valid(_modal_scroll): _modal_scroll.set_deferred("scroll_vertical", modal_scroll)
func _teaching_screen() -> void:
	var kind := str(C.page.get("kind", ""))
	var modal := str(C.modal_d.get("kind", "")) if C.modal_d != null else ""
	var sector := str(C.RUN.get("sector", 0)) if C.RUN != null else "0"
	var pos := str(C.RUN.get("pos", "")) if C.RUN != null else ""
	var ids: Array = []
	if modal == "victory": ids = ["c_reward"]
	elif modal == "":
		match kind:
			"map": ids = ["c_map", "c_clock"]
			"shipyard": ids = ["c_shipyard"]
			"end": ids = [] # First-loss teaching is on The record R, beside the receipt.
	# The map tip waits while a drawer is open. The shipyard tip docks at the top of the gantry column.
	if teaching == null: return   # a picture script can take the tip card away
	teaching.set_context(_overlay != "", _yard_tip_dock if modal == "" else null)
	if C.RUN != null and (C.jt(C.RUN.get("pos")) or float(C.z0(C.RUN.get("sector"))) > 1.0): teaching.map_learned()   # issue 4565 (M4)
	teaching.open_screen(kind + "|" + sector + "|" + pos + "|" + modal, ids)

func _focus_first(keep_key := "", sc: ScrollContainer = null, point := Vector2.INF) -> void:
	if ModalFocus.covered(self) or _overlay != "": return
	if _live_count(modal_box) > 0:
		var panel := ModalFocus.top_panel()
		if panel != null and modal_box.is_ancestor_of(panel):
			_restore_focus(panel, sc, keep_key, point)
		return
	if C.modal_d == null and C.page.get("kind") in ["fleet", "shipyard"]:
		if _restore_focus(page_box, sc, keep_key, point): return
		get_viewport().gui_release_focus()
		return
	# The chart takes the keys again when the dialog or drawer closes (issue 1559 item 6).
	if C.page.get("kind") == "map" and use_3d_map and map3d != null and map3d.visible:
		if _restore_focus(page_box, sc, keep_key, point): return
		map3d.grab_focus()
		return
	# issue 1261: the Run options drawer holds keyboard and controller focus while it is open (the control that was
	# focused before a re-render keeps it), and closing it gives focus back to Run options
	if C.page.get("kind") == "admiral":
		var dr = _live_child("RunOptionsDrawer")
		if dr != null and desk_opts_open:
			_trap_focus(page_box, dr)
			var keep = ModalFocus.find_focus_key(dr, keep_key)
			if keep == null and sc != null and point.is_finite(): keep = ModalFocus.nearest_button(sc, point)
			var fb = keep if keep != null else _first_button(dr)
			if fb != null: fb.grab_focus()
			return
		if _focus_opener:
			_focus_opener = false
			var ro = _live_child("RunOptionsButton")
			if ro != null: ro.grab_focus(); return
		# with nothing else keeping focus, or focus left on a tab that is no longer the pick, the picked faction's tab takes
		# it, so the focus ring never makes a second tab look picked (issue 3891). Focus that came from the mouse (or from
		# nothing) stays hidden through the redraw, so a pick never wears the keyboard ring over its ember edge; the first
		# key press shows it.
		var strip = _live_child("FactionTabs")
		if strip != null:
			var kept = ModalFocus.find_focus_key(page_box, keep_key)
			if kept == null or (kept.get_parent() == strip and not (kept.has_meta("t3_picked") and kept.get_meta("t3_picked"))):
				for t in strip.get_children():
					if t is Button and t.has_meta("t3_picked") and t.get_meta("t3_picked") and not t.disabled:
						t.grab_focus(_focus_hidden)
						return
			if kept == null or (kept is BaseButton and kept.disabled): kept = _first_button(page_box)
			if kept != null: kept.grab_focus(_focus_hidden)
			return
	# How to play: after a topic switch, and when nothing else keeps focus, the active topic's tab takes it, so only one tab
	# looks picked (issue 1454 run 1b)
	if C.page.get("kind") == "help":
		var tab = _live_child(_help_tab_name(_help_topic))
		if tab != null and (_help_focus_tab or ModalFocus.find_focus_key(page_box, keep_key) == null):
			_help_focus_tab = false
			tab.grab_focus()
			return
	if _restore_focus(page_box, sc, keep_key, point): return
	if C.page.get("kind") == "end":
		var exit = _end_primary(page_box)
		if exit != null:
			exit.grab_focus()
			var exit_scroll = exit.get_parent()
			while exit_scroll != null and not exit_scroll is ScrollContainer: exit_scroll = exit_scroll.get_parent()
			if exit_scroll is ScrollContainer: exit_scroll.set_deferred("scroll_vertical", 0)
			return
	var b = _first_button(page_box)
	if b != null: b.grab_focus()

func _restore_focus(host: Control, sc: ScrollContainer, key: String, point: Vector2) -> bool:
	var keep := ModalFocus.find_focus_key(host, key)
	if keep == null and is_instance_valid(sc) and point.is_finite():
		keep = ModalFocus.nearest_button(sc, point)
	if keep == null: return false
	keep.grab_focus()
	return true

# a node of the current page by name: the last render's nodes are still in page_box until the frame ends (queue_free)
func _live_child(nm: String) -> Control:
	for ch in page_box.get_children():
		if ch.is_queued_for_deletion(): continue
		var f = ch if str(ch.name) == nm else ch.find_child(nm, true, false)
		if f != null: return f
	return null
var _focus_opener := false  # set when the drawer closes: focus goes back to Run options
var _focus_hidden := true    # the focus before a redraw had its ring hidden (it came from the mouse, or there was none)
# every focusable control under root but outside keep stops taking focus, so Tab, the arrows and a controller stay in keep
# (the page is rebuilt when keep closes, which brings the focus modes back)
func _trap_focus(root_n: Node, keep: Node) -> void:
	for ch in root_n.get_children():
		if ch == keep: continue
		if ch is Control and ch.focus_mode != Control.FOCUS_NONE: ch.focus_mode = Control.FOCUS_NONE
		_trap_focus(ch, keep)
func _end_primary(n: Node) -> Button:
	if n.is_queued_for_deletion(): return null   # issue 1559 item 6
	if n is Button and (n.has_meta("end_primary") and n.get_meta("end_primary")): return n
	for ch in n.get_children():
		var found = _end_primary(ch)
		if found != null: return found
	return null
func _live_count(n: Node) -> int:
	var c := 0
	for ch in n.get_children():
		if not ch.is_queued_for_deletion(): c += 1
	return c
func _first_button(n: Node) -> Control:
	for ch in n.get_children():
		if ch.is_queued_for_deletion(): continue   # issue 1559 item 6: the last render's buttons are on their way out
		if (ch is Button or ch.get_script() == ChoiceScript) and not ch.disabled and ch.visible: return ch
		var r = _first_button(ch)
		if r != null: return r
	return null
# ---------------- the start pages on the orders kit (issue 1217 phase 5): Progression, Lineage, How to play ----------------
# The desk's frame: the ledger veil, one centred column that scrolls, and a fixed bar below it that never moves (Back on the
# left, the page's other quiet actions beside it). Card rows become kit grids (Kit.card_grid): one width, one height per
# row, actions pinned to the card's foot.
# scroll false (How to play, issue 1454 run 1b): the page does not scroll as a whole; inner fills the space above the bar and
# scrolls its own content column (it sets _page_scroll itself), so its header and topic rail stay put.
# head (Lineage, issue 4299): the page stands on a Tier 3 console over the kit's backdrop, and head stays above the scroll
# view, so a long page never cuts through its own title. finish is the page's one commit button, at the bar's right.
# The scroll bar runs down the content's own edge on every page.
func _kit_page(inner: Control, maxw: float, left_btns: Array, scroll := true, head: Control = null, finish: Control = null) -> Control:
	var vs = get_viewport().get_visible_rect().size
	var host = Control.new(); host.set_anchors_preset(Control.PRESET_FULL_RECT); host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host.theme = Kit.theme(k)
	if head != null: host.add_child(T3.console_backdrop(k))
	else:
		var veil = TextureRect.new(); veil.texture = GS.ledger_veil(); veil.set_anchors_preset(Control.PRESET_FULL_RECT)
		veil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; veil.stretch_mode = TextureRect.STRETCH_SCALE; veil.mouse_filter = Control.MOUSE_FILTER_IGNORE; host.add_child(veil)
	var cw = minf(vs.x - px(DESK_PAD) * 2, float(px(maxw)))
	var left = (vs.x - cw) * 0.5
	if scroll:
		var lane := float(px(SCROLL_LANE))
		var sc = ScrollContainer.new(); sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; sc.follow_focus = true
		_page_scroll = sc
		var frame: Control = sc
		var out := Vector2(0, lane)   # how far the frame stands past the content on the left and on the right
		if head != null:
			var console := PanelContainer.new(); console.name = "PageConsole"
			T3.frame(console, T3.IDENTITY, k)
			var edge := console.get_theme_stylebox("panel")
			out = Vector2(edge.get_margin(SIDE_LEFT), edge.get_margin(SIDE_RIGHT) + lane)
			var spare: float = left - px(16) - maxf(out.x, out.y)
			if spare < 0.0: cw += spare * 2.0; left -= spare   # a narrow window: the frame keeps 16 px of the room round it
			var stack := vbox(12); console.add_child(stack)
			head.custom_minimum_size.x = cw; head.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN; stack.add_child(head)
			stack.add_child(T3.tick_divider(k))
			sc.size_flags_vertical = Control.SIZE_EXPAND_FILL; stack.add_child(sc)
			frame = console
		frame.anchor_right = 1.0; frame.anchor_bottom = 1.0; frame.offset_top = px(28); frame.offset_bottom = -px(96)
		frame.offset_left = left - out.x; frame.offset_right = -(left - out.y)
		host.add_child(frame)
		inner.custom_minimum_size.x = cw; inner.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN; sc.add_child(inner)
		host.mouse_filter = Control.MOUSE_FILTER_STOP   # the wheel still turns the page from the margins beside it
		host.gui_input.connect(func(e: InputEvent):
			if e is InputEventMouseButton and e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
				sc.scroll_vertical += int(sc.size.y / 8.0) * (1 if e.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1))
	else:
		inner.anchor_right = 1.0; inner.anchor_bottom = 1.0
		inner.offset_left = left; inner.offset_right = -left; inner.offset_top = px(28); inner.offset_bottom = -px(96)
		host.add_child(inner)
	_regrid(inner, cw)
	var bar = Kit.action_bar(k, left_btns, finish)
	bar.anchor_top = 1.0; bar.anchor_bottom = 1.0; bar.anchor_right = 1.0
	bar.offset_left = left; bar.offset_right = -left; bar.offset_top = -px(80); bar.offset_bottom = -px(24)
	host.add_child(bar)
	return host
const SCROLL_LANE := 20.0   # the room a page's scroll bar takes beside its content
# Turns the page's card flows into kit grids. A flow of cards becomes a Kit.card_grid; a flow of columns (Lineage's trunk
# and branches) becomes equal columns whose cards take the column's width. width is the room the node has.
func _regrid(node: Node, width: float) -> void:
	for ch in node.get_children():
		if ch is HFlowContainer and ch.get_child_count() > 0:
			var kids = ch.get_children()
			var idx = ch.get_index(); var parent = ch.get_parent()
			if kids.all(func(x): return x is PanelContainer):
				for x in kids:
					ch.remove_child(x); _pin_foot(x)
				var g = Kit.card_grid(kids, width, k)
				parent.remove_child(ch); ch.queue_free(); parent.add_child(g); parent.move_child(g, idx)
				continue
			if kids.all(func(x): return x is VBoxContainer):
				var gp = float(px(16)); var n = kids.size()
				var cols = n if (width - gp * (n - 1)) / float(n) >= px(240) else maxi(1, int(floor((width + gp) / (px(300) + gp))))
				var g2 = GridContainer.new(); g2.columns = cols
				g2.add_theme_constant_override("h_separation", int(gp)); g2.add_theme_constant_override("v_separation", int(gp))
				var cw2 = floorf((width - gp * (cols - 1)) / float(cols))
				for x in kids:
					ch.remove_child(x); (x as Control).custom_minimum_size.x = cw2; g2.add_child(x)
					for c2 in x.get_children():
						if c2 is PanelContainer:
							(c2 as Control).custom_minimum_size.x = cw2; _pin_foot(c2)
						elif c2 is Label: (c2 as Label).custom_minimum_size.x = minf((c2 as Label).custom_minimum_size.x, cw2)
				parent.remove_child(ch); ch.queue_free(); parent.add_child(g2); parent.move_child(g2, idx)
				continue
		if ch is PanelContainer: _regrid(ch, width - px(36))
		elif ch is Container: _regrid(ch, width)
# A card's last action sits at its foot, so a row of cards lines its buttons up.
func _pin_foot(cardp: Node) -> void:
	if cardp.get_child_count() == 0: return
	var body = cardp.get_child(0)
	if not (body is VBoxContainer) or body.get_child_count() < 2: return
	var last = body.get_child(body.get_child_count() - 1)
	if last is Button or last is HBoxContainer:
		var gap = Control.new(); gap.size_flags_vertical = Control.SIZE_EXPAND_FILL; gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		body.add_child(gap); body.move_child(gap, body.get_child_count() - 2)
		body.size_flags_vertical = Control.SIZE_EXPAND_FILL
# The page's finishing action, fixed in the bottom right corner of the screen where it never moves (ui_style.md 7):
# Done on the fleet screen, Leave shipyard in the shipyard.
func _page_finish(kind: String) -> void:
	var b: Button = null
	match kind:
		"shipyard": b = fin("Leave shipyard" if not C._is_chorus() else "Leave Growth Cradle", "leaveYard")
	if b == null: return
	if kind == "shipyard":
		for ch in page_box.get_children():
			if ch is Shipyard and ch.has_method("dock_leave_button"):
				ch.dock_leave_button(b)
				return
	b.anchor_left = 1.0; b.anchor_top = 1.0; b.anchor_right = 1.0; b.anchor_bottom = 1.0
	b.grow_horizontal = Control.GROW_DIRECTION_BEGIN; b.grow_vertical = Control.GROW_DIRECTION_BEGIN
	b.offset_right = -px(24); b.offset_bottom = -px(24); b.offset_left = b.offset_right - b.custom_minimum_size.x; b.offset_top = b.offset_bottom - b.custom_minimum_size.y
	page_box.add_child(b)

# ---------------- title ----------------
func _title() -> Control:
	var cc = CenterContainer.new(); cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	var v = vbox(10); v.custom_minimum_size.x = px(640); v.alignment = BoxContainer.ALIGNMENT_CENTER
	var title_txt = "EMBERS OF THE HOLLOW SUN"   # the game's name from G2's brand.gd (one place for the title, R59)
	if ResourceLoader.exists("res://ui/battle/brand.gd"): title_txt = str(load("res://ui/battle/brand.gd").TITLE).to_upper()
	var h = lbl(title_txt, 96 if title_txt.length() <= 12 else 58, BONE, font_goth, false); h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; v.add_child(h)
	var s = lbl("Four thousand years after a dead star left six ancient cores adrift, six fleets race to the Hollow Sun. Every ship and captain you lose stays lost.", 20, BONE2)
	s.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; v.add_child(s)
	var menu = vbox(10); menu.custom_minimum_size.x = px(260)
	var saved = C.SAVED_RUN != null
	add(menu, abtn("Continue run", "continueRun", "", true))
	add(menu, abtn("New run", "newRunScreen", "", not saved))
	add(menu, abtn("Progression" + (" ●" if float(C.z0(C.META.get("renown"))) >= 15 else ""), "legacy"))
	add(menu, abtn("How to play", "help"))
	for e in extra_title_buttons:
		var b = Button.new(); b.text = e[0]; b.pressed.connect(e[1]); menu.add_child(b)
	for b in menu.get_children():
		if b is Button: b.add_theme_font_size_override("font_size", px(18)); b.custom_minimum_size.y = px(46)
	var mc = CenterContainer.new(); mc.add_child(menu); v.add_child(mc)
	if C.has_method("playtestAll"):   # R1 (Ryan, Nov 1): the playtest switch, one plain line and a toggle (not a campaign act, so parity is untouched)
		var on = C.playtestAll()
		var pl = lbl("Playtest: every admiral, hull and variant unlocked. " + ("On." if on else "Off: unlock them with renown."), 18, BONE if on else BONE2)
		pl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; v.add_child(pl)
		var pb = Button.new(); pb.text = "Switch Playtest Unlocks " + ("Off" if on else "On"); pb.focus_mode = Control.FOCUS_ALL
		pb.add_theme_font_size_override("font_size", px(17))
		pb.pressed.connect(func(): C.set_playtest_all(not C.playtestAll()); C.titleScreen())
		var pc = CenterContainer.new(); pc.add_child(pb); v.add_child(pc)
	var st = C.META["stats"]; var best = float(C.z0(st.get("best"))); var wins = int(C.z0(st.get("wins")))
	if best > 0:
		var t = "Best: sector " + C.roman(min(3, best)) + ((" · " + str(wins) + " full victor" + ("ies" if wins > 1 else "y")) if wins > 0 else "")
		var r = lbl(t, 17, BONE2); r.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; v.add_child(r)
	cc.add_child(v); return cc

# ---------------- admiral and run options ----------------
# ---------------- the Admiral Desk (AD-4, issue 3891; Ryan's pick Dec 13 2026): faction and admiral on one screen ----------------
# Built on the Tier 3 kit (godot/ui/theme/t3_kit.gd; R578, R585: one UI style on every screen). AD-4 joins three mocks:
# the AD-1 top (FACTION, six chamfered order-well tabs straight over the backdrop with no tray, the picked one lit with
# the kit's ember rim, and its music plays; the faction's name and blurb unboxed on the left, its battle rule on the
# right; an engraved hex-tick divider), the AD-2 admirals (a 2x2 grid of portrait tiles, Lineage under each, the picked
# tile lit; beside it the dossier, an identity frame with the big 1:1 portrait, doctrine, passive, Mastery and the bench share)
# and the AD-3 wells (COMMAND in its own recess under an ember heading; STARTING FLEET in one recess of real ship
# silhouettes over a hex floor between calibration ticks). The quote line, then the fixed bar: Back, Run options (a
# drawer from the right) and the one ember action, Launch. Hover a tile to read its bonus and Command without changing
# the pick. The dossier locks in with the kit's enter (instant under Reduce Motion) once per new pick.
const T3 = preload("res://ui/theme/t3_kit.gd")
const DESK_PAD := 56.0
const DESK_GAP := 16.0
const DESK_W := 1730.0              # the AD-4 mock's content width at 1080 (95 px margins)
const DESK_TILES := 0.456           # the admiral tiles' share of the content width; the dossier takes the rest
var desk_opts_open := false         # the Run options drawer stays open across re-renders until closed
var _desk_cards: Array = []         # the admiral cards of the last render (front_end_test checks their bottoms)
var _preview_fac := ""
var _desk_compact := false
var _desk_entered := ""             # the faction:admiral the dossier last locked in for
func kbtn(text: String, act: String, arg = "", role: String = "quiet", size: float = 18) -> Button:   # a kit button for an allowed action
	var found = _find(_acts, act, arg)
	if found.is_empty(): return null
	var said := T3.title_case(text)
	var b = Kit.link(said, k, Callable(), size) if role == "link" else Kit.button(said, k, role, Callable(), size)
	b.disabled = found[2] == 0
	var aa = found[1]
	press_tag(b, act, aa)
	b.pressed.connect(func(): _campaign_action(act, aa))
	Kit.wire_sound(b, cue_role(act, "primary" if role == "cta" else role))
	T3.wire_refuse(b)
	return b
func _music():
	var m = get_node_or_null("/root/Main")
	return m.music if m != null and "music" in m and m.music != null else null
# A command button for the desk's bar (Back, Run options): the kit's ST-3 button with its held press (R585).
func _desk_button(text: String, cb: Callable, cue: String) -> Button:
	var b := Button.new()
	b.text = text
	Kit.show_title_case(b)
	T3.button(b, k)
	b.custom_minimum_size = Vector2(px(168), px(52))
	b.pressed.connect(cb)
	Kit.wire_sound(b, cue)
	return b
# The desk's one go action: the kit's filled ember button (the AD-4 mock's LAUNCH). It is the page's finishing action,
# so Enter presses it like any other screen's.
func _desk_launch() -> Button:
	var found = _find(_acts, "startRun", "")
	if found.is_empty(): return null
	var b := Button.new()
	b.name = "LaunchButton"
	b.text = ("Launch the " + C.runWord(C.picked_faction)).to_upper()
	T3.go(b, k, 20)
	b.disabled = found[2] == 0
	b.set_meta("finish", true)
	var tw := b.get_theme_font("font").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x
	b.custom_minimum_size = Vector2(maxf(px(278), ceilf(tw) + px(64)), px(52))
	var aa = found[1]
	press_tag(b, "startRun", aa)
	b.pressed.connect(func(): _campaign_action("startRun", aa))
	Kit.wire_sound(b, cue_role("startRun", "primary"))
	return b
func _desk() -> Control:
	var vs = get_viewport().get_visible_rect().size
	var fac = str(C.picked_faction)
	if _preview_fac != fac:
		_preview_fac = fac
		var mu = _music()
		if mu != null and mu.has_method("play_faction_preview"): mu.play_faction_preview(fac)
	var host = Control.new(); host.set_anchors_preset(Control.PRESET_FULL_RECT); host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host.theme = Kit.theme(k)
	var veil = TextureRect.new(); veil.texture = GS.ledger_veil(); veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	veil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; veil.stretch_mode = TextureRect.STRETCH_SCALE; veil.mouse_filter = Control.MOUSE_FILTER_IGNORE; host.add_child(veil)
	_desk_compact = vs.y / k < 1000.0
	var cmp := _desk_compact
	var cw = minf(vs.x - px(DESK_PAD) * 2, float(px(DESK_W)))
	var left = (vs.x - cw) * 0.5
	# the scrolling part (only scrolls when a window's shape leaves no room); the action bar below it never moves. Compact
	# (130% at 1080) keeps a 30 design px top margin so FACTION clears the window edge (Neon, PR 3909) and tightens gaps
	# inside the dossier instead, so the longest admiral (Reyes: 4-line rule and Command) still fits with no scroll.
	var sc = ScrollContainer.new(); sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.anchor_right = 1.0; sc.anchor_bottom = 1.0; sc.offset_top = px(30 if cmp else 50); sc.offset_bottom = -px(98)
	host.add_child(sc)
	var row = HBoxContainer.new(); row.size_flags_horizontal = Control.SIZE_EXPAND_FILL; sc.add_child(row)
	var lm = Control.new(); lm.custom_minimum_size.x = left; row.add_child(lm)
	var v = VBoxContainer.new(); v.custom_minimum_size.x = cw; v.add_theme_constant_override("separation", px(5 if cmp else 22)); row.add_child(v)
	# FACTION: six chamfered order-well tabs straight over the backdrop (AD-1: no tray behind them)
	v.add_child(Kit.label("FACTION", 17, k, BONE3, Kit.medium_font(), false))
	var tab_gap := 10 if cmp else 16
	var strip = HBoxContainer.new(); strip.name = "FactionTabs"; strip.add_theme_constant_override("separation", px(tab_gap)); v.add_child(strip)
	var tab_w = (cw - px(tab_gap) * 5) / 6.0
	var crests: bool = C.RUN_FACTIONS.all(func(f): return _tab_crest_fits(str(f), tab_w))   # all six keep a crest, or none do
	# Compact tabs grow only where a name needs two lines (a small 4:3 or 5:4 window), and only by what two lines take.
	var tab_h := 58 if not cmp else (44 if crests or C.RUN_FACTIONS.all(func(f): return _words_w(str(C.FACTIONS[f]["n"]), 19) + px(24) <= tab_w) else 52)
	for f in C.RUN_FACTIONS:
		var b = _crest_tab(str(f), tab_w, tab_h, crests)
		if b != null: strip.add_child(b)
	v.add_child(T3.tick_divider(k, T3.UTILITY))
	# Issue 4030 R2 (Ryan: "things aren't aligned"): the faction row stands on the admiral row's two columns. Who they
	# are sits over the admiral tiles; the battle rule (its glyph in a recess, then its name and words) spans the dossier
	# exactly, left edge to right edge, so nothing floats or indents between the two rows.
	var col_gap := 22 if cmp else 34
	var tiles_w := floorf(cw * DESK_TILES)
	var fr = HBoxContainer.new(); fr.name = "FactionRow"; fr.add_theme_constant_override("separation", px(col_gap)); v.add_child(fr)
	var who = VBoxContainer.new(); who.name = "FactionWho"; who.add_theme_constant_override("separation", px(4 if cmp else 8)); who.custom_minimum_size.x = tiles_w; fr.add_child(who)
	var fname := Kit.heading(str(C.FACTIONS[fac]["n"]), 32 if cmp else 46, k); fname.name = "FactionName"; who.add_child(fname)
	# R177 Say less: the line that says how the fleet fights stays; the history behind it is one hover away
	var blurb := _blurb_split(str(C.FACTIONS[fac].get("blurb", "")))
	var bl = Kit.label(blurb[0], 18, k, GS.TEXT2); bl.name = "FactionBlurb"; bl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; who.add_child(bl)
	if blurb[1] != "": bl.tooltip_text = blurb[1]; bl.mouse_filter = Control.MOUSE_FILTER_PASS
	var rule_row = HBoxContainer.new(); rule_row.name = "BattleRule"; rule_row.add_theme_constant_override("separation", px(18 if cmp else 24)); rule_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL; fr.add_child(rule_row)
	rule_row.add_child(_desk_diagram(fac))   # Wave 2E (issue 4019): the rule in one beat, its glyph
	var rules = VBoxContainer.new(); rules.add_theme_constant_override("separation", px(4 if cmp else 6)); rules.size_flags_horizontal = Control.SIZE_EXPAND_FILL; rule_row.add_child(rules)
	var FR = C.TB.FAC_RULES.get(fac, {})
	rules.add_child(Kit.label(("Battle rule: " + str(FR.get("n", ""))).to_upper(), 18, k, BONE3, Kit.medium_font(), false))
	var rl = Kit.label(desk_words(str(FR.get("d", ""))), 18, k, GS.TEXT2); rl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; rules.add_child(rl)
	v.add_child(T3.tick_divider(k, T3.IDENTITY))
	# ADMIRAL: the four portrait tiles (AD-2) and the dossier beside them, on the faction row's columns
	var selection := hbox(col_gap)
	selection.name = "AdmiralRow"
	v.add_child(selection)
	var col := vbox(8 if cmp else 18); col.custom_minimum_size.x = tiles_w; col.size_flags_vertical = Control.SIZE_SHRINK_BEGIN; selection.add_child(col)
	col.add_child(Kit.section("Admiral", k))
	var grid := GridContainer.new()
	grid.name = "AdmiralTiles"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", px(20))
	grid.add_theme_constant_override("v_separation", px(10 if cmp else 24))
	col.add_child(grid)
	var card_w := floorf((tiles_w - px(20)) / 2.0)
	_desk_cards = []
	for id in C.page["data"]["mine"]:
		var cd := _admiral_card(id, card_w)
		grid.add_child(cd)
		_desk_cards.append(cd)
	if C.ADMIRALS.has(C.picked_admiral):
		var dossier := _admiral_dossier(C.picked_admiral, cw - tiles_w - px(col_gap))
		selection.add_child(dossier)
		_desk_enter(dossier)
	_story_line(v)
	# the fixed bar under an engraved groove: Back, Run options, Launch
	var groove = T3.tick_divider(k, T3.UTILITY)
	groove.anchor_top = 1.0; groove.anchor_bottom = 1.0; groove.anchor_right = 1.0
	groove.offset_left = left; groove.offset_right = -left; groove.offset_top = -px(94); groove.offset_bottom = -px(91)
	host.add_child(groove)
	var back: Button = null
	var found_back = _find(_acts, "title", "")
	if not found_back.is_empty():
		var aa = found_back[1]
		back = _desk_button("Back", func(): _campaign_action("title", aa), cue_role("title", "back"))
		back.disabled = found_back[2] == 0
		press_tag(back, "title", aa)
	var ro = _desk_button("Run options" + _run_opts_summary(), func(): desk_opts_open = true; _dirty = true, "quiet")
	ro.name = "RunOptionsButton"
	ro.custom_minimum_size.x = maxf(ro.custom_minimum_size.x, ro.get_minimum_size().x)
	var go = _desk_launch()
	var bar = Kit.action_bar(k, [back, ro], go)
	bar.anchor_top = 1.0; bar.anchor_bottom = 1.0; bar.anchor_right = 1.0
	bar.offset_left = left; bar.offset_right = -left; bar.offset_top = -px(78); bar.offset_bottom = -px(24)
	host.add_child(bar)
	if desk_opts_open: _desk_drawer(host)
	return host
# The dossier locks in (the kit's detent drop and ember scan; instant under Reduce Motion) once per new faction or admiral,
# after its container has placed it. A redraw for anything else (the drawer, a hover) never replays it.
func _desk_enter(node: Control) -> void:
	var key := str(C.picked_faction) + ":" + str(C.picked_admiral)
	if key == _desk_entered: return
	_desk_entered = key
	if not is_inside_tree(): return
	# The dossier may be rebuilt before the animation starts.
	var target := weakref(node)
	get_tree().process_frame.connect(func():
		var live := target.get_ref() as Control
		if live != null and live.is_inside_tree(): T3.enter(live, k), CONNECT_ONE_SHOT)
func _words_w(words: String, size: float) -> float:
	return ceilf(Kit.medium_font().get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, px(size)).x)
# A tab keeps its crest only where the name still fits beside it on one line, words whole.
func _tab_crest_fits(f: String, w: float) -> bool:
	if w / k < 170.0: return false
	var nm_w := Kit.medium_font().get_string_size(str(C.FACTIONS[f]["n"]), HORIZONTAL_ALIGNMENT_LEFT, -1, px(19)).x
	return nm_w + px(32 + 10 + 24) <= w
func _crest_tab(f: String, w: float, tab_h: int, crest_on := true) -> Button:
	var found = _find(_acts, "pickFaction", f)
	if found.is_empty(): return null
	var picked = C.picked_faction == f
	var b = Button.new(); b.disabled = found[2] == 0
	T3.wire_pick(b, picked, k)
	b.custom_minimum_size = Vector2(w, px(tab_h))
	b.tooltip_text = str(C.FACTIONS[f]["n"])
	var h = HBoxContainer.new(); h.set_anchors_preset(Control.PRESET_FULL_RECT); h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_theme_constant_override("separation", px(10)); h.alignment = BoxContainer.ALIGNMENT_CENTER
	# narrow tabs drop their crests (all six together) so every name keeps its words whole on one line
	var cr: TextureRect = null
	if crest_on:
		cr = TextureRect.new()
		cr.texture = load("res://portraits/portraits.gd").faction_crest(f) if ResourceLoader.exists("res://portraits/portraits.gd") else null
		cr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; cr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		cr.custom_minimum_size = Vector2(px(32), px(32)); cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cr.modulate = Color(1, 1, 1, 1.0 if picked else 0.85)
		cr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS   # 512 px logo at 32 px: mipmaps keep the fine lines clean (issue 3939)
		h.add_child(cr)
	var name_w = w - (px(32) + px(10) if crest_on else 0) - px(24)
	var nl = Kit.label(str(C.FACTIONS[f]["n"]), 19, k, GS.TEXT if picked else GS.TEXT2, Kit.medium_font(), true, name_w / k)
	Kit.fit_words(nl, name_w, k)
	nl.size_flags_horizontal = Control.SIZE_SHRINK_CENTER; nl.size_flags_vertical = Control.SIZE_SHRINK_CENTER; h.add_child(nl)
	b.add_child(h)
	b.draw.connect(func():
		var active := GS.button_highlighted(b) or b.has_focus()
		nl.add_theme_color_override("font_color", GS.TEXT3 if b.disabled else (GS.TEXT if active or picked else GS.TEXT2))
		if cr != null: cr.modulate.a = 0.4 if b.disabled else (1.0 if active or picked else 0.85))
	press_tag(b, "pickFaction", f)
	b.pressed.connect(func(): _campaign_action("pickFaction", f))
	Kit.wire_sound(b, "tab")
	return b
func _admiral_portrait(id, side: float) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = _face(id)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.custom_minimum_size = Vector2.ONE * px(side)
	tr.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr

# A portrait in a quiet steel bezel on the kit's corner (the painted 1:1 file, uncropped, inset pad px).
func _portrait_bezel(id, side: float, pad: float) -> PanelContainer:
	var p := PanelContainer.new()
	var box := T3.frame_box(T3.UTILITY, k).duplicate() as StyleBoxTexture
	for s in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]: box.set_content_margin(s, px(pad))
	p.add_theme_stylebox_override("panel", box)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.add_child(_admiral_portrait(id, side))
	return p

func _admiral_card(id, w: float) -> Control:
	var a: Dictionary = C.ADMIRALS[id]
	var owned: bool = C.admiralOwned(id)
	var picked: bool = C.picked_admiral == id
	var card := vbox(4 if _desk_compact else 6)
	card.custom_minimum_size.x = w
	var found = _find(_acts, "pickAdmiral", id)
	var select := Button.new()
	select.disabled = found.is_empty() or found[2] == 0
	T3.wire_pick(select, picked, k)
	select.name = "AdmiralPortrait"
	select.size_flags_vertical = Control.SIZE_EXPAND_FILL
	select.tooltip_text = str(a["d"])
	if C.jt(a.get("cmd")): select.tooltip_text += "\n" + str(a.cmd.n) + ". " + _cmd_text(a.cmd, C.picked_faction)
	# Wave 2E (issue 4019): an unpicked or locked tile's hover says how it differs from the pick (read-only, RULEBOOK 9.9)
	var diff := _admiral_diff(id)
	if diff != "": select.tooltip_text += "\n\n" + diff
	select.set_meta("hover_diff", diff)
	if not found.is_empty():
		var aa = found[1]
		press_tag(select, "pickAdmiral", aa)
		select.pressed.connect(func(): _campaign_action("pickAdmiral", aa))
		Kit.wire_sound(select, cue_role("pickAdmiral", "tab"))
	card.add_child(select)
	var narrow_card := w / k < 235.0
	var row := hbox(8 if narrow_card else 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	select.add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = px(8 if narrow_card else 12)
	row.offset_right = -px(8 if narrow_card else 12)
	var side := 52 if narrow_card else (72 if _desk_compact else 92)
	row.add_child(_portrait_bezel(id, side, 2 if narrow_card else 3))
	var info := vbox(2)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(info)
	var name_line := Kit.label(_admiral_title(id), 17 if narrow_card else 20, k, GS.TEXT if picked else GS.TEXT, GS.medium(), false)
	var doctrine := Kit.label(str(a.doc), 17 if narrow_card else 18, k, GS.TEXT2, GS.medium(), false)
	for line: Label in [name_line, doctrine]:
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_child(line)
	var fit := func():
		var pad_y := px(16) if narrow_card else px(24)
		select.custom_minimum_size.y = maxf(px(side + 6 + (16 if narrow_card else (22 if _desk_compact else 34))), info.get_combined_minimum_size().y + pad_y)
	info.minimum_size_changed.connect(fit)
	fit.call()
	var links := hbox(6)
	card.add_child(links)
	# Issue 4054 B5: Lineage is a Kit link, so it underlines on hover and focus (no chevron: the tile's foot keeps its width)
	if C.LINEAGE_TREES.has(id) and not _desk_fresh(): add(links, kbtn("Lineage", "lineage", id, "link", 17))
	if not owned:
		var unlock: String = "Unlock: " + C.numstr(a.cost) + " renown"
		var buy := kbtn(unlock, "buyAdmiral", id, "link", 17)
		links.add_child(buy if buy != null else lbl(unlock, 17, BONE3, null, false))
	if links.get_child_count() == 0: links.custom_minimum_size.y = px(26)   # every tile keeps the same foot so rows line up
	return card

func _admiral_dossier(id, w: float) -> Control:
	var a: Dictionary = C.ADMIRALS[id]
	var cmp := _desk_compact
	var panel := PanelContainer.new()
	panel.name = "AdmiralDossier"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	T3.frame(panel, T3.IDENTITY, k)
	panel.add_child(_crest_watermark(str(a.get("fac", C.picked_faction)), 160 if cmp else 220))
	var body := vbox(4 if cmp else 22)
	panel.add_child(body)
	var top := hbox(18 if cmp else 26)
	body.add_child(top)
	var side := 160 if cmp else 220
	var bezel := _portrait_bezel(id, side, 4)
	bezel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	bezel.get_child(0).name = "SelectedAdmiral"
	top.add_child(bezel)
	var info := vbox(3 if cmp else 8)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(info)
	info.add_child(Kit.label(_admiral_title(id).to_upper(), 26 if cmp else 32, k, GS.TEXT, Kit.head_font()))
	info.add_child(Kit.label(str(a.doc).to_upper(), 18 if cmp else 20, k, T3.colour(&"act"), Kit.medium_font()))
	info.add_child(Kit.label(desk_words(str(a.d)), 18, k, GS.TEXT))
	if C.jt(a.get("cmd")):   # AD-3: Command in its own recess under an ember heading
		var ct := _cmd_text(a.cmd, C.picked_faction)
		var well := PanelContainer.new()
		well.name = "CommandWell"
		T3.recess(well, k)
		well.mouse_filter = Control.MOUSE_FILTER_PASS
		well.tooltip_text = "Gets stronger each round you hold it."
		var wv := vbox(0 if cmp else 2)
		well.add_child(wv)
		wv.add_child(Kit.label(("Command: " + str(a.cmd.n)).to_upper(), 18, k, T3.colour(&"act"), Kit.medium_font(), false))
		if ct != "": wv.add_child(Kit.label(ct, 18, k, GS.TEXT))
		info.add_child(well)
	if not _desk_fresh():   # issue 4030 R2: a first run with no progress yet shows no mastery, bench or lineage words
		info.add_child(T3.tick_divider(k, T3.UTILITY if cmp else T3.IDENTITY))
		var fb := T3.frame_box(T3.IDENTITY, k)
		info.add_child(_desk_mastery(id, w - fb.get_margin(SIDE_LEFT) - fb.get_margin(SIDE_RIGHT) - px(side + 8) - px(18 if cmp else 26)))
	body.add_child(_fleet_well(a, w - px(44)))
	return panel

# Issue 4030 R2: a fresh profile (no run played, no admiral with mastery XP) has nothing to read in Mastery 0/8, the
# benched XP share or Lineage yet, so the desk leaves them out until the first run ends or any XP lands.
func _desk_fresh() -> bool:
	if int(C.z0(C.META["stats"].get("runs"))) > 0: return false
	for aid in C.ADMIRALS:
		if C.masteryXP(aid) > 0.0: return false
	return true

# Mastery as AD-4 draws it: MASTERY l/n with the next unlock on the right, one recessed steel-rimmed cell per level on
# the kit's level gauge (the next one filling, in VERD), and the bench line under it.
func _desk_mastery(id, info_w := INF) -> Control:
	var m := _mastery_state(id)
	var v := vbox(3 if _desk_compact else 6)
	v.name = "Mastery"
	var head := hbox(16)
	head.name = "MasteryHead"
	head.add_child(Kit.label(str(m.label).to_upper(), 18, k, GS.TEXT, Kit.medium_font(), false))
	v.add_child(head)
	var cells: int = maxi(1, int(m.cells))
	var done: int = int(m.done)
	var fill := clampf((float(done) + (float(m.f) if done < cells else 0.0)) / float(cells), 0.0, 1.0)
	var b := T3.level_gauge(k, cells, fill, 12.0 if _desk_compact else 14.0)   # progress, not an action: VERD
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Wave 2E (issue 4019): the next threshold up front. A forecast pin marks where the next level lands on the gauge,
	# and a readout in the DB1 glyph grammar (the kit's chevron, then the XP still to go; the O mark once mastered) sits
	# on the bench line's row, so the dossier keeps its height. In a window too narrow for both on one line (1280x1024 at
	# Large and Larger) the readout takes the head's right side and the next-unlock line moves to the hover (R177), so
	# these rows are never taller or wider than AD-4's. The perk itself, its effect and the exact figures are the hover.
	var nx := _mastery_next(id)
	if nx.next != null and done < cells:
		var notch := Control.new()
		notch.name = "MasteryNotch"
		notch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		notch.set_anchors_preset(Control.PRESET_FULL_RECT)
		# Issue 4054 B7: the next level is an outlined cell (an ivory rim on the cell it lands in), not an I-beam pin
		notch.draw.connect(func(): T3.draw_cell_rim(notch, Rect2(Vector2.ZERO, notch.size), T3.colour(&"text"), k))
		b.get_child(done).add_child(notch)
	var bench_text := _bench_line(id)
	# Issue 4054 B7: a lineage admiral at level 8 with no evolution picked has something to do, not "Mastered"; the
	# dossier's Lineage link sits under the tile.
	var long_words := ("%s XP to %s" % [C.numstr(nx.remaining), nx.step]) if nx.next != null else ("Evolution available" if _evolution_open(id) else "Mastered")
	var fs := px(18)
	var glyph_w := px(T3.MARK_SIZE) + px(4)
	var ro_font: Font = GS.num() if nx.next != null else Kit.medium_font()   # issue 4054 B1: mono for figures, words in the body face
	var inline := Kit.body_font().get_string_size(bench_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + px(14) + glyph_w \
		+ ro_font.get_string_size(long_words, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= info_w
	var words: String = long_words if inline or nx.next == null else C.numstr(nx.remaining) + " XP to go"
	var ro := hbox(4)
	ro.name = "MasteryReadout"
	ro.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ro.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ro.add_child(T3.glyph(k, &"chevron" if nx.next != null else &"full"))
	var rl := Kit.label(words, 18, k, GS.TEXT2, ro_font, false)
	rl.name = "MasteryToGo"
	ro.add_child(rl)
	ro.set_meta("xp", nx.xp); ro.set_meta("next", nx.next); ro.set_meta("remaining", nx.remaining)
	if inline:
		var r := Kit.label(str(m.right), 18, k, GS.TEXT2, Kit.medium_font())
		r.name = "MasteryNext"
		r.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(r)
	else:
		head.add_child(spacer())
		head.add_child(ro)
	v.add_child(b)
	var bench := hbox(14)
	bench.name = "BenchRow"
	bench.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bl := Kit.label(bench_text, 18, k, BONE3)
	bl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bench.add_child(bl)
	if inline: bench.add_child(ro)
	v.add_child(bench)
	v.mouse_filter = Control.MOUSE_FILTER_PASS
	v.tooltip_text = nx.tip if inline else str(m.label) + ": " + str(m.right) + "\n" + nx.tip
	v.set_meta("readout_inline", inline)
	return v

# The next mastery threshold of an admiral, read-only: its XP now, the next threshold (null once mastered), what is
# left, the step's short name ("Level 2", "Capstone 2"), the perk and its effect, and the hover's words.
func _evolution_open(id) -> bool:
	return C.LINEAGE_TREES.has(id) and C.lineageBuild(id)["capstone"] == null and C.masteryLevel(id) >= C.CAPSTONE_LEVEL


# Issue 4054 B7: a signed figure that ends a sentence ("Squadron hull +25%.") holds on to the word before it with a
# no-break space, so it never wraps onto a line of its own (from arm C). Plain words keep their spaces, so the rule
# still reads word for word as the tables say it (truth_pass_test).
static func desk_words(s: String) -> String:
	var t := s.strip_edges()
	var rx := RegEx.new()
	rx.compile(" (?=[+\\-\u2212]\\d+(?:\\.\\d+)?%?\\.(?:\\s|$))")
	return rx.sub(t, "\u00a0", true)


func _mastery_next(id) -> Dictionary:
	var x := float(C.masteryXP(id))
	var l: int = C.masteryLevel(id)
	var thresholds: Array = C.masteryThresholds(id)
	var tree: bool = C.LINEAGE_TREES.has(id)
	var has_cap: bool = tree and C.lineageBuild(id)["capstone"] != null
	# Issue 4049 Package 2A: one bar of 11 levels; the three past level 8 (capstone mastery) need a chosen capstone
	var nxt = thresholds[l + 1] if l + 1 < thresholds.size() and (l < C.CAPSTONE_LEVEL or has_cap) else null
	var perk = C.masteryPerk(l + 1) if nxt != null else null
	var step := "Level %d" % (l + 1)
	var out := {"xp": x, "next": nxt, "remaining": maxf(0.0, float(nxt) - x) if nxt != null else 0.0, "step": step,
		"perk": str(perk.get("n", "")) if perk is Dictionary else "", "effect": str(perk.get("d", "")) if perk is Dictionary else ""}
	if nxt == null:
		out.tip = "Fully mastered at " + C.numstr(x) + " XP." + (" Level 8 reached: choose a Command evolution in Admiral mastery." if tree and not has_cap else "")
	else:
		out.tip = "Next, at " + step + ": " + out.perk + "." + ((" " + out.effect) if out.effect != "" else "") + "\n" + C.numstr(out.remaining) + " XP to go (" + C.numstr(x) + " of " + C.numstr(nxt) + " XP)."
	return out

# Wave 2E (issue 4019): what an unpicked or locked admiral changes against the pick, for its tile's hover. Words only,
# read from the tables: it never picks, buys or saves anything (RULEBOOK 9.9).
func _admiral_diff(id) -> String:
	var a: Dictionary = C.ADMIRALS[id]
	var out := PackedStringArray()
	if str(id) != str(C.picked_admiral) and C.ADMIRALS.has(C.picked_admiral):
		var p: Dictionary = C.ADMIRALS[C.picked_admiral]
		out.append("Against " + _admiral_title(C.picked_admiral) + ":")
		out.append("Doctrine: " + str(a.doc) + " instead of " + str(p.doc) + ".")
		if C.jt(a.get("cmd")) and C.jt(p.get("cmd")): out.append("Command: " + str(a.cmd.n) + " instead of " + str(p.cmd.n) + ".")
		var na: int = (a["start"] as Array).size(); var np: int = (p["start"] as Array).size()
		var nouns: String = ("bio-ship" if str(C.picked_faction) == "chorus" else "ship") + ("s" if na != 1 else "")
		if na == np: out.append("Starting fleet: %d %s (same size)." % [na, nouns])
		else: out.append("Starting fleet: %d %s instead of %d." % [na, nouns, np])
	if not C.admiralOwned(id):
		out.append("Locked. Unlock for " + C.numstr(a.cost) + " renown (you have " + C.numstr(C.META.get("renown", 0)) + ").")
	return "\n".join(out)

# The faction's own authored crest, faint behind the dossier's words (UI art, never a battle effect). It takes no room
# and no mouse; its alpha keeps every word on the dossier over 4.5 to 1 (desk_wave2_check measures it).
const DESK_CREST_ALPHA := 0.07
func _crest_watermark(fac: String, side: float) -> Control:
	var host := Control.new()
	host.name = "CrestWatermarkHost"
	host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var wm := TextureRect.new()
	wm.name = "CrestWatermark"
	wm.texture = load("res://portraits/portraits.gd").faction_crest(fac) if ResourceLoader.exists("res://portraits/portraits.gd") else null
	wm.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; wm.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	wm.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	wm.modulate = Color(1, 1, 1, DESK_CREST_ALPHA)
	wm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wm.anchor_left = 1.0; wm.anchor_right = 1.0
	wm.offset_left = -px(side); wm.offset_right = 0; wm.offset_top = 0; wm.offset_bottom = px(side)
	host.add_child(wm)
	return host

# R177 Say less on the faction's blurb: [the last sentence (how the fleet fights), the sentences before it (its history)].
func _blurb_split(text: String) -> Array:
	var t := text.strip_edges()
	var cut := t.rfind(". ")
	if cut < 0: return [t, ""]
	return [t.substr(cut + 2), t.substr(0, cut + 1)]

# Wave 2E (issue 4019): the faction's one-beat move in a recess (desk_diagram.gd), constant size, hover explains it.
const DeskDiagram = preload("res://ui/campaign/desk_diagram.gd")
func _desk_diagram(fac: String) -> Control:
	var well := PanelContainer.new()
	well.name = "FactionDiagram"
	T3.recess(well, k)
	well.mouse_filter = Control.MOUSE_FILTER_IGNORE
	well.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var d := DeskDiagram.new()
	well.add_child(d)
	d.setup(fac, k, _desk_compact, Kit.faction_accent(fac), _reduce_motion())
	return well

# AD-3: the starting fleet in one recess, the real silhouettes (the KEEL strip's art) over a hex floor between
# calibration ticks. The names are on the hover.
func _fleet_well(a: Dictionary, w: float) -> Control:
	var cmp := _desk_compact
	var well := PanelContainer.new()
	well.name = "StartingFleet"
	T3.recess(well, k)
	# Artoo on PR 4021: the well shows the fleet the run will start with (the Alternate plan when it is picked) and the
	# flagship newRun will name from that same roster, so the live podium never shows a ship the run will not have.
	var roster := _desk_roster(a)
	var flag_hid := _desk_flag_hid(roster.fleet, roster.mod)
	var names := []
	var tex := []
	for hid in roster.fleet:
		var H = C.HULLS[hid]; names.append(str(H["n"]))
		tex.append(Kit.silhouette(load("res://render/hull_table.gd").code_for(str(H.get("fac", C.picked_faction)), str(H.get("cls", "")))))
	var chorus: bool = str(C.picked_faction) == "chorus"
	var alt: bool = roster.alt
	well.set_meta("flag_hid", flag_hid)
	well.set_meta("roster", roster.fleet)
	well.tooltip_text = ("Alternate starting " if alt else "Starting ") + ("bio-fleet: " if chorus else "fleet: ") + ", ".join(PackedStringArray(names)) + "."
	if roster.mod != null and C.MODULES.has(roster.mod):
		well.tooltip_text += "\nThe carrier starts with a " + str(C.MODULES[roster.mod]["n"]).to_lower() + "."
	if flag_hid != "": well.tooltip_text += "\nFlagship: " + str(C.HULLS[flag_hid]["n"]) + "."
	well.mouse_filter = Control.MOUSE_FILTER_PASS
	var v := vbox(2 if cmp else 8)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var head := hbox(14)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Alternate picked: the title says ALTERNATE in place of STARTING, one word for one, so the row never grows a line
	var title := Kit.label(("ALTERNATE " if alt else "STARTING ") + ("BIO-FLEET" if chorus else "FLEET"), 18, k, GS.TEXT, Kit.medium_font(), false)
	title.name = "FleetTitle"
	head.add_child(title)
	var count := Kit.label(str(names.size()) + (" BIO-SHIP" if chorus else " SHIP") + ("S" if names.size() != 1 else ""), 18, k, GS.TEXT2, Kit.medium_font(), false)
	count.name = "FleetCount"
	head.add_child(count)
	v.add_child(head)
	var bay := PanelContainer.new()   # the floor: the hex tile behind, the ticks and ships over it
	bay.name = "FleetBay"
	bay.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	bay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(bay)
	bay.add_child(T3.hex_floor(k))
	var sh := float(px(34 if cmp else 60))
	var lane := hbox(0)
	lane.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bay.add_child(lane)
	lane.add_child(T3.calibration_edge(k, 34.0 if cmp else 64.0, 1))
	# Wave 2E (issue 4019): the flagship turning live at the head of the line (flagship_podium.gd) when this window can
	# draw it and its hull is built; otherwise (headless, an unbuilt hull) the line is the silhouettes alone, as AD-4.
	# Every silhouette stays either way, so each hull still reads at a glance.
	var pw := 0.0
	if flag_hid != "" and _desk_podium_on(flag_hid):
		# Issue 4357: two columns under one row of heads, FLAGSHIP over the live hull and the fleet's title over the
		# silhouettes, so the tag never sits on the hull. The desk has under 5 px of height to spare at 1.0 and 1.3, and
		# this adds none. The column's few extra px come out of the line's spacers: pw keeps every silhouette its size.
		var cols := hbox(0)
		cols.mouse_filter = Control.MOUSE_FILTER_IGNORE
		well.add_child(cols)
		var cell := vbox(2 if cmp else 8)
		cell.name = "FlagshipPreview"
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cols.add_child(cell)
		# Issue 4054 B7: the live hull is named for what it is, and a hairline parts it from the line of silhouettes
		var tag := Kit.label("FLAGSHIP", 18, k, BONE3, Kit.medium_font(), false)
		tag.name = "FlagshipTag"
		cell.add_child(tag)
		var stage := Control.new()
		stage.name = "FlagshipStage"
		stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stage.clip_contents = true
		stage.custom_minimum_size = Vector2(floorf(sh * 2.2), sh + px(6 if cmp else 20))
		stage.size_flags_vertical = Control.SIZE_EXPAND | Control.SIZE_SHRINK_CENTER
		cell.add_child(stage)
		_desk_flagship(stage, flag_hid)
		var rule := ColorRect.new()
		rule.name = "FlagshipRule"
		rule.color = GS.SHEET_HAIR
		rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rule.custom_minimum_size.x = maxf(1.0, roundf(k))
		var parted := MarginContainer.new()
		parted.mouse_filter = Control.MOUSE_FILTER_IGNORE
		for side in ["margin_left", "margin_right"]: parted.add_theme_constant_override(side, px(6))
		parted.add_child(rule)
		cols.add_child(parted)
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cols.add_child(v)
		pw = stage.custom_minimum_size.x + rule.custom_minimum_size.x
	else:
		well.add_child(v)
	var n_ships := maxi(1, names.size())
	var inner := w - px(32) - px(18) - pw
	var slot := inner / float(n_ships)
	var shown := 0
	for i in names.size():
		var t: Texture2D = tex[i]
		if t == null: continue
		lane.add_child(spacer())
		var st := TextureRect.new()
		st.name = "Ship%d" % i
		st.texture = t
		st.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		st.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		var asp := float(t.get_width()) / maxf(1.0, float(t.get_height()))
		st.custom_minimum_size = Vector2(minf(sh * asp, slot * 0.8), sh)
		st.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		st.modulate = T3.colour(&"text_quiet")
		st.mouse_filter = Control.MOUSE_FILTER_IGNORE
		st.tooltip_text = names[i]
		lane.add_child(st)
		shown += 1
	if shown == 0:
		var nl := Kit.label(", ".join(PackedStringArray(names)), 18, k, GS.TEXT2)
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		lane.add_child(nl)
	else:
		lane.add_child(spacer())
	lane.add_child(T3.calibration_edge(k, 34.0 if cmp else 64.0, -1))
	bay.custom_minimum_size.y = sh + px(10 if cmp else 26)
	return well

# The roster the run will start with, built as ACT_startRun and newRun build it: the Alternate plan (the desk's
# opts.alt, from campaign.altFleetPlan) when Mastery I has unlocked it and the player picked it, else the admiral's
# standard hulls in the picked faction's equivalents. Read-only (RULEBOOK 9.9).
func _desk_roster(a: Dictionary) -> Dictionary:
	var data = C.page.get("data") if C.page is Dictionary else null
	var o = data.get("opts") if data is Dictionary else null
	if o is Dictionary and int(o.get("ml", 0)) >= 1 and o.get("alt") is Dictionary and bool(C.run_opt.get("alt", false)) \
			and C.ADMIRALS.has(C.picked_admiral) and a == C.ADMIRALS[C.picked_admiral]:
		var fl := []
		for t in o["alt"]["fleet"]: fl.append(str(t))
		return {"fleet": fl, "mod": o["alt"].get("mod"), "alt": true}
	var std := []
	for t in a["start"]: std.append(str(C.equivHull(t, C.picked_faction)))
	return {"fleet": std, "mod": null, "alt": false}

# The ship newRun names flagship from that roster (campaign.ensureFlagship): the most command points, then the most
# hull, and on a full tie the earlier ship (its sort is stable). The plan's module goes on the first carrier, as newRun
# fits it, and counts toward that carrier's hull. Fleet-wide bonuses scale every hull alike, so they never reorder.
func _desk_flag_hid(fleet: Array, mod) -> String:
	var modded := -1
	if mod != null and C.MODULES.has(mod):
		for i in fleet.size():
			if C.HULLS[fleet[i]].get("ab") == "launch":
				modded = i; break
	var best := ""; var best_rank := -INF
	for i in fleet.size():
		var r := _flag_rank(str(fleet[i]), [mod] if i == modded else [])
		if best == "" or r > best_rank:
			best = str(fleet[i]); best_rank = r
	return best

func _flag_rank(hid: String, mods := []) -> float:
	var H: Dictionary = C.HULLS[hid]
	var fx := []
	for m in mods:
		if C.MODULES.has(m): fx.append(C.MODULES[m]["fx"])
	var hp: float = C.jsround(float(H.get("hp", 0)) * (1.0 + float(C.z0(C.sumFx(fx).get("hpPct")))))
	return float(C.or_(H.get("cp"), 1)) * 100000.0 + hp

# The desk's live flagship. desk_podium_live: null decides by itself (on in a window when the hull's model is built);
# true or false forces it (the checks drive the podium's setup and teardown headless with it).
var desk_podium_live = null
var _desk_podium: Control = null
func _desk_podium_on(hid: String) -> bool:
	if desk_podium_live != null: return bool(desk_podium_live)
	if DisplayServer.get_name() == "headless": return false
	var unit := {"id": "desk_preview", "fac": C.factionOfTpl(hid), "cls": str(C.HULLS[hid].get("cls", "Frigate")), "tpl": hid, "facing": 0}
	var path := Podium.Ship.hull_path(unit)
	return not path.is_empty() and ResourceLoader.exists(path)

# One podium for the desk, kept while the same flagship shows (a redraw reparents it, so it never reloads or snaps back),
# freed with the page when the flagship changes or the desk closes. Reduce Motion holds it still.
func _desk_flagship(cell: Control, hid: String) -> void:
	var fac := str(C.factionOfTpl(hid))
	var accent := Kit.faction_accent(fac)
	var key := hid + "|" + accent.to_html() + "|" + str(_reduce_motion())
	if is_instance_valid(_desk_podium) and not _desk_podium.is_queued_for_deletion() and _desk_podium.has_meta("podium_key") and _desk_podium.get_meta("podium_key") == key:
		if _desk_podium.get_parent() != null: _desk_podium.get_parent().remove_child(_desk_podium)
		cell.add_child(_desk_podium)
	else:
		_desk_podium = Podium.new()
		_desk_podium.name = "DeskPodium"
		cell.add_child(_desk_podium)
		_desk_podium.setup(C, {"tpl": hid, "uid": "desk_preview", "name": str(C.HULLS[hid]["n"])}, accent, _reduce_motion())
		_desk_podium.set_meta("podium_key", key)
		# the podium builds on ready (off-tree pages); this runs after its own build, which was connected first
		if _desk_podium.is_node_ready(): _calm_desk_sun(_desk_podium)
		else: _desk_podium.ready.connect(_calm_desk_sun.bind(_desk_podium), CONNECT_ONE_SHOT)
	_desk_podium.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

# Issue 4030: in the desk's small thumbnail the podium's Hollow Sun sat right behind the hull and outshone it. Only this
# thumbnail's own copy is calmed (its disc, lensed arcs and warm light); the core stays black and the big podium is unchanged.
const DESK_SUN_K := 0.4
func _calm_desk_sun(pod: Control) -> void:
	if not is_instance_valid(pod): return
	for star in pod.find_children("DeadStar", "", true, false):
		for n in star.find_children("*", "", true, false):
			if n is MeshInstance3D and n.material_override is ShaderMaterial:
				var m: ShaderMaterial = n.material_override
				for pn in ["gain", "arc_gain", "photon"]:
					var v = m.get_shader_parameter(pn)
					if v is float: m.set_shader_parameter(pn, v * DESK_SUN_K)
			elif n is OmniLight3D:
				(n as OmniLight3D).light_energy *= DESK_SUN_K
		star.set_meta("desk_calmed", DESK_SUN_K)

func _run_opts_summary() -> String:
	var bits = []
	if C.run_opt.get("alt", false): bits.append("alternate fleet")
	if C.run_opt.get("cmdAlt", false): bits.append("alternate Command")
	var hl = C.heatLevel(C.run_opt.get("heat", []))
	if float(hl) > 0: bits.append("Threat " + C.numstr(hl))
	if C.map_trial_choice: bits.append("experimental")
	return (": " + ", ".join(PackedStringArray(bits))) if not bits.is_empty() else ""
const DRAWER_DIM := 0.75   # alpha of the HALO ink over the page behind the Run options drawer
func _desk_drawer(host: Control) -> void:
	var vs = get_viewport().get_visible_rect().size
	var dim = ColorRect.new(); dim.set_anchors_preset(Control.PRESET_FULL_RECT); dim.color = Color(GS.HALO, DRAWER_DIM); dim.mouse_filter = Control.MOUSE_FILTER_STOP   # issue 2029 item 2: the page behind the drawer is dimmed hard
	dim.name = "RunOptionsDim"
	dim.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT: close_run_options())
	host.add_child(dim)
	var first = not host.has_meta("drawer_seen") and not _drawer_shown
	var dr = Kit.drawer(host, k, minf(float(px(560)), vs.x - px(24)), first, _reduce_motion())
	dr.name = "RunOptionsDrawer"
	var frame := T3.frame_box(T3.UTILITY, k)
	frame.content_margin_left = px(36)
	frame.content_margin_top = px(28)
	frame.content_margin_right = px(40)
	frame.content_margin_bottom = px(24)
	dr.add_theme_stylebox_override("panel", frame)
	dr.set_meta("t3_style", T3.UTILITY)
	_drawer_shown = true
	var v = VBoxContainer.new(); v.add_theme_constant_override("separation", px(14)); dr.add_child(v)
	var dsc = ScrollContainer.new(); dsc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; dsc.size_flags_vertical = Control.SIZE_EXPAND_FILL; v.add_child(dsc)
	_page_scroll = dsc
	var ro = _run_options(); ro.size_flags_horizontal = Control.SIZE_EXPAND_FILL; dsc.add_child(ro)
	v.add_child(_drawer_footer(close_run_options.bind(false)))


func _drawer_footer(close: Callable) -> Control:
	var footer := vbox(12)
	footer.add_child(T3.tick_divider(k, T3.UTILITY))
	var back := KeyBindingsDrawer.make_back(k, close)
	var done := Button.new()
	done.text = "Done"
	T3.primary(done, k, 19)
	done.custom_minimum_size.x = px(104)
	Kit.wire_sound(done, "primary")
	done.pressed.connect(close)
	footer.add_child(Kit.action_bar(k, [back], done))
	return footer


var _drawer_shown := false
func close_run_options(play_cancel := true) -> void:
	if not desk_opts_open: return
	desk_opts_open = false; _drawer_shown = false; _dirty = true; _focus_opener = true
	if play_cancel: Kit.play("ui_cancel")
func _reduce_motion() -> bool:
	var m = get_node_or_null("/root/Main")
	return m != null and "settings" in m and bool(m.settings.get("reduce_motion", false))
# ---------------- story layer hooks (godot/story/README.md, hook 3): all guarded, nothing here changes campaign state ----------------
func _story() -> Node:
	var p = get_parent()
	return p.get_node_or_null("Story") if p != null else null
func _story_text() -> String:
	var st = _story()
	return str(st.campaign_line()) if st != null else ""
func _story_line(v: Control) -> void:
	var t = _story_text()
	if t != "": v.add_child(lbl(t, 17, _story_col()))   # the admiral's voice, in the admiral's faction accent (issue 2029 item 5)
func _story_fac() -> String:   # the faction of the admiral whose line is on screen
	var id := ""
	if C.modal_d is Dictionary and C.modal_d.get("kind", "") in ["intro", "sector"] and C.RUN is Dictionary: id = str(C.RUN.get("admiral", ""))
	elif str(C.page.get("kind", "")) == "admiral": id = str(C.picked_admiral)
	elif str(C.page.get("kind", "")) == "end" and C.page.get("data") is Dictionary and C.page["data"].get("run") is Dictionary: id = str(C.page["data"]["run"].get("admiral", ""))
	if C.ADMIRALS.has(id): return str(C.ADMIRALS[id].get("fac", C.picked_faction))
	return str(C.RUN.get("fac", C.picked_faction)) if C.RUN is Dictionary else str(C.picked_faction)
func _story_col() -> Color:   # faction_looks.json through the front end's one accent source; the shared ember when a faction has none
	return Kit.faction_accent(_story_fac())
func _admiral_title(id) -> String:   # the admiral's name with the latest earned title
	var st = _story()
	if st != null:
		var t = str(st.titled_name(str(id)))
		if t != "": return t
	return str(C.ADMIRALS[id]["n"])
var _faces := {}
func _face(id) -> Texture2D:
	if not ResourceLoader.exists("res://portraits/portraits.gd"): return null
	# Restoration frames (R78 Q17, issue 43): an Eclipse admiral's portrait shows his mastery level,
	# so the levelled frame must be part of the cache key or the portrait freezes at its first level.
	var level := 0; var cap := 0
	if C.ADMIRALS.has(id) and str(C.ADMIRALS[id].get("fac", "")) == "eclipse":
		level = C.masteryLevel(id); cap = C.capstoneMasteryLevel(id) if C.LINEAGE_TREES.has(id) else 0
	var key := str(id) + ":" + str(level) + ":" + str(cap)
	if not _faces.has(key): _faces[key] = load("res://portraits/portraits.gd").face(str(id), level, cap)
	return _faces[key]
func _cmd_text(cmd, fac) -> String:
	var t = C.CMD_TEXT.get(cmd["id"])
	return str(t.get(fac, "")) if t != null else ""
# The words and fill of an admiral's mastery (or capstone mastery), for any bar: label, the next unlock (right), f (the
# fill toward the next level), cells (levels in all) and done (levels reached).
# Issue 4049 Package 2A: one bar per admiral (LINEAGE_XP, 11 levels); levels 9 to 11 are capstone mastery and open once
# a capstone is chosen, so level 8 with no capstone points at Lineage instead of a next threshold.
func _mastery_state(id) -> Dictionary:
	var l: int = C.masteryLevel(id); var x = C.masteryXP(id); var thresholds: Array = C.masteryThresholds(id)
	var tree: bool = C.LINEAGE_TREES.has(id); var has_cap: bool = tree and C.lineageBuild(id)["capstone"] != null
	var gate: bool = l >= C.CAPSTONE_LEVEL and not has_cap
	var nx = thresholds[l + 1] if l + 1 < thresholds.size() and not gate else null
	var right := ""
	if nx != null: right = C.numstr(x) + "/" + C.numstr(nx) + ": next " + str(C.masteryPerk(l + 1)["n"]).to_lower()
	elif gate: right = "Evolution available in Lineage" if tree else "mastered"
	else: right = "fully mastered"
	var f = min(1.0, (x - float(thresholds[l])) / (float(nx) - float(thresholds[l]))) if nx != null else 1.0
	return {"label": "Mastery " + str(l) + "/" + str(thresholds.size() - 1), "right": right, "f": f, "share": minf(1.0, float(x) / float(nx)) if nx != null else 1.0, "cells": thresholds.size() - 1, "done": l}
func _bench_line(id) -> String:   # the XP an admiral earns while another flies
	# Issue 4054 B7: says who earns what, in a sentence
	return "Benched admirals earn %d%% XP" % int(round(C.BENCH_SHARE * 100.0))   # issue 4049 Package 2A: one flat share, no heir
func _mastery_bar(id, short := false) -> Control:
	var m := _mastery_state(id)
	var v = vbox(3)
	v.add_child(rich(c(m.label, BONE) + ("" if short else " " + c(m.right, BONE3)), 17))
	if short: v.set_meta("next_line", m.right)   # a narrow card shows the next unlock on hover
	var b = GS.seg_bar(k, m.f, VERD, GS.BAR_TRACK, 6, 10); b.size_flags_horizontal = Control.SIZE_EXPAND_FILL; v.add_child(b)   # progress, not an action: VERD
	v.add_child(lbl(_bench_line(id), 17, BONE3))
	return v
func _run_options() -> Control:
	var v = vbox(10)
	v.add_child(Kit.heading("Run options", 34, k))
	var trial = CheckBox.new()
	trial.name = "MapTrialToggle"
	trial.text = "Experimental mode"
	trial.add_theme_font_override("font", GS.medium())
	trial.tooltip_text = "Experimental mode. Also changes where ships start in Hunt, Ambush and boss fights. Applies to this whole run."
	trial.add_theme_font_size_override("font_size", px(18))
	trial.button_pressed = C.map_trial_choice
	trial.toggled.connect(func(on): C.act("optMapTrial", "1" if on else "0"))
	trial.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(trial)
	var explanation := lbl("Not the tuned game: new battle maps, faster ships and longer gun ranges.", 17, BONE2)
	explanation.name = "TrialExplanation"
	v.add_child(explanation)
	var cards = vbox(14); var o = C.page["data"]["opts"]; var id = C.picked_admiral; var a = C.ADMIRALS[id]   # issue 1217: stacked in the desk's drawer
	if int(o["ml"]) >= 1:
		var cv = card(false, 380); cv[1].add_child(lbl("Starting fleet", 20, BONE, font_semi))
		var std = []
		for t in a["start"]: std.append(C.HULLS[C.equivHull(t, C.picked_faction)]["n"])
		var alt = []
		for t in o["alt"]["fleet"]: alt.append(C.HULLS[t]["n"])
		var alts = ", ".join(PackedStringArray(alt)) + ((" (the carrier starts with a " + str(C.MODULES[o["alt"]["mod"]]["n"]).to_lower() + ")") if o["alt"]["mod"] != null else "")
		add(cv[1], choice("Standard", ", ".join(PackedStringArray(std)), "optAlt", "0", null, null, "", BONE2, not C.run_opt["alt"]))
		add(cv[1], choice("Alternate", alts, "optAlt", "1", null, null, "", BONE2, C.run_opt["alt"]))
		cards.add_child(cv[0])
	if o["cmd2"] != null:
		var cv2 = card(false, 380); cv2[1].add_child(lbl("Command", 20, BONE, font_semi))
		add(cv2[1], choice(a["cmd"]["n"], _cmd_text(a["cmd"], C.picked_faction), "optCmd", "0", null, null, "", BONE2, not C.run_opt["cmdAlt"]))
		add(cv2[1], choice(o["cmd2"]["n"], _cmd_text(o["cmd2"], C.picked_faction), "optCmd", "1", null, null, "", BONE2, C.run_opt["cmdAlt"]))
		cards.add_child(cv2[0])
	if o["heat"]:
		var hl = C.heatLevel(C.run_opt["heat"]); var best = float(C.z0(C.META["heatBest"].get(C.picked_faction)))
		var cv3 = card(false, 420)
		cv3[1].add_child(rich("[b]Threat " + C.numstr(hl) + "[/b] " + c("+" + C.numstr(hl * 10) + "% renown" + ((" \u00b7 best win with this faction: Threat " + C.numstr(best)) if best > 0 else ""), BONE3), 19))
		cv3[1].add_child(lbl("Optional rules that make the run harder.", 17, BONE3))
		for kk in C.HEAT.keys():
			var h = C.HEAT[kk]
			var option := choice(h["n"] + "  +" + C.numstr(h["w"]), h["d"], "optHeat", kk, null, null, "", BONE2, C.run_opt["heat"].has(kk))
			if option != null and h.has("detail"):
				option.tooltip_text = h["d"] + " " + h["detail"]
			add(cv3[1], option)
		cards.add_child(cv3[0])
	else:
		var cv4 = card(false, 380); cv4[0].modulate.a = 0.55; cv4[1].add_child(lbl("Threat", 20, BONE, font_semi))
		cv4[1].add_child(lbl("Finish a run in victory or defeat to unlock Threat. These optional rules make runs harder and pay more renown.", 18, BONE3)); cards.add_child(cv4[0])
	v.add_child(cards)
	v.add_child(gap(8))   # Keep space after the last choice when scrolling above the fixed Done button.
	return v

# ---------------- aspect ----------------
# ---------------- the flagship podium (issue 1217 phase 4; Ryan: its own screen with a big live 3D ship) ----------------
# Left: the flagship in front of the live Hollow Sun, with its name plate. Right: the aspect offers as cards you pick,
# then what rides along. The bar: Back (backToSetup) and one ember Launch that takes the picked aspect.
const Podium = preload("res://ui/campaign/flagship_podium.gd")
var aspect_pick := ""               # the aspect card picked on this page; Launch takes it
var _aspect_cards: Array = []       # [card, id] of the last render (front_end_test)
var podium: Control = null
func _podium() -> Control:
	var vs = get_viewport().get_visible_rect().size
	var d = C.page["data"]; var f = d["flag"]; var R = C.RUN
	if not (d["opts"] as Array).has(aspect_pick): aspect_pick = ""
	var fac = str(R["fac"]); var accent = Kit.faction_accent(fac)
	var host = Control.new(); host.set_anchors_preset(Control.PRESET_FULL_RECT); host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host.theme = Kit.theme(k)
	var veil = TextureRect.new(); veil.texture = GS.ledger_veil(); veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	veil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; veil.stretch_mode = TextureRect.STRETCH_SCALE; veil.mouse_filter = Control.MOUSE_FILTER_IGNORE; host.add_child(veil)
	var cw = minf(vs.x - px(DESK_PAD) * 2, float(px(1640)))
	var left = (vs.x - cw) * 0.5
	var col_w = clampf(cw * 0.36, float(px(420)), float(px(620)))
	var stage_w = cw - col_w - px(40)
	# The preview bleeds to the left and top. The name plate stays on the same grid as the loadout controls.
	var stage := Control.new()
	stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.anchor_bottom = 1.0
	stage.offset_bottom = -px(96)
	stage.offset_right = left + stage_w
	host.add_child(stage)
	# issue 1559 item 27: a pick re-renders the page; the same flagship keeps its live podium (no reload hitch, and the
	# turning ship carries on from where it was instead of snapping back to its start angle)
	var pkey = str(f.get("uid", "")) + "|" + str(f["tpl"]) + "|" + accent.to_html() + "|" + str(_reduce_motion())
	if is_instance_valid(podium) and not podium.is_queued_for_deletion() and podium.has_meta("podium_key") and podium.get_meta("podium_key") == pkey:
		if podium.get_parent() != null: podium.get_parent().remove_child(podium)
		stage.add_child(podium)
	else:
		podium = Podium.new()
		stage.add_child(podium)
		podium.setup(C, f, accent, _reduce_motion())
		podium.set_meta("podium_key", pkey)
	podium.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	podium.offset_bottom = -px(120)
	# Issue 4597 (P1-6): the picture bleeds to the window's left edge, so on a wide screen the hull stood left of its own
	# name plate. Aim it over the plate's column there. Every other window keeps the middle of the stage, at any UI scale.
	podium.aim_over(left + stage_w * 0.5 - minf(left, float(px(140))) * 0.5 if Shipyard.is_ultrawide(vs) else -1.0)
	var plate = VBoxContainer.new(); plate.add_theme_constant_override("separation", px(4)); plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.anchor_top = 1.0; plate.anchor_bottom = 1.0; plate.anchor_right = 1.0; plate.offset_left = left; plate.offset_top = -px(112); stage.add_child(plate)
	plate.add_child(Kit.section("Your flagship", k))
	plate.add_child(Kit.heading(str(f["name"]), 44, k))
	var rb = ColorRect.new(); rb.color = accent; rb.custom_minimum_size = Vector2(px(72), maxi(2, px(3))); rb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN; rb.mouse_filter = Control.MOUSE_FILTER_IGNORE; plate.add_child(rb)
	plate.add_child(Kit.label(str(C.HULLS[f["tpl"]]["n"]) + ", " + str(C.FACTIONS[fac]["n"]), 18, k, GS.TEXT2, null, false))
	# the column: the aspects, then what rides along
	var sc = ScrollContainer.new(); sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.offset_left = left + stage_w + px(40); sc.offset_right = sc.offset_left + col_w; sc.offset_top = px(28); sc.anchor_bottom = 1.0; sc.offset_bottom = -px(96)
	host.add_child(sc)
	_page_scroll = sc
	var v = VBoxContainer.new(); v.custom_minimum_size.x = col_w - px(4); v.add_theme_constant_override("separation", px(12)); sc.add_child(v)
	v.add_child(Kit.heading("Choose its loadout", 36, k))
	v.add_child(Kit.label("One loadout for the whole " + C.runWord() + ". If the flagship falls, it passes to your next-largest ship.", 18, k, GS.TEXT2, null, true, (col_w - px(4)) / k))
	_aspect_cards = []
	for kk in d["opts"]:
		var ac = _aspect_card(str(kk), col_w - px(4), accent); v.add_child(ac); _aspect_cards.append([ac, str(kk)])
	if C.jt(R.get("giftBoon")):
		var gb = R["giftBoon"]
		v.add_child(rich(c("A gift from " + esc(C.PATRONS[C.BOONS[gb]["p"]]["n"]) + ", now Synced with you: ", BONE2) + "[b]" + esc(C.BOONS[gb]["n"]) + "[/b]", 17))
	if R.get("heat") is Array and R["heat"].size() > 0:
		var hn = []
		for kk in R["heat"]: hn.append(C.HEAT[kk]["n"])
		v.add_child(Kit.label("Threat " + C.numstr(C.heatLevel(R["heat"])) + ": " + ", ".join(PackedStringArray(hn)) + ".", 17, k, BLOOD, null, true, (col_w - px(4)) / k))
	# the bar
	var back = kbtn("Back", "backToSetup", "", "back")
	var go: Button
	if aspect_pick != "": go = kbtn("Launch with " + str(C.ASPECTS[aspect_pick]["n"]), "pickAspect", aspect_pick, "cta")
	else:
		go = Kit.button("Pick a loadout to launch", k, "cta", Callable()); go.disabled = true
	go.name = "LaunchButton"
	var bar = Kit.action_bar(k, [back], go)
	bar.anchor_top = 1.0; bar.anchor_bottom = 1.0; bar.anchor_right = 1.0
	bar.offset_left = left; bar.offset_right = -left; bar.offset_top = -px(80); bar.offset_bottom = -px(24)
	host.add_child(bar)
	return host
func _aspect_card(id: String, w: float, accent: Color) -> Control:
	var picked = aspect_pick == id
	var cv = Kit.card(k, w / k, picked, accent if picked else Color(0, 0, 0, 0)); var body: VBoxContainer = cv[1]
	cv[0].custom_minimum_size.x = w
	var inner = floorf(w - px(14) * 2 - px(3) - px(4))
	var top = HBoxContainer.new(); top.add_theme_constant_override("separation", px(10)); body.add_child(top)
	var nm = Kit.label(str(C.ASPECTS[id]["n"]), 22, k, GS.TEXT, Kit.medium_font(), true, (inner - px(110)) / k); nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL; top.add_child(nm)
	if picked: top.add_child(Kit.label("PICKED", 17, k, accent, Kit.medium_font(), false))
	var dl = Kit.label(str(C.ASPECTS[id]["d"]), 18, k, GS.TEXT2, null, true, inner / k); dl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; body.add_child(dl)
	# the whole card is the button: a click, or Enter on its focus, picks it
	var card_hit_area := MarginContainer.new()
	card_hit_area.add_child(cv[0])
	var hit = Button.new(); hit.focus_mode = Control.FOCUS_ALL
	GS.button_pointer(hit)
	hit.add_theme_stylebox_override("focus", GS.focus_ring(k)); hit.tooltip_text = "Pick " + str(C.ASPECTS[id]["n"])
	var boxes := GS.row_boxes(k, picked, 0, 0, false)
	boxes["normal"] = StyleBoxEmpty.new()
	for st in boxes: hit.add_theme_stylebox_override(st, boxes[st])
	hit.name = "PickRefit_" + id
	Kit.wire_sound(hit, "tab")
	hit.pressed.connect(func(): aspect_pick = id; _dirty = true)
	card_hit_area.add_child(hit)
	card_hit_area.name = "Aspect_" + id
	return card_hit_area

# ---------------- the sector map: the Briefing layout (Ryan's pick, Nov 10 2026, FINDINGS R165) ----------------
# The first spec (archived) is docs/archive/briefs/campaign_map_briefing.md; the live look is contrib/opus/briefs/campaign_rail_orders_sheet.md; the first picture is contrib/opus/ui_map_design/map_option_C_briefing.jpg.
# Left: one flat column, 480 wide (the sector, the routes you can take as numbered rows, the ember action, the
# Hunter in a few lines, the fleet). Right: the real 3D chart with plain words on it (map3d.gd). Two colours on top of the
# pale text: ember is the next action and the next jumps, HUNTER red is the Hunter. Everything else the old screen said is one
# hover or one click away: the map's hover tip, the Map key and the Dossier (the two slide-overs below).
# Every fact comes through campaign_view.gd, which only reads; every size is on the mockup's ladder (13, 14, 15, 18, 20, 22,
# 28 to 30, 40) and every gap on an 8 px grid, at the 1080 design height.
const COL_W := 540.0
const COL_PAD := 40.0
const OVER_W := 520.0            # the Dossier and the Map key slide-overs
var picked := ""                 # the next jump picked in the route list (a stop's id); the map and the list share it
var _overlay := ""               # "", "dossier" or "key"
var _routes: Array = []          # View.routes(C), each with its danger (map_intel.gd)
var _rows: Array = []            # [{id, btn, num}] the route rows of the last render
var _row_tips: T3.TooltipGroup   # issue 4663: the one hover clock of the map column's fleet and route rows
var _jump_btn: Button = null
var _jump_lbl: Label = null
var _rail_host: Control
var _rail_pending := false
var _route_click_id := ""
var _route_click_rect := Rect2()
var lit_route := ""               # issue 4012: the next jump pointed at, by its row or its stop on the map (two-way hover)
var _look_ui := {}                # the look-ahead lines under the routes (_lookahead_strip)
var _look_cache := {}             # id -> map_intel.lookahead(id), for this column (the run does not change while it shows)
func caps(text: String, size: float = 17, col: Color = BONE3) -> Label: return lbl(text.to_upper(), size, col, font_caps, false)
# a well holding a block of a dialog: [PanelContainer, VBoxContainer]; bar is the left bar's colour
func blk(bar_col: Color = Color(0, 0, 0, 0), sep: float = 5, pad_x: float = 12, pad_y: float = 9) -> Array:
	var p = PanelContainer.new(); p.add_theme_stylebox_override("panel", GS.well(k, Color(0, 0, 0, 0), pad_x, pad_y, bar_col))
	p.mouse_filter = Control.MOUSE_FILTER_PASS
	var v = vbox(sep); p.add_child(v); return [p, v]
# One line of text in a fixed line box (its size and its line height, as the mockup writes them), so the column's heights add
# up exactly and every baseline sits where the grid puts it. expand: the line takes the row's free width and trims with an
# ellipsis; otherwise it is as wide as its words.
func tl(text: String, size: float, lh: float, col: Color = GS.TEXT, f: Font = null, expand: bool = false) -> Control:
	var w = Control.new(); w.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ff = f if f != null else GS.sheet_body()
	var l = Label.new(); l.text = text; l.add_theme_font_override("font", ff); l.add_theme_font_size_override("font_size", px(size)); l.add_theme_color_override("font_color", col)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER; l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand:
		w.size_flags_horizontal = Control.SIZE_EXPAND_FILL; l.clip_text = true; l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	else: w.custom_minimum_size.x = ceil(ff.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px(size)).x) + 1.0
	w.custom_minimum_size.y = px(lh)
	w.add_child(l); l.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); w.set_meta("label", l)
	return w
# A paragraph in fixed line boxes: wraps to width w (at 1080), shows at most max_lines and trims the rest with an ellipsis.
# Returns [Label, lines shown]. The label's height is lines x lh, so a caller can add it up.
func para(text: String, size: float, lh: float, col: Color, w: float, max_lines: int = 2, f: Font = null) -> Array:
	var ff = f if f != null else GS.sheet_body()
	var l = Label.new(); l.text = text; l.add_theme_font_override("font", ff); l.add_theme_font_size_override("font_size", px(size)); l.add_theme_color_override("font_color", col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; l.max_lines_visible = max_lines; l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var fh = ff.get_height(px(size))
	l.add_theme_constant_override("line_spacing", int(px(lh) - fh))
	l.custom_minimum_size.x = px(w); l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var lines = _lines_of(text, ff, px(size), px(w), max_lines)
	l.custom_minimum_size.y = lines * px(lh); l.clip_text = false
	return [l, lines]
func _lines_of(text: String, ff: Font, size: int, w: int, max_lines: int) -> int:
	if text == "": return 0
	var h = ff.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, w, size).y
	return clampi(int(round(h / max(1.0, ff.get_height(size)))), 1, max_lines)
func gap(h: float) -> Control:
	var g = Control.new(); g.custom_minimum_size.y = px(h); g.mouse_filter = Control.MOUSE_FILTER_IGNORE; return g
func hgap(w: float) -> Control:
	var g = Control.new(); g.custom_minimum_size.x = px(w); g.mouse_filter = Control.MOUSE_FILTER_IGNORE; return g
func padded(ctl: Control, side: float = COL_PAD) -> MarginContainer:
	var m = MarginContainer.new(); m.add_theme_constant_override("margin_left", px(side)); m.add_theme_constant_override("margin_right", px(side))
	m.add_theme_constant_override("margin_top", 0); m.add_theme_constant_override("margin_bottom", 0); m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(ctl); return m
func row0(sep: float = 0) -> HBoxContainer:   # a row whose parts keep the mouse off themselves (the row's owner takes it)
	var h = hbox(sep); h.mouse_filter = Control.MOUSE_FILTER_IGNORE; return h
# a plain text button in a fixed line box (GS.plain_button): words only
func tbtn(text: String, size: float, lh: float, cb: Callable, tip_t: String = "") -> Control:
	var w = Control.new()
	text = T3.title_case(text)
	var b = Button.new(); b.text = text; b.alignment = HORIZONTAL_ALIGNMENT_LEFT; GS.plain_button(b, k, maxf(17, size), GS.sheet_body())
	b.name = text.replace(" ", "_").validate_node_name()
	b.add_theme_color_override("font_color", GS.TEXT2); b.add_theme_color_override("font_hover_color", GS.TEXT); b.add_theme_color_override("font_focus_color", GS.TEXT)
	w.custom_minimum_size = Vector2(ceil(GS.sheet_body().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px(size)).x) + 2.0 + px(GS.LINK_CHEVRON_W), px(lh))
	GS.link_cue(b, k, true)   # issue 4054 B5: a quiet link that opens a page: chevron, and an underline on hover
	if tip_t != "": b.tooltip_text = tip_t
	b.pressed.connect(cb); w.add_child(b); b.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); w.set_meta("button", b)
	return w
# words broken into lines for a tooltip (tooltips do not wrap by themselves)
func _wrap_words(t: String, n: int = 64) -> String: return RewardCard.tip_lines(t, n)
# the danger of a fight as the column and the tip show it: four pips and the band's word (two channels, neither a colour)
func danger_of(n) -> Dictionary:
	if n == null or map3d == null or map3d.intel == null: return {}
	return map3d.intel.danger(n)

func _map() -> Control:
	var wrap = Control.new(); wrap.set_anchors_preset(Control.PRESET_FULL_RECT); wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var th = GS.sheet_theme(k); th.set_stylebox("panel", "TooltipPanel", GS.tip(k)); th.set_font_size("font_size", "TooltipLabel", px(17)); th.set_color("font_color", "TooltipLabel", GS.TEXT2)
	wrap.theme = th
	if map3d != null and map3d.intel == null: map3d.sync()
	_routes = View.routes(C)
	for r in _routes: r["danger"] = danger_of(C.findNode(r["id"]))
	if not _routes.any(func(r): return r["id"] == picked): picked = str(_routes[0]["id"]) if _routes.size() > 0 else ""
	# the right side (the chart itself is map3d.gd, under this page): the legend and the page's own buttons across the top,
	# what the run has built and the purse across the foot
	var top = row0(10); top.name = "MapLinks"; top.anchor_left = 1.0; top.anchor_right = 1.0; top.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	top.offset_right = -px(MAP_EDGE); top.offset_top = px(32)
	top.add_child(_chrome_button("Map Key", func(): _open_overlay("key"), "What the marks mean, this sector, your run, the controls."))
	if not _find(_acts, "saveQuit", "").is_empty(): top.add_child(_chrome_button("Save and Quit", func(): C.act("saveQuit", ""), "Your run is saved. Continue it from the title."))
	wrap.add_child(top)
	var P = View.purse(C)
	# Issue 4049 hides the Chorus credits (it trades in biomass); issue 4054 A6 writes "a / b" everywhere.
	var currency_cells = [["Biomass", GS.sheet_body(), 17, GS.TEXT2], [12], [C.numstr(P["bio"]), font_num_b, 28, GS.TEXT], [48]] if P.has("bio") else [["Credits", GS.sheet_body(), 17, GS.TEXT2], [12], [C.numstr(P["credits"]), font_num_b, 28, GS.TEXT], [48]]
	var purse = _baseline_row(currency_cells + [
		["Command points", GS.sheet_body(), 17, GS.TEXT2], [12], [C.numstr(P["cp"]), font_num_b, 28, GS.TEXT], [0], [" / " + C.numstr(P["cp_cap"]), font_num, 28, GS.TEXT2]], 32)
	purse.name = "MapPurse"
	purse.anchor_left = 1.0; purse.anchor_right = 1.0; purse.anchor_top = 1.0; purse.anchor_bottom = 1.0
	purse.offset_right = -px(48); purse.offset_left = purse.offset_right - purse.custom_minimum_size.x; purse.offset_bottom = -px(40); purse.offset_top = purse.offset_bottom - purse.custom_minimum_size.y
	wrap.add_child(purse)
	wrap.ready.connect(_map_chrome.bind(wrap, top, purse), CONNECT_ONE_SHOT)
	_rail_host = Control.new(); _rail_host.set_anchors_preset(Control.PRESET_FULL_RECT); _rail_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_child(_rail_host); _rail_host.add_child(_briefing_column())
	_map_overlay_panel = null
	_map_overlay_host = Control.new()
	_map_overlay_host.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_overlay_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_child(_map_overlay_host)
	_show_map_overlay()
	return wrap
const BuildStrip = preload("res://ui/campaign/build_strip.gd")
const MAP_EDGE := 48.0   # design px between the map page's controls and the window's right edge
# A page control over the chart (issue 4299): the kit's quiet command button, so it reads over a bright star or black space.
func _chrome_button(text: String, cb: Callable, tip_t := "") -> Button:
	var b := Button.new(); b.name = text.replace(" ", ""); b.text = text; b.tooltip_text = tip_t; b.focus_mode = Control.FOCUS_ALL
	Kit.show_title_case(b); T3.button(b, k, "cmd", 17)
	b.pressed.connect(cb); Kit.wire_sound(b, "quiet")
	return b
# The legend along the top of the chart and the build strip along its foot, each in the room its neighbour leaves. Built
# once the page is in the tree, because words have no true size before that.
func _map_chrome(wrap: Control, top: Control, purse: Control) -> void:
	var left := float(px(COL_W + 24))   # clear of the briefing column
	var right := get_viewport().get_visible_rect().size.x - px(MAP_EDGE) - px(24)
	var legend := _stop_legend(); wrap.add_child(legend); wrap.move_child(legend, 0)
	_legend = legend
	legend.position = Vector2(left, px(32))
	if left + legend.get_combined_minimum_size().x > right - top.get_combined_minimum_size().x:   # too narrow for one line
		var row: Container = legend.get_child(0); var grid := GridContainer.new(); grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
		grid.columns = ceili(row.get_child_count() * 0.5)
		grid.add_theme_constant_override("h_separation", px(16)); grid.add_theme_constant_override("v_separation", 0)
		legend.remove_child(row); legend.add_child(grid)
		for cell in row.get_children(): cell.reparent(grid, false)
		row.free()
		legend.position.y = px(16)
		if left + legend.get_combined_minimum_size().x > right - top.get_combined_minimum_size().x:   # issue 4565: nor for two lines, so it goes under the links
			legend.position.y = top.offset_top + top.get_combined_minimum_size().y + px(8)
			while grid.columns > 2 and left + legend.get_combined_minimum_size().x > right + px(24): grid.columns -= 1
	legend.reset_size()
	# Issue 4299 (B2): the protocols and salvage the run carries, always in sight; fewer badges show where the foot is short.
	var strip: Control = null
	for shown in [8, 6, 4, 3, 2]:
		if strip != null: wrap.remove_child(strip); strip.free()
		strip = BuildStrip.make(C, k, true, shown)
		if strip == null: break
		wrap.add_child(strip); wrap.move_child(strip, 1)
		if left + strip.get_combined_minimum_size().x <= right - purse.custom_minimum_size.x: break
	if strip != null:
		var tall := strip.get_combined_minimum_size()
		strip.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		strip.offset_left = left; strip.offset_right = left + tall.x
		# Issue 4597 (P1-7): on a 5:4 or 4:3 window even two badges can reach the purse, so the strip stands above it.
		var lifted := left + tall.x > right - purse.custom_minimum_size.x
		strip.offset_bottom = purse.offset_top - px(8) if lifted else purse.offset_bottom + (tall.y - purse.custom_minimum_size.y) * 0.5
		strip.offset_top = strip.offset_bottom - tall.y
	if map3d != null: map3d.chrome = [top, legend, purse, strip].filter(func(c): return c != null)
# Issue 4299 (B4): what the stop icons and the Hunter's red diamond mean.
func _stop_legend() -> Control:
	var plate := PanelContainer.new(); plate.name = "StopLegend"; plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_theme_stylebox_override("panel", T3.scrim_box(k, 10.0, 4.0))
	var row := row0(16); plate.add_child(row)
	for kind in GS.STOP_WORDS:
		var said := str(GS.STOP_WORDS[kind])
		if C._is_chorus(): said = str(View.CHORUS_STOPS.get(kind, said))
		row.add_child(_legend_cell(GS.stop_key(kind, k), said))
	# Issue 4565 (M6): both of the Hunter's diamonds in one cell, drawn as the map draws them, so the pair never splits
	# over two rows. Filled is a sure meeting, hollow a possible one.
	var hunter := row0(10); hunter.name = "HunterMarks"
	hunter.add_child(_legend_cell(_legend_diamond(true), "Hunter"))
	hunter.add_child(_legend_cell(_legend_diamond(false), "Maybe"))
	row.add_child(hunter)
	return plate
func _legend_diamond(filled: bool) -> Control:
	var dm := Control.new(); dm.name = "HunterSure" if filled else "HunterMaybe"
	dm.custom_minimum_size = Vector2(px(20), px(26)); dm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dm.draw.connect(func(): Frames.hunter_diamond(dm, dm.size * 0.5, px(6 if filled else 7), filled, k))
	return dm
func _legend_cell(mark: Control, words: String) -> Control:
	var h := row0(4); mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER; h.add_child(mark)
	var l := Kit.label(words, 17, k, GS.TEXT, GS.sheet_body(), false); l.size_flags_vertical = Control.SIZE_SHRINK_CENTER; h.add_child(l)
	return h
# several pieces of text on one baseline (a small label beside a big number): parts are [text, font, size, colour] or [gap]
func _baseline_row(parts: Array, lh: float, right := false) -> Control:
	var c = Control.new(); c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var w = 0.0; var big = 0
	for p in parts:
		if p.size() == 1: w += px(p[0])
		else: w += ceil(p[1].get_string_size(p[0], HORIZONTAL_ALIGNMENT_LEFT, -1, px(p[2])).x); big = max(big, px(p[2]))
	c.custom_minimum_size = Vector2(w, px(lh)); c.set_meta("sheet_parts", parts)
	c.draw.connect(func():
		var bf: Font = font_num_b
		for p in parts:
			if p.size() > 1 and px(p[2]) == big: bf = p[1]; break
		var base = c.size.y * 0.5 + (bf.get_ascent(big) - bf.get_descent(big)) * 0.5
		var x = maxf(0.0, c.size.x - w) if right else 0.0   # issue 4054 A6: a figures column reads right-aligned
		for p in parts:
			if p.size() == 1: x += px(p[0]); continue
			c.draw_string(p[1], Vector2(x, base), p[0], HORIZONTAL_ALIGNMENT_LEFT, -1, px(p[2]), p[3])
			x += ceil(p[1].get_string_size(p[0], HORIZONTAL_ALIGNMENT_LEFT, -1, px(p[2])).x))
	return c

# Orders sheet: an unboxed rail. The route group can scroll in extreme cases; the fleet stays at the foot.
func _sheet_words(text: String, size: float, col: Color = GS.TEXT, medium := false) -> Label:
	return lbl(text, maxf(17, size), col, GS.sheet_medium() if medium else GS.sheet_body())

# Fit names by wrapping whole words, keeping Big Shoulders at or above 28 px.
func _sheet_name(text: String, size: float, width: float, lines := 2) -> Label:
	var f = GS.sheet_name(); var fs = size; var t = text.to_upper()
	while fs > 28 and (f.get_multiline_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, px(width), px(fs)).y > f.get_height(px(fs)) * lines + 1 or Array(t.split(" ")).any(func(w): return f.get_string_size(w, HORIZONTAL_ALIGNMENT_LEFT, -1, px(fs)).x > px(width))): fs -= 1
	var l = lbl(t, fs, GS.TEXT, f); l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; l.custom_minimum_size.x = px(width)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l

func _sheet_rule() -> Control:
	var line = ColorRect.new(); line.color = GS.SHEET_HAIR; line.custom_minimum_size.y = px(1); line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return line

func _approach_strip(H: Dictionary) -> Control:
	var h = row0(16)
	for i in 3:
		var v = vbox(4); var on = i + 1 == H["sector"]
		var slot = Control.new(); slot.custom_minimum_size = Vector2(px(52), px(4)); slot.mouse_filter = Control.MOUSE_FILTER_IGNORE   # one height, so I, II and III share a line
		var bar = ColorRect.new(); bar.color = GS.TEXT if on else GS.TEXT3; bar.mouse_filter = Control.MOUSE_FILTER_IGNORE; slot.add_child(bar)
		bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE); bar.offset_top = -px(4 if on else 1)
		v.add_child(slot); v.add_child(tl(["I", "II", "III"][i], 17, 22, GS.TEXT if on else GS.TEXT2, font_num))
		h.add_child(v)
	h.add_child(spacer())
	var jl = _plain(("Jump %d of %d" % [H["jump"], H["jumps"]]).to_upper(), "Campaign map", "title", GS.TEXT, GS.sheet_name(), "heading")
	jl.autowrap_mode = TextServer.AUTOWRAP_OFF; jl.name = "JumpOf"; h.add_child(jl)
	return h

func _condition_line(S: Dictionary) -> String:
	var short = {"Ion season": "shields recharge 25% slower.", "Dark sector": "Ships inside a nebula are 15 harder to hit.", "Wreck belt": "wreckage pays 15% more credits.", "War zone": "reinforcements arrive, +20% battle pay.", "Scarcity": "repairs restore 25% less."}
	if C._is_chorus():
		short["Scarcity"] = "regrowth restores 25% less."
		short["Wreck belt"] = "wreckage yields 15% more biomass."
	return str(S["cond_n"]) + ": " + str(short.get(S["cond_n"], S["cond_d"])) if S["cond_n"] != "" else ""

# Issue 3809: the campaign map's left column, built to Ryan's D2 pick (docs/shots/issue-3275-codex/campaign_map_D2*.png):
# the sector header on a soft scrim (no card: R578 "remove every card"), a compact recessed YOUR FLEET well that can be
# hidden (remembered in MAP_PREFS), clear map between them, then the route list anchored lower left (name, fight and
# risk, reward only) with the Jump button. The Hunter strip shows only when it matters (a next jump meets him, or his
# strike is coming); otherwise the Dossier is one click away in the Map key. Frames and motion: map_frames.gd.
var fleet_hidden := false
var _fleet_pref_read := false
var _col_entered_key := ""
func _fleet_hidden_pref() -> bool:
	if not _fleet_pref_read:
		_fleet_pref_read = true
		fleet_hidden = bool(read_map_prefs().get("fleet_hidden", false))
	return fleet_hidden
func _store_fleet_hidden(on: bool) -> void:   # the choice itself: saved at once, whatever the column does next
	fleet_hidden = on; _fleet_pref_read = true
	write_map_prefs({"fleet_hidden": on})
func set_fleet_hidden(on: bool) -> void:
	_store_fleet_hidden(on)
	_show_pick_now()
func _show_pick_now() -> void:   # rebuild the column at once (Hide fleet is a shutter, not a fade)
	if is_instance_valid(_rail_host): _rebuild_rail()

# Issue 4565 (3A #2): the clock's teaching card waits for this strip, the one place on the map that shows the clock.
var _hunter_strip: Control = null
func hunter_strip_shown() -> bool:
	return is_instance_valid(_hunter_strip) and _hunter_strip.is_visible_in_tree()

# Where the chart's legend is now, empty when the page has none. The map's teaching cards open below it (issue 4565).
var _legend: Control = null
func stop_legend_rect() -> Rect2:
	return _legend.get_global_rect() if is_instance_valid(_legend) and _legend.is_visible_in_tree() else Rect2()

func _hunter_matters(N: Dictionary) -> bool:
	if N.is_empty() or N["dead"]: return false
	return N["strike"] or _routes.any(func(r): return r.get("hunter", false))

func _briefing_column() -> Control:
	var H = View.header(C); var S = View.sector_notes(C); var N = View.hunter(C); var fleet = View.fleet_rows(C)
	_look_cache.clear(); _look_ui = {}
	var cw = COL_W - COL_PAD * 2.0
	var col = MarginContainer.new(); col.name = "OrdersSheet"; col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.mouse_force_pass_scroll_events = false
	col.anchor_bottom = 1.0; col.offset_right = px(COL_W)
	for side in ["left", "right"]: col.add_theme_constant_override("margin_" + side, px(COL_PAD))
	col.add_theme_constant_override("margin_top", px(32)); col.add_theme_constant_override("margin_bottom", px(32))
	var v = vbox(0); v.mouse_filter = Control.MOUSE_FILTER_IGNORE; col.add_child(v)
	# the sector header: words on a soft scrim, no frame
	var head = PanelContainer.new(); head.name = "SectorHeader"; head.mouse_filter = Control.MOUSE_FILTER_STOP
	var hs = StyleBoxFlat.new(); hs.bg_color = Frames.SCRIM; hs.content_margin_left = px(16); hs.content_margin_right = px(16); hs.content_margin_top = px(12); hs.content_margin_bottom = px(14)
	head.add_theme_stylebox_override("panel", hs)
	var upper = vbox(0); upper.mouse_filter = Control.MOUSE_FILTER_IGNORE; head.add_child(upper)
	upper.add_child(_approach_strip(H)); upper.add_child(gap(6))
	var region_line = row0(12)
	var region_name = _plain(H["region"].to_upper() if H["region"] != "" else "SECTOR " + str(H["sector_roman"]), "Campaign map", "display", GS.TEXT, GS.sheet_name(), "title")
	region_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL; region_line.add_child(region_name)
	region_line.add_child(GS.region_emblem(_region_key(H["region"]), k, _region_tip(_region_key(H["region"])))); upper.add_child(region_line)
	var _holder := str(S["holder"])
	upper.add_child(_plain("Held by the " + _holder.trim_prefix("The "), "Campaign map", "label", GS.TEXT))
	if H["map_trial"]:   # issue 1175: the issue 1050 trial label shows only while the trial is on
		var trial_status := _sheet_words("Test map package on", 17, GS.TEXT2)
		trial_status.name = "MapTrialStatus"
		upper.add_child(trial_status)
	var cond_t := _condition_line(S)
	if cond_t != "":   # D2: "This sector: <effect>"; the condition's name and full rule are in the tooltip
		var eff := cond_t.substr(cond_t.find(": ") + 2) if cond_t.find(": ") >= 0 else cond_t
		var cond_words := "This sector: " + eff if ("This sector: " + eff).length() <= 52 else cond_t
		upper.add_child(gap(2))
		upper.add_child(_condition_chip(_plain(cond_words, "Campaign map", "condition", GS.TEXT2), str(S["cond_n"]) + ": " + str(S["cond_d"])))
	v.add_child(head); v.add_child(gap(14))
	# YOUR FLEET: a recessed well; hidden it keeps only its header (and the count)
	var hidden := _fleet_hidden_pref()
	var fw = PanelContainer.new(); fw.name = "FleetBlock"; fw.mouse_filter = Control.MOUSE_FILTER_STOP
	# folded it is one short bar: the quiet UTILITY well, whose corners fit that height (the IDENTITY frame needs 72 px)
	if hidden: fw.add_theme_stylebox_override("panel", Frames.well(k, 14, 8)); Frames.framed(fw, Frames.T3.UTILITY)
	else: fw.add_theme_stylebox_override("panel", Frames.panel(k)); Frames.framed(fw)
	var fv = vbox(6); fv.mouse_filter = Control.MOUSE_FILTER_IGNORE; fw.add_child(fv)
	var fh = row0(10)
	var ft = _plain("YOUR FLEET" + (" (%d)" % fleet.size() if hidden else ""), "Campaign map", "title", GS.TEXT, GS.sheet_name(), "heading")
	ft.size_flags_horizontal = Control.SIZE_EXPAND_FILL; ft.vertical_alignment = VERTICAL_ALIGNMENT_CENTER; fh.add_child(ft)
	var pend = View.promotion_waiting(C)
	var fleet_tip = "Captains, perks, refits, spare hold, and faction map action."
	if map3d != null and map3d.intel != null:
		var fc = map3d.intel.fleet_condition()
		if fc["hurt"]:
			var repairs = map3d.intel.all_paths().any(func(path): return map3d.intel.path_stats(path)["repair_before_boss"])
			fleet_tip += "\nFleet hull at %d%%. " % int(round(fc["avg"] * 100)) + ("Plan a repair stop before the flagship." if repairs else "No repair stop remains before the flagship.")
	var refit = tbtn("Promote" if pend else "Refits", 17, 30, func(): C.act("fleetScreen", ""), _wrap_words(("Promote captains and refit. " if pend else "Fleet and refits. ") + fleet_tip))
	refit.name = "FleetRefits"; refit.size_flags_vertical = Control.SIZE_SHRINK_CENTER; fh.add_child(refit)
	var fleet_scroll_ref := [null]
	var hide_b = Button.new(); hide_b.name = "HideFleet"; hide_b.text = "Show Fleet" if hidden else "Hide Fleet"
	Frames.small_button(hide_b, k, GS.sheet_body(), 17); hide_b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hide_b.tooltip_text = "Show your ships here." if hidden else "Fold the fleet away for more map. The game remembers your choice."
	var on_hide := func():   # the choice saves on the click; the kit's shutter on the rows is presentation only
		var fold := not fleet_hidden
		_store_fleet_hidden(fold)
		if fold and is_instance_valid(fleet_scroll_ref[0]):
			var tw = Frames.leave(fleet_scroll_ref[0], k)
			if tw != null:
				tw.finished.connect(_show_pick_now); return   # a rebuild meanwhile already draws it folded
		_show_pick_now()
	hide_b.pressed.connect(on_hide); Kit.wire_sound(hide_b, "quiet")
	fh.add_child(hide_b); fv.add_child(fh)
	var list = vbox(0); list.size_flags_horizontal = Control.SIZE_EXPAND_FILL; list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Issue 4054 A6: one shared figures column (at least "888 / 888"), so every hull bar starts at the same x. Measured
	# as the two runs _baseline_row draws (each rounded up), so no row's own figures come out a pixel wider.
	var fig_w := _hull_fig_w("888", "888")
	for ship in fleet:
		fig_w = maxf(fig_w, _hull_fig_w(C.hull_text(ship["hp"]), C.hull_text(ship["max_hp"])))
	for ship in fleet: list.add_child(_fleet_line(ship, FLEET_RH, fig_w))
	var fleet_scroll = ScrollContainer.new(); fleet_scroll.name = "FleetScroll"; fleet_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	fleet_scroll.custom_minimum_size.y = px(FLEET_RH * mini(7, fleet.size())); fleet_scroll.add_child(list)
	fleet_scroll.visible = not hidden
	fleet_scroll_ref[0] = fleet_scroll
	fv.add_child(fleet_scroll)
	v.add_child(fw)
	# open map between the fleet and the routes
	var open = Control.new(); open.name = "OpenMap"; open.size_flags_vertical = Control.SIZE_EXPAND_FILL; open.mouse_filter = Control.MOUSE_FILTER_IGNORE
	open.custom_minimum_size.y = px(12); v.add_child(open)
	_hunter_strip = _hunter_block(N, cw)[0] if _hunter_matters(N) else null
	if _hunter_strip != null: v.add_child(_hunter_strip); v.add_child(gap(10))
	# the route list, anchored lower left
	var rh = row0(8); rh.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var next_l = _plain("NEXT JUMP", "Campaign map", "label", Frames.ASH, GS.sheet_medium(), "label")
	next_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL; next_l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER; rh.add_child(next_l)
	next_l.tooltip_text = _wrap_words(CampaignTips.MAP_MORE); next_l.mouse_filter = Control.MOUSE_FILTER_PASS   # issue 4012 (R177): the map card's longer words
	# Issue 4054 B5: a quiet warning shape on the NEXT JUMP head when a hurt fleet's picked way has no repair stop before
	# the flagship; the sentence is its hover. The look-ahead lines themselves stay hidden (4030 R3).
	var jump_warn := Frames.mark(k, &"")
	jump_warn.name = "JumpWarn"; jump_warn.visible = false; jump_warn.modulate.a = 0.8
	jump_warn.mouse_filter = Control.MOUSE_FILTER_PASS
	rh.add_child(jump_warn)
	_look_ui["jump_warn"] = jump_warn
	var det = tbtn("Route details", 17, 28, _open_overlay.bind("route")); rh.add_child(det)
	det.name = "RouteDetails"
	var sc = ScrollContainer.new(); sc.name = "OrdersScroll"; sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.mouse_filter = Control.MOUSE_FILTER_PASS
	var routes_v = vbox(8); routes_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL; routes_v.mouse_filter = Control.MOUSE_FILTER_IGNORE; sc.add_child(routes_v)
	_rows.clear()
	for r in _routes: routes_v.add_child(_route_row(r))
	var rb = PanelContainer.new(); rb.name = "RouteBlock"; rb.mouse_filter = Control.MOUSE_FILTER_STOP
	rb.add_theme_stylebox_override("panel", Frames.panel(k)); Frames.framed(rb)
	var rv = vbox(8); rv.mouse_filter = Control.MOUSE_FILTER_IGNORE; rb.add_child(rv)
	# Issue 4030 R3 (Ryan: stop over-explaining): NEXT JUMP holds the jump options and JUMP TO only. The look-ahead lines
	# (Ahead N fights, Met this sector, No repair before boss, the hunt clock) stay built for the map's hover links but
	# hidden; their sentences are the Route details button's hover, and the route overlay keeps the full figures.
	_look_ui["details"] = det
	var look := padded(_lookahead_strip(), 6); look.name = "LookAheadHost"; look.visible = false
	rv.add_child(rh); rv.add_child(sc); rv.add_child(look); rv.add_child(_jump_button())
	v.add_child(rb)
	# Routes first: the route scroll shows every row when it can; the fleet then scrolls in whole rows in the space left.
	var host := Control.new()
	# The fit reads its nodes through one Dictionary: a deferred fit that lands after the column was rebuilt finds them
	# freed and returns, instead of calling a lambda whose captured nodes are gone.
	var n := {"v": v, "host": host, "routes_v": routes_v, "rb": rb, "fw": fw, "open": open, "sc": sc, "fleet_scroll": fleet_scroll}
	var fit = func():
		for key in n:
			if not is_instance_valid(n[key]): return
		# The room comes from the screen (the host), never from the column's own size, so a column that outgrows the
		# screen cannot feed its growth back into the next fit (a deferred loop that never settles).
		if n.host.size.y <= 0: return
		var avail_h = n.host.size.y - px(64)
		var want_routes = n.routes_v.get_combined_minimum_size().y
		var fixed = 0.0
		for child in n.v.get_children():
			if child != n.rb and child != n.fw and child != n.open: fixed += child.get_combined_minimum_size().y
		var rb_rest = n.rb.get_combined_minimum_size().y - n.sc.custom_minimum_size.y
		var fw_rest = n.fw.get_combined_minimum_size().y - (n.fleet_scroll.custom_minimum_size.y if n.fleet_scroll.visible else 0.0)
		var room = avail_h - fixed - rb_rest - fw_rest - px(12)
		var lines = 0
		if not hidden and fleet.size() > 0:
			lines = clampi(int(floor((room - want_routes) / px(FLEET_RH))), mini(3, fleet.size()), mini(7, fleet.size()))
			if absf(n.fleet_scroll.custom_minimum_size.y - px(FLEET_RH * lines)) > 0.5: n.fleet_scroll.custom_minimum_size.y = px(FLEET_RH * lines)
		var want_sc = minf(want_routes, maxf(px(96), room - px(FLEET_RH * lines)))
		if absf(n.sc.custom_minimum_size.y - want_sc) > 0.5: n.sc.custom_minimum_size.y = want_sc
	routes_v.minimum_size_changed.connect(func(): fit.call_deferred())
	host.resized.connect(func(): fit.call_deferred())
	fit.call_deferred()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host.add_child(col)
	var hover := RowHover.new()
	hover.column = col
	hover.gap = px(12)
	host.add_child(hover)
	_row_tips = T3.tooltip_group(host, func() -> Rect2: return hover.get_global_rect() if hover.visible else Rect2(), k)
	for line in list.get_children(): _wire_row_card(hover, line)
	for row in _rows: _wire_row_card(hover, row["btn"], _preview_route.bind(row["id"]), _unpreview_route.bind(row["id"]))
	# Enter motion once per map page arrival (a new pick rebuilds the column without it); none under Reduce Motion.
	var ek := str(H["sector"]) + "|" + str(H["jump"]) + "|" + View.here_name(C)
	if ek != _col_entered_key and not _reduce_motion():
		_col_entered_key = ek
		var blocks := [fw, rb]   # the header is unframed (no card) and simply appears
		var play_enter := func():
			await get_tree().process_frame
			for blk_n in blocks:
				if is_instance_valid(blk_n): Frames.enter(blk_n, k)
		v.ready.connect(play_enter, CONNECT_ONE_SHOT)
	else: _col_entered_key = ek
	return host

const FLEET_RH := 40.0
const ROUTE_RH := 88.0

func _objective_line(r: Dictionary) -> String:
	var short = {"Engagement": "Cut enemy strength to 35% CP or less.", "Ambush": "Break the fleets closing in from both sides (35% CP or less).", "Hold the station": "Keep enemies off the station through round 6.", "Hunt": "Destroy their flagship before round 6 ends.", "Intercept": "Destroy the required transports before they reach the red edge.", "Breakthrough": "Get your ships onto the east edge (green hexes), or break their fleet.", "Relay": "Hold the relay unopposed for 3 rounds, or break their fleet.", "Decapitation": "Destroy their flagship to scatter the fleet.", "Sector flagship": "Beat the command ship to end the sector."}
	var be := str(r.get("boss_enc", ""))
	if be != "":   # Keep the rolled encounter name, but only the command ship's death wins.
		return be + ": destroy the command ship to win."
	var N = View.hunter_read(C) if r.get("hunter", false) else null
	var beh: Dictionary = C.hunterBeh(N) if N != null else {}
	if C.jt(beh.get("noFlee")) or C.jt(beh.get("revive")):   # issue 4513: rules.gd hunterNoRout, this Hunter's fleet never breaks
		var last := {"Engagement": "Destroy every enemy ship.", "Ambush": "Destroy every enemy ship. They close in from both sides.", "Breakthrough": "Reach the east edge (green hexes), or destroy every enemy ship.", "Relay": "Hold the relay alone for 3 rounds, or destroy every enemy ship."}
		if last.has(r["name"]): return "This Hunter fights to the last ship. " + str(last[r["name"]])
	return str(short.get(r["name"], str(r["objective"]).split(". ")[0].trim_suffix(".") + ".")) if r["objective"] != "" else ""

# A route row's two short lines (D2): what it is and how risky, then what it pays. All words come from View.stop and the
# map's own danger estimate (map_intel.gd).
func route_fight_line(r: Dictionary) -> String:
	var dg: Dictionary = r.get("danger", {})
	if r.get("hunter", false):
		var t = "Hunter fight, then the stop" if r["kind"] in ["shipyard", "drydock", "event"] else ("Hunter flagship rematch" if r["kind"] == "boss" else "Hunter meeting")
		return t + ((" · " + str(dg["band"])) if not dg.is_empty() else "")
	if not r["fight"]: return str(r["kind_word"]) + " · No fight"
	return str(r["kind_word"]) + ((" · " + str(dg["band"])) if not dg.is_empty() else "")
func route_reward_line(r: Dictionary) -> String:
	var offer := View.salvage_offer_line(r)   # issue 4049 Package 3A: an elite's previewed pair names the salvage
	if offer != "": return offer
	var reward := str(r["reward"])
	if reward != "": return "Reward: " + reward
	if r["kind"] == "event": return "Reward unknown"
	var note := str(r.get("note", ""))
	return note.substr(0, 1).to_upper() + note.substr(1) if note != "" else ""

func _route_row(r: Dictionary) -> Control:
	var on = r["id"] == picked
	var id = str(r["id"])
	var b = Button.new(); b.name = "Route" + str(r["num"]); b.focus_mode = Control.FOCUS_ALL; b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	Frames.wire_row(b, k)
	b.add_theme_stylebox_override("focus", GS.focus_ring(k))
	Frames.bevel(b, k)
	# issue 4012: its stop pointed at on the map lights the row with the kit's own hover well (under the picked bar)
	b.draw.connect(func():
		if lit_route == id and not b.is_hovered(): b.draw_style_box(b.get_theme_stylebox("hover"), Rect2(Vector2.ZERO, b.size)))
	if on: Frames.picked_bar(b, k)
	var h = row0(14); b.add_child(h); h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.offset_left = px(18); h.offset_right = -px(12); h.offset_top = px(8); h.offset_bottom = -px(8)
	var numw = _plain(str(r["num"]), "Campaign map", "number", GS.TEXT if on else Frames.ASH, font_num_b, "display")
	numw.custom_minimum_size.x = px(30); numw.vertical_alignment = VERTICAL_ALIGNMENT_CENTER; numw.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	h.add_child(numw); h.add_child(Frames.divider(k, ROUTE_RH - 30))
	var tv = vbox(0); tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL; tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tv.alignment = BoxContainer.ALIGNMENT_CENTER; h.add_child(tv)
	var name_row = row0(8)
	var title = _plain(str(r["name"]).to_upper(), "Campaign map", "title", GS.TEXT, GS.sheet_name(), "heading")
	title.autowrap_mode = TextServer.AUTOWRAP_OFF; title.clip_text = true; title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL; name_row.add_child(title)
	if r.get("hunter", false):   # the Hunter's small red diamond, the same mark the map puts over his stop
		var dm = Control.new(); dm.name = "HunterMark"; dm.custom_minimum_size = Vector2(px(14), px(14)); dm.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dm.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dm.draw.connect(func(): GS.diamond(dm, dm.size * 0.5, px(6), GS.HUNTER)); name_row.add_child(dm)
	tv.add_child(name_row)
	var fl_row = row0(10)
	var fl = _plain(route_fight_line(r), "Campaign map", "warning" if r.get("hunter", false) else "fight", GS.HUNTER if r.get("hunter", false) else GS.TEXT2)
	fl.autowrap_mode = TextServer.AUTOWRAP_OFF; fl.clip_text = true; fl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	fl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; fl_row.add_child(fl)
	var dg: Dictionary = r.get("danger", {})
	if r["fight"] and not dg.is_empty():
		var pips = GS.sheet_pips(k, float(dg["level"]), GS.TEXT, 8); pips.size_flags_vertical = Control.SIZE_SHRINK_CENTER; fl_row.add_child(pips)
	tv.add_child(fl_row)
	for rw_t in [route_reward_line(r), r.get("core_hint", "")]:
		if rw_t == "": continue
		# Issue 4338: use the "route detail" text role (120 chars, 3 lines, same 18 px body size) so wrapped two-piece
		# elite salvage offers and core hints satisfy plain_screen_check without ellipsis clipping.
		var rw = _plain(rw_t, "Campaign map", "route detail", GS.TEXT2)
		rw.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rw.clip_text = false
		rw.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		rw.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tv.add_child(rw)
	var sync_row_h := func() -> void:
		if not is_instance_valid(b) or not is_instance_valid(tv): return
		var need := maxf(px(ROUTE_RH), tv.get_combined_minimum_size().y + px(16))
		if absf(b.custom_minimum_size.y - need) > 0.5: b.custom_minimum_size.y = need
	sync_row_h.call()
	tv.minimum_size_changed.connect(sync_row_h)
	b.pressed.connect(func():
		map3d.clear_keyboard_preview()
		pick_route(id))
	# issue 4012: pointing at or focusing a row lights its stop, lane and ways on on the map; leaving lets go (read only).
	# The pointer's half is wired with the row's card (_wire_row_card).
	b.focus_entered.connect(_preview_route.bind(id)); b.focus_exited.connect(_unpreview_route.bind(id))
	Kit.wire_sound(b, "quiet")
	b.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			_route_click_id = id
			_route_click_rect = b.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, b.size)
		elif e is InputEventKey and e.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			b.accept_event()
			if e.pressed and not e.echo: _confirm_map_jump(id))   # issue 3000 (UX03): Enter jumps to the focused route
	var row_tip := str(r["what"]) + ". " + _detail_text(r)
	var boss_only := bool(C.hunterBossOnly(View.hunter_read(C)))
	if r.get("hunter", false):
		row_tip += " Hunter flagship rematch (confirmed)." if boss_only else " Hunter meeting (1 per sector)."
	else:
		var la = _lookahead(id)
		if la is Dictionary and bool(la.get("hunter_ahead", false)):
			var h_node = C.findNode(str(la.get("hunter_node_id", "")))
			if View.hunter_node_certainty(C, h_node) == "certain":
				row_tip += " Hunter flagship rematch confirmed ahead." if boss_only else " Hunter meeting confirmed ahead (1 per sector)."
			else:
				row_tip += " Possible Hunter flagship rematch ahead." if boss_only else " Possible Hunter intercept ahead (1 per sector)."
	b.tooltip_text = _wrap_words(row_tip)
	_rows.append({"id": id, "btn": b, "num": numw})
	return b
# Issue 4663: a row's hover words on the shared card. The row's own preview starts at once; the card keeps the column's
# clock in place of its own timer, so sweeping down the rows reads them one after another.
func _wire_row_card(hover: RowHover, row: Control, preview := Callable(), unpreview := Callable()) -> void:
	var words := row.tooltip_text
	row.tooltip_text = ""
	var arm := func():
		hover._start(row, words)
		hover._timer.stop()
		if preview.is_valid(): preview.call()
	var open := func():
		hover.set_process(true)
		hover._process(0.0)   # placed and shown on this frame
	_row_tips.add(row, open, hover._stop.bind(row), arm, unpreview)
# Issue 4012 (Wave 2C, D2 Option B): two-way hover between a route row and its stop on the map.
func _preview_route(id: String) -> void:
	_set_lit(id)
	if map3d != null and map3d.has_method("preview_route"): map3d.preview_route(id)
func _unpreview_route(id: String) -> void:
	if lit_route != id: return
	_set_lit("")
	if map3d != null and map3d.has_method("preview_route"): map3d.preview_route("")
# the map's pointer moved onto (or off) a stop: its row lights when it is a next jump
func map_hot_changed(h: String) -> void:
	if is_instance_valid(_row_tips) and _row_tips.is_holding():   # the pointer is crossing the map to a row's open card
		if h == "": return
		_row_tips.dismiss()   # it met a stop on the way, and that stop has a card of its own
	_set_lit(h if route_num(h) > 0 else "")
func _set_lit(id: String) -> void:
	if id == lit_route: return
	lit_route = id
	for row in _rows:
		if is_instance_valid(row["btn"]): row["btn"].queue_redraw()
	_update_lookahead()

# The look-ahead lines under the routes: the route pointed at (its row or its stop on the map), else the picked one. Two
# lines, kept short so the route rows still fit at 130 percent. Ahead: the safest way on, and for a hurt fleet the kit's
# warning and No repair before boss when no way on passes a repair stop (the O mark when one does). Hunter: a filled
# diamond (he meets you there) or a hollow one (where he meets you further on), the hunt clock now, after the jump and
# full, the kit's delta when it rises and its warning when the jump arms his strike. The lines never come and go on hover
# (the column would move under the pointer): only their words and marks change. Their sentences are their hovers (R177).
func _lookahead(id: String) -> Dictionary:
	if id == "" or map3d == null or map3d.intel == null: return {}
	if not _look_cache.has(id): _look_cache[id] = map3d.intel.lookahead(id)
	return _look_cache[id]
func _look_word(text: String, col: Color, f: Font = null) -> Label:
	var l := Label.new(); l.text = text; l.add_theme_font_override("font", f if f != null else GS.sheet_body())
	l.add_theme_font_size_override("font_size", px(17)); l.add_theme_color_override("font_color", col)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER; l.autowrap_mode = TextServer.AUTOWRAP_OFF; l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l
func _look_line(nm: String) -> HBoxContainer:
	var h := row0(8); h.name = nm; h.mouse_filter = Control.MOUSE_FILTER_PASS; h.custom_minimum_size.y = px(22)
	return h
func _lookahead_strip() -> Control:
	var v := vbox(3); v.name = "LookAhead"; v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_look_ui["box"] = v
	var route := _look_line("LookRoute")
	route.add_child(_look_word("Ahead", Frames.ASH, GS.sheet_medium()))
	var rw := _look_word("", GS.TEXT); rw.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rw.clip_text = true; rw.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	route.add_child(rw); v.add_child(route)
	_look_ui["route"] = route; _look_ui["route_words"] = rw
	var fc: Dictionary = map3d.intel.fleet_condition() if map3d != null and map3d.intel != null else {}
	if fc.get("hurt", false):   # the fleet's state, not the hover's: the mark is there for the whole column
		var rep := _look_line("LookRepair")
		var rm := Frames.mark(k); var rwds := _look_word("", GS.TEXT)
		rep.add_child(rm); rep.add_child(rwds); route.add_child(rep)
		_look_ui["repair"] = rep; _look_ui["repair_mark"] = rm; _look_ui["repair_words"] = rwds
	var N = View.hunter(C)
	if not N.is_empty() and not N["dead"] and not _look_ui.has("hunt"): v.add_child(_look_hunt_line())   # else it is in his strip
	_update_lookahead()
	return v
# The Hunter line: in his strip when the column shows it (it is that strip's clock row), else under the routes.
func _look_hunt_line() -> HBoxContainer:
	var hunt := _look_line("LookHunt")
	var parts := {"mark": Frames.mark(k), "word": _look_word("", GS.TEXT), "now": _look_word("", GS.TEXT, font_num),
		"arrow": Frames.mark(k, &"arrow"), "after": _look_word("", GS.TEXT, font_num), "max": _look_word("", GS.TEXT2, font_num),
		"up": Frames.mark(k), "warn": Frames.mark(k)}
	parts["word"].size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parts["word"].clip_text = true; parts["word"].text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	for key in ["mark", "word", "now", "arrow", "after", "max", "up", "warn"]:
		parts[key].name = "Look" + str(key).capitalize(); hunt.add_child(parts[key])
	_look_ui["hunt"] = hunt; _look_ui["hunt_parts"] = parts
	return hunt
func _stop_name(id: String) -> String:
	var n = C.findNode(id)
	return str(View.stop(C, n)["name"]) if n != null else ""
func _plural(n: float, one: String, many := "") -> String:
	return "%s %s" % [C.numstr(n), one if int(n) == 1 else (many if many != "" else one + "s")]
func _update_lookahead() -> void:
	if _look_ui.is_empty() or not is_instance_valid(_look_ui["box"]): return
	var id := lit_route if lit_route != "" else str(picked)
	var L := _lookahead(id)
	(_look_ui["box"] as Control).set_meta("look_id", id)
	var here := _stop_name(id)
	var shop := "Growth Cradle" if C._is_chorus() else "shipyard"
	# the way on
	var rw: Label = _look_ui["route_words"]; var route: Control = _look_ui["route"]
	if L.is_empty():
		rw.text = ""; route.tooltip_text = ""
	else:
		var r0: Dictionary = L["routes"][0]; var st: Dictionary = r0["st"]
		if (r0["path"] as Array).size() <= 1: rw.text = "Sector flagship"
		else:
			var bits: Array = [_plural(st["fights"], "fight")]
			if not (bool(L["warn_repair"]) and _look_ui.has("repair")): bits.append(_plural(st["repairs"], "repair"))   # the warning says it
			if int(st["fights"]) > 0: bits.append(str(st["worst_name"]))
			rw.text = " · ".join(PackedStringArray(bits))
		var tips: Array = []
		for way in L["routes"]:
			var w: Dictionary = way["st"]
			var then: Array = []
			for stop_id in (way["path"] as Array).slice(1): then.append(_stop_name(str(stop_id)))
			tips.append("%s way on from %s: %s%s, %s, %s, worst %s.%s" % [way["name"], here, _plural(w["fights"], "fight"),
				(" (%d elite)" % int(w["elites"])) if int(w["elites"]) > 0 else "", _plural(w["repairs"], "repair stop"),
				_plural(w["shops"], shop), w["worst_name"], (" Then " + ", ".join(PackedStringArray(then)) + ".") if not then.is_empty() else ""])
		route.tooltip_text = _wrap_words("\n".join(PackedStringArray(tips)))
	# the Hunter and his clock
	if _look_ui.has("hunt"):
		var P: Dictionary = _look_ui["hunt_parts"]; var hunt: Control = _look_ui["hunt"]
		var nk := &""; var word := ""; var col: Color = GS.TEXT2
		var ahead_certain := false
		if not L.is_empty():
			if bool(L.get("hunter_ahead", false)):
				ahead_certain = View.hunter_node_certainty(C, C.findNode(str(L["hunter_node_id"]))) == "certain"
			if L["hunter_here"]: nk = &"hunter"; word = "Hunter here"; col = GS.HUNTER
			elif L["arms"]: nk = (&"hunter" if ahead_certain else &"hunter_hollow") if L["hunter_ahead"] else &""; word = "Strike armed"; col = GS.HUNTER
			elif L["hunter_ahead"]: nk = &"hunter" if ahead_certain else &"hunter_hollow"; word = "Hunter in %d jump%s" % [int(L["hunter_jumps"]), "" if int(L["hunter_jumps"]) == 1 else "s"]; col = GS.HUNTER
			elif not L["hunting"]: word = "Met this sector"
			else: word = "No meeting ahead"
		Frames.set_mark(P["mark"], nk)
		(P["word"] as Label).text = word; (P["word"] as Label).add_theme_color_override("font_color", col)
		var now := float(L.get("clock_now", 0.0)); var after := float(L.get("clock_after", now))
		(P["now"] as Label).text = C.numstr(now); (P["after"] as Label).text = C.numstr(after)
		(P["max"] as Label).text = "/ " + C.numstr(float(L.get("clock_max", 0.0)))
		Frames.set_mark(P["up"], &"up" if after > now else &"")
		Frames.set_mark(P["warn"], &"warn" if bool(L.get("arms", false)) else &"")
		hunt.set_meta("arms", bool(L.get("arms", false)))
		var tip: Array = []
		var boss_only := bool(C.hunterBossOnly(View.hunter_read(C)))
		if not L.is_empty():
			tip.append("Hunt clock %s of %s now, %s after %s." % [C.numstr(now), C.numstr(float(L["clock_max"])), C.numstr(after), here])
			if L["arms"]: tip.append("This jump fills the clock and arms his strike: your next fight is his.")
			if L["hunter_here"]:
				if boss_only:
					tip.append("The Hunter waits at %s for a flagship rematch (filled diamond: certain now)." % here)
				else:
					tip.append("The Hunter meets you at %s (filled diamond: certain now)." % here)
			elif L["hunter_ahead"]:
				var h_mark := "filled diamond" if ahead_certain else "hollow diamond"
				if boss_only:
					tip.append("The Hunter waits at %s for a flagship rematch, jump %d on the safest way (%s)." % [_stop_name(str(L["hunter_node_id"])), int(L["hunter_jumps"]), h_mark])
				else:
					tip.append("The Hunter meets you at %s, jump %d on the safest way, if you win on (%s)." % [_stop_name(str(L["hunter_node_id"])), int(L["hunter_jumps"]), h_mark])
		var NN = View.hunter(C)
		if not NN.is_empty() and NN["strike"]: tip.append("Strike incoming: his fleet is coming, and your next fight is his.")
		if boss_only:
			tip.append("This revived Hunter waits in the Sector 3 flagship fight. The clock does not bring this rematch forward.")
		else:
			tip.append(CampaignTips.CLOCK_MORE)
		hunt.tooltip_text = _wrap_words(" ".join(PackedStringArray(tip)))
	# a hurt fleet and the repair before the flagship
	if _look_ui.has("repair"):
		var warn := bool(L.get("warn_repair", false))
		Frames.set_mark(_look_ui["repair_mark"], &"warn" if warn else &"full")
		(_look_ui["repair_words"] as Label).text = Map3D.NO_REPAIR if warn else ""   # a way with a repair stop: the O mark alone
		(_look_ui["repair_words"] as Label).visible = warn
		var fc: Dictionary = L.get("fleet", {})
		var hull := "Fleet hull at %d%%, weakest ship at %d%%." % [int(round(float(fc.get("avg", 0.0)) * 100.0)), int(round(float(fc.get("low", 0.0)) * 100.0))]
		(_look_ui["repair"] as Control).set_meta("warn", warn)
		(_look_ui["repair"] as Control).tooltip_text = _wrap_words((REPAIR_MORE + " " + hull) if warn else (hull + " A way on from %s passes a repair stop before the flagship." % here))
		var jw = _look_ui.get("jump_warn")
		if jw is Control and is_instance_valid(jw):
			Frames.set_mark(jw, &"warn" if warn else &"")
			(jw as Control).visible = warn
			(jw as Control).tooltip_text = _wrap_words(Map3D.NO_REPAIR + ". " + REPAIR_MORE + " " + hull) if warn else ""
	_details_tip()


# Issue 4030 R3: the hidden look-ahead lines' sentences, gathered on the Route details button's hover: the ways on, the
# repair warning for a hurt fleet, and the Hunter's clock when his own strip is not showing it.
func _details_tip() -> void:
	var det = _look_ui.get("details")
	if det == null or not is_instance_valid(det): return
	var parts := PackedStringArray()
	for key in ["route", "repair", "hunt"]:
		var line = _look_ui.get(key)
		if line == null or not is_instance_valid(line): continue
		if key == "hunt" and not (_look_ui["box"] as Control).is_ancestor_of(line): continue   # his strip shows the clock
		var tip := str((line as Control).tooltip_text)
		if tip != "": parts.append(tip)
	var text := "\n\n".join(parts) if not parts.is_empty() else "Open the route details for the picked stop."
	det.tooltip_text = text
	var btn = (det.get_meta("button") if det.has_meta("button") else null)
	if btn is Control and is_instance_valid(btn):
		(btn as Control).tooltip_text = text
const REPAIR_MORE := "Your fleet is hurt and this way has no repair stop before the flagship."

# the detail under the list for the picked route: the objective, the enemy's archetype, a modifier, the board, the estimate
func _route_fields(r: Dictionary) -> PackedStringArray:
	var parts: Array = []
	if r["objective"] != "": parts.append(r["objective"])
	if r["arch"] != "": parts.append(r["arch"] + ": " + r["arch_d"])
	if r["mod"] != "": parts.append(r["mod"] + ": " + r["mod_d"])
	var where: Array = []
	if r["shape"] != "": where.append(r["shape"] + " board")
	if r["place"] != "": where.append("at " + ("an " if r["place"].substr(0, 1) in ["a", "e", "i", "o", "u"] else "a ") + r["place"])
	if where.size() > 0: parts.append(", ".join(PackedStringArray(where)).substr(0, 1).to_upper() + ", ".join(PackedStringArray(where)).substr(1) + ".")
	if r.has("core_hint"): parts.append(r["core_hint"] + ".")
	var offer := View.salvage_offer_line(r)   # issue 4049 Package 3A: once in the details (the route row has its own line)
	if offer != "": parts.append(offer + ".")
	var dg: Dictionary = r.get("danger", {})
	if r["fight"] and not dg.is_empty():
		var t = "%s (estimate), about %d%% of your fleet's strength" % [dg["band"], int(round(dg["ratio"] * 100.0))]
		var wy: Array = dg.get("why", [])
		if not wy.is_empty():
			var ps: Array = []
			for w in wy: ps.append("%s %s%d%%" % [w[0], "+" if w[1] >= 1.0 else "", int(round((w[1] - 1.0) * 100.0))])
			t += " (includes " + ", ".join(PackedStringArray(ps)) + ")"
		parts.append(t + ".")
	return PackedStringArray(parts)


func _detail_text(r: Dictionary) -> String:
	return " ".join(_route_fields(r))


func _route_details() -> Control:
	var v := vbox(12)
	for r in _routes:
		if r["id"] != picked: continue
		v.add_child(_over_head("Route details", GS.TEXT2, str(r["name"])))
		var body := vbox(8)
		Kit.append_text(body, _objective_line(r), "Campaign map", "objective", k)
		for field in _route_fields(r):
			Kit.append_text(body, field, "Campaign map", "route detail", k)
		var reward := str(r["reward"])
		if reward.is_empty():
			reward = "Unknown" if r["kind"] == "event" else ("Repairs" if r["kind"] == "drydock" else ("Growth Cradle access" if C._is_chorus() else "Shipyard access"))
		Kit.append_text(body, "Pays " + reward, "Campaign map", "reward", k)
		if map3d.intel != null:
			var _shop_w := "Growth Cradle" if C._is_chorus() else "shipyard"
			for way in map3d.intel.routes_through(picked):
				var stats: Dictionary = way["st"]
				Kit.append_text(body, "%s way on: %d fight%s, %d repair stop%s, %d %s%s. Worst: %s." % [
					way["name"], stats["fights"], "" if stats["fights"] == 1 else "s",
					stats["repairs"], "" if stats["repairs"] == 1 else "s",
					stats["shops"], _shop_w, "" if stats["shops"] == 1 else "s", stats["worst_name"]], "Campaign map", "detail", k)
				for stop_id in way["path"].slice(1):
					var stop = C.findNode(stop_id)
					if stop != null:
						Kit.append_text(body, "Then " + str(View.stop(C, stop)["name"]), "Campaign map", "detail", k)
		v.add_child(_over_scroll(body))
		break
	return v
func _jump_button() -> Button:
	var cur = {}
	for r in _routes:
		if r["id"] == picked: cur = r
	var b = Button.new(); b.name = "JumpAction"; b.custom_minimum_size.y = px(56); b.focus_mode = Control.FOCUS_ALL; b.set_meta("finish", true)
	# The go action: the Tier 3 kit's filled ember button (R585 one button language, D2), with its own focus ring.
	Frames.T3.go(b, k, 22)
	var ink: Color = GS.ON_EMBER; var ink_off: Color = GS.TEXT3
	b.disabled = not _can_jump()
	GS.button_pointer(b)
	var h = row0(12); b.add_child(h); h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); h.offset_left = px(32); h.offset_right = -px(32)
	var text = "JUMPING WHEN READY" if map3d != null and map3d._queued_jump else "JUMP TO " + str(cur.get("name", "")).to_upper()
	_jump_lbl = _plain(text, "Campaign map", "title", ink, GS.sheet_name(), "display")
	_jump_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_jump_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_jump_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_jump_lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
	h.add_child(_jump_lbl)
	b.tooltip_text = "Jump (Enter or Space)"
	var lbl: Label = _jump_lbl
	# Issue 4317: one line, as large as the button's real width allows. It is measured from the live layout and again when the
	# words change (map3d.fly_to queues a Jump).
	var full := lbl.get_theme_font_size("font_size")
	var fit := func():
		var room: float = b.size.x - h.offset_left + h.offset_right
		var fs := full
		while fs > px(UiScale.MIN_TEXT) and ceilf(GS.sheet_name().get_string_size(lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x) > room: fs -= 1
		if lbl.get_theme_font_size("font_size") != fs: lbl.add_theme_font_size_override("font_size", fs)
	b.resized.connect(fit); lbl.minimum_size_changed.connect(fit)
	var paint := func():
		var want: Color = ink_off if b.disabled else ink
		if lbl.get_theme_color("font_color") != want: lbl.add_theme_color_override("font_color", want)
	paint.call(); b.draw.connect(paint)
	b.pressed.connect(_jump); _jump_btn = b
	Kit.wire_sound(b, "primary")
	return b
func route_num(id: String) -> int:   # the number a next jump wears in the list and on the map (0: not a next jump)
	for r in _routes:
		if r["id"] == id: return int(r["num"])
	return 0
# pick a next jump (a row click, its number key, or its stop on the map): the row lights, the button names it
func pick_route(id: String) -> void:
	# issue 1559 item 24: the fleet is already flying to its pick; a new pick would relight a route it is not taking
	if map3d != null and bool(map3d.get("_flying")): return
	# item 25: with the Dossier or the Map key open, a route on the rail still works: it shuts the slide-over first
	if _overlay != "": _close_overlay()
	# Issue 4328: the next Enter flies the route just picked, never the button that had the keyboard before it.
	var held := get_viewport().gui_get_focus_owner()
	if RewardPick.enter_is_spoken_for(get_viewport()) and not _rows.any(func(r): return r["id"] == id and r["btn"] == held): held.release_focus()
	if id == picked or not _routes.any(func(r): return r["id"] == id): return
	# A new pick is only a selection: it cancels a Jump queued under the loading cover, so the player confirms again (issue 1448).
	if map3d != null and map3d.has_method("cancel_queued_jump"): map3d.cancel_queued_jump()
	picked = id; _show_pick()
func _show_pick() -> void:
	if not _rail_pending and is_instance_valid(_rail_host):
		_rail_pending = true; call_deferred("_rebuild_rail")
func _rebuild_rail() -> void:
	_rail_pending = false
	if not is_instance_valid(_rail_host) or C.page.get("kind") != "map": return
	var focus = get_viewport().gui_get_focus_owner(); var restore = ""
	for r in _rows:
		if r["btn"] == focus: restore = r["id"]
	var scrolls := {}
	for scroll_name in ["OrdersScroll", "FleetScroll"]:
		var sc := _rail_host.find_child(scroll_name, true, false) as ScrollContainer
		if sc != null: scrolls[scroll_name] = sc.scroll_vertical
	if is_instance_valid(_row_tips): _row_tips.dismiss()
	for child in _rail_host.get_children(): _rail_host.remove_child(child); child.queue_free()
	var rail := _briefing_column()
	_rail_host.add_child(rail)
	if restore != "":
		for r in _rows:
			if r["id"] == restore: r["btn"].grab_focus()
	# The scrollbars know their new limits after the containers have laid out.
	# The rail is held weakly: a second rebuild before the next frame frees it, and a lambda capturing it directly errors.
	var rail_ref := weakref(rail)
	get_tree().process_frame.connect(func():
		var live = rail_ref.get_ref()
		if live == null or live.is_queued_for_deletion() or live.get_parent() != _rail_host: return
		for scroll_name in scrolls:
			var sc := (live as Node).find_child(scroll_name, true, false) as ScrollContainer
			if sc != null: sc.scroll_vertical = scrolls[scroll_name], CONNECT_ONE_SHOT)

func _can_jump() -> bool:
	var route := _find(_acts, "enterNode", picked)
	return picked != "" and C.modal_d == null and not route.is_empty() and route[2] == 1

# Issue 2463: Enter or Space under the "Preparing the sector" cover, which owns the keyboard, queues the Jump as the map's own
# Enter would (issue 1448): only on the map page with no offer or slide-over open.
func cover_confirm() -> void:
	if C == null or C.page.get("kind") != "map" or C.modal_d != null or _overlay != "" or not is_same(C.modal_d, _shown_modal): return
	_confirm_map_jump()

# route_id: the route row that had the keyboard when Enter or Space was pressed. It becomes the pick first, so the
# Jump goes where the focus is, not to the route picked before (issue 3000, Astra UX03).
func _confirm_map_jump(route_id := "") -> void:
	if route_id != "" and route_id != picked:
		pick_route(route_id)
		if picked != route_id: return   # the pick was refused (the fleet is already flying): no Jump to the old pick
	if not _can_jump(): return
	Kit.play("ui_confirm")
	_jump()

func _jump() -> void:
	if not _can_jump(): return
	LoadClock.click("campaign")   # issue 3010: the map's Jump starts the clock (off unless VS_LOAD_CLOCK is set)
	if _overlay != "": _close_overlay()   # issue 1559 item 25: Jump on the rail works with a slide-over open
	if map3d != null and map3d.visible and not map3d.backdrop: map3d.fly_to(picked)   # the fleet flies the route, then the campaign enters the stop
	else: C.act("enterNode", picked)
# The Hunter block: [control, its height at 1080]
# Issue 3809: the Hunter in the column only when he matters (_hunter_matters): one compact recessed strip with his red bar,
# his name, the hunt clock and the Dossier.
func _hunter_block(N: Dictionary, cw: float) -> Array:
	var p = PanelContainer.new(); p.name = "HunterStrip"; p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.add_theme_stylebox_override("panel", Frames.well(k, 14, 8)); Frames.bevel(p, k, true)
	var h = row0(12); p.add_child(h)
	var bar = ColorRect.new(); bar.color = GS.HUNTER; bar.custom_minimum_size = Vector2(px(3), 0); bar.mouse_filter = Control.MOUSE_FILTER_IGNORE; h.add_child(bar)
	var tv = vbox(0); tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL; tv.mouse_filter = Control.MOUSE_FILTER_IGNORE; h.add_child(tv)
	var hd = row0(8); hd.add_child(_sheet_words("Hunter", 17, GS.HUNTER, true))
	var nm = _sheet_words(str(N["full"]), 17, GS.TEXT, true); nm.autowrap_mode = TextServer.AUTOWRAP_OFF; nm.clip_text = true
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS; nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL; hd.add_child(nm)
	# issue 4012: the clock's pips sit in the header row; the clock row is the look-ahead's Hunter line (the clock now,
	# after the jump pointed at or picked, and full; Strike incoming and the clock's rules are its hover, R177)
	var pips = GS.sheet_pips(k, float(N["clock"]), GS.HUNTER, 10); pips.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pips.tooltip_text = "Hunt clock %s of %s" % [C.numstr(N["clock"]), C.numstr(N["clock_max"])]; pips.mouse_filter = Control.MOUSE_FILTER_PASS
	hd.add_child(pips)
	hd.add_child(tbtn("Dossier", 17, 24, func(): _open_overlay("dossier"))); tv.add_child(hd)
	tv.add_child(_look_hunt_line())
	return [p, p.get_combined_minimum_size().y / k]

# One fleet row (D2): the ship's silhouette, its name, a thin hull bar and the hull figures.
func _fleet_line(s: Dictionary, rh: float, fig_w := 0.0) -> Control:
	var h = hbox(12); h.mouse_filter = Control.MOUSE_FILTER_STOP; h.custom_minimum_size.y = px(rh)
	var sil_w := 44.0
	var tex: Texture2D = Kit.silhouette(str(s.get("hull_code", "")))
	var sil = TextureRect.new(); sil.custom_minimum_size = Vector2(px(sil_w), px(rh - 12)); sil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; sil.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED; sil.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sil.texture = tex; sil.self_modulate = Color(GS.TEXT, 0.85)
	if s["flagship"]:
		# A backed command diamond stays distinct even on a bright silhouette.
		var crest := Control.new()
		crest.name = "FlagshipCrest"
		crest.mouse_filter = Control.MOUSE_FILTER_IGNORE
		crest.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		crest.draw.connect(func():
			var at := crest.size * 0.5 if tex == null else Vector2(px(9), px(9))
			GS.diamond(crest, at, px(9), GS.INK)
			GS.diamond(crest, at, px(7), GS.MAP_EMBER)
			GS.diamond(crest, at, px(3), GS.INK))
		sil.add_child(crest)
	h.add_child(sil)
	var hw := _hull_fig_w(C.hull_text(s["hp"]), C.hull_text(s["max_hp"]))
	var nm = _plain(str(s["name"]).to_upper(), "Campaign map", "title", GS.TEXT, GS.sheet_name(), "heading")
	nm.name = "FleetName"
	# Issue 4299: a long name takes a smaller size, then two lines in the same row; only a name too long even for that trims.
	var name_w: float = px(COL_W - COL_PAD * 2.0 - 44.0 - sil_w - 64.0 - 36.0 - 10.0) - maxf(hw, fig_w)
	var whole := 0
	for size in [24, 22, 20]:
		if whole == 0 and GS.sheet_name().get_string_size(nm.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px(size)).x <= name_w: whole = px(size)
	nm.autowrap_mode = TextServer.AUTOWRAP_OFF if whole > 0 else TextServer.AUTOWRAP_WORD_SMART
	if whole == 0:
		nm.add_theme_constant_override("line_spacing", -px(4))
		for size in [19, 18, 17]:
			var line_h := GS.sheet_name().get_height(px(size))
			var two := GS.sheet_name().get_multiline_string_size(nm.text, HORIZONTAL_ALIGNMENT_LEFT, name_w, px(size)).y
			if whole == 0 and two <= line_h * 2.0 + 0.5 and (line_h * 2.0 - px(4) <= px(rh) or size == 17): whole = px(size)
		if whole == 0: whole = px(17); nm.max_lines_visible = 2; nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	nm.add_theme_font_size_override("font_size", whole)
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL; nm.vertical_alignment = VERTICAL_ALIGNMENT_CENTER; h.add_child(nm)
	var bar: Control = Frames.hull_bar(k, float(s["frac"]), 64, 6)
	bar.name = "FleetHullBar"
	h.add_child(bar)
	var figures = _baseline_row([[C.hull_text(s["hp"]), font_num, 17, (HULL_LOW if float(s["frac"]) < 0.35 else HULL) if float(s["frac"]) < 0.999 else GS.TEXT], [" / " + C.hull_text(s["max_hp"]), font_num, 17, GS.TEXT2]], rh, true)
	figures.custom_minimum_size.x = maxf(figures.custom_minimum_size.x, maxf(hw, fig_w))
	figures.name = "HullFigures"
	figures.size_flags_vertical = Control.SIZE_SHRINK_CENTER; h.add_child(figures)
	var ftip: String = s["name"] + ", " + s["cls"] + " Mk " + s["mk"] + ("  (flagship)" if s["flagship"] else "") + "\n" + s["captain"] + ("\nPromotion ready" if s["promotion"] else "")
	if not s["wing_honors"].is_empty(): ftip += "\n" + s["wing_honors"]
	h.tooltip_text = _wrap_words(ftip)
	return h

# Issue 4054 A6: the width of a fleet row's hull figures ("hp / max") as _baseline_row lays them out: two runs, each
# rounded up, so a shared column measured this way is never a pixel narrower than one row's own figures.
func _hull_fig_w(hp: String, max_hp: String) -> float:
	var fs := px(17)
	return ceilf(font_num.get_string_size(hp, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x) \
		+ ceilf(font_num.get_string_size(" / " + max_hp, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)

# The purchase now lives at the top of Fleet and refits. It still calls the campaign's unchanged factionVerb action.
func _action_line(FA: Dictionary) -> Control:
	var v = vbox(6)
	v.add_child(lbl(FA["n"], 22, BONE, font_semi)); v.add_child(lbl(FA["d"], 18, BONE2))
	var b = Button.new(); b.focus_mode = Control.FOCUS_ALL; b.disabled = not C.verbCanUse()
	b.text = "Used this sector" if FA["used"] else str(FA["cost"])
	b.pressed.connect(func(): C.act("factionVerb", "")); v.add_child(b)
	return v

# ---------------- the two slide-overs: the Dossier and the Map key ----------------
func _open_overlay(which: String) -> void:
	if _overlay == "" and is_instance_valid(_map_overlay_host):
		_map_focus_key = ModalFocus.focus_key(get_viewport().gui_get_focus_owner())
	_overlay = which
	if is_instance_valid(_map_overlay_host): _show_map_overlay()
	if teaching != null: teaching.set_context(true)
func _close_overlay() -> void:
	if _overlay == "": return
	_overlay = ""
	_show_map_overlay()
	if teaching != null: teaching.set_context(false)
	_restore_map_opener.call_deferred()


func _restore_map_opener() -> void:
	await get_tree().process_frame
	if _overlay != "" or ModalFocus.covered(self): return
	var opener := ModalFocus.find_focus_key(page_box, _map_focus_key)
	_map_focus_key = ""
	if opener != null: opener.grab_focus()


func _show_map_overlay() -> void:
	if not is_instance_valid(_map_overlay_host): return
	if is_instance_valid(_map_overlay_panel):
		_map_overlay_panel.hide()
		_map_overlay_panel.queue_free()
		_map_overlay_panel = null
	match _overlay:
		"dossier": _map_overlay_panel = _slide_over(_dossier(), COL_W)
		"key": _map_overlay_panel = _slide_over(_map_key(), -1.0)
		"route": _map_overlay_panel = _slide_over(_route_details(), COL_W)
	if _map_overlay_panel != null: _map_overlay_host.add_child(_map_overlay_panel)
# A slide-over: a flat panel the height of the screen (beside the column when left_at >= 0, at the right edge otherwise)
# and a shade over the rest of the chart. Click the shade, Back or Done, or press Esc to return.
func _slide_over(body: Control, left_at: float) -> Control:
	var host = Control.new(); host.set_anchors_preset(Control.PRESET_FULL_RECT); host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shade = ColorRect.new(); shade.color = GS.SHADE; shade.set_anchors_preset(Control.PRESET_FULL_RECT); shade.mouse_filter = Control.MOUSE_FILTER_STOP
	if _overlay != "route": shade.offset_left = px(COL_W)
	shade.mouse_force_pass_scroll_events = false
	shade.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT: _close_overlay())
	host.add_child(shade)
	var p := PanelContainer.new()
	T3.frame(p, T3.UTILITY, k)
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.anchor_bottom = 1.0
	var available := get_viewport().get_visible_rect().size.x
	var drawer_width := minf(px(OVER_W), available)
	if left_at >= 0.0 and px(left_at) + drawer_width <= available:
		p.offset_left = px(left_at); p.offset_right = p.offset_left + drawer_width
	else: p.anchor_left = 1.0; p.anchor_right = 1.0; p.offset_left = -drawer_width; p.offset_right = 0
	var frame := p.get_theme_stylebox("panel")
	frame.content_margin_left = px(COL_PAD)
	frame.content_margin_right = px(COL_PAD)
	frame.content_margin_top = px(40)
	frame.content_margin_bottom = px(32)
	var column := vbox(12)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(body)
	column.add_child(_drawer_footer(_close_overlay))
	p.add_child(column)
	host.add_child(p)
	p.mouse_force_pass_scroll_events = false
	ModalFocus.attach(p)
	T3.enter_drawer(p, k, _reduce_motion())
	return host
func _over_head(kicker: String, kicker_col: Color, title: String) -> Control:
	var v = VBoxContainer.new(); v.add_theme_constant_override("separation", 0)
	var h = row0(0); h.add_child(tl(kicker, 17, 24, kicker_col, GS.sheet_medium())); h.add_child(spacer())
	v.add_child(h); v.add_child(gap(8))
	v.add_child(_sheet_name(title, 32, OVER_W - COL_PAD * 2) if kicker == "Hunter" else _sheet_words(title, 28, GS.TEXT, true))
	return v
func _over_text(bb: String, size: float = 17, col: Color = GS.TEXT2) -> RichTextLabel:
	var r = rich(c(bb, col).replace("[b]", "[b][color=" + hexs(GS.TEXT) + "]").replace("[/b]", "[/color][/b]"), size)
	r.add_theme_font_override("normal_font", GS.sheet_body()); r.add_theme_font_override("bold_font", GS.sheet_medium())
	r.add_theme_constant_override("line_separation", px(3)); r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r
func _over_scroll(v: VBoxContainer) -> ScrollContainer:
	var sc = ScrollContainer.new(); sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL; sc.add_child(v); return sc
# The Dossier: everything the old long Hunter block said (strengths, the patient or cruel text, the clock, the meeting rule,
# comeback, weaknesses, adaptations, lessons, earlier hunters), unchanged in wording, from View.hunter_dossier.
func _dossier() -> Control:
	var N = View.hunter(C); var v = VBoxContainer.new(); v.add_theme_constant_override("separation", 0)
	if N.is_empty(): v.add_child(_over_head("Hunter", GS.HUNTER, "No hunter")); return v
	v.add_child(_over_head("Hunter", GS.HUNTER, N["full"])); v.add_child(gap(16))
	var top = row0(20); var tex = hunter_portrait()
	if tex != null:
		var tr = TextureRect.new(); tr.texture = tex; tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE; tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.custom_minimum_size = Vector2(px(120), px(120)); tr.size_flags_vertical = Control.SIZE_SHRINK_BEGIN; top.add_child(tr)
	var tv = VBoxContainer.new(); tv.add_theme_constant_override("separation", 0); tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL; top.add_child(tv)
	tv.add_child(tl(N["fac_name"] + ((", scarred %dx" % N["scars"]) if N["scars"] > 0 else ""), 17, 24, GS.TEXT, GS.sheet_medium(), true))
	if N["persona_n"] != "": tv.add_child(para(N["persona_n"] + ": " + N["persona_d"], 17, 24, GS.TEXT2, OVER_W - COL_PAD * 2.0 - (140.0 if tex != null else 0.0), 3)[0])
	if not N["dead"]:
		tv.add_child(gap(8)); var cl = row0(10)
		cl.add_child(tl("Hunt clock", 17, 24, GS.TEXT2)); cl.add_child(GS.pips(k, float(N["clock"]), GS.HUNTER, 16.0, 6.0, 3.0, int(N["clock_max"])))
		cl.add_child(_baseline_row([[C.numstr(N["clock"]), font_num, 17, GS.TEXT], [0], ["/" + C.numstr(N["clock_max"]), font_num, 17, GS.TEXT2]], 24)); tv.add_child(cl)
	v.add_child(top); v.add_child(gap(24)); v.add_child(GS.rule(k)); v.add_child(gap(16))
	var body = VBoxContainer.new(); body.add_theme_constant_override("separation", px(12))
	for ln in View.hunter_dossier(C):
		match ln[0]:
			"head": body.add_child(gap(4)); body.add_child(tl(str(ln[1]), 17, 24, GS.TEXT2, GS.sheet_medium()))
			"warn": body.add_child(_over_text(esc(ln[1]), 17, GS.TEXT))
			_: body.add_child(_over_text(_bb_safe(ln[1])))
	v.add_child(_over_scroll(body))
	return v
func _bb_safe(t: String) -> String:   # the view marks names with [b]; every other bracket in the words is escaped
	return esc(t).replace("[lb]b]", "[b]").replace("[lb]/b]", "[/b]")
# The Map key: what the marks mean, the danger pips, this sector (rival raiders, cores in range, Heat), your run (admiral,
# flagship aspect, protocols, salvage, the hold, the faction action), the controls, and the two switches the header used to
# carry (Map detail, Tips).
func _map_key() -> Control:
	var S = View.sector_notes(C); var RN = View.run_notes(C); var FA = View.faction_action(C)
	var v = VBoxContainer.new(); v.add_theme_constant_override("separation", 0)
	v.add_child(_over_head("Sector map", GS.TEXT2, "Map key")); v.add_child(gap(16)); v.add_child(GS.rule(k)); v.add_child(gap(16))
	var body = VBoxContainer.new(); body.add_theme_constant_override("separation", px(8))
	var head = func(t: String): body.add_child(gap(8)); body.add_child(tl(t, 17, 24, GS.TEXT2, GS.sheet_medium()))
	var HH = View.header(C)
	var region = _region_key(HH["region"])
	if C.REGIONS.has(region):
		var place = row0(12); place.add_child(GS.region_emblem(region, k, _region_tip(region))); place.add_child(tl(C.REGIONS[region]["n"], 22, 40, GS.TEXT, GS.sheet_medium())); body.add_child(place)
		body.add_child(_over_text("Battles take place among " + _region_places(C.REGIONS[region]["route"]) + ".", 17))
	body.add_child(tl("On the map", 17, 24, GS.TEXT2, GS.sheet_medium()))
	body.add_child(_key_mark("marker", "Your next jumps, numbered as in the route list. The filled ivory one is picked."))
	body.add_child(_key_mark("ember", "A route you can fly now."))
	body.add_child(_key_mark("pale", "Every other route. Fainter: cut off. Flown routes are hidden."))
	body.add_child(_key_mark("hunter", "Hunter meeting (confirmed). Point at it for his callout."))
	body.add_child(_key_mark("hunter_hollow", "Possible Hunter intercept (1 meeting per sector). Hollow marks downstream or projected stops."))
	var NK = View.hunter(C)
	if not NK.is_empty():   # issue 3809: the column shows the Hunter only when he matters; his Dossier is always here
		var nrow = row0(12); nrow.add_child(tl("Hunter: " + str(NK["full"]), 17, 28, GS.HUNTER, GS.sheet_medium(), true))
		nrow.add_child(tbtn("Dossier", 17, 28, func(): _open_overlay("dossier"))); body.add_child(nrow)
	body.add_child(_over_text("Stops further on are smaller and darker. Point at any stop for its card.", 17))
	head.call("Stops")
	var _ch_map: bool = C._is_chorus()
	for icon_kind in GS.STOP_ICONS:
		var _ic_lbl: String = View.CHORUS_STOPS.get(icon_kind, GS.STOP_ICONS[icon_kind]) if _ch_map else GS.STOP_ICONS[icon_kind]
		var icon_row = row0(8); icon_row.add_child(GS.stop_key(icon_kind, k)); icon_row.add_child(tl(_ic_lbl, 17, 26, GS.TEXT))
		body.add_child(icon_row)
	var LEG = {"battle": "a fight, pays its reward", "elite": "veteran fleet, drops " + term("relic"), "shipyard": "grow, regrow, evolve" if _ch_map else "buy, repair, upgrade", "drydock": View.CHORUS_DOCK_NOTE if _ch_map else View.KIND_NOTE["drydock"], "event": "anything can happen", "boss": "ends the sector"}
	var st: Array = []
	for kk in C.NODE_INFO.keys():
		var _stop_nm: String = View.CHORUS_STOPS.get(kk, C.NODE_INFO[kk]["n"]) if _ch_map else C.NODE_INFO[kk]["n"]
		st.append("[b]" + esc(_stop_nm) + "[/b] " + esc(LEG.get(kk, "")))
	body.add_child(_over_text(". ".join(PackedStringArray(st)) + ".", 17))
	head.call("Danger against your fleet now")
	var dr = vbox(8)
	for i in 4:
		var it = row0(8); it.add_child(GS.pips(k, float(i + 1))); it.add_child(tl(Map3D.Intel.BANDS[i][1], 17, 24, GS.TEXT)); dr.add_child(it)
	body.add_child(dr)
	body.add_child(_over_text("An estimate of the enemy's strength against the fleet you have now.", 17))
	head.call("This sector")
	body.add_child(_over_text("[b]" + esc(S["holder"]) + "[/b] hold it. " + esc(S["holder_blurb"]), 17))
	if S["cond_n"] != "": body.add_child(_over_text("[b]" + esc(S["cond_n"]) + "[/b] " + esc(S["cond_d"]), 17))
	var sector: int = HH["sector"]
	if sector == 1: Kit.append_text(body, ROUTE_TEACHING, "Sector intro", "briefing", k)
	if is_same(_sector_detail_run, C.RUN) and _sector_detail_number == sector:
		for line in _sector_extra: Kit.append_text(body, line, "Sector intro", "voice", k)
	elif _story() != null:
		Kit.append_text(body, _story().sector_line(C.RUN), "Sector intro", "voice", k)
	if S["rivals"].size() > 0: body.add_child(_over_text("[b]Rival raiders[/b] " + esc(", ".join(PackedStringArray(S["rivals"]))) + ". About one ordinary fight in five comes from a rival outside the sector's main enemy, marked on its row and card.", 17))
	var cs: Array = []
	for p in S["cores"]:
		var prog: String = (C.numstr(p["sync"]) + "/" + C.numstr(p["next_at"])) if p.get("next_at") != null else C.numstr(p["sync"])
		cs.append(esc(p["short"]) + " (" + esc(str(p.get("tier_name", "Listening"))) + " " + prog + ")")
	body.add_child(_over_text("[b]" + term("patrons", true) + " in range[/b] " + ", ".join(PackedStringArray(cs)) + ". Win at a stop carrying a " + term("patron") + "'s " + term("sigil") + " and that " + term("patron") + " offers a " + term("boon") + ".", 17))
	for p in S["cores"]:
		if p["hint"] != "": body.add_child(_over_text("[b]" + esc(p["short"]) + "[/b]  " + esc(p["hint"]), 17))
	if S["heat"].size() > 0:
		var hs: Array = []
		for hh in S["heat"]: hs.append("[b]" + esc(hh["n"]) + "[/b] " + esc(str(hh["d"]).trim_suffix(".")))
		body.add_child(_over_text("[b]Threat " + C.numstr(S["heat_level"]) + "[/b] " + ", ".join(PackedStringArray(hs)) + ".", 17))
	head.call("Your run")
	var A = RN["admiral"]
	body.add_child(_over_text("[b]" + esc(_admiral_title(A["id"])) + "[/b] (" + esc(A["doc"].to_lower()) + "). Sector " + HH["sector_roman"] + " of III, " + str(HH["fights"]) + " fight" + ("" if HH["fights"] == 1 else "s") + " won this run.", 17))
	if not RN["aspect"].is_empty(): body.add_child(_over_text("[b]Flagship " + esc(RN["aspect"]["ship"]) + ": " + esc(RN["aspect"]["n"]) + "[/b] " + esc(RN["aspect"]["d"]), 17))
	if not FA.is_empty(): body.add_child(_over_text("[b]Faction action: " + esc(FA["n"]) + "[/b] " + esc(FA["d"]) + " " + esc("Used this sector." if FA["used"] else FA["cost"] + "."), 17))
	if RN["eaten"] != "": body.add_child(_over_text("[b]Eaten core[/b] " + esc(RN["eaten"]), 17))
	if RN["boons"].size() > 0:
		for b in RN["boons"]: body.add_child(_over_text("[b]" + esc(b["n"]) + "[/b] " + esc(b["tier"]) + ". " + esc(b["d"]), 17))
	else: body.add_child(_over_text("[b]" + term("boons", true) + "[/b] None yet. Win at a stop carrying a " + term("patron") + "'s " + term("sigil") + " to earn one.", 17))
	if RN["relics"].size() > 0:
		for r in RN["relics"]: body.add_child(_over_text("[b]" + esc(r["n"]) + "[/b] " + esc(r["d"]), 17))
	else: body.add_child(_over_text("[b]" + term("relics", true) + "[/b] None yet. Elite fleets and flagships carry it.", 17))
	if RN["hold"] > 0: body.add_child(_over_text(str(RN["hold"]) + " refit" + ("s" if RN["hold"] > 1 else "") + " in the hold.", 17))
	var controls := Dialog.fold(body, "Controls", "Help", k)
	var bindings := _help_bindings()
	_help_keys(controls, bindings, _help_topics(bindings)["Keys"])
	head.call("Settings")
	var sr = row0(32)
	sr.add_child(tbtn("Map detail: " + ("High" if map_quality != "low" else "Low"), 17, 24, func(): set_map_quality("low" if map_quality != "low" else "high"),
		"High draws the full star system. Low draws fewer stars, clouds and debris\nfor a smoother map on slower machines."))
	sr.add_child(tbtn("Tips: " + ("off" if CampaignTips.is_off() else "on"), 17, 24, _toggle_tips, "Teaching tips on the campaign screens."))
	body.add_child(sr)
	v.add_child(_over_scroll(body))
	return v
func _region_places(route: Array) -> String:
	var places := PackedStringArray(); var names = {"graveyard": "wreck fields", "belt": "asteroid belts", "storm": "ion storms", "station": "stations", "planet": "planets"}
	for stop in route:
		if not places.has(names[stop]): places.append(names[stop])
	return ", ".join(places)
func _region_tip(region: String) -> String:   # what the emblem beside the region's name stands for
	return _wrap_words("%s: battles take place among %s." % [C.REGIONS[region]["n"], _region_places(C.REGIONS[region]["route"])]) if C.REGIONS.has(region) else ""
func _region_key(region_name: String) -> String:
	for key in C.REGIONS:
		if C.REGIONS[key]["n"] == region_name: return key
	return ""
func _toggle_tips() -> void:
	teaching.toggle(); _dirty = true
func _key_mark(kind: String, text: String) -> Control:   # one row of the key: the mark as the map draws it, then what it means
	var h = row0(16)
	var m = Control.new(); m.custom_minimum_size = Vector2(px(40), px(34)); m.mouse_filter = Control.MOUSE_FILTER_IGNORE; m.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	m.draw.connect(func():
		var ctr = m.size * 0.5
		if kind == "marker": Frames.marker(m, ctr, k, "1", font_num_b, true)
		elif kind == "ember": m.draw_line(Vector2(0, ctr.y), Vector2(m.size.x, ctr.y), GS.MAP_EMBER, max(2.0, px(2.5)), false)
		elif kind == "pale": m.draw_line(Vector2(0, ctr.y), Vector2(m.size.x, ctr.y), Color(GS.TEXT, GS.PALE), max(1.0, px(1)), false)
		elif kind == "hunter_hollow": Frames.hunter_diamond(m, ctr, px(9), false, k)   # issue 4054 B5: as the map draws it
		else: GS.diamond(m, ctr, px(5), GS.HUNTER))
	h.add_child(m)
	var p = para(text, 17, 24, GS.TEXT2, OVER_W - COL_PAD * 2.0 - 56.0, 2); p[0].size_flags_vertical = Control.SIZE_SHRINK_CENTER; h.add_child(p[0])
	return h
func _reward_label(rw) -> String: return View.reward_label(C, rw)
# The Hunter face (godot/portraits, R42): his stored portrait id (nem_<faction>_<1..6>) with one overlay per scar he carries, framed red-black.
# The run stores how each scar was made (scarKinds: fled, big, cut, flay, melt, dark, blast, tidal); this maps them onto the portrait set's
# overlays his faction can take (burn for blasts and melts, the faction's own kinds for the rest). Presentation only, no random draws.
# He is read through the view (C.hunterRead): drawing his face never resolves or creates him.
const SCAR_BURN := ["big", "melt", "blast", "fled"]
var _hunter_key := ""
var _hunter_tex: Texture2D = null
func hunter_portrait() -> Texture2D:
	var N = View.hunter_read(C) if C != null and C.RUN != null else null
	if not C.jt(N) or not ResourceLoader.exists("res://portraits/portraits.gd"): return null
	var idx = 1
	var pid = str(N.get("portrait", ""))
	if pid.begins_with("nem_") and pid.get_slice("_", pid.get_slice_count("_") - 1).is_valid_int(): idx = int(pid.get_slice("_", pid.get_slice_count("_") - 1))
	else:   # an older run without a stored portrait: one picked from his name
		var h = 0
		for ch in str(N["name"]).to_utf8_buffer(): h = (h * 31 + ch) % 1000003
		idx = 1 + h % 6
	var Pt = load("res://portraits/portraits.gd")
	var sc = Pt._scars().get("kinds", {})
	var own = []
	for k in ["eye", "cyber", "carapace", "porcelain", "machine"]:
		if sc.get(k, []).has(FactionIds.stem(N["fac"])): own.append(k)
	var causes = N.get("scarKinds") if N.get("scarKinds") is Array else []
	if causes.is_empty():
		for i in range(int(C.z0(N.get("scars")))): causes.append("blast")
	var scars = []; var j = 0
	for cs in causes:
		if cs in SCAR_BURN or own.is_empty(): scars.append("burn")
		else:
			scars.append(own[j % own.size()]); j += 1
	var key = str(N["fac"]) + ":" + str(idx) + ":" + ",".join(PackedStringArray(scars))
	if key != _hunter_key:
		_hunter_key = key; _hunter_tex = Pt.hunter(str(N["fac"]), idx, scars)
		if _hunter_tex == null: _hunter_tex = Crest.faction_texture(str(N["fac"]))   # the portraits helper's faction crest
		if _hunter_tex == null: _hunter_tex = _fac_crest(Pt, str(N["fac"]))   # pools held back (Ithar, Deathless until the new looks are signed off): his faction's crest
	return _hunter_tex
func _fac_crest(Pt, fac: String) -> Texture2D:   # the crest of the first admiral of a faction (there are no faction crests of their own)
	for id in C.ADMIRALS:
		if str(C.ADMIRALS[id].get("fac", "")) == fac:
			var t = Pt.crest(str(id))
			if t != null: return t
	return null

# ---------------- ship cards, fleet, shipyard ----------------
const FleetManifest = preload("res://ui/campaign/fleet_manifest.gd")
var fleet_manifest: Control
var fleet_state := {"uid": "", "mode": "", "held": {}}
var _fleet_run = null
func _fleet(d: Dictionary) -> Control:
	if not is_same(_fleet_run, C.RUN):
		_fleet_run = C.RUN; fleet_state = {"uid": "", "mode": "", "held": {}}
	fleet_manifest = FleetManifest.new(); fleet_manifest.setup(self, d, fleet_state)
	return fleet_manifest
# Issue 1449: a "Full specs" link under a shipyard card opens the full specification (FleetManifest.spec_lines) in place.
# Open drawers are UI state only (no campaign action), so the card stays short until the player asks.
var spec_open := {}
# Stats here and in Full specs come from the same derived ship.
func _hull_facts(hull: Dictionary, hp, shields, speed) -> String:
	var points = hull["cp"]
	return "%s command point%s. Hull %s, shields %s, speed %s." % [
		C.numstr(points), "" if float(points) == 1.0 else "s", C.hull_text(hp), C.numstr(shields), C.numstr(speed)]


func _hull_summary(parent: VBoxContainer, ship: Dictionary, key: String) -> void:
	var captain := str(ship["cap"].get("full_name", ""))
	parent.add_child(_plain("Captain: " + ("Fresh on purchase" if captain == "" else captain), "Shipyard summary", "captain", BONE2))
	_spec_drawer(parent, ship, key)
func _spec_drawer(parent: VBoxContainer, ship: Dictionary, key: String) -> void:
	var open: bool = spec_open.get(key, false)
	var b = Button.new(); b.text = ("Hide specs" if open else "Full specs") + "  " + ("▴" if open else "▾"); b.flat = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT; b.focus_mode = Control.FOCUS_ALL
	Kit.set_text_role(b, "Full specs", "action", k)
	b.add_theme_color_override("font_color", BLUE); b.add_theme_color_override("font_hover_color", BONE)
	b.set_meta("spec_key", key)
	parent.add_child(b)
	var box = vbox(3); box.visible = open; parent.add_child(box)
	b.pressed.connect(func():
		spec_open[key] = not spec_open.get(key, false); box.visible = spec_open[key]
		b.text = ("Hide specs" if box.visible else "Full specs") + "  " + ("▴" if box.visible else "▾"))
	FleetManifest.append_specs(box, C, ship, k, true)
func _preview_row(rows: Array, stat_key: String) -> Dictionary:
	for row in rows:
		if row["stat_key"] == stat_key: return row
	return {}

func _yard_repair_label(rows: Array, currency_suffix: String) -> String:
	var hull := _preview_row(rows, "hull")
	var max_hull := _preview_row(rows, "max_hull")
	var verb := "Regrow" if C._is_chorus() else "Repair"
	if hull.is_empty() or max_hull.is_empty(): return verb
	var missing: float = max_hull["old"] - hull["old"]
	if missing <= 0.0: return "Fully regrown" if C._is_chorus() else "Fully repaired"
	var points: float = hull["delta"]
	# issue 3352 run 4: whole hull points as the hull readout shows them (a 217.8 hull read "Repair 2.19999999999 for 2")
	var shown_missing: int = maxi(1, int(C.hull_text(max_hull["old"])) - int(C.hull_text(hull["old"])))
	var partial: String = C.hull_text(points) + " of " if points > 0.0 and points < missing else ""
	return verb + " " + partial + str(shown_missing) + " for " + C.numstr(hull["cost"]) + currency_suffix

const Shipyard := preload("res://ui/campaign/shipyard.gd")
var _yard_run = null
var _yard_state := {}

func _shipyard() -> Control:
	if not is_same(_yard_run, C.RUN):
		_yard_run = C.RUN
		_yard_state = {}
	var yard := Shipyard.new()
	yard.setup(self, _yard_state)
	_page_scroll = yard.market_scroll
	_yard_tip_dock = yard.tip_dock
	_yard_bar = yard.repair_all
	return yard

# ---------------- the battle page (stub battles; the game shell replaces it with the real battle) ----------------
func _battle_stub(d: Dictionary) -> Control:
	var cfg = d["cfg"]; var E = C.ENCOUNTERS.get(cfg.get("obj"), C.ENCOUNTERS["rout"])
	var cc = CenterContainer.new(); cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	var p = panel(GS.SHEET_HAIR, IRON, 24); p.custom_minimum_size.x = px(720); var v = vbox(10); p.add_child(v)
	var kind = "flagship battle" if cfg["kind"] == "boss" else (("elite " if cfg["kind"] == "elite" else "") + str(E["n"]).to_lower())
	v.add_child(lbl("Sector " + C.roman(C.RUN["sector"]) + ": " + kind + " against " + str(C.FACTIONS[cfg["fac"]]["n"]), 22, BONE, font_goth))
	v.add_child(lbl(("The sector flagship and its escort." if cfg["kind"] == "boss" else str(E["d"])), 17, BONE2))
	v.add_child(lbl("Test battle: the real battle scene plugs in here. Pick how this fight ends.", 17, BONE3))
	var row = flow(8)
	add(row, abtn("Win", "battle", "win", true)); add(row, abtn("Win, objective missed (half pay)", "battle", "partial")); add(row, abtn("Lose the fleet", "battle", "loss")); add(row, abtn("Retreat", "c3retreat"))
	v.add_child(row)
	cc.add_child(p); return cc

# ---------------- progression and help ----------------
func _legacy() -> Control:
	var v = vbox(12); var M = C.META; var st = M["stats"]
	# the heading beside the four numbers that carry between runs; wrap whole readouts when wide counters crowd narrow viewports
	var head := HFlowContainer.new()
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_theme_constant_override("h_separation", px(32))
	head.add_theme_constant_override("v_separation", px(10))
	v.add_child(head)
	var hcol = vbox(6); hcol.size_flags_horizontal = Control.SIZE_EXPAND_FILL; head.add_child(hcol)
	var title := _plain("PROGRESSION", "Progression", "title", BONE, Kit.head_font())
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	hcol.add_child(title)
	var rb = ColorRect.new(); rb.color = GS.MAP_EMBER; rb.custom_minimum_size = Vector2(px(72), maxi(2, px(3))); rb.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN; rb.mouse_filter = Control.MOUSE_FILTER_IGNORE; hcol.add_child(rb)
	for r in [["Runs launched", C.numstr(st["runs"]), BONE], ["Deepest sector", C.numstr(C.z0(st.get("best"))), BONE], ["Runs won", C.numstr(st["wins"]), BONE], ["Renown", C.numstr(C.z0(M.get("renown"))), GS.MAP_EMBER]]:
		var cell := MarginContainer.new()
		var readout := vbox(0)
		var figure := _plain(r[1], "Progression", "value", r[2], font_num_b)
		readout.add_child(figure)
		if r[0] == "Renown":   # a fixed five-digit column, so the head never moves while it counts
			figure.custom_minimum_size.x = ceilf(font_num_b.get_string_size("88888", HORIZONTAL_ALIGNMENT_LEFT, -1, figure.get_theme_font_size("font_size")).x)
			T3.roll(figure, _figures, "renown", float(C.z0(M.get("renown"))), C.numstr)
		var name_line := _plain(r[0], "Progression", "label", BONE2)
		name_line.autowrap_mode = TextServer.AUTOWRAP_OFF
		readout.add_child(name_line)
		cell.add_child(readout)
		head.add_child(cell)
	var tabs = flow(6)
	tabs.name = "ProgressionTabs"
	for t in [["variants", "Hull variants"], ["legacy", "Legacy"], ["mastery", "Admiral mastery"], ["favour", "Core sync"], ["heat", "Threat"], ["fallen", "Hall of the fallen"]]:
		if _find(_acts, "progTab", t[0]).is_empty(): continue
		var tt = t[0]
		var tb = Kit.tab_button(t[1], k, C.prog_tab == tt, GS.MAP_EMBER, func(): _campaign_action("progTab", tt))
		Kit.set_text_role(tb, "Progression", "heading", k, "action")
		press_tag(tb, "progTab", tt); tabs.add_child(tb)
	var stc = _story()
	if stc != null:   # story layer: the Career screen (records, medals, titles, history)
		tabs.add_child(Kit.tab_button("Career", k, false, GS.MAP_EMBER, func(): stc.open_career()))
	v.add_child(tabs)
	match C.prog_tab:
		"variants":
			v.add_child(_plain("Spend renown to unlock hull variants in your faction's shipyards.", "Progression", "lead", BONE2))
			var renown := Dialog.fold(v, "How renown works", "Progression", k)
			Kit.append_text(renown, "Renown comes from every run: battles, elites, flagships and sectors reached, plus 10% per Threat level.", "Progression", "detail", k)
			Kit.append_text(renown, "Earn 2 per win, 4 extra per elite, 15 extra per flagship, 1 per 4 kills, and 5 per sector reached after the first.", "Progression", "detail", k)
			Kit.append_text(renown, "A variant sits beside the standard hull whenever that hull is in stock.", "Progression", "detail", k)
			for f in C.favFirst():
				var vs = []
				for vid in C.HULL_VARIANTS.keys():
					if C.HULLS[C.HULL_VARIANTS[vid]["base"]].get("fac") == f: vs.append(vid)
				if vs.is_empty(): continue
				v.add_child(Kit.section(str(C.FACTIONS[f]["n"]), k))
				var cards = flow()
				for vid in vs:
					var hv = C.HULL_VARIANTS[vid]; var own: bool = C.variantOwned(vid); var t = C.HULLS[vid]   # playtest mode owns them all (issue 4299, B9)
					var cv = card(false, 320)   # its own words say it is owned; a ring of ember on each would point at nothing
					cv[1].add_child(_plain(hv["n"], "Progression", "card name", BONE, font_semi))
					cv[1].add_child(_plain("Variant of the " + str(C.HULLS[hv["base"]]["n"]), "Progression", "subtype", BONE3))
					var effect := str(hv["d"])
					var preview := Kit.role_preview(effect, "Progression", "effect", k)
					cv[1].add_child(preview)
					var specs := Kit.disclosure(cv[1], "Full specs", "Progression", k)
					Kit.append_text(specs, effect, "Progression", "detail", k)
					var base = C.HULLS[hv["base"]]
					for entry in [[t, "Variant"], [base, "Standard"]]:
						var hull: Dictionary = entry[0]
						specs.add_child(_plain(entry[1], "Progression", "label", BONE, font_semi))
						specs.add_child(_plain(_hull_facts(hull, hull["hp"], hull["sh"], hull["sp"]), "Progression", "stats", BONE2))
						for e in hull["w"]:
							specs.add_child(_plain("%s · %s" % [C.W_[e[0]]["n"], C.ARC_NAME.get(e[1], e[1])], "Full specs", "weapon", BONE2))
					if own: cv[1].add_child(lbl("In your shipyards", 18, VERD))
					elif C.jt(hv.get("arc")):
						var arc_name := str(C.FACTIONS[hv["arc"]]["n"])
						var arc_label := ("the " + arc_name.substr(4)) if arc_name.to_lower().begins_with("the ") else ("the " + arc_name)
						cv[1].add_child(lbl("Finish " + arc_label + " story to unlock", 17, BONE3))
					else: add(cv[1], abtn("Unlock for " + C.numstr(hv["cost"]) + " renown", "buyVariant", vid))
					cards.add_child(cv[0])
				v.add_child(cards)
		"legacy":   # R1 (PROG-2): lasting unlocks bought with renown (campaign.gd legacyScreen lists the buyLegacy buttons)
			v.add_child(rich(c("Spend renown on lasting advantages for every later run. ", BONE2) + c("You have " + C.numstr(C.z0(M.get("renown"))) + " renown.", BONE), 17))
			var lc = flow()
			for id in C.LEGACY.keys():
				var u = C.LEGACY[id]; var own = C.jt(M["unlocked"].get(id)); var lock = C.jt(u.get("req")) and not C.jt(M["unlocked"].get(u["req"]))
				var cv = card(false, 300)
				cv[1].add_child(_plain(u["n"], "Progression", "card name", BONE, font_semi))
				cv[1].add_child(_plain(u.get("group", ""), "Progression", "subtype", BONE3))
				_progression_effect(cv[1], u["d"])
				if own: cv[1].add_child(lbl("Unlocked", 18, VERD))
				elif lock: cv[1].add_child(lbl("Needs " + str(C.LEGACY[u["req"]]["n"]) + " first", 17, BONE3))
				else: add(cv[1], abtn("Unlock for " + C.numstr(u["cost"]) + " renown", "buyLegacy", id))
				lc.add_child(cv[0])
			v.add_child(lc)
		"mastery":
			v.add_child(lbl("Earn 1 XP per battle won, 2 per elite, 5 per flagship and 10 for victory. A combat defeat pays at least 2 XP.", 17, BONE2))
			var mc = flow()
			for i in range(1, C.MASTERY_PERKS.size()):
				var cv = card(false, 300)
				cv[1].add_child(_plain("Level " + str(i) + ": " + str(C.MASTERY_PERKS[i]["n"]), "Progression", "card name", BONE, font_semi))
				_progression_effect(cv[1], C.MASTERY_PERKS[i]["d"])
				cv[1].add_child(_plain(C.numstr(C.LINEAGE_XP[i]) + " mastery", "Progression", "label", BONE3))
				mc.add_child(cv[0])
			var cv_m = card(false, 300); cv_m[1].add_child(lbl("Capstone mastery", 19, BONE, font_semi)); cv_m[1].add_child(lbl(_capstone_steps_line(), 18, BONE2)); mc.add_child(cv_m[0])
			v.add_child(mc)
			for f in C.favFirst():
				v.add_child(Kit.section(str(C.FACTIONS[f]["n"]), k)); var ac = flow()
				for id in C.ADMIRALS.keys():
					if C.or_(C.ADMIRALS[id].get("fac"), "sunward") != f: continue
					var cv2 = card(false, 260); cv2[1].add_child(lbl(C.ADMIRALS[id]["n"], 19, BONE, font_semi)); cv2[1].add_child(lbl(C.ADMIRALS[id]["doc"], 17, BONE2)); cv2[1].add_child(_mastery_bar(id))
					if C.LINEAGE_TREES.has(id): add(cv2[1], abtn("View lineage tree", "lineage", id))
					ac.add_child(cv2[0])
				v.add_child(ac)
		"favour":
			v.add_child(lbl("Every protocol you take raises your sync with that core (rare protocols count double, epic triple).", 17, BONE2))
			var fc = flow()
			for i in range(1, C.FAVOUR_TIERS.size()):
				var cv = card(false, 300); cv[1].add_child(rich("[b]" + esc(C.FAVOUR_TIERS[i]["n"]) + "[/b] " + c(C.numstr(C.FAVOUR_TIERS[i]["at"]) + "+", BONE3), 19)); cv[1].add_child(lbl(C.FAVOUR_TIERS[i].get("d", ""), 18, BONE2)); fc.add_child(cv[0])
			v.add_child(fc)
			for p in C.PATRONS.keys():
				var P = C.PATRONS[p]; var f = C.favourOf(p); var t = C.favourTier(p); var nx = C.FAVOUR_TIERS[t + 1] if t + 1 < C.FAVOUR_TIERS.size() else null
				var r = hbox(); r.add_child(lbl(P["glyph"], 18, Color(P["col"]), font_semi, false)); r.add_child(rich("[b]" + esc(P["n"]) + "[/b]\n" + c(esc(P["theme"]), BONE3), 17))
				r.add_child(rich("[right][b]" + c(esc(C.FAVOUR_TIERS[t]["n"]), Color(P["col"])) + "[/b]\n" + c(C.numstr(f) + ((" / " + C.numstr(nx["at"])) if nx != null else ""), BONE3) + "[/right]", 17)); v.add_child(r)
		"heat":
			var heat_open = C.heatUnlocked()
			v.add_child(lbl("Threat is optional. Each level adds 10% renown. Leave it at zero for standard difficulty." if heat_open else "Finish a run in victory or defeat to unlock Threat.", 17, BONE2))
			var hc = flow()
			for kk in C.HEAT.keys():
				var cv = card(false, 300)
				cv[1].add_child(_plain(str(C.HEAT[kk]["n"]) + " · +" + C.numstr(C.HEAT[kk]["w"]), "Progression", "card name", BONE, font_semi))
				_progression_effect(cv[1], C.HEAT[kk]["d"])
				hc.add_child(cv[0])
			v.add_child(hc); v.add_child(Kit.section("Best Threat won", k))
			var bc = flow()
			for f in C.RUN_FACTIONS:
				var hb = float(C.z0(M["heatBest"].get(f))); var won = C.or_(st.get("wonFacs"), []).has(f)
				var cv = card(false, 220); cv[1].add_child(lbl(C.FACTIONS[f]["n"], 18, BONE, font_semi)); cv[1].add_child(lbl(("Threat " + C.numstr(hb)) if hb > 0 else ("Won at Threat 0" if won else "Not yet won"), 18, BONE if hb > 0 else BONE3)); bc.add_child(cv[0])
			v.add_child(bc)
		"fallen":
			var fallen = M["fallen"].slice(max(0, M["fallen"].size() - 40)); fallen.reverse()
			if fallen.is_empty(): v.add_child(lbl("No captain has died yet.", 17, BONE2))
			else:
				var fc2 = flow()
				for f in fallen:
					fc2.add_child(_fallen_card(f))
				v.add_child(fc2)
	return v   # Back sits in the page's fixed bar (_kit_page)


func _progression_effect(parent: Control, effect: String) -> void:
	# Effects that define the choice (especially Threat) stay whole. Longer
	# rules get small blocks rather than losing their last condition.
	Kit.append_text(parent, effect, "Progression", "effect", k)


func _fallen_card(entry: Dictionary) -> Control:
	var cap: Dictionary = entry["cap"]
	var cv := card(false, 320)
	var row := hbox(12)
	cv[1].add_child(row)
	var portrait := TextureRect.new()
	portrait.texture = CaptainFace.memorial(cap)
	portrait.custom_minimum_size = Vector2.ONE * px(60)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	portrait.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(portrait)
	var identity := vbox(2)
	identity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(identity)
	identity.add_child(lbl(str(cap["full_name"]), 19, BONE, font_semi))
	var call := str(cap.get("callsign", ""))
	if call != "":
		identity.add_child(lbl(call, 17, BONE2))
	var trait_line := str(cap.get("trait_line", ""))
	if trait_line != "":
		cv[1].add_child(lbl(trait_line, 17, BONE2))
	cv[1].add_child(lbl(C.rankName(cap) + ", " + str(entry.get("ship", "")), 17, BONE))
	cv[1].add_child(lbl(_fallen_loss_line(entry), 17, BONE2))
	return cv[0]


func _fallen_loss_line(entry: Dictionary) -> String:
	var record = entry.get("loss")
	if not record is Dictionary or not record.has("battle") or not record.has("round"):
		return "Lost in sector " + C.roman(entry.get("sector", 1))
	var line := "Battle %d, round %d" % [int(record["battle"]), int(record["round"])]
	var killer := str(record.get("killer_ship_name", ""))
	var weapon := str(record.get("weapon_name", ""))
	var hazard := str(record.get("hazard_name", ""))
	if killer != "":
		line += ". Lost to " + killer + (" with " + weapon if weapon != "" else "")
	elif hazard != "":
		line += ". Lost to " + hazard
	return line


const HELP := [
	["", "Embers of the Hollow Sun is a hex fleet-tactics roguelite. Lead your ships across three contested sectors toward the Hollow Sun, fighting a sector flagship at the end of each map. A lost hull is gone for the run. Its captain may escape and take your next ship."],
	["", "Between runs, check Progression on the title screen: spend renown to unlock hull variants and permanent legacy upgrades, level up admirals to open branch skills and Command evolutions, and raise sync with Lattice cores so they offer rarer protocols (and eventually a starting gift). Finishing your first run unlocks Threat modifiers for extra difficulty and renown."],
	["Your turn", "Each ship moves, turns, and then fires its ready weapons once per round. Only Glasswright ships can move after firing. Forward hexes cost 1 movement, while turning 60° costs 1 movement and uses a turn charge (capital ships only turn once per round, so plan headings early). Press {turn_left} or {turn_right} to turn the ghost in place. The turn happens when you commit."],
	["", "Attitude thrusters keep your formation flexible: ships can sideslip diagonally or reverse one hex without rotating (2 movement each, or a slow hull's entire move). Ships can also pass above or below asteroids, wrecks, and enemy hulls for +1 movement, though they cannot end their move on an occupied hex. Each faction bends one thruster rule (check the flight readout)."],
	["", "Click an enemy beyond weapon range to plan a burn into range. The ghost shows the stop. Click the aimed enemy again with its card open, choose Burn and fire or press {confirm} to play the plan."],
	["", "Keep moving. Stationary ships take +10 enemy aim, while moving 3+ hexes grants -5 to be hit. Port and starboard flank batteries hit 10% harder after moving 2+ hexes (45% harder for Sunward Crusade)."],
	["Firing arcs", "Weapons only fire inside their mounted arc: fore guns cover a 120° front cone, port and starboard flank mounts cover 120° to each side, and turrets track 360°. Colored hex overlays show weapon reach (amber fore, teal flanks). Click a target to aim every bearing weapon at it (from the ghost when a move is planned), or press {weapons} first to aim one gun alone. Nothing fires until you commit."],
	["Priority sections", "Your guns aim at the whole hull by default. Pick PROW, MID, or ENG on the target card to direct hull damage and critical hits to that section. Click it again to clear. The card shows the hit and crit trade. Veteran enemies call Engines on runners and Weapons on your hardest-hitting ship."],
	["Shields and flanking", "All four quadrants share one shield pool. Coverage is fixed by direction. The bow blocks the most damage and the stern the least. When the pool empties, shields drop on all sides. Shields recharge at the start of your turn. Aft hits halve armor and boost crit odds. Lances and bombers pierce shields, ion cannons strip pools fast, and null cannons cut through both shields and armor."],
	["Different fights", "Every battle stop shows its objective on the star map. Engagement and Ambush end when one fleet breaks. Hold the station defends an ally through round 6. Hunt destroys a fleeing flagship before round 6 ends. Intercept stops escaping transports. Breakthrough gets half your fleet onto the far jump edge. Relay holds the central beacon unopposed for 3 rounds. Decapitation breaks the enemy fleet by killing its flagship."],
	["", "Some battles shift mid-fight with jump-in reinforcements or a solar flare that knocks shields offline for a round. You always receive one full round of warning."],
	["Losing and the Hunter", "Losing the station, the relay or a Breakthrough forces a retreat. Your fleet lives. The run ends only when your last ship falls."],
	["", "A retreat costs each ship 10% hull, moves the Hunter clock and puts you back one stop. You cannot retreat from a sector flagship."],
	["", "One Hunter can meet you once in each sector. Wins and retreats fill their clock, and a full clock can bring that meeting forward."],
	["", "To abandon a run, choose Save and Quit, then New Run on the title screen. You keep the Renown and mastery the run earned."],
	["Brace, abilities and Command", "Brace skips firing to cut incoming hull damage by 40% until your next turn. Ramming requires a clear straight line ahead and deals heavier damage with longer run-ups (capped at 40% of a healthy hull without protocols). Point defense stays active while braced. Carriers start with squadrons already launched, replace one lost wing per round from spares, and let you order wings directly to Strike or Guard. Once per battle, trigger your admiral's Command. Holding it until round 3 raises it to full power, and losing a ship adds one tier."],
	["Cores, protocols and your flagship", "Four of the six Lattice cores are in range each run. Winning battles carrying a core's signal lets you pick one of three run-long protocols (Common, Rare, or Epic). Mixing protocols from two cores unlocks Linked protocols, and every run opens by choosing a flagship Loadout."],
	["Between battles", "Hull damage persists between battles. Dock at shipyards to repair, buy hulls, fit modules, or upgrade ship Marks. Captains earn XP and pick perks on promotion, while Salvage grants permanent fleet-wide bonuses for the run."],
	["Keys", "Click a blue hex to plan a move, {turn_left}/{turn_right} to turn, or an enemy to aim. Click the planned hex again to move. With the card open, click the aimed enemy again or choose Fire. Esc cancels the plan and closes the card. Click empty space to hide the card while keeping your aim. Click the aimed enemy to reopen its card, then click again to fire. {confirm} plays the whole plan even with the card closed."],
	["", "With nothing planned, {end_ship} ends the ship (the whole turn in Classic). {next_ship} picks the next ship, {weapons} arm one gun, {brace} braces and {firing_arcs} shows firing arcs. {command} opens Command, {ability} uses an ability, {ram} arms a ram. {undo} undoes the last step or, with no plan, the last move before firing."],
	["", "On campaign screens, Tab and the arrow keys move between buttons, Enter or Space presses, Esc closes a dialog and 1 to 9 pick its choices."]]
# How to play: an index of the sections on the left (a link scrolls to its section), the text in one readable column.
var _help_topic := "The run"


func _help_bindings() -> Dictionary:
	# The map shares battle pan bindings. Menu navigation, map Home and
	# campaign shortcuts use fixed keys in their respective input handlers.
	var keys := {"weapons": KeyBindings.weapon_keys_plain(), "pan": KeyBindings.pan_keys_summary()}
	for action in ["turn_left", "turn_right", "confirm", "end_ship", "next_ship", "undo", "brace", "firing_arcs", "command", "ability", "ram"]:
		keys[action] = KeyBindings.key_label("vs_" + action)
	keys["confirm"] = KeyBindings.confirm_keys()
	keys["end_ship"] = KeyBindings.end_ship_keys()
	return keys

func _help_topics(keys: Dictionary) -> Dictionary:
	var topics := {"The run": []}
	var topic := "The run"
	for entry in HELP:
		if entry[0] != "":
			topic = entry[0]
			topics[topic] = []
		topics[topic].append(str(entry[1]).format(keys))
	topics[RulesRef.TOPIC] = []   # issue 1454 REF-1: built from the live rules tables, after Keys
	return topics

func _help() -> Control:
	# Issue 1454 run 1b (Neon look on PR 3824): the title and the topic rail stay fixed; the topic's text sits in one UI-F2
	# bevelled panel with one recessed well, and only that well scrolls (the theme's textured thumb).
	var page := vbox(14)
	page.add_child(_plain("HOW TO PLAY", "Help", "title", BONE, Kit.head_font()))
	page.add_child(GS.rule(k))
	var compact := get_viewport().get_visible_rect().size.x / k < 880.0
	var outer: BoxContainer = vbox(14) if compact else hbox(28)
	outer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(outer)
	var idx: Container = flow(6) if compact else vbox(4)
	idx.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	outer.add_child(idx)
	var frame := PanelContainer.new()
	UiF2.style_panel(frame, UiF2.VAR_PANEL, k, 22.0, 18.0)
	frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(frame)
	var col := vbox(10)
	frame.add_child(col)
	col.add_child(_plain(_help_topic.to_upper(), "Help", "heading", BONE, Kit.head_font()))
	var well := PanelContainer.new()
	UiF2.recess(well, k, 18.0, 12.0)
	well.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(well)
	var sc := ScrollContainer.new()
	sc.name = "HelpScroll"
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.follow_focus = true
	well.add_child(sc)
	_page_scroll = sc
	var v := vbox(10)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(v)
	var keys := _help_bindings()
	var topics := _help_topics(keys)
	for name in topics:
		var b := Kit.tab_button(name, k, name == _help_topic, GS.MAP_EMBER, _select_help.bind(str(name)))
		b.name = _help_tab_name(str(name))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		Kit.set_text_role(b, "Help", "heading", k, "action")
		idx.add_child(b)
	if _help_topic == "Keys": _help_keys(v, keys, topics["Keys"])
	elif _help_topic == RulesRef.TOPIC: RulesRef.build(v, k)
	else:
		for paragraph in topics[_help_topic]: Kit.append_text(v, paragraph, "Help", "body", k)
	return page


static func _help_tab_name(topic: String) -> String:
	return "Help_" + topic.replace(" ", "_").validate_node_name()


var _help_focus_tab := false   # set by a topic switch: the next render focuses the active topic's tab (issue 1454 run 1b)


func _select_help(topic: String) -> void:
	_help_topic = topic
	_help_focus_tab = true
	if is_instance_valid(_page_scroll): _page_scroll.scroll_vertical = 0
	_dirty = true


func _help_keys(v: VBoxContainer, keys: Dictionary, details: Array) -> void:
	for group in [
		["Battle", [["Turn the ghost", "{turn_left} / {turn_right}"], ["Play the plan", "{confirm}"], ["Cancel plan and close card", "Esc"], ["End the ship (Classic: end the turn)", "{end_ship}"], ["Take back the last step", "{undo}"]]],
		["Campaign", [["Move focus", "Tab / arrows"], ["Confirm", "Enter / Space"], ["Close a dialog", "Esc"], ["Pick a dialog choice", "1 to 9"]]],
		["Map", [["Pick a route", "1 to 9 / click"], ["Jump", "Enter / Space / double-click"], ["Skip flight", "Space / click"], ["Zoom", "Scroll"], ["Pan", "{pan} / right drag"], ["Reset view", "Home"]]],
		["Fleet", [["Faction action", "C"], ["Refit hold", "H"], ["Done", "Enter / Space"], ["Back", "Esc"]]],
		["Debrief and Career", [["Core sync / Hunter lesson", "S / L"], ["The record / spend renown", "R / P"], ["Full receipt / hull rewards", "B / V"], ["Admiral line / fleet", "A / F"], ["Switch Career tabs", "1 to 5"]]],
	]:
		v.add_child(_plain(group[0].to_upper(), "Help", "heading", BONE2, font_caps, "label"))
		for pair in group[1]:
			var row := hbox(12)
			var label := _plain(pair[0], "Help", "label", BONE2)
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(label)
			var key := _plain(str(pair[1]).format(keys), "Help", "key", BONE, font_num)
			key.autowrap_mode = TextServer.AUTOWRAP_OFF
			row.add_child(key)
			v.add_child(row)
	var battle := Dialog.fold(v, "More battle controls", "Help", k)
	for paragraph in details:
		Kit.append_text(battle, paragraph, "Help", "detail", k)
	var tips := Dialog.fold(v, "First-use tips", "Help", k)
	for tip in CampaignTips.cards_for(C._is_chorus()):
		tips.add_child(_plain(tip[1], "Help", "heading", BONE, font_caps, "label"))
		Kit.append_text(tips, tip[2], "Help", "body", k)

# ---------------- run end ----------------
# Debrief presentation reads the paid receipt. Local selections never write the profile.
var _end_run = null

func _end_plain(pad: float = 0) -> MarginContainer:
	var m = MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]: m.add_theme_constant_override("margin_" + side, px(pad))
	return m

func _end_btn(text: String, act: String, arg = "", primary := false) -> Button:
	var b = abtn(text, act, arg)
	if b != null:
		b.set_meta("end_primary", primary)
		b.add_theme_font_override("font", GS.sheet_medium())
		b.add_theme_color_override("font_color", UiF2.TEXT_BRIGHT if primary else GS.TEXT)
		b.add_theme_color_override("font_focus_color", UiF2.TEXT_BRIGHT if primary else GS.TEXT)
		b.add_theme_color_override("font_hover_color", UiF2.TEXT_BRIGHT if primary else GS.TEXT)
		b.add_theme_color_override("font_pressed_color", UiF2.TEXT_BRIGHT if primary else GS.TEXT)
		var cta_boxes := UiF2.button_boxes("cta", k)
		for state in ["normal", "hover", "pressed", "disabled"]:
			b.add_theme_stylebox_override(state, cta_boxes[state] if primary else GS.flat(Color(0, 0, 0, 0), 10, 8, k))
		b.add_theme_stylebox_override("focus", UiF2.focus_box(k))
		if primary:
			b.theme_type_variation = UiF2.VAR_BTN_CTA
		b.custom_minimum_size.y = px(56 if primary else 40)
	return b

func _end_style(n: Node) -> void:
	if n.has_meta("t3_e3_pill"): return   # issue 4597: a pill keeps the kit's own faces
	if n is Label and not (n.has_meta("end_number") and n.get_meta("end_number")): n.add_theme_font_override("font", GS.sheet_body())
	if n is Button:
		n.add_theme_stylebox_override("focus", UiF2.focus_box(k))
	if n is Button and not (n.has_meta("end_primary") and n.get_meta("end_primary")):
		n.add_theme_color_override("font_color", GS.TEXT); n.add_theme_color_override("font_focus_color", GS.TEXT); n.add_theme_color_override("font_hover_color", GS.TEXT)
		var boxes := GS.row_boxes(k, false, 10, 8)
		for state in boxes: n.add_theme_stylebox_override(state, boxes[state])
		GS.button_pointer(n)
	if n is RichTextLabel:
		n.add_theme_font_override("normal_font", GS.sheet_body()); n.add_theme_font_override("bold_font", GS.sheet_medium())
		n.add_theme_color_override("default_color", GS.TEXT)
	for ch in n.get_children(): _end_style(ch)

func _end_row(parent: VBoxContainer, title: String) -> VBoxContainer:
	var sep = HSeparator.new(); sep.add_theme_stylebox_override("separator", GS.flat(GS.SHEET_HAIR, 0, 0, k)); sep.custom_minimum_size.y = px(1); parent.add_child(sep)
	var v = vbox(4); parent.add_child(v)
	v.add_child(lbl(title.to_upper(), 17, GS.TEXT2))
	return v

func _end_afford(R: Dictionary) -> Array:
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

func _end_hunter_name(entry: Dictionary) -> String:
	var title = str(entry.get("title", "")); var name = str(entry.get("name", "")).trim_prefix(title + " ")
	return name + (", " + title if title != "" else "")

func _end_hunter(v: VBoxContainer, R: Dictionary) -> void:
	var nz = R["carry"]["inheritance"].get("hunter", {})
	var lessons = nz.get("lessons", [])
	var shown = false
	if lessons.is_empty() and int(nz.get("met", 0)) > 0:
		v.add_child(lbl("No weakness was taught this run.", 18, GS.TEXT2)); shown = true
	for l in lessons:
		var nw = C.BattleAPI.hunter_entry(C.HUNTER_WEAK, l.get("w"), l.get("fac"))
		var lead = " beat you and taught you a weakness: " if l.get("taught", true) else ". Weakness found: "
		v.add_child(rich("Hunter lesson: " + ("you broke " if not l.get("taught", true) else "") + c(esc(_end_hunter_name(l)), GS.HUNTER) + lead + esc(nw["n"] if nw != null else "the hunter's tactics") + ".", 18)); shown = true
		if str(l.get("text", "")) != "": v.add_child(lbl(str(l["text"]), 17, GS.TEXT2))
	for N in R.get("hunters", {}).values():
		if not N is Dictionary: continue
		var met = float(N.get("met", 0)) > 0 or float(N.get("beaten", 0)) > 0 or float(N.get("scars", 0)) > 0
		var who = c(esc(_end_hunter_name(N)), GS.HUNTER)
		var found = "Hunter lesson: you broke " if met else "Hunter intel: you never met "   # issue 4597: event intel, such as the Data broker's dossier
		for w in N.get("revealed", []):
			if lessons.any(func(l): return l.get("fac") == N.get("fac") and l.get("w") == w): continue
			var entry = C.BattleAPI.hunter_entry(C.HUNTER_WEAK, w, N.get("fac"))
			if entry != null: v.add_child(rich(found + who + ". Weakness found: " + esc(entry["n"]) + ".", 18)); shown = true
		if not met: continue
		for ad in N.get("adapt", []):
			v.add_child(rich("Hunter lesson: " + who + " adapted. " + esc(C.hunterAdaptName(ad, N["fac"])) + ": " + esc(C.hunterAdaptWhyLine(ad, N)) + ".", 18)); shown = true
		if float(N.get("loot", 0)) > 0:
			v.add_child(rich("Raided: " + c(esc(N["name"]), GS.HUNTER) + "'s Hullbreakers took " + C.numstr(N["loot"]) + " " + C.hullWord() + " this run. One raider line crossed.", 18)); shown = true
		if N.get("dead", false): v.add_child(rich("Hunter lesson: " + who + " is destroyed.", 18)); shown = true
	if not shown: v.add_child(lbl("No Hunter meeting this run." if int(nz.get("met", 0)) == 0 else "No weakness was taught this run.", 18, GS.TEXT2))

func _end_rank_words() -> Array:
	var out = []
	for f in C.CAPTAINS.keys():
		for w in C.CAPTAINS[f]["ranks"]:
			if not out.has(w): out.append(w)
	for w in ["High Admiral", "First Admiral", "Line Admiral", "Fleet Marshal", "Oath-Captain", "Admiral"]:
		if not out.has(w): out.append(w)
	out.sort_custom(func(a, b): return a.length() > b.length())
	return out

func _end_bench_label(id: String) -> String:
	# Design 4.5: the row names the admiral, then their rank. A name that already opens with a rank
	# word keeps that word in the rank slot; otherwise the candidate holds their faction's top rank.
	var nm = str(C.ADMIRALS[id]["n"])
	for w in _end_rank_words():
		if nm.begins_with(w + " "): return nm.substr(w.length() + 1) + ", " + w
	var ranks = C.CAPTAINS[str(C.or_(C.ADMIRALS[id].get("fac"), "sunward"))]["ranks"]
	return nm + ", " + str(ranks[ranks.size() - 1])

var _end_data: Dictionary = {}
var _end_return := false
var _end_last_flagship: Dictionary = {}
var _end_live_run = null
var _end_owned: Dictionary = {}
var debrief: Control
const Debrief = preload("res://ui/campaign/debrief_ledger.gd")

func _end(d: Dictionary) -> Control:
	var R = d["run"]
	if not is_same(_end_run, R):
		_end_run = R   # issue 4049 Package 2A: no heir to name, so the exits need no confirm step
		_end_owned = {"variants": C.META.variants.duplicate(), "admirals": C.META.admirals.duplicate()}
	_end_data = d; _end_return = false
	debrief = Debrief.new(); debrief.setup(self, d)
	return debrief

func _end_back() -> void:
	_end_return = false
	C.show_page("end", _end_data, C.endActions(_end_data["run"], _end_data["next"]))

func _campaign_action(act: String, arg = "") -> void:
	if C.save_failure_open():
		C.act(act, arg)
		return
	# All end-page exits, including the old progression page's title link, pass here.
	if _end_return and act == "title": _end_back(); return
	if act == "buyMod": C.ACT_buyMod(str(arg), true); return
	var ending = C.page.get("kind") == "end" or _end_return
	if ending and act in ["progTab", "lineage"]: _end_return = true
	C.act(act, arg)
	if ending and act == "buyAdmiral": _end_back()

func _end_detail_body(d: Dictionary, section: String) -> Control:
	# Original receipt sentences live here, behind their named keys and hovers.
	var R = d["run"]; var victory = d["victory"]; var s = R["stats"]; var cy = R["carry"]
	var receipt = cy["inheritance"]; var flown = receipt["flown"]
	var first = not victory and not d["abandoned"] and int(C.META["stats"].get("losses", 0)) == 1
	var v = vbox(10)
	if section == "renown":
		var r1 = _end_row(v, "Doctrine and renown")
		var balance := float(C.META.get("renown", receipt["balance"]))
		r1.add_child(lbl("Renown: " + C.numstr(cy["ren"]) + " earned. " + C.numstr(balance) + " in the vault.", 18, GS.TEXT))
		if float(cy["ren"]) == 0: r1.add_child(lbl("No renown earned this run", 18, GS.TEXT2))
		if cy.has("participation"): r1.add_child(lbl("+%s Renown for combat participation." % C.numstr(cy.participation), 17, GS.TEXT2))
		if cy.has("victoryReward") and C.VICTORY_REWARDS.has(cy.victoryReward): r1.add_child(lbl(str(C.VICTORY_REWARDS[cy.victoryReward].n), 17, GS.TEXT2))
		r1.add_child(lbl(C.numstr(float(s["battles"]) * 2) + " from battles, " + C.numstr(float(s["elites"]) * 4) + " from elites, " + C.numstr(float(s["bosses"]) * 15) + " from flagships, " + C.numstr(floor(float(s["kills"]) / 4)) + " from kills, " + C.numstr((float(R["sector"]) - 1) * 5) + " for sectors reached.", 17, GS.TEXT2))
		if float(cy["hl"]) > 0: r1.add_child(lbl("Threat " + C.numstr(cy["hl"]) + ": renown paid at x" + C.numstr(1 + 0.1 * float(cy["hl"])) + ".", 17, GS.TEXT2))
		var aff = _end_afford(R); var target: Dictionary = aff[0]; var affordable_now: Array = aff[4]
		var at := ""
		if aff[2]:
			at = "Now affordable: " + str(target["n"]) + ", " + C.numstr(target["cost"]) + " renown" + (", and " + str(aff[1] - 1) + " more within reach." if aff[1] > 1 else ".")
		elif not target.is_empty() and balance >= float(target["cost"]):
			at = "Affordable now: " + str(target["n"]) + ", " + C.numstr(target["cost"]) + " renown."
		elif not target.is_empty():
			at = "Next: " + str(target["n"]) + " at " + C.numstr(target["cost"]) + ". " + C.numstr(max(0.0, float(target["cost"]) - balance)) + " more renown."
		else:
			at = "Playtest: everything unlocked. Earnings recorded." if C.playtestAll() else "All rewards owned."
		var affordability = lbl(at, 18, GS.TEXT); affordability.mouse_filter = Control.MOUSE_FILTER_PASS
		var available = []
		for item in affordable_now: available.append(str(item["n"]) + ": " + C.numstr(item["cost"]) + " renown")
		affordability.tooltip_text = "\n".join(PackedStringArray(available)); r1.add_child(affordability)
		var spend = flow(8)
		var tab = str(target.get("tab", "legacy"))
		add(spend, _end_btn("Spend renown" if not C.playtestAll() and tab == "legacy" else "View doctrine", "progTab", "legacy"))
		add(spend, _end_btn("Spend renown" if not C.playtestAll() and tab == "variants" else "View hull rewards", "progTab", "variants"))
		# Admiral rewards share the receipt view.
		var admirals = Button.new(); admirals.text = "View Admirals" if C.playtestAll() else "Unlock Admirals"
		admirals.pressed.connect(func(): debrief.open_detail("admirals"))
		spend.add_child(admirals)
		r1.add_child(spend)
	if section == "admirals":
		for id in C.ADMIRALS:
			var adm = C.ADMIRALS[id]
			v.add_child(lbl(str(adm["n"]), 20, GS.TEXT))
			v.add_child(lbl(str(adm.get("doc", "")), 18, GS.TEXT2))
			if C.admiralOwned(id):
				v.add_child(lbl("Unlocked", 17, GS.TEXT2))
			else:
				var buy = Button.new(); buy.text = "Unlock for " + C.numstr(adm["cost"]) + " Renown"
				buy.disabled = float(C.META.get("renown", 0)) < float(adm["cost"])
				buy.pressed.connect(func(): _campaign_action("buyAdmiral", id)); v.add_child(buy); T3.wire_refuse(buy)
	if section == "lineage":
		var r2 = _end_row(v, "Lineage")
		r2.add_child(lbl(str(C.ADMIRALS[flown["id"]]["n"]) + ": +" + C.numstr(snapped(float(cy["mxGain"]), 0.01)) + " XP. Level " + str(flown["level"]) + ".", 18, GS.TEXT))
		var track = ColorRect.new(); track.color = GS.SHEET_HAIR; track.custom_minimum_size.y = px(6)
		var fill = ColorRect.new(); fill.color = GS.TEXT2; fill.anchor_bottom = 1; fill.anchor_right = 1.0 if flown["next"] == null else clampf(float(flown["xp"]) / maxf(1, float(flown["next"])), 0, 1); track.add_child(fill); r2.add_child(track)
		if float(cy["mxGain"]) == 0: r2.add_child(lbl("No mastery earned this run", 18, GS.TEXT2))
		r2.add_child(lbl(C.numstr(flown["xp"]) + (" XP. This evolution is at full mastery." if flown.get("hasCap", false) else " XP. This line is at its current cap.") if flown["next"] == null else C.numstr(flown["xp"]) + " of " + C.numstr(flown["next"]) + " XP. " + C.numstr(flown["remaining"]) + (" XP to capstone mastery " + C.roman(int(flown.get("capLevel", 0)) + 1) if C.inheritanceNextIsCap(flown) else " XP to level " + str(int(flown["level"]) + 1)) + ".", 17, GS.TEXT2))
		var linebtn = _end_btn("Choose " + str(C.ADMIRALS[flown["id"]]["n"]) + "'s level " + str(5 + C.lineageBuild(flown["id"])["picks"].size()) + " skill" if int(flown["pending"]) > 0 else ("Choose Command evolution" if flown["capstoneReady"] else "View admiral line"), "lineage" if flown["tree"] else "progTab", flown["id"] if flown["tree"] else "mastery")
		if linebtn != null:
			linebtn.tooltip_text = "Recorded skills: " + (", ".join(PackedStringArray(flown["chosen"])) if not flown["chosen"].is_empty() else "None yet") + "."
			if flown.get("hasCap", false) and int(flown.get("capLevel", 0)) > 0:
				var effect := _capstone_effect(int(flown["capLevel"]) - 1)
				if not effect.is_empty(): linebtn.tooltip_text += "\nCapstone mastery: " + effect
			for perk in flown["earned"]: linebtn.tooltip_text += "\n" + str(perk["n"]) + " earned: " + str(perk["d"])
			r2.add_child(linebtn)
		for row in receipt["shadow"]:
			if float(row["xp"]) > 0:
				var shadow = lbl(str(C.ADMIRALS[row["id"]]["n"]) + ": +" + C.numstr(snapped(float(row["xp"]), 0.1)) + " XP while benched (Level " + C.numstr(row["level"]) + ", " + str(int(round(float(row["rate"]) * 100.0))) + "% share).", 17, GS.TEXT2)   # issue 4049 Package 2A: one flat bench share
				shadow.mouse_filter = Control.MOUSE_FILTER_PASS; shadow.tooltip_text = "Total " + C.numstr(row["total"]) + " XP. " + ("Fully mastered." if row["next"] == null else C.numstr(row["remaining"]) + " XP to " + ("capstone mastery " + C.roman(int(row.get("capLevel", 0)) + 1) if C.inheritanceNextIsCap(row) else "level " + str(int(row["level"]) + 1)) + ".")
				r2.add_child(shadow)
		if float(cy["mxOverflow"]) > 0: r2.add_child(lbl(C.numstr(cy["mxOverflow"]) + " XP past this line's full bar is not kept.", 17, GS.TEXT2))
		if float(cy["hl"]) > 0: r2.add_child(lbl("Threat " + C.numstr(cy["hl"]) + " paid " + C.numstr(float(cy["hl"]) * 2) + " XP to " + str(C.ADMIRALS[R["admiral"]]["n"]) + ".", 17, GS.TEXT2))
	if section == "cores":
		var r3 = _end_row(v, "Core sync"); var cores = receipt.get("cores", []).duplicate(); cores.sort_custom(func(x, y): return x["tierUp"] and not y["tierUp"])
		if cores.is_empty(): r3.add_child(lbl("No protocols taken this run.", 18, GS.TEXT2))
		for row in cores:
			var nm = c(esc(str(C.PATRONS[row["id"]]["n"])), GS.TEXT)
			if row["tierUp"]: r3.add_child(rich(nm + ": crossed into " + esc(str(C.FAVOUR_TIERS[row["tier"]]["n"])) + " this run at " + C.numstr(row["total"]) + " protocols.", 18))
			r3.add_child(rich(nm + (": Full sync, " + C.numstr(row["total"]) + " protocols." if row["next"] == null else ": " + C.numstr(row["total"]) + " of " + C.numstr(row["next"]) + " to " + esc(str(C.FAVOUR_TIERS[int(row["tier"]) + 1]["n"])) + "."), 18))
			var total = row["next"] if row["next"] != null else maxf(1, float(row["total"]))
			r3.add_child(GS.thin_bar(k, float(row["total"]) / float(total), GS.TEXT2, 600, 8, GS.SHEET_HAIR))
	if section == "fleet":
		var fl = R["fleet"].filter(func(x): return float(x["hp"]) > 0)
		var score = func(x): return (float(x["car"]["dealt"]) + float(x["car"]["kills"]) * 40.0) if x.get("car") != null else 0.0
		fl = C.ssort(fl, func(a, b): return score.call(b) - score.call(a))
		if fl.size() > 0:
			var best = fl[0]
			if score.call(best) > 0: v.add_child(rich("Standout ship: [b]" + c(esc(best["name"]), GS.TEXT) + "[/b], " + C.numstr(best["car"]["kills"]) + " kills and " + C.numstr(best["car"]["dealt"]) + " damage across " + C.numstr(best["car"]["battles"]) + " battle" + ("s" if float(best["car"]["battles"]) > 1 else "") + ".", 17))
			v.add_child(lbl("The fleet that finished it" if victory else "Still flying", 20, GS.TEXT, GS.sheet_medium()))
			for x in fl:
				var cr = x.get("car") if x.get("car") != null else {"dealt": 0, "kills": 0}
				var p = _end_plain(8); var r = hbox()
				r.add_child(rich("[b]" + esc(x["name"]) + "[/b] " + c(esc(C.HULLS[x["tpl"]]["n"]), GS.TEXT2) + "\n" + c(esc(C.rankName(x["cap"])) + " " + esc(x["cap"]["full_name"]), GS.TEXT2), 17))
				r.add_child(rich("[right]" + C.numstr(cr["kills"]) + " kills\n" + c(C.numstr(cr["dealt"]) + " dmg", GS.TEXT2) + "[/right]", 17)); p.add_child(r); v.add_child(p)
		if R["fallen"].size() > 0:
			var nm = []
			for f in R["fallen"]: nm.append(f["cap"]["full_name"])
			v.add_child(lbl("Captains lost this run: " + ", ".join(PackedStringArray(nm)) + ".", 18, GS.TEXT2))
	if section == "hunter": _end_hunter(v, R)
	if section == "record":
		var ending: String = C.runEnding(R, victory, bool(d["abandoned"]))
		if ending != "": Kit.append_text(v, ending, "Run debrief", "ending", k)
		for teaching_card in CampaignTips.cards_for(R.get("fac") == "chorus"):
			if teaching_card[0] == "c_loss": v.add_child(lbl(str(teaching_card[2]), 18, GS.TEXT2))
		v.add_child(lbl(_story_text(), 18, _story_col()))
		var payoff: String = C.beat3Payoff(R)
		if payoff != "": v.add_child(lbl(payoff, 18, GS.TEXT))
		if C.jt(R.get("eatenCore")) and C.PATRONS.has(R["eatenCore"]): v.add_child(lbl("Our bio-fleet ate " + str(C.PATRONS[R["eatenCore"]]["n"]) + ". Its heat stays with us.", 18, GS.TEXT2))
		if first:   # issue 4597: what the first lost run earned and found, in figures. Hunter weaknesses end with the run.
			v.add_child(lbl("This fleet's run", 18, GS.TEXT)); v.add_child(Debrief.keeps(C, R, k))
		if victory:
			var wf = []
			for f in C.or_(C.META["stats"].get("wonFacs"), []): wf.append(C.FACTIONS[f]["n"])
			var w = int(C.META["stats"]["wins"])
			v.add_child(lbl(("Victories so far: " + str(w)) if w > 1 else "Your first victory." + "", 18, GS.TEXT))
			v.add_child(lbl("Won with: " + ", ".join(PackedStringArray(wf)) + ".", 18, GS.TEXT))
		else:
			var pb = float(d["prevBest"])
			v.add_child(lbl(("New best: sector " + C.roman(R["sector"])) if float(R["sector"]) > pb else ("Best so far: sector " + C.roman(min(3, float(C.META["stats"]["best"])))), 20, GS.TEXT))
	_end_style(v)
	return v

# ---------------- lineage trees ----------------
# issue #305: a lineage pick key (admiral:branch:tier:choice or admiral:cap:n) as its skill name
func _tree_name(key: String) -> String:
	var p = key.split(":")
	if p.size() < 3: return key
	var tree = C.LINEAGE_TREES.get(p[0])
	if not tree is Dictionary: return key
	if p[1] == "cap":
		var c = int(p[2]); var caps = tree.get("capstones", [])
		return str(caps[c]["n"]) if c < caps.size() else key
	var t = int(p[2]); var c2 = int(p[3]) if p.size() > 3 else 0
	var br = tree.get("branches", {}).get(p[1])
	if not br is Dictionary: return key
	var tiers = br.get("tiers", [])
	if t >= tiers.size(): return key
	var pair = tiers[t]
	return str(pair[c2]["n"]) if c2 < pair.size() else key
# One skill as a card: its name, its whole effect and, at the card's foot, its state. _regrid pairs a tier's cards at one
# width and height, so the feet share a line. The effect is never trimmed and has no second home (issue 4269: 286 of 288
# were cut to one line, with the rest behind a disclosure).
# Issue 4299: a skill that is open is a quiet card a click or its digit picks (reward_pick.gd, as in every reward dialog);
# the one ember button in the page's bar records it. The rest say what they are: recorded, locked, or what opens them.
func _lineage_node(n, waits := "") -> Control:
	var state := str(n["state"])
	var found = _find(_acts, "offerLineage", n["key"])
	var open: bool = state == "available" and not found.is_empty() and found[2] != 0
	var b = ChoiceScript.new(); b.name = "LineageSkill"; b.custom_minimum_size.x = px(300)
	var plain := Dialog.pick_boxes(false, k, 16.0, 12.0)
	b.setup(plain["normal"], plain["hover"], plain["pressed"], not open)
	b.taken = state == "chosen"
	b.ring = GS.focus_ring(k)
	b.set_meta("lineage_state", state)
	var col := vbox(6); col.mouse_filter = Control.MOUSE_FILTER_IGNORE; b.add_child(col)
	col.add_child(_plain(T3.title_case(str(n["n"])), "Lineage", "skill name", BONE if open or state == "chosen" else BONE2, font_semi))
	var effect := str(n["d"]).strip_edges()
	var does := _plain(effect.left(1).to_upper() + effect.substr(1), "Lineage", "detail", BONE2)
	does.set_meta("lineage_effect", n["key"])
	col.add_child(does)
	var last := hbox(8); last.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if open:
		b.sb_selected = Dialog.pick_boxes(true, k, 16.0, 12.0)["normal"]
		press_tag(b, "offerLineage", n["key"])
		b.pressed.connect(func(): _campaign_action("offerLineage", n["key"]))
		Kit.wire_sound(b, "quiet")
		_page_cards.append([b, str(n["n"])])
		if _page_cards.size() <= 9: last.add_child(RewardCard.digit(str(_page_cards.size()), k))
		var go := _plain("Ready to record", "Lineage", "state", BONE2)
		go.size_flags_horizontal = Control.SIZE_EXPAND_FILL; go.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		last.add_child(go)
	elif state == "chosen": last.add_child(tagl("Recorded", VERD))
	else:
		if state == "locked": last.add_child(tagl("Locked", BONE3))
		var why := "Until you reset" if state == "locked" else waits
		if state == "available": why = "Finish your run first"
		var words := _plain(why, "Lineage", "state", BONE3)
		words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		last.add_child(words)
	col.add_child(last)
	return b
# What a skill that is not open yet is waiting for.
func _lineage_waits(n, picks: Array, reach: int) -> String:
	if n["branch"] == "cap": return "Opens at level %d" % C.CAPSTONE_LEVEL if reach < C.CAPSTONE_LEVEL else "Needs all three picks"
	if picks.size() >= 3: return "All three picks made"
	var taken := picks.filter(func(p): return str(p).begins_with(str(n["branch"]) + ":")).size()
	return "Needs tier %d first" % (int(n["tier"]) - 1) if int(n["tier"]) > taken + 1 else "Opens at level %d" % (5 + picks.size())
# The level the line's picks go by. Playtest mode opens every one, as campaign.gd lineageNodes does.
func _lineage_reach(id) -> int:
	return int(C.CAPSTONE_LEVEL) if C.playtestAll() else mini(int(C.CAPSTONE_LEVEL), C.masteryLevel(id))
var _page_pick: RewardPick = null   # the Lineage page's own pick (issue 4299): cards, digits and the one Record button
var _page_cards: Array = []
var _page_kept := ""                # the skill picked before a redraw (a resize, or Back from the question)
func _lineage_page(id) -> Control:
	_page_cards = []; _page_pick = null
	var inner := _lineage(id)
	if not _page_cards.is_empty():
		_page_pick = RewardPick.new()
		_page_pick.setup(_page_cards.map(func(p): return p[0]), _page_cards.map(func(p): return p[1]), "offerLineage", k, _page_kept)
		_page_pick.picked.connect(func(key: String): _page_kept = key)
		inner.add_child(_page_pick)
	return _kit_page(inner, 1440, [kbtn("Back", "progTab", "mastery", "back"),
		kbtn("Reset line: " + C.numstr(C.lineageRespecCost(id)) + " renown", "offerRespec", id, "quiet")], true, _lineage_head(id),
		_page_pick.commit if _page_pick != null else null)
# The sticky head: who, what level, how far to the next one and how many picks wait. It never scrolls.
func _lineage_head(id) -> Control:
	var head := vbox(6); head.name = "LineageHead"; head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var line := HFlowContainer.new(); line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("h_separation", px(20)); line.add_theme_constant_override("v_separation", px(2))
	head.add_child(line)
	var who := _plain(str(C.ADMIRALS[id]["n"]).to_upper(), "Lineage", "title", BONE, Kit.head_font())
	who.name = "LineageAdmiral"; who.autowrap_mode = TextServer.AUTOWRAP_OFF; who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(who)
	var m := _mastery_state(id)
	var level := lbl("LEVEL %d" % int(m.done), 22, BONE, GS.medium(), false); level.name = "LineageLevel"; level.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(level)
	var ready := lbl(_lineage_ready(id), 22, BONE, GS.medium(), false); ready.name = "LineageReady"; ready.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(ready)
	var bar := T3.smooth_gauge(k, m.share); bar.name = "LineageXP"   # the share its own words give: 80 of 115
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(bar)
	var gate: bool = int(m.done) >= int(C.CAPSTONE_LEVEL) and C.lineageBuild(id)["capstone"] == null
	head.add_child(lbl("Choose a Command evolution to go on" if gate else str(m.right).left(1).to_upper() + str(m.right).substr(1), 17, BONE2))
	return head
func _lineage_ready(id) -> String:
	var build = C.lineageBuild(id); var reach := _lineage_reach(id)
	var n := maxi(0, mini(3, reach - 4) - (build["picks"] as Array).size())
	if n == 0 and reach >= int(C.CAPSTONE_LEVEL) and build["capstone"] == null: return "Evolution Ready"
	return "No Picks Ready" if n == 0 else ("%d Pick%s Ready" % [n, "" if n == 1 else "s"])
func _lineage(id) -> Control:
	var v = vbox(12); var tree = C.LINEAGE_TREES[id]; var build = C.lineageBuild(id); var nodes = C.lineageNodes(id); var level = C.masteryLevel(id)
	var _lin_lead: String = {"sunward": "Chalked into Vesper's fleet doctrine.", "meridian": "Logged into Meridian command doctrine.", "hullbreakers": "Passed down through the Ashfall dens.", "chorus": "The next bio-fleet keeps the taste in its neural sacs.", "glasswrights": "Recorded in optical glass.", "eclipse": "Committed permanently to the Archive."}.get(str(C.ADMIRALS[id].get("fac", "")), "Recorded in fleet doctrine.")
	v.add_child(_plain("Pick one branch skill at levels 5, 6, and 7. Its partner locks until you reset this line.", "Lineage", "body", BONE2))
	var rules := Dialog.fold(v, "Lineage details", "Lineage", k)
	Kit.append_text(rules, _lin_lead + " Command skills and capstones use " + str(C.ADMIRALS[id]["cmd"]["n"]) + ", the primary Command. Fleet and flagship branches open their first tier. The capstone opens at level " + C.numstr(C.CAPSTONE_LEVEL) + " (" + C.numstr(C.LINEAGE_XP[C.CAPSTONE_LEVEL]) + " XP). " + _bench_line(id) + ".", "Lineage", "detail", k)
	if not C.lineageBetweenRuns(): v.add_child(lbl("Finish or abandon your saved run before changing this line.", 17, BLOOD))
	for b in tree["branches"].keys():
		var glyph = {"A": "Command", "B": "Fleet", "C": "Flagship and line"}
		var branch := str(tree["branches"][b]["n"])
		v.add_child(_plain(glyph[b] if glyph[b] == branch else glyph[b] + ": " + branch, "Lineage", "heading", BONE, font_semi, "label"))
		for t in range(tree["branches"][b]["tiers"].size()):
			v.add_child(_plain("Tier " + str(t + 1), "Lineage", "state", BONE2))
			var pair := flow(12)
			for n in nodes:
				if n["branch"] == b and n["tier"] == t + 1: pair.add_child(_lineage_node(n, _lineage_waits(n, build["picks"], _lineage_reach(id))))
			v.add_child(pair)
	# Issue 4299: a rule and a heading open the last tier, not a box round boxes.
	v.add_child(T3.tick_divider(k))
	var evolution := _plain(("Level %d: Command evolution" % int(C.CAPSTONE_LEVEL)).to_upper(), "Lineage", "heading", BONE, Kit.head_font())
	evolution.name = "LineageEvolution"; v.add_child(evolution)
	var capnodes = flow(12)
	for n in nodes:
		if n["branch"] == "cap": capnodes.add_child(_lineage_node(n, _lineage_waits(n, build["picks"], _lineage_reach(id))))
	v.add_child(capnodes); v.add_child(_capstone_mastery(id)); v.add_child(T3.tick_divider(k))
	var trunk := Dialog.fold(v, "Trunk: levels 1 to 4", "Lineage", k)
	for i in range(1, C.MASTERY_PERKS.size()):
		var perk: Dictionary = C.MASTERY_PERKS[i]
		trunk.add_child(_plain(str(i) + ". " + str(perk["n"]), "Lineage", "skill name", BONE, font_semi))
		Kit.append_text(trunk, perk["d"], "Lineage", "detail", k)
		trunk.add_child(_plain(C.numstr(C.LINEAGE_XP[i]) + " XP: " + ("earned" if level >= i else "not yet earned"), "Lineage", "state", BONE2))
	Kit.append_text(v, "Reset clears all branch picks and the capstone. XP and trunk perks stay. This line has been reset " + C.numstr(build["respecs"]) + " times. You have " + C.numstr(C.z0(C.META.get("renown"))) + " renown.", "Lineage", "detail", k)
	return v   # Back (to Admiral mastery) and Reset line sit in the page's fixed bar (_kit_page)
# Issue 4049 Package 2A: capstone mastery is the top three levels of the one mastery bar (LINEAGE_XP 9 to 11)
func _capstone_xp_words() -> String:
	var xs := PackedStringArray()
	for s in range(1, C.capstoneMasterySteps() + 1): xs.append(C.numstr(C.capstoneMasteryXP(s)))
	return (", ".join(xs.slice(0, xs.size() - 1)) + " and " + xs[xs.size() - 1]) if xs.size() > 1 else "".join(xs)
func _capstone_steps_line() -> String:
	return "Choose a Command evolution at level 8 (" + C.numstr(C.LINEAGE_XP[C.CAPSTONE_LEVEL]) + " XP), then keep deepening it at " + _capstone_xp_words() + " XP: levels 9 to 11 of the same bar."
func _capstone_effect(i: int) -> String:
	var value = C.CAPSTONE_MASTERY_PERKS[i].get("d")
	var effect := value.strip_edges() as String if value is String else ""
	return effect

# Job 7 step 14: the mastery levels on the chosen capstone evolution, in the same block as the evolution choice.
func _capstone_mastery(id) -> Control:
	var tree = C.LINEAGE_TREES[id]; var build = C.lineageBuild(id); var v = vbox(6)
	if build["capstone"] == null:
		v.add_child(lbl("Choose a Command evolution to open capstone mastery at " + _capstone_xp_words() + " XP.", 17, BONE3)); return v
	var chosen = tree["capstones"][int(build["capstone"])]; var xp = C.masteryXP(id); var l = C.capstoneMasteryLevel(id); var nx = C.capstoneMasteryNext(id)
	v.add_child(lbl("Capstone mastery: " + str(chosen["n"]), 20, BONE, font_semi))
	v.add_child(lbl((C.numstr(xp) + " XP. This evolution is at full mastery.") if nx == null else (C.numstr(xp) + " / " + C.numstr(nx) + " XP. " + C.numstr(float(nx) - xp) + " XP to capstone mastery " + C.roman(l + 1) + "."), 17, BONE3))
	var row = flow(10)
	for i in range(C.CAPSTONE_MASTERY_PERKS.size()):
		var earned = l > i; var cv = card(false, 300)
		cv[1].add_child(lbl("Mastery " + C.roman(i + 1) + ": " + str(C.CAPSTONE_MASTERY_PERKS[i].get("n", "")) + (" (earned)" if earned else ""), 18, BONE if earned else BONE2, font_semi))
		var effect := _capstone_effect(i)
		var sig = C.capstoneSignature(id) if i == 2 else null   # issue 1650: Mastery III names the chosen capstone's own signature
		if sig is Dictionary: effect = str(sig["n"]) + ". " + str(sig["d"])
		if not effect.is_empty(): cv[1].add_child(lbl(effect, 17, BONE2))
		cv[1].add_child(lbl(C.numstr(C.capstoneMasteryXP(i + 1)) + " XP", 17, BONE3))
		row.add_child(cv[0])
	v.add_child(row)
	return v

# ---------------- dialogs ----------------
const SectorBriefing = preload("res://ui/campaign/sector_briefing.gd")   # issue 4259: the intro and sector dialog
const RecoveredRefits = preload("res://ui/campaign/recovered_refits.gd")   # issue 4259: the "mod" reward dialog
const VictorySalvage = preload("res://ui/campaign/victory_salvage.gd")   # issue 4259: the victory and defeat card
const Killmail = preload("res://ui/campaign/killmail.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")   # issue 4269: the Tier 3 frame, go button and rows
# Issue 4269, 4299: every dialog sits on the one Tier 3 frame, its words straight on the face (no box in a box).
const T3_DIALOGS := ["intro", "sector", "mod", "victory", "defeat_report", "lineagePick", "lineageRespec", "saveFailed", "abandon",
	"brokenRun", "sell", "repair_stop", "event", "relic_pick", "event_result", "bought_refit", "boon", "eatCore", "relic", "promote",
	"promotions", "retreat"]

func sale_words(ship: Dictionary, value, word: String) -> String:
	var fac := str(C.RUN.get("fac", ""))
	var parts := "Its crew stands down and its refits return to the hold. You recover "
	if fac == "chorus": parts = "Its refits return to the hold and you recover "
	elif fac == "eclipse": parts = "Its mind-core returns to the Archive and its refits return to the hold. You recover "
	var said := "%s%s %s." % [parts, C.numstr(value), word]
	if not ship.get("regrown"): return said
	return said + (" A regrown bio-ship has nothing to harvest until it has fought." if fac == "chorus" else " A rebuilt ship has nothing to strip until it has fought.")

func _modal(md: Dictionary) -> void:
	_modal_acts = md["acts"].duplicate(); var acts = _modal_acts; var d = md["data"]
	_pick = null; _pick_cards = []; _dialog_keys = null
	var quiet: Color = T3.colour(&"text_dim")
	var report: bool = md["kind"] in ["victory", "defeat_report"]
	var narrative_modal: bool = md["kind"] in ["intro", "sector", "event", "event_result", "relic_pick"]
	var view_size := get_viewport().get_visible_rect().size
	var wanted := 1040.0 if report or md["kind"] in ["mod", "bought_refit"] else (736.0 if narrative_modal else (820.0 if md["kind"] in REWARD_DIALOGS else 700.0))
	if md["kind"] in ["intro", "sector"]: wanted = SectorBriefing.WIDTH
	var width := minf(wanted, maxf(160.0, view_size.x / k - 72.0))
	if md["kind"] == "victory":
		VictorySalvage.prune_tow_acts(self, d, acts)
	var dim = ColorRect.new(); dim.color = UiF2.BACKDROP_SHADE; dim.set_anchors_preset(Control.PRESET_FULL_RECT); modal_box.add_child(dim)
	dim.mouse_force_pass_scroll_events = false
	T3.stage_focus(modal_box).dim(dim)
	var cc = CenterContainer.new(); cc.set_anchors_preset(Control.PRESET_FULL_RECT); modal_box.add_child(cc)
	cc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box = shell_panel(20)   # a dialog: one matte panel (chamfers, scanline, bevel, brackets); its words sit on wells (_well_text)
	box.name = "CampaignDialog"
	if md["kind"] in T3_DIALOGS: Dialog.frame(box, k)
	var stack := vbox(8)
	box.add_child(stack)
	var sc = ScrollContainer.new(); sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.follow_focus = true
	_modal_scroll = sc
	var v = vbox(12 if narrative_modal else 8); v.size_flags_horizontal = Control.SIZE_EXPAND_FILL; sc.add_child(v); stack.add_child(sc); cc.add_child(box)
	# The scroll bar's lane lies in the frame's own right margin, so the words sit dead centre and keep one width whether
	# the bar shows or not. A width that followed the bar could wrap the words, drop the bar and start over without end.
	sc.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	var bar_lane := sc.get_v_scroll_bar().get_combined_minimum_size().x
	sc.custom_minimum_size.x = px(width) + bar_lane
	var edge: StyleBox = box.get_theme_stylebox("panel").duplicate()
	edge.content_margin_right = maxf(0.0, edge.get_margin(SIDE_RIGHT) - bar_lane)
	box.add_theme_stylebox_override("panel", edge)
	var screen := "Sector intro" if md["kind"] in ["intro", "sector"] else "Modals"
	var h2 = func(t: String): v.add_child(_plain(t.to_upper(), screen, "title", BONE, font_goth, "display"))
	var p = func(t: String, col: Color = BONE): Kit.append_text(v, t, screen, "story" if md["kind"] == "event" else "body", k, col)
	var R = C.RUN
	match md["kind"]:
		"lineagePick":
			h2.call("Record " + str(d["n"]) + "?"); p.call(str(d["d"]).strip_edges().left(1).to_upper() + str(d["d"]).strip_edges().substr(1)); p.call("The other skill at this tier locks until you pay to reset this line.", quiet)
			v.add_child(foot([abtn("Back", "closeModal", "", false, false, acts), fin("Record skill", "confirmLineage", d["key"], acts)]))
		"lineageRespec":
			h2.call("Reset " + str(C.ADMIRALS[d["id"]]["n"]) + "?"); p.call("Spend " + C.numstr(d["cost"]) + " renown to clear every branch pick and the capstone. Keep all XP and trunk perks.")
			v.add_child(foot([abtn("Back", "closeModal", "", false, false, acts), fin("Reset for " + C.numstr(d["cost"]) + " renown", "confirmRespec", d["id"], acts)]))
		"intro", "sector":
			var sec_foot: HBoxContainer = SectorBriefing.build(self, v, md, screen)
			var plot_btn := fin("Plot a Course", "beat3" if float(R["sector"]) == 3 else "closeModal", "", acts)
			if plot_btn != null:
				plot_btn.size_flags_vertical = Control.SIZE_SHRINK_END
				sec_foot.add_child(plot_btn)
			v.add_child(sec_foot)
		"saveFailed":
			h2.call("Could not save the game")
			p.call("Check the free space on this computer and retry. Quitting without saving keeps your last saved checkpoint, if any.", BONE2)
			if C.page.get("kind") == "end":
				p.call("You will lose any unsaved rewards and training changes if you quit.", BONE)
			v.add_child(foot([abtn("Back to map", "closeModal", "", false, false, acts),
				abtn("Quit without saving", "quitWithoutSaving", "", false, false, acts), fin("Retry save", "retrySave", "", acts)]))
		"abandon":
			h2.call("Abandon the current run?"); p.call("This ends the run. You keep the Renown and mastery it earned.", BONE2)
			p.call("Hold Abandon Run to confirm.", quiet)
			v.add_child(foot([abtn("Keep it", "closeModal", "", false, false, acts), fin("Abandon Run", "abandonRun", "", acts)]))
		"brokenRun":
			h2.call("This run cannot continue"); p.call("The saved run could not be loaded. You can discard it and start again. Any recoverable profile progress stays.", BONE2)
			v.add_child(foot([abtn("Keep the save", "closeModal", "", false, false, acts), fin("Discard the broken run", "discardBrokenRun", "", acts)]))
		"sell":
			var _s_fac := str(R.get("fac", "")); var _s_nm := str(d["ship"]["name"])
			h2.call(("Reabsorb " if _s_fac == "chorus" else "Decommission ") + _s_nm + "?")
			p.call(sale_words(d["ship"], d["value"], str(d.get("word", "credits"))), BONE2)
			v.add_child(foot([abtn("Keep it", "closeModal", "", false, false, acts), fin("Reabsorb" if _s_fac == "chorus" else "Decommission", "sellConfirm", d["ship"]["uid"], acts)]))
		"repair_stop":
			var is_ch_rep: bool = str(R.get("fac", "")) == "chorus"
			h2.call(View.CHORUS_STOPS["drydock"] if is_ch_rep else View.KIND_WORD["drydock"])
			if C.jt(d.get("full")): p.call("Every bio-ship is at full carapace." if is_ch_rep else "Every ship is at full hull.", BONE2)
			for opt in d["options"]:
				var order := View.repair_order(C, opt)
				add(v, choice(order.title, order.detail, "repairStop", opt["order"], acts))
			v.add_child(foot([]))
		"event":
			var ev = d["ev"]
			v.add_child(_event_header(ev, screen))
			var ev_body := str(ev.get("b", ""))
			if not ev_body.strip_edges().is_empty():
				v.add_child(_event_story_well(ev_body, screen))
			v.add_child(_modal_rule(10.0, 10.0))
			var choices := vbox(10); choices.set_meta("keep", true); choices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			for i in C.eventChoiceIndices(ev):
				var o = ev["o"][i]
				var text := _event_choice_text(o)
				var blue = C.jt(o.get("need"))   # B4 blue options: the requirement in plain words, shown either way
				# The line under a label waits on its hover, unless the choice needs something, is locked or the code wrote a reason.
				var kept: bool = blue or _find(acts, "eventChoice", i).slice(2) != [1] or text.detail != str(o.get("s", ""))
				add(choices, choice(text.label, text.detail if kept else "", "eventChoice", i, acts, BLUE if blue else null, ("[" + C.needText(o["need"]) + "]") if blue else "", BLUE, false,
					[["", BONE, BONE, "" if kept else text.detail, {"side": "flat"}]] + _taught_chips(o)))
			v.add_child(choices)
			v.add_child(foot([]))
		"relic_pick":   # issue 1449: the player picks which piece of salvage a trade takes
			v.add_child(_event_header(d["ev"], screen, false))
			v.add_child(_event_story_well("Which piece of salvage do you give up?", screen))
			v.add_child(_modal_rule(4.0, 2.0))
			var pick_choices := vbox(10); pick_choices.set_meta("keep", true); pick_choices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			for j in range(d["relics"].size()):
				var rl = d["relics"][j]
				var face := RewardCard.relic(C, rl)
				var give := choice(C.relicName(rl), RewardCard.line(face), "eventChoice", str(d["i"]) + ":" + str(j), acts)
				if give != null: RewardCard.full_text(give, face["hover"], k)
				add(pick_choices, give)
			v.add_child(pick_choices)
			v.add_child(foot([abtn("Back", "eventBack", "", false, false, acts)]))
		"event_result":
			v.add_child(_event_header(d["ev"], screen, false))
			v.add_child(_event_result_well(d["lines"], screen))
			v.add_child(foot([fin("Continue", "storyCore" if R.get("reward") != null and R["reward"].get("kind") == "story" else "closeModal", "", acts)]))
		"victory", "defeat_report":
			VictorySalvage.build(self, v, md, acts, width, screen)
			var victory: bool = md["kind"] == "victory"
			var finale: bool = d.get("finale", false)
			if finale:
				v.add_child(foot([T3.button(Kit.button("Save and Quit", k, "quiet", _campaign_action.bind("saveQuit")), k)]))
			elif not victory or d["wrecks"].is_empty():
				var next := "Continue to run debrief"
				if victory:
					var rw = d["rw"]
					next = "Continue"
					if rw.get("k") == "boon" and C.PATRONS.has(rw.get("p")): next = str(C.PATRONS[rw["p"]]["short"]) + " offers a protocol"
					elif rw.get("k") == "mod": next = "Choose a refit"
				v.add_child(foot([fin(next, "rewardNext" if victory else "closeModal", "", acts)]))
		"mod":
			RecoveredRefits.build(self, v, md, width)
		"bought_refit":
			var m = d["module"]
			h2.call(C.modName(m) + " purchased")
			RecoveredRefits.build_bought(self, v, md, m)
		"boon":
			var P = C.PATRONS[d["patron"]]; var pc = Color(P["col"])
			var hd = hbox(12); hd.add_child(RewardCard.badge("core", k, pc, str(P["glyph"])))
			var b_sync: float = C.favourOf(d["patron"]); var b_tier: int = C.favourTier(d["patron"])
			var b_next = C.FAVOUR_TIERS[b_tier + 1] if b_tier + 1 < C.FAVOUR_TIERS.size() else null
			var sync_line := "Core sync: %s (%s%s)" % [str(C.FAVOUR_TIERS[b_tier]["n"]), C.numstr(b_sync), (" / %s to %s" % [C.numstr(b_next["at"]), str(b_next["n"])]) if b_next != null else ""]
			var hv = vbox(0); hv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var core_name := lbl(P["n"], 26, T3.text_safe(pc), font_goth)
			var core_theme := lbl(P["theme"], 17, BONE2)
			var core_quote := str(P.get("quote", "")).strip_edges()
			if core_quote != "":
				var qtip := _wrap_words("\"%s\"" % core_quote)
				core_name.mouse_filter = Control.MOUSE_FILTER_PASS; core_name.tooltip_text = qtip
				core_theme.mouse_filter = Control.MOUSE_FILTER_PASS; core_theme.tooltip_text = qtip
			hv.add_child(core_name); hv.add_child(core_theme)
			if b_sync > 0 or int(C.META.stats.get("finishedRuns", 0)) > 0: hv.add_child(lbl(sync_line, 17, quiet))
			hd.add_child(hv); v.add_child(hd)
			var reroll := _find(acts, "boonReroll", _arg_of(acts, "boonReroll"))
			if d.get("hunter") == true: p.call("Hunter weakness exploited: a bonus protocol.", VERD)
			if not reroll.is_empty():
				var odds: Dictionary = C.ordinaryRarity(d["patron"], int(str(reroll[1]).get_slice(":", 1)))
				p.call("%s ordinary draws · Rare %d%% · Epic %d%%" % [P["short"], odds.rare, odds.epic], BONE2)
			elif d.get("hunter") != true: p.call(str(C.REWARD_DEF["boon"]), quiet)
			var offer = d["offer"]
			for i in range(offer.size()):
				var o = offer[i]; var b = C.BOONS[o["id"]]; var r = int(C.z0(o.get("r"))); var R0 = C.RARITY[r]; var duo = b.get("duo")
				var tag = ("Linked: " + " + ".join(PackedStringArray(duo.map(func(q): return str(C.PATRONS[q]["short"]))))) if C.jt(duo) else str(R0["n"])
				var fleet_line := _boon_fleet_line(o["id"], r)
				# The eligibility line already gives names and a count for matching equipment.
				if fleet_line.is_empty():
					var gaining := _boon_fleet_gain(o["id"], r)
					var total: int = R.fleet.size()
					if total == 0 or gaining.is_empty():
						fleet_line = "No added benefit: every ship is already at the limit." if total > 0 else "No eligible ships."
						tag += "  ·  0 eligible ships"
					elif gaining.size() == total:
						tag += "  ·  Fleet-wide (%d)" % total
					else:
						var names := ", ".join(gaining.slice(0, 3))
						if gaining.size() > 3: names += " and %d more" % (gaining.size() - 3)
						fleet_line = "Affects %d of %d ships: %s" % [gaining.size(), total, names]
				elif not fleet_line.begins_with("Affects "):
					tag += "  ·  0 eligible ships"
				add(v, reward_card("takeBoon", i, acts, RewardCard.dress(RewardFace.of(C, "boon", o["id"], r), k, pc).merged({"name": b["n"], "who": fleet_line,
					"tag": tag, "tag_col": BONE if C.jt(duo) else Color(R0["col"])})))   # the core's letter stands once, in the head
			v.add_child(foot([abtn("Reroll the offer (" + C.numstr(d.get("rerollCost", 0)) + (C.shopWord(d.get("rerollCost", 0)) if C.shopWord(d.get("rerollCost", 0)) != "" else " credits") + ", once)", "boonReroll", _arg_of(acts, "boonReroll"), false, false, acts)]))   # issue 4049 Package 2A: no Decline
		"eatCore":
			h2.call("The bio-fleet hungers.")
			p.call("We can eat one unsynced Core. Every bio-ship changes, and we lose its protocols for this run.", BONE2)
			for core in d["cores"]:
				var P = C.PATRONS[core]; var pc = Color(P["col"])
				var e_sync: float = C.favourOf(core); var e_tier: int = C.favourTier(core)
				var e_next = C.FAVOUR_TIERS[e_tier + 1] if e_tier + 1 < C.FAVOUR_TIERS.size() else null
				var e_tag := "%s · %s (%s%s)" % [str(P["glyph"]), str(C.FAVOUR_TIERS[e_tier]["n"]), C.numstr(e_sync), ("/" + C.numstr(e_next["at"])) if e_next != null else ""]
				add(v, reward_card("eatCore", core, acts, {"name": "Eat " + str(P["n"]), "effect": C.coreEatText(core), "tag": e_tag, "tag_col": pc,
					"mark": RewardCard.badge("core", k, pc, str(P["glyph"])), "who": "Every bio-ship in the fleet.", "figure": ""}))
			v.add_child(foot([abtn("Refuse", "refuseCoreEat", "", false, false, acts)]))
		"relic":
			h2.call("The flagship's vault" if d["boss"] else "Spoils of the elite"); p.call(str(C.REWARD_DEF["relic"]), quiet)
			for r in d["opts"]:
				add(v, reward_card("takeRelic", r, acts, RewardCard.dress(RewardCard.relic(C, r), k, HULL).merged({"name": C.relicName(r)})))
			v.add_child(foot([]))
		"promote":
			var s = d["ship"]; h2.call("Promotion")
			v.add_child(rich(esc(s["cap"]["full_name"]) + " of the [i]" + esc(s["name"]) + "[/i] is now " + esc(C.rankName(s["cap"])) + ".", 17)); p.call(str(C.REWARD_DEF["promotion"]), quiet)
			for pk in s["cap"]["offer"]: add(v, _perk_card(s, pk, acts))
			v.add_child(foot([]))
		"promotions":   # issue 4049 Package 2A: every promotion, after a battle or not, resolves on this one screen
			h2.call("Promotions")
			p.call(str(C.REWARD_DEF["promotion"]), quiet)
			for s in d["ships"]:
				v.add_child(T3.tick_divider(k, T3.UTILITY, true))
				v.add_child(rich("[b]" + esc(s["cap"]["full_name"]) + "[/b]  " + c(esc(C.rankName(s["cap"])), VERD) + "  " + esc(s["name"]), 18))
				for perk in s["cap"]["offer"]: add(v, _perk_card(s, perk, acts))
			v.add_child(foot([]))
		"retreat":
			# R381: a retreat goes back to the last stop and the fight stays on the map (this used to say the stop counts as cleared)
			var cost := "Carapace -10%" if C._is_chorus() else "Hull -10%"
			var strike := false
			if C.hunterRead() is Dictionary:
				var clock: Dictionary = C.hunterClockProjection(1)
				if clock.delta > 0: cost += " · Hunter +" + C.numstr(clock.delta)
				strike = clock.strike
				if strike: cost += " · Hunter strike"
			h2.call("Retreat?")
			p.call(cost, BLOOD if strike else BONE)
			p.call("Return to the last stop. The fight stays on the map.", BONE2)
			v.add_child(foot([abtn("Stay and fight", "c3retreatNo", "", false, false, acts), fin("Jump out", "c3retreatYes", "", acts)]))
		_:
			for a in acts: add(v, abtn(a[0] + " " + a[1], a[0], a[1], false, false, acts))
	if not md["kind"] in T3_DIALOGS: _well_text(v)   # an unlisted dialog keeps the older wells
	if not _pick_cards.is_empty(): _offer_commit(box, v)
	var actions: Control
	if md["kind"] == "victory" and not d["wrecks"].is_empty():
		v.add_child(_wreck_ledger.footer)
	var last := v.get_child(-1) as Control if v.get_child_count() > 0 else null
	if last != null and last.has_meta("modal_actions"):
		actions = last
		v.remove_child(actions)
		var lane := MarginContainer.new()   # the footer ends where the rows above it do
		lane.name = "FooterLane"
		lane.add_theme_constant_override("margin_right", int(bar_lane))
		lane.add_child(actions)
		stack.add_child(lane)
	# Fixed actions stay in reach while story, warnings and choice detail scroll.
	var fit := func():
		if not is_instance_valid(sc) or not is_instance_valid(v) or sc.is_queued_for_deletion(): return
		var reserved := (actions.get_combined_minimum_size().y + px(8)) if is_instance_valid(actions) else 0.0
		var tall := v.get_combined_minimum_size().y + px(8)
		if sc.has_meta("held_height"): tall = float(sc.get_meta("held_height"))   # an open dossier keeps the briefing's size (issue 4299)
		sc.custom_minimum_size.y = minf(maxf(px(48), view_size.y * (0.93 if narrative_modal else 0.9) - px(48) - reserved), tall)
	if is_instance_valid(actions): actions.minimum_size_changed.connect(fit, CONNECT_DEFERRED)
	v.minimum_size_changed.connect(fit, CONNECT_DEFERRED)
	fit.call()
	var first: Control
	# A victory with nothing to pick opens on Continue, not on its folded report's link (issue 4269).
	var paid: bool = md["kind"] == "victory" and d["wrecks"].is_empty() and not d.get("finale", false)
	if is_instance_valid(actions) and (paid or md["kind"] in ["intro", "sector", "saveFailed", "abandon", "brokenRun", "sell", "lineagePick", "lineageRespec", "retreat"]):
		first = _finish_button(actions) if paid or md["kind"] in ["intro", "sector", "saveFailed"] else ModalFocus.first_focusable(actions)
		if first == null: first = ModalFocus.first_focusable(actions)
	if _pick != null: first = _pick.commit   # nothing is selected yet, so the keyboard starts on the button that says so
	elif is_instance_valid(_dialog_keys) and _dialog_keys.has_method("first_focus"): first = _dialog_keys.first_focus()
	ModalFocus.attach(box, first)
	if not is_same(_dealt, C.modal_d):
		_dealt = C.modal_d
		var deal := T3.deal(box, _offer_cards(str(md["kind"])), k)
		if deal != null: deal.can_select_first = _can_select_first.bind(box)

var _dealt = null   # a rebuild of the same offer shows all its cards immediately
const REWARD_DIALOGS := ["boon", "relic", "promote", "promotions", "eatCore"]   # wide enough for a mark, the words and the figure
var _dialog_keys: Node = null   # a dialog with keys of its own (the refit picker): handle_key(e) gets them first

# The first confirm may select, never take a pick or press a different button such as Reroll.
func _can_select_first(box: Control) -> bool:
	if not is_same(_shown_modal, C.modal_d) or ModalFocus.top_panel() != box: return false
	var focus := get_viewport().gui_get_focus_owner()
	if is_instance_valid(_pick): return _pick.at < 0 and (focus == null or focus == _pick.commit)
	return is_instance_valid(_dialog_keys) and _dialog_keys.module == "" and (focus == null or focus == _dialog_keys.fit)

func _offer_cards(kind: String) -> Array:
	if is_instance_valid(_dialog_keys) and "cards" in _dialog_keys: return _dialog_keys.cards.values()
	return _pick_cards.map(func(p): return p[0]) if kind in REWARD_DIALOGS else []

# The select-then-confirm button joins the dialog's footer, last, where every commit sits.
func _offer_commit(box: Control, v: VBoxContainer) -> void:
	var act := str(_pick_cards[0][0].get_meta("press_act", ""))
	_pick = RewardPick.new()
	box.add_child(_pick)
	_pick.setup(_pick_cards.map(func(p): return p[0]), _pick_cards.map(func(p): return p[1]), act, k,
		_pick_kept[0] if is_same(_pick_kept[1], C.modal_d) else "")
	_pick_kept = [_pick.picked_key(), C.modal_d]
	_pick.picked.connect(func(key: String): _pick_kept[0] = key)
	var row := v.get_child(-1) as Control
	if row == null or not row.has_meta("modal_actions"):
		row = foot([])
		v.add_child(row)
	_pick.commit.size_flags_vertical = Control.SIZE_SHRINK_END
	row.add_child(_pick.commit)

func _perk_card(ship: Dictionary, perk: String, acts: Array) -> Control:
	return reward_card("takePerk", str(ship["uid"]) + ":" + perk, acts, RewardCard.dress(RewardFace.of(C, "perk", perk), k, VERD).merged({"name": C.PERKS[perk]["n"],
		"who": "%s on %s." % [ship["cap"]["full_name"], C.ship_with_article(str(ship["name"]))]}))

func _report_killmail(record: Dictionary) -> void:
	Killmail.open(modal_box, record, k, C.clsName, true)

# Issue 1402, layout A (Ryan's pick): the wreck ledger list, built by victory_salvage.gd. The key input, the footer hook
# and audio_check.gd read it here.
var _wreck_ledger: Control = null
# Kept here as the end mark of the _modal section that ui_spec_tests.js reads; the ledger build is in victory_salvage.gd.
func _salvage_choices(v: VBoxContainer, wrecks: Array, acts: Array, _width: float) -> void:
	VictorySalvage.salvage_choices(self, v, wrecks, acts)

# The captain escape words on the victory card, by faction (victory_salvage.gd). chorus_speech_tests.js reads this line
# here.
func _escape_line(fac: String) -> String:
	var escape_line: String = {
		"chorus": "Captain %s survived in a warm, detached spore-node.",
		"eclipse": "Captain %s streamed their backup clear before hull loss."
	}.get(fac, "Captain %s escaped, wounded.")
	return escape_line

# Every line of a dialog sits on a backing (ui_style.md 3): runs of plain words (labels, rich text, the title) are gathered
# into one well each, in place; choices, rows of buttons and blocks that already are wells stay as they are.
func _well_text(v: VBoxContainer) -> void:
	var kids = v.get_children(); var cur: VBoxContainer = null
	for ch in kids:
		var words = (ch is Label or ch is RichTextLabel) and not ch.has_meta("keep")
		if not words: cur = null; continue
		if cur == null:
			var w = blk(Color(0, 0, 0, 0), 8, 16, 12); v.add_child(w[0]); v.move_child(w[0], ch.get_index()); cur = w[1]
		v.remove_child(ch); cur.add_child(ch)

# Narrative modal layout helpers (issues 3597 & 3649): clear header/directive hierarchy,
# paragraph breathing room, tactical conditions strip, faction comms boxes, and outcome chips.
func _finish_button(host: Control) -> Control:
	for ch in host.get_children():
		if ch is Button and ch.visible and not ch.disabled and (ch.has_meta("finish") and ch.get_meta("finish")):
			return ch
	return null

func _fac_bar_col(fac: String) -> Color:
	match fac:
		"sunward": return UiF2.EMBER
		"meridian": return GS.FAC_HEGEMONY
		"hullbreakers": return GS.FAC_CORSAIR
		"chorus": return GS.FAC_CHORUS
		"glasswrights": return GS.FAC_ITHAR
		"eclipse": return GS.FAC_DEATHLESS
	return UiF2.STEEL_LIGHT

func _comms_accent(speaker: String, default_fac: String) -> Color:
	var sp := speaker.strip_edges()
	if sp == "Hunger": return BLOOD
	if sp == "Memory": return GS.FAC_CHORUS
	if C != null and C.RUN != null:
		var N = C.hunterRead()
		if N is Dictionary:
			var nm := str(N.get("name", "")).strip_edges()
			if nm != "" and sp.contains(nm):
				return _fac_bar_col(str(N.get("fac", "")))
	return _fac_bar_col(default_fac)

func _condition_chip(words: Control, detail: String) -> ExplainChip:
	var chip := ExplainChip.new()
	chip.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	chip.setup(words, detail, k)
	return chip

func _ship_fits_cap(tpl: String, use_default_cp: bool) -> bool:
	if C == null or C.RUN == null or not C.HULLS.has(tpl): return true
	var raw_cp = C.HULLS[tpl].get("cp")
	var ship_cp: float = float(C.or_(raw_cp, 1)) if use_default_cp else float(raw_cp)
	return C.fleetCP() + ship_cp <= C.commandCap()

func _has_available_relic() -> bool:
	if C == null or C.RUN == null: return true
	return not C.relicPool().is_empty()

func _upgrade_one_gains_mk() -> bool:
	if C == null or C.RUN == null: return true
	var fleet = C.RUN.get("fleet")
	if not (fleet is Array) or fleet.is_empty(): return false
	var srt: Array = C.ssort(fleet.duplicate(), func(a, b): return float(a["hp"]) / maxf(1.0, float(C.derive(a)["maxHp"])) - float(b["hp"]) / maxf(1.0, float(C.derive(b)["maxHp"])))
	return float(srt[0].get("mk", 1)) < 3.0

func _sector_conditions_strip(enemy_fac: String, F: Dictionary, cond, intro: bool, is_ch: bool) -> PanelContainer:
	return SectorBriefing.conditions_strip(self, enemy_fac, F, cond, intro, is_ch)

func _event_choice_text(o: Dictionary) -> Dictionary:
	var cost: float = C.eventOptCost(o)
	var label := str(o.get("display", o.get("l", "")))   # l is also the saved campaign action identity
	var detail: String = str(o.get("s", "")) + C.relicTradeNote(o)
	var effect = o.get("r")
	if effect is Dictionary and C.jt(effect.get("loseMod")):
		var trade: Dictionary = C.refitTradePreview(cost, o)
		label = trade["label"]
		detail = trade["detail"]
	if effect is Dictionary and C.jt(effect.get("wingPerk")):
		var carrier = C.wingPerkTarget()
		if carrier != null: detail = str(carrier["name"]) + " gains a veteran wing perk."
		elif C.fleetKit().get("carrier"): detail = "Every carrier already has three wing perks."
		else: detail = "You need a carrier to train a wing."
	if C.intelPurchaseBlocked(o.get("r")):
		detail = C.INTEL_EXHAUSTED
	else:
		if effect is Dictionary and C.jt(effect.get("hunterIntel")) and C.hunterUnrevealed() == null:
			detail = _exhausted_intel_detail(o)
		if cost > C.hullFunds():
			detail += " (not enough " + C.hullWord() + ")"
	return {"label": label, "detail": detail}

# Issue 4299 (B8): the Hunter clock is taught after the first battle. Until then a choice says what it means, with no figure.
func _taught_chips(o) -> Array:
	var chips := _event_outcome_chips(o)
	if int(C.RUN.get("stats", {}).get("battles", 0)) >= 1: return chips
	var out := []
	for chip in chips:
		if not str(chip[0]).begins_with("Hunter clock"): out.append(chip)
		elif str(chip[0]).begins_with("Hunter clock +"):
			out.append(["Draws the Hunter", BLOOD, BLOOD, "A hunter is tracking this fleet. This choice brings them closer. The map shows how close after your first battle.", {"side": "cost", "icon": "hunter"}])
	return out
func _event_outcome_chips(o: Dictionary) -> Array:
	var out: Array = []
	var is_ch: bool = C != null and bool(C._is_chorus())
	var cur := "biomass" if is_ch else "credits"
	var cash := "bio_cost" if is_ch else "coins"
	var r = o.get("r")
	var required_fac = o.get("need", {}).get("fac")
	if C.jt(required_fac) and not C.needMet({"fac": required_fac}): return out
	if r is String and r == "derelictProbe":
		out.append(["60%: Refit +40 " + cur, VERD, VERD, "A successful probe puts a random refit in the hold.", {"side": "gain", "odds": "60%", "icon": "refit", "fig": "+1", "also": [cash, "+40"]}])
		out.append(["40%: 1 bio-ship loses up to 25% carapace" if is_ch else "40%: 1 ship loses up to 25% hull", BLOOD, BLOOD, "The ship covering the retreat is chosen at random.", Equation.one_of(C, 0.25).merged({"line": 1, "odds": "40%"})])
		out.append(["40%: +20 " + cur, VERD, VERD, "You still recover this amount if a ship takes damage.", {"side": "gain", "line": 1, "icon": cash, "tone": &"money", "fig": "+20"}])
		return out
	if r is Dictionary:
		var eff_cost: float = C.eventOptCost(o)
		var has_ship: bool = C.jt(r.get("ship")) and C.HULLS.has(r["ship"])
		var ship_tp: String = str(C.equivHull(r["ship"], C.RUN.get("fac"))) if (has_ship and C.RUN != null) else (str(r["ship"]) if has_ship else "")
		var ship_fits: bool = (not has_ship) or _ship_fits_cap(ship_tp, false)
		var ship_refunds_cost: bool = has_ship and (not ship_fits) and eff_cost > 0.0
		var funds := "You have %s %s before this choice." % [C.numstr(C.hullFunds()), cur]
		if eff_cost > 0.0 and not ship_refunds_cost:
			out.append(["-" + C.numstr(eff_cost) + " " + cur, EMBER, EMBER, funds, {"side": "cost", "icon": cash, "fig": "-" + C.numstr(eff_cost)}])
		if C.jt(r.get("payMod")): out.append(["-1 Hold refit", EMBER, EMBER, "The first refit in your hold is used up.", {"side": "cost", "icon": "refit", "fig": "-1"}])
		if C.jt(r.get("payRelic")): out.append(["Give up salvage", EMBER, EMBER, "You lose the fleet bonus from the salvage you trade.", {"side": "cost", "icon": "crate", "fig": "-1"}])
		if C.jt(r.get("loseMod")):
			var trade: Dictionary = C.refitTradePreview(eff_cost, o)
			if not trade["chip"].is_empty():
				out.append([trade["chip"], EMBER, EMBER, trade["detail"], {"side": "cost", "icon": "refit", "fig": "-1"} if trade["chip"].begins_with("-") else {"side": "flat"}])
		if C.jt(r.get("payXp")): out.append(["Flagship loses up to " + C.numstr(r["payXp"]) + " XP", BLOOD, BLOOD, "The flagship keeps its current rank.", {"side": "cost", "icon": "xp_award", "flag": 1, "fig": "-" + C.numstr(r["payXp"]), "hover": "The flagship loses up to %s XP and keeps its current rank." % C.numstr(r["payXp"])}])
		if C.jt(r.get("cred")): out.append(["+" + C.numstr(r["cred"]) + " " + cur, VERD, VERD, funds, {"side": "gain", "icon": cash, "tone": &"money", "fig": "+" + C.numstr(r["cred"])}])
		if C.jt(r.get("xp")): out.append(["+" + C.numstr(r["xp"]) + (" XP bio-fleet" if is_ch else " XP fleet"), VERD, VERD, "Every ship gains experience toward its next rank.", {"side": "gain", "icon": "xp_award", "fig": "+" + C.numstr(r["xp"])}])
		if C.jt(r.get("xpLow")): out.append(["+" + C.numstr(r["xpLow"]) + " XP lowest", VERD, VERD, "The ship with the least experience gets the whole award.", {"side": "gain", "icon": "xp_award", "fig": "+" + C.numstr(r["xpLow"])}])
		if C.jt(r.get("xpTop")): out.append(["+" + C.numstr(r["xpTop"]) + " XP senior", VERD, VERD, "The ship with the most experience gets the whole award.", {"side": "gain", "icon": "xp_award", "fig": "+" + C.numstr(r["xpTop"])}])
		if C.jt(r.get("healAll")):
			var h_lbl: String = ("Full regrowth" if is_ch else "Full repair") if float(r["healAll"]) >= 1.0 else ("+" + str(C.pct(r["healAll"])) + (" regrowth" if is_ch else " repair"))
			out.append([h_lbl, VERD, VERD, "Each damaged ship recovers up to its own maximum.", {"side": "gain", "icon": "repair", "fig": C.pct(minf(1.0, r["healAll"]))}])
		if C.jt(r.get("repairOne")): out.append(["Full regrowth (1)" if is_ch else "Full repair (1)", VERD, VERD, "The most damaged ship gets priority. A separate upgrade goes first.", {"side": "gain", "icon": "repair", "count": "x1", "fig": "100%"}])
		if C.jt(r.get("upgradeOne")):
			if _upgrade_one_gains_mk():
				out.append(["Mk upgrade + regrowth" if is_ch else "Mk upgrade + repair", VERD, VERD, "The ship with the lowest fraction of health gains a Mark and recovers fully.", {"side": "gain", "icon": "repair", "count": "x1", "fig": "100%", "word": "+1 Mk"}])
			else:
				out.append(["Full regrowth (Mk III)" if is_ch else "Full repair (Mk III)", VERD, VERD, "The most damaged ship is already at the highest Mark.", {"side": "gain", "icon": "repair", "count": "x1", "fig": "100%"}])
		if C.jt(r.get("gamble")): out.append(["50% +30% " + ("regrowth" if is_ch else "repair"), EMBER, EMBER, "If the gamble fails, no ship recovers damage.", {"side": "gain", "odds": "50%", "icon": "repair", "fig": "30%"}])
		if C.jt(r.get("mod")): out.append(["+1 Refit", VERD, VERD, "A random refit goes into the hold. Fit it later from Fleet and refits.", {"side": "gain", "icon": "refit", "fig": "+1"}])
		if C.jt(r.get("modId")) and C.MODULES.has(r["modId"]): out.append(["Refit: " + T3.title_case(C.modName(r["modId"])), VERD, VERD, str(C.MODULES[r["modId"]]["d"]), {"side": "gain", "icon": "refit", "fig": "+1", "hover": "You gain the refit %s. %s" % [T3.title_case(C.modName(r["modId"])), C.MODULES[r["modId"]]["d"]]}])
		if C.jt(r.get("relic")):
			if _has_available_relic():
				out.append(["Vault salvage", VERD, VERD, "You gain a random piece of salvage for the rest of this run.", {"side": "gain", "icon": "crate", "fig": "+1"}])
			else:
				out.append(["+80 " + cur, VERD, VERD, "No eligible salvage remains. You receive payment instead.", {"side": "gain", "icon": cash, "tone": &"money", "fig": "+80"}])
		if has_ship:
			if ship_fits:
				var ship_lbl: String = ("+1 Veteran bio-ship" if is_ch else "+1 Veteran ship") if C.jt(r.get("vet")) else ("+1 Bio-ship" if is_ch else "+1 Ship")
				if eff_cost > 0.0 and C.HULLS.has(ship_tp): ship_lbl += ": " + str(C.HULLS[ship_tp]["n"])
				out.append([ship_lbl, VERD, VERD, str(C.HULLS[ship_tp]["n"]) + " joins your fleet immediately.", {"side": "gain", "hull": Equation.code(C, ship_tp), "fig": "+1", "word": "Veteran" if C.jt(r.get("vet")) else ""}])
			else:
				out.append(["No command points", EMBER, EMBER, "This ship would exceed your fleet's command limit.", {"side": "flat", "icon": "cp_slot", "tone": &"warn", "fig": "%s/%s" % [C.numstr(C.fleetCP()), C.numstr(C.commandCap())]}])
				if ship_refunds_cost:
					out.append([C.numstr(eff_cost) + " " + cur + " returned", UiF2.STEEL_LIGHT, BONE, "You keep the payment because the ship cannot join your fleet.", {"side": "gain", "icon": cash, "tone": &"money", "fig": C.numstr(eff_cost), "word": "Returned"}])
		if C.jt(r.get("shipRaw")) and C.HULLS.has(r["shipRaw"]):
			if _ship_fits_cap(str(r["shipRaw"]), true):
				var raw_lbl: String = ("+1 Veteran bio-ship" if is_ch else "+1 Veteran ship") if C.jt(r.get("vet")) else ("+1 Bio-ship" if is_ch else "+1 Ship")
				out.append([raw_lbl, VERD, VERD, str(C.HULLS[r["shipRaw"]]["n"]) + " joins your fleet immediately.", {"side": "gain", "hull": Equation.code(C, r["shipRaw"]), "fig": "+1", "word": "Veteran" if C.jt(r.get("vet")) else ""}])
			else:
				out.append(["No command points", EMBER, EMBER, "This ship would exceed your fleet's command limit.", {"side": "flat", "icon": "cp_slot", "tone": &"warn", "fig": "%s/%s" % [C.numstr(C.fleetCP()), C.numstr(C.commandCap())]}])
				out.append(["+40 " + cur, VERD, VERD, "You receive payment in place of the ship.", {"side": "gain", "icon": cash, "tone": &"money", "fig": "+40"}])
		if C.jt(r.get("wingPerk")) and C.wingPerkTarget() != null: out.append(["Wing veteran perk", VERD, VERD, str(C.wingPerkTarget()["name"]) + " gains a perk for its wings.", {"side": "gain", "icon": "wings", "fig": "+1"}])
		if C.jt(r.get("hunterIntel")) and C.hunterUnrevealed() != null: out.append(["Hunter weakness", VERD, VERD, "Reveal a weakness you can exploit when you fight the Hunter.", {"side": "gain", "icon": "focus", "tone": &"hunter", "fig": "+1"}])
		if C.jt(r.get("hunterClock")):
			var projected: Dictionary = C.hunterClockProjection(r["hunterClock"])
			var clk := float(projected["delta"])
			var pips := {"icon": "hunter", "fig": ("+" if clk > 0.0 else "") + C.numstr(clk), "pips": [float(projected["value"]) - clk, float(projected["value"]), float(C.HUNTER_CLOCK)]}
			var clock := "After this choice the Hunter clock reads %s of %s." % [C.numstr(projected["value"]), C.numstr(C.HUNTER_CLOCK)]
			if clk > 0.0: out.append(["Hunter clock +" + C.numstr(clk), BLOOD, BLOOD, clock, pips.merged({"side": "cost"})])
			elif clk < 0.0: out.append(["Hunter clock " + C.numstr(clk), VERD, VERD, clock, pips.merged({"side": "gain"})])
			else: out.append(["Hunter clock unchanged", UiF2.STEEL_LIGHT, BONE, clock, {"side": "flat"}])
			if projected["strike"]: out.append(["Hunter strike", BLOOD, BLOOD, "The Hunter will intercept your fleet.", {"side": "cost", "icon": "hunter", "also": ["hunter_clock", ""]}])
		if C.jt(r.get("dmgFlag")): out.append(["Flagship loses up to " + C.pct(r["dmgFlag"]), BLOOD, BLOOD, "Damage comes from maximum health and cannot destroy the flagship.", {"side": "cost", "hull": Equation.outline(C, "flag"), "lose": r["dmgFlag"], "flag": 1, "fig": "-" + C.pct(r["dmgFlag"])}])
		if C.jt(r.get("dmgOne")): out.append([("1 bio-ship loses up to " if is_ch else "1 ship loses up to ") + C.pct(r["dmgOne"]), BLOOD, BLOOD, "A random ship takes damage but cannot be destroyed by this choice.", Equation.one_of(C, r["dmgOne"])])
		if C.jt(r.get("dmgBig")): out.append([("Heaviest bio-ship loses up to " if is_ch else "Heaviest loses up to ") + C.pct(r["dmgBig"]), BLOOD, BLOOD, "The ship that uses the most command points takes the damage.", {"side": "cost", "hull": Equation.outline(C, "heavy"), "lose": r["dmgBig"], "fig": "-" + C.pct(r["dmgBig"])}])
		if C.jt(r.get("dmgAll")): out.append([("Each bio-ship loses up to " if is_ch else "Each ship loses up to ") + C.pct(r["dmgAll"]) + (" carapace" if is_ch else " hull"), BLOOD, BLOOD, "Each ship takes damage based on its own maximum health. All survive.", {"side": "cost", "hull": Equation.outline(C), "lose": r["dmgAll"], "count": "x%d" % C.RUN["fleet"].size(), "fig": "-" + C.pct(r["dmgAll"])}])
		if C.jt(r.get("ambush")): out.append(["Next ordinary patrol: elite ambush", BLOOD, BLOOD, "The next ordinary patrol becomes an elite fight.", {"side": "cost", "icon": "war_banner", "word": "Later"}])
		if C.jt(r.get("fight")):
			if str(r.get("fightGrade", "")) == "boss":
				out.append(["Boss-grade battle", BLOOD, BLOOD, "This choice starts a fight against a fleet as strong as a sector boss.", {"side": "cost", "icon": "gate_skull", "word": "Boss"}])
				if C.eventFightWeakened(r): out.append(["Guard weakened", VERD, VERD, "Your earlier choice reduces the strength of the defending fleet.", {"side": "gain", "icon": "gate_skull", "word": "Weaker"}])
			else:
				out.append(["Elite battle", BLOOD, BLOOD, "This choice starts a fight against a veteran fleet.", {"side": "cost", "icon": "war_banner", "word": "Elite"}])
			if C.jt(r.get("winCred")): out.append(["Win: salvage +" + C.numstr(r["winCred"]) + " " + cur, VERD, VERD, "You receive this payment only if you win the fight.", {"side": "then", "icon": cash, "tone": &"money", "fig": "+" + C.numstr(r["winCred"])}])
			if C.jt(r.get("winMod")): out.append(["Win: salvage + refit", VERD, VERD, "You receive the refit only if you win the fight.", {"side": "then", "icon": "refit", "fig": "+1"}])
			if r.get("winQueue") is Dictionary:
				var wstops := maxi(1, int(r["winQueue"].get("afterStops", 1)))
				out.append(["Win follow-up: %d %s" % [wstops, "stop" if wstops == 1 else "stops"], BLUE, BLUE, "Winning this fight unlocks another encounter along your route.", {"side": "then", "next": 1, "hover": "Winning this fight leads to a later encounter in %d %s." % [wstops, "stop" if wstops == 1 else "stops"]}])
		if r.get("queue") is Dictionary:
			var qstops := maxi(1, int(r["queue"].get("afterStops", 1)))
			var qstate = r["queue"].get("state")
			if r["queue"].get("evId") == "chain_factor_2":
				var due: String = C.numstr(C.factorRepayment(qstate))
				out.append([("Shed " if is_ch else "Repay ") + due + " " + cur + " in %d stops" % qstops, EMBER, EMBER, "Keep enough funds in reserve for the return visit.", {"side": "cost", "icon": cash, "fig": "-" + due, "word": "in %d" % qstops, "hover": "This is due in %d stops. Keep enough funds in reserve for the return visit." % qstops}])
			else:
				out.append(["Follow-up: %d %s" % [qstops, "stop" if qstops == 1 else "stops"], BLUE, BLUE, "This choice sets up a later encounter along your route.", {"side": "gain", "next": 1, "hover": "Later encounter in %d %s." % [qstops, "stop" if qstops == 1 else "stops"]}])
			if qstate is Dictionary and qstate.has("silenced"):
				out.append(["Vault guard weakened", VERD, VERD, "The vault will be easier to attack when you return.", {"side": "gain", "icon": "gate_skull", "word": "Weaker"}] if bool(qstate["silenced"]) else ["Vault guard alert", BLOOD, BLOOD, "The vault will be ready for your return.", {"side": "cost", "icon": "gate_skull", "word": "Alert"}])
		if C.jt(r.get("power")): out.append(["Flagship +25% dmg", VERD, VERD, "Only the flagship's weapons gain damage for the next battle.", {"side": "gain", "icon": "crit", "flag": 1, "fig": "+25%"}])
		if C.jt(r.get("dmgPctUp")): out.append(["Fleet +10% dmg", VERD, VERD, "The bonus applies to the next battle only.", {"side": "gain", "icon": "crit", "fig": "+10%"}])
		if C.jt(r.get("dmgPctDown")): out.append(["Fleet -10% dmg", BLOOD, BLOOD, "The penalty lasts for the next battle only.", {"side": "cost", "icon": "crit", "fig": "-10%"}])
		if C.jt(r.get("syncDown")): out.append(["Sync off rd 1", BLOOD, BLOOD, "Synchronized fire returns in round two of the next battle.", {"side": "cost", "icon": "chain", "cut": 1}])
		if C.jt(r.get("core")): out.append(["Free protocol offer", VERD, VERD, "Choose one protocol without paying for it.", {"side": "gain", "icon": "command", "fig": "+1"}])
	var fl = o.get("fl")
	if (fl is Dictionary and C.jt(fl.get("ch_hunger"))) or str(o.get("flag", "")) == "ch_hunger":
		out.append(["Silences Memory", BLOOD, BLOOD, "This choice changes how the Chorus remembers this encounter.", {"side": "cost", "word": "Silences Memory"}])
	if out.is_empty() and r is Dictionary:
		if C.jt(r.get("hunterIntel")) and C.hunterUnrevealed() == null:
			out.append(["No new intel", UiF2.STEEL_LIGHT, BONE2, C.INTEL_EXHAUSTED, {"side": "flat", "word": "No new intel"}])
		elif C.jt(r.get("wingPerk")) and C.wingPerkTarget() == null:
			out.append(["No eligible carrier", UiF2.STEEL_LIGHT, BONE2, "You need a carrier that can still gain a wing perk.", {"side": "flat", "word": "No eligible carrier"}])
		elif r.is_empty():
			out.append(["No immediate cost or gain", UiF2.STEEL_LIGHT, BONE2, "You move on without changing your fleet or funds now.", {"side": "flat", "word": "SAFE"}])
	return out

func _exhausted_intel_detail(o: Dictionary) -> String:
	var other := PackedStringArray()
	for ch in _taught_chips(o):
		var label := str(ch[0])
		if label != "No new intel" and label != "Hunter weakness":
			other.append(label)
	if other.is_empty():
		return C.INTEL_EXHAUSTED
	return C.INTEL_EXHAUSTED + " Remaining effect: " + ", ".join(other) + "."

func _event_header(ev: Dictionary, screen: String, show_charge := true) -> Control:
	var box := vbox(6); box.set_meta("keep", true); box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var arc_name := str(ev.get("arc_name", "")).strip_edges()
	var kicker_txt := arc_name.to_upper() if arc_name != "" else ("FOLLOW-UP ENCOUNTER" if bool(ev.get("queuedOnly", false)) else "SECTOR ENCOUNTER")
	var kicker := _plain(kicker_txt, screen, "kicker", UiF2.EMBER_CORE if arc_name != "" else BONE3, GS.medium(), "hint")
	kicker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(kicker)
	var title_txt := str(ev.get("t", "")).strip_edges()
	if title_txt != "":
		var heading := _plain(title_txt.to_upper(), screen, "title", UiF2.TEXT_BRIGHT, font_goth, "display")
		heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(heading)
	var charge := str(ev.get("charge", "")).strip_edges() if show_charge else ""
	if charge != "":
		box.add_child(gap(2))
		box.add_child(_event_callout(charge, screen, "body", BONE, UiF2.EMBER, "hint", 4, Color(0.08, 0.068, 0.055, 0.85)))
	box.add_child(gap(2))
	return box

func _event_callout(text: String, screen: String, role: String, col: Color, bar_col: Color, style := "body", line_sp: int = 4, bg_col := Color.TRANSPARENT) -> Control:
	var p := PanelContainer.new(); p.set_meta("keep", true)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiF2.recess(p, k, 14, 8 if bg_col.a > 0.0 else 4, bar_col)
	var inner := vbox(6); inner.mouse_filter = Control.MOUSE_FILTER_IGNORE; inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for block in Kit.text_blocks(text, Kit.text_cap(screen, role)[0]):
		var l := _plain(block, screen, role, col, null, style)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_constant_override("line_spacing", px(line_sp))
		inner.add_child(l)
	p.add_child(inner)
	return p

func _is_comms_quote(line: String) -> bool:
	if not line.ends_with("\""): return false
	var sep := line.find(": \"")
	return sep > 0 and sep <= 64 and not line.left(sep).contains(".")

func _parse_comms_quote(line: String) -> Array:
	var sep := line.find(": \"")
	return [line.left(sep).strip_edges(), line.substr(sep + 2).strip_edges()]

func _comms_quote_box(speaker: String, dialogue: String, screen: String, role: String, accent_col: Color) -> Control:
	var quote: Array = Dialog.accent(accent_col, k)
	var row: HBoxContainer = quote[0]
	row.set_meta("keep", true)
	row.set_meta("comms_box", true)
	var inner: VBoxContainer = quote[1]
	inner.add_theme_constant_override("separation", px(5))
	var sp_col := accent_col.lerp(UiF2.TEXT_BRIGHT, 0.50)
	var sp_lbl := _plain(speaker.to_upper(), screen, "speaker", sp_col, GS.medium(), "hint")
	sp_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inner.add_child(sp_lbl)
	for block in Kit.text_blocks(dialogue, Kit.text_cap(screen, role)[0]):
		var dl := _plain(block, screen, role, UiF2.TEXT_BRIGHT, null, "body")
		dl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		dl.add_theme_constant_override("line_spacing", px(5))
		inner.add_child(dl)
	return row

func _event_story_well(body: String, screen: String) -> Control:
	var w = blk(Color.TRANSPARENT, 14, 20, 16)
	w[0].set_meta("keep", true); w[0].set_meta("story_block", true)
	w[0].size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var inner: VBoxContainer = w[1]
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var def_fac := str(C.RUN.get("fac", "")) if (C != null and C.RUN != null) else ""
	for raw in body.split("\n", false):
		var para_txt := raw.strip_edges()
		if para_txt.is_empty(): continue
		if _is_comms_quote(para_txt):
			var parsed := _parse_comms_quote(para_txt)
			inner.add_child(_comms_quote_box(parsed[0], parsed[1], screen, "story", _comms_accent(parsed[0], def_fac)))
		else:
			for block in Kit.text_blocks(para_txt, Kit.text_cap(screen, "story")[0]):
				var l := _plain(block, screen, "story", BONE, null, "body")
				l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				l.add_theme_constant_override("line_spacing", px(5))
				inner.add_child(l)
	return w[0]

func _event_result_well(lines: Array, screen: String) -> Control:
	var w = blk(Color.TRANSPARENT, 12, 20, 16)
	w[0].set_meta("keep", true)
	w[0].size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var inner: VBoxContainer = w[1]
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in range(lines.size()):
		var txt := str(lines[i]).strip_edges()
		if txt.is_empty(): continue
		var col := BONE if i == 0 else BONE2
		for block in Kit.text_blocks(txt, Kit.text_cap(screen, "body")[0]):
			var l := _plain(block, screen, "body", col, null, "body")
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			l.add_theme_constant_override("line_spacing", px(5))
			inner.add_child(l)
	return w[0]

func _modal_rule(top_gap: float = 4.0, bot_gap: float = 4.0) -> Control:
	var box := vbox(0); box.set_meta("keep", true); box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if top_gap > 0.0: box.add_child(gap(top_gap))
	var r := ColorRect.new(); r.color = GS.SHEET_HAIR
	r.custom_minimum_size = Vector2(0, maxi(1, px(1)))
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(r)
	if bot_gap > 0.0: box.add_child(gap(bot_gap))
	return box

# Esc goes Back on the start pages (issue 1217): the first enabled action of the page's list below, the same action its
# Back button runs. The flagship aspect page has no back action yet (phase 4 adds one to both twins), so Esc does nothing
# there until then.
const BACK_ACTS := ["title", "backToSetup"]
# Issue 1448: confirms that take a reward or promotion perk, or buy a hull, play the built reward chime
# (cues.json ui_reward) in place of the plain confirm.
const REWARD_ACTS := ["takeMod", "takeBoon", "takeSalvage", "takePerk", "buyHull"]
# Names the action a button runs, so the player-path recorder presses the real button (and hears its cue) instead of
# calling the action under it (issue 1448: SND1C's reward picks were silent because the recorder skipped the buttons).
static func press_tag(b: Control, act: String, arg) -> void:
	b.set_meta("press_act", act); b.set_meta("press_arg", str(arg))
func cue_role(act: String, fallback: String) -> String:
	# Issue 4153: every yard order has a sound of its own. A refit seats in the heavy socket, so it no longer sounds like a
	# repair; a hull's next Mark chimes as a bought hull does; naming the flagship latches like any confirmed order.
	if act in ["buyMod", "buyFitMod", "lateBuy", "sellShip", "sellConfirm"]: return "purchase"
	if act in ["repair", "repairAll", "repairStop"]: return "install"
	if act in ["takeRelic", "equip", "fitRewardRefit", "fitWreckRefit", "fitBoughtRefit"]: return "relic"
	if act == "setFlagship": return "primary"
	if act in REWARD_ACTS or act == "upgradeMk": return "reward"
	if act in BACK_ACTS: return "back"
	return fallback
# The cue for a key that did a screen's job (issue 1448): Esc sounds like Back, Enter or Space like the finishing action.
func _key_cue(e: InputEventKey) -> void:
	Kit.play("ui_cancel" if e.keycode == KEY_ESCAPE else ("ui_confirm" if KeyBindings.is_menu_confirm(e.keycode) else "ui_click"))
const ESC_BACK := {"admiral": [["title", ""]], "aspect": [["backToSetup", ""]], "legacy": [["title", ""]], "help": [["title", ""]], "lineage": [["progTab", "mastery"]]}
func esc_back() -> bool:
	if C == null or C.modal_d != null: return false
	var kind := str(C.page.get("kind", ""))
	if kind == "admiral" and desk_opts_open: close_run_options(); return true
	if not ESC_BACK.has(kind): return false
	for pair in ESC_BACK[kind]:
		var found = _find(C.page.get("acts", []), pair[0], pair[1])
		if not found.is_empty() and found[2] == 1:
			Kit.play("ui_cancel"); _campaign_action(pair[0], pair[1]); return true
	return false
func _input(e: InputEvent) -> void:
	if e is InputEventKey and e.pressed and not e.echo and e.keycode == KEY_ESCAPE and _overlay != "":
		var top := ModalFocus.top_panel()
		if top != null and is_instance_valid(_map_overlay_panel) and _map_overlay_panel.is_ancestor_of(top):
			get_viewport().set_input_as_handled()
			_close_overlay()
		return
	if not (e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT): return
	# A route expands after the first click. Its original hit area owns the second click of that pair.
	var route := _route_click_id
	_route_click_id = ""
	if route == "" or route != picked or not e.double_click or not _route_click_rect.has_point(e.position): return
	if C == null or C.page.get("kind") != "map" or C.modal_d != null or _overlay != "" or not root.visible or ModalFocus.covered(self) or map3d._flying: return
	get_viewport().set_input_as_handled()
	_confirm_map_jump()

func _unhandled_input(e: InputEvent) -> void:
	if C == null or not root.visible or not (e is InputEventKey) or not e.pressed or e.echo: return
	if ModalFocus.covered(self): return   # issue 1559 item 5: Career (or another overlay) over the page has the keys
	if ModalFocus.top_panel() is Killmail: return
	if KeyBindings.is_typing(self): return   # issue 4320: a name or a note being typed keeps its Space and Enter
	# A modal action can replace the offer before its new controls have been drawn.
	if not is_same(C.modal_d, _shown_modal):
		get_viewport().set_input_as_handled()
		return
	if e.keycode == KEY_ESCAPE and esc_back(): get_viewport().set_input_as_handled(); return
	if C.modal_d == null and C.page.get("kind") == "fleet" and is_instance_valid(fleet_manifest):
		if fleet_manifest.handle_key(e): _key_cue(e); get_viewport().set_input_as_handled(); return
	if C.modal_d == null and C.page.get("kind") == "map":   # the map: Esc shuts a slide-over, 1 to 9 pick a route, Enter flies it
		if _overlay != "":
			if e.keycode == KEY_ESCAPE: _close_overlay(); get_viewport().set_input_as_handled()
			return
		var rn = e.keycode - KEY_1
		if rn < 0 or rn >= 9: rn = e.keycode - KEY_KP_1
		# Issue 2463: no blind route pick under the "Preparing the sector" cover; Enter and Space still queue the Jump
		# for the pick made before it, which runs once the cover lifts (issue 1448)
		if rn >= 0 and rn < 9 and is_instance_valid(map3d) and map3d.get("loading") == true:
			get_viewport().set_input_as_handled(); return
		if rn >= 0 and rn < 9 and rn < _routes.size():
			if str(_routes[rn]["id"]) != picked: Kit.play(Kit.HOVER_CUE)
			map3d.clear_keyboard_preview()
			pick_route(str(_routes[rn]["id"])); get_viewport().set_input_as_handled(); return
		# Issue 4328: a highlighted toolbar button (Map Key, Refits, Save and Quit) takes its own Enter or Space, never a Jump
		if KeyBindings.is_menu_confirm(e.keycode) and not RewardPick.enter_is_spoken_for(get_viewport()):
			_confirm_map_jump(); get_viewport().set_input_as_handled(); return
	if C.modal_d == null and C.page.get("kind") == "lineage" and is_instance_valid(_page_pick):   # a digit picks a skill, Enter or Space records it
		var ln = e.keycode - KEY_1
		if ln < 0 or ln >= 9: ln = e.keycode - KEY_KP_1
		if ln >= 0 and ln < 9 and _page_pick.select_by_key(ln): get_viewport().set_input_as_handled(); return
		if KeyBindings.is_menu_confirm(e.keycode) and _page_pick.at >= 0 and not RewardPick.enter_is_spoken_for(get_viewport()):
			_page_pick.confirm(); get_viewport().set_input_as_handled(); return
	if C.modal_d == null and C.page.get("kind") == "end" and is_instance_valid(debrief):
		if debrief.handle_key(e): _key_cue(e); get_viewport().set_input_as_handled(); return
	if C.modal_d != null and KeyBindings.is_menu_confirm(e.keycode) and RewardPick.enter_is_spoken_for(get_viewport()): return
	if C.modal_d != null and is_instance_valid(_wreck_ledger) and _wreck_ledger.is_visible_in_tree():
		if _wreck_ledger.handle_key(e):
			# Enter takes the salvage, so it chimes like the reward it takes (issue 1448); picking keys only click.
			if KeyBindings.is_menu_confirm(e.keycode): Kit.play(Kit.press_cue(cue_role("takeSalvage", "quiet")))
			else: _key_cue(e)
			get_viewport().set_input_as_handled(); return
	if C.modal_d != null:
		var acts = _modal_acts
		if e.keycode == KEY_ESCAPE:
			for a in acts:   # issue 1559 item 26: the relic pick's Back (eventBack) answers Esc too
				if a[2] == 1 and a[0] in ["closeModal", "c3retreatNo", "eventBack", "keepBoughtRefit"]:
					Kit.play("ui_cancel"); C.act(a[0], a[1]); get_viewport().set_input_as_handled(); return
		if is_instance_valid(_dialog_keys) and _dialog_keys.handle_key(e): get_viewport().set_input_as_handled(); return
		var n = e.keycode - KEY_1
		if n < 0 or n >= 9: n = e.keycode - KEY_KP_1   # the keypad's digits too, as on the map (item 26)
		if n >= 0 and n < 9 and is_instance_valid(_pick):   # issue 4299 (A5): a digit selects, Enter confirms
			_pick.select_by_key(n)
			get_viewport().set_input_as_handled(); return
		if e.keycode == KEY_R:
			for a in acts:
				if a[2] == 1 and a[0] == "boonReroll":
					Kit.play(Kit.press_cue("quiet")); _campaign_action(a[0], a[1]); get_viewport().set_input_as_handled(); return
		if KeyBindings.is_menu_confirm(e.keycode):
			if is_instance_valid(_pick): _pick.confirm()
			elif not C.modal_d["kind"] in SAFE_FIRST:
				var finish := _dialog_finish(modal_box)
				if finish != null: finish.pressed.emit()
			get_viewport().set_input_as_handled()
	else:   # issue 4721: nothing on the page wanted this key, so a blocked order that holds the focus answers Enter or Space
		var held := get_viewport().gui_get_focus_owner()
		if held is BaseButton and held.disabled and held.has_meta("t3_refuse_wired"): T3.refused(held, e)

# The open dialog's own commit button, wherever its footer put it.
func _dialog_finish(n: Node) -> Button:
	if n.is_queued_for_deletion(): return null
	if n is Button and n.has_meta("finish") and n.get_meta("finish") and not n.disabled and n.is_visible_in_tree(): return n
	for ch in n.get_children():
		var found := _dialog_finish(ch)
		if found != null: return found
	return null
