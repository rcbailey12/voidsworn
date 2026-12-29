'use strict';
// Tests for stale_work.js: each rule fires on a planted case and stays quiet on its twin.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { analyze, branchPatterns, covered, report, fetchPulls, fetchGithub, dispatch, MAX_CLOSED_PR_PAGES } = require('./stale_work.js');
const { refreshWaiting } = require('../../../tools/pc/pc_status.js');

const patterns = branchPatterns(fs.readFileSync(path.join(__dirname, '../../../.github/workflows/auto_pr.yml'), 'utf8'));
const now = Date.parse('2026-11-25T18:00:00Z');
const t = h => new Date(now - h * 3600e3).toISOString();

// auto_pr's own patterns decide which branches are job branches.
assert.equal(covered(patterns, 'codex/issue-2148'), true);
assert.equal(covered(patterns, 'codex/issue-2148-partial'), false);
assert.equal(covered(patterns, 'muse/wip-notes'), false);
assert.equal(covered(patterns, 'board/pc-out-1119a'), false);

const data = {
  branches: [
    { name: 'codex/issue-2148', sha: 'a1', date: t(2) },          // rule 1: pushed 2 h ago, no PR
    { name: 'codex/issue-2142', sha: 'a2', date: t(2) },          // has PR 2166 at its tip
    { name: 'codex/issue-2150', sha: 'a3', date: t(0.1) },        // 6 minutes old: auto_pr may still be running
    { name: 'work/issue-900-sonnet', sha: 'a4', date: t(24 * 20) }, // 20 days old: too old to send back
    { name: 'opus/issue-777', sha: 'a5b', date: t(5) },           // PR 700 was at an older tip: new work, no PR
    { name: 'board/pc-out-x', sha: 'a6', date: t(3) },            // not a job branch
    { name: 'neon/holistic-and-looks-1123', sha: 'n1', date: t(40) }, // a seat branch auto_pr never sees
    { name: 'muse/wip-scratch', sha: 'n2', date: t(4) },           // opted out on purpose
    { name: 'codex/issue-500-partial', sha: 'p1', date: t(48) },  // rule 2: nobody finished it
    { name: 'codex/issue-501-partial', sha: 'p2', date: t(48) },  // newer full tip, but no recovery proof
    { name: 'codex/issue-501', sha: 'p3', date: t(30) },
    { name: 'codex/issue-502-partial', sha: 'p4', date: t(3) },   // too fresh to call stale
    { name: 'codex/issue-503-partial', sha: 'p5', date: t(48) },  // PR was edited but the full head did not move
    { name: 'codex/issue-503', sha: 'p6', date: t(72) },
    { name: 'codex/issue-504-partial', sha: 'p7', date: t(48) },
    { name: 'codex/issue-504', sha: 'p7', date: t(48) },          // exact same tip is enough
    // Issue 3512: branches whose issue already has an open non-look build PR are covered, not orphans.
    { name: 'neon/issue-3204', sha: 'd1', date: t(2) },           // covered by open codex/issue-3204 PR #3505
    { name: 'neon/issue-3204-r2', sha: 'd2', date: t(2) },        // covered by open codex/issue-3204 PR #3505
    { name: 'neon/issue-3204-look', sha: 'd3', date: t(2) },      // retired look arm: never dispatch auto_pr
    { name: 'neon/issue-3204-clips-1', sha: 'd4', date: t(2) },   // clips arm opens its own PR: still orphan in noPr
    { name: 'neon/issue-3139', sha: 'd5', date: t(2) },           // covered by open claude/* PR #3204 (Issue 3139 run 1:)
    { name: 'neon/issue-3503', sha: 'd6', date: t(2) },           // distinct child issue: not covered by #3139 PR
    { name: 'neon/issue-3600', sha: 'd7', date: t(2) },           // only a look PR is open for 3600: still orphan in noPr
    { name: 'neon/issue-3601', sha: 'd8', date: t(2) },           // only a fork PR is open for 3601: still orphan in noPr
  ],
  pulls: [
    { number: 2166, state: 'open', merged_at: null, updated_at: t(1), head: 'codex/issue-2142', head_sha: 'a2', title: 'Issue 2142: x', checks: 'success' },
    { number: 700, state: 'closed', merged_at: null, updated_at: t(50), head: 'opus/issue-777', head_sha: 'a5', title: 'Issue 777: y' },
    { number: 801, state: 'open', merged_at: null, updated_at: t(13), head: 'codex/issue-801', head_sha: 'z1', title: 'Issue 801: green', checks: 'success' },
    { number: 802, state: 'open', merged_at: null, updated_at: t(30), head: 'codex/issue-802', head_sha: 'z2', title: 'Issue 802: red', checks: 'failure' },
    { number: 803, state: 'open', merged_at: null, updated_at: t(10), head: 'codex/issue-803', head_sha: 'z3', title: 'Issue 803: red but fresh', checks: 'failure' },
    { number: 810, state: 'closed', merged_at: t(40), updated_at: t(40), head: 'codex/issue-810', head_sha: 'm1', title: 'Issue 810: merged', body: 'Refs #811' },
    { number: 501, state: 'closed', merged_at: t(28), updated_at: t(28), head: 'codex/issue-501', head_sha: 'p3', title: 'Issue 501: done' },
    { number: 503, state: 'open', updated_at: t(1), head: 'codex/issue-503', head_sha: 'p6', title: 'Issue 503: edited' },
    { number: 504, state: 'open', updated_at: t(48), head: 'codex/issue-504', head_sha: 'p7', title: 'Issue 504: same tip' },
    { number: 3505, state: 'open', merged_at: null, updated_at: t(1), head: 'codex/issue-3204', head_sha: 'c1', title: 'Issue 3204: build PR' },
    { number: 3204, state: 'open', merged_at: null, updated_at: t(1), head: 'claude/project-thread-91x2ho', head_sha: 'c2', title: 'Issue 3139 run 1: Meridian death' },
    { number: 3610, state: 'open', merged_at: null, updated_at: t(1), head: 'neon/issue-3600-look', head_sha: 'c3', title: 'Issue 3600: look record [look arm]' },
    { number: 3611, state: 'open', merged_at: null, updated_at: t(1), head: 'codex/issue-3601', head_sha: 'c4', title: 'Issue 3601: fork PR', local_head: false },
  ],
  issues: [
    { number: 810, title: 'merged one', state_reason: 'completed', closed_at: t(39), labels: ['codex'] },
    { number: 811, title: 'named by Refs', state_reason: 'completed', closed_at: t(39), labels: ['codex'] },
    { number: 812, title: 'closed, nothing merged', state_reason: 'completed', closed_at: t(20), labels: ['opus'] },
    { number: 813, title: 'not planned', state_reason: 'not_planned', closed_at: t(20), labels: ['opus'] },
    { number: 814, title: 'not a job issue', state_reason: 'completed', closed_at: t(20), labels: ['ryan'] },
  ],
  comments: [
    { issue: '810', user: 'artoo-review', created_at: t(30), body: 'Two fixes still needed: ...' }, // after the merge
    { issue: '810', user: 'board', created_at: t(41), body: 'before the merge' },
  ],
};

const { out } = analyze(data, patterns, now);
assert.deepEqual(out.noPr.map(x => x.branch), [
  'codex/issue-2148',
  'neon/issue-3204-clips-1',
  'neon/issue-3503',
  'neon/issue-3600',
  'neon/issue-3601',
  'opus/issue-777',
]);
assert.deepEqual(out.unseen.map(x => x.branch), ['neon/holistic-and-looks-1123', 'neon/issue-3204-look']);
assert.deepEqual(out.partial.map(x => x.branch), ['codex/issue-500-partial', 'codex/issue-501-partial', 'codex/issue-503-partial']);
assert.deepEqual(out.green.map(x => x.pr), [801]);
assert.deepEqual(out.red.map(x => x.pr), [802]);
assert.deepEqual(out.closedNoPr.map(x => x.issue), [812]);
assert.deepEqual(out.afterMerge.map(x => x.pr), [810]);
const md = report({ out }, now, ['codex/issue-2148']);
assert.match(md, /codex\/issue-2148 \(a1, tip 2 h old\): sent back through auto-pr/);
assert.ok(!md.includes(String.fromCharCode(0x2014)), 'no em dashes in the report');

// API order is by update, not necessarily by posting time. A late edit cannot create a post-merge
// finding, move it to the front, or restart the clock on a quiet PR.
{
  const pull = (number, hours, extra = {}) => ({ number, state: 'open', checks: 'success', updated_at: t(hours), ...extra });
  const comment = (issue, hours, body) => ({ issue: String(issue), user: 'reviewer', body, created_at: t(hours), updated_at: t(1) });
  const closed = number => ({ number, labels: ['opus'], state_reason: 'completed', closed_at: t(40) });
  const sample = {
    branches: ['opus/issue-102', 'opus/issue-101'].map(name => ({ name, sha: name, date: t(2) })),
    pulls: [pull(6, 20), pull(4, 40), pull(5, 20), pull(7, 48, { green_at: t(2) }),
      pull(8, 48), pull(9, 48, { checks: 'failure' }), pull(10, 60, { checks: 'failure' }),
      pull(13, 48, { head_reviews: [{ submitted_at: t(3) }] }), pull(14, 48, { head_date: t(2) }),
      { number: 11, state: 'closed', merged_at: t(200) }, { number: 12, state: 'closed', merged_at: t(50) }],
    issues: [closed(202), closed(201)],
    comments: [comment(8, 1, 'new'), comment(4, 25, 'last post'), comment(4, 35, 'older edit'),
      comment(11, 180, 'outside seven days'), comment(12, 51, 'before merge'), comment(12, 40, 'older'),
      comment(12, 3, 'second'), comment(11, 3, 'first')],
  };
  const rows = analyze(sample, patterns, now).out;
  assert.deepEqual(rows.green.map(x => [x.pr, x.age]), [[4, 25], [5, 20], [6, 20]]);
  assert.deepEqual(rows.red.map(x => x.pr), [10, 9]);
  assert.deepEqual(rows.closedNoPr.map(x => x.issue), [201, 202]);
  assert.deepEqual(rows.afterMerge.map(x => [x.first, x.at]), [['first', t(3)], ['second', t(3)], ['older', t(40)]]);
  for (const list of Object.values(sample)) list.reverse();
  assert.deepEqual(analyze(sample, patterns, now).out, rows);
}

// The live adapter must not let a PR with a shared tip or matching fork branch hide an orphan.
// It must also never dispatch an orphan that is already contained in main.
const calls = [];
const fake = args => {
  calls.push(args);
  const endpoint = args[1];
  if (endpoint === 'repos/acme/game') return 'main';
  if (endpoint.includes('/branches?')) return [
    { name: 'codex/issue-2148', sha: 'a1' },
    { name: 'codex/issue-2149', sha: 'a0' },
    { name: 'neon/issue-1454-look', sha: '2512695c' },
    { name: 'neon/issue-2966-chorus-interiors', sha: '48770095' },
    { name: 'neon/issue-3204', sha: 'd1' },
    { name: 'codex/issue-505-partial', sha: 'q1' },
    { name: 'codex/issue-505', sha: 'q2' },
    { name: 'codex/issue-506-partial', sha: 'q3' },
    { name: 'codex/issue-506', sha: 'q4' },
  ].map(x => JSON.stringify(x)).join('\n');
  if (endpoint.includes('/pulls?')) return [
    { number: 3833, state: 'closed', merged_at: t(1), base: 'main', head: 'neon/issue-1454-look', head_sha: '2512695c', local_head: false },
    { number: 3673, state: 'closed', merged_at: t(1), base: 'main', head: 'neon/issue-2966-r3', head_sha: 'r3', local_head: true },
    { number: 2123, state: 'closed', merged_at: t(4), base: 'main', head: 'codex/issue-2148', head_sha: 'older', local_head: true },
    { number: 2000, state: 'closed', head: 'codex/issue-2000', head_sha: 'a1', title: 'Issue 2000: closed', local_head: true },
    { number: 2148, state: 'closed', head: 'codex/issue-2148', head_sha: 'a1', title: 'Issue 2148: fork', local_head: false },
    { number: 3505, state: 'open', updated_at: t(1), head: 'codex/issue-3204', head_sha: 'c1', title: 'Issue 3204: open build', local_head: true },
    { number: 505, state: 'closed', head: 'codex/issue-505', head_sha: 'q2', title: 'Issue 505: done', local_head: true },
    { number: 506, state: 'closed', head: 'codex/issue-506', head_sha: 'q4', title: 'Issue 506: done', local_head: true },
  ].map(x => JSON.stringify(x)).join('\n');
  if (endpoint.endsWith('/commits/c1/check-runs?check_name=All%20checks&filter=latest')) return 'success\t' + t(0.5);
  if (endpoint === 'repos/acme/game/pulls/3505') return JSON.stringify({ mergeable_state: 'clean', draft: true, created_at: t(2), comments: 1 });
  if (endpoint.includes('/issues/3505/comments?')) return JSON.stringify({ body: 'status', created_at: t(180) });
  if (endpoint === 'repos/acme/game/pulls/3505/reviews?per_page=100') return '';
  if (endpoint === 'repos/acme/game/pulls/3673') return t(3);
  if (endpoint === 'repos/acme/game/pulls/3673/files?per_page=100') return '';
  if (endpoint.endsWith('/commits/c1')) return t(1);
  if (/\/commits\/(2512695c|48770095)$/.test(endpoint)) return t(2);
  if (endpoint.includes('/compare/main...48770095?')) return '1\tdiverged';
  if (endpoint.endsWith('/commits/a1') || endpoint.endsWith('/commits/a0')) return t(2);
  if (/\/commits\/q[13]$/.test(endpoint)) return t(48);
  if (/\/commits\/q[24]$/.test(endpoint)) return t(30); // Both full tips are newer, but only one contains its partial.
  if (endpoint.includes('/compare/q1...q2?')) return 'ahead';
  if (endpoint.includes('/compare/q3...q4?')) return 'diverged';
  if (endpoint.includes('/compare/main...a1?')) return '1';
  if (endpoint.includes('/compare/main...a0?')) return '0';
  if (endpoint.includes('/issues?') || endpoint.includes('/issues/comments?')) return '';
  assert.fail('Unexpected REST endpoint ' + endpoint);
};
const live = fetchGithub('acme/game', now, fake);
for (const route of ['/issues/comments?', '/issues/3505/comments?']) {
  const query = calls.find(args => args[1].includes(route)).at(-1);
  assert.match(query, /\bcreated_at\b/);
  assert.match(query, /\bupdated_at\b/);
}
assert.ok(calls.every(args => args[0] === 'api' && args[1].startsWith('repos/acme/game')));
assert.deepEqual(live.out.noPr.map(x => x.branch), ['codex/issue-2148', 'neon/issue-2966-chorus-interiors']);
assert.equal(live.out.noPr[1].manual, true);
assert.deepEqual(live.waiting.unreviewed, []);
assert.ok(calls.some(args => args[1].includes('/issues/3505/comments?') && args.includes('--paginate')));
assert.deepEqual(live.out.partial.map(x => x.branch), ['codex/issue-506-partial']);
const queued = dispatch('acme/game', live.defaultBranch, live.out.noPr, args => {
  if (args[1].endsWith('/commits/codex%2Fissue-2148')) return 'a1';
  if (args[1].includes('/compare/main...a1?')) return '1';
  if (args[1].includes('/commits/a1/pulls?')) return '';
  assert.deepEqual(args, ['api', '-X', 'POST', 'repos/acme/game/actions/workflows/auto_pr.yml/dispatches',
    '-f', 'ref=main', '-f', 'inputs[branch]=codex/issue-2148', '--silent']);
});
assert.deepEqual(queued, { sent: ['codex/issue-2148'], failed: [] });
for (const replies of [['moved'], ['a1', '0'], ['a1', '1', '3833']]) {
  const skipped = dispatch('acme/game', 'main', live.out.noPr, args => {
    assert.equal(args.includes('POST'), false);
    return replies.shift();
  });
  assert.deepEqual(skipped, { sent: [], failed: [] });
  assert.equal(replies.length, 0);
}
const rejected = dispatch('acme/game', live.defaultBranch, live.out.noPr, () => { throw new Error('planted 422'); });
assert.deepEqual(rejected, { sent: [], failed: ['codex/issue-2148: planted 422'] });

// Issue 4992: bounded 14-day closed-PR pagination + backfill of >14d prerequisite/delivered PRs.
{
  const ago = d => t(d * 24);
  const asked = [];
  const bounded = fetchPulls('acme/game', now, args => {
    asked.push(args[1]);
    if (args[1].includes('state=open')) {
      return JSON.stringify({ number: 50, state: 'open', merged_at: null, closed_at: null, updated_at: ago(90), created_at: ago(120), head: 'opus/issue-50', head_sha: 'oldopen', base: 'main', title: 'Old open', body: '', local_head: true });
    }
    if (args[1].endsWith('page=1')) {
      return Array.from({ length: 100 }, (_, i) => JSON.stringify({ number: 4900 - i, state: 'closed', merged_at: ago(3), closed_at: ago(3), updated_at: ago(3), created_at: ago(4), head: 'codex/issue-' + (4900 - i), head_sha: 's' + i, base: 'main', title: 't', body: '', local_head: true })).join('\n');
    }
    if (args[1].endsWith('page=2')) {
      return [
        ...Array.from({ length: 39 }, (_, i) => JSON.stringify({ number: 4800 - i, state: 'closed', merged_at: ago(10), closed_at: ago(10), updated_at: ago(10), created_at: ago(11), head: 'codex/issue-' + (4800 - i), head_sha: 'h' + i, base: 'main', title: 't', body: '', local_head: true })),
        JSON.stringify({ number: 1200, state: 'closed', merged_at: ago(60), closed_at: ago(60), updated_at: ago(2), created_at: ago(61), head: 'codex/issue-1200', head_sha: 'cm', base: 'main', title: 'Commented', body: '', local_head: true }),
        ...Array.from({ length: 60 }, (_, i) => JSON.stringify({ number: 4700 - i, state: 'closed', merged_at: ago(20), closed_at: ago(20), updated_at: ago(20), created_at: ago(21), head: 'codex/issue-' + (4700 - i), head_sha: 'o' + i, base: 'main', title: 'old', body: '', local_head: true })),
      ].join('\n');
    }
    assert.fail('Pagination should have stopped before ' + args[1]);
  });
  assert.equal(asked.length, 3, '1 open + 2 closed pages only');
  assert.equal(bounded.length, 141);
  assert.ok(bounded.some(p => p.number === 50 && p.state === 'open'), '90-day open PR kept');
  assert.ok(bounded.some(p => p.number === 1200), '60-day merged PR with recent comment kept');
  assert.ok(!bounded.some(p => p.number === 4700), '20-day closed PR cut off');
  let pages = 0;
  fetchPulls('acme/game', now, args => {
    if (args[1].includes('state=open')) return '';
    pages++;
    return Array.from({ length: 100 }, (_, i) => JSON.stringify({ number: pages * 1000 + i, state: 'closed', updated_at: ago(1), head: 'x', head_sha: 's', base: 'main', local_head: true })).join('\n');
  });
  assert.equal(pages, MAX_CLOSED_PR_PAGES, 'closed PR pagination hard-capped');

  // Both sides of day 14: 13d in-window vs 20d out-of-window holds (merged, closed unmerged, superseded by issue or branch,
  // including a 20d closed-unmerged PR commented yesterday), open-issue prerequisite merged 19d ago, and delivered jobs.
  const openIssues = [
    { number: 601, title: 'Wait on 13d merged PR', labels: ['opus'], created_at: ago(30), updated_at: ago(25), body: 'Owner: opus\n## THIS IS THE JOB NOW (run 1)\nHOLD until PR 701 merges.\n' },
    { number: 602, title: 'Wait on 20d merged PR', labels: ['opus'], created_at: ago(30), updated_at: ago(25), body: 'Owner: opus\n## THIS IS THE JOB NOW (run 1)\nHOLD until PR 702 merges.\n' },
    { number: 603, title: 'Blocked on 20d closed unmerged PR', labels: ['opus', 'blocked'], created_at: ago(30), updated_at: ago(25), body: 'Owner: opus\n**Hold:** after PR 703 lands.\n## THIS IS THE JOB NOW (run 1)\n' },
    { number: 604, title: 'Blocked on 20d superseded PR (issue done)', labels: ['opus', 'blocked'], created_at: ago(30), updated_at: ago(25), body: 'Owner: opus\n**Hold:** PR 704 (#799) is the stand-in.\n## THIS IS THE JOB NOW (run 1)\n' },
    { number: 606, title: 'Blocked on 20d superseded PR (same branch)', labels: ['opus', 'blocked'], created_at: ago(30), updated_at: ago(25), body: 'Owner: opus\n**Hold:** after PR 706 merges.\n## THIS IS THE JOB NOW (run 1)\n' },
    { number: 610, title: 'Blocked on 20d commented closed PR (same branch)', labels: ['opus', 'blocked'], created_at: ago(30), updated_at: ago(25), body: 'Owner: opus\n**Hold:** after PR 710 merges.\n## THIS IS THE JOB NOW (run 1)\n' },
    { number: 608, title: 'Wait on open issue whose build merged 19d ago', labels: ['opus'], created_at: ago(30), updated_at: ago(25), body: 'Owner: opus\n## THIS IS THE JOB NOW (run 1)\nHOLD until issue 609 lands.\n' },
    { number: 609, title: 'Open prereq updated 4d ago with undated run', labels: ['codex'], created_at: ago(30), updated_at: ago(4), body: 'Owner: codex\n## THIS IS THE JOB NOW\nBuild prerequisite.\n' },
    { number: 605, title: 'Delivered open job 20d ago', labels: ['opus'], created_at: ago(25), updated_at: ago(24), body: 'Owner: opus\n## THIS IS THE JOB NOW (run 1)\nBuild feature.\n' },
  ];
  const closedIssues = [
    { number: 607, title: 'Closed this week with 20d merged PR', state: 'closed', state_reason: 'completed', closed_at: ago(2), labels: ['opus'] },
  ];
  const prsByNum = {
    701: { number: 701, state: 'closed', merged_at: ago(13), closed_at: ago(13), updated_at: ago(13), created_at: ago(14), head: 'codex/issue-501', head_sha: 's1', base: 'main', title: 'Issue 501: ok', body: '', local_head: true },
    702: { number: 702, state: 'closed', merged_at: ago(20), closed_at: ago(20), updated_at: ago(20), created_at: ago(21), head: 'codex/issue-502', head_sha: 's2', base: 'main', title: 'Issue 502: ok', body: '', local_head: true },
    703: { number: 703, state: 'closed', merged_at: null, closed_at: ago(20), updated_at: ago(20), created_at: ago(21), head: 'claude/project-thread-dead', head_sha: 's3', base: 'main', title: 'Dead PR', body: 'Refs #798', local_head: true },
    704: { number: 704, state: 'closed', merged_at: null, closed_at: ago(20), updated_at: ago(20), created_at: ago(21), head: 'claude/project-thread-sup', head_sha: 's4', base: 'main', title: 'Stand-in', body: 'Refs #799', local_head: true },
    705: { number: 705, state: 'closed', merged_at: ago(20), closed_at: ago(20), updated_at: ago(20), created_at: ago(21), head: 'opus/issue-605', head_sha: 's5', base: 'main', title: 'Issue 605: delivered', body: 'Refs #605', local_head: true },
    706: { number: 706, state: 'closed', merged_at: null, closed_at: ago(20), updated_at: ago(20), created_at: ago(21), head: 'codex/issue-797', head_sha: 's6', base: 'main', title: 'Old arm', body: 'Refs #797', local_head: true },
    707: { number: 707, state: 'closed', merged_at: ago(19), closed_at: ago(19), updated_at: ago(19), created_at: ago(20), head: 'codex/issue-797', head_sha: 's7', base: 'main', title: 'Merged arm', body: 'Refs #797', local_head: true },
    708: { number: 708, state: 'closed', merged_at: ago(20), closed_at: ago(20), updated_at: ago(20), created_at: ago(21), head: 'opus/issue-607', head_sha: 's8', base: 'main', title: 'Issue 607: delivered', body: 'Refs #607', local_head: true },
    709: { number: 709, state: 'closed', merged_at: ago(19), closed_at: ago(19), updated_at: ago(19), created_at: ago(20), head: 'codex/issue-609', head_sha: 's9', base: 'main', title: 'Issue 609: prereq build', body: 'Refs #609', local_head: true },
    710: { number: 710, state: 'closed', merged_at: null, closed_at: ago(20), updated_at: ago(1), created_at: ago(21), head: 'codex/issue-796', head_sha: 's10', base: 'main', title: 'Commented old arm', body: 'Refs #796', local_head: true },
    711: { number: 711, state: 'closed', merged_at: ago(19), closed_at: ago(19), updated_at: ago(19), created_at: ago(20), head: 'codex/issue-796', head_sha: 's11', base: 'main', title: 'Merged replacement', body: 'Refs #796', local_head: true },
  };
  const backfilled = fetchGithub('acme/game', now, args => {
    const ep = args[1];
    if (ep === 'repos/acme/game') return 'main';
    if (ep.includes('/branches?') || ep.includes('/pulls?state=open') || ep.includes('/issues/comments?')) return '';
    if (ep.includes('/pulls?state=closed&per_page=100')) return [prsByNum[710], prsByNum[701], prsByNum[702]].map(x => JSON.stringify(x)).join('\n');
    if (ep.includes('/pulls?state=closed&head=acme%3Acodex%2Fissue-797')) return JSON.stringify(prsByNum[707]);
    if (ep.includes('/pulls?state=closed&head=acme%3Acodex%2Fissue-796')) return JSON.stringify(prsByNum[711]);
    if (ep.includes('/pulls?state=closed&head=')) return '';
    const prM = /^repos\/acme\/game\/pulls\/(\d+)$/.exec(ep);
    if (prM && prsByNum[prM[1]]) return JSON.stringify(prsByNum[prM[1]]);
    if (prM) throw new Error('HTTP 404');
    if (ep.includes('/issues?state=open')) return openIssues.map(x => JSON.stringify(x)).join('\n');
    if (ep.includes('/issues?state=closed')) return closedIssues.map(x => JSON.stringify(x)).join('\n');
    if (ep === 'repos/acme/game/issues/798') return JSON.stringify({ number: 798, state: 'open', state_reason: null, closed_at: null, pull_request: false });
    if (ep === 'repos/acme/game/issues/799') return JSON.stringify({ number: 799, state: 'closed', state_reason: 'completed', closed_at: ago(18), pull_request: false });
    if (ep === 'repos/acme/game/issues/797') return JSON.stringify({ number: 797, state: 'open', state_reason: null, closed_at: null, pull_request: false });
    if (ep === 'repos/acme/game/issues/796') return JSON.stringify({ number: 796, state: 'open', state_reason: null, closed_at: null, pull_request: false });
    if (ep.includes('/issues/605/timeline?')) return JSON.stringify({ number: 705, merged_at: ago(20) });
    if (ep.includes('/issues/607/timeline?')) return JSON.stringify({ number: 708, merged_at: ago(20) });
    if (ep.includes('/issues/609/timeline?')) return JSON.stringify({ number: 709, merged_at: ago(19) });
    if (ep.includes('/timeline?')) return '';
    assert.fail('Unexpected endpoint in 20d backfill fixture: ' + ep);
  });
  assert.deepEqual(backfilled.waiting.lifted.map(x => x.issue).sort((a, b) => a - b), [601, 602, 608], '13d PR, 20d PR, and 19d open-issue build prereq all lift their jobs');
  assert.deepEqual(backfilled.waiting.held, [], 'open-issue build prereq does not stay held when undated run updated 4d ago');
  const h603 = backfilled.waiting.holds.find(x => x.issue === 603);
  assert.deepEqual([h603.action, h603.closedUnmerged], ['replace', [703]], '20d closed unmerged PR triggers replace');
  const h604 = backfilled.waiting.holds.find(x => x.issue === 604);
  assert.equal(h604.action, 'release', '20d superseded PR (completed issue) lifts to release');
  assert.ok(h604.merged.includes('704 (superseded)'));
  const h606 = backfilled.waiting.holds.find(x => x.issue === 606);
  assert.equal(h606.action, 'release', '20d superseded PR (same branch merged) lifts to release');
  assert.ok(h606.merged.includes('706 (superseded)'));
  const h610 = backfilled.waiting.holds.find(x => x.issue === 610);
  assert.equal(h610.action, 'release', 'in-window commented 20d closed PR still checks same-branch replacement and lifts to release');
  assert.ok(h610.merged.includes('710 (superseded)'));
  assert.deepEqual(backfilled.waiting.idle.map(x => x.issue), [609], '20d delivered open issue is not idle while undated prereq updated 4d ago stays idle');
  assert.deepEqual(backfilled.out.closedNoPr, [], '7d closed issue with 20d merged PR is not listed as closedNoPr');
}

// The PC fallback only dispatches stale_work, and only when a fresh run is needed.
function tick(updated, status = 'completed') {
  const requests = [];
  const result = refreshWaiting(now, (cmd, args, options) => {
    assert.equal(cmd, 'gh');
    assert.equal(args[0], 'api');
    assert.ok(options.timeout > 0);
    const endpoint = args[1];
    requests.push(endpoint);
    if (endpoint === 'repos/rcbailey12/voidsworn/issues/3222') return updated;
    if (endpoint === 'repos/rcbailey12/voidsworn/actions/workflows/stale_work.yml/runs?branch=main&per_page=10')
      return JSON.stringify({ workflow_runs: [{ status }] });
    assert.deepEqual(args, ['api', 'repos/rcbailey12/voidsworn/actions/workflows/stale_work.yml/dispatches', '-X', 'POST', '-f', 'ref=main', '--silent']);
  });
  return [result, requests.length];
}
assert.deepEqual(tick(t(65 / 60)), ['current', 1]);
assert.deepEqual(tick(t(66 / 60)), ['dispatched', 3]);
for (const state of ['queued', 'in_progress']) assert.deepEqual(tick(t(18), state), ['pending', 2]);
assert.throws(() => tick('unknown'), /No update time/);
console.log('stale_work_tests: PASS (report, orphan and squash checks, dispatch, late PC sweep)');
