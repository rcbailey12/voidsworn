# Ship cohesion standard and six-faction audit (issue 3966, R588)

Written by Claude (opus seat) on the Board's dispatch, Dec 15 2026, from main `633ec601a`. Docs only: no game code, kit,
sheet or Blender run changed. The binding short form is RULEBOOK 5.19 (`.claude/rules/ships.md`) and
`docs/playbooks/ships.md` section 11. This file is the long reference behind them, the evidence for each rule, and a
static audit of what still falls short, ending in one prioritized cleanup list. Where this file and the rulebook disagree,
the rulebook wins.

Ryan, Dec 14 2026 (issue 3966): "Rather than continuing to patch individual ships or single parts in isolation, unify all
of those learnings into one global design system and modeling standard that respects each faction's unique identity while
enforcing shared craft principles everywhere".

## 1. What the final bakes taught

Six faction jobs between Dec 12 and Dec 15 fixed the same four kinds of fault, each in its own faction language:

| Fault | Where it showed | What fixed it |
|---|---|---|
| A part sitting on the hull instead of growing from it | Chorus C13 and C14 collar rings and mud patch (#3956); Glasswright hangar clutter and floating teardrops on GA1 (#3957) | Move the host surface first, then let the surface pass treat it as body |
| A weapon on a stilt or a separate cap | Hullbreaker A17 neck turrets on box stilts (#3954); Eclipse E11 round drums (#3830); Meridian H9E bow block (#3955) | A seat or channel that rises out of, or runs through, the hull |
| A fitting or strand that ignores the surface | Meridian H10 and O2 cheek boxes with a fixed side normal on a tapering band (#3955); Glasswright ribbons cut blunt and lattice wires broken round vents (#3957, #3972) | Local surface point and normal; strands end into a host; fine pattern as baked relief |
| A flat single-note light | Sunward radiators, vents, caps and bustles (#3953); Hullbreaker running lights as stickers (#3954); Glasswright drive as a flat octagon (#3957) | Recess, frame and a graded bake, or faceted geometry |

A fifth lesson came from Meridian O3 (#3864): a face lying exactly on another face bakes black on CPU and open on
OptiX, so the same sheet gave two different detail scores. That is a cohesion fault too, and it only shows after a bake.

## 2. The standard

### 2.1 Whole silhouette, never part by part

Review starts from the whole ship. Walk the nine blob-sweep cells (bow, midship, stern from top, side and below) and say
for each join how the armour, the frames, the ribs or ribbons and the outer skin carry through it. A part that reads as
placed on top fails even when every check passes. This is Ryan's bar line 7 ("everything needs to be part of one
model... it all has to be cohesive, not faked with paint", R558) applied to joins.

### 2.2 The four joins

| Join | Rule | Faction forms that pass | Never |
|---|---|---|---|
| Grown | Sculpt the host surface into the organ, vent, fold or root before the surface pass | Chorus swell before `grow()` (`swell_hull()`, `swell_mouths()`, `grow_relax()`, #3956); Glasswright knot grown out of a ribbon (#3957); Eclipse grown lens-section root webs (#3830 E15) | Collar ring, seam patch, stacked disc, skin snapshot over a finished surface; a room showing through the skin |
| Seated | A seat at least as wide as it is tall that rises from the deck or flank | Hullbreaker plated shoulder housing plus stepped iron barbette with base plate and collar (#3954); Eclipse EW-1 apron or teardrop barbette (#3830); Glasswright fluted pearl cowl over twin prongs on a circular turning waist (#3957, #3972) | Bare box stilt, post, round drum, stepped plinth on a neck |
| Spinal | The hull loft runs to the bow face; the trench or bore is cut into it, fed by the ship's own lines and framed by the hull at the mouth | Meridian H9E canyon closing into the open ion trench under a lintel flush with the ridge, fed by bus bars and trunks (#3955); Glasswright fore lance rolled out of the bow ribbon (R1B, Dec 5) | Separate bow block, cap or pod that stops the hull lines |
| Surface | Fittings take position and normal from the surface at their point; strands end into a host; fine repeating pattern is baked relief | Meridian `surf()` on tapering bands (#3955); machined plates standing on a toe (#3864); Glasswright ribbons tapering into the bow ring and wrapping the stern (#3957); baked `gw_mosaic` leading (#3972) | Fixed axis normal on a tapering face; coincident faces; blunt ribbon ends; 3D lattice wires that gap round vents and tapers |

### 2.3 The light bar

Every light in every faction (engine throat, vent, radiator, window, running light, lens, gem, weapon tip, bile slit) has:

1. **Recess.** It sits below the skin in a housing with a lip or wall.
2. **Frame.** Louvres, a cage, mullions, a ring or a lip cross or surround it.
3. **Grade.** It bakes as a ramp from dark edges to a hot core through the faction's engine glow map (`ENGINE_GLOW`
   `extra_zones`), or its geometry is faceted into several tones. Peaks stay under the 0.8 glow line.

Slats and bars scale with their pitch, and no fin, slat or bar passes through a cap. The working references:

| Faction | Reference light | Values |
|---|---|---|
| Sunward | Furnace bed under dark forged iron (#3953, `kits/voidsworn/stack.py`, `parts.py`) | Charred black at the walls, cherry, ember, molten amber core; peak 0.68; crown bed 0.022 under the bars; fins stop 0.015 under a swept cap; slats over any fin gap over 0.26; vent blades pitched 0.26 at about 60 percent cover |
| Hullbreakers | Recessed caged salvage lamp (#3954, `kits/hullbreakers/identity.py` `recessed_running_lamp`, `stack.py` `LENS`) | Small amber-red core grading through deep red to a near-black rim under the bezel; peak 0.72; two upright bars and a cross rib, ends buried in the collar lip; a lens ray may stop on its own cage at most 40 percent |
| Meridian | Blue line strips and retro thruster linings through the map (`kits/hegemony/stack.py` `ENGINE_GLOW`) | Throat ramp that cools toward deep blue, never warm |
| Eclipse | Corona, core and lens all through the map (`kits/eclipse/stack.py` `ENGINE_GLOW`) | Faceted reactor seam heat: cool face centres, hot boundaries (R289) |
| Glasswrights | Faceted amber hearts, cut prism tips, recessed ringed drive (#3957, #3972) | Several tones from facet geometry; the flat material only carries the colour |
| Chorus | Bile kept to sac windows and deep in vents (R341), maw dimmed (issue 1291) | Recessed by placement; no map grade yet (audit item 6) |

### 2.4 The pre-bake preview

A bake keeps every geometry defect exactly, and a defect found after a Colab bake costs another bake. So before any
Colab review or final bake, the job posts unbaked CPU Cycles close renders of every join and light it touched, before and
after at the same camera, sheets at most 720 px tall plus native 1:1 crops (the #3955 and #3956 method), and answers the
nine-line list in playbook section 11 item 8. The R547 final views stay the last gate; the preview makes sure they show a
finished ship.

## 3. Evidence by faction

| Faction | Issue and PR | Ships | Where the fix lives | Proof folder |
|---|---|---|---|---|
| Sunward | #3953, PR 3963 | S8, S9O, S10, S11, V17, V18, SF3, SB4 | Kit: `kits/voidsworn/stack.py`, `parts.py` | `contrib/opus/tools/issue-3953/` (45 sheets; `glow_report.py` shows 0 flat vent or tip lights on all 8 bakes, S8 had 13 before) |
| Hullbreakers | #3954, PR 3962 | A16 to A20, KF1, KB1CC | Kit: `kits/hullbreakers/stack.py`, `identity.py`, `identity_selftest.py`; sheet `corsair_A17.py` | `contrib/opus/tools/issue-3954/` |
| Meridian | #3955, PR 3958; #3864, PRs 3871 and 3933 | H9E, H10, O2; O3 | Sheets only (R584): `hegemony_H9E.py`, `hegemony_H10.py`, `hegemony_O2.py`, `hegemony_O3.py` | `contrib/opus/tools/issue-3955/` |
| Chorus | #3956, PR 3959 | C13 (B20_11), C14 (B22_11), C10 (B16_23) | Sheets only (R584): `chorus_C13.py`, `chorus_C14.py`, `chorus_C10.py` | `contrib/opus/tools/issue-3956/` |
| Glasswrights | #3957, PR 3960; #3972, PR 3974 | CD5, GA1, GL1, GS1, GV2; GP1, GW4 | Kit `kits/ithar/` plus the seven sheets | `contrib/codex/tools/issue-3957/`, `contrib/codex/tools/issue-3972/` |
| Eclipse | #3830, PR 3838; #3820 open | E15, E11, E13, E13 sentinel; E12 pending | Sheets: `deathless_E15.py`, `deathless_E11.py`, `deathless_E13.py` | PR 3838 body and Neon r1 notes |

## 4. Six-faction static audit

**Method.** Read at main `633ec601a`: the six faction kits under `tools/blender/kits/`, the build sheets under
`tools/blender/build_sheets/ships/`, `godot/assets/ships/manifest.json` (49 rows), `docs/ship_pipeline/FLEET.md`,
`godot/render/squadron_wing.gd` and the station kit. Static only: no render, bake or Blender run. Each item below is a
risk to confirm with the section 2.4 preview, not a verdict on how the ship looks.

| Faction | Rows in the manifest | Joins | Lights | Status |
|---|---|---|---|---|
| Sunward | V14_23, V15_37, V16_37, V17_37, V18_51, V1b_r_23, SF3, SB4 | Clean after #3953 | Clean: every light through the furnace map (`voidsworn/stack.py` line 738); 0 flat vent or tip on all 8 bakes | Meets the standard |
| Hullbreakers | C13s_23, C14s_23, C15s_23, C16s_23, C19_51, KF1, KB1CC | A17 fixed; A18 T1 and A20 T1, T2 are plain box barbettes (item 7) | Ships through the map (`SHIP_GLOW`, line 612); craft keep flat `p3_light` on purpose (line 607, item 5) | Mostly meets |
| Meridian | H7_23, H8_23, H9_23, H10_23, H4_11, O1_37, O2_37, O3_11, HF1D, HB1, S1_51, S2_23 | H9E, H10, O2 fixed; fixed side normals at a varying beam remain on H7 and the O2 hatches (item 8) | Blue line and linings through the map; lenses (`hlens`) and window slits (`hwin`) still flat (`hegemony/stack.py` line 382, item 3) | Partly meets |
| Chorus | B16_23, B19_11, B20_11, B21_11, B22_11, B23_51, CS1BA2 | C13, C14 swollen before `grow()`; C10, C11, C12 not given that method (item 6) | All flat materials (`chorus/stack.py` line 60), recessed by placement only (item 6) | Partly meets |
| Glasswrights | I8_37, I11_37, I14_23, I15_11, I16_11, GV2, GW4 | All seven on R5 after #3957 and #3972 | No map path: every light is one flat material (`ithar/stack.py` line 721, `glow_material` line 1048); tones come from facet geometry only (item 4) | Meets on the seven R5 ships; long-term weapon language owed (item 9) |
| Eclipse | D9_23, D20_23, D21_23, D22_23, E15, d_scythe_s, d_jackal_h, d_harvester_t | E11, E15 fixed; E12 and d_harvester_t still on two-step saddles (item 1) | Clean: corona, core and lens through the map (`eclipse/stack.py` line 574) | Partly meets |

## 5. One cleanup list (post-playtest, in order)

Each item names its route. Kit fixes reach every ship of the faction and make all its bakes stale (`tools/colab/stale_bakes.py`);
sheet-only fixes keep the other bakes current (R584). Every look change still needs the preview (2.4), Ryan's final views
(R547) and his OK before any final bake.

### P1: known faults a player can see

1. **Eclipse E12 (D21_23) and d_harvester_t seats and stale weapon notes (#3820, open, post-playtest hold).** E11's round
   drums are already EW-1 teardrop barbettes (PR 3838, `deathless_E11.py` lines 173 to 228), so #3820 item 1 is done and
   its brief should say so. What remains: the two-step hexagonal saddles under T1 and T2 (`deathless_E12.py` lines 664 to
   676, plinth plus stepped deck 0.56 tall on a spine about 0.35 wide) and the turreted variant's arc, which need the
   EW-1 apron; and the pre-EW-1 `note=` text that still prints into the feature tables: E11 line 340 ("a fan of five needle
   rails"), E12 lines 677, 681 and 686 ("twin rail pairs through a crescent shade", "a crown of electrode horns", "green
   sight slits", which also breaks the all-violet rule), plus E13 and the `K.change` lines #3820 lists. Route: sheet only
   (`deathless_E12.py`, notes in E11 to E13). Rebakes: D21_23 and d_harvester_t; E11 and E13 only if notes change baked
   inputs (they do not change geometry).
2. **`station_T2.glb` carries `r209_sheet = corsair_A17` metadata (reported by the Board).** The station glb is not in git,
   so this audit could not read it. The likely route: `tools/blender/kits/hegemony_station/production.py`
   `cruiser_density()` (line 484) imports the installed `C15s_23.glb` (the A17 build) into the station's own scene to
   measure texel density (called at line 604, and from `outpost_production.py` line 67). Blender's glTF importer copies
   the imported file's scene extras onto the open scene, so the station scene takes the cruiser's `r209_sheet`, and an
   export with `export_extras=True` writes it into the station. No look changes, but any reader that keys on the sheet name
   is misled: `tools/recipe/export7.py` line 943 reports `sheet=sc.get('r209_sheet')`, and
   `tools/blender/kits/hullbreakers/stack.py` line 336 picks a Hullbreaker code from it. Route: a small code job in the
   station kit (measure the cruiser in a temporary scene, or delete the `r209_*` scene keys after `cruiser_density()`),
   then re-export the station without a repaint and confirm the glb's scene extras.
3. **Meridian flat lenses and window slits.** `hlens` (weapon lenses and bores) and `hwin` (window slits) are flat
   `GLOW_FLAT` materials (`kits/hegemony/stack.py` lines 382 to 388); only `hblue` and `hlining` bake through the map
   (`ENGINE_GLOW` line 418). The slits already have framing (section 10 item 3: set-back mullions under a visor lip), so
   the gap is the grade. Route: kit (`stack.py`, add the two zones to `extra_zones` with a dark-edge ramp in the Meridian
   blue). Rebakes: every Meridian hull and craft (H7, H8, H9E, H10, IM5, O2, O3, HF1D, HB1). Fold into the next Meridian
   bake rather than a separate pass.

### P2: risks to confirm with the preview

4. **A fleet-wide flat-light report, then the Glasswright check.** `contrib/opus/tools/issue-3953/glow_report.py` already
   lists a Sunward blend's flat lights. A code job should generalize it to read each faction's `GLOW` table and report
   every surface still made by the flat `glow_material()` path, per ship, with an allowlist for stated exemptions. First
   use: the Glasswrights, whose stack has no map path at all (`ithar/stack.py` line 721: gems, prism lens, drive, crystal,
   tip at strength 4.0, light, beam), so a tip or drive that is not faceted reads single-note. The seven R5 ships passed
   Ryan's look; the report confirms the facets hold on every light, strike craft included.
5. **Hullbreaker craft running lights (KF1, KB1CC).** Kept flat on purpose: `fx_weapons.gd` `_dark_nozzle` darkens only
   the engine map until ignition, and the bore lights must stay lit (`kits/hullbreakers/stack.py` lines 607 to 608). This
   is a stated exemption under the light bar, but check at close camera that each craft lamp still sits in a recess with
   a frame. Route: look only; if it fails, a second craft-only emission map, not a flat lens.
6. **Chorus outside C13 and C14.** The swell-before-`grow()` method landed only in `chorus_C13.py` and `chorus_C14.py`.
   C10 kept its sheet with only the rib nubbins cleaned; its spore glands still sit "on its armored ventral collar"
   (`chorus_C10.py` line 347) and its shoulder hoods carry "ribbed socket-collars" (line 357); C11's spine detail has a
   `collar` sub-part (`chorus_C11.py` line 225); C12 (B19_11) was not in the pass. All Chorus light zones (`bile`,
   `veilroot`, `maw_amber`) are flat materials recessed by placement (`chorus/stack.py` lines 60 to 68). Route: preview of
   C10, C11, C12 at every organ join against R550 and the nine-line list; sheet-only fixes where a collar reads as a ring.
   B21_11 and B22_11 are pinned to their accepted stack (`for_ship`, issue 3451), so a stack change does not reach them.
7. **Hullbreaker box barbettes on A18 and A20.** `A18_barbette_T1` is a plain 0.54 by 0.54 by 0.46 iron box
   (`corsair_A18.py` line 255); `A20_barbette_T1` and `T2` are plain 1.1 by 1.1 boxes up to the deck (`corsair_A20.py`
   line 366). Not stilts, but not the A17 standard (plated housing, stepped barbette with base plate and collar) either.
   Route: preview; sheet-only if they read as blocks. The patchwork may stay junky (4.3), the seat may not float.
8. **Meridian fixed side normals at a varying beam.** #3955 fixed H10 and O2 cheek boxes with `surf()`. Fixed `(0, side, 0)`
   normals remain where the beam varies along the ship: `hegemony_H7.py` line 333 (the trim race strips laid along
   `station(x)`) and line 387 (transfer hatches), and `hegemony_O2.py` lines 280 and 298 (hatches at `st_at(x)`). Most
   other fixed normals sit at a constant beam and are right (H8's W1 to W4, H10's rail fittings, the HF1D and HB1 ridge
   strips). Route: top-view preview of H7 and O2; sheet-only `surf()` where a fitting shows a sawtooth.

### P3: known gaps kept for later

9. **Glasswright long-term weapon language (Ryan, Dec 14 2026, issue 3966 note).** A dedicated concept pass (Muse, Nano
   Banana 3, Ryan's picks) for turrets, emitters and lances that feel native to blown glass, before any future Glasswright
   rebuild. The R5 cowls and prism tips are the current floor, not the end state.
10. **Code-drawn and old craft.** `godot/render/squadron_wing.gd` (lines 146 to 159) picks a wing model from a manifest
    Squadron row with a `wing_role`; Eclipse has none, so an Eclipse wing (from a captured carrier or a reward) draws the
    procedural `CRAFT.make` craft (lines 174 to 178), which R492 retires. The old shared S1_51, S2_23 and B23_51 rows have
    no `wing_role` and serve only the generic `craft|*` keys (`hull_table.gd` line 16). Route: confirm whether Eclipse ever
    fields a wing; if so, an Eclipse craft concept and build like #1373.
11. **O1_37 defence station** stays an old hull on purpose (FLEET.md "Old hull kept on purpose"). Not a cohesion target
    until Ryan reopens it.

## 6. Limits

- No pictures were made for this audit; every P2 item needs the section 2.4 preview before anyone fixes it.
- The installed glbs and the PC build are not in git; item 2 rests on the Board's report and a read of the code path.
- Line numbers are at main `633ec601a` and move as sheets change; search by the quoted names.
