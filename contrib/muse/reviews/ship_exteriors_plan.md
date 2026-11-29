# Ship exteriors plan review (issue 2330)

Chaired by Muse, Nov 29, 2026. Review target: `contrib/opus/plans/ship_exteriors_plan.md` at commit `1e9b4a49` on branch `opus/issue-1778-plan` (520 lines). The branch has since moved to `839a4a81`; this review reads only `1e9b4a49`. Checked against live main `2856227f` through the evidence file and the blind leg. Planning only (R465). No concept pictures (R451).

## Summary for Ryan

The plan's order and its section 11 damage design hold up under five independent legs, but the review found ten things to fix before any wave is briefed, led by one wrong cell in the death table and two sections that went stale within a minute of the pin. Doom kills are flay, not cut, on live code, so the 11.3 table would fail its own per-row test. Section 5 still routes reviews through R467, which R469 superseded one minute after the pin, and Wave 1 step 1 still starts Sunward from the 1778 metal numbers your pick B already rejected. Three questions need you (below), and calls A and C are still open.

## Verdict

GO WITH CONDITIONS. Fix findings 1 to 10 in the plan before Wave 0 is briefed. Nothing in the findings changes the wave order, the section 11 design, or your three answered taste picks. The plan's section 12 fold-in of the Nov 28 package is sound and the legs found no repeat of the Artoo, Duet or Neon findings; what they found is what those three missed.

## Legs

| Leg | Model verified | Chat | Notes |
|---|---|---|---|
| Rey (blind) | Read pinned `1e9b4a49`, checked against main `2856227f` | n/a | Pack plan copy is the first draft and does not match the pin; leg uses the pin throughout |
| DeepSeek | DeepThink ON, Search OFF, both ends | https://chat.deepseek.com/a/chat/s/f855bbaf-2834-4a6a-b6f4-7f73378c389f | No capture gap |
| Qwen | Qwen4-Max, selector before, header after | https://chat.qwen.ai/c/42b44565-ad6c-4079-b156-6be00aac43d0 | Single response, no comparison mode |
| Gemini | Hydrogen, UI-verified both ends | https://gemini.google.com/app/f1c22569b70c36cd | Picker offered Auto, Hydrogen, Neon, Carbon, plus a Thinking submenu; no Flash anywhere. Per your Nov 29 ruling Hydrogen substitutes for the Flash seat. The model wrote "Gemini Flash" in its own gate text; the UI evidence governs, Hydrogen ran. Answered only three of the four section 8 taste calls (item 4 missing) |
| Grok | Grok free, Fast mode, both ends | https://grok.com/c/bf4860e4-0380-4105-8533-fdf1f7840c61 | Signed in, no bot block, both files attached |

## Findings

### 1. Doom is flay, not cut

- File: `contrib/opus/plans/ship_exteriors_plan.md:392` (section 11.3)
- Quote: "cut (lance, ion, pulsar, doom; turbo and hturbo by id)"
- Status: OBSERVED
- Four legs agree (Rey, DeepSeek, Qwen, Gemini). Live code: deathless `FAC_WTRAIT` gives doom the gauss trait, and `killCauseOf` checks gauss before lance (`godot/rules/rules.gd:4465`), so a doom kill returns flay on main today. Section 12 row 11 claims the table was checked against `tables.json`, but the `FAC_WTRAIT` layer was missed.
- Smallest change: move doom to the flay row ("flay (gauss, nlance, doom)") and key the table and its per-row tests by `killCauseOf` output, not by weapon kind.

### 2. Section 5 still routes reviews through R467, which R469 already superseded

- File: `contrib/opus/plans/ship_exteriors_plan.md:222` (section 5)
- Quote: "R467 route: Astra, Neon, Muse (with its free-model legs) and DeepSeek"
- Status: OBSERVED
- `R469` landed Nov 29 15:57 UTC, one minute after the pinned commit (15:55:50Z), and `docs/RULEBOOK.md` 3.13 records R467's every-PR route as superseded. The narrowed route is exactly the plan's own pick for call B, so call B is decided, not open. Section 9's table also omits the DeepSeek 2343 review (Qwen).
- Smallest change: rewrite section 5 to the R469 route (all four seats on the plan and the first PR of each kind, then Neon plus Artoo), mark call B decided, and add the DeepSeek row to section 9.

### 3. Wave 1 step 1 starts Sunward from the 1778 metal numbers pick B rejected

- File: `contrib/opus/plans/ship_exteriors_plan.md:115` (Wave 1 step 1)
- Quote: "Sunward forged iron 0.80 to 0.92 metal with matte soot recesses"
- Status: OBSERVED
- Three legs agree (Rey, Qwen, Gemini). Section 8 pick B says keep today's brightness with metal only on edges, bolts and brass, and the section 10 cloud proof settled B (body iron metal .55, worked iron .90). A worker following step 1 bakes the rejected look first.
- Smallest change: rewrite the Sunward step 1 targets to pick B and keep 0.80 to 0.92 as the rejected C reference.

### 4. Hullbreaker lit windows break the faction Never, and Hullbreakers are not human

- File: `docs/playbooks/factions.md:159`
- Quote: "Never: clean symmetry, bright light, fresh paint."
- Status: OBSERVED
- Four legs flag this in some form (Rey, DeepSeek, Qwen, Gemini). Section 12 row 29 left it "Not checked" as not conclusive in a quick read; it is now checkable and goes against the plan. Live `factions.md` describes Hullbreaker beings as plate-faced and furred alien hunters (issue 1990), so the plan's "three human factions" framing is wrong, and bright clean clusters would break "never bright light".
- Smallest change: lit window clusters on Sunward and Directorate only; Hullbreakers keep running lights, stencils and hull numbers. Chair note: Qwen and Gemini would keep a dim, mismatched salvage-light variant for Hullbreakers instead of excluding them outright. That variant is a question for Ryan, listed below.

### 5. The INSIDE_TINT lift is ordered without the Law 2 guard PR 1763 proved necessary

- File: `contrib/opus/plans/ship_exteriors_plan.md:66` (section 3, R416 row)
- Quote: "lift `INSIDE_TINT` toward 0.55 for Navy and Hullbreakers"
- Status: OBSERVED
- The cohesion standard's Law 2 records that PR 1763 raised `INSIDE_TINT` from 0.18 to 0.55 and passed kit.py schematic colors into final materials, turning Chorus organs into neon lightbulbs and leaking teal archive tint into Eclipse. The fix is to decouple `inside_material()` from kit.py schematic colors first. The stacks on main still read 0.18 (Navy, Hullbreakers) and 0.20 (Eclipse), and the plan never mentions Law 2.
- Smallest change: make the Law 2 decoupling a Wave 0 or Wave 1 precondition of the lift, and state the lift applies only through the authored interior role tables.

### 6. The Wave 1 faction order contradicts the standing R411 order

- File: `contrib/opus/plans/ship_exteriors_plan.md:110` (Wave 1)
- Quote: "Sunward (players see it first), Directorate, Hullbreakers, Glasswrights, Eclipse (PR 2316 has merged), Chorus"
- Status: OBSERVED
- `ships.md` section 10 item 3 orders the authored-look rollout with Sunward last, after Eclipse, H4_11, I8_37, Chorus and Hullbreakers. Ryan's Nov 29 order fixed the five issues, not the faction sequence inside 1778, so the plan silently replaces a standing R411 order.
- Smallest change: reconcile the two orders in the plan, or record Ryan's re-order of the faction sequence. This is a question for Ryan, listed below.

### 7. The plan widens 1908 from re-export only to full rebakes without a Ryan call

- File: `contrib/opus/plans/ship_exteriors_plan.md:249` (section 7)
- Quote: "1908's done-when widens to Wave 4"
- Status: OBSERVED
- Issue 1908 states its scope is re-export only, no rebake. Re-export alone would clear the JPG maps, since export7 already writes PNG; the rebakes are the 1778 look, not 1908's scope. Section 7 records the widening as housekeeping, not a call.
- Smallest change: put the widening to Ryan as an explicit call before Wave 4 is briefed. This is a question for Ryan, listed below.

### 8. Glasswright joint faces apply the shell rule to the inside, against 5.4 and Ryan's wreckage pick

- File: `contrib/opus/plans/ship_exteriors_plan.md:401` (section 11.3 colour rule)
- Quote: "fused pearl glass, colour only at the seams"
- Status: OBSERVED
- RULEBOOK 5.4 says Glasswright insides are pale pearl glass, with light cores and room crystals glowing amber, violet and green inside the area-light budget, and Ryan's Nov 24 pick was "Pearl glass with glowing colour". R431's seam rule governs the intact shell; a cut face is an inside. The row 13 colour fix overcorrected into a new identity error.
- Smallest change: Glasswright joint faces and debris use the 5.4 interior (pale pearl, glowing amber/violet/green cores inside the area-light budget); keep "colour only at seams" for the shell only.

### 9. Wave 3 builds the torpedo bodies against Ryan's wait-for-1988 answer

- File: `contrib/opus/plans/ship_exteriors_plan.md:168` (Wave 3)
- Quote: "Build the three picked bodies"
- Status: OBSERVED
- Section 8 item 2 records Ryan agreeing the bodies wait for issue 1988, and nothing fires them today: hegemony, chorus and deathless have no torpedo in `FAC_WTRAIT`. Three legs agree (DeepSeek, Qwen, Gemini).
- Smallest change: mark Wave 3 parked and conditional, and remove it from the critical path until 1988 is unparked.

### 10. The two turret gaps the plan names have no live home before their pilots and rebakes

- File: `contrib/opus/plans/ship_exteriors_plan.md:137` (Wave 1 step 5)
- Quote: "a small build job of their own before its pilot bake"
- Status: OBSERVED
- V16_37 turrets are 0 in the manifest. R411 P3 named the job issue 1685, which is closed while the gap stands, and the plan names no issue. D20_23 turrets are also 0: issue 1422 was supposed to cover it, PR 2316 merged without touching it, and Wave 4 repaints D20_23 without mentioning the turret. Baking the Sunward pilot before the turrets exist forces an immediate rebake.
- Smallest change: name the issue for V16_37 (reopen 1685's turret half or file a new one) before the Sunward pilot is briefed, and add the D20_23 articulated turret to its Wave 4 rebake or file it as its own job.

## Taste calls in section 8 (all four answered by Ryan)

All five legs agree with Ryan on items 1, 2 and 3, with the caveats carried in the findings above. Item 1 (scale cues, pick B): agree, with the Hullbreaker caveat in finding 4; clusters at bridge and crew blocks are the strongest size cue without a naval row, and the Wave 1 acceptance bar (frames, recess depth, housings, no toy blocks) is the right guard. Item 2 (torpedo bodies, pick B): agree unanimously; building bodies nothing fires is dead inventory, and finding 9 parks Wave 3. Item 3 (Sunward metal, pick B): agree unanimously; the cloud proof already shows option C going duller and darker, and the pilot in game light is the real check, with finding 3 fixing the starting numbers. Item 4 (pre-labelled joints, pick A as revised): Ryan approved section 11, so the pick stands; DeepSeek keeps A with the break-line wording fixed (see other points below), Gemini did not answer item 4, and no leg would change it.

## Issues 2337 and 2338 inside section 11

All five legs agree both jobs fit section 11 and each other, and nothing in either has to be undone when the authored joints land. 2337 tunes today's runtime death inside section 11 (pre-break heel, cant and groan; SLAG clamp about 0.55; hero flash priority; kill camera hold) and its cut-face values become the torn and molten masks' starting values. 2338 adds hit tiers the death table does not cover (armour glance field, damage-scaled wounds, vent afterbeat), so there is no row clash. Four coordination points to record: 2337's SLAG deck-band tuning lives on the fallback procedural path while v2 faces use the interior-trim path, so the 4 to 6 decks at c170 must be re-verified on the v2 path in the proof slice; 2338's wound sizing (item 7) and the plan's authored crater mask (11.2 item 5) both size wounds, so the authored mask replaces the runtime sizing when it lands rather than tuning it twice; 2338's vent afterbeat and soot need faction gating (no smoke on Glasswrights, no vapour on Chorus acid, no soot on glass or bio); and 2337's cooling curve and 2338's 2 to 3 s cooling edge must share one parameter contract (0.55 clamped peak). One timing risk, not a fit problem: 2337 is open with Neon run-2 blockers on PR 2346, so section 11.7's starting values slip if 2337 slips past the playtest.

## Other leg points recorded, not ranked as findings

- Lossless gate vs O1_37: Wave 0 item 2 fails any JPG map, but O1_37 is kept as it is on purpose (FLEET.md) and is never repainted, so the gate would fail today's fleet before the rebakes. Gate only newly exported ships through a baseline allowlist, or record O1_37 as a permanent checked exception (DeepSeek).
- Break lines vs the three-piece cap: 11.2 item 3 allows flagship 3 or 4 break lines and the reactor row says "every authored line". State the table counts candidate seams and at most two open per death (DeepSeek).
- No label-inheritance rule for runtime wound geometry: Wounds V2 cuts new rim vertices and adds breach dressing at runtime, and those carry no authored segment label (Qwen).
- I15_11 escapes the diet: the heaviest installed hull (36.7 MB) is the Wave 1 pilot and is absent from Wave 4's repaint list, so the diet note never reaches it; C14s_23 and I15_11 are also baked as pilots before their Wave 2 diets, then baked again (Qwen, DeepSeek).
- Eclipse black-crush: the 0.15 to 0.35 metal target risks crushing to black under dark space lighting, and retiring look.gd:63's 2.2 lift without re-calibrating Eclipse's base albedo undoes PR 2316's brightness fix (Gemini).
- Cut-row molten vs the Directorate Never: "metal factions: molten" clashes with factions.md:106 ("No... warm light"); key joint-face glow to each faction's own death palette (Gemini).
- Chorus plum fallback: Wave 0 item 6 leaves #57364c unresolved with an "unverified" note; make the replacement with a Chorus bone/chitin neutral mandatory (Gemini).
- Wave 5 omits the closed issue 1359 readability contract: passable debris sits low as drifting scrap beneath the flight plane, impassable hexes carry a grounded rim (Rey).
- Section 1 undercounts its own waves: it says about 32 repaints and 32 PC ship jobs, but the waves list 35 PC jobs for 34 unique hulls (Rey).
- "Issue 1778 has never run: no branch, no PR" is stale: the plan's own branch (opus/issue-1778-plan) and PR 2328 exist; the intended meaning is no build branch (Rey, Qwen).
- The scale-cue step still says "three human factions" and adds unpicked cue 7 (vent louvres); Ryan took cues 1 to 6 (Qwen).
- "Labels add about 1.3k triangles per joint" is unmeasured: labels are metadata, not geometry; the cost is the seam or cut face, and the proof slice must measure it (DeepSeek, Rey).
- PR 1725 handling: treat an open replacement PR as not-yet-installed until merged or closed; if 1725 lands on the old Directorate stack, H7 v2 still needs a Wave 4 repaint by revision (Grok, Qwen, Gemini).
- The proof slice must be a hard gate reporting measured export time and peak memory before any Wave 5 brief is written (Grok, Rey).
- Section 11.4 "Settle into one" needs a material seam guard so triplanar interior shaders do not bleed onto outer hull plates, and there is no import LOD chain at runtime, so "with LODs" needs pre-baked wreck LODs or dropping the phrase (Gemini, Qwen).
- 2338's "cold factions" amber-white shield core needs defining so Eclipse stays violet-white, never amber (Qwen).
- Rooms: export7 records room material roles; what is missing is room boxes (volumes with kind), so reword the section 2 row to name the boxes, not the kind tags (Rey).
- Section 2 never states which ships the game actually loads; Wave 0's PC inventory is the settle step (DeepSeek).
- 11.2 item 3 places joints "by each faction's rule" but never restates RULEBOOK 5.17: a machine never crosses a seam, the seam kinks round machines, and the stage 4 audit fails a machine across a seam. State that v2 joints reuse the existing seam paths (Rey).
- Section 12 row 29 is now resolved by finding 4: Hullbreakers are alien, checkable in factions.md:159 and 334 and issue 1990. The plan's "Not checked" there is superseded.

## Not checked:

The PC-only files (the section 10 cloud paint proof sheet, the Nov 28 review package exteriors file, the issue 1777 README, the Board's PC inventory); whether the FINISH plum #57364c is ever drawn in game; strike craft triangle counts against their target; the exact PC calendar time for 35 ship jobs through the Board queue; the Astra and DeepSeek review fold-in on the moved branch head 839a4a81 (outside the pinned commit); the Neon review of this plan (pending at pin time); any file on the plan branch after 1e9b4a49; live repository files outside the excerpts in the evidence file; the runtime cut worker timing and current_arrays; V14_23 and PR 1910 and the S9O build; which check reads the break table (issue 363); and faction Never-line ownership beyond the quoted lines.
