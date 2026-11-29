# Ship exteriors plan: three open calls for Claude's recommendation (issue 2330)

Ryan asked Muse to hand these three calls to Claude as they stand, for Claude's recommendation. Ryan will review the recommendation before anything is decided. The chaired review is at `contrib/muse/reviews/ship_exteriors_plan.md` (findings 4, 6 and 7 cover these three); the plan under review is `contrib/opus/plans/ship_exteriors_plan.md` at commit `1e9b4a49` on branch `opus/issue-1778-plan`. Please record the recommendation on issue 2330, with reasoning per call.

## 1. 1908: re-export only, or full rebakes in Wave 4?

What 1908 actually is: 19 of 48 installed ships still carry JPG normal or ORM maps (all 5 Hullbreaker hulls plus KB1CC, H4_11, H7 to H9, O1_37, S1, S2, HF1D, V17_37, V18_51, SF3, SB4, B23_51). The exporter already writes PNG (export7.py:623), and check_export does not fail JPG maps, so they have just sat there. Issue 1908's own scope is re-export only, no rebake.

What the plan does: Wave 4 says "1908 was 're-export only'. Under this plan, every ship not already rebaked in Waves 1 and 2 is rebaked on its faction's accepted V2 stack and exported at its band, which covers 1908's re-export and also clears every JPG map." That is about 23 PC ship jobs plus any not-yet-replaced hulls, 2 to 3 review batches, and one scene gate run. Section 7 records it as housekeeping: "1908's done-when widens to Wave 4."

The two options:

- Re-export only: cheap, and 1908 closes fast. Re-export the 19 JPG ships' maps as PNG at their bands (4096/2048/1024 by length, PR 1724). No new look work, no bake time beyond the export. O1_37 stays as-is either way, it is the teaching station, kept on purpose. The V2 look still reaches those hulls later through the normal wave work.
- Full rebakes: 1908 does not close until Wave 4 finishes, but every remaining hull lands on its faction's accepted V2 stack in one pass, so nothing gets touched twice. The cost is PC time, about 23 ship jobs on Ryan's 5080, and the plan admits per-ship PC time is unmeasured until one timed export in Wave 0. It also means a faction's V2 stack has to be settled before its Wave 4 rebakes, or those hulls get rebaked twice.

Chair's take: the widening is a reasonable plan, but it was filed as housekeeping, not a call. If Ryan says re-export only, Wave 4 shrinks to the VRAM proof plus the strike craft diet, and 1908 closes early.

## 2. Wave 1 faction order: the plan's Sunward-first, or the standing R411 Sunward-last?

The plan's order (line 110): Sunward (players see it first), Directorate, Hullbreakers, Glasswrights, Eclipse (PR 2316 has merged), Chorus (stack only, its ships are rebuilt in 1291).

The standing order (ships.md section 10 item 3, R411): Sunward last, "at its next fleet update", after Eclipse, H4_11, I8_37, Chorus, Hullbreakers.

Ryan's Nov 29 order fixed the five issues (1778 first, and so on), not the faction sequence inside 1778, so the plan silently replaces a standing R411 order. That is the finding, not that either order is wrong on its merits.

The two options:

- Sunward first: the faction players see most gets the new look first, and the Vigil pilot (V16_37) is the proof. But the Sunward pilot cannot bake until its turret job exists (V16_37 shows 0 turrets, no live issue behind it), and Sunward's step 1 numbers are wrong anyway (0.80 to 0.92 metal contradicts Ryan's pick B), so the first stack out the door starts with a rewrite either way.
- Sunward last (R411): follows the standing order. Eclipse goes earlier and its stack is furthest along, since PR 2316 already merged the brightness fix. The Sunward pilot then lands after the pipeline has proven itself on other factions, and the turret job gets built while other factions bake.

Chair's take: either order works, reconcile the two in the plan or record Ryan's re-order explicitly. The problem is the silent swap, not the sequence.

## 3. Hullbreaker lit windows: exclude them, or keep a dim salvage-light variant?

What Ryan picked: section 8 item 1, pick B, "a few small lit window clusters on human ships, grouped at the bridge and crew blocks, never a row along the side." The plan reads that as Sunward, Directorate and Hullbreakers ("not on Chorus, Glasswrights or Eclipse"). Section 12 row 29 flags the alien problem as "Not checked" and keeps the pick for those three anyway.

What the record says: factions.md:159, the Hullbreaker Never, is "clean symmetry, bright light, fresh paint." And live factions.md (issue 1990) describes Hullbreaker beings as "plate-faced and furred" alien hunters. So the plan's "three human factions" framing is wrong twice over: they are not human, and bright light is a Never.

Why it matters: lit window clusters are the strongest "this is huge" cue, which is why Ryan picked B, and they are the main scale cue at camera 170. Wave 1's acceptance bar demands frames, recess depth, and housings, no toy blocks.

The two options:

- Exclude (the chair's safe default): clusters on Sunward and Directorate only. Hullbreakers keep running lights, stencils, and hull numbers from the same cue list. Cleanest against the Never, but Hullbreakers lose their strongest scale cue and lean on weaker ones.
- Dim salvage-light variant (Qwen and Gemini's position): irregular salvaged slits, dim and mismatched, never uniform galleries. Keeps some window-scale cue on the faction that needs it most, but "dim" has to be enforced in the kit or it drifts back into bright light and breaks the Never in practice.

One separate small correction either way: the plan's step 2 adds vent louvres as cue 7, which Ryan did not pick (he took cues 1 to 6).

## Out of scope for this ask

Calls A (cold hulks, the kill lottery) and C (more than three main pieces) are still open and stay with Ryan; no recommendation is asked on those here.

## What Claude is asked for

A recommendation on each of the three calls above, with the reasoning, grounded in the plan and the cited files. Nothing in this note changes the review's verdict (GO WITH CONDITIONS) or its findings.
