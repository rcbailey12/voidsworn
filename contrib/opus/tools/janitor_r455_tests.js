'use strict';
// Exercise all three R455 kinds through the real janitor against isolated TEMP and local Git remotes.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { createHash } = require('node:crypto');
const { spawnSync } = require('node:child_process');
const win = process.platform === 'win32';
const shell = win ? 'powershell.exe' : 'pwsh';
if (!win && spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).status !== 0) {
  console.log('SKIP janitor_r455_tests: PowerShell is unavailable');
  process.exit(0);
}
const sqliteArgs = ['--no-warnings', '--experimental-sqlite'];
if (spawnSync(process.execPath, [...sqliteArgs, '-e', "require('node:sqlite')"]).status !== 0) {
  console.log('SKIP janitor_r455_tests: Node SQLite is unavailable');
  process.exit(0);
}
const tools = path.resolve(__dirname, '../../../tools/pc');
const { fixtureGitHub, testNeonDryRun } = require(path.join(tools, 'janitor_neon_tests.js'));
const { testExportCleanup, testVanishedTemp } = require(path.join(tools, 'janitor_export_tests.js'));
const { testRelayTrim, testRelay2Trim, testVanishedPasses } = require(path.join(tools, 'janitor_trim_tests.js'));
const { testRelay2Retention, testRelay2RecoveryCollision, testRelay2UncertainDelete, testRelay2UncertainDeleteReused } = require(path.join(tools, 'janitor_relay2_tests.js'));
// Leave room for Git's temporary Neon index and its .lock under a runner's long TEMP path on Windows.
const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'r455-'));
const profile = path.join(fixture, 'profile');
const root = path.join(profile, 'Downloads', 'voidsworn_test');
const temp = path.join(fixture, 'temp');
const source = path.join(fixture, 'origin.git');
const relay = path.join(fixture, 'relay.git');
// Dec 7 2026: new relays go to voidsworn-relay-2 (relay2.git here, relay2-mirror.git on the PC).
const relay2 = path.join(fixture, 'relay2.git');
const mirror = path.join(root, 'repo-mirror.git');
const t3 = path.join(profile, '.t3');
const workspace = path.join(root, 't3_neon');
const db = path.join(t3, 'userdata', 'statev2.sqlite');
const now = '2026-11-25T09:30:00Z';
const old = '2026-11-23T09:29:00Z';
const recent = '2026-11-25T08:30:00Z';
const sha = '0123456789abcdef';
const env = { ...process.env, USERPROFILE: profile, PC_RUNNER_TEST: '1', PC_TEST_MIRROR: mirror,
  PC_RUN_TEMP: temp, PC_TEST_JANITOR_TEMP_BASE: fixture, PC_RUN_SCRATCH: '', PC_TEST_JANITOR_NOW: now, PC_TEST_COMMAND_LINES: 'fixture',
  PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: root, PC_TEST_SOURCE: source, PC_TEST_RELAY_SOURCE: relay, PC_TEST_RELAY2_SOURCE: relay2, PC_TEST_GIT: '',
  GIT_AUTHOR_NAME: 'Fixture', GIT_AUTHOR_EMAIL: 'f@example.invalid',
  GIT_COMMITTER_NAME: 'Fixture', GIT_COMMITTER_EMAIL: 'f@example.invalid' };
function run(exe, args, input, extra = {}, cwd = fixture) {
  const r = spawnSync(exe, args, { input, cwd, env: { ...env, ...extra }, encoding: 'utf8', timeout: 180000, windowsHide: true });
  assert.equal(r.status, 0, `${exe} ${args.join(' ')}: ${r.error || ''}\n${r.stderr}\n${r.stdout}`);
  return r.stdout.trim();
}
const git = (...args) => run('git', args);
const ps = (file, ...args) => run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(tools, file), ...args]);
function put(file, content) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content);
  return file;
}
function dateTree(file, time) {
  if (fs.statSync(file).isDirectory()) for (const leaf of fs.readdirSync(file)) dateTree(path.join(file, leaf), time);
  fs.utimesSync(file, time, time);
}
function attempt(issue, suffix, shot = 'saved picture') {
  const dir = path.join(root, `opus${issue}`, `out_20261125_032000_${suffix}`);
  put(path.join(dir, 'done.txt'), 'PASS\n');
  put(path.join(dir, 'proof.png'), shot);
  // Keep the attempt younger than a day relative to the synthetic 03:30 run.
  dateTree(dir, new Date(recent));
  return dir;
}
function publish(branch, dir) {
  assert.match(ps('relay_push.ps1', branch, dir, 'results'), /relayed:/);
}
function publishAttachment(t) {
  const stage = path.join(root, 'neon-relay-stage', t.id);
  put(path.join(stage, path.basename(t.attachment)), fs.readFileSync(t.attachment));
  publish(t.branch.replace('/', '-'), stage);
}
function thread(issue, state, finished, pushed = true) {
  const branch = `neon/issue-${issue}`;
  const local = path.join(t3, 'worktrees', 't3_neon', `neon-issue-${issue}-${sha}`);
  git('-C', workspace, 'worktree', 'add', '-qb', branch, local, 'HEAD');
  if (pushed) git('-C', workspace, 'push', '-q', 'origin', branch);
  else {
    put(path.join(local, 'not-on-origin.txt'), 'local work');
    git('-C', local, 'add', '.');
    git('-C', local, 'commit', '-qm', 'local only');
  }
  dateTree(local, new Date(old));
  const id = `12345678-1234-4567-89ab-${String(issue).padStart(12, '0')}`;
  const attachment = put(path.join(t3, 'userdata', 'attachments', id, 'attachment.png'), `thread ${issue} picture`);
  dateTree(path.dirname(attachment), new Date(old));
  const log = put(path.join(t3, 'userdata', 'logs', 'provider', `events.${id}.log`), 'thread log');
  dateTree(log, new Date(old));
  return { local, branch, id, state, finished, attachment, log };
}
try {
  fs.mkdirSync(root, { recursive: true });
  fs.mkdirSync(temp);
  git('init', '-q', '--bare', relay);
  git('init', '-q', '--bare', relay2);
  git('--git-dir', relay2, 'config', 'uploadpack.allowFilter', 'true');
  git('init', '-q', '--bare', source);
  git('init', '-q', '-b', 'main', workspace);
  // Verify restored bytes, independent of the PC's Git line-ending defaults.
  git('-C', workspace, 'config', '--local', 'core.autocrlf', 'false');
  put(path.join(workspace, 'tracked.txt'), 'tracked');
  put(path.join(workspace, '.gitignore'), 'godot/.godot/\ngodot/gen/*\n!godot/gen/job-edit.res\ngodot/assets/ships/*/\n');
  git('-C', workspace, 'add', '.');
  git('-C', workspace, 'commit', '-qm', 'fixture');
  git('-C', workspace, 'remote', 'add', 'origin', source);
  git('--git-dir', source, 'fetch', '-q', '--no-tags', workspace, 'refs/heads/main:refs/heads/main');
  git('--git-dir', source, 'symbolic-ref', 'HEAD', 'refs/heads/main');
  git('clone', '-q', '--mirror', source, mirror);
  const github = fixtureGitHub(fixture, put);
  env.PC_TEST_GH = github.exe;
  const janitorArgs = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(tools, 'janitor.ps1')];
  const testNeon = () => testNeonDryRun({ git, workspace, t3, source, relay2, fixture, temp, tools, run, old, put, dateTree, seedThreads, github,
    simulate: (processLines, probe) => run(shell, [...janitorArgs.slice(0, -1), put(path.join(fixture, 'neon-preview.ps1'), probe)],
      undefined, { PC_TEST_COMMAND_LINES: processLines, R455_TOOLS: tools }, fixture) });
  const testExports = () => {
    testExportCleanup({ root, put, dateTree, run, shell, tools, fixture, now, env });
    testVanishedTemp({ run, shell, tools, temp });
  };
  if (process.argv.includes('--neon-only')) {
    testNeon();
    return;
  }
  if (process.argv.includes('--export-only')) {
    testExports();
    return;
  }
  // Issue 3192 / 3397: relay-1 and relay-2 mirror trims, relay-2 retention + recovery expiry, and vanished folders.
  const testTrim = () => {
    testRelayTrim({ root, relay, put, run, shell, tools, fixture, publish });
    testRelay2Trim({ root, relay, relay2, put, run, shell, tools, fixture });
    testRelay2Retention({ root, relay2, put, run, shell, tools, fixture });
    testRelay2RecoveryCollision({ put, run, shell, tools, fixture });
    testRelay2UncertainDelete({ put, run, shell, tools, fixture });
    testRelay2UncertainDeleteReused({ put, run, shell, tools, fixture });
    testVanishedPasses({ root, put, run, shell, tools, fixture, temp });
  };
  if (process.argv.includes('--trim-only')) {
    testTrim();
    return;
  }

  const saved = attempt(455, 1);
  put(path.join(saved, 'out_scene', 'shader_cache', 'generated.bin'), Buffer.alloc(4096));
  publish('opus455', saved);
  const big = attempt(455, 2);
  put(path.join(big, 'out_scene', 'large.png'), Buffer.alloc(11 * 1024 * 1024));
  publish('opus455', big);
  const changed = attempt(456, 1);
  publish('opus456', changed);
  put(path.join(changed, 'proof.png'), 'new local bytes');
  const activeJob = attempt(457, 1);
  publish('opus457', activeJob);
  const keptJob = attempt(458, 1);
  publish('opus458', keptJob);
  const wholeJob = path.join(root, 'opus460');
  put(path.join(wholeJob, 'done.txt'), 'PASS\n');
  put(path.join(wholeJob, 'out', 'picture.png'), 'finished job picture');
  publish('opus460', wholeJob);
  const staleWholeJob = path.join(root, 'opus464');
  put(path.join(staleWholeJob, 'done.txt'), 'PASS\n');
  put(path.join(staleWholeJob, 'out', 'picture.png'), 'only on the stale relay tip');
  publish('opus464', staleWholeJob);
  git('--git-dir', relay2, 'update-ref', '-d', 'refs/heads/pc-out-opus464');
  function legacyJob(issue) {
    const dir = path.join(root, `opus${issue}`);
    put(path.join(dir, 'done.txt'), 'PASS\n');
    const picture = put(path.join(dir, 'out', 'picture.png'), `legacy picture ${issue}`);
    const entries = [path.join(dir, 'done.txt'), picture].map((file, i) =>
      `100644 blob ${git('--git-dir', source, 'hash-object', '-w', '--no-filters', file)}\tf${i}`).join('\n') + '\n';
    const tree = run('git', ['--git-dir', source, 'mktree'], entries);
    const commit = git('--git-dir', source, 'commit-tree', tree, '-m', 'legacy proof');
    const ref = `refs/heads/board/pc-out-opus${issue}`;
    git('--git-dir', source, 'update-ref', ref, commit);
    git('--git-dir', mirror, 'fetch', '-q', 'origin', `+${ref}:${ref}`);
    return { dir, ref, commit, picture };
  }
  const liveLegacy = legacyJob(465);
  const staleLegacy = legacyJob(466);
  const movedLegacy = legacyJob(467);
  const changedLegacy = legacyJob(472);
  put(changedLegacy.picture, 'legacy picture 473');
  git('--git-dir', source, 'update-ref', '-d', staleLegacy.ref);
  git('--git-dir', source, 'update-ref', movedLegacy.ref, liveLegacy.commit);
  const takes = attempt(461, 1);
  put(path.join(takes, 'out_audio', 'manifest.jsonl'), '{}\n');
  put(path.join(takes, 'out_audio', 'receipts.jsonl'), '{}\n');
  put(path.join(takes, 'out_audio', 'take_01.mp3'), 'paid take');
  publish('opus461', takes);
  const codexOut = path.join(root, 'board_f', 'issue-2144');
  const codexShots = path.join(codexOut, 'shots');
  put(path.join(codexShots, 'review.png'), 'Codex review picture');
  const runnerStatus = put(path.join(codexOut, 'status.json'), JSON.stringify({
    status: 'checked_push', finished: recent, scratch: { path: path.join(temp, 'missing') }
  }));
  publish('codex-board_f-2144', codexShots);
  const bench = path.join(root, 'look_bench', 'runs', '01234567');
  put(path.join(bench, 'DONE.txt'), '01234567\n');
  put(path.join(bench, 'capture.png'), 'bench picture');
  publish('look-bench-runs', bench);

  const sceneFiles = ['assets/ships/proof/proof.scn', 'gen/proof.res'];
  function heldSlot(n, edited) {
    const slot = path.join(root, 'slots', `slot_gpu_${n}`);
    const repo = path.join(slot, 'repo');
    fs.mkdirSync(slot, { recursive: true });
    git('clone', '-q', mirror, repo);
    const use = attempt(468, n);
    const ship = 'assets/ships/proof/proof.glb';
    const shipSource = path.join(root, 'build', 'godot');
    const record = [ship, ship + '.uid', ship + '.import', ...sceneFiles].map((rel, i) => {
      const bytes = Buffer.alloc(4096, 23 + i);
      put(path.join(shipSource, rel), bytes);
      const dest = put(path.join(repo, 'godot', rel), bytes);
      if (edited && sceneFiles.includes(rel)) put(dest, Buffer.alloc(bytes.length, 42));
      return `${createHash('sha256').update(bytes).digest('hex')} ${bytes.length} godot/${rel}\n`;
    }).join('');
    // Old held slots have the issue 1497 receipt in the attempt, but no receipt in the slot itself.
    put(path.join(use, 'new_ships_copied.txt'), record);
    put(path.join(slot, 'last_use.txt'), `attempt ${use}\nname new\n`);
    return put(path.join(slot, 'hold.txt'), `the last job's leftovers in ${repo} could not be saved (over the cap); the slot is kept as it is\nlast use: ${use} new\nThe Board removes this file once it has looked.\n`);
  }
  const safeHold = heldSlot(1, false);
  const editedHold = heldSlot(2, true);
  put(path.join(root, 'build', 'godot', 'assets', 'ships', 'proof', 'proof.glb'), 'shared build changed');

  const eligible = thread(455, 'completed', old);
  publishAttachment(eligible);
  const busy = thread(456, 'running', recent);
  const fresh = thread(457, 'completed', recent);
  const unpushed = thread(458, 'completed', old, false);
  const dirty = thread(459, 'completed', old);
  put(path.join(dirty.local, 'untracked.txt'), 'keep');
  const notRelayed = thread(460, 'completed', old);
  const changedAttachment = thread(461, 'completed', old);
  publishAttachment(changedAttachment);
  put(changedAttachment.attachment, 'different local picture');
  dateTree(path.dirname(changedAttachment.attachment), new Date(old));
  const partialAttachment = thread(462, 'completed', old);
  publishAttachment(partialAttachment);
  const extraPicture = put(path.join(path.dirname(partialAttachment.attachment), 'nested', 'extra.png'), 'local only');
  dateTree(path.dirname(partialAttachment.attachment), new Date(old));
  const staleAttachment = thread(463, 'completed', old);
  publishAttachment(staleAttachment);
  git('--git-dir', relay2, 'update-ref', '-d', 'refs/heads/pc-out-neon-issue-463');
  git('--git-dir', path.join(root, 'relay2-mirror.git'), 'rev-parse', '--verify', 'refs/heads/pc-out-neon-issue-463');
  const threads = [eligible, busy, fresh, unpushed, dirty, notRelayed, changedAttachment, partialAttachment, staleAttachment];
  const settings = put(path.join(t3, 'userdata', 'settings.json'), 'settings stay');
  const signIn = put(path.join(t3, 'userdata', 'secrets', 'fixture'), 'sign-in stays');
  function seedThreads(threads) {
    fs.mkdirSync(path.dirname(db), { recursive: true });
    run(process.execPath, [...sqliteArgs, '-e', `
    const { DatabaseSync } = require('node:sqlite');
    const fs = require('node:fs');
    const d = new DatabaseSync(process.argv[1]);
    const f = JSON.parse(fs.readFileSync(0, 'utf8'));
    d.exec(\`
      CREATE TABLE IF NOT EXISTS projection_projects (project_id TEXT PRIMARY KEY, workspace_root TEXT);
      CREATE TABLE IF NOT EXISTS orchestration_v2_projection_threads (thread_id TEXT, project_id TEXT, payload_json TEXT, archived_at TEXT, deleted_at TEXT, updated_at TEXT);
      CREATE TABLE IF NOT EXISTS orchestration_v2_projection_runs (thread_id TEXT, status TEXT, completed_at TEXT);
      CREATE TABLE IF NOT EXISTS orchestration_v2_projection_provider_turns (thread_id TEXT, status TEXT, completed_at TEXT);
      CREATE TABLE IF NOT EXISTS orchestration_v2_projection_provider_threads (thread_id TEXT, status TEXT);
      CREATE TABLE IF NOT EXISTS orchestration_v2_thread_launch_workflows (thread_id TEXT, status TEXT);
      CREATE TABLE IF NOT EXISTS projection_thread_sessions (thread_id TEXT, status TEXT, active_turn_id TEXT);
    \`);
    d.prepare("INSERT OR IGNORE INTO projection_projects VALUES ('neon', ?)").run(f.workspace);
    for (const t of f.threads) {
      d.prepare("INSERT INTO orchestration_v2_projection_threads VALUES (?,'neon',?,?,NULL,?)").run(t.id,
        JSON.stringify({ worktreePath: t.local, branch: t.branch }), t.finished, t.finished);
      d.prepare("INSERT INTO orchestration_v2_projection_runs VALUES (?,?,?)").run(t.id, t.state,
        t.state === 'running' ? null : t.finished);
    }
    d.close();
    `, db], JSON.stringify({ workspace, threads }));
  }
  seedThreads(threads);

  const scratch = path.join(temp, 'voidsworn-run-2144-' + 'c'.repeat(32));
  put(path.join(scratch, '.voidsworn-run-owner'), 'a'.repeat(32));
  put(path.join(scratch, 'nested', 'run.bin'), Buffer.alloc(4096));
  dateTree(scratch, new Date(old));
  put(path.join(root, 'janitor_keep.txt'), keptJob + '\n');
  const active = { PC_TEST_COMMAND_LINES: `code "${path.dirname(activeJob)}"\ncmd.exe /c "${path.join(workspace, 'tools', 'pc', 'jobs', 'look_bench.bat')}"\nT3 Code (Beta).exe C:/fixture/t3code/server.asar/app\nagent "${eligible.local}"` };
  let log = run(shell, [...janitorArgs, '--low-space'], undefined, active);
  assert(log.split(/\r?\n/).some(line => line.startsWith(`Neon kept: ${eligible.local}`) &&
    line.includes('a running process names this folder')), log);
  for (const removed of [saved, scratch, codexShots, wholeJob, safeHold, liveLegacy.dir]) assert(!fs.existsSync(removed), `expected low-space removal ${removed}\n${log}`);
  for (const kept of [bench, big, changed, activeJob, keptJob, takes, eligible.local, staleWholeJob, staleLegacy.picture, movedLegacy.picture, changedLegacy.picture, editedHold]) {
    assert(fs.existsSync(kept), `expected low-space keep ${kept}\n${log}`);
  }
  assert.match(log, /GPU slot hold released: slot_gpu_1/);
  assert.match(log, /GPU slot hold kept: slot_gpu_2 .*2 leftover\(s\) not proven by the write ledger/);
  for (const rel of sceneFiles) assert.deepEqual(fs.readFileSync(path.join(path.dirname(editedHold), 'repo', 'godot', rel)), Buffer.alloc(4096, 42));
  assert.match(log, /ElevenLabs take folder is kept/);

  const resetAttempt = attempt(469, 1);
  const nextAttempt = attempt(469, 2);
  const slotHead = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(tools, 'jobs/opus_job_head.ps1')];
  const pin = git('--git-dir', mirror, 'rev-parse', 'HEAD');
  const slotEnv = { PC_TEST_SLOT_OWNER_PID: String(process.pid), OJ_SLOT_WAIT_MINUTES: '0' };
  try {
    const checkout = run(shell, [...slotHead, 'slot', resetAttempt, 'new', pin], undefined, slotEnv);
    assert.match(checkout, /slot slot_gpu_1 taken/);
    const slotRepo = path.join(path.dirname(safeHold), 'repo');
    const slotGodot = path.join(slotRepo, 'godot');
    assert(!fs.existsSync(path.join(slotGodot, 'assets', 'ships', 'proof')), 'the next reset clears the old copied hull');
    assert(!fs.existsSync(path.join(slotGodot, 'gen', 'proof.res')), 'the next reset clears generated resources');

    const shipSource = path.join(root, 'build', 'godot');
    const newGlb = path.join('assets', 'ships', 'next', 'next.glb');
    put(path.join(shipSource, newGlb), Buffer.alloc(4096, 54));
    const rel = newGlb.split(path.sep).join('/');
    const slotWrite = (...args) => run(shell, [...slotHead, 'slotwrite', resetAttempt, ...args], undefined, slotEnv);
    const out = path.join(resetAttempt, 'out_new');
    slotWrite('begin', 'fixture-copy', 'godot/' + rel);
    const installed = put(path.join(slotGodot, newGlb), fs.readFileSync(path.join(shipSource, newGlb)));
    slotWrite('end', 'fixture-copy');
    put(path.join(out, newGlb), fs.readFileSync(installed));
    slotWrite('saved', 'fixture-copy', out, '-Evidence', 'godot/' + rel + '=' + rel);
    const ledger = JSON.parse(fs.readFileSync(path.join(path.dirname(slotRepo), 'write_ledger.json'), 'utf8'));
    assert.match(ledger.clean, /^[0-9a-f]{64}$/);
    assert.equal(ledger.receipts[0].writer, 'fixture-copy');
    put(path.join(shipSource, newGlb), 'repainted after the install');
    // The ignored scene has new bytes. The untracked resource matches a tracked file at another path only.
    const unproved = { 'job-edit.scn': 'unique scene', 'job-edit.res': 'tracked', 'empty-marker': '' };
    for (const [name, bytes] of Object.entries(unproved)) put(path.join(slotGodot, 'gen', name), bytes);
    // The verified ship copy must not be counted. The three loose files together fit the exact byte cap.
    const cap = Object.values(unproved).reduce((sum, bytes) => sum + Buffer.byteLength(bytes), 0);
    const preRelay = run(shell, [...slotHead, 'slotrelease', resetAttempt, 'relay'], undefined,
      { ...slotEnv, PC_TEST_LEFTOVER_CAP: String(cap) });
    assert.match(preRelay, /saved 0 changed and 3 new file/);
    const leftovers = path.join(out, 'slot_leftovers', 'files', 'godot');
    for (const [name, bytes] of Object.entries(unproved)) assert.equal(fs.readFileSync(path.join(leftovers, 'gen', name), 'utf8'), bytes);
    const reset = run(shell, [...slotHead, 'slot', nextAttempt, 'next', pin], undefined,
      { ...slotEnv, PC_TEST_LEFTOVER_CAP: String(cap) });
    assert.match(reset, /slot repo reused/);
    assert.match(reset, /slot work already saved before relay/);
    assert(!fs.existsSync(installed), 'the saved ledger proves the old copy after the source changes');
    assert(!fs.existsSync(path.join(leftovers, newGlb)), 'the verified output is not saved again');
    for (const [name, bytes] of Object.entries(unproved)) {
      assert(!fs.existsSync(path.join(slotGodot, 'gen', name)), 'the slot is reusable once its unproved file is saved');
      assert.equal(fs.readFileSync(path.join(leftovers, 'gen', name), 'utf8'), bytes, reset);
    }
    console.log('PASS slot leftovers saved before relay and not rewritten on the next slot reset');
  } finally {
    if (fs.existsSync(path.join(nextAttempt, 'slot.txt'))) run(shell, [...slotHead, 'slotrelease', nextAttempt]);
    if (fs.existsSync(path.join(resetAttempt, 'slot.txt'))) run(shell, [...slotHead, 'slotrelease', resetAttempt]);
  }

  // Stop all three companion scans at a real entry, then check that all cursors survived upkeep.
  const cappedOut = path.join(root, 'board_f', 'issue-2145');
  put(path.join(cappedOut, 'shots', 'local.png'), 'untouched capped fixture');
  put(path.join(cappedOut, 'status.json'), JSON.stringify({
    status: 'checked_push', finished: old, scratch: { path: path.join(temp, 'missing-capped') },
  }));
  const resume = path.join(root, 'janitor_resume.txt');
  // A previous interruption already left a file. Windows PowerShell must replace it, not fail before upkeep.
  put(resume, ['neon ' + eligible.local, 'bench ' + bench, 'shots ' + cappedOut].join('\n') + '\n');
  const capTime = '2026-11-24T09:30:00Z';
  const stable = dir => git('--git-dir', dir, 'show-ref');
  const relayMirror = path.join(root, 'relay2-mirror.git');
  const mirrorRefs = stable(mirror);
  const relayRefs = stable(relayMirror);
  const capped = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', [
    '$locks = @($env:R455_CODE_MIRROR, $env:R455_RELAY_MIRROR) | ForEach-Object { [IO.File]::Open("$_"+".lock", "OpenOrCreate", "ReadWrite", "None") }',
    'try { & $env:R455_JANITOR --nightly; exit $LASTEXITCODE } finally { foreach ($lock in $locks) { $lock.Dispose() } }',
  ].join('; ')], undefined, {
    PC_JANITOR_CAP_SECONDS: '0', PC_TEST_JANITOR_NOW: capTime,
    R455_CODE_MIRROR: mirror, R455_RELAY_MIRROR: relayMirror, R455_JANITOR: path.join(tools, 'janitor.ps1'),
  });
  const cursors = fs.readFileSync(resume, 'utf8');
  for (const phase of ['neon', 'bench', 'shots']) {
    assert.match(cursors, new RegExp('^' + phase + ' .+', 'm'), capped);
    assert(capped.indexOf('time cap: stopped the ' + phase) < capped.indexOf('nightly git gc skipped'), capped);
  }
  assert.equal((capped.match(/nightly git gc skipped.*stayed locked/g) || []).length, 2, capped);
  assert.equal(stable(mirror), mirrorRefs);
  assert.equal(stable(relayMirror), relayRefs);

  log = run(shell, [...janitorArgs, '--nightly']);
  // Issue 3076: a day-idle worktree with unpushed work goes too, after its patches are saved. The dirty one was just
  // written (its untracked file has the real time), so it stays.
  for (const removed of [bench, path.dirname(eligible.attachment), ...[eligible, notRelayed, changedAttachment, partialAttachment, staleAttachment,
    unpushed].map(t => t.local)]) assert(!fs.existsSync(removed), `expected nightly removal ${removed}\n${log}`);
  const savedNeon = fs.readdirSync(path.join(root, 'board', 'saved_neon_patches'));
  assert(savedNeon.some(f => f.startsWith(path.basename(unpushed.local) + '-')), `work saved for ${unpushed.local}\n${log}`);
  assert.match(log, /neon-issue-459-[0-9a-f]+ \(worktree files changed in the last 3 hours\)/);
  for (const kept of [busy.local, fresh.local, dirty.local, settings, signIn, db, workspace, mirror, runnerStatus,
    notRelayed.attachment, changedAttachment.attachment, partialAttachment.attachment, extraPicture, staleAttachment.attachment]) {
    assert(fs.existsSync(kept), `expected nightly keep ${kept}\n${log}`);
  }
  for (const t of threads) assert.equal(fs.readFileSync(t.log, 'utf8'), 'thread log', `unproved provider log stays for ${t.id}`);
  assert.match(log, /Neon thread data kept: attachments\/.*no matching relay branch/);
  assert.match(log, /Neon thread data kept: attachments\/.*result differs on the relay/);
  assert.match(log, /Neon thread data kept: attachments\/.*unproven result stays local/);
  assert.match(log, /Neon thread data kept: attachments\/.*origin does not confirm this relay tip/);

  // Call the real cleanup path, injecting a filesystem or process change precisely after its relay proof.
  const raceGuard = path.join(root, 'race-fixture');
  const raceResult = path.join(raceGuard, 'result');
  put(path.join(raceResult, 'done.txt'), 'PASS\n');
  put(path.join(raceResult, 'proof.png'), 'race picture');
  publish('race-fixture', raceResult);
  const raceHelper = path.join(root, 'opus470');
  put(path.join(raceHelper, 'done.txt'), 'PASS\n');
  put(path.join(raceHelper, 'out', 'proof.png'), 'helper race picture');
  publish('opus470', raceHelper);
  const harness = put(path.join(fixture, 'relay-races.ps1'), `
$source = [IO.File]::ReadAllText((Join-Path $env:R455_TOOLS 'janitor.ps1'))
$definitions = $source.Substring(0, $source.IndexOf("\`n" + '$trigger = $args[0]')).Replace('$PSScriptRoot', '$env:R455_TOOLS')
. ([scriptblock]::Create($definitions))
$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
$trigger = '--low-space'
$guard = Get-Item -LiteralPath (Join-Path $root 'race-fixture')
$dir = Get-Item -LiteralPath (Join-Path $guard.FullName 'result')
$relayMirror = Join-Path $root 'relay2-mirror.git'
$script:commandLines = Get-CommandLines
$originalProof = (Get-Command Assert-DirectRelayProof -CommandType Function).ScriptBlock
function Assert-DirectRelayProof($dir, $branch, $relayMirror, $dryRun) {
  & $originalProof $dir $branch $relayMirror $dryRun
  if ($script:race -eq 'entry') {
    $stamp = $dir.LastWriteTimeUtc
    $added = Join-Path $dir.FullName 'unproved-empty.png'
    [IO.File]::WriteAllBytes($added, [byte[]]@())
    [IO.File]::SetLastWriteTimeUtc($added, $stamp.AddDays(-1))
    [IO.Directory]::SetLastWriteTimeUtc($dir.FullName, $stamp)
  } elseif ($script:race -eq 'process') { $env:PC_TEST_COMMAND_LINES = $dir.FullName }
}
$script:race = 'entry'
Clear-DirectRelayResult $dir $guard 'race-fixture' '\\APASS\\z' '' $false @() $env:PC_RUN_TEMP
[IO.File]::Delete((Join-Path $dir.FullName 'unproved-empty.png'))
$script:race = 'process'
Clear-DirectRelayResult $dir $guard 'race-fixture' '\\APASS\\z' '' $false @() $env:PC_RUN_TEMP
$env:PC_TEST_COMMAND_LINES = 'fixture'; $script:race = ''
# Warm the dry cache, then delete the ref on origin without touching the mirror.
$null = Get-DirectRelayTree 'race-fixture' 'result' $relayMirror $true
$gitExe = (Get-Command git -CommandType Application | Select-Object -First 1).Source
& $gitExe --git-dir $env:PC_TEST_RELAY2_SOURCE update-ref -d refs/heads/pc-out-race-fixture
if ($LASTEXITCODE -ne 0) { throw 'could not remove fixture ref' }
Clear-DirectRelayResult $dir $guard 'race-fixture' '\\APASS\\z' '' $false @() $env:PC_RUN_TEMP

$helper = Get-Item -LiteralPath (Join-Path $root 'opus470')
$mirror = Join-Path $root 'repo-mirror.git'
$originalHelperProof = (Get-Command Test-RelayedResults -CommandType Function).ScriptBlock
function Test-RelayedResults($dir, $mirror, $finishedHelper, $dryRun) {
  & $originalHelperProof $dir $mirror $finishedHelper $dryRun
  $out = Get-Item -LiteralPath (Join-Path $dir.FullName 'out')
  $stamp = $out.LastWriteTimeUtc
  $added = Join-Path $out.FullName 'unproved-empty.png'
  [IO.File]::WriteAllBytes($added, [byte[]]@())
  [IO.File]::SetLastWriteTimeUtc($added, $stamp.AddDays(-1))
  [IO.Directory]::SetLastWriteTimeUtc($out.FullName, $stamp)
}
Clear-ScratchFolder $helper '' 'fixture' 24 $env:PC_RUN_TEMP ([DateTime]::UtcNow) $false @() -Helper -Mirror $mirror
`);
  const races = run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', harness], undefined, { R455_TOOLS: tools });
  assert.match(races, /relayed results kept: .*results changed during relay proof/);
  assert.match(races, /relayed results kept: .*a running process names this folder/);
  assert.match(races, /relayed results kept: .*origin does not confirm this relay tip/);
  assert(fs.existsSync(path.join(raceResult, 'proof.png')), races);
  assert.match(races, /kept .*opus470 .*results changed during relay proof/);
  assert(fs.existsSync(path.join(raceHelper, 'out', 'unproved-empty.png')), races);

  const totals = fs.readFileSync(path.join(root, 'board1119', 'janitor_log.txt'), 'utf8');
  for (const kind of ['relayed jobs and pictures', 'Neon T3', 'Codex sandbox']) {
    assert.match(totals, new RegExp(`cleanup freed - ${kind} - .+ GB \\([1-9][0-9]* bytes\\)`));
  }
  assert.match(totals, /--low-space/);
  assert.match(totals, /--nightly/);
  testNeon();
  testExports();
  testTrim();
  console.log('PASS janitor_r455_tests: schedules, fresh relays, entry/process races, Neon attachment proof and log retention, scratch, slots, legacy origin proof, resume cursors, busy mirrors and per-kind totals');
} finally {
  // Only the isolated fixture from mkdtemp. Windows Git worktree roots here are plain directories.
  assert.equal(path.dirname(fixture), os.tmpdir());
  fs.rmSync(fixture, { recursive: true, force: true, maxRetries: 3 });
}
