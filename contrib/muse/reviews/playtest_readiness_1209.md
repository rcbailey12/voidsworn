# Playtest readiness audit (issue 3448, Dec 9 2026)

## Summary for Ryan

Not close yet, and the distance is mostly ship work moving through one PC lane. Phase 0 is landed, including the cold-load trace the backlog still calls the remaining blocker (it went in inside PR 2735; the backlog text is stale). Phase 1's foundation is in (the v2 damage labels, merged Dec 3 with your D21_23 sign-off), but its deaths-at-standard job is still an open PR and its layer switch-on steps have no job at all. Phase 2 sets the date: three pilot PRs are waiting on PC runs, then Neon looks, then your eyes; the next runs of two of them first need brief fixes (the Dec 8 outside reviews, issue 3447, sent both back); behind them sits the whole final-bake checklist (issue 3245), which is almost entirely unticked, and no faction has your R547 OK recorded or its final bake done. Phase 3's sky build, readability pass and text audit have no live job carrying them. The sound gate (2366) reads closed and merged, but the gate word is "wired" and nothing in the record proves the picked takes are wired and checked in game. Two of the open items are yours: the 2910 warm identity pick (open since Dec 4) and the 1684 call (in the bake or dropped). Everything below was checked live on GitHub on Dec 9 2026 at main a25a7454.

## The gate

Per backlog_path.md section 0 and FINDINGS R495, R515, R564: the next full playtest exe is built after roadmap phases 0 to 3 land plus every finite content job (2366 engine loops and Wave H redo wired; 2484 admiral portraits in game; 2485 music merged Dec 1). The UI rebuild (3137, 3224) is not a gate. Standing lanes (reviews, runner fixes, clean-ups) are not a gate. A short bug-only smoke exe may follow phase 0.

## Ranked critical path

1. **PC capacity and queue order.** The PC runs one Neon build at a time, and the gate's pilot runs are not at the front of its queue (the queue runs a HUD look and a janitor job first, then the 3063 and 3055 perf runs, then 3352, then runner jobs). Disk is the hard edge: the drive fell to 27 GB free on Dec 8 against a 400 GB target, and the Glasswright pilot (PR 2968) has already failed twice on a 600 second check ceiling, which is a runner limit, not the work. Waits on: the janitor and ceiling jobs (3435, 3407, both standing lane) and a queue decision that puts gate pilots first.
2. **Pilot runs, Neon looks, your OKs.** PR 3159 (Sunward forged scale, issue 3155), PR 3378 (Eclipse Gatehouse finish, issue 3374) and PR 2968 (Glasswright canes, issue 2964) each wait on a PC run, a Neon look, then your R547 view. The follow-on fleet runs for 3155 and 3374 cannot build until their run 4 and run 3 briefs are fixed (issue 3447 verdicts, both FIX BRIEF FIRST: 3155 run 4 has no owner gate, 3374 run 4 has no run-level done-when and two deliverables with no step).
3. **The open look PRs land.** Surfaces 3124 (PR 3143), identity 2916 (PR 3235), destruct stand-in 3080 (PR 3093), wreck insides 2966 (PR 2969), deaths 3139 (PR 3204), Vanguard 3122 (PR 3134) and then the hull table swap 3219, which waits on 3122. Three checklist items have an issue but no PR and no build yet: wreck rollout 3156, thrusters 3140, neutral station 2486.
4. **Your two open calls.** 2910 (Sunward warm identity, asked Dec 4) blocks the Sunward look freeze; 1684 (Hullbreaker relief) needs an in-or-out call before the Hullbreakers bake can be scoped.
5. **Final bakes, one per faction (3245).** Every faction section must tick first, including your R547 OK at cam 26/170 for that faction. Recorded today: none, for any faction. Meridian and Eclipse carry the longest sections, so they set the date. Chorus is closest (shell merged and installed Dec 9) and still lacks your OK on its four listed hulls.
6. **In parallel, required before the exe but not setting the date while phase 2 runs long:** deaths 3139 (rides item 3), effects steps 1 to 3 and the sky build and readability and text audit (all untracked, see below), the sound wiring proof (2366), and PR 3161 (the hit odds fix from your playtest notes; its measurement, issue 3164, is done and merged via PR 3188; whether 3161 gates the exe is not in the gate text, listed here by judgment because it is your own playtest fix).

## Item by item

| Item | State (live, Dec 9 2026) | Waits on |
|---|---|---|
| Phase 0 set (2357, 2444, 2470, 2473, 2481, 2489, 2467, 2502, 2508) | All merged | Nothing |
| Cold-load trace (2466, PR 2494) | Landed inside PR 2735 (merged); PR 2494 closed as included | Nothing; backlog text still calls it the blocker and should be corrected |
| Damage foundation (2503) | Merged via PR 2749, Dec 3, with Ryan's D21_23 sign-off | Its own closing note: a test scene for wounded kills, joint combinations and kill-frame ms; no issue filed |
| Effects pilot art (2533, PR 2543) | Merged | Wiring of the selected art into the shipped draw paths is not separately tracked |
| Effects steps 1 to 3 (layer switch-on, off vs all, enable proven families) | No open issue or PR carries them | A job being filed |
| Weapon wave 1 (PR 2461) | Merged, off by default at merge | A switch-on decision and proof, if the gate counts it on |
| Deaths at the Sunward standard (3139, PR 3204) | PR open | PC run, Neon look, merge |
| Chorus death and interiors (2827, 2866, 2886, 2908) | Closed | Nothing |
| Sunward forged scale (3155, PR 3159) | PR open; pilot run queued | PC run, Neon look, Ryan; then a brief fix before the run 4 fleet rollout (3447) |
| Eclipse Gatehouse finish (3374, PR 3378) | PR open; pilot run queued | PC run, Neon look, Ryan; then a brief fix before the next run (3447) |
| Glasswright canes (2964, PR 2968) | PR open; pilot failed twice on the 600 s check ceiling | PC timing of the slow check, then a clean pilot run, Neon look, Ryan |
| Surfaces rollout (3124, PR 3143) | PR open | Review and merge |
| Identity supplements (2916, PR 3235) | PR open; its run 3 brief was FIX BRIEF FIRST under issue 3432 | Merge of the current PR; the brief findings govern any further run |
| Destruct stand-in (3080, PR 3093) | PR open; its brief was FIX BRIEF FIRST under issue 3432 | Merge of the current PR |
| Wreck insides (2966, PR 2969) | PR open | Review and merge |
| Wreck rollout (3156) | Issue open, no PR | A build |
| Thrusters from real nozzles (3140) | Issue open, no PR | A build (Sunward pilot first) |
| Sunward warm identity (2910) | Issue open | Ryan's pick (open since Dec 4) |
| Vanguard build (3122, PR 3134), then hull table swap (3219) | PR open; 3219 has no PR | Merge 3134, then build 3219 |
| Eclipse battleship (1423, PR 2978) | PR merged; issue open; 3245 box unticked | The Board ticking the box, or naming what is still missing |
| Hullbreaker relief (1684) | Issue open | Ryan or Board call: in this bake or dropped |
| Neutral station (2486) | Issue open, no PR | A build, after Ryan sees the 2446 approach |
| Final bakes (3245) | No faction baked; no R547 OK recorded for any faction | Items above, per faction |
| Sky banding (1502) and the SKY-C build | 1502 open, no PR; no issue exists for the SKY-C build the backlog folds it into | A filed build job |
| Battle readability and text audit (phase 3 items 2 and 3) | No open issue carries them by number | Jobs being filed |
| Sound (2366) | Issue closed; PR 2598 merged (Wave H batch staged); 2611 and 2612 closed | Proof of wiring: picked takes connected, engine audibility under fire, bus priority checked in game |
| Admiral portraits (2484, PR 2557) | Merged | Nothing (the 2621 redraw options are later work, not the gate) |
| Music (2485) | Merged Dec 1 | Nothing |
| Hit odds (3111, PR 3161) | PR open; measurement 3164 done (PR 3188 merged) | Review and merge of 3161 |
| Effects director (3063, PR 3085) and stage keeper (3055, PR 3386) | PRs open | Their next runs wait on brief fixes (3447, both FIX BRIEF FIRST) |

## Looks done, not proven live

- Sound 2366: closed and merged proves the batch is staged, not that engine loops and the Wave H redo are wired and audible in game, which is what the gate asks.
- The cold-load trace: landed by a closing comment's word and a merged carrier PR; nobody has re-run the trace on current main in this record, and the backlog still lists it as the blocker, so the two records disagree.
- Weapon wave 1: merged off by default; no later record in this walk switches it on.
- 1423: PR merged, checklist box unticked; either the tick is clerical or something is still missing, and the record does not say which.
- Chorus: shell ticked and installed, but the faction is not bake-ready until Ryan's R547 OK on B16_23, B19_11, B20_11 and B23_51 is recorded.
- Portraits 2484: merged and marked done; the walk found no in-game package check beyond that (backlog section 4 asks for one on the R515 build).

## The gate needs these, and no issue exists

1. Effects steps 1 to 3 (the layer switch-on candidate, the off vs all receipts, enabling the proven families).
2. The damage foundation test scene (wounded kills, joint combinations, kill-frame ms), named in 2503's closing comment.
3. The SKY-C sky build as a job (1502 covers banding only).
4. Battle readability (phase 3 item 2) and the text audit (phase 3 item 3) as jobs.
5. The sound wiring job, if it is not already inside a closed issue's scope (2366's closure does not show it).
6. The bug-only smoke exe build itself (allowed after phase 0, untracked).

## Not a gate, but ahead of gate work in the queue

The PC queue currently runs a HUD look and a janitor job before the 3063 and 3055 perf runs and 3352 run 2, with runner jobs (3394, 3404, 3399) after; the gate pilots (3159, 3378, 2968) are not in that list at all. The UI builds (PRs 3355, 3379, 3357) are explicitly not a gate (R564) but hold three of the queue's named slots, and two of the queued runs (3063 run 3, 3055 run 4) would run on briefs the Dec 8 reviews just sent back, which risks spending the scarcest resource (PC runs) on work that has to be redone. The runner and storage jobs (3394, 3404/PR 3412, 3399/PR 3417, 3407, 3435) are standing lane, but the disk and ceiling ones are also what the gate pilots keep hitting, so they are both the competition and the unblock.

## Method and limits

Compiled from backlog_path.md, PROGRAM.md, HANDOFF.md section 0, issue 3245, and a live GitHub walk (issues, PRs and closing comments) on Dec 9 2026 at main a25a7454, then reviewed by four outside legs (Rey blind, DeepSeek, Grok, Hydrogen in the Flash seat) chaired by Rey. Qwen's seat is recorded empty: its Qwen4-Max daily quota was exhausted on Dec 8 and Ryan ruled on Dec 9 to ship on the four legs in hand. Not checked: PR diffs and CI state, PC job receipts, whether merged work functions in game, and anything merged after the walk.
