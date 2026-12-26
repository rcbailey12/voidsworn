'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFile, execFileSync, spawnSync } = require('node:child_process');
const { promisify } = require('node:util');
const { BAR_BASELINE, changedReviews, reviewErrors } = require('./look_template_check');

// The legacy list names real records on main, pinned to their blobs.
const legacyRows = JSON.parse(fs.readFileSync(path.join(__dirname, 'look_template_legacy.json'), 'utf8')).files;
for (const row of Object.values(legacyRows)) assert.match(row.blob, /^[0-9a-f]{40}$/);
assert.match(BAR_BASELINE, /^[0-9a-f]{40}$/);

const template = fs.readFileSync(path.join(__dirname, '../../neon/LOOK_TEMPLATE.md'), 'utf8');
const pass = template.replace('<PASS or FIX FIRST>', 'PASS').replaceAll('<PASS or FAIL>', 'PASS');
const ear = pass.replace(/(### (?:All visuals|Ships|Effects)\r?\n)[\s\S]*?(?=###)/g, '$1\n- n/a\n\n');
const fail = pass.replace('6. PASS', '6. FAIL');
assert.deepEqual(reviewErrors(pass), []);
assert.deepEqual(reviewErrors(ear), []);
assert.deepEqual(reviewErrors(fail.replace('Verdict: PASS', 'Verdict: FIX FIRST')), []);
assert.match(reviewErrors(fail).join('\n'), /Verdict: PASS conflicts/);
assert.match(reviewErrors(pass.replace('## Ryan\'s bar', '## Other notes')).join('\n'), /missing Ryan's bar/);
assert.match(reviewErrors(pass.replace('- 6. PASS', '')).join('\n'), /Effects needs items/);
assert.match(reviewErrors(ear.replace('13. PASS', '13. FAIL')).join('\n'), /Verdict: PASS conflicts/);
assert.match(reviewErrors('```md\n' + pass + '\n```').join('\n'), /missing Ryan's bar/);
// Neon's other verdict wordings still conflict with a FAIL (audit Dec 8).
assert.match(reviewErrors(fail.replace(/^.*Verdict: PASS.*$/m, '- **Overall verdict: `PASS`.** Ready.')).join('\n'), /Verdict: PASS conflicts/);
assert.match(reviewErrors(fail.replace(/^.*Verdict: PASS.*$/m, 'Final verdict: PASS')).join('\n'), /Verdict: PASS conflicts/);

// Prove the standing runner fails a new bad look and a changed bad ear,
// while leaving an unchanged legacy review alone.
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'look-template-'));
const reviews = 'contrib/neon/reviews/';
const tools = 'contrib/opus/tools/';
const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', windowsHide: true });
const write = (name, body) => fs.writeFileSync(path.join(root, reviews, name), body);
try {
  for (const folder of [reviews, tools]) fs.mkdirSync(path.join(root, folder), { recursive: true });
  for (const name of ['run_all_checks.js', 'look_template_check.js', 'ci_diff_base.js', 'checks_baseline.json']) {
    fs.copyFileSync(path.join(__dirname, name), path.join(root, tools, name));
  }
  git('init', '-q');
  git('config', 'core.autocrlf', 'false');
  write('look_legacy.md', 'Old notes');
  write('ear_changed.md', ear);
  git('add', '--', reviews);
  git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.test', '-c', 'commit.gpgsign=false', 'commit', '-qm', 'Baseline');
  const pin = git('rev-parse', 'HEAD').trim();
  git('update-ref', 'refs/remotes/origin/main', pin);
  const run = expected => {
    const result = spawnSync(process.execPath, [tools + 'run_all_checks.js', '--only', 'look_template_check'], {
      cwd: root, encoding: 'utf8', windowsHide: true, env: { ...process.env, CI_PLAN_MAIN: '' }, // HEAD is still the pin here
    });
    assert.ifError(result.error);
    assert.equal(result.status, expected, result.stdout + result.stderr);
    return result.stdout;
  };
  write('look_new.md', 'New notes without a bar');
  write('ear_changed.md', ear.replace('13. PASS', '13. FAIL'));
  write('notes.md', 'Not a look or ear review');
  assert.deepEqual(changedReviews(root), [reviews + 'ear_changed.md', reviews + 'look_new.md']);
  const failure = run(1);
  assert.match(failure, /look_new\.md: missing Ryan's bar heading/);
  assert.match(failure, /ear_changed\.md: Verdict: PASS conflicts/);
  assert.doesNotMatch(failure, /look_legacy\.md/);
  write('look_new.md', pass);
  write('ear_changed.md', ear.replace('13. PASS', '13. PASS checked'));
  assert.match(run(0), /2 changed look or ear reviews/);
  // A main push pins main to HEAD itself. Its runs can be cancelled while pending, so the check reads every review
  // changed since the audited baseline, however many pushes came between (Artoo on PR 3391), not just the last one.
  const commit = message => git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.test', '-c', 'commit.gpgsign=false',
    'commit', '-qm', message);
  write('look_new.md', 'New notes without a bar');
  git('add', '--', reviews);
  commit('Push 1, its main run cancelled');
  write('ear_changed.md', ear.replace('13. PASS', '13. FAIL'));
  git('add', '--', reviews);
  commit('Push 2, its main run cancelled');
  write('look_third.md', pass);
  git('add', '--', reviews);
  commit('Push 3, the run that survives');
  const head = git('rev-parse', 'HEAD').trim();
  assert.deepEqual(changedReviews(root, head, pin),
    [reviews + 'ear_changed.md', reviews + 'look_new.md', reviews + 'look_third.md']);
  // A PR run pins main below HEAD and reads only the branch's changes against that pin.
  assert.deepEqual(changedReviews(root, git('rev-parse', 'HEAD^').trim()), [reviews + 'look_third.md']);
  // A listed legacy record is skipped only while its bytes match the pinned blob; any edit makes it checked again.
  const legacyFile = path.join(root, tools, 'look_template_legacy.json');
  const blob = git('hash-object', '--', reviews + 'look_new.md').trim();
  fs.writeFileSync(legacyFile, JSON.stringify({ files: { [reviews + 'look_new.md']: { blob } } }));
  assert.deepEqual(changedReviews(root, head, pin), [reviews + 'ear_changed.md', reviews + 'look_third.md']);
  write('look_new.md', 'Edited notes without a bar');
  assert.deepEqual(changedReviews(root, head, pin),
    [reviews + 'ear_changed.md', reviews + 'look_new.md', reviews + 'look_third.md']);
  fs.rmSync(legacyFile);
  // A baseline that cannot be proven fails loudly instead of checking nothing.
  assert.throws(() => changedReviews(root, head, 'f'.repeat(40)), /baseline f{40} could not be fetched/);
} finally {
  fs.rmSync(root, { recursive: true, force: true });
}

// CI checks main out at depth 1 (Artoo on PR 3391): the baseline must be fetched and proven an ancestor there too,
// and a commit that is not an ancestor fails loudly.
async function checkShallowCheckout() {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'look-template-shallow-'));
  const origin = path.join(tmp, 'origin'), shallow = path.join(tmp, 'shallow');
  const run = (cwd, ...args) => execFileSync('git', args, { cwd, encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] }).trim();
  const commit = (cwd, message) => run(cwd, '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.test',
    '-c', 'commit.gpgsign=false', 'commit', '-qm', message);
  try {
    fs.mkdirSync(path.join(origin, reviews), { recursive: true });
    run(origin, 'init', '-q');
    run(origin, 'config', 'uploadpack.allowFilter', 'true');
    run(origin, 'config', 'uploadpack.allowAnySHA1InWant', 'true');
    fs.writeFileSync(path.join(origin, reviews, 'look_old.md'), 'before the baseline');
    run(origin, 'add', '.'); commit(origin, 'Old');
    const base = run(origin, 'rev-parse', 'HEAD');
    run(origin, 'checkout', '-q', '-b', 'side');
    fs.writeFileSync(path.join(origin, 'side.txt'), 'not on main'); run(origin, 'add', '.'); commit(origin, 'Side');
    const side = run(origin, 'rev-parse', 'HEAD');
    run(origin, 'checkout', '-q', '-');
    for (const name of ['look_a.md', 'look_b.md']) {
      fs.writeFileSync(path.join(origin, reviews, name), pass); run(origin, 'add', '.'); commit(origin, 'Push ' + name);
    }
    run(tmp, 'clone', '-q', '--depth=1', '--no-local', '--', 'file://' + origin.replace(/\\/g, '/'), shallow);
    assert.equal(run(shallow, 'rev-parse', '--is-shallow-repository'), 'true');
    const head = run(shallow, 'rev-parse', 'HEAD');
    const lock = path.join(shallow, '.git', 'ci_diff_base.lock');
    const helper = require.resolve('./ci_diff_base');
    const { ensureCommit } = require(helper);
    assert.throws(() => ensureCommit(shallow, 'f'.repeat(40)), /baseline f{40} could not be fetched/);
    assert.equal(fs.existsSync(lock), false);
    assert.equal(run(shallow, 'rev-parse', '--is-shallow-repository'), 'true');

    // Simulate a crashed owner. All four callers must share one unshallow, even during recovery.
    const deadPid = execFileSync(process.execPath, ['-p', 'process.pid'], { encoding: 'utf8', windowsHide: true }).trim();
    fs.writeFileSync(lock, deadPid);
    const guard = lock + '.reap';
    fs.mkdirSync(guard);
    const old = new Date(Date.now() - 60000);
    fs.utimesSync(guard, old, old);
    const second = run(origin, 'rev-parse', 'HEAD^');
    const child = `
      const { ensureCommit } = require(process.argv[1]);
      for (let i = 0; i < Number(process.argv[3]); i++) console.log(ensureCommit(process.cwd(), process.argv[2]));
    `;
    const targets = [base, second, base, second];
    async function concurrentChecks(calls, expectedFetches) {
      const trace = i => path.join(tmp, 'trace-' + calls + '-' + i).replaceAll('\\', '/');
      const results = await Promise.allSettled(targets.map((sha, i) => promisify(execFile)(
        process.execPath, ['-e', child, helper, sha, String(calls)], { cwd: shallow, windowsHide: true, timeout: 30000,
          env: { ...process.env, GIT_TRACE: trace(i) } })));
      let fetches = 0;
      for (const [i, result] of results.entries()) {
        if (result.status === 'rejected') throw result.reason;
        assert.deepEqual(result.value.stdout.trim().split(/\r?\n/), Array(calls).fill(targets[i]));
        fetches += (fs.readFileSync(trace(i), 'utf8').match(/built-in: git fetch /g) || []).length;
      }
      assert.equal(fetches, expectedFetches);
      assert.equal(fs.existsSync(lock), false);
      assert.equal(fs.existsSync(guard), false);
    }
    await concurrentChecks(1, 1);
    assert.equal(run(shallow, 'rev-parse', '--is-shallow-repository'), 'false');
    await concurrentChecks(5, 0);
    fs.writeFileSync(lock, String(process.pid));
    assert.equal(ensureCommit(shallow, base), base);
    assert.equal(fs.existsSync(lock), false);
    assert.equal(fs.existsSync(guard), false);
    assert.deepEqual(changedReviews(shallow, head, base), [reviews + 'look_a.md', reviews + 'look_b.md']);
    assert.throws(() => changedReviews(shallow, head, side), /is not an ancestor of HEAD/);
  } finally { fs.rmSync(tmp, { recursive: true, force: true }); }
}

checkShallowCheckout().then(() => console.log('PASS: Ryan\'s bar fixtures and the changed-review standing check'));
