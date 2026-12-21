'use strict';
// Issue 4227 (Shift-Left SL-6): tools/pc/review_verdict.js honours the R588 reconciliation of
// visual PASS, technical CODE PASS, and merge-authorization verdicts. A normal *_tests.js row
// for contrib/opus/tools/run_all_checks.js. Reads the helper and runs it with a stub gh shim.
const assert = require('assert');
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
  return shim;
}

const CASES = [
  { name: 'MERGE from board approves and auto-merges', args: { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'ok' }, expect: /Approved at /, mustApprove: true },
  { name: 'APPROVE from codex approves', args: { pr: '1', sha: SHA, reviewer: 'codex', verdict: 'APPROVE', signoff: 'no-ryan-signoff', notes: 'ok' }, mustApprove: true },
  { name: 'PASS from neon approves (visual sign-off)', args: { pr: '1', sha: SHA, reviewer: 'neon', verdict: 'PASS', signoff: 'no-ryan-signoff', notes: 'ok' }, mustApprove: true },
  { name: 'PASS from board is a comment only', args: { pr: '1', sha: SHA, reviewer: 'board', verdict: 'PASS', signoff: 'no-ryan-signoff', notes: 'ok' }, mustApprove: false },
  { name: 'CODE PASS from board approves (technical cross-review)', args: { pr: '1', sha: SHA, reviewer: 'board', verdict: 'CODE PASS', signoff: 'no-ryan-signoff', notes: 'ok' }, mustApprove: true },
  { name: 'CODE PASS from codex approves', args: { pr: '1', sha: SHA, reviewer: 'codex', verdict: 'CODE PASS', signoff: 'no-ryan-signoff', notes: 'ok' }, mustApprove: true },
  { name: 'CODE PASS from neon is a comment only (visual reviewer, not technical)', args: { pr: '1', sha: SHA, reviewer: 'neon', verdict: 'CODE PASS', signoff: 'no-ryan-signoff', notes: 'ok' }, mustApprove: false },
  { name: 'FIX FIRST from any reviewer is a comment only', args: { pr: '1', sha: SHA, reviewer: 'neon', verdict: 'FIX FIRST', signoff: 'no-ryan-signoff', notes: 'ok' }, mustApprove: false },
  { name: 'hold-for-ryan with MERGE still only comments', args: { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'hold-for-ryan', notes: 'waiting' }, mustApprove: false, expect: /Waiting for Ryan/ },
];

let failed = 0;
for (const c of CASES) {
  const shim = makeShim();
  try {
    const result = postVerdict(c.args, shim);
    const approved = shim.calls.some(call => call.args.includes('-X') && call.args.some(a => typeof a === 'string' && /\/reviews$/.test(a)));
    if (c.mustApprove && !approved) { console.log('FAIL ' + c.name + ' did not post an approval'); failed++; continue; }
    if (!c.mustApprove && approved) { console.log('FAIL ' + c.name + ' posted an approval but should have only commented'); failed++; continue; }
    if (c.expect && !c.expect.test(String(result))) { console.log('FAIL ' + c.name + ' result "' + result + '" did not match ' + c.expect); failed++; continue; }
    console.log('PASS ' + c.name);
  } catch (error) {
    console.log('FAIL ' + c.name + ' threw: ' + error.message);
    failed++;
  }
}

// Argument validation: bad reviewer and bad verdict must throw.
for (const [label, args] of [
  ['bad reviewer rejected', { pr: '1', sha: SHA, reviewer: 'muse', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: '' }],
  ['bad signoff rejected', { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE', signoff: 'go', notes: '' }],
  ['verdict with newline rejected', { pr: '1', sha: SHA, reviewer: 'board', verdict: 'MERGE\n', signoff: 'no-ryan-signoff', notes: '' }],
  ['bad sha rejected', { pr: '1', sha: 'zz', reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: '' }],
]) {
  try { postVerdict(args, makeShim()); console.log('FAIL ' + label + ' did not throw'); failed++; }
  catch { console.log('PASS ' + label); }
}

// FIX FIRST must throw when auto-merge is already enabled on the PR.
try {
  postVerdict({ pr: '1', sha: SHA, reviewer: 'board', verdict: 'FIX FIRST', signoff: 'no-ryan-signoff', notes: 'hold' }, makeShim({ autoMerge: true }));
  console.log('FAIL FIX FIRST with auto-merge enabled did not throw');
  failed++;
} catch (error) {
  if (/auto-merge/i.test(error.message)) console.log('PASS FIX FIRST with auto-merge enabled throws');
  else { console.log('FAIL FIX FIRST threw unexpected: ' + error.message); failed++; }
}

if (failed) { console.log('FAIL: ' + failed + ' review_verdict case(s) failed'); process.exit(1); }
console.log('PASS: review_verdict honours PASS, CODE PASS, MERGE and APPROVE as the three approving verdict kinds');

module.exports = { inputGlobs: ['tools/pc/review_verdict.js', 'tools/pc/facts.json', 'contrib/opus/tools/review_verdict_tests.js'] };
