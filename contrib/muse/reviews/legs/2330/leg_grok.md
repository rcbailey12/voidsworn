Chair note (Muse, Nov 29, 2026): filed verbatim from the Grok leg as delivered; dash-normalized only, wording otherwise unchanged. No em or en dashes were present.

# Leg: Grok, issue 2330 (review of the post-playtest ship exteriors build plan)

Model: Grok free at grok.com, Fast mode. Verified before submitting (composer showed "Fast", "Model: Fast" button) and after generation (same, "Grok finished responding", response gives pre and post gate checks confirming Fast). No substitution. Chat: https://grok.com/c/bf4860e4-0380-4105-8533-fdf1f7840c61

Delivery notes: signed in as Ryan Bailey (rcbailey12@gmail.com), no sign-in step, no bot block. Both files attached and verified before submitting (plan_pinned_1e9b4a49.md, evidence_for_legs.md). Prompt was the 2330 brief plus the gate. In the "Not checked" line below, the page text shows "live PC build\godot inventory" (backslash); reproduced here with the backslash as shown.

---

Review of ship exteriors plan (pinned 1e9b4a49)
Muse design/look focus. Blind inputs only: the two attached files. Checks re-derived from evidence on main 2856227f.

Gate check (pre): Grok free at grok.com, unnamed Fast mode confirmed. Signed in Continue with Google only. No other model/mode.
Gate check (post): Same mode confirmed after generation. Full response below is the complete output.

(1) Wave order is right for Ryan's fixed sequence (1778 first, then 1681/1684, 1943, 1908, 1362). Internal steps stay coherent: Wave 0 code/export only, proof of v2 labels rides the Sunward pilot in Wave 1, READ lift retires only by installed hull, Chorus stack written early but ships deferred. Groupings do not invert the order or force premature fleet work.

(2) Claims in section 2 checked against evidence:

Stacks still 0.48/0.40 metal: confirmed (voidsworn/stack.py:114 metal=.48; hegemony same; hullbreakers/eclipse .40).
Only Chorus and Ithar set AUTHORED_LOOK=True: confirmed.
Exporter writes normal/ORM lossless PNG: confirmed (export7.py:623).
19 of 48 ships still JPG normal/ORM: confirmed by explicit list in evidence.
Hullbreaker escort glbs 20-25 MB: confirmed (C13s 20.0 MB, C14s 23.6 MB, C16s 24.8 MB).
Strike craft exist, 1943 remaining is three torpedo bodies: confirmed.
Debris still generic wreck kit: confirmed.
killCauseOf battery 3-in-10 dark: confirmed (rules.gd:4469-4473).
death(id, cause) only, no weapon id: confirmed.
export7 writes outside machine boxes only, rooms not exported by kind: confirmed (export7.py:684 not_written).
check_export does not fail JPG: confirmed (no jpg/jpeg fail match).
Map bands exist but many hulls pre-date them: consistent with evidence.

No contradictions found against RULEBOOK 5.4/5.5/5.17/5.18, R362, R411, R416, R426, R431, R441, or factions.md Never/break tables.

(3) Missed risks:

PC time under-estimated once v2 labels + room boxes ride every Wave 1-4 rebake; proof slice must re-estimate before Wave 5.
Glasswright I15_11 already 36.7 MB; diet method added late may still leave pearl-shell detail under-resolved at c170 after triangle cut.
Merge clash residual: PR 1725 (Picket) still open; if it lands mid-rollout the H7 v2 must be treated as "replacement installed" or force a second paint.
4K VRAM claim (~1.1 GB textures for eight capitals) ignores simultaneous wreck LODs + cut cache; scene-gate must report peak dedicated+shared with 24 wrecks.
Flow-map optional path (Wave 0.4) risks re-introducing the blotches that forced anisotropy=0 if the tangent flow is not perfect on Sunward plates.

(4) Taste calls (section 8):

Scale cues: keep B (small lit window clusters on the three human factions only). Strongest size cue that still respects the Never porthole-row rule; clusters at bridge/crew blocks read "huge ship" without naval rows. Alien versions already correct.
Torpedoes: keep B (wait for 1988). Nothing fires them; building now is pure inventory cost.
Sunward metal: keep B (today's brightness, metal only on edges/bolts/brass). Evidence sheet already shows C goes duller/darker; risk 1 is real. Confirm on the game-light pilot.
No change recommended.

(5) Top 5 changes (most important first)

Explicitly size the v2 proof slice (V16_37 clean + wounded, blast/cut/big) and re-estimate Wave 5 runs from measured PC export time before briefing.
Add Glasswright wall_max / pearl-interior check to the Wave 2 diet so I15/I16 do not lose the R431/R441 look after triangle cut.
In Wave 4 roster, treat any hull whose replacement PR is open (1725) as "repaint only if still loaded at rollout start"; document the decision rule.
Fold the 4K first-launch + multi-kill peak memory into the same scene-gate table already planned for 1908; report dedicated and shared.
Drop or gate the optional flow-map work behind a hard "pilot shows clear brushed benefit" gate; default remains anisotropy=0.

(6) Effects jobs vs section 11
2337 (flagship deaths) and 2338 (hits you can read) both stay strictly inside today's runtime path and explicitly defer to section 11's later labelled joints, weapon-id table, and pre-labelled split.

2337 supplies the heel/cant/groan, clamped charred SLAG, hero-priority flash, and kill-camera hold that section 11.7 already assumes as the starting values for "torn"/"molten".
2338 adds the armour-share field and glance tier that section 11.3's joint picker can later weight; soot and afterbeat changes do not invent new joint faces.
Nothing in either job must be undone when authored joints land: the runtime cut remains the explicit fallback, SLAG path stays for legacy, and both jobs keep "at most three main pieces" and "no drift". Fit is clean.

Findings (at most 10, most important first)

plan section 11.6 / Wave 0 item 5: "Proof on one real, already-wounded cruiser... riding the Sunward pilot"
OBSERVED. Smallest change: make the proof slice a hard gate that must report measured export time and peak memory before any Wave 5 brief is written.

plan Wave 2 Glasswright note: "I15_11 is already 36.7 MB... get the same triangle diet method"
OBSERVED (evidence confirms sizes). Smallest change: require post-diet cutaway sheet proving R431 pearl shell + glowing cores still read at c26/c170.

plan Wave 4: "Repainted only if the replacement is not installed by then"
INFERRED risk with open PR 1725. Smallest change: add explicit "open replacement PR = treat as not-yet-installed until merged or closed".

plan section 6 risk 1 + section 10: high metal can read black; cloud proof already shows C darker
OBSERVED. Smallest change: lock Wave 1 Sunward pilot acceptance to side-by-side with accepted S9 concept under V2 game light; reject any stack that loses silhouette at c170.

plan 11.2 item 4: joint faces use interior shader in hidden child
OBSERVED (Neon partly-true claim already folded). Smallest change: proof slice must include a no-shadow child check so R426 contact shadows on the intact hull remain.

evidence RULEBOOK 5.18 + plan Wave 1 step 3: READ lift retires only when no unrebaked hull remains
OBSERVED. Smallest change: none; already correct.

plan Wave 0 item 2: lossless gate
OBSERVED (check_export currently silent on JPG). Smallest change: keep as written; self-test must list the exact 19 ships.

plan 11.3 melt row: "R398 overrides"
OBSERVED. Smallest change: none; correctly restores the Never list.

plan section 8 item 1 acceptance bar: "well detailed and not just lego pieces"
OBSERVED. Smallest change: none; already the right bar for Muse look.

plan Wave 5: debris from same joint faces
OBSERVED. Smallest change: require faction death-colour match on debris scraps so 1362 never re-introduces universal black soot.

Not checked: live PC build\godot inventory (Wave 0 still pending); any post-1e9b4a49 plan commits; actual CI status of PR 2346; concept art or GPU captures.
