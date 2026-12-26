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
assert.equal(headReviewed(sha, [], [{ user: 'board', body: 'GPU queued for this PR' }]), false);
assert.equal(headReviewed(sha, [{ commit_id: 'old0000000000000', user: 'board' }], []), false);
assert.equal(headReviewed(sha, [{ commit_id: sha, user: 'github-actions[bot]' }], []), false);
assert.equal(headReviewed(sha, [{ commit_id: sha, user: 'board', state: 'APPROVED' }], []), true);
assert.equal(headReviewed(sha, [], [{ user: 'artoo', body: 'Artoo (technical review) at abcdef12: no blockers' }]), false);
// A worker's status reply that names the new head (the real #3126 reply shape) is not a review.
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: 'Reply to Artoo (https://github.com/x), fixed in abcdef12 (capture script only):\nlauncher pin abcdef12' }]), false);
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: '**Issue 3120 run 2, pinned to abcdef12** (branch x)' }]), false);
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: "Artoo\u2019s review (`abcdef1234567890`): two findings" }]), false);
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: 'Board review at abcdef12: MERGE' }]), true);
assert.equal(headReviewed(sha, [], [{ user: 'rcbailey12', body: 'FIX FIRST on abcdef12: the picture is stale' }]), false);
assert.equal(headReviewed(sha, [], [{ body: 'Neon review\nHead: abcdef12\nVerdict: PASS' }]), true);
assert.equal(headReviewed(sha, [], [{ body: 'Board review at 12345678: MERGE\nPrevious: abcdef12' }]), false);

const pr = (number, extra = {}) => ({ number, state: 'open', head_sha: sha, head_date: t(6), checks: 'success', ...extra });
const note = (issue, h, body) => ({ issue, created_at: t(h), body, user: 'rcbailey12' });
const approval = { commit_id: sha, state: 'APPROVED', submitted_at: t(2) };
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

// Issue 4619: CODE PASS is a review (RULEBOOK 2.10), in the forms live PRs use. Reviews are blind, so a pass settles only a
// finding by the same named reviewer on that head: CODE PASS one on code, PASS one of a look. It never settles another
// reviewer, Artoo or a formal request for changes. Only the Board's MERGE or APPROVE, or a formal approval, settles everything.
{
  const at = 'abcdef12';
  const other = '12345678'.repeat(5);
  const tag = (name, verdict, on = sha) => '\n\nNotes.\n\n<!-- vs-verdict reviewer=' + name + ' round=1 verdict=' + verdict + ' at=' + on + ' -->';
  const cases = [
    // [comments from oldest to newest, the finding still open (null: reviewed), formal reviews]
    [['Neon blind review R1: CODE PASS at ' + at], null],
    [['**Claude blind review R2: CODE PASS** at `' + at + '`'], null], // PR 4607
    [['Neon (review): CODE PASS at ' + at + '\n\nNo blockers.'], null], // the helper's form
    [['CODE PASS at ' + at + ' (Neon)'], null],
    [['Neon review\nHead: ' + at + '\nVerdict: CODE PASS'], null],
    [['Astra blind review R1: CODE PASS at ' + at, 'Neon blind review R1: CODE PASS at ' + at], null],
    [['Neon blind review R1: FIX FIRST at ' + at, 'Neon blind review R2: CODE PASS at ' + at], null],
    [['Opus blind review R1: FIX FIRST at ' + at, 'Claude blind review R2: CODE PASS at ' + at], null], // one family
    [['Astra blind review R1: FIX FIRST at ' + at, 'Neon blind review R1: CODE PASS at ' + at], 'FIX FIRST'],
    [['Neon blind review R1: CODE PASS at ' + at, 'Astra blind review R1: FIX FIRST at ' + at], 'FIX FIRST'],
    [['Astra blind review R1: FIX FIRST at ' + at, 'Neon blind review R1: FIX FIRST at ' + at,
      'Neon blind review R2: CODE PASS at ' + at], 'FIX FIRST'],
    [['Astra blind review R1: FIX FIRST at ' + at, 'Neon blind review R1: CODE PASS at ' + at, 'Board review at ' + at + ': MERGE'], null],
    [['Neon look r1: FIX FIRST (head ' + at + ')', 'Neon blind review R1: CODE PASS at ' + at], 'FIX FIRST'],
    [['Neon look r1: FIX FIRST (head ' + at + ')', 'Neon look r2: PASS (head ' + at + ')'], null],
    [['Artoo’s review: ' + at + ' has two findings', 'Neon blind review R1: CODE PASS at ' + at], 'Artoo'],
    [['CODE PASS at ' + at], 'REQUEST CHANGES', [{ commit_id: sha, state: 'CHANGES_REQUESTED', submitted_at: t(9), body: '' }]],
    [['Neon (review): CODE PASS at ' + at], 'REQUEST CHANGES',
      [{ commit_id: sha, state: 'CHANGES_REQUESTED', submitted_at: t(9), body: 'Neon (review): FIX FIRST at ' + at }]],
    [['Astra blind review R1: FIX FIRST at ' + at, 'Neon (review): REQUEST CHANGES at ' + at], 'REQUEST CHANGES'], // the newest shows
    [['Neon blind review R1: CODE PASS at 12345678'], undefined], // another head: neither reviewed nor blocked
    [['Neon blind review R1: CODE PASS WITH CHANGES at ' + at], undefined],
    // The reviewer's name after the verdict (review round 1 on PR 4627).
    [['FIX FIRST at ' + at + ' (Codex)', 'CODE PASS at ' + at + ' (Neon)'], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Neon)', 'CODE PASS at ' + at + ' (Neon)'], null],
    [['FIX FIRST at ' + at + ' (Codex)', 'Astra blind review R2: CODE PASS at ' + at], null],
    [['FIX FIRST at ' + at + ' (Opus)', 'CODE PASS at ' + at + ' (Claude)'], null],
    [['DeepSeek blind review R1: FIX FIRST at ' + at, 'CODE PASS at ' + at + ' (DeepSeek)'], null],
    [['FIX FIRST at ' + at + ' (Board)', 'CODE PASS at ' + at + ' (Neon)'], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Board)', 'CODE PASS at ' + at + ' (Board)'], null],
    [['FIX FIRST at ' + at + ' (Codex)', 'Board (review): CODE PASS at ' + at], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Artoo)', 'CODE PASS at ' + at + ' (Neon)'], 'FIX FIRST'],
    [['Review\nHead: ' + at + '\nVerdict: FIX FIRST (Neon)', 'Review\nHead: ' + at + '\nVerdict: CODE PASS (Neon)'], null],
    [['Neon review\nCommit: ' + at + '\nVerdict: FIX FIRST', 'CODE PASS at ' + at + ' (Neon)'], null],
    // The name in the tag alone.
    [['FIX FIRST at ' + at + tag('codex', 'FIX_FIRST'), 'CODE PASS at ' + at + tag('neon', 'CODE_PASS')], 'FIX FIRST'],
    [['FIX FIRST at ' + at + tag('codex', 'FIX_FIRST'), 'Codex blind review R2: CODE PASS at ' + at + tag('Codex', 'CODE_PASS')], null],
    [['FIX FIRST at ' + at + tag('constructor', 'FIX_FIRST'), 'CODE PASS at ' + at + tag('constructor', 'CODE_PASS')], 'FIX FIRST'],
    // Nobody named: a review, but it settles nothing and nothing but the Board settles it.
    [['CODE PASS at ' + at], null],
    [['FIX FIRST at ' + at, 'CODE PASS at ' + at], 'FIX FIRST'],
    [['FIX FIRST at ' + at, 'PASS at ' + at], 'FIX FIRST'],
    [['FIX FIRST at ' + at, 'Neon blind review R1: CODE PASS at ' + at], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Codex)', 'CODE PASS at ' + at], 'FIX FIRST'],
    [['FIX FIRST at ' + at, 'Board (review): MERGE at ' + at], null],
    [['FIX FIRST at ' + at + ' (Codex)', 'APPROVE at ' + at + ' (Board)'], null],
    [['FIX FIRST at ' + at + ' (Codex)', 'MERGE at ' + at], 'FIX FIRST'], // only the Board may say it (RULEBOOK 2.2)
    [['FIX FIRST at ' + at + ' (Codex)', 'Neon (review): APPROVE at ' + at], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Codex)'], null, [{ commit_id: sha, state: 'APPROVED', submitted_at: t(1), body: '' }]],
    [['FIX FIRST at ' + at + ' (Codex)'], null, [{ commit_id: sha, state: 'APPROVED', submitted_at: t(1), body: 'The FIX FIRST is fixed.' }]],
    [['Neon blind review R1: BLOCKING at ' + at], 'BLOCKING'],
    // A name that is not a signature, and names that disagree.
    [['FIX FIRST at ' + at + ' (Codex)', 'CODE PASS at ' + at + ' (Codex findings fixed)'], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Codex)', 'Codex findings fixed, review: CODE PASS at ' + at], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Codex)', 'CODE PASS at ' + at + ' (Neon) (Codex)'], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Codex)', 'CODE PASS at ' + at + ' (Codex) (Neon)'], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Codex)', 'Codex blind review R2: CODE PASS at ' + at + tag('neon', 'CODE_PASS')], 'FIX FIRST'],
    // A tag that disagrees with the text passes nothing, and a FIX_FIRST tag always holds (review round 2, item 1).
    [['Neon blind review R1: FIX FIRST at ' + at, 'Neon blind review R2: CODE PASS at ' + at + tag('neon', 'FIX_FIRST')], 'FIX FIRST'],
    [['Neon blind review R1: FIX FIRST at ' + at, 'Neon blind review R2: CODE PASS at ' + at + tag('neon', 'CODE_PASS', other)], 'FIX FIRST'],
    [['Neon blind review R1: FIX FIRST at ' + at, 'Neon blind review R2: CODE PASS at ' + at + tag('neon', 'FIX_FIRST', other)], 'FIX FIRST'],
    [['Neon blind review R1: FIX FIRST at ' + at, 'Neon blind review R2: CODE PASS at ' + at + tag('neon', 'PASS')], 'FIX FIRST'],
    [['Neon blind review R1: FIX FIRST at ' + at, 'Neon blind review R2: CODE PASS at ' + at + tag('neon', 'CODE_PASS')], null],
    [['Neon blind review R1: FIX FIRST at ' + at + tag('neon', 'FIX_FIRST'), 'Neon (review): CODE PASS at ' + at], null],
    [['Neon blind review R1: CODE PASS at ' + at + tag('neon', 'FIX_FIRST')], 'FIX FIRST'],
    [['Neon blind review R1: CODE PASS at ' + at + tag('neon', 'BLOCK')], 'BLOCK'],
    [['Neon blind review R1: CODE PASS at ' + at + tag('nobody', 'FIX_FIRST')], 'FIX FIRST'], // a misspelled name still holds
    [['Neon blind review R1: CODE PASS at ' + at + tag('neon', 'CODE_PASS', other)], undefined],
    [['Neon blind review R1: CODE PASS at ' + at + tag('codex', 'CODE_PASS')], undefined],
    [['Neon blind review R1: CODE PASS at ' + at + '\n\n<!-- vs-verdict reviewer=neon verdict=CODE_PASS -->'], undefined], // no commit
    [['Neon blind review R1: CODE PASS at ' + at + tag('neon', 'FIX_FIRST') + '\n\nThe line above is an example.'], null], // not the last line
    [['Neon blind review R1: CODE PASS at ' + at + tag('neon', 'FIX_FIRST'), 'Neon blind review R2: CODE PASS at ' + at], null],
    [['Neon blind review R1: CODE PASS at ' + at + tag('codex', 'FIX_FIRST'), 'Neon blind review R2: CODE PASS at ' + at], 'FIX FIRST'],
    [['Neon blind review R1: CODE PASS at ' + at + tag('codex', 'FIX_FIRST'), 'Astra blind review R2: CODE PASS at ' + at], null],
    [['Fixed, please look again.' + tag('codex', 'FIX_FIRST')], 'FIX FIRST'], // the tag holds under any text
    [['Neon blind review R1: CODE PASS at 12345678' + tag('neon', 'FIX_FIRST')], 'FIX FIRST'],
    [['Neon blind review R1: FIX FIRST at 12345678' + tag('codex', 'FIX_FIRST'), 'Astra blind review R2: CODE PASS at ' + at], null],
    [['Neon blind review R1: FIX FIRST at ' + at + tag('neon', 'CODE_PASS')], 'FIX FIRST'], // a hold in the text beats the tag
    [['FIX FIRST at ' + at + ' (Codex)', 'Board (review): MERGE at ' + at + tag('neon', 'FIX_FIRST')], 'FIX FIRST'],
    [[], 'FIX FIRST', [{ commit_id: sha, state: 'APPROVED', submitted_at: t(1), body: 'Fine.' + tag('neon', 'FIX_FIRST') }]],
    // A hold or withdrawal in the text beats the pass beside it, and an older pass.
    [['Neon blind review R1: FIX FIRST at ' + at, 'Neon blind review R2: CODE PASS withdrawn at ' + at], 'WITHDRAWN'],
    [['Neon blind review R1: CODE PASS at ' + at, 'Neon blind review R2: CODE PASS withdrawn at ' + at + tag('neon', 'CODE_PASS')], 'WITHDRAWN'],
    [['Neon blind review R1: CODE PASS withdrawn at ' + at, 'Neon blind review R2: CODE PASS at ' + at + ', nothing blocking'], null],
    [['Neon blind review R1: CODE PASS at ' + at + ', but FIX FIRST on the docs'], 'FIX FIRST'],
    // PASS is for looks and sound, never for code, with or without the word look (RULEBOOK 2.10; review round 2, item 2).
    [['Opus blind review R1: FIX FIRST at ' + at, 'Claude blind review R2: PASS at ' + at], 'FIX FIRST'],
    [['Neon look r1: FIX FIRST (head ' + at + ')', 'Neon (review): PASS at ' + at], null],
    [['Neon look r1: FIX FIRST (head ' + at + ')', 'Astra blind review R1: PASS at ' + at], 'FIX FIRST'],
    [['FIX FIRST at ' + at + ' (Neon)', 'Neon (review): MERGE at ' + at], 'FIX FIRST'],
    [['Astra blind review R1: FIX FIRST at ' + at, 'Neon look r1: PASS (head ' + at + ')'], 'FIX FIRST'],
    [['Neon blind review R1: FIX FIRST at ' + at, 'Neon look r1: PASS (head ' + at + ')'], 'FIX FIRST'],
    [['Neon (review): FIX FIRST at ' + at, 'Neon (review): PASS at ' + at], 'FIX FIRST'],
    [['Neon (review): FIX FIRST at ' + at, 'Neon (review): PASS at ' + at, 'Neon (review): CODE PASS at ' + at], null],
  ];
  const result = analyzeWaiting({
    pulls: cases.map(([, , formal = []], i) => pr(200 + i, { head_reviews: formal })),
    comments: cases.flatMap(([bodies], i) => bodies.map((body, k) => note(200 + i, 5 - k, body))),
  }, now);
  for (const [i, [bodies, open]] of cases.entries()) {
    assert.equal(result.needsFix.find(x => x.pr === 200 + i)?.reason, open ?? undefined, bodies.join(' | '));
    assert.equal(result.unreviewed.some(x => x.pr === 200 + i), open === undefined, bodies.join(' | '));
  }
  // Every order of three verdicts, against the rule in one line: a FIX FIRST stands unless the same named reviewer passed later.
  const events = ['FIX FIRST', 'CODE PASS'].flatMap(verdict => [
    ['neon', 'Neon blind review R1: ' + verdict + ' at ' + at], ['neon', verdict + ' at ' + at + ' (Neon)'],
    ['codex', 'Astra blind review R1: ' + verdict + ' at ' + at], ['codex', verdict + ' at ' + at + tag('codex', verdict.replace(' ', '_'))],
    [null, verdict + ' at ' + at],
  ].map(([who, body]) => ({ who, body, fix: verdict === 'FIX FIRST' })));
  const orders = events.flatMap(a => events.flatMap(b => events.map(c => [a, b, c])));
  const all = analyzeWaiting({
    pulls: orders.map((_, i) => pr(1000 + i)),
    comments: orders.flatMap((order, i) => order.map((e, k) => note(1000 + i, 5 - k, e.body))),
  }, now);
  const held = new Set(all.needsFix.map(x => x.pr));
  for (const [i, order] of orders.entries()) {
    const stands = order.some((e, k) => e.fix && !order.slice(k + 1).some(later => !later.fix && later.who && later.who === e.who));
    assert.equal(held.has(1000 + i), stands, order.map(e => e.body).join(' | '));
  }
  assert.equal(orders.length, 1000);
  assert.deepEqual(all.unreviewed, [], 'three verdicts are always a review');
  // Every text beside every tag, alone and after each kind of finding, against RULEBOOK 2.10 read line by line.
  const names = { neon: 'Neon blind review R2: ', codex: 'Astra (review): ' }, findings = [
    null, ['neon', 'CODE PASS', 'Neon blind review R1: FIX FIRST at ' + at], ['codex', 'CODE PASS', 'FIX FIRST at ' + at + ' (Codex)'],
    ['neon', 'PASS', 'Neon look r1: FIX FIRST (head ' + at + ')'], [null, 'CODE PASS', 'FIX FIRST at ' + at],
  ];
  const tags = [null, ...['neon', 'codex'].flatMap(by => ['CODE PASS', 'PASS', 'FIX FIRST'].flatMap(says => [sha, other].map(on => ({ by, says, on }))))];
  const pairs = findings.flatMap(finding => [null, 'neon', 'codex'].flatMap(by =>
    ['CODE PASS', 'PASS', 'FIX FIRST'].flatMap(says => tags.map(tagged => ({ finding, by, says, tagged })))));
  const body = ({ by, says, tagged }) => (names[by] || '') + says + ' at ' + at + (tagged ? tag(tagged.by, tagged.says.replace(' ', '_'), tagged.on) : '');
  const paired = analyzeWaiting({
    pulls: pairs.map((_, i) => pr(5000 + i)),
    comments: pairs.flatMap((pair, i) => [...(pair.finding ? [note(5000 + i, 5, pair.finding[2])] : []), note(5000 + i, 4, body(pair))]),
  }, now);
  const stillHeld = new Set(paired.needsFix.map(x => x.pr)), unread = new Set(paired.unreviewed.map(x => x.pr));
  let settled = 0;
  for (const [i, pair] of pairs.entries()) {
    const { finding, by, says, tagged } = pair;
    const holds = says === 'FIX FIRST' || (tagged?.says === 'FIX FIRST' && tagged.on === sha);
    const passes = !holds && (!tagged || (tagged.says === says && tagged.on === sha && [null, tagged.by].includes(by)));
    const by2 = by || tagged?.by, clears = passes && finding && by2 === finding[0] && says === finding[1];
    if (clears) settled++;
    const label = (finding?.[2] || 'no finding') + ' | ' + body(pair);
    assert.equal(stillHeld.has(5000 + i), Boolean(holds || (finding && !clears)), label);
    assert.equal(unread.has(5000 + i), !finding && !holds && !passes, label);
  }
  // Three findings with an owner, each settled three ways: signed text, signed text and tag, tag alone.
  assert.deepEqual([pairs.length, settled], [585, 9]);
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
