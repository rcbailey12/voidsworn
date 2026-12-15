# Issue 3953: Sunward radiators and vents, dark forged iron over recessed furnace heat

Ryan, Dec 14 2026, on the R547 stills (`fixed_1214_voidsworn8` @ 0ee8cba4): "the color and approach for the radiators and
vents really stands out and looks unfinished across all ships. It looks like single note patches of orange and yellow. Fix
the sunward radiators first."

## Cause

The Sunward stack (`tools/blender/kits/voidsworn/stack.py`) draws a light in one of two ways. Zones named in `ENGINE_GLOW`
bake into the ship's one emission map through `engine_glow_nodes`. Any other glow zone gets `glow_material()`: one emission
colour, no texture. Per spot in Ryan's crops:

| Crop | What it is | Old path |
|---|---|---|
| S9O spire caps, flat tan blocks | `capcrown` (`sun_tip`) under pale `sun_gold` cap bars and band | flat `p3_sun_tip` + gold trim paint |
| S8 Sear bustle, safety-orange stripes | `finglow` slabs (`embar`), wider than the light `sworn` blades and only 0.02 under their tops | on the map, but `glow_vertex` gives every non-radiator piece `ps_kind 2` with R fixed at 0.5: one flat colour |
| V18 "deck vents", butter rectangles | the `CMDP`/`CMDS` command slits (`slit()` glass, zone `glow`); the `GUIDE` slits too | flat `p3_window` |
| S11 flank louvre bed, candy-bar slats | `vent()` back plate (`ember` on a non-engine part) under thin `siron` slats covering about 22 percent | flat `p3_vent` |

Found while proving: the V18/V17 open-fin stack core (`embar`, `ps_kind 1`) is seen side on as one flat orange band,
because `B` (out along the fin) is 1 across a whole side face.

## Fix (only `kits/voidsworn/stack.py` and `kits/voidsworn/parts.py`, R584)

- **Furnace bed, `ps_kind 4`** (`stack.furnace_nodes`, `FURNACE`, `FURNACE_RAMP`). `sun_tip`, `ember` and `glow` on any
  part that is not an engine bell join `ENGINE_GLOW['extra_zones']`, so they bake into the emission map like `sun_window`.
  `glow_vertex` hands them to `_furnace_vertex`. That splits the bed's mesh per face (no visible change on a flat-shaded slab)
  and writes face-local coordinates from each island's principal axes: R across the face's short side, B along its long side,
  G the bed's own random. The shader grades charred black iron at the walls, then cherry-umber, deep cherry, ember orange and
  molten amber-orange to a hot core a little off centre. Each bed has its own heat and a slow mottle. Peak 0.68, under the
  0.8 glow threshold, B < G < R at every stop. Engine throats, plugs and linings are untouched: `bake_engine_glow` routes
  `part_kind == 'engine'` before `glow_vertex`.
- **Spire caps** (`radiator`): the crown bed is sunk 0.022 under the cap's top line beneath dark forged cooling bars (`siron2`,
  0.016 wide, about 0.055 apart). The end blocks are dark forged iron, not `sun_gold`. The band is oil-dark `sun_bronze`. The
  waist vent joins the crown's `sun_tip` bed. The cap's outline from above and the side is unchanged: bar tops are the old
  end-block tops.
- **Spire cores** (`ps_kind 1`): A carries the fore-and-aft place, and the core cools by up to 0.62 toward its posts
  (`SPIRE['ends']`). A slow mottle (`SPIRE['mottle']`) cools patches of each core by up to 0.50 and shifts them toward dark
  cherry, so a stack seen side on (V18, V17 open fins) smoulders in patches instead of one flat band. R347's root-to-tip
  level is otherwise unchanged.
- **Fins clear the swept caps** (Ryan's catch on the S9O aft spire, also on main): the blade and raked caps come down at their
  fore end below the top fins, so a full fin ran through the cap's low end. A fin now stops 0.015 under the cap's underside,
  cut short fore of the slope, and is left out when less than 40 percent of it would remain (`_FIN_CAP_GAP`,
  `_FIN_CAP_KEEP`). The tie rods stop in the last whole fin.
- **Louvre slats over wide fin gaps** (Astra's catch on V18): the stepped profile leaves out the fin at its shoulder, so the
  core showed one 0.49 tall flat ember bar there, which is exactly what the V18 carrier slot's housing shows. Any fin gap
  over 0.26 on a lit core, and the gap under a swept cap's high end, now carries recessed dark forged louvre slats
  (`siron2`, 0.06 apart, outer edge pitched down) across both core faces between the posts, cut short under a cap's slope.
- **Sear bustle** (`_sear_turret`): blades dark forged `siron`, 0.03 thick (was light `sworn`, 0.024). The slot glow is
  `ember` (furnace bed) with its top 0.034 under the blade tops (was 0.02 on main; 0.07 in R1 went black from S8's bustle
  angle, R2). Iron cheek plates (plain boxes, R2) close the slot ends and stand 0.024 over the bed.
- **Louvres** (`vent`): slats are dark forged `siron2` blades, 0.36 of their pitch thick and pitched 0.26 across, so face on
  the iron covers about 0.6 of the bed. R2: the thickness follows the pitch only (`min(0.016, 0.18 pitch)`); R1's floor from
  the frame width made small louvres' blades thicker than their pitch, so S10's cheeks and reactor louvres, S9O's shoulder
  louvres and SF3's louvres sealed shut. The blades now open toward the mounted part's up side, so a side louvre shows its
  heat to the battle camera above it (pitched the other way, SF3 and S10's cheeks showed it only from below).
- The flat `GLOW_FLAT` rows stay (`emissive_audit` and `warm_shell_selftest` read them). No Sunward ship now carries
  `p3_sun_tip`, `p3_vent` or `p3_window`. `godot/` names `p3_window` only on synthetic test materials
  (`idle_motion_check.gd`, asserting it is not a lamp) and in the bench anchor overlay's fixture list.

## Proof

Commits: d5afc8a5b (furnace bed, caps, bustle, louvres), 2a40246b1 (spire cores cool toward their posts; proof tools),
51fd07e8f (spire core mottle), 73d7081a7 (fins clear swept caps, louvre slats over wide gaps, proof tools on OptiX),
c37a64f61 (slats fill the wedge under a swept cap); R2 after Astra's review of 00db8dc2: 5079c7e56 (louvre blades sized by
pitch only, so small louvres open; bustle bed 0.034 under the blades; plain box cheek plates), 84048e6c5 (louvre blades
open toward the part's up side, the battle camera's side). Base origin/main 253e4d7b4. Blender 4.5.14. The first rounds ran on CPU;
once the Board cleared the RTX 5080 for this issue (Dec 14, `gpu_go.txt` "GPU cleared", queue empty) every proof bake and
render, BEFORE and AFTER, ran again on OptiX, one ship at a time (1.5 to 3.5 min a 4096 bake, against 9 to 25 min on CPU).
`CPU=1` brings the old CPU path back.

### Before and after sheets (this folder, `3953_<ship>_<view>_before_after.jpg`)

BEFORE is origin/main 253e4d7b4. AFTER is 84048e6c5 (R2) on the seven sheets the R2 fixes change: `S8_bustle`, `S8_vent`,
`S10_cheek`, `S10_vent`, `SF3_vent`, `SB4_vent`, `S9O_coolers` (S8, S10, SF3, SB4 from their preflight blends, S9O from
`bake_only.sh`; BEFORE baked again from main for them). Every other sheet stays at c37a64f61 (S8, S11, V18, SB4 and SF3
from their preflight blends, S9O, S10 and V17 from `bake_only.sh`): the R2 change there is at most a small louvre in a wide
view, and Colab rebakes all eight at 4096 after the merge. All baked at 4096 and 4 samples and rendered by `shots.py` under one sun rig (Cycles OptiX, AgX,
32 samples, denoised).

| Ryan's crop | Sheet |
|---|---|
| S9O spire caps | `3953_S9O_spires`, `3953_S9O_spirecap`, each cap: `cap1`, `cap2`, `cap3` (side on), `cap1q`, `cap3q`, `capside` |
| S8 Sear bustle fins | `3953_S8_bustle` |
| V18 deck vents (command slits) | `3953_V18_deck`, `3953_V18_slit` |
| S11 flank louvre bed | `3953_S11_flank`, `3953_S11_mag` |

Wide shots (`battle` = the 34 degree battle camera, `q34` = three-quarter): S8, S11, V18, S9O, V17, S10, SB4, SF3. More
close crops: S8 spires and vent, S11 bustle and spire, V18 stack, S9O coolers, V17 spires and spirecap, S10 spires, vent and
cheek, SB4 vent, SF3 spire and vent; the two Board catches: S9O `cap1` to `cap3q` (fins through the swept caps, on main too)
and V18 `stackbattle` and `stackside` (the flat ember bar in the carrier slot). 45 sheets in all.

### Light surfaces after (`glow_report.py` on every AFTER blend)

| Ship | furnace beds (ps_kind 4) | flat `p3_vent` / `p3_sun_tip` | `p3_window` |
|---|---|---|---|
| S8 | 22 | 0 | 0 |
| S9O | 30 | 0 | 0 |
| S10 | 24 | 0 | 0 |
| S11 | 25 | 0 | 0 |
| V17 | 7 | 0 | 0 |
| V18 | 9 | 0 | 0 |
| SB4 | 3 | 0 | 0 |
| SF3 | 4 | 0 | 0 |

Before, S8 alone carried 13 flat vent or tip lights (`p3_sun_tip` 7, `p3_vent` 6) and 7 `p3_window` slits.

### Stage 4 to 7 preflight (`preflight.sh`, 4096, 4 samples)

Detail check numbers (normal relief deg / albedo contrast / roughness spread), floors 1.44 / 0.230 / 0.120. Main's column
is the saved Colab run `fixed_1214_voidsworn8` @ 0ee8cba4 (64 samples).

| Ship | result (OptiX) | branch | main |
|---|---|---|---|
| S8 | PREFLIGHT PASS at 84048e6c5, bake 385 s | 1.81 / .377 / .173 | 1.79 / .374 / .173 |
| S10 | PREFLIGHT PASS at 84048e6c5, bake 185 s | 1.93 / .277 / .189 | 1.91 / .277 / .189 |
| SB4 | PREFLIGHT PASS at 84048e6c5, bake 102 s | 1.53 / .255 / .180 | 1.51 / .256 / .181 |
| SF3 | PREFLIGHT PASS at 84048e6c5, bake 88 s | 1.68 / .246 / .176 | 1.64 / .249 / .176 |
| S11 | PREFLIGHT PASS at 5079c7e56, bake 164 s | 1.97 / .326 / .172 | 1.96 / .326 / .172 |
| V18 | PREFLIGHT PASS at 5079c7e56, bake 102 s | 1.56 / .265 / .186 | 1.53 / .268 / .187 |

5079c7e56 differs from 84048e6c5 only in the louvre blades' pitch direction. S8, S10, SF3 and SB4 also passed at 5079c7e56
with the same numbers. At c37a64f61 (R1): S8 1.81 / .377 / .173, S11 1.97 / .327 / .172, V18 1.56 / .266 / .186, SB4
1.53 / .255 / .180, SF3 1.68 / .246 / .176. R2 bake times ran long while the PC's CPU was busy (S8 at 84048e6c5 took 37
min end to end); the Board stopped the rest (S9O, V17 not preflighted; Colab bakes all eight after the merge).

Earlier heads passed too: SB4 and SF3 at 2a40246b1 on CPU (1.53 / .261 / .183, 1.68 / .248 / .177), V18 and S8 at 51fd07e8f
on CPU (1.56 / .265 / .187, 1.81 / .376 / .173), all five at 73d7081a7 on OptiX.

Every run passed build, contract, audit, audit selftest, stack cover, bake, surface, detail, paint guard, export7, the game
export check and its selftest.

### Other checks

- `warm_shell_selftest.py` at 84048e6c5 (and c37a64f61): PASS on all 9 hulls (29 sun_tip fin lights; V18 1, V17 5, S8 7), zero clashes.
- `stale_bakes.py --pin HEAD` at 84048e6c5 (and each earlier head): see `stale_bakes_3953.md`. Zero REBAKE and zero PICTURES on every non-Sunward
  run; every Sunward ship in `fixed_1214_voidsworn8` is REBAKE on the two kit files, as it should be.
- `glow_report.py` (`glow_report_after.txt`): `FLAT_VENT_OR_TIP 0 []` on all eight; S8, S10, SF3, SB4, S9O at 84048e6c5 with
  the same furnace bed counts as R1.
- `git diff origin/main HEAD -- tools/blender/kits/shared/ tools/recipe/ tools/colab/ godot/` is empty.

### For the Board

- Slit glass and gun sights on Sunward (`glow` zone on a non-engine part) now bake as graded furnace beds too, so the bench
  anchor overlay's `p3_window` fixture list no longer marks Sunward slits.
- `tools/blender/kits/voidsworn/README.md` still describes `sun_tip` as a flat light; left alone under the R584 file fence.
- The V18 cradle gold trim is unchanged (paint, not light).
