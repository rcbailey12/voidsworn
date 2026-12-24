'use strict';
// Issue 4361 (R594): tools/ci/pr_preflight.js stops a PR from reaching blind reviewers until every machine row passes.
// A TEMP clone and its bare origin stand in for GitHub's Git side, and a fake gh answers the API reads.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const CLI = path.resolve(__dirname, '../../../tools/ci/pr_preflight.js');
const { REPO, cleanEnv, deliverTo, hostedChecks, inScope, preflight } = require(CLI);

// What run_all_checks.js or a Git hook exports must not send the local lint to another folder.
{
  const saved = { ...process.env };
  Object.assign(process.env, { VS_ROOT: 'elsewhere', GIT_DIR: 'elsewhere', GIT_INDEX_FILE: 'elsewhere' });
  const clean = cleanEnv({ PR_BODY: 'x' });
  for (const name of ['VS_ROOT', 'GIT_DIR', 'GIT_INDEX_FILE']) {
    assert.ok(!(name in clean), name);
    if (name in saved) process.env[name] = saved[name]; else delete process.env[name];
  }
  assert.equal(clean.PR_BODY, 'x');
}
// Shapes taken from real issues.
for (const [line, expected] of [
  ['godot/fx/, godot/tools/ci/godot_checks.txt', ['godot/fx/', 'godot/tools/ci/godot_checks.txt']],
  ['`AGENTS.md`, HANDOFF.md (optional 1-line pointer)', ['AGENTS.md', 'HANDOFF.md']],
  ['godot/audio/clips/**, and matching audio tests', ['godot/audio/clips/**']],
  ['.gitattributes, contrib/opus/tools/issue*/, tools/pc/jobs/*.bat', ['.gitattributes', 'contrib/opus/tools/issue*/', 'tools/pc/jobs/*.bat']],
  ['.github/workflows/auto_pr.yml.', ['.github/workflows/auto_pr.yml']],
]) assert.deepEqual(deliverTo('Owner: opus\nDeliver to: ' + line + '\r\nBase: main'), expected, line);
assert.deepEqual(deliverTo('**Deliver to:** docs/a.md\n\n## THIS IS THE JOB NOW\nDeliver to: docs/b.md\n\n## Later\nDeliver to: docs/c.md'), ['docs/b.md']);
assert.deepEqual(deliverTo('Deliver to: docs/a.md\n\n## THIS IS THE JOB NOW\nDo it.'), ['docs/a.md']);
for (const [bad, message] of [['', /no "Deliver to:"/], ['Deliver to: issue comment', /names no repo path/], ['Deliver to: **, */x, ../y, /etc/z', /names no repo path/],
  ['Deliver to: godot/fx/ but not godot/fx/fx.gd', /names an exception/]]) assert.throws(() => deliverTo(bad), message, bad);
for (const [file, rule, expected] of [
  ['godot/fx/a/b.gd', 'godot/fx/', true], ['godot/fx/a.gd', 'godot/fx', true], ['godot/fx2/a.gd', 'godot/fx', false],
  ['docs/A.md', 'docs/A.md', true], ['docs/AxmdB', 'docs/A.md', false], ['tools/pc/jobs/x.bat', 'tools/pc/jobs/*.bat', true],
  ['tools/pc/jobs/deep/x.bat', 'tools/pc/jobs/*.bat', false], ['a/b/c/d', 'a/**', true], ['a/issue12/x.js', 'a/issue*/', true],
  ['a/ai5_99_test.gd', 'a/ai5_<number>_test.gd', true], ['a/ai5_99_test.gd.uid', 'a/ai5_<number>_test.gd', false],
]) assert.equal(inScope(file, [rule]), expected, file + ' in ' + rule);

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'pr-preflight-'));
const cwd = path.join(tmp, 'clone');
const env = { ...process.env };
for (const name of Object.keys(env)) if (/^GIT_/i.test(name)) delete env[name];
const git = (...args) => execFileSync('git', args, { cwd, env, encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] }).trim();
const put = (file, text) => {
  fs.mkdirSync(path.dirname(path.join(cwd, file)), { recursive: true });
  fs.writeFileSync(path.join(cwd, file), text);
};
const send = (sha, branch) => git('push', '-q', '-f', 'origin', `${sha}:refs/heads/${branch}`);
const marker = '<!-- kept on refresh: notes and evidence below -->';
const branch = 'opus/issue-42';

try {
  fs.mkdirSync(cwd);
  git('init', '-q');
  git('config', 'user.name', 'Fixture');
  git('config', 'user.email', 'fixture@example.invalid');
  git('config', 'core.autocrlf', 'false');
  git('init', '-q', '--bare', path.join(tmp, 'origin.git'));
  git('remote', 'add', 'origin', path.join(tmp, 'origin.git'));
  const commit = message => { git('add', '-A'); git('commit', '-qm', message); return git('rev-parse', 'HEAD'); };
  put('tools/a.js', 'one\n');
  put('docs/note.md', 'one\n');
  const root = commit('Root');
  put('docs/note.md', 'main\n');
  const main = commit('Main');
  git('checkout', '-q', '--detach', root);
  put('tools/a.js', 'two\n');
  const head = commit('Work (Refs #42)');
  put('docs/note.md', 'clash\n');
  const clash = commit('Clash (Refs #42)');
  git('checkout', '-q', '--detach', head);
  send(main, 'main');
  send(head, branch);

  const run = (options = {}, args = {}) => {
    const { sha = head, state = 'open', source = REPO, ref = branch, body = marker + '\nRefs #42\n', scope = 'Deliver to: tools/',
      checks = { status: 'completed', conclusion: 'success' }, jobName = 'All checks', jobs = [], lint = () => assert.fail('the lint is not needed'),
      // What the PR says when it is read a second time.
      later = {}, comments = [], reviews = [] } = options;
    let pulls = 0;
    const asked = [];
    const gh = argv => {
      assert.deepEqual(argv.slice(0, 3), ['api', '--hostname', 'github.com']);
      assert.ok(!argv.includes('-X') && !argv.includes('-f') && !argv.includes('--input'), 'the gate only reads');
      const route = argv[3];
      asked.push(route);
      if (route === `repos/${REPO}/pulls/7`) return JSON.stringify({ state, body, base: { ref: 'main' }, head: { ref, sha, repo: { full_name: source } }, ...pulls++ ? later : {} });
      const posts = { [`repos/${REPO}/issues/7/comments?per_page=100`]: comments, [`repos/${REPO}/pulls/7/reviews?per_page=100`]: reviews }[route];
      if (posts) return JSON.stringify([posts.slice(0, 2), posts.slice(2)]);
      if (/\/issues\/\d+$/.test(route)) return JSON.stringify({ body: scope });
      if (route.includes('/workflows/checks.yml/runs?head_sha=' + head)) {
        return JSON.stringify({ workflow_runs: checks ? [{ id: 5, run_attempt: 2, head_sha: head, ...checks }] : [] });
      }
      if (route.endsWith('/actions/runs/5/attempts/2/jobs?per_page=100')) {
        return JSON.stringify([{ jobs }, { jobs: checks.status === 'completed' ? [{ name: jobName, head_sha: head, status: 'completed', conclusion: 'success' }] : [] }]);
      }
      throw new Error('HTTP 404 ' + route);
    };
    const result = preflight({ pr: '7', ...args }, { cwd, gh, lint });
    return { ...result, asked, failed: result.rows.filter(r => !r.ok).map(r => r.name), text: result.rows.map(r => r.detail).join('\n') };
  };

  const good = run();
  assert.deepEqual([good.ok, good.failed, good.sha, good.base], [true, [], head, main], good.text);
  assert.equal(good.rows.length, 8);
  assert.equal(good.rows.at(-1).name, 'still current');
  assert.ok(run({}, { sha: head }).ok);

  for (const [name, options, args, failed, message] of [
    ['closed PR', { state: 'closed' }, {}, ['pull request'], /is closed/],
    ['fork', { source: 'someone/voidsworn' }, {}, ['pull request'], /not in this repo/],
    ['PR behind its branch', { sha: root }, {}, ['head commit'], /PR says/],
    ['another head than expected', {}, { sha: main }, ['head commit'], /Expected/],
    ['marker on line 2', { body: 'Refs #42\n' + marker }, {}, ['PR body'], /line 1/],
    ['no body', { body: null }, {}, ['PR body'], /line 1/],
    ['dash and closing word', { body: marker + '\na \u2014 b\nFixes #42' }, {}, ['PR body'], /line 2.*line 3/],
    ['file out of scope', { scope: 'Deliver to: docs/' }, {}, ['scope'], /Outside issue 42 "Deliver to": tools\/a\.js/],
    ['issue without scope', { scope: 'Hello' }, {}, ['scope'], /no "Deliver to:"/],
    ['red checks', { checks: { status: 'completed', conclusion: 'failure' } }, {}, ['checks'], /failed or was cancelled/],
    ['cancelled checks', { checks: { status: 'completed', conclusion: 'cancelled' } }, {}, ['checks'], /failed or was cancelled/],
    ['green run with no All checks job', { jobName: 'Other' }, {}, ['checks'], /failed or was cancelled/],
    ['checks running, lint red', { checks: { status: 'in_progress' }, lint: () => 'EM-DASH' }, {}, ['checks'], /pending.*EM-DASH/],
    ['no checks yet, lint red', { checks: null, lint: () => 'WIRED' }, {}, ['checks'], /none.*WIRED/],
    ['two faults at once', { body: '', scope: 'Deliver to: docs/' }, {}, ['PR body', 'scope'], /Outside/],
  ]) {
    const result = run(options, args);
    assert.equal(result.ok, false, name);
    assert.deepEqual(result.failed.filter(row => !failed.includes(row) && !['merges cleanly', 'scope', 'checks'].includes(row)), [], name);
    for (const row of failed) assert.ok(result.failed.includes(row), name + ' fails ' + row + '\n' + result.text);
    assert.match(result.text.replace(/\n/g, ' '), message, name);
  }
  // Issue 4426 (R597): a PR that still fails at round 4 waits for the Board Chair.
  const post = (body, at, date = 'created_at') => ({ user: { login: 'rcbailey12' }, body, [date]: `2026-12-24T${at}:00:00Z` });
  const fix = (round, date) => post(`Astra blind review R${round}: FIX FIRST at ${String(round).repeat(40)}`, '0' + round, date), rounds = [fix(1), fix(2), fix(3)];
  for (let n = 0; n < 4; n++) assert.ok(run({ comments: rounds.slice(0, n) }).ok, 'round ' + n);
  for (const options of [{ comments: [...rounds, fix(4)] }, { comments: rounds, reviews: [fix(4, 'submitted_at')] }, { comments: [post('Chair Gate: cleared, split', '03'), fix(4)] },
    // R1 on PR 4428: rounds the gate missed, and comments that cleared it but were no ruling.
    { comments: [fix(2), fix(3), post('Neon (review): FIX FIRST at ' + '4'.repeat(40), '04')] }, { comments: [post('Astra blind review Round 4: FIX FIRST', '04')] },
    ...['> Board Chair: R3 ruling, split', '~~Board Chair: cleared, split~~', 'Board Chair: waiting on invariant and fuzzer', 'Chair Gate: STOP, split this PR'].map(text => ({ comments: [fix(4), post(text, '04')] }))]) {
    const gated = run(options);
    assert.deepEqual([gated.ok, gated.failed], [false, ['review rounds']], gated.text);
    assert.match(gated.text, /ROUND 4 CHAIR GATE \(R597\): PR has reached round 4 with FIX FIRST; Board Chair must enforce one root-cause invariant \+ fuzzer or split the PR before continuing/);
    assert.ok(run({ ...options, comments: [...options.comments, post('Chair Gate: cleared after the R4 FIX FIRST, one invariant with a fuzzer', '05')] }).ok, 'cleared');
  }
  {
    const comments = [...rounds], result = run({ comments, checks: { status: 'queued' }, lint: () => { comments.push(fix(4)); return ''; } });
    assert.deepEqual([result.ok, result.failed], [false, ['still current']], 'round 4 fails during the check\n' + result.text);
  }
  // While hosted checks run, a green local lint at the exact head is enough. A different checkout proves nothing.
  const seen = [];
  assert.ok(run({ checks: { status: 'queued' }, lint: (...args) => { seen.push(args); return ''; } }).ok);
  assert.deepEqual(seen, [[main, marker + '\nRefs #42\n']]);
  git('checkout', '-q', '--detach', main);
  assert.match(run({ checks: null }).text, /Check out/);
  git('checkout', '-q', '--detach', head);

  // R12 on PR 4364: the head, the base or the PR changes while the rows run. Every row before the last one passed.
  const repo = { full_name: REPO };
  for (const [name, change, message, options = {}] of [
    ['a push', () => send(clash, branch), new RegExp(`head moved from ${head} to ${clash}`), { later: { head: { ref: branch, sha: clash, repo } } }],
    ['a push the API does not show yet', () => send(clash, branch), new RegExp(`head moved from ${head} to ${clash}`)],
    ['a push only the API shows', () => {}, new RegExp(`head moved from ${head} to ${clash}`), { later: { head: { ref: branch, sha: clash, repo } } }],
    ['a deleted branch', () => git('push', '-q', 'origin', ':refs/heads/' + branch), /head moved from .* to nothing/],
    ['a new main', () => send(head, 'main'), new RegExp(`base moved from main at ${main} to main at ${head}`)],
    ['a retarget', () => {}, /base moved from main at .* to other/, { later: { base: { ref: 'other' } } }],
    ['a close', () => {}, /is now closed/, { later: { state: 'closed' } }],
    ['a cleared PR body', () => {}, /line 1/, { later: { body: '' } }],
    ['a PR body with no text', () => {}, /line 1/, { later: { body: null } }],
    ['a closing word added to the PR body', () => {}, /line 2/, { later: { body: marker + '\nFixes #42' } }],
    ['an unreadable PR', () => {}, /./, { later: { head: null } }],
  ]) {
    const result = run({ checks: { status: 'queued' }, lint: () => { change(); return ''; }, ...options });
    assert.deepEqual([result.ok, result.failed], [false, ['still current']], name + '\n' + result.text);
    assert.match(result.rows.at(-1).detail, message, name);
    if (/=> (?:send|git)/.test(change)) { send(main, 'main'); send(head, branch); }
  }
  assert.ok(run({ checks: { status: 'queued' }, lint: () => '', later: { body: marker + '\nRefs #42\n\nMore notes.' } }).ok);
  // R16 on PR 4364: the hosted checks change while the local lint runs, and nothing else does.
  for (const [conclusion, ok] of [['failure', false], ['cancelled', false], ['timed_out', false], ['success', true]]) {
    const checks = { status: 'queued' };
    const result = run({ checks, lint: () => { Object.assign(checks, { status: 'completed', conclusion }); return ''; } });
    assert.deepEqual([result.ok, result.failed], [ok, ok ? [] : ['still current']], conclusion + '\n' + result.text);
    assert.match(result.rows.at(-1).detail, ok ? /All checks is green/ : /failed or was cancelled at the head during this check/, conclusion);
  }
  // R17 on PR 4364: one job has failed while the others still run. All checks can no longer pass.
  const job = (conclusion, more = {}) => ({ name: 'Standing checks (3 of 4)', head_sha: head, status: 'completed', conclusion, ...more });
  const early = jobs => run({ checks: { status: 'in_progress' }, jobs: [job('success'), ...jobs, job(null, { status: 'in_progress' })], lint: () => '' });
  for (const conclusion of ['failure', 'cancelled', 'timed_out', 'action_required', 'neutral', 'stale']) {
    const result = early([job(conclusion)]);
    assert.deepEqual([result.ok, result.failed], [false, ['checks']], conclusion + '\n' + result.text);
    assert.match(result.text, /failed or was cancelled/, conclusion);
  }
  for (const jobs of [[], [job('skipped')], [job('failure', { head_sha: root })]]) assert.ok(early(jobs).ok, JSON.stringify(jobs));
  const late = [];
  const midway = run({ checks: { status: 'in_progress' }, jobs: late, lint: () => { late.push(job('failure')); return ''; } });
  assert.deepEqual([midway.ok, midway.failed], [false, ['still current']], midway.text);
  // A green run started again leaves no green lint to fall back on.
  let reads = 0;
  const rerun = run({ checks: { get status() { return reads++ < 2 ? 'completed' : 'queued'; }, conclusion: 'success' } });
  assert.deepEqual([rerun.ok, rerun.failed], [false, ['still current']], rerun.text);
  assert.match(rerun.rows.at(-1).detail, /was green and is now pending/);

  // A branch with no issue number needs --issue.
  send(head, 'claude/project-thread-x');
  assert.match(run({ ref: 'claude/project-thread-x' }).text, /Pass --issue N/);
  const named = run({ ref: 'claude/project-thread-x' }, { issue: '99' });
  assert.ok(named.ok && named.asked.includes(`repos/${REPO}/issues/99`), named.text);

  // A conflict with main, seen from the live remote.
  send(clash, branch);
  const conflicted = run({ sha: clash, scope: 'Deliver to: tools/, docs/', checks: null, lint: () => '' });
  assert.ok(conflicted.failed.includes('merges cleanly'), conflicted.text);
  assert.match(conflicted.text, /Conflicts with main in docs\/note\.md/);

  for (const args of [{ pr: '0' }, { pr: '7; x' }, { pr: '7', issue: 'x' }, { pr: '7', sha: 'abc' }]) assert.throws(() => preflight(args, { cwd }), /Expected --pr/);
  assert.equal(hostedChecks(() => ({ message: 'Not Found' }), head, branch), 'none');
  const usage = spawnSync(process.execPath, [CLI, '--json'], { encoding: 'utf8', windowsHide: true });
  assert.equal(usage.status, 1);
  assert.equal(JSON.parse(usage.stdout).ok, false);
  assert.equal(usage.stderr, '');
  console.log('PASS pr_preflight_tests: head, merge, body, scope, review rounds and checks rows each fail closed, and nothing is written');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 });
}
