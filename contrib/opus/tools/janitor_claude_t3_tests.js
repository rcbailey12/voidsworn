'use strict';
// Refs #3964. The real janitor runs only against this disposable profile and TEMP.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');
const win = process.platform === 'win32';
const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'j3964-'));
const profile = path.join(fixture, 'profile');
const root = path.join(profile, 'Downloads', 'voidsworn_test');
const temp = path.join(fixture, 'tmp');
const claude = path.join(temp, 'claude');
const t3 = path.join(profile, '.t3', 'worktrees', 't3_neon');
const janitor = path.resolve(__dirname, '../../../tools/pc/janitor.ps1');
const old = new Date('2026-12-12T12:00:00Z');
const boundary = new Date('2026-12-13T12:00:00Z');
const recent = new Date('2026-12-14T11:00:00Z');
const origin = path.join(fixture, 'origin.git');
const env = { ...process.env, USERPROFILE: profile, TEMP: temp, TMP: temp, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none',
  PC_RUN_TEMP: temp, PC_TEST_JANITOR_TEMP_BASE: fixture, PC_RUN_SCRATCH: '', PC_TEST_GIT: '',
  PC_TEST_MIRROR: path.join(root, 'repo-mirror.git'), PC_TEST_SOURCE: origin, PC_TEST_RELAY_SOURCE: origin,
  PC_TEST_RELAY2_SOURCE: origin, PC_TEST_T3_WORKTREE_ROOT: '', PC_TEST_PROCESS_LIST_UNREADABLE: '0',
  PC_TEST_NOW: '2026-12-14T12:00:00Z', PC_JANITOR_CAP_SECONDS: '300', FIX_JANITOR: janitor,
  GIT_CONFIG_GLOBAL: path.join(fixture, 'gitconfig'), GIT_CONFIG_NOSYSTEM: '1',
  GIT_AUTHOR_NAME: 'Fixture', GIT_COMMITTER_NAME: 'Fixture',
  GIT_AUTHOR_EMAIL: 'fixture@example.invalid', GIT_COMMITTER_EMAIL: 'fixture@example.invalid' };
function run(exe, args, extra = {}) {
  const result = spawnSync(exe, args, { cwd: fixture, env: { ...env, ...extra },
    windowsHide: true, encoding: 'utf8', timeout: 120000 });
  assert.equal(result.status, 0, [result.error, result.stderr, result.stdout].join('\n'));
  return result.stdout;
}
const git = (...args) => run('git', args).trim();
const ps = (args, extra) => run(win ? 'powershell.exe' : 'pwsh',
  ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', ...args], extra);
const clean = (mode, extra) => ps(['-File', janitor, mode], extra);
const stamp = (file, time = old) => fs.utimesSync(file, time, time);
function put(file, data = 'safe') {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
  stamp(file);
  return file;
}
function scratch(name) {
  const folder = path.join(claude, name);
  put(path.join(folder, 'sub', 'file.bin'));
  stamp(path.join(folder, 'sub'));
  stamp(folder);
  return folder;
}
function snapshot(dir) {
  return fs.readdirSync(dir, { recursive: true }).sort().map(name => {
    const file = path.join(dir, name);
    const stat = fs.lstatSync(file);
    return [name, stat.mtimeMs, stat.isFile() && fs.readFileSync(file)];
  });
}
try {
  fs.mkdirSync(root, { recursive: true });
  const dead = scratch('run-old');
  const young = scratch('run-young');
  stamp(young, recent);
  const exact = scratch('run-boundary');
  stamp(exact, boundary);
  const changed = scratch('run-changed');
  stamp(path.join(changed, 'sub', 'file.bin'), recent);
  const active = scratch('run-active');
  const named = scratch('run-leaf');
  const locked = scratch('run-busy');
  const repo = scratch('run-repo');
  put(path.join(repo, 'sub', '.git', 'HEAD'));
  const target = path.join(fixture, 'outside');
  const sentinel = put(path.join(target, 'untouched'));
  const linked = scratch('run-linked');
  const direct = path.join(claude, 'run-direct');
  for (const link of [direct, path.join(linked, 'sub', 'junction')]) {
    fs.symlinkSync(target, link, win ? 'junction' : 'dir');
  }
  const held = scratch('run-held');
  put(path.join(root, 'janitor_keep.txt'), held + '\n');
  const seed = path.join(fixture, 'seed');
  const branch = path.join(t3, 'tree-branch');
  const detached = path.join(t3, 'tree-detached');
  git('init', '-q', '-b', 'main', seed);
  put(path.join(seed, 'file.bin'), Buffer.alloc(1234));
  git('-C', seed, 'add', '.');
  git('-C', seed, 'commit', '-qm', 'fixture');
  git('-C', seed, 'worktree', 'add', '-qb', 'fixture/old', branch);
  git('-C', seed, 'worktree', 'add', '-q', '--detach', detached);
  const sha = git('-C', seed, 'rev-parse', 'HEAD');
  const size = 1234 + fs.statSync(path.join(branch, '.git')).size;
  stamp(branch);
  stamp(detached);
  put(path.join(t3, 'tree-recent', 'keep'));
  stamp(path.join(t3, 'tree-recent'), recent);
  const before = snapshot(t3);
  env.PC_TEST_COMMAND_LINES = ['node "' + active.replaceAll('\\', '/') + '/sub"', 'cmd /c RUN-LEAF',
    'python run-old-more', 'powershell "' + branch + '"'].join('\n');
  const preview = win ? run(process.env.ComSpec, ['/d', '/c', 'call', janitor.replace(/\.ps1$/, '.bat'), '--dry-run'])
    : clean('--dry-run');
  assert(preview.includes('would remove claude scratch ' + dead + ' (4 bytes)'), preview);
  assert(fs.existsSync(dead));
  assert.deepEqual(snapshot(t3), before);
  if (process.argv.includes('--smoke')) {
    console.log(preview.split(/\r?\n/).filter(line => /claude scratch|stale T3 worktree|space would be freed/.test(line)).join('\n'));
  }
  const capped = clean('--live', { PC_JANITOR_CAP_SECONDS: '0' });
  assert.match(capped, /time cap: stopped the claude folders/, capped);
  assert.match(capped, /time cap: stopped the t3 folders/, capped);
  assert(fs.existsSync(dead));
  const alternate = path.join(fixture, 'alternate');
  const otherTree = path.join(alternate, 'tree-other');
  put(path.join(otherTree, 'keep'));
  stamp(otherTree);
  const unknown = clean('--live', { PC_TEST_PROCESS_LIST_UNREADABLE: '1', PC_TEST_T3_WORKTREE_ROOT: alternate });
  assert(unknown.includes(dead + ' (process list unavailable)'), unknown);
  assert.match(unknown, /tree-other .*4 bytes.*active process unknown/, unknown);
  assert(!unknown.includes('stale T3 worktree ' + branch), unknown);
  assert(fs.existsSync(path.join(otherTree, 'keep')));
  assert(fs.existsSync(dead));
  const live = ps(['-Command', [
    "$ErrorActionPreference = 'Stop'",
    "$lock = [IO.File]::Open($env:FIX_LOCK, 'Open', 'Read', 'None')",
    "try { & $env:FIX_JANITOR --live } finally { $lock.Dispose() }"
  ].join('\n')], { FIX_LOCK: path.join(locked, 'sub', 'file.bin') });
  assert(live.includes('removed claude scratch ' + dead + ' (4 bytes)'), live);
  assert(!fs.existsSync(dead), live);
  for (const [dir, reason] of [[young, 'too new'], [exact, 'too new'], [changed, 'too new'],
    [active, 'active process'], [named, 'active process'], [locked, 'open file'], [repo, 'nested git'],
    [direct, 'reparse point'], [linked, 'reparse point'], [held, 'kept: on the Board keep list']]) {
    assert(live.includes('kept claude scratch ' + dir + ' (' + reason + ')'), live);
    assert(fs.existsSync(dir), dir);
  }
  assert.equal(fs.readFileSync(sentinel, 'utf8'), 'safe');
  for (const report of [preview, live]) {
    assert(report.includes('stale T3 worktree ' + branch + ' (' + size + ' bytes'), report);
    assert.match(report, /tree-branch .*branch\/HEAD fixture\/old, active process yes, report only/, report);
    assert(report.includes('branch/HEAD ' + sha + ', active process no, report only'), report);
    assert(!report.includes('stale T3 worktree ' + path.join(t3, 'tree-recent')), report);
    assert(report.indexOf('time: lane backups done') < report.indexOf('claude scratch'), report);
  }
  assert.deepEqual(snapshot(t3), before);
  console.log('PASS janitor_claude_t3_tests: scratch holds, reclaimed bytes, cap, dry run and read-only T3 inventory');
} finally {
  removeTestDir(fixture);
}
