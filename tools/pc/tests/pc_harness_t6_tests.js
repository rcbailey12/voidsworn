'use strict';
// Refs #4645. No process probes, watchdog launches, claims or PC root lookups.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');
const { spawnSync } = require('node:child_process');
const { collect } = require('../pc_status');
const { runNext } = require('../gpu_queue');
const source = file => fs.readFileSync(path.join(__dirname, '..', file), 'utf8');

function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pc-t6-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const q = path.join(root, 'queue');
  for (const dir of ['running', 'logs']) fs.mkdirSync(path.join(q, dir), { recursive: true });
  return { root, q, log: path.join(q, 'logs', 'gpu_admission.log') };
}

test('watchdog reason wins over the ceiling printed on every stop', t => {
  const { root, q } = fixture(t);
  const cases = {
    fatal: 'FATAL SCRIPT ERROR:', idle: 'IDLE after 30 s without output',
    solo_cap: 'SOLO CAP after 90 s', stalled: 'STALLED after 30 min', ceiling: 'CEILING',
  };
  for (const [name, reason] of Object.entries(cases)) {
    const msg = 'run_timeout: TIMEOUT idle clip (tool.exe): ' + reason + ' at 90 s (ceiling 90 s). Child logs: tmp';
    fs.writeFileSync(path.join(q, 'logs', name + '.bat.status.json'), JSON.stringify({ status: 'failed', reason: msg }));
  }
  const jobs = collect(root, Date.now() + 1000, { load: {} }).gpu.lost_24h.jobs;
  assert.equal(jobs.length, Object.keys(cases).length);
  for (const job of jobs) assert.equal(job.reason, path.basename(job.name, '.bat'));
});

test('a real ceiling outranks check and preflight failure summaries', t => {
  const { root, q } = fixture(t);
  const cases = [['map d2 check', 'map d2 check'], ['render', 'thrust check'], ['preflight', 'preflight']];
  for (const [step, failure] of cases) {
    const reason = 'run_timeout: TIMEOUT ' + step + ' (tool.exe): CEILING at 90 s (ceiling 90 s).\nFAILED: ' + failure;
    fs.writeFileSync(path.join(q, 'logs', step + '.bat.status.json'), JSON.stringify({ status: 'failed', reason }));
  }
  const jobs = collect(root, Date.now() + 1000, { load: {} }).gpu.lost_24h.jobs;
  assert.equal(jobs.length, cases.length);
  for (const job of jobs) assert.equal(job.reason, 'ceiling', job.name);
});

test('waiting window requires the exact batch, a current log and the original process', () => {
  const ps = source('pause_all.ps1');
  const match = ps.match(/\$pattern = '([^']+)' \+ \[regex\]::Escape\(\$id\) \+ '([^']+)'/);
  assert.ok(match);
  const token = new RegExp(match[1] + 'codex_chain_1' + match[2], 'i');
  assert.match('cmd /c "C:\\jobs\\CODEX_CHAIN_1.bat"', token);
  for (const name of ['codex_chain_12.bat', 'codex_chain_15h.bat', 'codex_chain_1.txt', 'old_codex_chain_1.bat'])
    assert.doesNotMatch('cmd /c ' + name, token);
  assert.match(ps, /\$p\.ProcessId -eq \$PID/);
  assert.match(ps, /\$p\.CreationDate\.ToUniversalTime\(\) -le \$written/);
  assert.match(ps, /Test-WaitingWindow \$_[\s\S]*?\$live\.StartTime\.ToFileTimeUtc\(\) - \$p\.CreationDate\.ToFileTimeUtc\(\)[\s\S]*?\$f\.LastWriteTimeUtc -ne \$written[\s\S]*?taskkill/);
});

test('pause accepts one undated window and skips ambiguous or stale matches', { skip: process.platform !== 'win32' }, t => {
  const { root } = fixture(t);
  const script = String.raw`
$ErrorActionPreference = 'Stop'
. $env:PAUSE_SOURCE
function Get-CimInstance($ClassName, $Filter) {
  if ($Filter -eq "Name='cmd.exe'") { return $script:windows }
}
function Get-Process($Id) {
  if ($Id -eq 91006) { [IO.File]::WriteAllText("$env:CASE_ROOT\ds_changed.txt", 'running') }
  $started = if ($Id -eq 91005) { $before.AddSeconds(1) } else { $before }
  [pscustomobject]@{ProcessName='cmd'; StartTime=$started}
}
function taskkill { $script:closed += [int]$args[-1]; $global:LASTEXITCODE = 0 }
$script:closed = @()
$before = [DateTime]::UtcNow.AddMinutes(-5)
$script:windows = @()
foreach ($name in 'codex_chain_1','ds_pair','ds_pair','ds_new','ds_recycled','ds_changed','ds_ok','codex_chain_12') {
  $date = switch ($name) {
    'codex_chain_1' { $null }
    'ds_new' { [DateTime]::UtcNow.AddMinutes(5) }
    default { $before }
  }
  $script:windows += [pscustomobject]@{Name='cmd.exe'; CommandLine="cmd /c $name.bat"; ProcessId=91001+$script:windows.Count; CreationDate=$date}
  if ($name -ne 'codex_chain_12') { [IO.File]::WriteAllText("$env:CASE_ROOT\$name.txt", 'waiting') }
}
Invoke-Pause $env:CASE_ROOT '' 0
($script:closed | Sort-Object) -join ','
`;
  const result = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', script], {
    cwd: root, env: { ...process.env, USERPROFILE: root, CASE_ROOT: root, PAUSE_SOURCE: path.resolve(__dirname, '../pause_all.ps1') },
    encoding: 'utf8', windowsHide: true,
  });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout.trim(), '91001,91007');
  assert.match(fs.readFileSync(path.join(root, 'pc_pause.txt'), 'utf8'), /ds_pair.*2 matching windows/);
});

test('only complete recent peaks can lower RAM, with three good runs required', async t => {
  const { root, q, log } = fixture(t);
  fs.writeFileSync(path.join(q, 'proof.bat'), 'rem PC_GPU_QUEUE=shared 8 1\n');
  const peak = 'GPU peak_ram job=proof.bat peak_private_mb=1024 samples=20 skipped=0 result=ok';
  // All 32 success/failure sequences of five runs, with an incomplete high peak at EOF.
  for (let mask = 0; mask < 32; mask++) {
    const rows = Array.from({ length: 5 }, (_, bit) => mask & (1 << bit) ? peak : peak.replace('ok', 'failed'));
    const count = rows.filter(row => row === peak).length;
    const tail = rows.join('\n') + '\n' + peak.replace('1024', '9000');
    if (mask === 3 || mask === 7) {
      // The 8 MiB boundary cuts through the old record immediately before its marker.
      const padding = 'x'.repeat(8 * 1024 * 1024 - peak.length - tail.length - 2);
      fs.writeFileSync(log, (peak + '\n').repeat(3) + 'prefix ' + peak + '\n' + padding + '\n' + tail);
    } else fs.writeFileSync(log, tail);
    let probes = 0;
    const slots = { ramFloorGiB: 8, measure: () => ({ ram: 11 }), cleared: () => ++probes === 1 };
    assert.equal(await runNext(root, 'proof.bat', { slots, operate: assert.fail, launch: assert.fail }), 3);
    // The second clearance check only happens when the measured RAM fits.
    assert.equal(probes, count >= 3 ? 2 : 1, 'results mask ' + mask);
  }
  const janitor = source('janitor.ps1');
  assert.match(janitor, /'gpu_admission\.log'[\s\S]*?Trim-AdmissionLog \$file \$dryRun/);
  assert.match(janitor, /function Trim-AdmissionLog[\s\S]*?16MB[\s\S]*?8MB[\s\S]*?if \(-not \$dryRun\)[\s\S]*?\$guard\.Length -ne \$size[\s\S]*?\[IO\.File\]::Replace/);
});

test('game check falls back to process names and holds if both probes fail', () => {
  const ps = source('run_timeout.ps1');
  const playing = ps.slice(ps.indexOf('function Test-RyanPlaying'), ps.indexOf('if ($LibraryOnly)'));
  assert.match(playing, /Get-CimInstance .* -ErrorAction Stop\s*\} catch \{\s*Write-Warning/);
  assert.match(playing, /Get-Process -ErrorAction Stop[\s\S]*?Voidsworn\|Godot[\s\S]*?return \$true[\s\S]*?catch \{\s*Write-Warning[^\n]*\s*return \$true/);
  assert.match(ps, /Test-Path -LiteralPath \$logDir -PathType Container\)\) \{ \$logDir = \$env:TEMP \}/);
  assert.doesNotMatch(ps, /\$logDir = \$PSScriptRoot/);
});

test('explicit timing flags block solo setup in both directions', async t => {
  const { root, q, log } = fixture(t);
  const solo = 'rem PC_GPU_QUEUE=solo\n';
  const flag = 'rem PC_GPU_QUEUE=staged\nrem PC_GPU_TIMING=1\n';
  const slots = { measure: () => ({ ram: 64 }), ramFloorGiB: 4, cleared: () => true, hasSoloQueueStep: () => false };
  for (const [pending, running] of [[flag, solo], [solo, flag], [flag, flag]]) {
    fs.writeFileSync(path.join(q, 'next.bat'), pending);
    fs.writeFileSync(path.join(q, 'running', 'first.bat'), running);
    fs.writeFileSync(log, '');
    assert.equal(await runNext(root, 'next.bat', { slots, operate: assert.fail, launch: assert.fail }), 3);
    assert.match(fs.readFileSync(log, 'utf8'), /another solo step/);
  }
});

test('a required real failure replaces a pending retry, optional steps bypass that decision', () => {
  const bat = source('job_wrap.bat');
  const fail = bat.slice(bat.indexOf('\n:jw_run_fail'), bat.indexOf('\n:jw_run_out'));
  assert.match(bat, /if not "%JW_OPTIONAL%"=="1" goto jw_run_fail/);
  assert.match(fail, /for %%C in \(126 127 128\) do if "%JW_FAILURE_EXIT%"=="%%C" set "JW_NEW_EXIT=%JW_RC%"/);
  assert.match(fail, /if "%JW_RC%"=="%%C" \(\s*set "JW_NEW_EXIT="\s*if not defined JW_FAILED set "JW_NEW_EXIT=%%C"/);
  assert.match(bat, /endlocal & set "JW_FAILURE_EXIT=%JW_NEW_EXIT%"/);
  assert.match(bat, /if defined JW_FAILURE_EXIT exit \/b %JW_FAILURE_EXIT%/);
  assert.doesNotMatch(bat.slice(bat.indexOf('\n:jw_fail'), bat.indexOf('\n:jw_note')), /set "JW_FAILURE_EXIT=/);
});

test('missing output keeps the retry, a failed command replaces it', { skip: process.platform !== 'win32' }, t => {
  const { root } = fixture(t);
  fs.copyFileSync(path.join(__dirname, '..', 'job_wrap.bat'), path.join(root, 'job_wrap.bat'));
  fs.writeFileSync(path.join(root, 'tmo.bat'), '@exit /b %1\r\n');
  const env = Object.fromEntries(Object.entries(process.env).filter(([name]) => !/^(JW_|TMO_|PC_)/i.test(name)));
  for (const continued of [false, true]) {
    const lines = ['@echo off', 'setlocal', 'set "JW_TOOLS=%CD%"', 'set "JW_OUT=%CD%"',
      'set "JW_ST=%CD%\\status.txt"', 'set "PC_GPU_ISSUE=fixture"', 'set "JW_NO_JANITOR=1"',
      'set "JW_KEEP_ATTEMPT_LEASE=1"', 'set "JW_STEP=wait"'];
    if (continued) lines.push('set "JW_CONTINUE=1"');
    lines.push('call .\\job_wrap.bat run 126');
    if (continued) lines.push('set "JW_STEP=real"', 'call .\\job_wrap.bat run 7');
    else lines.push('call .\\job_wrap.bat fail "output missing"');
    lines.push('call .\\job_wrap.bat end', 'exit /b %ERRORLEVEL%', '');
    fs.writeFileSync(path.join(root, 'probe.bat'), lines.join('\r\n'));
    const result = spawnSync('cmd.exe', ['/d', '/c', '.\\probe.bat'], {
      cwd: root, env: { ...env, USERPROFILE: root }, encoding: 'utf8', windowsHide: true,
    });
    assert.equal(result.status, continued ? 7 : 126, result.stderr + result.stdout);
    assert.equal(fs.readFileSync(path.join(root, 'done.txt'), 'utf8').trim(), 'FAILED: wait, ' + (continued ? 'real' : 'output missing'));
  }
});
