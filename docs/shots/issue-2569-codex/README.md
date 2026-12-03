# R523/R526 light-driven contrast pilots

Run 5 replaces the painted bow and stern blocks with one shallow, neutral gradient from stern to bow. Roughness, metallic response and the cavity channel of the ORM map do the larger work. None of the maps encodes where the key light is. The stage 5 atlases, GLB layout, geometry, build sheets and install path stay the same.

Option A (`contrast_a`) remains opt-in for the six pilot recipes. It requires an isolated `R209_CONTRAST_PREVIEW_ROOT` and an exact pilot cell and sheet in `R209_SHIP`. Unset keeps the old finish for every hull. `control` explicitly selects the old finish. Option B is still rejected. Stage 7 and the installer reject the A bake mark even after the environment flag is unset. The PC launcher converts A to a private review GLB only.

| Pilot | Build sheet and manifest | Finish |
| --- | --- | --- |
| V16_37 | [S10](../../ship_pipeline/build_sheets/voidsworn_S10/), [manifest](../../ship_pipeline/build_sheets/voidsworn_S10/manifest.json) | Satin forged iron, soft bow reflection and deeper occluded recesses |
| H10_23 | [H10](../../ship_pipeline/build_sheets/hegemony_H10/), [manifest](../../ship_pipeline/build_sheets/hegemony_H10/manifest.json) | Machined satin grading into a smoother fore finish, with the existing titanium palette cap |
| D21_23 | [E12](../../ship_pipeline/build_sheets/deathless_E12/), [manifest](../../ship_pipeline/build_sheets/deathless_E12/manifest.json) | Smooth dark monoliths, lighter where their faces catch the key |
| C14s_23 | [A19](../../ship_pipeline/build_sheets/corsair_A19/), [manifest](../../ship_pipeline/build_sheets/corsair_A19/manifest.json) | Oily exposed steel and dirt in cavities, with the salvaged trophy palette intact |
| I15_11 | [GP1](../../ship_pipeline/build_sheets/ithar_GP1/), [manifest](../../ship_pipeline/build_sheets/ithar_GP1/manifest.json) | Smooth nacre without added dark overlap lines, etching in sheen only, coloured glass kept to gaps |
| B20_11 | [C13](../../ship_pipeline/build_sheets/chorus_C13/), [manifest](../../ship_pipeline/build_sheets/chorus_C13/manifest.json) | Dark non-metallic chitin, umber hide and wet sheen, with no cream exterior plates |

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

Use `--pilot V16_37` to try one hull first. Use `--draft` only for local proof before commit. Draft headers name the base commit and say "local edits", and provenance sidecars keep the exact source file hashes. For keeper evidence, render again without `--draft` from the pushed commit. The existing pictures in this directory are from the earlier painted-layout run, not Run 5 evidence.

The two rigs use the same camera, bakes, key energy, fill and camera-relative soft rim (no rim on the Glasswrights). Only the key's fore/aft component changes sign. Cycles approximates the game lights and the direct-light AO response, not Forward+ reflections or post-processing. Control and A are both rebuilt against the same recipe. Camera 170 is cropped at game framing, then enlarged 3x nearest-neighbour on the sheets. Camera 26 and the close hero stay at native pixels. Every page is at most 720 pixels tall.

The check measures shared opaque ship pixels before enlargement. Camera 170 bow, midship and stern are equal horizontal thirds. The lit armour and recess samples use Control's baked AO and face-to-key angle for both paints. The tool reports the bow versus midship, sunlit armour versus recess, whole-ship mean shift and the A-versus-Control RGB difference in both rigs. It also checks that surfaces gaining key incidence get lighter and surfaces losing it get darker, and counts near-white bow pixels at camera 26.

The bench-key bow target is +25/255 over midship. The armour target is +30/255 over recesses, with whole-ship mean shift within 10/255 of Control under each key. A moved key can legitimately move the focus away from the bow. The old RGB-difference floor tracked how much paint had changed, so it is reported but does not gate the light-driven finish. A missed check still returns nonzero.

## Run 5 local CPU results

All values are in display luma levels out of 255, except the RGB delta, which is the mean absolute per-channel difference versus Control. The six pilots were baked at 1024 for both paints. These measurements and sheets are local draft evidence, not a replacement for the PC bake.

| Pilot | Bench bow / mid / armour / recess | Moved bow / mid / armour / recess | A-Control RGB delta, bench / moved | Luma gain / loss when key moves |
| --- | ---: | ---: | ---: | ---: |
| V16_37 | 46.1 / 38.5 / 47.0 / 22.9 | 35.2 / 36.5 / 43.7 / 24.7 | 1.41 / 1.33 | +4.4 / -13.0 |
| H10_23 | 57.3 / 46.0 / 60.0 / 25.2 | 48.2 / 46.5 / 55.9 / 23.8 | 1.57 / 1.12 | +9.0 / -17.4 |
| D21_23 | 25.9 / 31.2 / 30.8 / 11.4 | 25.4 / 30.8 / 30.4 / 11.4 | 1.19 / 1.17 | +2.8 / -4.8 |
| C14s_23 | 40.6 / 35.7 / 47.1 / 26.4 | 35.2 / 36.6 / 45.6 / 26.6 | 1.03 / 0.97 | +7.6 / -9.6 |
| I15_11 | 122.8 / 129.0 / 122.7 / 110.8 | 112.0 / 129.4 / 127.5 / 112.1 | 6.56 / 6.85 | +10.9 / -13.6 |
| B20_11 | 60.3 / 56.5 / 67.5 / 38.5 | 48.2 / 54.5 / 59.0 / 40.6 | 7.13 / 5.74 | +14.9 / -15.4 |

6/6 pilots passed the key-movement check. 0/6 met all of the retained camera 170 targets. Sunward camera 26 near-white bow pixels were 0 / 0 under the two keys. The RTX 5080 bake and hosted checks were not run.

## Board pick on the PC

After review and GPU clearance, double-click `contrib/opus/pc/2569/contrast_pilots.bat` from the reviewed checkout. It uses `job_wrap` and `tmo.bat`, runs `ship_job`'s PAINT stage for Control and A, verifies the bake reports, converts to preview GLBs, checks what the bench loaded, and makes six stamped `look_bench` comparisons. Each has Today (installed), Control (same rebuild), and A at cameras 170 and 26 (`1560 x 713`). Nothing is installed or published.
