# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main, Nov 30 2026 23:50 UTC; Board swap per R480, thread bloat)

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Rulings: search contrib/opus/FINDINGS.md for the R number or issue number your job names; the Nov 30 playtest
rulings are the newest rows. Nothing under docs/archive/ is followed. **Order of all open work and who owns what:
contrib/opus/plans/backlog_path.md sections 0 and 0a (R498).** Check 0a before queuing any job: one owner per area, no work on what the roadmap replaces. **Board:** one Opus thread merges (2.1), swaps at milestones
or ~12 h (R480). Read review verdicts before any merge. Reviews: no model family reviews its own build (R501); Codex code
reviews run gpt-6.2-sol, plan reviews gpt-6.2-astra (R502); every review is a PR comment (R499). Neon is back online (Ryan, Dec 1 2026, R508): review lane 2251 and the Dec 1 audit.

**1. Roadmap** (https://claude.ai/artifact/63mD7brsf5LFKYD1aoxBda): phases 0 to 4; next full playtest after phase 4 (R495),
one bug-only smoke exe after phase 0 merges. Damage foundation 2503 is phase 1 item 1 (after 2357 and 2494).

**2. Phase 0 state.** Merge order 2470, 2473, 2462, 2481, 2502, 2508 (2501 two-hex). Heads: 2470 e21a24c5 (sol r5 = issue
2510 running); 2473 475f9719 green (sol r2 = 2491 queued); 2462 merged into 2481; 2481 10c8b705 green (sol r2 = 2488
queued); 2502 c4af5f9b (sol r2 = 2504 queued); 2508 waits to merge 2502 then regenerate saved results once (20 top-tier
battles change, Board OK). 2467 then 2446 (2477 Astra r2 running). 2489 run 3 (salvo, engine bus) then merge; may land
before 2357. **2357 FAILED its 5080 bench** (3 to 4x slower, Jolt quit hang): cause diagnosed (in-pool joins bypass the
low-priority lane cap; LODs on speculative cuts); issue 2336 run 11 running on lane A. Also open: the 2507 sol review (PR 2357 comment 7294541460) asks for changes. The quit test passes on the old code without the workers draining, so it needs a check that fails on old code and passes only once workers drain. A green bench does not close that. Then solo overnight bench (PC bat
OPUS2357_BENCH5080, PIN_NEW = run 11 head), then 2494 rebased, then 2461 (videos already on relay). 2452 merged (BC7 off by
default); its 5080 pair bat OPUS2302_BC7PAIR at claude/project-thread-9ddccw 95cdc627 runs after the bench.

**3. PC.** RC operator session runs it; handover at /mnt/project-files/board/handoff/handover_pc_1130.md. Lanes A to F and
I only; G, H, J idle until 2340 run 6 lands the narrow mirror fetch. Free RAM 8 GB before any start. Six live-run self-tests
are known failures until 2340 lands. GPU solo queue: BAKE3, PUBLISH_H10_23, PUBLISH_D21_23, C14S rebake, I15 pilot, 2419
step 1b; held: LB2462_WRECKFIELD and the 2501 camera 170 shots until 2481 merges.

**4. Waits on Ryan:** evening pick sheet items in /mnt/project-files/board/picks_1130/ (Sunward torpedo tube); Wave H round 2;
Chorus flesh options; sky looks; Sunward per-detail look (2446, then station 2486); Bastion and Hearth concepts (2483).
