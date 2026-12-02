# Phase 3 and 4 readiness for the next playtest

**Start the screen mockups now.** The ship sizes and turn-flow fixes that B1/B2 needed have landed. The battle build still needs B3's text roles and a handoff from the owners of the marker and battle files. Put the existing sky sheets on Ryan's pick sheet while the banding owner finishes. The colour-grade test and the repair for the portrait PR's failed campaign check can also start.

Main read for issue #2594 was `831d66200ea79f42039607130a6d24741a683843`, Dec 1, 2026. The dispatch window runs from the Board's Dec 1 19:20 UTC brief to Dec 3 19:20 UTC. “On main” below means in that commit. Open PRs have their own heads. “Ready” means a worker can start the named part. Player acceptance requires the stated proof. [Pinned main](https://github.com/rcbailey12/voidsworn/tree/831d66200ea79f42039607130a6d24741a683843) · [Order and R498 owners](../../opus/plans/backlog_path.md) · [Nov 30 observations, RC1 to RC5](../../opus/plans/playtest_1130_root_causes.md)

## Phase 3 gates

| Backlog step | Gate at the pin | Files and owner |
|---|---|---|
| 3.4. Size and footprint, before 3.1 | **Landed.** #2470 turn end at `c913a08d`, #2473 line law at `e20fe9f6`, #2481 size ladder at `82734147` (includes #2462's one-piece hulks and stations), #2502 squadrons at `1511ffd8`, #2501 via PR #2508 two-hex ships at `397eb53e`. Use those sizes for pictures. #2459 retains its wreck-field picture at 170 and 26. #2545 and #2565 are narrower follow-ups below. | #2471 owns the curve in `godot/render/hull_table.gd` (`drawn_length`, `craft_length`). #2499 owns wings, #2501 owns the two-hex rule and drawing in `godot/rules/rules.gd`, `godot/render/board.gd` and `ship_view.gd`. Preserve the 15% class ladder, carriers between cruiser and battleship, and exactly two hexes for each top tier. Stations, wrecks, strike craft, future capitals and the Phase 1 Pyre-Barge baseline consume this law. Code proof lives in `size_law_check.gd` and `two_hex_2501_test.gd`. The #2471/#2459 picture brief below lists the remaining views and prior receipts. |
| 3.1. Battle readability, B1 plates, B2 move hexes, battle part of B3 | **Size and marker prerequisites pass. Build held at the pin.** #2545 has a scoped capsule-join fix ready for the next free turn in `ship_view.gd`. #2565 / PR #2580 at `9b3ea4c8` owns two-hex selection, target boxes and turn-end repairs, with failed All checks. #2357 and #2489 landed. PR #2494 at `52f5a333` and #2580 both edit `battle.gd`. The 0a queue also lists #2461, but its `067c6d89` diff has no `battle.gd` edit. Confirm that reservation on its next head. Start when the actual owners release the file. B3's mockup pass supplies the HUD roles and caps. | One board-marker owner succeeds #2470/#2473. It owns `godot/scenes/battle/battle.gd` (`_ship_plates` at 9028), `godot/ui/battle/ship_plate_layer.gd` (rail at 122), `ship_plate.gd`, `godot/render/line_style.gd` (`ROLE` at 33), their checks and RULEBOOK 9.4 in `.claude/rules/godot-ui.md`. #2565 owns the footprint fixes. #2473 already supplied the ghost, drop-line and terrain words. |
| 3.2. All-screen text, B3 | **Mockups ready. Implementation waits for Ryan's mockup pick.** Set roles and caps in the mockup pass so B1/B2 can consume them. One owner builds the shared kit and the nonbattle screens. The battle owner applies the approved caps to the HUD once. | B3 owns `godot/ui/theme/orders_kit.gd`, `godot/ui/campaign/campaign_ui.gd`, `shipyard.gd`, Career, Help and their callers. Extend headless state coverage from `godot/ui/battle/ui_shots.gd` and campaign fixtures. B3 counts the existing terrain labels. #2473 owns their wording. #1454 rules reference, #1885 boss intros, #1453 perks and #2484 portraits inherit the caps when worked. |
| 3.3a. Space look, B5, sky and stars | **Direction passes. Build held.** R512 took SKY-C. #2535 run 3 delivered the stage/pair and star sheets on green PR #2555 at `3a11e4cb`. P1 + ST-B is the author's recommendation. Record Ryan's r3 pick. #2595 is already designing the build. #1502 is open and claimed by Opus and must land its banding fix first. | #1502 owns `godot/world/world_sky.gd` and `world_bake.gd` until its panorama check passes and Ryan sees the sheet. One successor owns B5 and the previews. It takes the battle stage from the run, shares the campaign map's three-stage approach in `godot/ui/campaign/map3d_system.gd`, and uses `godot/world/world.gd` for the shared setting. Keep the existing tactical nebula and ion storm readable. |
| 3.3b. Map, cache and preview stage, same B5 job | **Held with 3.3a.** #2494 also touches `map3d.gd`. Take its map fix on the common base. Replace map shader text substitutions and reduce the map to one star field. Increase the 500 MiB disk cap with measured headroom before adding preview bakes. Main already prunes least-recently-used entries at `world_bake.gd:793`. Extend that policy and its held-texture proof. Then move each preview onto the same environment and lights. | B5 owns `godot/ui/campaign/map3d_shaders.gd` (`map_sky`, old `SKY`, `STARPTS`), `map3d_system.gd` (registry, `sky`, `backdrop`), `map3d.gd` and one preview helper. Its callers are `flagship_podium.gd` (podium and shipyard gantry), `fleet_portrait.gd`, `ledger_ship.gd`, `debrief_ledger.gd` and `killmail.gd`. Check the #2484 admiral view separately. B3 owns text at these screens and #2484 owns the paintings. |

The order correction is small. Move **only the B3 mockups and cap design** ahead of the battle implementation. Keep B1, B2 and battle copy together. Check every line role on the current sky, then run the same check on B5's final sky. That second comparison catches a legible move hex turning invisible against the brighter stage 3 Sun. [Screen acceptance](../../../docs/playbooks/screens.md) · [Two-hex follow-up](https://github.com/rcbailey12/voidsworn/pull/2580) · [R3 concept sheets](https://github.com/rcbailey12/voidsworn/pull/2555) · [B5 design job](https://github.com/rcbailey12/voidsworn/issues/2595)

## Phase 4 gates

These lanes stay open across releases. At the R495 full-playtest gate, the Board accounts for the current playtest work from phases 0 through 4, including open blockers. A finished review, an open tracker, and a change on main each mean different things. Until then Ryan judges pictures and listening sheets. The optional post-Phase-0 exe is a bug-only smoke run.

| Lane | Gate at the pin | Files, owner and next action |
|---|---|---|
| #256 outside check | **Available on a named, reviewable Opus PR.** For example PR #2461 has green hosted checks at `067c6d89`, but the Board's CLIPS3 receipt at `3fd32f0b` failed on the all-layers case. Correct that case before requesting a delta verdict for its fix. Hosted green alone does not clear the PC finding. | Muse owns the outside comment on the target PR, its diff and callers read-only. Current R499 replaces #256's old review-file instructions. R501/R502 route Claude code to Codex sol, Codex code to a Claude review, and big plan reviews to Astra. Muse and Artoo may read either. #2591 already owns the sol review of #2498. |
| #906 technical sweep | **Active.** Artoo works independently when it has a verified technical finding, naming the commit. | Artoo owns comments only. General sweeps go on #906 and PR-specific findings go on that PR. The Board checks them against main. There is no worker dispatch or file delivery. |
| #2251 Neon review | **Available, R508.** Run 2 finished on 13 green PRs against `4527cbb0` at 16:12 UTC. #2579 records that pass. The issue still shows a blocked label. A new pass needs an uncovered green head and a free Neon seat (#2588 is its roadmap review). | Neon owns its PR verdicts. For example #2482 is green at `7cf318c4`, beyond Neon's `80550e4e` verdict. Only the delta needs a read. Board owns any merge. Use R499 comment delivery. |
| #2340 PC runner, including #2458 | **#2340 done** via #2474 at `f3b3b4a0`. **#2458 ready for follow-up**, PR #2482 green remotely at `7cf318c4` but the lane receipt is unverified. Prove isolation on one Windows lane before rollout. #2558 landed in #2566. #2589 is working on the janitor. #2572 is queued behind #2482 and the shared runner files. | Codex runner lane owns `tools/pc/runner_common.ps1`, launchers, watcher and runner fixtures. #2458 owns profile isolation through post-agent checks and spend reconciliation. #2589 owns janitor launch/cleanup. #2572 owns verified comment-only delivery and failed preflight cleanup. Serialize shared edits with the Board. |
| #2366 Sound Wave H | **Weight-table gate passes.** #2465 / #2489 landed at `41682b5f`. Main has earlier staging (#2376), while PR #2598 at `e456a3f6` stages 93 rows, four candidates each. This is the next head to review. Generation, Neon ear screening, Ryan's keeper picks, then runtime wiring are distinct gates. Earlier round 2 screening does not approve these new rows. | Codex #2366 owns `contrib/opus/sound/{elevenlabs_waveh,wiring_waveh}.json`, the listening handoff, `godot/audio/{sfx,weapon_mix}.gd`, cue/clip tables and audio tests. Coordinate changes to `godot/fx/weapon_weight.gd` with #2461, the effects consumer. Preserve one R493 curve. |
| #2485 battle music | **Done.** Ryan picked the takes and seam. PR #2517 landed at `9d03f050`. The Directorate, Hullbreakers, Eclipse and boss have paired scores and sectors 1 to 3 have their own map loops. The PR's installed-build listen was outstanding. Include it in the player path. | Opus #2485 owns `godot/music/stem_pairs.json`, `music_player.gd`, `tracks/` and `test/music_check.gd`. Test fallback only for missing files. Wave H owns the effects mix. |
| #2379 DeepSeek colour-grade check | **Ready.** #2374 enabled the Forward+ grade and #2376 supplied the sound-plan docs. Main's `_check_post_fx_flags` leaves environment overrides set. The enabled grade still needs an independent test. Coordinate the one sound README line with #2366. | DeepSeek owns `godot/render/test/battle_post_fx_check.gd`, `docs/shots/issue-1779-codex/README.md` and the credit-cap line in `contrib/opus/sound/README.md`. Rendering behaviour belongs to the original grade owner. |
| #2384 DeepSeek housekeeping | **Done.** Closed by #2454 at `45f1d59d`. LOOP duty 10, the outside-check reference and lock wording were corrected. The simulator history and autostart items were already satisfied. | Original scope was `contrib/opus/LOOP.md`, `docs/RULEBOOK.md` and `tools/pc/autostart_on.bat` / `autostart_off.bat`. No dispatch. |

[Neon lane receipt](https://github.com/rcbailey12/voidsworn/issues/2251) · [Profile guard PR](https://github.com/rcbailey12/voidsworn/pull/2482) · [Wave H staged head](https://github.com/rcbailey12/voidsworn/pull/2598) · [Music acceptance](https://github.com/rcbailey12/voidsworn/pull/2517) · [Housekeeping closeout](https://github.com/rcbailey12/voidsworn/issues/2384)

## Section 6 and the full-playtest handoff

| Item | Gate and handoff |
|---|---|
| Admiral portraits #2484 | **Repair ready, merge held.** PR #2557 at `b0061cc5` has the eight missing paintings and four replacements on its branch. Adding painted admiral IDs changes the sorted generic captain pool. The campaign parity job failed. Codex #2484 owns `godot/portraits/index.json`, `portraits.gd` and its tests, with `godot/rules/captain_data.gd` as the save-facing caller. Preserve existing assignments and obtain the named sheet of all 24 for Ryan. B5 later checks their presentation. |
| Consistency audit #2367 follow-ups | **Assigned.** Carry the grade through #2379, ambience, engines, faction bodies and synth replacements through #2366, and confirm #2485 music on the installed build. **Idle motion held** under R474. `godot/fx/fx_idle.gd` stays off for this playtest. #1778 exteriors Wave 4 owns the redo on the rebuilt ships and its eventual timing proof. |
| Jobs explicitly held for Ryan after the playtest | **Hold.** #1454 key rebinding, colourblind mode and rules reference, #1508 release prep, #1510 ability spread after rebuilds, #1652 event chains, #1940 difficulty dial and #1941 faction economy. None is a prerequisite for this exe. Reuse B3 limits for future rules text. |

The Board's full-build evidence is a playable main commit with the accepted phase work together. For visual and teaching changes run `tools/pc/jobs/player_path.bat` on the shared installed build with a fresh profile and player defaults, Battles 1 to 3. Look at a crowded turn and a move over bright gas, a shipyard visit, the Sun's stage change, and listen for the correct score, engine and hit. Use fixed-seed camera 170 and 26 comparisons for diagnosis and separate stage 2/3 fixtures where the first battles cannot reach them. Heavy captures follow green checks and a passed review, through the PC queue. [Rule 12.6](../../../docs/RULEBOOK.md) · [Portrait PR](https://github.com/rcbailey12/voidsworn/pull/2557) · [Idle motion, Wave 4](../../opus/plans/ship_exteriors_plan.md)

## Issue bodies for the next 48 hours

Use the existing issue wherever a number is given, updating the current run in the body. For a new issue, substitute its assigned number for `<N>` in the branch. Recheck the owner's claim, existing branch, merged PRs and current head before dispatch. A conditional block starts when its named gate clears. The fixed blocks below include the working brief. The normal Board branch, review, PC and evidence rules apply.

### B3 screen audit and mockups | new issue, ready

```text
Owner: codex
Brief: below
Deliver to: contrib/codex/plans/screen_text_roles.md and the issue's mockup sheets
Branch: codex/issue-<N>
Base: main
Effort (Codex): high
Done when: Ryan can pick from 2 or 3 labelled mockups with real text. The audit lists each screen's decision, each role's proposed word cap, its worst live string, and where every moved item can still be found.

Run 1. Inventory battle HUD and hover, campaign map rail, sector intro, shipyard list, closed summary, open spec drawer and tooltip separately, prize, debrief, Progression, Lineage, Help, Career and modals including the rename dialog over the sector intro. Use the screens playbook and RULEBOOK 9.3, 9.4 and 9.10. The Board designs the options. Codex uses image generation from that written design to show comparable plain and busy states at 1920 by 1080. Put repeated key help in Help or a first-use tip. Mark the battle handoff for B1/B2. Supply code names and pick sheets at most 720 px tall. Bring the mockups to Ryan before changing screen code.
```

### B3 implement the picked caps | resume the same new B3 issue after the pick

```text
Owner: codex
Brief: below
Deliver to: godot/ui/theme/orders_kit.gd, nonbattle screen callers and one headless all-screen text check
Branch: codex/issue-<N>
Base: main
Effort (Codex): high
Done when: the picked roles bound static and dynamic text, the check catches a deliberately overlong block, debug overflow names its screen and role, and normal screen visits leave the save unchanged.

Land the shared role helper first so the battle owner can consume it. Exercise log lines, stacked status and combined perks as well as static labels. Walk the battle ui_shots states plus campaign, Career, Help, modal and shipyard states. Put full detail in the picked drawer, tooltip or Help destination. List every move. Keep battle HUD edits with B1/B2. Compare plain, busy, hover and modal views at 1080 and 1440 against the chosen mockup.
```

### Confirm remaining size-law pictures | #2471 with #2459, ready for the Board's queue

```text
Owner: opus
Brief: below
Deliver to: the #2471 and #2459 picture receipts and Ryan's pick sheet
Branch: opus/issue-2471 (existing issue, PC evidence only)
Base: main
Effort (Codex): n/a (Board PC queue)
Done when: #2471 has a before/after at 170 showing a six-ship fleet approaching a station and two adjacent capitals. #2459 shows one hulk or station per blocked area at 170 and 26. Each receipt names the build, camera and capture stage.

Match existing final-size receipts first and queue only missing views. Use the existing LB2462_WRECKFIELD job for #2459. Preserve the clear station ring and show which hex holds each piece. The Board already recorded the GHOST-2464 full-size crop, a PC WING-2499 pass, and TGT-2501 / MOV-2501 pre-merge captures. PR #2551 supplying the movement probe fix has since landed at 02064d36. Reuse those at their recorded stage. The installed-build player path supplies the final playtest comparison.
```

[Size-law receipt](https://github.com/rcbailey12/voidsworn/issues/2471) · [Wreck-field handoff](https://github.com/rcbailey12/voidsworn/pull/2462) · [Wing probe](https://github.com/rcbailey12/voidsworn/pull/2556) · [Two-hex evidence](https://github.com/rcbailey12/voidsworn/issues/2501)

### Two-hex marker joins | #2545, ready when the Board clears ship_view.gd

```text
Owner: codex
Brief: below
Deliver to: godot/render/ship_view.gd, godot/render/line_style.gd and a headless ring geometry check
Branch: codex/issue-2545
Base: main
Effort (Codex): high
Done when: each capsule join sample has exactly one core triangle for both the ally ring and its ghost. The check fails on the old band join and passes on the repaired one.

Start on main after the Board releases ship_view.gd from #2565. Take the shared join in the board-marker lane. Preserve regular ring coverage and the two-hex footprint. Hand the continuous capsule to B1/B2. Compare the same ally and ghost at 170 and 26.
```

### B1/B2 battle and HUD | new issue, after the marker and text handoffs

```text
Owner: codex
Brief: below
Deliver to: godot/scenes/battle/battle.gd, godot/ui/battle/ship_plate_layer.gd and ship_plate.gd, godot/render/line_style.gd, their checks and .claude/rules/godot-ui.md 9.4
Branch: codex/issue-<N>
Base: main
Effort (Codex): xhigh
Done when: a crowded battle shows full plates only for selected, hovered, targeted or aimed ships, a kill cut keeps attacker and victim, and every other visible ship has a team marker with hull and shield pips. Every line role has a recorded contrast result in both renderers.

Start from main containing the agreed battle.gd and line_style.gd predecessors and picked B3 roles. Fold battle key hints, terrain key and HUD copy into this pass. Retire the edge rail and leader lines. Change 9.4 to "no overlaps among the plates shown", preserving its 17 px and 4.5:1 text floors. Replace the rail expectation in ship_state_plates_check.gd. Prove click-through to the intended ship in a dense 12-ship fight, two-hex selection, hover, target and kill cam. Check every line_style role including move, ghost and drop-line against the darkest and brightest board of each sky region in Forward+ and Compatibility. Save the same seeds and views for the B5 rerun.
```

### Space, map and previews | one conditional build, use #2595's build brief

```text
Owner: codex
Brief: below
Deliver to: godot/world/world_sky.gd, world_bake.gd and world.gd, godot/ui/campaign/map3d*.gd, one shared preview stage and its callers, sky and cache checks
Branch: codex/issue-<N>
Base: main
Effort (Codex): xhigh
Done when: stage 1, 2 and 3 battle/map pairs show the same approach to the Hollow Sun. Each battle map shows exactly one other distant feature. The map has one star field, every preview case passes, and the final sky passes the saved B1/B2 contrast checks.

Board: file once after #1502 lands, Ryan picks the #2535 r3 pair/star treatment, and #2595 hands over the design. Use its build details in this issue. The #1502 receipt measures baked radial/gas steps with mean brightness within 1% and shows nebula_storm and deep_storm before/after at 12x contrast. Keep that check passing.

Always show a distant Hollow Sun, small at stage 1, closer and brighter at 2, dominant behind the board at 3. Match the map's sector_look. Select one additional distant feature per map, repeatable across reloads. No second nebula or storm layer. Improve the existing stars' composition and depth without increasing their count. Retain the RULEBOOK 10.11 reference of about 400 pinpoints in a 45-degree battle frame. Compare the bake, star layers and map point shell independently. Move map differences to uniforms, remove the duplicate shell or consolidate it, and retire the unused SKY, its registry entry and sky() together.

Measure the cold and warm disk working set in a throwaway cache. Raise the 500 MiB cap, extending existing LRU eviction and pinning. Force eviction during a scene change and prove held planet/preview textures remain valid, old unused bakes leave, and the cache returns within budget. Use bake_cache_cap_check.gd and bake_service_check.gd.

Use one helper for the environment, lights and optional sector sky. Check shipyard gantry, flagship podium using the shared Sun, fleet portrait, ledger ship, debrief, killmail and admiral view separately. Preserve transparency where the preview composites onto the UI. Show 170/26, stage and renderer-labelled comparisons and separate timing/visual results. Give the recorded B1/B2 fixtures their final run.
```

### Review a green change | #256, next uncovered Opus head

```text
Owner: muse
Brief: below
Deliver to: one review comment on the assigned implementation PR
Branch: none (comment only)
Base: main
Models (Muse): Rey blind first, DeepSeek, Qwen, Grok and Flash, Rey chairs
Done when: one verdict names the exact reviewed SHA, files and callers checked, blockers with file:line and a fix, and what could not be verified.

Board target for this window: the corrected #2461 head after its all-layers PC case is fixed. Put that head in this issue body before pickup and skip an already reviewed delta. Follow docs/REVIEW_PROTOCOL.md and independent-audit. Check the real weapon weight consumer, all-layers hit fragments, the same-weapon shield comparison and the PC receipt. Leave fixes and merge with their owners.
```

### Review the new green runner head | #2251, next available pass

```text
Owner: neon
Brief: below
Deliver to: a verdict comment on PR #2482
Branch: none (comment only)
Base: main
Models: Neon (T3)
Done when: a Neon verdict names the current green head, the previous pin, mergeability, and every remaining profile-guard or lane-canary blocker.

Resume after the current Neon assignment. Compare the previous #2482 verdict at 80550e4e with 7cf318c4 or its green successor. Check guard coverage through post-agent checks, paid-spend recording and the distinction between an idle-profile canary and log-only monitoring while Ryan plays. Follow docs/REVIEW_PROTOCOL.md and skip a delta already covered on the target. The Board handles the merge.
```

### PC profile proof | #2458 on PR #2482, ready for its owner

```text
Owner: codex
Brief: below
Deliver to: tools/pc runner guard and its fixtures on PR #2482, one Windows lane canary receipt
Branch: codex/issue-2458
Base: main
Effort (Codex): high
Done when: the canary exercises the real launcher and post-agent checks in throwaway profiles, the idle user's log, saves and world_bakes compare unchanged, and the failure fixture still records spend. Report the standing result and playing-mode coverage separately.

Resume from 7cf318c4. Resolve the lane's failed standing result against hosted green. Verify two overlapping test runs cannot rotate the player's log. When Ryan is playing report exactly which writes the guard can distinguish. Keep this in #2458 and coordinate runner_common.ps1 with #2589. Roll one lane before refreshing others.
```

### Runner delivery follow-up | #2572, after #2482

```text
Owner: codex
Brief: below
Deliver to: tools/pc runner and contrib/opus/tools runner fixtures
Branch: codex/issue-2572
Base: main
Effort (Codex): high
Done when: fixtures confirm comment delivery against the target PR, review scratch and inherited commits never trigger a review push, and a preflight failure leaves neither task file in the checkout.

#2474 and #2558's #2566 are on main. Wait for #2482 and coordinate runner_common.ps1 with the active #2589 janitor run. Cover clean and unexpectedly edited review trees and missing comment delivery. Keep scratch outside the checkout. Run the runner fixtures and standing checks.
```

### Sound Wave H | #2366, after review of staging

```text
Owner: codex
Brief: below
Deliver to: the existing #2366 listening page and keeper list, then godot/audio cue and clip tables, sfx.gd, weapon_mix.gd and audio tests
Branch: codex/issue-2366
Base: main
Effort (Codex): high
Done when: the Board has a row-by-row listen and spend receipt for the approved run. After Neon screens the takes and Ryan picks, a real battle plays the picked ambience, faction ship and light-craft engines, and material-appropriate hits at their R493 weights.

Start from reviewed #2598 staging. The Board runs generation on the PC against the approved plan and credit cap. Keep the four-take floor per cue, including each faction's ship and craft loops. Separate candidate counts from approved keepers. Carry forward the earlier screening for unchanged takes. Master and check loop seams. Verify the actual direct ambient_bed route, distinct death bed, size-0 engine route, synth fallbacks and metal, organic and crystal bodies. Check per-shot weight versus salvo envelope on the real weapon table and coordinate weight edits with #2461. Keep the unused scrape banked unless a real contact event exists. Show the before/after listen on the same hull and target. Review staging, generation and wiring as separate receipts.
```

### Colour-grade check and two doc lines | #2379, ready

```text
Owner: deepseek
Brief: below
Deliver to: godot/render/test/battle_post_fx_check.gd, docs/shots/issue-1779-codex/README.md, contrib/opus/sound/README.md
Branch: work/issue-2379-deepseek
Base: main
Effort (Codex): high
Done when: isolated headless assertions cover all six flags, the allowed-renderer case exercises the enabled grade, each case restores all VS_BATTLE_* variables, both doc lines match runtime, and standing checks pass.

Use the workhorse's DeepSeek arm branch above when updating #2379's older unsuffixed branch line. Prove the headless guard test fails if the guard is removed. Use the renderer seam to exercise the enabled grade. Document the Forward+ default and VS_BATTLE_LUT=0. Correct the per-run credit-cap wording with #2366 on its latest README if still stale. The other five effects keep their defaults.
```

### Admiral portraits and campaign saves | #2484 on PR #2557, repair ready

```text
Owner: codex
Brief: below
Deliver to: godot/portraits/index.json, portraits.gd and tests on PR #2557, plus its named contact sheet
Branch: codex/issue-2484
Base: main
Effort (Codex): high
Done when: all 24 admiral views find the intended painting, adding an admiral leaves seeded generic captain assignments and saved portrait IDs stable, campaign parity passes, and Ryan can review the named 24-face sheet.

Resume b0061cc5. captain_pool() currently derives membership from painted entries and captain_data.gd indexes the sorted pool by hash. Preserve the pre-art generic pool per faction and exercise the real caller with the expanded art index. Read back existing saved portrait IDs. Compare the saved campaign outcomes without regenerating them to mask reassignment. Reuse the existing paintings. Give B5 the admiral presentation case when the repaired head passes.
```

The existing #1502 banding run, #2535 sheet delivery, #2595 design, #2565 footprint repair and #2589 janitor run already have briefs and owners. The Board can use their receipts directly. #2593 is preparing the test-gap inventory for the same phase areas. Use its findings in the relevant owning job. [Job method](https://github.com/rcbailey12/voidsworn/issues/2592) · [Review routing](../../../docs/REVIEW_PROTOCOL.md) · [Section 6 source audit](../../opus/reviews/consistency_audit_1129.md)
