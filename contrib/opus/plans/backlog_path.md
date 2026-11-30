# The backlog as one path (Nov 30 2026)

Written by the Board on Ryan's ask (Nov 30 2026 14:45 UTC): "make sure everything in our backlog is cohesive and comprehensive
... not duplicating or diverging work but it follows one clear path". Every open issue and pull request is placed here, once,
under the plan that owns it. A new job is added here when it is filed. Plans win for the how; this page is the order.

Ryan's Nov 30 playtest notes (24 notes, R490) are folded in below, not kept as a separate list (Ryan, 19:41 UTC: "let's tie
everything together and keep it moving cohesively together"). Each line names its root cause (RC1 to RC12) from
contrib/opus/plans/playtest_1130_root_causes.md, the shared kit or file it shares with planned work, and what it replaces.

## 0. Now: the playtest exe (R484, R319)

Ryan asked for the exe at 16:32 UTC Nov 30: it builds from main bb6eda9f. 2357 and 2444 follow in a later exe.

| Item | What | State |
|---|---|---|
| 2336 / PR 2357 | Battle frame spikes (volley raycasts, trail rebuilds, projectile pooling) | HOLD on Codex runs (Ryan 15:39 UTC); Opus diagnosis 7cfdb97d in review, then the Windows quit check |
| 2438 / PR 2444 | Death front ring: none on Glasswrights, clean lower edge | green; PC ring proof running |
| 1502 | Sky banding | running |
| 2439 | publish_ship repeated "pin ok" fix (unblocks the Directorate and Eclipse paint publishes) | merged 9adc6c7e; publishes wait for a quiet GPU |

**Playtest unblockers (fixes, no taste; each reviewed by Astra and Neon against the root cause map).** Merge order where
they share files: 2470, then 2464, then 2471 (all three edit scenes/battle/battle.gd; 2464 and 2471 both touch the drop-line
in render/ship_view.gd and the plan ghost), and 2462 before 2471 (both place stations).

| Item | Root cause, shared place | Joins or replaces |
|---|---|---|
| 2463 / PR 2470 | RC11: one "can this ship still act" answer for auto end, HUD and AI (rules.gd botAbility); modal_focus.gd layer order plus one overlay-stack test | widening asked 19:37 UTC |
| 2464 | RC9, RC10: ghost as a shaded copy; drop-line, ghost and rings under line_style.gd's width and colour law; terrain words | widen to the marker sweep; the duplicate terrain table (rules tables.json and campaign_tables.json) becomes one |
| 2465 | RC12: one weapon weight curve (weapon damage, shots, kind, role, times hit tier graze, solid, heavy, kill) in godot/fx/weapon_weight.gd, read by audio/sfx.gd and fx/fx_weapons.gd; a library check against the curve (Ryan 19:57 UTC: not one loudness); engines on their own bus, per-faction table keyed like fx/thrust_profile.gd | body to change from flat targets to the curve; Wave H (2366) and layered effects steps 4 to 6 read the same table, never a second scale |
| 2466 | Log errors and the first battle hitch | uses the layer shader warm-up of layered effects step 0b and parked 1542; no third warm-up |
| 2458 | Tests and PC jobs out of the player's user folder | part of the 2340 runner lane (same PC harness) |
| 2459 / PR 2462 | RC6: one station or hulk per hole | keep; its new debris_scatter moves to the 1362 kit pieces when they land (see section 2) |
| 2460 / PR 2467 | RC7: STRUT fit check | widen to a sweep of every sheet; the DRESS test is section 2's Wave 0 item |

## 1. Effects: contrib/opus/plans/layered_effects_plan.md (track 1 of PROGRAM.md)

In order: step 0b layer fixes and 0c ring (2438), then step 1 paired PC run, step 3 switch-on, then deaths per faction
(step 4) and weapons (2436, step 5) side by side, then small craft (step 6). 2419 is the tracker; 2365 / PR 2371 (Muse
research) is input. Order rule: 2436 builds on main after PR 2357 merges, because both change weapon trails and pooling in
fx_weapons.gd; the trail layer extends 2357's pooled trails, never a second trail path. Parked: 1542 (title shader warm-up);
the layer shaders get their own warm-up in fx.gd under step 0b.
- **Authored effects (RC8, playtest b2-5, b2-9; Ryan 19:49 UTC: "literally just a green ball/blob with no detail,
  texture, anything ... code-based"):** most hits, deaths, weapons and trails are shader-math sprites (fx_shaders.gd SPRITE,
  33 kinds, one textured), and the six layer shaders in fx/layers/ sample no textures. Each of steps 4 (deaths), 5 (weapons)
  and 6 (craft, stations) gains a requirement: every layer it ships draws from a baked sim flipbook or a Blender piece per
  faction (as the death and weapon gas atlases already do), checked by fx_kind_registry_check.gd. Chorus go first as B7
  (2 or 3 flesh options for Ryan), then a Chorus `death` and `wound` palette in fx/faction_looks.json and one organic recipe
  replacing the scattered `faction == "chorus"` branches; deaths_and_hits.md lines 215 and 289 rewritten to his pick. Runs
  beside Chorus paint pilot B (section 2). The full list of code-made effects by faction is in the root cause map, RC8.
  Step 5 sizes every weapon's layers (size, layer count, flash, debris) from the weapon weight curve of 2465 (RC12), so a
  Corona arc lands bigger and heavier than a small lance, inside the flash counter.
- **Size law (RC5, 2471, R491):** effect sizes come from a ship's L, so they follow 2471 with no change of their own; the
  step 1 paired run and the look_bench baselines are re-shot once after 2471 merges, not per effect.

## 2. Ships: contrib/opus/plans/ship_exteriors_plan.md (track 2)

1778 is the tracker. Waves in order, with the agent approach of section 13:
- **Wave 0** (fallbacks, tools): 2392 (Chorus fallback colour), 2425 (diet death-cut caps), 2302 (optional BC7 bake).
  Added (RC7, playtest b1-7, b2-12): a DRESS test in tools/blender/build_sheets/clash.py (every dressing piece touches the
  form; no plate or blade passes through another), run by build.py on every sheet, plus a one-time sweep of all 45 recipes
  listed by hull, before any Wave 1 or 2 rebake so every rebake is checked. It extends PR 2467's STRUT test (one check, not
  two). The Eclipse back panels Ryan saw are the Tomb-ark D22_23 (E11) stern feathers, not the E12 struts.
- **Wave 1, paint stacks:** 2408 (Eclipse, Directorate: taken), 2409 (Glasswrights, Hullbreakers). Sub-jobs: 2440
  (Glasswright shell smoothing, belongs to 2409's Glasswright stack; 2409 does not edit it at the same time) and 2431 /
  PR 2432 (Corsair slits, belongs to 2409's Hullbreaker stack). Chorus pilot B is next on the PC.
- **Wave 2, repaint and diet:** 2411 (triangle diet), 2437 (Sunward per-detail pilot), 1681 (H4_11 rebake), 1684
  (Hullbreaker diet), 1908 (R411 fleet rollout). 2437 and 2411 never edit the same kit file at once.
  Added (playtest C4, b2-6, b2-13): the Sunward torpedo tube, cowl and radiator are shared kit parts
  (tools/blender/kits/voidsworn/parts.py torpedo_tube, _torpedo_cowl, radiator), used by S8, S9, S9O, S10, S11, SF3 and SB4.
  They are Sunward detail agents 1 (guns) and 7 (fittings) after Ryan sees PR 2446; never a one-hull fix. Sunward metal
  (b1-5) is the old paint still on every Sunward hull but V16_37; it closes with the Sunward Wave 1 and 4 rebakes.
  Playtest C5 (Eclipse stern) is an E11 sheet fix found by the DRESS sweep, rebaked with the Eclipse wave.
- **New hulls on the V2 stacks:** 1412 / PR 1725 (Picket H7, Cordon H8; Vanguard paint from 2094 is its successor),
  1291 (Chorus rebuild), 1423 (Eclipse battleship, blocked), 1943 (strike craft and torpedo bodies, blocked), 1988
  (destroyer torpedoes, blocked on 1943).
- **Wave 5, wrecks:** 1362 (debris from the kits) is detail agent 6. Pulled forward (RC6, playtest b1-2, b2-8): wreck
  fields are one hulk ringed by "debris" hexes drawn with the rock library (rules.gd graveyard maps; world.gd debris_field),
  and the hulk pool is one hull per metal faction (a4_props.gd HULKS). 1362's pieces become the one source for death debris,
  debris hexes and PR 2462's hole scatter; more hulks per faction come from the R328 rebuilds.
- **Stations (playtest C1, b1-4):** every station is a Directorate kit station whoever holds the sector, and the station kit
  is outside the detail floor (ships.md rule 16). One station pass with the per-detail agents after Ryan sees PR 2446, on
  tools/blender/kits/hegemony_station; it sizes stations by 2471's law.

## 3. The board, space and screens (tracks 3 and 4 of PROGRAM.md; playtest picks of Nov 30)

In order; each is one job owning one shared place. Ryan picked B1 to B3, B5 (quality, not count), B7, the shipyard space
view and option A for size (R491) on Nov 30 19:32 to 19:38 UTC.
1. **Battle readability, one job (RC1: B1 plates, B2 move hexes):** ui/battle/ship_plate_layer.gd and battle.gd
   _ship_plates: full plate only on the selected, hovered, targeted and aimed ship, a small marker on the rest, no edge rail
   or leader lines; RULEBOOK 9.4 reworded to "no overlaps among the plates shown". render/line_style.gd gets one contrast
   check of every role against the darkest and brightest board of each sky region and both renderers. Shares
   line_style.gd with 2464's marker sweep (2464 first). Takes the battle HUD part of item 2 so the battle screen changes once.
2. **Text audit (RC2: B3):** every screen, mockups first (RULEBOOK 9.10); the result lands as text roles with word caps in
   ui/theme/orders_kit.gd and one headless check over the ui_shots screens. Includes the shipyard lists, map panel, sector
   intro, tooltips (repeated key help moves to Help or a first-time tip) and terrain words. Later screens (1454 rules
   reference, 1885 boss intros, 1453 perks, admiral portraits) are written to the same caps.
3. **Space look, one job (RC3, RC4: B5 and the shipyard view):** the one sky shader and bake (world/world_sky.gd,
   world/world_bake.gd; the map wraps it in ui/campaign/map3d_shaders.gd): brightness range among stars, a faint diffuse
   layer, depth, three looks for Ryan first. 1502 (sky banding, running) lands in the same shader first; this job builds on
   it. Then one preview stage helper (environment, lights, optional sector sky) for the shipyard gantry, flagship podium,
   fleet portraits and ledger ships. The bake cache cap (world_bake.gd, 500 MB, hit in 90 s) rises in the same job.
   Drops the dead second SKY constant in map3d_shaders.gd.
4. **Size law (RC5: 2471, R491):** one curve in render/hull_table.gd read through length_for by ship_view, lineup.gd and
   board.gd (today lineup and board.gd's BEACON_LEN carry their own copies). Stations, wrecks and strike craft follow it.
   Order: after 2462 and 2464 merge (shared station placement and drop-line code). Backlog capitals (1423, 1291, Vanguard,
   docs/ship_pipeline/FLEET.md) are built to it; effect baselines re-shot once (section 1).

## 4. Standing lanes (no end date)

256 (outside check), 906 (Artoo sweep), 2251 (Neon review lane), 2340 (PC runner fixes; 2458 belongs here), 2366 (Sound
Wave H, round 2 screened; builds on 2465's weapon weight curve and engine table), 2379, 2384 (DeepSeek clean-ups).

## 5. Reviews of the plans (Ryan, Nov 30 14:26 UTC)

2441 (Astra), 2442 (Muse); 2443 (Neon) is folded in and closed.

## 6. Held for after the playtest or for Ryan

1454 (key rebinding, colourblind mode, rules reference), 1508 (release prep), 1510 (ability spread after rebuilds), 1652
(event chains), 1940 (difficulty dial) and 1941 (faction economy) wait on Ryan's call after the playtest.

The consistency audit (PR 2367, merged as a report) places its follow-ups here: colour grade under 2379, music and
sound gaps under 2366, idle motion under exteriors Wave 4 (R474), admiral portraits held for after the playtest.

## 7. Closed or merged in this pass (Nov 30 2026, 14:50 UTC; checked against GitHub after the calls)

2388 (Astra review delivered, PR 2399), 2414 (Muse review delivered, PR 2420), 2329 and 2443 (Neon reviews delivered and
folded in), 2418 (decided by R487; record in PR 2421), 2365 (research delivered, PR 2371), 2415 (the paint pilots were
picked by Ryan; the sky banding check rides 1502), 1664 (local tools trial, overtaken by the T3 and Codex lane setup).
