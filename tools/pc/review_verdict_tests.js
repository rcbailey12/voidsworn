'use strict';

const assert = require('node:assert/strict');
const { postVerdict } = require('./review_verdict');

const repo = 'rcbailey12/voidsworn';
const prefix = `repos/${repo}`;
const sha = 'a'.repeat(40);
const next = 'b'.repeat(40);
const input = { pr: '42', sha, reviewer: 'neon', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'Read the pinned diff.\nChecked smoke.' };
const greenRun = { id: 7, head_sha: sha, run_attempt: 2, status: 'completed', conclusion: 'success' };
const greenJob = { name: 'All checks', head_sha: sha, status: 'completed', conclusion: 'success' };

function fixture({ runs = [greenRun], jobs = [greenJob], heads = [sha, sha, sha], reviews = [],
  approval = { state: 'APPROVED', commit_id: sha }, mergeError, draft = false } = {}) {
  const calls = [];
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
      if (route === `${prefix}/pulls/42`) return JSON.stringify({ state: 'open', draft, head: {
        sha: heads[read++], ref: 'codex/issue-42', repo: { full_name: repo },
      }, base: { ref: 'main' } });
      if (route === `${prefix}/pulls/42/reviews`) return JSON.stringify(payload ? approval : [reviews]);
      if (route === `${prefix}/issues/42/comments`) return '{}';
      if (route === `${prefix}/actions/workflows/checks.yml/runs?head_sha=${sha}&branch=codex%2Fissue-42&per_page=1`) return JSON.stringify({ workflow_runs: runs });
      if (route === `${prefix}/actions/runs/7/attempts/2/jobs`) return JSON.stringify([{ jobs }]);
      throw new Error(`Unexpected gh call ${args.join(' ')}`);
    },
  };
}

function assertApproval(f, verdict = 'MERGE') {
  const writes = f.calls.filter(c => c.payload);
  assert.equal(writes.length, 1);
  assert.deepEqual(writes[0], {
    args: ['api', '--hostname', 'github.com', '-X', 'POST', `${prefix}/pulls/42/reviews`, '--input', '-'],
    payload: { event: 'APPROVE', commit_id: sha, body: `Neon (review): ${verdict} at ${sha}\n\n${input.notes}` },
  });
  assert.deepEqual(f.calls.at(-1).args, ['pr', 'merge', '42', '--repo', `github.com/${repo}`, '--auto', '--squash', '--match-head-commit', sha]);
  const checkRead = f.calls.findIndex(c => c.args[3]?.includes('/actions/workflows/'));
  assert.ok(checkRead >= 0 && checkRead < f.calls.indexOf(writes[0]));
}

function assertCommentOnly(f) {
  const writes = f.calls.filter(c => c.payload);
  assert.equal(writes.length, 1);
  assert.equal(writes[0].args[5], `${prefix}/issues/42/comments`);
  assert.equal(writes[0].payload.event, undefined);
  assert.ok(!f.calls.some(c => c.args[0] === 'pr'));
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
for (const heads of [[next], [sha, next], [sha, sha, next]]) {
  const f = fixture({ heads });
  assert.throws(() => postVerdict(input, f.run), /head changed/);
  assert.equal(f.calls.filter(c => c.payload).length, heads.length === 3 ? 1 : 0);
  assert.ok(!f.calls.some(c => c.args[0] === 'pr'));
}
{
  const f = fixture({ approval: { state: 'APPROVED', commit_id: next } });
  assert.throws(() => postVerdict(input, f.run), /did not confirm approval/);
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

console.log('PASS review verdict smoke (approved, waiting for checks, no approval, sign-off hold, Board hold, stale head and API errors)');
