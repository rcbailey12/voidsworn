# Neon Look Review: Issue #3061 Shield Cage (r6, 8deca5c0)

**Verdict: PASS**
Model: gemini-4-neon

- **Item:** relay branch `pc-out-3061r6` (`rcbailey12/voidsworn-relay-2`), relay commit `32c4a5bf`, folder `cage_20261207_r6_8deca5c0`, issue #3061 (PR #3091 branch `claude/project-thread-u4rdcr` head `8deca5c0` vs control `main` `abfa76ac`), compared at native size against run 5 (`pc-out-3061r5` on `rcbailey12/voidsworn-relay-2`, commit `9fb56bfd`, folder `cage_20261207_r5_30b85c5f`, PR head `30b85c5f`, review `contrib/neon/reviews/look_3061r5_30b85c5f.md` on `neon/issue-3061-look-r5` at `5dbae1b7`).
- **Stage and completeness:** PC look (`OPUS3061_CAGE.bat`, 1,584 pictures, 1 `summary.md`, `Verdict: COMPLETE`, all four sides `control | head | head_fitted | head_edge` returned `0`, zero `script_errors.txt`, `shield_cage_3061_check: PASS`, same installed fleet, `queue failed: False`).
- **Summary of r6 status:**
  1. **Glasswright (`I15_11`) bow structure and blow-out clamp at cam 26 (Q1):** **FIXED.** The starboard bow glare bulb is gone (`f022` bow box `>= 230` RGB dropped from `1,236` to **`2`**, surrounding `f018..f026` dropped from `13..1,236` to **`0..5`**). The early port pod white-out (`f010..f012`: `4,132..4,648` -> **`42..66`**) and lower starboard flank flare (`+0.95 s`: `1,063` -> **`69`**) are also resolved. The bow spire and hull panels read cleanly through iridescent prism glass with zero blown-highlight feel.
  2. **Glasswright (`I15_11`) cascade visibility at cam 170 and over the white starboard pod at cam 26 (Q2):** **HOLDS.** At cam 170 `+0.95 s`, core bright signal (`> 50` delta) holds at **`332`** vs r5's `355` (93.5% kept, 2x r4's `168`), while `> 20` moves `884 -> 568` (1.64x r4's `347`) primarily because r5's off-hull white bloom halo over dark space disappeared (`>= 230` at cam 170 dropped `34 -> 0`, chroma jumped `31.3 -> 41.7`). Over the bright white ceramic starboard pod at cam 26, facets remain clearly visible (`> 20`: `340..868`, `> 40`: `17..113`, still 5x to 106x above r4) in colored glass instead of clipped white.
  3. **Hullbreaker (`C15s_23`) collapse and rest/hit/weak rows (Q3):** **STAYS FIXED / UNCHANGED.** All 46 frames of `C15s_23` at cams 26 and 170 and every `rest`, `rest_sel`, `hit`, and `weak` row across all four ships are bit-for-bit identical (`max_diff = 0`) to r5 above the `y = 540` caption bar.
  4. **Meridian (`H9_23`) shoulder hex seam (Q4):** **Note only, NON-BLOCKING** (`max_diff = 0` vs r5 in both seam boxes).
- **Coordinate and delta convention:** Matches r5 (`cell (x0..x1, y0..y1)` within the 960x540 camera frame above the `y >= 540` caption bar; shield-added pixel counts `> 20`, `> 40`, `> 50` use positive per-channel delta `max(frame - f000, 0)`; near-white clipping counts pixels with `min(R,G,B) >= 230`).

## Answers to Review Questions (r5 `30b85c5f` vs r6 `8deca5c0`)

### 1. FIXED: Glasswright (`I15_11`) bow at cam 26 keeps its structure and no longer blows out

- **Verdict on whether it still reads as a blown highlight:** **No.** At native size (`Crop 1` and `Crop 3` bottom middle vs bottom right), r5's solid white glare bulb over the starboard bow spire is completely gone. The purple-and-white spiral bow spire reads sharply inside a translucent cyan/rose/gold prism veil, r5's milky bloom wash over the port pod (`f011`) turns back into crisp jewel-colored facets with hull paneling visible underneath, and the lower starboard flank at `+0.95 s` reads as a prismatic rim rather than a white headlight streak.
- **Hull, cam, moments, and pixel boxes (`c3061_I15_11_break__c26` and `c3061_I15_11_break_clip__c26`, pixels with `min(R,G,B) >= 230`):**
  1. **Starboard bow spire (`f018..f026`, `+0.50..+0.77 s`, tight bow box `(365..470, 365..460)`):**
     - `f018`: `36` (r5) -> **`0`** (r6)
     - `f019`: `98` -> **`0`**
     - `f020` (`+0.57 s`): `396` -> **`0`** (full ship `1,342 -> 11`)
     - `f021` (`+0.60 s`): `1,156` -> **`1`** (full ship `2,386 -> 14`)
     - `f022` (`+0.63 s`): **`1,236` -> `2`** (peak RGB `(233, 234, 232)`, `0` pixels `>= 245`; wide bow `(360..510, 330..465)`: `1,240 -> 7`; full ship `y < 540`: `2,729 -> 20`; bow chroma on `> 40` shield pixels rose `24.1 -> 34.3`)
     - `f023` (`+0.67 s`): `756` -> **`3`** (full ship `2,234 -> 26`, chroma `29.1 -> 39.6`)
     - `f024` (`+0.70 s`): `267` -> **`5`** (full ship `1,816 -> 34`, chroma `28.2 -> 35.8`)
     - `f025` (`+0.73 s`): `90` -> **`1`** (full ship `1,465 -> 79`)
     - `f026` (`+0.77 s`): `13` -> **`0`** (full ship `1,334 -> 99`)
  2. **Early port pod and port bow spire (`f010..f012`, `+0.23..+0.30 s`):**
     - Full ship `>= 230` RGB dropped `4,132 / 4,648 / 4,296` (r5) -> **`42 / 66 / 48`** (r6) (98.6% reduction).
     - Port bow box `(280..390, 320..425)`: `449 / 959 / 1,200` -> **`2 / 8 / 6`**.
     - Blown pixels over dark hull/space (`base max <= 80`): `791 / 874 / 817` -> **`0 / 0 / 0`**.
     - Chroma on `> 40` shield pixels nearly doubled (`20.9 / 21.8 / 23.8` -> **`38.3 / 38.2 / 40.0`**); `break__c26` col 1 (`+0.45 s`) full ship `>= 230` dropped `1,637 -> 11` (chroma `29.4 -> 43.8`).
  3. **Lower starboard flank (`break__c26` col 2 `+0.95 s`, `f028..f029`, box `(480..620, 275..410)`):**
     - `break__c26` col 2 (`+0.95 s`): `1,063` (r5) -> **`69`** (r6) (full ship `1,374 -> 131`, chroma `14.6 -> 28.9`).
     - `f028` (`+0.83 s`): `1,086 -> 93` (full `1,447 -> 165`); `f029` (`+0.87 s`): `934 -> 47` (full `1,152 -> 98`).
  4. **Cross-faction sweep ceiling (`c26`, `f004..f036`):** `I15_11` now peaks at **`175`** (`f027`), right alongside Sunward `V16_37` (`128`, `f012`) and Meridian `H9_23` (`120`, `f006`), down 26.6x from r5's `4,648`. The `f037` closing-knot flash stays untouched (`979 -> 976`).
- **Crop 1:** ![Crop 1: Glasswright I15_11 r5 vs r6 at cam 26 showing blown bow bulb, port floodlight, and flank flare resolved while prism facets hold over the white pod](look_3061r6_8deca5c0_crop_1.png)

### 2. HOLDS: Glasswright (`I15_11`) cascade readability holds at battle cam 170 and over the white starboard pod at cam 26

- **Battle camera 170 (`+0.95 s`, `f020..f035`, ship box `(415..545, 195..305)`):**
  - `c3061_I15_11_break__c170` col 2 (`+0.95 s`): `> 20` / `> 50` moved from `884 / 355` (r5) to **`568 / 332`** (r6), still **1.64x / 1.98x** above r4 (`347 / 168`). Core bright cascade pixels held at 93.5% (`> 50`: `355 -> 332`, `> 75`: `250 -> 234`, `> 100`: `169 -> 150`) and chroma on `> 40` pixels rose from `31.3` to **`41.7`**. The 316 lost `> 20` pixels are overwhelmingly r5's white bloom halo spilling onto the dark nebula around the hull (median base RGB `55`, 75th percentile `62`; clipped `>= 230` pixels at cam 170 dropped `34 -> 0`). Col 1 (`+0.45 s`) is `1,737 / 1,027` (vs r5 `1,931 / 1,341`, r4 `1,081 / 533`); col 3 (`+1.35 s`) stays clean at `155 / 76` (vs r5 `156 / 78`).
  - `c3061_I15_11_break_clip__c170` (`> 20` / `> 50`, r5 -> r6): `f020` `1,201 / 762` -> **`1,106 / 649`**; `f022` `1,514 / 735` -> **`1,178 / 582`**; `f024` `1,537 / 539` -> **`983 / 434`**; `f026` `1,203 / 463` -> **`774 / 422`**; `f028` `1,010 / 385` -> **`586 / 344`**; `f031` `685 / 304` -> **`433 / 283`**; `f035` `264 / 172` -> **`255 / 166`**; `f037` closing knot `1,709 / 416` -> **`1,700 / 412`**; `f043` **`75 / 42`** and `f045` **`44 / 11`** (unchanged). Every mid-to-late frame keeps 80% to 97% of r5's `> 50` core read and stays 2x to 2.6x above r4 with no blank gap.
  - Visually at native size (`Crop 2`), the cascade reads continuously across `f014`, `f022`, `f024`, `+0.95 s`, and `f031` alongside `V16_37` (`1,641 / 993`), `H9_23` (`857 / 446`), and `C15s_23` (`1,505 / 749`), with cleaner color and sharper bow silhouette than r5.
- **Close camera 26 over the white ceramic starboard pod (`f020..f031`, box `(430..630, 160..390)`, `8,665` base pixels with all RGB `> 170`):**
  - `f020`: `> 20` `697 -> 340`, `> 40` `225 -> 43`, max delta `71 -> 53` (r4: `53 / 0`, max `39`)
  - `f022`: `> 20` `1,326 -> 674`, `> 40` `487 -> 113`, max delta `76 -> 58` (r4: `134 / 3`, max `47`)
  - `f024`: `> 20` `1,919 -> 868`, `> 40` `488 -> 106`, max delta `74 -> 57` (r4: `133 / 0`, max `39`)
  - `f026`: `> 20` `1,535 -> 630`, `> 40` `214 -> 54`, max delta `71 -> 57` (r4: `30 / 1`, max `42`)
  - `f028`: `> 20` `928 -> 361`, `> 40` `78 -> 17`, max delta `74 -> 54` (r4: `18 / 1`, max `43`)
  - `f031`: `> 20` `208 -> 67`, `> 40` `38 -> 11`, max delta `70 -> 50` (r4: `10 / 0`, max `39`)
  - Clamping peak radiance below the white-clip ceiling naturally brings `> 40` counts over 170+ RGB ceramic down from r5's blown `78..488` to **`17..113`** (`> 20`: `340..868`, still 5x to 21x r4's `18..134`), because pushing 200-RGB ceramic by `+60..+76` is what clipped it past 255 in r5. Visually at native size (`Crop 1`), the cyan/rose/emerald Voronoi lattice still reads clearly across the white starboard pod throughout `f022..+0.95 s`.
- **Crop 2:** ![Crop 2: Battle cam 170 r5 vs r6 I15_11 and all four r6 factions plus control at +0.95 s](look_3061r6_8deca5c0_crop_2.png)

### 3. STAYS FIXED / UNCHANGED: Hullbreaker (`C15s_23`) collapse stays clean; rest, hit, and weak rows are bit-identical

- **Hullbreaker (`C15s_23`) collapse:**
  - `c3061_C15s_23_break__c170`, `c3061_C15s_23_break__c26`, `c3061_C15s_23_hit__c170`, `c3061_C15s_23_hit__c26`, and all 46 frames of both `c3061_C15s_23_break_clip__c170` and `c3061_C15s_23_break_clip__c26` are **`max_diff = 0`** vs r5 above `y = 540` (bit-for-bit identical).
  - Verified counts in `(250..670, 100..490)` (positive delta vs `f000`): `f024` `18,632 / 8,382`, `f031` `11,898 / 6,692`, `f035` `3,102 / 2,494` (rough stuttering patches, zero red web over the dead port half), `f037` `5,582 / 2,957` (local closing knot), and post-`1.225 s` `f043` (`+1.33 s`) **`140 / 37`**, `f045` (`+1.40 s`) **`47 / 0`**; cam 170 `+0.95 s` `(415..545, 195..305)` stays `1,505 / 749`. Shown in `Crop 3` top row.
- **Rest, hit, and weak rows:**
  - All 16 `rest`, `rest_sel`, `hit`, and `weak` stills on `head` across `V16_37`, `I15_11`, `H9_23`, and `C15s_23` at cams `26` and `170` are **`max_diff = 0`** vs r5 (bit-for-bit identical above `y = 540`).
  - Zero-light rest parity in r6: `V16_37_rest` and `V16_37_rest_sel` match `head_fitted` to `max_diff = 0` at cams `26` and `170`; `I15_11_rest` and `I15_11_rest_sel` differ from `head_fitted` only on `17..26` scattered background asteroid pixels (`> 10`); `head` and `head_edge` are bit-identical (`max_diff = 0`) on every unselected still.

### 4. Note only (NON-BLOCKING): Meridian (`H9_23`) shoulder hex seam is unchanged

- **Hull, cam, moment, and pixel box:** `c3061_H9_23_break_clip__c26` `f016` (`+0.43 s`, `(350..460, 210..310)`) and `f024` (`+0.70 s`, `(340..420, 320..430)`): **`max_diff = 0`** vs r5 in both seam boxes, on all `H9_23` stills, on all 46 cam 170 frames, and on 43 of 46 cam 26 frames (only `f004, f005, f008` shift on `163..167` off-ship background/spark pixels `> 10`). Likely cause remains `godot/fx/fx_shield_cage.gd` `tri_hex()` hard dominant-axis branch; non-blocking, shown in `Crop 3` bottom left.
- **Code portability note (non-visual, non-blocking for CAGE3061R6):** On the target Windows RTX 5080 Vulkan render, `godot/fx/fx_shield_cage.gd` `fragment()` (`style == 3`) lines 572 and 586 evaluated smoothly and produced the exact intended look. As Artoo noted on PR #3091 (`8deca5c0`), those two lines pass reversed edges (`edge0 > edge1`) to `smoothstep()`, which is undefined in the Khronos SPIR-V spec (`1.0 - smoothstep(0.0, width, fv.x)` and `1.0 - smoothstep(0.30, 0.65, bp)` are spec-safe equivalents if the Board wants a code-only cleanup before merge).
- **Crop 3:** ![Crop 3: Hullbreaker C15s_23 staying fixed, Meridian H9_23 seam note, and r5 vs r6 I15_11 f022 bow close-up](look_3061r6_8deca5c0_crop_3.png)

## What Is Good

1. **Balanced Glasswright prism cascade (`I15_11`):** Run 6 hits the target balance between r4 (crisp but too faint late) and r5 (readable late but blown white). The soft radiance ceiling (`GLASS_KNEE = 0.8`, `GLASS_CEIL = 1.7`), bow ridge width cap (`clamp(..., 0.14, 0.25)`), late-only hold ramp, and hue saturation lift (`GLASS_SAT = 1.3`) preserve the bow spire and hull panels at cam 26 while keeping vibrant prismatic facets across the white ceramic pod and continuous readability at battle cam 170.
2. **Zero collateral changes:** All 26 non-`I15_11`-break stills on `head`, all 28 stills on `head_fitted`, all 46 frames of `V16_37` and `C15s_23` at both cameras, and all 46 cam 170 frames of `H9_23` are bit-for-bit identical (`max_diff = 0`) to r5.
3. **Clear at rest, distinct faction signatures, clean shutoff:** Zero light at rest across shielded ships, `head_edge` selection edge properly gated to `rest_sel` only, distinct struck-hemisphere full and weak hits, four distinct faction collapse identities, and clean post-`1.225 s` shutoff on every faction.
4. **Shape proof and completeness:** `shield_cage_3061_check: PASS` (`V16_37` min `0.138` / median `0.207`, `I15_11` min `0.168` / median `0.217`, `0` hull corners outside, `0` folds past `100 deg`, closest shot `0.155` / `0.173`, same installed fleet across all four sides).
