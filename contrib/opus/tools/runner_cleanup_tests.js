'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const crypto = require('node:crypto');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { isMainThread, Worker, workerData } = require('node:worker_threads');
const windows = process.platform === 'win32';
const common = path.resolve(__dirname, '../../../tools/pc/runner_common.ps1');
const janitor = path.join(path.dirname(common), 'janitor.ps1');
const ownerFile = '.voidsworn-run-owner';
const root = isMainThread ? '' : fs.mkdtempSync(path.join(os.tmpdir(), 'runner-cleanup-proof-'));
// Keep the PC lane and git limits. Hosted pwsh competes with three other standing rows
// as well as this test's four workers. Janitor scans can also start a nested shell.
const shellTimeout = windows ? 65000 : 150000;
const janitorTimeout = 240000;
const temp = path.join(root, 'temp'), board = path.join(root, 'board');
const mirror = path.join(root, 'mirror.git'), repo = path.join(board, 'repo');
const legacyOrigin = path.join(root, 'legacy-origin.git');
const profile = path.join(root, 'profile'), flag = path.join(profile, 'Downloads', 'voidsworn_test', 'gpu_go.txt');
const env = { ...process.env, USERPROFILE: profile, PC_RUNNER_TEST: '1', PC_RUN_TEMP: temp, PC_TEST_MIRROR: mirror, PC_TEST_SOURCE: legacyOrigin, PC_TEST_GIT: '' };
const fixtureNow = new Date();
const lockPath = path.join(temp, 'voidsworn-runner-issue-302.lock');
const janitorLogName = /^janitor_\d{8}-\d{4}-[0-9a-f]{32}\.txt$/;
const showTimings = process.env.PC_TEST_CLEANUP_TIMINGS === '1';
function timed(label, action) {
  if (!showTimings) return action();
  const since = performance.now();
  try { return action(); }
  finally {
    console.log(`cleanup timing: [${workerData}] ${label} ${((performance.now() - since) / 1000).toFixed(2)} s`);
  }
}
function write(file, value) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, value);
}
function read(file) { return fs.readFileSync(file, 'utf8'); }
function execute(exe, args, input, extra = {}, timeout = shellTimeout, expected = 0) {
  const merged = { ...env, ...extra };
  for (const key of Object.keys(merged)) if (merged[key] === null) delete merged[key];
  // Janitor can start another PowerShell. Its working directory must survive fixture cleanup if its parent times out.
  const label = exe === 'git' ? `git ${args[0]}` : args.includes(common) ? args[args.indexOf(common) + 1] : '-Command';
  const spawn = () => spawnSync(exe, args, {
    input, cwd: path.dirname(root), env: merged, encoding: 'utf8', windowsHide: true, timeout
  });
  const r = extra.JANITOR_PROOF_SCRIPT ? spawn() : timed(label, spawn);
  assert.equal(r.status, expected, `${exe} ${label} (timeout ${timeout} ms): error=${r.error || 'none'}, signal=${r.signal || 'none'}` +
    `\nstderr: ${r.stderr || ''}\nstdout: ${r.stdout || ''}\ncommand: ${exe} ${args.join(' ')}`);
  return r.stdout.trim();
}
const git = (args, input) => execute('git', args, input, {}, 65000);
function shared(args, scratch = '', issue = '', extra = {}, expected = 0) {
  const scratchEnv = scratch ? { TEMP: scratch, TMP: scratch, TMPDIR: scratch } : {};
  execute(windows ? 'powershell.exe' : 'pwsh', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', common, ...args], undefined,
    { ...scratchEnv, PC_RUN_SCRATCH: scratch, PC_RUNNER_LOCKED_ISSUE: issue, ...extra }, shellTimeout, expected);
}
function start(name, issue = '') {
  const out = path.join(root, name);
  fs.mkdirSync(out);
  shared(['init', out, 'fixture/cleanup']);
  shared(['scratch', out], '', issue);
  const scratch = read(path.join(out, 'scratch_path.txt')).trim();
  assert.equal(path.dirname(scratch), temp);
  const record = JSON.parse(read(path.join(out, 'status.json'))).scratch;
  assert.equal(record.path, scratch);
  assert.match(record.token, /^[0-9a-f]{32}$/);
  assert.equal(read(path.join(scratch, ownerFile)), record.token);
  write(path.join(scratch, 'nested', 'proof.txt'), name);
  return { out, scratch, issue };
}
function proveChecksScratch() {
  const run = start('checks-scratch');
  const parked = path.join(temp, 'parked-checks-scratch');
  fs.renameSync(run.scratch, parked);
  const restored = () => JSON.parse(read(path.join(run.out, 'status.json'))).scratch;
  const before = restored();
  const checkScratch = scratch => shared(['checks-scratch', run.out], scratch, '', { TEMP: temp, TMP: temp, TMPDIR: temp });
  checkScratch(run.scratch);
  const after = restored();
  assert.equal(after.path, before.path);
  assert.notEqual(after.token, before.token);
  assert.equal(read(path.join(run.scratch, ownerFile)), after.token);
  assert.deepEqual(fs.readdirSync(run.scratch), [ownerFile], 'write probe leaves no file behind');
  assert.equal(read(path.join(parked, 'nested', 'proof.txt')), 'checks-scratch');
  checkScratch(run.scratch);
  assert.deepEqual(restored(), after, 'valid scratch does not get a new owner');

  const junk = path.join(temp, 'not-this-run');
  write(path.join(junk, 'proof.txt'), 'outside this run');
  assert.throws(() => checkScratch(junk), /recorded path does not match/);
  write(path.join(run.scratch, ownerFile), before.token);
  assert.throws(() => checkScratch(run.scratch), /ownership token file changed/);
  assert.equal(read(path.join(run.scratch, ownerFile)), before.token, 'a replacement is left alone');
  assert.equal(read(path.join(junk, 'proof.txt')), 'outside this run');

  for (const runner of ['codex_issue.bat', 'work_issue.bat']) {
    const bat = read(path.join(path.dirname(common), runner));
    // Issue 2731: the default step is the local smoke (checks-run without "manual"); it must prove scratch first.
    const checks = bat.search(/checks-run "%O%" \w+\.bat\r?\n/);
    assert(checks >= 0 && /call :prepare_check_scratch[^\r\n]+checks\.txt/.test(bat.slice(0, checks)), runner);
  }
  console.log('PASS runner checks scratch: restores a missing owned TEMP, proves writes, and refuses foreign paths');
}
function finish(run, { code = '0', partial = '', push = 'real', checks = '1', confirmed = true, selected = run.scratch, checkout = '' } = {}) {
  write(path.join(run.out, 'run_commit.txt'), 'a'.repeat(40));
  if (confirmed) write(path.join(run.out, 'confirmed_commit.txt'), 'a'.repeat(40));
  const unverified = code === '0' && !partial && (!confirmed || push !== 'real' || checks !== '1');
  shared(['finish', run.out, code, partial, push, checks, checkout], selected, run.issue, {}, unverified ? 17 : 0);
  return read(path.join(run.out, 'result.txt'));
}
const keep = run => assert(fs.existsSync(path.join(run.scratch, 'nested', 'proof.txt')), run.out);
function makeCopy(name, age, lane = board) {
  const dir = path.join(lane, name);
  // Sample hooks from Git's default template do not exercise cleanup and would be scanned in every clone.
  // Dating fixture metadata must never change a hardlinked object in another checkout.
  git(['clone', '-q', '--template=', '--no-hardlinks', '-c', 'core.autocrlf=false', mirror, dir]);
  const date = new Date(Date.UTC(2026, 0, age));
  fs.utimesSync(dir, date, date);
  return dir;
}
function dated(file, hours) {
  const time = new Date(fixtureNow.getTime() - hours * 3600000);
  fs.utimesSync(file, time, time);
}
function dateTree(dir, hours) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const file = path.join(dir, entry.name);
    if (entry.isSymbolicLink()) continue;
    if (entry.isDirectory()) dateTree(file, hours);
    else dated(file, hours);
  }
  dated(dir, hours);
}
function scratch(parent, name, hours) {
  const dir = path.join(parent, name);
  const file = path.join(dir, 'nested', 'proof.txt');
  write(file, name);
  dateTree(dir, hours);
  return dir;
}
function markOwned(dir, hours, token = 'f'.repeat(32)) {
  write(path.join(dir, ownerFile), token);
  dated(path.join(dir, ownerFile), hours);
  dated(dir, hours);
}
function checkSandboxAcl() {
  if (!windows) return;
  const folder = path.join(root, 'sandbox-acl-handoff');
  write(path.join(folder, 'protected', 'private.bin'), 'retry scratch');
  const code = `
    $ErrorActionPreference = 'Stop'
    . (Join-Path $env:ACL_TEST_TOOLS 'sandbox_handoff.ps1') -LibraryOnly
    $owner = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $runner = [Security.Principal.SecurityIdentifier]::new('S-1-5-19')
    $dir = Get-Item -LiteralPath (Join-Path $env:ACL_TEST_ROOT 'protected')
    $file = Get-Item -LiteralPath (Join-Path $dir.FullName 'private.bin')
    $link = New-Item -ItemType HardLink -Path (Join-Path $env:ACL_TEST_ROOT 'pack.link') -Target $file.FullName
    $original = $dir.GetAccessControl()
    try {
      $acl = $dir.GetAccessControl()
      $acl.SetAccessRuleProtection($true,$true)
      $dir.SetAccessControl($acl)
      $before = $file.GetAccessControl().Sddl
      Grant-SandboxCleanupAcl $dir $owner $runner
      Grant-SandboxCleanupAcl $file $owner $runner
      if ($file.GetAccessControl().Sddl -cne $before) { throw 'shared file ACL was changed' }
      $after = $dir.GetAccessControl()
      if (-not $after.AreAccessRulesProtected -or $after.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne $owner.Value) {
        throw 'handoff changed ownership or inheritance'
      }
      $grant = $after.GetAccessRules($true,$false,[Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference -eq $runner }
      if (-not ($grant.FileSystemRights -band [Security.AccessControl.FileSystemRights]::Delete)) { throw 'runner delete right not granted' }
      'sandbox ACL handoff verified'
    } finally {
      $restore = $dir.GetAccessControl()
      $restore.SetSecurityDescriptorSddlForm($original.Sddl, [Security.AccessControl.AccessControlSections]::Access)
      $dir.SetAccessControl($restore)
    }
  `;
  assert.match(execute(shellName(), ['-NoProfile', '-Command', code], undefined, {
    ACL_TEST_ROOT: folder, ACL_TEST_TOOLS: path.dirname(common)
  }), /sandbox ACL handoff verified/);
}
function shellName() { return windows ? 'powershell.exe' : 'pwsh'; }
function scanJanitor(trigger = '', heldPath = lockPath, extra = {}) {
  const command = `$lock = [IO.File]::Open($env:JANITOR_PROOF_LOCK, 'OpenOrCreate', 'ReadWrite', 'None'); ` +
    `if ($env:JANITOR_PROOF_ACTIVE) { $active = [IO.File]::Open($env:JANITOR_PROOF_ACTIVE, 'Open', 'Read', 'None') }; ` +
    `if ($env:JANITOR_PROOF_HELPER) { $helper = [IO.File]::Open($env:JANITOR_PROOF_HELPER, 'OpenOrCreate', 'ReadWrite', 'None') }; ` +
    `try { & $env:JANITOR_PROOF_SCRIPT ${trigger}; exit $LASTEXITCODE } finally { $lock.Dispose(); if ($helper) { $helper.Dispose() }; if ($active) { $active.Dispose() } }`;
  const cap = extra.PC_JANITOR_CAP_SECONDS;
  const label = `janitor ${trigger || '(default)'}${cap === undefined ? '' : ` cap=${cap}`}`;
  const output = timed(label, () =>
    execute(shellName(), ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', command], undefined,
      { JANITOR_PROOF_SCRIPT: janitor, JANITOR_PROOF_LOCK: heldPath, PC_TEST_JANITOR_TEMP_BASE: root, PC_RUN_SCRATCH: '', PC_TEST_GH_DB: '',
        JANITOR_PROOF_ACTIVE: '', JANITOR_PROOF_HELPER: '', PC_TEST_COMMAND_LINES: 'fixture.exe',
        PC_TEST_JANITOR_NOW: fixtureNow.toISOString(), ...extra }, janitorTimeout));
  if (showTimings) {
    for (const row of output.split(/\r?\n/)) {
      if (/^(?:folder )?time: /.test(row)) console.log(`[${workerData}] ${label} ${row}`);
    }
  }
  return output;
}
function decision(report, dir, word) {
  const row = report.split(/\r?\n/).find(line => line.includes(`${dir} (`));
  assert(row?.includes(word) && /\d+ bytes/.test(row), `missing ${word} and size for ${dir}: ${row || report}`);
  return row;
}
function checkSandboxHandoffTargets() {
  const pcRoot = path.join(profile, 'Downloads', 'voidsworn_test');
  const lane = path.join(pcRoot, 'board_j');
  const checkout = path.join(lane, 'repo');
  const out = path.join(lane, 'issue-2144');
  const sandboxProfile = path.join(root, 'sandbox-profile');
  const sandboxPcRoot = path.join(sandboxProfile, 'Downloads', 'voidsworn_test');
  const sandboxTemp = path.join(sandboxProfile, 'temp');
  for (const dir of [checkout, out, sandboxPcRoot, sandboxTemp]) fs.mkdirSync(dir, { recursive: true });
  shared(['init', out, 'fixture/handoff']);
  shared(['scratch', out], '', '2144');
  const scratchPath = read(path.join(out, 'scratch_path.txt')).trim();
  const code = `
    . (Join-Path $env:ACL_TEST_TOOLS 'sandbox_handoff.ps1') -LibraryOnly
    $hostRoot = $env:ACL_TEST_PC_ROOT
    $sandboxRoot = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
    $out = $env:ACL_TEST_OUT
    $repo = $env:ACL_TEST_REPO
    $scratch = $env:ACL_TEST_SCRATCH
    $scratchRoot = $env:ACL_TEST_SCRATCH_ROOT
    function Expect-Rejection([scriptblock]$action, $message) {
      try { $null = & $action }
      catch { if ($_.Exception.Message -like "*$message*") { return }; throw }
      throw "handoff accepted an unsafe target: $message"
    }
    $targets = Get-SandboxHandoffTargets $out $repo $hostRoot $scratchRoot $scratch '2144'
    if ($targets.PcRoot -ne $hostRoot -or $targets.Repo.FullName -ne $repo -or $targets.Scratch.FullName -ne $scratch) {
      throw 'did not resolve the locked host run'
    }
    Expect-Rejection { Get-SandboxHandoffTargets $out $repo $sandboxRoot $scratchRoot $scratch '2144' } 'active checkout'
    Expect-Rejection { Get-SandboxHandoffTargets $out $repo $hostRoot $env:PC_RUN_TEMP $scratch '2144' } 'TEMP directory'
    Expect-Rejection { Get-SandboxHandoffTargets $out $repo $hostRoot $scratchRoot $scratch '2145' } 'this issue in the same lane'
    $warmRoot = Join-Path (Split-Path -Parent $hostRoot) 'warm-fixture/voidsworn_test'
    $warmRepo = Join-Path $warmRoot 'slots/slot_gpu_2/repo'
    $warmOut = Join-Path $warmRoot 'board_b/issue-2144'
    $codeOut = Join-Path $warmRoot 'board_j/issue-2144'
    $attempt = Join-Path $warmOut ('slot-' + ('1' * 32))
    $null = [IO.Directory]::CreateDirectory($warmRepo)
    $null = [IO.Directory]::CreateDirectory($attempt)
    $null = [IO.Directory]::CreateDirectory($codeOut)
    [IO.File]::Copy((Join-Path $out 'status.json'), (Join-Path $warmOut 'status.json'))
    $env:CODEX_SLOT_ATTEMPT = $null
    Expect-Rejection { Get-SandboxHandoffTargets $warmOut $warmRepo $warmRoot $scratchRoot $scratch '2144' } 'active checkout'
    $env:CODEX_SLOT_ATTEMPT = $attempt
    Expect-Rejection { Get-SandboxHandoffTargets $codeOut $warmRepo $warmRoot $scratchRoot $scratch '2144' } 'active checkout'
    $receipt = Join-Path $attempt 'slot_repo.txt'
    [IO.File]::WriteAllText($receipt, $repo)
    Expect-Rejection { Get-SandboxHandoffTargets $warmOut $warmRepo $warmRoot $scratchRoot $scratch '2144' } 'did not match its receipt'
    [IO.File]::WriteAllText($receipt, $warmRepo)
    $warm = Get-SandboxHandoffTargets $warmOut $warmRepo $warmRoot $scratchRoot $scratch '2144'
    if ($warm.PcRoot -ne $warmRoot -or $warm.Repo.FullName -ne $warmRepo -or $warm.Scratch.FullName -ne $scratch) {
      throw 'did not resolve the warm checkout for the locked host run'
    }
    if ((Cleanup-Paused) -or -not (Cleanup-Paused $hostRoot)) { throw 'did not read the host pause flag' }
    Expect-Rejection { Remove-CleanupDirectory $targets.Scratch $hostRoot } 'PC pause is active'
    'host handoff targets and pause verified'
  `;
  write(flag, 'GPU not cleared: paused by the Board');
  assert.match(execute(shellName(), ['-NoProfile', '-Command', code], undefined, {
    USERPROFILE: sandboxProfile, PC_RUN_TEMP: sandboxTemp, ACL_TEST_TOOLS: path.dirname(common),
    ACL_TEST_PC_ROOT: pcRoot, ACL_TEST_OUT: out, ACL_TEST_REPO: checkout,
    ACL_TEST_SCRATCH: scratchPath, ACL_TEST_SCRATCH_ROOT: temp,
  }), /host handoff targets and pause verified/);
  fs.unlinkSync(flag);
  assert(fs.existsSync(scratchPath), 'host pause must preserve scratch');
  console.log('PASS runner handoff: distinct host and sandbox roots, locked issue, owned scratch, warm slot receipt, and host pause');
}
function checkProfileCache() {
  const slot = path.join(root, 'work217', 'slot_sonnet', 'repo');
  const out = path.join(root, 'profile-cache-checkout');
  fs.mkdirSync(out);
  const branch = 'fixture/profile-cache';
  shared(['init', out, branch]);
  write(path.join(out, 'validated_issue.json'), JSON.stringify({ body: 'Owner: sonnet\nBrief: below\nDeliver to: tools/pc\n' }));
  const checkout = () => shared(['checkout', slot, out, branch], '', '', {
    PC_TEST_SOURCE: mirror, PC_TEST_MIRROR: path.join(root, 'profile-cache-mirror.git')
  });
  const exclude = path.join(slot, '.git', 'info', 'exclude');
  checkout();
  assert.match(read(exclude), /^\/Microsoft\/\r?$/m);
  // Issue 2091: reuse accepts a unique flat manifest backup and leaves it in place (removal keeps the checkout instead).
  const flatBackup = path.join(slot, 'godot', 'assets', 'ships', 'manifest.json.bak_20261116_120000');
  write(flatBackup, 'installer backup');
  const existing = '# keep this comment\r\n/my-local-pattern/';
  write(exclude, existing);
  checkout();
  assert.match(read(path.join(out, 'result.txt')), /earlier checkout reused in place/);
  assert(fs.existsSync(flatBackup), 'reuse leaves the flat manifest backup in place');
  fs.rmSync(flatBackup, { force: true });
  assert.equal(read(exclude), `${existing}\r\n/Microsoft/\r\n`);
  checkout();
  assert.equal(read(exclude), `${existing}\r\n/Microsoft/\r\n`, 'reused slot appends the pattern only once');

  const cache = 'Microsoft/Windows/PowerShell/ModuleAnalysisCache';
  write(path.join(slot, cache), 'fixture cache');
  write(path.join(slot, 'nested', cache), 'ordinary work');
  git(['-C', slot, 'add', '-A']);
  assert.equal(git(['-C', slot, 'diff', '--cached', '--name-only']), `nested/${cache}`);
  assert.equal(read(path.join(slot, cache)), 'fixture cache');

  const outside = `${slot}-sibling`;
  const inClone = path.join(slot, 'profile');
  const cases = [
    ['empty', null, null, ['LOCALAPPDATA', 'PSModuleAnalysisCachePath']],
    ['inside', windows ? inClone.toUpperCase() : inClone, `./unused/../${cache}`, ['LOCALAPPDATA', 'PSModuleAnalysisCachePath']],
    ['only-local', slot, path.join(outside, 'cache'), ['LOCALAPPDATA']],
    ['only-cache', outside, path.join(slot, cache), ['PSModuleAnalysisCachePath']],
    ['outside', outside, path.join(outside, 'cache'), []]
  ];
  const seenScratch = new Set();
  for (const [name, local, moduleCache, redirected] of cases) {
    const run = path.join(root, 'profile-' + name);
    fs.mkdirSync(run);
    shared(['init', run, branch]);
    shared(['scratch', run, slot], '', '', { LOCALAPPDATA: local, PSModuleAnalysisCachePath: moduleCache });
    const scratchPath = read(path.join(run, 'scratch_path.txt')).trim();
    assert.equal(path.dirname(scratchPath), temp);
    assert(!seenScratch.has(scratchPath));
    seenScratch.add(scratchPath);
    const values = {
      LOCALAPPDATA: path.join(scratchPath, 'LocalAppData'),
      PSModuleAnalysisCachePath: path.join(scratchPath, 'ModuleAnalysisCache')
    };
    const settings = redirected.map(key => `${key}=${values[key]}`);
    assert.deepEqual(read(path.join(run, 'profile_env.txt')).split(/\r?\n/).filter(Boolean), settings, name);
    const log = read(path.join(run, 'result.txt')).split(/\r?\n/).filter(line => line.startsWith('run profile cache: '));
    assert.deepEqual(log, ['run profile cache: ' + (settings.join(', ') || 'kept inherited paths')]);
    if (redirected.includes('LOCALAPPDATA')) assert(fs.statSync(values.LOCALAPPDATA).isDirectory());
  }
  console.log('PASS runner profile caches: per-run redirects and append-only slot excludes on clone and reuse');
}
function initMirror() {
  git(['init', '--bare', '-q', mirror]);
  const blob = git(['--git-dir', mirror, 'hash-object', '-w', '--stdin'], 'shared file\n');
  const tree = git(['--git-dir', mirror, 'mktree'], `100644 blob ${blob}\ttracked.txt\n`);
  const author = 'author Fixture <fixture@example.invalid> 1700000000 +0000\ncommitter Fixture <fixture@example.invalid> 1700000000 +0000';
  const commit = (dir, message, parent = '') => git(['--git-dir', dir, 'hash-object', '-t', 'commit', '-w', '--stdin'],
    `tree ${tree}\n${parent ? `parent ${parent}\n` : ''}${author}\n\n${message}\n`);
  const main = commit(mirror, 'shared history');
  git(['--git-dir', mirror, 'update-ref', 'refs/heads/main', main]);
  git(['--git-dir', mirror, 'symbolic-ref', 'HEAD', 'refs/heads/main']);
  return { main, commit };
}
function checkRunnerCleanup() {
  const other = path.join(temp, 'voidsworn-run-other');
  write(path.join(other, 'proof.txt'), 'unrelated scratch');
  const real = start('checked');
  const insufficient = [
    ['dry', { push: 'dry' }], ['test-push', { push: 'test' }],
    ['partial', { partial: 'agent interrupted' }], ['failed-checks', { checks: '0' }],
    ['unconfirmed', { confirmed: false }], ['mismatched-path', { selected: other }]
  ];
  for (const [name, options] of insufficient) {
    const run = start(name);
    finish(run, options);
    keep(run);
  }
  const swapped = start('swapped');
  const original = path.join(temp, 'original-scratch');
  fs.renameSync(swapped.scratch, original);
  write(path.join(swapped.scratch, 'nested', 'proof.txt'), 'replacement folder');
  assert.match(finish(swapped), /run scratch kept: .*ownership token file is missing/);
  assert.equal(read(path.join(swapped.scratch, 'nested', 'proof.txt')), 'replacement folder');
  assert.equal(read(path.join(original, 'nested', 'proof.txt')), 'swapped');
  const changed = start('changed-token');
  fs.copyFileSync(path.join(original, ownerFile), path.join(changed.scratch, ownerFile));
  assert.match(finish(changed), /run scratch kept: .*ownership token file changed/);
  keep(changed);
  fs.mkdirSync(board);
  const { main, commit } = initMirror();
  makeCopy('repo', 1);
  const rebuildable = makeCopy('repo-kept-caches', 1);
  write(path.join(rebuildable, '.git', 'info', 'exclude'), '/godot/.godot/\n');
  write(path.join(rebuildable, 'godot', '.godot', 'test.cache'), 'rebuildable');
  const clean = makeCopy('repo-kept-clean', 2);
  const dirty = makeCopy('repo-kept-untracked', 3);
  write(path.join(dirty, 'work.txt'), 'local work');
  const staged = makeCopy('repo-kept-staged', 4);
  write(path.join(staged, 'staged.txt'), 'staged work');
  git(['-C', staged, 'add', 'staged.txt']);
  const history = makeCopy('repo-kept-history', 4);
  const local = commit(path.join(history, '.git'), 'local work in a commit', main);
  git(['-C', history, 'update-ref', 'refs/heads/main', local]);
  const invalid = path.join(board, 'repo-kept-invalid');
  write(path.join(invalid, 'proof.txt'), 'same name, no Git checkout');
  fs.utimesSync(invalid, new Date(2020, 0, 1), new Date(2020, 0, 1));
  const linked = makeCopy('repo-kept-linked', 5);
  fs.symlinkSync(other, path.join(linked, 'external'), windows ? 'junction' : 'dir');
  const newest = makeCopy('repo-kept-newest', 28);
  // The Board keep list also binds the runner's end-of-job cleanup, not only the janitor (Artoo on PR 1277).
  const listedClean = makeCopy('repo-kept-listed', 2);
  write(path.join(path.dirname(flag), 'janitor_keep.txt'), `# held by the Board\n${listedClean}\n`);
  const noncandidate = makeCopy('repo-clone-failed-older', 1);
  // Files created at the top of a kept checkout also change its directory timestamp.
  fs.utimesSync(newest, new Date(2030, 0, 1), new Date(2030, 0, 1));
  const boardPaused = start('board-paused');
  write(flag, 'GPU not cleared: paused by the Board at 12:30');
  assert.match(finish(boardPaused, { checkout: repo }), /cleanup skipped during the PC pause/);
  assert(fs.existsSync(rebuildable) && fs.existsSync(clean));
  keep(boardPaused);
  write(flag, 'GPU cleared');
  const log = finish(real, { checkout: repo });
  assert.match(log, /run scratch removed/);
  assert(!fs.existsSync(real.scratch));
  assert(!fs.existsSync(rebuildable) && !fs.existsSync(clean), log);
  assert.match(log, /kept checkout removed \(rebuildable\): .*repo-kept-caches/);
  assert.match(log, /kept checkout removed \(rebuildable\): .*repo-kept-clean/);
  assert.match(log, /kept checkout retained \(newest\): .*repo-kept-newest/);
  assert.match(log, /repo-kept-history.*local history not in fetched mirror/);
  assert.match(log, /repo-kept-untracked.*working tree needs keeping/);
  assert.match(log, /repo-kept-staged.*working tree needs keeping/);
  assert.match(log, /repo-kept-invalid.*not a standalone checkout/);
  assert.match(log, /repo-kept-linked.*linked path/);
  assert.match(log, /repo-kept-listed.*kept: on the Board keep list/);
  assert.equal(git(['-C', history, 'rev-parse', 'HEAD']), local);
  assert.equal(read(path.join(dirty, 'work.txt')), 'local work');
  assert.equal(read(path.join(staged, 'staged.txt')), 'staged work');
  assert.equal(read(path.join(invalid, 'proof.txt')), 'same name, no Git checkout');
  assert.equal(read(path.join(other, 'proof.txt')), 'unrelated scratch');
  for (const dir of [repo, newest, noncandidate, linked, listedClean]) assert(fs.existsSync(dir), dir);
  const firstFail = start('first-fail', '201');
  assert.match(finish(firstFail, { code: '6' }), /kept for a retry for one day/);
  keep(firstFail);
  const timeout = start('timed-out', '201');
  assert.match(finish(timeout, { code: '124', partial: 'CEILING' }), /older failed run scratch removed/);
  assert(!fs.existsSync(firstFail.scratch));
  keep(timeout);
  const unchanged = start('unchanged', '201');
  assert.match(finish(unchanged, { code: '7' }), /run scratch removed/);
  assert(!fs.existsSync(unchanged.scratch));
  keep(timeout);
  const pausedFailure = start('paused-failure', '201');
  write(flag, 'GPU not cleared: paused by the Board at 12:30');
  assert.match(finish(pausedFailure, { partial: 'agent interrupted' }), /cleanup skipped during the PC pause/);
  keep(pausedFailure);
  keep(timeout);
  write(flag, 'GPU cleared');
  console.log('PASS runner cleanup: scratch ownership, failed-run retention, pause, and rebuildable kept checkouts');
}

function checkJanitorResume() {
  const resumeProfile = path.join(root, 'resume-profile');
  const pc = path.join(resumeProfile, 'Downloads', 'voidsworn_test');
  const preview = () => scanJanitor('--dry-run', lockPath, { USERPROFILE: resumeProfile });
  // Resume only needs real candidate names in ordinal order. Fresh folders avoid relay and checkout proofs.
  for (const name of ['opus1211_run6', 'opus1396relay', 'opus1373probe2', 'opus1434o', 'pt1120c']) scratch(pc, name, 1);
  const resumeFile = path.join(pc, 'janitor_resume.txt');
  const ordinalTwin = scratch(pc, 'opus12110', 1);
  const jobTimes = report => report.split(/\r?\n/).filter(l => l.startsWith('folder time: ' + pc + path.sep)).map(l => l.slice(13).replace(/ \d+ s$/, ''));
  // Each resumed scan must use the same inventory as the baseline.
  const allJobs = jobTimes(preview());
  assert(allJobs.includes(ordinalTwin), 'the baseline holds the new folder: ' + allJobs);
  assert(allJobs.includes(path.join(pc, 'opus1396relay')) && allJobs.length > 5, 'every job folder has a folder time line in test mode: ' + allJobs);
  write(resumeFile, 'root opus1396relay\r\n');
  const resumed = jobTimes(preview());
  assert.equal(resumed[0], path.join(pc, 'opus1396relay'), 'the job folders start at the resume name: ' + resumed);
  assert.deepEqual([...resumed].sort(), [...allJobs].sort(), 'and wrap around to reach every job folder once');
  assert.equal(read(resumeFile), 'root opus1396relay\r\n', 'a dry run leaves the resume file as it was');
  // Review of PR 1592: one ordering for the walk and the lookup. Sort-Object put opus1211_run6 before opus12110 while the
  // ordinal lookup judged it greater, so a cursor at opus12110 restarted at opus1211_run6.
  write(resumeFile, 'root opus12110\r\n');
  const resumedAt = jobTimes(preview());
  assert.equal(resumedAt[0], ordinalTwin, 'an exact resume name starts there: ' + resumedAt);
  assert.deepEqual([...resumedAt].sort(), [...allJobs].sort());
}

function checkJanitorCleanup() {
  const { main, commit } = initMirror();
  const pc = path.dirname(flag);
  const laneB = path.join(pc, 'board_b');
  fs.mkdirSync(laneB, { recursive: true });
  const caches = makeCopy('repo-kept-r336', 1, laneB);
  const generatedShip = 'godot/gen/ships/cache 1.scn';
  const ignored = ['godot/campaign/test/out/c1.jsonl', 'godot/audio/build/test.gd.uid',
    'godot/scenes/campaign/test.gd.uid', '.onboarding_checks/build.txt', generatedShip,
    'godot/assets/ships/manifest.bak_1/manifest.json', 'godot/.stage7-replaced-1/previous/test.glb'];
  const rules = ['godot/campaign/test/out/', 'godot/**/*.uid', '.onboarding_checks/', 'godot/gen/', 'godot/assets/ships/*/'];
  write(path.join(caches, '.git', 'info', 'exclude'), rules.join('\n') + '\n');
  for (const file of ignored) write(path.join(caches, file), 'generated cache');
  write(path.join(pc, 'build', generatedShip), 'generated cache');
  const localHistory = makeCopy('repo-kept-local-history', 2, laneB);
  const unpushed = commit(path.join(localHistory, '.git'), 'local history for janitor', main);
  git(['-C', localHistory, 'update-ref', 'refs/heads/main', unpushed]);
  git(['-C', localHistory, 'update-ref', 'refs/heads/main', main]);
  const laneNewest = makeCopy('repo-kept-newest', 30, laneB);
  fs.utimesSync(laneNewest, new Date(2030, 0, 1), new Date(2030, 0, 1));
  // Recent Git bookkeeping must affect neither the three-hour nor the one-day cutoff.
  const oldCopies = [caches, localHistory];
  for (const dir of oldCopies) {
    dateTree(dir, 26);
    dated(path.join(dir, '.git', 'index'), 1);
    dated(path.join(dir, '.git', 'logs', 'HEAD'), 1);
    const fetchHead = path.join(dir, '.git', 'FETCH_HEAD');
    write(fetchHead, `${main}\t\tfixture main\n`);
    dated(fetchHead, 1);
  }
  // The default-trigger proof needs these same two checkout decisions, not a second scan of every fixture.
  const beforeScan = oldCopies.map(checkoutSnapshot);
  const secondDry = scanJanitor();
  assert.match(secondDry, /^janitor dry run at /m, 'no trigger must default to a preview');
  assert.deepEqual(oldCopies.map(checkoutSnapshot), beforeScan);

  // Issue 2091: the repo .gitignore ignores a flat manifest backup, and it is unique, so the janitor keeps that checkout.
  // Reuse accepts the same file (the profile cache check above covers that).
  const flatBackup = makeCopy('repo-kept-flat-backup', 2, laneB);
  write(path.join(flatBackup, '.git', 'info', 'exclude'), 'godot/assets/ships/manifest.json.bak_*\n');
  write(path.join(flatBackup, 'godot/assets/ships/manifest.json.bak_20261116_120000'), 'installer backup');
  dateTree(flatBackup, 26);
  // parity_campaign.bat sends each seed to golden_campaign.js and writes the log itself.
  // Test the two outputs separately, using the actual checkout's ignore rules as evidence.
  const checkout = path.resolve(__dirname, '../../..');
  const campaignOutput = (name, file, ignore) => {
    assert.equal(git(['-C', checkout, 'check-ignore', '--', file]), file);
    const dir = makeCopy(`repo-kept-${name}`, 2, laneB);
    write(path.join(dir, '.git', 'info', 'exclude'), `${ignore}\n`);
    write(path.join(dir, file), 'campaign parity fixture');
    dateTree(dir, 8);
    return dir;
  };
  const golden = campaignOutput('campaign-golden', 'godot/campaign/test/golden/c1.jsonl', '/godot/campaign/test/golden/');
  const parityLog = campaignOutput('campaign-log', 'godot/campaign/test/parity_campaign_log.txt', '/godot/campaign/test/parity_campaign_log.txt');
  const goldenNotes = campaignOutput('campaign-notes', 'godot/campaign/test/golden/notes.md', '/godot/campaign/test/golden/');
  const localWork = ['CODEX_TASK.md', 'contrib/notes.txt', 'rebuild.bat', 'notes.md', 'shot.png'].map((file, i) => {
    const dir = makeCopy(`repo-kept-untracked-work-${i}`, 2, laneB);
    write(path.join(dir, file), 'work to keep');
    dateTree(dir, 8);
    return dir;
  });
  const wrongGen = makeCopy('repo-kept-wrong-gen', 2, laneB);
  write(path.join(wrongGen, '.git', 'info', 'exclude'), 'godot/gen/\n');
  write(path.join(wrongGen, 'godot/gen/proof.uid'), 'local');
  write(path.join(pc, 'build/godot/gen/proof.uid'), 'other');
  // Issue 1180 run 7: the copy's differing gen file is newer than the build's, so it is not superseded and is kept.
  // The never-touch fixtures later re-date pc/build, so the build times are applied just before the first scan.
  const buildTimes = [[path.join(pc, 'build/godot/gen/proof.uid'), 40]];
  // A differing ship or gen file counts as rebuildable for removal only when the shared build holds the same file written
  // strictly later (superseded). Newer copies, files missing from the build and untrusted times keep the copy.
  function shipCopy(name, file, copyHours, buildHours, ignore = 'godot/assets/ships/*/', bytes = `${name} copy bake`) {
    const dir = makeCopy(`repo-kept-${name}`, 2, laneB);
    write(path.join(dir, '.git', 'info', 'exclude'), `${ignore}\n`);
    write(path.join(dir, file), bytes);
    dateTree(dir, 26);
    if (copyHours !== null) dated(path.join(dir, file), copyHours);
    if (buildHours !== null) {
      write(path.join(pc, 'build', file), `${name} installed bake, longer`);
      buildTimes.push([path.join(pc, 'build', file), buildHours]);
    }
    return dir;
  }
  const shipSuperseded = shipCopy('ship-superseded', 'godot/assets/ships/T1_11/T1_11.glb', 26, 10);
  // The same superseded bytes in a second lane copy are stored once (Board, Nov 20).
  const shipSupersededTwin = shipCopy('ship-superseded-twin', 'godot/assets/ships/T1_11/T1_11.glb', 26, 10, undefined, 'ship-superseded copy bake');
  const genSuperseded = shipCopy('gen-superseded', 'godot/gen/manifest.json', 26, 10, 'godot/gen/');
  const shipNewer = shipCopy('ship-newer', 'godot/assets/ships/T2_11/T2_11.glb', 26, 40);
  // Run 8: a worktree whose folder is gone is prunable and shares nothing; a live one keeps the checkout.
  const worktreeCopy = (name, keepLive) => {
    const dir = makeCopy(`repo-kept-${name}`, 2, laneB);
    const extra = path.join(root, `${name}-extra`);
    git(['-C', dir, 'worktree', 'add', '-q', '--detach', extra]);
    if (!keepLive) fs.rmSync(extra, { recursive: true, force: true });
    dateTree(dir, 26);
    return dir;
  };
  const worktreeStale = worktreeCopy('worktree-stale', false);
  const worktreeLive = worktreeCopy('worktree-live', true);
  // Run 8: a damage glb with no build twin, while the build holds the same ship code installed later.
  const shipNoTwin = shipCopy('ship-no-twin', 'godot/assets/ships/T5_11/T5_11_damage.glb', 26, null);
  write(path.join(pc, 'build', 'godot/assets/ships/T5_11/T5_11.glb'), 'T5_11 reinstalled');
  buildTimes.push([path.join(pc, 'build', 'godot/assets/ships/T5_11/T5_11.glb'), 10]);
  // A gen file with no build twin, while the build's gen was regenerated later (gen/manifest.json newer): R8 dry run 2.
  const genNoTwin = shipCopy('gen-no-twin', 'godot/gen/damage/D9_11_damage.scn', 26, null, 'godot/gen/');
  const shipMissing = shipCopy('ship-missing', 'godot/assets/ships/T3_11/T3_11.glb', 26, null);
  const shipOldTime = shipCopy('ship-old-time', 'godot/assets/ships/T4_11/T4_11.glb', null, 10);
  fs.utimesSync(path.join(shipOldTime, 'godot/assets/ships/T4_11/T4_11.glb'), new Date(Date.UTC(1990, 0, 1)), new Date(Date.UTC(1990, 0, 1)));
  const edited = makeCopy('repo-kept-hand-edit', 2, laneB);
  write(path.join(edited, 'tracked.txt'), 'hand edit');
  const trashUntracked = makeCopy('repo-kept-untracked', 2, laneB);
  write(path.join(trashUntracked, 'notes.txt'), 'hand notes');
  const trashStaged = makeCopy('repo-kept-staged', 2, laneB);
  write(path.join(trashStaged, 'notes.txt'), Buffer.from([0, 1, 2]));
  git(['-C', trashStaged, 'add', 'notes.txt']);
  write(path.join(trashStaged, 'notes.txt'), Buffer.from([0, 1, 3]));
  const invalidRepo = path.join(laneB, 'repo-kept-unreadable');
  write(path.join(invalidRepo, 'proof.txt'), 'unreadable checkout');
  const failedSalvage = makeCopy('repo-kept-failed-salvage', 2, laneB);
  makeCopy('nested', 2, failedSalvage);
  for (const dir of [trashUntracked, trashStaged, wrongGen, invalidRepo, failedSalvage]) dateTree(dir, 26);
  dateTree(edited, 8);
  const newLaneKeeps = ['board_e', 'board_f', 'board_g', 'board_h', 'board_i', 'board_j', 'board_k', 'board_l'].map(lane => {
    const dir = path.join(pc, lane, 'repo-kept-newest');
    write(path.join(dir, 'tracked.txt'), lane);
    return dir;
  });

  const ownerName = (issue, char) => `voidsworn-run-${issue}-${char.repeat(32)}`;
  const oldOwned = scratch(temp, ownerName(301, 'a'), 4);
  const activeOwned = scratch(temp, ownerName(302, 'b'), 4);
  const oldRetry = scratch(temp, ownerName(303, 'c'), 26);
  const freshRetry = scratch(temp, ownerName(304, 'd'), 4);
  const tokenOnly = scratch(temp, 'owned-tool-output', 4);
  // The Board keep list (issue 1180, Nov 20): an owned scratch that would otherwise go stays when listed by exact path.
  const boardKept = scratch(temp, ownerName(309, 'a'), 26);
  markOwned(boardKept, 26);
  write(path.join(pc, 'janitor_keep.txt'), `\uFEFF# held on purpose by the Board\r\n${boardKept}\r\n${path.join(pc, 'opus1396kept')}\r\n\r\n`);
  for (const dir of [oldOwned, activeOwned, oldRetry, freshRetry, tokenOnly]) markOwned(dir, 26);
  for (const [dir, hours] of [[oldRetry, 25], [freshRetry, 4]]) {
    const marker = path.join(dir, '.voidsworn-run-failed');
    write(marker, '');
    dated(marker, hours);
    dated(dir, 26);
  }
  const lookalikes = ['issue-notes', 'voidsworn-parity-x', 'stage7-checked-x', 'tune2-old',
    'voidsworn-parity-issue-302-copy'].map(name => scratch(temp, name, 4));
  function recordScratch(issue, dir, extra = {}) {
    write(path.join(laneB, `issue-${issue}`, 'status.json'), JSON.stringify({
      status: 'failed', scratch: { path: dir, ...extra }
    }));
  }
  // The runner records the token and the folder's creation time in .NET ticks (runner_common.ps1 'scratch').
  const createdTicks = dir => String(fs.statSync(dir, { bigint: true }).birthtimeNs / 100n + 621355968000000000n);
  function recordOwned(issue, dir, token, extra = {}) {
    markOwned(dir, 4, token);
    recordScratch(issue, dir, { token, created: createdTicks(dir), ...extra });
  }
  const recordedFull = scratch(temp, 'voidsworn-parity-recorded', 4);
  recordOwned(305, recordedFull, 'a'.repeat(32));
  const recordedActive = scratch(temp, 'recorded-active-output', 4);
  recordOwned(302, recordedActive, 'b'.repeat(32));
  // Path-only record (Artoo, PR 1252): no token or creation time, so it proves nothing.
  const pathOnly = scratch(temp, 'recorded-path-only', 4);
  recordScratch(312, pathOnly);
  // A finished record that outlived its folder: a new folder at the same path has no token, or a different birth.
  const survivorBare = scratch(temp, 'recorded-survivor-bare', 4);
  recordScratch(313, survivorBare, { token: 'c'.repeat(32), created: '638000000000000000' });
  const survivorCopied = scratch(temp, 'recorded-survivor-copied', 4);
  markOwned(survivorCopied, 4, 'd'.repeat(32));
  recordScratch(314, survivorCopied, { token: 'd'.repeat(32), created: String(BigInt(createdTicks(survivorCopied)) - 36000000000n) });
  const replaced = scratch(temp, 'stage7-checked-replaced', 4);
  markOwned(replaced, 4);
  recordScratch(311, replaced, { token: 'e'.repeat(32), created: createdTicks(replaced) });
  const recent = scratch(temp, 'issue-306-recent', 2);
  markOwned(recent, 2);
  // Issue 1180 run 8: a helper folder goes after a day only when every out file is a blob committed on a board/pc-out
  // relay branch (a loose blob is not a receipt, Artoo on PR 1266) and everything else is a rebuildable checkout.
  git(['init', '-q', '--bare', legacyOrigin]);
  let relays = 0;
  const relay = (...files) => {
    const entries = files.map((file, i) =>
      `100644 blob ${git(['--git-dir', mirror, 'hash-object', '-w', '--no-filters', file])}\tf${i}`).join('\n') + '\n';
    const tree = git(['--git-dir', mirror, 'mktree'], entries);
    const receipt = git(['--git-dir', mirror, 'hash-object', '-t', 'commit', '-w', '--stdin'],
      `tree ${tree}\nauthor relay <relay@example.invalid> 0 +0000\ncommitter relay <relay@example.invalid> 0 +0000\n\nrelay\n`);
    const ref = 'refs/heads/board/pc-out-fixture' + relays++;
    git(['--git-dir', mirror, 'update-ref', ref, receipt]);
    git(['--git-dir', mirror, 'push', '-q', legacyOrigin, ref]);
  };
  const opus = scratch(pc, 'opus901out1', 73);
  relay(path.join(opus, 'nested', 'proof.txt'));
  dateTree(opus, 73);
  const recentOpus = scratch(pc, 'opus902', 71);
  const helperFolder = (name, files) => {
    const dir = path.join(pc, name);
    for (const [file, text] of Object.entries(files)) write(path.join(dir, file), text);
    return dir;
  };
  // helper_clone's own top-level files (lease, attempt, commit, copy record) never keep a folder (PR 1275).
  const helperRelayed = helperFolder('opus905', { 'out/result.txt': 'opus905 result relayed', '.voidsworn-run-active': '',
    'attempt.txt': `${'9'.repeat(32)}\n`, 'repo_commit.txt': `${'a'.repeat(40)}\n`, 'ships_copied.txt': '' });
  relay(path.join(helperRelayed, 'out', 'result.txt'));
  makeCopy('repo', 2, helperRelayed);
  dateTree(helperRelayed, 30);
  const helperUnrelayed = helperFolder('opus903', { 'out/result.txt': 'opus903 result relayed', 'out/shot.png': 'opus903 picture too big to relay' });
  relay(path.join(helperUnrelayed, 'out', 'result.txt'));
  // DRY3 on the PC spent about 250 s per opus1434 folder hashing 2 GB videos: a file over GitHub's 100 MB limit is never
  // on a relay branch, so it counts as not relayed without being read (a sparse file here).
  const helperHuge = path.join(helperUnrelayed, 'out', 'capture.avi');
  fs.writeFileSync(helperHuge, ''); fs.truncateSync(helperHuge, 101 * 1024 * 1024);
  dateTree(helperUnrelayed, 30);
  const helperLoose = helperFolder('opus906', { 'out/result.txt': 'opus906 loose blob only' });
  git(['--git-dir', mirror, 'hash-object', '-w', '--no-filters', path.join(helperLoose, 'out', 'result.txt')]);
  dateTree(helperLoose, 30);
  const helperSibling = helperFolder('opus907', { 'out/result.txt': 'opus907 result relayed', 'work.blend': 'opus907 working file' });
  relay(path.join(helperSibling, 'out', 'result.txt'));
  dateTree(helperSibling, 30);
  const helperNoOut = scratch(pc, 'opus904', 30);
  // A helper with a relayed result and a stamped attempt below. Its held lease guards both checkout cleanup paths.
  const helperLeased = helperFolder('opus910', { 'out/result.txt': 'opus910 result relayed', '.voidsworn-run-active': '' });
  relay(path.join(helperLeased, 'out', 'result.txt'));
  makeCopy('repo', 2, helperLeased);
  dateTree(helperLeased, 30);
  // A relayed helper whose clone holds an older ship file that differs from the newer shared copy: no archive on this path,
  // so the folder is kept (Artoo on PR 1266).
  const helperShip = helperFolder('opus908', { 'out/result.txt': 'opus908 result relayed' });
  relay(path.join(helperShip, 'out', 'result.txt'));
  const helperShipRepo = makeCopy('repo', 2, helperShip);
  write(path.join(helperShipRepo, '.git', 'info', 'exclude'), 'godot/assets/ships/*/\n');
  write(path.join(helperShipRepo, 'godot/assets/ships/T6_11/T6_11.glb'), 'opus908 older unique bake');
  write(path.join(pc, 'build', 'godot/assets/ships/T6_11/T6_11.glb'), 'T6_11 newer shared bake, different');
  buildTimes.push([path.join(pc, 'build', 'godot/assets/ships/T6_11/T6_11.glb'), 10]);
  dateTree(helperShip, 30);
  // Artoo on PR 1592 (cd20c292): a checkout inside out is not hashed as a result but must still pass the Git proof. Every
  // real result relayed; the nested checkout holds an unsaved file (opus1396n) or an unpushed commit (opus1396u): the
  // whole folder and the work survive.
  const nestDirty = helperFolder('opus1396n', { 'out/result.txt': 'opus1396n result relayed' });
  relay(path.join(nestDirty, 'out', 'result.txt'));
  const nestDirtyRepo = makeCopy('repo', 2, path.join(nestDirty, 'out'));
  write(path.join(nestDirtyRepo, 'notes.txt'), 'unsaved notes in a nested checkout');
  dateTree(nestDirty, 30);
  // Review of PR 1592: a ship job's clone waits for its publish; the janitor never removes it, whole folder or checkout.
  const shipJob = helperFolder('opus1396s', { 'out/result.txt': 'start S5 T9_11 opus/issue-1396 Sun 11/22/2026 1:00\r\ndone PASS\r\nall done\r\n' });
  relay(path.join(shipJob, 'out', 'result.txt'));
  const shipClone = makeCopy('repo', 2, shipJob);
  dateTree(shipJob, 30);
  const nestLocal = helperFolder('opus1396u', { 'out/result.txt': 'opus1396u result relayed' });
  relay(path.join(nestLocal, 'out', 'result.txt'));
  const nestLocalRepo = makeCopy('repo', 2, path.join(nestLocal, 'out'));
  const nestUnpushed = commit(path.join(nestLocalRepo, '.git'), 'unpushed work in a nested checkout', main);
  git(['-C', nestLocalRepo, 'update-ref', 'refs/heads/main', nestUnpushed]);
  dateTree(nestLocal, 30);
  // A relayed helper whose clone has a live external worktree (it could hold staged-only work under the clone's .git).
  const helperWorktree = helperFolder('opus909', { 'out/result.txt': 'opus909 result relayed' });
  relay(path.join(helperWorktree, 'out', 'result.txt'));
  const helperWorktreeRepo = makeCopy('repo', 2, helperWorktree);
  git(['-C', helperWorktreeRepo, 'worktree', 'add', '-q', '--detach', path.join(root, 'opus909-external')]);
  dateTree(helperWorktree, 30);
  // Issue 1396: suffixed job folders (opus1211_run6, opus1434o) and playtest folders (pt1120c) are job folders too. A folder
  // the whole-folder rule keeps (results not relayed) still loses its rebuildable checkouts after 6 hours idle (Artoo on
  // #1396: LOAD15's opus1434o; its unrelayed masters stay). Out files, pictures and logs are never touched.
  const suffixRelayed = helperFolder('opus1211_run6', { 'out/result.txt': 'opus1211_run6 result relayed' });
  relay(path.join(suffixRelayed, 'out', 'result.txt'));
  makeCopy('repo', 2, suffixRelayed);
  dateTree(suffixRelayed, 30);
  const jobKeptOut = helperFolder('opus1434o', { 'out/result.txt': 'opus1434o review clip relayed', 'out/master_A.avi': 'opus1434o unrelayed master', 'run.log': 'opus1434o log' });
  relay(path.join(jobKeptOut, 'out', 'result.txt'));
  const jobKeptRepo = makeCopy('repo', 2, jobKeptOut);
  dateTree(jobKeptOut, 30);
  const playtest = helperFolder('pt1120c', { 'out_A/shot.png': 'pt1120c picture', 'out_A/done.txt': 'FAILED' });
  const playtestRepo = makeCopy('repo_A', 2, path.join(playtest, 'out_A'));
  dateTree(playtest, 30);
  const jobRecent = helperFolder('opus1373probe2', { 'out/shot.png': 'opus1373probe2 picture' });
  const jobRecentRepo = makeCopy('repo', 2, jobRecent);
  dateTree(jobRecent, 4);
  const jobWork = helperFolder('opus1238b', { 'out/shot.png': 'opus1238b picture' });
  const jobWorkRepo = makeCopy('repo', 2, jobWork);
  write(path.join(jobWorkRepo, 'godot', 'bench', 'probe.gd'), 'opus1238b unsaved probe');
  dateTree(jobWork, 30);
  const jobLookalike = scratch(pc, 'opus1396.old', 30);
  const jobCheckoutsGone = [jobKeptRepo, playtestRepo];
  // Board, Nov 22: the janitor runs the job head's relay proof (dropjobs) over PASS attempts that still list checkouts.
  // With no relay branch for this job the proof refuses, so the checkout stays in both runs and the reason is logged.
  const relayAttempt = path.join(pc, 'opus1396relay', 'out_20261122_010101_1');
  write(path.join(relayAttempt, 'done.txt'), 'PASS\r\n');
  write(path.join(relayAttempt, 'checkouts.txt'), `new ${'a'.repeat(40)}\r\n`);
  write(path.join(relayAttempt, 'new', 'godot', 'project.godot'), 'pinned checkout stand-in');
  write(path.join(relayAttempt, 'out_new', 'result.txt'), 'relay fixture result');
  dateTree(path.join(pc, 'opus1396relay'), 30);
  const relayCheckout = path.join(relayAttempt, 'new');
  // Artoo on PR 1592: the relay proof never runs where the janitor's own checks refuse: a Board-kept job folder, and a
  // job whose lease a helper run holds (opus910). Both carry a PASS attempt listing a checkout.
  const relayGuarded = [path.join(pc, 'opus1396kept'), helperLeased].map(dir => {
    const at = path.join(dir, 'out_20261122_020202_2');
    write(path.join(at, 'done.txt'), 'PASS\r\n');
    write(path.join(at, 'checkouts.txt'), `new ${'b'.repeat(40)}\r\n`);
    write(path.join(at, 'new', 'godot', 'project.godot'), 'guarded checkout stand-in');
    dateTree(dir, 30);
    return dir;
  });
  const jobCheckoutsKept = [jobWorkRepo];
  // Older scratch with no ownership token: our tools' exact names, a day untouched, no process naming it.
  const legacyOld = scratch(temp, `voidsworn-run-${'a1'.repeat(16)}`, 30);
  const legacyIssue = scratch(temp, `voidsworn-run-320-${'b2'.repeat(16)}`, 30);
  const legacyParity = scratch(temp, 'voidsworn-parity-Ab3dE9', 30);
  const legacyStage7 = scratch(temp, 'stage7-checked-D20_23-abc_1234', 30);
  const legacyRecent = scratch(temp, `voidsworn-run-${'c3'.repeat(16)}`, 20);
  const legacyLocked = scratch(temp, `voidsworn-run-302-${'d4'.repeat(16)}`, 30);
  const legacyProcess = scratch(temp, `voidsworn-run-${'e5'.repeat(16)}`, 30);
  const legacyLookalike = scratch(temp, 'voidsworn-run-notahexname', 30);
  const linkTarget = path.join(root, 'shared-ships-target');
  write(path.join(linkTarget, 'B16_23.glb'), 'shared ship the link points at');
  const legacyLinked = scratch(temp, `voidsworn-run-${'f6'.repeat(16)}`, 30);
  fs.symlinkSync(linkTarget, path.join(legacyLinked, 'nested', 'ships-link'), 'junction');
  dateTree(legacyLinked, 30);
  // Owned runner scratch with a selftest junction inside (R8 dry run: 26 such folders were kept): the link goes as a link.
  const ownedLinked = scratch(temp, ownerName(308, 'e'), 26);
  fs.symlinkSync(linkTarget, path.join(ownedLinked, 'nested', 'ships-link'), 'junction');
  markOwned(ownedLinked, 26);
  dateTree(ownedLinked, 26);
  // A process naming a longer folder name (this name plus "-other") does not keep this one.
  const legacyNear = scratch(temp, `voidsworn-run-${'b8'.repeat(16)}`, 30);
  const sharedSize = 65536;
  const sharedFile = path.join(legacyOld, 'shared.bin');
  fs.writeFileSync(sharedFile, Buffer.alloc(sharedSize));
  fs.linkSync(sharedFile, path.join(legacyNear, 'shared.bin'));
  dateTree(legacyOld, 30);
  dateTree(legacyNear, 30);
  // A folder another account owns (Codex sandbox scratch) is left in place; the rest goes (R8 dry run: 68 rows unsized).
  const legacyUnreadable = windows || process.getuid?.() === 0 ? '' : scratch(temp, `voidsworn-run-${'a7'.repeat(16)}`, 30);
  const lockedPart = legacyUnreadable && path.join(legacyUnreadable, 'nested', 'sandbox-owned');
  if (legacyUnreadable) {
    write(path.join(lockedPart, 'secret.txt'), 'another account');
    dateTree(legacyUnreadable, 30);
    fs.chmodSync(lockedPart, 0o000);
  }
  const oldStage7 = scratch(temp, 'stage7-checked-old', 4);
  markOwned(oldStage7, 4);
  const liveHelper = scratch(temp, `voidsworn-run-${'f'.repeat(32)}`, 5);
  write(path.join(liveHelper, ownerFile), 'f'.repeat(32));
  const activeMarker = path.join(liveHelper, '.voidsworn-run-active');
  write(activeMarker, '');
  dateTree(liveHelper, 5);
  const invalidOwner = scratch(temp, ownerName(307, 'f'), 26);
  markOwned(invalidOwner, 26, 'invalid token');
  const never = ['build', 'build_e', 'work217', 'repo-mirror-b.git', 'recipe', 'runner_backups', 'opus-nonjob', 'pt112', 'ptx1120']
    .map(name => scratch(pc, name, 26));
  never.push(jobLookalike, jobRecentRepo, relayCheckout);
  never.push(makeCopy('repo', 1, laneB), scratch(temp, 'ordinary-folder', 26), scratch(root, 'issue-910-out-of-scope', 26));
  const work = path.join(pc, 'work217');
  function workCopy(issue, status, hours) {
    const run = path.join(work, `issue-${issue}-openai`, '20260102_031000');
    const out = path.join(run, 'out');
    write(path.join(out, 'status.json'), JSON.stringify({ status, finished: status === 'running' ? '' : '2026-01-02T03:20:00Z' }));
    const dir = makeCopy('repo', 2, run);
    dateTree(dir, hours);
    never.push(out);
    return dir;
  }
  const workClean = workCopy(701, 'checked_push', 5);
  const workLive = workCopy(702, 'running', 25);
  const workLocked = workCopy(302, 'checked_push', 25);
  const workNew = workCopy(704, 'checked_push', 2);
  const workDirty = workCopy(705, 'partial', 26);
  write(path.join(workDirty, 'unfinished.txt'), 'local workhorse note');
  dateTree(workDirty, 26);
  for (const name of ['runner_settings.txt', 'runner_hashes.txt']) {
    const file = path.join(work, name);
    write(file, name);
    never.push(file);
  }
  const salvageRoot = path.join(pc, 'salvage');
  const previousBackup = path.join(salvageRoot, 'earlier', 'proof.txt');
  write(previousBackup, 'keep prior backups');
  never.push(previousBackup);

  function runJanitor(trigger = '', heldPath = lockPath, extra = {}) {
    return scanJanitor(trigger, heldPath, {
      JANITOR_PROOF_ACTIVE: activeMarker, JANITOR_PROOF_HELPER: path.join(helperLeased, '.voidsworn-run-active'),
      PC_TEST_COMMAND_LINES: `fixture.exe --work "${legacyProcess}${path.sep}nested"\nfixture.exe ${legacyNear}-other`, ...extra
    });
  }
  const recover = [localHistory, trashUntracked, trashStaged, workDirty];
  const remove = [caches, golden, parityLog, shipSuperseded, shipSupersededTwin, genSuperseded, shipNoTwin, genNoTwin, worktreeStale, oldOwned, oldRetry, tokenOnly, recordedFull, opus, helperRelayed,
    legacyOld, legacyIssue, legacyParity, legacyStage7, legacyLinked, ownedLinked, legacyNear, oldStage7, workClean, suffixRelayed, ...jobCheckoutsGone, ...recover];
  const preserve = [boardKept, worktreeLive, flatBackup, helperLeased, helperUnrelayed, helperLoose, helperSibling, helperShip, helperWorktree, helperNoOut, nestDirty, nestLocal, nestDirtyRepo, nestLocalRepo, shipJob, shipClone, jobKeptOut, playtest, jobRecent, jobWork, ...jobCheckoutsKept, legacyRecent, legacyLocked, legacyProcess, legacyLookalike, edited, laneNewest, wrongGen, shipNewer, shipMissing, shipOldTime, invalidRepo, goldenNotes, ...localWork, activeOwned, recordedActive, pathOnly, survivorBare,
    ...lookalikes, replaced, ...(windows ? [survivorCopied] : []), freshRetry, recent, recentOpus, invalidOwner, liveHelper, workLive, workLocked, workNew];
  function checkoutSnapshot(dir) {
    const files = ['tracked.txt', '.git/index', '.git/logs/HEAD', '.git/FETCH_HEAD'];
    return files.map(file => {
      const full = path.join(dir, file);
      return { bytes: fs.readFileSync(full), modified: fs.statSync(full, { bigint: true }).mtimeNs };
    });
  }
  for (const [file, hours] of buildTimes) dated(file, hours);
  const dry = runJanitor('--dry-run');
  assert.deepEqual(oldCopies.map(checkoutSnapshot), beforeScan);
  for (const dir of oldCopies) {
    assert.equal(decision(secondDry, dir, 'would remove'), decision(dry, dir, 'would remove'));
  }
  for (const dir of remove) {
    decision(dry, dir, 'would remove');
    assert(fs.existsSync(dir), `dry-run preview removed ${dir}`);
  }
  for (const dir of newLaneKeeps) assert(dry.includes(`kept checkout retained (newest): ${dir} (`), `janitor skipped ${dir}`);
  // Stamped attempts are decided independently, with no size decision for the parent job folder.
  for (const dir of preserve.filter(dir => dir !== helperLeased)) decision(dry, dir, dir.startsWith(temp + path.sep) || /[\\/](?:opus\d+|pt\d{4})[^\\/]*$/.test(dir) ? 'would keep' : (jobCheckoutsKept.includes(dir) ? 'retained' : 'kept'));
  for (const dir of lookalikes) {
    assert.match(decision(dry, dir, 'would keep'), /name match without owner record/);
  }
  assert.match(decision(dry, recordedActive, 'would keep'), /issue #302 lock is held/);
  assert.match(decision(dry, replaced, 'would keep'), /ownership token differs from runner status/);
  for (const [dir, file] of [[shipSuperseded, 'godot/assets/ships/T1_11/T1_11.glb'], [genSuperseded, 'godot/gen/manifest.json']]) {
    assert(dry.split(/\r?\n/).some(line => line.startsWith(`superseded by the shared build: ${file} (copy `) && /bytes; build .* bytes\)$/.test(line)),
      `superseded call for ${dir} must log both times and sizes`);
  }
  // Artoo, PR 1260: an older ignored GLB with unique bytes and a newer, different same-name build file is only nominated;
  // it is archived and read back before its checkout goes.
  assert.match(decision(dry, shipSuperseded, 'would remove'), /after checked archive of 1 superseded ship or gen files, \d+ bytes/);
  assert.match(decision(dry, genSuperseded, 'would remove'), /after checked archive of 1 superseded ship or gen files/);
  assert.match(decision(dry, worktreeLive, 'retained'), /checkout may be shared with another worktree: /);
  assert.match(decision(dry, shipNoTwin, 'would remove'), /after checked archive of 1 superseded ship or gen files/);
  assert.match(decision(dry, genNoTwin, 'would remove'), /after checked archive of 1 superseded ship or gen files/);
  assert.match(dry, /superseded by the shared build: godot\/gen\/damage\/D9_11_damage\.scn \(copy .*; no build twin; build gen regenerated /);
  assert.match(dry, /superseded by the shared build: godot\/assets\/ships\/T5_11\/T5_11_damage\.glb \(copy .*; no build twin; ship T5_11 installed /);
  assert.match(decision(dry, shipNewer, 'retained'), /shared ship copy could not be verified/);
  assert.match(dry, /copy is not older than the shared build, kept: godot\/assets\/ships\/T2_11\/T2_11\.glb \(copy /);
  assert.match(decision(dry, shipMissing, 'retained'), /shared ship copy could not be verified/);
  assert.match(decision(dry, shipOldTime, 'retained'), /shared ship copy could not be verified/);
  assert.match(dry, /shared copy time not trusted, kept: godot\/assets\/ships\/T4_11\/T4_11\.glb/);
  assert.match(decision(dry, wrongGen, 'retained'), /shared generated copy could not be verified/);
  // Issue 2091: in removal mode a unique flat manifest backup is not rebuildable cache, so its checkout is kept.
  assert.match(decision(dry, flatBackup, 'kept'), /working tree needs keeping: !! godot\/assets\/ships\/manifest\.json\.bak_/);
  assert.match(decision(dry, helperUnrelayed, 'would keep'), /results not all relayed: 2 of 3 out files are not on a relay branch/);
  assert(dry.includes(`helper file not on a relay branch: ${helperHuge} (105906176 bytes; over GitHub's 100 MB file limit, not read)`), 'a huge file is not hashed: ' + dry);
  assert(dry.includes(`helper file not on a relay branch: ${path.join(helperUnrelayed, 'out', 'shot.png')} (`), 'unrelayed file is listed');
  assert.match(decision(dry, helperWorktree, 'would keep'), /is not rebuildable: checkout may be shared with another worktree: /);
  assert.match(decision(dry, helperShip, 'would keep'), /holds 1 ship or gen files that differ from the shared build/);
  assert.match(decision(dry, helperLoose, 'would keep'), /results not all relayed: 1 of 1 out files are not on a relay branch/);
  assert.match(decision(dry, helperSibling, 'would keep'), /1 files outside out are not in a rebuildable checkout/);
  assert(dry.includes(`helper file outside out and outside a checkout: ${path.join(helperSibling, 'work.blend')} (`), 'working file is listed');
  assert.match(decision(dry, helperNoOut, 'would keep'), /no out folder to prove the results were relayed/);
  const guardedAttempt = dir => path.join(dir, 'out_20261122_020202_2');
  const assertAttemptGuards = report => {
    assert(report.includes(`relayed results kept: ${guardedAttempt(relayGuarded[0])} (on the Board keep list)`));
    assert(report.includes(`relayed results kept: ${guardedAttempt(helperLeased)} (a helper run holds this folder's lease)`));
  };
  assertAttemptGuards(dry);
  // Issue 1396: the checkout-only path, its record lines and its refusals.
  assert(dry.includes(`job relay: checkouts kept: ${relayAttempt} (results not relayed yet: board/pc-out-opus1396relay:out_20261122_010101_1: branch board/pc-out-opus1396relay (from the job name) is not on origin`), 'the dry run lists the relay proof refusal: ' + dry);
  assert(dry.includes(`job relay check exit 0 in ${path.join(pc, 'opus1396relay')}`), 'the head ran for the unguarded job');
  assert(dry.includes(`job relay checkouts would keep in ${relayGuarded[0]} (kept: on the Board keep list)`), 'a Board-kept job never reaches the relay proof: ' + dry);
  assert(dry.includes(`job relay checkouts would keep in ${relayGuarded[1]} (a helper run holds this folder's lease)`), 'a held lease never reaches the relay proof');
  for (const dir of relayGuarded) assert(!dry.includes(`job relay check exit 0 in ${dir}`) && !dry.includes(`job relay: checkouts kept: ${dir}`), `the head never ran for ${dir}`);
  assert.match(decision(dry, jobKeptOut, 'would keep'), /results not all relayed: 1 of 2 out files are not on a relay branch/);
  assert.match(decision(dry, jobKeptRepo, 'would remove'), /kept checkout would remove \(rebuildable\)/);
  // DRY2 on the PC (Artoo on PR 1592): a checkout inside an out folder is not output. Its files and pack are never hashed
  // as results; it takes the Git proof instead. pt1120c's out_A holds repo_A beside two unrelayed results: 2 of 2.
  assert.match(decision(dry, playtest, 'would keep'), /results not all relayed: 2 of 2 out files are not on a relay branch/);
  assert.match(decision(dry, shipJob, 'would keep'), /a ship clone waits for its publish/);
  assert.match(decision(dry, shipClone, 'retained'), /a ship clone waits for its publish/);
  for (const [dir, repo] of [[nestDirty, nestDirtyRepo], [nestLocal, nestLocalRepo]]) {
    assert.match(decision(dry, dir, 'would keep'), new RegExp(`checkout ${repo.replace(/[\\^$.*+?()[\]{}|]/g, '\\$&')} is not rebuildable: `), 'a nested checkout with local work keeps its folder: ' + dry);
  }
  assert(!/helper file not on a relay branch: [^\r\n]*[\\/]\.git[\\/]/.test(dry) && !dry.includes(`helper file not on a relay branch: ${playtestRepo}`), 'no file inside a checkout is hashed as a result');
  assert.match(decision(dry, playtestRepo, 'would remove'), /kept checkout would remove \(rebuildable\)/);
  const headOf = dir => git(['-C', dir, 'rev-parse', 'HEAD']);
  for (const dir of jobCheckoutsGone) assert(dry.includes(`job checkout record: ${dir} HEAD ${headOf(dir)}, `), `HEAD and status logged for ${dir}`);
  assert.match(dry, new RegExp(`job checkouts would keep in ${jobRecent.replace(/[\\^$.*+?()[\]{}|]/g, '\\$&')} \\(job folder touched in the last 6 hours\\)`));
  assert.match(decision(dry, jobWorkRepo, 'retained'), /working tree needs keeping: \?\? godot\/bench\/probe\.gd/);
  assert(dry.includes(`job checkout status: ${jobWorkRepo}: ?? godot/bench/probe.gd`), 'the unsaved file is listed');
  assert.match(dry, /job checkouts would keep in .*opus910 \(a helper run holds this folder's lease\)/);
  assert.match(decision(dry, helperShip, 'would keep'), /holds 1 ship or gen files/);
  assert.match(decision(dry, path.join(helperShip, 'repo'), 'retained'), /superseded ship or gen files need a checked archive/);
  assert.match(decision(dry, boardKept, 'would keep'), /kept: on the Board keep list/);
  assert.match(dry, /Board keep list: 2 paths/);
  assert.match(decision(dry, legacyRecent, 'would keep'), /touched in the last 24 hours/);
  assert.match(decision(dry, legacyLocked, 'would keep'), /issue #302 lock is held/);
  assert.match(decision(dry, legacyProcess, 'would keep'), /a running process names this folder \(process 0 fixture\)/);
  assert(!dry.includes('fixture.exe'), 'a command line never reaches the log (Artoo, PR 1266)');
  assert.match(decision(dry, legacyLookalike, 'would keep'), /name match without owner record/);
  assert.match(decision(dry, legacyLinked, 'would remove'), /1 links not followed; scratch named by our tools/);
  assert.match(decision(dry, ownedLinked, 'would remove'), /1 links not followed; owned TEMP scratch/);
  assert(dry.includes(`link not followed: ${path.join(ownedLinked, 'nested', 'ships-link')} -> `), 'the link and its target are logged');
  decision(dry, legacyNear, 'would remove');
  if (legacyUnreadable) {
    assert.match(decision(dry, legacyUnreadable, 'would remove'), /1 folders another account owns cannot be removed and are not counted; scratch named by our tools/);
    assert(dry.includes(`cannot remove: ${lockedPart} (another account owns it or it cannot be read; left in place)`), 'the unreadable folder is listed');
  }
  if (!windows) {
    // With no process list (and no test list), older scratch is kept.
    assert.match(decision(runJanitor('--dry-run', lockPath, { PC_TEST_COMMAND_LINES: null }), legacyOld, 'would keep'),
      /running processes could not be checked/);
  }
  assert.match(decision(dry, pathOnly, 'would keep'), /runner status record lacks token or creation time/);
  assert.match(decision(dry, survivorBare, 'would keep'), /runner status record names a folder without its ownership token/);
  if (windows) assert.match(decision(dry, survivorCopied, 'would keep'), /recorded directory was replaced/);
  assert.match(decision(dry, invalidOwner, 'would keep'), /ownership token file changed/);
  for (const dir of recover) decision(dry, dir, 'would remove (after checked salvage');
  decision(dry, failedSalvage, 'would remove (after checked salvage');
  for (const dir of [...remove, ...preserve, ...never]) assert(fs.existsSync(dir), `dry run changed ${dir}`);
  // Artoo on PR 1592: a dry run never creates a job folder's lease; the live run below must take one where none existed.
  for (const dir of [jobKeptOut, playtest]) assert(!fs.existsSync(path.join(dir, '.voidsworn-run-active')), `dry run created a lease in ${dir}`);
  for (const dir of never) assert(!dry.includes(`${dir} (`), `unexpected candidate ${dir}`);
  assert.match(dry, /issue #302 lock is held/);
  assert.match(dry, /touched in the last 3 hours/);
  assert.match(dry, /helper scratch lock is held/);
  assert.match(dry, /shared generated copy could not be verified/);
  assert.match(dry, /free space before: [\d]+ bytes[\s\S]*free space after: [\d]+ bytes\r?\nall done$/);
  // The individual rows exclude the cross-folder hard link; the closing total counts its file once.
  for (const folder of [legacyOld, legacyNear]) {
    assert.match(decision(dry, folder, 'would remove'), new RegExp(sharedSize + ' in hard links shared outside it'));
  }
  const total = /^space would be freed: (\d+) bytes \([\d.,]+ GB\) by (\d+) removals; hard links shared outside (?:the removal set|a removed folder) are not counted; \d+ folders another account owns cannot be removed and are not counted$/m.exec(dry);
  assert(total, 'dry run total line: ' + dry.slice(-800));
  const rows = [...dry.matchAll(/^(?:kept checkout )?would remove\b[^\n]*\((\d+) bytes would be freed/gm)].map(m => +m[1]);
  assert.equal(rows.length, +total[2], 'one count per would-remove row: ' + rows.length + ' vs ' + total[2]);
  assert.equal(+total[1] - rows.reduce((a, b) => a + b, 0), sharedSize, 'the total adds the cross-folder file once');
  assert.deepEqual(fs.readdirSync(salvageRoot), ['earlier']);
  // Issue 1396 (the first PC dry run ran 1 h 47 min unfinished): the time cap stops before the next folder and says where.
  const resumeFile = path.join(pc, 'janitor_resume.txt');
  const capDry = runJanitor('--dry-run', lockPath, { PC_JANITOR_CAP_SECONDS: '0' });
  assert.match(capDry, /time cap: stopped the temp folders at \S+ after \d+ s \(cap 0 s\); the next run starts there/);
  assert.match(capDry, /time cap: stopped the root folders at (?:opus|pt)\S* after \d+ s \(cap 0 s\); the next run starts there/);
  assert(!/folder time: /.test(capDry) && !/job relay check exit/.test(capDry), 'a capped run reaches no folder: ' + capDry);
  // Review of PR 1592: the board lanes and the Workhorse runs stop at the cap too, so no lane checkout is even sized.
  assert.match(capDry, /time cap: stopped the lane folders at \S+ after \d+ s \(cap 0 s\); the next run starts there/);
  assert(!/kept checkout (?:would remove|retained|removed)/.test(capDry), 'a capped run reaches no lane checkout: ' + capDry);
  assert(!fs.existsSync(resumeFile), 'a dry run never writes janitor_resume.txt');
  const live = runJanitor('--low-space');
  assert(!fs.existsSync(resumeFile), 'a run that reached every folder leaves no resume file');
  const reportFile = fs.readdirSync(pc).find(name => janitorLogName.test(name));
  assert(reportFile && read(path.join(pc, reportFile)).includes('all done'));
  for (const dir of remove) {
    decision(live, dir, 'removed');
    assert(!fs.existsSync(dir), `janitor left ${dir}`);
  }
  for (const dir of [...preserve, ...never]) assert(fs.existsSync(dir), `janitor removed ${dir}`);
  for (const [dir, file, text] of [[jobKeptOut, 'out/master_A.avi', 'opus1434o unrelayed master'], [jobKeptOut, 'run.log', 'opus1434o log'],
    [playtest, 'out_A/shot.png', 'pt1120c picture'], [playtest, 'out_A/done.txt', 'FAILED']]) {
    assert.equal(read(path.join(dir, file)), text, `checkout-only cleanup kept ${file} in ${dir}`);
  }
  assert(live.includes(`job relay: checkouts kept: ${relayAttempt} (`) && live.includes(`job relay check exit 0 in ${path.join(pc, 'opus1396relay')}`), 'the live run runs the relay proof and keeps an unrelayed checkout: ' + live);
  assert(live.includes(`job relay checkouts kept in ${relayGuarded[0]} (kept: on the Board keep list)`) && live.includes(`job relay checkouts kept in ${relayGuarded[1]} (a helper run holds this folder's lease)`), 'guards hold in the live run too');
  assertAttemptGuards(live);
  for (const dir of relayGuarded) assert(fs.existsSync(path.join(guardedAttempt(dir), 'new', 'godot', 'project.godot')), `guarded checkout stays in ${dir}`);
  // The missing-lease case (Artoo on PR 1592): the live run created and held a lease in each folder that had none, so a
  // helper_clone start (OpenOrCreate, no sharing) during the removal would have stopped instead of overlapping.
  for (const dir of [jobKeptOut, playtest]) assert(fs.existsSync(path.join(dir, '.voidsworn-run-active')), `live run took no lease in ${dir}`);
  // Review of PR 1592: the whole-folder rule creates and holds the lease on a live run when the folder had none.
  assert(fs.existsSync(path.join(helperUnrelayed, '.voidsworn-run-active')), 'live run took the helper lease in a folder that had none');
  assert.equal(read(path.join(linkTarget, 'B16_23.glb')), 'shared ship the link points at', 'a removed link never touches its target');
  if (legacyUnreadable) {
    decision(live, legacyUnreadable, 'removed all but 1 folders another account owns');
    assert(fs.existsSync(lockedPart), 'the unreadable folder is left in place');
    assert.deepEqual(fs.readdirSync(legacyUnreadable), ['nested'], 'everything readable is removed');
    assert.deepEqual(fs.readdirSync(path.join(legacyUnreadable, 'nested')), ['sandbox-owned']);
  }
  const store = path.join(salvageRoot, 'superseded_store');
  const stored = {};
  for (const [dir, file, bytes] of [[shipSuperseded, 'godot/assets/ships/T1_11/T1_11.glb', 'ship-superseded copy bake'],
    [shipSupersededTwin, 'godot/assets/ships/T1_11/T1_11.glb', 'ship-superseded copy bake'],
    [genSuperseded, 'godot/gen/manifest.json', 'gen-superseded copy bake'],
    [shipNoTwin, 'godot/assets/ships/T5_11/T5_11_damage.glb', 'ship-no-twin copy bake'],
    [genNoTwin, 'godot/gen/damage/D9_11_damage.scn', 'gen-no-twin copy bake']]) {
    const archive = path.join(salvageRoot, `board_b_${path.basename(dir)}_superseded`);
    const row = read(path.join(archive, 'superseded_manifest.txt'));
    const hash = crypto.createHash('sha256').update(bytes).digest('hex');
    assert.equal(row, `${hash}  ${Buffer.byteLength(bytes)}  ${file}\n`);
    assert.equal(read(path.join(store, `${hash}.bin`)), bytes, `the store keeps the unique bytes of ${file}`);
    assert.match(live, new RegExp(`superseded archive verified: ${archive.replace(/[\\^$.*+?()[\]{}|]/g, '\\$&')} \\(1 files, \\d+ bytes; `));
    stored[hash] = true;
  }
  assert.deepEqual(fs.readdirSync(store).sort(), Object.keys(stored).map(hash => `${hash}.bin`).sort());
  assert.match(live, /0 new bytes in the shared store, 1 already stored\)/);
  decision(live, failedSalvage, 'untracked path cannot be verified');
  // A live run that reaches its cap writes where each loop stopped, for the next run.
  if (!windows) {
    // Review of PR 1592: a resume file that is a link is never written through (its target outside stays as it was).
    const outside = path.join(root, 'resume-target.txt');
    write(outside, 'not the janitor\'s file\n');
    fs.symlinkSync(outside, resumeFile);
    const linked = runJanitor('--live', lockPath, { PC_JANITOR_CAP_SECONDS: '0' });
    assert.match(linked, /resume file (?:ignored|not written): .* is not a plain file/, linked);
    assert.equal(read(outside), 'not the janitor\'s file\n', 'the link target is untouched');
    assert(fs.lstatSync(resumeFile).isSymbolicLink(), 'the link stays a link');
    fs.rmSync(resumeFile);
  }
  const capLive = runJanitor('--live', lockPath, { PC_JANITOR_CAP_SECONDS: '0' });
  const stopped = [...capLive.matchAll(/time cap: stopped the (lane|temp|root) folders at (\S+) after/g)].map(m => m[1] + ' ' + m[2]);
  assert.equal(stopped.length, 3, 'the lanes, TEMP and job folders each stop at a zero cap: ' + capLive);
  assert(!fs.existsSync(resumeFile + '.new'), 'no half-written resume file is left');
  assert.equal(read(resumeFile).replace(/\r\n/g, '\n'), stopped.join('\n') + '\n');
  fs.rmSync(resumeFile);
  assert(fs.existsSync(failedSalvage));
  const historyBackup = path.join(salvageRoot, 'board_b_repo-kept-local-history', 'salvage.bundle');
  fs.mkdirSync(board);
  const restored = makeCopy('restored', 2);
  git(['-C', restored, 'bundle', 'verify', historyBackup]);
  git(['-C', restored, 'fetch', '-q', historyBackup, `refs/salvage/${unpushed}`]);
  assert.equal(git(['-C', restored, 'rev-parse', 'FETCH_HEAD']), unpushed);
  const stageBackup = path.join(salvageRoot, 'board_b_repo-kept-staged');
  git(['-C', restored, 'apply', path.join(stageBackup, 'salvage.patch')]);
  git(['-C', restored, 'apply', '--cached', path.join(stageBackup, 'salvage-index.patch')]);
  assert.deepEqual(fs.readFileSync(path.join(restored, 'notes.txt')), Buffer.from([0, 1, 3]));
  const zip = path.join(salvageRoot, 'work217_issue-705-openai_20260102_031000', 'untracked.zip');
  const zipRead = `Add-Type -AssemblyName System.IO.Compression.FileSystem; $zip = [IO.Compression.ZipFile]::OpenRead($env:FIXTURE_ZIP); ` +
    `try { $zip.Entries.FullName; [IO.StreamReader]::new($zip.GetEntry('unfinished.txt').Open()).ReadToEnd() } finally { $zip.Dispose() }`;
  assert.match(execute(windows ? 'powershell.exe' : 'pwsh', ['-NoProfile', '-Command', zipRead], undefined, { FIXTURE_ZIP: zip }),
    /^unfinished\.txt\r?\nlocal workhorse note$/);
  const nightly = scratch(temp, 'issue-308-rate-limit', 4);
  markOwned(nightly, 4);
  assert.match(runJanitor('--low-space'), /janitor skipped: hourly allowance already used/);
  assert(fs.existsSync(nightly));
  console.log('PASS janitor: dry and live decisions, retained edits and history, issue locks, age, and safe paths');
}

function checkJanitorSchedule() {
  const pc = path.dirname(flag);
  fs.mkdirSync(pc, { recursive: true });
  const nightTemp = path.join(root, 'night-temp');
  const nightVt = path.join(root, 'night-profile', 'Downloads', 'voidsworn_test');
  fs.mkdirSync(nightTemp);
  const nightRun = now => scanJanitor('--nightly', lockPath, {
    PC_TEST_JANITOR_NOW: now, PC_RUN_TEMP: nightTemp, JANITOR_PROOF_ACTIVE: '', USERPROFILE: path.join(root, 'night-profile')
  });
  fs.mkdirSync(nightVt, { recursive: true });
  for (const now of ['2026-11-19T08:59:59Z', '2026-11-19T12:00:00Z', '2026-07-19T19:00:00Z']) {
    assert.match(nightRun(now), /janitor skipped: outside the nightly window/);
  }
  assert.match(nightRun('2026-11-19T09:00:00Z'), /janitor --nightly/);
  assert.match(nightRun('2026-07-19T10:59:59Z'), /janitor --nightly/);
  assert.match(nightRun('2026-07-19T10:59:59Z'), /janitor skipped: nightly allowance already used/);
  // Issue 3192 (replaces issue 1907's deferral): removing files does not need the GPU. A solo claim no longer defers any
  // run or pass; the janitor notes it, drops to idle priority and spends its allowance like any other run.
  const nightLock = path.join(nightVt, 'janitor.lock');
  const soloPath = path.join(nightVt, 'gpu_solo');
  const soloClaim = '{"token":"t","issue":"bench","pid":1,"mode":"solo"}\n';
  const slotPath = path.join(nightVt, 'gpu_slot_2');
  const sharedClaim = '{"token":"u","issue":"render","pid":2,"mode":"shared"}\n';
  const soloNote = /^GPU solo claim active: cleanup continues at .*; heavy Git upkeep waits for a run without one/m;
  write(soloPath, soloClaim);
  const soloNight = nightRun('2026-11-20T09:30:00Z');
  assert.match(soloNight, soloNote);
  assert.doesNotMatch(soloNight, /deferred nightly|disk scans: a GPU solo claim/);
  assert.match(soloNight, /^all done$/m, 'a solo claim does not stop the nightly run');
  assert.match(read(nightLock), / 20261120$/, 'the run spent the nightly allowance');
  const janitorLogLines = () => fs.readdirSync(nightVt).filter(name => janitorLogName.test(name))
    .flatMap(name => read(path.join(nightVt, name)).split(/\r?\n/));
  assert(janitorLogLines().some(line => soloNote.test(line)), 'the solo note is saved to the janitor log');
  assert.match(nightRun('2026-11-20T09:45:00Z'), /janitor skipped: nightly allowance already used/);
  write(soloPath, '');
  write(slotPath, sharedClaim);
  assert.match(nightRun('2026-11-20T10:00:00Z'), /janitor skipped: nightly allowance already used/);
  write(slotPath, '');
  // --after-job runs every pass during solo and shared GPU work alike.
  const afterTime = seconds => new Date(fixtureNow.getTime() + seconds * 1000).toISOString();
  const afterJob = seconds => scanJanitor('--after-job', lockPath, {
    PC_TEST_JANITOR_NOW: afterTime(seconds), PC_RUN_TEMP: nightTemp, JANITOR_PROOF_ACTIVE: '', USERPROFILE: path.join(root, 'night-profile')
  });
  write(soloPath, soloClaim);
  write(path.join(nightVt, 'gpu_slot_1'), '');
  const sharedScratch = scratch(nightTemp, 'issue-311-gpu-shared', 4);
  markOwned(sharedScratch, 4);
  const soloAfter = afterJob(0);
  assert.match(soloAfter, soloNote);
  assert.match(soloAfter, /time: job folders done/, 'a solo claim does not defer the job-folder pass');
  assert(!fs.existsSync(sharedScratch), 'a solo claim does not defer TEMP cleanup');
  write(soloPath, '');
  write(slotPath, sharedClaim);
  const legacyJob = path.join(nightVt, 'opus311legacy');
  const legacyRepos = [path.join(legacyJob, 'repo'), path.join(legacyJob, 'out', 'run_old', 'repo')];
  for (const repo of legacyRepos) fs.mkdirSync(repo, { recursive: true });
  const inventory = scanJanitor('--dry-run', lockPath, {
    PC_RUN_TEMP: nightTemp, JANITOR_PROOF_ACTIVE: '', USERPROFILE: path.join(root, 'night-profile')
  });
  for (const repo of legacyRepos) assert(inventory.includes(`legacy job repo (inventory only): ${repo}`), inventory);
  // Issue 4359: the sweep before freed only a few bytes, so the next hourly one rests. The GPU, allowance and lock rules
  // below need sweeps that run, so those start without that record. janitor_r505_tests.js covers the rest rule itself.
  const restRecord = path.join(nightVt, 'janitor_backoff.txt');
  assert.match(afterJob(3602), /janitor skipped: the last full sweep freed 0\.0 MB, so the next hourly one is due/);
  fs.rmSync(restRecord);
  const sharedRun = afterJob(3602);
  assert.match(sharedRun, /time: job folders done/, 'shared GPU work does not defer the job-folder pass');
  assert.doesNotMatch(sharedRun, /deferred after-job|GPU solo claim active/);
  write(slotPath, '');
  assert.match(afterJob(3602 + 1800), /janitor skipped: hourly allowance already used/, 'once an hour');
  assert.match(scanJanitor('--low-space', lockPath, {
    PC_TEST_JANITOR_NOW: afterTime(3602 + 2400), PC_RUN_TEMP: nightTemp, JANITOR_PROOF_ACTIVE: '', USERPROFILE: path.join(root, 'night-profile')
  }), /janitor skipped: hourly allowance already used/, 'the low-space trigger shares the hour');
  fs.rmSync(restRecord);
  assert.match(afterJob(7204), /time: job folders done/, 'the next admitted run checks job folders');
  const heldLock = path.join(nightVt, 'janitor.lock');
  assert.match(scanJanitor('--after-job', heldLock, {
    PC_TEST_JANITOR_NOW: afterTime(10800), PC_RUN_TEMP: nightTemp, JANITOR_PROOF_ACTIVE: '', USERPROFILE: path.join(root, 'night-profile')
  }), /janitor lock in use or unavailable/, 'a busy janitor lock skips cleanup');
  if (windows) {
    const inUse = scratch(temp, 'issue-309-in-use', 4);
    markOwned(inUse, 4);
    const heldFile = path.join(inUse, 'nested', 'proof.txt');
    decision(scanJanitor('--live', heldFile), inUse, 'kept');
    assert.equal(read(heldFile), 'issue-309-in-use');
  }
  const pausedTemp = scratch(temp, 'issue-310-pause', 4);
  markOwned(pausedTemp, 4);
  write(flag, 'GPU not cleared: paused by the Board at 12:30');
  assert.match(scanJanitor('--live'), /janitor skipped during the PC pause/);
  assert(fs.existsSync(pausedTemp));
  console.log('PASS janitor schedule: resume, GPU deferrals, pause, locks, and the automatic rate limit');
}

const suites = {
  'janitor cleanup': [checkJanitorCleanup],
  'runner cleanup': [proveChecksScratch, checkRunnerCleanup],
  'runner setup': [initMirror, checkProfileCache, checkSandboxAcl, checkSandboxHandoffTargets],
  'janitor schedule': [checkJanitorResume, checkJanitorSchedule]
};
if (isMainThread) {
  // Each suite owns its TEMP, profile, and locks. Only scans that check the same state run in order.
  Promise.all(Object.keys(suites).map(suite => new Promise(resolve => {
    const worker = new Worker(__filename, { workerData: suite });
    worker.on('error', error => console.error(`${suite}:`, error));
    worker.on('exit', resolve);
  }))).then(codes => {
    if (codes.some(code => code !== 0)) process.exitCode = 1;
    else console.log('PASS runner cleanup and janitor fixtures');
  });
} else {
  try {
    fs.mkdirSync(temp);
    for (const check of suites[workerData]) timed(check.name, check);
  } catch (error) {
    // Print the check failure before teardown so a Windows sharing error cannot hide it.
    console.error(error);
    process.exitCode = 1;
  } finally {
    for (const dir of fs.readdirSync(temp, { withFileTypes: true })) {
      const locked = path.join(temp, dir.name, 'nested', 'sandbox-owned');
      if (fs.existsSync(locked)) fs.chmodSync(locked, 0o755);
    }
    // Lane A exhausted the old 600 ms retry window. Six 100 ms backoff steps allow up to 2.1 s on a busy path.
    fs.rmSync(root, { recursive: true, force: true, maxRetries: 6, retryDelay: 100 });
  }
}
