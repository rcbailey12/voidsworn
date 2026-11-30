# Blind leg: issue 2442, per-detail and per-layer agent plans

Reviewer: Rey (blind leg). Read: PR 2439 head bf99afe150a810aaa7363439f0053e690f4b9e85, open and unmerged at the time of reading. I read only the pack: contrib/opus/plans/ship_exteriors_plan.md section 13, contrib/opus/plans/layered_effects_plan.md (whole file, new in this PR), docs/playbooks/effects.md section 1, docs/playbooks/ships.md section 3, contrib/opus/FINDINGS.md rows R485 to R487, contrib/opus/experiments/layer_split_fx/NOTES.md. I did not read any other review of these plans. Main head at the time: 3479d92f57. The playbook sections landed already (PR 2435, merged Nov 30 2026 14:20:59Z); what this PR adds is section 13 (49 lines) and the layered effects plan (new file, absent on main).

## Verdict

APPROVE WITH CHANGES, commit bf99afe150a810aaa7363439f0053e690f4b9e85. The pattern is proven where it has actually run (2419: four of six layers clearly better, both deaths read better, Ryan: "significantly better"), and extending it to materials and details is the right call. But the plan as written cannot be executed as written: its frame-time gate has no scene and no baseline, its combined pass is placed in the cloud where the 2419 evidence says it cannot run, two detail families are owned twice, the shield response is split per weapon when the shield code is shared, and one step double-counts work the flash layer already does. Fix the six blockers below and it is final.

## Answers to the brief

### Is the split right, with nothing missing that would break cohesion?

Mostly yes for effects, plausible for materials and details, with three ownership seams that would break cohesion if left as written (blockers B3, B4, B5). The six effect layers (flash, core, debris, smoke, sparks, scorch) are the right cut: each one maps to a visible thing Ryan can judge in a close clip, and the 2419 table shows each one moved something real except smoke on Glasswright (correctly nothing, no smoke faction) and sparks on the heavy hit (marginal). The five material agents are a sensible cut of a paint stack. The six detail agents cover the kit, but two items are owned twice (windows, engine glow) and two boundaries are undeclared (seams carry the break lines while the insides agent owns what the break shows; wreck pieces vs the torn rims the insides agent paints). The missing piece for weapons is a per-weapon applicability matrix (suggestion S3): muzzle, body, trail, impact and shield response do not all apply to all six weapons, and the plan lists them as if they do. The cohesion mechanism itself (one lead, one combined pass at cameras 170 and 26) is sound, but it has no stated acceptance bar: say which instruments judge it (staging table sizes for effects, surface-detail check and blob sweep for ships) instead of "reads well".

### Where does the pattern not pay for itself?

The plan already applies the 2418 lesson correctly by restricting the two-pass scale split to hero ships and close-up work. The same test should be applied to the material split: a separate bare-metal agent and a separate coatings agent is five runs per faction before the lead, and at camera 170 the metal/roughness split may not read apart from the coating on top of it. The pilot bakes already taken (V16_37, H10_23, D21_23) were judged as whole bakes, so the plan should say what the split buys on the next faction (Chorus) that the whole-bake judgement did not. Two runs look wasted as written: the decals agent for factions that have no decals (name which factions have them, S8), and a per-weapon shield-response agent six times over (B4). The cloud close renders pay; the cloud combined pass does not, because it cannot run there (B2).

### What in the order, the gates or the costs is wrong or missing?

Order: step 1 (frame-time check) gates the switch-on, which is right, but step 2 (real-hull look check of the PC after clips) is the only look gate before the switch-on and it reads as a single check on clips that were rendered against old hulls on the cloud. The combined pass needs a PC rebake first (the agents change the kit, the hulls pick it up at rebake), and the plan never states that handoff: cloud close renders, then PC rebake, then combined pass. Gates: step 1 is not executable (B1). Costs: the per-faction math overstates (S1) and there is no program total, so Ryan never sees the whole bill. Missing gates: no VRAM or texture budget check on Wave 1 (S6), no named flash-counter or flame-cap check in the combined pass (S4), no faction order for the detail and effects waves (S2).

### Risks to faction identity, the flash counter, the flame cap and frame time

Faction identity: the mitigations are real (each layer reads faction_looks.json and the faction rules first, skip only where the rules forbid, lead pass checks the faction still reads as itself), but they depend on the combined pass happening, and its venue is unresolved (B2). If the combined pass slips or runs on the wrong hulls, six agents per faction will drift six ways. Flash counter: the plan says "everything stays inside the flash counter" but names no check and no owner; the counter counts combined area, so per-layer compliance does not add up to combined compliance (S4). Flame cap: same shape of risk, 0.70 s life and 0.25 s at full heat per the playbook, and the combined flash is the sum of the layers; the lead must check the sum, not each layer alone. Frame time: the largest risk in the plan, because nothing has ever been measured (NOTES: "Frame budget: not measured"), the gate that is supposed to catch it has no scene and no baseline (B1), and the switch-on is the step after it.

## Blockers

B1. Step 1 frame-time gate is not executable. layered_effects_plan.md section 3 step 1 says "p99 frame time no worse than off by more than 1 ms; no new spike over 33 ms" in a "crowded battle", but no battle is named, no camera is named, and no off-baseline exists: NOTES.md says "Frame budget: not measured. The cloud cannot time frames (software renderer)". A delta gate with no baseline and no scene cannot pass or fail. Fix: name the scene (ship count, cameras 170 and 26), take the switch-off baseline on the PC first, then the gate means something.

B2. The combined pass is placed where the 2419 evidence says it cannot run. layered_effects_plan.md section 3 says "Steps 4 and 5 can run side by side in the cloud", and section 13 says material and detail agents "run in the cloud with cloud Blender and do close renders", with the lead running "one combined pass at cameras 170 and 26". But NOTES.md says the crowded-battle pass "could not run in the cloud: the 20-ship scene never finished warming its shaders on the software renderer. It is queued on the PC". The combined pass in a crowded fight at 170 and 26 is the heart of the method, not a detail. Fix: put the combined pass on the PC queue in both plans and state the handoff (cloud close renders per agent, PC rebake, PC combined pass).

B3. Windows and engine glow are owned by two agents each. ship_exteriors_plan.md section 13 gives material agent 4 "emissives and windows (running lights, window bands, engine glow)" and detail agent 3 "windows and running lights", while detail agent 2 owns "engines and exhaust bells" whose glow material agent 4 owns. Two agents changing the same kit parts will fight over the same surfaces. Fix: one owner per part (recommend windows and running lights to the detail agent, engine glow to the engines agent or to materials with the bell geometry excluded, and say so in the plan).

B4. Shield response as a per-weapon layer conflicts with the shared shield code. layered_effects_plan.md section 3 step 5 lists "shield response" as a layer for each of las, macro, missile, torpedo, lance and gauss. But the shield look and failure live only in shared code (effects.md section 1: shield failure "lives only in the shared shield code (fx_ship.gd _break_collapse, the SHIELD shader)", R246 Rim and Gap, R271 no smoke on a shield hit, R340 clean collapse). Six per-weapon shield agents will produce six shield looks. Fix: one shared shield-response agent (or none, if the shield rules already cover it), not one per weapon.

B5. Step 7 double-counts work the flash layer already does. layered_effects_plan.md section 3 step 7 (issue 2438) says "Glasswright death front ring dropped, hard edge fixed". But NOTES.md says "The flash layer drops that ring on Glasswrights and below camera radius 100", and the ring itself is shared code (fx_death.gd _core_flash_inner, RING_DEATH_FRONT) with a separate hard-edge depth bug ("something rectangular in front writes depth", Board probe pc-out-opus2419ringprobe). Fix: say what 2438 actually removes (the shared ring from the old path, or the ring on the other factions) and whether the hard-edge depth bug is a layer job at all; as written the plan claims the same fix twice.

B6. The H10_23 and D21_23 takes are misattributed to R487. ship_exteriors_plan.md section 13 says "Sunward V16_37, Directorate H10_23 and Eclipse D21_23 were taken (R487 and 14:22 UTC)". FINDINGS.md row R487 (line 477) records only the V16_37 take, plus the ring drop and the two-pass rule. It does not mention H10_23 or D21_23, and there is no FINDINGS row for a 14:22 UTC pick. Fix: record the H10/D21 picks as their own ruling rows, or drop them from the R487 cite.

## Suggestions

S1. Fix the cost math and give the program total. Section 13 says "Expect per faction: 5 material agent runs, 6 detail agent runs and one lead run per wave", which reads as 11 agent runs plus a lead per wave. Wave 1 has no detail agents and Waves 2 and 4 have no material agents, so the real shape is 5 plus a lead (Wave 1) or 6 plus a lead (Waves 2/4) per faction per wave. Restate per wave and add the program total so Ryan sees the whole bill (roughly: Wave 1 about 36 runs, Waves 2/4 about 42, effects step 4 about 28, step 5 about 36, plus 1 to 2 review rounds each).

S2. State the faction order for the detail and effects waves. Wave 1 keeps the standing R411 order with Sunward last (R472). The plan says nothing about the order for Waves 2 and 4 or for effects steps 4 and 5. Recommend the same order throughout, or state a different one.

S3. Add a per-weapon layer applicability matrix. Beams (las, lance) have no muzzle flash or trail in the same sense as shells and missiles, and a missile body vs trail split needs a line between them. Say which of muzzle, body, trail, impact and shield response apply to each weapon before the agents start.

S4. Name the flash-counter and flame-cap check in the combined pass. The combined flash area is what the counter counts (effects.md section 1, R193: at most three big flashes a second by combined area), and the combined flame is what the 0.70 s cap limits. Say which probe runs (flash_area) and that the lead checks the sum across layers, not each layer alone.

S5. Fix the "R411 detail floor" cite. Section 13 agent 1 says "metal and roughness split, R411 detail floor". R411 (FINDINGS.md line 401) is the Ship Graphical Detail and Consistency Upgrade Plan (band-tiered export maps, ao_light_affect, authored_look). The surface-detail floor itself is ships.md section 0 rule 16 and issue 1517. Cite that instead.

S6. Give Wave 1 a VRAM and texture budget gate. Wave 4 carries the VRAM pass, but the Wave 1 bakes land first and the R411 bands (4096/2048/1024) are the budget. Check the pilot sheet against the bands before the bake is taken.

S7. Carry the rng-draw baseline note into the plan. NOTES.md section 5: the sparks layer burns rng draws so the other layers stay identical, and "baselines that count draws must know this". Step 1's frame-time baseline and any draw-counting check need that sentence, or a baseline taken with sparks off will misread.

S8. Name which factions have decals and stencils. Material agent 5 runs "where the faction has them" but the plan never says which factions those are. If a faction has none, the run is wasted; list them or fold the agent into coatings.

S9. Say the rebake shape. Section 13 says "PC rebakes are unchanged (about 33)" and "each agent changes its part of the kit, so every hull of the faction picks it up at its rebake". Confirm that means one rebake per faction after all its agents finish, not one per agent, since per-agent rebakes would multiply the PC queue time the plan claims is unchanged.

## Where I expect the legs to disagree

The verdict line is the likely split: B1 and B2 are structural enough that a leg could call this REQUEST CHANGES instead of APPROVE WITH CHANGES. I kept it at APPROVE WITH CHANGES because the pattern itself is proven and every blocker is a fix to the plan text, not a reason to stop the method. A leg could also demote B3 to a suggestion (the lead could arbitrate the overlap), or promote S4 to a blocker (the flash counter is a comfort rule, and an unnamed check is no check).

## Nits (one line, R479)

The "14:22 UTC" pick has no FINDINGS row; "several times the runs" for 2418 is unquantified; layered_effects_plan.md section 6 says the reviewers' notes "are folded in here" before those reviews exist.
