'use strict';
// Refs #3964. The real janitor runs only against this disposable profile and TEMP.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn, spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');
const win = process.platform === 'win32';
const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'j3964-'));
const profile = path.join(fixture, 'profile');
const root = path.join(profile, 'Downloads', 'voidsworn_test');
const temp = path.join(fixture, 'tmp');
const claude = path.join(temp, 'claude');
const t3 = path.join(profile, '.t3', 'worktrees', 't3_neon');
const enable = path.join(root, 'claude_scratch_cleanup_on.txt');
const session = 'e967a53a-e077-4e27-9328-eb9e3f006e87';
const task = path.join(session, 'tasks', 'render.output');
const encoded = t3.replace(/[^a-zA-Z0-9]/g, '-');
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
function scratch(id, extra, prefix = encoded) {
  const folder = path.join(claude, prefix + '-t3-0123abcd-' + id);
  put(path.join(folder, task));
  if (extra) put(path.join(folder, extra));
  stamp(folder);
  return folder;
}
// Issue 4359: finished opus/*, t3/* and work/* worktrees go too, but only clean, published, idle and with nothing running in
// them. Git's branch decides, because T3 keeps the name a thread began on. The real janitor runs against its own profile.
function agentWorktrees() {
  const sqlite = ['--no-warnings', '--experimental-sqlite'];
  if (spawnSync(process.execPath, [...sqlite, '-e', "require('node:sqlite')"], { windowsHide: true }).status !== 0) {
    console.log('SKIP #4359 agent worktrees: Node SQLite is unavailable');
    return;
  }
  const home = path.join(fixture, 'agents');
  const pc = path.join(home, 'Downloads', 'voidsworn_test');
  const workspace = path.join(pc, 't3_neon');
  const trees = path.join(home, '.t3', 'worktrees', 't3_neon');
  const published = path.join(fixture, 'agents-origin.git');
  const github = require(path.join(path.dirname(janitor), 'janitor_neon_tests.js')).fixtureGitHub(path.join(fixture, 'agents-gh'), put);
  const at = '2026-12-14T12:00:00Z', idle = '2026-12-13T12:00:00Z', fresh = '2026-12-14T11:00:00Z';
  git('init', '-q', '--bare', published);
  git('init', '-q', '-b', 'main', workspace);
  git('-C', workspace, 'config', 'core.autocrlf', 'false');
  put(path.join(workspace, 'tracked.txt'), 'tracked\n');
  git('-C', workspace, 'add', '.');
  git('-C', workspace, 'commit', '-qm', 'base');
  git('-C', workspace, 'remote', 'add', 'origin', published);
  git('-C', workspace, 'push', '-q', 'origin', 'main');
  const threads = [];
  const removed = [], kept = [];
  const commit = (dir, file) => { put(path.join(dir, file), file + '\n'); git('-C', dir, 'add', '.'); git('-C', dir, 'commit', '-qm', file); };
  // t3: the branch T3 recorded. git: the branch checked out. after: what happened in the folder. why: the reason it stays.
  function tree({ t3: named, git: branch = named, push = true, state = 'completed', finished = idle, after, why }) {
    const n = threads.length + 1;
    const dir = path.join(trees, 't3-' + String(n).padStart(8, '0') + '-0123456789abcdef');
    git('-C', workspace, 'worktree', 'add', '-qb', branch, dir, 'main');
    commit(dir, 'work ' + n + '.txt');
    if (push) git('-C', dir, 'push', '-q', 'origin', branch);
    if (after) after(dir);
    threads.push({ id: '4359abcd-1234-4567-89ab-' + String(n).padStart(12, '0'), local: dir, branch: named, state, finished });
    (why ? kept : removed).push({ dir, branch, why });
    return dir;
  }
  tree({ t3: 'opus/issue-1' });
  tree({ t3: 't3/fix-the-map' });
  tree({ t3: 'work/issue-2-r3' });
  tree({ t3: 'neon/t3-look' });
  tree({ t3: 't3/5d32d7ce', git: 'opus/issue-3' });                       // the agent switched branch after T3 made the folder
  const elsewhere = tree({ t3: 'opus/issue-4', push: false });             // published under another name
  git('-C', elsewhere, 'push', '-q', 'origin', 'HEAD:refs/heads/opus/issue-4-final');
  const unpublished = 'unpushed or uncommitted work on ';
  tree({ t3: 'opus/issue-5', push: false, why: unpublished + 'opus/issue-5' });
  tree({ t3: 't3/new-file', after: dir => put(path.join(dir, 'notes.md'), 'only here\n'), why: unpublished + 't3/new-file' });
  tree({ t3: 'work/issue-6', after: dir => put(path.join(dir, 'tracked.txt'), 'edited\n'), why: unpublished + 'work/issue-6' });
  tree({ t3: 'neon/issue-7', git: 'opus/issue-7', after: dir => put(path.join(dir, 'tracked.txt'), 'edited\n'), why: unpublished + 'opus/issue-7' });
  tree({ t3: 'opus/issue-8', why: unpublished + 'opus/issue-8', after: dir => { // a commit that only the reflog still knows
    commit(dir, 'thrown away.txt'); git('-C', dir, 'reset', '-q', '--hard', 'HEAD~1');
  } });
  // Files that match main say nothing about the commits behind them. Only GitHub having those commits does.
  const revert = dir => git('-C', dir, 'revert', '--no-edit', 'HEAD');
  tree({ t3: 'opus/issue-16', push: false, after: revert, why: unpublished + 'opus/issue-16' });
  tree({ t3: 't3/tried-it', push: false, after: revert, why: unpublished + 't3/tried-it' });
  tree({ t3: 'work/issue-17', after: revert, why: unpublished + 'work/issue-17' });   // the work is pushed, its revert is not
  tree({ t3: 'neon/t3-tried', push: false, after: revert, why: unpublished + 'neon/t3-tried' });
  tree({ t3: 'opus/issue-18', after: dir => { revert(dir); git('-C', dir, 'push', '-q', 'origin', 'opus/issue-18'); } });
  tree({ t3: 'opus/issue-19', push: false, why: unpublished + 'opus/issue-19', after: dir => { // main has the same file from another commit
    const file = fs.readdirSync(dir).find(name => name.startsWith('work '));
    put(path.join(workspace, file), file + '\n');
    git('-C', workspace, 'add', '.'); git('-C', workspace, 'commit', '-qm', 'the same change'); git('-C', workspace, 'push', '-q', 'origin', 'main');
  } });
  tree({ t3: 'opus/issue-9', state: 'running', why: 'T3 thread is active' });
  tree({ t3: 't3/just-done', finished: fresh, why: 'T3 thread has not reached the idle cutoff' });
  tree({ t3: 'opus/issue-10', git: 'feature/other', why: 'not the registered Neon branch or worktree is locked' });
  tree({ t3: 'work/issue-11', after: dir => git('-C', workspace, 'worktree', 'lock', dir), why: 'not the registered Neon branch or worktree is locked' });
  const inUse = tree({ t3: 'opus/issue-12', why: 'a running process names this folder' });
  const foreign = [tree({ t3: 'claude/project-thread-13', why: '-' }), tree({ t3: 'codex/issue-14', why: '-' })];
  for (const { dir } of [...removed, ...kept]) {
    for (const name of fs.readdirSync(dir)) stamp(path.join(dir, name));
    stamp(dir);
  }
  const touched = tree({ t3: 'opus/issue-15', why: 'worktree files changed' });
  for (const name of fs.readdirSync(touched)) stamp(path.join(touched, name));
  stamp(path.join(touched, 'tracked.txt'), recent);
  // A shell left open in the folder names it in no command line. Only Windows can show the janitor its folder.
  const openShell = win && tree({ t3: 't3/open-shell', why: 'a running process holds this folder' });
  if (openShell) for (const name of ['.', ...fs.readdirSync(openShell)]) stamp(path.join(openShell, name));
  const db = path.join(home, '.t3', 'userdata', 'statev2.sqlite');
  fs.mkdirSync(path.dirname(db), { recursive: true });
  const seeded = spawnSync(process.execPath, [...sqlite, '-e', String.raw`
    const d = new (require('node:sqlite').DatabaseSync)(process.argv[1]);
    const f = JSON.parse(require('node:fs').readFileSync(0, 'utf8'));
    d.exec("CREATE TABLE projection_projects (project_id TEXT PRIMARY KEY, workspace_root TEXT);" +
      "CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, payload_json TEXT, archived_at TEXT, deleted_at TEXT, updated_at TEXT);" +
      "CREATE TABLE orchestration_v2_projection_runs (thread_id TEXT, status TEXT, completed_at TEXT);" +
      "CREATE TABLE orchestration_v2_projection_provider_turns (thread_id TEXT, status TEXT, completed_at TEXT);" +
      "CREATE TABLE orchestration_v2_projection_provider_threads (thread_id TEXT, status TEXT);" +
      "CREATE TABLE orchestration_v2_thread_launch_workflows (thread_id TEXT, status TEXT);" +
      "CREATE TABLE projection_thread_sessions (thread_id TEXT, status TEXT, active_turn_id TEXT);");
    d.prepare("INSERT INTO projection_projects VALUES ('ours', ?)").run(f.workspace);
    for (const t of f.threads) {
      d.prepare("INSERT INTO orchestration_v2_projection_threads VALUES (?,'ours',?,NULL,NULL,?)").run(t.id, JSON.stringify({ worktreePath: t.local, branch: t.branch }), t.finished);
      d.prepare("INSERT INTO orchestration_v2_projection_runs VALUES (?,?,?)").run(t.id, t.state, t.state === 'running' ? null : t.finished);
    }
    d.close();`, db], { input: JSON.stringify({ workspace, threads }), encoding: 'utf8', windowsHide: true });
  assert.equal(seeded.status, 0, seeded.stderr);
  const branches = () => git('-C', workspace, 'for-each-ref', '--format=%(refname) %(objectname)', 'refs/heads');
  const before = kept.map(({ dir }) => snapshot(dir)), refs = branches();
  const shell = openShell && spawn(process.execPath, ['-e', 'setTimeout(() => {}, 100000)'], { cwd: openShell, stdio: 'ignore', windowsHide: true });
  const extra = { USERPROFILE: home, PC_TEST_MIRROR: '', PC_TEST_SOURCE: published, PC_TEST_GH: github.exe, PC_TEST_NOW: at,
    PC_TEST_COMMAND_LINES: 'node "' + inUse + '"' };
  const lines = (log, dir) => log.split(/\r?\n/).filter(line => line.startsWith('Neon') && line.includes(dir)).join('\n');
  let preview, live;
  try {
    preview = clean('--dry-run', extra);
    for (const { dir } of [...removed, ...kept]) assert(fs.existsSync(dir), 'a dry run removes nothing: ' + dir);
    live = clean('--live', extra);
  } finally { if (shell) shell.kill(); }
  for (const { dir, branch } of removed) {
    assert(lines(preview, dir).startsWith('Neon worktree would remove: ' + dir), branch + '\n' + preview);
    assert(lines(live, dir).startsWith('Neon worktree removed: ' + dir) && lines(live, dir).includes('; branch ' + branch + ')'), branch + '\n' + live);
    assert(!fs.existsSync(dir), branch + ' is finished, clean and published\n' + live);
  }
  kept.forEach(({ dir, branch, why }, i) => {
    assert(fs.existsSync(dir), branch + ' must stay\n' + live);
    assert.deepEqual(snapshot(dir), before[i], branch + ' must stay exactly as it was');
    if (why === '-') assert.equal(lines(live, dir), '', branch + ' belongs to no T3 agent family, so it is never judged');
    else assert(lines(live, dir).startsWith('Neon kept: ' + dir + ' (' + why) || lines(live, dir).includes(why), branch + ': ' + lines(live, dir) + '\n' + live);
  });
  assert(foreign.every(dir => fs.existsSync(dir)));
  assert.equal(branches(), refs, 'local branches outlive their folders');
  assert(!fs.existsSync(path.join(pc, 'board', 'saved_neon_patches')), 'nothing of these agents is saved and forced away\n' + live);
  console.log('PASS #4359 agent worktrees: ' + removed.length + ' finished opus, t3, work and neon worktrees removed; ' + kept.length + ' unpushed, changed, active, recent, locked, in-use or foreign ones untouched');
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
  fs.mkdirSync(temp, { recursive: true });
  agentWorktrees();
  if (process.argv.includes('--issue-4359')) return;
  const dead = scratch('a001');
  for (const ext of ['meta', 'exit', 'log']) put(path.join(dead, session, 'tasks', 'render.' + ext));
  const arbitrary = path.join(claude, 'run-old');
  put(path.join(arbitrary, task));
  stamp(arbitrary);
  const wrongProfile = scratch('a002', null, 'C--Users-another--t3-worktrees-t3-neon');
  const unknownFile = scratch('a003', 'handoff.txt');
  const badExtension = scratch('a004', path.join(session, 'tasks', 'save.zip'));
  const nested = scratch('a005', path.join(session, 'tasks', 'extra', 'file.output'));
  const badSession = scratch('a006', path.join('other', 'tasks', 'run.log'));
  const existing = scratch('a007');
  put(path.join(t3, 't3-0123abcd-a007', 'keep'));
  const young = scratch('b001');
  stamp(young, recent);
  const exact = scratch('b002');
  stamp(exact, boundary);
  const changed = scratch('b003');
  stamp(path.join(changed, task), recent);
  const active = scratch('b004');
  const named = scratch('b005');
  const locked = scratch('b006');
  const repo = scratch('b007');
  put(path.join(repo, 'sub', '.git', 'HEAD'));
  stamp(repo);
  const target = path.join(fixture, 'outside');
  const sentinel = put(path.join(target, 'untouched'));
  const linked = scratch('b008');
  const direct = path.join(claude, 'run-direct');
  for (const link of [direct, path.join(linked, session, 'junction')]) {
    fs.symlinkSync(target, link, win ? 'junction' : 'dir');
  }
  const held = scratch('b009');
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
  env.PC_TEST_COMMAND_LINES = ['node "' + active.replaceAll('\\', '/') + '/sub"', 'cmd /c ' + path.basename(named).toUpperCase(),
    'python ' + path.basename(dead) + '-more', 'powershell "' + branch + '"'].join('\n');
  const expected = 'would remove claude scratch (preview-only) ' + dead + ' (16 bytes)';
  const off = clean('--live');
  assert(off.includes(expected), off);
  assert.match(off, /space freed: 0 bytes/, off);
  assert(fs.existsSync(dead));
  fs.symlinkSync(target, enable, win ? 'junction' : 'dir');
  const linkedSwitch = clean('--live');
  assert(linkedSwitch.includes(expected), linkedSwitch);
  assert(fs.existsSync(dead));
  fs.unlinkSync(enable);
  put(enable, '');
  const preview = win ? run(process.env.ComSpec, ['/d', '/c', 'call', janitor.replace(/\.ps1$/, '.bat'), '--dry-run'])
    : clean('--dry-run');
  assert(preview.includes(expected), preview);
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
  ].join('\n')], { FIX_LOCK: path.join(locked, task) });
  assert(live.includes('removed claude scratch ' + dead + ' (16 bytes)'), live);
  assert(!fs.existsSync(dead), live);
  assert(live.includes('space freed: 16 bytes'), live);
  for (const [dir, relative] of [[unknownFile, 'handoff.txt'], [badExtension, session + '/tasks/save.zip'],
    [nested, session + '/tasks/extra/file.output'], [badSession, 'other/tasks/run.log']]) {
    assert(live.includes(dir + ' (unproved provenance: ' + relative + ')'), live);
    assert(fs.existsSync(path.join(dir, task)) && fs.existsSync(path.join(dir, relative)));
  }
  for (const [dir, reason] of [[young, 'too new'], [exact, 'too new'], [changed, 'too new'],
    [arbitrary, 'unproved provenance'], [wrongProfile, 'unproved provenance'], [existing, 'worktree still exists'],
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
  // Change bytes after the first digest but preserve size and timestamp. Only the fixture copy is instrumented.
  const raced = scratch('c001');
  const script = fs.readFileSync(janitor, 'utf8');
  const proof = 'Assert-EphemeralInventoryUnchanged $dir $inventory';
  assert.equal(script.split(proof).length, 2);
  const raceJanitor = put(path.join(fixture, 'race.ps1'), script.replaceAll('$PSScriptRoot', '$env:FIX_PC')
    .replace(proof, [
      'if ($dir.FullName -eq $env:FIX_RACE) {',
      '  $path = $inventory.AllFiles[0].FullName',
      "  [IO.File]::WriteAllText($path, 'edit')",
      '  [IO.File]::SetLastWriteTimeUtc($path, $inventory.AllFiles[0].LastWriteTimeUtc)',
      '}',
      proof
    ].join('\n')));
  const race = ps(['-File', raceJanitor, '--live'], { FIX_PC: path.dirname(janitor), FIX_RACE: raced,
    PC_TEST_COMMAND_LINES: env.PC_TEST_COMMAND_LINES + '\nnode "' + locked + '"' });
  assert(race.includes(raced + ' (ephemeral file changed after inventory:'), race);
  assert.equal(fs.readFileSync(path.join(raced, task), 'utf8'), 'edit');
  assert.deepEqual(snapshot(t3), before);
  console.log('PASS janitor_claude_t3_tests: preview default, plain opt-in, retired worktree and task layout proof, safety holds, reclaimed bytes, cap, dry run and read-only T3 inventory');
} finally {
  removeTestDir(fixture);
}
