# R523/R526 finish detail pilots (Option A, opt-in)

Option B (faction colour bands) is removed. Under R526, the new finish ships only once a whole faction has it, so Option A (finish detail that makes existing paneling, materials, seams, edge wear, and recesses pop while preserving each faction's colour scheme) is **opt-in for the six pilot recipes only** (`V16_37`/`S10`, `H10_23`/`H10`, `D21_23`/`E12`, `C14s_23`/`A19`, `I15_11`/`GP1`, `B20_11`/`C13`). Leaving `R209_PAINT_VARIANT` unset keeps the old finish on every recipe, pilots included.

Use the capture scripts below to preview Option A. They set `R209_PAINT_VARIANT=contrast_a` and an isolated `R209_CONTRAST_PREVIEW_ROOT`. A requires a readable pilot recipe in `R209_SHIP` with the exact pilot `cell` and `sheet`. An inherited variant flag alone fails. `R209_PAINT_VARIANT=control` still selects the old finish for comparison, and `contrast_b` is rejected.

Stage 7 and the installer refuse artifacts marked `contrast_a`, even after the flag is unset. The PC capture uses private GLB conversion and refreshes only its review clone. For game export, rebake with the flag unset.

| Hull | Faction | Option A finish detail (preserves existing colour scheme) |
| --- | --- | --- |
| V16_37 | Sunward Crusade (`voidsworn`) | Neutral forged-iron plate value and roughness/metal steps across triangular plates and islands, chamfered seam lips catching light, bright forged-iron architectural bevels, deeper carbon-soot recesses, and gentle prow-to-stern value support (zero hue) |
| H10_23 | Meridian Directorate (`hegemony`) | Symmetric machined panel value and satin-vs-brushed roughness variation on the straight grid and authored slabs, crisper seam relief and chamfers, clean titanium bevel catchlights under the `#626d7d` cap, and deeper recessed module channels |
| D21_23 | Eclipse (`deathless`) | Mirrored obsidian-to-dusk-violet monolith slab value and sheen steps, sharpened hairline seam relief, tight cool violet-metal bevel catchlights, deeper recesses, and gentle prow-to-stern value support above the `0.400` `detail_check` floor |
| C14s_23 | Ashfall Hullbreakers (`corsair`) | Keeps brick-red, dried-blood, soot, and salvaged grey/violet trophy plates intact while boosting per-plate matte-vs-oily roughness and value steps, heavier riveted seam relief, chipped bare-steel bevel catchlights, and deeper oil-soot recesses |
| I15_11 | Glasswrights (`ithar`) | Keeps warm-white I8_37 pearl and single-colour jewel leaves (R431, `hull.py` skew removed); adds glossier unetched pearl vs crisper frosted prism-etching bands (`depth=0, groove=0`), clean cool-pearl optical overlap depth between ribbons, and crisper raised dark leading and hammered glass facets (no wear, no grime) |
| B20_11 | The Chorus (`chorus`) | Keeps olive-umber hide and weathered bone-to-horn carapace with `metal=0.0` everywhere (no metallic wear); strengthens wet crevice gloss vs dry chalky horn, per-scute tone separation, dry sun-bleached bone lips and keratin ridge relief, and deeper wet hide folds |

## Why the first bake looked unchanged

The RTX 5080 run at `81bcbfbd` baked all three stacks. For V16_37 the stage 5 report recorded the default, `contrast_a` and `contrast_b` as requested. The GLB itself was byte-identical because it points to external textures. All three preview cache checks passed, including the hashes of the GLB and its external maps. The exported hull colour maps had distinct hashes and retained the very small bake differences.

| V16_37 mean absolute RGB difference, 0 to 255 | Control vs A | Control vs B | A vs B |
| --- | ---: | ---: | ---: |
| Stage 5 hull albedo, nonblack control texels | 1.90 | 1.94 | 0.24 |
| Exported hull colour map, control texels above 5 in any channel | 2.59 | 2.68 | 0.44 |
| Frontier bench, camera 170, 160 by 100 centre crop at true pixels | 0.40 | 0.42 | 0.09 |
| Frontier bench, camera 26, same centre crop for all versions | 0.53 | 0.55 | 0.11 |

The first pass used small gains on already dark paint and omitted the visible fittings from the parts atlas. The saved partial tried stronger paint targets at common hull and part stations. The active finish uses neutral value and material, not hue bands.

## Measured 1024 Cycles CPU proof (all 12 bakes passed `detail_check.py`)

Non-background ship silhouette mean absolute RGB difference (0 to 255, with p90 in parentheses) for opt-in Option A (`R209_PAINT_VARIANT=contrast_a`) vs Control (`R209_PAINT_VARIANT=control`):

| Hull | Cam 170 A vs Control | Cam 26 A vs Control | Close hero A vs Control | `detail_check` (Control + A) |
| --- | ---: | ---: | ---: | --- |
| V16_37 | 7.92 (15.0) | 9.06 (19.0) | 7.87 (16.0) | PASS |
| H10_23 | 5.41 (12.0) | 6.18 (14.0) | 6.77 (16.0) | PASS |
| D21_23 | 3.89 (8.0) | 4.98 (11.0) | 5.28 (12.0) | PASS |
| C14s_23 | 8.68 (16.0) | 9.73 (21.0) | 9.74 (21.0) | PASS |
| I15_11 | 6.29 (14.0) | 7.66 (19.0) | 7.07 (18.0) | PASS |
| B20_11 | 7.50 (18.0) | 9.37 (22.0) | 10.65 (26.0) | PASS |

## Make the direction sheets

On a cloud or CPU Blender 4.5 worker with Pillow and SciPy, run from a clean checkout:

```sh
python contrib/opus/pc/2569/cloud_direction.py /path/to/blender docs/shots/issue-2569-codex --pilot V16_37 --check-detail
```

Omit `--pilot` to render all six hulls. Cycles approximates the game lights and does not reproduce Forward+ reflections or post-processing. Each sheet stamps the camera 170 true-pixel crop of the 1920x1080 game framing, camera 26 fitted view, and close hero view for Control beside opt-in Option A above a reserved provenance footer (`1040 x 707`, `<= 720 px`).

## Board pick on the PC

After review and GPU clearance, double-click `contrib/opus/pc/2569/contrast_pilots.bat` from the reviewed checkout. It runs only `ship_job`'s paint stage for `control` (`R209_PAINT_VARIANT=control`) and opt-in Option A (`R209_PAINT_VARIANT=contrast_a`), converts the result to review-only GLBs, and builds six stamped `look_bench` comparisons (`Today | installed`, `Control | old finish, same rebuild`, and `A | Finish detail` at cameras 170 and 26, `1560 x 713`). Nothing is installed or published.
