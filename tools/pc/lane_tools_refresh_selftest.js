'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { removeTestDir, onTestChildError, killTestChild } = require('../../contrib/opus/tools/test_teardown');

function installQueueHelper(dir) {
  fs.mkdirSync(path.join(dir, 'jobs'), { recursive: true });
  for (const name of ['runner_common.ps1', 'facts.json', 'jobs/opus_job_head.ps1', 'gpu_queue.js', 'gpu_slots.js']) {
    fs.copyFileSync(path.join(__dirname, name), path.join(dir, name));
  }
}

function runWatcher(profile, root, file, extraEnv) {
  // The GPU fixture mocks Node only. Keep PowerShell's disk probe above the janitor
  // threshold too, including when recovery installs the full set of pinned tools.
  const temp = path.join(profile, 'temp');
  fs.mkdirSync(temp, { recursive: true });
  const result = require('node:child_process').spawnSync(process.env.ComSpec || 'cmd.exe',
    ['/d', '/c', 'call', path.resolve(root, file)], {
      cwd: root, encoding: 'utf8', windowsHide: true, timeout: 60000,
      env: { ...process.env, ...require('../../contrib/opus/tools/gpu_test_fixture').fixtureEnv(root), ...extraEnv,
        USERPROFILE: profile, PC_RUNNER_TEST: '1', PC_TEST_SPACE_FREE_MB: '512000',
        TEMP: temp, TMP: temp, PC_RUN_TEMP: temp },
    });
  const artifacts = fs.readdirSync(root, { recursive: true }).filter(name =>
    /^janitor(?:\.lock|_.*\.txt)$/i.test(path.basename(name)));
  assert.deepEqual(artifacts, [], 'watcher fixture must never start the disk janitor');
  return result;
}

// The PC checks .ps1 files out with CRLF; read them as LF so the patterns hold on both.
const script = fs.readFileSync(path.join(__dirname, 'lane_tools_refresh.ps1'), 'utf8').replace(/\r\n/g, '\n');

assert.doesNotMatch(script, /\/(?:mir|purge|mov|move)\b/i, 'robocopy must keep destination files');
assert.doesNotMatch(script, /\bStop-Process\b/i, 'refresh leaves processes alone');
assert.deepEqual(script.match(/^.*\[IO\.File\]::Delete.*$/gmi), [
  '        try { [IO.File]::Delete($tempFile); break }',
  '    foreach ($tempFile in $temps) { [IO.File]::Delete($tempFile) }',
  '    if ($temp) { [IO.File]::Delete($temp) }'
]);
const saveStamp = script.slice(script.indexOf('function Save-LaneStamp'), script.indexOf('function Write-BackupReceipt'));
assert.deepEqual(saveStamp.match(/^ +\$temp = .*$/gm).map(line => line.trim()), [
  '$temp = $null',
  '$temp = Join-Path $backupRoot "rotating_stamp_$([guid]::NewGuid().ToString(\'N\')).tmp"'
], 'stamp cleanup only touches the new staging file');
assert.match(script, /\$stdin = \[IO\.Path\]::GetTempFileName\(\)/);
assert.match(script, /foreach \(\$tempFile in @\(\$stdin, \$stdout, \$stderr\)\) \{\n +while \(\$true\) \{\n +try \{ \[IO\.File\]::Delete\(\$tempFile\)/);
assert.match(script, /\$jobName = 'backup-git-' \+ \[guid\]::NewGuid\(\)/);
for (const ext of ['out', 'err']) {
  assert(script.includes('$std' + ext + ' = Join-Path ([IO.Path]::GetTempPath()) "$jobName.' + ext + '"'));
}
assert.match(script, /function Invoke-BackupGit\([^\n]*\[int\]\$TimeoutSeconds = 120\)/);
assert.match(script, /--full-history [^\n]* -TimeoutSeconds 600/);
assert.match(script, /\$path = \[IO\.Path\]::GetTempFileName\(\)\n +\$temps\.Add\(\$path\)/, 'only private LF temp files enter cleanup');
// Issue 1194 rotations stay guarded. Issue 2340 adds only the exact failed stage and an empty backup.
const removes = [...script.matchAll(/Remove-Item\b[^\n]*/g)];
const fnOf = index => (script.slice(0, index).match(/^function ([\w-]+)/gm) || []).pop();
assert.deepEqual(removes.map(m => fnOf(m.index)).sort(), ['function Remove-FailedLaneSwap', 'function Remove-OldBackups', 'function Remove-OldLiveVersions']);
assert.deepEqual([...script.matchAll(/\[IO\.Directory\]::Delete\([^\n]*\)/g)].map(m => m[0]), ['[IO.Directory]::Delete($Backup)']);
const backups = script.slice(script.indexOf('function Remove-OldBackups'), script.indexOf('function Copy-Tools'));
assert.match(backups, /if \(\$all\.Count -le \$keepBackups\) \{ return \}/, 'keep the newest backups');
assert.match(backups, /Test-KeptElsewhere[\s\S]*?if \(\$unique\) \{[\s\S]*?continue[\s\S]*?Remove-Item/, 'an old backup with a unique file is kept');
const versions = script.slice(script.indexOf('function Remove-OldLiveVersions'), script.indexOf('function Get-FileKeys'));
assert.match(versions, /if \(\$null -eq \$commands\) \{[^\n]*return \}/, 'unknown processes keep every version');
assert.match(versions, /TotalHours -lt 24\) \{ continue \}/, 'a version replaced within a day stays');
assert.match(versions, /IndexOf\(\$old\.FullName[\s\S]*?continue[\s\S]*?Remove-Item/, 'a version a running process names stays');
assert.match(versions, /if \(\$old\.Name -eq \$Current\) \{ continue \}/, 'the current version stays');
// Nov 30 2026: archived .bat and .cmd files are made CRLF before the snapshot is saved, under a new snapshot key.
assert.match(script, /ExtractToDirectory\(\$archive, \$export\)\n(?:\s*#[^\n]*\n)?    foreach \(\$bat in @\(Get-ChildItem -LiteralPath \$export -Recurse -File \| Where-Object \{ \$_\.Extension -in @\('\.bat', '\.cmd'\) \}\)\)/, 'lane .bat files are CRLF');
assert.doesNotMatch(script, /-LiteralPath[^\n]*-Include/, 'PowerShell 5.1 ignores -Include with -LiteralPath');
assert.match(script, /\$snapshot = Join-Path \$sourceRoot "\$tree-crlf2"/, 'an old LF snapshot is never reused');
assert.doesNotMatch(script, /three dated backups/, 'a fourth backup no longer stops the refresh');
assert.match(script, /'work217', 'build', 'tools_live'\)\]/, 'build and tools_live are refreshable');
const builds = /\[ValidateSet\(([^\n]+)\)\]/.exec(script)[1];
const seats = /^\$seat = @\{([^\n]+)\}/m.exec(script)[1];
for (const [build, board] of [['build_f', 'board_e'], ['build_g', 'board_f'], ['build_h', 'board_g'], ['build_i', 'board_h'], ['build_j', 'board_i'], ['build_k', 'board_j'], ['build_l', 'board_k'], ['build_m', 'board_l']]) {
  assert(builds.includes(`'${build}'`), `${build} is refreshable`);
  assert(seats.includes(`${build} = '${board}'`), `refresh checks the checkout lock in ${board}`);
}
assert.match(script, /if \(\$seat -eq 'build'\) \{[\s\S]*?queue\\running[\s\S]*?throw "refused: a queue job is still running/, 'build refuses while a queue job runs');
const live = script.slice(script.indexOf('function Install-LiveTools'), script.indexOf('\ntry {\n'));
assert.match(live, /Test-ToolsMatch \$staged \$snapshot \$sourceFiles[\s\S]*?Write-Hashes \$staged[\s\S]*?\[IO\.Directory\]::Move\(\$staged, \$target\)/, 'tools_live installs a verified, hashed copy in one move');
assert.match(live, /Switch-LivePointer \(Join-Path \$liveRoot 'current\.txt'\) \$version/, 'current.txt flips through Switch-LivePointer');
// Issue 1180 (Nov 20 install): PowerShell passes $null to a .NET string parameter as "", which File.Replace rejects, so a
// second install (current.txt already there) threw. The backup argument must be a real null.
assert.doesNotMatch(script, /::Replace\([^)\n]*\$null\)/, 'File.Replace never gets $null as its backup path');
assert.match(script, /\[IO\.File\]::Replace\(\$temp, \$Pointer, \[NullString\]::Value\)/, 'current.txt flips in one rename with no backup');
assert.match(live, /\[IO\.Directory\]::Move\(\$target, \$aside\)/, 'an incomplete version is set aside, not deleted');
assert.doesNotMatch(live, /Copy-Tools \$liveTools|Move\(\$liveTools/, 'tools_live never edits a version in place');
assert.match(script, /fetch origin\/main[^\n]+--depth=1/, 'fetch main into a shallow source');
assert.match(script, /\$state\.status -eq 'running'\) \{[\s\S]*?throw "refused: job still running/, 'refuse a running job');
const idle = script.match(/function Assert-IdleLane[\s\S]*?\n\}/)[0];
assert.match(idle, /\$null -ne \$commands[\s\S]*?\$state.status = 'failed'[\s\S]*?::Replace[\s\S]*?cleared stale running record/, 'a running record with no live process is cleared immediately');
assert.doesNotMatch(idle, /TotalHours|LastWriteTime/, 'job recovery does not wait for record age');
assert.match(script, /work217\b[\s\S]*?Join-Path \$run\.FullName 'out\\status\.json'/, 'check workhorse run status');
assert.match(script, /runner_backups/);
assert.match(script, /yyyyMMdd_HHmmss/);

const steps = [
  /^  Assert-IdleLane$/m,
  /^    try \{ \$holders = @\(Get-LaneToolsHolders \$liveTools\) \}$/m,
  /^    Copy-Tools \$liveTools \$staged /m,
  /^    Copy-Tools \$snapshot \$staged /m,
  /^    Assert-IdleLane$/m,
  /^    Move-LaneTools \$liveTools \$original$/m,
  /^      Move-LaneTools \$staged \$liveTools$/m,
  /^      Write-Step "installed origin\/main \$commit"$/m,
  /^      Write-ToolsVersion \$commit$/m,
  /^        Move-LaneTools \$original \$liveTools$/m,
];
let remaining = script;
for (const step of steps) {
  const match = step.exec(remaining);
  assert.ok(match, `missing or out-of-order refresh step ${step}`);
  remaining = remaining.slice(match.index + match[0].length);
}
assert.doesNotMatch(script, /Copy-Tools \$snapshot \$liveTools\b/, 'stage the overlay before touching live tools');
assert.match(script, /robocopy\.exe[^\n]+\/E[^\n]+\n\s+if \(\$LASTEXITCODE -lt 0 -or \$LASTEXITCODE -ge 8\) \{ throw/);
assert.match(script, /Write-Step \$message[^\n]+\n  if \(\$restoreFailed\) \{ exit 2 \}[^\n]*\n  exit 1/);

// Live: run the pointer switch itself in PowerShell, first with no current.txt (move), then over an existing one (replace).
{
  const os = require('node:os');
  const { spawnSync } = require('node:child_process');
  const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
  if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).error) {
    if (process.env.CI) throw new Error(`${shell} is required in CI for the current.txt switch fixture`);
    console.log(`SKIP current.txt switch fixture: no ${shell} here (CI runs it)`);
  } else {
    const fn = /^function Switch-LivePointer[\s\S]*?^\}$/m.exec(script);
    assert.ok(fn, 'Switch-LivePointer is defined');
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'live-pointer-'));
    try {
      const pointer = path.join(dir, 'current.txt');
      const flip = version => {
        const r = spawnSync(shell, ['-NoProfile', '-Command', `${fn[0]}\nWrite-Output (Switch-LivePointer $env:FIX_POINTER $env:FIX_VERSION)`],
          { encoding: 'utf8', env: { ...process.env, FIX_POINTER: pointer, FIX_VERSION: version }, timeout: 60000 });
        assert.equal(r.status, 0, r.stdout + r.stderr);
        return r.stdout.trim();
      };
      assert.equal(flip('aaaaaaaaaaaa'), '', 'first install: no previous version');
      assert.equal(fs.readFileSync(pointer, 'utf8'), 'aaaaaaaaaaaa\r\n');
      assert.equal(flip('bbbbbbbbbbbb'), 'aaaaaaaaaaaa', 'second install replaces an existing current.txt');
      assert.equal(fs.readFileSync(pointer, 'utf8'), 'bbbbbbbbbbbb\r\n');
      assert.equal(flip('bbbbbbbbbbbb'), 'bbbbbbbbbbbb', 'same version: unchanged');
      assert.deepEqual(fs.readdirSync(dir), ['current.txt'], 'no .tmp or backup file is left behind');
    } finally { removeTestDir(dir); }
  }
}

// Issue 1186 (Artoo on PR 1334): the refresh takes every arm's slot lock, even for a slot that does not exist yet, so a
// first launch of a fresh arm during a paused refresh is refused before it starts.
assert.match(script, /if \(\$seat -eq 'work217'\) \{ \$checkoutLock = @\(Lock-WorkhorseSlots /, 'the work217 refresh holds every slot lock');
async function checkFirstLaunchSlot() {
  const os = require('node:os');
  const { spawn, spawnSync } = require('node:child_process');
  const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
  if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).error) {
    if (process.env.CI) throw new Error(`${shell} is required in CI for the first-launch slot fixture`);
    console.log(`SKIP first-launch slot fixture: no ${shell} here (CI runs it)`);
  } else {
    const fn = /^function Lock-WorkhorseSlots[\s\S]*?^\}$/m.exec(script);
    assert.ok(fn, 'Lock-WorkhorseSlots is defined');
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'slot-refresh-'));
    const workRoot = path.join(dir, 'work217');
    const ready = path.join(dir, 'ready'), release = path.join(dir, 'release'), done = path.join(dir, 'done');
    const sleep = ms => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
    const until = (test, ms) => { const end = Date.now() + ms; while (!test() && Date.now() < end) sleep(50); return test(); };
    // A file the refresh writes is only ready once its whole text is there: existence alone can catch a file that is
    // created but not yet flushed (the #2150 flake on the ready file), so wait on the text, never a fixed sleep.
    const readText = file => { try { return fs.readFileSync(file, 'utf8'); } catch { return null; } };
    const launch = () => spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(__dirname, 'work_issue.ps1'),
      'run', '687', 'deepseek', 'dryrun', path.join(workRoot, 'slot_deepseek', 'repo')], { encoding: 'utf8', timeout: 60000 });
    let refresh;
    try {
      assert.ok(!fs.existsSync(workRoot), 'the slot folder does not exist when the refresh starts');
      // Each signal is written to a temp name and renamed into place, so a reader that sees it sees the whole text.
      refresh = spawn(shell, ['-NoProfile', '-Command', `${fn[0]}\n$h = @(Lock-WorkhorseSlots $env:FIX_ROOT)\n` +
        `$tmp = $env:FIX_READY + '.tmp'\n[IO.File]::WriteAllText($tmp, [string]$h.Count)\n[IO.File]::Move($tmp, $env:FIX_READY)\n` +
        `$end = [DateTime]::UtcNow.AddSeconds(60); while (-not (Test-Path -LiteralPath $env:FIX_RELEASE) -and [DateTime]::UtcNow -lt $end) { Start-Sleep -Milliseconds 50 }\n` +
        `foreach ($x in $h) { $x.Dispose() }\n$tmp = $env:FIX_DONE + '.tmp'\n[IO.File]::WriteAllText($tmp, 'released')\n[IO.File]::Move($tmp, $env:FIX_DONE)`], { env: { ...process.env, FIX_ROOT: workRoot, FIX_READY: ready, FIX_RELEASE: release, FIX_DONE: done }, stdio: 'ignore' });
      onTestChildError(refresh);
      assert.ok(until(() => readText(ready) !== null, 30000), 'paused refresh never took the slot locks');
      assert.ok(until(() => (readText(ready) || '').length > 0, 30000), 'paused refresh wrote no slot count');
      assert.equal(readText(ready), '14', 'seven arms, live and dry run');
      const first = launch();
      assert.equal(first.status, 14, first.stdout + first.stderr);
      assert.match(first.stdout, /workhorse slot busy/, 'a first launch during the refresh is refused');
      fs.writeFileSync(release, 'go');
      assert.ok(until(() => readText(done) === 'released', 30000), 'paused refresh did not release its locks');
      if (process.platform !== 'win32') {
        // Off Windows there is no cmd to start, so a free slot gets past the lock and stops at the batch launch.
        const after = launch();
        assert.doesNotMatch(after.stdout, /workhorse slot busy/, 'the slot is free once the refresh ends: ' + after.stdout);
      }
    } finally {
      fs.writeFileSync(release, 'go');
      // The fixture exits on its own after releasing the locks. Windows can return EPERM if killed as it exits.
      if (refresh && !until(() => readText(done) === 'released', 5000)) {
        await killTestChild(refresh);
      }
      removeTestDir(dir);
    }
  }
}

// Issue 1739: a lane refresh writes that lane's own runner hashes from the copy it just installed (and when the tools
// already match), through runner_common.ps1 hashwrite, and the Codex runner reads the lane's file before the shared one.
{
  const fnText = script.slice(script.indexOf('function Write-RunnerHashes'), script.indexOf('function Copy-Tools'));
  assert.match(fnText, /if \(\$seat -notlike 'board\*' -and \$seat -ne 'work217'\) \{ return \}/, 'only runner lanes get runner hashes');
  assert.match(fnText, /runner_common\.ps1'\) hashwrite \$runnerDir \$hashFile/, 'hashwrite owns the file list');
  assert.match(fnText, /Join-Path \$root "\$Build\\runner_hashes\.txt"/, 'one hash file per lane folder');
  assert.match(script, /Write-Step "tools already match origin\/main \$commit"\n\s+Write-ToolsVersion \$commit\n\s+Write-RunnerHashes\n\s+exit 0/, 'matching tools still get a version stamp and fresh hashes');
  const install = script.indexOf('    Write-Step "installed origin/main $commit"');
  const after = script.indexOf('  Write-RunnerHashes\n  if ($NoRotate)');
  assert.ok(install > 0 && after > install, 'hashes are written after the install');
  const bat = fs.readFileSync(path.join(__dirname, 'codex_issue.bat'), 'utf8').replace(/\r\n/g, '\n');
  assert.match(bat, /set "HASHF=%ROOT%\\work217\\runner_hashes\.txt"\n(?:rem [^\n]*\n)?if exist "%ROOT%\\%LANEDIR%\\runner_hashes\.txt" set "HASHF=%ROOT%\\%LANEDIR%\\runner_hashes\.txt"\n/, 'the Codex lane reads its own hashes');
  assert.ok(bat.indexOf('if exist "%ROOT%\\%LANEDIR%\\runner_hashes.txt"') < bat.indexOf('%COMMON% hashcheck "%O%" "%TPC%" "%HASHF%"'), 'lane hashes are chosen before the check');
}

{
  // Live: the function writes hashes that hashcheck then accepts for the installed copy, for lane D.
  const os = require('node:os');
  const { spawnSync } = require('node:child_process');
  const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
  if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).error) {
    if (process.env.CI) throw new Error(`${shell} is required in CI for the runner hash fixture`);
    console.log(`SKIP runner hash fixture: no ${shell} here (CI runs it)`);
  } else {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lane-hashes-'));
    try {
      const pcDir = path.join(dir, 'build_e', 'tools', 'pc');
      fs.mkdirSync(pcDir, { recursive: true });
      for (const name of fs.readdirSync(__dirname)) {
        const from = path.join(__dirname, name);
        if (fs.statSync(from).isFile()) fs.copyFileSync(from, path.join(pcDir, name));
      }
      const fnText = /^function Write-RunnerHashes[\s\S]*?^\}$/m.exec(script)[0];
      const out = path.join(dir, 'out');
      fs.mkdirSync(out);
      const r = spawnSync(shell, ['-NoProfile', '-Command', `function Write-Step($m) { Write-Host $m }\n$seat = 'board_d'; $Build = 'build_e'\n` +
        `$root = $env:FIX_ROOT; $liveTools = Join-Path $root 'build_e/tools'\n${fnText}\nWrite-RunnerHashes\n` +
        `& (Get-Process -Id $PID).Path -NoProfile -File (Join-Path $liveTools 'pc/runner_common.ps1') hashcheck $env:FIX_OUT (Join-Path $liveTools 'pc') (Join-Path $root 'build_e/runner_hashes.txt')`],
        { encoding: 'utf8', env: { ...process.env, FIX_ROOT: dir, FIX_OUT: out, POWERSHELL_TELEMETRY_OPTOUT: '1' } });
      assert.equal(r.status, 0, r.stdout + r.stderr);
      assert.match(r.stdout, /wrote runner hashes of the installed tools to /, r.stdout + r.stderr);
      const hashes = fs.readFileSync(path.join(dir, 'build_e', 'runner_hashes.txt'), 'utf8');
      assert.match(hashes, /^[0-9a-f]{64}  codex_issue\.bat$/m, 'the lane hash file names codex_issue.bat');
      const result = fs.existsSync(path.join(out, 'result.txt')) ? fs.readFileSync(path.join(out, 'result.txt'), 'utf8') : '';
      assert.doesNotMatch(result, /differ|WARNING/, 'hashcheck accepts the freshly hashed copy: ' + result);
      fs.appendFileSync(path.join(pcDir, 'codex_issue.bat'), 'rem drift\r\n');
      const drift = spawnSync(shell, ['-NoProfile', '-File', path.join(pcDir, 'runner_common.ps1'), 'hashcheck', out, pcDir, path.join(dir, 'build_e', 'runner_hashes.txt')],
        { encoding: 'utf8', env: { ...process.env, POWERSHELL_TELEMETRY_OPTOUT: '1' } });
      assert.match(fs.readFileSync(path.join(out, 'result.txt'), 'utf8'), /codex_issue\.bat/, 'a later edit is still reported: ' + drift.stdout);
    } finally { removeTestDir(dir); }
  }
}

// Live (Artoo on PR 2423): the CRLF pass changes only .bat and .cmd files. On Windows this runs in powershell.exe 5.1,
// where -Include with -LiteralPath was ignored and every file, PNGs too, was rewritten.
{
  const os = require('node:os');
  const crypto = require('node:crypto');
  const { spawnSync } = require('node:child_process');
  const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
  if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).error) {
    if (process.env.CI) throw new Error(`${shell} is required in CI for the CRLF pass fixture`);
    console.log(`SKIP CRLF pass fixture: no ${shell} here (CI runs it)`);
  } else {
    const loop = /^    foreach \(\$bat in @\(Get-ChildItem -LiteralPath \$export[\s\S]*?^    \}$/m.exec(script);
    assert.ok(loop, 'the CRLF pass is one foreach block');
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'crlf-pass-'));
    try {
      const sha = f => crypto.createHash('sha256').update(fs.readFileSync(path.join(dir, f))).digest('hex');
      fs.mkdirSync(path.join(dir, 'pc'));
      fs.writeFileSync(path.join(dir, 'pc', 'job.bat'), '@echo off\ngoto :x\n:x\nexit /b 0\n');
      fs.writeFileSync(path.join(dir, 'pc', 'mixed.cmd'), 'a\r\nb\nc\r\n');
      const png = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x0a, 0x00, 0x0a, 0xff, 0x0d, 0x0a, 0x0a]);
      fs.writeFileSync(path.join(dir, 'pc', 'hull.png'), png);
      fs.writeFileSync(path.join(dir, 'pc', 'note.ps1'), 'a\nb\n');
      fs.writeFileSync(path.join(dir, 'pc', 'job.BAT.txt'), 'x\ny\n');
      const before = ['pc/hull.png', 'pc/note.ps1', 'pc/job.BAT.txt'].map(sha);
      const r = spawnSync(shell, ['-NoProfile', '-Command', `$export = $env:FIX_DIR\n${loop[0]}`],
        { encoding: 'utf8', env: { ...process.env, FIX_DIR: dir }, timeout: 60000 });
      assert.equal(r.status, 0, r.stdout + r.stderr);
      assert.equal(fs.readFileSync(path.join(dir, 'pc', 'job.bat'), 'latin1'), '@echo off\r\ngoto :x\r\n:x\r\nexit /b 0\r\n', 'an LF bat becomes CRLF');
      assert.equal(fs.readFileSync(path.join(dir, 'pc', 'mixed.cmd'), 'latin1'), 'a\r\nb\r\nc\r\n', 'a mixed cmd becomes CRLF');
      assert.deepEqual(['pc/hull.png', 'pc/note.ps1', 'pc/job.BAT.txt'].map(sha), before, 'PNG and non-bat files keep their bytes');
    } finally { removeTestDir(dir); }
  }
}

// Refs #2340. Run the real refresh flow in a private profile. Stub the process table, remote fetch, robocopy and
// filesystem move faults, so PowerShell in CI can exercise the same refusal and recovery without the game or network.
{
  const os = require('node:os');
  const { spawnSync } = require('node:child_process');
  const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
  if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).error) {
    if (process.env.CI) throw new Error(`${shell} is required in CI for the refresh swap fixture`);
    console.log(`SKIP swap fixture: no ${shell} here (CI runs it)`);
  } else {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lane swap-'));
    const fixture = path.join(dir, 'refresh.ps1');
    const commit = 'a'.repeat(40), nextCommit = 'b'.repeat(40), tree = 'c'.repeat(40);
    const stubs = `
function Get-CimInstance {
  [CmdletBinding()] param([string]$ClassName)
  if ($ClassName -ne 'Win32_Process') { throw 'unexpected process query' }
  if ($env:FIX_CASE -eq 'no-table') { throw 'fixture: process table unavailable' }
  $script:lookups++
  [pscustomobject]@{ ProcessId=900; Name='sibling.exe'; CommandLine="cmd /c $liveTools-old/pc/test.bat"; ExecutablePath="$liveTools-old/app.exe" }
  if ($env:FIX_CASE -eq 'busy' -or ($env:FIX_CASE -in @('backup', 'activate') -and $script:lookups -gt 1)) {
    $start = [DateTime]::Parse('2026-11-30T18:13:00Z').ToUniversalTime()
    [pscustomobject]@{ ProcessId=901; Name='cmd.exe'; CreationDate=$start; CommandLine=('cmd /c "' + $liveTools.ToUpperInvariant() + '/pc/watcher.bat"'); ExecutablePath='cmd.exe' }
    [pscustomobject]@{ ProcessId=902; Name='runner.exe'; CreationDate=$start; CommandLine='runner.exe'; ExecutablePath="$liveTools/pc/runner.exe" }
  }
}
function Invoke-SourceGit([string]$Step, [string[]]$Arguments) {
  if ($env:FIX_CASE -eq 'recover') { throw 'recovery must not contact Git' }
  switch ($Step) {
    'fetch origin/main' { return }
    'resolve origin/main' { return $env:FIX_COMMIT }
    'resolve tools tree' { return $env:FIX_TREE }
    default { throw "unexpected git step: $Step" }
  }
}
function Copy-Tools([string]$From, [string]$To, [string]$Step) {
  foreach ($file in Get-ToolFiles $From) {
    $target = Join-Path $To $file.FullName.Substring($From.Length + 1)
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
    [IO.File]::Copy($file.FullName, $target, $true)
    if ($env:FIX_CASE -eq 'codex-copy-interrupted') { [Environment]::Exit(99) }
  }
  if ($env:FIX_CASE -eq 'codex-corrupt-stage') {
    [IO.File]::WriteAllText((Join-Path $To 'pc/runner_common.ps1'), 'corrupt stage')
  }
}
function Move-LaneTools([string]$From, [string]$To) {
  if ($env:FIX_CASE -eq 'backup' -and $From -eq $liveTools) { throw 'fixture: backup move denied' }
  if ($env:FIX_CASE -in @('activate', 'restore') -and $From -eq $staged) { throw 'fixture: activation move denied' }
  if ($env:FIX_CASE -eq 'restore' -and $From -eq $original) { throw 'fixture: restore move denied' }
  [IO.Directory]::Move($From, $To)
  if ($env:FIX_CASE -eq 'codex-swap-interrupted' -and $From -eq $liveTools) { [Environment]::Exit(99) }
}
`;
    const write = (file, data) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, data); };
    const read = file => fs.readFileSync(file, 'utf8');
    const run = (scenario, profile, sha = commit, build = 'build', rotate = false) => spawnSync(shell,
      ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', fixture, '-Build', build, ...(rotate ? [] : ['-NoRotate'])],
      { encoding: 'utf8', timeout: 60000, env: { ...process.env, USERPROFILE: profile, PC_RUNNER_TEST: '1',
        PC_GPU_MODE: 'none', FIX_CASE: scenario, FIX_COMMIT: sha, FIX_TREE: tree } });
    try {
      assert.match(script, /^\$lock = \$null$/m, 'fixture overrides functions before the refresh body');
      fs.copyFileSync(path.join(__dirname, 'run_timeout.ps1'), path.join(dir, 'run_timeout.ps1'));
      write(fixture, script.replace(/^\$lock = \$null$/m, () => stubs + '\n$lock = $null'));
      for (const scenario of ['busy', 'no-table', 'backup', 'activate', 'restore', 'install']) {
        const profile = path.join(dir, scenario);
        const root = path.join(profile, 'Downloads', 'voidsworn_test');
        const source = path.join(root, 'lane_tools_source');
        const backups = path.join(root, 'runner_backups');
        const tool = path.join('pc', 'tmo.bat');
        const active = path.join(root, 'build', 'tools', tool);
        const stamp = path.join(root, 'build', 'tools_version.txt');
        const oldStage = path.join(source, 'build-stage-older', 'keep.txt');
        const oldBackup = path.join(backups, 'build_20000101_000000', 'keep.txt');
        write(active, 'old tool');
        const preflightFailure = ['busy', 'no-table'].includes(scenario);
        if (!preflightFailure) {
          write(path.join(source, 'main.git', 'sentinel'), 'no fetch needed');
          write(path.join(source, tree + '-crlf2', tool), 'new tool');
          write(oldStage, 'old stage');
          write(oldBackup, 'old backup');
        }
        if (scenario !== 'install') write(stamp, 'previous version\r\n');
        let output;
        if (process.platform === 'win32' && ['activate', 'restore'].includes(scenario)) {
          const watcher = fs.readFileSync(path.join(__dirname, 'watcher.bat'), 'utf8').replace(/\r\n/g, '\n');
          // Drive the production watcher through the real refresh body with the move failures injected above.
          write(path.join(root, 'watcher.bat'), watcher.replace(/(?<=^:idle_wait\n)timeout \/t 5 \/nobreak >nul$/m,
            'if exist queue\\done\\proof.bat exit /b 0\npowershell -NoProfile -Command "Start-Sleep -Milliseconds 100"')
            .replace(/^:tools_delay$/m, ':tools_delay\necho fixture entered 300-second backoff\nexit /b 0').replace(/\n/g, '\r\n'));
          installQueueHelper(root); // Retain the root fallback even when the build tools cannot be restored.
          installQueueHelper(path.dirname(active));
          write(path.join(root, 'gpu_go.txt'), 'GPU cleared\r\n');
          write(path.join(root, 'queue', 'proof.bat'), 'rem PC_GPU_QUEUE=staged\r\nset "OJ_SLOTS=0"\r\n@exit /b 0\r\n');
          write(path.join(root, 'lane_tools_refresh.ps1'), "param($Build)\nif ($Build -ne 'build') { exit 0 }\n& $env:FIX_REFRESH -Build build -NoRotate\nexit $LASTEXITCODE\n");
          const watched = runWatcher(profile, root, 'watcher.bat',
            { FIX_CASE: scenario, FIX_COMMIT: commit, FIX_TREE: tree, FIX_REFRESH: fixture });
          assert.equal(watched.status, 0, watched.error || watched.stdout + watched.stderr);
          output = read(path.join(root, 'queue', 'logs', 'tools_refresh.txt'));
          if (scenario === 'restore') {
            assert.match(watched.stdout, /Queue held: build tools refresh could not leave usable tools/);
            assert.match(watched.stdout, /fixture entered 300-second backoff/);
            assert.ok(fs.existsSync(path.join(root, 'queue', 'proof.bat')), 'job stays queued if the restore failed');
            const jobLog = read(path.join(root, 'queue', 'logs', 'proof.bat.log'));
            assert.match(jobLog, /Not started: build tools restore failed/);
            assert.doesNotMatch(jobLog, /started, build tools=|finished, exit/);
          } else {
            assert.ok(fs.existsSync(path.join(root, 'queue', 'done', 'proof.bat')), 'job runs when the previous tools were restored');
          }
        } else {
          const result = run(scenario, profile);
          output = result.stdout + result.stderr;
          assert.equal(result.status, scenario === 'install' ? 0 : scenario === 'restore' ? 2 : 1, `${scenario}: ${output || result.error || 'no child output'}`);
        }
        assert.doesNotMatch(output, /sibling\.exe/, output);
        if (['busy', 'backup', 'activate'].includes(scenario)) {
          assert.match(output, /FAILED: .+pid=901 name=cmd\.exe start=2026-11-30T18:13:00.+command=cmd \/c ".+watcher\.bat".+pid=902 name=runner\.exe start=2026-11-30T18:13:00.+command=runner\.exe/, output);
        }
        if (preflightFailure) {
          assert.match(output, scenario === 'busy' ? /FAILED: tools folder is in use/ :
            /FAILED: cannot check process paths under .+process table unavailable/, output);
          assert.ok(!fs.existsSync(source) && !fs.existsSync(backups), 'failed preflight leaves no source or backup folder');
          assert.equal(read(active), 'old tool');
          assert.equal(read(stamp), 'previous version\r\n');
          continue;
        }
        assert.equal(read(oldStage), 'old stage');
        assert.equal(read(oldBackup), 'old backup');
        assert.deepEqual(fs.readdirSync(source).filter(n => n.startsWith('build-stage-')), ['build-stage-older']);
        const newBackups = fs.readdirSync(backups).filter(n => n !== 'build_20000101_000000');
        if (scenario === 'install') {
          assert.match(output, /installed origin\/main/, output);
          assert.equal(read(active), 'new tool');
          assert.equal(newBackups.length, 1);
          assert.equal(read(path.join(backups, newBackups[0], 'tools', tool)), 'old tool');
          assert.equal(read(stamp), commit + '\r\n');
          const match = run('match', profile, nextCommit);
          assert.equal(match.status, 0, match.stdout + match.stderr);
          assert.match(match.stdout, /tools already match origin\/main/);
          assert.equal(read(stamp), nextCommit + '\r\n');
          assert.deepEqual(fs.readdirSync(backups).sort(), ['build_20000101_000000', ...newBackups].sort());
        } else if (scenario === 'restore') {
          assert.match(output, /restore failed, old tools kept at .+tools folder holders: none found/, output);
          assert.equal(newBackups.length, 1, 'a backup that still holds the old tools is not empty');
          assert.equal(read(path.join(backups, newBackups[0], 'tools', tool)), 'old tool');
          assert.ok(!fs.existsSync(active));
        } else {
          assert.match(output, /move denied \(tools folder holders:/, output);
          assert.deepEqual(newBackups, [], 'the empty backup made this run is removed');
          assert.equal(read(active), 'old tool', 'failure leaves the original live tools in place');
        }
        if (scenario !== 'install') assert.equal(read(stamp), 'previous version\r\n');
        if (scenario === 'restore') {
          const { createHash } = require('node:crypto');
          const version = 'd'.repeat(12);
          const live = path.join(root, 'tools_live', version);
          const names = require('./facts.json').tools.hashed.map(name => name.replaceAll('\\', '/'));
          write(path.join(root, 'tools_live', 'current.txt'), version + '\n');
          const manifest = names.map(name => {
            const content = /^tmo\.bat$|^run_timeout\.ps1$/.test(name) ? name : fs.readFileSync(path.join(__dirname, name));
            write(path.join(live, 'pc', name), content);
            return createHash('sha256').update(content).digest('hex') + '  ' + name.replaceAll('/', '\\');
          }).join('\n');
          write(path.join(live, 'hashes.txt'), manifest);
          write(path.join(live, tool), 'damaged');
          const refused = run('recover', profile);
          assert.equal(refused.status, 1, refused.stdout + refused.stderr);
          assert.match(refused.stdout, /does not match its hashes.txt/);
          assert.ok(!fs.existsSync(active));
          write(path.join(live, tool), 'tmo.bat');
          if (process.platform === 'win32') {
            // Resume the same held queue on its next pass, without waiting five minutes in the fixture.
            const resumed = runWatcher(profile, root, 'watcher.bat', { FIX_CASE: 'recover', FIX_REFRESH: fixture });
            assert.equal(resumed.status, 0, resumed.stdout + resumed.stderr);
            assert.match(read(path.join(root, 'queue', 'logs', 'tools_refresh.txt')), /reinstalled build\/tools from verified tools_live/);
            assert.ok(fs.existsSync(path.join(root, 'queue', 'done', 'proof.bat')), 'the same held job ran after automatic repair');
            assert.match(read(path.join(root, 'queue', 'logs', 'proof.bat.log')), /Not started:[\s\S]*started, build tools=tools_live\//);
          } else {
            const recovered = run('recover', profile);
            assert.equal(recovered.status, 0, recovered.stdout + recovered.stderr);
            assert.match(recovered.stdout, /reinstalled build\/tools from verified tools_live/);
          }
          assert.equal(read(active), 'tmo.bat');
          assert.equal(read(stamp), `tools_live/${version}\r\n`);
          assert.equal(read(path.join(backups, newBackups[0], 'tools', tool)), 'old tool');
          assert.equal(read(oldStage), 'old stage');
        }
      }

      // Refs #3773. Two actual swaps with old backups already eligible, first with rotation disabled.
      {
        const profile = path.join(dir, 'rotation');
        const root = path.join(profile, 'Downloads', 'voidsworn_test');
        const source = path.join(root, 'lane_tools_source');
        const mirror = path.join(root, 'repo-mirror.git');
        const backup = n => path.join(root, 'runner_backups', 'build_2000010' + n + '_000000');
        const active = path.join(root, 'build/tools/pc/tmo.bat');
        const historic = Buffer.from('echo historic\r\n');
        write(active, 'old');
        write(path.join(source, 'main.git/sentinel'), 'fixture');
        write(path.join(source, tree + '-crlf2/pc/tmo.bat'), 'new');
        const oldFile = path.join(backup(1), 'tools/pc/tmo.bat');
        write(oldFile, historic);
        const unknown = path.join(backup(2), 'tools/unknown');
        write(unknown, 'unique');
        write(path.join(backup(2), 'tools/wrong-path'), 'echo historic\n');
        for (const n of [3, 4, 5]) write(path.join(backup(n), 'tools/pc/tmo.bat'), 'new');
        const seed = path.join(profile, 'seed');
        const git = (...args) => {
          const result = spawnSync('git', ['-c', 'core.autocrlf=false', '-c', 'user.name=Fixture',
            '-c', 'user.email=fixture@example.invalid', ...args], { cwd: root, encoding: 'utf8', windowsHide: true });
          assert.equal(result.status, 0, result.stderr);
        };
        git('init', '-q', '-b', 'main', seed);
        write(path.join(seed, 'tools/pc/tmo.bat'), 'echo historic\n');
        git('-C', seed, 'add', '.');
        git('-C', seed, 'commit', '-qm', 'main tools');
        git('clone', '--mirror', seed, mirror);
        git('--git-dir=' + mirror, 'hash-object', '-w', '--no-filters', unknown);
        const first = run('install', profile);
        assert.equal(first.status, 0, first.stdout + first.stderr);
        assert.match(first.stdout, /kept old backups: -NoRotate/);
        for (const n of [1, 2, 3, 4, 5]) assert(fs.existsSync(backup(n)), first.stdout);
        assert.deepEqual(fs.readFileSync(oldFile), historic);
        // Give the first swap a distinct timestamp even when both fixture installs run in the same second.
        const backups = path.dirname(backup(1));
        const firstSwap = fs.readdirSync(backups).find(name => !name.startsWith('build_200001'));
        fs.renameSync(path.join(backups, firstSwap), backup(6));
        write(active, 'another version');
        const second = run('install', profile, nextCommit, 'build', true);
        assert.equal(second.status, 0, second.stdout + second.stderr);
        assert.match(second.stdout, /rotated out backup build_20000101_000000 .*1 by mirror blob/, second.stdout);
        assert.match(second.stdout, /backup timing build_20000101_000000: hashing [\d.,]+ s, read-back [\d.,]+ s, delete [\d.,]+ s/);
        assert.match(second.stdout, /kept backup build_20000102_000000.*2 files found nowhere else/);
        for (const n of [1, 3, 4]) assert(!fs.existsSync(backup(n)), second.stdout);
        assert(fs.existsSync(backup(5)), 'the newest three include both swaps and backup 5');
        assert.equal(read(unknown), 'unique');
        const journal = path.join(backups, 'rotated_backups.jsonl');
        const records = read(journal).trim().split('\n').map(line => JSON.parse(line));
        assert.equal(records.length, 3);
        const file = records.find(r => r.backup === path.basename(backup(1))).files[0];
        assert.equal(file.proof, 'mirror');
        assert.equal(file.repoPath, 'tools/pc/tmo.bat');
        assert.equal(file.transform, 'lf_to_crlf');
        // The next eligible backup must survive if the journal cannot be opened for append.
        fs.renameSync(journal, journal + '.saved');
        fs.mkdirSync(journal);
        write(oldFile, historic);
        const secondSwap = fs.readdirSync(backups).find(name => /^build_\d{8}_\d{6}$/.test(name) && !name.startsWith('build_200001'));
        fs.renameSync(path.join(backups, secondSwap), backup(7));
        write(active, 'third version');
        const third = run('install', profile, nextCommit, 'build', true);
        assert.equal(third.status, 0, third.stdout + third.stderr);
        assert.match(third.stdout, /kept backup build_20000101_000000.*rotated_backups\.jsonl/, third.stdout);
        assert.deepEqual(fs.readFileSync(oldFile), historic);
        console.log('PASS #3773: -NoRotate, same-path mirror proof, CRLF receipt and failed receipt hold');
      }

      // Refs #2832. Exercise both production entry points in an isolated lane. The fixture's only helper modes
      // write the legacy runner hashes or throw at startup before any real job runs.
      const profile = path.join(dir, 'codex');
      const root = path.join(profile, 'Downloads', 'voidsworn_test');
      const lane = path.join(root, 'build_g');
      const active = path.join(lane, 'tools');
      const old = path.join(lane, 'tools.previous');
      const repo = path.join(root, 'board_f', 'repo');
      const source = path.join(root, 'lane_tools_source', tree + '-crlf2');
      const version = tree.slice(0, 12);
      const stamp = path.join(active, 'tools_version.json');
      const request = path.join(root, 'queue', 'REFRESH_CODEX_build_g.bat');
      const runnerPs = path.join('pc', 'codex_issue.ps1');
      const common = path.join('pc', 'runner_common.ps1');
      const runnerBat = path.join('pc', 'codex_issue.bat');
      const removedInMain = path.join('pc', 'retired-helper.ps1');
      const writeSource = (f, content) => write(path.join(source, f), content);
      const refresh = scenario => run(scenario, profile, commit, 'build_g');
      const launch = (early = '') => spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(active, runnerPs),
        'run', '2832', repo], { encoding: 'utf8', timeout: 30000,
        env: { ...process.env, USERPROFILE: profile, PC_RUNNER_TEST: '', CODEX_TEST_ROOT: '', FIX_EARLY: early, FIX_REPO: repo } });
      write(path.join(root, 'lane_tools_source', 'main.git', 'sentinel'), 'no fetch needed');
      writeSource(runnerPs, read(path.join(__dirname, runnerPs.slice(3))));
      writeSource(common, `if ($args[0] -eq 'hashwrite') {
  [IO.File]::WriteAllText($args[2], 'fixture legacy manifest')
  exit 0
}
if (-not $env:FIX_EARLY) { throw 'fixture cleanup-library exception' }
function Start-RunnerTiming { if ($env:FIX_EARLY -eq 'timing') { throw 'fixture timing exception' } }
function Stop-RunnerTiming { }
function Wait-PcDiskBeforeCheckout {
  $probe = [IO.File]::Open(($env:FIX_REPO + '.checkout.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
  $probe.Dispose()
  throw 'fixture disk exception with checkout guard available'
}
`);
      writeSource(runnerBat, 'new runner');
      write(path.join(active, runnerBat), 'old runner');
      write(path.join(active, common), 'old common');
      write(path.join(active, removedInMain), 'only in old tools');
      const assertOld = directory => {
        assert.equal(read(path.join(directory, runnerBat)), 'old runner');
        assert.equal(read(path.join(directory, common)), 'old common');
        assert.equal(read(path.join(directory, removedInMain)), 'only in old tools');
        assert.ok(!fs.existsSync(path.join(directory, 'tools_version.json')));
      };
      const copyInterrupted = refresh('codex-copy-interrupted');
      assert.equal(copyInterrupted.status, 99, copyInterrupted.stdout + copyInterrupted.stderr);
      assertOld(active);
      const corruptStage = refresh('codex-corrupt-stage');
      assert.equal(corruptStage.status, 1, corruptStage.stdout + corruptStage.stderr);
      assert.match(corruptStage.stdout, /staged Codex tools failed verification/);
      assertOld(active);
      const interruptedSwap = refresh('codex-swap-interrupted');
      assert.equal(interruptedSwap.status, 99, interruptedSwap.stdout + interruptedSwap.stderr);
      assertOld(old);
      const recovered = refresh('recover');
      assert.equal(recovered.status, 1, recovered.stdout + recovered.stderr);
      assert.match(recovered.stdout, /restored Codex lane tools after an interrupted swap/);
      assertOld(active);
      assert.ok(!fs.existsSync(old));

      const installed = refresh('codex-install');
      assert.equal(installed.status, 0, installed.stdout + installed.stderr);
      assert.equal(JSON.parse(read(stamp)).version, version);
      assert.equal(read(path.join(active, runnerBat)), 'new runner');
      assert.ok(!fs.existsSync(path.join(active, removedInMain)), 'a removed main file is not carried forward');
      const unchanged = refresh('codex-install');
      assert.equal(unchanged.status, 0, unchanged.stdout + unchanged.stderr);
      assert.match(unchanged.stdout, /Codex lane tools already match/);
      const early = launch();
      assert.equal(early.status, 14, early.stdout + early.stderr);
      assert.match(early.stdout, /loading runner_common\.ps1: fixture cleanup-library exception/);
      assert.doesNotMatch(early.stdout, /checkout lock/);
      for (const [scenario, diagnostic] of [['timing', /starting runner timing: fixture timing exception/],
        ['disk', /checking launch disk space: fixture disk exception with checkout guard available/]]) {
        const failure = launch(scenario);
        assert.equal(failure.status, 14, failure.stdout + failure.stderr);
        assert.match(failure.stdout, diagnostic);
        assert.doesNotMatch(failure.stdout, /checkout lock/);
      }
      assert.ok(!fs.existsSync(request), 'an early exception in a matching copy is not a refresh request');
      if (process.platform === 'win32') {
        const busy = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command',
          `$lock = [IO.File]::Open(($env:FIX_REPO + '.checkout.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
try {
  & $env:FIX_REFRESH -Build build_g -NoRotate
  if ($LASTEXITCODE -ne 1) { exit 123 }
  & $env:FIX_RUNNER run 2832 $env:FIX_REPO
  exit $LASTEXITCODE
} finally { $lock.Dispose() }`],
          { encoding: 'utf8', timeout: 30000, env: { ...process.env, USERPROFILE: profile, PC_RUNNER_TEST: '',
            FIX_REPO: repo, FIX_REFRESH: fixture, FIX_RUNNER: path.join(active, runnerPs) } });
        assert.equal(busy.status, 14, busy.stdout + busy.stderr);
        assert.match(busy.stdout, /refused: Codex checkout lock is busy/);
        assert.match(busy.stdout, /cannot take the Codex checkout lock \(lane busy\)/);
        assert.doesNotMatch(busy.stdout, /fixture cleanup-library exception|queued tools refresh/);
      }

      write(path.join(active, common), 'old common');
      fs.unlinkSync(path.join(active, runnerBat));
      write(path.join(active, removedInMain), 'only in old tools');
      const mixed = launch();
      assert.equal(mixed.status, 14, mixed.stdout + mixed.stderr);
      assert.match(mixed.stdout, /checking the lane tools version: tools differ from tools_live/);
      assert.match(mixed.stdout, /codex_issue\.bat \(missing\)/);
      assert.match(mixed.stdout, /runner_common\.ps1 \(changed\)/);
      assert.match(mixed.stdout, /retired-helper\.ps1 \(unexpected\)/);
      assert.doesNotMatch(mixed.stdout, /checkout lock|fixture cleanup-library exception/);
      assert.match(mixed.stdout, /queued tools refresh for build_g/);
      const queued = read(request);
      assert.match(queued, /call "%TL%\\tmo\.bat" 300 .+lane_tools_refresh\.ps1.+-Build build_g -WithToolsLive -NoRotate/);
      assert.equal(launch().status, 14);
      assert.deepEqual(fs.readdirSync(path.dirname(request)), [path.basename(request)], 'repeated refusal leaves one request');
      assert.equal(read(request), queued);
      if (process.platform === 'win32') {
        const canonical = path.join(root, 'tools_live', version, 'pc', 'lane_tools_refresh.ps1');
        const receipt = path.join(root, 'refresh-receipt');
        write(path.join(path.dirname(canonical), 'tmo.bat'), '@echo off\r\nshift\r\nshift\r\n' +
          'powershell.exe %1 %2 %3 %4 %5 %6 %7 %8 %9\r\nexit /b %ERRORLEVEL%\r\n');
        write(canonical, 'param($Build,[switch]$WithToolsLive,[switch]$NoRotate)\n' +
          '[IO.File]::WriteAllText($env:FIX_RECEIPT, "$Build $WithToolsLive $NoRotate")\nexit 0\n');
        const watched = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', 'call', path.basename(request)],
          { cwd: path.dirname(request), encoding: 'utf8', timeout: 30000, env: { ...process.env, USERPROFILE: profile,
            PC_PREPARED_TOOLS_VERSION: version, FIX_RECEIPT: receipt } });
        assert.equal(watched.status, 0, watched.stdout + watched.stderr);
        assert.equal(read(receipt), 'build_g True True');
        // Issue 2832 live gap: watcher_1120 does not set PC_PREPARED_TOOLS_VERSION; the request reads current.txt.
        fs.unlinkSync(receipt);
        write(path.join(root, 'tools_live', 'current.txt'), version + '\r\n');
        const oldWatcher = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', 'call', path.basename(request)],
          { cwd: path.dirname(request), encoding: 'utf8', timeout: 30000, env: { ...process.env, USERPROFILE: profile,
            PC_PREPARED_TOOLS_VERSION: '', FIX_RECEIPT: receipt } });
        assert.equal(oldWatcher.status, 0, oldWatcher.stdout + oldWatcher.stderr);
        assert.equal(read(receipt), 'build_g True True');
        // A version that is not a tools_live id is refused before any path is built from it.
        fs.unlinkSync(receipt);
        write(path.join(root, 'tools_live', 'current.txt'), 'x" & echo INJECTED & "\r\n');
        const badVersion = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', 'call', path.basename(request)],
          { cwd: path.dirname(request), encoding: 'utf8', timeout: 30000, env: { ...process.env, USERPROFILE: profile,
            PC_PREPARED_TOOLS_VERSION: '', FIX_RECEIPT: receipt } });
        assert.equal(badVersion.status, 2, badVersion.stdout + badVersion.stderr);
        assert.match(badVersion.stdout, /invalid or missing tools_live version/);
        assert.ok(!fs.existsSync(receipt));
        assert.doesNotMatch(badVersion.stdout, /INJECTED/);
      }
      console.log('PASS: Codex lane refresh verifies the whole staged tree, keeps the old copy on interruption, and reports mixed files before loading helpers');
    } finally { removeTestDir(dir); }
  }
}

// Refs #2340. The batch contract runs everywhere. On Windows run the actual watchers in a private PC root.
{
  const os = require('node:os');
  const { spawnSync } = require('node:child_process');
  const bats = ['watcher.bat', 'watcher_b.bat'];
  const watcher = name => fs.readFileSync(path.join(__dirname, name), 'utf8').replace(/\r\n/g, '\n');
  for (const name of bats) {
    const source = watcher(name);
    assert.ok(source.indexOf('exit /b 1\n:root_watcher') < source.indexOf('watcher.lock'));
    assert.match(source, /if \/i "%~dp0"=="%WATCH_ROOT%\\" goto root_watcher\necho Start the PC root copy at [^\n]+\nexit \/b 1\n:root_watcher\ncd \/d/);
  }
  const main = watcher(bats[0]);
  assert.match(main, /:tools_blocked\n[\s\S]*?set "TOOLS_WAIT_TICKS=60"\n:tools_delay\ncall :cycle_status[\s\S]*?timeout \/t 5 \/nobreak/);
  assert.match(main, /:dispatch\n[\s\S]*?Start-Process[^\n]+\$env:GPU_NODE[^\n]+\$p.WaitForExit/);
  const queueWorker = fs.readFileSync(path.join(__dirname, 'gpu_queue.js'), 'utf8');
  assert.match(queueWorker, /operate\('queue-start'[\s\S]*?started, build tools=[\s\S]*?launch\(running/,
    'the detached worker claims the batch and logs both tools versions before launch');
  if (process.platform === 'win32') {
    const cmd = process.env.ComSpec || 'cmd.exe';
    if (spawnSync(cmd, ['/d', '/c', 'exit 0']).error) {
      if (process.env.CI) throw new Error('cmd.exe is required in Windows CI for the watcher fixture');
      console.log('SKIP watcher fixture: cannot start cmd.exe here');
    } else {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'watcher selftest-'));
      const put = (file, data) => {
        fs.mkdirSync(path.dirname(file), { recursive: true });
        fs.writeFileSync(file, data.replace(/\r?\n/g, '\r\n'));
      };
      const launch = (profile, root, file) => runWatcher(profile, root, file, {
        PATH: root + ';' + path.dirname(process.execPath) + ';' + process.env.PATH, TOOLS_COMMIT: 'inherited', TLV: 'inherited',
      });
      try {
        const profile = path.join(dir, 'profile');
        const root = path.join(profile, 'Downloads', 'voidsworn_test');
        for (const location of ['build/tools/pc', 'build_j/tools/deep/pc', 'tools_live/aaaa/pc']) {
          for (const name of bats) {
            const candidate = path.join(root, location, name);
            put(candidate, watcher(name));
            const result = launch(profile, root, candidate);
            assert.equal(result.status, 1, result.stdout + result.stderr);
            assert.equal(result.stdout.trim(), 'Start the PC root copy at "' + path.join(root, name) + '".');
            for (const queue of ['queue', 'queue_b']) assert.ok(!fs.existsSync(path.join(root, location, queue)));
          }
        }
        for (const hasVersions of [true, false]) {
          const profile = path.join(dir, String(hasVersions));
          const root = path.join(profile, 'Downloads', 'voidsworn_test');
          const commit = 'c'.repeat(40), prior = 'a'.repeat(12), current = 'b'.repeat(12);
          // The real watcher runs until closed. In the fixture only, make its idle wait exit the loop.
          assert.match(main, /^timeout \/t 5 \/nobreak >nul$/m);
          put(path.join(root, 'watcher.bat'), main.replace(/(?<=^:idle_wait\n)timeout \/t 5 \/nobreak >nul$/m, 'if exist queue\\done\\proof.bat exit /b 0\n' +
            'powershell -NoProfile -Command "Start-Sleep -Milliseconds 100"'));
          put(path.join(root, 'gpu_go.txt'), 'GPU cleared\n');
          put(path.join(root, 'queue', 'proof.bat'), '@echo off\nrem PC_GPU_QUEUE=staged\nset "OJ_SLOTS=0"\necho fixture job output\nexit /b 0\n');
          put(path.join(root, 'build', 'tools', 'pc', 'tmo.bat'), '@exit /b 0\n');
          installQueueHelper(hasVersions ? path.join(root, 'tools_live', current, 'pc') : path.join(root, 'build', 'tools', 'pc'));
          if (hasVersions) {
            put(path.join(root, 'tools_live', 'current.txt'), prior + '\n');
            put(path.join(root, 'tools_live', prior, 'pc', 'lane_tools_refresh.ps1'),
              "param([string]$Build,[switch]$WithToolsLive,[string]$PreparedToolsFile)\n" +
              "if ($Build -ne 'build' -or -not $WithToolsLive) { throw 'expected one combined refresh' }\n" +
              "Add-Content -LiteralPath 'fixture-refresh-count.txt' -Value 'refresh'\n" +
              "Set-Content -LiteralPath 'tools_live/current.txt' -Value '" + current + "'\n" +
              "Set-Content -LiteralPath $PreparedToolsFile -Value '" + current + "'\n" +
              "Set-Content -LiteralPath 'build/tools_version.txt' -Value '" + commit + "'\n");
          }
          const result = launch(profile, root, 'watcher.bat');
          assert.equal(result.status, 0, result.stdout + result.stderr + (result.error || ''));
          assert.ok(fs.existsSync(path.join(root, 'queue', 'done', 'proof.bat')), 'the root watcher ran the job');
          // The queue also logs disk admission and peak RAM around the refresh and job lines.
          const log = fs.readFileSync(path.join(root, 'queue', 'logs', 'proof.bat.log'), 'utf8').trim().split(/\r?\n/)
            .filter(line => !/^\[[^\]]+\] (?:DISK_OK |GPU peak_ram |peak_ram\.txt )/.test(line));
          assert.equal(log.length, hasVersions ? 5 : 4, log.join('\n'));
          assert.ok(log[0].endsWith('started, build tools=' + (hasVersions ? commit : 'unknown') +
            ' tools_live=' + (hasVersions ? current : 'unknown')), log[0]);
          if (hasVersions) {
            assert.equal(fs.readFileSync(path.join(root, 'fixture-refresh-count.txt'), 'utf8').trim(), 'refresh');
            assert.equal(log[1], 'prepare tools refresh: build and tools_live; verified version=' + current);
          }
          assert.equal(log.at(-2), 'fixture job output');
          assert.match(log.at(-1), /finished, exit 0; moved running\/proof\.bat to done\/proof\.bat$/);
        }
      } finally { removeTestDir(dir); }
    }
  }
}

checkFirstLaunchSlot().then(() => {
  console.log('PASS: lane tools refresh keeps old tools, refuses busy lanes, cleans failed swaps, stamps build and installs tools_live');
  console.log('PASS: watcher contract rejects non-root copies and logs both tool versions before the job');
  const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
  const r = require('node:child_process').spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass',
    '-File', path.join(__dirname, 'lane_processes_selftest.ps1')], { encoding: 'utf8', windowsHide: true, timeout: 30000 });
  assert.equal(r.status, 0, r.error || r.stdout + r.stderr);
  assert.match(r.stdout, /^PASS: checkout holder and aged-process inventory/m);
  console.log(r.stdout.trim());
}).catch(error => { console.error(error); process.exitCode = 1; });
