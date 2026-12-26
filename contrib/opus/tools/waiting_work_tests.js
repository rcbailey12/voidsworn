'use strict';
// Tests for waiting_work.js. Each case is one of the Dec 7 misses in Neon's audit 3214 (planted), plus its quiet twin.
const assert = require('node:assert/strict');
const { analyzeWaiting, reportWaiting, holdDeps, currentSection, verdictOf, headReviewed, deliversRun, runStart } = require('./waiting_work.js');

const now = Date.parse('2026-12-07T16:00:00Z');
const t = h => new Date(now - h * 3600e3).toISOString();

// Hold wording seen on live issues.
assert.deepEqual(holdDeps('## Waiting (run 3, not started; queue after PR 2881 (2851) merges; Hullbreakers)\n'), [2881, 2851]);
assert.deepEqual(holdDeps('## THIS IS THE JOB NOW (run 7, QUEUE ONLY AFTER 2851 MERGES): same metal\n'), [2851]);
assert.deepEqual(holdDeps('## THIS IS THE JOB NOW (run 13)\nBuild it.\nHOLD: start only when Muse issue 3043 lands; then go.\n'), [3043]);
assert.equal(holdDeps('## THIS IS THE JOB NOW (run 13)\nHOLD: start only when issue 3043 lands.\nHold lifted Dec 7.\n'), null);
assert.equal(holdDeps('## THIS IS THE JOB NOW (run 2)\nMerge after PR 3000 merges, then test.\n'), null); // an instruction, not a hold
assert.match(currentSection('Owner: opus\n## Done: run 1\nold\n## THIS IS THE JOB NOW (run 2)\nnew\n## Old\n'), /^## THIS IS THE JOB NOW \(run 2\)\nnew\n$/);
assert.equal(verdictOf('# r3\n**4 of 4 clips PASS.**'), 'see file');
assert.equal(verdictOf('# r1\n**1 of 5 PASS, 4 of 5 are FIX FIRST.**'), 'see file');
assert.equal(verdictOf('Verdict: FIX FIRST (head 4189a310)\n## Ryan\'s bar\n- Readability: PASS'), 'FIX FIRST');
assert.equal(verdictOf('**Verdict:** PASS after a previous FIX FIRST'), 'PASS');
assert.equal(verdictOf('**Verdict: Fix first.**'), 'FIX FIRST');

const job = (n, labels, body, updated = 5) => ({ number: n, title: 'job ' + n, labels, body: 'Owner: x\n' + body, created_at: t(30), updated_at: t(updated) });
const data = {
  openIssues: [
    job(3137, ['neon'], '## THIS IS THE JOB NOW (run 1, design look)\n', 19),  // filed, never queued (audit item 12)
    job(3115, ['opus', 'running'], '## THIS IS THE JOB NOW (run 1)\n'),        // running: quiet
    job(3102, ['opus'], '## THIS IS THE JOB NOW\n'),                           // has an open PR (3105): quiet here
    job(3300, ['ryan'], '## THIS IS THE JOB NOW\n'),                           // waiting on Ryan: quiet
    job(1454, ['opus'], 'Later: key rebinding, no current run yet\n', 200),   // backlog, no current run: quiet
    { number: 906, title: 'Artoo sweep', labels: [], body: 'standing sweep', created_at: t(300), updated_at: t(300) }, // not a job
    job(2964, ['codex'], '## THIS IS THE JOB NOW (run 13)\nBuild.\nHOLD: start only when Muse issue 3043 lands.\n'), // lifted (item 6)
    job(2916, ['codex'], '## Waiting (run 3, not started; queue after PR 2881 (2851) merges)\n'),                  // lifted (item 6)
    job(2925, ['codex'], '## Waiting (run 1; queue after PR 3400 merges)\n'),                                       // still held
    job(3221, ['opus'], '## THIS IS THE JOB NOW (run 1)\nHOLD: start only when issue 3080 lands.\n'), // 3080 open; only a Neon audit merged
    job(3080, ['opus'], 'impl', 1),
    job(2968, ['codex'], '## THIS IS THE JOB NOW (run 2)\nHOLD: start only when issue 2967 lands.\n'),            // lifted, and the PR moved since
    job(3125, ['opus'], '## THIS IS THE JOB NOW (run 3)\n'),
    job(3120, ['opus'], '## THIS IS THE JOB NOW (run 1)\n'),
    job(3018, ['opus', 'ryan'], '## THIS IS THE JOB NOW (run 5)\n'),
    job(3065, ['opus'], '## THIS IS THE JOB NOW (run 4)\n'),
  ],
  issues: [
    { number: 2851, state: 'closed', state_reason: 'completed', closed_at: t(18) },
    { number: 2967, state: 'closed', state_reason: 'completed', closed_at: t(10) },
  ],
  pulls: [
    { number: 3048, state: 'closed', merged_at: t(16), head: 'muse/issue-3043', title: 'Issue 3043: review', body: '' },
    { number: 2881, state: 'closed', merged_at: t(18), head: 'codex/issue-2851', title: 'Issue 2851: surfaces', body: '' },
    { number: 3400, state: 'open', head: 'codex/issue-3399', title: 'Issue 3399: x', head_sha: 'q', head_date: t(1), checks: 'pending', created_at: t(1) },
    { number: 2969, state: 'open', head: 'codex/issue-2968', title: 'Issue 2968: y', head_sha: 'r', head_date: t(2), checks: 'pending', created_at: t(40) },
    // Work PRs.
    { number: 3131, state: 'open', head: 'claude/project-thread-qlopi0', title: 'Wire pilots', body: 'Refs #3125', head_sha: 'a', head_date: t(12), checks: 'success', draft: true, created_at: t(30) },
    { number: 3126, state: 'open', head: 'claude/project-thread-g1', title: 'Galaxy fix', body: 'Refs #3120', head_sha: 'b', head_date: t(5), checks: 'success', head_reviewed: true, created_at: t(30) },
    { number: 3092, state: 'open', head: 'claude/project-thread-g2', title: 'Trim', body: 'Refs #3065', head_sha: 'c', head_date: t(0.5), checks: 'success', created_at: t(30) },
    { number: 3105, state: 'open', head: 'claude/project-thread-g3', title: 'Quit log fix', body: 'Refs #3102', head_sha: 'd', head_date: t(21), checks: 'success', created_at: t(25) }, // item 11
    { number: 3087, state: 'open', head: 'claude/project-thread-g4', title: 'Slice', body: 'Refs #3068', head_sha: 'e', head_date: t(3), checks: 'none', mergeable_state: 'dirty', created_at: t(30) }, // item 3
    { number: 3500, state: 'open', head: 'claude/project-thread-g5', title: 'Fresh', body: '', head_sha: 'f', head_date: t(0.3), checks: 'none', created_at: t(0.3) },
    // Neon review PRs.
    { number: 3216, state: 'closed', merged_at: t(3), head: 'neon/issue-3214', title: 'Issue 3214: audit', body: 'Refs #3214 Refs #3080' },
    { number: 3240, state: 'closed', merged_at: t(3), head: 'claude/project-thread-z', title: 'Board notes', body: 'Refs #3080' },
    { number: 3177, state: 'closed', merged_at: t(3), head: 'neon/issue-3125-ear-r3', title: 'Issue 3125: ear r3', body: 'Refs #3125', created_at: t(4) },
    { number: 3210, state: 'open', head: 'neon/issue-3120-galaxy-look', title: 'Issue 3120: look', body: 'Refs #3120', head_sha: 'n2', head_date: t(1), checks: 'success', created_at: t(1), head_reviewed: true },
    { number: 3207, state: 'closed', merged_at: t(2), head: 'neon/issue-3065-look-r3', title: 'Issue 3065: look r3', body: '', created_at: t(2) },
  ],
  reviews: [
    { pr: 3177, file: 'ear_3125_r3.md', at: t(4), verdict: 'PASS', target: 3125 },              // item 5: PASS never sent
    { pr: 3210, file: 'look_3120_galaxy_r1.md', at: t(1), verdict: 'PASS', target: 3120 },      // its PR 3126 last pushed before: listed
    { pr: 3150, file: 'look_3018_r5.md', at: t(6), verdict: 'PASS', target: 3018 },             // sent to Ryan (ryan label): quiet
    { pr: 3207, file: 'look_3065_r3.md', at: t(2), verdict: 'FIX FIRST', target: 3065 },        // fix pushed since: quiet
    { pr: 3000, file: 'old.md', at: t(100), verdict: 'PASS', target: 3125 },                    // older than 3 days: ignored
  ],
};

const w = analyzeWaiting(data, now);
assert.deepEqual(w.idle.map(x => x.issue), [3137]);
assert.deepEqual(w.lifted.map(x => x.issue).sort(), [2916, 2964]);
assert.deepEqual(w.held.map(x => x.issue).sort(), [2925, 3221]); // a Neon audit or a Refs line does not lift a hold
assert.deepEqual(w.neon.map(x => x.target).sort(), [3120, 3125]);
assert.deepEqual(w.neon.find(x => x.target === 3125).prs, [3131]);
assert.deepEqual(w.unreviewed.map(x => x.pr), [3105, 3131]);
assert.deepEqual(w.noChecks.map(x => x.pr), [3087]);        // 3500 is under an hour old
assert.deepEqual(w.conflict.map(x => x.pr), [3087]);

const md = reportWaiting(w);
assert.match(md, /Waiting with nobody moving it: 9 items, 8 over 2 hours/);
assert.match(md, /#3131 Wire pilots \(draft, green for 12 h\)/);
assert.match(md, /#3137 job 3137 \(quiet 19 h\) \*\*OVER 2 H\*\*/);
assert.match(md, /#2964 job 2964 \(waited on #3043, done 16 h ago\) \*\*OVER 2 H\*\*/);
assert.match(md, /#3125 PASS: ear_3125_r3\.md \(review PR #3177, 4 h ago, work PR #3131\)/);
assert.match(md, /#3120 PASS: look_3120_galaxy_r1\.md \(review PR #3210, 1 h ago, work PR #3126\)$/m); // under 2 h: no flag
assert.match(md, /Held and still waiting \(not counted\): #2925 on #3400, #3221 on #3080\./);

// Artoo case 2: only a review of the current head counts; a status note or an old review does not.
const sha = 'abcdef1234567890';
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: 'GPU queued for this PR' }]), false);
assert.equal(headReviewed(sha, [{ commit_id: 'old0000000000000', user: 'rcbailey12' }], []), false);
assert.equal(headReviewed(sha, [{ commit_id: sha, user: 'github-actions[bot]' }], []), false);
assert.equal(headReviewed(sha, [{ commit_id: sha, user: 'rcbailey12', state: 'APPROVED' }], []), true);
assert.equal(headReviewed(sha, [], [{ user: 'artoo', body: 'Artoo (technical review) at abcdef12: no blockers' }]), false);
// A worker's status reply that names the new head (the real #3126 reply shape) is not a review.
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: 'Reply to Artoo (https://github.com/x), fixed in abcdef12 (capture script only):\nlauncher pin abcdef12' }]), false);
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: '**Issue 3120 run 2, pinned to abcdef12** (branch x)' }]), false);
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: "Artoo\u2019s review (`abcdef1234567890`): two findings" }]), false);
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: 'Board review at abcdef12: MERGE' }]), true);
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: 'FIX FIRST on abcdef12: the picture is stale' }]), false);
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: 'Neon review\nHead: abcdef12\nVerdict: PASS' }]), true);
assert.equal(headReviewed(sha, [], [{ body: 'Board review at 12345678: MERGE\nPrevious: abcdef12' }]), false);

const pr = (number, extra = {}) => ({ number, state: 'open', head_sha: sha, head_date: t(6), checks: 'success', ...extra });
const note = (issue, h, body) => ({ issue, created_at: t(h), body, user: 'rcbailey12' });
const approval = { user: 'rcbailey12', commit_id: sha, state: 'APPROVED', submitted_at: t(2) };
const reviews = analyzeWaiting({
  pulls: [
    pr(41), pr(42), pr(43, { checks: 'failure' }), pr(44, { head_reviews: [approval] }),
    pr(45, { head_reviews: [{ ...approval, state: 'CHANGES_REQUESTED' }] }),
    pr(46, { head_reviews: [approval] }), pr(47, { head_sha: '0022446688' }),
    pr(48, { draft: true, green_at: t(1) }), pr(49, { draft: true, green_at: t(1.1), head_reviews: [approval] }),
    pr(50, { head_reviews: [{ ...approval, state: 'COMMENTED' }] }),
  ],
  comments: [
    note(41, 3, 'Artoo’s review (abcdef12): findings'), note(41, 1, 'Board review at 12345678: MERGE'),
    note(42, 1, 'Board (review): FIX FIRST at abcdef12'), note(42, 3, 'Board review at abcdef12: MERGE'),
    note(43, 2, 'REQUEST CHANGES at abcdef12'), note(43, 1, 'Review abcdef12: waiting on pictures'),
    note(44, 3, 'Artoo (technical review): abcdef12'), note(45, 1, 'Board review: MERGE'),
    note(46, 1, 'Artoo review at abcdef12'), note(47, 2, 'FIX FIRST at abcdef12'),
    note(50, 1, 'Board verdict at abcdef12: MERGE'), note(50, 3, 'Artoo review at abcdef12'),
  ],
}, now);
// The canonical reader treats #47's unsigned short-pin stop as a loose hold on the PR.
assert.deepEqual(reviews.needsFix.map(x => x.pr), [41, 43, 45, 47, 42, 46]);
assert.deepEqual(reviews.unreviewed.map(x => x.pr), [49]);
assert.match(reportWaiting(reviews), /## Needs fix \(6\)/);

// The same full GitHub bodies reach the code reader in a snapshot and in the hourly job.
{
  const head = 'a1'.repeat(20), other = 'b2'.repeat(20);
  const pass = 'Neon blind review R1: CODE PASS at ' + head;
  const fix = 'Neon blind review R1: FIX FIRST at ' + head;
  const post = (h, body, edit = h) => ({ ...note(80, h, body), updated_at: t(edit) });
  const review = (body, state = 'COMMENTED', commit_id = head) =>
    ({ body, state, commit_id, user: { login: 'rcbailey12' }, submitted_at: t(2) });
  const sweep = (comments, head_reviews = []) => analyzeWaiting({
    pulls: [pr(80, { head_sha: head, head: 'opus/issue-123', head_reviews })], comments,
  }, now);
  const result = (...args) => {
    const w = sweep(...args);
    return w.needsFix.length ? 'held' : w.unreviewed.length ? 'waiting' : 'reviewed';
  };
  assert.equal(result([post(2, pass)]), 'reviewed');
  assert.equal(headReviewed(head, [], [post(2, pass)]), true);
  assert.equal(result([post(2, pass.replace(head, other))]), 'waiting');
  // A push retires an exact finding, including a submitted review. A rebase must not bring it back.
  const oldFix = post(5, fix.replace(head, other));
  const middle = 'c3'.repeat(20);
  const cleared = [oldFix, post(4, pass.replace('R1', 'R2').replace(head, middle))];
  const another = post(3, pass.replace('Neon', 'Claude').replace('R1', 'R3'));
  assert.equal(result([oldFix]), 'waiting');
  assert.equal(result([], [review(oldFix.body, 'COMMENTED', other)]), 'waiting');
  assert.equal(result([oldFix, another]), 'reviewed');
  assert.equal(result(cleared), 'waiting');
  assert.equal(result([...cleared, another]), 'reviewed');
  assert.equal(result([post(2, fix)]), 'held');
  assert.equal(sweep([post(4, fix), post(1, oldFix.body)]).needsFix[0]?.age, 4);
  const amended = post(5, pass.replace(head, other) + '\n\nNo blockers.\n\nR3: FIX FIRST at ' + head, 1);
  assert.equal(sweep([amended, post(3, pass)]).needsFix[0]?.age, 1);
  // Short pins, Board stops and withdrawals are not exact one-commit findings.
  assert.equal(result([post(4, fix.replace(head, other.slice(0, 8))), another]), 'held');
  const board = post(5, 'Board: HOLD');
  assert.equal(result([board, ...cleared, another]), 'held');
  assert.equal(result([board, post(3, 'Board (review): CODE PASS at ' + other)]), 'held');
  assert.equal(result([board, post(3, 'Board (review): CODE PASS at ' + head)]), 'reviewed');
  assert.equal(result([post(4, pass.replace(head, other)), post(3, 'Neon: I withdraw my CODE PASS.')]), 'held');
  assert.equal(result([post(2, pass + '\nHead: ' + other)]), 'waiting');
  const tag = '<!-- vs-verdict reviewer=Neon round=1 verdict=CODE_PASS at=' + head + ' -->';
  assert.equal(result([post(2, 'Neon (review): CODE PASS\n' + tag)]), 'reviewed');
  assert.equal(result([post(2, pass + '\n' + tag.replace(head, other))]), 'waiting');
  assert.equal(result([post(2, tag)]), 'waiting');
  assert.equal(result([post(2, pass + '\n' + tag.replace('CODE_PASS', 'FIX_FIRST'))]), 'held');
  assert.equal(result([{ ...post(2, pass), user: 'outsider' }]), 'waiting');
  assert.equal(result([], [review(pass)]), 'reviewed');
  assert.equal(result([], [review(pass, 'COMMENTED', other)]), 'waiting');
  for (const state of ['PENDING', 'DISMISSED']) assert.equal(result([post(3, pass)], [review(fix, state)]), 'reviewed');
  assert.equal(result([post(3, pass)], [review(fix)]), 'held');
  assert.equal(result([post(1, pass)], [review(fix)]), 'reviewed');
  assert.equal(result([post(3, fix), post(2, pass.replace('Neon', 'Claude'))]), 'held');
  assert.equal(result([post(3, fix), post(2, 'Neon (review): PASS at ' + head)]), 'held');
  assert.equal(result([post(3, fix)], [review('', 'APPROVED')]), 'held');
  assert.equal(result([post(2, pass), post(3, fix, 1)]), 'held');
  assert.equal(result([post(3, pass, 1), post(2, fix)]), 'held');
  for (const pair of [[pass, fix], [fix, pass]]) assert.equal(result(pair.map(body => post(2, body))), 'held');
  assert.equal(result([post(2, pass + '\n\nI no longer stand by this pass.')]), 'held');
  assert.equal(result([post(2, pass + '\n\nThe fixture failed, so please hold this PR.')]), 'held');
  assert.equal(result([post(2, pass + '\n\nFor PR #999, do not merge.')]), 'reviewed');
  assert.equal(result([post(2, pass + '\n\nFor PR #80, do not merge.')]), 'held');
  assert.equal(result([post(2, pass), post(1, 'Board: HOLD')]), 'held');
  assert.equal(result([post(2, pass), post(1, 'Board HOLD lifted, but FIX FIRST')]), 'held');
  assert.equal(headReviewed(head, [], [post(2, pass), post(1, 'Board HOLD')]), false);
  const withdrawn = post(200, 'Neon: I withdraw my CODE PASS.', 1);
  assert.equal(sweep([post(2, pass), withdrawn]).needsFix[0]?.age, 1);
  assert.equal(result([post(3, pass), withdrawn, post(0.5, pass.replace(head, other))]), 'held');
  assert.equal(result([post(0.5, pass), withdrawn]), 'reviewed');
  const fourth = post(5, fix.replace('R1', 'R4')), next = post(3, pass.replace('R1', 'R5'));
  const clear = post(4, 'Chair Gate: cleared, proceed to R5.');
  assert.equal(sweep([next, fourth]).needsFix[0]?.reason, 'Chair Gate');
  assert.equal(sweep([post(5, fourth.body.replace(head, other)), next]).needsFix[0]?.age, 5);
  assert.equal(result([next, fourth, clear]), 'reviewed');
  assert.equal(result([next, fourth, { ...clear, created_at: t(6), updated_at: t(1) }]), 'held');
  assert.equal(result([next, fourth, clear, post(2, 'Board Chair: HOLD')]), 'held');
  assert.equal(result([next, fourth, post(4, 'Chair Gate: cleared for R5, but please delay the merge.')]), 'held');

  // Issue 4736: the Chair gate stands at three failed rounds, and its tag clears or holds it. where_ryan_plays_tests.js runs this reader,
  // review_verdict.js and the Python gate on one larger table.
  const chairTag = (action, round, at = head) => '<!-- vs-chair action=' + action + ' round=' + round + ' at=' + at + ' -->';
  const holdTag = (who, at = head) => '<!-- vs-hold reviewer=' + who + ' at=' + at + ' -->';
  const second = post(5, fix.replace('R1', 'R2')), third = post(5, fix.replace('R1', 'R3')), passed = post(3, pass.replace('R1', 'R4'));
  assert.equal(result([passed, second]), 'reviewed');
  assert.equal(sweep([passed, third]).needsFix[0]?.reason, 'Chair Gate');
  assert.equal(result([passed, third, post(4, 'Chair Gate: cleared (R4 stop clauses).')]), 'reviewed');
  const ruling = (round, at, top = 'Chair Gate: cleared') => post(1, top + '\n\n' + chairTag('clear', round, at));
  assert.equal(result([passed, third, post(4, 'Chair Gate: cleared\n\nHold on to the queue, and never stop a request.\n\n' + chairTag('clear', 3))]), 'reviewed');
  assert.equal(result([passed, third, post(4, 'Do not clear this.\n\n' + chairTag('clear', 3))]), 'held');
  // A clear is for one stop, of its round or an earlier one, at the commit that failed or this head (Astra and Neon on 4757).
  for (const [round, at, want] of [[3, head, 'reviewed'], [4, head, 'reviewed'], [2, head, 'held'], [3, other, 'held'], [9, other, 'held']]) assert.equal(result([passed, third, ruling(round, at)]), want, 'round 3 and a clear of round ' + round + ' at ' + at.slice(0, 4));
  const before = post(5, third.body.replace(head, other));   // round 3 failed on the commit before this head
  for (const [at, want] of [[head, 'reviewed'], [other, 'reviewed'], ['c'.repeat(40), 'held']]) assert.equal(result([passed, before, ruling(3, at)]), want, 'round 3 failed on an older commit, and a clear at ' + at.slice(0, 4));
  for (const [on, round, at, want] of [[3, 1, head, 'held'], [2, 1, head, 'held'], [3, 3, other, 'held'], [3, 3, head, 'reviewed']]) assert.equal(result([passed, post(2, chairTag('hold', on)), ruling(round, at)]), want, 'a hold of round ' + on + ' and a clear of round ' + round);
  // Astra on 4757: a pass tag of round 2 was left under a plain FIX FIRST of round 3. The commit on that line failed, not the one of the tag.
  const older = 'c'.repeat(40), leftover = post(5, third.body.replace(head, other) + '\n\n' + tag.replace(head, older).replace('round=1', 'round=2'));
  for (const [at, want] of [[other, 'reviewed'], [older, 'held'], [head, 'reviewed']]) assert.equal(result([passed, leftover, ruling(3, at)]), want, 'round 3 over a leftover tag, and a clear at ' + at.slice(0, 4));
  for (const words of ['(R4 only if tests pass)', '(R4 pending test results)', '(R4 _pending_)', '(R4 __HOLD__)']) {
    assert.equal(result([passed, third, ruling(3, head, 'Chair Gate: cleared ' + words)]), 'held', words);
    assert.equal(result([passed, third, post(1, 'Chair Gate: cleared ' + words)]), 'held', words + ' with no tag');
  }
  // Line 1 of a clear is the plain ruling, and line 1 of a pass the plain verdict. Any more words there take it back (Neon's repros on 4757).
  for (const top of ['Chair Gate: cleared, but DO NOT MERGE.', 'Chair Gate: cleared, but FIX FIRST.', 'Astra 6.3 blind review R3: FIX FIRST at ' + head, 'Chair Gate: not a new merge gate.', 'Not a merge blocker.\n\nDo not merge.', 'The PR is split.']) assert.equal(result([passed, third, ruling(3, head, top)]), 'held', top);
  for (const tail of [' - FIX FIRST', ', FIX FIRST', ' (DO NOT MERGE)', ' (HOLD)', ' (conditional on fixing crash)', ': no longer a pass', ' - VETO', '|FIX FIRST', ', or ' + other]) for (const beside of [[], [passed]]) {
    assert.notEqual(result([...beside, post(1, pass + tail + '\n\n' + tag)]), 'reviewed', pass + tail);
  }
  for (const tail of [', ' + other, ' (' + other + ')']) assert.notEqual(result([post(1, pass + tail + '\n\n' + tag)]), 'reviewed', 'a second commit: ' + tail);
  assert.equal(result([passed, third, post(4, '> ' + chairTag('clear', 3))]), 'held');
  assert.equal(result([passed, post(2, chairTag('hold', 1, other))]), 'held');
  assert.equal(result([passed, post(2, chairTag('hold', 1)), post(1, chairTag('clear', 1))]), 'held');
  assert.equal(result([passed, post(2, chairTag('hold', 1)), ruling(1, head)]), 'reviewed');
  // A valid tag is all that is read, by the older words of this file too. The same words without one still count.
  const loud = pass + '\n\nHold this PR (never passing `{}`). DO NOT MERGE unless R._end_hold is off.';
  assert.equal(result([post(2, loud)]), 'held');
  assert.equal(result([post(2, loud + '\n\n' + tag)]), 'reviewed');
  for (const below of ['', '\n\n' + tag]) assert.equal(headReviewed(head, [], [post(2, pass), post(1, 'Board HOLD (the queue)' + below)]), false);
  // A vs-hold holds every head until that reviewer passes this one.
  assert.equal(result([passed, post(2, holdTag('neon', other))]), 'held');
  assert.equal(result([post(4, holdTag('neon', other)), passed]), 'reviewed');
  assert.equal(result([post(4, holdTag('astra')), passed]), 'held');
  const held = review('Not yet.\n\n' + holdTag('neon', other), 'COMMENTED', other);   // two hours ago
  assert.equal(result([passed], [held]), 'held');
  assert.equal(result([post(1, pass)], [held]), 'reviewed');
  // An Artoo note that calls itself no merge gate is nothing to fix (comment 8100199749 on PR 4731). A real stop in one still is.
  const note4731 = '**Artoo\u2019s review:** Small remaining live sweep classification gap (not a new merge gate). At R2 `' + head + '`, every exact-head Artoo review opener is a standing fix. Please distinguish actionable holds.';
  assert.equal(result([passed, post(2, note4731)]), 'reviewed');
  assert.equal(result([post(2, note4731)]), 'waiting');
  assert.equal(sweep([passed, post(2, note4731.replace(' (not a new merge gate)', ''))]).needsFix[0]?.reason, 'Artoo');
  assert.equal(result([passed, post(2, note4731 + '\n\nDo not merge this PR.')]), 'held');
  // On the account's own PR the merge order is a review that only comments. It counts at this head alone, and lifts no hold.
  const order = 'Board (review): MERGE at ' + head + '\n\nAll checks are green.';
  assert.equal(result([], [review(order)]), 'reviewed');
  assert.equal(result([], [review(order.replace(head, other), 'COMMENTED', other)]), 'waiting');
  assert.equal(result([], [review('Thanks.')]), 'waiting');
  for (const h of [1, 5]) assert.equal(result([post(h, 'Board: HOLD')], [review(order)]), 'held');
}
// Artoo on PR 3905: Neon's delta-look opener at the head is a blocker; a plain look status note is not a review.
const lookOpener = analyzeWaiting({ pulls: [pr(51), pr(52)], comments: [
  note(51, 1, 'Neon look r3 (delta): **FIX FIRST** (head `abcdef12`, code `e652805d`)'),
  note(52, 1, 'Neon look started on abcdef12, pictures next'),
] }, now);
assert.deepEqual(lookOpener.needsFix.map(x => x.pr), [51]);
assert.deepEqual(lookOpener.unreviewed.map(x => x.pr), [52]);
const look = { target: 101, pin: 'abcdef12', pr: 71, file: 'look.md', verdict: 'FIX FIRST', at: t(4) };
const withLook = { openIssues: [job(101, ['opus'], '## THIS IS THE JOB NOW')], reviews: [look],
  pulls: [pr(61, { body: 'Refs #101', draft: true })] };
assert.match(reportWaiting(analyzeWaiting(withLook, now)), /#101 FIX FIRST: look.md .*work PR #61/);
assert.equal(analyzeWaiting({ ...withLook, pulls: [pr(61, { body: 'Refs #101', head_date: t(110) })],
  reviews: [{ ...look, at: t(100) }] }, now).needsFix.length, 1);
const settled = analyzeWaiting({ ...withLook, comments: [note(61, 2, 'Board review at abcdef12: MERGE')] }, now);
assert.deepEqual(settled.needsFix, []);
assert.deepEqual(settled.neon, []);
assert.deepEqual(settled.unreviewed.map(x => x.pr), [61]); // still a green draft
assert.deepEqual(analyzeWaiting({ ...withLook, reviews: [{ ...look, pin: 'deadbeef' }] }, now).needsFix, []);

const run = '## THIS IS THE JOB NOW (Board Dec 7 2026 10:30 UTC)\n';
const merged = fields => ({ state: 'closed', merged_at: t(5), ...fields });
const jobs = analyzeWaiting({
  openIssues: [
    ...[101, 102, 103, 104].map(n => job(n, ['opus'], run, 1)),
    job(105, ['opus'], 'Branch: none (desk)\n' + run),
    job(106, ['opus'], run + 'Hold: after playtest\n## Done\nHold lifted'),
    job(107, ['opus'], run + '## Done\nHold: wait for Ryan'),
    job(108, ['blocked'], run), job(109, ['codex'], run + '**Hold:** later'),
    job(110, ['opus'], run + 'Hold: waiting\nHold lifted'),
    job(111, ['opus'], '## THIS IS THE JOB NOW (run 2)\n', 1),
  ],
  pulls: [
    merged({ head: 'codex/issue-101-arm' }), merged({ title: 'Issue 102: delivered' }), merged({ body: 'Refs #103' }),
    merged({ body: 'Refs #104', merged_at: t(6) }), merged({ body: 'Refs #111' }),
    pr(51, { head: 'opus/issue-108', mergeable_state: 'dirty' }),
    pr(52, { body: 'Refs #109', mergeable_state: 'dirty' }),
    pr(53, { mergeable_state: 'dirty' }), pr(54, { mergeable_state: 'dirty' }), pr(55, { mergeable_state: 'dirty' }),
  ],
  comments: [note(53, 3, 'Board HOLD (Ryan)'), note(54, 2, 'Board HOLD'), note(54, 1, 'Board HOLD lifted'),
    { ...note(55, 3, 'Board HOLD'), user: 'outsider' }],
}, now);
assert.deepEqual(jobs.idle.map(x => x.issue).sort(), [104, 107, 110, 111]);
assert.deepEqual(jobs.held.map(x => x.issue), [106, 109]);
assert.deepEqual(jobs.conflict.map(x => x.pr), [54, 55]);
assert.deepEqual(jobs.unreviewed.map(x => x.pr), [54, 55]);

// Issue 3927 fix 1: a blocked job is inspected, not skipped. Its prerequisites are split into merged, closed unmerged
// and open, with a suggested action. Nothing is released: the analysis only returns text.
{
  const held = (n, body, labels = ['opus', 'blocked']) => job(n, labels, body, 3);
  const b = analyzeWaiting({
    openIssues: [
      held(901, '**Hold (Board):** touches gpu_slots.js like PR 3863. Start after PR 3863 merges.\n## THIS IS THE JOB NOW (run 1)\n'),
      held(902, '## THIS IS THE JOB NOW (run 2)\nHOLD until PR 3093 (Bet D stand-in) lands.\n'),
      held(903, '**Hold:** waits for Ryan\'s per-faction OK (#3245).\n## THIS IS THE JOB NOW: run 2\n'),
      held(904, '## Deferred to after the playtest (Board Dec 13 2026)\nThe safeguard stays.\n## Older\nHOLD until PR 3093 merges.\n'),
      held(905, '**Hold:** queue after issue 3700 is done and issue 3701 is done.\n## THIS IS THE JOB NOW (run 1)\n'),
      job(906, ['codex'], '## THIS IS THE JOB NOW (run 3)\nHOLD: start only when PR 3093 merges.\n'), // text hold, no blocked label
      job(3245, ['opus'], 'tracker', 1),
      held(907, '**Hold:** run 2 waits on the publish (#3804).\n## THIS IS THE JOB NOW (run 1)\n'),
      job(3804, ['codex', 'blocked'], '## THIS IS THE JOB NOW: run 2 (Board Dec 7 2026 10:00 UTC)\n', 1),
      job(3805, ['codex', 'running'], '## THIS IS THE JOB NOW: run 2 (Board Dec 7 2026 10:00 UTC)\n', 1),
      held(910, '**Hold:** waits on #3805 run 2.\n## THIS IS THE JOB NOW (run 1)\n'),
      { ...held(908, '**Hold:** start after PR 3863 merges.\n## THIS IS THE JOB NOW (run 1)\n'), title: 'Balance (post-playtest)' },
      held(909, '**Hold (after the playtest):** PR 3093 was the path.\n## THIS IS THE JOB NOW (run 1)\n'),
    ],
    issues: [
      { number: 3700, state: 'closed', state_reason: 'completed', closed_at: t(30) },
      { number: 3701, state: 'closed', state_reason: 'not_planned', closed_at: t(4) },
    ],
    pulls: [
      { number: 3863, state: 'closed', merged_at: t(5), head: 'codex/issue-3854', title: 'Issue 3854: janitor', body: '' },
      { number: 3093, state: 'closed', merged_at: null, updated_at: t(30), head: 'claude/project-thread-x', title: 'Bet D', body: 'Refs #3080' },
      { number: 3813, state: 'closed', merged_at: t(3), head: 'codex/issue-3804', title: 'Issue 3804: Colab publish', body: '' },
      { number: 3814, state: 'closed', merged_at: t(9), head: 'codex/issue-3805', title: 'Issue 3805: run 1', body: '' },
    ],
  }, now);
  const by = n => b.holds.find(x => x.issue === n);
  assert.deepEqual(b.holds.map(x => x.issue).sort(), [3804, 901, 902, 903, 904, 905, 906, 907, 908, 909, 910], 'every held job is listed');
  assert.deepEqual([by(907).action, by(907).open], ['retain', [3804]], 'a prerequisite that is itself held has not landed');
  assert.deepEqual([by(910).action, by(910).open], ['retain', [3805]], 'run 1 of #3805 merged, but its current run 2 has not landed');
  assert.deepEqual([by(908).action, by(908).merged], ['retain', [3863]], 'a post-playtest hold is retained even when its PR landed');
  assert.match(by(908).why, /already landed/);
  assert.deepEqual([by(909).action, by(909).closedUnmerged], ['retain', [3093]]);
  assert.match(by(909).why, /#3093 closed without merging, so name a replacement/);
  assert.deepEqual([by(901).action, by(901).merged], ['release', [3863]]);
  assert.deepEqual([by(902).action, by(902).closedUnmerged], ['replace', [3093]]);
  assert.deepEqual([by(903).action, by(903).open], ['retain', [3245]]);
  assert.equal(by(904).action, 'retain');
  assert.deepEqual(by(904).merged.concat(by(904).closedUnmerged, by(904).open), [], 'older sections are history, not prerequisites');
  assert.match(by(904).why, /post-playtest, shelved or deferred/);
  assert.deepEqual([by(905).action, by(905).merged, by(905).closedUnmerged], ['replace', [3700], [3701]]);
  assert.deepEqual([by(906).action, by(906).blocked], ['replace', false], 'a closed-unmerged PR never lifts a text hold silently');
  assert.deepEqual(b.idle, [], 'a held job never shows as idle');
  const md = reportWaiting(b);
  assert.match(md, /## Held jobs, inspected \(suggested action for the Board; nothing is released automatically\) \(11\)/);
  assert.match(md, /- #901 job 901 \[blocked\]: RELEASE \(every named prerequisite merged and no later Board note; check the hold and Done when, then lift it by hand, 5 h ago\); prerequisites: merged #3863 \*\*OVER 2 H\*\*/);
  assert.match(md, /- #902 job 902 \[blocked\]: REPLACE \(#3093 closed without merging; .*\); prerequisites: closed unmerged #3093/);
  assert.match(md, /- #903 job 903 \[blocked\]: RETAIN \(waits on #3245\); prerequisites: open #3245$/m);
  assert.match(md, /- #905 .*prerequisites: merged #3700; closed unmerged #3701/);
  assert.match(md, /Waiting with nobody moving it: 4 items, 4 over 2 hours/, 'release and replace count; retain does not');
  assert.match(md, /Held and still waiting \(not counted\): none\./, 'a counted hold is not also listed as not counted');
}

// Artoo on PR 3929, finding 2: a merged prerequisite is not finished proof. The #3759 shape: its hold named PR 3863
// (merged), and a later Board note keeps the issue for a live admission proof. List the merge; do not say release.
{
  const h = (n, body) => job(n, ['opus', 'blocked'], body, 3);
  const merged3863 = { number: 3863, state: 'closed', merged_at: t(5), head: 'codex/issue-3854', title: 'Issue 3854: janitor', body: '' };
  const note = (issue, hoursAgo, body, user = 'rcbailey12') => ({ issue: String(issue), user, created_at: t(hoursAgo), body });
  const r = analyzeWaiting({
    openIssues: [
      h(921, '**Hold (Board):** start after PR 3863 merges, on its head.\n## THIS IS THE JOB NOW (Board, Dec 7 2026: run 1)\n'),
      h(922, '**Hold:** start after PR 3863 merges and the PC proof run shows DISK_OK.\n## THIS IS THE JOB NOW (run 1)\n'),
      h(923, '**Hold:** start after PR 3863 merges.\n## THIS IS THE JOB NOW (run 1)\n'),
      h(924, '**Hold:** start after PR 3863 merges.\n## THIS IS THE JOB NOW (run 1)\n'),
    ],
    pulls: [merged3863],
    issueComments: [
      note(921, 0.5, 'Board (Dec 7, on Ryan\'s plan): this issue stays the home for the live proof.'),
      note(923, 6, 'Board: queued behind PR 3863.'),                       // before the merge: still release
      note(924, 0.5, 'Board: keep it', 'outsider'),                        // an outside account is not the Board
    ],
  }, now);
  const by = n => r.holds.find(x => x.issue === n);
  assert.deepEqual([by(921).action, by(921).merged], ['retain', [3863]], 'a later Board note keeps the hold (Artoo, #3759)');
  assert.match(by(921).why, /a Board note at .* came after, so follow that note/);
  assert.deepEqual([by(922).action, by(922).merged], ['retain', [3863]], 'a hold that also asks for proof is not released by the merge');
  assert.match(by(922).why, /also asks for "proof"/);
  assert.equal(by(923).action, 'release');
  assert.equal(by(924).action, 'release');
  assert.match(reportWaiting(r), /Waiting with nobody moving it: 2 items/);
}

// Artoo on PR 3929 at 65d2365f: the #3077 shape. PR 3093 closed unmerged, but its #3080 completed through PR 3670, so
// it is superseded, not failed; and #3065 is still open, so the hold is retained and not counted as overdue.
{
  const r = analyzeWaiting({
    openIssues: [
      job(3077, ['opus', 'blocked'], '**Hold:** after the trim pilot #3065 stage B and #3064; PR 3093 (#3080, Bet D) is the stand-in.\n## THIS IS THE JOB NOW (run 1)\n', 3),
      job(3065, ['opus', 'running'], '## THIS IS THE JOB NOW (run 6)\n', 1),
      job(931, ['opus', 'blocked'], '**Hold:** start after PR 3093 merges.\n## THIS IS THE JOB NOW (run 1)\n', 3),
      job(932, ['opus', 'blocked'], '**Hold:** start after PR 3094 merges and #3065 lands.\n## THIS IS THE JOB NOW (run 1)\n', 3),
    ],
    issues: [
      { number: 3064, state: 'closed', state_reason: 'completed', closed_at: t(60) },
      { number: 3080, state: 'closed', state_reason: 'completed', closed_at: t(50) },
    ],
    pulls: [
      { number: 3093, state: 'closed', merged_at: null, updated_at: t(52), head: 'claude/project-thread-k0iuxb', title: 'Bet D', body: 'Refs #3080' },
      { number: 3670, state: 'closed', merged_at: t(50), head: 'neon/issue-3080', title: 'Issue 3080: destruct stand-in (Bet D)', body: 'Refs #3080' },
      { number: 3094, state: 'closed', merged_at: null, updated_at: t(52), head: 'claude/project-thread-zz', title: 'Dead end', body: 'Refs #3999' },
    ],
  }, now);
  const by = n => r.holds.find(x => x.issue === n);
  assert.equal(by(3077).action, 'retain', 'the #3077 shape is retained');
  assert.deepEqual(by(3077).closedUnmerged, [], 'a superseded PR is not a failed prerequisite');
  assert.ok(by(3077).merged.includes('3093 (superseded)') && by(3077).open.includes(3065));
  assert.equal(by(931).action, 'release', 'a hold on a superseded PR lifts like a merged one');
  assert.deepEqual([by(932).action, by(932).closedUnmerged, by(932).open], ['retain', [3094], [3065]], 'open work keeps the hold');
  assert.match(by(932).why, /waits on #3065; #3094 also closed without merging/);
  const md = reportWaiting(r);
  assert.match(md, /- #3077 .*RETAIN \(waits on #3065\); prerequisites: merged #3064, #3093 \(superseded\), #3080; open #3065$/m);
  assert.match(md, /Waiting with nobody moving it: 1 items/, 'only the releasable hold counts');
}

// Artoo on PR 3929, finding 1: a seat's real build branch delivers, Neon included (neon/issue-3857, PR 3862 delivered
// #3857's mockups). A look arm or a known review record does not.
{
  const start = runStart({ created_at: '2026-12-13T18:00:00Z' }, '## THIS IS THE JOB NOW (Board Dec 13 2026 19:30 UTC: run 1)\n');
  const build = { number: 3862, state: 'closed', merged_at: '2026-12-13T20:37:46Z', head: 'neon/issue-3857',
    title: 'Issue 3857: Tier 3 UI: three Nano Banana 3 options each for the Admiral Desk and Settings screens', body: '' };
  assert.equal(deliversRun(build, start), true, 'a Neon build branch delivers its job');
  assert.equal(deliversRun({ ...build, head: 'codex/issue-3857' }, start), true);
  assert.equal(deliversRun({ ...build, head: 'neon/issue-3857-look' }, start), false, 'a look arm does not');
  assert.equal(deliversRun({ ...build, head: 'neon/issue-3857-look-r2' }, start), false);
  assert.equal(deliversRun({ ...build, head: 'neon/issue-3857-review' }, start), false);
  assert.equal(deliversRun(build, start, new Set([3862])), false, 'a PR known to add a Neon review record does not');
  const w2 = analyzeWaiting({ openIssues: [job(3857, ['neon'], '## THIS IS THE JOB NOW (Board Dec 13 2026 19:30 UTC: run 1)\n', 1)], pulls: [build] }, now + 7 * 24 * 3600e3);
  assert.deepEqual(w2.idle, [], 'delivered by the Neon build');
}

// Issue 3927 fix 2: delivery counts against the current run only. The #3864 shape: run 2's heading has a date and no
// time, and run 1's PR 3871 merged at 22:02 that same day. Before the fix the heading parsed as 00:00 and PR 3871 hid
// the reopened job. It must stay visible until run 2's own work lands.
{
  const at = Date.parse('2026-12-14T00:05:00Z');
  const o3 = { number: 3864, title: 'Meridian O3 flat albedo', labels: ['opus'], created_at: '2026-12-13T18:12:30Z', updated_at: '2026-12-13T23:40:30Z',
    body: 'Owner: opus\n## THIS IS THE JOB NOW: run 2 (Board Dec 13 2026: Colab strict fail after PR 3871)\nProve it at x64.\n## Done: run 1\nold\n' };
  const run1 = { number: 3871, state: 'closed', created_at: '2026-12-13T18:56:37Z', merged_at: '2026-12-13T22:02:28Z',
    head: 'claude/project-thread-x97n1z', title: 'Fix Meridian O3 flat albedo: lens keep-out stripped the module panels (#3864)', body: 'Refs #3864' };
  const idle = (pulls, now2 = at, issue = o3) => analyzeWaiting({ openIssues: [issue], pulls }, now2).idle.map(x => x.issue);
  assert.deepEqual(idle([run1]), [3864], 'run 1 merged earlier the same day does not deliver run 2');
  assert.deepEqual(idle([{ ...run1, title: 'Issue 3864 run 1: lens keep-out' }]), [3864], 'a PR naming run 1 never delivers run 2');
  const look = { number: 3880, state: 'closed', merged_at: '2026-12-13T23:55:00Z', head: 'neon/issue-3864-look', title: 'Issue 3864 run 2: look', body: 'Refs #3864' };
  assert.deepEqual(idle([run1, look]), [3864], 'a review-only change does not deliver the run');
  const run2 = { number: 3930, state: 'closed', created_at: '2026-12-13T23:30:00Z', merged_at: '2026-12-13T23:58:00Z',
    head: 'claude/project-thread-abc', title: 'O3 albedo at x64 (#3864 run 2)', body: 'Refs #3864' };
  assert.deepEqual(idle([run1, run2]), [], 'run 2 named and merged that day delivers it');
  const later = { ...run2, title: 'O3 albedo at x64', merged_at: '2026-12-14T09:00:00Z' };
  assert.deepEqual(idle([run1, later], Date.parse('2026-12-14T10:00:00Z')), [], 'merged after the heading date delivers it');
  // A timed heading keeps its time; a run-1 PR merged after a later timed run 2 still does not count.
  const timed = { ...o3, body: o3.body.replace('Dec 13 2026:', 'Dec 13 2026 23:12 UTC:') };
  assert.deepEqual(idle([{ ...run1, title: 'Issue 3864 run 1', merged_at: '2026-12-13T23:20:00Z' }], at, timed), [3864]);
  assert.deepEqual(idle([{ ...run1, merged_at: '2026-12-13T23:20:00Z' }], at, timed), [], 'an unnamed PR merged after a timed start delivers');
}

// Issue 4619: a heading with no year takes it from the update that followed it, across New Year too.
{
  const start = (heading, updated_at) => new Date(runStart({ updated_at }, '## THIS IS THE JOB NOW (Board ' + heading + ': run 2)\n').at).toISOString();
  for (const [heading, updated, expected] of [
    ['Dec 30, 18:00 UTC', '2027-01-02T09:00:00Z', '2026-12-30T18:00:00.000Z'],
    ['Dec 30', '2027-01-02T09:00:00Z', '2026-12-30T00:00:00.000Z'],
    ['Dec 31 23:50 UTC', '2027-01-01T00:05:00Z', '2026-12-31T23:50:00.000Z'],
    ['Jan 1, 00:05 UTC', '2027-01-01T00:05:00Z', '2027-01-01T00:05:00.000Z'],
    ['Jan 2, 08:00 UTC', '2026-12-31T22:00:00Z', '2027-01-02T08:00:00.000Z'],
    ['Dec 13 19:30 UTC', '2026-12-14T09:00:00Z', '2026-12-13T19:30:00.000Z'],
    ['Dec 10, 18:00 UTC', '2027-08-20T09:00:00Z', '2026-12-10T18:00:00.000Z'], // an old heading is never in the future
    ['Dec 30 2026, 18:00 UTC', '2027-01-02T09:00:00Z', '2026-12-30T18:00:00.000Z'],
    ['2026-12-30 18:00', '2027-01-02T09:00:00Z', '2026-12-30T18:00:00.000Z'],
    ['Feb 31', '2027-03-04T09:00:00Z', '2027-03-04T09:00:00.000Z'], // no such day: the update time stands in
  ]) assert.equal(start(heading, updated), expected, heading + ' updated ' + updated);
  // The effect on the report: work merged on New Year's Eve delivers the Dec 30 run instead of leaving it idle.
  const issue = { ...job(4700, ['opus'], '## THIS IS THE JOB NOW (Board Dec 30, 18:00 UTC: run 1)\n'), updated_at: '2027-01-02T09:00:00Z' };
  const landed = { number: 4701, state: 'closed', merged_at: '2026-12-31T12:00:00Z', head: 'opus/issue-4700', title: 'Issue 4700: x', body: '' };
  const idle = pulls => analyzeWaiting({ openIssues: [issue], pulls }, Date.parse('2027-01-02T10:00:00Z')).idle.map(x => x.issue);
  assert.deepEqual(idle([landed]), []);
  assert.deepEqual(idle([{ ...landed, merged_at: '2026-12-29T12:00:00Z' }]), [4700], 'work from before the run does not deliver it');
}

// The hourly job checks out only the paths stale_work.yml lists. The year of a heading must come out right there too.
{
  const fs = require('node:fs'), os = require('node:os'), path = require('node:path'), { execFileSync } = require('node:child_process');
  const { removeTestDir } = require('./test_teardown');
  const root = path.resolve(__dirname, '../../..'), workflow = fs.readFileSync(path.join(root, '.github/workflows/stale_work.yml'), 'utf8');
  const listed = /sparse-checkout: \|\r?\n((?: {12}\S+\r?\n)+)/.exec(workflow)[1].trim().split(/\s+/);
  const parser = 'tools/pc/review_verdict.js';
  assert.ok(listed.includes(parser), 'stale_work.yml must check out ' + parser);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'waiting-work-hourly-'));
  try {
    for (const file of listed) fs.cpSync(path.join(root, file), path.join(dir, file), { recursive: true });
    const year = execFileSync(process.execPath, ['-e', `
      require('./contrib/opus/tools/stale_work.js'); // what the job runs
      const { runStart, headReviewed } = require('./contrib/opus/tools/waiting_work.js');
      const head = 'a1'.repeat(20), pass = { user: 'rcbailey12', body: 'Neon (review): CODE PASS at ' + head };
      if (!headReviewed(head, [], [pass]) || headReviewed(head, [], [{ ...pass, body: pass.body + '\\nWithdrawn.' }])) throw Error('sparse verdict');
      const { at } = runStart({ updated_at: '2027-01-02T09:00:00Z' }, '## THIS IS THE JOB NOW (Board Dec 30, 18:00 UTC: run 2)');
      console.log(new Date(at).toISOString());`], { cwd: dir, encoding: 'utf8', windowsHide: true });
    assert.equal(year.trim(), '2026-12-30T18:00:00.000Z', 'the hourly checkout reads the same year');
    fs.unlinkSync(path.join(dir, parser));
    const missing = require('node:child_process').spawnSync(process.execPath, ['contrib/opus/tools/stale_work.js', '--data', 'unused.json'],
      { cwd: dir, encoding: 'utf8', windowsHide: true });
    assert.equal(missing.status, 1);
    assert.equal(missing.stdout, '');
    assert.match(missing.stderr, /Cannot load tools\/pc\/review_verdict\.js.*stale_work\.yml sparse checkout/);
  } finally { removeTestDir(dir); }
}

// An empty board says so.
const quiet = reportWaiting(analyzeWaiting({ openIssues: [], issues: [], pulls: [], reviews: [] }, now));
assert.match(quiet, /0 items, 0 over 2 hours/);
console.log('waiting_work_tests: PASS (idle job, lifted holds, held jobs inspected, current-run delivery, New Year headings, Neon verdicts, unreviewed green, no checks, conflict)');

// Optional: node contrib/opus/tools/waiting_work_tests.js --snapshot <unpacked snap directory>
// The audit saved REST issues, not pulls. Join branch names from the PR bodies and pinned comments to
// checks_runs. For older PRs use the recorded green/conflict states in #3222. Leave unknown pins unknown.
function replay(dir) {
  const fs = require('node:fs');
  const path = require('node:path');
  const { execFileSync } = require('node:child_process');
  const { fetchWaiting } = require('./waiting_work.js');
  const read = file => JSON.parse(fs.readFileSync(path.join(dir, file + '.json'), 'utf8'));
  const meta = read('meta');
  assert.equal(meta.taken_at, '2026-12-13T19:25Z');
  assert.equal(meta.main, 'f745f93196d6937da7c7dab9e3f4fb7d107a308d');
  const at = Date.parse(meta.taken_at);
  const open = read('items_open'), closed = read('items_closed_since_1208');
  const checks = read('ci/checks_runs');
  const prior = open.find(i => i.number === 3222).body;
  const section = title => prior.split('## ' + title)[1].split('\n## ')[0];
  const looks = new Map([...prior.matchAll(/: (\w+\.md) \(review PR #(\d+)/g)].map(m => [Number(m[2]), 'contrib/neon/reviews/' + m[1]]));
  const comments = [];
  const pulls = [...open, ...closed].filter(i => i.pull_request).map(p => {
    const cm = p.state === 'open' && p.comments ? read('comments/' + p.number) : [];
    for (const c of cm) comments.push({ issue: p.number, user: c.user.login, body: c.body, created_at: c.created_at, updated_at: c.updated_at });
    const evidence = [p.body, ...cm.map(c => c.body)].join('\n');
    const branch = /(?:from|to) branch ([\w/-]+)\./.exec(p.body)?.[1] ||
      (p.state === 'open' && checks.find(r => evidence.includes(r.head_branch) || evidence.includes(r.head_sha.slice(0, 8)))?.head_branch);
    const run = p.state === 'open' ? checks.find(r => r.head_branch === branch) : null;
    const listed = title => section(title).includes('- #' + p.number + ' ');
    return { ...p, merged_at: p.pull_request.merged_at, head: branch || run?.head_branch || '',
      head_sha: run?.head_sha, head_date: run?.created_at || p.created_at, green_at: run?.updated_at,
      mergeable_state: listed('Pull requests that conflict') ? 'dirty' : 'unknown',
      checks: run ? run.conclusion || 'pending' : listed('Green pull requests waiting') ? 'success' : 'unknown' };
  });
  const issues = items => items.filter(i => !i.pull_request).map(i => ({ ...i, labels: i.labels.map(l => l.name) }));
  const base = { pulls, comments, issues: issues(closed) };
  const input = fetchWaiting(meta.repo, at, base, ([, url]) => {
    if (url.includes('/issues?')) return issues(open).map(i => JSON.stringify(i)).join('\n');
    if (url.includes('/commits/')) return checks.find(r => url.endsWith('/' + r.head_sha))?.created_at || '';
    if (url.includes('/reviews?')) return ''; // formal reviews were not archived
    if (url.includes('/contents/')) {
      const file = url.split('/contents/')[1].split('?')[0];
      return execFileSync('git', ['show', meta.main + ':' + file], { encoding: 'utf8' });
    }
    const number = Number(/\/pulls\/(\d+)/.exec(url)[1]);
    if (url.includes('/files?')) return looks.has(number) ? JSON.stringify({ filename: looks.get(number) }) : '';
    return '{}';
  });
  const result = analyzeWaiting(input, at);
  const report = reportWaiting(result);
  console.log(report);
  assert.match(report, /#3836 FIX FIRST: look_3836_pearl_r1.md .*work PR #3845/);
  assert.match(report, /#3848 Artoo:/);
  assert.match(report, /#3816 .*\(draft, green for/);
  assert.ok(result.heldPrs.includes(2934) && result.heldPrs.includes(3381));
  assert.ok(input.pulls.find(p => p.number === 3863).head_sha.startsWith('51b5837f'));
  assert.ok(!result.needsFix.some(x => x.pr === 3863), '51b5837f superseded the c9d9165b finding');
  assert.doesNotMatch(report, /#(?:3140|3376|3810|3773|3832|2934|3381|3865)\b.*OVER 2 H/);
  assert.ok(!result.idle.some(x => [3140, 3376, 3810, 3773, 3832, 3865].includes(x.issue)));
  const stale = require('./stale_work.js');
  const sweep = stale.analyze({ ...input, branches: [] }, [], at);
  assert.ok(sweep.out.green.some(x => x.pr === 3381));
  const full = stale.report({ ...sweep, waiting: result }, at, []);
  assert.doesNotMatch(full, /^- #(?:2934|3381) .*\(untouched/m);
  console.log('waiting_work_tests: Dec 13 19:25Z replay PASS');
}
if (process.argv[2] === '--snapshot') replay(process.argv[3]);
