'use strict';

const assert = require('node:assert/strict');
const { postVerdict, chairAllowsSize, round4ChairGate, dispatchSeats } = require('./review_verdict');

const repo = 'rcbailey12/voidsworn';
const prefix = `repos/${repo}`;
const sha = 'a'.repeat(40);
const next = 'b'.repeat(40);
const input = { pr: '42', sha, reviewer: 'neon', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'Read the pinned diff.\nChecked smoke.' };
const crop = '[GL1 crop](https://github.com/rcbailey12/voidsworn-relay-2/blob/' + 'c'.repeat(40) + '/neon/GL1.png)';
const look = { ...input, verdict: 'pass', notes: crop + '\n\n## Ryan\'s bar\n- 1. PASS: clear silhouette' };
const fix = { ...look, verdict: 'FIX FIRST', notes: look.notes + '\n- 4. FAIL: surface blotches' };
const greenRun = { id: 7, head_sha: sha, run_attempt: 2, status: 'completed', conclusion: 'success' };
const greenJob = { name: 'All checks', head_sha: sha, status: 'completed', conclusion: 'success' };

function fixture({ runs = [greenRun], jobs = [greenJob], heads = [sha], reviews = [],
  approval = { state: 'APPROVED', commit_id: sha }, mergeError, draft = false, base = 'main', source = repo,
  state = 'open', auto_merge = null, author = 'someone-else', viewer = 'rcbailey12' } = {}) {
  const calls = [], main = 'd'.repeat(40);
  let read = 0;
  return {
    calls,
    run(args, payload) {
      calls.push({ args, payload: payload && JSON.parse(payload) });
      if (args[0] === 'pr') {
        if (mergeError) throw new Error(mergeError);
        return 'GitHub accepted the merge request.';
      }
      assert.deepEqual(args.slice(0, 3), ['api', '--hostname', 'github.com']);
      const route = args[3] === '-X' ? args[5] : args[3];
      if (route === 'user') return JSON.stringify({ login: viewer });
      if (route === `${prefix}/pulls/42`) return JSON.stringify({ state, draft, auto_merge, user: { login: author }, head: {
        sha: heads[Math.min(read++, heads.length - 1)], ref: 'codex/issue-42', repo: { full_name: source },
      }, base: { ref: base } });
      if (route === `${prefix}/pulls/42/reviews`) return JSON.stringify(payload ? approval : [reviews]);
      if (route === `${prefix}/issues/42/comments`) return '{}';
      if (route === `${prefix}/commits/main`) return JSON.stringify({ sha: main });
      if (route.startsWith(`${prefix}/actions/workflows/main_checks.yml/runs?`)) return JSON.stringify({ workflow_runs: [{ id: 9, event: 'push', head_branch: 'main', head_sha: main, status: 'completed', conclusion: 'success' }] });
      if (route === `${prefix}/actions/workflows/checks.yml/runs?head_sha=${sha}&branch=codex%2Fissue-42&per_page=1`) return JSON.stringify({ workflow_runs: runs });
      if (route === `${prefix}/actions/runs/7/attempts/2/jobs?per_page=100`) return JSON.stringify([{ jobs }]);
      throw new Error(`Unexpected gh call ${args.join(' ')}`);
    },
  };
}

function assertApproval(f, verdict = 'MERGE', notes = input.notes, event = 'APPROVE') {
  const writes = f.calls.filter(c => c.payload);
  assert.equal(writes.length, 1);
  // The helper marks each approval with its run.
  writes[0].payload.body = writes[0].payload.body.replace(/\n\n<!-- review_verdict run [0-9a-f-]{36} -->$/, '');
  assert.deepEqual(writes[0], {
    args: ['api', '--hostname', 'github.com', '-X', 'POST', `${prefix}/pulls/42/reviews`, '--input', '-'],
    payload: { event, commit_id: sha, body: `Neon (review): ${verdict} at ${sha}\n\n${notes}` },
  });
  assert.deepEqual(f.calls.find(c => c.args[0] === 'pr').args, ['pr', 'merge', '42', '--repo', `github.com/${repo}`, '--auto', '--squash', '--match-head-commit', sha]);
  const checkRead = f.calls.findIndex(c => c.args[3]?.includes('/actions/workflows/checks.yml/'));
  assert.ok(checkRead >= 0 && checkRead < f.calls.indexOf(writes[0]));
}

function assertCommentOnly(f, body) {
  const writes = f.calls.filter(c => c.payload);
  assert.equal(writes.length, 1);
  assert.equal(writes[0].args[5], `${prefix}/issues/42/comments`);
  assert.equal(writes[0].payload.event, undefined);
  if (body) assert.deepEqual(writes[0].payload, { body });
  assert.ok(!f.calls.some(c => c.args[0] === 'pr'));
}

{
  const f = fixture();
  assert.match(postVerdict(fix, f.run), /without approval/);
  assertCommentOnly(f, `Neon (review): FIX FIRST at ${sha}\n\n${fix.notes}`);
}
{
  const f = fixture({ auto_merge: { merge_method: 'squash' } });
  assert.throws(() => postVerdict(fix, f.run), /FIX FIRST posted.*already enabled/);
  assertCommentOnly(f, `Neon (review): FIX FIRST at ${sha}\n\n${fix.notes}`);
}
{
  const f = fixture();
  assert.match(postVerdict(look, f.run), /without approval/);
  assertCommentOnly(f, `Neon (review): PASS at ${sha}\n\n${look.notes}`);
}
for (const [options, signoff = look.signoff] of [
  [{}, 'hold-for-ryan'], [{ draft: true }], [{ base: 'other' }], [{ source: 'fork/voidsworn' }],
  [{ reviews: [{ user: { login: 'rcbailey12' }, state: 'CHANGES_REQUESTED' }] }],
]) {
  const f = fixture(options);
  assert.match(postVerdict({ ...look, signoff }, f.run), /without approval/);
  assertCommentOnly(f, `Neon (review): PASS at ${sha}\n\n${look.notes}`);
}
for (const reviewer of ['board', 'codex']) {
  const f = fixture();
  postVerdict({ ...look, reviewer }, f.run);
  assertCommentOnly(f);
}
for (const review of [look, fix]) {
  for (const options of [{ heads: [next] }, { state: 'closed' }]) {
    const f = fixture(options);
    assert.throws(() => postVerdict(review, f.run), /closed or head changed/);
    assert.equal(f.calls.length, 1);
  }
}
{
  const f = fixture();
  assert.match(postVerdict(input, f.run), /All checks green/);
  assertApproval(f);
}
for (const options of [
  { runs: [] },
  { runs: [{ ...greenRun, status: 'in_progress', conclusion: null }] },
  { runs: [{ ...greenRun, conclusion: 'failure' }] },
  { jobs: [{ ...greenJob, head_sha: next }] },
]) {
  const f = fixture(options);
  assert.match(postVerdict({ ...input, verdict: 'approve' }, f.run), /All checks not green/);
  assertApproval(f, 'APPROVE');
}
for (const verdict of ['FIX FIRST', 'COMBINE FIRST', 'APPROVE WITH CHANGES', 'DO NOT MERGE']) {
  const f = fixture();
  assert.match(postVerdict({ ...input, verdict }, f.run), /without approval/);
  assertCommentOnly(f);
}
{
  const f = fixture();
  assert.match(postVerdict({ ...input, signoff: 'hold-for-ryan' }, f.run), /Waiting for Ryan/);
  assertCommentOnly(f);
}
{
  const f = fixture({ reviews: [{ user: { login: 'rcbailey12' }, state: 'CHANGES_REQUESTED' }, { user: { login: 'rcbailey12' }, state: 'COMMENTED' }] });
  assert.match(postVerdict(input, f.run), /Board has requested changes/);
  assertCommentOnly(f);
}
{
  const f = fixture({ draft: true });
  assert.match(postVerdict(input, f.run), /Only ready/);
  assertCommentOnly(f);
}
for (const heads of [[next], [sha, next], [sha, sha, next], [sha, sha, sha, next]]) {
  const f = fixture({ heads });
  assert.throws(() => postVerdict(input, f.run), /head changed/);
  assert.equal(f.calls.filter(c => c.payload).length, heads.length === 4 ? 1 : 0);
  assert.ok(!f.calls.some(c => c.args[0] === 'pr'));
}
{
  // Issue 4736: GitHub refuses an approval of one's own PR, so there the order is a review that only comments.
  const own = { author: 'rcbailey12', approval: { state: 'COMMENTED', commit_id: sha } }, f = fixture(own);
  assert.match(postVerdict(input, f.run), /own PR.*All checks green/s);
  assertApproval(f, 'MERGE', input.notes, 'COMMENT');
  for (const approval of [{ state: 'APPROVED', commit_id: sha }, { state: 'COMMENTED', commit_id: next }]) {
    const g = fixture({ ...own, approval });
    assert.throws(() => postVerdict(input, g.run), /did not confirm it at the reviewed commit/);
    assert.ok(!g.calls.some(c => c.args[0] === 'pr'));
  }
  // Another account's PR takes no comment for an approval, and without a name nothing is posted.
  assert.throws(() => postVerdict(input, fixture({ approval: own.approval }).run), /did not confirm it at the reviewed commit/);
  const nobody = fixture({ viewer: null });
  assert.throws(() => postVerdict(input, nobody.run), /which account is signed in/);
  assert.ok(!nobody.calls.some(c => c.payload || c.args[0] === 'pr'));
}
{
  const f = fixture({ approval: { state: 'APPROVED', commit_id: next } });
  assert.throws(() => postVerdict(input, f.run), /did not confirm it at the reviewed commit/);
  assert.ok(!f.calls.some(c => c.args[0] === 'pr'));
}
{
  const f = fixture({ mergeError: 'blocked' });
  assert.throws(() => postVerdict(input, f.run), /Approval posted.*auto-merge failed: blocked/);
  assertApproval(f);
}
{
  const f = fixture();
  assert.throws(() => postVerdict({ ...input, signoff: undefined }, f.run), /explicit sign-off/);
  assert.deepEqual(f.calls, []);
}

// Bundle A3a (issue 5347): PR-wide Chair size waivers survive follow-up fix pushes, pr=<N> validates strictly against the PR number,
// round4ChairGate stays backwards compatible, and dispatchSeats does not block on Round 3+ without an explicit Chair hold.
{
  const ownerPost = (body, at = '2026-12-27T00:00:00Z') => ({ user: { login: 'rcbailey12' }, created_at: at, body });
  const bare = ownerPost('Size waived for PR.\n\n<!-- vs-chair action=allow_size -->');
  const legacy = ownerPost(`Size waived at first head.\n\n<!-- vs-chair action=allow_size at=${sha} -->`);
  const prScoped = ownerPost('Size waived for PR 5351.\n\n<!-- vs-chair action=allow_size pr=5351 -->');
  const wrongPr = ownerPost('Size waived for PR 999.\n\n<!-- vs-chair action=allow_size pr=999 -->');
  assert.equal(chairAllowsSize([bare], sha, 5351), true, 'PR-wide allow_size matches initial head');
  assert.equal(chairAllowsSize([bare], next, 5351), true, 'PR-wide allow_size survives new head SHA');
  assert.equal(chairAllowsSize([bare], next), true, 'PR-wide allow_size works when prNumber is omitted');
  assert.equal(chairAllowsSize([legacy], sha, 5351), true, 'legacy at=<SHA> allow_size matches original head');
  assert.equal(chairAllowsSize([legacy], next, 5351), true, 'legacy at=<SHA> allow_size stays valid after follow-up fix push');
  assert.equal(chairAllowsSize([prScoped], next, 5351), true, 'pr=5351 allow_size matches PR 5351 after follow-up fix push');
  assert.equal(chairAllowsSize([prScoped], next, '5351'), true, 'pr=5351 allow_size matches string PR 5351');
  assert.equal(chairAllowsSize([wrongPr], next, 5351), false, 'pr=999 allow_size must be rejected on PR 5351');
  assert.equal(chairAllowsSize([prScoped], next), false, 'explicit pr=<N> must be rejected when prNumber is missing');
  assert.equal(chairAllowsSize([prScoped], next, 'not-a-pr'), false, 'explicit pr=<N> must be rejected when prNumber is invalid');
  for (const bad of [
    ownerPost('<!-- vs-chair action=allow_size at=1234567890ab -->'),
    ownerPost('<!-- vs-chair action=allow_size at=SHA -->'),
    ownerPost('<!-- vs-chair action=allow_size pr=0 -->'),
    ownerPost('```\n<!-- vs-chair action=allow_size -->\n```'),
    ownerPost('> <!-- vs-chair action=allow_size -->'),
    { user: { login: 'stranger' }, created_at: '2026-12-27T00:00:00Z', body: '<!-- vs-chair action=allow_size -->' },
  ]) {
    assert.equal(chairAllowsSize([bad], next, 5351), false, 'invalid allow_size tag must be rejected');
  }
  const r3 = [1, 2, 3].map(n => ownerPost(`Astra blind review R${n}: FIX FIRST at ${String(n).repeat(40)}`, `2026-12-27T0${n}:00:00Z`));
  const gateR3 = round4ChairGate(r3, [], next);
  assert.deepEqual([gateR3.round, gateR3.failing, gateR3.held, gateR3.blocked], [3, true, false, true], 'round4ChairGate stays backwards compatible');
  const dispR3 = dispatchSeats({ comments: r3, sha: next, ref: 'neon/issue-5347', pr: 5351 });
  assert.deepEqual(dispR3.seats, ['codex'], 'dispatchSeats dispatches the fixing seat after Round 3+ without ritual Chair clear');
  const gateHold = round4ChairGate([ownerPost(`Wait.\n\n<!-- vs-chair action=hold round=1 at=${next} -->`)], [], next);
  assert.deepEqual([gateHold.held, gateHold.blocked], [true, true], 'explicit vs-chair action=hold stays honored');
  const dispHold = dispatchSeats({ comments: [...r3, ownerPost(`Wait.\n\n<!-- vs-chair action=hold round=3 at=${next} -->`, '2026-12-27T05:00:00Z')], sha: next, ref: 'neon/issue-5347', pr: 5351 });
  assert.deepEqual(dispHold.seats, [], 'explicit vs-chair action=hold still blocks dispatchSeats');
}

console.log('PASS review verdict smoke (Neon PASS and FIX FIRST, approvals, pending checks, holds, stale head, PR-wide allow_size, round4ChairGate, API errors)');
