# DeepSeek review: ship exteriors post-playtest build plan (section 11 and the five numbers)

Job: issue 2343. Review only, no code and no game files changed. This file is the only change.

**Pinned read:** `contrib/opus/plans/ship_exteriors_plan.md` at commit `9af52847` ("Ship exteriors plan: section 8 item 4 decided with section 11"). I read the file with `git show 9af52847:contrib/opus/plans/ship_exteriors_plan.md`.
**Branch moved:** the branch `opus/issue-1778-plan` has moved past the pin to `5e852e7dd` ("Ship exteriors plan: effects items run before the playtest (2337, 2338)", PR 2328). I did not use that later file. Every plan line number below is the `9af52847` file.
**Main read:** `ff391a0f` (origin/main at this run). The plan says it was written from `0faca2b3`; that commit is an ancestor of main, and main has later merges (notably PR 2316 and PR 1163), which matters for section 2 and section 6.
**Method:** every section 2 row checked against main (manifest, stack files, exporter, look.gd, git, GitHub). Every rule quoted from `docs/RULEBOOK.md`, `.claude/rules/ships.md`, `docs/playbooks/ships.md`, `docs/playbooks/factions.md`, `docs/playbooks/deaths_and_hits.md`, or `contrib/opus/FINDINGS.md`. Every weapon claim checked against `godot/campaign/data/campaign_tables.json` table `W` and the rules code that turns a weapon into a death cause. No GPU work was needed. No contrast or Blender statement is made from a picture; those are cited as INFERRED or left to the PC.

No pictures are attached: this is a logic and numbers review, and every finding is text with a file, a line and a quote.

## Verdict in one paragraph

The macro order is right and the plan is mostly honest about the risk that metal reads black. Section 11 is the right shape but it is written against an interface the game does not have: the death event carries only a seven-value `cause` and `by`, not the killing weapon, the hit point or the damage history, and the same `cause` table still contains a deterministic 30 percent "cold hulk" coin flip for battery kills that section 11 says it replaces. Two instructions would undo live rulings if followed as written: `INSIDE_TINT` toward 0.55 (R420 replaced that lift with role tables) and retiring a faction's READ lift in the same pull request as its single pilot bake (the other hulls of that faction have no authored look yet and would lose their brightness correction). Several numbers in section 2 do not reconcile with the manifest, either at the plan's own base or on main. Fix these before any pilot is briefed; they are cheap now and expensive after 30 rebakes.

## Items 1 to 6

### 1. Is the wave order right?

Yes at the top level. The plan keeps Ryan's fixed order: 1778 look, then 1681 and 1684 in that look, then 1943, then 1908, then 1362 (plan lines 6 to 8). The five issues are one fleet repaint plus extras, and the plan says so (lines 19 to 21). That reading is correct.

Internal step and grouping problems:

- **Wave 3 contradicts Ryan's own pick.** Section 8 item 2 is decided: "Item 2, Ryan agreed: torpedo bodies wait for the 1988 decision" (line 239). But Wave 3 still opens "Build the three picked bodies (HT-C, CT-A, ET-A)" (line 160) and section 1 still counts "3 torpedo bodies" (line 25). Wave 3 should be moved to a parked or conditional section, keyed on 1988, not left in the critical path.
- **Wave 0 is labelled "cloud only, no PC GPU"** (line 75) but its item 5 now carries a solo GPU frame-time run and a Codex game-side job (line 97). Either the label is wrong or the GPU run belongs in its own step. Smallest change: rename Wave 0 to "groundwork (cloud and one solo GPU run)" or move the frame-time run to Wave 1.
- **Eclipse is gated on a merge that already happened.** Wave 1 says "Eclipse (after PR 2316 merges)" (line 107). PR 2316 merged on main at `863821d18` (Nov 29 2026 09:02 CT), before this review. The gate is met; leave it out or say "after PR 2316, merged".
- **The READ lift retirement is grouped with the pilot bake** (see finding F4). That is a wave-grouping error: each faction's pilot is baked in Wave 1 but the rest of the faction in Wave 4, so the lift cannot retire until Wave 4.
- **The Chorus stack work in Wave 1 and the 1291 rebuild can collide.** 1291 (open) delivers to `tools/blender/kits/chorus/` and the build sheets; Wave 1's "Chorus (stack only)" proves the stack on B20_11 while 1291 replaces the Chorus kit and body. The plan's risk 6 (lines 221 to 222) says what to do if 1291 is not in the post-playtest plan, but it does not say the Chorus stack belongs to 1291 and must not be authored twice.

### 2. What is missing, wrong against the rulebook, or wrong against live code?

Every section 2 row, checked against main:

| Plan row (line) | Claim | Verdict on main |
|---|---|---|
| 37 | V2 Godot side merged and on (PR 1786, 1861; `2fa55ac3`, `7c542ab8`) | TRUE. Both commits are ancestors of main; `look.gd` V2 is on unless `VS_SHIP_LOOK_V2=0` (`look.gd:97` to `100`). |
| 38 | anisotropy wired but 0; Glasswright refraction dropped | TRUE. `look.gd:134` to `135` set aniso 0 for voidsworn and hegemony; `look.gd:125` to `132` states refraction is never used; the issue1777 README line 32 agrees. |
| 39 | 1778 never run, "no `*1778*` branch" | FALSE as written. `git ls-remote origin` shows `refs/heads/opus/issue-1778-plan` and `refs/pull/2328/head`. The build job has never run, but the branch claim is wrong. |
| 40 | base metal 0.48, 0.48, 0.40, 0.40 | TRUE. `tools/blender/kits/voidsworn/stack.py:114`, `hegemony/stack.py:115`, `hullbreakers/stack.py:83`, `eclipse/stack.py:88`. |
| 41 | only Chorus and Glasswright set `AUTHORED_LOOK = True`; Navy lift 0.4x, Eclipse 2.2x | TRUE. `grep AUTHORED_LOOK tools/blender/kits/*/stack.py` gives only `chorus/stack.py:10` and `ithar/stack.py:62`; `look.gd:59` is 0.4, `look.gd:63` is 2.2. |
| 42 | exporter writes normal and ORM as lossless PNG | TRUE. `tools/recipe/export7.py:623`: `lossless = slot in ('normal', 'orm')`. |
| 43 | "18 of 45 installed ships" carry JPG normal or ORM; list given | FALSE count, stale list. See F6. |
| 44 | map bands in exporter (PR 1724); most hulls exported before it | TRUE for the band code (`export7.py:29`, `69`); "most before" is INFERRED and Wave 0 settles it. |
| 45 | Hullbreaker escorts 20 to 25 MB "against 4 to 12 MB for most others" | PARTLY. The three numbers are exact (C13s 20.02, C14s 23.61, C16s 24.85 MB). But the largest glbs are Glasswright, not Hullbreaker. See F7. |
| 46 | strike craft exist; 1943 items 1 to 4 done | TRUE. The status image exists; the manifest has SF3, SB4, HF1D, KB1CC, KF1, HB1, GV2, GW4, CS1BA2. |
| 47 | only three torpedo bodies remain; none of those factions fires one | TRUE. `HULLS` with a torpedo are harrow, c_reaver, c_marauder, c_boss, i_blade and variants (voidsworn, corsair, ithar); no hegemony, chorus or deathless hull carries `torp`, `htorp` or `startorp`. |
| 48 | debris is the generic wreck kit; station debris is the only kit debris | TRUE. `tools/blender/wreck_kit.py` and `tools/blender/kits/hegemony_station/debris.py` exist. |
| 49 | in flight: PR 2316, PR 1725, PR 1163 | STALE. PR 2316 and PR 1163 are MERGED on main; only PR 1725 is OPEN. See F6. |

Detailed findings:

**F1. Section 11 is written against a death interface the game does not have.**
Plan line 351: "The game reads the killing hit (weapon kind from the rules tables, where it struck, the ship's damaged sections) and picks". The death event on main is `godot/rules/rules.gd:4567`: `var death_event := {"t": "death", "unit": t["id"], "cause": t.get("killCause") if t.get("killCause") != null else "blast", "by": _uid(by)}`. That is `unit`, `cause`, `by` and an optional `pd_craft`; there is no weapon id or kind, no hit point and no damage history. The battle scene then reads only the cause (`godot/scenes/battle/battle.gd:4156` `view_cause`, `4179` `var cause := view_cause(...)`). OBSERVED. Smallest change: add one line to 11.6 that the death event gains the killing weapon's id and kind and the struck section (an additive rules field, parity-safe), and that the joint picker reads the recorded `killCause` plus that field, not the weapon table directly.

**F2. The battery "coin flip" the plan says it removes is still in the rules, and the plan never names it.**
Plan lines 322 to 324: "Under 11.3 the killing weapon, the hit point and the damage history decide the breakup ... not from a coin flip." On main, `godot/rules/rules.gd:4473` for a `battery` kill does `if JSM.to_u32(h) % 10 < 3: return "dark"`, a deterministic hash of the round and the target id that leaves a cold hulk about 30 percent of the time. That is the behaviour the package called a lottery. OBSERVED. Section 11.3 has no `dark` row and 11.7 does not name `killCauseOf`. Smallest change: name `rules.gd killCauseOf()` in 11.6 and state that the battery branch stops returning `dark` (real burn-out at `rules.gd:1931` and boarding at `4424` keep `dark`), with the joint and weapon data now choosing the breakup.

**F3. The 11.3 weapon table does not match the live `W` kinds.**
Source `godot/campaign/data/campaign_tables.json`, table `W` (26 weapons):
`battery`: autocannon, battery, hbattery, turret, laser, turbo, hturbo, scatter, shard. `flak`: flak, spores, gsentry. `lance`: lance, ion, pulsar, doom. `torp`: torp, htorp, startorp. `bio`: tendril, bioplasma. `gauss`: gauss, nlance. `sq`: guns, bombs, sporeb. OBSERVED.
- Plan line 355 battery row omits `hbattery` (Heavy gun battery, used by 4 hulls) and `hturbo` (Heavy pulse laser, used by 4 hulls). Quote: "(battery: autocannon, battery, turret, laser, turbo, scatter, shard)". Smallest change: add "hbattery, hturbo".
- Plan line 358 torp row lists "rockets" as a kind. `rockets` is a Corsair trait on `htorp` (`rules.gd:210` `"rockets": w["shots"] = w["shots"] * 3; ... w["rockets"] = 1`), and `fx_weapons.gd:39` maps `"htorp": "rockets"` for the look. It is not a `W` kind. Smallest change: "(torp, htorp including the Corsair rockets trait, startorp)".
- Plan line 360 flak row lists "flak, bombs, guns, sporeb". `bombs`, `guns` and `sporeb` are `sq` kind, not flak, and the two other flak kinds `spores` and `gsentry` are missing. Smallest change: split into "Flak (flak, spores, gsentry)" and "Strike craft (guns, bombs, sporeb)", or say "flak kinds flak, spores, gsentry plus the sq kind".
- Plan line 359 bio row names "Acid Thorns", which is the display name of `tendril` (`W.tendril.n`), not a kind. Harmless but should read as a name, not a kind.

**F4. Retiring the READ lift with the pilot would darken the rest of the faction.**
Plan lines 127 to 128: "Set `AUTHORED_LOOK = True` ... and retire that faction's READ lift in look.gd in the same PR". In `godot/render/look.gd:479` the code reads `ex.get("authored_look", 0) == 1`; at `489` to `497` an authored hull returns before the lift, and the lift at `507` applies only to hulls without the flag. Wave 1 bakes one pilot per faction; Wave 4 bakes the rest. If the faction's `READ` entry is deleted in Wave 1, every un-baked hull of that faction falls through to `FLOOK ... hull_fix` and loses its brightness correction. That is the same class of regression R411 item 3 was written to avoid. OBSERVED in the code; INFERRED for the visual result. Smallest change: "retire that faction's READ lift in Wave 4, when every hull of the faction carries `authored_look = 1`; Wave 1 keeps the READ entry".

**F5. `INSIDE_TINT` toward 0.55 is superseded by R420.**
Plan line 60: "lift `INSIDE_TINT` toward 0.55 for Navy and Hullbreakers" and line 129: "`INSIDE_TINT` toward 0.55 (Navy, Hullbreakers)". Live rule `docs/playbooks/ships.md:505`: "a legacy (non-V2) paint keeps its old `INSIDE_TINT`". The newer plan `contrib/opus/plans/cohesive_damage_v2.md:179`: "(R420 replaces the old `INSIDE_TINT` 0.55 lift: V2 interiors take their colours from the `interior` role table in `godot/fx/faction_looks.json`, PR 1763)". The live stacks still show `INSIDE_TINT = .18` (`hegemony/stack.py:504`, `hullbreakers/stack.py:412`), and the global cohesion standard records that the 0.55 lift caused the Chorus neon-green interiors (`contrib/opus/plans/global_cohesion_standard.md:20`). The 1681 and 1684 comments that ask for 0.55 predate R420. OBSERVED. Smallest change: replace both instructions with "V2 insides take their colours from the interior role table (R420); a legacy paint keeps its old `INSIDE_TINT`; do not lift it to 0.55".

**F6. The JPG count is wrong twice, the list is right at the plan's base, and two of the three "in flight" PRs are merged.**
Plan line 43 says "18 of 45 installed ships" and lists 23 names ("all 5 Hullbreaker hulls and KB1CC, all 4 Eclipse, H4_11, H7 to H9, O1_37, S1, S2, HF1D, V17_37, V18_51, SF3, SB4, B23_51"). Counted: 5 + 1 + 4 + 1 + 3 + 1 + 2 + 1 + 2 + 2 + 1 = 23. At the plan's base `0faca2b3`, the manifest lists 45 ships (36 flagged `game_ship`) and exactly 23 with a JPG normal or ORM map, including all four Eclipse (`D9_23`, `D20_23`, `D21_23`, `D22_23`). On main `ff391a0f` it is 48 ships (39 `game_ship`) and 19 with a JPG, because PR 2316 (`863821d18`) repainted the Eclipse hulls to PNG. OBSERVED with a JSON count of `godot/assets/ships/manifest.json` at both commits. So the list is correct for the base, the number "18" is wrong at both commits, and "45 installed" is wrong (45 is the base's total, 36 installed; main is 48 total, 39 installed). Smallest change: "23 of the 45 ships listed at the plan's base (36 flagged installed) carried JPG normal or ORM maps; four Eclipse are fixed by PR 2316, leaving 19 of 48 (39 installed) on main; Wave 0's PC inventory settles the live count."
Plan line 49 and risk 5 (lines 219 to 220) still call PR 2316, PR 1163 and PR 1725 "in flight". `gh` shows PR 2316 MERGED, PR 1163 MERGED, PR 1725 OPEN, and 1291 an open issue not a pull request. Smallest change: "in flight: PR 1725 (open); 2316 and 1163 have merged".

**F7. The Hullbreaker size framing hides the bigger Glasswright glbs.**
Plan line 45 says Hullbreaker escorts are "20 to 25 MB ... against 4 to 12 MB for most others". The three sizes are exact, but the largest primary glbs in the manifest are Glasswright: I15_11 36.7 MB, I8_37 21.2 MB, I16_11 20.4 MB, I11_37 16.9 MB, I14_23 16.0 MB. OBSERVED. "Most" others are under 12 MB, so the sentence is not false, but it reads as if Hullbreakers are the size problem when four Glasswright hulls are larger. Smallest change: add "the four large Glasswright hulls are 16 to 37 MB and are the biggest; 1684's diet should say why they are or are not in scope, or Wave 4 checks their triangle count".

**F8. "Issue 1778 has never run" has a false evidence line.**
Plan line 39: "`git ls-remote` shows no `*1778*` branch". `git ls-remote origin` shows `refs/heads/opus/issue-1778-plan` and `refs/pull/2328/head`. OBSERVED. Smallest change: "no build branch for issue 1778; the only 1778-named branch is this plan's `opus/issue-1778-plan` (PR 2328)". The substance (the build has not run) stands.

**F9. Risk 2 names the wrong concept sheet.**
Plan line 215: "Pilot V16_37 is shown beside the accepted S9 concept". V16_37 is the Vigil, which is S10 (`docs/ship_pipeline/FLEET.md:19`, `voidsworn_S10`; `docs/ship_pipeline/detail_floors.md` lists S9 as the Warden and S10 as the Vigil). Section 10 of the plan itself says "Vigil (sheet S10, V16_37)" (line 303). OBSERVED. Smallest change: "S10".

**F10. The PC job count is one short and omits the debris job.**
Plan line 25 says "32 PC ship jobs" and risk 7 (line 223) says "About 32 GPU ship jobs". The plan has 6 pilots (line 143), Wave 2 has 1 + 5 = 6 (lines 151, 155 to 156), and Wave 4 has 21 (line 170). C14s_23 is both the Hullbreaker pilot and a 1684 diet rebake, so those are 33 ship bakes over 32 unique ships, plus the Wave 5 debris PC job (line 198). OBSERVED by counting. Smallest change: "32 unique ships, 33 ship rebakes (C14s is baked as pilot and again for 1684), plus the debris job".

**F11. The VRAM estimate checks out.**
Plan lines 188 to 189: "roughly 130 MB per capital (six 4096 BC7 maps with mips), about 1 GB for the eight capitals at once". Arithmetic: 4096 x 4096 at 8 bits per pixel (BC7, and BC5 normals are also 8 bpp) is 16.78 MB per map, with mips about 22.4 MB; six maps about 134 MB; eight capitals about 1.07 GB. That is sound, and the scene gate plan checks out: `--modes res_2160` exists (`godot/bench/scene_gate.gd:55`), the #207 mixed battle is the gate scene (`scene_gate.gd:2` and `:10`), and the run reports `vram_mb` and `texture_mb` (`scene_gate.gd:876` to `877`). OBSERVED. The eight-capital count works only because O1_37 (the station) is retired by 1767; V17_37 is also on the Wave 4 "not repainted" list, so the real loaded set may be seven. No change needed beyond saying "seven or eight".

**F12. The 11.3 table keys on weapon kinds but the game records seven death causes, and the "boarding" row says "if" when boarding already ends ships.**
`godot/campaign/data/campaign_tables.json` `KILL_CAUSES` is `{"cut": ..., "big": ..., "flay": ..., "melt": ..., "dark": ..., "blast": ..., "tidal": ...}`. `rules.gd:4462` `killCauseOf` collapses every weapon into one of those seven before the death event fires. The plan's table instead keys on weapon kinds and has no row for `dark` (burn-out or cold hulk), `blast` (the default), `tidal` (the dead star, `rules.gd:1316`) or `ram` (a `big` kill the view renames at `battle.gd:4159`). OBSERVED. Plan line 362 also says "Boarding capture or scuttle (if the rules ever end a ship that way)": boarding already ends ships, `rules.gd:4424` sets `killCause = "dark"` on a scuttle and `battle.gd:4164` turns that into the "board" look. Smallest change: state in 11.3 that the joint picker keys on `killCause` plus the new weapon field, add a `dark`, `blast`, `tidal` and `ram` row (or say each maps to an existing row), and drop the "if" from the boarding row.

**F13. The joint counts per class do not match the live breach-anchor table, and RULEBOOK 5.5 forbids a fixed class count.**
Plan line 336 to 338: "each hull exports candidate break joints by class: frigate 2, destroyer 3, cruiser 4, carrier and battleship 5, flagship 6 to 7". Live rule `.claude/rules/ships.md:111` (5.5): "Breaks follow the faction's rule and the class, never a fixed count or a straight cut; hard points and breach anchors scale with class and faction, read from one table". Live table `docs/playbooks/factions.md:49-55`: Escort/frigate 2, Destroyer 3, Cruiser 4, Capital/carrier/barge 6, Flagship/station 8, and "A faction may add or remove one where its sheet says so. tools/recipe/check_export.py reads the expected count from the hull's class and faction". OBSERVED. The plan's carrier/battleship 5 is one below the table's 6, and flagship 6 to 7 is one to two below the table's 8, and neither reads the faction adjustment. Smallest change: either say these are break joints, a new set separate from breach anchors and why they differ, or read the counts from the factions.md table and let the faction adjustment apply.

### 3. Risks the plan misses

- **The READ lift regression (F4).** Highest risk: it is invisible until the next battle and would look like the V2 look got worse.
- **Glasswright capital size and triangles (F7).** The plan cuts strike-craft triangles in Wave 4 but leaves the four biggest glbs (16 to 37 MB) alone. Wave 4's "sharpness and VRAM pass" should name them.
- **The death event needs a rules change (F1).** The plan budgets 3 to 4 Codex runs for "the game side that loads them and picks joints by weapon" (line 389) but not the additive rules field. If that field is not added, the picker is guessing.
- **Legacy hulls still need the runtime cut.** 11.2 says "no runtime mesh cut" (line 339), but many hulls will never be rebaked: H7 to H9, V17_37, V18_51, O1_37, S1_51, S2_23, B23_51 (Wave 4 "not repainted", lines 173 to 175). Those still die through `fx_death.gd`'s runtime cut. Smallest change: one line in 11.6 that the runtime cut stays as the fallback for hulls without authored joints.
- **2338's added flashes vs 2337's flash budget.** 2337 item 4 reserves one of the three per-second flash slots for hero events (issue 2337 body). 2338 adds a ricochet fan, a macro glint, a gauss exit spray and an afterbeat (issue 2338 body items 1, 4, 5, 6) and does not mention the budget. If those count as big flashes they can starve the hero reserve. Smallest change: one line in 2338 (or the plan) that all new hit flashes spend the same `FLASH_CAP` 3 per second and never take the hero slot.
- **PR 1725 is the only real merge clash left.** It is OPEN and touches the hegemony build sheets and manifest. Wave 1 rewrites the hegemony stack and Wave 2 rebakes H4_11; if 1725 lands later, H7 may need a rebake. Name that in risk 5.
- **Wave 3 and Ryan's deferral (item 1).** Building the torpedo bodies now would be work Ryan has parked behind 1988. Remove Wave 3 from the critical path.

### 4. My view on the taste calls

- **Item 1, scale cues.** I would keep Ryan's answer (cues 1 to 6 plus the alien versions) with one tightening: lit windows only as clusters, only on the three human factions, and Sunward windows stay ember, never blue (factions.md Sunward "Never: ... blue light"). The plan already says clusters on human ships only (lines 246 to 247), so I would not change the pick; I would move the rulebook ban into the acceptance bar so a builder cannot add a porthole row and call it a cluster.
- **Item 2, torpedo bodies.** Agree with B (wait for 1988), and I would go further: remove Wave 3 from the wave list (item 1) so no one treats it as ready work.
- **Item 3, Sunward iron.** Agree with B (today's brightness, metal on edges, bolts and brass). Risk 1 is real: high metal with only dark space to reflect goes black. One correction: judge the pilot against S10 Vigil, not S9 (F9).
- **Item 4, pre-cut break pieces / authored joints.** Agree with A, as the joint set, not three fixed variants. Two conditions: keep the runtime cut for un-rebaked hulls, and budget the additive death-event field (F1). Without those, the "no runtime cut" promise is only true for the ~30 rebaked hulls.

### 5. My top 5 changes, most important first

1. **Fix the section 11 death interface (F1 and F2).** Name `killCauseOf`, add the weapon and hit point to the death event, and remove the battery `dark` hash. State that the joint picker reads `killCause` plus the new field. This is the load-bearing part of the whole section.
2. **Make section 11 match the live tables (F3, F12, F13).** In 11.3 add `hbattery` and `hturbo`, treat `rockets` as the Corsair `htorp` trait, split flak from the `sq` kind, add rows for `dark` (burn-out), `blast`, `tidal` and `ram`, and change the boarding row from "if" to "already" (scuttle is live). In 11.2 read the joint counts from the factions.md breach-anchor table (2/3/4/6/8 plus the faction adjustment), not the plan's 2/3/4/5/6-to-7.
3. **Remove the `INSIDE_TINT` 0.55 instruction (F5).** Replace it with the R420 role-table wording. As written it would recreate the neon-interior bug.
4. **Move the READ lift retirement to Wave 4 (F4).** Keep each faction's READ entry until every hull of that faction is authored. Otherwise the un-baked hulls lose their brightness fix.
5. **Correct the section 2 numbers and status (F6, F8, F9, F10).** 23 of 45 at base and 19 of 48 on main, not 18 of 45; 2316 and 1163 merged, only 1725 open; S10 not S9; 33 rebakes plus the debris job. Small edits, but they are the checks a reviewer will run first.

### 6. The effects jobs inside section 11: issues 2337 and 2338

I read both issue bodies. They fit section 11 in direction and they fit each other in scope: 2337 is deaths, 2338 is hits, and both declare they only tune today's effects and keep "the hero flash reserve and molten-then-dark-scar cut faces as section 11 assumes".

**2337 fits.** Section 11.7 (lines 411 to 414) keeps 2337's pre-break heel and groan, the clamped and charred cut face, the reactor flash and the hero slot, and says 2337's cut-face shader values become the "torn" and "molten" masks. That is the right sequencing: 2337 lands before the playtest, section 11 replaces the runtime cut after it.

**2338 fits the hit layer** (section 11 covers hits and debris, 11.5). Its armour glance, soot removal, shield contrast, afterbeat and gauss exit spray are all hit-level looks that do not prescribe breakup layouts. Nothing in 2338 has to be undone.

**What would have to be undone or redone when authored joints land:**

- **2337 item 2's white-slag-cap geometry.** Once joint faces are authored (11.2 item 3), the runtime cap that peaks and blooms at 3.5 s no longer exists; only the shader values carry. The plan already says the values carry, but it should say the cap geometry is retired. That is acceptable, not wasted, but a reviewer should read it that way.
- **2337 item 1's pre-break motion is safe** because 11.7 keeps it; the pieces then rest at the authored joints rather than the runtime cut.
- **2338 item 5's vent and item 1's armour glance interact with the breach-first joint picker.** An armour glance leaves no wound, so it cannot become the "first choice for a joint" (11.3, lines 364 to 365). That is consistent, but the plan should say the joint picker reads the Wounds V2 breach state, which 2333 item 5 gates and 2338 leaves alone.
- **The one real cross-issue gap is the flash budget** (risk list above). 2337 item 4 reserves a hero slot; 2338 adds four new flash moments without saying they spend the same budget. Put one line in 2338 or in 11.4.
- **The second gap is the death event data** (F1). 2337 does not need it; section 11 does. The Board should not start the section 11 Codex job until the event carries the weapon and the hit.

## How this change reaches the rest of the game (the five checks)

No game code, rules, tables or UI were changed by this review. One new docs file only.

- **Callers.** I searched the repo for the symbols the plan would change: `killCauseOf` (called from `rules.gd:4272`), `death_event` (`rules.gd:4567`), `view_cause` / `_play_death` (`battle.gd:4156`, `4169`, `4179`), `authored_look` (`look.gd:479`, written by `paint_stack.py:1184`), `READ` (`look.gd:57`), `INSIDE_TINT` (stacks plus `ships.md:505`), `FINISH` (`build_assets.gd:261`). Each finding above names the caller that would need the change.
- **Saves.** No save field is added or changed by this review, and none of my findings changes the profile or run save shape. A pre-change save still loads because the plan's shared data is GLB extras and the death event, not `SAVE_VERSION`. The plan's section 11 does not add a save field.
- **Rules (R405).** I changed no rules. The plan does need one rules change it does not name: the additive weapon/hit field on the death event (F1) and the `killCauseOf` battery branch (F2). If those land later, `parity.bat` and the saved Godot results must be rerun and any edited table resealed; no table is edited by this review.
- **UI.** No screen shows the values this review touches. `authored_look` and `INSIDE_TINT` feed `look.gd` only; no campaign map, intel panel or HUD reads them. The plan's camera 170 / camera 26 sheets are the right UI proof for the look.
- **CI.** I added no test file. The standing checks and parity are run by the runner after this stop; a docs-only change skips the Godot jobs. The plan's future check_export selftest case (Wave 0 item 2) would need to be added to `contrib/opus/tools/run_all_checks.js` when it is written; it is not written here.

## Checks run

- `node contrib/opus/tools/run_all_checks.js` - the run reached many PASS lines (job_wrap, the five job bats, look bench, watchers, tmo.bat, tool preflight, PC_DOCTOR) and then FAILED in `pc_jobs_1194_tests` with `AssertionError` at `contrib/opus/tools/pc_jobs_1194_tests.js:376`. The failing assertion expects the ffmpeg probe to say "skipped ffmpeg ... (-version timed out)", but on this machine it printed `found ffmpeg: ...\leaver.cmd (FFMPEG_EXE)` and `all tools found`, so the test's timed-out-stub case did not reproduce here. This is an environment result on the PC stubs, not caused by this run: no repository file was changed except this docs file. The run also hit the shell timeout during `picture_provenance_tests`, so the full suite did not finish.
- Em dash check: this file is plain ASCII with hyphens only. The repository em dash gate is listed as part of the runner's standing checks; it was not separately completed because the suite was cut short above.
- Parity: not run by me. `parity.bat` needs Godot and several minutes, and this change touches no game file, so the runner's own parity row is the one to read.

Not checked:

- The Nov 28 review package source `/mnt/project-files/board/closeout_1129/package_check/exteriors_for_2328.md` is not readable on this Windows checkout, so the folds that section 9 says came from it (shadow pass 12 to 21 million triangles, runtime cut 2.8 to 5.4 s, IM5 turret albedo 0.69, 14 stray interior triangles, the 1439 first-launch measurement, the debris cap 360) were checked only for internal consistency, not against their source.
- The PC `build\godot` copy, the live map sizes (including the claim that H4_11 is at 2048), and the installed glb set are on Ryan's PC and not in this checkout; the manifest can lag them (Wave 0 says so).
- Whether the current installed Chorus and Glasswright glbs already carry `authored_look = 1` (the stacks set it; the exported glbs are on the PC).
- Visual results: whether 0.9 metal reads black, whether the scale cues read as "built" not "lego", and whether the new PBR values pass the 1517 floors. These need the pilots and the PC, as the plan says.
- The branch tip `5e852e7dd` content (I read the pinned `9af52847` only).
- Any comment on PR 2342 (Astra's review of the same plan), which I did not read.
