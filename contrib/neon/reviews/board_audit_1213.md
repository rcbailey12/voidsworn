GAPS FOUND

Audit window: Dec 13 2026 01:11 UTC (Neon to Claude Board handover, PR #3753 `1a1cefca`) through ~14:18 UTC (`main` `68d69b38`, past the ~13:16-13:30 UTC Claude Board swap at PR #3801 `a5de1247`). Checked: `HANDOFF.md` at `1a1cefca` and `a5de1247`/`68d69b38`, `contrib/neon/BOARD_BRIEF.md`, LOOP notes `2026-12-13T0102Z.md`, `0155Z.md`, `1330Z.md`, all 31 PRs merged since 01:00 UTC (`#3753` to `#3802`), all 26 issues filed since 01:00 UTC (`#3752` to `#3810`), all open PRs and CI runs, and PC files `PC_HANDOFF_1213.md`, `board\colab_1213\`, `board\board_events_1203.txt`, `board\lane_dispatch_1201.txt`, `board\cleanup_1213.log`, `queue\`, and C: free space (80.55 GB at 14:11 UTC).

Could not check: live Google Drive `voidsworn_bakes` contents, live Chrome Colab tabs and compute-unit balance (relied on `PC_HANDOFF_1213.md` and local downloads in `board\colab_1213\`), Claude project files (`board/1213/debrief_3005/`), and Ryan's private chat transcript outside GitHub and `HANDOFF.md`.

Neon's own work in the window (not graded here, follow-ups only):
- PR #3771 (`#3540` run 1): follow-up carried (`#3540` stays open for run 2 on new ships, `HANDOFF.md:39`).
- PR #3778 (`#3752` look): follow-up carried (pale clay fixed in `#3779`/PR #3781, Ryan kept olive-brown, `#3779` closed; one obsolete `.bat` remains parked in `queue\`).
- PRs #3780 and #3789 (`#3763` UI looks): follow-up carried (`#3763` closed after run 2 PR #3784 and R1c pass; `#3755` was left open).
- `#3245` pre-look (PR #3811, `neon/issue-3245-look-1213`): open in flight (failed `look_template_check` in Standing shard 1); left untouched per brief.

---

## 1. Dropped

1. **Unanswered Artoo request-changes merged on PR #3762 (`#3760`), leaving personal sign-in details on public `main`, then repeated in PR #3777 (`#3769`).**
   - Source: Artoo comment on PR #3762 (04:27Z, head `1e234d83`) asked to remove personal sign-in details from `hydrogen.md` and `qwen.md` and label `56.7% / 30.0%` in `balance_3758_outside_review.md` as the original seed set (vs pooled `48.8% / 29.2%`). The Board merged PR #3762 three minutes later at `f185d7ff` (04:30Z) without editing or replying.
   - Live state: Live on `main` (`68d69b38`) in `contrib/muse/reviews/balance_3758_legs/hydrogen.md:1` (`signed in to the owner's account`), `qwen.md:1` (`signed in with the owner's Google account, Ryan completed the Google step himself`), and `balance_3758_outside_review.md:5` (unlabelled original-seed rates). Repeated in PR #3777 (`90b549be`): `contrib/muse/reviews/playtest_bug_hunt_1213_legs/hydrogen.md:1` (`signed in to the owner's account, Ultra` + Gemini chat URL) plus private chat URLs in `deepseek.md:1` and `grok.md:1`. No open issue or PR removes them.

2. **W2 layered weapons quiet-PC frame-time receipt has no open issue or owner.**
   - Source: `HANDOFF.md` at PR #3753 (`1a1cefca`) and PR #3801 (`a5de1247`, line 40): "Also owed: the combined-build quiet-PC frame-time receipt for W2 layered weapons (Artoo on `#3123`)."
   - Live state: `#3123` was closed Dec 12 23:13Z (before this window). No open issue, no queued `.bat`, and no assigned seat tracks it.

3. **Muse bug-hunt finding 6 never put to Ryan.**
   - Source: `contrib/muse/reviews/playtest_bug_hunt_1213.md` (PR #3777), `#3769` triage comment (08:41Z), and `HANDOFF.md:17` (`finding 6 kept as written, not yet told to Ryan`).
   - Live state: Finding 2 got Ryan's pick and landed as R579 (`#3796`, PR #3798). Finding 6 (warlord boarding spends the action and weapons when a board hook kills the target, with no board event) has no open issue, no ruling, and no card recorded for Ryan.

4. **Three completed issues left open after merge/proof (`#3755`, `#3783`, `#3526`), breaking RULEBOOK 2.4 / R288.**
   - `#3755` (campaign map captured hulls): PR #3756 merged `d7110691` (02:27Z); PC rerun `q_ui_tier12_shots_d7110691_1213.bat` completed; the separate Battle HUD overlap Artoo logged on `#3755` was fixed and closed in `#3763`. Live state: `#3755` is still OPEN (`opus` label), no closeout comment.
   - `#3783` (Colab pre-flight + A16/A18/GP1/KB1CC/station/interior_lit): PRs #3785 (`48a0f3db`), #3787 (`6ae8d52f`), and #3793 (`51aa0265`) all merged, and the 2048 px Glasswright detail follow-up passed at 12:01Z. Live state: `#3783` is still OPEN (`opus` label) and dropped from `HANDOFF.md` at PR #3801.
   - `#3526` (Colab prototype / Vigil parity proof): cited in `HANDOFF.md` at PR #3753 (`1a1cefca`) for the Vigil parity proof (`q_spot_V16_37_1eb2ed13_1213.bat` + `q_vigil_parity_look_1eb2ed13_1213b.bat`), which passed and unlocked paid Colab at 04:33Z. Live state: `#3526` is still OPEN (`neon` label, untouched since Dec 9, 0 comments), and `#3245` has no comment recording the Vigil parity verdict or Ryan's 04:33Z paid Colab OK.

5. **Tier 3 UI parallel-work claim mismatch on `#3370` and `#3352`, plus stale hard-hold lines in `HANDOFF.md`.**
   - Source: New issue bodies `#3808` (13:59Z) and `#3809` (14:00Z) state "The battle HUD (`#3370`) and Shipyard R6 (`#3352`) workers are finishing their screens in parallel"; `#3370` body was rewritten at 14:05Z for Opus run 3.
   - Live state: Neither `#3370` nor `#3352` carries a `running` label or any Dec 13 claim comment (by contrast, `#3807`, `#3808`, `#3809` were claimed at 14:02Z and already opened PRs #3815, #3816, #3817). Either `#3370` and `#3352` were never started or skipped RULEBOOK 2.4 claim/readback. Also `HANDOFF.md:44` still lists `#3350`, `#3352`, `#3370`, and H9E bow trench (`#3751`) under "Hard holds" even though `blocked` was removed from `#3350`/`#3352`/`#3370` at 13:55Z and `#3807` lifted H9E bow trench on Ryan's 13:57Z words.

6. **Cancelled issue `#3806` still produced open PR #3814.**
   - Source: `#3806` was closed at 14:00:08Z after Ryan's 13:57Z instruction ("no muse ... Muse should be outside reviews").
   - Live state: `muse/issue-3806` opened PR #3814 at 14:11:45Z anyway; still open and needs closing.

7. **Sweep-reopened conflicting PR #3757 (`neon/issue-2966-chorus-interiors`) left open.**
   - Source: Opened 02:07Z; Artoo commented at 02:12Z that the hourly sweep reopened an old arm (`48770095`), not a merge-ready fix.
   - Live state: Still OPEN, `CONFLICTING`, unanswered for 12 hours.

8. **Debrief `#3005` text-size pictures promised for Ryan's morning summary.**
   - Source: `#3005` closing comment (06:29Z, PR #3772 `c1256721`) states the pictures in `board/1213/debrief_3005/` go to Ryan in the morning summary.
   - Live state: `#3005` was closed before Ryan saw the pictures; `HANDOFF.md` at PR #3801 and `2026-12-13T1330Z.md` do not mention delivering them. (Could not check Ryan's private chat to confirm whether they were pasted there.)

9. **Stale `contrib/neon/BOARD_BRIEF.md` still referenced as handover context.**
   - Source: `#3810` cites `contrib/neon/BOARD_BRIEF.md` under "What the Board was handed."
   - Live state: `BOARD_BRIEF.md` is the Dec 9 handover *to* Neon (`75e124b9`), not the Dec 13 01:11Z handback *to* Claude (`2026-12-13T0102Z.md` and `HANDOFF.md` at PR #3753).

*(Checked for unmerged Board MERGE PRs: none in the Dec 13 window. Older open PRs `#3511`, `#3381`, `#3379`, `#3357`, `#3232` carry pre-Dec 13 holds, capture-only OKs, or superseded notes.)*

---

## 2. Broken or unproven

1. **BROKEN ON MAIN: `colab_review_bench.bat` / `colab_review_bench.ps1` (PR #3799, `#3797`) blocks R547 review pictures.**
   - Source: PR #3799 merged at `6bda9275` (13:04Z) despite `CODEX END 3797: failed` (`board_events_1203.txt:9345`, local smoke exit 1 on stale `board_k` cache), zero live runs, and unresolved Artoo findings on `#3797`.
   - Live state: Both live Eclipse runs failed at the same hook (`board\colab_1213\bench_b_deathless.log` at 13:46Z; `bench_b_deathless_2.log` at 14:01Z): `FAILED: bench pre-run f185d7ff`, with `board\colab_1213\prerun_capture\pre_run.txt` printing `Colab review bench failed: The private fleet cache did not reach the look bench` (`colab_review_bench.ps1:242-245`).
   - Compounding bugs in `6bda9275`:
     - `colab_review_bench.ps1:358-366` deletes `$work` (including `pre_run.txt` and `copy_gen.txt`) in `finally` without echoing them, hiding run 1's error (Artoo on `#3797`, 13:57Z).
     - `look_bench.bat:107-110` keeps each failed off-slot checkout (`TEMP\voidsworn-run-*`, ~36 GB each per `board\cleanup_1213.log`), driving C: from 77.5 GB (13:39Z) down to **41.9 GB** (14:01Z, below the 42 GB floor in `HANDOFF.md:46`, `board_events_1203.txt:9346-9354`) until manual cleanup at 14:09Z (`cleanup_1213.log`: 51G -> 67G; 80.55 GB free now).
     - Unfixed Artoo findings on `#3797`: (a) accepts any nonempty subset as a normal faction capture without labelling missing ships (`colab_review_bench.ps1:42-71`); (b) relays every split to the same `r547-<faction>-<date>` folder (`colab_review_bench.ps1:368-374`), so same-day split batches (`ithar6b` + `gp1`; Batch B + `sunward4`) overwrite each other in `relay-2`.

2. **BROKEN / FLAKY CI: `main` red on 3 consecutive pushes and again at `68d69b38`; 5 of 31 merged PRs passed only on rerun.**
   - Source: GitHub Actions runs on `main` and merged PRs.
   - Live state:
     - `main` failed `Standing checks (1 of 2)` on `c9248d20` (run `49108375466`), `aabbddbe` (`49112642398`), and `a5de1247` (`49114314536`) due to `relay_push_tests` hitting 600 s (`aedcd41b` passed at 496.98 s; PR #3803 raises the cap to 900 s and its `checks` run `49117855333` is still in progress).
     - Current `main` head `68d69b38` (PR #3802) has `checks / Godot game checks (1 of 5)` **failed** in run `49118326265` (`All checks` queued).
     - Five merged PRs passed `checks` only on attempt 2: PR #3764 (`5866d5b8`, Standing shard 1 `gpu_queue_tests`, later fixed by `#3766`/PR #3774), PR #3784 (`ef65e29d`, Godot shard 3 `multi_kill_pace_check`), PR #3791 (`decb206e`, Standing shard 1), PR #3800 (`e4c0cbf8`, Godot shard 3 `multi_kill_pace_check`), and PR #3802 (`cc3bdf2a`, Godot shard 1 `cold_kill_check`). Fix for the two CPU-timed FX checks is in flight as `#3805` / PR #3812 (`checks` running).
     - `claude-pr-checks` workflow recorded `failure` on 6 non-`claude/` merged PRs (#3762, #3777, #3778, #3780, #3789, #3799).

3. **UNPROVEN LIVE: `#3759` GPU disk-lease progressive lowering (PR #3761 `52ba1f29`).**
   - Source: `HANDOFF.md:40`; Artoo comment on `#3759` (06:27Z).
   - Live state: `#3759` stays OPEN. Both warm jobs after merge (`q_b20_11_capture_e598e9b0_1213.bat`, `q_ui_r1b_shots_52db0375_1213.bat`) logged `12 GiB` and `lowered:false` at `after_checkout`. No cold setup job has proved lease shrinkage yet.

4. **UNPROVEN LIVE: `#3773` automatic `janitor --low-space` ship-checkout and lane-backup cleanup (PR #3776 `c9248d20`).**
   - Source: `HANDOFF.md:16`, `PC_HANDOFF_1213.md:61-63`, Artoo comment on `#3773` (13:27Z), `board_events_1203.txt:9351`, `queue\logs\tools_refresh.txt`.
   - Live state: `#3773` stays OPEN. The 13:13Z automatic low-space janitor freed 3.232 GiB (one merged Neon worktree) with **0** ship-checkout and **0** lane-backup removals; the 655 rotated backups in `tools_refresh.txt` came from `lane_tools_refresh.ps1`, not janitor. Worse, during the 13:56Z-14:01Z disk drop (`57.9 GB` -> `41.9 GB`), `board_events_1203.txt:9351` logged `DISK ALERT: C: 57.9 GB free, under 62 GB; janitor processes running: 0` and janitor did not intervene before manual cleanup at 14:09Z (`cleanup_1213.log`).

5. **STALE PC QUEUE, STUCK WARM GPU SLOT, AND BEHIND `tools_live`.**
   - Source: `queue\`, `queue\logs\gpu_admission.log`, `queue\logs\watcher.log`, `PC_HANDOFF_1213.md:3,70-73`.
   - Live state:
     - `queue\q_spot_B20_11_s7b_e598e9b0_1213.bat` is obsolete (`#3752` closed at 06:41Z; pinned to old `tools_live\bd3324346db4`) and sits on `DISK_HOLD` (asking 94 GiB) beside `q_gpu3055_main_150ec728_1212.bat` (asking 154 GiB vs 80.55 GB free).
     - `queue\logs\watcher.log` warns every minute that `slot_gpu_3` is stuck on unreferenced commit `bd94af48e2dc...` ("which no mirror branch holds ... kept as it is").
     - PC `tools_live` is at `8e011297919e` (`main 6bda9275`, 13:05Z), three commits behind `main 68d69b38` (missing PR #3800 and PR #3802).

6. **IN-FLIGHT BRIEF GAPS ON `#3804` (PR #3813, `publish_ship` Colab mode).**
   - Source: Artoo comment on `#3804` (13:58Z); Codex lane C pushed `55bef616` (PR #3813) at 14:11Z (`checks` running).
   - Live state: Before merging PR #3813, verify it covers Artoo's two brief gaps: (a) whole-faction transactional rollback on mid-batch failure (not just 1-ship undo), and (b) binding external texture maps as well as `.glb` hashes (current `review.json` hashes only the `.glb`), plus separate Station T2 + Outpost proof.

7. **Colab `#3245` remaining batches and R547 pictures.**
   - Source: `PC_HANDOFF_1213.md`, `board\colab_1213\`.
   - Live state: `fleet_review_1213_chorus` (6/6), `station_review_1213` (1/1), and partial `fleet_review_1213_b` (12/16) are downloaded locally, but zero factions have R547 pictures yet (blocked on `#3797`). `a17` (resumed at `[5/16]` on L4), `ithar6b` (on T4), `gp1`, `sunward4`, and `#3807` H9E remain in flight or queued (could not inspect live Drive/Chrome directly).

---

## 3. Optimizations (ranked by agent runs and Ryan's time saved)

1. **Fix `colab_review_bench` (`#3797`) before any retry, print hook logs on error, and eliminate the double 18-36 GB fleet copy.** *(Unblocks R547 pictures immediately; stops 36 GB disk-alert failures.)*
   - Fix why `Copy-BenchManifest` fails against `look_bench.bat`, echo `pre_run.txt` and `copy_gen.txt` before `finally` deletes `$work`, auto-clean failed off-slot checkouts when pre-run fails (no relay exists to preserve), and stop copying the entire `build\godot` fleet twice (`copy_fleet` into `$work\pin\godot`, then `robocopy` again into `look_bench`'s `%TEMP%\repo\godot`). Include run ID or pin in the relay path so split factions never overwrite each other.

2. **Land PR #3803 and PR #3812, split `relay_push_tests`, and stop `claude-pr-checks` failing on non-`claude/` PRs.** *(Saves 5+ full CI reruns per day and 15-25 min merge latency per PR.)*
   - Five of 31 merged PRs and four `main` pushes failed solely on `relay_push_tests` (600 s timeout), `multi_kill_pace_check`, `cold_kill_check`, or `gpu_queue_tests`. Landing PRs #3803 and #3812 clears the immediate flake tax; next, trim or shard `relay_push_tests` (currently 497-600 s on hosted runners) instead of relying on a 900 s ceiling, and clean up `claude-pr-checks` so non-`claude/` PRs do not show a red check.

3. **Use idle Codex lanes (C to L) in parallel, stick to `gpt-6.3-astra` (R573), and fix `board_k`'s stale Godot cache.** *(Saves hours of serial wall time and avoids rework rounds.)*
   - `board\lane_dispatch_1201.txt` shows only 9 Codex runs in 13 hours across at most 2 of 10 lanes (C, D, K), with a 4 h 14 m idle gap (06:55Z-11:09Z) and a 75 min gap (12:38Z-13:53Z). `#3773` took 6 serial runs (including a 16 s preflight death from a malformed `Base:` line in run 2, and a downgrade to `gpt-6.2-sol` on runs 5-6 and `#3797` run 1). Offload PC/CI tooling issues to idle Codex lanes in parallel, keep `gpt-6.3-astra` unless quota blocks it, and clear `board_k`'s stale `.godot/imported` cache that failed `#3797` run 1 local smoke.

4. **Always run the cheap 512 px baked pre-flight before paid Colab runs, and add `--continue-on-error` to `colab_bake_runner.py`.** *(Saves paid Colab GPU hours and avoids split-pin folders.)*
   - Batch A burned ~2 GPU hours before failing on `A16`, and Batch B stopped at ship 13 (`SB4`), splitting Sunward across two folders/pins. Run the `#3783` cloud baked proxy + `check_export` + `check_export_selftest` before starting any paid batch (including `#3807` H9E), and add a mode that keeps baking remaining ships after a single-ship failure (while still exiting nonzero and keeping strict per-ship `.done.json` verification) so one bad bomber does not halt `SF3`, `V17`, and `V18`.

5. **Enforce an Artoo-closure and privacy gate before merge, backed by a 2-line standing lint for `contrib/muse/reviews/`.** *(Saves rework PRs and prevents personal info leaks on public `main`.)*
   - Require every Artoo request-changes comment on the PR head to be resolved or explicitly answered before merge (preventing repeats of PR #3762), and add a standing check rejecting account lines (which account a chat ran under), Google sign-in button lines, or private web-chat URLs (`chat.deepseek.com`, `grok.com/c/`, `gemini.google.com/app/`) in `contrib/muse/reviews/`.

6. **Batch Ryan's open picks into one card and enforce R288/HANDOFF hygiene on every handover.** *(Saves Ryan's time and prevents wasted worker runs.)*
   - Do not dispatch Muse for non-review tasks Ryan already ruled out (`#3806` -> wasted run and PR #3814).
   - Batch the small open Ryan items into one card: (a) `#3786` finding 6 ruling, (b) `#3005` debrief shots, (c) `@PC` permission to retire obsolete `q_spot_B20_11_s7b_e598e9b0_1213.bat` (and confirm whether `q_gpu3055` stays parked) and reset stuck `slot_gpu_3` (`bd94af48`).
   - Close finished issues (`#3755`, `#3783`, `#3526`) in the same step as merge (R288), close PRs #3757 and #3814, record Ryan's `#3245` paid-Colab OK on `#3245`, and update `HANDOFF.md` hard-hold lines as soon as Ryan lifts holds (`#3350`, `#3352`, `#3370`, `#3807`).

7. **Rate-limit `gpu_admission.log` `DISK_HOLD` spam and audit why automatic janitor skipped the 13:56Z disk alert.** *(Cuts log bloat and protects the 42 GB floor.)*
   - `queue\logs\gpu_admission.log` grew to 12.9 MB logging two identical `DISK_HOLD` lines every 6 seconds (~1,200 lines/hour). Log `DISK_HOLD` only on state change or every 10 minutes, and check why `board_events_1203.txt:9351` (`57.9 GB free`) had `janitor processes running: 0` while C: dropped to 41.9 GB.
