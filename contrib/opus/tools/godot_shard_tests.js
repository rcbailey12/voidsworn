'use strict';
// Issue 1430: the headless Godot list runs as parallel shards on GitHub. These checks run the real run_checks.sh in its
// plan-only mode to prove coverage and budgets, and with a fake Godot to prove scratch cleanup (no real Godot needed).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn, spawnSync } = require('node:child_process');
const { setTimeout: delay } = require('node:timers/promises');
const { trustTexts, runBlock, PLAN_COMMAND } = require('./workflow_patch_fixture');

const ROOT = path.resolve(__dirname, '../../..');
const SCRIPT = path.join(ROOT, 'godot/tools/ci/run_checks.sh');
const REGISTRY = path.join(ROOT, 'tools/ci/godot_registry.js');
const { listText } = require(REGISTRY);
const windows = process.platform === 'win32';
const sh = windows ? path.join(process.env.ProgramFiles, 'Git', 'bin', 'bash.exe') : 'sh';
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'godot-shard-1430-'));
const shellPath = p => windows ? p.replace(/\\/g, '/') : p;
const planRows = stdout => stdout.split(/\r?\n/).filter(l => /^\d+\|headless\|/.test(l));

function shell(args, env) {
  const r = spawnSync(sh, args, { cwd: ROOT, env, encoding: 'utf8', windowsHide: true, timeout: 120000 });
  assert.ifError(r.error);
  return { status: r.status, stdout: r.stdout, out: r.stdout + r.stderr };
}

const planEnv = (shard, extra) => ({ ...process.env, SHARD: shard, GODOT_CHECKS_PLAN: '1', RUNNER_TEMP: tmp, ...extra });
const plan = (shard, extra) => shell([SCRIPT], planEnv(shard, extra));

const headless = listText(path.join(ROOT, 'godot')).split('\n').filter(l => l.startsWith('headless|'));
const scriptOf = l => l.split('|')[1];
const stepLines = headless.filter(l => l.split('|')[2].startsWith('step:')).map(scriptOf);
assert.ok(headless.length > 50, 'the check list has fewer headless lines than expected');

// The rollout switches from a literal matrix to the planner's matrix. Verify timing coverage either way.
const wf = trustTexts().get('checks.yml');
const dynamic = wf.includes(PLAN_COMMAND);
const m = /shard: \[([0-9, ]+)\]/.exec(wf);
const shards = dynamic ? JSON.parse(require('../../../tools/ci/plan').makePlan({ main: true }).outputs.game_shards)
  : m[1].split(',').map(s => Number(s.trim()));
const wfCount = shards.length;
assert.deepEqual(shards, Array.from({ length: wfCount }, (_, i) => i + 1), 'the matrix must list shards 1 to n');
if (!dynamic) assert.ok(new RegExp('SHARD: \\$\\{\\{ matrix\\.shard \\}\\}/' + wfCount).test(wf), 'the list step must pass SHARD=<shard>/' + wfCount);

function cover(n, extra) {
  const seen = new Map();
  const loads = [];
  for (let i = 1; i <= n; i++) {
    const r = plan(i + '/' + n, extra);
    assert.equal(r.status, 0, 'plan for shard ' + i + '/' + n + ' failed:\n' + r.out);
    const estimate = /about (\d+) s by the recorded times/.exec(r.out);
    assert.ok(estimate, r.out);
    loads.push(Number(estimate[1]));
    const rows = planRows(r.stdout);
    assert.equal(rows.length, headless.length, 'shard ' + i + '/' + n + ' printed a plan that is not the whole list');
    rows.forEach(l => {
      const [s, , script] = l.split('|');
      const prev = seen.get(script);
      assert.ok(prev === undefined || prev === s, script + ' is planned for shard ' + prev + ' and shard ' + s);
      seen.set(script, s);
    });
  }
  headless.map(scriptOf).forEach(s => {
    assert.ok(seen.has(s), s + ' is in no shard of ' + n);
    const k = Number(seen.get(s));
    assert.ok(k >= 1 && k <= n, s + ' is planned for shard ' + k + ' of ' + n);
  });
  stepLines.forEach(s => assert.equal(seen.get(s), '1', s + ' (run in its own step) must sit in shard 1 so it is reported once'));
  assert.equal(seen.size, headless.length);
  return loads;
}

// Keep coverage for older branches that still request five shards.
const counts = [...new Set([1, 2, 3, 5, wfCount])];
const est = new Map(counts.map(n => [n, cover(n)])).get(wfCount);
const budget = plan('1/3', { GODOT_CHECKS_BUDGET: '600' });
assert.equal(budget.status, 0, budget.out);
const raised = /([0-9]+) s planned for a 600 s budget; budget raised to ([0-9]+) s/.exec(budget.out);
assert.ok(raised, budget.out);
assert.equal(Number(raised[2]), Math.min(1080, Math.ceil(Number(raised[1]) * 1.15)));
const capped = plan('1/1', { GODOT_CHECKS_BUDGET: '600' });
assert.equal(capped.status, 0, capped.out);
assert.match(capped.out, /budget raised to 1080 s/);

// Exercise the same merge-tree probe as CI, without moving a real ref or merging this checkout.
const mergeFixture = path.join(tmp, 'merge-fixture');
fs.mkdirSync(mergeFixture);
function fixtureGit(status, ...args) {
  const r = spawnSync('git', ['-c', 'user.name=CI Fixture', '-c', 'user.email=fixture@example.invalid', ...args], {
    cwd: mergeFixture, encoding: 'utf8', windowsHide: true, timeout: 10000
  });
  assert.ifError(r.error);
  assert.equal(r.status, status, r.stdout + r.stderr);
  return r.stdout.trim();
}
fixtureGit(0, 'init', '-q');
fs.copyFileSync(path.join(ROOT, '.gitattributes'), path.join(mergeFixture, '.gitattributes'));
const unionFiles = ['godot_checks.txt', 'godot_check_times.txt'].map(name => 'godot/tools/ci/' + name);
fs.mkdirSync(path.join(mergeFixture, 'godot/tools/ci'), { recursive: true });
function treeCommit(files, label, parent) {
  for (const file of files) fs.writeFileSync(path.join(mergeFixture, file), 'shared\n' + label + '\n');
  fixtureGit(0, 'add', '.');
  return fixtureGit(0, 'commit-tree', fixtureGit(0, 'write-tree'), '-m', label, ...(parent ? ['-p', parent] : []));
}
const base = treeCommit([...unionFiles, 'ordinary.txt'], 'base');
const left = treeCommit(unionFiles, 'left', base);
const right = treeCommit(unionFiles, 'right', base);
const mergedTree = fixtureGit(0, 'merge-tree', '--write-tree', left, right);
for (const file of unionFiles) {
  assert.deepEqual(fixtureGit(0, 'show', mergedTree + ':' + file).split(/\r?\n/).sort(), ['left', 'right', 'shared']);
}
const conflictLeft = treeCommit(['ordinary.txt'], 'left', base);
const conflictRight = treeCommit(['ordinary.txt'], 'right', base);
assert.match(fixtureGit(1, 'merge-tree', '--write-tree', conflictLeft, conflictRight), /CONFLICT.*ordinary\.txt/);
if (!dynamic) {
  // Execute the proposed changes job against real refs, including one that is
  // behind main rather than exactly at its tip.
  const step = runBlock(wf, '- name: Docs only, or code too?', 10);
  fixtureGit(0, 'read-tree', '--reset', '-u', base);
  const docs = treeCommit(['Docs.md'], 'docs only', base);
  fixtureGit(0, 'read-tree', '--reset', '-u', base);
  fs.mkdirSync(path.join(mergeFixture, 'contrib/opus'), { recursive: true });
  const findings = treeCommit(['contrib/opus/FINDINGS.md'], 'bookkeeping docs only', base);
  fixtureGit(0, 'remote', 'add', 'origin', '.');
  fixtureGit(0, 'update-ref', 'refs/heads/main', conflictRight);
  fs.mkdirSync(path.join(mergeFixture, 'tools/ci'), { recursive: true });
  fs.mkdirSync(path.join(mergeFixture, '.github/workflows'), { recursive: true });
  fs.writeFileSync(path.join(mergeFixture, '.github/workflows/checks.yml'), wf);
  for (const name of ['docs_only.js', 'pr_checks.js', 'select_checks.js', 'godot_registry.js']) {
    fs.copyFileSync(path.join(ROOT, 'tools/ci', name), path.join(mergeFixture, 'tools/ci', name));
  }
  fs.mkdirSync(path.join(mergeFixture, 'contrib/opus/tools'), { recursive: true });
  for (const name of ['memory_lint_tests', 'doc_check_tests', 'seat_facts_tests', 'retired_names_lint', 'board_logs']) {
    const file = 'contrib/opus/tools/' + name + '.js';
    fs.copyFileSync(path.join(ROOT, file), path.join(mergeFixture, file));
  }
  const repo = 'fixture/game', branch = 'codex/issue-2179';
  const prFile = path.join(tmp, 'pulls-fixture.json');
  function classify(commit, ref, status, prHeadSha, godot, detail, plan = 'rules=true\nskip_rows=') {
    fixtureGit(0, 'checkout', '-q', '--detach', '-f', commit);
    const outputFile = path.join(tmp, 'changes-output.txt');
    fs.writeFileSync(outputFile, '');
    fs.writeFileSync(prFile, JSON.stringify([{ number: 1, state: 'open', base: { ref: 'main', repo: { full_name: repo } },
      head: { ref: branch, sha: commit, repo: { full_name: repo } } }]));
    const r = spawnSync(windows ? sh : 'bash', ['--noprofile', '--norc', '-eo', 'pipefail', '-s'], {
      cwd: mergeFixture, encoding: 'utf8', windowsHide: true, timeout: 20000,
      input: 'gh() { cat "$FIXTURE_PRS"; }\n' + step,
      env: { ...process.env, EVENT: 'push', BASE: '', GITHUB_REF: ref, RUNNER_TEMP: shellPath(tmp),
        GITHUB_REF_NAME: ref.slice('refs/heads/'.length), GITHUB_SHA: commit, GITHUB_REPOSITORY: repo,
        GITHUB_REPOSITORY_OWNER: 'fixture', FIXTURE_PRS: shellPath(prFile),
        GITHUB_STEP_SUMMARY: shellPath(path.join(tmp, 'changes-summary.txt')), GITHUB_OUTPUT: shellPath(outputFile) },
    });
    assert.ifError(r.error);
    assert.equal(r.status, status, r.stdout + r.stderr);
    assert.match(r.stdout, detail);
    const output = ['main_sha=' + conflictRight];
    if (status === 0) output.push('pr_head_sha=' + prHeadSha, plan, 'godot=' + godot);
    assert.equal(fs.readFileSync(outputFile, 'utf8').trim(), output.join('\n'));
  }
  const branchRef = 'refs/heads/' + branch;
  classify(conflictRight, 'refs/heads/main', 0, '', 'true', /Running on main/);
  // Issue 2383: the plan lines come from tools/ci/select_checks.js on the merge-base diff.
  const tools = 'opus_job_head_tests,runner_cleanup_tests,opus_job_slots_tests,janitor_free_space_1739_tests,janitor_r455_tests,' +
    'runner_job_tests,janitor_r505_tests,helper_clone_tests,relay_push_tests,mirror_lock_tests,lane_tools_refresh_selftest';
  const bookkeeping = ',seat_facts_tests,retired_names_lint';
  const docsPlan = 'rules=false\nskip_rows=' + tools + ',r1_tests,naming_lint_game';
  classify(base, branchRef, 0, base, 'false', /Nothing ahead/, 'rules=false\nskip_rows=');
  classify(docs, branchRef, 0, docs, 'false', /Docs-only change/, docsPlan + bookkeeping);
  classify(findings, branchRef, 0, findings, 'false', /seat_facts_tests run: contrib\/opus\/FINDINGS\.md[^]*Docs-only change/, docsPlan + ',retired_names_lint');
  classify(left, branchRef, 0, left, 'true', /rules jobs skipped[^]*Code changed/, 'rules=false\nskip_rows=' + tools + ',r1_tests' + bookkeeping);
  classify(conflictLeft, branchRef, 1, '', '', /CONFLICT.*ordinary\.txt/);
}
// No recorded times at all (a fresh check, or the file gone): still every check exactly once.
cover(wfCount, { GODOT_CHECKS_TIMES: shellPath(path.join(tmp, 'missing_times.txt')) });
// Issue 4408 (Astra on PR 4411): a relative times path means the same file to the shard plan and to the list proof.
// Naming no real check runs the whole script without an engine.
{
  const doubled = path.join(tmp, 'doubled_times.txt'), name = path.posix.basename(scriptOf(headless.find(l => l.split('|')[2] === '-')), '.gd');
  fs.writeFileSync(doubled, (name + ' 23\n').repeat(2));
  const proof = times => shell([SCRIPT, 'no_such_check'], planEnv('1/1', { GODOT_CHECKS_PLAN: '', GODOT_CHECKS_TIMES: shellPath(times) }));
  const absolute = proof(doubled), relative = proof(path.relative(path.join(ROOT, 'godot'), doubled));
  for (const r of [absolute, relative]) {
    assert.equal(r.status, 1, r.out);
    assert.match(r.out, new RegExp('list: FAIL, [^\\n]*names a check twice[^\\n]*:\\r?\\n    ' + name + '\\r?\\n'));
    assert.match(r.out, /^Ran 0 headless/m);
  }
  const seconds = r => /about (\d+) s by the recorded times/.exec(r.out)[1];
  assert.equal(seconds(relative), seconds(absolute), 'the plan reads the same file both ways');
}

// Balance at the workflow's count by the recorded times: no shard more than 25% over the even share,
// and Shard 1 carries the +40 s virtual base weight for list-proof, bot_battle.gd and campaign reads (issue 4360).
const first = plan('1/' + wfCount);
assert.equal(first.status, 0, first.out);
const total = est.reduce((a, b) => a + b, 0);
assert.ok(est.length === wfCount && total > 0, 'no load estimate was written');
est.forEach((t, i) => assert.ok(t <= 1.25 * total / wfCount, 'shard ' + (i + 1) + ' is planned for ' + t + ' s of ' + total + ' s'));
if (wfCount > 1) {
  const othersMax = Math.max(...est.slice(1));
  const othersMin = Math.min(...est.slice(1));
  assert.ok(est[0] < othersMin, `shard 1 (${est[0]} s) should be lighter than shards 2..${wfCount} (${othersMin}..${othersMax} s) due to +40 s virtual base`);
  assert.ok(Math.abs((est[0] + 40) - othersMax) <= 20, `shard 1 + 40 s (${est[0] + 40} s) should balance against other shards (${othersMin}..${othersMax} s)`);
}
assert.match(wf, /GODOT_SHARD_JOBS: 3/, 'checks.yml must pass GODOT_SHARD_JOBS: 3 to headless game shards');

const repeat = plan('1/' + wfCount, { GODOT_CHECKS_BUDGET: '1' });
assert.equal(repeat.status, 0, repeat.out);
assert.match(repeat.out, new RegExp('budget raised to ' + Math.min(1080, Math.ceil(est[0] * 1.15)) + ' s'));
assert.deepEqual(planRows(repeat.stdout), planRows(first.stdout));
const rolledBudget = String(Math.max(1, Math.min(600, total - 1)));
const rolled = plan('1/1', { GODOT_CHECKS_BUDGET: rolledBudget });
assert.equal(rolled.status, 0, rolled.out);
assert.match(rolled.out, new RegExp('budget raised to ' + Math.min(1080, Math.ceil(total * 1.15)) + ' s'));

// Bad SHARD values fail before anything runs.
['0/3', '4/3', 'x/3', '2', '1/', '/3'].forEach(v => {
  const r = plan(v);
  assert.notEqual(r.status, 0, 'SHARD=' + v + ' must fail');
  assert.match(r.out, /FAIL: SHARD/);
});
for (const budget of ['0', 'oops']) {
  const r = plan('1/' + wfCount, { GODOT_CHECKS_BUDGET: budget });
  assert.equal(r.status, 2, r.out);
  assert.match(r.out, /FAIL: GODOT_CHECKS_BUDGET/);
}
for (const badJobs of ['0', 'oops', '-1']) {
  const r = plan('1/' + wfCount, { GODOT_SHARD_JOBS: badJobs });
  assert.equal(r.status, 2, r.out);
  assert.match(r.out, /FAIL: GODOT_SHARD_JOBS/);
}

// Artoo on PR 1615: a short, doubled or out-of-range plan stops the run before any check, and never reads as PASS.
[['$d', 'a dropped line'], ['1d', 'a dropped first line'], ['1p', 'a doubled line'], ['1s/^[0-9]*|/9|/', 'shard 9 of ' + wfCount],
 ['1,$d', 'an empty plan']].forEach(([edit, what]) => {
  for (let i = 1; i <= wfCount; i++) {
    const r = plan(i + '/' + wfCount, { GODOT_CHECKS_PLAN_EDIT: edit });
    assert.equal(r.status, 1, 'a plan with ' + what + ' must fail shard ' + i + ':\n' + r.out);
    assert.match(r.out, /FAIL: the shard plan is broken/);
    assert.doesNotMatch(r.out, /^PASS/m);
  }
});

function scratchRoot(r, label = 'scratch') {
  const match = new RegExp('^  ' + label + ': (.+)$', 'm').exec(r.stdout);
  assert.ok(match, r.out);
  return path.normalize(match[1]);
}

function assertPlan(r, base) {
  assert.equal(r.status, 0, r.out);
  assert.equal(path.dirname(scratchRoot(r)), path.normalize(base), r.out);
  assert.deepEqual(planRows(r.stdout), planRows(first.stdout), 'each invocation prints the complete plan on stdout');
}

assert.ok(!fs.existsSync(scratchRoot(first)), 'plan-only calls must clean up their own scratch');

const notDirectory = path.join(tmp, 'file-not-directory');
fs.writeFileSync(notDirectory, 'sentinel');
const fallback = fs.mkdtempSync(path.join(tmp, 'fallback-'));
const unusablePrimary = { RUNNER_TEMP: notDirectory, TMPDIR: notDirectory, TEMP: notDirectory, TMP: fallback };
assertPlan(plan('1/' + wfCount, unusablePrimary), fallback);
assert.deepEqual(fs.readdirSync(fallback), [], 'a successful fallback plan must clean up');
assert.equal(fs.readFileSync(notDirectory, 'utf8'), 'sentinel');
if (windows) {
  const noScratch = plan('1/' + wfCount, { ...unusablePrimary, TMP: notDirectory, USERPROFILE: notDirectory });
  assert.equal(noScratch.status, 1, noScratch.out);
  assert.match(noScratch.out, /^FAIL: could not prepare Godot check scratch space\./m);
  assert.doesNotMatch(noScratch.out, /^PASS/m);
}

// Three workers (default GODOT_SHARD_JOBS=3) must overlap with distinct protected profile paths, then report a capped failure excerpt in list order.
const fake = path.join(tmp, 'fake godot');
fs.writeFileSync(fake, `#!/bin/sh
case "$*" in
  *res://main/test/title_settings_test.gd*) name=title_settings_test; peers="title_continue_test save_test" ;;
  *res://main/test/title_continue_test.gd*) name=title_continue_test; peers="title_settings_test save_test" ;;
  *res://campaign/test/save_test.gd*) name=save_test; peers="title_settings_test title_continue_test" ;;
  *) exit 2 ;;
esac
case "$APPDATA" in */godot_checks/xdg/"$name") ;; *) echo "FAIL: wrong profile for $name"; exit 1 ;; esac
touch "$APPDATA/ready" || exit 1
i=0
while true; do
  all=1
  for p in $peers; do
    [ -f "$APPDATA/../$p/ready" ] || all=0
  done
  [ "$all" -eq 1 ] && break
  if [ "$i" -ge 10 ]; then echo "FAIL: 3 workers did not overlap"; exit 1; fi
  i=$((i + 1)); sleep 1
done
if [ "$name" != title_settings_test ]; then exit 0; fi
echo 'ERROR: placeholder hull: unwanted'
for i in 1 2 3 4 5 6 7 8 9; do echo "ERROR: incidental $i"; done
echo 'FAIL: late assertion detail'
echo 'title settings: FAIL (1)'
exit 1
`);
fs.chmodSync(fake, 0o755);
const guarded = ['title_continue_test', 'title_settings_test'];
const failure = shell([SCRIPT, ...guarded, 'save_test'], { ...process.env, GODOT: shellPath(fake), SHARD: '1/1', GODOT_CHECKS_PLAN: '0', RUNNER_TEMP: tmp });
assert.equal(failure.status, 1, failure.out);
assert.match(failure.out, /^  title_continue_test: PASS/m);
assert.match(failure.out, /^  save_test: PASS/m);
assert.match(failure.out, /^  title_settings_test: FAIL/m);
assert.ok(failure.out.indexOf('  title_settings_test: FAIL') < failure.out.indexOf('  title_continue_test: PASS'), failure.out);
assert.match(failure.out, /^    FAIL: late assertion detail/m);
assert.doesNotMatch(failure.out, /placeholder hull:|^PASS:/m);
assert.equal(failure.out.split(/\r?\n/).filter(l => l.startsWith('    ')).length, 8, failure.out);
const failed = scratchRoot(failure, 'scratch kept');
assert.equal(failed, scratchRoot(failure));
const failedWork = path.join(failed, 'godot_checks');
assert.match(fs.readFileSync(path.join(failedWork, 'logs/title_settings_test.log'), 'utf8'), /placeholder hull: unwanted/);
assert.ok(fs.existsSync(path.join(failedWork, 'xdg/title_settings_test/ready')), 'the failed check profile must remain');
assert.doesNotMatch(failure.out, /crash tail/);
assert.match(failure.out, /^    title settings: FAIL \(1\)$/m);

// Issue 4463: one worker starts the checks longest first (10 s with no recorded time), and the report keeps list order.
{
  const seconds = { title_continue_test: 90, save_test: 40, title_settings_test: 3 }; // the fourth check has no time
  const names = [...Object.keys(seconds), 'crowded_fight_2760_check'];
  const listed = headless.map(l => path.posix.basename(scriptOf(l), '.gd')).filter(name => names.includes(name));
  const longestFirst = ['title_continue_test', 'save_test', 'crowded_fight_2760_check', 'title_settings_test'];
  assert.equal(listed.length, names.length, 'every ordering fixture must be a headless check');
  assert.notDeepEqual(listed, longestFirst, 'the fixture must tell list order from longest first');
  const times = path.join(tmp, 'order_times.txt'), started = path.join(tmp, 'started.txt');
  fs.writeFileSync(times, Object.entries(seconds).map(([name, s]) => name + ' ' + s + '\n').join(''));
  const engine = path.join(tmp, 'ordering godot');
  fs.writeFileSync(engine, '#!/bin/sh\necho "${APPDATA##*/}" >> "$PROOF_STARTED"\n', { mode: 0o755 });
  const r = shell([SCRIPT, ...names], { ...process.env, GODOT: shellPath(engine), SHARD: '1/1', GODOT_CHECKS_PLAN: '0',
    GODOT_SHARD_JOBS: '1', GODOT_CHECKS_TIMES: shellPath(times), RUNNER_TEMP: tmp, PROOF_STARTED: shellPath(started) });
  assert.equal(r.status, 0, r.out);
  assert.deepEqual(fs.readFileSync(started, 'utf8').trim().split(/\r?\n/), longestFirst, 'the longest checks start first');
  assert.deepEqual([...r.stdout.matchAll(/^  (\S+): PASS \(\d+ s\)/gm)].map(match => match[1]), listed, 'the report keeps list order');
  console.log('PASS godot_shard_tests: longest checks start first and the report keeps list order');
}

// Refs #4083. Exercise the worker and its exit handling without waiting for a real timeout.
const diagnosticEngine = path.join(tmp, 'diagnostic godot');
fs.writeFileSync(diagnosticEngine, `#!/bin/sh
case "$DIAGNOSTIC" in
  crowded)
    for i in 1 2 3 4 5 6 7 8 9; do echo "ERROR: incidental $i"; done
    for i in 1 2 3 4 5 6 7 8 9; do echo "MISS camera $i"; done
    echo 'PASS final camera'
    echo 'ERROR: placeholder hull: unwanted'
    ;;
  cascade)
    echo 'SCRIPT ERROR: invalid call'
    for i in 1 2 3 4 5 6 7 8 9 10; do echo "FAIL cascade $i"; done
    ;;
  timeout)
    echo 'starting slow scene'
    echo 'last loaded ship'
    exit 124 ;;
  plain)
    for i in 1 2 3 4 5; do echo "context $i"; done ;;
esac
exit 1
`, { mode: 0o755 });
function excerpt(kind) {
  const r = shell([SCRIPT, 'crowded_fight_2760_check'], {
    ...process.env, GODOT: shellPath(diagnosticEngine), SHARD: '1/1', GODOT_CHECKS_PLAN: '0',
    RUNNER_TEMP: tmp, DIAGNOSTIC: kind,
  });
  assert.equal(r.status, 1, r.out);
  assert.match(r.out, kind === 'timeout' ? /crowded_fight_2760_check: FAIL \(time limit/ :
    kind === 'cascade' ? /crowded_fight_2760_check: FAIL \(exit code 1, 1 SCRIPT ERROR line\(s\)\)/ :
    /crowded_fight_2760_check: FAIL \(exit code 1\)/);
  return r.stdout.split(/\r?\n/).filter(line => line.startsWith('    ')).map(line => line.trim());
}
const crowded = excerpt('crowded');
assert.equal(crowded.length, 8);
assert.deepEqual(crowded.slice(0, 5), [1, 2, 3, 4, 5].map(i => 'MISS camera ' + i),
  'early incidental errors cannot crowd out specific misses');
assert.deepEqual(crowded.slice(-3), ['MISS camera 8', 'MISS camera 9', 'PASS final camera']);
const cascade = excerpt('cascade');
assert.equal(cascade.length, 8);
assert.equal(cascade[0], 'SCRIPT ERROR: invalid call');
assert.equal(cascade.at(-1), 'FAIL cascade 10');
assert.deepEqual(excerpt('timeout'), ['starting slow scene', 'last loaded ship']);
assert.deepEqual(excerpt('plain'), ['context 3', 'context 4', 'context 5']);
console.log('PASS godot_shard_tests: bounded FAIL and MISS, noisy logs, timeout and fallback tail');

// A signal exit must surface exactly the last 80 lines, with the full log still in the kept logs folder.
const crashEngine = path.join(tmp, 'crashing godot');
fs.writeFileSync(crashEngine, `#!/bin/sh
i=1
while [ "$i" -le 85 ]; do
  printf 'fixture backtrace frame %s\\n' "$i" >&2
  i=$((i + 1))
done
exit "$PROOF_CRASH_EXIT"
`, { mode: 0o755 });
const frames = Array.from({ length: 85 }, (_, i) => `fixture backtrace frame ${i + 1}`);
const tail = frames.slice(-80).map(line => '    ' + line);
const backtrace = output => output.split(/\r?\n/).filter(line => line.includes('fixture backtrace frame '));
for (const code of [134, 139]) {
  const summary = path.join(tmp, `crash-${code}-summary.md`);
  fs.writeFileSync(summary, '');
  const r = shell([SCRIPT, 'title_settings_test'], {
    ...process.env, GODOT: shellPath(crashEngine), SHARD: '1/1', GODOT_CHECKS_PLAN: '0', RUNNER_TEMP: tmp,
    GITHUB_STEP_SUMMARY: shellPath(summary), PROOF_CRASH_EXIT: String(code),
  });
  assert.equal(r.status, 1, r.out);
  assert.ok(r.stdout.includes(`  title_settings_test: FAIL (exit code ${code})\n    crash tail (last 80 log lines):\n`), r.out);
  assert.deepEqual(backtrace(r.stdout), tail);
  const summaryText = fs.readFileSync(summary, 'utf8');
  assert.match(summaryText, /^#### title_settings_test crash tail$/m);
  assert.deepEqual(backtrace(summaryText), tail);
  const kept = scratchRoot(r, 'scratch kept');
  const log = path.join(kept, 'godot_checks/logs/title_settings_test.log');
  assert.match(shellPath(path.relative(tmp, log)), /^godot_checks-[^/]+\/godot_checks\/logs\/title_settings_test\.log$/);
  assert.deepEqual(backtrace(fs.readFileSync(log, 'utf8')), frames);
}
console.log('PASS godot_shard_tests: signal exits print an 80-line crash tail in the shard and summary and keep the full log');

// Issue 4490: a terminal wrapper keeps the text an aborting engine still holds in its C output buffer.
{
  const runEngine = (label, engineBody, tools) => {
    const bin = fs.mkdtempSync(path.join(tmp, 'pty-bin-'));
    for (const [name, body] of Object.entries(tools)) fs.writeFileSync(path.join(bin, name), '#!/bin/sh\n' + body, { mode: 0o755 });
    const engine = path.join(tmp, `${label} 'quoted' $(exit 9) godot`);
    fs.writeFileSync(engine, '#!/bin/sh\n' + engineBody, { mode: 0o755 });
    const r = shell(['-c', 'PATH="$(cd "$PROOF_BIN" && pwd):$PATH" exec sh "$@"', 'sh', shellPath(SCRIPT), 'title_settings_test'], {
      ...process.env, GODOT: shellPath(engine), SHARD: '1/1', GODOT_CHECKS_PLAN: '0', RUNNER_TEMP: tmp, PROOF_BIN: shellPath(bin),
    });
    assert.equal(r.status, 1, r.out);
    const logs = path.join(scratchRoot(r, 'scratch kept'), 'godot_checks/logs');
    assert.ok(!fs.existsSync(path.join(logs, 'title_settings_test.tty')), 'the raw terminal copy must be removed');
    return { out: r.out, log: fs.readFileSync(path.join(logs, 'title_settings_test.log'), 'utf8') };
  };
  // Stand-ins prove the quoting, clean text and exit code on every system.
  const wrapped = runEngine('wrapped', `printf 'wrapper:%s\\n\\033[0;91mERROR:\\033[0m %s\\n' "$PROOF_PTY" "$*"\nexit 134\n`, {
    uname: 'echo Linux\n',
    script: `[ "$1 $3" = '-qec /dev/null' ] || exit 2
PROOF_PTY=used sh -c "$2" > "$0.out" 2>&1; code=$?
sed 's/$/\\r/' "$0.out"; exit "$code"
`,
  });
  assert.match(wrapped.out, /title_settings_test: FAIL \(exit code 134\)/);
  assert.match(wrapped.log, /^wrapper:used\nERROR: --log-file .* --script res:\/\/main\/test\/title_settings_test\.gd\n$/);

  // The real thing: C printf, then abort(). Without a working script the same text is lost, so this proves the wrapper matters.
  if (process.platform === 'linux') {
    const works = spawnSync('script', ['-qec', 'exit 7', '/dev/null'], { stdio: 'ignore' }).status === 7;
    assert.ok(works || !process.env.GITHUB_ACTIONS, 'hosted Linux must have a working script command');
    const abort = `exec python3 -E -c 'import ctypes, os; ctypes.CDLL(None).printf(b"CRASH_MARK\\n"); os.abort()'\n`;
    const bare = runEngine('bare', abort, { script: 'exit 1\n' });
    assert.match(bare.out, /FAIL \(exit code 134\)/);
    assert.doesNotMatch(bare.log, /CRASH_MARK/);
    if (works) {
      const kept = runEngine('kept', abort, {});
      assert.match(kept.out, /FAIL \(exit code 134\)\n    crash tail \(last 80 log lines\):\n    CRASH_MARK\n/);
      // SIGALRM is how timeout reaches its own limit.
      const late = runEngine('late', 'echo last line\nkill -ALRM "$PPID"\nsleep 20\n', {});
      assert.match(late.out, /FAIL \(time limit \(\d+ s\)\)\n    last line\n/);
      console.log('PASS godot_shard_tests: a real Linux terminal keeps text printed before abort(), exit 134 and the time limit');
    }
  }
  console.log('PASS godot_shard_tests: the terminal wrapper keeps quoting, clean output and exit codes, with a fallback');
}

// The standing checks do not install Godot. With GODOT set, --onboarding also runs the real engine against a custom temp.
if (process.argv.includes('--onboarding')) {
  assert.ok(process.env.GODOT, 'set GODOT to the Godot console executable for --onboarding');
  const customTemp = fs.mkdtempSync(path.join(tmp, 'custom engine temp '));
  const env = { ...process.env, SHARD: '1/1', GODOT_CHECKS_PLAN: '0', RUNNER_TEMP: tmp, TMPDIR: customTemp };
  if (windows) Object.assign(env, { TEMP: customTemp, TMP: customTemp });
  const probeRun = spawnSync(env.GODOT, ['--headless', '--path', 'godot', '--script', 'res://tools/ci/print_temp_dir.gd'], {
    cwd: ROOT, env: { ...env, APPDATA: tmp, XDG_DATA_HOME: tmp }, encoding: 'utf8', windowsHide: true, timeout: 20000,
  });
  assert.ifError(probeRun.error);
  assert.equal(probeRun.status, 0, probeRun.stderr);
  const probe = probeRun.stdout;
  const actual = /^GODOT_TEMP_DIR=(.+)\r?$/m.exec(probe);
  assert.ok(actual, probe);
  // Godot on Windows follows TEMP; Godot 4.7 on Linux ignores TMPDIR and reports /tmp. Either way the runner must put the
  // onboarding alias under the root Godot itself reports, so check that root, not the one this fixture asked for.
  const godotTemp = path.normalize(actual[1].trimEnd());
  assert.ok(path.isAbsolute(godotTemp), probe);
  if (windows) assert.equal(godotTemp.toLowerCase(), path.normalize(customTemp).toLowerCase());
  const aliasesBefore = fs.readdirSync(godotTemp).filter(entry => entry.startsWith('voidsworn-onboarding-ci-'));
  const before = fs.readdirSync(tmp);
  const r = shell([SCRIPT, 'onboarding_test', ...guarded], env);
  assert.equal(r.status, 0, r.out);
  for (const check of ['onboarding_test', ...guarded]) assert.match(r.out, new RegExp('^  ' + check + ': PASS', 'm'));
  assert.deepEqual(fs.readdirSync(tmp), before, 'successful runs must clean up their own scratch');
  const aliasesAfter = fs.readdirSync(godotTemp).filter(entry => entry.startsWith('voidsworn-onboarding-ci-'));
  assert.deepEqual(aliasesAfter, aliasesBefore, 'profile alias was left behind');
  console.log('PASS godot_shard_tests: real onboarding, title settings and Continue checks with a non-default TMPDIR');
}

// Hold both invocations inside the runner until their scratch can be inspected live.
const gateScript = `
: > "$PROOF_GATE/$PROOF_ID" || exit 1
i=0
while [ ! -f "$PROOF_GATE/release" ]; do
  [ "$i" -lt 20 ] || exit 1
  i=$((i + 1)); sleep 1
done
`;

async function overlap(shared, args, env) {
  const gate = fs.mkdtempSync(path.join(tmp, 'gate-'));
  const ids = ['first', 'second'];
  const runs = ids.map(id => new Promise(resolve => {
    const child = spawn(sh, args, { cwd: ROOT, windowsHide: true, env: { ...env, PROOF_GATE: shellPath(gate), PROOF_ID: id } });
    let stdout = '', stderr = '';
    child.stdout.setEncoding('utf8').on('data', data => { stdout += data; });
    child.stderr.setEncoding('utf8').on('data', data => { stderr += data; });
    child.on('error', error => { stderr += String(error); });
    child.on('close', status => resolve({ status, stdout, out: stdout + stderr }));
  }));
  const stop = Date.now() + 15000;
  while (!ids.every(id => fs.existsSync(path.join(gate, id))) && Date.now() < stop) await delay(25);
  const bothReady = ids.every(id => fs.existsSync(path.join(gate, id)));
  const liveRoots = fs.readdirSync(shared).filter(name => /^godot_checks-[a-z0-9]{6}$/i.test(name));
  fs.writeFileSync(path.join(gate, 'release'), '');
  const results = await Promise.all(runs);
  assert.ok(bothReady, 'both invocations must reach the barrier:\n' + results.map(r => r.out).join('\n'));
  assert.deepEqual(results.map(r => path.basename(scratchRoot(r))).sort(), liveRoots.sort());
  return results;
}

async function verifyConcurrentScratch() {
  // Artoo on PR 2223: two plan-only calls with the same malformed Windows temp path (PR 2220).
  if (windows) {
    const shared = fs.mkdtempSync(path.join(tmp, 'mangled path '));
    const mangled = shared.replace(/\\/g, () => '\\\\').replace(/\\\\/, '/');
    assert.notEqual(mangled, shared);
    const bin = fs.mkdtempSync(path.join(tmp, 'plan-bin-'));
    fs.writeFileSync(path.join(bin, 'sed'), `#!/bin/sh
if [ "$1" = -e ]; then
${gateScript}
fi
PATH=\${PATH#*:} exec sed "$@"
`, { mode: 0o755 });
    const env = planEnv('1/' + wfCount, { RUNNER_TEMP: mangled, GODOT_CHECKS_PLAN_EDIT: 'p;d', PROOF_BIN: shellPath(bin) });
    const runs = await overlap(shared, ['-c', 'PATH="$(cd "$PROOF_BIN" && pwd):$PATH" exec sh "$@"', 'sh', shellPath(SCRIPT)], env);
    for (const r of runs) assertPlan(r, shared);
    assert.deepEqual(fs.readdirSync(shared), [], 'both passing plan calls remove their own live scratch');
    console.log('PASS godot_shard_tests: overlapping malformed Windows temp plans, distinct live scratch and no leftovers');
  }

  // Run one pass and one exit-zero SCRIPT ERROR together, both falling back from an unusable primary.
  const shared = fs.mkdtempSync(path.join(tmp, 'shared-scratch-'));
  const engineTemp = fs.mkdtempSync(path.join(tmp, 'stub engine temp '));
  const fixture = fs.mkdtempSync(path.join(tmp, 'cleanup fixture '));
  const ci = path.join(fixture, 'godot/tools/ci');
  fs.mkdirSync(ci, { recursive: true });
  for (const file of ['run_checks.sh', 'check_scratch.js', 'print_temp_dir.gd']) {
    fs.copyFileSync(path.join(path.dirname(SCRIPT), file), path.join(ci, file));
  }
  fs.mkdirSync(path.join(fixture, 'tools/ci'), { recursive: true });
  fs.copyFileSync(REGISTRY, path.join(fixture, 'tools/ci/godot_registry.js'));
  const userdirLine = headless.find(l => l.split('|')[2] === 'userdir');
  assert.ok(userdirLine, 'need an onboarding check row');
  const script = path.join(fixture, 'godot', scriptOf(userdirLine));
  fs.mkdirSync(path.dirname(script), { recursive: true });
  fs.writeFileSync(script, '');
  fs.writeFileSync(path.join(ci, 'godot_checks.txt'), userdirLine + '\n');
  const stub = path.join(fixture, 'fake godot');
  fs.writeFileSync(stub, `#!/bin/sh
case "$*" in
  *res://tools/ci/print_temp_dir.gd*) printf 'GODOT_TEMP_DIR=%s\\n' "$PROOF_ENGINE_TEMP"; exit 0 ;;
esac
case "$APPDATA" in "$PROOF_ENGINE_TEMP"/voidsworn-onboarding-*/profile) ;; *) exit 2 ;; esac
printf 'profile proof\\n' > "$APPDATA/proof.txt" || exit 2
${gateScript}
echo 'CI_CHECK_SKIPPED: no real fixture was available'
if [ "$PROOF_ID" = second ]; then echo 'SCRIPT ERROR: fixture failed'; fi
`, { mode: 0o755 });
  const sentinel = path.join(shared, 'unrelated.txt');
  fs.writeFileSync(sentinel, 'keep');
  const env = {
    ...process.env, ...unusablePrimary, TMPDIR: shared, SHARD: '1/1', GODOT_CHECKS_PLAN: '0', GODOT_CHECKS_PLAN_EDIT: '',
    GODOT_CHECKS_TIMES: '', GODOT_CHECKS_BUDGET: '60', GODOT: shellPath(stub), PROOF_ENGINE_TEMP: shellPath(engineTemp),
  };
  const runner = shellPath(path.join(ci, 'run_checks.sh'));
  const [pass, fail] = await overlap(shared, [runner], { ...env, GITHUB_REF: 'refs/heads/codex/issue-2788' });
  assert.equal(pass.status, 0, pass.out);
  assert.match(pass.out, /: SKIPPED \(\d+ s\): no real fixture was available/);
  assert.match(pass.out, /^PASS: 0 headless Godot checks passed; 1 skipped\./m);
  assert.equal(fail.status, 1, fail.out);
  assert.match(fail.out, /^FAIL: 1 Godot check\(s\) failed\./m);
  const kept = scratchRoot(fail, 'scratch kept');
  assert.equal(kept, scratchRoot(fail));
  assert.equal(path.dirname(kept), shared);
  assert.deepEqual(fs.readdirSync(shared).sort(), [path.basename(kept), 'unrelated.txt'].sort());
  assert.equal(fs.readFileSync(sentinel, 'utf8'), 'keep');
  const work = path.join(kept, 'godot_checks');
  const name = path.basename(script, '.gd');
  assert.equal(fs.readFileSync(path.join(work, 'plan.txt'), 'utf8').trim(), '1|' + userdirLine);
  assert.match(fs.readFileSync(path.join(work, 'logs', name + '.log'), 'utf8'), /SCRIPT ERROR: fixture failed/);
  assert.equal(fs.readFileSync(path.join(work, 'xdg', name, 'proof.txt'), 'utf8').trim(), 'profile proof');
  assert.deepEqual(fs.readdirSync(engineTemp), [], 'only the temporary onboarding aliases are removed on both exits');

  const releasedGate = fs.mkdtempSync(path.join(tmp, 'released-gate-'));
  fs.writeFileSync(path.join(releasedGate, 'release'), '');
  const main = shell([runner], { ...env, PROOF_GATE: shellPath(releasedGate), PROOF_ID: 'main', GITHUB_REF: 'refs/heads/main' });
  assert.equal(main.status, 1, main.out);
  assert.match(main.out, /: FAIL \(skipped on main, \d+ s\): no real fixture was available/);
  assert.match(main.out, /^FAIL: 1 Godot check\(s\) failed\./m);
  assert.match(fs.readFileSync(path.join(scratchRoot(main, 'scratch kept'), 'godot_checks/logs', name + '.log'), 'utf8'),
    /CI_CHECK_SKIPPED: no real fixture was available/);
  console.log('PASS godot_shard_tests: a reported skip warns on a PR and fails on main');
}

verifyConcurrentScratch().then(() => {
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log('PASS godot_shard_tests: ' + headless.length + ' headless checks, legacy plans, old-branch budget, temp paths and pass-only cleanup; workflow uses ' + wfCount + ' shards at ' + est.join(', ') + ' s');
}).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
