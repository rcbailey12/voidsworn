'use strict';
// Issue 4227 (Shift-Left SL-6): tools/pc/review_verdict.js enforces RULEBOOK 2.10 and 2.2 (narrowing R586) by
// treating visual PASS and technical CODE PASS as head-pinned verdict comments only; only MERGE and APPROVE
// post a GitHub approval and request squash auto-merge. Normal *_tests.js row for run_all_checks.js.
// Each case asserts BOTH whether a GitHub review approval was posted AND whether `gh pr merge --auto --squash`
// was invoked, so a single reviewer can never slip through the two-model gate (facts.json review.defaultCount: 2).
const path = require('path');
const fs = require('fs'), os = require('os');
const { spawnSync } = require('child_process');
const { VERSION } = require('../../../tools/ci/rebase_equiv.js');
const { classifyDiff, reviewTier } = require('../../../tools/ci/review_tier.js');
const { batchIn } = require('../../../tools/ci/plan.js');
const { frictionOf, chairAllowsSize, looseAt, postVerdict, postBatch, verdictsAt, pinnedSha, splitTag, round4ChairGate, dispatchSeats, MAIN_IGNORES, CLAUSE_PARTS } = require('../../../tools/pc/review_verdict.js');

const SHA = 'a'.repeat(40);
const REPO = 'rcbailey12/voidsworn';
const TIP = 'd'.repeat(40);

function makeShim({ headSha = SHA, state = 'open', draft = false, baseRef = 'main', autoMerge = false, reviews = [], green = true, approvalState = 'APPROVED', mergeOk = true,
  mainRuns = [{ id: 9, head_branch: 'main', head_sha: TIP, status: 'completed', conclusion: 'success' }],
  // One value, or one for each read when main changes while the helper runs.
  mainTips = [TIP], mainReads = [mainRuns], greens = [green], sinceGreen = { status: 'ahead', files: [] },
  // Read on every call, so a case can move main or the PR while Git compares.
  live = {},
  author, viewer = 'rcbailey12', comments = [], baseStatus = 'identical', ref = 'opus/issue-4227' } = {}) {
  const info = () => ({ ...author === undefined ? {} : { user: { login: author } }, state, draft, head: { sha: headSha, ref, repo: { full_name: REPO } }, base: { ref: baseRef }, auto_merge: autoMerge, merged: false, ...live.pull });
  const calls = [], approved = [];
  const next = list => list.length > 1 ? list.shift() : list[0];
  mainTips = [...mainTips];
  mainReads = [...mainReads];
  greens = [...greens];
  function shim(args, input) {
    calls.push({ args, input });
    const route = args.find(a => typeof a === 'string' && a.startsWith('repos/'));
    if (args[0] === 'api' && args.at(-1) === 'user') return JSON.stringify({ login: viewer });
    if (args[0] === 'api' && args.includes('-X') && route?.endsWith('/comments')) return '{}';
    if (args[0] === 'api' && args.includes('-X') && /\/reviews$/.test(route || '')) {
      const { body, event } = JSON.parse(input);
      if (event === 'APPROVE' && author === viewer && viewer) throw new Error('gh: Unprocessable Entity (HTTP 422)');
      if (event === 'COMMENT' && approvalState === 'APPROVED') approvalState = 'COMMENTED';
      approved.push({ id: 500 + approved.length, user: { login: 'rcbailey12' }, state: approvalState, body, event });
      if (live.lost === 'before') approved.pop();
      if (live.lost) throw new Error('read timed out');
      return JSON.stringify({ id: approved.at(-1).id, state: approvalState, commit_id: headSha });
    }
    const gone = /\/pulls\/\d+\/reviews\/(\d+)\/dismissals$/.exec(route || '');
    if (args[0] === 'api' && gone) {
      if (live.dismissFails) throw new Error('HTTP 403');
      const review = approved.find(r => r.id === Number(gone[1]) && args[args.indexOf('-X') + 1] === 'PUT' && JSON.parse(input).message && JSON.parse(input).event === 'DISMISS');
      if (review && !live.dismissIgnored) review.state = 'DISMISSED';
      return JSON.stringify(review || {});
    }
    if (args[0] === 'api' && /\/reviews$/.test(route || '') && live.reviewsUnreadable) throw new Error('HTTP 502');
    if (args[0] === 'api' && /\/reviews$/.test(route || '')) return JSON.stringify([[...reviews, ...live.reviews ?? []], approved, live.later ?? []]);
    if (args[0] === 'api' && /\/comments$/.test(route || '')) return JSON.stringify([comments.slice(0, 1), [...comments.slice(1), ...live.comments ?? []]]);
    if (args[0] === 'api' && /\/compare\/[a-f0-9]{40}\.\.\.main$/.test(route || '')) return JSON.stringify({ status: baseStatus });
    if (args[0] === 'api' && /\/workflows\/main_checks\.yml\/runs\?branch=main&/.test(route || '')) return JSON.stringify({ workflow_runs: live.mainRuns ?? next(mainReads) });
    if (args[0] === 'api' && /\/commits\/main$/.test(route || '')) return JSON.stringify({ sha: live.main ?? next(mainTips) });
    if (args[0] === 'api' && /\/compare\/[a-f0-9]{40}\.\.\.[a-f0-9]{40}$/.test(route || '')) return JSON.stringify(sinceGreen);
    if (args[0] === 'api' && /\/workflows\/checks\.yml\/runs/.test(route || '')) {
      const now = live.green ?? next(greens);
      return JSON.stringify({ workflow_runs: now ? [{ id: 1, run_attempt: 1, head_sha: headSha, status: 'completed', conclusion: now === true ? 'success' : now }] : [] });
    }
    if (args[0] === 'api' && /\/actions\/runs\/\d+\/attempts\//.test(route || '')) {
      return JSON.stringify([{ jobs: [{ name: 'All checks', head_sha: headSha, status: 'completed', conclusion: 'success' }] }]);
    }
    if (args[0] === 'api' && /\/pulls\/\d+$/.test(route || '')) {
      if (live.unreadable) throw new Error('HTTP 502');
      return JSON.stringify(info());
    }
    if (args[0] === 'pr' && args[1] === 'merge') {
      // The request fails, but it may still have reached GitHub.
      if (!mergeOk) { Object.assign(live, live.onMerge); throw new Error('merge refused'); }
      return 'Pull request #1 scheduled for merge';
    }
    return '{}';
  }
  shim.calls = calls;
  shim.approved = approved;
  shim.approvalPosted = () => calls.some(c => c.args.includes('-X') && c.args.some(a => typeof a === 'string' && /\/reviews$/.test(a)));
  shim.mergeInvoked = () => calls.some(c => c.args[0] === 'pr' && c.args[1] === 'merge' && c.args.includes('--auto') && c.args.includes('--squash'));
  shim.posted = () => calls.filter(c => c.args.includes('-X')).map(c => JSON.parse(c.input).body).join('\n');
  shim.commentPosted = () => calls.some(c => c.args.includes('-X') && c.args.some(a => typeof a === 'string' && /\/comments$/.test(a)));
  return shim;
}

// Each case lists the three independent assertions: did the helper post a GitHub approval? did it invoke
// `gh pr merge --auto --squash`? did it post a head-pinned verdict comment? A single reviewer must never
// trigger approval+merge for PASS or CODE PASS, however many of those verdicts land on the same PR.
const CASES = [
  { name: 'MERGE from board approves AND requests squash auto-merge',
    args: { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'ok' },
    approval: true, merge: true, comment: false },
  { name: 'APPROVE from codex approves AND requests squash auto-merge',
    args: { pr: '1', sha: SHA, reviewer: 'codex', verdict: 'APPROVE', signoff: 'no-ryan-signoff', notes: 'ok' },
    approval: true, merge: true, comment: false },
  { name: 'PASS from neon posts a comment only (visual verdict, no merge)',
    args: { pr: '1', sha: SHA, reviewer: 'neon', verdict: 'PASS', signoff: 'no-ryan-signoff', notes: 'ok' },
    approval: false, merge: false, comment: true },
  { name: 'PASS from board posts a comment only',
    args: { pr: '1', sha: SHA, reviewer: 'board', verdict: 'PASS', signoff: 'no-ryan-signoff', notes: 'ok' },
    approval: false, merge: false, comment: true },
  { name: 'CODE PASS from board posts a comment only (technical verdict, no merge)',
    args: { pr: '1', sha: SHA, reviewer: 'board', verdict: 'CODE PASS', signoff: 'no-ryan-signoff', notes: 'ok' },
    approval: false, merge: false, comment: true },
  { name: 'CODE PASS from codex posts a comment only',
    args: { pr: '1', sha: SHA, reviewer: 'codex', verdict: 'CODE PASS', signoff: 'no-ryan-signoff', notes: 'ok' },
    approval: false, merge: false, comment: true },
  { name: 'CODE PASS from neon posts a comment only',
    args: { pr: '1', sha: SHA, reviewer: 'neon', verdict: 'CODE PASS', signoff: 'no-ryan-signoff', notes: 'ok' },
    approval: false, merge: false, comment: true },
  { name: 'FIX FIRST from neon posts a comment only',
    args: { pr: '1', sha: SHA, reviewer: 'neon', verdict: 'FIX FIRST', signoff: 'no-ryan-signoff', notes: 'ok' },
    approval: false, merge: false, comment: true },
  { name: 'BLOCKING posts a comment only',
    args: { pr: '1', sha: SHA, reviewer: 'board', verdict: 'BLOCKING', signoff: 'no-ryan-signoff', notes: 'ok' },
    approval: false, merge: false, comment: true },
  { name: 'MERGE with hold-for-ryan is a comment only (Ryan hold overrides merge auth)',
    args: { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'hold-for-ryan', notes: 'waiting' },
    approval: false, merge: false, comment: true, expect: /Waiting for Ryan/ },
  { name: 'Board veto (CHANGES_REQUESTED) suppresses MERGE from another reviewer',
    args: { pr: '1', sha: SHA, reviewer: 'codex', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'retry' },
    shim: makeShim({ reviews: [{ user: { login: 'rcbailey12' }, state: 'CHANGES_REQUESTED' }] }),
    approval: false, merge: false, comment: true, expect: /requested changes/ },
];

let failed = 0;
function run(c) {
  const shim = c.shim || makeShim();
  let result;
  try { result = postVerdict(c.args, shim); }
  catch (error) { console.log('FAIL ' + c.name + ' threw: ' + error.message); failed++; return; }
  const approval = shim.approvalPosted();
  const merge = shim.mergeInvoked();
  const comment = shim.commentPosted();
  const mismatches = [];
  if (approval !== c.approval) mismatches.push('approval expected ' + c.approval + ' got ' + approval);
  if (merge !== c.merge) mismatches.push('merge expected ' + c.merge + ' got ' + merge);
  if (comment !== c.comment) mismatches.push('comment expected ' + c.comment + ' got ' + comment);
  if (c.expect && !c.expect.test(String(result))) mismatches.push('result "' + result + '" did not match ' + c.expect);
  if (mismatches.length) { console.log('FAIL ' + c.name + ': ' + mismatches.join('; ')); failed++; }
  else console.log('PASS ' + c.name);
}
for (const c of CASES) run(c);

// Issue 4736: every seat posts from one account, and GitHub refuses an approval of one's own PR with a 422. There the order is a review that
// only comments, and it still asks for the merge. An approval stays for everybody else's PR, and nobody is guessed to be the same one.
{
  const order = { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'ok' };
  const same = (name, got, want) => { const ok = JSON.stringify(got) === JSON.stringify(want); if (!ok) failed++; console.log((ok ? 'PASS ' : 'FAIL ') + name + (ok ? '' : ': ' + JSON.stringify(got) + ' is not ' + JSON.stringify(want))); };
  const post = (options, args = order) => { const shim = makeShim(options); let said; try { said = postVerdict(args, shim); } catch (error) { said = 'threw ' + error.message; } return { shim, said, events: shim.approved.map(({ event, state }) => event + ' ' + state), merge: shim.mergeInvoked() }; };
  for (const verdict of ['MERGE', 'APPROVE']) {
    const own = post({ author: 'rcbailey12' }, { ...order, verdict });
    same(verdict + ' on an own PR is a comment that asks for the merge', [own.events, own.merge, own.said.split('.')[0]], [['COMMENT COMMENTED'], true, 'Receipt posted on an own PR at ' + SHA]);
    same(verdict + ' on an own PR starts with the plain order', own.shim.approved[0].body.split('\n')[0], `Board (review): ${verdict} at ${SHA}`);
    for (const author of ['someone', 'Rcbailey12', undefined, '']) {
      const other = post({ author }, { ...order, verdict });
      same(verdict + ' on a PR by ' + JSON.stringify(author) + ' is an approval', [other.events, other.merge, /^Approved at/.test(other.said)], [['APPROVE APPROVED'], true, true]);
    }
  }
  for (const viewer of ['', null, 7]) {
    const unknown = post({ author: 'rcbailey12', viewer });
    same('an account named ' + JSON.stringify(viewer) + ' posts nothing', [unknown.events, unknown.merge, /^threw GitHub did not say which account is signed in/.test(unknown.said)], [[], false, true]);
  }
  for (const [name, options, why] of [['an answer in another state', { approvalState: 'PENDING' }, /did not confirm it at the reviewed commit/], ['a refused merge', { mergeOk: false }, /^threw Receipt posted at a{40}, but squash auto-merge failed: merge refused/]]) {
    const { shim, said, merge } = post({ author: 'rcbailey12', ...options });
    same('an own PR with ' + name + ' dismisses nothing', [why.test(said) && /The receipt is only a comment, so it approves nothing/.test(said), shim.calls.some(({ args }) => args.some(arg => /dismissals$/.test(arg))), merge], [true, false, name === 'a refused merge']);
  }
}

// Argument validation: bad reviewer and bad verdict must throw, and they must never invoke merge.
for (const [label, args] of [
  ['bad reviewer rejected', { pr: '1', sha: SHA, reviewer: 'muse', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: '' }],
  ['bad signoff rejected', { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'go', notes: '' }],
  ['verdict with newline rejected', { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE\n', signoff: 'no-ryan-signoff', notes: '' }],
  ['bad sha rejected', { pr: '1', sha: 'zz', reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: '' }],
]) {
  const shim = makeShim();
  try { postVerdict(args, shim); console.log('FAIL ' + label + ' did not throw'); failed++; }
  catch {
    if (shim.mergeInvoked()) { console.log('FAIL ' + label + ' invoked merge before rejecting'); failed++; }
    else console.log('PASS ' + label);
  }
}

// FIX FIRST must throw when auto-merge is already enabled on the PR, and must never invoke merge itself.
{
  const shim = makeShim({ autoMerge: true });
  try {
    postVerdict({ pr: '1', sha: SHA, reviewer: 'board', verdict: 'FIX FIRST', signoff: 'no-ryan-signoff', notes: 'hold' }, shim);
    console.log('FAIL FIX FIRST with auto-merge enabled did not throw');
    failed++;
  } catch (error) {
    if (shim.mergeInvoked()) { console.log('FAIL FIX FIRST invoked merge while throwing'); failed++; }
    else if (/auto-merge/i.test(error.message)) console.log('PASS FIX FIRST with auto-merge enabled throws without invoking merge');
    else { console.log('FAIL FIX FIRST threw unexpected: ' + error.message); failed++; }
  }
}

// Issue 4361 (R594): the red-main lock and the pure-rebase carry-forward. A refusal must write nothing at all.
function expectRefusal(name, args, options, message, compare) {
  const shim = makeShim(options);
  try { postVerdict(args, shim, compare); console.log('FAIL ' + name + ' did not throw'); failed++; }
  catch (error) {
    const wrote = shim.calls.some(c => c.args.includes('-X')) || shim.mergeInvoked();
    if (wrote || !message.test(error.message)) { console.log('FAIL ' + name + (wrote ? ' wrote to GitHub: ' : ' threw: ') + error.message); failed++; }
    else console.log('PASS ' + name);
  }
}
// Issue 4426 (R597): the last-line tag. Every fixture that must post runs again with the tag under each CODE PASS in it.
const tagLine = (reviewer, round, verdict, at) => `<!-- vs-verdict reviewer=${reviewer} round=${round} verdict=${verdict} at=${at} -->`;
let taggedPasses = 0;
function withTags(comments = []) {
  return comments.map(comment => {
    const lines = comment.body.split(/\r?\n/), pin = pinnedSha(lines);
    if (!pin || splitTag(lines).tag) return comment;
    taggedPasses++;
    return { ...comment, body: `${comment.body}\n${tagLine(/[a-z]+/i.exec(lines[0].replace(/<[^>]*>/g, ''))[0], 2, 'CODE_PASS', pin)}` };
  });
}
function expectPost(name, args, options, want, compare) {
  expectOnePost(name, args, options, want, compare);
  const comments = withTags(options.comments);
  if (comments.some((comment, i) => comment !== options.comments[i])) expectOnePost('tagged: ' + name, args, { ...options, comments }, want, compare);
}
function expectOnePost(name, args, options, { merge, text }, compare) {
  const shim = makeShim(options);
  let problem = '';
  try { postVerdict(args, shim, compare); } catch (error) { problem = 'threw: ' + error.message; }
  if (!problem && (shim.mergeInvoked() !== merge || shim.approvalPosted() !== merge || shim.commentPosted() === merge)) problem = 'merge expected ' + merge;
  for (const part of problem ? [] : text) if (!shim.posted().includes(part)) problem = 'posted body lacks ' + part + ': ' + shim.posted();
  if (problem) { console.log('FAIL ' + name + ' ' + problem); failed++; } else console.log('PASS ' + name);
}
const merge = { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'Repairs the lint row.' };
const mainRun = (conclusion, status = 'completed', head_sha = 'e'.repeat(40)) => ({ id: 77, head_branch: 'main', head_sha, status, conclusion });
const green = mainRun('success', 'completed', TIP);
for (const verdict of ['MERGE', 'APPROVE']) for (const conclusion of ['failure', 'timed_out', 'startup_failure', 'action_required']) {
  expectRefusal(verdict + ' refused while main is ' + conclusion, { ...merge, verdict }, { mainRuns: [mainRun(conclusion), mainRun('success')] }, /Not merging: main is red/);
}
// Artoo on PR 4364: an older green run says nothing about the main commit that is there now.
for (const verdict of ['MERGE', 'APPROVE']) {
  for (const status of ['in_progress', 'queued', 'waiting', 'pending', 'requested']) {
    expectRefusal(verdict + ' refused while the newest main run is ' + status, { ...merge, verdict }, { mainRuns: [mainRun(null, status), green] }, new RegExp('has not finished \\(' + status + ' at e{40}, run 77\\)'));
  }
  expectRefusal(verdict + ' refused after a cancelled main run', { ...merge, verdict }, { mainRuns: [mainRun('cancelled'), green] }, /was cancelled \(at e{40}, run 77\)/);
}
for (const conclusion of ['neutral', 'stale', null]) expectRefusal('a main run that ended ' + conclusion, merge, { mainRuns: [mainRun(conclusion), green] }, /main is red/);
expectPost('a skipped main run is passed over', merge, { mainRuns: [mainRun('skipped'), green] }, { merge: true, text: [] });
expectRefusal('a skipped main run does not hide a red one', merge, { mainRuns: [mainRun('skipped'), mainRun('failure'), green] }, /main is red \(failure/);
expectRefusal('unknown main state refuses', merge, { mainRuns: [] }, /no main checks run/);
expectRefusal('a run on another branch is not main', merge, { mainRuns: [{ ...green, head_branch: 'x' }] }, /no main checks run/);
expectRefusal('no readable main commit', merge, { mainTips: [undefined] }, /no current main commit/);
{
  // The green run is one or more commits behind main.
  const behind = files => ({ mainRuns: [mainRun('success')], sinceGreen: { status: 'ahead', files: files.map(f => typeof f === 'string' ? { filename: f } : f) } });
  const log = ['HANDOFF.md', 'contrib/opus/LOOP.md', 'contrib/opus/FINDINGS.md', 'contrib/opus/loop/a/b.md', 'contrib/opus/findings/R594.md'];
  for (const file of log) expectPost('a Board log commit on a green main merges: ' + file, merge, behind([file]), { merge: true, text: [] });
  expectPost('several Board log commits merge', merge, behind(log), { merge: true, text: [] });
  for (const file of ['godot/fx/fx.gd', '.github/workflows/checks.yml', 'docs/RULEBOOK.md', 'docs/HANDOFF.md', 'HANDOFF.md.js', 'contrib/opus/loop.js', 'contrib/opus/findings', 'contrib/opus/LOOP.md/x']) {
    expectRefusal('an untested commit on main: ' + file, merge, behind(['HANDOFF.md', file]), /main at d{40} is untested.*run 77.* changed since/);
  }
  expectRefusal('code renamed to a log file', merge, behind([{ filename: 'contrib/opus/loop/x.md', previous_filename: 'tools/x.js' }]), /tools\/x\.js changed since/);
  expectRefusal('a file list GitHub may have cut', merge, behind(Array(300).fill('HANDOFF.md')), /is untested/);
  expectRefusal('no file list', merge, { ...behind([]), sinceGreen: { status: 'ahead' } }, /is untested/);
  for (const status of ['behind', 'diverged']) expectRefusal('a green run ' + status + ' of main', merge, { ...behind([]), sinceGreen: { status, files: [] } }, /is untested/);
  expectPost('--repair-main lands on an untested main', { ...merge, repairMain: true }, behind(['tools/x.js']), { merge: true, text: ['--repair-main): main at ' + TIP + ' is untested'] });
}
for (const run of [mainRun('cancelled'), mainRun(null, 'in_progress')]) {
  expectPost('--repair-main lands after a main run that is ' + (run.conclusion || run.status), { ...merge, repairMain: true }, { mainRuns: [run, green] }, { merge: true, text: ['--repair-main): the newest main checks run'] });
  expectRefusal('--repair-main without notes after a main run that is ' + (run.conclusion || run.status), { ...merge, notes: '', repairMain: true }, { mainRuns: [run, green] }, /needs notes/);
}
// Main can change between the first read and the approval.
expectRefusal('main moves during the check', merge, { mainTips: [TIP, 'f'.repeat(40)] }, /main changed during this check \(d{40} to f{40}\)/);
expectRefusal('a main run starts during the check', merge, { mainReads: [[green], [mainRun(null, 'queued'), green]] }, /main changed during this check.*has not finished/);
expectRefusal('main moves during a repair', { ...merge, repairMain: true }, { mainRuns: [mainRun('failure')], mainTips: [TIP, 'f'.repeat(40)] }, /main changed during this check/);
{
  const workflow = fs.readFileSync(path.join(__dirname, '../../../.github/workflows/main_checks.yml'), 'utf8').replace(/\r\n/g, '\n');
  const listed = [.../^ +paths-ignore:\n((?: +- .*\n)+)/m.exec(workflow)[1].matchAll(/- '([^']+)'/g)].map(m => m[1]);
  if (JSON.stringify([...MAIN_IGNORES].sort()) !== JSON.stringify(listed.sort())) { console.log('FAIL MAIN_IGNORES is not the paths-ignore list of main_checks.yml: ' + listed); failed++; }
  else console.log('PASS the ignored paths are the ones main_checks.yml ignores');
}
expectRefusal('--repair-main needs a reason', { ...merge, notes: ' ', repairMain: true }, { mainRuns: [mainRun('failure')] }, /needs notes/);
expectRefusal('--repair-main on a comment verdict', { ...merge, verdict: 'CODE PASS', repairMain: true }, {}, /only goes with/);
expectPost('--repair-main lands the named repair', { ...merge, repairMain: true }, { mainRuns: [mainRun('failure')] },
  { merge: true, text: ['Repairs the lint row.', 'Red-main exception (R594, --repair-main): main is red (failure at ' + 'e'.repeat(40) + ', run 77)'] });
expectPost('a review comment still posts while main is red', { ...merge, verdict: 'CODE PASS' }, { mainRuns: [mainRun('failure')] }, { merge: false, text: ['CODE PASS'] });

const OLD = 'b'.repeat(40), BASE = TIP;
const receipt = { tool: 'rebase_equiv', version: VERSION, status: 'EQUIVALENT', old: OLD, new: SHA, base: BASE };
const said = (text, login = 'rcbailey12') => ({ user: { login }, body: text });
const passes = [said('Neon blind review R1: CODE PASS (head `' + OLD + '`)'), said('Astra blind review R2: CODE PASS at ' + OLD + '\r\n\r\nNo blockers.')];
const same = args => ({ ...args, status: 'EQUIVALENT', reasons: [] });
const carry = { ...merge, verdict: 'CARRY FORWARD', notes: '', receipt };
const proof = 'CODE PASS from codex and neon at ' + OLD + ' holds at ' + SHA;
expectPost('CARRY FORWARD records the receipt as a comment', carry, { comments: passes }, { merge: false, text: ['Board (review): CARRY FORWARD at ' + SHA, proof, BASE] }, same);
expectPost('MERGE with a receipt records it in the approval', { ...merge, receipt }, { comments: passes }, { merge: true, text: [proof] }, same);
for (const [name, args, options, message, compare = same] of [
  ['CARRY FORWARD without a receipt', { ...carry, receipt: undefined }, {}, /needs one/],
  ['a receipt on CODE PASS', { ...carry, verdict: 'CODE PASS' }, {}, /goes with/],
  ['a receipt from a reviewer', { ...carry, reviewer: 'neon' }, {}, /Only the Board/],
  ['a CHANGED receipt', { ...carry, receipt: { ...receipt, status: 'CHANGED' } }, {}, /new blind review/],
  ['a receipt from the version that read code', { ...carry, receipt: { ...receipt, version: 1 } }, {}, /new blind review/],
  ['a receipt from another tool', { ...carry, receipt: { ...receipt, tool: 'x' } }, {}, /new blind review/],
  ['a receipt for another head', { ...carry, receipt: { ...receipt, new: BASE } }, {}, /another head/],
  ['a receipt from a head to itself', { ...carry, receipt: { ...receipt, old: SHA } }, {}, /another head/],
  ['a short SHA in the receipt', { ...carry, receipt: { ...receipt, old: OLD.slice(0, 9) } }, {}, /new blind review/],
  ['a forged receipt that git does not confirm', carry, { comments: passes }, /does not confirm the receipt: one line changed/, args => ({ ...same(args), status: 'CHANGED', reasons: ['one line changed'] })],
  ...['ahead', 'behind', 'diverged'].flatMap(baseStatus => [carry, { ...merge, receipt }].map(args =>
    ['a base that main is ' + baseStatus + ' of, on ' + args.verdict, args, { comments: passes, baseStatus }, new RegExp('not for the current main.*is ' + baseStatus + '.*Run rebase_equiv.js again')])),
  ['main moving right after the receipt was checked', { ...merge, receipt }, { comments: passes, mainTips: ['f'.repeat(40)], mainRuns: [mainRun('success', 'completed', 'f'.repeat(40))] }, /main moved to f{40}/],
  ['main moving after the rebase was proved', { ...merge, receipt }, { comments: passes, mainTips: [TIP, 'f'.repeat(40)] }, /main changed during this check/],
  ['checks not green yet', carry, { comments: passes, green: false }, /waits for green All checks/],
  ['no verdicts', carry, {}, /Found: none/],
  ['one verdict', carry, { comments: passes.slice(1) }, /Found: codex\./],
  ['two verdicts from one family', carry, { comments: [passes[1], said('Codex (review): CODE PASS at ' + OLD)] }, /Found: codex\./],
  ['a Board pass as a second family', carry, { ref: 'codex/issue-1', comments: [passes[0], said('Board (review): CODE PASS at ' + OLD)] }, /Found: neon\./],
  ['a Board pass beside the only outside family', carry, { comments: [passes[1], said('Board (review): CODE PASS at ' + OLD)] }, /Found: codex\./],
  ['a Board hold', carry, { comments: [...passes, said('Board (review): FIX FIRST at ' + OLD)] }, /board FIX FIRST/],
  ['a work branch with no named author', carry, { ref: 'work/issue-1-deepseek', comments: passes }, /does not say which model family built it/],
  ['an unknown branch owner', carry, { ref: 'claudette/issue-1', comments: passes }, /does not say which model family built it/],
  ['a named author reviewing itself', { ...carry, authorFamily: ['deepseek'] },
    { ref: 'work/issue-1', comments: [passes[0], said('DeepSeek blind review R1: CODE PASS at ' + OLD)] }, /Found: neon\./],
  ['a branch suffix that contradicts the named author', { ...carry, authorFamily: ['claude'] },
    { ref: 'work/issue-1-deepseek', comments: [passes[0], said('DeepSeek blind review R1: CODE PASS at ' + OLD)] }, /Found: neon\./],
  ['a named author that is also the branch owner of another family', { ...carry, authorFamily: ['neon'] }, { comments: passes }, /Found: codex\./],
  ['an author family nobody knows', { ...carry, authorFamily: ['board'] }, { comments: passes }, /must be one of/],
  ['a pass at a short SHA over the old base', carry, { comments: [passes[0], said('Astra blind review R2: CODE PASS at 1234567\nBase ' + OLD)] }, /codex UNCLEAR CODE PASS/],
  ['a pass that names the old commit only as its base', carry, { comments: [passes[0], said('Astra blind review R2: CODE PASS\n\nBase: ' + OLD)] }, /Found: neon\./],
  ['a pass with no commit after a hold', carry, { comments: [...passes, said('Astra blind review R3: FIX FIRST at ' + BASE), said('Astra blind review R4: CODE PASS')] }, /codex FIX FIRST/],
  ['a pass for a head that moved on', carry, { comments: [passes[0], said('Astra blind review R2: CODE PASS\n\nHead moved from ' + OLD + ' to ' + BASE)] }, /Found: neon\./],
  ['a pass with an arrow between two heads', carry, { comments: [passes[0], said('Astra blind review R2: CODE PASS\n\nHead: ' + OLD + ' -> ' + BASE)] }, /Found: neon\./],
  ['a pass with an underlined head after its base', carry, { comments: [passes[0], said('Astra blind review R3: CODE PASS at ' + OLD + '\nBase: main, Head: _' + BASE + '_')] }, /Found: neon\./],
  ['a pass with a short head after its base', carry, { comments: [passes[0], said('Astra blind review R3: CODE PASS at ' + OLD + '\nBase: main, Head: 123456789')] }, /Found: neon\./],
  ['a pass with another head after its base', carry, { comments: [passes[0], said('Astra blind review R3: CODE PASS at ' + OLD + '\nBase: main, Head: ' + BASE)] }, /Found: neon\./],
  ["the author's own family", carry, { comments: [passes[0], said('Opus blind review R1: CODE PASS at ' + OLD)] }, /Found: neon\./],
  ['a verdict from someone else', carry, { comments: [passes[0], said(passes[1].body, 'stranger')] }, /Found: neon\./],
  ['passes on another commit', carry, { comments: passes.map(c => said(c.body.replaceAll(OLD, BASE))) }, /Found: none/],
  ['a pass that names the old commit second', carry, { comments: [passes[0], said('Astra blind review R3: CODE PASS at ' + BASE + '\n\nRebased from ' + OLD)] }, /Found: neon\./],
  ['a later FIX FIRST on the old commit', carry, { comments: [...passes, said('Neon blind review R2: FIX FIRST at ' + OLD)] }, /still holds this PR: neon FIX FIRST/],
  ['a FIX FIRST that quotes another commit, then a pass on a head in between', carry, { comments: [...passes, said('Astra blind review R3: FIX FIRST at ' + OLD + '\n\nor 5308'), said('Astra blind review R4: CODE PASS at ' + BASE)] }, /codex FIX FIRST/],
  ['a FIX FIRST on a head in between', carry, { comments: [...passes, said('Astra blind review R3: FIX FIRST at ' + BASE)] }, /codex FIX FIRST/],
  ['a third reviewer holding the new head', carry, { comments: [...passes, said('DeepSeek blind review R1: BLOCKING at ' + SHA)] }, /deepseek BLOCKING/],
]) expectRefusal('carry-forward refuses ' + name, args, options, message, compare);
// R4 on PR 4364: main or the PR moved while Git compared the two heads.
for (const args of [carry, { ...merge, receipt }, { ...merge, receipt, signoff: 'hold-for-ryan' }, { ...merge, verdict: 'APPROVE', receipt }]) {
  const moved = { sha: 'f'.repeat(40), ref: 'opus/issue-4227', repo: { full_name: REPO } };
  for (const [name, change, message] of [['main advanced', { main: 'f'.repeat(40) }, /[Mm]ain moved to f{40}/], ['the PR got a new head', { pull: { head: moved } }, /head changed/],
    ['the PR closed', { pull: { state: 'closed' } }, /PR closed/],
    ['a hosted check failed', { green: 'failure' }, /no longer green/], ['a check run was cancelled', { green: 'cancelled' }, /no longer green/]]) {
    const live = {};
    expectRefusal(`${name} during the comparison, on ${args.verdict} ${args.signoff}`, args, { comments: passes, live }, message, a => { Object.assign(live, change); return same(a); });
  }
}
// R10 on PR 4364: a hold binds to every commit it names, in any form, so a later pass on another commit (MID) does not clear it.
const MID = 'c'.repeat(40);
for (const args of [carry, { ...merge, receipt }, { ...merge, verdict: 'APPROVE', receipt }]) {
  for (const at of [' (SHA: ' + OLD + ')', ' (SHA: `' + OLD + '`)', ' at ' + OLD, ' sha ' + OLD, ' (tip ' + OLD + ')', ' [' + OLD + ']', ', see ' + OLD, ': ' + OLD, ' | ' + OLD, ' (' + OLD.slice(0, 9) + ')', ' at ' + OLD + ' (delta from ' + BASE + ')',
    ' at ' + BASE + ' and ' + OLD, '\n\nHead: ' + OLD + ' or 5308', '\nPR head SHA: ' + OLD, '\n\nSHA: ' + OLD]) {
    expectRefusal(`a hold "FIX FIRST${at.replace(/\s+/g, ' ').slice(0, 30)}" and a later pass elsewhere, on ${args.verdict}`, args,
      { comments: [...passes, said('Astra blind review R3: FIX FIRST' + at), said('Astra blind review R4: CODE PASS at ' + MID)] }, /still holds this PR: codex FIX FIRST/, same);
  }
  // R11: the label or "at" and its commit on two lines, and a commit of only 4 to 6 digits.
  for (const at of [...['PR head:', 'SHA:', 'Live head:', 'Verified head:', 'Reviewed commit:', 'Head:', 'Commit:', '**Head SHA**:'].flatMap(name => ['\n' + name + '\n' + OLD, '\n\n' + name + '\n\n`' + OLD + '`', '\n' + name + '\n' + OLD + '\nor 5308', '\n' + name + '\n' + OLD + ' (delta from 5308f9dd3)', '\n' + name + ' ' + OLD.slice(0, 6)]),
    ' at\n' + OLD + ' (delta from 5308f9dd3)', ' at\n' + OLD.slice(0, 9), '\nat ' + OLD, '\n' + OLD, '\n\n' + OLD, ' at ' + OLD.slice(0, 6), ' at ' + OLD.slice(0, 4), '\n\nThis stands at ' + OLD + ' / 5308.', ' at ' + BASE + '\n\nSame fault in ' + OLD + '.',
    // No commit for certain, so it holds the whole PR.
    '', ' (1050 rows lost)', '\n\nThe regression is from ' + OLD + '.', '\n\nClean merge against 9fab80a49.', '\n\nSee job 157811427302.']) {
    expectRefusal(`a hold "FIX FIRST${JSON.stringify(at).slice(1, 45)}" and a later pass elsewhere, on ${args.verdict}`, args,
      { comments: [...passes, said('Astra blind review R3: FIX FIRST' + at), said('Astra blind review R4: CODE PASS at ' + MID)] }, /still holds this PR: codex FIX FIRST/, same);
  }
  for (const at of [OLD, SHA]) {
    expectPost(`a hold with no commit and a later pass at ${at.slice(0, 4)}, on ${args.verdict}`, args, { comments: [...passes, said('Astra blind review R3: FIX FIRST'), said('Astra blind review R4: CODE PASS at ' + at)] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  // R11: a hold that no reviewer signed is the Board's, wherever its words stand. No reviewer's pass lifts it, a Board pass does.
  for (const text of ['DO NOT LAND', 'DO NOT LAND even if Astra approves', 'MUST NOT MERGE', 'CANNOT MERGE', 'DO NOT EVER AUTO MERGE', 'CHANGES REQUESTED', 'BLOCKED: regression', 'HARD VETO - do not merge even if Astra approves', 'URGENT: VETO - do not merge even if Astra approves',
    'Note: **do not merge**, see the Astra blind review R2', '**Artoo\u2019s review: FIX FIRST** at ' + OLD, 'Artoo (technical review): BLOCKING at ' + OLD, 'opus/issue-1: BLOCKED', 'Astra approves, but VETO', 'Hold on, the opus/issue-4361 branch and board.gd: FIX FIRST list']) {
    expectRefusal(`the unsigned "${text.slice(0, 40)}" outlives later passes, on ${args.verdict}`, args, { comments: [passes[0], said(text), passes[1], passes[0]] }, /still holds this PR: board /, same);
    expectPost(`a Board pass lifts the unsigned "${text.slice(0, 40)}", on ${args.verdict}`, args, { comments: [said(text), passes[1], passes[0], said('Board (review): CODE PASS at ' + OLD)] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  for (const text of ['Astra blind review R1: FIX FIRST', '**Astra 6.3 blind review R1 | FIX FIRST | ' + OLD + '**', 'FIX FIRST | Astra 6.3 blind review R1 | ' + OLD, '**FIX FIRST** at `' + OLD + '` (Astra 6.3 blind review R1, delta from ' + BASE + ')', 'Astra R1: do not merge', 'Astra (Codex) R1: BLOCKED', 'Astra blind review R1 FIX FIRST', 'Astra: VETO']) {
    expectPost(`the signed "${text.slice(0, 40)}" is lifted by its reviewer alone, on ${args.verdict}`, args, { comments: [said(text), ...passes] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  // R11: two commits that could both be the head, whatever stands between them.
  for (const text of [...['/', '|', '\n\n/', '\n\n|', '\n\n- /\n-', '\n\n> |\n>', '\n\n\n\n\n\nor\nat\n', '\n\n\n\n\n\n/', '\n-', ';', '~', '\n\nInstead:', '\n\nThis is really', '=', '\n\n1.', ' \u2022'].flatMap(mark => ['5308f9d64 (new)', '5f9d'].map(id => '\nHead: ' + OLD + mark + ' ' + id)),
    ...['/', '|', '\n\n/', '\n\n|', '\n\n- /\n-', '\n\n> |\n>', '\n\n\n\n\n\nor\nat\n', '\n\n\n\n\n\n/', '\n-', ';'].map(mark => '\nHead: ' + OLD + mark + ' 5308 (new)'),
    ...[' / 5308.', ' | 5308.', '/5308.', ' or 5308.', ' / 5308f9d64.', ', 5308.', ' (5308).'].map(end => ' at ' + OLD + '\n\nThis PR stands at ' + OLD + end), ' at ' + OLD + '\n\nThis PR stands at 5308 / ' + OLD + '.', ' at ' + OLD + '\n\nSee cafe or ' + OLD + '.', ' at ' + OLD + '\n\nThe tested copy was ' + BASE + '.']) {
    expectRefusal(`two heads in ${JSON.stringify(text.replaceAll(OLD, 'OLD')).slice(0, 60)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS' + text)] }, /Found: neon\./, same);
  }
  // R12: a commit or a name in the prose does not say which commit the hold is for, so the hold stays on the whole PR.
  for (const at of ['\n\nRegression in authored_fx_meridian_a70d7bb0.gd.txt.', '\n\nSame failure mode as 9fab80a49.', '\n\nColour #ff00aa1 is wrong.', '\n\nWrote 0xdeadbe1.', '\n\nJob a1b2c3d4-0000-4000-8000-000000000000 failed.', '\n\nThe head at 9fab80a49 had it too.',
    '\n\nCommit messages cite 9fab80a49.', '\n\nCommit 9fab80a49 has the same fault.', '\nPrevious head: ' + BASE, '\nHead: fx_a70d7bb0.gd', '\nBase commit: ' + BASE, '\nHead: https://example.invalid/commit/' + BASE,
    ' in authored_fx_a70d7bb0.gd', ' at authored_fx_a70d7bb0.gd', ': same failure as 9fab80a49', ' (9fab80a49 had it too)', ' (delta from ' + BASE + ')', ', base ' + BASE]) {
    const text = 'Astra blind review R2: FIX FIRST' + at;
    expectRefusal(`the global hold ${JSON.stringify(at).slice(0, 50)} and a later pass elsewhere, on ${args.verdict}`, args, { comments: [...passes, said(text), said('Astra blind review R3: CODE PASS at ' + MID)] }, /still holds this PR: codex FIX FIRST/, same);
    expectPost(`the global hold ${JSON.stringify(at).slice(0, 50)} and a later pass here, on ${args.verdict}`, args, { comments: [said(text), ...passes] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  // R13: only the exact first line "<Reviewer> blind review R<n>: FIX FIRST at <SHA>" puts a hold on one other commit.
  const strict = 'Astra blind review R2: FIX FIRST at ' + BASE;
  for (const text of [strict, '**' + strict + '**', '### ' + strict, '**Astra blind review R2: FIX FIRST** at `' + BASE + '`', strict + '.', 'Codex (review): FIX FIRST at ' + BASE + '\n\nNotes.', strict + '\n\nRegression in authored_fx_a70d7bb0.gd.', strict + '\n\nPrevious head SHA: ' + MID]) {
    expectPost(`a hold for one other commit ${JSON.stringify(text).slice(0, 60)}, then a pass elsewhere, on ${args.verdict}`, args, { comments: [...passes, said(text), said('Astra blind review R3: CODE PASS at ' + MID)] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  const first = 'Astra blind review R2: FIX FIRST';
  for (const text of [...[' for the entire PR\n\nPrevious head SHA: ', '\n\nPrevious PR head: ', '\n\nOld commit SHA: ', '\n\nPrior head SHA: ', '\nParent commit SHA: ', '\nBase SHA: ', '\nMerge-base SHA: ', '\nMain commit: ', '\nOrigin/main commit: ', '\nHead: ', '\nPR head:\n', '\n\nVerified head ', '\n\nReviewed ', ' on ', ' ', ' | ', ', pinned to ', ' at commit ', ' at R1 '].map(words => first + words + BASE),
    ...['previous head: ', 'parent commit: ', 'base SHA: ', 'delta from R1: ', 'SHA: ', 'reviewed commit ', ''].map(words => first + ' (' + words + BASE + ')'), first + '\n\nCommit history breaks what was reviewed at ' + BASE + '.', first + '\n\nHead check failed (culprit commit: ' + BASE + ').',
    ...[' and ' + MID, ' (delta from ' + MID + ')', ' (Refs #1)', ', base', ' previous', ' main', '..' + MID, '?'].map(tail => strict + tail), first + ' at ' + BASE.slice(0, 9), 'Astra 6.3 blind review R2: FIX FIRST at ' + BASE, 'Astra: FIX FIRST at ' + BASE, 'Astra blind review R2: BLOCKING at ' + BASE, '> ' + strict, '- ' + strict]) {
    expectRefusal(`the whole-PR hold ${JSON.stringify(text.replaceAll(BASE, 'BASE')).slice(0, 80)} and a later pass elsewhere, on ${args.verdict}`, args, { comments: [...passes, said(text), said('Astra blind review R3: CODE PASS at ' + MID), said('Board (review): CODE PASS at ' + MID)] }, /still holds this PR: (?:codex|board) /, same);
  }
  expectRefusal('a Board hold at one commit is on the whole PR, on ' + args.verdict, args, { comments: [...passes, said('Board (review): FIX FIRST at ' + BASE), said('Board (review): CODE PASS at ' + MID)] }, /still holds this PR: board FIX FIRST/, same);
  // R13: a quote, a list item or code repeats a verdict and signs nothing. A quoted Board pass lifts no hold.
  for (const [open, close] of [['> ', ''], ['>', ''], ['> > ', ''], [' > ', ''], ['> **', '**'], ['- ', ''], ['* ', ''], ['1. ', ''], ['    ', ''], ['\t', ''], ['`', '`'], ['<code>', '</code>'], ['\n    ', '']]) {
    expectRefusal(`only Neon and the quoted pass ${JSON.stringify(open)}, on ${args.verdict}`, args, { comments: [passes[0], said(open + 'Astra blind review R2: CODE PASS at ' + OLD + close + '\n\nExample only.')] }, /Found: neon\.|still holds this PR: codex UNCLEAR/, same);
    expectRefusal(`NO MERGE and the quoted Board pass ${JSON.stringify(open)}, on ${args.verdict}`, args, { comments: [...passes, said('NO MERGE'), said(open + 'Board (review): CODE PASS at ' + OLD + close)] }, /still holds this PR: board /, same);
  }
  expectRefusal('a quoted head line pins nothing, on ' + args.verdict, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS\n> Head: ' + OLD)] }, /Found: neon\./, same);
  expectRefusal('a Board pass with loose words lifts nothing, on ' + args.verdict, args, { comments: [...passes, said('NO MERGE'), said('Board (review): CODE PASS at ' + OLD + ' once fixed')] }, /still holds this PR: board /, same);
  // R15: the line that supplies a missing pin has one exact form, as the first text under the header. Anything else there or
  // between is an example, a quote or a list, and pins nothing.
  for (const under of ['\n\n    Head: OLD', '\n    Head: OLD', '\n\tHead: OLD', '\n\n  Head: OLD', '\n```\nHead: OLD\n```', '\n\n```\nHead: OLD\n```', '\n\n```text\nHead: OLD\n```', '\n~~~\nHead: OLD\n~~~', '\n- Head: OLD', '\n\n* Head: OLD', '\n+ Head: OLD', '\n1. Head: OLD',
    '\n> Head: OLD', '\n\n>Head: OLD', '\n> - Head: OLD', '\n`Head: OLD`', '\n<pre>\nHead: OLD\n</pre>', '\n<pre>Head: OLD</pre>', '\n<!--\nHead: OLD\n-->', '\n<!-- Head: OLD -->', '\n<code>Head: OLD</code>', '\n\nExample:\n\nHead: OLD', '\nNo blockers.\nHead: OLD', '\nRefs #1\n\nHead: OLD',
    '\nHead:\nOLD', '\nHead:\n    OLD', '\nHead:\n> OLD', '\nHead:\n- OLD', '\nHead OLD', '\nReviewed OLD', '\nReviewed: OLD', '\nCommit: OLD', '\n\nCommit: `OLD`', '\nReviewed head: OLD', '\nPinned head: OLD', '\nPinned commit: OLD', '\nHead was once: OLD', '\nHead not checked: OLD', '\nPR head: OLD', '\n| Head: OLD |', '\n# Head: OLD', '\nOLD', ' at\n    OLD', ' at\n> OLD', '\nat OLD']) {
    expectRefusal(`a pass pinned only by ${JSON.stringify(under)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS' + under.replaceAll('OLD', OLD))] }, /Found: neon\.|codex UNCLEAR/, same);
    // The same line still counts as a second head, whatever it stands in.
    if (/head: OLD/i.test(under)) expectRefusal(`a pass with another head in ${JSON.stringify(under)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + under.replaceAll('OLD', BASE))] }, /Found: neon\./, same);
  }
  for (const under of ['\nHead: OLD', '\n\nHead: `OLD`', '\n\n**Head:** OLD', '\n**Head**: `OLD`', '\n_Head: OLD_', '\nReviewed commit: `OLD`. Blind.', '\n\nReviewed commit: `OLD` (confirmed by REST)', '\nHead: OLD (delta from R1)', '\n\n\nhead: OLD']) {
    expectPost(`a pass pinned by ${JSON.stringify(under)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS' + under.replaceAll('OLD', OLD))] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  // R16: any line the Board signs is a hold unless it is the exact pass or a verdict this helper posts. No veto stands before it here,
  // because an earlier one would hide that the line was dropped.
  for (const text of ['Board: CODE PASS pending a new review', 'Board (review): Taking back CODE PASS at OLD', 'Board: Taking back CODE PASS at OLD', 'Board (review): pending CODE PASS at OLD', 'Board: CODE PASS at OLD', 'Board: CODE PASS at OLD pending recheck', 'Board (review): code pass at OLD', 'Board (review): <del class="x">CODE PASS</del> at OLD', 'Board: <s class="x">CODE PASS</s> at OLD',
    'Board CODE PASS at OLD', 'board: code pass', '**Board**: CODE PASS at OLD', '**Board (review): CODE PASS at OLD**', '> Board (review): CODE PASS at OLD', 'Board blind review R2: CODE PASS at OLD', 'Board review: CODE PASS at OLD', 'Board (Opus): CODE PASS at OLD', 'Board (review): CODE <i class="x">PASS</i> at OLD', 'Board (review): CODE PASS at OLD once fixed', 'Board (review):\nCODE PASS at OLD',
    // R17: the helper's own lines count only letter for letter, and a colon is not needed to sign.
    ...['PASS', 'MERGE', 'APPROVE', 'CARRY FORWARD'].flatMap(word => ['WORD at OLD?', 'WORD at OLD ?', 'WORD at OLD \u274c', 'WORD at OLD.', 'WORD at OLD!', '<code>WORD</code> at OLD', 'WORD at `OLD`', '**WORD** at OLD', 'WORD at OLD (Refs #1)', 'word at OLD'].map(line => 'Board (review): ' + line.replace('WORD', word).replace('word', word.toLowerCase()))
      .concat(['? ', '> ', '- ', '# ', '**', ' ', '`'].map(open => `${open}Board (review): ${word} at OLD`), `**Board (review): ${word} at OLD**`, `Board (review):  ${word} at OLD`)),
    'Board - wait for me', 'Board (review) wait for me', 'Board, wait', 'Board \u2013 wait for me', 'Board wait for me', '**Board** wait for me', '> Board wait for me', '# Board', "Board's note: wait", '1. Board: wait', '<span class="x">Board</span>: wait', 'The Board - wait for me', 'The Board (review) - wait', '\u274c Board: wait', '```\nBoard: wait for me\n```', '---\nBoard: wait for me',
    // R18: a fence with a language is still a fence, no exact Board line counts under one, and "Board/Opus" signs too.
    ...['```', '```md', '``` md', '~~~', '~~~text', '````markdown', '> ```md', '- ```md', '---', '***', '<div>', '<!-- note -->', '&nbsp;'].flatMap(open => ['Board: VETO', 'Board: wait for me', 'Board (review): MERGE at OLD', 'Board (review): CARRY FORWARD at OLD', 'Board (review): CODE PASS at OLD'].map(line => open + '\n' + line + '\n```')),
    '```Board: VETO\n```', '~~~Board: wait\nok', 'Board/Opus: wait for me', 'Board/Opus wait', 'Opus/Board: wait for me', 'Board.Opus: wait', '**Board/Opus:** wait',
    'Board: wait for me', 'Board (review): wait for me', 'Board: no blockers', 'Board (review): MERGE after the fix', 'Board (review): CARRY FORWARD', 'Board (review): PASS at OLD once fixed', 'Board R2: looks good', 'The Board: CODE PASS at OLD']) {
    expectRefusal(`the Board's ${JSON.stringify(text)} with no veto before it, on ${args.verdict}`, args, { comments: [...passes, said(text.replaceAll('OLD', OLD))] }, /still holds this PR: board /, same);
    expectRefusal(`the Board's ${JSON.stringify(text)} after its own pass, on ${args.verdict}`, args, { comments: [...passes, said('NO MERGE'), said('Board (review): CODE PASS at ' + OLD), said(text.replaceAll('OLD', BASE))] }, /still holds this PR: board /, same);
    expectPost(`an exact Board pass after ${JSON.stringify(text)}, on ${args.verdict}`, args, { comments: [...passes, said(text.replaceAll('OLD', OLD)), said('Board (review): CODE PASS at ' + OLD)] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  expectRefusal('a pass inside a code fence is an example, on ' + args.verdict, args, { comments: [passes[0], said('```\nAstra blind review R2: CODE PASS at ' + OLD + '\n```')] }, /still holds this PR: codex UNCLEAR/, same);
  for (const open of ['```md', '~~~text', '> ```']) {
    expectRefusal(`a pass under ${open} is an example, on ${args.verdict}`, args, { comments: [passes[0], said(open + '\nAstra blind review R2: CODE PASS at ' + OLD + '\n```')] }, /still holds this PR: codex UNCLEAR/, same);
    expectRefusal(`a hold under ${open} holds, on ${args.verdict}`, args, { comments: [...passes, said(open + '\nAstra blind review R3: FIX FIRST at ' + OLD + '\n```')] }, /still holds this PR: codex FIX FIRST/, same);
  }
  for (const text of ['tools/board.js reads the list.', 'board.js reads the list.', 'board/view.gd is a file.', '```js\nconst a = 1;\n```']) {
    expectPost(`the note ${JSON.stringify(text)}, on ${args.verdict}`, args, { comments: [...passes, said(text)] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  expectRefusal('a hold inside a code fence holds, on ' + args.verdict, args, { comments: [...passes, said('```\nAstra blind review R3: FIX FIRST at ' + OLD + '\n```')] }, /still holds this PR: codex FIX FIRST/, same);
  for (const word of ['CARRY FORWARD', 'MERGE', 'APPROVE', 'PASS']) {
    expectPost(`the helper's own Board (review): ${word}, on ${args.verdict}`, args, { comments: [...passes, said('Board (review): ' + word + ' at ' + SHA + '\n\nok')] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  // R16: every example of the two R15 reviews, and close relatives. OLD9 is the start of the pinned commit.
  for (const line of ['Remote head matches: base 5308.', 'Remote head matches: base cafe.', 'Remote head matches: (base deadbeef).', 'Remote head matches: [base 5308]', 'Remote head matches (base BASE).', 'Remote head matches, see base BASE.', 'Remote head matches. Base BASE.', 'Remote head matches:\nbase BASE', 'Remote head matches:\n\nbase BASE', '**Remote head matches:**\n- base 5308', 'Remote head matches\nbase BASE', 'Live head:\nbase BASE', 'Head:\nbase BASE',
    'Remote head matches:\nmerge base cafe', 'Remote head matches:\nbased on 5308', 'Remote head matches:\ndelta from BASE', 'Verified at base BASE.', 'Pinned to base BASE.', 'Rebased onto base BASE.', 'Rebased onto base 5308.', 'Reviewed on base BASE.', 'Checked against base BASE.', 'Verified: base BASE.', 'Pinned (merge base BASE).', 'Re-based on BASE.', 'Re-based on 5308f9d64.', 'Re based on BASE.', 'Un-based on BASE.', 'This PR is at base cafe.', 'Clean merge with base BASE.',
    'Delta from `5308f9d6`..`5308` is clean.', 'Delta from `5308f9d6`..`cafe` is clean.', 'Delta from 5308f9d6..`cafe` is clean.', 'Delta from **5308f9d6**..**5308** is clean.', 'Delta from __5308f9d6__..__cafe__ is clean.', 'Delta from *5308f9d6*...*cafe* is clean.', 'Delta from _5308f9d6_.._5308_ is clean.', 'Delta from <b>5308f9d6</b>..<b>5308</b> is clean.', 'Delta from (`5308f9d6`)..(`5308`) is clean.', 'Delta from 5308f9d6 .. 5308 is clean.', 'Delta from 5308f9d6\u2026cafe is clean.',
    'No blockers in `OLD9`..`5308`.', 'No blockers in **OLD9**..**cafe**.', 'Seen at 5308**f9d6**.', 'Read dead`beef` too.', 'The reviewed commit was 5308.', 'The reviewed commit was cafe.', 'The head was `5308`.', 'This PR stands at OLD9 / 5308.', 'This PR stands at OLD9 or cafe.', 'Either 5308 or OLD9.', 'Either cafe or OLD9.', 'It is `OLD9` | `5308`.', 'Either 5308 or 5308f9d64.',
    // A short commit at the start of a line, under a line that ends in a number or a word of hex letters.
    'No rows added\n(cafe)', 'We ran 1050\n5308', 'Reviewed 1050\n- cafe', 'All fade\n\n5308 (new)', 'The commit reviewed was\ncafe', 'Seen:..base cafe is fine.', 'Not the non-base 5308.', 'Rebased onto 5308.', 'Rebased from cafe.']) for (const gap of ['\n', '\n\n']) {
    expectRefusal(`a pass and ${JSON.stringify(gap + line)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + gap + line.replaceAll('OLD9', OLD.slice(0, 9)).replaceAll('BASE', BASE))] }, /Found: neon\./, same);
  }
  // R17: every example of the two R16 reviews, and relatives. No rule looks at line ends, chains or the words between any more.
  for (const line of ['Remote head matches (REST)\nbase BASE', 'Remote head matches (R15)\nbase BASE', 'Remote head matches (R15)\n\nBase: BASE', 'Remote head matches.\nBase: BASE', 'Tested: base BASE.', 'Actual: base BASE.', 'Tested:\nbase BASE', 'Actual\nBase: BASE', 'Current:\nbase 5308', 'Base: BASE or OLD', 'Base: BASE -> OLD', 'Base: BASE / OLD', 'Base: BASE..OLD', 'Base: BASE or\nOLD', 'Base: BASE\nor OLD', 'Base: BASE\n/ OLD', 'Base: BASE\n-> OLD', 'Base: BASE\n..OLD', 'Either OLD or\nbase BASE', 'OLD,\nbase BASE', 'Base: BASE\n\nOLD',
    'Delta from `5308f9d6`..\n`cafe` is clean.', 'Delta from `5308f9d6`..\n`5308` is clean.', 'Delta from 5308f9d6..\n5308', 'Delta from 5308f9d6..\n5308 is clean.', '5308f9d6\n..5308', 'Delta from 5308f9d6\n..5308 is clean.', 'Delta from 5308f9d6\n..\n5308', 'Delta from 5308f9d6..OLD9..5308 is clean.', 'Delta from 5308f9d6..OLD9..cafe is clean.', 'Delta from 5308f9d6..OLD9\n..5308', 'Delta from 5308f9d6..OLD9 or BASE.', 'Delta from 5308f9d6..OLD9 / cafe', 'Remote head is delta from 5308f9d6..OLD9.', 'Remote head matches\ndelta from 5308f9d6..OLD9.', 'Delta from 5308f9d6.', 'Delta 5308f9d6..OLD9.',
    'Either 5308\nor OLD9.', 'Either 5308 or\nOLD.', 'Either cafe or\nOLD.', 'Either cafe\nor\nOLD.', 'OLD9 / cafe right now.', 'This PR stands at OLD9 / cafe right now.', 'This PR stands at OLD9 / 5308 right now.', 'OLD9 vs cafe today', 'The PR head was actually 5308.', 'The PR head was actually cafe.', 'The head is really still 5308.', 'The commit is probably 5308.', 'It matches, actually, 5308.', 'Remote head is now actually fade.', 'We face it.', 'The sha was faded.', 'It ends in 5308.', 'cafe', 'added', '(5308)', 'OLD or added', '53\u200b08 is fine.', '5308 of 1234 is the head.', 'Merge base BASE is clean.', 'No blockers (base BASE).', 'Head: OLD (base BASE)', '- Base: BASE', '> Base: BASE', 'Base: main at BASE', 'Rebased on BASE']) for (const gap of ['\n', '\n\n']) {
    expectRefusal(`a pass and ${JSON.stringify(gap + line)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + gap + line.replaceAll('OLD9', OLD.slice(0, 9)).replaceAll('OLD', OLD).replaceAll('BASE', BASE))] }, /Found: neon\./, same);
  }
  // R18: every example of the two R17 reviews, and relatives. A number or word set as code, or on a line that speaks about a head,
  // is never an amount, and a base line is read as it was typed.
  for (const line of ['Verified SHA: 5308 failed.', 'Verified SHA: 5308', 'Commit 5308 breaks tests.', 'Head: 5308 passed.', 'Head: `5308` passed.', 'Commit 5308 failed.', '5308 actually passed.', 'Remote head 5308 runs clean.', '5308 passed.', '`5308` passed.', '`5308` files.', '<code>5308</code> files.', '``5308`` tests', '5308 checks out.', 'Commit 5308 tests fine.', 'Head 5308 files.', 'Verified 5308 files.', 'Rebased onto 5308 files.', 'Matches 5308 rows.', 'It stands at 5308 checks.', 'Head:\n5308 files.', '5308 good files.', '5308 changes nothing.', '5308 runs.', '5308 check',
    'Head: 1234/5308', 'This PR stands at 1234/5308.', 'Head: 5308/9999', '1234 of 5308 is the head.', '1234/5308', '1234/5308 and OLD9', 'Either 1234/5308 files.', 'Head: 1234/5308 checks', 'Head: 5308/5308', '`1234`/`5308` checks', '3441/3441 and 1050 files passed.', 'Delta from 5308f9d6..OLD9 is clean, 1050 files.',
    'Either fade or OLD.', 'Head: OLD or fade instead.', 'Rebased onto `fade`.', 'Verified `fade`.', 'The commit reviewed was fade.', 'Verified `added`.', '`added` files', 'Head: OLD or added files.', 'It fades, all fade in.', 'It was added.', 'Now at added.', 'OLD/added', 'added..OLD', 'It is faded.', 'The commit added 1050 rows.', 'No code was added.', 'All added.',
    '* Base: BASE', '    Base: BASE', '\tBase: BASE', '+ Base: BASE', '1. Base: BASE', '```\nBase: BASE\n```', '```text\nBase: BASE\n```', '~~~\nBase: BASE\n~~~', '```\nBase: BASE', '<del>Base: BASE</del>', '<code>Base: BASE</code>', '<del>\nBase: BASE\n</del>', '<!--\nBase: BASE\n-->', '`Base: BASE`', '**Base:** BASE', '**Base: BASE**', '_Merge base: BASE_', 'Base: **BASE**', '* Head: OLD\nBase: BASE', '    Head: OLD\nBase: BASE', '> Head: OLD\nBase: BASE', '**Head:** OLD\nBase: BASE', '```\nHead: OLD\n```\nBase: BASE', '<del>Head: OLD</del>\nBase: BASE']) for (const gap of ['\n', '\n\n']) {
    expectRefusal(`a pass and ${JSON.stringify(gap + line)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + gap + line.replaceAll('OLD9', OLD.slice(0, 9)).replaceAll('OLD', OLD).replaceAll('BASE', BASE))] }, /Found: neon\.|holds this PR: codex FAILED$/, same);
  }
  // R19: every example of the two R18 reviews, and relatives. All words in a code span are read, also when nobody can say where it
  // ends, and after the first line about a head, a choice or a commit nothing is an amount any more.
  for (const line of ['After `git checkout 5308` tests passed.', 'After `git checkout 5308`, tests passed.', 'After <code>git checkout 5308</code> tests passed.', 'After ``git checkout 5308`` tests passed.', 'After `git checkout\n5308` tests passed.', 'After <code\nclass="x">5308</code> tests passed.', 'Checked `lint` (OLD9): `5308` files.', 'Checked `lint` (OLD9): `added` files.', 'Checked `lint` (OLD9): `1234/5308` passed.', 'Checked `lint`: `5308` files.', 'Checked `lint` and `docs`: `5308` files, `3` nits.', '`lint`, ``5308`` files, `docs`',
    '`5308 files`', '`5308 files` and `lint`', '`1234/5308 passed`', '`1234/5308 checks`', '`added files`', '`53 added files`', '`5308 added files`', '`_5308_` files', '`RTX 5080`', '`5308-byte`', '<code>5308 files</code>', '<code class="x">5308</code> files', '<code class="x">added</code> files', '<CODE class="x">5308 files</CODE>', '<kbd id=a>5308</kbd> files', '<pre class="x">\n5308 files\n</pre>', '`lint 5308 files', 'It`s 5308 files.', '\\`lint `5308` files \\`', '```\n5308 files\n```', '~~~\n5308 files\n~~~', '- ```\n  5308 files\n  ```', '    5308 files', '\t5308 files', 'No blockers.\n\n    5308 files',
    'Head: OLD or\nadded checks out as the live tip.', 'Head: OLD or added checks out as the live tip.', 'Head: OLD / added files', 'OLD / added files', 'OLD | added files', 'OLD9 / added files', 'Head: files added.', 'Pinned: added files', 'Live: added files', 'added checks', 'added files', 'No dashes added.', '3 or 53 added files', 'Head: 5308 added files.', 'OLD / 5308 added files', 'Head: OLD or\n5308 added files.',
    'Head:\nnow\n5308 files', 'Head:\n-\n5308 files', 'Head:\n\n-\n\n5308 files', 'Head: OLD or\n5308 files.', 'Head: OLD or\nnow\n5308 files.', 'Head: OLD,\nmaybe.\n5308 files.', 'OLD\n5308 files', 'OLD /\n5308 files', 'OLD9 / 5308 files', 'OLD9 | 5308 files', 'OLD9 = 5308 files', 'OLD9, 5308 files', '/ 5308 files', '-> 5308 files', 'No blockers\n/\n5308 files', 'Either\n(R2)\n5308 files.', 'The live tip (R2).\n5308 files.',
    '53<span class="x">08</span> passed.', '53<!-- x -->08 passed.', '<a href="/commit/5308">it</a>', '<cafe>', 'BaseBASE', 'Base5308f9d64', 'Merge baseBASE', '- ```\nBase: BASE\n```', '> ```\nBase: BASE\n```', '`\nBase: BASE\n`', '<x\ny="\nBase: BASE\n">']) for (const gap of ['\n', '\n\n']) {
    expectRefusal(`a pass and ${JSON.stringify(gap + line)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + gap + line.replaceAll('OLD9', OLD.slice(0, 9)).replaceAll('OLD', OLD).replaceAll('BASE', BASE))] }, /Found: neon\./, same);
  }
  // R19: a hold under text the page does not show holds, and holds the whole PR. Only an exact first line narrows it to one commit.
  for (const open of ['<!--\nmeta\n-->', '<!-- a\nb --> <!--\nc\n-->', '<!--\nmeta\n-->\n\n```md', '<div\nclass="x">', '[meta]: https://example.com', '<?meta\n?>', '---', '```', '~~~md', '<!-- meta -->', '&nbsp;', '&#160;']) {
    for (const [line, held] of [['Board: VETO', 'board VETO'], ['Board/Opus: wait', 'board UNCLEAR'], ['Astra blind review R3: FIX FIRST', 'codex FIX FIRST'], ['Astra blind review R3: FIX FIRST at BASE', 'codex FIX FIRST'], ['Board (review): FIX FIRST at BASE', 'board FIX FIRST']]) {
      const hold = said(open + '\n' + line.replace('BASE', BASE)), text = `${JSON.stringify(line)} under ${JSON.stringify(open)}`;
      expectRefusal(`${text}, on ${args.verdict}`, args, { comments: [...passes, hold] }, new RegExp('still holds this PR: .*' + held), same);
      expectRefusal(`${text} and later passes elsewhere, on ${args.verdict}`, args, { comments: [...passes, hold, said('Board (review): CODE PASS at ' + MID), said('Astra blind review R4: CODE PASS at ' + MID)] }, new RegExp('still holds this PR: .*' + held), same);
    }
    expectRefusal(`a pass under ${JSON.stringify(open)} is no pass, on ${args.verdict}`, args, { comments: [passes[0], said(open + '\nAstra blind review R2: CODE PASS at ' + OLD)] }, /still holds this PR: codex UNCLEAR|Found: neon\./, same);
  }
  for (const text of ['```Board: VETO\nAstra blind review R3: FIX FIRST at BASE\n```', '~~~Board: VETO\nAstra blind review R3: FIX FIRST at BASE\n~~~', '<!-- Board: VETO -->\nAstra blind review R3: FIX FIRST at BASE', '<!--\nBoard: VETO\n-->\nAstra blind review R3: FIX FIRST at BASE', '<!--\nBoard: VETO\n-->\nok']) {
    expectRefusal(`${JSON.stringify(text)} and a Board pass elsewhere, on ${args.verdict}`, args, { comments: [...passes, said(text.replace('BASE', BASE)), said('Board (review): CODE PASS at ' + MID), said('Astra blind review R4: CODE PASS at ' + OLD)] }, /still holds this PR: board VETO/, same);
  }
  expectPost(`an exact FIX FIRST on another commit binds only there, on ${args.verdict}`, args, { comments: [said('Astra blind review R1: FIX FIRST at ' + BASE), ...passes] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  expectPost(`a note under a comment is no hold, on ${args.verdict}`, args, { comments: [...passes, said('<!--\nmeta\n-->\nAll good here.')] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  // What may still stand there: a base or delta with no such word before it, also right after the pinned commit.
  for (const line of ['Head: OLD\nBase: BASE', 'Head: `OLD`\n\nBase: `5308`', '3441/3441 checks and 1050 files passed, 1050 rows.', '3441/3441 passed.', 'Checks: 1234/5308 tests, 1050 files.', '53 added files.', '1050 added files, 5308 rows changed.', 'Checked `lint` and `battle.gd:1677-1683`: 1050 files, 5308 tests passed.', '1050 files.\n5308 tests passed.\nRead at `OLD9`.', '``a `tick` b`` and 1050 files.', '1050 files in `opus/issue-4361` for `PR #4364`.', 'Head: OLD\n1050 files.', '3441 of 3441 checks pass on the RTX 5080 in 36000 ms.', 'See `battle.gd:1677-1683,1802, 1822-1829` and `janitor.ps1:4017-4027`, line 3292.', 'New files: 53. A 6176-byte trail, 0.00015 off.', 'Checked 2026-12-23 for issue 4361, PR 4364 and wave2_4346_check.gd.', 'No blockers\n\n\n\n\n\nChecks pass.\n\nScope holds.\n\nDocs agree.\n\nTree BASE is clean, or 5308.', 'Delta from `5308f9d6`..`OLD9` is clean.', 'Seen at `OLD9`..., all fine.']) {
    expectPost(`a pass and ${JSON.stringify(line)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + '\n\n' + line.replaceAll('OLD9', OLD.slice(0, 9)).replaceAll('OLD', OLD).replaceAll('BASE', BASE))] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  // R15: a commit of only letters or only digits counts on every top line, and "rebased" excuses nothing.
  for (const id of ['deadbeef', '12345678', 'deadbee', '1234567', 'facade'.repeat(3), '65475867', '1'.repeat(40), 'd'.repeat(40)]) for (const line of ['Verified against ID.', 'The branch matches ID.', 'Live head: ID.', 'Read at ID.', 'Commit ID.', 'All checks ran for `ID`.', 'merge-tree is clean against ID, and All checks is green.', 'Rebased at ID.', 'Rebased onto ID.', 'Rebased onto main ID.', 'Rebased on ID.', 'Based onto ID.', 'Based at ID.',
    'Remote head matches: base ID.', 'Verified against: merge base ID.', 'Live head: based on ID.', 'Delta from 5308f9d6..ID is clean.']) {
    expectRefusal(`a pass and ${JSON.stringify(line.replace('ID', id.slice(0, 9)))}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + '\n\n' + line.replace('ID', id))] }, /Found: neon\./, same);
  }
  for (const line of ['Verified against 5308.', 'The live head cafe is fine.', 'I read commit cafe in full.', 'The branch matches cafe.', 'Read at 5308.', 'Rebased at 5308.', 'Rebased at ' + BASE + '.', 'Rebased onto `' + BASE + '`.', 'Delta from 5308f9d6..5308 is clean.', 'Delta from ' + BASE + '..cafe is clean.']) {
    expectRefusal(`a pass and ${JSON.stringify(line.slice(0, 40))}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + '\n\n' + line)] }, /Found: neon\./, same);
  }
  for (const line of ['Base: ID.', 'Based on ID.', 'Merge base ID', 'Merge-base: `ID`.', 'Base: `ID`', 'Base ID', 'Merge base: ID', 'No blockers in the delta from ID..OLD9.', 'Delta from R1 `ID`..`OLD9` is clean.', 'Delta from ID...OLD, all good.', 'Delta from ID..\nOLD9 is clean.', 'No blockers.\n\nBase: ID\nMerge base: ID\n\nChecks pass.']) for (const id of [BASE, '5308f9d64', 'deadbeef', '12345678']) {
    expectPost(`a pass and ${JSON.stringify(line.replace('ID', id.slice(0, 9)))}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + '\n\n' + line.replaceAll('ID', id).replace('OLD9', OLD.slice(0, 9)).replace('OLD', OLD))] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  // R15: only the Board's exact line lifts a Board hold. Any other Board pass leaves it standing.
  for (const hold of ['NO MERGE', 'Board (review): FIX FIRST at ' + OLD, 'Board: VETO']) {
    for (const pass of ['Board blind review R2: CODE PASS at OLD', 'Board (review): CODE PASS', 'Board (review): CODE PASS\n\nHead: OLD', 'Board (review): CODE PASS OLD', 'Board (review): CODE PASS on OLD', 'Board (review): CODE PASS (OLD)', 'Board (review): CODE PASS at head OLD', 'Board (review): CODE PASS at OLD (Refs #1)', 'Board (review): CODE PASS at OLD, base 5308f9d64', 'Board (review): CODE PASS for PR #1 at OLD',
      '**Board (review): CODE PASS at OLD**', '# Board (review): CODE PASS at OLD', 'Board (review): CODE PASS at `OLD`', 'Board: CODE PASS at OLD', 'Board CODE PASS at OLD', 'board (review): code pass at OLD', 'Board (review): <code>CODE PASS</code> at OLD', 'The Board (review): CODE PASS at OLD', 'Board (review): PASS at OLD', 'Board (review): CODE PASS at ' + MID]) {
      expectRefusal(`${JSON.stringify(hold.slice(0, 26))} and ${JSON.stringify(pass)}, on ${args.verdict}`, args, { comments: [...passes, said(hold), said(pass.replaceAll('OLD', OLD))] }, /still holds this PR: board /, same);
    }
    for (const tail of ['', '  ', '\r', '\n\nThe hold is settled.']) expectPost(`${JSON.stringify(hold.slice(0, 26))} and the exact Board pass${JSON.stringify(tail)}, on ${args.verdict}`, args, { comments: [...passes, said(hold), said('Board (review): CODE PASS at ' + OLD + tail)] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  // R15: CODE PASS set as code inside a bare first line is an example too.
  for (const line of ['<code>CODE PASS</code> at OLD', '<kbd>CODE PASS</kbd> at OLD', '<pre>CODE PASS at OLD</pre>', '<tt>CODE</tt> PASS at OLD', 'CODE `PASS` at OLD', '`CODE PASS` at OLD', '<q>CODE PASS at OLD</q>']) {
    expectRefusal(`a pass set as ${JSON.stringify(line)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: ' + line.replace('OLD', OLD))] }, /codex UNCLEAR/, same);
  }
  // R12: a line that says where the head is, or a range under a head label, names a second head. On a hold it binds there too.
  for (const line of [...['Remote head matches ', 'PR head matches ', 'Live head matches ', 'Actual head is ', 'Verified against ', 'Reviewed with ', 'Rebase-delta review against ', 'Remote head matches main ', 'PR head is origin/main at ', 'Tested with ', 'Review onto ', 'Delta to '].map(words => words + 'OTHER.'),
    // R13: no wording but base and delta sets a commit aside.
    ...['Verified against OTHER, the diff is clean.', 'I verified the live PR head against OTHER, the diff is clean.', 'Reviewed against OTHER, the diff looks fine.', 'Verified against OTHER, the changed lines match.', 'Compared with OTHER, one file moved.', 'No drift from OTHER.', 'The patches match OTHER.', 'No blockers since OTHER.', 'Clean merge with OTHER.', 'Merge-tree against main OTHER is clean.', 'Tree OTHER.',
      'Delta A..B is 5308f9d6..OTHER.', 'Remote head matches base OTHER.', 'PR head equals the merge base OTHER.'],
    'Head: OLD..OTHER', 'Head: OLD...OTHER', 'Head: 5308f9d6..OTHER', 'Live head is OLD..OTHER', 'Delta reviewed: 5308f9d6..OTHER', 'Remote head matches\nOTHER', 'Verified against\nOTHER']) for (const gap of ['\n', '\n\n']) {
    const put = other => gap + line.replaceAll('OLD', OLD).replaceAll('OTHER', other);
    for (const other of [BASE, '5308f9d64']) expectRefusal(`a pass with ${JSON.stringify(gap + line)} (${other.length}), on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + put(other))] }, /Found: neon\./, same);
    expectRefusal(`a hold elsewhere with ${JSON.stringify(gap + line)}, on ${args.verdict}`, args, { comments: [...passes, said('Astra blind review R3: FIX FIRST at ' + BASE + put(OLD)), said('Astra blind review R4: CODE PASS at ' + BASE)] }, /still holds this PR: codex FIX FIRST/, same);
  }
  for (const text of [' at OLD..OTHER', ' at OLD (delta OLD..OTHER)', ' at OLD\n\nActual head is cafe.', ' at OLD\n\nRemote head matches 5308.', ' at OLD\n\nThis PR stands at 5308 or at OLD.', ' at OLD\n\nPR head OTHER..OLD', ' at OLD\n\nPR head moved from OLD to 5308 after review.', ' at OLD\n\nNo blockers in OLD..5308.', ' at OLD (delta OTHER..OLD)', ' at OLD, merged with main OTHER', ' at OLD (delta from OLD + merge with main OTHER)']) {
    expectRefusal(`a pass${JSON.stringify(text)}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS' + text.replaceAll('OLD', OLD).replaceAll('OTHER', BASE))] }, /Found: neon\.|codex UNCLEAR/, same);
  }
  // R12: speaking about a reviewer is not signing for them, and more ways to say no. A Board pass lifts them.
  for (const text of ["Astra's review: VETO - do not merge", 'Astra\u2019s review: VETO - do not merge', "**Astra's blind review R2: FIX FIRST**", "Astra's R2: BLOCKED", 'DO NOT CARRY FORWARD', 'Board: DO NOT CARRY FORWARD', "Don't carry these forward", 'Reviews must not be carried', 'NO MERGE', 'Board: NO MERGE', 'No-merge, Astra', 'NO AUTO-MERGE', 'No carry forward']) {
    expectRefusal(`the Board's "${text.slice(0, 40)}" outlives later passes, on ${args.verdict}`, args, { comments: [passes[0], said(text), passes[1], passes[0]] }, /still holds this PR: board /, same);
    expectPost(`a Board pass lifts "${text.slice(0, 40)}", on ${args.verdict}`, args, { comments: [said(text), passes[1], passes[0], said('Board (review): CODE PASS at ' + OLD)] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  }
  expectRefusal('a hold elsewhere that names this commit as its base, on ' + args.verdict, args, { comments: [...passes, said(strict + '\nBase: ' + OLD), said('Astra blind review R3: CODE PASS at ' + MID)] }, /still holds this PR: codex FIX FIRST/, same);
  expectPost(`a hold on another commit, then a pass there, on ${args.verdict}`, args,
    { comments: [...passes, said('Astra blind review R3: FIX FIRST at ' + BASE + '\n\nNotes.'), said('Astra blind review R4: CODE PASS at ' + MID)] }, { merge: args.verdict !== 'CARRY FORWARD', text: [proof] }, same);
  // The other commit is offered over several lines.
  for (const between of ['\n\nor\n\n', '\nor\n', '\n\n/\n\n', '\n|\n', '\n\nvs\n\n', '\n\nvs. ', '\n\n**or**\n\n', '\n\n- or\n- ', '\n\nor\n\nmaybe\n\n', ' or\n\n', '\n\nor\n\n\n\n\n\n\n', '\n\n\n\n\n\n\nor\n\n', '\n\nor\nat ']) for (const other of ['5308f9d64 (new)', '5308', 'cafe']) {
    expectRefusal(`a head, ${JSON.stringify(between)} and ${other}, on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS\nHead: ' + OLD + between + other)] }, /Found: neon\./, same);
  }
}
// R6 on PR 4364: green when the proof starts and red just before the write. An ordinary merge leaves the check to GitHub, as before.
for (const args of [carry, { ...merge, receipt }, { ...merge, verdict: 'APPROVE', receipt }]) {
  expectRefusal('checks turn red after the first read, on ' + args.verdict, args, { comments: passes, greens: [true, 'failure'] }, /no longer green/, same);
}
expectRefusal('checks turn red at the last read of a merge', { ...merge, receipt }, { comments: passes, greens: [true, true, 'failure'] }, /no longer green/, same);
expectPost('an ordinary merge with red checks waits at GitHub', merge, { green: false }, { merge: true, text: ['MERGE'] });
{
  // checkPasses reads the comments once for the proof. A hold posted after that read must still stop the write.
  const live = {}, shim = makeShim({ comments: passes, live });
  let reads = 0, error;
  const late = (args, input) => { const out = shim(args, input); if (/\/comments$/.test(args.find(a => /^repos\//.test(a)) || '') && ++reads === 1) live.comments = [said('Astra R2: FIX FIRST at ' + OLD)]; return out; };
  try { postVerdict(carry, late, same); } catch (e) { error = e; }
  if (!/still holds/.test(error?.message) || shim.commentPosted()) { console.log('FAIL a hold posted during the proof did not stop the carry'); failed++; }
  else console.log('PASS a hold posted during the proof stops the carry');
}
// R7 on PR 4364: something changes right after one call. "approved" says whether the approval was already out. No case may merge.
const veto = { reviews: [{ id: 400, user: { login: 'rcbailey12' }, state: 'CHANGES_REQUESTED' }] };
function race(name, args, call, change, approved, message, options) {
  const live = {}, shim = makeShim({ comments: passes, live, ...options });
  let error;
  const run = (list, input) => { const out = shim(list, input); if (call(list)) Object.assign(live, change); return out; };
  try { postVerdict(args, run, same); } catch (e) { error = e; }
  // No stopped run may leave its approval live (R11): GitHub would count it over the Board's request for changes.
  const live500 = shim.approved.some(review => review.state === 'APPROVED'), told = !approved || /The approval was dismissed\./.test(error?.message);
  const ok = message.test(error?.message) && shim.approvalPosted() === approved && !live500 && told && !shim.commentPosted() && !shim.mergeInvoked();
  if (!ok) { console.log(`FAIL ${name}: ${error?.message ?? 'did not throw'}`); failed++; } else console.log('PASS ' + name);
}
const reads = part => list => !list.includes('-X') && list.some(a => part.test(a)), approves = list => list.includes('-X') && list.some(a => /\/reviews$/.test(a));
for (const verdict of ['MERGE', 'APPROVE']) {
  const args = { ...merge, verdict, receipt };
  race('a Board veto after the first reviews read, on ' + verdict, args, reads(/\/reviews$/), veto, false, /Board has requested changes/);
  for (const [name, change, message] of [
    // The veto is older than the approval this helper just posted, which must not hide it.
    ['a Board veto', veto, /Board has requested changes/],
    ['a FIX FIRST', { comments: [said('Astra blind review R3: FIX FIRST at ' + OLD)] }, /still holds this PR: codex FIX FIRST/],
    ['a veto comment', { comments: [said('Board: VETO - do not merge')] }, /still holds this PR: board/],
    ['a withdrawal', { comments: [said('**Astra R3: Withdrawing CODE PASS at ' + OLD + '**')] }, /still holds this PR: codex/],
    ['a red check', { green: 'failure' }, /no longer green/],
    ['a new main commit', { main: 'f'.repeat(40) }, /main changed during this check \(d{40} to f{40}/],
    ['a failed main rerun at the same commit', { mainRuns: [mainRun('failure', 'completed', TIP)] }, /main is red \(failure at d{40}/],
    ['a running main rerun', { mainRuns: [mainRun(null, 'in_progress', TIP)] }, /has not finished/],
  ]) race(`${name} between the approval and auto-merge, on ${verdict}`, args, approves, change, true, new RegExp('^Approval posted, but .*Auto-merge was not requested.*' + message.source + '(?!.*Nothing was posted)'));
}
race('a Board veto during the proof of CARRY FORWARD', carry, reads(/\/comments$/), veto, false, /Board has requested changes/);
expectRefusal('CARRY FORWARD under a Board veto', carry, { comments: passes, ...veto }, /Board has requested changes/, same);
expectRefusal('a carried MERGE under a Board veto', { ...merge, receipt }, { comments: passes, ...veto }, /Board has requested changes/, same);
expectPost('a FIX FIRST with no commit before the passes', carry, { comments: [said('Astra blind review R1: FIX FIRST'), said('Astra blind review R1: FIX FIRST at ' + OLD + '\n\nor 5308'), ...passes] }, { merge: false, text: [proof] }, same);
expectPost('a veto that was lifted', carry, { comments: passes, reviews: [{ ...veto.reviews[0], state: 'DISMISSED' }] }, { merge: false, text: [proof] }, same);
// R8 on PR 4364: a stopped run leaves its approval behind. That approval is newer than the veto and must not lift it.
const byHelper = (state = 'APPROVED', id = 401, verdict = 'MERGE') => ({ id, user: { login: 'rcbailey12' }, state, body: `Board (review): ${verdict} at ${SHA}\n\nok` });
const byHand = (state = 'APPROVED') => ({ id: 402, user: { login: 'rcbailey12' }, state, body: 'The Board lifts its hold.' });
for (const args of [carry, { ...merge, receipt }, { ...merge, verdict: 'APPROVE', receipt }]) {
  for (const [name, later] of [['an earlier helper approval', [byHelper()]], ['two earlier helper approvals', [byHelper(), byHelper('APPROVED', 402, 'APPROVE')]],
    ['a dismissed helper approval', [byHelper('DISMISSED')]], ['a dismissed approval by hand', [byHand('DISMISSED')]], ['a plain comment', [{ ...byHand('COMMENTED') }]]]) {
    expectRefusal(`a veto under ${name}, on ${args.verdict}`, args, { comments: passes, reviews: [...veto.reviews, ...later] }, /Board has requested changes|holds this PR: board HOLD$/, same);
  }
  const lifted = { merge: args.verdict !== 'CARRY FORWARD', text: [proof] };
  expectPost('a veto lifted by hand, on ' + args.verdict, args, { comments: passes, reviews: [...veto.reviews, byHelper(), byHand()] }, lifted, same);
  expectPost('a veto that was dismissed under a helper approval, on ' + args.verdict, args, { comments: passes, reviews: [{ ...veto.reviews[0], state: 'DISMISSED' }, byHelper()] }, lifted, same);
}
run({ name: 'an ordinary MERGE sees a veto under an earlier helper approval', args: merge, shim: makeShim({ reviews: [...veto.reviews, byHelper()] }), approval: false, merge: false, comment: true, expect: /requested changes/ });
for (const verdict of ['MERGE', 'APPROVE']) {
  // The same PR, twice. The veto lands between the approval and auto-merge of the first run.
  const live = {}, shim = makeShim({ comments: passes, live }), errors = [];
  const run = (list, input) => { const out = shim(list, input); if (approves(list)) Object.assign(live, veto); return out; };
  for (let i = 0; i < 2; i++) try { postVerdict({ ...merge, verdict, receipt }, run, same); } catch (e) { errors.push(e.message); }
  const ok = errors.length === 2 && errors.every(m => /Board has requested changes/.test(m)) && shim.approved.length === 1 && !shim.mergeInvoked();
  if (!ok) { console.log(`FAIL a retry after a late veto, on ${verdict}: ${errors.join(' | ')}`); failed++; } else console.log('PASS a retry after a late veto, on ' + verdict);
}
// R8 on PR 4364: main and the PR are read again before both writes, also without a receipt.
for (const args of [{ ...merge, receipt }, { ...merge, verdict: 'APPROVE', receipt }, merge]) {
  const on = `${args.verdict}${args.receipt ? ' with a receipt' : ''}`, late = '^Approval posted, but .*Auto-merge was not requested';
  const pulls = { 'retargeted away from main': { base: { ref: 'other' } }, 'turned into a draft': { draft: true }, closed: { state: 'closed' }, 'pushed to': { head: { sha: 'f'.repeat(40), ref: 'opus/issue-4227', repo: { full_name: REPO } } } };
  // The last read before each write is the PR itself, so change it right after the last main run read.
  for (const [name, pull] of Object.entries(pulls)) for (const approved of [false, true]) {
    let seen = 0;
    race(`a PR ${name} at the last read ${approved ? 'before auto-merge' : 'before the approval'}, on ${on}`, args,
      list => reads(/main_checks\.yml/)(list) && ++seen === (approved ? 3 : 2), { pull }, approved, new RegExp((approved ? late : '^') + '.*PR closed, retargeted'));
  }
  race(`a red main rerun at the same commit before the approval, on ${on}`, args, reads(/\/pulls\/\d+\/reviews$/), { mainRuns: [mainRun('failure', 'completed', TIP)] }, false, /^Not merging: main (?:is red|changed during this check.*main is red)/);
  race(`a red main rerun at the same commit after the approval, on ${on}`, args, approves, { mainRuns: [mainRun('failure', 'completed', TIP)] }, true, new RegExp(late + '.*main is red'));
  const red = [mainRun('failure')];
  expectPost(`--repair-main with the same red main at every read, on ${on}`, { ...args, repairMain: true }, { comments: passes, mainRuns: red }, { merge: true, text: ['--repair-main): main is red'] }, same);
  race(`another main failure during a repair, on ${on}`, { ...args, repairMain: true }, approves, { mainRuns: [{ ...red[0], id: 78 }] }, true, new RegExp(late + '.*run 78'), { mainRuns: red });
}
// R16: GitHub could land the PR with the older method the moment it is approved, so nothing may be approved then.
for (const args of [{ ...merge, receipt }, { ...merge, verdict: 'APPROVE', receipt }, merge, { ...merge, verdict: 'APPROVE' }]) {
  const on = `${args.verdict}${args.receipt ? ' with a receipt' : ''}`, reason = method => new RegExp(`^Not merging: auto-merge is already on with the method "${method}", not squash.*Nothing was posted`);
  for (const merge_method of ['MERGE', 'REBASE', 'merge', 'rebase', undefined]) {
    expectRefusal(`an auto-merge with ${merge_method} that is already on, on ${on}`, args, { comments: passes, autoMerge: { merge_method } }, reason(merge_method), same);
    race(`an auto-merge with ${merge_method} at the last read before the approval, on ${on}`, args, reads(/\/pulls\/\d+\/reviews$/), { pull: { auto_merge: { merge_method } } }, false, reason(merge_method));
  }
  for (const merge_method of ['squash', 'SQUASH']) expectPost(`a squash auto-merge (${merge_method}) that is already on, on ${on}`, args, { comments: passes, autoMerge: { merge_method } }, { merge: true, text: [] }, same);
}
expectPost('a carried comment under another auto-merge', carry, { comments: passes, autoMerge: { merge_method: 'merge' } }, { merge: false, text: [proof] }, same);
race('a carried comment on a PR retargeted during the proof', carry, reads(/\/comments$/), { pull: { base: { ref: 'other' } } }, false, /retargeted/);
// R11 on PR 4364: the approval is taken back when anything stops the run after it, and a failure to do so is said.
for (const args of [{ ...merge, receipt }, { ...merge, verdict: 'APPROVE', receipt }, merge, { ...merge, verdict: 'APPROVE' }]) {
  const on = `${args.verdict}${args.receipt ? ' with a receipt' : ''}`;
  const attempt = (options, live, change) => {
    const shim = makeShim({ comments: passes, live, ...options });
    let error, result;
    try { result = postVerdict(args, (list, input) => { try { return shim(list, input); } finally { if (approves(list)) Object.assign(live, change); } }, same); } catch (e) { error = e.message; }
    return { error, result, state: shim.approved[0]?.state, undo: shim.calls.filter(c => c.args.some(a => /\/reviews\/500\/dismissals$/.test(a))).length, undone: shim.calls.filter(c => c.args.some(a => /\/dismissals$/.test(a))).length, merged: shim.mergeInvoked() };
  };
  const expect = (name, got, ok) => { if (!ok) { console.log(`FAIL ${name}, on ${on}: ${JSON.stringify(got)}`); failed++; } else console.log(`PASS ${name}, on ${on}`); };
  let got = attempt({}, {}, veto);
  expect('a veto after the approval dismisses it', got, got.state === 'DISMISSED' && got.undo === 1 && !got.merged && /The approval was dismissed\. Reason: The Board has requested changes\.$/.test(got.error));
  got = attempt({}, { dismissFails: true }, veto);
  expect('a failed dismissal is reported', got, got.undo === 1 && !got.merged && /could NOT be dismissed, so dismiss it by hand \(HTTP 403\)\. Reason: The Board has requested changes/.test(got.error));
  got = attempt({}, { dismissIgnored: true }, veto);
  expect('an unconfirmed dismissal is reported', got, got.undo === 1 && !got.merged && /could NOT be dismissed.*did not confirm/.test(got.error));
  got = attempt({ approvalState: 'COMMENTED' }, {}, {});
  expect('an unconfirmed approval is taken back', got, got.undo === 1 && !got.merged && /did not confirm it at the reviewed commit/.test(got.error));
  got = attempt({}, {}, { pull: { merged: true, state: 'closed' } });
  expect('an approval that merged at once stays', got, got.undo === 0 && got.state === 'APPROVED' && /already merged/.test(got.result));
  // R12: a merge request that fails after the approval.
  const auto = { auto_merge: { merge_method: 'squash' } };
  for (const [name, options, live, why] of [['a refused merge', {}, {}, /GitHub shows no merge and no new squash auto-merge\./], ['a refused merge under an older auto-merge', { autoMerge: auto.auto_merge }, {}, /no new squash auto-merge/],
    ['a refused merge on a new head', {}, { onMerge: { pull: { ...auto, head: { sha: 'f'.repeat(40) } } } }, /no new squash auto-merge/], ['a refused merge beside a new merge-commit auto-merge', {}, { onMerge: { pull: { auto_merge: { merge_method: 'merge' } } } }, /no new squash auto-merge/],
    ['a refused merge on a PR that was retargeted', {}, { onMerge: { pull: { ...auto, base: { ref: 'other' } } } }, /no new squash auto-merge/], ['a refused merge on a new draft', {}, { onMerge: { pull: { ...auto, draft: true } } }, /no new squash auto-merge/],
    ['a failed merge on a PR that cannot be read', {}, { onMerge: { unreadable: true } }, /could not be read again/]]) {
    got = attempt({ mergeOk: false, ...options }, live, {});
    expect(name + ' takes the approval back', got, got.state === 'DISMISSED' && got.undo === 1 && /^Approval posted at a{40}, but squash auto-merge failed: merge refused\. .*The approval was dismissed\.$/.test(got.error) && why.test(got.error));
  }
  // R13: someone turns auto-merge on after the first read that follows the approval and before the last read of all.
  for (const merge_method of ['squash', 'merge']) {
    const live = {}, shim = makeShim({ comments: passes, live, mergeOk: false });
    let posted = false, seen = 0, error;
    try { postVerdict(args, (list, input) => { const out = shim(list, input); posted ||= approves(list); if (posted && reads(/\/pulls\/\d+$/)(list) && ++seen === 1) live.pull = { auto_merge: { merge_method } }; return out; }, same); } catch (e) { error = e.message; }
    expect(`an auto-merge (${merge_method}) that was on before the request is not its result`, { error, seen }, seen === (merge_method === 'squash' ? 3 : 2) && shim.approved[0].state === 'DISMISSED' && (merge_method === 'squash' ? /no new squash auto-merge.*The approval was dismissed/ : /The approval was dismissed\. Reason: Not merging: auto-merge is already on with the method "merge"/).test(error));
  }
  // R13: GitHub may store the approval and lose the answer. Only the approval with this run's own tag is dismissed.
  const other = byHelper('APPROVED', 499);
  got = attempt({ reviews: [{ ...other, body: other.body + '\n\n<!-- review_verdict run 0 -->' }] }, { lost: 'after' }, {});
  expect('an approval whose answer got lost is dismissed', got, got.state === 'DISMISSED' && got.undo === 1 && got.undone === 1 && !got.merged && /^The approval request failed: read timed out\. Auto-merge was not requested\. The approval was dismissed\.$/.test(got.error));
  got = attempt({ reviews: [other] }, { lost: 'before' }, {});
  expect('an approval that never arrived', got, got.undone === 0 && !got.merged && /request failed: read timed out.*GitHub shows no approval from this run\. Look at the PR once more/.test(got.error));
  got = attempt({}, { lost: 'after' }, { reviewsUnreadable: true });
  expect('a lost approval that cannot be looked up is reported', got, got.undone === 0 && !got.merged && /could NOT be dismissed, so dismiss it by hand \(HTTP 502\)/.test(got.error));
  got = attempt({}, { lost: 'after', dismissFails: true }, {});
  expect('a lost approval that stays is reported', got, got.undo === 1 && !got.merged && /could NOT be dismissed, so dismiss it by hand \(HTTP 403\)/.test(got.error));
  {
    const tags = [0, 1].map(() => { const shim = makeShim({ comments: passes }); postVerdict(args, shim, same); return /<!-- review_verdict run [0-9a-f-]{36} -->$/.exec(shim.approved[0].body)?.[0]; });
    expect('each run tags its own approval', { tags }, tags[0] && tags[1] && tags[0] !== tags[1]);
  }
  got = attempt({ mergeOk: false }, { dismissFails: true }, {});
  expect('a refused merge whose approval stays is reported', got, got.undo === 1 && /auto-merge failed: merge refused.*could NOT be dismissed, so dismiss it by hand \(HTTP 403\)/.test(got.error));
  for (const [name, pull, words] of [['auto-merge on, in capitals', { auto_merge: { merge_method: 'SQUASH' } }, /with auto-merge on: merge refused/], ['merged', { merged: true, state: 'closed' }, /merged: merge refused/], ['auto-merge on', auto, /with auto-merge on: merge refused/]]) {
    got = attempt({ mergeOk: false }, { onMerge: { pull } }, {});
    expect('an error after GitHub took the request keeps the approval: ' + name, got, got.undo === 0 && got.state === 'APPROVED' && !got.error && words.test(got.result));
  }
  got = attempt({}, {}, {});
  expect('a good approval stays', got, got.undo === 0 && got.state === 'APPROVED' && got.merged && !got.error);
}
// R9 on PR 4364: a formal veto stops an ordinary merge too, before the approval and between the approval and auto-merge.
for (const verdict of ['MERGE', 'APPROVE']) for (const args of [{ ...merge, verdict }, { ...merge, verdict, reviewer: 'codex' }]) {
  const on = `an ordinary ${verdict} from ${args.reviewer}`;
  race('a Board veto after the first reviews read, on ' + on, args, reads(/\/reviews$/), veto, false, /^The Board has requested changes\. Nothing was posted/);
  race('a Board veto between the approval and auto-merge, on ' + on, args, approves, veto, true, /^Approval posted, but .*Auto-merge was not requested.*Board has requested changes/);
  const lifted = { merge: true, text: [verdict] };
  expectPost('a veto lifted by hand, on ' + on, args, { reviews: [...veto.reviews, byHelper(), byHand()] }, lifted);
  expectPost('a dismissed veto, on ' + on, args, { reviews: [{ ...veto.reviews[0], state: 'DISMISSED' }] }, lifted);
}
{
  // Checks and review comments of an ordinary merge stay with GitHub and the Board, as before.
  const live = {}, shim = makeShim({ live });
  postVerdict(merge, (list, input) => { const out = shim(list, input); if (approves(list)) Object.assign(live, { green: 'failure', comments: [said('Astra R2: FIX FIRST')] }); return out; });
  if (!shim.mergeInvoked()) { console.log('FAIL an ordinary merge changed'); failed++; } else console.log('PASS an ordinary merge asks for auto-merge as before');
}
// R9 on PR 4364: an opening veto is the Board's, so a pass from the reviewer it names does not lift it. A Board pass does.
for (const args of [carry, { ...merge, receipt }]) {
  for (const text of ['VETO - do not merge even if Astra approves', 'Do not merge even if Astra approves', '**VETO**: Astra and Neon passed this too early', 'Vetoed, whatever Codex says', "Don't merge before Astra looks again", 'Please do not auto-merge, Astra', '> _Do not merge_, Neon']) {
    const later = [passes[1], passes[0]].map(c => said(c.body));
    expectRefusal(`"${text}" outlives later passes, on ${args.verdict}`, args, { comments: [passes[0], said(text), passes[1], ...later] }, /still holds this PR: board /, same);
    expectPost(`a Board pass lifts "${text}", on ${args.verdict}`, args, { comments: [said(text), ...later, said('Board (review): CODE PASS at ' + OLD)] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
}
expectRefusal('main advanced during a carried comment on a draft', { ...merge, receipt }, { comments: passes, draft: true, mainTips: ['f'.repeat(40)] }, /Main moved to f{40}/, same);
// R5 on PR 4364: a hold inside Markdown, or in another order or with a model version, was not read, so the pass before it carried.
const held = 'FIX FIRST at ' + OLD;
for (const args of [carry, { ...merge, receipt }]) {
  for (const text of ['_Astra blind review R2: ' + held + '_', '**Astra blind review R2: ' + held + '**', '***Astra** blind review R2:* **FIX** FIRST at ' + OLD, '`Astra` blind review R2: ' + held,
    '> _Astra blind review R2: ' + held + '_', '- __Astra__ blind review R2: ' + held, '### Astra blind review R2: ' + held, '<b>Astra</b> blind review R2: ' + held, '\n\nAstra blind review R2: ' + held,
    'Astra 6.3 blind review R2: ' + held, '**Astra 6.3 blind review R2 | FIX FIRST | ' + OLD + '**', 'FIX FIRST | Astra 6.3 blind review R2 | `' + OLD + '`', 'Astra blind review R2: Fix first', 'Astra review R2: BLOCKING',
    'Astra blind review R2 FIX FIRST',
    // R6 on PR 4364: no "review" in the line, more words before the verdict, and a pass taken back.
    '**Astra R2: FIX FIRST at ' + OLD + '**', 'Astra (Codex) blind review R2: FIX FIRST at ' + OLD, 'Astra (Codex, high) R2: FIX FIRST', 'R2 from Astra: fix-first', 'Astra 6.3 R2 on hold at ' + OLD, 'BLOCKED by Astra at ' + OLD,
    'Astra R2: one blocker at ' + OLD, 'Neon agrees with Astra: FIX FIRST', 'Astra/Codex R2: FIX FIRST', 'Merged after Astra FIX FIRST was fixed at ' + OLD,
    ...['withdrawn', 'Withdrawn', 'revoked', 'retracted', 'rescinded', 'no longer holds', 'is void', 'NOT', 'pending', 'dead', '?', '\u274c', 'if CI passes', 'was wrong'].flatMap(word => ['Astra blind review R2: CODE PASS ' + word + ' at ' + OLD, 'Astra blind review R2: CODE PASS at ' + OLD + ' ' + word]),
    // R7 on PR 4364: other forms of the word, and marks or loose words around the pass.
    '**Astra R3: Withdrawing CODE PASS at ' + OLD + '**', 'Astra R3: withdrawal of CODE PASS at ' + OLD, 'Astra R3: Retraction, CODE PASS at ' + OLD, 'Revoking the Astra pass at ' + OLD, 'Astra R3: Taking back CODE PASS at ' + OLD,
    'Astra blind review R3: Withdrawing CODE PASS at ' + OLD, 'Astra blind review R3: ? CODE PASS at ' + OLD, 'Astra blind review R3: ! CODE PASS at ' + OLD, '? Astra blind review R3: CODE PASS at ' + OLD, 'Astra blind review R3: (CODE PASS) at ' + OLD,
    'Astra blind review R3: "CODE PASS" at ' + OLD, 'Astra blind review R3: rejected at ' + OLD, 'Astra blind review R3: ',
    ...[' and merge and merge', ' and', ', base', ' (delta)', ' (', ' at', ', at ' + OLD + ' and main', ' Refs', ' 1234', ', 5308', '...', ' - merged', ' (Refs #1) pending'].map(tail => 'Astra blind review R3: CODE PASS at ' + OLD + tail),
    // R8 on PR 4364: a veto in plain words.
    'Board: VETO - do not merge', '**Board: veto**', 'Board veto at ' + OLD, 'Vetoed by the Board', 'Board (review): VETO at ' + OLD, 'Board: do not merge', 'Board: don\u2019t merge this', "Board: don't merge this yet", 'Board: must not be merged',
    'VETO - do not merge', '**Do not merge**', 'Astra: VETO', 'Neon: do not merge', 'Opus: DO NOT LAND', 'Astra R3: rejected at ' + OLD, 'Astra R3: not approved',
    'Astra R2: CODE PASS withdrawn at ' + OLD, 'Astra 6.3 blind review R2: CODE PASS withdrawn', 'Astra blind review R2: not a CODE PASS at ' + OLD, 'Astra R2: no CODE PASS at ' + OLD, 'Astra blind review R2: ~~CODE PASS~~ at ' + OLD, 'Astra R2: <del>CODE PASS</del> at ' + OLD]) {
    expectRefusal(`the hold "${text.replace(/\s+/g, ' ').slice(0, 48)}" on ${args.verdict}`, args, { comments: [...passes, said(text)] }, /still holds this PR: .*(?:codex|board|neon|claude) [A-Z]/, same);
    // Neither may it stand in for the second pass.
    expectRefusal(`only Neon and "${text.replace(/\s+/g, ' ').slice(0, 48)}" on ${args.verdict}`, args, { comments: [passes[0], said(text)] }, /still holds this PR|Found: neon\./, same);
  }
  // R6 on PR 4364: a short pin of only digits or only letters, before or after the full one.
  for (const text of ['CODE PASS at 5308\nHead: ' + OLD, 'CODE PASS at cafe\nHead: ' + OLD, 'CODE PASS on 5308\nHead: ' + OLD, 'CODE PASS 5308\nHead: ' + OLD, 'CODE PASS (cafe)\nHead: ' + OLD, 'CODE PASS at `5308f9`\n\nHead: ' + OLD,
    'CODE PASS\nHead: 5308\nHead: ' + OLD, 'CODE PASS\nHead: ' + OLD + '\nHead: cafe', 'CODE PASS\nHead: ' + OLD + '\nCommit 5308', 'CODE PASS at ' + OLD + '\n\nHead cafe', 'CODE PASS at ' + OLD + '\n\nCommit:\ncafe', 'CODE PASS at ' + OLD + ', head 5308', 'CODE PASS at ' + OLD + '\n\nNow at cafe',
    // R7 on PR 4364: the pin runs over a line end.
    'CODE PASS at\n5308\nHead: ' + OLD, 'CODE PASS on\ncafe\nCommit: ' + OLD, 'CODE PASS at ' + OLD + '\non 5308', 'CODE PASS\nat\n5308\nHead: ' + OLD, 'CODE PASS\n5308\nHead: ' + OLD, 'CODE PASS\n\ncafe\nHead: ' + OLD,
    'CODE PASS at ' + OLD + '\nat\n\n`5308`', 'CODE PASS\nReviewed at\n> cafe\nHead: ' + OLD, 'CODE PASS at ' + OLD + '\n\nNow on 5308',
    // R8 on PR 4364: a label line that names a second head after the first.
    ...[' or 5308', ' or cafe', ' or 5308f9', ' / 5308', ', 5308', ' (5308)', ' | cafe', ' and 5308', ' or `5308`', '\nor 5308', ' or\n5308 (new)', ' or ' + BASE, ', maybe 5308 instead', ' not 5308'].map(tail => 'CODE PASS\nHead: ' + OLD + tail),
    // R9 on PR 4364: a word before the label, and the second head after a blank line.
    ...['PR head: ', 'Live head: ', 'Verified head: ', 'Reviewed head: ', 'PR #4364 head: ', '**PR head**: ', '- PR head = ', 'Commit: ', 'SHA: ', 'Head SHA: ', 'Reviewed commit SHA: ', 'Live head ', 'PR head is: ', 'Tip: '].flatMap(name =>
      [' or 5308', ' or cafe', '\nor 5308', '\n\nor 5308', '\n\n\nor `cafe`', ' or\n\n5308', ', 5308'].map(tail => 'CODE PASS at ' + OLD + '\n' + name + OLD + tail)),
    ...['\nor 5308', '\n\nor 5308', '\n\nor cafe', '\n\n\n\n\n\n\nor 5308', '\n\nor maybe 5308 (new)', '\n\nThis PR stands at ' + OLD + ' or 5308.', '\n\nor ' + OLD + '\n\nor 5308'].map(tail => 'CODE PASS at ' + OLD + tail),
    'CODE PASS\n\nReviewed commit: ' + OLD + ' or 5308', 'CODE PASS\n\nReviewed ' + OLD + ' or cafe', 'CODE PASS at ' + OLD + '\n\nPinned head: ' + OLD + ' or 5308', 'CODE PASS\nHead: 5308 or ' + OLD, 'CODE PASS at ' + OLD + '\n\nNow at\n5308']) {
    expectRefusal(`${JSON.stringify(text).slice(0, 60)} on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: ' + text)] }, /Found: neon\.|codex UNCLEAR/, same);
  }
  // Every shape of CODE PASS line that reviewers used on PRs 4300 to 4371.
  for (const tail of [' at ' + OLD, ' at ' + OLD + '.', ' (head ' + OLD + ')', ' (commit ' + OLD + ')', ' (' + OLD + ')', ' ' + OLD, ' at commit ' + OLD, ' at head ' + OLD + ' (Refs #4296, Refs #4255)', ' (head ' + OLD + ', Issue #4311, Refs #4255)',
    ' (head ' + OLD + ', base ' + BASE + ')', ' at ' + OLD + ' (Refs #4332).', '\n\nHead: ' + OLD, ' at commit ' + OLD + ' (delta from ' + OLD + ').',
    // The other commits have their role spelled out.
    ' at ' + OLD + ' (delta from R4 `b6d5fd99`).', ' (head ' + OLD + ', delta from 2bd3e869c, base `origin/main` `c40e8d865`)', '\nHead: ' + OLD + ' (delta from R2, Refs #1)', '\nReviewed commit: ' + OLD + '\nBase: `' + BASE + '`',
    ' at ' + OLD + '\n\n3441/3441 cases and 1050 files passed.\n\nNo blockers in the delta from 5308f9dd3..' + OLD.slice(0, 9) + '. Clean trial merge with main.\n\nMerge base 7acceb4cc.', ' at ' + OLD + '\n\n- fx.gd:1095-1151 and 0.5308 are fine\n- 2048 checks, 40000 ms\n- git merge-tree against main is clean', ' at ' + OLD + ' (delta from R1, Refs #4361).', ' ( ' + OLD + ' )', ' at ' + OLD + '. Refs #1, Refs #2', ' at ' + OLD + '\nChecked on 2026-12-23.', ' on ' + OLD, '\n\nHead: ' + OLD + ' (Refs #4361, PR 4364), checked 2026-12-23.', '\n\nHead: ' + OLD + ' (' + OLD.slice(0, 9) + ')',
    // Older commits by their round, and any commit below the top lines.
    ' at ' + OLD + '\n\nNo blockers since R2. Clean merge with main.\n\nChecks passed.\n\nRefs #1.\n\nMerge-tree against main 7231b8e51 is clean. Compared with 5308f9dd3.',
    '\n\nHead: `' + OLD + '`, confirmed twice via GitHub API and `git ls-remote origin refs/heads/opus/issue-4361`. Refs #4361', '\n\nHead: ' + OLD + '\nor so it was at the start: 12 files',
    ...['PR head: ', 'Live head: ', 'Verified head: ', 'SHA: ', 'Commit: '].map(name => ' at ' + OLD + '\n' + name + OLD + ' (Refs #4361)\n\nAlso new tests, and #4361 or PR 4364.'), ' at ' + OLD + '\n\nOr so I read it. Clean merge on main.', '\nHead: ' + OLD + '\n\nor\n\n' + OLD + '\n\nI read the tools and main merges clean.', ' at ' + OLD + '\n\nReviewed on 2026-12-23.', ' at ' + OLD + '\nBase: 5308', ' for PR #4364 at ' + OLD]) {
    expectPost(`the header "CODE PASS${tail.replace(/\s+/g, ' ').slice(0, 40)}" on ${args.verdict}`, args, { comments: [passes[0], said('**Astra blind review R2: CODE PASS**' + tail)] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
  // R5 on PR 4364: the second head on the line under its label, or cut to fewer than 7 digits.
  for (const end of ['\n\nHead:\n5308f9dd3', '\nHead: 5308f9', '\n\n\n\n\nHead:\n\n5308f9dd3', '\n\nCommit:\n`5308f9`', '\n\n**Head**\n- _5308_', '\nHead: beef', '\n\nNow at\n5308f9dd3', '\n\nThe PR is now at 5308f9.', ', 5308f9', '\n\nHead:\n' + BASE]) {
    expectRefusal(`a pass with ${JSON.stringify(end).slice(0, 40)} after its head on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + end)] }, /Found: neon\.|codex UNCLEAR/, same);
  }
  // What reviewers write beside a good pin still counts.
  for (const end of ['\nBase: ' + BASE, '\nBase: 5308f9', '\n\nMerge base 5308f9dd3.', '\nRefs #4361. 1050 files, 53 added files.', '\n\nHead:\n' + OLD, '\nHead: ' + OLD.slice(0, 6), '\n\nThe change has 1050 rows.', '\n\nReviewed 1050 files.']) {
    expectPost(`a pass with ${JSON.stringify(end).slice(0, 40)} on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + end)] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
}
expectPost('a later pass lifts a hold with a model version', carry, { comments: [said('Astra 6.3 blind review R1: ' + held), ...passes] }, { merge: false, text: [proof] }, same);
expectRefusal('a pass with a model version is not the documented header', carry, { comments: [passes[0], said('Astra 6.3 blind review R2: CODE PASS at ' + OLD)] }, /codex UNCLEAR CODE PASS/, same);
expectPost('notes with a reviewer or a hold word but not both', carry, { comments: [...passes, said('Merged with CODE PASS from Astra and Neon, no blockers'), said('The Board found no veto, no blockers'), said('No merge conflicts, no merge-tree problems'), said('Artoo asks: is it a good time to merge?'), said('The opus/issue-4361 branch and board.gd are ready')] }, { merge: false, text: [proof] }, same);
{
  const start = Date.now();
  verdictsAt([said('Astra blind review R2: CODE PASS ' + '1234 '.repeat(5000) + 'x')]);
  if (Date.now() - start > 2000) { console.log('FAIL a long verdict line is slow'); failed++; } else console.log('PASS a long verdict line is quick');
  // Nor may one long run of marks keep the helper busy: these took 5 to 24 seconds each. It counts the time of this process alone, so a
  // busy PC changes little.
  for (const mark of ['_', '`', '<', ' ', '\t', ' .', '<a', 'a - ', '\u2014a', 'I think that ', 'so hold it ']) for (const gap of ['\n\na', '\n\n', ' ']) {
    const from = process.cpuUsage().user;
    verdictsAt([said('Astra blind review R2: CODE PASS at ' + OLD + gap + mark.repeat(65000 / mark.length) + 'a')]);
    const took = Math.round((process.cpuUsage().user - from) / 1000), name = `65,000 characters of ${JSON.stringify(mark)} after ${JSON.stringify(gap)}`;
    if (took > 3000) { console.log(`FAIL ${name} took ${took} ms`); failed++; } else console.log(`PASS ${name} is quick`);
  }
  const long = '`<!--'.repeat(12000);
  expectRefusal('a pass above a very long line pins nothing', carry, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + '\n' + long)] }, /Found: neon\./, same);
  expectRefusal('a hold above a very long line holds', carry, { comments: [...passes, said('Astra blind review R3: FIX FIRST at ' + BASE + '\n' + long), said('Astra blind review R4: CODE PASS at ' + MID)] }, /still holds this PR: codex FIX FIRST/, same);
}
// Whatever a receipt file holds, supplying one means it has to be a proof (R1 on PR 4364: null once merged unreviewed code).
for (const verdict of ['CARRY FORWARD', 'MERGE', 'APPROVE']) for (const bad of [null, false, 0, '', 'EQUIVALENT', [], {}, { ...receipt, old: undefined }, { ...receipt, base: [BASE] }]) {
  expectRefusal(verdict + ' refuses the receipt ' + JSON.stringify(bad), { ...carry, verdict, receipt: bad }, { comments: passes }, /new blind review/, same);
}
{
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'verdict-')), 'null.json');
  fs.writeFileSync(file, 'null');
  // No gh on the PATH, so this can never reach GitHub.
  const r = spawnSync(process.execPath, [path.join(__dirname, '../../../tools/pc/review_verdict.js'), '1', SHA, 'board', 'MERGE', 'no-ryan-signoff', file, '--carry-forward', file],
    { encoding: 'utf8', windowsHide: true, env: { PATH: '', Path: '', SystemRoot: process.env.SystemRoot || '', VS_NO_FRICTION_LOG: '1' } });
  fs.rmSync(path.dirname(file), { recursive: true });
  if (r.status !== 1 || !/not an EQUIVALENT rebase_equiv/.test(r.stderr)) { console.log('FAIL the command line took a null receipt: ' + r.stdout + r.stderr); failed++; }
  else console.log('PASS the command line refuses a null receipt');
}
expectPost('a work branch with a named author carries', { ...carry, authorFamily: ['DeepSeek'] }, { ref: 'work/issue-1-deepseek', comments: passes }, { merge: false, text: [proof] }, same);
expectRefusal('--author-family without a receipt', { ...merge, authorFamily: ['neon'] }, {}, /only goes with/);
for (const [text, want] of [
  // Headers reviewers really used on PRs 4342 to 4363.
  ['Astra blind review R5: CODE PASS at ' + OLD, OLD],
  ['Neon blind review R1: CODE PASS (head `' + OLD + '`)', OLD],
  ['**Opus blind review R2: FIX FIRST**, pinned to `' + OLD + '`', null],
  ['Opus blind review R6: CODE PASS\n\nHead: `' + OLD + '` (based on `origin/main` `9fab80a49`).', null],
  ['Opus blind review R6: CODE PASS\n\nPinned head: `' + OLD + '` (rebased onto `origin/main` `9fab80a49`).', null],
  ['Opus blind review R4: FIX FIRST\n\nReviewed head: `' + OLD + '` (base `ce614ca25`).', null],
  ['Opus blind review R1: FIX FIRST\n\nHead verified twice by API and `git ls-remote`: `' + OLD + '`.', null],
  ['Astra blind review R1: FIX FIRST\nReviewed ' + OLD + '. Refs #1', null],
  ['Astra blind review R1: CODE PASS (base ' + BASE + ', head ' + OLD + ')', OLD],
  ['Opus blind review R6: CODE PASS\n\nHead: `' + OLD + '`\n\nBase: `9fab80a49`\n\nI read the feedback.', OLD],
  ['Opus blind review R6: CODE PASS\n\nHead: `' + OLD + '`, read twice.\n\nBase: `9fab80a49`', null],
  ['_Astra blind review R2: CODE PASS at ' + OLD + '_\n\nRefs #1. Clean merge against main. All checks passed.', OLD],
  ['_Astra blind review R2: CODE PASS at ' + OLD + '_\n\nRefs #1. Clean merge against main. See job 157811427302.', null],
  ['_Astra blind review R2: CODE PASS at ' + OLD + '_\n\nRefs #1. Clean merge against 9fab80a49.', null],
  ['Astra blind review R2: CODE PASS at ' + OLD + '\n\nNo blockers in ce135890c..' + OLD.slice(0, 9) + '.', null],
  ['Astra blind review R2: CODE PASS at ' + OLD + '\nHead: ' + OLD.slice(0, 9), OLD],
  // Not a pin.
  ['Opus blind review R6: CODE PASS\n\nPinned head: `' + OLD + '` (rebased onto `origin/main` `9fab80a49`). Rebase-delta review against `f735d188c`.', null],
  // R4 on PR 4364: Markdown around the second head, or only the start of it.
  ...['_', '*', '**', '__', '`', '***', '_`', '~~', '"', '<b>', 'x', '('].flatMap(mark => ['Base: main, Head: ', 'Head: ', 'Now at ', 'Commit '].flatMap(label => [BASE, '123456789', 'abcdef1', '1234567'].flatMap(id => ['\n', '\n\n']
    .filter(gap => gap === '\n' || mark !== 'x' || id === BASE).map(gap => ['Astra blind review R3: CODE PASS at ' + OLD + gap + label + mark + id + mark, null])))),
  ...['Note 1234567', '1234567', 'Then _1234567_', 'x' + BASE, BASE + 'x', BASE + OLD].map(line => ['Astra blind review R3: CODE PASS at ' + OLD + '\n' + line, null]),
  ...['Seen at head **1234567**.', 'The PR is now at 1234567.', 'I pinned to 1234567.', 'Line ' + BASE].map(line => ['Astra blind review R3: CODE PASS at ' + OLD + '\n\n' + line, null]),
  ['Astra blind review R3: CODE PASS at ' + OLD + ', 1234567', null],
  ['Astra blind review R3: CODE PASS at ' + OLD + OLD, null],
  ['Opus blind review R6: CODE PASS\n\nHead: `' + OLD + '`, now `9fab80a49`.', null],
  ['Astra blind review R1: CODE PASS at 1234567\nBase ' + OLD, null],
  ['Astra blind review R1: CODE PASS at 1234567\nHead: ' + OLD, null],
  ['Astra blind review R1: CODE PASS\n\nHead:\n`' + OLD + '`', null],
  ['Astra blind review R1: CODE PASS\n\nHead:\n' + OLD + ' -> ' + BASE, null],
  ['Astra blind review R1: CODE PASS\nHead: 1234567\nHead: ' + OLD, null],
  ['Astra blind review R1: CODE PASS\nHead and base: ' + OLD, null],
  ['Astra blind review R1: CODE PASS, base ' + OLD, null],
  ['Astra blind review R1: CODE PASS, based at ' + OLD, null],
  ['Astra blind review R1: CODE PASS at ' + BASE + ', then at ' + OLD, null],
  ['Astra blind review R1: CODE PASS\n\nRebased from ' + OLD, null],
  // R2 on PR 4364: a second commit on any line under the verdict.
  ...['Head moved from ' + OLD + ' to ' + BASE, 'Head: ' + OLD + ' -> ' + BASE, 'Head: `' + OLD + '` => `' + BASE + '`', 'Head: ' + OLD + ' \u2192 ' + BASE,
    'Head: ' + OLD + ' -> 1234567', 'Head moved to ' + OLD, 'Head: ' + OLD + '\nHead: ' + BASE, 'Head: ' + OLD + '\nNew head: 1234567', 'Head: ' + OLD + ' then ' + BASE,
    'Reviewed ' + OLD + '\nNow at ' + BASE, 'Head rebased from ' + OLD + ' to ' + BASE]
    .flatMap(line => [['Astra blind review R1: CODE PASS\n\n' + line, null], ['Astra blind review R1: CODE PASS at ' + OLD + '\n' + line, null]]),
  // R3 on PR 4364: the base rule must not reach over a comma to another head.
  ...['Base: main, Head: ', 'Base main; head ', 'Base: main Head: ', 'Base: `main`. Head: ', 'Based on main, now at ', 'Rebased onto main, head ', 'Base (main) commit ', 'Base head: ']
    .map(line => ['Astra blind review R3: CODE PASS at ' + OLD + '\n' + line + BASE, null]),
  ...['Base: ', 'Based on ', 'Merge base ', 'Merge-base: '].map(line => ['Astra blind review R3: CODE PASS at ' + OLD + '\n' + line + BASE, OLD]),
  ...['Base: `origin/main` `', 'Base: main at ', 'Based on main ', 'Delta from ', 'Base commit: ', 'Base is ', 'Rebased on ', '- Base: ', '> Base: ', '* Base: ', '**Base:** ', '    Base: '].map(line => ['Astra blind review R3: CODE PASS at ' + OLD + '\n' + line + BASE, null]),
  ...['rebased on ', 'based on ', 're-based on ', 'base '].map(words => ['Astra blind review R3: CODE PASS ' + words + OLD, null]),
  ['Astra blind review R3: CODE PASS\nBase: main, Head: ' + OLD, null],
  ['Astra blind review R1: CODE PASS at ' + OLD + '\nHead: ' + OLD, OLD],
  ['Opus blind review R5: CODE PASS\n\nHead: `' + OLD + '`. Base: `' + BASE + '`.', null],
  ['Opus blind review R5: CODE PASS\n\nHead: `' + OLD + '` (checked by REST). Base: `' + BASE + '`.', null],
]) {
  const got = pinnedSha(text.split('\n'));
  if (got !== want) { console.log('FAIL pinned ' + got + ' from: ' + text); failed++; } else console.log('PASS pin: ' + text.replace(/\s+/g, ' ').slice(0, 90));
}
expectRefusal('a receipt does not unlock a red main', { ...merge, receipt }, { comments: passes, mainRuns: [mainRun('failure')] }, /main is red/, same);
{
  const got = [...verdictsAt([...passes, said('Neon (review): PASS at ' + OLD), said('Board (review): MERGE at ' + OLD), said('Codex note ' + OLD)], OLD)];
  const want = JSON.stringify([['neon', 'CODE PASS'], ['codex', 'CODE PASS']]);
  if (JSON.stringify(got) !== want) { console.log('FAIL a picture PASS replaced a CODE PASS: ' + JSON.stringify(got)); failed++; }
  else console.log('PASS a picture PASS or merge verdict leaves the CODE PASS in place');
}

// Issue 4609: a pass is only as good as the rest of its comment, and a review counts like a comment, in the order they were posted.
for (const args of [carry, { ...merge, receipt }]) {
  const many = '\n\nNo blockers.' + '\n- Checked one more file.'.repeat(30), passing = 'Astra blind review R2: CODE PASS at ' + OLD, on = `, on ${args.verdict}`;
  for (const [line, word] of [['Withdrawn.', 'WITHDRAWN'], ['Verdict: FIX FIRST', 'FIX FIRST'], ['**Update:** CODE PASS withdrawn.', 'WITHDRAWN'], ['I retract this.', 'WITHDRAWN'], ['On reflection, DO NOT MERGE.', 'DO NOT MERGE'], ['Verdict: FIX FIRST at ' + OLD, 'FIX FIRST'], ['FIX\nFIRST: the wake', 'FIX FIRST'], ['My call is HOLD', 'HOLD'], ['Verdict: No longer a pass.', 'WITHDRAWN'], ['Do not auto-merge until I recheck.', 'DO NOT AUTO MERGE']]) {
    for (const gap of ['\n', '\n\n', many + '\n\n']) expectRefusal(`${JSON.stringify(gap.slice(-9) + line)} edited into a pass${on}`, args, { comments: [passes[0], said(passing + gap + line)] }, new RegExp(`still holds this PR: codex ${word}$`), same);
    expectPost(`a new pass after ${JSON.stringify(line)}${on}`, args, { comments: [passes[0], said(passing + '\n\n' + line), said(passing.replace('R2', 'R3'))] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
  // R1 on PR 4629: "<" in a note is code as often as it is a tag, and tags and entities part lines or stand for letters.
  // where_ryan_plays_tests.js runs many more of these through both readers.
  for (const [above, below] of [['Checked `if i<n:` in battle.gd.', 'Checked `func apply() -> void:` in rules.gd.'], ['Checked `a<b` in plan.js.', 'Checked `runs.find(r => r.ok)`.'], ['Checked `<!--` handling in splitTag.', '> see line 71'], ['Checked `<!--` handling.', 'Then `-->` too.'], ['It is a <b and c there.', 'x -> y'], ['Checked `<!--` in i <n.', 'c > d and `-->`']]) {
    for (const [line, word] of [['Withdrawn.', 'WITHDRAWN'], ['Verdict: FIX FIRST', 'FIX FIRST'], ['DO NOT MERGE', 'DO NOT MERGE'], ['Hold.', 'HOLD']]) {
      expectRefusal(`${line} between ${above} and ${below}${on}`, args, { comments: [passes[0], said([passing, above, line, below].join('\n\n'))] }, new RegExp(`still holds this PR: codex ${word}$`), same);
    }
    expectPost(`nothing between ${above} and ${below}${on}`, args, { comments: [passes[0], said([passing, above, 'All fine.', below].join('\n\n'))] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
  for (const [line, word] of [['Checked files<br>Hold.', 'HOLD'], ['<p>Checked files</p><p>Hold.</p>', 'HOLD'], ['<div>Checked</div><div>Hold.</div>', 'HOLD'], ['<ul><li>Checked</li><li>Hold.</li></ul>', 'HOLD'], ['Don&#39;t merge.', "DON'T MERGE"], ['Don&#x27;t merge.', "DON'T MERGE"], ['Don&apos;t merge.', "DON'T MERGE"], ['&#87;ithdrawn.', 'WITHDRAWN'], ['for i <n.\nFIX<!-- x -->FIRST\nwhile j> 0', 'FIX FIRST'], ['It is <b off<!-- x -->\nHold.\nc >', 'HOLD'], ['It is <b HO<!-- x -->LD c > there', 'HOLD'], ['It is <b FIX<!-- x -->FIRST c > there', 'FIX FIRST']]) {
    expectRefusal(line + on, args, { comments: [passes[0], said(passing + '\n\n' + line)] }, new RegExp(`still holds this PR: codex ${word}$`), same);
  }
  // R2 on PR 4629: other words for the same two things, and a named verdict that is dead in a way nothing else reads.
  for (const [line, word] of [['No longer a pass.', 'WITHDRAWN'], ['The new row fails, so this is no longer a pass.', 'WITHDRAWN'], ['This is no longer a clean pass.', 'WITHDRAWN'], ['Verdict: no longer approved', 'WITHDRAWN'], ['I can no longer approve this.', 'WITHDRAWN'], ['I no longer consider this a pass.', 'WITHDRAWN'], ['My verdict no longer stands.', 'WITHDRAWN'], ["Don't automerge this.", "DON'T AUTOMERGE"], ['Please do not enable auto-merge yet', 'DO NOT ENABLE AUTO MERGE'],
    ['do not auto-merge PR 12 while the bench row is red', 'DO NOT AUTO MERGE'], ['Never auto-merge this.', 'NEVER AUTO MERGE THIS'], ['No auto-merge.', 'NO AUTO MERGE'], ['Hold auto-merge until I recheck.', 'HOLD AUTO MERGE'], ['Disable auto-merge.', 'DISABLE AUTO MERGE'], ['Verdict: void at ' + OLD, 'VOID'], ['Verdict: no longer holds.', 'NO']]) {
    expectRefusal(line + on, args, { comments: [passes[0], said(passing + '\n\n' + line)] }, new RegExp(`still holds this PR: codex ${word}$`), same);
  }
  // R3 on PR 4629: a line end inside a sentence does not end it, and a stop is one whatever its comment calls itself and whatever stands
  // before it. where_ryan_plays_tests.js runs the whole table of these through both readers.
  for (const [line, word] of [['Do not auto-merge.', 'DO NOT AUTO MERGE'], ['No longer a pass.', 'WITHDRAWN'], ['Do not auto-merge PR 12 while the bench row is red.', 'DO NOT AUTO MERGE'], ['This is no longer a clean pass.', 'WITHDRAWN'], ['So this is no longer approved.', 'WITHDRAWN'], ['Please keep auto-merge off.', 'KEEP AUTO MERGE OFF']]) {
    const wraps = [line, line.replaceAll(' ', '\n'), ...[...line.matchAll(/ /g)].map(({ index }) => line.slice(0, index) + '\n' + line.slice(index + 1))];
    for (const eol of ['\n', '\r\n', '\r']) for (const wrap of wraps) {
      const typed = text => said(text.replace(/\n/g, eol)), end = `, ${JSON.stringify(wrap)} with ${JSON.stringify(eol)}${on}`, held = new RegExp(`still holds this PR: codex (?:${word}|NO)$`);
      expectRefusal('a wrapped stop under a pass' + end, args, { comments: [passes[0], typed(passing + '\n\n' + wrap)] }, held, same);
      // Issue 4736: a tag that agrees with its first line is all that is read.
      expectOnePost('a wrapped stop above a valid tag' + end, args, { comments: [passes[0], typed(passing + '\n\n' + wrap + '\n\n' + tagLine('astra', 2, 'CODE_PASS', OLD))] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
      expectRefusal('a wrapped stop under another heading' + end, args, { comments: [...passes, typed('## Astra update\n\nRegression found. ' + wrap)] }, held, same);
      expectRefusal('a wrapped stop in a review' + end, args, { comments: passes, reviews: [{ ...typed('## Astra update\n\nRegression found. ' + wrap), id: 9, state: 'COMMENTED', commit_id: OLD, submitted_at: '2026-12-25T10:03:00Z' }] }, held, same);
    }
  }
  // R4 on PR 4629: a stop can come after other words of its sentence. "The test failed, so please hold this PR." is one, just as "The test
  // failed. Please hold this PR." is, edited into a pass without a tag or said in a later review, and wherever the line is wrapped.
  for (const line of ['The test failed, so please hold this PR.', 'The test failed, so keep auto-merge off.', 'The lead row is red; hold the merge until I look.', 'The bench is red, and this is not ready.', 'I ran it twice, which means that this must not land.', 'The bench is red, so I think we should hold this PR while I look.', 'The test failed - please wait.', 'The test failed, so I am holding.', 'The bench is red (keep auto-merge off for now).']) {
    const wraps = [line, line + ' All the other rows are green.', line.replaceAll(' ', '\n'), ...[...line.matchAll(/ /g)].map(({ index }) => line.slice(0, index) + '\n' + line.slice(index + 1))];
    for (const eol of ['\n', '\r\n', '\r']) for (const wrap of wraps) {
      const typed = text => said(text.replace(/\n/g, eol)), end = `, ${JSON.stringify(wrap)} with ${JSON.stringify(eol)}${on}`, held = /still holds this PR: codex (?:[A-Z]|AUTO )/;
      expectRefusal('a stop after other words under a pass' + end, args, { comments: [passes[0], typed(passing + '\n\n' + wrap)] }, held, same);
      expectRefusal('a stop after other words above a tag that says another commit' + end, args, { comments: [passes[0], typed(passing + '\n\n' + wrap + '\n\n' + tagLine('astra', 2, 'CODE_PASS', SHA))] }, held, same);
      expectRefusal('a stop after other words under another heading' + end, args, { comments: [...passes, typed('## Astra update\n\n' + wrap)] }, held, same);
      expectRefusal('a stop after other words in a review' + end, args, { comments: passes, reviews: [{ ...typed('## Astra update\n\n' + wrap), id: 9, state: 'COMMENTED', commit_id: OLD, submitted_at: '2026-12-25T10:03:00Z' }] }, held, same);
    }
  }
  // An example in quotes or in code, a "no need to", a rule, a word on another PR and a count are no stops.
  for (const line of ['Both "The test failed, so please hold this PR." and "..., so keep auto-merge off" stop it now.', 'The new row says `The test failed, so please hold this PR.` twice.', 'The reader hears \u201cThe test failed, so hold this PR.\u201d now.', 'The test passed, so there is no need to hold this PR.', 'The rows are green, so do not hold this PR.', 'The bench is green, so auto-merge can stay on.', 'When main is red, hold the merge.', 'The helper can approve, turn off auto-merge and post.', 'PR #99 is red, so hold that one.', 'The wake is off, so hold PR #99 for now.', "The wake is off, so hold PR #99's merge.", 'The new rule stops merge conflicts, so stop merge conflicts there too.',
    'All 380 battles ran, 0 failed.', 'It reads fight, hold, and break.', 'The fixture has no tag, so it is refused.', 'The PC was busy, so I stopped.', 'Two nits, not blocking.', 'No tag there is a gap, not a pass.', 'The old rule was: hold the merge button for two seconds.']) {
    for (const eol of ['\n', '\r\n', '\r']) for (const text of [passing + '\n\n' + line, passing + '\n\nAll rows were read. ' + line + ' No blockers.\n\n' + tagLine('astra', 2, 'CODE_PASS', OLD)]) expectPost(`${JSON.stringify(line)} ${text.length} with ${JSON.stringify(eol)} under a pass${on}`, args, { comments: [passes[0], said(text.replace(/\n/g, eol))] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
    expectPost(`${JSON.stringify(line)} in a later review${on}`, args, { comments: passes, reviews: [{ ...said('## Astra update\n\n' + line), id: 9, state: 'COMMENTED', commit_id: OLD, submitted_at: '2026-12-25T10:03:00Z' }] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
  // R5 on PR 4629: words that are only shown in quotes or in code, a sentence that opens with another PR, and "do not" above "hold this PR."
  // stop nothing, edited into a pass or said in a later review. Each one counts when it is the writer's own word or about this PR. Above a tag
  // that agrees with the pass none of them is read (issue 4736).
  const both = (line, eol) => [['edited into a pass', { comments: [passes[0], said((passing + '\n\nThe rows were read.\n\n' + line).replace(/\n/g, eol))] }],
    ['in a later review', { comments: passes, reviews: [{ ...said(('## Results\n\n' + line).replace(/\n/g, eol)), id: 9, state: 'COMMENTED', commit_id: OLD, submitted_at: '2026-12-25T10:03:00Z' }] }]].map(([where, world]) => [`${JSON.stringify(line)} ${where}, with ${JSON.stringify(eol)}${on}`, world]);
  for (const line of [
    ...['The parser handles "do not use this pass".', 'The parser handles "I withdraw my pass" and "my pass is withdrawn".', 'The parser handles \u201cthis is no longer a pass\u201d.', 'The parser handles \'do not use this pass\'.', 'The parser handles `do not use this pass`.', 'The rows cover `FIX FIRST`, "HOLD" and "do not merge".', '"FIX FIRST" and "HOLD" stop a pass.', 'Both "I was wrong." and "Do not count my pass." are heard.', '`Do not merge` is read as a stop.', 'I removed "keep auto-merge off" from the list.', 'Row 4: "do not use this pass" is refused.', '| `do not use this pass` | refused |', 'A line such as "do not merge" holds.', 'The parser handles "do not\nuse this pass".', 'The parser handles `I withdraw\nmy pass` now.', 'Tests read "do not merge" as a hold.', '- Tested: "do not merge", "FIX FIRST" and "HOLD".', 'The parser handles \u2018do not use this pass\u2019.'],
    ...['For PR #99, keep auto-merge off.', 'For PR 99, keep auto-merge off.', 'For #99, do not merge yet.', 'On PR #99, do not merge.', 'In PR #99, please wait.', 'As for PR #99, this is not ready.', 'PR #99: keep auto-merge off.', '**For PR #99**, FIX FIRST.', '- For PR #99 (the fog job), hold the merge.', 'For PRs #98 and #99, keep auto-merge off.', 'For PR #99, I withdraw my pass.', 'For PR #99, do not use this pass.', 'Keep auto-merge off for PR #99.', 'Keep auto-merge off on #99.', 'FIX FIRST on PR #99.', 'For PR #99 please keep auto-merge off.', 'For the other PR (#99), keep auto-merge off.', 'PR #99 only: keep auto-merge off.', 'For PR\n#99, keep auto-merge off.'],
    ...['do not\nhold this PR.', 'Please do not\nhold this PR.', 'The rows are green, so do not\nhold this PR.', 'Please don\'t\nhold this PR.', 'You should not\nhold the merge.', 'There is no need to\nhold this PR.', 'There is no need\nto hold this\nPR.', 'There are no\nfixes needed.', 'Nothing must\nwait.', 'It is not a stop, so it\nwaits for nothing.', 'Do not\nkeep auto-merge off.', '> do not\n> hold this PR.', '- do not\n  hold this PR.', 'The PC was busy, so\nI stopped.', 'The fog job is\non hold, not this one.', 'PR #99 is red, so\nhold that one.', '## There are no\nchanges there. PR #99 is red, so it must\nwait.', 'This is no longer\nblocked.'],
  ]) for (const eol of ['\n', '\r\n', '\r']) for (const [name, world] of both(line, eol)) expectPost(name, args, world, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  for (const line of [
    ...['Verdict: "FIX FIRST"', 'In short: "do not merge".', 'Sorry, "FIX FIRST".', 'So "do not merge".', 'All rows were read. "FIX FIRST".', 'My verdict is "FIX FIRST".', '"FIX FIRST"', '"FIX FIRST" is my verdict.', '"Do not merge", says Ryan.', 'Ryan says "do not merge".', 'The Chair ruled: "FIX FIRST".', 'Ryan\'s words: "do not merge".', 'As Ryan put it, "do not merge".', 'This is a "FIX FIRST".', 'I change my verdict to "FIX FIRST".', 'Treat this as "FIX FIRST".', 'Please read this as "FIX FIRST".', 'I set the label "do not merge".', '**Verdict:** `FIX FIRST`', 'This is `FIX FIRST`.', 'My "CODE PASS" is withdrawn.', 'The parser handles "a", so hold this PR.', 'The parser misses "do not merge", so do not use this pass.', 'The parser misses "do not merge". Hold this PR.', '"FIX FIRST." Hold this PR.', 'The parser misses `do not merge`: FIX FIRST.'],
    ...['For PR #99, the row fails, so keep auto-merge off for PR #1.', 'On hold for PR #99.', 'For PR #99, the row fails, so keep auto-merge off for https://github.com/rcbailey12/voidsworn/pull/1.', 'BLOCKING on PR #99.', 'Hold the merge for PR #99.', 'Do not merge PR #99.', 'Keep auto-merge off for PRs #99 and 1.', 'Keep auto-merge off for PR #99 and this one.', 'This is on hold for PR #99.', 'For PR #1, keep auto-merge off.', 'For this PR, keep auto-merge off.', 'For PR #99 and this one, keep auto-merge off.', 'For PR #99 and #1, keep auto-merge off.', 'For PR #99, keep auto-merge off here too.', 'For PR #99, the row fails, so hold this PR.', 'For PR #99, keep auto-merge off. Hold this PR as well.', 'For PR #99, keep auto-merge off; do not merge this PR.', 'Do not merge PR #1.', 'Do not merge PR #99 or this one.', 'Keep auto-merge off for PR #1.', 'Do not merge before PR #99.', 'Keep auto-merge off until PR #99 lands.', 'Because of PR #99, keep auto-merge off.', 'PR #99 is red, so keep auto-merge off.', 'For 2 reasons, hold this PR.', 'For PR #99, keep auto-merge off.\nHold this PR.', 'In PR #99, the same row fails, so do not use this pass.'],
    ...['Please do\nnot merge this PR.', 'The row fails, so\nhold this PR.', 'My verdict is\nFIX FIRST.', 'My pass is\nwithdrawn.', 'Do not\nuse this pass.', 'The row is red and\nHold this PR.', 'It ends with not\n\nhold this PR', 'It ends with not\n- hold this PR', 'It ends with not\n## Hold this PR', 'The gap is 5" wide\nHold this PR.', 'There are 3 of\nthem. Hold this PR.'],
    'The row fails => hold this PR.', 'The row fails -> hold this PR.', 'failed => hold', 'failed -> hold',
  ]) for (const eol of ['\n', '\r\n', '\r']) {
    for (const [name, world] of both(line, eol)) expectRefusal(name, args, world, /still holds this PR: (?:codex|board) /, same);
    const [, { comments: [first, pass] }] = both(line, eol)[0];
    expectOnePost(`${JSON.stringify(line)} above a valid tag, with ${JSON.stringify(eol)}${on}`, args, { comments: [first, said(pass.body + eol + eol + tagLine('astra', 2, 'CODE_PASS', OLD))] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
  // The first line is the verdict of its comment, so there a stop counts in doubt: with another number, or in quotes.
  for (const line of ['PR #99: Neon blind review R2: FIX FIRST at ' + OLD, 'For PR #99, do not merge.', 'Neon blind review R2: FIX FIRST on PR #99 at ' + OLD, 'Neon blind review R2: DO NOT MERGE PR #99', 'PR #99: HOLD', 'Neon: "FIX FIRST" and "HOLD" are in.', 'For PR #99: Neon withdraws the pass.']) expectRefusal(JSON.stringify(line) + ' as the first line' + on, args, { comments: [...passes, said(line)] }, /still holds this PR: (?:board|neon) /, same);
  expectPost('an example of a withdrawal as the first line' + on, args, { comments: [...passes, said('The parser handles "do not use this pass".')] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  expectPost('the line of a pass stands by itself' + on, args, { comments: [passes[0], said(passing + '\nto be landed by the Board.')] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  // Under a pass a line that starts like a stop is one, unless the line above surely goes on in it.
  for (const line of ['The answer is no\nHold this PR.', 'I think not\nHold this PR.', 'The row is red\nhold this PR.', 'The `key is broken.\nHold this PR.\nPress `enter` again.', 'My "pass" is withdrawn.']) for (const eol of ['\n', '\r\n', '\r']) expectRefusal(both(line, eol)[0][0], args, both(line, eol)[0][1], /still holds this PR: codex /, same);
  for (const [top, signer] of [['', 'board'], ['## Update\n\n', 'board'], ['## Status\n\nThe lead row fails. ', 'board'], ['Astra update\n\nThe lead row fails. ', 'codex'], ['Neon, after a second look:\n\n- The bench is red.\n\nThe lead row fails. ', 'neon'], ['### Notes from Codex\n\n> The lead row fails. ', 'codex']]) {
    for (const line of ['Do not auto-merge.', 'DO NOT MERGE.']) expectRefusal(JSON.stringify(top + line) + on, args, { comments: [...passes, said(top + line)] }, new RegExp(`still holds this PR: ${signer} (?:DO )?NOT (?:AUTO[ -])?MERGE$`), same);
  }
  // Where a paragraph starts and where it goes on: each of these is heard only when that is read right.
  for (const more of ['I take back the\nAstra pass.', 'row green '.repeat(520) + '. I take this back.', 'I take this back. ' + 'row green '.repeat(520), 'No longer a\npass. ' + 'row green '.repeat(250), '. '.repeat(45) + 'Keep auto-merge off.', 'The old test fails' + ' .'.repeat(45) + ' I take this back.', 'Do not' + ' -'.repeat(45) + ' merge.', 'Fix\nFirst', 'Request\nChanges', 'Changes\nRequested', 'Needs\nChanges', 'Combine\nFirst', 'Turn\nAuto-merge Off.', 'Keep\nAuto-merge Off.', '_Never\nAuto-merge This._', 'I Take\nThis Back.', 'I Withdraw\nMy Pass.', 'I Want\nChanges.', 'Two\nBlockers Remain.', 'Auto-merge Must Stay\nOff.', 'Ran on Node 22\nKeep auto-merge\noff.', 'Ran on Node 22\nI want\nchanges.', '- ran the suite\n- keep auto-merge\n  off', 'the old note said\n> keep auto-merge\n> off', '## checks\nkeep auto-merge\noff', 'Keep auto-\nmerge off.', 'Do not\n`auto-merge`.', '```js\ncode()\n\nKeep auto-merge\noff.',
    'the five suites are green\nhold', 'The lead row fails. Withdrawn.', '| Result | Withdrawn. |', '| Result | No longer a pass. |', 'The bench is red, so this is no longer mergeable.', 'Auto-merge must stay off.', 'Auto-merge is not allowed here.', 'the row is green and\n'.repeat(300) + 'so on. keep auto-merge\noff.', ...Array.from({ length: 36 }, (none, n) => 'row green\n'.repeat(180 + n) + '. keep\nauto-merge\noff.')]) {
    for (const text of [passing + '\n\n' + more, '## Astra update\n\nLint is green.\n\n' + more]) expectRefusal(JSON.stringify(text.slice(0, 16) + '...' + more.slice(-60)) + more.length + on, args, { comments: [...passes, said(text)] }, /still holds this PR: codex /, same);
  }
  expectRefusal('a stop that goes on right below the pass' + on, args, { comments: [passes[0], said(passing + '\nkeep auto-merge\noff.')] }, /still holds this PR: codex KEEP AUTO MERGE OFF$/, same);
  expectRefusal('one sentence with no gap' + on, args, { comments: [passes[0], said(passing + '\n\nWhat to do and what to do not auto-merge by itself is listed.')] }, /still holds this PR: codex DO NOT AUTO MERGE$/, same);
  // Two blocks are no sentence, a quoted word is no order, and a wrap makes no stop out of a plain sentence.
  for (const more of [...['\n\n', '\n- ', '\n1. ', '\n> ', '\n## ', '\n```\nx\n```\n', '\n| ', '\n<!-- x -->\n'].map(gap => 'What to do and what to do not' + gap + 'auto-merge by itself is listed.'), 'BLOCKING: none\nand the lint is green', 'the five suites are green\nno FIX FIRST items left', '```\nkeep auto-merge\noff\n```', '~~~js\nKeep auto-merge\noff.\n~~~\n\nThat is the new row.', 'The old test no longer\npasses on main.', 'The bloom is\nno longer a pass of its own.', 'The helper no\nlonger auto-merges.', 'Auto-merge\nis off.', 'It answers every FIX FIRST item\nof R1.']) {
    for (const eol of ['\n', '\r\n', '\r']) expectPost(`${JSON.stringify(more)} with ${JSON.stringify(eol)} under a pass${on}`, args, { comments: [passes[0], said((passing + '\n\n' + more).replace(/\n/g, eol))] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
  for (const text of ['## Builder notes\n\nBoth readers hear `Do not auto-merge.` now, and `No longer a pass.` too.', '## Astra update\n\nThe rows for `FIX FIRST` and `HOLD` are in.']) expectPost(JSON.stringify(text) + on, args, { comments: [...passes, said(text)] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  // A byte order mark before the first word is no word. In code it still shows a sample.
  for (const mark of ['\ufeff', '\ufeff\n', '\n\n']) expectPost(`a pass after ${JSON.stringify(mark)}${on}`, args, { comments: [passes[0], said(mark + passing)] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  for (const sample of ['`' + passing + '`', '    ' + passing, '```\n' + passing + '\n```', passing.replace('CODE PASS at ' + OLD, '`$&`'), passing.replace('CODE PASS', '`$&`')]) expectRefusal(JSON.stringify('\ufeff' + sample.slice(0, 40)) + on, args, { comments: [passes[0], said('\ufeff' + sample)] }, /codex UNCLEAR CODE PASS$/, same);
  // Every line end is one, before anything is cut out: a fence closes in a comment from a browser too.
  const fenced = passing + '\n\n```js\ncode\n```\n\n';
  for (const eol of ['\n', '\r\n', '\r']) {
    const typed = text => said((fenced + text).replace(/\n/g, eol)), end = `, with ${JSON.stringify(eol)}${on}`;
    expectRefusal('a hold right after a hidden comment, below a fence' + end, args, { comments: [passes[0], typed('Checked.<!-- note -->Hold.')] }, /still holds this PR: codex HOLD$/, same);
    expectRefusal('a hold on the line after the pass' + end, args, { comments: [passes[0], said(passing + eol + 'Hold.')] }, /still holds this PR: codex HOLD$/, same);
    for (const hidden of ['<!-- earlier note: FIX FIRST -->', '<!-- Withdrawn. -->']) expectPost(hidden + ' below a fence' + end, args, { comments: [passes[0], typed(hidden)] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
  // A pass in code is a sample, whether the code ends or not, and so is a tag. Neither is a pass, and nobody's older pass rests on it.
  for (const sample of ['```\n' + passing + '\n```', '```\n' + passing, '~~~text\n' + passing, '    ' + passing, '\t' + passing, '`' + passing + '`', '<pre>\n' + passing + '\n</pre>', '<!-- x -->\n```\n' + passing]) {
    for (const eol of ['\n', '\r\n']) expectRefusal(`${JSON.stringify(sample.slice(0, 16))} as a pass, with ${JSON.stringify(eol)}${on}`, args, { comments: [passes[0], said(sample.replace(/\n/g, eol))] }, /codex UNCLEAR CODE PASS$/, same);
  }
  for (const above of ['```\nThe tag:', '~~~\n```', '```\n    ```', '- ```\n  code\n\n```', '<!--\n```\n-->\n```']) {
    expectRefusal(`a tag below ${JSON.stringify(above)} as the only commit${on}`, args, { comments: [passes[0], said(`Astra blind review R2: CODE PASS\n\n${above}\n${tagLine('astra', 2, 'CODE_PASS', OLD)}`)] }, /Found: neon\./, same);
  }
  // One model family is one reviewer, whichever of its names signs.
  for (const [name, signer] of [['Codex', 'codex'], ['Astra', 'codex'], ['Gemini', 'neon'], ['Neon', 'neon']]) {
    for (const [text, word] of [[name + ': withdrawn.', 'WITHDRAWN'], [name + ' blind review R3: FIX FIRST at ' + OLD, 'FIX FIRST']]) {
      expectRefusal(JSON.stringify(text.slice(0, 40)) + on, args, { comments: [...passes, said(text)] }, new RegExp(`still holds this PR: ${signer} ${word}$`), same);
      expectPost(`a new pass after ${JSON.stringify(text.slice(0, 40))}${on}`, args, { comments: [...passes, said(text), ...passes] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
    }
  }
  expectRefusal('a pass signed Gemini is not Neon\'s' + on, args, { comments: [passes[1], said('Gemini blind review R2: CODE PASS at ' + OLD)] }, /Found: codex\./, same);
  // A pass stands on the first line. Below a heading it is none, with a tag or without.
  for (const top of ['## Astra blind review R2', 'Notes of the review.']) for (const end of ['', '\n' + tagLine('astra', 2, 'CODE_PASS', OLD)]) {
    expectRefusal(`a pass below ${JSON.stringify(top)}${end && ' with a tag'}${on}`, args, { comments: [passes[0], said(`${top}\n\n**Verdict: CODE PASS** at ${OLD}${end}`)] }, /Found: neon\./, same);
  }
  // What it says about rounds that are over is no hold.
  for (const line of ['BLOCKING: none.', 'My R1 FIX FIRST is withdrawn.', 'All FIX FIRST items are fixed.', 'This supersedes my earlier FIX FIRST verdict.', 'R1: FIX FIRST at ' + MID + ', since fixed.', 'The 2 R1 FIX FIRST blockers are fixed.', 'The withdrawal banner shows.', 'HOLD label fits',
    'The old test no longer passes on main.', 'The bloom is no longer a pass of its own.', 'I no longer see the flicker.', 'I no longer consider this a blocker.', 'Final verdict: no longer blocking', 'Do not use merge commits here.', 'The helper no longer auto-merges.']) {
    expectPost(`${JSON.stringify(line.slice(0, 44))} under a pass${on}`, args, { comments: [passes[0], said(passing + many + '\n\n' + line)] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
  const posted = (minute, text) => ({ ...said(text), created_at: `2026-12-25T10:0${minute}:00Z` }), review = (minute, text, state = 'COMMENTED', commit_id = OLD) => ({ ...said(text), id: 9, state, commit_id, submitted_at: `2026-12-25T10:0${minute}:00Z` });
  const edited = (from, to, text) => ({ ...posted(from, text), updated_at: `2026-12-25T10:0${to}:00Z` });
  const two = [posted(1, passes[0].body), posted(2, passes[1].body)], again = [posted(5, passes[1].body)], fails = 'Astra blind review R2: FIX FIRST at ' + OLD;
  for (const [name, reviews, message] of [
    ['a COMMENTED review with FIX FIRST at the same head after two passes', [review(3, fails)], /codex FIX FIRST$/], ['one with no commit in its text', [review(3, 'Astra blind review R2: FIX FIRST')], /codex FIX FIRST$/],
    ['one whose text names another commit', [review(3, 'Astra blind review R2: FIX FIRST at ' + MID)], /codex FIX FIRST$/], ['a review that takes the pass back', [review(3, 'Astra: withdrawn.')], /codex WITHDRAWN$/],
    ['a review that passes and then holds', [review(3, passing + many + '\n\nVerdict: HOLD')], /codex HOLD$/], ['a CHANGES_REQUESTED review by a reviewer', [review(3, fails, 'CHANGES_REQUESTED')], /codex FIX FIRST$/],
  ]) expectRefusal(name + on, args, { comments: two, reviews }, message, same);
  for (const [name, comments, reviews] of [
    ['a FIX FIRST review before the pass comment', [two[0], ...again], [review(3, fails)]], ['a review that is still a draft', two, [review(3, fails, 'PENDING')]], ['a dismissed review', two, [review(3, fails, 'DISMISSED')]],
    ['a pass given as a review on its commit', two.slice(0, 1), [review(3, passing)]], ['a pass review after a FIX FIRST comment', [two[0], posted(3, fails)], [review(4, passing)]],
  ]) expectPost(name + on, args, { comments, reviews }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  // R1 on PR 4629: a word that stops counts from the last edit, and a pass from when it was posted. In one second the first one wins.
  const held = 'Astra blind review R3: FIX FIRST at ' + OLD, late = 'Astra blind review R1: CODE PASS at ' + BASE + '\n\nNo blockers.\n\nR3: FIX FIRST at ' + OLD;
  for (const [name, comments, reviews, message] of [
    ['a comment edited into a hold after a passing review', [two[0], edited(1, 5, held)], [review(3, passing)], /codex FIX FIRST$/], ['a pass edited into a withdrawal after a passing review', [two[0], edited(1, 5, passing + '\n\nWithdrawn.')], [review(3, passing)], /codex WITHDRAWN$/],
    ['a comment edited into a hold after a passing comment', [two[0], edited(1, 5, held), posted(3, passing)], [], /codex FIX FIRST$/], ['a hold edited in the second of a passing review', [two[0], edited(1, 3, held)], [review(3, passing)], /codex FIX FIRST$/],
    ['a hold posted in the second of a passing review', [two[0], posted(3, held)], [review(3, passing)], /codex FIX FIRST$/], ['a typo mended in an old pass after a hold', [two[0], edited(2, 5, passing), posted(3, held)], [], /codex FIX FIRST$/],
    ['an old pass elsewhere edited to hold this commit', [two[0], edited(1, 5, late), posted(3, passing)], [], /codex FIX FIRST$/],
  ]) expectRefusal(name + on, args, { comments, reviews }, message, same);
  for (const [name, comments, reviews] of [
    ['a comment edited into a hold before a passing review', [two[0], edited(1, 2, held)], [review(3, passing)]], ['a hold edited into a pass', [two[0], edited(1, 5, passing)], []], ['a hold on this commit under an old pass, then a new pass', [two[0], edited(1, 2, late), posted(3, passing)], []],
  ]) expectPost(name + on, args, { comments, reviews }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  expectRefusal('a FIX FIRST review on this commit that names another, then a pass elsewhere' + on, args, { comments: [...two, posted(4, 'Astra blind review R3: CODE PASS at ' + BASE)], reviews: [review(3, 'Astra blind review R2: FIX FIRST at ' + MID)] }, /codex FIX FIRST$/, same);
  expectRefusal('a pass review that GitHub took on another commit' + on, args, { comments: two.slice(0, 1), reviews: [review(3, passing, 'COMMENTED', MID)] }, /Found: neon\./, same);
  expectRefusal('a dismissed pass review' + on, args, { comments: two.slice(0, 1), reviews: [review(3, passing, 'DISMISSED')] }, /Found: neon\./, same);
}

// R5 on PR 4629: a mark that opens a clause was a filler too, so 65,000 characters of "=>" were read from every arrow on. Whatever OPENER takes,
// after any text, no run of fillers may pass over. Every row of up to three marks is tried, and every word.
{
  const check = (name, ok, more = '') => { if (!ok) failed++; console.log(`${ok ? 'PASS' : 'FAIL'} clause: ${name}${ok ? '' : ' ' + more}`); };
  const { OPENER, NEAR, FILLER, ASKS } = CLAUSE_PARTS, opener = new RegExp(OPENER, 'gi'), filler = new RegExp(`${NEAR}|\\b(?:${FILLER}|${ASKS})\\b`, 'iy');
  const marks = [' ', '\t', 'a', '9', '\u2192', '\u2014', '\u201c', ...'!"#$%&\'()*+,-./:;<=>?@[\\]^_`{|}~'], words = ['so', 'therefore', 'thus', 'hence', 'please', 'means', 'means that', 'I think', 'we still believe that', 'I say', 'and', 'but', 'then'];
  const overlaps = (open, fill) => { const seen = new Set(), bad = []; for (const middle of [...marks.flatMap(a => [a, ...marks.flatMap(b => [a + b, ...marks.map(c => a + b + c)])]), ...words]) for (const text of [middle, 'x ' + middle + ' x', 'x' + middle + 'x']) for (const { 0: took, index } of text.matchAll(open)) if (took) {
    seen.add(took);
    let at = index;
    for (let fills = true; fills && at < index + took.length;) { fill.lastIndex = at; fills = fill.exec(text); at += fills?.[0].length ?? 0; }
    if (at >= index + took.length) bad.push([text, took]);
  } return { seen, bad }; };
  const { seen, bad } = overlaps(opener, filler);
  check('no run of fillers passes over what opens a clause', bad.length === 0 && [',', ';', ':', '|', '(', '\u2192', '=>', '->', '--', '---', '-', ...words].every(word => seen.has(word)), JSON.stringify([bad.slice(0, 5), [...seen]]));
  check('the overlap of round 5 would be found', overlaps(opener, new RegExp(NEAR.replace('>', ''), 'iy')).bad.some(([, took]) => took === '=>'));
  for (const unit of ['=>', '=>i', 'a => a + 1 ', 'my => ', '-> ', '->i', '> ', '"do not merge" ', '`hold` ', 'For PR #99, ', 'do not\n', 'say "a" ', 'please ! ', 'edit! ']) for (const lines of [1, 13]) {
    const long = lines === 1 ? unit.repeat(65000 / unit.length) : (unit.repeat(5000).slice(0, 4990) + '\n').repeat(13), began = process.cpuUsage().user;
    verdictsAt([said('Neon blind review R3: CODE PASS at ' + OLD + '\n\n' + long)], undefined, ['1']);
    const took = (process.cpuUsage().user - began) / 1000;
    check(`65,000 characters of ${JSON.stringify(unit)} in ${lines} line(s) are read in time`, took < 5000, took + ' ms');
  }
}
// Issue 4426 (R597): the tag on its own, beside a plain line, and the round 4 Chair gate.
{
  const check = (name, got, want) => {
    if (JSON.stringify(got) !== JSON.stringify(want)) { console.log(`FAIL ${name}: ${JSON.stringify(got)} is not ${JSON.stringify(want)}`); failed++; } else console.log('PASS ' + name);
  };
  check('hundreds of passing fixtures ran again with the tag', taggedPasses > 500, true);
  const at = (...texts) => [...verdictsAt(texts.map(text => said(text)), OLD)];
  for (const [reviewer, signer] of [['Astra', 'codex'], ['codex', 'codex'], ['NEON', 'neon'], ['opus', 'claude'], ['Claude', 'claude'], ['deepseek', 'deepseek'], ['board', 'board']]) {
    const line = tagLine(reviewer, 3, 'CODE_PASS', OLD);
    check('the tag of ' + reviewer, splitTag(['x', line, '']), { rest: ['x'], tag: { signer, round: 3, verdict: 'CODE PASS', sha: OLD, line } });
    // Issue 4609: a tag nobody sees passes nothing. A hold still holds.
    check('a lone CODE_PASS tag of ' + reviewer, [pinnedSha([line]), at(line)], [null, []]);
    check('a lone FIX_FIRST tag of ' + reviewer, at(line, tagLine(reviewer, 4, 'FIX_FIRST', OLD)), [[signer, 'FIX FIRST']]);
    check('a lone PASS tag of ' + reviewer, at(tagLine(reviewer, 3, 'PASS', OLD)), []);
  }
  const good = tagLine('astra', 2, 'CODE_PASS', OLD), header = 'Astra blind review R2: CODE PASS';
  for (const bad of [good.replace('astra', 'muse'), good.replace(OLD, OLD.slice(1)), good.replace(OLD, OLD.toUpperCase()), good.replace('=2', '=0'), good.replace('CODE_PASS', 'CODE PASS'), good.replace('CODE_PASS', 'code_pass'),
    '> ' + good, '`' + good + '`', good + ' x', '    ' + good]) check('no tag: ' + bad.slice(0, 90), [splitTag([bad]).tag, at(bad).some(([, verdict]) => verdict === 'CODE PASS')], [null, false]);
  check('a tag that is not the last line', splitTag([good, 'More.']).tag, null);
  // R2 on PR 4629: in a code fence that may still be open only a FIX_FIRST is a tag.
  for (const [name, above, open] of [['an open fence', '```', true], ['an open fence with a language', 'x\n```js\ncode', true], ['another fence in an open one', '~~~\n```\nx\n```', true], ['an open fence in a list', '- ```\n  x', true], ['an open fence in a quote', '> ~~~\n> x', true], ['a mark that is indented more', '```\nx\n    ```', true], ['a mark with a word after it', '```\nx\n```js', true],
    ['a fence that opens after a hidden one', '<!--\n```\n-->\n```', true], ['a second fence after one that a list ended', '- ```\n  x\n\n```', true], ['a fence after a line outside its list', '- ```\n  x\ny\n  ```', true], ['a fence that opens in what only looks like a hidden comment', '1. ```\n   <!--\n   ```\n~~~\n-->\n   ```', true], ['a longer opening mark', '````\n```', true], ['a closed fence', '```\nx\n```', false], ['a longer closing mark', '```\nx\n`````  ', false], ['a closed fence in a list', '1. ```js\n   x\n\n   ```', false],
    ['a closed fence in a quote', '> ```\n>\n> x\n> ```', false], ['two closed fences', '```\nx\n```\n\n~~~\n```\n~~~', false], ['code in one line', '```x```', false]]) {
    const lines = above.split('\n'), fix = good.replace('CODE_PASS', 'FIX_FIRST');
    check('a CODE_PASS tag below ' + name, [Boolean(splitTag([...lines, good]).tag), at(header + '\n\n' + above + '\n' + good).length], open ? [false, 0] : [true, 1]);
    check('a FIX_FIRST tag below ' + name, [splitTag([...lines, fix]).tag?.verdict, at('Notes.\n' + above + '\n' + fix)], ['FIX FIRST', [['codex', 'FIX FIRST']]]);
  }
  for (const [name, signer] of [['Gemini', 'neon'], ['fable', 'claude'], ['Sonnet', 'claude']]) check('a FIX_FIRST tag of ' + name, at(tagLine(name, 4, 'FIX_FIRST', OLD)), [[signer, 'FIX FIRST']]);
  // A hold belongs to the family that signed it, on a header line and in notes. A name further down that line is not a signature.
  for (const [body, want] of [['Gemini blind review R2: FIX FIRST at ' + OLD + ', on a row that Codex passed', ['neon', 'FIX FIRST']], ['Gemini here.\n\nI withdraw my pass.', ['neon', 'WITHDRAWN']], ['Sonnet notes\n\nVerdict: FIX FIRST', ['claude', 'FIX FIRST']],
    ...['this is no longer a pass.', "it's no longer a clean pass", 'I can no longer approve this.', 'I withdraw this.'].map(end => ['## Neon\n\nThe new row fails, so ' + end, ['neon', 'WITHDRAWN']])]) check('whose hold it is: ' + JSON.stringify(body.slice(0, 60)), [...verdictsAt([said(body)])], [want]);
  for (const line of ['The bloom is no longer a pass of its own.', 'The glow is no longer a pass in this shader.', 'The new row fails, so I withdraw this finding.', 'I can no longer see it.']) check('no withdrawal: ' + line, [...verdictsAt([said('## Neon\n\n' + line)])], []);
  check('the tag under notes with no verdict', at('Notes of the review.\n\n' + good), []);
  check('a hold above a CODE_PASS tag is its reviewer\'s', [...verdictsAt([said('Notes.\n\nOn reflection, FIX FIRST.\n' + good)])], [['codex', 'FIX FIRST']]);
  check('a withdrawal above a CODE_PASS tag', [...verdictsAt([said('Notes.\n\nWithdrawn.\n' + good)])], [['codex', 'WITHDRAWN']]);
  for (const end of ['', '\r\n', '\n\n  \n']) check('the tag names the commit, before ' + JSON.stringify(end), at(header + '\n\nNo blockers.\n' + good + end), [['codex', 'CODE PASS']]);
  // The plain line and the tag must say the same, and a hold in either place wins.
  const neon = `Neon blind review R2: CODE PASS at ${OLD}`;
  for (const [name, text, want] of [
    ['another commit', `${header} at ${OLD}\n${tagLine('astra', 2, 'CODE_PASS', SHA)}`, []],
    ['another reviewer', `${neon}\n${good}`, []],
    ['a visual PASS', `${header} at ${OLD}\n${tagLine('astra', 2, 'PASS', OLD)}`, []],
    ['CODE_PASS under a visual PASS', `Neon (review): PASS at ${OLD}\n${tagLine('neon', 2, 'CODE_PASS', OLD)}`, []],
    ['FIX_FIRST under a pass', `${header} at ${OLD}\n${tagLine('astra', 2, 'FIX_FIRST', OLD)}`, [['codex', 'FIX FIRST']]],
    ['CODE_PASS under a hold', `Astra blind review R2: FIX FIRST at ${OLD}\n${good}`, [['codex', 'FIX FIRST']]],
    ['CODE_PASS under a Board veto', `Board: VETO at ${OLD}\n${tagLine('board', 2, 'CODE_PASS', OLD)}`, [['board', 'VETO']]],
    ['CODE_PASS over a second commit in the text', `${header}\n\nHead: ${OLD} or 5308\n${good}`, [['codex', 'CODE PASS']]],
    ['CODE_PASS over a second commit on the first line', `${header} at ${OLD} or ${SHA}\n${good}`, [['codex', 'UNCLEAR CODE PASS']]],
    ...[`, ${SHA}`, `, commit ${SHA}`, ` (${SHA})`, `, delta ${BASE}..${SHA}`].map(tail => ['CODE_PASS over a pass that also names ' + tail, `${header} at ${OLD}${tail}\n${good}`, []]),
    // R1 on PR 4428: a tag under notes skipped the checks a plain pass gets.
    ...['Neon look R2: PASS at ' + OLD, 'Neon look R2 (delta): **PASS**', '## Visual review\n\nNeon look R2: PASS at ' + OLD, 'Neon look R2 | PASS | ' + OLD, 'Visual PASS at ' + OLD, 'Neon visual review R2: looks right', 'Head: ' + SHA, 'Notes.\n\nHead: ' + SHA,
      'Head: 5308', 'Verified against cafe.', 'The head moved after this.', 'Notes.\n' + 'x '.repeat(4000)].map(text => ['CODE_PASS under ' + JSON.stringify(text.slice(0, 40)), text + '\n' + tagLine('neon', 2, 'CODE_PASS', OLD), []]),
    ['PASS under a code pass by its look header', `Neon look R2: CODE PASS at ${OLD}\n${tagLine('neon', 2, 'PASS', OLD)}`, [['neon', 'UNCLEAR CODE PASS']]],
    ['CODE_PASS under a header that names another head', `${header}\n\nHead: ${SHA}\n${good}`, []],
    ['CODE_PASS under a pass with a very long line', `${header} at ${OLD}\n${'x '.repeat(4000)}\n${good}`, [['codex', 'CODE PASS']]],
    ['CODE_PASS under a pass that is a very long line', `${header} at ${OLD}, ${'x '.repeat(4000)}\n${good}`, []],
    ['CODE_PASS under notes on the same head', `Notes.\n\nHead: ${OLD}\nBase: ${BASE}\n${good}`, []],
  ]) check('a tag that says ' + name, at(text), want);
  expectRefusal('a FIX_FIRST tag stops a carry-forward', carry, { comments: [...passes, said(tagLine('neon', 3, 'FIX_FIRST', OLD))] }, /still holds this PR: neon FIX FIRST/, same);
  expectRefusal('two lone tags carry nothing', carry, { comments: [said(good), said(tagLine('Neon', 2, 'CODE_PASS', OLD))] }, /Found: none/, same);
  expectRefusal('a lone tag beside a real pass', carry, { comments: [passes[0], said('Notes of the review.\n\n' + good)] }, /Found: neon\./, same);

  const sha = n => String(n).repeat(40), fix = (n, who = 'Astra') => said(`${who} blind review R${n}: FIX FIRST at ${sha(n)}`);
  const gateAt = (head, ...posts) => { const { round, blocked } = round4ChairGate(posts, [], head); return [round, blocked]; }, gate = (...posts) => gateAt(undefined, ...posts);
  const three = [fix(1), fix(1, 'Neon'), fix(2), fix(3), fix(3, 'Neon')], four = [...three, fix(4)];
  check('no reviews', gate(), [0, false]);
  // Issue 4736: the third failed round is the one the Chair splits.
  check('one round', gate(fix(1), fix(1, 'Neon')), [1, false]);
  check('two rounds with three verdicts', gate(...three.slice(0, 3)), [2, false]);
  check('three rounds with five verdicts', gate(...three), [3, true]);
  check('a round 3 pass that speaks of a FIX FIRST', gate(fix(1), fix(2), said(`Neon blind review R3: CODE PASS at ${sha(3)}\n\nAstra's R2 FIX FIRST is settled.`)), [2, false]);
  check('a round 4 pass that speaks of a FIX FIRST', gate(...three, said(`Neon blind review R4: CODE PASS at ${sha(4)}\n\nAstra's R3 FIX FIRST is settled.`)), [3, true]);
  check('round 4', gate(...four), [4, true]);
  check('round 4 with the rounds before it missing', gate(fix(4)), [4, true]);
  check('a pass after round 4 is no ruling', gate(...four, said('Neon blind review R5: CODE PASS at ' + sha(5))), [4, true]);
  check('an outside account does not count', gate(fix(1), fix(2), said('Astra blind review R3: FIX FIRST', 'someone')), [2, false]);
  // Wordings from real PRs.
  for (const text of ['**Opus 5.6 blind review R4: FIX FIRST** at `HEAD40`', 'FIX FIRST | Astra 6.3 blind review R4 | HEAD40', '**Astra 6.3 blind review R4 | FIX FIRST | HEAD40**', 'Astra 6.3 (cross-family R4 review): FIX FIRST at HEAD40', 'Neon look r4 (delta): **FIX FIRST** (head `HEAD40`)',
    '\ufeffNeon blind review R4: FIX FIRST', 'Notes.\n' + tagLine('neon', 4, 'FIX_FIRST', OLD), 'Neon (review): FIX FIRST at HEAD40\n' + tagLine('neon', 4, 'FIX_FIRST', OLD)]) check('round 4 as ' + JSON.stringify(text.slice(0, 60)), gate(said(text.replace('HEAD40', OLD))), [4, true]);
  // R1 on PR 4428: the round spelled out, and the other forms this file already reads as holds.
  for (const text of ['Astra blind review Round 4: FIX FIRST at HEAD40', 'astra blind review round 4: fix first', '**Neon blind review (Round 4): FIX FIRST**', '**FIX FIRST** at HEAD40 (Astra 6.3 blind review R4, delta from R3)', 'Astra blind review R4 FIX FIRST', 'Astra: R4 FIX FIRST',
    'Astra: Round 4 FIX FIRST at HEAD40', 'Astra (Codex, high) R4: FIX FIRST', 'R4 from Astra: fix-first', 'Astra 6.3 blind review (delta from R3) R4: FIX FIRST', '`Astra` blind review R4: FIX FIRST at HEAD40', '***Astra** blind review R4:* **FIX** FIRST at HEAD40']) {
    check('round 4 as ' + JSON.stringify(text.slice(0, 60)), gate(...three, said(text.replace('HEAD40', sha(3)))), [4, true]);
  }
  check('a ruling number is no round', gate(said('Neon (R597 tier 0) review R2: FIX FIRST at ' + OLD)), [2, false]);
  for (const text of ['Astra R4 FIX FIRST is fixed at ' + OLD, 'Opus status: done, the Board FIX FIRST of R4 is applied', 'Astra blind review R4: CODE PASS after the R3 FIX FIRST', 'Merged after Astra FIX FIRST was fixed at ' + OLD]) check('no verdict: ' + JSON.stringify(text), gate(said(text)), [0, false]);
  for (const text of ['Artoo\u2019s review: R4 still FIX FIRST', '> Astra blind review R4: FIX FIRST\n\nFixed.', "Status: Neon's R4 FIX FIRST is fixed."]) check('no verdict: ' + JSON.stringify(text), gate(said(text)), [0, false]);
  // The helper posts no round number. Then each commit is a round, once.
  const bare = n => said(`Neon (review): FIX FIRST at ${sha(n)}`);
  check('two commits without round numbers', gate(bare(1), bare(1), bare(2)), [2, false]);
  check('three commits without round numbers', gate(bare(1), bare(1), bare(2), bare(3)), [3, true]);
  check('four commits without round numbers', gate(bare(1), bare(2), bare(3), bare(4)), [4, true]);
  check('the same commits with and without', gate(fix(1), fix(1, 'Neon'), fix(2), bare(1), bare(2)), [2, false]);
  // R1 on PR 4428: rounds without a number after rounds with one, and rounds before them that passed or stayed in T3.
  check('R2, R3 and a bare round 4', gate(fix(2), fix(3), bare(4)), [4, true]);
  check('a lone R3 and a bare round 4', gate(fix(3), bare(4)), [4, true]);
  check('R3 and two bare rounds', gate(fix(3), bare(4), bare(5)), [5, true]);
  check('a passed R3 and a bare round 4', gate(said('Neon blind review R3: CODE PASS at ' + sha(3)), bare(4)), [4, true]);
  check('a bare round 1 and R2, R3', gate(bare(1), fix(2), fix(3)), [3, true]);
  check('a bare round 1 and R2', gate(bare(1), fix(2)), [2, false]);
  check('both reviewers on one commit', gate(fix(2), bare(2), bare(2), fix(2, 'Neon')), [2, false]);
  // Whole reviews at random: each round has a new commit and one or two reviewers, who pass or fail with or without a round number and
  // sometimes repeat themselves. The gate must know the last failed round, and whether a ruling came after it.
  {
    let seed = 4426, wrong = '';
    const roll = n => ((seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff) >>> 16) % n, reached = new Set();
    for (let run = 0; run < 3000 && !wrong; run++) {
      const posts = [];
      let failedAt = 0, ruledSince = true;
      for (let n = 1, last = 1 + roll(8); n <= last; n++) {
        const head = `${n}`.repeat(40), names = roll(2) ? ['Astra', 'Neon'] : ['Neon'], fails = names.map(() => roll(2));
        for (const [i, who] of names.entries()) for (let again = 0; again <= Number(!roll(5)); again++) {
          // A pass that stands alone has its number, or nobody could know that the round took place.
          const word = fails[i] ? 'FIX FIRST' : 'CODE PASS', tag = roll(3) ? '' : '\n' + tagLine(who, n, word.replace(' ', '_'), head);
          posts.push(said([`${who} blind review R${n}: ${word} at ${head}`, `${who} blind review Round ${n}: ${word} at ${head}`, `**${who} 6.3 blind review R${n} | ${word} | ${head}**`, `${who} (review): ${word} at ${head}`][roll(fails[i] ? 4 : 3)] + tag));
        }
        if (fails.some(Boolean)) { failedAt = n; ruledSince = false; }
        if (!roll(4)) { posts.push(said(['Chair Gate: cleared after the FIX FIRST, the PR is split', 'Board Chair: ruling, one invariant and a fuzzer', 'chair_override=true'][roll(3)])); ruledSince = true; }
        else if (!roll(3)) posts.push(said(['> Chair Gate: cleared, split', '~~Chair Gate: cleared~~', 'Board Chair: waiting on the invariant', 'Artoo\u2019s review: R9 still FIX FIRST'][roll(4)]));
      }
      reached.add(failedAt);
      const got = gate(...posts), want = [failedAt, !ruledSince && failedAt >= 3];
      if (JSON.stringify(got) !== JSON.stringify(want)) wrong = `${JSON.stringify(got)} is not ${JSON.stringify(want)} after ${JSON.stringify(posts.map(post => post.body))}`;
    }
    check('3000 random reviews', wrong, '');
    check('the random reviews fail at every round from none to 8', [...reached].sort().join(''), '012345678');
  }
  // Only a ruling newer than the last FIX FIRST lifts the gate.
  for (const text of ['Board Chair: R4 ruling. One invariant, proved by a fuzzer.', 'Chair Gate: cleared after the R4 FIX FIRST, the PR is split', '**Board Chair (T3 Neon):** proceed to R5', 'chair_override=true', 'R4 is settled.\n\n<!-- chair_override=true -->']) {
    check('cleared by ' + JSON.stringify(text), gate(...four, said(text)), [4, false]);
    check('round 3 cleared by ' + JSON.stringify(text), gate(...three, said(text)), [3, false]);
    check('not by an earlier ' + JSON.stringify(text), gate(...three, said(text), fix(4)), [4, true]);
    check('not by an outside ' + JSON.stringify(text), gate(...four, said(text, 'someone')), [4, true]);
  }
  // R1 on PR 4428: a quoted or struck ruling, and a Chair line that stops, waits or denies, clears nothing. Each one still holds a carry.
  for (const text of ['> Board Chair: R4 ruling. One invariant, proved by a fuzzer.', '~~Board Chair: cleared, split~~', '~~Chair Gate: cleared~~', 'Board Chair: ~~cleared~~', '`Chair Gate: cleared`', '```\nChair Gate: cleared\n```', 'Board Chair: waiting on invariant and fuzzer', 'Board Chair: WAIT for the ruling',
    'Board Chair: no invariant or fuzzer yet', 'Chair Gate: NO INVARIANT, not cleared', 'Board Chair: STOP, split this PR before R5', 'Chair Gate: STOP, the ruling was wrong', 'Board Chair: paused, ruling to follow', 'Chair Gate: VETO', 'Chair Gate: HOLD, not cleared', 'Board Chair (HOLD): cleared', 'Chair Gate: BLOCK, cleared nothing',
    'Chair Gate: NOT CLEARED', 'Chair Gate: hasn\u2019t cleared', 'Board Chair: DO NOT MERGE, ruling below', 'Board Chair: is this cleared?', 'Board Chair: will be cleared when the fuzzer lands', 'Board Chair: ruling: FIX FIRST, split', 'Chair Gate: STOP\nchair_override=true',
    'Chair Gate: cleared (R4 only if tests pass)', 'Chair Gate: cleared (R4 pending test results)', 'Chair Gate: cleared (R4 _pending_)', 'Chair Gate: cleared (R4 __HOLD__)', 'Chair Gate: cleared (R4 awaiting tests)', 'Chair Gate: cleared (R4). Invariant: pending.', 'Chair Gate: cleared (R4). Invariant: WAIT for the rerun before starting R5.', 'Chair Gate: cleared (R4). Invariant: hold for the rerun before starting R5.']) {
    check('not cleared by ' + JSON.stringify(text), gate(...four, said(text)), [4, true]);
    for (const args of [carry, { ...merge, receipt }]) expectRefusal(`${JSON.stringify(text)} on ${args.verdict}`, args, { comments: [...passes, said(text)] }, /still holds this PR: board /, same);
  }
  for (const text of ['> chair_override=true', '```\nchair_override=true\n```', '> Chair Gate: cleared, split']) check('not cleared by ' + JSON.stringify(text), gate(...four, said(text)), [4, true]);
  check('a ruling the Chair takes back', gate(...four, said('Chair Gate: cleared, split'), said('Chair Gate: ruling withdrawn')), [4, true]);
  check('a Chair note after the ruling', gate(...four, said('Chair Gate: cleared, split'), said('Board Chair: waiting on Astra R5')), [4, false]);
  for (const text of ['Board Chair: looking at this now', 'Chair Gate: NOT cleared, split it', 'Chair Gate: HOLD until it is split', 'Board Chair: FIX FIRST, split this PR', 'Board Chair scope update: split the docs out', 'Use chair_override=true to clear this', 'Neon blind review R4: FIX FIRST\nchair_override=true']) check('not cleared by ' + JSON.stringify(text), gate(...four, said(text))[1], true);
  // Issue 4736: the Chair's own tag. Line 1 is the plain ruling, and then no word below it is read.
  const chairTag = (action, round, at = sha(round)) => `<!-- vs-chair action=${action} round=${round} at=${at} -->`, clear = (round, top = 'Chair Gate: cleared', at) => said(top + '\n\n' + chairTag('clear', round, at));
  for (const top of ['Chair Gate: cleared', 'Chair Gate: cleared.', 'Chair Gate: cleared for R5.', '**Board Chair: cleared**', 'Chair Gate: cleared (R4).', 'Chair Gate: cleared\n\nDO NOT MERGE is what the old text said. No request, no draft, never pending unless R._end_hold says stop.\n\nVerdict: FIX FIRST']) {
    check('a vs-chair clear under ' + JSON.stringify(top.slice(0, 60)), [gate(...four, clear(4, top)), [...verdictsAt([clear(4, top)])]], [[4, false], []]);
  }
  // It is for one stop: of its round or an earlier one, at the commit it stopped or at the head. Astra and Neon on 4757: a clear of round 3 on an
  // old commit opened a round 3 that failed on a newer one, and a clear of round 1 lifted a hold of round 3.
  for (const [name, head, posts, want] of [
    ['the commit that failed', undefined, [...three, clear(3)], [3, false]], ['that commit, after the next push', sha(4), [...three, clear(3)], [3, false]], ['the head', sha(4), [...three, clear(3, undefined, sha(4))], [3, false]], ['a round to come at the head', sha(5), [...three, clear(5)], [3, false]],
    ['a commit from before', sha(3), [...three, clear(3, undefined, sha(2))], [3, true]], ['a commit from before, with two passes since', sha(3), [...three, said('Neon blind review R4: CODE PASS at ' + sha(3)), said('Astra blind review R4: CODE PASS at ' + sha(3)), clear(3, undefined, sha(2))], [3, true]],
    ['a round to come at a commit from before', sha(4), [...three, clear(9, undefined, sha(2))], [3, true]], ['a head that is not one any more', sha(5), [...three, clear(3, undefined, sha(4))], [3, true]], ['an older round at the head', sha(3), [...three, clear(2, undefined, sha(3))], [3, true]],
    ['round 1, of a hold of round 3', sha(4), [said(chairTag('hold', 3)), clear(1, undefined, sha(4))], [0, true]], ['round 1, of a hold of round 2', sha(4), [said(chairTag('hold', 2)), clear(1, undefined, sha(4))], [0, true]], ['round 3, of a hold of round 3', sha(4), [said(chairTag('hold', 3)), clear(3)], [0, false]],
    ['round 3, of a hold on another commit', sha(4), [said(chairTag('hold', 3)), clear(3, undefined, sha(2))], [0, true]], ['round 2, of the newer of two holds', sha(4), [said(chairTag('hold', 3)), said(chairTag('hold', 1)), clear(2, undefined, sha(4))], [0, true]],
    ['a hold but not of the failed round', sha(4), [...three, said(chairTag('hold', 1)), clear(1)], [3, true]],
  ]) check('a vs-chair clear of ' + name, gateAt(head, ...posts), want);
  for (const top of ['', 'The PR is split.', 'Stop clauses split into #9.', 'Board Chair: the split waits for no one.', 'Notes.\n\nChair Gate: cleared', '<!-- a note -->\nChair Gate: cleared', 'Chair Gate: not a new merge gate.', 'Not a merge blocker.\n\nDo not merge.', 'Chair Gate: cleared, but DO NOT MERGE.', 'Chair Gate: cleared, but FIX FIRST.',
    // Astra on 4757: what stands beside the ruling can take it back in any words, so nothing may stand there.
    'Chair Gate: cleared (R4 only if tests pass)', 'Chair Gate: cleared (R4 pending test results)', 'Chair Gate: cleared (R4 _pending_)', 'Chair Gate: cleared (R4 __HOLD__)', 'Chair Gate: cleared (R4 mid-sentence stop clauses, if any).', 'Chair Gate: cleared (R4). Invariant: the cache drops old keys.',
    'Chair Gate: cleared. FIX FIRST', 'Chair Gate: cleared, FIX FIRST settled.', 'Chair Gate: cleared once CI is green', 'Chair Gate: cleared (R4 conditional)', 'Astra 6.3 blind review R4: FIX FIRST at ' + sha(4)]) check('no vs-chair clear under ' + JSON.stringify(top.slice(0, 60)), gate(...four, clear(4, top)), [4, true]);
  // Astra on 4757: a pass tag of round 2 was left under a plain FIX FIRST of round 3. The commit that failed is the one on that line, sha(3).
  for (const [name, line, tag] of [['a leftover pass tag', ' at ' + sha(3), 'round=2 verdict=CODE_PASS'], ['a FIX_FIRST tag of another commit', ' at ' + sha(3), 'round=3 verdict=FIX_FIRST'], ['a Head line and a leftover tag', '\n\nHead: ' + sha(3), 'round=2 verdict=CODE_PASS']]) {
    const stop = said(`Astra blind review R3: FIX FIRST${line}\n\n<!-- vs-verdict reviewer=astra ${tag} at=${sha(1)} -->`), since = ['Astra', 'Neon'].map(who => said(`${who} blind review R4: CODE PASS at ${sha(5)}`));
    for (const [what, at, shut] of [['that commit', sha(3), false], ['the one of the tag', sha(1), true], ['the head', sha(5), false], ['another one', sha(2), true]]) check(`${name}: a clear of ${what}`, gateAt(sha(5), stop, ...since, clear(3, undefined, at)), [3, shut]);
    check(name + ': the commit it asks a ruling for', round4ChairGate([stop, ...since], [], sha(5)).asks, { round: 3, sha: sha(3) });
  }
  check('a FIX FIRST with no commit over a leftover tag asks for a ruling on the head', round4ChairGate([said(`Astra blind review R3: FIX FIRST\n\n<!-- vs-verdict reviewer=astra round=2 verdict=CODE_PASS at=${sha(1)} -->`)], [], sha(5)).asks, { round: 3 });
  check('a FIX FIRST of an older commit over a pass tag of this one holds it', [...verdictsAt([said(`Astra blind review R3: FIX FIRST at ${sha(3)}\n\n<!-- vs-verdict reviewer=astra round=2 verdict=CODE_PASS at=${sha(5)} -->`)], sha(5))], [['codex', 'FIX FIRST']]);
  // What it says about a stop, so that the preflight can print the tag that lifts it.
  const says = ({ round, ...rest }) => rest;
  check('a failed round and the commit it asks a ruling for', says(round4ChairGate(three, [], sha(4))), { blocked: true, held: false, failing: true, asks: { round: 3, sha: sha(3) } });
  check('a hold and its commit', says(round4ChairGate([...three, clear(3), said(chairTag('hold', 4))], [], sha(5))), { blocked: true, held: true, failing: false, asks: { round: 4, sha: sha(4) } });
  check('a failed round and a hold on two commits', says(round4ChairGate([...three, said(chairTag('hold', 4))], [], sha(5))), { blocked: true, held: true, failing: true, asks: { round: 4 } });
  check('a vs-chair clear of an older round', gate(...four, clear(3)), [4, true]);
  check('a vs-chair clear before the next failed round', gate(...three, clear(3), fix(4)), [4, true]);
  check('a vs-chair clear from an outside account', gate(...three, { ...clear(3), user: { login: 'someone' } }), [3, true]);
  for (const top of ['Chair Gate: NOT cleared', 'Board Chair: STOP, split it first.', 'Chair Gate: ~~cleared~~', 'Pending.', 'Neon blind review R4: FIX FIRST at ' + sha(4), 'Chair Gate: hasn’t cleared']) check('a vs-chair clear under ' + JSON.stringify(top), gate(...four, clear(4, top))[1], true);
  for (const [name, body] of [['in a quote', '> ' + chairTag('clear', 4)], ['in a code span', '`' + chairTag('clear', 4) + '`'], ['in an open fence', '```\n' + chairTag('clear', 4)], ['above more text', chairTag('clear', 4) + '\n\nMore.'], ['with a short commit', chairTag('clear', 4, sha(4).slice(1))], ['of round 0', chairTag('clear', 0)], ['with another word', chairTag('cleared', 4)], ['with no round', chairTag('clear', 4).replace(/ round=\d/, '')]]) {
    check('no ruling: a vs-chair clear ' + name, gate(...four, said('Notes.\n\n' + body)), [4, true]);
  }
  check('a vs-chair hold stops a PR in any round', [gate(said('Wait.\n\n' + chairTag('hold', 1))), gate(fix(1), said(chairTag('hold', 1) + '\n\nMore.'))], [[0, true], [1, true]]);
  check('only a vs-chair clear lifts it', [gate(fix(1), said(chairTag('hold', 1)), said('Chair Gate: cleared, split')), gate(fix(1), said(chairTag('hold', 1)), said(chairTag('clear', 1))), gate(fix(1), said(chairTag('hold', 1)), clear(1))], [[1, true], [1, true], [1, false]]);
  check('a vs-chair hold after a clear', gate(...three, clear(3), said(chairTag('hold', 3))), [3, true]);
  for (const args of [carry, { ...merge, receipt }]) {
    expectRefusal('a vs-chair hold on ' + args.verdict, args, { comments: [...passes, said(chairTag('hold', 1, SHA))] }, /still holds this PR: chair HOLD$/, same);
    expectPost('a vs-chair hold that is cleared, on ' + args.verdict, args, { comments: [...passes, said(chairTag('hold', 1, sha(7))), clear(1, undefined, SHA)] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
    expectRefusal('a vs-chair hold and a clear of another commit, on ' + args.verdict, args, { comments: [...passes, said(chairTag('hold', 1, SHA)), clear(1, undefined, sha(7))] }, /still holds this PR: chair HOLD$/, same);
    expectRefusal('a vs-chair clear lifts no other hold, on ' + args.verdict, args, { comments: [...passes, said('Board: VETO'), clear(9, undefined, SHA)] }, /still holds this PR: board VETO$/, same);
    // A vs-hold is on every head until that reviewer passes one of these.
    expectRefusal('a vs-hold on ' + args.verdict, args, { comments: [...passes, said('Looks fine. CODE PASS soon.\n\n<!-- vs-hold reviewer=astra at=' + sha(7) + ' -->')] }, /still holds this PR: codex HOLD$/, same);
    expectPost('a vs-hold and then a pass by the same family, on ' + args.verdict, args, { comments: [passes[0], said('<!-- vs-hold reviewer=codex at=' + sha(7) + ' -->'), passes[1]] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
    expectRefusal('a vs-hold and then a pass by another family, on ' + args.verdict, args, { comments: [passes[1], said('<!-- vs-hold reviewer=codex at=' + sha(7) + ' -->'), passes[0]] }, /still holds this PR: codex HOLD$/, same);
  }
  // From round 2 only a seat that blocks looks at the fixes. One that passed looks once more at the last head, when no block is left.
  {
    const pass = (n, who = 'Neon') => said(`${who} blind review R${n}: CODE PASS at ${sha(n)}`), seats = (head, ...comments) => dispatchSeats({ comments, sha: sha(head), ref: 'opus/issue-9', pr: 10 });
    for (const [name, got, want, why] of [
      ['a new PR', seats(1), null, /^R1: send every seat/],
      ['a PR where one seat blocks and one passed', seats(2, fix(1), pass(1)), ['codex'], /^R2: only a seat that blocks.*Do not send neon again/],
      ['a PR where both block', seats(2, fix(1), fix(1, 'Neon')), ['codex', 'neon'], /^R2: only a seat that blocks/],
      ['a PR where one of two cleared its block', seats(3, fix(1), fix(1, 'Neon'), pass(2)), ['codex'], /Do not send neon again/],
      ['a PR where the last block is gone', seats(2, pass(1), fix(1), pass(2, 'Astra')), ['neon'], /looks once more at this head/],
      ['a PR that both passed at the head', seats(2, pass(2), pass(2, 'Astra')), [], /^Passed at this head by codex and neon\.$/],
      ['a PR that one seat passed at the head', seats(1, pass(1)), [], /^Passed at this head by neon\. That is enough for one-seat work/],
      ['a PR at the Chair gate', seats(4, ...three), [], /Nobody looks again until the Board Chair/],
      ['a PR past the Chair gate', seats(4, ...three, clear(3)), ['codex', 'neon'], /^R4: only a seat that blocks/],
      ['a PR the Chair holds', seats(1, said(chairTag('hold', 1))), [], /Nobody looks again until the Board Chair.*Also held by chair HOLD/],
      ['a PR the Board holds', seats(1, pass(1), said('Board: VETO')), [], /^Held by board VETO, and only its own word lifts that\.$/],
      ['a hold by the builder\'s own family', seats(2, said('Opus blind review R1: FIX FIRST at ' + sha(1)), pass(1)), [], /^Held by claude FIX FIRST/],
      ['a vs-hold', seats(2, pass(2), said('<!-- vs-hold reviewer=astra at=' + sha(1) + ' -->')), ['codex'], /^R1: only a seat that blocks/],
    ]) { check('DISPATCH_SEATS of ' + name, got.seats, want); check('why, of ' + name, why.test(got.why) || got.why, true); }
  }
  // GitHub lists comments and reviews apart, so the dates decide.
  const dated = (post, key, day) => ({ ...post, [key]: `2026-12-${day}T00:00:00Z` }), ruled = said('Chair Gate: cleared, split');
  const dates = (...all) => { const { round, blocked } = round4ChairGate(...all); return [round, blocked]; };
  check('a review after the ruling', dates([dated(ruled, 'created_at', 20)], [dated(fix(4), 'submitted_at', 21)]), [4, true]);
  check('a review before the ruling', dates([dated(ruled, 'created_at', 22)], [dated(fix(4), 'submitted_at', 21)]), [4, false]);
  // R1 on PR 4629: only a submitted review counts here too, and a FIX FIRST or a ruling edited later is as new as its edit, or not.
  for (const [state, blocked] of [['PENDING', false], ['DISMISSED', false], ['COMMENTED', true], ['CHANGES_REQUESTED', true]]) {
    check('a round 3 review that is ' + state, dates([fix(1), fix(2)], [{ ...fix(3), state, commit_id: sha(3), submitted_at: '2026-12-21T00:00:00Z' }]), [blocked ? 3 : 2, blocked]);
  }
  const again = (post, day) => dated(post, 'updated_at', day);
  check('a comment edited to round 4 after the ruling', dates([again(dated(fix(4), 'created_at', 19), 22), dated(ruled, 'created_at', 20)]), [4, true]);
  check('one edited in the second of the ruling', dates([again(dated(fix(4), 'created_at', 19), 20), dated(ruled, 'created_at', 20)]), [4, true]);
  check('an old ruling edited after round 4', dates([again(dated(ruled, 'created_at', 19), 22), dated(fix(4), 'created_at', 20)]), [4, true]);
  check('an edit to an old round moves no round number', dates([again(dated(bare(1), 'created_at', 18), 22), dated(fix(2), 'created_at', 19)]), [2, false]);
  // The ruling is not a Board hold on a later carry-forward. A real hold in it still is.
  expectPost('a ruling does not stop a carry-forward', carry, { comments: [...passes, said('Board Chair: R4 ruling, the PR is split')] }, { merge: false, text: [proof] }, same);
  // R1 on PR 4428: a ruling that speaks of the FIX FIRST it settles became a Board FIX FIRST.
  for (const text of ['Chair Gate: cleared after the R4 FIX FIRST, the PR is split', 'Board Chair: cleared after the R4 FIX FIRST, one invariant + fuzzer', '**Board Chair (T3 Neon):** the R4 FIX FIRST is overruled, override', 'Chair Gate: cleared, the queue invariant holds over 1e6 fuzz steps']) {
    check('cleared by ' + JSON.stringify(text), gate(...four, said(text)), [4, false]);
    for (const args of [carry, { ...merge, receipt }]) expectPost(`${JSON.stringify(text)} on ${args.verdict}`, args, { comments: [...passes, said(text)] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
  }
  // R6 on PR 4629: the line of a ruling was skipped, so "cleared for R5, but please delay the merge." let the PR through. A stop holds on that
  // line, on the next one, and cut in two between them. The ruling itself still clears the gate, and an example stops nothing.
  for (const args of [carry, { ...merge, receipt }]) {
    const wraps = text => [text, ...[...text.matchAll(/ /g)].filter(({ index }) => index > text.indexOf('R5')).map(({ index }) => text.slice(0, index) + '\n' + text.slice(index + 1))];
    const stops = ['Board Chair: cleared for R5, but please delay the merge.', 'Board Chair: cleared for R5.\nBut please delay the merge.', 'Chair Gate: cleared for R5.\n\nPlease delay the merge.', 'Board Chair: cleared for R5 after the R4 FIX FIRST, so keep auto-merge off.', '**Board Chair (T3 Neon):** cleared for R5; do not use this pass.',
      'Board Chair: override, proceed to R5, but delay the merge.', 'Chair Gate: cleared for R5, but FIX FIRST.', 'Chair Gate: cleared for R5. **FIX FIRST**', 'Chair Gate: cleared for R5, and `FIX FIRST`.', 'Chair Gate: cleared for R5 (`delay the merge` is heard), but this is not ready.', '## Chair Gate: cleared for R5, but turn off auto-merge.\n\nThe rows are green.'];
    for (const eol of ['\n', '\r\n', '\r']) for (const text of stops.flatMap(line => /^#/.test(line) ? [line] : wraps(line))) {
      expectRefusal(`${JSON.stringify(text)} with ${JSON.stringify(eol)} on ${args.verdict}`, args, { comments: [...passes, said(text.replace(/\n/g, eol))] }, /still holds this PR: board (?!UNCLEAR)[A-Z]/, same);
    }
    for (const text of ['Chair Gate: cleared for R7.', 'Board Chair: cleared for R5.', 'Board Chair: override, proceed to R5.', 'Board Chair: the R4 FIX FIRST. Cleared for R5.', 'Chair Gate: cleared for R5, FIX FIRST settled.', 'Chair Gate: cleared for R5, but FIX FIRST of R4 stays in the notes.', 'Chair Gate: cleared for R5 after the R4 CODE PASS and FIX FIRST.', 'Chair Gate: cleared for R5 after the R4 `FIX FIRST`.',
      'Chair Gate: cleared for R5 (`delay the merge` is heard now).', 'Chair Gate: cleared for R5. The rows cover "delay the merge" and `keep auto-merge off`.', 'Chair Gate: cleared for R5. For PR #999, keep auto-merge off.', 'Chair Gate: cleared for R5.\nSo do not\nhold this PR.', 'Chair Gate: cleared for R5, one invariant that holds, and a fuzzer.', 'Chair Gate: cleared for R5.\n\nScope: fix `Board Chair: cleared for R5, but please delay the merge.` only.']) {
      check('cleared by ' + JSON.stringify(text), gate(...four, said(text)), [4, false]);
      expectPost(`${JSON.stringify(text)} on ${args.verdict}`, args, { comments: [...passes, said(text)] }, { merge: args.verdict === 'MERGE', text: [proof] }, same);
    }
    for (const text of ['Chair Gate: cleared for R5, but please delay the merge.', 'Chair Gate: cleared for R5.\nBut please delay the merge.']) check('the round is cleared by ' + JSON.stringify(text), gate(...four, said(text)), [4, false]);
    expectRefusal('a stop beside a chair_override line on ' + args.verdict, args, { comments: [...passes, said('<!-- chair_override=true -->\nBoard Chair: go on, but please delay the merge.')] }, /still holds this PR: board DELAY THE MERGE/, same);
  }
  // A pass line has no room for more words. With a stop on it or below it, it passes nothing.
  for (const more of [', but please delay the merge.', '. Please delay the merge.', '\nPlease delay the merge.', '\n\nBut please delay the merge.', ', but please\ndelay the merge.']) for (const args of [carry, { ...merge, receipt }]) {
    expectRefusal(`a pass line with ${JSON.stringify(more)} on ${args.verdict}`, args, { comments: [passes[0], said('Astra blind review R2: CODE PASS at ' + OLD + more)] }, /still holds this PR: codex (?:UNCLEAR CODE PASS|DELAY THE MERGE)/, same);
  }
  {
    const long = unit => ['Board Chair: cleared for R5, ' + unit.repeat(65000 / unit.length), 'Board Chair: cleared for R5, ' + unit.repeat(4900 / unit.length)];
    for (const unit of ['invariant ', 'Invariant holds ', 'but FIX FIRST. ', 'FIX FIRST ', 'to R5, ', 'to the next ', '`delay the merge` ', '. ', '.:(', '/,:* ']) for (const text of long(unit)) {
      const began = process.cpuUsage().user;
      verdictsAt([said(text)], undefined, ['1']);
      round4ChairGate([said(text)]);
      const took = (process.cpuUsage().user - began) / 1000;
      check(`${text.length} characters of ${JSON.stringify(unit)} on a ruling line are read in time`, took < 4000 || took + ' ms', true);
    }
    // The gate looks for the commit of a failed round on every line of its text.
    for (const text of ['Head:' + '*'.repeat(65000), ('Head:' + '*'.repeat(4900) + '\n').repeat(13), '<!--'.repeat(16000)]) {
      const began = process.cpuUsage().user;
      round4ChairGate([said('Astra blind review R3: FIX FIRST\n\n' + text)]);
      const took = (process.cpuUsage().user - began) / 1000;
      check(`${text.length} characters of ${text.slice(0, 7)} under a failed round are read in time`, took < 4000 || took + ' ms', true);
    }
  }
  expectRefusal('a Chair veto still stops one', carry, { comments: [...passes, said('Board Chair: VETO, split this PR')] }, /still holds this PR: board VETO/, same);
}

// Issue 4495 (R598): batch mode, against a small GitHub that really merges, moves main and starts its next checks run.
{
  const at = n => ' abc789'[n].repeat(40), pin = n => ({ pr: String(n), sha: at(n) }), nightly = conclusion => ({ ...mainRun(conclusion, 'completed', TIP), id: 60, event: 'schedule' });
  const world = change => {
    // "lag" is how often GitHub still shows the old tip after a merge.
    const w = { tip: TIP, parents: {}, lag: 0, stale: [], runs: [green, nightly('success')], prs: {}, writes: [], cancelled: [], unchecked: [], fresh: false, waits: 0, on: () => {}, preflight: () => ({ ok: true, rows: [], base: TIP }) };
    for (const n of [1, 2, 3, 4, 5, 6]) {
      w.prs[n] = { files: [{ filename: 'godot/f' + n + '.gd', status: 'modified', additions: 5 }], reviews: [], checks: 'success', comments: [said('Neon blind review R1: CODE PASS at ' + at(n)), said('Astra blind review R1: CODE PASS at ' + at(n))],
        info: { state: 'open', merged: false, draft: false, mergeable: true, auto_merge: null, additions: 5, deletions: 1, base: { ref: 'main' }, head: { sha: at(n), ref: 'opus/issue-' + n, repo: { full_name: REPO } } } };
    }
    // Any commit that lands on main starts a run. "n" is a PR of the batch, or a letter for somebody else's.
    w.land = n => {
      const sha = n.repeat(40);
      w.parents[sha] = [w.tip];
      w.stale = Array(w.lag).fill(w.tip);
      w.tip = sha;
      w.runs = [{ ...mainRun(null, 'in_progress', sha), id: 80 + w.runs.length, event: 'push' }, ...w.runs];
      if (w.prs[n]) Object.assign(w.prs[n].info, { state: 'closed', merged: true, merge_commit_sha: sha });
    };
    change?.(w, w.prs[2]);
    w.gh = (args, input) => {
      if (args.at(-1) === 'user') return JSON.stringify({ login: 'rcbailey12', ...w.viewer });
      const route = args.find(a => a.startsWith('repos/')).replace('repos/' + REPO + '/', ''), n = /^(?:pulls|issues)\/(\d)/.exec(route)?.[1], pr = w.prs[n], data = input && JSON.parse(input);
      const reply = value => JSON.stringify(value);
      if (args.includes('-X')) {
        const id = Number(/^actions\/runs\/(\d+)\/cancel$/.exec(route)?.[1]);
        if (id) {
          if (w.uncancelled) throw new Error(w.uncancelled);
          w.cancelled.push(id);
          Object.assign(w.runs.find(run => run.id === id), { status: 'completed', conclusion: 'cancelled' });
          return '';
        }
        const kind = /(merge|reviews|dismissals)$/.exec(route)?.[1] ?? route;
        w.writes.push(kind + ' ' + n);
        if (kind !== 'dismissals' && !w.fresh) w.unchecked.push(kind + ' ' + n);
        w.fresh = false;
        w.on(kind + ' ' + n, w);
        // GitHub takes no approval of one's own PR, and dismisses no comment.
        if ((kind === 'reviews' && data.event === 'APPROVE' && pr.info.user?.login === 'rcbailey12') || (kind === 'dismissals' && pr.reviews.at(-1).state === 'COMMENTED')) throw new Error('gh: Unprocessable Entity (HTTP 422)');
        if (kind === 'reviews') { const state = { APPROVE: 'APPROVED', COMMENT: 'COMMENTED' }[data.event]; pr.reviews.push({ id: 7, user: { login: 'rcbailey12' }, state, body: data.body }); return reply({ id: 7, state, commit_id: data.commit_id }); }
        if (kind === 'dismissals') { pr.reviews.at(-1).state = 'DISMISSED'; return reply({ state: 'DISMISSED' }); }
        if (kind !== 'merge' || data.merge_method !== 'squash' || data.sha !== pr.info.head.sha) throw new Error('Unexpected write ' + route);
        if (pr.refuse) throw new Error(pr.refuse);
        w.land(n);
        return reply({ merged: true });
      }
      if (route === 'commits/main') { w.fresh = true; return reply({ sha: w.stale.pop() ?? w.tip }); }
      if (route.startsWith('commits/')) return reply({ parents: w.parents[route.slice(8)].map(sha => ({ sha })) });
      if (route.includes('main_checks.yml')) {
        // As GitHub does: 100 runs on a page, and the later pages only for a call that asks for them. "asked" runs before each answer.
        const asks = /[?&](?:status|event)=(\w+)/.exec(route)?.[1] ?? '';
        w.asked?.(asks, w);
        const pushed = /[?&]head_sha=(\w+)/.exec(route)?.[1];
        const runs = asks ? w.runs.filter(run => [run.status, run.event].includes(asks) && (!pushed || run.head_sha === pushed)) : w.runs, count = runs.length + (w.unlisted?.[asks] > 0 ? w.unlisted[asks]-- && 1 : 0);
        const answer = page => { const got = w.answer?.(asks, page); return reply(got === undefined ? page : got); };
        if (!args.includes('--slurp')) return answer({ total_count: count, workflow_runs: runs.slice(0, 100) });
        const pages = Array.from({ length: args.includes('--paginate') ? Math.max(1, Math.ceil(runs.length / 100)) : 1 }, (none, page) => ({ total_count: count, workflow_runs: runs.slice(page * 100, page * 100 + 100) }));
        return answer(pages);
      }
      if (route.startsWith('compare/')) return reply({ status: 'ahead', files: [{ filename: 'godot/x.gd' }] });
      const head = /head_sha=(\w+)/.exec(route)?.[1], run = /runs\/(\d)\/attempts/.exec(route)?.[1];
      if (head) { const its = Object.keys(w.prs).find(key => at(key) === head), now = w.prs[its].checks; return reply({ workflow_runs: [{ id: Number(its), run_attempt: 1, head_sha: head, status: now ? 'completed' : 'in_progress', conclusion: now }] }); }
      if (run) return reply([{ jobs: w.prs[run].checks ? [{ name: 'All checks', head_sha: at(run), status: 'completed', conclusion: w.prs[run].checks }] : [] }]);
      if (route.includes('/files')) return reply([pr.files]);
      if (/reviews$/.test(route) && pr.unread) throw new Error('HTTP 502');
      if (/(reviews|comments)$/.test(route)) return reply([pr[/\w+$/.exec(route)[0]]]);
      return reply({ changed_files: pr.files.length, ...pr.info });
    };
    return w;
  };
  // The real tier reader, on the files of this small GitHub. Its own tests read real Git diffs. Without a base it reads nothing, as there.
  const tierOf = w => ({ base, head, issue }) => classifyDiff(base === undefined ? [] : Object.values(w.prs).find(({ info }) => info.head.sha === head).files.flatMap(({ filename: path, previous_filename: from, status, additions, deletions = 0 }) => [
    ...from ? [{ path: from, status: 'D', oldMode: '100644', newMode: '000000', added: 0, deleted: 0 }] : [], { path, status: { added: 'A', renamed: 'A', removed: 'D' }[status] ?? 'M', oldMode: '100644', newMode: status === 'removed' ? '000000' : '100644', added: additions, deleted: deletions }]), { issue });
  // Tier 1, 0B and 0A files. The files of any other PR here are no part of the game that review_tier.js knows, so it is tier 2.
  const kinds = { 1: 'godot/fx/f#.gd', '0B': 'godot/fx/test/f#_check.gd', '0A': 'docs/f#.md' }, all = (...tiers) => w => { for (const [i, pr] of Object.values(w.prs).entries()) { const kind = kinds[tiers[i % tiers.length]]; if (kind) pr.files = [{ filename: kind.replace('#', i + 1), additions: 5 }]; } };
  const batch = (name, change, ids, want, { writes = [], ...options } = {}) => {
    const w = world(change);
    let result;
    try { result = postBatch({ prs: ids.map(n => typeof n === 'number' ? pin(n) : n), signoff: 'no-ryan-signoff', notes: 'Batch.', ...options }, w.gh, { preflight: w.preflight, wait: () => { w.waits++; w.on('wait', w); }, tier: w.tier ?? tierOf(w) }); } catch (error) { result = 'threw ' + error.message; }
    const ok = [want].flat().every(part => part.test(result)) && w.writes.join() === writes.join();
    if (!ok) failed++;
    console.log((ok ? 'PASS batch: ' : 'FAIL batch: ') + name + (ok ? '' : ' [' + w.writes + '] ' + result));
    return w;
  };
  const check = (name, ok) => { if (!ok) failed++; console.log((ok ? 'PASS batch: ' : 'FAIL batch: ') + name); };
  const lands = ids => ids.flatMap(n => ['reviews ' + n, 'merge ' + n]);
  const once = (event, change) => w => { w.on = now => { if (now === event) change(w.prs[2], w); }; };
  for (const ids of [[1, 2], [1, 2, 3]]) {
    const w = batch(ids.length + ' PRs land on one green main', undefined, ids, new RegExp('^Batch merged: ' + ids.join(', ')), { writes: lands(ids) });
    check('main is read right before every approval and merge of ' + ids.length + ' PRs', w.unchecked.length === 0);
    check('each approval names the batch and its passes', ids.every(n => w.prs[n].reviews[0].body.includes('Batch (R598) on green main ' + TIP + ': PR 1 (CODE PASS from codex and neon), PR 2')));
    batch('check only writes nothing for ' + ids.length + ' PRs', undefined, ids, /^Batch check passed on green main d{40}: PR 1 /, { checkOnly: true });
  }
  // Issue 4736: up to 6 PRs of tier 0 and 1, on somebody else's PRs and on the account's own, which GitHub lets nobody approve.
  const mine = w => { for (const pr of Object.values(w.prs)) pr.info.user = { login: 'rcbailey12' }; }, six = [1, 2, 3, 4, 5, 6], low = all(1, '0B', '0A');
  for (const [whose, own, state] of [['other people\'s', () => {}, 'APPROVED'], ['the account\'s own', mine, 'COMMENTED']]) for (const [ids, files, named] of [[[1, 2], () => {}, {}], [[1, 2, 3], () => {}, {}], [[1, 2, 3, 4], low, {}], [six, low, {}], [six, all(1), { maxTier: 1 }], [six, all('0B'), { maxTier: 0 }], [six, low, { tier0: ['2'], tier1: ['1', '3', '5'] }]]) {
    const change = w => { own(w); files(w); }, name = `${ids.length} of ${whose} PRs, ${files === low ? 'tier 1, 0B and 0A' : ids.length < 4 ? 'tier 2' : 'one tier'}, with ${JSON.stringify(named)}`;
    const w = batch(name + ' land', change, ids, [new RegExp('^Batch merged: ' + ids.join(', ')), /Cancelled the earlier main checks of this batch: /], { writes: lands(ids), ...named });
    check(name + ': each order is ' + state, ids.every(n => w.prs[n].reviews.length === 1 && w.prs[n].reviews[0].state === state && w.prs[n].reviews[0].body.startsWith('Board (review): MERGE at ' + at(n))));
    check(name + ': plan.js reads the whole batch from every one of them', ids.every(n => JSON.stringify(batchIn(w.prs[n].reviews, 'rcbailey12', n)) === JSON.stringify({ start: TIP, prs: ids })));
    // The runs of the earlier squashes, newest first. Never the last one, and never one of somebody else.
    const run = n => w.runs.find(r => r.head_sha === String(n).repeat(40));
    check(name + ': only the runs of its earlier squashes are cancelled', w.cancelled.join() === ids.slice(0, -1).reverse().map(n => run(n).id).join() && run(ids.at(-1)).status === 'in_progress' && w.runs.filter(r => r.status === 'completed' && r.conclusion === 'cancelled').length === ids.length - 1);
    batch(name + ', check only', change, ids, /^Batch check passed on green main d{40}: PR 1 /, { checkOnly: true, ...named });
  }
  // Nothing outside the batch is ever cancelled (R536), whatever stands beside its runs.
  {
    const beside = [{ id: 501, event: 'schedule', head_sha: '1'.repeat(40) }, { id: 502, event: 'workflow_dispatch', head_sha: '1'.repeat(40) }, { id: 503, event: 'push', head_sha: '1'.repeat(40), head_branch: 'x' }, { id: 504, event: 'push', head_sha: 'e'.repeat(40) }, { id: 505, event: 'push', head_sha: '3'.repeat(40) }];
    const w = batch('open runs of other pushes and events stay', once('merge 3', (pr, now) => { const land = now.land; now.land = n => { land(n); now.runs.unshift(...beside.map(part => ({ ...mainRun(null, 'queued'), run_attempt: 1, ...part }))); }; }), [1, 2, 3], /^Batch merged: 1, 2, 3/, { writes: lands([1, 2, 3]) });
    check('not one of them was cancelled', beside.every(({ id }) => !w.cancelled.includes(id)) && w.cancelled.length === 2);
    const loose = batch('an answer that lists other commits is filtered again', once('merge 2', (pr, now) => { now.answer = (asks, page) => asks === 'push' && page.workflow_runs ? { ...page, workflow_runs: [...page.workflow_runs, ...beside.map(part => ({ ...mainRun(null, 'queued'), ...part }))] } : undefined; }), [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
    check('and nothing else goes', loose.cancelled.length === 1 && !beside.some(({ id }) => loose.cancelled.includes(id)));
    const late = (name, change, want, cancelled = 0) => check(name + ', and cancels ' + cancelled, batch(name, once('merge 3', (pr, now) => { const land = now.land; now.land = n => { land(n); change(now); }; }), [1, 2, 3], [/^Batch merged: 1, 2, 3/, want], { writes: lands([1, 2, 3]) }).cancelled.length === cancelled);
    late('no run for the last squash keeps the earlier ones', now => now.runs.splice(0, 1), /No earlier run was cancelled: GitHub shows no main checks run for 3{40}/);
    late('a last run that failed keeps the earlier ones', now => Object.assign(now.runs[0], { status: 'completed', conclusion: 'failure' }), /No earlier run was cancelled/);
    late('a last run that is dropped keeps the earlier ones', now => Object.assign(now.runs[0], { status: 'completed', conclusion: 'cancelled' }), /No earlier run was cancelled/);
    late('a last run that waits is enough', now => Object.assign(now.runs[0], { status: 'pending' }), /Cancelled the earlier main checks of this batch: \d+ at 2{40}, \d+ at 1{40}\./, 2);
    late('earlier runs that are over already', now => now.runs.slice(1, 3).forEach(run => Object.assign(run, { status: 'completed', conclusion: 'cancelled' })), /No earlier main checks run of this batch was open\.$/);
    late('a cancel that GitHub refuses is only told', now => { now.uncancelled = 'HTTP 409'; }, /NOT cancelled, so the last run may wait longer: \d+ at 2{40} \(HTTP 409\), \d+ at 1{40} \(HTTP 409\)\.$/);
    late('a list that cannot be read is only told', now => { now.answer = asks => { if (asks === 'push') throw new Error('HTTP 502'); }; }, /NOT cancelled, .*the runs could not be read \(HTTP 502\)/);
    check('the last run may take a moment to show', batch('a run that arrives late', once('merge 2', (pr, now) => { const land = now.land; now.land = n => { land(n); const [run] = now.runs.splice(0, 1); let left = 2; now.on = event => { if (event === 'wait' && !--left) now.runs.unshift(run); }; }; }), [1, 2], /Cancelled the earlier/, { writes: lands([1, 2]) }).cancelled.length === 1);
    check('a batch that stops cancels nothing', batch('a batch that stops', (w, pr) => { pr.refuse = 'HTTP 405'; }, [1, 2, 3], /^threw Batch stopped at PR 2/, { writes: [...lands([1, 2]), 'dismissals 2'] }).cancelled.length === 0);
  }
  // An own PR that stops halfway leaves a comment behind. There is no approval to dismiss, and the next batch is not held by it.
  batch('an own PR whose merge fails stops the batch and dismisses nothing', (w, pr) => { mine(w); pr.refuse = 'HTTP 405'; }, [1, 2, 3], [/^threw Batch stopped at PR 2: Receipt posted at b{40}, but squash auto-merge failed: HTTP 405\. .*The receipt is only a comment, so it approves nothing\./, /Merged: 1\. Stopped: 2\. Not tried: 3\.$/], { writes: lands([1, 2]) });
  for (const [name, login] of [['no name', undefined], ['an empty name', '']]) batch('refuses an account with ' + name, w => { mine(w); w.viewer = { login }; }, [1, 2], /- GitHub account: GitHub did not say which account is signed in/);
  {
    const w = batch('one own PR beside somebody else\'s', (w, pr) => { pr.info.user = { login: 'rcbailey12' }; w.prs[1].info.user = { login: 'someone' }; }, [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
    check('each one gets the review that GitHub takes', w.prs[1].reviews[0].state === 'APPROVED' && w.prs[2].reviews[0].state === 'COMMENTED');
  }
  // Issue 4736: the diff names the tier. A name from the Board can only raise it, and the tier says how many passes a PR needs (RULEBOOK 2.10).
  const only = (...who) => (w, pr) => { pr.comments = who.map(name => said(name + ' blind review R1: CODE PASS at ' + at(2))); }, both = (...changes) => (w, pr) => { for (const change of changes) change(w, pr); };
  for (const [name, files, why] of [['the rules', [{ filename: 'godot/rules/rules.gd', additions: 1 }], 'tier 2 \\(godot/rules/rules\\.gd: battle rules\\)'], ['a verdict reader', [{ filename: 'tools/pc/jobs/where_ryan_plays_sheets.py', additions: 1 }], 'tier 2 \\(tools/pc/jobs/where_ryan_plays_sheets\\.py: a verdict reader'],
    ['a deleted Bucket C file', [{ filename: 'godot/rules/test/odds_test.gd', status: 'removed', additions: 0 }], 'tier 2 \\(godot/rules/test/odds_test\\.gd: a deleted battle rules file'], ['a renamed Bucket C file', [{ filename: 'docs/b.md', previous_filename: 'tools/ci/gd_graph.js', status: 'renamed', additions: 0 }], 'tier 2 \\(tools/ci/gd_graph\\.js: a deleted CI or merge gate'],
    ['1001 source lines', [{ filename: 'godot/fx/a.gd', additions: 600 }, { filename: 'godot/fx/b.gd', additions: 401 }], 'tier 2 \\(1001 added source lines'], ['lines that were not counted', [{ filename: 'godot/fx/a.gd' }], 'tier 2 \\(this diff could not be judged: No line counts']]) {
    const change = both(all(1), (w, pr) => { pr.files = files; });
    for (const tiers of [{ tier1: ['2'] }, { tier0: ['2'] }]) batch('refuses ' + name + ' under ' + JSON.stringify(tiers), change, [1, 2], new RegExp('- PR 2: it is named tier [01], and its diff is ' + why), tiers);
    batch('refuses ' + name + ' under a top tier', change, [1, 2], new RegExp('- PR 2: --max-tier is 1, and its diff is ' + why), { maxTier: 1 });
    batch('refuses four PRs with ' + name, change, [1, 2, 3, 4], new RegExp('^threw Batch refused\\. Nothing was posted or merged\\.\\n- A batch of 4 takes only tier 0 and tier 1 PRs \\(at most 3 with a tier 2 one, R598\\), and PR 2: its diff is ' + why));
    batch(name + ' beside two others', change, [1, 2, 3], /^Batch merged: 1, 2, 3/, { writes: lands([1, 2, 3]) });
    batch('refuses ' + name + ' with one pass', both(change, only('Astra')), [1, 2], /- PR 2: Tier 2 needs CODE PASS from two non-author model families on this PR at b{40}\. Found: codex\.$/);
  }
  for (const [name, kind, who, need, about] of [['a tier 1 PR', 1, ['Neon'], 'Tier 1 needs CODE PASS from one', 'tier 1, CODE PASS from neon'], ['a tier 0B PR', '0B', ['Astra'], 'Tier 0 needs CODE PASS from one', 'tier 0, CODE PASS from codex'], ['a tier 0A PR', '0A', [], '', 'tier 0, no review seat']]) {
    const w = batch(name + ' lands with ' + (who.join() || 'no review'), both(all(kind), only(...who)), [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
    check(name + ' says so in every order, and plan.js reads it', [1, 2].every(n => w.prs[n].reviews[0].body.includes(', PR 2 (' + about + ').') && batchIn(w.prs[n].reviews, 'rcbailey12', n).prs.join() === '1,2'));
    if (need) for (const [what, comments, why] of [['no pass', []], ['only its author\'s pass', ['Opus']], ['only the Board\'s pass', ['Board'], 'A review still holds this PR: board UNCLEAR CODE PASS$']]) batch('refuses ' + name + ' with ' + what, both(all(kind), only(...comments)), [1, 2], new RegExp('- PR 2: ' + (why ?? need + ' non-author model family')));
    batch('refuses ' + name + ' that somebody holds', both(all(kind), only(...who), (w, pr) => pr.comments.push(said('Astra blind review R2: FIX FIRST at ' + at(2)))), [1, 2], /- PR 2: A review still holds this PR: codex FIX FIRST$/);
    // Raised by hand it needs what the higher tier asks for.
    batch('refuses ' + name + ' that is named tier 2, with ' + (who.join() || 'no review'), both(all(kind), only(...who)), [1, 2], /- PR 2: Tier 2 needs CODE PASS from two/, { tier2: ['2'] });
    batch('refuses ' + name + ' that is named tier 2 among four', all(kind), [1, 2, 3, 4], /- A batch of 4 takes only tier 0 and tier 1 PRs .*, and PR 2: it is named tier 2$/, { tier2: ['2'] });
  }
  batch('refuses a tier 0A PR that is named tier 1 and has no pass', both(all('0A'), only()), [1, 2], /- PR 2: Tier 1 needs CODE PASS from one/, { tier1: ['2'] });
  // Issue 5347 (Bundle A3a): no arbitrary issue % 10 === 0 audit sample escalation; Tier 1 stays 1 pass.
  const issued = (n, ...more) => both(...more, (w, pr) => { pr.info.head.ref = 'opus/issue-' + n; });
  batch('allows a tier 1 PR on an issue divisible by 10 with one pass', issued(20, all(1), only('Neon')), [1, 2], /^Batch check passed .*PR 2 \(tier 1, CODE PASS from neon\)/, { checkOnly: true });
  batch('allows a tier 0B PR on issue 20 raised to tier 1 with one pass', issued(20, all('0B'), only('Neon')), [1, 2], /^Batch check passed .*PR 2 \(tier 1, CODE PASS from neon\)/, { tier1: ['2'], checkOnly: true });
  batch('the same PR at its own tier', issued(20, all('0B'), only('Neon')), [1, 2], /^Batch check passed .*PR 2 \(tier 0, CODE PASS from neon\)/, { checkOnly: true });
  for (const n of [1, 7, 10, 19, 20, 21, 30, 100, 101, 4736, 4740]) for (const who of [[], ['Neon'], ['Neon', 'Astra']]) {
    const lets = (kind, named) => { const w = world(issued(n, all(kind), only(...who))); try { postBatch({ prs: [1, 2].map(pin), signoff: 'no-ryan-signoff', notes: 'Batch.', checkOnly: true, ...named }, w.gh, { preflight: w.preflight, wait: () => {}, tier: tierOf(w) }); return true; } catch { return false; } };
    check(`issue ${n} with ${who.length} passes: raised to tier 1 or found there, the same`, lets('0B', { tier1: ['2'] }) === lets(1, {}) && lets('0A', { tier1: ['2'] }) === lets(1, {}) && lets(1, {}) === (who.length >= 1));
  }
  // A tier that nobody knows is tier 2, whatever else the answer says.
  for (const answer of [undefined, null, {}, { tier: '3', seats: 1, reasons: ['new'] }, { tier: 1, seats: 1, reasons: ['a number'] }, { tier: '', seats: 0 }, { tier: 'toString', seats: 0, reasons: [] }, { tier: '1 ', seats: 1, reasons: ['a space'] }]) {
    const odd = more => both(all(1), more, w => { w.tier = () => answer; });
    batch('refuses one pass on a PR with the tier ' + JSON.stringify(answer), odd(only('Astra')), [1, 2], /- PR 2: Tier 2 needs CODE PASS from two/);
    batch('refuses four PRs with the tier ' + JSON.stringify(answer), odd(() => {}), [1, 2, 3, 4], /- A batch of 4 takes only tier 0 and tier 1 PRs .*its diff is tier 2 \(review_tier\.js gave no tier it knows/);
    batch('refuses the tier ' + JSON.stringify(answer) + ' under a lower name', odd(() => {}), [1, 2], /- PR 2: it is named tier 1, and its diff is tier 2/, { tier1: ['2'] });
  }
  batch('fewer seats than the table asks for change nothing', both(all(1), only(), w => { w.tier = () => ({ tier: '1', seats: 0 }); }), [1, 2], /- PR 2: Tier 1 needs CODE PASS from one/);
  batch('refuses a tier 2 PR that neither Opus nor Astra passed', only('Neon', 'DeepSeek'), [1, 2], /- PR 2: Tier 2 needs Opus or Astra as one of its two reviewers \(RULEBOOK 2\.10\)\. Found: deepseek, neon$/);
  // A failed preflight that knows its base still gets the real tier, so its PR is not asked for a second pass it does not need.
  const failing = base => w => { w.preflight = ({ pr }) => ({ ok: pr !== '2', rows: [{ name: 'scope', ok: pr !== '2', detail: 'Outside' }], base: pr === '2' ? base : TIP }); };
  batch('a failed preflight is the only problem of a tier 1 PR', both(all(1), only('Neon'), failing(TIP)), [1, 2], /^threw Batch refused\. Nothing was posted or merged\.\n- PR 2 preflight: scope: Outside$/);
  batch('a failed preflight with no base leaves the tier at 2', both(all(1), only('Neon'), failing('')), [1, 2], /- PR 2 preflight: scope: Outside\n- PR 2: Tier 2 needs CODE PASS from two/);
  // With no wiring by a test it is review_tier.js itself, which takes a commit it cannot find for tier 2.
  check('the tier comes from review_tier.js', reviewTier({ base: TIP, head: at(2) }).tier === '2' && /tier = reviewTier\b/.test(postBatch.toString()));
  // Every refusal below names the PR or path, and writes nothing at all, for the healthy PR 1 either.
  for (const [name, ids, want, options] of [
    ['no PR', [], /2 to 6 PRs \(R598\), not 0/], ['one PR', [1], /not 1/], ['seven PRs', [1, 2, 3, 4, 5, 6, { pr: '7', sha: at(1) }], /not 7/, { maxTier: 0 }],
    ['six PRs of tier 2', [1, 2, 3, 4, 5, 6], /- A batch of 6 takes only tier 0 and tier 1 PRs .*PR 1: its diff is tier 2 \(godot\/f1\.gd: no rule places this file\); .*PR 6: its diff is tier 2/],
    ['four PRs with a wrong top tier', [1, 2, 3, 4], /--max-tier is 0, 1 or 2/, { maxTier: 3 }], ['a PR of two tiers', [1, 2], /PR 2 is named tier 0 and tier 1/, { tier0: ['2'], tier1: ['1', '2'] }], ['a PR of two higher tiers', [1, 2], /PR 1 is named tier 1 and tier 2/, { tier1: ['1'], tier2: ['1'] }], ['tier 2 for a PR outside it', [1, 2], /PR 3 is named tier 2 but/, { tier2: ['3'] }], ['tier 1 for a PR outside it', [1, 2], /PR 3 is named tier 1 but/, { tier1: ['3'] }], ['a PR twice', [1, 2, 1], /PR 1 is in the batch twice/], ['a short SHA', [1, { pr: '2', sha: 'bbbbbbb' }], /full reviewed SHA/],
    ['a hold for Ryan', [1, 2], /only takes PRs with no-ryan-signoff/, { signoff: 'hold-for-ryan' }], ['tier 0 for a PR outside it', [1, 2], /PR 3 is named tier 0 but/, { tier0: ['3'] }],
  ]) batch('refuses ' + name, undefined, ids, want, options);
  const user = { login: 'rcbailey12' }, info = part => (w, pr) => Object.assign(pr.info, part), says = (...texts) => (w, pr) => { pr.comments = texts.map(text => said(text)); };
  const neon = 'Neon blind review R1: CODE PASS at ' + at(2), astra = 'Astra blind review R1: CODE PASS at ' + at(2);
  const older = event => w => { w.runs = [...w.runs, { ...mainRun(null, 'in_progress', 'e'.repeat(40)), id: 40, event, run_attempt: 2 }]; };
  const STOPPED = /PR 2: A review still holds this PR: codex (?:DO NOT AUTO MERGE|WITHDRAWN|HOLD THIS PR|KEEP AUTO MERGE OFF)$/;
  const later = (line, eol = '\n') => ({ ...said(('## Astra update\n\n' + line).replace(/\n/g, eol)), state: 'COMMENTED', commit_id: at(2), submitted_at: '2026-12-25T10:00:00Z' });
  // R6 on PR 4629: Astra failed round 4, the Chair cleared round 5, and both seats passed. Then the Chair edits that ruling.
  const chaired = (text, edited = true) => pr => {
    const at9 = minute => `2026-12-25T09:${minute}:00Z`;
    pr.comments = [{ ...said('Astra blind review R4: FIX FIRST at ' + at(3)), created_at: at9(10) }, { ...said(text), created_at: at9(20), updated_at: at9(edited ? 50 : 20) }, { ...said('Neon blind review R5: CODE PASS at ' + at(2)), created_at: at9(30) }];
    pr.reviews = [{ ...said('Astra blind review R5: CODE PASS at ' + at(2)), state: 'COMMENTED', commit_id: at(2), submitted_at: at9(40) }];
  };
  const CHAIRED = ['Board Chair: cleared for R5, but please delay the merge.', 'Board Chair: cleared for R5.\nBut please delay the merge.', 'Board Chair: cleared for R5, but please delay\nthe merge.', 'Board Chair: override, proceed to R5, but delay the merge.'];
  const round4 = state => ({ ...said('Astra blind review R4: FIX FIRST at ' + at(3)), state, commit_id: at(3), submitted_at: '2026-12-25T10:00:00Z' });
  for (const state of ['PENDING', 'DISMISSED']) batch('a round 4 review that is ' + state + ' stops nothing', (w, pr) => pr.reviews.push(round4(state)), [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
  for (const [name, change, want, options] of [
    ['a shared file', (w, pr) => pr.files.push({ filename: 'godot/f1.gd' }), /^threw Batch refused.*\n- godot\/f1\.gd is changed by PRs 1 and 2$/],
    ['a file one PR renames away', (w, pr) => pr.files.push({ filename: 'godot/new.gd', previous_filename: 'godot/f1.gd' }), /godot\/f1\.gd is changed by PRs 1 and 2$/],
    ['a cut file list', info({ changed_files: 3001 }), /PR 2: GitHub listed 1 of its 3001 changed files/],
    ['a red main', w => { w.runs = [mainRun('failure'), nightly('success')]; }, /- main: main is red \(failure/], ['a red nightly', w => { w.runs = [green, nightly('failure')]; }, /- main: main is red in its newest full sweep \(schedule, failure/],
    ['a running main', w => { w.runs = [mainRun(null, 'in_progress'), nightly('success')]; }, /- main: .*has not finished/], ['an older push run that runs again', older('push'), /- main: a main checks run has not finished \(in_progress at e{40}, run 40\)$/], ['an older manual run that runs again', older('workflow_dispatch'), /- main: a main checks run has not finished \(in_progress at e{40}, run 40\)$/], ['an untested main', w => { w.tip = 'f'.repeat(40); }, /- main: main at f{40} is untested/],
    ['red checks', (w, pr) => { pr.checks = 'failure'; }, /PR 2: All checks is red/], ['pending checks', (w, pr) => { pr.checks = null; }, /PR 2: All checks is pending/],
    ['no review', says(), /PR 2: Tier 2 needs CODE PASS from two.*Found: none/], ['one review', says(neon), /Found: neon\./], ['a review by the author', says(neon, 'Opus blind review R1: CODE PASS at ' + at(2)), /Found: neon\./],
    ['a stale review', says(neon, astra.replace(at(2), at(3))), /Found: neon\./], ['a standing FIX FIRST', says(neon, astra, 'Astra blind review R2: FIX FIRST at ' + at(2)), /PR 2: A review still holds this PR: codex FIX FIRST/],
    ['round 3 with no Chair ruling', says('Astra blind review R3: FIX FIRST at ' + at(3), neon, astra), /PR 2: round 3 ended in FIX FIRST and the Board Chair has not ruled/],
    ...['hold reviewer=neon', 'hold reviewer=artoo', 'chair action=hold round=1'].map(tag => ['the tag vs-' + tag, says(neon, astra, `Looks fine.\n\n<!-- vs-${tag} at=${at(3)} -->`), tag.startsWith('chair') ? /PR 2: the Board Chair holds it with a vs-chair tag \(R597\)$/ : new RegExp('PR 2: A review still holds this PR: ' + (tag.endsWith('neon') ? 'neon' : 'board') + ' HOLD$')]),
    // Astra on 4757: round 3 failed at this head, both seats passed it since, and the clear names an older commit. Then the same with the head.
    ['round 3 and a Chair clear of an older commit', says('Astra blind review R3: FIX FIRST at ' + at(2), neon, astra, `Chair Gate: cleared\n\n<!-- vs-chair action=clear round=3 at=${at(3)} -->`), /PR 2: round 3 ended in FIX FIRST and the Board Chair has not ruled/],
    ['round 3 and a Chair clear of round 2', says('Astra blind review R3: FIX FIRST at ' + at(2), neon, astra, `Chair Gate: cleared\n\n<!-- vs-chair action=clear round=2 at=${at(2)} -->`), /PR 2: round 3 ended in FIX FIRST and the Board Chair has not ruled/],
    ['a Chair hold of round 3 and a clear of round 1', says(neon, astra, `<!-- vs-chair action=hold round=3 at=${at(2)} -->`, `Chair Gate: cleared\n\n<!-- vs-chair action=clear round=1 at=${at(2)} -->`), /PR 2: the Board Chair holds it with a vs-chair tag \(R597\)$/],
    // Astra on 4757, round 2: a leftover pass tag moved the stop to its own commit, and two rulings with a condition in them.
    ['round 3 and a Chair clear of the commit in a leftover tag', says(`Astra blind review R3: FIX FIRST at ${at(3)}\n\n<!-- vs-verdict reviewer=astra round=2 verdict=CODE_PASS at=${at(4)} -->`, neon, astra, `Chair Gate: cleared\n\n<!-- vs-chair action=clear round=3 at=${at(4)} -->`), /PR 2: round 3 ended in FIX FIRST and the Board Chair has not ruled/],
    ...['(R4 only if tests pass)', '(R4 pending test results)', '(R4 _pending_)', '(R4 __HOLD__)'].map(words => ['round 3 and the ruling "cleared ' + words + '"', says('Astra blind review R3: FIX FIRST at ' + at(3), neon, astra, `Chair Gate: cleared ${words}\n\n<!-- vs-chair action=clear round=3 at=${at(3)} -->`), /PR 2: (?:A review still holds this PR: board|round 3 ended in FIX FIRST and the Board Chair has not ruled)/]),
    // Neon on 4757: nine first lines that take the pass back, or give it to two commits, over a valid tag.
    ...[' - FIX FIRST', ', FIX FIRST', ' (DO NOT MERGE)', ' (HOLD)', ' (conditional on fixing crash)', ': no longer a pass', ' - VETO', '|FIX FIRST', ', or ' + at(3)].map(tail => ['a tagged pass with a first line that ends in "' + tail + '"', says(astra, `Neon blind review R2: CODE PASS at ${at(2)}${tail}\n\n<!-- vs-verdict reviewer=neon round=2 verdict=CODE_PASS at=${at(2)} -->`), /PR 2: A review still holds this PR: /]),
    ...[', ' + at(3), ' (' + at(3) + ')'].map(tail => ['a tagged pass that also names a second commit: "' + tail + '"', says(astra, `Neon blind review R2: CODE PASS at ${at(2)}${tail}\n\n<!-- vs-verdict reviewer=neon round=2 verdict=CODE_PASS at=${at(2)} -->`), /PR 2: Tier 2 needs CODE PASS from two.*Found: codex\./]),
    ['round 4 with no Chair ruling', says('Astra blind review R4: FIX FIRST at ' + at(3), neon, astra), /PR 2: round 4 ended in FIX FIRST/],
    ['a round 4 review with no Chair ruling', (w, pr) => pr.reviews.push(round4('COMMENTED')), /PR 2: round 4 ended in FIX FIRST/],
    ['a Board request for changes', (w, pr) => pr.reviews.push({ user, state: 'CHANGES_REQUESTED' }), /PR 2: the Board has requested changes/],
    ['a comment edited into a hold after the pass reviews', (w, pr) => { pr.comments = [{ ...said('Astra blind review R1: FIX FIRST at ' + at(2)), created_at: '2026-12-25T10:00:00Z', updated_at: '2026-12-25T12:00:00Z' }]; pr.reviews = [neon, astra].map(text => ({ ...said(text), state: 'COMMENTED', commit_id: at(2), submitted_at: '2026-12-25T11:00:00Z' })); }, /PR 2: A review still holds this PR: codex FIX FIRST$/],
    ['a FIX FIRST review after two pass comments', (w, pr) => pr.reviews.push({ ...said('Astra blind review R2: FIX FIRST at ' + at(2)), state: 'COMMENTED', commit_id: at(2), submitted_at: '2026-12-25T10:00:00Z' }), /PR 2: A review still holds this PR: codex FIX FIRST$/], ['a pass edited to withdrawn', says(neon, astra + '\n\nWithdrawn.'), /PR 2: A review still holds this PR: codex WITHDRAWN$/],
    ['a moved head', info({ head: { sha: at(3), ref: 'opus/issue-2', repo: { full_name: REPO } } }), /PR 2: it is closed or its head moved: open at c{40}, pinned at b{40}/], ['a closed PR', info({ state: 'closed' }), /head moved: closed/],
    ['a draft', info({ draft: true }), /PR 2: it is a draft/], ['another base', info({ base: { ref: 'x' } }), /not into main/], ['a fork', info({ head: { sha: at(2), ref: 'opus/issue-2', repo: { full_name: 'x/y' } } }), /from another repo/],
    ['a conflict', info({ mergeable: false }), /PR 2: it conflicts/], ['unknown mergeability', info({ mergeable: null }), /has not worked out/], ['an auto-merge that is no squash', info({ auto_merge: { merge_method: 'rebase' } }), /not squash/],
    ['a failed preflight', w => { w.preflight = ({ pr }) => ({ ok: pr !== '2', rows: [{ name: 'scope', ok: pr !== '2', detail: 'Outside' }] }); }, /PR 2 preflight: scope: Outside/],
    ['a preflight on an older main', w => { w.preflight = ({ pr }) => ({ ok: true, rows: [], base: pr === '2' ? 'f'.repeat(40) : TIP }); }, /\n- PR 2 preflight: it ran on main at f{40}, and main is at d{40}\. Run the batch again$/], ['a preflight that names no main', w => { w.preflight = () => ({ ok: true, rows: [] }); }, /PR 1 preflight: it ran on main at no known commit/],
    ['a tier 0 PR of 151 lines', (w, pr) => { pr.files = [{ filename: 'docs/a.md', additions: 151 }]; }, /PR 2: it is named tier 0, and its diff is tier 1 \(151 changed lines, over the 150 of tier 0\)/, { tier0: ['2'] }], ['an unknown author', info({ head: { sha: at(2), ref: 'work/x', repo: { full_name: REPO } } }), /Pass --author-family/],
    ['every problem at once', (w, pr) => { pr.checks = null; w.prs[1].info.draft = true; w.runs = []; }, [/PR 1: it is a draft/, /PR 2: All checks is pending/, /main: no main checks run/]],
    ...CHAIRED.flatMap(text => ['\n', '\r\n', '\r'].map(eol => [`the ruling ${JSON.stringify(text)} with ${JSON.stringify(eol)}`, (w, pr) => chaired(text.replace(/\n/g, eol))(pr), /PR 2: A review still holds this PR: board DELAY THE MERGE$/])),
    ['a ruling edited to take the passes back', (w, pr) => chaired('Board Chair: cleared for R5, but do not use this pass.')(pr), /PR 2: A review still holds this PR: board WITHDRAWN$/],
    ...['\n', '\r\n', '\r'].flatMap(eol => ['Do not\nauto-merge.', 'No longer a\npass.', 'Do not auto-merge\nuntil the bench\nrow is green.', 'The test failed, so please hold this PR.', 'The test failed, so keep auto-merge\noff.'].flatMap(line => [
      [`${JSON.stringify(line)} with ${JSON.stringify(eol)} edited into a pass`, says(neon, `${astra}\n\n${line}`.replace(/\n/g, eol)), STOPPED],
      [`${JSON.stringify(line)} with ${JSON.stringify(eol)} edited in above a tag of another commit`, says(neon, `${astra}\n\n${line}\n\n${tagLine('astra', 1, 'CODE_PASS', at(3))}`.replace(/\n/g, eol)), STOPPED],
      [`${JSON.stringify(line)} with ${JSON.stringify(eol)} under a heading that names no review`, says(neon, astra, ('## Astra update\n\nRegression found. ' + line).replace(/\n/g, eol)), STOPPED],
      [`${JSON.stringify(line)} with ${JSON.stringify(eol)} in a later review`, (w, pr) => pr.reviews.push(later(line, eol)), STOPPED]])),
  ]) for (const checkOnly of [false, true]) batch('refuses ' + name + (checkOnly ? ', check only' : ''), change, [1, 2], want, { ...options, checkOnly });
  check('waits while GitHub works out mergeability', batch('mergeability that arrives late', (w, pr) => { pr.info.mergeable = null; w.on = () => { if (w.waits === 3) pr.info.mergeable = true; }; }, [1, 2], /^Batch merged/, { writes: lands([1, 2]) }).waits === 4);
  // A stop halfway says what landed, takes its approval back and never touches PR 3.
  const stopped = why => [new RegExp('Batch stopped at PR 2: .*' + why), /Merged: 1\. Stopped: 2\. Not tried: 3\.$/];
  batch('a failed merge stops it', (w, pr) => { pr.refuse = 'HTTP 405'; }, [1, 2, 3], stopped('HTTP 405.*approval was dismissed'), { writes: [...lands([1, 2]), 'dismissals 2'] });
  for (const [name, change, why] of [['a push', pr => { pr.info.head.sha = at(3); }, 'head changed'], ['a hold', pr => pr.comments.push(said('Astra blind review R2: FIX FIRST at ' + at(2))), 'still holds'], ['checks that turned red', pr => { pr.checks = 'failure'; }, 'All checks is red'], ['a veto', pr => pr.reviews.push({ user, state: 'CHANGES_REQUESTED' }), 'requested changes']]) {
    batch(name + ' after the first merge stops it', once('merge 1', change), [1, 2, 3], stopped(why), { writes: lands([1]) });
    if (name !== 'a push') batch(name + ' after the approval stops it', once('reviews 2', change), [1, 2, 3], stopped(why), { writes: [...lands([1]), 'reviews 2', 'dismissals 2'] });
  }
  for (const line of ['The test failed, so please hold this PR.', 'The test failed, so keep auto-merge\noff.']) for (const [name, change] of [
    ['edited into the pass', pr => { pr.comments[1] = said(`${astra}\n\n${line}`); }], ['in a later review', pr => pr.reviews.push(later(line))]]) {
    batch(`${JSON.stringify(line)} ${name} after the first merge stops it`, once('merge 1', change), [1, 2, 3], stopped('still holds'), { writes: lands([1]) });
    batch(`${JSON.stringify(line)} ${name} after the approval stops it`, once('reviews 2', change), [1, 2, 3], stopped('still holds'), { writes: [...lands([1]), 'reviews 2', 'dismissals 2'] });
  }
  for (const text of ['Board Chair: cleared for R5.', 'Chair Gate: cleared for R7.', 'Board Chair: cleared for R5 after the R4 FIX FIRST.', 'Chair Gate: cleared for R5 (`delay the merge` is heard now).']) for (const edited of [false, true]) {
    batch(`the ruling ${JSON.stringify(text)}${edited ? ', edited,' : ''} lets both PRs land`, (w, pr) => chaired(text, edited)(pr), [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
  }
  for (const text of CHAIRED) {
    const cleared = change => w => { chaired('Board Chair: cleared for R5.', false)(w.prs[2]); change(w); }, edit = chaired(text);
    batch(`the ruling edited to ${JSON.stringify(text)} after the first merge stops it`, cleared(once('merge 1', edit)), [1, 2, 3], stopped('still holds'), { writes: lands([1]) });
    batch(`the ruling edited to ${JSON.stringify(text)} after the approval stops it`, cleared(once('reviews 2', pr => { const [approval] = pr.reviews.splice(-1); edit(pr); pr.reviews.push(approval); })), [1, 2, 3], stopped('still holds'), { writes: [...lands([1]), 'reviews 2', 'dismissals 2'] });
  }
  batch('a merge that lands after its request timed out counts', (w, pr) => { pr.refuse = 'timed out'; once('dismissals 2', () => w.land('2'))(w); }, [1, 2, 3], /^Batch merged: 1, 2, 3/, { writes: [...lands([1, 2]), 'dismissals 2', ...lands([3])] });
  // R2 on PR 4629: somebody else lands PR 2 while the batch waits after PR 1. It has no approval of this batch, so nothing would say that
  // the two belong together. The helper stops there, and the approval of PR 1 still names both, which is what plan.js reads.
  for (const [name, event, reviews] of [['nothing', 'wait', []], ['a merge order of its own', 'wait', [{ user, state: 'APPROVED', body: 'Board (review): MERGE at ' + at(2) }]], ['an older batch approval', 'wait', [{ user, state: 'DISMISSED', body: 'Board (review): MERGE at ' + at(2) + '\n\nBatch (R598) on green main ' + TIP + ': PR 1 (x), PR 2 (x).\n\n<!-- review_verdict run 1 -->' }]], ['a copy of the tag', 'merge 1', []]]) {
    const w = batch('a PR that somebody else landed first, with ' + name, once(event, (pr, now) => {
      if (pr.info.merged) return;
      pr.reviews.push(...reviews, ...name === 'a copy of the tag' ? [{ user: { login: 'someone' }, state: 'APPROVED', body: now.prs[1].reviews[0].body }] : []);
      if (event === 'wait') now.land('2'); else { const land = now.land; now.land = n => { land(n); if (n === '1') { now.land = land; land('2'); } }; }
    }), [1, 2, 3], event === 'wait' ? [/^threw Batch stopped at PR 2: it landed without the approval of this batch\. Look at main before another merge\n/, /\nMerged: 1\. Stopped: 2\. Not tried: 3\.$/] : /^threw Batch stopped after PR 1 merged: main is at 2{40}, not at its squash 1{40}/, { writes: lands([1]) });
    check('the approval of PR 1 names PR 2 after ' + name, JSON.stringify(batchIn(w.prs[1].reviews, 'rcbailey12', 1)) === JSON.stringify({ start: TIP, prs: [1, 2, 3] }));
  }
  batch('a PR that another batch landed while its approval failed', once('reviews 2', (pr, w) => {
    pr.reviews.push({ user, state: 'APPROVED', body: 'Board (review): MERGE at ' + at(2) + '\n\nBatch (R598) on green main ' + TIP + ': PR 1 (x), PR 2 (x).\n\n<!-- review_verdict run 1 -->' });
    w.land('2');
    throw new Error('HTTP 422');
  }), [1, 2, 3], [/^threw Batch stopped at PR 2: it landed without the approval of this batch\. Look at main/, /\nMerged: 1\. Stopped: 2\. Not tried: 3\.$/], { writes: [...lands([1]), 'reviews 2'] });
  batch('a PR that lands in the second of its approval', once('reviews 2', (pr, w) => w.land('2')), [1, 2, 3], /^Batch merged: 1, 2, 3/, { writes: [...lands([1]), 'reviews 2', ...lands([3])] });
  batch('a merged PR whose approval cannot be read', (w, pr) => { pr.refuse = 'timed out'; once('dismissals 2', () => { w.land('2'); pr.unread = true; })(w); }, [1, 2, 3], [/^threw Batch stopped at PR 2: it landed, and the approval of this batch could not be read \(HTTP 502\)\. Look at main/, /Merged: 1\. Stopped: 2\. Not tried: 3\.$/], { writes: [...lands([1, 2]), 'dismissals 2'] });
  // Issue 4609: only this batch may move main, and only its own runs may still be open. Each change comes once before the approval of
  // PR 2 and once between its approval and its merge.
  const red = (event, conclusion = 'failure') => w => { w.runs = [{ ...nightly(conclusion), id: 90, event }, ...w.runs]; }, ends = conclusion => w => Object.assign(w.runs.find(run => run.head_sha === '1'.repeat(40)), { status: 'completed', conclusion });
  for (const [name, change, why] of [['an unrelated squash', w => w.land('e'), 'main moved to e{40} during this batch, and 1{40} was expected'], ['a nightly that turns red', red('schedule'), 'main is red in its newest full sweep \\(schedule, failure at d{40}, run 90\\)'],
    ['a manual sweep that turns red', red('workflow_dispatch'), 'main is red \\(failure at d{40}, run 90\\)'], ['a waiting run of somebody else', w => { w.runs = [{ ...mainRun(null, 'queued'), id: 91, event: 'push' }, ...w.runs]; }, 'has not finished \\(queued at e{40}'],
    ['a first run that ends green', ends('success'), 'the main checks run of this batch already ended \\(success at 1{40}'], ['a first run that fails', ends('failure'), 'already ended \\(failure at 1{40}'],
    ['a first run that is rerun', w => Object.assign(w.runs.find(run => run.head_sha === '1'.repeat(40)), { run_attempt: 2 }), 'already ended \\(in_progress at 1{40}'],
    ['a first run whose rerun was cancelled', w => Object.assign(ends('cancelled')(w), { run_attempt: 2 }), 'already ended \\(cancelled at 1{40}'],
    ['an older push run of somebody else that runs again', older('push'), 'a main checks run has not finished \\(in_progress at e{40}, run 40\\)'], ['an older manual run that runs again', older('workflow_dispatch'), 'a main checks run has not finished \\(in_progress at e{40}, run 40\\)']]) {
    batch(name + ' before the second approval stops it', once('wait', (pr, w) => change(w)), [1, 2, 3], stopped(why), { writes: lands([1]) });
    batch(name + ' after the second approval stops it', once('reviews 2', (pr, w) => change(w)), [1, 2, 3], stopped(why), { writes: [...lands([1]), 'reviews 2', 'dismissals 2'] });
  }
  // R1 on PR 4629: the first run ends green after the last look at it, right before the last PR lands. The planner would take that run
  // as the base of the last one, and test the first PR no more. So both approvals say where the batch started, and plan.js reads that.
  {
    const w = batch('a first run that ends green in the second before the last PR lands', once('merge 2', (pr, now) => ends('success')(now)), [1, 2], /^Batch merged: 1, 2\. The next main checks run tests them together/, { writes: lands([1, 2]) });
    const tells = (reviews, number) => { const got = batchIn(reviews, 'rcbailey12', number); return got?.start === TIP && got.prs.join() === '1,2'; };
    check('its approvals tell plan.js where the batch started, and with which PRs', [1, 2].every(n => tells(w.prs[n].reviews, n) && batchIn(w.prs[n].reviews, 'someone', n) === null));
    const small = batch('a batch with a tier 0 PR', both(all('0B'), says(neon)), [1, 2], /^Batch merged: 1, 2/, { tier0: ['2'], writes: lands([1, 2]) });
    check('its approvals tell the same', [1, 2].every(n => tells(small.prs[n].reviews, n)));
    const late = batch('the same when the last merge request timed out', (now, pr) => { pr.refuse = 'timed out'; once('dismissals 2', () => { ends('success')(now); now.land('2'); })(now); }, [1, 2], /^Batch merged: 1, 2/, { writes: [...lands([1, 2]), 'dismissals 2'] });
    check('a dismissed approval still tells it', late.prs[2].reviews[0].state === 'DISMISSED' && tells(late.prs[2].reviews, 2));
    const forged = batch('notes that name another start', undefined, [1, 2], /^Batch merged/, { notes: 'Batch (R598) on green main ' + 'f'.repeat(40) + ': PR 9', writes: lands([1, 2]) });
    check('the helper\'s own line counts, not its notes', tells(forged.prs[2].reviews, 2));
    const alone = { user, state: 'APPROVED', body: 'Board (review): MERGE at ' + at(2) };
    check('a later merge order outside a batch ends it', batchIn([...w.prs[2].reviews, alone], 'rcbailey12', 2) === null && tells([alone, ...w.prs[2].reviews], 2));
  }
  // R3 on PR 4629: a rerun keeps its old place in the list, so it can wait behind any number of finished runs. Each status is asked for
  // by itself, all pages of it, before the batch and before each of its writes.
  {
    const behind = count => Array.from({ length: count }, (none, i) => ({ ...green, id: 5000 - i, event: 'push' })), day = '2026-12-26T06:00:00Z';
    const buried = (part, count = 100) => w => { w.runs = [...w.runs.map(run => ({ created_at: day, ...run })), ...behind(count), { ...mainRun(null, 'queued'), id: 40, event: 'push', run_attempt: 2, created_at: '2026-12-01T06:00:00Z', ...part }]; };
    const waits = status => new RegExp(`a main checks run has not finished \\(${status} at e{40}, run 40\\)`);
    for (const status of ['requested', 'waiting', 'pending', 'queued', 'in_progress']) {
      for (const checkOnly of [false, true]) for (const count of [97, 98, 99, 100, 1200]) batch(`refuses a rerun that is ${status} behind ${count + 2} other runs` + (checkOnly ? ', check only' : ''), buried({ status }, count), [1, 2], [/^threw Batch refused\. Nothing was posted or merged\./, waits(status)], { checkOnly });
      batch(`a rerun that is ${status} at position 103 before the second approval stops it`, once('wait', (pr, w) => buried({ status })(w)), [1, 2, 3], stopped(waits(status).source), { writes: lands([1]) });
      batch(`a rerun that is ${status} at position 103 after the second approval stops it`, once('reviews 2', (pr, w) => buried({ status })(w)), [1, 2, 3], stopped(waits(status).source), { writes: [...lands([1]), 'reviews 2', 'dismissals 2'] });
    }
    for (const event of ['workflow_dispatch', 'schedule']) batch(`refuses a ${event} run that runs again at position 103`, buried({ event }), [1, 2], waits('queued'));
    batch('refuses a nightly that runs again under a newer green one', w => { w.runs = [...w.runs, { ...nightly(null), id: 40, status: 'in_progress', run_attempt: 2, head_sha: 'e'.repeat(40) }]; }, [1, 2], waits('in_progress'));
    batch('a nightly on its first try far down is passed over', buried({ event: 'schedule', run_attempt: 1 }), [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
    // One push run has stood in the queue since December 7, on its first try and with no job. It never starts, so it stops nothing.
    batch('a first try that was forgotten in the queue is passed over', buried({ run_attempt: 1 }), [1, 2, 3], /^Batch merged: 1, 2, 3/, { writes: lands([1, 2, 3]) });
    batch('refuses a rerun on page 2 of the queue', w => { buried({ run_attempt: 1 })(w); const [forgotten] = w.runs.splice(-1); w.runs.push(...Array.from({ length: 100 }, (none, i) => ({ ...forgotten, id: 900 - i, head_sha: 'c'.repeat(40) })), { ...forgotten, run_attempt: 2 }); }, [1, 2], waits('queued'));
    for (const [name, part] of [['came there less than a day ago', { created_at: '2026-12-25T06:00:01Z' }], ['came there exactly a day ago', { created_at: '2026-12-25T06:00:00Z' }], ['has no date', { created_at: undefined }], ['has started', { status: 'in_progress' }],
      ['waits for a person', { status: 'waiting' }], ['waits for another run', { status: 'pending' }], ['names no try', { run_attempt: undefined }]]) batch('refuses an old run that ' + name, buried({ run_attempt: 1, ...part }), [1, 2], waits(part.status ?? 'queued'));
    // It moves on while the lists are read: each step comes right before one of the questions.
    const steps = ['requested', 'waiting', 'pending', 'queued', 'in_progress', ''];
    for (const [at, status] of steps.slice(0, 5).entries()) for (const to of steps.slice(at + 1, 5)) for (const when of steps) {
      batch(`refuses a rerun that goes from ${status} to ${to} before the question for ${when || 'the newest'}`, w => { buried({ status })(w); w.asked = now => { if (now === when) w.runs.at(-1).status = to; }; }, [1, 2], [/^threw Batch refused/, new RegExp(`has not finished \\((?:${status}|${to}) at e{40}, run 40\\)`)]);
    }
    batch('refuses a rerun that ends green while the lists are read', w => { buried({ status: 'queued' }, 50)(w); let seen = false; w.asked = now => { if (now === 'queued') seen = true; else if (now === '' && seen) Object.assign(w.runs.at(-1), { status: 'completed', conclusion: 'success' }); }; }, [1, 2], /lists one main checks run as not finished and as success \(/);
    // Issue 4984: every one of these lists can show a run that no other one does, so each is asked for, and asked for once. The first is for the tip of main.
    const questions = [];
    batch('a settled main', w => { w.asked = now => questions.push(now); }, [1, 2], /^Batch check passed/, { checkOnly: true });
    check('eight questions prove main settled: ' + questions, questions.join() === ',requested,waiting,pending,queued,in_progress,schedule,workflow_dispatch,');
    // GitHub can count a run for a moment that it does not list.
    check('it asks again', batch('a count that is ahead of the list for a moment', w => { w.unlisted = { pending: 2, queued: 1 }; }, [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) }).waits === 4);
    batch('refuses a count that stays ahead of the list', w => { w.unlisted = { pending: 99 }; }, [1, 2], /- main: GitHub counts 1 pending main checks runs and lists 0, so one could hide$/);
    for (const [name, answer] of [['no page', () => []], ['a page with no list', () => [{ total_count: 0 }]], ['a page with no count', () => [{ workflow_runs: [] }]], ['a message', () => ({ message: 'Not Found' })]]) {
      batch('refuses ' + name + ' for a status', w => { w.answer = status => status === 'queued' ? answer() : undefined; }, [1, 2], /- main: GitHub gave no list of the queued main checks runs$/);
    }
  }
  // R4 on PR 4629: a full sweep keeps its old place too, so one that was green in the newest 100 can end red behind them, pushed there by
  // the batch's own first merge. The newest of each kind is asked for by itself, and a batch needs one that proves main green.
  {
    const list = (event, count, ...more) => w => { w.runs = [green, ...Array.from({ length: count }, (none, i) => ({ ...green, id: 5000 - i, event: 'push' })), { ...mainRun('success', 'completed', 'e'.repeat(40)), id: 60, event }, ...more]; };
    const reruns = (conclusion = 'failure') => w => Object.assign(w.runs.find(run => run.id === 60), { run_attempt: 2, status: 'completed', conclusion }), red = (event, conclusion = 'failure') => new RegExp(`main is red in its newest full sweep \\(${event}, ${conclusion} at e{40}, run 60\\)`);
    const fine = { writes: lands([1, 2]) }, older = event => ({ ...nightly('success'), id: 30, event });
    for (const event of ['schedule', 'workflow_dispatch']) {
      // At position 99, 100, 101, 102 and 1,202 before the batch starts, and one further down when PR 2 is looked at.
      for (const count of [97, 98, 99, 100, 1200]) {
        const start = list(event, count, older('schedule'), older('workflow_dispatch')), then = (when, change = reruns()) => w => { start(w); once(when, (pr, now) => change(now))(w); }, name = `a ${event} sweep at position ${count + 2} that `;
        batch(name + 'stays green', start, [1, 2], /^Batch merged: 1, 2/, fine);
        batch(name + 'ends red before the second approval stops it', then('wait'), [1, 2, 3], stopped(red(event).source), { writes: lands([1]) });
        batch(name + 'ends red after the second approval stops it', then('reviews 2'), [1, 2, 3], stopped(red(event).source), { writes: [...lands([1]), 'reviews 2', 'dismissals 2'] });
        batch(name + 'ends green again', then('wait', reruns('success')), [1, 2], /^Batch merged: 1, 2/, fine);
        for (const checkOnly of [false, true]) batch(name + 'is red from the start' + (checkOnly ? ', check only' : ''), w => { start(w); reruns()(w); }, [1, 2], [/^threw Batch refused\. Nothing was posted or merged\./, red(event)], { checkOnly });
      }
      for (const conclusion of ['timed_out', 'startup_failure', 'action_required', 'neutral', null]) batch(`refuses a ${event} sweep far down that ended as ${conclusion}`, w => { list(event, 150)(w); reruns(conclusion)(w); }, [1, 2], red(event, conclusion ?? 'completed'));
      const other = event === 'schedule' ? 'workflow_dispatch' : 'schedule', next = { ...nightly('failure'), id: 50, event: other, head_sha: 'f'.repeat(40) };
      batch(`a green ${event} sweep clears an older red ${other} one, both far down`, list(event, 150, next), [1, 2], /^Batch merged: 1, 2/, fine);
      batch(`a red ${event} sweep under a newer green ${other} one, both far down`, w => { list(event, 150)(w); reruns()(w); w.runs.splice(-1, 0, { ...next, id: 70, conclusion: 'success' }); }, [1, 2], /^Batch merged: 1, 2/, fine);
      batch(`a red ${event} sweep of another branch is not about main`, w => { list(event, 150)(w); w.runs.splice(-1, 0, { ...next, id: 70, event, head_branch: 'x' }); }, [1, 2], /^Batch merged: 1, 2/, fine);
      batch(`a skipped ${event} sweep is passed over`, w => { list(event, 150)(w); w.runs.splice(-1, 0, { ...next, id: 70, event, conclusion: 'skipped' }); }, [1, 2], /^Batch merged: 1, 2/, fine);
      // GitHub can leave a run out of the newest list for a moment. The other list still has it, in its right place.
      batch(`refuses a red ${event} sweep that only its own list shows`, w => { w.runs = [{ ...next, id: 90, event }, ...w.runs]; w.answer = (asked, page) => asked ? undefined : { ...page, workflow_runs: page.workflow_runs.filter(run => run.id !== 90) }; }, [1, 2], new RegExp(`newest full sweep \\(${event}, failure at f{40}, run 90\\)`));
      batch(`more than 100 ${event} sweeps`, w => { list(event, 150)(w); w.runs.push(...Array.from({ length: 150 }, (none, i) => ({ ...older(event), id: 29 - i }))); }, [1, 2], /^Batch merged: 1, 2/, fine);
      // A lookup that fails proves nothing, before the batch and in the middle of it.
      for (const [name, answer, why] of [['an error', () => { throw new Error('HTTP 502'); }, 'HTTP 502'], ['no page', () => [], 'GitHub gave no list'], ['nothing', () => null, 'GitHub gave no list'], ['a message', () => ({ message: 'Not Found' }), 'GitHub gave no list'], ['a page with no list', () => ({ total_count: 1 }), 'GitHub gave no list'], ['a page with no count', () => ({ workflow_runs: [] }), 'GitHub gave no list'], ['a count with no run', () => ({ total_count: 1, workflow_runs: [] }), `GitHub counts 1 ${event} main checks runs and lists 0, so one could hide`]]) {
        const breaks = w => { w.answer = asked => asked === event ? answer() : undefined; };
        for (const checkOnly of [false, true]) batch(`refuses ${name} for the ${event} sweeps` + (checkOnly ? ', check only' : ''), breaks, [1, 2], [/^threw Batch refused\. Nothing was posted or merged\./, new RegExp('- main: ' + why)], { checkOnly });
        batch(`${name} for the ${event} sweeps before the second approval stops it`, once('wait', (pr, w) => { if (w.prs[1].info.merged) breaks(w); }), [1, 2, 3], stopped(why), { writes: lands([1]) });
        batch(`${name} for the ${event} sweeps after the second approval stops it`, once('reviews 2', (pr, w) => breaks(w)), [1, 2, 3], stopped(why), { writes: [...lands([1]), 'reviews 2', 'dismissals 2'] });
      }
      // It ends red while the lists are read, right before any one of the questions.
      for (const when of ['requested', 'waiting', 'pending', 'queued', 'in_progress', 'schedule', 'workflow_dispatch', '']) for (const status of ['queued', 'in_progress']) {
        batch(`refuses a ${event} rerun, ${status} far down, that ends red before the question for ${when || 'the newest'}`, w => { list(event, 150, older('schedule'))(w); Object.assign(w.runs.at(-2), { status, conclusion: null, run_attempt: 2 }); w.asked = now => { if (now === when) reruns()(w); }; }, [1, 2], [/^threw Batch refused/, /run 60\)/]);
      }
    }
    // A rerun that is over before anybody sees it run. The kinds are asked for after the statuses and the newest runs last, so it shows.
    for (const count of [40, 150]) for (const when of [...(count < 100 ? ['', 'workflow_dispatch'] : []), 'schedule', 'in_progress', 'queued', 'pending', 'waiting', 'requested']) {
      batch(`refuses a nightly at position ${count + 2} that ends red at once before the question for ${when || 'the newest'}`, w => { list('schedule', count)(w); w.asked = now => { if (now === when) reruns()(w); }; }, [1, 2], [/^threw Batch refused/, red('schedule')]);
    }
    const none = /- main: no finished full sweep of main was found, nightly or manual, so nothing proves all of it green$/;
    const gone = (pr, w) => { if (w.prs[1].info.merged) w.runs = w.runs.filter(run => run.id !== 60); };
    batch('the only full sweep is gone before the second approval', w => { list('schedule', 150)(w); once('wait', gone)(w); }, [1, 2, 3], stopped('no finished full sweep of main was found'), { writes: lands([1]) });
    batch('the only full sweep is gone after the second approval', w => { list('schedule', 150)(w); once('reviews 2', gone)(w); }, [1, 2, 3], stopped('no finished full sweep of main was found'), { writes: [...lands([1]), 'reviews 2', 'dismissals 2'] });
    batch('refuses a list of 120 where GitHub counts one more', w => { w.runs = [green, ...Array.from({ length: 120 }, (none, i) => ({ ...nightly(null), id: 200 - i, status: 'in_progress', run_attempt: 1 })), nightly('success')]; w.unlisted = { in_progress: 99 }; }, [1, 2], /- main: GitHub counts 121 in_progress main checks runs and lists 120, so one could hide$/);
    for (const [name, runs] of [['no sweep at all', []], ['a nightly on its first try as the only one', [{ ...nightly(null), status: 'in_progress', run_attempt: 1 }]], ['a cancelled manual sweep as the only one', [{ ...nightly('cancelled'), event: 'workflow_dispatch' }]], ['a skipped nightly as the only one', [nightly('skipped')]]]) {
      for (const checkOnly of [false, true]) batch('refuses ' + name + (checkOnly ? ', check only' : ''), w => { w.runs = [green, ...runs]; }, [1, 2], none, { checkOnly });
    }
    batch('refuses a cancelled nightly far down', w => { list('schedule', 150)(w); reruns('cancelled')(w); }, [1, 2], red('schedule', 'cancelled'));
    batch('a cancelled manual sweep far down is passed over', w => { list('workflow_dispatch', 150, older('schedule'))(w); reruns('cancelled')(w); }, [1, 2], /^Batch merged: 1, 2/, fine);
    batch('refuses a red nightly under a cancelled manual sweep, both far down', w => { list('workflow_dispatch', 150, { ...nightly('failure'), id: 50 })(w); reruns('cancelled')(w); }, [1, 2], /newest full sweep \(schedule, failure at d{40}, run 50\)/);
    batch('tonight\'s nightly still runs over a green one, both far down', list('schedule', 150, { ...nightly(null), id: 70, status: 'in_progress', run_attempt: 1 }), [1, 2], /^Batch merged: 1, 2/, fine);
    check('it asks again for the sweeps', batch('a sweep that is counted before it is listed', w => { w.unlisted = { schedule: 2, workflow_dispatch: 1 }; }, [1, 2], /^Batch merged: 1, 2/, fine).waits === 4);
  }
  // R5 on PR 4629: one list can be older than another, so a stale first try that was green took the place of its red rerun. The highest attempt
  // of a run counts, whichever list shows it, and two lists that do not agree on one attempt settle nothing.
  {
    const list = (event, count) => w => { w.runs = [green, ...Array.from({ length: count }, (none, i) => ({ ...green, id: 5000 - i, event: 'push' })), { ...nightly('success'), id: 60, event, run_attempt: 1 }, { ...nightly('success'), id: 30, event }]; };
    const shows = (asks, part, only = () => true) => w => { let n = 0; w.answer = (asked, page) => asked === asks && only(++n, w) ? { ...page, workflow_runs: page.workflow_runs.flatMap(run => run.id === 60 ? [part].flat().map(one => ({ ...run, ...one })) : [run]) } : undefined; };
    const fine = { writes: lands([1, 2]) }, first = { run_attempt: 1, status: 'completed', conclusion: 'success' }, ended = conclusion => ({ run_attempt: 2, status: 'completed', conclusion });
    const both = (...changes) => w => changes.forEach(change => change(w)), truth = part => w => Object.assign(w.runs.find(run => run.id === 60), part);
    for (const event of ['schedule', 'workflow_dispatch']) {
      const red = new RegExp(`main is red in its newest full sweep \\(${event}, failure at d{40}, run 60\\)`), apart = (...said) => new RegExp(`GitHub lists one main checks run as ${said.join(' and as ')} \\(${event}, attempt \\d at d{40}, run 60\\)`);
      // Every list tells the truth but the newest 100, or but the one of this kind. The exact case: PR 2 has its approval, then one stale page.
      for (const [name, asks] of [['the newest runs', ''], [`the ${event} sweeps`, event]]) for (const [what, old] of [['the green first try', first], ['a green try with no number', { ...first, run_attempt: undefined }]]) {
        const stale = both(truth(ended('failure')), shows(asks, old));
        for (const checkOnly of [false, true]) batch(`refuses a red ${event} rerun where ${name} still show ${what}` + (checkOnly ? ', check only' : ''), both(list(event, 5), stale), [1, 2], [/^threw Batch refused\. Nothing was posted or merged\./, red], { checkOnly });
        for (const [when, writes] of [['wait', lands([1])], ['reviews 2', [...lands([1]), 'reviews 2', 'dismissals 2']]]) {
          batch(`a red ${event} rerun at ${when} where ${name} still show ${what} stops it`, both(list(event, 5), once(when, (pr, w) => { if (w.prs[1].info.merged) stale(w); })), [1, 2, 3], stopped(red.source), { writes });
          batch(`a red ${event} rerun at ${when} where one page of ${name} shows ${what} stops it`, both(list(event, 5), once(when, (pr, w) => { if (w.prs[1].info.merged) both(truth(ended('failure')), shows(asks, old, n => n === 1))(w); })), [1, 2, 3], stopped(red.source), { writes });
        }
      }
      batch(`a green ${event} rerun where its own list still shows the red first try`, both(list(event, 5), truth(ended('success')), shows(event, { ...first, conclusion: 'failure' })), [1, 2], /^Batch merged: 1, 2/, fine);
      for (const [name, rows] of [['newest first', [ended('failure'), first]], ['oldest first', [first, ended('failure')]]]) for (const asks of ['', event]) batch(`refuses a red ${event} rerun in one list with its first try, ${name}, for ${asks || 'the newest'}`, both(list(event, 5), truth(ended('failure')), shows(asks, rows)), [1, 2], red);
      // The same attempt, and two answers.
      for (const run_attempt of [1, 2, undefined]) for (const [one, two] of [['success', 'failure'], ['failure', 'success'], ['success', 'cancelled'], ['cancelled', 'success'], ['success', 'skipped'], ['skipped', 'success'], ['success', 'timed_out'], ['success', null], ['in_progress', 'success'], ['success', 'in_progress'], ['queued', 'success']]) {
        const row = said => ['in_progress', 'queued'].includes(said) ? { run_attempt, status: said, conclusion: null } : { run_attempt, status: 'completed', conclusion: said };
        const word = said => ['in_progress', 'queued'].includes(said) ? 'not finished' : said ?? 'completed', change = both(truth(row(two)), shows(event, row(one)));
        const says = new RegExp(apart(`(?:${word(one)}|${word(two)})`, `(?:${word(one)}|${word(two)})`).source + `|main is red|has not finished`);
        batch(`refuses a ${event} sweep, attempt ${run_attempt}, that is ${one} in its own list and ${two} in the newest`, both(list(event, 5), change), [1, 2], [/^threw Batch refused\. Nothing was posted or merged\./, says]);
        batch(`the same after the second approval stops it, ${event} ${run_attempt} ${one} ${two}`, both(list(event, 5), once('reviews 2', (pr, w) => change(w))), [1, 2, 3], stopped(`(?:${says.source})`), { writes: [...lands([1]), 'reviews 2', 'dismissals 2'] });
      }
      batch(`refuses a ${event} sweep far down that its own list shows with two answers`, both(list(event, 150), shows(event, [{ ...first, run_attempt: 2 }, ended('failure')])), [1, 2], apart('success', 'failure'));
    }
    // The run of the batch itself starts, or is dropped for a newer one, while the lists are read. Only one that ended stops the batch.
    const own = (before, after) => once('wait', (pr, w) => { const mine = w.runs.find(run => run.head_sha === w.prs[1].info.merge_commit_sha); if (!mine) return; Object.assign(mine, before); w.asked = asked => { if (asked === 'schedule') Object.assign(mine, after); }; });
    const waits = { status: 'queued', conclusion: null }, over = conclusion => ({ status: 'completed', conclusion });
    for (const [name, after] of [['starts', { status: 'in_progress' }], ['is dropped from the queue', over('cancelled')]]) batch(`the batch goes on when its own run ${name} while the lists are read`, own(waits, after), [1, 2, 3], /^Batch merged: 1, 2, 3/, { writes: lands([1, 2, 3]) });
    for (const conclusion of ['success', 'failure']) batch(`its own run that ends in ${conclusion} while the lists are read stops it`, own(waits, over(conclusion)), [1, 2, 3], stopped(`already ended \\(not finished and ${conclusion} at`), { writes: lands([1]) });
    batch('refuses a run that leaves the queue after a day while the lists are read', w => { w.runs = [...w.runs, { ...mainRun(null, 'queued'), id: 40, event: 'push', run_attempt: 1, created_at: '2026-12-07T00:00:00Z' }].map(run => ({ created_at: '2026-12-25T00:00:00Z', ...run })); w.asked = asked => { if (asked === 'in_progress') w.runs.at(-1).status = 'in_progress'; }; }, [1, 2], [/^threw Batch refused/, /has not finished \(in_progress at e{40}, run 40\)/]);
  }
  batch('a nightly on its first try is passed over', w => { w.runs = [...w.runs, { ...nightly(null), status: 'in_progress', id: 41, run_attempt: 1 }]; }, [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
  batch('a first run that was dropped from the queue is fine', once('wait', (pr, w) => ends('cancelled')(w)), [1, 2, 3], /^Batch merged: 1, 2, 3/, { writes: lands([1, 2, 3]) });
  batch('a squash that lands between the last check and the merge', once('merge 1', (pr, w) => w.land('e')), [1, 2, 3], [/^threw Batch stopped after PR 1 merged: its squash 1{40} landed on e{40}, and d{40} was expected\./, /Merged: 1\. Not tried: 2, 3\.$/], { writes: lands([1]) });
  batch('the same at the last PR', once('merge 2', (pr, w) => w.land('e')), [1, 2], [/^threw Batch stopped after PR 2 merged: its squash 2{40} landed on e{40}, and 1{40} was expected\./, /Merged: 1, 2\. Not tried: none\.$/], { writes: lands([1, 2]) });
  check('waits for the new tip', batch('a tip that arrives late', w => { w.lag = 3; }, [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) }).waits === 7);
  batch('a tip that never arrives', w => { w.lag = 99; }, [1, 2], /^threw Batch stopped after PR 1 merged: main is at d{40}, not at its squash 1{40}/, { writes: lands([1]) });
  batch('a merge with no squash commit', w => { const land = w.land; w.land = n => { land(n); w.prs[1].info.merge_commit_sha = null; }; }, [1, 2], /stopped after PR 1 merged: GitHub gave no squash commit for it/, { writes: lands([1]) });
  // R603: HOME is a folder of this test, so no refusal here can reach the real friction log.
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'review-verdict-home-')), log = path.join(home, 'Downloads', 'voidsworn_test', 'desk', 'telemetry', 'friction.jsonl');
  process.on('exit', () => fs.rmSync(home, { recursive: true, force: true, maxRetries: 3 }));
  const cliWith = (more, ...args) => spawnSync(process.execPath, [path.join(__dirname, '../../../tools/pc/review_verdict.js'), ...args], { encoding: 'utf8', windowsHide: true,
    env: { ...process.env, PATH: '', Path: '', HOME: home, USERPROFILE: home, VS_FRICTION_FILE: '', ...more } }), cli = (...args) => cliWith({ VS_NO_FRICTION_LOG: '1' }, ...args);
  for (const [name, args, want] of [['--check-only outside a batch is refused', ['1', SHA, 'board', 'MERGE', 'no-ryan-signoff', __filename, '--check-only'], /only go with batch/],
    ...[['--tier1', '1'], ['--tier2', '1'], ['--max-tier', '1']].map(flag => [flag[0] + ' outside a batch is refused', ['1', SHA, 'board', 'MERGE', 'no-ryan-signoff', __filename, ...flag], /only go with batch/]),
    ['the command line reads the top tier', ['batch', '1@' + at(1), '2@' + at(2), 'no-ryan-signoff', __filename, '--max-tier', '3'], /--max-tier is 0, 1 or 2/], ['the command line reads the tier 1 names', ['batch', '1@' + at(1), '2@' + at(2), 'no-ryan-signoff', __filename, '--tier1', '3'], /PR 3 is named tier 1 but is not in the batch/], ['the command line reads the tier 2 names', ['batch', '1@' + at(1), '2@' + at(2), 'no-ryan-signoff', __filename, '--tier2', '3'], /PR 3 is named tier 2 but is not in the batch/], ['--repair-main in a batch is refused', ['batch', '1@' + at(1), '2@' + at(2), 'no-ryan-signoff', __filename, '--repair-main'], /never do/],
    ['the command line reads its pins', ['batch', '1@' + at(1), '1@' + at(1).toUpperCase(), 'no-ryan-signoff', __filename], /PR 1 is in the batch twice/]]) { const r = cli(...args); check(name, r.status === 1 && want.test(r.stderr)); }

  {
  const same = (name, got, want) => { const ok = JSON.stringify(got) === JSON.stringify(want); check(name + (ok ? '' : `: ${JSON.stringify(got)}, not ${JSON.stringify(want)}`), ok); };
  // R603: which refusals of the command line are friction, and of what kind. A usage error is none.
  const kindOf = said => frictionOf(said)?.[0];
  for (const [said, kind] of [['The approval request failed: gh: Unprocessable Entity (HTTP 422). Auto-merge was not requested. GitHub shows no approval from this run.', 'self_approve_422'], ['The receipt request failed: gh: x\ny (HTTP 422)', 'self_approve_422'],
    ['The approval request failed: read timed out. Auto-merge was not requested.', undefined], ['A review still holds this PR: chair HOLD', 'chair_gate_regex'], ['A review still holds this PR: neon FIX FIRST', undefined],
    ['Batch refused. Nothing was posted or merged.\n- PR 2: round 3 ended in FIX FIRST and the Board Chair has not ruled (R597)', 'chair_gate_regex'], ['Batch refused. Nothing was posted or merged.\n- PR 2: the Board Chair holds it with a vs-chair tag (R597)', 'chair_gate_regex'],
    ['Batch refused. Nothing was posted or merged.\n- PR 2 preflight: source size: 301 added source lines, over the 300 line cap (R603).', 'oversized_pr_split'], ['Batch refused. Nothing was posted or merged.\n- PR 2: it conflicts with main', 'other'],
    ['Batch stopped at PR 2: the head moved', 'other'], ['Usage: node tools/pc/review_verdict.js PR SHA', undefined], ['PR 1 is in the batch twice. Nothing was posted.', undefined], ['PR closed or head changed. Review the current commit before posting.', undefined]]) {
    same('friction of ' + JSON.stringify(said.slice(0, 90)), kindOf(said), kind);
  }
  // The refusals that postVerdict and postBatch really make read the same way.
  const refusal = run => { try { run(); } catch (error) { return kindOf(error.message); } };
  const order = { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'ok' };
  same('friction of a real 422', refusal(() => postVerdict(order, args => { throw new Error(args.includes('-X') ? 'gh: Unprocessable Entity (HTTP 422)' : 'HTTP 502'); })), undefined);
  const shim = makeShim({ author: 'someone' }), refuses = (args, input) => { if (args.includes('-X') && args.some(arg => /\/pulls\/1\/reviews$/.test(arg))) throw new Error('gh: Unprocessable Entity (HTTP 422)'); return shim(args, input); };
  same('friction of an approval GitHub refuses', refusal(() => postVerdict(order, refuses)), 'self_approve_422');
  same('friction of a batch that cannot be read', refusal(() => postBatch({ prs: [{ pr: '1', sha: at(1) }, { pr: '2', sha: at(2) }], signoff: 'no-ryan-signoff', notes: 'ok' }, () => { throw new Error('HTTP 502'); })), 'other');
  // The command line writes one line for a refusal, none for a usage error and none when it is told so. The answer stays the same.
  const lines = file => fs.existsSync(file) ? fs.readFileSync(file, 'utf8').split('\n').filter(Boolean).map(line => JSON.parse(line)) : [], mine = path.join(home, 'mine.jsonl');
  const pins = ['batch', '1@' + at(1), '2@' + at(2), 'no-ryan-signoff', __filename], single = ['1', SHA, 'board', 'MERGE', 'no-ryan-signoff', __filename];
  for (const [name, more, args, want] of [['a batch', { VS_NO_FRICTION_LOG: '' }, pins, [1, 0]], ['a batch with a log of its own', { VS_NO_FRICTION_LOG: '', VS_FRICTION_FILE: mine }, pins, [1, 1]], ['a batch with no log', { VS_NO_FRICTION_LOG: '1' }, pins, [1, 1]],
    ['a usage error', { VS_NO_FRICTION_LOG: '' }, ['batch', '1'], [1, 1]], ['a verdict with no GitHub', { VS_NO_FRICTION_LOG: '' }, single, [1, 1]], ['a batch whose log is a folder', { VS_NO_FRICTION_LOG: '', VS_FRICTION_FILE: home }, pins, [1, 1]]]) {
    const { status, stdout, stderr } = cliWith(more, ...args), silent = cli(...args);
    same(`${name}: the friction log`, [status, lines(log).length, lines(mine).length], [1, ...want]);
    same(`${name}: the answer is the same`, [stdout, stderr], [silent.stdout, silent.stderr]);
  }
  const [{ ts, ...entry }] = lines(log);
  same('the friction line of a batch', entry, { agent: 'tool', seat: 'tool', friction_type: 'other', minutes_lost: 2, root_cause: 'the batch was refused', one_line_fix: 'fix the named PRs' });

  // R603 (Bundle A3a, issue 5347): the tag that allows a size is PR-wide (surviving follow-up fix pushes) and is no hold, no clear and no verdict to any reader.
  const tag = `<!-- vs-chair action=allow_size at=${SHA} -->`, prWide = '<!-- vs-chair action=allow_size -->', says = body => ({ user: { login: 'rcbailey12' }, created_at: '2026-12-27T00:00:00Z', body });
  for (const body of [tag, 'Size allowed: one generated table.\n\n' + tag, prWide, 'Size allowed PR-wide.\n\n' + prWide]) {
    same('the size tag: ' + JSON.stringify(body.slice(0, 30)), [chairAllowsSize([says(body)], SHA), chairAllowsSize([says(body)], at(2)), [...verdictsAt([says(body)], SHA)], [...looseAt([says(body)], [SHA])], round4ChairGate([says(body)]).blocked], [true, true, [], [], false]);
    const three = [1, 2, 3].map(n => says(`Astra blind review R${n}: FIX FIRST at ${at(n)}`));
    same('the size tag clears no round', round4ChairGate([...three, says(body)]).blocked, true);
    same('the size tag leaves a pass alone', [...verdictsAt([says('Neon blind review R1: CODE PASS at ' + SHA), says(body)], SHA)], [['neon', 'CODE PASS']]);
  }
  }
}

// Issue 4984: Artoo writes evidence under its own label (RULEBOOK 2.7), a whole paragraph on the first line. The first two notes held PRs 4972 and 4973 as
// the Board. Only proven shapes of evidence are free, and words that a line only quotes. Every stop still holds, wherever it stands in the note.
{
  const holds = (...posts) => [...new Map([...looseAt(posts, [SHA]), ...verdictsAt(posts, undefined)])].filter(([, word]) => word !== 'CODE PASS').map(([name]) => name).sort().join();
  const row = (name, got, want) => { const ok = JSON.stringify(got) === JSON.stringify(want); if (!ok) failed++; console.log(`${ok ? 'PASS' : 'FAIL'} Artoo: ${JSON.stringify(name).slice(0, 110)}${ok ? '' : ': ' + JSON.stringify(got) + ', not ' + JSON.stringify(want)}`); };
  const label = 'Artoo (technical review): ', LIVE = ['**Artoo\u2019s review:** [R2 shard 5](https://github.com/x/y/actions/runs/5) shows 12 failures. `check.gd:16` orders the cancelled miss (`battle left`) right before the cancelled hit. Do not relax the 24 real-opening test.',
    '**Artoo\u2019s review:** Verified at `296b98a79c3e`: `wing.gd:147` calls `get_meta("craft_gun", null)` every time. Most craft never carry that metadata.', '**Artoo\'s review:** Two gaps.\n\n1. **Fixture:** `a.gd:16` orders the cancelled miss first.\n2. The next arm waits 20 s, and most craft never carry that key.\n\n```js\nstore.clear()\n```\n\nRerun the shard.'];
  const LABELS = [label, '**Artoo\'s review:** ', '**Artoo\u2019s review:** Verified at `296b98a79c3e`: ', '**Artoo\u2019s review:** at `296b98a79c3e`: ', `**Artoo\u2019s review** at \`${OLD}\`: `];
  const PROSE = ['Most craft NEVER CARRY that key.', 'the run was CANCELLED by the queue.', 'the logout REVOKES the token.', 'it fires on `NEVER CARRY`, `CANCELLED`, `REVOKES` and `HOLD`.', 'the helper printed "board NEVER CARRY" here.', 'the check asserts `DO NOT MERGE` as an example.', 'the lane was cancelled and the holder never carries a lock.',
    'Shard 3 rejects the raw image save.', 'The fixture does not carry the two new scripts.', 'The buffers no longer match.', 'Line 16 orders the cancelled miss before the cancelled hit.', 'Add a failed write, not just an invalid initial path.', '`ceilings_guard.js:140` rejects every new entry.', 'It logs the key before cancelling the battle.', 'The new `_paint_hold_cap` check passes.', 'Read [the visuals](https://github.com/x/y/blob/main/godot/world/blocker_visuals.gd#L292) first.', 'Tests cover `HOLD`.', 'The new tests cover `HOLD`, `VETO` and `NEVER CARRY`.', 'Tests for `FIX FIRST` are missing.', 'The fixture includes `BLOCKED`.', 'Read `docs/blocked-rows/note.md` first.', 'We read it twice, and the logout revokes the token.'];
  // A denial is free as a whole sentence at the end of the first line, with only these words of the live notes after it.
  const CLEAR = ['No remaining merge hold from those findings.', 'I would not hold this PR on the removed filter.', 'There is no remaining merge hold.', 'This doesn\u2019t block the merge.', 'No need to hold this PR. I did not rerun the bake.', 'No remaining hold from this specific source finding.\n\nOriginal finding:\n\nArtoo\u2019s review (`aa @ bb`): two gaps.'];
  for (const note of [...LIVE, ...[...PROSE, ...CLEAR, ...CLEAR.map(text => 'The copy keeps the zone. ' + text)].flatMap(text => LABELS.map(lead => lead + text))]) {
    row(note, [holds(said(note)), verdictsAt([passes[0], said(note)], OLD).get('neon'), round4ChairGate([said(note)]).blocked], ['', 'CODE PASS', false]);
  }
  for (const text of ['Fixture for the words `NEVER CARRY`, `CANCELLED`, `REVOKES` and `HOLD`.', 'The helper printed "board CANCELLED" for a clean note.', '`NEVER CARRY` is a phrase that the reader skips.', 'R2: `_run_cut` calls `cancelled()` first.', 'Tests cover `HOLD`.']) row(text, holds(said(text)), '');
  row('a label 65,000 characters deep', holds(said('Artoo\u2019s review:'.repeat(4400) + ' a gap.')), '');
  // Every stop of the reviews of this change, and what else a reviewer would write. Each one holds behind every label, after evidence and in the lines below.
  const list = text => text.replaceAll('<sha>', OLD).split('|'), STOPS = [...list('HOLD while I rerun tests.|The approval is cancelled.|R2: rejected. The parser hangs.|I withdraw my pass.|The earlier pass is void.|All passes are revoked.|Both passes are withdrawn.|This pass is no longer valid.|NEVER CARRY these passes forward.|DO NOT CARRY these passes forward.|Board NEVER CARRY the old pass.|HOLD these PRs.|Board HOLD all merges.' +
    '|HOLD|`HOLD`|**HOLD** at <sha>|hold this PR|R2: HOLD|Row 4 crashes, so HOLD.|Row 4 crashes, HOLD the merge.|Please HOLD for Ryan|Marked HOLD, see row 4.|Marked HOLD until green.|NEVER CARRY the old result over.|NEVER CARRY that key in a pool.|BLOCKING at <sha>|VETO|do not merge until green.|DO NOT CARRY FORWARD|Neon\u2019s CODE PASS is withdrawn.|Astra: CODE PASS is void|superseded by R2.|Tests cover `HOLD`. HOLD this PR.|Tests cover `HOLD`, so HOLD.' +
    '|on-hold until green.|Status: on-hold pending green.|HOLD/WAIT until green.|The earlier pass does not hold.|The wake hold stays. HOLD.|I say hold the wake.|Verdict: wake rejection.|All rows: HOLD.|The Astra pass is cancelled by the queue.|The queue cancelled the Neon pass.|The rebase voids the pass.|The rebase cancels both passes.|Superseded, so do not carry it.|Withdrawn.|Cancelled.|Rejected.|Blocked.|Hold it.|Hold off.' +
    '|Hold for now, the worker rejects stale rows.|The worker rejects stale rows, so hold.|The worker rejects stale rows - HOLD.|The worker rejects stale rows (HOLD).|The run was cancelled and the PR is held.|While the worker is held, hold the merge.|The cancelled miss means FIX FIRST.|The held worker means hold.|My CODE PASS no longer stands.|This no longer passes.|Opus withdraws.|Consider this blocked.|Blocking until green.|Cancelling my approval.|Cancel auto-merge.|Revoke the pass.|Void.')];
  // The same, but a line below the first is read as in any other comment, and there these say too little.
  const FIRST = list('Neon has revoked its previous approval.|Blocker found in row 4.|no merge at <sha>|This does not pass and blocks this PR.|Row 4 is not fixed and blocks this PR.|Row 4 does not pass and holds the merge.|Not fixed: blocks this PR.|no green checks - blocks this PR.|Row 4 crashes, so `HOLD`.|do not carry this pass forward|never carry these passes forward|The crash is a blocker.|agreed, the Board holds the merge.|the merge is blocked on row 4.|Ryan says hold it.|Neon revokes its pass.' +
    '|the pass must not carry.|don\u2019t carry the Neon pass over.|I withdraw my earlier finding.|the owner approval lifts that timing hold.|Tests cover the wake: `HOLD`.|Row 4 is on-hold.|The go-ahead was cancelled.|This verdict will not hold.|The R1 evidence no longer covers this commit.|The receipt no longer matches the head.|The wake is held until green.|The crash blocks everyone.|The crash blocks CI.|Frames hold until green.|Tests hold the merge.|Wait while the wake is held.|Yes, hold.|Let\u2019s hold the wake.|The bake is on hold.' +
    '|The wake must be held.|The old result must not carry.|Craft never carry these passes.|The rebase cancels it.|The new head cancels the old one.|Hold everything.|The cancelled miss blocks the merge.|It no longer has my support.|Codex\u2019s hold stands.|The camera hold stays until green.|Firm hold here.|A hold on the wake.|Consider the wake held.|Count me as blocking.|Holding for green.|Reject the wake.' +
    // Close to a shape of evidence, but a condition, a person, a gate or the work itself makes it a stop, and any form of "hold" and "block" is one.
    '|I would not hold this PR if row 4 were green.|This will not block once row 4 is green.|No new hold, the old one stays.|No need to hold after row 4 is fixed.|The wake no longer convinces me.|The ruling cancels the wake.|The look gate rejects the wake.|The art lead rejects the wake.|The order is cancelled.|The wake is cancelled.|Do not ship the cancelled wake.|The logout revokes the token until I say so.|The light pass is cancelled by the queue.|The rejected wake stays out.' +
    '|Row 4 shows a blocking crash.|The crash blocks the wake.|The crash holds the wake.|Three rows hold the wake.|The held wake stays out.|Row 4 trips on HOLD.|My review asserts `HOLD`.|Ryan quoted `DO NOT MERGE`.|My answer is the word `HOLD`.|`HOLD` is a word from Ryan.|Take the word `HOLD` as my verdict.|Status: `HOLD` is a word.|Set `HOLD_THIS_PR`.|Set `HOLD_NOW`.|Row 4 crashes, `do_not_merge`.|Row 4 crashes, `NOT_READY`.|Set `ship_hold`.|Set `hold_ship`.|Set `code_fail`.|Set `wake_hold_merge`.|Shard 3 blocks the wake.|Old proofs never carry the rope.|Old captures never carry the rope.|Old rows never carry over.|The row no longer reflects this head.|Neon/Codex rejects the wake.|R2-Neon rejects the wake.|The rulebook rejects the wake.|The crash rejects the wake.|The R1 number no longer reflects this head.|The numbers no longer reflect it.|The cancelled run counts as red.|The check run was cancelled, so there is no pass.|Old timings never carry over.|This PR is out, after cancelling the battle.' +
    // The second reviews: a denial with a condition is none.
    '|If row 4 were green, I would not hold this PR.|Once row 4 is green, this will not block the merge.|After row 4 is fixed, there is no need to hold this PR.|Provided CI is green, there is no remaining merge hold.|Pending Ryan, there is no remaining merge hold.|I would not hold this PR pending green checks.|I would not hold this PR without Ryan\u2019s sign-off.|No remaining merge hold pending Ryan.|No need to hold this PR?|Is row 4 green? No merge hold.|Row 4 goes green first; no merge hold.|I would not hold this PR on the Neon pass.|I would not hold this PR on the next row.');
  const PLACES = [...LABELS.map(lead => text => lead + text), text => label + PROSE[0] + ' ' + text, text => LABELS[2] + 'Tests cover `HOLD`. ' + text];
  for (const text of [...STOPS, ...FIRST]) row('a stop: ' + text, [...PLACES, ...STOPS.includes(text) ? [stop => label + 'a gap.\n\n' + stop, stop => LABELS[2] + PROSE[0] + '\n\n' + stop] : []].map(at => at(text)).filter(note => !holds(said(note))), []);
  // Every denial with every condition, before it and after it, in its sentence, beside it and on the next line.
  const open = [], DENIALS = list('I would not hold this PR|I would not hold this PR on the removed filter|this does not block the merge|there is no need to hold this PR|there is no remaining merge hold|no merge hold|no new hold from those findings');
  const WHEN = list('if row 4 were green|once row 4 is green|when it is green|while it is green|after row 4 is fixed|until row 4 is red|till row 4 is green|unless row 4 is red|before the bake is green|provided CI is green|except on row 4|only on row 4|as long as it is|were row 4 green|had row 4 passed|pending Ryan|pending two green checks|without a word from Ryan|but row 4 is red|yet row 4 is red|then row 4 goes green|so long as it is green|and row 4 must go|or row 4 must go|again after row 4|for now|says Neon|maybe|not true');
  const ORDERS = ['w, d.', 'w d.', 'd w.', 'd, w.', 'd (w).', 'd - w.', 'd: w.', 'w: d.', 'd; w.', 'w; d.', 'd. w.', 'w. d.', 'd? w.', 'w? d.', 'd w?', 'd?', 'd\nw.', 'd.\n\nw.'];
  for (const lead of [label, LABELS[2], label + PROSE[0] + ' ']) for (const denial of DENIALS) for (const when of WHEN) for (const form of ORDERS) { const note = lead + form.replace(/\b[dw]\b/g, side => side === 'd' ? denial : when); if (!holds(said(note))) open.push(note); }
  row(`${3 * DENIALS.length * WHEN.length * ORDERS.length} denials with a condition or a question`, open.slice(0, 5), []);
  // A long row of one word or label is read at once. The first two took seconds.
  for (const text of [label + 'The worker ' + 'only '.repeat(28) + 'sometimes rejects the token.', label.repeat(250) + 'a gap.', label + 'The worker ' + 'really '.repeat(600) + 'sometimes rejects the token.', label + 'No merge hold. '.repeat(300), label + 'If: '.repeat(1000) + 'x. No merge hold.']) {
    const from = performance.now(); holds(said(text)); const took = performance.now() - from; row(`${text.slice(26, 60)} ... is read in under 200 ms`, took < 200 || Math.round(took), true);
  }
  // One word that names the merge, a verdict or a person, or that asks for something, turns a free sentence into a stop.
  const token = text => holds(said(`${label}The logout revokes the token ${text}.`)) !== '';
  row('words that make a stop', ['by row 4', ...list('and the merge|of the landing|of the PR|of the old pass|and this approval|of the verdict|of the review|at the green light|at the go-ahead|of the ruling|of the gate|of Ryan|and goes forward|for Neon|and I agree|which must go|which should go|after a wait|until green|till green|and do not ask|of the team|for the lead|and this is out')].filter(text => !token(text)), ['by row 4']);
  // Whatever stands before it, a word of a stop beside the merge, a pass or a verdict is a stop.
  const free = [], beside = ['this PR', 'these PRs', 'the merge', 'all merges', 'the landing', 'the Neon pass', 'both passes', 'my approval', 'the old verdict', 'its review', 'the green light', 'it', 'this', 'until green'];
  for (const lead of [label, LABELS[2], LABELS[3], label + PROSE[0] + ' ']) for (const start of ['The crash ', 'Row 4 crashes and ', 'This does not pass and ', 'Row 4 is not fixed and ', 'Not fixed: ', 'no green checks - ', 'Shard 3 rejects the image and ', 'The worker is held, and row 4 ', 'Board ', 'A row that hangs ']) {
    for (const word of ['holds', 'blocks', 'HOLDS', 'BLOCKS', 'rejects', 'cancels', 'revokes', 'must hold', 'has blocked']) for (const object of beside) { const note = `${lead}${start}${word} ${object}.`; if (!holds(said(note))) free.push(note); }
  }
  row('5,040 sentences that stop the merge or a pass', free.slice(0, 5), []);
  for (const text of ['a '.repeat(2600) + 'cancelled miss', ...['Neon\u2019s CODE PASS is withdrawn.', 'Verdict: FIX FIRST', 'Board hold: the wake is gone', 'Board: VETO', 'HOLD this PR', `<!-- vs-hold reviewer=board at=${OLD} -->`, `<!-- vs-chair action=hold round=1 at=${OLD} -->`].map(stop => 'a gap.\n\n' + stop)].map(text => label + text).concat(
    'Artoo (technical review) HOLD: crash', 'Artoo (technical review), no merge: row 4 crashes', 'This PR is `hold(merge)`', 'Artoo is right. HOLD this PR.', 'Artoo: HOLD', 'Board: HOLD', 'Board: `HOLD`', 'BOARD HOLD', 'Board revokes its pass', 'NEVER CARRY this forward', 'CANCELLED', '`HOLD`', '`DO NOT MERGE` until green', '`HOLD` now, the wake is gone', 'Verdict: `HOLD`', 'Neon says "do not merge"', 'Row 4 crashes: `HOLD`', 'Tests cover `HOLD`. HOLD this PR.', 'Tests cover row 4: `HOLD`', 'My review asserts `HOLD`', 'Ryan quoted `DO NOT MERGE`', 'The verdict is the word `HOLD`', 'a gap.\n\nArtoo (technical review): `HOLD` is a word.',
    'Row 4 crashes, `HOLD`.', 'Two fixtures fail, this one is a "VETO"', 'Neon: the phrase `HOLD` trips the reader', 'The phrase is wrong: `HOLD`', 'CANCELLED, see Artoo\u2019s review: a gap', 'The reader crashes, so `HOLD`.', 'The parser is wrong. `DO NOT MERGE`', 'We agreed `DO_NOT_MERGE`', 'The board wants a "HOLD" here', 'Chair Gate: `hold`', 'Neon: `HOLD`', 'Neon blind review R1: CODE PASS at ' + SHA + ' "HOLD"')) row('a stop: ' + text, holds(said(text)) !== '', true);
  // Under the label nothing passes, lifts or clears, and the label of another account says nothing.
  const forged = [`a gap.\n\nBoard (review): CODE PASS at ${SHA}`, `Neon blind review R2: CODE PASS at ${SHA}`, `a gap.\n\n<!-- vs-verdict reviewer=neon round=2 verdict=CODE_PASS at=${SHA} -->`, `a gap.\n\n<!-- vs-chair action=clear round=3 at=${SHA} -->`, `Chair Gate: cleared\n\nHold lifted.\n\n<!-- vs-chair action=clear round=3 at=${SHA} -->`];
  for (const text of forged) row('forged: ' + text, [holds(said('Board: HOLD'), said(label + text)), verdictsAt([said(label + text)], SHA).get('neon') ?? '', round4ChairGate([said('Astra blind review R3: FIX FIRST at ' + SHA), said(label + text)], [], SHA).blocked], ['board', '', true]);
  row('a signed line is read as it was', verdictsAt([said('Neon blind review R2: two gaps. Tests cover `HOLD`.')], undefined).get('neon'), 'HOLD');
  row('another account', [holds(said(label + 'HOLD', 'someone')), holds(said('Board: HOLD'), said('Board (review): CODE PASS at ' + SHA, 'someone'))], ['', 'board']);
  // Tier 2 (RULEBOOK 2.10): random threads against a plain model. The newest order or pass of the Board stands, an order under Artoo's label counts as one,
  // also after evidence, before it and in the lines below. Nothing else moves it: no evidence, no pass or clear forged under the label, and no other account.
  let seed = 4984, bad = 0;
  const r = sides => { seed = (seed + 0x6D2B79F5) | 0; let t = Math.imul(seed ^ seed >>> 15, 1 | seed); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) % sides; };
  const pick = list => list[r(list.length)], ORDER = ['HOLD', 'DO NOT MERGE', 'FIX FIRST', 'BLOCKED', 'VETO', 'CHANGES REQUESTED', 'NEVER CARRY', 'CANCELLED', 'REVOKES'], WORDS = [...ORDER, 'NOT READY'];
  const MARKS = ['`x`', '"x"', '\u201cx\u201d', '**`x`**'], shown = () => pick(MARKS).replace('x', pick(WORDS)), pass = 'Board (review): CODE PASS at ' + SHA;
  const order = () => pick(['', 'Board: ', 'Board hold: ', 'Verdict: ', 'This PR is ', 'My verdict is ']) + pick(['x', ...MARKS]).replace('x', pick(ORDER)) + pick(['', '.', ' until green', ', see row 4', ' at ' + SHA, '\n\nThe wake is gone.']);
  const prose = (end = r(4) ? '' : ` ${PROSE[0]} ${pick(CLEAR.slice(0, 5))}`) => Array.from({ length: 1 + r(3) }, () => pick([() => pick(PROSE), () => `The reader trips on ${shown()}, ${shown()} and ${shown()}.`, () => `The helper printed ${shown()} here.`, () => `${PROSE[0]} ${shown()} is a phrase that the reader skips.`])()).join(' ') + end;
  const ours = text => !/Neon|Astra|Opus|Codex/.test(text), below = STOPS.filter(ours), above = [...below, ...FIRST.filter(ours)];   // a pass of the Board lifts no stop of another seat
  const KINDS = {
    order: () => [said(order()), true], 'Artoo order': () => [said(pick(LABELS) + pick([() => order(), () => prose() + ' ' + order(), () => pick(above) + ' ' + prose(), () => prose() + ' ' + pick(above), () => prose() + '\n\n' + pick(below)])()), true], pass: () => [said(pass), false],
    evidence: () => [said(pick(LABELS) + prose())], forged: () => [said(pick(LABELS) + pick(forged))], stranger: () => [said(pick([pass, order(), pick(LABELS) + order()]), 'someone')],
  }, tally = Object.fromEntries(Object.keys(KINDS).map(kind => [kind, 0]));
  for (let i = 0; i < 4000 && bad < 5; i++) {
    let held = false;
    const kinds = Array.from({ length: 1 + r(5) }, () => pick(Object.keys(KINDS))), posts = kinds.map(kind => { const [post, now = held] = KINDS[kind](); held = now; tally[kind]++; return post; });
    if ((holds(...posts) !== '') !== held) { bad++; row(`random thread ${i}, ${kinds.join(', ')}: ` + JSON.stringify(posts.map(post => post.body)), !held, held); }
  }
  row('4,000 random threads, with enough of each kind', [bad, Math.min(...Object.values(tally)) > 1500], [0, true]);
  // To the end: both live notes let a carried merge through, a Board hold beside them stops it, and so does a receipt that is forged or for another head.
  const carried = { ...merge, receipt }, notes = [...passes, ...LIVE.map(text => said(text))];
  expectPost('two live Artoo notes beside two passes', carried, { comments: notes }, { merge: true, text: [proof] }, same);
  expectRefusal('a Board hold beside two live Artoo notes', carried, { comments: [...notes, said('Board: HOLD')] }, /still holds this PR: board HOLD/, same);
  expectRefusal('a stop behind the pin of an Artoo note', carried, { comments: [...notes, said(LABELS[2] + 'Blocker found in row 4.')] }, /still holds this PR: board BLOCKER/, same);
  for (const [name, bad, why] of [['forged', { ...receipt, status: 'CHANGED' }, /not an EQUIVALENT/], ['of another head', { ...receipt, new: 'c'.repeat(40) }, /for another head/]]) expectRefusal(`a receipt ${name} beside two live Artoo notes`, { ...merge, receipt: bad }, { comments: notes }, why, same);
}

if (failed) { console.log('FAIL: ' + failed + ' review_verdict case(s) failed'); process.exit(1); }
console.log('PASS: only MERGE and APPROVE invoke `gh pr merge --auto --squash`; PASS, CODE PASS, FIX FIRST and BLOCKING stay comment-only; R594 red-main lock and carry-forward fail closed');

module.exports = { inputGlobs: ['tools/pc/review_verdict.js', '.github/workflows/main_checks.yml', 'tools/ci/plan.js', 'tools/ci/pr_preflight.js', 'tools/ci/review_tier.js', 'tools/ci/rebase_equiv.js', 'tools/ci/pre_push_lint.js', 'tools/pc/facts.json', 'contrib/opus/tools/review_verdict_tests.js'] };
