# Muse review: PR 2481, one size law (issue 2471)

Reviewed at pin c2bcaadb (branch opus/issue-2471, OPEN, unmerged). Issue 2487.
Legs: Rey (blind, first), DeepSeek, Qwen (Qwen4-Max), Grok, Hydrogen (Flash seat). Rey chairs.
Reviewed against R490, R492, R493. Research and review only (R451, R468).

VERDICT: APPROVE WITH CHANGES on c2bcaadb.

The one-law claim holds at the pin: the ladder math checks out against SIZE_CURVE, no size-law copy remains in game code, and every call site reads the single table. The changes below are one merge condition, one cross-PR constant conflict that is not this PR's defect alone, and one solver question three legs raised. A correction to the pack first: the pack summary's figures are the superseded first curve. The pin ships the raised ladder (frigate 10.26, destroyer 15.00, cruiser 17.30, battleship 20.00, top tier 29.0 to 32.0, slide limit 8). The pin diff governs.

## Findings, blockers first

1. CONDITION: the no-overlap claim rests on size_law_check, which must be green at the pin before merge.
godot/render/rest_pose.gd, solve(): returns the first pose with gap >= MARGIN (1.2), but when nothing clears it returns its best-effort pose; a sub-MARGIN pose means the drawn hulls still overlap in the plane and only the altitude bands separate them. OBSERVED.
That fallback is the design (the header says so), which makes the check the proof, not the solver: size_law_check is built to be it (all facing pairs, flagship crowds, station rows at gap >= 0.0). No leg ran it (no Godot run in this review) and the PR's check output was not in the pack. Condition: confirm size_law_check and scale_check green at c2bcaadb before merge. If either fails, this verdict becomes REQUEST CHANGES.

2. CROSS-PR: SQUADRON_K 0.9 in this PR, 0.9 in PR 2502, 1.0 in R500's text. A Board/Ryan call, not a defect inside 2481 alone.
godot/render/hull_table.gd:38: "const SQUADRON_K := 0.9". OBSERVED.
The blind leg flagged 0.9 against R500's recorded 1.0 and all four external legs followed that framing. The chair corrects it with the 2515 pack's evidence: PR 2502 also ships 0.9, because 1.0 failed the Hullbreaker and Glasswright wings after this PR's wing-span row merged. So the two PRs agree with each other; the open conflict is R500's text (1.0) against both implementations (0.9). That is a sequencing call for the Board and Ryan: either R500's text is amended to 0.9, or both PRs move together. What is not optional: the wing gate in size_law_check must be re-run at whichever value lands, since the span margin is thin (at 0.9 the wing sits under the 0.8-of-frigate gate the constant's comment cites).

3. MAJOR (confirm): station clearance is measured to a square box, and stations have no band backstop.
godot/render/rest_pose.gd station rows in size_law_check: gap >= 0.0 "to the station box". OBSERVED (check design); INFERRED (runtime consequence).
DeepSeek, Qwen and Hydrogen converge. Ships that cannot clear each other still separate by altitude band; a station has no band, so a best-effort sub-zero pose against a station is a drawn overlap with nothing behind it. The check measures to the station's square box rather than its hex footprint, which is conservative on the corners and exact nowhere. Ask: confirm the box is the intended obstacle shape for stations (if the station's drawn shape is its box, this closes), and that the station rows in the check cover the worst facing, since there is no second line of defence.

4. MINOR: the "each step at least 15 percent" rule text vs the carrier step.
FINDINGS R496 ladder: cruiser 17.30 to carrier 18.13 is a 4.8 percent step. OBSERVED.
R496 requires the carrier between cruiser and battleship, which forces a sub-15 step somewhere; the ladder's named class steps (frigate to destroyer x1.46, destroyer to cruiser x1.15, cruiser to battleship x1.16, battleship to top tier x1.45 to x1.60) all clear 15 percent. The rule text should say which steps the 15 percent binds (the blind leg verified every figure in size_ladder.md's Now table against the curve). One-line text fix, in this PR or in 2501's rewrite of the same lines.

5. MINOR: set_rest's first-pose fast path drops bob and the guard offset (blind leg).
godot/render/ship_view.gd, _apply_rest_now vs _step_motion's settled branch. OBSERVED.
The fast path composes _rest_xf() with the bare hull base; the settled branch adds bob and _guard_local_offset. The next _step_motion restores both, so it is at most one frame at spawn, but the first drawn frame can show the hull without its guard offset. Compose the same transform in both paths.

6. MINOR: the hull_table comment overstates the small-ship rule by 1.3 percent (blind leg).
hull_table.gd: "Small hulls draw SHIP_K times their class length". The curve gives 15.0/9.5 = 1.579x, not 1.6x (frigate draws 10.26, not 10.40). OBSERVED. scale_check's ratio rows allow 0.95 to 1.0 and land at 0.9865 and 0.9868, so the PR knows; one word ("about SHIP_K") fixes the comment.

## Dropped at chair (checked against the pin)
- Qwen's shipyard gantry parse concern: shipyard_gantry_test.gd:10 already has the HullTable preload const at the pin. Dropped.
- The scale.md blast/flash "Today" concern (DeepSeek, Qwen, Hydrogen in part): the blind leg re-derived the Today figures from live constants on main (blast frigate 5.95 = BIG_HIT_RING 7.0 x VIS_K_HIT 0.85; flash values from CORE_FLASH_PX), so the columns track their sources. Carried only as a note: regenerate scale.md from the same constants when 2501 rewrites the ladder, so the doc cannot drift silently.

## Verified holds
- Ladder math verified against SIZE_CURVE [[0,0],[9.5,15],[14.5,17.3],[21,20],[26,29],[31,32]]: every class figure in size_ladder.md's Now table matches, the carrier sits between cruiser and battleship as R496 requires, and the top tier runs 1.45 to 1.60 battleships.
- No size-law copy in game code: SHIP_K outside hull_table.gd appears only in the before/after tool (which deliberately reads the single constant for the "before" picture) and in scale_check's ratio row (which reads the constant rather than restating the law). Every game call site uses HT.drawn, drawn_length or craft_length. The literal 1.6s elsewhere in the touched files are a death-hold duration and a guard blend rate, not lengths.
- Rest-pose wiring order is right: _set_rest_band solves the pose before computing the band from the drawn pose; _nudge_neighbours only applies a pose that clears; the ghost carries the preview's rest pose; move paths clear the old hex's pose first.
- The solver's obstacle filter is sound: its reach bound (half extents + SLIDE_MAX 8.0 + 1.0, plus the obstacle's own extents) cannot drop anything that could touch the hull, and the candidate list tries the rules pose first, so a hull that already clears does not twist or slide for nothing.
- R497 note (not this PR): the two-hex top tier is issue 2501's job, built on this PR; the RULEBOOK 7.10a text and size_ladder.md will be rewritten again there. Recorded so nobody demands R497 here.

Not checked:
- size_law_check and scale_check were not run for this review (finding 1 is the merge condition for exactly that).
- The PR's own check output and any Astra review thread were not in the pack.
- R492/R493: drawn size only; the blast and flash sizes re-derive from the drawn hull through the existing scale tables, and no effect authoring or weight-table change is in the diff.
