# Roadmap review for Phases 1 through 4

Reviewed main `831d66200ea79f42039607130a6d24741a683843` for #2590. Keep the full playtest after Phase 4. The first dispatch that shortens that path is the damage-reader fixture. The first PC run to correct is the paired effects bench.

## Ranked top 10

| Rank | Phase | Finding and fix | Evidence at the reviewed commit unless marked otherwise | Basis |
|---:|---:|---|---|---|
| 1 | 1 | **BLOCKER**. #2503 asks for an exporter that already ships. A reader expecting version 2 at the root would miss every valid export. Read the nested record and prove a wound survives the real import and death paths. | `tools/recipe/destruct_v2.py:442` writes `con['v2'] = payload`. The outer version check is in `godot/fx/fx_hull.gd:812`. | OBSERVED, high |
| 2 | 2 | **BLOCKER**. The old 21-recipe job can pass on a commit that lacks the later Sunward kit and contrast picks. Retire it as a queue entry and drive the one production rebake per faction from the installed hull list. | `contrib/opus/pc/2460/OPUS2460_REBAKE.bat:17` sets `PIN_KEEP=770659fe2dae40320a9daa979c4f4879dee6711e`. The newer instruction at `contrib/opus/plans/backlog_path.md:150` says `2460 no longer runs on its own`. | OBSERVED, high |
| 3 | 1 | **BLOCKER**. The proposed acceptance job pins the battle before the size changes. Its off run also inherits the project default. Pin the switch-on candidate and require the actual layer lists to differ before comparing its numbers. | PR #2498 at `3e2bb509`, `contrib/opus/pc/2419/OPUS2419_STEP1b.bat:35` sets `PIN_NEW=666b40eb3a278740f41ed24039283df18a8a8826`. Line 5 says `VS_LAYER_SPLIT unset`. See `godot/fx/fx_layers.gd:59`. | OBSERVED, high |
| 4 | 1 | **BLOCKER**. The promised authored-art check can pass a shader-only layer. Keep the ID check and add a failing fixture for a visible layer whose material never uses its assigned art. | `godot/fx/test/fx_kind_registry_check.gd:70` enumerates `DirAccess.get_files_at("res://fx")`. The required scope at `contrib/opus/plans/backlog_path.md:127` includes `shield and engine visuals outside res://fx`. | OBSERVED, high |
| 5 | 4 | **BLOCKER**. The full exe waits for Phase 4, but review, runner upkeep and cleanup have no finish. Give the Board a finite list of player-facing deliveries and open release blockers for one candidate. | `contrib/opus/plans/backlog_path.md:223` calls Phase 4 `Standing lanes (no end date)`. Line 17 says `the next full playtest exe is built after roadmap phases 0 to 4 land`. | INFERRED, high. Closing standing issues cannot establish release readiness. |
| 6 | 3 | **FIX**. The packed-fleet test requires both the all-ship plates and the edge rail that B1 removes. Change the assertions with the UI or a correct implementation fails CI. | `godot/scenes/battle/test/ship_state_plates_check.gd:247` requires `a plate with no local room takes an edge slot`. Line 157 requires `shown == ships and layer.hidden_count == 0`. | OBSERVED, high |
| 7 | 4 | **FIX**. Wave H staging can finish while the live battle still plays its synth bed. Give the accepted takes a wiring owner and prove which files the battle opens under load. | `godot/audio/sfx.gd:1215` calls `_load("res://audio/synth/ambient_bed.ogg")`. The Wave H plan calls itself `Candidates only.` at `contrib/opus/sound/wiring_waveh.json:3`. See #2366. | OBSERVED, high |
| 8 | 3 | **FIX**. SKY-C needs the Hollow Sun's campaign stage and a stable companion per map. The sky constructor receives a biome, faction, map kind, dead-star flag and battle seed. Make the campaign setting supply the two missing choices before final contrast captures. | `godot/world/world_sky.gd:177` ends the argument list with `deadstar: bool, battle_seed: int`. The rule at `contrib/opus/plans/backlog_path.md:212` says `pairs it with one other distant feature`. | INFERRED, high. The same biome and faction can recur at different stages. |
| 9 | 2 | **IDEA**. Shorten the wreck job by changing the pieces supplied to the existing placement code. The roadmap still points workers to PR #2462 as their base even though its placement landed through #2481. | `godot/world/blocker_visuals.gd:88` already calls `one_piece(hole, kind, hw, info, biome, board)`. Line 269 reads `LIVING.wreck_pieces()`. See #2459 and #1362. | OBSERVED, high |
| 10 | 4 | **FIX**. Two successful packaged bot battles can miss a broken music route. Add a packaged resource check for the accepted score and cue files, alongside the existing ship check. | `tools/pc/jobs/g2_export.bat:70` invokes `--bot-runs 2`. The music-player startup condition at `godot/main/main.gd:263` includes `not args.has("bot-runs")`. | OBSERVED, high |

## Phase 1. Damage and layered effects

**Order and ownership (1, 3, 4).** PR #2357 landed at `2af92a1d`, the shared weapon weight at `41682b5f` (#2489), and the two-hex ships at `397eb53e` (#2508, issue #2501). PR #2494 remains open on the hull, ship and battle files. Prepare the existing exporter fixture, expected joint groups and authored pilot atlases now. Keep the reader edit behind #2494 as #2503 directs. Give #2461 the weapon and trail changes against the merged pool and weight table. Its head `067c6d89` still lists the weight stand-in. At `3e2bb509`, #2498 changes one PC batch file. Future death and weapon work can prepare separate art in parallel, with one integration owner for the shared layer switch, impact and shield calls.

**Fastest change with proof.** Send one real label through the whole path first. Stage 7 already writes joint faces, room boxes and a sidecar on opt-in (`export7.py:678`). Feed that output through Godot, wound it across a joint, kill it, and assert which segments and open wound travel together. Record whether the v2 path actually ran. A visually plausible fallback cut would otherwise pass. Exercise each legal joint combination and a v1 neighbour in the same battle, then a three-kill overlap in normal and reduced flash. Run the installed D21_23 proof for clean and wounded kills. The small pilot supplies the first joint map. Fleet seam, interior and wreck agents can then consume it in order. Section 11.6 also requires the bite and asymmetric or organic follow-up before fleet v2 rollout (`ship_exteriors_plan.md:509`). A stage 7 proof export uses existing paint.

**Switch-on and exe risk.** The #2498 bench pin lacks both size merges, verified by Git ancestry. Set explicit `off` and `all` on the same candidate. Check the mode recorded in each receipt and verify player defaults separately. Keep the three sessions per mode, 1080p frame and 4K GPU medians at or below 12.5 ms, p99 delta at most 1 ms, no new spike over 33 ms, zero late shaders and clean exit. Require the combat and shield flash verdicts and separate real-hull pictures at 170 and 26 (`layered_effects_plan.md:34`). A passing timing run cannot answer whether the art reads.

For each enabled faction and layer, load the actual material and its atlas or Blender piece. Exercise the call that draws it. Include the engine quad, transparent shell and beam flow texture, and fail a deliberately unbound texture. Prove the real hit tier reaches shield response at two severities and that a Corona arc outweighs a small lance in picture and sound. Scope the player default to the proved faction and effect combinations. Otherwise a successful three-effect pilot can enable the same layers for untested families through the global `all` loop (`fx_layers.gd:65`). After the damage proof, use the accepted CH-DEATH-C recipe for Chorus, then cover deaths across all six factions. Weapon art can advance beside deaths. Small-craft and station combinations follow their shared layers (`backlog_path.md:123`, `backlog_path.md:139`, R492, R493, R506).

## Phase 2. Ships, wrecks and the neutral station

**Order and ownership (2, 9).** The fit checks landed through #2467 at `770659fe`, including CROSS for layered dressing. The Sunward kit landed later through #2446 at `70bf55e5`. Both the owner row at `backlog_path.md:76` and the standalone batch still describe a 21-recipe run. Its pin can prove that each job built the old recipe correctly. It cannot prove the installed hull incorporates the new kit. Carry the fit sweep and its variants forward as checks. Give each faction's kit lead the one production batch. Keep #2569's pilot picks per faction at camera 170 at true pixel size, camera 26 and close-up, with equal weight for battle and close views. The merged Sunward kit remains the pilot. Its installed look still has its own check.

**Fastest change with proof.** Use the existing active-asset ledger (`tools/recipe/asset_ledger.py:13`) as the input to the batch. Its tracked disposition table at `tools/recipe/asset_ledger_fates.json:3` is empty. Fill the replacement and keep decisions before the queue consumes it. For each installed hull and variant, record its fate, accepted contrast, shared kit and fit revision, damage proof, and any pending diet or paint change. Include the replacement at its first build. Skip the outgoing Chorus C10 to C14, Directorate H7/H8/H9E and outgoing Sunward V17/V18 in a repaint queue. Prepare Bastion and Hearth sheets on the landed kit, with Hearth D/G and its mounts (#2483, R507, R510). Reuse the H7/H8 sheets for #1412. Keep #1943's explicit shelf and its dependent #1988 visible to the Board. Use the existing per-hull publish hash and installed readback to resume just failed hulls (`publish_ship.bat:160`). This gives one production pass per faction under R511 while leaving room for the required contrast pilot and stage 7 proof.

**Wreck order and exe risk.** Prep the loose-piece inventory from surviving kits now. R499 puts actual wreck work after the D21_23 proof. Base #1362 on main, where `wreck_pieces()` already supplies holes and board hulks. Retain #2459's outstanding camera evidence as its own acceptance item. Test a debris hex, a kill hulk, a multi-hex hole and a campaign scrap with the same faction pieces. Joint-matched death pieces follow seams and exposed insides on the shared map (`ship_exteriors_plan.md:714`). Keep #2486's one neutral station and the teaching exception. Judge its clear ring beside two factions after Ryan sees the Sunward method. The final mixed-fleet run needs the installed variants, repeat deaths, first-kill cost and peak 4K memory (`ship_exteriors_plan.md:209`). A kit render alone misses player-visible gaps and the cost of accumulated wrecks.

## Phase 3. Board, space and screens

**Order and ownership (6, 8).** The marker and turn owners #2473 and #2470 have landed. Start the HUD policy, its fixtures and the nonbattle text mockups now. Serialize the small `battle.gd` integration with #2494 and #2503's killing-weapon handoff under R498. One HUD owner handles plates, move markers and battle wording. Keep `world_bake.gd` and the halo term with #1502 through its banding check. SKY-C already has Ryan's pick (R512). Stage inputs, preview layout and per-screen tests can advance while that shader work finishes.

**Fastest change with proof.** Reuse the packed-fleet fixture as the acceptance scene for both plates and move hexes. Assert the set of full plates for selection, hover, target, aim and both kill-camera ships. Verify team, hull and shield pips on the rest, zero overlaps among shown plates, and a click through the busiest formation. Exercise the shipyard summary, open drawer, tooltip, Career, Help and modal states separately for the word caps. The battle capture visits six moments (`ui_shots.gd:3`). Drive long dynamic strings and narrow layouts through those other screens as well.

**Sky and exe risk.** Derive stage 1 to 3 and the stable companion from the campaign map once. Feed battle, map and preview consumers the same setting, with a deterministic quick-battle default. Keep the base panorama reusable across stops. If the landmark is baked, include the stage and companion in those bake inputs. If drawn live, pass them as uniforms over the shared bake. Check save/reload and a cold then warm cache, retaining the current eviction and banding checks. Show the Hollow Sun at all three stages with one companion and no second storm. Run the final line contrast check on the brightest and darkest resulting boards on Forward+ and Compatibility. Keep transparent portraits transparent on the common preview stage. Otherwise each screen can pass alone while a player loses the move hex over the new sky (`backlog_path.md:191`, `backlog_path.md:205`, `world_sky.gd:177`).

## Phase 4. Standing lanes and the playtest exe

**Order and ownership (5, 7, 10).** Use #2594's Board definition of Phase 4 as the standing lanes. The Board owns the release decision. Review #256, sweeps #906 and #2251, runner #2340 and cleanup #2379/#2384 can continue across the release. Track individual findings that affect this candidate. Keep cross-family code review and Neon's restored route (R501, R502, R508). Keep the Phase 0 bug smoke separate from Ryan's full playtest (R495). The jobs explicitly held in `backlog_path.md:235` enter the release only on a Board scope change.

**Fastest change with proof.** Make one release checklist keyed to the candidate commit and installed asset hashes. Give each required result an owner and its evidence from Phases 1 to 3. For sound, #2485's selected music already landed through #2517 at `9d03f050`. Exercise those routes in the package. Let #2366 stage the authored takes against the merged weight table now. Hand the selected files to one wiring owner for the battle bed, light-craft and capital engines, and organic, crystal and metal weapon bodies. The first staged row still has three candidates (`wiring_waveh.json:8`), while the updated issue asks for four takes per row. Check distinct takes, real cue selection, engine audibility through a busy volley, and light-to-heavy ordering on the same hit events used for Phase 1.

**Exe risk and exit.** The exporter already checks ship resources and runs two bot battles with fresh reports and zero softlocks. The package check treats missing `music.json` as a note (`main.gd:335`), and bot mode skips the music player. Extend that existing check to open the six faction pairs, boss pair, three map loops and accepted Wave H resources from the candidate package. Record a short normal-route playback across map, battle and boss. Publish the Board's full-playtest build after the bounded checklist, outstanding release fixes and packaged smoke pass on the same candidate. This closes Phase 4 for that build while the standing seats keep operating.

**Recommended next step.** The Board can update #2503's brief now with the nested payload and the fixture assertions, and assign the stage 7 D21_23 proof to follow #2494 and the reader. In the same dispatch round, give #2419 the candidate-pin correction and retire the 21-recipe queue entry before scheduling fleet work.

<details>
<summary>Sources and read ranges at the reviewed commit</summary>

Git blobs supplied the pinned source. The one branch file is the #2498 batch at `3e2bb509`. Each row gives the inspected lines, total line count and first 40 characters of the last line. Quoted strings preserve indentation and trailing spaces.

```text
HANDOFF.md  |  1-27  |  27  |  "2555 and admiral portraits PR 2557 await"
contrib/opus/plans/backlog_path.md  |  1-248  |  248  |  "picked by Ryan; the sky banding check ri"
contrib/opus/plans/layered_effects_plan.md  |  1-100  |  100  |  "  godot/fx/layers/, already in step 5), "
contrib/opus/plans/ship_exteriors_plan.md  |  headings, 80-108, 191-242, 391-433, 500-557, 680-746  |  746  |  "  layered_effects_plan.md section 6."
contrib/opus/plans/playtest_1130_root_causes.md  |  headings, 1-114, 419-493, 523-605  |  605  |  "- Shots were read at reduced size."
contrib/opus/FINDINGS.md  |  474-502 (R484-R512)  |  552  |  "Table moved word for word to `docs/archi"
docs/RULEBOOK.md  |  261-296  |  799  |  "draws meshes at full detail. Set: Ryan, "
docs/playbooks/effects.md  |  93-120  |  176  |  "and checks from outside. The Board makes"
docs/playbooks/ships.md  |  647-665  |  842  |  ""
docs/playbooks/sound.md  |  6-23  |  78  |  "ladder and judges with Ryan's picks. Rya"
tools/recipe/destruct_v2.py  |  5-30, 439-444, 483-500  |  665  |  "    return probs, notes"
tools/recipe/export7.py  |  189-192, 674-683  |  724  |  "print('[export7] written', OUT, flush=Tr"
godot/fx/fx_hull.gd  |  725-726, 803-826, 965  |  2572  |  "\t\t\t\t(lb[\"node\"] as Node3D).transform = ("
godot/fx/fx_layers.gd  |  54-68  |  68  |  "\t\t\t_set[k] = true"
godot/fx/test/fx_kind_registry_check.gd  |  7-32, 37-80, 436-517  |  517  |  "\t\tproblems.append(\"Fixture missed an unr"
contrib/opus/pc/2419/OPUS2419_STEP1b.bat  |  1-37, 54-168  |  169  |  "exit /b 0"
contrib/opus/pc/2460/OPUS2460_REBAKE.bat  |  1-68  |  83  |  "exit /b 0"
tools/blender/build_sheets/clash.py  |  10-12, 728-729, 1074-1076  |  1082  |  "    return res"
tools/recipe/asset_ledger.py  |  2-24  |  438  |  "    sys.exit(1 if led['problems'] else 0"
tools/recipe/asset_ledger_fates.json  |  1-4  |  4  |  "}"
tools/pc/jobs/publish_ship.bat  |  6-28, 92-111, 160  |  269  |  "exit /b 0"
godot/world/blocker_visuals.gd  |  82-99, 198-211, 269, 310, 385  |  404  |  "\tfit_inside(node, centre, HT.hulk_fit_ra"
godot/world/world_living.gd  |  1903-1911  |  2140  |  "\t\tif c != null: m.set_shader_parameter(p"
godot/scenes/battle/test/ship_state_plates_check.gd  |  151-201, 239-248  |  402  |  "\t\tand new_plate.state[\"shield\"] == 0.0, "
godot/ui/battle/ui_shots.gd  |  2-6, 143-173  |  327  |  "\tb._quit_report()"
godot/world/world_sky.gd  |  139-156, 177-205  |  547  |  "\treturn out"
godot/world/world_bake.gd  |  130-135, 793, 908-947  |  1248  |  "\treturn true"
godot/world/test/stop_sky_check.gd  |  62-95, 108-117  |  128  |  "\tquit(1 if fails > 0 else 0)"
godot/audio/sfx.gd  |  993-1002, 1211-1226  |  1262  |  "\tcreate_tween().tween_property(player, \""
contrib/opus/sound/wiring_waveh.json  |  1-19, 866-921  |  932  |  "}"
godot/music/stem_pairs.json  |  1-35, 137-140  |  142  |  "}"
godot/main/main.gd  |  263-268, 314-338  |  1293  |  "\treturn str(v)"
tools/pc/jobs/g2_export.bat  |  55-88  |  113  |  "exit /b 1"
```

The phase names also match the Board's issue bodies for [Phases 1 and 2](https://github.com/rcbailey12/voidsworn/issues/2592) and [Phases 3 and 4](https://github.com/rcbailey12/voidsworn/issues/2594).

</details>

## Not checked

This is a source and dependency review. Installed hulls, PC timing, captures, listening results and the exported player remain unmeasured here. The linked roadmap artifact was unavailable, so phase scope comes from the pinned backlog and the Board's issue bodies. The #2587 and #2588 review outputs were excluded.
