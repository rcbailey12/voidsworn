# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main d4955e08, Nov 30 2026 00:25 UTC)

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules; read only the section for your area
(.claude/rules/ holds sections 3.5 to 9). contrib/opus/LOOP.md "The seats" for who does what. Look up a ruling with
`grep "| R4" contrib/opus/FINDINGS.md`, never by reading the whole file. Nothing under docs/archive/ is followed.

**Goal now.** Close out for the playtest exe (R465, R466; R484 lets post-playtest plan work that lands by about Nov 30 16:00 UTC go in): land the agreed fixes, build the exe from a finished main,
verify it launches on Ryan's PC, tell him what is in and what was left out. Then a fresh Board (R480) and one cohesive
post-playtest plan (contrib/opus/plans/ship_exteriors_plan.md, section 11 damage language, R473).

**Board.** One Opus thread owns merges (RULEBOOK 2.1). It swaps itself for a fresh thread at each milestone or about
every 12 hours (R480), rewriting this page with the main sha first. Small review fixes and clashing main merges go
straight onto the job branch (R475). Reviews are a verdict line plus blockers (R479). Later effects and exteriors PRs
of a kind already reviewed get Artoo plus whichever of Neon, an Opus review thread or a Codex Astra job is free (R477, R483); the first of each
kind still gets all four outside seats (R469).

**PC lanes** (Codex, code only except A; bats in /mnt/project-files/board/closeout_1129/pc/, log
pc_queue_todo.md there):
- A (build_b): 2380 runner hands main clashes to the agent, tables one entry per line; then 2385 failed runs post why.
- B (build_c): 2386 pre-flight check for GPU jobs.
- C (build_d): 2338 run 2 (hit readability).
- D (build_e): 2363 run 2 (multi-kill deaths together).
- E (build_f): 2375 delivered (PR 2382).
- F (build_g): 2383 PR checks path-filtered.
- DeepSeek: 2378 fonts, then 2379 LUT tests, then 2384 stale lines.
- ROLL_2347.bat refreshes each lane's tools as it goes idle. Still to do in one quiet window: the watcher swap (PR 2347
  rollout step 4). Mission Control is parked: do not deploy it as part of this rollout.

**Open PRs.**
- 2362 (2338): waits on run 2; combine with main second (clashes with merged 2370 in fx_weapons.gd, rules.gd).
- 2357 (2336 frame spikes): Neon solo bench plus 6 picture pairs running; merge after.
- 2372 (2363): waits on run 2.
- 2382 (2375 death ring and lean): needs review, then three capital clips for Ryan.
- 2371 (Muse 2365 research): run 2 brief posted (per-faction death cores, six fixes).
- 2381 (the workflow audit rulings, newest FINDINGS rows): merge when green.
- 2367 draft report only; 1725 Picket H7 parked.

**Sound.** Wave H takes are made (231, voidsworn_test\sound_waveh\out). Next: Neon ear check, then a listening page
for Ryan, then wiring (issue 2366 stays open).

**Waits on Ryan.** Nothing blocking. He sees: the 2382 death clips, the Wave H listening page, then the exe.

**After the exe.** Music for three factions, the map and bosses; admiral portraits; idle motion redo (R474); damage
effects rebuild (R473); the six deferred ship rebuilds.
