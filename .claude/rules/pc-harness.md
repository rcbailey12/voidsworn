---
paths:
  - "tools/pc/**"
  - "docs/playbooks/pc.md"
  - "contrib/opus/tools/{pc_*,gpu_slots*,runner_*}.js"
---

Read the [PC playbook](../../docs/playbooks/pc.md) before changing or running the queue, watchdog, or job wrappers. RULEBOOK sections 3.2 to 3.4 and 3.12 cover shared PC and GPU limits.

## 3.5 to 3.7. PC harness

3.5 **Every PC queue job is wrapped in the tmo.bat watchdog, ends with exit /b, and carries no |, &, < or > in its
arguments.** Agent runs stop after STALL_MIN minutes without progress (default 30), or at a hard ceiling (default six
hours; CODEX_CAP and WORK_CAP override the ceiling in seconds). Progress is a changed file write time in the run repo,
a new commit, or new bytes in log.txt (also stderr for workhorse runs). Git housekeeping does not count. A stall or ceiling
stop writes its reason, changed files and last log lines to the out folder's resume.txt and the -partial commit message;
the next run reads that note. timeouts.log records STALLED after N min or CEILING. Short queue commands and runner checks
keep their explicit time limits. Why: hung Godot windows blocked the queue for about three hours (G-3), but the old two-hour
agent cap killed jobs that were still working (367 and 371). Ryan, Nov 15: "do we need to get rid of that random 2 hour rule
if it's timing out actual work?" He took up a stall check, a high backstop and a saved resume note (issue 818). Set: Board
(G-3), Ryan (issue 818). Ids: G-3, feel-06, skill-pb-05.

PC jobs never use Ryan's real game profile. The watchdog gives each Godot start a fresh profile so captures cannot overwrite his settings (issue 1228, Nov 19).

PC jobs run one tools copy and report honestly (issue 1194, Board, Nov 20). `lane_tools_refresh.ps1 -Build tools_live`
installs main's tools as a verified, never-edited version under `Downloads\voidsworn_test\tools_live\` with its own
hashes, named by `tools_live\current.txt`; every `tmo.bat` outside it hands its step to that copy, so an old `build\tools`
or branch checkout never runs its own watchdog or slot reader (self-tests set `TMO_OWN_COPY=1`). The main watcher refreshes
tools_live and `build\tools` between jobs. Old lane backups and old tools_live versions rotate instead of stopping the
refresh: a backup goes only when every file in it is kept in a newer copy or a saved main snapshot, a version only when it
was replaced over a day ago and no running process names it (the refresh's own rebuildable copies, 3.3). Job bats run
their steps through `tools/pc/job_wrap.bat`: a GPU label on every claim, the tool preflight before any clone or GPU claim
(exit 2 on a missing tool), the strict watchdog hash check, a stop on a failed step unless it is marked optional, non-empty
declared outputs, and `done PASS` or `done FAILED: <steps>` then `all done`, with a non-zero exit after any failure. Helper
(Opus) proof bats start from `tools/pc/jobs/opus_job_template.bat` and call `opus_job_head.bat` from tools_live: exact
commit pins in a fresh checkout per attempt, the safe ships copy with a tracked-file check, the throwaway profile and
Ryan's options hashed before and after; the Board checks only that a bat calls the head (docs/playbooks/pc.md, issue
1303, Board Nov 20: seven bats sent back on Nov 19 and 20 for the same four mistakes). The
watchers log each job's exit code and move a failed job to `queue\failed` (`queue_b\failed`). `PC_DOCTOR.bat` is a
read-only look at the GPU claims (owner, child, age, health), damaged slot files, stuck Godot or Blender processes and
failed jobs. Why: a stale Nov 18 `build\tools` copy ran the hung 1078 probe, jobs wrote "all done" after failed steps,
the watcher filed every job as done, and a missing ffmpeg or Pillow showed only after an hour on the GPU (Neon's PC
pipeline audit, checked by the Board, Nov 19).

3.6 **The Board may double-click .bat files on the PC itself by computer use, a few clicks at a time, releasing the lock at
once, never while Ryan is playing; it never drives the PC by remote clicks to unstick a job.** Why: "can't you use computer
use for all of this?" (R126); holding the lock hides his windows; Task Manager ignores remote clicks. Set: Ryan (R126); Board
(the limits). Ids: R126a, R126b, loop-16, skill-pb-06.

3.7 **Clone on the PC with `git -c core.autocrlf=false`.** Why: CRLF breaks the campaign table export. Set: Board. Id: loop-14.

## Board operating notes for all seats (issue 3514; operating notes, not Ryan rulebook rulings unless marked with a ruling id)

Shared PC operating notes promoted from Claude's local PC memory so every seat (Claude, Neon, Codex, Muse) follows the same harness checks (RULEBOOK 0.10: operating notes, not standing Ryan rulebook rulings unless a ruling id is cited):

1. **Publish overlap rule.** Never run a ship publish (`tools/pc/jobs/publish_ship.bat` or `PUBLISH_*.bat`) while any job can still copy `build\godot` (two-checkout paired jobs copy on both old and new checkouts). Hold waiters that could start before publishing, and check `queue\running` for active paired, bakes, or shots jobs first; a `solo` queue item waits only for GPU steps, not a running paired job. Source: Board lesson (Nov 21 and Dec 9 2026; root fix in issue 3504).
2. **Never pull a queued `.bat`.** Once a `.bat` is in `queue\` or `queue_b\`, do not move or delete it. `tools/pc/watcher_b.bat` picks the oldest file, checks tools, and then claims it; a missing file at claim time echoes "Queue could not record the claim or verdict", jumps to `:claim_failed`, and stops the watcher until restarted (exit 14). Hold jobs in their waiter instead. Source: Board lesson (Dec 3 2026).
3. **CRLF line endings and labels in `.bat` files.** Save every `.bat` with CRLF throughout (never LF or mixed). LF or mixed line endings make `cmd.exe` fail on `call :label` or `goto` ("cannot find the batch label specified"). Normalize line endings and verify every `call :x` and `goto x` has a matching `:x` label before queueing. Source: Board lesson (Dec 5 2026).
4. **Verify a 40-hex relay SHA via `git ls-remote` before trusting or deleting.** Never trust an empty or unverified SHA in a relay or save-then-delete script (`"" == ""` passes as a false match). Require the local or printed SHA to match `^[0-9a-f]{40}$`, require `git ls-remote` on the remote/relay repo to return that exact SHA, stop on any `fatal:` error, and point waiters at the job bat's real output folder (`JOB=`, `OJ_OUT`, or `LB_HOME`). Source: Board lesson (Dec 7 to Dec 9 2026).
5. **Launch long-running PC processes outside the session via WMI.** Start queue runners, arm chains, and waiters with `Invoke-CimMethod -ClassName Win32_Process -MethodName Create`, never `Start-Process` or shell backgrounding, or a session restart kills them and their job wrappers mid-run. Source: Board lesson (Nov 26 2026).
6. **`staged` vs `shared` vs `solo` in `tools/pc/gpu_queue.js`.** Use `rem PC_GPU_QUEUE=staged` (with the job's RAM/VRAM numbers) for picture, look, and clip jobs (including when asked for a "shared GPU slot") so each watchdog GPU step books its own slot. `rem PC_GPU_QUEUE=shared` holds one whole-job booking (`tools/pc/jobs/look_bench.bat` refuses it and timing steps fail under it). Use `rem PC_GPU_QUEUE=solo` only for solo timing and frame-time jobs. Source: Board lesson (Dec 7 2026; `docs/playbooks/pc.md` GPU queue).
7. **No parentheses in `JW_STEP`, and clean script writes.** Never put `(` or `)` in `JW_STEP` (`tools/pc/job_wrap.bat` aborts with "was unexpected at this time"). Write `.bat` and `.ps1` files directly with BOM-free UTF-8 or ASCII (never through `printf` or unescaped string literals that turn `\v`, `\r`, or `\b` into control characters), scan for stray control bytes, and parse-check generated `.ps1` files before a hidden WMI launch. Never pipe commit messages into `git` from PowerShell 5.1 (write a BOM-free file and use `git commit -F`, or `git commit -m`). Source: Board lesson (Dec 5 to Dec 9 2026).
8. **Open every effects or look brief with RULEBOOK 6.9a.** Start effects and look briefs with: "First check RULEBOOK 6.9a: any visible effect that is a plain code shape (no authored texture, flipbook or mesh) is FIX FIRST." Read live rules in `.claude/rules/godot-battle.md` instead of copying old briefs (pointer here for PC operators; the standing rule lives beside 6.9a in `.claude/rules/godot-battle.md`). Source: R492 (RULEBOOK 6.9a; Board brief check Dec 8 2026).
9. **Read back PC writes and generated scripts.** PC writes can silently fail, resend stale bytes, or glue lines together (`# comment $x = ...` or `Say "..."$x = ...`, which still pass PowerShell parsing). Write new versions to fresh names when needed, read back the file and size on the PC, grep generated `.ps1` files for glued assignments before launch, and confirm a launched waiter writes its log. Source: Board lesson (Nov 15 and Dec 8 to Dec 9 2026).
10. **Never change effort or model mid-thread.** Never switch your own effort level, model, or fast mode mid-thread without Ryan's explicit request first (pointer here for PC operators; belongs in `docs/RULEBOOK.md` section 2 once filed). Source: Ryan chat instruction (Dec 8 2026 01:18 UTC; operating note pending a ruling file under RULEBOOK 2.15).
11. **Pre-setup disk reservations and cold-export `DISK_HOLD`.** `tools/pc/gpu_slots.js` reserves projected disk up front before setup (`DISK_OK` / `DISK_HOLD` with `remainingBytes`, PR #3696) so parallel jobs cannot race C: below the floor, and logs why a shared import cache missed. Cold exports (such as `OPUS3055_EXE`, ~154 GB = 112 GB need + 42 GB floor) stay in `DISK_HOLD` while lighter `staged` jobs run around them; clear old `opus3055exe\out_*` (~14 GB each) and stale un-promoted `build\export-candidate-*` (~5.5 GB) outside janitor auto-rules (with Ryan's approval) if C: stays below the cold-export gate. Source: Board lesson and PR #3696 (Dec 11 to Dec 12 2026).
12. **Overnight export batches require `rem PC_GPU_QUEUE=staged` and fresh ship rebuilds.** Generated overnight export batches must declare `rem PC_GPU_QUEUE=staged` so the queue admits them (PR #3741, enforced by `overnight_export_tests.js`). `tools/pc/jobs/g2_export.bat` unconditionally sets `G2_REBUILD=1` whenever `assets\ships\manifest.json` exists so stale ship art is never packaged, verifies overnight gates before promoting live `build\export`, and runs `janitor.ps1 --after-export` to clear old candidate folders (PR #3734). Source: PR #3734 and PR #3741 (Dec 12 2026).
13. **Ship Phase 1 build sheets, bulk-bake workflow, and Station capture arguments.** Active ship builds use procedural pure-NumPy/Blender Phase 1 build sheets (legacy Stage-2 TRELLIS.2 tracing is retired). Spot proofs, anchor bakes, and Godot captures run on the local RTX 5080 under `gpu_go.txt` and disk-floor rules; bulk rebakes use `tools/colab/colab_queue.py` (1-3 parallel Colab L4/A100 tabs) and `tools/colab/voidsworn_a100_bulk_bake.ipynb` via `tools/colab/colab_bake_runner.py` (launched in regular Windows Chrome, never T3's embedded browser, and verified locally with `tools/colab/SYNC_FROM_DRIVE_CHECK.bat` `--strict`). GCP Spot L4 bulk baking (`tools/colab/gcp_bake_launch.py`) is deprecated under `COLAB-5080-DROP-GCP` per `tools/colab/README.md`. For Orbital Station V2 captures, `tools/blender/kits/hegemony_station/production_capture.gd` expects `-- "<RAW_DIR>" "<T2_DIR>"` (it reads `production_manifest.json` from arg 2, not a separate shots path). Source: Board lesson, PRs #3688, #3709, #3721, #5078, #5109, and `tools/colab/README.md` (Dec 2026).
14. **Cross-family PR audit rule restored (`R577`).** Nobody ever reviews their own work (R219). Following the Dec 12 6:00 PM CT Opus reset, `R574` is superseded by `R577`: Codex Astra builds are audited by Claude/Opus or Neon, never by Astra alone. Source: R577 (Dec 12 2026).
15. **Change both ends of a pair, and gate before use.** A changed copy list, stamp, path or verdict format changes its verifier or second parser in the same PR. A gate runs before the step that trusts its input. Before `taskkill`, match the recorded start time and refuse your own process id. Give a fixture the files a real checkout has, and set a time limit from a recorded real run. Source: PRs #4461, #4435, #4455 and #4369 (Dec 24 2026).

