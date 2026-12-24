# PC proof jobs from helper threads

Helper threads (Opus workers) never touch Ryan's PC themselves. They write a proof bat and the Board queues it (R334; its scope superseded by R582 for the Colab desk only).
One exception (R582, Ryan Dec 13 2026): the Colab desk thread (issue 3865) runs its own PC session for Colab only: start bakes, watch saves,
download, verify, relay manifests. It never touches the GPU queue, Codex lanes, Neon, the janitor or job folders; the Board's PC session keeps those.
This page is how to write that bat so the Board accepts it first time (issue 1303).

## Start from the template

1. Copy `tools/pc/jobs/opus_job_template.bat` to `/mnt/project-files/board/<issue>/pc/<NAME>.bat`.
2. Fill the five lines marked FILL: the job folder name, the GPU label (the issue number), the tools the preflight
   must find, and the pins (`PIN_NEW`, and `PIN_OLD` for a before and after job). Pins are full 40-character commits,
   never a branch.
3. Replace the example step with the job's own steps. Every Godot start is a job_wrap step:
   `set "JW_STEP=<name>" & set "JW_EXPECT=<output>" & call "%JW%" run <seconds> "%JW_GODOT%" ...`
   Any capture script the job adds saves pictures only through the shared stamp, `res://tools/picture_provenance.gd`
   (`save_png(image, path, stage)` or `save_jpg(image, path, quality, stage)`); a bare `Image.save_png` fails
   `picture_provenance_tests` on GitHub (RULEBOOK 2.3, issue 3050).
4. Send the path to the Board. Once the Board has queued a bat, it is never edited: a change ships under a new name.

## Capture preflight (issue 2386)

Start video jobs with `job_wrap init` and list `ffmpeg`. Set `LB_VIDEO=1` before calling `look_bench.bat` when a
later step will encode its frames, stop if the bench returns non-zero, and read `JW_FFMPEG` from the bench output's
`tools.cmd`. Stills do not need ffmpeg. The check looks on PATH and in the WinGet Gyan.FFmpeg install, as well as the
PC's explicit ffmpeg settings. It installs nothing. For other Godot still jobs, set `JW_CAPTURE_FIRST=1` before
`job_wrap init`. The disk check uses C: and the runner's `min_free_gb` setting.

The look bench checks GPU clearance and its pinned Godot before checkout. Once the pins are local, it checks the
selected rows on both before import or capture. Slots stage the fleet from `build\godot` and ignore `LB_SHIPS`.
For alternate hulls follow the `LB_FRESH=1` procedure under "GPU queue". Record the fleet source and pins.
`player_path` checks the installed pack before recording. Loose hull files cannot fix a pack, so re-export it if
the check names a missing hull. The watchdog still controls GPU admission. Run the fake-folder check in Windows
PowerShell with `powershell -NoProfile -ExecutionPolicy Bypass -File tools/pc/capture_preflight_selftest.ps1`.

## What the head does for you

`tools/pc/jobs/opus_job_head.bat`, called from the installed main copy in `tools_live` (it refuses to run from
anywhere else, except a smoke before merge that sets `OPUS_JOB_HEAD_PREMERGE=1`, which it logs):

- `init`: a new attempt folder `Downloads\voidsworn_test\<job>\out_<stamp>_<n>` (never reused); `job_wrap.bat init`
  (the tools_live watchdog with its strict hash check, the GPU label, the tool preflight); the path and sha256 of
  `tmo.bat` and `run_timeout.ps1` in `status.txt` (fail closed when either is missing); the watchdog's throwaway Godot
  profile kept on (issue 1228); Ryan's real `battle_opts.json` and `board_look.cfg` hashed.
- Tool preflight lookup (issue 1352): `ffmpeg` is `FFMPEG`, `FFMPEG_EXE`, `voidsworn_test\ffmpeg\bin`, PATH, WinGet, then `imageio_ffmpeg` asked from each candidate Python, then `site-packages\imageio_ffmpeg\binaries`; `pil` is `PIL_PYTHON`, ComfyUI's Python, `py -0p` (newest first), then `python` on PATH, skipping the WindowsApps stub; each probe has one 20 s deadline covering its exit and its output pipes (a probe that misses it has its process tree stopped and the next candidate is tried), `preflight.txt` names the source that won, and `tools.cmd` keeps non-ASCII paths intact (UTF-8 between two `chcp` lines, only when a path needs it).
- `checkout <name> <sha>`: a fresh checkout of that exact commit inside the attempt folder, from the shared
  `repo-mirror.git`; HEAD must equal the pin. With `OJ_SLOTS=1` (issue 1659, Ryan Nov 22; the template sets it to 1 since the Windows slot proofs passed, Board Nov 23; a bat sets 0 to opt out) it
  resets a warm slot instead: `voidsworn_test\slots\slot_gpu_1` through `slot_gpu_4` (`OJ_SLOT_KIND=gpu`) or `slot_cpu` (`cpu`),
  each one reused `clone --local` of the mirror. The first checkout takes a free slot (waits up to `OJ_SLOT_WAIT_MINUTES`,
  360) and a hidden holder keeps its lease until the tail lets it go or the job's cmd ends. Every later checkout of the job
  proves its holder still runs, owner.txt names its token and the lease is locked, or fails without touching the slot.
  Each reset also holds the slot's own `.slot-reset` lock and proves the lease again before letting go, so a claimant that
  gets the lease from a holder that died mid-reset waits for that reset, which then fails. A new holder also refuses a slot
  while owner.txt's job process still runs and its tail has not released it, so a dead holder never frees a busy slot.
  The tail writes that released line itself for its own token, so a dead holder under the long-lived watcher shell still
  frees the slot when the job ends. A job that dies before its tail keeps its slot until the watcher exits.
  Each checkout records its pin, clean-state stamp and lease token in `write_ledger.json` beside the slot repo. The
  reset records fleet copies by SHA-256. Writers such as stage 7 and the look-bench overlay call `slotwrite begin`
  with their own paths and `slotwrite end` when the writer exits. These calls record changes and deletions within
  those paths only. The bench pre-hook records changes across the checkout. Set `LB_PRE_SCOPE` before the run to a
  semicolon-separated list of exact repo-relative input files, with forward slashes. Other hook writes are outputs
  that must be saved or held. An empty list marks none of the hook's writes as rebuildable.
  A writer saves its output outside the slot before release. `slotwrite saved` reads back the named copies and
  records the source path, SHA-256 and saved location for each file. For example, the ship job verifies the checked
  hull folder and installed manifest in `out` and marks the folder with the attempt's ledger stamp. When the next
  ship run rotates `out`, reset finds the `out_before_*` folder with that stamp and checks each saved file there.
  A receipt for one file says nothing about any other file.
  Codex writes that made it into a confirmed push are recorded separately with Git blob hashes, never as proof of
  unstaged or staged bytes. A missing commit triggers a fetch of named branch refs from origin before the reachability
  check. If origin cannot be checked, the reset stops and leaves the checkout alone without creating a hold.
  If no mirror ref still holds a slot tip (such as a squash-merged PR head after its branch is deleted), the check asks origin once per pass for `refs/pull/*/head`, fetches an exact PR-head match into a staging ref under the mirror lock, verifies the commit, and promotes it to `refs/slot-pr-head/<sha>` (checked by exact name only); ancestors, moved heads, local-only receipts, and `ls-remote` or fetch errors and timeouts keep the slot.
  On the next reset, an output can be reset at any size only if its bytes still match the ledger and an intact copy
  at the recorded location. The three generated scenes for the installed hull and declared hook inputs can reset
  on a ledger hash match alone. A stage 7 rollback file also has to match the Git blob at its original path in the
  ledger's checkout commit. Rollback files with no match, including sidecars in the backup tree, are saved or held.
  Outside that tree, Git-ignored Godot and Python caches are covered by rule, and exact fleet input copies recorded
  at checkout remain part of the baseline.
  Unrecorded, unsealed or changed files, missing or changed saved copies, and unexplained index entries go to the
  last run's `out_<name>\slot_leftovers` before reset. Loose files under `godot/.stage7-replaced-*` are
  copied there and verified outside the 200 MB results cap. This also works for a per-hull ship attempt nested
  one level inside a pilot job folder. The ordinary cap still applies to all other leftovers and to Git patches.
  The rollback save cannot cross the PC disk floor. If leftovers cannot be saved, the slot is skipped. `hold.txt`
  names the last job and lists the unexplained paths and sizes.
  The runner tries to save a verified `leftovers.zip` under `board/gpu_slot_recovery/`. A new ledger hold emits one
  event in `board/ALERT_gpu_slots.jsonl` with the ZIP path or the recovery error. Older and daemon holds still report
  when a job waits, or when the hold reaches `gpu.holdAlertSeconds` in `facts.json`.
  It includes working changes and unproven files, plus the Git index, merge state and private objects. It reuses identical
  mirror objects and skips the warm import cache and proven copies. If the ZIP cannot be verified or would cross the disk
  floor, the event reports that failure and the original stays held.
  For a conflicted base merge, the Board runs `slotrelease slot_gpu_2 merge` on the current `jobs/opus_job_head.ps1`
  (substitute the held slot name). Leave `hold.txt` in place. The command locks the idle slot, saves and verifies a fresh
  ZIP, aborts the merge, restores tracked files to HEAD, and removes the hold only after checking that the index and
  tracked files are clean. If saving or clearing the merge fails, the slot stays held. Untracked files stay for the
  normal reset. For other holds, the Board can review the verified ZIP and remove `hold.txt`.
  If the regular reset still refuses the old work, the next lease keeps the original checkout beside
  the ZIP and seeds a new one. Nothing is deleted from the original checkout by that recovery step.
  The reset checks out the pin, keeps `godot\.godot` and syncs the fleet from `build\godot` under the same lease.
  Every slot job uses this fleet. The pin owns tracked files. A byte-identical ship file and its local `.import`
  and `.uid` stay in place without changing their times. New copies retain install times and inherit missing import
  settings from the build. Changed assets keep their sidecars but invalidate their individual import stamps.
  Non-ship `.import` sidecars stay warm too. The ledger lives with the slot, so relaying an attempt does not erase
  its proof. A publish after checkout changes nothing in that slot. A slot job has no
  checkout of its own for the tail to remove. Codex A and B lease these GPU slots for their checkout, while C to L keep
  their code-only copies. Contrast pilots reuse the lane's live slot when run inside it, or lease a slot at the reviewed
  pin when run separately. A contrast import requires a warm cache and has a 120-second ceiling. Ship jobs lease a slot
  at the branch pin and keep its import cache on PASS unless C: is below the configured disk floor. A full ship job refuses
  to start inside a warm Codex lane. Queue it separately so it can get its own slot. The ship job keeps a
  checked install in its own output, so a later publish can lease a slot at the reviewed pin after the build slot is reused.
  The ship job takes a separate lock in `JOB_DIR` (`.ship-job-lock.json`) before copying the running batch or rotating
  `out`. A duplicate launch stops with the holder's name and PID on the console or in the caller's log. It leaves the
  running attempt's files alone. The lock is held through the final report and scratch cleanup, and a new launch can
  reclaim it from a dead holder.
  The ship job locks its recipe folder before taking a warm slot and keeps the lock through all stages, export and report
  collection. Another job for that folder waits up to 3600 seconds (`SHIP_LOCK_WAIT_SECONDS` can lower this). Its
  `out\result.txt` names the holder while waiting and records when a dead holder is reclaimed. Different hulls can still
  build in parallel. Lock records are stored in `.ship-job-locks` beside the hull folders. No hull files are moved or deleted.
  The shared installed `ship_job.bat` uses `pc/ship_recipe_lock.js` from tools_live. Refresh tools_live when installing this
  batch, after older jobs that do not take both locks have finished.
- `ships`: verify the slot fleet from checkout and record its identity. Single-side jobs leave `OJ_FREEZE_SHIPS` unset
  and pay zero snapshot cost: on a slot, checkout syncs from `build\godot`; for a private checkout, `ships` copies built
  hulls from `LB_SHIPS` (default `build\godot`): `gen` whole with plain `/E`, no skip flags, so the source wins (its
  `manifest.json` is how the game finds the hulls, and the job fails without it), `assets\ships` with `/E /XC /XN /XO /XF
  manifest.json README.md a4_props.gd *.uid /XD test previews`; robocopy 8 or more fails; then any tracked file that
  differs from the pin fails the job (a stale `a4_props.gd` broke 1236 RUN3), and so does any copied ship whose glb time
  and size differ from its cache's `src` stamp (a publish between the two copies). The measured hulls are listed in
  `<checkout>_ships_identity.txt`, and every later checkout in the job must list the same hulls as the first (so OLD and
  NEW arms measure one fleet). Set `OJ_NEED_HULLS` to the codes your fixtures draw and each must be a matching ship.
- Frozen ship snapshot for paired jobs (issue 3504): paired head-vs-control bats set `OJ_FREEZE_SHIPS=1` before `init`
  (`OPUS3096_BAKES.bat` sets it, and `opus_job_template.bat` sets it when `PIN_OLD` is defined; `OPUS3055_EXE.bat`
  clears `OJ_FREEZE_SHIPS` and keeps `tools/pc/jobs/exe3055_ships_snapshot.ps1` with `exe3055_ships_snapshot_hashes.txt`
  as its single snapshot owner so it never double-snapshots). The head copies and SHA-256 hashes the installed fleet once
  into a job-owned `<attempt>\ships_snapshot` (marked with `.opus-ships-snapshot`) alongside `ships_snapshot_hashes.txt`
  and `ships_snapshot_identity.txt`, failing closed if `gen\manifest.json` changes mid-copy or any hull fails the stamp
  check. The snapshot is taken lazily: before the first warm-slot reset when `OJ_SLOTS=1` (so `Reset-SlotInner` sees the
  marker and syncs both sides from the snapshot), or on the first `ships` call when `OJ_SLOTS=0`. Both sides import from
  the snapshot, never from live `build\godot`, and `ships` runs `shipverify` on every side to verify its hull identity
  and every untracked ship file's SHA-256 against `ships_snapshot_hashes.txt` and `ships_snapshot_identity.txt` (in
  addition to the `ships_identity_first.txt` guard). Pre-relay slot saving (`Save-SlotBeforeRelay`) also classifies slot
  files against the snapshot hash list so a mid-run publish does not turn frozen snapshot files into slot leftovers. In
  `tail`, `dropships` removes `<attempt>\ships_snapshot` before relay while keeping `ships_snapshot_hashes.txt` and
  `ships_snapshot_identity.txt` (set `OJ_KEEP_SHIPS_SNAPSHOT=1` to keep the snapshot folder locally; `relay_push.ps1`
  always skips `ships_snapshot` and `ships_snapshot.staging` so a kept or interrupted snapshot is never pushed).
- Second-checkout disk check and paired `OPUS3055_EXE.bat` (issue 3504): before creating a second fresh checkout or
  resetting a paired warm slot (`OJ_SLOTS=1`) for a second side, `opus_job_head.ps1` checks free disk space against
  `floorGb + warmSlotGiB` from `facts.json` (using `diskcheck` / `Assert-CheckoutDiskSpace`) and fails early with a clear
  message instead of failing after an import. `OPUS3055_EXE.bat <candidate commit> [control commit]` accepts an optional
  second 40-character control commit, runs `diskcheck` before side 1 when a control commit is given, and runs both `new`
  and `old` under one job head and frozen snapshot; because the control side reruns the full cold import (5400 s
  ceiling), ships cache, export and exe battles in the same job, a paired control run roughly doubles job duration (size
  the queue slot accordingly).
- Status lines show checkout, ships copy and relay with `gpu=none`. The watchdog reports the actual GPU mode and
  whether a booking was released for each command. Successful Godot imports report `reimported=N` from the editor
  scan, and a same-pin reuse reports zero. Sky 2662 verifies both pins first, uses one slot for a shared asset tree,
  and releases it before taking a different slot when asset inputs differ. Run the updated sky bat with the new
  slot tools and a #2662 candidate pin, which supplies the capture and sheet scripts. Its two world bake caches are private.
- `tail`: hashes Ryan's options again (a change fails the job), then `job_wrap end`: `done PASS` or `done FAILED`,
  then `all done`, and exit 0 only on PASS. Then the checkout step (`opus_job_head.ps1 dropcheckouts <attempt>`) runs
  for this attempt only (earlier attempts go through their own waiter or the janitor; review of PR 1644). An attempt's pinned checkouts (rebuildable from their pins, up to
  22 GB each) go only when its `done.txt` says PASS and a relay branch on origin holds every file of its `out_*` folders
  at `<tree folder>/out_<name>/<path>` with the same bytes. The head proves the relay itself (issue 1535, Nov 22): no
  session writes a receipt by hand. Where to look is, in order, an older `relay_receipt.txt` (`<board/pc-out branch> <tree
  folder>`), the attempt's `relay_branch.txt` that init writes before any result exists (`relay/pc-out-<job> <attempt
  folder name>` since issue 1657: branch `pc-out-<job>` of the private relay repo `rcbailey12/voidsworn-relay`, held in
  its own `relay-mirror.git`; since Dec 7 2026 `relay2/pc-out-<job>`, the same branch on `rcbailey12/voidsworn-relay-2`
  in `relay2-mirror.git`, where every new relay goes (RULEBOOK 3.3a); an older `relay/` guess is read as `relay2/` once
  that mirror's branch holds the attempt's folder; a `relay/` receipt still proves only on the old relay repo; older
  attempts name `board/pc-out-<job>` on the main repo, also printed in status.txt), or else by the job name, the
  relay-2 repo's `pc-out-<job>` when its mirror has it, then the old relay repo's, else `board/pc-out-<job>`; `git ls-remote`
  must show origin holding that branch at the commit checked in the shared mirror (the mirror is fetched once when it
  does not). The Board relays an attempt in that layout with `tools\pc\relay_push.bat <job> <attempt folder>` (the attempt
  folder at the tree's root on the relay repo's `pc-out-<job>`, adding to the branch for later attempts; RULEBOOK 3.3a) and then runs `dropcheckouts <attempt>`; a later tail of
  the same job repeats the check. The janitor (nightly, on low space, and after enabled jobs) runs the same proof over every PASS attempt that still lists
  checkouts (`opus_job_head.ps1 dropjobs <job>`, `dry` on a janitor dry run), so no hand step is needed after a relay. Ship jobs' `droprepo` looks the same way for `board/pc-out-<job>` with `<job>_out`. A file over 10 MB the relay left out counts only when it is
  absent from the tree and the relay's own `<tree folder>/skipped_over_10MB.txt` lists that exact path (with `\`) and its
  size in MB; it stays on the PC, since out folders are never removed here. No receipt or any other difference keeps
  everything, and the log names the first files that differ or are missing. A proven checkout is first recorded in its folder's
  `removing.txt` (`<name>.removing <commit>`), renamed whole to `<name>.removing`, then removed; a file that stays locked
  (Defender, a survey) is retried for about 30 s, and what a lasting lock leaves is that recorded folder, which the next
  run of the same step finishes only for a listed checkout (or `repo`) whose HEAD, if still there, is the recorded
  commit. Any other `.removing` folder is left alone (issue 1497, Nov 21). A failed or unfinished attempt is never
  touched by this step (the janitor's rules cover it). Per checkout: listed in `checkouts.txt` by the head, `.git\HEAD`
  still the pin, every local branch in the mirror (a local merge only when git rebuilds its exact tree from its two mirror parents),
  no stash, nothing staged, and no link or junction anywhere between `voidsworn_test` and the folder. Proven leftovers go as they are: the import
  cache, a ships copy whose sha256 matches the ships step's copy-time record (`<checkout>_ships_copied.txt`, written right after the copy
  and only for files whose bytes match `build\\godot` then, so a publish
  later in the night no longer makes every copy look changed) or the shared build, a byte copy of a tracked file, and a
  `.import`/`.uid` sidecar of one of those. Anything else the job left (a `build_info.json`, a changed `.import` file, a
  new ship file) is saved first into `out_<name>\checkout_leftovers` (working-file changes as `changes.patch`, other files
  copied and read back by sha256, `leftovers.txt` lists them); more than 200 MB, a staged change or a nested repo keeps
  the checkout and is logged. Issue 1497: on Nov 21 every passing job kept its whole checkout for one such small file and
  C: fell from 176 to 55 GB in three hours. The step ends with `disk: checkouts freed <GB> in all, C: <GB> free`. Links go
  as links, nothing goes during the Board's PC pause, `out_*`, the logs and the ship records stay, and
  `OJ_KEEP_CHECKOUTS=1` skips the step at the tail. Known and accepted: clearing read-only on git packs also clears it on
  the mirror's hard-linked copies, the logged GB counts hard-linked bytes the mirror still holds, and an error
  mid-removal leaves a half-removed checkout behind.
- The relay lands after a job's tail, so the tail also starts a hidden waiter (`opus_job_head.ps1 dropwait`, the
  attempt in `OJ_DROPWAIT_ATTEMPT`, never on its command line; log `<job>\dropwait_<attempt>.txt`; a launch that fails
  is logged as one in status.txt). For a passed attempt only, it asks origin (`git ls-remote`, no prompts, 120 s limit)
  for the attempt's relay branch every 5 minutes. With the branch there it takes the job lease and the issue lock,
  then the janitor's checks (the Board keep list, no running process naming the job folder, no PC pause), then the
  same drop as `dropcheckouts`: the mirror writers' lock, a fresh relay proof (each result root a plain folder), any
  recorded unfinished removal of a listed checkout at its listed pin, then each checkout with the checks repeated
  right before its rename. Any refusal is tried again: at once when the branch moves, else after a wait that doubles
  from 5 minutes to an hour. Nothing new starts after 12 hours, and the mirror lock wait ends there too; only a
  removal already under way finishes, and a Git fetch inside the proof can still run past it (it has Git's
  low-speed limit, not a hard one). The janitor's relay sweep covers anything later. `dropwait <attempt> dry` looks
  once and runs the dry proof: no lock, lease, log, fetch or removal. `OJ_NO_DROPWAIT=1` skips the waiter (issue
  1396; Nov 22, with a new job name every night no later attempt cleared the last one: 20 checkouts, about 8 GB each).
- Attempts relayed before that under another branch name or folder (such as the pc-out branch of issue 1547) name no place the
  proof finds. `opus_job_head.ps1 relayfind <attempt>|all [dry]` looks through every `board/pc-out-*` branch in the
  shared mirror for the folder that holds all of a passed attempt's result files byte for byte, and writes only that,
  as a new `relay_found.txt` in the attempt (never over a file it already has; issue 1739: the `relay_branch.txt` the head
  writes at init no longer stops the search, so a job the Board relayed to `board/pc-out-*` instead clears too, and
  `relay_found.txt` wins over that init guess). It removes nothing: the waiter
  and the janitor's relay sweep still prove the bytes under the mirror lock before any drop. dry writes and fetches
  nothing (issue 1695). A job that was never relayed is not found and keeps its checkouts.
- Every live removal that rests on the shared mirror (the job head's relay sweep and `droprepo`, the janitor's helper
  folders and kept checkouts) holds the mirror writers' lock `repo-mirror.git.lock` from its last proof through the
  delete, so no lane's fetch or prune can drop a ref the proof read in between (issue 1396, Artoo on PR 1592). A lane
  fetch waits meanwhile; the janitor waits up to 10 minutes for the lock, then keeps the folder. Dry runs never take it.
- Older ship job receipts may still have their own clone. For those receipts, `publish_ship.bat`
  removes the clone after a published PASS (`droprepo`: HEAD must be the published commit, every file in the job's
  `out` relayed per `out\\relay_receipt.txt`, which the Board writes when it relays out, or passes as `droprepo <job>
  <commit> <code> <branch> <tree folder>`, every local commit in the shared mirror or a merge of mirror commits, every tag or other non-branch ref in the mirror under the same name and object, no stash or staged change;
  installed files matching the collected export count as
  rebuildable, anything else is saved into `out\checkout_leftovers_repo` first). For abandoned clones see the
  janitor's 72-hour rule below (issue 3773). A second publish from the same job folder needs a new ship run. It also writes `manifest_patch_<CODE>.json`
  in its publish folder, which the Board applies with `publish_ship.py apply-patch` and commits with the publish so
  `godot/assets/ships/manifest.json` follows every publish (issue 1357).
- `tools/pc/manifest_drift.bat` (issue 3056) keeps that from depending on memory: at the end of every `publish_ship.bat`,
  after every stage 7 install whose `INSTALL_TO` is build\godot (`7_export.bat`), and once a night in the janitor, it
  compares build\godot's `assets/ships/manifest.json` with main's (downloaded at main's commit) and writes
  `manifest_patch_<CODE>.json` for every row that differs, plus `drift.txt`, under `voidsworn_test\manifest_drift\`. When
  anything drifts, and the drift is not the one relayed last, it relays the folder to `pc-out-manifest-<yyyymmdd>`. The
  Board applies the patches with `publish_ship.py apply-patch` on the PC (it rechecks the live row) in one PR; a row
  listed "refused" or "wrong files" (installed files do not match the row; nightly and by-hand runs hash every hull) or
  "direction unknown" needs a look first; a patch made against a main row that has since changed is refused. It is a report,
  never a gate: no caller fails on it. Run by hand: `manifest_drift.bat` (reason defaults to by-hand).
- `opus_job_head.ps1 survey` lists every job checkout and ship clone on the PC with its size and state, read only, for
  a Board one-off cleanup request to Ryan.

Ryan double-clicks `janitor_task.bat` once from the current `tools_live\<version>\pc` folder after the tools update
(read `tools_live\current.txt` for the version). It installs or updates the **Voidsworn Janitor** task for his signed-in
Windows account with limited privileges. Windows starts `janitor.bat --nightly` at 3:30 AM Central each day, using the
tools version current at launch. The task can wake the PC and retries every 15 minutes for two hours if a pause or another
cleanup delays it. A GPU solo claim also defers the nightly run without spending the date. Shared GPU claims allow the
nightly run. Leave the Windows account signed in overnight so the task can use its Git credentials. The nightly date
and lock prevent a second cleanup that night. `janitor_task.bat --dry-run` previews the task and prints the exact action
Windows will run.

The current GPU watcher checks for the scheduled task once at startup and never runs nightly cleanup itself. For the
issue 2777 rollout, the Board stages the current `watcher.bat` and `watcher_b.bat` in the PC root and checks Startup points
to `watcher.bat`. With both queues idle, Ryan closes the old `watcher_1120.bat` and any old Queue B window, runs
`janitor_task.bat` from current `tools_live`, and starts the new root `watcher.bat`. Do not reuse `SWAP_WATCHER_1120.bat`.
For the live check, compare the janitor's start and exit lines with a GPU job start in `queue/logs` between them.
`janitor.bat` and `janitor.bat --dry-run` preview cleanup. A manual live run needs `janitor.bat --live`.

### Git cache upkeep (issue 2181)

Mirror writers fetch heads and tags only. A new or reused agent lane does not fetch
`board/pc-out-*` heads, but old copies are not removed when a job starts. The nightly
janitor runs Git GC under each available mirror's writer lock with a two-week grace
period and leaves reflogs intact. It drops only its own timestamped logs older than
30 days, respecting the keep list. Preview both with `janitor.bat --dry-run`.
The nightly pass saves its lane, TEMP, Neon, bench, Codex shots and job cursors before storage upkeep starts. Git GC
runs one mirror at a time and skips a mirror another writer holds. Before each GC it rereads free physical RAM. It stops
starting mirrors until the next night if the reading is missing or is not above the `ramFloorGb` floor plus the
`janitor.mirrorGcRamGb` budget in `tools/pc/facts.json` (8 + 3 GiB by default). Git uses one pack thread and a 512 MiB
delta window. Windows caps committed memory for the whole Git process tree at the declared budget.
Each mirror gets up to 15 minutes. If GC fails or times out, the janitor keeps the mirror lock until it has tried to
remove only `objects/pack/tmp_pack_*` files that appeared during that attempt. It leaves older files, linked paths,
files on the keep list and files still open in another process alone.
Nightly Git GC needs enough disk for a fresh pack above the job floor, and the janitor sweeps closed `tmp_pack_*` files more than 24 hours old from known mirrors and checkouts, respecting pause, locks and the keep list.

For live helper cleanup, a legacy code-mirror relay tip also has to match the
current tip on the game repo. The private relay requires the same check against
its own origin. A mirror-only tip is useful to inspect in a dry run, not authority
to remove a result. For an approved result folder with top-level media, the Board
can use `relay_push.bat <job> <result folder> results` to relay it to the private
repo. A missing file or unproved change keeps the local copy.

For CI, apply PR 2196's workflow patch first, then
`contrib/codex/issue-2181/w11-after-2196.patch`. Standing checks use the lane
sparse inputs and read omitted tracked paths through the index. A16 retains
`.github/actions`, `tools` and `godot` so both fresh and stale fixture paths can
run. Re-run Standing checks and A16 on GitHub after the Board applies both patches.

The Board can run `prune_relay_branches.ps1 audit` to list every legacy relay head
and its proof against the live private relay. `audit-cached` is read-only and does
not clear any branch for deletion. A matching tip, or every tip path matching by
mode and object ID on its named counterpart, is required in addition to the old
keep rules. Any missing, changed or unreadable counterpart keeps the branch.
Preview local Git caches with `compact_repos.ps1`. Only the Board's `-Live` run
with idle lanes drops cached pull refs and legacy copies proven elsewhere.
Mirrored legacy heads also have to be gone from the game repo first. The compactor
never deletes an upstream branch.

### Codex lanes

The Remote Control session runs `tools\pc\stop_run.bat <issue> <run>` only on Ryan's typed stop in the Board thread.
If that stop fails partway through, rerun the same command to finish it. A stop receipt can only resume the exact claim it recorded.
For an emergency stop of one running GPU queue job, run `tools\pc\stop_run.bat -GpuJob <queue-name>` (or `stop_run.ps1 -GpuJob <queue-name>`); it writes a claim-bound park intent before stopping only that verified worker and process tree, refuses zero, ambiguous or actively measuring solo timing matches, and parks the batch in `queue\parked\` (`status = 'parked'`) with no attempt used and outputs left in place. A parked job stays parked across queue scans until you explicitly resume it with `tools\pc\stop_run.bat -ResumeGpuJob <queue-name>` (which returns it to the front of `queue\` on current tools with no attempt used). If a stop dies halfway after writing the intent, normal finish and `queue-recover` consume the intent and park the job without spending an attempt.

The Board's Dec 2 dispatcher and waiters are in `tools/pc/queue_1202.ps1` and `tools/pc/queue_wait_1202.ps1`.
When switching to the repo copy, stop the old Board dispatcher first. Start the new one from the verified tools_live version.
It still reads `board\queue_1202.txt` and writes `board\lane_dispatch_1201.txt` under `Downloads\voidsworn_test`.
It starts a job only with at least 8 GB of free RAM and defaults to 4 active jobs.
Append one row per job in the form `<issue> <run> <model> [fast] [ab]`. The `fast` token is retained for historical
receipt parsing only: per RULEBOOK 2.7a (R559) no new Codex job gets `fast`, and the dispatcher ignores the token when
launching a job (`tools/pc/queue_1202.ps1` always sets `CODEX_FAST=` empty). Use `ab` for work that needs lane A or B.
The issue body supplies the effort (low, medium, high or xhigh)
and the current-job brief. The queue run number does not have to match the brief heading. If a run number already has
a STARTED entry, the dispatcher logs one REFUSED receipt for that row. Append a new run number. Do not rearrange old rows.

The waiter accepts `-Issue <n> -AfterRun <r>`, `-Branch <branch> -EarlierTip <sha> [-RequireChecks]`, or `-GpuIdle`,
each with `-Line "<queue row>"`. It appends the row only after the gate passes. The GPU waiter marks the row `ab`
so a later change in lane availability cannot send that job to a code-only lane. Wait verdicts are in
`board\queue_wait_1202.txt`.

A and B still write logs to their board folders and take the existing lane lock there. Their agent works in the leased
slot, which is held through local checks and publishing. A confirmed push is recorded in the local mirror before release.
The existing slot rules keep unproven local work. Fresh look-bench copies check out only `godot`, `tools` and, on the tool
side, `docs/shots/look_bench` for the baseline.

### GPU queue

Put one declaration in the queued wrapper. Use `rem PC_GPU_QUEUE=staged 1 4` for a look bench, clip or contrast capture,
`rem PC_GPU_QUEUE=shared 1 4` for a job that needs an uninterrupted booking, or `rem PC_GPU_QUEUE=solo` for a speed test.
A solo step (a timed step in a staged job, or a direct speed test) waits only for GPU steps live now, so it starts at the
next step boundary. An open timing window holds other jobs' GPU steps, but does not block staged or shared setup
that can use a free warm slot (issues 3182 and 3297). Its admission timeout pauses while it waits behind a live solo claim or drains live jobs admitted
before its wait began. The wait log marks that as draining time. A solo waiter still times out after its admission budget
plus the 90-minute timing window limit, even if it has been behind another solo the whole time. A job admitted later, a dead claim, or a RAM, VRAM or disk
shortfall alone still counts (issue 3195). Set `PC_GPU_MODE=solo` only around steps that measure frame or load time, never around picture
captures or clips; `node tools/pc/solo_steps_lint.js` checks every job bat, and a step that needs solo for another reason
says so on the line above the set: `rem PC_GPU_SOLO_WHY=<reason>`.
Before queueing any PC job bat, run `node contrib/opus/tools/job_bat_lint.js --file <path>` (also in Standing checks)
to catch `PC_GPU_QUEUE=solo` paired with `look_bench`, non-CRLF line endings, parentheses in `JW_STEP`, and Windows
PowerShell 5.1 syntax or `ConvertFrom-Json` pipeline cast traps (issue 3513).
A staged job checks RAM, disk, GPU clearance and warm checkout availability before launch. It reserves no GPU or VRAM.
Each windowed Godot render books through `tmo.bat`, then releases as soon as that render exits. Checkout, headless import,
sheets and relay do not book. An unmarked batch still runs serially, so mark the outer queued wrapper to allow overlap.
For an outer wrapper that builds one known hull in the shared recipe root, add `rem PC_GPU_SHIP=chorus_C11`.
The queue keeps it pending while that hull is held, without spending an attempt. A wrapper that chooses its hull at
runtime, uses a private recipe root or builds several hulls should omit the mark. The ship job still locks each folder.
The optional numbers declare RAM and VRAM in GiB for the watchdog steps. Give each parallel
job its own output folder and warm checkout or private bench home. Unmarked batches still run alone in the main
watcher because they may write into the shared build. Before either kind of claim, the watcher looks for a free warm
GPU slot. If none is free, the oldest batch stays queued without spending an attempt or skipping ahead. A hold on an
eligible slot raises a Board event naming the batch. A wrapper that explicitly sets `OJ_SLOTS=0` or `OJ_SLOT_KIND=cpu`
does not need a GPU warm slot. The watcher refreshes tools before the
first job in a group and sets `JW_NO_REFRESH=1` so the running jobs do not replace those tools.
For a timing-only staged continuation, add `rem PC_GPU_TIMING_AFTER=<picture-batch.bat>`. Once its picture batch is
done, the next continuation can use a free warm slot to prepare while the current solo step measures. Only one next
timing continuation prepares or waits ahead, and each measurement still takes a solo watchdog claim.
Both marked and unmarked batches use the same attempt counts and status files. A watchdog admission or slot-lock
timeout requeues the batch up to twice. A run that exits unverified goes to `failed`.

The root watcher checks admission before launching warm slot repair in a background worker. Dispatch does not wait for
repair. Both busy and idle ticks share one cooldown under `queue/` and launch repair at most once a minute. Watchdog
waits do not launch slot repairs. The worker logs releases and reasons for keeping a hold in `queue/logs/watcher.log`.
A failed-attempt hold needs proof its owner stopped, free slot locks and no process naming the slot. The worker preserves
the checkout if present, even if the owner never wrote `released`. After two hours,
an unowned GPU hold is eligible even with an unfamiliar note, provided the lease and reset locks are free and no running
process names the slot folder. The marker and any old checkout move to the slot's `saved-leftovers` folder. Nothing is deleted.
For write-ledger holds and resets, rebuildable Godot caches and ship exports with matching bytes in the installed fleet,
current tools, main, or the source attempt's confirmed relay do not need a second save. When unique leftovers exceed the
200 MB results cap, `slot_cpu` and the GPU slots save them on the same drive in their own `saved-leftovers/overflow-*`.
The slot reads the copies back with SHA-256
before removing the source files or resetting tracked changes. A later reset recognizes a loose file already saved at
the same relative path with the same hash. The store allows up to 8 GiB and 32 saves per slot and respects the PC disk floor.
If the save cannot be made or verified, `hold.txt` names the reason and the watcher retries. A disk-floor hold says to
free space so the watcher can retry automatically. Other unproven holds still stay put.
The janitor can age out overflow saves after 24 hours once the exact saved files are proven on the source job's relay in
`out_<checkout>/slot_leftovers/`. A results receipt without those bytes is not enough. Evidence folders with whole
quarantined checkouts are not part of this trim.
A queued GPU step still waiting after 20 minutes on an older tools version yields to the current version without spending
an attempt. Its batch returns to the front when it exits. An active GPU claim is never interrupted. A retried warm-slot
job prefers its old slot when available. It skips a plain headless import only if the batch, pin, engine, verified tools,
local project inputs and finished import cache still match the checkpoint. A missing or changed proof runs the import.
Waiters started before this retry protocol must drain on their original tools. Each watcher takes over stale locks only in its own queue.
After one restart with the new root bats, both load the current `tools_live` copy between queue ticks without dropping
their locks. `stop.request` stops both at the next tick. Remove it before starting them again. Lane B also stops if the
root watcher's lock is gone, and logs that in `queue_b/logs/watcher.log`.
Job wrappers use `PC_GPU_QUEUE_MODE` to check the queue mode, since even staged jobs get a token.

`tools/pc/jobs/look_bench.bat` uses one `slot_gpu_N` and archives only the pinned bench tools. It keeps the slot's
`godot\.godot` cache. Clips already in a leased slot borrow it without resetting or releasing it. For the same pin and
unchanged project inputs, set `LB_TOOL_REF` to the game pin and use `look_bench_import.bat` for the clip runner's initial
headless import, with `LB_IMPORT_KEY` set to the full pin and `LB_IMPORT_STATE` set to `%OJ_OUT%\look_bench_import.txt`.
Off and all can keep separate result homes without more imports. A pre-run hook that changes the project needs its own
checkout. In a leased slot the bench hashes changes immediately before and after the hook, even if it fails. A bench
switching pins in the same live lease can reset completed hook writes that still match the ledger without saving them
as leftovers. For the next attempt, only matching declared hook inputs get that treatment. Unrecorded or changed
files still go through the normal save and hold checks. The bench keeps its results in `LB_HOME`, outside the checkout.
For an intentionally fresh run, set `LB_FRESH=1` in a dedicated wrapper with `OJ_SLOTS=0`. Set `LB_SHIPS` to the alternate built Godot folder for this mode only. The bench removes only
that run's private copy and its import cache after the relay confirms all runs and sheets. If proof fails, it reports the
path and keeps the copy. The step boundaries and actual render claim and release appear in the bench's `status.txt`.

`tools/pc/gpu_slots.js` checks RAM, free VRAM from `nvidia-smi` (at least the job's declared need), and C: space
strictly above the configured floor plus projected growth and outstanding disk reservations. Since PR #3696 (issue 3515),
disk is reserved up front before checkout/setup (`DISK_OK` / `DISK_HOLD` with `remainingBytes`), and shared import misses
print their exact cause so parallel jobs cannot race C: below the floor while lighter `staged` jobs still run around a
cold-export `DISK_HOLD`. Generated overnight export batches must declare `rem PC_GPU_QUEUE=staged` (PR #3741, issue 3740,
enforced by `contrib/opus/tools/overnight_export_tests.js`), and `tools/pc/jobs/g2_export.bat` unconditionally sets
`G2_REBUILD=1` whenever `assets\ships\manifest.json` exists, checks pre-promotion gates before swapping `build\export`,
and runs `janitor.ps1 --after-export` to clear stale candidate folders (PR #3734, issue 3727). The floor defaults
to 30 GiB (`min_free_gb` in `work217/runner_settings.txt` overrides it). The waiter's `waiting_deps` default of 42 GB and the shift reserve in HANDOFF section 0 are separate
checks (RULEBOOK 3.4).
For a GPU job with no Godot checkout or slot, such as the Board's `lw_drive_plume` Blender re-bake (#3904), put `set "PC_SETUP_GIB=1"` on its own line in the job bat to book 1 GiB for setup. Use the job's actual size. A checkout or slot request with that declaration is refused.
The RAM floor is 8 GiB after the admitted need, set by `ramFloorGb` for all PC launchers (R539).
A job preparing to use the GPU reserves its admitted
memory until the live reading can account for its child. A queue reservation and its watchdog step count as one job.
There is no job-count ceiling (issue 3095, R556): declared RAM and VRAM, the RAM floor, live free VRAM on the 16 GB card
and disk decide. Six warm slots are listed in `tools/pc/facts.json`; a queue job needs its own, so they bound queue jobs.
The old `gpu_slots.json` count is no longer read. Slots 3 and up are seeded only when first needed and disk clears the
same threshold. The janitor follows the same list and hold rules for all of them. GPU clearance still wins, timing still runs solo, and the decision and numbers go to
`queue/logs/gpu_admission.log` and, for the watchdog's check, the job log.

**Measured RAM (issue 3854).** Before starting a non-timing batch, the watcher needs three measured runs in `gpu_admission.log`, each with skipped reads below 10% of its sample count. Runs must share the batch stem or match both the `opus_job_head` steps and scripts and the screen or job ID. HUD runs cannot qualify Shipyard. The watcher takes the highest qualifying private RAM peak plus 15%, with a 2 GiB minimum, only if that lowers the declaration. Both logs say `admitted on measured peak`. The 8 GiB floor, VRAM and running jobs stay unchanged.

**Lean slots (issue 3854).** The Shipyard wrapper hid the slot settings, so setup charged 52 GiB (55.8 GB) above the 42 GiB minimum (45.1 GB). That covered 24 GiB for checkout and fleet, 12 for import and 16 for export. The watcher reads the single local batch called by the wrapper for `OJ_SLOTS=1` and `OJ_LEAN_SLOT=1`. To reserve 12 GiB it checks the first available GPU slot in job head order, then checks again before launch. Its `write_ledger.json` must match `last_use.txt` and the clean Git checkout's HEAD. Uncertain selection, missing proof or a dirty tree keeps the cold estimate. Paired exports keep their full budget.

New capture bats from `tools/pc/jobs/opus_job_template.bat` use a warm checkout and a shared world bake cache.
Each slot has its own bake writer folder and usage index. The head links only completed maps to the shared cache,
so parallel bakes never write the same temporary name. For a deliberately fresh checkout or cold world cache,
set `OJ_SLOTS=0` or `OJ_SHARED_WORLD=0` and give the corresponding `OJ_COLD_SLOT_REASON` or
`OJ_COLD_WORLD_REASON`. A fresh checkout also uses a private world cache. Replace older capture bats under a
new name rather than editing a queued bat.

The capture template shares files of at least 1 MiB through a read-only NTFS pool under `slots`.
Identical tracked files, generated ships and completed imports use the same backing file across slots.
An exact pin can seed a cold checkout before Git writes its files. Built ship files already in the pool are
linked before the copy, with their original timestamps. A matching pin, fleet and Godot executable can seed
the import cache before Godot starts, with private copies of its small metadata files.
Git and atomic Godot saves replace a changed file only in the writing slot. A job that edits files in place
sets `OJ_LEAN_SLOT=0` and gives `OJ_PRIVATE_SLOT_REASON` so the head makes its protected paths private first.
A new pin or fleet can still need temporary space during checkout or import. Keep the full disk guard.

For sky #2662, stage `capture_sky_2662.bat`, `timing_sky_2662.bat` and `sky_2662_files.py` in the same job folder.
Queue the capture wrapper as staged. The before bundle in `shots/before-cache` carries its exact before commit and picture
provenance. A matching bundle skips the before checkout, import and captures. Keep the capture attempt until timing is done.
After capture PASS, put a new staged wrapper at the back of the GPU queue. Have it call `timing_sky_2662.bat` with the
`out_...` folder name printed in the capture handoff. The timing job reuses the after pin in a warm slot, books solo for
the two preview resolutions and the #207 scene gate, then releases the slot. It checks that the fleet still matches the
capture and runs the pinned sheet builder with the new timing receipts. Only after the combined gates pass does it copy
the sheets and sidecars to `shots/run-RUN-AFTER_SHA`. Pass the same `SKY_REVIEW_ROOT` to both wrappers if overriding it.

Defaults are 1 GiB RAM and 4 GiB VRAM per job (18 GiB RAM for a Trellis label, which took 12.3 GB on Dec 2 and 17.5 GB on Dec 3). For direct `tmo.bat` calls set
`PC_GPU_RAM_GB` or `PC_GPU_VRAM_GB` to declare a different need. Without an explicit VRAM declaration, the legacy
`PC_GPU_WEIGHT` multiplies the 4 GiB default (Blender defaults to 2). It does not use up multiple job places.
On rollout, drain the current GPU jobs, refresh tools_live, then restart the PC root watcher from the new copy.

The pilot, weapon and death bake launchers log a CPU-only Mantaflow sim and then a separate Cycles render. The render
takes the GPU claim and reads the cache in that attempt's scratch directory. A missing or changed cache stops the render.
**Check tier (R535, R536, issue 2755).** After Base and resume prep, Codex and Workhorse pass the validated issue
body and the branch diff against the runner's fetched main to `tools/ci/tier_floor.js`. Both record the result in
`effective_tier.txt`. A fresh checkout has no agent changes yet, so the brief uses the issue tier until there is
a diff. Light briefs ask for the Done-when check only. Normal adds focused checks. Heavy also gives the full local
commands for when they are needed. The post-job smoke step below is separate.

**Codex model preflight (issue 2755).** If the probe hits its 90-second cap, the runner verifies that the probe tree
stopped, then tries once more under the same run and claim, in a fresh probe directory. Both attempts go into
`preflight_log.txt`. A second timeout or any other probe failure stops before the agent starts.

**Proposed CI handoff for issue 2755.** Current CI still follows the normal path (RULEBOOK 2.10). The following
changes to `.github/workflows/checks.yml` require workflow write access and are pending.

1. Keep the existing pinned-main, conflict, exact-open-PR-head and saved-results checks. In `changes`, classify the
   union of the branch-side and pinned merged-tree changed paths with `node tools/ci/tier_floor.js <paths-file> [issue-body-file]`.
   Pass the NUL-delimited paths from both `--name-only --no-renames -z` diffs. After verifying the exact PR head,
   take the issue number from a recognized job branch as in `auto_pr.yml` and fetch the issue body by REST into a
   file with `gh api "repos/$GITHUB_REPOSITORY/issues/$n" --jq '.body // ""'`. Do not read the tier from the PR description.
   No issue number means use the classifier's normal default. On an issue lookup failure or an empty comparison,
   run the heavy plan.
2. Export the classifier's `tier` as a `changes` output and print it in the run summary. Treat main and the existing
   full-run fallbacks (manual without a base, non-main base or failed comparison) as heavy. Replace the docs-only
   routing with the tier routing below. Retain `select_checks.js` for normal.

   | Tier | Standing checks | Godot checks |
   | --- | --- | --- |
   | light | Keep the merge, fleet-page and changed-text format checks. Skip Python setup and the standing suite. | Set `godot=false`, `rules=false`. For a changed path under `godot/`, run the existing setup and headless import actions once in a separate `light-import` job. Skip all five game shards, the A16 fixture and both rules jobs. |
   | normal | Use the existing `select_checks.js` skip rows. | Set `godot=true` and use its `rules` result. Keep the current normal jobs until issue 2756 changes the shard selection. |
   | heavy | Set `skip_rows=` so all standing checks run. | Set `godot=true`, `rules=true` so all five shards, the fixture and both rules jobs run. |

3. Export `import=true` only for the light plan with a changed Godot path and `import=false` everywhere else. Pin
   `light-import` to the same merged tree as the standing job and add it to `All checks` needs. Validate the tier
   and its matching Godot, rules and import outputs. Require import success when planned and allow only the skips
   named by that plan. Keep the exact-head and pinned-main checks. Run `tier_floor.js --self-test` in `changes`
   and update the workflow trust fixtures to cover all three tiers, including a failed issue lookup and an
   import failure.

| Lane | Tools folder | Board folder | Git mirror | Work |
|---|---|---|---|---|
| A | `build_b` | `board` | `repo-mirror.git` | Main, including GPU |
| B | `build_c` | `board_b` | `repo-mirror.git` | Godot UI and light GPU captures |
| C | `build_d` | `board_c` | `repo-mirror.git` | Code only |
| D | `build_e` | `board_d` | `repo-mirror.git` | Code only |
| E | `build_f` | `board_e` | `repo-mirror-e.git` | Code only |
| F | `build_g` | `board_f` | `repo-mirror-f.git` | Code only |
| G | `build_h` | `board_g` | `repo-mirror-g.git` | Code only |
| H | `build_i` | `board_h` | `repo-mirror-h.git` | Code only |
| I | `build_j` | `board_i` | `repo-mirror-i.git` | Code only |
| J | `build_k` | `board_j` | `repo-mirror-j.git` | Code only |
| K | `build_l` | `board_k` | `repo-mirror-k.git` | Code only |
| L | `build_m` | `board_l` | `repo-mirror-l.git` | Code only |

After issue 2389 merges, double-click `tools\pc\lane_setup_g_to_j.bat` from the updated checkout.
It needs at least 150 GB free on C:, reports free RAM, and seeds the new
mirrors and sparse checkouts from the local `repo-mirror.git`. It keeps
existing lane folders, mirrors and checkouts in place. Refresh `tools_live`
from main with `lane_tools_refresh.ps1 -Build tools_live -NoRotate` before
dispatching G to J so the canonical watchdog refuses GPU work there too.
Before dispatching K or L, refresh `tools_live` for the same reason. If the
Board publishes `board/live_lanes.txt`, list `board_k` and `board_l` before
using those lanes so the janitor treats them as live.

Every Codex lane waits before claiming an issue if free RAM is under 8 GB (Ryan, Dec 2 2026 23:23 UTC, R539).
G to L also wait while a solo GPU claim is active or pending. A lane that
waits logs once and checks again every 60 seconds.

Refresh each Codex lane's tools before the next job. The launcher refuses to
claim an issue if the lane's `runner_hashes.txt` is missing, incomplete or no
longer matches. Lane refresh writes the manifest. The separate tools_live
watchdog check still applies. A refresh that holds the lane lock clears a stale running status as soon as process
inventory confirms nothing names that job. It keeps the GitHub claim receipt for the next runner to reconcile.

After a failure the runner saves changed work under `issue-<n>\failed-run-<run-id>`. It includes
`failed_run.patch` against the recorded base, a separate staged patch and a bundle when there are local commits.
The runner verifies that the binary patch reproduces the saved worktree before cleaning it. Ignored files are left
alone. The dispatcher can recover a crashed wrapper using the same checkout and issue locks and the run's checkout
receipt. A delivery commit that already passed the normal commit guard can be retried on its Codex branch as a rescue.
This is a non-force push and does not report the job as passed or release a chain. If the backup cannot be verified,
the checkout is kept and the queue says why. Checkpoints for interrupted agents still use the existing `-partial` branch.

A rerun starts from the earlier delivery tip. It checks for a conflict with main without changing that tip.
A clean merge with main is left to hosted checks. Only a conflict starts a main merge for the worker to resolve.
A separate non-main Base still follows the usual dependency merge rules.

Low space triggers `--low-space` from the runner, and enabled job tails trigger `--after-job`. They share one run per hour.
The main watcher checks once a minute even with an empty queue and starts the installed janitor in the background once C: falls below `disk.watchCleanGb` (250 GB in `tools/pc/facts.json`, overridable via `janitor_watch_gb` in `work217/runner_settings.txt`), so cleanup starts early instead of waiting until C: drains to the watcher's default 42 GiB threshold (30 GiB floor plus the 12 GiB warm-slot budget). Above the 42 GiB gate the watcher probe uses a 60-minute cooldown; below it, it retries every 10 minutes. After a full sweep that frees under 100 MB the janitor writes `janitor_backoff.txt` and hourly sweeps rest for six hours. `watcher.bat` (`Invoke-WatcherDiskJanitor` in `tools/pc/runner_common.ps1`) reads that file itself and does not start `janitor.ps1 --low-space` during the rest. The rest ends at once when C: falls below the 42 GiB gate, or when it has lost more than 20 GB since that sweep; the watcher also ignores a rest set by a sweep without the deep scan, and a record it cannot read (issue 4359). The runner still checks for cleanup below 400 GB at job start. Actual GPU admission uses the calculation under "GPU queue" (issue 3395).
Helper jobs enable their after-job trigger with Ryan's approval via `OPUS_JOB_JANITOR=1`. GPU claims never defer a
janitor run or pass (issue 3192). While a solo claim is live the janitor logs `GPU solo claim active`, drops to idle CPU
priority and defers only the nightly repack/GC, the manifest drift check and the relay mirror trim to the next night.

**Abandoned ship jobs and lane backups (issue 3773).** The automatic janitor, including `--low-space`, checks both.
Use `--dry-run` to preview decisions. Read the before and after free bytes on C: in the report. Shared Git objects
can make the listed folder sizes much larger than the space recovered.
Both scans run after the existing cleanup steps and use the time left in the run. The lane backup scan finishes
the backup in progress, then logs the first backup it could not start. A live run saves that name in
`janitor_resume.txt` so the next run starts there and wraps around after the other lanes.

Both scans report candidate counts even when they remove nothing. The ship scan counts jobs with a marker
but no repo separately and gives a reason for each checkout it keeps. Only backups older than the newest
three in each lane are candidates. If the count is zero, check `lane_tools_refresh.txt` for earlier rotations.
The report gives the count seen when a pause, free-space target, time cap or busy refresh lock stops a scan.
It also says when the janitor skipped the run before scanning.

For TEMP folders that another account owns or the janitor cannot read, the report lists the five owners with
the most blocked folders and the ten largest folders by readable bytes. It gives the account name or ID when
available and flags incomplete sizes. This read-only walk skips links, leaves permissions alone and adds
nothing to the space freed.

- After the core scans, `%TEMP%\claude` cleanup defaults to preview. Only a plain `voidsworn_test\claude_scratch_cleanup_on.txt` enables removal of idle folders over 24 hours old that map to a retired T3 worktree and contain only `<session-uuid>\tasks\` files ending in `.output`, `.meta`, `.exit` or `.log`. The new T3 inventory only reports size, branch or HEAD and activity for worktrees over 24 hours old. Separate Neon cleanup is unchanged (issue 3964).
- A job with `ship_job_running.bat` and an `out\result.txt` ship receipt can lose only its plain `repo` clone on branch
  `shipjob`. The receipt must have a final PASS or FAIL and be untouched for more than 72 hours. Running processes,
  pending or running queue scripts, live waiters, locks, pause, links and the Board keep list protect the job.
  HEAD, local branches and reflogs must be advertised on GitHub or reachable from an advertised tip. Stashes,
  linked worktrees, hidden edits and unverified history keep the clone.
- The janitor saves HEAD, status and binary patches for working and staged `manifest.json` and `*.import` changes
  under `board\saved_YYYYMMDD\<job>\`. It moves untracked `godot\.stage7-replaced-*` folders intact into
  `stage7_replaced\` there. Other edits and untracked files, including ignored files outside known Godot import
  caches, keep the checkout. The job root, `out\`, `out_before_*\`, receipts and stills stay in place.
- In `runner_backups\`, the newest three `<build>_YYYYMMDD_HHMMSS` folders per lane always stay. The janitor and
  rotating refresh share the refresh lock and the same checks. Standard file proofs are identical bytes in live tools,
  a retained newer backup or a saved main snapshot, or a verified restore from `repo-mirror.git`. Files outside
  `tools/` need a retained copy. One unproved file keeps the entire backup. The log counts unmatched files.
  `-NoRotate` installs leave all backups alone.
- The Codex `tools_version.json` stamp at the root of a backup's `tools/` folder proves its own bytes when it has
  a tools_live version and runner hashes and lists exactly the other files with matching SHA-256 hashes.
  An invalid stamp or a missing, unexpected or changed tools file keeps the backup and the log gives the reason.
  Every other file still needs its own proof.
- A mirror restore needs that blob at that path in a commit reachable from `refs/heads/main`. Lane `tools/<rel>`
  maps to repo `tools/<rel>`, except for `work217`, which installs `tools/pc/<rel>`. Rotation hashes the candidates
  in a batch and indexes main history once per run outside the mirror lock. Main only advances (R75).
  The lock covers just the batched restore check for one backup. It is free again before the second hash,
  receipt and removal. Only `.bat` and `.cmd` with no lone CR or LF use LF for lookup and restore
  LF as CRLF. All other bytes stay unchanged. Every restored SHA-256 must match.
- Rotation waits up to 30 seconds for the mirror lock. Git has 600 seconds to read main history and 120 seconds
  per hash or restore batch. A timeout keeps the backup and logs the reason. The Windows watchdog stops the
  whole timed-out Git process tree. The log gives seconds for the history index and each backup's hashing
  and read-back. Live runs also time each removal.
- Before removal, rotation appends and reads back one line in `runner_backups\rotated_backups.jsonl`. A write or
  readback failure keeps the backup. Each line gives the backup name, UTC time and each file's relative path,
  SHA-256 and proof (`copy`, `snapshot`, `mirror` or `lane stamp`). A lane stamp proof also records the version
  and the number of files it lists. Before writing the receipt, rotation saves and verifies the original lane stamp in
  `runner_backups\rotated_stamps`, records its path in the receipt and keeps the saved stamp for recovery.
  For a mirror proof, read the recorded blob with
  `git cat-file blob` in the mirror, preserve binary output, apply the recorded transform (`none` or `lf_to_crlf`)
  and check the hash. The receipt also gives the commit and repo path. Dry runs write no receipt.

**Closed jobs (issue 3854, issue 4085).** After 24 hours idle, the janitor checks GitHub for a closed issue matching `job<N>_*`, `board/issue-<N>` or `opus<N>`. An unknown state skips this pass and leaves existing cleanup rules in force. Open issues, active lanes, WIP and the keep list protect jobs. Clean clones need confirmed GitHub or relay-2 history. Each loose `.blend`, `.blend.gz`, `.glb` or `.exr` needs a SHA-256 match at its path on the live relay-2 or GitHub branch named in `relay_receipt.txt` or `relay_found.txt`. Until an actual rebuild from recoverable inputs is proven, the janitor reports a matching `rebuild_receipt.json` and keeps the file. The janitor saves PNG, JPG, JSON, TXT, MD and LOG evidence lazily (issue 4085): it only copies into `board/kept_saves_YYYYMMDD/<folder>` once at least one file or clone in the closed job is actually proven removable, and skips re-copying whenever an identical SHA-256 verified copy already exists under an earlier `board/kept_saves*` folder (preserving all unique historical `kept_saves_*` archives while preventing daily duplicate re-copies of unproven closed jobs). The log includes each file's size and flags missing proof as `kept: no recovery proof`. Runs and scratch keep their own rules.

**Bounded retention, sparse code worktrees, big-file allowlist and wrapper provenance (issue 4085).** Every low-space/nightly/after-job janitor pass enforces fail-closed bounded caps (with `Step-JanitorGpu` preemption, active locks, keep-list and pause checks):
- `lane_tools_source\`: under `lane_tools_refresh.lock`, keeps `main.git`, the active `tools_live\current.txt` snapshot (failing closed if `current.txt` is locked or malformed), the newest 3 `<tree>-crlf2` snapshots (atomic rename to `export-<guid>` before delete so a locked file never leaves a partial trusted snapshot), the newest 3 `export-*.zip` archives, and staging folders under 24 hours old.
- `build\godot\.stage7-replaced-*`: prunes remnants older than 24 hours only when live `build\godot` manifests parse cleanly, `incoming\`, `failed\` and staged `manifest.json` are absent/empty, every `previous\<CODE>` hull has its non-empty live `.glb` asset(s) under `assets\ships\<CODE>` and entry in `assets\ships\manifest.json` (plus `gen\ships\<CODE>.scn` when `previous\ship.scn` exists), and `.stage7.lock` is acquired briefly around final verification and removal.
- `build\godot\_replaced\`: groups only strict Voidsworn ship/station hull codes (plus manifest/owner keys; arbitrary names like `manual_keep_20260101` stay untouched), reads `*.owner` files fail-closed (a locked or unreadable `.owner` aborts the pass with 0 deletions), always keeps the newest 1 rollback per hull regardless of age plus every `.owner` target, and prunes older duplicate rollbacks over 7 days old under a brief `.stage7.lock`.
- `slots\`: prunes GPU/CPU `leftovers_*` over 48 hours old only when empty/no-work/rebuildable `.godot` scratch or when every file other than the single validated root relay receipt matches the live origin relay tree by path and hash (never touching held or leased slots); prunes orphaned `slots\shared_payloads\*.bin` (`nlink == 1`, >48 hours old); and runs unified `Clear-SharedGodotCache` (`tools/pc/janitor_shared_godot.ps1`) calling `git.exe` directly (`CommandType Application`, avoiding `runner_common.ps1`'s `function Git` shadowing), expiring unpinned and non-current `fleet-*` caches after 24 hours idle while keeping mirror `main`, all `queue` and `queue_b` pins (`running`, `parallel`, `parked`, `dispatch`, `prepare`), active `fleet-*` identity, and active `.slot-lease`/`.slot-reset` locks protected, with atomic `.deleting-<guid>` rename-before-delete.
  - Warm donors (issue 4359): the newest two usable `slots\shared_godot\import-<pin>-<key>` folders of each compatibility key stay at any age. The key covers both engine files, the import settings in `project.godot` and the import flags. A donor that fails its check never takes one of the two places: the check reads its manifest and finds every output, and also hashes the outputs when there are more than two donors, because only then would an older one go. One that cannot be read right now stays for that sweep and takes neither.
  - A removal first renames the folder to `.deleting-<guid>` in one step, then removes its outputs name by name, so a checkout linked to the same files keeps them unchanged. A later sweep finishes an interrupted delete.
  - `tools/ci/run_local_godot_check.ps1` hard-links its imports from a matching donor and copies a warm `.godot` when it cannot (issue 4409). It links only outputs that carry the donor's deny-write rule and holds the pool's read lock only while linking. Stamps and `.import` files are private copies. The few assets no donor holds, such as an SVG that refers to other files, are copied from a warm cache. `-VerifyDonor` also hashes every linked output.
- `queue\logs` and `queue_b\logs`: counts only complete `<job>.bat.log` + `<job>.bat.status.json` pairs with an explicit terminal status (`done`, `failed`, `job_error`, `canceled`, `stopped`, `timeout`, `passed`, `completed`) toward the newest 200 completed pairs (status-only records never displace complete pairs), and prunes older complete pairs over 14 days old only when no active `.bat` exists in root, `running`, `parallel`, `parked`, `dispatch` or `prepare` (deleting `.log` before `.status.json`).
- Reversible sparse code-only worktrees use `tools/pc/sparse_worktree.ps1` (`--no-cone` excluding `docs/shots` and `hulls_hi`, refusing unmigrated bare/`core.worktree` shared repos and dirty excluded paths, `-Disable` to restore). For local developer clones (issue 4092), `tools/pc/sparse_worktree.ps1 -ExcludeBoardRelay` adds the negative fetch refspec `^refs/heads/board/*` so new fetches skip legacy `origin/board/*` screenshot branches while keeping `origin/main` untouched, and `-RestoreFullFetch` restores standard full fetch config cleanly; both switches strictly refuse bare repos, any path or parent ancestry inside `*mirror*.git` / `repo-mirror` / `relay2-mirror` / `main.git` (including child directories and linked worktrees of non-bare mirrors), mirror fetch refspecs (such as `+refs/*:refs/*` from `--mirror=fetch`), mirror remotes, any raw or `insteadOf`/`pushInsteadOf`-resolved relay/mirror fetch or push URL across configured remotes (`git remote get-url --all` and `--push --all`), and (for `-ExcludeBoardRelay`) any checkout or linked worktree whose shared Git common dir carries `board/pc-out-*` relay proof refs or receipt markers. `tools/ci/big_files.js` enforces `tools/ci/big_files_allowlist.json` on all locally materialized files plus all added/modified non-exempt PR blobs against base (fetching only changed non-exempt blobs on sparse CI checkouts, skipping untouched remote baseline blobs under `GIT_NO_LAZY_FETCH=1`, and failing closed if a changed non-exempt blob cannot be verified). `tools/pc/jobs/opus_job_head.bat` validates `PC_PREPARED_TOOLS_VERSION` via `opus_job_head.ps1 checkpin` (no cmd metacharacter expansion) and binds `tools_provenance.json` to verified `tools_live` hashes and 40-hex lowercase `game_sha` checkout role bindings.

Issue 3363 adds an oldest-first pass for four finished outputs. It removes only the named output, not its job folder.

- `job<N>...` and `opus<N>...` scratch (`scratch` or `scratch_old_<time>`) goes only after the job ends and its recorded input pins are confirmed on GitHub. Every scratch file must match the confirmed relay byte for byte unless the job `FAILED` more than 24 hours ago. A `PASS` never ages out on its own because publish or install can still need it. Known bake maps, GLBs, backup blend files, export binaries and import caches can go. Source, unknown files and nested checkouts stay.
  The Board keeps the failed-job exception because picks come from `PASS` relays and a failed attempt can be rerun from its pinned commit (R569 housekeeping, as with the failed `job2924r7` bake maps Ryan named on Dec 8).
- `relay_stage_<job>/.../new` goes when the export ended, the receipt and logs match the current relay, and everything in `new` is a rebuildable export file or matches the relay. A staged copy of the export checkout also needs its checkout pin record on the relay. The surrounding packet stays unless the relay-stage pass proves every file in it on `voidsworn-relay-2`.
- `relay_stage_<job>` folders (issue 3507, RULEBOOK 3.3 standing OK) go in every janitor pass (including `--low-space` and the 250 GB watcher pass) once `ls-remote` on `voidsworn-relay-2` confirms a live `pc-out-*` branch tip whose tree matches every file in the staged packet byte for byte (git blob SHA-1 at the same relative path); missing branches, changed or extra local files, empty folders, links, nested `.git`, ElevenLabs takes, active processes, queue bats, live waiters, pause and `janitor_keep.txt` entries keep the folder. Each decision is logged. When every packet inside `relay_stage_<job>` is proved and removed, the now-empty stage shell goes too.
- Ended jobs' generated `.godot` import caches go without relaying them. The cache must have no tracked or unknown files.
- A released `slots/slot_gpu_N/saved-leftovers/<id>` (or `slot_cpu/saved-leftovers/<id>`) quarantine goes after 24 hours when its checkout commits are confirmed on GitHub, or strictly after 48 hours via the fail-closed closed-issue squash-merge proof path (issue 4092). Under issue 4092:
  - Provably rebuildable `.godot/` import files (`Test-GeneratedImportFile`), git-ignored (`!!`) `.import`/`.uid` sidecars under `godot/` of tracked or proven-rebuildable files (never untracked non-ignored `??` `.import`/`.uid` files), and plain `godot/` files whose SHA-256 matches live `build/godot` (failing closed on locked, unreadable, or linked live `build/godot` files) are excluded from counting toward the 200 MiB salvage cap. Every genuine non-rebuildable file (source, art, logs, patches, `.blend`, non-ignored `??` `.import`/`.uid` files, top-level quarantine-root evidence/log files, or any ship/gen file differing from live `build/godot`) still counts toward the same 200 MiB cap (combined across top-level evidence, tracked `index.patch`/`changes.patch`, untracked files, and any unconfirmed commit bundle, checked in both dry and live runs) and is saved and verified under `board/saved_slot_leftovers/` before removal.
  - Ordinary active checkouts keep strict `Test-CleanupPublishedCommit` checks. Whenever a quarantine carries any job metadata (`sha256.json`, `owner.txt`, `last_use.txt`, `write_ledger.json`, `hold.txt`, `hold.txt.*.clearing`, or a `last use:` line in `released_hold.txt`), `opus_job_head.ps1 slotquarantinetrim` requires `sha256.json` to exist and verify strictly (rejecting missing/empty objects, null/non-64-hex digests, or missing metadata entries), extracts the owning issue strictly from leftovers metadata (`last_use.txt`, `released_hold.txt` `last use:` line, or `write_ledger.json` `publication.ref`, never `owner.txt`, failing closed on unparseable/conflicting sources or missing leftovers attribution), and confirms via GitHub REST (`issues/<N>`) that the issue is `closed` (never `open` or `running`) on both the published-commit and squash-merge paths. For a quarantined slot archive strictly older than 48 hours with unconfirmed commits and no local stash, it additionally confirms a merged PR referencing that issue on `rcbailey12/voidsworn` (`issues/<N>/timeline` or `pulls`), saves and verifies a self-contained `quarantine/unconfirmed_commits.bundle` containing every unconfirmed commit (excluding only GitHub-confirmed `main` and tags, never ephemeral non-main branches; verified via `git bundle verify`, `list-heads`, bare unbundle against mirror alternates + `fsck`, counted toward the 200 MiB cap) alongside `quarantine/squash_merge_proof.json`, runs the final GitHub issue check before the final local work/ref/evidence/save re-verification, writes `quarantine/delete_receipt.json`, and removes the quarantine atomically via sibling `.deleting-<guid>` rename-before-delete. `slotleftovertrim` enforces its four-lock fresh-readback discipline on `overflow-*` archives and acquires the two slot locks (`.slot-lease`, `.slot-reset`) before sweeping an interrupted `.deleting-<guid>` only when its matching `delete_receipt.json` and verified salvage/bundle outside `.deleting-*` exist intact; both slot cleanup passes run with `Step-JanitorGpu` preemption.

Every janitor pass (`--low-space`, `--nightly`, `--after-job` and `--live`) runs the finished-output pass, the closed-job pass, and the `_ephemeral\` pass whenever C: is below target (issues 3380, 3395 and 3399). In `board/issue-<N>/` relay clones, untracked outputs rebuilt by the clone's tracked `JOIN*.bat` count as clean only when every untracked file is named in the clone's tracked whole-file sha256 list, its tracked split parts are present and unchanged, and both the joined file and its concatenated parts match that sha256; any other untracked file, sha mismatch, missing list or modified tracked file keeps the clone (issue 3403). Export cleanup only reports `build\export-<issue>-<hex>` test exports (older than 3 hours, a receipt or log naming a GitHub-confirmed commit); it deletes none of them until an exact folder plus a successful EXE/PCK receipt proves a spare copy (issue 3395, Artoo on PR 3402).

**Disposable `_ephemeral\` zone (issue 3399).** New job scripts create per-run scratch with `tools/pc/ephemeral.ps1` (`New-EphemeralDir`, dot-sourced in PowerShell or called via `-File tools\pc\ephemeral.ps1 new ...` from `.bat`), which creates `voidsworn_test\_ephemeral\<kind>\<run-id>\` (or `facts.json` `disk.ephemeralRoot` for a future second SSD) and writes `.ephemeral.json`. Pass the job's own `-CeilingSeconds` (never a flat 4-hour expiry); the margin defaults to `ephemeral.expiryMarginMinutes` in `facts.json` (60 minutes). `-Rebuildable` defaults to `false` and is accepted only for named `Test-RebuildableOutputFile` kinds (`job_import_cache`, `export_staging`, `job_scratch`). When a job ends, `Complete-EphemeralDir -Path <dir> -ExitCode <code>` records pass or failure (a non-zero exit writes `.voidsworn-run-failed` and triggers the 24-hour failed-run hold). `tools/pc/janitor_ephemeral.ps1` checks live queue entries and the full job process tree (never only a short-lived PowerShell launcher that exits while a `.bat` runs), respects the ceiling plus margin and failed-run hold, verifies rebuildable files with `Test-RebuildableOutputFile`, keeps unique outputs until confirmed byte-for-byte on an origin relay branch, uses ONE inventory for proof, final validation and removal (any unlisted or modified file keeps the whole folder), holds the writer-shared claim (`<run-id>.ephemeral-lock`, shared with `Open-EphemeralLock` / `New-EphemeralDir` / `Complete-EphemeralDir`) through detaching to a sibling quarantine name and deleting only the inventoried paths, never touches links, nested `.git`, `janitor_keep.txt` entries or ElevenLabs takes (`receipts.jsonl` plus `manifest.jsonl`), reports every ephemeral folder on `--dry-run`, and stays report-only on live runs until the Board writes `voidsworn_test\ephemeral_cleanup_on.txt`. `contrib/opus/tools/pc_ephemeral_lint.js` runs as a warning-only check in `run_all_checks.js` to flag new or changed job scripts that create literal `%VT%`/`voidsworn_test` top-level paths or `Join-Path` top-level folders outside `_ephemeral\`.

Live processes, pending or running queue bats, locks, the pause and the Board keep list win. Unproven outputs stay with a reason in the log. The before and after readings show progress towards 400 GB. Removal totals count only the last link to a hardlinked file.
A waiter holds cleanup only while a running command line names its script, and the log gives its file and PID. If the process list cannot be read, cleanup holds. The check never moves or deletes waiter scripts.
For a target inside an attempt folder (`<job>\out_<stamp>\...`), a queue bat or live waiter naming only the job folder keeps only unended or in-use attempts; ended attempts (`PASS`, `FAILED`, `REQUEUED` / `done: requeued`) follow the normal ended-job and failed-run rules unless a bat, waiter or process names the attempt folder itself or a path inside it (issue 3431).
Runners and `helper_clone.ps1` working inside `<job>\out_<stamp>\` also hold `<job>\out_<stamp>\.voidsworn-attempt-active` (sharing None, up to 48 h) alongside `<job>\.voidsworn-run-active` through `opus_job_head.bat`'s post-`end` tail, so the janitor locks that existing attempt lease on ended attempts, falls back to the parent job gate when an older attempt has no attempt lease file, keeps non-attempt targets on the job lease, and keeps the newest ended attempt with a finished `.godot` import while a sibling runs (issues 3431, 3394).

**Relay mirror trim (issues 3192 and 3397).** `voidsworn_test\relay-mirror.git` (old `voidsworn-relay`) and
`voidsworn_test\relay2-mirror.git` (`voidsworn-relay-2`) are the PC's local relay mirrors. Relays and relay proofs fetch
only their own branch, and the janitor's trim step (nightly, `--live`, and as a preview on `--dry-run`) drops local
`refs/heads/pc-out-*` branches the relay tools no longer need and compacts each mirror under its writers' lock. A branch
goes only when GitHub's matching relay repo shows it at the same commit, its newest commit is 14 days old or more, and
nothing on the PC names it (rules in the header of `tools/pc/janitor_relay_trim.ps1`; `voidsworn_test\relay_mirror_keep.txt`
keeps any branch on either mirror, `voidsworn_test\relay2_keep.txt` also keeps branches on `relay2-mirror.git`, and both
`relay/` and `relay2/` job receipts keep their branch). The trim never touches `refs/relay2-deleted/*` (both `refs/relay2-deleted/<name>` and `refs/relay2-deleted/<name>@<short sha>` recovery refs stay anchored through compaction). It checks the solo claim, the pause and free space (floor plus every kept object) before any
branch changes, anchors older objects no branch reaches under `refs/relay-recovery/` and never expires reflogs, so the
immediate prune removes only what the dropped branches alone reached; `voidsworn_test\relay_mirror_trim_pending.txt` and
`voidsworn_test\relay2_mirror_trim_pending.txt` make a stopped compaction run again next time (Artoo on PR 3193). It
changes nothing on GitHub. Each mirror has its own switch, both off by default until the Board writes them after Ryan's
yes: `voidsworn_test\relay_mirror_trim_on.txt` governs `relay-mirror.git` only, and `voidsworn_test\relay2_mirror_trim_on.txt`
governs `relay2-mirror.git` only. Every run logs `relay mirror trim <mode>: ...` and `relay2 mirror trim <mode>: ...`.

**Relay-2 size and retention (Dec 7 2026, RULEBOOK 3.3a, issue 3397).** Every janitor run logs `relay repo size:
voidsworn-relay-2 is N GB on GitHub` (through `gh api`), with `WARNING:` from 40 GB and `URGENT WARNING:` from 80 GB (the
old relay stopped at about 117 GB). Right after the trims, nightly, `--live` and `--dry-run` runs plan the retention prune
from GitHub (`Read-OriginRelayRefs -Second`) plus a blobless `voidsworn_test\relay2-proof.git` tip cache (dry runs never
write to it) so branches older than 14 days are still found after a local `relay2-mirror.git` trim, logging `relay
retention <mode>: N pc-out branches on voidsworn-relay-2, M would go, kept: ...` plus one `would delete` line per branch
(rules in the header of `tools/pc/janitor_relay2_retention.ps1`). To keep a branch Ryan still has to see, add it to
`voidsworn_test\relay2_keep.txt`. It only previews until the Board writes `voidsworn_test\relay2_prune_on.txt` after
Ryan's own yes; then each delete is a push with a lease on the planned commit, and the keep file, queues, issue state and
open pull requests are read again just before it (Artoo on PR 3196). Before each GitHub delete, the PC saves a named
recovery copy at `refs/relay2-deleted/<name>` in `relay2-mirror.git` (fetching the full commit back from GitHub first if a
local trim already dropped it). An existing recovery ref is never moved to
another sha: if `refs/relay2-deleted/<name>` already points to a different sha, it stays untouched and the new copy is
saved under `refs/relay2-deleted/<name>@<short sha>` (if the new
copy cannot be written, the collision is logged and the GitHub branch is not deleted). Before the GitHub delete push, if
`relay2-mirror.git\relay2_deleted_times.tsv` already holds a receipt line for that exact recovery ref (reused at the same
sha or stale), the janitor removes it under the mirror writer lock and reads the file back to verify it is gone; if removal
or verification fails, it skips the GitHub delete and keeps the ref out of same-run expiry. Only a confirmed successful
GitHub delete (push exit 0) records the new deletion UTC ISO time and sha atomically in `relay2_deleted_times.tsv`
(starting the 30-day clock). If the GitHub delete push exits
nonzero, the janitor checks GitHub with `ls-remote` for `refs/heads/<name>` and rolls back a newly created recovery
ref only when GitHub confirms the branch still exists at that exact sha; otherwise the recovery ref (whether created
this run or reused at the same sha) stays pinned with no expiry receipt and in the per-run protected set as a second
guard, and is logged as `unconfirmed`. Restore either form with
`git --git-dir relay2-mirror.git push origin refs/relay2-deleted/<name>:refs/heads/<name>` or
`git --git-dir relay2-mirror.git push origin refs/relay2-deleted/<name>@<short sha>:refs/heads/<name>`. Recovery refs under
`refs/relay2-deleted/*` (both forms) expire independently 30 days after their own recorded deletion time (never on commit
date or file time), only when `relay2_prune_on.txt` is on, and the log names every dropped ref. A recovery
ref with a missing, unparseable or sha-mismatched deletion time is never expired and is reported as `no deletion time, kept`.
A PC result folder whose relay branch was deleted stays on the PC (its relay proof then fails).

**Relay-2 incremental repack (issue 3515).** `tools/pc/repack_relay_mirror.ps1` keeps `voidsworn_test\relay2-mirror.git` from building up tens of GB of loose objects (on Dec 9 2026, 74,405 loose objects at 53 GiB took 26 minutes and ~57 GB of temporary scratch on C:). Covered by isolated TEMP fixture tests in `contrib/opus/tools/repack_relay_mirror_tests.js` (`PC_RUNNER_TEST=1`) and supports `-DryRun`.
- **Trigger:** Reads `git count-objects -v` and triggers an incremental repack (`git repack` without `-d`, single pack thread, `pack.window=0`, low-RAM limits) when loose `size` reaches `-ThresholdMb` (default `5120` MiB = 5 GiB) or loose `count` reaches `-ThresholdCount` (default `5000`), keeping scratch near loose size (~6 GB) and finishing in minutes. If loose objects remain above trigger after repack (for example unreachable loose blobs), it logs `WARN` and records the post-repack baseline in `board\repack_relay_mirror_state.json` so repeat `-Once` runs skip until loose objects grow again.
- **Gates:** Checks admission before locking, then refreshes `git count-objects -v`, free disk, free RAM, pause/solo, `queue\running`, and `gc.pid` under the mirror writers' lock (`relay2-mirror.git.lock`, writing a `processStart` owner record matching `tools/pc/runner_common.ps1`). Stands down on Board pause (`gpu_go.txt` first line `"GPU not cleared: paused by the Board"`, fail closed if unreadable), live `gpu_solo` (same fail-closed rules as `tools/pc/janitor.ps1`), non-empty/missing/unreadable `queue\running`, free RAM below 10 GB (watchdog stops the owned git tree cleanly below 8 GB), or free disk below `max(60 GB, 2 * loose_gb + 42 GB)` (watchdog stops below 40 GB); the watchdog also stops the owned tree cleanly if Board pause or `gpu_solo` trips mid-repack. Removes a stale `gc.pid` only when verified local and its PID is dead or a confirmed non-git process (fails closed on live git, unverified, malformed, symlink, or foreign-host `gc.pid`).
- **Verify order:** Routine incremental mode packs without `-d`, writes the recovery journal (`board\repack_relay_mirror_state.json`) atomically (sibling temp file, flush, replace) under the mirror writers' lock before starting `git repack` (failing closed before Git starts if the journal cannot be written; all pre-lock below-threshold paths are strictly read-only and never modify or clear the journal), fails closed before repacking or pruning if an existing journal is corrupt/unreadable or if `prune-packable > 0` exists alongside preexisting packs without proven journal coverage, checks every newly written or pending pack with `git verify-pack -v <pack.idx>`, and only after verification exits 0 runs `git prune-packed` and `git fsck --connectivity-only`. On `verify-pack` failure, repack failure, or watchdog/stand-down stop, it cleans only this attempt's temporary packs (matching `tools/pc/runner_common.ps1` strict temp-pack patterns) and removes newly written unverified `pack-<sha>.*` files under the writer lock while leaving all loose copies untouched.
- **`-FullRepack`:** Manual, Board-approved step only, never scheduled. Runs `git repack -A -d`, which deletes old packs and redundant loose copies inside that command before post-repack `verify-pack` runs (preserving unreachable objects from existing packs as loose objects via `-A`), and scales the disk gate to `max(60 GB, 2 * (loose_gb + pack_gb) + 42 GB)`.
- **Coexistence:** `tools/pc/repack_relay_mirror.ps1`, the janitor's nightly 6 GB mirror repack (`tools/pc/janitor.ps1`), and relay trim (`tools/pc/janitor_relay_trim.ps1`, `git gc --prune=now`) all serialize on `relay2-mirror.git.lock`. This script is the frequent gap guard that keeps loose objects under ~5 GiB between nightly runs; the janitor handles nightly pack consolidation and relay trim prunes expired branches.
- **Scheduled `-Once` command:** Scheduled runs must always pass `-Once` (without `-Once`, the admission loop polls indefinitely until a gap opens): `powershell.exe -NoProfile -ExecutionPolicy Bypass -File tools\pc\repack_relay_mirror.ps1 -Once`.
- **Rollout:** Switch the PC to `tools/pc/repack_relay_mirror.ps1` only when the GPU queue is empty and Ryan gives an explicit go, and keep `board\repack_relay2_gap_1209.ps1` in place as fallback until the new script has run cleanly for a few hours.

Each janitor run has a 45 minute budget checked between items, not a hard timeout: the board lanes and the Workhorse runs (one lane at a time) until a quarter of it, the TEMP folders until half, the job folders until the end. A lane or folder already started runs to its end. Past a stop point the run starts no new item of that kind, says where it stopped, and a live run writes that name to `janitor_resume.txt` (replaced whole, never through a link), so the next run starts there and wraps around; it never removes more for stopping early. Folders that take 10 s or more get a `folder time` line (issue 1396: the first full dry run ran 1 h 47 min unfinished).
Janitor sizes say what removal would really free (issue 1739: the Nov 23 dry run said 49.9 GB, about 4.6 GB came back). A file counts once, and only when every hard link to it is inside the folder, so a checkout's links shared with the mirror count nothing. A folder another account owns (the Codex sandbox scratch) is logged as `cannot remove` and never counted. Each row reads `<N> bytes would be freed, <M> listed, ...`, and the run closes with `space would be freed: <total>`, the sum of its would-remove rows (`tools/pc/disk_space.ps1`).
Dry runs also print `legacy job repo (inventory only)` for the older `<job>\repo` and `<job>\out\run_*\repo` layouts in helper and playtest jobs. Any new removal for these layouts needs Ryan's yes (RULEBOOK 3.3).
Nothing else is deleted (RULEBOOK 3.3, R326).

### Colab review bench (issue 3797)

After green checks, run `colab_review_bench.bat "<extracted run folder>" deathless` in a GPU capture lane.
Use a faction ID for that batch's targets or a comma-separated list of recipe IDs. The verifier checks every
saved export and the job prints which selected ships are missing. It rebuilds the selected exports in a private
copy of the installed fleet, then takes one true-pixel crop per hull at cameras 26 and 170. Each faction's
labelled crops and contact sheet go to relay-2 on `pc-out-r547-<faction>-<MMDD>`, with both shared build manifest
hashes from before and after the run. Dated `fleet_review_MMDD` downloads keep their date on retries.
Each attempt keeps its own `<faction>-<first 12 hex of bench ID>` folder. Each verified upload prints `R547 RELAY <faction> <40-hex commit> <folder>` and saves the same line in the output's `relays.txt`.
If upload fails, run `colab_review_bench.bat --resume "<failed bench home>"` within 24 hours to retry from the saved pictures without rendering again.
For a green branch before merge, set `LB_TOOL_REF` to its checked head so
the bench loads the version that supports Colab review exports.

After Ryan's faction OK is recorded in #3245, the Board clears overlapping build copies and queues
`publish_ship.bat "FULL_RUN_PATH" "SELECTION" COMMIT --colab-run` with the full bake SHA on main.
Use a faction ID or a comma list of recipe IDs quoted in `cmd.exe`. Every selected ship must verify, even in a stopped run.
The job backs up each hull, checks the install and refreshes the selected ships together. A failed import,
an incomplete cache or a failed readback rolls back the whole selection before any ship is sealed.
Find each undo in `build\godot\_replaced\CODE_<stamp>\UNDO_CODE.bat`. Station and Outpost need their separate production install.

### Tracked waiter daemon (issue 3517)

`tools/pc/waiter_loop.ps1` replaces separate per-job PowerShell waiter scripts with one tracked Windows PowerShell 5.1 daemon reading `board\waiters.json` under `Downloads\voidsworn_test`. Each registered waiter follows one state machine inside the shared process:

- `waiting_checks`: polls GitHub REST `check-runs` for a green `All checks` on the pinned 40-hex commit (`pin`) while confirming the target PR is open and the remote branch tip has not moved (fails closed and holds pending whenever a PR or tip check cannot reach GitHub).
- `waiting_deps`: waits on optional `queue\done` bat prerequisites, `board_events_1203.txt` regex prerequisites, free disk space on the `PcRoot` drive (`min_free_gb`, default 42 GB), and optional `Godot --import` overlap holds.
- `queued`: normalizes the job bat to CRLF into an immutable per-waiter launcher (`<stem>_<waiterId>_<pin8>.bat` by default, refusing to overwrite a different-content existing file), checks for parentheses in `JW_STEP`, exports `PC_WAITER_ID`, `PC_WAITER_ATTEMPT_RECEIPT`, `PC_WAITER_HEAD_RECEIPT`, (on paired runs) `PC_WAITER_CONTROL_RECEIPT`, and (strictly only when `relay.enabled` is true; specs setting `queue.defer_tail_relay=true` with `relay.enabled=false` are rejected fail-closed) `OJ_DEFER_RELAY=1` for `tools/pc/jobs/opus_job_head.bat` so the job tail skips pushing raw `results` to `relay_push.ps1` (while still running `job_wrap end`, `slotrelease`, attempt lease release, and writing a `relay deferred: waiter owns publishing` log line; non-waiter jobs keep existing tail relay behavior unchanged), rechecks live cancellation under `waiters.json.lock` immediately before writing the launcher, atomically persists durable dispatch intent (`queue.dispatch_intended`, `queue.dispatch_bat`, `queue.dispatch_intended_utc`) into `board\waiters.json` before `Move-Item` exposes the queue `.bat` (so a restart after a mid-dispatch crash recovers the exposed bat or finished receipt before stale auto-retire can run), and checks `queue\done\<bat>` or `queue\failed\<bat>` first on every tick before applying stale-PR or TTL handling. It never pulls, deletes, or overwrites an already-queued or running `.bat` in `queue\` or `queue_b\` (adopting an existing bat on queue and leaving it untouched on cancel, PR merge/close, or TTL expiry).
- `collecting`: once a bat has been dispatched into `queue\` or claimed into `queue\running\`, a mid-run PR merge/close, TTL expiry, or operator `-Cancel` on a deferred-relay job never drops the waiter early (since `OJ_DEFER_RELAY=1` makes the waiter the sole publisher). Instead, the waiter records `stale_reason` (`pr_merged`, `pr_closed`, `ttl_expired`, or `cancelled`), sets `result_collect_only=true` and `skip_look=true`, stays in `collecting` (or `relaying` if already relaying) until `queue\done\<bat>` or `queue\failed\<bat>` appears (only expiring a truly vanished bat absent from `queue\`, `queue\running\`, `queue\done\`, and `queue\failed\` after a bounded missing-bat grace window, default 15 minutes), still validates and relays the exact-pin results and receipts when the job finishes, and skips any optional follow-up look. Pre-dispatch `-Cancel` (with no exposed bat on disk) and already-dispatched non-deferred (`relay.enabled=false`) `-Cancel` still transition straight to terminal `cancelled`.
- `relaying`: whenever a queue bat is configured, re-verifies on disk that the actual finished queue receipt (`queue\done\<bat>` or `queue\failed\<bat>`) exists and derives `queue_failed` directly from it (returning to `queued`/`collecting` without publishing if the bat is still pending or running, and failing closed if missing). Revalidates the bound attempt folder (containment inside `PcRoot` and strict per-waiter ownership via `PC_WAITER_ATTEMPT_RECEIPT` or waiter marker, never falling back to pin-only matching across same-pin runs), positive candidate commit proof from the same bound attempt (strictly line-start anchored `status.txt` success lines `(?:slot )?checkout <name> <40-hex>` rejecting `FAILED:` prefixes and 41+ hex tokens, or `PC_WAITER_HEAD_RECEIPT` carrying both SHA and matching bound attempt path; SHA-only receipts are rejected), matching bound `PC_WAITER_CONTROL_RECEIPT` on paired runs, and fresh `done.txt` / `gate_over.txt` on every entry into `relaying` (including specs resuming or starting directly in `relaying`, failing closed without relaying if any check fails). Verifies all required `need_files` directly in the current bound attempt folder, enforces that any configured `relay.stage_dir` resolves inside `PcRoot` and strictly outside the attempt directory (failing closed before phase claim or folder creation if nested inside or containing the attempt folder), excludes any legacy nested stage folder (`relay_stage*`, `stage*`, or stage basename prefix) during staging copy into a fresh attempt-specific sibling (leaving any prior stage folder untouched), atomically claims `phase_claimed='relaying'` under `waiters.json.lock` before staging or relaying, runs `tools/pc/relay_push.ps1` (with `tools/pc/relay2_push_1207.ps1` fallback), and requires a 40-hex commit SHA verified via `git ls-remote` against `rcbailey12/voidsworn-relay-2` (never trusting an empty or mismatched SHA). Even if the PR merges/closes, TTL expires, or `-Cancel` arrives before or during `relaying`, the exact-pin relay still completes and preserves `relay_sha` while skipping any optional follow-up look (`result.look_skipped=true`); if a transient GitHub PR check error leaves PR state unknown or a transient `git ls-remote` error leaves an already-verified `relay_sha` status unknown, the waiter preserves `relay_sha` and holds in `relaying` without re-pushing until reachability recovers.
- `looking` (optional): rechecks live cancellation under lock before launching one Neon look thread via `t3` inside `t3_neon` (guarded by `Push-Location -ErrorAction Stop` and a bounded deadline covering both stdin delivery and process exit) and records its completion and branch SHA without spawning a separate waiter process; skipped whenever `skip_look=true` (stale PR merge/close or TTL expiry).
- Terminal states (`done`, `expired`, `failed`, `cancelled`, `escalate_max_rounds`): writes one ISO UTC event line (`YYYY-MM-DDTHH:MM:SSZ ...`) to `board\board_events_1203.txt`, persists `board\waiters.json` atomically (write temp sibling, parse-verify, then `Move-Item -Force -ErrorAction Stop` under a short exclusive lock released before slow external commands; live `-Once` and the daemon loop share `board\waiter_loop.daemon.lock`; every external command runs with a bounded timeout and process-tree kill; corrupt JSON fails closed), and retires with no lingering process. Pre-dispatch waiters expire at their TTL (default 24 hours), when a tracked PR merges or closes, or by default when the branch moves.

Before dispatch (issue 3991), watch for these events.

- With `enforce_max_rounds` and `pr_number`, distinct full 40-hex `FIX FIRST` heads above `review.maxRounds` in `tools/pc/facts.json` trigger `escalate_max_rounds` for the Board. Short pins only warn.
- `escalate_red_stale` warns once when the same `All checks` run stays red for 15 minutes by default (`red_escalate_minutes`). The waiter keeps waiting.
- `repin_fast_forward` (default off) requires GitHub to prove strict ancestry (`ahead`, `behind_by=0`), then waits for green checks on the new head. The waiter adopts a live wrapper only if its executable `call` matches the expected launcher and arguments with the full new pin. A pin only in a comment or waiter ID leaves the wrapper untouched.

CLI modes: `-Add` (with `-SpecFile`, `-SpecJson`, or flat flags; also dot-sourceable with `-Library` to call `Add-Waiter`), `-List` (optional `-Json`), `-Cancel <id>`, `-Once`, and `-DryRun` (GNU-style `--add`, `--list`, `--cancel`, `--once`, `--dry-run` are also accepted). Stop a running daemon cleanly between ticks by creating `board\waiter_loop.stop`, or pass `-ExitWhenEmpty` for bounded batch runs. Isolated Windows PS 5.1 fixtures live in `contrib/opus/tools/waiter_loop_tests.js` (run with `PC_RUNNER_TEST=1` and `PC_GPU_MODE=none`).

**Cutover rule:** PC cutover happens last, only after the earlier PC tools have run cleanly, when the GPU queue is empty, and with Ryan's explicit go. Keep existing per-job waiter scripts as fallback until the single daemon has run cleanly for several hours.

### Neon on the PC

The Board starts Neon in the `t3_neon` clone using T3 Code with the Antigravity provider (R428, issue 1847). Live seat
ownership (who the Board Chair is, which models are doing visual and technical reviews, and how many threads each seat
runs) is in [HANDOFF.md](../../HANDOFF.md) section 0 and `docs/RULEBOOK.md` 2.6; this playbook does not duplicate that
live state. R577 and R587 govern the standing cross-family rules.

If a reviewer runs out of quota, the Board or another non-author seat takes the review (R528, R577). Muse stays on
overall deep dives and audits, and may add an optional outside review of big finished work, above all for design,
never on PR reviews (R541).

Post each verdict once, from the PC checkout, using `node tools/pc/review_verdict.js N SHA neon "CODE PASS"
no-ryan-signoff NOTES_FILE` (R537). The Board and Codex use the same command with `board` or `codex` in place of
`neon`. Under the two-model cross-review (RULEBOOK 2.10), the Board verifies for itself that both non-author
`CODE PASS` verdicts (and a visual `PASS` from Neon when visual work is in scope) are in on the current head before
it authorises `MERGE` or `APPROVE`; a review delivered to the Board through T3 or chat counts toward that
prerequisite without needing to be reposted on the PR. Use the full SHA you reviewed and a UTF-8 file in TEMP with
the one-line summary and any findings. The helper adds the verdict line.

Use `hold-for-ryan` for any PR whose pictures or sounds need Ryan's sign-off, or if that is unclear. The helper posts
only a comment for those PRs and for `FIX FIRST`, `PASS` and `CODE PASS`. Only `MERGE` or `APPROVE` posts a real
GitHub approval and requests squash auto-merge at the reviewed SHA (RULEBOOK 2.2). The helper itself enforces Ryan
holds and Board vetoes on the verdict it is given; the two-review prerequisite is the Board's own check before
typing `MERGE` or `APPROVE`. GitHub waits for required checks. The Board can turn off auto-merge or request changes
to hold a PR. Do not rerun the same verdict to re-enable a hold.

The janitor can preview and remove eligible finished Neon worktrees while T3 Code is open once idle 3 hours (live attachment cleanup still requires T3 Code closed).
Managed Neon worktree cleanup matches T3's real folder names under `.t3\worktrees\t3_neon` (truncated stems, renamed branches and 8 to 32 hex suffixes) while refusing any path outside that root or unregistered by `git worktree list`.
HEAD counts as published when it is reachable from any GitHub branch or open/closed PR head of `rcbailey12/voidsworn` (not only an exact live tip), while dirty or untracked non-ignored files, unpushed commits, unpublished merges, live processes holding the folder, or writes in the last 3 hours still keep the worktree.
Rebuildable ignored caches (`*.uid`, PowerShell `ModuleAnalysisCache`, Godot's `.godot` import cache folder, and `__pycache__/*.pyc` whose `.py` source exists in `HEAD`) are allowlisted, while non-`.uid` `godot/assets/ships/` and `godot/gen/` exports and `.import` sidecars stay on remote-main byte proof (deliberately replacing the issue 3435 ship-sidecar keep for `*.uid` only).
A stale `"T3 thread is active"` record with no process naming or holding the folder (CWD check) and no write in 3 hours counts as idle for clean, pushed worktrees.
`janitor.bat` and `janitor.ps1` redirect empty, relative, or checkout-local `LOCALAPPDATA` and `PSModuleAnalysisCachePath` to TEMP so dry runs from a checkout do not write a stray `ModuleAnalysisCache` inside `tools/pc/` (issues 3435, 3475).

Neon look and ear reviews fetch `rcbailey12/voidsworn-relay-2` (or older `voidsworn-relay`) branches, scratch scripts and working crops into a dedicated folder under `%TEMP%` outside the worktree and remove that `%TEMP%` folder when the look finishes, keeping only the review Markdown and committed crops in the worktree (issue 3441, [LOOK_STANDING_BRIEF.md](../../contrib/neon/LOOK_STANDING_BRIEF.md)). Never create `.relay/`, `.relay_pics/` or `.relay_*/` inside new worktrees or add `.relay*` lines to `.git/info/exclude`.
For existing legacy worktrees that already hold ignored `.relay*/` folders at the worktree root, `tools/pc/janitor_neon.ps1` treats them as rebuildable only when they are clean `voidsworn-relay-2` clones (or unborn `voidsworn-relay-2` parent repos whose linked worktrees stay inside the worktree) whose `HEAD`, `HEAD` reflog, local branches, and lightweight tags all exist on `voidsworn-relay-2`, whose annotated tags match `voidsworn-relay-2` by exact tag ref name and unpeeled object ID, and which hold no refs outside `refs/heads/`, `refs/tags/`, `refs/remotes/origin/`, and `refs/stash`; any unproven `.relay*` folder stays kept (issues 3441, 3475).
A legacy relay clone whose `voidsworn-relay-2` branch was later retired by retention cannot be proven again, so the janitor keeps it and logs why on each pass.

### Board event watcher and GitHub-driven Opus review lane (issue 3516)

`tools/pc/board_events.ps1` is the tracked replacement for `board\board_events_1203.ps1`. It stamps full UTC ISO timestamps (`YYYY-MM-DDTHH:MMZ `) on every event line in `board\board_events_1203.txt` so multi-day logs never rely on brittle line-number offsets, while keeping every existing event string (`CODEX END`, `PREFLIGHT DEATH`, `DEEPSEEK`, `NEON`, `GPU END`, `GPU IDLE`, `QUEUE EMPTY`, `LANE IDLE`, `RAM LOW`, `CAP DOWN`, `CAP HELD`, `RAM CRITICAL`, `RAM OK`, `TRELLIS ENDED`, `ORPHAN`, `DISK LOW`, `DISK OK`, `DISK ALERT`), the state file (`board\board_events_1203_state.json`), and REST PR lookups (`gh api`, never GraphQL) intact. Pass `-Once` and path parameters for isolated testing.

`tools/pc/neon_review_lane.ps1` is the tracked replacement for `board\neon_review_lane_1209.ps1`. Instead of scanning `board_events_1203.txt` past a hardcoded line number, it queries open PRs directly through the GitHub REST API (`gh api`, paginated, never GraphQL) and picks any open non-draft same-repo PR whose head branch starts with `neon/` (excluding `*-look*`, `*-clips*` and `*-partial` branches) or whose PR number appears in the optional JSON list `board\review_extra_prs.json` (`[3485, ...]` or `{"prs": [3485, ...]}`). It skips any head already recorded in its fresh seen file `board\neon_review_seen_v2.txt` (leaving legacy `board\neon_review_seen_1209.txt` untouched for rollback so existing authorized GitHub verdicts seed `neon_review_seen_v2.txt` while any legacy seen-only head without a valid GitHub verdict is picked up) or already carrying a first-line `Opus via Antigravity (review): (MERGE|FIX FIRST) at <s8>` comment from an authorized GitHub author (`-AllowedAuthors`, default `rcbailey12`), enforces `(free RAM - 1.5) >= 8 GB` and `(C: - 4) >= 42 GB`, runs one `claude-opus-5-5` via Antigravity thread at a time from the trusted `origin/main` worktree with a brief pinned to the immutable commit SHA (`git fetch origin <sha>`, `git diff origin/main...<sha>`, evidence-only R468 rule), rechecks the PR head SHA before accepting completion (discarding stale results if the PR moved), marks a head seen only after reading back a valid authorized current-head verdict comment (leaving failed starts, timeouts, or missing verdicts unseen with bounded per-head retries and explicit `needs-review` logging), stamps full ISO UTC timestamps on its event lines, and exits with code 9 on quota errors with no Gemini fallback. Pass `-DryRun` or `-Once` with fake `gh` and `t3` shims for isolated testing (`node contrib/opus/tools/board_events_review_tests.js` runs the Windows PowerShell 5.1 TEMP fixture suite under `PC_RUNNER_TEST=1`).

Cutover on the PC happens only when the GPU queue is empty and Ryan gives the go. Keep `board\board_events_1203.ps1` and `board\neon_review_lane_1209.ps1` in place as fallback until the tracked scripts have run cleanly for a few hours.

## What the Board checks

When the GPU queue stops advancing, read the latest `board/ALERT_gpu_slots.jsonl` events before restarting the watcher.
The `hold-saved` event names the verified ZIP to review. A `hold-save-failed` event says why the checkout is still held.

**Single prepare (issue 2805).** Refresh a lane and its watchdog together with `lane_tools_refresh.ps1 -Build <lane> -WithToolsLive`.
The main watcher does the same for `build` and passes the checked watchdog version to the job wrapper. For live proof, use
the refresh log and the lane's `result.txt`. A clean run logs `prepare mirror lock acquired`, `prepare exact-ref fetch 1/3`
and `prepare checkout ready` once each. `prepare.json` names the run, fetched refs, starting commit and watchdog version.
Transport failures can retry. GitHub confirmation still checks the exact published commit and diff.

Only that the bat calls the head (`init`, `checkout`, `ships` when it needs hulls, `tail`) and runs every Godot start
through `"%JW%" run`. The head and `contrib/opus/tools/opus_job_head_tests.js` hold the rest.

Workhorse arms and Codex lanes send empty or checkout-local `LOCALAPPDATA` and `PSModuleAnalysisCachePath` to per-run TEMP before the probe and append `/Microsoft/` once to each clone's `.git/info/exclude` (issue 1945).

Godot tests and jobs use private profiles. Use `tmo.bat` for an ad hoc Godot launch. The Codex sandbox receives the
run's private APPDATA explicitly, the watchdog isolates Godot children, and the shard runner and standalone standing
checks also put the engine log in scratch. The player launch keeps the real profile. A shared log change is a lane
failure only when new Godot command evidence names that checkout or run scratch. Common `res://` paths and unrelated
rotations do not prove ownership. The guard reports unattributed shared changes without blaming a lane or modifying
Ryan's files.

### Runner checks (issue 2731)

Keep one builder responsible through acceptance. Reuse the builder's thread for round 2 when practical.
Before pushing the PR or any fix, the builder runs the affected area's checks or self-test locally so syntax errors surface before CI (RULEBOOK 2.10).

Codex and Workhorse run local smoke after a clean agent exit. The delivery guard checks `Deliver to` (scope warnings
stay warnings). Smoke checks changed text for em dashes and runs Godot's headless load-all check when a script or scene
changes. It runs changed or named Node test files and headless Godot checks with no extra setup or arguments. Name a
check's file on the issue's `Done when` line to include it. Smoke runs rules and campaign parity only when the job changes
`godot/rules/` or a rules table. GPU checks, checks that need hosted setup, and the full standing suite are not part of
smoke. Checks have individual ceilings and share a nine-minute budget. The watchdog's existing pause while the game is
open still applies. See `checks.txt` for timings and `result.txt` for the verdict.

A confirmed real, non-partial push releases the next job even if failed or timed-out smoke marks the push `unverified`.
From a lane checkout, run `tools\pc\codex_issue.bat checks "<existing output folder>"` to run the full local suite and
parity on demand. The Board still reads hosted **All checks** before a merge or GPU run. On branch pushes, hosted
standing checks use the input paths each bookkeeping lint declares. Seat facts reads the shared PC facts and live guides,
including plans. Retired names reads live guides. Memory and doc checks run on every push because their links can name any
tracked file. Main pushes still run every row.

Change PC defaults in `tools/pc/facts.json`, then update the live text that states them. Existing PC disk settings can
still override the defaults. The runner and installed tools use the facts file shipped beside them.

## The Node PC daemon (issue 1662, built; not live until the Board's PC proof)

`tools/pc/mission/pc_daemon.js` runs PC jobs straight from pull requests, one at a time. `PC_DAEMON.bat` (double-click)
is a dry run: it reads GitHub once and prints what it would run. `PC_DAEMON.bat live` runs jobs.

A pull request runs when it is open, from this repo (never a fork), labelled `pc-ready`, its "All checks" run from
`.github/workflows/checks.yml` on GitHub Actions is green at its head commit, and the newest owner comment that starts
"PC go" names that head commit and is well formed (RULEBOOK 3.12). A newer malformed one holds the job; an older good one
never wins. The Board writes that comment after the review, one comment per run:

```
PC go: <40-character head commit>
reviewed: <who passed the diff at that commit>
job: <name: a-z, 0-9, _>
flow: godot | blender
script: res://<path>.gd (godot, optional) | <repo path>.py (blender)
args: <arguments; {out} is the results folder, {repo} the slot checkout>
expect: <paths under the results folder that must exist and not be empty>
```

Optional lines: `slot: gpu|cpu`, `gpu: auto|solo|none` (auto: the watchdog's classifier picks; none is for Blender only),
`ships: yes|no`, `hulls: <codes>`, `headless: yes|no`, `timeout: <seconds, at most 21600>`, `stall: <minutes with no
output, 5 to 360>`. A cpu slot job does no GPU work: a headless Godot, or a Blender that says `gpu: none` itself (no
Blender job defaults to no claim). A push after the go comment refuses the run (the label comes off with a note); a new
go comment and the label start it again. The checks that count are the newest `checks.yml` run at the head commit, its
newest attempt, and that attempt's own "All checks" job; an older green run, or an earlier attempt of a rerun, never
stands in.

Per job: `pc-ready` must come off (else nothing starts), `running` on, a new attempt `voidsworn_test\<job>\out_<stamp>_<n>`
with results in `out_<job>` (the job reads it as `VS_OUT`), the attempt's tools version checked against its own
`hashes.txt` (the head's `bundle` check), refused unless its `run_timeout.ps1` carries the `# pc-step-settings: 1` line
(an older watchdog lacks the settings below), and used for the whole attempt through the first relay, the tool preflight, Ryan's options hashed, a warm
slot reset to the head commit (its receipt must match the head's own lease record, `slot.txt`, `owner.txt` and the slot
kind, and the head's `slotcheck` must prove the lease live: holder process, owner token, lease file locked; the head skips a
slot holding `hold.txt` or `hold.txt.*.clearing`, checks both again once its holder owns the lease, and its reset stops
without touching the slot if either appeared while it waited) and the built ships copied in. Then the daemon reads the pull request, the whole go comment, the
checks, the pause, the holds and the game again; any change, or a GitHub it cannot read, aborts the job (nothing ran, the
run key stays free, the slot is let go). Before the step it makes the slot's `run_scratch` folder, proves the lease live again, then writes the
slot's `hold.txt` as an in-flight marker, so a daemon that stops mid-step leaves the slot set aside instead of free.

The step runs through the installed watchdog `run_timeout.ps1` in step mode (RULEBOOK 3.5: hard ceiling, idle stop, Job
Object kill with proof, GPU admission by its classifier, the game-open wait) with five settings only the daemon sets
(`PC_STEP_*`; unset, the watchdog behaves as before, except that its game wait now also counts compatibility play, below, for
ordinary jobs too): after its game wait and GPU admission it calls the daemon's
`--recheck` once more, bound to the attempt, the pinned tools folder, the slot and the lease token (it refuses the go when
any is missing, or when `pc_daemon_tools.txt` or the slot's `slot.txt` no longer match them), and starts nothing unless that says go (the GitHub reads first, then the pause, an unreadable `gpu_go.txt` counting as
paused, the holds, and the game read as the watchdog reads it: any Voidsworn, or a windowed Godot with no job arguments, a renderer choice such as
`play_godot_safe.bat`'s `--rendering-method gl_compatibility` still counting as play; the slot lease still proven live;
an unreadable process list counts as playing); the step
ends only when its whole Job Object is empty, so a child that outlives the job is still timed and killed; every program,
Blender included, gets a throwaway profile (APPDATA, LOCALAPPDATA and Blender's user folders) inside the slot's
`run_scratch` folder, with the child logs, and the watchdog removes both; and it writes `watchdog_record.json` with the
exit, whether the tree was seen empty, and the profile. The daemon reads the tree state from that record only, never from
the job's output. Then the outputs and options are checked, the in-flight marker cleared (only while `slotcheck` still
proves the lease live and the marker is exactly what the daemon wrote; it is renamed aside to `hold.txt.<token>.clearing`
before the compare, and the head's slot allocator skips a slot with that file as with `hold.txt`; a changed marker is
linked back, never over a newer `hold.txt`), `done.txt`, the slot let go (bound to the lease the attempt was given: the head releases only while `slot.txt` is there and exactly
that lease and `owner.txt` names this attempt and token, and otherwise keeps the slot: a job that ran is then `FAILED: slot release` with its outputs kept and
delivered, never PASS, and a job stopped before launch says the slot was not let go), the relay push, a result comment with the links, `running` off.

The done marker goes on only with the relay links: a failed relay is retried every 30 minutes from the kept attempt,
never a rerun. Its ledger `voidsworn_test\pc_daemon\ran.txt` keeps start, aborted, the result and delivered apart, each
with its attempt; only a result blocks a new go for that commit and job. A start with no end line from an earlier daemon
process means it stopped mid-job: the daemon records it as interrupted and sets `pc_daemon\hold.txt`. Once the Board has checked that attempt's
process tree is gone, `node tools\pc\mission\pc_daemon.js --clear <attempt folder>` records that (only for an interruption a
live daemon recorded), and the Board removes the two hold files (in the slot: `hold.txt`, or `hold.txt.<token>.clearing` if the daemon stopped
while clearing it; `--clear` names the file, and a newer `hold.txt` beside it is checked first; an unreadable `slot.txt` is refused with
nothing recorded, and an attempt with no `slot.txt` took no slot, so only `pc_daemon\hold.txt` goes). A result whose tools failed their check is kept on the
PC and relayed later, only from a verified tools version. One live daemon per PC (an exclusive localhost
bind on port 47662 the system frees when the process ends), only on `%USERPROFILE%\Downloads\voidsworn_test` with no link
anywhere on that path. A step the watchdog record does not prove gone (no record, survivors, or no end within the
ceiling plus the waits) is a quarantine: the slot's in-flight `hold.txt` stays with the reason, the slot is not let go,
the daemon writes `pc_daemon\hold.txt` and starts nothing, even after a restart, until the Board has looked and removed
both. Nothing starts during the Board pause or while Voidsworn runs. The only file the daemon removes on the PC is its
own in-flight marker. Stop it between jobs with `voidsworn_test\pc_daemon\stop.txt`. Run 1 still calls the tools_live
PowerShell for the slot lease, the ships checks, the preflight, the watchdog and the relay; later runs move each one into
Node and retire its wrapper. The selftest's Windows group runs the real watchdog with a Node stand-in.

## PC status for the hourly sweep (issue 3230)

The hourly waiting-work sweep (issue 3222) sees the PC through one file. `tools/pc/pc_status.bat` writes
`voidsworn_test\pc_status.json` (GPU queue and `gpu_go.txt`, CPU queue `queue_b`, Codex lanes with a running
`issue-N\status.json`, rows of `board\queue_1202.txt` not yet started, the newest janitor logs, free RAM and C:, the
tools_live version) and pushes it as one parentless commit to branch `pc-status` on voidsworn-relay-2 through
`relay2-mirror.git`. It reads only and deletes nothing; the relay-2 prune never touches `pc-status`. `pc_status_task.bat`
(once, from tools_live) installs the scheduled task "Voidsworn PC Status", every 10 minutes from the current tools_live.
`contrib/opus/tools/pc_status_check.js` reads the file in `stale_work.yml` with the secret `RELAY2_READ_TOKEN` (read-only
contents on voidsworn-relay-2) and lists: a status file over 30 minutes old, GPU or CPU jobs queued with none running, a
paused GPU queue, a queue job running over 3 hours (its queue log is no progress sign), a quiet Codex lane, Codex rows with no lane running,
the janitor not finishing its last 3 runs (a real skip, a failure or a log with no end; the nightly window, disk at target
and allowance used don't count) or no clean janitor run in 26 hours. A status file over 30 minutes old gives one stale
warning and a last-seen summary, nothing else. The tracking issue is public, so the report shows only job names in the
Board's queue-label shape (q_gpu3212r1_smoke_e627464c_1207.bat, plus the q_gpud2 pilot), Codex rows, counts, ages and fixed reason codes; raw pause text, janitor lines and paths stay in
the private file (Artoo on PR 3231). Without the secret the section says the PC cannot be read.
