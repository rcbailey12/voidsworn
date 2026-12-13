'use strict';
// Issue 1657: tools/pc/relay_push.ps1 sends one attempt's results to the relay repo (a local bare stand-in here) on branch
// pc-out-<job> under <attempt folder name>/: result folders and top text files, files over 10 MB listed in
// skipped_over_10MB.txt in the form opus_job_head.ps1 proves, a resend replaces the folder, dry sends nothing, and a folder
// outside voidsworn_test is refused. Uses Windows PowerShell 5.1 locally and pwsh in Linux CI.
// Dec 7 2026: relays go to voidsworn-relay-2 (PC_TEST_RELAY2_SOURCE here); relay/ receipts still prove against the old
// voidsworn-relay (PC_TEST_RELAY_SOURCE, oldRelay here), and an old relay/ init guess moves to relay2/ once it lands there.
const assert = require('assert');
const fs = require('fs'), os = require('os'), path = require('path');
const { spawnSync } = require('child_process');
const ROOT = path.resolve(__dirname, '../..', '..');
const shell = (process.platform === 'win32' ? ['powershell.exe'] : ['pwsh']).find(s => !spawnSync(s, ['-NoProfile', '-Command', 'exit 0']).error);
if (!shell) { console.log('SKIP relay_push fixtures: PowerShell is unavailable'); process.exit(0); }
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'relay-push-'));
const profile = path.join(tmp, 'profile'), vt = path.join(profile, 'Downloads', 'voidsworn_test');
const relaySource = path.join(tmp, 'relay2.git');
const oldRelay = path.join(tmp, 'relay.git');
const env = { ...process.env, PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: vt, PC_TEST_RELAY_SOURCE: oldRelay, PC_TEST_RELAY2_SOURCE: relaySource };
const write = (f, t) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, t); };
const git = (args) => { const r = spawnSync('git', args, { encoding: 'utf8' }); assert.equal(r.status, 0, `git ${args.join(' ')}: ${r.stderr}`); return r.stdout.trim(); };
const runScript = (script, ...args) => {
  const r = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(ROOT, 'tools', 'pc', script), ...args], { env, encoding: 'utf8', timeout: 120000 });
  if (r.error) throw r.error;
  return { status: r.status, out: `${r.stdout}\n${r.stderr}` };
};
const run = (...args) => runScript('relay_push.ps1', ...args);
try {
  git(['init', '-q', '--bare', relaySource]);
  git(['init', '-q', '--bare', oldRelay]);
  require(path.join(ROOT, 'tools', 'pc', 'relay2_push_tests.js')).testStagedRelay({
    assert, fs, path, vt, write, git, relaySource, runScript, env
  });
  const timingName = 'timing-' + 'a'.repeat(32);
  const timing = path.join(vt, 'board_c', 'issue-2792', timingName);
  write(path.join(timing, 'timing.jsonl'), '{"seconds":2}\n');
  write(path.join(timing, 'status.json'), 'this is not a timing row');
  write(path.join(timing, 'out', 'log.txt'), 'never upload raw runner logs');
  const timingResult = run('board_logs', timing, 'timing');
  assert.equal(timingResult.status, 0, timingResult.out);
  const timingRef = 'refs/heads/pc-out-board_logs';
  assert.equal(git(['--git-dir', relaySource, 'ls-tree', '-r', '--name-only', timingRef]), `${timingName}/timing.jsonl`);
  assert.equal(git(['--git-dir', relaySource, 'show', `${timingRef}:${timingName}/timing.jsonl`]), '{"seconds":2}');
  console.log('PASS: board timing relays only the timing file');
  const at = path.join(vt, 'opus1657', 'out_20261122_140000_1');
  write(path.join(at, 'status.txt'), 'status\n');
  write(path.join(at, 'done.txt'), 'PASS\r\n');
  write(path.join(at, 'out_new', 'shot.png'), 'png bytes');
  write(path.join(at, 'out_new', 'deep', 'clip.mp4'), 'mp4 bytes');
  write(path.join(at, 'new', 'godot', 'project.godot'), 'a checkout never goes\n');
  write(path.join(at, 'out_new', 'big.bin'), Buffer.alloc(11 * 1024 * 1024, 1));
  let r = run('opus1657', at, 'dry');
  assert.equal(r.status, 0, r.out);
  assert(/would send out_20261122_140000_1\/out_new\/shot\.png/.test(r.out) && /dry run: nothing sent/.test(r.out), 'dry lists: ' + r.out);
  assert.deepEqual(git(['--git-dir', relaySource, 'for-each-ref', '--format=%(refname)']).split('\n'), ['refs/heads/pc-out-3309', timingRef], 'dry sends nothing');
  r = run('opus1657', at);
  assert.equal(r.status, 0, r.out);
  const ls = git(['--git-dir', relaySource, 'ls-tree', '-r', '--name-only', 'refs/heads/pc-out-opus1657']).split('\n').sort();
  assert.deepEqual(ls, ['out_20261122_140000_1/done.txt', 'out_20261122_140000_1/out_new/deep/clip.mp4', 'out_20261122_140000_1/out_new/shot.png',
    'out_20261122_140000_1/skipped_over_10MB.txt', 'out_20261122_140000_1/status.txt'], 'tree: ' + ls.join(', ') + '\nrelay_push said: ' + r.out + '\nbranch log: ' + git(['--git-dir', relaySource, 'log', '--format=%H %s', '-3', 'refs/heads/pc-out-opus1657']) + '\nshell: ' + shell);
  const skipped = git(['--git-dir', relaySource, 'show', 'refs/heads/pc-out-opus1657:out_20261122_140000_1/skipped_over_10MB.txt']);
  assert(/^out_new[\\/]big\.bin 11\.0 MB$/.test(skipped.trim()) && skipped.includes('out_new\\big.bin'), 'skip list in the proof form: ' + skipped);
  assert.equal(git(['--git-dir', relaySource, 'show', 'refs/heads/pc-out-opus1657:out_20261122_140000_1/out_new/shot.png']), 'png bytes');
  assert(/receipt place: relay2\/pc-out-opus1657 out_20261122_140000_1/.test(r.out) && /picture link: https:\/\/github\.com\/rcbailey12\/voidsworn-relay-2\/blob\/[0-9a-f]{40}\/out_20261122_140000_1\/out_new\/shot\.png/.test(r.out), 'links: ' + r.out);
  // a second attempt adds to the branch; a resend of the first replaces its folder whole
  const at2 = path.join(vt, 'opus1657', 'out_20261122_150000_2');
  write(path.join(at2, 'out_new', 'shot.png'), 'second');
  assert.equal(run('opus1657', at2).status, 0);
  fs.rmSync(path.join(at, 'out_new', 'deep'), { recursive: true });
  assert.equal(run('opus1657', at).status, 0);
  const ls2 = git(['--git-dir', relaySource, 'ls-tree', '-r', '--name-only', 'refs/heads/pc-out-opus1657']);
  assert(ls2.includes('out_20261122_150000_2/out_new/shot.png') && !ls2.includes('deep/clip.mp4'), 'resend replaces, other attempts stay: ' + ls2);

  // Issue 1977: ship_job has a child named out, and a result folder can itself be the attempt.
  for (const [job, attemptName, resultFolder] of [
    ['ship1977', 'ship1977', 'out'],
    ['helper1977', 'out_run5', ''],
    ['direct1977', 'out', ''],
  ]) {
    const attempt = path.join(vt, job, attemptName);
    const results = path.join(attempt, resultFolder);
    const prefix = resultFolder ? `${attemptName}/${resultFolder}` : attemptName;
    write(path.join(attempt, 'status.txt'), 'PASS');
    write(path.join(results, 'shots', 'shot.png'), 'png bytes');
    write(path.join(results, 'recipe', 'step.json'), 'recipe result');
    if (resultFolder) {
      // A checkout, a linked worktree, a Godot project, and saved checkout work all stay local.
      write(path.join(results, 'repo', '.git', 'HEAD'), 'ref: refs/heads/main\n');
      write(path.join(results, 'repo', 'local.txt'), 'private checkout file');
      write(path.join(results, 'worktree', '.git'), 'gitdir: elsewhere\n');
      write(path.join(results, 'worktree', 'local.txt'), 'private worktree file');
      write(path.join(results, 'game', 'project.godot'), 'Godot project');
      write(path.join(results, 'game', 'local.txt'), 'private project file');
      write(path.join(results, 'checkout_leftovers', 'local.txt'), 'saved checkout work');
      const refs = git(['--git-dir', relaySource, 'for-each-ref']);
      r = run(job, attempt, 'dry');
      assert.equal(r.status, 0, r.out);
      assert(r.out.includes(`would send ${prefix}/shots/shot.png`), r.out);
      assert(!r.out.includes('local.txt'), r.out);
      assert.equal(git(['--git-dir', relaySource, 'for-each-ref']), refs, 'dry sends nothing');
    }
    r = run(job, attempt);
    assert.equal(r.status, 0, r.out);
    const ref = `refs/heads/pc-out-${job}`;
    const paths = git(['--git-dir', relaySource, 'ls-tree', '-r', '--name-only', ref]).split('\n').sort();
    assert.deepEqual(paths, [`${attemptName}/status.txt`, `${prefix}/shots/shot.png`, `${prefix}/recipe/step.json`].sort(), r.out);
    assert.equal(git(['--git-dir', relaySource, 'show', `${ref}:${prefix}/shots/shot.png`]), 'png bytes');
  }
  console.log('PASS: child out and direct out/out_* attempts relay pictures, checkout files stay local');

  // Issue 3155 (Neon on PR 3142): FINAL2851's relay of <job>\pc-out skipped its match and publish folders
  const pcout = path.join(vt, 'final3155', 'pc-out');
  write(path.join(pcout, 'result.txt'), 'all done PASS');
  write(path.join(pcout, 'match', 'match_c26.png'), 'match sheet');
  write(path.join(pcout, 'publish', 'result.txt'), 'publish PASS');
  write(path.join(pcout, 'publish', 'manifest_row.json'), '{}');
  r = run('final3155', pcout);
  assert.equal(r.status, 0, r.out);
  assert.deepEqual(git(['--git-dir', relaySource, 'ls-tree', '-r', '--name-only', 'refs/heads/pc-out-final3155']).split('\n').sort(),
    ['pc-out/match/match_c26.png', 'pc-out/publish/manifest_row.json', 'pc-out/publish/result.txt', 'pc-out/result.txt'], r.out);
  console.log('PASS: a job pc-out folder relays its match and publish subfolders');

  // Artoo on PR 1672: pushes go in bounded batches (here 20 bytes, so one file each); a batch refused midway leaves an
  // incomplete tree that proves nothing, and a rerun sends the attempt whole
  const at5 = path.join(vt, 'opus1657b', 'out_20261122_180000_5');
  for (const n of ['a', 'b', 'c', 'd']) write(path.join(at5, 'out_new', n + '.txt'), n.repeat(15));
  const benv = { ...env, PC_TEST_RELAY_BATCH_BYTES: '20' };
  const runB = (...a) => { const x = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(ROOT, 'tools', 'pc', 'relay_push.ps1'), ...a], { env: benv, encoding: 'utf8', timeout: 120000 }); return { status: x.status, out: `${x.stdout}\n${x.stderr}` }; };
  const hook = path.join(relaySource, 'hooks', 'pre-receive');
  fs.writeFileSync(hook, '#!/bin/sh\nwhile read o n r; do git log -1 --format=%s "$n" | grep -q "part 3 of" && { echo refused part 3 >&2; exit 1; }; done\nexit 0\n');
  fs.chmodSync(hook, 0o755);
  r = runB('opus1657b', at5);
  assert(r.status !== 0 && /part[\s\S]{0,40}3[\s\S]{0,40}of[\s\S]{0,40}4/.test(r.out), 'a refused batch stops the relay: ' + r.out);
  const half = git(['--git-dir', relaySource, 'ls-tree', '-r', '--name-only', 'refs/heads/pc-out-opus1657b']).split('\n');
  assert(half.length === 2 && !half.some(f => f.endsWith('d.txt')), 'only the first two parts are there: ' + half);
  fs.rmSync(hook);
  r = runB('opus1657b', at5);
  assert.equal(r.status, 0, r.out);
  assert(/sent part 4 of 4/.test(r.out), 'four bounded pushes, one per file: ' + r.out);
  const whole = git(['--git-dir', relaySource, 'ls-tree', '-r', '--name-only', 'refs/heads/pc-out-opus1657b']).split('\n').sort();
  assert.deepEqual(whole, ['a', 'b', 'c', 'd'].map(n => `out_20261122_180000_5/out_new/${n}.txt`), 'the rerun sends everything: ' + whole);
  // Issue 1739: Windows PowerShell 5.1 changed what reached git's stdin (CRLF lines, then a byte order mark before the first
  // path), so relay_push never feeds git stdin; paths go as arguments in bounded calls. Many long names (several calls),
  // a space and a non-ASCII letter, and the first path in path order must all land.
  const src = fs.readFileSync(path.join(ROOT, 'tools', 'pc', 'relay_push.ps1'), 'utf8');
  assert(!/--stdin-paths|--index-info|RedirectStandardInput|\|\s*&\s*\$gitExe/.test(src), 'relay_push.ps1 feeds nothing to git on stdin');
  const at6 = path.join(vt, 'opus1739', 'out_20261122_200000_6');
  const names = Array.from({ length: 120 }, (_, i) => `out_new/frame_${String(i).padStart(3, '0')}_${'x'.repeat(60)}.png`).concat(['out_new/a first file.txt', 'out_new/caf\u00e9.txt']);
  for (const n of names) write(path.join(at6, n), n);
  r = run('opus1739', at6);
  assert.equal(r.status, 0, r.out);
  const many = git(['--git-dir', relaySource, '-c', 'core.quotepath=false', 'ls-tree', '-r', '--name-only', 'refs/heads/pc-out-opus1739']).split('\n').sort();
  assert.deepEqual(many, names.map(n => 'out_20261122_200000_6/' + n).sort(), 'every file lands, the first one too: ' + many.slice(0, 3).join(', '));
  // Issue 1830: skip Godot cache folders before walking them, and still hash long paths outside them.
  const at7 = path.join(vt, 'opus1830', 'out_20261123_125700_1');
  const closeTest = path.join(at7, 'out_new', 'load10', 'close_test');
  const longFile = dir => {
    const file = path.join(dir, 'x'.repeat(330 - dir.length - 5) + '.bin');
    assert.equal(file.length, 330);
    return file;
  };
  const cached = longFile(path.join(closeTest, 'profile', 'x'.repeat(45), 'shader_cache'));
  const result = longFile(path.join(closeTest, 'x'.repeat(45), 'shots'));
  write(cached, 'profile cache');
  write(result, 'long result');
  write(path.join(closeTest, 'shader_cache', 'compiled.bin'), 'shader cache');
  write(path.join(closeTest, '.godot', 'imported.bin'), 'import cache');
  write(path.join(at7, 'Profile', 'settings.cfg'), 'top-level profile');
  write(path.join(closeTest, 'profile.txt'), 'a normal file');
  write(path.join(at7, 'status.txt'), 'PASS');
  git(['--git-dir', path.join(vt, 'relay2-mirror.git'), 'config', 'core.longpaths', 'false']);
  r = run('opus1830', at7);
  assert.equal(r.status, 0, r.out);
  const longRef = 'refs/heads/pc-out-opus1830';
  const closeKey = 'out_new/load10/close_test';
  const resultKey = path.relative(at7, result).split(path.sep).join('/');
  const leaf7 = path.basename(at7);
  const manifest = 'relay_manifest/skipped_cache_folders.txt';
  const tree = git(['--git-dir', relaySource, 'ls-tree', '-r', '--name-only', longRef]).split('\n').sort();
  assert.deepEqual(tree, [resultKey, closeKey + '/profile.txt', manifest, 'status.txt'].map(n => leaf7 + '/' + n).sort());
  assert.equal(git(['--git-dir', relaySource, 'show', `${longRef}:${leaf7}/${resultKey}`]), 'long result');
  const cachePaths = ['Profile', closeKey + '/.godot', closeKey + '/profile', closeKey + '/shader_cache'];
  const cacheList = git(['--git-dir', relaySource, 'show', `${longRef}:${leaf7}/${manifest}`]);
  assert.deepEqual(cacheList.split(/\r?\n/).sort(), cachePaths.slice().sort(), 'one entry per skipped subtree');
  assert.equal(fs.readFileSync(cached, 'utf8'), 'profile cache', 'the source cache stays in place');
  r = run('opus1830', at7, 'dry');
  assert.equal(r.status, 0, r.out);
  for (const name of cachePaths) assert(r.out.includes('would list as skipped: ' + name), r.out);
  // refusals
  const outside = path.join(tmp, 'elsewhere', 'out_1'); write(path.join(outside, 'out_x', 'a.txt'), 'x');
  assert.notEqual(run('opus1657', outside).status, 0, 'a folder outside voidsworn_test is refused');
  assert.notEqual(run('bad name', at).status, 0, 'a bad job name is refused');
  assert.notEqual(run('opus1657', at, 'live').status, 0, 'only dry is a mode');
  // Artoo on PR 1672: a link as an out_* folder, or on the way to the attempt, is refused before anything is read
  const before = git(['--git-dir', relaySource, 'rev-parse', 'refs/heads/pc-out-opus1657']);
  const harmless = path.join(tmp, 'harmless'); write(path.join(harmless, 'note.txt'), 'outside the attempt');
  const at3 = path.join(vt, 'opus1657', 'out_20261122_160000_3'); write(path.join(at3, 'status.txt'), 'status\n');
  fs.symlinkSync(harmless, path.join(at3, 'out_link'), 'junction');
  r = run('opus1657', at3);
  assert(r.status !== 0 && /a link in the results:[\s\S]*out_link/.test(r.out), 'an out_* link is refused: ' + r.out);
  fs.mkdirSync(path.join(harmless, 'out_20261122_170000_4', 'out_new'), { recursive: true });
  write(path.join(harmless, 'out_20261122_170000_4', 'out_new', 'shot.png'), 'x');
  fs.symlinkSync(harmless, path.join(vt, 'linkedjob'), 'junction');
  r = run('opus1657', path.join(vt, 'linkedjob', 'out_20261122_170000_4'));
  assert(r.status !== 0 && /a link on the way to the attempt:[\s\S]*linkedjob/.test(r.out), 'an attempt under a link is refused: ' + r.out);
  assert.equal(git(['--git-dir', relaySource, 'rev-parse', 'refs/heads/pc-out-opus1657']), before, 'a refusal sends nothing');

  // Issue 1839: the whole-folder janitor uses the same saved-work rule before and after the additive relay.
  const attemptName = 'out_20261120_120000_1';
  const attemptFor = name => path.join(vt, name, attemptName);
  const leftPath = path.join('out_new', 'checkout_leftovers');
  const savedFile = path.join(leftPath, 'files', 'work.txt');
  const relayTip = name => git(['--git-dir', relaySource, 'rev-parse', `refs/heads/pc-out-${name}`]);
  const relayFile = (name, file) => git(['--git-dir', relaySource, 'show', `refs/heads/pc-out-${name}:${attemptName}/${file.split(path.sep).join('/')}`]);
  const testTemp = path.join(tmp, 'janitor-temp');
  fs.mkdirSync(testTemp);
  const mirror = path.join(vt, 'repo-mirror.git');
  const seed = path.join(tmp, 'seed');
  git(['init', '-q', seed]);
  write(path.join(seed, 'tracked.txt'), 'initial\n');
  git(['-C', seed, 'add', 'tracked.txt']);
  git(['-C', seed, '-c', 'user.name=fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'fixture']);
  git(['clone', '-q', '--mirror', seed, mirror]);
  Object.assign(env, { USERPROFILE: profile, PC_RUNNER_TEST: '1', PC_TEST_MIRROR: mirror, PC_TEST_SOURCE: seed,
    PC_RUN_TEMP: testTemp, PC_TEST_JANITOR_TEMP_BASE: tmp, PC_TEST_COMMAND_LINES: 'fixture', PC_TEST_JANITOR_NOW: '2030-01-03T00:00:00Z' });
  const backfill = 'opus1839backfill', unrelayed = 'opus1839unrelayed', newest = 'opus1839new';
  for (const name of [backfill, unrelayed]) {
    const attempt = attemptFor(name);
    write(path.join(attempt, 'done.txt'), 'PASS\r\n');
    write(path.join(attempt, 'out_new', 'result.txt'), `result for ${name}`);
    r = run(name, attempt);
    assert.equal(r.status, 0, r.out);
    write(path.join(attempt, leftPath, 'leftovers.txt'), `manifest from ${name}`);
    write(path.join(attempt, savedFile), `work from ${name}`);
  }
  write(path.join(attemptFor(unrelayed), 'out_new', 'missing-result.txt'), 'a real result that has never been relayed');
  const oldDate = new Date('2029-12-30T00:00:00Z');
  function dateTree(dir) {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const file = path.join(dir, entry.name);
      if (entry.isDirectory()) dateTree(file);
      else fs.utimesSync(file, oldDate, oldDate);
    }
    fs.utimesSync(dir, oldDate, oldDate);
  }
  function dryJanitor() {
    const dry = runScript('janitor.ps1', '--dry-run');
    assert.equal(dry.status, 0, dry.out);
    return dry.out;
  }
  function decision(report, name) {
    const dir = attemptFor(name);
    const line = report.split(/\r?\n/).find(row => row.startsWith(`relayed results kept: ${dir} (`) || row.startsWith(`relayed results would remove: ${dir} (`));
    assert(line, report);
    return line;
  }
  const proofFixtures = require(path.join(ROOT, 'tools', 'pc', 'janitor_relay_proof_tests.js'));
  const proofContext = { assert, fs, path, vt, tmp, write, run, git, relaySource, oldRelay, dryJanitor, runScript };
  proofFixtures.testFinishedAttemptProof(proofContext);
  proofFixtures.testRelay1Fallback(proofContext);
  dateTree(path.dirname(attemptFor(backfill)));
  dateTree(path.dirname(attemptFor(unrelayed)));
  let dryReport = dryJanitor();
  assert.match(decision(dryReport, backfill), /kept: .*unproven result stays local: .*checkout_leftovers/);
  const beforeBackfill = relayTip(backfill);
  r = run(backfill, attemptFor(backfill), 'leftovers');
  assert.equal(r.status, 0, r.out);
  assert.equal(git(['--git-dir', relaySource, 'rev-parse', `${relayTip(backfill)}^`]), beforeBackfill, 'backfill keeps the existing branch history');
  assert.equal(relayFile(backfill, path.join(leftPath, 'leftovers.txt')), `manifest from ${backfill}`);
  assert.equal(relayFile(backfill, savedFile), `work from ${backfill}`);
  assert.equal(relayFile(backfill, path.join('out_new', 'result.txt')), `result for ${backfill}`);
  const afterBackfill = relayTip(backfill);
  r = run(backfill, attemptFor(backfill), 'leftovers');
  assert.equal(r.status, 0, r.out);
  assert.equal(relayTip(backfill), afterBackfill, 'a retry adds no redundant commit');
  const beforeRefusal = relayTip(unrelayed);
  r = run(unrelayed, attemptFor(unrelayed), 'leftovers');
  assert.notEqual(r.status, 0, r.out);
  assert.match(r.out, /original result missing or different[\s\S]*missing-result\.txt/);
  assert.equal(relayTip(unrelayed), beforeRefusal, 'an unrelayed result prevents any backfill push');
  dryReport = dryJanitor();
  assert.match(decision(dryReport, backfill), /would remove:/);
  assert.match(decision(dryReport, unrelayed), /kept: .*unproven result stays local/);
  assert(fs.existsSync(path.join(attemptFor(backfill), savedFile)), 'backfill and dry run keep the existing files on disk');

  // A normal relay happens first, then the existing head cleanup saves checkout work and relays it before its receipt.
  const newAttempt = attemptFor(newest);
  const pin = git(['-C', seed, 'rev-parse', 'HEAD']);
  r = runScript('jobs/opus_job_head.ps1', 'checkout', newAttempt, 'new', pin);
  assert.equal(r.status, 0, r.out);
  write(path.join(newAttempt, 'new', 'work.txt'), 'new job work');
  write(path.join(newAttempt, 'new', 'tracked.txt'), 'a tracked edit\n');
  write(path.join(newAttempt, 'done.txt'), 'PASS\r\n');
  // An init guess from before Dec 7 (relay/): the relay lands on voidsworn-relay-2 and the proof follows it there.
  write(path.join(newAttempt, 'relay_branch.txt'), `relay/pc-out-${newest} ${attemptName}\r\n`);
  write(path.join(newAttempt, 'out_new', 'result.txt'), 'new job result');
  r = run(newest, newAttempt);
  assert.equal(r.status, 0, r.out);
  const firstTip = relayTip(newest);
  assert(!fs.existsSync(path.join(newAttempt, 'relay_receipt.txt')));
  r = runScript('jobs/opus_job_head.ps1', 'dropcheckouts', newAttempt);
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /saved 1 changed and 1 new file[\s\S]*relay receipt written: relay2\/pc-out-opus1839new/);
  assert.match(r.out, /results relayed: .* on relay2\/pc-out-opus1839new/);
  assert.equal(git(['--git-dir', relaySource, 'rev-parse', `${relayTip(newest)}^`]), firstTip);
  assert.match(relayFile(newest, path.join(leftPath, 'leftovers.txt')), /copied .*work\.txt/);
  assert.match(relayFile(newest, path.join(leftPath, 'changes.patch')), /\+a tracked edit/);
  assert.equal(relayFile(newest, savedFile), 'new job work');
  assert.equal(relayFile(newest, 'relay_receipt.txt'), fs.readFileSync(path.join(newAttempt, 'relay_receipt.txt'), 'utf8').trim());
  dateTree(path.dirname(newAttempt));
  assert.match(decision(dryJanitor(), newest), /would remove:/);
  console.log('PASS: new checkout leftovers and receipt relayed, backfilled job saved by janitor dry run, unrelayed result kept');

  // The checkout proof must leave a listed long-path cache on disk, without ignoring another profile folder.
  const cacheJob = 'opus1839cache';
  const cacheAttempt = attemptFor(cacheJob);
  r = runScript('jobs/opus_job_head.ps1', 'checkout', cacheAttempt, 'new', pin);
  assert.equal(r.status, 0, r.out);
  const cacheKey = 'out_new/close_test_\u00e9/profile';
  const longCache = longFile(path.join(cacheAttempt, cacheKey, 'x'.repeat(35), 'shader_cache'));
  write(longCache, 'long cache stays local');
  write(path.join(cacheAttempt, 'done.txt'), 'PASS\r\n');
  write(path.join(cacheAttempt, 'relay_branch.txt'), `relay2/pc-out-${cacheJob} ${attemptName}\r\n`);
  write(path.join(cacheAttempt, 'out_new', 'result.txt'), 'result with a local cache');
  r = run(cacheJob, cacheAttempt);
  assert.equal(r.status, 0, r.out);
  assert.equal(relayFile(cacheJob, manifest), cacheKey);
  r = runScript('jobs/opus_job_head.ps1', 'dropjobs', path.dirname(cacheAttempt), 'dry');
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /checkout new would be checked and removed after the relay/);

  const unlisted = path.join(cacheAttempt, 'out_new', 'other', 'profile', 'work.txt');
  write(unlisted, 'unrelayed work under the same folder name');
  r = runScript('jobs/opus_job_head.ps1', 'dropjobs', path.dirname(cacheAttempt), 'dry');
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /out_new\/other\/profile\/work\.txt is not on the relay/);
  assert(fs.existsSync(path.join(cacheAttempt, 'new')));
  fs.unlinkSync(unlisted);
  const savedProfile = path.join(leftPath, 'files', 'profile', 'work.txt');
  write(path.join(cacheAttempt, 'new', 'profile', 'work.txt'), 'unique checkout work');
  r = runScript('jobs/opus_job_head.ps1', 'dropcheckouts', cacheAttempt);
  assert.equal(r.status, 0, r.out);
  assert(r.out.includes(`cache folder kept on the PC only: ${cacheKey}`), r.out);
  assert(!fs.existsSync(path.join(cacheAttempt, 'new')), r.out);
  assert.equal(fs.readFileSync(longCache, 'utf8'), 'long cache stays local');
  assert.equal(relayFile(cacheJob, savedProfile), 'unique checkout work');
  assert.equal(relayFile(cacheJob, manifest), cacheKey);
  const cacheTip = relayTip(cacheJob);
  r = run(cacheJob, cacheAttempt, 'leftovers');
  assert.equal(r.status, 0, r.out);
  assert.equal(relayTip(cacheJob), cacheTip, 'backfill accepts the listed cache and preserves the manifest');
  console.log('PASS: listed 330-character cache stays local, unlisted profile blocks proof, and checkout work is relayed');

  // Dec 7 2026: an attempt relayed before the switch keeps its relay/ receipt, and it still proves on the old relay repo
  // (its own mirror, relay-mirror.git) while every new relay goes to voidsworn-relay-2.
  const oldJob = 'opus1839old';
  const oldAttempt = attemptFor(oldJob);
  r = runScript('jobs/opus_job_head.ps1', 'checkout', oldAttempt, 'new', pin);
  assert.equal(r.status, 0, r.out);
  write(path.join(oldAttempt, 'done.txt'), 'PASS\r\n');
  write(path.join(oldAttempt, 'out_new', 'result.txt'), 'result relayed before the switch');
  r = run(oldJob, oldAttempt);
  assert.equal(r.status, 0, r.out);
  const oldRef = `refs/heads/pc-out-${oldJob}`;
  git(['--git-dir', relaySource, 'push', '-q', oldRelay, `${oldRef}:${oldRef}`]);
  git(['--git-dir', relaySource, 'update-ref', '-d', oldRef]);
  git(['--git-dir', path.join(vt, 'relay2-mirror.git'), 'update-ref', '-d', oldRef]);
  write(path.join(oldAttempt, 'relay_receipt.txt'), `relay/pc-out-${oldJob} ${attemptName}\r\n`);
  r = runScript('jobs/opus_job_head.ps1', 'dropcheckouts', oldAttempt);
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /results relayed: .* on relay\/pc-out-opus1839old/);
  assert(!fs.existsSync(path.join(oldAttempt, 'new')), r.out);
  assert.equal(git(['--git-dir', path.join(vt, 'relay-mirror.git'), 'config', '--get', 'remote.origin.url']), oldRelay);
  assert.equal(git(['--git-dir', relaySource, 'for-each-ref', oldRef]), '', 'nothing new went to voidsworn-relay-2 for the old receipt');
  // The same old receipt with a result the old relay lacks keeps the checkout: no relay2/ stand-in for a real receipt.
  const oldMissing = 'opus1839oldmissing';
  const missingAttempt = attemptFor(oldMissing);
  r = runScript('jobs/opus_job_head.ps1', 'checkout', missingAttempt, 'new', pin);
  assert.equal(r.status, 0, r.out);
  write(path.join(missingAttempt, 'done.txt'), 'PASS\r\n');
  write(path.join(missingAttempt, 'out_new', 'result.txt'), 'only on voidsworn-relay-2');
  r = run(oldMissing, missingAttempt);
  assert.equal(r.status, 0, r.out);
  write(path.join(missingAttempt, 'relay_receipt.txt'), `relay/pc-out-${oldMissing} ${attemptName}\r\n`);
  r = runScript('jobs/opus_job_head.ps1', 'dropcheckouts', missingAttempt);
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /checkouts kept: .*relay\/pc-out-opus1839oldmissing/);
  assert(fs.existsSync(path.join(missingAttempt, 'new')), r.out);
  console.log('PASS: relay/ receipts prove on the old relay repo, relay2/ is where new relays go');
  console.log('PASS: relay_push sends result folders and top text files to pc-out-<job>, lists large files and Godot caches, handles long paths, resends replace, dry sends nothing, links refused, bounded batches');
} finally { fs.rmSync(tmp, { recursive: true, force: true }); }
