'use strict';
// Refs #3773. Real Git, isolated local origins and the production PowerShell entry point.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');
const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'j3773-'));
const profile = path.join(fixture, 'p');
const root = path.join(profile, 'Downloads', 'voidsworn_test');
const mirror = path.join(root, 'repo-mirror.git');
const origin = path.join(fixture, 'origin.git');
const seed = path.join(fixture, 'seed');
const temp = path.join(fixture, 'tmp');
const janitor = path.resolve(__dirname, '../../../tools/pc/janitor.ps1');
const env = { ...process.env, USERPROFILE: profile, TEMP: temp, TMP: temp, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none',
  PC_RUN_TEMP: temp, PC_TEST_JANITOR_TEMP_BASE: fixture, PC_RUN_SCRATCH: '', PC_TEST_GIT: '', PC_TEST_MIRROR: mirror,
  PC_TEST_SOURCE: origin, PC_TEST_RELAY_SOURCE: origin, PC_TEST_RELAY2_SOURCE: origin, PC_TEST_SPACE_FREE_MB: '25600',
  PC_TEST_NOW: '2026-12-13T12:00:00Z', PC_TEST_COMMAND_LINES: 'fixture', GIT_CONFIG_NOSYSTEM: '1',
  GIT_CONFIG_GLOBAL: path.join(fixture, 'gitconfig'), GIT_AUTHOR_NAME: 'Fixture', GIT_COMMITTER_NAME: 'Fixture',
  GIT_AUTHOR_EMAIL: 'fixture@example.invalid', GIT_COMMITTER_EMAIL: 'fixture@example.invalid' };
function run(exe, args, extra = {}) {
  const r = spawnSync(exe, args, { env: { ...env, ...extra }, cwd: fixture, encoding: 'utf8', timeout: 120000, windowsHide: true });
  assert.equal(r.status, 0, [r.error, r.stderr, r.stdout].join('\n'));
  return r.stdout;
}
const git = (...args) => run('git', ['-c', 'core.longpaths=true', ...args]).trim();
const clean = (mode, extra) => run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', janitor, mode], extra);
const read = f => fs.readFileSync(f, 'utf8');
function put(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
  return file;
}
const jobs = new Map();
function job(name, hold, verdict = 'done PASS Tue 12/09/2026 09:45\nall done\nscratch closed\n', day = 9) {
  const home = path.join(root, name);
  const repo = path.join(home, 'repo');
  put(path.join(home, 'ship_job_running.bat'), 'rem original');
  put(path.join(home, 'out_before_1/still.png'), 'old');
  put(path.join(home, 'out/still.png'), 'new');
  const result = 'start ship code branch\n' + verdict;
  const receipt = put(path.join(home, 'out/result.txt'), result);
  const stamp = new Date(Date.UTC(2026, 11, day, 12));
  fs.utimesSync(receipt, stamp, stamp);
  git('clone', '-q', '--no-hardlinks', origin, repo);
  git('-C', repo, 'switch', '-q', '-c', 'shipjob');
  jobs.set(name, { home, repo, hold, receipt, result });
  return repo;
}
try {
  fs.mkdirSync(temp);
  git('init', '-q', '-b', 'main', seed);
  const manifest = 'godot/assets/ships/manifest.json';
  put(path.join(seed, manifest), 'original\n');
  put(path.join(seed, 'godot/a.import'), 'original\n');
  put(path.join(seed, 'real.txt'), 'real\n');
  put(path.join(seed, '.gitignore'), '.godot/\n*.ignored\n');
  const historic = Buffer.from([0, 255, 42, 13, 10]);
  put(path.join(seed, 'previous.bin'), historic);
  git('-C', seed, 'add', '.');
  git('-C', seed, 'commit', '-qm', 'first');
  const first = git('-C', seed, 'rev-parse', 'HEAD');
  git('-C', seed, 'commit', '-q', '--allow-empty', '-m', 'tip');
  git('clone', '-q', '--bare', seed, origin);
  git('clone', '-q', '--mirror', origin, mirror);
  const good = job('pilot_alpha');
  git('-C', good, 'switch', '-q', '-C', 'shipjob', first);
  put(path.join(good, manifest), 'staged\n');
  git('-C', good, 'add', manifest);
  put(path.join(good, manifest), 'generated\n');
  put(path.join(good, 'godot/a.import'), 'imported\n');
  put(path.join(good, 'godot/.godot/imported/x.ctex'), 'rebuildable');
  const replaced = '.stage7-replaced-old/previous/model.ignored';
  put(path.join(good, 'godot', replaced), historic);
  put(path.join(root, 'wait_idle.ps1'), good);
  job('opus3773pilot', null, 'done FAILED: stage 7\nall done\n');
  job('too_young', /72 hours/, 'PASS\n', 11);
  job('at_limit', /72 hours/, 'FAIL\n', 10);
  job('no_result', /no final ship verdict/, 'step PASS\n');
  job('restarted', /no final ship verdict/, 'done PASS\nall done\nstart ship code branch\n');
  for (const [i, queue] of ['queue', 'queue/running', 'queue_b', 'queue_b/running'].entries()) {
    const queued = job('queued_' + i, /queue bat/);
    put(path.join(root, queue, 'hold.bat'), 'call "' + queued + '"');
  }
  const waiting = job('ship_waiting', /live waiter/);
  const waiter = put(path.join(root, 'board/waiters/wait_live.ps1'), waiting);
  const busy = job('in_use', /running process/);
  env.PC_TEST_COMMAND_LINES = '145 powershell -File "' + waiter + '"\n146 git -C "' + busy + '" status';
  const local = job('private_head', /not confirmed on GitHub/);
  git('-C', local, 'commit', '-q', '--allow-empty', '-m', 'local');
  const reflog = job('private_log', /not confirmed on GitHub/);
  git('-C', reflog, 'commit', '-q', '--allow-empty', '-m', 'unpublished');
  git('-C', reflog, 'reset', '--soft', 'HEAD^');
  const stash = job('stashed', /stash/);
  put(path.join(stash, 'real.txt'), 'unsaved');
  git('-C', stash, 'stash', '-q');
  const worktree = job('shared_tree', /worktree/);
  git('-C', worktree, 'worktree', 'add', '-q', '--detach', path.join(fixture, 'linked'));
  const other = job('other_branch', /branch shipjob/);
  git('-C', other, 'switch', '-q', 'main');
  put(path.join(job('tracked', /tracked change/), 'real.txt'), 'edit');
  put(path.join(job('unknown', /unknown untracked/), 'notes.txt'), 'notes');
  put(path.join(job('ignored', /unknown untracked/), 'notes.ignored'), 'notes');
  const hidden = job('hidden', /hidden, sparse/);
  git('-C', hidden, 'update-index', '--assume-unchanged', 'real.txt');
  put(path.join(hidden, 'real.txt'), 'hidden edit');
  const linked = job('junction', /linked path/);
  fs.symlinkSync(seed, path.join(linked, 'external'), process.platform === 'win32' ? 'junction' : 'dir');
  const collision = job('collision', /existing ship save/);
  const previous = put(path.join(root, 'board/saved_20261213/collision/HEAD.txt'), 'old proof');
  put(path.join(collision, 'godot', replaced), historic);
  const kept = job('listed', /keep list/);
  const backup = (lane, n) => path.join(root, 'runner_backups', lane + '_2026120' + n + '_123456');
  for (const lane of ['build', 'build_d']) {
    put(path.join(root, lane, 'tools/current'), 'live');
    for (let i = 1; i <= 7; i++) put(path.join(backup(lane, i), 'tools/current'), 'live');
    put(path.join(backup(lane, 1), 'tools/old.bin'), historic);
    put(path.join(backup(lane, 2), 'tools/unique'), 'only here');
    put(path.join(backup(lane, 2), 'extra'), 'also unique');
  }
  put(path.join(root, 'janitor_keep.txt'), [kept, backup('build_d', 3)].join('\n'));
  const saved = path.join(root, 'board/saved_20261213/pilot_alpha');
  const unreadable = clean('--dry-run', { PC_TEST_PROCESS_LIST_UNREADABLE: '1' });
  assert.match(unreadable, /kept .*pilot_alpha.*running processes could not be checked/, unreadable);
  const dry = clean('--dry-run');
  assert.match(dry, /would remove .*pilot_alpha.*ship checkout/, dry);
  assert.match(dry, /kept .*collision.*existing ship save/, dry);
  assert.match(dry, /would rotate backup build_d_20261201/, dry);
  assert(!fs.existsSync(saved) && fs.existsSync(path.join(good, 'godot', replaced)) && fs.existsSync(backup('build', 1)));
  const log = clean('--low-space');
  for (const { home, repo, hold, receipt, result } of jobs.values()) {
    const decision = log.split(/\r?\n/).find(line => line.includes(repo + ' (ship checkout'));
    assert(decision, log);
    assert.equal(fs.existsSync(repo), !!hold, decision);
    assert.match(decision, hold || /^removed /);
    assert.equal(read(receipt), result);
    assert.equal(read(path.join(home, 'ship_job_running.bat')), 'rem original');
    assert.equal(read(path.join(home, 'out_before_1/still.png')), 'old');
    assert.equal(read(path.join(home, 'out/still.png')), 'new');
  }
  assert.equal(read(path.join(saved, 'HEAD.txt')).trim(), first);
  assert.equal(read(previous), 'old proof');
  assert.deepEqual(fs.readFileSync(path.join(collision, 'godot', replaced)), historic);
  assert.match(read(path.join(saved, 'status.txt')), /MM godot\/assets\/ships\/manifest.json/);
  assert.deepEqual(fs.readFileSync(path.join(saved, 'stage7_replaced', replaced)), historic);
  git('-C', seed, 'apply', path.join(saved, 'generated.patch'));
  git('-C', seed, 'apply', '--cached', path.join(saved, 'staged.patch'));
  assert.equal(read(path.join(seed, manifest)), 'generated\n');
  assert.equal(read(path.join(seed, 'godot/a.import')), 'imported\n');
  assert.equal(git('-C', seed, 'show', ':' + manifest), 'staged');
  for (const lane of ['build', 'build_d']) {
    for (let i = 1; i <= 7; i++) {
      assert.equal(fs.existsSync(backup(lane, i)), i === 2 || (i === 3 && lane === 'build_d') || i >= 5, log);
    }
  }
  assert.match(log, /rotated out backup build_20261201_123456 .*1 by mirror blob/);
  assert.match(log, /rotated out backup build_d_20261201_123456 .*disk free before \d+ bytes, after \d+ bytes/);
  assert.match(log, /kept backup build_d_20261202_123456.*2 files found nowhere else/);
  assert.match(log, /free space before: \d+ bytes/);
  assert.match(log, /free space after: \d+ bytes/);
  console.log('PASS #3773 ship checkout, patch restoration, stage 7 recovery, activity and history holds, per-lane backup rotation and disk report');
} finally { removeTestDir(fixture); }
