# Muse review: PR 2467, dress and strut fit checks (issue 2460)

Reviewed at pin 6d81e6f2 (branch codex/issue-2460, OPEN, unmerged). Issue 2487.
Legs: Rey (blind, first), DeepSeek, Qwen (Qwen4-Max), Grok, Hydrogen (Flash seat). Rey chairs.
Reviewed against R490, R492, R493. Research and review only (R451, R468).

VERDICT: APPROVE WITH CHANGES on 6d81e6f2.

The check design is strong and the chair upholds it against the three REQUEST CHANGES legs on their central point: 2b STRUT is a real structural test (an end must land on a piece that reaches the hull through something other than the connector under test), 2c DRESS works on mesh islands so merged plates are tested slab by slab, and 2d CROSS tying a blade to its own step by name is a design feature, not a loophole, because a step pairing cannot be inferred geometrically with confidence. What the PR does not yet show is reach: which sheets actually run these checks, and what happens to crossings on sheets that declare no pairings. The conditions are about proving the sweep covers the fleet the issue names, plus two small code items.

## Findings, blockers first

1. CONDITION (reach): fleet coverage of clash.run is not shown.
The sweep's fixes touch five factions' sheets (E11/E12/E13, IM5, S8, C10, A16/A18/A19/A20/KB1CC plus four kit part files), and the checks are shared and on by default inside clash.run. But the driver that invokes clash.run per sheet is not in the PR, and the issue asks whether the sweep catches overlapping plates and floating parts "on every faction". OBSERVED (the PR's file list); INFERRED (that an unlisted sheet could skip the check silently).
All five legs raise the evidence gap in some form. Condition: name the driver or hook that runs the fit check per sheet, or list the swept sheets against the full fleet so the uncovered set is visible. A sheet that never runs the check keeps its floating pieces silently, and nothing in this PR would notice.

2. CONDITION (reach): CROSS examines only declared pairings; undeclared crossings are not even counted.
godot/tools/clash.py 2d CROSS: a blade and its step are tied into one unit by name, hull plating crossings are counted instead of failed, and a sheet can opt a piece out with a stated reason (cross_ok). OBSERVED.
Hydrogen and Qwen make this their lead finding; Grok reads the same code as intended design. The chair's ruling: the pairing-by-name design stands (see the verdict), but a crossing on a sheet that declares no pairing currently passes unexamined and uncounted, which is the same silent-gap shape as finding 1. Condition: CROSS should at minimum count crossings it did not examine (per sheet, in the run output), so an undeclared crossing is a visible number, not an absence. If the Board prefers examination-by-default with opt-out, that is a bigger change and can be its own issue; the count is the floor.

3. MAJOR: the E12 frame skip and the lug width do not reconcile.
godot/tools/deathless_E12.py:34: "FRAME_GIVE = 3.0    # degrees: a bay frame this close to a strut end is left out (the lug is 0.36 wide)". OBSERVED (the comment); INFERRED (the geometry).
Blind leg and DeepSeek converge. At the arc radius (about 0.96) a 0.36-wide lug spans about 21 degrees of arc, so frames 3 to 10 degrees from a strut end still overlap its footprint; the sheet's own S3 note suggests the lug spans about 3 degrees each side, which contradicts the 0.36 width unless the width is radial, not along the arc. The PR quotes only the STRUT result ("8 of 8"), not CLASH for the lug and frame pairs. Fix: state the lug's along-arc width and what CLASH reported for those pairs.

4. MAJOR: the selftest never exercises the tolerance cap, a pipe, or a chain (all five legs).
godot/tools/clash_selftest.py: the run is at length 10.0, where the tolerances are min(0.05, 0.005 x 10.0) = 0.05, so TOL_K never binds; every connector case is a strut. OBSERVED.
The 0.5 percent cap is the rule that keeps craft honest, and pipe() and chain() are live connector kinds (IM5's pipes use sunk=True; chains appear in the fleet). The selftest's negative coverage is otherwise real (a merged plates object with one slab 0.3 off, a strut with a free end, a loose plate on that free end, blades crossing, rivets through a blade). Add one short-ship case where the cap binds and one pipe with a free end, so the two untested paths cannot regress silently.

5. MINOR: the 0.03 end slack is unscaled (Hydrogen, Qwen, DeepSeek).
The connector end slack is a flat 0.03 at every ship length, while the tolerances around it scale with length and are capped. OBSERVED from the code as pasted. On the largest hulls the slack is proportionally tiny and on craft it is proportionally large; either scale it like the tolerances or comment why it is absolute.

6. SUGGESTION: dive() in IM5 has no floor on its knee size (blind leg).
godot/tools/hegemony_IM5.py:479: "k_ = min(za - floor_a, zb - fb) * 0.5". OBSERVED.
An end below its floor makes k_ negative and inverts the knee. Both current uses are safe (ends 0.28 and 0.17 above the floor). Guard it or assert k_ >= 0 so a future pipe fails loudly instead of building inverted.

## Dropped at chair (checked against the pin)
- DeepSeek's lead finding, that a parts.py header documenting the checks was removed: a misread. At the pin the header in hegemony/parts.py (line 860 area) was replaced with the updated text, not removed. Dropped.
- The three REQUEST CHANGES verdicts' strongest form, that CROSS-by-name makes the gate optional: not upheld as stated. The gate runs inside clash.run for the sheets that run it; the gap is coverage and counting (findings 1 and 2), not an opt-in gate. Qwen's note that parts 2 to 4 "were not in my paste" is also recorded: the launch log confirms all parts were appended to its composer; the chair weights that leg's completeness claims accordingly.

## Verified holds
- 2b STRUT is not an endpoint test: the meta-graph requires the end to land on a piece that reaches the hull through anything but the connector under test, so a loose plate hung on a free end does not carry it, while a connector can itself be structure (E12's struts carry the open arc). A declared hull mass counts as structure in its own right (clash.py:430).
- 2c DRESS works on mesh islands, not objects, and its sealed-piece exception (a gland inside a closed housing of its own part) is narrow and named (clash.py:365).
- The thruster roll fix is right: d is ship +X projected onto the face with a +Y fallback on a fore-or-aft face, and THRUSTER_LONG picks the long axis per kit (kit.py:904). sunk=True is used only by IM5's two pipe runs and only the hegemony pipe() accepts it, so the kit.py forwarding cannot break another kit's pipe; chain() and strut() always set end, so no connector escapes 2b for want of an endpoint.
- The E11 stern rewrite is a fix at the cause: rows laid aft first, each blade's lift computed from the row behind it, blades capped at 86 percent of neighbour spacing, keepouts registered so no hull plate is laid under a blade. The sheet records before and after (64 crossings and 110 piercings before, 17 resting contacts after).

Not checked:
- No render or run was made for this review; the selftest was read, not executed, and no sheet was rebuilt, so the fit counts (E11's 17 resting contacts, E12's "8 of 8") are the PR's and the sheets' claims.
- The full fleet inventory (finding 1): only the PR's files were read, so a sheet that never runs the check would not appear here.
- The E12 lug's true along-arc width (finding 3): the diff does not settle the units question.
