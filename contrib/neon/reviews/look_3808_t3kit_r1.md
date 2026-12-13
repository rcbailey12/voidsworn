Verdict: FIX FIRST

# Neon Look Review: PR #3815 Tier 3 UI Kit (Issue #3808, Run 1)

Commit reviewed: `693848862181fc4faa17f7726afe867cc6a537a3` (PR #3815, `claude/project-thread-xngmto`; demo still rendered at `20fa20d33654`, GL Compatibility under xvfb, unwired kit demo). Also checked PR #3815's newer head `2ce750743e7ecd666a1f7515f9e5bfe7f26314bb` (stamped provenance re-render at `dc3fdf74a9ae`): all four 4K crops are byte-identical and the 1080p/720p stills differ only in the commit hash string and bottom-left provenance stamp, so every finding below applies to both commits.

Evidence (fetched from `693848862181fc4faa17f7726afe867cc6a537a3` into `%TEMP%\look3808` and removed after the look; not committed to this branch):
- `docs/shots/ui/t3_kit_3808/README.md`
- `docs/shots/ui/t3_kit_3808/t3kit_r1_demo_1080_not_wired.png` (`1920x1080`, `k = 1`)
- `docs/shots/ui/t3_kit_3808/t3kit_r1_demo_720_not_wired.jpg` (`1280x720`)
- `docs/shots/ui/t3_kit_3808/t3kit_r1_4k_crop_target_card.png` (`1160x860`, `k = 2`)
- `docs/shots/ui/t3_kit_3808/t3kit_r1_4k_crop_arc_bench.png` (`1160x760`, `k = 2`)
- `docs/shots/ui/t3_kit_3808/t3kit_r1_4k_crop_utility.png` (`1320x940`, `k = 2`)
- `docs/shots/ui/t3_kit_3808/t3kit_r1_4k_crop_motion_strip.png` (`3680x610`, `k = 2`)

Committed evidence crops (`<= 720 px` tall):
- [crop_1_leave_squash.png](look_3808_t3kit_r1/crop_1_leave_squash.png) (`1240x560`)
- [crop_2_enter_scan_overhang.png](look_3808_t3kit_r1/crop_2_enter_scan_overhang.png) (`1000x520`)
- [crop_3_shield_scar_bar.png](look_3808_t3kit_r1/crop_3_shield_scar_bar.png) (`1120x500`)

## Why FIX FIRST (3 kit blockers)

1. **`Kit.leave()` squashes text, bevels and 60-degree hex corners instead of a shutter retract** (`t3kit_r1_4k_crop_motion_strip.png`, `t3kit_r1_demo_1080_not_wired.png`, `LEAVE t 0.05` and `LEAVE t 0.08`).
   - `t3_kit.gd` implements `leave()` by tweening `node.scale:y` to `0.0`.
   - At `LEAVE t 0.08` (`k = 2`), the panel collapses from `396 px` to `213 px` (`53.8%` height), vertically pancaking `SUNWARD VIGIL` from `275x42 px` (`aspect 6.55`) to `275x22 px` (`aspect 12.50`), squashing `ACTIVE SHIP` and the hull bar, thinning the top and bottom steel bevels to half weight while side bevels stay full width, and flattening the 60-degree hex corner chamfer from `29.4 deg` (`dx = 32, dy = 18`) down to `17.4 deg` (`dx = 32, dy = 10`).
   - Fails R578 Check 1 ("Leave: a sharp shutter retract, never a lingering fade-out") and Ryan's bar #1 and #14. Because every Tier 3 screen will call `Kit.leave()`, this bakes rubber-squashed typography into every panel close.
   - Fix: retract through clipping/masking (for example, collapsing a clip aperture or shutter mask while keeping `node.scale = Vector2.ONE`) so letters, bevel weight and 60-degree hex corners stay undistorted as the shutter snaps shut.
   - Crop: [crop_1_leave_squash.png](look_3808_t3kit_r1/crop_1_leave_squash.png).

2. **`Kit.enter()` ember scan line overhangs outside the 60-degree hex chamfers and cuts across the outer steel bevel** (`t3kit_r1_4k_crop_motion_strip.png`, `t3kit_r1_demo_1080_not_wired.png`, `ENTER t 0.00`, `ENTER t 0.05`, `ENTER t 0.10`).
   - `_make_scan()` draws an unclipped rectangle across the full bounding box `0..node.size.x` (`560 px` at `k = 2`) with a `6 px` top/bottom halo (`y = 80..93`).
   - At `ENTER t 0.00` (`y = 86..87`), the panel's chamfered roof spans only `x = 52..539` (`488 px`), so the bright ember scan line and halo stick out `36 px` (`18 design px`) left and `36 px` right into empty `#07090c` background space past both diagonal corner cuts. The same overhang happens at the bottom chamfers near `t = SCAN_TIME`.
   - At `ENTER t 0.05` (`y = 203`) and `ENTER t 0.10` (`y = 321`), the scan line (`x = 624..1183` and `1232..1791`) also cuts right over the raised metallic side bevels and extends `2 px` past both outer bevel edges (`626..1181` and `1234..1789`).
   - Fails R578 Checks 1 and 2 and Ryan's bar #7 and #14 (reads as a bounding-box rectangle overlaid on top of a chamfered frame instead of one cohesive instrument).
   - Fix: inset the scan line horizontally inside the bevel/groove and clamp its `[x0, x1]` span at the scan's current `y` using `CHAMFER_SLOPE` (or start and end the scan sweep inside the recessed panel face).
   - Crop: [crop_2_enter_scan_overhang.png](look_3808_t3kit_r1/crop_2_enter_scan_overhang.png).

3. **`SHIELD` scar bar reads brighter than surviving shield and merges into a 60%-full bar** (`t3kit_r1_4k_crop_target_card.png`, `t3kit_r1_demo_1080_not_wired.png`, `VX-31 LANCER` card).
   - `SHIELD` dropped from `0.60` to `0.15` (`15%` surviving shield across 1.8 of 12 cells, `45%` freshly lost scar across cells 1.8..7.2).
   - Directly above it, `HULL` (`0.82 -> 0.46`) reads cleanly: surviving hull `#e8e4dc` (`L = 0.778`) vs danger scar `#ff5530` (`L = 0.280`) gives `2.51:1` luminance separation plus a strong hue split.
   - On `SHIELD`, surviving shield is Glacier `#92b8e8` (`L = 0.462`, top lip `#aac8ed`), while the lost scar is brighter pale Glacier `#c3d8f3` (`L = 0.672`, `SHIELD_GLACIER.lightened(0.45)`). Contrast between live shield and lost scar is only `1.41:1` in the same hue, and the lost scar is brighter and 3x wider than the surviving fill. At 1080p (and even at 4K), the bar reads at a glance as 60% full in bright ice blue with a slightly dimmer left tip instead of 15% remaining.
   - Fails R578 Check 1 ("brief hull or shield scar lag" must read as loss at a glance) and Ryan's bar #14 and #15.
   - Fix while keeping RULEBOOK 9.5 Glacier-only shields: keep surviving shield solid bright Glacier (`#92b8e8` with lit top bevel) and render the lost shield scar clearly subordinate/drained (for example, dimmed desaturated Glacier around 35-45% luminance/alpha with a crisp 1-2 px pale-Glacier receding cap so surviving shield always reads brighter and fuller than the lost scar).
   - Crop: [crop_3_shield_scar_bar.png](look_3808_t3kit_r1/crop_3_shield_scar_bar.png).

## What passes (keep these intact)

- **Authored 9-patch frames and wells (RULEBOOK 6.9a):** `t3_frame_identity`, `t3_frame_utility`, `t3_well_*` and `t3_key_*` render from 3x supersampled baked PNGs with clean upper-left-lit metallic bevels, dark grooves, recessed inset shadow walls, horizontal brushed gunmetal grain and zero 9-patch stretch seams (`x = 60..73` uniform on `t3kit_r1_4k_crop_target_card.png`). Hairlines, ticks, dividers and annular wedges are clean UI geometry per brief item 4.
- **60-degree hex chamfer grammar:** Measured `29.4 deg` off horizontal (`rise/run = 0.562`, target `tan 30 = 0.577`) on `IDENTITY` (`t3kit_r1_4k_crop_target_card.png`, `ENTER done`) and `31.0 deg` on `UTILITY` (`t3kit_r1_4k_crop_utility.png`).
- **Enter detent drop, order-well press and readout ticks:** `ENTER` shows exact `-12 px` (`-6 design px`) start, accelerating drop at `t 0.05`, `+1 px` detent overshoot at `t 0.10` (`bot_bevel = 496`) and clean settle at `ENTER done` (`495`). `FIRE` shows the ember lip, deeper interior wall shadow and exact `+4 px` (`+2 design px`) vertical text depression (`y = 666..697` vs `662..693` on `AIM`/`HOLD`/`RAM`). `36%` and `50%` monospace readouts are crisp.
- **Arc wedges and Hollow Sun calibration ring (`t3kit_r1_4k_crop_arc_bench.png`):** Smooth 60-degree hex-stepped annular wedges with engraved inner dark walls, lit outer lips and cut end caps; restrained dark-core Hollow Sun ring with thin ember corona (no glow blob) and 36 radial ticks (6 hex-angle majors).
- **Utility vs identity separation and contrast (`t3kit_r1_4k_crop_utility.png`, `t3kit_r1_demo_1080_not_wired.png`):** `UTILITY` stays quiet and familiar (single steel edge, unticked grooves, plain keys, aligned monospace table) while `IDENTITY` carries the crafted bevels, top-left ember mark, recessed wells and hex motifs. Every measured text band clears the `17 px` floor at 1080p and `>= 4.5:1` contrast (lowest measured: `RAM` disabled `4.61:1` at 4K / `6.17:1` at 1080p, `UTILITY` header `5.09:1`, `HIT` label `5.68:1`, primary text `13.61:1` to `17.53:1`).

## R578 five-check summary (unwired kit scope)

1. **Three motion rules (all off under Reduce Motion):** **FAIL.** Detent drop/settle, recessed order-well press, monospace readout ticks and `HULL` scar pass; `Kit.leave()` `scale:y` text/corner squash, `Kit.enter()` unclipped scan overhang and `SHIELD` scar polarity/contrast fail.
2. **Three shared world motifs:** **PARTIAL / FAIL (scan overhang).** 60-degree hex chamfers, engraved tick dividers, 60-degree arc wedges and restrained Hollow Sun calibration ticks pass on their own, but the enter scan rule ignores the 60-degree chamfer silhouette. (GLB ship silhouettes with PROW/MID/ENG cutaways belong to the wired screens `#3350`, `#3352`, `#3370`.)
3. **One grammar across five screens:** **PASS (kit layer).** One chamfer slope, bevel profile, UI-F2 meaning palette (Glacier on shields only, ember on actions/picks, no new hues) and two icon weights (`1.5` utility / `2.0` identity). Five-screen side-by-side sign-off waits until screens wire up.
4. **"Remove every card" mockup pass:** **n/a** for this unwired kit demo (applies when campaign, shipyard and debrief screens adopt the kit).
5. **Utility vs identity decided up front:** **PASS.** Clear, restrained separation between `Kit.UTILITY` and `Kit.IDENTITY`.

## Non-blocking polish notes for r2

- In `t3kit_r1_4k_crop_utility.png`, none of the `Settings` toggles (`On`/`Off`, `0.9`/`1.0`/`1.2`) show an active/selected state, and `Esc`/`Space`/`F5` use the same `t3_key_normal` button box before the words (`[Esc] Back`) rather than passive key hints (`screens.md` prefers "keys after words, no key caps" on orders-sheet layouts, so wired screens should keep passive key hints distinct from clickable buttons).
- In `t3kit_r1_4k_crop_target_card.png`, `AIM` and `HOLD` are both shown in `normal` state; showing `t3_well_hover` on one well in the r2 demo still would verify all four order-well states in one pass.

## Ryan's bar

### All visuals

- 1. FAIL: `Kit.leave()` squashes `SUNWARD VIGIL` and the panel frame vertically (`scale:y`, `t3kit_r1_4k_crop_motion_strip.png` `LEAVE t 0.08`), reading like a flat scale stretch rather than a realistic mechanical shutter (R523).
- 4. PASS: No ship hulls appear in this unwired UI kit still; no empty-husk regression (R209).
- 5. PASS: No combat explosions or hits appear in this unwired UI kit still (R186).
- 7. FAIL: `Kit.enter()` draws an unclipped bounding-box scan bar that overhangs `36 px` past both top 60-degree hex chamfers into empty space and cuts over the raised steel outer bevel (`t3kit_r1_4k_crop_motion_strip.png` `ENTER t 0.00`, `t 0.05`, `t 0.10`), breaking the otherwise cohesive authored bevel frames (R558).
- 12. PASS: UI kit pieces scale cleanly from `1920x1080` (`k = 1`) to `3840x2160` (`k = 2`) with consistent corner thickness and readable proportions (R247).
- 14. FAIL: Close 1:1 4K crops expose all three defects immediately: squashed text and `17.4 deg` flattened chamfers on `LEAVE t 0.08`, `36 px` scan-line overhang on `ENTER t 0.00`, and a `1.41:1` brighter-than-live `SHIELD` scar on `t3kit_r1_4k_crop_target_card.png` (R509).

### Ships

n/a

### Effects

n/a

### Sound and screens

- 13. PASS: Silent unwired UI kit stills; no audio loudness regression (R493).
- 15. FAIL: While the layout stays clean and avoids over-explaining, the `SHIELD` scar bar (`t3kit_r1_4k_crop_target_card.png`, `t3kit_r1_demo_1080_not_wired.png`) miscommunicates combat state at a glance by drawing the lost `45%` scar brighter (`#c3d8f3`) than the surviving `15%` shield (`#92b8e8`), reading as 60% full (R177).

## r2 delta (0f8b615b)

Verdict: PASS (provenance verified: `t3_demo_4k_render.provenance.json`, `t3_demo_1080_render.provenance.json`, and `README.md` name clean code commit `1b08257d5570`).

1. **FIXED** (`t3kit_r1_4k_crop_motion_strip.png`, `LEAVE t 0.05` and `LEAVE t 0.08`): `Kit.leave()` now closes a centered clip aperture (`382 px` open at `t 0.05`, `215 px` open at `t 0.08`, vs `396 px` at `ENTER done`) with zero pixel differences inside the visible band; `SUNWARD VIGIL` stays `275x42 px` (`aspect 6.55`), bevel weight stays constant, and the visible 60-degree hex corners stay undistorted.
2. **FIXED** (`t3kit_r1_4k_crop_motion_strip.png`, `ENTER t 0.00`, `ENTER t 0.05`, `ENTER t 0.10`): `Kit.enter()` ember scan line and halo stay strictly inside the chamfered face, with zero overhang past the top 60-degree chamfers at `t 0.00` and the scan core and halo (`x = 638..1169` at `t 0.05`, `x = 1246..1777` at `t 0.10`) inset `12 px` inside the outer steel bevel and dark groove on both sides.
3. **FIXED** (`t3kit_r1_4k_crop_target_card.png`, `VX-31 LANCER` `SHIELD` bar): the lost `45%` shield scar now renders as dimmed desaturated Glacier (`#4c5561`, `L = 0.089`), clearly dimmer than the surviving `15%` live Glacier shield (`#92b8e8`, `L = 0.462`, `3.68:1` luminance separation) with a `2 px` pale Glacier receding cap (`#b8d1f0`) at the `60%` mark, so the bar reads at a glance as 15% remaining rather than 60% full.
