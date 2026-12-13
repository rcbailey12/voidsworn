extends RefCounted
## Warm iron-charcoal machined materials, authored 9-slice frames, icons, and rules-backed
## armament formatting for Shipyard R6 (issue #3352).
## Run 4: frames, order buttons and tabs come from the shared Tier 3 kit (t3_kit.gd) in its IRON material, so the yard
## keeps Ryan's warm iron but shares the kit's 60-degree chamfers, bevel and role labels with every Tier 3 screen. The
## arc bench (the diagram well) is IDENTITY; consoles, headers and the hover card are UTILITY. Picture wells, the
## fleet cards and the ember Leave button keep their authored R6 art.
## Instance-owned texture cache: zero script-level GPU statics, freed automatically with the screen.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const BattleAPI := preload("res://rules/battle_api.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")

const ART_DIR := "res://ui/theme/shipyard_art/"

# R6 warm iron-charcoal palette (sampled from docs/shots/issue-3282-neon/shipyard_R6.png)
const BACKDROP_VIGNETTE := Color(0.04, 0.035, 0.03, 0.82)
const CONSOLE_BG := Color("#1b1813")
const WELL_BG := Color("#0a0b0d")
const TILE_BG := Color("#171612")
const CARD_BG := Color("#221913")
const DIVIDER := Color("#3a342c")
const HAIR := Color("#4c453a")
const HULL_BONE := Color("#e8e0cf")
const HULL_LOW := GS.HULL_LOW
const GLACIER := GS.GLACIER
const EMBER := GS.MAP_EMBER
const ON_EMBER := GS.ON_EMBER
const TEXT := GS.TEXT
const TEXT2 := GS.TEXT2
const TEXT3 := GS.TEXT3

# Diagram colours (warm amber single-arc wash, brighter double-layer overlap, crisp hex grid)
const ARC_FILL := Color(0.78, 0.43, 0.14, 0.40)
const ARC_EDGE := Color(0.95, 0.62, 0.28, 0.82)
const ARC_OVERLAP_FILL := Color(0.96, 0.62, 0.20, 0.64)
const ARC_OVERLAP_EDGE := Color(1.0, 0.78, 0.42, 0.94)
const ARC_OPT_DASH := Color(0.98, 0.72, 0.36, 0.85)
const FLAK_FILL := Color(0.55, 0.56, 0.60, 0.10)
const FLAK_EDGE := Color(0.84, 0.82, 0.76, 0.72)
const HEX_RING := Color(0.75, 0.70, 0.62, 0.24)
const HEX_RING_KEY := Color(0.82, 0.77, 0.68, 0.42)
const CALLOUT_LINE := Color(0.88, 0.68, 0.44, 0.75)
const OVERLAP_TEXT := Color("#e4a55a")
const SHIELD_HALO := Color(0.57, 0.74, 0.93, 0.82)

var _textures := {}


func texture(file_name: String) -> Texture2D:
	if _textures.has(file_name):
		return _textures[file_name]
	var path := ART_DIR + file_name
	var tex: Texture2D = null
	if ResourceLoader.exists(path, "Texture2D"):
		tex = load(path)
	elif FileAccess.file_exists(path):
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img != null:
			tex = ImageTexture.create_from_image(img)
	_textures[file_name] = tex
	return tex


func nine_slice(file_name: String, k: float, margin_px := 10.0, pad_x := 12.0, pad_y := 10.0) -> StyleBox:
	var tex := texture(file_name)
	if tex == null:
		var fallback := GS.flat(CONSOLE_BG, pad_x, pad_y, k)
		fallback.border_color = HAIR
		fallback.set_border_width_all(maxi(1, Kit.px(1, k)))
		return fallback
	var sb := StyleBoxTexture.new()
	sb.texture = tex
	sb.texture_margin_left = margin_px
	sb.texture_margin_right = margin_px
	sb.texture_margin_top = margin_px
	sb.texture_margin_bottom = margin_px
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.content_margin_left = Kit.px(pad_x, k)
	sb.content_margin_right = Kit.px(pad_x, k)
	sb.content_margin_top = Kit.px(pad_y, k)
	sb.content_margin_bottom = Kit.px(pad_y, k)
	return sb


## A Tier 3 kit frame in the yard's iron, padded as the R6 layout asks (never inside the frame's face inset).
func kit_frame(style: StringName, k: float, pad_x: float, pad_y: float, fallback: String) -> StyleBox:
	var sb := T3.frame_box(style, k, T3.IRON)
	if sb.texture == null:
		return nine_slice(fallback, k, 14.0, pad_x, pad_y)
	var spec: Dictionary = T3.spec_of(T3.art_name("t3_frame_identity" if style == T3.IDENTITY else "t3_frame_utility"))
	var floor_px := float(spec["face_inset"]) + 3.0
	sb.content_margin_left = Kit.px(maxf(pad_x, floor_px), k)
	sb.content_margin_right = Kit.px(maxf(pad_x, floor_px), k)
	sb.content_margin_top = Kit.px(maxf(pad_y, floor_px), k)
	sb.content_margin_bottom = Kit.px(maxf(pad_y, floor_px), k)
	sb.set_meta("t3_style", style)
	return sb


func console_box(k: float, pad_x := 16.0, pad_y := 14.0) -> StyleBox:
	return kit_frame(T3.UTILITY, k, pad_x, pad_y, "panel_console.png")


func header_box(k: float, pad_x := 16.0, pad_y := 8.0) -> StyleBox:
	return kit_frame(T3.UTILITY, k, pad_x, pad_y, "panel_header.png")


## The arc bench: the one IDENTITY frame on the yard (R578 check 5).
func bench_box(k: float, pad_x := 8.0, pad_y := 8.0) -> StyleBox:
	return kit_frame(T3.IDENTITY, k, pad_x, pad_y, "panel_well.png")


func well_box(k: float, pad_x := 8.0, pad_y := 8.0) -> StyleBox:
	return nine_slice("panel_well.png", k, 11.0, pad_x, pad_y)


func tile_box(k: float, pad_x := 8.0, pad_y := 6.0) -> StyleBox:
	return nine_slice("panel_tile.png", k, 12.0, pad_x, pad_y)


func tooltip_box(k: float, pad_x := 14.0, pad_y := 10.0) -> StyleBox:
	return kit_frame(T3.UTILITY, k, pad_x, pad_y, "panel_tooltip.png")


func bar_track_box(_k: float) -> StyleBox:
	var tex := texture("bar_track.png")
	if tex == null:
		return GS.flat(WELL_BG, 0.0, 0.0, _k)
	var sb := StyleBoxTexture.new()
	sb.texture = tex
	sb.texture_margin_left = 3.0
	sb.texture_margin_right = 3.0
	sb.texture_margin_top = 2.0
	sb.texture_margin_bottom = 2.0
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	return sb


func bar_fill_box(tint: Color) -> StyleBox:
	var tex := texture("bar_fill.png")
	if tex == null:
		var fb := StyleBoxFlat.new()
		fb.bg_color = tint
		return fb
	var sb := StyleBoxTexture.new()
	sb.texture = tex
	sb.modulate_color = tint
	sb.texture_margin_left = 2.0
	sb.texture_margin_right = 2.0
	sb.texture_margin_top = 2.0
	sb.texture_margin_bottom = 2.0
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	return sb


func shield_ring_texture() -> Texture2D:
	return texture("shield_ring.png")


func fleet_card_box(k: float, active: bool, pad_x := 12.0, pad_y := 8.0) -> StyleBox:
	return nine_slice("card_fleet_active.png" if active else "card_fleet.png", k, 14.0, pad_x, pad_y)


func fleet_card_focus_box(k: float, active: bool) -> StyleBox:
	if active:
		return StyleBoxEmpty.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	sb.border_color = Color("#d99a54")
	sb.set_border_width_all(maxi(2, Kit.px(2, k)))
	sb.set_corner_radius_all(0)
	return sb


## A yard order button on the kit's order well (identity, iron): the recessed press and its held detent come from the
## kit; the R6 type and the orders-kit sounds stay. Paddings keep the R6 layout.
func kit_well(b: Button, k: float, pad_x: float, pad_y: float, active := false) -> bool:
	T3.wire_press(b, T3.IDENTITY, k, 17.0, T3.IRON)
	var boxes: Dictionary = (b.get_meta("t3_boxes") as Dictionary).duplicate()
	if boxes["normal"].texture == null:
		return false
	for st in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		var sb: StyleBoxTexture = boxes[st].duplicate()
		var dy := Kit.px(1.0, k) if st in ["pressed", "hover_pressed"] else 0
		sb.content_margin_left = Kit.px(pad_x, k)
		sb.content_margin_right = Kit.px(pad_x, k)
		sb.content_margin_top = Kit.px(pad_y, k) + dy
		sb.content_margin_bottom = maxi(0, Kit.px(pad_y, k) - dy)
		boxes[st] = sb
	if active:   # the picked tab sits pressed in, its ember lip lit
		boxes["normal"] = boxes["pressed"]
		boxes["hover"] = boxes["pressed"]
		boxes["disabled"] = boxes["pressed"]
	for st in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		b.add_theme_stylebox_override(st, boxes[st])
	b.set_meta("t3_boxes", boxes)
	return true


func style_iron_button(b: Button, k: float, role := "quiet", size_px := 17.0, pad_x := 12.0, pad_y := 7.0) -> void:
	if not kit_well(b, k, pad_x, pad_y):
		b.add_theme_stylebox_override("normal", nine_slice("btn_iron_normal.png", k, 11.0, pad_x, pad_y))
		b.add_theme_stylebox_override("hover", nine_slice("btn_iron_hover.png", k, 11.0, pad_x, pad_y))
		b.add_theme_stylebox_override("pressed", nine_slice("btn_iron_pressed.png", k, 11.0, pad_x, pad_y))
		b.add_theme_stylebox_override("disabled", nine_slice("btn_iron_disabled.png", k, 11.0, pad_x, pad_y))
	b.add_theme_stylebox_override("focus", GS.focus_ring(k))
	b.focus_mode = Control.FOCUS_ALL
	GS.button_pointer(b)
	b.add_theme_font_override("font", Kit.medium_font())
	b.add_theme_font_size_override("font_size", Kit.px(maxf(size_px, UiScale.MIN_TEXT), k))
	for st in ["font_color", "font_focus_color"]:
		b.add_theme_color_override(st, TEXT)
	for st in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, Color.WHITE)
	b.add_theme_color_override("font_disabled_color", TEXT3)
	Kit.wire_sound(b, role)


func style_ember_button(b: Button, k: float, role := "primary", size_px := 24.0) -> void:
	b.add_theme_stylebox_override("normal", nine_slice("btn_ember_normal.png", k, 10.0, 18.0, 10.0))
	b.add_theme_stylebox_override("hover", nine_slice("btn_ember_hover.png", k, 10.0, 18.0, 10.0))
	b.add_theme_stylebox_override("pressed", nine_slice("btn_ember_pressed.png", k, 10.0, 18.0, 10.0))
	b.add_theme_stylebox_override("disabled", nine_slice("btn_iron_disabled.png", k, 11.0, 18.0, 10.0))
	b.add_theme_stylebox_override("focus", GS.focus_ring(k))
	b.focus_mode = Control.FOCUS_ALL
	GS.button_pointer(b)
	b.add_theme_font_override("font", Kit.head_font())
	b.add_theme_font_size_override("font_size", Kit.px(maxf(size_px, UiScale.MIN_TEXT), k))
	for st in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, ON_EMBER)
	b.add_theme_color_override("font_disabled_color", TEXT3)
	Kit.wire_sound(b, role)


func style_tab_button(b: Button, k: float, active: bool) -> void:
	if not kit_well(b, k, 22.0, 10.0, active):
		var n := nine_slice("tab_active.png" if active else "tab_normal.png", k, 11.0, 22.0, 10.0)
		var h := nine_slice("tab_active.png" if active else "btn_iron_hover.png", k, 11.0, 22.0, 10.0)
		var p := nine_slice("tab_active.png" if active else "btn_iron_pressed.png", k, 11.0, 22.0, 10.0)
		b.add_theme_stylebox_override("normal", n)
		b.add_theme_stylebox_override("hover", h)
		b.add_theme_stylebox_override("pressed", p)
		b.add_theme_stylebox_override("disabled", n)
	b.add_theme_stylebox_override("focus", GS.focus_ring(k))
	b.focus_mode = Control.FOCUS_ALL
	GS.button_pointer(b)
	b.add_theme_font_override("font", Kit.head_font())
	b.add_theme_font_size_override("font_size", Kit.px(24.0, k))
	b.add_theme_color_override("font_color", TEXT if active else TEXT2)
	for st in ["font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(st, TEXT)
	b.add_theme_color_override("font_disabled_color", TEXT3)
	Kit.wire_sound(b, "tab")


func style_fleet_card(b: Button, k: float, active: bool) -> void:
	var n := fleet_card_box(k, active, 10.0, 8.0)
	var h := fleet_card_box(k, true, 10.0, 8.0) if active else nine_slice("btn_iron_hover.png", k, 11.0, 10.0, 8.0)
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", h)
	b.add_theme_stylebox_override("pressed", n)
	b.add_theme_stylebox_override("disabled", n)
	b.add_theme_stylebox_override("focus", fleet_card_focus_box(k, active))
	b.focus_mode = Control.FOCUS_ALL
	GS.button_pointer(b)
	Kit.wire_sound(b, "quiet")


func arc_icon(arc: String) -> Texture2D:
	match arc:
		"F": return texture("arc_fore.png")
		"P": return texture("arc_port.png")
		"S": return texture("arc_stbd.png")
		_: return texture("arc_turret.png")


func badge_icon(kind: String) -> Texture2D:
	match kind:
		"volley": return texture("ico_volley.png")
		"shield_pierce": return texture("ico_shield_pierce.png")
		"pd": return texture("ico_pd.png")
		"reload": return texture("ico_reload.png")
		"armor_pierce": return texture("ico_armor_pierce.png")
		_: return null


static func arc_short_label(w: Dictionary) -> String:
	var arc := str(w.get("arc", "T"))
	if str(w.get("k", "")) == "flak":
		return "Point defence"
	match arc:
		"F": return "Fore"
		"P": return "Port"
		"S": return "Starboard"
		"T": return "Turret"
		_: return arc


static func faction_display_name(C, fac: String) -> String:
	if C != null and C.FACTIONS is Dictionary and C.FACTIONS.has(fac):
		return str(C.FACTIONS[fac].get("n", fac.capitalize()))
	return fac.capitalize()


## The rules object every shipyard word reads from (issue 3352 run 4): godot/rules/rules.gd with its tables loaded, made
## once per screen. Arc spans, hit limits, range costs, point defence and turn costs all come from it.
var _rules = null

func rules():
	if _rules == null:
		_rules = load_rules()
	return _rules


static func load_rules():
	var r = BattleAPI.RulesScript.new()
	var err: String = r.load_tables(BattleAPI.TABLES_PATH)
	if not err.is_empty():
		push_error("shipyard rules: " + err)
	return r


## The exact firing arc span of a fixed arc, found by asking rules.gd (_in_arc_angle, and _wide_fixed_arc for Swivel Arc
## Mounts) at every whole degree from -180 to 179. Returns {"all_round", "start_deg", "end_deg", "arc"}.
static func arc_span(rules_obj, arc: String, chaser := false) -> Dictionary:
	if arc == "T":
		return {"all_round": true, "start_deg": -180.0, "end_deg": 180.0, "arc": arc}
	var inside: Array[int] = []
	for deg in range(-180, 180):
		var ok: bool = rules_obj._in_arc_angle(float(deg), arc)
		if not ok and chaser:
			ok = rules_obj._wide_fixed_arc(float(deg), arc)
		if ok:
			inside.append(deg)
	if inside.size() >= 360:
		return {"all_round": true, "start_deg": -180.0, "end_deg": 180.0, "arc": arc}
	if inside.is_empty():
		return {"all_round": false, "start_deg": 0.0, "end_deg": 0.0, "arc": arc}
	return {"all_round": false, "start_deg": float(inside[0]), "end_deg": float(inside[inside.size() - 1]), "arc": arc}


static func _signed_deg(v: float) -> String:
	var i := int(round(v))
	return ("+%d" % i) if i > 0 else str(i)


## An arc span in words, nearer the bow first: "-60 to +60 deg off bow", "+30 to +150", "-30 to -150", "all round, 360 deg".
static func arc_words(span: Dictionary) -> String:
	if bool(span["all_round"]):
		return "all round, 360 deg"
	var a := float(span["start_deg"])
	var b := float(span["end_deg"])
	if a < 0.0 and b <= 0.0:   # port side: name the bow edge first
		return "%s to %s deg off bow" % [_signed_deg(b), _signed_deg(a)]
	return "%s to %s deg off bow" % [_signed_deg(a), _signed_deg(b)]


## Whether this weapon fires wider under Swivel Arc Mounts (rules.gd chaserArc: fixed, non-turret weapons only).
static func swivel_widens(derived: Dictionary, w: Dictionary) -> bool:
	var fx = derived.get("fx")
	if not (fx is Dictionary) or fx.get("chaser") == null or float(fx.get("chaser")) <= 0.0:
		return false
	return str(w.get("k", "")) != "turret" and str(w.get("arc", "T")) != "T"


static func _module_name_with(C, fx_key: String, fallback: String) -> String:
	if C != null and C.MODULES is Dictionary:
		for id in C.MODULES:
			var fx = C.MODULES[id].get("fx")
			if fx is Dictionary and fx.has(fx_key):
				return str(C.MODULES[id].get("n", fallback))
	return fallback


## The hover words of the four ship stats, each read from rules.gd and tables.json (issue 3352 run 4: Astra found "Free
## 60-degree turns" where every turn in place costs movement). Keys ARMOR, SPEED, TURNS, COMMAND.
static func stat_tips(C, rules_obj, ship: Dictionary, derived: Dictionary) -> Dictionary:
	var fac: String = str(C.factionOfTpl(ship["tpl"])) if C != null else ""
	var mr: Dictionary = {}
	if rules_obj != null and rules_obj.MOVE_RULES is Dictionary and rules_obj.MOVE_RULES.has(fac):
		mr = rules_obj.MOVE_RULES[fac]
	var drive := ""
	var moves := ["pivot", "rev", "slip", "over", "evadeAt"].any(func(key): return mr.has(key))   # a drive rule, not a gun rule
	if moves:
		drive = "\n%s: %s" % [str(mr.get("n", "")), str(mr.get("d", ""))]
	var cost: int = int(BattleAPI.RulesScript.TURN_MP_COST)
	var turn_line := "Turns in place each activation, 60 degrees each. Each turn costs %d movement point%s." % [cost, "" if cost == 1 else "s"]
	if C != null and C.jt(mr.get("pivot")):
		turn_line += drive
	var speed_line := "Movement points each activation. Moving and turning both spend them."
	if not C.jt(mr.get("pivot")):
		speed_line += drive
	return {
		"ARMOR": "Cuts hull damage that gets past the shields by up to %s." % C.pct(derived["armor"]),
		"SPEED": speed_line,
		"TURNS": turn_line,
		"COMMAND": "Command points this ship takes from your fleet's limit.",
	}


## Compute every armament figure directly from Campaign.derive(), rules.gd and its tables. Never hard-codes a weapon
## stat or a rule number: arcs come from rules.gd's arc tests, hit limits from HIT_FLOOR and HIT_CAP, the range cost from
## nearRangeCost, point defence from PD_INTERCEPTS and PD_INTERCEPT_CHANCE (issue 3352 run 4).
static func weapon_summary(C, derived: Dictionary, w: Dictionary, rules_obj = null) -> Dictionary:
	var R = rules_obj if rules_obj != null else load_rules()
	var RS = BattleAPI.RulesScript
	var fx: Dictionary = derived.get("fx", {}) if derived.get("fx") is Dictionary else {}
	var shots: int = maxi(1, int(round(float(w.get("shots", 1)))))
	var dmg_mult: float = float(derived.get("dmg", 1.0))
	var per_shot: float = float(w.get("dmg", 0.0)) * dmg_mult
	var volley: float = float(shots) * per_shot
	var max_range: int = int(round(float(w.get("r", 1))))
	var long_aim: float = float(C.z0(fx.get("longAim")))
	var raw_opt: float = float(w.get("opt", max_range)) + long_aim
	var opt_range: int = clampi(int(round(raw_opt)), 1, maxi(1, max_range))
	var hit_floor: float = float(RS.HIT_FLOOR)
	var hit_cap: float = float(RS.HIT_CAP)
	var raw_hit: float = float(w.get("acc", 0)) + float(derived.get("aim", 0))
	var base_hit: int = int(clampf(RS.JSM.jsround(raw_hit), hit_floor, hit_cap))   # at 1 hex, before the target's evasion
	var best_cost: float = float(R.nearRangeCost({"fx": fx}, w, opt_range))   # R560: distance costs inside best range too
	var best_hit: int = int(clampf(RS.JSM.jsround(raw_hit - best_cost), hit_floor, hit_cap))
	var falloff: float = float(w.get("fall", 0.0))
	var crit_pct: int = int(round(float(w.get("crit", 0)) + float(derived.get("crit", 0))))
	var pierce_pct: int = int(round(float(C.z0(w.get("pierce"))) * 100.0))
	var armor_pierce_pct: int = int(round(float(C.z0(w.get("armorPierce"))) * 100.0))
	var ion_mult: float = float(C.z0(w.get("ion")))
	var vs_sq: float = float(C.z0(w.get("vsSq")))
	var vs_cap: float = float(C.z0(w.get("vsCap")))
	var reload_cd: int = int(round(float(C.z0(w.get("cd")))))
	var trait_key: String = str(w.get("trait", ""))
	var trait_desc: String = ""
	if not trait_key.is_empty() and C.WTRAITS is Dictionary and C.WTRAITS.has(trait_key):
		trait_desc = str(C.WTRAITS[trait_key].get("d", ""))
	var arc: String = str(w.get("arc", "T"))
	var kind: String = str(w.get("k", "battery"))
	var arc_label: String = arc_short_label(w)
	var swivel := swivel_widens(derived, w)
	var span := arc_span(R, arc, false)
	var wide_span := arc_span(R, arc, true) if swivel else span

	var dmg_str: String = C.numstr(snappedf(volley, 0.1)) + " dmg"
	var per_shot_str: String = C.numstr(snappedf(per_shot, 0.1))
	var parts := PackedStringArray()
	if vs_sq > 1.0:
		parts.append("%s (%sx vs wings)" % [dmg_str, C.numstr(snappedf(vs_sq, 0.1))])
	else:
		parts.append(dmg_str)
	if pierce_pct > 0:
		parts.append("%d%% shield pierce" % pierce_pct)
	elif armor_pierce_pct > 0:
		parts.append("%d%% armor pierce" % armor_pierce_pct)
	elif ion_mult > 1.0:
		parts.append("%sx vs shields" % C.numstr(snappedf(ion_mult, 0.1)))
	if opt_range < max_range and pierce_pct == 0 and armor_pierce_pct == 0 and ion_mult <= 1.0:
		parts.append("Range %d (best %d)" % [max_range, opt_range])
	else:
		parts.append("Range %d" % max_range)
	if reload_cd > 0:
		parts.append("Reload %d" % reload_cd)
	parts.append("%d%% hit at %d" % [best_hit, opt_range])

	var badge_kind := "volley"
	if kind == "flak":
		badge_kind = "pd"
	elif pierce_pct > 0:
		badge_kind = "shield_pierce"
	elif armor_pierce_pct > 0:
		badge_kind = "armor_pierce"
	elif reload_cd > 0:
		badge_kind = "reload"

	var arc_name: String = {"F": "Fore", "P": "Port", "S": "Starboard", "T": "Turret"}.get(arc, arc)
	var arc_line := "Arc: %s (%s)" % [arc_name, arc_words(wide_span)]
	if swivel:
		var pen: int = int(round(float(C.z0(fx.get("chaser"))) * 100.0))
		arc_line += "\n%s: %d%% damage outside the normal %s" % [_module_name_with(C, "chaser", "Swivel Arc Mounts"), -pen, arc_words(span)]
	var hit_line := "Hit before evasion and cover: %d%% at 1 hex" % base_hit
	if opt_range > 1:
		hit_line += ", %d%% at best range %d" % [best_hit, opt_range]
	if opt_range < max_range and falloff > 0.0:
		hit_line += ", then -%s%% a hex out to %d" % [C.numstr(falloff), max_range]
	hit_line += " (always %d%% to %d%%)" % [int(hit_floor), int(hit_cap)]
	var tip_lines := PackedStringArray([
		"%s · %s" % [str(w.get("n", "Weapon")), arc_label],
		arc_line,
		"Volley: %d x %s = %s" % [shots, per_shot_str, dmg_str],
		"Range: up to %d hexes (best at %d)" % [max_range, opt_range],
		hit_line,
	])
	if crit_pct > 0:
		tip_lines.append("Crit chance: %d%%" % crit_pct)
	if pierce_pct > 0:
		tip_lines.append("Shield pierce: %d%% bypasses shields" % pierce_pct)
	if armor_pierce_pct > 0:
		tip_lines.append("Armor pierce: ignores %d%% of target armor" % armor_pierce_pct)
	if ion_mult > 1.0:
		tip_lines.append("Ion: %sx damage against shields" % C.numstr(snappedf(ion_mult, 0.1)))
	if vs_sq > 1.0:
		tip_lines.append("Vs wings: %sx damage" % C.numstr(snappedf(vs_sq, 0.1)))
	if kind == "flak":
		# Artoo on PR 3873: the two point-defence uses measure range from different things (rules.gd rocketDefense and the
		# wing intercept in the attack path), and only the wing volley always spends an intercept.
		tip_lines.append("Point defence: %d intercepts a round." % int(RS.PD_INTERCEPTS))
		tip_lines.append("  Rockets and torpedoes fired at a friendly ship within %d hexes of this one: each intercept downs a shot %d%% of the time (normal chance); a miss spends nothing." % [
			max_range, int(round(float(RS.PD_INTERCEPT_CHANCE) * 100.0))])
		tip_lines.append("  A wing within %d hexes of this ship that attacks a friendly ship: this gun fires at it, spending one intercept." % max_range)
	if vs_cap > 0.0 and vs_cap < 1.0:
		tip_lines.append("Vs ships: %d%% damage" % int(round(vs_cap * 100.0)))
	if reload_cd > 0:
		tip_lines.append("Reload: %d turn%s" % [reload_cd, "" if reload_cd == 1 else "s"])
	if not trait_desc.is_empty():
		tip_lines.append("Trait: " + trait_desc)

	return {
		"name": str(w.get("n", "Weapon")),
		"arc": arc,
		"arc_label": arc_label,
		"kind": kind,
		"shots": shots,
		"per_shot": per_shot,
		"volley": volley,
		"max_range": max_range,
		"opt_range": opt_range,
		"base_hit": base_hit,
		"best_hit": best_hit,
		"falloff": falloff,
		"crit": crit_pct,
		"pierce_pct": pierce_pct,
		"armor_pierce_pct": armor_pierce_pct,
		"ion_mult": ion_mult,
		"vs_sq": vs_sq,
		"reload": reload_cd,
		"swivel": swivel,
		"arc_span": wide_span,
		"normal_arc_span": span,
		"badge_kind": badge_kind,
		"summary_line": " · ".join(parts),
		"tooltip": "\n".join(tip_lines),
	}
