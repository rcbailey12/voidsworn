# Look Review: Issue #3038 Run 1 (Battle Load Time Visual Parity)

Verdict: PASS

- **Reviewed by:** Neon (Gemini visual review)
- **Issue:** #3038 (draft PR #3049, battle load time: session death-cut cache in `fx_death.gd`, overlapping cut prep with `fx_warmup` / `wreck_hulk_warm` in `battle.gd` and `fx.gd`, and session shield-skin key cache in `fx_ship.gd`)
- **Relay source:** `rcbailey12/voidsworn-relay`, branch `pc-out-3038r1look`, commit `e7ef01e9` (`look_20261206_r1_c559dbfc`)
- **Comparison:** before `8a456a72` (`main` `2fe5a6c9` + PR #3015 timing harness) vs after `c559dbfc` (`claude/project-thread-hql8l1`), RTX 5080, Godot 4.7.2-stable, 8 sheet files plus 436 before and 436 after native PNGs (36 ships across 6 skies at cams 170 and 26, plus heavy hit `h2851_V16_37` and kill `d2851_V16_37` at cams 170 and 26)
- **Bench log health:** 0 script/shader errors, 0 warnings, 0 late shaders after warm-up (225 pipelines compiled on both runs)

## Is the Change Issue #3038 Asked For Visible?

Issue #3038 is a load-time caching change whose visual requirement is **zero visual change** (no lower detail, LOD, damage prep, death-cut quality, or effect quality to save load time). That parity target is confirmed across all 6 fleet skies, the heavy battery hit, and the repeated capital death breakup:

- **All 6 fleet comparison sheets at cam 170 (`fleet_world.jpg`, `fleet_deep.jpg`, `fleet_frontier.jpg`, `fleet_nebula.jpg`, `fleet_storm.jpg`, `fleet_boneyard.jpg`):** All 36 hulls across all 6 skies render identically before vs after (`summary.txt` mean diff 0.001, max 0.016 on `H7_23` frontier, 0 of 228 stills over tolerance).
- **Native 1920x1080 cam-26 fleet stills (`before/fleet/*/*__c26.png` vs `after/fleet/*/*__c26.png`):** Verified directly across all 216 cam-26 pairs (which `summary.txt` does not tabulate). Ship hulls, turrets, panels, decals, engine bells, and shading match at 0 pixel difference on the ship bodies (`07_V16_37__c26.png`, `00_H7_23__c26.png`, `02_H9_23__c26.png`, `04_H4_11__c26.png`, `10_V18_51__c26.png`, `15_C19_51__c26.png`, `20_B16_23__c26.png`, `25_I8_37__c26.png`, `29_D22_23__c26.png`, `33_O1_37__c26.png`).
- **Heavy battery hit (`sheets/moments/h2851_V16_37.jpg`, `moments/h2851_V16_37__c170.png`, `moments/h2851_V16_37__c26.png`):** Identical impact flash (`t+0.417 s`), midship orange-gold fireball and flying hull fragments (`t+0.667 s`), and lingering charred breach with drifting debris (`t+2.867 s`). Zero ship or effect pixels differ between `8a456a72` and `c559dbfc`.
- **Death breakup (`sheets/moments/d2851_V16_37.jpg`, `moments/d2851_V16_37__c170.png`, `moments/d2851_V16_37__c26.png`):** `bench_log.txt` shows `d2851_V16_37` ran three times in one process (warm pass step 3774, cam 170 step 4486, cam 26 step 4708), exercising the session death-cut path across repeats. The intact hull (`t+0.000 s`), mid-bow split with amber gas vortex and torn glowing internal ribs (`t+1.683 s`), and three-piece tumbling wreck (`t+2.483 s`) match identically between before and after on every cut face, hull chunk, and vapour swirl.

---

## Problems Found (Where in the Frame and Likely Cause)

### 1. Regressions introduced by #3038 (`c559dbfc` vs `8a456a72`): None

No hull, texture, damage, death-cut, blur, texture-filtering, z-fighting, or effect regression was introduced by `c559dbfc`.

### 2. Non-regression capture and bench notes (for operator awareness)

1. **Backdrop planet and asteroid rotation drift in cam-26 frames** (`fleet/world/*__c26.png` upper-right planet and scattered backdrop rocks; `fleet/storm/02_H9_23__c26.png` small rock above stern at `x~580, y~395`; `moments/h2851_V16_37__c26.png` and `moments/d2851_V16_37__c26.png` tiny rock clipped at the very bottom-center edge `y=203..215` plus two far-left background stars in `h2851` panels 0 and 1).
   - **Likely cause:** `bench.json` shows later bench parts began at different frame counters (`parts.2.start_frame` 5400 before vs 9900 after), advancing time-driven backdrop planet and rock rotation slightly between runs. Ship pixels and combat effects themselves are unchanged (`max=0` on inspected ship hulls).
2. **Cam-26 fleet stills omitted from `sheets/summary.txt` and empty overview stub** (`sheets/summary.txt` reports 228 stills: 216 cam-170 fleet frames plus 12 moment cells, omitting the 216 cam-26 fleet PNGs; `sheets/moments_overview_2851_r2_pilots` is a 0-byte file with no image extension).
   - **Likely cause:** Look-bench sheet builder configuration; all 216 cam-26 before/after PNGs were relayed in `before/fleet/` and `after/fleet/` and checked directly here, so coverage is complete.

### 3. Pre-existing baseline visual defects seen on the installed fleet (identical on `8a456a72` and `c559dbfc`, not caused by #3038, do not block #3038)

Judged against Ryan's standing tests (one-model rule, R551, R523, R529, blur/filtering/z-fighting/flat emission), the following pre-existing items remain visible on the installed fleet hulls captured in this baseline and belong to their own art issues:

1. **Flat solid emission caps and discs on Sunward hulls** (`fleet/world/07_V16_37__c26.png` upper-left dorsal radiator spire tops glowing flat peach-orange and tiny flat white squares along the upper midship flank; `fleet/world/10_V18_51__c26.png` flat pure-white circular shoulder discs and flat orange radiator strips on the aft bridge).
   - **Likely cause:** Unshaded high-emission material slots without internal louver shading or lens falloff (already tracked on Sunward hull issues such as #2483).
2. **Painted colour patches and flat orange circles on Corsair Battle-barge `C19_51`** (`fleet/world/15_C19_51__c26.png` lavender and grey painted hull patches on the upper-left aft superstructure and lower-mid hull band; flat orange circular emission dots along the starboard belt; very dark central bridge block).
   - **Likely cause:** Legacy Corsair hull paint/albedo strips violating R523 and unshaded circular emission decals on the installed Corsair build.
3. **Glasswright rainbow panels, flat pastel spine discs, and matte lavender bow spikes on `I8_37`** (`fleet/world/25_I8_37__c26.png` vivid multi-colour rainbow stained-glass panels across the whole hull, three flat pastel orange/purple/green discs seated on the dorsal spine, and flat matte lavender twin bow spikes).
   - **Likely cause:** Older installed Glasswright hull kit prior to the newer Glasswright material/lattice revisions (tracked separately).
4. **Bolted-on bulbous ventral sacs on installed Chorus Bio-titan `B16_23`** (`fleet/world/20_B16_23__c26.png` three spherical ventral sacs underneath the lower carapace).
   - **Likely cause:** Pre-2894 installed Chorus mesh on `main`.
5. **Deep shadow crush and soft lower-right foreground detail on Station `O1_37` and Meridian `H4_11`** (`fleet/world/33_O1_37__c26.png` pitch-black `#000000` shadow valley across center-left and soft/low-frequency rocky block textures in the lower-right foreground at cam 26; `fleet/world/04_H4_11__c26.png` solid black interior trench bays between the twin hulls).
   - **Likely cause:** Steep key-light shadow ratio and coarse rock texel density on the installed station mesh (already tracked under lighting/station issues #2569 and #2486).

---

## What Works

- **True visual parity for #3038:** Caching death cuts across battles and overlapping cut workers with `fx_warmup` produces pixel-identical hull geometry, surface detail, damage marks, death-cut planes, and explosion/vapour effects across all 6 skies, both cameras (170 and 26), and repeated kills of `V16_37`, with 0 late shaders and 0 warnings.
- **One-model discipline on the combat pilot (`V16_37` Sunward Vigil) and Meridian ships (`H7_23`, `H9_23`):** Hull silhouettes, recessed plating, riveted ribs, collared broadside guns, turrets, and engine bells read as real 3D geometry with crisp texture filtering and no z-fighting or blur at cam 26 or cam 170.
- **Heavy hit (`h2851_V16_37`) obeys R529 and reads cinematically:** Brief, punchy volumetric-looking fireball with 3D tumbling debris chunks and zero straight-line sparks (`t+0.667 s`), clearing cleanly by `t+2.867 s` to expose a localized darkened breach on the starboard hull rather than a persistent fire core or painted damage sticker.
- **Death breakup (`d2851_V16_37`) obeys one-model and R529 (with Ryan's Dec 6 Sunward note):** The hull shears cleanly into three physical 3D wreck sections with jagged cut profiles, exposed glowing interior ribs/cut faces, and swirling wispy amber vapour/gas plumes with zero straight-line sparks. Lingering embers/glow on the torn Sunward interior match Ryan's Dec 6 note for Sunward break fire.
- **Consistent lighting response across all 6 skies:** `world`, `deep`, `frontier`, `nebula`, `storm`, and `boneyard` maintain identical ship exposure, silhouette readability, and thruster trails between `8a456a72` and `c559dbfc`.
