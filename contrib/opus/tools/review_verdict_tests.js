'use strict';
// Issue 4227 (Shift-Left SL-6) + Bundle A3b (issue 5353):
// tools/pc/review_verdict.js enforces RULEBOOK 2.10 and 2.2:
// - Machine-tag-only verdict and Chair parsing (vs-verdict, vs-hold, vs-chair); bot/Artoo/free-form prose ignored by default.
// - Visual PASS and technical CODE PASS post head-pinned comments only; only MERGE and APPROVE approve/merge.
// - Single-PR own-PR MERGE (and HTTP 422 self-approve fallback) executes verified REST squash merge cleanly.
// - R598 batch merges tolerate disjoint bookkeeping/docs main advances while refusing any overlapping or code path.
const path = require('path');
const fs = require('fs'), os = require('os');
const { spawnSync } = require('child_process');
const { VERSION } = require('../../../tools/ci/rebase_equiv.js');
const { classifyDiff, reviewTier } = require('../../../tools/ci/review_tier.js');
const { batchIn } = require('../../../tools/ci/plan.js');
const {
  frictionOf, chairAllowsSize, looseAt, postVerdict, postBatch, batchReady,
  verdictsAt, pinnedSha, splitTag, opening, round4ChairGate, dispatchSeats,
  isDisjointBookkeeping, isBookkeepingAdvance, MAIN_IGNORES,
} = require('../../../tools/pc/review_verdict.js');

const SHA = 'a'.repeat(40);
const REPO = 'rcbailey12/voidsworn';
const TIP = 'd'.repeat(40);
const tagLine = (reviewer, round, verdict, at) => `<!-- vs-verdict reviewer=${reviewer} round=${round} verdict=${verdict} at=${at} -->`;
const holdTag = (reviewer, at) => `<!-- vs-hold reviewer=${reviewer}${at ? ' at=' + at : ''} -->`;
const chairTag = (action, round, at) => `<!-- vs-chair action=${action}${round ? ' round=' + round : ''}${at ? ' at=' + at : ''} -->`;

function makeShim({ headSha = SHA, state = 'open', draft = false, baseRef = 'main', autoMerge = false, mergeable,
  reviews = [], green = true, approvalState = 'APPROVED', mergeOk = true, restMergeResult = { merged: true, sha: '9'.repeat(40) },
  files = [{ filename: 'godot/ui/hud.gd', status: 'modified', additions: 10, deletions: 2, patch: '@@ -1 +1 @@\n-a\n+b' }],
  mainRuns = [{ id: 9, head_branch: 'main', head_sha: TIP, status: 'completed', conclusion: 'success' }],
  mainTips = [TIP], mainReads = [mainRuns], greens = [green], sinceGreen = { status: 'ahead', files: [] },
  live = {}, author, viewer = 'rcbailey12', comments = [], baseStatus = 'identical', ref = 'opus/issue-4227',
  reviewError } = {}) {
  const info = () => ({
    ...author === undefined ? {} : { user: { login: author } },
    ...(mergeable !== undefined ? { mergeable } : {}),
    changed_files: files.length,
    state, draft,
    head: { sha: headSha, ref, repo: { full_name: REPO } },
    base: { ref: baseRef },
    auto_merge: autoMerge, merged: false, ...live.pull,
  });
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
    if (args[0] === 'api' && args.includes('-X') && /\/merge$/.test(route || '')) {
      if (!mergeOk) throw new Error('rest merge refused');
      return JSON.stringify(restMergeResult);
    }
    if (args[0] === 'api' && args.includes('-X') && /\/reviews$/.test(route || '')) {
      const { body, event } = JSON.parse(input);
      if (reviewError && event === 'APPROVE') throw new Error(reviewError);
      if (event === 'APPROVE' && author === viewer && viewer) throw new Error('gh: Unprocessable Entity (HTTP 422)');
      const stateOut = event === 'COMMENT' && approvalState === 'APPROVED' ? 'COMMENTED' : approvalState;
      approved.push({ id: 500 + approved.length, user: { login: 'rcbailey12' }, state: stateOut, body, event });
      if (live.lost === 'before') approved.pop();
      if (live.lost) throw new Error('read timed out');
      return JSON.stringify({ id: approved.at(-1).id, state: stateOut, commit_id: headSha });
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
    if (args[0] === 'api' && /\/comments$/.test(route || '') && live.commentsUnreadable) throw new Error('HTTP 502');
    if (args[0] === 'api' && /\/comments$/.test(route || '')) return JSON.stringify([comments.slice(0, 1), [...comments.slice(1), ...live.comments ?? []]]);
    if (args[0] === 'api' && /\/files\?per_page=100$/.test(route || '')) return JSON.stringify([files]);
    if (args[0] === 'api' && /\/compare\/[a-f0-9]{40}\.\.\.main$/.test(route || '')) return JSON.stringify({ status: baseStatus });
    if (args[0] === 'api' && /\/workflows\/main_checks\.yml\/runs\?branch=main&/.test(route || '')) return JSON.stringify({ workflow_runs: live.mainRuns ?? next(mainReads) });
    if (args[0] === 'api' && /\/commits\/main$/.test(route || '')) return JSON.stringify({ sha: live.main ?? next(mainTips) });
    if (args[0] === 'api' && /\/compare\/[a-f0-9]{40}\.\.\.[a-f0-9]{40}$/.test(route || '')) return JSON.stringify(sinceGreen);
    if (args[0] === 'api' && /\/workflows\/checks\.yml\/runs/.test(route || '')) {
      const now = live.green ?? next(greens);
      const pending = ['in_progress', 'queued'].includes(now);
      return JSON.stringify({ workflow_runs: now ? [{ id: 1, run_attempt: 1, head_sha: headSha, status: pending ? now : 'completed', conclusion: pending ? null : now === true ? 'success' : now }] : [] });
    }
    if (args[0] === 'api' && /\/actions\/runs\/\d+\/attempts\//.test(route || '')) {
      return JSON.stringify([{ jobs: [{ name: 'All checks', head_sha: headSha, status: 'completed', conclusion: 'success' }] }]);
    }
    if (args[0] === 'api' && /\/pulls\/\d+$/.test(route || '')) {
      if (live.unreadable) throw new Error('HTTP 502');
      return JSON.stringify(info());
    }
    if (args[0] === 'pr' && args[1] === 'merge') {
      if (!mergeOk) { Object.assign(live, live.onMerge); throw new Error('merge refused'); }
      return 'Pull request #1 scheduled for merge';
    }
    return '{}';
  }
  shim.calls = calls;
  shim.approved = approved;
  shim.approvalPosted = () => calls.some(c => c.args.includes('-X') && c.args.some(a => typeof a === 'string' && /\/reviews$/.test(a)));
  shim.mergeInvoked = () => calls.some(c => c.args[0] === 'pr' && c.args[1] === 'merge' && c.args.includes('--auto') && c.args.includes('--squash'));
  shim.restMergeInvoked = () => calls.some(c => c.args.includes('-X') && c.args.includes('PUT') && c.args.some(a => typeof a === 'string' && /\/pulls\/\d+\/merge$/.test(a)));
  shim.posted = () => calls.filter(c => c.args.includes('-X') && !c.args.some(a => typeof a === 'string' && /\/merge$/.test(a))).map(c => JSON.parse(c.input).body).join('\n');
  shim.commentPosted = () => calls.some(c => c.args.includes('-X') && c.args.some(a => typeof a === 'string' && /\/comments$/.test(a)));
  return shim;
}

const defaultAstraPass = { user: { login: 'rcbailey12' }, created_at: '2026-12-30T01:00:00Z', body: `Astra blind review R1: CODE PASS at ${SHA}\n\n${tagLine('astra', 1, 'CODE_PASS', SHA)}` };
const CASES = [
  { name: 'MERGE from board approves AND requests squash auto-merge',
    args: { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'ok' },
    shim: makeShim({ comments: [defaultAstraPass] }),
    approval: true, merge: true, comment: false },
  { name: 'APPROVE from codex approves AND requests squash auto-merge',
    args: { pr: '1', sha: SHA, reviewer: 'codex', verdict: 'APPROVE', signoff: 'no-ryan-signoff', notes: 'ok' },
    shim: makeShim({ comments: [defaultAstraPass] }),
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
const same = (name, got, want) => {
  const ok = JSON.stringify(got) === JSON.stringify(want);
  if (!ok) failed++;
  console.log((ok ? 'PASS ' : 'FAIL ') + name + (ok ? '' : ': ' + JSON.stringify(got) + ' is not ' + JSON.stringify(want)));
};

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

// Issue 4736 + Bundle A3b (issue 5353): own-PR receipt, HTTP 422 self-approve fallback, and verified REST squash merge.
{
  const order = { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'ok' };
  const post = (options, args = order) => {
    const shim = makeShim(options);
    let said;
    try { said = postVerdict(args, shim); } catch (error) { said = 'threw ' + error.message; }
    return { shim, said, events: shim.approved.map(({ event, state }) => event + ' ' + state), merge: shim.mergeInvoked(), restMerge: shim.restMergeInvoked() };
  };
  const astraPass = { user: { login: 'rcbailey12' }, created_at: '2026-12-30T01:00:00Z', body: `Astra blind review R1: CODE PASS at ${SHA}\n\n${tagLine('astra', 1, 'CODE_PASS', SHA)}` };
  const botNoise = { user: { login: 'gemini-code-assist[bot]' }, created_at: '2026-12-30T02:00:00Z', body: 'FIX FIRST: inline style nit.' };
  for (const verdict of ['MERGE', 'APPROVE']) {
    for (const author of ['rcbailey12', 'Rcbailey12']) {
      const own = post({ author, comments: [astraPass] }, { ...order, verdict });
      same(`${verdict} on an own PR (${author}) with verdicts & unknown mergeable posts COMMENT and asks auto-merge`, [own.events, own.merge, own.restMerge, own.said.split('.')[0]], [['COMMENT COMMENTED'], true, false, 'Receipt posted on an own PR at ' + SHA]);
      same(`${verdict} on an own PR (${author}) starts with the plain order`, own.shim.approved[0].body.split('\n')[0], `Board (review): ${verdict} at ${SHA}`);
    }
    for (const author of ['someone', undefined, '']) {
      const other = post({ author, comments: [astraPass] }, { ...order, verdict });
      same(verdict + ' on a PR by ' + JSON.stringify(author) + ' is an approval', [other.events, other.merge, /^Approved at/.test(other.said)], [['APPROVE APPROVED'], true, true]);
    }
  }
  for (const viewer of ['', null, 7]) {
    const unknown = post({ author: 'rcbailey12', viewer });
    same('an account named ' + JSON.stringify(viewer) + ' posts nothing', [unknown.events, unknown.merge, /^threw GitHub did not say which account is signed in/.test(unknown.said)], [[], false, true]);
  }
  for (const [name, options, why] of [['an answer in another state', { approvalState: 'PENDING', comments: [astraPass] }, /did not confirm it at the reviewed commit/], ['a refused merge', { mergeOk: false, comments: [astraPass] }, /^threw Receipt posted at a{40}, but squash auto-merge failed: merge refused/]]) {
    const { shim, said, merge } = post({ author: 'rcbailey12', ...options });
    same('an own PR with ' + name + ' dismisses nothing', [why.test(said) && /The receipt is only a comment, so it approves nothing/.test(said), shim.calls.some(({ args }) => args.some(arg => /dismissals$/.test(arg))), merge], [true, false, name === 'a refused merge']);
  }

  // Own PR with green checks + clean mergeability + required machine-tagged verdicts -> direct REST PUT /merge with Refs #4227.
  const ownRest = post({ author: 'rcbailey12', mergeable: true, comments: [astraPass, botNoise] });
  const mergeCall = ownRest.shim.calls.find(c => c.args.includes('PUT') && c.args.some(a => /\/pulls\/1\/merge$/.test(a)));
  same('own PR with green checks + verdicts executes REST squash merge directly', [ownRest.events, ownRest.restMerge, ownRest.merge, JSON.parse(mergeCall.input)], [['COMMENT COMMENTED'], true, false, { sha: SHA, merge_method: 'squash', commit_message: 'Refs #4227' }]);
  // HTTP 422 self-approve fallback on APPROVE -> posts COMMENT receipt and executes REST squash merge cleanly.
  const fallback422 = post({ author: 'rcbailey-alias', reviewError: 'gh: Can not approve your own pull request (HTTP 422)', mergeable: true, comments: [astraPass, botNoise] });
  same('HTTP 422 self-approve falls back to COMMENT receipt + REST squash merge', [fallback422.events, fallback422.restMerge, fallback422.merge], [['COMMENT COMMENTED'], true, false]);
  // HTTP 422 self-approve fallback with missing verdicts is refused BEFORE posting and stops BOTH PUT /merge and gh pr merge --auto!
  const fallback422Unmet = post({ author: 'rcbailey-alias', reviewError: 'gh: Can not approve your own pull request (HTTP 422)', mergeable: true, comments: [] });
  same('HTTP 422 self-approve with missing verdict stops BOTH merge paths', [fallback422Unmet.events, fallback422Unmet.restMerge, fallback422Unmet.merge, /needs 1 non-author CODE PASS/.test(fallback422Unmet.said)], [[], false, false, true]);
  // Non-self-approve HTTP 422 on someone else's PR still refuses.
  const other422 = post({ author: 'someone', reviewError: 'gh: Unprocessable Entity (HTTP 422)', mergeable: true, comments: [astraPass] });
  same('non-self-approve HTTP 422 still refuses', [other422.restMerge, /HTTP 422/.test(other422.said)], [false, true]);
  // Own PR with Tier 2 rules file needs TWO non-author families; one pass stops BOTH REST PUT /merge and gh pr merge --auto.
  const rulesFiles = [{ filename: 'godot/rules/rules.gd', status: 'modified', additions: 5, deletions: 1, patch: '@@ -1 +1 @@\n-a\n+b' }];
  const tier2One = post({ author: 'rcbailey12', mergeable: true, files: rulesFiles, comments: [astraPass] });
  same('own Tier 2 PR with only one pass stops BOTH REST merge and auto-merge', [tier2One.restMerge, tier2One.merge, /needs 2 non-author CODE PASS/.test(tier2One.said)], [false, false, true]);
  const neonPass = { user: { login: 'rcbailey12' }, created_at: '2026-12-30T01:30:00Z', body: `Neon blind review R1: CODE PASS at ${SHA}\n\n${tagLine('neon', 1, 'CODE_PASS', SHA)}` };
  const tier2Two = post({ author: 'rcbailey12', mergeable: true, files: rulesFiles, comments: [astraPass, neonPass] });
  same('own Tier 2 PR with two non-author passes executes REST merge', [tier2Two.restMerge, tier2Two.merge], [true, false]);
  // Verdict/Chair-hold gate enforced before BOTH PUT /merge AND gh pr merge --auto across ALL check states, mergeable values, and non-own PRs.
  const chairHold = { user: { login: 'Rcbailey12' }, created_at: '2026-12-30T03:00:00Z', body: chairTag('hold', 1, SHA) };
  const fixHold = { user: { login: 'rcbailey12' }, created_at: '2026-12-30T03:00:00Z', body: tagLine('neon', 1, 'FIX_FIRST', SHA) };
  for (const [label, opts, re] of [
    ['missing verdict', { mergeable: true, comments: [] }, /needs 1 non-author CODE PASS/],
    ['explicit Chair hold', { mergeable: true, comments: [astraPass, chairHold] }, /Board Chair holds this PR/],
    ['verdict read failure', { mergeable: true, live: { commentsUnreadable: true } }, /HTTP 502/],
    ['newly started rerun right before PUT', { mergeable: true, comments: [astraPass], greens: [true, 'in_progress'] }, /All checks is pending/],
    ['pending checks + Chair hold', { green: 'in_progress', mergeable: true, comments: [astraPass, chairHold] }, /Board Chair holds this PR/],
    ['pending checks + standing FIX_FIRST', { green: 'in_progress', mergeable: true, comments: [astraPass, fixHold] }, /standing hold: neon FIX FIRST/],
    ['pending checks + missing verdict', { green: 'in_progress', mergeable: true, comments: [] }, /needs 1 non-author CODE PASS/],
    ['pending checks + HTTP 502 read failure', { green: 'in_progress', mergeable: true, live: { commentsUnreadable: true } }, /HTTP 502/],
    ['mergeable=null + Chair hold', { mergeable: null, comments: [astraPass, chairHold] }, /Board Chair holds this PR/],
    ['mergeable=null + missing verdict', { mergeable: null, comments: [] }, /needs 1 non-author CODE PASS/],
    ['non-own PR held by Chair', { author: 'someone', mergeable: true, comments: [astraPass, chairHold] }, /Board Chair holds this PR/],
    ['non-own PR held by Chair (pending checks)', { author: 'someone', green: 'in_progress', mergeable: null, comments: [astraPass, chairHold] }, /Board Chair holds this PR/],
    ['non-own PR standing FIX_FIRST (pending checks, mergeable=null)', { author: 'someone', green: 'in_progress', mergeable: null, comments: [astraPass, fixHold] }, /standing hold: neon FIX FIRST/],
    ['non-own PR missing verdict (pending checks, mergeable=null)', { author: 'someone', green: 'in_progress', mergeable: null, comments: [] }, /needs 1 non-author CODE PASS/],
  ]) {
    const stopped = post({ author: 'rcbailey12', ...opts });
    same('stops BOTH merge paths on ' + label, [stopped.restMerge, stopped.merge, re.test(stopped.said)], [false, false, true]);
  }
  // dryRun writes nothing at all (and refuses when held or unmet regardless of check state/mergeable).
  const dry = post({ author: 'rcbailey12', mergeable: true, comments: [astraPass] }, { ...order, dryRun: true });
  same('dryRun writes nothing to GitHub', [dry.events, dry.restMerge, dry.merge, /^Dry run: .*REST squash merge\. Nothing was posted\.$/.test(dry.said)], [[], false, false, true]);
  for (const [label, opts] of [
    ['unmet verdicts', { author: 'rcbailey12', mergeable: true, comments: [] }],
    ['pending + mergeable=null + Chair hold', { author: 'rcbailey12', green: 'in_progress', mergeable: null, comments: [astraPass, chairHold] }],
    ['non-own Chair hold', { author: 'someone', green: 'in_progress', mergeable: null, comments: [astraPass, chairHold] }],
    ['non-own standing FIX_FIRST (pending, mergeable=null)', { author: 'someone', green: 'in_progress', mergeable: null, comments: [astraPass, fixHold] }],
    ['non-own missing verdict (pending, mergeable=null)', { author: 'someone', green: 'in_progress', mergeable: null, comments: [] }],
  ]) {
    const dryBlocked = post(opts, { ...order, dryRun: true });
    same('dryRun refuses cleanly on ' + label, [dryBlocked.events, dryBlocked.restMerge, dryBlocked.merge, /^threw Dry run: would refuse to merge/.test(dryBlocked.said)], [[], false, false, true]);
  }
}

// Argument validation & FIX FIRST with auto-merge enabled.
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

// Issue 4361 (R594): red-main lock and pure-rebase carry-forward.
function expectRefusal(name, args, options, message, compare) {
  const shim = makeShim(options);
  try { postVerdict(args, shim, compare); console.log('FAIL ' + name + ' did not throw'); failed++; }
  catch (error) {
    const wrote = shim.calls.some(c => c.args.includes('-X')) || shim.mergeInvoked();
    if (wrote || !message.test(error.message)) { console.log('FAIL ' + name + (wrote ? ' wrote to GitHub: ' : ' threw: ') + error.message); failed++; }
    else console.log('PASS ' + name);
  }
}
function expectPost(name, args, options, { merge, text }, compare) {
  const shim = makeShim(merge && !options.comments ? { ...options, comments: [defaultAstraPass] } : options);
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
for (const r of [mainRun('cancelled'), mainRun(null, 'in_progress')]) {
  expectPost('--repair-main lands after a main run that is ' + (r.conclusion || r.status), { ...merge, repairMain: true }, { mainRuns: [r, green] }, { merge: true, text: ['--repair-main): the newest main checks run'] });
  expectRefusal('--repair-main without notes after a main run that is ' + (r.conclusion || r.status), { ...merge, notes: '', repairMain: true }, { mainRuns: [r, green] }, /needs notes/);
}
expectRefusal('main moves during the check', merge, { mainTips: [TIP, 'f'.repeat(40)] }, /main changed during this check \(d{40} to f{40}\)/);
expectRefusal('a main run starts during the check', merge, { mainReads: [[green], [mainRun(null, 'queued'), green]] }, /main changed during this check.*has not finished/);
expectRefusal('main moves during a repair', { ...merge, repairMain: true }, { mainRuns: [mainRun('failure')], mainTips: [TIP, 'f'.repeat(40)] }, /main changed during this check/);
{
  const workflow = fs.readFileSync(path.join(__dirname, '../../../.github/workflows/main_checks.yml'), 'utf8').replace(/\r\n/g, '\n');
  const listed = [.../^ +paths-ignore:\n((?: +- .*\n)+)/m.exec(workflow)[1].matchAll(/- '([^']+)'/g)].map(m => m[1]);
  same('MAIN_IGNORES matches paths-ignore in main_checks.yml', [...MAIN_IGNORES].sort(), listed.sort());
}
expectRefusal('--repair-main needs a reason', { ...merge, notes: ' ', repairMain: true }, { mainRuns: [mainRun('failure')] }, /needs notes/);
expectRefusal('--repair-main on a comment verdict', { ...merge, verdict: 'CODE PASS', repairMain: true }, {}, /only goes with/);
expectPost('--repair-main lands the named repair', { ...merge, repairMain: true }, { mainRuns: [mainRun('failure')] },
  { merge: true, text: ['Repairs the lint row.', 'Red-main exception (R594, --repair-main): main is red (failure at ' + 'e'.repeat(40) + ', run 77)'] });
expectPost('a review comment still posts while main is red', { ...merge, verdict: 'CODE PASS' }, { mainRuns: [mainRun('failure')] }, { merge: false, text: ['CODE PASS'] });

// Carry-forward (R594) + Machine-tag-only verdict parser (Bundle A3b, issue 5353).
const OLD = 'b'.repeat(40), MID = 'c'.repeat(40), BASE = TIP;
const receipt = { tool: 'rebase_equiv', version: VERSION, status: 'EQUIVALENT', old: OLD, new: SHA, base: BASE };
const said = (text, login = 'rcbailey12') => ({ user: { login }, body: text });
const passPost = (who, round, at = OLD, notes = '') => said(`${who} blind review R${round}: CODE PASS at ${at}${notes ? '\n\n' + notes : ''}\n\n${tagLine(who.toLowerCase(), round, 'CODE_PASS', at)}`);
const fixPost = (who, round, at = OLD, notes = '') => said(`${who} blind review R${round}: FIX FIRST at ${at}${notes ? '\n\n' + notes : ''}\n\n${tagLine(who.toLowerCase(), round, 'FIX_FIRST', at)}`);
const passes = [passPost('Neon', 1, OLD), passPost('Astra', 2, OLD, 'No blockers.')];
const sameRebase = args => ({ ...args, status: 'EQUIVALENT', reasons: [] });
const carry = { ...merge, verdict: 'CARRY FORWARD', notes: '', receipt };
const proof = 'CODE PASS from codex and neon at ' + OLD + ' holds at ' + SHA;

expectPost('CARRY FORWARD records the receipt as a comment', carry, { comments: passes }, { merge: false, text: ['Board (review): CARRY FORWARD at ' + SHA, proof, BASE] }, sameRebase);
expectPost('MERGE with a receipt records it in the approval', { ...merge, receipt }, { comments: passes }, { merge: true, text: [proof] }, sameRebase);
// Bot comments and untagged Artoo/free-form prose never block carry-forward!
expectPost('CARRY FORWARD ignores bot and untagged Artoo/Board prose', carry, {
  comments: [
    ...passes,
    said('**Artoo\u2019s review:** Most craft never carry that key. DO NOT MERGE. FIX FIRST. Withdrawn.'),
    said('Board: HOLD until we check.', 'rcbailey12'),
    said(tagLine('neon', 3, 'FIX_FIRST', OLD), 'gemini-code-assist[bot]'),
    said(chairTag('hold', 1, OLD), 'github-actions[bot]'),
  ],
}, { merge: false, text: [proof] }, sameRebase);

for (const [name, args, options, message, compare = sameRebase] of [
  ['CARRY FORWARD without a receipt', { ...carry, receipt: undefined }, {}, /needs one/],
  ['a receipt on CODE PASS', { ...carry, verdict: 'CODE PASS' }, {}, /goes with/],
  ['a receipt from a reviewer', { ...carry, reviewer: 'neon' }, {}, /Only the Board/],
  ['a CHANGED receipt', { ...carry, receipt: { ...receipt, status: 'CHANGED' } }, {}, /new blind review/],
  ['a receipt from version 1', { ...carry, receipt: { ...receipt, version: 1 } }, {}, /new blind review/],
  ['a receipt from another tool', { ...carry, receipt: { ...receipt, tool: 'x' } }, {}, /new blind review/],
  ['a receipt for another head', { ...carry, receipt: { ...receipt, new: BASE } }, {}, /another head/],
  ['a receipt from a head to itself', { ...carry, receipt: { ...receipt, old: SHA } }, {}, /another head/],
  ['a short SHA in the receipt', { ...carry, receipt: { ...receipt, old: OLD.slice(0, 9) } }, {}, /new blind review/],
  ['a forged receipt that git does not confirm', carry, { comments: passes }, /does not confirm the receipt: one line changed/, args => ({ ...sameRebase(args), status: 'CHANGED', reasons: ['one line changed'] })],
  ...['ahead', 'behind', 'diverged'].flatMap(baseStatus => [carry, { ...merge, receipt }].map(args =>
    ['a base that main is ' + baseStatus + ' of, on ' + args.verdict, args, { comments: passes, baseStatus }, new RegExp('not for the current main.*is ' + baseStatus + '.*Run rebase_equiv.js again')])),
  ['main moving right after the receipt was checked', { ...merge, receipt }, { comments: passes, mainTips: ['f'.repeat(40)], mainRuns: [mainRun('success', 'completed', 'f'.repeat(40))] }, /main moved to f{40}/],
  ['main moving after the rebase was proved', { ...merge, receipt }, { comments: passes, mainTips: [TIP, 'f'.repeat(40)] }, /main changed during this check/],
  ['checks not green yet', carry, { comments: passes, green: false }, /waits for green All checks/],
  ['no verdicts', carry, {}, /Found: none/],
  ['untagged prose passes count for nothing', carry, { comments: [said('Neon blind review R1: CODE PASS at ' + OLD), said('Astra blind review R2: CODE PASS at ' + OLD)] }, /Found: none/],
  ['one verdict', carry, { comments: passes.slice(1) }, /Found: codex\./],
  ['two verdicts from one family', carry, { comments: [passes[1], passPost('Codex', 3, OLD)] }, /Found: codex\./],
  ['a Board pass as a second family', carry, { ref: 'codex/issue-1', comments: [passes[0], passPost('Board', 1, OLD)] }, /Found: neon\./],
  ['a Board hold tag', carry, { comments: [...passes, said(holdTag('board', OLD))] }, /board HOLD/],
  ['a work branch with no named author', carry, { ref: 'work/issue-1-deepseek', comments: passes }, /does not say which model family built it/],
  ['an unknown branch owner', carry, { ref: 'claudette/issue-1', comments: passes }, /does not say which model family built it/],
  ['a named author reviewing itself', { ...carry, authorFamily: ['deepseek'] }, { ref: 'work/issue-1', comments: [passes[0], passPost('DeepSeek', 1, OLD)] }, /Found: neon\./],
  ['a branch suffix that contradicts the named author', { ...carry, authorFamily: ['claude'] }, { ref: 'work/issue-1-deepseek', comments: [passes[0], passPost('DeepSeek', 1, OLD)] }, /Found: neon\./],
  ['a named author that is also the branch owner', { ...carry, authorFamily: ['neon'] }, { comments: passes }, /Found: codex\./],
  ['an author family nobody knows', { ...carry, authorFamily: ['board'] }, { comments: passes }, /must be one of/],
  ["the author's own family", carry, { comments: [passes[0], passPost('Opus', 1, OLD)] }, /Found: neon\./],
  ['a verdict from someone else', carry, { comments: [passes[0], said(passes[1].body, 'stranger')] }, /Found: neon\./],
  ['passes on another commit', carry, { comments: passes.map(c => said(c.body.replaceAll(OLD, BASE))) }, /Found: none/],
  ['a later FIX_FIRST tag on the old commit', carry, { comments: [...passes, fixPost('Neon', 2, OLD)] }, /still holds this PR: neon FIX FIRST/],
  ['a FIX_FIRST tag on a head in between', carry, { comments: [...passes, fixPost('Astra', 3, BASE)] }, /codex FIX FIRST/],
  ['a third reviewer holding the new head', carry, { comments: [...passes, said(tagLine('deepseek', 1, 'BLOCKING', SHA))] }, /deepseek BLOCKING/],
  ['a WITHDRAWN tag', carry, { comments: [...passes, said(tagLine('astra', 3, 'WITHDRAWN', OLD))] }, /codex WITHDRAWN/],
  ['a vs-hold tag', carry, { comments: [...passes, said(holdTag('astra', MID))] }, /codex HOLD/],
  ['a vs-chair hold tag', carry, { comments: [...passes, said(chairTag('hold', 1, SHA))] }, /chair HOLD/],
]) expectRefusal('carry-forward refuses ' + name, args, options, message, compare);

// A Board CODE_PASS tag lifts a Board vs-hold tag.
expectPost('Board CODE_PASS tag lifts Board vs-hold tag', carry, {
  comments: [said(holdTag('board', MID)), ...passes, passPost('Board', 1, OLD)],
}, { merge: false, text: [proof] }, sameRebase);

// Main or PR moves during rebase compare.
for (const args of [carry, { ...merge, receipt }, { ...merge, receipt, signoff: 'hold-for-ryan' }, { ...merge, verdict: 'APPROVE', receipt }]) {
  const moved = { sha: 'f'.repeat(40), ref: 'opus/issue-4227', repo: { full_name: REPO } };
  for (const [name, change, message] of [
    ['main advanced', { main: 'f'.repeat(40) }, /[Mm]ain moved to f{40}/],
    ['the PR got a new head', { pull: { head: moved } }, /head changed/],
    ['the PR closed', { pull: { state: 'closed' } }, /PR closed/],
    ['a hosted check failed', { green: 'failure' }, /no longer green/],
    ['a check run was cancelled', { green: 'cancelled' }, /no longer green/],
  ]) {
    const live = {};
    expectRefusal(`${name} during the comparison, on ${args.verdict} ${args.signoff}`, args, { comments: passes, live }, message, a => { Object.assign(live, change); return sameRebase(a); });
  }
}

// Machine-tag parser unit tests: splitTag, pinnedSha, opening, verdictsAt, looseAt, round4ChairGate, dispatchSeats.
{
  const at = (...texts) => [...verdictsAt(texts.map(text => said(text)), OLD)];
  for (const [reviewer, signer] of [['Astra', 'codex'], ['codex', 'codex'], ['NEON', 'neon'], ['opus', 'claude'], ['Claude', 'claude'], ['deepseek', 'deepseek'], ['board', 'board'], ['Gemini', 'neon'], ['fable', 'claude'], ['Sonnet', 'claude']]) {
    const line = tagLine(reviewer, 3, 'CODE_PASS', OLD);
    same('splitTag of ' + reviewer, splitTag(['x', line, '']), { rest: ['x'], tag: { signer, round: 3, verdict: 'CODE PASS', sha: OLD, line, all: false } });
    same('machine-tag-only CODE_PASS of ' + reviewer, [pinnedSha([line]), at(line)], [OLD, [[signer, 'CODE PASS']]]);
    same('FIX_FIRST tag overrides CODE_PASS for ' + reviewer, at(line, tagLine(reviewer, 4, 'FIX_FIRST', OLD)), [[signer, 'FIX FIRST']]);
    same('visual PASS tag neither passes nor holds code for ' + reviewer, at(tagLine(reviewer, 3, 'PASS', OLD)), []);
  }
  const good = tagLine('astra', 2, 'CODE_PASS', OLD);
  const fix = tagLine('astra', 2, 'FIX_FIRST', OLD);
  for (const bad of [
    good.replace('astra', 'muse'), good.replace('astra', 'artoo'), good.replace('astra', 'unknown-codex'),
    good.replace(OLD, OLD.slice(1)),
    good.replace(OLD, OLD.toUpperCase()), good.replace('=2', '=0'), good.replace('CODE_PASS', 'CODE PASS'),
    good.replace('CODE_PASS', 'code_pass'), '> ' + good, '`' + good + '`', good + ' x', '    ' + good,
    '```\n' + good + '\n```', '```\n' + fix + '\n```', '<!-- open\n' + good, '<!-- open\n' + fix,
  ]) {
    same('malformed/fenced tag rejected: ' + bad.slice(0, 70), [splitTag(bad.split('\n')).tag, at(bad)], [null, []]);
  }
  same('vs-hold rejects substring seat name unknown-codex', [...looseAt([said(holdTag('unknown-codex', OLD))], [OLD])], []);
  same('vs-hold rejects hyphenated alias gemini-neon', [...looseAt([said(holdTag('gemini-neon', OLD))], [OLD])], []);
  // Mixed-case owner login ('Rcbailey12') matches identically to 'rcbailey12'.
  same('mixed-case owner login Rcbailey12 verdict parsed', [...verdictsAt([said(good, 'Rcbailey12')], OLD)], [['codex', 'CODE PASS']]);
  same('mixed-case owner login Rcbailey12 vs-hold parsed', [...looseAt([said(holdTag('codex', OLD), 'Rcbailey12')], [OLD])], [['codex', 'HOLD']]);
  same('mixed-case owner login Rcbailey12 vs-chair hold sets held=true', round4ChairGate([said(chairTag('hold', 1, OLD), 'Rcbailey12')], [], OLD).held, true);
  same('tag not on last non-empty line rejected', splitTag([good, 'More.']).tag, null);

  // Code fences (open vs closed) & open HTML comments.
  for (const [name, above, blocked] of [
    ['an open fence', '```', true], ['an open fence with a language', 'x\n```js\ncode', true],
    ['another fence in an open one', '~~~\n```\nx\n```', true], ['an open fence in a list', '- ```\n  x', true],
    ['an open fence in a quote', '> ~~~\n> x', true], ['a fence that opens after a hidden one', '<!--\n```\n-->\n```', true],
    ['an open HTML comment', '<!-- notes\nmore', true],
    ['a closed fence', '```\nx\n```', false], ['a closed fence in a quote', '> ```\n> x\n> ```', false],
    ['a closed backtick fence containing lone <!--', '```html\n<!-- example opener\n```', false],
    ['a closed tilde fence containing lone <!--', '~~~html\n<!-- example opener\n~~~', false],
    ['an open <!-- after a closed fence', '```\nx\n```\n<!-- still open', true],
    ['a closed HTML comment', '<!-- note -->', false], ['code span with comment opener', 'Checked `<!--` handling.', false],
  ]) {
    const lines = above.split('\n');
    same('CODE_PASS below ' + name, Boolean(splitTag([...lines, good]).tag), !blocked);
    same('FIX_FIRST below ' + name, Boolean(splitTag([...lines, fix]).tag), !blocked);
    same('vs-hold below ' + name, looseAt([said(above + '\n' + holdTag('astra', OLD))], [OLD]).size > 0, !blocked);
  }

  // Same-comment hold beats pass even without timestamps.
  same('same-comment vs-hold beats CODE_PASS', [...verdictsAt([said(holdTag('neon', OLD) + '\n\n' + tagLine('neon', 2, 'CODE_PASS', OLD))], OLD)], [['neon', 'HOLD']]);

  // Edit-time precedence and review commit_id / PENDING / DISMISSED filtering.
  const posted = (m, text) => ({ ...said(text), created_at: `2026-12-25T10:0${m}:00Z` });
  const edited = (from, to, text) => ({ ...posted(from, text), updated_at: `2026-12-25T10:0${to}:00Z` });
  const rev = (m, text, st = 'COMMENTED', commit_id = OLD) => ({ ...said(text), id: 9, state: st, commit_id, submitted_at: `2026-12-25T10:0${m}:00Z` });
  const pNeon = passPost('Neon', 1, OLD).body, pAstra = passPost('Astra', 1, OLD).body, fAstra = fixPost('Astra', 2, OLD).body;
  const two = [posted(1, pNeon), posted(2, pAstra)];
  expectRefusal('edited FIX_FIRST after pass review', carry, { comments: [two[0], edited(1, 5, fAstra)], reviews: [rev(3, pAstra)] }, /codex FIX FIRST$/, sameRebase);
  expectRefusal('typo edit in old pass does not beat newer FIX_FIRST', carry, { comments: [two[0], edited(2, 5, pAstra), posted(3, fAstra)] }, /codex FIX FIRST$/, sameRebase);
  expectRefusal('pass review on another commit_id does not count', carry, { comments: [two[0]], reviews: [rev(3, pAstra, 'COMMENTED', MID)] }, /Found: neon\./, sameRebase);
  expectPost('PENDING and DISMISSED FIX_FIRST reviews are ignored', carry, { comments: two, reviews: [rev(3, fAstra, 'PENDING'), rev(4, fAstra, 'DISMISSED')] }, { merge: false, text: [proof] }, sameRebase);

  // round4ChairGate & dispatchSeats (machine tags only).
  const shaN = n => String(n).repeat(40);
  const fRound = (n, who = 'Astra') => fixPost(who, n, shaN(n));
  const pRound = (n, who = 'Neon') => passPost(who, n, shaN(n));
  const clearPost = (r, at = shaN(r)) => said(`Chair Gate: cleared\n\n${chairTag('clear', r, at)}`);
  const gateAt = (head, ...posts) => { const { round, blocked, held, failing } = round4ChairGate(posts, [], head); return { round, blocked, held, failing }; };
  same('no reviews', gateAt(undefined), { round: 0, blocked: false, held: false, failing: false });
  same('two failed rounds', gateAt(undefined, fRound(1), fRound(2)), { round: 2, blocked: false, held: false, failing: false });
  same('three failed rounds (telemetry failing=true, held=false)', gateAt(undefined, fRound(1), fRound(2), fRound(3)), { round: 3, blocked: true, held: false, failing: true });
  same('vs-chair clear lifts failed round at matching commit or head', gateAt(shaN(4), fRound(3), clearPost(3, shaN(3))), { round: 3, blocked: false, held: false, failing: false });
  same('vs-chair clear of older round does not lift', gateAt(shaN(4), fRound(3), clearPost(2, shaN(4))), { round: 3, blocked: true, held: false, failing: true });
  same('vs-chair clear of unrelated commit does not lift', gateAt(shaN(4), fRound(3), clearPost(3, shaN(1))), { round: 3, blocked: true, held: false, failing: true });
  same('vs-chair action=hold sets held=true', gateAt(shaN(4), said(chairTag('hold', 2, shaN(3)))), { round: 0, blocked: true, held: true, failing: false });
  same('vs-chair action=clear lifts vs-chair hold', gateAt(shaN(4), said(chairTag('hold', 2, shaN(3))), clearPost(2, shaN(4))), { round: 0, blocked: false, held: false, failing: false });
  same('untagged prose Chair ruling does not lift vs-chair hold', gateAt(shaN(4), said(chairTag('hold', 2, shaN(3))), said('Chair Gate: cleared, split')), { round: 0, blocked: true, held: true, failing: false });
  same('fenced vs-chair clear does not lift vs-chair hold', gateAt(shaN(4), said(chairTag('hold', 2, shaN(3))), said('```\n' + chairTag('clear', 2, shaN(4)) + '\n```')), { round: 0, blocked: true, held: true, failing: false });

  const seats = (head, ...comments) => dispatchSeats({ comments, sha: shaN(head), ref: 'opus/issue-9', pr: 10 });
  same('dispatchSeats R1', seats(1).seats, null);
  same('dispatchSeats R2 blocking seat only', seats(2, fRound(1), pRound(1)).seats, ['codex']);
  same('dispatchSeats R3+ dispatches blocking seats without ritual Chair clear', seats(4, fRound(1), fRound(2), fRound(3)).seats, ['codex']);
  same('dispatchSeats explicit Chair hold blocks dispatch', seats(4, fRound(1), said(chairTag('hold', 1, shaN(4)))).seats, []);
  same('dispatchSeats older pass re-verifies once blocks clear', seats(2, pRound(1), fRound(1), pRound(2, 'Astra')).seats, ['neon']);
  same('dispatchSeats both passed at head', seats(2, pRound(2), pRound(2, 'Astra')).seats, []);
}

// Issue 4495 (R598) + Bundle A3b (issue 5353): batch mode + disjoint bookkeeping tolerance.
{
  const at = n => ' abc789'[n].repeat(40), pin = n => ({ pr: String(n), sha: at(n) }), nightly = conclusion => ({ ...mainRun(conclusion, 'completed', TIP), id: 60, event: 'schedule' });
  const passComment = (who, n) => said(`${who} blind review R1: CODE PASS at ${at(n)}\n\n${tagLine(who.toLowerCase(), 1, 'CODE_PASS', at(n))}`);
  const fixComment = (who, r, sha) => said(`${who} blind review R${r}: FIX FIRST at ${sha}\n\n${tagLine(who.toLowerCase(), r, 'FIX_FIRST', sha)}`);
  const world = change => {
    const w = {
      tip: TIP, parents: {}, lag: 0, stale: [], runs: [green, nightly('success')], prs: {}, writes: [], cancelled: [], unchecked: [], fresh: false, waits: 0,
      on: () => {}, preflight: () => ({ ok: true, rows: [], base: TIP }), compares: {},
    };
    for (const n of [1, 2, 3, 4, 5, 6]) {
      w.prs[n] = {
        files: [{ filename: 'godot/f' + n + '.gd', status: 'modified', additions: 5 }],
        reviews: [], checks: 'success',
        comments: [passComment('Neon', n), passComment('Astra', n)],
        info: { state: 'open', merged: false, draft: false, mergeable: true, auto_merge: null, additions: 5, deletions: 1, base: { ref: 'main' }, head: { sha: at(n), ref: 'opus/issue-' + n, repo: { full_name: REPO } } },
      };
    }
    w.land = (n, { bookkeepingFiles } = {}) => {
      const sha = n.repeat(40);
      const prev = w.tip;
      w.parents[sha] = [prev];
      w.stale = Array(w.lag).fill(prev);
      w.tip = sha;
      if (bookkeepingFiles) {
        w.compares[`${prev}...${sha}`] = { status: 'ahead', files: bookkeepingFiles.map(f => typeof f === 'string' ? { filename: f } : f) };
      } else {
        w.runs = [{ ...mainRun(null, 'in_progress', sha), id: 80 + w.runs.length, event: 'push' }, ...w.runs];
      }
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
          Object.assign(w.runs.find(r => r.id === id), { status: 'completed', conclusion: 'cancelled' });
          return '';
        }
        const kind = /(merge|reviews|dismissals)$/.exec(route)?.[1] ?? route;
        w.writes.push(kind + ' ' + n);
        if (kind !== 'dismissals' && !w.fresh) w.unchecked.push(kind + ' ' + n);
        w.fresh = false;
        w.on(kind + ' ' + n, w);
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
        const asks = /[?&](?:status|event)=(\w+)/.exec(route)?.[1] ?? '';
        w.asked?.(asks, w);
        const pushed = /[?&]head_sha=(\w+)/.exec(route)?.[1];
        const runs = asks ? w.runs.filter(r => [r.status, r.event].includes(asks) && (!pushed || r.head_sha === pushed)) : w.runs;
        const count = runs.length + (w.unlisted?.[asks] > 0 ? w.unlisted[asks]-- && 1 : 0);
        const answer = page => { const got = w.answer?.(asks, page); return reply(got === undefined ? page : got); };
        if (!args.includes('--slurp')) return answer({ total_count: count, workflow_runs: runs.slice(0, 100) });
        const pages = Array.from({ length: args.includes('--paginate') ? Math.max(1, Math.ceil(runs.length / 100)) : 1 }, (none, page) => ({ total_count: count, workflow_runs: runs.slice(page * 100, page * 100 + 100) }));
        return answer(pages);
      }
      if (route.startsWith('compare/')) {
        const key = route.slice('compare/'.length);
        if (Object.hasOwn(w.compares, key)) {
          const val = w.compares[key];
          if (val instanceof Error) throw val;
          return reply(val);
        }
        return reply({ status: 'ahead', files: [{ filename: 'godot/x.gd' }] });
      }
      const head = /head_sha=(\w+)/.exec(route)?.[1], runId = /runs\/(\d)\/attempts/.exec(route)?.[1];
      if (head) { const its = Object.keys(w.prs).find(key => at(key) === head), now = w.prs[its].checks; return reply({ workflow_runs: [{ id: Number(its), run_attempt: 1, head_sha: head, status: now ? 'completed' : 'in_progress', conclusion: now }] }); }
      if (runId) return reply([{ jobs: w.prs[runId].checks ? [{ name: 'All checks', head_sha: at(runId), status: 'completed', conclusion: w.prs[runId].checks }] : [] }]);
      if (route.includes('/files')) return reply([pr.files]);
      if (/reviews$/.test(route) && pr.unread) throw new Error('HTTP 502');
      if (/(reviews|comments)$/.test(route)) return reply([pr[/\w+$/.exec(route)[0]]]);
      return reply({ changed_files: pr.files.length, ...pr.info });
    };
    return w;
  };
  const tierOf = w => ({ base, head, issue }) => classifyDiff(base === undefined ? [] : Object.values(w.prs).find(({ info }) => info.head.sha === head).files.flatMap(({ filename: p, previous_filename: from, status, additions, deletions = 0 }) => [
    ...from ? [{ path: from, status: 'D', oldMode: '100644', newMode: '000000', added: 0, deleted: 0 }] : [], { path: p, status: { added: 'A', renamed: 'A', removed: 'D' }[status] ?? 'M', oldMode: '100644', newMode: status === 'removed' ? '000000' : '100644', added: additions, deleted: deletions }]), { issue });
  const kinds = { 1: 'godot/fx/f#.gd', '0B': 'godot/fx/test/f#_check.gd', '0A': 'docs/f#.md' };
  const all = (...tiers) => w => { for (const [i, pr] of Object.values(w.prs).entries()) { const kind = kinds[tiers[i % tiers.length]]; if (kind) pr.files = [{ filename: kind.replace('#', i + 1), additions: 5 }]; } };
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
  const only = (...who) => (w, pr) => { pr.comments = who.map(name => passComment(name, 2)); };
  const both = (...changes) => (w, pr) => { for (const change of changes) change(w, pr); };

  // Core batch merges & up-to-6 Tier 0/1 batching.
  for (const ids of [[1, 2], [1, 2, 3]]) {
    const w = batch(ids.length + ' PRs land on one green main', undefined, ids, new RegExp('^Batch merged: ' + ids.join(', ')), { writes: lands(ids) });
    check('main is read right before every approval and merge of ' + ids.length + ' PRs', w.unchecked.length === 0);
    check('each approval names the batch and its passes', ids.every(n => w.prs[n].reviews[0].body.includes('Batch (R598) on green main ' + TIP + ': PR 1 (CODE PASS from codex and neon), PR 2')));
    batch('check only writes nothing for ' + ids.length + ' PRs', undefined, ids, /^Batch check passed on green main d{40}: PR 1 /, { checkOnly: true });
  }
  const mine = w => { for (const pr of Object.values(w.prs)) pr.info.user = { login: 'rcbailey12' }; };
  const six = [1, 2, 3, 4, 5, 6], low = all(1, '0B', '0A');
  for (const [whose, own, state] of [['other people\'s', () => {}, 'APPROVED'], ['the account\'s own', mine, 'COMMENTED']]) {
    for (const [ids, files, named] of [[[1, 2], () => {}, {}], [[1, 2, 3], () => {}, {}], [six, low, {}], [six, all(1), { maxTier: 1 }]]) {
      const w = batch(`${ids.length} of ${whose} PRs land`, w => { own(w); files(w); }, ids, [new RegExp('^Batch merged: ' + ids.join(', ')), /Cancelled the earlier main checks of this batch: /], { writes: lands(ids), ...named });
      check(`${ids.length} ${whose} orders are ${state}`, ids.every(n => w.prs[n].reviews.length === 1 && w.prs[n].reviews[0].state === state));
      check(`${ids.length} ${whose} plan.js reads batch`, ids.every(n => JSON.stringify(batchIn(w.prs[n].reviews, 'rcbailey12', n)) === JSON.stringify({ start: TIP, prs: ids })));
    }
  }

  // Bundle A3b (issue 5353): disjoint bookkeeping/docs main advance tolerance in postBatch!
  for (const okPath of ['HANDOFF.md', 'contrib/opus/LOOP.md', 'contrib/opus/FINDINGS.md', 'contrib/opus/loop/2027-01-01.md', 'contrib/opus/findings/R605.md', 'docs/REVIEW_PROTOCOL.md', 'docs/notes.txt', 'contrib/astra/pods/PITCH_LEDGER.md']) {
    same('isDisjointBookkeeping accepts ' + okPath, isDisjointBookkeeping(okPath), true);
  }
  for (const codePath of ['godot/rules/rules.gd', 'tools/pc/review_verdict.js', 'contrib/opus/tools/waiting_work.js', '.github/workflows/checks.yml', 'HANDOFF.md.js', 'docs/script.js', 'docs/archive/browser_probes/probe.py', 'docs/run.sh', 'docs/tool.bat', 'docs/check.gd', 'docs/../tools/x.md']) {
    same('isDisjointBookkeeping rejects ' + codePath, isDisjointBookkeeping(codePath), false);
  }
  // 1) Preflight ran on an older main B1, and main advanced to TIP with ONLY disjoint bookkeeping/docs -> batch SUCCEEDS!
  const OLD_MAIN = 'f'.repeat(40);
  batch('tolerates preflight base behind main by disjoint bookkeeping commit', w => {
    w.preflight = ({ pr }) => ({ ok: true, rows: [], base: pr === '2' ? OLD_MAIN : TIP });
    w.compares[`${OLD_MAIN}...${TIP}`] = { status: 'ahead', files: [{ filename: 'HANDOFF.md' }, { filename: 'contrib/opus/LOOP.md' }, { filename: 'docs/notes.md' }, { filename: 'docs/new.md', previous_filename: 'docs/old.md', status: 'renamed' }] };
  }, [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
  // 2) Preflight base behind main by an OVERLAPPING docs file -> STILL REFUSED!
  batch('refuses preflight base behind main by overlapping docs file', both(all('0A'), w => {
    w.preflight = ({ pr }) => ({ ok: true, rows: [], base: pr === '2' ? OLD_MAIN : TIP });
    w.compares[`${OLD_MAIN}...${TIP}`] = { status: 'ahead', files: [{ filename: 'docs/f1.md' }] };
  }), [1, 2], /PR 2 preflight: it ran on main at f{40}, and main is at d{40}/);
  // 3) Preflight base behind main by executable under docs/ or renamed code->doc file -> STILL REFUSED!
  batch('refuses preflight base behind main by docs/script.js', w => {
    w.preflight = ({ pr }) => ({ ok: true, rows: [], base: OLD_MAIN });
    w.compares[`${OLD_MAIN}...${TIP}`] = { status: 'ahead', files: [{ filename: 'docs/script.js' }] };
  }, [1, 2], /PR 1 preflight: it ran on main at f{40}/);
  batch('refuses preflight base behind main by docs/script.js renamed to docs/new.md', w => {
    w.preflight = ({ pr }) => ({ ok: true, rows: [], base: OLD_MAIN });
    w.compares[`${OLD_MAIN}...${TIP}`] = { status: 'ahead', files: [{ filename: 'docs/new.md', previous_filename: 'docs/script.js', status: 'renamed' }] };
  }, [1, 2], /PR 1 preflight: it ran on main at f{40}/);
  batch('refuses preflight base behind main by code renamed to doc', w => {
    w.preflight = ({ pr }) => ({ ok: true, rows: [], base: OLD_MAIN });
    w.compares[`${OLD_MAIN}...${TIP}`] = { status: 'ahead', files: [{ filename: 'docs/x.md', previous_filename: 'tools/x.js' }] };
  }, [1, 2], /PR 1 preflight: it ran on main at f{40}/);
  same('isBookkeepingAdvance refuses docs/script.js', isBookkeepingAdvance(() => ({ status: 'ahead', files: [{ filename: 'docs/script.js' }] }), OLD_MAIN, TIP), false);
  same('isBookkeepingAdvance refuses rename docs/script.js -> docs/new.md', isBookkeepingAdvance(() => ({ status: 'ahead', files: [{ filename: 'docs/new.md', previous_filename: 'docs/script.js', status: 'renamed' }] }), OLD_MAIN, TIP), false);
  same('isBookkeepingAdvance refuses renamed file without previous_filename', isBookkeepingAdvance(() => ({ status: 'ahead', files: [{ filename: 'docs/new.md', status: 'renamed' }] }), OLD_MAIN, TIP), false);
  // 4) Disjoint bookkeeping commit lands on main BETWEEN PR 1 and PR 2 -> batch TOLERATES and merges all 3!
  batch('tolerates disjoint HANDOFF/LOOP bookkeeping commit landing mid-batch', once('wait', (pr, w) => {
    if (w.prs[1].info.merged && !w.prs[2].info.merged) w.land('e', { bookkeepingFiles: ['HANDOFF.md', 'contrib/opus/LOOP.md'] });
  }), [1, 2, 3], /^Batch merged: 1, 2, 3/, { writes: lands([1, 2, 3]) });
  // 5) Disjoint bookkeeping commit lands right before PR 1 squash -> confirmSquash tolerates it!
  batch('tolerates disjoint bookkeeping commit landing right before squash', once('merge 1', (pr, w) => {
    w.land('e', { bookkeepingFiles: ['contrib/opus/findings/R605.md'] });
  }), [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
  // 6) Code commit landing mid-batch -> STILL STOPS!
  const stopped = why => [new RegExp('Batch stopped at PR 2: .*' + why), /Merged: 1\. Stopped: 2\. Not tried: 3\.$/];
  batch('still stops when unrelated code commit lands mid-batch', once('wait', (pr, w) => {
    if (w.prs[1].info.merged) w.land('e');
  }), [1, 2, 3], stopped('main moved to e{40} during this batch, and 1{40} was expected'), { writes: lands([1]) });
  // 7) Overlapping docs commit landing mid-batch -> STILL STOPS!
  batch('still stops when overlapping docs commit lands mid-batch', both(all('0A'), once('wait', (pr, w) => {
    if (w.prs[1].info.merged && !w.prs[2].info.merged) w.land('e', { bookkeepingFiles: ['docs/f2.md'] });
  })), [1, 2, 3], stopped('main moved to e{40} during this batch'), { writes: lands([1]) });
  // 8) Truncated (>= 300 files) or errored compare fails closed!
  same('isBookkeepingAdvance fails closed on >= 300 files', isBookkeepingAdvance(() => ({ status: 'ahead', files: Array(300).fill({ filename: 'HANDOFF.md' }) }), OLD_MAIN, TIP), false);
  same('isBookkeepingAdvance fails closed on API error', isBookkeepingAdvance(() => { throw new Error('HTTP 502'); }, OLD_MAIN, TIP), false);
  same('isBookkeepingAdvance fails closed on empty file list', isBookkeepingAdvance(() => ({ status: 'ahead', files: [] }), OLD_MAIN, TIP), false);

  // Tier 2 / Tier 1 / Tier 0B / Tier 0A rules & Round 3/4 telemetry vs explicit Chair hold.
  batch('Tier 2 needs two non-author families', only('Astra'), [1, 2], /- PR 2: Tier 2 needs CODE PASS from two.*Found: codex\.$/);
  batch('Tier 2 needs Opus or Astra', only('Neon', 'DeepSeek'), [1, 2], /- PR 2: Tier 2 needs Opus or Astra/);
  batch('Tier 1 lands with one pass (even on issue % 10 === 0)', both(all(1), only('Neon'), (w, pr) => { pr.info.head.ref = 'opus/issue-20'; }), [1, 2], /^Batch check passed/, { checkOnly: true });
  batch('Tier 0A lands with no review seat', both(all('0A'), only()), [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
  batch('Round 3/4 FIX_FIRST on prior heads lands once fresh CODE_PASS arrives', (w, pr) => {
    pr.comments = [fixComment('Astra', 1, at(4)), fixComment('Astra', 2, at(3)), fixComment('Astra', 3, at(3)), passComment('Neon', 2), passComment('Astra', 2)];
  }, [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
  batch('explicit vs-chair action=hold blocks batch', (w, pr) => {
    pr.comments.push(said(chairTag('hold', 1, at(2))));
  }, [1, 2], /- PR 2: the Board Chair holds it with a vs-chair tag \(R597\)$/);
  batch('vs-chair action=clear lifts vs-chair hold in batch', (w, pr) => {
    pr.comments.push(said(chairTag('hold', 2, at(2))), said(`Chair Gate: cleared\n\n${chairTag('clear', 2, at(2))}`));
  }, [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });
  batch('standing FIX_FIRST tag on head blocks batch', (w, pr) => {
    pr.comments.push(fixComment('Astra', 2, at(2)));
  }, [1, 2], /- PR 2: A review still holds this PR: codex FIX FIRST$/);
  batch('vs-hold tag blocks batch', (w, pr) => {
    pr.comments.push(said(holdTag('neon', at(3))));
  }, [1, 2], /- PR 2: A review still holds this PR: neon HOLD$/);
  batch('shared file blocks batch', (w, pr) => pr.files.push({ filename: 'godot/f1.gd' }), [1, 2], /- godot\/f1\.gd is changed by PRs 1 and 2$/);
  batch('red nightly blocks batch', w => { w.runs = [green, nightly('failure')]; }, [1, 2], /- main: main is red in its newest full sweep/);
  batch('untested main blocks batch', w => { w.tip = 'f'.repeat(40); }, [1, 2], /- main: main at f{40} is untested/);
  batch('failed merge mid-batch dismisses approval and stops cleanly', (w, pr) => { pr.refuse = 'HTTP 405'; }, [1, 2, 3], stopped('HTTP 405.*approval was dismissed'), { writes: [...lands([1, 2]), 'dismissals 2'] });
  // Ambiguous-merge recovery (approvedHere) matches mixed-case owner login 'Rcbailey12' cleanly.
  batch('approvedHere recovers ambiguous merge with mixed-case owner login Rcbailey12', (w, pr) => {
    const origOn = w.on;
    w.on = (ev, worldRef) => {
      origOn(ev, worldRef);
      if (ev === 'merge 2') {
        pr.reviews.at(-1).user.login = 'Rcbailey12';
        w.land('2');
        pr.refuse = 'HTTP 502 after landing';
      }
    };
  }, [1, 2], /^Batch merged: 1, 2/, { writes: lands([1, 2]) });

  // CLI argument checks & friction logging.
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'review-verdict-home-'));
  const log = path.join(home, 'Downloads', 'voidsworn_test', 'desk', 'telemetry', 'friction.jsonl');
  process.on('exit', () => fs.rmSync(home, { recursive: true, force: true, maxRetries: 3 }));
  const cliWith = (more, ...args) => spawnSync(process.execPath, [path.join(__dirname, '../../../tools/pc/review_verdict.js'), ...args], {
    encoding: 'utf8', windowsHide: true,
    env: { ...process.env, PATH: '', Path: '', HOME: home, USERPROFILE: home, VS_FRICTION_FILE: '', ...more },
  });
  const cli = (...args) => cliWith({ VS_NO_FRICTION_LOG: '1' }, ...args);
  for (const [name, args, want] of [
    ['--check-only outside a batch is refused', ['1', SHA, 'board', 'MERGE', 'no-ryan-signoff', __filename, '--check-only'], /only go with batch/],
    ['--dry-run inside a batch is refused', ['batch', '1@' + at(1), '2@' + at(2), 'no-ryan-signoff', __filename, '--dry-run'], /never do/],
    ['--max-tier 3 is refused', ['batch', '1@' + at(1), '2@' + at(2), 'no-ryan-signoff', __filename, '--max-tier', '3'], /--max-tier is 0, 1 or 2/],
    ['duplicate PR pin is refused', ['batch', '1@' + at(1), '1@' + at(1).toUpperCase(), 'no-ryan-signoff', __filename], /PR 1 is in the batch twice/],
  ]) { const r = cli(...args); check(name, r.status === 1 && want.test(r.stderr)); }

  const kindOf = s => frictionOf(s)?.[0];
  same('friction of HTTP 422', kindOf('The approval request failed: gh: Unprocessable Entity (HTTP 422).'), 'self_approve_422');
  same('friction of chair hold', kindOf('A review still holds this PR: chair HOLD'), 'chair_gate_regex');
  same('friction of oversized batch', kindOf('Batch refused.\n- PR 2 preflight: source size: over the 1000 line cap'), 'oversized_pr_split');
  same('friction of generic batch refusal', kindOf('Batch refused.\n- PR 2: conflict'), 'other');
  same('batchReady is exported', typeof batchReady, 'function');

  // R603 PR-wide chairAllowsSize tag checks.
  const tag = `<!-- vs-chair action=allow_size at=${SHA} -->`, prWide = '<!-- vs-chair action=allow_size -->', prRight = '<!-- vs-chair action=allow_size pr=5351 -->', prWrong = '<!-- vs-chair action=allow_size pr=999 -->';
  const ownerNote = body => ({ user: { login: 'rcbailey12' }, created_at: '2026-12-27T00:00:00Z', body });
  for (const body of [tag, 'Size allowed.\n\n' + tag, prWide, 'Size allowed PR-wide.\n\n' + prWide, prRight]) {
    same('allow_size tag: ' + JSON.stringify(body.slice(0, 30)), [chairAllowsSize([ownerNote(body)], SHA, 5351), chairAllowsSize([ownerNote(body)], at(2), 5351), [...verdictsAt([ownerNote(body)], SHA)], [...looseAt([ownerNote(body)], [SHA])], round4ChairGate([ownerNote(body)]).blocked], [true, true, [], [], false]);
  }
  same('allow_size rejects mismatched pr=999 and missing prNumber', [chairAllowsSize([ownerNote(prWrong)], SHA, 5351), chairAllowsSize([ownerNote(prRight)], SHA)], [false, false]);
  void log;
}

if (failed) {
  console.error('FAIL review_verdict_tests: ' + failed + ' case(s) failed');
  process.exit(1);
}
console.log('PASS review_verdict_tests: machine-tag parser, own-PR REST squash merge, HTTP 422 fallback, disjoint postBatch bookkeeping tolerance, red-main lock, carry-forward, and R603 guardrails all verified');
