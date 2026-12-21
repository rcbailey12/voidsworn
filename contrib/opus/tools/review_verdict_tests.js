'use strict';
// Issue 4227 (Shift-Left SL-6): tools/pc/review_verdict.js enforces RULEBOOK 2.10 and 2.2 (narrowing R586) by
// treating visual PASS and technical CODE PASS as head-pinned verdict comments only; only MERGE and APPROVE
// post a GitHub approval and request squash auto-merge. Normal *_tests.js row for run_all_checks.js.
// Each case asserts BOTH whether a GitHub review approval was posted AND whether `gh pr merge --auto --squash`
// was invoked, so a single reviewer can never slip through the two-model gate (facts.json review.defaultCount: 2).
const path = require('path');
const { postVerdict } = require('../../../tools/pc/review_verdict.js');

const SHA = 'a'.repeat(40);
const REPO = 'rcbailey12/voidsworn';

function makeShim({ headSha = SHA, state = 'open', draft = false, baseRef = 'main', autoMerge = false, reviews = [], green = true, approvalState = 'APPROVED', mergeOk = true } = {}) {
  const info = () => ({ state, draft, head: { sha: headSha, ref: 'opus/issue-4227', repo: { full_name: REPO } }, base: { ref: baseRef }, auto_merge: autoMerge, merged: false });
  const calls = [];
  function shim(args, input) {
    calls.push({ args, input });
    const route = args.find(a => typeof a === 'string' && a.startsWith('repos/'));
    if (args[0] === 'api' && args.includes('-X') && route?.endsWith('/comments')) return '{}';
    if (args[0] === 'api' && args.includes('-X') && /\/reviews$/.test(route || '')) return JSON.stringify({ state: approvalState, commit_id: headSha });
    if (args[0] === 'api' && /\/reviews$/.test(route || '')) return JSON.stringify([reviews]);
    if (args[0] === 'api' && /\/workflows\/checks\.yml\/runs/.test(route || '')) {
      return JSON.stringify({ workflow_runs: green ? [{ id: 1, run_attempt: 1, head_sha: headSha, status: 'completed', conclusion: 'success' }] : [] });
    }
    if (args[0] === 'api' && /\/actions\/runs\/\d+\/attempts\//.test(route || '')) {
      return JSON.stringify([{ jobs: [{ name: 'All checks', head_sha: headSha, status: 'completed', conclusion: 'success' }] }]);
    }
    if (args[0] === 'api' && /\/pulls\/\d+$/.test(route || '')) return JSON.stringify(info());
    if (args[0] === 'pr' && args[1] === 'merge') {
      if (!mergeOk) throw new Error('merge refused');
      return 'Pull request #1 scheduled for merge';
    }
    return '{}';
  }
  shim.calls = calls;
  shim.approvalPosted = () => calls.some(c => c.args.includes('-X') && c.args.some(a => typeof a === 'string' && /\/reviews$/.test(a)));
  shim.mergeInvoked = () => calls.some(c => c.args[0] === 'pr' && c.args[1] === 'merge' && c.args.includes('--auto') && c.args.includes('--squash'));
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

if (failed) { console.log('FAIL: ' + failed + ' review_verdict case(s) failed'); process.exit(1); }
console.log('PASS: only MERGE and APPROVE invoke `gh pr merge --auto --squash`; PASS, CODE PASS, FIX FIRST and BLOCKING stay comment-only');

module.exports = { inputGlobs: ['tools/pc/review_verdict.js', 'tools/pc/facts.json', 'contrib/opus/tools/review_verdict_tests.js'] };
