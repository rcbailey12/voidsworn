extends RefCounted
## Issue 4135 (issue 3978 Phase 2B-A, with 4122 and 4103): how each faction's hull comes apart, as plain data.
##
## fx_death.gd grew one Sunward switch (_sunward_tear) that bundles timing, gas, flash booking, blast sites and motion.
## This table holds only what is independent of those: which baked picture goes off on an opened seam, how the seams
## ripple, what a torn edge looks like as it cools, and which parts of the small open-bay cut a faction takes. Nothing
## here moves a piece or changes when a hull splits; the lead core blast still waits for DeathTimeline.core_delay (the
## death sound reads the same number).
##
## REVISION goes into the death cut's disk key (fx_death.gd disk_inputs) and this file is in fx_death_cut_cache.gd CODE, so
## a changed profile never serves a hull cut under the old one. Bump it when a cut field changes meaning.

const REVISION := 2   # 2: issue 4382, torn lance cuts and the Sunward open-bay hulls on the full cut

# layers/core.gd's card modes (FLAME, GLASS, GUTTER), as numbers so this table stays free of preloads.
const FLAME := 0.0
const GLASS := 1.0
const GUTTER := 2.0

# Ryan's pick 3A: the seams after the lead one go off as a quick ripple, about a tenth of a second apart. Glasswright
# seams go off with their panes instead (fx_death.gd releases one every PANE_S).
const RIPPLE_S := 0.10
const PANE_S := 0.22

# Phase 2A: a torn edge holds full heat, drops fast to an ember, then cools over a long tail. Effect-clock seconds from
# that section's own release.
const HOLD_S := 1.5
const DROP_S := 2.0
const EMBER := 0.55
const COOL_POW := 1.6      # the slag shader's falloff over that curve
const CHIP_TAIL_S := 8.0   # the thrown chips and bite fragments
const TAIL_S := {"small": 8.0, "destroyer": 8.0, "cruiser": 12.0, "capital": 14.0}

# Issue 4441 (Ryan's Playtest 9 pick, wrecks: keep): a wreck that does not block its hex stays until the battle ends, never
# see-through. It darkens from CLEAR_FADE_S, is cold and at its darkest by CLEAR_LIFE_S, then sinks below the ships and rests.
# No late blast, ember or twitch may start after CLEAR_LAST_S. This replaces pick 2A, which dissolved it by CLEAR_LIFE_S.
# Issue 4382 (Playtest 8 notes 018 and 038): 2.5 s took a small ship's halves away before they had drifted anywhere, so
# they now hold long enough to read as wreckage.
const CLEAR_LIFE_S := 4.8
const CLEAR_FADE_S := 3.2
const CLEAR_LAST_S := 3.55
const CLEAR_SHADE := 0.7                      # share of its paint's colour value it keeps (about half the light)
const CLEAR_SINK_S := 3.5                     # seconds the sink takes, eased at both ends: a small wreck rests within 10 s of the kill
const CLEAR_SINK_L := 0.28                    # how far down, as a share of the ship's length ...
const CLEAR_SINK := Vector2(2.0, 4.0)         # ... inside these world units: under a live hull, over the hanging rock chips

# A straight authored seam: its plan path wanders less than this share of the length (issue 4122), so the tear has to
# break out of the collar it sits in. A seam that already wanders more is followed as authored.
const STRAIGHT_SEAM_L := 0.025
const SMALL_SKIN_FLOOR_L := 0.011   # the least lip thickness of a small open-bay hull, as a share of its length

# asset, mode: the baked card an opened seam plays (fx_death_vfx.gd ASSETS, layers/core.gd modes).
# stagger: "ripple", "panes" (Glasswrights) or "faces" (Chorus: each torn face ruptures, no chain blasts).
# ember: the torn edge's last colour in linear light, before the shader's own falloff. Metal goes dull red. null keeps the
#   faction's own dim light (heat_cool from faction_looks.json), so cold light stays cold and violet stays violet.
# ember_level: how far the fast drop falls. Meridian's is lower: a short white-blue flash of heat, then mostly ember.
# forged: big torn rims peel as plate with the skin's real thickness. A small open-bay metal rim always does.
# peels: the faction's small hulls may carry lengthwise deck seams beside their crosswise ones and still open their bays.
const TABLE := {
	"sunward": {"asset": "death_sunward_core", "mode": FLAME, "stagger": "ripple",
		"ember": Color(0.80, 0.11, 0.018), "ember_level": EMBER, "forged": true, "peels": true, "organic": false},
	"hullbreakers": {"asset": "death_hullbreaker_core", "mode": FLAME, "stagger": "ripple",
		"ember": Color(0.62, 0.065, 0.012), "ember_level": 0.50, "forged": false, "peels": false, "organic": false},
	"meridian": {"asset": "death_meridian_arc_blast", "mode": GUTTER, "stagger": "ripple",
		"ember": Color(0.85, 0.09, 0.022), "ember_level": 0.36, "forged": true, "peels": false, "organic": false},
	"glasswrights": {"asset": "death_glasswright_shatter", "mode": GLASS, "stagger": "panes",
		"ember": null, "ember_level": EMBER, "forged": false, "peels": false, "organic": false},
	"eclipse": {"asset": "death_eclipse_void", "mode": GUTTER, "stagger": "ripple",
		"ember": null, "ember_level": EMBER, "forged": false, "peels": false, "organic": false},
	"chorus": {"asset": "death_chorus_rupture", "mode": FLAME, "stagger": "faces",
		"ember": null, "ember_level": EMBER, "forged": false, "peels": false, "organic": true},
}

# A hull with no faction of its own (stations, fixtures) breaks like plain metal in the stock colours.
const FALLBACK := {"asset": "death_sunward_core", "mode": FLAME, "stagger": "ripple",
	"ember": null, "ember_level": EMBER, "forged": false, "peels": false, "organic": false}


static func of(faction: String) -> Dictionary:
	return TABLE.get(faction, FALLBACK)


## Seconds a main torn face takes to go dark, by the hull's death tier.
static func tail(tier: String) -> float:
	return float(TAIL_S.get(tier, TAIL_S["capital"]))


## A torn edge's heat, 1 to 0, `age` effect seconds after its section let go. `life` is when it is fully dark: the long
## tail above, or what is left of CLEAR_LIFE_S on a wreck that does not block its hex. The hold and the drop keep their real
## seconds whenever they fit and shorten together when they do not, so the curve always ends at 0 inside its life.
static func seam_heat(age: float, profile: Dictionary, life: float) -> float:
	if age < 0.0 or life <= 0.0 or age >= life:
		return 0.0
	var hold := minf(HOLD_S, life * 0.6)
	if age <= hold:
		return 1.0
	var drop := minf(DROP_S, life * 0.8)
	var ember := float(profile.get("ember_level", EMBER))
	if age < drop:
		return lerpf(1.0, ember, smoothstep(hold, drop, age))
	return ember * (1.0 - (age - drop) / (life - drop))


## When the `index`th seam after the lead goes off (1 is the first), from the lead blast's own time.
static func ripple_at(lead_at: float, index: int) -> float:
	return lead_at + RIPPLE_S * float(index)
