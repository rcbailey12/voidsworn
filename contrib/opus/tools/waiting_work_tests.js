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
const sha = 'abcdef1234567890abcdef1234567890abcdef12';
assert.equal(headReviewed(sha, [], [{ user: 'board', body: 'GPU queued for this PR' }]), false);
assert.equal(headReviewed(sha, [{ commit_id: 'old0000000000000', user: 'board' }], []), false);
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
assert.deepEqual(reviews.needsFix.map(x => x.pr), [41, 43, 45, 42, 46]);
assert.deepEqual(reviews.unreviewed.map(x => x.pr), [47, 49]);
assert.match(reportWaiting(reviews), /## Needs fix \(5\)/);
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

// Issue 4619: CODE PASS is a review (RULEBOOK 2.10). Reviews are blind, so a pass settles only a finding by the same named reviewer
// on that head: CODE PASS one on code, PASS one of a look. tools/pc/review_verdict.js alone says what a CODE PASS is. Only the
// Board's MERGE or APPROVE, or a formal approval, settles everything.
{
  const { verdictsAt } = require('../../../tools/pc/review_verdict.js');
  const at = sha, other = '12345678'.repeat(5);
  const tag = (name, verdict, on = sha) => '\n\nNotes.\n\n<!-- vs-verdict reviewer=' + name + ' round=1 verdict=' + verdict + ' at=' + on + ' -->';
  const formal = (state, body = '') => [{ user: 'rcbailey12', commit_id: sha, state, submitted_at: t(state === 'APPROVED' ? 1 : 9), body }];
  const neonFix = 'Neon blind review R1: FIX FIRST at ' + at, codexFix = 'Codex blind review R1: FIX FIRST at ' + at;
  const neonPass = 'Neon blind review R2: CODE PASS at ' + at, lookFix = 'Neon look r1: FIX FIRST (head ' + at + ')';
  // What the verdict reader says of one comment. It alone grants a CODE PASS, and it may word a hold in its own way, so rows ask it.
  const told = body => [...verdictsAt([{ user: { login: 'rcbailey12' }, body }], sha).values()];
  const nameless = 'CODE PASS at ' + at + tag('neon', 'CODE_PASS'), lineThree = 'Review\nHead: ' + at + '\nVerdict: FIX FIRST (Neon)';
  const codexPass = 'Codex blind review R2: CODE PASS at ' + at, far = '\n\n' + 'I read this file.\n'.repeat(14) + '\n';
  // Lines that hold, under the word the report shows.
  const holds = Object.entries({
    HOLD: ['Verdict: HOLD', '**Verdict:** hold', '> Verdict: HOLD', '- Verdict: `HOLD`', '| Verdict | HOLD |', '## Verdict\n\nHOLD', 'Verdict: HO<!-- x -->LD', 'Decision: hold until #4629 lands',
      'HOLD', 'On hold pending Ryan', '```\ncode\n```\nHOLD\n```\ncode\n```', '```\nnever closed\n\nVerdict: HOLD'],
    SUPERSEDED: ['Verdict: superseded', 'Superseded by the R3 review.', 'All seven files read. Superseded.', '| Codex | superseded |'],
    WITHDRAWN: ['Status: WITHDRAWN', 'This pass is withdrawn.', 'Tests pass, WITHDRAWN all the same', 'Verdict: CODE PASS on the wake code (withdrawn)'],
    'FIX FIRST': ['Verdict: Fix\nfirst', 'The R1 FIX FIRST is not fixed'],
    BLOCKED: ['Codex R2 verdict: blocked'],
    'REQUEST CHANGES': ['Verdict: request changes'],
    'DO NOT MERGE': ['All good. Do not merge.', 'The checks are green and I still say do not merge', 'Do  not merge', 'Green on all checks (do not merge, never merge)', 'Do\nnot\nmerge', '- Do **not**\n  merge'],
    'DO NOT AUTO-MERGE': ['Verdict: do not auto-merge', 'Do not auto-merge without a new review.', 'Do not auto\u2011merge unless Ryan says so', '> Do not\n> auto-merge'],
    "DON'T MERGE": ['Don\u2019t merge as it stands', 'don&#39;t merge'],
    'NO AUTO-MERGE': ['No auto-merge despite the green checks'],
    'DISABLE AUTO-MERGE': ['Please disable auto-merge'],
    'CANNOT APPROVE': ['I cannot approve this head'],
    'NOT A PASS': ['This is not a pass whatever the tag says'],
    'NO LONGER A PASS': ['No longer\na pass.', 'No longer  \na pass, see R4', 'No longer\\\na pass', 'No\nlonger\na\npass'],
    'NO LONGER VALID': ['Verdict: no longer valid'],
    'NO LONGER STANDS': ['After the rebase my CODE PASS no longer stands'],
    'RETRACT MY': ['I retract my CODE PASS.'],
    'ONE BLOCKER': ['One blocker, in the new check'],
    BLOCKERS: ['## Blockers\n\n1. the wake leaks', '## P1, blocking: the seed key breaks 30 saved runs', '**Blocking (INFERRED)** A hull keeps its old mips'],
    'UNCLEAR VERDICT': ['Verdict: needs another look', 'R4/verdict: needs another look', 'Verdict: CODE PASS once the wake is fixed', 'Verdict: CODE PASS on the\nwake code\nonce it is fixed', 'Status: ~~CODE PASS~~', 'Verdict: <del>CODE PASS</del>'],
  }).flatMap(([says, lines]) => lines.map(line => [line, says]));
  // A line that pins another commit.
  const pins = ['Commit reviewed: ' + other, 'Head:\n' + other, // the two from review round 4
    '**Commit reviewed:** `' + other + '`', 'Commit reviewed:\n\n`' + other + '`', 'Commit: ' + other, 'Pinned: ' + other, 'R4/Head: ' + other, '`Commit reviewed: ' + other + '`', '- `Head: ' + other + '`', 'Head: 2875433973', 'Commit reviewed: PR #4627 (' + other + ')', 'Commit reviewed: PR #4627\n(' + other + ')', 'Commit reviewed:\n\nPR #4627 (`' + other + '`)',
    'Head: ' + at + ', then ' + other, 'Merged with main. Head: ' + other, 'I went over the seven files again, reviewed commit: ' + other + '. Head: ' + at, 'Commit reviewed: PR #4627 for\nNeon at ' + other.replace(/1/g, 'a').toUpperCase(), 'I read all seven files twice. Commit reviewed: PR #4627 (' + other + ')', 'Verdict: CODE PASS (' + other + ')', 'I gave it a CODE PASS\nat ' + other, 'I went over the seven files again\u2028Head ' + other, 'Pinned head: PR #4627.\nAll of ' + other, 'Commits reviewed: ' + at + ' and\n' + other.replace(/1/g, 'a').toUpperCase(), 'Commit reviewed: the tip after merging main. ' + other, 'Pinned head:\n> ' + other, 'Head (R2): ' + other, '| Head | ' + other + ' |',
    'Head: ' + at + ' -> ' + other, 'Reviewed at ' + other.slice(0, 9), 'Verdict: CODE PASS at ' + other, 'This branch gets its CODE PASS at ' + other, tag('codex', 'CODE_PASS', other) + '\n\nMore notes.'];
  // Lines of honest passes, most of them from real ones, that hold nothing and pin nothing else. A line the reader holds counts for it.
  const lines = ['Verdict: **CODE PASS** on `' + at + '` (Refs #4276). No blockers found.', 'Blockers: none.', '## Blockers\n\nNone.', 'Status: clean', 'Nits (non-blocking): one word.', '### Not blocking',
    'This supersedes my earlier FIX FIRST verdict.', 'Both round 3 blockers are fixed.', 'R2 blocker: an old battle cancelled the new reads. Fixed.', '- Blocker 1 (the ambush strip): `_ends()` splits the fleet.', '- **Superseded read-ahead probe:** it drops E2.', 'Shreds use held velocity.', 'The bloom pass no longer reads depth.',
    'Lines like `Astra R2: FIX FIRST` would not match.', 'The label "JUMP TO HOLD THE STATION" fits.', 'Unsigned vetoes (VETO, Do not merge, Never merge) always hold.', '```\nVerdict: HOLD\nHead: ' + other + '\n```',
    'Head:\n' + at, 'Commit reviewed: `' + at + '`', 'Base: ' + other, 'Base commit: ' + other, 'Head: ' + at + ' (main at ' + other + ')', 'Head: ' + at + ' (base ' + other + ')', 'Head: ' + at + ', delta from R4 ' + other, 'Commits reviewed: ' + other + '..' + at, 'Merge base commit: ' + other, 'The suites passed at ' + other + '..' + at + '.', '- One wake fix\n- First the trail, then the glow.',
    'Main tip checks green (51731106186).', 'Confirmed that `Head: 123456789` pins nothing.', '```\n' + tag('neon', 'CODE_PASS', other).trim() + '\n```', 'The `verdict:` label is read on each line.', 'No merge conflicts.', 'The bloom pass\nno longer reads depth.', '- Superseded read-ahead\n  probe: it drops E2.', 'Clean merge with origin/main ' + other + '.', 'Zero overlap since merge-base `' + other + '`.', 'Tree `' + other + '`, delta from R1 ' + other];
  const honest = lines.filter(line => told(codexPass + far + line + tag('codex', 'CODE_PASS')).every(says => says === 'CODE PASS'));
  assert.ok(honest.length > lines.length * 0.7, 'the verdict reader takes most honest passes');
  const cases = [
    // [comments from oldest to newest, the finding still open (null: reviewed, undefined: no review counts), formal reviews]
    [['Neon blind review R1: CODE PASS at ' + at], null],
    [['**Claude blind review R2: CODE PASS** at `' + at + '`'], null], // PR 4607
    [['Neon (review): CODE PASS at ' + at + '\n\nNo blockers.'], null], // the helper's form
    [['Astra blind review R1: CODE PASS at ' + at, 'Neon blind review R1: CODE PASS at ' + at], null],
    [[neonFix, neonPass], null],
    [[neonFix, neonPass + tag('neon', 'CODE_PASS')], null],
    [[neonFix + tag('neon', 'FIX_FIRST'), 'Neon (review): CODE PASS at ' + at], null],
    [[neonFix, 'Neon blind review R2: CODE PASS at ' + at + ' (delta from R1 ' + other + ')' + tag('neon', 'CODE_PASS')], null],
    [['Opus blind review R1: FIX FIRST at ' + at, 'Claude blind review R2: CODE PASS at ' + at], null], // one family
    [['Astra blind review R1: FIX FIRST at ' + at, 'Codex blind review R2: CODE PASS at ' + at + tag('Codex', 'CODE_PASS')], null],
    [[neonFix, nameless], told(nameless)[0] === 'CODE PASS' ? null : 'FIX FIRST'], // a tag under a line that names nobody: the reader decides
    [['Board (review): FIX FIRST at ' + at, 'Board (review): CODE PASS at ' + at], null],
    [[codexFix, neonPass], 'FIX FIRST'],
    [[neonPass, codexFix], 'FIX FIRST'],
    [[codexFix, neonFix, neonPass], 'FIX FIRST'],
    [[codexFix, 'Board (review): CODE PASS at ' + at], 'FIX FIRST'],
    [['Astra blind review R1: FIX FIRST at ' + at, 'Neon (review): REQUEST CHANGES at ' + at], 'REQUEST CHANGES'], // the newest shows
    [['Neon blind review R1: BLOCKING at ' + at], 'BLOCKING'],
    [['Neon blind review R1: CODE PASS at ' + other], undefined], // another head: neither reviewed nor blocked
    [['Artoo’s review: ' + at + ' has two findings', neonPass], 'Artoo'],
    [['Artoo’s review: on main ' + other + ' there is a blocker for ' + at, 'Board (review): CODE PASS at ' + at], 'Artoo'],
    [['CODE PASS at ' + at], 'REQUEST CHANGES', formal('CHANGES_REQUESTED')],
    [['Neon (review): CODE PASS at ' + at], 'REQUEST CHANGES', formal('CHANGES_REQUESTED', 'Neon (review): FIX FIRST at ' + at)],
    [[], null, formal('COMMENTED', neonPass)],
    // Review round 3, case 1: words after the round do not hide who signs, and another reviewer's tag does not sign for them.
    [[codexFix, 'Neon blind review R2 (delta from R1): CODE PASS at ' + at + tag('codex', 'CODE_PASS')], 'FIX FIRST'],
    [['Neon blind review R2 (delta from R1): CODE PASS at ' + at + tag('codex', 'CODE_PASS')], 'UNCLEAR CODE PASS'],
    [[codexFix, 'Neon blind review R2, changes from R1: CODE PASS at ' + at + tag('codex', 'CODE_PASS')], 'FIX FIRST'],
    [[codexFix, neonPass + tag('codex', 'CODE_PASS')], 'FIX FIRST'],
    [[neonPass + tag('codex', 'CODE_PASS')], undefined],
    [[codexFix, 'Quoting ' + neonPass + tag('codex', 'CODE_PASS')], 'FIX FIRST'], // the reader takes this one, the sweep does not
    [['### ' + neonPass], null],
    [['_Neon_ blind review R2: CODE PASS at ' + at], undefined], // both must read the same name
    // Case 2: a hold, a withdrawal or "superseded" beats the pass beside it, and an older pass.
    ...[['HOLD'], ['superseded'], ['on hold', 'HOLD'], ['cancelled'], ['void'], ['veto'], ['no longer valid', 'NO LONGER']].flatMap(([word, says = word.toUpperCase()]) => [
      [[neonFix, neonPass + ' (' + word + ')' + tag('neon', 'CODE_PASS')], says],
      [['Neon blind review R1: CODE PASS at ' + at, neonPass + ' (' + word + ')'], says],
    ]),
    [[neonFix, 'Neon blind review R2: CODE PASS withdrawn at ' + at], 'WITHDRAWN'],
    [['Neon blind review R1: CODE PASS at ' + at, 'Neon blind review R2: CODE PASS withdrawn at ' + at + tag('neon', 'CODE_PASS')], 'WITHDRAWN'],
    [['Neon blind review R1: CODE PASS withdrawn at ' + at, neonPass], null],
    [['Neon blind review R1: CODE PASS at ' + at + ', but FIX FIRST on the docs'], 'FIX FIRST'],
    [[neonFix, neonPass + '\n\nVerdict: FIX FIRST'], 'FIX FIRST'],
    // Case 3: a second head line that names another commit, at the top or far below.
    ...['Head: ' + other, '**Head:** `' + other + '`', '- Reviewed commit: ' + other, 'PR #4627 head is now ' + other, 'Commit ' + other.slice(0, 8)].flatMap(line => [
      [[neonFix, neonPass + '\n\n' + line + tag('neon', 'CODE_PASS')], 'FIX FIRST'],
      [[neonFix, neonPass + '\n\nI read it all.'.repeat(20) + '\n\n' + line + tag('neon', 'CODE_PASS')], 'FIX FIRST'],
      [[lookFix, 'Neon look r2: PASS (head ' + at + ')\n\n' + line], 'FIX FIRST'],
      [[codexFix, 'Board (review): MERGE at ' + at + '\n\n' + line], 'FIX FIRST'],
    ]),
    [[neonFix, neonPass + '\n\nHead: ' + at + tag('neon', 'CODE_PASS')], null],
    [[neonPass + '\n\nHead: ' + other], undefined],
    // Round 4: the whole comment is read. A hold on any line beats the pass above it, and so does another commit on any line.
    ...holds.flatMap(([line, says]) => ['\n\n', far].flatMap(gap => {
      const shows = says.startsWith('UNCLEAR') ? 'FIX FIRST' : says; // the older finding is the plainer one
      return [
        [[codexPass, codexPass + gap + line], says],
        [[codexFix, codexPass + gap + line + tag('codex', 'CODE_PASS')], shows],
        [[lookFix, 'Neon look r2: PASS (head ' + at + ')' + gap + line], shows],
        [[codexFix, 'Board (review): MERGE at ' + at + gap + line], shows],
        [[codexFix], shows, formal('APPROVED', 'Fine.' + gap + line)],
      ];
    })),
    ...pins.flatMap(line => ['\n\n', far].flatMap(gap => [
      [[codexFix, codexPass + gap + line + tag('codex', 'CODE_PASS')], 'FIX FIRST'],
      [[lookFix, 'Neon look r2: PASS (head ' + at + ')' + gap + line], 'FIX FIRST'],
      [[codexFix, 'Board (review): MERGE at ' + at + gap + line], 'FIX FIRST'],
      [[codexFix], 'FIX FIRST', formal('APPROVED', 'Fine.' + gap + line)],
    ])),
    ...honest.map(line => [[codexFix, codexPass + far + line + tag('codex', 'CODE_PASS')], null]),
    [[codexFix, codexPass + '\n\nVerdict: HOLD', codexPass], null], // the reviewer's next clean pass settles it
    ...['\r\n', '\r', '\u2028'].flatMap(end => ['Verdict: HOLD', 'No longer\na pass.', 'I went over the seven files again\nHead ' + other, 'Commit reviewed: PR #4627\n(' + other + ')']
      .map(line => [[lookFix, ('Neon look r2: PASS (head ' + at + ')\n\nNotes.\n' + line + '\n\nMore.').replace(/\n/g, end)], { V: 'HOLD', N: 'NO LONGER A PASS' }[line[0]] || 'FIX FIRST'])),
    [[codexFix, (codexPass + far + 'No blockers.' + tag('codex', 'CODE_PASS')).replace(/\n/g, '\r\n')], null],
    // The verdict reader takes no pass in these forms, so none settles or counts here.
    [['CODE PASS at ' + at], undefined],
    [['CODE PASS at ' + at + ' (Neon)'], undefined],
    [['Neon review\nHead: ' + at + '\nVerdict: CODE PASS'], undefined],
    [['Neon blind review R1: CODE PASS at ' + at.slice(0, 8)], 'UNCLEAR CODE PASS'], // a pass pins the full commit
    [['Neon blind review R1: CODE PASS WITH CHANGES at ' + at], 'WITH CHANGES'],
    [[neonFix, 'CODE PASS at ' + at + ' (Neon)'], 'FIX FIRST'],
    [[codexFix, 'CODE PASS at ' + at + ' (Codex findings fixed)'], 'FIX FIRST'],
    [[codexFix, 'Codex findings fixed, review: CODE PASS at ' + at], 'FIX FIRST'],
    [[neonFix, 'Neon blind review R2: PASS at ' + at + tag('neon', 'CODE_PASS')], 'FIX FIRST'],
    // It books a FIX FIRST that no reviewer signed on line 1 to the Board as well, so that needs the Board, or a new head.
    [['FIX FIRST at ' + at + ' (Codex)', 'Codex blind review R2: CODE PASS at ' + at], 'FIX FIRST'],
    [['FIX FIRST at ' + at + tag('codex', 'FIX_FIRST'), 'Codex blind review R2: CODE PASS at ' + at], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Codex)', 'Codex blind review R2: CODE PASS at ' + at, 'Board (review): CODE PASS at ' + at], null],
    [['FIX FIRST at ' + at, neonPass], 'FIX FIRST'],
    [[lineThree, neonPass], told(lineThree).length ? 'FIX FIRST' : null], // Neon's own, unless the reader books it to the Board too
    // A tag that disagrees with the text passes nothing, and a FIX_FIRST tag always holds (review round 2).
    ...[tag('neon', 'FIX_FIRST'), tag('neon', 'CODE_PASS', other), tag('neon', 'FIX_FIRST', other), tag('neon', 'PASS'), tag('constructor', 'CODE_PASS')]
      .map(wrong => [[neonFix, neonPass + wrong], 'FIX FIRST']),
    [[neonPass + tag('neon', 'FIX_FIRST')], 'FIX FIRST'],
    [[neonPass + tag('neon', 'BLOCK')], 'BLOCK'],
    [[neonPass + tag('nobody', 'FIX_FIRST')], 'FIX FIRST'], // a misspelled name still holds
    [[neonPass + tag('neon', 'CODE_PASS', other)], undefined],
    [[neonPass + '\n\n<!-- vs-verdict reviewer=neon verdict=CODE_PASS -->'], undefined], // no commit
    [[neonPass + tag('neon', 'FIX_FIRST') + '\n\nThe line above is an example.'], null], // not the last line
    [[neonPass + tag('neon', 'FIX_FIRST'), neonPass], null],
    [[neonPass + tag('codex', 'FIX_FIRST'), neonPass], 'FIX FIRST'],
    [[neonPass + tag('codex', 'FIX_FIRST'), 'Astra blind review R2: CODE PASS at ' + at], null],
    [['Fixed, please look again.' + tag('codex', 'FIX_FIRST')], 'FIX FIRST'], // the tag holds under any text
    [['Neon blind review R1: CODE PASS at ' + other + tag('neon', 'FIX_FIRST')], 'FIX FIRST'],
    [[neonFix + tag('neon', 'CODE_PASS')], 'FIX FIRST'], // a hold in the text beats the tag
    // PASS is for looks and sound, never for code, with or without the word look.
    [[lookFix, 'Neon look r2: PASS (head ' + at + ')'], null],
    [[lookFix, 'Neon look r2: PASS (head ' + at + ', code e652805d)'], null], // the Dec 13 form
    [[lookFix, 'Neon (review): PASS at ' + at], null],
    [[lookFix + tag('neon', 'FIX_FIRST'), 'Neon look r2: PASS (head ' + at + ')' + tag('neon', 'PASS')], null],
    [[lookFix + tag('codex', 'FIX_FIRST'), 'Neon look r2: PASS (head ' + at + ')'], 'FIX FIRST'],
    [[lookFix, 'PASS at ' + at + ' (Neon)'], null],
    [[lookFix, 'Neon blind review R1: CODE PASS at ' + at], 'FIX FIRST'],
    [[lookFix, 'Astra blind review R1: PASS at ' + at], 'FIX FIRST'],
    [[codexFix, 'Neon look r1: PASS (head ' + at + ')'], 'FIX FIRST'],
    [[neonFix, 'Neon look r1: PASS (head ' + at + ')'], 'FIX FIRST'],
    [[neonFix, 'Neon (review): PASS at ' + at], 'FIX FIRST'],
    [['Opus blind review R1: FIX FIRST at ' + at, 'Claude blind review R2: PASS at ' + at], 'FIX FIRST'],
    [['Neon blind review R1 (look at the glow): FIX FIRST at ' + at, 'Neon look r2: PASS (head ' + at + ')'], 'FIX FIRST'], // a code review
    [['Neon look at battle.gd, blind review R1: FIX FIRST at ' + at, 'Neon look r2: PASS (head ' + at + ')'], 'FIX FIRST'],
    [['Neon look r3 (delta): FIX FIRST (head ' + at + ', code e652805d)', 'Neon look r4 (delta): PASS (head ' + at + ')'], null],
    [['Neon blind review R1: CODE PASS at ' + at, 'Neon look r1: CODE PASS withdrawn at ' + at, 'Neon look r2: PASS (head ' + at + ')'], 'WITHDRAWN'],
    ...[' (HOLD)', ' (superseded)', ' withdrawn', tag('codex', 'PASS'), tag('neon', 'CODE_PASS'), tag('neon', 'PASS', other)]
      .map(wrong => [[lookFix, 'Neon look r2: PASS at ' + at + wrong], wrong[0] === '\n' ? 'FIX FIRST' : wrong.replace(/\W/g, '').toUpperCase()]),
    [[lookFix, 'Neon look r2: PASS (HOLD)' + '\n\nI read it all.'.repeat(20) + '\n\nHead: ' + at], 'HOLD'],
    [[lookFix, 'Neon look r2: PASS at ' + at + ', first at ' + other], 'FIX FIRST'],
    [[lookFix + tag('codex', 'PASS'), 'PASS at ' + at], 'FIX FIRST'], // two names on a finding are nobody's to settle
    [['Neon look r1: BLOCKING (head ' + at + ')', 'Neon look r2: PASS (head ' + at + ')'], null],
    [['Codex look r1: FIX FIRST (head ' + at + ')', 'Neon look r2 (delta from R1): PASS at ' + at + tag('codex', 'PASS')], 'FIX FIRST'],
    [['Codex look r1: FIX FIRST (head ' + at + ')', 'Neon sound notes, look r2: PASS at ' + at + tag('codex', 'PASS')], 'FIX FIRST'],
    [['Codex look r1: FIX FIRST (head ' + at + ')', 'Codex findings fixed, look r2: PASS at ' + at], 'FIX FIRST'],
    // Only the Board may say MERGE or APPROVE (RULEBOOK 2.2), and a hold or a contradiction in it beats it too.
    [[codexFix, neonPass, 'Board review at ' + at + ': MERGE'], null],
    [['FIX FIRST at ' + at, 'Board (review): MERGE at ' + at], null],
    [[codexFix, 'APPROVE at ' + at + ' (Board)'], null],
    [[codexFix, 'MERGE at ' + at], 'FIX FIRST'],
    [[codexFix, 'Neon (review): APPROVE at ' + at], 'FIX FIRST'],
    [[codexFix, 'Neon (review): MERGE at ' + at + tag('board', 'CODE_PASS')], 'FIX FIRST'],
    [[codexFix, 'Board (review): MERGE at ' + at + ' (HOLD)'], 'HOLD'],
    [[codexFix, 'Board (review): MERGE at ' + at + ' (superseded)'], 'SUPERSEDED'],
    [[codexFix, 'Board (review): MERGE at ' + at + ' (head ' + other + ')'], 'FIX FIRST'],
    [[codexFix, 'Board (review): MERGE at ' + at + tag('neon', 'FIX_FIRST')], 'FIX FIRST'],
    ...[' once Codex passes', ' pending checks', '? Not yet', ', hold for Ryan'].map(more => [[codexFix, 'Board (review): MERGE at ' + at + more], more.includes('hold') ? 'HOLD' : 'FIX FIRST']),
    [[neonPass, 'Board (review): MERGE at ' + at + ' once Codex passes'], 'UNCLEAR VERDICT'],
    [[codexFix, 'Board review\nHead: ' + at + '\nVerdict: MERGE'], null],
    [[], 'REQUEST CHANGES', [...formal('COMMENTED', codexFix), { ...formal('CHANGES_REQUESTED', 'Board (review): MERGE at ' + at)[0], submitted_at: t(1) }]],
    [[codexFix], null, formal('APPROVED')],
    [[codexFix], null, formal('APPROVED', 'The FIX FIRST is fixed.')],
    [[], 'FIX FIRST', formal('APPROVED', 'Fine.' + tag('neon', 'FIX_FIRST'))],
    [[codexFix, neonPass], 'FIX FIRST', [{ ...formal('APPROVED', 'Fine.' + tag('neon', 'FIX_FIRST'))[0], submitted_at: t(4.95) }]], // between the two
  ];
  const run = (threads, users = () => 'rcbailey12') => {
    const out = analyzeWaiting({
      pulls: threads.map(([, reviews = []], i) => pr(200 + i, { head_reviews: reviews })),
      comments: threads.flatMap(([bodies], i) => bodies.map((body, k) => ({ ...note(200 + i, 5 - k / 8, body), user: users(k) }))),
    }, now);
    assert.equal(out.unread, undefined, 'the verdict reader loads');
    const fixes = new Map(out.needsFix.map(x => [x.pr, x.reason])), unreviewed = new Set(out.unreviewed.map(x => x.pr));
    return threads.map((_, i) => fixes.get(200 + i) ?? (unreviewed.has(200 + i) ? undefined : null));
  };
  const got = run(cases.map(([bodies, , reviews]) => [bodies, reviews]));
  for (const [i, [bodies, open]] of cases.entries()) {
    if (open && got[i] && told(bodies.at(-1) || '').includes(got[i])) continue; // still open, under the reader's own word
    assert.equal(got[i], open, bodies.join(' | '));
  }

  // The repository is public. A stranger settles nothing and is no review, whatever they sign.
  for (const pass of [neonPass, neonPass + tag('neon', 'CODE_PASS'), 'Board (review): MERGE at ' + at, 'Neon look r2: PASS (head ' + at + ')']) {
    for (const stranger of ['someone', undefined]) {
      assert.deepEqual(run([[[neonFix, pass]], [[lookFix, pass]]], k => k ? stranger : 'rcbailey12'), ['FIX FIRST', 'FIX FIRST'], pass);
      assert.deepEqual(run([[[pass]]], () => stranger), [undefined], pass);
      assert.deepEqual(run([[[neonPass, pass + '\n\nVerdict: HOLD']]], k => k ? stranger : 'rcbailey12'), [null], pass);
    }
  }
  assert.deepEqual(run([[[codexFix], [{ ...formal('APPROVED')[0], user: 'someone' }]]]), ['FIX FIRST']);
  // The Board's second account can say MERGE and can hold, but the verdict reader takes no CODE PASS from it.
  const second = k => k ? 'rcbailey12fortnite-stack' : 'rcbailey12';
  assert.deepEqual(run([[[neonFix, neonPass]], [[neonFix, 'Board (review): MERGE at ' + at]], [[neonPass, neonPass + ' (HOLD)']]], second), ['FIX FIRST', null, 'HOLD']);

  // Random threads against the verdict reader itself, and against what the generator knows it wrote.
  let seed = 4619;
  const rnd = n => { seed = (seed + 0x6D2B79F5) | 0; let x = Math.imul(seed ^ (seed >>> 15), 1 | seed); x = (x + Math.imul(x ^ (x >>> 7), 61 | x)) ^ x; return ((x ^ (x >>> 14)) >>> 0) % n; };
  const pick = list => list[rnd(list.length)];
  const people = [['Neon', 'neon'], ['Astra', 'codex'], ['Codex', 'codex'], ['Opus', 'claude'], ['Claude', 'claude'], ['DeepSeek', 'deepseek']];
  const spoil = [
    (head, says) => head + pick([' (delta from R1)', ' (from R1)', ', changes from R1', ' (head ' + at + ')']) + ': ' + says,
    (head, says) => head + ': ' + says + pick([' (HOLD)', ' (superseded)', ' withdrawn', ' (on hold)', ', FIX FIRST on the docs', ' pending checks', ' (revoked)']),
    (head, says) => head + ': ' + says + pick(['\n', '\n\n', '\n\nAll read.\n\n']) + pick(['Head: ', '**Head:** ', 'Reviewed commit: ', '- Head: ', 'Commit: ']) + other,
    (head, says) => pick(['> ', '- ', '~~']) + head + ': ' + says,
    (head, says) => head + ': ' + says + pick(['\n\n', far]) + pick(pins),
  ];
  function comment(pair) {
    const [name, who] = pick(pair), head = name + pick([' blind review R' + (1 + rnd(3)), ' (review)']);
    const kind = pick(['fix', 'fix', 'pass', 'pass', 'spoiled', 'spoiled', 'late', 'tagged', 'merge', 'badMerge', 'elsewhere']);
    const own = verdict => rnd(2) ? tag(who, verdict) : '';
    if (kind === 'fix') return { kind, who, body: head + ': FIX FIRST at ' + at + own('FIX_FIRST') };
    if (kind === 'pass') return { kind, who, body: head + ': CODE PASS at ' + at + (rnd(2) ? far + pick(honest) : '') + own('CODE_PASS') };
    if (kind === 'late') return { kind, who, body: head + ': CODE PASS at ' + at + pick(['\n\n', far]) + pick(holds)[0] + own('CODE_PASS') };
    if (kind === 'spoiled') return { kind, who, body: pick(spoil)(head, 'CODE PASS at ' + at) + (rnd(3) ? tag(rnd(2) ? who : pick(people)[1], 'CODE_PASS') : '') };
    if (kind === 'tagged') {
      const [by, says, on] = pick([[pick(people.filter(p => p[1] !== who))[1], 'CODE_PASS', at], [who, 'PASS', at], [who, 'CODE_PASS', other], [who, 'FIX_FIRST', at]]);
      return { kind, who, body: head + ': CODE PASS at ' + at + tag(by, says, on) };
    }
    if (kind === 'merge') return { kind, body: 'Board (review): MERGE at ' + at };
    if (kind === 'badMerge') return { kind, body: 'Board (review): MERGE at ' + at + pick([' (HOLD)', ' (superseded)', ' once Codex passes', '\n\nHead: ' + other, tag('neon', 'FIX_FIRST'), far + pick(holds)[0], far + pick(pins)]) };
    return { kind, who, body: head + ': ' + pick(['FIX FIRST', 'CODE PASS']) + ' at ' + other };
  }
  // Two reviewers a thread, as on a real pull request, so that one often answers their own finding.
  const threads = Array.from({ length: 4000 }, () => {
    const pair = [pick(people), pick(people)];
    return Array.from({ length: 1 + rnd(5) }, () => comment(pair));
  });
  const answers = run(threads.map(thread => [thread.map(c => c.body)]));
  const count = { held: 0, settled: 0, reviewed: 0 };
  for (const [i, thread] of threads.entries()) {
    const text = thread.map(c => c.body).join(' | '), clear = thread.findLastIndex(c => c.kind === 'merge');
    const counts = thread.slice(clear + 1), read = verdictsAt(counts.map(c => ({ user: { login: 'rcbailey12' }, body: c.body })), sha);
    const open = counts.some((c, k) => ['fix', 'late'].includes(c.kind) && !counts.slice(k + 1).some(later => later.kind === 'pass' && later.who === c.who));
    if (open) assert.ok(answers[i], 'a finding was cleared without its reviewer: ' + text);
    if ([...read.values()].some(says => says !== 'CODE PASS')) { count.held++; assert.ok(answers[i], 'the verdict reader still holds: ' + text); }
    if (answers[i] === null) { count.reviewed++; assert.ok(clear >= 0 || read.size, 'the verdict reader sees no pass: ' + text); }
    if (!open && counts.some(c => c.kind === 'fix') && answers[i] === null) count.settled++;
  }
  // The sweep must also still let honest passes through, or it would only ever say no.
  assert.ok(count.held > 1500 && count.settled > 100 && count.reviewed > 400, JSON.stringify(count));
}

// Anyone can comment here, so the longest comment GitHub takes must not stall the hourly run, whatever it repeats. Review round 5 read
// 32,000 characters of spaced periods in 3.6 seconds, and a pattern that tries every split of "no-no-no-" never comes back. So each
// comment is read in a process that can be stopped, and the best of three readings must take under 250 ms. The first two go through the
// verdict reader as well. The rest time the sweep alone, because the reader has its own tests.
{
  const below = { 'spaced periods': '. '.repeat(16000), 'marks and backticks': '. ; : | - `'.repeat(5900), backticks: '`'.repeat(65000), 'code spans': '`a` '.repeat(16250), 'open quotes': '\u201c'.repeat(65000),
    underscores: '_'.repeat(65000), brackets: ' BLOCKER ' + '('.repeat(65000), 'fence run': '\n' + '`'.repeat(65000), 'no-no': 'no-'.repeat(21600), dotted: 'a.'.repeat(32500), labels: 'head at '.repeat(8000), tags: 'vs-verdict '.repeat(5900), fences: '\n```a'.repeat(13000), 'hidden comments': '\n<!--'.repeat(13000) };
  const read = require('node:child_process').spawnSync(process.execPath, ['-e', `
    const [, sweep, reader] = process.argv, [sha, below] = JSON.parse(require('node:fs').readFileSync(0, 'utf8'));
    const time = (user, name) => {
      const { headReviewed } = require(sweep), body = 'Codex blind review R2: CODE PASS at ' + sha + '\\n\\nThe x' + below[name] + 'x';
      let best = Infinity;
      for (let i = 0; i < 3; i++) {
        const start = performance.now();
        headReviewed(sha, [], [{ user, created_at: '${t(5)}', body }]);
        best = Math.min(best, performance.now() - start);
      }
      console.log(user + ', ' + name + ': ' + best.toFixed(1));
    };
    for (const name of Object.keys(below).slice(0, 2)) time('rcbailey12', name);
    delete require.cache[sweep];
    require.cache[reader].exports = { verdictsAt: () => new Map([['codex', 'CODE PASS']]) };
    for (const user of ['rcbailey12', 'someone']) for (const name of Object.keys(below)) time(user, name);`,
  require.resolve('./waiting_work.js'), require.resolve('../../../tools/pc/review_verdict.js')], { encoding: 'utf8', timeout: 120e3, windowsHide: true, input: JSON.stringify([sha, below]) });
  const times = read.stdout.trim().split('\n').map(line => line.split(': '));
  assert.equal(times.length, 2 + 2 * Object.keys(below).length, 'every full-size comment is read in time: ' + (read.error || read.stderr) + read.stdout);
  for (const [name, ms] of times) assert.ok(Number(ms) < 250, name + ' took ' + ms + ' ms');
  if (process.argv[2] === '--times') console.log(read.stdout);
}

// The hourly job checks out a few files only (stale_work.yml), without the verdict reader. Git still has it there.
{
  const fs = require('node:fs'), os = require('node:os'), path = require('node:path'), { execFileSync } = require('node:child_process');
  const { removeTestDir } = require('./test_teardown');
  const root = path.resolve(__dirname, '../../..'), reader = 'tools/pc/review_verdict.js';
  const listed = /sparse-checkout: \|\n((?: {12}\S+\n)+)/.exec(fs.readFileSync(path.join(root, '.github/workflows/stale_work.yml'), 'utf8').replace(/\r/g, ''))[1].trim().split(/\s+/);
  assert.ok(listed.includes('contrib/opus/tools/waiting_work.js') && listed.includes('tools/ci'), listed.join(' '));
  // Pull requests from 4 on are the holes of review rounds 4 and 5: a hold or another commit below the header of a pass with its own tag.
  const other = '12345678'.repeat(5), notes = 'I read this file.\n'.repeat(14);
  const late = ['Verdict: HOLD', 'Verdict: superseded', 'Status: WITHDRAWN', notes + 'Commit reviewed: ' + other, notes + 'Head:\n' + other,
    notes + 'Do not auto-merge without a new review.', notes + 'No longer\na pass.', notes + 'Commit reviewed: PR #4627 (' + other + ')']
    .map(line => 'Codex blind review R2: CODE PASS at ' + sha + '\n\n' + line + '\n\n<!-- vs-verdict reviewer=codex round=2 verdict=CODE_PASS at=' + sha + ' -->');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'waiting-work-hourly-'));
  try {
    const env = Object.fromEntries(Object.entries(process.env).filter(([name]) => !name.startsWith('GIT_')));
    const git = (...args) => execFileSync('git', args, { cwd: dir, env, stdio: 'pipe', windowsHide: true });
    for (const file of [...listed, reader]) fs.cpSync(path.join(root, file), path.join(dir, file), { recursive: true });
    const sweep = () => JSON.parse(execFileSync(process.execPath, ['-e', `
      const { analyzeWaiting, reportWaiting } = require('./contrib/opus/tools/waiting_work.js');
      const pr = number => ({ number, state: 'open', head_sha: '${sha}', head_date: '${t(6)}', checks: 'success' });
      const note = (issue, created_at, body) => ({ issue, created_at, body, user: 'rcbailey12' }), late = ${JSON.stringify(late)};
      const out = analyzeWaiting({ pulls: [1, 2, 3, ...late.map((_, i) => i + 4)].map(pr), comments: [
        note(1, '${t(5)}', 'Neon blind review R1: FIX FIRST at ${sha}'), note(1, '${t(4)}', 'Neon blind review R2: CODE PASS at ${sha}'),
        note(2, '${t(5)}', 'Neon blind review R1: FIX FIRST at ${sha}'), note(2, '${t(4)}', 'Codex blind review R1: CODE PASS at ${sha}'),
        note(3, '${t(5)}', 'Board (review): MERGE at ${sha}'),
        ...late.flatMap((body, i) => [note(i + 4, '${t(5)}', 'Codex blind review R1: FIX FIRST at ${sha}'), note(i + 4, '${t(4)}', body)])] }, ${now});
      console.log(JSON.stringify([out.needsFix.map(x => x.pr).sort((a, b) => a - b), out.unreviewed.map(x => x.pr), reportWaiting(out).split('\\n')[0]]));`],
    { cwd: dir, env, encoding: 'utf8', windowsHide: true }));
    // With the reader on disk but not the tools it loads, then with neither.
    const held = [2, ...late.map((_, i) => i + 4)];
    assert.deepEqual(sweep().slice(0, 2), [held, []], 'the same answers from the reader alone');
    git('init', '-q');
    git('add', reader);
    fs.rmSync(path.join(dir, reader));
    assert.throws(() => execFileSync(process.execPath, ['-e', `require('./${reader}')`], { cwd: dir, env, stdio: 'pipe', windowsHide: true }), /Cannot find module/);
    const [fix, unreviewed, top] = sweep();
    assert.deepEqual([fix, unreviewed], [held, []], 'the same answers from the hourly checkout');
    assert.match(top, /^\*\*Waiting with nobody moving it/);
    // With no reader at all nothing passes, and the first line of the report says so.
    git('rm', '-q', '--cached', reader);
    const [stillOpen, noReview, warning] = sweep();
    assert.deepEqual([stillOpen, noReview], [[1, ...held], [3]]);
    assert.match(warning, /^\*\*The verdict reader did not load \(.+\), so no comment counts as a pass here\./);
  } finally { removeTestDir(dir); }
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

// An empty board says so.
const quiet = reportWaiting(analyzeWaiting({ openIssues: [], issues: [], pulls: [], reviews: [] }, now));
assert.match(quiet, /0 items, 0 over 2 hours/);
console.log('waiting_work_tests: PASS (idle job, lifted holds, held jobs inspected, current-run delivery, New Year headings, Neon verdicts, CODE PASS, unreviewed green, no checks, conflict)');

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
    for (const c of cm) comments.push({ issue: p.number, user: c.user.login, body: c.body, created_at: c.created_at });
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
