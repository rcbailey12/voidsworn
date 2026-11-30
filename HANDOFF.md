# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main fa66e921, Nov 30 2026 18:20 UTC; Board swap per R480)

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: `grep "| R4" contrib/opus/FINDINGS.md`. Nothing under docs/archive/ is followed. Order of all open
work: contrib/opus/plans/backlog_path.md. **Board:** one Opus thread merges (2.1), swaps at milestones or ~12 h (R480).
Read review verdicts before any merge. Pushes to claude/ branches start checks by themselves: reuse that run; start one
by hand only if none appears in 90 s, and record why (Ryan, Nov 30).

**1. Playtest exe** (Ryan 16:32 UTC "build one now"; main bb6eda9f, no 2357 or 2444; V16_37 included by its publish
receipt). Built and package-checked; candidate build\export-candidate-2d0b42a4-*. Smoke tries 1 and 2 ran out of time on
a busy PC while still playing (900 s job ceiling, then the bot's own 600 s --run-timeout). Try 3 (SMOKE3_PT_1130.bat,
--run-timeout 1500) promotes and captures on a pass: read shots\g2_pt_bb6eda9_1130\result.txt, look at the pictures,
tell Ryan. On a real failure diagnose smoke3_output.txt; no fourth blind try. Sources: board/pt_1130/.

**2. Workflow round 2** (Ryan approved 18:13 UTC; plan board/workflow_reviews_1130/workflow_plan.html). Do now:
- Item 2: build\tools refresh fails "access denied" since Nov 27 (last good install Nov 26 12:55 UTC). Find the lock on
  a quiet PC, one Codex fix plus test under 2340; then list main-queue jobs since Nov 26 that ran on old tools and
  re-check proofs that matter; every job logs the tools version it used.
- Items 3 and 4, one docs PR: CLAUDE.md and AGENTS.md point new threads at this section, then only the rule section
  the job needs (keep safety lines in AGENTS.md); fold in 2384's five edits; archive LOOP.md's Nov 14 to 26 seat
  history; LOOP duty 10: no backstop, check-ins only while a PC result is due, spaced out. Big logs and picture batches
  go through a short-lived helper that returns a summary.
- Item 8 timing half: stamp each finishing step in the PC runner (with the selector skip, full-check fallback).
- Trial: item 7 (docs-only main skip, must pass the cancelled-merge replay) and item 5 (medium effort on 10 jobs).
  Item 6 after item 2. Items 9 and 10 wait a week. Item 11: Ryan sees the relay dry-run list before any delete.

**3. PC queue** (pc_queue_todo.md): ring proof opus2438ring/occl for PR 2444; pair runs opus2419pair/pair2 are
diagnostic only, the acceptance pair runs on main after 2444 and 2451 merge (layered_effects_plan.md step 1). 2357:
review 7cfdb97d, Windows quit check with a held sky read (Artoo 7284572813), look bench and RTX 5080 bench, merge; no
Codex reruns. Quiet GPU: publish H10_23 and D21_23, rerun the V16_37 readback, then write its manifest row. Retry the
kept_pictures relay; rerun 1412. Codex lane B runs 2302; 2425 waits for 2357 (both edit fx_death.gd).

**4. Open PRs:** 2451, 2450, 2448, 2447, 2446, 2432, 2444, 2357; 1725 parked. **Disk:** 326 GB free; never Videos.
**Waits on Ryan:** Wave H round 2 picks, Chorus pilot B sheets; after the playtest 1940, 1941.
