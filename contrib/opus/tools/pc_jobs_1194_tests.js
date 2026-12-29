'use strict';
// Issue 1194: PC jobs use one tools copy, a tool preflight and honest exit codes; the watchers file failed jobs apart;
// PC_DOCTOR.bat is read only. Static contract checks run everywhere. On Windows the step helper, the preflight, the strict
// hash check, the tmo.bat hand-off and the doctor also run for real against fake tools in a temp folder.
process.env.TMO_OWN_COPY = '1';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const PC = path.join(ROOT, 'tools/pc');
// Files check out CRLF on the PC; compare them as LF everywhere.
const read = p => fs.readFileSync(p, 'utf8').replace(/\r\n/g, '\n');
let groups = 0;
const pass = msg => { groups++; console.log('PASS ' + msg); };

// ---------------------------------------------------------------- static contract
const wrap = read(path.join(PC, 'job_wrap.bat'));
for (const label of ['jw_init', 'jw_run', 'jw_copy', 'jw_fail', 'jw_note', 'jw_end']) assert(wrap.includes(':' + label + '\r\n') || wrap.includes(':' + label + '\n'), 'job_wrap has ' + label);
assert(wrap.includes('call "%JW_TOOLS%\\tmo.bat" %JW_RAW:~4%'), 'every step runs under the watchdog');
assert(wrap.includes('set "TMO_EXPECT=%JW_EXPECT%"'), 'declared outputs are checked by the watchdog');
assert(/if not defined PC_GPU_ISSUE[^\n]*\n[^\n]*goto jw_run_fail/.test(wrap), 'a step without a GPU label fails');
assert(wrap.includes('set "PC_GPU_ISSUE=%~3"'), 'init sets the GPU label');
assert(wrap.includes('>> "%JW_ST%" echo done FAILED: %JW_FAILED%') && wrap.includes('>> "%JW_ST%" echo done PASS'), 'done PASS or done FAILED');
const end = wrap.slice(wrap.indexOf(':jw_end'));
assert(/done FAILED[\s\S]*?all done[\s\S]*?exit \/b 1[\s\S]*?:jw_pass[\s\S]*?done PASS[\s\S]*?all done[\s\S]*?exit \/b 0/.test(end), 'end: done line, then all done, then the exit code');
assert(wrap.includes('endlocal & set "JW_FAILED=%JW_F%" & set "JW_STOP=%JW_S%" & set "JW_STEP=" & set "JW_OPTIONAL=" & set "JW_CONTINUE=" & set "JW_EXPECT=" & exit /b %JW_RC%'),
  'step settings never leak into the next step');
assert(wrap.includes('if not "%JW_OPTIONAL%"=="1" goto jw_run_fail'), 'only an optional step may fail quietly');
assert(wrap.includes('skipped %JW_NAME%: an earlier step failed'), 'a failed required step stops the later ones');
assert(/hashcheck "%JW_OUT%" "%JW_TOOLS%" "%JW_HASHES%" strict/.test(wrap), 'init checks the watchdog hashes strictly');
assert(/preflight-tools "%JW_OUT%" "%~4"[\s\S]*?set "JW_RC=2"/.test(wrap), 'a missing tool stops init with exit 2');
const initOrder = ['set "PC_GPU_ISSUE=%~3"', 'lane_tools_refresh.ps1" -Build tools_live', 'hashcheck "%JW_OUT%"', 'preflight-tools', ':jw_init_fail'];
initOrder.reduce((at, needle) => { const i = wrap.indexOf(needle, at); assert(i > at, 'init order: ' + needle); return i; }, 0);
assert(wrap.includes('move /y "%JW_OUT%\\done.txt" "%JW_OUT%\\done_previous.txt"'), 'an older done.txt is kept, not deleted');
assert(!/^\s*(del|erase|rd|rmdir)\b/im.test(wrap), 'job_wrap deletes nothing');
// Issue 1180: end starts the janitor's after-job cleanup detached (the janitor rate-limits it and skips during GPU work).
assert(/:jw_end[\s\S]*?call :jw_janitor[\s\S]*?done FAILED/.test(wrap), 'end starts the after-job cleanup before the done lines');
assert(/:jw_janitor\r?\nif "%JW_NO_JANITOR%"=="1" exit \/b 0\r?\nif not exist "%JW_TOOLS%\\janitor\.ps1" exit \/b 0/.test(wrap), 'the after-job cleanup can be turned off and needs the installed janitor');
assert(/Start-Process -WindowStyle Hidden[^\n]*janitor|Start-Process -WindowStyle Hidden[^\n]*--after-job/.test(wrap) && wrap.includes('--after-job'), 'the janitor runs detached with --after-job');
pass('job_wrap: GPU label, watchdog steps, optional and continue steps, outputs, done lines and exit codes');

const ported = {
  'jobs/explosion_routes.bat': 'godot blender pil',
  'jobs/ui344_briefing_shots.bat': 'godot',
  'jobs/ui344_rollout_shots.bat': 'godot',
  'jobs/godot_gpu_checks.bat': 'godot',
  'jobs/look_bench.bat': 'godot pil',
  'run_smoke.bat': '',
};
for (const [name, tools] of Object.entries(ported)) {
  const bat = read(path.join(PC, name));
  const init = bat.indexOf('call "%JW%" init ');
  assert(init > 0, name + ' calls job_wrap init');
  assert(bat.slice(init).split(/\r?\n/)[0].endsWith(`"${tools}"`), name + ' preflights ' + (tools || 'no tools'));
  assert(bat.includes('call "%JW%" end'), name + ' ends through job_wrap');
  const code = bat.split(/\r?\n/).filter(l => !/^\s*rem\b/i.test(l)).join('\n');
  assert(!/"%TMO%"|tmo\.bat"\s/.test(code), name + ' runs no step outside job_wrap');
  assert(!/nvidia-smi/i.test(code), name + ' has no nvidia-smi polling');
  assert(!/^\s*echo done\s*>/im.test(code), name + ' writes no unconditional done.txt');
  const afterEnd = code.slice(code.lastIndexOf('call "%JW%" end')).split('\n')[1] || '';
  assert(/%ERRORLEVEL%/.test(afterEnd), name + ' exits with the code end gave: ' + afterEnd);
  const before = code.slice(0, code.indexOf('call "%JW%" init '));
  assert(!/\bgit\b[^\n]*\bclone\b|call "%JW%" run/.test(before), name + ' clones nothing before the preflight');
}
for (const name of ['jobs/ui344_briefing_shots.bat', 'jobs/ui344_rollout_shots.bat']) {
  assert(!read(path.join(PC, name)).includes('%R%\\tools\\pc\\tmo.bat'), name + ' never uses the old branch checkout watchdog');
}
pass('the five job bats and run_smoke run through job_wrap: preflight first, no polling, honest end');

{
  // Look bench after 1252: the run-active marker is held by one redirection around every step, so it stays open for the
  // whole bench, and a failed bench reaches job_wrap end (done FAILED, exit 1) so the watcher files it under failed.
  const lb = read(path.join(PC, 'jobs/look_bench.bat'));
  const lines = lb.split('\n').filter(l => !/^\s*rem\b/i.test(l)).join('\n');
  const init = lines.indexOf('call "%JW%" init ');
  const marker = lines.indexOf('call :run_tools 9>"%TEMP%\\.voidsworn-run-active"');
  const tools = lines.indexOf('\n:run_tools');
  assert(init > 0 && marker > init, 'look bench: the preflight runs before the marker is taken');
  assert(/^set "RUN_EL=%ERRORLEVEL%"\r?$/m.test(lines.slice(marker).split('\n')[1]) &&
    /\nexit \/b %RUN_EL%\r?\n/.test(lines.slice(marker, tools)), 'look bench: the exit code of the marked block is the job exit code');
  assert(tools > marker, 'look bench: the marked block follows the marker call');
  const top = lines.slice(0, tools);
  assert(!/call "%JW%" run|\bgit\b|call :bench/.test(top), 'look bench: no step runs outside the marked block');
  const body = lines.slice(tools);
  assert(body.indexOf('\n:finish') > 0 && body.indexOf('call "%JW%" end') > body.indexOf('\n:finish'), 'look bench: end runs inside the marked block');
  assert(body.indexOf('call :bench') > 0 && body.indexOf('call :bench') < body.indexOf('\n:finish'), 'look bench: the bench runs inside the marked block');
  for (const m of body.matchAll(/call :bench [^\n]*\n([^\n]*)/g)) assert.equal(m[1].trim(), 'if errorlevel 1 goto finish', 'look bench: a failed bench goes to end');
  const bench = body.slice(body.indexOf('\n:bench'));
  assert(/call "%JW%" fail "bench %SHA% did not finish"\s*\n\s*exit \/b 1/.test(bench), 'look bench: a bench that did not finish is marked failed');
  assert(/FAILED: private TEMP setup >> "%ST%"\s*\n\s*call "%JW%" fail "private TEMP setup"\s*\n\s*goto finish/.test(lines), 'look bench: a failed TEMP setup still ends through job_wrap');
}
pass('look bench: the marker stays open for every step, and a failed bench ends FAILED with a non-zero exit');

const common = read(path.join(PC, 'runner_common.ps1'));
// Issue 3249: the main watcher no longer claims or runs a batch itself. It refreshes tools, then hands the queue to
// gpu_queue.js scan, whose worker claims (queue-start) before launch and files the real exit (queue-finish); that order is
// tested in gpu_queue_tests.js. watcher_b keeps its own claim-run-finish path.
{
  const w = read(path.join(PC, 'watcher.bat')).replace(/\r\n/g, '\n');
  assert(w.includes('if not exist queue\\failed mkdir queue\\failed'), 'watcher.bat makes the failed folder');
  assert(/call :refresh_tools\nif errorlevel 1 goto tools_blocked[\s\S]*?\n:dispatch\n[\s\S]*?gpu_queue\.js[\s\S]*?' scan '/.test(w),
    'the main watcher refreshes tools, then dispatches through gpu_queue.js scan');
  assert(!/call "%~dp0queue\\running\\%J%"/.test(w), 'the main watcher never runs a batch it did not claim through gpu_queue.js');
  const gq = read(path.join(PC, 'gpu_queue.js'));
  assert(gq.indexOf("operate('queue-start'") > 0 && gq.indexOf("operate('queue-start'") < gq.indexOf("operate('queue-finish'"),
    'gpu_queue.js claims the batch before it files the exit');
}
for (const [name, q, dir] of [['watcher_b.bat', 'queue_b', 'build_b']]) {
  const w = read(path.join(PC, name)).replace(/\r\n/g, '\n');
  assert(w.includes(`if not exist ${q}\\failed mkdir ${q}\\failed`), name + ' makes the failed folder');
  const gate = '';
  // Issue 3297: the watcher runs from tools_live, so its queue lives under WATCH_ROOT, not beside the script.
  const claim = `-File "%RC_HELPER%" queue-start "%WATCH_ROOT%\\${q}" "%J%"${gate}\nif errorlevel 1 goto claim_failed`;
  assert(w.includes(claim) && w.indexOf(claim) < w.indexOf(`pushd ${dir}`), name + ' claims the job before running it');
  assert(w.includes(`"%ComSpec%" /d /c call "%WATCH_ROOT%\\${q}\\running\\%J%" >> "%WATCH_ROOT%\\${q}\\logs\\%J%.log" 2>&1\nset "JX=%ERRORLEVEL%"`), name + ' keeps the job exit code');
  assert(w.includes(`-File "%RC_HELPER%" queue-finish "%WATCH_ROOT%\\${q}" "%J%" "%JX%"\nif errorlevel 1 goto claim_failed`), name + ' passes the real exit to the classifier');
}
const watcher = read(path.join(PC, 'watcher.bat')).replace(/\r\n/g, '\n');
assert.match(watcher, /\n:refresh_tools\n[\s\S]*?-Build tools_live[\s\S]*?-Build build/, 'the main watcher refreshes tools_live and build tools between jobs');
const queueFinish = common.slice(common.indexOf('function Complete-QueueJob('), common.indexOf('function Recover-Queue('));
assert.match(common, /\$code = (?:if \(\$mode -eq 'queue-finish'\) \{ )?\[int\]\$args\[3\][\s\S]*?Complete-QueueJob \$root \$job \$stream \$code \$kind/, 'queue-finish sends the real exit to the filing code');
assert.match(queueFinish, /\$destination = if \(\$deferred\) \{ 'queued' \}\s+elseif \(\$code -eq 0\) \{ 'done' \}\s+elseif \(\(Test-RetryKind \$kind\) -and \$attempt -lt 3 -and [^\n]+\{ 'queued' \}\s+else \{ 'failed' \}/, 'only known failures below the retry limit can avoid the failed folder');
assert.match(queueFinish, /Save-State \$state \$record -NoBackup[\s\S]*?\[IO\.File\]::Move\(\$job\.FullName, \(Join-Path \$root \$state\.target\)\)/, 'the helper records the verdict before moving to the chosen folder');
assert.match(queueFinish, /"finished, exit \$code"[\s\S]*?\$line = "[^\n]+\$prefix[^\n]+"[\s\S]*?\$bytes = \$utf8\.GetBytes\(\$line \+ \[Environment\]::NewLine\)\n  \$stream\.Write/, 'the helper writes the exit code to the queue log');
pass('watchers log the exit code and move failed jobs to the failed folder; the main one refreshes tools between jobs');

const tmo = read(path.join(PC, 'tmo.bat'));
assert(tmo.includes('set "TMO_LIVE=%USERPROFILE%\\Downloads\\voidsworn_test\\tools_live"'));
assert(tmo.includes('if "%PC_RUNNER_TEST%"=="1" goto run') && tmo.includes('if "%TMO_OWN_COPY%"=="1" goto run'), 'tests keep their own watchdog');
assert(tmo.includes('if /i "%~dp0"=="%TMO_LIVE%\\%TMO_VER%\\pc\\" goto run'), 'tools_live does not hand off to itself');
assert(tmo.includes('set "TMO_PS=%TMO_LIVE%\\%TMO_VER%\\pc\\run_timeout.ps1"') && tmo.includes('-File "%TMO_PS%"'), 'other copies hand off to tools_live');
// Artoo on PR 1254: once tools_live exists, a blank pointer or a missing target stops the step; it never falls back.
const tmoCode = tmo.replace(/\r\n/g, '\n');
assert(tmoCode.includes('if not exist "%TMO_LIVE%\\" goto run\nif not defined TMO_VER goto broken\n'), 'a blank pointer fails closed');
assert(tmoCode.includes('if not exist "%TMO_LIVE%\\%TMO_VER%\\pc\\run_timeout.ps1" goto broken\nset "TMO_PS='), 'a missing target fails closed');
assert(/:broken\n[^\n]*\nexit \/b 125/.test(tmoCode), 'a broken install exits 125 without running anything');
const ship = read(path.join(PC, 'jobs/ship_job.bat'));
assert(!ship.includes('call "%C%\\tools\\pc\\tmo.bat"') && (ship.match(/call "%TMO%"/g) || []).length === 6, 'ship_job runs every step (including the build heroes) through the tools_live watchdog');
assert(ship.includes('if exist "%V%\\tools_live\\" if not defined TMO_OK set "FAILED='), 'ship_job fails closed on a broken install');
assert(read(path.join(ROOT, 'contrib/opus/tools/run_all_checks.js')).includes("TMO_OWN_COPY: '1'"), 'the standing checks test this checkout');
pass('every tmo.bat outside tools_live hands its step to the canonical watchdog');

const pre = common.slice(common.indexOf("elseif ($mode -eq 'preflight-tools')"), common.indexOf("elseif ($mode -eq 'model')"));
for (const tool of ['godot', 'blender', 'ffmpeg', 'node', 'pil']) assert(pre.includes(`'${tool}'`), 'preflight knows ' + tool);
assert(/if \(\$missing\.Count\) \{ exit 2 \}/.test(pre), 'preflight exits 2 on a missing tool');
assert(pre.includes('-c "import PIL"'), 'pil means a Python that imports Pillow');
assert(pre.includes("'tools.cmd'") && pre.includes("'set \"JW_' + $name.ToUpperInvariant()"), 'preflight hands the found paths to the job');
const hc = common.slice(common.indexOf("elseif ($mode -eq 'hashcheck')"), common.indexOf("elseif ($mode -eq 'preflight-tools')"));
const facts = JSON.parse(read(path.join(PC, 'facts.json')));
const pins = facts.tools.hashed;
const localPin = n => n.replaceAll('\\', '/');
const pinned = new Set(pins.map(localPin));
assert.equal(pinned.size, pins.length);
for (const name of ['tmo.bat', 'run_timeout.ps1', 'job_wrap.bat', 'gpu_slots.js', 'gpu_queue.js',
  'runner_common.ps1', 'facts.json', 'jobs/opus_job_head.bat', 'jobs/opus_job_head.ps1', 'jobs/slot_payloads.ps1',
  'shared_godot_import.ps1', 'shared_godot_disk.ps1', 'lane_processes.ps1', 'disk_space.ps1', 'capture_preflight.ps1', 'relay_push.ps1'])
  assert(pinned.has(name), 'missing pin ' + name);
// Walk every pin, including the helpers discovered below. Check local script assignments as well as direct calls.
for (const file of pinned) {
  const source = read(path.join(PC, file)).replace(/^\s*(?:#|rem\s|\/\/).*$/gmi, '');
  function check(base, relative) {
    const name = path.posix.join(base, localPin(relative));
    if (!name.startsWith('../')) assert(pinned.has(name), file + ' loads unpinned ' + name);
  }
  const dir = path.posix.dirname(file);
  for (const m of source.matchAll(/Join-Path\s+(\(Split-Path -Parent )?\$PSScriptRoot\)?\s+['"]([\w./\\-]+\.(?:ps1|js|bat))['"]/gi))
    check(m[1] ? path.posix.dirname(dir) : dir, m[2]);
  for (const m of source.matchAll(/Join-Path .*?['"]pc[\\/]([\w./\\-]+\.(?:ps1|js|bat))['"]/gi))
    check('.', m[1]);
  for (const m of source.matchAll(/(%~dp0|%JW_TOOLS%\\)([\w./\\-]+\.(?:ps1|js|bat))\b/gi))
    check(m[1] === '%~dp0' ? dir : '.', m[2]);
  for (const m of source.matchAll(/require\(['"](\.\/[\w./-]+)['"]\)/g))
    check(dir, path.extname(m[1]) ? m[1] : m[1] + '.js');
  for (const m of source.matchAll(/path\.join\(__dirname, ((?:'[\w.-]+', )*'[\w.-]+\.(?:ps1|js|bat)')\)/g))
    check(dir, m[1].replaceAll("'", '').replaceAll(', ', '/'));
}
assert.match(hc, /\$required = @\(.*\.tools\.hashed\)/);
assert.match(hc, /if \(\$strict -and \$bad\.Count\) \{ Stop-Strict/, 'every strict mismatch stops');
const refresh = read(path.join(PC, 'lane_tools_refresh.ps1'));
assert.match(refresh, /function Write-Hashes[\s\S]*?-PathType Leaf\)\) \{\s+throw "tools copy has no/);
assert.match(refresh, /foreach \(\$name in \(Get-HashedFiles \$Version\)\) \{\s+if \(\$listed -notcontains \$name\) \{ return \$false/);
pass('tools.hashed covers local helper dependencies and every manifest entry is mandatory');

{
  const slots = require(path.join(PC, 'gpu_slots.js'));
  const queue = require(path.join(PC, 'gpu_queue.js'));
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), 'pc4664-'));
  try {
    fs.mkdirSync(path.join(scratch, 'my project'));
    fs.writeFileSync(path.join(scratch, 'test script.gd'), '# picture');
    fs.writeFileSync(path.join(scratch, 'my project/test script.gd'), 'var t = Time.get_ticks_usec()');
    for (const flag of ['--script ', '-s ', '--script=', '-s=']) {
      assert.equal(slots.modeFor('godot', '--path "my project" ' + flag + '"test script.gd"', scratch), 'solo');
      assert.equal(slots.modeFor('godot', flag + '"test script.gd"', scratch), 'shared');
    }
    const { collect } = require(path.join(PC, 'pc_status.js'));
    const q = path.join(scratch, 'queue');
    const log = path.join(q, 'logs', 'gpu_admission.log');
    fs.mkdirSync(path.dirname(log), { recursive: true });
    fs.writeFileSync(path.join(scratch, 'gpu_go.txt'), 'GPU cleared\r\n');
    fs.writeFileSync(path.join(q, 'wait.bat'), 'rem PC_GPU_QUEUE=shared\r\n');
    const now = Date.now();
    const since = new Date(now - 60000).toISOString();
    const hold = '[' + since + '] GPU hold wait.bat: setup; RAM';
    fs.writeFileSync(log, Buffer.alloc(slots.admissionLogBytes, 120));
    fs.appendFileSync(log, '\r\n' + hold + '\r\n');
    const checkWait = () => {
      const [waiting] = collect(scratch, now, { load: {} }).gpu.waiting;
      assert.equal(waiting.gate, 'ram');
      assert.equal(waiting.wait_since, since);
    };
    checkWait();
    // Separate Node processes compete to trim the same oversized log.
    const writers = spawnSync(process.execPath, ['-e', [
      "const { execFile } = require('node:child_process');",
      'const [, slots, queue] = process.argv;',
      'for (let i = 0; i < 4; i++) {',
      "  execFile(process.execPath, [slots, 'admission-log', queue, 'writer ' + i], { windowsHide: true },",
      '    err => { if (err) throw err; });',
      '}',
    ].join('\n'), path.join(PC, 'gpu_slots.js'), q], { encoding: 'utf8', windowsHide: true, timeout: 30000 });
    assert.equal(writers.status, 0, writers.stderr);
    const [first, ...lines] = read(log).trimEnd().split('\n');
    assert.equal(first, hold);
    assert.deepEqual(lines.sort(), ['writer 0', 'writer 1', 'writer 2', 'writer 3']);
    assert.deepEqual(fs.readdirSync(path.dirname(log)), ['gpu_admission.log']);
    checkWait();
    assert.equal(queue.isTimingJob(queue.queueSpec('rem PC_GPU_QUEUE=staged\nrem PC_GPU_TIMING=1\n', 'probe.bat')), true);
    const source = read(path.join(PC, 'gpu_queue.js'));
    assert.match(source, /function soloQueueBusy[\s\S]*?if \(isTimingJob\(spec\)\) \{\s+if \(!timingContinuation\) return true/);
    assert.match(source, /if \(isTimingJob\(spec\) && await soloQueueBusy/);
  } finally { fs.rmSync(scratch, { recursive: true, force: true }); }
  const board = read(path.join(PC, 'board_events.ps1'));
  assert.match(board, /\$boardDisk\.floorGb \+ \$boardFacts\.gpu\.warmSlotGiB/);
  assert.match(board, /DISK ALERT:.*\$boardDisk\.boardAlertGb.*\$boardDisk\.floorGb.*\$setupFloorGb/);
  assert.match(read(path.join(PC, 'overnight_export.ps1')), /\(Get-PcFacts\)\.disk\.overnightExportGb/);
  assert.deepEqual([facts.disk.floorGb, facts.disk.floorGb + facts.gpu.warmSlotGiB, facts.disk.overnightExportGb], [30, 42, 75]);
  pass('project-relative timing scripts, both timing gates, bounded admission history and disk defaults');
}
assert(/if \(\$strict -and -not \(Test-Path -LiteralPath \$hashf\)\) \{ Stop-Strict/.test(hc), 'strict stops on a missing manifest');
assert(/leaves out: [\s\S]*?\n    \}\n    if \(\$want\.Count -eq 0\)/.test(hc), 'strict stops on a partial or empty manifest before the empty-file warning');
for (const [name, root] of [['codex_issue.bat', '%ROOT%'], ['work_issue.bat', '%VT%']]) {
  const bat = read(path.join(PC, name)).replace(/\r\n/g, '\n');
  assert(bat.includes(`  %COMMON% hashcheck "%O%" "${root}\\tools_live\\%TLV%\\pc" "${root}\\tools_live\\%TLV%\\hashes.txt" strict\n  if errorlevel 1 exit /b 14`), name + ' stops on a changed tools_live watchdog');
  assert(bat.includes(`if exist "${root}\\tools_live\\" if not defined TLV (`), name + ' stops on a blank tools_live pointer');
}
pass('tool preflight (godot, blender, ffmpeg, node, pil; exit 2) and the strict watchdog hash check in both runners');

const doctor = read(path.join(PC, 'pc_doctor.ps1'));
assert(!/\b(Remove-Item|Move-Item|Rename-Item|Stop-Process|Set-Content|Out-File|Add-Content|Copy-Item|New-Item)\b|::(Delete|Move|Replace|WriteAllText|AppendAllText)\(/.test(doctor), 'the doctor changes nothing');
assert.equal((doctor.match(/WriteAll\w+\(/g) || []).length, 1, 'the doctor writes one report file');
assert(doctor.includes("Join-Path $Root 'pc_doctor.txt'"));
for (const needle of ['watchdog: $(Health $c)', 'GPU child: $(Health $c.child)', 'age $age', 'CORRUPT', 'ORPHANED CHILD', 'STUCK?']) assert(doctor.includes(needle), 'doctor shows ' + needle);
const doctorBat = read(path.join(PC, 'PC_DOCTOR.bat'));
assert(doctorBat.includes('pc_doctor.ps1" -SampleSeconds %SAMPLE%') && doctorBat.includes('if /i "%~1"=="strict" set "SAMPLE=300"'));
pass('PC_DOCTOR.bat is read only and shows owner, child, age and health for every claim');

// ---------------------------------------------------------------- issue 1352: where ffmpeg and Pillow are looked for
// Fake tools: .cmd stubs on Windows, /bin/sh scripts elsewhere, so the same cases run under Windows PowerShell 5.1 and pwsh.
// The caller's runner hides the real PATH (the PC has a real python and ffmpeg), so "nothing found" is honest.
const isWin = process.platform === 'win32';
function lookupCases(run, base, label) {
  const dir = fs.mkdtempSync(path.join(base, 'tools-'));
  const stub = (name, winLines, shLines) => {
    const file = path.join(dir, isWin ? name + '.cmd' : name);
    fs.writeFileSync(file, isWin ? ['@echo off', ...winLines, ''].join('\r\n') : ['#!/bin/sh', ...shLines, ''].join('\n'));
    if (!isWin) fs.chmodSync(file, 0o755);
    return file;
  };
  const ffmpeg = (name, good) => stub(name, good ? ['echo ffmpeg version fake', 'exit /b 0'] : ['exit /b 3'], good ? ['echo "ffmpeg version fake"', 'exit 0'] : ['exit 3']);
  const IMAGEIO = 'import imageio_ffmpeg,sys; print(imageio_ffmpeg.get_ffmpeg_exe())';
  // A fake python: `-c "import PIL"` exits pil (0 or 1); the imageio_ffmpeg line prints the given path, or fails when none.
  const python = (name, answer, pil) => stub(name,
    [`if "%~2"=="import PIL" exit /b ${pil}`, answer ? `if "%~2"=="${IMAGEIO}" echo ${answer}& exit /b 0` : 'rem no imageio_ffmpeg', 'exit /b 1'],
    [`case "$2" in`, '  "import PIL") exit ' + pil + ' ;;', answer ? `  *imageio_ffmpeg*) echo "${answer}"; exit 0 ;;` : '  *imageio_ffmpeg*) exit 1 ;;', 'esac', 'exit 1']);
  const good = ffmpeg('good_ffmpeg', true);
  const bad = ffmpeg('bad_ffmpeg', false);
  const silent = stub('silent_ffmpeg', ['exit /b 0'], ['exit 0']);
  const pyGood = python('py_good', good, 0);
  const pyBadFfmpeg = python('py_bad_ffmpeg', bad, 0);
  const pyNoPil = python('py_no_pil', null, 1);
  const specs = [
    { tools: 'ffmpeg pil', env: { PIL_PYTHON: pyGood } },
    { tools: 'ffmpeg', env: { FFMPEG_EXE: good, PIL_PYTHON: pyGood } },
    { tools: 'ffmpeg', env: { FFMPEG_EXE: bad, PIL_PYTHON: pyGood } },
    { tools: 'ffmpeg', env: { PIL_PYTHON: pyBadFfmpeg } },
    { tools: 'pil', env: { PIL_PYTHON: pyNoPil } },
    { tools: 'ffmpeg pil', env: {} },
    { tools: 'ffmpeg', env: { FFMPEG_EXE: silent } },
  ].map((s, i) => ({ ...s, out: path.join(dir, 'out' + (i + 1)) }));
  const raw = typeof run.batch === 'function'
    ? run.batch(specs.map(s => ({ tail: [s.out, s.tools], env: s.env })))
    : specs.map(s => run([s.out, s.tools], s.env));
  const res = specs.map((s, i) => {
    const r = raw[i];
    const txt = fs.existsSync(path.join(s.out, 'preflight.txt')) ? read(path.join(s.out, 'preflight.txt')) : '';
    const cmd = fs.existsSync(path.join(s.out, 'tools.cmd')) ? read(path.join(s.out, 'tools.cmd')) : '';
    return { code: r.status, txt, cmd, all: label + ' ' + (r.stdout || '') + (r.stderr || '') + txt };
  });
  // a fake python whose imageio_ffmpeg answer points at a fake ffmpeg is found and named
  let r = res[0];
  assert.equal(r.code, 0, r.all);
  assert(r.txt.includes(`found ffmpeg: ${good} (imageio_ffmpeg via ${pyGood})`), r.all);
  assert(r.txt.includes(`found pil: ${pyGood} (PIL_PYTHON)`), r.all);
  assert(r.cmd.includes(`set "JW_FFMPEG=${good}"`) && r.cmd.includes(`set "JW_PIL=${pyGood}"`), r.all);
  // FFMPEG_EXE still wins first
  r = res[1];
  assert.equal(r.code, 0, r.all);
  assert(r.txt.includes(`found ffmpeg: ${good} (FFMPEG_EXE)`), r.all);
  // a fake ffmpeg whose -version fails is skipped, and the next source is used
  r = res[2];
  assert.equal(r.code, 0, r.all);
  assert(r.txt.includes(`skipped ffmpeg: ${bad}`) && r.txt.includes(`found ffmpeg: ${good} (imageio_ffmpeg via ${pyGood})`), r.all);
  // a Python that names a broken ffmpeg gives nothing: skipped, then MISSING with exit 2
  r = res[3];
  assert.equal(r.code, 2, r.all);
  assert(r.txt.includes(`skipped ffmpeg: ${bad}`) && r.txt.includes('MISSING ffmpeg: set FFMPEG_EXE or install it'), r.all);
  // a Python without Pillow does not count for pil
  r = res[4];
  assert.equal(r.code, 2, r.all);
  assert(r.txt.includes('MISSING pil: set PIL_PYTHON or install it') && !r.txt.includes('found pil'), r.all);
  // nothing found: the old lines, exit 2
  r = res[5];
  assert.equal(r.code, 2, r.all);
  assert(r.txt.includes('MISSING ffmpeg: set FFMPEG_EXE or install it') && r.txt.includes('MISSING pil: set PIL_PYTHON or install it'), r.all);
  assert(r.txt.includes('STOPPED: missing tools: ffmpeg, pil'), r.all);
  r = res[6];
  assert.equal(r.code, 2, r.all);
  assert(r.txt.includes('(-version did not return an ffmpeg version)'), r.all);
  pass(`${label}: preflight finds ffmpeg through a Python's imageio_ffmpeg and names the source, skips an ffmpeg whose -version fails, still says MISSING (exit 2)`);
}
function runPsBatch(exe, flags, cases, baseEnv, baseDir) {
  const dir = fs.mkdtempSync(path.join(baseDir, 'psbatch-'));
  const specFile = path.join(dir, 'spec.json');
  const outFile = path.join(dir, 'out.json');
  const driver = path.join(dir, 'driver.ps1');
  fs.writeFileSync(specFile, JSON.stringify({ cases }));
  fs.writeFileSync(driver, [
    'param([string]$SpecFile, [string]$OutFile)',
    '$spec = ConvertFrom-Json ([IO.File]::ReadAllText($SpecFile))',
    '$results = @()',
    'foreach ($c in @($spec.cases)) {',
    '  $saved = @{}',
    '  if ($c.env) {',
    '    foreach ($p in $c.env.PSObject.Properties) {',
    '      $saved[$p.Name] = [Environment]::GetEnvironmentVariable($p.Name)',
    '      [Environment]::SetEnvironmentVariable($p.Name, [string]$p.Value)',
    '    }',
    '  }',
    '  try {',
    '    $global:LASTEXITCODE = 0',
    '    if ($c.kind -eq "parse") {',
    '      $bad = 0; $lines = @()',
    '      foreach ($f in @($c.files)) {',
    '        $e = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$null, [ref]$e)',
    '        foreach ($x in $e) { $lines += "$f $($x.Extent.StartLineNumber): $($x.Message)"; $bad++ }',
    '      }',
    '      $results += @{ status = $bad; stdout = ($lines -join "`n"); stderr = "" }',
    '    } elseif ($c.kind -eq "doctor") {',
    '      $out = (& $c.script -SampleSeconds ([int]$c.sampleSeconds) -Root $c.root 6>&1 2>&1 | Out-String)',
    '      $results += @{ status = [int]$LASTEXITCODE; stdout = $out; stderr = "" }',
    '    } else {',
    '      $argv = @($c.args)',
    '      $out = (& $c.script @argv 6>&1 2>&1 | Out-String)',
    '      $results += @{ status = [int]$LASTEXITCODE; stdout = $out; stderr = "" }',
    '    }',
    '  } catch {',
    '    $results += @{ status = 1; stdout = ""; stderr = $_.Exception.Message }',
    '  } finally {',
    '    foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }',
    '  }',
    '}',
    '[IO.File]::WriteAllText($OutFile, (ConvertTo-Json -InputObject @{ results = @($results) } -Depth 4 -Compress))',
  ].join('\n'));
  const r = spawnSync(exe, [...flags, '-File', driver, specFile, outFile], {
    encoding: 'utf8', windowsHide: true, timeout: 240000, env: { ...process.env, ...baseEnv }
  });
  assert.equal(r.status, 0, r.error?.message || (r.stdout + r.stderr));
  const parsed = JSON.parse(fs.readFileSync(outFile, 'utf8')).results;
  return Array.isArray(parsed) ? parsed : [parsed];
}
// ---------------------------------------------------------------- PowerShell 7 (GitHub's Linux runners have pwsh)
const hasPwsh = process.platform !== 'win32' && !spawnSync('pwsh', ['-v'], { encoding: 'utf8' }).error;
if (hasPwsh) {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'pc1194-pwsh-'));
  const common = path.join(PC, 'runner_common.ps1');
  const out1 = path.join(temp, 'out1'), out2 = path.join(temp, 'out2'), out3 = path.join(temp, 'out3');
  const fakeGodot = path.join(temp, 'godot');
  fs.writeFileSync(fakeGodot, 'fake');
  const hashDirs = [1, 2, 3, 4, 5, 6].map(i => { const d = path.join(temp, 'hash' + i); fs.mkdirSync(d); return d; });
  const sum = n => crypto.createHash('sha256').update(fs.readFileSync(path.join(PC, n))).digest('hex');
  const good = path.join(temp, 'good.txt');
  fs.writeFileSync(good, pins.map(n => sum(localPin(n)) + '  ' + n).join('\n') + '\n');
  const bad = path.join(temp, 'bad.txt');
  // every guarded file listed (a partial manifest stops earlier), run_timeout.ps1 with a wrong hash
  fs.writeFileSync(bad, pins.map(n => (n === 'run_timeout.ps1' ? '0'.repeat(64) : sum(localPin(n))) + '  ' + n).join('\n') + '\n');
  const partial = path.join(temp, 'partial.txt');
  fs.writeFileSync(partial, sum('tmo.bat') + '  tmo.bat\n');
  const empty = path.join(temp, 'empty.txt');
  fs.writeFileSync(empty, '');
  const vt = path.join(temp, 'vt');
  fs.mkdirSync(vt);
  fs.writeFileSync(path.join(vt, 'gpu_slot_1'), JSON.stringify({ token: 't', issue: 'issue-1194 pwsh', pid: 999999, mode: 'shared', weight: 2,
    started: new Date(Date.now() - 7200000).toISOString(), startTime: '1', exe: 'pwsh' }) + '\n');
  fs.writeFileSync(path.join(vt, 'gpu_slot_2'), 'not json');
  // Issue 4991: run the 11 pwsh parse/preflight/hashcheck/doctor cases in one pwsh session instead of 11 cold boots.
  const batch = runPsBatch('pwsh', ['-NoProfile'], [
    { kind: 'parse', files: ['lane_tools_refresh.ps1', 'pc_doctor.ps1', 'runner_common.ps1', 'run_timeout.ps1'].map(n => path.join(PC, n)) },
    { script: common, args: ['preflight-tools', out1, 'godot'], env: { GODOT_EXE: fakeGodot } },
    { script: common, args: ['preflight-tools', out2, 'godot blender'], env: { GODOT_EXE: fakeGodot, BLENDER_EXE: path.join(temp, 'none') } },
    { script: common, args: ['preflight-tools', out3, 'paint'] },
    { script: common, args: ['hashcheck', hashDirs[0], PC, good, 'strict'] },
    { script: common, args: ['hashcheck', hashDirs[1], PC, bad, 'strict'] },
    { script: common, args: ['hashcheck', hashDirs[2], PC, bad] },
    { script: common, args: ['hashcheck', hashDirs[3], PC, path.join(temp, 'none.txt'), 'strict'] },
    { script: common, args: ['hashcheck', hashDirs[4], PC, partial, 'strict'] },
    { script: common, args: ['hashcheck', hashDirs[5], PC, empty, 'strict'] },
    { kind: 'doctor', script: path.join(PC, 'pc_doctor.ps1'), sampleSeconds: 1, root: vt },
  ], { USERPROFILE: temp }, temp);
  assert.equal(batch[0].status, 0, batch[0].stdout + batch[0].stderr);
  assert.equal(batch[1].status, 0, batch[1].stdout + batch[1].stderr);
  assert(read(path.join(out1, 'tools.cmd')).includes(`set "JW_GODOT=${fakeGodot}"`));
  assert.equal(batch[2].status, 2, batch[2].stdout + batch[2].stderr);
  assert(read(path.join(out2, 'preflight.txt')).includes('MISSING blender: set BLENDER_EXE or install it'));
  assert.equal(batch[3].status, 2, 'an unknown tool name fails');
  assert.equal(batch[4].status, 0, batch[4].stdout + batch[4].stderr);
  assert.equal(batch[5].status, 14, batch[5].stdout + batch[5].stderr);
  assert(read(path.join(hashDirs[1], 'result.txt')).includes('STOPPED: the watchdog or slot files differ from ' + bad + ': run_timeout.ps1'), read(path.join(hashDirs[1], 'result.txt')));
  assert.equal(batch[6].status, 0, 'without strict a difference only warns');
  assert.equal(batch[7].status, 14, 'strict: a missing manifest stops');
  assert.equal(batch[8].status, 14, 'strict: a partial manifest stops');
  assert(read(path.join(hashDirs[4], 'result.txt')).includes('leaves out: ' + pins.slice(1).join(', ')), read(path.join(hashDirs[4], 'result.txt')));
  assert.equal(batch[9].status, 14, 'strict: an empty manifest stops');
  assert.equal(batch[10].status, 0, batch[10].stdout + batch[10].stderr);
  assert(/gpu_slot_1: issue-1194 pwsh, shared weight 2, age 2\.0 h/.test(batch[10].stdout) && /watchdog: PID 999999 GONE/.test(batch[10].stdout), batch[10].stdout);
  assert(/gpu_slot_2: CORRUPT/.test(batch[10].stdout) && read(path.join(vt, 'gpu_slot_2')) === 'not json', batch[10].stdout);
  {
    // pwsh found by absolute path through a PATH that holds only a link to it, so no host python or ffmpeg is seen
    const which = spawnSync('sh', ['-c', 'command -v pwsh'], { encoding: 'utf8' });
    const bin = path.join(temp, 'isolated_bin');
    fs.mkdirSync(bin);
    fs.symlinkSync(fs.realpathSync(which.stdout.trim()), path.join(bin, 'pwsh'));
    const pwshRunner = {
      batch: specs => runPsBatch(path.join(bin, 'pwsh'), ['-NoProfile'],
        specs.map(s => ({ script: common, args: ['preflight-tools', ...s.tail], env: s.env })),
        { USERPROFILE: temp, LOCALAPPDATA: temp, PATH: bin, FFMPEG: '', FFMPEG_EXE: '', PIL_PYTHON: '' }, temp)
    };
    lookupCases(pwshRunner, temp, 'pwsh');
  }
  pass('pwsh: the scripts parse, the preflight finds and misses tools (exit 2), strict hashcheck stops (exit 14), the doctor reads claims');
} else if (process.platform !== 'win32') console.log('SKIP pwsh runs: no PowerShell 7 on this machine');

// ---------------------------------------------------------------- Windows: the real thing against fake tools
if (process.platform !== 'win32') {
  console.log('SKIP Windows job_wrap, preflight, hand-off and doctor runs (they run in the standing checks on the PC)');
  console.log(`PASS PC jobs 1194 checks (${groups} groups)`);
  process.exit(0);
}

const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'pc1194 '));
console.log('Evidence: ' + temp);
const put = (p, text) => { fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, text); };
const crlf = s => s.replace(/\r?\n/g, '\r\n');
const sha = p => crypto.createHash('sha256').update(fs.readFileSync(p)).digest('hex');
const profile = path.join(temp, 'profile');
const vt = path.join(profile, 'Downloads', 'voidsworn_test');
fs.mkdirSync(vt, { recursive: true });
const tools = path.join(temp, 'fake tools', 'pc');
// The fake watchdog runs the step's command directly: tmo.bat <seconds> <exe> [args ...].
put(path.join(tools, 'tmo.bat'), crlf('@echo off\ncall %2 %3 %4 %5 %6\nexit /b %ERRORLEVEL%\n'));
fs.copyFileSync(path.join(PC, 'runner_common.ps1'), path.join(tools, 'runner_common.ps1'));
const hashes = path.join(temp, 'fake tools', 'hashes.txt');
put(path.join(tools, 'run_timeout.ps1'), 'exit 0\n');
for (const name of pinned) {
  const dest = path.join(tools, name);
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  if (!fs.existsSync(dest)) fs.copyFileSync(path.join(PC, name), dest);
}
put(hashes, pins.map(n => sha(path.join(tools, n)) + '  ' + n).join('\n') + '\n');
const step = path.join(temp, 'step.bat');
put(step, crlf('@echo off\nif not "%~2"=="" if "%~3"=="empty" type nul > "%~2"\nif not "%~2"=="" if not "%~3"=="empty" echo made> "%~2"\nexit /b %~1\n'));
const godot = path.join(temp, 'godot.exe');
put(godot, 'fake');
const env = extra => ({ ...process.env, USERPROFILE: profile, JW_TOOLS: tools, JW_HASHES: hashes, JW_NO_REFRESH: '1', JW_NO_JANITOR: '1', PC_GPU_ISSUE: '',
  GODOT_EXE: godot, JW: path.join(PC, 'job_wrap.bat'), STEP: step, ...extra });
// Real hash writer/reader and retention planner, with no network, processes or live tools.
{
  const probe = path.join(temp, 't5.ps1');
  put(probe, [
    "$ErrorActionPreference = 'Stop'",
    ". (Join-Path $env:PC 'lane_tools_refresh.ps1') -Build build -BackupLibrary",
    '$version = Split-Path -Parent $env:FIX_TOOLS',
    'Write-Hashes $version',
    'if (!(Test-Hashes $version)) { throw "complete manifest rejected" }',
    "$file = Join-Path $env:FIX_TOOLS 'relay_cleanup_manifest.ps1'",
    '[IO.File]::Move($file, $file + ".saved")',
    'try {',
    '  if (Test-Hashes $version) { throw "accepted missing helper" }',
    '  try { Write-Hashes $version; throw "wrote partial manifest" } catch { if ($_ -notlike "*tools copy has no*") { throw } }',
    '} finally { [IO.File]::Move($file + ".saved", $file) }',
    ". (Join-Path $env:PC 'janitor_relay2_retention.ps1')",
    "function Get-OriginRelayUrl { 'fixture' }",
    "function Invoke-BoundedMirrorGit {",
    "  $rows = foreach ($c in 'a','b','c','d','e') { ($c * 40) + [char]9 + 'refs/heads/relay-staging-' + ($c * 32) }",
    "  $rows += ('f' * 40) + [char]9 + 'refs/heads/relay-staging-manual'",
    '  @{ Code=0; Lines=@($rows -join [char]10) }',
    '}',
    'function Read-Relay2GitHubCommitTimes($mirror,$tips,$dry) {',
    '  if (!$dry -or $tips.Count -ne 5) { throw "unsafe staging selection" }',
    "  @{ ('a'*40)=1; ('b'*40)=$limit; ('c'*40)=1; ('d'*40)=1 }",
    '}',
    "$now = [datetime]::UtcNow; $limit = [DateTimeOffset]::new($now).AddDays(-$relay2KeepDays).ToUnixTimeSeconds()",
    "$drop = @(Get-Relay2StaleUploads $env:FIX_VT 'fixture' $now $true)",
    "if ($drop.Count -ne 1 -or $drop[0].Name -cne ('relay-staging-' + 'a'*32)) { throw 'wrong staging retention' }"
  ].join('\r\n'));
  put(path.join(vt, 'relay2_keep.txt'), 'relay-staging-' + 'c'.repeat(32));
  put(path.join(vt, 'queue', 'running', 'upload.bat'), 'relay-staging-' + 'd'.repeat(32));
  const result = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', probe],
    { encoding: 'utf8', windowsHide: true, env: env({ PC, FIX_TOOLS: tools, FIX_VT: vt }) });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  pass('Windows: missing nested pin stops refresh, retention excludes young, kept, active, unknown and manual uploads');
}

function job(name, body, extra = {}) {
  const out = path.join(temp, name);
  const bat = path.join(temp, name + '.bat');
  put(bat, crlf('@echo off\nsetlocal\n' + body + '\n'));
  const r = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', bat], { env: env({ OUT: out, ...extra }), encoding: 'utf8', windowsHide: true, timeout: 120000 });
  const st = fs.existsSync(path.join(out, 'status.txt')) ? read(path.join(out, 'status.txt')) : '';
  const done = fs.existsSync(path.join(out, 'done.txt')) ? read(path.join(out, 'done.txt')).trim() : '';
  return { code: r.status, text: (r.stdout || '') + (r.stderr || ''), st, done, out };
}

{
  // Windows PowerShell 5.1 by absolute path, with a PATH that holds nothing (no real python, py or ffmpeg is seen)
  const psExe = path.join(process.env.SystemRoot || 'C:\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
  const isolated = fs.mkdtempSync(path.join(fs.realpathSync.native(os.tmpdir()), 'pc1352-'));
  const emptyBin = path.join(isolated, 'empty_bin');
  fs.mkdirSync(emptyBin);
  lookupCases({
    batch: specs => runPsBatch(psExe, ['-NoProfile', '-ExecutionPolicy', 'Bypass'],
      specs.map(s => ({ script: path.join(PC, 'runner_common.ps1'), args: ['preflight-tools', ...s.tail], env: s.env })),
      { USERPROFILE: path.join(isolated, 'profile'), LOCALAPPDATA: isolated, PATH: emptyBin, FFMPEG: '', FFMPEG_EXE: '', PIL_PYTHON: '' }, isolated)
  }, isolated, 'Windows PowerShell 5.1');
}

// Issue 1352 (Astra pre-merge audit of PR 1806): one deadline for a probe, and paths that reach the job unchanged.
{
  const psExe = path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
  const base = fs.mkdtempSync(path.join(fs.realpathSync.native(os.tmpdir()), 'pc1352b-'));
  const emptyBin = path.join(base, 'empty_bin');
  fs.mkdirSync(emptyBin);
  const runPre = (name, tools, extra, bin, script = path.join(PC, 'runner_common.ps1')) => {
    const out = path.join(base, name);
    const started = Date.now();
    const r = spawnSync(psExe, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, 'preflight-tools', out, tools],
      { encoding: 'utf8', windowsHide: true, timeout: 120000, env: { ...process.env, USERPROFILE: path.join(base, 'profile'), LOCALAPPDATA: base, PATH: bin || emptyBin, FFMPEG: '', FFMPEG_EXE: '', PIL_PYTHON: '', ...extra } });
    const seconds = (Date.now() - started) / 1000;
    const txt = fs.existsSync(path.join(out, 'preflight.txt')) ? read(path.join(out, 'preflight.txt')) : '';
    return { code: r.status, seconds, txt, out, all: r.stdout + r.stderr + txt };
  };
  const stubDir = path.join(base, 'stubs');
  fs.mkdirSync(stubDir);
  const cmdFile = (dir, name, lines) => {
    const p = path.join(dir, name + '.cmd');
    fs.writeFileSync(p, ['@echo off', ...lines, ''].join('\r\n'));
    return p;
  };
  // Each child carries this run's marker. A second live lane must never reap our child or make the wrapper exit early.
  const marker = role => 'pc1352-' + path.basename(base) + '-' + role;
  const childQuery = role => "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*" + marker(role) + "*' }";
  const children = role => parseInt(spawnSync(psExe, ['-NoProfile', '-Command', '@(' + childQuery(role) + ').Count'], { encoding: 'utf8', windowsHide: true }).stdout.trim(), 10);
  const killChildren = role => spawnSync(psExe, ['-NoProfile', '-Command', childQuery(role) + ' | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }'], { windowsHide: true });
  const sleeper = role => '"' + psExe + '" -NoProfile -NonInteractive -Command "' +
    "Write-Output '" + marker(role) + "'; Start-Sleep -Seconds 45" + '"';
  const goodFfmpeg = cmdFile(stubDir, 'good_ffmpeg', ['echo ffmpeg version fake', 'exit /b 0']);
  // A wrapper that exits at once but leaves a child holding stdout open (the audit's 23.59 s stall). Without the shared
  // deadline the read waits for the sleeper; with it the probe is cut at the deadline and the child is stopped.
  const leaver = cmdFile(stubDir, 'leaver', ['start /b "" ' + sleeper('leaver'), 'exit /b 0']);
  // A wrapper that never exits.
  const hanger = cmdFile(stubDir, 'hanger', [sleeper('hanger') + ' > nul', 'exit /b 0']);
  const knob = { PC_RUNNER_TEST: '1', PC_TEST_PROBE_MS: '2000' };
  try {
    let r = runPre('leaver_ffmpeg', 'ffmpeg', { ...knob, FFMPEG_EXE: leaver });
    assert.equal(r.code, 2, r.all);
    assert(r.seconds < 25, 'a wrapper that leaves a child holding stdout is cut at the deadline, took ' + r.seconds + ' s\n' + r.all);
    assert(r.txt.includes(`skipped ffmpeg: ${leaver} (-version timed out)`) && r.txt.includes('MISSING ffmpeg: set FFMPEG_EXE or install it'), r.all);
    assert.equal(children('leaver'), 0, "the probe's child was stopped");
    r = runPre('hanger_ffmpeg', 'ffmpeg', { ...knob, FFMPEG_EXE: hanger });
    assert.equal(r.code, 2, r.all);
    assert(r.seconds < 25 && r.txt.includes(`skipped ffmpeg: ${hanger} (-version timed out)`), r.seconds + ' s\n' + r.all);
    assert.equal(children('hanger'), 0, 'a hung probe and its child were stopped');
    // Model a scheduler delay after both waits returned success. The wall deadline still wins.
    const delayed = path.join(base, 'delayed', 'runner_common.ps1');
    fs.mkdirSync(path.dirname(delayed));
    fs.copyFileSync(path.join(PC, 'capture_preflight.ps1'), path.join(path.dirname(delayed), 'capture_preflight.ps1'));
    const probe = read(path.join(PC, 'runner_common.ps1'));
    const beforeVerdict = '        if ($finished -and $clock.ElapsedMilliseconds -lt $capMs) {';
    assert(probe.includes(beforeVerdict));
    fs.writeFileSync(delayed, probe.replace(beforeVerdict, '        if ($finished) { Start-Sleep -Milliseconds 2200 }\n' + beforeVerdict));
    r = runPre('late_ffmpeg_version', 'ffmpeg', { ...knob, FFMPEG_EXE: goodFfmpeg }, emptyBin, delayed);
    assert.equal(r.code, 2, r.all);
    assert(r.txt.includes('(-version timed out)'), r.all);
    // a timed-out candidate moves on to the next one (ffmpeg on PATH)
    const onPath = path.join(base, 'path_bin');
    fs.mkdirSync(onPath);
    cmdFile(onPath, 'ffmpeg', ['echo ffmpeg version fake', 'exit /b 0']);
    r = runPre('leaver_then_path', 'ffmpeg', { ...knob, FFMPEG_EXE: leaver }, onPath);
    assert.equal(r.code, 0, r.all);
    assert(r.txt.includes('skipped ffmpeg:') && r.txt.includes(`found ffmpeg: ${path.join(onPath, 'ffmpeg.cmd')} (PATH)`), r.all);
    assert.equal(children('leaver'), 0, 'the child was stopped before the next candidate');
    // a Python that leaves a child holding stdout is skipped for pil and for the imageio_ffmpeg question
    r = runPre('leaver_python', 'ffmpeg pil', { ...knob, PIL_PYTHON: leaver });
    assert.equal(r.code, 2, r.all);
    assert(r.seconds < 40 && r.txt.includes('MISSING pil: set PIL_PYTHON or install it') && r.txt.includes('MISSING ffmpeg: set FFMPEG_EXE or install it'), r.seconds + ' s\n' + r.all);
    assert(r.txt.includes(`skipped pil: ${leaver} (import PIL timed out)`), r.all);
    assert.equal(children('leaver'), 0, 'every python probe child was stopped');
  } finally { killChildren('leaver'); killChildren('hanger'); }
  pass('Windows PowerShell 5.1: a probe has one deadline for exit and pipe reads, its children are stopped, and the next candidate is tried');

  // A valid path with accents (and characters outside any Western code page) reaches the job unchanged.
  const wide = path.join(base, 'caf\u00e9 \u4e2d\u6587');
  fs.mkdirSync(wide);
  const wideFfmpeg = cmdFile(wide, 'ffmpeg_wide', ['echo ffmpeg version wide', 'exit /b 0']);
  // What Python prints with PYTHONUTF8: UTF-8 bytes (type copies them untouched).
  fs.writeFileSync(path.join(wide, 'answer.txt'), wideFfmpeg + '\r\n', 'utf8');
  const widePy = cmdFile(wide, 'py_wide', ['if "%~2"=="import PIL" exit /b 0', 'if "%PYTHONUTF8%"=="1" type "%~dp0answer.txt"', 'exit /b 0']);
  let r = runPre('wide', 'ffmpeg pil', { PIL_PYTHON: widePy });
  assert.equal(r.code, 0, r.all);
  assert(r.txt.includes(`found pil: ${widePy} (PIL_PYTHON)`) && r.txt.includes(`found ffmpeg: ${wideFfmpeg} (imageio_ffmpeg via ${widePy})`), r.all);
  const toolsCmd = path.join(r.out, 'tools.cmd');
  const bytes = fs.readFileSync(toolsCmd);
  const cmdText = bytes.toString('utf8');
  assert(!(bytes[0] === 0xEF && bytes[1] === 0xBB), 'tools.cmd has no BOM');
  assert(cmdText.includes(`set "JW_FFMPEG=${wideFfmpeg}"`) && !cmdText.includes('?'), 'tools.cmd keeps every character: ' + cmdText);
  // Run the handed-off path the way job_wrap does: call tools.cmd, then run what it set.
  const handoff1352 = path.join(base, 'handoff.bat');
  fs.writeFileSync(handoff1352, ['@echo off', 'for /f "tokens=2 delims=:" %%a in (\'chcp\') do set "CP_BEFORE=%%a"', `call "${toolsCmd}"`, 'if not defined JW_FFMPEG exit /b 9',
    'call "%JW_FFMPEG%" -version', 'if errorlevel 1 exit /b 8', 'call "%JW_PIL%" -c "import PIL"', 'if errorlevel 1 exit /b 7',
    'for /f "tokens=2 delims=:" %%a in (\'chcp\') do set "CP_AFTER=%%a"', 'if not "%CP_BEFORE%"=="%CP_AFTER%" exit /b 6', 'if defined JW_CP exit /b 5', 'exit /b 0', ''].join('\r\n'));
  const h = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', handoff1352], { encoding: 'utf8', windowsHide: true, timeout: 60000 });
  assert.equal(h.status, 0, 'the handed-off path runs: ' + h.stdout + h.stderr);
  assert(h.stdout.includes('ffmpeg version wide'), h.stdout);
  // a percent sign in a path survives cmd (set prints the variable without expanding it again)
  const pct = path.join(base, 'p%q');
  fs.mkdirSync(pct);
  const pctFfmpeg = cmdFile(pct, 'ffmpeg_pct', ['echo ffmpeg version pct', 'exit /b 0']);
  r = runPre('pct', 'ffmpeg', { FFMPEG_EXE: pctFfmpeg });
  assert.equal(r.code, 0, r.all);
  const pctBat = path.join(base, 'pct.bat');
  fs.writeFileSync(pctBat, ['@echo off', `call "${path.join(r.out, 'tools.cmd')}"`, 'set JW_FFMPEG', ''].join('\r\n'));
  const pctRun = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', pctBat], { encoding: 'utf8', windowsHide: true, timeout: 60000 });
  assert(pctRun.stdout.includes('JW_FFMPEG=' + pctFfmpeg), 'a percent sign is kept: ' + pctRun.stdout + pctRun.stderr);
  // an ASCII-only hand-off is exactly what it was: no code page lines
  r = runPre('ascii', 'ffmpeg', { FFMPEG_EXE: goodFfmpeg });
  assert.equal(r.code, 0, r.all);
  assert.equal(fs.readFileSync(path.join(r.out, 'tools.cmd'), 'utf8'), `@echo off\r\nset "JW_FFMPEG=${goodFfmpeg}"\r\n`);
  pass('Windows PowerShell 5.1: a path with accents and CJK characters reaches tools.cmd unchanged and the handed-off ffmpeg and Python run');
}

const mixed = job('mixed', [
  'call "%JW%" init "%OUT%" "test1194" "godot"',
  'if errorlevel 1 exit /b %ERRORLEVEL%',
  'if not defined JW_GODOT (echo no godot path & exit /b 9)',
  'set "JW_STEP=one" & set "JW_EXPECT=%OUT%\\a.txt" & call "%JW%" run 10 "%STEP%" 0 "%OUT%\\a.txt"',
  'set "JW_STEP=two" & set "JW_OPTIONAL=1" & call "%JW%" run 10 "%STEP%" 5',
  'if defined JW_OPTIONAL (echo leak & exit /b 9)',
  'set "JW_STEP=three" & set "JW_CONTINUE=1" & call "%JW%" run 10 "%STEP%" 4',
  'set "JW_STEP=stale" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OUT%\\a.txt" & call "%JW%" run 10 "%STEP%" 0',
  'set "JW_STEP=missing" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OUT%\\not-made.txt" & call "%JW%" run 10 "%STEP%" 0',
  'set "JW_STEP=four" & set "JW_EXPECT=%OUT%\\empty.txt" & call "%JW%" run 10 "%STEP%" 0 "%OUT%\\empty.txt" empty',
  'set "JW_STEP=five" & call "%JW%" run 10 "%STEP%" 0 "%OUT%\\five.txt"',
  'call "%JW%" end',
  'exit /b %ERRORLEVEL%'].join('\n'), {
  JW_TOOLS: PC, JW_HASHES: '', JW_NO_JANITOR: '1', PC_RUNNER_TEST: '1',
  PC_TEST_TIMEOUT_LOG: path.join(temp, 'mixed-timeouts.txt'), TMO_REPO: '', TMO_OUT: '', TMO_LOG: ''
});
assert.equal(mixed.code, 1, mixed.text + mixed.st);
assert.equal(mixed.done, 'FAILED: three, stale, missing, four', mixed.st);
assert(/step one ok/.test(mixed.st) && /optional step two failed; the job goes on/.test(mixed.st), mixed.st);
for (const file of ['a.txt', 'not-made.txt', 'empty.txt']) {
  assert(mixed.text.includes(`missing, empty or stale output: ${path.join(mixed.out, file)}`), mixed.text);
}
assert(/skipped five: an earlier step failed/.test(mixed.st), mixed.st);
assert(!fs.existsSync(path.join(mixed.out, 'five.txt')), 'a skipped step never runs');
assert(/done FAILED: three, stale, missing, four\r?\nall done/.test(mixed.st), mixed.st);
pass('Windows: a required failure stops later steps, optional failure continues, stale, missing and empty outputs fail');

put(path.join(temp, 'clean', 'done.txt'), 'old');
const clean = job('clean', ['call "%JW%" init "%OUT%" "test1194" ""', 'if errorlevel 1 exit /b %ERRORLEVEL%',
  'set "JW_STEP=one" & call "%JW%" run 10 "%STEP%" 0', 'call "%JW%" end', 'exit /b %ERRORLEVEL%'].join('\n'));
assert.equal(clean.code, 0, clean.text + clean.st);
assert.equal(clean.done, 'PASS');
assert.equal(read(path.join(clean.out, 'done_previous.txt')), 'old', 'the older done.txt is kept');
assert(/done PASS\r?\nall done/.test(clean.st));
const nolabel = job('nolabel', ['call "%JW%" init "%OUT%" "" ""', 'exit /b %ERRORLEVEL%'].join('\n'));
assert.equal(nolabel.code, 1, nolabel.text + nolabel.st);
assert.equal(nolabel.done, 'FAILED: GPU label');
pass('Windows: a clean job ends PASS with exit 0; a job without a GPU label stops at init');

const missing = job('missing', ['call "%JW%" init "%OUT%" "test1194" "godot blender"', 'if errorlevel 1 exit /b %ERRORLEVEL%',
  'set "JW_STEP=clone" & call "%JW%" run 10 "%STEP%" 0 "%OUT%\\cloned.txt"', 'call "%JW%" end'].join('\n'), { BLENDER_EXE: path.join(temp, 'no_blender.exe') });
assert.equal(missing.code, 2, missing.text + missing.st);
assert.equal(missing.done, 'FAILED: preflight: missing tool');
assert(read(path.join(missing.out, 'preflight.txt')).includes('MISSING blender'));
assert(!fs.existsSync(path.join(missing.out, 'cloned.txt')), 'nothing runs after a failed preflight');
pass('Windows: a missing tool stops the job with exit 2 before its first step');

const partialHashes = path.join(temp, 'fake tools', 'partial.txt');
put(partialHashes, sha(path.join(tools, 'tmo.bat')) + '  tmo.bat\n');
const partialRun = job('partial', ['call "%JW%" init "%OUT%" "test1194" ""', 'exit /b %ERRORLEVEL%'].join('\n'), { JW_HASHES: partialHashes });
assert.equal(partialRun.code, 1, partialRun.text + partialRun.st);
assert.equal(partialRun.done, 'FAILED: tools hashcheck');
assert(partialRun.st.includes('leaves out: ' + pins.slice(1).join(', ')), partialRun.st);
// The look bench shape: init, then one marked call around every step; a failed bench inside it ends FAILED, exit 1.
const bench = job('bench', [
  'call "%JW%" init "%OUT%" "test1194" "godot"',
  'if errorlevel 1 exit /b %ERRORLEVEL%',
  'call :run_tools 9>"%OUT%\\.run-active"',
  'exit /b %ERRORLEVEL%',
  ':run_tools',
  'set "JW_STEP=checkout" & call "%JW%" run 10 "%STEP%" 0',
  'if errorlevel 1 goto finish',
  'call :bench',
  'if errorlevel 1 goto finish',
  'echo not reached> "%OUT%\\after_bench.txt"',
  ':finish',
  'del "%OUT%\\.run-active" > nul 2>&1',
  'if exist "%OUT%\\.run-active" echo held> "%OUT%\\held_at_end.txt"',
  'call "%JW%" end',
  'exit /b %ERRORLEVEL%',
  ':bench',
  'del "%OUT%\\.run-active" > nul 2>&1',
  'if exist "%OUT%\\.run-active" echo held> "%OUT%\\held_in_bench.txt"',
  'set "JW_STEP=capture" & set "JW_CONTINUE=1" & call "%JW%" run 10 "%STEP%" 3',
  'call "%JW%" fail "bench abc did not finish"',
  'exit /b 1'].join('\n'));
assert.equal(bench.code, 1, bench.text + bench.st);
assert(/^FAILED: .*bench abc did not finish/.test(bench.done), bench.done);
assert(fs.existsSync(path.join(bench.out, 'held_in_bench.txt')), 'the marker is held during the bench');
assert(fs.existsSync(path.join(bench.out, 'held_at_end.txt')), 'the marker is still held when job_wrap end runs');
assert(!fs.existsSync(path.join(bench.out, 'after_bench.txt')), 'nothing runs after a failed bench');
fs.unlinkSync(path.join(bench.out, '.run-active'));
pass('Windows: the look bench marker stays held through end, and a failed bench exits 1 (the watcher files it under failed)');

fs.appendFileSync(path.join(tools, 'relay_cleanup_manifest.ps1'), '# changed\r\n');
const nested = job('nested', ['call "%JW%" init "%OUT%" "test1194" ""', 'exit /b %ERRORLEVEL%'].join('\n'));
assert.equal(nested.code, 1, nested.text + nested.st);
assert.match(nested.st, /STOPPED: .*relay_cleanup_manifest\.ps1/);
fs.copyFileSync(path.join(PC, 'relay_cleanup_manifest.ps1'), path.join(tools, 'relay_cleanup_manifest.ps1'));
fs.appendFileSync(path.join(tools, 'tmo.bat'), 'rem changed\r\n');
const tampered = job('tampered', ['call "%JW%" init "%OUT%" "test1194" ""', 'exit /b %ERRORLEVEL%'].join('\n'));
assert.equal(tampered.code, 1, tampered.text + tampered.st);
assert.equal(tampered.done, 'FAILED: tools hashcheck');
assert(tampered.st.includes('STOPPED: the watchdog or slot files differ'), tampered.st);
pass('Windows: a changed watchdog file stops the job before any step');

// tmo.bat hands a step to tools_live\<version>\pc\run_timeout.ps1 unless the caller is a test.
const version = 'abcdef123456';
put(path.join(vt, 'tools_live', 'current.txt'), version + '\r\n');
const marker = path.join(temp, 'handoff.txt');
put(path.join(vt, 'tools_live', version, 'pc', 'run_timeout.ps1'), `Set-Content -LiteralPath '${marker}' -Value $env:TMO_ARGS\nexit 7\n`);
// Read this fixture's current.txt, not the prepared tools version of the job that launched the test.
const handoffEnv = { ...process.env, USERPROFILE: profile, PC_PREPARED_TOOLS_VERSION: '', TMO_OWN_COPY: '', PC_RUNNER_TEST: '' };
const handoff = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', 'call', path.join(PC, 'tmo.bat'), '5', 'fake.exe', '--x'],
  { env: handoffEnv, encoding: 'utf8', windowsHide: true, timeout: 60000 });
assert.equal(handoff.status, 7, handoff.stdout + handoff.stderr);
assert(read(marker).includes('5 fake.exe --x'), 'the arguments reach the canonical watchdog');
const staleProof = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', 'call', path.join(PC, 'tmo.bat'), '5', 'fake.exe', '--proof'],
  { env: { ...handoffEnv, TMO_GODOT_PROOF: '1' },
    encoding: 'utf8', windowsHide: true, timeout: 60000 });
assert.equal(staleProof.status, 125, staleProof.stdout + staleProof.stderr);
assert(staleProof.stdout.includes('watchdog does not support Godot proof settings'), staleProof.stdout);
assert(read(marker).includes('5 fake.exe --x'), 'a stale watchdog does not attempt the required proof');
// Fail closed: a copy of tmo.bat with its own (marker) watchdog must never run it once tools_live exists.
const local = path.join(temp, 'local pc');
fs.mkdirSync(local, { recursive: true });
fs.copyFileSync(path.join(PC, 'tmo.bat'), path.join(local, 'tmo.bat'));
const localMarker = path.join(temp, 'local.txt');
put(path.join(local, 'run_timeout.ps1'), `Set-Content -LiteralPath '${localMarker}' -Value ran\nexit 0\n`);
const runLocal = () => spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', 'call', path.join(local, 'tmo.bat'), '5', 'fake.exe'],
  { env: handoffEnv, encoding: 'utf8', windowsHide: true, timeout: 60000 });
put(path.join(vt, 'tools_live', 'current.txt'), '');
let broken = runLocal();
assert.equal(broken.status, 125, broken.stdout + broken.stderr);
put(path.join(vt, 'tools_live', 'current.txt'), 'fedcba654321\r\n');
broken = runLocal();
assert.equal(broken.status, 125, broken.stdout + broken.stderr);
assert(!fs.existsSync(localMarker), 'the local watchdog never ran');
put(path.join(vt, 'tools_live', 'current.txt'), version + '\r\n');
pass('Windows: a checkout tmo.bat hands its step to tools_live, and a blank pointer or missing target stops it (exit 125)');

// The doctor reads fake claims and changes none of them.
const live = { token: 't1', issue: 'issue-1194 test', pid: process.pid, mode: 'shared', weight: 1, started: new Date(Date.now() - 600000).toISOString(),
  startTime: '1', exe: 'node', child: { pid: 999999, startTime: '2', exe: 'godot_v4.7.2-stable_win64_console' } };
put(path.join(vt, 'gpu_slot_1'), JSON.stringify(live) + '\n');
put(path.join(vt, 'gpu_slot_2'), '{broken');
put(path.join(vt, 'gpu_solo'), '');
put(path.join(vt, 'gpu_go.txt'), 'GPU cleared');
const before = fs.readdirSync(vt).map(n => [n, fs.statSync(path.join(vt, n)).isFile() ? sha(path.join(vt, n)) : 'dir']);
const doc = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(PC, 'pc_doctor.ps1'), '-SampleSeconds', '1', '-Root', vt],
  { encoding: 'utf8', windowsHide: true, timeout: 120000 });
assert.equal(doc.status, 0, doc.stdout + doc.stderr);
assert(/gpu_slot_1: issue-1194 test, shared weight 1, age 10 min/.test(doc.stdout), doc.stdout);
assert(/watchdog: PID \d+ REUSED by node/.test(doc.stdout) && /GPU child: PID 999999 GONE/.test(doc.stdout), doc.stdout);
assert(/gpu_slot_2: CORRUPT/.test(doc.stdout) && /gpu_solo: free/.test(doc.stdout) && /Claims held: 1/.test(doc.stdout), doc.stdout);
const after = fs.readdirSync(vt).filter(n => n !== 'pc_doctor.txt').map(n => [n, fs.statSync(path.join(vt, n)).isFile() ? sha(path.join(vt, n)) : 'dir']);
assert.deepEqual(after, before, 'the doctor changed nothing but its report');
assert(fs.existsSync(path.join(vt, 'pc_doctor.txt')));
pass('Windows: the doctor shows owner, age and health, flags a damaged slot and changes nothing');

// Issue 3376 (Artoo on PR 3381): clips_3303_stitch.ps1 fails cleanly if the target MP4 is held open/locked on Windows,
// removes the temp encode, preserves the existing MP4 bytes, and never reports CLIP OK or STITCH OK.
{
  const stitchRoot = path.join(temp, 'stitch3303');
  const stitchSha = '1111111111111111111111111111111111111111';
  const s8 = stitchSha.slice(0, 8);
  const runDir = path.join(stitchRoot, 'runs', 'clips3303_' + s8);
  const clipDir = path.join(runDir, 'moments', 'c3303_chorus_death_clip__c170');
  const outDir = path.join(stitchRoot, 'clips_' + s8);
  const binDir = path.join(stitchRoot, 'bin');
  fs.mkdirSync(clipDir, { recursive: true });
  fs.mkdirSync(outDir, { recursive: true });
  fs.mkdirSync(binDir, { recursive: true });
  for (let i = 0; i < 3; i++) put(path.join(clipDir, `f00${i}.png`), 'png');
  put(path.join(runDir, 'DONE.txt'), s8 + ' \r\n');
  put(path.join(runDir, 'commit.txt'), stitchSha + '\r\n');
  const momentsPath = path.join(stitchRoot, 'moments.json');
  put(momentsPath, JSON.stringify({ cameras: [170], rows: [{ id: 'c3303_chorus_death_clip', windows: [['impact', 0, 3]] }] }));
  const fakeFfmpeg = path.join(binDir, 'ffmpeg.cmd');
  put(fakeFfmpeg, [
    '@echo off',
    'set "LAST="',
    'set "ISNULL=0"',
    ':loop',
    'if "%~1"=="" goto done',
    'if "%~1"=="null" set "ISNULL=1"',
    'set "LAST=%~1"',
    'shift',
    'goto loop',
    ':done',
    'if "%ISNULL%"=="1" (echo frame=    3 fps=30 1>&2 & exit /b 0)',
    'powershell.exe -NoProfile -Command "[IO.File]::WriteAllText($env:LAST, (\'N\' * 2048), [Text.Encoding]::ASCII)"',
    'exit /b 0',
  ].join('\r\n') + '\r\n');
  const targetMp4 = path.join(outDir, `3303_chorus_death_cam170_${s8}.mp4`);
  const sentinel = 'OLD-LOCKED-MP4-' + 'X'.repeat(1200);
  put(targetMp4, sentinel);
  const stitchPs = path.join(PC, 'jobs', 'clips_3303_stitch.ps1');
  const driverPs = path.join(stitchRoot, 'lock_driver.ps1');
  put(driverPs, [
    '$fs = [IO.File]::Open($env:LOCK_MP4, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)',
    'try {',
    '  & $env:STITCH_PS -Home3303 $env:STITCH_HOME -RunDir $env:STITCH_RUN -MomentsFile $env:STITCH_MOMENTS -Sha $env:STITCH_SHA -Ffmpeg $env:STITCH_FFMPEG',
    '  $code = $LASTEXITCODE',
    '} finally {',
    '  $fs.Dispose()',
    '}',
    'exit $code',
  ].join('\r\n') + '\r\n');
  const sysRoot = process.env.SystemRoot || 'C:\\Windows';
  const locked = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', driverPs], {
    env: {
      ...process.env,
      PATH: `${sysRoot}\\System32;${sysRoot}\\System32\\WindowsPowerShell\\v1.0`,
      LOCK_MP4: targetMp4,
      STITCH_PS: stitchPs,
      STITCH_HOME: stitchRoot,
      STITCH_RUN: runDir,
      STITCH_MOMENTS: momentsPath,
      STITCH_SHA: stitchSha,
      STITCH_FFMPEG: fakeFfmpeg,
    },
    encoding: 'utf8',
    windowsHide: true,
    timeout: 60000,
  });
  const outTxt = (locked.stdout || '') + (locked.stderr || '');
  assert.equal(locked.status, 5, outTxt);
  assert(/CLIP FAILED c3303_chorus_death_clip__c170 : could not replace/.test(outTxt), outTxt);
  assert(!/CLIP OK/.test(outTxt) && !/STITCH OK/.test(outTxt), outTxt);
  assert.equal(read(targetMp4), sentinel, 'locked target MP4 must be preserved unchanged');
  const leftovers = fs.readdirSync(outDir).filter(f => f.startsWith('.tmp_'));
  assert.deepEqual(leftovers, [], 'failed move must clean up temp mp4');
  pass('Windows: clips_3303_stitch.ps1 fails cleanly on a locked target MP4, cleans temp files, and preserves the old file');
}

console.log(`PASS PC jobs 1194 checks (${groups} groups)`);
