# DeepSeek delta check: ship exteriors plan at 839a4a81

## Summary for Ryan

The revision lands most of my run 1 findings. The READ lift, the 0.55 insides, the JPG count, the merged PRs, the Wave 3
hold, the Wave 0 label, the S10 name and the job count are fixed where section 12.2 says. Three things still need a line
before section 11 is briefed. The cut row lists `doom`, but on Eclipse `doom` carries the gauss trait and the rules call
that `flay`. 11.3 says the weapon comes from `lost_ship_records`, which only hold player fleet losses, so the picker should
read the fatal `combat_events` entry. 11.2 says `check_export` reads the break-line count, but it reads the breach-anchor
count. One run 1 finding did not land at all: section 2 still says the 1778 plan branch does not exist. These are small
text fixes, not a redesign.

Job: issue 2343, run 2. Review only. Changed file: this one. No game code, rules, tables or UI changed.

**Pinned read:** `contrib/opus/plans/ship_exteriors_plan.md` at `839a4a81` ("Ship exteriors plan: Astra and DeepSeek
reviews folded in (section 12.2)"). Delta against my run 1 review at `b77c74d4`, which read `9af52847`. I did not redo the
run 1 review. No pictures: this is a text-only delta check.

## 1. Run 1 findings and where they landed

All run 1 findings land where section 12.2 says except these:

- **F3, `doom`.** The revised table is right for the ids I listed, but it adds a new wrong mapping; see 3.1.
- **F6 residue.** The count and the merged PRs are fixed, but section 2 still says "19 of 48 installed" (39 are installed),
  and section 9 still says "the git manifest 18 of 45" after section 2 corrects it to 23 of 45 at the base and 19 of 48
  on main.
- **F8, the 1778 branch.** Not in 12.2 and not fixed. Section 2 row 39 still says "no `*1778*` branch"; `git ls-remote`
  shows `refs/heads/opus/issue-1778-plan` and PR 2328.
- **F1 source wording.** The view-only direction is accepted, but 11.3 names `lost_ship_records`; see 3.2.
- **2338 flash budget.** Row 37 marks it covered; see 3.4.
- **F13 is superseded.** My 2 to 8 was the breach-anchor column; the plan's authored break-line column (1/2/2/3/3-4) is
  correct.

The rest landed: F2 (named, Ryan's call A), F4 (Wave 1 step 3), F5 (section 3 and Wave 1 step 4), F7 (Wave 2), F9 (risk 2
S10), F10 (section 1 and risk 7), F11 (Wave 4 numbers), F12 (cause-keyed table, scuttle), and the Wave 3, Wave 0, Eclipse
and Chorus items.

## 2. Section 9 "Where reviewers disagree" points that involve me

- **Where the killing weapon comes from.** I accept the view-only route: no rules or parity change. One condition: read the
  fatal `combat_events` entry (`weapon_id`, `is_killing_blow`), not `lost_ship_records`. The per-loss record is written only
  when `target["ship"]` is a Dictionary, and enemy units are made without one, so most on-screen deaths would lose the
  weapon. Also say struck section rather than a 3D contact point; the hit event carries `section`, not a point.
- **The battery cold-hulk roll.** I accept Ryan's call A. It is a rules and salvage change under RULEBOOK 7.4, so leaving
  it to the playtest is right. The dark row then has to be revisited with that decision, not treated as final in 11.3.
- **Joint counts.** I accept the plan. My run 1 quoted the breach-anchor column; the revised 11.2 correctly uses the
  authored break-line column (1, 2, 2, 3, 3 or 4) and says the counts are starting points, not a fixed set.

Bites and the cost of section 11 do not involve my findings, so I have no view here.

## 3. New in sections 11 and 12

1. **`doom` is under cut, but Eclipse `doom` kills are `flay`.** Plan line 427: "cut (lance, ion, pulsar, doom; turbo and
   hturbo by id)". On main `godot/rules/rules.gd:4465` tests `if trt == "gauss" or k == "gauss": return "flay"` before the
   lance branch at `:4467`, and `godot/campaign/data/campaign_tables.json` `FAC_WTRAIT.deathless` gives `doom` the `gauss`
   trait. `HULLS` shows `doom` only on Deathless hulls (d_harvester, d_boss, d_harvester_t). OBSERVED. Smallest change:
   move `doom` to the flay row, or say "doom takes the Eclipse gauss trait, so it is flay, not cut".
2. **The weapon source names the wrong record, and "contact point" is not in the event.** Plan lines 415 to 416: "The
   weapon comes from the combat record's existing fatal attribution (combat_records.gd `weapon_id`)". `combat_records.gd:56`
   writes the loss record only when `target.get("ship") is Dictionary`; enemy units are made without a ship
   (`godot/rules/rules.gd:1555`, `:1401`), so that record exists for player fleet losses, not enemy deaths. The fatal
   combat event in `battle["combat_events"]` does carry `weapon_id` and `is_killing_blow` (`combat_records.gd:53`, `:80`).
   The hit event carries `section` and `quad`, not a 3D point (`rules.gd:3585`). OBSERVED. Smallest change: read the fatal
   `combat_events` entry and say "struck section", not "contact point".
3. **`check_export` does not read the break-line count.** Plan lines 389 to 390: "Count from the factions.md table that
   RULEBOOK 5.5 and check_export read (frigate 1, destroyer 2, cruiser 2, capital 3, flagship 3 or 4 break lines)".
   `check_export.py:270` reads `expected_breach = req['breach']`, and `hardpoints.py:142` returns the breach-anchor count
   (2/3/4/6/8 plus the faction adjust). check_export checks that authored break seams exist (`check_export.py:284`), not
   how many authored break lines there are. OBSERVED. Smallest change: "the authored break-line column of the factions.md
   table; check_export keeps checking the breach-anchor column separately".
4. **Row 37 calls the 2338 flash budget covered when it is only half covered.** Plan line 562 marks "flash budget for 2338"
   covered by rows 3 to 5, 9, 11, 19, 23, 25 and 26. Those rows and 11.3/11.7 protect the hero death flash; no line says
   2338's ricochet fan, macro glint, gauss exit spray and afterbeat spend the same three-a-second cap and never take the
   hero slot. OBSERVED in the plan text. Smallest change: add that one line, or change "Covered" to "Partly".

No new error found in the other revised section 11 claims I checked: `BREAKUP_MIN` is 0.15 (`fx_death.gd:4641`),
`DEBRIS_CAP` is 360 (`:23`), `hull_debris.gd:42` calls `_cut`, `look.gd:479` skips the lift for authored hulls, and
V16_37 is a Cruiser in `FLEET.md:19` (so 2 break lines).

## 4. How this reaches the game (five checks)

- **Callers:** no code changed. I searched the symbols this delta touches: `killCauseOf`, `combat_events`,
  `lost_ship_records`, `weapon_id`, `expected_breach`, `BREAKUP_MIN`, `DEBRIS_CAP`. The callers are in `rules.gd`,
  `combat_records.gd`, `battle.gd`, `fx_death.gd` and `check_export.py`, and each finding names the line.
- **Saves:** no save field changed. The round snapshot stores `B`, and `battle_api.gd:299` exposes `combat_events`, so the
  fatal weapon survives a save if the picker reads that entry; a pre-change save still loads.
- **Rules (R405):** no rules or tables edited, so nothing to reseal and the browser rules stay frozen. The `doom` mapping
  and the weapon source are text notes, not table edits.
- **UI:** no campaign screen reads this review. The plan's changes are battle death presentation and build checks, not
  campaign map, intel or HUD values.
- **CI:** no test file added, so `contrib/opus/tools/run_all_checks.js` needs no new entry. The runner runs the standing
  checks and parity after this stop.

## 5. Checks run

- `node contrib/opus/tools/run_all_checks.js`: 108 PASS, 0 FAIL before the 30 minute shell limit cut it off at
  `runner_selftest`. Two rows that failed in run 1 now pass:
  `PASS: pc_jobs_1194_tests (154.49 s) | PASS PC jobs 1194 checks (17 groups)` and
  `PASS: picture_provenance_tests (81.98 s) | PASS picture provenance self-test`.
- `node contrib/opus/tools/run_all_checks.js --only runner_selftest`:
  `PASS: runner_selftest (191.79 s) | PASS runner687+722+860+985: 149 checks`.
- The eight rows after it, run with `--only`, all PASS:
  ```
  PASS: pc_daemon_selftest (15.01 s) | PASS: pc_daemon 31 checks (go comment, gate, step runner, watchdog contract, lease, paths, daemon order, recheck, failures, quarantine, delivery, commands, gh calls)
  PASS: g2_export_selftest (15.17 s) | PASS: Play launches the promoted export in a path with spaces
  PASS: pause_all_selftest (6.58 s) | PASS pause_all Windows fixture matrix
  PASS: lane_tools_refresh_selftest (4.58 s) | PASS: lane tools refresh keeps old tools, refuses busy lanes, rotates old copies safely and installs tools_live
  PASS: stage5_fail_selftest (14.75 s) | PASS stage5_fail_selftest: 46 checks, fake executables only, no GPU, no network.
  PASS: nem_assign_enum (0.79 s) | PASS: all issue 120 enumeration checks
  PASS: guard.test.cjs (22.70 s) | PASS all Claude hook checks
  PASS: big_files (0.08 s) | PASS big_files self-test: 8 cases
  ```
- This file is plain ASCII with no em dash (0 non-ASCII bytes, no U+2014).
- Parity: not run by me. This is a docs-only change; the runner's parity row is the one to read.

Not checked:

- The plan branch after `839a4a81`; I read that commit only.
- The PC `build\godot` installed glb set and live map sizes; the manifest can lag them.
- Visual results: contrast, whether 0.9 metal reads black, and the pilot pictures.
- The 1.3k triangles per joint and the 55 to 59 percent `_wreck.glb` figures in 11.2.
- Issue 2338's current body; I used my run 1 note and the plan's rows.
- The section 12 rows I did not cite; I checked the code claims I cite and take the rest as the plan's evidence.
- Muse's review, which is still pending.
