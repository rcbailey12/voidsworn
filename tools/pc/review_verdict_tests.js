'use strict';

const assert = require('node:assert/strict');
const { postVerdict, chairAllowsSize, round4ChairGate, dispatchSeats, verdictsAt, looseAt } = require('./review_verdict');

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

const defaultOpusPass = { user: { login: 'rcbailey12' }, created_at: '2026-12-27T00:00:00Z', body: `Opus blind review R1: CODE PASS at ${sha}\n\n<!-- vs-verdict reviewer=opus round=1 verdict=CODE_PASS at=${sha} -->` };

function fixture({ runs = [greenRun], runsSeq, jobs = [greenJob], heads = [sha], reviews = [], comments = [defaultOpusPass], commentsError, files = [{ filename: 'godot/ui/hud.gd', status: 'modified', additions: 10, deletions: 2, patch: '@@ -1 +1 @@\n-a\n+b' }],
  approval = { state: 'APPROVED', commit_id: sha }, reviewError, mergeError, mergeResult = { merged: true, sha: 'e'.repeat(40) },
  draft = false, base = 'main', source = repo, state = 'open', auto_merge = null, mergeable = undefined,
  author = 'someone-else', viewer = 'rcbailey12', ref = 'codex/issue-42' } = {}) {
  const calls = [], main = 'd'.repeat(40);
  let read = 0, runRead = 0;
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
      if (route === `${prefix}/pulls/42`) return JSON.stringify({
        state, draft, auto_merge, ...(mergeable !== undefined ? { mergeable } : {}),
        changed_files: files.length, user: { login: author },
        head: { sha: heads[Math.min(read++, heads.length - 1)], ref, repo: { full_name: source } },
        base: { ref: base },
      });
      if (route === `${prefix}/pulls/42/reviews`) {
        if (payload) {
          const parsed = JSON.parse(payload);
          if (reviewError && parsed.event === 'APPROVE') throw new Error(reviewError);
          return JSON.stringify(approval);
        }
        return JSON.stringify([reviews]);
      }
      if (route === `${prefix}/pulls/42/merge`) return JSON.stringify(mergeResult);
      if (route === `${prefix}/pulls/42/files?per_page=100`) return JSON.stringify([files]);
      if (route === `${prefix}/issues/42/comments` || route === `${prefix}/issues/42/comments?per_page=100`) {
        if (!payload && commentsError) throw new Error(commentsError);
        return payload ? '{}' : JSON.stringify([comments]);
      }
      if (route === `${prefix}/commits/main`) return JSON.stringify({ sha: main });
      if (route.startsWith(`${prefix}/actions/workflows/main_checks.yml/runs?`)) return JSON.stringify({ workflow_runs: [{ id: 9, event: 'push', head_branch: 'main', head_sha: main, status: 'completed', conclusion: 'success' }] });
      if (route === `${prefix}/actions/workflows/checks.yml/runs?head_sha=${sha}&branch=${encodeURIComponent(ref)}&per_page=1`) {
        const curRuns = runsSeq ? runsSeq[Math.min(runRead++, runsSeq.length - 1)] : runs;
        return JSON.stringify({ workflow_runs: curRuns });
      }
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
  assertCommentOnly(f, `Neon (review): FIX FIRST at ${sha}\n\n${fix.notes}\n\n<!-- vs-verdict reviewer=neon round=1 verdict=FIX_FIRST at=${sha} -->`);
}
{
  const f = fixture({ auto_merge: { merge_method: 'squash' } });
  assert.throws(() => postVerdict(fix, f.run), /FIX FIRST posted.*already enabled/);
  assertCommentOnly(f, `Neon (review): FIX FIRST at ${sha}\n\n${fix.notes}\n\n<!-- vs-verdict reviewer=neon round=1 verdict=FIX_FIRST at=${sha} -->`);
}
{
  const f = fixture();
  assert.match(postVerdict(look, f.run), /without approval/);
  assertCommentOnly(f, `Neon (review): PASS at ${sha}\n\n${look.notes}\n\n<!-- vs-verdict reviewer=neon round=1 verdict=PASS at=${sha} -->`);
}
for (const [options, signoff = look.signoff] of [
  [{}, 'hold-for-ryan'], [{ draft: true }], [{ base: 'other' }], [{ source: 'fork/voidsworn' }],
  [{ reviews: [{ user: { login: 'rcbailey12' }, state: 'CHANGES_REQUESTED' }] }],
]) {
  const f = fixture(options);
  assert.match(postVerdict({ ...look, signoff }, f.run), /without approval/);
  assertCommentOnly(f, `Neon (review): PASS at ${sha}\n\n${look.notes}\n\n<!-- vs-verdict reviewer=neon round=1 verdict=PASS at=${sha} -->`);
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
  const opusPass = { user: { login: 'rcbailey12' }, created_at: '2026-12-27T00:00:00Z', body: `Opus blind review R1: CODE PASS at ${sha}\n\n<!-- vs-verdict reviewer=opus round=1 verdict=CODE_PASS at=${sha} -->` };
  const own = { author: 'rcbailey12', approval: { state: 'COMMENTED', commit_id: sha }, comments: [opusPass] }, f = fixture(own);
  assert.match(postVerdict(input, f.run), /own PR.*All checks green/s);
  assertApproval(f, 'MERGE', input.notes, 'COMMENT');
  // Mixed-case owner login ('Rcbailey12') is also detected as an own PR (posts COMMENT directly without trying APPROVE).
  const mixedOwn = fixture({ ...own, author: 'Rcbailey12' });
  assert.match(postVerdict(input, mixedOwn.run), /own PR.*All checks green/s);
  assertApproval(mixedOwn, 'MERGE', input.notes, 'COMMENT');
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
  const r3 = [1, 2, 3].map(n => ownerPost(
    `Astra blind review R${n}: FIX FIRST at ${String(n).repeat(40)}\n\n<!-- vs-verdict reviewer=astra round=${n} verdict=FIX_FIRST at=${String(n).repeat(40)} -->`,
    `2026-12-27T0${n}:00:00Z`
  ));
  const gateR3 = round4ChairGate(r3, [], next);
  assert.deepEqual([gateR3.round, gateR3.failing, gateR3.held, gateR3.blocked], [3, true, false, true], 'round4ChairGate stays backwards compatible');
  const dispR3 = dispatchSeats({ comments: r3, sha: next, ref: 'neon/issue-5347', pr: 5351 });
  assert.deepEqual(dispR3.seats, ['codex'], 'dispatchSeats dispatches the fixing seat after Round 3+ without ritual Chair clear');
  const gateHold = round4ChairGate([ownerPost(`Wait.\n\n<!-- vs-chair action=hold round=1 at=${next} -->`)], [], next);
  assert.deepEqual([gateHold.held, gateHold.blocked], [true, true], 'explicit vs-chair action=hold stays honored');
  const dispHold = dispatchSeats({ comments: [...r3, ownerPost(`Wait.\n\n<!-- vs-chair action=hold round=3 at=${next} -->`, '2026-12-27T05:00:00Z')], sha: next, ref: 'neon/issue-5347', pr: 5351 });
  assert.deepEqual(dispHold.seats, [], 'explicit vs-chair action=hold still blocks dispatchSeats');

  // Bundle A3b (issue 5353): machine-tag-only parsing ignores bot/Artoo/free-form prose without machine tags,
  // and own-PR single-PR MERGE executes REST squash merge cleanly (including after HTTP 422 self-approve fallback).
  const botAndProse = [
    { user: { login: 'gemini-code-assist[bot]' }, created_at: '2026-12-27T06:00:00Z', body: `FIX FIRST at ${sha}\n\n<!-- vs-verdict reviewer=neon round=1 verdict=FIX_FIRST at=${sha} -->` },
    ownerPost(`**Artoo's review:** Most craft never carry that key. DO NOT MERGE.`),
    ownerPost(`Board: looking at this PR now, wait for CI.`),
  ];
  assert.deepEqual([...verdictsAt(botAndProse, sha)], [], 'bot and untagged Artoo/Board prose emit zero verdicts');
  assert.deepEqual([...looseAt(botAndProse, [sha])], [], 'bot and untagged prose emit zero loose holds');

  // Round-trip: postVerdict emits canonical machine tags for CODE PASS, FIX FIRST, HOLD, PASS (and none for MERGE),
  // so bodies emitted by postVerdict parse back cleanly in verdictsAt without duplicating tags already in notes.
  {
    const emit = (reviewer, verdict, notes = 'Checked diff.') => {
      const f = fixture();
      postVerdict({ pr: '42', sha, reviewer, verdict, signoff: 'no-ryan-signoff', notes }, f.run);
      return f.calls.find(c => c.payload).payload.body;
    };
    const fixBody = emit('neon', 'FIX FIRST', 'Row 4 fails.');
    assert.match(fixBody, new RegExp(`<!-- vs-verdict reviewer=neon round=1 verdict=FIX_FIRST at=${sha} -->$`));
    assert.deepEqual([...verdictsAt([ownerPost(fixBody)], sha)], [['neon', 'FIX FIRST']], 'emitted FIX FIRST round-trips in JS');
    const passBody = emit('codex', 'CODE PASS', 'Looks solid.');
    assert.match(passBody, new RegExp(`<!-- vs-verdict reviewer=codex round=1 verdict=CODE_PASS at=${sha} -->$`));
    assert.deepEqual([...verdictsAt([ownerPost(passBody)], sha)], [['codex', 'CODE PASS']], 'emitted CODE PASS round-trips in JS');
    const noDup = emit('codex', 'CODE PASS', `Looks solid.\n\n<!-- vs-verdict reviewer=codex round=2 verdict=CODE_PASS at=${sha} -->`);
    assert.equal((noDup.match(/<!-- vs-verdict /g) || []).length, 1, 'does not duplicate an existing matching vs-verdict tag');
    const visualBody = emit('neon', 'PASS', 'Looks clean.');
    assert.match(visualBody, new RegExp(`<!-- vs-verdict reviewer=neon round=1 verdict=PASS at=${sha} -->$`));
    assert.deepEqual([...verdictsAt([ownerPost(visualBody)], sha)], [], 'emitted visual PASS does not count as CODE PASS');
    const mergeFixture = fixture();
    postVerdict({ pr: '42', sha, reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'Approved.' }, mergeFixture.run);
    const mergeBody = mergeFixture.calls.find(c => c.payload).payload.body;
    assert.ok(!mergeBody.includes('vs-verdict'), 'MERGE receipt emits no vs-verdict tag');
    assert.deepEqual([...verdictsAt([ownerPost(mergeBody)], sha)], [], 'MERGE receipt never satisfies or overwrites review seats');
    // Unclosed code fence or bare unclosed HTML comment in notes hides emitted tag -> postVerdict refuses BEFORE any POST!
    for (const [label, verdict, notes] of [
      ['FIX FIRST with unclosed code fence', 'FIX FIRST', 'See:\n```js\nfoo()'],
      ['HOLD with bare unclosed HTML comment', 'HOLD', 'see <!-- note'],
      ['unmapped vs-hold with unclosed fence', 'REWORK', 'See:\n~~~js\nfoo()'],
      ['unmapped vs-hold with bare unclosed HTML comment', 'REWORK', 'see <!-- note'],
    ]) {
      const f = fixture();
      assert.throws(
        () => postVerdict({ pr: '42', sha, reviewer: 'neon', verdict, signoff: 'no-ryan-signoff', notes }, f.run),
        /hides its vs-(?:verdict|hold) tag.*Nothing was posted/,
        `must refuse before posting on ${label}`
      );
      assert.deepEqual(f.calls, [], `zero GitHub calls on ${label}`);
    }
  }

  const opusPass = ownerPost(`Opus blind review R1: CODE PASS at ${sha}\n\n<!-- vs-verdict reviewer=opus round=1 verdict=CODE_PASS at=${sha} -->`);
  // Own PR with green checks + mergeable=true + required Tier 1 non-author Opus CODE_PASS -> direct REST PUT /merge.
  const ownRest = fixture({ author: 'rcbailey12', approval: { state: 'COMMENTED', commit_id: sha }, mergeable: true, comments: [opusPass] });
  const ownOut = postVerdict(input, ownRest.run);
  assert.match(ownOut, /Merged via REST squash at /);
  const putMerge = ownRest.calls.find(c => c.args[3] === '-X' && c.args[4] === 'PUT' && c.args[5] === `${prefix}/pulls/42/merge`);
  assert.deepEqual(putMerge?.payload, { sha, merge_method: 'squash', commit_message: 'Refs #42' });
  assert.ok(!ownRest.calls.some(c => c.args[0] === 'pr'), 'direct REST squash merge does not call gh pr merge --auto');

  // HTTP 422 on self-APPROVE falls back to COMMENT receipt and executes REST squash merge cleanly.
  const self422 = fixture({ author: 'rcbailey-alias', approval: { state: 'COMMENTED', commit_id: sha }, reviewError: 'gh: Can not approve your own pull request (HTTP 422)', mergeable: true, comments: [opusPass] });
  const out422 = postVerdict(input, self422.run);
  assert.match(out422, /Receipt posted on an own PR.*Merged via REST squash/s);
  const reviewWrites = self422.calls.filter(c => c.args[5] === `${prefix}/pulls/42/reviews` && c.payload);
  assert.deepEqual(reviewWrites.map(w => w.payload.event), ['APPROVE', 'COMMENT']);
  assert.ok(self422.calls.some(c => c.args[4] === 'PUT' && c.args[5] === `${prefix}/pulls/42/merge`));

  // Enforce requiredVerdictsMet & Chair-hold gate BEFORE BOTH PUT /merge AND gh pr merge --auto --squash on ALL paths:
  // green checks, in_progress/pending checks, mergeable=null, mergeable=false, --dry-run, and non-own Chair hold.
  const pendingRuns = [{ ...greenRun, status: 'in_progress', conclusion: null }];
  const chairHoldComment = ownerPost(`<!-- vs-chair action=hold round=1 at=${sha} -->`, '2026-12-27T07:00:00Z');
  const fixHoldComment = ownerPost(`<!-- vs-verdict reviewer=neon round=1 verdict=FIX_FIRST at=${sha} -->`, '2026-12-27T07:00:00Z');
  for (const [label, opts, errRe] of [
    ['missing verdict (green, mergeable=true)', { mergeable: true, comments: [] }, /needs 1 non-author CODE PASS/],
    ['standing FIX_FIRST (green, mergeable=true)', { mergeable: true, comments: [opusPass, fixHoldComment] }, /standing hold: neon FIX FIRST/],
    ['chair hold (green, mergeable=true)', { mergeable: true, comments: [opusPass, chairHoldComment] }, /Board Chair holds this PR/],
    ['verdict read failure (green, mergeable=true)', { mergeable: true, commentsError: 'HTTP 502 Bad Gateway' }, /HTTP 502 Bad Gateway/],
    ['newly started rerun before PUT', { mergeable: true, comments: [opusPass], runsSeq: [[greenRun], pendingRuns] }, /All checks is pending/],
    ['pending checks + chair hold', { runs: pendingRuns, mergeable: true, comments: [opusPass, chairHoldComment] }, /Board Chair holds this PR/],
    ['pending checks + standing FIX_FIRST', { runs: pendingRuns, mergeable: true, comments: [opusPass, fixHoldComment] }, /standing hold: neon FIX FIRST/],
    ['pending checks + missing verdict', { runs: pendingRuns, mergeable: true, comments: [] }, /needs 1 non-author CODE PASS/],
    ['pending checks + HTTP 502 read failure', { runs: pendingRuns, mergeable: true, commentsError: 'HTTP 502' }, /HTTP 502/],
    ['mergeable=null + chair hold', { mergeable: null, comments: [opusPass, chairHoldComment] }, /Board Chair holds this PR/],
    ['mergeable=null + missing verdict', { mergeable: null, comments: [] }, /needs 1 non-author CODE PASS/],
    ['non-own PR held by Chair', { author: 'someone-else', mergeable: true, comments: [opusPass, chairHoldComment] }, /Board Chair holds this PR/],
    ['non-own PR held by Chair (pending checks)', { author: 'someone-else', runs: pendingRuns, mergeable: null, comments: [opusPass, chairHoldComment] }, /Board Chair holds this PR/],
    ['non-own PR standing FIX_FIRST (pending checks, mergeable=null)', { author: 'someone-else', runs: pendingRuns, mergeable: null, comments: [opusPass, fixHoldComment] }, /standing hold: neon FIX FIRST/],
    ['non-own PR missing verdict (pending checks, mergeable=null)', { author: 'someone-else', runs: pendingRuns, mergeable: null, comments: [] }, /needs 1 non-author CODE PASS/],
  ]) {
    const blocked = fixture({ author: 'rcbailey12', approval: { state: 'COMMENTED', commit_id: sha }, ...opts });
    assert.throws(() => postVerdict(input, blocked.run), errRe, `must refuse on ${label}`);
    if (label !== 'newly started rerun before PUT') {
      assert.ok(!blocked.calls.some(c => c.payload && c.args[5] === `${prefix}/pulls/42/reviews`), `APPROVE/receipt must not post on ${label}`);
    }
    assert.ok(!blocked.calls.some(c => c.args[5] === `${prefix}/pulls/42/merge`), `PUT /merge must not fire on ${label}`);
    assert.ok(!blocked.calls.some(c => c.args[0] === 'pr'), `gh pr merge --auto must not fire on ${label}`);
  }
  // Merge conflict (mergeable=false) with valid verdicts never calls PUT /merge.
  {
    const conflict = fixture({ author: 'rcbailey12', approval: { state: 'COMMENTED', commit_id: sha }, mergeable: false, comments: [opusPass] });
    postVerdict(input, conflict.run);
    assert.ok(!conflict.calls.some(c => c.args[5] === `${prefix}/pulls/42/merge`), 'PUT /merge must not fire on merge conflict');
  }

  // Case-insensitive owner login matching ('Rcbailey12') for verdicts, holds, chair tags, allow_size, and CHANGES_REQUESTED.
  {
    const mixedPost = (body, at = '2026-12-27T08:00:00Z') => ({ user: { login: 'Rcbailey12' }, created_at: at, body });
    const mixedChairHold = mixedPost(`Wait.\n\n<!-- vs-chair action=hold round=1 at=${sha} -->`);
    assert.equal(round4ChairGate([mixedChairHold], [], sha).held, true, 'mixed-case Rcbailey12 vs-chair hold sets held=true');
    assert.deepEqual([...verdictsAt([mixedPost(`<!-- vs-verdict reviewer=opus round=1 verdict=CODE_PASS at=${sha} -->`)], sha)], [['claude', 'CODE PASS']]);
    assert.deepEqual([...looseAt([mixedPost(`<!-- vs-hold reviewer=codex at=${sha} -->`)], [sha])], [['codex', 'HOLD']]);
    assert.equal(chairAllowsSize([mixedPost('<!-- vs-chair action=allow_size -->')], sha, 42), true, 'mixed-case Rcbailey12 allow_size works');
    const mixedVeto = fixture({ reviews: [{ user: { login: 'Rcbailey12' }, state: 'CHANGES_REQUESTED' }] });
    assert.match(postVerdict(input, mixedVeto.run), /Board has requested changes/);
  }

  // Strict exact reviewer seat/alias matching + fence-safe HTML comment tracking.
  {
    assert.deepEqual([...verdictsAt([ownerPost(`<!-- vs-verdict reviewer=unknown-codex round=1 verdict=CODE_PASS at=${sha} -->`)], sha)], [], 'unknown-codex rejected in vs-verdict');
    assert.deepEqual([...looseAt([ownerPost(`<!-- vs-hold reviewer=unknown-codex at=${sha} -->`)], [sha])], [], 'unknown-codex rejected in vs-hold');
    for (const fence of ['```html\n<!-- example opener\n```', '~~~html\n<!-- example opener\n~~~']) {
      const body = `${fence}\n\n<!-- vs-verdict reviewer=opus round=1 verdict=CODE_PASS at=${sha} -->`;
      assert.deepEqual([...verdictsAt([ownerPost(body)], sha)], [['claude', 'CODE PASS']], 'lone <!-- inside closed fence does not drop valid tag');
    }
    const openAfterFence = `\`\`\`html\n<!-- inside\n\`\`\`\n<!-- still open\n<!-- vs-verdict reviewer=opus round=1 verdict=CODE_PASS at=${sha} -->`;
    assert.deepEqual([...verdictsAt([ownerPost(openAfterFence)], sha)], [], 'open <!-- outside fence still drops tag');
  }

  // --dry-run writes nothing at all (and refuses cleanly when held or missing verdict regardless of checks/mergeable).
  const dry = fixture({ author: 'rcbailey12', mergeable: true, comments: [opusPass] });
  assert.match(postVerdict({ ...input, dryRun: true }, dry.run), /^Dry run: .*REST squash merge\. Nothing was posted\.$/);
  assert.ok(!dry.calls.some(c => c.payload || c.args[0] === 'pr'), 'dry-run never writes to GitHub');
  for (const [label, opts] of [
    ['missing verdict (green)', { author: 'rcbailey12', mergeable: true, comments: [] }],
    ['missing verdict (pending, mergeable=null)', { author: 'rcbailey12', runs: pendingRuns, mergeable: null, comments: [] }],
    ['chair hold (pending)', { author: 'rcbailey12', runs: pendingRuns, mergeable: null, comments: [opusPass, chairHoldComment] }],
    ['non-own chair hold', { author: 'someone-else', runs: pendingRuns, mergeable: null, comments: [opusPass, chairHoldComment] }],
    ['non-own standing FIX_FIRST (pending, mergeable=null)', { author: 'someone-else', runs: pendingRuns, mergeable: null, comments: [opusPass, fixHoldComment] }],
    ['non-own missing verdict (pending, mergeable=null)', { author: 'someone-else', runs: pendingRuns, mergeable: null, comments: [] }],
  ]) {
    const dryBad = fixture(opts);
    assert.throws(() => postVerdict({ ...input, dryRun: true }, dryBad.run), /Dry run: would refuse to merge/, `dry-run must refuse on ${label}`);
    assert.ok(!dryBad.calls.some(c => c.payload || c.args[0] === 'pr'), `dry-run refusal never writes on ${label}`);
  }
}

console.log('PASS review verdict smoke (Neon PASS and FIX FIRST, approvals, pending checks, holds, stale head, PR-wide allow_size, round4ChairGate, A3b machine tags & own-PR REST merge, API errors)');
