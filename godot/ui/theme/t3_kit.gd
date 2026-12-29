extends RefCounted
## The Tier 3 UI kit (issue 3808, docs/playbooks/screens.md "Tier 3 kit"): one shared base every Tier 3 screen uses,
## so no screen invents its own motion, corners or colour meanings (R578 checks 1, 2, 3 and 5).
##
## Motion (check 1), each one call, each instant under the player's Reduce Motion setting:
##   enter(node)              crisp mechanical lock-in: a short detent drop and settle plus one hairline ember scan rule.
##                            No slide, no fade: the node is fully opaque from its first frame.
##   wire_press(button)       recessed press on an order well: the pressed (deeper) well holds for one detent after a click.
##   readout(label, value)    monospace fire-control readout: the number ticks over in discrete steps, never a smooth roll.
##   scar_bar(...)            a hull or shield bar whose lost part stays as a bright scar for a moment, then drops.
#
##   calibrate(ring)          Hollow Sun calibration ticks light in mechanical steps (targeting lock, map jump, loading).
##   tooltip_group(host, card) one hover clock for rows that share a card (issue 4663): a short wait on the first, none on
##                            the next, and a safe triangle for a pointer on its way from a row to its card.
##   stage_focus(host)        the live 3D picture behind a menu or dialog goes slightly out of focus while it is up.
##   roll(label, seen, ...)   a menu figure (credits, hull, Renown) counts to its new value; battle readouts tick instead.
##   tab_slide(strip, k)      the ember bar that slides under a tab strip's open tab.
##   fold(parent, box)        a block that opens and shuts by its height alone; set_fold(box, on) turns it.
##   wire_refuse(button)      a blocked order answers a click with a sound, a still mark and one short shake.
##
## Motifs (check 2), all on one grammar (check 3): 60-degree hex chamfers (the slant of a board hex), one bevel profile,
## one colour meaning table, two icon weights.
##   frame(panel, style)      authored hex-chamfer frame: IDENTITY (raised bevel, groove, recessed brushed face, an ember
##                            hairline on the top-left chamfer) or UTILITY (one quiet steel edge, same corner angle).
##   wire_press(b, style)     authored order well (identity) or plain key (utility), five button states.
##   tick_divider(k)          an engraved groove with hex-spaced ticks (fine: six engraved ticks to a hex step).
##   arc_wedge(k, ...)        an engraved annular wedge on 60-degree steps (arcs, sectors, facings).
##   calibration_ring(k, ...) restrained Hollow Sun calibration ticks round a dark core.
##   button(b, k) / primary(b, k) / go(b, k) / keycap(text, k)   the ST-3 command button (issue 3370 run 5): a raised
##                            steel face with a thin lit rim, the ember-barred primary, the filled ember go button and the
##                            separate keycap pill; cmd_box() and keycap_box() serve the same art to custom-drawn controls.
##   value(b, k) / key_hint(key, words, k) / toggle_switch(on, k) / slider(k, ...) / setting_row(...) / section_head(text, k)
##                            the ST-3/ST-4 settings controls (issue 3892, R585): the chamfered value box with a thin right
##                            chevron, a keycap plus its words as one button ("Esc  Back"), the recessed slide switch with
##                            On or Off beside it, the recessed slider with ticks along its ember fill and a steel thumb, a
##                            settings row with its hairline (dimmed words when the control is disabled) and a section
##                            head over a fine engraved tick rule.
##   wire_pick(b, picked, k)  a command button resting on the ember-rimmed active art while picked (a tab, a tile).
##   recess(panel, k)         a non-button recessed trough that holds read-outs (a Command line, a fleet strip).
##   console_backdrop(k)      the opaque room behind a full-page console: a pool of gunmetal light over engraved hexes.
##   hex_floor(k)             a dark floor of engraved board hexes, repeating, to lay inside a recess.
##   calibration_edge(k, h)   a short vertical ladder of calibration ticks for the inner edge of a recess.
##   concentric_box(inner, padding, k)   the box round a rounded StyleBoxFlat whose corners share the inner one's centres
##                            (concentric_radius). Rounded flats only: the baked hex chamfers have no radius to nest.
##
## Utility versus identity (check 5): UTILITY for Settings, key hints, save and load, accessibility and raw hit % tables;
## IDENTITY for the active ship deck, the pinned target card, the shipyard arc bench and the sector jump map.
##
## Colours are the UI-F2 palette (ui_f2_theme.gd); this file adds only the motion table, the corner grammar and the
## meaning table. Art is baked by t3/bake_t3_art.gd; hairlines, ticks and wedges are drawn as UI geometry.

const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const ScarBar := preload("res://ui/theme/t3/t3_scar_bar.gd")
const Divider := preload("res://ui/theme/t3/t3_divider.gd")
const ArcWedge := preload("res://ui/theme/t3/t3_arc_wedge.gd")
const CalibRing := preload("res://ui/theme/t3/t3_calibration_ring.gd")
const CalibEdge := preload("res://ui/theme/t3/t3_calibration_edge.gd")
const TooltipGroup := preload("res://ui/theme/t3/t3_tooltip_group.gd")
const StageFocus := preload("res://ui/theme/t3/t3_stage_focus.gd")
const TabSlide := preload("res://ui/theme/t3/t3_tab_slide.gd")
const Fold := preload("res://ui/theme/t3/t3_fold.gd")
const Hold := preload("res://ui/theme/t3/t3_hold.gd")
const Deal := preload("res://ui/theme/t3/t3_deal.gd")

const ART_DIR := "res://ui/theme/t3/"
const ART_SCALE := 3.0   # the baked PNGs are 3x the design size

# ---------------------------------------------------------------- styles (check 5)
const UTILITY := &"utility"
const IDENTITY := &"identity"

# ---------------------------------------------------------------- the motion table (check 1), seconds at 1x speed
const ENTER_DROP := 6.0          # design px the node starts above its place
const ENTER_LOCK := 0.075        # drop into the detent (ease in: it accelerates into the stop)
const ENTER_SETTLE := 0.05       # the detent's 1 px rebound and settle
const ENTER_OVERSHOOT := 1.0     # design px past its place at the lock
const SCAN_TIME := 0.18          # the hairline ember scan rule crossing the node once, top to bottom
const SCAN_LINE := 1.0           # its core, design px (a 3 px soft halo sits round it)
const PRESS_HOLD := 0.07         # the pressed well holds this long after a click, so a quick tap still reads as a press
const READOUT_STEPS := 6         # a readout reaches its value in this many discrete ticks...
const READOUT_TICK := 0.035      # ...one every this many seconds
const READOUT_SIZE := 20.0       # a readout's size when the screen set none (over the 17 px floor)
const SCAR_HOLD := 0.22          # a hull or shield scar holds this long...
const SCAR_DROP := 0.12          # ...then drops in this long
const LEAVE_TIME := 0.09         # the shutter closes in this long (ease in: it snaps shut)
const CALIB_TIME := 0.36         # calibration ticks reach full in this long, one tick at a time
# Godot 4.7 Control offset_transform_* mechanical detent polish (issue 4338): visual-only, zero layout or hitbox shift.
const HOVER_LIFT := 1.5          # design px subtle visual poise on hover (never moves hitbox or Container rect)
const PRESS_NUDGE := 1.5         # design px visual downward press detent
const PRESS_SCALE := 0.985       # crisp centered micro-compression on press
const HOVER_TIME := 0.055        # hover poise settle time
const PRESS_RETURN := 0.06       # mechanical rebound after PRESS_HOLD
# Issue 4663: hover cards and the focus pull behind a menu.
const TIP_INITIAL_DELAY := 0.25  # the first hover in a group waits this long, so crossing a list flashes nothing...
const TIP_RESET_DELAY := 0.40    # ...and the next opens at once, until the pointer has been on none of them for this long
const TIP_DWELL := 0.15          # a pointer travelling to a card that stops nearing it for this long has changed its mind
const TIP_SLOP := 6.0            # design px of slack round the safe triangle
const STAGE_TIME := 0.18         # the picture behind a menu goes out of focus, and its dim rises, in this long
const STAGE_BLUR := 0.03         # the engine's DOF amount in a 1080 picture: every shape still reads, only softer
# Issue 4721: a changed figure, the open tab, a folding block and a refused press.
const ROLL_TIME := 0.25          # a changed figure counts to its new value in this long
const ROLL_PULSE := 1.06         # and starts this much larger
const ROLL_GLOW := 1.25          # a figure with no meaning colour brightens by this much instead
const SLIDE_TIME := 0.12         # the ember bar reaches the picked tab in this long
const SLIDE_BAR := 3.0           # its thickness, design px
const SLIDE_INSET := 10.0        # design px it stops short of each side of the tab
const FOLD_TIME := 0.12          # a block opens in this long, and shuts in LEAVE_TIME
const SHAKE_PX := 3.0            # design px a refused control moves each way (3 px at 100%, 4 px at 130%)
const SHAKE_TIME := 0.15         # the whole shake
const SHAKE_PATH := [-1.0, 0.6, -0.3, 0.0]   # parts of SHAKE_PX, always ending at home
const REFUSE_HOLD := 0.25        # the still mark on a refused control stays this long
# Issue 4766: an order that cannot be undone, and an offer's cards.
const HOLD_TIME := 1.0           # hold this long to confirm (Reduce Motion keeps it: it is a safety, not a flourish)
const HOLD_DRAIN := 0.2          # a full bar let go early empties in this long
const HOLD_WASH := 0.20          # the fill over the button's face: its words stay over 4.5:1
const DEAL_GAP := 0.05           # each card of an offer lands this long after the one before it
const DEAL_MAX := 8              # cards after this many land with the last of them

# ---------------------------------------------------------------- the corner, border and bevel grammar (check 3)
const CHAMFER_SLOPE := 0.57735   # tan(30 deg): every cut rises this per unit of run, a pointy-top board hex's side
const HEX_STEP := 24.0           # tick spacing on dividers, design px; every third tick is major
const HAIRLINE := 1.0            # every rule and scan line
const ICON_STROKE := {UTILITY: 1.5, IDENTITY: 2.0}   # the two icon weights, design px
# Authored 9-patch specs, all in design px (the PNG holds 3x): margins = [l, t, r, b], pad = content padding.
const ART_SPECS := {
	"t3_frame_identity": {"size": Vector2(160, 160), "chamfer": 18.0, "face_inset": 10.0, "margins": [64.0, 48.0, 24.0, 24.0], "pad": [22.0, 18.0, 22.0, 18.0]},
	"t3_frame_utility": {"size": Vector2(64, 64), "chamfer": 7.0, "face_inset": 2.0, "margins": [10.0, 10.0, 10.0, 10.0], "pad": [14.0, 10.0, 14.0, 10.0]},
	"t3_well_normal": {"size": Vector2(96, 48), "margins": [14.0, 10.0, 14.0, 10.0], "pad": [18.0, 9.0, 18.0, 9.0]},
	"t3_well_hover": {"size": Vector2(96, 48), "margins": [14.0, 10.0, 14.0, 10.0], "pad": [18.0, 9.0, 18.0, 9.0]},
	"t3_well_pressed": {"size": Vector2(96, 48), "margins": [14.0, 10.0, 14.0, 10.0], "pad": [18.0, 11.0, 18.0, 7.0]},
	"t3_well_disabled": {"size": Vector2(96, 48), "margins": [14.0, 10.0, 14.0, 10.0], "pad": [18.0, 9.0, 18.0, 9.0]},
	"t3_key_normal": {"size": Vector2(64, 40), "margins": [8.0, 8.0, 8.0, 8.0], "pad": [12.0, 6.0, 12.0, 6.0]},
	"t3_key_hover": {"size": Vector2(64, 40), "margins": [8.0, 8.0, 8.0, 8.0], "pad": [12.0, 6.0, 12.0, 6.0]},
	"t3_key_pressed": {"size": Vector2(64, 40), "margins": [8.0, 8.0, 8.0, 8.0], "pad": [12.0, 7.0, 12.0, 5.0]},
	"t3_key_disabled": {"size": Vector2(64, 40), "margins": [8.0, 8.0, 8.0, 8.0], "pad": [12.0, 6.0, 12.0, 6.0]},
	# Issue 3370 run 5: the ST-3 command button, its ember-barred primary, the filled ember go button and the keycap.
	# A raised command button keeps a 2 px drop shadow inside its bottom margin.
	"t3_cmd_normal": {"size": Vector2(96, 40), "margins": [12.0, 11.0, 12.0, 13.0], "pad": [12.0, 6.0, 12.0, 8.0]},
	"t3_cmd_hover": {"size": Vector2(96, 40), "margins": [12.0, 11.0, 12.0, 13.0], "pad": [12.0, 6.0, 12.0, 8.0]},
	"t3_cmd_pressed": {"size": Vector2(96, 40), "margins": [12.0, 11.0, 12.0, 13.0], "pad": [12.0, 7.0, 12.0, 7.0]},
	"t3_cmd_disabled": {"size": Vector2(96, 40), "margins": [12.0, 11.0, 12.0, 13.0], "pad": [12.0, 6.0, 12.0, 8.0]},
	"t3_cmd_active": {"size": Vector2(96, 40), "margins": [12.0, 11.0, 12.0, 13.0], "pad": [12.0, 6.0, 12.0, 8.0]},
	"t3_cmd_primary_normal": {"size": Vector2(96, 40), "margins": [18.0, 11.0, 12.0, 13.0], "pad": [18.0, 6.0, 12.0, 8.0]},
	"t3_cmd_primary_hover": {"size": Vector2(96, 40), "margins": [18.0, 11.0, 12.0, 13.0], "pad": [18.0, 6.0, 12.0, 8.0]},
	"t3_cmd_primary_pressed": {"size": Vector2(96, 40), "margins": [18.0, 11.0, 12.0, 13.0], "pad": [18.0, 7.0, 12.0, 7.0]},
	"t3_cmd_ember_normal": {"size": Vector2(96, 40), "margins": [12.0, 11.0, 12.0, 13.0], "pad": [12.0, 6.0, 12.0, 8.0]},
	"t3_cmd_ember_hover": {"size": Vector2(96, 40), "margins": [12.0, 11.0, 12.0, 13.0], "pad": [12.0, 6.0, 12.0, 8.0]},
	"t3_cmd_ember_pressed": {"size": Vector2(96, 40), "margins": [12.0, 11.0, 12.0, 13.0], "pad": [12.0, 7.0, 12.0, 7.0]},
	"t3_keycap": {"size": Vector2(32, 26), "margins": [6.0, 6.0, 6.0, 7.0], "pad": [7.0, 3.0, 7.0, 5.0]},
	"t3_keycap_dim": {"size": Vector2(32, 26), "margins": [6.0, 6.0, 6.0, 7.0], "pad": [7.0, 3.0, 7.0, 5.0]},
	# Issue 3892 (ST-4 Settings, R585): the settings controls. The slider track and fill pad to the track's height (Godot
	# draws a slider's track as tall as its box's minimum size); the thumb is served as the slider's grabber icon.
	"t3_switch_track": {"size": Vector2(44, 22), "margins": [6.0, 6.0, 6.0, 6.0], "pad": [0.0, 0.0, 0.0, 0.0]},
	"t3_switch_knob_on": {"size": Vector2(18, 14), "margins": [4.0, 4.0, 4.0, 4.0], "pad": [0.0, 0.0, 0.0, 0.0]},
	"t3_switch_knob_off": {"size": Vector2(18, 14), "margins": [4.0, 4.0, 4.0, 4.0], "pad": [0.0, 0.0, 0.0, 0.0]},
	"t3_slider_track": {"size": Vector2(48, 12), "margins": [5.0, 5.0, 5.0, 5.0], "pad": [0.0, 6.0, 0.0, 6.0]},
	"t3_slider_fill": {"size": Vector2(48, 12), "margins": [5.0, 5.0, 5.0, 5.0], "pad": [0.0, 6.0, 0.0, 6.0]},
	"t3_slider_thumb": {"size": Vector2(12, 24), "margins": [0.0, 0.0, 0.0, 0.0], "pad": [0.0, 0.0, 0.0, 0.0]},
	"t3_slider_thumb_hover": {"size": Vector2(12, 24), "margins": [0.0, 0.0, 0.0, 0.0], "pad": [0.0, 0.0, 0.0, 0.0]},
	"t3_slider_thumb_disabled": {"size": Vector2(12, 24), "margins": [0.0, 0.0, 0.0, 0.0], "pad": [0.0, 0.0, 0.0, 0.0]},
	# issue 3891 (Admiral Desk): a non-button recess and a repeating hex floor (a tile, not a 9-patch)
	"t3_recess": {"size": Vector2(120, 80), "margins": [18.0, 14.0, 18.0, 14.0], "pad": [16.0, 12.0, 16.0, 12.0]},
	"t3_hex_floor": {"size": Vector2(24, 42), "margins": [0.0, 0.0, 0.0, 0.0], "pad": [0.0, 0.0, 0.0, 0.0], "tile": true},
	# issue 3891 run 2: the level gauge's steel-rimmed cell and its VERD progress fill
	"t3_gauge_slot": {"size": Vector2(32, 14), "margins": [5.0, 5.0, 5.0, 5.0], "pad": [0.0, 0.0, 0.0, 0.0]},
	"t3_gauge_fill": {"size": Vector2(32, 14), "margins": [5.0, 5.0, 5.0, 5.0], "pad": [0.0, 0.0, 0.0, 0.0]},
	# Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A): the E3 stat pill, 9-patched so any width wears the same corner cut and rim
	"t3_pill": {"size": Vector2(64, 32), "margins": [8.0, 8.0, 8.0, 8.0], "pad": [10.0, 4.0, 10.0, 4.0]},
}
# Thin marks with no solid face (issue 3892), served only as icons through art_texture(): the slider's engraved tick and
# the value box's step chevron (baked white; tint by meaning).
const ICON_SPECS := {
	"t3_slider_tick": {"size": Vector2(2, 5)},
	"t3_chevron": {"size": Vector2(10, 16)},
}

# ---------------------------------------------------------------- one set of colour meanings (check 3)
# Every Tier 3 screen colours by meaning through this table, never by its own hex.
const MEANING := {
	&"act": UiF2.EMBER,             # the next action, the picked thing, the scan rule
	&"act_core": UiF2.EMBER_CORE,   # the hot centre of an ember line
	&"shield": UiF2.SHIELD_GLACIER, # shields and nothing else (RULEBOOK 9.5)
	&"hull": UiF2.HULL_FILL,        # hull
	&"danger": Color("#ff7f70"),    # low hull, losses, drawbacks: red enough to warn, 5:1 as words on gunmetal (issue 4299)
	&"hunter": UiF2.ALERT_HUNTER,     # the Hunter and nothing else
	&"text": UiF2.TEXT_PRIMARY,
	&"text_quiet": UiF2.TEXT_SECONDARY,
	&"text_dim": Color("#a2aab6"),  # the quietest words that must still be read: 5:1 on gunmetal (issue 4299)
	&"disabled": UiF2.TEXT_DISABLED,
	&"edge": UiF2.STEEL_BORDER,     # engraved rules, ticks at rest
	&"edge_lit": UiF2.STEEL_LIGHT,  # the lit lip of a groove
	&"groove": UiF2.TROUGH_BG,      # the dark of a groove or a recess
	&"face": UiF2.OBSIDIAN_BG,
	&"track": UiF2.BAR_TRACK,
	&"progress": GS.VERD,           # progress toward an unlock (mastery levels): not an action, so never ember
	# Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A): the six E3 pill tones. Each reads over the pill's dark steel face
	# (#141920) at >= 5.0 : 1 WCAG contrast and never sits on the ember accent reserved for the next action.
	&"good": GS.VERD,               # a gain, an opening in the enemy (emerald, kin to the progress colour)
	&"bad": UiF2.HULL_LOW,          # a cost to the player, an enemy strength (crimson, kin to danger)
	&"warn": Color("#e6a944"),      # a warning that is not the Hunter (amber, not ember)
	&"money": Color("#e8cf6a"),     # credits, biomass, Renown, pay (warm brass gold, distinct from ember)
	&"neutral": UiF2.TEXT_SECONDARY,    # a plain fact for both sides, a quiet readout
}

static func colour(meaning: StringName) -> Color:
	return MEANING.get(meaning, UiF2.TEXT_PRIMARY)


# ---------------------------------------------------------------- Title Case (issue 4299)
# Buttons and item names print in Title Case whatever case the tables hold them in ("Reinforced fore plating"). A word that
# already carries a capital or a figure is left alone, and so are the short joining words inside a name and the currency after a price.
const SMALL_WORDS := ["a", "an", "and", "as", "at", "but", "by", "for", "from", "in", "into", "of", "on", "onto", "or", "per", "the", "to", "with", "vs", "cr", "bio", "biomass"]

static func title_case(text: String) -> String:
	var words := text.split(" ")
	for i in words.size():
		var word := words[i]
		if word.rstrip(").,") in SMALL_WORDS and i > 0 and not words[i - 1].ends_with(":"):
			continue
		var parts := word.split("-")
		for j in parts.size():
			parts[j] = _capital(parts[j])
		words[i] = "-".join(parts)
	return " ".join(words)


static func _capital(word: String) -> String:
	for i in word.length():
		var ch := word[i]
		if ch.to_upper() != ch.to_lower():
			# A figure's own unit ("2x", "40cr") keeps its case.
			return word if i > 0 and word[i - 1].is_valid_int() else word.left(i) + ch.to_upper() + word.substr(i + 1)
	return word


# ---------------------------------------------------------------- words that stay readable (issue 4299, RULEBOOK 9.4)
const GUNMETAL := Color("#282e37")   # the identity frame's face as the eye averages it: what words on a dialog sit on

static func contrast(a: Color, b: Color) -> float:
	var la := a.srgb_to_linear().get_luminance()
	var lb := b.srgb_to_linear().get_luminance()
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


# A tint (a faction's purple, say) lifted toward the primary text colour until its words read on gunmetal.
static func text_safe(col: Color, want := 5.2, on := GUNMETAL) -> Color:
	var out := Color(col, 1.0)
	for i in 20:
		if contrast(out, on) >= want:
			return out
		out = Color(col, 1.0).lerp(UiF2.TEXT_PRIMARY, (i + 1) * 0.05)
	return UiF2.TEXT_PRIMARY


# The dark plate behind words that lie over a live scene (the shipyard's gantry): 7:1 for the kit's text colours whatever
# is behind it.
const SCRIM := Color(0.024, 0.031, 0.040, 0.92)

static func scrim_box(k: float, pad_x := 10.0, pad_y := 4.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = SCRIM
	s.set_corner_radius_all(0)
	s.anti_aliasing = false
	for side in [SIDE_LEFT, SIDE_RIGHT]:
		s.set_content_margin(side, px(pad_x, k))
	for side in [SIDE_TOP, SIDE_BOTTOM]:
		s.set_content_margin(side, px(pad_y, k))
	return s


static func px(v: float, k: float) -> int:
	return UiScale.px(v, k)


# ---------------------------------------------------------------- concentric corners (issue 4663)
# Two rounded corners read as one shape when their arcs share a centre: the outer radius is the inner radius plus the gap
# between them. The same radius on both leaves the gap fat at the corner. This is for StyleBoxFlat corners alone; the
# kit's own frames, wells and pills are cut on the 60-degree hex slant and nest by their art's margins.
static func concentric_radius(inner_radius: float, padding: float) -> float:
	return maxf(0.0, inner_radius + padding)


# The box that wraps `inner` with `padding` design px all round. Each corner follows its own inner corner, and a square
# inner corner stays square: a sharp point has no arc to share. Radius and margin round once, together, so the centres
# still agree at a fractional UI scale.
static func concentric_box(inner: StyleBoxFlat, padding: float, k: float, face := UiF2.OBSIDIAN_BG, edge := Color.TRANSPARENT, edge_w := 0.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	var pad := maxi(0, px(padding, k))
	s.bg_color = face
	s.border_color = edge
	s.set_border_width_all(maxi(0, px(edge_w, k)))
	s.set_content_margin_all(pad)
	for corner in [CORNER_TOP_LEFT, CORNER_TOP_RIGHT, CORNER_BOTTOM_RIGHT, CORNER_BOTTOM_LEFT]:
		var radius := inner.get_corner_radius(corner)
		s.set_corner_radius(corner, int(concentric_radius(radius, pad)) if radius > 0 else 0)
	s.corner_detail = maxi(inner.corner_detail, 8)
	s.anti_aliasing = inner.anti_aliasing
	return s


# ---------------------------------------------------------------- Reduce Motion
# The player's setting (Settings > Reduce motion, main.settings["reduce_motion"]). Every motion call takes rm: true or
# false forces it (tests, previews); null reads the setting through the node's tree.
static var force_reduce_motion = null   # tests and the demo set this; null in the game

static func reduce_motion_for(node: Node, rm = null) -> bool:
	if rm != null:
		return bool(rm)
	if force_reduce_motion != null:
		return bool(force_reduce_motion)
	if node == null or not node.is_inside_tree():
		return false
	var main := node.get_node_or_null("/root/Main")
	return main != null and "settings" in main and bool(main.settings.get("reduce_motion", false))


# The player's setting (Settings > Reduce flashing, main.settings["reduce_flashing"]). rf: true or false forces it
# (tests, previews); null reads the setting through the node's tree.
static var force_reduce_flashing = null   # tests set this; null in the game

static func reduce_flashing_for(node: Node, rf = null) -> bool:
	if rf != null:
		return bool(rf)
	if force_reduce_flashing != null:
		return bool(force_reduce_flashing)
	if node == null or not node.is_inside_tree():
		return false
	var main := node.get_node_or_null("/root/Main")
	return main != null and "settings" in main and bool(main.settings.get("reduce_flashing", false))


static func _kill(node: Node, key: String) -> void:
	if node.has_meta(key):
		var tw = node.get_meta(key)
		if tw is Tween and tw.is_valid():
			tw.kill()
		node.remove_meta(key)


# ---------------------------------------------------------------- hover cards and the picture behind (issue 4663)
# One clock for triggers that share a card. popup_rect returns the open card's global rect (an empty one when it is hidden).
# Then group.add(trigger, open, close, arm, disarm, focus) for each trigger. The group goes with its host.
static func tooltip_group(host: Node, popup_rect := Callable(), k := 1.0, initial_delay := TIP_INITIAL_DELAY) -> TooltipGroup:
	var group := TooltipGroup.new()
	group.name = "TooltipGroup"
	group.popup_rect = popup_rect
	group.initial_delay = initial_delay
	group.reset_delay = TIP_RESET_DELAY
	group.dwell = TIP_DWELL
	group.slop = float(px(TIP_SLOP, k))
	host.add_child(group, false, Node.INTERNAL_MODE_BACK)
	return group


# Puts the live 3D picture behind `host` (a Control, or a CanvasLayer) out of focus for as long as the host shows. A second
# call on the same host returns the stage it already has. Pass the overlay's scrim to stage.dim() so both rise together.
# on: how a new stage starts. A host that outlives its dialogs starts it off, so it looks at nothing until the first one.
static func stage_focus(host: Node, rm = null, on := true) -> StageFocus:
	for child in host.get_children(true):
		if child is StageFocus and not child.is_queued_for_deletion():
			return child
	var stage := StageFocus.new()
	stage.name = "StageFocus"
	stage.host = host
	stage.rm = rm
	stage.time = STAGE_TIME
	stage.strength = STAGE_BLUR
	stage.on = on
	host.add_child(stage, false, Node.INTERNAL_MODE_BACK)
	return stage


# ---------------------------------------------------------------- art loading (exact at every UI scale)
# A 9-patch draws its corners at texture-pixel size, so one PNG cannot be right at both 1080 and 4K. The kit keeps the
# 3x master image and serves it through an ImageTexture whose reported size is the design size times k: corners,
# bevels and grooves scale exactly with the UI, sampled down from the master (never up past 1.4x at k 2.2).
static var _images := {}
# Issue 4478: every new scale uploads its art again, so only the last few used scales stay cached. One recency list serves
# both caches, because a shared box holds its scale's texture. Dropped art lives on while a control still wears it.
const MAX_SCALES := 8
static var _scaled := {}   # scale key -> {art name: ImageTexture}
static var _shared := {}   # scale key -> {art name: StyleBoxTexture}
static var _scales: Array[int] = []   # scale keys, least recently used first

static func clear_static() -> void:
	_images.clear()
	_scaled.clear()
	_shared.clear()
	_scales.clear()
	force_reduce_motion = null
	force_reduce_flashing = null


static func _image(name: String) -> Image:
	if _images.has(name):
		return _images[name]
	var path := ART_DIR + name + ".png"
	var img: Image = null
	if FileAccess.file_exists(path):   # a checkout: read the PNG itself
		img = Image.load_from_file(ProjectSettings.globalize_path(path))
	if (img == null or img.is_empty()) and ResourceLoader.exists(path):   # an export: the imported lossless texture
		var tex = ResourceLoader.load(path)
		if tex is Texture2D:
			img = tex.get_image()
	if img != null and img.is_empty():
		img = null
	if img != null and img.is_compressed():
		img.decompress()
	_images[name] = img
	return img


# The cache key of a UI scale (hundredths). Marks that scale as just used and drops the oldest one past the limit.
static func _use_scale(k: float) -> int:
	var key := roundi(snappedf(maxf(k, 0.1), 0.01) * 100.0)
	if _scales.is_empty() or _scales.back() != key:
		_scales.erase(key)
		_scales.append(key)
		if _scales.size() > MAX_SCALES:
			var old: int = _scales.pop_front()
			_scaled.erase(old)
			_shared.erase(old)
	return key


static func art_texture(name: String, k: float) -> Texture2D:
	var kq := snappedf(maxf(k, 0.1), 0.01)
	var cache: Dictionary = _scaled.get_or_add(_use_scale(k), {})
	if cache.has(name):
		return cache[name]
	var img := _image(name)
	if img == null:
		return null
	var spec: Dictionary = ART_SPECS[name] if ART_SPECS.has(name) else ICON_SPECS[name]
	var tex := ImageTexture.create_from_image(img)
	var sz: Vector2 = spec["size"]
	tex.set_size_override(Vector2i(maxi(1, int(round(sz.x * kq))), maxi(1, int(round(sz.y * kq)))))
	cache[name] = tex
	return tex


static func art_box(name: String, k: float) -> StyleBoxTexture:
	var spec: Dictionary = ART_SPECS[name]
	var kq := snappedf(maxf(k, 0.1), 0.01)
	var sb := StyleBoxTexture.new()
	sb.texture = art_texture(name, k)
	var m: Array = spec["margins"]
	sb.texture_margin_left = round(float(m[0]) * kq)
	sb.texture_margin_top = round(float(m[1]) * kq)
	sb.texture_margin_right = round(float(m[2]) * kq)
	sb.texture_margin_bottom = round(float(m[3]) * kq)
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	var pad: Array = spec["pad"]
	sb.content_margin_left = px(float(pad[0]), k)
	var pad_top: int = px(float(pad[1]), k)
	var pad_bot: int = px(float(pad[3]), k)
	# Issue 4338 (Rule 1): a pressed box shifts content down inside the same total vertical padding. At fractional scales
	# (e.g. 1440p k = 1.533), rounding top and bottom independently can add 1 px and shift sibling rows in a Container;
	# lock pressed vertical total to its paired normal box's rounded total.
	if name.ends_with("_pressed"):
		var norm_name := name.trim_suffix("_pressed") + "_normal"
		if ART_SPECS.has(norm_name):
			var npad: Array = ART_SPECS[norm_name]["pad"]
			if is_equal_approx(float(pad[1]) + float(pad[3]), float(npad[1]) + float(npad[3])):
				var norm_total: int = px(float(npad[1]), k) + px(float(npad[3]), k)
				pad_bot = maxi(0, norm_total - pad_top)
	sb.content_margin_top = float(pad_top)
	sb.content_margin_right = px(float(pad[2]), k)
	sb.content_margin_bottom = float(pad_bot)
	return sb


# ---------------------------------------------------------------- frames and wells (check 2, check 5)
static func frame_box(style: StringName, k: float) -> StyleBoxTexture:
	return art_box("t3_frame_identity" if style == IDENTITY else "t3_frame_utility", k)


static func frame(panel: PanelContainer, style: StringName = IDENTITY, k := 1.0) -> PanelContainer:
	panel.add_theme_stylebox_override("panel", frame_box(style, k))
	panel.set_meta("t3_style", style)
	return panel


static func well_boxes(style: StringName, k: float) -> Dictionary:
	var stem := "t3_well_" if style == IDENTITY else "t3_key_"
	var boxes := {
		"normal": art_box(stem + "normal", k),
		"hover": art_box(stem + "hover", k),
		"pressed": art_box(stem + "pressed", k),
		"disabled": art_box(stem + "disabled", k),
		"hover_pressed": art_box(stem + "pressed", k),
	}
	boxes["focus"] = UiF2.focus_box(k)
	return boxes


# ---------------------------------------------------------------- command buttons and keycaps (issue 3370 run 5)
# The ST-3 button language Ryan picked (Dec 13): one command button for every order, the ember-barred primary for the
# one main action (End ship), the filled ember button only for the go action (Confirm plan), and keys as small
# separate keycap pills. kind: "cmd", "primary" or "ember"; state: normal, hover, pressed, disabled or active.
# For Button controls (Settings, Admiral Desk and any Tier 3 screen): button() puts the ST-3 command button on b with
# all five states, primary() the ember-barred main action (one per screen), go() the filled ember go action, and
# keycap() makes a separate key pill for a hint such as "Esc  Back". Text sizes never go under the 17 px floor.
static func button(b: Button, k := 1.0, kind := "cmd", size_px := 18.0) -> Button:
	_kill(b, "t3_press_tween")
	b.set_meta("t3_press_hold", false)
	var boxes := {
		"normal": art_box(_cmd_name(kind, "normal"), k),
		"hover": art_box(_cmd_name(kind, "hover"), k),
		"pressed": art_box(_cmd_name(kind, "pressed"), k),
		"hover_pressed": art_box(_cmd_name(kind, "pressed"), k),
		"disabled": art_box(_cmd_name(kind, "disabled"), k),
		"focus": UiF2.focus_box(k),
	}
	for st in boxes:
		b.add_theme_stylebox_override(st, boxes[st])
	b.set_meta("t3_boxes", boxes)
	b.set_meta("t3_style", &"command")
	b.set_meta("t3_k", k)
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_override("font", GS.sheet_medium())
	b.add_theme_font_size_override("font_size", px(maxf(size_px, UiScale.MIN_TEXT), k))
	var ink := UiF2.TEXT_BRIGHT if kind != "ember" else Color("#100c08")
	b.add_theme_color_override("font_color", colour(&"text") if kind != "ember" else ink)
	for c in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(c, ink)
	b.add_theme_color_override("font_disabled_color", colour(&"disabled"))
	if not b.has_meta("t3_press_wired"):
		GS.button_pointer(b)
		b.set_meta("t3_press_wired", true)
		b.pressed.connect(func() -> void: press_hold(b))
	wire_hover_offset(b, k)
	return b


static func primary(b: Button, k := 1.0, size_px := 18.0) -> Button:
	return button(b, k, "primary", size_px)


static func go(b: Button, k := 1.0, size_px := 18.0) -> Button:
	return button(b, k, "ember", size_px)


static func keycap(text: String, k := 1.0, dim := false) -> PanelContainer:
	var cap := PanelContainer.new()
	cap.name = "T3Keycap"
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap.add_theme_stylebox_override("panel", art_box("t3_keycap_dim" if dim else "t3_keycap", k))
	var l := Label.new()
	l.text = KEYCAP_TEXT.get(text, text)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", GS.num())
	l.add_theme_font_size_override("font_size", px(UiScale.MIN_TEXT, k))
	l.add_theme_color_override("font_color", colour(&"text_quiet") if not dim else colour(&"disabled"))
	cap.add_child(l)
	return cap


# The short form a keycap prints (a long key name would crowd its label).
const KEYCAP_TEXT := {"Backspace": "Bksp", "Escape": "Esc", "Return": "Enter"}


static func _cmd_name(kind: String, state: String) -> String:
	match kind:
		"primary":
			if state == "disabled":
				return "t3_cmd_disabled"
			return "t3_cmd_primary_" + (state if state in ["hover", "pressed"] else "normal")
		"ember":
			if state == "disabled":
				return "t3_cmd_disabled"
			return "t3_cmd_ember_" + (state if state in ["hover", "pressed"] else "normal")
	return "t3_cmd_" + (state if state in ["hover", "pressed", "disabled", "active"] else "normal")


# Shared read-only boxes for custom-drawn controls (the battle deck draws every frame): never edit a returned box.
static func cmd_box(kind: String, state: String, k: float) -> StyleBoxTexture:
	return shared_box(_cmd_name(kind, state), k)


static func keycap_box(k: float, dim := false) -> StyleBoxTexture:
	return shared_box("t3_keycap_dim" if dim else "t3_keycap", k)


static func shared_box(name: String, k: float) -> StyleBoxTexture:
	var cache: Dictionary = _shared.get_or_add(_use_scale(k), {})
	if not cache.has(name):
		cache[name] = art_box(name, k)
	return cache[name]


# An order well (identity) or a plain key (utility) with the recessed press. Sound and hover cues stay the orders kit's.
static func wire_press(b: Button, style: StringName = IDENTITY, k := 1.0, size_px := 18.0) -> Button:
	_kill(b, "t3_press_tween")
	b.set_meta("t3_press_hold", false)
	var boxes := well_boxes(style, k)
	for st in ["normal", "hover", "pressed", "disabled", "hover_pressed", "focus"]:
		b.add_theme_stylebox_override(st, boxes[st])
	b.set_meta("t3_boxes", boxes)
	b.set_meta("t3_style", style)
	b.set_meta("t3_k", k)
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_override("font", GS.sheet_medium() if style == UTILITY else GS.sheet_name())
	b.add_theme_font_size_override("font_size", px(maxf(size_px, UiScale.MIN_TEXT), k))
	b.add_theme_color_override("font_color", colour(&"text"))
	b.add_theme_color_override("font_hover_color", UiF2.TEXT_BRIGHT)
	b.add_theme_color_override("font_pressed_color", UiF2.TEXT_BRIGHT)
	b.add_theme_color_override("font_hover_pressed_color", UiF2.TEXT_BRIGHT)
	b.add_theme_color_override("font_focus_color", UiF2.TEXT_BRIGHT)
	b.add_theme_color_override("font_disabled_color", colour(&"disabled"))
	if not b.has_meta("t3_press_wired"):
		GS.button_pointer(b)
		b.set_meta("t3_press_wired", true)
		b.pressed.connect(func() -> void: press_hold(b))
	wire_hover_offset(b, k)
	return b


# ---------------------------------------------------------------- Godot 4.7 offset_transform_* helpers (issue 4338)
# Visual-only transform offsets keep Container layout rects and mouse hitboxes 100% unchanged, and are strictly disabled
# under Reduce Motion.
static func _arm_offset_transform(node: Control) -> void:
	node.offset_transform_enabled = true
	node.offset_transform_visual_only = true
	node.offset_transform_pivot_ratio = Vector2(0.5, 0.5)


static func reset_offset_transform(node: Control) -> void:
	if node == null or not is_instance_valid(node):
		return
	_kill(node, "t3_ot_tween")
	node.set_meta("t3_ot_holding", false)
	node.offset_transform_position = Vector2.ZERO
	node.offset_transform_scale = Vector2.ONE
	node.offset_transform_rotation = 0.0
	node.offset_transform_enabled = false


static func _live_hover_y(node: Control) -> float:
	if node is BaseButton:
		var b := node as BaseButton
		if b.is_inside_tree() and b.is_visible_in_tree() and b.is_hovered() and not b.disabled and b.has_meta("t3_hover_lift"):
			return -float(px(float(b.get_meta("t3_hover_lift", HOVER_LIFT)), float(b.get_meta("t3_k", 1.0))))
	return 0.0


static func _settle_offset_hover(b: BaseButton, hovered: bool, rm = null) -> void:
	if b == null or not is_instance_valid(b):
		return
	if reduce_motion_for(b, rm) or b.disabled or not b.is_inside_tree() or not b.is_visible_in_tree():
		reset_offset_transform(b)
		return
	if b.get_meta("t3_press_hold", false) or b.get_meta("t3_ot_holding", false):
		return
	# Single tween owner ("t3_ot_tween"): stop any in-flight press rebound or hover tween before starting the next.
	_kill(b, "t3_ot_tween")
	var k := float(b.get_meta("t3_k", 1.0))
	var lift := float(b.get_meta("t3_hover_lift", HOVER_LIFT))
	var target := Vector2(0.0, -float(px(lift, k))) if hovered else Vector2.ZERO
	if hovered:
		_arm_offset_transform(b)
	elif not b.offset_transform_enabled:
		return
	var tw := b.create_tween()
	b.set_meta("t3_ot_tween", tw)
	tw.set_parallel(true)
	tw.tween_property(b, "offset_transform_position", target, HOVER_TIME).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_property(b, "offset_transform_scale", Vector2.ONE, HOVER_TIME).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.set_parallel(false)
	tw.tween_callback(func() -> void:
		if not is_instance_valid(b):
			return
		b.remove_meta("t3_ot_tween")
		if not b.is_visible_in_tree() or b.disabled:
			reset_offset_transform(b)
			return
		if not b.get_meta("t3_press_hold", false) and not b.get_meta("t3_ot_holding", false):
			if hovered and not b.is_hovered():
				_settle_offset_hover(b, false, rm)
				return
			if b.offset_transform_position.is_equal_approx(Vector2.ZERO) and b.offset_transform_scale.is_equal_approx(Vector2.ONE):
				b.offset_transform_enabled = false)


# Subtle visual-only hover poise and press detent on any BaseButton. Never moves Container layout rects or hitboxes.
static func wire_hover_offset(b: BaseButton, k := 1.0, lift := HOVER_LIFT) -> BaseButton:
	b.set_meta("t3_k", k)
	b.set_meta("t3_hover_lift", lift)
	if not b.has_meta("t3_hover_ot_wired"):
		b.set_meta("t3_hover_ot_wired", true)
		b.mouse_entered.connect(func() -> void: _settle_offset_hover(b, true))
		b.mouse_exited.connect(func() -> void: _settle_offset_hover(b, false))
		b.hidden.connect(func() -> void: reset_offset_transform(b))
		b.visibility_changed.connect(func() -> void:
			if is_instance_valid(b) and not b.is_visible_in_tree():
				reset_offset_transform(b))
		if not b.has_meta("t3_press_wired"):
			b.pressed.connect(func() -> void: press_detent(b, float(b.get_meta("t3_k", 1.0))))
	return b


# Visual-only mechanical press detent (1.5 px downward nudge + centered micro-compression), strictly disabled under Reduce Motion.
# Evaluates live hover state AFTER PRESS_HOLD finishes so a pointer exit or parent hide during press never leaves a button lifted.
static func press_detent(node: Control, k := 1.0, rm = null) -> Tween:
	if node == null or not is_instance_valid(node):
		return null
	_kill(node, "t3_ot_tween")
	if reduce_motion_for(node, rm) or not node.is_inside_tree() or not node.is_visible_in_tree():
		reset_offset_transform(node)
		return null
	_arm_offset_transform(node)
	node.set_meta("t3_ot_holding", true)
	node.offset_transform_position = Vector2(0.0, float(px(PRESS_NUDGE, k)))
	node.offset_transform_scale = Vector2(PRESS_SCALE, PRESS_SCALE)
	var tw := node.create_tween()
	node.set_meta("t3_ot_tween", tw)
	tw.tween_interval(PRESS_HOLD)
	tw.tween_callback(func() -> void:
		if not is_instance_valid(node):
			return
		node.set_meta("t3_ot_holding", false)
		node.remove_meta("t3_ot_tween")
		if reduce_motion_for(node, rm) or not node.is_inside_tree() or not node.is_visible_in_tree():
			reset_offset_transform(node)
			return
		var end_y := _live_hover_y(node)
		var rebound := node.create_tween()
		node.set_meta("t3_ot_tween", rebound)
		rebound.set_parallel(true)
		rebound.tween_property(node, "offset_transform_position", Vector2(0.0, end_y), PRESS_RETURN).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		rebound.tween_property(node, "offset_transform_scale", Vector2.ONE, PRESS_RETURN).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		rebound.set_parallel(false)
		rebound.tween_callback(func() -> void:
			if not is_instance_valid(node):
				return
			node.remove_meta("t3_ot_tween")
			if not node.is_visible_in_tree():
				reset_offset_transform(node)
				return
			if end_y != 0.0 and is_zero_approx(_live_hover_y(node)):
				if node is BaseButton:
					_settle_offset_hover(node as BaseButton, false, rm)
				else:
					reset_offset_transform(node)
				return
			if node.offset_transform_position.is_equal_approx(Vector2.ZERO) and node.offset_transform_scale.is_equal_approx(Vector2.ONE):
				node.offset_transform_enabled = false))
	return tw


# The press detent: after a click the deeper pressed well stays for PRESS_HOLD, then the button returns to its state.
static func press_hold(b: Button, rm = null) -> void:
	_kill(b, "t3_press_tween")
	if reduce_motion_for(b, rm) or not b.has_meta("t3_boxes") or not b.is_inside_tree():
		reset_offset_transform(b)
		if b.get_meta("t3_press_hold", false) and b.has_meta("t3_boxes"):
			for st in ["normal", "hover"]:
				b.add_theme_stylebox_override(st, b.get_meta("t3_boxes")[st])
		b.set_meta("t3_press_hold", false)
		return
	var boxes: Dictionary = b.get_meta("t3_boxes")
	b.add_theme_stylebox_override("normal", boxes["pressed"])
	b.add_theme_stylebox_override("hover", boxes["pressed"])
	b.set_meta("t3_press_hold", true)
	press_detent(b, float(b.get_meta("t3_k", 1.0)), rm)
	var tw := b.create_tween()
	b.set_meta("t3_press_tween", tw)
	tw.tween_interval(PRESS_HOLD)
	tw.tween_callback(func() -> void:
		b.add_theme_stylebox_override("normal", boxes["normal"])
		b.add_theme_stylebox_override("hover", boxes["hover"])
		b.set_meta("t3_press_hold", false)
		b.remove_meta("t3_press_tween"))


# ---------------------------------------------------------------- Enter: crisp mechanical lock-in (check 1)
# Container-safe visual-only detent drop via Godot 4.7 offset_transform_position (issue 4338): node.position and
# get_global_rect() stay at their settled layout rect on every frame, so Containers never fight the tween and hitboxes
# never shift. Strictly instant and disabled under Reduce Motion.
static func enter_offset(node: Control, k := 1.0, rm = null, with_scan := true) -> Tween:
	_halt(node)
	node.visible = true
	node.modulate.a = 1.0
	if reduce_motion_for(node, rm) or not node.is_inside_tree():
		reset_offset_transform(node)
		node.set_meta("t3_state", &"entered")
		return null
	_arm_offset_transform(node)
	node.set_meta("t3_state", &"entering")
	node.offset_transform_position = Vector2(0.0, -float(px(ENTER_DROP, k)))
	node.offset_transform_scale = Vector2.ONE
	var scan: Node2D = _make_scan(node, k) if with_scan else null
	var tw := node.create_tween()
	node.set_meta("t3_motion", tw)
	tw.tween_property(node, "offset_transform_position", Vector2(0.0, float(px(ENTER_OVERSHOOT, k))), ENTER_LOCK) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(node, "offset_transform_position", Vector2.ZERO, ENTER_SETTLE) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	if scan != null:
		tw.tween_interval(maxf(0.0, SCAN_TIME - ENTER_LOCK - ENTER_SETTLE))
	tw.tween_callback(func() -> void:
		reset_offset_transform(node)
		_clear_scan(node)
		node.set_meta("t3_state", &"entered")
		node.remove_meta("t3_motion"))
	if scan != null:
		var stw := scan.create_tween()
		scan.set_meta("t3_scan_tween", stw)
		scan.position.y = 0.0
		var target_h := node.size.y
		var step_scan := func(y: float) -> void:
			if not is_instance_valid(scan):
				return
			scan.position.y = y
			scan.queue_redraw()
		stw.tween_method(step_scan, 0.0, target_h, SCAN_TIME).set_trans(Tween.TRANS_LINEAR)
	return tw


# Call once the node has its place (after its container sorted it). Container children use enter_offset() so Container
# layout rects never shift; standalone Controls keep the direct drop. One ember hairline scans it top to bottom.
static func enter(node: Control, k := 1.0, rm = null) -> Tween:
	if node.get_parent() is Container:
		return enter_offset(node, k, rm, true)
	_halt(node)
	node.visible = true
	node.modulate.a = 1.0
	if reduce_motion_for(node, rm) or not node.is_inside_tree():
		node.set_meta("t3_state", &"entered")
		return null
	var home := node.position
	node.set_meta("t3_home", home)
	node.set_meta("t3_state", &"entering")
	node.position = home - Vector2(0, px(ENTER_DROP, k))
	var scan: Node2D = _make_scan(node, k)
	var tw := node.create_tween()
	node.set_meta("t3_motion", tw)
	tw.tween_property(node, "position", home + Vector2(0, px(ENTER_OVERSHOOT, k)), ENTER_LOCK) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(node, "position", home, ENTER_SETTLE).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	if scan != null:
		tw.tween_interval(maxf(0.0, SCAN_TIME - ENTER_LOCK - ENTER_SETTLE))
	tw.tween_callback(func() -> void:
		node.position = home
		node.remove_meta("t3_home")
		_clear_scan(node)
		node.set_meta("t3_state", &"entered")
		node.remove_meta("t3_motion"))
	if scan != null:
		# the scan starts with the drop: a separate tween so it crosses the node in one sweep
		var stw := scan.create_tween()
		scan.set_meta("t3_scan_tween", stw)
		scan.position.y = 0.0
		var step_scan := func(y: float) -> void:
			if not is_instance_valid(scan):
				return
			scan.position.y = y
			scan.queue_redraw()
		stw.tween_method(step_scan, 0.0, node.size.y, SCAN_TIME).set_trans(Tween.TRANS_LINEAR)
	return tw


# A drawer can be built off-tree. Wait for its first layout, and ignore a same-frame dismissal.
static func enter_drawer(panel: Control, k: float, rm: bool) -> void:
	if rm:
		enter(panel, k, true)
		return
	var ref := weakref(panel)
	var arm := func() -> void:
		var p := ref.get_ref() as Control
		if p == null or p.is_queued_for_deletion() or not p.is_inside_tree():
			return
		p.get_tree().process_frame.connect(func() -> void:
			var live := ref.get_ref() as Control
			if live != null and live.is_inside_tree() and not live.is_queued_for_deletion() and not live.has_meta("t3_state"):
				enter(live, k), CONNECT_ONE_SHOT)
	if panel.is_inside_tree():
		arm.call()
	else:
		panel.ready.connect(arm, CONNECT_ONE_SHOT)


# Stops any kit motion on the node and puts it back where it belongs.
static func _halt(node: Control) -> void:
	_kill(node, "t3_motion")
	_clear_scan(node)
	reset_offset_transform(node)
	if node.has_meta("t3_home"):
		node.position = node.get_meta("t3_home")
		node.remove_meta("t3_home")
	_close_aperture(node)


# The scan rule is a Node2D, not a Control, so a container parent never re-fits it; it draws over the node's children.
# It spans only the frame's face at its current height: inside the groove and clear of the 60-degree chamfers.
static func _make_scan(node: Control, k: float) -> Node2D:
	if reduce_flashing_for(node):
		return null
	var scan := Node2D.new()
	scan.name = "T3Scan"
	var core := float(maxi(1, px(SCAN_LINE, k)))
	var halo := float(maxi(2, px(3, k)))
	scan.draw.connect(func() -> void:
		var y := scan.position.y
		var span := face_span(node, y - halo, k)
		var span2 := face_span(node, y + halo + core, k)
		var x0 := maxf(span.x, span2.x)
		var x1 := minf(span.y, span2.y)
		if x1 <= x0:
			return
		scan.draw_rect(Rect2(x0, -halo, x1 - x0, halo * 2.0 + core), Color(colour(&"act"), 0.18))
		scan.draw_rect(Rect2(x0, 0, x1 - x0, core), Color(colour(&"act_core"), 0.95)))
	node.add_child(scan, false, Node.INTERNAL_MODE_BACK)
	node.set_meta("t3_scan", scan)
	return scan


# The x span (from, to) of a kit frame's face at height y, in the node's pixels: the hex-chamfered outline moved in by
# the frame's face inset. A node without a kit frame gives its full width. An empty span (to <= from) means no face there.
static func face_span(node: Control, y: float, k: float) -> Vector2:
	var w := node.size.x
	var h := node.size.y
	# A null default counts as no default in get_meta, so a plain node would log an error: ask has_meta first.
	var style = node.get_meta("t3_style") if node.has_meta("t3_style") else null
	if style == null:
		return Vector2(0.0, w) if y >= 0.0 and y <= h else Vector2(0.0, 0.0)
	var spec: Dictionary = ART_SPECS["t3_frame_identity" if style == IDENTITY else "t3_frame_utility"]
	var c := float(spec["chamfer"]) * k
	var d := float(spec["face_inset"]) * k
	if y < d or y > h - d:
		return Vector2(0.0, 0.0)
	# a cut through (c, 0) and (0, c * SLOPE), moved in by d along its normal: x >= c + (d - b * yy) / a
	var n := Vector2(CHAMFER_SLOPE, 1.0).normalized()
	var yy := minf(y, h - y)   # the nearer of the top and bottom cuts
	var x := maxf(d, c + (d - n.y * yy) / n.x)
	return Vector2(x, w - x)


static func _clear_scan(node: Node) -> void:
	if node.has_meta("t3_scan"):
		var s = node.get_meta("t3_scan")
		if is_instance_valid(s):
			_kill(s, "t3_scan_tween")
			s.hide()
			s.queue_free()
		node.remove_meta("t3_scan")


# ---------------------------------------------------------------- Leave: sharp shutter retract (check 1)
# A clip aperture closes on the node from top and bottom toward its middle (ease in, so it snaps shut), at full scale,
# then the node hides and its clip comes back so a later enter() finds it whole. free_after frees it. Returns the tween,
# or null when instant.
static func leave(node: Control, k := 1.0, rm = null, free_after := false) -> Tween:
	_halt(node)
	var done := func() -> void:
		_close_aperture(node)
		node.visible = false
		node.set_meta("t3_state", &"left")
		if node.has_meta("t3_motion"):
			node.remove_meta("t3_motion")
		if free_after:
			node.queue_free()
	if reduce_motion_for(node, rm) or not node.is_inside_tree() or not node.visible:
		done.call()
		return null
	node.set_meta("t3_state", &"leaving")
	var tw := node.create_tween()
	node.set_meta("t3_motion", tw)
	tw.tween_method(func(f: float) -> void: _set_aperture(node, f), 1.0, 0.0, LEAVE_TIME) \
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
	tw.tween_callback(done)
	return tw


# The shutter's aperture: the node (frame, bevels, words and all) is clipped to a band of `open` times its height,
# centred, so it closes from top and bottom at full scale. Nothing is squashed; nothing fades.
static func _set_aperture(node: Control, open: float) -> void:
	var ci := node.get_canvas_item()
	var h := node.size.y * clampf(open, 0.0, 1.0)
	node.set_meta("t3_aperture", open)
	RenderingServer.canvas_item_set_custom_rect(ci, true, Rect2(0, (node.size.y - h) * 0.5, node.size.x, h))
	RenderingServer.canvas_item_set_clip(ci, true)


static func _close_aperture(node: Control) -> void:
	if not node.has_meta("t3_aperture"):
		return
	node.remove_meta("t3_aperture")
	var ci := node.get_canvas_item()
	RenderingServer.canvas_item_set_clip(ci, node.clip_contents)
	RenderingServer.canvas_item_set_custom_rect(ci, true, Rect2(Vector2.ZERO, node.size))   # what Control itself sets


# ---------------------------------------------------------------- Respond: fire-control readout ticks (check 1)
# The label switches to the monospace number face and reaches `value` in READOUT_STEPS discrete ticks. Battle readouts
# tick; menu figures count smoothly with roll().
static func readout(label: Label, value: float, k := 1.0, rm = null, fmt := "%d", from = null) -> Tween:
	_kill(label, "t3_readout")
	label.add_theme_font_override("font", GS.num())
	if not label.has_theme_font_size_override("font_size"):
		label.add_theme_font_size_override("font_size", px(READOUT_SIZE, k))
	var target := fmt % value
	var start := float(from) if from != null else float(label.get_meta("t3_value", value))
	label.set_meta("t3_value", value)
	if reduce_motion_for(label, rm) or not label.is_inside_tree() or is_equal_approx(start, value):
		label.text = target
		return null
	var tw := label.create_tween()
	label.set_meta("t3_readout", tw)
	for i in range(1, READOUT_STEPS + 1):
		var v := lerpf(start, value, float(i) / READOUT_STEPS)
		var txt := target if i == READOUT_STEPS else fmt % v
		tw.tween_callback(func() -> void: label.text = txt).set_delay(READOUT_TICK)
	tw.tween_callback(func() -> void: label.remove_meta("t3_readout"))
	label.text = fmt % start
	return tw


# ---------------------------------------------------------------- Roll: a changed figure (issue 4721)
# `seen` is the screen's own store of what each figure last said. It outlives the label, because an order rebuilds the
# whole yard: a rebuild half way carries on from the number on the screen. A figure's first showing never rolls and its
# last frame is exactly say(to). The label keeps its own face. Call it once for each label built.
static func roll(label: Label, seen: Dictionary, key: String, to: float, say: Callable, tone := &"", rm = null) -> void:
	settle(label)
	var from := float(seen.get(key, to))
	label.set_meta("t3_roll_end", func() -> void:
		seen[key] = to
		label.text = str(say.call(to)))
	if is_equal_approx(from, to):
		settle(label)
	elif label.is_inside_tree():
		_roll_from(label, seen, key, from, to, say, tone, rm)
	else:   # a screen builds its labels before they enter the tree, where no tween runs and no setting can be read
		label.tree_entered.connect(_roll_from.bind(label, seen, key, from, to, say, tone, rm), CONNECT_ONE_SHOT)


static func _roll_from(label: Label, seen: Dictionary, key: String, from: float, to: float, say: Callable, tone: StringName, rm) -> void:
	if not label.has_meta("t3_roll_end"):   # settled while it waited
		return
	if reduce_motion_for(label, rm):
		settle(label)
		return
	var step := func(v: float) -> void:   # whole numbers on the way, rounded towards the end and never past it
		v = minf(ceilf(v), to) if to > from else maxf(floorf(v), to)
		seen[key] = v
		label.text = str(say.call(v))
	label.text = str(say.call(from))
	_arm_offset_transform(label)
	label.offset_transform_scale = Vector2.ONE * ROLL_PULSE
	label.self_modulate = colour(tone) if tone != &"" else Color(ROLL_GLOW, ROLL_GLOW, ROLL_GLOW)
	var tw := label.create_tween().set_parallel(true)
	label.set_meta("t3_roll", tw)
	tw.tween_method(step, from, to, ROLL_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(label, "offset_transform_scale", Vector2.ONE, ROLL_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(label, "self_modulate", Color.WHITE, ROLL_TIME)
	tw.chain().tween_callback(settle.bind(label))
	# The order that changed the figure has just spent about 100 ms rebuilding the yard, and a tween's next step counts those
	# long frames: three quarters of the count would be one jump. So it starts once they are behind it.
	tw.pause()
	var tree := label.get_tree()
	for i in 3:
		await tree.process_frame
	if tw.is_valid():
		tw.play()


# Ends a roll on its true value. A label that is not rolling is left alone.
static func settle(label: Label) -> void:
	_kill(label, "t3_roll")
	if not label.has_meta("t3_roll_end"):
		return
	var end: Callable = label.get_meta("t3_roll_end")
	label.remove_meta("t3_roll_end")
	end.call()
	label.self_modulate = Color.WHITE
	reset_offset_transform(label)


# ---------------------------------------------------------------- Tabs and folding blocks (issue 4721)
static func tab_slide(strip: Container, k := 1.0, rm = null) -> TabSlide:
	var bar := TabSlide.new()
	bar.setup(strip, k, rm)
	return bar


# Adds `box` to `parent` inside a clip that opens and shuts it. box.visible still says open or shut at once.
static func fold(parent: Control, box: Control) -> Fold:
	var clip := Fold.new()
	clip.setup(box)
	parent.add_child(clip)
	return clip


static func set_fold(box: Control, on: bool, rm = null) -> void:
	var clip := box.get_parent() as Fold
	if clip == null:
		box.visible = on
	else:
		clip.turn(on, 0.0 if reduce_motion_for(clip, rm) else (FOLD_TIME if on else LEAVE_TIME))


# ---------------------------------------------------------------- Hold to confirm, and dealing an offer (issue 4766)
# hold(b).filled is the only signal that means yes. The button's own `pressed` still fires on a tap and must do nothing.
static func hold(b: BaseButton, k := 1.0, rm = null) -> Hold:
	var h := hold_of(b)
	if h == null:
		h = Hold.new()
		h.setup(b, k, rm)
	return h


static func hold_of(b: Node) -> Hold:
	return b.get_node_or_null("T3Hold") as Hold if b != null else null


static func deal(host: Node, cards: Array, k := 1.0, rm = null) -> Deal:
	if cards.size() < 2 or reduce_motion_for(host, rm):
		return null
	var d := Deal.new()
	d.setup(cards, k, rm)
	host.add_child(d)
	return d


# ---------------------------------------------------------------- Refuse: a blocked press (issue 4721)
# Two short danger bars at the ends of the face, still, in every mode: the whole cue under Reduce Motion. On top of them
# one damped shake that only moves the picture and always ends at zero, so quick presses can never walk a button away.
static func refuse(node: Control, rm = null) -> void:
	if node == null or not node.is_visible_in_tree():
		return
	var k := float(node.get_meta("t3_k", UiScale.k_for(node.get_viewport_rect().size)))
	_refuse_mark(node, k)
	var reach := minf(float(px(SHAKE_PX, k)), _side_room(node))
	if reach < 1.0 or node.has_meta("t3_motion") or reduce_motion_for(node, rm):   # an entrance owns the same offset
		return
	_kill(node, "t3_ot_tween")
	_arm_offset_transform(node)
	var tw := node.create_tween()
	node.set_meta("t3_ot_tween", tw)
	for at: float in SHAKE_PATH:
		tw.tween_property(node, "offset_transform_position", Vector2(reach * at, 0.0), SHAKE_TIME / SHAKE_PATH.size()).set_trans(Tween.TRANS_SINE)
	tw.tween_callback(reset_offset_transform.bind(node))


static func _refuse_mark(node: Control, k: float) -> void:
	_kill(node, "t3_refuse")
	var mark := node.get_node_or_null("T3Refused") as Node2D
	if reduce_flashing_for(node):
		if mark != null:
			mark.hide()
		return
	if mark == null:
		mark = Node2D.new()
		mark.name = "T3Refused"
		mark.draw.connect(func() -> void:
			var line := float(maxi(2, px(3, k)))
			var span := face_span(node, node.size.y * 0.5, k)
			for x: float in [span.x, span.y - line]:
				mark.draw_rect(Rect2(x, node.size.y * 0.25, line, node.size.y * 0.5), colour(&"danger")))
		node.add_child(mark, false, Node.INTERNAL_MODE_BACK)
	mark.show()
	mark.queue_redraw()
	var tw := node.create_tween()
	node.set_meta("t3_refuse", tw)
	tw.tween_interval(REFUSE_HOLD)
	tw.tween_callback(func() -> void:
		mark.hide()
		node.remove_meta("t3_refuse"))


# How far a control can move sideways before a clipping ancestor or the edge of the screen cuts it.
static func _side_room(node: Control) -> float:
	var rect := node.get_global_rect()
	var room := node.get_viewport_rect()
	var up := node.get_parent()
	while up is Control:
		if (up as Control).clip_contents:
			room = room.intersection((up as Control).get_global_rect())
		up = up.get_parent()
	return maxf(0.0, floorf(minf(rect.position.x - room.position.x, room.end.x - rect.end.x)))


# A press on a blocked control: left mouse, or Enter or Space on the focused one. A held key refuses once.
static func refused(node: Control, e: InputEvent, rm = null) -> void:
	var click: bool = e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed
	if click or e.is_action_pressed("ui_accept"):
		_kit_text().play("ui_cancel")
		refuse(node, rm)


# Clicks only. Enter and Space first belong to the screen, where they may take a dialog's pick whatever holds the focus:
# a screen hands the ones it did not want to refused().
static func wire_refuse(b: BaseButton, rm = null) -> void:
	if b.has_meta("t3_refuse_wired"):
		return
	b.set_meta("t3_refuse_wired", true)
	b.gui_input.connect(func(e: InputEvent) -> void:
		if b.disabled and e is InputEventMouse:
			refused(b, e, rm))


# ---------------------------------------------------------------- Respond: hull or shield scar lag (check 1)
# A segmented bar on the kit's grammar. bar.set_value(v) drops the fill at once; the lost part stays as a scar (danger
# for hull, a pale glacier for shields) for SCAR_HOLD, then drops in SCAR_DROP. Under Reduce Motion there is no scar.
static func scar_bar(k: float, meaning: StringName = &"hull", value := 1.0, cells := 10, h := 8.0) -> Control:
	var bar := ScarBar.new()
	bar.setup(k, meaning, value, cells, h)
	return bar


# A level gauge (issue 3891 run 2, the desk's Mastery): one recessed, steel-rimmed cell per level (authored
# t3_gauge_slot art) with a gap between cells, the earned levels and the next one's progress filled with the authored
# VERD fill (t3_gauge_fill). fill is 0..1 across all the cells; a partly filled cell is cut cleanly at its fraction.
static func level_gauge(k: float, cells: int, fill: float, h := 14.0, gap := 6.0) -> HBoxContainer:
	cells = maxi(1, cells)
	fill = clampf(fill, 0.0, 1.0)
	var row := HBoxContainer.new()
	row.name = "T3LevelGauge"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", px(gap, k))
	row.set_meta("t3_style", &"gauge")
	row.set_meta("t3_fill", fill)
	var slot := art_box("t3_gauge_slot", k)
	var lit := art_box("t3_gauge_fill", k)
	for i in cells:
		var cell := Panel.new()
		cell.name = "GaugeCell%d" % i
		cell.custom_minimum_size = Vector2(px(12.0, k), px(h, k))
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_theme_stylebox_override("panel", slot)
		row.add_child(cell)
		var f := clampf(fill * cells - i, 0.0, 1.0)
		cell.set_meta("t3_fill", f)
		if f <= 0.0:
			continue
		# the fill is always drawn at the cell's full size and clipped at its fraction, so the 9-patch never squashes
		var clip := Control.new()
		clip.name = "Fill"
		clip.clip_contents = true
		clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		clip.anchor_bottom = 1.0
		clip.anchor_right = f
		cell.add_child(clip)
		var face := Panel.new()
		face.mouse_filter = Control.MOUSE_FILTER_IGNORE
		face.add_theme_stylebox_override("panel", lit)
		face.anchor_bottom = 1.0
		face.anchor_right = 1.0 / f
		clip.add_child(face)
	return row


# ---------------------------------------------------------------- motifs (check 2)
# fine: the ST-4 rule under headings, a groove with dense engraved ticks (six to a hex step, the sixth lit).
static func tick_divider(k: float, style: StringName = IDENTITY, fine := false) -> Control:
	var d := Divider.new()
	d.setup(k, style, fine)
	return d


# An engraved annular wedge, angles in degrees clockwise from up, snapped to 60-degree hex steps unless snap is false.
static func arc_wedge(k: float, radius: float, from_deg: float, to_deg: float, lit := false, depth := 18.0, snap := true) -> Control:
	var w := ArcWedge.new()
	w.setup(k, radius, from_deg, to_deg, lit, depth, snap)
	return w


# Restrained Hollow Sun calibration ticks for targeting, map jumps and loading: a dark core with a hairline corona and
# a ring of ticks (six majors on the hex angles). progress 0..1 lights ticks ember.
static func calibration_ring(k: float, radius := 40.0, progress := 0.0) -> Control:
	var r := CalibRing.new()
	r.setup(k, radius, progress)
	return r


static func calibrate(ring: Control, to := 1.0, rm = null) -> Tween:
	_kill(ring, "t3_calib")
	if reduce_motion_for(ring, rm) or not ring.is_inside_tree():
		ring.set_progress(to)
		return null
	var from: float = ring.progress
	var steps: int = maxi(1, int(round(absf(to - from) * ring.TICKS)))
	var tw := ring.create_tween()
	ring.set_meta("t3_calib", tw)
	for i in range(1, steps + 1):
		var v := lerpf(from, to, float(i) / steps)
		tw.tween_callback(func() -> void: ring.set_progress(v)).set_delay(CALIB_TIME / steps)
	tw.tween_callback(func() -> void:
		ring.set_progress(to)
		ring.remove_meta("t3_calib"))
	return tw


# ---------------------------------------------------------------- settings controls (issue 3892, ST-4, R585)
# The ST-3 control formatting Ryan picked for Settings (Dec 13, "ST-1's clean layout with ST-3's buttons and settings
# formatting"), made shared so every screen that offers a choice, a switch or a level uses the same pieces (R585: "Make
# sure that style of UI carries through across all UI"). All art is baked (t3/bake_t3_art.gd) and served as theme
# styleboxes and icons; only the row hairline is a theme line.
const CONTROL_H := 34.0          # design px: a value box, a switch row and a key hint all stand this tall
const SWITCH_SIZE := Vector2(44, 22)
const KNOB_SIZE := Vector2(18, 14)
const KNOB_INSET := 3.0          # design px between the knob and the slot's end
const SWITCH_GAP := 14.0         # design px from the slot to its On or Off
const CHEVRON_ROOM := 28.0       # design px kept clear at each side of a value box's text (the chevron sits in the right one)
const SLIDER_TICKS := 11         # a level in tenths: nine ticks between the ends
const ROW_PITCH := 47.0          # the mock's even row spacing at 1080 (a screen may pass less to fit a short window)
const ROW_GAP := 16.0


static func _kit_text() -> GDScript:
	return load("res://ui/theme/orders_kit.gd")


# The chamfered value box: the command button's face, its value centred, a thin step chevron at the right. A press steps
# the value (the caller connects pressed). Disabled hides the chevron: nothing to step to.
static func value(b: Button, k := 1.0, size_px := 18.0) -> Button:
	button(b, k, "cmd", size_px)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.clip_text = true
	var room := float(px(CHEVRON_ROOM, k))
	var boxes: Dictionary = b.get_meta("t3_boxes")
	for st in boxes:
		var sb: StyleBox = boxes[st]
		if st != "focus":
			sb.content_margin_left = room
			sb.content_margin_right = room
	var chev := b.get_node_or_null("NextChoice") as TextureRect
	if chev == null:
		chev = TextureRect.new()
		chev.name = "NextChoice"
		b.add_child(chev)
	chev.texture = art_texture("t3_chevron", k)
	chev.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chev.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	chev.self_modulate = colour(&"text_quiet")
	var cs: Vector2 = ICON_SPECS["t3_chevron"]["size"]
	chev.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	chev.offset_right = -px(10, k)
	chev.offset_left = chev.offset_right - px(cs.x, k)
	chev.offset_top = -px(cs.y * 0.5 + 1.0, k)   # the face's centre sits 1 px over the box's (the drop shadow below)
	chev.offset_bottom = chev.offset_top + px(cs.y, k)
	b.set_meta("t3_role", &"value")
	if not b.has_meta("t3_value_wired"):
		b.set_meta("t3_value_wired", true)
		b.draw.connect(func() -> void:
			if is_instance_valid(chev):
				chev.visible = not b.disabled)
	_kit_text().wire_sound(b, "quiet")
	return b


# A keycap and its words as one flat button ("Esc  Back"): the key pill teaches the key, the words say what it does, and
# a click does the same. role is the press cue ("back" plays the back sound).
static func key_hint(key: String, words: String, k := 1.0, cb := Callable(), role := "back") -> Button:
	var b := Button.new()
	b.name = "KeyHint_" + key
	b.text = ""
	b.tooltip_text = ""
	var empty := StyleBoxEmpty.new()
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		b.add_theme_stylebox_override(st, empty)
	b.add_theme_stylebox_override("focus", UiF2.focus_box(k))
	b.focus_mode = Control.FOCUS_ALL
	var row := HBoxContainer.new()
	row.name = "Hint"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", px(10, k))
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	var cap := keycap(key, k)
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(cap)
	var l := Label.new()
	l.name = "Words"
	l.text = words
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", GS.sheet_medium())
	l.add_theme_font_size_override("font_size", px(18, k))
	l.add_theme_color_override("font_color", colour(&"text_quiet"))
	row.add_child(l)
	b.add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var min_h := float(px(28 if role == "link" else CONTROL_H, k))
	var sync_min := func() -> void:
		if not is_instance_valid(b) or not is_instance_valid(row):
			return
		var need := row.get_combined_minimum_size()
		b.custom_minimum_size = Vector2(need.x, maxf(need.y, min_h))
	sync_min.call()
	b.ready.connect(sync_min, CONNECT_ONE_SHOT)
	row.minimum_size_changed.connect(sync_min)
	var lit := func(on: bool) -> void:
		l.add_theme_color_override("font_color", UiF2.TEXT_BRIGHT if on else colour(&"text_quiet"))
	b.mouse_entered.connect(lit.bind(true))
	b.mouse_exited.connect(func() -> void: lit.call(b.has_focus()))
	b.focus_entered.connect(lit.bind(true))
	b.focus_exited.connect(lit.bind(false))
	GS.button_pointer(b)
	_kit_text().wire_sound(b, role)
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


# The recessed slide switch: a flat button (the whole row control clicks) whose slot sits at its left with On or Off
# beside it; the knob lies at the right in ember when on, at the left in steel when off. set_switch() moves it at once
# (a mechanical detent, so nothing to soften under Reduce Motion).
static func toggle_switch(on: bool, k := 1.0, size_px := 18.0) -> Button:
	var b := Button.new()
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var empty := StyleBoxEmpty.new()
	empty.content_margin_left = px(SWITCH_SIZE.x + SWITCH_GAP, k)
	for st in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		b.add_theme_stylebox_override(st, empty)
	b.add_theme_stylebox_override("focus", UiF2.focus_box(k))
	b.focus_mode = Control.FOCUS_ALL
	b.add_theme_font_override("font", GS.sheet_medium())
	b.add_theme_font_size_override("font_size", px(maxf(size_px, UiScale.MIN_TEXT), k))
	b.add_theme_color_override("font_color", colour(&"text"))
	for c in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(c, UiF2.TEXT_BRIGHT)
	b.add_theme_color_override("font_disabled_color", colour(&"disabled"))
	b.custom_minimum_size.y = px(CONTROL_H, k)
	var slot := Panel.new()
	slot.name = "Switch"
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_theme_stylebox_override("panel", art_box("t3_switch_track", k))
	slot.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	slot.offset_left = 0
	slot.offset_right = px(SWITCH_SIZE.x, k)
	slot.offset_top = -px(SWITCH_SIZE.y * 0.5, k)
	slot.offset_bottom = slot.offset_top + px(SWITCH_SIZE.y, k)
	b.add_child(slot)
	var knob := Panel.new()
	knob.name = "Knob"
	knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
	knob.size = Vector2(px(KNOB_SIZE.x, k), px(KNOB_SIZE.y, k))
	slot.add_child(knob)
	b.set_meta("t3_k", k)
	set_switch(b, on)
	b.draw.connect(func() -> void: slot.modulate.a = 0.45 if b.disabled else 1.0)
	GS.button_pointer(b)
	_kit_text().wire_sound(b, "quiet")
	return b


static func set_switch(b: Button, on: bool) -> void:
	var k: float = b.get_meta("t3_k", 1.0)
	b.text = "On" if on else "Off"
	b.set_meta("t3_on", on)
	var knob := b.get_node("Switch/Knob") as Panel
	knob.add_theme_stylebox_override("panel", art_box("t3_switch_knob_on" if on else "t3_switch_knob_off", k))
	var kw := float(px(KNOB_SIZE.x, k))
	var x := float(px(SWITCH_SIZE.x - KNOB_INSET, k)) - kw if on else float(px(KNOB_INSET, k))
	knob.position = Vector2(x, roundf((px(SWITCH_SIZE.y, k) - px(KNOB_SIZE.y, k)) * 0.5))


# The recessed slider: a dark track, the ember fill up to a machined steel thumb, engraved ticks along both. Everything
# is the slider's own theme (track, fill and highlight boxes; grabber and tick icons), so Godot draws it.
static func slider(k := 1.0, lo := 0.0, hi := 1.0, step := 0.05, ticks := SLIDER_TICKS) -> HSlider:
	var sl := HSlider.new()
	sl.min_value = lo
	sl.max_value = hi
	sl.step = step
	sl.tick_count = ticks
	sl.ticks_on_borders = false
	sl.ticks_position = Slider.TICK_POSITION_CENTER
	sl.focus_mode = Control.FOCUS_ALL
	sl.add_theme_stylebox_override("slider", art_box("t3_slider_track", k))
	sl.add_theme_stylebox_override("grabber_area", art_box("t3_slider_fill", k))
	sl.add_theme_stylebox_override("grabber_area_highlight", art_box("t3_slider_fill", k))
	sl.add_theme_stylebox_override("focus", UiF2.focus_box(k))
	sl.add_theme_icon_override("grabber", art_texture("t3_slider_thumb", k))
	sl.add_theme_icon_override("grabber_highlight", art_texture("t3_slider_thumb_hover", k))
	sl.add_theme_icon_override("grabber_disabled", art_texture("t3_slider_thumb_disabled", k))
	sl.add_theme_icon_override("tick", art_texture("t3_slider_tick", k))
	sl.custom_minimum_size.y = px(26, k)
	sl.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return sl


# One settings row: the words at the left (wrapping, never pushing the row wider), an optional readout (a slider's
# percentage), then the control at a fixed width so a column of controls lines up; a hairline under it unless it ends
# its section. Disabled controls dim their words too. Returns the row's frame; its HBoxContainer carries meta row_label.
static func setting_row(text: String, control: Control, k: float, control_w: float, readout: Control = null,
		pitch := ROW_PITCH, hairline := true) -> PanelContainer:
	var frame := PanelContainer.new()
	frame.name = "SettingRow"
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.draw_center = false
	sb.border_width_bottom = maxi(1, px(HAIRLINE, k)) if hairline else 0
	sb.border_color = Color(colour(&"edge"), 0.55)
	frame.add_theme_stylebox_override("panel", sb)
	frame.custom_minimum_size.y = px(pitch, k)
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", px(ROW_GAP, k))
	var l: Label = _kit_text().label(text, 18, k, colour(&"text"), GS.sheet_body(), true, 200.0)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(l)
	if readout != null:
		readout.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		r.add_child(readout)
	control.custom_minimum_size.x = control_w
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(control)
	r.set_meta("row_label", text)
	frame.add_child(r)
	frame.set_meta("row", r)
	if control is BaseButton and (control as BaseButton).disabled:
		l.add_theme_color_override("font_color", colour(&"disabled"))
	return frame


# A section head: small capitals in the quiet text colour over a fine engraved tick rule the width of the column.
static func section_head(text: String, k: float) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.name = "SectionHead"
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", px(3, k))
	var l := Label.new()
	l.text = text.to_upper()
	l.add_theme_font_override("font", GS.sheet_medium())
	l.add_theme_font_size_override("font_size", px(UiScale.MIN_TEXT, k))
	l.add_theme_color_override("font_color", colour(&"text_quiet"))
	v.add_child(l)
	v.add_child(tick_divider(k, UTILITY, true))
	return v


# ---------------------------------------------------------------- picks, recesses and floors (issue 3891, the Admiral Desk)
# A command button that is also a pick (a faction tab, an admiral tile): button(), and while picked its resting and hover
# art is the kit's active command button (the ember rim). A press still sinks into the pressed art for the detent.
static func wire_pick(b: Button, picked: bool, k := 1.0, size_px := 18.0) -> Button:
	button(b, k, "cmd", size_px)
	b.set_meta("t3_picked", picked)
	if picked:
		var boxes: Dictionary = b.get_meta("t3_boxes")
		var lit := art_box(_cmd_name("cmd", "active"), k)
		boxes["normal"] = lit
		boxes["hover"] = lit
		b.add_theme_stylebox_override("normal", lit)
		b.add_theme_stylebox_override("hover", lit)
	return b


# A recessed trough for read-outs that are not buttons: chamfered at the kit's angle, its walls lit from the upper left.
static func recess(panel: PanelContainer, k := 1.0) -> PanelContainer:
	panel.add_theme_stylebox_override("panel", art_box("t3_recess", k))
	panel.set_meta("t3_style", &"recess")
	return panel


# ---------------------------------------------------------------- Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A): E3 stat pill
# The Tier 3 elevation E3 stat pill, Ryan-locked under UI-BIBLE-LOCK-1 (picks 1A 2A 3A 4A 5A). A flat tinted readout of a
# fact the player decides on: a figure in a tabular mono face, then a short caption in the kit's UI face. It serves the
# Vault, the reward card, the sector briefing and the fleet pill in one grammar, so a Legendary salvage and an enemy strike
# chance both read the same way.
#
# Rules (never broken):
#   - A pill is a readout, never a button. No bevel, no hover change, no press.
#   - A pill holds one figure and a short label; never another pill, never a frame, never prose.
#   - Fonts route through the unified GS loader: GS.num() for the figure, GS.sheet_body() for the caption.
#   - The whole pill wears the t3_pill 9-patch art tinted by self_modulate so the rim and face both ride the tone.
#   - set_meta("t3_e3_pill", true) marks it for invariant tests (ui_redesign_4269 and others).
#   - Six tones live in MEANING: good, bad, warn, money, shield, neutral. Each reads >= 5.0 : 1 on #141920.
#
# stat_pill (vault, reward card): a horizontal pill with the tabular mono figure, optional caption and optional icon.
# icon_chip (sector briefing economy row, fleet pill): icon, figure and label in one line, every pill the same height.
const PILL_HEIGHT := 32.0
const PILL_ICON_SIZE := 18.0            # small enough to call for the heavy KEEL stroke at k 1
const PILL_FIGURE_SIZE := 20.0          # the figure the eye lands on, tabular mono
const PILL_CAPTION_SIZE := 17.0         # the floor: no caption reads under it (RULEBOOK 9.4)
const PILL_INTERNAL_GAP := 6.0
const PILL_TONES := [&"good", &"bad", &"warn", &"money", &"shield", &"neutral"]


# A tint that holds the pill's rim and face together through self_modulate. The art bakes a dark steel face so a
# multiplicative tint softens it toward the tone without washing out the >=5:1 figure contrast.
static func _pill_modulate(tone: StringName) -> Color:
	# The tone's colour at a reserved saturation, so the rim reads coloured but the face stays deep enough for the figure.
	var c: Color = colour(tone)
	return Color(0.65 + c.r * 0.35, 0.65 + c.g * 0.35, 0.65 + c.b * 0.35, 1.0)


# One optically centred icon at pill_icon_size * k (TextureRect, STRETCH_KEEP_ASPECT_CENTERED), tinted by the tone, from
# keel_icons.glyph with the heavy stroke a small icon needs. Returns null when the icon id has no glyph (so a pill with no
# icon id still renders cleanly without a blank square).
static func _pill_icon(icon_id: String, tone: StringName, k: float) -> TextureRect:
	if icon_id == "":
		return null
	var Keel = load("res://ui/battle/icons/keel_icons.gd")
	if not Keel.has_glyph(icon_id):
		return null
	var ir := TextureRect.new()
	ir.name = "PillIcon"
	ir.texture = Keel.glyph(icon_id, true)   # heavy stroke: the pill's icon is small, so the mark must hold
	ir.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ir.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ir.custom_minimum_size = Vector2(px(PILL_ICON_SIZE, k), px(PILL_ICON_SIZE, k))
	ir.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ir.self_modulate = colour(tone)
	ir.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return ir


# A figure label on the kit's tabular mono (GS.num), in the tone colour, strictly on one line. Font and font_size
# come from the UiF2.VAR_PILL_FIGURE theme type variation (registered in build_theme at the current k), so this
# helper adds zero raw add_theme_font_override or add_theme_font_size_override calls and ui_font_lint stays silent.
static func _pill_figure(value_text: String, tone: StringName) -> Label:
	var l := Label.new()
	l.name = "PillFigure"
	l.text = value_text
	l.theme_type_variation = UiF2.VAR_PILL_FIGURE
	l.add_theme_color_override("font_color", colour(tone))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.clip_text = false
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return l


# The caption or secondary label in the kit's UI face (GS.sheet_body), 17 px floor, text colour.
# Font and font_size come from UiF2.VAR_PILL_CAPTION, so zero raw font overrides reach ui_font_lint.
static func _pill_caption(caption: String) -> Label:
	var l := Label.new()
	l.name = "PillCaption"
	l.text = caption
	l.theme_type_variation = UiF2.VAR_PILL_CAPTION
	l.add_theme_color_override("font_color", colour(&"text"))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.clip_text = false
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return l


# The pill shell: the authored t3_pill 9-patch wearing the tone through self_modulate, tagged with t3_e3_pill meta so
# invariant tests find it. Content is laid out horizontally by the caller.
# tooltip: when non-empty, the shell's tooltip_text is set and mouse_filter flips to MOUSE_FILTER_PASS so Godot's
# hover tooltip can fire while clicks still pass through to a parent ChoiceButton; when empty the shell stays
# MOUSE_FILTER_IGNORE (the Wave 1 default for card-nested pills).
static func _pill_shell(tone: StringName, k: float, tooltip: String = "") -> PanelContainer:
	var tone_name: StringName = tone if PILL_TONES.has(tone) else &"neutral"
	var p := PanelContainer.new()
	p.name = "T3Pill"
	if tooltip == "":
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	else:
		p.mouse_filter = Control.MOUSE_FILTER_PASS
		p.tooltip_text = tooltip
	p.add_theme_stylebox_override("panel", art_box("t3_pill", k))
	p.self_modulate = _pill_modulate(tone_name)
	p.set_meta("t3_e3_pill", true)
	p.set_meta("t3_pill_tone", tone_name)
	p.custom_minimum_size.y = px(PILL_HEIGHT, k)
	return p


# A flat E3 stat pill: optional icon, tabular mono figure, optional caption in the kit's UI face. For reward cards and
# the vault. Every element wears the unified font loader (GS.num for the figure, GS.sheet_body for the caption) so the
# ui_font_lint stays at zero stray overrides; the tone rides through self_modulate on the shell and colour() on the text.
# tooltip: optional hover line. When given, the shell catches mouse hover so Godot's tooltip actually shows; when empty
# the shell stays MOUSE_FILTER_IGNORE so a pill inside a ChoiceButton or Reward Card never swallows the click.
static func stat_pill(value_text: String, caption: String = "", tone: StringName = &"neutral", icon_id: String = "", k := 1.0, tooltip: String = "") -> PanelContainer:
	var tone_name: StringName = tone if PILL_TONES.has(tone) else &"neutral"
	var shell := _pill_shell(tone_name, k, tooltip)
	var row := HBoxContainer.new()
	row.name = "PillRow"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", px(PILL_INTERNAL_GAP, k))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shell.add_child(row)
	var icon := _pill_icon(icon_id, tone_name, k)
	if icon != null:
		row.add_child(icon)
	# Only build PillFigure when there is a figure to show; an empty figure would double the icon-to-caption gap.
	if value_text != "":
		row.add_child(_pill_figure(value_text, tone_name))
	if caption != "":
		row.add_child(_pill_caption(caption))
	return shell


# The compact icon chip used in briefing economy rows and fleet pills: icon, figure, label on one line, every chip the
# same height. Same shell, same font rules, same meta tag. The label stays short, the figure stays tabular mono.
# tooltip: as for stat_pill. Pass it on text-only condition chips (Sector Briefing) where "Picture, line, hover" needs
# a hover line; omit it on reward-card pills nested in a ChoiceButton.
static func icon_chip(icon_id: String, value_text: String, label_text: String = "", tone: StringName = &"neutral", k := 1.0, tooltip: String = "") -> PanelContainer:
	var tone_name: StringName = tone if PILL_TONES.has(tone) else &"neutral"
	var shell := _pill_shell(tone_name, k, tooltip)
	shell.name = "T3IconChip"
	var row := HBoxContainer.new()
	row.name = "ChipRow"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", px(PILL_INTERNAL_GAP, k))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shell.add_child(row)
	var icon := _pill_icon(icon_id, tone_name, k)
	if icon != null:
		row.add_child(icon)
	if value_text != "":
		row.add_child(_pill_figure(value_text, tone_name))
	if label_text != "":
		row.add_child(_pill_caption(label_text))
	return shell


# Refit slots as compact pips: a filled one is fitted, an outlined one is open. The caller prints "1/2" beside them.
static func slot_pips(k: float, used: int, total: int, side := 9.0, gap := 4.0) -> Control:
	var c := Control.new()
	c.name = "SlotPips"
	var s := float(px(side, k))
	var g := float(px(gap, k))
	c.custom_minimum_size = Vector2(s * total + g * maxi(0, total - 1), s)
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.set_meta("slots_used", used)
	c.set_meta("slots_total", total)
	c.draw.connect(func() -> void:
		var lw := float(maxi(1, px(1.4, k)))
		for i in total:
			var r := Rect2(Vector2(i * (s + g), 0), Vector2(s, s))
			if i < used: c.draw_rect(r, colour(&"text_quiet"))
			else: c.draw_rect(r.grow(-lw * 0.5), colour(&"text_quiet"), false, lw))
	return c


# What kind of reward a card offers, as one solid mark: a sealed crate for salvage, rank chevrons for a perk and a socketed
# plate for a refit (issue 4299 A4).
static func reward_mark(kind: String, k: float, col: Color) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(px(26, k), px(26, k))
	c.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.set_meta("reward_mark", kind)
	c.draw.connect(_draw_reward_mark.bind(c, kind, col))
	return c


static func _draw_reward_mark(c: Control, kind: String, col: Color) -> void:
	var o := c.size * 0.5
	var u := minf(c.size.x, c.size.y) / 24.0
	var lw := maxf(1.5, 2.0 * u)
	var at := func(points: Array) -> PackedVector2Array:
		var out := PackedVector2Array()
		for p in points: out.append(o + Vector2(p[0], p[1]) * u)
		return out
	match kind:
		"salvage":
			c.draw_polyline(at.call([[0, -10], [9, -5], [9, 5], [0, 10], [-9, 5], [-9, -5], [0, -10]]), col, lw)
			c.draw_polyline(at.call([[-9, -5], [0, 0], [9, -5]]), col, lw)
			c.draw_line(o, o + Vector2(0, 10) * u, col, lw)
		"perk":
			for y in [-7.0, 0.0, 7.0]:
				c.draw_colored_polygon(at.call([[-9, y + 3.0], [0, y - 4.0], [9, y + 3.0], [9, y + 6.0], [0, y - 1.0], [-9, y + 6.0]]), col)
		_:
			c.draw_polyline(at.call([[-9, -5], [-5, -9], [9, -9], [9, 5], [5, 9], [-9, 9], [-9, -5]]), col, lw)
			c.draw_rect(Rect2(o - Vector2(4, 4) * u, Vector2(8, 8) * u), col)
			for p in [[-9.0, 0.0, -12.0, 0.0], [9.0, 0.0, 12.0, 0.0], [0.0, -9.0, 0.0, -12.0], [0.0, 9.0, 0.0, 12.0]]:
				c.draw_line(o + Vector2(p[0], p[1]) * u, o + Vector2(p[2], p[3]) * u, col, lw)


# A small command button with the kit's step chevron, for a row that scrolls: dir -1 points left, 1 points right.
static func step_button(k: float, dir: int, cb := Callable()) -> Button:
	var b := button(Button.new(), k)
	b.name = "StepBack" if dir < 0 else "StepOn"
	b.custom_minimum_size = Vector2(px(34, k), px(28, k))
	var chev := TextureRect.new()
	chev.name = "Chevron"
	chev.texture = art_texture("t3_chevron", k)
	chev.flip_h = dir < 0
	chev.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	chev.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chev.set_anchors_preset(Control.PRESET_FULL_RECT)
	b.add_child(chev)
	b.draw.connect(func() -> void: chev.modulate = colour(&"disabled") if b.disabled else colour(&"text"))
	_kit_text().wire_sound(b, "quiet")
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


# One unbroken progress trough for a pool too large to count in cells (a 24 point command limit), with an optional
# preview reach in the kit's pale steel. value and preview are 0..1 of the whole.
static func smooth_gauge(k: float, value: float, preview := 0.0, h := 14.0) -> Control:
	var slot := Panel.new()
	slot.name = "SmoothGauge"
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.custom_minimum_size = Vector2(px(60, k), px(h, k))
	slot.add_theme_stylebox_override("panel", art_box("t3_gauge_slot", k))
	slot.set_meta("t3_fill", clampf(value, 0.0, 1.0))
	slot.set_meta("t3_preview", clampf(preview, 0.0, 1.0))
	slot.draw.connect(func() -> void:
		var inset := float(maxi(1, px(2, k)))
		var room := Rect2(Vector2(inset, inset), slot.size - Vector2(inset, inset) * 2.0)
		var reach := clampf(float(slot.get_meta("t3_preview", 0.0)), 0.0, 1.0)
		if reach > 0.0:
			slot.draw_rect(Rect2(room.position, Vector2(room.size.x * reach, room.size.y)), Color(colour(&"text_quiet"), 0.55))
		slot.draw_rect(Rect2(room.position, Vector2(room.size.x * clampf(float(slot.get_meta("t3_fill", 0.0)), 0.0, 1.0), room.size.y)), colour(&"progress")))
	return slot


# A dark floor of engraved board hexes (pointy-top, the board's own), repeating at the design size times k.
static func hex_floor(k := 1.0) -> TextureRect:
	var tr := TextureRect.new()
	tr.name = "T3HexFloor"
	tr.texture = art_texture("t3_hex_floor", k)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_TILE
	tr.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr


# The room a full-page console stands in (issue 4299): a pool of gunmetal light that falls off to the corners, over the
# board's own engraved hexes. It is opaque, so nothing behind the page is ever plain black.
static func console_backdrop(k := 1.0) -> Control:
	var room := Control.new()
	room.name = "T3Backdrop"
	room.mouse_filter = Control.MOUSE_FILTER_IGNORE
	room.set_anchors_preset(Control.PRESET_FULL_RECT)
	var fall := Gradient.new()
	fall.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	fall.colors = PackedColorArray([Color("#232a33"), Color("#171c23"), Color("#0d1015")])
	var light := GradientTexture2D.new()
	light.gradient = fall
	light.width = 512
	light.height = 288
	light.fill = GradientTexture2D.FILL_RADIAL
	light.fill_from = Vector2(0.5, 0.3)
	light.fill_to = Vector2(1.05, 0.95)
	var pool := TextureRect.new()
	pool.texture = light
	pool.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pool.stretch_mode = TextureRect.STRETCH_SCALE
	pool.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pool.set_anchors_preset(Control.PRESET_FULL_RECT)
	room.add_child(pool)
	var tiles := hex_floor(k)
	tiles.modulate = Color(1.0, 1.0, 1.0, 0.4)
	tiles.set_anchors_preset(Control.PRESET_FULL_RECT)
	room.add_child(tiles)
	return room


# A short vertical ladder of calibration ticks for a recess's inner edge (UI geometry, like the divider's ticks).
# side: 1 when the ticks point right (a left edge), -1 when they point left (a right edge).
static func calibration_edge(k: float, height := 60.0, side := 1) -> Control:
	var e := CalibEdge.new()
	e.setup(k, height, side)
	return e


# ---------------------------------------------------------------- Issue 4054: small interface marks
# Drawn here, with the kit's other marks, so every screen shares one shape and stroke (RULEBOOK 6.9a HUD geometry).
# draw_radio         a radio square of side px centred in its control: picked fills in the "picked thing" colour
#                    with a bright rim, unpicked is a quiet rim; one size either way, so a row never shifts.
# draw_cell_rim      an outlined cell (the next level on a progress gauge), inset by half the stroke.
# draw_legend_mark   a timeline legend mark, as the timeline draws it: "tick" (a battle), "ring" (a flagship kill)
#                    or "cross" (a loss, in the danger colour).
static func draw_radio(ci: Control, side: float, on: bool, k: float, rim_on: Color, rim_off: Color) -> void:
	var r := Rect2(((ci.size - Vector2(side, side)) * 0.5).round(), Vector2(side, side))
	var lw := maxf(1.2, 1.4 * k)
	if on:
		ci.draw_rect(r, colour(&"act"), true)
		ci.draw_rect(r, rim_on, false, lw)
	else:
		ci.draw_rect(r, rim_off, false, lw)


static func draw_cell_rim(ci: CanvasItem, r: Rect2, col: Color, k: float) -> void:
	ci.draw_rect(r.grow(-0.5 * wave_stroke(k)), col, false, wave_stroke(k))


static func draw_legend_mark(ci: CanvasItem, centre: Vector2, r: float, kind: String, lw: float, tick_col: Color, ring_col: Color) -> void:
	if kind == "tick":
		ci.draw_line(centre - Vector2(0, r), centre + Vector2(0, r), tick_col, lw)
	elif kind == "ring":
		ci.draw_circle(centre, r, ring_col, false, lw, true)
	else:
		var a := r * 0.72
		ci.draw_line(centre - Vector2(a, a), centre + Vector2(a, a), colour(&"danger"), lw)
		ci.draw_line(centre + Vector2(-a, a), centre + Vector2(a, -a), colour(&"danger"), lw)


# ---------------------------------------------------------------- Wave 2 consequence grammar (issue 3999)
# One visual grammar for "what happens if" on every Wave 2 screen (battle HUD now; shipyard R6, campaign map D2 and
# debrief DB1 next), so a forecast, a risk and an effect read the same everywhere:
#   draw_mark(ci, centre, level, k)             a shape-coded effect: O full, triangle reduced, X mostly stopped. The
#                                               shape carries the meaning and colour only repeats it.
#   draw_warn(ci, centre, k)                    the warning shape: a solid danger triangle with an ink stroke and dot.
#                                               EMBER, HULL_LOW and HUNTER sit within 25 degrees of hue, so a warning never
#                                               leans on colour alone (the three-seat Wave 2 rule).
#   draw_hatch(ci, rect, col, k)                45 degree stripes anchored to the screen, clipped to a rect.
#   draw_pin(ci, x, top, bottom, k)             a forecast endpoint: an ivory tick with an ink halo and two short caps.
#   draw_forecast(ci, bar, now, after, meaning, k, hatch)
#                                               a bar's projected loss from now to after: hatch (an authored texture,
#                                               tiled at its own size, or stripes in the meaning colour) and the pin.
#   draw_brackets(ci, rect, col, k)             four corner brackets on a world object; never a ring (R570).
#   draw_threat_arc(ci, from, to, col, k)       a thin bowed line from a threat to the spot it threatens, with an end
#                                               chevron; returns its middle so a warning shape can sit on it.
# All are UI geometry drawn on any CanvasItem and scaled by k. They hold no texture and keep no static state.
const MARK_FULL := &"full"
const MARK_PART := &"part"
const MARK_STOP := &"stop"
const MARK_SIZE := 17.0          # design px: a mark fills a 17 px glyph box, the text floor
const MARK_WORD := {MARK_FULL: "full effect", MARK_PART: "reduced", MARK_STOP: "mostly stopped"}
const WAVE_STROKE := 2.0         # design px: every Wave 2 line (marks, pins, brackets, arcs), the identity icon weight
const PIN_OVERHANG := 4.0        # design px a forecast pin stands above and below its bar
const PIN_CAP := 3.0             # design px each side of a pin's caps
const HATCH_GAP := 6.0           # design px between hatch stripes, measured along the bar
const BRACKET_ARM := 14.0        # design px along each arm of a corner bracket
const ARC_BOW := 0.16            # a threat arc bows this share of its length off the straight line
const ARC_CHEVRON := 7.0         # design px along each side of a threat arc's end chevron
const ARC_INSET := 18.0          # design px a threat arc stops short of each end (clear of the hulls)


# The colour that repeats a mark's shape: the words colour for full, the quiet colour for reduced, danger for stopped.
static func mark_colour(level: StringName) -> Color:
	match level:
		MARK_FULL:
			return colour(&"text")
		MARK_PART:
			return colour(&"text_quiet")
	return colour(&"danger")


static func wave_stroke(k: float) -> float:
	return maxf(1.5, WAVE_STROKE * k)


static func _halo(k: float) -> float:
	return wave_stroke(k) + maxf(2.0, 2.0 * k)


# O, triangle or X in a size x size box (design px) centred on centre. col overrides mark_colour(level).
static func draw_mark(ci: CanvasItem, centre: Vector2, level: StringName, k: float, col = null, size := MARK_SIZE) -> void:
	var c: Color = mark_colour(level) if col == null else col
	var w := wave_stroke(k)
	var r := maxf(3.0, size * k * 0.5 - w * 0.5)
	match level:
		MARK_FULL:
			var o := PackedVector2Array()
			for i in 33:
				var a := TAU * float(i) / 32.0
				o.append(centre + Vector2(cos(a), sin(a)) * (r - w * 0.25))
			ci.draw_polyline(o, c, w, true)
		MARK_PART:
			var tri := PackedVector2Array([centre + Vector2(0.0, -r * 0.86), centre + Vector2(r * 0.96, r * 0.8),
				centre + Vector2(-r * 0.96, r * 0.8), centre + Vector2(0.0, -r * 0.86)])
			ci.draw_polyline(tri, c, w, true)
		_:
			var d := r * 0.74
			ci.draw_line(centre + Vector2(-d, -d), centre + Vector2(d, d), c, w, true)
			ci.draw_line(centre + Vector2(-d, d), centre + Vector2(d, -d), c, w, true)


# The warning shape: a solid triangle in the danger colour with an ink stroke and dot, outlined in ink so it holds on a
# light face too.
static func draw_warn(ci: CanvasItem, centre: Vector2, k: float, col = null, size := MARK_SIZE) -> void:
	var c: Color = colour(&"danger") if col == null else col
	var h := size * k * 0.5
	var tri := PackedVector2Array([centre + Vector2(0.0, -h * 0.92), centre + Vector2(h, h * 0.8), centre + Vector2(-h, h * 0.8)])
	ci.draw_colored_polygon(tri, c)
	var edge := tri.duplicate()
	edge.append(tri[0])
	ci.draw_polyline(edge, GS.INK, maxf(1.0, k), true)
	var bw := maxf(1.5, 2.0 * k)
	ci.draw_line(centre + Vector2(0.0, -h * 0.36), centre + Vector2(0.0, h * 0.26), GS.INK, bw)
	ci.draw_rect(Rect2(centre + Vector2(-bw * 0.5, h * 0.42), Vector2(bw, bw)), GS.INK)


# Stripes rising to the right (the breach hatch's direction), anchored to the screen so a moving edge never slides them.
static func draw_hatch(ci: CanvasItem, r: Rect2, col: Color, k: float, gap := HATCH_GAP, width := WAVE_STROKE) -> void:
	if r.size.x < 1.0 or r.size.y < 1.0:
		return
	var step := maxf(3.0, gap * k)
	var w := maxf(1.0, width * k)
	var c := ceilf((r.position.x + r.position.y) / step) * step
	var last := r.end.x + r.end.y
	while c <= last:
		var x0 := maxf(r.position.x, c - r.end.y)
		var x1 := minf(r.end.x, c - r.position.y)
		if x1 > x0:
			ci.draw_line(Vector2(x0, c - x0), Vector2(x1, c - x1), col, w, true)
		c += step


# A texture laid at its own size over r in tiles anchored at origin, cut at r's edges (no repeat flag needed).
static func draw_tiled(ci: CanvasItem, tex: Texture2D, r: Rect2, origin: Vector2) -> void:
	if tex == null or r.size.x < 1.0 or r.size.y < 1.0:
		return
	var ts := tex.get_size()
	if ts.x < 1.0 or ts.y < 1.0:
		return
	var y := origin.y + floorf((r.position.y - origin.y) / ts.y) * ts.y
	while y < r.end.y:
		var x := origin.x + floorf((r.position.x - origin.x) / ts.x) * ts.x
		while x < r.end.x:
			var cell := Rect2(Vector2(x, y), ts).intersection(r)
			if cell.has_area():
				ci.draw_texture_rect_region(tex, cell, Rect2(cell.position - Vector2(x, y), cell.size))
			x += ts.x
		y += ts.y


# A meter's fill with the shield bar art's bevel (a lit top lip, a shaded bottom lip), so a hull bar is never flat.
static func draw_fill(ci: CanvasItem, r: Rect2, col: Color, k: float) -> void:
	if r.size.x < 1.0 or r.size.y < 1.0:
		return
	var lip := maxf(1.0, roundf(r.size.y * 0.16))
	ci.draw_rect(r, col)
	ci.draw_rect(Rect2(r.position, Vector2(r.size.x, lip)), col.lightened(0.3))
	ci.draw_rect(Rect2(r.position.x, r.end.y - lip, r.size.x, lip), col.darkened(0.45))
	if k > 0.0:
		ci.draw_rect(Rect2(r.end.x - maxf(1.0, k), r.position.y, maxf(1.0, k), r.size.y), col.darkened(0.25))


# A forecast endpoint at x: an ivory tick standing PIN_OVERHANG past both edges of its bar, with short caps.
static func draw_pin(ci: CanvasItem, x: float, top: float, bottom: float, k: float, col = null) -> void:
	var c: Color = colour(&"text") if col == null else col
	var w := wave_stroke(k)
	var cap := PIN_CAP * k
	for pass_i in 2:
		var lc: Color = GS.INK if pass_i == 0 else c
		var lw := _halo(k) if pass_i == 0 else w
		ci.draw_line(Vector2(x, top), Vector2(x, bottom), lc, lw)
		ci.draw_line(Vector2(x - cap, top), Vector2(x + cap, top), lc, lw)
		ci.draw_line(Vector2(x - cap, bottom), Vector2(x + cap, bottom), lc, lw)


# The projected loss on a bar: from after_frac to now_frac (shares of full), hatched, edged in the meaning colour, and
# the pin at after_frac. hatch: an authored texture tiled at its own size (the hull's breach hatch), or null for stripes
# in the meaning colour over the groove (the shield's Glacier hatch). Returns the pin's x.
static func draw_forecast(ci: CanvasItem, bar: Rect2, now_frac: float, after_frac: float, meaning: StringName, k: float,
		hatch: Texture2D = null) -> float:
	var a := clampf(after_frac, 0.0, 1.0)
	var n := clampf(now_frac, a, 1.0)
	var x0 := roundf(bar.position.x + bar.size.x * a)
	var x1 := roundf(bar.position.x + bar.size.x * n)
	var loss := Rect2(x0, bar.position.y, x1 - x0, bar.size.y)
	if loss.size.x >= 1.0:
		if hatch != null:
			draw_tiled(ci, hatch, loss, bar.position)
		else:
			ci.draw_rect(loss, colour(&"groove"))
			draw_hatch(ci, loss, colour(meaning), k)
		ci.draw_rect(loss, colour(meaning), false, maxf(1.0, k))
	var o := PIN_OVERHANG * k
	draw_pin(ci, x0, bar.position.y - o, bar.end.y + o, k)
	return x0


# Four corner brackets just inside r: two arms of BRACKET_ARM each (less on a small box), an ink halo under each.
static func draw_brackets(ci: CanvasItem, r: Rect2, col: Color, k: float, arm := BRACKET_ARM) -> void:
	if not r.has_area():
		return
	var a := minf(arm * k, minf(r.size.x, r.size.y) * 0.4)
	var corners := [[r.position, 1.0, 1.0], [Vector2(r.end.x, r.position.y), -1.0, 1.0], [r.end, -1.0, -1.0],
		[Vector2(r.position.x, r.end.y), 1.0, -1.0]]
	for pass_i in 2:
		var lc: Color = GS.INK if pass_i == 0 else col
		var lw := _halo(k) if pass_i == 0 else wave_stroke(k)
		for cn in corners:
			var p: Vector2 = cn[0]
			ci.draw_polyline(PackedVector2Array([p + Vector2(float(cn[1]) * a, 0.0), p, p + Vector2(0.0, float(cn[2]) * a)]), lc, lw)


# The points of a threat arc from a to b: a quadratic curve bowed ARC_BOW of its length toward the top of the screen,
# cut ARC_INSET short of each end. Empty when the ends are too close to draw.
static func threat_arc_points(a: Vector2, b: Vector2, k: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var d := b - a
	var length := d.length()
	var inset := ARC_INSET * k
	if length < inset * 2.0 + 8.0 * k:
		return out
	var n := Vector2(d.y, -d.x) / length
	if n.y > 0.0:
		n = -n
	var ctrl := (a + b) * 0.5 + n * length * ARC_BOW
	for i in 25:
		var t := float(i) / 24.0
		var p := a.lerp(ctrl, t).lerp(ctrl.lerp(b, t), t)
		if p.distance_to(a) >= inset and p.distance_to(b) >= inset:
			out.append(p)
	return out


static func draw_threat_arc(ci: CanvasItem, a: Vector2, b: Vector2, col: Color, k: float) -> Vector2:
	var pts := threat_arc_points(a, b, k)
	if pts.size() < 2:
		return Vector2.INF
	ci.draw_polyline(pts, Color(GS.INK, 0.72), _halo(k), true)
	ci.draw_polyline(pts, col, wave_stroke(k), true)
	var tip := pts[pts.size() - 1]
	var along := (tip - pts[pts.size() - 2]).normalized()
	var side := Vector2(-along.y, along.x)
	var ch := ARC_CHEVRON * k
	ci.draw_polyline(PackedVector2Array([tip - along * ch + side * ch * 0.62, tip, tip - along * ch - side * ch * 0.62]),
		col, wave_stroke(k), true)
	return pts[pts.size() >> 1]


# ---------------------------------------------------------------- Wave 2B additions (issue 4000)
# draw_hatch_poly(ci, poly, col, k)   draw_hatch's stripes clipped to any polygon (an arc sector, a lane cut-off, a lost
#                                     region), on the same screen anchor, so a rect hatch and a polygon hatch meet as one
#                                     pattern.
# draw_delta(ci, centre, up, better, k) the gain/loss shape on a changed figure: a triangle whose apex points the way the
#                                     number moves, solid ember with an ink edge when the change is better, a hollow
#                                     steel outline when worse (shape and colour together, never colour alone). Shared
#                                     by any screen that shows a before and after (Shipyard, Debrief, map rewards).
# Additive: nothing above changes.
static func draw_hatch_poly(ci: CanvasItem, poly: PackedVector2Array, col: Color, k: float, gap := HATCH_GAP,
		width := WAVE_STROKE) -> void:
	if poly.size() < 3:
		return
	var box := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		box = box.expand(p)
	if box.size.x < 1.0 or box.size.y < 1.0:
		return
	var step := maxf(3.0, gap * k)
	var w := maxf(1.0, width * k)
	var c := ceilf((box.position.x + box.position.y) / step) * step
	var last := box.end.x + box.end.y
	while c <= last:
		# the stripe x + y = c across the box, cut to the inside of the polygon
		var x0 := box.position.x - 1.0
		var x1 := box.end.x + 1.0
		var stripe := PackedVector2Array([Vector2(x0, c - x0), Vector2(x1, c - x1)])
		for seg: PackedVector2Array in Geometry2D.intersect_polyline_with_polygon(stripe, poly):
			if seg.size() >= 2:
				ci.draw_polyline(seg, col, w, true)
		c += step


static func draw_delta(ci: CanvasItem, centre: Vector2, up: bool, better: bool, k: float, size := MARK_SIZE) -> void:
	var h := size * k * 0.42
	var s := -1.0 if up else 1.0
	var tri := PackedVector2Array([centre + Vector2(0.0, s * h), centre + Vector2(h, -s * h * 0.78),
		centre + Vector2(-h, -s * h * 0.78)])
	var edge := tri.duplicate()
	edge.append(tri[0])
	if better:
		ci.draw_colored_polygon(tri, colour(&"act"))
		ci.draw_polyline(edge, GS.INK, maxf(1.0, k), true)
	else:
		ci.draw_polyline(edge, colour(&"edge_lit"), wave_stroke(k), true)


# ---------------------------------------------------------------- Wave 2C additions (issue 4012)
# draw_diamond(ci, centre, r, col, k, filled)   the Hunter's mark in its two states, one shape for the campaign map, its
#                                               route rail and the Map key: filled, he meets you there (certain now);
#                                               hollow (the Wave 2 stroke over an ink halo), where a look-ahead projects
#                                               the meeting. The fill or the outline carries the state, never colour.
# draw_chevron(ci, centre, k, col)              a small right-pointing chevron between a figure now and the same figure
#                                               after a choice (now > after), in the Wave 2 stroke.
# Additive: nothing above changes.
# outline (hollow only, issue 4054 B5): an extra fully dark rim that much wider than the stroke, under the halo, so a
# projected mark reads over lanes and glow.
static func draw_diamond(ci: CanvasItem, centre: Vector2, r: float, col: Color, k: float, filled := true, outline := 0.0) -> void:
	var pts := PackedVector2Array([centre + Vector2(0.0, -r), centre + Vector2(r, 0.0), centre + Vector2(0.0, r), centre + Vector2(-r, 0.0)])
	if filled:
		ci.draw_colored_polygon(pts, col)
		return
	pts.append(pts[0])
	if outline > 0.0:
		ci.draw_polyline(pts, GS.INK, wave_stroke(k) + outline, true)
	ci.draw_polyline(pts, Color(GS.INK, 0.85), _halo(k), true)
	ci.draw_polyline(pts, col, wave_stroke(k), true)


# Issue 4054 B1 (from arm C): a short right arrow (shaft and head) between a before and an after figure, so "26 > 34"
# never reads as "greater than".
static func draw_chevron(ci: CanvasItem, centre: Vector2, k: float, col = null) -> void:
	var c: Color = colour(&"text_quiet") if col == null else col
	var h := MARK_SIZE * k * 0.28
	var w := wave_stroke(k)
	ci.draw_line(centre + Vector2(-h * 1.15, 0.0), centre + Vector2(h * 0.85, 0.0), c, w, true)
	ci.draw_polyline(PackedVector2Array([centre + Vector2(h * 0.15, -h * 0.85), centre + Vector2(h * 0.95, 0.0), centre + Vector2(h * 0.15, h * 0.85)]),
		c, w, true)


# ---------------------------------------------------------------- Wave 2D additions (issue 4015)
# glyph(k, kind)          one 17 px glyph box (the text floor) that draws a Wave 2 mark beside words, so the debrief, the
#                         wreck ledger and any later screen put the same shapes in a row without each keeping its own
#                         drawing class. kind: &"warn" (draw_warn), &"full" (the O mark), &"chevron" (draw_chevron),
#                         &"up_better", &"up_worse", &"down_better", &"down_worse" (draw_delta) or &"" (empty, keeps
#                         its room so a row never jumps when its mark changes). Change it with set_glyph.
# Additive: nothing above changes. The glyph holds no texture and keeps no static state.
const GLYPH_KINDS := [&"", &"warn", &"full", &"chevron", &"up_better", &"up_worse", &"down_better", &"down_worse"]


static func glyph(k: float, kind: StringName = &"") -> Control:
	var c := Control.new()
	c.name = "Glyph"
	var side := float(px(MARK_SIZE, k))
	c.custom_minimum_size = Vector2(side, side)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.set_meta("glyph", kind)
	c.draw.connect(_draw_glyph.bind(c, k))
	return c


static func set_glyph(c: Control, kind: StringName) -> void:
	if c == null or StringName(c.get_meta("glyph", &"")) == kind:
		return
	c.set_meta("glyph", kind)
	c.queue_redraw()


static func _draw_glyph(c: Control, k: float) -> void:
	var ctr := c.size * 0.5
	match StringName(c.get_meta("glyph", &"")):
		&"warn":
			draw_warn(c, ctr, k)
		&"full":
			draw_mark(c, ctr, MARK_FULL, k)
		&"chevron":
			draw_chevron(c, ctr, k)
		&"up_better":
			draw_delta(c, ctr, true, true, k)
		&"up_worse":
			draw_delta(c, ctr, true, false, k)
		&"down_better":
			draw_delta(c, ctr, false, true, k)
		&"down_worse":
			draw_delta(c, ctr, false, false, k)


# ---------------------------------------------------------------- Wave 2E additions (issue 4019)
# The Admiral Desk's one-beat faction diagram (godot/ui/campaign/desk_diagram.gd) draws tactical vector linework through
# these, in the same Wave 2 stroke and ink halo as the marks, pins and threat arcs above, so the desk never keeps its own
# line art:
#   draw_vector(ci, a, b, col, k, bow, reach, dashed, head)   a move or fire line from a to b: straight, or bowed by bow
#                                               (a signed share of its length, positive toward the left of a to b), drawn
#                                               up to reach (0..1) of its length with the arc's end chevron at its tip;
#                                               dashed for a formation line or a path already flown. Returns the tip.
#   draw_hull_pip(ci, centre, facing, size, col, k, hollow)   one ship as a warship plan facing its heading:
#                                               solid in its colour with an ink edge, or hollow (the ghost of where it
#                                               was, a wreck's shadow) in the Wave 2 stroke over an ink halo.
#   draw_shield_arc(ci, centre, r, mid, span, col, k)   a shield face in front of a ship: an arc of span radians centred
#                                               on the heading mid, over an ink halo (shield colour only, RULEBOOK 9.5).
# Additive: nothing above changes. They hold no texture and keep no static state.
const VECTOR_DASH := 5.0         # design px of each dash on a dashed vector (the gap is the same)


static func draw_vector(ci: CanvasItem, a: Vector2, b: Vector2, col: Color, k: float, bow := 0.0, reach := 1.0,
		dashed := false, head := true) -> Vector2:
	var d := b - a
	var length := d.length()
	if length < 1.0 or reach <= 0.0:
		return a
	var n := Vector2(d.y, -d.x) / length
	var ctrl := (a + b) * 0.5 + n * length * bow
	var steps := 18 if absf(bow) > 0.001 else 1
	var last := clampf(reach, 0.0, 1.0)
	var pts := PackedVector2Array()
	for i in steps + 1:
		var t := last * float(i) / float(steps)
		pts.append(a.lerp(ctrl, t).lerp(ctrl.lerp(b, t), t))
	var w := wave_stroke(k)
	if dashed:
		var dash := maxf(2.0, VECTOR_DASH * k)
		for pass_i in 2:
			var lc: Color = Color(GS.INK, 0.72) if pass_i == 0 else col
			var lw := _halo(k) if pass_i == 0 else w
			var on := true
			var left := dash
			for i in pts.size() - 1:
				var p := pts[i]
				var q := pts[i + 1]
				while p.distance_to(q) > 0.01:
					var step := minf(left, p.distance_to(q))
					var r := p.move_toward(q, step)
					if on:
						ci.draw_line(p, r, lc, lw, true)
					left -= step
					if left <= 0.01:
						on = not on
						left = dash
					p = r
	else:
		ci.draw_polyline(pts, Color(GS.INK, 0.72), _halo(k), true)
		ci.draw_polyline(pts, col, w, true)
	var tip := pts[pts.size() - 1]
	if head and pts.size() >= 2:
		var along := (tip - pts[pts.size() - 2]).normalized()
		var side := Vector2(-along.y, along.x)
		var ch := ARC_CHEVRON * k
		ci.draw_polyline(PackedVector2Array([tip - along * ch + side * ch * 0.62, tip, tip - along * ch - side * ch * 0.62]),
			col, w, true)
	return tip


static func draw_hull_pip(ci: CanvasItem, centre: Vector2, facing: Vector2, size: float, col: Color, k: float,
		hollow := false) -> void:
	var f := facing.normalized() if facing.length() > 0.001 else Vector2.RIGHT
	var s := Vector2(-f.y, f.x)
	var h := size * k * 0.5
	# Issue 4030 R2 (Ryan: "improve the icons used for the battle rule"): a warship's plan, not an arrowhead: a pointed
	# bow, square shoulders, straight flanks and a stern with an engine notch, about 2 to 1, so a hull never reads as
	# one more arrow beside the move and fire lines.
	var poly := PackedVector2Array([centre + f * h, centre + f * h * 0.28 + s * h * 0.42, centre - f * h * 0.5 + s * h * 0.42,
		centre - f * h * 0.72 + s * h * 0.28, centre - f * h * 0.56, centre - f * h * 0.72 - s * h * 0.28,
		centre - f * h * 0.5 - s * h * 0.42, centre + f * h * 0.28 - s * h * 0.42])
	var edge := poly.duplicate()
	edge.append(poly[0])
	if hollow:
		ci.draw_polyline(edge, Color(GS.INK, 0.85), _halo(k), true)
		ci.draw_polyline(edge, col, wave_stroke(k), true)
		return
	ci.draw_colored_polygon(poly, col)
	ci.draw_polyline(edge, GS.INK, maxf(1.0, k), true)


static func draw_shield_arc(ci: CanvasItem, centre: Vector2, r: float, mid: float, span: float, col: Color, k: float) -> void:
	var pts := PackedVector2Array()
	for i in 17:
		var a := mid - span * 0.5 + span * float(i) / 16.0
		pts.append(centre + Vector2(cos(a), sin(a)) * r)
	ci.draw_polyline(pts, Color(GS.INK, 0.72), _halo(k), true)
	ci.draw_polyline(pts, col, wave_stroke(k), true)


static func draw_impact_spark(ci: CanvasItem, centre: Vector2, arm: float, col: Color, k: float) -> void:
	var w := wave_stroke(k)
	for pass_i in 2:
		var lc := Color(GS.INK, 0.8) if pass_i == 0 else col
		var lw := w + (maxf(2.0, 2.0 * k) if pass_i == 0 else 0.0)
		for d in [Vector2(1, 1), Vector2(1, -1), Vector2(1, 0), Vector2(0, 1)]:
			var dd: Vector2 = d.normalized() * arm * (1.0 if absf(d.x * d.y) > 0.0 else 0.6)
			ci.draw_line(centre - dd, centre + dd, lc, lw, true)


static func draw_wreck_crack(ci: CanvasItem, centre: Vector2, u: float, col: Color, k: float) -> void:
	var pts := PackedVector2Array([
		centre + Vector2(-u * 0.6, -u * 1.6),
		centre + Vector2(u * 0.4, -u * 0.4),
		centre + Vector2(-u * 0.3, u * 0.5),
		centre + Vector2(u * 0.6, u * 1.6),
	])
	ci.draw_polyline(pts, Color(GS.INK, 0.85), _halo(k), true)
	ci.draw_polyline(pts, col, wave_stroke(k), true)
