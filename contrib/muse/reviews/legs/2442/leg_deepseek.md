# Leg: issue 2442, per-detail and per-layer agent plans

Reviewer: DeepSeek (DeepThink ON, Search OFF). Chat: link kept in the private review record (removed for the public repo, Artoo on PR 2450).
Gate: DeepThink ON and Search OFF, verified visually before sending anything and again after generation. Before sending, DeepThink was blue (ON) and Search was white/black (OFF). After the final leg generation, the composer still showed DeepThink blue (ON) and Search white/black (OFF). The accessibility "checked" field was unreliable (it read false for both toggles); the visual state is the reliable indicator. In the new chat Search was ON by default (blue), so the browser task turned it OFF before sending. The first click on DeepThink did not toggle it; a second click turned it ON. Signed in on the owner account throughout. No block or sign-in prompt.
Pack coverage: all six files confirmed read by name in the final response (01 ship_exteriors_plan section 13 lines 680-726, 02 layered_effects_plan whole file, 06 NOTES_2419 whole file, 03 effects section 1 lines 6-69, 04 ships section 3 lines 572-599, 05 FINDINGS R485-R487 lines 475-477). All six pasted verbatim, one per message, in that order. No length warning appeared on any paste.
Capture gaps: after the brief alone was sent, the model immediately produced a premature brief-only "REQUEST CHANGES" response claiming the review was blocked by the missing pack, before any pack file was pasted; superseded by the final leg after all six files were pasted, as instructed in Step 4. Each long paste first became a .txt attachment chip in the composer; the browser task clicked "Paste original" each time to convert it back to message text before sending, so the files were sent as text, not as attachments. The send click for file 2 first hit the attach button instead of send, leaving the text unsent in the composer for about two minutes; it was then sent with the send button, and the model acknowledged it. No file content was lost. The model auto-generated a leg immediately after file 6 was pasted, before the Step 4 prompt; the Step 4 prompt was then sent asking it to confirm the six files by name and write the final leg. The leg below is that final Step 4 leg, which the model said supersedes all preliminary responses. The model states in the leg that it cannot write repository files, so this is the leg body for the chair to fold into contrib/muse/reviews/agent_approach_plans_1130.md and contrib/muse/reviews/legs/2442/. Wording verbatim; no em dashes in the leg text.

Confirmed six files read, by pack name:

1. 01_ship_exteriors_plan_section13.md, contrib/opus/plans/ship_exteriors_plan.md lines 680-726, section 13
2. 02_layered_effects_plan.md, contrib/opus/plans/layered_effects_plan.md, whole file
3. 06_NOTES_2419.md, contrib/opus/experiments/layer_split_fx/NOTES.md, whole file
4. 03_effects_section1.md, docs/playbooks/effects.md lines 6-69, section 1
5. 04_ships_section3.md, docs/playbooks/ships.md lines 572-599, section 3
6. 05_FINDINGS_R485-R487.md, contrib/opus/FINDINGS.md lines 475-477, rows R485 to R487

Final leg, superseding all preliminary responses. Delivery note: this seat cannot write repository files, so this is the leg body for contrib/muse/reviews/legs/2442/ and for the chair to fold into contrib/muse/reviews/agent_approach_plans_1130.md.

REQUEST CHANGES. Commit read: bf99afe150a810aaa7363439f0053e690f4b9e85.

DeepSeek leg, DeepThink ON, Search OFF, verified before and after generation. Blind leg; no other review or leg read. No code or plan edits made.

Blockers

1. Wave 1 material agents are scope beyond the ruling, and two agents own windows. contrib/opus/plans/ship_exteriors_plan.md:686-691 (section 13, Wave 1 items 1 to 5) adds bare metal, coatings and paint, soot wear and grime, emissives and windows, decals and stencils. R486 names only detail families, contrib/opus/FINDINGS.md:476, and docs/playbooks/ships.md:572-599 section 3 carries only the six detail families. No ruling row authorizes material layer agents for exteriors. Item 4 "emissives and windows" at ship_exteriors_plan.md:690 also overlaps detail agent 3 "windows and running lights" at ship_exteriors_plan.md:697, so one part of the kit has two owners and no stated boundary. That is a cohesion break by construction, and the split is not the split Ryan approved.

2. The exteriors pattern has no camera-170 evidence, and the cited evidence runs against it. ship_exteriors_plan.md:705-707 (Costs) asserts 5 material plus 6 detail plus one lead run per faction per wave. FINDINGS.md:476 records the 2418 result as "cost several times more runs for little change at camera 170". The only exteriors outcome quoted at ship_exteriors_plan.md:692 is the Sunward V16_37 paint bake, which is R487 (FINDINGS.md:477) and a bake, not a per-detail agent read. NOTES.md shows four of six layers clearly better for effects only. Nothing in the pack shows a per-detail agent improving a ship at camera 170 or 26, so the plan spends the runs before showing the read.

3. Costs do not reconcile across the pack. contrib/opus/plans/layered_effects_plan.md section 3 step 5 lists nine weapons times five layers (muzzle, body, trail, impact, shield response); section 4 of the same file says "4 to 6 layer agent runs, one lead run" per weapon family. Those cannot both be true unless layers are batched, which is not stated. ship_exteriors_plan.md:705-707 says "one lead run per wave" while Waves 2 and 4 are one item, and "6 detail agent runs" while item 6, wreck pieces, is Wave 5. NOTES.md "Cost of the method" gives 6 layer runs at about 200 to 250 thousand tokens each for three effects, a scale the ship plan does not carry. The chair cannot check the budget Ryan is being asked to accept.

4. The frame-time gate is under-specified and is not repeated at switch-on. layered_effects_plan.md section 3 step 1 sets "p99 frame time no worse than off by more than 1 ms; no new spike over 33 ms" with no baseline capture named, no PC job named, no repeat count, and no derivation of 33 ms, which is a 30 fps frame and does not follow from a 1 ms delta. Step 3 done-when is "all checks green with the default on; look bench at 170 and 26 matches the after clips", a look gate only; the frame-time gate is not restated there. docs/playbooks/effects.md:6-69 R485 says only "after a PC frame-time check with every layer on passes". NOTES.md says the crowded 20-ship pass never finished shader warm on the software renderer, so the case most likely to spike is exactly the case not yet run. As written the gate is either unpassable or passable by choosing the run.

5. The flash counter and the flame cap are asserted but gated nowhere in the order. effects.md:6-69 sets the area rule (at most three big flashes a second by combined area in a 10 degree window) and the flame cap (no flame or hot core longer than 0.70 s, none at full heat longer than 0.25 s). layered_effects_plan.md section 2 and effects.md R485 both say the layers stay inside them. No step in layered_effects_plan.md section 3 checks either with the default on, and NOTES.md "Frame budget" says "not measured". Step 5 stacks muzzle, impact and shield response on one volley, the case most likely to break the three-flash rule, and nothing tests it.

6. The exteriors plan puts detail agents on the cloud queue the evidence says gave too few looks. ship_exteriors_plan.md:708 says material and detail agents "run in the cloud with cloud Blender" and "the agents add cloud runs, not PC time". NOTES.md "Cost of the method" and "Next" say each layer agent got only two or three looks and the method should be rerun "on the PC queue so each layer agent gets more than two or three looks". effects.md:6-69 R485 agrees, "rollout to the other factions and hit types runs on the PC queue so each layer agent gets GPU clips", and layered_effects_plan.md section 3 moves clip renders to the PC queue after step 1. ships.md:572-599 G also requires the look bench at 170 and 26 on the PC with new builds. The exteriors plan adopts the method on the queue the evidence says was too thin, so the stated cost buys fewer iterations than the pilot that justified the method.

7. Glasswright ring ownership is unresolved and step 7 may be the only place the fix lives. layered_effects_plan.md section 3 step 7 still carries issue 2438, "Glasswright death front ring dropped, hard edge fixed", ordered after step 6 "later job". NOTES.md "Findings outside the experiment" says the flash layer drops the ring on Glasswrights and below camera radius 100, but "today's path still has it"; "Follow-up r3" says the shafts are gone. FINDINGS.md:477 R487 already ruled "drop the grey death front ring on Glasswrights (its hard edge gets fixed too)". Either step 7 is redundant or it is the only tracked home of the ring drop, and the order does not say which. As written the ring fix is either double owned or unowned.

Suggestions

Name the PC frame-time job and the baseline capture in layered_effects_plan.md section 3 step 1, fix a repeat count, derive the spike ceiling from the target frame rate, and repeat the gate in step 3 done-when.

Add a flash-counter and flame-cap check to the switch-on step, using the PROBE_FLASH path named in effects.md section 1, with a crowded battle and several ships failing at once.

Reconcile the cloud and PC wording between ship_exteriors_plan.md:708, effects.md R485, layered_effects_plan.md section 3 and NOTES.md.

State the order between material and detail agents and the rebake dependency, since a detail agent that changes kit geometry after a material bake invalidates the bake.

Decide whether material layer agents are in scope at all, and if not, cut Wave 1 to the detail families R486 names.

Give windows and running lights a single owner, or state the boundary between the material emissive agent and the detail windows agent.

Add sparks, debris and scorch to the weapon layer list in step 5, or say why they are omitted; those three carried much of the 2419 read.

Name which agent owns hangars, landing gear, antennas and cockpit interiors, or state they are out of scope, so the six detail families are provably the whole ship.

Wire per-detail agent output into ships.md G, H and I so publish still waits on Ryan's yes, and say how many detail agents can be in flight before the combined pass.

Where the legs disagree: cannot assess. This blind leg has not read the Rey leg or any other leg; the chair reconciles.

Nits (R479): section 13 labels the detail list "six detail agent runs" while item 6 is Wave 5, and costs "Waves 2 and 4" as one wave; label drift only.
