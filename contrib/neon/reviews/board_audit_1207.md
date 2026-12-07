Verdict: 16 items found
Model: gemini-4-neon

# Board Audit: Overnight Work, Today's Work, PC Queue, and Roadmap (Dec 7 2026)

Refs #3214. Read-only audit (no code, asset, or tool edits).
Window checked: Dec 6 18:00 UTC to Dec 7 16:13 UTC (60 merged PRs including PR #3213, 38 remaining open PRs, 80 open issues, `godot/` runtime flags and pilot gates, and the PC queue snapshot on issue #3214 at 16:05 UTC).

---

## Findings (Most Serious First)

### 1. Layered-effects default conflict between PR #3153 and issue #3212, with `layers/scorch.gd` undoing PR #3051
- **Kind:** conflict
- **Evidence:** Open PR #3153 (`d20cf5fe`, issue #3123) rewrites `godot/fx/fx_layers.gd` so unset = weapon layers only (`muzzle, body, trail, impact, shield`) and deliberately keeps `scorch` and 2419 death layers opt-in. Issue #3212 (filed Dec 7 15:52 UTC; Artoo comment 15:59 UTC) asks for unset = `"all"` (every layer). Turning on `"all"` enables `godot/fx/layers/scorch.gd:189-219`, whose lines 201-210 inject `EMISSION += fx_hc * fx_cr * fx_t * 1.1 * fx_sw` on Sunward (`fx_v2 == 0`) and Hullbreaker (`fx_v2 == 2`) hull plating, directly undoing merged PR #3051 (`354e7f02`, issue #3047) and R558 (one-model rule).
- **Fix:** Assign one owner to merge issue #3212 into PR #3153, delete the plating `EMISSION` block at `godot/fx/layers/scorch.gd:201-210` (keeping soot and Glasswright fractures), then default all approved layers ON while keeping `VS_LAYER_SPLIT=off` for control comparisons.

### 2. Approved layered effects are still OFF for players on `main`
- **Kind:** turned off
- **Evidence:** `godot/fx/fx_layers.gd:57-71` defaults `VS_LAYER_SPLIT` / `rendering/effects/layer_split` to `""` (all 11 layers off), and `godot/project.godot` does not set `rendering/effects/layer_split`. Every approved weapon and death look since R485/R506 was captured with `VS_LAYER_SPLIT=all`, while players still get flat legacy weapons and retired lime-orb Chorus deaths (re-proved today in PR #3208 `contrib/neon/reviews/look_3018_r5.md` on `pc-out-3018r7`). PR #3153 (`d20cf5fe`) has been starving in the solo GPU queue since Dec 6 (`q_gpu3123_ft_d20cf5fe_1206.bat`).
- **Fix:** Land the reconciled PR #3153 + #3212 default flip after a solo frame-time check and prove an untouched exported build runs the layered Chorus death and layered weapons with no env var set.

### 3. Four PC branch waiters and two Neon review PRs are stuck dead on failed or missing CI runs
- **Kind:** missed
- **Evidence:**
  - `slice3068r3` waits for green `All checks` on PR #3087 (`cb8439e8`), which is conflicting with `main` (`behindBy: 59`) and never triggered `claude-pr-checks` (only `route` ran at 15:50 UTC).
  - `turns3066r5` (PR #3073 `d225afc8`, run `47830259927` at 13:24 UTC), `look3019r11` (PR #3045 `1d492e60`, run `47833447849` at 13:42 UTC), and `look3136r2` (PR #3149 `ca31f871`, run `47828295394` at 13:13 UTC) all failed `Standing checks` during the 13:05-13:48 UTC broken-main window (when PR #3083's `OPUS3064_DEBRIS.bat` broke `solo_steps_lint.js` until PR #3200 fixed it) and were never re-run, leaving all three waiters idle for 2+ hours.
  - Neon review PR #3198 (`ear_3147_sound_j1_r3.md`, `fdc94f09`, run `47830667037` on `main_sha=f4825b77`) and PR #3201 (`look_3019r10_fa16e98e.md`, `52557832`, run `47831372485` on `main_sha=f4825b77`) failed `gpu_slots_tests` (`soloStarvation3182`) for the exact same broken-main reason and remain red and unmerged.
- **Fix:** Rebase PR #3087 onto `main` and re-run `checks.yml` on PRs #3073, #3045, #3149, #3198, and #3201 so the stuck waiters fire and both Neon reviews merge.

### 4. Four Dec 6 solo GPU jobs are starving behind staged work while two of their PRs already conflict with `main`
- **Kind:** conflict
- **Evidence:** PC queue snapshot on issue #3214 (section 1): `q_gpu3080_proxy_d5f19da0_1206.bat` (PR #3093 `d5f19da0`, **conflicting**, `behindBy: 62`, also conflicts with PR #2969 in `fx_death.gd:_refine`), `q_gpu3063_fxdir_ae795202_1206.bat` (PR #3085 `ae795202`, **conflicting**, `behindBy: 65`), `q_gpu3123_ft_d20cf5fe_1206.bat` (PR #3153 `d20cf5fe`, `behindBy: 42`), and `q_gpu3055_exe_212740a1_1206.bat` (PR #3079 `212740a1`, `behindBy: 42`). All four predate merged PR #3083 (`fx_death.gd`), PR #3135 (`fx_weapons.gd`), and PR #3186 (`solo_steps_lint.js`), and at 15:59 UTC the queue head `q_gpu3062r6` logged `SLOT IDLE >=10 min: 5 of 6 running, 10 queued` blocked by a solo wait/run hold.
- **Fix:** Rebase PRs #3085 and #3093 onto `main` (and sequence PR #2969 ahead of #3093 on `fx_death.gd`) before running solo GPU hours on stale Dec 6 pins, then drain the four solo jobs in order.

### 5. Four completed Neon PASS packages (audio and galaxy) have not been shown to Ryan, and zero new stings or J1 sounds are wired in
- **Kind:** missed
- **Evidence:**
  - **Issue #3125 / PR #3131** (`77ea6dda`, asteroid scrape, faction shield breaks, Hullbreaker death vent): Neon `contrib/neon/reviews/ear_3125_r3.md` merged at 12:51 UTC (PR #3177, **4/4 PASS**, all 5 groups PASS) and `checks.yml` has been green since 04:51 UTC, yet PR #3131 sits open as a draft with 0 comments and no Ryan card (`HANDOFF.md` section 0 requires same-hour delivery of Neon PASSes).
  - **Issue #3115 / PR #3117** (victory, boss, defeat stings): Neon `contrib/neon/reviews/ear_3115_stings_r2.md` merged at 12:51 UTC (PR #3175, **3/3 PASS** on `voidsworn-relay` `pc-out-3115r2` `1b3ba949`), yet issue #3115 still has the `running` label and Run 1 generation brief (Artoo comment 05:17 UTC), with no listening page sent to Ryan and no Run 2 wiring PR (players still hear the old free-library fanfares).
  - **Issue #3147 / PR #3178** (`c56ffa3b`, Sound J1): Neon `ear_3147_sound_j1_r3.md` (PR #3198, 13:27 UTC, `voidsworn-relay-2` `pc-out-3147r3` `387cda94`) passed both re-rolled rows (**23 of 23 J1 rows PASS**), stalled only by the broken-main CI failure on PR #3198.
  - **Issue #3120 / PR #3126** (`c0428b53`, galaxy rectangle fix): Neon `look_3120_galaxy_r1.md` (PR #3210, 15:45 UTC, checks green, `voidsworn-relay-2` `pc-out-3120r1` `7c2e37fd`) is **PASS** on the edge fix and ready for Ryan's A/B size pick (recommends Pick B, 12-14 deg).
- **Fix:** Send Ryan one batched decision card covering #3125, #3115 (with natural-length call), #3147 J1, and #3120 (Pick B), merge PR #3131 on his OK, and launch Run 2 wiring jobs for #3115 and #3147.

### 6. Four Ryan-approved exterior jobs are still held on already-merged PRs (#2881 and #3048) while fleet pilots bake without them
- **Kind:** missed
- **Evidence:**
  - **Issue #2916 Run 3** (Ryan Dec 5 01:52 UTC "Build those three": `FS-hegemony`, `FS-deathless`, `FS-corsair` hull supplements): brief says `queue after PR 2881 merges`, still `Owner: codex` (violates R557), unstarted 18 h after PR #2881 merged (Dec 6 21:53 UTC), while `PILOT3124` (PR #3143, running) and `PILOT3122` (PR #3134, queued) are already baking 11 Meridian and Eclipse hulls without `FS-hegemony` / `FS-deathless`.
  - **Issue #2910 / PR #2922** (R548 Sunward warm identity, Ryan Dec 4 12:04 UTC "B plus A's trim"): PR #2922 (`8006a3ae`) is **conflicting** 138 commits behind `main`, still `Owner: codex`, and edits `forged_plates`, which PR #3159 (`q_gpud2_pilot_174449bc` running now) bypasses by moving all Sunward hulls onto `forged_scale`.
  - **Issue #2964 Run 13 / PR #2968** (Glasswright blown-glass Direction B "Drawn cane", Ryan Dec 6 13:06 UTC pick, plus removing `ithar_GP1`-only gates and lifting the R555 refraction check at `godot/fx/test/layered_beam_check.gd:138-140`): brief says `HOLD: start only when Muse issue 3043 lands`; PR #3048 merged Dec 7 00:01 UTC (16 h ago), yet PR #2968 (`872519d5`) sits **conflicting** (`behindBy: 94`) and Run 13 has not started.
  - **Issue #2924 Run 7 / PR #2934** (Neutral station + battle shipyard on ships' metal stack, R494, Ryan Dec 4 19:36 UTC): brief says `QUEUE ONLY AFTER 2851 MERGES`; still `Owner: codex` and unstarted 18 h after PR #2881 merged (`PR #2934` is stale Run 6 `ba5de4dc`, `behindBy: 131`).
- **Fix:** Re-assign #2916, #2910, #2964, and #2924 to Opus worker threads (R557), launch #2964 Run 13 immediately, and decide whether #2916 and #2910 fold into #3124/#3155 before final fleet rebakes to avoid baking every hull twice.

### 7. The RGBA16F HDR sky-banding fix (#1502) is gated to preview/env-var mode only, leaving live players on 8-bit banded skies
- **Kind:** turned off
- **Evidence:** `godot/world/world.gd:608-613` and `632-634`: `_sky_hdr_enabled()` only returns `true` when `VS_SKY_HDR_BAKE=1` or `_sky_preview_cfg` is non-empty (`ordinary battles keep RGBA8; preview or VS_SKY_HDR_BAKE=1 uses RGBA16F`). Issue #1502 has sat open with no PR or owner since Dec 2, after its Dec 2 comment folded it into the #2662 sky build (PR #2746 merged with this preview-only gate left intact).
- **Fix:** Flip `_sky_hdr_enabled()` to default `true` on Forward+ (measuring VRAM and frame time in #3068 or #3096) or assign an Opus worker to close issue #1502 so live battles match the band-free preview sheets.

### 8. Approved post effects, idle motion, kit rollout gates, and relay cleanup trims remain off or pilot-gated on `main`
- **Kind:** turned off
- **Evidence:**
  - `godot/render/look.gd:467-473`: `DOF`, `SHOCKWAVE`, `SSR`, `LENSING`, and `DECALS` all default OFF (only `LUT` is on); PR #3166 (`da58dba4`) still leaves `POST_FX_ON` at LUT-only pending `q_gpu3062r6`.
  - `godot/fx/fx_idle.gd:64-67`: `VS_IDLE_MOTION` / `rendering/effects/idle_motion` defaults `false`; PR #3158 (`eb80c2b0`, `IDLE3157R6` running) keeps it off and still needs Artoo's clearance fix before any flip (plus Ryan's call on RULEBOOK 7.5 capital idle roll).
  - `tools/blender/kits/voidsworn/stack.py:317` (`if code != 'V16_37': return None`): R540 Sunward forged finish is still gated to `V16_37` on `main` (PR #3159 removes it, `q_gpud2_pilot` running).
  - `tools/blender/kits/chorus/armour_variants.py:18`, `plates.py:405`, `stack.py:382`, `tools/recipe/check_export.py:399,571`, `tools/recipe/export7.py:169`: Chorus `C1+A3b` satin grown shell is still gated behind `R209_LOOK_VARIANT` on `main` (PR #3036 removes it, not yet merged).
  - `tools/blender/kits/ithar/hull.py:363,569,625` (`K.code == 'ithar_GP1'`): Glasswright seated leaves, crossbar, and optic remain gated to Prism `I15_11` only on `main` (waiting on unstarted #2964 Run 13).
  - Merged PRs #3193 (`janitor_relay_trim.ps1`) and #3196 (`janitor_relay2_retention.ps1`): both relay mirror trim (`relay_mirror_trim_on.txt`) and relay-2 prune (`relay2_prune_on.txt`) are switched off (preview-only) until Ryan approves.
- **Fix:** Track all six gates on one pre-playtest checklist, ask Ryan for his yes on `relay_mirror_trim_on.txt` and `relay2_prune_on.txt`, and verify every visual default flips before cutting the next exe.

### 9. Duplicate PRs, mis-queued GPU mode, temporary R556 geometry shrink, and unsequenced hot-file overlaps
- **Kind:** conflict
- **Evidence:**
  - **PR #3089 (`f39cd4bb`) vs PR #3166 (`da58dba4`)**: both open for issue #3062 with contradictory merge instructions (`PR #3166` says "do not merge separately; merge into PR 3089", while `HANDOFF.md:51` says "merge 3166 to main and close 3089").
  - **PR #3134 (`c6a2e036`, H9E Vanguard, queued `q_gpu3122r2_pilot`)** shrank real nozzle width `0.74 -> 0.60` (violating R556) to bypass the `check_export.py` bug that PR #3143 (`9f5b68c6`, running `q_gpu3124_pilot`) fixes; `0.74` must be restored after PR #3143 lands before H9E's R547 final bake.
  - **`q_gpu3061_cage6_8deca5c0_1207.bat`** (PR #3091, running now) was queued in `shared` mode by mistake (PC queue section 2); two other shared-mode jobs failed today (`LIGHT3062R5`, `PILOT2966R12` try 1).
  - **Unsequenced hot files across open PRs:** `godot/fx/fx_death.gd` (PRs #2969, #3093, #3204, #3045, #3092, plus #3171); `godot/scenes/battle/battle.gd` (PRs #3079, #3105, #3131, #3161); `godot/render/ship_view.gd` (PRs #3073, #3084, #3158, #2968); `tools/recipe/check_export.py` (PRs #3036, #3143, #2968); `fx.reset_director()` handoff between PR #3079 and PR #3085; and `C19_51_unbaked.sheet.txt` across PRs #2968, #2969, #3036, #3159, #2922.
- **Fix:** Close PR #3089 once PR #3166 passes, require PR #3134 to restore `0.74` nozzles after PR #3143 merges, let `cage3061r6s` re-queue PR #3091 staged if it refuses, and enforce one explicit merge train per hot file (`fx_death.gd`: #2969 -> #3093 -> #3204 -> #3045; `check_export.py`: #3036 -> #3143 -> #2968).

### 10. Issue #3197 (export bot hang) closed on PR #3213's merge without PC export proof, and PR #3088 conflicts with `main`
- **Kind:** playtest surprise
- **Evidence:** PR #3213 (`d7b2cfc9`) merged and closed issue #3197 at 16:12 UTC based on cloud headless placeholder runs only; PR #3213's own body warns that 8K planet bakes took 47 s on the PC vs 8 s in the cloud, so the 600 s bot-run ceiling may still overrun on a loaded PC. Issue #3197's Done-when explicitly required `EXPORT3081 rerun publishes a candidate`, and PR #3088 (`7ec6ee25`, the 2.47 GB package trim) is conflicting with `main` (`behindBy: 65`) with no rerun queued.
- **Fix:** Rebase PR #3088 onto `main` (which now includes PR #3213) and queue `EXPORT3081_COMPARE.bat` on the PC to confirm the real-hull exported build clears both bot smokes before treating #3197 as verified.

### 11. Green PRs #3105 and #3036 and updated PR #3092 have no queued PC job or waiter, while PC tool watchers are stalled on stale `tools_live`
- **Kind:** missed
- **Evidence:**
  - PR #3105 (`ee7a3a9c`, issue #3102, fixes 200-line campaign-quit material-null log and nameplate-over-turret) has been green since Dec 6 19:08 UTC (`behindBy: 61`), with `OPUS3102_LOOK.bat` neither queued nor waited on.
  - PR #3036 (`380d2ce8`, issue #3018 run 8) went green at 15:52 UTC with no `FINAL3018R8` job or waiter armed (and waits on PR #3045 to drop Chorus tear depth to `0.012`).
  - PR #3092 (`27d80173`, issue #3065 run 4, checks in progress) pushed a fix after Neon r3 FIX FIRST (PR #3207), with no PC job or waiter armed for `27d80173`.
  - PC queue section 3: `pilot3180` has logged nothing for 8+ hours (armed 07:42 UTC), `tools3193` is watching stale `tools_live 1452f2ec` (predating PRs #3196, #3202, #3199, #3206), `PILOT3122` run 1 left failed-relay leftovers on the PC (section 5), and four jobs (`PILOT3124`, `PILOT3122 r2`, `PROXY3080`, `EXE3055`) have no dedicated Neon waiter (relying on `neon_look_1207b` and `neon_look_skip_1206.txt`).
- **Fix:** Refresh `tools_live` past PR #3206 (`e62bbc7d`), queue `OPUS3102_LOOK.bat` on PR #3105, arm waiters for PR #3092 (after Artoo's probe fix) and PR #3036 (after PR #3045), and verify those four jobs are not listed in `neon_look_skip_1206.txt`.

### 12. Ryan's Dec 6 "browser game" UI overhaul (#3137) is unstarted, and the campaign map still uses the old sky (#3114)
- **Kind:** playtest surprise
- **Evidence:** Issue #3137 (`labels: neon`, filed Dec 6 21:27 UTC from Ryan's playtest quote "reads a bit as a browser game ... SO much text on shipyard") has 0 comments, no PR, and no `contrib/neon/reviews/ui_ux_direction_1206.md` file. Issue #3114 (Ryan Dec 6 20:53 UTC: campaign map still uses different backgrounds and sun) is held on PR #3089/#3166 with no worker claimed.
- **Fix:** Dispatch issue #3137 to Neon immediately so concept directions are ready for Ryan, and claim #3114 as soon as PR #3166 merges.

### 13. Hollow Sun lens quad draws hard rectangular borders and a radial seam on the accretion disk (no issue filed)
- **Kind:** playtest surprise
- **Evidence:** Newly identified today in PR #3211 (`contrib/neon/reviews/look_3068r2_360de253.md`, `voidsworn-relay-2` `pc-out-3068r2` `360de253`): on `main`, `godot/world/world.gd` (`dead_star()`) draws the gravitational lens on a finite camera-facing `QuadMesh` (`half = Rsh * 5.0`), producing sharp horizontal, vertical, and diagonal cutoff borders over the bright disk and lensed arc across all 8 `look/moments/*__c170.png` frames, alongside a straight radial polar-UV brightness seam in `WS.DISC`. No open issue tracks either defect.
- **Fix:** File a dedicated issue to smoothly fade the `WS.LENS` quad radius to zero well inside its bounds and remove the azimuthal wrap seam in `WS.DISC`.

### 14. Active PR and `main` quality traps: false-PASS capture scripts, Glasswright balance deficit, unclaimed `station_fall` error, and RNG check flake
- **Kind:** playtest surprise
- **Evidence:**
  - **PR #3161 (`d446a953`, issue #3111 run 2, `q_gpu3111r2_ui` queued):** Artoo (02:04 UTC) proved `contrib/opus/tools/issue3111/blocked_shot_capture.gd:82-91,157-163` ignores `save_png` failure and can exit PASS with zero screenshots; also merged full-run sim PR #3188 (`contrib/opus/sims/issue-3111/report.md`, 5,760 campaigns) shows Glasswrights sit ~14 points under the Standard mean on both arms while Hullbreakers (Veteran) and Eclipse (Standard) newly cross the +/-3 band under R560, and `contrib/opus/findings/R560.md` exists only on PR #3161 while `R561.md` is already on `main`.
  - **PR #3092 (`27d80173`, issue #3065 run 4):** Artoo (16:05 UTC) proved `godot/render/test/trim_relief_probe.gd:102-128,235-243` pools non-wreck surfaces into the wreck relief ratio and ignores the on/on noise floor, so PASS does not prove wreck relief survived.
  - **Issue #3171** (filed Dec 7 04:18 UTC, unclaimed): headless null-material ERROR in `godot/fx/fx_death.gd` `station_fall` on `main`.
  - **PR #3204 (`a5929e54`):** PR body documents that `small_wreck_calm_check` caps calm spin at `0.3` while the formula reaches `0.35`, passing on `main` only by RNG sequence luck.
- **Fix:** Fix `blocked_shot_capture.gd` before accepting `UI3111R2` PASS, flag PR #3188's Glasswright Standard deficit to Ryan, fix `trim_relief_probe.gd` to measure wreck trim surfaces only, claim #3171, and align `small_wreck_calm_check` with the real spin formula.

### 15. Merged issues left open and missing roadmap follow-up issues
- **Kind:** roadmap gap
- **Evidence:**
  - **Six issues whose PRs merged with scope done are still open (violating R288):** #3047 (PR #3051 merged Dec 7 00:00 UTC, Neon PASS in `implementation_block_review_1206.md` item 16), plus review issues #3146 (PR #3154), #3116 (PR #3128), #3113 (PR #3119), #3070 (PR #3072), and #3043 (PR #3048), all merged Dec 7 00:01 UTC. Also #2953 (PR #2981 merged Dec 6 00:08 UTC) still waits on Ryan's `FREE_GPU_SLOTS_1205.bat` and one clean live day.
  - **Four missing or mis-wired follow-ups:** (a) no issue tracks swapping `godot/render/hull_table.gd:10` from `H9_23` to `H9E` after PR #3134 passes R547; (b) PR #3150 (#3141) split "item 3 (the two UID warnings)" to its own job, but no open issue exists for it; (c) no issue owns removing `lod_bias = 128.0` for general wounds (PR #3093 kept it; #3077 only removes it for pre-authored plate pops); (d) issue #3077's `HOLD` omits #3080/PR #3093 even though #3080 says plate pop-off builds on the destruct proxy (Artoo on #3077).
- **Fix:** Close #3047, #3146, #3116, #3113, #3070, and #3043; add #3080 to #3077's `HOLD`; and file the `H9E` `hull_table.gd` swap, the #3141 UID-warnings fix, and the general `lod_bias = 128.0` follow-up.

### 16. Stale status/roadmap docs, missing RULEBOOK 3.3 FINDINGS rows, and stale `Owner: codex` headers
- **Kind:** roadmap gap
- **Evidence:**
  - `HANDOFF.md` section 0 is 12 hours stale (`34317085`, Dec 7 04:05 UTC): still lists merged PRs #3083, #3135, #3144 as in flight or waiting on Ryan, and omits `voidsworn-relay-2` (R561), PR #3204, PR #3213, and issue #3212.
  - `contrib/opus/plans/backlog_path.md` has not been updated since Dec 2 and omits the Dec 6-7 slice (#3061-#3068), R553-R561, and the current implementation block.
  - `docs/ship_pipeline/FLEET.md` still lists 10 installed hulls (`V14_23` S9O, `V17_37`, `V18_51`, `D9_23`, `D20_23`, `D21_23`, `D22_23`, plus 3 Eclipse variants) as `Pending / Not recorded` ("Ryan has not seen it in game yet"), and still points `S1_51`/`S2_23`/`B23_51` at closed issue #1373 (completed Nov 22).
  - Merged PRs #3090 and #3193 changed RULEBOOK 3.3 (janitor runs during GPU claims and cleans Neon worktrees/exports) without recording FINDINGS rows (R214/R291).
  - Open ship-build issues #2910, #2916, #2924, #2486 (and `board\queue_1202.txt`'s 6 finished/superseded lines) still carry `Owner: codex` despite R557 moving ship builds to Opus workers.
- **Fix:** Refresh `HANDOFF.md` section 0 and `backlog_path.md` at the next Board swap, update `FLEET.md` approval states and retire the `#1373` pointers, add FINDINGS rows if the RULEBOOK 3.3 changes are permanent, and flip #2910/#2916/#2924/#2486 headers to `Owner: opus`.

---

## PC Queue Pin vs GitHub Head Cross-Check (16:05 UTC Snapshot)

| Queue / Waiter | Mode | PC Pin | Live PR & Head | Match / Status |
|---|---|---|---|---|
| `q_gpu3062r6_light_da58dba4_1207.bat` | staged 6 8 (queued) | `da58dba4` | PR #3166 `da58dba4` | Pin matches, checks green. Duplicate PR #3089 still open at `f39cd4bb`. |
| `q_gpu3139r2_death_a5929e54_1207.bat` | staged (queued) | `a5929e54` | PR #3204 `a5929e54` | Pin matches, checks green. |
| `q_gpu3067_droplines_fbafe1c3_1207.bat` | staged 6 8 (queued) | `fbafe1c3` | PR #3084 `fbafe1c3` | Pin matches, checks green (`behindBy: 54`). |
| `q_gpu3111r2_ui_d446a953_1207.bat` | staged 6 8 (queued) | `d446a953` | PR #3161 `d446a953` | Pin matches, checks green; Artoo false-PASS capture bug open. |
| `q_gpu3080_proxy_d5f19da0_1206.bat` | solo (queued Dec 6) | `d5f19da0` | PR #3093 `d5f19da0` | **Starving + PR conflicting with `main`** (`behindBy: 62`). |
| `q_gpu3123_ft_d20cf5fe_1206.bat` | solo (queued Dec 6) | `d20cf5fe` | PR #3153 `d20cf5fe` | **Starving** (`behindBy: 42`); conflicts in scope with issue #3212. |
| `q_gpu3063_fxdir_ae795202_1206.bat` | solo (queued Dec 6) | `ae795202` | PR #3085 `ae795202` | **Starving + PR conflicting with `main`** (`behindBy: 65`). |
| `q_gpu3055_exe_212740a1_1206.bat` | solo (queued Dec 6) | `212740a1` | PR #3079 `212740a1` | **Starving** (`behindBy: 42`). |
| `q_gpu1423r17_pilot_95bdfebe_1207.bat` | staged 1 4 (queued) | `95bdfebe` | PR #2978 `95bdfebe` | Pin matches, All checks green (`behindBy: 61`). |
| `q_gpu3122r2_pilot_c6a2e036_1207.bat` | staged 1 4 (queued) | `c6a2e036` | PR #3134 `c6a2e036` | Pin matches; still has temporary `0.74 -> 0.60` nozzle shrink. |
| `q_gpu3061_cage6_8deca5c0_1207.bat` | **shared** (running) | `8deca5c0` | PR #3091 `8deca5c0` | Pin matches, green; queued shared by mistake (`cage3061r6s` standby). |
| `q_gpu3096r2_bakes_a1c6e704_1207.bat` | staged 6 8 (running) | `a1c6e704` | PR #3099 `a1c6e704` | Pin matches, checks green (`behindBy: 62`). |
| `q_gpu3124_pilot_9f5b68c6_1206.bat` | staged 1 4 (running) | `9f5b68c6` | PR #3143 `9f5b68c6` | Pin matches, green; lacks #2916 identity supplements; no dedicated Neon waiter. |
| `q_gpu3157r6_idle_eb80c2b0_1207.bat` | staged (running) | `eb80c2b0` | PR #3158 `eb80c2b0` | Pin matches, checks green. |
| `q_gpud2_pilot_174449bc_1207.bat` | staged 1 4 (running) | `174449bc` | PR #3159 `174449bc` | Pin matches, green; lacks #2910 R548 Sunward warm identity. |
| Waiter `slice3068r3` | branch waiter | `cb8439e8` | PR #3087 `cb8439e8` | **STUCK:** PR conflicts with `main`, `claude-pr-checks` never ran. |
| Waiter `pilot2966r12bb` | branch waiter | `4d2db884` | PR #2969 `4d2db884` | Pin matches; checks currently running. |
| Waiter `look3019r11` | branch waiter | `1d492e60` | PR #3045 `1d492e60` | **STUCK:** `checks` failed at 13:42 UTC on broken main, never re-run. |
| Waiter `look3136r2` | branch waiter | `ca31f871` | PR #3149 `ca31f871` | **STUCK:** `checks` failed at 13:13 UTC on broken main, never re-run. |
| Waiter `turns3066r5` | branch waiter | `d225afc8` | PR #3073 `d225afc8` | **STUCK:** `checks` failed at 13:24 UTC on broken main, never re-run. |

---

## Plain-Words Summary for Ryan

A lot of real fixes landed overnight and today (the battle audio mix, smooth torpedo launch, ship-hull death debris, the new `voidsworn-relay-2` repo, and the bot-hang fix), and the PC queue pins themselves match GitHub. The main problems to clear right now are:

1. **Things still turned off for players:** Layered weapon and death effects are still off by default, and the two open jobs meant to turn them on (#3123 and #3212) disagree on what to enable (turning on `"all"` blindly would bring back the glowing orange hull cracks we just removed). Also, the 16-bit HDR sky fix for sky banding only runs in previews today, not in live battles.
2. **Work sitting stuck in the pipeline:** Four PC branch waiters (for turns, Chorus wounds, the shipyard bay, and the slice test bed) are stuck on failed or missing checks from earlier today's brief main break, and four solo GPU timing jobs from Dec 6 are still waiting behind staged work while two of their PRs already need a rebase.
3. **Finished passes waiting for your eye:** Four audio and visual packages already passed Neon's check (the one-faction audio cues, the new win/boss/defeat stings, all 23 Sound J1 rows, and the galaxy box-edge fix) and are ready to show you so the new sounds can be wired into the game.
4. **Approved ship and UI work waiting to start:** Your approved faction trim supplements (#2916), Sunward warm trim (#2910), Glasswright blown-glass rebuild (#2964 Run 13), and metal-stack station/shipyard (#2924 Run 7) are all unblocked now, and your Dec 6 "PC/console UI" pass (#3137) has not been picked up yet.
