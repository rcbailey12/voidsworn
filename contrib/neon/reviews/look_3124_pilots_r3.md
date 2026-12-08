# Neon Look Review: Issue #3124 Run 3 (Meridian and Eclipse Pilot Rebakes, PR #3143 `1ac01b53`)

Verdict: FIX FIRST
Model: gemini-4-neon

Item: Issue #3124 (pilot rebakes of Meridian and Eclipse hulls still on the old finish), PR #3143 head `1ac01b530f7bf5ec4fe58f54acddd633a2ac4d6c` (branch `claude/project-thread-366rkz`). Nothing was installed; pilots were built for Ryan to view before final bakes.
Relay: `rcbailey12/voidsworn-relay-2`, branch `pc-out-3124r2`, newest commit `2aa0d9b6` (`2aa0d9b relay 3124r2 pc-out (part 1 of 1, 55 files)`).

## Summary

Verdict is **FIX FIRST**. Run 3 fixed the overlay `TMO` path (`PILOT3124_overlay.bat` ran cleanly and passed `INSTALL READBACK PASS` on all 9 built pilots), and all 9 built pilots passed their R540 default-build export receipts. However, three blocking capture/packaging bugs in the pilot pipeline left the relay without the pictures required to judge this PR or show Ryan:

1. **Contaminated BEFORE in all 6 look-bench fleet sheets (`diff 0.00` on all 216 stills):** `look_bench.bat` ran `AFTER` (with `PILOT3124_overlay.bat` writing all 9 pilot GLBs and merging `manifest.json` in `slot_gpu_2\repo\godot`) first, did not reset the warm slot because `LB_LEASE` was set, and then ran `BEFORE` on the same commit pin (`1ac01b53`), where `:checkout_pin` returned early because `LB_ACTIVE_PIN == BEFORE_PIN`. Provenance proves both columns (`08:07Z` and `08:13-14Z`) captured the exact same dirty pilot-overlaid checkout (`manifest.json` blob `b1153c68...` vs clean `1a12e105...`). There is zero true before-vs-after comparison in the relay.
2. **Zero cam 26 pictures anywhere in the relay:** `PILOT3124.bat` passed `--part fleet --fleet-cams 170,26`, but `look_bench.gd` tags non-170 fleet radii as `part: "fleet_cam"` and `look_bench_sheets.py` only reads `part == "fleet"` (cam 170). Neither sheets nor raw `__c26.png` stills were copied to `pc-out`.
3. **Zero `shots\<code>` battle, close, or hero pictures anywhere in the relay:** `PILOT3124.bat` line 179 looked in `%VT%\%H_DIR%\out\recipe\shots`, whereas `ship_job.bat` writes battle, close, and hero shots to `%VT%\%H_DIR%\out\shots`. As a result, all 10 hulls have zero close shots, and the three variants (`d_scythe_s`, `d_jackal_h`, `d_harvester_t`) have zero pictures of any kind in `2aa0d9b6`.
4. **Seven hulls still fail the R555 detail floor, and cam 170 pilot stills already show surface/palette concerns:** Even inspecting the cam 170 pilot column on its own, `H4_11` shows a noticeably flatter pale-grey forward nose bevel compared to its panelled midship, `O3_11` shows low-contrast flat box/boom faces, and the three visible Eclipse pilots (`D9_23`, `D20_23`, `D22_23`) read as dark neutral charcoal-grey (`violet index +3.5 to +5.0`, `D9_23` median luma `28.0`) lacking the violet plate/corona read of the approved Eclipse control `D21_23` (`violet index +14.3`).

Known item (excluded from verdict): `d_harvester_t` failed its ship job's `death_seam` check (issue #3290, `fx_death` cap fit on `main`, not this PR). That failure is noted as known and does not drive the `FIX FIRST` verdict.

## Packet, Receipts, and Known Item Status

- `pc-out\result.txt`: preflight PASS; 9 of 10 ship jobs PASS (`H4_11`, `H8_23`, `O2_37`, `O3_11`, `D9_23`, `D20_23`, `D22_23`, `d_scythe_s`, `d_jackal_h`); 9 of 9 R540 receipts PASS; look bench completed (`DONE.txt: PASS`) with 6 cam 170 sheets (`fleet_{world,deep,frontier,boneyard,nebula,storm}.jpg`); 0 cam 26 sheets; 0 `shots\<code>` files.
- R540 default-build export receipts (all 9 PASS, clean env, `pass_r540_default: true`):
  - Meridian: `H4_11` (5/5 skin-clipped, 5,287 cells), `H8_23` (10/10 clipped, 1,035 cells), `O2_37` (4/4 clipped, 736 cells), `O3_11` (0/1 clipped, allowed chamfered box).
  - Eclipse: `D9_23` (26 machined skins, 186,264 cut faces), `D20_23` (109 skins, 330,048 cut faces), `D22_23` (18 skins, 180,915 cut faces), `d_scythe_s` (26 skins, 186,264 cut faces), `d_jackal_h` (109 skins, 330,048 cut faces).
- Known item (`d_harvester_t`): passed stages 1-7 including stage 5 `detail check` (`exit=0`), passed GPU readback (`exit=0`) and authored interiors (`exit=0`), and failed `death_seam` (`exit=1`, generated kit interiors beyond the hull envelope, 34; known `main` bug tracked in issue #3290). Because `ship_job.bat` stops before step 6 shots on a check failure (and `PILOT3124.bat` never copied `out\shots` anyway), `d_harvester_t` has no receipt and no pictures in `2aa0d9b6`. This known bug did not decide the verdict.

## Detail-Floor FAIL Report (`result.txt` line 42)

`result.txt` reports 7 hulls as detail-floor FAIL (confirmed by `step recipe 5 detail check end ... exit=1` in each hull's `ship_jobs\<code>_result.txt`; `H8_23`, `O2_37`, and `d_harvester_t` exited `0`):

1. **`H4_11` (Iron Mandate, Meridian):** Detail-floor FAIL. Cannot verify at cam 26 (no cam 26 or close shots in relay). At cam 170 (`fleet_world.jpg`, `fleet_frontier.jpg`), midship/aft bays show crisp recessed canyons and grey plate detail, but the forward nose wedge (far right of hull) looks noticeably smoother and flatter light-grey than the midship bays and `H10_23`.
2. **`O3_11` (Relay Beacon, Meridian):** Detail-floor FAIL. Cannot verify at cam 26 (no cam 26 or close shots in relay). At cam 170, the flat outer faces of its chamfered core and twin parallel booms read smoother and lower-contrast light-grey than `H8_23`, `H10_23`, and `O2_37`, consistent with a flat-clay albedo floor miss.
3. **`D9_23` (Mote, Eclipse):** Detail-floor FAIL. Cannot verify at cam 26 (no cam 26 or close shots in relay). At cam 170, the hull is small and very dark near-neutral charcoal (`luma p50 = 28.0` on `fleet_frontier.jpg`, `RGB 36.4, 35.5, 44.5`), separating weakly from dark skies (`fleet_deep.jpg`, `fleet_world.jpg`) except for thin specular edge glints on the bow fan blades; plate-to-plate tonal variation is barely legible at cam 170.
4. **`D20_23` (Flare, Eclipse):** Detail-floor FAIL. Cannot verify at cam 26 (no cam 26 or close shots in relay). At cam 170, longitudinal machining ribs and the T-crossbar silhouette catch crisp specular edge glints, but the plate faces read as uniform dark neutral charcoal-grey (`RGB 39.6, 39.5, 46.3`, `violet index +3.5`) with low tonal separation and none of `D21_23`'s violet plate read.
5. **`D22_23` (Tomb-Ark / Unsetting, Eclipse):** Detail-floor FAIL. Cannot verify at cam 26 (no cam 26 or close shots in relay). At cam 170, machined panel steps along the central barrel and the crescent bow blades read cleanly in silhouette and relief, but overall albedo is uniform dark gunmetal charcoal (`RGB 40.7, 40.4, 47.3`, `violet index +3.7`) with narrow midtone contrast compared to `H10_23` and lacking `D21_23`'s violet tint.
6. **`d_scythe_s` (Mote Sentinel, Eclipse variant):** Detail-floor FAIL. Cannot verify at cam 26 or cam 170 (zero pictures in relay because `shots\d_scythe_s` was not copied).
7. **`d_jackal_h` (Archive Guard Flare, Eclipse variant):** Detail-floor FAIL. Cannot verify at cam 26 or cam 170 (zero pictures in relay because `shots\d_jackal_h` was not copied).

## Review Against the Four Job Criteria

1. **Flat-clay look gone (`D9_23`, `D20_23`, `D22_23`, `d_scythe_s`, `d_jackal_h`, `O3_11` especially):** **FAIL / UNVERIFIABLE.** Cam 26 and close shots are completely missing for every hull, `d_scythe_s` and `d_jackal_h` have zero pictures, and the 6 named hulls plus `H4_11` all still fail the R555 detail floor. At cam 170 alone, `O3_11` and `H4_11`'s nose bevel still read low-contrast/smooth, and `D9_23`/`D20_23`/`D22_23` read as dark charcoal-grey with low albedo separation.
2. **No seams, stretched or smeared texture, black or missing faces:** **UNVERIFIABLE AT CAM 26 / CLOSE; CLEAN AT CAM 170 ONLY.** Across the 7 AI pilot hulls visible at cam 170 (`H4_11`, `H8_23`, `O2_37`, `O3_11`, `D9_23`, `D20_23`, `D22_23`), no gross black faces, missing triangles, or UV stretching are visible at 1:1 battle scale, but cam 170 is far too distant to clear texture seams, stretching, or fine face defects (Ryan's bar item 14).
3. **Faction read (Meridian vs Eclipse) holds:** **PARTIAL PASS (MERIDIAN PASS, ECLIPSE PALETTE DRIFT WARNING).** Meridian (`H4_11`, `H8_23`, `O2_37`, `O3_11`) reads unmistakably Meridian at cam 170: cool machined light/mid grey, dark recessed structural trenches, and geometric naval-industrial architecture cohesive with `H10_23`. Eclipse (`D9_23`, `D20_23`, `D22_23`) still separates cleanly from Meridian by silhouette and dark obsidian finish, but reads noticeably more neutral dark charcoal-grey (`violet index +3.5 to +5.0`) than the approved Eclipse control `D21_23` (`violet index +14.3` with clear purple/violet plate and corona read). Needs verification at cam 26.
4. **Nothing else got worse (after vs before):** **FAIL / UNVERIFIABLE.** Because `BEFORE` in all 6 fleet sheets was captured from the pilot-overlaid checkout (`diff 0.00` across all 216 stills), no before-vs-after regression check is possible from this relay.

## Ryan's Bar (`docs/RYANS_BAR.md`, R569)

Applicable groups: All visuals (items 1, 4, 7, 12, 14; item 5 death/explosion is N/A for static fleet stills) and Ships (items 8, 9, 10, 11). Effects and Sound and screens are N/A.

- **Item 1 (realistic and cinematic):** FAIL (cannot confirm without cam 26 / close shots; 7 hulls fail detail floor; Eclipse pilots read dark neutral charcoal vs `D21_23` at cam 170).
- **Item 4 (no empty-looking husks):** FAIL (unverifiable close-up; `O3_11` and `H4_11` bow wedge read low-contrast at cam 170; 7 hulls fail albedo detail floor).
- **Item 7 (one cohesive model, not faked with paint):** PASS on stage-4 R540 geometry receipts for the 9 built hulls, FAIL on visual confirmation (no cam 26 or close shots to verify baked surface cohesion).
- **Item 12 (model and hex scale make sense):** PASS at cam 170 for the 7 AI fleet hulls (`H4_11`, `H8_23`, `O2_37`, `O3_11`, `D9_23`, `D20_23`, `D22_23` keep proper fleet proportions); N/A for the 3 unpictured variants.
- **Item 14 (zoom-in inspection, not just battle camera):** FAIL (zero cam 26 pictures and zero close shots in the relay).
- **Item 8 (real cut-in seams and fine detail everywhere):** FAIL (R540 cut/panel counts pass in receipts, but zero cam 26 or close shots exist to verify the baked surfaces and 7 hulls fail the detail floor).
- **Item 9 (unique faction identity):** PASS for Meridian vs Eclipse separation at cam 170; note Eclipse pilot violet tint is markedly weaker than approved `D21_23` (`+3.5 to +5.0` vs `+14.3`) and needs cam 26 check.
- **Item 10 (looks like a space warship, not naval):** PASS at cam 170 for all 7 pictured hulls.
- **Item 11 (weapons match in-game slots):** PASS on manifest/receipt hardpoint counts (`bench_pre_run.txt`: `H4_11` 9 guns, `H8_23` 3 guns, `O2_37` 0, `O3_11` 0, `D9_23` 2 guns, `D20_23` 1 fixed spinal lance, `D22_23` 10 guns, `d_scythe_s` 4 guns, `d_jackal_h` 3 guns); visual verification at cam 26 / close shots missing.

## Hull-by-Hull and Camera-by-Camera Table

Note: In all 6 `fleet_*.jpg` sheets, `BEFORE` is contaminated (captures the overlaid pilots at `08:13-14Z` with the same dirty `manifest.json` `b1153c68...` as `AFTER` at `08:07Z`, `diff 0.00`). Thus `before` reflects a contaminated capture rather than the installed hull, while `after` describes the pilot hull visible at cam 170.

| hull | cam | picture | before | after | verdict | note |
|---|---|---|---|---|---|---|
| `H4_11` | 170 | `sheets/.../fleet_{world,frontier,deep,boneyard,nebula,storm}.jpg` | Contaminated: shows overlaid pilot (`diff 0.00`, dirty `manifest.json` `b1153c68`) | Crisp Meridian grey panelled midship/aft with dark recessed bays, but forward nose bevel (far right) reads noticeably flatter pale grey; no gross seams/black faces at 170 | FIX FIRST | True before missing (Problem 1); detail-floor FAIL (`exit=1`) aligns with flatter bow wedge |
| `H4_11` | 26 | MISSING (`fleet/*__c26.png` not on sheets or relayed) | Missing | Missing | FIX FIRST | Zero cam 26 pictures relayed (Problem 2); cannot inspect detail-floor FAIL at cam 26 |
| `H4_11` | close | MISSING (`shots/H4_11/` absent) | Missing | Missing | FIX FIRST | `PILOT3124.bat` copied `out\recipe\shots` instead of `out\shots` (Problem 3) |
| `H8_23` | 170 | `sheets/.../fleet_{world,frontier,deep,boneyard,nebula,storm}.jpg` | Contaminated: shows overlaid pilot (`diff 0.00`) | Clean Meridian destroyer finish matching `H10_23`: clear gunmetal panels, dark structural trenches, clean bow; no visible defects at 170 | FIX FIRST | Detail floor PASS (`exit=0`) and cam 170 pilot looks clean, but true before is missing (Problem 1) |
| `H8_23` | 26 | MISSING (`fleet/*__c26.png` not on sheets or relayed) | Missing | Missing | FIX FIRST | Zero cam 26 pictures relayed (Problem 2); cannot confirm bow clip fix close-up |
| `H8_23` | close | MISSING (`shots/H8_23/` absent) | Missing | Missing | FIX FIRST | Ship-job close/hero shots not copied to relay (Problem 3) |
| `O2_37` | 170 | `sheets/.../fleet_{world,frontier,deep,boneyard,nebula,storm}.jpg` | Contaminated: shows overlaid pilot (`diff 0.00`) | Cohesive Meridian grey convoy hull with dark recessed dorsal bay ribs and clean bevelled plates; no visible defects at 170 | FIX FIRST | Detail floor PASS (`exit=0`) and cam 170 pilot looks clean, but true before is missing (Problem 1) |
| `O2_37` | 26 | MISSING (`fleet/*__c26.png` not on sheets or relayed) | Missing | Missing | FIX FIRST | Zero cam 26 pictures relayed (Problem 2) |
| `O2_37` | close | MISSING (`shots/O2_37/` absent) | Missing | Missing | FIX FIRST | Ship-job close/hero shots not copied to relay (Problem 3) |
| `O3_11` | 170 | `sheets/.../fleet_{world,frontier,deep,boneyard,nebula,storm}.jpg` | Contaminated: shows overlaid pilot (`diff 0.00`) | Chamfered Meridian core and twin booms read visibly smoother and lower-contrast pale grey than `H8_23`/`H10_23`/`O2_37`; no black faces at 170 | FIX FIRST | True before missing (Problem 1); detail-floor FAIL (`exit=1`) visibly echoes smoother flat faces |
| `O3_11` | 26 | MISSING (`fleet/*__c26.png` not on sheets or relayed) | Missing | Missing | FIX FIRST | Zero cam 26 pictures relayed (Problem 2); cannot verify flat-clay look at cam 26 |
| `O3_11` | close | MISSING (`shots/O3_11/` absent) | Missing | Missing | FIX FIRST | Ship-job close/hero shots not copied to relay (Problem 3) |
| `D9_23` | 170 | `sheets/.../fleet_{world,frontier,deep,boneyard,nebula,storm}.jpg` | Contaminated: shows overlaid pilot (`diff 0.00`) | Very dark neutral charcoal hull (`luma p50 = 28.0`, `violet +5.0` vs `D21_23` `+14.3`); low separation on `deep`/`world` skies aside from thin rim speculars on bow blades; no gross seams/holes at 170 | FIX FIRST | True before missing (Problem 1); detail-floor FAIL (`exit=1`); dark charcoal reads low-contrast and less violet than `D21_23` (Problem 4) |
| `D9_23` | 26 | MISSING (`fleet/*__c26.png` not on sheets or relayed) | Missing | Missing | FIX FIRST | Zero cam 26 pictures relayed (Problem 2); cannot verify flat-clay look at cam 26 |
| `D9_23` | close | MISSING (`shots/D9_23/` absent) | Missing | Missing | FIX FIRST | Ship-job close/hero shots not copied to relay (Problem 3) |
| `D20_23` | 170 | `sheets/.../fleet_{world,frontier,deep,boneyard,nebula,storm}.jpg` | Contaminated: shows overlaid pilot (`diff 0.00`) | Crisp machined spine and crossbar edges with bright specular glints, but plate faces read dark neutral charcoal (`RGB 39.6, 39.5, 46.3`, `violet +3.5`) with low plate contrast and no `D21_23` violet cast; no gross seams/black faces at 170 | FIX FIRST | True before missing (Problem 1); detail-floor FAIL (`exit=1`); neutral dark charcoal vs `D21_23` violet (Problem 4) |
| `D20_23` | 26 | MISSING (`fleet/*__c26.png` not on sheets or relayed) | Missing | Missing | FIX FIRST | Zero cam 26 pictures relayed (Problem 2); cannot verify flat-clay look at cam 26 |
| `D20_23` | close | MISSING (`shots/D20_23/` absent) | Missing | Missing | FIX FIRST | Ship-job close/hero shots not copied to relay (Problem 3) |
| `D22_23` | 170 | `sheets/.../fleet_{world,frontier,deep,boneyard,nebula,storm}.jpg` | Contaminated: shows overlaid pilot (`diff 0.00`) | Machined stepped barrel and crescent blades read cleanly with no black faces or seams at 170, but overall finish is dark neutral charcoal-grey (`RGB 40.7, 40.4, 47.3`, `violet +3.7`) lacking `D21_23`'s violet tint and with narrow midtone variation | FIX FIRST | True before missing (Problem 1); detail-floor FAIL (`exit=1`); neutral charcoal palette vs `D21_23` (Problem 4) |
| `D22_23` | 26 | MISSING (`fleet/*__c26.png` not on sheets or relayed) | Missing | Missing | FIX FIRST | Zero cam 26 pictures relayed (Problem 2); cannot verify flat-clay look at cam 26 |
| `D22_23` | close | MISSING (`shots/D22_23/` absent) | Missing | Missing | FIX FIRST | Ship-job close/hero shots not copied to relay (Problem 3) |
| `d_scythe_s` | battle (170) | MISSING (`shots/d_scythe_s/` absent; not an AI fleet hull) | Missing | Missing | FIX FIRST | Zero pictures in relay (Problem 3); detail-floor FAIL (`exit=1`) |
| `d_scythe_s` | close (26) | MISSING (`shots/d_scythe_s/` absent) | Missing | Missing | FIX FIRST | Zero close/hero pictures in relay (Problem 3); cannot judge flat-clay look |
| `d_jackal_h` | battle (170) | MISSING (`shots/d_jackal_h/` absent; not an AI fleet hull) | Missing | Missing | FIX FIRST | Zero pictures in relay (Problem 3); detail-floor FAIL (`exit=1`) |
| `d_jackal_h` | close (26) | MISSING (`shots/d_jackal_h/` absent) | Missing | Missing | FIX FIRST | Zero close/hero pictures in relay (Problem 3); cannot judge flat-clay look |
| `d_harvester_t` | battle (170) | MISSING (`shots/d_harvester_t/` absent; ship job stopped at `death_seam`) | Missing | Missing | KNOWN ITEM (N/A) | Known `main` bug in `fx_death` cap fit (issue #3290); detail floor passed (`exit=0`); excluded from verdict |
| `d_harvester_t` | close (26) | MISSING (`shots/d_harvester_t/` absent; ship job stopped at `death_seam`) | Missing | Missing | KNOWN ITEM (N/A) | Known `main` bug (issue #3290); no pictures produced; excluded from verdict |

## Problems (FIX FIRST)

### 1. Blocking: Look bench `BEFORE` is contaminated with the overlaid pilots (`diff 0.00` on all 216 stills)

- **Pictures:** All 6 sheets in `pc-out\sheets\1ac01b53_vs_pilot3124_1ac01b53\`: `fleet_world.jpg`, `fleet_deep.jpg`, `fleet_frontier.jpg`, `fleet_boneyard.jpg`, `fleet_nebula.jpg`, `fleet_storm.jpg` (plus `summary.txt`, `diffs.csv`, and `*.provenance.json`).
- **Screen area:** Every before/after pair across the full `2436 x 3256` canvas, including all 7 AI pilot hull pairs: `H8_23` `(812..1618, 40..308)`, `H4_11` `(812..1618, 308..576)`, `D9_23` `(1624..2430, 2184..2452)`, `D20_23` `(0..806, 2452..2720)`, `D22_23` `(1624..2430, 2452..2720)`, `O2_37` `(812..1618, 2988..3256)`, and `O3_11` `(1624..2430, 2988..3256)`. Left ("before") and right ("after") cells are identical (`diff 0.00`, largest `0.001`, mean `0.000`).
- **Evidence in provenance:** In `fleet_world.jpg.provenance.json`, both the first capture (`2026-12-08T08:07:09Z-08:07:56Z`, `AFTER`) and the second capture (`2026-12-08T08:13:45Z-08:14:31Z`, `BEFORE`) record the exact same `"source_dirty": true`, `"source_diff_sha256": "6461ae262393405f9cd4be7275faa1baf631c00118d3e517b37a3a590a8a85c9"`, and pilot-merged `"godot/assets/ships/manifest.json": "b1153c687edff74c254ef436cc33e6b4b1af7705"` (clean `1ac01b53:godot/assets/ships/manifest.json` is `1a12e105457e4ccf7b8838bafcaceb398b9c7599`).
- **Likely cause:** `tools/pc/jobs/look_bench.bat` lines 225-235, 389, and 514 interacting with `tools/pc/jobs/PILOT3124.bat` lines 46 and 133:
  - `PILOT3124.bat` invokes `look_bench.bat %PIN_ARG% %BEFORE%` where `BEFORE == AFTER == 1ac01b53...` and `LB_PRE_RUN = PILOT3124_overlay.bat`, on a warm GPU slot (`LB_LEASE` defined, `slot_gpu_2`).
  - `look_bench.bat` captures `AFTER` first (line 225), running `PILOT3124_overlay.bat` directly into `slot_gpu_2\repo\godot` (overwriting the 9 pilot GLBs, merging `manifest.json`, and rebuilding `godot/gen`).
  - After `AFTER` finishes, line 389 (`if not defined LB_LEASE if defined PRE ...`) skips resetting the checkout because `LB_LEASE` is set.
  - Line 231 then captures `BEFORE` on the same pin `1ac01b53...`, calling `:checkout_pin`. Line 514 (`if /i "%LB_ACTIVE_PIN%"=="%~1" exit /b 0`) returns early without calling `opus_job_head.ps1 slot` to reset the slot back to `build\godot`. Thus `BEFORE` renders the already-overlaid pilot ships.
- **Fix direction:** In `tools/pc/jobs/look_bench.bat`, either run `BEFORE` before `AFTER` when `LB_PRE_RUN` is set, or clear `LB_ACTIVE_PIN` after any `PRE` hook so `:checkout_pin` forces a clean slot reset (`opus_job_head.ps1 slot ...`) before capturing `BEFORE`.

### 2. Blocking: Zero cam 26 pictures produced on sheets or relayed

- **Pictures:** Missing from `pc-out\sheets\1ac01b53_vs_pilot3124_1ac01b53\` (only cam 170 `fleet_*.jpg` exist; `summary.txt` lists 216 stills, all `cam 170`).
- **Screen area:** N/A (entire cam 26 still set absent from relay `2aa0d9b6`).
- **Likely cause:** `tools/pc/jobs/PILOT3124.bat` line 119 sets `LB_ARGS=--part fleet --fleet-cams 170,26`, but `godot/bench/look_bench.gd` lines 750-763 writes any radius other than 170 as `part: "fleet_cam"` (`fleet/<sky>/<nn>_<code>__c26.png`), explicitly noting "so the stock sheets never see it." `tools/pc/jobs/look_bench_sheets.py` lines 246-247 filters strictly on `s.get("part") == "fleet"`, completely ignoring `part == "fleet_cam"`. `PILOT3124.bat` also never copies the raw `__c26.png` stills from `%LB_HOME%\runs\` into `pc-out`.
- **Fix direction:** Either extend `look_bench_sheets.py` to compose before/after comparison sheets and diffs for `part == "fleet_cam"` (e.g., `fleet_<sky>_c26.jpg`, cropped/sized for target hulls under 720 px or full-size crops per R556), or add a pilot sheet step in `PILOT3124.bat` that composes before-vs-after cam 26 sheets (plus full-size crops of the 7 AI pilot hulls) from `%LB_HOME%\runs\%BEFORE_RUN%\fleet\*__c26.png` and `%LB_HOME%\runs\%LB_RUN_NAME%\fleet\*__c26.png` into `pc-out\sheets\`.

### 3. Blocking: Zero `shots\<code>` battle, close, or hero pictures copied into the relay

- **Pictures:** Missing `pc-out\shots\<code>\` for all 10 hulls (`H4_11`, `H8_23`, `O2_37`, `O3_11`, `D9_23`, `D20_23`, `D22_23`, `d_scythe_s`, `d_jackal_h`, `d_harvester_t`).
- **Screen area:** N/A (entire `pc-out\shots\` directory absent from relay `2aa0d9b6`; leaves the 3 non-AI variants `d_scythe_s`, `d_jackal_h`, `d_harvester_t` with zero images at any camera, and all 10 hulls with zero close/hero shots).
- **Likely cause:** Path mismatch in `tools/pc/jobs/PILOT3124.bat` line 179 vs `tools/pc/jobs/ship_job.bat` lines 265 and 271:
  - `ship_job.bat` writes `a4_shots.tscn` battle/close shots and `look_bench.tscn --part build` hero shots to `%O%\shots` (`%VT%\%H_DIR%\out\shots`), confirmed by `shots exit 0` and `hero shots exit 0` in all 9 passed `ship_jobs\<code>_result.txt` logs.
  - `PILOT3124.bat` line 179 checks `if exist "%VT%\%H_DIR%\out\recipe\shots" robocopy ...`, which does not exist (`out\recipe\` only holds Blender recipe outputs like `r\`, `close\`, `surface\`, `export\`, and logs).
- **Fix direction:** Change `PILOT3124.bat` line 179 to copy from `%VT%\%H_DIR%\out\shots` (and verify at least one picture was copied per passing hull, plus optionally copy `out\recipe\log_detail.txt` into `pc-out\ship_jobs\` so reviewers can read the exact albedo/relief/roughness numbers).

### 4. Visual and Publish-Floor Findings Visible at Cam 170 (Pending Cam 26 Confirmation)

- **Pictures:** `fleet_world.jpg`, `fleet_frontier.jpg`, `fleet_deep.jpg` (cam 170 pilot column).
- **Screen areas:**
  - `H4_11`: right-hand forward nose wedge inside `(1218..1618, 330..570)` (far-right tip of the hull).
  - `O3_11`: central chamfered core and twin horizontal booms inside `(2030..2430, 3010..3250)`.
  - `D9_23` `(2030..2430, 2206..2446)`, `D20_23` `(406..806, 2474..2714)`, and `D22_23` `(2030..2430, 2474..2714)` compared against approved Eclipse control `D21_23` `(1218..1618, 2474..2714)`.
- **Observations and likely cause:**
  - `result.txt` confirms 7 of 9 built hulls (`H4_11`, `O3_11`, `D9_23`, `D20_23`, `D22_23`, `d_scythe_s`, `d_jackal_h`) still failed stage 5 `detail check` (albedo contrast floor, R555; pilot mode allowed them through for preview only, not publishable).
  - On `fleet_frontier.jpg` (blue sky, isolating hull pixels), approved Eclipse control `D21_23` measures `RGB (43.3, 35.5, 56.3)` (`violet index (R+B)/2 - G = +14.3`), whereas the three visible Eclipse pilots measure dark neutral charcoal-grey: `D9_23` `RGB (36.4, 35.5, 44.5)` (`violet +5.0`, `luma p50 = 28.0`), `D20_23` `RGB (39.6, 39.5, 46.3)` (`violet +3.5`), and `D22_23` `RGB (40.7, 40.4, 47.3)` (`violet +3.7`). Likely cause: `D9_23`, `D20_23`, and `D22_23` rely heavily on near-black `shade`/`shade2`/`gunv` zones (or weaker `violet`/corona area) relative to `D21_23`, compressing both albedo contrast (triggering the detail-floor FAIL) and the violet Eclipse faction read.
  - On `H4_11`, the forward nose wedge lacks the midtone panel contrast of the midship bays; on `O3_11`, the flat chamfered faces read smooth/low-contrast at cam 170.
- **Fix direction:** Before final bake (and alongside fixing Problems 1-3 for the next pilot look), inspect `log_detail.txt` for the 7 failing hulls and raise real kit-level plate/value separation (and verify Eclipse violet/corona balance against `D21_23`) under one model (R558) without lowering the floor.

## Next Step for Run 4

Fix Problems 1, 2, and 3 (`look_bench.bat` slot reset before `BEFORE` when `LB_PRE_RUN` ran on the same pin; cam 26 `fleet_cam` sheet/crop output; `PILOT3124.bat` copying `out\shots` instead of `out\recipe\shots`). Note Artoo's comment on `1ac01b53`: if the 9 built pilot installs on the PC are still intact and match `1ac01b53`, run 4 can recover the missing `out\shots` and re-run only the fixed look-bench overlay without re-baking all 10 hulls, unless the detail-floor fixes for the 7 failing hulls are landed first (recommended before spending another full 10-hull bake).
