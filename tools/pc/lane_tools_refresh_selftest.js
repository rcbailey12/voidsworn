'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

// The PC checks .ps1 files out with CRLF; read them as LF so the patterns hold on both.
const script = fs.readFileSync(path.join(__dirname, 'lane_tools_refresh.ps1'), 'utf8').replace(/\r\n/g, '\n');

assert.doesNotMatch(script, /\/(?:mir|purge|mov|move)\b/i, 'robocopy must keep destination files');
assert.doesNotMatch(script, /\bStop-Process\b|\[(?:IO\.)?(?:File|Directory)\]::Delete\b/i, 'refresh leaves processes alone');
// Issue 1194: the only deletes are the two rotations, each behind its keep rules.
const removes = [...script.matchAll(/Remove-Item\b[^\n]*/g)];
assert.equal(removes.length, 2, 'exactly two Remove-Item lines (old backups, old tools_live versions)');
const fnOf = index => (script.slice(0, index).match(/^function ([\w-]+)/gm) || []).pop();
assert.deepEqual(removes.map(m => fnOf(m.index)).sort(), ['function Remove-OldBackups', 'function Remove-OldLiveVersions']);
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
for (const [build, board] of [['build_f', 'board_e'], ['build_g', 'board_f'], ['build_h', 'board_g'], ['build_i', 'board_h'], ['build_j', 'board_i'], ['build_k', 'board_j']]) {
  assert(builds.includes(`'${build}'`), `${build} is refreshable`);
  assert(seats.includes(`${build} = '${board}'`), `refresh checks the checkout lock in ${board}`);
}
assert.match(script, /if \(\$seat -eq 'build'\) \{[\s\S]*?queue\\running[\s\S]*?throw "refused: a queue job is still running/, 'build refuses while a queue job runs');
const live = script.slice(script.indexOf("if ($seat -eq 'tools_live') {\n    $null = [IO.Directory]::CreateDirectory($liveRoot)"));
assert.match(live, /Test-ToolsMatch \$staged \$snapshot \$sourceFiles[\s\S]*?Write-Hashes \$staged[\s\S]*?\[IO\.Directory\]::Move\(\$staged, \$target\)/, 'tools_live installs a verified, hashed copy in one move');
assert.match(live, /Switch-LivePointer \(Join-Path \$liveRoot 'current\.txt'\) \$version/, 'current.txt flips through Switch-LivePointer');
// Issue 1180 (Nov 20 install): PowerShell passes $null to a .NET string parameter as "", which File.Replace rejects, so a
// second install (current.txt already there) threw. The backup argument must be a real null.
assert.doesNotMatch(script, /::Replace\([^)\n]*\$null\)/, 'File.Replace never gets $null as its backup path');
assert.match(script, /\[IO\.File\]::Replace\(\$temp, \$Pointer, \[NullString\]::Value\)/, 'current.txt flips in one rename with no backup');
assert.match(live, /\[IO\.Directory\]::Move\(\$target, \$aside\)/, 'an incomplete version is set aside, not deleted');
assert.doesNotMatch(live.slice(0, live.indexOf('exit 0')), /Copy-Tools \$liveTools|Move\(\$liveTools/, 'tools_live never edits a version in place');
assert.match(script, /fetch origin\/main[^\n]+--depth=1/, 'fetch main into a shallow source');
assert.match(script, /\$state\.status -eq 'running'\) \{[\s\S]*?throw "refused: job still running/, 'refuse a running job');
assert.match(script, /TotalHours -ge 24[\s\S]*?\$null -ne \$commands[\s\S]*?skipped stale record[\s\S]*?continue/, 'a running record over a day old with no live process is skipped, never edited');
assert.doesNotMatch(script.match(/function Assert-IdleLane[\s\S]*?\n\}/)[0], /Set-Content|WriteAllText|Remove-Item|Move-Item/, 'Assert-IdleLane never changes a record');
assert.match(script, /work217\b[\s\S]*?Join-Path \$run\.FullName 'out\\status\.json'/, 'check workhorse run status');
assert.match(script, /runner_backups/);
assert.match(script, /yyyyMMdd_HHmmss/);

const steps = [
  /^  Assert-IdleLane$/m,
  /^  Copy-Tools \$liveTools \$staged /m,
  /^  Copy-Tools \$snapshot \$staged /m,
  /^  Assert-IdleLane$/m,
  /^  \[IO\.Directory\]::Move\(\$liveTools, \$original\)$/m,
  /^    \[IO\.Directory\]::Move\(\$staged, \$liveTools\)$/m,
  /^    Write-Step "installed origin\/main \$commit"$/m,
  /^      \[IO\.Directory\]::Move\(\$original, \$liveTools\)$/m,
];
let remaining = script;
for (const step of steps) {
  const match = step.exec(remaining);
  assert.ok(match, `missing or out-of-order refresh step ${step}`);
  remaining = remaining.slice(match.index + match[0].length);
}
assert.doesNotMatch(script, /Copy-Tools \$snapshot \$liveTools\b/, 'stage the overlay before touching live tools');
assert.match(script, /robocopy\.exe[^\n]+\/E[^\n]+\n\s+if \(\$LASTEXITCODE -lt 0 -or \$LASTEXITCODE -ge 8\) \{ throw/);
assert.match(script, /Write-Step \$message[^\n]+\n  exit 1/);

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
    } finally { fs.rmSync(dir, { recursive: true, force: true }); }
  }
}

// Issue 1186 (Artoo on PR 1334): the refresh takes every arm's slot lock, even for a slot that does not exist yet, so a
// first launch of a fresh arm during a paused refresh is refused before it starts.
assert.match(script, /if \(\$seat -eq 'work217'\) \{ \$checkoutLock = @\(Lock-WorkhorseSlots /, 'the work217 refresh holds every slot lock');
{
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
      if (refresh) refresh.kill();
      fs.rmSync(dir, { recursive: true, force: true });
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
  assert.match(script, /Write-Step "tools already match origin\/main \$commit"\n\s+Write-RunnerHashes\n\s+exit 0/, 'matching tools still get fresh hashes');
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
    } finally { fs.rmSync(dir, { recursive: true, force: true }); }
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
    } finally { fs.rmSync(dir, { recursive: true, force: true }); }
  }
}

console.log('PASS: lane tools refresh keeps old tools, refuses busy lanes, rotates old copies safely and installs tools_live');
