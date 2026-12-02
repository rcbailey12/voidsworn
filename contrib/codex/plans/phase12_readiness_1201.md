# Phase 1 and 2 build readiness, Dec 1, 2026

Refs #2592.

**Board dispatch for the next 48 hours.** Give the first damage slot to **#2503 as soon as PR #2494 lands**. In parallel, finish the three authored effects pilots (#2533), repair the off/all comparison (#2419), and finish the six real-game contrast comparisons (#2569). The ship kit and materials teams can work on their own files during the damage proof. Ryan's next ship decision is one contrast pick per faction, with the battle camera and the close view given equal weight.

**Pin.** Main read and local HEAD are `831d66200ea79f42039607130a6d24741a683843`. Board status was rechecked Dec 1 at 19:31 UTC using issue bodies, PR heads, All checks results and owner-account status comments. Live main had reached `89afc1c1` with R514 notes, the #2597 sky-quit regression check and the #2598 staged sound assets. The Phase 1 and 2 release gates below were still open. “Ready” means the named owner can start that slice. “Conditional” names the receipt or merge that could release it in this window. “Held” means the Board should keep the job out of the queue. An open issue alone is never a reason to start another worker.

| When the Board has a lane | Use these briefs |
|---|---|
| Before the hot files clear | D (full pilot bakes), F (launcher repair), G (Chorus design), H (weapon PR), I/J (inventory and fallback), K/L/M (paint and diet pilots), O (escort sheet ports). C is independent diagnosis. P starts with available kit parts. |
| When a predecessor lands or Ryan sees a pilot | A after #2494, B after #2503, E after the authored bakes and weapon-owner handoff, N after the Sunward sheets, Q after Ryan sees the per-detail pilot. F's GPU acceptance follows E. |
| If the evidence arrives inside the window | R for the switch, S for the first Chorus build and T for the first new faction detail pass. Each has its own release condition. |

## What Phase 0 actually hands over

| Area | On the pinned main | Still owns the handoff |
|---|---|---|
| Real board geometry | Turn/ghost #2470/#2473, size law #2481, squadrons #2502 and two-hex #2501 via PR #2508. The one-piece-per-hole work from closed PR #2462 landed **inside #2481**, as the Board verified. | Use these sizes for the Pyre-Barge and all final pictures. Phase 0.5 #2565/PR #2580 had failed All checks at `9b3ea4c8`. Coordinate its `battle.gd`/`ship_view.gd` delta before accepting a combined pin. #2459 retains its wreck-field picture receipt. |
| FX and battle hot files | #2357 merged at `2af92a1d` after the timing and look receipts. The sound-side weight table #2489 merged at `41682b5f`. | #2466/PR #2494 (`52f5a333`) owns `fx_hull.gd`, `fx_ship.gd` and its battle changes until merge. All checks green. Cold Forward+ evidence must actually sample I15_11. #2436/PR #2461 (`067c6d89`) owns weapon trails/layers and their battle hooks. Its PC all-layer run failed. Take updated main in that order on overlapping files. The sky-quit check #2521/PR #2597 is a #2357 follow-up. |
| Ship kits | Fit and penetration checks #2460/PR #2467 merged at `770659fe`. #2437/PR #2446 merged at `70bf55e5`, including the Sunward tube/cowl, radiator and torpedo clearance at the 1.12 accent cap. | The 21-ship launcher from #2527 is on disk. R511 puts its fit fixes into each faction's eventual batch. A merged kit does not establish that Ryan saw it installed. |
| Paint | The six V2 stacks and the common lossless check are on main. | Shared paint first #2431/PR #2432 (`c7d9ac63`), then Glasswright #2440/PR #2447 (`874ee111`), then the applicable pilots. Both heads green. #2569/PR #2582 (`6395d87c`) owns contrast options and sheets, with failing All checks. Keep its edits to the two overlapping stacks after their respective owners. |

The Board decides when Phase 0 closes. A bug-only smoke build may follow it. The next full playtest comes after Phases 0 through 4 (R495). Ship paint trials and asset-only FX work can start earlier. For heavy GPU evidence require green checks and passed review at the actual head, queue on the PC through `tools/pc/tmo.bat` with GPU clear, and give timing the GPU solo. C to J are code only. A short look-bench set can run once checks are green. Use a different model family for the review (R501) and post it on the PR as a comment naming the pin (R499). Follow RULEBOOK 3.13 for the first PR of each kind.

The live diffs narrow two handoffs. PRs #2580 and #2494 both change `godot/scenes/battle/battle.gd`. PR #2582 overlaps #2432 in the Hullbreaker stack, `tools/blender/kits/shared/paint_stack.py` and `tools/recipe/5_paint_bake.bat`, and #2447 in `tools/blender/kits/ithar/stack.py`. Bring the predecessors into the receiving branch in order. The #2503 reader and #2461's weapon layers can proceed on separate files after #2494. Route any newly required shared-file change through its current owner.

## Phase 1. Effects and the shared damage foundation

| Step and files | R498 owner | Can its gate pass today? What releases the next step? |
|---|---|---|
| **1st. Read the damage labels.** `tools/recipe/{export7,destruct_v2,check_export}.py`, `godot/fx/{fx_hull,fx_breach,fx_death,fx_ship}.gd`, `godot/fx/data/death_table.json`, battle kill handoff and FX tests. | #2503, after #2357 then #2494 on the hull/ship files. | **Conditional on #2494.** #2407 already writes labels, hidden joint faces and room boxes under a v1 envelope. #2370 already carries the fatal weapon, #2416 supplies a validated picker table. At this pin `export7.py:680` stores `destruction['v2']`, while `fx_hull.gd:812` tests the outer version. Raising that number alone would miss the payload. Reuse the exporter and fatal event. Read nested v2, carry labels through the wounded mesh rebuild, retain the v1/invalid-data cut. Mixed v1/v2 fixture and seam/overlap checks precede any fleet use. Brief A. |
| **11.6, first real proof.** D21_23 stage-7 recipe/export, sidecar and `godot/fx/test/death_seam_check.gd`, break and look fixtures, PC relay. **Then** bite plus asymmetric or organic proof. | #2503 hands the merged reader to the Board PC queue. The faction kit owner supplies the proof hull. | **Conditional for D21_23 after #2503 merges.** One installed, already-wounded Eclipse cruiser, clean control, v1 companion, both joints and three overlapping kills. The second slice and separate shadow/wreck performance comparison are **held** until the first passes. A fleet export carrying v2 needs both slice results. Isolate breakup, shadow/LOD and combined cost at cold launch, first battle, worst kill, and peak dedicated/shared memory with 24 wrecks at 4K. Brief B. |
| **0, 0b, 0c.** Layer hooks `godot/fx/fx_layers.gd`, six scripts in `godot/fx/layers/`, warm-up in `fx.gd`, ring and flash checks. | #2419. #2438 owned the Glasswright ring. #2455 owns the separate Sunward edge diagnosis. | **Passed for the off-by-default groundwork.** #2428/#2434, #2445/#2451/#2480 and #2444 landed. #2498 is a launcher follow-up. **Ready** to diagnose #2455 off vs all in the two ring moments. If the bad path is being replaced, carry the finding to the authored owner. It does not hold step 1. Keep the separate title warm-up #1542 parked. Brief C. |
| **Pilot bakes and runtime wiring before steps 1 and 3.** `tools/blender/vfx/pilot/`, `godot/fx/atlases/pilot/` staging, shipping atlas/piece resources, `godot/fx/layers/{flash,core,debris,smoke,sparks,scorch}.gd`, registry and bench fixtures. | #2533/PR #2543 owns bakes only. #2419 owns death/hit layers after #2461 on shared FX files. | **Ready for Board bake review and full bake.** #2543 at `78bbbfde` is green. R2 CPU smoke packs contain 13 flipbooks and 36 hull pieces. The pilot folder is excluded from the game pack. **Runtime integration conditional** on accepted full assets and the predecessor on shared files. Prove all visible paths with real assets loaded in game. In particular, carry the authored fragment motion along with the meshes. Briefs D and E. |
| **1. Paired PC timing, flash and clips.** `contrib/opus/pc/2419/OPUS2419_STEP1b.bat` on PR #2498, `godot/bench/scene_gate.{tscn,gd}`, layer look moments and `godot/fx/test/shield_fail_probe.gd`. | #2419 owns the harness, #2591 reviews #2498, Board owns the solo run. | **Ready** to fix the launcher. **Held for acceptance** until the actual authored switch-on candidate, full assets, final sizes and a working off/all witness are available. #2498 is green but pins `666b40eb` and its empty OFF can inherit a project setting. Old clips and the #2357 timing run cannot certify this switch. Brief F. |
| **2. Real-hull look verdict.** Real-kit before/after relay clips and `contrib/opus/experiments/layer_split_fx/NOTES.md`. | #2419 lead and Board. | **Held for step 1 clips at the same SHA.** Judge each layer close, then the combined effect at cameras 170 and 26 on real wreck kits in a crowded fight. Check faction cues, actual attachment, flash refusals and core cooling. Record verdict and rejected layers. Old `59aff39e` clips diagnose round 1 only. Brief F includes this desk review. |
| **3. Switch on the proven paths.** `godot/fx/fx_layers.gd`, project defaults if used, `godot/fx/test/{approved_effects.json,approved_effects_check.gd,fx_kind_registry_check.gd}`. | #2419 after #2436 and the paired run. | **Held.** Exact candidate must pass steps 1 and 2. Check the default from an unset environment in normal battle playback. Limit the enabled set to the paths proved against R492. If a global default would expose an unconverted faction, weapon, shield or engine path, keep that path gated until its authored inputs pass. Repeat paired proof on a changed candidate. Brief R. |
| **4. Faction hits/deaths.** `godot/fx/{fx_death,fx_death_beats,fx_weapons}.gd`, shared layers, `faction_looks.json`, death table, `docs/playbooks/deaths_and_hits.md`. | #2419 death lead after #2503 and its D21_23 proof. #2596 owns Chorus design only. One faction lead per run, edits to shared files in turn. | **Ready for #2596 design. Build held** for the foundation, proof and step 3. Chorus first, then cover Eclipse, Directorate, Hullbreakers **and** the Sunward and Glasswright complete death paths. The latter two pilot moments cover only part of their faction. One agent per permitted layer. Capture before/after at 170/26, repeat paired timing/flash after the faction set, Ryan picks per faction. Use the existing R506 pick. Brief G prepares the design, S is its build handoff. |
| **5. Weapons.** `godot/fx/{fx_weapons,fx_ship,fx_shaders,weapon_weight}.gd`, `fx/layers/`, pooled trails, `tools/blender/vfx/weapon_layers/`, shield checks. | #2436/PR #2461 after #2357 and #2489. One shared shield owner per wave. Sound remains with #2465/Wave H. | **Ready for the current PR's fixes and proof.** CLIPS3 at `3fd32f0b` failed target-paint/lead-chip checks and shared sparks with `all`. Finish on combined main, prove two real shield severities. Rollout **held** for step 3 and the first wave's exact-pin proofs. Step 5 and step 4 can then proceed side by side with distinct file ownership. Brief H. |
| **6. Small craft, then station effects.** `godot/fx/layers/`, `fx_weapons.gd`, `godot/render/ship_view.gd` (including RCS), station kit and its real look moments. | #2419/#2436 FX leads. #2486 owns the station model, ship kit owners provide real craft. | **Held.** Use the accepted family assets and final craft sizes. One combined craft pass and one neutral-station pass with the same authored-resource, flash, timing and 170/26 proof. A craft or station effect never opens a second craft-body or station build. |

**Weapon coverage for the Board.** Wave 1 covers torp, rockets, lance, gauss, macro and the light las. Finish body/trail and the las pass alongside the authored muzzle, impact and shield paths. The remaining heavy families are star, nlance, doom, ion, pulsar, plasma, plasma_cannon, spine and tendril. The remaining light families are auto, guns, scatter, prism, flak, spores, gsentry, sporeb and bombs. The lead records which of muzzle, body, trail, impact and shield each family actually uses. A light-family agent takes its layers in turn. Impact extends the common layers. Shield response uses the existing contact and hits list and 1.225 s collapse. Each wave repeats timing, combat flash and shield-heavy proof with a volley, then goes to Ryan. Shield shells and beam ribbons still sample authored flow or noise. Include engine plumes and RCS outside the FX folder in the resource check.

## Phase 2. Ships, station and wrecks

| Step and files | R498 owner | Can its gate pass today? What releases the next step? |
|---|---|---|
| **Wave 0 inventory and tools.** `tools/pc/asset_inventory.bat`, `tools/recipe/{asset_ledger,check_export,lossless_maps,pilot_sheet}.py`, `godot/assets/ships/manifest.json`. | #1778 coordinates. #2405/#2406 inventory, #2391/#2397 lossless gate and #2398/#2400 sheet tool landed. | **Ready** to reconcile a dated PC inventory with active primaries, variants, wings and fallbacks. Include cache and map hashes, real image roles/bytes, source maps and fate. Keep O1_37's explicit exception. #1908 is a PNG re-export of verified lossy normal/ORM sources at their proper bands, separated from repaint under R472. Fold any entry needing an exterior rebuild into its R511 batch. Brief I. |
| **Wave 0 colour, diet and fit.** `godot/{rules/data/tables.json,campaign/data/campaign_tables.json,render/hull_table.gd}`, shared `diet.py`, `fx_death.gd`, `tools/blender/build_sheets/clash.py`, two pilot recipes. | #2392 fallback, #2411 and #2425 diet, #2460/#2467 fit. #2302 owns optional world BC7. | **Ready** for the bone-neutral fallback and remaining *pilot* cut-time/picture proof. Diet tools #2424, cap/cover fix #2427 and STRUT/DRESS/penetration source #2467 landed. `corsair_A19.json` and `ithar_GP1.json` still have diet 0. Trial both before adopting the diet. #2302/#2452 already passed the PC pair, default off. Optional stage-5 plate flow map waits on visible benefit on a pilot. Wave 0's v2 tool and reader are the Phase 1 row above. Briefs J and K. |
| **Wave 1 materials and pilot finishes.** `tools/blender/kits/{eclipse,hegemony,ithar,hullbreakers,chorus,voidsworn}/stack.py`, `shared/paint_stack.py`, pilot receipts. | #2408, #2409 and #2410 provided stacks in #2426, #2422 and #2417. #2431 then #2440 own the remaining two fixes. | **Ready** to finish existing pilots. D21_23, H10_23 and V16_37 have taken paint directions. Check publish/readback per asset. C14s_23 needs the slit proof, I15_11 keeps today's pearl pending smoothing and a real look, B20_11 is pilot B, a stack proof only. For new V2 pilots retain faction Never lists, R420 insides, lossless maps, detail floor and the game's real light. Brief L. |
| **Wave 1 contrast before extending detail.** Six shared stack variants, #2569's `contrib/opus/pc/2569/contrast_pilots.bat`, look bench, `tools/recipe/pilot_sheet.py`. | #2569/PR #2582 after each stack owner. Board brings the options to Ryan. | **Ready for corrections. Held for picks.** Six A/B variants exist. Six cloud direction sheets and installed-game comparisons remain. Show current/A/B at true-pixel 170, 26 and a close hero view. Use matched geometry to identify paint changes. A cloud direction, earlier V2 choice or #2446 merge cannot serve as an R509 pick. Brief M. |
| **Wave 2 kit, Iron Mandate and mesh diet.** `tools/blender/kits/<faction>/parts.py` and detail modules, `tools/recipe/ships/`, per-part counts and manifest. | #2437 Sunward pilot delivered. #1778 faction leads assign distinct kit files, #2411 shared diet, #1684 Hullbreakers, #1681 H4_11. | **Held** past the Sunward exception until the faction's R509 pick. On an accepted value layout, assign guns/turrets, engines/bells, window/light geometry and hull fittings. A stack owns colour and brightness. One writer at a time on a kit file. For seams, interiors at breaks and wreck parts use one legal joint map after 11.6 and machine clearance, then seams → insides → wrecks. Run the wounded pilot on the combined kit. #1152's wider interior split waits for rebuilt hulls. |
| **Wave 2 work to carry in the faction batch.** H4_11 recipe/kit and manifest, Hullbreaker and Glasswright recipes/LODs, checks and PC relay. | #1681 Directorate, #1684 and #2411 Hullbreaker/Glasswright with their faction kit owners. | **Held for the batch.** H4_11 gets 4096 authored paint, normal relief, bow, turret and stray-inside fixes plus hard-point checks. Compare with H10_23. Budget C13s/C14s/C15s/C16s/C19_51 and I15_11/I16_11 before final export. Hullbreaker escorts well below 20 MB, no loss at 170/26, unchanged floor, before/after #1645 solo receipt. Trial the two diet pilots early. Keep the other ships for their one faction pass. |
| **New Sunward hulls.** `docs/ship_pipeline/build_sheets/{voidsworn_V17,voidsworn_V18}/`, fleet rows, sheet scripts and recipes, fixed Sunward parts. | #2483/PR #2522 owns sheets. Board assigns the Blender build once these pass. | **Conditional.** Written Hammer and Hearth sheets at `e2c36301` are green. Resolve the Board's sheet review before building, measure the blockouts, and use the picked paint at final bake. Hammer B fixed broadside casemates. Hearth D hull with G cowl and dorsal Sear/flak. R507/R510 settled the choice. Brief N. |
| **Other R328 replacements.** `tools/blender/build_sheets/ships/{hegemony_H7,hegemony_H8,hegemony_H9E}.py`, faction recipes/kits, `docs/ship_pipeline/FLEET.md`, Chorus sheets and manifest. | #1412 owns Picket/Cordon, #2094 supplied H9E, #1291 Chorus, #1423 Eclipse battleship. | **Ready** to port H7 v3 and H8 from the saved #1725 work to modern sheets. H9E's recipe landed via #2272, its family comparison gates its GPU build. For Chorus, reconcile #1291 against the installed ledger first. FLEET records C10, C11, C12 and C14 published and C13 round G accepted, with later armour pending. **Held** for a verified remaining hull/pick before another build. #1423 waits for current replacements and an approved all-violet concept. No old-hull polish. Brief O. |
| **Wave 3 torpedoes/craft.** `tools/blender/build_sheets/munitions/munitions.py`, `godot/fx/munition_bodies/`, Godot rules tables. | #1943 bodies, #1988 destroyer weapon fit. | **Shelved by Ryan.** HT-C, CT-A, ET-A are picked. Board must reopen the consumer/weapon decision before building the unfired bodies. If resumed, authored bodies and fitted destroyers must meet together. No dependency for the rest of Phase 2. |
| **Wave 4 one fleet repaint and proof.** All retained recipes, shared faction kit and paint, `godot/assets/ships/manifest.json`, `godot/render/look.gd` where applicable, `contrib/opus/reviews/r411_rollout.md` and PC receipts. Idle redo in `godot/fx/fx_idle.gd`. | #1778 per-faction lead, #1908 format-only, Board publishes. #2419 owns any shared effect change. | **Held.** After contrast, fit, proved damage labels and the faction's per-detail kit, combine every pending exterior fix in one faction rebake. Standing faction order Eclipse, Directorate, Glasswrights, Hullbreakers, Chorus, Sunward last, with the Sunward detail pilot already landed. Compare pilot and final #207 at 1080p/1440p/scaled 2160, cold native 4K launch separately, mixed battle and repeat kills, peak dedicated/shared memory, frame median/p99, shimmer and close detail. Rework idle on V2 hulls, with authored moving parts, off/on timing and Ryan's clips before enabling. |
| **Wave 5a loose wreckage from the kits.** `tools/blender/wreck_kit.py`, `tools/blender/kits/`, `godot/world/{world_living,blocker_visuals}.gd`, `godot/render/board.gd`, `godot/assets/ships/a4_props.gd`. | #1362 after #2459/PR #2462's common piece source, in main via #2481. #1359 owns placement/readability. | **Ready for source selection on landed kits** once Board splits the blocked #1362 body. Loose kit scraps can be prepared now. For in-game wreck rollout respect the damage proof and the availability of the faction's new parts. One common pool for debris hexes, kill hulks, map scraps and holes. Expand hulk choices as R328 ships arrive. Brief P. |
| **Wave 5b joint-matched death debris and settled wrecks.** Joint sidecar/export, faction `parts.py`, `godot/fx/{fx_breach,fx_death}.gd`, `godot/world/hull_debris.gd`. | Damage #2503 → faction seam agent → exposed-interior agent → #1362 wreck agent. #2419 owns the on-screen death beats. | **Held.** 11.6 proof, bite/organic extension and one agreed map precede fleet work. Carry wounds, room ownership and joint faces with each piece. Mass-scaled push and settle in hex, no hollow faces. Drive one cook-off per eligible room, faction colours and the dark/melt exceptions from the death table. Measure separate/combined shadow and wreck LOD/merge cost on 24 wrecks. |
| **Neutral station.** `tools/blender/kits/hegemony_station/`, `godot/assets/ships/a4_props.gd`, existing board/campaign station consumers. | #2486, blocked pending Ryan seeing #2446. #2462 owns hole placement. | **Conditional.** #2446 merged, but the Board merge note puts its installed Sunward result in the later faction batch. Confirm Ryan has seen the detail pilot before releasing #2486. One neutral station under the ship detail floor at the R491 size with a clear ring, across battle and campaign. O1_37 remains the teaching exception. Brief Q. |

**Wave 4 roster.** Use the active ledger and install readback to select hulls and variants. Include Eclipse variants, surviving Sunward starters, and the 1024 craft pass with triangle counts. Verify the Vigil and D20_23 articulated turret gaps against current manifests. Carry verified gaps to their build owner. Reconcile V14_23 after the S9O look. Exclude outgoing Chorus C10 to C14, H7/H8/H9E predecessors, V17/V18 predecessors and the replaced Eclipse hull from any interim repaint. New builds take the chosen stack at build time. Remove a faction's READ lift only after the last unmarked runtime consumer, including craft and fallbacks, leaves the ledger.

## Orders the Board should correct before dispatch

1. The old layer plan says bench, switch, then build more layers. Put the authored pilot bake, **runtime binding and per-visible-layer check** before the final paired run. Its older four-faction death total omits the rest of the Sunward and Glasswright paths. The existing test name alone does not prove a layer sampled an asset. See [backlog §1](../../opus/plans/backlog_path.md#1-effects-contribopusplanslayered_effects_planmd-track-1-of-programmd) and [PR #2498, launcher review](https://github.com/rcbailey12/voidsworn/pull/2498#issuecomment-7317133140).
2. Run the D21_23 **reader proof first**, as R499 directs. The early exterior text still names Sunward and describes writing the exporter from scratch. Table, export and kill context already exist. Do not hold independent cloud bakes, contrast trials or porting sheets behind the damage reader. Hold death/wreck rollout and the v2 fleet batch behind the actual proof. See [§11.6](../../opus/plans/ship_exteriors_plan.md#116-where-it-lands-proof-first-and-cost) and [issue #2503](https://github.com/rcbailey12/voidsworn/issues/2503).
3. **Six contrast pilots before extending per-detail work.** R509 supersedes the older “Ryan saw Sunward” rollout trigger. Separate a real installed comparison from a same-geometry paint comparison when a strut or kit also changed. R511 supersedes the 21-hull run and separate Wave 2/4 production rebakes. Pilot trials and a stage-7 metadata proof have distinct purposes. See [ships playbook, steps](../../../docs/playbooks/ships.md#3-steps) and [Sunward merge receipt](https://github.com/rcbailey12/voidsworn/pull/2446#issuecomment-7320718634).
4. The old B7 options round is done. CH-DEATH-C is a build input. The loose-scrap part of #1362 comes forward, while seam-matched wrecks stay behind the real damage proof. Do not wait for a second #2462 merge or resurrect #1725. Its saved H7/H8 designs are the starting point for #1412. See [R506 concept PR](https://github.com/rcbailey12/voidsworn/pull/2554), [#2462 disposition](https://github.com/rcbailey12/voidsworn/pull/2462#issuecomment-7303477437) and [#1725 disposition](https://github.com/rcbailey12/voidsworn/pull/1725#issuecomment-7293222744).

## Dispatch briefs

These are issue **bodies** for the Board. A numbered existing issue means update its current run or hand the block to its current owner. For a PC receipt, queue the named run under the existing issue at the green, reviewed SHA. On #2419 the same lead repairs the launcher (F), integrates the bakes (E), prepares the default candidate (R), then runs F's acceptance legs on that exact SHA before merging R. Retain a claimed branch for an in-progress PR. A new issue uses GitHub's assigned number in `<number>`. For conditional work, wait for the named predecessor to merge before dispatching from main. Pictures carry code name, revision, stage and provenance, at most 720 px tall. Put motion clips in the relay.

### A. #2503, read v2 on wounded hulls

```text
Owner: codex
Brief: below. Start after #2494 lands. Follow ship_exteriors_plan.md sections 11.2 and 11.6.
Deliver to: godot/fx/fx_hull.gd, fx_breach.gd, fx_death.gd and their tests, with the existing tools/recipe/destruct_v2.py fixture.
Branch: codex/issue-2503
Base: main
Effort (Codex): xhigh
Done when: stage 7's existing v2 payload survives a wound and splits on its labels, a v1 hull in the same battle takes its usual cut, and every legal joint case passes. The PR names the fixture and reports the results.

Read voidsworn_destruct.v2 inside the v1 envelope. Follow TEXCOORD_2 into Godot CUSTOM0 and through the rebuilt wound edges. Keep room, joint-face, overlay, turret and machine ownership on the correct piece. Exclude hidden joint faces from intact hit surfaces. An absent or invalid v2 takes the fallback. Trace #2370's weapon and struck section through actual playback before changing any battle hook. Exercise neither, one and both joints, death_seam_check, and three overlapping kills in normal and reduced flashing. Use a fixture. The D21_23 PC trial belongs to the next job.
```

### B. #2503 follow-up, D21_23 proof on the PC

```text
Owner: opus
Brief: below. Board PC proof after #2503 merges. Use ship_exteriors_plan.md section 11.6.
Deliver to: a pinned D21_23 stage-7 trial export, v2 sidecar, PC timing receipt and labelled real-hull strips in the relay under #2503.
Branch: work/issue-2503-proof
Base: main
Effort (Codex): n/a, Board PC queue
Done when: Ryan can see the old wound still open across a real Eclipse cruiser break, the proper faces inside and the pieces settled in the hex. Report actual export time and the clean and wounded results for blast, cut and big.

Reuse the installed pilot's paint and current #2460 geometry. Trial the v2 export without publishing a faction batch. Record pin, GLB and sidecar hash. Exercise neither/one/both legal joints, v2 seam check, a v1 hull in the same battle and three simultaneous kills in both flash modes. Record breakup-only cost before adding shadow/LOD changes. Deliver the evidence to #2419 and #1362. Queue bite plus asymmetric/organic proof only after a pass and before any fleet v2 rollout.
```

### C. #2455, identify the hard Sunward ring edge

```text
Owner: opus
Brief: below. #2419 keeps the layer code. Diagnose the default-path edge from the existing two moments.
Deliver to: contrib/opus/experiments/layer_split_fx/NOTES.md and the owner of the identified surviving source.
Branch: opus/issue-2455
Base: main
Effort (Codex): n/a, Opus FX owner
Done when: a labelled isolation pair for ls_sunward_death and ls_sunward_death_occluded at 26 and 170 identifies which pass draws the square tiles. The owner has a reproducible before image and a verified soft-edge after on the surviving path, or a witnessed defect to remove in the authored replacement.

Reproduce off and all on one real-hull pin. Toggle the suspected draw in isolation. The prior camera slide did not remove the blocks. Return any shared-layer fix to #2419 in sequence. Step 1 can proceed on its own gate.
```

### D. #2533, take the three R2 bakes to full size

```text
Owner: codex
Brief: below. Continue PR #2543. Board runs the GPU bake after visual review of R2.
Deliver to: tools/blender/vfx/pilot/, the validated packed pilots and contact sheets with provenance on #2533.
Branch: codex/issue-2533
Base: main
Effort (Codex): xhigh
Done when: one full Board bake produces separate packed layers for Sunward death, Glasswright death and Sunward heavy metal hit, plus the authored plate and pane pieces. Report pin, input and pack hashes, runtime and peak VRAM. Ryan sees three labelled layer sheets.

Use bake_pilots.bat on the cleared RTX queue. Keep Sunward gas low, the Glasswright shell gas-free, and the heavy-hit gas simulated. Show curving, drag-slowed embers in motion at 170 and close. Random straight-line sparks fail R473. Preserve fragment trajectory, scale and drag used in the preview for the runtime owner. Validate in scratch before accepting. Keep CPU smoke outputs identified as trials. Hand the full-size assets to #2419.
```

### E. #2419, wire authored pilots and verify the shipped resources

```text
Owner: opus
Brief: below. Continue the #2419 owner lane after the #2543 full bakes are accepted and #2461 releases shared FX hooks.
Deliver to: godot/fx/layers/, shipping textures and meshes under godot/fx/, fx_layers.gd, godot/fx/test/fx_kind_registry_check.gd and relevant pilot fixtures.
Branch: opus/issue-2419
Base: main
Effort (Codex): n/a, Opus layer lead
Done when: each visible pilot layer in real Godot playback resolves its correct authored flipbook or mesh in an exported build. A missing, excluded or procedural-only layer fails the check. Ryan sees one close strip per layer and combined 170/26 comparisons. Default remains off until the paired gate.

Promote approved resources from the excluded pilot pack. Exercise flash, core, debris, smoke where allowed, sparks and scorch with real hit severity. Test each layer in isolation and all together, including its real fracture motion and outer-hull tint. Inventory collateral paths enabled by all, including shield/beam textures and RCS. Expose only proved authored paths to the later default. Coordinate #2436 shield-break sparks with their owner. Report the exact switch-on candidate for the paired job.
```

### F. #2419, fix STEP1b, then run steps 1 and 2

```text
Owner: opus
Brief: below. Repair PR #2498 now. The final GPU run waits for the authored switch-on candidate.
Deliver to: contrib/opus/pc/2419/OPUS2419_STEP1b.bat, its checks, relay timing/flash/clip receipts, and contrib/opus/experiments/layer_split_fx/NOTES.md.
Branch: opus/issue-2419
Base: main
Effort (Codex): n/a, Opus owns launcher, Board runs solo
Done when: stale pins, reused runs and false off/all labels fail. On one candidate SHA the Board has a passing paired timing and flash receipt and a real-hull 170/26 verdict for each of the three pilot moments.

Integrate #2591's requested changes on this branch. Pin the candidate with #2481 and #2508. Pass explicit VS_LAYER_SPLIT=off and all. Check observed layer sets in timing, flash and clip receipts, expected core activity, and tool/build pins. Collect the exact run in a fresh attempt directory and fail on missing clips. Run the #207 20-ship 8/6/4/2 scene in measuring mode, off first, three sessions per setting at 1080p and res_2160. Require 1080p frame median and 4K GPU median <=12.5 ms, 1080p p99 within +1 ms of off, no new spike >33 ms, zero late shaders and no hang. Run scene_gate.tscn -- --flash off/all and PROBE_FLASH for shields. Read every expected shield-collapse row in shield1078.json and fail on missing or over-budget rows. Require <=3 large flashes in any rolling second across layers, hero slot protected, flame/core gone by 0.70 s, full heat over by 0.25 s, refusals reported. Run faction_death_style_check. Judge the crowded real-hull clips separately. Record the exact SHA that can advance to step 3.
```

### G. #2596, Chorus design handoff for step 4

```text
Owner: codex
Brief: below. Use the existing design job. The death build waits for #2503, its D21_23 proof and the FX switch gate.
Deliver to: contrib/codex/plans/chorus_death_r506_design_1201.md
Branch: codex/issue-2596
Base: main
Effort (Codex): xhigh, Astra
Done when: the pinned design maps the Chorus branches, one organic hit/death recipe, its layer inputs, palette and debris tint, to a fixed-block build brief and named checks. Ryan's CH-DEATH-C pick is the input.

Specify torn crimson-umber tissue, yellow-green ichor jets and exposed bone. Map authored liquid flipbooks and Blender tissue/bone to the active layers. Keep the organ colour on the debris rather than tinting every fragment lime. Show how the one recipe removes the glowing ball and reconciles deaths_and_hits.md's two obsolete rows and faction_looks.json's missing death palette. Distinguish this from B20_11 exterior paint. No new options round.
```

### H. #2436, finish the current weapon wave

```text
Owner: opus
Brief: below. Resume PR #2461 after #2357/#2489 on the current hot-file base, coordinating #2494 on battle.gd.
Deliver to: godot/fx/layers/, fx_weapons.gd and shared shield hooks, weapon/flash checks, tools/blender/vfx/weapon_layers/ and the PC receipts on #2436.
Branch: opus/issue-2436
Base: main
Effort (Codex): n/a, Opus layer lead
Done when: the all split passes hit_fragments_check and shared_spark_check on real paths, and one weapon on a shield visibly distinguishes two actual hit severities. The before/after wave, close layer clips and shield-heavy timing are pinned and reviewed.

Retire weight_standin.gd and WEIGHT_BY_ID into the live weapon_weight.gd. Prove Corona arc versus a small lance from graze to kill and preserve the tube size cap. Extend #2357's pooled trails. Complete actual body/trail and las coverage. Attribute each failure on CLIPS3 to its owner, including the #2419 spark path, without masking off/all differences. Reuse the shared shield contact, counter and collapse. Repeat the joint salvo flash and frame tests at 170/26. The 46 old clips are already in the relay. Keep the switch gated.
```

### I. #1908, active inventory and format-only batch list

```text
Owner: opus
Brief: below. Coordinate the #1778 inventory with #1908's R472 format-only scope. PC read-only inventory can start now.
Deliver to: dated PC inventory and active-asset ledger in the relay, and the per-ship action/size/readback table in contrib/opus/reviews/r411_rollout.md.
Branch: opus/issue-1908
Base: main
Effort (Codex): n/a, Board's PC inventory and export lane
Done when: every loaded primary, variant, craft and fallback has its source pin, installed GLB/cache hash, image role, format, band and fate. Each retained format-only case has a lossless source, passing check_export and a published readback or an explicit pending faction batch.

Use tools/pc/asset_inventory.bat and tools/recipe/asset_ledger.py. Reconcile the earlier 19 JPG cases, including craft bands, against the actual build. Check stage-5 sources and embedded bytes. O1_37 has its own exception. Keep unchanged paint on a pure map re-export. Route any case that needs fresh paint, fit, kit or v2 build into one R511 faction batch.
```

### J. #2392, remove the plum Chorus fallback

```text
Owner: deepseek
Brief: below. Existing #2392 code-only run. Coordinate the hull-table line with the size-law owner.
Deliver to: godot/rules/data/tables.json, godot/campaign/data/campaign_tables.json, godot/render/hull_table.gd and their pinned Godot data checks.
Branch: work/issue-2392
Base: main
Effort (Codex): n/a, assigned workhorse
Done when: the three live Chorus colour sources agree on the bone/chitin neutral from factions.md, the report traces which fallback is visible in game, and the affected Godot checks and standing suite pass.

Trace #57364c through the two tables, FINISH and gallery evidence. Keep the rule and campaign data seals in step. The root browser files are frozen under R405. This is a fallback colour repair. The R506 torn tissue and ichor belong to #2596 and #2419.
```

### K. #2425, close the two diet pilot receipts

```text
Owner: opus
Brief: below. Use the landed #2411 report/tool and #2425 cap/cover fix. Trial only C14s_23 and I15_11.
Deliver to: relay cut timings and pictures for tools/recipe/ships/corsair_A19.json and ithar_GP1.json, plus the existing triangle report.
Branch: opus/issue-2425
Base: main
Effort (Codex): n/a, Board PC queue
Done when: the 320-open-plate fixture adds zero cut caps, a single solid covers each removed face, neither real pilot cuts slower, and matched 170/26 captures and unchanged detail floors show the diet can accompany the faction batch.

Coordinate the two trial recipes with #2431/#2440 and #2569 so the paint controls use the same geometry. Record triangle and GLB changes per part kind. Keep wider kit edits with #1684/#2411 and production exports with the one R511 batch.
```

### L. Existing Wave 1 owners, finish the paint proofs

**#2431, Hullbreakers.**

```text
Owner: opus
Brief: below. PR #2432 owns the common paint-stack fix first.
Deliver to: tools/blender/kits/shared/paint_stack.py, tools/blender/kits/hullbreakers/stack.py, stage-5 surface check and C14s_23 evidence.
Branch: opus/issue-2431
Base: main
Effort (Codex): n/a, Opus paint lead
Done when: the reviewed pin passes the full C14s_23 stage-5 stack assignment and six-view surface check with zero exposed unassigned surfaces. Show the dim salvaged slit at 26 and its hull at 170.

Reconcile the exit-0 Board attempt out_20261130_224602_26335 with its pin and stage receipts first. Only rerun a missing proof. Hand the proven base to #2440 and #2569.
```

**#2440, Glasswrights.**

```text
Owner: opus
Brief: below. Continue PR #2447 in the #2432 then #2447 paint order.
Deliver to: tools/blender/kits/ithar/stack.py, docs/playbooks/ships.md and the matched I15_11 pilot pictures on #2440.
Branch: opus/issue-2440
Base: main
Effort (Codex): n/a, Opus paint lead
Done when: the Board pairs the passing PC export with actual 170/26 before/after views, keeping a smooth pearl shell and seam glass. Ryan sees the pair and records the finish direction.

The c2480aa8 relay attempt passed its ship stages, then failed the BEFORE look preflight. Resume the missing capture against the correct build and shader/material paths. Keep the recorded passed stages with their exact pin. Check the two inside-glass emission references. Hand the accepted finish to #2569.
```

**#1778, remaining pilot receipts and Chorus B.**

```text
Owner: opus
Brief: below. Use the landed #2408/#2409/#2410 stacks and respect #2432/#2447 on shared paint files.
Deliver to: six pilot entries under #1778 with paint/installed/pick stage, asset hashes, pilot_sheet comparisons and publish receipts.
Branch: work/issue-1778-pilots
Base: main
Effort (Codex): n/a, Board PC queue
Done when: each pilot's actual stage is recorded. B20_11 has its stack-B 170/26 and skin close-up evidence. Each accepted publish has readback at the named pin. Missing picks go onto the Pick Sheet.

Pair already-taken D21_23, H10_23 and V16_37 directions with their receipts. Coordinate I15_11 and C14s_23 through their owners. Keep the Chorus proof separate from a C10-C14 rebuild. Use one pilot per faction and hand its baseline to #2569. Defer installed exterior fixes to the comprehensive batch.
```

### M. #2569, six contrast decisions

```text
Owner: codex
Brief: below. Continue PR #2582. Take #2432 then #2447 on overlapping materials.
Deliver to: the six tools/blender/kits/ faction paint variants, docs/shots/issue-2569-codex/ and contrib/opus/pc/2569/contrast_pilots.bat.
Branch: codex/issue-2569
Base: main
Effort (Codex): xhigh
Done when: All checks is green and six labelled direction sheets plus six real-game today/A/B comparisons show true-pixel 170, 26 and a close hero view. The Board can record Ryan's one pick per faction with both scales weighted equally.

Use D21_23, H10_23, I15_11, C14s_23, B20_11 and V16_37. A separates bow, midship and stern by value. B adds one approved faction colour cue. Where installed geometry differs, add a same-geometry, unchanged-paint control or label the difference explicitly. Use the actual game's lighting and shipped map band. Where #2581 affects look-bench reliability, verify that each requested capture finished at the right pin. Cloud sheets go to direction review. Board queues the real GPU comparisons. Record the pick before assigning new per-detail work for that faction.
```

### N. #2483 handoff, build Hammer and Hearth from the accepted sheets

```text
Owner: opus
Brief: below. Board-assigned Blender follow-up after PR #2522 sheets pass review and land. Use ships.md section 7 and the current #2446 kit.
Deliver to: measured voidsworn_V17 and voidsworn_V18 build sheets/manifests, sheet scripts under tools/blender/build_sheets/ships/, tools/recipe/ships/ recipes and PC build evidence.
Branch: work/issue-2483-build
Base: main
Effort (Codex): n/a, Opus Blender builder
Done when: each blockout matches its picked outline and actual slots, measured views and fit checks pass, then stages 1-7, check_export, nine-cell blob sweep and 170/26 installed-game trial pass. Publish after Ryan's yes and verify GLB readback.
Approved pick: docs/shots/issue-2483-codex/V17_37_V18_51_sunward_pick_sheet.jpg (Ryan, Dec 1 2026 02:06 UTC (Board thread)). Hammer, option V17_37-B. Written sheet only. Build and install still pending.
Approved pick: docs/shots/issue-2483-codex/V18_51_hearth_round3_pick_sheet.jpg (R507, R510). Option V18_51-G, the D Gate-leaning hull with an armoured radiator cowl. Written sheet only. Build and install still pending.
Build sheet: docs/ship_pipeline/build_sheets/voidsworn_V17/ and voidsworn_V18/ from accepted #2522.
Route per part: sheet-built Hammer casemates and Hearth bays/cowl, shared Sunward fittings, hard points from Godot tables.
Inside: decks, frames, spaces, machinery, faction break lines and breach anchors from each sheet. Show each opened line.
Paint stack: tools/blender/kits/voidsworn/stack.py, with the R509 pick at production paint.
Budget: use the accepted sheet budgets. Report triangles, surfaces, draw calls, measured 5080 scene-gate time and any sheet change per hull.

Check Hammer's port/starboard hbattery casemates, bow lance and flak, and Hearth's separate dorsal Sear and flak mounts. Use the current size law and Vigil-level surface detail. Trial new hulls separately from the R511 production paint pass.
```

### O. #1412, port Picket and Cordon onto the current kit

```text
Owner: opus
Brief: below. Replace #1412's stale H7P retry with the R499 port. Keep the old design branch and pin available as references.
Deliver to: hegemony_H7 and hegemony_H8 under tools/blender/build_sheets/ships/, docs/ship_pipeline/build_sheets/ and tools/recipe/ships/. Record the trial manifests and compare with H10.
Branch: work/issue-1412-phase2
Base: main
Effort (Codex): n/a, Opus Blender builder
Done when: both ported sheets pass current size, STRUT, DRESS, penetration and machine-clearance checks. True-view and 170/26 sheets show the approved family. Each final publish needs Ryan's yes, completed recipe stages, check_export, blob sweep, budget and readback.
Approved pick: contrib/muse/design/class_family_hegemony_2026_11/picket_sheet.webp (R369). Ryan, Nov 22 16:58 UTC: run 3 dart (PR 1707) picked, 'Agree with picket changes': keep the dart outline, flatten the speedboat keel into a space hull in the build.
Approved pick: contrib/muse/design/class_family_hegemony_2026_11/cordon_sheet.webp (R369). Ryan, Nov 22 16:58 UTC: run 3 anvil (PR 1707) taken; he named only Vanguard and Picket as needing work.
Build sheet: saved H7 v3 and H8 from opus/issue-1412, reference pin opus/pin-1412-h7n. The Astra base also lives in contrib/codex/picket_astra_1122/.
Route per part: port the lofted H7 hull with hull-tone Opus fittings and H8's anvil, step and centreline turret into the modern Directorate kit.
Inside: use the sheets' decks, frames, machine clearance, interior V2 and legal break lines.
Paint stack: tools/blender/kits/hegemony/stack.py, using the Directorate contrast pick for production.
Budget: report measured triangles, draws, surfaces and #207 GPU time at the ship's band. Name all sheet changes.

Port the reference layouts onto fresh main. Leave the closed #1725 history intact. H9E's later family/paint comparison uses #2094/#2272 and these new family references.
```

### P. #1362, build the loose scrap set from available kits

```text
Owner: opus
Brief: below. Board narrows the blocked #1362 issue to the loose-piece slice. Use existing landed R328 kits and #2462's shared pool on main.
Deliver to: tools/blender/wreck_kit.py and relevant faction kit parts, godot/world/world_living.gd, blocker_visuals.gd and godot/render/board.gd consumers as needed.
Branch: opus/issue-1362
Base: main
Effort (Codex): n/a, Opus wreck owner
Done when: one set of authored plates, ribs and machine scraps supplies debris hexes, map scraps, kill-hulk rocks and hole scatter in the factions' finishes. Counts and matched 100/170 before/after pictures show placement and blockers still work.

Prepare source pieces from the kits already on main. Mark any unavailable faction parts by owner and wait for the #2503 real-hull gate before releasing runtime wreck changes. Reuse LIVING.wreck_pieces(), #1359's placement and the teaching fallback. Do not put joint-matched battle-death pieces into this run. Those take the common seam map and follow the exposed-interior pass.
```

### Q. #2486, one neutral station once Ryan sees the detail pilot

```text
Owner: opus
Brief: below. Board releases #2486 after confirming Ryan saw #2446's per-detail example. Use R494, the size law and ships.md sections 0 and 9.
Deliver to: tools/blender/kits/hegemony_station/, godot/assets/ships/a4_props.gd and the existing station references for battle and campaign.
Branch: opus/issue-2486
Base: main
Effort (Codex): n/a, Opus station builder
Done when: every applicable station map and campaign view resolves the same neutral station. Labelled 170/26 pictures beside two factions' ships show the ring, correct scale and ship-level detail. Check the one-station-per-blocked-area path and the O1_37 teaching exception.
Approved direction: R494, one neutral station without a faction crest or faction dressing.
Route per part: build the ring, supports, bays and detailed housings from the shared station kit under one lead.
Inside: closed structure on intact views, readable structure at openings according to the station sheet.
Paint stack: the shared station kit finish in neutral materials, checked beside the accepted hulls.
Budget: report triangles, surfaces and draw calls and check the combined station-and-ships frame cost.
```

### R. #2419, switch on the authored pilot paths

```text
Owner: opus
Brief: below. Release only when the step 1 timing/flash receipts and step 2 real-hull verdict pass on the actual switch-on candidate.
Deliver to: godot/fx/fx_layers.gd, approved effect defaults and godot/fx/test/approved_effects.json, with the three paired pilot strips.
Branch: opus/issue-2419
Base: main
Effort (Codex): n/a, #2419 effects lead
Done when: a normal battle launched with no environment override plays the proven authored effects. All checks pass, including approved_effects_check. The 170/26 default look matches the accepted paired run, with no unproved layer newly player-visible.

Prepare the default change behind the candidate branch before final timing. Use explicit off/all for the pair at that SHA. Map each newly enabled layer to its loaded resource and probe the exported build. If the diff or its runtime inputs change, re-run on the new candidate. Record the PC receipts on the switch PR.
```

### S. First step 4 build, Chorus hits and deaths

```text
Owner: opus
Brief: below. One build under the #2419 lead. Fold #2596's detailed recipe inventory into this issue body. Start after the D21_23 proof and step 3 pass.
Deliver to: godot/fx/faction_looks.json, shared death/hit/debris layers, fx_weapons.gd debris tint, the authored Chorus assets, docs/playbooks/deaths_and_hits.md and FX checks.
Branch: opus/issue-<number>
Base: main
Effort (Codex): n/a, Opus death lead and permitted layer agents
Done when: Chorus hits and deaths in a real battle show CH-DEATH-C, with torn crimson-umber tissue, yellow-green ichor jets and exposed bone. Normal, reduced-flash and real-severity paths pass their checks. Ryan sees the close layers and crowded before/after pair at 170 and 26.

Implement one organic recipe and death palette alongside wound. Replace the scattered Chorus branches and lime-tinted tissue on the shared path. Use Blender tissue and bone fragments and baked ichor motion. Respect the cause row, organic exclusions and flash budget. Update the palette and rupture passages in docs/playbooks/deaths_and_hits.md (lines 215 and 289 at the pinned main). Coordinate any _throw_debris change through #2436. Use one Chorus build issue even if #2596 also supplies a copy-ready block.
```

### T. First new faction detail run after the contrast pick

```text
Owner: opus
Brief: below. #1778 kit lane, Eclipse D21_23 first in the standing order after the R509 contrast pilots and Ryan's Eclipse pick. Use ship_exteriors_plan.md section 13.
Deliver to: tools/blender/kits/eclipse/ shared detail geometry and per-detail close renders, plus a combined D21_23 camera 170/26 trial in the relay.
Branch: work/issue-1778-eclipse
Base: main
Effort (Codex): n/a, Opus kit lead
Done when: each applicable detail family has a labelled close view, the combined installed-game trial preserves the picked value blocks at 170 and surface detail at 26, and the Board has a list of everything still owed for Eclipse's single production rebake.

Assign the guns, engines, light housings and fittings that the Eclipse kit actually has. Serialize edits to parts.py and keep the picked stack's glow values with the material owner. The build sheet owns the main hull form. Hand seams, revealed insides and wreck pieces to their ordered joint-map passes after 11.6. Hold production until fit, damage proof, contrast and all kit changes are ready together.
```

**Evidence to recheck at dispatch.** The [backlog ownership and order](../../opus/plans/backlog_path.md), [effects steps](../../opus/plans/layered_effects_plan.md), [ship waves and damage proof](../../opus/plans/ship_exteriors_plan.md), [effects playbook](../../../docs/playbooks/effects.md), [ship playbook](../../../docs/playbooks/ships.md) and FINDINGS rows R492, R498, R499, R506, R509 and R511 govern these briefs. For the live proof gaps, read the [cold hitch check](https://github.com/rcbailey12/voidsworn/pull/2494#issuecomment-7321583656), [CLIPS3 failure](https://github.com/rcbailey12/voidsworn/pull/2461#issuecomment-7321617683), [pilot bake review](https://github.com/rcbailey12/voidsworn/pull/2543#issuecomment-7317135101), [I15_11 PC receipt](https://github.com/rcbailey12/voidsworn/pull/2447#issuecomment-7305115134) and [contrast control review](https://github.com/rcbailey12/voidsworn/pull/2582#issuecomment-7317736267).

**Not checked here.** Installed-game playback, new GPU timings and Ryan's visual picks belong to the named jobs. A conditional job opens when its receipt names the same candidate commit, assets and settings that the Board is accepting.
