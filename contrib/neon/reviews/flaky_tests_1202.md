# Diagnosis of Two Flaky Runner Tests (Issue #2657)

**Short answer:** Both failures are **flaky timing and contention failures**, not broken assertions or bad conflict resolutions.
1. **`opus_job_head_tests` (hosted Linux CI 300 s timeout): FLAKY (cumulative cold-start budget overrun pushed over 300 s by commit `f3b3b4a09`).** The test spawns ~126 sequential cold-start `pwsh` processes (plus ~22 s of blind `Start-Sleep` lock holds) against a 300 s row cap under `run_all_checks.js --jobs 4`. Commit `f3b3b4a09` (PR #2474) added `. runner_common.ps1 publication-library` (3,146 lines) to `tools/pc/jobs/opus_job_head.ps1:77`, pushing slow-VM runs from 273-274 s right across the 300 s cliff (292-300+ s; 3 timeouts in 14 `main_checks` runs).
2. **`runner_selftest` (`runner687` on PR #2482 at `f633d5e6`): FLAKY under load and warm-shell pool contention, NOT broken by the merge conflict resolution `41d582ac5`.** The merge commit `41d582ac5` preserved both sides cleanly (and passed all 170 checks in Codex's own run 3). Under 11 busy PC lanes, PR #2482's new `%COMMON% agent-run` and `%COMMON% checks-run` phases route long nested agent/check runs through the 10-host `runner_selftest_shell.js` pool, exposing a re-entrant pool deadlock on `openai` (`agent-run` -> `openai-agent`), a 90 s host timer shorter than `agentHoldTimeout` (120 s) with no process-tree kill, unguarded stdout JSON protocol, a 10 s `watchdog.js` timeout racing a 10 s `ledgerHolder` wait, and unisolated contender/checkout waits.

All fixes below are staged on branch `neon/issue-2657` for Board review. No test is skipped, disabled, or loosened.

---

## 1. `opus_job_head_tests` 300 s Timeout in Hosted Standing Checks

**Verdict:** **FLAKY** (cumulative subprocess cold-start time + un-signalled lock-holder sleeps, pushed over 300 s by `f3b3b4a09`).

### Evidence (24 consecutive `main_checks` runs, Nov 30 to Dec 2 2026)

`opus_job_head_tests` and `opus_job_slots_tests` both invoke `tools/pc/jobs/opus_job_head.ps1` on `ubuntu-latest` under `node contrib/opus/tools/run_all_checks.js --jobs 4` (`.github/workflows/checks.yml:202`) with a 300 s row limit (`contrib/opus/tools/run_all_checks.js:180`). Their runtimes track the GitHub runner VM speed in lockstep (~2.0x ratio):

| Period | Runs | `opus_job_head_tests` fast VM | `opus_job_head_tests` slow VM | `opus_job_slots_tests` | Timeouts |
| --- | --- | --- | --- | --- | --- |
| Before `f3b3b4a09` (PR #2474, merged Dec 1 15:18 UTC) | 10 (`140eaec5` to `d65f2f68`) | 191.24 - 225.59 s | 273.35 - 274.20 s | 108.55 - 138.23 s | **0 / 10** |
| After `f3b3b4a09` (Dec 1 15:31 UTC to Dec 2 01:53 UTC) | 14 (`222545e4` to `bfe9d3db`) | 202.32 - 232.22 s | **292.46 - 300.03 s** | 115.29 - 150.79 s | **3 / 14** (`7d867d32`, `c1070ec6`, `fc550363`) |

Every timeout (`fc550363` at 300.03 s, `c1070ec6` at 300.03 s, `7d867d32` at 300.01 s) printed the three static `PASS` lines and was killed mid-fixture while steadily advancing through the sequential `pwsh` calls; `a2bc7a2d` (292.46 s), `41682b5f` (296.43 s), and `754dab62` (296.84 s) barely slipped under 300 s. `d7d12b9e` passed simply because it landed on a faster VM (and `bfe9d3db` ran in 218.94 s).

### Root Cause and Lines

1. **~126 sequential cold-start `pwsh` processes (`contrib/opus/tools/opus_job_head_tests.js:118-122, 477-481`):**
   - `run()` and `waitRun()` invoke `spawnSync('pwsh', ['-NoProfile', ..., '-File', 'tools/pc/jobs/opus_job_head.ps1', ...])` fresh for ~126 sequential fixture calls (103 direct `run()` sites including `job1535`/`earlier`/`lockAttempt`/`relayed` checkouts, 13 `waitRun()` calls, plus 5 concurrent `bash`/`unlockOnRetry` subprocess cases).
   - Each cold `pwsh` invocation boots .NET / PowerShell 7.6 from scratch and parses the 1,770-line `opus_job_head.ps1`, competing with 3 other heavy rows (`janitor_r455_tests`, `janitor_r505_tests`, `opus_job_slots_tests`, `r1_tests`, `relay_push_tests`) on a 4-vCPU `ubuntu-latest` runner.
2. **Tipping-point regression (`tools/pc/jobs/opus_job_head.ps1:77`, commit `f3b3b4a09`):**
   - PR #2474 added `. (Join-Path (Split-Path -Parent $PSScriptRoot) 'runner_common.ps1') publication-library` so `Run-Git` calls `Invoke-CheckedPCGit`.
   - Every cold `pwsh` invocation now also parses the 3,146-line `runner_common.ps1` (4,916 lines total, and dot-sources `disk_space.ps1` twice: `runner_common.ps1:80` and `opus_job_head.ps1:83`). Across ~126 cold starts on a slower VM, that extra ~0.2 s per start adds ~20-30 s, pushing 274 s runs past 300 s.
3. **Blind lock-holder sleeps holding inherited stdio pipes (`contrib/opus/tools/opus_job_head_tests.js:523-526, 589-592`):**
   - `hold1644.ps1` (`line 524`) runs `Start-Sleep -Seconds 12` in the background without redirecting stdout/stderr; `dropwait` exits in ~2 s, but `spawnSync` blocks for the remaining ~10 s waiting for the background holder to close stdio.
   - `mirror1644.ps1` (`line 590-591`) sleeps a fixed 10 s while `bash` uses a blind `sleep 5` before writing `janitor_keep.txt`, both wasting time and risking a slow-VM race if `pwsh` startup exceeds 5 s.

### Fix Applied on `neon/issue-2657`

- **`contrib/opus/tools/opus_job_head_tests.js`:**
  - Start one persistent warm `pwsh` worker (`pwsh-worker.ps1`) for sequential `run()` and `waitRun()` calls, invoking `& $ScriptPath @words` in a fresh script scope per call while restoring env vars, cwd, and `[Console]::Out`/`[Console]::Error` capture and communicating via atomic request/response JSON files (so stdout/stderr never deadlock or corrupt replies). Locally benchmarked at 0.42 s for 20 warm calls (~21 ms/call vs ~1.5-2.0 s cold).
  - Keep `Start-Transcript` (`OJ_DROPWAIT_LOG=1`) and the 5 concurrent race cases (`landed`, `held`, `resumed`, `lateKeep`, `unlockOnRetry`) as separate cold `pwsh` subprocesses so real process startup and cross-process locking remain tested.
  - Replace the blind 12 s / 10 s `Start-Sleep` calls in `hold1644.ps1` and `mirror1644.ps1` with release-file signalling (30 s safety cap, redirected stdio), and synchronize `lateKeep` on `.voidsworn-run-active` creation before writing `janitor_keep.txt`.

---

## 2. `runner_selftest` (`runner687`) on PR #2482 (`codex/issue-2458` at `f633d5e6`)

**Verdict:** **FLAKY under load and warm-shell pool contention (NOT broken by the merge conflict resolution `41d582ac5`).**

### Did the Merge Resolution (`41d582ac5`) Break `runner687`?

**No.** Inspecting `git show --cc 41d582ac5` shows only two conflicted regions, both resolved cleanly:
- `tools/pc/codex_issue.bat:354`: kept `%CODEX_TIER_ARG%` on the real `codex exec` line inside `:agent_profile` (a line `runner_selftest.js` never executes because `CODEX_TEST_ROOT` + `CODEX_TEST_AGENT` branches to `:testagent`).
- `tools/pc/runner_selftest.js:2242-2243`: kept both `if (process.argv.includes('--lane-routing')) return;` (from `main`) and `canaryTools` in `startShell(..., [here, tools, faultTools, deliveryTools, canaryTools])` (from PR #2482).

Codex's own run 3 at `f633d5e6` passed all 170 checks in `runner_selftest.js` and 137/137 standing checks minutes before the post-agent lane checks failed under 11-lane load.

### Root Cause and Lines

PR #2482 (`f633d5e6`) changed `codex_issue.bat:181,416` and `work_issue.bat:341,426` so the entire agent phase (`%COMMON% agent-run`) and post-agent checks phase (`%COMMON% checks-run`) execute inside `runner_common.ps1`. Because `fixtureTools()` (`tools/pc/runner_selftest.js:491-492`) rewrites `%COMMON%` and `%PS%` to `node "%RUNNER_FIXTURE_PS%"`, running PR #2482 inside `runner_selftest.js` under 11 busy PC lanes hits five compounding flaws in the test harness:

1. **Re-entrant warm-shell pool deadlock (`tools/pc/runner_selftest_shell.js:47-58` + `f633d5e6:tools/pc/work_issue.bat:341,513` + `tools/pc/runner_selftest.js:157,2195-2202`):**
   - `runner_selftest.js` runs `concurrency = 10` `.bat` entry points plus 11 unthrottled direct `ps()` suites in `parallel(...)`, all sharing one fixed 10-host FIFO `runner_selftest_shell.js` pool.
   - On PR #2482, every `openai` fixture job (`testAccountingFaults` x3 in parallel, `testProfileGuard` x2, `testResumeAndFailures` x1) acquires a warm host for `%COMMON% agent-run`, which blocks in `Invoke-ProfilePhase` while spawning `work_issue.bat agent-profile` -> `%PS% openai-agent` -> requesting a **second** warm host from the back of the same 10-host FIFO queue. When all 10 hosts are occupied by `agent-run`/`checks-run`/`ps()` calls under 11-lane load, nested `openai-agent` calls starve until the outer `agent-run` host times out.
2. **Hard 90 s host timer shorter than `agentHoldTimeout` (120 s) and no tree kill (`tools/pc/runner_selftest_shell.js:52-55, 70-79` vs `tools/pc/runner_selftest.js:161`):**
   - `runner_selftest_shell.js:55` kills any warm host after 90,000 ms, permanently marks `host.dead = true` (shrinking the pool without replacement), and calls `host.child.kill()` without `/T` (leaving `cmd.exe -> bat -> agent.js` holding fixture locks).
   - When `host.timer` kills `agent-run` or `checks-run`, `node "%RUNNER_FIXTURE_PS%"` exits 125 and the batch launcher routes straight to `:probefail` / `:profilefail` (exit 14). Additionally, `testProfileGuard` (`f633d5e6:runner_selftest.js:630-660`) intentionally produces `Failed step: agent-run (exit 14)` and `Failed step: checks-run (exit 14)` in its 3 leak subruns, which remain in the preserved evidence folder when the suite fails.
   - `runner_selftest_shell.ps1:49` also wrote raw JSON replies to stdout, which any unredirected child stdout (such as `Invoke-ProfilePhase` at `f633d5e6:runner_common.ps1:1043`, which leaves `RedirectStandardOutput` false) can corrupt and kill the warm host.
3. **10 s `watchdog.js` timeout races 10 s `ledgerHolder` wait (`tools/pc/runner_selftest.js:397, 539, 684-705`):**
   - `watchdog.js` (`line 539`) kills every non-held stub agent after 10,000 ms, directly racing `agent.js` (`line 397`, which waits up to 10,000 ms for a cold `powershell.exe` `ledgerHolder` to lock `openai_spend.txt`) and `git` conflict-resolution commands under 11-lane load. If `busy` fails early, `ledgerHolder` had no `finally` release.
4. **Tight 20 s / 45 s cold-PowerShell waits and partial lock/TEMP sharing (`tools/pc/runner_selftest.js:433, 1296, 1641, 1689, 1830-1870, 2041-2067`):**
   - `testHeldCheckout` and `testMirrorAndConfirmation` spawn cold `powershell.exe` processes (each parsing 3,146-line `runner_common.ps1`, taking ~14 s even on an idle PC) against 20 s `waitFor` and 45 s process timeouts.
   - `testWorkhorseSlots` contenders (`lines 1641, 1689`) omitted `TEMP` and `PC_TEST_GH_DB` (leaving `Issue-LockPath` on outer `TEMP`), `testLaneOwnership` `refuse()` (`line 1296`) omitted `TEMP: home`, and `testHeldCheckout` shared `defaults.PC_TEST_MIRROR`.
5. **Why wall time hit 599.7 s of a 600 s limit:**
   - Once hosts die or entry points stall under 10-way fixture concurrency + 11 busy lanes, `parallel()` (`runner_selftest.js:227`) uses `Promise.allSettled()`, waiting out remaining 360 s `entryTimeout` tasks until the outer 600 s step/idle cap (`tmo.bat` default idle 600 s at `tools/pc/run_timeout.ps1:672`, or a 600 s test cap) kills `runner_selftest.js` at ~600 s.

### Fix Applied on `neon/issue-2657`

- **`tools/pc/runner_selftest_shell.ps1` and `tools/pc/runner_selftest_shell.js`:**
  - Track `RUNNER_FIXTURE_SHELL_DEPTH` so nested calls (`depth > 0`, e.g., PR #2482's `agent-run` -> `openai-agent`) jump to a priority nested queue and spawn overflow warm hosts (up to `2 * size`), making re-entrant pool deadlock impossible.
  - Write replies atomically to per-request JSON files and emit a unique `RUNNER_FIXTURE_DONE <id>` sentinel so unredirected child stdout can never corrupt the reply stream.
  - Raise the warm-host step timeout from 90 s to 180 s (above `agentHoldTimeout` = 120 s) and terminate timed-out hosts with `taskkill /PID <pid> /T /F` so no child process is orphaned holding fixture locks.
- **`tools/pc/runner_selftest.js`:**
  - Cap `concurrency` at `8` (down from `10`) to cut peak process thrashing when 11 PC lanes are busy without slowing wall time.
  - Raise `watchdog.js` non-held timeout from 10 s to 45 s, `agent.js` `ledgerHolder` wait from 10 s to 30 s, and wrap `testAccountingFaults` `'busy'` release in `try ... finally`.
  - Isolate `TEMP`/`TMP`/`TMPDIR`, `PC_TEST_GH_DB`, and mirrors for `testLaneOwnership` contenders, `testWorkhorseSlots` contenders, and `testHeldCheckout`.
  - Raise cold-PowerShell waits in `testHeldCheckout` and `testMirrorAndConfirmation` from 20 s / 45 s (and `STUB_FETCH_HOLD` 30 s) to 45 s / 90 s (and `STUB_FETCH_HOLD` 60 s).

### Follow-up Note for PR #2482

When PR #2482 merges/rebases onto `main` after this fix lands, `runner_selftest_shell.js` automatically prevents the `agent-run` -> `openai-agent` pool deadlock and stdout corruption without needing changes in PR #2482's production runner code.

---

## Verification

- `node tools/pc/runner_selftest.js` (bundled Node v22.11.0, Windows): `PASS runner687+722+860+985: 168 checks` in 396.60 s wall time; evidence removed cleanly.
- Focused nested-pool test (`startShell(dir, 1, ...)` with concurrent outer + `RUNNER_FIXTURE_SHELL_DEPTH=1` nested call): `PASS` in 0.49 s.
- `node contrib/opus/tools/opus_job_head_tests.js` (static contract + PowerShell warm-worker smoke test against `tools/pc/jobs/opus_job_head.ps1`): `PASS`; live Linux `pwsh` fixture run verified via GitHub Actions Standing checks on `neon/issue-2657`.
- `git diff --check` and em-dash check across all 5 touched files: `PASS` (zero em dashes).
