'use strict';
// Run the real low-space pass and runner gate on isolated TEMP fixtures and a local Git origin.
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn, spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');
const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).status !== 0) {
  console.log('SKIP janitor_r505_tests: PowerShell is unavailable');
  process.exit(0);
}
const tools = path.resolve(__dirname, '../../../tools/pc');
const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'j505-'));
const profile = path.join(fixture, 'profile');
const root = path.join(profile, 'Downloads', 'voidsworn_test');
const temp = path.join(fixture, 'scratch');
fs.mkdirSync(temp);
const mirror = path.join(root, 'repo-mirror.git');
const remote = path.join(fixture, 'origin.git');
const seed = path.join(fixture, 'seed');
const old = new Date('2026-11-20T03:00:00Z');
const recent = new Date('2026-12-01T12:40:00Z');
const env = { ...process.env, USERPROFILE: profile, PC_RUNNER_TEST: '1', PC_TEST_MIRROR: mirror, PC_TEST_GIT: '',
  PC_RUN_TEMP: temp, PC_TEST_JANITOR_TEMP_BASE: fixture, PC_RUN_SCRATCH: '', PC_TEST_JANITOR_NOW: '2026-12-01T13:00:00Z', PC_TEST_SPACE_FREE_MB: '25600',
  PC_TEST_COMMAND_LINES: 'fixture', PC_TEST_SOURCE: remote, PC_TEST_RELAY_SOURCE: remote,
  GIT_AUTHOR_NAME: 'Fixture', GIT_AUTHOR_EMAIL: 'f@example.invalid',
  GIT_COMMITTER_NAME: 'Fixture', GIT_COMMITTER_EMAIL: 'f@example.invalid' };
function run(exe, args, extra = {}) {
  const r = spawnSync(exe, args, { env: { ...env, ...extra }, cwd: fixture, encoding: 'utf8', timeout: 180000, windowsHide: true });
  assert.equal(r.status, 0, `${args.join(' ')}: ${r.error ?? ''}\n${r.stderr}\n${r.stdout}`);
  return r.stdout;
}
const git = (...args) => run('git', ['-c', 'core.longpaths=true', ...args]).trim();
const ps = (script, args, extra) => run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, ...args], extra);
function put(file, content) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content);
  return file;
}
function dateTree(file, time) {
  if (fs.statSync(file).isDirectory()) for (const leaf of fs.readdirSync(file)) dateTree(path.join(file, leaf), time);
  fs.utimesSync(file, time, time);
}
function clone(where) {
  fs.mkdirSync(path.dirname(where), { recursive: true });
  git('clone', '-q', '--no-hardlinks', remote, where);
  return where;
}
const exists = fs.existsSync;
const janitor = path.join(tools, 'janitor.ps1');
const logNames = () => fs.readdirSync(root).filter(n => /^janitor_\d{8}-\d{4}-[0-9a-f]{32}\.txt$/.test(n));
function completedBackground(runBackground) {
  const before = new Set(logNames());
  const output = runBackground();
  const deadline = Date.now() + 30000;
  while (Date.now() < deadline) {
    for (const name of logNames().filter(n => !before.has(n))) {
      const log = fs.readFileSync(path.join(root, name), 'utf8');
      if (/^janitor exited with code \d+\r?\n/m.test(log)) return { output, log };
    }
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50);
  }
  assert.fail(`background janitor never logged its exit\n${output}`);
}
function checkInterruptedPacks(operation) {
  const testProfile = path.join(fixture, `${operation}-profile`);
  const testRoot = path.join(testProfile, 'Downloads', 'voidsworn_test');
  const testMirror = path.join(testRoot, 'repo-mirror.git');
  const pack = path.join(testMirror, 'objects', 'pack');
  const inPack = name => path.join(pack, name);
  const oldPack = put(inPack('tmp_pack_old'), 'old pack');
  const keptPack = inPack('tmp_pack_kept');
  put(path.join(testRoot, 'janitor_keep.txt'), keptPack + '\n');
  const worker = put(path.join(fixture, 'gc-worker.js'), `
const fs = require('node:fs');
const path = require('node:path');
const pack = process.env.GC_PACK;
const names = ['tmp_pack_new', 'pack-normal.pack', '../tmp_pack_outside'];
if (process.env.PACK_OPERATION === 'gc') names.push('tmp_pack_held', 'tmp_pack_kept');
for (const name of names) {
  fs.writeFileSync(path.join(pack, name), name);
}
fs.chmodSync(path.join(pack, 'tmp_pack_new'), 0o444);
fs.mkdirSync(path.join(pack, 'tmp_pack_directory'), { recursive: true });
if (process.env.GC_EXIT === 'timeout') setTimeout(() => process.exit(99), 30000);
else process.exit(Number(process.env.GC_EXIT));
`);
  const windows = process.platform === 'win32';
  const fakeGit = put(path.join(fixture, windows ? 'gc-worker.cmd' : 'gc-worker'), windows
    ? '@"%GC_NODE%" "%GC_WORKER%"\r\n@exit /b %errorlevel%\r\n' : '#!/bin/sh\nexec "$GC_NODE" "$GC_WORKER"\n');
  if (!windows) fs.chmodSync(fakeGit, 0o755);
  const probe = put(path.join(fixture, 'gc-probe.ps1'), `
. $env:GC_COMMON cleanup-library
$watchdog = \${function:Invoke-BoundedMirrorGit}
function Invoke-BoundedMirrorGit($words, $seconds, $step, $MemoryLimitBytes, [switch]$NativeGit) {
  $result = & $watchdog @PSBoundParameters
  # Model a reader opening the new pack just before cleanup, even allowing other handles to delete it.
  if ($env:PACK_OPERATION -eq 'gc') {
    $script:held = [IO.File]::Open((Join-Path $env:GC_PACK 'tmp_pack_held'), 'Open', 'Read', 'ReadWrite, Delete')
  }
  if ($env:PACK_THROW -eq '1') { throw 'fixture watchdog exception after Git stopped' }
  return $result
}
$lock = Open-MirrorWriterLock $env:GC_MIRROR 'fixture' $env:PACK_OPERATION 0
try {
  $result = if ($env:PACK_OPERATION -eq 'gc') { Invoke-NightlyMirrorGc $env:GC_MIRROR 5 1GB }
    else { Invoke-MirrorFetch $env:GC_MIRROR 'origin' @('+refs/heads/main:refs/heads/main') 5 }
  Write-Output "Git exit $($result.Code)"
} catch {
  if ($env:PACK_THROW -ne '1' -or $_.Exception.Message -ne 'fixture watchdog exception after Git stopped') { throw }
  Write-Output $_.Exception.Message
} finally {
  if ($script:held) { $script:held.Dispose() }
  $lock.Dispose()
}
`);
  for (const [mode, code] of [['timeout', 124], ['6', 6], ['throw', 6], ['0', 0]]) {
    const output = ps(probe, [], { USERPROFILE: testProfile, PC_TEST_GIT: fakeGit, GC_NODE: process.execPath, GC_WORKER: worker,
      GC_PACK: pack, GC_MIRROR: testMirror, GC_EXIT: mode === 'throw' ? '6' : mode, GC_COMMON: path.join(tools, 'runner_common.ps1'),
      PACK_OPERATION: operation, PACK_THROW: mode === 'throw' ? '1' : '' });
    assert.match(output, mode === 'throw' ? /fixture watchdog exception after Git stopped/ : new RegExp(`Git exit ${code}\\b`));
    if (code) {
      assert.match(output, new RegExp(`removed failed ${operation} temporary pack .*tmp_pack_new`));
      if (operation === 'gc') assert.match(output, /kept failed gc temporary pack .*tmp_pack_held/);
      assert(!exists(inPack('tmp_pack_new')), output);
    } else {
      assert.doesNotMatch(output, /failed (gc|fetch) temporary pack/);
      assert(exists(inPack('tmp_pack_new')), 'success must not trigger failure cleanup');
    }
    for (const name of ['pack-normal.pack', '../tmp_pack_outside', ...(operation === 'gc' ? ['tmp_pack_held', 'tmp_pack_kept'] : [])]) {
      assert.equal(fs.readFileSync(inPack(name), 'utf8'), name);
    }
    assert.equal(fs.readFileSync(oldPack, 'utf8'), 'old pack');
    assert(fs.statSync(inPack('tmp_pack_directory')).isDirectory());
    if (code && operation === 'gc') fs.unlinkSync(inPack('tmp_pack_held'));
  }
  console.log(`PASS ${operation}: timeout, nonzero exit and watchdog exception remove only new, closed temporary packs`);
}
function checkStalePacks() {
  const testProfile = path.join(fixture, 'pack-profile');
  const pc = path.join(testProfile, 'Downloads', 'voidsworn_test');
  const gitDir = path.join(pc, 'repo-mirror.git');
  fs.mkdirSync(pc, { recursive: true });
  git('init', '-q', '--bare', gitDir);
  const busyMirror = path.join(pc, 'repo-mirror-c.git');
  git('init', '-q', '--bare', busyMirror);
  const stores = ['board/repo', 'board_l/repo-kept-proof', 'slots/slot_gpu_1/repo', 'look_bench/issue-101/repo',
    'look_bench_proof/tool', 'neon_main/repo', 't3_neon', 'work217/slot_kimi/repo', 'work217/issue-123-kimi/run/repo',
    'opus101/out_20261201_030000_123/repo'].map(rel => path.join(pc, rel, '.git'));
  for (const store of stores) put(path.join(store, 'HEAD'), 'ref: refs/heads/main\n');
  const pack = (store, name) => path.join(store, 'objects', 'pack', name);
  const writePack = (store, name, age = old) => {
    const file = put(pack(store, name), name);
    fs.utimesSync(file, age, age);
    return file;
  };
  const stale = writePack(gitDir, 'tmp_pack_stale');
  const copies = stores.map(store => {
    const copy = pack(store, 'tmp_pack_stale');
    fs.mkdirSync(path.dirname(copy), { recursive: true });
    fs.linkSync(stale, copy);
    return copy;
  });
  const held = writePack(gitDir, 'tmp_pack_held');
  const heldCopy = pack(stores[0], 'tmp_pack_held');
  fs.linkSync(held, heldCopy);
  const busy = writePack(busyMirror, 'tmp_pack_busy');
  const recentPack = writePack(gitDir, 'tmp_pack_recent', recent);
  const atCutoff = writePack(gitDir, 'tmp_pack_at_cutoff', new Date('2026-11-30T13:00:00Z'));
  const keep = writePack(gitDir, 'tmp_pack_kept');
  const normal = writePack(gitDir, 'pack-normal.pack');
  const sibling = put(path.join(gitDir, 'objects', 'tmp_pack_outside'), 'outside');
  const directory = put(pack(gitDir, 'tmp_pack_directory/keep.txt'), 'inside directory');
  const outside = path.join(fixture, 'pack-outside');
  const linkedPack = writePack(outside, 'tmp_pack_behind_link');
  const linkedStore = path.join(pc, 'board_b/repo/.git');
  put(path.join(linkedStore, 'HEAD'), 'ref: refs/heads/main\n');
  fs.mkdirSync(path.join(linkedStore, 'objects'));
  fs.symlinkSync(path.join(outside, 'objects', 'pack'), path.join(linkedStore, 'objects', 'pack'), 'junction');
  const leftAlone = [held, heldCopy, busy, recentPack, atCutoff, keep, normal, sibling, directory, linkedPack];
  put(path.join(pc, 'janitor_keep.txt'), keep + '\n');
  put(path.join(pc, 'work217/runner_settings.txt'), 'min_free_gb=2\njanitor_free_gb=2\n');
  git('--git-dir', gitDir, 'hash-object', '-w', keep);
  const probe = put(path.join(fixture, 'hold-pack.ps1'), `
$ErrorActionPreference = 'Stop'
$held = [IO.File]::Open($env:PACK_HELD, 'Open', 'Read', 'ReadWrite, Delete')
$lock = [IO.File]::Open($env:PACK_LOCK, 'OpenOrCreate', 'ReadWrite', 'None')
try {
  & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $env:PACK_JANITOR @args
  exit $LASTEXITCODE
} finally { $held.Dispose(); $lock.Dispose() }
`);
  const packEnv = { USERPROFILE: testProfile, PC_TEST_MIRROR: gitDir, PACK_JANITOR: janitor,
    PACK_HELD: heldCopy, PACK_LOCK: `${busyMirror}.lock`, PC_TEST_JANITOR_RAM_MIB: '32768', PC_TEST_SPACE_FREE_MB: '2048' };
  const preview = ps(probe, ['--dry-run'], packEnv);
  assert.equal((preview.match(/would remove stale Git temporary pack /g) || []).length, stores.length + 1, preview);
  for (const file of [stale, ...copies, ...leftAlone]) assert(exists(file), file);
  const traceFile = path.join(fixture, 'pack-gc-trace.jsonl');
  // At the nightly scan target and job floor, with no room for even this mirror's loose object.
  const live = ps(probe, ['--nightly'], { ...packEnv, PC_TEST_JANITOR_NOW: '2026-12-02T09:30:00Z', GIT_TRACE2_EVENT: traceFile });
  assert.equal((live.match(/removed stale Git temporary pack /g) || []).length, stores.length + 2, live);
  assert.match(live, /nightly git gc skipped .* disk free, need more than .* floor .* repack/);
  assert.doesNotMatch(fs.readFileSync(traceFile, 'utf8'), /"name":"gc"/);
  for (const file of [stale, ...copies, atCutoff]) assert(!exists(file), file);
  for (const file of leftAlone.filter(file => file !== atCutoff)) assert(exists(file), file);
  console.log('PASS janitor: stale closed hard links swept, fresh and protected packs kept, tight disk skips repack');
}
function checkJanitor() {
  git('init', '-q', '-b', 'main', seed);
  put(path.join(seed, 'tracked.txt'), 'original\n');
  git('-C', seed, 'add', '.');
  git('-C', seed, 'commit', '-qm', 'main');
  git('clone', '-q', '--bare', seed, remote);
  git('-C', seed, 'checkout', '-qb', 'codex/issue-102');
  put(path.join(seed, 'docs/shots/issue-102-codex/shot.png'), 'published image');
  put(path.join(seed, 'docs/shots/issue-102-codex/capture.png'), 'verified copy');
  git('-C', seed, 'add', '.');
  git('-C', seed, 'commit', '-qm', 'published');
  git('-C', seed, 'push', '-q', remote, 'codex/issue-102');
  const commit = git('-C', seed, 'rev-parse', 'HEAD');
  fs.mkdirSync(root, { recursive: true });
  git('clone', '-q', '--mirror', remote, mirror);
  const retiredMirror = path.join(root, 'repo-mirror-g.git');
  git('clone', '-q', '--mirror', '--no-hardlinks', remote, retiredMirror);
  const liveMirror = path.join(root, 'repo-mirror-h.git');
  git('clone', '-q', '--mirror', '--no-hardlinks', remote, liveMirror);
  const retired = clone(path.join(root, 'board_g/repo'));
  const live = clone(path.join(root, 'board_h/repo'));
  const newLanes = ['k', 'l'].map(id => {
    const checkout = clone(path.join(root, `board_${id}/repo`));
    const laneMirror = path.join(root, `repo-mirror-${id}.git`);
    git('clone', '-q', '--mirror', '--no-hardlinks', remote, laneMirror);
    return [checkout, laneMirror];
  });
  const marked = clone(path.join(root, 'board_d/repo-kept-50a2b06e'));
  const kept = clone(path.join(root, 'board_d/repo-kept-fixture'));
  put(path.join(kept, 'commit.txt'), 'unpublished commit\n');
  git('-C', kept, 'add', 'commit.txt');
  git('-C', kept, 'commit', '-qm', 'local');
  const local = git('-C', kept, 'rev-parse', 'HEAD');
  git('-C', kept, 'update-ref', '-d', 'refs/remotes/origin/HEAD');
  put(path.join(kept, 'tracked.txt'), 'staged\n');
  git('-C', kept, 'add', 'tracked.txt');
  put(path.join(kept, 'tracked.txt'), 'unstaged\n');
  put(path.join(kept, 'untracked.txt'), 'untracked\n');
  const active = clone(path.join(root, 'board_h/repo-kept-running'));
  const fresh = clone(path.join(root, 'board_d/repo-kept-recent'));
  const slot = clone(path.join(root, 'work217/slot_kimi/repo'));
  const bench = path.join(root, 'look_bench/issue-101');
  put(path.join(bench, 'done.txt'), 'PASS\n');
  put(path.join(bench, 'sheets/proof.png'), 'saved sheet');
  const job = path.join(root, 'board/issue-102');
  put(path.join(job, 'status.json'), JSON.stringify({ status: 'checked_push', branch: 'codex/issue-102', commit, finished: old }));
  for (const name of ['bench','look-bench']) put(path.join(job, name, 'sheets', 'capture.png'), 'verified copy');
  // The relay can prove one run, but not a clip at the wrong path or one with changed bytes.
  git('-C', seed, 'checkout', '-qb', 'pc-out-look-bench-runs');
  for (const name of ['confirmed', 'missing', 'changed']) put(path.join(seed, name, 'DONE.txt'), '0123abcd\n');
  put(path.join(seed, 'confirmed/moments/clip.mp4'), 'relayed clip');
  put(path.join(seed, 'missing/moments/other.mp4'), 'same bytes, different path');
  put(path.join(seed, 'changed/moments/clip.mp4'), 'original clip');
  git('-C', seed, 'add', '.');
  git('-C', seed, 'commit', '-qm', 'relayed runs');
  git('-C', seed, 'push', '-q', remote, 'pc-out-look-bench-runs');
  git('clone', '-q', '--mirror', remote, path.join(root, 'relay-mirror.git'));
  const mixedBench = path.join(root, 'look_bench/issue-103');
  put(path.join(mixedBench, 'done.txt'), 'PASS\n');
  put(path.join(mixedBench, 'sheets/proof.png'), 'local sheet');
  const mixedCapture = path.join(job, 'look-bench');
  for (const capture of [mixedBench, mixedCapture, path.join(job, 'bench')]) {
    put(path.join(capture, 'runs/confirmed/DONE.txt'), '0123abcd\n');
    put(path.join(capture, 'runs/confirmed/moments/clip.mp4'), 'relayed clip');
  }
  put(path.join(mixedBench, 'runs/missing/DONE.txt'), '0123abcd\n');
  const missingClip = put(path.join(mixedBench, 'runs/missing/moments/clip.mp4'), 'same bytes, different path');
  put(path.join(mixedCapture, 'runs/changed/DONE.txt'), '0123abcd\n');
  const changedClip = put(path.join(mixedCapture, 'runs/changed/moments/clip.mp4'), 'changed clip');
  const shots = path.join(job, 'shots');
  put(path.join(shots, 'shot.png'), 'published image');
  const badShots = path.join(root, 'board_b/issue-102/shots');
  put(path.join(path.dirname(badShots), 'status.json'), fs.readFileSync(path.join(job, 'status.json')));
  put(path.join(badShots, 'shot.png'), 'not the published image');
  put(path.join(root, 'board/live_lanes.txt'), 'board board_b board_d board_h board_k board_l\n');
  put(path.join(root, 'janitor_keep.txt'), marked + '\n');
  dateTree(root, old);
  // Keep this eligible copy the newest among the old copies. A recent child with an old directory still keeps its checkout.
  dateTree(kept, new Date('2026-12-01T11:00:00Z'));
  fs.utimesSync(path.join(fresh, 'tracked.txt'), recent, recent);
  const blocked = { PC_TEST_COMMAND_LINES: `agent "${active}"\npowershell.exe -File "C:\\tools\\codex_issue.ps1" run 103 "${path.join(root, 'board_d/repo')}"` };
  const alert = path.join(root, 'board/ALERT_disk.txt');
  const dry = ps(path.join(tools, 'janitor.ps1'), ['--dry-run'], blocked);
  for (const kind of ['kept checkout','look bench home','lane capture','retired checkout','retired mirror','old shots','idle slot']) {
    assert.match(dry, new RegExp(`deep ${kind} would remove`));
  }
  for (const capture of [mixedBench, mixedCapture]) {
    const verified = path.join(capture, 'runs/confirmed');
    assert(dry.includes(`deep capture run would remove: ${verified}`), dry);
    assert(exists(verified), 'dry run did not remove the relayed run');
  }
  assert.match(dry, /unproven result stays local: moments\/clip\.mp4/);
  assert.match(dry, /result differs on the relay: changed\/moments\/clip\.mp4/);
  assert(!dry.includes(`deep look bench home would remove: ${mixedBench}`), dry);
  assert(!dry.includes(`deep lane capture would remove: ${mixedCapture}`), dry);
  assert(!exists(alert));
  assert(!fs.readdirSync(path.join(root, 'board')).some(n => n.startsWith('kept_saves_')));
  const log = ps(path.join(tools, 'janitor.ps1'), ['--low-space'], blocked);
  for (const dir of [kept, bench, path.join(job, 'bench'), retired, retiredMirror, shots, slot,
    path.join(mixedBench, 'runs/confirmed'), path.join(mixedCapture, 'runs/confirmed')]) {
    assert(!exists(dir), `should remove ${dir}\n${log}`);
  }
  assert.equal(fs.readFileSync(missingClip, 'utf8'), 'same bytes, different path');
  assert.equal(fs.readFileSync(changedClip, 'utf8'), 'changed clip');
  assert.equal(fs.readFileSync(path.join(mixedBench, 'sheets/proof.png'), 'utf8'), 'local sheet');
  assert.equal(fs.readFileSync(path.join(mixedCapture, 'sheets/capture.png'), 'utf8'), 'verified copy');
  for (const dir of [marked, live, liveMirror, mirror, active, fresh, badShots, ...newLanes.flat()]) assert(exists(dir), `must keep ${dir}`);
  assert(log.indexOf('deep retired mirror removed') < log.indexOf('deep old shots removed'), 'larger candidates must go first');
  const saves = path.join(root, 'board/kept_saves_20261201');
  const backup = path.join(saves, fs.readdirSync(saves).find(n => n.startsWith('board_d_repo-kept-fixture_')));
  for (const name of ['salvage.patch','salvage-index.patch','untracked.zip','salvage.bundle']) {
    assert(exists(path.join(backup, name)), `missing verified backup ${name}: ${fs.readdirSync(backup)}`);
  }
  assert.match(git('bundle', 'list-heads', path.join(backup, 'salvage.bundle')), new RegExp(local));
  const shelves = path.join(root, 'board/kept_sheets_20261201');
  const sheet = fs.readdirSync(shelves).find(n => n.startsWith('look_bench_issue-101_'));
  assert.equal(fs.readFileSync(path.join(shelves, sheet, 'proof.png'), 'utf8'), 'saved sheet');
  const detail = fs.readFileSync(alert, 'utf8');
  assert.match(detail, /25\.0 GB free/);
  assert.match(detail, /on the Board keep list/);
  assert.match(detail, /picture or sidecar not proven/);
  assert.match(detail, /unproven result stays local: moments\/clip\.mp4/);
  assert.equal(log.match(/^ALERT_disk:/gm).length, 1);
  const atTarget = clone(path.join(root, 'board_d/repo-kept-above-target'));
  dateTree(atTarget, old);
  ps(path.join(tools, 'janitor.ps1'), ['--low-space'], { PC_TEST_SPACE_FREE_MB: '409600' });
  assert(exists(atTarget), 'target already reached, no removal');
  assert(!exists(alert), 'recovery clears the alert');

  // An omitted but held lane is not retired by the old active queue's inventory.
  const held = clone(path.join(root, 'board_e/repo'));
  const retiredByQueue = clone(path.join(root, 'board_j/repo'));
  dateTree(held, old);
  dateTree(retiredByQueue, old);
  fs.unlinkSync(path.join(root, 'board/live_lanes.txt'));
  const queue = put(path.join(root, 'board/lane_queue_1201.ps1'), [
    "# Lane E held; J out of service (mirrors).",
    "$lanes = @(@('A','build_b','board'), @('H','build_i','board_h'), @('K','build_l','board_k'), @('L','build_m','board_l'))",
  ].join('\n'));
  const queueDry = ps(path.join(tools, 'janitor.ps1'), ['--dry-run'], { PC_TEST_COMMAND_LINES: `powershell.exe -File "${queue}"` });
  assert(queueDry.includes(`deep retired checkout would remove: ${retiredByQueue}`), queueDry);
  assert(!queueDry.includes(`deep retired checkout would remove: ${held}`), queueDry);
  for (const [checkout, laneMirror] of newLanes) {
    assert(!queueDry.includes(`deep retired checkout would remove: ${checkout}`), queueDry);
    assert(!queueDry.includes(`deep retired mirror would remove: ${laneMirror}`), queueDry);
  }

  // A failed archive must not leave a missing source even on an admitted emergency pass.
  put(path.join(atTarget, 'never-lose.txt'), 'only on disk\n');
  dateTree(atTarget, old);
  put(path.join(root, 'board/kept_saves_20261202'), 'not a directory');
  const failedSave = ps(path.join(tools, 'janitor.ps1'), ['--low-space'], {
    PC_TEST_JANITOR_NOW: '2026-12-02T13:00:00Z', PC_TEST_COMMAND_LINES: `powershell.exe -File "${queue}"`,
  });
  assert(failedSave.includes(`deep kept checkout kept: ${atTarget} (directory is missing or linked:`), failedSave);
  assert(exists(path.join(atTarget, 'never-lose.txt')));
  ps(path.join(tools, 'janitor.ps1'), ['--low-space'], { PC_TEST_SPACE_FREE_MB: '409600' });

  // Recreate a checkout after a checked save, as if the previous removal failed or the lane restored it.
  const arm = path.join(root, 'work217/slot_deepseek');
  const retry = clone(path.join(arm, 'repo-kept-185a93b5'));
  put(path.join(retry, 'local.txt'), 'local commit\n');
  git('-C', retry, 'add', 'local.txt');
  git('-C', retry, 'commit', '-qm', 'local');
  const retryHead = git('-C', retry, 'rev-parse', 'HEAD');
  put(path.join(retry, 'tracked.txt'), 'saved index\n');
  git('-C', retry, 'add', 'tracked.txt');
  put(path.join(retry, 'tracked.txt'), 'working patch\n');
  put(path.join(retry, 'untracked.txt'), 'original extra file\n');
  // Over a day for kept-checkout salvage, but not old enough for the separate seven-day idle-slot pass.
  const salvageAge = new Date('2026-12-02T01:00:00Z');
  dateTree(retry, salvageAge);
  const retrySource = path.join(fixture, 'retry');
  fs.cpSync(retry, retrySource, { recursive: true });
  const newest = path.join(arm, 'repo-kept-newest');
  fs.mkdirSync(newest);
  dateTree(newest, new Date('2026-12-04T09:00:00Z'));
  const nightBench = path.join(root, 'look_bench/issue-104');
  put(path.join(nightBench, 'done.txt'), 'PASS\n');
  put(path.join(nightBench, 'sheets/proof.png'), 'nightly sheet');
  dateTree(nightBench, old);
  put(path.join(root, 'board/live_lanes.txt'), 'board board_b board_d board_e board_h board_k board_l\n');
  const nightSettings = put(path.join(root, 'work217/runner_settings.txt'), 'min_free_gb=60\njanitor_free_gb=120\n');
  const facts = JSON.parse(fs.readFileSync(path.join(tools, 'facts.json'), 'utf8'));
  const neededMiB = (facts.ramFloorGb + facts.janitor.mirrorGcRamGb) * 1024;
  const gcTrace = path.join(fixture, 'gc-trace.jsonl');
  const secondMirror = path.join(root, 'repo-mirror-b.git');
  git('clone', '-q', '--bare', '--no-hardlinks', remote, secondMirror);
  const nightly = (day, mb, ram = String(neededMiB + 1)) => ps(janitor, ['--nightly'], {
    PC_TEST_JANITOR_NOW: `2026-12-${day}T09:30:00Z`, PC_TEST_SPACE_FREE_MB: String(mb),
    PC_TEST_JANITOR_RAM_MIB: ram, GIT_TRACE2_EVENT: gcTrace,
    GIT_TRACE2_CONFIG_PARAMS: 'pack.windowMemory,pack.threads',
  });
  const unknownRam = nightly('01', 122880, 'unavailable');
  assert.match(unknownRam, /nightly git gc deferred until next night: could not read free physical RAM/);
  const exactFloor = nightly('02', 122880, String(neededMiB));
  assert.match(exactFloor, /nightly git gc deferred until next night: .*need more than .*floor .* GC budget/);
  assert(!exists(gcTrace), 'no Git command may run at the threshold or without a RAM reading');
  assert.match(nightly('02', 122880), /janitor skipped: nightly allowance already used/);
  const targetNight = nightly('03', 122880, `${neededMiB + 1},${neededMiB - 1}`);
  assert.match(targetNight, /janitor skipped disk scans: free space already meets target/);
  assert(targetNight.includes(`nightly git gc done: ${mirror}`), targetNight);
  assert.match(targetNight, /nightly git gc deferred until next night/);
  assert(!targetNight.includes(`nightly git gc admitted: ${secondMirror}`), targetNight);
  const config = fs.readFileSync(gcTrace, 'utf8').trim().split(/\r?\n/).map(line => JSON.parse(line))
    .filter(row => row.event === 'def_param').map(row => `${row.param.toLowerCase()}=${row.value}`);
  assert(config.includes('pack.windowmemory=512m') && config.includes('pack.threads=1'), config);
  assert(exists(nightBench) && exists(retry), 'nightly at the configured target did not clean');
  if (process.platform === 'win32') {
    // The limit belongs to the whole Windows job and must remain in force after Resume().
    const alloc = put(path.join(fixture, 'gc-allocate.js'), `
console.log('child started');
try { Buffer.alloc(256 * 1024 ** 2, 1); console.log('allocation succeeded'); }
catch { process.exitCode = 7; }
`);
    const probe = put(path.join(fixture, 'gc-cap.ps1'), `
$ErrorActionPreference = 'Stop'
. (Join-Path $env:GC_PROBE_TOOLS 'run_timeout.ps1') -LibraryOnly
Initialize-RunTree
$command = '"' + $env:GC_PROBE_NODE + '" "' + $env:GC_PROBE_ALLOC + '"'
$tree = [RunnerStep]::new($command, $PWD.Path, 'gc-cap.out', 'gc-cap.err', $null, 128MB)
$child = $null
try {
  $child = [Diagnostics.Process]::GetProcessById($tree.Pid)
  $null = $child.Handle
  $tree.Resume()
  if (-not $child.WaitForExit(10000)) { throw 'GC memory probe timed out' }
  Write-Output "child exit $($child.ExitCode)"
  Get-Content -LiteralPath 'gc-cap.out'
} finally {
  $tree.Dispose()
  if ($child) { $child.Dispose() }
}
`);
    const cap = ps(probe, [], { GC_PROBE_TOOLS: tools, GC_PROBE_NODE: process.execPath, GC_PROBE_ALLOC: alloc });
    assert.match(cap, /child started/);
    assert.doesNotMatch(cap, /allocation succeeded|child exit 0/);
  }
  const deepNight = nightly('04', 100000);
  assert.match(deepNight, /deep look bench home removed/);
  assert(deepNight.includes(`nightly git gc done: ${secondMirror}`), deepNight);
  assert(!exists(nightBench) && !exists(retry), deepNight);
  for (const dir of newLanes.flat()) assert(exists(dir), `nightly must keep live lane storage: ${dir}`);
  const salvage = path.join(root, 'salvage');
  const original = path.join(salvage, `slot_deepseek_${path.basename(retry)}`);
  const evidence = dir => Object.fromEntries(fs.readdirSync(dir).sort().map(n => [n, fs.readFileSync(path.join(dir, n))]));
  assert(exists(original), deepNight);
  const saved = evidence(original);
  assert.match(git('bundle', 'list-heads', path.join(original, 'salvage.bundle')), new RegExp(retryHead));
  const restore = (dir, age = salvageAge) => { fs.cpSync(retrySource, dir, { recursive: true }); dateTree(dir, age); };
  restore(retry);
  const conflicts = ['index', 'zip', 'bundle'];
  for (const part of conflicts) {
    const checkout = path.join(arm, `repo-kept-${part}`);
    restore(checkout);
    const stale = path.join(salvage, `slot_deepseek_repo-kept-${part}`);
    fs.cpSync(original, stale, { recursive: true });
    if (part === 'index') {
      put(path.join(checkout, 'tracked.txt'), 'different staged bytes\n');
      git('-C', checkout, 'add', 'tracked.txt');
      put(path.join(checkout, 'tracked.txt'), 'working patch\n');
    } else if (part === 'zip') put(path.join(checkout, 'untracked.txt'), 'not in the old zip\n');
    else {
      const bundle = saved['salvage.bundle'];
      put(path.join(stale, 'salvage.bundle'), bundle.subarray(0, bundle.length - 8));
    }
    dateTree(checkout, salvageAge);
  }
  const freshRetry = path.join(arm, 'repo-kept-too-new');
  restore(freshRetry, new Date('2026-12-04T20:00:00Z'));
  dateTree(newest, new Date('2026-12-05T09:00:00Z'));
  const retryLog = nightly('05', 100000);
  assert(retryLog.includes(`salvage already verified: ${original}`), retryLog);
  assert(!exists(retry) && exists(freshRetry) && exists(newest), retryLog);
  assert.match(retryLog, /repo-kept-too-new .*holds local work and was touched in the last day/);
  assert.deepEqual(evidence(original), saved);
  assert.deepEqual(fs.readdirSync(salvage).filter(n => n.startsWith(path.basename(original))), [path.basename(original)]);
  for (const part of conflicts) {
    const base = `slot_deepseek_repo-kept-${part}`;
    assert(!exists(path.join(arm, `repo-kept-${part}`)), retryLog);
    const suffixes = fs.readdirSync(salvage).filter(n => n.startsWith(`${base}-`));
    assert.equal(suffixes.length, 1, retryLog);
    const previous = evidence(path.join(salvage, base));
    const next = evidence(path.join(salvage, suffixes[0]));
    const file = { index: 'salvage-index.patch', zip: 'untracked.zip', bundle: 'salvage.bundle' }[part];
    assert.notDeepEqual(next[file], previous[file], `${part} mismatch needs a new backup`);
    assert.deepEqual(previous[file], part === 'bundle' ? saved[file].subarray(0, saved[file].length - 8) : saved[file]);
  }

  // A runner with a stub janitor and simulated readings takes the real blocking path repeatedly, then resumes.
  const runner = path.join(fixture, 'runner', 'runner_common.ps1');
  put(runner, fs.readFileSync(path.join(tools, 'runner_common.ps1')));
  put(path.join(path.dirname(runner), 'facts.json'), fs.readFileSync(path.join(tools, 'facts.json')));
  put(path.join(path.dirname(runner), 'janitor.ps1'),
    'Write-Host "fixture janitor $args"\n' +
    'if (Test-Path -LiteralPath $env:R505_ALERT) { Write-Host "alert visible while waiting" }\n' +
    'if ($env:R505_BACKGROUND_RECEIPT) { [IO.File]::WriteAllText($env:R505_BACKGROUND_RECEIPT, [string]$PID) }\n' +
    'exit 0\n');
  const out = path.join(root, 'board/issue-1');
  put(path.join(out, 'result.txt'), '');
  const settings = put(path.join(root, 'work217/runner_settings.txt'), 'min_free_gb=60\njanitor_free_gb=150\n');
  const wait = ps(runner, ['space', out, settings, root, 'real'], {
    PC_TEST_SPACE_SEQUENCE_MB: '34816,34816,35840,35840,65536', R505_ALERT: alert,
  });
  assert.equal((wait.match(/fixture janitor --low-space/g) || []).length, 2, wait);
  assert.match(wait, /rechecking in 10 minutes/);
  assert.match(wait, /alert visible while waiting/);
  assert.match(wait, /disk space recovered; starting the waiting job/);
  assert(!exists(alert));
  assert(!exists(path.join(out, 'status.json')), 'the disk wait did not fail the job');
  const receipt = path.join(fixture, 'background-pid');
  assert.match(ps(runner, ['space', out, settings, root, 'real'], {
    PC_TEST_SPACE_SEQUENCE_MB: '100000,100000', R505_BACKGROUND_RECEIPT: receipt,
  }), /below janitor_free_gb=400 but meets the 60 GB job floor; starting cleanup in the background/);
  if (process.platform === 'win32') {
    // Wait for PowerShell to stop touching the TEMP profile before replacing the stub.
    const waitForStub = put(path.join(fixture, 'wait-background.ps1'), `
param($Receipt)
$deadline = [DateTime]::UtcNow.AddSeconds(15)
do {
  if (Test-Path -LiteralPath $Receipt) { $childId = [IO.File]::ReadAllText($Receipt) }
  if ($childId -match '^\\d+$') { break }
  Start-Sleep -Milliseconds 100
} while ([DateTime]::UtcNow -lt $deadline)
if (-not $childId) { throw 'background janitor did not write its fixture receipt' }
$child = Get-Process -Id ([int]$childId) -ErrorAction SilentlyContinue
if ($child -and -not $child.WaitForExit(15000)) { throw 'background janitor did not exit' }
`);
    ps(waitForStub, [receipt]);
  }
  const version = 'acf6a005df69';
  const liveTools = path.join(root, 'tools_live', version, 'pc');
  const current = put(path.join(root, 'tools_live/current.txt'), `${version}\n`);
  const janitorFiles = ['janitor.ps1', 'runner_common.ps1', 'janitor_salvage.ps1', 'janitor_neon.ps1', 'janitor_relay.ps1',
    'relay_cleanup_manifest.ps1', 'janitor_export.ps1', 'janitor_relay_trim.ps1', 'janitor_relay2_retention.ps1', 'disk_space.ps1', 'facts.json',
    'janitor_shared_godot.ps1', 'shared_godot_import.ps1', 'jobs/slot_payloads.ps1', 'ephemeral.ps1', 'janitor_ephemeral.ps1'];
  for (const name of janitorFiles) put(path.join(liveTools, name), fs.readFileSync(path.join(tools, name)));
  const background = (minutes, extra = {}) => completedBackground(() => ps(runner, ['space', out, settings, root, 'real'], {
    PC_TEST_SPACE_SEQUENCE_MB: '100000,100000', PC_TEST_SPACE_FREE_MB: '100000', PC_JANITOR_CAP_SECONDS: '0',
    PC_TEST_JANITOR_NOW: `2026-12-06T13:${minutes}:00Z`, ...extra,
  }));
  const launched = background('00');
  assert.match(launched.output, /below janitor_free_gb=400 but meets the 60 GB job floor; starting cleanup in the background/);
  assert.doesNotMatch(launched.output, /using lane copy/);
  function assertReceipt(log, script, code) {
    assert(log.includes(`janitor script: ${script}`), log);
    assert.match(log, /^janitor --low-space at /m);
    assert.match(log, /^free space before: 104857600000 bytes/m);
    assert.match(log, /^free space after: 104857600000 bytes/m);
    assert.match(log, /^observed space freed: 0[.,]000 GB/m);
    assert.match(log, new RegExp(`janitor exited with code ${code}\\s*$`));
  }
  assertReceipt(launched.log, path.join(liveTools, 'janitor.ps1'), 0);
  const throttled = background('01');
  assertReceipt(throttled.log, path.join(liveTools, 'janitor.ps1'), 0);
  assert.match(throttled.log, /janitor skipped: hourly allowance already used/);
  assert.doesNotMatch(throttled.log, /time: TEMP folders done/);
  const failed = background('02', { PC_RUN_TEMP: path.join(fixture, 'missing-temp') });
  assertReceipt(failed.log, path.join(liveTools, 'janitor.ps1'), 1);
  assert.match(failed.log, /janitor stopped/);
  put(current, '000000000000\n'); // The pointer is valid, but that installed version has no janitor.
  for (const name of janitorFiles) put(path.join(path.dirname(runner), name), fs.readFileSync(path.join(tools, name)));
  const fallback = background('03');
  assert.match(fallback.output, /WARNING: tools_live janitor unavailable .*using lane copy/);
  assertReceipt(fallback.log, path.join(path.dirname(runner), 'janitor.ps1'), 0);

  // Fail disk reads only after the scan. The alert path must not lose the exit receipt.
  put(current, `${version}\n`);
  const installed = path.join(liveTools, 'janitor.ps1');
  const janitorSource = fs.readFileSync(installed, 'utf8');
  const summaryHook = 'function Write-CleanupKinds($mode) {';
  assert(janitorSource.includes(summaryHook));
  put(installed, janitorSource.replace(summaryHook,
    `${summaryHook}\n  $env:PC_TEST_SPACE_FREE_MB = 'fixture final space read failure'`));
  const noFinalSpace = background('00', { PC_TEST_JANITOR_NOW: '2026-12-06T14:00:00Z' });
  assert.match(noFinalSpace.log, /^janitor --low-space at /m);
  assert.match(noFinalSpace.log, /^free space before: 104857600000 bytes/m);
  assert.match(noFinalSpace.log, /^time: TEMP folders done/m);
  assert.match(noFinalSpace.log, /^could not read final free space: .*fixture final space read failure/m);
  assert.match(noFinalSpace.log, /^free space after: unavailable/m);
  assert.match(noFinalSpace.log, /^observed space freed: unavailable/m);
  assert.match(noFinalSpace.log, /janitor exited with code 0\s*$/);
  // The low-space wait must never hold the checkout lock (the janitor needs it). Either the wait comes before the
  // lock is taken, or the lock taken before it is released first (issue 2832: codex_issue.ps1 checks its tools under
  // the guard, releases it for the disk wait, then retakes it and rechecks).
  for (const [file, lock, release] of [['codex_issue.ps1', '$lock = Open-CodexCheckoutGuard', '$lock.Dispose()'],
    ['work_issue.ps1', '$slotLock = Open-HeldLock', '$slotLock.Dispose()']]) {
    const source = fs.readFileSync(path.join(tools, file), 'utf8');
    const waitAt = source.indexOf('Wait-PcDiskBeforeCheckout');
    const lockAt = source.indexOf(lock);
    const releasedAt = source.lastIndexOf(release, waitAt);
    assert(waitAt >= 0 && lockAt >= 0, `${file} must have a disk wait and a checkout lock`);
    assert(waitAt < lockAt || (releasedAt > lockAt && releasedAt < waitAt), `${file} must not hold the checkout lock during the disk wait`);
  }
  console.log('PASS janitor_r505_tests: deep cleanup and target, salvage retries, nightly RAM gate and bounded Git, tools_live background receipts');
}
function checkFinishedOutputs() {
  const testProfile = path.join(fixture, 'p');
  const pc = path.join(testProfile, 'Downloads', 'voidsworn_test');
  const code = path.join(fixture, 'finished-code');
  const source = path.join(fixture, 'finished-origin.git');
  const pcMirror = path.join(pc, 'repo-mirror.git');
  const relaySeed = path.join(fixture, 'finished-relay');
  const relay = path.join(pc, 'relay2-mirror.git');
  const when = '2026-12-08T13:00:00Z';
  const aged = new Date('2026-12-06T11:00:00Z');
  const fault = new Date('2026-12-08T12:50:00Z');
  const keep = [];
  const remove = [];
  const waiters = new Map();
  const writeWaiter = (name, target, home = 'board/waiters') => {
    const content = `# wait on ${target}\n`;
    const script = put(path.join(pc, home, name), content);
    waiters.set(script, content);
    return script;
  };
  git('init', '-q', '-b', 'main', code);
  put(path.join(code, 'tracked.txt'), 'original\n');
  git('-C', code, 'add', '.');
  git('-C', code, 'commit', '-qm', 'base');
  const scratchPin = git('-C', code, 'rev-parse', 'HEAD');
  git('-C', code, 'commit', '--allow-empty', '-qm', 'move main beyond the scratch pin');
  git('clone', '-q', '--mirror', code, source);
  fs.mkdirSync(pc, { recursive: true });
  git('clone', '-q', '--mirror', source, pcMirror);
  git('-C', code, 'switch', '-qc', 'scratch-local-only');
  git('-C', code, 'commit', '--allow-empty', '-qm', 'unpublished scratch pin');
  const privatePin = git('-C', code, 'rev-parse', 'HEAD');
  git('--git-dir', pcMirror, 'fetch', '-q', code, 'HEAD:refs/heads/scratch-local-only');
  git('-C', code, 'switch', '-q', 'main');
  git('init', '-q', '-b', 'pc-out-3309', relaySeed);
  const queue = path.join(pc, 'queue');
  for (const folder of ['running','done','failed','logs']) fs.mkdirSync(path.join(queue, folder), { recursive: true });
  const pathFor = (home, relative) => path.join(pc, home, relative);
  const jobs = [
    ['job2924r7', 'scratch', 'bake/plate.png', 'FAILED: bake\n', 'remove'],
    ['job2924r7', 'scratch_old_010514', 'test.glb', 'FAILED: bake\n', 'remove'],
    ['job2925r1', 'scratch', 'test.glb', 'FAILED\n', 'waiter'],
    ['job2926r1', 'scratch', 'test.glb', null, 'running'],
    ['job2927r1', 'scratch', 'script.gd', 'FAILED\n', 'keep'],
    ['job2928r1', 'scratch', 'test.glb', 'FAILED\n', 'recent'],
    ['job2929r1', 'scratch', 'bakes/test_normal.png', 'FAILED\n', 'keep'],
    ['job2930r1', 'scratch', 'bakes/test_normal.png', 'FAILED\n', 'keep'],
    ['job2931r1', 'scratch', 'test.glb', 'PASS\n', 'keep'],
    ['job2932r1', 'scratch', 'test.glb', 'FAILED\n', 'keep'],
    ['job2933r1', 'scratch', 'test.glb', 'FAILED\n', 'keep'],
    ['job2934r1', 'scratch', 'test.glb', 'FAILED\n', 'keep'],
    ['job2935r1', 'scratch', 'test.glb', 'FAILED\n', 'keep'],
    ['job2936r1', 'scratch', 'test.glb', 'PASS\n', 'remove'],
    ['job2937r1', 'scratch', 'test.glb', 'PASS\n', 'keep'],
    ['job2938r1', 'scratch', 'bakes/test_normal.png', 'PASS\n', 'keep'],
    ['job2939r1', 'scratch', 'bakes/test_normal.png', 'FAILED\n', 'keep'],
    ['job2940r1', 'scratch', 'bakes/test_normal.png', 'PASS\n', 'keep'],
    ['job2941r1', 'scratch', 'bakes/test_normal.png', 'PASS\n', 'keep'],
    ['job2942r1', 'scratch', 'bakes/test_normal.png', 'PASS\n', 'keep'],
    ['job2943r1', 'scratch', 'bakes/test_normal.png', 'PASS\n', 'keep'],
    ['job2944r1', 'scratch', 'test.glb', 'PASS\n', 'keep'],
    ['job2945r1', 'scratch', 'bakes/test_normal.png', 'PASS\n', 'keep'],
    ['opus3055exe', 'repo/godot/.godot', 'imported/ship.ctex', 'PASS\n', 'remove'],
    ['opus3056exe', 'repo/godot/.godot', 'imported/ship.ctex', 'PASS\n', 'waiter'],
    ['opus3057exe', 'repo/godot/.godot', 'imported/ship.ctex', null, 'running'],
    ['opus3058exe', 'repo/godot/.godot', 'imported/user.gd', 'PASS\n', 'keep'],
    ['opus3059exe', 'repo/godot/.godot', 'imported/ship.ctex', 'PASS\n', 'queue'],
    ['opus3060exe', 'repo/godot/.godot', 'imported/tracked.ctex', 'PASS\n', 'keep'],
    ['opus3061exe', 'repo/godot/.godot', 'imported/ship.ctex', 'PASS\n', 'queue_b/running'],
  ];
  const outside = put(path.join(fixture, 'shared-outside'), 'external link target');
  for (const [home, sub, file, done, outcome] of jobs) {
    const dest = pathFor(home, sub);
    put(path.join(dest, file), home);
    if (home === 'job2924r7') fs.linkSync(outside, path.join(dest, 'shared.glb'));
    if (done) put(pathFor(home, 'done.txt'), done);
    if (outcome === 'waiter') writeWaiter(`wait_${home}.ps1`, dest, 'board');
    if (outcome === 'queue') put(path.join(queue, `q_${home}.bat`), `rem job folder ${dest}\n`);
    if (outcome === 'queue_b/running') put(pathFor(outcome, `q_${home}.bat`), `rem job folder ${dest}\n`);
    (outcome === 'remove' ? remove : keep).push(dest);
  }
  const staleWaiter = writeWaiter('wait ended job.ps1', pathFor('job2924r7', ''));
  for (const issue of [2924, 2925, 2928, 2931, 2932, 2933, 2934, 2936, 2937, 2938, 2939, 2940, 2941, 2942, 2943, 2944, 2945]) {
    put(pathFor(`job${issue}r${issue === 2924 ? 7 : 1}`, 'repo_commit.txt'), `${scratchPin}\n`);
  }
  put(pathFor('job2930r1', 'checkouts.txt'), `bake ${scratchPin}\n`);
  put(pathFor('job2935r1', 'repo_commit.txt'), `${privatePin}\n`);
  fs.mkdirSync(pathFor('job2929r2', ''));
  put(pathFor('job2930r2', 'scratch/bake/plate.png'), 'new run bake output');
  put(pathFor('job2930r2', 'done.txt'), 'FAILED: later export check\n');
  fs.mkdirSync(pathFor('job2932r2', ''));
  put(pathFor('job2933r2', 'scratch/test.glb'), 'still running');
  put(pathFor('job2934r2', 'done.txt'), 'PASS\n');
  put(pathFor('job2934r2', 'out/run.log'), 'only a log');
  const datedOut = 'out_20261208_125500_1';
  put(pathFor('job2935r2', 'done.txt'), 'PASS\n');
  put(pathFor('job2935r2', `${datedOut}/test.glb`), 'output, but old pin is local-only');
  for (const issue of [2938, 2939, 2945]) {
    put(pathFor(`job${issue}r1`, 'scratch/test.glb'), 'old hull');
    put(pathFor(`job${issue}r2`, 'scratch/test.glb'), 'new hull');
    put(pathFor(`job${issue}r2`, 'done.txt'), 'PASS\n');
  }
  put(pathFor('job2938r2', 'scratch/bake/test_normal.png'), 'same name at the wrong path');
  for (const issue of [2939, 2945]) {
    put(pathFor(`job${issue}r2`, `${datedOut}/bakes/test_normal.png`), 'new normal map at the same path');
  }
  put(pathFor('job2940r2', 'scratch/bakes/test_normal.png'), 'complete path but failed run');
  put(pathFor('job2940r2', 'done.txt'), 'FAILED\n');
  put(pathFor('job2941r2', 'scratch/bakes/test_normal.png'), '');
  put(pathFor('job2941r2', 'done.txt'), 'PASS\n');
  const staleMap = put(pathFor('job2942r2', 'scratch/bakes/test_normal.png'), 'predates this run');
  put(pathFor('job2942r2', 'done.txt'), 'PASS\n');
  put(pathFor('job2943r2', 'scratch/bakes/test_normal.png'), 'complete path but ambiguous result');
  put(pathFor('job2943r2', 'done.txt'), 'PASS\nFAILED\n');
  put(pathFor('job2943r2', 'status.txt'), 'PASS\n');
  const trackedCache = pathFor('opus3060exe','repo');
  git('init','-q',trackedCache);
  git('-C',trackedCache,'add','godot/.godot/imported/tracked.ctex');
  git('-C',trackedCache,'commit','-qm','a real tracked file with a cache name');
  for (const [packet, mode] of [['sent','remove'], ['built','binary'], ['waiting','waiter'], ['running','running'], ['unproven','keep']]) {
    const folder = pathFor('relay_stage_3309', packet);
    const staged = mode === 'remove';
    const output = put(path.join(folder, staged ? 'new/godot/gen/manifest.json' : 'new/game.pck'), staged ? '{}' : 'rebuildable pack');
    const receiptName = staged ? 'relay_branch.txt' : 'relay_receipt.txt';
    const logName = staged ? 'exe/g2_export_log.txt' : 'export.log';
    put(path.join(folder, receiptName), staged ? 'relay2/pc-out-opus3309 out_20261208_000000_1\n' : `relay2/pc-out-3309 ${packet}\n`);
    if (mode !== 'running') put(path.join(folder, 'done.txt'), staged ? 'FAILED: export check\n' : 'PASS\n');
    put(path.join(folder, logName), 'Godot export finished\n');
    for (const file of [receiptName,'done.txt',logName]) {
      if (exists(path.join(folder, file))) put(path.join(relaySeed, packet, file), fs.readFileSync(path.join(folder, file)));
    }
    if (staged) {
      const pin = git('-C',code,'rev-parse','HEAD');
      put(path.join(folder,'checkouts.txt'), `new ${pin}\n`);
      put(path.join(relaySeed,packet,'checkouts.txt'), `new ${pin}\n`);
      put(path.join(relaySeed,packet,'new/godot/gen/manifest.json'), fs.readFileSync(output));
    }
    if (mode === 'keep') put(path.join(folder, 'export.log'), 'changed after relay\n');
    if (mode === 'waiter') writeWaiter('wait-export.ps1', path.dirname(output));
    (['remove','binary'].includes(mode) ? remove : keep).push(path.join(folder,'new'));
  }
  git('-C', relaySeed, 'add', '.');
  git('-C', relaySeed, 'commit', '-qm', 'export receipts');
  git('-C', relaySeed, 'branch', 'pc-out-3309r5exe');
  git('-C', relaySeed, 'rm', '-rq', 'sent');
  git('-C', relaySeed, 'commit', '-qm', 'separate the staged run branch');
  // The old PASS in 2944 has one exact match but the relay is missing a map.
  put(pathFor('job2944r1', 'scratch/bakes/test_normal.png'), 'only local normal map');
  for (const [issue, contents] of [[2936, 'job2936r1'], [2937, 'different bytes'], [2944, 'job2944r1']]) {
    const home = `job${issue}r1`;
    put(pathFor(home, 'relay_receipt.txt'), `relay2/pc-out-${home} ${home}\n`);
    put(path.join(relaySeed, home, 'scratch/test.glb'), contents);
    git('-C', relaySeed, 'add', home);
    git('-C', relaySeed, 'commit', '-qm', `relay ${home}`);
    git('-C', relaySeed, 'branch', `pc-out-${home}`);
  }
  git('clone', '-q', '--mirror', relaySeed, relay);
  const quarantine = name => path.join(pc, `slots/slot_gpu_${name}`, 'saved-leftovers', String(name).repeat(32));
  for (const [n, mode] of [[1,'remove'],[2,'waiter'],[3,'running'],[4,'unpublished'],[5,'recent']]) {
    const archive = quarantine(n);
    const repo = path.join(archive, 'original_repo');
    fs.mkdirSync(archive, { recursive: true });
    git('clone', '-q', pcMirror, repo);
    put(path.join(archive, 'released_hold.txt'), 'old released hold\n');
    if (mode === 'unpublished') {
      put(path.join(repo, 'private.txt'), 'not on origin\n');
      git('-C', repo, 'add', '.');
      git('-C', repo, 'commit', '-qm', 'unpublished');
      // A local-only mirror ref is not proof of publication.
      git('--git-dir', pcMirror, 'fetch', '-q', repo, 'HEAD:refs/heads/local-only');
    }
    if (mode === 'remove') {
      put(path.join(repo, 'tracked.txt'), 'staged text\n');
      git('-C', repo, 'add', 'tracked.txt');
      put(path.join(repo, 'tracked.txt'), 'working text\n');
      put(path.join(repo, 'unique.txt'), 'not disposable\n');
      put(path.join(repo, 'godot/.godot/imported/ship.ctex'), 'generated');
    }
    if (mode === 'waiter') writeWaiter('wait-slot.ps1', archive, 'board');
    if (mode === 'remove') writeWaiter('wait ended slot.ps1', archive);
    (mode === 'remove' ? remove : keep).push(archive);
  }
  dateTree(pc, aged);
  for (const issue of [2928, 2929, 2930, 2932, 2933, 2934, 2935, 2938, 2939, 2940, 2941, 2942, 2943, 2945]) {
    fs.utimesSync(pathFor(`job${issue}r1`, 'done.txt'), fault, fault);
  }
  const started = new Date('2026-12-08T12:55:00Z');
  const written = new Date('2026-12-08T12:56:00Z');
  const newerRuns = [2929, 2930, 2932, 2933, 2934, 2935, 2938, 2939, 2940, 2941, 2942, 2943, 2945].map(issue => pathFor(`job${issue}r2`, ''));
  for (const home of newerRuns) {
    dateTree(home, written);
    fs.utimesSync(home, started, started);
  }
  fs.utimesSync(staleMap, aged, aged);
  if (process.platform === 'win32') {
    run(shell, ['-NoProfile','-Command', 'foreach ($p in ($env:TEST_NEW_RUNS -split "`n")) { [IO.Directory]::SetCreationTimeUtc($p, [DateTimeOffset]::Parse($env:TEST_NEW_TIME).UtcDateTime) }'],
      { TEST_NEW_RUNS: newerRuns.join('\n'), TEST_NEW_TIME: started.toISOString() });
  }
  fs.utimesSync(quarantine(5), fault, fault);
  const scratchWaiter = pathFor('board', 'wait_job2925r1.ps1');
  const cacheWaiter = pathFor('board', 'wait_opus3056exe.ps1');
  const slotWaiter = pathFor('board', 'wait-slot.ps1');
  const opts = { USERPROFILE: testProfile, PC_TEST_MIRROR: pcMirror, PC_TEST_SOURCE: source,
    PC_TEST_RELAY2_SOURCE: relaySeed, PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: pc, PC_TEST_JANITOR_NOW: when,
    PC_TEST_COMMAND_LINES: [
      `godot "${pathFor('opus3057exe', 'repo')}"`,
      `worker "${quarantine(3)}"`,
      `2901 powershell.exe -File "${scratchWaiter}" -Folder "${pathFor('job2925r1', '')}"`,
      '2902 powershell.exe -File .\\board\\wait_opus3056exe.ps1',
      '2903 powershell.exe -File wait-export.ps1',
      `2904 powershell.exe -File "${slotWaiter}"`,
      `2905 powershell.exe -File "${staleWaiter}.bak"`,
      `2906 powershell.exe -File "${path.join(fixture, path.basename(staleWaiter))}"`,
    ].join('\n'),
    PC_TEST_SPACE_FREE_MB: String(40 * 1024) };
  const held = ps(janitor, ['--low-space'], { ...opts, PC_TEST_PROCESS_LIST_UNREADABLE: '1',
    PC_TEST_JANITOR_NOW: '2026-12-08T12:40:00Z' });
  const decision = (report, dest) => report.split(/\r?\n/).find(line => line.includes(`${dest} (`)) || '';
  assert.match(decision(held, pathFor('job2924r7', 'scratch')), /^kept .*waiter names this folder .*running processes could not be checked/);
  assert.match(decision(held, pathFor('opus3055exe', 'repo/godot/.godot')), /^kept .*running processes could not be checked/);
  for (const dest of remove) assert(exists(dest), `${dest} should be held when the process list is unreadable\n${held}`);
  const preview = ps(janitor, ['--dry-run'], opts);
  for (const dest of remove) assert(exists(dest) && preview.includes(dest), preview);
  assert(!exists(path.join(pc, 'board/saved_slot_leftovers')), preview);
  const log = ps(janitor, ['--low-space'], opts);
  for (const dest of remove) assert(!exists(dest), `${dest} should be removed\n${log}`);
  for (const dest of keep) assert(exists(dest), `${dest} should be kept\n${log}`);
  assert.match(decision(log, pathFor('opus3059exe', 'repo/godot/.godot')), /queue bat names this folder .*q_opus3059exe\.bat/);
  assert.match(decision(log, pathFor('opus3061exe', 'repo/godot/.godot')), /queue bat names this folder .*q_opus3061exe\.bat/);
  for (const [dest, script, pid] of [
    [pathFor('job2925r1', 'scratch'), scratchWaiter, 2901],
    [pathFor('opus3056exe', 'repo/godot/.godot'), cacheWaiter, 2902],
    [pathFor('relay_stage_3309/waiting', 'new'), pathFor('board/waiters', 'wait-export.ps1'), 2903],
    [quarantine(2), slotWaiter, 2904],
  ]) {
    assert(decision(log, dest).includes(`live waiter names this folder (${script}, PID ${pid})`), log);
  }
  for (const [script, content] of waiters) assert.equal(fs.readFileSync(script, 'utf8'), content);
  assert.match(log, /kept older helper cleanup in .*opus3056exe/);
  assert.match(log, /no current terminal job result/);
  assert.match(log, /not a rebuildable output: script.gd/);
  const scratchDecision = (home, sub = 'scratch') => decision(log, pathFor(home, sub));
  assert.match(scratchDecision('job2924r7'), /removed .*GitHub pin .*FAILED more than 24 hours ago/);
  assert.match(scratchDecision('job2929r1'), /kept .*no recorded job pin/);
  assert.equal(fs.readFileSync(pathFor('job2930r1', 'scratch/bakes/test_normal.png'), 'utf8'), 'job2930r1');
  for (const issue of [2938, 2939, 2945]) {
    const home = `job${issue}r1`;
    assert.equal(fs.readFileSync(pathFor(home, 'scratch/bakes/test_normal.png'), 'utf8'), home);
    assert.equal(fs.readFileSync(pathFor(home, 'scratch/test.glb'), 'utf8'), 'old hull');
  }
  for (const issue of [2930, 2932, 2933, 2934, 2939]) {
    assert.match(scratchDecision(`job${issue}r1`), /kept .*FAILED scratch has no exact match on a confirmed relay/);
  }
  assert.match(scratchDecision('job2935r1'), /kept .*job pin .* is not confirmed on GitHub/);
  assert.match(scratchDecision('job2936r1'), /removed .*scratch matches confirmed relay/);
  for (const issue of [2931, 2937, 2938, 2940, 2941, 2942, 2943, 2944, 2945]) {
    assert.match(scratchDecision(`job${issue}r1`), /kept .*PASS scratch has no exact match on a confirmed relay/);
  }
  assert.match(scratchDecision('job2937r1'), /scratch file not proven on the relay: test\.glb/);
  assert.match(scratchDecision('job2944r1'), /scratch file not proven on the relay: bakes\/test_normal\.png/);
  assert.equal(fs.readFileSync(pathFor('job2944r1', 'scratch/bakes/test_normal.png'), 'utf8'), 'only local normal map');
  assert.match(log, /cache could contain tracked files/);
  assert.match(log, /not proven on the export relay: export.log/);
  assert.match(log, /not confirmed on GitHub/);
  assert.match(log, /quarantine is younger than 24 hours/);
  assert.match(log, /cleanup target not met: 400 GB/);
  assert(exists(outside), log);
  const saves = path.join(pc, 'board/saved_slot_leftovers');
  const dirs = fs.readdirSync(saves);
  assert.equal(dirs.length, 1, log);
  const saved = path.join(saves, dirs[0]);
  assert.equal(fs.readFileSync(path.join(saved,'files/unique.txt'), 'utf8'), 'not disposable\n');
  assert(exists(path.join(saved, 'quarantine/released_hold.txt')));
  assert(!exists(path.join(saved, 'files/godot/.godot/imported/ship.ctex')));
  const restored = path.join(fixture, 'quarantine-restore');
  git('clone','-q',source,restored);
  git('-C',restored,'apply','--index',path.join(saved,'index.patch'));
  git('-C',restored,'apply',path.join(saved,'changes.patch'));
  assert.match(git('-C',restored,'show',':tracked.txt'), /staged text/);
  assert.match(fs.readFileSync(path.join(restored,'tracked.txt'), 'utf8'), /working text/);

  const watcherLog = path.join(pc, 'watch-trigger.txt');
  const version = 'dce120812081';
  put(path.join(pc,'janitor.lock'), '0 00000000\n');
  fs.rmSync(path.join(pc,'janitor_backoff.txt'), { force: true });  // The sweep above freed little, so the watcher would rest (issue 4359).
  put(path.join(pc,'tools_live/current.txt'), version);
  put(path.join(pc,'tools_live',version,'pc/janitor.ps1'), '[IO.File]::WriteAllText($env:WATCH_TEST_LOG, ($args -join " "))');
  const watcher = mb => ps(path.join(tools,'runner_common.ps1'), ['watcher-low-space', queue],
    { ...opts, WATCH_TEST_LOG: watcherLog, PC_TEST_SPACE_FREE_MB: String(mb) });
  watcher(250 * 1024);
  assert(!exists(watcherLog), 'watcher does not launch at 250 GiB');
  watcher(249 * 1024);
  const deadline = Date.now() + 15000;
  while (!exists(watcherLog) && Date.now() < deadline) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50);
  assert.equal(fs.readFileSync(watcherLog,'utf8'), '--low-space');
  const watcherBat = fs.readFileSync(path.join(tools,'watcher.bat'),'utf8');
  assert.match(watcherBat, /if not "%JANITOR_MINUTE%"=="%time:~0,5%" call :disk_janitor/);
  assert.match(watcherBat, /:disk_janitor\r?\n[\s\S]+?watcher-low-space/);
  console.log('PASS #3363: four finished-output proofs, protected inputs, patch restoration, reports and 250 GiB watcher trigger');
}
function checkClosedJobs() {
  const pc = path.join(fixture, 'closed/Downloads/voidsworn_test');
  const board = path.join(pc, 'board');
  const saved = path.join(board, 'kept_saves_20261201');
  const api = path.join(fixture, 'closed-api');
  const github = require(path.join(tools, 'janitor_neon_tests.js')).fixtureGitHub(api, put);
  const source = path.join(fixture, 'closed-source');
  const opts = { USERPROFILE: path.join(fixture, 'closed'), PC_TEST_GH: github.exe,
    PC_TEST_SOURCE: source, PC_TEST_MIRROR: path.join(pc, 'repo-mirror.git') };
  git('init', '-q', '-b', 'main', source);
  put(path.join(source, 'note.md'), 'clone evidence');
  git('-C', source, 'add', '.');
  git('-C', source, 'commit', '-qm', 'closed job base');
  const merged = git('-C', source, 'rev-parse', 'HEAD');
  git('-C', source, 'checkout', '-qb', 'unmerged');
  git('-C', source, 'commit', '-q', '--allow-empty', '-m', 'unmerged');
  const unmerged = git('-C', source, 'rev-parse', 'HEAD');
  git('-C', source, 'checkout', '-qb', 'board/pc-out-2964');
  put(path.join(source, 'result/big.blend'), 'rebuildable');
  git('-C', source, 'add', '.');
  git('-C', source, 'commit', '-qm', 'Board relay');
  git('-C', source, 'checkout', '-q', 'main');
  git('clone', '-q', '--mirror', source, opts.PC_TEST_MIRROR);
  const states = {};
  const receipt = (name, commit, bytes = 'rebuildable') => put(path.join(pc, name, 'rebuild_receipt.json'),
    JSON.stringify({ commit, outputs: [{ path: 'big.blend', rebuildable: true,
      sha256: crypto.createHash('sha256').update(bytes).digest('hex') }] }));
  const job = (name, issue, state = 'closed') => {
    states[issue] = state;
    if (issue === 2964) put(path.join(pc, name, 'relay_found.txt'), 'board/pc-out-2964 result\n');
    else if (issue !== 3551) receipt(name, merged);
    return put(path.join(pc, name, 'big.blend'), 'rebuildable');
  };
  const removed = [job('job3551_chorus', 3551), job('board/issue-2964', 2964)];
  const receiptOnly = job('opus2910', 2910);
  const receiptReport = `would remove (receipt only, not proven): ${receiptOnly} (${fs.statSync(receiptOnly).size} bytes, rebuild from ${merged})`;
  const evidence = ['proof.png', 'nested/proof.jpg', 'two/note.txt', 'one/note.txt', 'm.json', 'README.md', 'job.log'];
  for (const file of evidence) put(path.join(pc, 'job3551_chorus', file), file);
  const relay = path.join(fixture, 'closed-relay');
  opts.PC_TEST_RELAY2_SOURCE = relay;
  git('init', '-q', '-b', 'pc-out-3551', relay);
  put(path.join(pc, 'job3551_chorus/relay_receipt.txt'), 'relay2/pc-out-3551 result\n');
  put(path.join(relay, 'result/big.blend'), 'rebuildable');
  for (const suffix of ['.blend.gz', '.GLB', '.exr']) {
    const bytes = Buffer.from([0, 255, 13, 10, suffix.length]);
    removed.push(put(path.join(pc, 'job3551_chorus/sub/model' + suffix), bytes));
    put(path.join(relay, 'result/sub/model' + suffix), bytes);
  }
  put(path.join(relay, 'result/sub/edited.glb'), 'old');
  git('-C', relay, 'add', '.');
  git('-C', relay, 'commit', '-qm', 'published bytes');
  git('-C', relay, 'branch', 'pc-out-stale');
  git('clone', '-q', '--mirror', relay, path.join(pc, 'relay2-mirror.git'));
  git('-C', relay, 'branch', '-d', 'pc-out-stale');
  states[3568] = 'closed';
  put(path.join(pc, 'job3568_stale/relay_receipt.txt'), 'relay2/pc-out-stale result\n');
  const unproved = [
    put(path.join(pc, 'job3568_stale/big.blend'), 'rebuildable'),
    put(path.join(pc, 'job3551_chorus/sub/loose.blend'), 'unique'),
    put(path.join(pc, 'job3551_chorus/sub/edited.glb'), 'new'),
    job('job3566_unmerged', 3566), job('job3567_changed', 3567),
    put(path.join(pc, 'opus2910/other.glb'), 'rebuildable')
  ];
  receipt('job3566_unmerged', unmerged);
  receipt('job3567_changed', merged, 'earlier version');
  const kept = [
    job('job3552_open', 3552, 'open'), job('job3553_unknown', 3553, null), job('job3554_list', 3554),
    job('job3555_wip', 3555), job('job3556_recent', 3556), job('job3557_busy', 3557),
    job('job3558_paid', 3558), job('job3559_mismatch', 3559), job('board_b/issue-3560', 3560),
    job('job3561_count', 3561), job('job3562_work', 3562), job('board/issue-3563', 3563),
    put(path.join(pc, 'job3551_chorus/runs/unproven.glb'), 'private'),
    put(path.join(pc, 'job3551_chorus/own.blend1'), 'private'),
  ];
  put(path.join(pc, 'job3562_work/WIP.txt'), 'still editing');
  put(path.join(board, 'issue-3563/status.json'), JSON.stringify({ status: 'running', finished: false }));
  put(path.join(pc, 'janitor_keep.txt'), path.join(pc, 'job3554_list'));
  put(path.join(pc, 'queue/busy.bat'), 'set "JOB=job3557_busy"');
  for (const file of ['receipts.jsonl', 'manifest.jsonl']) put(path.join(pc, 'job3558_paid', file), '{}');
  put(path.join(pc, 'job3559_mismatch/relay_receipt.txt'), 'relay2/pc-out-3551 result\n');
  put(path.join(pc, 'job3559_mismatch/log.txt'), 'new');
  put(path.join(saved, 'job3559_mismatch/log.txt'), 'old');
  put(path.join(pc, 'job3561_count/relay_receipt.txt'), 'relay2/pc-out-3551 result\n');
  put(path.join(saved, 'job3561_count/extra.txt'), 'old');
  const clean = path.join(pc, 'job3564_clean/src');
  const recentJob = path.join(pc, 'opus3565');
  const recentClone = path.join(recentJob, 'src');
  for (const dir of [clean, recentClone]) git('clone', '-q', '--no-hardlinks', source, dir);
  states[3564] = states[3565] = 'closed';
  put(path.join(api, 'issue-states.json'), JSON.stringify(states));
  dateTree(pc, old);
  fs.utimesSync(kept[4], recent, recent);
  const twelveHours = new Date('2026-12-01T01:00:00Z');
  fs.utimesSync(recentJob, twelveHours, twelveHours);
  const preview = ps(janitor, ['--dry-run'], opts);
  assert.match(preview, /would save 8 evidence files/);
  assert(removed.every(exists) && exists(receiptOnly) && !exists(path.join(saved, 'job3551_chorus')));
  const log = ps(janitor, ['--low-space'], opts);
  assert.match(log, /saved and verified 8 of 8 evidence files/);
  assert(exists(receiptOnly), receiptOnly + '\n' + log);
  assert(preview.includes(receiptReport), preview);
  assert(log.includes(receiptReport), log);
  for (const file of unproved) {
    assert(exists(file), file + '\n' + log);
    assert(log.includes(`kept: no recovery proof ${file} (${fs.statSync(file).size} bytes)`), log);
  }
  assert(!exists(clean) && exists(recentClone), log);
  assert.equal(fs.readFileSync(path.join(saved, 'job3564_clean/src/note.md'), 'utf8'), 'clone evidence');
  for (const file of removed) {
    assert(!exists(file), file + '\n' + log);
    assert(log.includes('removed ' + file + ' (') && log.includes('bytes, closed issue #'));
  }
  for (const file of kept) assert(exists(file), file + '\n' + log);
  for (const file of evidence)
    assert.equal(fs.readFileSync(path.join(saved, 'job3551_chorus', file), 'utf8'), file);
  assert.equal(fs.readFileSync(path.join(saved, 'job3559_mismatch/log.txt'), 'utf8'), 'old');
  assert.match(log, /evidence count mismatch/);
  assert.match(log, /evidence copy mismatch/);
  console.log('PASS #3854: closed jobs, verified evidence, age, WIP, protected paths, queue and failed proofs');
}
function checkBoardRelayClones() {
  const testProfile = path.join(fixture, 'relay-pc');
  const pc = path.join(testProfile, 'Downloads', 'voidsworn_test');
  const board = path.join(pc, 'board');
  const source = path.join(fixture, 'board-origin.git');
  const pcMirror = path.join(pc, 'repo-mirror.git');
  const code = path.join(fixture, 'board-code');
  const checkout = (issue, name) => path.join(board, issue, name);
  function relayClone(issue, name) {
    const dir = checkout(issue, name);
    fs.mkdirSync(path.dirname(dir), { recursive: true });
    git('clone', '-q', '--no-hardlinks', source, dir);
    return dir;
  }
  git('init', '-q', '-b', 'main', code);
  put(path.join(code, 'tracked.txt'), 'original');
  put(path.join(code, '.gitignore'), 'cache/\n.godot/\n');
  git('-C', code, 'add', '.');
  git('-C', code, 'commit', '-qm', 'relay base');
  git('clone', '-q', '--mirror', code, source);
  const mixed = 'issue-3380';
  const closed = 'issue-3381';
  const unknown = 'issue-3382';
  const ancestor = relayClone(mixed, 'neon-r1');
  const pin = git('-C', ancestor, 'rev-parse', 'HEAD');
  git('-C', code, 'commit', '--allow-empty', '-qm', 'advance main');
  git('--git-dir', source, 'fetch', '-q', code, 'main:main');
  assert(!git('ls-remote', '--heads', source).includes(pin), 'the old pin is not advertised');
  git('clone', '-q', '--mirror', source, pcMirror);
  const tip = relayClone(mixed, 'neon-spec');
  // Artoo on PR 3383: an ignored, unrelayed model or bake keeps the clone; only Godot's import cache may go.
  put(path.join(tip, '.godot', 'imported', 'hull.ctex'), 'rebuildable import cache');
  const ignoredArt = relayClone(mixed, 'ignored-ship');
  put(path.join(ignoredArt, 'cache', 'generated.glb'), 'ignored unrelayed ship model');
  // Artoo on PR 3385: an ignored .godot/ folder is checked file by file, so an unknown file inside it keeps the clone.
  const ignoredGodot = relayClone(mixed, 'ignored-godot-keep');
  put(path.join(ignoredGodot, '.godot', 'imported', 'hull.ctex'), 'rebuildable import cache');
  put(path.join(ignoredGodot, '.godot', 'keep', 'one-off.glb'), 'unknown file in the ignored cache folder');
  const tracked = relayClone(mixed, 'tracked-change');
  put(path.join(tracked, 'tracked.txt'), 'edited');
  const untracked = relayClone(mixed, 'untracked-file');
  git('-C', untracked, 'config', 'status.showUntrackedFiles', 'no');
  put(path.join(untracked, 'new.txt'), 'not committed');
  const unpublished = relayClone(mixed, 'private-head');
  git('-C', unpublished, 'commit', '--allow-empty', '-qm', 'unpublished HEAD');
  git('--git-dir', pcMirror, 'fetch', '-q', unpublished, 'HEAD:refs/heads/private-head');
  const localHistory = relayClone(mixed, 'private-history');
  git('-C', localHistory, 'commit', '--allow-empty', '-qm', 'reflog-only work');
  git('-C', localHistory, 'reset', '-q', '--hard', 'origin/main');
  const newest = relayClone('issue-3383', 'codex-r2');
  const processPath = relayClone('issue-3384', 'in-use');
  const kept = relayClone('issue-3385', 'listed');
  put(path.join(pc, 'janitor_keep.txt'), path.join(kept, 'tracked.txt') + '\n');
  const stash = relayClone(mixed, 'stashed');
  put(path.join(stash, 'tracked.txt'), 'stash this');
  git('-C', stash, 'stash', 'push', '-qm', 'unpublished stash');
  const linked = relayClone(mixed, 'has-worktree');
  const worktree = path.join(fixture, 'linked-board-worktree');
  git('-C', linked, 'worktree', 'add', '-q', '--detach', worktree);
  const linkedCheckout = checkout('issue-3386', 'linked-checkout');
  git('-C', linked, 'worktree', 'add', '-q', '--detach', linkedCheckout);
  const closedNewest = relayClone(closed, 'only-clone');
  const unknownNewest = relayClone(unknown, 'unknown-issue');
  const result = put(checkout(mixed, 'shots/proof.png'), 'result outside the clone');
  const notDirect = relayClone(mixed, 'outer/inner-clone');

  // Issue 3403: joined cloud pilot relay clones (pc-in-* on voidsworn-relay-2) whose only untracked files are
  // JOIN*.bat outputs matching a tracked whole-file sha256 list and unchanged tracked split parts count as clean.
  const relay2Origin = path.join(fixture, 'board-relay2-origin.git');
  git('init', '-q', '--bare', relay2Origin);
  const sha256 = buf => crypto.createHash('sha256').update(buf).digest('hex');
  const blendP0 = Buffer.from([0x1f, 0x8b, 0x08, 0x00, ...Buffer.from('blend-gz-part-00-bytes')]);
  const blendP1 = Buffer.from([0x00, 0xff, 0x10, 0x00, ...Buffer.from('blend-gz-part-01-bytes')]);
  const blendWhole = Buffer.concat([blendP0, blendP1]);
  const glbP0 = Buffer.from([0x67, 0x6c, 0x54, 0x46, 0x02, 0x00, 0x00, 0x00, ...Buffer.from('glb-part-00-payload-bytes')]);
  const glbP1 = Buffer.from([0x00, 0x42, 0x49, 0x4e, 0x00, ...Buffer.from('glb-part-01-payload-bytes')]);
  const glbWhole = Buffer.concat([glbP0, glbP1]);
  const binP0 = Buffer.from([0x00, 0x01, 0x02, 0x03, ...Buffer.from('bin-part-00-bytes')]);
  const binP1 = Buffer.from([0x04, 0x05, 0x06, 0x00, ...Buffer.from('bin-part-01-bytes')]);
  const binWhole = Buffer.concat([binP0, binP1]);
  const joinBatText = [
    '@echo off',
    'cd /d "%~dp0"',
    'copy /b "I15_11\\GP1.blend.gz.part*" "I15_11\\GP1.blend.gz" > nul',
    'copy /b "I15_11\\export\\I15_11.glb.part*" "I15_11\\export\\I15_11.glb" > nul',
    'copy /b "I15_11\\export\\_gltf_source\\I15_11.bin.part*" "I15_11\\export\\_gltf_source\\I15_11.bin" > nul',
    'echo Compare the hashes above with blend_gz_whole_sha256.txt and glb_whole_sha256.txt.',
  ].join('\r\n') + '\r\n';
  function seedRelayInputBranch(branchName, { includeShaList = true, omitGlbPart1 = false } = {}) {
    const work = path.join(fixture, `relay2-seed-${branchName}`);
    git('init', '-q', '-b', branchName, work);
    const base = path.join(work, 'pilots-r13');
    put(path.join(base, 'JOIN_BLENDS.bat'), joinBatText);
    put(path.join(base, 'I15_11/GP1.blend.gz.part00'), blendP0);
    put(path.join(base, 'I15_11/GP1.blend.gz.part01'), blendP1);
    put(path.join(base, 'I15_11/export/I15_11.glb.part00'), glbP0);
    if (!omitGlbPart1) put(path.join(base, 'I15_11/export/I15_11.glb.part01'), glbP1);
    put(path.join(base, 'I15_11/export/_gltf_source/I15_11.bin.part00'), binP0);
    put(path.join(base, 'I15_11/export/_gltf_source/I15_11.bin.part01'), binP1);
    put(path.join(base, 'pilots_sha256.txt'), `${sha256(blendP0)}  ./I15_11/GP1.blend.gz.part00\n`);
    if (includeShaList) {
      put(path.join(base, 'blend_gz_whole_sha256.txt'), `${sha256(blendWhole)}  I15_11/GP1.blend.gz\n`);
      put(path.join(base, 'glb_whole_sha256.txt'),
        `${sha256(glbWhole)}  I15_11/export/I15_11.glb\n${sha256(binWhole)}  I15_11/export/_gltf_source/I15_11.bin\n`);
    }
    git('-C', work, 'add', '.');
    git('-C', work, 'commit', '-qm', `seed ${branchName}`);
    git('--git-dir', relay2Origin, 'fetch', '-q', work, `HEAD:refs/heads/${branchName}`);
  }
  seedRelayInputBranch('pc-in-2964r13');
  seedRelayInputBranch('pc-in-2964-nolist', { includeShaList: false });
  seedRelayInputBranch('pc-in-2964-missingpart', { omitGlbPart1: true });
  const joinedIssue = 'issue-2964';
  function relay2Clone(branchName, dirName) {
    const dir = checkout(joinedIssue, dirName);
    fs.mkdirSync(path.dirname(dir), { recursive: true });
    git('clone', '-q', '--no-hardlinks', '--branch', branchName, relay2Origin, dir);
    return dir;
  }
  function writeJoinedOutputs(dir) {
    put(path.join(dir, 'pilots-r13/I15_11/GP1.blend.gz'), blendWhole);
    put(path.join(dir, 'pilots-r13/I15_11/export/I15_11.glb'), glbWhole);
    put(path.join(dir, 'pilots-r13/I15_11/export/_gltf_source/I15_11.bin'), binWhole);
  }
  const joinedClean = relay2Clone('pc-in-2964r13', 'pc-in-2964r13');
  writeJoinedOutputs(joinedClean);
  const joinedBadByte = relay2Clone('pc-in-2964r13', 'pc-in-2964r13-badbyte');
  writeJoinedOutputs(joinedBadByte);
  const flipped = Buffer.from(glbWhole);
  flipped[0] ^= 1;
  put(path.join(joinedBadByte, 'pilots-r13/I15_11/export/I15_11.glb'), flipped);
  const joinedExtra = relay2Clone('pc-in-2964r13', 'pc-in-2964r13-extra');
  writeJoinedOutputs(joinedExtra);
  put(path.join(joinedExtra, 'pilots-r13/I15_11/extra_notes.txt'), 'extra untracked file beside joined outputs\n');
  const joinedNoList = relay2Clone('pc-in-2964-nolist', 'pc-in-2964-nolist');
  writeJoinedOutputs(joinedNoList);
  const joinedDirtyPart = relay2Clone('pc-in-2964r13', 'pc-in-2964r13-dirtypart');
  writeJoinedOutputs(joinedDirtyPart);
  put(path.join(joinedDirtyPart, 'pilots-r13/I15_11/export/I15_11.glb.part00'), 'edited tracked split part\n');
  const joinedMissingPart = relay2Clone('pc-in-2964-missingpart', 'pc-in-2964-missingpart');
  writeJoinedOutputs(joinedMissingPart);
  // Unpublished HEAD + corrupted joined file (same byte length): cheap GitHub check must reject before hashing.
  const joinedUnpubCheap = relay2Clone('pc-in-2964r13', 'pc-in-2964r13-unpub');
  git('-C', joinedUnpubCheap, 'commit', '--allow-empty', '-qm', 'local unpublished relay commit');
  writeJoinedOutputs(joinedUnpubCheap);
  put(path.join(joinedUnpubCheap, 'pilots-r13/I15_11/export/I15_11.glb'), flipped);
  const joinedNewest = relayClone('issue-3383', 'other-open');


  const removed = [ancestor, tip, closedNewest, joinedClean];
  const untouched = [result, notDirect, worktree];
  const holds = [
    [tracked, /uncommitted or untracked files/],
    [ignoredArt, /ignored file is not a known rebuildable cache: cache\//],
    [ignoredGodot, /ignored file is not a known rebuildable cache: \.godot\/keep\/one-off\.glb/],
    [untracked, /uncommitted or untracked files/],
    [unpublished, /HEAD .* not confirmed on GitHub/],
    [localHistory, /local commit .* not confirmed on GitHub/],
    [newest, /open issue #3383/],
    [processPath, /running process names this folder/],
    [kept, /on the Board keep list/],
    [stash, /has a stash/],
    [linked, /has worktree links/],
    [linkedCheckout, /linked worktree or external Git directory/],
    [unknownNewest, /could not confirm the state of issue #3382/],
    [joinedBadByte, /joined file sha256 mismatch: pilots-r13\/I15_11\/export\/I15_11\.glb/],
    [joinedExtra, /uncommitted or untracked files .*extra_notes\.txt is not in a tracked whole-file sha256 list/],
    [joinedNoList, /uncommitted or untracked files .*no tracked whole-file sha256 list/],
    [joinedDirtyPart, /uncommitted or untracked files/],
    [joinedMissingPart, /joined file size differs from tracked split parts: pilots-r13\/I15_11\/export\/I15_11\.glb/],
    [joinedUnpubCheap, /HEAD .* not confirmed on GitHub/],
    [joinedNewest, /open issue #3383/],
  ];
  dateTree(board, old);
  const { fixtureGitHub } = require(path.join(tools, 'janitor_neon_tests.js'));
  const apiDir = path.join(fixture, 'board-api');
  const github = fixtureGitHub(apiDir, put);
  put(path.join(apiDir, 'issue-states.json'), JSON.stringify({
    3380: 'closed', 3381: 'closed', 3383: 'open', 3384: 'closed', 3385: 'closed', 3386: 'closed', 2964: 'closed'
  }));
  const opts = { USERPROFILE: testProfile, PC_TEST_MIRROR: pcMirror, PC_TEST_SOURCE: source, PC_TEST_RELAY_SOURCE: source,
    PC_TEST_RELAY2_SOURCE: relay2Origin, PC_TEST_GH: github.exe, PC_TEST_COMMAND_LINES: 'godot --path "' + processPath + '"' };
  const decision = (log, dir) => log.split(/\r?\n/).find(line => line.includes(dir + ' (')) || '';
  const preview = ps(janitor, ['--dry-run'], opts);
  for (const dir of removed) {
    assert(exists(dir), 'preview must not remove ' + dir);
    assert.match(decision(preview, dir), /^would remove .*relay clone: HEAD .* confirmed on GitHub/, dir + '\n' + preview);
  }
  assert.match(decision(preview, joinedClean), /3 joined outputs match tracked sha256 list/);
  const log = ps(janitor, ['--low-space'], opts);
  for (const dir of removed) {
    assert(!exists(dir), dir + ' should be removed\n' + log);
    assert.match(decision(log, dir), /^removed .*relay clone: HEAD .* confirmed on GitHub/);
  }
  assert.match(decision(log, joinedClean), /3 joined outputs match tracked sha256 list/);
  for (const [dir, why] of holds) {
    assert(exists(dir), dir + ' should be kept\n' + log);
    assert.match(decision(log, dir) || decision(log, path.dirname(dir)), why, log);
  }
  for (const dir of untouched) {
    assert(exists(dir), dir + ' is out of scope');
    assert.equal(decision(log, dir), '');
  }
  assert.equal(fs.readFileSync(path.join(board, 'kept_saves_20261201', closed, 'only-clone', 'tracked.txt'), 'utf8'), 'original');
  assert.match(log, /cleanup freed - finished relay clone -/);
  console.log('PASS #3380: finished Board relay clones (including #3403 joined outputs) removed and reported, with GitHub, Git state, sha256, rerun and process holds');
}
function checkIssue3395() {
  const facts = JSON.parse(fs.readFileSync(path.join(tools, 'facts.json'), 'utf8'));
  assert.equal(facts.disk.floorGb, 30);
  assert.equal(facts.disk.watchCleanGb, 250);
  assert.equal(facts.disk.targetGb, 400);
  assert.equal(facts.gpu.warmSlotGiB, 12);

  // 1. Watcher 250 GB start line, 249 vs 251 GB, 60 min vs 10 min cooldown around the 42 GB gate, and janitor_watch_gb override.
  const watchProfile = path.join(fixture, 'w3395');
  const watchPc = path.join(watchProfile, 'Downloads', 'voidsworn_test');
  const watchQueue = path.join(watchPc, 'queue');
  for (const folder of ['running', 'done', 'failed', 'logs']) fs.mkdirSync(path.join(watchQueue, folder), { recursive: true });
  const watchVer = '339500000001';
  const watchLog = path.join(watchPc, 'watch-3395.txt');
  put(path.join(watchPc, 'tools_live/current.txt'), `${watchVer}\n`);
  put(path.join(watchPc, 'tools_live', watchVer, 'pc/janitor.ps1'),
    '[IO.File]::WriteAllText($env:WATCH3395_LOG, ($args -join " "))');
  const toTicks = iso => (BigInt(Date.parse(iso)) * 10000n + 621355968000000000n).toString();
  const nowIso = '2026-12-08T13:00:00Z';
  const runWatch = (gb, lockIso = null) => {
    if (exists(watchLog)) fs.unlinkSync(watchLog);
    put(path.join(watchPc, 'janitor.lock'), `${lockIso ? toTicks(lockIso) : '0'} 00000000\n`);
    ps(path.join(tools, 'runner_common.ps1'), ['watcher-low-space', watchQueue], {
      USERPROFILE: watchProfile, WATCH3395_LOG: watchLog, PC_TEST_JANITOR_NOW: nowIso,
      PC_TEST_SPACE_FREE_MB: String(gb * 1024),
    });
  };
  const waitWatch = label => {
    const deadline = Date.now() + 15000;
    while (!exists(watchLog) && Date.now() < deadline) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50);
    assert(exists(watchLog), label);
    assert.equal(fs.readFileSync(watchLog, 'utf8'), '--low-space', label);
  };
  runWatch(251);
  assert(!exists(watchLog), '251 GB must not trigger watcher janitor');
  runWatch(250);
  assert(!exists(watchLog), '250 GB must not trigger watcher janitor');
  runWatch(249);
  waitWatch('249 GB must trigger watcher janitor');
  // 20 min ago: suppressed above/at 42 GB (60 min cooldown), allowed below 42 GB (10 min cooldown).
  runWatch(249, '2026-12-08T12:40:00Z');
  assert(!exists(watchLog), '249 GB must obey 60 min cooldown');
  runWatch(42, '2026-12-08T12:40:00Z');
  assert(!exists(watchLog), '42 GB gate must obey 60 min cooldown');
  runWatch(41, '2026-12-08T12:40:00Z');
  waitWatch('41 GB below 42 GB gate must retry after 10 min');
  runWatch(41, '2026-12-08T12:55:00Z');
  assert(!exists(watchLog), '41 GB within 10 min must not relaunch');
  runWatch(249, '2026-12-08T11:59:00Z');
  waitWatch('249 GB past 60 min cooldown must launch');
  // Override via janitor_watch_gb in runner_settings.txt.
  put(path.join(watchPc, 'work217/runner_settings.txt'), 'janitor_watch_gb=100\n');
  runWatch(101);
  assert(!exists(watchLog), '101 GB must not launch when janitor_watch_gb=100');
  runWatch(99);
  waitWatch('99 GB must launch when janitor_watch_gb=100');

  // 2. --nightly and --after-job run Clear-ClosedJobOutputs and Invoke-FinishedOutputCleanup when below target.
  const passProfile = path.join(fixture, 'p3395');
  const passPc = path.join(passProfile, 'Downloads', 'voidsworn_test');
  const passCode = path.join(fixture, 'code3395');
  const passSource = path.join(fixture, 'origin3395.git');
  const passMirror = path.join(passPc, 'repo-mirror.git');
  git('init', '-q', '-b', 'main', passCode);
  const commits = [];
  for (let i = 1; i <= 11; i++) {
    put(path.join(passCode, 'step.txt'), `step ${i}\n`);
    git('-C', passCode, 'add', '.');
    git('-C', passCode, 'commit', '-qm', `step ${i}`);
    commits.push(git('-C', passCode, 'rev-parse', 'HEAD'));
  }
  git('clone', '-q', '--mirror', passCode, passSource);
  fs.mkdirSync(passPc, { recursive: true });
  git('clone', '-q', '--mirror', passSource, passMirror);
  git('-C', passCode, 'switch', '-qc', 'local-only-3395');
  put(path.join(passCode, 'step.txt'), 'unpublished\n');
  git('-C', passCode, 'add', '.');
  git('-C', passCode, 'commit', '-qm', 'unpublished');
  const localOnlyPin = git('-C', passCode, 'rev-parse', 'HEAD');
  git('--git-dir', passMirror, 'fetch', '-q', passCode, 'HEAD:refs/heads/local-only-3395');
  git('-C', passCode, 'switch', '-q', 'main');
  const { fixtureGitHub } = require(path.join(tools, 'janitor_neon_tests.js'));
  const apiDir = path.join(fixture, 'api3395');
  const github = fixtureGitHub(apiDir, put);
  put(path.join(apiDir, 'issue-states.json'), JSON.stringify({ 3396: 'closed', 3055: 'open', 3081: 'open' }));
  const passQueue = path.join(passPc, 'queue');
  for (const folder of ['running', 'done', 'failed', 'logs']) fs.mkdirSync(path.join(passQueue, folder), { recursive: true });
  const seedRelayClone = name => {
    const dir = path.join(passPc, 'board/issue-3396', name);
    fs.mkdirSync(path.dirname(dir), { recursive: true });
    git('clone', '-q', '--no-hardlinks', passSource, dir);
    dateTree(path.dirname(dir), old);
    return dir;
  };
  const seedEndedCache = job => {
    const cache = path.join(passPc, job, 'repo/godot/.godot');
    put(path.join(cache, 'imported/ship.ctex'), job);
    put(path.join(passPc, job, 'done.txt'), 'PASS\n');
    dateTree(path.join(passPc, job), old);
    return cache;
  };
  const nightClone = seedRelayClone('nightly-clone');
  const nightCache = seedEndedCache('opus3395n');
  const passEnv = {
    USERPROFILE: passProfile, PC_TEST_MIRROR: passMirror, PC_TEST_SOURCE: passSource,
    PC_TEST_RELAY_SOURCE: passSource, PC_TEST_RELAY2_SOURCE: passSource, PC_TEST_GH: github.exe,
    PC_TEST_JANITOR_RAM_MIB: '32768', PC_TEST_COMMAND_LINES: 'fixture',
  };
  // At 400 GB target, --nightly skips disk scans and keeps both.
  const nightAtTarget = ps(janitor, ['--nightly'], {
    ...passEnv, PC_TEST_JANITOR_NOW: '2026-12-08T09:30:00Z', PC_TEST_SPACE_FREE_MB: String(400 * 1024),
  });
  assert.match(nightAtTarget, /janitor skipped disk scans: free space already meets target/);
  assert(exists(nightClone) && exists(nightCache), nightAtTarget);
  // Below target (249 GB), --nightly runs both Clear-ClosedJobOutputs and Invoke-FinishedOutputCleanup.
  const nightBelow = ps(janitor, ['--nightly'], {
    ...passEnv, PC_TEST_JANITOR_NOW: '2026-12-09T09:30:00Z', PC_TEST_SPACE_FREE_MB: String(249 * 1024),
  });
  assert(!exists(nightClone), `nightly below target must clear relay clone\n${nightBelow}`);
  assert(!exists(nightCache), `nightly below target must clear finished import cache\n${nightBelow}`);
  // --after-job also runs both Clear-ClosedJobOutputs and Invoke-FinishedOutputCleanup.
  const afterClone = seedRelayClone('after-job-clone');
  const afterCache = seedEndedCache('opus3395a');
  // A second closed-job cleanup in the same folder needs a fresh day of idle time and its own dated save.
  const afterJob = ps(janitor, ['--after-job'], {
    ...passEnv, PC_TEST_JANITOR_NOW: '2026-12-10T14:00:00Z', PC_TEST_SPACE_FREE_MB: String(249 * 1024),
  });
  assert(!exists(afterClone), `after-job must clear relay clone\n${afterJob}`);
  for (const [day, name] of [['20261209', 'nightly-clone'], ['20261210', 'after-job-clone']])
    assert(exists(path.join(passPc, 'board', 'kept_saves_' + day, 'issue-3396', name, 'step.txt')));
  assert(!exists(afterCache), `after-job must clear finished import cache\n${afterJob}`);

  // 3. Clear-ExportFolders: proven build\export-<issue>-<hex> older than 3 h, keeping newest proven per issue and unproven/protected exports.
  const exportNow = '2026-12-10T15:00:00Z';
  const hoursAgo = h => new Date(Date.parse(exportNow) - h * 3600e3);
  const buildDir = path.join(passPc, 'build');
  const mkExport = (name, hours, files = {}) => {
    const dir = path.join(buildDir, name);
    put(path.join(dir, 'Voidsworn.exe'), 'exe');
    put(path.join(dir, 'Voidsworn.pck'), name);
    for (const [f, content] of Object.entries(files)) put(path.join(dir, f), content);
    dateTree(dir, hoursAgo(hours));
    return dir;
  };
  const [pOld, pNew, pQueued, pProc, pKeep, pBusy, pOtherOld, pOtherNew, , pCompleteOld, pFailedNew] = commits;
  const expOldViaJob = mkExport(`export-3055-${pOld.slice(0, 8)}`, 20);
  const jobAttempt = path.join(passPc, 'opus3055exe/out_20261209_090000_1');
  put(path.join(jobAttempt, 'checkouts.txt'), `new ${pOld}\n`);
  put(path.join(jobAttempt, 'exe/g2_export_log.txt'), `OK, not promoted: ${expOldViaJob}\\Voidsworn.exe\n`);
  const expNew = mkExport(`export-3055-${pNew.slice(0, 8)}`, 0.5, { 'export_receipt.txt': `commit ${pNew}\n` });
  const expNoProof = mkExport('export-3055-deadbeef', 20);
  const expLocalOnly = mkExport(`export-3055-${localOnlyPin.slice(0, 8)}`, 20, { 'export_receipt.txt': `commit ${localOnlyPin}\n` });
  const expFailOnly = mkExport('export-3055-baadf00d', 20);
  put(path.join(passPc, 'EXE3055R7B/g2_export_log.txt'), `FAIL: ${expFailOnly} already exists\ncommit baadf00d${'0'.repeat(32)}\n`);
  const expQueued = mkExport(`export-3055-${pQueued.slice(0, 8)}`, 20, { 'export_receipt.txt': `commit ${pQueued}\n` });
  put(path.join(passQueue, 'q_3055_check.bat'), `rem uses ${path.basename(expQueued)}\n`);
  const expProc = mkExport(`export-3055-${pProc.slice(0, 8)}`, 20, { 'export_receipt.txt': `commit ${pProc}\n` });
  const expKeep = mkExport(`export-3055-${pKeep.slice(0, 8)}`, 20, { 'export_receipt.txt': `commit ${pKeep}\n` });
  put(path.join(passPc, 'janitor_keep.txt'), expKeep + '\n');
  const expBusy = mkExport(`export-3055-${pBusy.slice(0, 8)}`, 1, { 'export_receipt.txt': `commit ${pBusy}\n` });
  const expOtherOld = mkExport(`export-3081-${pOtherOld.slice(0, 8)}`, 20, { 'export_receipt.txt': `commit ${pOtherOld}\n` });
  const expOtherNew = mkExport(`export-3081-${pOtherNew.slice(0, 8)}`, 10, { 'export_receipt.txt': `commit ${pOtherNew}\n` });

  // Artoo on PR 3402: an older complete export must never go because a newer pin-only failed folder exists.
  const expCompleteOld = mkExport(`export-3410-${pCompleteOld.slice(0, 8)}`, 20, { 'export_receipt.txt': `commit ${pCompleteOld}\n` });
  const expFailedNew = path.join(buildDir, `export-3410-${pFailedNew.slice(0, 8)}`);
  put(path.join(expFailedNew, 'export_receipt.txt'), `commit ${pFailedNew}\nFAIL: export stopped before Voidsworn.pck\n`);
  dateTree(expFailedNew, hoursAgo(10));

  const exportEnv = {
    ...passEnv, PC_TEST_JANITOR_NOW: exportNow, PC_TEST_SPACE_FREE_MB: String(249 * 1024),
    PC_TEST_COMMAND_LINES: `Voidsworn.exe "${expProc}\\Voidsworn.exe"`,
  };
  // Test exports are report only (issue 3395, Artoo on PR 3402): proven older ones are reported, never deleted.
  const expReported = [expOldViaJob, expOtherOld, expCompleteOld];
  const expKept = [expNew, expNoProof, expLocalOnly, expFailOnly, expQueued, expProc, expKeep, expBusy, expOtherNew, expFailedNew];
  const expDry = ps(janitor, ['--dry-run'], exportEnv);
  for (const dir of [...expReported, ...expKept]) assert(exists(dir), `dry run must keep ${dir}`);
  for (const dir of expReported) assert(expDry.includes(`old export report only: ${dir}`), `dry run must report ${dir}\n${expDry}`);
  assert(!expDry.includes('old export would remove: ' + buildDir), `dry run must not plan a test export delete\n${expDry}`);
  const expLive = ps(janitor, ['--low-space'], exportEnv);
  for (const dir of [...expReported, ...expKept]) assert(exists(dir), `test exports are report only and must stay: ${dir}\n${expLive}`);
  for (const dir of expReported) assert(expLive.includes(`old export report only: ${dir}`), `live run must report ${dir}\n${expLive}`);
  assert(!expLive.includes('old export removed: ' + buildDir), `live run must not delete a test export\n${expLive}`);
  assert(exists(path.join(expCompleteOld, 'Voidsworn.pck')), 'older complete export must keep its pck when a newer pin-only failed folder exists');
  // Artoo on PR 3402 (a1684c80): the report-only pass must not hold export-promote.lock, or a promote in g2_export.bat fails.
  const exportSrc = fs.readFileSync(path.join(__dirname, '..', '..', '..', 'tools', 'pc', 'janitor_export.ps1'), 'utf8');
  const releaseAt = exportSrc.indexOf('if ($lock) { $lock.Dispose(); $lock = $null }');
  assert(releaseAt > 0 && releaseAt < exportSrc.indexOf('if ($testExports.Count) {'), 'promote lock must be released before the test-export report pass');
  assert.match(expLive, new RegExp(`${expNew.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}.*newest proven test export for issue #3055`));
  assert.match(expLive, new RegExp(`${expNoProof.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}.*no receipt or log names a pinned commit`));
  assert.match(expLive, new RegExp(`${expLocalOnly.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}.*not confirmed on GitHub`));
  assert.match(expLive, new RegExp(`${expFailOnly.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}.*no receipt or log names a pinned commit`));
  assert.match(expLive, new RegExp(`${expQueued.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}.*queue bat names this folder`));
  assert.match(expLive, new RegExp(`${expProc.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}.*running process names this folder`));
  assert.match(expLive, new RegExp(`${expKeep.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}.*on the Board keep list`));
  assert.match(expLive, new RegExp(`${expBusy.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}.*written in the last 3 hours`));
  assert.match(expLive, new RegExp(`${expOtherNew.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}.*newest proven test export for issue #3081`));
  console.log('PASS #3395: 250 GB watcher trigger (249 vs 251 GB, 60m/10m cooldown, override), all-pass cleaners on --nightly/--after-job, test exports report only (older complete export kept beside a newer pin-only failed folder)');
}
function checkIssue3431() {
  const testProfile = path.join(fixture, 'p3431');
  const pc = path.join(testProfile, 'Downloads', 'voidsworn_test');
  const code = path.join(fixture, 'code3431');
  const source = path.join(fixture, 'origin3431.git');
  const pcMirror = path.join(pc, 'repo-mirror.git');
  const queue = path.join(pc, 'queue');
  for (const folder of ['running', 'done', 'failed', 'logs']) fs.mkdirSync(path.join(queue, folder), { recursive: true });
  git('init', '-q', '-b', 'main', code);
  put(path.join(code, 'tracked.txt'), 'issue 3431 base\n');
  git('-C', code, 'add', '.');
  git('-C', code, 'commit', '-qm', 'base');
  const pin = git('-C', code, 'rev-parse', 'HEAD');
  git('clone', '-q', '--mirror', code, source);
  git('clone', '-q', '--mirror', source, pcMirror);

  const nowIso = '2026-12-08T16:00:00Z';
  const oldTime = new Date('2026-12-06T09:00:00Z');
  const requeuedTime = new Date('2026-12-08T05:00:00Z');
  const recentFailTime = new Date('2026-12-08T14:00:00Z');
  const runningTime = new Date('2026-12-08T15:05:00Z');
  const pathFor = (...parts) => path.join(pc, ...parts);

  // Running queue bat naming only the job folder opus3065, plus a live waiter naming only opus3065.
  put(pathFor('queue/running', 'q_gpu3065r6_trim_1a135602_1208.bat'),
    '@echo off\r\ncall "%USERPROFILE%\\Downloads\\voidsworn_test\\opus3065\\OPUS3065_TRIM_r6_1a135602.bat"\r\n');
  const jobWaiter = put(pathFor('board', 'wait_opus3065.ps1'), '# wait on opus3065\n');

  // 1. Running attempt (unended): must be kept by the running bat and live process.
  const runAtt = 'out_20261208_150443_30003';
  const runCache = put(pathFor('opus3065', runAtt, 'head/godot/.godot/imported/ship.ctex'), 'running');
  const runScratch = put(pathFor('opus3065', runAtt, 'scratch/test.glb'), 'running scratch');
  put(pathFor('opus3065', runAtt, 'repo_commit.txt'), `${pin}\n`);
  put(pathFor('opus3065', runAtt, 'status.txt'), '[12/08/2026 15:04:43] job start\r\n[12/08/2026 15:05:00] step head import start\r\n');
  dateTree(pathFor('opus3065', runAtt), runningTime);

  // 2. Ended attempt from current tools ("done: requeued on current tools", unlocked .voidsworn-attempt-active):
  // import cache must be removed; unrelayed scratch stays under relay proof.
  const reqAtt = 'out_20261208_045552_15770';
  const reqCache = put(pathFor('opus3065', reqAtt, 'head/godot/.godot/imported/ship.ctex'), 'requeued cache');
  const reqScratch = put(pathFor('opus3065', reqAtt, 'scratch/unique.glb'), 'requeued scratch');
  put(pathFor('opus3065', reqAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3065', reqAtt, 'repo_commit.txt'), `${pin}\n`);
  put(pathFor('opus3065', reqAtt, 'status.txt'),
    '[12/08/2026 04:55:52] job start\r\n[12/08/2026 04:56:00] head import skipped: requeued on current tools\r\ndone: requeued on current tools\r\nall done Tue 12/08/2026  4:56:01.00\r\nslot slot_gpu_1 let go\r\n');
  put(pathFor('opus3065', reqAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3065', reqAtt), requeuedTime);

  // 3. Failed under 24 h (current tools): not kept by the running bat; kept by the 24 h failed-run hold on scratch.
  const failRecentAtt = 'out_20261208_110002_20002';
  const failRecentScratch = put(pathFor('opus3065', failRecentAtt, 'scratch/test.glb'), 'failed under 24h');
  put(pathFor('opus3065', failRecentAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3065', failRecentAtt, 'repo_commit.txt'), `${pin}\n`);
  put(pathFor('opus3065', failRecentAtt, 'status.txt'),
    '[12/08/2026 11:00:02] job start\r\ndone FAILED: render\r\nall done Tue 12/08/2026 11:05:00.00\r\n');
  put(pathFor('opus3065', failRecentAtt, 'done.txt'), 'FAILED: render\r\n');
  dateTree(pathFor('opus3065', failRecentAtt), recentFailTime);

  // 4. Status-only requeued attempt (no done.txt) and old failed (>24 h) scratch: both released and removed.
  const statusOnlyAtt = 'out_20261208_050000_40001';
  const statusOnlyCache = put(pathFor('opus3065', statusOnlyAtt, 'head/godot/.godot/imported/ship.ctex'), 'status-only requeued');
  put(pathFor('opus3065', statusOnlyAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3065', statusOnlyAtt, 'status.txt'),
    '[12/08/2026 05:00:00] job start\r\ndone: requeued on current tools\r\nall done Tue 12/08/2026  5:00:10.00\r\n');
  dateTree(pathFor('opus3065', statusOnlyAtt), requeuedTime);

  const failOldAtt = 'out_20261206_090000_10001';
  const failOldScratch = put(pathFor('opus3065', failOldAtt, 'scratch/test.glb'), 'failed over 24h');
  put(pathFor('opus3065', failOldAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3065', failOldAtt, 'repo_commit.txt'), `${pin}\n`);
  put(pathFor('opus3065', failOldAtt, 'done.txt'), 'FAILED: old render\r\n');
  dateTree(pathFor('opus3065', failOldAtt), oldTime);

  // 5. Mid-step requeue line without terminal done line: still unended, must stay kept by the running bat.
  const midStepAtt = 'out_20261208_050500_40002';
  const midStepCache = put(pathFor('opus3065', midStepAtt, 'head/godot/.godot/imported/ship.ctex'), 'mid-step');
  put(pathFor('opus3065', midStepAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3065', midStepAtt, 'status.txt'),
    '[12/08/2026 05:05:00] job start\r\n[12/08/2026 05:05:10] head import skipped: requeued on current tools\r\n');
  dateTree(pathFor('opus3065', midStepAtt), requeuedTime);

  // 6. Ended attempts explicitly named by a queue bat (leaf name or inner path), live waiter, or running process: all kept.
  const batLeafAtt = 'out_20261208_060000_50001';
  const batLeafCache = put(pathFor('opus3065', batLeafAtt, 'head/godot/.godot/imported/ship.ctex'), 'bat leaf');
  put(pathFor('opus3065', batLeafAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3065', batLeafAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  put(pathFor('queue', 'q_explicit_attempt.bat'), `call timing.bat ${batLeafAtt}\r\n`);
  dateTree(pathFor('opus3065', batLeafAtt), requeuedTime);

  const batInnerAtt = 'out_20261208_061000_50002';
  const batInnerCache = put(pathFor('opus3068', batInnerAtt, 'head/godot/.godot/imported/ship.ctex'), 'bat inner');
  put(pathFor('opus3068', batInnerAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3068', batInnerAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  put(pathFor('queue', 'q_explicit_inner.bat'), `rem check opus3068\\${batInnerAtt}\\out_head\\summary.md\r\n`);
  dateTree(pathFor('opus3068', batInnerAtt), requeuedTime);

  const batInnerSiblingAtt = 'out_20261208_061100_50009';
  const batInnerSiblingCache = put(pathFor('opus3068', batInnerSiblingAtt, 'head/godot/.godot/imported/ship.ctex'), 'bat inner sibling');
  put(pathFor('opus3068', batInnerSiblingAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3068', batInnerSiblingAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3068', batInnerSiblingAtt), requeuedTime);

  const waiterAtt = 'out_20261208_062000_50003';
  const waiterCache = put(pathFor('opus3065', waiterAtt, 'head/godot/.godot/imported/ship.ctex'), 'waiter att');
  put(pathFor('opus3065', waiterAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3065', waiterAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  const attWaiter = put(pathFor('board', 'wait_attempt_50003.ps1'), `# wait on ${waiterAtt}\n`);
  dateTree(pathFor('opus3065', waiterAtt), requeuedTime);

  const procAtt = 'out_20261208_063000_50004';
  const procCache = put(pathFor('opus3065', procAtt, 'head/godot/.godot/imported/ship.ctex'), 'proc att');
  put(pathFor('opus3065', procAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3065', procAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3065', procAtt), requeuedTime);

  const soloProcAtt = 'out_20261208_064000_70001';
  const soloProcCache = put(pathFor('opus3067', soloProcAtt, 'head/godot/.godot/imported/ship.ctex'), 'solo proc att');
  put(pathFor('opus3067', soloProcAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3067', soloProcAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3067', soloProcAtt), requeuedTime);

  // 7. Pending (queued) bat naming only opus3066: keeps its unended attempt, releases its ended requeued attempt.
  put(pathFor('queue', 'q_gpu3066_pending.bat'), 'call opus3066\\OPUS3066_TURNS.bat\r\n');
  const pendingReqAtt = 'out_20261208_040000_60001';
  const pendingReqCache = put(pathFor('opus3066', pendingReqAtt, 'head/godot/.godot/imported/ship.ctex'), 'pending req');
  put(pathFor('opus3066', pendingReqAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3066', pendingReqAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3066', pendingReqAtt), requeuedTime);
  const pendingRunAtt = 'out_20261208_150000_60002';
  const pendingRunCache = put(pathFor('opus3066', pendingRunAtt, 'head/godot/.godot/imported/ship.ctex'), 'pending run');
  put(pathFor('opus3066', pendingRunAtt, 'status.txt'), '[12/08/2026 15:00:00] job start\r\n');
  dateTree(pathFor('opus3066', pendingRunAtt), runningTime);

  // 8. Run 2 + Run 3 (#3431): real held-lease, older-tools fallback, late-sibling donor, and other-held donor cases.
  const heldOldAtt = 'out_20261208_065000_50005';
  const heldOldCache = put(pathFor('opus3065', heldOldAtt, 'head/godot/.godot/imported/ship.ctex'), 'held old attempt');
  put(pathFor('opus3065', heldOldAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3065', heldOldAtt), requeuedTime);

  const donorOldTime = new Date('2026-12-08T07:00:00Z');
  const donorNewTime = new Date('2026-12-08T12:00:00Z');
  const donorOldAtt = 'out_20261208_070000_25001';
  const donorOldCache = put(pathFor('opus3065', donorOldAtt, 'head/godot/.godot/imported/ship.ctex'), 'older finished import');
  put(pathFor('opus3065', donorOldAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3065', donorOldAtt, 'head/godot/.godot/imported/ship.md5'), 'source_md5="00000000000000000000000000000000"\r\n');
  put(pathFor('opus3065', donorOldAtt, 'head/godot/.godot/global_script_class_cache.cfg'), 'list=[]\r\n');
  put(pathFor('opus3065', donorOldAtt, 'status.txt'),
    '[12/08/2026 07:00:00] job start\r\n[12/08/2026 07:10:00] step head import ok\r\ndone: requeued on current tools\r\nall done Tue 12/08/2026  7:20:00.00\r\n');
  put(pathFor('opus3065', donorOldAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3065', donorOldAtt), donorOldTime);

  const donorNewestAtt = 'out_20261208_120000_25002';
  const donorNewestCache = put(pathFor('opus3065', donorNewestAtt, 'head/godot/.godot/imported/ship.ctex'), 'newest finished import');
  put(pathFor('opus3065', donorNewestAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3065', donorNewestAtt, 'head/godot/.godot/imported/ship.md5'), 'source_md5="11111111111111111111111111111111"\r\n');
  put(pathFor('opus3065', donorNewestAtt, 'head/godot/.godot/global_script_class_cache.cfg'), 'list=[]\r\n');
  put(pathFor('opus3065', donorNewestAtt, 'status.txt'),
    '[12/08/2026 12:00:00] job start\r\n[12/08/2026 12:10:00] step head import ok\r\ndone: requeued on current tools\r\nall done Tue 12/08/2026 12:20:00.00\r\n');
  put(pathFor('opus3065', donorNewestAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3065', donorNewestAtt), donorNewTime);

  // Older-tools attempt (NO .voidsworn-attempt-active) under opus3065 (running bat + held job lease): must stay kept and never get a synthetic lease.
  const legacyBatAtt = 'out_20261208_045000_15769';
  const legacyBatCache = put(pathFor('opus3065', legacyBatAtt, 'head/godot/.godot/imported/ship.ctex'), 'legacy bat attempt');
  put(pathFor('opus3065', legacyBatAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3065', legacyBatAtt), requeuedTime);

  // Older-tools attempt (NO .voidsworn-attempt-active) under opus3074 (no bat/process, ONLY a real held job lease):
  // must fall back to the parent job lease, stay kept, and never create a missing attempt lease.
  const legacyHeldJobAtt = 'out_20261208_052000_74001';
  const legacyHeldJobCache = put(pathFor('opus3074', legacyHeldJobAtt, 'head/godot/.godot/imported/ship.ctex'), 'legacy held job lease');
  put(pathFor('opus3074', legacyHeldJobAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3074', legacyHeldJobAtt), requeuedTime);

  // Artoo point 1 (#3431 run 3): sibling starts AFTER the first donor check and AFTER janitor locks lateDonorAtt's own attempt lease.
  // The last donor check must count the janitor's own locked attempt and keep it as donor.
  const lateDonorAtt = 'out_20261208_090000_75001';
  const lateDonorSibAtt = 'out_20261208_155500_75002';
  const lateDonorCache = put(pathFor('opus3075', lateDonorAtt, 'head/godot/.godot/imported/ship.ctex'), 'late sibling donor');
  put(pathFor('opus3075', lateDonorAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3075', lateDonorAtt, 'head/godot/.godot/imported/ship.md5'), 'source_md5="33333333333333333333333333333333"\r\n');
  put(pathFor('opus3075', lateDonorAtt, 'head/godot/.godot/global_script_class_cache.cfg'), 'list=[]\r\n');
  put(pathFor('opus3075', lateDonorAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3075', lateDonorAtt), donorOldTime);

  // Artoo point 1 inverse (#3431 run 3): a newer candidate whose attempt lease is held by ANOTHER process must still be excluded
  // from donor selection, so the unlocked older candidate stays kept as the resume donor.
  const otherHeldOlderAtt = 'out_20261208_070000_76001';
  const otherHeldOlderCache = put(pathFor('opus3076', otherHeldOlderAtt, 'head/godot/.godot/imported/ship.ctex'), 'older unlocked donor');
  put(pathFor('opus3076', otherHeldOlderAtt, '.voidsworn-attempt-active'), '');
  put(pathFor('opus3076', otherHeldOlderAtt, 'head/godot/.godot/imported/ship.md5'), 'source_md5="44444444444444444444444444444444"\r\n');
  put(pathFor('opus3076', otherHeldOlderAtt, 'head/godot/.godot/global_script_class_cache.cfg'), 'list=[]\r\n');
  put(pathFor('opus3076', otherHeldOlderAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3076', otherHeldOlderAtt), donorOldTime);
  const otherHeldNewerAtt = 'out_20261208_120000_76002';
  const otherHeldNewerCache = put(pathFor('opus3076', otherHeldNewerAtt, 'head/godot/.godot/imported/ship.ctex'), 'newer other-held attempt');
  put(pathFor('opus3076', otherHeldNewerAtt, 'head/godot/.godot/imported/ship.md5'), 'source_md5="55555555555555555555555555555555"\r\n');
  put(pathFor('opus3076', otherHeldNewerAtt, 'head/godot/.godot/global_script_class_cache.cfg'), 'list=[]\r\n');
  put(pathFor('opus3076', otherHeldNewerAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3076', otherHeldNewerAtt), donorNewTime);
  const otherHeldRunAtt = 'out_20261208_153000_76003';
  put(pathFor('opus3076', otherHeldRunAtt, 'status.txt'), '[12/08/2026 15:30:00] job start\r\n');
  dateTree(pathFor('opus3076', otherHeldRunAtt), runningTime);

  // Non-attempt target under opus3069: must still obey the job-level lease (opus3069\.voidsworn-run-active).
  const topLevelCache = put(pathFor('opus3069', 'repo/godot/.godot/imported/ship.ctex'), 'non-attempt job cache');
  put(pathFor('opus3069', 'done.txt'), 'PASS\r\n');
  dateTree(pathFor('opus3069'), requeuedTime);

  // Idle older-tools job opus3070 (no .voidsworn-attempt-active, no live sibling, no held job lease): falls back to job lease and is released.
  const idleDonorAtt = 'out_20261208_080000_80001';
  const idleDonorCache = put(pathFor('opus3070', idleDonorAtt, 'head/godot/.godot/imported/ship.ctex'), 'idle finished import');
  put(pathFor('opus3070', idleDonorAtt, 'head/godot/.godot/imported/ship.md5'), 'source_md5="22222222222222222222222222222222"\r\n');
  put(pathFor('opus3070', idleDonorAtt, 'head/godot/.godot/global_script_class_cache.cfg'), 'list=[]\r\n');
  put(pathFor('opus3070', idleDonorAtt, 'done.txt'), 'REQUEUED: requeued on current tools\r\n');
  dateTree(pathFor('opus3070', idleDonorAtt), donorOldTime);

  const opts = {
    USERPROFILE: testProfile, PC_TEST_MIRROR: pcMirror, PC_TEST_SOURCE: source,
    PC_TEST_RELAY_SOURCE: source, PC_TEST_RELAY2_SOURCE: source,
    PC_TEST_JANITOR_NOW: nowIso, PC_TEST_SPACE_FREE_MB: String(33 * 1024),
    PC_TEST_AFTER_ATTEMPT_LEASE_TARGET: pathFor('opus3075', lateDonorAtt),
    PC_TEST_AFTER_ATTEMPT_LEASE_SIBLING: pathFor('opus3075', lateDonorSibAtt),
    PC_TEST_COMMAND_LINES: [
      `3430 cmd.exe /c "${pathFor('opus3065', 'OPUS3065_TRIM_r6_1a135602.bat')}"`,
      `3431 godot.exe --headless --path "${pathFor('opus3065', runAtt, 'head/godot')}" --import`,
      `3432 powershell.exe -File "${jobWaiter}"`,
      `3433 powershell.exe -File "${attWaiter}"`,
      `3434 cmd.exe /c timing_check.bat ${procAtt}`,
      `3435 cmd.exe /c timing_check.bat ${soloProcAtt}`,
    ].join('\n'),
  };
  const decision = (report, dest) => report.split(/\r?\n/).find(line => line.includes(`${dest} (`)) || '';
  const dirOf = file => path.dirname(path.dirname(file));
  const reqCacheDir = dirOf(reqCache);
  const statusOnlyCacheDir = dirOf(statusOnlyCache);
  const pendingReqCacheDir = dirOf(pendingReqCache);
  const runCacheDir = dirOf(runCache);
  const midStepCacheDir = dirOf(midStepCache);
  const batLeafCacheDir = dirOf(batLeafCache);
  const batInnerCacheDir = dirOf(batInnerCache);
  const batInnerSiblingCacheDir = dirOf(batInnerSiblingCache);
  const waiterCacheDir = dirOf(waiterCache);
  const procCacheDir = dirOf(procCache);
  const soloProcCacheDir = dirOf(soloProcCache);
  const pendingRunCacheDir = dirOf(pendingRunCache);
  const heldOldCacheDir = dirOf(heldOldCache);
  const donorOldCacheDir = dirOf(donorOldCache);
  const donorNewestCacheDir = dirOf(donorNewestCache);
  const legacyBatCacheDir = dirOf(legacyBatCache);
  const legacyHeldJobCacheDir = dirOf(legacyHeldJobCache);
  const lateDonorCacheDir = dirOf(lateDonorCache);
  const otherHeldOlderCacheDir = dirOf(otherHeldOlderCache);
  const otherHeldNewerCacheDir = dirOf(otherHeldNewerCache);
  const topLevelCacheDir = dirOf(topLevelCache);
  const idleDonorCacheDir = dirOf(idleDonorCache);
  const failRecentScratchDir = path.dirname(failRecentScratch);
  const failOldScratchDir = path.dirname(failOldScratch);
  const reqScratchDir = path.dirname(reqScratch);
  const runScratchDir = path.dirname(runScratch);

  // Start a real child process holding the parent job leases (opus3065, opus3069, opus3074), the live sibling attempt
  // lease (runAtt), the held old attempt lease (heldOldAtt), and the newer other-held donor lease (otherHeldNewerAtt).
  const holderScript = put(path.join(fixture, 'hold3431.ps1'), [
    '$ErrorActionPreference = "Stop"',
    '$handles = [Collections.Generic.List[System.IDisposable]]::new()',
    'try {',
    '  foreach ($p in ($env:HOLD3431_PATHS -split "\\|")) {',
    '    if ($p) { $handles.Add([IO.File]::Open($p, "OpenOrCreate", "ReadWrite", "None")) }',
    '  }',
    '  [IO.File]::WriteAllText($env:HOLD3431_READY, "held")',
    '  $until = [DateTime]::UtcNow.AddSeconds(120)',
    '  while (-not (Test-Path -LiteralPath $env:HOLD3431_RELEASE) -and [DateTime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 50 }',
    '} finally {',
    '  foreach ($h in $handles) { $h.Dispose() }',
    '}',
  ].join('\r\n'));
  const holderReady = path.join(fixture, 'hold3431.ready');
  const holderRelease = path.join(fixture, 'hold3431.release');
  const heldPaths = [
    pathFor('opus3065', '.voidsworn-run-active'),
    pathFor('opus3065', runAtt, '.voidsworn-attempt-active'),
    pathFor('opus3065', heldOldAtt, '.voidsworn-attempt-active'),
    pathFor('opus3069', '.voidsworn-run-active'),
    pathFor('opus3074', '.voidsworn-run-active'),
    pathFor('opus3076', otherHeldNewerAtt, '.voidsworn-attempt-active'),
  ];
  const holder = spawn(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', holderScript], {
    env: { ...process.env, HOLD3431_PATHS: heldPaths.join('|'), HOLD3431_READY: holderReady, HOLD3431_RELEASE: holderRelease },
    stdio: 'ignore', windowsHide: true,
  });
  let elapsedMs = 0;
  try {
    const readyBy = Date.now() + 30000;
    while (!exists(holderReady)) {
      if (holder.exitCode !== null) throw new Error(`lease holder exited early (${holder.exitCode})`);
      if (Date.now() > readyBy) throw new Error('lease holder did not become ready');
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50);
    }

    // Fail closed when the process list cannot be read.
    const unreadable = ps(janitor, ['--low-space'], {
      ...opts, PC_TEST_PROCESS_LIST_UNREADABLE: '1', PC_TEST_JANITOR_NOW: '2026-12-08T15:40:00Z',
    });
    assert(exists(reqCacheDir), `requeued cache must be kept when process list is unreadable\n${unreadable}`);
    assert.match(decision(unreadable, reqCacheDir), /^kept .*queue bat names this folder .*q_gpu3065r6_trim_1a135602_1208\.bat/);

    // Real --low-space pass with held parent and attempt leases.
    const t0 = Date.now();
    const log = ps(janitor, ['--low-space'], opts);
    elapsedMs = Date.now() - t0;

    // Released and removed even while parent opus3065\.voidsworn-run-active is genuinely locked:
    for (const dest of [reqCacheDir, statusOnlyCacheDir, failOldScratchDir, pendingReqCacheDir,
        batInnerSiblingCacheDir, donorOldCacheDir, idleDonorCacheDir]) {
      assert(!exists(dest), `${dest} should be removed\n${log}`);
      assert.match(decision(log, dest), /^removed /, log);
    }
    assert.match(decision(log, failOldScratchDir), /FAILED more than 24 hours ago/);
    // Older attempts with no attempt lease file must NEVER get a synthetic .voidsworn-attempt-active created by cleanup.
    assert(!exists(pathFor('opus3065', legacyBatAtt, '.voidsworn-attempt-active')), 'janitor must not create a missing attempt lease on an older attempt');
    assert(!exists(pathFor('opus3074', legacyHeldJobAtt, '.voidsworn-attempt-active')), 'janitor must not create a missing attempt lease under a held job lease');
    assert(!exists(pathFor('opus3070', idleDonorAtt, '.voidsworn-attempt-active')), 'idle older attempt cleanup uses the parent job lease, not a synthetic attempt lease');

    // Kept for the right reasons:
    for (const dest of [runCacheDir, runScratchDir, midStepCacheDir, failRecentScratchDir, reqScratchDir,
        batLeafCacheDir, batInnerCacheDir, waiterCacheDir, procCacheDir, soloProcCacheDir, pendingRunCacheDir,
        heldOldCacheDir, donorNewestCacheDir, legacyBatCacheDir, legacyHeldJobCacheDir, lateDonorCacheDir,
        otherHeldOlderCacheDir, otherHeldNewerCacheDir, topLevelCacheDir]) {
      assert(exists(dest), `${dest} should be kept\n${log}`);
    }
    assert.match(decision(log, runCacheDir), /^kept .*queue bat names this folder .*q_gpu3065r6_trim_1a135602_1208\.bat/);
    assert.match(decision(log, runScratchDir), /^kept .*queue bat names this folder .*q_gpu3065r6_trim_1a135602_1208\.bat/);
    assert.match(decision(log, midStepCacheDir), /^kept .*queue bat names this folder .*q_gpu3065r6_trim_1a135602_1208\.bat/);
    assert.match(decision(log, failRecentScratchDir), /^kept .*FAILED scratch has no exact match on a confirmed relay/);
    assert.doesNotMatch(decision(log, failRecentScratchDir), /queue bat names this folder/);
    assert.match(decision(log, reqScratchDir), /^kept .*REQUEUED scratch has no exact match on a confirmed relay/);
    assert.doesNotMatch(decision(log, reqScratchDir), /queue bat names this folder/);
    assert.match(decision(log, batLeafCacheDir), /^kept .*queue bat names this folder .*q_explicit_attempt\.bat/);
    assert.match(decision(log, batInnerCacheDir), /^kept .*queue bat names this folder .*q_explicit_inner\.bat/);
    assert.match(decision(log, waiterCacheDir), /^kept .*live waiter names this folder .*wait_attempt_50003\.ps1, PID 3433/);
    assert.match(decision(log, procCacheDir), /^kept .*(?:queue bat names this folder|running process names this)/);
    assert.match(decision(log, soloProcCacheDir), new RegExp(`^kept .*running process names this attempt \\(${soloProcAtt}\\)`));
    assert.match(decision(log, pendingRunCacheDir), /^kept .*queue bat names this folder .*q_gpu3066_pending\.bat/);
    assert.match(decision(log, heldOldCacheDir), /^kept .*attempt lease is held or could not be opened/);
    assert.match(decision(log, donorNewestCacheDir), /^kept .*newest ended attempt with finished \.godot import kept as resume donor while sibling runs \(issue 3394\)/);
    assert.match(decision(log, legacyBatCacheDir), /^kept .*queue bat names this folder .*q_gpu3065r6_trim_1a135602_1208\.bat/);
    assert.match(decision(log, legacyHeldJobCacheDir), /^kept .*\.voidsworn-run-active/);
    assert(exists(pathFor('opus3075', lateDonorSibAtt, 'status.txt')), 'late sibling started after first donor check and attempt lease acquisition');
    assert.match(decision(log, lateDonorCacheDir), /^kept .*newest ended attempt with finished \.godot import kept as resume donor while sibling runs \(issue 3394\)/);
    assert.match(decision(log, otherHeldOlderCacheDir), /^kept .*newest ended attempt with finished \.godot import kept as resume donor while sibling runs \(issue 3394\)/);
    assert.match(decision(log, otherHeldNewerCacheDir), /^kept .*attempt lease is held or could not be opened/);
    assert.match(decision(log, topLevelCacheDir), /^kept .*\.voidsworn-run-active/);
  } finally {
    try { fs.writeFileSync(holderRelease, 'done'); } catch {}
    const stopBy = Date.now() + 10000;
    while (holder.exitCode === null && Date.now() < stopBy) {
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50);
    }
    if (holder.exitCode === null) { try { holder.kill(); } catch {} }
  }

  // Real runner attempt-lease start/release proof (runner_common.ps1).
  const runnerCommon = path.join(tools, 'runner_common.ps1');
  const leaseAtt = pathFor('opus3071', 'out_20261208_151000_90001');
  fs.mkdirSync(leaseAtt, { recursive: true });
  const leaseFile = path.join(leaseAtt, '.voidsworn-attempt-active');
  const probeLock = target => spawnSync(shell, ['-NoProfile', '-Command',
    'try { [IO.File]::Open($env:PROBE_LOCK, "Open", "Read", "None").Dispose(); exit 0 } catch [IO.IOException] { exit 7 }'],
    { env: { ...process.env, PROBE_LOCK: target }, encoding: 'utf8', windowsHide: true, timeout: 15000 }).status;
  const startOut = ps(runnerCommon, ['attempt-lease-start', leaseAtt], { PC_TEST_ATTEMPT_OWNER_PID: String(process.pid) });
  try {
    assert.match(startOut, /attempt lease held for /, startOut);
    assert(exists(leaseFile), 'attempt-lease-start created .voidsworn-attempt-active');
    assert.equal(probeLock(leaseFile), 7, 'attempt lease must be locked exclusively while held');
  } finally {
    ps(runnerCommon, ['attempt-lease-release', leaseAtt], { PC_TEST_ATTEMPT_OWNER_PID: String(process.pid) });
  }
  assert.equal(probeLock(leaseFile), 0, 'attempt lease must be unlocked after attempt-lease-release');

  // Real helper_clone.ps1 dual-lease proof inside <job>\out_<stamp>\.
  const helperScript = path.join(tools, 'helper_clone.ps1');
  const helperAtt = pathFor('opus3072', 'out_20261208_152000_90002');
  const helperProbeLog = path.join(fixture, 'helper3431_probe.txt');
  const helperSteps = process.platform === 'win32'
    ? put(path.join(fixture, 'helper3431_steps.bat'),
      '@echo off\r\n' +
      'powershell -NoProfile -Command "$ErrorActionPreference=\'Stop\'; ' +
      'foreach ($n in \'.voidsworn-run-active\',\'.voidsworn-attempt-active\') { ' +
      '$p = Join-Path $env:HELPER3431_ATT $n; ' +
      'try { [IO.File]::Open($p,\'Open\',\'Read\',\'None\').Dispose(); exit 9 } catch [IO.IOException] { Add-Content -LiteralPath $env:HELPER3431_LOG -Value ($n + \' locked\') } }"\r\n' +
      'exit /b %ERRORLEVEL%\r\n')
    : put(path.join(fixture, 'helper3431_steps.sh'),
      'pwsh -NoProfile -Command "\\$ErrorActionPreference=\'Stop\'; ' +
      'foreach (\\$n in \'.voidsworn-run-active\',\'.voidsworn-attempt-active\') { ' +
      '\\$p = Join-Path \\$env:HELPER3431_ATT \\$n; ' +
      'try { [IO.File]::Open(\\$p,\'Open\',\'Read\',\'None\').Dispose(); exit 9 } catch [IO.IOException] { Add-Content -LiteralPath \\$env:HELPER3431_LOG -Value (\\$n + \' locked\') } }"\n');
  ps(helperScript, ['-JobDir', helperAtt, '-Branch', 'main', '-Steps', helperSteps], {
    PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: pc, PC_TEST_SOURCE: source,
    HELPER3431_ATT: helperAtt, HELPER3431_LOG: helperProbeLog,
  });
  const helperProbeText = fs.readFileSync(helperProbeLog, 'utf8');
  assert.match(helperProbeText, /\.voidsworn-run-active locked/, helperProbeText);
  assert.match(helperProbeText, /\.voidsworn-attempt-active locked/, helperProbeText);
  assert.equal(probeLock(path.join(helperAtt, '.voidsworn-run-active')), 0, 'helper_clone released job lease');
  assert.equal(probeLock(path.join(helperAtt, '.voidsworn-attempt-active')), 0, 'helper_clone released attempt lease');

  // Real Windows job_wrap.bat attempt-lease proof: holds .voidsworn-attempt-active across steps and releases on end.
  if (process.platform === 'win32') {
    const jwTools = path.join(fixture, 'jw3431_tools');
    put(path.join(jwTools, 'tmo.bat'), '@echo off\r\ncall %2 %3 %4 %5 %6\r\nexit /b %ERRORLEVEL%\r\n');
    put(path.join(jwTools, 'run_timeout.ps1'), 'exit 0\r\n');
    for (const f of ['runner_common.ps1', 'gpu_slots.js', 'facts.json', 'job_wrap.bat']) {
      fs.copyFileSync(path.join(tools, f), path.join(jwTools, f));
    }
    const jwAtt = pathFor('opus3073', 'out_20261208_153000_90003');
    const jwProbeLog = path.join(fixture, 'jw3431_probe.txt');
    const jwBat = put(path.join(fixture, 'jw3431_job.bat'), [
      '@echo off',
      'setlocal',
      `set "JW=${path.join(jwTools, 'job_wrap.bat')}"`,
      `call "%JW%" init "${jwAtt}" "3431" ""`,
      'if errorlevel 1 exit /b %ERRORLEVEL%',
      'powershell -NoProfile -Command "$ErrorActionPreference=\'Stop\'; $p = Join-Path $env:JW3431_ATT \'.voidsworn-attempt-active\'; try { [IO.File]::Open($p,\'Open\',\'Read\',\'None\').Dispose(); exit 9 } catch [IO.IOException] { Set-Content -LiteralPath $env:JW3431_LOG -Value \'attempt lease locked\' }"',
      'if errorlevel 1 (call "%JW%" fail "attempt lease not held" & call "%JW%" end & exit /b 1)',
      'call "%JW%" end',
      'exit /b %ERRORLEVEL%',
    ].join('\r\n'));
    const jwRes = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', jwBat], {
      env: { ...env, USERPROFILE: testProfile, JW_TOOLS: jwTools, JW_HASHES: '', JW_NO_REFRESH: '1', JW_NO_JANITOR: '1',
        PC_GPU_ISSUE: '', JW3431_ATT: jwAtt, JW3431_LOG: jwProbeLog },
      encoding: 'utf8', windowsHide: true, timeout: 60000,
    });
    assert.equal(jwRes.status, 0, `job_wrap attempt lease test failed:\n${jwRes.stdout}\n${jwRes.stderr}`);
    assert.match(fs.readFileSync(jwProbeLog, 'utf8'), /attempt lease locked/);
    assert.equal(probeLock(path.join(jwAtt, '.voidsworn-attempt-active')), 0, 'job_wrap end released attempt lease');

    // Artoo point 2 (#3431 run 3): JW_KEEP_ATTEMPT_LEASE=1 keeps the attempt lease locked past job_wrap end (for
    // opus_job_head.bat's post-end cache save, slot release, relay and checkout trim) until release-lease runs.
    const jwTailAtt = pathFor('opus3073', 'out_20261208_153500_90004');
    const jwTailLog = path.join(fixture, 'jw3431_tail_probe.txt');
    const jwTailBat = put(path.join(fixture, 'jw3431_tail.bat'), [
      '@echo off',
      'setlocal',
      `set "JW=${path.join(jwTools, 'job_wrap.bat')}"`,
      `call "%JW%" init "${jwTailAtt}" "3431" ""`,
      'if errorlevel 1 exit /b %ERRORLEVEL%',
      'set "JW_KEEP_ATTEMPT_LEASE=1"',
      'call "%JW%" end',
      'set "RC=%ERRORLEVEL%"',
      'powershell -NoProfile -Command "$ErrorActionPreference=\'Stop\'; $p = Join-Path $env:JW3431_TAIL_ATT \'.voidsworn-attempt-active\'; try { [IO.File]::Open($p,\'Open\',\'Read\',\'None\').Dispose(); exit 9 } catch [IO.IOException] { Set-Content -LiteralPath $env:JW3431_TAIL_LOG -Value \'attempt lease still locked after end\' }"',
      'if errorlevel 1 (call "%JW%" release-lease & exit /b 1)',
      'call "%JW%" release-lease',
      'exit /b %RC%',
    ].join('\r\n'));
    const jwTailRes = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', jwTailBat], {
      env: { ...env, USERPROFILE: testProfile, JW_TOOLS: jwTools, JW_HASHES: '', JW_NO_REFRESH: '1', JW_NO_JANITOR: '1',
        PC_GPU_ISSUE: '', JW3431_TAIL_ATT: jwTailAtt, JW3431_TAIL_LOG: jwTailLog },
      encoding: 'utf8', windowsHide: true, timeout: 60000,
    });
    assert.equal(jwTailRes.status, 0, `job_wrap tail lease test failed:\n${jwTailRes.stdout}\n${jwTailRes.stderr}`);
    assert.match(fs.readFileSync(jwTailLog, 'utf8'), /attempt lease still locked after end/);
    assert(exists(path.join(jwTailAtt, 'done.txt')), 'done.txt was written before tail release');
    assert.equal(probeLock(path.join(jwTailAtt, '.voidsworn-attempt-active')), 0, 'release-lease unlocked attempt lease after tail');
  }

  console.log(`PASS #3431: live job bat and held parent lease release ended current-tools attempts via attempt lease, keep held/live/failed-under-24h/donor/late-donor/other-held-donor/legacy-fallback/non-attempt cases, and writers hold .voidsworn-attempt-active through tail (low-space fixture pass ${elapsedMs} ms)`);
}
function checkIssue4359() {
  // An hourly sweep that finds nothing rests for six hours, unless the disk is low, lost over 20 GB, or a deeper scan is due.
  const rest = path.join(fixture, 'sweep-rest');
  fs.mkdirSync(rest);
  const rules = put(path.join(fixture, 'sweep-rest.ps1'), String.raw`
param($Janitor, $Dir)
$ErrorActionPreference = 'Stop'
# The real functions, read out of janitor.ps1 and runner_common.ps1, so this table cannot drift from what the janitor runs.
$source = @{}
foreach ($name in 'Assert-PlainDirectory', 'Test-PlainResumeFile', 'Get-JanitorBackoff') { $source[$name] = Join-Path (Split-Path -Parent $Janitor) 'runner_common.ps1' }
foreach ($name in 'Assert-PlainDirectory', 'Test-PlainResumeFile', 'Write-JanitorResume', 'Get-JanitorBackoff', 'Set-JanitorBackoff') {
  $ast = [Management.Automation.Language.Parser]::ParseFile($(if ($source[$name]) { $source[$name] } else { $Janitor }), [ref]$null, [ref]$null)
  $found = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true))
  if ($found.Count -ne 1) { throw "expected one $name" }
  . ([scriptblock]::Create($found[0].Extent.Text))
}
function Log($text) { $script:logged = $text }
$t0 = [DateTime]::Parse('2026-12-23T08:00:00Z').ToUniversalTime()
$low = 100GB
function Test-Rest($label, $kind, $hours, $freeGb, [bool]$deep, [bool]$expected, $text = $null) {
  $file = Join-Path $Dir 'record.txt'
  if ($null -eq $text) { $text = "$($t0.Ticks) 5242880 $(300GB) $kind" }
  [IO.File]::WriteAllText($file, $text)
  $why = Get-JanitorBackoff $file $t0.AddHours($hours) ([long]($freeGb * 1GB)) $deep $low
  if ([bool]$why -ne $expected) { throw "$label : expected rest=$expected, got '$why'" }
}
Test-Rest 'one hour later' 'light' 1 300 $false $true
Test-Rest 'just under six hours' 'light' 5.99 300 $false $true
Test-Rest 'six hours later' 'light' 6 300 $false $false
Test-Rest 'more free space than before' 'light' 2 350 $false $true
Test-Rest 'lost exactly 20 GB' 'light' 2 280 $false $true
Test-Rest 'lost over 20 GB' 'light' 2 279.9 $false $false
Test-Rest 'under the low floor' 'light' 2 99.9 $false $false ("$($t0.Ticks) 0 $(105GB) light")
Test-Rest 'a deep scan after a light sweep' 'light' 2 300 $true $false
Test-Rest 'a deep scan after a deep sweep' 'deep' 2 300 $true $true
Test-Rest 'a light sweep after a deep one' 'deep' 2 300 $false $true
Test-Rest 'a clock that went back' 'light' -1 300 $false $false
foreach ($bad in '', 'nonsense', "$($t0.Ticks) 0 light", "$($t0.Ticks) -5 1 light", "$($t0.Ticks) 0 $(300GB) other", "$('9' * 40) 0 1 light") {
  Test-Rest "unreadable record '$bad'" 'light' 1 300 $false $false $bad
}
$file = Join-Path $Dir 'written.txt'
if (Get-JanitorBackoff $file $t0 300GB $false $low) { throw 'no record must not rest' }
Set-JanitorBackoff $file $t0 (100MB - 1) 300GB $false
if ([IO.File]::ReadAllText($file).Trim() -cne "$($t0.Ticks) $(100MB - 1) $(300GB) light") { throw "bad record: $([IO.File]::ReadAllText($file))" }
if (-not (Get-JanitorBackoff $file $t0.AddHours(1) 300GB $false $low)) { throw 'its own record must rest' }
Set-JanitorBackoff $file $t0 100MB 300GB $true
if ([IO.File]::Exists($file)) { throw 'a sweep that freed 100 MB must clear the rest' }
# A record another program holds: never opened on a low disk, and only a warning otherwise.
[IO.File]::WriteAllText($file, "$($t0.Ticks) 0 $(300GB) deep")
$held = [IO.File]::Open($file, 'Open', 'ReadWrite', 'None')
try {
  $script:logged = ''
  if (Get-JanitorBackoff $file $t0.AddHours(1) 25GB $true $low) { throw 'a low disk must not rest' }
  if ($script:logged) { throw "a low disk must not even open the record: $($script:logged)" }
  if (Get-JanitorBackoff $file $t0.AddHours(1) 300GB $true $low) { throw 'a held record must not rest' }
  if ($script:logged -notlike "sweep rest ignored: $file could not be read (*") { throw "no warning for a held record: $($script:logged)" }
} finally { $held.Dispose() }
if (-not (Get-JanitorBackoff $file $t0.AddHours(1) 300GB $true $low)) { throw 'the same record rests once it can be read' }
$folder = Join-Path $Dir 'folder.txt'
$null = [IO.Directory]::CreateDirectory($folder)
Set-JanitorBackoff $folder $t0 0 300GB $false
if ($script:logged -notlike 'sweep rest not recorded*' -or (Get-JanitorBackoff $folder $t0 300GB $false $low)) { throw 'a folder in its place is left alone and never rests' }
# The record's name on a file that is also something else: the record is replaced and that file is not written to.
$outside = Join-Path $Dir 'outside.txt'
[IO.File]::WriteAllText($outside, 'notes')
$linked = Join-Path $Dir 'linked.txt'
foreach ($name in $linked, "$linked.new") { $null = New-Item -ItemType HardLink -Path $name -Target $outside }
Set-JanitorBackoff $linked $t0 0 300GB $true
if ([IO.File]::ReadAllText($outside) -cne 'notes') { throw "the linked file was overwritten: $([IO.File]::ReadAllText($outside))" }
if ([IO.File]::ReadAllText($linked).Trim() -cne "$($t0.Ticks) 0 $(300GB) deep" -or [IO.File]::Exists("$linked.new")) { throw 'the record must be written in full, with nothing left beside it' }
# A folder that is a link: nothing is recorded behind it, and the janitor logs why.
$real = Join-Path $Dir 'real'; $alias = Join-Path $Dir 'alias'
$null = [IO.Directory]::CreateDirectory($real)
$null = New-Item -ItemType $(if ([IO.Path]::DirectorySeparatorChar -eq '\') { 'Junction' } else { 'SymbolicLink' }) -Path $alias -Target $real
$why = ''
try { Set-JanitorBackoff (Join-Path $alias 'record.txt') $t0 0 300GB $false } catch { $why = $_.Exception.Message }
if ($why -notlike 'directory is missing or linked: *' -or [IO.Directory]::GetFiles($real).Count) { throw "a linked folder must be refused: $why" }
# The same for a sweep that ends the rest: it deletes nothing behind the link.
$behind = Join-Path $real 'record.txt'
[IO.File]::WriteAllText($behind, 'notes')
$why = ''
try { Set-JanitorBackoff (Join-Path $alias 'record.txt') $t0 100MB 300GB $false } catch { $why = $_.Exception.Message }
if ($why -notlike 'directory is missing or linked: *' -or -not [IO.File]::Exists($behind) -or [IO.File]::ReadAllText($behind) -cne 'notes') { throw "nothing may be deleted through a linked folder: $why" }
[IO.Directory]::Delete($alias)
Write-Output 'RULES_OK'
`);
  assert.match(run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', rules, janitor, rest]), /RULES_OK/);

  // The real janitor on an empty PC folder: record, rest, and a sweep that frees 100 MB ends the rest.
  const testProfile = path.join(fixture, 'sweep-profile');
  const pc = path.join(testProfile, 'Downloads', 'voidsworn_test');
  const sweepTemp = path.join(fixture, 'sweep-temp');
  fs.mkdirSync(pc, { recursive: true });
  fs.mkdirSync(sweepTemp);
  const record = path.join(pc, 'janitor_backoff.txt');
  const sweep = (mode, at, extra = {}) => ps(janitor, [mode], { USERPROFILE: testProfile, PC_RUN_TEMP: sweepTemp, PC_TEST_MIRROR: '',
    PC_TEST_JANITOR_NOW: '2026-12-23T' + at + ':00Z', PC_TEST_SPACE_FREE_MB: '307200', ...extra });
  let log = sweep('--after-job', '08:00', { PC_JANITOR_CAP_SECONDS: '0' });
  assert(!exists(record), 'a sweep cut short by its time cap proves nothing\n' + log);
  // The record's name, and the name its next version is written under, are both hard links to somebody's file.
  const outside = put(path.join(fixture, 'sweep-outside.txt'), 'somebody else wrote this\n');
  for (const name of [record, record + '.new']) fs.linkSync(outside, name);
  log = sweep('--after-job', '09:01');
  assert.equal(fs.readFileSync(outside, 'utf8'), 'somebody else wrote this\n', 'a linked file is never written to\n' + log);
  assert.equal(fs.statSync(outside).nlink, 1, 'and the record is a file of its own');
  assert(!exists(record + '.new'), log);
  assert.match(log, /sweep rest: this full sweep freed 0[.,]0 MB; hourly sweeps rest for 6 hours unless space drops/, log);
  const first = fs.readFileSync(record, 'utf8');
  assert.match(first, /^\d+ 0 322122547200 light\s*$/);
  const allowance = path.join(pc, 'janitor.lock');
  const spent = fs.readFileSync(allowance, 'utf8').replace(/\d{8}$/, '20261222');
  fs.writeFileSync(allowance, spent);
  log = sweep('--after-job', '09:31');
  assert.match(log, /janitor skipped: hourly allowance already used/, 'inside the hour the allowance decides, as before\n' + log);
  const janitorLogs = folder => fs.readdirSync(folder).filter(name => /^janitor_\d{8}-\d{4}-[0-9a-f]{32}\.txt$/.test(name)).length;
  const logsBefore = janitorLogs(pc);
  log = sweep('--after-job', '10:02');
  assert.equal(janitorLogs(pc), logsBefore, 'a run that only rests leaves no log file\n' + log);
  assert.match(log, /janitor skipped: the last full sweep freed 0[.,]0 MB, so the next hourly one is due 15:01 UTC unless space drops/, log);
  assert.doesNotMatch(log, /^time: TEMP folders done|^space freed:/m, log);
  assert.equal(fs.readFileSync(record, 'utf8'), first, 'a skipped sweep keeps the record');
  assert.equal(fs.readFileSync(allowance, 'utf8'), spent, 'a job that rests spends no allowance while a deep scan is due');
  log = sweep('--dry-run', '10:03');
  assert.doesNotMatch(log, /janitor skipped/, 'a dry run always looks');
  assert.equal(fs.readFileSync(record, 'utf8'), first, 'a dry run records nothing');
  log = sweep('--low-space', '10:04');
  assert.doesNotMatch(log, /janitor skipped/, 'the deep scan still gets its turn\n' + log);
  assert.match(fs.readFileSync(record, 'utf8'), /^\d+ 0 322122547200 deep\s*$/);
  assert.match(fs.readFileSync(allowance, 'utf8'), /^\d+ 20261222$/, 'an admitted sweep keeps the date of the last nightly run');
  assert.notEqual(fs.readFileSync(allowance, 'utf8'), spent, 'an admitted sweep spends the allowance');
  const scratch = path.join(sweepTemp, 'voidsworn-run-4359-' + 'c'.repeat(32));
  put(path.join(scratch, '.voidsworn-run-owner'), 'a'.repeat(32));
  fs.truncateSync(put(path.join(scratch, 'run.bin'), ''), 101 * 1024 * 1024);
  dateTree(scratch, old);
  log = sweep('--live', '10:05');
  assert(!exists(scratch), 'a manual sweep never rests\n' + log);
  assert(!exists(record), 'a sweep that freed 100 MB ends the rest\n' + log);

  // The same record while another program holds it. It says "rest", so every sweep below runs in spite of it.
  const deepRest = first.replace('light', 'deep');
  fs.writeFileSync(record, deepRest);
  log = sweep('--after-job', '11:10');
  assert.match(log, /janitor skipped: the last full sweep freed/, 'the record asks for a rest\n' + log);
  const holder = put(path.join(fixture, 'hold-record.ps1'), String.raw`param($File, $Janitor, $Mode)
$held = [IO.File]::Open($File, 'Open', 'ReadWrite', 'None')
try { & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $Janitor "--$Mode"; $code = $LASTEXITCODE } finally { $held.Dispose() }
exit $code
`);
  const heldSweep = (mode, at, freeMb) => ps(holder, [record, janitor, mode], { USERPROFILE: testProfile, PC_RUN_TEMP: sweepTemp, PC_TEST_MIRROR: '',
    PC_TEST_JANITOR_NOW: '2026-12-23T' + at + ':00Z', PC_TEST_SPACE_FREE_MB: String(freeMb) });
  // On Windows the open file also keeps a new record from taking its name. Linux lets a rename through, so there a folder
  // stands where the new record would be written first.
  const inTheWay = process.platform === 'win32' ? '' : record + '.new';
  if (inTheWay) fs.mkdirSync(inTheWay);
  log = heldSweep('low-space', '11:20', 25 * 1024);
  assert.doesNotMatch(log, /janitor skipped|janitor stopped|sweep rest ignored/, 'at 25 GB free the record is not even opened\n' + log);
  assert.match(log, /^space freed: /m, log);
  assert.match(log, /sweep rest not recorded: /, 'and not being able to write it later stops nothing\n' + log);
  log = heldSweep('after-job', '12:30', 300 * 1024);
  assert(log.includes('sweep rest ignored: ' + record + ' could not be read ('), log);
  assert.doesNotMatch(log, /janitor skipped|janitor stopped/, log);
  assert.match(log, /^space freed: /m, log);
  assert.equal(fs.readFileSync(record, 'utf8'), deepRest, 'a record that is held keeps its content');
  if (inTheWay) fs.rmdirSync(inTheWay);

  // A deep sweep that reaches the free space target stops there. One that freed 100 MB on the way still ends an older rest.
  const early = path.join(fixture, 'early-stop', 'pc');
  for (const name of fs.readdirSync(tools).filter(n => /\.ps1$|^facts\.json$/.test(n))) put(path.join(early, name), fs.readFileSync(path.join(tools, name)));
  put(path.join(early, 'jobs/slot_payloads.ps1'), fs.readFileSync(path.join(tools, 'jobs/slot_payloads.ps1')));
  const cacheStep = '  Clear-SharedGodotCache $root $mirror $now $dryRun\n';
  const source = fs.readFileSync(janitor, 'utf8').replace(/\r\n/g, '\n');
  assert.equal(source.split(cacheStep).length, 2, 'one shared cache step');
  // The drive reads 300 GB until that step is done and 500 GB after it, as if the removal had filled the gap.
  put(path.join(early, 'janitor.ps1'), source.replace(cacheStep, () => cacheStep + "  $env:PC_TEST_SPACE_FREE_MB = '512000'\n"));
  const earlySweep = (at, megabytes) => {
    const stage = path.join(pc, 'slots/shared_godot', 'stage-' + 'e'.repeat(40) + '-' + 'f'.repeat(32));
    fs.truncateSync(put(path.join(stage, 'imported/half.ctex'), ''), megabytes * 1024 * 1024);
    dateTree(stage, old);
    fs.writeFileSync(record, first);
    const text = ps(path.join(early, 'janitor.ps1'), ['--low-space'], { USERPROFILE: testProfile, PC_RUN_TEMP: sweepTemp, PC_TEST_MIRROR: '',
      PC_TEST_JANITOR_NOW: '2026-12-23T' + at + ':00Z', PC_TEST_SPACE_FREE_MB: '307200' });
    assert(!exists(stage), text);
    assert.match(text, /^free space after: 536870912000 bytes/m, text);
    return text;
  };
  log = earlySweep('13:40', 101);
  assert(!exists(record), 'an early stop after 100 MB ends the rest\n' + log);
  log = earlySweep('14:50', 1);
  assert.equal(fs.readFileSync(record, 'utf8'), first, 'an early stop that freed less proves nothing either way\n' + log);

  // The watcher asks once a minute while the disk is between its two gates. It has to leave a resting janitor alone.
  const watchProfile = path.join(fixture, 'watch-profile');
  const watchPc = path.join(watchProfile, 'Downloads', 'voidsworn_test');
  const queueDir = path.join(watchPc, 'queue');
  for (const name of ['running', 'done', 'failed', 'logs']) fs.mkdirSync(path.join(queueDir, name), { recursive: true });
  const at = (time, gib) => ({ USERPROFILE: watchProfile, PC_RUN_TEMP: sweepTemp, PC_TEST_MIRROR: '',
    PC_TEST_JANITOR_NOW: '2026-12-23T' + time + ':00Z', PC_TEST_SPACE_FREE_MB: String(gib * 1024) });
  log = ps(janitor, ['--low-space'], at('09:00', 180));
  const sweepRecord = path.join(watchPc, 'janitor_backoff.txt'), hour = path.join(watchPc, 'janitor.lock');
  const swept = fs.readFileSync(hour, 'utf8');
  assert.equal(fs.readFileSync(sweepRecord, 'utf8').trim(), swept.split(' ')[0] + ' 0 193273528320 deep', log);
  assert.equal(janitorLogs(watchPc), 1);
  const minutes = put(path.join(fixture, 'watch-minutes.ps1'), String.raw`param($Tools, $Pc)
$ErrorActionPreference = 'Stop'
. (Join-Path $Tools 'runner_common.ps1') cleanup-library
function Invoke-RunnerDiskJanitor($pcRoot, [switch]$Background) { $script:starts++ }
$swept = [DateTimeOffset]::Parse('2026-12-23T09:00:00Z').UtcDateTime
$record = Join-Path $Pc 'janitor_backoff.txt'
$deep = [IO.File]::ReadAllText($record)
function Test-Minutes($label, $from, $to, $gib, $expected) {
  $script:starts = 0
  $env:PC_TEST_SPACE_FREE_MB = [string][int]($gib * 1024)
  for ($minute = $from; $minute -le $to; $minute++) {
    $env:PC_TEST_JANITOR_NOW = $swept.AddMinutes($minute).ToString('o')
    Invoke-WatcherDiskJanitor $Pc
  }
  if ($script:starts -ne $expected) { throw "$label : expected $expected starts, got $($script:starts)" }
}
Test-Minutes 'every minute of the six hours' 1 359 180 0
Test-Minutes 'the rest is over' 360 360 180 1
Test-Minutes 'exactly 20 GB lost' 61 61 160 0
Test-Minutes 'over 20 GB lost' 61 61 159.9 1
# From 50 GiB, so only the gate can start these and not the 20 GB rule.
[IO.File]::WriteAllText($record, $deep.Replace('193273528320', '53687091200'))
Test-Minutes 'at the low gate' 61 61 42 0
Test-Minutes 'under the low gate' 61 61 41.9 1
Test-Minutes 'under the low gate, ten minutes after the sweep' 9 10 41.9 1
[IO.File]::WriteAllText($record, $deep.Replace('deep', 'light'))
Test-Minutes 'no deep scan yet, inside the hour' 1 59 180 0
Test-Minutes 'no deep scan yet, after the hour' 60 60 180 1
[IO.File]::WriteAllText($record, 'nonsense')
Test-Minutes 'an unreadable record' 60 60 180 1
[IO.File]::WriteAllText($record, $deep)
$held = [IO.File]::Open($record, 'Open', 'ReadWrite', 'None')
try { Test-Minutes 'a held record' 60 60 180 1 } finally { $held.Dispose() }
Write-Output 'WATCH_OK'
`);
  assert.match(ps(minutes, [tools, watchPc], at('09:01', 180)), /WATCH_OK/);
  // The janitor itself, for a job start or an older watcher. One rest settles the hour, but not for a disk that gets low.
  log = ps(janitor, ['--low-space'], at('10:01', 180));
  assert.match(log, /janitor skipped: the last full sweep freed 0[.,]0 MB, so the next hourly one is due 15:00 UTC/, log);
  assert.equal(janitorLogs(watchPc), 1, 'a deep run that only rests leaves no log file\n' + log);
  assert.equal(fs.readFileSync(hour, 'utf8'), (BigInt(swept.split(' ')[0]) + 51n * 600000000n) + ' 00000000', 'it counts as ten minutes ago');
  log = ps(janitor, ['--low-space'], at('10:02', 180));
  assert.match(log, /janitor skipped: hourly allowance already used/, log);
  log = ps(janitor, ['--low-space'], at('10:03', 41));
  assert.doesNotMatch(log, /janitor skipped/, 'a low disk never waits for a rest\n' + log);
  assert.match(log, /^space freed: /m, log);
  // And the watcher's real command, with a janitor that only notes when it was started.
  const started = path.join(fixture, 'watch-starts.txt');
  put(path.join(watchPc, 'tools_live/current.txt'), 'dce120812081');
  put(path.join(watchPc, 'tools_live/dce120812081/pc/janitor.ps1'), '[IO.File]::AppendAllText($env:WATCH_TEST_LOG, "$env:PC_TEST_JANITOR_NOW $args;")');
  for (const [time, gib] of [['11:30', 180], ['11:31', 41]]) {
    ps(path.join(tools, 'runner_common.ps1'), ['watcher-low-space', queueDir], { ...at(time, gib), WATCH_TEST_LOG: started });
  }
  for (const end = Date.now() + 15000; Date.now() < end && !(exists(started) && fs.readFileSync(started, 'utf8').includes('11:31'));) {
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 50);
  }
  assert.equal(fs.readFileSync(started, 'utf8'), '2026-12-23T11:31:00Z --low-space;', 'one start, for the low disk');
  console.log('PASS #4359: a full sweep that frees under 100 MB rests the hourly ones for six hours; low space, a 20 GB loss, a due deep scan, a record that cannot be read, --live and --dry-run still run, any sweep that freed 100 MB ends the rest, and the watcher starts nothing while it lasts');
}
try {
  if (process.argv.includes('--issue-4359')) {
    checkIssue4359();
  } else if (process.argv.includes('--issue-3854')) {
    checkClosedJobs();
  } else if (process.argv.includes('--issue-3431')) {
    checkIssue3431();
  } else if (process.argv.includes('--issue-3395')) {
    checkIssue3395();
  } else if (process.argv.includes('--issue-3380')) {
    checkBoardRelayClones();
  } else if (process.argv.includes('--issue-3363')) {
    checkFinishedOutputs();
  } else {
    checkInterruptedPacks('gc');
    if (!process.argv.includes('--issue-2777')) {
      checkInterruptedPacks('fetch');
      checkStalePacks();
      if (!process.argv.includes('--issue-2858')) { checkJanitor(); checkFinishedOutputs(); checkClosedJobs(); checkBoardRelayClones(); checkIssue3395(); checkIssue3431(); checkIssue4359(); }
    }
  }
} finally {
  // The last probe starts a real background PowerShell. Give it time to release its Windows directory handle.
  removeTestDir(fixture);
}
