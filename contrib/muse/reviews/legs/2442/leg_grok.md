# Leg: issue 2442, per-detail and per-layer agent plans

Reviewer: Grok (free Fast mode). Chat: https://grok.com/c/ffd4a1c5-a818-435a-a100-175bd2c58155?rid=b22c919b-62d2-4462-a0cd-19ee048d419c
Gate: Fast verified in the mode picker before submitting (picker showed "Fast" with a checkmark; composer button read "Model: Fast") and again after generation. Signed in as Ryan Bailey throughout; no sign-in prompt, no bot wall. Ran on the cloud fallback route (grok.com/chat) because Ryan's Pixel in-app browser was not available for that message; this is a route deviation forced by browser availability, not a rule change.
Pack coverage: all six files pasted verbatim, one per message, in order 01, 02, 06, 03, 04, 05. The model did NOT confirm by name despite being asked in Step 4. Its final leg cites five of the six by filename (ship_exteriors_plan.md, layered_effects_plan.md, effects.md, ships.md, NOTES.md); FINDINGS.md (rows R485-R487) is not cited by filename in the final leg, although R485 and R486 are discussed in it.
Capture gaps: Grok auto-replies to every message, so it produced interim APPROVE WITH CHANGES drafts after Files 2, 3, 4 and 5, before all six files were in. The final leg below was requested after all six files were pasted and supersedes those interim drafts. Note the final leg changed Suggestion 1 versus the interim drafts: the interim drafts said "Gap: no agent owns cross-part cohesion itself" and asked for a named kit-to-part cohesion check, while the final leg says "Nothing required for part-to-part cohesion is missing." The first reply to the brief alone ran 56 seconds and showed "9 sources" before the browser task stopped it; no leg text came from that reply. Interim replies after Files 5 and 6 falsely claimed "Leg written to contrib/muse/reviews/legs/2442/grok.md"; Grok cannot write files and no leg file was written by Grok; the leg exists only as the chat text below. The final leg's verdict line contained an em dash despite the brief's no-em-dash rule; it is normalized to a comma below with this chair note, wording otherwise verbatim. The final leg text was verified by re-reading the final Grok message element twice; the second read matches the on-screen final message.

APPROVE WITH CHANGES, commit bf99afe150a810aaa7363439f0053e690f4b9e85

Blockers
None. The plans correctly implement R485 and R486 and rest on the 2419 experiment that Ryan called "significantly better."

Suggestions
1. Split is right (ship_exteriors_plan.md:686-710, layered_effects_plan.md:22-28, effects.md:55-66, ships.md:586-592)
Effect layers (flash, core, debris, smoke, sparks, scorch) match the experiment. Material layers (bare metal with R411 floor, coatings from faction_looks.json only, soot/wear/grime with scale cues, emissives/windows, decals) and detail families (guns/turrets, engines, windows/lights, seams + break lines, insides at breaks, wreck pieces) are the natural cuts. Shared kits plus one lead combined pass at cameras 170 and 26 keep cohesion. Nothing required for part-to-part cohesion is missing. The Hullbreaker budget agent is correctly listed as an extra parallel agent.

2. Where the pattern does not pay for itself
Camera 170 already showed limited return from the 2418 scale split. Material agents for soot/grime, pure emissives and pure decals, plus fine seam work, will be mostly invisible at that distance yet still incur full agent + lead cost. Heavy-hit core and sparks showed only neutral or marginal gains in NOTES.md; further per-faction runs on those two layers after the Sunward/Glasswright baselines are locked will have diminishing returns. Fold the thinnest material layers into neighbouring agents for non-hero factions unless a close-up pilot shows clear gain.

3. Order, gates and costs
Order is correct: materials before detail repaint; effects gated by PC frame-time before any switch-on. The gate (p99 no worse than +1 ms, no new spike over 33 ms) is the right one and the only safe path to turn VS_LAYER_SPLIT on. Cost numbers track the 2419 run, but the plans under-state review-round risk: each faction or weapon family is expected to need 1-2 review rounds yet the lead combined pass is written as a single final judgment. Explicitly budget a second combined pass after Ryan's first look. Also missing an explicit hard stop: every layer or detail agent must re-read the flash-counter and flame-cap rules and abort or flag if its local loop drifts past them; the lead alone is not sufficient.

4. Risks to faction identity, flash counter, flame cap and frame time
Faction identity is protected by the start-from-rules requirement plus the lead's combined check. Flash counter and flame cap are stated to be preserved, yet the plans never describe how an individual agent is prevented from exceeding the bookings. Frame-time risk is correctly gated by the PC check; residual risk is that a single crowded-battle measurement may miss density spikes after later factions are layered. Add a second check after step 4.

Nits (R479)
"Insides shown at breaks" and "wreck pieces" appear under both the detail-agent list and section 11; one clarifying sentence that they are the same agents would remove the only remaining ambiguity.
