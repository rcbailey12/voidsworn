# Neon look review: issue #3065 trim + mask pilot (run 3)

Verdict: FIX FIRST

Item: issue #3065 (trim packet, R554), PR #3092 head `fc430271` (`claude/project-thread-n8s1ya`) vs control `main` `b10a15de` and run 2 head `54c6f8e9`.
Relay (r3): `voidsworn-relay-2` branch `pc-out-3065r3` (`bc506341916f5c937df996303da7122fce1eb637`), folder `trim_20261207_r3_fc430271`, job `OPUS3065_TRIM.bat`, `summary.md` COMPLETE, `head/script_errors.txt` and `control/script_errors.txt` empty, `head/look.txt` 12 stills / 0 warnings / 0 late shaders.
Relay (r2 comparison): `voidsworn-relay` branch `pc-out-3065r2` (`d4508ef71e04d7fccd861948bb6fa75bf9bdc422`), folder `trim_20261207_r2_54c6f8e9`.
Pilot side copies (`relay_in/pc-in-3065r1`, pin `61db7eb7`, 16-sample Stage A cloud bake): as in r2, `V16_37` and `I15_11` carry Stage A pre-r22 / cane-rib geometry rather than `b10a15de`'s installed meshes; macro mesh differences are not counted below.

Pixel coordinates for `look_bench` 3-frame strips (`2880x638`, three `960x540` cells above the caption bar) are given in cell-local pixels (`0..959`, `0..539`) with strip `x` in parentheses.

Crops (native 1:1 side-by-side):
- `contrib/neon/reviews/look_3065_trim_r3_crop_1.png` (`V16_37` death c26 breakup: r3 intact f0 vs r2/r3/control wreck f2)
- `contrib/neon/reviews/look_3065_trim_r3_crop_2.png` (`I15_11` death c26 f0 pigment and f1 fracture web: r2 vs r3 vs control)
- `contrib/neon/reviews/look_3065_trim_r3_crop_3.png` (`I15_11` death c26 breakup: r3 intact f0 vs r2/r3/control wreck f2)

## Answers to review questions

### 1. BLOCKING (still fails): Do wreck chunks keep trim detail on breakup (`V16_37` and `I15_11`, `t3065_*_death`, cams 26 and 170, frame 3 at `+2.0s`)?
**No.** Commit `0e8575aba` restored part-space box-projection coordinates (`tm_p`), so `V16_37` recovers a barely perceptible 1 to 2/255 albedo grain whisper against r2, **but the trim normal relief (`grad`) drops by roughly 14.5x on breakup on both ships**. Because normal perturbation carries almost all of the hammered-iron grain/scuff/chip bite on `V16_37` and 100% of the hammered-glass relief on `I15_11`, the wreck chunks still lose their trim look on breakup.

- **Ship / row / camera / frame / pixel box:**
  - `V16_37`, `t3065_V16_37_death`, cam 26, frame 3 (`+2.0s`, cell 2): bow chunk `x=340..455, y=325..435` (strip `x=2260..2375`), mid-hull chunks `x=435..565, y=225..355` (strip `x=2355..2485`), stern chunk `x=495..610, y=155..265` (strip `x=2415..2530`).
  - `V16_37`, `t3065_V16_37_death`, cam 170, frame 3 (`+2.0s`, cell 2): breakup silhouette `x=455..535, y=200..280` (strip `x=2375..2455`).
  - `I15_11`, `t3065_I15_11_death`, cam 26, frame 3 (`+2.0s`, cell 2): port bow chunk glass pane `x=315..385, y=315..405` (strip `x=2235..2305`), port aft chunk glass pane `x=390..465, y=240..320` (strip `x=2310..2385`), and starboard twin-hull chunks `x=400..560, y=260..415` (strip `x=2320..2480`).
  - `I15_11`, `t3065_I15_11_death`, cam 170, frame 3 (`+2.0s`, cell 2): breakup silhouette `x=445..545, y=195..295` (strip `x=2365..2465`).
- **What reads worse than intact and control:**
  - `V16_37` (crop 1): comparing `r3` intact frame 1 (`+0.6s`) against `r3` wreck frame 3 (`+2.0s`), the bow, mid-hull, and stern outer plating still collapses from crisp forged-iron hammered grain, scuffs, and edge-wear bite into smooth clay-like grey nearly identical to r2 (`r3` vs `r2` on bow: `mean_diff = 0.73`, `p90 = 2/255`; stern: `mean_diff = 0.61`, `p90 = 2/255`; bow Laplacian drops from `19.02` on `r3` intact f0 to `13.24` on `r3` wreck f2, vs `13.11` on `r2` wreck f2, while control holds `25.95 -> 24.74`). At cam 170 frame 3, the broken bow and stern chunks remain noticeably flatter grey than intact and control.
  - `I15_11` (crop 3): while the emerald/amber/blue/violet stained-glass pigment now survives breakup cleanly, the hammered-glass normal detail (`tm_d2`) drops out on the separated chunks. Compare `r3` intact f0 (`x=330..425, y=275..365`, crisp faceted hammered-glass specular sparkles, glass Laplacian `44.13`, `p90 = 105.7`) against `r3` wreck f2 (`x=315..385, y=315..405` and `x=390..465, y=240..320`), where the glass panes turn smooth and glassy-flat.
- **Likely cause (`godot/render/trim_mask_material.gd`, `SHADER_CODE`, `fragment()`, lines 166 to 171):**
  - On an intact ship (`wreck_part_space == false`), `godot/render/ship_view.gd` `_fit()` scales the hull node by `k` (~`14.5` for Cruisers), so `mat3(MODEL_MATRIX)` carries a scale factor of `~14.5`. Line 170 (`vec3 gv = mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX) * grad;`) does not normalize `mat3(MODEL_MATRIX)`, so intact Cruiser surfaces implicitly amplify `grad` by `~14.5x` (turning `trim_voidsworn_grain.png` R,G `std = 5.2/255` and `trim_ithar_hammer.png` R,G `std = 13.7/255`, alpha constant `128`, into strong visible hammered relief).
  - On a wreck chunk (`wreck_part_space == true`), `godot/fx/fx_death.gd` `_cut_surface()` bakes `pose` (including its `14.5x` scale) into the mesh vertices, so the `fx_wreck_*` node has unit scale (`length(MODEL_MATRIX[0].xyz) == 1.0`). Line 168 (`grad = transpose(wreck_normal_to_part) * grad / max(length(wreck_normal_to_part[0]), 1e-5);`) divides out `pose`'s `14.5` scale, leaving `gv` **14.5x weaker** on every wreck chunk than on the intact hull.
  - Note for the fix: normalizing `mat3(MODEL_MATRIX)` on the intact path as well (so intact and wreck share the exact same unit-basis transform) and applying a fixed normal gain (or `tm_length` / `ref_length = 14.5`, or baking the target slope in `tools/blender/kits/shared/trim_mask.py`) will both fix wreck chunks and prevent intact trim normal strength from scaling by ship length across classes (Squadron ~3.8x vs Cruiser ~14.5x vs Dreadnought ~25x).

### 2. PASS (r2 blocker 2 resolved): Does `I15_11` keep its stained-glass pigment through death power-down (frames 1 and 2) and show the pre-break glass fracture web?
**Yes.** Both halves of r2 blocker 2 are cleanly fixed in `fc430271` (`godot/render/trim_mask_material.gd` `hull_emission_energy` + `tm_dye()`, `godot/fx/fx_death.gd` `power_material()` lines 4657 to 4667).

- **Ship / row / camera / frame / pixel box (crop 2):**
  - `I15_11`, `t3065_I15_11_death`, cam 26, frame 1 (`+0.6s`, cell 0) and frame 2 (`+1.2s`, cell 1): hull glass panes `x=320..625, y=140..405` (strip `x=320..625` and `x=1280..1585`).
  - `I15_11`, `t3065_I15_11_death`, cam 170, frames 1, 2, 3 (`+0.6s`, `+1.2s`, `+2.0s`): ship and breakup silhouette `x=445..545, y=195..295` (strip `x=445..545`, `1405..1505`, `2365..2465`).
- **Evidence:**
  - **Stained-glass pigment preserved:** On frame 1 (`+0.6s`), r2's dead muddy brown/olive panes are replaced by rich reflective emerald, sapphire, amber, and violet glass across both twin hulls (`sat_cool_glass` rises from `562` in r2 to `1,789` in r3; `bright_gb` rises from `519` to `1,227` at f0, `526` to `2,221` at f1, and in the r2-review port breakup box `x=290..480, y=140..420` at f2 from `327` to `940`). Cam 170 frames 1, 2, and 3 read cleanly with stained-glass colour matching the intact hull.
  - **Pre-break glass fracture web restored:** On frame 2 (`+1.2s`), crisp pale cyan/white fracture webs crack across the stained-glass panes on both twin hulls at cam 26 (`f1 - f0` brightening `>30` jumps from `518 px` in r2 to `4,023 px` in r3, matching control's `5,476 px` proportionally to the Stage A cane-rib pane area) and read cleanly at cam 170.

### 3. PASS (no regressions): Did anything else regress against r2 (rest and hit rows at both cams, memory probes in `summary.md`)?
**No regressions.**
- **Rest and hit rows (`V16_37` and `I15_11`, cams 26 and 170, all frames):** Ship-only boxes are pixel-identical to r2 (`mean_diff <= 0.0006`, `0` pixels `>15` on `t3065_V16_37_rest`, `t3065_V16_37_hit` f0/f1/f2, `t3065_I15_11_rest`, and `t3065_I15_11_hit` f0/f1/f2 at both cams). Hit fragments on both ships remain identical to r2 and match the struck hull tint.
- **Expected `main`-merge differences (not regressions):** PR #3092 merged newer `main` (`3f1855312`) between r2 (`54c6f8e9`) and r3 (`fc430271`). Two visible differences stem solely from `main`: (a) background backdrop asteroid positions shifted slightly, and (b) issue #3047 (`godot/fx/fx_hull.gd` line 521) intentionally removed the old blocky 3D-hash orange plating embers from `fx_scorch`, so `r3` death frame 3 no longer shows those blocky orange squares on the outer plating that still appear on `b10a15de` control and `54c6f8e9` r2.
- **Memory probes (`summary.md` and `head/probe/*_trim_probe.json`):** Identical to r2 on the RTX 5080:
  - `V16_37`: `139.4 MB` control (`146,130,432 B`) -> `18.7 MB` pilot (`19,613,184 B`, `87%` less).
  - `I15_11`: `38.0 MB` control (`39,865,856 B`) -> `17.4 MB` pilot (`18,210,816 B`, `54%` less).
- **Non-blocking carry-forward (Stage B watch):** `V16_37`'s `512x512` parts map still carries dark banding on the bow muzzle neck (`x=340..385, y=340..385` c26 rest) and dorsal bridge towers (`x=520..585, y=155..220`); check in Stage B's 64-sample PC bake on the r22 hull.

## What is good

- `I15_11` death power-down pigment (`f0`, `f1`, `f2`) and pre-break glass fracture web (`f1`) both work cleanly on top of the trim shader at cam 26 and cam 170 with zero emission-map overhead (`tm_dye()`).
- `V16_37` and `I15_11` intact rest, hit, pre-break strain (`V16_37` f0/f1), hit fragments, and probe stills all stay sharp and clean with zero fallback warnings, zero late shaders, and zero script errors.
- Memory savings hold steady (`87%` on `V16_37`, `54%` on `I15_11`).
- Once `godot/render/trim_mask_material.gd` lines 166 to 171 match normal-tilt scaling between intact hulls and unit-scale wreck chunks, both r2 blockers will be closed.

## Coverage (native size, r3 vs r2 vs control)

- `V16_37`: `t3065_V16_37_rest` (c170, c26), `t3065_V16_37_hit` f0/f1/f2 (c170, c26), `t3065_V16_37_death` f0/f1/f2 (c170, c26), plus `head/probe/V16_37_pilot_c26.png` and `V16_37_trim_probe.json`.
- `I15_11`: `t3065_I15_11_rest` (c170, c26), `t3065_I15_11_hit` f0/f1/f2 (c170, c26), `t3065_I15_11_death` f0/f1/f2 (c170, c26), plus `head/probe/I15_11_pilot_c26.png` and `I15_11_trim_probe.json`.
