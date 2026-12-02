# Ship finish rollout after the six pilots

**Hold the fleet.** Ryan picked the finish direction on December 2. First he accepts the six revised pilot pictures. Then each faction keeps today's finish in the player build until every ship in that faction is ready to cross together (R526). Pilot pictures are for review only. Refs #2714. [Ryan's finish direction, R523](https://github.com/rcbailey12/voidsworn/blob/eecb6ac10a3d5c55ac7168cd4e925388dec85a12/contrib/opus/FINDINGS.md#L513) · [Whole-faction release, R526](https://github.com/rcbailey12/voidsworn/blob/5c6563faab82c6535fc41ce101dd6796e4d79c52/contrib/opus/FINDINGS.md#L516)

Keep each faction's colours. A seam lip should catch the light as a ship turns, two plates should reflect it differently, and a recess should have depth. A gentle change in brightness from bow to stern can support those details. A hull-wide stripe, hue change or bright outline fails.

## What the Board already owns

**OBSERVED, December 2.** The runner supplied main `eecb6ac10`. The live REST comparison to main `5c6563fa` shows five later commits, including R526 and R527. The ship manifest, six stacks and recipe list match the supplied pin. The states below include the 14:25 UTC pilot-owner handoff. [Main comparison](https://github.com/rcbailey12/voidsworn/compare/eecb6ac10a3d5c55ac7168cd4e925388dec85a12...5c6563faab82c6535fc41ce101dd6796e4d79c52) · [Assignment](https://github.com/rcbailey12/voidsworn/issues/2714)

| State | Work to carry forward |
|---|---|
| Open, one pilot owner | [PR #2582](https://github.com/rcbailey12/voidsworn/pull/2582) at `81bcbfbd` is already in Neon's open [PR #2668](https://github.com/rcbailey12/voidsworn/pull/2668) at `32ec1dae`. [#2651 run 6](https://github.com/rcbailey12/voidsworn/issues/2651) assigns Codex the two remaining guards on `codex/issue-2651`, based on `neon/issue-2651`. That delivery supersedes #2668. Neon reviews under R527. Land the combined work once. |
| Earlier pictures judged | RTX 5080 run 4 at `9070e778` compared Today, Control, A and B. Ryan chose A and rejected B. On the later head `be0dd590`, B is removed. Its 12 Control/A CPU bakes passed the detail floor. Those are direction proofs. [Run 4 receipt](https://github.com/rcbailey12/voidsworn/pull/2668#issuecomment-7337805630) · [Revised finish receipt](https://github.com/rcbailey12/voidsworn/pull/2668#issuecomment-7342760552) |
| Revised pictures pending | At `32ec1dae` the broad coloured gains are gone, Directorate's metal and final seam masks are corrected, and an unset flag keeps today's finish even on the pilots. The reviewer still reproduced explicit A with an inherited flag outside preview, and with a missing or incomplete recipe. The ordinary install could take a previously A-baked artifact. #2651 owns preview-only selection, exact readable cell/sheet validation and export/install refusal. Use its cleared successor head for pictures. [Run 5 receipt](https://github.com/rcbailey12/voidsworn/pull/2668#issuecomment-7347528568) · [Current blocking review](https://github.com/rcbailey12/voidsworn/pull/2668#issuecomment-7348388607) |
| Merged sources | #2417, #2422 and #2426 supplied all six V2 stacks. #2432 fixed Hullbreaker slits, #2447 smoothed pearl, #2446 landed the Sunward detail kit, and #2467 landed fit checks. #2397 supplied lossless checking, #2400 the comparison sheets, #2406 the asset ledger, #2424 and #2427 the diet tools and cut caps. Reuse these. [Ships playbook](../../../docs/playbooks/ships.md) · [Exterior waves](../../opus/plans/ship_exteriors_plan.md) |
| Merged plan, open production | The R511 recipe list from #2602 landed in [PR #2634](https://github.com/rcbailey12/voidsworn/pull/2634). [#1778](https://github.com/rcbailey12/voidsworn/issues/1778) tracks the fleet. Use its existing Wave 4 batches for the finish. The old #2460 launcher predates the final kits. Credit its 21 rows and #1908's lossless re-exports inside the same builds. [Recipe-by-code list and PC receipts](rebake_per_faction_r511_1201.md) |
| Other owners | [PR #2522](https://github.com/rcbailey12/voidsworn/pull/2522) holds the Bastion and Hearth sheets. [PR #2689](https://github.com/rcbailey12/voidsworn/pull/2689) owns Chorus fallback colour. #2494 and its successor candidate #2665 are open on the cold-load work ahead of #2503. #2407 already merged the damage exporter. #2503 owns the reader and wounded-hull proof. Keep the grade and sky fixed during finish judging (grade check #2704 merged, sky preview #2682 open). [Ownership and hot files](../../opus/plans/backlog_path.md#0a-who-owns-what-r498-ryan-nov-30-2026-2156-utc) |

## Wave 1 decision sheet

**INFERRED, handoff on #2651.** After green checks and passed cross-family review on the corrected SHA, the Board queues the existing `contrib/opus/pc/2569/contrast_pilots.bat`. It makes two review builds per pilot in an isolated preview root. Select A explicitly with `R209_PAINT_VARIANT=contrast_a` and compare it with `R209_PAINT_VARIANT=control` on identical rebuilt geometry. Leaving the flag unset must produce today's finish on every recipe. Read the actual recipe, sheet and cell, variant, source SHA, exported review GLB and imported cache identity for each render. Before reserving the GPU, verify the guards reject non-pilots, missing/mismatched metadata and an A-baked artifact on the ordinary install path, even after clearing the flag.

Give Ryan one labelled comparison per hull, at most 720 px tall. The three columns are **Today** (what the shared build draws), **Control** (old finish on the new mesh), and **A** (revised finish on that mesh). Lock pose, light, sky, exposure, grade, map band, LOD and graphics settings across columns. Keep camera 170 at native pixel size and show camera 26. Add a matched tight hero crop for the material named below. The PC sheet tool supplies the first two views. Keep the extra close view at the same revision and give it equal weight. Put hull code, camera, stage and SHA outside the image area. Keep the original stills and their provenance sidecars. Include the accepted C19_51 in the same light as a brightness reference. [Pilot sheet contract](../../../tools/recipe/pilot_sheet.py) · [Ship finish rules](../../../docs/playbooks/ships.md)

| Wave 1 order (R472) | Real-game pilot and shared stack under `tools/blender/kits/` | What Ryan should be able to see at 26 and close |
|---|---|---|
| 1. Eclipse | D21_23, E12, `eclipse/stack.py` | Hairline joints and satin violet composite against dark metallic bus channels. Both sides of the monolith read. Keep PR #2316 brightness and violet-only emission. |
| 2. Meridian Directorate | H10_23, H10, `hegemony/stack.py` | Clean slate-navy modules, contact shadows below the lips, a fine titanium catch on the real edges. Keep satin metal 0.10 to 0.16 and bare titanium 0.85 to 0.92. No groove across a structural band. |
| 3. Glasswrights | I15_11, GP1, `ithar/stack.py` | A reflection moves across smooth warm pearl. Fine frost scatters it locally. Ribbons overlap cleanly and a leaf shows one deep jewel colour only at seams or openings. Keep embedded glass light, with zero wear, grime or chipped metal. |
| 4. Ashfall Hullbreakers | C14s_23, A19, `hullbreakers/stack.py` | Oily iron, dry rust and a chipped riveted edge read as three surfaces. Uneven salvage plates, dark red, dim mismatched slits and smoky engines keep their identity. |
| 5. Chorus | B20_11, C13, `chorus/stack.py` | The dry bone lip and directional keratin ridges catch a broad highlight. Deep folds in olive-umber hide stay wet. Shell and flesh have zero metal and zero applied wear. No windows, painted bands or steel scratches. Temporary proof hull for #1291. |
| 6. Sunward Crusade | V16_37, S10, `voidsworn/stack.py` | Forged plate edges, recessed carbon soot and worked brass read against body iron. Keep ember, body metal near 0.55, worked metal near 0.90 and frost markings under the 6% cap. No rust or blue light. |

At 170, look for a readable bow and broad surfaces as the hull turns. Reject shimmer, repeated bright seams or a painted belt. At 26 and close, reject flat panel lines, chalky glass, metallic shell or a general change of colour. A measured pixel difference can locate a change. Ryan's picture verdict decides whether it is an improvement. Record his words, six hull codes, sheet links and SHA on the pick sheet. **All six revised pictures need his explicit acceptance before any non-pilot finish edit, bake or publish.** If one fails, the pilot owner corrects its shared source and re-shows the affected pictures. A changed common input needs fresh evidence for every pilot it affects.

## Fleet coverage and order

**OBSERVED.** The pinned repo manifest and the shared PC manifest contain the same 48 codes. All 48 GLBs and their ship scene caches were present. Two GLB hashes differ from git. For V16_37, git and the PC manifest say `dd2b04cc`, disk says `c1024fb5`, and the ship cache is `0aecacc5`. For H10_23, git says `7b04efd4`, the PC manifest and disk say `00920e29`, and the ship cache is `d66d8092`. Baseline these hulls through the game loader. Warden on disk is the S9O build `0ceef908`. [Manifest](../../../godot/assets/ships/manifest.json) · [Fleet and accepted shapes](../../../docs/ship_pipeline/FLEET.md)

The stock PC inventory wrapper failed while serializing its listing. A separate read-only inventory of `assets/ships` and `gen` supplied 650 files to the repo's ledger reader. It resolved 60 rows: 30 primary hulls, 9 craft, 3 named variants, 4 fallbacks, 6 high-detail models and 8 props, counting shared uses once. Nineteen manifest codes still have lossy normal or ORM bytes, including the O1_37 exception. All six high-detail scene caches are present. Their maps and the resource actually drawn at runtime still need the installed readback. [Ledger reader](../../../tools/recipe/asset_ledger.py) · [ShipView resource selection](../../../godot/render/ship_view.gd)

**INFERRED, Wave 4 production order.** Start with Sunward per R511. Then take each ready faction in the order below. Within an isolated batch prove the lead ship first, then its most-seen hulls, variants and wings. A delayed replacement holds the entire faction's release under R526. Another ready family can proceed. The ten outgoing hulls receive the accepted finish on their replacements' first build.

| Production lead | Surviving game codes to build once | Replacement owner or exception |
|---|---|---|
| Sunward (6) | V16_37, V15_37, V14_23, V1b_r_23, voidsworn_SF3, voidsworn_SB4 | #2483 owns V17_37 Hammer and V18_51 Hearth D/G. Use their finished kit and first-build receipts. Confirm Ryan has seen S9O before repainting Warden. |
| Eclipse (7) | D21_23, D9_23, D20_23, D22_23, d_harvester_t, d_scythe_s, d_jackal_h | Seven separate exports, including three variants on parent sheets. #1423 Totality is blocked and outside today's 48. It inherits the stack on first build. |
| Directorate (6) | H10_23, H4_11, O2_37, O3_11, hegemony_HF1D, hegemony_HB1 | #1412 owns H7_23 and H8_23. H9_23 gets the approved H9E. #2094 closed after #2124/#2272 delivered the recipe. Track paint and publish under the family owner. H9E paint permission is recorded. [H9E handoff](https://github.com/rcbailey12/voidsworn/issues/1412#issuecomment-7255385383) |
| Glasswrights (7) | I15_11, I16_11, I8_37, I11_37, I14_23, ithar_GV2, ithar_GW4 | #2411 owns the GP1/GA1 diet inputs. #1682 is closed. Carry the flagship's installed hard points and check its pearl alongside I15_11. |
| Hullbreakers (7) | C14s_23, C13s_23, C15s_23, C16s_23, C19_51, corsair_KF1, corsair_KB1CC | #1684 and #2411 own mesh work. C15s_23 uses A17. Preserve its paint and interiors when the diet lands. |
| Chorus (1) | chorus_CS1BA2 | #1291 owns C10/B16_23, C11/B21_11, C12/B19_11, C13/B20_11 and C14/B22_11. Judge the real replacement shell before publishing the family. The temporary pilot earns no extra production bake. |

The 48 rows reconcile to **34 surviving recipes + 10 replacements + 1 retained teaching station (O1_37) + 3 legacy craft (S1_51, S2_23, B23_51)**. Whole-faction releases account for 8 Sunward, 7 Eclipse, 9 Directorate, 7 Glasswright, 7 Hullbreaker and 6 Chorus codes. Check which path a real squadron loads before marking a legacy file unused. The neutral station stays with #2486. For the six high-detail models, reused derelicts, beacon and station props, record which file wins and link repeated uses to one export. If any additional old-finish hull, wing or high-detail model still draws for a releasing faction, include it or replace its active binding before releasing that faction. [Asset ledger](../../../tools/recipe/asset_ledger.py) · [Runtime sources](../../../godot/render/hull_table.gd)

## From the accepted pilot to the installed batch

1. **Wave 0, verify the installed list.** Refresh the read-only PC inventory and run `tools/recipe/asset_ledger.py --pc <inventory.json>`. If the wrapper still fails, use the same reader on a fresh listing of the ship assets and scene caches, including GLB image roles and actual image bytes. Freeze the expected rows with recipe, game code, all loader uses, fate, owner and source pin. Keep every hold visible. Check open and merged PRs again before issuing a batch.
2. **Wave 2, one editor per file.** After the six-picture gate and the combined #2651 successor merge, the #1778 lead owns `shared/contrast_pilot.py` and its `shared/paint_stack.py` call. Carry the accepted surface treatment into each faction's production stack on its isolated candidate. Keep the pilot flag preview-only. Production must work through the faction's normal recipes and stage 5 outputs. Test a wing, a named variant, an outgoing recipe, a wrong cell and a faction still on today's finish. Geometry agents own their kit parts. The material lead owns finish and glow values. Work on each faction's `stack.py` in turn. Keep shell, glass, interior, engine and emission masks distinct. Nobody retouches an individual hull texture.
3. **Fold in the other owners' outputs once.** Show Ryan the merged #2446 Sunward kit pilot. The remaining detail leads take the Wave 1 faction order for their Wave 2 kits. Each hands over one combined revision covering its guns, engines, lights, fittings and seams where those parts exist. Use the fit and diet owners' results. The guns owners reconcile V16_37 and D20_23 mounts against their actual loadouts. #2503 proves labelled breakup on a wounded D21_23, plus the bite and asymmetric or organic case, before fleet export. Preserve R416 insides and R420 room colours. Seams, exposed insides and later #1362 wrecks follow one joint map. Wings use the squadron path. Keep Wave 3 torpedoes with #1943/#1988 and Wave 5 debris with #1362. [Wave dependencies and detail owners](../../opus/plans/ship_exteriors_plan.md#4-the-waves)
4. **Wave 4, prove the shipped assets.** Pin a single reviewed source per batch. For each target run fit/weapon checks, the existing faction detail floor, stage 7 export validation, lossless normal/ORM source and GLB bytes, authored look, hard points and import LOD. Use the R411 map band by authored length (4096 at 21 and up, 2048 for ordinary line hulls, 1024 for wings). Retain the faction READ row while any legacy consumer uses it. Record triangles, surfaces, draw calls, GLB bytes and peak memory. Include the nine-cell blob sweep and cut-face evidence for hulls. Inspect each wing in its squadron role. [Ship standard](../../../docs/playbooks/ships.md#10-the-ship-detail-standard-ryan-nov-22-2026-r411-rulebook-518)
5. **Prove the whole faction before release (R526).** Assemble a separate candidate build with every surviving code and replacement, plus the matching maps, manifests and ship/damage/wreck caches. Show Today beside candidate at 170, 26 and close, a short turn for moving highlights and one lineup containing the whole faction. Stamp the build and its stage. Reconcile all expected rows in both directions, including the 21 fits across #2460. A failed hull or pending replacement keeps the whole faction on today's finish. Retry only the failed steps in staging on the same pin.
6. **Release one build.** The existing `publish_ship.bat JOB_DIR CODE COMMIT GLB_SHA` targets the shared game one ship at a time. Reuse its per-ship receipt and readback checks in staging. The first batch lead proves the Board can promote the complete build in one change while keeping the previous whole build available. In a rehearsal, stop after the first staged hull and verify that launching the player build still resolves every old hash. Then promote the complete candidate, check every active hull and fallback from the installed game, and check an unconverted faction. A failed promotion or readback restores the previous whole build before play or export resumes. The Board releases only after Ryan accepts the batch and this rehearsal passes. [Current per-ship publish contract](../../../tools/pc/jobs/publish_ship.bat)

## RTX 5080 budget

**OBSERVED.** Previous stages 3 to 7 took 9m38s on V16_37, 22m33s on D21_23 and 19m42s on I15_11. These are elapsed PC receipts. [Recorded jobs](rebake_per_faction_r511_1201.md#rtx-5080-queue-cost)

**INFERRED.** Reserve jobs by the work they do. Re-estimate from the first integrated hull's elapsed stages and peak dedicated/shared VRAM.

| Queue item | Allowance |
|---|---|
| Corrected #2651 pilot proof, existing job | 6 Control + 6 explicit preview A paint builds, 12 weight-2 bakes. Reuse installed Today. Three look-bench sets (Today, Control, A), six stamped sheets plus matched close views. Captures weigh 1. A revision to one independent stack repeats its affected pair. |
| Integrated production | Six batches of 6, 7, 6, 7, 7 and 1 weight-2 jobs. The 34 surviving recipes project to about 5.5 to 12.8 serial GPU-job hours for stages 3 to 7 at the observed rates. The ten replacement first builds draw on their owners' budgets. No second #2460, #1908 or finish-only run. Confirm any newly discovered distinct asset in the ledger before reserving more. |
| Pictures and measurement | Reserve paired before/after look-bench sets per faction plus close views. Separately budget #2503's installed proofs, #1645's Hullbreaker diet benchmark, and paired #207 runs on the first accepted pilot in the isolated game build and again at fleet completion. Measure 1080p frame median and 4K GPU median against 12.5 ms, plus 1440p, p99, peak dedicated/shared VRAM, cold first activation and a fresh native 4K launch. Include eight capitals and repeated kills up to 24 wrecks. Reuse the baseline when the pin and settings match. Recheck after the Phase 3 sky/cache change. |

Use the Board queue with `gpu_go.txt` reading `GPU cleared`, `tools/pc/tmo.bat` and the configured `gpu_slots.json` (default capacity 2). One Blender bake consumes both default slots. Timing owns the card solo. Keep lanes C to L code only. Put the pilot and cold-load proofs ahead of bulk work. Green checks and passed review on the same head precede a heavy run. [PC rules 3.4, 3.9 and 3.12](../../../docs/RULEBOOK.md)

## Issue bodies for the Board

**INFERRED.** These are the finish instructions for the six R511 production batches. Paste into the matching batch if it already exists. Otherwise assign its GitHub number in place of `<N>`. Keep the existing pilot, rebuild, diet, fit and damage owners. The linked brief supplies the common proof, release and retry steps. Before dispatch, attach the six accepted picture receipts and the merged #2651 successor SHA. Every batch stays in staging until its full roster passes R526. The estimates cover finish and integration after the inputs land. Sunward includes an additional run to prove whole-faction promotion and rollback. Replacement builds and diets stay with their owners.

### Sunward Crusade first

```text
Owner: opus
Brief: contrib/codex/plans/finish_rollout_1202.md, Sunward row and Wave 4 checks
Deliver to: tools/blender/kits/voidsworn/stack.py through #1778, the Sunward ship_job relay, proof sheets and accepted manifest rows
Branch: opus/issue-<N>
Base: main
Effort (Codex): n/a. Allow 4 agent runs including the first release rehearsal, and 1 to 2 review rounds.
Done when: after the six accepted pilots and merged #2651 successor, show V16_37, V15_37, V14_23 (S9O), V1b_r_23, voidsworn_SF3 and voidsworn_SB4 with #2483's V17_37 and V18_51 at 170, 26 and close. Prove an interrupted stage leaves every live hash old. Ryan accepts one eight-code build. Promote it together, verify readback and rehearse whole-build rollback.
Approved pick: contrib/muse/design/class_family_sunward_2026_11/vigil_beauty.webp (R331)
Build sheet: voidsworn_S10, S11, S9O, S8, SF3 and SB4, with the concept in each recipe.
Route per part: take #2446 guns, bells, armoured windows and spires. Show S11's recessed casemate with both exits clear. Check V16 articulation with the guns owner.
Inside: retain R420 decks, ribs and machines. Carry proven #2503 seams on hulls.
Paint stack: voidsworn/stack.py, forged iron, brass and selective edge wear, soot in real recesses and ember. Shared routing stays with the #1778 lead.
Budget: six weight-2 builds, weight-1 comparison captures, first integrated #207 solo pair. Attach measured geometry, memory, time and readback.
Refs #1778, #2460, #2714.
```

### Eclipse

```text
Owner: opus
Brief: contrib/codex/plans/finish_rollout_1202.md, Eclipse row and Wave 4 checks
Deliver to: tools/blender/kits/eclipse/stack.py through #1778, the Eclipse ship_job relay, proof sheets and accepted manifest rows
Branch: opus/issue-<N>
Base: main
Effort (Codex): n/a. Opus takes 2 to 3 agent runs and 1 to 2 review rounds.
Done when: after the six accepted pilots and merged #2651 successor, all seven exports D21_23, D9_23, D20_23, D22_23, d_harvester_t, d_scythe_s and d_jackal_h match their actual loads. Ryan sees readable violet joints at 170, 26 and close. Release all seven in one accepted build and verify all hashes.
Approved pick: contrib/muse/design/concept_round8c_2026_11/deathless_E12_beauty.jpg (R206)
Build sheet: deathless_E12, E13, E14 and E11, including the E12 turreted, E13 sentinel and E14 guard recipes.
Route per part: use the #2467 struts and accepted gun supports. Verify the Flare and guard mounts separately. Leave future Totality with #1423.
Inside: carry #2503's proved D21_23 joint map, wounded surfaces and violet cut faces.
Paint stack: eclipse/stack.py, satin violet slabs, dark bus metal, restrained neutral value changes and mirrored hairlines.
Budget: seven weight-2 builds and weight-1 comparisons. Record geometry, memory, times and readback, credit the existing damage proof.
Refs #1778, #2460, #2714.
```

### Meridian Directorate

```text
Owner: opus
Brief: contrib/codex/plans/finish_rollout_1202.md, Directorate row and Wave 4 checks
Deliver to: tools/blender/kits/hegemony/stack.py through #1778, the Directorate ship_job relay, proof sheets and accepted manifest rows
Branch: opus/issue-<N>
Base: main
Effort (Codex): n/a. Opus takes 3 agent runs and 1 to 2 review rounds.
Done when: after the six accepted pilots and merged #2651 successor, Ryan sees H10_23, H4_11, O2_37, O3_11, hegemony_HF1D and hegemony_HB1 with #1412's H7_23, H8_23 and H9_23 at 170, 26 and close in their real roles. Wait for all three replacements, release one accepted nine-code build and verify its hashes.
Approved pick: docs/ship_pipeline/build_sheets/hegemony_H10/beauty_vs_blockout.jpg (R256)
Build sheet: hegemony_H10, IM5, O2, O3, HF1D and HB1. #1412 carries H7/H8 and the H9E recipe from merged #2272.
Route per part: use the seated turret collars, axial retros and existing crew-block windows. Fold #1681's H4_11 relief and bow check into this export.
Inside: cold module bulkheads, existing room roles and proven damage labels on eligible hulls.
Paint stack: hegemony/stack.py, satin navy modules and bare titanium, clipped to their approved material ranges. Catch light only on final seam lips.
Budget: six weight-2 builds and weight-1 comparisons. Report the 4096 flagship, geometry, memory, times and readback.
Refs #1778, #1681, #1412, #2460, #2714.
```

### Glasswrights

```text
Owner: opus
Brief: contrib/codex/plans/finish_rollout_1202.md, Glasswright row and Wave 4 checks
Deliver to: tools/blender/kits/ithar/stack.py through #1778, the Glasswright ship_job relay, proof sheets and accepted manifest rows
Branch: opus/issue-<N>
Base: main
Effort (Codex): n/a. Opus takes 3 agent runs and 1 to 2 review rounds.
Done when: after the six accepted pilots and merged #2651 successor, show I15_11, I16_11, I8_37, I11_37, I14_23, ithar_GV2 and ithar_GW4 at 170, 26 and close, with moving pearl reflections and a clear leaf-overlap crop. Release all seven in one accepted build and verify all hashes.
Approved pick: contrib/muse/design/glasswright_family_2026_11/img/cruiser_prism_s3.webp (R369). Ryan's Nov 16 pick Step 3, twin pane hulls.
Build sheet: ithar_GP1, GA1, CD5, GL1, GS1, GV2 and GW4.
Route per part: take #2447's smooth shell, silver leading and the reviewed GP1/GA1 diet inputs from #2411.
Inside: preserve the lit cores, pane lining, lens-bay breaks and the flagship's installed hard points.
Paint stack: ithar/stack.py and its existing pearl/leaf routing, smooth reflective nacre against fine frost. Keep a single deep seam colour per leaf, zero grime and zero wear.
Budget: seven weight-2 builds and weight-1 comparisons. Report GP1/GA1 before and after bytes, triangles, memory, times and readback.
Refs #1778, #2411, #2714.
```

### Ashfall Hullbreakers

```text
Owner: opus
Brief: contrib/codex/plans/finish_rollout_1202.md, Hullbreaker row and Wave 4 checks
Deliver to: tools/blender/kits/hullbreakers/stack.py through #1778, the Hullbreaker ship_job relay, proof sheets and accepted manifest rows
Branch: opus/issue-<N>
Base: main
Effort (Codex): n/a. Opus takes 3 agent runs and 1 to 2 review rounds.
Done when: after the six accepted pilots and merged #2651 successor, Ryan sees C14s_23, C13s_23, C15s_23, C16s_23, C19_51, corsair_KF1 and corsair_KB1CC at 170, 26 and close. The diet comparison passes. Release all seven in one accepted build and verify all hashes.
Approved pick: contrib/muse/design/class_family_corsair_2026_11/corsair_A19_beauty.jpg
Build sheet: corsair_A19, A18, A17, A20, A16, KF1 and KB1CC.
Route per part: take #1684/#2411 kit results, #2467 contacts and #2432 slit lenses. Check cut caps, rivets, pipe seats and doors on the integrated hull.
Inside: keep torn patch seams around the fitted rooms, frame backs and visible machinery.
Paint stack: hullbreakers/stack.py, oily salvage iron, dry rust, chipped bare edges, dark red and existing patch colours. Keep salvaged slits dim.
Budget: seven weight-2 builds, weight-1 comparisons and #1645 solo before/after. Report geometry, bytes, memory, times and readback.
Refs #1778, #1684, #2411, #2460, #2714.
```

### Chorus

```text
Owner: opus
Brief: contrib/codex/plans/finish_rollout_1202.md, Chorus row and Wave 4 checks
Deliver to: the #1291 kit owner's tools/blender/kits/chorus/stack.py handoff, the Chorus ship_job relay, proof sheets and accepted manifest rows
Branch: opus/issue-<N>
Base: main
Effort (Codex): n/a. Opus takes 2 to 3 agent runs and 1 to 2 review rounds.
Done when: after the six accepted pilots and merged #2651 successor, compare B20_11's approved shell with the five actual #1291 replacement hulls and chorus_CS1BA2 flying as a spore wing. Show 170, 26 and close. Release the wing and all five first builds together after Ryan accepts. Verify all six installed hashes.
Approved pick: contrib/muse/design/class_family_chorus_2026_11/chorus_C13_spitter_v7.jpg
Build sheet: chorus_CS1BA2 and #1291's C10, C11, C12, C13 and C14. Use each replacement's accepted sheet.
Route per part: #1291 owns the growing scutes, mouths and sacs. Apply the accepted stack on those builds once. Keep fallback colour with PR #2689.
Inside: keep bone and tissue around organic rooms and the proved rupture on eligible hulls. Verify the wing through the squadron loader.
Paint stack: chorus/stack.py, olive-umber hide and dry bone against wet crevices, directional keratin and sparse pores, zero metal and zero wear.
Budget: one weight-2 wing build plus #1291's five first builds on its own budget, weight-1 captures. If last to land, take the final #207 solo pair and fleet readback.
Refs #1778, #1291, #2714.
```
