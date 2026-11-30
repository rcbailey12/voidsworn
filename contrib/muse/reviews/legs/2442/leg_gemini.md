# Leg: issue 2442, per-detail and per-layer agent plans

Reviewer: Gemini Hydrogen (Flash seat; Flash NOT listed in the picker, Hydrogen substituted per Ryan's Nov 29 ruling, recorded as Hydrogen, never as Flash). Chat: link kept in the private review record (removed for the public repo, Artoo on PR 2450).
Gate: Hydrogen verified selected in the picker before submitting, header still showed Hydrogen after generation. Gemini's own gate text in its reply also names Hydrogen, not Flash. Signed in on the owner account.
Pack coverage: all six files confirmed read by name (01 ship_exteriors_plan section 13, 02 layered_effects_plan whole file, 03 effects.md section 1, 04 ships.md section 3, 05 FINDINGS R485-R487, 06 NOTES.md 2419). Brief and all six files pasted verbatim, one per message, in order 01, 02, 06, 03, 04, 05. No other review read.
Capture gap: Gemini generated a leg spontaneously immediately after file 6 was pasted, before the step 4 prompt was sent. That first leg had the same verdict, REQUEST CHANGES, and the same four blockers in slightly different wording. After the step 4 prompt, Gemini generated a second leg. The leg below is the second leg, produced in direct response to step 4, verbatim. Wording otherwise verbatim; no em dashes in the leg text.

REQUEST CHANGES (commit read: bf99afe150a810aaa7363439f0053e690f4b9e85)

Files read: contrib/opus/plans/ship_exteriors_plan.md (01_ship_exteriors_plan_section13.md), contrib/opus/plans/layered_effects_plan.md (02_layered_effects_plan.md), docs/playbooks/effects.md (03_effects_section1.md), docs/playbooks/ships.md (04_ships_section3.md), contrib/opus/FINDINGS.md (05_FINDINGS_R485-R487.md), and contrib/opus/experiments/layer_split_fx/NOTES.md (06_NOTES_2419.md).

Blockers

Missing ship detail family for primary armour plating, structural reliefs, and non-weapon greebles (contrib/opus/plans/ship_exteriors_plan.md, section 13, lines 696-703). Wave 2/4 splits exterior geometry into six agents (guns/turrets, engines/bells, windows/lights, seams/panel lines, insides at breaks, and wreck pieces), while Wave 1 (lines 687-694) only paints existing surfaces. Primary hull armour plates, chines, keels, spines, bridge towers, and sensor arrays have no geometry owner, leaving seams and panel lines to be cut onto unrefined blockouts or modified without coordination across detail agents.

Unresolved geometric dependency and double-ownership among seams, insides, and wreck pieces (contrib/opus/plans/ship_exteriors_plan.md, section 13, lines 699-706). Agent 4 owns seams and section 11.2 break lines, Agent 5 owns interior geometry shown at breaks (R209), and Agent 6 owns wreck pieces, with all three feeding stage 7 export data. Running them in parallel without a locked cut-plane interface or sequential dependency risks mismatched bulkhead caps, silhouette gaps on detached chunks, and hollow-shell regressions.

Incomplete PC frame-time gate before default switch-on (contrib/opus/plans/layered_effects_plan.md, section 3, Step 1, line 23; contrib/opus/experiments/layer_split_fx/NOTES.md, lines 11-16 and 45). Step 1 requires p99 frame time within 1 ms of baseline and no new spike over 33 ms, yet NOTES.md confirms the 20-ship crowded battle scene never ran in the cloud (line 45) while VS_LAYER_SPLIT adds ~30 pooled fragments per death, 13 per torpedo hit, 3 physics bodies on Glasswright deaths, 3 quads per death core, new shader passes, and additional smoke/spark draw calls. Step 1 neither defines the minimum simultaneous death/volley load for that check nor establishes a per-weapon frame-time budget before Step 5 multiplies layered effects across six weapon types (line 27).

Misordered Step 7 (issue 2438) after Step 3 default switch-on (contrib/opus/plans/layered_effects_plan.md, section 3, lines 25-29; contrib/opus/experiments/layer_split_fx/NOTES.md, lines 28-30 and 50). Step 3 turns VS_LAYER_SPLIT on by default before Step 7 fixes the Glasswright death front ring and its stepped straight-line depth cut (issue 2438). Because NOTES.md notes the flash layer drops the ring on Glasswrights and below camera radius 100 while the legacy path (fx_death.gd _core_flash_inner) still draws the broken cut, deferring Step 7 leaves the non-layer path and camera-100+ path defective after switch-on despite R487 (contrib/opus/FINDINGS.md, line 477) already approving the fix.

Suggestions

Consolidate sub-pixel agent splits that do not pay off at camera 170 (contrib/opus/plans/ship_exteriors_plan.md, lines 687-710; contrib/opus/plans/layered_effects_plan.md, lines 26-34). ship_exteriors_plan.md budgets 12 to 14 agent runs per faction (5 material + 6 detail + 1 lead + 1 to 2 review rounds, ~200-250k tokens each per NOTES.md line 41), repeating the high run-count overhead of issue 2418 (FINDINGS.md, R486, line 476) for details invisible at battle camera 170:

Merge Wave 1 bare metal + coatings and paint into one base shader agent and soot, wear and grime + decals and stencils into one surface-weathering agent (3 material agents instead of 5).

Merge Wave 2/4 windows and running lights with Wave 1 emissives and windows (duplicated at line 691 and line 699), and merge insides at breaks + wreck pieces into a single structural-break agent.

In layered_effects_plan.md (Step 5, line 27), group weapons into 3 layers (launch/muzzle, flight body/trail, impact/shield) instead of 5 separate agents across 6 weapons (30 agent runs + 6 leads), as las and gauss lack persistent trails and fast projectiles spend too few frames in flight at camera 170 to justify separate body and trail agents.

Enforce locked faction tokens and shader caps in subagent prompts (contrib/opus/plans/ship_exteriors_plan.md, lines 687-694; contrib/opus/plans/layered_effects_plan.md, lines 18-20 and 38-40). In NOTES.md (lines 13, 23, and 52), unguarded subagents introduced an unintended Glasswright rainbow ring (r2 fix) and overly white Sunward sparks (persisting in r3). Pass a locked per-faction token block from faction_looks.json and deaths_and_hits.md (albedo/emissive clamps, hard flame/core duration <= 0.70 s and full-heat <= 0.25 s per docs/playbooks/effects.md line 12, and explicit faction exclusions such as no Glasswright smoke or orange debris) into every subagent prompt and validate before the lead combined render.

Gate Step 1 and Step 5 against the W3C flash counter and flame cap (contrib/opus/plans/layered_effects_plan.md, lines 19-20 and 23; docs/playbooks/effects.md, lines 12-14). NOTES.md (line 51) shows r3 boosted heavy hit core brightness 1.7x and body size 1.25x. Require PROBE_FLASH=1 (godot/fx/fx.gd, issue 504) and a core lifetime assertion in Step 1 and Step 5 so stacked weapon muzzle/impact cores never exceed three big flashes per second in a 10-degree window or exceed the 0.70 s flame cap.

Align cloud Blender close-render limits in ship_exteriors_plan.md (lines 711-714) with NOTES.md (lines 42-44). layered_effects_plan.md (line 30) moves clip renders to the PC GPU queue because cloud CPU rendering took ~15 minutes per clip and hit 2-hour timeouts, whereas ship_exteriors_plan.md keeps 11 agents per faction rendering close-ups on cloud Blender without specifying sample/resolution caps or fallback to the PC queue.

Nits & Model Gate Verification

Nits: ship_exteriors_plan.md lines 691 and 699 duplicate windows/lights across Wave 1 and Wave 2/4 without splitting mesh vs emissive ownership; layered_effects_plan.md line 23 omits PROBE_FLASH=1 from Step 1 done criteria; layered_effects_plan.md line 32 cites "4 to 6 layer agent runs" per weapon family while Step 5 (line 27) specifies 5 layers.

Model gate verification: Ran on Gemini Hydrogen (Hydrogen seat, no Flash option offered in selector); verified before and after generation.
