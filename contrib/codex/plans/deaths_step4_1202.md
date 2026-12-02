# Step 4 | Six ship deaths on one breakup kit

Refs #2713. Board snapshot, December 2, 2026 at 12:36 UTC. GitHub REST and the checkout agreed on main `eecb6ac10`.

**INFERRED | Decision for the next bake.** Give the Sunward vent a denser root and a translucent, curling tail. Test that change on one tear before spending a full bake. The pilot already has a gas simulation. At battle zoom its plates and flash read well before the gas does. Keep the vent narrow enough to see the other side of the break. Start the faction work with Ryan's Chorus C. It uses the same two moving faces to squeeze out ichor.

## What the pictures and the live board establish

**OBSERVED | Two different failures.** In the PC ring-removal pair, Sunward cruiser frames 054 to 066 at camera 170 lose the grey circle. The break and short white streaks remain visible. In the separate camera 60 and 26 diagnostic, frame 062 shows the bow parting, metal chunks and bright streaks. I cannot trace a plume from a face in those frames. The Chorus 60 frame shows clusters of round green drops. The 170 pair is `job2669b/sheets_bs`, before `3a4ed12f` and after `6b3437a3` by its burned label and run receipt. The closer frames are `job2698diag/sheets` on main `9b3fbfd0`. All precede the proposed vent fix. [Ryan's report and the evidence trail](https://github.com/rcbailey12/voidsworn/issues/2698)

**OBSERVED | The bake.** PR 2543's r2 Sunward sheet shows 12 separate V16_37 plates and a 153 px composite at camera 170 scale. In the GAS row, a thin wisp is visible early and almost disappears by frame 09 (0.64 s). In the 72 by 72 swatch for frame 04, only 157 pixels exceed background by four 8-bit luma levels or more. By frame 09 the count is zero (RGB background 21/30/48, Rec.709 weights on the displayed RGB). This describes the thumbnail. The offline packer draws the death gas behind the solid preview. Its 32-cell smoke test and a still on a flat background cannot establish the cause of the missing in-game vent. The heavy-hit pilot has its own small gas puff. The I15_11 pilot shows 24 separate panes and deliberately has no GAS row. [Sunward r2 sheet](../../../docs/shots/issue-2713-codex/sunward_death_r2_smoke.png) · [All three bake sheets and manifests](https://github.com/rcbailey12/voidsworn/pull/2543) · [Sheet compositor](https://github.com/rcbailey12/voidsworn/blob/78bbbfde47e9f354f33047e8d51766d2e5f8751e/tools/blender/vfx/pilot/pack_pilots.py)

| OBSERVED on the board | What step 4 takes from that owner |
| --- | --- |
| R518, #2669 / [PR 2671](https://github.com/rcbailey12/voidsworn/pull/2671), merged at `25e96122`. The shared path suppresses the broad puff when it queues face wisps. The earlier shader-edge fix #2455 / PR 2660 also merged. | Keep zero death front rings for every class, cause and faction. A circular cloud around the wreck fails the look even if the ring counter is zero. |
| #2698 / [PR 2703](https://github.com/rcbailey12/voidsworn/pull/2703), **open**, published head `3d626afc`. It samples baked gas and glow on unequal cards attached to opposite lips, delays them until release, removes streak fans and keeps solid fragments. The PR reports 24 faction/size cases passing locally. | This PR owns attachment, release, lifetime and the removal of streaks. Its hosted painted-skin/sealed-face check failed when the probe found a plume as the last child. The author reported a separate mount and explicit hull selection locally. Wait for the pushed fix, green check and repinned review. #2710 and #2707 / PR 2711 already own reviews. No installed 170/60/26 verdict or GPU delta at this head. |
| #2533 / [PR 2543](https://github.com/rcbailey12/voidsworn/pull/2543), **open**, `78bbbfde`. Thirteen separate flipbooks and 36 fracture GLBs across two deaths and one heavy hit. The proof packs in `godot/fx/atlases/pilot/smoke_r2/` sit behind `.gdignore` and are excluded from export. [#2419](https://github.com/rcbailey12/voidsworn/issues/2419) owns pilot wiring and steps 1 to 3. PR 2639 already repaired the comparison launcher. | #2533 supplies verified production bakes. #2419 imports selected production assets on a game-visible path, binds and warms them, and carries preview drag (1.8) and Sunward travel scale (1.46) into the motion check. Step 4 returns to the two pilot deaths for labelled, wounded breakup. The heavy hit remains a pilot control. |
| [PR 2554](https://github.com/rcbailey12/voidsworn/pull/2554), [PR 2623](https://github.com/rcbailey12/voidsworn/pull/2623) and [PR 2641](https://github.com/rcbailey12/voidsworn/pull/2641) merged the Chorus concepts, the R506 design and the five metal/glass recipes. PR 2642 folded in all six for final proof. #2632 / PR 2636 is an open plan review. | Use the picked column C and the five recipes below. The merged deliveries are designs. The public vent head gives Chorus a pair of luminous mist cards. When the Chorus recipe qualifies, spend those same releases on the authored wet jets and change the material assertion with them. |
| Foundation PR 2357 merged. The current [#2503 brief](https://github.com/rcbailey12/voidsworn/issues/2503) bases the v2 reader on `neon/issue-2655` / open [PR 2665](https://github.com/rcbailey12/voidsworn/pull/2665). PR 2494 is still open but superseded for that handoff. #2695 / open [PR 2702](https://github.com/rcbailey12/voidsworn/pull/2702) owns fatal-hit weight and shield-break sparks. | #2503 owns the nested v2 reader, room roles and v1 fallback. #2419 takes its released interfaces. #2436 owns the attacker's weapon arts, #2366 owns sound, and faction kit owners own hull exports. R511 carries labels and detachable parts with each faction's scheduled kit. |

## One vent trial before any change to the shared recipe

**INFERRED | Test in this order, under #2533 and #2419.** First compare the reviewed #2703 release alone with the same release sampling the pilot gas. Hold hull, camera, seed, flash, exposure, release time, number of cards and background fixed. Inspect both faces with the flash and debris hidden, then restore them. A missing binding, a buried lip or a card edge-on to the camera is an attachment/material finding for its owner. Rebaking density will not move that root.

1. **Density first.** With a visible root, compare the current bake to one take at 1.5 times the local optical density in the first third of the jet. The r2 death material uses 0.10 x 7.5 = 0.75. The trial root would be about 1.13, with the original falloff outside it. Keep the tip thin and Sunward's palette smoke share at 0.10. Measure the visible footprint and root brightness against the same clean plate at 170. Test the root against lit hull and open sky. A usable take shows a moving, two-sided release through several consecutive frames after the core fades.
2. **Size only if the shape disappears on downsampling.** #2703 already extends the two main cards from 0.25/0.13 to 0.44/0.28 hull lengths. Hold those lengths on the first trial. If the denser jet works at 26 but collapses to a line at 170, try 1.25 times the **cross-section of the emitting mouth** at fixed card size. Preserve uneven widths, separate roots and a clear gap. More cards or a larger round billboard would cover the break.
3. **Light only if the volume survives but blends into its background.** Compare the winning take with a modest side key in the baked thickness response at the same exposure. Show lit rim, shadowed fold and transparent tip. Keep the existing battle light, flash peak and camera grade. If the reviewed vent already reads at all three cameras, keep its size and lighting and use the accepted bake as the control. Send back the smallest winning change with all four takes labelled. The multipliers are trial settings.

## Shared kit and six screen reads

**INFERRED | Build contract.** The victim's faction, cause, class, actual hit normal, open joint, moving face transforms and death seed select the take. One clock starts the tell, break, release and cooling. Use `fx_death.gd` and `fx_death_beats.gd` for dispatch, `faction_looks.json` for colour and `godot/fx/layers/` for flash, core, debris, smoke, sparks and scorch. One layer owner makes an isolated close clip for each active layer. #2419 combines them on a real ship. [Six-layer rollout](../../opus/plans/layered_effects_plan.md) · [Faction death staging](../../../docs/playbooks/deaths_and_hits.md#how-each-faction-dies)

| Kit part | Shared work and faction variation |
| --- | --- |
| Flash and exposed core | Existing flash booking, hero reservation and soft refusal. Short authored release at the real opening. A blackout, peeling plates or a tissue tear must still tell the story when a flash is refused. |
| Pair of face emitters | Reuse #2703's pooled mounts, lip/cap/edge lookup and per-joint timing. The larger jet and smaller wisp stay on their own moving pieces. A glued joint emits only when it snaps. Each faction chooses smoke, cold vapour, released light or fluid. An acid melt stays dry. |
| Moving material | Use the existing Blender bake/pack route, 16 cells in a 4 by 4 sheet, colour/alpha, measured flow and optical thickness. Use real kit-derived meshes for solid plates, panes, collars, ribs and chips. Give them the piece velocity and seeded spin. Use short, curved, drag-slowed embers or glints where appropriate. |
| Wound and wreck | Carry the actual wound, inside material and scar onto the moving section. Anchor each lip effect locally, release particles into drift and return pictures to their pools on fade or early wreck removal. Spend room-backed secondary beats once. Reuse the existing split sound and timing. |

**INFERRED | Acceptance sheet for each faction.** Each row is one death from tell to wreck. The 170 view must identify it with sound muted. At 60, follow the material across the opening. At 26, inspect both faces as they turn.

| Faction and style | Camera 170, tell and split | Camera 60, release | Camera 26, wreck |
| --- | --- | --- | --- |
| **Chorus** (`chorus`, rupture C) | Crimson-umber hide draws tight, parts and exposes a pale rib between two dark masses. The gap and rib still read with the jet hidden. | A damaged sac squeezes out unequal, tapering yellow-green jets. Strands pull taut and snap. Use the same local response for the living directional hit. | Matte torn flesh against wet liquid, exposed bone and a short twitch. Kill slow beat at split +0.10 s on large ships, without an added flash. No glowing globes, additive mist, soot, metal or sparks. [Picked column C](../../../docs/shots/issue-2534-codex/CH-DEATH_r01_concept.png) |
| **Sunward Crusade** (`voidsworn`, drumbeat) | Magazines pop bow to stern, about a quarter second apart. Ember iron tears between gun decks, with a short pale blue-white reactor flash. | Reuse the V16_37 pilot plates. A heavy vent and a thin answering wisp curl along the torn faces. The dark bow and stern stay distinct after the flash. | Iron decks, asymmetric torn plates and amber lip ticks cool to charcoal. A detachable spire can coast whole when its kit supplies one. Keep smoke sparse away from the mouth. |
| **The Glasswrights** (`ithar`, shatter) | White cracks run across the optics. A brief white release reveals a gap surrounded by **independently tumbling panes**. | Use the I15_11 pane fracture GLBs. Pane silhouettes change as they rotate. Stored light and fine crystalline dust leave the two lips. | Thick pearl faces and thin refracting edges, with rainbow colour confined to the edges. Light dies inside the shards. Smoke, fire, soot and a front ring are forbidden. A physical lens ring may detach only if present in the kit. |
| **Eclipse** (`deathless`, peel) | Shade bands lift from the stern in 2/4/6 beats by class. A violet-white slit narrows to a pin and goes out. | Opposing plates coast through a narrow violet wisp at the torn lips. Keep the opening visible through the release. Reserve the brief scene dim for Eclipse and disable it under Reduced Flashing. | Dark band faces rotate past violet edges. Keep white-gold on the engine trim. No orange embers or fireball. Use the D21_23 proof hull for the first pass. |
| **Meridian Directorate** (`hegemony`, arc) | Running lights cut together just before the modules part. A single blue-white bridge gives the gap its shape. | The arc tracks both bulkheads for about a third of a second. Grey-cold gas leaves the collar below the arc. Dark modules keep drifting. | Cold steel-blue rims, sheared bolts and pale interior panels retain their shape after the arc dies. No warm soot light or orange debris. A detachable drone coasts dark only on a kit that has one. |
| **Ashfall Hullbreakers** (`corsair`, patch) | Mismatched plates tear free. Two cables catch the separating halves for about 0.45 s, then snap with a second jolt. | Dirty red-orange welds open into a short, directional soot jet. Scrap frames tumble through the gap, with mass and spin visible. | Rusted lips, snapped cable ends and a few room-backed, irregular late cook-offs. Keep the gap and cables visible through the soot. No radial white streak fan. |

## Proof and frame budgets

**OBSERVED | Existing camera sheets.** The three checked-in V16_37 control sheets show the same tell, flash and wreck at all three distances. They are camera and clock references from an earlier build. The current missing-vent evidence is the December PC pair described above. [170, whole fight scale](../../../docs/shots/look_bench/deaths_small/cruiser_c170.jpg) · [60, separation](../../../docs/shots/look_bench/deaths_small/cruiser_c60.jpg) · [26, faces](../../../docs/shots/look_bench/deaths_small/cruiser_c26.jpg) · [Original control settings](../../../docs/shots/look_bench/deaths_small/provenance.json)

**INFERRED | Sheets to deliver.** Give Ryan one labelled sheet per faction, at most 720 px tall, with three camera rows (170/60/26) and four columns (tell, actual split, vent after peak, cooled wreck). Use a matched before/after pair in every cell, or two matching pages if the pair makes the hull too small. Retain the original 1080p frames and clips. At 170 include a 1:1 battle-scale crop with a whole-frame reference so enlargement cannot hide a failed read. At 60 show the attachment on two successive frames. At 26 show the moving lip against the hull and against sky. Mark times relative to **actual** release, including a delayed snap. Include hull code, cause, seed, class, camera, quality, flash setting, exact build, layer list, stage and provenance. Record each camera as pass or revise against its faction row.

Use V16_37, I15_11, D21_23, H10_23 and C14s_23 as the metal/glass camera references. For Chorus, compare B20_11 to its R509 contrast sheet and use the wounded B21_11 cruiser for the split when its organic geometry is proved. Record the actual installed kit revision for each. A replacement inherits the shared recipe through its scheduled export.

Use the real-hull death through the battle path, first on a pre-wounded cruiser. Add frigate, destroyer and capital rows for emission and cost. Keep the same seed, camera pose, background, exposure, damage, weapon and installed hull on both sides of each comparison. Include normal and Reduced Flashing, low quality, an occluding ship, and three simultaneous kills. Run a v2 wound across the joint and a v1 hull in the same battle. On v1, bind to actual cut lip/cap points on the two pieces and their outward normals. Skip and record a missing face. Keep the existing no-pieces fallback, dry melt, intact scuttle/burnout and single wing pop. Test both a surface MARK and open HOLE. A layer that disappears behind its own hull, a cloud with no source, a closed ring or random straight-line sparks fails the visual review.

**OBSERVED | Budget sources.** Rulebook 3.9 supplies the scene budget. The step 1 harness supplies the off/all comparison, and the death playbook adds the three-capital target. Apply them to each switch-on candidate and again when all six share one build. [Step 1 receipt contract](../../opus/pc/2419/OPUS2419_STEP1b.bat) · [Death overlap](../../../docs/playbooks/deaths_and_hits.md#a-death-in-three-beats)

| Test on the candidate | Budget and evidence |
| --- | --- |
| Same-head frame cost | Use the repaired step 1b harness with fresh pins. Run #207, 20 ships (8/6/4/2), engagement camera, measuring mode, RTX solo, off first then all, 3 sessions each at 1080p and 4K. Keep the Pyre-Barge. 1080p frame median and 4K GPU median each **at most 12.5 ms**. 1080p p99 at most **off +1 ms**, zero new spikes over 33 ms, zero late shaders, no hangs. Record CPU/GPU, worst split frame, actual pieces, elapsed split time and layer list. Record draws, transparent area and peak memory to explain a loss. |
| Overlapping deaths | Time three capital breaks with gas/cards off and on in the same scene. The multi-death target is p99 at most 12.5 ms. Keep the existing pooled pictures, one power-down update per frame across deaths and the two fog lights. The #2703 A16 receipt (2.02 s, three pieces, worst **headless CPU** frame 20.6 to 23.1 ms before and 19.8 to 24.3 ms after) is a regression control only. |
| Flash and heat | Run the layered combat fixture `scene_gate.tscn -- --flash` off/all and `shield_fail_probe.gd` with `PROBE_FLASH=1`. At most **three big flashes in any rolling second** across layers, third slot reserved for a hero. Record bookings and refusals and show the calm version. Full heat ends by **0.25 s**, flame/hot core by **0.70 s**. Gas, fluid and cooling solids may linger. |
| Actual player path | Verify the drawn material samples the promoted atlas or draws the authored mesh for each visible layer, including low quality. Deliberately unbind one resource and require the fixture to fail. Check forbidden layers, pool retirement, faction/death/melt/seam and mixed v1/v2 tests. Under the player default test an unproved combination beside the enabled family. After green checks and independent review, use the PC queue for the combined clips and judge installed Battles 1 to 3 at player defaults. Keep look verdicts separate from timing. |

Run the existing death-table validator and tests, then the Godot death checks on the candidate. Include `small_death_vent_2048_check`, `playtest_batch1_check`, `faction_death_style_check`, `death_story_check`, `melt_death_check`, `death_seam_check` and `multi_death_check`. For #2703, retain the 24 positive faction/size cases for a directional release while testing its material per faction. Assert zero vent draws on a melt and zero pre-release draws on a held seam.

Repeat the paired timing and flash run on the combined head carrying **all six**. A family with missing proof stays on its last accepted path. If a frame budget fails, isolate one layer at a time on the same seed, fix that source and repeat the pair. The Board records Ryan's look pick per faction before enabling that combination in the phased playtest build. [Frame law](../../../docs/RULEBOOK.md) · [Crowded-scene harness](../../opus/pc/2419/OPUS2419_STEP1b.bat)

## Ready-to-paste issue bodies

**INFERRED | Dispatch.** These six build issues are successive slices of deaths under #2419. Art on separate layer files can bake while #2503 runs. Before any shared game edit, take the accepted vent on main, the #2419 steps 1 to 3 receipts (paired timing and flash, real-hull look, qualified pilot default) and the merged #2503 reader with the installed clean/wounded D21_23 section 11.6 receipt. The bite and asymmetric/organic follow-up must pass before the fleet carries v2. Use kit parts from the scheduled R511 build for the same hull revision. Each lead gets the shared files only after the previous lead lands. At filing, substitute the assigned number for `<number>` and recheck open and merged work. The last block is a follow-up **on existing #2419**. The six builds total 35 lead and layer runs. Allow 1 to 2 review rounds per faction, with two for Chorus. The joint proof adds one lead and one PC run. [Ownership order](../../opus/plans/backlog_path.md#0a-who-owns-what-r498-ryan-nov-30-2026-2156-utc) · [Wounded-hull proof](../../opus/plans/ship_exteriors_plan.md#116-where-it-lands-proof-first-and-cost)

### 1. Chorus | A wounded living hull tears at its ribs

```text
Owner: codex
Brief: contrib/codex/plans/deaths_step4_1202.md (Chorus, shared kit, proof and budgets) and contrib/codex/plans/chorus_death_r506_design_1201.md
Deliver to: tools/blender/vfx/ Chorus bakes, godot/fx/ organic layer bindings, faction palette, death table and tests, docs/playbooks/deaths_and_hits.md, PC sheets
Branch: codex/issue-<number>
Base: main
Effort (Codex): xhigh
Done when: On a real Chorus hit and labelled kill, the same recipe shows matte crimson-umber tissue, exposed bone and wet yellow-green jets at 170/60/26. The v1 control, dry melt, sealed shield and no-glob assertions pass. Ryan sees the hit and death beside column C.

Refs #2713. First faction under #2419. Budget 1 lead + 3 layer runs (core, debris, wound edge), 2 review rounds. Start assets independently. Wait for the foundation and vent handoffs before integration. Put the palette and both death/wound playbook entries in the build. Route victim tissue, including thorn contact and status ticks, through the same recipe. Hand the victim side of _throw_debris across once with #2436 after #2702. Keep attacker flight and trail with #2436. On #2703's moving mounts replace the light mist with the jet. Prove kinds 15/29 and the old central spray never draw for this victim, and that a blocked hit emits no tissue. Show the source of both jets on real v1 cut faces and v2 sac/joint faces. Apply the shared proof and budgets before enabling.
```

### 2. Sunward | The gun decks vent after the drumbeat

```text
Owner: codex
Brief: contrib/codex/plans/deaths_step4_1202.md (Sunward, vent trial, proof and budgets)
Deliver to: godot/fx/ Sunward death layers and tests, approved production plate/atlas bindings, PC sheets
Branch: codex/issue-<number>
Base: main
Effort (Codex): xhigh
Done when: At 170 the drumbeat ends in a visible vent from the open gun deck. At 60 and 26 two unequal streams follow the moving lips and the torn iron and loose plates stay visible. All shared budget and binding checks pass.

Refs #2713. #2419 slice after Chorus and the qualified Sunward pilot. Budget 1 lead + 6 layer runs, 1 to 2 review rounds. Consume #2533's full pilot and #2703's accepted mounts. Compare the density, mouth width and lighting takes from the shared trial on V16_37. Keep the smallest change that survives the flash on lit hull and sky. Attach the approved pilot motion to the labelled split, with room-backed magazine beats. Prove v1 fallback, low quality and the no-ring/no-line camera rows. Record the accepted take and Ryan's pick.
```

### 3. Glasswrights | The panes carry the stored light away

```text
Owner: codex
Brief: contrib/codex/plans/deaths_step4_1202.md (Glasswrights, shared kit, proof and budgets)
Deliver to: godot/fx/ Glasswright death layers and tests, approved pane bindings and fracture mask, PC sheets
Branch: codex/issue-<number>
Base: main
Effort (Codex): xhigh
Done when: I15_11 opens into independently turning panes at 170. Across 60/26 the stored light leaves the faces, thin edges refract and broad faces dim. Smoke, soot, flame and front-ring counts stay zero even at low quality. Shared budgets pass.

Refs #2713. #2419 slice after Sunward and the qualified Glasswright pilot. Budget 1 lead + 4 layer runs (flash, core, debris, glints), 1 to 2 review rounds. Carry #2533's real pane GLBs, spin and release onto the wounded split. Use #2703's face release for clean light and dust. Bake the surface-following fracture where the pilot needs it, leave space between the pieces, and show two successive turns in the clip. Check a dry acid kill and refused flash. Record Ryan's pick.
```

### 4. Eclipse | The shades peel back on a dying core

```text
Owner: codex
Brief: contrib/codex/plans/deaths_step4_1202.md (Eclipse, shared kit, proof and budgets)
Deliver to: tools/blender/vfx/ Eclipse shade and wisp sources, godot/fx/ assets, layer bindings and checks, PC sheets
Branch: codex/issue-<number>
Base: main
Effort (Codex): xhigh
Done when: At 170 the viewer can follow the stern-first peel into a violet-white pin. At 60/26 the two faces vent violet and the labelled wound stays visible. Reduced Flashing suppresses the scene dim. All shared budget and binding checks pass.

Refs #2713. #2419 slice after Glasswrights. Budget 1 lead + 4 layer runs (flash, core including the face wisp, shade debris, glints), 1 to 2 review rounds. Use the proved D21_23 and the existing 2/4/6 staged bands. Attach the glints to lifting edges and keep the coasting solids dark. Keep fire, warm embers and a broad smoke body absent. Check a three-kill overlap with the dim refused and retain the existing kill hold. Record Ryan's pick.
```

### 5. Directorate | One blackout across separating modules

```text
Owner: codex
Brief: contrib/codex/plans/deaths_step4_1202.md (Meridian Directorate, shared kit, proof and budgets)
Deliver to: tools/blender/vfx/ Directorate assets, godot/fx/ arc, cold vent, debris, rim bindings and tests, PC sheets
Branch: codex/issue-<number>
Base: main
Effort (Codex): xhigh
Done when: All module lights extinguish on one frame before separation at 170. At 60/26 the cold arc tracks both faces, the vent clears the gap and pieces expose a steel-blue rim. All shared budget and binding checks pass.

Refs #2713. #2419 slice after Eclipse. Budget 1 lead + 6 layer runs, 1 to 2 review rounds. Bind the baked gap arc to the moving bulkheads for about 0.33 s. Use a short grey vent, authored collar fragments and cold contact glints. In normal and reduced flash prove the blackout drives lights only and the warm metal fallback never runs. Use an available Directorate kit without polishing an outgoing hull. Record Ryan's pick.
```

### 6. Hullbreakers | Two cables catch, then snap

```text
Owner: codex
Brief: contrib/codex/plans/deaths_step4_1202.md (Ashfall Hullbreakers, shared kit, proof and budgets)
Deliver to: tools/blender/vfx/ Hullbreaker assets, godot/fx/ patch, cable, soot, scrap bindings and tests, PC sheets
Branch: codex/issue-<number>
Base: main
Effort (Codex): xhigh
Done when: At 170 the halves catch and jolt apart. At 60/26 the two cables let go, directional soot vents at release, scrap tumbles and late cook-offs stay at their rooms. A held joint emits only on its actual snap. All shared budgets pass.

Refs #2713. #2419 slice after Directorate. Budget 1 lead + 6 layer runs, 1 to 2 review rounds. Use the existing plate timing and 0.45 s cable hold. Give the two weld failures different shapes. Let the accepted torn-face vent carry soot and keep its origin visible. Exercise the seeded late-snap and a missing magazine, in normal and reduced flash. Keep the cables legible in overlap. Record Ryan's pick and hand all six accepted recipes to #2419.
```

### Existing #2419 | Combined six-faction proof

```text
Owner: opus
Brief: contrib/codex/plans/deaths_step4_1202.md (Proof and frame budgets)
Deliver to: contrib/opus/experiments/layer_split_fx/ proof index and Board PC relay receipts for all six deaths
Branch: opus/issue-2419
Base: main
Models: one #2419 lead, Board PC queue for captures and solo timing
Done when: Each faction has a 170/60/26 sheet, a matched clip, a recorded look verdict and a real asset-binding receipt. One combined head passes the paired #207 frame gate, combat flash fixture, shield probe and installed default-path check.

Refs #2713. Follow-up on the existing tracker after all six slices. Budget 1 lead run, 1 PC proof run and 1 to 2 review rounds. Pin the reviewed combined build in the repaired launcher. Save the off/all layer lists and player-default receipt separately. Report the 1080p frame median, 4K GPU median, p99 delta, worst new spike, late shaders, flash refusals and heat durations. Keep an unqualified recipe on its prior path and rerun the combined measurements after a fix. Give Ryan the six muted comparisons with their worst-read frame marked.
```
