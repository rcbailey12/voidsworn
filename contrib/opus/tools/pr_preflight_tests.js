'use strict';
// Issue 4361 (R594): tools/ci/pr_preflight.js stops a PR from reaching blind reviewers until every machine row passes.
// A TEMP clone and its bare origin stand in for GitHub's Git side, and a fake gh answers the API reads.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const CLI = path.resolve(__dirname, '../../../tools/ci/pr_preflight.js');
const { REPO, cleanEnv, deliverTo, dispatchLines, hostedChecks, inScope, preflight, report } = require(CLI);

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
  // Issue 4426 (R597): a PR that keeps failing waits for the Board Chair, from the third failed round on (issue 4736).
  const post = (body, at, date = 'created_at') => ({ user: { login: 'rcbailey12' }, body, [date]: `2026-12-24T${at}:00:00Z` });
  const fix = (round, date) => post(`Astra blind review R${round}: FIX FIRST at ${String(round).repeat(40)}`, '0' + round, date), rounds = [fix(1), fix(2)];
  for (let n = 0; n < 3; n++) assert.ok(run({ comments: rounds.slice(0, n) }).ok, 'round ' + n);
  const chairTag = (action, round, at = head) => `<!-- vs-chair action=${action} round=${round} at=${at} -->`;
  for (const [n, options] of [{ comments: [...rounds, fix(3)] }, { comments: rounds, reviews: [fix(3, 'submitted_at')] }, { comments: [...rounds, fix(3), fix(4)] }, { comments: [post('Chair Gate: cleared, split', '03'), fix(4)] }, { comments: [...rounds, fix(3), post('Chair Gate: cleared\n\n' + chairTag('clear', 3), '03'), fix(4)] },
    // R1 on PR 4428: rounds the gate missed, and comments that cleared it but were no ruling.
    { comments: [fix(2), fix(3), post('Neon (review): FIX FIRST at ' + '4'.repeat(40), '04')] }, { comments: [post('Astra blind review Round 4: FIX FIRST', '04')] },
    ...['> Board Chair: R3 ruling, split', '~~Board Chair: cleared, split~~', 'Board Chair: waiting on invariant and fuzzer', 'Chair Gate: STOP, split this PR'].map(text => ({ comments: [fix(4), post(text, '04')] }))].entries()) {
    const gated = run(options);
    assert.deepEqual([gated.ok, gated.failed], [false, ['review rounds']], gated.text);
    assert.match(gated.text, /R3 SPLIT-FIRST CHAIR GATE \(R597\): PR has reached round [34] with FIX FIRST; Board Chair must split the PR, or enforce one root-cause invariant \+ fuzzer, before continuing\. To clear it, .*<!-- vs-chair action=clear round=[34] at=[0-9a-f]{40} -->$/m);
    assert.doesNotMatch(gated.text, /CHAIR HOLD/);
    const printed = /<!-- vs-chair .*-->$/m.exec(gated.text)[0];
    assert.deepEqual([gated.dispatch.seats, dispatchLines(gated)[0]], [[], 'DISPATCH_SEATS: none']);
    for (const ruling of ['Chair Gate: cleared after the R4 FIX FIRST, one invariant with a fuzzer', 'Chair Gate: cleared\n\nSplit into two, never unless it stops.\n\n' + chairTag('clear', 4), ...n < 3 ? ['Chair Gate: cleared\n\n' + printed] : []]) {
      const cleared = run({ ...options, comments: [...options.comments, post(ruling, '05')] });
      assert.ok(cleared.ok, 'cleared by ' + ruling);
      assert.match(cleared.text, /round [34] ended in FIX FIRST, and the Board Chair has ruled since/);
    }
    // A clear of an older round or of another commit is not about the last one, and one without its plain first line is none.
    for (const [what, other] of [['an older round', 'Chair Gate: cleared\n\n' + chairTag('clear', 2)], ['another commit', 'Chair Gate: cleared\n\n' + chairTag('clear', 4, '9'.repeat(40))], ['another first line', 'Split.\n\n' + chairTag('clear', 4)], ['a second word', 'Chair Gate: cleared, but FIX FIRST.\n\n' + chairTag('clear', 4)], ['no first line', chairTag('clear', 4)]].slice(0, n ? 1 : 5)) {
      assert.ok(run({ ...options, comments: [...options.comments, post(other, '05')] }).failed.includes('review rounds'), 'a clear with ' + what);
    }
  }
  {
    const comments = [...rounds], result = run({ comments, checks: { status: 'queued' }, lint: () => { comments.push(fix(3)); return ''; } });
    assert.deepEqual([result.ok, result.failed], [false, ['still current']], 'round 3 fails during the check\n' + result.text);
    assert.equal(dispatchLines(result)[0], 'DISPATCH_SEATS: none');
  }
  // Issue 4736: the Chair can hold a PR before that, and only the Chair's tag lifts it.
  {
    const hold = post('Wait for the other PR.\n\n' + chairTag('hold', 1), '02'), held = run({ comments: [fix(1), hold] });
    assert.deepEqual([held.failed, dispatchLines(held)[0]], [['review rounds'], 'DISPATCH_SEATS: none']);
    assert.match(held.text, new RegExp('CHAIR HOLD \\(R597\\): the Board Chair holds this PR\\. .*<!-- vs-chair action=clear round=1 at=' + head + ' -->$', 'm'));
    assert.deepEqual(run({ comments: [fix(1), hold, post('Chair Gate: cleared, split', '03')] }).failed, ['review rounds']);
    assert.deepEqual(run({ comments: [fix(1), hold, post(chairTag('clear', 1), '03')] }).failed, ['review rounds']);
    assert.ok(run({ comments: [fix(1), hold, post('Chair Gate: cleared\n\n' + chairTag('clear', 1), '03')] }).ok);
    // Neon on 4757: a hold after round 3 was cleared is a hold, and not the split again. The tag that it prints lifts it.
    const cleared3 = post('Chair Gate: cleared\n\n' + chairTag('clear', 3), '04'), later = [...rounds, fix(3), cleared3, post('Wait.\n\n' + chairTag('hold', 3, '7'.repeat(40)), '05')], again = run({ comments: later });
    assert.deepEqual(again.failed, ['review rounds']);
    assert.match(again.text, /CHAIR HOLD \(R597\): the Board Chair holds this PR\. .* round=3 at=7{40} -->$/m);
    assert.doesNotMatch(again.text, /SPLIT-FIRST/);
    assert.deepEqual(run({ comments: [...later, post('Chair Gate: cleared\n\n' + chairTag('clear', 1), '06')] }).failed, ['review rounds'], 'a clear of round 1 on a hold of round 3');
    assert.ok(run({ comments: [...later, post('Chair Gate: cleared\n\n' + /<!-- vs-chair .*-->$/m.exec(again.text)[0], '06')] }).ok);
    // Astra on 4757: a pass tag of round 2 was left under round 3, and the tag to post named its commit. It names the one that failed.
    const leftover = [...rounds, post(`Astra blind review R3: FIX FIRST at ${'3'.repeat(40)}\n\n<!-- vs-verdict reviewer=astra round=2 verdict=CODE_PASS at=${'7'.repeat(40)} -->`, '03')], over = run({ comments: leftover });
    assert.match(over.text, /SPLIT-FIRST CHAIR GATE .* round=3 at=3{40} -->$/m);
    for (const [at, ok] of [['3'.repeat(40), true], ['7'.repeat(40), false], [head, true]]) assert.equal(run({ comments: [...leftover, post('Chair Gate: cleared\n\n' + chairTag('clear', 3, at), '04')] }).ok, ok, 'a clear at ' + at.slice(0, 4));
    // Both stops at once: the split comes first, and one tag lifts both.
    const both = [...rounds, fix(3), post(chairTag('hold', 4, '7'.repeat(40)), '04')], two = run({ comments: both });
    assert.match(two.text, new RegExp('SPLIT-FIRST CHAIR GATE .*The Chair also holds it with a vs-chair tag\\. To clear it, .* round=4 at=' + head + ' -->$', 'm'));
    assert.ok(run({ comments: [...both, post('Chair Gate: cleared\n\n' + /<!-- vs-chair .*-->$/m.exec(two.text)[0], '05')] }).ok);
  }
  // From round 2 it names only the seats that block. One that passed is named again when no block is left, for the final head.
  {
    const pass = (who, at, sha = head) => post(`${who} blind review R${at}: CODE PASS at ${sha}`, '0' + at), old = '9'.repeat(40);
    for (const [name, options, seats, why] of [
      ['a first round', {}, 'every seat of the review tier', /^R1: send every seat its review tier asks for/],
      ['one of two seats that blocks', { comments: [fix(1), pass('Neon', 1, old)] }, 'codex', /^R2: only a seat that blocks looks at the fixes\. Do not send neon again before that block is cleared\.$/],
      ['two seats that block', { comments: [fix(1), post('Neon blind review R1: FIX FIRST at ' + old, '01')] }, 'codex, neon', /^R2: only a seat that blocks/],
      ['the same in round 3', { comments: [fix(1), fix(2), post('Neon blind review R1: FIX FIRST at ' + old, '01'), pass('Neon', 2, old)] }, 'codex', /^R3: .*Do not send neon again/],
      ['no block left', { comments: [pass('Neon', 1, old), fix(1), pass('Astra', 2)] }, 'neon', /^No block is left\. A seat that passed an older commit looks once more at this head/],
      ['both passed here', { comments: [pass('Neon', 1), pass('Astra', 2)] }, 'none', /^Passed at this head by codex and neon\.$/],
      ['a pass by the family that built it', { comments: [pass('Opus', 1)] }, 'every seat of the review tier', /none from the model family that built it/],
    ]) {
      const result = run(options), lines = dispatchLines(result);
      assert.ok(result.ok, name + '\n' + result.text);
      assert.equal(lines[0], 'DISPATCH_SEATS: ' + seats, name);
      assert.deepEqual(report(result).slice(-3), ['PASS pr_preflight: send reviewers to ' + result.sha, ...lines], name + ' on the command line');
      assert.match(lines[1], why, name);
      assert.equal(lines.length, 2);
      // A red row sends nobody, and says who looks once it is fixed.
      const red = dispatchLines(run({ ...options, scope: 'Deliver to: docs/' }));
      assert.deepEqual([red[0], red[1].startsWith('After the failed rows are fixed: ' + seats + '. ')], ['DISPATCH_SEATS: none', seats !== 'none'], name + ' with a red row');
    }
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
