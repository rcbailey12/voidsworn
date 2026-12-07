# Faction Deaths and Thrusters: Upgrading All Six Factions to the Sunward Standard (Issue #3116)

Date: 2026-12-06
Author: Neon (design look, report only: no game, tool, or asset edits)
Scope: Per-faction audit of deaths and thrusters against the Sunward Crusade pilot, gaps, one recommended direction plus one alternative per faction, build order and file overlap checked against open PRs (#3085 for #3063, #3083 for #3064, #3089 for #3062, #3073 for #3066, plus adjacent open FX/ship PRs), and exact PC `look_bench` capture rows where no picture exists yet.

---

## Executive Summary (Lead Answer and Picks)

Two headline facts frame this entire upgrade:

1. **On deaths, Sunward is the only faction at the new standard.** Sunward (`voidsworn`) already has exact-seam fracture tells, multi-lobe fire with dark charcoal soot ridges, sustained hull bounce light, and hull-painted debris (issues #2533, #2908/PR #3041, #3064/PR #3083, #3047/PR #3051). The other five factions have major regressions: **Meridian and Eclipse both hit a `core.gd` `GUTTER` shader bug that stamps a giant opaque white/lavender ping-pong ball over the dying ship**; **Hullbreakers** still renders the old zero-soot blurry caramel haze; **Glasswrights** breaks silently with nearly invisible fracture webs and no stored-light burst at cam 170; and **Chorus** on `main` still scatters bright green-yellow ichor dots (fixed on PR #3045, which still reads dry and needs a sharper pressure-rupture beat).
2. **On thrusters, NONE of the six factions (including Sunward) are at the new standard yet.** Every ship's physical Blender engine geometry is distinct and rich (forged circular bells, rectangular guide-vane slots, mismatched salvaged bells, stern faceted crystal optics, octagonal black-disc eclipse drums, muscular pulse vents), yet `fx_hull.gd:_kit_nozzles` throws away nozzle shape and `fx_ship.gd` stamps the exact same circular Gaussian billboard dot and flat Mach-diamond rocket ribbon onto all of them. Worse, `IDLE_GLOW = 0.3` leaves long wispy tails and fuzzy white blobs stuck to parked ships, and turning RCS is split across flat milky-white 2042 paper cones (`ship_view.gd`) and legacy round gas puffs (`fx_ship.gd:_rcs`).

### One-Line Recommended Direction per Faction

| Faction (id) | Recommended Death Direction | Recommended Thruster Direction |
| :--- | :--- | :--- |
| **Sunward Crusade** (`voidsworn`) | Keep the 2908 + 3064 + 3047 pilot as the benchmark; only darken the cooling +1.2 s `PLUME.puff` vents from warm beige to charcoal soot. | Recessed ember-bell throat glow (no mouth-covering white dot), narrow forged-iron shock-core plume on burn, crisp twin-bore cold-gas jets on turn, glowing coal-bed idle while parked. |
| **Meridian Directorate** (`hegemony`) | Kill the `GUTTER` white snowball; use tight blue-white capacitor-bus arc flashes, clean panel-seam shear, and cool venting steam/ozone mist over hull-painted slabs. | Rectangular collimated blue-white ion sheets matching each slot's `w x h` aspect and guide vanes, razor-short dual-slot computer-timed retro pulses, clean dim blue slot recess when parked. |
| **Ashfall Hullbreakers** (`corsair`) | Upgrade onto the Sunward 2908 fire+soot multi-lobe layer with heavier oily black smoke, asymmetrical fuel-tank pops, flying bolted hull patches, and glowing red-hot structural snap tethers. | Uneven, sputtering soot-laced amber plumes sized per mismatched bell with hot grit sparks, rough 4-bell quad overburn bursts on turns, smoldering uneven ember flicker when parked. |
| **The Glasswrights** (`ithar`) | Keep the silent optical-shatter grammar and 3064 hull shards, but restore racing hairline white fracture webs on the tell, a brief high-contrast stored-light flash with sharp prismatic edge caustics (zero fire/smoke), and glowing frosted-glass cut edges. | Remove rocket tails entirely; drive from the stern faceted crystal optics with collimated violet-white refraction beams, faint spectral shimmer wakes, and jewel-like vane prism flares on trim. |
| **Eclipse** (`deathless`) | Kill the `GUTTER` white snowball; use a sharp white-gold trapped-core corona arc snapping inward into a crisp dark-violet implosion void, peeling curved octagonal shade bands outward with zero fire or smoke. | Never paint a bright dot over the throat: render a thin pale-violet annular corona ring around the recessed black shade disc, stretching into a dark-centered violet null-wake sheet on burn and cold 3-slot null ripples on turns. |
| **The Chorus** (`chorus`) | Build on PR #3045 (strictly honoring R506 + R542: no white bone, no bright green-yellow ichor): add a pre-split chitin-tremor and crimson-umber seam swell, jagged transverse tissue tear with dark chitin fragments, murky olive-amber ichor jets, and wet spanning sinew strands. | Replace the stiff neon-lime ribbon slicing through the tail fins with rhythmic dark-amber/umber muscular pulse expulsions from the recessed vent sphincter, subtle fin-veil trailing wake, and soft dark-olive siphon contractions on turns. |

### Recommended Pilot Order

- **Death pilot first:** **Meridian Directorate (`hegemony`)** (or **Eclipse (`deathless`)** right after it). Meridian removes the worst current visual bug on `main` (the comical giant white `GUTTER` moon visible on `d3064_H9_23_stills__c170.png`), proves the non-fire authored layer (`PILOT` + `#3063` batched gas + blast shadows + `#3064` hull-painted slabs) on a clean capital (`H10_23`), and breaks the `core.gd` `GUTTER` bottleneck for both Meridian and Eclipse at once.
- **Thruster pilot first:** **Sunward Crusade (`voidsworn`)** together with the **shared nozzle-geometry metadata contract** (`hp_eng` shape/aspect + recessed throat anchor + unified RCS + calm parked state). Proving recessed iron bell combustion and tight twin-bore RCS on `V16_37`/`V17_37` establishes the visual bar before branching into rectangular slots (Meridian), dark-core rings (Eclipse), non-flame optics (Glasswrights), mismatched dirty bells (Hullbreakers), and muscular pulse vents (Chorus).

---

## 1. The Sunward Pilot Standard (Baseline)

### 1.1 Sunward Deaths: The Current Benchmark
Evidence inspected:
- `pc-out-2908r11`: `frames_after/d2908_V17_37_t{03,06,12}__c26.png`, `d2908_V17_37_t{01,03,06}__c170.png`
- `pc-out-3064r1`: `head/look/moments/d3064_V16_37_stills__c26.png`, `d3064_V16_37_stills__c170.png`
- `pc-out-3068r1`: `control/beats_solo/beats/7_breakup__c26.png`

Why Sunward deaths work and define the bar for the other five factions:
1. **Readable, geometry-locked tell:** `PILOT.SUNWARD` (`godot/fx/layers/pilot.gd`, `godot/fx/atlases/layer_pilots/registry.json`) draws `SEAM_TELL` directly along the exact Voronoi cut seams with zero vertex bulge. At both cam 26 and cam 170 (`d3064_V16_37_stills__c170.png` panel 2), the glowing gold fracture map reads cleanly on the dark riveted hull before the split.
2. **Real fire-and-soot contrast under AgX:** Instead of one flat additive glow circle, the split uses a 3-lobe `death_fireball` combining hot orange-gold ridges (`fire_flame`), deep charcoal soot folds (`SPLIT_SOOT`), and glowing metallic scrap bursts (`SPLIT_SPARK_SECOND`), backed by staggered magazine pops (`sunward_chain_blast` + `_drumbeat`).
3. **Hull-integrated lighting and debris:** A sustained soft bounce light (`shape 3`, `0.12` to `SPLIT_FIRE_HOLD`) warms the tumbling halves from the inside out, and PR #3083 (#3064) ensures all 12 `lw_debris_sunward_death` plates plus fallback Jolt shards carry the ship's own hull albedo, ORM, normal, and interior material roles. PR #3051 (#3047) cleans up the blocky orange scorch ember cells visible on `d2908_V17_37_t03/t06__c26.png`.
4. **One small remaining Sunward death gap:** On `d2908_V17_37_t12__c26.png` and `d3064_V16_37_stills__c26.png`, the late (+1.2 s) curling `PLUME.puff` exhaust still tints slightly warm beige/amber against dark iron instead of cooling into dark charcoal soot. Fixing that in the shared `#3063` batched gas path finishes Sunward's death polish.

### 1.2 Sunward Thrusters: NOT at the New Standard Yet
Evidence inspected:
- `pc-out-3020r5`: `pilots/V16_37_c26.png` (parked at native pixels)
- `pc-out-3061r1`: `control/look/moments/c3061_V16_37_rest__c26.png` (parked)
- `pc-out-3066r1`: `stills/head_{start,mid,end}_c26.png` (turn stills, RCS firing, parked fallback sprites)
- `pc-out-3068r1`: `control/beats_solo/beats/2_mid_turn__c26.png`, `control/beats_crowd/beats/{1_plan__c26,2_mid_turn__c26,2_mid_turn__c170}.png`

What is broken on Sunward thrusters today:
- **Parked (`V16_37_c26.png`):** `V16_37` has two heavy riveted iron engine bells with dark scorched rims and stepped ember plug cones (`tools/blender/kits/voidsworn/parts.py`). Yet while parked, `fx_ship.gd` pastes a fuzzy circular white billboard (`SPRITE k==4` + `r * 5.0` corona) right over the bell rims and draws two wavy translucent beige ribbon tails stretching half a hull length aft (`IDLE_GLOW = 0.3` -> `lenk = 0.65`). On `pc-out-3066r1` (`head_start_c26.png`, `head_end_c26.png`), where fallback engine sprites show, two detached fuzzy greenish-yellow dots hover in empty space behind the bells.
- **Turning (`pc-out-3066r1/stills/head_mid_c26.png`):** The 2042 `SH.RCS_JET` cones (`ship_view.gd:build_rcs_jet`) read as oversized milky-white flat paper fans with a bright wire line down the centerline, clipping awkwardly over the dark iron plating rather than jetting crisply out of the forged twin-bore RCS blocks (`hp_rcs_*`).
- **Missing Sunward thruster view:** No dedicated full-throttle straight cruise close-up at cam 26 isolated from turn clips (listed in Section 5).

---

## 2. Shared Architectural Gaps (Why All Six Factions Drift Off-Model)

Four code-level shortcuts in `godot/fx/` and `godot/render/` cause almost every visual defect seen in the relay pictures. Fixing these shared contracts once prevents per-faction hacks and keeps the codebase aligned with the one-model rule (R546).

### Gap A: `core.gd` `GUTTER` Mode Stamps Giant White Snowballs on Meridian and Eclipse
- **Code:** `godot/fx/layers/core.gd:195-200` routes both `"peel"` (Eclipse) and `"arc"` (Meridian on death) to `GUTTER` (`mode = 2.0`). Lines 169-180 draw a pure radial Gaussian circle (`exp(-(r * r) / max(sz * sz, 1e-4))`) scaled to `vec3(1.0) * 2.4`.
- **Result in pictures:** On `pc-out-3064r1` (`d3064_H9_23_stills__c26.png`, `d3064_H9_23_stills__c170.png`) and `pc-out-2886cap` (`death_hegemony__c26/c170.png`, `death_deathless__c26/c170.png`), both Meridian and Eclipse deaths spawn **massive opaque white/lavender ping-pong balls** two to three times wider than the hull, completely obscuring the split and repeating as smaller snowballs on every chain blast.
- **Related `core.gd` issue:** Line 370 hardcodes `var soot := 0.0` in `FLAME` mode, leaving Hullbreakers with a flat blurry orange haze card (`death_corsair__c26.png`) with zero internal dark smoke contrast.

### Gap B: `PILOT.death_key` Only Covers Two of Six Factions
- **Code:** `godot/fx/layers/pilot.gd` only maps `voidsworn` -> `sunward_death` and `ithar` -> `glasswright_death`. Every other metal faction falls through `fx_death.gd:_core_flash_inner` (`not authored`) into legacy `core.gd` billboards and uncoordinated secondary bursts.
- **Result:** Meridian, Hullbreakers, and Eclipse lack Sunward's exact-seam `SEAM_TELL`, authored chain-blast cadence, and sustained interior bounce light (`shape 3`), while Glasswrights skips chain blasts entirely (`_queue_chain_blasts` returns early when `glass_tell_origin` is set).

### Gap C: `fx_hull.gd:_kit_nozzles` Throws Away Physical Engine Geometry
- **Code:** `godot/fx/fx_hull.gd` (`_kit_nozzles`, lines 1850-1940) reduces every engine hardpoint (`hp_eng_*`) to `{p, d, r}` (origin, aim vector, single scalar radius). It discards nozzle **cross-section shape and aspect** (rectangular Meridian slots with `w x h` and guide vanes, Eclipse annular ring + recessed black shade disc, Glasswright stern faceted lens, Chorus contracting sphincter) and throat recess depth.
- **Result:** `godot/fx/fx_ship.gd:_build_engines` stamps the same 3-part chemical rocket stack onto every ship:
  1. A circular additive core billboard (`SPRITE k==4/11`, `size = r * 2.8`) plus an optional `r * 5.0` corona that washes out the sculpted nozzle lip and covers Eclipse's black shade disc.
  2. A flat camera-facing `RIBBON` plume (`fx_shaders.gd:1530-1750`) with rocket-style `mach` shock diamonds (`sin(s * 26.0 - scene_t * 14.0)`) on all five non-Chorus factions, including Glasswrights and Eclipse whose lore forbids flame bells and rocket exhaust.
  3. A world-space `TRAIL` ribbon with a hardcoded `10 px` screen floor at 1080p (`trail_floor`), plus `IDLE_GLOW = 0.3` (`fx_ship.gd:26, 747`) that keeps full-length wispy ribbons (`lenk = 0.65`) trailing behind parked ships (`pc-out-3020r5/pilots/*_c26.png`).

### Gap D: Split RCS Pipelines and Bright Green-Yellow Chorus Tint
- **Code:** Movement RCS uses `godot/render/ship_view.gd:build_rcs_jet` (`SH.RCS_JET` 4-segment additive paper cones with fixed scalar hull sizing `L * 0.16..0.24`), while weapon-recoil RCS in `godot/fx/fx_ship.gd:_rcs` (lines 1931-1990) still spawns legacy round gas blobs (`SPRITE k==7/18`) and rings (`k==3`) with hardcoded colors that bypass `thrust_profile.gd` and skip Chorus completely.
- **Chorus tint violation:** `godot/fx/thrust_profile.gd:37` sets Chorus `tint` to `Color(0.72, 0.95, 0.3)` and line 68 lerps `core` toward `Color(0.92, 1.0, 0.68)`, producing bright neon yellow-green thruster lines (`B20_11_c26.png`) that directly clash with Ryan's Dec 3 guidance (R542: no bright green-yellow).

---

## 3. Per-Faction Audit and Upgrade Directions

Every direction below preserves the faction's written look (`docs/playbooks/deaths_and_hits.md`, `godot/fx/faction_looks.json`, `godot/fx/data/death_table.json`), honors R506 + R542 and R546 (one-model rule), builds on `#3063` (FX director, batched gas, blast shadows, nebula wake) and `#3064` (hull-painted death debris), and derives thrusters strictly from the ship's own Blender engine geometry (`tools/blender/kits/*/parts.py`).

---

### 3.1 Sunward Crusade (`voidsworn`)

**Pictures inspected:**
- Deaths: `pc-out-2908r11` (`V17_37` at +0.1/+0.3/+0.6/+1.2 s, c26 & c170), `pc-out-3064r1` (`V16_37` c26 & c170), `pc-out-3068r1` (`7_breakup__c26`).
- Thrusters: `pc-out-3020r5` (`V16_37_c26.png` parked), `pc-out-3061r1` (`c3061_V16_37_rest__c26.png` parked), `pc-out-3066r1` (`head_{start,mid,end}_c26.png` turns + parked), `pc-out-3068r1` (`2_mid_turn` c26/c170).
- **Missing pictures:** Isolated straight-line full cruise thrust at c26/c170; death at +2.0 s cooling wreck at c26.

**Today's Death vs Pilot & Gaps:**
- Sunward IS the pilot standard. Seam-locked fracture glow, multi-lobe orange-gold fire + charcoal soot folds, hull-painted debris (PR #3083), and clean scorch rims (PR #3051) read convincingly at both c26 and c170.
- Small remaining gap: at +1.2 s (`d2908_V17_37_t12__c26.png`), the late venting gas puffs still read slightly warm beige instead of dark charcoal soot.

**Death Direction:**
- **Recommended:** Lock Sunward's 2908 + 3064 + 3047 stack as the reference implementation; route its late `PLUME.puff` cooling gas through `#3063`'s batched gas path with a darker charcoal tail (`albedo` cooling faster after +0.8 s) and subtle `#3063` blast shadow occlusion across tumbling halves.
- **Alternative:** Add a brief dark-iron steam/pressure hiss ring at +0.15 s along the boiler spine before the main orange-gold breach, giving capitals (`V17_37`) a heavier pressure-vessel read at c26 without changing the silhouette at c170.

**Today's Thrusters & Physical Geometry Gaps:**
- **Physical kit (`tools/blender/kits/voidsworn/parts.py`):** Deep forged riveted circular bells with dark scorched outer lips, cooling-ribbed glowing ember liners, hot recessed throat, and stepped central ember plug cones; attitude thrusters are forged riveted blocks with **2 deep round bores**.
- **Today's gaps:** Parked `V16_37_c26.png` shows fuzzy circular white core blobs covering the dark scorched bell lips plus long wavy tan ribbons hanging behind a stationary hull. Turning (`head_mid_c26.png`) shows oversized milky-white paper triangles clipping across hull plates, and fallback engine sprites spawn detached floating yellow-green dots (`head_start_c26.png`).

**Thruster Direction:**
- **Recommended (Forged Coal-Bed Throat + Tight Twin-Bore Gas):**
  - *Parked:* Zero external tail ribbon and zero mouth-covering billboard dot. Only a recessed deep-amber furnace glow breathing inside the physical bell lining and plug cone (driven by nozzle throat recess depth + subtle rim light on the inner iron lip). Remove the detached fallback dot completely.
  - *Cruise:* Tight, hot amber-gold inner shock core emerging strictly from inside the circular bell diameter, wrapped in a short tapering furnace plume with crisp Mach compression nodes and a subtle warm soot-kissed wake that stirs `#3063` nebula wake rather than painting a 10 px solid line.
  - *Turn (RCS):* Replace the wide 2042 paper fan with compact, high-pressure twin-bore compressed-gas jets originating inside each forged RCS block's pair of round nozzles (short bright white-cream throat flash + quick-dissipating industrial steam cone), unified across both movement turns and weapon recoil.
- **Alternative (Heavy Industrial Overpressure):** Longer, slightly rougher forge-flame plumes with faint ember sparks on initial spool-up (`ign: 1.6`), plus a visible radiator-fin orange glow pulse along the dorsal stacks (`drive_pulse: 0.18`) synced to main-drive ignition.

---

### 3.2 Meridian Directorate (`hegemony`)

**Pictures inspected:**
- Deaths: `pc-out-3064r1` (`H9_23` head & control at c26 and c170), `pc-out-2886cap` (`death_hegemony__c26.png`, `death_hegemony__c170.png`), `pc-out-2866r8close` (`d2866_H10_23__c26.png` interior closeup).
- Thrusters: `pc-out-3020r5` (`H10_23_c26.png` parked native pixels).
- **Missing pictures:** Capital `H10_23` timed hit-to-wreck sequence (`+0.1` to `+2.0 s`) at c26/c170 (`H9_23` in 3064 is an older hull); Meridian cruise thrust and turning RCS at c26/c170.

**Today's Death vs Sunward Pilot & Gaps:**
- **Written look (`deaths_and_hits.md`, `faction_looks.json`):** Style `"arc"`, crisp electric blue-white capacitor discharge along panel seams, snapping bulkhead shears, disciplined clean break (NOT a messy orange oil fire, and NEVER a round fog globe).
- **Today's gaps:**
  1. **Critical `GUTTER` snowball bug:** Because `core.gd:199` routes `"arc"` deaths to `GUTTER`, `d3064_H9_23_stills__c170.png` and `death_hegemony__c26/c170.png` turn the entire ship into a **giant opaque white ping-pong ball** 3x wider than the hull at breakup, with smaller white snowballs popping on every secondary.
  2. **No seam-locked electrical tell:** Meridian is not in `PILOT.death_key`, so it gets no crisp blue-white fracture line tracing panel seams before the split.
  3. **No secondary discipline:** Current arcs (`fx_death.gd:_arcs`) are drowned out by the white `GUTTER` sphere, and there is no cool blue-white interior light bounce on the dark grey-steel machined bulkhead ribs (`d2866_H10_23__c26.png`).

**Death Direction:**
- **Recommended (Clean Capacitor Overload and Bulkhead Shear):**
  - *Tell (-0.5 to 0.0 s):* Author `meridian_death` in `PILOT` with a razor-thin ice-blue `SEAM_TELL` snapping straight along machined hull panel joints, accompanied by 2-3 brief hairline electric discharge arcs jumping across the seam (zero white fog ball).
  - *Split (0.0 to +0.6 s):* Replace `GUTTER` completely with a tight, anisotropic cyan-white capacitor flash confined inside the parting gap (`<= 0.45 * hull.W`), jagged branching blue-white busbar arcs bridging the opening gap, crisp sparks, and a fast cold blue-white `#3063` bounce light illuminating the exposed rectangular ribs and `#3064` hull-painted armor slabs.
  - *Aftermath (+0.6 to +2.0 s):* Short-lived venting white-grey coolant/ozone mist (via `#3063` batched gas, cool slate-blue tint, zero orange flame) and occasional late capacitor short-circuit ticks inside the dark drifting halves.
- **Alternative (Sequential Compartment Venting):** Staggered domino-style rectangular bay flashes running fore-to-aft down the machined hull spine (blue-white flash -> crisp coolant vent -> hull slab shear) before the main keel snaps in two clean straight sections.

**Today's Thrusters & Physical Geometry Gaps:**
- **Physical kit (`tools/blender/kits/hegemony/parts.py`):** Flat recessed row of **rounded-rectangular nozzles** (`w x h` slot aspect) with recessed throat plates and 3 internal vertical guide vanes; attitude/retro thrusters are machined rectangular **dual-slot blocks** with crisp blue bore glow.
- **Today's gaps:** On `H10_23_c26.png` (parked), four blurry pale-grey horizontal smears stick out behind the dark recessed stern box like smudged chalk lines, with zero crisp blue glow inside the rectangular slots and no guide-vane separation. On cruise, `fx_ship.gd` forces circular core dots and tapered rocket cones onto flat rectangular slots.

**Thruster Direction:**
- **Recommended (Collimated Rectangular Ion Sheets + Computer-Timed Dual-Slot Retros):**
  - *Parked:* Zero external smudge streaks. Show only a clean, steady cool-blue emissive recess inside each rectangular nozzle bay, subtly divided by the 3 physical guide vanes.
  - *Cruise:* Pass nozzle `{w, h}` aspect from `_kit_nozzles` so the plume emits as a crisp, flat-topped **collimated blue-white rectangular ion sheet** (tight straight parallel edges that fade cleanly without floppy turbulence or orange soot), brighter at the inner vane throats with a subtle blue rim bounce on the stern shroud.
  - *Turn (RCS):* Razor-short, synchronized dual-slot cold-blue vernier bursts (`life: 0.6`, `spread: 3.0`) firing squarely out of the rectangular dual-slot retro housings, stopping dead with zero lingering smoke.
- **Alternative (Stepped Magnetic Compression Bars):** Same rectangular slot footprint, but with subtle rhythmic blue-white magnetic pinch bands inside the ion sheet that step smoothly with throttle level, giving capitals a heavy naval precision read at cam 170.

---

### 3.3 Ashfall Hullbreakers (`corsair`)

**Pictures inspected:**
- Deaths: `pc-out-2886cap` (`death_corsair__c26.png`, `death_corsair__c170.png`), `pc-out-2866r8close` (`d2866_C14s_23__c26.png` interior closeup), `pc-out-opus1399` (`c_boss` older reference).
- Thrusters: `pc-out-3020r5` (`C14s_23_c26.png` parked native pixels).
- **Missing pictures:** Capital `C19_51` (or `C16s_23`) timed hit-to-wreck sequence (`+0.1` to `+2.0 s`) at c26/c170; Hullbreaker cruise thrust and turning RCS at c26/c170.

**Today's Death vs Sunward Pilot & Gaps:**
- **Written look (`deaths_and_hits.md`, `faction_looks.json`):** Style `"patch"`, dirty scrap-iron combustion: asymmetrical ragged fuel pops, thick oily black smoke, welded hull patches tearing loose, and red-hot structural tethers/cables snapping as the hulk pulls apart.
- **Today's gaps:**
  1. **Flat caramel haze (rejected 2908 r4 look):** Because Hullbreakers uses `core.gd` `FLAME` with `soot := 0.0` (`core.gd:370`), `death_corsair__c26.png` shows a single blurry peach-orange cloud with zero dark soot structure, followed by one detached beige smoke puff floating off to the side.
  2. **Unreadable signature beats:** `_patch_tear` and `fx_death_beats._tether` exist in code, but the tether (`L * 0.002` thin line for 0.45 s) is invisible at cam 170 and barely registers at cam 26, and the patch plates read as generic noise rather than bolted scrap armor peeling off red-rust ribs (`d2866_C14s_23__c26.png`).
  3. **No seam-locked tell or uneven fuel-tank rhythm:** Missing from `PILOT.death_key`, so the split happens as one uniform round flash instead of an off-center dirty explosion.

**Death Direction:**
- **Recommended (Dirty Scrap-Fuel Breach + Heavy Soot + Glowing Snap Tethers):**
  - *Tell (-0.55 to 0.0 s):* Author `corsair_death` in `PILOT` reusing the Sunward `SEAM_TELL` shader with rougher, jagged hot-rust seam cracks plus 1-2 off-center popping rivet/patch blowouts (`_patch_tear` using `#3064` hull-painted scrap plates).
  - *Split (0.0 to +0.6 s):* Reuse Sunward's 2908 multi-lobe fire+soot shader, pushed **dirtier and more asymmetrical**: deeper ember-orange flames (`#d85a1c`), **much heavier rolling oily-black soot folds** (via `#3063` batched gas + blast shadows), and bursts of hot orange slag/grit sparks. Make `fx_death_beats._tether` 3x thicker (`L * 0.006`) with white-hot-to-cherry tension glow stretching between parting halves for `0.85 s` before snapping with a spark pop.
  - *Aftermath (+0.6 to +2.0 s):* Persistent dark oily smoke plumes curling out of the asymmetrical breech and uneven delayed bunker-fuel secondary pops on the drifting halves.
- **Alternative (Boiler-Barge Chain Cook-off):** Shift the main energy into a lopsided 3-beat cook-off (aft fuel drum -> midship patch blowout -> forward magazine flare) so Hullbreakers visibly tear apart from the weakest salvaged weld rather than center-mass.

**Today's Thrusters & Physical Geometry Gaps:**
- **Physical kit (`tools/blender/kits/hullbreakers/parts.py`):** **Mismatched bolted circular engine pods/bells** (deliberately different diameters and lengths, ringed with gimbal struts, cooling bands, ember inner walls, and aft plug cones); attitude thrusters are **splayed 4-bell thruster quads** clearly visible along the hull flanks (`C14s_23_c26.png`).
- **Today's gaps:** On `C14s_23_c26.png` (parked), the three mismatched stern bells emit the exact same uniform skinny wavy tan ribbon as Sunward (`V16_37`), ignoring the size mismatch between bells and showing zero soot, grit, or rough combustion character.

**Thruster Direction:**
- **Recommended (Mismatched Sputtering Bells + Dirty Grit + 4-Bell Quad Kicks):**
  - *Parked:* Zero long tail ribbons. Each bell carries an uneven, slightly flickering dirty-ember throat glow proportional to its own diameter (the biggest salvaged bell hottest, smaller outboard bells cooler/sputtering).
  - *Cruise:* Scale plume length, width, and jitter directly from each bell's individual `hp_eng` radius so mismatched bells visibly burn unevenly: hot rough amber-orange cores ringed by dark exhaust soot and intermittent trailing glowing grit sparks (low-budget dirty fuel look, clearly distinct from Sunward's disciplined forge cones).
  - *Turn (RCS):* Fire punchy, uneven bursts from the physical **4-bell splayed quad pods** (`sparks: 3`, `jitter: 0.35` in `thrust_profile.gd`), throwing tight amber-white flame kicks + brief soot puffs and hot slag flecks.
- **Alternative (Overburn Flare Kicks):** Keep steady cruise slightly leaner and smokier, then trigger a dramatic jagged orange-white overburn torch + spark shower specifically during the initial acceleration kick (`ign: 0.6`), visually selling the ramshackle booster feel at cam 170.

---

### 3.4 The Glasswrights (`ithar`)

**Pictures inspected:**
- Deaths: `pc-out-3064r1` (`I15_11` head & control at c26 and c170), `pc-out-2886cap` (`death_ithar__c26.png`, `death_ithar__c170.png`), `pc-out-2866r8close` (`d2866_I15_11__c26.png` interior closeup), `pc-out-3068r1` (`7_breakup__c26.png`).
- Thrusters: `pc-out-3020r5` (`I15_11_c26.png` parked native pixels).
- **Missing pictures:** Capital `I16_11` (Aperture Carrier) timed hit-to-wreck sequence (`+0.1` to `+2.0 s`) at c26/c170; Glasswright cruise thrust and trim-vane shimmer at c26/c170.

**Today's Death vs Sunward Pilot & Gaps:**
- **Written look (`deaths_and_hits.md`, `faction_looks.json`):** Style `"shatter"`, silent optical fracture: a racing hairline white crack web across the braided glass shell, a brief clean burst of stored violet-gold light with sharp spectral caustics, and jewel-like faceted hull shards drifting apart with **zero fire and zero smoke**.
- **Today's gaps:**
  1. **Invisible tell at cam 170 (`d3064_I15_11_stills__c170.png` panels 1-2):** The `glass_web` crack tell is far too thin/faint; the ship looks completely untouched right up until it quietly splits.
  2. **Silent, flat breakup with zero light payoff (`d3064_I15_11_stills__c170.png` panels 3-4, `death_ithar__c170.png`):** Because `PILOT.draw` skips chain blasts on Glasswrights and the split flash is overly damped, the ship separates with almost no readable stored-light flash or prismatic edge spill.
  3. **Muddy dark cut interiors (`d2866_I15_11__c26.png`, `d3064_I15_11_stills__c26.png`):** The broken cut ends show dark muddy grey-brown cavities and stretched amber/purple UV pixel blocks instead of luminous frosted pearl glass and internal crystalline lattice facets.

**Death Direction:**
- **Recommended (High-Contrast Hairline Fracture Web + Stored-Light Caustic Flash + Frosted Shards):**
  - *Tell (-0.5 to 0.0 s):* Boost `glass_web` in `PILOT.GLASS` into crisp, branching bright pearl-white hairline fracture lines racing visibly across the curved glass pods at both c26 and c170, paired with a quick dimming/overcharge pulse in the dichroic hull windows.
  - *Split (0.0 to +0.5 s):* Fire a razor-brief (`0.18 s`) high-contrast **stored-light flash** inside the split gap (pure cool white core with sharp faceted prismatic violet/cyan/gold caustic rays, zero round fog sphere, zero fire/smoke), casting a crisp cold prismatic `#3063` bounce light across the tumbling `#3064` hull-painted glass pods. Re-enable 2-3 small crisp crystalline sub-shatter glints along the fracture line (no smoky fireballs).
  - *Aftermath (+0.5 to +2.0 s):* Clean bright frosted-pearl cut faces with internal crystal glints catching `#3062`'s sky reflections, surrounded by a glittering cloud of tiny specular faceted glass splinters that catch starlight as they spin.
- **Alternative (Resonant Harmonic Collapse):** Two staged acoustic-glass chimes: the first crack freezes and turns the outer braided glass milky-white (stress crazing), then 0.25 s later the stored violet core flashes once and unzips the hull cleanly into long faceted prisms.

**Today's Thrusters & Physical Geometry Gaps:**
- **Physical kit (`tools/blender/kits/ithar/parts.py`, `rooms.py`, `stack.py`):** Stern **faceted glowing violet crystal optics (`gem`)** fed by hexagonal crystal drive resonators, with **NO rocket bells and NO flame exhaust nozzles**; attitude trim uses smooth optical vanes along the hull.
- **Today's gaps:** On `I15_11_c26.png` (parked), two generic fuzzy grey-lavender rocket exhaust tails (`RIBBON`) taper off the stern crystal rings like conventional engines. Nothing about the wake reads as light, refraction, or crystal optics.

**Thruster Direction:**
- **Recommended (Stern Crystal Optic Refraction Beam + Spectral Wake + Vane Glints):**
  - *Parked:* Zero trailing exhaust ribbon. Only the physical stern faceted violet crystal ring (`gem`) glowing with a quiet internal caustic shimmer and subtle light bounce on the braided ivory bezel.
  - *Cruise:* Replace the rocket `RIBBON` shader with a **collimated optical refraction mode**: a crisp bright violet-white lens focal point seated directly on the crystal face, projecting a clean translucent light shaft with thin prismatic edge fringes (subtle cyan/violet/gold spectral split) that fades smoothly into a delicate luminous wake (zero Mach shock diamonds, zero smoke, zero turbulent flame edge).
  - *Turn (RCS):* Honor `thrust_profile.gd` `"glint"` cleanly (`kind: 1`) by removing any cone-jet geometry and rendering tight, jewel-like **prismatic specular glints** sliding along the physical hull trim vanes (`hp_rcs_*`) as the ship turns.
- **Alternative (Focused Lens-Ring Interference Wake):** Emit subtle concentric violet-gold refractive light rings expanding cleanly aft behind the stern crystal optic during cruise, visually echoing an optical lens array rather than any jet stream.

---

### 3.5 Eclipse (`deathless`)

**Pictures inspected:**
- Deaths: `pc-out-2886cap` (`death_deathless__c26.png`, `death_deathless__c170.png`), `pc-out-2866r8close` (`d2866_D21_23__c26.png` interior closeup), `pc-out-opus1399` (`d_boss`, `d_harvester` older references).
- Thrusters: `pc-out-3020r5` (`D21_23_c26.png` parked native pixels).
- **Missing pictures:** Capital `D22_23` (The Unsetting Tomb-ark) timed hit-to-wreck sequence (`+0.1` to `+2.0 s`) at c26/c170; Eclipse cruise thrust and turning null-ripples at c26/c170.

**Today's Death vs Sunward Pilot & Gaps:**
- **Written look (`deaths_and_hits.md`, `faction_looks.json`):** Style `"peel"`, silent/hollow collapse: the trapped white-gold sun-core leaks out through the black-violet ring shades as a razor-sharp corona arc, the outer octagonal shade bands peel outward, and the core snaps inward into a dark void (**NO fire, NO smoke, NO bright white fog globe**).
- **Today's gaps:**
  1. **Critical `GUTTER` snowball bug:** `core.gd:198` maps `"peel"` to `GUTTER`, so `death_deathless__c26.png` and `death_deathless__c170.png` are dominated by **giant white-lavender ping-pong balls** at the split and on every secondary!
  2. **No visible white-gold trapped-core corona or dark implosion void:** `_implode` spawns tiny additive dots (`k == 18`) plus another white `GUTTER` sphere rather than an unmistakable black occultation disc ringed by a razor-thin white-gold/violet eclipse corona snapping inward.
  3. **Generic debris blobs instead of curved shade bands:** `d2866_D21_23__c26.png` shows untextured grey-tan blocks floating beside the violet-black ring wreck (PR #3083 fixes hull paint on fallback debris, but `_peel_band` still throws generic box shards rather than curved hull-painted shade ribs).

**Death Direction:**
- **Recommended (Trapped-Core Corona Arc + Inward Void Snap + Peeling Shade Bands):**
  - *Tell (-0.5 to 0.0 s):* Author `eclipse_death` in `PILOT`: the central slit-core and shade gaps (`D21_23_c26.png`) flare with a sharp, unsteady **pale white-gold corona leak** slicing through the dark-violet armor seams (zero fuzzy glow ball).
  - *Split (0.0 to +0.55 s):* Delete the `GUTTER` Gaussian blob completely. At split, render a crisp **eclipse occultation core**: an opaque jet-black contracting void disc framed by a razor-thin blazing white-gold-to-violet corona ring (`rim` only, zero filled bright center) that collapses rapidly inward (`0.35 s`) and extinguishes into darkness, while `#3064` hull-painted curved shade bands peel outward cleanly on radial vectors. Use `#3063`'s blast shadow slot as a brief negative-light darkening pulse on surrounding nebula/debris at collapse.
  - *Aftermath (+0.55 to +2.0 s):* Dead, cold violet-black ring segments drifting silently in darkness with only 1-2 guttering violet-white slit flickers dying inside the exposed core cage (zero smoke, zero fire).
- **Alternative (Total-Eclipse Ring Inversion):** On split, the corona flashes once as a razor-thin horizontal diamond-ring flare along the ship's equatorial ring plane before snapping to a black pinhole, giving an unmistakable astronomical silhouette at cam 170.

**Today's Thrusters & Physical Geometry Gaps:**
- **Physical kit (`tools/blender/kits/eclipse/parts.py`):** Faceted octagonal ribbed engine drums with a **short wide bell, thick rolled lip, and a thin pale-violet corona ring around a BLACK shade disc set back** inside the drum; attitude thrusters are **chamfered blocks with 3 slot nozzles**.
- **Today's gaps:** On `D21_23_c26.png` (parked), `fx_ship.gd` paints a **warm fuzzy tan-yellow circular glow blob right over the mouth of the octagonal drums** (completely erasing the black shade disc!) and drags three blurry pale-grey rocket streaks out the back. This is the single biggest direct contradiction between a ship's Blender kit and its runtime FX.

**Thruster Direction:**
- **Recommended (Annular Corona Ring Around Black Disc + Dark-Centered Null Wake):**
  - *Parked:* Zero fuzzy mouth dot and zero rocket tail. Preserve the Blender kit's **black recessed shade disc** completely unobstructed, surrounded ONLY by a crisp, razor-thin pale-violet annular corona ring seated tightly inside the octagonal rolled lip.
  - *Cruise:* Emit a **hollow dark-centered annular wake** (`ring` cross-section in the plume shader, dark in the core, pale violet-indigo along the outer sheath) streaming straight off the drum perimeter, with zero Mach diamonds, zero bright center core, and zero warm tint.
  - *Turn (RCS):* Replace the 2042 cone jet with crisp, silent **cold-violet null ripples** (`thrust_profile.gd` `"ripple"`, `kind: 3`) expanding as tight dark-centered violet wave arcs directly out of the 3-slot chamfered attitude blocks.
- **Alternative (Occulted Shadow-Beam Drive):** Same crisp annular violet corona at the drum lip, projecting a faint dark-violet shadow-ribbon wake with razor-sharp thin violet edge filaments that ripple only during acceleration changes.

---

### 3.6 The Chorus (`chorus`)

**Pictures inspected:**
- Deaths: `pc-out-2886cap` (`death_chorus__c26.png`, `death_chorus__c170.png` on `main`, `B21_11`), `pc-out-3019r7` (`after/moments/chorus_capital_split_death_t06__c26.png`, `chorus_capital_death__c26.png` on PR #3045, `B16_23`).
- Thrusters: `pc-out-3020r5` (`B20_11_c26.png` parked native pixels).
- **Missing pictures:** Chorus `B16_23` (or `B22_11`) full timed sequence (`+0.1, +0.3, +0.6, +1.2, +2.0 s`) at BOTH c26 and c170 on PR #3045 base; Chorus cruise thrust and siphon turns at c26/c170.

**Today's Death vs Sunward Pilot & Gaps (Strict R506 + R542 Compliance):**
- **Written look (`deaths_and_hits.md`, R506 CH-DEATH-C, narrowed by R542 Dec 3):** Organic transverse rupture across the chitinous carapace: **crimson-umber torn tissue, dark chitin/gristle fragments, wet spanning sinew strands, and murky olive-amber ichor** (**NO white or cream bone, NO bright green-yellow or lime ichor, NO orange fire, NO mechanical smoke**).
- **Today's gaps:**
  1. **On `main` (`death_chorus__c26/c170.png`):** Bright yellow-green dots (`SPRITE k==20`) still scatter around the dying hull, directly violating Ryan's Dec 3 R542 rule.
  2. **On PR #3045 (`chorus_capital_split_death_t06__c26.png`):** PR #3045 cleans up the white bone and lime balls nicely and gives rich dark crimson-umber flesh and dark chitin chunks (`#3019` runs 6-8), **but** at +0.6 s the rupture reads slightly dry and quiet: the murky olive-amber ichor mist and spanning sinew strands barely separate against space at c170, there is no pre-split sac pressurization/carapace seam tell, and the transverse cut line across the dorsal carapace bands still looks slightly planar.

**Death Direction:**
- **Recommended (Build on PR #3045: Pressurized Seam Rupture + Murky Ichor Jets + Wet Spanning Sinew):**
  - *Tell (-0.5 to 0.0 s):* Author `chorus_death` in `PILOT`: dark crimson-umber seam swelling pulsing along a jagged inter-plate carapace groove (matching chitin band contours, zero fire/electric flash), with 2-3 small pressurized murky olive-amber seepage bursts from flank pores before rupture.
  - *Split (0.0 to +0.6 s):* Keep PR #3045's dark chitin and crimson-umber torn-flesh core (zero white bone, zero lime green), and layer `#3063` batched gas as **dense, short-range murky olive-amber / dark-ochre ichor mist and directional pressure jets** erupting out of the jagged gap, plus specular wet crimson-umber **spanning sinew strands** (3-5 organic ribbons with glossy wet-flesh sheen catching `#3062` lighting) that stretch between the separating halves and snap cleanly around `+0.9 s`.
  - *Aftermath (+0.6 to +2.0 s):* Slow-curling dark amber-umber pressurized vapor venting from the torn cavity, tumbling `#3064` chitinous plate chunks and dark fibrous gristle (strictly dark muted values, zero bright yellow-green).
- **Alternative (Sac-Burst Deflation):** Trigger one slightly earlier dorsal brood-sac rupture (`-0.25 s`) that sprays a short directional fan of murky olive-amber ichor mist before the main carapace splits along its ring seam, giving capitals (`B16_23`) a stronger silhouette tell at cam 170.

**Today's Thrusters & Physical Geometry Gaps:**
- **Physical kit (`tools/blender/kits/chorus/parts.py`):** Muscular **pulse vents** grown into the stern hull (radial folds, contracting sphincter ring, dark funnel throat with deep bile glow) flanked by trailing fleshy tail fins/veils (`B20_11_c26.png`); attitude thrusters are **puckered muscular siphons** set on flesh collars along the flanks.
- **Today's gaps:**
  1. **Direct R542 palette clash (`B20_11_c26.png`, `thrust_profile.gd:37, 68`):** Parked `B20_11` shoots **two razor-thin straight neon yellow-green lines** straight through the middle of its translucent fleshy tail fins!
  2. **Mechanical straight ribbon geometry:** The straight `RIBBON` cuts right across the organic tail fins instead of pulsing organically out of the recessed muscular sphincter throat.
  3. **Missing recoil siphons:** `fx_ship.gd:_rcs` explicitly skips `chorus`.

**Thruster Direction:**
- **Recommended (Contractile Muscular Vent Pulses + Dark Olive-Amber Expulsion + Siphon Puffs):**
  - *Palette fix first:* Shift Chorus drive/thruster palette in `faction_looks.json` and `thrust_profile.gd:37, 68` away from neon yellow-green (`0.72, 0.95, 0.3` / `0.92, 1.0, 0.68`) to **deep murky olive-amber and warm dark ochre** (honoring R542 across the whole ship).
  - *Parked:* Zero straight laser-thin ribbon slicing through the tail fins. Only a slow, breathing dim amber-olive bioluminescent glow deep inside the recessed muscular vent funnel, gently warming the inner base of the tail fins.
  - *Cruise:* Replace the stiff straight ribbon with **rhythmic peristaltic pulse expulsions** (`~1.4 Hz` organic cadence): short, billowing dark olive-amber vapor rings/plumes pushed cleanly out past the tail-fin tips (clearing the fin geometry rather than slicing through it), feeding a faint organic shimmer into `#3063`'s nebula wake.
  - *Turn (RCS + Recoil):* Fire soft, short-lived dark olive-amber bioluminescent **siphon puffs** directly from the puckered flank muscle siphons (unified across both turns and recoil; zero sharp white cones).
- **Alternative (Ciliary Veil Shimmer + Deep Vent Swell):** Keep the expulsion plume ultra-short behind the sphincter throat and put the visual cruise cue into a soft warm-amber bioluminescent ripple traveling backward along the trailing tail veils/filaments synced to thrust.

---

## 4. Build Order, Dependencies, and Open PR Overlap Matrix

### 4.1 Hard Prerequisites (Must Merge Before Starting New Builds)
1. **PR #3085 (Issue #3063 - FX director, batched gas, blast shadows, nebula wake):** Provides the shared batched gas pool, light-slot budget, blast shadows, and nebula-wake hooks that both upgraded deaths and upgraded thrusters depend on.
2. **PR #3083 (Issue #3064 - death debris wears ship's own hull):** Owns `layers/debris.gd`, `fx_fragments.gd`, and the debris section of `fx_death.gd`. All five faction death upgrades rely on hull-painted debris directly.
3. **PR #3089 (Issue #3062 - landmark lighting, real sky reflections, post effects):** Changes global bloom, reflection response, and shadow atlas sharing (`look.gd`). Tuning emissive plumes, Glasswright caustics, and Eclipse darkness before #3062 lands would require retuning.
4. **PR #3073 (Issue #3066 - gentle curved turns, capitals level):** Directly edits `godot/render/ship_view.gd` (`_glide_thrusters` and motion code). Thruster/RCS builds MUST start after #3073 (and #3084/#3067) land.
5. **Adjacent active PRs touching the same files:**
   - **PR #3045 (Issue #3019 runs 6-8, Chorus wound):** Touches `fx_hull.gd`, `layers/rupture.gd`, `layers/scorch.gd`, `layers/debris.gd`, `fx_death.gd`. Chorus death work MUST base on #3045.
   - **PR #3091 (Issue #3061, shield cage):** Touches `fx_ship.gd` shield sections. Base thruster edits in `fx_ship.gd` after #3091 (or keep hunks strictly inside engine/trail/RCS sections).
   - **PR #2969 (Issue #2966, Sunward wreck insides) & PR #3051 (Issue #3047, Sunward scorch embers):** Touch `fx_death.gd`, `fx.gd`, `fx_hull.gd`, `layers/scorch.gd`.
6. **Concept-sheet and R547 gate:** Before any Codex shader/atlas bake for a faction, generate one short concept sheet showing Recommended vs Alternative for Ryan's pick, and show Ryan final cam 26 + cam 170 stills before any atlas rebake (R547).

### 4.2 Recommended Staged Build Order

#### Track 1: Deaths (Shared Core Fix -> Pilot -> Remaining 4 Factions)
| Stage | Job | Scope | Key Files Touched |
| :--- | :--- | :--- | :--- |
| **D0** | **Shared Death Layer Cleanup** | Remove `GUTTER` white snowball mapping in `core.gd`; widen `PILOT.death_key` routing for all 6 factions; route late `PLUME.puff` cooling smoke into `#3063` batched gas (also finishes Sunward +1.2 s soot polish). | `godot/fx/layers/core.gd`, `godot/fx/layers/pilot.gd`, `godot/fx/fx_death.gd`, `godot/fx/atlases/layer_pilots/registry.json` |
| **D1 (Pilot)** | **Meridian Directorate Death** | Prove non-fire authored death on `H10_23`: ice-blue `SEAM_TELL`, tight gap capacitor flash, branching busbar arcs, cool ozone mist, cold bounce light over `#3064` slabs. | `godot/fx/layers/pilot.gd`, `godot/fx/fx_death.gd`, `godot/fx/faction_looks.json`, `godot/fx/data/death_table.json`, `godot/fx/atlases/layer_pilots/` |
| **D2** | **Eclipse Death** | Built right off D0's `GUTTER` removal on `D21_23`/`D22_23`: white-gold trapped-core corona arc, black-centered occultation void snap, `#3063` darkening pulse, hull-painted curved shade-band peel. | `godot/fx/layers/core.gd`, `godot/fx/layers/pilot.gd`, `godot/fx/fx_death.gd`, `godot/fx/fx_death_beats.gd`, `godot/fx/faction_looks.json`, `godot/fx/data/death_table.json` |
| **D3** | **Ashfall Hullbreakers Death** | Reuse Sunward 2908 fire+soot shader on `C19_51`/`C14s_23` with heavier oily black soot, asymmetrical fuel pops, `#3064` hull-painted `_patch_tear`, thicker white-to-cherry glowing `_tether`. | `godot/fx/layers/pilot.gd`, `godot/fx/fx_death.gd`, `godot/fx/fx_death_beats.gd`, `godot/fx/faction_looks.json`, `godot/fx/data/death_table.json` |
| **D4** | **The Glasswrights Death** | Upgrade existing `PILOT.GLASS` on `I16_11`/`I15_11`: stronger cam-170 `glass_web` tell, crisp brief stored-light caustic flash + sub-shatter glints, clean frosted-pearl cut edge look, specular splinter cloud. | `godot/fx/layers/pilot.gd`, `godot/fx/layers/core.gd`, `godot/fx/fx_death.gd`, `godot/fx/fx_hull.gd` (cut-edge finish), `godot/fx/faction_looks.json` |
| **D5** | **The Chorus Death** | Layer on PR #3045 (`B16_23`/`B22_11`, strict R506 + R542): dark crimson-umber seam-swell tell, murky olive-amber `#3063` ichor jets, glossy wet spanning sinew strands, zero bright lime dots. | `godot/fx/layers/pilot.gd`, `godot/fx/layers/rupture.gd`, `godot/fx/fx_death.gd`, `godot/fx/fx_death_beats.gd`, `godot/fx/faction_looks.json`, `godot/fx/data/death_table.json` |

#### Track 2: Thrusters & RCS (Shared Nozzle Contract + Sunward Pilot -> Remaining 5 Factions)
| Stage | Job | Scope | Key Files Touched |
| :--- | :--- | :--- | :--- |
| **T0 + T1 (Pilot)** | **Nozzle-Geometry Contract + Sunward Thrusters** | Extend `_kit_nozzles` to preserve nozzle shape/aspect (`circle`, `rect` w/h, `ring`, `optic`, `vent`) and throat recess; kill parked `IDLE_GLOW` ribbon tails & detached fallback dots; unify movement RCS (`ship_view.gd`) and recoil RCS (`fx_ship.gd:_rcs`); deliver Sunward forged coal-bed bells + tight twin-bore RCS (`V16_37`/`V17_37`). | `godot/fx/fx_hull.gd`, `godot/fx/fx_ship.gd`, `godot/fx/fx_shaders.gd`, `godot/fx/thrust_profile.gd`, `godot/render/ship_view.gd`, `godot/fx/test/main_plume_kit_check.gd`, `godot/render/test/parked_thrusters_check.gd` |
| **T2** | **Meridian + Eclipse Thrusters** | Prove the two sharpest non-circular hard-surface contracts: Meridian rectangular `w x h` blue-white ion sheets + dual-slot retros (`H10_23`); Eclipse black-disc annular violet corona ring + dark-centered null wake + 3-slot null ripples (`D21_23`/`D22_23`). | `godot/fx/fx_ship.gd`, `godot/fx/fx_shaders.gd`, `godot/fx/thrust_profile.gd`, `godot/fx/faction_looks.json`, `godot/render/ship_view.gd` |
| **T3** | **Glasswrights + Hullbreakers + Chorus Thrusters** | Glasswright stern crystal optic refraction beam + vane glints (`I15_11`/`I16_11`); Hullbreaker per-bell mismatched dirty plumes + grit + 4-bell quad RCS (`C14s_23`/`C19_51`); Chorus R542 palette fix (murky olive-amber, no neon lime) + contractile pulse vents clearing tail fins + flank siphon puffs (`B20_11`/`B16_23`). | `godot/fx/fx_ship.gd`, `godot/fx/fx_shaders.gd`, `godot/fx/thrust_profile.gd`, `godot/fx/faction_looks.json`, `godot/render/ship_view.gd` |

### 4.3 Open PR File Overlap Check

| File | Needed By | Overlapping Open PRs | Safe Action |
| :--- | :--- | :--- | :--- |
| `godot/fx/fx.gd` | D0 (light/gas hooks) | **PR #3085 (#3063)**, **PR #3083 (#3064)**, PR #2969 (#2966) | Land #3085 and #3083 first; avoid touching `fx.gd` until both merge. |
| `godot/fx/fx_death.gd` | D0-D5 | **PR #3083 (#3064)**, PR #3045 (#3019), PR #2969 (#2966) | Base D0/D1 on #3083; base D5 (Chorus) on #3045. |
| `godot/fx/layers/debris.gd` | D1-D5 (read/tune) | **PR #3083 (#3064)**, PR #3045 (#3019) | Do not edit until #3083 merges; reuse its hull-finish pipeline as-is. |
| `godot/fx/layers/pilot.gd` | D0-D5 | **PR #3083 (#3064)** (minor cleanup) | Wait for #3083 merge so `cache_fallback_finish` removal is in `main`. |
| `godot/fx/layers/core.gd` | D0, D2, D4 | None of #3085/#3083/#3089/#3073 | Clean entry point right after #3085/#3083. |
| `godot/fx/fx_damage_plume.gd` | D0, D1, D3, D5 | **PR #3085 (#3063)** | Wait for #3085 batched-gas interface to land. |
| `godot/render/ship_view.gd` | T0-T3 (`_glide_thrusters`, `build_rcs_jet`, fallback dots) | **PR #3073 (#3066)**, PR #3084 (#3067), PR #2968 (#2964) | **Hard merge barrier:** start T0 only after #3073 (and #3084) merge. |
| `godot/fx/fx_ship.gd` | T0-T3 (engines, trails, `_rcs`) | PR #3091 (#3061, shield cage) | Base T0 on #3091 (or isolate edits strictly to engine/trail/RCS blocks). |
| `godot/fx/fx_hull.gd` | D4 (cut edge), T0 (`_kit_nozzles`) | PR #3045 (#3019), PR #3051 (#3047) | Keep `_kit_nozzles` edits separate from scorch/rupture hunks, or base after #3045/#3051. |
| `godot/render/look.gd` & `look_bench.gd` | Indirect (bloom/SSR/shadows) + capture rows | **PR #3089 (#3062)** | Merge #3089 before final visual tuning and R547 stills. |

---

## 5. Missing Pictures and Exact PC `look_bench` Capture Rows

### What Pictures Do NOT Exist Today
1. **Timed capital hit-to-wreck stills (`+0.1, +0.3, +0.6, +1.2, +2.0 s`) at BOTH cams `170` and `26`:**
   - **Sunward (`V17_37`):** Exists up to `+1.2 s` (`pc-out-2908r11`), missing `+2.0 s` cooling wreck.
   - **Meridian (`H10_23`):** **No picture exists.** `pc-out-3064r1` captured old hull `H9_23` (no timed timestamps), and `pc-out-2886cap` only has a single 4-panel strip on older lighting.
   - **Hullbreakers (`C19_51` / `C14s_23`):** **No timed sequence exists** (only `pc-out-2886cap` single strip and `d2866` interior still).
   - **Glasswrights (`I16_11`):** **No capital death picture exists** (`pc-out-3064r1` captured cruiser `I15_11` only, without `+0.1..+2.0 s` grid).
   - **Eclipse (`D22_23` / `D21_23`):** **No timed sequence exists** (only `pc-out-2886cap` single strip and `d2866` interior still).
   - **Chorus (`B16_23` / `B22_11`):** **No full `+0.1..+2.0 s` cam 170 + cam 26 sequence exists** (`pc-out-3019r7` only captured c26/c60 at `+0.6 s` and final wreck; `pc-out-2886cap` is pre-PR #3045 on `main`).
2. **Thrusters (`cruise`, `turn`, `parked`) at BOTH cams `170` and `26`:**
   - **Parked at c26:** Exists for all 6 factions in `pc-out-3020r5/pilots/*_c26.png` (`V16_37`, `H10_23`, `C14s_23`, `D21_23`, `I15_11`, `B20_11`), but **no parked capital shots** for `V17_37`, `C19_51`, `I16_11`, `D22_23`, `B16_23` and **no parked + cruise + turn comparison sheet**.
   - **Cruise (straight full burn) and Turn (mid-turn RCS firing):** **NO pictures exist** for Meridian, Hullbreakers, Glasswrights, Eclipse, or Chorus at either cam 26 or cam 170 (only Sunward `V16_37` turn stills exist in `pc-out-3066r1`, and Sunward has no isolated straight cruise close-up).

### Exact `look_bench` Rows for the PC to Capture

Capture all rows on the post-#3062/#3063/#3064/#3066 baseline (and Chorus rows after #3045) using standard player lighting defaults (`deep` or `nebula` sky, zero debug overlays). Every row captures **both cam `170` and cam `26`**.

#### A. Death Hit-to-Wreck Rows (Moments: `+0.1 s`, `+0.3 s`, `+0.6 s`, `+1.2 s`, `+2.0 s`; Cams: `170`, `26`)

| Row ID | Faction | Ship Code | Moments (after split / kill hit) | Cams | What It Checks |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `d3116_voidsworn_cap` | Sunward Crusade | `V17_37` | `+0.1, +0.3, +0.6, +1.2, +2.0 s` | `170, 26` | Pilot benchmark + `+2.0 s` cooling soot check |
| `d3116_hegemony_cap` | Meridian Directorate | `H10_23` | `+0.1, +0.3, +0.6, +1.2, +2.0 s` | `170, 26` | Baseline before/after killing `GUTTER` snowball on clean capital |
| `d3116_corsair_cap` | Ashfall Hullbreakers | `C19_51` | `+0.1, +0.3, +0.6, +1.2, +2.0 s` | `170, 26` | Fire+soot contrast, patch tear, glowing snap tethers |
| `d3116_ithar_cap` | The Glasswrights | `I16_11` | `+0.1, +0.3, +0.6, +1.2, +2.0 s` | `170, 26` | Cam-170 fracture web tell, stored-light flash, frosted cut edges |
| `d3116_deathless_cap` | Eclipse | `D22_23` | `+0.1, +0.3, +0.6, +1.2, +2.0 s` | `170, 26` | White-gold corona arc, dark implosion void, peeling shade bands |
| `d3116_chorus_cap` | The Chorus | `B16_23` | `+0.1, +0.3, +0.6, +1.2, +2.0 s` | `170, 26` | R506 + R542 compliance, murky olive-amber ichor jets, spanning sinew |

*(Optional cruiser cross-check pair if bandwidth allows: `V16_37`, `C14s_23`, `I15_11`, `D21_23`, `B20_11` at `+0.3, +0.6, +1.2 s`.)*

#### B. Thruster and RCS Rows (Moments: `cruise`, `turn`, `parked`; Cams: `170`, `26`)

| Row ID | Faction | Ship Code | Moments | Cams | What It Checks |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `t3116_voidsworn` | Sunward Crusade | `V16_37` | `cruise, turn, parked` | `170, 26` | Recessed ember bells, no mouth dot/idle tail, twin-bore RCS |
| `t3116_hegemony` | Meridian Directorate | `H10_23` | `cruise, turn, parked` | `170, 26` | Rectangular `w x h` blue-white ion sheets, dual-slot retro pulses |
| `t3116_corsair` | Ashfall Hullbreakers | `C14s_23` | `cruise, turn, parked` | `170, 26` | Mismatched per-bell soot/grit plumes, 4-bell splayed quad RCS |
| `t3116_ithar` | The Glasswrights | `I15_11` | `cruise, turn, parked` | `170, 26` | Stern crystal optic refraction wake (no rocket tail), vane prism glints |
| `t3116_deathless` | Eclipse | `D21_23` | `cruise, turn, parked` | `170, 26` | Black shade disc + thin violet corona ring, hollow null wake, 3-slot ripples |
| `t3116_chorus` | The Chorus | `B20_11` | `cruise, turn, parked` | `170, 26` | Murky olive-amber pulse vents clearing tail fins (no neon lime), siphon turns |
