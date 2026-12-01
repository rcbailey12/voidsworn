# The backlog as one path (Nov 30 2026)

Written by the Board on Ryan's ask (Nov 30 2026 14:45 UTC): "make sure everything in our backlog is cohesive and comprehensive
... not duplicating or diverging work but it follows one clear path". Every open issue and pull request is placed here, once,
under the plan that owns it. A new job is added here when it is filed. Plans win for the how; this page is the order.

Ryan's Nov 30 playtest notes (24 notes, R490) are folded in below, not kept as a separate list (Ryan, 19:41 UTC: "let's tie
everything together and keep it moving cohesively together"). Each line names its root cause (RC1 to RC12) from
contrib/opus/plans/playtest_1130_root_causes.md, the shared kit or file it shares with planned work, and what it replaces.
Fix round 1 (Nov 30 20:45 UTC) folds in the Astra and Neon reviews, R494 (one neutral station) and the jobs filed since
(2483 to 2486). Round 2 (22:15 UTC) adds R495 to R499, the owner table of R498 (section 0a), the Astra review (PR 2497) and
the Muse review (PR 2500). Outside reviews go on the target PR under R499. Neon returned to the review lane under R508.
The Dec 1 update uses main 754dab62, the [Muse review](../../muse/reviews/roadmap_phases_1to4_1201.md)
and the [Neon review at d35dea76](https://github.com/rcbailey12/voidsworn/blob/d35dea768915ce612b05f3fc4ac73a2872248e9e/contrib/neon/reviews/roadmap_phases_1to4_1201.md).

## 0. Now: the playtest exe (R484, R319)

Ryan asked for the exe at 16:32 UTC Nov 30: it builds from main bb6eda9f. 2357 and 2444 follow in a later exe.
R495 (Ryan, 21:20 UTC; FINDINGS 1d904d60), narrowed by R515 (Ryan, Dec 1 2026): the next full playtest exe is built after
roadmap phases 0 to 3 land plus every finite content job (Ryan 21:03 UTC: "anything that wasn't standing lanes (e.g.
sounds, portraits)"): 2366 engine loops and the Wave H redo wired, 2484 admiral portraits in game (2485 music merged Dec 1);
only the true standing lanes (reviews, runner fixes, clean-ups) keep running after it and are not a gate (Muse review 2587 finding 1). Until then
Ryan judges by pictures and pick sheets. A short bug-only smoke exe may follow phase 0 (the unblockers below).

Rulings since the playtest (FINDINGS on main):
- R494: one neutral station for the whole game, not one per faction (2486, section 2).
- R495 and R515: next full playtest after roadmap phases 0 to 3 plus finite content (sound 2366, portraits 2484); a bug-only smoke exe may follow phase 0.
- R496: a class ladder inside the R491 size curve: each class at least 15 percent bigger than the one below, the top tier
  about 1.45 to 1.6 times a battleship, carriers between cruiser and battleship (PR 2481, size_law_check).
- R497: every top-tier ship (Super-dreadnought, Dreadnought, Battle-barge, Bio-titan, Ark, Tomb-ark) takes two hexes in the
  rules and is drawn exactly two hexes long: issue 2501, its own PR on PR 2481, in phase 0, before the smoke exe. Agreed
  work is committed in one pass, not parked.
- R498: one owner per area, nothing on work about to go, fix at the shared source, hot files merge in a set order (0a).
- R499: the damage foundation is phase 1 item 1 (the game reads the v2 damage labels, a Codex job of 2 to 3 runs, then the
  11.6 proof on D21_23), before deaths and wrecks; Wave 1 pilots keep publishing and re-export once it passes. Outside
  reviews go on the PR as comments, no review-record PRs (RULEBOOK 2.10, REVIEW_PROTOCOL section 5). PR 1725 is closed;
  1412's Picket and Cordon rebuild in phase 2 reuses the approved H7 v3 sheet and the H8 sheet from branch opus/issue-1412.

| Item | What | State |
|---|---|---|
| 2336 / PR 2357 | Battle frame spikes (volley raycasts, trail rebuilds, projectile pooling) | Merged at 2af92a1de. Follow-up 2521 proved quit during a held sky read in PR 2597. |
| 2438 / PR 2444 | Glasswright death front ring dropped (step 0c) | Merged. The separate hard lower edge belongs to 2455. |
| 1502 | Sky banding | running |
| 2439 | publish_ship repeated "pin ok" fix (unblocks the Directorate and Eclipse paint publishes) | merged 9adc6c7e; publishes wait for a quiet GPU |

**Playtest unblockers.** PRs 2470, 2473, 2481 (including 2462's placement fix), 2502 and 2508 (issue 2501)
landed. Use these final sizes for pictures. PRs 2357, 2489, 2467 and 2446 also landed. Pending installed look
checks still need pictures. The 2494 cold-start trace and the 2461 weapon proof are separate gates.

| Item | Root cause, shared place | Joins or replaces |
|---|---|---|
| 2463 / PR 2470 | RC11: one "can this ship still act" answer in rules for auto end, HUD, the sim bot (sim_bot.gd:81) and the live enemy (rules.gd:8234 aiAbilities and its aim phase), each keeping its own tactics, manual activation kept; modal_focus.gd layer order plus one overlay-stack test | Merged in 2470, with the post-fire oracle in 2537 |
| 2464 / PR 2473 | RC9, RC10: ghost as a shaded copy (render/plan_ghost.gd); one marker law in render/line_style.gd (width floor, screen-pixel ceiling, colour roles) for the drop-line, drop dot, rings and broken hex; terrain words in one table | Merged in 2473; owns the terrain words and the table dedup (B3 only caps them later); PC capture at camera 170 still due |
| 2465 / PR 2489 | RC12, R493: one weapon weight table in godot/fx/weapon_weight.gd (weapon damage, shots, kind, role, times hit tier graze, solid, heavy, kill), used by audio/sfx.gd, with fx/fx_weapons.gd due in 2461; WEIGHT_BY_ID, the HIT_PX, MUZ_PX, LADDER_PX and GUN_K ladders and sfx.gd's hit_heavy choice retire into it; Corona arc against Lance array is the first proof (same hull and target, graze to kill, both playback paths); 2465 also owns the hit-tier producer in battle hit resolution; per-shot weight kept apart from salvo weight; effect-size composition per the map's RC5 | Merged in 2489. 2461 consumes the table on the visual side. 2366 supplies the faction and small-craft engines and their takes. Check engine routing under voice pressure. |
| 2471 / PR 2481 | RC5, R491, R496: one size law in render/hull_table.gd (HT.drawn, drawn_length, craft_length; length_for kept for manifest checks), every former SHIP_K caller moved, rest pose | Merged. Check the installed capital pair, station approach, wrecks and unchanged facings at final size. 2502 and 2508 also landed. |
| 2466 / PR 2494 | Log errors and the first battle hitch | Run the Forward+ cold-load trace on the post-2357 candidate before 2494 releases fx_hull.gd to 2503. It uses the layer shader warm-up of layered effects step 0b and parked 1542, plus the first sky and bake compile; no third warm-up |
| 2458 / PR 2482 | Tests and PC jobs out of the player's user folder | 2340 runner lane. Rebase after shared runner changes, then verify isolation through post-agent checks, failure handling and paid-run spend accounting on a real run. |
| 2459 / PR 2462 | RC6: one station or hulk per hole | Landed inside 2481; under R498 rule 2 its new debris_scatter draws from the wreck kit already loaded (world_living.gd:1903) or waits for the 1362 loose pieces, never a third scatter path; destruction owner (0a) |
| 2460 / PR 2467 | RC7: STRUT and DRESS fit checks, sweep of all 41 build sheets | Merged in 2467. Check E11 feather penetration, DRESS contact sampling, STRUT bounds, CROSS and thruster winding before the affected faction pass. 2460's fit fixes travel with the kit under R511. |
| 2565 / PR 2580 and 2545 | Two-hex targeting and turn end, capsule joins | Fixes use the final two-hex sizes. Hand the box and ring checks to Phase 3. Mixed terrain, Breakthrough exits and AI path scoring need their own rules or AI work. |
| 1362, loose debris | After the 2462 placement fix | Shared loose wreckage for holes, debris hexes, kill hulks and map scraps. Section 2 keeps joint-matched debris with its later owner. |

## 0a. Who owns what (R498, Ryan Nov 30 2026 21:56 UTC)

Copied from the Board's lane table (board/lanes_1130/who_owns_what.md, Nov 30); this section is now the live copy and the
Board updates it here when an owner merges.

Ryan, Nov 30 21:56 and 21:57 UTC: align every ship build and change with the roadmap; "same with external material work, interior work, destruction, effects, everything. tie it together cohesively and clearly so we're not overwriting work, causing conflicts".

### The four rules
1. **One owner per area.** Each area below has one owning job. Another job that needs a change there asks the owner, or bases on the owner's PR (Base line). It never edits the same files in parallel.
2. **Nothing on work that is about to go.** No fix, rebake or polish on a hull, effect or system the roadmap replaces soon. The fix goes in the shared kit, table or source, so the replacement inherits it.
3. **Fix at the shared source.** Kits, paint stacks, the weight table, the size law, the line law. Never one ship or one screen.
4. **Hot files merge in a set order.** When several PRs touch the same file, they merge in the order below. Each later PR takes main after the one before lands (standing OK), and gets a fresh review only if the merge changed its own lines.

### Areas and owners
| Area | Owner now | Next in line | Holds |
|---|---|---|---|
| Ship shapes, kits and build sheets | 2467 fit checks and 2446 Sunward detail pilot landed | 2483 builds Bastion and Hearth on that kit. 2602 collects the per-faction recipes | Hold outgoing Chorus, H7/H8/H9, V17/V18 and Eclipse battleship hulls for 1291, 1412/2094, 2483 and 1423 |
| Exterior paint and materials | 2569 contrast pilots on merged 2432 and 2447 | Per-detail leads use Ryan's picked layout | One editor per faction stack or kit file |
| Interiors | 1152 waits for the Phase 2 rebuilds | Preserve current insides and cut faces in the exterior pass | Keep the separate interior split after the rebuilds |
| Destruction | 2494 cold-load trace, then 2503 v2 reader | 11.6 D21_23 proof, then deaths and joint-matched wrecks | 1362's loose kit debris can use the landed 2462 placement |
| Effects | 2419 pilot wiring and death layers, 2436 weapon waves | 2533 supplies the authored pilot assets | See section 1 and the hot-file order |
| Sound and weight | 2465 / PR 2489 shared weight table landed | 2366 audio wiring and 2461 visuals consume that table | Coordinate curve changes through its owner |
| Board footprint and markers | 2565 two-hex fixes, then 2545 capsule joins on the landed size and marker laws | Phase 3 battle plates and move hexes | Phase 3 takes battle.gd after its current owners |
| Station | 2486 owns the neutral station kit | Station effects in step 6 | Build after Ryan sees the 2446 approach (R494) |
| Outside review | 256 outside checks, 906 Artoo sweeps, 2251 Neon (R508) | Post reviews on the target PR (R499) | The Board confirms delivery before retiring a duplicate review PR |
| PC runner | 2340 (2474 and the R505 janitor in 2566 landed) | 2581 / PR 2584 capture fail-fast, 2572 review delivery, 2589 deep cleanup, then 2458 / PR 2482 isolation on their common base | Check post-agent writes and spend accounting on a real isolated run |
| Grade and clean-up | 2379 colour-grade path, 2384 clean-up closed in 2454 | Test the grade after the Phase 3 sky | Freeze the grade during 2569 judging |
| Music | 2485 delivered the scores in 2517 | 2366 uses the installed score for the listening check | Music follow-ups share the audio handoff in section 4 |
| Portraits | 2484 owns the paintings and save lookup | Phase 3 preview check | Preserve existing captain assignments |

### Merge order for the hot files

- **godot/scenes/battle/battle.gd** starts from merged 2470, 2473, 2462 via 2481, 2502, 2508, 2357 and 2489.
  Clear 2494 and 2565, then 2461's reservation if its rebased diff touches battle.gd, before Phase 3 plates.
- **godot/render/ship_view.gd and board.gd** take the landed size and squadron work, then the two-hex follow-ups.
- **godot/fx/fx_hull.gd and fx_ship.gd** follow 2357, then 2494, 2503, then 2419 layer wiring where it shares these files.
  In **fx_death.gd**, take the foundation handoff before the step 4 faction integrations.
- **godot/fx/fx_weapons.gd** follows 2502, 2357, then 2461 on 2489's shared weight curve.
  Settle any band correction with the weight owner before tuning that first wave. Take each later step 5
  weapon-wave PR in turn on the preceding merged head. Coordinate the Chorus debris change with that file's owner.
- **Sunward kit** follows 2467, 2446, then 2483. **Paint stacks** follow 2432, 2447, then 2569. The same faction's
  stack.py and parts.py each have one editor at a time.
- godot_checks.txt is an add-a-line list. Standing lanes hand shared-file changes to the active phase owner.
  The Board gives an unlocking proof (cold trace, paired timing, installed contrast pick) priority over bulk bakes
  and background captures. Frame timing gets the GPU solo. Use the R505 disk headroom and R293 slot weights.

### How a new job enters
Its brief names its area and owner from this table, its Base line, and which hulls or systems it touches. The Board checks the table before queuing, and updates it when an owner merges.

### Pictures at the final sizes

Use the installed 2481 and 2508 sizes for look-bench shots, wreck fields and battle effects. Keep the 2357 timing
receipt separate from its camera 170 and 26 look evidence.

## 1. Effects: contrib/opus/plans/layered_effects_plan.md (track 1 of PROGRAM.md)

**Damage foundation first for deaths and wrecks (R499).** 2357 merged. Run 2494's cold Forward+ trace and land
2494, then 2503 on the released fx_hull.gd. Reuse the existing v2 exporter and killing-weapon handoff. Prove the
v2 reader and v1 fallback on the wounded Eclipse D21_23 in ship plan 11.6. That ship proof unlocks step 4 deaths
and the faction wreck work. The weapon waves have their own prerequisites.

1. **Pilot art and checks (2419, 2533).** Step 0b's fixes and four-shader warm-up (2445) and step 0c's ring drop
   (2444) landed. 2455's edge is separate. PR 2543 supplies the Sunward death, Glasswright death and heavy-hit
   assets. Bake the full-resolution layers, wire them into the game and extend fx_kind_registry_check.gd to test
   the actual bound atlas or mesh for each visible layer. A smoke proof or kind ID alone cannot pass R492.
2. **Steps 1 to 3.** On the authored switch-on candidate with 2481 and 2501 / PR 2508 at final size, run the same
   commit off and all. Check timing, flash and the installed real-hull clips at 170 and 26. Earlier runs are
   diagnostic. Repeat timing and flash after a 2503 change to the candidate. Step 3 enables only effects whose
   authored layers and registry, look and performance checks pass. The other families keep their current path.
3. **Step 4, all six deaths.** Start Chorus with CH-DEATH-C (R506). The lead uses 2596 prep, updates the two
   deaths_and_hits.md recipe passages, and ties the death and wound palettes to the same organic recipe. Show
   torn crimson-umber tissue, bone and yellow-green ichor on hits and deaths, including debris, thorns and ticks.
   Assets can be made beside 2503. Game-side breakup waits for the D21_23 proof. Include Sunward and Glasswright.
4. **Step 5, weapons (2436).** PR 2461 takes 2357's pooled trails and 2489's weapon_weight.gd. Retire the stand-in
   and local weight list, move the videos to the relay and show one weapon on one shield at graze and heavy from
   actual results. Size muzzle, trail and impact from the shared curve. Keep the drawn torpedo accent at
   min(pulse, 1.12) in the R503 casemate (R504). Enable each proven family on its own checks. Steps 4 and 5 can
   proceed side by side. Step 6 stays with 2419 for small craft, then the installed neutral station from 2486.

## 2. Ships: contrib/opus/plans/ship_exteriors_plan.md (track 2)

1778 tracks the six factions. The detailed roster and checks are in ship_exteriors_plan.md sections 4, 11.6 and 13.

- **Wave 0, prepare sources.** Run the read-only PC inventory against the installed build and manifest. Retain 2392
  (Chorus fallback), 2425 (diet cut caps) and 2302 (BC7). PR 2467 supplies STRUT and DRESS. Verify the remaining
  penetration, thruster winding and contact cases before the affected faction bake. Independent sheet prep can proceed.
- **Wave 1, prove contrast in game (2569, R509).** Keep the 2408/2409 stack picks and the merged 2432 slit and
  2447 pearl fixes. Prepare any applicable 2411/1684 diet before its pilot. Compare today, A and B on one named
  pilot per faction, in the installed game at camera 170, 26 and a tight close-up. Ryan judges the large masses,
  bow and faction colour at 170 and close detail equally. The Sunward 2446 pilot stands. These contrast picks
  precede detail rollout past Sunward. B20_11 is a temporary Chorus comparison while 1291 builds its replacements.
- **Wave 2, finish the kit and rebuilds.** Work in each picked layout. Prepare 1681's H4_11, the 1684 Hullbreaker
  and 2411 Glasswright diets and the required articulated mounts on V16_37 and D20_23. Issue 2483 is at run 4
  build-sheet review for Bastion Hammer V17_37 and Hearth V18_51. After sheet acceptance build both on the 2446
  kit in the picked Sunward finish. Hearth keeps shape D, the G armoured radiator cowl in the family's fin style,
  and its turret and flak mounts (R507, R510). Directorate uses 1412's approved H7/H8 sheets
  and 2094's H9, Chorus uses 1291, Eclipse waits for 1423 on its battleship. Hold the affected roster for its
  replacements. No production repaint goes on the outgoing hulls.
- **Wave 3 stays held.** 1943's three torpedo bodies wait for 1988. Other work proceeds.
- **Wave 4, one rebake per faction (R511).** At kit landing, compare 2602's recipe with the installed ledger.
  Include the 2569 pick, per-detail kit, 2460 fit fixes, mounts and diet, ready rebuilds, and 2503's proven damage labels.
  Export 1908's lossless normal and ORM maps from their source at the hull's length band. Publish once with readback,
  verify both views and measure peak memory and timing. R499 pilot publishes may re-export later joint metadata
  at stage 7 without repainting. The separate 21-ship 2460 launcher is retired.
- **Wave 5, joint-matched wrecks.** After 2503 and the seam and cut-face agents, 1362 takes the same joint map for
  wreck and death pieces. Its loose-scatter work already has its own Phase 0 slot after 2462.
- **Neutral station (2486, R494).** After Ryan sees 2446's installed detail method, use the independent station kit
  on every station map and the campaign, at the 2481 size and with a clear ring. O1_37 keeps its teaching exception.

## 3. The board, space and screens (tracks 3 and 4 of PROGRAM.md; playtest picks of Nov 30)

**Preconditions.** Use the landed size law (2481), squadrons (2502) and exact two-hex length (2501 / PR 2508)
for ships, stations, wrecks, craft and captures. Mockups supply the text roles and caps for the battle HUD before
its implementation. The shared-file order is in 0a.

1. **Space look first (RC3 and RC4, R512).** Build SKY-C on 1502's sky-banding fix with the same shader and bake
   owners. Every battle has a distant Hollow Sun that changes with campaign stages 1, 2 and 3, paired with one
   other distant feature per map. Preserve the tactical nebula and storm without a second sky layer of either.

   Use the approved stage/pair and star finish from 2535 when available. Its r3 sheet refines the chosen direction.

   - Read the campaign run's `sector` through battle_api.world_info() on launch and restore. Default a missing
     stage to 1 and let the bench exercise all three. Pass the clamped stage through world.build. In world_sky.gd
     bind the stage-selected texture from 2595 to the Hollow Sun sampler (proposed name `hollow_sun_plate`).
     The original map seed determines the companion. Keep sky placement, key light and reflections consistent on
     dead-star boards and the finale. Count one Hollow Sun on the battle board, map and podium in their own views.
   - Replace map3d_shaders.gd's shader-string substitutions with uniforms. Resolve the map shell, dead SKY entry
     and unused sky() together so the map draws one star field. Compare the bake, star layers and map separately.
     Prove progression with a three-stage in-game strip, a paired feature per map, a banding check and a cold
     first battle in both renderers. Extend 2494's existing startup warm-up to the new sky and bake. Replay the
     accepted 2569 pilot and effects views at the same cameras to check that the new sky preserves their contrast.
   - Size world_bake.gd's disk cache from the measured cold and warm working set above today's 500 MiB. Publish
     the ceiling in MiB with the result. Pin active textures while evicting least-recently-used entries. Exercise a
     failed BC7 encode, an edited source tile and a scene change under eviction. Repeat Wave 4's memory and frame
     measurements with this sky and cache.
   - Use the shared battle AgX light and reflections for the previews. Capture the gantry with its ship and the
     podium with its single Sun, then check fleet portraits, ledger, debrief and killmail individually for the
     correct ship, framing and lighting. Compare the painted admiral at its actual UI size. Issue 2484 / PR 2557
     can deliver the 24 named portraits ahead of this pass once old saves keep their captain assignments.
2. **Battle readability (RC1, B1/B2).** After the sky and the battle.gd handoff in 0a, use full plates only for
   selected, hovered, targeted and aimed ships. Keep attacker and victim plates in the kill cam. Others get a small
   team marker with hull and shield pips. Keep stunned, crippled and spent states readable. Test two-hex ships
   along their bow-stern axis and wings clustered at a carrier. Markers must stay distinct and the intended ship
   must receive the click in a 12-ship fight. Remove the edge rail and leader lines. Update the plate check with
   RULEBOOK 9.4's "no overlaps among the plates shown". Take the battle HUD text in this job.
   Check every line_style.gd role once against the final darkest and brightest boards in Forward+ and Compatibility,
   including the footprint at far zoom, the drop dot at low pitch, and the line on a lifted or sliding hull.
3. **Text audit (RC2, B3).** Start from Ryan's picked mockups and put each role's numeric word cap in orders_kit.gd.
   Extend the ui_shots coverage to the campaign map, sector intro, Progression, Lineage, Career, Help and modal states.
   Check the shipyard list, closed summary, open spec drawer and tooltip separately. Exercise the worst dynamic
   strings, report overflow by screen and role, and move repeated key help to Help or a first-use tip. Have the
   terrain-word owner fix the plural Hollow Sun blocker and missing moon/comet entries. Later screens including
   1454, 1885 and 1453 inherit the caps. Compare the screenshots against the finished sky and picked mockups.

## 4. Standing lanes (no end date; not a playtest gate, R515)

Review and runner ownership is in 0a. Neon is active under R508. 2572 verifies review comments reach their target.
The 2340 lane checks the R505 cleanup receipt against the 400 GB target and reconciles the R513 prep outputs after
the temporary R514 burn window. Check that the seat and handoff pages point to the current lanes at Board swap.
2379 checks the grade path on the final sky outside 2569 judging.

**Finite sound work, 2366.** Wave H builds on landed 2489. PR 2598 staged the batch. Neon screened it and Ryan
recorded his choices in contrib/opus/sound/waveh_picks_ryan_1201.json (2615). Use those choices for wiring and
the 2611 rerolls. Issue 2612 stages remaining Wave I cues. Match the approved Chorus and Glasswright sounds to
the step 4 visuals. Keep paid generation, ear review, Ryan's picks and in-game wiring distinct.

- Wire the picked battle bed, six faction engines and light-craft loops, then check voice priority under fire.
  Count mastered keepers for frequent combat, order and UI cues against the four-take floor. Top up short rows
  after ear review. Trace cue references, synth fallbacks and preloads, legacy variants and the packed files
  before retiring replaced material. Check map jumps,
  gravity and nebula beds, combat, orders and UI. 2612 lists silent events for follow-up.
- The 2465 weight owner and 2366 wiring owner check the empty band 4 and heavy broadsides beside light lasers,
  per-shot force versus salvo envelope, and recorded metal, organic, crystal and obsidian bodies. Prove the same
  curve in 2461's first visual wave and the mix. A change to its band edges needs shared before/after evidence.
- 2485's scores are on main. Check gun, engine and music bus priority together in the installed mix. Review the
  battle-to-sting level change, stem sync, faction-select track and credits, shadowed legacy tracks, and all 17
  new tracks in the Windows export. Track any music repair separately from Wave H's selected takes.

For the Windows build, check that the installed stems and portraits resolve, hull maps are lossless at source,
and debug atlas proofs and retired synth banks stay out of the package. Verify coverage for the ghost, squadron
and two-hex probes. Exercise a cold graveyard hulk separately from a burning wreck.

## 5. Reviews of the plans (Ryan, Nov 30 14:26 UTC)

2441 (Astra); 2442 (Muse, merged in PR 2450) and 2443 (Neon) are folded in and closed. Reviews of PR 2472 itself: Astra
(issue 2475, PR 2497) and Muse (issue 2478, PR 2500) folded into round 2; under R499 later reviews are PR comments only.

## 6. Held for after the playtest or for Ryan

1454 (key rebinding, colourblind mode, rules reference), 1508 (release prep), 1510 (ability spread after rebuilds), 1652
(event chains), 1940 (difficulty dial) and 1941 (faction economy) wait on Ryan's call after the playtest.

The consistency audit (PR 2367) routes colour grade to 2379, sound to 2366, and idle motion to exteriors Wave 4
(R474). The 2484 portrait delivery and its preview check are in section 3.

## 7. Closed or merged in this pass (Nov 30 2026, 14:50 UTC; checked against GitHub after the calls)

2388 (Astra review delivered, PR 2399), 2414 (Muse review delivered, PR 2420), 2329 and 2443 (Neon reviews delivered and
folded in), 2418 (decided by R487; record in PR 2421), 2365 (research delivered, PR 2371), 2415 (the paint pilots were
picked by Ryan; the sky banding check rides 1502), 1664 (local tools trial, overtaken by the T3 and Codex lane setup).
