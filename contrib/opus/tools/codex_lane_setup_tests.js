'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const pc = path.resolve(__dirname, '../../../tools/pc');
const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
const setup = fs.readFileSync(path.join(pc, 'lane_setup_g_to_j.ps1'), 'utf8');
const runner = fs.readFileSync(path.join(pc, 'codex_issue.ps1'), 'utf8');
const definition = (source, name) => source.match(new RegExp('^function ' + name + '\\b[\\s\\S]*?^}', 'm'))[0];
assert(runner.indexOf('Wait-CodexLaneStart $lane $pcRoot') < runner.indexOf('exit (Invoke-LockedRunner'));
assert.match(setup, /Assert-SetupSpace \(\[IO\.DriveInfo\]::new\('C'\)\.AvailableFreeSpace\)/);
assert.doesNotMatch(setup, /Remove-Item|::Delete\(|\/(?:mir|purge)\b/i);

if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).error) {
  if (process.env.CI) throw Error(shell + ' is required for the lane fixtures');
  console.log('PASS lane setup and admission source contracts (PowerShell fixtures unavailable)');
  process.exit(0);
}

const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'lanes2389-'));
const root = path.join(temp, 'Downloads', 'voidsworn_test');
const env = {
  ...process.env, USERPROFILE: temp, PC_RUNNER_TEST: '0', PC_TEST_MIRROR: '', GIT_TERMINAL_PROMPT: '0',
  GIT_AUTHOR_NAME: 'Fixture', GIT_AUTHOR_EMAIL: 'fixture@example.invalid',
  GIT_COMMITTER_NAME: 'Fixture', GIT_COMMITTER_EMAIL: 'fixture@example.invalid',
};
function run(exe, args, expected = 0) {
  const r = spawnSync(exe, args, { env, cwd: temp, encoding: 'utf8', windowsHide: true,
    windowsVerbatimArguments: exe === process.env.COMSPEC, timeout: 90000 });
  assert.equal(r.status, expected, r.error || (r.stdout + r.stderr));
  return r.stdout.trim();
}
const ps = file => run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', file]);
const git = (...args) => run('git', args);
const write = (file, bytes) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, bytes); };

try {
  const guards = path.join(temp, 'start-guards.ps1');
  const timing = path.join(temp, 'guard-timing.jsonl');
  fs.copyFileSync(path.join(pc, 'runner_common.ps1'), path.join(temp, 'runner_common.ps1'));
  fs.copyFileSync(path.join(pc, 'facts.json'), path.join(temp, 'facts.json'));
  write(guards, [definition(runner, 'Get-CodexStartHold'), definition(runner, 'Wait-CodexLaneStart'),
    definition(setup, 'Assert-SetupSpace'), `
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
$env:PC_RUN_TIMING_FILE = Join-Path $PSScriptRoot 'guard-timing.jsonl'
function Assert($Condition, $Message) { if (-not $Condition) { throw $Message } }
function node.exe {
  $global:LASTEXITCODE = 0
  if ($args[0] -eq '-p') {
    $script:reads += 'ram'
    return $script:ram.Dequeue()
  }
  Assert ($args[1] -eq 'window-measuring') 'unexpected Node call'
  $script:reads += 'solo'
  return $script:solo.Dequeue()
}
function Start-Sleep { param([int]$Milliseconds) $script:sleeps += $Milliseconds }
foreach ($lane in 'G','H','I','J','K','L') {
  $script:ram = [Collections.Queue]::new(@(7GB, (8GB - 1), 8GB, 8GB, 8GB))
  $script:solo = [Collections.Queue]::new(@('busy','busy','clear'))
  $script:reads = @(); $script:sleeps = @()
  $messages = @(Wait-CodexLaneStart $lane $PSScriptRoot 6>&1)
  Assert (($messages.Count -eq 1) -and ([string]$messages[0] -match "lane \${lane}: waiting.*need 8 GB")) 'hold must log once'
  Assert (($script:sleeps -join ',') -eq '60000,60000,60000,60000') 'waits must use 60 seconds until both guards clear'
  Assert (($script:reads -join ',') -eq 'ram,ram,ram,solo,ram,solo,ram,solo') 'free RAM must be checked each time'
  $script:ram = [Collections.Queue]::new(@(8GB, 8GB))
  $script:solo = [Collections.Queue]::new(@('busy','clear'))
  $script:sleeps = @()
  $messages = @(Wait-CodexLaneStart $lane $PSScriptRoot 6>&1)
  Assert (($messages.Count -eq 1) -and ([string]$messages[0] -match 'GPU timing window')) 'solo hold must log once'
  Assert (($script:sleeps -join ',') -eq '60000') 'solo hold must recheck'
}
foreach ($lane in 'A','B','C','D','E','F') {
  $script:ram = [Collections.Queue]::new(@(7GB, 8GB))
  $script:reads = @(); $script:sleeps = @()
  $null = Wait-CodexLaneStart $lane $PSScriptRoot 6>&1
  Assert (($script:reads -join ',') -eq 'ram,ram') 'existing lanes should wait for RAM only'
  Assert (($script:sleeps -join ',') -eq '60000') 'existing lane below 8 GB did not wait'
}
# Artoo, PR 2402: Ryan pauses while a launch waits for RAM. RAM then recovers, but no claim or start may follow.
$pauseFlag = Join-Path $PSScriptRoot 'gpu_go.txt'
function Start-Sleep { param([int]$Milliseconds) $script:sleeps += $Milliseconds; [IO.File]::WriteAllText($pauseFlag, "GPU not cleared: paused by the Board (fixture)") }
foreach ($lane in 'A','G') {
  $script:ram = [Collections.Queue]::new(@(7GB, 8GB, 8GB))
  $script:solo = [Collections.Queue]::new(@('clear'))
  $script:reads = @(); $script:sleeps = @()
  $stopped = $false
  try { $null = Wait-CodexLaneStart $lane $PSScriptRoot 6>&1 } catch { $stopped = $_.Exception.Message -match 'PC pause is active' }
  Assert $stopped "lane $lane started a pending launch during the PC pause"
  Assert (($script:reads -join ',') -eq 'ram') 'no RAM or GPU recheck after the pause'
  Assert (($script:sleeps -join ',') -eq '60000') 'pause must stop the wait at the next pass'
  $script:ram = [Collections.Queue]::new(@(8GB))
  $script:reads = @()
  $stopped = $false
  try { $null = Wait-CodexLaneStart $lane $PSScriptRoot 6>&1 } catch { $stopped = $true }
  Assert ($stopped -and $script:reads.Count -eq 0) 'a launch during the pause must refuse before any guard read'
  Remove-Item -LiteralPath $pauseFlag
}
$refused = $false
try { Assert-SetupSpace (150GB - 1) 7GB } catch { $refused = $_.Exception.Message -match '150 GB' }
Assert $refused 'setup accepted less than 150 GB'
Assert-SetupSpace 150GB 7GB
Write-Output 'PASS RAM and solo wait guards, one log, 60-second recheck, PC pause stops a pending launch, exact disk threshold'
`].join('\n'));
  console.log(ps(guards));
  const waits = fs.readFileSync(timing, 'utf8').trim().split('\n').map(line => JSON.parse(line));
  assert.deepEqual(waits.map(({ kind, step }) => [kind, step]), [
    ...Array.from({ length: 6 }, () => ['free RAM', 'free RAM', 'solo GPU guard', 'solo GPU guard', 'solo GPU guard']).flat(),
    ...Array(8).fill('free RAM'),
  ].map(step => ['wait', step]));

  if (process.platform !== 'win32') {
    console.log('SKIP Windows setup fixture on this host');
    process.exitCode = 0;
  } else {
    const refusal = path.join(temp, 'canonical-watchdog.ps1');
    const live = path.join(root, 'tools_live');
    const helper = path.join(live, 'aaaaaaaaaaaa/pc/gpu_slots.js');
    write(path.join(live, 'current.txt'), 'aaaaaaaaaaaa\n');
    write(helper, "exports.codeOnlyLane = lane => /^[C-F]$/.test(lane) ? lane : '';\n");
    write(refusal, definition(runner, 'Assert-CodexGpuRefusal') + `
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
foreach ($lane in 'G','H','I','J','K','L') {
  try { Assert-CodexGpuRefusal $lane $root } catch {
    if ($_.Exception.Message -match 'Refresh tools_live from main') { continue }
    throw
  }
  throw "an old tools_live copy allowed lane $lane"
}
$helper = Join-Path $root 'tools_live/aaaaaaaaaaaa/pc/gpu_slots.js'
[IO.File]::WriteAllText($helper, "exports.codeOnlyLane = lane => /^[C-J]$/.test(lane) ? lane : '';")
foreach ($lane in 'K','L') {
  try { Assert-CodexGpuRefusal $lane $root } catch {
    if ($_.Exception.Message -match 'Refresh tools_live from main') { continue }
    throw
  }
  throw "a ten-lane tools_live copy allowed lane $lane"
}
[IO.File]::WriteAllText($helper, "exports.codeOnlyLane = lane => /^[C-L]$/.test(lane) ? lane : '';")
foreach ($lane in 'G','H','I','J','K','L') { Assert-CodexGpuRefusal $lane $root }
Write-Output 'PASS G to L refuse an older canonical watchdog and accept a code-only watchdog'
`);
    console.log(ps(refusal));

    const origin = 'https://github.com/rcbailey12/voidsworn';
    const seed = path.join(temp, 'seed');
    git('init', '-q', '-b', 'main', seed);
    write(path.join(seed, 'tracked.txt'), 'main payload\n');
    write(path.join(seed, 'docs/shots/big.txt'), 'not for code lanes\n');
    git('-C', seed, 'add', '.');
    git('-C', seed, 'commit', '-qm', 'seed');
    const tip = git('-C', seed, 'rev-parse', 'HEAD');
    const unrelated = git('-C', seed, 'commit-tree', `${tip}^{tree}`, '-m', 'Unrelated tip');
    for (const ref of ['refs/heads/unrelated', 'refs/heads/board/pc-out-fixture', 'refs/tags/fixture']) {
      git('-C', seed, 'update-ref', ref, unrelated);
    }
    fs.mkdirSync(root, { recursive: true });
    git('clone', '-q', '--mirror', seed, path.join(root, 'repo-mirror.git'));
    const src = path.join(temp, 'fixture tools', 'pc');
    fs.mkdirSync(src, { recursive: true });
    for (const entry of fs.readdirSync(pc, { withFileTypes: true })) {
      if (entry.isFile()) fs.copyFileSync(path.join(pc, entry.name), path.join(src, entry.name));
    }
    // Exercise the real double-click entry point. Only prescribe the host's disk reading in this fixture copy.
    write(path.join(src, 'lane_setup_g_to_j.ps1'), setup.replace("[IO.DriveInfo]::new('C').AvailableFreeSpace", '150GB'));
    const bat = path.join(src, 'lane_setup_g_to_j.bat');
    const launch = () => run(process.env.COMSPEC, ['/d', '/s', '/c', '""' + bat + '" nopause"']);
    const output = launch();
    assert.match(output, /Free RAM is [\d.,]+ GB\./);
    for (const [lane, build] of [...'ghij'].map((l, i) => [l, 'build_' + 'hijk'[i]])) {
      const checkout = path.join(root, 'board_' + lane, 'repo');
      const mirror = path.join(root, 'repo-mirror-' + lane + '.git');
      assert.equal(git('--git-dir', mirror, 'rev-parse', 'HEAD'), tip);
      assert.equal(git('-C', checkout, 'rev-parse', 'HEAD'), tip);
      assert.equal(git('--git-dir', mirror, 'remote', 'get-url', 'origin'), origin);
      assert.equal(git('--git-dir', mirror, 'config', '--get-all', 'remote.origin.fetch'), '+refs/heads/main:refs/heads/main');
      assert.equal(git('--git-dir', mirror, 'for-each-ref', '--format=%(refname)'), 'refs/heads/main');
      run('git', ['--git-dir', mirror, 'cat-file', '-e', unrelated], 1);
      assert.equal(git('-C', checkout, 'remote', 'get-url', 'origin'), origin);
      assert.equal(git('-C', checkout, 'status', '--porcelain'), '');
      assert(fs.existsSync(path.join(checkout, 'tracked.txt')));
      assert(!fs.existsSync(path.join(checkout, 'docs/shots/big.txt')));
      assert.match(fs.readFileSync(path.join(root, build, 'runner_hashes.txt'), 'utf8'), /codex_issue\.bat/);
      assert(fs.existsSync(path.join(root, build, 'tools/pc/codex_issue.bat')));
      write(path.join(checkout, 'keep.txt'), lane);
      write(path.join(mirror, 'keep.txt'), lane);
      write(path.join(root, build, 'keep.txt'), lane);
    }
    assert.doesNotMatch(launch(), /Created /, 'rerun must leave all existing folders in place');
    for (const [lane, build] of [...'ghij'].map((l, i) => [l, 'build_' + 'hijk'[i]])) {
      for (const rel of ['board_' + lane + '/repo', 'repo-mirror-' + lane + '.git', build]) {
        assert.equal(fs.readFileSync(path.join(root, rel, 'keep.txt'), 'utf8'), lane);
      }
    }
    const inventory = ps(path.join(pc, 'compact_repos.ps1'));
    for (const lane of 'ghij') {
      assert(inventory.includes('repo-mirror-' + lane + '.git : 0 cached PR refs'), inventory);
      assert(inventory.includes('board_' + lane + '/repo : 0 copied legacy refs'), inventory);
    }
    assert(!fs.readdirSync(root).some(file => file.startsWith('lane-setup-stage-')));
    console.log('PASS Windows setup creates four sparse clones, mirrors and hashed tools, keeps existing files on rerun, and compaction finds all four');
  }
} finally {
  fs.rmSync(temp, { recursive: true, force: true });
}
