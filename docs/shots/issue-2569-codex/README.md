# R523/R526 value layout pilots (Option A, opt-in)

Option B (faction colour bands) is removed. Option A moves value from the aft and recessed surfaces to exposed armour and the bow. The neutral value layout acts on the finished hull and fittings, after their own texture and wear layers, so it survives at camera 170. It leaves the authored material colours in place. Under R526, the new finish ships only once a whole faction has it, so A is **opt-in for the six pilot recipes only** (`V16_37`/`S10`, `H10_23`/`H10`, `D21_23`/`E12`, `C14s_23`/`A19`, `I15_11`/`GP1`, `B20_11`/`C13`). Leaving `R209_PAINT_VARIANT` unset keeps the old finish on every recipe, pilots included.

Use the capture scripts below to preview Option A. They set `R209_PAINT_VARIANT=contrast_a` and an isolated `R209_CONTRAST_PREVIEW_ROOT`. A requires a readable pilot recipe in `R209_SHIP` with the exact pilot `cell` and `sheet`. An inherited variant flag alone fails. `R209_PAINT_VARIANT=control` still selects the old finish for comparison, and `contrast_b` is rejected.

Stage 7 and the installer refuse artifacts marked `contrast_a`, even after the flag is unset. The PC capture uses private GLB conversion and refreshes only its review clone. For game export, rebake with the flag unset.

| Hull | Faction | Option A finish detail (preserves existing colour scheme) |
| --- | --- | --- |
| V16_37 | Sunward Crusade (`voidsworn`) | Neutral forged-iron plate value and roughness/metal steps across triangular plates and islands, chamfered seam lips catching light, bright forged-iron prow and deeper carbon-soot recesses |
| H10_23 | Meridian Directorate (`hegemony`) | Symmetric machined panel value and satin-vs-brushed roughness variation on the straight grid and authored slabs, crisper seam relief and chamfers, clean titanium bevel catchlights under the `#626d7d` cap, and deeper recessed module channels |
| D21_23 | Eclipse (`deathless`) | Mirrored obsidian-to-dusk-violet monolith slabs with more exposed finish on their crowns and forward arcs, deeper overlaps, and the same fine seams and corona |
| C14s_23 | Ashfall Hullbreakers (`corsair`) | Keeps brick-red, dried-blood, soot, and salvaged grey/violet trophy plates intact while boosting per-plate matte-vs-oily roughness and value steps, heavier riveted seam relief, chipped bare-steel bevel catchlights, and deeper oil-soot recesses |
| I15_11 | Glasswrights (`ithar`) | Keeps warm-white I8_37 pearl and single-colour jewel leaves (R431, `hull.py` skew removed); adds glossier unetched pearl vs crisper frosted prism-etching bands (`depth=0, groove=0`), clean cool-pearl optical overlap depth between ribbons, and crisper raised dark leading and hammered glass facets (no wear, no grime) |
| B20_11 | The Chorus (`chorus`) | Keeps olive-umber hide and weathered bone-to-horn carapace with `metal=0.0` everywhere (no metallic wear); strengthens wet crevice gloss vs dry chalky horn, per-scute tone separation, dry sun-bleached bone lips and keratin ridge relief, and deeper wet hide folds |

## Why the first bake looked unchanged

The saved partial records all three V16_37 stacks reaching stage 5 and the bench cache at `81bcbfbd`. The GLB itself was byte-identical because it points to external textures. The cache checks verified the GLB and those external maps. The exported hull colour maps had distinct hashes and retained the small bake differences.

| V16_37 mean absolute RGB difference, 0 to 255 | Control vs A | Control vs B | A vs B |
| --- | ---: | ---: | ---: |
| Stage 5 hull albedo, nonblack control texels | 1.90 | 1.94 | 0.24 |
| Exported hull colour map, control texels above 5 in any channel | 2.59 | 2.68 | 0.44 |
| Frontier bench, camera 170, 160 by 100 centre crop at true pixels | 0.40 | 0.42 | 0.09 |
| Frontier bench, camera 26, same centre crop for all versions | 0.53 | 0.55 | 0.11 |

The first pass used small gains on already dark paint, its upward-face mask barely reached the flanks, and it missed the visible fittings in the parts atlas. The retained PC run at the later `9070e778` independently verifies that trail: three different stage 5 albedo hashes, one identical GLB hash, three different external base-map hashes and three passing cache checks. That is evidence for delivery, not a repeat of `81bcbfbd`'s pixel deltas.

## Earlier 1024 Cycles CPU reference (all 12 bakes passed `detail_check.py`)

These are the inherited finish-only measurements, before the stronger value layout. Do not use them as proof of the new layout. They report non-background silhouette mean absolute RGB difference (0 to 255, with p90 in parentheses).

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
python contrib/opus/pc/2569/cloud_direction.py /path/to/blender /path/to/review/shots --metrics /path/to/metrics.json --check-detail
```

Use `--pilot V16_37` to try one hull first. The camera 170 check uses shared opaque ship pixels before any crop enlargement. The bow, midship and stern are equal thirds along the ship's horizontal extent. A second geometry pass marks exterior atlas coverage, baked occlusion and the face's angle to the key light. Sunlit armour uses AO of at least 0.90 and key incidence of at least 0.65. Recess shadows use AO of at most 0.65 and key incidence of at most 0.55 to leave out lit shoulders. Both colours are sampled over the same masks using Rec. 709 display luma. The mean absolute RGB difference uses every shared opaque ship pixel. The command returns nonzero if any of the four camera 170 gates fails.

Cycles approximates the game lights and does not reproduce Forward+ reflections or post-processing. The sheets pair Control (today's finish on the same rebuild, not the live install) and A. Camera 170 is shown at 3x nearest-neighbour from the 1920x1080 game framing. Camera 26 and the hero view are tight native-pixel crops. The renderer splits a sheet in two if it would exceed 720 px. The footer names the source commit and stage. If rendered before the runner's commit, the footer says local edits and the sidecar retains the exact source file hashes.

## Board pick on the PC

After review and GPU clearance, double-click `contrib/opus/pc/2569/contrast_pilots.bat` from the reviewed checkout. It uses `job_wrap` and `tmo.bat`, runs `ship_job`'s PAINT stage for Control and A, verifies the bake reports, converts to preview GLBs, checks what the bench loaded, and makes six stamped `look_bench` comparisons. Each has Today (installed), Control (same rebuild), and A at cameras 170 and 26 (`1560 x 713`). Nothing is installed or published.
