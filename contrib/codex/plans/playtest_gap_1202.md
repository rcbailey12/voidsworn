# What is left before the full playtest

Refs #2712. Board decision sheet, December 2, 2026.

**Start the damage reader on the load-fix branch now.** The last recorded attempt stopped at checkout before Codex ran. The Board can clear that hold by putting `Base: neon/issue-2655` on a line by itself in #2503. Cold run 5 missed the 50 ms gate on both the visible draw and the ship build slice. Neon is fixing both on the existing load PR. The smoke build waits for a passing cold run. Meanwhile keep the sound, sky, portraits, weapon assets and ship kits moving. Ryan gets one Windows build with the results of all four phases and the finite content installed. The earlier bug-only smoke exe has a separate purpose. [Reader brief](https://github.com/rcbailey12/voidsworn/issues/2503) · [Failed checkout and fix](https://github.com/rcbailey12/voidsworn/issues/2503#issuecomment-7345352721) · [Release ruling](../../../docs/RULEBOOK.md#2-the-board-and-the-agents)

**OBSERVED** on December 2. At 12:38 UTC local HEAD, origin/main and REST main agreed at `eecb6ac10`. The sweep covered all 78 open issues and 27 open PRs, the 300 most recently updated closed PRs, recent closures, owner-account receipts and older merges on main. At 12:47 UTC live main was `386a6e5d`, with #2684 merged, 26 open PRs and a new Chorus review, #2715. At 13:20 UTC main still matched that revision. The tables include the later cold-load failure, completed sound batch and ear review, sky handoff and #2716 grade review. A 13:42 UTC recheck adds #2717 and Ryan's two rulings on live main `d48c10b4`. At the 14:06 UTC cutoff, main was `98483c5e` with the grade test merged. The Board filed the Undo fix and two performance reviews. Issue bodies define the current run. A runner claim is evidence of a start, a merged design is evidence of a design, and an installed hash is evidence of a publish. **INFERRED** covers dispatch order, remaining work without a delivery receipt, estimates and the likely critical path. [Checkout](https://github.com/rcbailey12/voidsworn/tree/eecb6ac10a3d5c55ac7168cd4e925388dec85a12) · [Live main at cutoff](https://github.com/rcbailey12/voidsworn/commit/98483c5ea1f251027896850debde495d77734009) · [Owners and order](../../opus/plans/backlog_path.md) · [Program tracks](../../../docs/playbooks/PROGRAM.md)

## Ranked jobs to reach the build

Read down for priority when two jobs want the same person, file or GPU. Independent rows start as soon as their inputs exist. A number in the last column takes the Board to the corresponding paste block below. Existing open PRs stay with their authors.

| Rank | Phase and delivery | State at the pin (OBSERVED unless marked INFERRED) | Release condition or next issue body |
|---:|---|---|---|
| 1 | 0. Cold first battle, #2466 | **Open PR** [#2665](https://github.com/rcbailey12/voidsworn/pull/2665) replaces the still-open [#2494](https://github.com/rcbailey12/voidsworn/pull/2494). **Running** Neon #2655 run 6 reached `a20cd77c`. Artoo found that movement clearance reads heading as padding at that head. Sol approved the decoder guards at `dc76f2f2`. Cold run 5 at `bb3558ce` failed with an I15_11 build slice of 60.260 ms and a 94.015 ms visible draw. It counted all 60 uncovered draws and zero surface/mesh compiles across them. | Fix the build slice and trace the slow draw and late D20_23 reveal. Correct the clearance regression. Review and run cold test 6 on the new SHA. Each build slice, live-layer reveal and uncovered draw must meet 50 ms. Require the I15_11 warm-up rows, zero post-cover surface/mesh compiles, cover check and clean Eclipse/station Forward+ logs. Close out #2494 after its work lands. [Run 5 result](https://github.com/rcbailey12/voidsworn-relay/blob/pc-out-codex2466cold/out_20261202_062316_21486/cold/load_result.txt) · [Current fix brief](https://github.com/rcbailey12/voidsworn/issues/2655) · [Sol review](https://github.com/rcbailey12/voidsworn/pull/2665#issuecomment-7346177203) |
| 2 | 1. Damage labels in live play, #2503 | **Not started.** Issue is open, no delivery PR. Checkout exit 14. Its current body explicitly permits a stacked start. | [Brief 2](#2-read-existing-damage-labels-on-the-wounded-ship-resume-2503). Start while Neon fixes the cold load. Coordinate changes to the shared hull file. Merge in order, #2665 then #2503. |
| 3 | 1 to 2. Prove the break on D21_23, then prove a bite and an asymmetric or organic hull | **Not started** (INFERRED). Stage 7 can already write labels. The installed wounded-ship proof is still owed. | [Brief 3](#3-prove-the-installed-wounded-cruiser-then-the-fleet-rollout-case). First proof releases faction deaths and wreck integration. The second releases fleet v2 exports. [Ship plan 11.6](../../opus/plans/ship_exteriors_plan.md#116-where-it-lands-proof-first-and-cost) |
| 4 | 1. Authored Sunward and Glasswright death pilots and one heavy metal hit | **Open PR.** [#2543](https://github.com/rcbailey12/voidsworn/pull/2543) owns the #2533 proof atlases, meshes and bake route. The proof pack is behind `.gdignore`. | Finish full-size art and PC bake with #2533. The #2419 runtime owner takes the selected resources at rank 11. |
| 5 | 0 to 1. Correct the vent, killing hit and weapon weight | **Open PR.** [#2703](https://github.com/rcbailey12/voidsworn/pull/2703) owns the torn-face gas and line-spark fix. [#2702](https://github.com/rcbailey12/voidsworn/pull/2702) owns one killing hit, one weight and the all-layers shield-break spark. **Merged** #2660 diagnosis, #2670 ruling and #2671 ring removal. | #2710 and #2707 review. Verify #2703's wreck test at `559b3150` and the actual vent at 170/60/26. CLIPS10 captured wave 1, but its ALL spark check failed. Retest on the candidate. [Vent verdict](https://github.com/rcbailey12/voidsworn/pull/2703#issuecomment-7345542275) · [CLIPS10 evidence](https://github.com/rcbailey12/voidsworn/issues/2419#issuecomment-7333636356) |
| 6 | 2. Approve installed finish on six pilot hulls | **Open PR.** [#2582](https://github.com/rcbailey12/voidsworn/pull/2582) is the earlier comparison. [#2668](https://github.com/rcbailey12/voidsworn/pull/2668) is the active R523 finish at `32ec1dae`, where Neon repaired the opt-in for pilot paint. **Running** #2714 plans the rollout. | Show installed Today, same-geometry Control and revised A at 170, 26 and close. Ryan chose A and kept the faction colours. His acceptance releases production. R526 keeps a faction on today's finish in the player build until every hull in it is ready. Pilots stay in review builds. [Review](https://github.com/rcbailey12/voidsworn/pull/2668#issuecomment-7344599025) · [Rollout owner](https://github.com/rcbailey12/voidsworn/issues/2714) |
| 7 | 3. Sky preview and banding, #2662 with #1502 | **Open PR.** [#2682](https://github.com/rcbailey12/voidsworn/pull/2682) is look development, now at `5f6cba08`. **Merged** direction #2555/#2646, design #2620 and fidelity revisions #2661. | Board verified cache isolation and released a PC capture pinned to `8c19101a` after cold run 5. Its sheets are diagnostic pending the Sol recheck on the later revision. Show three Suns, P1 galaxy and ST-B stars at 170/26 and a 4K crop. Production follows Ryan's approval at rank 20. [Review](https://github.com/rcbailey12/voidsworn/pull/2682#issuecomment-7345348842) · [Board capture handoff](https://github.com/rcbailey12/voidsworn/pull/2682#issuecomment-7346069809) |
| 8 | Sound. Wave H redo and approved takes | **Merged** #2598 staging, #2615 first picks, #2663 redo prompts, [#2667](https://github.com/rcbailey12/voidsworn/pull/2667) ear review and [#2684](https://github.com/rcbailey12/voidsworn/pull/2684) third-batch prompts. The first batch produced 372 takes and 63 keep rows. The redo produced 120 takes and 22 of 31 rows passed Neon. The third batch produced **31 of 31 takes for 315 credits**. Neon passed six of eight rows. **Blocked on Ryan** for final keeper choices, including the Glasswright pulsar. | [Brief 8](#8-finish-the-third-wave-h-audition-next-run-on-2611). Present the reviewed pools. Keep the current hull patter and the approved Hullbreaker hulk vent where their top-ups failed. The six missing routes now have usable candidates. Install decisions at rank 14. [Third-batch ear verdict and receipt](https://github.com/rcbailey12/voidsworn/issues/2611#issuecomment-7346221545) |
| 9 | Portraits. Four Glasswright admiral concepts | **Running** #2621 run 5 on [#2638](https://github.com/rcbailey12/voidsworn/pull/2638). **Merged** [#2557](https://github.com/rcbailey12/voidsworn/pull/2557) for the other 20. Ryan chose GW-10 Ribbon visor at 12:33 UTC. | Neon reviews four named faces with finished cowls and restrained ship colours. Ryan accepts that set before rank 19. [Current run and pick](https://github.com/rcbailey12/voidsworn/issues/2621) |
| 10 | 0 and 3. Turn, scale, markers, saves and shared baseline | **Merged** #2357/#2597 frame and sky-read work, #2470/#2537 turn flow, #2473 ghost/lines, #2481 size and #2462 placement, #2502 wings, #2508 two hexes, #2580 then #2610 two-hex targeting/joins, #2482 player-profile isolation. **Not started.** [#2718](https://github.com/rcbailey12/voidsworn/issues/2718) owns Undo after Continue. **Open PRs** [#2685](https://github.com/rcbailey12/voidsworn/pull/2685) save restore, [#2701](https://github.com/rcbailey12/voidsworn/pull/2701) Drill, danger and ram, [#2705](https://github.com/rcbailey12/voidsworn/pull/2705) scale guard. | Existing owners settle the shared test preloads and independently pin the two-hex expectation. Keep the installed size/placement views in the final evidence. [Brief 10](#10-settle-the-two-hex-terrain-and-exit-cases-left-by-2580). R525 settles mixed terrain and Breakthrough exits. Apply it after #2701 in the #2694 rules area. Verify AI use of the same rule with #2717. [Brief 10b](#10b-restore-undo-after-continue-use-the-filed-2718) can start alongside the two-hex work with one owner for restore integration. The Board can make the bug-only smoke build after rank 1. |
| 11 | 1. Wire the pilots, compare off/all, ship the passing default | **Running** #2419 tracker. **Merged** #2428/#2434, #2444/#2445, #2639 (supersedes closed #2498), #2489 shared curve and #2461 weapon wave 1 with its switch off. **Not started** (INFERRED) for the shipped authored binding and default acceptance. | [Brief 11](#11-put-the-three-authored-pilots-in-the-game-and-enable-the-passing-set-2419). One integration owner takes the hull and ship FX hooks after #2665/#2503. On the same candidate, test the default in ordinary play, the explicit switches, actual sampled art, flash, timing and clips. |
| 12 | 2. Match the installed ships to the production recipes | **Not started** (INFERRED) for the final all-faction ledger. Inventory tooling #2406, lossless gate #2397, fit checks #2467 and recipe plan #2634 are **merged**. | [Brief 12](#12-verify-the-installed-roster-before-queuing-a-faction-1778). Get the baseline now. It releases kit work by showing which hull, variant, wing and fallback is actually loaded. [Recipe list](rebake_per_faction_r511_1201.md) |
| 13 | 3. Screen text audit and mockups, then implement the chosen caps (B3) | **Not started** (INFERRED). [#2613](https://github.com/rcbailey12/voidsworn/pull/2613) delivered briefs only. | [Brief 13](#13-choose-screen-text-roles-then-apply-them-outside-battle-b3). Start the audit today. Ryan's mockup pick releases the screen kit and the battle plate brief. |
| 14 | Sound. Master and wire engines, bed and combat, orders and UI keepers, #2366 | **Open PR** [#2686](https://github.com/rcbailey12/voidsworn/pull/2686) is #2659's zero-credit mix, ducking, intensity, weight and sting fix. **Not started** for the approved clip installation. Main still loads `res://audio/synth/ambient_bed.ogg`. [Live loader](../../../godot/audio/sfx.gd) | [Brief 14](#14-wire-approved-engines-bed-and-wave-h-keepers-resume-2366). Prepare the 63 approved rows now. #2659 owns shared code until its merge. Add later approvals incrementally. Preserve the ordinary exit-to-title and Continue tests. |
| 15 | Sound. Wave I's remaining authored cues | **Merged** [#2637](https://github.com/rcbailey12/voidsworn/pull/2637) stages 23 routes and a 92-take manifest. **Not started** (INFERRED) for generation, ear choices, mastering and playback. | [Brief 15](#15-generate-and-select-wave-i-from-the-merged-manifest). Board verifies the Wave I spend receipt under R457. Include the selected Wave I assets in the #2366 playback pass. [Sound plans](../../opus/sound/README.md) |
| 16 | 1. Complete the six faction deaths and wounds | **Running** [#2713](https://github.com/rcbailey12/voidsworn/issues/2713) owns the plan. **Merged** #2623 and #2641 designs. **Not started** for the six complete installed recipes. | [Brief 16](#16-complete-all-six-faction-deaths-under-2419). Prepare separate assets beside #2503. Integrate Chorus first, then the five others, including both pilot factions, after the cruiser break and ship-level FX handoff. |
| 17 | 1. Weapon waves 2 through 8 | **Not started** for rollout. **Merged** [#2643](https://github.com/rcbailey12/voidsworn/pull/2643) provides the seven waves. #2436 closed after wave 1. | [Brief 17](#17-finish-weapon-effects-in-waves-2-to-8-successor-to-2436). Author disjoint assets now. One successor to #2436 wires waves in order in `fx_weapons.gd`. Existing mounts can proceed beside deaths. |
| 18 | 2. Port and finish the replacement hulls and faction kits | **Open PR** [#2522](https://github.com/rcbailey12/voidsworn/pull/2522) owns the Bastion/Hearth sheets. **Not started** for their builds and the current-kit H7/H8 ports. H9E recipe **merged** #2272. #1423 has a predecessor hold. #2392 fallback has **open PR** [#2689](https://github.com/rcbailey12/voidsworn/pull/2689), with Neon reviewing under #2715. | Briefs [18a](#18a-build-hammer-and-hearth-after-the-sheets-land), [18b](#18b-finish-the-picket-cordon-and-vanguard-family-resume-1412), [18c](#18c-release-the-eclipse-battleship-in-the-order-ryan-approved-1423), [18d](#18d-finish-kit-mount-diet-and-map-inputs-on-the-owning-faction-runs-1778). H4_11 #1681 and #1684/#2411 diets go into their own faction's batch at rank 22. Check the Chorus publish history below before allocating a builder to #1291. |
| 19 | Portraits. Install the four approved faces and prove old saves | **Not started**, depends on Ryan accepting the rank 9 concepts. #2638's delivery excludes game files. | [Brief 19](#19-install-the-four-accepted-glasswright-admirals). Use existing admiral IDs, crests and assignment logic. Check all 24 at actual UI size in the Windows package. |
| 20 | 3. Ship the accepted sky through battles, map, caches and previews | **Not started** for production. **Merged.** [#2704](https://github.com/rcbailey12/voidsworn/pull/2704) delivered the colour-grade path test at `98483c5e` after #2716 review. | [Brief 20](#20-carry-the-accepted-sky-through-play-saverestore-and-previews-next-2662-run). Follow the accepted #2682 and cold-load work. Take sky and bake ownership from #1502. Recheck the grade, finish pilots, FX and HUD on this sky. |
| 21 | 2. One neutral station and its kit | **Blocked on Ryan** seeing the installed #2446 detail method, per [#2486](https://github.com/rcbailey12/voidsworn/issues/2486). The neutral station decision is settled. | [Brief 21](#21-build-the-neutral-station-on-the-approved-detail-method-2486). One asset across battle and campaign, with a clear ring. Keep the teaching exception. |
| 22 | 2. Complete the finish and publish once per faction, including fit, lossless maps and idle-motion proof | **Not started** for production. **Merged** #2417/#2422/#2426 stacks, #2432 slit, #2447 pearl, #2446 Sunward detail kit, #2424 diet tools and #2427 cap/cover fix. | [Brief 22](#22-ship-the-verified-fleet-one-production-pass-per-faction-1778). Start Sunward after the accepted pilot and v2 proofs. Each faction takes the actual replacements, shared kit, mounts, applicable diet and 1908 re-export on one reviewed pin. Switch the complete faction together under R526. Credit #2460's 21 rows within these passes. |
| 23 | 2. Kit debris, joint-matched wrecks and wreck performance | **Not started** for [#1362](https://github.com/rcbailey12/voidsworn/issues/1362) rollout. Placement landed inside #2481. | [Brief 23](#23-supply-loose-scraps-broken-ships-and-settled-wrecks-from-the-same-parts-1362). Inventory kit pieces now. Joint-matched work follows #2503 and the seam and exposed-inside owners. Show the same pieces in all four destinations. |
| 24 | 1. Small-craft and neutral station effects, step 6 | **Not started**. Final craft sizes are on main. Station effects need the installed #2486 asset. | [Brief 24](#24-finish-small-craft-effects-and-then-station-effects-2419-step-6). One small-craft pass, then one station pass under #2419. |
| 25 | 3. Battle plates, move hexes and HUD copy (B1/B2) | **Not started**. Marker and size foundations landed. The final sky, B3 roles and shared battle-file handoff are still due. | [Brief 25](#25-replace-the-battle-plate-rail-and-prove-the-move-hexes-b1b2). Check actual clicks in a crowded fight and lines on dark and bright boards in both renderers. |
| 26 | Windows full playtest candidate and installed playback | **Not started**. Music [#2517](https://github.com/rcbailey12/voidsworn/pull/2517) is **merged**. Perf fixtures [#2699](https://github.com/rcbailey12/voidsworn/pull/2699) are **open PR**. | [Brief 26](#26-prove-and-hand-off-the-r515-windows-playtest-build). [#2717](https://github.com/rcbailey12/voidsworn/issues/2717) verifies the Duet findings against the current heads. The paired performance reviews [#2719](https://github.com/rcbailey12/voidsworn/issues/2719) and [#2720](https://github.com/rcbailey12/voidsworn/issues/2720) check which reports reproduce and which already have owners. Route confirmed blockers to the existing owners. Join ranks 1 to 25 on one main SHA with verified installed content. Give Ryan the double-click Windows build only after its package and normal-play checks pass. |

## Critical path and the twelve lanes

**INFERRED** fastest order. Start #2665 and stacked #2503 together. Land #2665 with the cold proof, land the reader, then do the D21_23 proof. From there two branches can make progress together. Death integration needs the cruiser proof, accepted pilot art and the passing player default. Fleet production needs the bite and organic/asymmetric proof, the revised finish pictures and a ready kit per faction. Its last replacement, publish and hash readback can hold the build even when all six paint stacks have merged. The station feeds step 6. On a third branch the sky preview goes to Ryan, then production sky, then the HUD on the brightest and darkest boards. Run the screen mockups, sound auditions and four portraits early enough that none first reaches Ryan on build day. The full exe waits for the **last** branch, followed by one package pass on their common commit. The board has no measured end-to-end duration for these branches. [Damage sequence](../../opus/plans/ship_exteriors_plan.md#116-where-it-lands-proof-first-and-cost) · [Effects sequence](../../opus/plans/layered_effects_plan.md#3-the-steps)

**OBSERVED** latest public runner receipts by lane at the snapshot. Confirm occupancy against the PC before assigning a slot. **INFERRED** next use is a reservation after each owner delivers. Check the live queue and delivery branch before assigning it. Do not evict a running seat. Opus owns ship construction and #2419 integration. Neon and Muse review looks and sound. Codex can prepare fixtures, code and separate asset inputs.

| Lane | Latest claim seen | Useful work as capacity frees |
|---|---|---|
| A (main) | #2659 sound mix, PR #2686 | Finish that branch. Prepare #2366 keeper mastering and launch the Board's pinned sound/playback jobs when ready. |
| B | [#2676 Godot check audit](https://github.com/rcbailey12/voidsworn/issues/2676#issuecomment-7335586354) after #2694 | Finish tracing checks that swallow runtime errors. Protect A/B capacity for cold run 6, D21_23, reviewed pilot/sky captures and measured FX comparisons. |
| C | #2698 death vents, PR #2703 | Finish the vent test. Then hand #2419 a per-layer binding fixture and the shield-break check. |
| D | [#2717 Duet verification](https://github.com/rcbailey12/voidsworn/issues/2717#issuecomment-7347560559) after the grade review | Hand confirmed defects to their named owners, beginning with #2718 for Undo. Then take B3's screen inventory, longest-string fixtures and mockup spec. The Board routes the pictures through an eligible seat. |
| E | #2691 perf fixtures, PR #2699 | Finish pin verification. Prepare the Windows package check and asset inventory comparison without running the GPU. |
| F | #2581 look-bench error reporting, PR #2584 | Prepare B1/B2's 12-ship, two-hex, carrier and click fixtures outside shared runtime files. |
| G | #2621 four admiral concepts, PR #2638 | Keep its ownership. Hand off accepted images to the portrait installer. Use the approved image service or A/B for local heavy work. |
| H | #2712, this plan | On delivery, take #2503 at the corrected Base if still unclaimed. This is the first code vacancy to fill, whichever letter opens first. |
| I | #2609 Windows test teardown, PR #2631 | On release reconcile #1778's installed inventory and the surviving kit/debris list. Hand both to the owning leads. |
| J | #2713 six-faction death plan | Prepare one isolated faction asset input from the accepted plan. #2419 integrates the common death files. |
| K | #2714 six-faction finish plan | Prepare the surviving hull/slot and lossless-map checks for the faction owners. |
| L | Finished #2683's sky recheck, then [#2706's load-fix review](https://github.com/rcbailey12/voidsworn/issues/2706#issuecomment-7344609888) at 12:59 UTC | Check for a subsequent claim. If free, take #2503 on the corrected Base. Otherwise assign it to the first code vacancy. |

C to L are code-only. Start an eligible code slice while a PC run waits. GPU work goes through the Board queue, `gpu_go.txt`, `tools/pc/tmo.bat` and the actual slot file. An ordinary capture takes weight 1, Blender 2 and frame timing the GPU solo. Reserve the next slot for proof that releases other work. A collision in `battle.gd` goes in this order: first the cold/footprint owners, then the #2503 kill handoff and the FX or sound owner's narrowly scoped calls, then the HUD. #2665 → #2503 → #2419 own shared hull/ship FX in turn. #2703 hands death code to that lead. #2702 and #2659 reconcile shared weight and battle code before later weapon waves. One lead lands each wave's changes to `fx_weapons.gd`, including any victim-debris change requested by deaths. A faction's kit and paint stack each have one editor. Keep reviews moving before the queue grows beyond the Board's roughly six waiting delivery PRs. [R498 owner table](../../opus/plans/backlog_path.md#0a-who-owns-what-r498-ryan-nov-30-2026-2156-utc) · [Seat table](../../opus/LOOP.md#the-seats-who-does-what-and-how-each-is-started-rewritten-nov-15-2026-from-the-nov-14-update-r250-older-seat-text-is-in-docsarchiveloop_history_2026-11-14md)

## Picks for Ryan

| When the Board has the evidence | Plain question and what it releases |
|---|---|
| Now, if the reviewed listening page is ready | “Which of these redo takes should go in? For the Glasswright pulsar, keep the bright beam or switch to the warmer bowed sound?” Play the current cue and alternatives at matched volume. Record choices for the 22 passed redo rows and six passed third-batch rows. Retain the previous keepers for the two failed top-ups. Keep the two pulsar styles in separate choices. |
| After the revised six-ship capture | “Can this finish go onto the rest of each fleet? Which ship still looks flat or too brightly painted?” Show A beside the installed ship and the rebuilt control. Include the Sunward #2446 detail view for the station and the installed S9O Warden before its repaint. |
| After the sky preview passes review | “Do the three Suns, the spiral galaxy and the stars look finished beside the ships?” Approval releases production sky wiring. P1 and ST-B are already chosen. |
| After the GW-10 four-up | “Are Aelith, Thorne, Mirelle and Vaelen ready to use? Does any hood or colour need another pass?” Approval releases installation of the four. |
| After the B3 mockups | “Which version makes your next action clearest? Open the drawer to check whether the detail you want is still there.” The choice releases text caps and full/pip plate work. |
| At the remaining content reviews | Batch the faction deaths, weapon looks, finished hulls, the neutral station, later audio keepers and any readable idle motion by ready set. Ask “Use this version, or which named item needs another pass?” For #1423 bring the violet battleship choices only after its replacement prerequisite. For Wave I have the Board check for Ryan's agreed run before putting a spend decision to him. |

**OBSERVED scope decisions.** Hammer, Hearth D/G, H7/H8, H9E Spineguard, Chorus CH-DEATH-C, no grey death rings, R523 A, GW-10 and P1/ST-B already have answers. Ryan also decided the two-hex rule and the whole-faction finish rule. Either hex can exit. Cover or a storm on either hex counts once. A faction switches its finish only when all its hulls are ready. [R525](https://github.com/rcbailey12/voidsworn/commit/8149e7a06e21ee1b768801a7d75349ee9c91901f) · [R526](https://github.com/rcbailey12/voidsworn/commit/d48c10b4dc1dcc704cb619faed6241229408754b) #1988 and the three torpedoes in #1943 were explicitly shelved. That torpedo wave stays held unless Ryan reopens it. #1454, #1508, #1510, #1652, #1940 and #1941 are held beyond this build. #1542's old warm-up project stays parked. #1152's speed job merged in #1173. Preserve existing insides through the playtest where the separate interior split awaits replacements. Standing reviews, runner repair, cleanup and speculative perf improvements have no place in the finish count. Fixes from those lanes that affect the candidate stay with the named owner. [Held work](../../opus/plans/backlog_path.md#6-held-for-after-the-playtest-or-for-ryan) · [Shelving decision](https://github.com/rcbailey12/voidsworn/issues/1988)

**OBSERVED hull receipts worth keeping.** H7/H8's old #1725 was closed with its sources preserved. H9E has a merged recipe and Ryan's approval to paint. The current-kit install still needs checking. The fleet register and merged manifest rows already record the five Chorus hulls: C10 #1526, C11 #1533, C12 #1534, C13 #1465 and C14 #1538. The 34-recipe plan puts ten replacement rows in a separate bucket. Do not infer ten missing builds from that count. Reconcile the installed hashes, outstanding fit/finish obligations and accepted geometry per row. Credit the existing Chorus builds and give any proven gap to #1291 and the Chorus lead. [Fleet register](../../../docs/ship_pipeline/FLEET.md) · [H7/H8 disposition](https://github.com/rcbailey12/voidsworn/pull/1725#issuecomment-7293222744) · [H9E paint approval](https://github.com/rcbailey12/voidsworn/issues/2094#issuecomment-7229479862)

## Issue bodies for work without a delivery PR

**INFERRED** estimates are agent runs and review rounds, based on the roadmap's pilot sizes. Each block is one job or a named follow-up run under its existing owner. Use an existing issue number where shown. For a new issue, substitute GitHub's number for `<N>` when filing. Put the one current run first. Use the sibling #2713 and #2714 briefs for their detailed faction runs once accepted. File each delivery once. The branch name alone goes on each Base line. Ship builds use the current fleet picks and section 7 of the ships playbook. The Board records the reviewed source pin, receipts and Ryan's decision on each visual delivery.

### 2. Read existing damage labels on the wounded ship, resume #2503

```text
Owner: codex
Brief: below
Deliver to: tools/recipe/destruct_v2.py, the Godot hull/death reader and its focused tests
Branch: codex/issue-2503
Base: neon/issue-2655
Effort (Codex): xhigh
Done when: A wounded v2 hull splits on the labelled joint while a v1 hull in the same battle still uses its original cut. The test fails on the old reader.

The Board approved starting on neon/issue-2655. Stage 7 already nests v2 inside the v1 envelope. Read segment ownership through import and wound reconstruction. Map room roles for all six factions, preserve joint faces and wound edges, and check valid, absent and invalid labels. Trace the killing weapon through playback. Change that hook only where missing. Test neither, one and both joints, death_seam_check and three overlapping kills in both flash modes. Reconcile #2665's reviewed decoder before landing.
Size: 2 to 3 implementation runs, 1 to 2 review rounds.
```

### 3. Prove the installed wounded cruiser, then the fleet rollout case

```text
Owner: opus
Brief: below
Deliver to: Board PC relay under #2503, stage 7 trial sidecar, hull hash, death clips, export and performance receipts
Branch: work/issue-2503-proof
Base: main
Effort (Codex): n/a, Board PC proof
Done when: The D21_23 receipt proves a labelled split with the wound still open. A second receipt proves a bite and an asymmetric or organic hull before fleet rollout.

After #2503 and #2665 land, follow ship_exteriors_plan.md 11.6. Trial export the existing Eclipse Zenith without repaint. Show clean and wounded blast, cut and big kills, the correct inner faces and final hex. Fail if v2 silently falls back. Exercise all legal joints, one v1 ship and three overlapping kills in normal and reduced flashing. Record stage time, hashes and breakup-only timing. Give the first result to deaths and wrecks immediately. Then exercise a real bite and an asymmetric/organic fixture. Measure shadow/LOD changes separately and together at rank 23.
Size: 1 to 2 agent runs per proof step, 1 review round per step.
```

### 8. Finish the third Wave H audition, next run on #2611

```text
Owner: opus
Brief: below
Deliver to: listening page and Ryan's keeper record under #2611, with source hashes for #2366
Branch: work/issue-2611-audition
Base: main
Effort (Codex): n/a, Board audio run with Neon ear review
Done when: Ryan can play the approved original and reviewed redo candidates at equal level. #2366 receives a take-by-take decision, including the pulsar, with a source file for each keeper.

Use the finished outputs. Original batch relay 22bad8b2, first redo 3fec2890, third batch 4bba9118. The third run finished all 31 takes for 315 credits. Neon has reviewed them and recommends keeping the existing hull patter and only t2 for the Hullbreaker hulk vent. Present the 22 first-redo rows and six new passes, including the single acceptable Eclipse death vent. Preserve the 63 earlier decisions. Compare the bright versus warm Glasswright pulsar as a separate choice. Record the final pools, rejected rows and any remaining shortage for the wiring owner.
Size: 1 listening-page and keeper handoff run, 1 decision review round.
```

### 10. Settle the two-hex terrain and exit cases left by #2580

```text
Owner: codex
Brief: below
Deliver to: godot/rules/rules.gd, sim_bot.gd and the existing footprint, scenario and AI checks
Branch: codex/issue-<N>
Base: main
Effort (Codex): high
Done when: A two-hex ship exits through either occupied hex, gains nebula/debris cover from either and takes a single storm tick if either hex is in a storm. Player play and the bot agree. Single-hex controls and existing pivots pass.

Use the M5 handoff from #2717 as the same successor job. Start on main after #2701 lands and reconcile #2685's restore change. Apply Ryan's recorded R525 to the shared footprint and objective helpers. Test bow-only, stern-only, both and neither for Breakthrough, nebula/debris cover and ion damage. Show that double occupancy applies each effect once. Check legal AI paths and activation against the same rule. Update the rulebook with the landed behavior. Provide Godot saved-result and sim deltas for any changed battle. Leave unrelated AI tuning to its owner.
Size: 1 fixture run, 1 implementation run, 1 review round.
```

### 10b. Restore Undo after Continue, use the filed #2718

```text
Owner: codex
Brief: below
Deliver to: godot/main/campaign_host.gd and one Godot round-save regression test
Branch: codex/issue-2718
Base: main
Effort (Codex): high
Done when: After Continue restores a saved campaign battle round, one legal move makes Undo available. A headless check fails on main and passes on the branch. All checks green.

Use the Board's open issue #2718. Reuse the ordinary Continue and Undo paths. Coordinate restore changes with #2685. Keep the fresh battle case passing and make this case part of the final Windows check.
Size: 1 implementation run, 1 review round.
```

### 11. Put the three authored pilots in the game and enable the passing set, #2419

```text
Owner: opus
Brief: below
Deliver to: godot/fx/layers, shipped pilot resources, registry and binding checks, #2419 off/all and player-default receipts
Branch: opus/issue-2419
Base: main
Effort (Codex): n/a, Opus FX lead and Board PC queue
Done when: Each enabled layer draws its authored resource in real playback. Its look, frame time and flash pass at the exact player-default revision.

Take the full #2533 assets and the landed cold, damage, vent and spark changes in R498 order. Use the launcher already fixed in #2639. Keep proof atlases out of the export. Bind the atlas or mesh in the actual material and plant an assigned-but-unbound negative case. Check ID and real use, including shield, trail, beam, engine and RCS as each ships. Run explicit off and all plus the unset player default on the same SHA. Use #207, three sessions at 1080p and 4K, <=12.5 ms medians, p99 within 1 ms, no new >33 ms spike and no late shaders. At most three big flashes per rolling second, full heat over by 0.25 s, hot core over by 0.70 s. Check normal/reduced flash, a shield break, heavy/graze on the same shield and 170/26 real-hull clips. Enable only the passed faction/effect combinations.
Size: 2 to 3 integration runs, 1 paired PC pass and 1 to 2 review rounds.
```

### 12. Verify the installed roster before queuing a faction, #1778

```text
Owner: opus
Brief: below
Deliver to: tools/recipe/asset_ledger_fates.json and a dated installed asset ledger and reconciliation under contrib/opus/reviews
Branch: work/issue-1778-inventory
Base: main
Effort (Codex): n/a, ship lead with code-only help
Done when: Every loaded primary, variant, wing, hi model, reused hulk and fallback has a resolved source, installed hash, map band, current owner and disposition.

Run tools/pc/asset_inventory.bat read-only on the shared build, then tools/recipe/asset_ledger.py against it. Reconcile the 34 planned recipes, ten replacement rows, O1_37 and three legacy craft, including the 21 #2460 fit obligations. Compare actual loaded hashes to both manifests for V16_37, H10_23 and S9O. Credit the five published Chorus rows and the H9E recipe. Flag only missing installs, mounts, source normal/ORM bytes, fit or new finish. Keep used fallbacks in scope. Hand the same dated list to #1362, #1908, #2714 and the package owner.
Size: 1 agent run, 1 review round.
```

### 13. Choose screen text roles, then apply them outside battle (B3)

```text
Owner: codex
Brief: below
Deliver to: screen mockups and text audit in contrib/codex/plans, godot/ui/theme/orders_kit.gd, nonbattle callers and screen checks
Branch: codex/issue-<N>
Base: main
Effort (Codex): high
Done when: Ryan picks a mockup with real text, each visible role has a numeric cap and every moved detail remains reachable. A deliberately overlong string identifies the failing screen and role.

Start on the campaign map, sector intro, shipyard list, summary, spec drawer and tooltip, prizes, debrief, Progression, Lineage, Career, Help and modals. Include battle as a mockup only. Show two or three plain and busy options through the Board. After the pick land shared role caps, then the nonbattle screens. Test the longest live strings, modal order, narrow windows and 1080/1440 captures. Move repeat key help to Help or first use. Send battle roles to B1/B2. Keep the #2473 terrain-word owner on singular/plural Hollow Sun, moon and comet wording.
Size: 1 audit/mockup run, 1 to 2 implementation runs, 1 to 2 review rounds.
```

### 14. Wire approved engines, bed and Wave H keepers, resume #2366

```text
Owner: codex
Brief: below
Deliver to: godot/audio clips, cue routes and playback tests, sound keeper manifests, Windows listening receipt
Branch: codex/issue-2366
Base: main
Effort (Codex): xhigh
Done when: Normal play opens the approved first-turn bed, six ship drives and six light-craft drives, heard under fire. Each accepted Wave H and Wave I route has a matching mastered file, runtime trigger and package receipt.

Start mastering the 63 approved rows from waveh_picks_ryan_1201.json now. Take shared audio code after #2686. Add approved redo/third-pass and Wave I selections on later runs. Loop, trim, level-match and check seams and harsh highs. Wire Chorus shield t1 to Sunward and t4 to Glasswright. Check metal/organic/crystal/obsidian bodies across pitch, per-shot versus salvo weight, voice pressure, ship/craft selection, orders, UI and map/battle ambience. Test actual opened files, four mastered variants on frequent routes, continued music and ordinary title exit. Retire old pack or synth files only after checking every preload, fallback and package reference. Coordinate with #2659 on the measured band-4 ladder.
Size: 2 to 3 agent runs including later picks, 1 to 2 listening/review rounds.
```

### 15. Generate and select Wave I from the merged manifest

```text
Owner: opus
Brief: below
Deliver to: Board PC relay for elevenlabs_wavei.json, review listening page and approved per-route manifest for #2366
Branch: opus/issue-<N>
Base: main
Effort (Codex): n/a, Board sound owner
Done when: All 23 staged routes are accounted for by approved takes or a named unresolved choice. #2366 can identify every file to install and the correct trigger.

#2612 staging is complete in #2637. Check for an existing batch/approval before dispatch. Under R457 use Ryan's agreed message and cap the run at the manifest's 5,744 credits. Dry run predicts 92 takes. Generate missing takes once, Neon listens, record Ryan's choices and actual spend. Cover the 16 bio/glass deaths and explosions and seven remaining routes including Null Lance, stings, grapple, delayed debris and engine fallback. Preserve recorded grapple base, heavy-hit primary, once-only charge and fallback-only stings. Hand selections to #2366, coordinate the deaths with #2419. The speculative next_hooks list has no approved generation rows.
Size: 1 production run, 1 ear-review round, 1 handoff run.
```

### 16. Complete all six faction deaths under #2419

```text
Owner: opus
Brief: below
Deliver to: godot/fx death layers, faction recipes and death table, docs/playbooks/deaths_and_hits.md and per-faction proof clips
Branch: work/issue-2419-deaths
Base: main
Effort (Codex): n/a, Opus FX lead
Done when: Player-default wounded hits and kills read as the intended faction on real ships at 170, 60 and 26, and pass the combined performance/flash check.

Use #2713's accepted details, #2623/#2641 and the shared vent from #2703. Bake disjoint art early. After the D21_23 proof and step 3, integrate CH-DEATH-C first: crimson-umber flesh, bone, yellow-green ichor, including ticks and thorns. Then finish Sunward metal and Glasswright panes on labelled kills, Eclipse, Meridian Directorate and Ashfall Hullbreakers. Give each its own reviewed run and use only its allowed layers. Bind wounds and kill cause, localize vents to the open joint, preserve R518 at every size, exercise melt and overlapping kills. Check torn face direction, wound persistence and victim debris. Route attacker art through the weapon lead. Pair sound and visuals, repeat the paired bench, and take Ryan's per-faction decision.
Size: 4 to 6 layer runs plus 1 lead per new faction as applicable, 1 to 2 review rounds per faction. Reuse pilot assets.
```

### 17. Finish weapon effects in waves 2 to 8, successor to #2436

```text
Owner: opus
Brief: below
Deliver to: godot/fx/fx_weapons.gd, shared layers and wave assets, weapon/weight/flash checks and installed clips
Branch: opus/issue-<N>
Base: main
Effort (Codex): n/a, #2436's Opus weapon lead with Codex on disjoint fixtures or assets
Done when: Every family in weapons_step5_waves.md draws its authored parts at its actual mount and contact. Each wave is playable by default after its own look and timing pass.

Take merged #2461, #2489 and the #2702/#2659 handoff. Work in order: 2 torp/rockets/star, 3 macro/gauss/lance/las, 4 nlance/doom/ion/pulsar, 5 plasma/plasma_cannon/prism, 6 auto/scatter/flak/gsentry, 7 spine/tendril/spores, 8 guns/bombs/sporeb. Permit independent atlas work in advance. Keep one runtime and shield editor per wave. Use pooled flight, one shared contact, the 1.225 s collapse and the S11 1.12 accent limit. Test one hit at graze/heavy, a Corona versus a smaller Lance, continued contact and the shared curve in picture and sound. Reuse #2419's same-SHA flash, 170/26 and frame-time gates. Each family shows the active layers and the unchanged path when off.
Size: 1 integration run per wave plus its layer runs, with 1 to 2 review rounds per wave. The roadmap's roughly 84 layer and lead runs cover all of step 5, including work already landed. Re-estimate from wave 2.
```

### 18a. Build Hammer and Hearth after the sheets land

```text
Owner: opus
Brief: below
Deliver to: tools/blender/build_sheets/ships and tools/recipe/ships for V17_37 and V18_51, trial readbacks and Sunward batch handoff
Branch: opus/issue-<N>
Base: main
Effort (Codex): n/a, Opus ship builder
Done when: Both new hulls match Ryan's sheets, pass fit and weapon checks, and have an accepted installed view and manifest receipt in the Sunward faction batch.

Approved pick: #2483, V17_37-B Hammer and V18_51-D with the G armoured radiator (R507/R510). Use #2522's final fleet entries and sheets.
Route per part: Use #2446's Sunward kit, casemates, bells, bay frames, windows and spires. Match Hammer's port/starboard batteries and Hearth's dorsal turret and flak to the Godot loadouts.
Inside: Preserve V2 rooms, wound faces, clearance and labelled joints.
Paint stack: Sunward iron, brass and ember, accepted R523 finish at the production pass.
Budget: Use the accepted sheets' geometry and class bands. Report triangles, draw calls, texture bytes and peak VRAM. Record the trial and count each final export once under #1778.
The sheet PR already owns concepts and written sheets. Start construction when those sheets land. Use current class lengths and check actual two-hex footprint where applicable.
Size: 1 to 2 build runs per hull, 1 to 2 review rounds per hull.
```

### 18b. Finish the Picket, Cordon and Vanguard family, resume #1412

```text
Owner: opus
Brief: below
Deliver to: tools/blender/build_sheets/ships, Directorate recipes, installed family comparison and #1778 publish rows
Branch: opus/issue-1412
Base: main
Effort (Codex): n/a, Directorate ship owner
Done when: Current-kit H7 and H8 pass their sheet and fit checks. H9E uses its merged recipe. All three have the approved family silhouette, accepted installed pictures and verified hashes.

Approved pick: R369 Picket dart with flattened keel and Cordon anvil. Picket H7 v3 combines the Astra hull with Opus fittings (R442). H9E is Spineguard from #2094.
Route per part: Port the preserved H7/H8 sources from opus/issue-1412 and opus/pin-1412-h7n onto the current Directorate kit. Reuse H9E from #2272 and its band-seam fix. Check the current manifest before any trial.
Inside: Keep existing V2 rooms, break faces and clear machine access.
Paint stack: Current Directorate materials plus the accepted H10_23 finish.
Budget: Apply R411 class bands and existing sheet budgets. Report fit counts, weapon matches, triangles, surfaces and map bytes per hull.
Ryan already approved H9E's lineup for paint. Show the painted result beside the two escorts. Include publish and readback once in the Directorate batch.
Size: 2 to 3 port/build runs, 1 family evidence run, 1 to 2 review rounds.
```

### 18c. Release the Eclipse battleship in the order Ryan approved, #1423

```text
Owner: opus
Brief: below
Deliver to: Godot rules and saved results, E15 concept and sheet, Eclipse recipe and its installed manifest row
Branch: opus/issue-1423
Base: main
Effort (Codex): n/a, Opus owner, Codex concept art
Done when: When the earlier replacements land, a legal Eclipse battleship has an approved all-violet concept, a verified build and a matching installed hash. Godot rules deltas and balance results are reported.

Approved pick: FLEET.md deathless|Battleship records R373, approval for the class after replacements. There is no chosen hull image yet. Start with the approved design and three-view options, obtain the image pick and record it on the build run before geometry.
Route per part: Use the Eclipse kit and #1423's Totality design, with mount counts taken from the Godot entry. Keep the class ladder and cost consistent. Build only after Ryan picks the sheet.
Inside: Preserve Eclipse V2 rooms, cut-face finish, clearance and validated break labels.
Paint stack: Eclipse composite/metal with violet light, matching the accepted R523 pilot.
Budget: Set the class-band map size and hull budget on the approved sheet. Report before/after Godot balance sims, triangles, surfaces and actual map and memory costs. Join the single Eclipse publish. Track the R373 replacement release explicitly, since the class has no installed predecessor.
Size: 1 design/rules run, 1 concept run, 1 to 2 build runs, 2 review rounds after release.
```

### 18d. Finish kit, mount, diet and map inputs on the owning faction runs, #1778

```text
Owner: opus
Brief: below
Deliver to: the six faction kits, affected build sheets and recipe inputs, #1681/#1684/#1908 evidence and a signed-off list for #1778
Branch: work/issue-1778-kits
Base: main
Effort (Codex): n/a, faction kit leads
Done when: Each pilot and surviving hull in the ledger has a verified slot list, fit result, applicable diet decision and lossless source maps. The faction lead can build its rows in one run through production.

Approved pick: Use the current fleet row and accepted geometry for every installed hull. #2714 owns the job-by-job R523 finish plan. Use its accepted breakdown within these faction handoffs.
Route per part: Give the Sunward guns lead V16_37 and the Eclipse guns lead D20_23. Check that required articulated mounts are present and move. Verify E11 feathers, mirrored thruster winding, STRUT, DRESS and CROSS before a bake. #1681 covers H4_11's missing hard points, turrets, bow, interior stray triangles and 4096 relief against H10. #1684/#2411 cover C13s/C14s/C15s/C16s/C19_51 and I15_11/I16_11. Use the merged #2427 cap fix, prove A19/GP1 cuts and the single-cover check at 170/26 before enabling a diet. Preserve the silhouette and floor. Record #1645 timing.
Inside: Order the shared work by seams, exposed interiors, then matching wreck parts. Preserve V2 rooms, segment ownership and machine clearance.
Paint stack: One editor per faction stack or parts.py. Use the six accepted material families, with #1908 lossless normal/ORM from source at 4096/2048/1024 by band. Include GV2 and GW4 at the craft band.
Budget: Compare per-part triangle and byte counts, draw calls and actual relief before/after. Trial work can overlap across factions. Every production export belongs to rank 22.
Size: Up to 6 applicable detail runs plus 1 lead per faction across kit and production, 1 to 2 review rounds per faction. Credit already landed work.
```

### 19. Install the four accepted Glasswright admirals

```text
Owner: codex
Brief: below
Deliver to: godot/portraits, existing portrait index/import settings and campaign/packaged portrait checks
Branch: codex/issue-<N>
Base: main
Effort (Codex): high
Done when: Aelith, Thorne, Mirelle and Vaelen each display the matching accepted portrait in game and in the Windows package. A pre-change captain assignment restores to the same ID.

Take the approved four final portraits from #2621. Check the pick revision before installing. Keep IDs, assignments and #2557's other 20 portraits. Check square bust framing and transparency at actual UI size, including selection, an existing save, a fresh campaign and the smallest preview. Check all 24 package paths and show the four headshots in their live UI. The concept PR keeps ownership of the art until the pick.
Size: 1 implementation run, 1 review round.
```

### 20. Carry the accepted sky through play, save/restore and previews, next #2662 run

```text
Owner: neon
Brief: below
Deliver to: godot/world sky, world and bake code, campaign map and preview callers, load and cache checks
Branch: neon/issue-2662
Base: main
Effort (Codex): n/a, existing Neon sky owner with the #1502 handoff
Done when: A normal campaign shows the correct stage 1/2/3 Hollow Sun and its one companion before and after reload. Map, battle and previews agree. The final sky passes the cold-load, contrast and memory checks.

Start after Ryan accepts #2682. Carry run sector through battle_api.world_info() and world.build, clamp legacy saves to stage 1 and give quick battle a repeatable default. Select the companion by map seed. Key baked variants correctly or bind live uniforms. Replace map shader-string edits and duplicate star fields. Keep the tactical nebula/storm readable and dead-star/finale lighting consistent. Measure cold/warm cache use against today's 500 MiB, pin held textures and verify eviction, source edits and failed BC7 encode. Test gantry, podium, fleet portrait, ledger, debrief and killmail under the shared AgX light. Show one Sun in each intended view and transparent portrait backgrounds. Reuse #2665's warm-up. Recheck #1502 banding, #2704 grade, both renderers, final ship/FX contrast and native 4K memory after the sky changes.
Size: 2 to 3 implementation runs, 1 PC proof, 1 to 2 review rounds.
```

### 21. Build the neutral station on the approved detail method, #2486

```text
Owner: opus
Brief: below
Deliver to: tools/blender/kits/hegemony_station or its neutral successor, station recipe, existing battle and campaign station consumers
Branch: opus/issue-2486
Base: main
Effort (Codex): n/a, Opus station owner
Done when: One neutral station appears on every intended station map and in campaign. At the final size its clear ring and detail read beside two factions' ships at camera 170 and 26.

Approved pick: R494, one neutral station outside the factions. #2486 releases after Ryan sees #2446 installed. Reuse the accepted station references and retain O1_37's teaching exception.
Route per part: One station kit supplies rig, ring, spire and fittings to existing placement. Keep one per blocked area at #2481 size, and preserve the approach ring.
Inside: Preserve existing station interior/cut surfaces and inspect exposed areas against the ship detail floor.
Paint stack: A neutral finish without faction colours or crests. Apply the accepted ship detail method.
Budget: Record mesh, materials, draw calls and measured station frame cost in the same view, with normal and close readback. Pass the installed station and mount positions to #2419 step 6.
Size: 2 to 3 build runs, 1 PC acceptance run, 1 to 2 review rounds.
```

### 22. Ship the verified fleet, one production pass per faction, #1778

```text
Owner: opus
Brief: below
Deliver to: faction ship_job and publish receipts, accepted ship manifest rows, idle-motion evidence and contrib/opus/reviews/r411_rollout.md
Branch: opus/issue-1778
Base: main
Effort (Codex): n/a, Opus faction leads and Board PC queue
Done when: The dated expected/installed comparison has zero missing, duplicate, stale or unproved rows. R526 holds the player build at the previous complete faction finish through a partial bake or retry. Ryan sees full-graphics 170/26/close views and the 4K, memory and frame-time receipts.

Approved pick: Use each row's FLEET.md concept and record the revised #2668 A finish approval. Sunward V16_37, Directorate H10_23, Eclipse D21_23, Hullbreaker C14s_23, Glasswright I15_11 and Chorus B20_11 are the comparison pilots.
Route per part: Use #2714 and rebake_per_faction_r511_1201.md. Start Sunward (six reference recipes plus two ready replacements), then run each ready faction once. Reference counts for existing recipes are Eclipse 7, Directorate 6, Glasswright 7, Hullbreaker 7, Chorus 1. Apply rank 12's actual inventory including replacements. Retry only failed/missing hashes. Credit #2460 and #1908 on each qualifying export.
Inside: Require the proved v2 labels for eligible line ships, preserved V2 interiors, wound faces and declared wing exemptions. Test variants independently. Prove seams on the final kits before assigning wreck pieces.
Paint stack: Respect existing faction colours, gentle values and material-specific detail. Glasswright pearl stays glassy. Chorus has grown shell without metal wear. Keep each faction's new finish review-only until every intended hull passes the ledger, then switch the player build for that entire faction. Check the old complete set remains playable after an interrupted batch. Preserve the current lifts until the last runtime consumer changes.
Budget: R411 length bands plus actual source and embedded lossless bytes, triangles, surfaces, GPU/VRAM and cold load. Verify every installed GLB and cache by hash. Include H4_11, articulated turrets, 1024 wings and idle anchors in their faction pass. Show the #2460 subset at 26. Compare #207 at base/1440p/res_2160, native 4K cold and 24 wrecks. Rework idle motion on V2 hulls and show paired off/on clips and cost, default off pending Ryan's acceptance. Recheck after final sky. Count trial exports and stage-7-only joint corrections separately.
Size: 1 lead run and 1 to 2 review rounds per faction, plus 1 queued production job per surviving recipe and paired PC proofs. Rank 18d estimates cover shared kit effort.
```

### 23. Supply loose scraps, broken ships and settled wrecks from the same parts, #1362

```text
Owner: opus
Brief: below
Deliver to: shared wreck/faction kits, world_living.gd, blocker_visuals.gd and existing board/death consumers by owner handoff
Branch: opus/issue-1362
Base: main
Effort (Codex): n/a, destruction and kit owners
Done when: A debris hex, kill hulk, map scrap and multi-hex hole use matching faction parts. A cold graveyard hulk and a burning kill wreck remain visibly distinct. Wounds stay open after settling.

Inventory the surviving parts first, using #2481's existing placement. Start game-side integration after the D21_23 proof. Get each faction's joint map from its seam and exposed-inside owners. Carry room ownership, separate torn/cut faces, faction finish and correct cook-off causes. Test mass-based push, settling in the hex and blocking. Compare camera 100/170, 26 close and the #2459 one-per-hole views. For 24 wrecks measure breakup, no-shadow interiors and wreck LOD/merge separately and together, with peak memory and worst kill frame. Keep the cheap fallback and both scenery paths. Issue #2419 owns visible death beats.
Size: 1 to 2 runs for loose pieces, then roughly 6 to 10 joint/FX runs shared with the death and kit leads, 2 to 3 review rounds.
```

### 24. Finish small-craft effects and then station effects, #2419 step 6

```text
Owner: opus
Brief: below
Deliver to: godot/fx/layers, existing craft and station hooks, real-asset look rows and FX resource checks
Branch: work/issue-2419-craft-station
Base: main
Effort (Codex): n/a, existing FX lead
Done when: Wings and the installed neutral station each show their appropriate authored launches, hits and losses at played scale. Both pass the same default, flash and frame gates as the ship families.

Start the craft pass from #2502 and the accepted step 3 layers. Check real wing launch, movement, return and fire beside its carrier, including engines and RCS outside the FX directory. Coordinate with weapon wave 8. Do the station pass after #2486's installed readback. Verify its effects on the neutral model from the player's camera. Test the real bindings, simultaneous activity, flash and reduced flash. Deliver labelled before/after at 170 and 26 with the accepted art and timing receipts.
Size: About 6 agent runs across both passes, 1 to 2 review rounds.
```

### 25. Replace the battle plate rail and prove the move hexes, B1/B2

```text
Owner: codex
Brief: below
Deliver to: godot/scenes/battle/battle.gd, battle ship plates, godot/render/line_style.gd, their checks and RULEBOOK 9.4
Branch: codex/issue-<N>
Base: main
Effort (Codex): xhigh
Done when: The selected, hovered, targeted and aimed ships get full plates. The kill camera shows attacker and victim. Others get distinct team, hull and shield pips. Clicks choose the intended ship in a crowded 12-ship fight.

Prepare the fixture early. Take the battle file after #2665, #2503 and the narrow FX, sound and rules handoffs. Use B3's picked roles and the accepted sky. Remove edge rail and leaders. Update 9.4 and ship_state_plates_check to require no overlaps among plates shown, with its existing text and contrast floors. Test stun/cripple/spent, lifted ghosts, two-hex bow/stern, moving units, drop dot and crowded wings. Check move hexes, markers and every line role at far zoom/low pitch against the darkest and brightest boards in Forward+ and Compatibility. Include before/after HUD shots with the same seed.
Size: 2 implementation runs, 1 PC look pass and 1 to 2 review rounds.
```

### 26. Prove and hand off the R515 Windows playtest build

```text
Owner: codex
Brief: below
Deliver to: tools/pc/jobs/g2_export.bat and package checks if needed, pinned Windows build and Board handoff receipt
Branch: codex/issue-<N>
Base: main
Effort (Codex): high
Done when: One Windows build from the agreed main SHA and installed asset hashes passes the two packaged bot runs and ordinary player playback, and Ryan has a double-click launcher for that build.

Prepare the package assertions early, then run once all phases and finite content land. Match every delivery to its owner, merge SHA, installed hash and evidence. Reuse the existing g2_export candidate staging and both packaged bot runs. In normal play verify six faction music stem pairs, boss pair and three map loops (all 17 new tracks), actual selected SFX drives and bed, stings and normal title return. Use #2717's verified release findings here. Exercise ordinary and all-unlocked battles, save/Continue with a two-hex ship, Undo and existing wreck appearance. Keep a dev-only board-look trial out of the player path per the Board's M4 decision. Exercise the 24 portraits, old captain restore, ghost/wing/two-hex probes, station and a cold hulk versus a burning wreck. Verify lossless hull maps, excluded proof atlases and retired synth banks. Record cold first battle, final sky/plates, final #207 frame and memory numbers, and a normal map/battle/boss transition. For PROGRAM.md's finished-battle handoff, show Ryan the whole dead-star gravity-well fight and its look-bench sheet from that installed build. Hand failures to the named owner and rerun the affected checks on the actual combined package. Preserve the player's profile.
Size: 1 package-check run, 1 final PC run, 1 review round.
```
