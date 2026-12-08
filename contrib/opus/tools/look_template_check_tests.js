'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { changedReviews, reviewErrors } = require('./look_template_check');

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
      cwd: root, encoding: 'utf8', windowsHide: true, env: { ...process.env, CI_PLAN_MAIN: pin },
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
  // A main push pins main to HEAD itself: the check must diff from the push's "before" commit, not see 0 files.
  write('ear_changed.md', ear.replace('13. PASS', '13. FAIL'));
  git('add', '--', reviews);
  git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.test', '-c', 'commit.gpgsign=false', 'commit', '-qm', 'Push');
  const head = git('rev-parse', 'HEAD').trim();
  const event = path.join(root, 'event.json');
  fs.writeFileSync(event, JSON.stringify({ before: pin }));
  const mainRun = spawnSync(process.execPath, [tools + 'run_all_checks.js', '--only', 'look_template_check'], {
    cwd: root, encoding: 'utf8', windowsHide: true, env: { ...process.env, CI_PLAN_MAIN: head, GITHUB_EVENT_PATH: event },
  });
  assert.equal(mainRun.status, 1, mainRun.stdout + mainRun.stderr);
  assert.match(mainRun.stdout + mainRun.stderr, /ear_changed\.md: Verdict: PASS conflicts/);
  fs.writeFileSync(event, '{}');
  assert.deepEqual(changedReviews(root, head), [reviews + 'ear_changed.md', reviews + 'look_new.md']);
} finally {
  fs.rmSync(root, { recursive: true, force: true });
}

console.log('PASS: Ryan\'s bar fixtures and the changed-review standing check');
