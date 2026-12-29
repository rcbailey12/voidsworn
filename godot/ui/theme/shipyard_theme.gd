extends RefCounted
## Shipyard R6 (issue #3352): materials, frames, icons and rules-backed armament formatting.
## Unified UI (Ryan, Dec 14 03:19 UTC): the yard wears the one shared cool gunmetal Tier 3 kit (t3_kit.gd) like the
## battle HUD, Settings, the Admiral Desk, Career, Debrief and the campaign map. No material fork of its own: the arc
## bench (the diagram well) is the IDENTITY frame; consoles, headers and the hover card are UTILITY; tabs and fleet cards
## are the kit's picks (wire_pick, the ember rim when picked); orders are the kit's command button; Leave is the kit's
## ember go button. Colours come from the kit's meaning table (UiF2), never a warm hex of the yard's own.
## Instance-owned texture cache: zero script-level GPU statics, freed automatically with the screen.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const BattleAPI := preload("res://rules/battle_api.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")

const ART_DIR := "res://ui/theme/shipyard_art/"

# The shared gunmetal palette: each line names its kit meaning (T3.MEANING), so the yard reads as the same game.
const SCREEN_BG := UiF2.TROUGH_BG                 # &"groove": the dark behind every Tier 3 screen
const BACKDROP_VIGNETTE := Color(0.025, 0.03, 0.04, 0.82)
const CONSOLE_BG := UiF2.OBSIDIAN_BG              # &"face"
const WELL_BG := UiF2.TROUGH_BG                   # &"groove"
const TILE_BG := UiF2.OBSIDIAN_BG                 # &"face"
const CARD_BG := UiF2.OBSIDIAN_BG                 # &"face"
const DIVIDER := UiF2.STEEL_BORDER                # &"edge"
const HAIR := UiF2.STEEL_BORDER                   # &"edge"
const TRACK := UiF2.BAR_TRACK                     # &"track"
const HULL_BONE := UiF2.HULL_FILL                 # &"hull"
const HULL_LOW := GS.HULL_LOW
# The damaged-hull warning on the gunmetal IDENTITY bench: battle's #ff5530 is 3.8:1 there, this lifted coral is 5.4:1 on
# its brightest stop #2d3740 (RULEBOOK 9.4, Neon r7 on PR 3873).
const HULL_LOW_BENCH := Color("#ff8e72")
const GLACIER := GS.GLACIER
const EMBER := UiF2.EMBER                         # &"act"
const ON_EMBER := GS.ON_EMBER
const TEXT := UiF2.TEXT_PRIMARY                   # &"text"
const TEXT2 := UiF2.TEXT_SECONDARY                # &"text_quiet"
const TEXT3 := UiF2.TEXT_MUTED                    # &"text_dim"
# Decommission, the one order that cannot be undone: a pale rust on the kit's command face. 5.5:1 on the resting face and
# 4.6:1 on the hover face (RULEBOOK 9.4); pressed and focused it takes the kit's bright ink like every command button.
const DESTRUCTIVE_TEXT := Color("#ffa48f")

# Diagram colours: ember arcs (the kit's act colour family), a brighter overlap, cool steel range rings and point-defence
# edge so the bench's hairlines sit on the gunmetal IDENTITY frame without a warm clash; glacier for the shield ring only.
const ARC_FILL := Color(0.78, 0.43, 0.14, 0.40)
const ARC_EDGE := Color(0.95, 0.62, 0.28, 0.82)
const ARC_OVERLAP_FILL := Color(0.96, 0.62, 0.20, 0.64)
const ARC_OVERLAP_EDGE := Color(1.0, 0.78, 0.42, 0.94)
const ARC_OPT_DASH := Color(0.98, 0.72, 0.36, 0.85)
const FLAK_FILL := Color(0.55, 0.60, 0.66, 0.10)
const FLAK_EDGE := Color(0.78, 0.82, 0.88, 0.72)
const HEX_RING := Color(0.55, 0.60, 0.66, 0.24)
const HEX_RING_KEY := Color(0.62, 0.68, 0.75, 0.42)
const CALLOUT_LINE := Color(0.88, 0.68, 0.44, 0.75)
const OVERLAP_TEXT := Color("#e4a55a")
const SHIELD_HALO := Color(0.57, 0.74, 0.93, 0.82)
# The silhouette tint when a card has no painted portrait: the kit's quiet text, not a warm bronze.
const SILHOUETTE_TINT := UiF2.TEXT_SECONDARY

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


## A shared gunmetal Tier 3 frame (T3.frame_box), padded as the R6 layout asks but never inside the frame's face inset.
func kit_frame(style: StringName, k: float, pad_x: float, pad_y: float) -> StyleBox:
	var sb := T3.frame_box(style, k)
	var spec: Dictionary = T3.ART_SPECS["t3_frame_identity" if style == T3.IDENTITY else "t3_frame_utility"]
	var floor_px := float(spec["face_inset"]) + 3.0
	sb.content_margin_left = Kit.px(maxf(pad_x, floor_px), k)
	sb.content_margin_right = Kit.px(maxf(pad_x, floor_px), k)
	sb.content_margin_top = Kit.px(maxf(pad_y, floor_px), k)
	sb.content_margin_bottom = Kit.px(maxf(pad_y, floor_px), k)
	sb.set_meta("t3_style", style)
	return sb


func console_box(k: float, pad_x := 16.0, pad_y := 14.0) -> StyleBox:
	return kit_frame(T3.UTILITY, k, pad_x, pad_y)


func header_box(k: float, pad_x := 16.0, pad_y := 8.0) -> StyleBox:
	return kit_frame(T3.UTILITY, k, pad_x, pad_y)


## The arc bench: the one IDENTITY frame on the yard (R578 check 5).
func bench_box(k: float, pad_x := 8.0, pad_y := 8.0) -> StyleBox:
	return kit_frame(T3.IDENTITY, k, pad_x, pad_y)


## A picture well (a fleet card's portrait, the captain's face): the quiet steel UTILITY bezel the Admiral Desk puts round
## its portraits, padded tight so the picture fills it.
func well_box(k: float, pad_x := 2.0, pad_y := 2.0) -> StyleBox:
	var sb := T3.frame_box(T3.UTILITY, k)
	sb.content_margin_left = Kit.px(pad_x, k)
	sb.content_margin_right = Kit.px(pad_x, k)
	sb.content_margin_top = Kit.px(pad_y, k)
	sb.content_margin_bottom = Kit.px(pad_y, k)
	sb.set_meta("t3_style", T3.UTILITY)
	return sb


func tooltip_box(k: float, pad_x := 14.0, pad_y := 10.0) -> StyleBox:
	return kit_frame(T3.UTILITY, k, pad_x, pad_y)


## A meter's empty track: the kit's track colour (T3 &"track") under a groove-dark lower lip, so a bar reads cut in.
func bar_track_box(k: float) -> StyleBox:
	var sb := StyleBoxFlat.new()
	sb.bg_color = TRACK
	sb.border_color = WELL_BG
	sb.border_width_bottom = maxi(1, Kit.px(1, k))
	sb.set_corner_radius_all(0)
	return sb


func bar_fill_box(tint: Color) -> StyleBox:
	var tex := texture("bar_fill.png")   # neutral grey, tinted by meaning (hull, shield, gain, loss)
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


## A yard order (Repair, Hull to Mk II, FIT REFIT, FULL SPECS, Decommission, the quick actions): the kit's raised command
## button with all five states and its press detent, the same as every order on the Admiral Desk, Settings and Career.
## role "destructive" keeps the grammar and carries the warning in its words (DESTRUCTIVE_TEXT, RULEBOOK 9.4).
func style_command_button(b: Button, k: float, role := "quiet", size_px := 17.0) -> void:
	T3.button(b, k, "cmd", size_px)
	if role == "destructive":
		b.set_meta("destructive", true)
		for st in ["font_color", "font_hover_color"]:
			b.add_theme_color_override(st, DESTRUCTIVE_TEXT)
		Kit.wire_sound(b, "quiet")
		return
	Kit.wire_sound(b, role)


## The yard's one go action (Leave): the kit's chamfered ember go button, as LAUNCH THE CRUSADE and CONFIRM PRIORITY.
func style_go_button(b: Button, k: float, role := "primary", size_px := 20.0) -> void:
	T3.go(b, k, size_px)
	Kit.wire_sound(b, role)


## DRY DOCK, HULL BROKER: the kit's pick (T3.wire_pick), the raised command tab with the ember rim when
## picked, exactly as the Admiral Desk's faction tabs and the Career tabs. A little extra side room keeps the R6 tab width.
func style_tab_button(b: Button, k: float, active: bool) -> void:
	T3.wire_pick(b, active, k, 20.0)
	var boxes: Dictionary = b.get_meta("t3_boxes")
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var sb: StyleBoxTexture = boxes[st]
		sb.content_margin_left = Kit.px(16.0, k)
		sb.content_margin_right = Kit.px(16.0, k)
	b.add_theme_color_override("font_color", TEXT if active else TEXT2)
	Kit.wire_sound(b, "tab")


## A fleet card: the kit's pick, as the Admiral Desk's admiral tiles (raised gunmetal, the ember rim on the active ship).
func style_fleet_card(b: Button, k: float, active: bool) -> void:
	T3.wire_pick(b, active, k)
	if active:   # the ember rim already marks it: no second focus ring doubling over the rim
		b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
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
		return "Point defense"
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


## Each transaction rebuilds the screen. Share only the read-only rules tables across themes.
static var _rules: RefCounted


static func clear_static() -> void:
	_rules = null


func rules():
	return load_rules()


static func load_rules():
	if _rules != null:
		return _rules
	var r = BattleAPI.RulesScript.new()
	var err: String = r.load_tables(BattleAPI.TABLES_PATH)
	if not err.is_empty():
		push_error("shipyard rules: " + err)
	else:
		_rules = r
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


# Issue 4054 B1: a signed figure with a true minus (U+2212), never an ASCII hyphen, for deltas and penalties.
static func _minus(v: float) -> String:
	var t := String.num(absf(v), 1).trim_suffix(".0")
	return ("\u2212" + t) if v < 0.0 else t


static func _signed_deg(v: float) -> String:
	var i := int(round(v))
	return ("+%d" % i) if i > 0 else (("\u2212%d" % -i) if i < 0 else "0")   # issue 4054 B1: a true minus


## An arc span in words, nearer the bow first: "-60 to +60° off bow", "+30 to +150°", "-30 to -150°", "all round, 360°"
## (issue 4054 B3: the degree sign, never "deg").
static func arc_words(span: Dictionary) -> String:
	if bool(span["all_round"]):
		return "all round, 360°"
	var a := float(span["start_deg"])
	var b := float(span["end_deg"])
	if a < 0.0 and b <= 0.0:   # port side: name the bow edge first
		return "%s to %s° off bow" % [_signed_deg(b), _signed_deg(a)]
	return "%s to %s° off bow" % [_signed_deg(a), _signed_deg(b)]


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


## Live standing weapon damage multiplier matching rules.gd (derived["dmg"] plus broadPct, lancePct, torpPct, prowPct).
static func weapon_dmg_mult(derived: Dictionary, w: Dictionary) -> float:
	return PreviewOp.weapon_dmg_mult(derived, w)


## Compute every armament figure directly from Campaign.derive(), rules.gd and its tables. Never hard-codes a weapon
## stat or a rule number: arcs come from rules.gd's arc tests, hit limits from HIT_FLOOR and HIT_CAP, the range cost from
## nearRangeCost, point defence from PD_INTERCEPTS and PD_INTERCEPT_CHANCE (issue 3352 run 4).
static func weapon_summary(C, derived: Dictionary, w: Dictionary, rules_obj = null) -> Dictionary:
	var R = rules_obj if rules_obj != null else load_rules()
	var RS = BattleAPI.RulesScript
	var fx: Dictionary = derived.get("fx", {}) if derived.get("fx") is Dictionary else {}
	var shots: int = maxi(1, int(round(float(w.get("shots", 1)))))
	var base_mult: float = float(derived.get("dmg", 1.0))
	var dmg_mult: float = weapon_dmg_mult(derived, w)
	var per_shot: float = float(w.get("dmg", 0.0)) * dmg_mult
	var volley: float = float(shots) * per_shot
	var max_range: int = int(round(float(w.get("r", 1))))
	if w.get("opt") == null:   # a gun with no best range of its own never fades
		w = w.merged({"opt": max_range}, true)
	var long_aim: float = float(C.z0(fx.get("longAim")))
	var raw_opt: float = float(w.get("opt", max_range)) + long_aim
	var opt_range: int = clampi(int(round(raw_opt)), 1, maxi(1, max_range))
	var hit_floor: float = float(RS.HIT_FLOOR)
	var hit_cap: float = float(RS.HIT_CAP)
	var raw_hit: float = float(w.get("acc", 0)) + float(derived.get("aim", 0))
	# The row reports range alone. The hover also shows point-blank against a small hull.
	var base_hit: int = int(clampf(RS.JSM.jsround(raw_hit), hit_floor, hit_cap))
	var best_cost: float = float(R.nearRangeCost({"fx": fx}, w, opt_range))   # R560: distance costs inside nominal range too, so 1 hex always beats nominal
	var best_hit: int = int(clampf(RS.JSM.jsround(raw_hit - best_cost), hit_floor, hit_cap))
	var falloff: float = float(w.get("fall", 0.0))
	var crit_pct: int = int(round(float(w.get("crit", 0)) + float(derived.get("crit", 0))))
	var pierce_pct: int = int(round(float(C.z0(w.get("pierce"))) * 100.0))
	var armor_pierce_pct: int = roundi(float(R.armorPierceOf(w, float(C.z0(C.runFx().get("prismPierce"))))) * 100.0)   # issue 4942: with the run's Prism Core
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
		parts.append("Range %d (nominal %d)" % [max_range, opt_range])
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
		arc_line += "\n%s: %s%% damage outside the normal %s" % [_module_name_with(C, "chaser", "Swivel Arc Mounts"), _minus(-pen), arc_words(span)]
	# Issue 4054 B3: the key stats come first (they read in the hover's medium face), then the arc, then one compact hit
	# line: the falloff in a true minus, with a space before the battle's limits.
	var key_line := "Volley %d x %s = %s · Range %d · %d%% base hit at %d" % [shots, per_shot_str, dmg_str, max_range, best_hit, opt_range]
	var shooter := {"hexMoved": 1, "isSq": kind == "sq", "fx": fx}
	var target := {"isSq": kind == "flak"}
	var ship_duel: bool = not shooter["isSq"] and not target["isSq"]
	var hit_line := "%s vs. %s before defense" % [
		"Wing" if shooter["isSq"] else "Moving ship", "Wing" if target["isSq"] else "small hull"]
	var chances := PackedStringArray()
	for d in range(1, mini(2, max_range) + 1):
		var bonus: float = R.pointBlankHit(shooter, w, target, d)
		var over := maxf(0.0, d - raw_opt)
		var hit: float = raw_hit + bonus - R.nearRangeCost(shooter, w, d) - over * falloff
		chances.append("%d%% at %d %s" % [int(clampf(RS.JSM.jsround(hit), hit_floor, hit_cap)), d, "hex" if d == 1 else "hexes"])
	hit_line += "\n" + ("Point-blank: " if ship_duel else "") + ", ".join(chances)
	if ship_duel:
		hit_line += "\nBase hit without point-blank: %d%% at 1 hex" % base_hit
	if opt_range > 1:
		hit_line += ", %d%% at nominal range %d" % [best_hit, opt_range]
	if opt_range < max_range and falloff > 0.0:
		hit_line += ", then %s%% a hex out to %d" % [_minus(-falloff), max_range]
	hit_line += " (always %d%% to %d%%)" % [int(hit_floor), int(hit_cap)]
	var tip_lines := PackedStringArray([
		"%s · %s" % [str(w.get("n", "Weapon")), arc_label],
		key_line,
		arc_line,
		hit_line,
		"Nominal range %d of %d: closer is always a little easier, steeper falloff starts past it." % [opt_range, max_range],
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
		tip_lines.append("Point defense: %d intercepts a round." % int(RS.PD_INTERCEPTS))
		tip_lines.append("  Rockets and torpedoes fired at a friendly ship within %d hexes of this one: each intercept downs a shot %d%% of the time (normal chance); a miss spends nothing." % [
			max_range, int(round(float(RS.PD_INTERCEPT_CHANCE) * 100.0))])
		tip_lines.append("  A wing within %d hexes of this ship that attacks a friendly ship: this gun fires at it, spending one intercept." % max_range)
	if vs_cap > 0.0 and vs_cap < 1.0:
		tip_lines.append("Vs ships: %d%% damage" % int(round(vs_cap * 100.0)))
	if reload_cd > 0:
		tip_lines.append("Reload: %d turn%s" % [reload_cd, "" if reload_cd == 1 else "s"])
	if not trait_desc.is_empty():
		tip_lines.append("Trait: " + trait_desc)
	if not is_equal_approx(dmg_mult, base_mult) or absf(float(C.z0(fx.get("dmgPct")))) > 0.0001:
		tip_lines.append("Includes admiral, refit and protocol bonuses; battle flank, rear and crit bonuses apply in combat.")

	# Issue 4801: also what the drawn hover reads (t3_weapon_card.gd). Its facts are the battle hover's own (gun_spec), so the two never tell
	# a gun apart, then the yard's: one hit with every standing bonus, and a missing vsCap is 1 as in the rules.
	return HudModel.gun_spec(R, derived, {"shots": shots, "dmg": 0.0, "r": max_range}.merged(w, true)).merged({
		"dmg": per_shot_str,
		"vs_cap": vs_cap if vs_cap > 0.0 else 1.0,
		"trait": trait_key,
		"rockets": C.jt(w.get("rockets")),
		"ignite": C.jt(w.get("ignite")),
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
		"plate": armor_pierce_pct,
		"ion_mult": ion_mult,
		"vs_sq": vs_sq,
		"reload": reload_cd,
		"swivel": swivel,
		"arc_span": wide_span,
		"normal_arc_span": span,
		"badge_kind": badge_kind,
		"summary_line": " · ".join(parts),
		"tooltip": "\n".join(tip_lines),
	}, true)
