# Design: big hits and ship deaths

Issue 405, effects track; the design behind issues 365 and 366. Written by the Board (Fable 5.2), Nov 11 2026, at Ryan's ask
("Deaths and hits design"). It says what the player sees, beat by beat. Sizes and times come from Muse's staging table
(contrib/muse/design/hit_staging_2026_11/synthesis.md); how to build and prove an effect is docs/playbooks/effects.md.

Ryan, Nov 10, on the explosion routes: "Far right in both for sure. We need to upgrade the effects a bit but it's the right
approach." This page is the upgrade. Every fire and flash below is route B with the hot core.

## Rulings of Nov 11 that change this page (read first)

- **Wrecks are blown apart, never sliced (R186).** Ryan: "the wreckage comes out looking too clean at the end. It's like
  straight lines and even halves. It doesn't feel like an explosion or major hit happened. It feels like they're just getting
  sliced in half after everything". Every big death: uneven pieces, no straight line across the hull, a missing bite where the
  core went off, ragged scorched rims, fragments between the pieces. A lance kill may stay cleaner along the beam's line.
  Built: issue 484 (contrib/opus/reviews/death_wreck_report.md).
- **The 0.70 s cap is for flame only (R193 (3), "Flame only").** Flame still flashes and snuffs out ("fire is wrong for space"
  stands); sparks, debris, gas and cooling embers get their own longer lives, so hits throw things and leave marks. The cap
  had been applied to all of them, so nothing was thrown and nothing lingered.
- **The kill moment holds and slows (R193 (2), "Hold and slow").** The kill camera stays through the core flash and a short,
  skippable slow-motion beat plays on cruiser, capital and flagship kills. This replaces the Board's old line "the camera is
  never taken for a capital death" (R123). Built: issue 521 (PR 525).
- **The flash counter counts by area (R193 (1), "Count by area").** Still at most three big flashes a second, but "big"
  follows the W3C guideline's combined area inside a 10 degree window, worked from a stated screen size and distance
  (default a 32 inch screen at 24 inches). Reduce flashing is untouched. Built: issue 504 (PR 512,
  contrib/opus/reviews/flash_counter_report.md). The counter protects comfort for everyone; tune inside it.
- **Torpedo on a hull: 140 px, not 154 (R208 (2), "Yes, 140").** A lone 154 px flash was over the counter's limit and pushed
  deaths' core flashes soft.
- **Hits must read at the battle camera (R208 (1), "Merge, then push harder").** The first hits build (issue 461, PR 524) was
  real but subtle at camera 170; a second pass (issue 538) makes thrown debris, sparks and smoke bigger and longer-lived.
- **Light on neighbouring hulls stays faint for now (R208 (3), "Keep it faint for now")**, at the peak the counter need not
  count, until a counter measures lit hull area.
- **Breaks show insides, never a hollow shell (R209, R215).** Ryan: "so we don't run into the issues of before with just empty
  looking husks or anything similar." Hits, wounds, breaks and deaths use the hull's built insides where they exist (decks,
  frames, machinery, lit or burning spaces). docs/playbooks/ships.md, "The insides".

- **Deaths and big hits are built in layers (R485, Nov 30 2026).** One agent per layer (flash, core, debris, smoke,
  sparks, scorch), then a combined pass, each layer keeping the faction rules on this page; layer-split becomes the
  default effect path once a PC frame-time check with every layer on passes. docs/playbooks/effects.md section 1.

- **Every opened seam goes off, torn edges stay hot, every wreck stays (Ryan's picks, Dec 2026, issues 4135 and 4441).** The
  section "Seams, heat and what stays" below holds the three rules: a blast on each seam that opens, a 1.5 s hold of full
  heat and then a long ember tail, and a wreck that stays until the battle ends, on the battle plane if it blocks its hex
  and dark below the ships if it does not.

The rest of this page is the Nov 11 morning design; where it disagrees with the lines above, the lines above win.

## What was wrong before the Nov 11 builds (from the sheets)

- A hit is a pale cloud with no fire in it. A death is a faint puff near the stern.
- Nothing announces a death. The ship sits unchanged, then the puff arrives: no lights dying, no tear, no build-up.
- Nothing lights anything else. A torpedo going off beside a cruiser does not touch the cruiser.
- Wrecks go straight to dark. Nothing glows and cools.
- Every faction dies the same way.

## Six rules

1. **Light, then matter, then dark.** A white flash first, fire seen through gas second, cooling coals last. In that order,
   every time, so the eye learns it.
2. **Flash and snuff out: flame only.** No flame lives longer than 0.70 s; no hot core holds full heat longer than 0.25 s
   (owner ruling: fire is wrong for space). The dark gap after a flash is what makes the next one read. Never rolling fire.
   The cap is for flame alone (Ryan, R193, "Flame only"): sparks, debris, gas, dust and cooling embers live their own,
   longer lives, and scorch stays (see "The hits, upgraded"). Ryan's reason (R187): the old guidance made battles "more
   restricted and less realistic and cinematic than it should be".
3. **A bigger ship dies longer, not just larger.** A frigate breaks in just under a second and a destroyer soon after. A
   cruiser takes about three and a half. A capital takes about four and a half. A big wreck's torn edges then glow on as
   embers for 12 to 14 s.
4. **It starts on the ship.** Every jet, tear, flash and blast sits on a hard point, a breach anchor or the surface the shot
   hit. Nothing floats beside the hull.
5. **Read it at the battle camera.** Each beat must be told apart at camera 170 without zooming. Detail for camera 26 is a
   bonus.
6. **Each faction breaks its own way** (docs/playbooks/factions.md, "How it breaks"). The beats and sizes are shared; the
   matter is the faction's.
7. **One thread: reuse, scale, never re-invent** (R546, Ryan Dec 3 2026). Death and damage effects are built from what
   already exists. Debris and scrap take the ship's own exterior material on the outside and the shared interior path
   (issue 2866) on torn faces and insides, never a separate debris pigment or material. Death fire, flash and smoke reuse
   the weapon-hit and damage-foundation layers, scaled by force, never a new fire look. A new effect, model or material
   is made only when nothing in weapon effects, the damage foundation, the interiors or the exteriors covers it, and the
   job says why in its brief.
   The ship is one model (Ryan Dec 3 2026 23:05 UTC): its exterior, its interior and its anchor points. Weapon effects,
   damage, debris and deaths all read from that model, never patchwork meshes or separate code points laid on top. Each
   faction looks its own way because its model does; within a faction every stage matches (23:00 UTC). Two checks prove
   it: the anchor overlay sheets (contrib/opus/pc/2861/anchor_overlay.bat) for the model's anchors, with 0 markers off
   the hull, and the live-effect placement sweep (godot/fx/test/placement_sweep_check.gd, issue 2863) for where each
   effect actually plays after the ship has moved.

Recipe ships carry authored interiors and weak joints in the GLB (`RECIPE.md`, stage 7, issue 557). The fracture prefers
those joints with the current ragged tear, bite and chips; wounds and pieces expose the authored rooms. Issue 600 (RULEBOOK
5.17): the tear follows each seam's authored plan path from the export, torn by waves, never a straight slice; every
machine rides whole with its piece (its box comes from the export); and the plating and the insides under it tear at the
same ragged line (triangles across the tear are split along it, the narrow strip it runs through is blown away), so no
deck or bulkhead is left whole across a break or sticks out of the wreck. `fx/test/death_seam_check.gd` kills A16 and
counts both: zero (any ship's GLB can be given after `--`; A17 is zero too, issue 532). Its unpainted A16 fixture carries a
record of the sheet files it was exported from, and the check fails when they change until the fixture is regenerated
(`tools/recipe/sheet_fixture_hash.py` lists the steps; opus_check_608 note 3). A ship without
that record keeps the #167 fallback. Main wreck bodies retain their split altitude (linear Y lock, zero Y release
velocity), while tumbling freely, so physics cannot push the readable wreck under the board. This does not constrain all
small fragments; `death_plane_check.gd` protects the existing behavior.

**Wreck breaks (issue 2022, Ryan Nov 24).** The four metal factions share a bent lip, a thin seam in their own death
colour and a cold cap sooted from their own hull pigment. The seam holds full heat for 1.5 effect seconds from release and
then cools over a long ember tail (issue 4135, "Seams, heat and what stays"), independent of the outer scorch. A tear exposes the ship's kit interiors and fills unmodeled space with a hull-fitted
bulkhead, decks and frame ribs. Glasswrights keep their shatter dust and stored-light edges with frosted pearl glass
instead of metal kit fill. Chorus keeps torn crimson-umber flesh and a cold membrane backing. Compare the six labeled
`godot/bench/look_moments_wreck_2022.json` rows at the opening, exposed interior and cold wreck. Use camera 170 first.
Once checks and review pass, run `tools/pc/jobs/look_bench_2022.bat` for the matched bench. Its six strict rows fail on
missing frames. The faction FX check guards against a hot cap face, and `faction_death_style_check.gd` checks the cold
pigments and the seam's whole cooling curve on the actual wreck pieces.

### Flagship death staging (R466, issue 2337)

- **Tell.** A capital tips away from the killing contact when known, or the last hit when the kill has no contact. With
  no usable side it picks a seeded direction. Roll and pitch vary up to 10 and 5 degrees respectively. The FX seed,
  ship ID, cause, attacker and weapon seed the lean and the split gas, so playback time does not change their rolls
  (issue 2375). The hull still sags, and each chain blast can send a brief, damped lurch at 19 to 24 rad/s.
  There is no steady buzz. Reduce Motion takes out the capital's added movement. Cook-off blasts follow the drawn hull.
  The wreck starts in that same pose and still settles where it broke.
- **Cut faces.** Exposed metal keeps its faction pigment. The hot seam peaks at 0.55 times effect gain and follows
  the hold, drop and ember tail of issue 4135. Wider, more widely spaced deck and bulkhead bands target four to six deck
  levels at camera 170. The shader exposes peak heat and cooling power so future face masks can tune them separately.
  Pearl glass, torn flesh and each faction's existing death and acid beats keep their own treatment.
- **Reactor.** Capital core cards are 42 percent of their old size at intensity 1.8. A cruiser flagship keeps its cruiser
  card size and gets flash priority. Capital cores keep the faction light and hot flash, without the circular front or
  the baked soot around it. Soft core cards, chain blasts and secondaries fade their opacity instead of laying a dark
  card across the ship.
- **Flash counter.** Routine flashes that would count yield once two rolling-second slots are spent. The third is for a
  capital or flagship core, a shield break or a heavy torpedo (`htorp` or `startorp`). Ordinary Hullbreaker rockets
  stay routine. A permitted hero flash keeps its event light even if a nearby routine flash just yielded. Small
  flashes still use the area test. If hero events fill all three slots, later events use their soft version. Reduce
  flashing books none.
- **Camera and board.** The kill camera waits for the actual break and core, keeps the skippable slow beat, then holds
  on the wreck by the ship (`kill_tail` in `battle.gd`, issue 4765, BURN7-LOCK-1 Q1): 3.2 s on any flagship, 2.5 s on
  another capital, 0.60 s on a cruiser, 0.80 s on a Chorus frigate or destroyer (it bursts at 0.35 s, before the camera
  has arrived) and 0.35 s on every other small hull. The flagship test comes first, so a flagship of cruiser size gets its
  3.2 s. One key or click ends the hold and does nothing else. The waits around a kill are short, before the pace setting:
  a shot's cut stays 520 ms on a target that lives and 900 ms on a killing shot whose wreck is not cut yet, a ram that
  kills either ship hands over after 80 ms (500 ms when both live), and a nova's hits follow 60 ms after its shell bursts.
  A dying footprint or selection ring fades over 0.4 seconds. All ship rings fade as the drawn camera radius moves from 75
  to 55. Neighbouring marks yield through the split until the death effect finishes and the core is no longer pending.
- **Look bench.** Moment rows can set `tgt_flagship`, `reduce_flashing` and `reduce_motion` independently. Omitted
  fields keep the existing defaults or the row's `fx` settings. The bench report records the settings the scene used.

## A death in three beats

Times are seconds from the killing blow. Sizes are at 1080 at the battle camera.

No death draws a grey front ring or core shock ring, at any size, in any faction (R518, Ryan Dec 2 2026). Layered gas
vents along the torn faces, not around the hull. If no torn face can vent, keep one short local puff where the faction
has smoke. Acid kills stay dry.

R529 (Ryan, Dec 2 2026, issue 2698) allows a brief flame at the blast or first vent after an explosive kill. A heavy
torpedo flashes more than a light gun. Vent heat fades within 0.20 s and never repeats. Reduced Flashing removes the
vent flash. Glasswright vapour stays clean and prismatic after the flash. With layered effects on, Chorus ruptures
have no flash, mist or soot (R506). The switch-off path keeps the old look.

### Cruiser (and any flagship of cruiser size)

| Beat | When | What the player sees |
|---|---|---|
| 1. The tell | 0.0 | The killing hit plays its own row (a torpedo on the hull: 140 px flash, issue 461). |
| | 0.0 to 0.3 | The ship dies inside: engines flare once, about a third brighter for two frames, then go black; running lights go out bow to stern. This must be plain at camera 170. |
| | 0.3 to 1.38 | A glowing tear opens along the break line, growing from the side that was hit, white-hot at its tip and ember behind. Three chain blasts walk along it at about 0.5, 0.8 and 1.1 s, each at least 75 px, each a flash with a hot core that is gone in a quarter second. Narrow jets of fire, then gas, vent from the breach anchors. |
| 2. The break | 1.38 | The hull is blown apart along the tear into uneven pieces with ragged scorched rims and a bite missing where the core went (R186), each starting a slow tumble. |
| | 1.66 | The core flash: 302 px for 0.20 s, at the lip of the torn face, and it lights every hull within about two hexes. No grey death front ring at any size or faction (R518, issue 2669). |
| | From about 1.66 | Layered gas vents from the torn faces and follows them as they move. Each wisp lasts up to 1.85 s. Chips and plates give the breakup weight without straight-line sparks. |
| 3. The wreck | 2.1 to 4.9 | Five secondaries on each half, each at least 75 px, staggered, each lighting its own half. |
| | after release | The thin torn seam holds full heat for 1.5 s, drops to an ember by 2 s and goes dark at 12 s. Sooted decks stay visible, and the outer scorch and gas fade separately. The halves stay on the board as wreckage. |

### Capital, carrier, barge (and the biggest flagships)

The cruiser's death, longer and heavier:
- The tell runs to about 2.0 s. Lights die deck by deck. Five chain blasts walk the break line as the hull lists, dips
  and lurches. The camera does not shake with the hull.
- The core flash stages for 0.22 s, with a card at 42 percent of the original 423 px target. It lights hulls within
  about three hexes. Layered wisps of different sizes and flow phases follow their own sections into and along the
  break. A staged joint waits for its own release, and a glued joint vents only if it snaps. Each wisp returns to the
  shared pool when it fades or its wreck is cleared. A faction's smoke share sets the density, and Low quality uses
  smaller cards. Eclipse gas stays violet. There is no ship-wide smoke ring.
- It breaks into three pieces along its authored lines: two halves and one more (a spire line, a module, a shade band: the
  faction's sheet says which).
- Ten secondaries. Torn edges and coals cool for about 14 s. The pieces part and settle where they broke.
- No scene dim for a capital in general: the dim straight after the core flash is Eclipse's own (R367, see "How each
  faction dies"); the general option was removed (R389, issue 1509). Off under reduce flashing.

Installed (issue 1077, on by default since Ryan's yes on pass 6, Nov 20 2026; `rendering/effects/death_story="off"` or
`VS_DEATH_STORY=off` turns it off for comparisons) adds strain to every cruiser and capital death before the split above, in the shared death code
(fx_death.gd `_strain_begin`), on the fracture plan's break lines (the authored seams on a new build): the plating along
each line bulges and ripples, hairline cracks light along a ragged line that steps across the plates (never a straight
cut, Ryan on pass 4B), and the hull groans between the chain blasts (a small plate and a jolt). Smoke is light, with one
small puff per blast and no broad gas veil at the core (Ryan on pass 4B: "way too much smoke"; pass 5: no haze at the
split). The narrow wisps stay tied to open faces. Big strained wrecks skip the separate cooldown puff. A strained death breaks on
one crack: a capital splits in two like a cruiser,
and on an authored hull only the crosswise joint nearest the core breaks, with no lengthwise joints (fx_death.gd
`fracture_plan`, Ryan on pass 5; a lengthwise joint's plane would cut its now longer parent where no joint was built, S8 and S9). After the split the pieces part by about a fifth of the length and settle, fragments slow,
and a warm light sits in each gap; the torn insides are sooted (fx.gd `wreck_interior`), since the grouped wreck keeps them
in view. Chorus ruptures and burnt-out hulks are unchanged. Ryan chose this as the direction for big-hull deaths and
approved the pass 6 clip (Nov 20 2026, "Yep perfect"). Check: fx/test/death_story_check.gd (quality low and high).

Many deaths at once (issue 1237, Neon's destruction audit F7): thrown plates fly two seconds as before, then slow and come
to rest by five and a half, where they stay until the plate ring reuses them; wreck sections keep drifting and turning,
but on the effect clock after four seconds instead of in Jolt. Death pictures are reused from a pool, the power-down
budget is one per frame for every dying ship, and only the two strongest event lights light the fog; the one or two biggest blasts on screen also cast shadows inside the frame gate (R555, issue 3063). Done when three
capitals at once keep p99 inside the 12.5 ms gate on the PC; check: fx/test/multi_death_check.gd (headless counts).

### Frigate, escort, destroyer

Fast, because they die often and must not clutter the board:
- 0.0: lights cut at once. One hot jet from the hit point.
- Until the break: the hull turns, slowly at first and heavier on a destroyer, trailing a curling ribbon of fire, then gas.
  Small chain pops walk from the hit toward the middle: one on a frigate at 0.42, two on a destroyer at 0.46 and 0.80
  (issue 4382; the old break at 0.72 came before the hit had read).
- 0.92 on a frigate, 1.12 on a destroyer: the pop. Frigate: 216 px flash for 0.18 s; destroyer sits between frigate and
  cruiser at about 255 px (the same 1.4 step taken half way). No grey death front ring (R518, issue 2669). Pieces vent
  narrow torn-face wisps like capitals. If no vent can be placed, the fallback keeps a short body (180 px frigate, 218
  px destroyer) and Chorus rupture, Glasswright dust and acid no-vapour stay unchanged.
- Two to four chunks part and drift. They darken from 3.2 s after the split, are cold at 4.8 s, then sink below the
  ships and stay there, so the open hex looks open (issue 4441, "Seams, heat and what stays"). With the strained
  death on (the default), the chunks part as calmly as a big hull's: slow, turning gently, at rest about half a length
  apart (Ryan, Nov 21 2026, in game: they "spin off super far"). Check: fx/test/small_wreck_calm_check.gd.
- A small hull with a real inside breaks open like a big one (issue 4122, first built for Meridian's H7_23 and H8_23 in
  4103). The hull decides, not the faction: a built skin thickness and a crosswise seam give it a jagged tear, a blast
  bite with thrown fragments, a lip at least 0.011 of its length and thick torn rims (flat shards on glass). Cruisers
  and up, flagships, wings, the Chorus, labelled hulls and hulls with lengthwise seams keep their own break, except a
  Sunward escort, whose lengthwise deck peels open with the rest. The Sunward battleship V17_37 and carrier V18_51 have
  a built skin too, so they take the full big-hull cut on their crosswise seams, not the labelled split (issue 4382). A
  seam whose path already wanders more than 0.025 of the length is followed as authored; a straighter one is torn out of
  its collar. A lance kill tears the hull in two the same way, with the bite and the thrown fragments and a smaller kink
  (issue 4382). Code: fx_death.gd `_small_open_bay`, `_straight_seam`. Check: fx/test/meridian_death_4103_check.gd.

### Small craft (wings)

A single-frame spark and a puff, under 40 px, no wreck. Twenty of them dying must never hide a cruiser.

### Seams, heat and what stays (issue 4135; Ryan's picks 3A and 4A, and wrecks: keep, issue 4441)

`godot/fx/breakup_profile.gd` is the one table for this: per faction, the baked picture an opened seam plays, how the seams
ripple, the torn edge's last colour and which small-hull parts it takes. It moves no piece and changes no split time. Its
`REVISION` is part of the death cut's disk key; bump it when a field that shapes the cut changes.

**Every opened seam goes off (pick 3A).** The lead blast stays the death's one counted flash, on its old cue. Each other
seam that opens gets one soft blast of the faction's own baked core on its torn lip, riding the piece, about 0.1 s after the
one before. It books no flash slot and no area. A Glasswright seam goes off as its pane lets go, about 0.22 s apart. A joint
that holds through the split goes off when it snaps. The Chorus has no chain: each torn face gets its own wet rupture and
ichor vent (one of each on Low). An acid kill has none of this (R398).

| Faction | Seam blast | Torn edge (pick 4A) |
|---|---|---|
| Sunward Crusade | gold core | molten gold, then dull red |
| Ashfall Hullbreakers | dirty orange core | sooty orange, then dark red |
| Meridian Directorate | blue-white arc blast | a short white-blue flash of heat, then mostly dull red ember |
| The Glasswrights | pane shatter | cold stored light that fades, never molten |
| Eclipse | violet void | violet fissure glow that fades, never red |
| The Chorus | wet rupture and ichor | none: torn flesh, no heat |

**Torn edges stay hot (Phase 2A).** `BREAKUP.seam_heat(age, profile, life)` holds full heat 1.5 s from that section's own
release, drops smoothly to an ember by 2.0 s, then falls to dark at the end of its tail: 8 s for frigates, destroyers and
thrown chips, 12 s for a cruiser, 14 s for a capital. This replaces the old 3 s cooling. Metal chips now leave at full heat.
A face is written to its material only when its heat has moved by 1/64, so the long tail costs no more writes than the short
one did.

**What stays and what goes (Ryan's Playtest 9 pick, wrecks: keep, issue 4441; it replaced pick 2A).** Every wreck stays
until the battle ends, solid and at real size, except in the two cases under "What still goes". The rules decide where it
rests, through the anchor the battle lays before the death (`fx.anchor_wreck`):
- **On the battle plane:** a cruiser or bigger that blocks its hex. It never shrinks, fades or leaves. Its rest spots are
  drawn in so no piece ends more than about 15 percent of the hex radius outside its hex, though the gap between its pieces
  wins where the two disagree (BREAKUP_MIN_PART). Once its faces are dark it goes cold and costs nothing.
- **Below the ships:** frigates, destroyers, an Eclipse hull that will rise, and any death on a hex that cannot hold a wreck.
  It drifts, darkens from 3.2 s to 70 percent of its paint value at 4.8 s, and its ember tail is dark by then. No late blast,
  snap, ember or twitch starts after 3.55 s. From 4.8 s its pieces sink over 3.5 s by 0.28 of the hull's length (held between
  2 and 4 world units), then rest and cost nothing. The dark is a tint on the wreck's own paint, so live sister ships keep theirs.
- **What still goes:** a wreck whose Eclipse hull reassembles, cleared as the hull returns, and past 24 wrecks the oldest one
  that does not block its hex. Its loose plates go with it.
- Every death has its own number (`death_gen`). A wreck retires by its own record, never by ship id, so an old one ending
  cannot touch a hull that rose or died again under the same id.
- **"Rises next round".** Where an Eclipse hull will reassemble, its hex shows two thin violet rings and those words, pulsing
  slowly (steady with Reduce motion or Reduce flashing). It goes the moment the hull is back, if the rules call the rise off,
  and when the battle ends.

A check or a bench that kills a cruiser with no battle round it must call `fx.anchor_wreck`, or set
`fx.dstate["wreck_fate_force"] = "hulk"`, to look at its late wreck. Checks: death_vfx_3562_wiring_check.gd (one blast for
every opened seam), faction_death_style_check.gd (the heat curve and the colours), wreck_contact_check.gd (what stays, what
goes, the numbers and the marker).

### What killed it changes the tell and the break (the game already names the cause)

| Cause | The tell | The break |
|---|---|---|
| Lance (cut) | The tear is the cut: a straight white line along the beam's path. | Torn along the beam, never sliced: a small kink, real torn teeth, a full bite and thrown fragments. A small hull parts in two, a big one in two or three (issue 4382). The cut faces glow longest. |
| Torpedo or ram (big) | Chain blasts walk away from the impact. | Shrapnel leaves in a cone away from the impact. |
| Gauss (flay) | Many small punctures, each a thin gas jet. | More, smaller pieces; no single big half. |
| Acid or spines (melt) | No tear and no strain crack: the plating glows a sick yellow-green only where the acid hit (each hit a ragged patch that spreads until the hull parts), never the whole hull. The patch is etched into the plating, never a soft glow: a hard eaten edge, a thin bright rim where it is still eating, a dim pitted floor, and nothing past the edge (Fable and Astra, Nov 23: the soft-edged patch read as the banned cloud). Any metal faction dies this way when acid kills it; its own faction break is not drawn. | Few pieces; the faction's own cook-off flashes as it breaks off (core flash, faction pop, secondaries, Sunward magazine pops, Navy arcs across the break, Glasswright light spill, in the faction's colours, never green and never sooty; Ryan Nov 22: "like the engines and weapons are cooking off"), but never the soft green bloom (it read as a cloud); the torn faces and wound plating stay acid green, never orange; no fire, no smoke, no vapour (R398). |
| Burn-out (dark) | Lights and engines die; one vent of gas. | No break: a whole cold hulk drifts. No fire at all. |
| The dead star (tidal) | The hull stretches toward the well. | Pieces stream toward the star in a curve. |

### The death picker table (issue 2412; plan section 11.3, 11.4, 11.7)

`godot/fx/data/death_table.json` is the one table the section 11 death picker reads: killing weapon id (the death event's
`weapon`, PR 2370) by hull size by victim faction, giving the break line, joint face, parting, small-hull archetype, extras
and colours. It is data only: nothing in the game reads it yet (the game-side reader is a later job), and it never changes a
combat result, salvage or save (RULEBOOK 7.4). The rules' cause stays the outer key; the weapon only shapes the look inside it.
Its validator `contrib/opus/tools/death_table_check.js` (fixtures in `death_table_tests.js`, a standing checks row) fails on a
rules weapon or faction with no row, a cause the rules do not have, a weapon whose cause disagrees with rules.gd killCauseOf,
more than three main pieces, any combat field, and any weapon, size and faction mix that lands on a Never list (tags such as
fire on Glasswrights, smoke on a melt, shrapnel on the Chorus; colours such as blue on Sunward or anything not violet on
Eclipse). `resolve()` in the validator is the reference picker the game reader must match. Change the table, then run the
check. Board picks where section 11 left a choice open:
- Hull classes map to sizes: carrier and battleship are capital; battle-barge, bio-titan, ark, tomb-ark, dreadnought and
  super-dreadnought are flagship; squadrons are a wing pop only.
- Small-hull archetype by cause: blast and flay pop, dark roll, cut torch, big snap, melt and tidal none (their own looks).
- The big-death core uses the faction's shared `damage_glow`. The Chorus does not draw that core. Its table maps the slot to
  `interior.roles.ichor`, rim to tissue, and spark and light to chitin. Those keys pick colours, not emitters.
  The table swaps shrapnel, glints, hot glow and melted flaps for chitin shards, flesh strands, seared tissue and torn veins.
  Glasswrights swap hot glow for a cold edge and shrapnel
  for pane shards; the Directorate swaps hot glow and melted flaps for its cold edge.
- `sparks` is written `glints` (R473: no straight-line sparks).
- Melt's acid green is a weapon mark (R398) and is exempt from the faction hue rule, Eclipse included; the cook-off colours
  stay the victim's own.
- `ram` and `board` rows mirror the battle view's view causes (big and dark); an empty weapon id uses the cause row alone.
- Escape pods only on the Sunward, Directorate and Hullbreakers (11.7), never on melt or tidal deaths.
- Room-gated looks (review of PR 2416): the reactor burst needs a reactor or core room in the piece that opens; cook-offs,
  spine chain blasts, still-dying pieces and escape pods need a room of their kind (from the exported room boxes). With no
  room data the picker lists them as candidates and adds nothing; cook-offs come one per distinct source room, and no cause
  row adds a cook-off by itself. Rooms come from the exporter's records (tools/recipe/destruct_v2.py) through
  `roomsFromExport`: id is the room name, kind is its canonical role (a reactor is `core`), opening means its owner segment
  is in the piece the chosen split opens. Each source room blasts once, on the first beat that fits: the reactor burst (a
  core in the opening piece), then the pre-break spine chain (a magazine or core in the opening piece), then the later
  cook-off (every other magazine or core). A beat with no room of its own does not fire. A weapon's drop list (ion: no hot glow, no melted flaps) applies to the final look, so
  edge cooling never brings the glow back on an ion kill.

### A wreck that blocks its hex (issue 1236; Ryan, Nov 22)

A dead cruiser or capital leaves a rules wreck that blocks its hex. That wreck never shrinks and never vanishes (smaller
wrecks and rising Eclipse hulls rest dark below the ships since issue 4441, "Seams, heat and what stays"): Ryan saw
the old fit (the whole wreck scaled down 1.5 s after the break) and called it bad, then saw the next try (the biggest
piece drawn to the centre over the other half, which then crumbled away) and called it "cheesy and broken". On Nov 23 he
saw the halves stay where they broke and asked for more: up close the broken section melded into the hull piece, every
ship broke at the same spot, and "we want variety". Since Nov 23:

- Where it cracks: a strained big metal hull is cut on two joints, leaving no piece under 0.15 of the length. Its
  authored joints come first; where they cannot (none, or too near an end: WRECK5c on Nov 24 showed most real hulls in
  two) a plain joint turned a little is added, never through a machine and never beside an authored joint (the one a
  lance cuts takes the beam's own line, "What killed it"). On a hull longer than its hex, the pieces part less
  and turn less, all by the same share (no less than 0.6), and if a middle would still rest beyond 1.75 rest radii (the
  dying hull's drift counted, and a late snap from where its parent will rest) the whole wreck's rest spots move in
  together, so no gap between pieces closes; a wreck too long to fit at all ends centred on its hex. The first crack is the joint nearest where the
  hull was last hit, measured on the struck side where a joint kinks round a machine (with no hit on record, a per-ship
  pick), never always the joint nearest the core. A lance tears
  the joint nearest the beam first, then the hull breaks up in two or three like any other (issue 4382). The cut is made
  ahead of the death (refreshed at most every few seconds as the hull is hit),
  so when the killing hit lands nearer the other cut joint, that joint cracks first. The earlier joint carries the
  cut's bite (its flash and thrown debris), so it gives way too: such a death breaks late or in three, never in two
  (forcing three every time made three the most common breakup in a real fight).
- How it breaks up, one of three per death, picked from the ship, the cause and where it was hit (a replay breaks the
  same way): **two** (the piece across the second joint stays on, a clean break in two), **three** (both joints part
  at the death), **late** (one crack, then the pair snaps about a second later with a spit of sparks in the faction's
  colour and no smoke). Only the joints that part at the death tear and take chain blasts. A ram and the dead star's
  pull always break in three; a burn-out never flies apart. A cruiser is about one in three of
  each; a capital breaks in three or late more often.
- Where the pieces rest: each piece eases out to a planned spot, the end pieces out along the hull's line and to one
  side, a middle piece sideways, each turned to its own angle so some lie diagonal, all at real size. The wreck fills its
  hex and pokes a little into the neighbours on a cruiser or dreadnought (at most about 15 percent of the hex radius where
  its pieces allow, issue 4135); the rules wreck still blocks only its own hex. The gaps
  open before the turns, so no piece passes through another.
- Small fragments and loose plates still settle inside the hex or where they were born, whichever is farther out.
- Code: fx_death.gd `_pick_breakup`, `_breakup_layout`, `_rest_reach`, `_pull_in`, `_glue`, `_snap`, `_steer` (in `_leash`). Checks:
  breakup_check.gd, wreck_hex_check.gd and wreck_contact_check.gd ("brake"). A "cooks off before it breaks" variant is
  not built (its own job).

## How each faction dies

The flash core stays white or near white for everyone, so a death always reads as a death. The faction colours the rim, the
body and the wreck.

Every faction's break shows an inside as detailed as its outside (R544): layered structure at different depths (decks,
frames, conduits and machinery on metal hulls; glass layers on the Glasswrights; muscle, membranes, sacs, vessels and ribs
on the Chorus), colour that varies with depth and material, uneven wet or metal sheen, and occlusion so the depths read.
Never one flat interior colour.
One interior path serves every faction, the death break and the mid-battle heavy-hit cutout alike: the Chorus job (issue
2827) built it, and issue 2866 owns it for every other faction, tied to the interior kit roles, each faction's hull
surfaces and the hit contacts (Ryan, Dec 3 17:27 and 17:29 UTC). Hit and death jobs leave interior shaders to it.

- **Sunward Crusade.** Splits lengthwise between its gun decks. Magazines go off as an even row down the broadside, a
  drumbeat a quarter second apart. The spire line snaps off as one piece and tumbles away still glowing ember. Inside: iron
  decks lit orange.
- **Hegemony Navy.** Breaks at the module joints, the rims torn and scorched (R186). Blue-white arcs jump the gap for a third of a second instead of
  fire. Lights die on every module at the same instant. Few secondaries, evenly timed. Its drones go dark and drift.
- **Ashfall Hullbreakers.** Patch plates tear loose during the tell, four to six of them spinning off. The halves part, the
  chains between them hold for about half a second, then snap with a second jolt. Secondaries are uneven and too many. Red
  and orange; loot and frames spill out.
- **The Glasswrights.** It shatters. White fracture lines race across the optics, then the stored light spills: a white core
  with a rainbow fringe, the only coloured flash in the game. Whole panes and rings shear off and tumble, their edges catching
  the light. No fire and no smoke. No free-floating glitter points or star sprites (Ryan Dec 3 2026: "random white dots
  floating", R546); light comes only from real shards. The light inside the shards fades slowly.
- **Eclipse.** It peels. Shade plates lift away band by band, a beat apart, during the tell. The trapped core gutters
  violet-white inside a white-gold rim (the approved Eclipse palette, faction_looks.json; an older line here said green-white;
  the Doom gun's core was the last green and is deep violet since Nov 21, issue 1503), the scene around it dims for an instant, then one small hard flash and it is
  out. No fire. The plates drift.
  (In sector 3 the Nemesis's plates drift back together: the comeback.)
- **The Chorus, CH-DEATH-C (R506, narrowed by R542: never white or cream bone, never bright green-yellow or lime ichor).** A leak quickens at the wound, then the torn faces part. Maroon and oxblood sit in
  the depths, changing to dark brown-red and umber at the ragged edges. Folded muscle and vessels sit behind
  thinner brown-red membranes, dark chitin ribs and sacs with pockets of murky olive ichor. The ruptured
  interior darkens away from the tear, and wet catches break up across the different surfaces. Strands
  stretch across the opening and snap. Dark umber chitin and gristle stay with both lips, with a slight wet sheen like
  the hull's scutes. Thin chitin plates and broken scutes carry the struck hull's paint. The loose tissue runs from
  maroon to brown-red, with a few dark gristle strands. Two or three dark, murky olive-amber bursts leave the tear at different angles and times.
  The thick clumps stretch, pinch off and slow into smaller, partly transparent drops before fading in about a second.
  The wreck keeps its existing twitch. The ichor flipbook
  carries a shaded body and soft edges, with curved normals for wet scene-light highlights and zero emission.
  No flash, smoke, sparks, fireball, soot or round glow. The tell lasts 0.35 s for frigates and destroyers, 1.38 s for
  cruisers, and 2.0 s for capitals and the Bio-Titan. The large-ship kill cue still lands 0.10 s after the actual break.
  Wings keep their short pop and boarding still leaves a cold hulk.

  On a living Chorus hull, a graze lifts a fibre and a solid hit leaves a small wet lip. A heavy hit opens a ragged
  pocket a few scutes across at the struck face. The lip follows the local skin and curls above darker maroon
  tissue, shaded with the same folds, vessels and depth as the split interior. The olive-amber spill fades, but
  the wet lip stays on the living hull. Heavy bioplasma also approaches a Chorus hull in murky olive-amber.
  The pocket scales with hit weight. It leaves no broad weapon mark underneath. On eligible sections it also opens a checked hull
  cutout at the strike. No pale bone or free red streaks. Shells, flak
  and energy, beams, gauss, torpedoes, crits and standalone hits use the same victim palette. A shield block makes no wound.
  An acid weapon keeps its mark without picking the hull's material. Scorch places the lip, core plays the tear at the death split, and debris
  handles fibres, chitin chips and ichor. Exposed ribs at the wound and in the wreck take the same dark chitin colour.
  Low quality throws fewer pieces. Enable core, debris and scorch together for this recipe.
  Off stays the player default.

  The current sheets in `godot/fx/atlases/death/chorus/` are labelled placeholders in the manifest. They prove the
  4 by 4 binding contract, not the final look. The Board runs `tools/blender/vfx/chorus/bake_chorus.bat` on the RTX 5080,
  then reviews the real-hull look with the baked sheets.

Faction deaths (R367, Ryan, Nov 20 2026, "Full faction deaths"; issue 1399): every metal faction gets its own colours and break
as written above, replacing the shared orange fire; Glasswrights and Eclipse first, then Sunward Crusade, Hegemony and the
Hullbreakers. A faction's death lives in faction_looks.json ("death": style, fire, fire_mid, prism, smoke, spark, light,
rim; keyed by the faction stem such as `deathless`, R590, which faction_look.gd maps from the game id), the same file its
ships, engines, shields and damage read, and applies to every hull of that faction, old and new,
player and enemy, on top of the shared timing and the one-crack strained death above. A faction without a "death" entry
keeps the shared orange fire. The Chorus rupture is the separate material recipe above. Built (issue 1399, round 1):
- Glasswrights (shatter): the death's fire pictures keep their baked shape and take white light with a rainbow edge; no
  smoke is drawn; the fracture plan gives more, smaller fragments (bite 7 or 9, four chips per break); the shards catch
  the light (the old glittering dust is retired by R546); torn faces, plate rims and scorch glow its stored light.
- Eclipse (peel): the fire takes its violet-white (the white-gold stays on its engines). Shade plates lift off the hull band by band from
  the stern during the tell (two, four or six bands by class); the scene dims for an instant at its core flash; torn faces
  glow violet; smoke is kept at a sixth.
- Every styled faction, small hulls (frigates and destroyers): the pop gets its own short flash in the faction's light
  colour with a white star (fx_death.gd _fac_pop; it books the flash budget itself and turns into a
  soft lift with reduce flashing or a full budget). Ryan's look 2 pick for round 1, "more punch and more violet".
  The smoke a styled death keeps loses the baked fire's warm cast (grey soot, not rose).
Built (issue 1399, round 2), at the same punch level:
- Sunward Crusade (drumbeat): ember-gold fire, smoke kept at a tenth (the split puff cut, Ryan round 2 clips); during the tell its magazines go off as an even
  row of ember pops down the broadside facing the camera, nose to stern, at most a quarter second apart (three, five or
  seven by class); ember rims.
- Hegemony Navy (arc): blue-white fire, smoke kept at a quarter; as the pieces part, blue-white lightning (the shared
  lightning ribbon) jumps the gap for a third of a second, each bolt from a point on one piece's torn face to a point on the other's (four,
  ten or fourteen by class); steel-blue rims.
  Issue 3139 run 1 (Neon 3116 sec 3.2, the Meridian pilot; godot/fx/layers/meridian.gd) replaces its fire: no core card
  and never the round GUTTER glow ball. The exact cut seams light ice blue with a white-cyan tip (the Sunward seam tell);
  each chain blast and wreck pop is a small capacitor pop (a tight cyan-white bar along the hull, two hairline arcs
  across the seam, crisp sparks, no gas clump); the split is a tight bar inside the parting gap, its half length at most
  0.45 of the beam, with a shorter fork across it and a cold blue-white light held 0.6 s on both torn faces; the gap
  arcs fork; slate coolant mist (the shared vent gas) leaves the gap from +0.5 s; three late capacitor ticks snap between
  the drifting halves to about +1.8 s. A Directorate station's fall (no ship) still uses the shared core.
- Ashfall Hullbreakers (patch): dirty red fire, smoke kept at about half (soot is theirs); during the tell patch plates tear
  loose from scattered spots and spin off (two, four or six by class); red rims.
Built (issue 1586, fx/fx_death_beats.gd; beats from the shared pools, no new nodes or materials): Sunward ember ticks on
the hot seams for about 5 s after the split; every Navy light on through the tell, then all dark on one frame just before
the pieces part; Hullbreaker pieces tug on two glowing cables for 0.45 s, the cables snap in sparks, scrap scatters and two
late cook-offs go off; Glasswright white fracture lines race over the hull in the tell and soft prismatic shafts leave the
split; Eclipse's core snaps inward (the scene dim stays Eclipse only); Chorus wrecks twitch two or three times.
Not built yet: whole Glasswright rings shearing off, the Nemesis's plates drifting back together (with #1463), the Sunward
spire snapping off as one piece and Navy drones going dark (both need authored parts), and a 4 to 6 piece gauss shred (it
would undo Ryan's one-crack strained death; the flay instead throws extra shreds). Check: godot/fx/test/faction_death_style_check.gd.

What killed it, and small hulls (issue 1586, Check: godot/fx/test/death_variety_1586_check.gd): a gauss or doom kill
(flay) punches gas jets out along the shot line with spall at the entry and exit and throws extra shreds; a ram kill throws
metal crush sparks and spins its pieces hard off centre (the battle picks "ram" from the ram event, so the rules keep "big",
R312); a boarding scuttle leaves a dark hulk venting through its airlocks ("board", picked the same way from "dark"); the
Hollow Sun's pull flares the sunward edge white-gold and draws spall toward the star; a burnout's corridor lights stutter
out over about 2 s, an emergency beacon blinks and the hulk drifts with a slow pitch and roll. A Chorus hull keeps its
rupture and adds only the ram or tidal cue; a scuttled Chorus hull is a dead hulk like any other. The battle hands "ram" and
"board" to a death only when the killer is one of the two ships of that ram or boarding; an action by another ship that
the kill itself sets off (Rolling Fire, a Brood Tithe wing) keeps the mark, a new turn or a later action by either ship
ends it. Frigates and destroyers that break (not a burnout or scuttle hulk, not Chorus, not an acid melt) die one of four
ways, seeded by ship and death count: a runaway drive torch (about 25%), a magazine snap (30%), a rolling
burnout with a flank vent (25%) or a compact faction pop (20%). A lost strike craft leaves a 0.35 s corkscrew and two
faction flecks. Glasswright craft give off crystal flecks. Chorus craft give off a spore puff and two wet flecks.
A big breaking wreck (not Chorus, not a hulk, not an acid melt) gives 2 or 3 quiet ember or vent pops in
the 10 s after it breaks. Glasswright hulls never smoke: their vents, flay jets and afterlife wisps are soft light and
glass glints. The extra shreds are cosmetic shards from the shared pool (no physics bodies), the same at every quality.
Limits (Neon's audit on PR 1666): an acid melt adds none of these beats (R398: no faction tell, archetype, smoke or vapour);
the Navy blackout drives the lights only, so the plating strain keeps its clock; the rolling burnout ends in a small spark
burst, never the core fireball or a smoke body; under Reduced Flashing the corridor lights hold and fade once and the beacon
pulses slowly; a torch death keeps its drive trail through the flare and its pieces keep the spiral's speed (capped).

## Late aftermath: three rules and authored pieces only (issue 3887)

Ryan's late-aftermath rules (Dec 9 2026, issue 3376 item 6) hold for every faction's death, and
`fx/test/death_authored_3887_check.gd` enforces them headless:

1. **Gap cap.** An arc that crosses the gap between two broken pieces (an arc jump, a Meridian tick) spans at most 0.82 of
   the hull's beam (`BEATS.gap_cap`, the same share as Meridian's `TICK_GAP_MAX_SHARE`). A wider pair is swapped for the
   nearest pair inside the cap; with none, the arc stays on one face. The Hullbreaker tether is tighter: each cable is
   seated only across 0.55 of the beam (`BEATS.cable_cap`), and the instant any one cable's sockets part wider than that,
   the whole tether snaps on that frame, once and for good (it never re-seats if the pieces swing back). A joint already
   wider than the cap at the first strike draws no strand at all, only a spit of sparks from each lip. The tether goes
   taut when the bite clears: its planned snap comes `CABLE_HOLD` (0.4 s) after the break plus the timeline's
   `core_delay`, so the whole pull shows across the opening gap rather than behind the bite fragments (Neon on PR 3970,
   issue 3887). Its sockets sit on each piece's face toward the other (`BEATS.gap_sites`: a labelled piece keeps one
   face per open joint in `face_sites_to`, so a middle piece's far cut never pairs a cable), on the camera's side of the
   cut, nearest first and keeping a shared lip vertex (that cable starts at no length). The braid is drawn over the gap
   in its painted strands warmed by a whitened rim colour, each end lifted toward the camera along its own view ray,
   never under 10 px at 1080p (`LOOM_*` in `fx_death_beats.gd`).
2. **Monotonic decay.** After the split, every later beat is no bigger or brighter than the one before. The shared curve is
   `BEATS.late(dt)`: full to 0.35 s, then halving every 1.6 s, never below 0.18; `BEATS.release_count` takes counts down
   the same curve (a Sunward ember tick lets out three sprays at full heat, one once cool). It scales ember ticks,
   afterlife embers, Chorus twitches, Hullbreaker cook-offs (the second always calm), Meridian face pops (calm from the
   fourth) and split vents that open late (`split_vent_heat`: the same curve read from the joint's delay after the core,
   with no second grace, so a delayed joint's gas and a Glasswright pane's light vent cooler and a cool one never books a
   bright flash). Secondary blasts keep Pick A's count and 75 px floor; above it their size follows the curve and never
   exceeds the secondary before it, they go pale (no counted flash) under half heat, and their glow and light dim
   smoothly with the same heat (the core shader's `afterglow`). Sunward seam secondaries take the same pale and cooling
   path, and the card every secondary actually draws holds the 75 px floor (`SECONDARY_FLOOR_PX`) at every view depth:
   the core shader lifts it after the hull cap (`floor_after_cap`), so a card already larger keeps its size.
3. **No loose ends.** Every late piece starts on a real site of a piece: its face sites (`face_sites`, six per breaking
   non-organic piece, none rather than the centre when no cut edge was kept), its tear site or its centre. Snap sparks fly
   from both faces, never from mid-gap, and the Chorus rupture and its fallback vents sit on the torn faces' own sockets,
   alternating between the two.

**Live sockets.** A card that spans two drifting pieces (a tether loom, the Hegemony busbar arc, a Meridian late tick) is
pinned to one real socket on each (`meridian.gd pin`; the busbar's delayed fork rides it, re-seated on its path with
its seen stretch refreshed, and retired with it), and a card on one piece (a late spark or ember spray, an arc tree)
follows that piece (`follow`); `fx_death.update` re-seats them every frame (`update_links`), so both ends ride their pieces
as they drift and roll. A pinned card whose sockets part past its cap is retired that frame. `tear_n` is each piece's torn
face normal on the board plane, looking back toward the break: late sprays are thrown along it, and Meridian's face pops
aim along it (as the issue 3139 fixtures always set it; before issue 3887 live pieces had none and the pops faced up).

Every element of a ship death is an authored layer: weapon-layer flipbooks through `fx/layers/book.gd` (threads, glints,
embers, and the heat glow for the Eclipse implosion's ten converging motes), shield-arc trees for arcs, Meridian's busbar
cards, the Chorus ichor and rupture, and three painted masks in `assets/fx` (SVG masters beside their PNGs): the braided
tether loom (`parting_loom`), the torn seam that draws the death tear line and the Sunward cut tell's seam ribbon
(`torn_seam`), and the strain hairlines (`stress_hairline`), bound by `fx.mat`. `fx_death.gd`, `fx_death_beats.gd`,
`layers/meridian.gd`, `layers/core.gd` and `layers/pilot.gd` call no `fx.rib`, `fx.spr`, `fx.spark`, `fx.stk` or `fx.shd`;
the check scans for them and for the old code-drawn line profiles. Each replaced draw still burns its old RNG draws (the
tether's 16 ribbon and 32 snap-streak draws, an arc strike's two), so the seeded stream that later beats read stays as it
was. The `death_pieces` log is opt-in: a check sets `fx.dstate["death_pieces"]` before the death, and live play never
builds a row.

## The hits, upgraded

One ladder, each step plainly bigger than the last at the battle camera: las, macro, lance, torpedo, death. Built in issue
461 (contrib/opus/reviews/hits_report.md). The sizes below are starting points judged by eye in a moving fight, not gates
(R187): checks protect crashes, saves, comfort (reduce flashing, the flash counter) and frame rate, never a look.

**R466, three reads at camera 170.** A shield takes the hit in a brighter, whiter flash and crackle within its palette. Its
rim and travelling ripple keep the faction colour. The Directorate gets crisp white, never amber. Eclipse contact is
violet-white. A beam's shield-end flare and the Acid Thorn's shield pop take the shield's own contact colour. The muzzle
keeps the firing colour. A shot that reaches armour glances only when plate absorbed at least half the remaining damage,
no hull damage landed and the hit did not kill. A glance barely shakes the hull and leaves no crater glow, soot or scar. Metal
throws a narrow spark fan, glass skips unheated chips and Chorus sheds tissue, not metal. A partial shield hit can ripple
before the glance. The share comes from the same effective armour the rules used, after shields and before brace.
The glance plays the usual material contact at half gain, a light skip on metal only, and no heavy tail.
A shield short that reaches the hull plays after the shot that broke the shield, as a separate hull contact with its own
damage and hit stamp. If the short kills, its contact goes to the death effect. It does not take another volley shot.

A penetrating shot keeps its weapon's own hot impact and scar. The hot core sits clear of the plate and sheds its dark
atlas edges. Reduce Flashing softens the rise and fall of the lifted core as well as the flash. Metal soot peels away behind
the sparks. One short afterbeat points out of the strike with a quiet breach vent cue, then the wound's edge cools over about
2.5 seconds. The rim and afterbeat keep the damage colour, including acid, plasma, ion and prism. Acid and glass use light
in place of the new gas cone. Glasswrights and Chorus acid give off no impact vapour, including the bioplasma cooling gas card.
The same gun leaves a larger wound when it deals more hull damage, within the existing mark and cutout limits. Fixed macro
mouths glint for 0.11 s before firing. The gauss far-side sparks and chips reach about 30 percent farther without changing
the slug's flight.

For the Board's c170 sheet, use the six matched shots in `godot/bench/look_moments_hits_2338.json`. The penetration
rows also sample the vent and the end of the cooling edge. Shoot after checks and review pass (R407).

| Hit | Flash | Body | What stays |
|---|---|---|---|
| Las | 40 px, one or two frames of white. | A tiny hot spark. No smoke. | A small scorch that glows for about a second and a half. |
| Macro | 56 px. | A punch: a short cone of sparks off the plate and a brief hot spot. No fireball. | A dent that glows and cools over about two and a half seconds. |
| Lance | 78 px each pulse. | A contact burn that stays lit and crawls along the hull while the beam dwells, spraying molten metal; a third of a second of tail when it lifts. | A cut line that glows for about three seconds, then a dark scar. |
| Torpedo on a hull | 140 px for 0.16 s (built at 140, not 154: a lone 154 px flash is over the flash counter's limit and spent the budget deaths need, issue 461), and it lights the hulls near it. | 140 px: fire seen through gas, then gas; debris sprays off the surface. | A wound that glows and cools over about four seconds, then a dark crater that stays. |
| Torpedo on a shield | 110 px. | The ripple: 156 px, the biggest body of any hit. | A fading shield ripple for about a second, no hull scar. |

Three upgrades run through all of them:
1. **Wounds.** A penetrating hit leaves a mark that glows and cools, then stays as a scar. A ship that has been in a fight
   looks like it. (Built: a hot spot that cools over 1.5 s for energy, 2.5 s for shells, 3 s along a lance's line and 4 s
   for a torpedo, over the hull mark of R43.) A ship keeps up to 24 marks, with up to 8 per section.
   Issue 1235 (Neon's damage audit): a first hit on a healthy section leaves at least 70% of the mark it leaves on a
   broken one (fx_breach MARK_FLOOR; it was 12%) but a crater short of stage 4 stays under 0.6 of the stage 4 hole
   (CRATER_MAX_L, so first hit and worst state never read the same size), the section's drawn marks are the heavy ones and then the newest (never
   the oldest), bomber runs leave a crater, turret meshes take no baked scars, only meshes a wound reaches lose their
   automatic LOD, the stage 4 hole is 0.048 of the ship's length (was 0.032) and moves off a turret's foot. godot/fx/test/first_hit_scars_check.gd.
   Issue 1235 run 2: below 80% hull HP the whole ship wears (fx_ship hull_wear, 1 at 20%): the damage shader's
   fx_weather mottles and darkens the plating, fx_power dims its lights, and soot patches sit where it was actually hit
   (worst section first, up to 8), with no ember heat, so no faction gets orange from wear. Below 35% it lists 2 to 5
   degrees toward the side last hit, view only. godot/fx/test/hull_wear_check.gd.
   Faction hit damage and cohesive ship-to-destruction wounds (R402, expanded by R416, Ryan Nov 22): wounds, scars, wear,
   interiors, capability losses and deaths follow one singular cohesive pipeline from ship build through destruction
   (issue 1741, `contrib/opus/plans/cohesive_damage_v2.md`), reading from one shared faction profile in `faction_looks.json`
   (`wound_kind` 0 for metal on Sunward, Directorate and Hullbreakers, 1 for Chorus tissue, 2 for Glasswright crystal,
   and 3 for Eclipse machine wounds). The 2D painted concept sheet
   (`opus1235wd`) was rejected ("it almost looks like a random portal... there's a reason we did the interior work on the
   ships"): visual review uses real 3D in-engine look-bench captures (Wounds V2, on by default since Nov 24; camera 170 and camera 26,
   1 hit, 50% hull, 20% hull, capability loss and death transition) instead of 2D paint-overs. Six rules govern the build:
   (a) **Real mid-battle cutouts into authored interiors (RULEBOOK 6.14):** light grazes and healthy armor take surface marks
   only; heavy hits on weakened sections and Stage 2+ section wear (~55% section HP) cut real 3D openings through outer
   plating and `_inside_skin` with thick faction-shaped rims and faction-specific 3D breach-mouth dressing (snapped I-beams
   and sparking conduits on metal hulls, snapped ribs and wet tendon strands on Chorus, faceted crystal shards on
   Glasswrights, sheared obsidian plates and violet power buses on Eclipse), exposing the modeled decks, bulkheads, organs
   and light cores (legacy hollow hulls keep the 20% guard). (b) **Unified triplanar PBR breach-lit and wreck interior
   shader plus cavity lights (Layers 1 + 2 in #1741 across all 45 installed ships; Layer 3 Blender kit upgrade in #1743):**
   authored interiors stay dark behind closed seams, lift into moody structural contrast inside open breach mouths using
   ship-local orientation-aware triplanar PBR (normal, roughness, metallic, deep-corner cavity AO, and faction patterns so
   existing untextured interior geometry reads with crisp close-up detail at camera 26), catch directional specular from 1 to
   2 pooled `s._hole_lights` per wounded ship, and transition smoothly into dying and settled wrecks without universal
   matte-black `wreck_interior` soot on glass or flesh. (c) **Geometry-locked placement:** 8-ray perimeter
   footprint validation clamps radius or nudges cuts onto solid hull, converts thin exterior structures (such as Eclipse ring
   arcs) into edge-shear or plate delamination instead of floating holes, gates overlays by normal alignment and tight depth
   slabs, and clears turrets and bay doors on all marks. (d) **Six distinct faction material failures:** Sunward forged iron
   over ember galleries; Directorate rectilinear panel shear over pale-grey/white corridors and pulsing blue strips (zero
   orange); Hullbreakers ripped patchwork over rusted girders and dirty red-amber glow; Chorus splintered chitin over muddy
   olive-umber hide, ribs shaded as dark horn in the layered path, and pulsing bile sacs (zero magenta, zero soot).
   Glasswrights use straight-edged
   crystalline fracture facets and popped mosaic panes over braided light cores glowing white-gold (zero soot, zero black
   holes, zero radial sine webs); Eclipse stepped obsidian shade delamination with thin cold violet-white rim bleed over dark
   archive vaults or truss ribs (zero neon grids, zero green). (e) **Capability-loss coupling:** disabled weapon slots
   (`weapons[i].off > 0`) jam and smoke the exact authored turret or casemate mounts of that slot; engine damage steps across
   real engine nozzles (fixing the `fx_ship.gd` soot leak onto non-Hullbreaker drives); midship shield generator loss adds
   failed-emitter crackles; live wisps and blowouts vent from the real open breach mouths and torn conduit/bus tips. (f) **Folded Wave 2A marks:**
   distinct `prism`, `star` and `nlance` hull marks (#1692 item d) live directly inside Wounds V2 (#1741). Soot and wear
   darkening stay on metal ships only and are dropped for glass (Glasswrights) and flesh (the Chorus).
   Two rules keep a rebuilt wound whole (issue 4402, playtest 8 note_030 on `I8_37`):
   - **A retired wound gives up its name first.** `fx_breach.gd` `clear_nodes` renames each old node to `fx_damage_retired`
     before `queue_free`, which leaves it in the tree until the frame ends. The target silhouette and the wreck copy find the
     wound by the exact name `fx_damage_inside`; a second node of that name gets renamed by Godot, and the red target tint
     then paints over the open breach. Check: `godot/render/test/ship_silhouette_4340_check.gd`.
   - **No hull underneath, no glass.** `_skin_top` answers 0.0, the flat contact plane, where there is no hull. The Glasswright
     collar (`_glass_mouth`) asks with `-INF` instead and builds no wall, splinter or cane there, so nothing floats past a hull
     edge. Never pull the corners inward to fit: that can close the clear view through the middle. Check:
     `godot/fx/test/glasswright_wounds_4048_check.gd`.
2. **Light on neighbours.** Torpedo hits and every death light the hulls around them for the length of the flash. (Built:
   a torpedo's light reaches about two hexes, 36 units; a death's core flash 1.5, 2 and 3 hexes for a frigate, cruiser and
   capital; every other light keeps the standing 30 units, about 1.7 hexes.)
3. **Direction.** Sparks and debris leave the surface along its outward side, in a cone. Nothing sprays into the ship.
   (Built: every thrown piece is lifted off the plate's normal; a shell's spark cone follows the shell's own path
   reflected off the plate, so it skips.)

How each family's hit is built (godot/fx/fx_weapons.gd, `family_of`):
- **Shell** (macro, autocannon, scatter, craft guns, flak, gauss): a short white bite, a cone of sparks that skips off the
  plate, torn chips, a puff of dust that hangs, embers, a dent that glows and cools.
- **Energy** (las, plasma, prism): one or two frames of white, a splash that runs out along the plate (a flat ring and
  drops skating over it), a little vapour, a short scorch. Prism adds a rainbow glint; plasma throws blue slag.
- **Lance** (lance, ion, pulsar, doom, needle): the contact burn crawls along the hull while the beam dwells, pulsing at
  the lance size and spraying molten metal; a third of a second of tail when it lifts; the line glows about three
  seconds. The ion beam burns blue-white with crawling arcs and throws no molten metal.
- **Torpedo**: the baked flash and fire through gas, then torn plates thrown in a cone, sparks, gas and dust that hang
  for seconds, embers, a wound that cools over four seconds, light on the hulls about two hexes round.
- **Bio** (Chorus): the wet splash with bile drops and an acid fume that hangs while the acid eats.

The needle (the Glasswright light beam turret) is drawn as a lance burn but sized from the energy row (40 to 52 px): it is
a light gun, and a lance-sized burn would outrank the macro.

A lance kill on a big hull (cruiser class and up, not Chorus) re-cuts the hull along the beam's line. The re-cut starts
as the killing shot is fired where the battle can tell, else on the death frame. It follows the shot that kills, from
its own muzzle to its hit, and the bite opens on the side that shot hits. When the shield short after the shot is what
kills, the re-cut starts as the short lands, along the short's own hit. A later recut keeps that line, even when a
section blows out elsewhere before the death. A cut belongs to the beam it was torn along: when another beam kills, the
hull is cut again, and when something other than a lance kills, it breaks on its ordinary cut. A big hull also breaks on
its ordinary cut when the killing beam's comes too late. The break nearest the beam lies on the beam's point, square-ish
to the beam (within 34 degrees), with a small kink (at most 0.22), torn teeth 0.020 of the length deep and the full bite
(issue 4382; it was a clean cut with a smaller bite). On a two-piece hull the cut is kept between 0.3 and 0.7 of the
length so neither half is a sliver; with no recent hit on record it falls 0.12 of the length off the middle (an even
split reads as sliced). A small hull with a real inside is re-cut the same way; other small hulls and the Chorus keep
their own cuts. Lifting either limit is a look call, not a rule.
Where a big metal hull breaks on an added plain joint, that joint takes the beam's line, kink and teeth. Beside a
machine every added joint, whatever the kill, turns and kinks only as far as clears the machine's box with every tooth
at its longest. A small hull's tear out of a straight collar first moves aside from the machine, then gives way the
same.
On an authored joint the break stays on the joint (RULEBOOK 5.17): the beam picks the authored joint nearest it (with
the strained death's one crack, that joint instead of the one nearest the core), the tear there follows the seam's own
plane and path with teeth 0.016 of the length deep, and the pieces keep the joints' sizes (issue 1385). On every authored
joint a lance opens, the teeth are shorter where a machine is closer than they reach, and a joint with no path kinks only
as far as they leave room for. Only a big metal hull, or a small one with a real inside, throws the bite and the chips;
any other authored small hull or Chorus hull carves neither, so its wreck has no hole where they were (issue 1385).
Check: fx/test/death_authored_check.gd.

Sizes follow the gun as well as the target: a hit's flash is its row's size times the firing hull's band (small 0.85,
cruiser 1.0, capital 1.2) times the hit hull's band (small 0.8, cruiser 1.0, capital 1.2). Issue 538 pushes the thrown
matter: sparks 0.6 to 1.6 s, hit debris 3.5 to 6 s, gas and dust 5.5 to 9 s, embers 3.5 to 7 s. These are tuning ranges,
not comfort limits. Flame still snuffs out within 0.70 s, and every bright flash still uses the existing counter.

Hit debris now uses more, larger plates with a readable metal surface, slower cooling and less drag. An 8 px nominal
size floor keeps cooled hit shards visible at camera 170; their irregular mesh and tumble determine the actual outline.
Death shards keep their existing size and cooling. Thrown splinters follow the substance table below.
Cooling embers have larger points without a higher peak. Smoke is a ragged sheet stretched
along its outward velocity, with a tapered, broken edge and slow thinning, not a round expanding puff. Shell smoke
follows the reflected shot; beam vapour follows the contact sweep. Bio fume uses the same directional shape in its
own colour. Las and prism still leave no smoke; ion still throws no molten metal. Existing hull scars and faint
neighbour light stay in place. The change and its measured cost are in contrib/opus/reviews/hits2_report.md.

Use `docs/playbooks/scale.md` (issue 710) and the shared size law in `godot/render/hull_table.gd`
(`HT.drawn_length`, RULEBOOK 7.10a). A hex is 17.32 across the flats. Keep the gun and target bands above.
Matter also follows the square root of the firing gun's band and the existing target geometry scale. Rockets
retain their smaller recipe. Do not invent a separate metres-per-hex value. The four KNOWN exceptions in
`godot/render/test/scale_check.gd` are the station of five or more hexes, map station node, largest asteroid
and Carrier death core flash.

For the pass 2 proof use `look_bench.bat` with `LB_ARGS=--part moments --moments res://bench/look_moments_hits2.json`.
Follow RULEBOOK 12.5. Run twice with distinct unused `LB_HOME` folders under the job's relayed attempt directory (`%OJ_OUT%`) and identical pins, rows and fleet. Keep
both render logs and judge the second result. Single-shot rows include guns, plasma, prism, gauss, rockets, torpedoes, star torpedoes,
beams, ion, doom arcs and bio, through 8 s at camera 170 and true source pixels. For the 20-ship film use
`scene_gate.tscn -- --still --film 2 --follow_hits`: the camera follows arriving hits and holds through deaths,
and film_camera.json records its position and radius. For timing use `--modes base,deaths --settle_ms 11000`
before the measured frames, so long-lived matter has time to accumulate. Report frame and GPU medians and p99,
flash refusals and particle storage use; do not lower counts to hide a cost. `--moments res://bench/look_moments_hits2_deaths.json`
adds full 640 by 480 source cells at the core and wreck for the death regression strip. A cropped core is labelled as
a crop, with the complete source cell supplied beside it. The ordinary scene gate defaults stay
unchanged.

Faction weapons take the nearest row and their faction's matter: the Glasswright prism lance is a lance with a white core and a
rainbow fringe; the ion beam is a lance burn in blue-white with crawling arcs and no molten metal (built so in issue 461; this line once
said a macro hit); Chorus acid is a torpedo row with the melt
look (built in issue 461 as its own wet splash with bile drops and an acid fume that hangs, at the bio size; the
Glasswright prism shard gun is the energy row with a rainbow glint).

Boarding (issue 1547, look B; fx.gd `board` and its `BOARD` table): the breach goes on the target's side facing the attacker (from dead
ahead or astern, the side the camera sees), with a hatch mark four times the first build's width, a pop ring and burst with pixel
floors that hold at camera 170, a vent, an amber inside light, and three amber boarding lines in the shared line style (role
`board`) from the attacker's hatch, fanned along the target's flank, held for the battle's 1.6 s boarding pause (paced with
battle speed) so the player sees it before the next event. godot/fx/test/close_action_fx_check.gd. Set: Ryan, Nov 22 (R401).

## What a hit throws: the substance table (issue 4154, replaces the shared spark streak of issue 2018)

One table says what each hull is made of and what flies off it: `godot/fx/data/impact_substances.json`, read only through
`godot/fx/fx_substance.gd`. Forged iron (Sunward), scrap (Hullbreakers), machined steel (Meridian), crystal (Glasswrights),
obsidian (Eclipse) and tissue (Chorus). Never ask "is it metal?" in a weapon recipe: read the row, or add a field to it.

Thrown matter is `fx.motes(...)`: one baked flipbook of chunky splinters that tumble, slow and cool (RULEBOOK 6.9, 6.9a).
There are no straight streaks on hull hits, flak, muzzles or ship events, and no thin threads on Eclipse. Sunward keeps its
approved droplet pilot. The other five cards are `godot/fx/atlases/combat/motes_*` (1024, 3.3 MB each, loaded only with
that faction's fleet), baked by `tools/blender/vfx/combat_vfx_3563/bake_motes.py` and packed by `pack_motes.py`.

Use the struck hull's row for hull damage and the shooter's row for discharge or flak. Plasma leaves its own hot slag on
metal only (`takes_slag`). Eclipse stays in its damage violet (R372). Glasswrights throw cool clear shards, never orange.
Chorus guns and wounds keep their wet flecks and spores. A shield that holds keeps the ripple and local electrical
response, with nothing thrown. This does not change the flash budget, weapon tracers, hull fragments or lingering coals.

A card replaces many streaks, so it takes fewer numbers from the effects random stream. Each call site burns the
difference, so every later effect keeps its path. Keep that when you touch one.

`godot/fx/test/substance_drives_4154_check.gd` holds the table, the cards and the stream.

The Board's `contrib/codex/issue-2018/capture.bat` compares a hit, a crit, a death and a weapon impact
for each faction at 170 and 26. Run it after green checks and review. Use the same look moments for
both revisions and judge the match at 170 before looking at the close view.

## Weapon firing and hit reactions (R412, Nov 22)

Ryan approved Neon's weapon firing, hit reaction, effects and damage audit on Nov 22 2026 (13:52 UTC). Tracker issue 1689;
jobs 1690 (Wave 1A), 1691 (1B), 1692 (2A), 1693 (2B); the combat sound targets ride the 1585 pilot. What every effect job keeps:

1. **The board stays flat.** Hit roll, pitch, yaw, drift, shudder and the crippled list move a `hull_pivot` inside the ship,
   never the ShipView root, so the hex marker and selection ring never tilt.
2. **Big ships heel, small ships skate.** One broadside rolls the hull one way, away from the blast. Heavy and capital hulls
   slide about half as far as today and roll instead. The shake is a low tremor (3.5 to 6 Hz, gone in about 0.22 s), not a buzz,
   and idle bob follows the hit pause.
3. **Thrusters match the faction.** Cold gas for Sunward and Navy (sootier grey for Hullbreakers), pale-gold glints for
   Glasswrights, violet shimmer for Eclipse, none on Chorus.
4. **A shield block is quiet.** It transfers 0.12 of the hit's impulse to the hull, with no thruster spray and no engine
   stutter. Engines stutter and the hull lights brown out only on real hull damage, shield breaks, crits and ion hits, and
   only when the hit gets through or breaks the shield: a crit or ion hit fully absorbed by a shield that holds stays quiet
   too (Ryan, Nov 22 16:48 UTC: "so 100% shield-blocked lances, ions, and crits do not brown out hull lights or stutter
   engines"; code: `felt = not absorbed or breaking`, fx_weapons.gd).
5. **Firing has weight.** Heavy guns push the shooter back a little (about a fifth of the target's push) and the turret barrel
   kicks. A miss streaks past with a fading tail and never just vanishes.
6. **The target's material decides the impact** (with R402). One substance table (metal, glass, bio, obsidian) feeds every
   impact path. Glass flashes in stored white light and throws shard glints. With layered effects on, flesh uses the
   CH-DEATH-C wound, tissue, chitin and ichor recipe above. Eclipse sparks and
   Directorate damage light, sparks and fire use their own `damage_glow` (issue 1991). Soot and wear patches are for metal ships only.
7. **Each weapon reads as itself.** The heavy battery has a shock ring and heat vent, the plasma cannon its own cyan-white
   pulse, the tendril an organic lash, and prism, star and nlance their own hull marks. salvo_check fails on any skipped volley.
8. **Status shows on the board.** Acid leaves a light caustic mist while it burns, an ion lock flickers pale-blue arcs on the
   shield, and a hit on a shield quadrant under 25% strains and crackles. Healthy shields stay hidden at rest.
9. **Layered ordnance (issue 2822).** With `VS_LAYER_SPLIT=all`, torpedoes and rockets keep their kit casings and leave
   detached baked wakes. The Glasswright star uses its baked facets and glints for a pointed seam-glass core, with a short
   attached prismatic wake after ignition. Its hull flash lets the plating show through by the second 60 Hz frame, before
   the baked fracture. Its release and shield arc are unchanged. The baked flight layers use the round's carried weapon
   force on the shared curve. Torpedoes still fly flat
   and cap the drawn accent at `min(pulse, 1.12)` for the small casemate (R503, R504). With the impact layer on, torpedo
   and rocket hull bursts and debris start at the live hull contact. The rocket is the smallest burst, the torpedo
   is next, and the star has the largest footprint with visible fracture. The short flash keeps the hull visible
   by the second frame. Conventional ordnance reuses the shared fireball. Its heat fades within a quarter second,
   leaving a scorch, sparks and one ember-lit puff that cools to soot and clears within about two seconds.
   A shield block ripples on the bubble and leaves no hull fire or scorch. The switch stays off by default.

Order: 1A now; 1B after the held PRs 1646, 1631 and 1666 merge; 2A and 2B after 1A and 1B. Sizes and timings above are starting
points judged by eye (R187).

## What Ryan will be shown

1. The hit ladder: one strip at the battle camera, las to torpedo, before above after.
2. A cruiser death: eight frames across its three beats, before above after.
3. A capital death: the same. No dim on and off pair: the dim is Eclipse's own (R389), so a non-Eclipse capital shows none.
4. Later, per rebuilt faction: its death beside the shared one.

## Build order (jobs written from docs/playbooks/effects.md's template)

State on Nov 11 evening: 365 (rebake) merged and closed; 366's parts landed (or are landing) as 462 (death beats), 484 (wrecks), 461 (hits, waiting on Muse's re-check:
PR 524) and 521 (kill moment); 366 and 365 closed (R201). Next: 538 (hits pass 2), 463 (small-ship deaths), then faction
deaths on the rebuilt hulls. The list below is the original plan.

1. Issue 365: rebake by route B with the hot core: the death core, the secondary, the chain blast, the torpedo, the macro
   spark, the vent jet, each at the size its row needs so nothing is stretched. Codex, GPU.
2. Issue 366a: the hit ladder with wounds, light on neighbours and direction. Codex.
3. Issue 366b: cruiser and capital deaths in three beats (the tell made visible, the tear, chain blasts, core flash at the
   torn face, secondaries at 75 px, cooling faces). Codex.
4. Issue 366c: frigate, destroyer and small craft deaths. Codex or DeepSeek (resizing and timing).
5. Issue 366d and on: faction deaths, one faction at a time as its hulls are rebuilt.

Each is one or two Codex runs and one look from Ryan.
