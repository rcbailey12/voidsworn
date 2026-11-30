# Voidsworn: start page (the only required startup read)

## 0. Start here (true at main bb6eda9f, Nov 30 2026 16:00 UTC; Board swap per R480)

**Read next, only what your job needs.** docs/RULEBOOK.md wins on rules (.claude/rules/ holds 3.5 to 9). LOOP.md "The
seats". Look up a ruling with `grep "| R4" contrib/opus/FINDINGS.md`. Nothing under docs/archive/ is followed.
**The order of all open work:** contrib/opus/plans/backlog_path.md (every open job placed once under its plan).

**Goal now.** The R484 cutoff (16:00 UTC Nov 30) has passed. Build the playtest exe only when Ryan asks (R319); 2357 and
2444 are not in it. Then run the post-playtest plans: layered_effects_plan.md (R485, R486) and ship_exteriors_plan.md
section 13 (per-detail and per-material agents, R486; two-pass only for hero ships, R487).

**Board.** One Opus thread owns merges (2.1), swaps at milestones or about 12 h (R480). Read review verdicts before any
merge, record PRs too (2371 was merged with unfixed review changes and had to be corrected).

**PC queue** (bats and log: /mnt/project-files/board/closeout_1129/pc/ and pc_queue_todo.md; jobs at
voidsworn_test\<job>\out_*; relay branch pc-out-<job>):
- opus2357deaths8: 2357 deaths trace; branch side 5/5 with no hang, main side running.
- opus2438ring (PR 2444 at 62e28e8f vs main) and opus2438occl (457eb902, occluded Sunward row): the ring edge proof.
  Send c170 frames 50 to 70 to the 2419 session (session_01TX7Q22Nd71MBgU7FCD1bEE); merge 2444 if clean.
- opus2419pair (1c2a4690, step 0b): DIAGNOSTIC timing only, layered effects off vs all (scene_gate base,deaths,res_2160
  x3, look clips). Not a sign-off: Astra (PR 2448) and Artoo 7282998657 found the death core and its lobes stay
  bright when the parent flash is refused. Fixed in PR 2451 (r5, c57af138, with a forced full-budget check); merge it
  when green and reviewed. opus2419pair2 (c57af138) is diagnostic too. The acceptance pair runs on main once 2444 (ring)
  and 2451 are both merged, with the gates in layered_effects_plan.md step 1; on a pass, the switch-on PR (step 3).
- 2357: diagnosed (uncancellable shield bakes and a held sky read pinned the one low-priority worker lane; quit gave
  up at 2 s and hung). Run 10 fixed the symptoms; the diagnosis thread pushed 7cfdb97d (quit always waits for retired
  jobs, new quit_retired_2336_check: 300 s hang before, 7 s after). Next: review 7cfdb97d; a Windows quit check at that head
  with a sky read still held (Artoo 7284572813: sky_read.gd joins its loader at root exit, untested); the look bench
  and solo RTX 5080 bench from its done-when; then merge. No more Codex reruns (Ryan 15:39 UTC).
- Astra 2441 review delivered as PR 2448 (contrib only); Muse 2442 pending. Fold both into the plans.
- roll_tl_1515: tools_live refresh for the 2439 publish fix. Then, on a quiet GPU, publish H10_23 and D21_23 (job dirs
  opus1130p_*, commit 05f0ebc2, glb shas in their export json) and rerun the V16_37 publish (installed and sealed;
  only the final readback was skipped on a GPU timeout).
- Tonight: retry the kept_pictures_1129 relay in small batches (batch 4 got HTTP 500); rerun 1412 Picket and Cordon on
  a quiet PC with the V2 Directorate stack.

**First job.** Codex lanes are idle (B and F just finished): fill them from backlog_path.md. Open PRs to review: 2451
(flash refusal), 2450 (Muse plan review), 2448 (Astra plan review), 2447 (Glasswright shell), 2446 (Sunward detail
pilot), 2432 (Corsair slits), 2444 (ring), 2357 (frame spikes); 1725 parked. Ryan's exe pick: Board recommends 2357 first.

**Disk.** C: 326 GB free (35 this morning). Next: the pictures relay retry, then the finished neon-review-* T3 worktrees
once a day old (about 66 GB). Never Videos or Ryan's own files.

**Waits on Ryan.** The exe build call. Evening sheet: Wave H round 2 listening picks (Neon screening in
neon_reviews\waveh\waveh_r2_picks.md) and the Chorus pilot B sheets when they land. After the playtest: 1940
difficulty dial, 1941 faction economy.
