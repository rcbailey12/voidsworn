# The backlog as one path (Nov 30 2026)

Written by the Board on Ryan's ask (Nov 30 2026 14:45 UTC): "make sure everything in our backlog is cohesive and comprehensive
... not duplicating or diverging work but it follows one clear path". Every open issue and pull request is placed here, once,
under the plan that owns it. A new job is added here when it is filed. Plans win for the how; this page is the order.

Ryan's Nov 30 playtest notes (24 notes, R490) are folded in below, not kept as a separate list (Ryan, 19:41 UTC: "let's tie
everything together and keep it moving cohesively together"). Each line names its root cause (RC1 to RC12) from
contrib/opus/plans/playtest_1130_root_causes.md, the shared kit or file it shares with planned work, and what it replaces.
Fix round 1 (Nov 30 20:45 UTC) folds in the Astra and Neon reviews, R494 (one neutral station) and the jobs filed since
(2483 to 2486). Round 2 (22:15 UTC) adds R495 to R499, the owner table of R498 (section 0a), the Astra review (PR 2497) and
the Muse review (PR 2500). Reviews from here are Astra plus Muse, posted as PR comments (R499); Neon is out (Ryan, Nov 30).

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
| 2336 / PR 2357 | Battle frame spikes (volley raycasts, trail rebuilds, projectile pooling) | HOLD on Codex runs (Ryan 15:39 UTC); Opus diagnosis 7cfdb97d in review, then the Windows quit check |
| 2438 / PR 2444 | Death front ring: none on Glasswrights, clean lower edge | green; PC ring proof running |
| 1502 | Sky banding | running |
| 2439 | publish_ship repeated "pin ok" fix (unblocks the Directorate and Eclipse paint publishes) | merged 9adc6c7e; publishes wait for a quiet GPU |

**Playtest unblockers (fixes, no taste; each reviewed by Astra and Muse against the root cause map).** Merge order where
they share files is the hot-file order in section 0a; in short PR 2470, PR 2473 (2464), PR 2462, PR 2481 (2471), 2502, 2501. 2470, 2473 and 2481 all edit
scenes/battle/battle.gd; 2473 and 2481 both touch the drop-line in render/ship_view.gd and the plan ghost; 2462 and 2481 both
place stations. PR 2481 and 2501 land before section 3's battle job and before layered effects step 1's final baseline, so shots and
baselines are taken once at the final sizes (2501 changes the Pyre-Barge's drawn length, and the Pyre-Barge is in the
20-ship scene gate). Earlier runs are diagnostics only; bakes do not wait. Weight table: PR 2357 may land first; PR 2489 (2465) lands weapon_weight.gd with the sound
side; only PR 2461 waits on the table, then swaps its weight_standin.gd for it and retires WEIGHT_BY_ID (fx_weapons.gd:46).

| Item | Root cause, shared place | Joins or replaces |
|---|---|---|
| 2463 / PR 2470 | RC11: one "can this ship still act" answer in rules for auto end, HUD, the sim bot (sim_bot.gd:81) and the live enemy (rules.gd:8234 aiAbilities and its aim phase), each keeping its own tactics, manual activation kept; modal_focus.gd layer order plus one overlay-stack test | widening asked 19:37 UTC |
| 2464 / PR 2473 | RC9, RC10: ghost as a shaded copy (render/plan_ghost.gd); one marker law in render/line_style.gd (width floor, screen-pixel ceiling, colour roles) for the drop-line, drop dot, rings and broken hex; terrain words in one table | widened and done at 3eb4c8ff; owns the terrain words and the table dedup (B3 only caps them later); PC capture at camera 170 still due |
| 2465 / PR 2489 | RC12, R493: one weapon weight table in godot/fx/weapon_weight.gd (weapon damage, shots, kind, role, times hit tier graze, solid, heavy, kill), read by audio/sfx.gd and fx/fx_weapons.gd; WEIGHT_BY_ID, the HIT_PX, MUZ_PX, LADDER_PX and GUN_K ladders and sfx.gd's hit_heavy choice retire into it; Corona arc against Lance array is the first proof (same hull and target, graze to kill, both playback paths); 2465 also owns the hit-tier producer in battle hit resolution; per-shot weight kept apart from salvo weight; effect-size composition per the map's RC5 | PR 2489 levels every take to one target, the approach R493 replaced: issue body to the curve, then round 2 before review. Engines: trace the silence first, then a priority the global voice limit never steals (per bus). The six faction engine loops, four takes each, are authored by Wave H (2366), not 2465 |
| 2471 / PR 2481 | RC5, R491, R496: one size law in render/hull_table.gd (HT.drawn, drawn_length, craft_length; length_for kept for manifest checks), every former SHIP_K caller moved, rest pose | review checks its caller list against the map's RC5 list; acceptance adds a capital pair, a station approach, board wrecks (HULK_SCALE) and unchanged positions and facings. 2502 (squadrons) and 2501 (R497 two-hex top tier) follow on it |
| 2466 / PR 2494 | Log errors and the first battle hitch | rebased on PR 2357 with a fresh hitch measure; uses the layer shader warm-up of layered effects step 0b and parked 1542, plus the first sky and bake compile; no third warm-up |
| 2458 / PR 2482 | Tests and PC jobs out of the player's user folder | part of the 2340 runner lane (same PC harness) |
| 2459 / PR 2462 | RC6: one station or hulk per hole | keep its one-piece fix; under R498 rule 2 its new debris_scatter draws from the wreck kit already loaded (world_living.gd:1903) or waits for the 1362 loose pieces, never a third scatter path; destruction owner (0a) |
| 2460 / PR 2467 | RC7: STRUT and DRESS fit checks, sweep of all 41 build sheets | widened at d813abe5 but NOT done: review reproduced E11 same-row feather intersections, wrong thruster roll on Chorus and H10, and two ways a detached part passes DRESS (Astra comment 7290907421, Neon, Artoo). Next head fixes those, adds a penetration test (designed contacts allowed), runs STRUT and DRESS on every sheet and named variant (report-only on untouched sheets) and targeted regression checks; its rebake, trimmed to 21 hulls that stay (R498), waits for that head |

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
| Ship shapes, kits and build sheets | 2467 (struts and dressing, 21-recipe rebake) | 2446 Sunward per-detail kit bases on 2467 (both touch the Sunward kit); Sunward torpedo tubes and radiator fix go into 2446, not a new job | No rebake of Chorus C10 to C14 (rebuild 1291), Directorate H7/H8/H9E (1412, 2094), Sunward V17/V18 (2483), Eclipse battleship (1423) |
| Exterior paint and materials | 2432 (shared paint stack) | 2447 Glasswright stack, then the Wave 1 publishes and pilots on the PC | Paint only on hulls that stay; the new builds take paint at build time |
| Interiors | Nobody: interior split waits (issue 1152) | After Phase 2 rebuilds | No interior work on any hull until its new build lands |
| Destruction: damage foundation | 2503 (v2 damage labels; starts after 2357 and 2494) | 11.6 proof on D21_23, then Phase 1 deaths and Phase 2 wrecks | |
| Destruction: wrecks and hulks | 2462 (one piece per blocked area) | Phase 2 "wrecks from the ships' own parts" bases on 2462 | Death and hit looks belong to effects, below |
| Effects: weapons, hits, deaths | 2357 (frame speed, fx core) | 2494 (rebased on 2357); 2461 weapon layers from Blender bakes (after 2357 and the weight table), then 2419 death layers | No new code-drawn effect (R492); anything replaced by a bake is not polished |
| Sound and the weight scale | 2489 (issue 2465, sound side of the weight table) | 2357, then 2461 takes the effect side of the same table; Sound Wave H after | One table sets both (R493) |
| Board size, footprint, squadrons | 2481 (size ladder) | 2502 squadrons (built on 2481), then 2501 two-hex ships as its own PR on 2481, before the smoke exe | |
| Board markers and turn flow | 2470 (turn end), 2473 (ghost, line law) | Phase 3 name plates and move hexes after both | |
| Station | 2486 (one neutral station), after Ryan sees 2446 | | No per-faction station work (R494) |
| PC runner and tools | 2474 (2340), 2482 (2458) | 2340 run 5 | |

### Merge order for the hot files
- **godot/scenes/battle/battle.gd** (in 6 PRs): 2470, 2473, 2462, 2481, 2502, 2501, 2357, 2494, 2489, then 2461.
- **godot/render/ship_view.gd**: 2473, 2481, 2502, 2357.
- **godot/fx/fx_hull.gd and fx_ship.gd**: 2357, then 2494 rebased on it with a fresh hitch measure, then 2503 (damage foundation).
- **godot/fx/fx_weapons.gd**: 2502, 2357, then 2461 (2461 retires the old weight list).
- **godot/render/board.gd**: 2462, then 2481 and 2502.
- **Sunward kit (tools/blender/kits/voidsworn/parts.py)**: 2467, then 2446.
- **Shared paint stack**: 2432, then 2447.
- godot_checks.txt is an add-a-line list: conflicts there are mechanical and don't need a new review.

### How a new job enters
Its brief names its area and owner from this table, its Base line, and which hulls or systems it touches. The Board checks the table before queuing, and updates it when an owner merges.

### Pictures wait for the sizes
Board pictures (look bench, wreck fields, effect captures in battle) are taken after 2481 is on main, or on a combined head of 2481 plus the PR. Top-tier ship pictures wait for 2501. Bakes themselves can run; only the in-battle captures wait.

### Checked against the Duet work check (Nov 30, main 61419341)
Agrees on the two real clashes (2357 with 2494, 2467 with 2446) and the order above. Taken from it: 2357 before 2494; pictures after 2481; 2461 moves its 46 videos to the relay before merge; 2472 must merge with R494 to R498 folded in and HANDOFF section 0 rewritten. Waiting on Ryan through the coordinator: damage foundation as Phase 1 item 1, reviews as PR comments only, closing 1725.

## 1. Effects: contrib/opus/plans/layered_effects_plan.md (track 1 of PROGRAM.md)

In order: step 0b layer fixes and 0c ring (2438), then step 1 paired PC run, step 3 switch-on, then deaths per faction
(step 4) and weapons (2436, step 5) side by side, then small craft (step 6). 2419 is the tracker; 2365 / PR 2371 (Muse
research) is input. 2436 is PR 2461 (weapons wave 1): held under R492; reworked to authored atlases at fb1865cd, waiting
on the PC bake pictures. It swaps its weight_standin.gd for 2465's weapon_weight.gd once PR 2489 lands it, after PR 2357, and moves its 46 videos to
the relay before merge. Order rule: 2436 builds on main after PR 2357 merges, because both change weapon trails and pooling in
fx_weapons.gd; the trail layer extends 2357's pooled trails, never a second trail path. Parked: 1542 (title shader warm-up);
the layer shaders get their own warm-up in fx.gd under step 0b.
- **Authored effects (RC8, playtest b2-5, b2-9; Ryan 19:49 UTC: "literally just a green ball/blob with no detail,
  texture, anything ... code-based"):** most hits, deaths, weapons and trails are shader-math sprites (fx_shaders.gd SPRITE,
  38 shipped kinds, one textured, plus the engine plume and idle motion), and the six layer shaders in fx/layers/ sample
  no textures. Switch-on rule (R492): steps 1 and 3 turn on nothing for the player until each layer samples its authored
  atlas; until then the layers stay behind VS_LAYER_SPLIT for tests and look benches. Pilot atlases first (Sunward death,
  Glasswright death, one heavy hit); step 1's final run waits for both PR 2481 and 2501 (the Pyre-Barge in the 20-ship scene gate changes length in 2501;
  earlier runs are diagnostics only, bakes do not wait) and runs on the switch-on candidate with off and `all` timing, flash
  counter and look checks. Hit severity reaches every layer from the real hit result, never a constant (PR 2461's shield
  layer hard-codes 1.0); the 2461 hold lifts after one weapon is shown on a shield at two severities. Steps 4 (deaths),
  5 (weapons) and 6 (craft, stations) are gated, not just noted: every layer they ship draws from a baked sim flipbook or a
  Blender piece per faction (as the death and weapon gas atlases already do), checked by fx_kind_registry_check.gd per
  visible layer, including shield and engine visuals outside res://fx (the RCS quad, ship_view.gd:2411); shield shells and
  beam ribbons are named exemptions that still sample an authored flow or noise texture. Step 4 waits for the damage
  foundation (R499, phase 1 item 1). Chorus go first as B7
  (2 or 3 flesh options for Ryan), then a Chorus `death` palette in fx/faction_looks.json beside the existing `wound`, and
  one organic recipe replacing the 18 scattered `faction == "chorus"` branches; Chorus tissue goes through the debris layer
  with the organ colour (fx_weapons.gd _throw_debris tints it lime today); step 4 covers all six factions' deaths, Sunward
  and Glasswright included; deaths_and_hits.md lines 215 and 289 rewritten to his pick. Runs
  beside Chorus paint pilot B (section 2). The full list of code-made effects by faction is in the root cause map, RC8.
  Step 5 sizes every weapon's layers (size, layer count, flash, debris) from the weapon weight curve of 2465 (RC12), so a
  Corona arc lands bigger and heavier than a small lance, inside the flash counter.
- **Size law (RC5, PR 2481, R491):** effect sizes come from a ship's L, so they follow PR 2481 with no change of their own;
  the step 1 paired run and the look_bench baselines are taken once after PR 2481 and 2501 both merge, not per effect. Earlier runs are diagnostics only; bakes do not wait.
- **Ryan's picks of Dec 1 (R506):** the Chorus hit and death look is CH-DEATH-C (torn crimson-umber tissue, yellow-green
  ichor jets, bone showing, no glowing balls). That settles the B7 flesh choice above; the step 4 Chorus build uses it and
  still waits on the damage foundation.

## 2. Ships: contrib/opus/plans/ship_exteriors_plan.md (track 2)

1778 is the tracker. Waves in order, with the agent approach of section 13:
- **Ryan's picks of Dec 1 (R509, R511, R507, R510):** contrast first: each faction gets one contrast pilot repaint judged in
  the real game at camera 170 and in close-up equally (issue 2569), before per-detail agents roll out past Sunward; PR 2446
  (Sunward per-detail kit) has landed. Each faction is then rebaked once, when its per-detail kit lands, carrying every
  pending exterior fix (2460's fit check recipes, the damage foundation, the contrast pick, the kit); no partial rebakes,
  and 2460 no longer runs on its own. Hearth (V18_51) is shape D with the G armoured cowl, in Sunward fin style (2483).
- **Wave 0** (fallbacks, tools): 2392 (Chorus fallback colour), 2425 (diet death-cut caps), 2302 (optional BC7 bake).
  Added (RC7, playtest b1-7, b2-12): DRESS in tools/blender/build_sheets/clash.py (PR 2467 round 2: every piece joins the
  hull's touch graph), run by build.py on every sheet, swept over all 41 build sheets, before any Wave 1 or 2 rebake so every
  rebake is checked. Still to add in the same check: a penetration test (no piece passes through another; designed contacts
  allowed). The Eclipse back panels Ryan saw are the Tomb-ark D22_23 (E11) stern feathers, and the diagonal pieces are kit
  thrusters rolled 45 degrees; PR 2467's fixes for both still have open defects, so the rebakes wait for its corrected head.
- **Wave 1, paint stacks:** 2408 (Eclipse, Directorate: taken), 2409 (Glasswrights, Hullbreakers). Sub-jobs: 2440
  (Glasswright shell smoothing, belongs to 2409's Glasswright stack; 2409 does not edit it at the same time) and 2431 /
  PR 2432 (Corsair slits, belongs to 2409's Hullbreaker stack). Chorus pilot B is next on the PC.
- **Wave 2, repaint and diet:** 2411 (triangle diet), 2437 (Sunward per-detail pilot), 1681 (H4_11 rebake), 1684
  (Hullbreaker diet), 1908 (R411 fleet rollout). 2437 and 2411 never edit the same kit file at once.
  Added (playtest C4, b2-6, b2-13): the Sunward torpedo tube, cowl and radiator are shared kit parts
  (tools/blender/kits/voidsworn/parts.py torpedo_tube, _torpedo_cowl, radiator): the tube is used today only by S11, the
  radiator by S8, S9, S9O, S10 and S11.
  Their fix goes into PR 2446 (the Sunward per-detail kit, based on PR 2467 per section 0a), not a new job; never a one-hull
  fix. Sunward metal (b1-5) is the old paint still on every Sunward hull but V16_37; it closes with the Sunward Wave 1 paint
  stack and the Wave 4 repaint (ship_exteriors_plan.md Wave 4 lists V15_37, SF3 and SB4).
  Playtest C5 (Eclipse stern) stays open under RC7 until PR 2467's corrected head passes its regression checks.
- **New hulls on the V2 stacks:** 2483 (Sunward Bastion V17_37 and Hearth V18_51: concepts, then builds on the fixed
  Sunward kit, R328), 1412 (Picket H7, Cordon H8: phase 2 rebuild reusing the approved H7 v3 sheet and the H8 sheet from branch opus/issue-1412;
  PR 1725 closed by R499, branch and pin kept; Vanguard paint from 2094 is its successor),
  1291 (Chorus rebuild), 1423 (Eclipse battleship, blocked), 1943 (strike craft and torpedo bodies, blocked), 1988
  (destroyer torpedoes, blocked on 1943).
- **Wave 5, wrecks:** 1362 (debris from the kits), split in two (RC6, playtest b1-2, b2-8). Pulled forward now: the loose
  kit wreckage scatter. Wreck fields are one hulk ringed by "debris" hexes (rules.gd graveyard, planet and mission terrain)
  drawn as 15 to 22 rocks each (world/world_living.gd), and the hulk pool is one hull per metal faction (a4_props.gd HULKS).
  The loose set becomes the one source for debris hexes, kill-hulk rocks, map scraps and PR 2462's hole scatter; more hulks
  per faction come from the R328 rebuilds. Later: joint-matched death debris stays detail agent 6, after agents 4 and 5 on
  their shared joint map (ship_exteriors_plan.md section 13).
- **Station (2486, R494, playtest b1-4):** one neutral station for the whole game, not one per faction (Ryan, 20:32 UTC),
  used on every station map and the campaign. The station kit (tools/blender/kits/hegemony_station) goes under the detail
  floor (ships.md rule 16) with the per-detail agents after Ryan sees PR 2446, sized by PR 2481's law with a clear ring.
  Replaces the plan's C1 per-faction dressing.

## 3. The board, space and screens (tracks 3 and 4 of PROGRAM.md; playtest picks of Nov 30)

In order; each is one job owning one shared place. Ryan picked B1 to B3, B5 (quality, not count), B7, the shipyard space
view and option A for size (R491) on Nov 30 19:32 to 19:38 UTC. The size law (PR 2481, section 0) lands before item 1.
1. **Battle readability, one job (RC1: B1 plates, B2 move hexes):** ui/battle/ship_plate_layer.gd and battle.gd
   _ship_plates: full plate only on the selected, hovered, targeted and aimed ship, a small marker on the rest (team colour
   plus a hull and shield pip), no edge rail or leader lines, the kill cam keeps attacker and victim plates; RULEBOOK 9.4 reworded to "no overlaps among the plates shown". render/line_style.gd gets one contrast
   check of every role (PR 2473's ghost and drop-line roles included) against the darkest and brightest board of each sky
   region and both renderers, re-run after item 3's sky. Shares line_style.gd with PR 2473 (2473 first). Board markers and
   turn flow are owned by 2470 and 2473 until they merge (section 0a). Takes the battle HUD part of item 2 so the battle screen changes once.
2. **Text audit (RC2: B3):** every screen, mockups first (RULEBOOK 9.10); the result lands as text roles with word caps in
   ui/theme/orders_kit.gd and one headless check over the ui_shots screens (campaign, Career, Help and modal states
   included), with dynamic strings capped at runtime and overflows logged in debug builds. The shipyard summary, open spec
   drawer and tooltip are audited separately. Includes the shipyard lists, map panel, sector
   intro, tooltips (repeated key help moves to Help or a first-time tip); terrain words are capped, not rewritten (PR 2473
   owns them). Later screens (1454 rules
   reference, 1885 boss intros, 1453 perks, admiral portraits) are written to the same caps.
3. **Space look, one job (RC3, RC4: B5 and the shipyard view):** the one sky shader and bake (world/world_sky.gd,
   world/world_bake.gd): a faint diffuse
   layer, depth, three looks for Ryan first. 1502 (sky banding, running) lands in the same shader first; this job builds on
   it. Then one preview stage helper (environment, lights, optional sector sky) for the shipyard gantry, flagship podium,
   fleet portraits, ledger ships, debrief and killmail, and the admiral portraits (2484), each checked as its own case. The
   bake cache cap (world_bake.gd, 500 MB, hit in 90 s) rises in the same job with an eviction policy, before or with the
   preview stage. Each star layer already has a brightness range (world_sky.gd:470); B5 compares bake, star layers and the
   map shell separately and changes composition, not count.
   **Ryan's sky pick (R512, Dec 1 2026):** SKY-C's direction. The Hollow Sun is always in the battle sky as a distant
   feature and changes as the campaign gets closer to it, stage by stage (1 to 3), matching the campaign map. Each map
   pairs it with one other distant feature for variety (a distant galaxy or similar), never a second nebula or storm
   layer, because the battle map already has nebulas. Ryan: "having the distant feature with hollow sun always there but
   changing as you get closer at each stage(1-3) is cool and fits what we're doing on the campaign map. we have nebulas on
   the battle map so i don't want to just double nebula/storm".
   The map's sky takes its differences as uniforms in world_sky.gd, not map_sky()'s string surgery, and the map's own point
   star shell (map3d_system.gd backdrop) joins or goes, so the map has one star field. The old SKY constant, its entry at
   map3d_system.gd:124 and the unused sky() go together. The podium's Hollow Sun backdrop moves onto the shared sky.
4. **Size law (RC5: 2471 / PR 2481, R491, R496; R497 two-hex top tier in 2501):** placed once, in section 0a's merge order
   (after PR 2470, PR 2473 and PR 2462, then 2502 and 2501, before item 1 and layered effects step 1). Pictures wait for it. Stations, wrecks and strike craft follow it. Backlog capitals (1423, 1291, Vanguard,
   2483, docs/ship_pipeline/FLEET.md) are built to it; effect baselines taken once (section 1).

## 4. Standing lanes (no end date; not a playtest gate, R515)

256 (outside check), 906 (Artoo sweep), 2251 (Neon review lane, live again Dec 1, R508), 2340 (PC runner fixes; 2458 belongs here), 2366 (Sound
Wave H, round 2 screened; builds on 2465's weapon weight table and engine table, and replaces ambient_bed.ogg and the
synth fallbacks on the same curve), 2485 (battle music: matched scores for Directorate, Hullbreakers, Eclipse, boss and map,
beside Wave H), 2379, 2384 (DeepSeek clean-ups).

## 5. Reviews of the plans (Ryan, Nov 30 14:26 UTC)

2441 (Astra); 2442 (Muse, merged in PR 2450) and 2443 (Neon) are folded in and closed. Reviews of PR 2472 itself: Astra
(issue 2475, PR 2497) and Muse (issue 2478, PR 2500) folded into round 2; under R499 later reviews are PR comments only.

## 6. Held for after the playtest or for Ryan

1454 (key rebinding, colourblind mode, rules reference), 1508 (release prep), 1510 (ability spread after rebuilds), 1652
(event chains), 1940 (difficulty dial) and 1941 (faction economy) wait on Ryan's call after the playtest.

The consistency audit (PR 2367, merged as a report) places its follow-ups here: colour grade under 2379, music and
sound gaps under 2366, music under 2485, idle motion under exteriors Wave 4 (R474), admiral portraits under 2484 (filed Nov
30: the 8 missing drawn and the 4 older redrawn in the approved style; shown on the preview stage of section 3 item 3).

## 7. Closed or merged in this pass (Nov 30 2026, 14:50 UTC; checked against GitHub after the calls)

2388 (Astra review delivered, PR 2399), 2414 (Muse review delivered, PR 2420), 2329 and 2443 (Neon reviews delivered and
folded in), 2418 (decided by R487; record in PR 2421), 2365 (research delivered, PR 2371), 2415 (the paint pilots were
picked by Ryan; the sky banding check rides 1502), 1664 (local tools trial, overtaken by the T3 and Codex lane setup).
