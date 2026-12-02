# R509 contrast pilots

`R209_PAINT_VARIANT=contrast_a` changes the macro value layout. `contrast_b` keeps A and adds one broad faction colour band that survives downsampling to about 100 px. With the variable unset, the default paint is unchanged.

| Hull | A (Value layout) | B (Faction colour) |
| --- | --- | --- |
| V16_37 | Bright forged prow cap, dark collar, lifted iron midship and near-black stern framing the ember spires | Weathered frost-white Crusade bow-shoulder collar (`voidsworn.accent`); ember stays in lights and spire slats |
| H10_23 | Pale machined bow wedge, dark waist, lifted steel-grey midship and dark slate drive block | Directorate steel-blue Registry collar (`hegemony.engine` family) across the forward turret shoulder |
| D21_23 | Lit dusk-violet prow arc and mid-aft shoulders over deep obsidian waist and stern (`mode='scale'` keeps seams and 0.40 detail floor) | Royal amethyst-violet ring-shoulder band (`deathless.engine` / `weapon_core`); no green or orange |
| C14s_23 | Plate-warped bright salvaged bow ram and gunmetal mid-aft over heavy soot waist and stern; trophy plates untouched | Ragged dried-blood crimson warband (`corsair` red) behind the nose, weathered by seams, grime and edge wear |
| I15_11 | Bright warm-white pearl bow against cool shaded midship nacre and dark smoked stern; single colour per glass leaf (R431, `hull.py` skew removed) | Amethyst-tinted midship pearl girdle plus boosted violet/sapphire jewel seams |
| B20_11 | Sun-bleached bone prow and lifted midship horn plates over darkened wet olive-umber hide and charred stern | Bile-olive midship hide plus broadened occluded-fold bile glow (below 0.8 bloom threshold, R411) |

## Why the 81bcbfbd PC capture looked unchanged

On `81bcbfbd` (relay `pc-out-gpu2569c-r3`, folder `r509_20261201_223923_0262698/`), the variant plumbing worked (all 18 bake JSONs recorded `paint_variant`, exported maps had distinct hashes, and `verify-cache` passed), but four shader/zone bottlenecks plus a sheet footer bug killed the visible change:

1. `upper = ramp(nt, c.nz, -0.08, 0.55)` in `contrast_pilot.py` dropped to `0.044` on vertical broadside flanks (`c.nz ~ 0`), cutting 95.6 percent of the change at the 34-degree battle camera (`look_bench.gd` `cam.b = 0.98`).
2. `if group != 'H': return col` skipped the entire parts atlas (`V16_37` 259 parts, `H10_23` 257 parts, `B20_11` 120 parts), leaving `chorus` `chitin`/`bone`, `ithar` `gw_lance`, and `voidsworn` `ZONE_BY_KIND` gun/radiator parts untouched.
3. `contrast_b` locked its tint to `RGBToBW(col) / tint_luma`, clamping coloured bands to near-black linear luminance (`0.015` to `0.032`) on dark hulls.
4. Weak multiplicative gains on dark albedos moved sRGB by 1 to 3 of 255; applying flat paint after `ao_dark`/`seam_dark` would wash out close-up detail, so standard stacks now apply `contrast_colour` right after `patchwork` (before rivets, grime, rust, AO, black seams, decals and edge wear), and `eclipse`, `ithar`, and `chorus` use scale-invariant `mode='scale'` so seams, strands, pores, and `detail_check.py` floors stay intact. In `ithar/hull.py`, removing the `+ 0.45 * (f - 0.5)` cross-gap skew under `CONTRAST_LEAVES` fixes the multi-colour confetti split inside individual diamond leaves (R431).
5. `review.py` left only 61 px below Row 1 on `1560 x 676` PC sheets while the `scale=2` provenance strip needed 98 to 124 px. `review.py` now reserves a 150 px footer below the grid (keeping total height `<= 713 px`) and raises if `stamp_box[1] < grid_bottom`.

## Measured 1024 Cycles CPU proof (all 18 bakes passed `detail_check.py`)

Non-background ship silhouette mean absolute RGB difference (0 to 255, with p90 in parentheses):

| Hull | Cam 170 A vs Today | Cam 170 B vs Today | Cam 170 B vs A | Cam 26 A vs Today | Cam 26 B vs Today | Cam 26 B vs A | `detail_check` (all 3) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| V16_37 | 6.12 (12.0) | 10.96 (34.0) | 6.66 (26.0) | 6.65 (14.0) | 11.29 (32.0) | 6.17 (19.0) | PASS |
| H10_23 | 13.20 (31.0) | 14.20 (36.0) | 4.50 (18.0) | 13.27 (30.0) | 14.28 (37.0) | 4.46 (16.0) | PASS |
| D21_23 | 6.17 (16.0) | 8.23 (22.0) | 2.23 (6.0) | 6.65 (18.0) | 8.86 (25.0) | 2.36 (6.0) | PASS |
| C14s_23 | 8.16 (20.1) | 8.29 (22.0) | 2.56 (5.0) | 8.46 (24.0) | 8.55 (25.0) | 2.48 (4.0) | PASS |
| I15_11 | 20.12 (46.0) | 21.79 (50.0) | 6.71 (20.0) | 24.06 (55.0) | 25.57 (54.0) | 7.42 (20.0) | PASS |
| B20_11 | 7.47 (15.0) | 13.30 (37.0) | 10.28 (42.0) | 8.47 (16.0) | 14.17 (40.0) | 10.87 (51.0) | PASS |

## Make the direction sheets

On a cloud or CPU Blender 4.5 worker with Pillow and SciPy, run from a clean checkout:

```sh
python contrib/opus/pc/2569/cloud_direction.py /path/to/blender docs/shots/issue-2569-codex --pilot V16_37 --check-detail
```

Omit `--pilot` to render all six hulls. Each sheet stamps the camera 170 true-pixel crop, camera 26 fitted view, and close hero view above a reserved provenance footer.

## Board pick on the PC

After review and GPU clearance, double-click `contrib/opus/pc/2569/contrast_pilots.bat` from the reviewed checkout. It runs only ship_job's paint stage, converts the result to review-only GLBs, and builds twelve stamped look_bench comparisons (Today, Control, and option A or B at cameras 170 and 26). Nothing is installed or published.
