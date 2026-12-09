'use strict';
// Issues 1174 and 1185: static checks of the shared ship job, the look bench and the helper wrappers.
// Runs on any host (no cmd needed). What it holds:
//   the guard: after every step that can fail, "if defined FAILED goto collect" comes before the next command, so a failed
//     stage, install or check never reaches the shots; the shots line sits right behind that guard;
//   all three installed-glb checks (readback, interiors, death seam) count toward the guard (S10_RUN_1157.bat let a failed
//     death seam through to the shots);
//   the GPU wait default (3600, the gpu_slots.js JOB_WAIT_SECONDS that every ship checkout's helper accepts) is set before any GPU step;
//   the last line: every way out of the main job writes "done PASS" or "done FAILED: ..." and then "all done";
//   the ship job uses the shared warm-slot reset, and the look bench uses the exact pins from runner_common;
//   the ship job collects only deliverables, and nothing when no recipe stage ran (1516); it lists backups older than the newest two for the janitor;
//   no delete or move commands, and output only under the job folder and the helper's own TEMP;
//   every wrapper in docs/ship_pipeline/ship_job/wrappers/ is three lines that set the inputs and call ship_job.bat.
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');
const ROOT = path.resolve(__dirname, '../../..');
const JOB = path.join(ROOT, 'tools/pc/jobs/ship_job.bat');
const LOOK = path.join(ROOT, 'tools/pc/jobs/look_bench.bat');
const WRAPPERS = path.join(ROOT, 'docs/ship_pipeline/ship_job/wrappers');
let passed = 0;
const pass = s => { passed++; console.log('PASS ' + s); };

const text = fs.readFileSync(JOB, 'utf8');
const lines = text.split(/\r?\n/);
const code = lines.map((l, i) => ({ n: i + 1, s: l.trim() })).filter(l => l.s && !/^rem\b/i.test(l.s));
const at = re => code.findIndex(l => re.test(l.s));
const main = code.slice(0, at(/^:collect$/));
const isCommand = s => /(tmo\.bat|^git |^cmd \/c|^powershell |^call |^xcopy |^copy )/i.test(s);
const guard = /^if defined FAILED goto collect$/i;
const mayFail = s => /set "?(FAILED|CHECKFAIL)=/i.test(s) && !/^set (FAILED|CHECKFAIL)=$/i.test(s);

// the guard
const shots = main.filter(l => /a4_shots\.tscn/.test(l.s));
assert.equal(shots.length, 1, 'exactly one shots command in the main job');
const before = main[main.indexOf(shots[0]) - 1];
assert(guard.test(before.s), `line ${before.n} before the shots must be the FAILED guard, is: ${before.s}`);
const hero = main.findIndex(l => /look_bench\.tscn.*--part build/.test(l.s));
assert(hero > main.indexOf(shots[0]) && guard.test(main[hero - 1].s), 'build heroes run only after the guarded shots');
assert(main[hero].s.includes('--build-codes %CODE% --build-ships "%C%\\godot\\assets\\ships"'), 'build heroes read this checkout and ship');
assert(main.slice(hero + 1).some(l => /^if not "%EL%"=="0" set "FAILED=hero shots"$/.test(l.s)), 'hero failure fails the job');
assert(main.slice(hero + 1).some(l => /\(front rear\).*\(\.jpg \.jpg\.provenance\.json\).*FAILED=missing hero shots/.test(l.s)), 'both hero pictures and sidecars are required');
// Issue 1180: the private TEMP setup runs before :run_tools and may fail on its own; the build steps start inside :run_tools.
const runTools = main.findIndex(l => l.s === ':run_tools');
const firstFail = main.findIndex((l, i) => i > runTools && mayFail(l.s));
assert(firstFail > 0, 'the job sets FAILED somewhere');
for (let i = firstFail; i < main.indexOf(shots[0]); i++) {
  if (!mayFail(main[i].s)) continue;
  let j = i + 1;
  while (j < main.length && !guard.test(main[j].s) && !isCommand(main[j].s)) j++;
  // a CHECKFAIL line may be followed by the next check: the checks all run, then CHECKFAIL turns into FAILED before the guard
  if (/CHECKFAIL=/.test(main[i].s) && isCommand(main[j].s) && /installed_ship_check|authored_interiors|death_seam/.test(main[j].s)) continue;
  if (/^if defined FAILED git -C .* merge --abort/.test(main[j].s)) j++;
  assert(j < main.length && guard.test(main[j].s), `line ${main[i].n} can fail, but line ${main[j] && main[j].n} runs before the guard`);
}
for (const check of ['installed_ship_check.gd', 'authored_interiors_check.gd', 'death_seam_check.gd']) {
  const k = main.findIndex(l => l.s.includes(check));
  assert(k > 0, check + ' runs');
  const tail = main.slice(k + 1, k + 5).map(l => l.s).join('\n');
  assert(/set EL=%ERRORLEVEL%/.test(tail) && /if not "%EL%"=="0" set "CHECKFAIL=/.test(tail), check + ' counts toward CHECKFAIL');
  assert(k < main.indexOf(shots[0]), check + ' runs before the shots');
}
assert(main.some(l => /^if defined CHECKFAIL set "FAILED=/.test(l.s)), 'CHECKFAIL becomes FAILED before the shots');
const fresh = main.findIndex(l => /LastWriteTimeUtc\.Ticks -lt \[long\]\$env:START_TICKS/.test(l.s));
assert(fresh > 0 && fresh < main.findIndex(l => l.s.includes('installed_ship_check.gd')), 'the installed glb must be this run\'s before any check');
assert(/for %%S in \(%STAGES%\) do call :stage %%S/.test(text), 'the stages loop runs STAGES in order');
const stage = text.slice(text.indexOf(':stage'));
assert(/if defined FAILED \(\s*\r?\n\s*echo %1 SKIPPED/.test(stage), 'a failed stage skips the later stages');
const co = main.findIndex(l => /-File "%OJ_HEAD%" slot "%SHIP_SLOT%" ship "%PIN_HEAD%"/.test(l.s));
const nestedGuard = main.findIndex(l => /^if defined CODEX_SLOT_ATTEMPT set "FAILED=/.test(l.s));
assert(nestedGuard > runTools && nestedGuard < main.findIndex(l => /ship-slot-pins /.test(l.s)) && guard.test(main[nestedGuard + 1].s),
  'a nested full job is refused before pinning or trying to lease a slot');
assert(co > nestedGuard);
assert.equal(main[co + 1].s, 'if errorlevel 1 set "FAILED=GPU slot checkout"');
assert(guard.test(main[co + 2].s), 'a failed slot claim stops before the repo is used');
assert(!code.some(l => /^git\b.*\b(clone|checkout|clean|fetch)\b/.test(l.s)), 'the job cannot bypass the shared slot reset or clone again');
assert(main.some(l => /merge -q --no-commit --no-ff --no-overwrite-ignore "%PAINT_PIN%"/.test(l.s)),
  'PAINT_BASE is pinned, leaves no local commit, and cannot overwrite ignored files');
const based = main.findIndex(l => l.s === ':based');
const backup = main.findIndex(l => l.s.startsWith('copy /y "%C%\\tools\\pc\\tmo.bat" "%TEMP%\\slot-tmo-original.bat"'));
const overlay = main.findIndex(l => l.s.startsWith('copy /y "%TMO%" "%C%\\tools\\pc\\tmo.bat"'));
const record = main.findIndex(l => l.s.startsWith('git -C "%C%" hash-object -- tools/pc/tmo.bat > "%O%\\tmo_handoff.txt"'));
const stagesAt = main.findIndex(l => /^call :ship$/.test(l.s));
assert(based > co && backup > based && overlay > backup && record > overlay && record < stagesAt,
  'the slot watchdog is backed up and hands off to tools_live before any stage runs');
const lockAt = main.findIndex(l => /"%SHIP_LOCK_TOOL%" acquire$/.test(l.s));
const stageClock = main.findIndex(l => /::UtcNow.Ticks/.test(l.s));
assert(lockAt > nestedGuard && lockAt < stageClock && stageClock < co, 'recipe lock precedes the warm slot and output timestamps');
assert.match(text, /:locked_tools\r?\n[\s\S]*?call :run_tools\r?\nset "SHIP_RUN_EL=%ERRORLEVEL%"\r?\nif defined SHIP_LOCK_HELD .* release\r?\nexit \/b %SHIP_RUN_EL%/);
assert.match(text, /:ship\r?\nrem [^\r\n]*\r?\nsetlocal\r?\n/);
pass('the guard: a failed fetch, merge, import, stage, install or check never reaches the shots; all three checks count');

// the wait default
const wait = code.findIndex(l => /^if not defined PC_GPU_WAIT_SECONDS set PC_GPU_WAIT_SECONDS=3600$/.test(l.s));
assert(wait > 0, 'PC_GPU_WAIT_SECONDS defaults to 3600');
assert(wait < code.findIndex(l => /tmo\.bat/.test(l.s)), 'the wait default is set before the first GPU step');
const { JOB_WAIT_SECONDS } = require(path.join(ROOT, 'tools/pc/gpu_slots.js'));
assert.equal(JOB_WAIT_SECONDS, 3600, 'the ship job uses the default resource wait');
pass('the GPU wait: 3600 s by default for every GPU step, accepted by gpu_slots.js');

// the last line
const finish = code.findIndex(l => l.s === ':finish');
const tailLines = code.slice(finish).map(l => l.s);
const cache = tailLines.findIndex(l => /ship-slot-cache "%SHIP_SLOT%" "%C%"/.test(l));
const install = tailLines.findIndex(l => /^robocopy .* "%O%\\installed\\%CODE%"/.test(l));
assert(install > 1 && cache > install && tailLines[1] === 'if defined FAILED goto finish_failed', 'only a passing ship saves the install and checks cache retention');
assert.equal(tailLines[install + 1], 'if errorlevel 8 set "FAILED=could not keep the checked install for publish"');
assert.equal(tailLines[cache - 1], 'if defined FAILED goto finish_failed');
assert.deepEqual(tailLines.slice(cache + 2, cache + 12), ['call :slot_cleanup', 'if defined FAILED goto finish_failed',
  'echo done PASS %DATE% %TIME% >> "%RES%"', 'echo all done >> "%RES%"', 'exit /b 0', ':finish_failed', 'call :slot_cleanup',
  'echo done FAILED: %FAILED% %DATE% %TIME% >> "%RES%"', 'echo all done >> "%RES%"', 'exit /b 1']);
const stageSection = lines.slice(lines.indexOf(':stage')).join('\n');
assert.match(stageSection, /call :begin_slot_install[\s\S]+call "%C%\\tools\\recipe\\%1\.bat"[\s\S]+slotwrite "%SHIP_SLOT%" end stage7/);
const sealed = tailLines.findIndex(l => /slotwrite "%SHIP_SLOT%" saved stage7/.test(l));
assert(sealed > install && sealed < cache && sealed < tailLines.findIndex(l => /slotrelease "%SHIP_SLOT%"/.test(l)),
  'the saved install is verified after copying and before releasing the slot');
const start = code.findIndex(l => /^echo start /.test(l.s));
const subs = code.findIndex(l => l.s === ':ship');
assert.match(text, /cmd \/d \/c ""%~f0" lock-job"\r?\n(?:rem[^\n]*\n)*if errorlevel 1 \(/,
  'the launcher returns a failed result from the lock-owning cmd');
assert.match(text, /acquire-job\r?\nif errorlevel 1 exit \/b 1\r?\ncall :copy_job\r?\nset "JOB_RUN_EL=%ERRORLEVEL%"\r?\n[^\r\n]+ release-job\r?\nexit \/b %JOB_RUN_EL%/);
assert(matchInOrder(code, ' acquire-job', 'call :copy_job', ' release-job', ':copy_job', 'copy /y "%JOB_SOURCE%"',
  'call "%J%\\ship_job_running.bat" run-job', ':run_job', 'ren "%O%"'), 'take the folder lock before copying the batch or rotating out');
// Nov 19 chain 1119B: the launcher clears the wrapper's inputs in the caller, so a chain's next ship never inherits STAGES
for (const v of ['SHIP', 'CODE', 'BRANCH', 'JOB_DIR', 'STAGES', 'SETS', 'FACS', 'PAINT_BASE', 'PC_GPU_ISSUE', 'PIN']) {
  assert(new RegExp(`if errorlevel 1 \\(\\s+endlocal & .*set "${v}=" .*& exit \\/b 1`).test(text), `the failed exit does not clear ${v} in the caller`);
  assert(new RegExp(`\\n\\s*endlocal & .*set "${v}=" .*& exit \\/b 0`).test(text), `the passed exit does not clear ${v} in the caller`);
}
for (let i = start; i < subs; i++) {
  if (/exit \/b/i.test(code[i].s)) assert(i > finish, `line ${code[i].n} leaves the job before the done and all done lines`);
}
for (const l of code.slice(start, finish)) {
  if (l.s === 'if not defined TMO_OK goto import') {
    assert(code.indexOf(l) > code.indexOf(main[co]) && code.indexOf(l) < at(/^:import$/), 'only skip the watchdog overlay after slot checkout');
    continue;
  }
  if (/goto (\w+)/i.test(l.s)) assert(['collect', 'collect_skipped', 'finish', 'based'].includes(/goto (\w+)/i.exec(l.s)[1]), `line ${l.n}: ${l.s}`);
}
pass('the last line: every way out of the job writes done PASS or done FAILED, then all done');

// 2460 (Artoo on PR 2527) and 3442: an optional PIN is passed to ship-slot-pins (ancestor check) and verified before slot/import
{
  const pinFail = code.findIndex(l => /if defined PIN if \/i not "%PIN_HEAD%"=="%PIN%" set "FAILED=pin: /.test(l.s));
  const importAt = code.findIndex(l => /--import > "%O%\\log_import\.txt"/.test(l.s));
  const pinsAt = code.findIndex(l => /ship-slot-pins "%O%" "%BRANCH%" "%PAINT_BASE%" "%PIN%"/.test(l.s));
  assert(pinFail > pinsAt && pinsAt >= 0, 'the PIN check follows resolution of the branch to a commit');
  assert(code.indexOf(main[co]) > pinFail && importAt > pinFail, 'the PIN check comes before taking any slot or importing');
  assert(/^if defined FAILED goto collect$/.test(code[pinFail + 1].s), 'a PIN mismatch stops the job before the import');
  // Codex sol on PR 2527 (a2b0ffeb): the pin is checked before any PAINT_BASE merge, which could fast-forward onto the pin
  const mergeAt = code.findIndex(l => /merge -q --no-commit --no-ff --no-overwrite-ignore "%PAINT_PIN%"/.test(l.s));
  const paintSkip = code.findIndex(l => /^if not defined PAINT_BASE goto based$/.test(l.s));
  assert(mergeAt > pinFail && paintSkip > pinFail, 'the PIN check comes before the PAINT_BASE merge');
  const both = code.findIndex(l => /^if defined PIN if defined PAINT_BASE set "FAILED=PIN cannot be combined/.test(l.s));
  assert(both >= 0 && both < pinsAt && code.slice(both + 1, pinsAt).some(l => guard.test(l.s)), 'PIN with PAINT_BASE stops the job');
  pass('2460/3442: a PIN is validated on the branch before slot checkout, import or any stage');
}

// no deletes, output only in the job folder
for (const l of code) {
  assert(!/^(del|erase|rd|rmdir|move)\b|\b(del|rmdir|rd) \/[sq]|\b(Remove-Item|Move-Item)\b/i.test(l.s),
    `line ${l.n} deletes or moves: ${l.s}`);
  assert(!/^robocopy .*\/(MIR|PURGE|MOV|MOVE)\b/i.test(l.s), `line ${l.n} deletes or moves: ${l.s}`);
  for (const m of l.s.matchAll(/(?<!\^)>>?\s*("[^"]*"|\S+)/g)) {
    const target = m[1].replace(/"/g, '');
    if (target === 'nul' || target === '&1') continue;
    if (l.s.includes('call :locked_tools 9>') && target === '%TEMP%\\.voidsworn-run-active') continue;
    assert(/^%(O|RES)%/.test(target), `line ${l.n} writes outside the job's out folder: ${target}`);
  }
}
pass('no deletes or moves; logs only under out');

// The slot helper owns snapshotting and reset safety now. opus_job_slots_tests runs it against real Git repos.
const look = fs.readFileSync(LOOK, 'utf8');
const common = fs.readFileSync(path.join(ROOT, 'tools/pc/runner_common.ps1'), 'utf8');
const pins = common.slice(common.indexOf("elseif ($mode -eq 'ship-slot-pins')"), common.indexOf("elseif ($mode -eq 'ship-slot-cache')"));
assert.match(pins, /\$mirror = Repo-Mirror\b[\s\S]*Update-SharedMirror \$mirror \$source \$args\[2\] 3 -ReportWait -Branches \$branches -Required \$branches/);
assert.match(pins, /@\('ship_pin\.txt',\$args\[2\],\$args\[4\]\), @\('paint_pin\.txt',\$args\[3\],\$args\[5\]\)[\s\S]*\$head = \$pins\[\$pair\[1\]\][\s\S]*'merge-base','--is-ancestor',\$wantLower,\$head/);
assert(!text.includes('refs/heads/*') && !text.includes('refs/tags/*'), 'the ship job does not fetch unrelated refs');
assert(matchInOrder(main, 'set "OJ_SLOTS=1"', 'set "OJ_SLOT_KIND=gpu"', 'ship-slot-pins ', 'slot "%SHIP_SLOT%" ship ',
  'set /p C=<"%SHIP_SLOT%\\slot_repo.txt"', '"%O%\\slot_checkout.txt"'), 'the ship job reads and receipts the exact GPU slot checkout');
function matchInOrder(source, ...needles) {
  let i = -1;
  return needles.every(s => (i = source.findIndex((l, j) => j > i && l.s.includes(s))) !== -1);
}
assert(look.includes('runner_common.ps1" look-bench-checkout ') &&
  look.includes('call :bench "%AFTER_PIN%"') && look.includes('call :bench "%BEFORE_PIN%"'), 'look bench uses exact prepared pins');
assert(!look.includes('refs/heads/*') && !look.includes("'.lock'"), 'look bench has no broad fetch or inline writer lock');
pass('shared mirror pins and leased warm checkout for ship job and exact pin setup for look bench');

const collect = code.slice(at(/^:collect$/), finish).map(l => l.s);
const collectScript = text.slice(text.indexOf(':collect'), text.indexOf(':collect_skipped'));
assert(!collect.some(s => /^(robocopy|xcopy) /i.test(s)), 'collect copies through the one filtered PowerShell step, never a whole-folder copy');
for (const want of ["$exp = 'export\\' + $env:CODE.ToLower() + '\\'", "$low.StartsWith('godot\\proj\\')",
  "-not $low.StartsWith($exp + 'godot\\proj\\') -and $ext -ne '.blend' -and $e.File.Name -ne 'b0.npz'",
  "@('.txt', '.json', '.md') -contains $ext", "$pics = @('clay', 'r', 'close', 'surface', 'godot', 'shots')", "($top -like 'shots_*')",
  "[IO.FileAttributes]::ReparsePoint) -or ($i.Name -eq 'sil')"]) {
  assert(collectScript.includes(want), 'the collect filter keeps: ' + want);
}
assert(collect.some(s => s === 'if errorlevel 1 if not defined FAILED set "FAILED=collect (see log_collect.txt)"'),
  'a failed copy sets FAILED without hiding an earlier build failure');
assert(collect.some(s => /if not exist "%O%\\recipe\\export\\%CODE%\\%CODE%.glb" if not defined FAILED/.test(s)), 'the stage 7 export guard still checks for the collected GLB');
pass('collect only reports, shots and the requested export');

// Issue 1516 (1415E GP1 and GA1, Nov 21): the mirror fetch failed, yet collect copied the earlier 1415D build's files from
// the shared recipe folder into out\recipe, and the relay looked like a build of the new pin. Collect now runs only when a
// recipe stage ran in this run, and the result names the fetch as the failed step.
{
  const stagesCmd = main.findIndex(l => /^call :ship$/.test(l.s));
  const ranSet = code.filter(l => /STAGES_RAN=/.test(l.s));
  assert.deepEqual(ranSet.map(l => l.s), ['set STAGES_RAN=', 'set "STAGES_RAN=1"'], 'STAGES_RAN is cleared once and set once');
  const clear = main.findIndex(l => l.s === 'set STAGES_RAN=');
  assert(clear > 0 && clear < main.findIndex(l => guard.test(l.s)), 'STAGES_RAN is cleared before the first way to collect');
  assert(main[stagesCmd - 1].s === 'set "STAGES_RAN=1"' && guard.test(main[stagesCmd - 2].s),
    'STAGES_RAN is set right before the stages run, after the import guard');
  const col = code.slice(at(/^:collect$/)).map(l => l.s);
  assert.equal(col[1], 'if not defined STAGES_RAN goto collect_skipped', 'the first thing collect does is skip when no stage ran');
  const skipped = col.indexOf(':collect_skipped');
  const fin = col.indexOf(':finish');
  assert(skipped > 0 && fin === skipped + 3, 'the skip branch falls straight into :finish');
  assert(/^echo collect SKIPPED: no recipe stage ran/.test(col[skipped + 1]), 'the skip is written to result.txt');
  assert.equal(col[skipped + 2], 'if not defined FAILED set "FAILED=collect (no recipe stage ran)"', 'a skipped collect never passes');
  assert.equal(col[skipped - 1], 'goto finish', 'a normal collect does not run into the skip branch');
  assert(!col.slice(skipped, fin).some(s => /robocopy|copy |xcopy/i.test(s)), 'the skip branch copies nothing');
  const fetchFail = main.find(l => /if not "%PINS_EL%"=="0" if not defined FAILED set "FAILED=mirror fetch: /.test(l.s));
  assert(fetchFail && guard.test(main[main.indexOf(fetchFail) + 1].s), 'a failed fetch says "mirror fetch" and goes straight to collect');
  assert(/Update-SharedMirror \$mirror \$source \$args\[2\] 3\b/.test(pins), 'the shared mirror fetch tries three times, then fails');
  // Artoo on PR 1520 (574445c7): a first-stage failure still copied an older export into out\recipe\export. Only files this
  // run wrote go to out\recipe; older reports go to out\recipe_from_earlier_runs; older pictures and exports are not copied.
  assert(collectScript.includes("if ($e.File.LastWriteTimeUtc.Ticks -ge $t) { $dest = Join-Path (Join-Path $env:O 'recipe') $e.Rel"),
    'only files written after the run started go to out\\recipe');
  assert(collectScript.includes("if ($kind -eq 'report') { $dest = Join-Path (Join-Path $env:O 'recipe_from_earlier_runs') $e.Rel"),
    'an older report goes to out\\recipe_from_earlier_runs, and nothing else older is copied');
  assert(collectScript.includes("[IO.File]::WriteAllLines((Join-Path $env:O 'recipe_from_earlier_runs.txt'), [string[]]$old)"), 'every older file is listed');
  assert(/\$t = \[long\]\$env:START_TICKS/.test(collectScript) && lockAt < stageClock && stageClock < stagesAt,
    'the cut is taken after the lock and before any stage');
}
if (process.platform === 'win32') {
  // the real collect section under cmd: stale recipe files, a failed fetch, then a run whose stages ran
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'shipjob1516-'));
  try {
    const recipe = path.join(tmp, 'recipe', 'ithar_GP1');
    const put = (f, body, age) => {
      const p = path.join(recipe, f); fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, body);
      if (age) { const t = new Date(Date.now() - age); fs.utimesSync(p, t, t); }
    };
    // the 1415D build left a report, a review picture and an export; this run wrote only its stage 1 report
    put('build_report.txt', 'the 1415D build\n', 3600e3);
    put('clay/front.png', 'old picture', 3600e3);
    put('export/G1/G1.glb', 'old glb', 3600e3);
    const ticks = (BigInt(Date.now() - 60e3) * 10000n + 621355968000000000n).toString();
    put('concept_in_report.json', '{"run":"this"}\n', 0);
    const section = lines.slice(lines.findIndex(l => l.trim() === ':collect'), lines.findIndex(l => l.trim() === ':ship'));
    const importAt = lines.findIndex(l => l.trim() === ':import');
    const importRun = lines.findIndex((l, i) => i > importAt && /call "%TMO%" .*--import/.test(l));
    const nestedAt = main[nestedGuard].n - 1;
    const repo = path.join(tmp, 'warm repo');
    const installed = path.join(repo, 'godot', 'assets', 'ships', 'G1');
    fs.mkdirSync(installed, { recursive: true });
    fs.writeFileSync(path.join(installed, 'G1.glb'), 'checked install');
    const watchdog = path.join(repo, 'tools', 'pc', 'tmo.bat');
    const live = path.join(tmp, 'live-tmo.bat');
    fs.mkdirSync(path.dirname(watchdog), { recursive: true });
    fs.writeFileSync(live, 'live hand-off\r\n');
    fs.writeFileSync(path.join(tmp, 'slot-tmo-original.bat'), 'original\r\n');
    const helper = path.join(tmp, 'slot-helper.ps1');
    fs.writeFileSync(helper, `if ($args[0] -eq 'ship-slot-cache') { Write-Output 'checked cache retention'; exit 0 }
      if ($args[0] -eq 'slotwrite' -and $args[2] -eq 'saved') {
        Write-Output 'saved install verification called'
        if ($env:TEST_SEAL_FAIL) { exit 1 }
        exit 0
      }
      throw 'unexpected request for a slot'`);
    const runCase = (name, extra, before = []) => {
      const o = path.join(tmp, name);
      fs.mkdirSync(o);
      const probe = path.join(tmp, name + '.bat');
      const head = ['@echo off', 'setlocal', `set "O=${o}"`, 'set "RES=%O%\\result.txt"', `set "RECIPE=${recipe}"`,
        `set "SHIP_SLOT=${path.join(o, 'lease')}"`, 'set "C="', 'set "TMO_COPY="', 'set "PAINT_STAGED="',
        'set "TEST_SEAL_FAIL="',
        `set "J=${tmp}"`, `set "OJ_HEAD=${helper}"`, `set "SLOT_COMMON=${helper}"`,
        'set "SHIP=ithar_GP1"', 'set "CODE=G1"', 'set "STAGES=1_concept_in 7_export"', `set "START_TICKS=${ticks}"`, ...extra];
      fs.writeFileSync(probe, [...head, ...before, ...section].join('\r\n') + '\r\n');
      const run = spawnSync('cmd.exe', ['/d', '/c', probe], { encoding: 'utf8', timeout: 60000 });
      return { status: run.status, o, res: fs.readFileSync(path.join(o, 'result.txt'), 'utf8') };
    };
    const failed = runCase('fetch_failed', ['set "FAILED=mirror fetch: clone or fetch of opus/issue-1415 failed, see the Git output above"']);
    assert.equal(failed.status, 1, failed.res);
    assert(!fs.existsSync(path.join(failed.o, 'recipe')), 'a failed fetch copies nothing from the shared recipe folder');
    assert(/collect SKIPPED: no recipe stage ran/.test(failed.res) && /done FAILED: mirror fetch: /.test(failed.res), failed.res);
    const missingSlot = runCase('missing_slot', [`set "C=${path.join(tmp, 'missing repo')}"`],
      [...lines.slice(importAt, importRun), 'exit /b 99']);
    assert.equal(missingSlot.status, 1, missingSlot.res);
    assert.match(missingSlot.res, /done FAILED: could not enter the slot repo/);
    assert(!/import start/.test(missingSlot.res), 'a failed cd must not run the import');
    const nested = runCase('nested_slot_busy', ['set "CODEX_SLOT_ATTEMPT=parent"'],
      [...lines.slice(nestedAt, nestedAt + 2), 'exit /b 99']);
    assert.equal(nested.status, 1, nested.res);
    assert.match(nested.res, /done FAILED: already inside a Codex GPU slot; queue the full ship job separately/);
    const early = runCase('stage1_failed', ['set "STAGES_RAN=1"', 'set "FAILED=1_concept_in"']);
    assert.equal(early.status, 1, early.res);
    assert(fs.existsSync(path.join(early.o, 'recipe', 'concept_in_report.json')), "this run's report is collected");
    for (const f of ['build_report.txt', 'clay/front.png', 'export/G1/G1.glb']) {
      assert(!fs.existsSync(path.join(early.o, 'recipe', f)), `the earlier run's ${f} stays out of out\\recipe\n${early.res}`);
    }
    assert(fs.existsSync(path.join(early.o, 'recipe_from_earlier_runs', 'build_report.txt')), 'the older report is kept apart for diagnosis');
    assert(!fs.existsSync(path.join(early.o, 'recipe_from_earlier_runs', 'export')), 'the older export is not copied anywhere');
    const list = fs.readFileSync(path.join(early.o, 'recipe_from_earlier_runs.txt'), 'utf8');
    assert(/export export\\G1\\G1\.glb \(not copied\)/.test(list) && /picture clay\\front\.png \(not copied\)/.test(list), list);
    assert(/done FAILED: 1_concept_in /.test(early.res), early.res);
    put('export/G1/G1.glb', 'fresh glb', 0);
    const passed1516 = runCase('stages_passed', ['set "STAGES_RAN=1"', `set "C=${repo}"`]);
    assert.equal(passed1516.status, 0, passed1516.res);
    assert(fs.existsSync(path.join(passed1516.o, 'recipe', 'export', 'G1', 'G1.glb')), "this run's export is collected");
    assert.equal(fs.readFileSync(path.join(passed1516.o, 'installed', 'G1', 'G1.glb'), 'utf8'), 'checked install');
    assert.match(passed1516.res, /saved install verification called[\s\S]*checked cache retention[\s\S]*done PASS/);
    const failedInstall = runCase('stage7_failed', ['set "STAGES_RAN=1"', 'set "FAILED=a stage (see the SKIPPED line above)"']);
    assert.equal(failedInstall.status, 1, failedInstall.res);
    assert.match(failedInstall.res, /done FAILED: a stage/);
    assert.doesNotMatch(failedInstall.res, /saved install verification called/);
    const failedSeal = runCase('save_verify_failed', ['set "STAGES_RAN=1"', 'set "TEST_SEAL_FAIL=1"', `set "C=${repo}"`]);
    assert.equal(failedSeal.status, 1, failedSeal.res);
    assert.match(failedSeal.res, /saved install verification called[\s\S]*done FAILED: could not verify the saved install/);
    assert.equal(failedSeal.res.match(/saved install verification called/g).length, 1);
    const cleanup = ['set "STAGES_RAN=1"', `set "C=${repo}"`, `set "TEMP=${tmp}"`, `set "TMO=${live}"`, 'set "TMO_COPY=1"'];
    fs.copyFileSync(live, watchdog);
    const restored = runCase('restore_watchdog', cleanup);
    assert.equal(restored.status, 0, restored.res);
    assert.equal(fs.readFileSync(watchdog, 'utf8'), 'original\r\n');
    fs.writeFileSync(watchdog, 'hand edit\r\n');
    const kept = runCase('keep_edited_watchdog', cleanup);
    assert.equal(kept.status, 1, kept.res);
    assert.match(kept.res, /done FAILED: slot watchdog changed during the job; it was kept/);
    assert.equal(fs.readFileSync(watchdog, 'utf8'), 'hand edit\r\n');
    console.log('PASS real cmd run: fetch failed, slot cd failed, nested busy slot, fresh export and watchdog cleanup');
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 });
  }
}
pass('1516: a failed fetch collects nothing; otherwise only files this run wrote reach out\\recipe');

assert(main.some(l => /^ren "%O%" "out_before_%STAMP%" \|\| exit \/b 1$/.test(l.s)), 'stop if the earlier out folder could not be renamed');
const janitor = main.findIndex(l => /out_before_for_janitor\.txt/.test(l.s));
assert(janitor > start && janitor < firstFail + 1 &&
  main[janitor].s.includes("Get-ChildItem -LiteralPath $env:J -Directory -Filter 'out_before_*' | Sort-Object Name -Descending | Select-Object -Skip 2 -ExpandProperty FullName") &&
  main[janitor].s.includes('> "%O%\\out_before_for_janitor.txt"'), 'list only backup folders older than the newest two for the janitor before any build step');
pass('the newest two backups stay off the janitor list');

const bench = fs.readFileSync(path.join(ROOT, 'tools/pc/jobs/look_bench.bat'), 'utf8');
function tempSetup(script) {
  const start = script.indexOf('powershell -NoProfile -Command "$ErrorActionPreference=\'Stop\'; $id=');
  const end = script.indexOf(':run_tools', script.indexOf('exit /b %RUN_EL%', start));
  assert(start >= 0 && end > start, 'sets the helper temp before its tools run');
  return script.slice(start, end);
}
const setups = [tempSetup(text), tempSetup(bench)];
for (const setup of setups) {
  assert.match(setup, /voidsworn-run-.*\.voidsworn-run-owner/);
  assert.match(setup, /set \/p TEMP=.*\r?\nset "TMP=%TEMP%"\r?\nset "TMPDIR=%TEMP%"/);
  assert.match(setup, /call :(?:run_tools|locked_tools) 9>"%TEMP%\\\.voidsworn-run-active"\r?\nset "RUN_EL=%ERRORLEVEL%"/);
  // Issue 1180: after the marker is released, TEMP goes back to the base and scratch_done.ps1 ends the scratch with the
  // job's exit code (removed on PASS, newest failure per job kept a day); the job still exits with the tools' code.
  assert.match(setup, /set "BASE_TEMP=%TEMP%"\r?\nset \/p TEMP=/);
  assert.match(setup, /set "TEMP=%BASE_TEMP%"\r?\nset "TMP=%BASE_TEMP%"\r?\nset "TMPDIR=%BASE_TEMP%"/);
  assert.match(setup, /scratch_done\.ps1" -Scratch "%RUN_SCRATCH%" -Code %RUN_EL% -BaseTemp "%BASE_TEMP%" -JobKey "/);
  assert.match(setup, /\r?\nexit \/b %RUN_EL%\r?\n/);
}
if (process.platform === 'win32') {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'helper-temp-proof-'));
  try {
    for (const [number, setup] of setups.entries()) {
      const probe = path.join(tmp, `helper${number}.bat`);
      // (1516 PC proof, Nov 21) the probe's run passes, and the setup's scratch_done.ps1 then removes a passed scratch when
      // the PC has tools_live (V is inherited on the PC). So V points at the proof folder, and the owner token is read
      // while the run is live instead of from disk afterwards.
      const lines = ['@echo off', 'setlocal', 'set "V=%PROOF_HOME%"', 'set "O=%PROOF_HOME%"', 'set "LB_HOME=%PROOF_HOME%"',
        'set "RES=%PROOF_HOME%\\setup.log"', 'set "ST=%RES%"', setup,
        ':locked_tools', ':run_tools', 'powershell -NoProfile -Command "try { [IO.File]::Open((Join-Path $env:TEMP \'.voidsworn-run-active\'),\'Open\',\'Read\',\'None\').Dispose(); exit 1 } catch [IO.IOException] { exit 0 }"',
        'if errorlevel 1 exit /b 1', 'set "OWNER="', 'set /p OWNER=<"%TEMP%\\.voidsworn-run-owner"',
        'echo TMP=%TMP%', 'echo TEMP=%TEMP%', 'echo TMPDIR=%TMPDIR%', 'echo OWNER=%OWNER%',
        'exit /b 0', ':collect', ':finish', 'exit /b 1'];
      fs.writeFileSync(probe, lines.map(line => line.replace(/\r?\n/g, '\r\n')).join('\r\n') + '\r\n');
      const run = spawnSync('cmd.exe', ['/d', '/c', probe], { env: { ...process.env, TEMP: tmp, PROOF_HOME: tmp }, encoding: 'utf8', timeout: 15000 });
      assert.equal(run.status, 0, `${run.stdout}\n${run.stderr}\n${fs.readFileSync(path.join(tmp, 'setup.log'), 'utf8')}`);
      const got = Object.fromEntries(run.stdout.trim().split(/\r?\n/).filter(line => /^(TMP|TEMP|TMPDIR|OWNER)=/.test(line))
        .map(line => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)]));
      const dir = got.TEMP;
      assert(dir && got.TMP === dir && got.TMPDIR === dir, run.stdout);
      assert.equal(path.dirname(dir), tmp);
      // the active marker was proven open inside the run (the PowerShell probe above); the owner token is read there too
      assert.equal(got.OWNER, path.basename(dir).slice('voidsworn-run-'.length), run.stdout);
    }
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 });
  }
}
pass('both helper launchers give their tools separate owned TEMP folders');

const stage7 = spawnSync(process.env.PYTHON || 'python', ['-B', path.join(ROOT, 'tools/recipe/manifest_merge_selftest.py')],
  { encoding: 'utf8', timeout: 20000 });
assert.equal(stage7.status, 0, `${stage7.error || ''}\n${stage7.stdout}\n${stage7.stderr}`);
assert.match(stage7.stdout, /PASS stage 7 scratch removed after successful install/);
assert.match(stage7.stdout, /PASS stage 7 scratch kept after failed install/);
pass('stage 7 removes the checked export scratch after success and keeps it after a failure');

// the wrappers
const wrappers = fs.existsSync(WRAPPERS) ? fs.readdirSync(WRAPPERS).filter(f => /\.bat$/i.test(f)) : [];
assert(wrappers.length >= 1, 'at least one wrapper (the S10 port) in docs/ship_pipeline/ship_job/wrappers');
for (const f of wrappers) {
  const w = fs.readFileSync(path.join(WRAPPERS, f), 'utf8').split(/\r?\n/).filter(l => l.trim());
  assert.equal(w.length, 3, f + ' is three lines');
  assert.equal(w[0].trim(), '@echo off', f);
  for (const v of ['SHIP', 'CODE', 'BRANCH', 'JOB_DIR']) assert(new RegExp(`set "${v}=[^"]+"`).test(w[1]), `${f} sets ${v}`);
  assert(/^call "%USERPROFILE%\\Downloads\\voidsworn_test\\ship_job\\ship_job\.bat"$/.test(w[2].trim()), f + ' calls the shared copy');
}
pass(`the wrappers: ${wrappers.length} three-line wrapper(s) set the inputs and call the shared job`);
{
  // 1194 (Artoo on PR 1254, 760e4bad): the same git commands the job runs, on a real repo. A staged tmo.bat edit with the
  // worktree equal to HEAD leaves the patch empty, so the job must stop on git diff --cached before any restore; a hand
  // edit of the hand-off copy no longer matches the recorded hash, so it stays on the unexpected list.
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), 'shipjob1194-'));
  const g = (...a) => spawnSync('git', ['-C', repo, '-c', 'user.name=t', '-c', 'user.email=t@t', ...a], { encoding: 'utf8' });
  fs.mkdirSync(path.join(repo, 'tools', 'pc'), { recursive: true });
  fs.mkdirSync(path.join(repo, 'godot', 'assets', 'ships'), { recursive: true });
  const tmo = path.join(repo, 'tools', 'pc', 'tmo.bat');
  fs.writeFileSync(tmo, 'old watchdog\n');
  fs.writeFileSync(path.join(repo, 'godot', 'assets', 'ships', 'manifest.json'), '{}\n');
  assert.equal(g('init', '-q').status, 0);
  g('add', '.'); assert.equal(g('commit', '-qm', 'base').status, 0);
  const status = excl => g('status', '--porcelain', '--untracked-files=no', '--', '.', ':(exclude)godot/assets/ships', ':(glob,exclude)godot/**/*.import', excl).stdout.trim();
  // staged edit, worktree back at HEAD
  fs.writeFileSync(tmo, 'hand fix\n'); g('add', tmo); fs.writeFileSync(tmo, 'old watchdog\n');
  assert.equal(g('diff', '--binary', 'HEAD').stdout, '', 'the patch misses a staged edit when the worktree matches HEAD');
  assert.equal(g('diff', '--cached', '--quiet', 'HEAD').status, 1, 'git diff --cached stops the job on a staged edit');
  g('reset', '-q');
  assert.equal(g('diff', '--cached', '--quiet', 'HEAD').status, 0, 'a clean index passes');
  // the hand-off copy: recorded hash matches, so it is excluded and restored
  fs.writeFileSync(tmo, 'tools_live hand-off\r\n');
  const rec = g('hash-object', '--', 'tools/pc/tmo.bat').stdout.trim();
  assert(/^[0-9a-f]{40}$/.test(rec));
  assert.equal(g('hash-object', '--', 'tools/pc/tmo.bat').stdout.trim(), rec, 'the left-over copy matches its record');
  assert.equal(status(':(exclude)tools/pc/tmo.bat'), '', 'the recorded copy is not an unexpected change');
  // a hand edit of the copy: hash differs, so the filler exclude keeps tmo.bat on the unexpected list
  fs.appendFileSync(tmo, 'rem hand edit\r\n');
  assert.notEqual(g('hash-object', '--', 'tools/pc/tmo.bat').stdout.trim(), rec, 'a hand edit no longer matches the record');
  assert(/tools\/pc\/tmo\.bat/.test(status(':(exclude)godot/assets/ships')), 'a hand-edited tmo.bat stops the job as unexpected');
  fs.rmSync(repo, { recursive: true, force: true });
}
pass('1194: a staged clone change stops the job before any reset; only the recorded tmo.bat hand-off copy is restored');
console.log(`PASS ship job checks (${passed} groups)`);

for (const [name, timeout] of [['ship_recipe_lock_fixture.js', 90000], ['ship_job_folder_lock_fixture.js', 150000], ['ship_job_pin_fixture.js', 120000]]) {
  const lockFixture = spawnSync(process.execPath, [path.join(__dirname, name)], { encoding: 'utf8', timeout });
  assert.equal(lockFixture.status, 0, `${lockFixture.error || ''}\n${lockFixture.stdout}\n${lockFixture.stderr}`);
  process.stdout.write(lockFixture.stdout);
}
