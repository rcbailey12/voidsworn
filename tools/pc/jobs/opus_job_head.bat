@echo off
rem Issue 1303: one shared head for helper (Opus) PC proof bats. Start from opus_job_template.bat; do not hand-roll these
rem steps. It sits on job_wrap.bat (issue 1194: the canonical tools_live watchdog, a GPU label, preflight, honest done
rem lines) and adds what seven sent-back bats missed on Nov 19 and 20:
rem   init <job> <GPU label> <tools>  uses the job's prepared tools_live version, or snapshots current.txt for a direct run.
rem                                   A pre-merge smoke may override the head with OPUS_JOB_HEAD_PREMERGE=1. It still
rem                                   gets job_wrap from the installed tools version. Clears job_wrap's test settings; after
rem                                   job_wrap init, verifies head and watchdog against that version's hashes.txt; makes a
rem                                   new attempt folder
rem                                   Downloads\voidsworn_test\<job>\out_<stamp>_<n> (never reused); job_wrap init; logs the
rem                                   path and sha256 of tools_live tmo.bat and run_timeout.ps1 (fail closed if either is
rem                                   missing); keeps the watchdog's throwaway Godot profile on (PC_REAL_PROFILE and
rem                                   PC_KEEP_GODOT_PROFILE cleared, issue 1228); hashes Ryan's real battle_opts.json and
rem                                   board_look.cfg. Sets OJ_OUT (the attempt folder), OJ_ST (its status.txt), JW, JW_GODOT.
rem   disk_guard <phase> [GiB or pin] recheck before_snapshot, before_checkout, before_import, before_export or
rem                                   before_control. DISK_HOLD fails the attempt. Go to tail on nonzero.
rem                                   (issue 3759: checkout, slot import and Stage 7 slotwrite end lower the lease to
rem                                   what is still to be written: after_checkout, after_import, after_export.)
rem   checkout <name> <40-hex sha>    a fresh checkout of that exact commit in OJ_OUT\<name> from the shared mirror; HEAD
rem                                   must equal the pin. Sets OJ_REPO.
rem   (OJ_SLOTS=1, issue 1659: checkout resets a warm slot under voidsworn_test\slots to the pin instead of a fresh
rem                                   checkout; OJ_SLOT_KIND gpu (default) or cpu; the slot is held from the first
rem                                   checkout to the tail; side files go to OJ_OUT\<name>_ships_*.txt. Sets OJ_REPO.)
rem   ships                           issue 3504: paired jobs set OJ_FREEZE_SHIPS=1 to snapshot the installed ship set
rem                                   (LB_SHIPS, default build\godot) once into OJ_OUT\ships_snapshot with
rem                                   ships_snapshot_hashes.txt and ships_snapshot_identity.txt (lazily before the
rem                                   first slot reset when OJ_SLOTS=1, or on the first ships call when OJ_SLOTS=0;
rem                                   single-side jobs pay zero snapshot cost). Frozen sides copy or sync from that
rem                                   snapshot, never from the live build folder. On a slot, verifies the fleet synced
rem                                   by checkout. Off-slot, copies built hulls from LB_SHIPS (the snapshot when
rem                                   frozen, else build\godot) into OJ_REPO: gen whole with /E (gen\manifest.json must
rem                                   arrive), assets\ships with /E /XC /XN /XO /XF manifest.json README.md a4_props.gd
rem                                   *.uid /XD test previews detail (issue 4458: assets\ships\detail is tracked art, so
rem                                   the pin's own maps stay and nothing from the source is added beside them);
rem                                   robocopy 8 or more fails, then fails if any tracked file, detail maps included,
rem                                   in OJ_REPO differs from the pin, if any copied ship's glb stamp differs from its
rem                                   gen cache, or if a frozen side differs from ships_snapshot_hashes.txt or
rem                                   ships_snapshot_identity.txt, or any later checkout differs from the first
rem                                   checkout's identity. Optional OJ_NEED_HULLS: codes that must match.
rem   (after init, every job_wrap step runs the watchdog verified at init: TMO_OWN_COPY=1 on that version's tmo.bat)
rem   tail                            hashes Ryan's options again (a change fails the job), then job_wrap end: "done
rem                                   PASS" or "done FAILED: ...", then "all done". Exit 0 only on PASS. After that,
rem                                   dropcheckouts: the checkouts of this job's passed attempts whose results are
rem                                   relayed go, small leftovers saved first into out_<name>\checkout_leftovers (issue
rem                                   1497); the Board runs the same step right after each relay; the GB freed and C:
rem                                   free go to status.txt (out_* and logs stay; OJ_KEEP_CHECKOUTS=1 skips it).
rem                                   OJ_DEFER_RELAY=1 defers tail relay_push.ps1 when a waiter owns publishing
rem                                   (issue 3517); receipts, slotrelease, lease release, and logs still run.
rem Every Godot start in the job goes through: set "JW_STEP=<name>" & call "%JW%" run <seconds> "%JW_GODOT%" ...
rem The tail removes only the job's own pinned checkouts (RULEBOOK 3.3, R326); nothing else is deleted. The after-job janitor runs only when OPUS_JOB_JANITOR=1 (off by default; Ryan approves turning it on).
rem Older wrappers may still choose the head via current.txt. Forward every action to the dispatch pin.
if not defined PC_PREPARED_TOOLS_VERSION goto oj_command
if "%OPUS_JOB_HEAD_PREMERGE%"=="1" goto oj_command
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0opus_job_head.ps1" checkpin
if errorlevel 1 exit /b 2
set "OJ_PIN_HEAD=%USERPROFILE%\Downloads\voidsworn_test\tools_live\%PC_PREPARED_TOOLS_VERSION%\pc\jobs\opus_job_head.bat"
if /i "%~f0"=="%OJ_PIN_HEAD%" goto oj_command
if not exist "%OJ_PIN_HEAD%" (echo opus_job_head: refused, pinned head missing: "%OJ_PIN_HEAD%" & exit /b 2)
call "%OJ_PIN_HEAD%" %*
exit /b %ERRORLEVEL%
:oj_command
if /i "%~1"=="init" goto oj_init
if /i "%~1"=="disk_guard" goto oj_disk_guard
if /i "%~1"=="checkout" goto oj_checkout
if /i "%~1"=="ships" goto oj_ships
if /i "%~1"=="tail" goto oj_tail
if /i "%~1"=="provenance" goto oj_provenance
echo opus_job_head: unknown command "%~1"
exit /b 2

rem ------------------------------------------------------------------ init <job> <GPU label> <tools>
:oj_init
set "OJ_VT=%USERPROFILE%\Downloads\voidsworn_test"
set "OJ_PS=%~dp0opus_job_head.ps1"
set "OJ_JOB=%~2"
set "OJ_OUT="
set "OJ_REPO="
set "OJ_SIDE="
set "OJ_SHIPS_SNAPSHOT="
if "%OJ_TEMPLATE_DEFAULTS%"=="1" if "%OJ_SLOTS%"=="0" if not defined OJ_COLD_SLOT_REASON (echo opus_job_head: set OJ_COLD_SLOT_REASON for a fresh checkout & exit /b 2)
if "%OJ_TEMPLATE_DEFAULTS%"=="1" if "%OJ_SHARED_WORLD%"=="0" if not defined OJ_COLD_WORLD_REASON (echo opus_job_head: set OJ_COLD_WORLD_REASON for a private world cache & exit /b 2)
if "%OJ_TEMPLATE_DEFAULTS%"=="1" if "%OJ_LEAN_SLOT%"=="0" if not defined OJ_PRIVATE_SLOT_REASON (echo opus_job_head: set OJ_PRIVATE_SLOT_REASON for writable slot files & exit /b 2)
echo %OJ_JOB%| findstr /r /x "[A-Za-z0-9_-][A-Za-z0-9_-]*" > nul
if errorlevel 1 (echo opus_job_head: job name not accepted: "%OJ_JOB%" & exit /b 2)
rem The head itself must be the installed main copy, so every job runs the same reviewed steps.
set "OJ_HERE=%~dp0"
set "OJ_TLV=%PC_PREPARED_TOOLS_VERSION%"
set "OJ_TOOLS_SOURCE=PC_PREPARED_TOOLS_VERSION"
if not defined OJ_TLV if "%OJ_REQUIRE_PREPARED_TOOLS%"=="1" (echo opus_job_head: refused, PC_PREPARED_TOOLS_VERSION is required when OJ_REQUIRE_PREPARED_TOOLS=1 & exit /b 2)
if not defined OJ_TLV set "OJ_TOOLS_SOURCE=current.txt"
if not defined OJ_TLV if exist "%OJ_VT%\tools_live\current.txt" set /p OJ_TLV=<"%OJ_VT%\tools_live\current.txt"
if not defined OJ_TLV (echo opus_job_head: refused, no tools_live\current.txt & exit /b 2)
set "PC_PREPARED_TOOLS_VERSION=%OJ_TLV%"
set "OJ_LIVE="
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" live "%OJ_HERE%." > nul 2>&1
if not errorlevel 1 set "OJ_LIVE=1"
if not defined OJ_LIVE if not "%OPUS_JOB_HEAD_PREMERGE%"=="1" (echo opus_job_head: refused, this head is not the tools_live copy: %OJ_HERE% & exit /b 2)
for /f %%S in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"') do set "OJ_STAMP=%%S"
set "OJ_OUT=%OJ_VT%\%OJ_JOB%\out_%OJ_STAMP%_%RANDOM%"
if exist "%OJ_OUT%" (echo opus_job_head: attempt folder already exists: %OJ_OUT% & exit /b 2)
set "PC_REAL_PROFILE="
set "PC_KEEP_GODOT_PROFILE="
rem job_wrap's test settings never pass through (Artoo on PR 1305). It uses the same pin as this head.
set "JW_TOOLS="
set "JW_HASHES="
set "JW_NO_REFRESH=1"
set "JW_NO_JANITOR="
if not "%OPUS_JOB_JANITOR%"=="1" set "JW_NO_JANITOR=1"
set "JW_KEEP_ATTEMPT_LEASE="
set "OJ_PRE=0"
if not defined OJ_LIVE set "OJ_PRE=1"
set "JW=%~dp0..\job_wrap.bat"
if "%OJ_PRE%"=="1" set "JW=%OJ_VT%\tools_live\%OJ_TLV%\pc\job_wrap.bat"
call "%JW%" init "%OJ_OUT%" "%~3" "%~4"
if errorlevel 1 exit /b %ERRORLEVEL%
set "OJ_ST=%JW_ST%"
rem Issue 1535: where the Board relays this attempt, written by the head before any result exists, so no session writes a
rem receipt by hand. dropcheckouts proves the relay itself: origin's branch must hold every out_* file's exact bytes at
rem <attempt folder name>/ (git ls-remote, then the tree).
for %%L in ("%OJ_OUT%") do set "OJ_LEAF=%%~nxL"
rem Issue 1657: results go to the private relay repo (voidsworn-relay-2 since Dec 7 2026, branch pc-out-<job>) by tools\pc\relay_push.bat.
> "%OJ_OUT%\relay_branch.txt" echo relay2/pc-out-%OJ_JOB% %OJ_LEAF%
rem Issue 3517: bind this attempt to its waiter when launched by tools/pc/waiter_loop.ps1.
if defined PC_WAITER_ATTEMPT_RECEIPT > "%PC_WAITER_ATTEMPT_RECEIPT%" echo %OJ_OUT%
if defined PC_WAITER_ID > "%OJ_OUT%\waiter_id.txt" echo %PC_WAITER_ID%
>> "%OJ_ST%" echo relay to: tools\pc\relay_push.bat %OJ_JOB% "%OJ_OUT%" (voidsworn-relay-2 branch pc-out-%OJ_JOB%, folder %OJ_LEAF%/), then dropcheckouts "%OJ_OUT%"
>> "%OJ_ST%" echo head %~f0
if "%OJ_PRE%"=="1" >> "%OJ_ST%" echo head: OPUS_JOB_HEAD_PREMERGE=1, running a pre-merge copy (smoke only); job_wrap from tools_live
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" bundle "%OJ_HERE%." "%JW_TOOLS%" "%JW_HASHES%" %OJ_PRE% >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "the head and watchdog are not one verified tools_live version" & call "%JW%" end & exit /b 1)
rem Stay on the bundle verified above for the whole job (Artoo on PR 1305): job_wrap always calls %JW_TOOLS%\tmo.bat, and
rem with TMO_OWN_COPY=1 that tmo.bat runs its own run_timeout.ps1 instead of rereading current.txt, so a tools refresh by
rem another process mid-job cannot switch the watchdog under it. Each step logs the watchdog it used.
set "TMO_OWN_COPY=1"
set "TMO_SAY_WATCHDOG=1"
>> "%OJ_ST%" echo watchdog pinned for this job: %JW_TOOLS%\run_timeout.ps1 (tools_live version %OJ_TLV%)
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" watchdog "%JW_TOOLS%" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "watchdog files missing in %JW_TOOLS%" & call "%JW%" end & exit /b 1)
call :oj_disk_guard disk_guard setup
if errorlevel 1 (call "%JW%" end & exit /b 1)
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" hashes "%OJ_OUT%\real_options_before.txt" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call :oj_disk_release & call "%JW%" fail "could not hash Ryan's real options" & call "%JW%" end & exit /b 1)
if "%OJ_PRE%"=="0" if defined OJ_GAME_SHA powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" provenance init "%OJ_OUT%\tools_provenance.json" "%OJ_GAME_SHA%" "%OJ_JOB%" >> "%OJ_ST%" 2>&1
if "%OJ_PRE%"=="0" if defined OJ_GAME_SHA if errorlevel 1 (call :oj_disk_release & call "%JW%" fail "could not record verified wrapper provenance" & call "%JW%" end & exit /b 1)
>> "%OJ_ST%" echo profile: every Godot start gets a throwaway profile from the watchdog
if "%OJ_TEMPLATE_DEFAULTS%"=="1" if "%OJ_SHARED_WORLD%"=="0" set "VS_WORLD_CACHE="
if "%OJ_TEMPLATE_DEFAULTS%"=="1" if "%OJ_SLOTS%"=="0" set "VS_WORLD_CACHE="
exit /b 0

:oj_disk_guard
if not defined OJ_ST (echo DISK_HOLD disk_guard before init & exit /b 2)
if defined JW_STOP exit /b 1
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" disk_guard "%~2" "%~3" >> "%OJ_ST%" 2>&1
if not errorlevel 1 exit /b 0
call "%JW%" fail "DISK_HOLD %~2, evidence retained"
set "JW_STOP=1"
exit /b 1

:oj_disk_release
rem Queue workers own their reservations through queue-finish. A direct cmd may outlive its job.
if not defined PC_GPU_QUEUE_MODE powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" disk_release >> "%OJ_ST%" 2>&1
exit /b 0

rem Issue 3504: lazy once-per-job ships snapshot for paired jobs (OJ_FREEZE_SHIPS=1). Called before the first warm-slot
rem reset (so Reset-SlotInner sees .opus-ships-snapshot) or on the first fresh-checkout ships step. Single-side jobs
rem never call this and pay zero disk, IO, or init-failure cost.
:oj_ensure_snapshot
if defined OJ_SHIPS_SNAPSHOT goto oj_snap_have
if exist "%OJ_OUT%\ships_snapshot_hashes.txt" (call "%JW%" fail "ships snapshot state lost in %OJ_OUT%; refusing to fall back to live build\godot" & exit /b 1)
if not defined LB_SHIPS set "LB_SHIPS=%OJ_VT%\build\godot"
if not exist "%LB_SHIPS%\gen" (call "%JW%" fail "no built ships at %LB_SHIPS%\gen" & exit /b 1)
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" shipsnapshot "%OJ_OUT%" "%LB_SHIPS%" "%OJ_NEED_HULLS%" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "could not snapshot installed ships from %LB_SHIPS%" & exit /b 1)
set "OJ_SHIPS_SNAPSHOT=%OJ_OUT%\ships_snapshot"
set "LB_SHIPS=%OJ_OUT%\ships_snapshot"
:oj_snap_have
if not exist "%OJ_SHIPS_SNAPSHOT%\.opus-ships-snapshot" (call "%JW%" fail "ships snapshot missing at %OJ_SHIPS_SNAPSHOT%" & exit /b 1)
exit /b 0

rem ------------------------------------------------------------------ checkout <name> <sha>
:oj_checkout
if not defined OJ_OUT (echo opus_job_head: checkout before init & exit /b 2)
if defined JW_STOP (>> "%OJ_ST%" echo skipped checkout %~2: an earlier step failed & exit /b 1)
rem Issue 3759: the ps1 lowers the setup disk lease after each checkout, import and Stage 7 export (disk_lowered.txt).
rem A later checkout in the same attempt first takes the full checkout envelope back, with the usual free-space check.
if exist "%OJ_OUT%\disk_lowered.txt" (call :oj_disk_guard disk_guard before_checkout || exit /b 1)
set "OJ_REPO="
set "OJ_SIDE="
if "%OJ_SLOTS%"=="1" if "%OJ_FREEZE_SHIPS%"=="1" goto oj_checkout_slot_snap
if "%OJ_SLOTS%"=="1" goto oj_checkout_slot
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" checkout "%OJ_OUT%" "%~2" "%~3" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "checkout %~2 %~3" & exit /b 1)
set "OJ_REPO=%OJ_OUT%\%~2"
set "OJ_SIDE=%OJ_REPO%"
if defined PC_WAITER_HEAD_RECEIPT if /i "%~2"=="head" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%
if defined PC_WAITER_HEAD_RECEIPT if /i "%~2"=="candidate" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%
if defined PC_WAITER_HEAD_RECEIPT if /i "%~2"=="new" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%
if defined PC_WAITER_HEAD_RECEIPT if /i "%~2"=="bench" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%
if defined PC_WAITER_CONTROL_RECEIPT if /i "%~2"=="control" > "%PC_WAITER_CONTROL_RECEIPT%" echo %~3 %OJ_OUT%
if defined PC_WAITER_CONTROL_RECEIPT if /i "%~2"=="old" > "%PC_WAITER_CONTROL_RECEIPT%" echo %~3 %OJ_OUT%
exit /b 0
rem Issue 1659: OJ_SLOTS=1 resets a warm slot (voidsworn_test\slots, OJ_SLOT_KIND gpu or cpu) to the pin instead. The
rem ships step's side files go to the attempt as <name>_ships_*.txt, since the slot is shared between jobs.
:oj_checkout_slot_snap
call :oj_ensure_snapshot
if errorlevel 1 exit /b 1
:oj_checkout_slot
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slot "%OJ_OUT%" "%~2" "%~3" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "slot checkout %~2 %~3" & exit /b 1)
if not exist "%OJ_OUT%\slot_repo.txt" (call "%JW%" fail "slot checkout %~2 wrote no slot_repo.txt" & exit /b 1)
set /p OJ_REPO=<"%OJ_OUT%\slot_repo.txt"
set "OJ_SIDE=%OJ_OUT%\%~2"
if defined PC_WAITER_HEAD_RECEIPT if /i "%~2"=="head" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%
if defined PC_WAITER_HEAD_RECEIPT if /i "%~2"=="candidate" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%
if defined PC_WAITER_HEAD_RECEIPT if /i "%~2"=="new" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%
if defined PC_WAITER_HEAD_RECEIPT if /i "%~2"=="bench" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%
if defined PC_WAITER_CONTROL_RECEIPT if /i "%~2"=="control" > "%PC_WAITER_CONTROL_RECEIPT%" echo %~3 %OJ_OUT%
if defined PC_WAITER_CONTROL_RECEIPT if /i "%~2"=="old" > "%PC_WAITER_CONTROL_RECEIPT%" echo %~3 %OJ_OUT%
if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" tracked >> "%OJ_ST%" 2>&1
if not "%OJ_SHARED_WORLD%"=="1" exit /b 0
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" worldcache "%OJ_OUT%" open >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "could not open the shared world cache" & exit /b 1)
set /p VS_WORLD_CACHE=<"%OJ_OUT%\world_cache.txt"
exit /b 0

rem ------------------------------------------------------------------ ships
:oj_ships
if not defined OJ_REPO (echo opus_job_head: ships before checkout & exit /b 2)
if defined JW_STOP (>> "%OJ_ST%" echo skipped ships: an earlier step failed & exit /b 1)
if "%OJ_SLOTS%"=="1" goto oj_verify_ships
if "%OJ_FREEZE_SHIPS%"=="1" goto oj_ships_freeze
if exist "%OJ_OUT%\ships_snapshot_hashes.txt" (call "%JW%" fail "ships snapshot state lost in %OJ_OUT%; refusing to fall back to live build\godot" & exit /b 1)
if not defined LB_SHIPS set "LB_SHIPS=%OJ_VT%\build\godot"
goto oj_ships_copy
:oj_ships_freeze
call :oj_ensure_snapshot
if errorlevel 1 exit /b 1
set "LB_SHIPS=%OJ_SHIPS_SNAPSHOT%"
:oj_ships_copy
if not exist "%LB_SHIPS%\gen" (call "%JW%" fail "no built ships at %LB_SHIPS%\gen" & exit /b 1)
>> "%OJ_ST%" echo ships from %LB_SHIPS% into %OJ_REPO%
rem The tail's checkout removal proves each copied ship file unchanged against this source.
> "%OJ_OUT%\ships_source.txt" echo %LB_SHIPS%
rem gen is untracked and copied whole with no skip flags, so the source always wins (as get_ship_files.bat does): its
rem manifest.json is what the game reads to find the built hulls. The /XF list is for assets\ships only, where
rem manifest.json is the tracked checksum list (RUN1262C dropped gen\manifest.json and every hull drew as a placeholder).
robocopy "%LB_SHIPS%\gen" "%OJ_REPO%\godot\gen" /E /NFL /NDL /NJH /NJS /R:1 /W:1 > "%OJ_SIDE%_ships_gen.txt" 2>&1
if errorlevel 8 (call "%JW%" fail "ships copy gen, see %OJ_SIDE%_ships_gen.txt" & exit /b 1)
if not exist "%OJ_REPO%\godot\gen\manifest.json" (call "%JW%" fail "no gen\manifest.json after the ships copy; every hull would draw as a placeholder" & exit /b 1)
if exist "%LB_SHIPS%\assets\ships" robocopy "%LB_SHIPS%\assets\ships" "%OJ_REPO%\godot\assets\ships" /E /XC /XN /XO /XF manifest.json README.md a4_props.gd *.uid /XD test previews detail /NFL /NDL /NJH /NJS /R:1 /W:1 > "%OJ_SIDE%_ships_assets.txt" 2>&1
if errorlevel 8 (call "%JW%" fail "ships copy assets, see %OJ_SIDE%_ships_assets.txt" & exit /b 1)
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" tracked "%OJ_REPO%" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "tracked files changed by the ships copy in %OJ_REPO%" & exit /b 1)
:oj_verify_ships
rem The two copies are separate passes, so a ship published in between would pair a new glb with an old cache
rem (Artoo, PR 1324). Every copied ship must match its cache stamp; the measured hulls go to <repo>_ships_identity.txt.
rem OJ_NEED_HULLS (optional, codes split by spaces) names the hulls the job's fixtures draw; each must be a matching ship.
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" shipcheck "%OJ_REPO%" "%OJ_SIDE%_ships_identity.txt" "%OJ_NEED_HULLS%" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "ships do not match their cache in %OJ_REPO%, see %OJ_ST%" & exit /b 1)
rem Issue 3504: when a job snapshot is active (OJ_FREEZE_SHIPS=1 or snapshot hashes present), verify each side against the snapshot.
if not "%OJ_FREEZE_SHIPS%"=="1" if not exist "%OJ_OUT%\ships_snapshot_hashes.txt" goto oj_after_shipverify
if not exist "%OJ_OUT%\ships_snapshot_hashes.txt" (call "%JW%" fail "missing job ships snapshot hash list %OJ_OUT%\ships_snapshot_hashes.txt" & exit /b 1)
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" shipverify "%OJ_REPO%" "%OJ_OUT%\ships_snapshot_hashes.txt" "%OJ_OUT%\ships_snapshot_identity.txt" "%OJ_SIDE%_ships_identity.txt" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "ships in %OJ_REPO% do not match the job snapshot, see %OJ_ST%" & exit /b 1)
:oj_after_shipverify
if "%OJ_SLOTS%"=="1" goto oj_share_ships
rem Issue 1497: the hashes of what was copied, so the tail can prove these files unchanged even after a publish moves
rem build\godot on during the job. A record that cannot be written only means the tail proves less; it never fails the job.
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" shiprecord "%OJ_REPO%" "%OJ_SIDE%_ships_copied.txt" "%LB_SHIPS%" >> "%OJ_ST%" 2>&1
if errorlevel 1 >> "%OJ_ST%" echo note: the ships copy record could not be written; the tail proves copies against build\godot only
:oj_share_ships
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" ships >> "%OJ_ST%" 2>&1
rem Issue 4219 / Issue 4206: both CPU and GPU slots may hardlink from shared_payloads/imports.tsv before the first import.
rem The content-addressed pool enforces matching engine, project.godot, and per-file source/import identity, so a GPU
rem slot that would otherwise face a 58 minute cold import can start from the shared BPTC seed.
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" seedimports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
rem Every checkout in one job must measure the same fleet: a publish between two checkouts (OLD and NEW arms) would
rem give each a self-consistent but different set of hulls (Artoo, PR 1324). The first checkout's identity is the
rem reference; any later one that differs fails the job.
if not exist "%OJ_OUT%\ships_identity_first.txt" (copy /y "%OJ_SIDE%_ships_identity.txt" "%OJ_OUT%\ships_identity_first.txt" > nul & exit /b 0)
fc /b "%OJ_OUT%\ships_identity_first.txt" "%OJ_SIDE%_ships_identity.txt" > nul 2>&1
if errorlevel 1 (call "%JW%" fail "the hulls in %OJ_REPO% differ from the first checkout's (a ship was published between them), see %OJ_OUT%\ships_identity_first.txt" & exit /b 1)
>> "%OJ_ST%" echo ships in %OJ_REPO% are the same fleet as the first checkout
exit /b 0

rem ------------------------------------------------------------------ tail
:oj_tail
if not defined OJ_OUT (echo opus_job_head: tail before init & exit /b 2)
set "OJ_TLV_NOW="
if exist "%OJ_VT%\tools_live\current.txt" set /p OJ_TLV_NOW=<"%OJ_VT%\tools_live\current.txt"
if not "%OJ_TLV_NOW%"=="%OJ_TLV%" >> "%OJ_ST%" echo note: tools_live moved from %OJ_TLV% to %OJ_TLV_NOW% during the job; every step stayed on %OJ_TLV%
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" hashes "%OJ_OUT%\real_options_after.txt" >> "%OJ_ST%" 2>&1
if errorlevel 1 goto oj_tail_nohash
fc /b "%OJ_OUT%\real_options_before.txt" "%OJ_OUT%\real_options_after.txt" > nul 2>&1
if errorlevel 1 goto oj_tail_changed
>> "%OJ_ST%" echo Ryan's real options unchanged (battle_opts.json, board_look.cfg)
goto oj_tail_end
:oj_tail_nohash
call "%JW%" fail "could not hash Ryan's real options after the job"
goto oj_tail_end
:oj_tail_changed
call "%JW%" fail "Ryan's real options changed during the job"
:oj_tail_end
rem The job's own pinned checkouts are rebuildable from their pins (RULEBOOK 3.3, R326) and run to 22 GB each. They go
rem once the attempt passed and its results are relayed (issue 1497, Artoo on PR 1498). Relay first, then use the
rem existing checkout proof. Logs for this tail sit outside the attempt so the relayed files stop changing.
rem OJ_KEEP_CHECKOUTS=1 skips the drop. Failed attempts stay local.
rem It runs after job_wrap end has written the done line, so a slow or stuck step can never delay or lose the result.
rem Issue 3431: keep the attempt lease across post-end cache save, slot release, relay and checkout trim; release it last.
set "JW_KEEP_ATTEMPT_LEASE=1"
set "OJ_DROP=1"
if "%OJ_KEEP_CHECKOUTS%"=="1" (>> "%OJ_ST%" echo checkouts kept: OJ_KEEP_CHECKOUTS=1& set "OJ_DROP=")
rem Issue 1659: a slot job has no checkout of its own to remove; its slot is let go after the result is written.
if "%OJ_SLOTS%"=="1" set "OJ_DROP="
call "%JW%" end
set "OJ_RC=%ERRORLEVEL%"
if "%OJ_RC%"=="0" if "%OJ_SLOTS%"=="1" if "%OJ_SHARED_WORLD%"=="1" if defined VS_WORLD_CACHE powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" worldcache "%OJ_OUT%" save >> "%OJ_ST%" 2>&1
if "%OJ_SLOTS%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotrelease "%OJ_OUT%" relay >> "%OJ_ST%" 2>&1
rem Issue 3504: drop the temporary snapshot copy before relay while keeping ships_snapshot_hashes.txt and ships_snapshot_identity.txt.
if not exist "%OJ_OUT%\ships_snapshot" goto oj_after_dropships
if "%OJ_KEEP_SHIPS_SNAPSHOT%"=="1" (>> "%OJ_ST%" echo ships snapshot kept: OJ_KEEP_SHIPS_SNAPSHOT=1) else (powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" dropships "%OJ_OUT%" >> "%OJ_ST%" 2>&1)
:oj_after_dropships
call :oj_disk_release
if not "%OJ_RC%"=="0" if "%JW_ATTEMPT_LEASE_ACTIVE%"=="1" call "%JW%" release-lease
if not "%OJ_RC%"=="0" set "JW_KEEP_ATTEMPT_LEASE="
if not "%OJ_RC%"=="0" exit /b %OJ_RC%
set "OJ_RELAY_LOG=%OJ_VT%\%OJ_JOB%\relay_%OJ_LEAF%.txt"
set "OJ_SENT="
if "%OJ_DEFER_RELAY%"=="1" goto oj_relay_deferred
if "%OJ_PRE%"=="1" goto oj_relay_done
if defined PC_TEST_HELPER goto oj_relay_done
if "%OJ_SLOTS%"=="1" >> "%OJ_ST%" echo [%date% %time%] relay start gpu=none
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_HERE%..\relay_push.ps1" "%OJ_JOB%" "%OJ_OUT%" results > "%OJ_RELAY_LOG%" 2>&1
set "OJ_RELAY_RC=%ERRORLEVEL%"
if not errorlevel 1 set "OJ_SENT=1"
if "%OJ_SLOTS%"=="1" >> "%OJ_RELAY_LOG%" echo [%date% %time%] relay end gpu=none exit=%OJ_RELAY_RC%
goto oj_relay_done
:oj_relay_deferred
>> "%OJ_ST%" echo [%date% %time%] relay deferred: waiter owns publishing (OJ_DEFER_RELAY=1)
> "%OJ_RELAY_LOG%" echo [%date% %time%] relay deferred: waiter owns publishing (OJ_DEFER_RELAY=1)
:oj_relay_done
if defined OJ_DROP powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" dropcheckouts "%OJ_OUT%" >> "%OJ_RELAY_LOG%" 2>&1
rem Issue 1396: if the automatic relay fails, a hidden waiter (dropwait) asks
rem origin for the relay branch every 5 minutes for up to 12 hours, then takes the job lease and issue lock, runs the
rem janitor's checks and the same proof and drop for this attempt only. The attempt goes in OJ_DROPWAIT_ATTEMPT, not on
rem the command line, so no process check ever reads the waiter as a user of the job folder. Its log is
rem <job>\dropwait_<attempt>.txt. A launch that fails is logged as such; the job's own result and exit code stand.
rem OJ_NO_DROPWAIT=1 skips the waiter (tests).
set "OJ_WAIT="
if not defined OJ_SENT if defined OJ_DROP if not "%OJ_NO_DROPWAIT%"=="1" set "OJ_WAIT=1"
set "OJ_DROPWAIT_ATTEMPT=%OJ_OUT%"
set "OJ_DROPWAIT_LOG=1"
if defined OJ_WAIT powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference = 'Stop'; Start-Process -WindowStyle Hidden -FilePath powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File \"{0}\" dropwait' -f $env:OJ_PS)" > nul 2>&1
if defined OJ_WAIT if errorlevel 1 (>> "%OJ_RELAY_LOG%" echo checkouts: the relay waiter could not be started; the janitor's relay sweep clears them later) else (>> "%OJ_RELAY_LOG%" echo checkouts: a hidden waiter clears them once the relay is on origin; log in the job folder, dropwait_*.txt)
if "%JW_ATTEMPT_LEASE_ACTIVE%"=="1" call "%JW%" release-lease
set "JW_KEEP_ATTEMPT_LEASE="
exit /b %OJ_RC%

rem ------------------------------------------------------------------ provenance <stamp|verify> ...
:oj_provenance
set "OJ_PS=%~dp0opus_job_head.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" provenance "%~2" "%~3" "%~4" "%~5"
exit /b %ERRORLEVEL%
