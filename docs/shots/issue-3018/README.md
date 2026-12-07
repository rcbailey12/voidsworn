# Issue 3018 run 3: the satin grown shell is the Chorus default

Stage: cloud preview only (stage 4 clay and a stage 5 cloud bake at 1024, 8 samples). Not installed, not the PC bake.
Each `r3_<game code>_stock_vs_grown_vs_satin.jpg` shows main 414b0fef (stock bands, clay), this branch (grown shell, clay)
and this branch painted with the satin stack.

With no `R209_LOOK_VARIANT` set, every Chorus recipe now builds the approved C1+A3b shell and satin stack. B21_11 builds the
same geometry as the approved run 2 (`R209_LOOK_VARIANT=C1+A3b` on main): one hash over all 96 meshes matches.

Cloud proof per hull (stack cover self-test, stage 5 bake, surface check, detail check, export7, check_export, death seam):

| Hull | Shell coverage (bow/mid/stern/belly %) | Turrets | Detail: normal, albedo, roughness | check_export | Death seam inside-outside |
|---|---|---|---|---|---|
| B16_23 (C10) | 100/100/100/100 | 4 (sheet guns) | 8.63 deg, 0.052, 0.146 | PASS | 0 |
| B21_11 (C11) | 98.8/100/100/99.3 | 6 grown flank sacs | 11.37 deg, 0.055, 0.099 | PASS | 6 (same geometry as run 2) |
| B19_11 (C12) | 100/100/100/100 | 0 | 8.26 deg, 0.057, 0.151 | PASS | 0 |
| B20_11 (C13) | 100/100/100/100 | 0 | 8.40 deg, 0.055, 0.143 | PASS | 0 |
| B22_11 (C14) | 100/100/100/100 | 1 (sheet gun) | 7.56 deg, 0.068, 0.155 | PASS | 146 (main has 151) |
| CS1BA2 (spore craft) | 100/100/100/100 | 0 | 8.04 deg, 0.041, 0.139 | PASS | 0 |

What each hull gets:
- All six: plates grown into the skin (no separate shell), the satin stack, the dimmer glow, and bone painted dark horn.
- B21_11 only: the torn breach collar, the blade row welded into the crest, the rolled bow and stern, and the six moving flank
  sac skins. Those are tied to its tendril weapon slot and the six-seat Godot contract, so other hulls keep their sacs as parts.
- C12, C13 and C14: their sac caps are grown into each sac's own skin with a grown shoulder in the hull, not loose caps.
- C10 has no capped sacs (its brood sacs hang on necks). Every hull other than B21_11 keeps its head and tail as drawn
  outside the sheet's own shell stations.
- C14's hp_breach_5 moved from (-2.8, 0.55) to (-2.5, -0.35): without the proud shell, its old spot beside the L3 launch
  neck had no open hull clear of parts.

## Run 4: the death seam check passes on every Chorus hull

Stage: cloud checks only (unbaked export at 1024). Not installed, not the PC bake. The PC final bake FINAL3018R3 failed the
death seam check on B21_11 (6) and B22_11 (146); both causes are fixed at the source:

- B22_11 (C14): the stern tear B-3 ran at x -3.65, through the middle of the stern launch opening L1. Under an open mouth
  no plating lies over the rooms and the liner, so where the game's wavy tear crossed under the hole they read as outside
  their piece. L1's hole reaches back to x -4.2 and the vent mounts start at x -4.53, so B-3 now runs at x -4.44 (small
  zigzag kept). The stern piece is now the stern cap with the four vents and the membranes, a smaller piece than before:
  a change to how C14 dies that Neon and Ryan should see.
- B21_11 (C11): the export recesses the hull under each of the six moving flank sac skins. The dark hull liner folded into
  that hollow at the rim, and room corners laid out against the stock skin stood in it. Export now removes every liner and
  room face with a corner in a sac's hollow (flank_rig.clip_wells): 8522 faces, all hidden under the sac skins. The six
  skin turrets are unchanged.

Every hull ran the full cloud chain (stage 4 audit, outline steps, sheet contract, export, check_export and its self-test,
death seam). Death seam inside-outside, with the check's own kill, then with each joint forced open by a hit near it:

| Hull | Check | Forced joints | Outside the whole ship (sheet matter, not gated) |
|---|---|---|---|
| B16_23 (C10) | 0 | 1, 0, 0 (the 1 is with a hit at the stern; C10 builds and exports exactly as before this run) | 30 |
| B21_11 (C11) | 0 (was 6) | 0, 0 | 43 (was 1010) |
| B19_11 (C12) | 0 | 0 | 0 |
| B20_11 (C13) | 0 | 0, 0 | 53 |
| B22_11 (C14) | 0 (was 146) | 0, 0, 0 | 1 |
| CS1BA2 (spore craft) | 0 (no breakup) | n/a | n/a |

The exporter changed, so the A16 seam fixture and its record are rebaked (sheet_fixture_hash.py --check PASS; the A16
fixture's death seam check PASS).

## Run 5: the last death seam triangles (B21_11 1, B22_11 18) are gone

Stage: cloud checks only (unbaked export at 1024 from this branch with main merged). Not installed, not the PC bake.

Cause: main's PR 3023 (issue 3019) gave every Chorus split deeper tear waves with a fine fourth octave. Each octave tilts
the tear by its amplitude times 2 pi over its wavelength, so the four octaves together tilted it about 2.5 times as steeply
as a plain joint. Across the hull's thickness (the dark liner sits about 0.005 of the length inside the plating) the
liner then tore up to about 0.02 of the length away from the plating over it, past the check's 0.012 tolerance. The cloud
export reproduced the PC numbers exactly (1 and 18); with plain joint waves both are 0.

Fix: the same change PR 3045 (issue 3019 run 7) already carries, line for line, so the two merge cleanly in either order.
The Chorus tear keeps its depth (0.022 of the length) in three octaves at twice the wavelength, no steeper than a plain
joint. The check is unchanged.

Death seam inside-outside, the check's own kill (what the PC final bake runs):

| Hull | Before (main + run 4) | Run 5 |
|---|---|---|
| B21_11 (C11) | 1 | 0 |
| B22_11 (C14) | 18 | 0 |
| B16_23 (C10) | | 0 |
| B19_11 (C12) | | 0 |
| B20_11 (C13) | | 0 |
| CS1BA2 | | 0 (no breakup) |

Open, for the Board: with a hit forced near each other joint (last hit at -0.4, -0.2, 0, 0.2, 0.4 of the length), C10, C12
and C13 stay 0, but B21_11 fails 5 on its aft joint and B22_11 fails 363 on its stern joint B-3. B-3 sits about 0.24 of a
unit behind the open stern launch mouth (run 4), and the 0.022 deep Chorus teeth reach into it; at 0.016 it is still 102,
at the plain 0.012 every forced case is 0. With the plain 0.004 to 0.012 waves these forced joints all passed in run 4.
So the deep Chorus tooth itself is deeper than the clearance the sheets give their joints. That is a look call on the
3019 split (approved by Ryan at 0.022), so it is not changed here.

## Run 8: the B22_11 death capture (Neon FIX FIRST on FINAL3018R7)

Stage: cloud checks and a cloud direction render only (unbaked export, lavapipe Forward+). Not installed, not the PC bake.

1. **Layers off in the capture.** The Board's `bench_final.bat` for FINAL3018R7 never set `VS_LAYER_SPLIT`, so the death
   ran the retired legacy Chorus death (`bench.json` `"layer_split": []`). Fixed copy: `contrib/opus/pc/3018/bench_final.bat`
   (sets `VS_LAYER_SPLIT=all`, reads the pin from `job3018r8\pin.txt`, and fails a capture whose `bench.json` still has an
   empty `layer_split`). Its rows file `contrib/opus/pc/3018/rows_3018r8.json` says `"layer_split": "all"`, and
   `godot/bench/look_bench.gd` now refuses any rows file with that key when those layers are off (`LOOK_BENCH_FAILED`,
   before anything is drawn). Rows files without the key run as before.
2. **B-2 sliced the forward launch bay ring.** Measured on the build: the L4/L5 pits reach back to x 1.51 and their rings to
   x 1.83, so B-2 at x 1.85 to 2.10 cut through them. B-2 now runs at x 1.0 (small zigzag 0.94 to 1.08): behind the pits,
   just ahead of the siphon bodies Q1 (machines, to x 0.93), and it only grazes the aft tip of the honeycomb field instead
   of tearing through its middle. Frame hoop F3 moves from x 1.0 to 1.7, off the tear. Stage 4 audit PASS (no machine
   across a seam). Picture: `3018r8_B22_11_B2_before_after_c26.png` (cloud direction check, unbaked white export).
3. **Straight grey strip.** Not reproduced in the cloud with the layers on, at either B-2 position. The section kit
   (`_section_members`, `_section_loft`) is not on the Chorus path (`fx_death.gd` builds it only for non-Chorus insides),
   so it cannot be the source. The R7 strip sat where the old B-2 tore through the sunk honeycomb field on the legacy death;
   both are gone. FINAL3018R8 with the layers on is the proof.
4. **Tear depth.** Per the Board, this branch drops PR 3036's copy of the tear hunk (PR 3045 owns it). The return to 0.012
   lands as its own commit after 3045 merges.
5. **A16 fixture.** No hashed input changed: `sheet_fixture_hash.py --check` PASS after merging main.

Death seam inside-outside on B22_11 (cloud unbaked export of this branch; check's own kill, then each joint forced open):

| Tear | Own kill | B-3 forced | B-2 forced | B-1 forced |
|---|---|---|---|---|
| main today (0.022, 4 octaves) | 34 | 0 | 23 | 0 |
| PR 3045 (0.022, 3 octaves, double wavelength) | 0 | 363 | 43 | 0 |
| 0.012, 3 octaves (item 4) | **0** | **0** | **0** | **0** |
| 0.012, old B-2 at x 1.95 (for reference) | 0 | 0 | 8 | 0 |

Open, for the Board: forcing B-2 with eight other tear seeds (ship ids), a few seeds still leave inside triangles on the
port and starboard upper flanks near the L4/L5 neck flares (x 1.0: 0, 0, 0, 41, 0, 0, 23, 0; old x 1.95: 8, 0, 0, 0, 0, 10,
2, 0; every spot between the siphons and the bays behaves the same). The B22_11 hull wall is 0.3 thick (0.018 of the
length), deeper than the check's 0.012 tolerance, so where the waves run steeply across the beam the liner can tear apart
from the plating above it. A first try at reading the waves straight through the wall made it far worse and was dropped.
The check's own seed and every forced joint pass; this is a separate job if the Board wants every seed clean.
Tools: `contrib/opus/tools/issue3018/forced_seam.py` (forced joint and seed copy of the check), `death_render.gd`.
