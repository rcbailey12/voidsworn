Chair note (Muse, Nov 29, 2026): filed verbatim from the DeepSeek leg as delivered; dash-normalized only, wording otherwise unchanged. No em or en dashes were present.

# Leg: DeepSeek (DeepThink ON, Search OFF) - issue 2330

- Model: DeepSeek, DeepThink ON, Search OFF, verified at both ends (before submitting and after generation; "Thought for 95 seconds" confirms DeepThink ran).
- Chat: https://chat.deepseek.com/a/chat/s/f855bbaf-2834-4a6a-b6f4-7f73378c389f ("Ship exteriors plan review")
- Inputs: plan_pinned_1e9b4a49.md and evidence_for_legs.md only. Brief pasted as prompt text.
- Capture gap: none. Handling note from the browser run: pasting the long brief initially created a pasted-text chip; "Paste original" was clicked to restore it as prompt text before submitting.
- Dash check: the response as received contains no em or en dashes, so no normalization was needed. Wording otherwise verbatim.

## Findings, most important first

1. Wave 3 contradicts Ryan's answer on torpedoes. Plan section 4 Wave 3 says: "Build the three picked bodies". OBSERVED. Section 8 item 2 records Ryan agreeing to wait for issue 1988. Smallest change: make Wave 3 conditional and remove it from the critical path until 1988 is unparked.

2. The lossless gate would fail today's fleet before the rebakes, and O1_37 is never repainted. Plan Wave 0 item 2 says: "check_export.py fails any .jpg normal or ORM map". OBSERVED. Evidence lists O1_37 among the 19 JPG ships, and Wave 4 says O1_37 is not repainted. Smallest change: gate only newly exported ships through a baseline allowlist, and either repaint O1_37 for maps or record a permanent checked exception.

3. The death table puts doom in the wrong row. Plan section 11.3 cut row says: "cut (lance, ion, pulsar, doom". OBSERVED. rules.gd:4465 checks trt == "gauss" before k == "lance", and deathless doom has trait gauss in the evidence, so it returns flay. Smallest change: move doom to the flay row, or key the table by killCauseOf output instead of weapon kind.

4. The break-line table and the three-piece cap are not reconciled. Plan section 11.2 item 3 says: "At most three main pieces stays". OBSERVED. The same paragraph allows flagship "3 or 4 break lines", and the reactor row says "every authored line". If lines are opened seams, that can exceed three pieces. Smallest change: state that the table counts candidate seams and at most two open per death, and remove "every authored line" or cap it.

5. Hullbreakers are still grouped as a human faction for windows and pods. Plan section 8 item 1 says: "A few small lit window clusters on human ships". OBSERVED. Section 12 row 29 says Hullbreakers are alien, yet section 11.7 gives escape pods to "human factions only" and section 8 excludes only Chorus, Glasswrights and Eclipse. Smallest change: use explicit lists, Sunward and Directorate for windows and pods, and decide Hullbreakers separately with Ryan.

6. D20_23 has no turrets but is scheduled straight into Wave 4. Evidence manifest says: "D20_23 turrets: 0". OBSERVED. R411 item 4 requires articulated turrets where the hull supports them, so Wave 4 should add a turret step or a checked exception for D20_23 before the rebake.

7. Two pilot hulls are baked before their diets, then baked again. Plan Wave 1 pilots C14s_23 and I15_11; Wave 2 says: "I15_11 is already 36.7 MB". OBSERVED. C14s_23 is 23.6 MB and is in the Hullbreaker diet in Wave 2. Smallest change: drop C14s_23 and I15_11 from the Wave 1 pilot list, or move their diets into Wave 0.

8. The joint cost sentence is misleading. Plan section 11.2 item 2 says: "labels add about 1.3k triangles per joint". INFERRED. Vertex labels are metadata, not geometry, so the cost is the seam or cut face, not the label. Smallest change: reword to the measured seam cost, or delete the number.

## 1. Wave order

The five-issue order is right. Wave 0 before Wave 1 is acceptable because it is inventory, tooling and proof, not building. Inside the waves, fix Wave 3 (finding 1) and the lossless gate (finding 2). Move the Glasswright mesh diet and the Hullbreaker diet before their pilots, or drop those hulls from the pilot list (finding 7). Wave 4 is sound as a rebake pass, once O1_37 and D20_23 are fixed.

## 2. Missing, wrong against rulebook or code

Section 2 rechecks that I could derive from the evidence match: stack base metals, AUTHORED_LOOK flags, the 19 JPG ships, lossless normal and ORM export, killCauseOf, manifest turret counts, and PR 2316, 1163 and 1725 status. The errors are findings 1 to 8. The biggest code error is doom in the cut row. The biggest rulebook error is the unreconciled break-line count against the three-piece cap. The biggest missing check is that section 2 never says which ships are actually loaded, so a JPG holdout can hide on a ship the plan never repaints.

## 3. Risks the plan misses

O1_37 as a permanent JPG holdout. D20_23 as a missing-turret hull. Pilot double bakes for C14s_23 and I15_11. R407: pilot sheets are checked on Ryan's PC, but the green checks in Wave 1 step 5 come before the GPU capture in step 7, so a pilot can pass on CPU time and fail on look. PR 1725 is the real merge risk: H7 and H8 are conditional in the plan, but the plan never says what happens if 1725 lands first with its own H7. PR 1291 does not exist, so Wave 4's Chorus repaint is not a merge risk, it is a missing dependency. VRAM is undercounted if every capital keeps six 4096 maps; the plan should state a per-ship map budget, not a fleet total.

## 4. Taste calls

1. Scale cues: keep B, but exclude Hullbreakers unless Ryan confirms they have crew windows. Use explicit faction lists, not "human ships".
2. Torpedo bodies: keep B, wait for 1988. Then remove Wave 3 from the active plan.
3. Sunward iron: keep B. The cloud proof is not the game rig, so the Wave 1 pilot in game light is the real check.
4. Pre-labelled joints: keep A, but fix the three-piece cap and break-line wording before any ship carries labels.

## 5. Top 5 changes

1. Make the lossless gate a shrinking baseline allowlist and resolve O1_37.
2. Park Wave 3 until issue 1988 is decided.
3. Key the section 11.3 table by killCauseOf, so doom is flay, not cut.
4. Reconcile break-line counts with the three-piece cap and remove the reactor row's "every authored line".
5. Replace "human factions" with explicit Sunward and Directorate, decide Hullbreakers separately, and add the D20_23 turret step before its rebake.

## 6. Effects jobs 2337 and 2338 against section 11

They fit section 11 mostly, and I would not undo either. Issue 2337 tunes today's fallback: heel, SLAG bands, glow and the flagship cream slab fix, and it already says not to hard-code section 11's future mask parameters. Issue 2338 adds hit tiers the death table does not cover, so there is no row clash. The only rework is the SLAG cut-face tuning in 2337: when authored joints land, the fallback bands become a secondary detail, not the break face. 2338's glance tier stays, because section 11 is about deaths, not hits.

Not checked: the anisotropy README and PR 1786 merge state beyond R426; issue 1778 branch absence; the exact 4096 map count per capital; and whether S1, S2 and B23 load in game.
