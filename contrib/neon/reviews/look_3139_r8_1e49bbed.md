# Neon Look Review: Issue #3139 Meridian Deaths Run 8 (PR #3204, 1e49bbed vs 9a3a77d6 and r7 51f9cb66)

Verdict: PASS
Model: gemini-4-neon

## Executive Summary

PR #3204 (`1e49bbed`, installing `BAKE3139R8` `1b17391c` 4-variant tapered arc pack plus `#3503` run 2 receipt gate and `blast_shadow` over the run 7 sheets) fulfills every point of Ryan's run 8 direction ("Thinner tips and also there should be more than one bolt/arc, no? It looks slightly odd with 1 bolt and is easy to miss at distance compared to a larger explosion") with zero regressions against `main` (`9a3a77d6`) or run 7 (`51f9cb66`), and is ready for Ryan to review the Meridian `H10_23` death clips.

1. **PASS (Criterion 1, Tapered Bolts and Thinner Forks):** `BAKE3139R8` (`lw_arc_meridian_death`, `1536x1536`, `optix-full`, `variants = 4`, 4x4 layout: `V0 SWEPT`, `V1 ARCH`, `V2 TWIN`, `V3 WHIP`) replaces run 7's uniform glowing tubes (`root wA = 14.9..15.8 px` vs `tip wA = 11.8..15.2 px`) with strongly tapered bolts (`6.1x` to `8.8x` root-to-tip taper across the four peak cells: `V0 f01` `19.2 -> 3.1 px`, `V1 f05` `32.8 -> 5.4 px`, `V2 f09` `25.6 -> 2.9 px`, `V3 f13` `19.0 -> 2.8 px`). Forks are thinner than their parent trunks and taper to needle tips, curved ionization corona hugs every kink with zero straight halo cards and zero detached fork dots (`comps = 1` on all four leader cells `f00`, `f04`, `f08`, `f12`), and even run 7's `128` low-RGB high-alpha overlap pixels drop to `0`.
2. **PASS (Criterion 2, Multi-Bolt Clusters):** Single lone bolts at the split and torn-face beats are replaced by staggered multi-bolt clusters using all four variants (`SPLIT_ARCS` 4 staggered bolts at `f069..f078`, sustained cross-gap arcs `f079..f083`, and `TICKS = [0.52, 0.88, 1.30, 1.75]` with `TICK_COUNTS = [4, 4, 3, 3]` across `f086..f093`, `f100..f106`, and `f113..f120`). Pre-split seam beats stay tight (1 bolt early, building to 2 staggered seam bolts on late beats `idx >= 4`).
3. **PASS (Criterion 3, Battle Camera `c170` Readability Without `c26` Blowout):** At native 1x battle camera `c170` (`f068..f092` and late ticks `f103`, `f116..f118`), the multi-bolt cage reads immediately as electrical discharge beside the split explosion (`elec` cyan-blue pixels rise `236 -> 346` at `f072`, `220 -> 353` at `f073`, `196 -> 315` at `f074`, `176 -> 256` at `f076`, `28 -> 85` at `f080`, `12 -> 141` at `f117`, `60 -> 186` at `f118`; `481..629` px `>15` over run 7 across `f069..f076`). At 1:1 close-up `c26`, clipped near-white pixels (`R,G,B > 235`) actually decrease vs run 7 (`f069` `22` vs `26`, `f073` `5` vs `46`, `f074` `1` vs `5`, `f075..f092` `0..1`), with zero white-blob blowout.
4. **PASS (Criterion 4, `#3503` Run 2 Blast Shadow):** `H10_23`'s hard core flash (`f069..f072`) casts clean, physical directional occlusion shadows behind the port/starboard turrets, central spine, and aft superstructure (`3,849` shadowed aft pixels at `f069`, `min dL = -117`, decaying smoothly `2,949 -> 1,747 -> 530 -> 4` across `f070..f073`) with zero shadow acne or light flicker.
5. **PASS (Criteria 5 & 6, Untouched Layers, Parities, and RULEBOOK 6.9a):** All 12 PNGs for `flash`, `pop`, `sparks`, and `smoke` plus `arc flow` are SHA-256 byte-identical to run 7 (`51f9cb66`); `arc color` and `arc thickness` match the `BAKE3139R8` receipt byte-for-byte (`registry_gate.txt` PASS). `H10_23` intact hull, `f095` smoke, `f130` torn-face pop, `f144`/`f150` wreck pose, and `V17_37` Sunward standard all show `0` changed hull/wreck/VFX pixels (an async `world_bakes_v3` cache warm on `head` affects only the background planet and floating rock chips; noted below). Zero new plain code-drawn shapes were added anywhere in `godot/` or `meridian_recipe.py`.

---

## Scope, Relays, and RULEBOOK 6.9a Audit

- **PR and commits:** PR #3204 (`claude/project-thread-91x2ho`) head `1e49bbed` (`1e49bbed5f0b569584af37f09400ad1b32989126`, installing `BAKE3139R8` atop `#3503` r2 `d40f869f` and run 8 build `e4c6fa80`) vs control `main` `9a3a77d6` (`9a3a77d647332baeacf5a4131339f10e934427f4`) and run 7 head `51f9cb66` (`look_3139_r7_51f9cb66.md` on `neon/issue-3139-r7-look`).
- **Relay (a) Arc Bake:** `rcbailey12/voidsworn-relay-2`, branch `pc-out-opus3139bake-r8` at `1b17391c` (`1b17391c6b99b44cee2e4c34a654478c47756995`), folder `out_20261209_101441_32697/` (`meridian_death_review_3139r8_bake.png`, `pack/meridian_event.json`, `render.txt`). Blender 4.5.14 LTS OptiX 64 samples, `1536x1536`, `optix-full`, `partial_layers: ["arc"]`, `variants: 4`, `max_alpha_per_frame` `229..255`.
- **Relay (b) Death Pilot:** `rcbailey12/voidsworn-relay-2`, branch `pc-out-3139r8` at `e3adb2b5` (`e3adb2b56b4ca68ad91bef0a71d4ee9160f641f3`), folder `death_20261209_r8_1e49bbed/` (`README_pc.md`, `summary.md` Verdict: COMPLETE, `INCOMPLETE: False`, `queue failed: False`, `Missing: none`, `616` pictures, `4` MP4 clips, same installed fleet, `script_errors.txt` `0` bytes on both sides, `look.txt` `0` failures/errors on both sides, `registry_gate.txt` `PASS: meridian_death registry gate (optix-full, 5 layers, 15 files verified, receipt 3 files for [arc])`).
- **Ship hull baseline:** PR #3204 edits zero ship meshes or textures; `H10_23` intact hull (`f003`, `f009`) and `V17_37` (`+0.1 s` to `+2.0 s`) are pixel-identical on the hull and cracks between `head`, `control`, and run 7, so the `Ships` bar group is `n/a`.

### RULEBOOK 6.9a Authored-Sheet Gate and Byte-Identity Proof

| Layer in Meridian Death | Installed on PR #3204 (`1e49bbed`) | SHA-256 vs Run 7 (`51f9cb66`) and Receipt | Matched in Pilot Frames (`e3adb2b5`)? | 6.9a Verdict |
|---|---|---|---|---|
| **Split discharge (`flash`)** | `lw_flash_meridian_death` (`1536 px`, `optix-full`, `flow=false`) | Byte-identical (`color 2d15035ab6ee`, `flow b8882c8fd68d`, `thickness 071eb5bed6fb`) | Yes: `c26`/`c170` `f069..f076` live 6-strand crackling discharge, zero bare oval or white blob. | **PASS** |
| **Busbar arcs & ticks (`arc`)** | `lw_arc_meridian_death` (`1536 px`, `optix-full`, `flow=false`, `variants=4`) | `color c21fbf68dd8e` (`495,926 B`) and `thickness acf32b57eb2a` (`485,572 B`) match `BAKE3139R8` receipt; `flow b8882c8fd68d` (`12,754 B`) byte-identical | Yes: tapered 4-variant bolts in pre-split seam (`f018..f068`), 4-bolt split cluster (`f069..f083`), torn-face/gap clusters (`f086..f093`, `f100..f106`, `f113..f120`). Curved corona only; zero straight `_glow_card` bar; zero plain code shapes. | **PASS** |
| **Capacitor pops (`pop`)** | `lw_pop_meridian_death` (`1536 px`, `optix-full`, `flow=false`) | Byte-identical (`color 13862eb22356`, `flow b8882c8fd68d`, `thickness 161269d8849d`) | Yes: pre-split beats (`f017..f068`) and torn-face pops (`f095`, `f130`: `0` px `>25` vs r7 outside backdrop rocks). | **PASS** |
| **Sparks & glints (`sparks`)** | `lw_sparks_meridian_death` (`1536 px`, `optix-full`, `flow=false`) | Byte-identical (`color a6f2cbb2088a`, `flow b8882c8fd68d`, `thickness c0b7efced64f`) | Yes: pre-split flecks (`f018..f060`) and curved tapered split streaks (`f073..f080`, `SPARK_SHARE = 0.32`). | **PASS** |
| **Coolant / ozone vent (`smoke`)** | `lw_smoke_meridian_death` (`1536 px`, `optix-full`, `flow=true`) | Byte-identical (`color 5ca14eb67a5f`, `flow 4f9636e3cbbb`, `thickness 079ae195c9f5`) | Yes: dark steel-slate Mantaflow vapor fills parting cavity (`f076..f126`; `f095` `max_diff = 8`, `0` px `>15` vs r7 outside backdrop rocks). | **PASS** |
| **Lights, blast shadow & hull** | Cold point lights (`blast_shadow = true` on cruiser/capital hard flash, `d40f869f`) + `H10_23` GLB cut meshes | Unchanged RNG path | Clean occlusion shadows on `f069..f072`; exact wreck-pose parity (`0` diff px `>15` on ship/debris at `f150`). | **PASS** |
| **Shared carryover: `SEAM_TELL`, `SH.TEAR`, `split_gas`** | Unchanged shared code in `pilot.gd:SEAM_TELL`, `fx_death.gd:_tell`, `fx_death.gd:_vent_split_face` | Unchanged (out of PR #3204 scope) | Still listed in PR #3204 body; tracked in issue #3376 / PR #3381. | **NOTE (issue #3376 / PR #3381)** |

---

## Arc Rebake Atlas Audit (`BAKE3139R8`, `1b17391c`, 1536x1536 `optix-full`)

- **4x4 variant packing (`variants = 4`):** Row 0 `V0 SWEPT` (`f00..f03`), Row 1 `V1 ARCH` (`f04..f07`), Row 2 `V2 TWIN` (`f08..f11`), Row 3 `V3 WHIP` (`f12..f15`), each progressing cleanly across `leader -> peak -> crackle -> cool`.
- **Measured root-to-tip taper (column-averaged active alpha height `A > 30` at 12% root vs 88% tip on each peak cell):**
  - `r7` baseline (`f03`, `f07`, `f09`): `15.1 -> 13.5 px` (`1.1x`), `15.8 -> 14.2 px` (`1.1x`), `13.2 -> 11.8 px` (`1.1x`) (uniform glowing tube).
  - `r8 V0 SWEPT (f01)`: `19.2 -> 3.1 px` (**6.2x taper**, `5,163` px `>15`).
  - `r8 V1 ARCH (f05)`: `32.8 -> 5.4 px` (**6.1x taper**, `5,541` px `>15`).
  - `r8 V2 TWIN (f09)`: `25.6 -> 2.9 px` (**8.8x taper**, `5,096` px `>15`).
  - `r8 V3 WHIP (f13)`: `19.0 -> 2.8 px` (**6.8x taper**, `4,482` px `>15`).
- **Clean alpha, connectivity, and borders:** Border max alpha `b1 = 0`, `b2 = 0`; neutral flow `127/127`; full thickness range `0..255`; smooth 8-bit gradients (`unique(R,G,B,A) = (245, 227, 192, 255)` on `A > 0`). All four leader cells (`f00`, `f04`, `f08`, `f12`) are `1` single connected component with zero detached fork dots. Run 7's `128` low-RGB high-alpha overlap pixels (`A > 120, maxRGB < 120`) drop to **`0`** across all 16 cells.

---

## Per-Camera and Per-Moment Tables (Main vs Run 7 vs Run 8)

### Camera 170 (Battle Camera, Judged First at Native 1x per RULEBOOK 6.1)

| Moment (`H10_23` / `V17_37`) | Main (`9a3a77d6`) | Run 7 (`51f9cb66`) | Run 8 (`1e49bbed`) | Verdict |
|---|---|---|---|---|
| **+0.1 s, +0.3 s** (`f003`, `f009`) | Intact baseline hull. | Identical hull (`0` px `>15`). | Identical hull (`0` px `>15` vs main and r7 outside async backdrop rock). | **PASS** |
| **+0.6 s** (`f018`, `f019`) | Tiny stray port cotton dot. | Beat 0 port pop + seam arc (`20..22` px `>25`). | Same crisp beat 0 port pop + tapered seam arc (`26..38` px `>25` vs main; `3` px `>25` vs r7). | **PASS** |
| **+1.2 s, +2.0 s** (`f036`, `f060`) | Blown-out white bow wash + detached port cotton ball. | Crisp electric-blue seams + single authored seam arcs. | Equally clean blue seams + tapered seam arcs, building from 1 to 2 staggered seam bolts on late beats (`idx >= 4`). | **PASS (note #3376)** |
| **+2.27 s to +2.53 s** (`f068..f076`, split) | Broad pale-blue 3303 billows shrouding foredeck (with `#3085` blast shadow). | Narrow tight blue-white flash bar inside cut; subtle at battle distance. | **Major upgrade (Crop 2):** 4-bolt staggered tapered discharge cage frames and flanks the split flash (`elec` `236 -> 346` at `f072`, `220 -> 353` at `f073`, `196 -> 315` at `f074`, `176 -> 256` at `f076`; `481..629` px `>15` vs r7), reading unmistakably as electrical discharge at 1x battle camera alongside clean blast shadow. | **PASS** |
| **+2.60 s to +2.83 s** (`f078..f085`, gap & smoke) | Dark open gap, fading 3303 cloud. | Curved sparks fade quickly into quiet dark slate smoke (`f080` `elec = 28`). | Sustained tapered gap bolts bridge the opening cavity (`f078` `elec = 98` vs `41`, `f080` `elec = 85` vs `28`, `175` px `>15` vs r7) over unchanged dark steel-slate coolant smoke (`f084..f085`). | **PASS (note #3376)** |
| **+2.97 s to +3.07 s** (`f089..f092`, busbar beat 1) | Quiet drifting halves. | Single lone port bolt (`f090`), easy to miss at distance. | **Major upgrade (Crop 2):** Multi-bolt port cluster (`f089..f092`, `256` px `>15` vs r7 at `f090`) reads clearly at 1x battle camera with distinct staggered silhouettes. | **PASS** |
| **+3.33 s to +3.93 s** (`f100..f119`, late clusters) | Quiet drifting wreck. | Single narrow vertical tick at `f101..f103` and `f114..f116`; dead by `f118`. | **Major upgrade (Crop 2):** Multi-bolt staggered clusters crackle across the widening gap (`f103` `231` px `>15`, `f116` `408` px `>15`, `f118` `369` px `>15` vs r7; `elec` `12 -> 141` at `f117` and `60 -> 186` at `f118`). | **PASS** |
| **+4.33 s to +5.00 s** (`f130..f150`) & **`V17_37`** | Reference baseline. | Clean `f130` pop; exact parity. | Identical `f130` pop (`0` px `>25` vs r7), exact wreck-pose parity (`f144`, `f150` `0` diff px on ship/debris), and unchanged `V17_37` hull and cracks. | **PASS** |

### Camera 26 (Close-Up Zoom, 1:1 Full-Size Inspection per RULEBOOK 6.1 and Ryan's Bar Item 14)

| Moment (`H10_23` / `V17_37`) | Main (`9a3a77d6`) | Run 7 (`51f9cb66`) | Run 8 (`1e49bbed`) | Verdict |
|---|---|---|---|---|
| **+0.1 s, +0.3 s** (`f003`, `f009`) | Intact baseline hull. | Identical hull. | Identical hull (`0` px `>15` vs main and r7 outside async backdrop planet/rocks). | **PASS** |
| **+0.6 s** (`f018`, `f019`) | Detached white port cotton dot. | Beat 0 port pop + sparks + uniform-width seam arc. | Same live beat 0 pop + sparks with cleaner tapered seam arc (`f018..f019`: `38..45` px `>25` vs r7); reads clearly beside `V17_37 +0.6 s`. | **PASS** |
| **+1.2 s, +2.0 s** (`f036`, `f060`) | Detached port puff + blown-out white bow wash. | Crisp pops, flecks, and single seam arcs (`f036`, `f060`). | Crisp pops and tapered seam arcs building to 2 staggered bolts on late pre-split beats (`f053`); shared `SEAM_TELL` & `SH.TEAR` noted for #3376. | **PASS (note #3376)** |
| **+2.30 s to +2.43 s** (`f069..f073`, split & blast shadow) | Wide pale-blue 3303 billows + `#3085` blast shadow (`2,983` shadowed aft px vs r7 ctrl). | Tight crackling split discharge, no blast shadow (flash leaks through turrets/bulkheads); `46` white-clipped px on `f073`. | **Major upgrade (Crop 3):** 4 staggered tapered bolts (`V0..V3`) fan cleanly across the split with **zero white-blob blowout** (`wht > 235`: `22` vs `26` at `f069`, `5` vs `46` at `f073`), while `#3503` r2 `blast_shadow` cleanly shadows the turrets, bridge spine, and aft superstructure (`3,849` aft px at `f069`, `min dL = -117`, smooth decay through `f073`). | **PASS** |
| **+2.47 s to +2.77 s** (`f074..f083`, sparks & opening tear) | Fading 3303 cloud; open ribs by `f078`. | Fine curved sparks + single arc fading by `f078`; empty gap `f079..f083`. | Unchanged curved sparks (`SPARK_SHARE = 0.32`) plus tapered multi-bolt arcs crackling cleanly across the parting cavity (`f074..f083`, `wht = 0..1`, Crop 3) as dark slate coolant vapor rises. | **PASS** |
| **+2.80 s to +3.17 s** (`f084..f095`, smoke & beat 1 cluster) | Open ribs, no coolant mist, no late arcs. | Dark slate smoke (`f084`), then **one lone uniform bolt** (`f089..f091`), quiet `f095` pop. | **Major upgrade (Crop 4):** Unchanged dark slate smoke (`f095` `max_diff = 8`, `0` px `>15` vs r7) paired with a staggered 3-to-4-bolt tapered cluster (`f086..f093`, thick hot roots tapering to hairline tips and fine forks across the port tear); clean fade on `f093`. | **PASS (note #3376)** |
| **+3.33 s to +4.00 s** (`f100..f120`, beats 2 & 3 clusters) | Quiet drifting halves. | Single lone uniform vertical bolt at `f101..f103` and `f114..f116`. | **Major upgrade (Crop 4):** Distinct staggered tapered clusters across every beat: branched cross-gap cluster (`f100..f106`, peaking `f103..f105`) and 3-bolt cascade anchored on aft tear face, bow port rim, and starboard tumbling section (`f113..f120`, peaking `f116..f118`), all with zero straight halo bars, zero detached dots, and clean fade by `f121`. | **PASS** |
| **+4.33 s to +5.00 s** (`f130..f150`) & **`V17_37`** | Reference baseline. | Crisp `f130` pop; exact parity. | Identical `f130` pop (`0` px `>25` vs r7), exact wreck/debris RNG parity (`f144`, `f150` `0` diff px on ship/debris), and unchanged `V17_37` hull and golden cracks (`max_diff = 0` on ship silhouette). | **PASS** |

---

## Problems and Non-Blocking Notes (Picture, Pixel Box, and Likely Cause)

Zero blocking or medium problems were found in PR #3204 (`1e49bbed`). Four non-blocking notes are recorded with picture, pixel box, and source for transparency:

| # | Severity | Observation | Picture & Pixel Box | Likely Cause (File & Function) |
|---|---|---|---|---|
| **1** | **NOTE (NON-BLOCKING)** | On beat 1 (`f087..f091`), the far-port `V1 ARCH` bolt roots cleanly on the aft port bulkhead rim (`[262, 315]`, RULEBOOK 6.7 satisfied) and arches outward over empty port space (`c26 [210, 305, 275, 420]`) before curling back toward the drifting bow port corner. On `f087..f088` the downward hairline tip ends slightly short of the bow edge before extending near it on `f089..f091`. Reads naturally as an arching plasma leader at both cameras. | Crop 4 bottom-left (`r8 c26 f089..f091`, far-port arched bolt `[210, 305, 275, 420]`). | `godot/fx/layers/meridian.gd:_tick_bolt()` (`_site_spread` pair with `V1 ARCH` variant curvature). |
| **2** | **NOTE (NON-BLOCKING)** | On `c26 f070` (`+2.33 s`, 1 frame), the thick root of the first split bolt extends roughly 15 px proud of the port armor edge (`c26 [245, 295, 290, 330]`) before fanning into the 4-bolt split cage on `f071..f076`. Intentional tradeoff documented in code so the split cluster reads clearly at `c170` without piling up into a white blob at `c26`. | `pilot_r8` `c26 f070` (`[245, 295, 290, 330]`); Crop 3 `f072` port rim `[240, 295, 285, 365]`. | `godot/fx/layers/meridian.gd:SPLIT_ARCS[0]` (`cross_off = 0.10`, `span_mult = 1.18`). |
| **3** | **NOTE (CAPTURE CACHE)** | In `DEATH3139R8`, `head/look.txt` saved 3 world bake textures asynchronously (`saved ... later`) while `control/look.txt` loaded them from `world_bakes_v3`, producing image-wide diffs solely on the top-right background planet (`c26 [768, 0, 960, 128]`) and floating backdrop asteroid chips (`c170 [0, 0, 128, 128]`). Full-frame diff maps confirm `0` changed pixels on `H10_23` intact/wreck/debris and `V17_37` hull/cracks. | `pilot_r8` `head/look.txt` vs `control/look.txt` (`world_bakes_v3`). | Async world texture cache warming in `look_bench` (`godot/world/`), unrelated to PR #3204. |
| **4** | **NOTE (OUT OF SCOPE)** | Unchanged shared metal-faction code-drawn `SEAM_TELL`, `SH.TEAR`, and `split_gas` still render on `H10_23` (already listed in PR #3204 body; tracked in issue #3376 / PR #3381). | `pilot_r8` `c26 f018..f060` (`SEAM_TELL` `[284, 290, 435, 355]`), `f084` (`split_gas` `[278, 315, 355, 415]`). | Unchanged shared code in `godot/fx/layers/pilot.gd:SEAM_TELL`, `godot/fx/fx_death.gd:_tell()`, and `godot/fx/fx_death.gd:_vent_split_face()`. |

---

## Review Crops (Run 7 vs Run 8, All Under 720 px Tall, Plus Full-Size 1:1 Close Crops)

### Crop 1: `BAKE3139R7` vs `BAKE3139R8` `lw_arc_meridian_death` (`1536 px`, Native 1x on Dark Matte, `1448x642`)
Top row (`41eba1f6`, run 7): single-variant uniform-width glowing tube across `f00`, `f03`, `f07`, `f11` (`~1.1x` root-to-tip ratio). Bottom row (`1b17391c`, run 8): 4 distinct tapered variants (`V0 SWEPT f01`, `V1 ARCH f05`, `V2 TWIN f09`, `V3 WHIP f13`) with `6.1x` to `8.8x` root-to-tip taper, thinner tapered forks, curved ionization corona hugging every kink, and zero straight halo bars or detached dots.

![BAKE3139R7 vs BAKE3139R8 arc bake sheet comparison](look_3139_r8_1e49bbed_crop_1_arc_bake_r7_vs_r8.png)

### Crop 2: `H10_23` Battle Camera `c170` Read (`1432x704`, Native 1x Top per RULEBOOK 6.1 + 2x Bottom)
Top two rows (native 1x true pixel size): run 7 (`51f9cb66`) vs run 8 (`1e49bbed`) across `f069..f116`. Bottom two rows (2x close-ups): run 7 vs run 8 across `f072`, `f074`, `f076`, `f090`, `f103`, `f118`. At battle distance, run 8's staggered multi-bolt clusters read immediately beside the split explosion (`f072..f080`) and across the torn-face beats (`f090`, `f103`, `f116`, `f118`) instead of vanishing as one lone bolt.

![H10_23 c170 native 1x and 2x r7 vs r8 battle read](look_3139_r8_1e49bbed_crop_2_c170_battle_read_r7_vs_r8.png)

### Crop 3: `H10_23` Camera `c26` Full-Size 1:1 Split Cluster and `#3503` r2 Blast Shadow (`1936x710`)
Full-size 1:1 close crops comparing run 7 (`51f9cb66`, top) vs run 8 (`1e49bbed`, bottom) across `f069`, `f072`, `f074`, `f076`, `f080`, plus `main 9a3a77d6 f069` (top right) and `f069 r8-r7` signed luminance diff (bottom right, blue = blast shadow occlusion). Run 8 fans 4 tapered bolts across the split with zero white-blob blowout (`5` white-clipped px vs `46` in r7 at `f073`), while `blast_shadow` cleanly occludes the turrets, bridge spine, and aft hull superstructure (`3,849` aft pixels at `f069`).

![H10_23 c26 full-size 1:1 split cluster and blast shadow r7 vs r8](look_3139_r8_1e49bbed_crop_3_c26_fullsize_split_and_shadow.png)

### Crop 4: `H10_23` Camera `c26` Full-Size 1:1 Torn-Face and Late-Tick Multi-Bolt Clusters (`1936x700`)
Full-size 1:1 close crops comparing run 7 (`51f9cb66`, top) vs run 8 (`1e49bbed`, bottom) across `f089`, `f090`, `f091`, `f103`, `f116`, `f117`. Every torn-face and cross-gap beat upgrades from run 7's single lone uniform bolt to 3-to-4 staggered tapered bolts anchored on the torn bulkheads and hull rims, with distinct variant silhouettes, needle-fine tips, and clean additive fades.

![H10_23 c26 full-size 1:1 torn-face and late-tick clusters r7 vs r8](look_3139_r8_1e49bbed_crop_4_c26_fullsize_clusters_r7_vs_r8.png)

---

## Ryan's bar

### All visuals

1. PASS: The 4-variant tapered multi-bolt clusters (`BAKE3139R8`) and `#3503` r2 blast shadow make `H10_23`'s Meridian death look cinematic and physically grounded at both cameras, with hot bolt roots tapering to wispy hairline tips (`6.1x` to `8.8x`) and clean directional shadows behind the turrets and hull risers (`c26 f069..f072`).
4. PASS: The parted `H10_23` bow, twin aft hulls, tumbling mid-section, and machined bulkheads stay solid and dense from split through wreck (`f069..f150`), never hollow husks.
5. PASS: Pre-split seam pops and arcs (`f018..f068`), the 4-bolt staggered split discharge (`f069..f078`), curved sparks (`f074..f080`), dark steel-slate coolant smoke (`f076..f126`), and staggered multi-bolt torn-face cascades (`f086..f120`) feel like a real high-voltage cruiser breakup rather than a clean slice.
7. PASS: Break faces, exposed ribs, hull plating, and tumbling debris come straight from `H10_23`'s own authored geometry with exact wreck-pose parity (`0` diff px on ship/debris at `f144`, `f150`) and zero fake hull paint.
12. PASS: The split bolt cluster, torn-face ticks, sparks (`SPARK_SHARE = 0.32`), and coolant mist (`MIST_SHARE = 1.25`) stay proportioned cleanly to `H10_23`'s beam and hex footprint at both `c170` and `c26`.
14. PASS: At 1:1 close-up camera `c26` zoom, every bolt shows crisp root-to-tip taper, thinner forks, and curved ionization corona without blowing out into a white blob (`5` vs `46` white-clipped px on `f073`), and multi-bolt clusters replace run 7's lone bolt on every torn-face beat (`f089..f091`, `f103`, `f116..f118`).

### Ships

n/a

### Effects

2. PASS: All five Meridian death layers (`flash`, `arc`, `pop`, `sparks`, `smoke`) are verified 1536 px `optix-full` Blender flipbooks (`registry_gate.txt` PASS with external receipt) with zero new plain code-drawn shapes anywhere in `godot/` or `meridian_recipe.py` (the three unchanged shared metal-faction carryovers `SEAM_TELL`, `SH.TEAR`, and `split_gas` stay tracked in issue #3376 / PR #3381).
3. PASS: High-quality 4-variant tapered electrical bolts with fine forks (`lw_arc_meridian_death`, `variants = 4`) and curved tapered sparks (`lw_sparks_meridian_death`) deliver crisp, realistic electrical damage with zero uniform tubes, straight-line sparks, or laser halo bars (R473).
6. PASS: Dark steel-slate Mantaflow coolant vapor (`glow = 0.0`, byte-identical to run 7), crisp additive frame-to-frame electrical clusters, and directional blast-shadow occlusion on the hard split flash (`f069..f072`) feel weighty, clean, and space-native.

### Sound and screens

n/a
