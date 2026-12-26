'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFile, execFileSync, spawnSync } = require('node:child_process');
const { promisify } = require('node:util');
const { BAR_BASELINE, barGroups, changedReviews, reviewBars, reviewErrors } = require('./look_template_check');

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

// Issue 4619: the groups and items come from Ryan's card. The template must list exactly what the card lists, which the
// passing case above proves, and items 16 to 19 are needed like any other.
const BAR = 'docs/RYANS_BAR.md';
const card = fs.readFileSync(path.join(__dirname, '../../..', BAR), 'utf8');
const screens = 'Sound and screens';
assert.deepEqual([13, 15, 16, 17, 18, 19].filter(n => !barGroups(card).get(screens).includes(n)), []);
for (const n of [16, 17, 18, 19]) {
  assert.match(reviewErrors(pass.replace(`- ${n}. PASS`, '')).join('\n'), /^Sound and screens needs items 13, 15, 16, 17, 18, 19/);
  assert.match(reviewErrors(pass.replace(`- ${n}. PASS`, `- ${n}. FAIL`)).join('\n'), /Verdict: PASS conflicts/);
}
const beforeUiItems = review => review.replace(/^(?:- )?(?:1[6-9]|[2-9]\d)\. .*\r?\n?/gm, '');
assert.match(reviewErrors(beforeUiItems(pass)).join('\n'), /Sound and screens needs items/);
assert.deepEqual(reviewErrors(pass.replace(/(### Sound and screens\r?\n)[\s\S]*$/, '$1\n- n/a\n')), []);
// A line or group Ryan adds later is asked for without a code change. A card the check cannot read fails loudly.
const longer = card.trimEnd() + '\n99. "One more line." (R999)\n\n## Feel\n\n100. "Another." (R999)\n';
assert.match(reviewErrors(pass, barGroups(longer)).join('\n'), /Sound and screens needs items [\d, ]*, 99 or one n\/a line\nFeel needs items 100/);
assert.deepEqual(reviewErrors(pass.trimEnd() + '\n- 99. PASS\n\n### Feel\n\n- 100. PASS\n', barGroups(longer)), []);
assert.throws(() => barGroups('# Ryan\'s bar\n'), /has no items/);
assert.throws(() => barGroups(card + '\n## Feel\n'), /has no items under Feel/);
assert.throws(() => barGroups(card + '\n13. "Again." (R999)\n'), /item 13 is repeated/);
assert.throws(() => barGroups('1. "Too early." (R999)\n' + card), /item 1 is outside a group/);

// Prove the standing runner fails a new bad look and a changed bad ear,
// while leaving an unchanged legacy review alone.
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'look-template-'));
const reviews = 'contrib/neon/reviews/';
const tools = 'contrib/opus/tools/';
const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', windowsHide: true });
const write = (name, body) => fs.writeFileSync(path.join(root, reviews, name), body);
try {
  for (const folder of [reviews, tools, 'docs']) fs.mkdirSync(path.join(root, folder), { recursive: true });
  fs.writeFileSync(path.join(root, BAR), card);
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
  write('look_new.md', beforeUiItems(pass));
  write('ear_changed.md', ear);
  assert.match(run(1), /look_new\.md: Sound and screens needs items 13, 15, 16, 17, 18, 19/);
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
  // Issue 4619: a main push reads old reviews again, so each answers the card it landed under. Otherwise the next line Ryan
  // adds would pass its own pull request and then turn main red on every older review.
  const land = (message, files) => {
    for (const [name, body] of Object.entries(files)) fs.writeFileSync(path.join(root, name), body);
    git('add', '--', 'docs', reviews);
    commit(message);
    return git('rev-parse', 'HEAD').trim();
  };
  const old = reviews + 'look_old_card.md', fresh = reviews + 'look_new_card.md';
  land('Review under the short card', { [BAR]: beforeUiItems(card), [old]: beforeUiItems(pass) });
  let tip = land('Ryan adds four lines', { [BAR]: card, [fresh]: pass });
  const problems = sha => Object.fromEntries([...reviewBars(root, sha, [old, fresh])]
    .map(([file, groups]) => [file, reviewErrors(fs.readFileSync(path.join(root, file), 'utf8'), groups).length]));
  assert.deepEqual(problems(tip), { [old]: 0, [fresh]: 0 }, 'a main push');
  assert.deepEqual(problems(pin), { [old]: 1, [fresh]: 0 }, 'a pull request answers the card in its own tree');
  fs.writeFileSync(path.join(root, old), 'Edited, not committed.\n\n' + beforeUiItems(pass));
  assert.deepEqual(problems(tip), { [old]: 1, [fresh]: 0 }, 'an uncommitted edit answers the current card');
  tip = land('Old review edited after the card grew', {});
  assert.deepEqual(problems(tip), { [old]: 1, [fresh]: 0 }, 'a landed edit answers the card it landed under');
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
    fs.mkdirSync(path.join(origin, 'docs'));
    for (const [name, bar] of [['look_a.md', beforeUiItems(card)], ['look_b.md', card]]) {
      fs.writeFileSync(path.join(origin, BAR), bar);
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
    // The older card is not in this blob-less checkout until it is read (issue 4619).
    assert.deepEqual([...reviewBars(shallow, head, [reviews + 'look_a.md', reviews + 'look_b.md'])]
      .map(([file, groups]) => [file, groups.get(screens).includes(19)]), [[reviews + 'look_a.md', false], [reviews + 'look_b.md', true]]);
  } finally { fs.rmSync(tmp, { recursive: true, force: true }); }
}

checkShallowCheckout().then(() => console.log('PASS: Ryan\'s bar fixtures and the changed-review standing check'));
