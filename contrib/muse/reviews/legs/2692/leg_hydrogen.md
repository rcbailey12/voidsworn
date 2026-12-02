# Issue 2692 leg: Gemini (Hydrogen, standing in for the Flash seat)
Chat: https://gemini.google.com/app/f3d114ece17e9f78
Gate: Hydrogen explicitly selected and verified in the picker before msg1 and after the final answer.
Staging: parts acked in order ("PART 1 RECEIVED" for the brief, then "PART 2 RECEIVED", "PART 3 RECEIVED"); full answer only after SUBMIT. No early draft review. Formatting note: findings were headed FIX / NOTE / BLOCKER without clean sequential numbering in the extracted text.
Filed verbatim Dec 2, 2026.

PR 2482
FIX FIRST

FIX: Remaining non-redirected entry paths and unverified profile writes when playing.
Run 4 closes Artoo's playing-mode blind spot on the reporting side: Assert-GameProfileUnchanged explicitly logs "Saves and world_bakes were not verified" instead of a false guard pass, and runner_profile_selftest.ps1 asserts that no "guard passed" text appears when Ryan is playing. However, two isolation gaps remain in the pack facts:

First, the guard whitelist in New-GameProfileGuard only tracks the profile root's logs folder, world_bakes, voidsworn_career.json, voidsworn_campaign.json (including backups), files matching "save", and godot log files. Any file written outside that whitelist in APPDATA\Godot\app_userdata\Voidsworn (for example, settings, shader caches, or other user data files) is neither blocked nor detected by the guard if a sub-tool ignores APPDATA/LOCALAPPDATA.

Second, while agent-run, checks-run (including standalone codex_issue.bat "checks "), and the preflight probe redirect APPDATA and LOCALAPPDATA to the scratch agent-profile, and run_timeout.ps1 New-GodotProfile refuses PC_REAL_PROFILE=1 when APPDATA is Ryan's real roaming folder, the pack does not show enforcement on any other launcher entry paths or sub-processes that resolve user profile paths via Windows shell APIs (SHGetKnownFolderPath / RoamingAppData) rather than environment variables. In addition, because Test-ProfilePlayer latches permanently once true during a 2-second poll, a brief launch and exit of Voidsworn*.exe or an un-argumented windowed Godot at the start of a run suppresses save and world_bakes verification for the entire remainder of the run, even after Ryan stops playing.

NOTE: Standing test suite timeouts in PR body evidence.
The PR body reports 131 passes and 6 failures tied to timeouts (including a GPU admission timeout in the watchdog test) on the author's full standing suite, though refreshed PR runner checks read PASS for standing checks and parity. Confirm those 6 timeout failures are purely environmental load artifacts rather than regressions introduced by the profile redirect or polling overhead in runner_common.ps1.

NOTE: Export template copy cost and failure handling.
run_timeout.ps1 New-GodotProfile copies installed Godot export templates from real APPDATA into the scratch agent profile via Copy-InstalledGodotExportTemplates on setup. Ensure that copying multi-hundred-megabyte export templates into fresh scratch profiles on every standalone manual checks run does not cause disk churn or timeouts under load.

PR 2631
FIX FIRST

BLOCKER: Unexplained GPU solo-slot reservation failure in PR body evidence.
The PR body states that gpu_slots_tests.js passed the changed killTestChild step (5000 ms timeout in Promise.all) "then failed its later solo-slot reservation assertion," alongside 7 total failures in the standing suite. Because gpu_slots_tests.js is one of the files modified in this PR (adopting killTestChild for waiter cancellation, watchdog kill, and final cleanup), merging while a core assertion in that modified test file fails leaves a potential teardown or slot-release regression unverified.

FIX: Synchronous busy-sleep polling blocks the Node.js event loop.
In test_teardown.js, removeTestDir retries up to 16 times with growing delays ((retries + 1) x 100 ms, roughly 13.6 s total) using synchronous fs.rmSync, and killTestPid polls testPidExists (which invokes process.kill(pid, 0) and spawns tasklist.exe on Windows EPERM) until a 5000 ms deadline. Blocking the single-threaded Node.js event loop for up to 5 to 13.6 seconds while spawning synchronous tasklist.exe checks starves timers and child exit event handlers in the same process, which can itself trigger watchdog or slot-reservation timeouts under Windows load.

NOTE: Retries treat the symptom rather than root handle ownership, and janitor_r505_tests.js lane coverage is preserved.

Root cause vs. retry: removeTestDir and killTestPid mitigate OS-level handle release delays and Windows process-termination EPERM races via bounded retries rather than waiting on deterministic handle closure from child processes (for example, janitor_r505_tests.js spawns a detached background PowerShell whose working directory is inside the fixture). However, the bounds are explicit and fail loudly with the original error or ETIMEDOUT naming the PID and kill error when exceeded, and test_teardown_tests.js verifies that EACCES/EINVAL fail immediately and a live child with a stubbed EPERM kill rejects with ETIMEDOUT.

Janitor lane coverage: janitor_r505_tests.js modifies only its finally block to call removeTestDir(fixture) after rebasing onto main, preserving its registered and idle K/L lane coverage as requested in Artoo's earlier review.
