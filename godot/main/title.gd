extends CanvasLayer
# The title screen (campaign_meta.js titleScreen), Settings and Credits.

const Brand := preload("res://ui/battle/brand.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: a save written before Wave 3.2 names factions by their old ids
const TablesLoader := preload("res://rules/tables_loader.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")   # issue 1217: the shared front-end kit (fonts, buttons, rows, sound)
const T3 := preload("res://ui/theme/t3_kit.gd")   # issue 3892: the Tier 3 kit's frame and settings controls (ST-4)
const KeyBindings := preload("res://ui/theme/key_bindings.gd")   # issue 1454 KEY-1: InputMap keybindings
const KeyBindingsDrawer := preload("res://ui/theme/key_bindings_drawer.gd")   # issue 1454 KEY-1: Controls rebinding drawer
const SKY_READ := preload("res://render/sky_read.gd")

const T_GILT := Color("#d0a64b")  # The title wordmark keeps its original gold.
static var _sky_manifest_path := "res://gen/manifest.json"

var main: Node
var returning := false
var world_bc7_available := false
var k := 1.0
var root: Control
var menu: VBoxContainer
var font: FontFile
var font_semi: FontFile
var font_goth: Font
var settings_panel: PanelContainer
var key_bindings_drawer: Control = null
var first_label := ""   # the menu's first button, "Continue run" or "New run" (issue 1518: the launch line reads it)
var settings_dim: ColorRect
var toast_lbl: Label
var _toast_t := 0.0
var _menu_rules := {}
var _hovered_btn: Button = null
var _focused_btn: Button = null


func s(v: float) -> int:
	return int(round(v * k))


func _ready() -> void:
	if main != null and "settings" in main and main.settings is Dictionary:
		KeyBindings.apply(main.settings.get("key_bindings", {}))
	else:
		KeyBindings.ensure_defaults()
	font = Kit.body_font()        # the kit's one font set (issue 1217); the wordmark keeps its own display face
	font_semi = Kit.medium_font()
	font_goth = Brand.wordmark()  # the wordmark face, Michroma (R436 C28: Michroma is the wordmark only)
	_build()
	get_tree().process_frame.connect(_restore_menu_focus, CONNECT_ONE_SHOT)
	_report.call_deferred()
	# screenshot jobs: --title-open credits opens the Credits screen (main.gd opens Settings for --title-open settings)
	if main != null and "args" in main and main.args.has("title-rebuild-test"):   # the rebuild a window resize triggers
		get_tree().create_timer(1.0).timeout.connect(set.bind("_built_vs", Vector2.ONE))   # issue 1482: a bound method, dropped with the title
	if main != null and "args" in main and str(main.args.get("title-open", "")) == "credits":
		get_tree().create_timer(1.5).timeout.connect(_credits)   # issue 1482: a bound method, dropped with the title


# UI pass (Nov 1): the title is built for the window it is in, and built again when the window changes size (the game
# starts maximised and capture jobs or Full screen resize it a moment later; the title used to keep the first size, so
# at 1920x1080 a 4K-sized title ran off both edges and the menu off the bottom)
var _built_vs := Vector2.ZERO
var _resize_t := -1.0


# Phase 2 (issue 1217): the words sit in one column on a smooth left veil (glass_shell sheet_veil) and the showcase battle
# keeps the rest of the screen. One ember action (Continue run when a save exists, else New run), then quiet links in two
# groups, the playtest note in the bottom corner. Settings and Credits open as drawers from the right edge over a light dim,
# so the menu and the battle stay in view.
const SHADE_SKY := 0.30      # the even dim over the sky picture while the battle loads
const SHADE_SHOWN := 0.10    # once the battle is in: the veil carries the words, the battle stays bright
var _veil: TextureRect
var _sky_wait_path := ""

func _build() -> void:
	_menu_rules.clear()
	_hovered_btn = null
	_focused_btn = null
	var vs := get_viewport().get_visible_rect().size
	_built_vs = vs
	k = UiScale.k_for(vs)
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.theme = Kit.theme(k)
	add_child(root)
	var bg := TextureRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	var man = JSON.parse_string(FileAccess.get_file_as_string(_sky_manifest_path)) if FileAccess.file_exists(_sky_manifest_path) else {}
	var sky_path := str(man.get("sky", "")) if man is Dictionary else ""
	# Issue 2336: returning to title must not join the battle's retired panorama read.
	if not _revealed and DisplayServer.get_name() != "headless":
		SKY_READ.prefetch(sky_path, get_tree())
	bg.texture = SKY_READ.texture_now(sky_path)
	_sky_wait_path = sky_path if SKY_READ.pending(sky_path) else ""
	bg.modulate = Color(0.55, 0.55, 0.6)
	root.add_child(bg)
	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(GS.HALO, SHADE_SKY)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(shade)
	_bg = bg
	_shade = shade
	# the veil: near black under the column, clear by about 60% of the window
	var vw := vs.x
	var veil_w := clampf(vw * 0.62, float(s(900)), vw)
	_veil = TextureRect.new()
	_veil.texture = GS.sheet_veil()
	_veil.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_veil.stretch_mode = TextureRect.STRETCH_SCALE
	_veil.anchor_bottom = 1.0
	_veil.offset_right = veil_w
	_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_veil)
	var margin := float(s(104))
	var col_w := minf(float(s(620)), vw - margin * 2.0)
	var v := VBoxContainer.new()
	v.anchor_top = 0.46
	v.anchor_bottom = 0.46
	v.offset_left = margin
	v.offset_right = margin + col_w
	v.grow_vertical = Control.GROW_DIRECTION_BOTH
	v.add_theme_constant_override("separation", s(14))
	root.add_child(v)
	# the game's name (brand.gd TITLE, the one place to rename it), in its gold, on one or two lines fitted to the column
	var h := _label(Brand.TITLE, 84, T_GILT, font_goth)
	h.text = _title_text(col_w)
	h.add_theme_font_size_override("font_size", _title_size)
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	h.add_theme_constant_override("line_spacing", -int(round(_title_size * 0.22)))   # two lines read as one name
	title_lbl = h
	v.add_child(h)
	var rule := ColorRect.new()
	rule.color = GS.MAP_EMBER
	rule.custom_minimum_size = Vector2(s(96), maxi(2, s(3)))
	rule.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(rule)
	var sub := Kit.label(Brand.TAGLINE, 20, k, GS.TEXT2, null, true, col_w / k)
	sub.custom_minimum_size.x = col_w
	v.add_child(sub)
	var gap := Control.new()
	gap.custom_minimum_size.y = s(6)
	v.add_child(gap)
	menu = VBoxContainer.new()
	menu.add_theme_constant_override("separation", s(4))
	menu.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(menu)
	var camp: bool = main.has_campaign()
	# One read per build, including a resize or a return from campaign. Never pass the
	# preview to new_run: the host loads the current slot again when the player clicks.
	var summary := _save_summary() if camp else {}
	var saved := camp and _campaign_has_save(summary)
	var first: Button
	if saved:
		first = _button("Continue run", func() -> void: main.new_run({"continue": true}), true)
	else:
		first = _button("New run", func() -> void: main.new_run({}), true)
	first_label = first.text   # issue 1518: the launch line names which first button the saved run gave
	first.custom_minimum_size = Vector2(s(340), s(56))
	first.alignment = HORIZONTAL_ALIGNMENT_LEFT
	menu.add_child(first)
	_focus_rule(first)
	if saved:
		if not summary["brokenRun"] and not summary.get("preview", "").is_empty():
			var preview := Kit.label(summary["preview"], 19, k, GS.TEXT2, font, true, 390)
			preview.name = "RunPreview"
			menu.add_child(preview)
		_menu_gap(6)
		_menu_link("New run", func() -> void: main.new_run({}))
	_menu_gap(6)
	var divider := ColorRect.new()
	divider.name = "RunDivider"
	divider.color = GS.SHEET_HAIR
	divider.custom_minimum_size.y = maxi(1, s(1))
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	menu.add_child(divider)
	_menu_gap(6)
	_menu_link("Quick battle", func() -> void: main.quick_battle_from_title())
	if camp:
		_menu_link("Progression", func() -> void: main.new_run({"screen": "legacy"}))
	if ResourceLoader.exists("res://story/story.gd"):   # story hook: the Career screen (godot/story/README.md)
		_menu_link("Career", func() -> void: load("res://story/story.gd").open_standalone(self))
	if camp:
		_menu_link("How to play", func() -> void: main.new_run({"screen": "help"}))
	_menu_gap(10)
	_menu_link("Settings", func() -> void: _settings())
	_menu_link("Credits", func() -> void: _credits())
	_menu_link("Quit", func() -> void: main.quit_clean(), "back")
	first.grab_focus.call_deferred()  # arrow keys, Enter and a controller work from the start
	# The playtest notice (R1, Nov 1) reports whether every admiral, hull and variant is unlocked: a quiet line in the corner.
	var pt: Variant = _playtest_on(summary) if camp else null
	if pt != null:
		var pl := Kit.label("Playtest: every admiral and hull variant unlocked, plus the carriers and battleships each faction fields" if pt else "Playtest unlocks are off: unlock admirals and hulls with renown", 17, k, GS.TEXT3, null, true, col_w / k)
		pl.custom_minimum_size.x = col_w
		pl.anchor_top = 1.0
		pl.anchor_bottom = 1.0
		pl.offset_left = margin
		pl.offset_right = margin + col_w
		pl.grow_vertical = Control.GROW_DIRECTION_BEGIN
		pl.offset_top = -s(28)
		pl.offset_bottom = -s(28)
		playtest_lbl = pl
		root.add_child(pl)
	# the toast sits a fixed distance above the bottom edge and grows upwards when it wraps (issue 1217: it used to grow
	# down off the screen)
	toast_lbl = _label("", 17, GS.TEXT, font_semi)
	toast_lbl.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	toast_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	toast_lbl.custom_minimum_size = Vector2(minf(vs.x * 0.8, float(s(900))), 0)
	toast_lbl.grow_horizontal = Control.GROW_DIRECTION_BOTH
	toast_lbl.grow_vertical = Control.GROW_DIRECTION_BEGIN
	toast_lbl.offset_left = -toast_lbl.custom_minimum_size.x * 0.5
	toast_lbl.offset_right = toast_lbl.custom_minimum_size.x * 0.5
	toast_lbl.offset_top = -s(96)
	toast_lbl.offset_bottom = -s(96)
	root.add_child(toast_lbl)


# A stale Continue can return here before the previous host frees its focused page.
# Restore focus after teardown only if no drawer or other control has taken it.
func _restore_menu_focus() -> void:
	if visible and get_viewport().gui_get_focus_owner() == null and settings_dim == null:
		_focus_first(menu)


func _sync_menu_accent() -> void:
	var active: Button = null
	if is_instance_valid(_hovered_btn) and _menu_rules.has(_hovered_btn):
		active = _hovered_btn
	elif is_instance_valid(_focused_btn) and _menu_rules.has(_focused_btn):
		active = _focused_btn
	for btn in _menu_rules:
		if is_instance_valid(btn):
			var rule: Control = _menu_rules[btn]
			if is_instance_valid(rule):
				rule.visible = (btn == active)


func _focus_rule(b: Button) -> void:
	var rule := ColorRect.new()
	rule.name = "FocusRule"
	rule.color = UiF2.EMBER
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rule.anchor_bottom = 1.0
	rule.offset_left = -s(12)
	rule.offset_right = -s(8)
	rule.offset_top = s(4)
	rule.offset_bottom = -s(4)
	rule.hide()
	b.add_child(rule)
	_menu_rules[b] = rule
	b.focus_entered.connect(func() -> void:
		_focused_btn = b
		_hovered_btn = null
		_sync_menu_accent())
	b.focus_exited.connect(func() -> void:
		if _focused_btn == b:
			_focused_btn = null
		_sync_menu_accent())
	b.mouse_entered.connect(func() -> void:
		_hovered_btn = b
		_sync_menu_accent())
	b.mouse_exited.connect(func() -> void:
		if _hovered_btn == b:
			_hovered_btn = null
		_sync_menu_accent())


func _menu_link(t: String, cb: Callable, role := "link") -> Button:
	var b := Kit.link(t, k, cb, 20)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(s(340), s(33))
	if role == "back":
		Kit.wire_sound(b, "back")
	menu.add_child(b)
	_focus_rule(b)
	return b


func _menu_gap(h: float) -> void:
	var g := Control.new()
	g.custom_minimum_size.y = s(h)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	menu.add_child(g)


var title_lbl: Label
var playtest_lbl: Label
var _title_size := 84


# the title's text (one line, or two at the middle word) and its size, for a width in pixels
const TITLE_MAX := 76   # the wordmark's largest size at 1080 in the left column
func _title_text(w: float) -> String:
	var one := Brand.fit_size(Brand.TITLE, font_goth, s(TITLE_MAX), w)
	_title_size = one
	var words := Brand.TITLE.split(" ")
	if one >= s(56) or words.size() < 2:
		return Brand.TITLE
	var best := ""
	var best_sz := one
	for i in range(1, words.size()):
		var a := " ".join(words.slice(0, i))
		var b := " ".join(words.slice(i))
		var sz := mini(Brand.fit_size(a, font_goth, s(TITLE_MAX), w), Brand.fit_size(b, font_goth, s(TITLE_MAX), w))
		if sz > best_sz:
			best_sz = sz
			best = a + "\n" + b
	if best == "":
		return Brand.TITLE
	_title_size = best_sz
	return best


# Use the campaign's resolver for both the run and its profile, including backup recovery.
func _save_summary() -> Dictionary:
	var camp: GDScript = load("res://campaign/campaign.gd")
	var recovery := {}
	var d: Dictionary = camp._read_save(camp.SAVE_PATH, recovery)
	var on := true
	if d.get("meta") is Dictionary and d["meta"].get("opts") is Dictionary and d["meta"]["opts"].has("playtestAll"):
		on = bool(d["meta"]["opts"]["playtestAll"])
	var has_run: bool = camp._has_run(d.get("run"))
	var broken: bool = camp.jt(d.get("brokenRun"))
	return {"has_run": has_run, "brokenRun": broken,
		"preview": _run_preview(d["run"], TablesLoader.RULES_TABLES_PATH) if has_run and not broken else "",
		"used_backup": recovery.get("used_backup", false), "playtest": on}


# Keep only display names across resizes. The slot and its fleet are never cached.
var _faction_names := {}

func _load_faction_names(tables_path: String = TablesLoader.RULES_TABLES_PATH) -> Dictionary:
	if _faction_names.is_empty():
		var path := TablesLoader.RULES_TABLES_PATH if tables_path == TablesLoader.CAMPAIGN_TABLES_PATH else tables_path
		if FileAccess.file_exists(path):
			var data = JSON.parse_string(FileAccess.get_file_as_string(path))
			if data is Dictionary and data.get("tables") is Dictionary:
				var tables: Dictionary = data["tables"]
				var factions = tables.get("FACTIONS")
				if factions is Dictionary:
					for id in factions:
						if factions[id] is Dictionary:
							_faction_names[id] = str(factions[id].get("n", "Fleet"))
	return _faction_names


func _playable_preview_run(run: Dictionary, fac_names: Dictionary) -> bool:
	var fleet = run.get("fleet")
	if not (fleet is Array) or (fleet as Array).is_empty():
		return false
	for ship in fleet:
		if not (ship is Dictionary) or not (ship as Dictionary).has("uid"):
			return false
	var sector = run.get("sector")
	if not (sector is int or sector is float):
		return false
	var map_d = run.get("map")
	if not (map_d is Dictionary):
		return false
	var map_fac := FactionIds.canon((map_d as Dictionary).get("fac"))   # the title reads the save before any migration
	if not fac_names.is_empty() and not fac_names.has(map_fac):
		return false
	return true


func _run_preview(run: Dictionary, tables_path: String) -> String:
	var fleet = run.get("fleet")
	if not (fleet is Array) or (fleet as Array).is_empty():
		return ""
	var fac_names := _load_faction_names(tables_path)
	if not _playable_preview_run(run, fac_names):
		return ""
	var parts: PackedStringArray = []
	var fac := FactionIds.canon(run.get("fac"))
	if fac_names.has(fac):
		parts.append(str(fac_names[fac]))
	var sector = run.get("sector")
	if (sector is float or sector is int) and int(sector) in [1, 2, 3, 4]:
		parts.append("Sector " + ["", "I", "II", "III", "IV"][int(sector)])
	var ships: int = (fleet as Array).size()
	parts.append("%d ship%s" % [ships, "" if ships == 1 else "s"])
	return "  ·  ".join(parts)


# Standalone queries outside a build must see intervening writes (issue 3000).
func _playtest_on(summary: Dictionary = {}) -> Variant:
	if not summary.is_empty(): return summary["playtest"]
	if main == null or not main.has_campaign(): return null
	return _save_summary()["playtest"]


func _campaign_has_save(summary: Dictionary = {}) -> bool:
	if summary.is_empty(): return main.campaign_has_save()
	# Match Campaign.has_saved_run: Continue also opens recovery for a broken run.
	return summary["has_run"] or summary["brokenRun"]


func _label(t: String, size: int, col: Color, f: Font) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", s(size))
	l.add_theme_color_override("font_color", col)
	return l


# every title and settings button comes from the kit: one ember primary, quiet secondaries, the shared focus ring (WCAG
# 2.4.7), keyboard and controller focus (WCAG 2.1.1) and the front-end sound
func _button(t: String, cb := Callable(), primary := false, role := "") -> Button:
	var b := Kit.button(t, k, role if role != "" else ("primary" if primary else "quiet"), cb, 19)
	b.custom_minimum_size.y = s(46) if primary else 0
	return b


func toast(t: String) -> void:
	toast_lbl.text = t
	_toast_t = 3.0


func _process(dt: float) -> void:
	if not _sky_wait_path.is_empty() and not SKY_READ.reading():
		if SKY_READ.pending(_sky_wait_path) and is_instance_valid(_bg):
			_bg.texture = SKY_READ.texture_now(_sky_wait_path)
		_sky_wait_path = ""
	var vs := get_viewport().get_visible_rect().size
	if vs != _built_vs and root != null:
		if _resize_t < 0.0:
			_resize_t = 0.12
		_resize_t -= dt
		if _resize_t <= 0.0:
			_resize_t = -1.0
			_rebuild()
	if _toast_t > 0.0:
		_toast_t -= dt
		toast_lbl.modulate.a = clampf(_toast_t / 0.4, 0.0, 1.0)


# ---------------------------------------------------------------- settings (the game's options menu)

func _dialog_box() -> StyleBox:
	return Kit.sheet_box(k)


# The settings, in four sections on two columns so the whole panel fits the window at every UI scale without scrolling
# (Larger at 1080 leaves 831 design pixels; issue 1217). Every control sits in one right-hand column of one width; long
# names wrap. Esc, Back or Done saves and closes. Changing the UI scale rebuilds the panel and keeps focus on that row.
# ST-4 (issue 3892, Ryan Dec 13: "ST-1's clean layout with ST-3's buttons and settings formatting"): the same drawer and
# groups as before in the Tier 3 utility frame, no rail and no tray, with the kit's slide switches, ticked sliders and
# chevron value boxes on evenly spaced hairline rows. Key bindings sits at the foot of Battle (its screen is #1454 KEY-1).
const SETTINGS_LAYOUT := [   # [section, column, rows]
	["Sound and music", 0, [["toggle", "Sound", "sound"], ["slider", "Volume", "volume"], ["slider", "Effects volume", "effects_volume"], ["slider", "Tactical cues volume", "tactical_volume"], ["toggle", "Music", "music"], ["slider", "Music volume", "music_volume"]]],
	["Battle", 0, [["choice", "Speed", "speed"], ["choice", "Movement", "movement"], ["choice", "Enemy AI", "ai"], ["toggle", "Follow enemy activations", "follow"], ["choice", "Cut-ins", "cine"], ["toggle", "Brisk camera", "brisk_camera"], ["choice", "Battle deck", "battle_deck_collapsed"], ["toggle", "Teaching tips", "tips"], ["toggle", "Colorblind mode", "colorblind"], ["nav", "Key bindings", "key_bindings"]]],
	["Display", 1, [["choice", "UI scale", "ui_scale"], ["toggle", "Full screen", "fullscreen"], ["choice", "Graphics", "quality"], ["toggle", "Cinema lighting", "cinema"], ["choice", "World texture compression", "world_bc7"], ["choice", "Battle AA", "battle_aa"], ["toggle", "Nebula wakes (ships stir the clouds)", "nebula_wake_on"], ["choice", "Render scale", "render_scale"], ["choice", "Frame cap", "fps_cap"], ["toggle", "V-Sync", "vsync"]]],
	["Comfort", 1, [["toggle", "Reduce motion", "reduce_motion"], ["toggle", "Reduce flashing", "reduce_flashing"], ["choice", "Screen shake", "shake"], ["choice", "Height lines", "height_lines_always"]]],
]
const SETTINGS_CHOICES := {
	"speed": [[1.0, "Normal"], [0.45, "Fast"]],
	"movement": [["cinematic", "Cinematic"], ["brisk", "Brisk"]],
	"ai": [["veteran", "Veteran"], ["standard", "Standard"]],
	"ui_scale": [[0.9, "Small"], [1.0, "Normal"], [1.15, "Large"], [1.3, "Larger"]],
	"shake": [[1.0, "Full"], [0.5, "Reduced"], [0.0, "Off"]],
	# issue 3067 (Neon on PR 3084): the drop-line under a raised hull, hover only (today) or always
	"height_lines_always": [[false, "On hover"], [true, "Always"]],
	"cine": [["key", "Key moments"], ["all", "Every attack"], ["off", "Off"]],
	"quality": [["max", "Max"], ["high", "High"], ["low", "Low"]],
	"world_bc7": [[false, "Off"], [true, "BC7"]],
	# issue 1437: performance options, today's game first (full scale, no cap)
	"render_scale": [[1.0, "100%"], [0.85, "85%"], [0.7, "70%"]],
	# issue 1780: today's default first; TAA was its own toggle; FSR 2.2 draws the battle with its own temporal AA
	"battle_aa": [["default", "Default"], ["taa", "Temporal AA"], ["fsr2_native", "FSR 2.2 Native AA"], ["fsr2_quality", "FSR 2.2 Quality"]],
	"fps_cap": [[0.0, "Off"], [60.0, "60"], [120.0, "120"], [144.0, "144"]],
	"battle_deck_collapsed": [[false, "Full"], [true, "Compact"]],
}
const SLIDER_DEFAULTS := {"effects_volume": 1.0, "tactical_volume": 1.0}   # issue 2034: the mix as it was; the others start at 0.7
const KEY_BINDINGS_TEXT := "Configure"   # issue 1454 KEY-1: opens the Key bindings rebinding drawer
var _settings_focus := ""   # the setting whose control takes focus when the panel is rebuilt (the UI scale row)
var _ctrl_w := 0.0
# ST-4 rows are evenly spaced: the mock's 47 design px, closed up only as far as a window's height needs (Larger at 1080
# needs about 36), never under a control and its hairline
const ROW_PITCH_MIN := 35.0
const SECTION_GAP := 16.0     # design px between one section's last row and the next section's head
var _row_pitch := T3.ROW_PITCH
var _setting_rows: Array = []


# Settings and Credits are drawers (phase 2): an opaque sheet on the right edge, full height, over a light dim, so the menu
# and the battle stay in view. A click on the dim closes the drawer like Esc. Credits slides in; Settings (Tier 3) locks
# in with the kit's detent drop and ember scan. Both are instant under Reduce motion.
const DIM_A := 0.45

func _ensure_dim() -> void:
	if settings_dim == null:
		settings_dim = ColorRect.new()
		settings_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
		settings_dim.color = Color(GS.HALO, DIM_A)
		settings_dim.mouse_filter = Control.MOUSE_FILTER_STOP
		settings_dim.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				if key_bindings_drawer != null and is_instance_valid(key_bindings_drawer):
					if key_bindings_drawer.is_listening():
						key_bindings_drawer.cancel_listen("Rebind cancelled.")
					else:
						_close_key_bindings()
				elif credits_panel != null and is_instance_valid(credits_panel): _close_credits()
				elif settings_panel != null and is_instance_valid(settings_panel): _close_settings())
		root.add_child(settings_dim)


func _drawer(w: float, slide := true) -> PanelContainer:
	return Kit.drawer(root, k, w, slide, bool(main.settings.get("reduce_motion", false)))


func _settings() -> void:
	if settings_panel != null:
		settings_panel.queue_free()
	# the title dims behind the panel (a modal over the menu, not a window into it), and the panel itself is opaque
	_ensure_dim()
	var texts: Array = ["On", "Off", KEY_BINDINGS_TEXT]
	for key in SETTINGS_CHOICES:
		for o in SETTINGS_CHOICES[key]:
			texts.append(o[1])
	# every value box is one width: the widest value with the chevron's room kept clear at both sides (centred text)
	var widest := 0.0
	for t in texts:
		widest = maxf(widest, GS.sheet_medium().get_string_size(str(t), HORIZONTAL_ALIGNMENT_LEFT, -1, s(18)).x)
	_ctrl_w = maxf(ceilf(widest) + 2.0 * s(T3.CHEVRON_ROOM) + s(4), float(s(205)))
	var vs := get_viewport().get_visible_rect().size
	var dw := minf(float(s(1080)), vs.x - float(s(24)))
	var opening := _settings_focus == ""   # a rebuild for a new UI scale does not lock in again
	settings_panel = _drawer(dw, false)
	var frame := T3.frame_box(T3.UTILITY, k)   # 60-degree hex chamfers and one quiet steel edge (Tier 3 utility)
	frame.content_margin_left = s(36)
	frame.content_margin_top = s(20)
	frame.content_margin_right = s(40)
	frame.content_margin_bottom = s(16)
	settings_panel.add_theme_stylebox_override("panel", frame)
	settings_panel.set_meta("t3_style", T3.UTILITY)
	if opening:
		Kit.play(Kit.OPEN_CUE)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	settings_panel.add_child(v)
	v.add_child(Kit.heading("Settings", 34, k))
	v.add_child(_gap(4))
	v.add_child(T3.tick_divider(k, T3.UTILITY, true))
	v.add_child(_gap(10))
	# the columns scroll only if a window's shape leaves no room (a very narrow or very short window); the heading and
	# the footer stay put
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", s(48))
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(cols)
	var two := dw >= float(s(1000))   # a narrow window stacks the sections in one column
	var col_a := _settings_column()
	cols.add_child(col_a)
	var col_b := col_a
	if two:
		col_b = _settings_column()
		cols.add_child(col_b)
	_setting_rows.clear()
	for i in SETTINGS_LAYOUT.size():
		var sec: Array = SETTINGS_LAYOUT[i]
		var col := col_a if int(sec[1]) == 0 else col_b
		if col.get_child_count() > 0:
			col.add_child(_gap(SECTION_GAP))
		col.add_child(T3.section_head(sec[0], k))
		col.add_child(_gap(2))
		var items: Array = sec[2]
		for j in items.size():
			var item: Array = items[j]
			var line := j < items.size() - 1   # the last row of a section has no hairline under it
			var row: Control
			match str(item[0]):
				"toggle": row = _toggle(item[1], item[2], line)
				"slider": row = _slider(item[1], item[2], 0.0, 1.0, line)
				"choice": row = _choice(item[1], item[2], SETTINGS_CHOICES[item[2]], line)
				"nav": row = _key_bindings(item[1], item[2], line)
			col.add_child(row)
			_setting_rows.append(row)
	var fill := Control.new()
	fill.size_flags_vertical = Control.SIZE_EXPAND_FILL
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(fill)
	v.add_child(_gap(8))
	v.add_child(T3.tick_divider(k, T3.UTILITY))
	v.add_child(_gap(10))
	# the footer: Esc as its own keycap beside Back (a click does what the key does), the one ember action at the right
	var back := T3.key_hint("Esc", "Back", k, func() -> void: _close_settings(), "back")
	var done := Button.new()
	done.text = "Done"
	T3.primary(done, k, 19)
	done.custom_minimum_size.x = s(104)
	Kit.wire_sound(done, "primary")
	done.pressed.connect(func() -> void: _close_settings())
	v.add_child(Kit.action_bar(k, [back], done))
	_size_settings_list(sc, cols)
	_fit_settings.call_deferred(sc, cols)
	if opening:
		var drawer: WeakRef = weakref(settings_panel)
		get_tree().process_frame.connect(func() -> void:
			var panel := drawer.get_ref() as PanelContainer
			if panel != null and panel == settings_panel:
				T3.enter(panel, k, bool(main.settings.get("reduce_motion", false))), CONNECT_ONE_SHOT)
	if _settings_focus != "":
		for c in settings_panel.find_children("*", "Control", true, false):
			if str(c.get_meta("setting_key", "")) == _settings_focus:
				(c as Control).grab_focus.call_deferred()
				break
		_settings_focus = ""
	else:
		_focus_first(settings_panel, true)   # the keyboard starts on Sound; its ring shows once the player navigates


func _gap(h: float) -> Control:
	var g := Control.new()
	g.custom_minimum_size.y = s(h)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return g


func _settings_column() -> VBoxContainer:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.custom_minimum_size.x = s(440)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return col


# after layout (wrapped names know their height only then): the scroll area is exactly as tall as the columns, or the
# window's room if that is less
func _fit_settings(sc: ScrollContainer, cols: Control) -> void:
	await get_tree().process_frame
	if not is_instance_valid(sc) or not is_instance_valid(cols):
		return
	_size_settings_list(sc, cols)


func _size_settings_list(sc: ScrollContainer, cols: Control) -> void:
	var body := sc.get_parent() as VBoxContainer
	var drawer := body.get_parent() as PanelContainer
	var chrome := body.get_combined_minimum_size().y - sc.get_combined_minimum_size().y
	chrome += drawer.get_theme_stylebox("panel").get_minimum_size().y
	var room := get_viewport().get_visible_rect().size.y - chrome
	# the rows keep the mock's spacing when the window has room, and close up evenly (never under a control and its
	# hairline) when it does not, so Larger at 1080 still needs no scrolling
	var pitch := T3.ROW_PITCH
	while true:
		_set_row_pitch(pitch)
		if cols.get_combined_minimum_size().y <= room or pitch <= ROW_PITCH_MIN:
			break
		pitch -= 1.0
	sc.custom_minimum_size.y = minf(cols.get_combined_minimum_size().y, maxf(0, room))


func _set_row_pitch(pitch: float) -> void:
	_row_pitch = pitch
	for r in _setting_rows:
		if is_instance_valid(r):
			(r as Control).custom_minimum_size.y = s(pitch)


func _close_settings() -> void:
	if key_bindings_drawer != null and is_instance_valid(key_bindings_drawer):
		key_bindings_drawer.queue_free()
		key_bindings_drawer = null
	if settings_panel == null or not is_instance_valid(settings_panel):
		return
	main.save_settings()
	settings_panel.queue_free()
	settings_panel = null
	_setting_rows.clear()
	if settings_dim != null:
		settings_dim.queue_free()
		settings_dim = null
	_focus_first(menu)


# ---------------------------------------------------------------- credits (the game, and every music track's attribution)

var credits_panel: PanelContainer


# a modal like Settings: a scrolling list built from godot/music/music.json (each track's credit, the same lines as
# godot/music/CREDITS.md; the CC BY tracks need this visible attribution), then Done. Esc or Done closes it.
func _credits() -> void:
	if credits_panel != null and is_instance_valid(credits_panel):
		credits_panel.queue_free()
	_ensure_dim()
	var vs := get_viewport().get_visible_rect().size
	credits_panel = _drawer(minf(float(s(820)), vs.x - float(s(24))))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", s(18))
	credits_panel.add_child(v)
	v.add_child(Kit.heading("Credits", 34, k))
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL   # the list fills the drawer's height and scrolls inside it
	sc.focus_mode = Control.FOCUS_ALL   # arrow keys and a controller scroll the list
	v.add_child(sc)
	var t := RichTextLabel.new()
	t.bbcode_enabled = true
	t.fit_content = true
	t.scroll_active = false
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.add_theme_font_override("normal_font", font)
	t.add_theme_font_override("bold_font", font_semi)
	t.add_theme_font_size_override("normal_font_size", s(17))
	t.add_theme_font_size_override("bold_font_size", s(17))
	t.add_theme_color_override("default_color", GS.TEXT2)
	t.text = credits_bbcode()
	sc.add_child(t)
	var done := _button("Done", func() -> void: _close_credits(), true)
	v.add_child(Kit.action_bar(k, [], done))
	done.grab_focus.call_deferred()


func _close_credits() -> void:
	if credits_panel != null and is_instance_valid(credits_panel):
		credits_panel.queue_free()
	credits_panel = null
	if settings_dim != null and (settings_panel == null or not is_instance_valid(settings_panel)):
		settings_dim.queue_free()
		settings_dim = null
	_focus_first(menu)


# Esc closes Key bindings, Credits, then Settings (saving them), the same as their Done buttons
func _unhandled_input(e: InputEvent) -> void:
	if not e.is_action_pressed("ui_cancel"):
		return
	if key_bindings_drawer != null and is_instance_valid(key_bindings_drawer):
		if not key_bindings_drawer.is_listening():
			Kit.play("ui_cancel")
			_close_key_bindings()
		get_viewport().set_input_as_handled()
	elif credits_panel != null and is_instance_valid(credits_panel):
		Kit.play("ui_cancel")
		_close_credits()
		get_viewport().set_input_as_handled()
	elif settings_panel != null and is_instance_valid(settings_panel):
		Kit.play("ui_cancel")
		_close_settings()
		get_viewport().set_input_as_handled()


# the credits text: the game, then every music track from music.json (title, author, licence, the attribution line)
func credits_bbcode() -> String:
	var text_hex := GS.TEXT.to_html(false)
	var detail_hex := GS.TEXT2.to_html(false)
	var out := "[b][color=#%s]%s[/color][/b]\nA game by Ryan Bailey. Made with the Godot Engine (MIT licence, godotengine.org).\nFonts: %s (SIL Open Font Licence).\n\n[b][color=#%s]Music[/color][/b]\nLegacy tracks come from OpenGameArt.org. The Sunward battle pair was made on the paid ElevenLabs plan. The game plays edited versions.\n" % [text_hex, Brand.TITLE, Kit.credits_fonts(), text_hex]
	var p := "res://music/music.json"
	var d = JSON.parse_string(FileAccess.get_file_as_string(p)) if FileAccess.file_exists(p) else null
	if not (d is Dictionary) or not (d.get("tracks") is Dictionary):
		return out + "\n(The music list is missing from this build.)"
	var seen := {}
	for id in d["tracks"]:
		var c = d["tracks"][id].get("credit")
		if not (c is Dictionary):
			continue
		var key := str(c.get("title", "")) + "|" + str(c.get("author", ""))
		if seen.has(key):
			continue
		seen[key] = true
		var line := "\n[b][color=#%s]%s[/color][/b] by %s  [color=#%s](%s)[/color]" % [text_hex, str(c.get("title", "")), str(c.get("author", "")), detail_hex, str(c.get("licence", ""))]
		var at := str(c.get("attribution", ""))
		if at != "":
			line += "\n[font_size=%d]%s[/font_size]" % [s(17), at.replace("[", "(").replace("]", ")")]
		out += line + "\n"
	return out


func _focus_first(n: Node, hide_ring := false) -> void:
	if n == null:
		return
	for b in n.find_children("*", "Button", true, false):
		if (b as Button).visible and not (b as Button).disabled:
			(b as Button).grab_focus.call_deferred(hide_ring)
			return


# A switch row (ST-4): the kit's recessed slide switch with On or Off beside it; the whole control clicks.
func _toggle(t: String, key: String, line := true) -> Control:
	if key == "tips": main.settings["tips"] = not load("res://ui/campaign/campaign_tips.gd").is_off()
	if not main.settings.has(key):
		main.settings[key] = key not in ["brisk_camera", "colorblind"]
	var b := T3.toggle_switch(bool(main.settings[key]), k, 18)
	b.set_meta("setting_key", key)
	b.pressed.connect(func() -> void:
		main.settings[key] = not bool(main.settings[key])
		if key == "tips": load("res://ui/campaign/campaign_tips.gd").set_off(not main.settings[key])
		T3.set_switch(b, bool(main.settings[key]))
		main.save_settings())
	return T3.setting_row(t, b, k, _ctrl_w, null, _row_pitch, line)


# A choice row (ST-4): the kit's chamfered value box; one forward step per press, including the wrap back to the first.
func _choice(t: String, key: String, opts: Array, line := true) -> Control:
	if key == "world_bc7" and not world_bc7_available:
		var off := Button.new()
		off.text = "Off"
		T3.value(off, k, 18)
		off.set_meta("setting_key", key)
		off.disabled = true
		off.focus_mode = Control.FOCUS_NONE
		off.mouse_default_cursor_shape = Control.CURSOR_ARROW
		off.tooltip_text = "BC7 is not available in this build or on this graphics device."
		return T3.setting_row(t, off, k, _ctrl_w, null, _row_pitch, line)
	if not main.settings.has(key):
		main.settings[key] = opts[0][0]   # a settings file from before this row reads as the list's first value
	var label_of := func() -> String:
		for o in opts:
			if str(o[0]) == str(main.settings[key]):
				return o[1]
		return str(opts[0][1])
	var b := Button.new()
	b.text = label_of.call()
	T3.value(b, k, 18)
	b.set_meta("setting_key", key)
	b.pressed.connect(func() -> void:
		var i := 0
		for j in opts.size():
			if str(opts[j][0]) == str(main.settings[key]):
				i = j
		main.settings[key] = opts[(i + 1) % opts.size()][0]
		if key == "battle_aa":
			main.settings["taa"] = main.settings[key] == "taa"   # the old key stays readable by older builds and the showcase
		b.text = label_of.call()
		main.save_settings()
		if key == "quality" and main.has_method("restart_showcase"):
			main.restart_showcase()   # issue 1437: the battle behind the menu takes the new Graphics at once
		if key == "ui_scale":
			_settings_focus = key   # the rebuilt panel puts focus back on this row, not on Sound
			_rebuild())
	return T3.setting_row(t, b, k, _ctrl_w, null, _row_pitch, line)


# A level row (ST-4): the kit's recessed slider with ticks along its ember fill and a steel thumb, its percentage in the
# monospace readout before the track.
func _slider(t: String, key: String, lo: float, hi: float, line := true) -> Control:
	var sl := T3.slider(k, lo, hi, 0.05)
	sl.set_meta("setting_key", key)
	if not main.settings.has(key):
		main.settings[key] = float(SLIDER_DEFAULTS.get(key, 0.7))
	sl.value = float(main.settings[key])
	var value := Kit.label("%d%%" % roundi(sl.value * 100), 18, k, GS.TEXT, Kit.mono_font(), false)
	value.name = "VolumeValue"
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.custom_minimum_size.x = ceilf(Kit.mono_font().get_string_size("100%", HORIZONTAL_ALIGNMENT_LEFT, -1, s(18)).x)
	var row := T3.setting_row(t, sl, k, _ctrl_w, value, _row_pitch, line)
	# issue 1559 item 23: a drag sets the volume live and saves once when it ends; a key or controller step saves at once
	var dragging := [false]
	sl.drag_started.connect(func() -> void: dragging[0] = true)
	sl.drag_ended.connect(func(_changed: bool) -> void:
		dragging[0] = false
		main.save_settings())
	sl.value_changed.connect(func(x: float) -> void:
		value.text = "%d%%" % roundi(x * 100)
		main.settings[key] = x
		if dragging[0]:
			main.apply_volumes()
		else:
			main.save_settings())
	return row


# Key bindings (ST-4 + #1454 KEY-1, at the foot of Battle): opens the Tier 3 Key bindings rebinding drawer.
func _key_bindings(t: String, key: String, line := true) -> Control:
	var b := Button.new()
	b.text = KEY_BINDINGS_TEXT
	T3.value(b, k, 18)
	b.set_meta("setting_key", key)
	b.pressed.connect(open_key_bindings)
	return T3.setting_row(t, b, k, _ctrl_w, null, _row_pitch, line)


func open_key_bindings() -> void:
	if key_bindings_drawer != null and is_instance_valid(key_bindings_drawer):
		return
	_ensure_dim()
	var rm := bool(main.settings.get("reduce_motion", false)) if main != null and "settings" in main and main.settings is Dictionary else false
	key_bindings_drawer = KeyBindingsDrawer.open(root, k, rm, false, _on_key_bindings_changed, _on_key_bindings_closed)


func _on_key_bindings_changed(overrides: Dictionary) -> void:
	if main != null and "settings" in main and main.settings is Dictionary:
		main.settings["key_bindings"] = overrides
		if main.has_method("save_settings"):
			main.save_settings()


func _close_key_bindings() -> void:
	if key_bindings_drawer != null and is_instance_valid(key_bindings_drawer):
		key_bindings_drawer.close()


func _on_key_bindings_closed() -> void:
	key_bindings_drawer = null
	if settings_panel != null and is_instance_valid(settings_panel):
		for c in settings_panel.find_children("*", "Button", true, false):
			if str(c.get_meta("setting_key", "")) == "key_bindings":
				(c as Button).grab_focus.call_deferred()
				break
	elif settings_dim != null and (credits_panel == null or not is_instance_valid(credits_panel)):
		settings_dim.queue_free()
		settings_dim = null
		_focus_first(menu)


# main's decorative battle is ready behind the menu: the sky picture fades out over it, the shade stays for the menu
var _bg: TextureRect
var _shade: ColorRect
var _revealed := false
var _reveal_tw: Tween


func _rebuild() -> void:
	var had_settings := settings_panel != null and is_instance_valid(settings_panel)
	var had_key_bindings := key_bindings_drawer != null and is_instance_valid(key_bindings_drawer)
	var had_credits := credits_panel != null and is_instance_valid(credits_panel)
	key_bindings_drawer = null
	credits_panel = null
	var shade_a := _shade.color.a if _shade != null else SHADE_SKY
	var bg_a := _bg.modulate.a if _bg != null else 1.0
	if _revealed:   # the showcase is (or is fading) in: finish the fade on the new parts
		if _reveal_tw != null and _reveal_tw.is_valid():
			_reveal_tw.kill()
		shade_a = SHADE_SHOWN
		bg_a = 0.0
	remove_child(root)
	root.queue_free()
	settings_panel = null
	settings_dim = null
	_build()
	_bg.modulate.a = bg_a
	_shade.color.a = shade_a
	if had_settings:
		_settings()
	if had_key_bindings:
		open_key_bindings()
	if had_credits:
		_credits()
	print("[title] rebuilt for %d x %d (scale %.3f, title size %d)" % [int(_built_vs.x), int(_built_vs.y), k, _title_size])
	_report.call_deferred()


# for screenshot jobs: where the title, the playtest line and the menu sit, and whether they fit the window
func _report() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if root == null or not is_instance_valid(title_lbl):
		return
	var vs := get_viewport().get_visible_rect().size
	var scr := Rect2(Vector2.ZERO, vs)
	var tr := title_lbl.get_global_rect()
	var tw := font_goth.get_multiline_string_size(title_lbl.text, HORIZONTAL_ALIGNMENT_CENTER, -1, _title_size).x
	var ok := tw <= vs.x and scr.encloses(tr)
	var line := "[title-layout] window %dx%d title %dpx text %d wide, %s" % [int(vs.x), int(vs.y), _title_size, int(tw), "fits" if ok else "DOES NOT FIT"]
	if playtest_lbl != null:
		var pr := playtest_lbl.get_global_rect()
		var pok := scr.encloses(pr) and playtest_lbl.is_visible_in_tree()
		ok = ok and pok
		line += ", playtest line %s" % ("on screen" if pok else "OFF SCREEN")
	var mr := menu.get_global_rect()
	var mok := scr.encloses(mr)
	ok = ok and mok
	line += ", menu %s (bottom %d)" % ["on screen" if mok else "OFF SCREEN", int(mr.end.y)]
	var fo := get_viewport().gui_get_focus_owner()
	var nfocus := 0
	var nbuttons := 0
	for b in menu.get_children():
		if b is Button:
			nbuttons += 1
			if (b as Button).focus_mode == Control.FOCUS_ALL:
				nfocus += 1
	line += ", %d of %d menu buttons take keyboard focus, focus on %s" % [nfocus, nbuttons, ("\"" + (fo as Button).text + "\"") if fo is Button else "nothing"]
	ok = ok and nfocus == nbuttons and fo != null
	print(line + (" PASS" if ok else " FAIL"))


# Issue 1437 (review on PR 1607): the showcase was rebuilt for a new Graphics or TAA setting, or removed for Low: the sky
# picture comes back until the new battle is in
func cover_showcase() -> void:
	if _reveal_tw != null and _reveal_tw.is_valid():
		_reveal_tw.kill()
	_revealed = false
	if _bg != null and is_instance_valid(_bg):
		_bg.modulate.a = 1.0
	if _shade != null and is_instance_valid(_shade):
		_shade.color.a = SHADE_SKY


func reveal_showcase() -> void:
	if _bg == null or not is_instance_valid(_bg):
		return
	_revealed = true
	if _reveal_tw != null and _reveal_tw.is_valid():
		_reveal_tw.kill()
	var duration := 0.45 if returning else 2.5
	_reveal_tw = create_tween().set_parallel(true).set_ignore_time_scale(true).set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_reveal_tw.tween_property(_bg, "modulate:a", 0.0, duration)
	_reveal_tw.tween_property(_shade, "color:a", SHADE_SHOWN, duration)
