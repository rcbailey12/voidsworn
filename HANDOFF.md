# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main a2bc7a2d, Dec 2 2026 00:20 UTC; Board thread "Run the board overnight Nov 30", handing off)

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: search contrib/opus/FINDINGS.md for the R number or issue number your job names; R516 is the
newest row. Nothing under docs/archive/ is followed. **Order of all open work and who owns what:
contrib/opus/plans/backlog_path.md sections 0 and 0a (R498).** Check 0a before queuing any job. **Board:** one Opus thread
merges (2.1), swaps at milestones or ~12 h (R480). Reviews: no model family reviews its own build (R501); Codex code
reviews run gpt-6.2-sol (R502); every review is a PR comment (R499). Neon reviews visuals, audio and effects and runs a
state-of-work check at big milestones; Muse reviews the same work as a second set of models (R516).

**This page does not copy the queue.** Live state is the open PRs (https://github.com/rcbailey12/voidsworn/pulls), each
PR's newest Board comment, and the roadmap (https://claude.ai/artifact/63mD7brsf5LFKYD1aoxBda, phases 0 to 4; full playtest
after phases 0 to 3 plus finite content (sound 2366, Glasswright portraits 2621; 2484 closed with the other 20 merged), R515; standing lanes are not a gate; one bug-only
smoke exe after phase 0 stays separate). A timing bench pass is never a visual sign-off: look pictures are judged
separately at camera 170, camera 26 and a close view (R509).

**Phase 0:** 2357, 2489, 2446 and 2461 (layered weapon effects wave 1, a2bc7a2d, switch still off) are merged. Last
blocker: PR 2494 (first battle hitch, head bdc81494): its PC cold load run 2 (import ceiling 5400 s) sits in the GPU
queue behind 2569 and the 2461 clips by order only; neither is a prerequisite, so if either retries, move the cold load ahead.
Merge on a passing receipt: timing plus a clean Eclipse and station Forward+ log (the wrapper checks both), with I15_11 warm-up rows. Then the bug-only smoke exe (Ryan's R319 ask).

**Start-of-shift list (Dec 2):**
1. Review and merge the Codex burn output (Claude reviews Codex builds, R501): PRs 2618, 2619, 2620, 2623, 2634, 2637,
   2641, 2643 (plans and prep), 2631 (teardown races), 2614 then 2617 then 2482 (runner, in that order; each got a
   conflict-fix run at 23:32 UTC), 2580 then 2610 (two-hex ring; 2580 first), 2639 (fixes for PR 2498), 2640 (duplicate
   of merged 2432: close). 2642 (plan fold) has run 2 queued to add Astra 2618 and Neon 2625.
2. Neon state-of-work review (PR 2629, file state_of_work_1201.md on that branch): routine items done (stale PRs
   closed, labels cleared, 2503 brief now names nested v2 and all-faction ROOM_ROLE). Still open: wire PR 2543 pilot
   atlases, sky in parallel with phases 1 and 2 (2555 pick, fold 1502), weapon_weight band edges, turret owners for
   V16_37 and D20_23.
3. Muse 2632 (deaths, weapon waves, sky plan review) runs from its own side.

**Sky picked (R517, Dec 2):** P1 galaxy + ST-B stars, hero quality bar; build run 1 is a look-dev preview Ryan signs off before wiring.
**Waiting on work:** Glasswright species look: Ryan liked GW-C's direction but said the faces read human; run 2 (8 clearly non-human, lore-led looks, issue 2621 body) queued Dec 2 00:20 UTC, sheet updates PR 2638; his pick
redraws the four Glasswright admirals (issue 2621, then wired in game) (the other 20 portraits merged in PR 2557).
**Approved, waiting on work:** Wave H redo (Ryan typed "go wave h redo", Dec 1 22:19 UTC; receipt on the PC). 2611 run 2
stages his 10 extra rows plus a no-static rule on all 27; then the PC runs the paid batch and builds a listening page.
Picks file: contrib/opus/sound/waveh_picks_ryan_1201.json (63 keep; shield_hit_chorus t1 = Sunward shield, t4 =
Glasswright shield). The 63 keepers still need a wiring run (2366).
**Running on the PC GPU:** 2569 contrast pilots run 3 (C14s_23 passes with the slit fix), then a clip run of main
a2bc7a2d for 2461's look evidence (show Ryan), then the 2494 cold load (queue order only, not a gate).

**PC.** Disk about 187 GB free after the K and L lane setup; janitor aims for about 400 GB (R505). Lanes A to L (12) are
live. PC logs and receipts under VT\board\. GPU work runs solo through the queue (R293). Stopping any process on the PC
needs Ryan's own typed words in the Board thread, not a card tap.
