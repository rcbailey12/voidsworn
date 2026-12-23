'use strict';

const { spawnSync } = require('node:child_process');
const { readFileSync } = require('node:fs');
const { parseArgs } = require('node:util');
const { hostedChecks } = require('../ci/pr_preflight');
const equiv = require('../ci/rebase_equiv');

const REPO = 'rcbailey12/voidsworn';
const REVIEWERS = new Map([['neon', 'Neon'], ['board', 'Board'], ['codex', 'Codex']]);
// The names reviewers open their verdicts with, by model family. Two passes from one family are one pass.
const FAMILIES = new Map([['neon', 'neon'], ['opus', 'claude'], ['claude', 'claude'], ['board', 'claude'],
  ['astra', 'codex'], ['codex', 'codex'], ['deepseek', 'deepseek']]);
const CARRY = 'CARRY FORWARD';
// These say nothing about the code, so they neither pass nor hold it.
const NOT_CODE = ['PASS', 'MERGE', 'APPROVE', CARRY];

function gh(args, input) {
  const result = spawnSync('gh', args, {
    encoding: 'utf8', input, timeout: 30000, maxBuffer: 16 << 20, windowsHide: true,
  });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(result.stderr.trim() || `gh exited ${result.status}`);
  return result.stdout.trim();
}

function approvalHeld(reviews) {
  // The Board and Neon can both post as rcbailey12. Do not overwrite the Board's request for changes.
  const latest = reviews.findLast(review => review.user?.login === 'rcbailey12' &&
    ['APPROVED', 'CHANGES_REQUESTED', 'DISMISSED'].includes(review.state));
  return latest?.state === 'CHANGES_REQUESTED';
}

// The newest code verdict from each family, on this exact commit or (with no sha) on any. Comments come oldest first.
function verdictsAt(comments, sha) {
  const latest = new Map();
  for (const { user, body } of comments) {
    if (user?.login !== 'rcbailey12') continue;
    const top = String(body || '').split(/\r?\n/).slice(0, 6);
    const m = /^\W*(\w+) (?:blind review R\d+|\(review\)): \W*([A-Z][A-Z ]*[A-Z])\b/.exec(top[0]);
    const family = FAMILIES.get(m?.[1].toLowerCase());
    // A re-review also names older commits and the base. The first full SHA is the one it pins.
    const pinned = /\b[a-f0-9]{40}\b/i.exec(top.join('\n'))?.[0].toLowerCase();
    if (family && !NOT_CODE.includes(m[2]) && (!sha || pinned === sha)) latest.set(family, m[2]);
  }
  return latest;
}

// R594: a rebase that changed nothing but its base keeps the two CODE PASS verdicts of the commit they were given on.
// The receipt only says what to prove. The proof is run again here, on this PC's own Git objects.
function checkCarry({ receipt, sha, pr, branch, api, compare }) {
  if (receipt?.tool !== 'rebase_equiv' || receipt.version !== equiv.VERSION || receipt.status !== 'EQUIVALENT' ||
      ![receipt.old, receipt.new, receipt.base].every(id => /^[a-f0-9]{40}$/.test(id))) {
    throw new Error('The carry-forward receipt is not an EQUIVALENT rebase_equiv.js result. This head needs a new blind review.');
  }
  if (receipt.new !== sha || receipt.old === sha) throw new Error('The carry-forward receipt is for another head. Nothing was posted.');
  const against = api(`repos/${REPO}/compare/${receipt.base}...main`);
  if (!['ahead', 'identical'].includes(against.status)) throw new Error('The carry-forward receipt was made against a base that is not on main.');
  // Default registries only, whatever the receipt used.
  const proof = compare({ old: receipt.old, new: sha, base: receipt.base });
  if (proof.status !== 'EQUIVALENT' || proof.old !== receipt.old || proof.new !== sha) {
    throw new Error('rebase_equiv.js does not confirm the receipt: ' + (proof.reasons || []).join('; ') + '. This head needs a new blind review.');
  }
  const comments = api(`repos/${REPO}/issues/${pr}/comments`, ['--paginate', '--slurp']).flat();
  const before = verdictsAt(comments, receipt.old);
  // Nobody reviews their own work: a pass from the family that owns the branch does not count.
  const author = FAMILIES.get(branch.split('/')[0]);
  const passed = [...before].filter(([family, verdict]) => verdict === 'CODE PASS' && family !== author).map(([family]) => family).sort();
  // Any other word is a hold, at the old commit, at this one, or as a family's newest word on a commit in between.
  const held = [...before, ...verdictsAt(comments, sha), ...verdictsAt(comments)].filter(([, verdict]) => verdict !== 'CODE PASS');
  if (held.length) throw new Error('A review still holds this PR: ' + [...new Set(held.map(hold => hold.join(' ')))].join(', '));
  if (passed.length < 2) {
    throw new Error(`Carry-forward needs CODE PASS from two non-author model families on this PR at ${receipt.old}. Found: ${passed.join(', ') || 'none'}.`);
  }
  return `Carry-forward (R594): CODE PASS from ${passed.join(' and ')} at ${receipt.old} holds at ${sha}. ` +
    `rebase_equiv.js ran again and found only a new base (${receipt.base}).`;
}

// The newest main checks run that finished with an answer. A cancelled run says nothing about main.
function mainChecks(api) {
  const runs = api(`repos/${REPO}/actions/workflows/main_checks.yml/runs?branch=main&per_page=30`).workflow_runs || [];
  return runs.find(r => r.head_branch === 'main' && r.status === 'completed' && !['cancelled', 'skipped', 'neutral', 'stale'].includes(r.conclusion));
}

function postVerdict({ pr, sha, reviewer, verdict, signoff, notes, receipt, repairMain = false }, run = gh, compare = equiv.compare) {
  if (!/^[1-9]\d*$/.test(pr) || !/^[a-f0-9]{40}$/i.test(sha) || !REVIEWERS.has(reviewer) ||
      !verdict?.trim() || /[\r\n]/.test(verdict) || !['no-ryan-signoff', 'hold-for-ryan'].includes(signoff)) {
    throw new Error('Expected a PR number, full reviewed SHA, reviewer, verdict and explicit sign-off status.');
  }
  sha = sha.toLowerCase();
  verdict = verdict.trim().toUpperCase();
  const pull = `repos/${REPO}/pulls/${pr}`;
  const approves = ['MERGE', 'APPROVE'].includes(verdict);
  if (Boolean(receipt) !== (verdict === CARRY) && !(receipt && approves)) {
    throw new Error(`A carry-forward receipt goes with ${CARRY}, MERGE or APPROVE, and ${CARRY} needs one.`);
  }
  if (receipt && reviewer !== 'board') throw new Error('Only the Board carries reviews forward.');
  if (repairMain && !approves) throw new Error('--repair-main only goes with MERGE or APPROVE.');
  let body = `${REVIEWERS.get(reviewer)} (review): ${verdict} at ${sha}${notes.trim() ? `\n\n${notes.trimEnd()}` : ''}`;
  const api = (route, flags = []) => JSON.parse(run(['api', '--hostname', 'github.com', route, ...flags]));
  const post = (route, data) => JSON.parse(run(['api', '--hostname', 'github.com', '-X', 'POST', route, '--input', '-'], JSON.stringify(data)));
  const currentHead = info => info.state === 'open' && info.head?.sha === sha;
  const eligible = info => !info.draft && info.base?.ref === 'main' && info.head?.repo?.full_name === REPO;
  const info = api(pull);
  if (!currentHead(info)) throw new Error('PR closed or head changed. Review the current commit before posting.');

  function comment(reason) {
    post(`repos/${REPO}/issues/${pr}/comments`, { body });
    return reason;
  }
  // Verdict kinds (RULEBOOK 2.10 and 2.2, REVIEW_PROTOCOL section 5, issue 4227 Shift-Left SL-6
  // reconciliation): PASS is a visual review verdict (Neon on visuals, audio and effects); CODE PASS is
  // a technical cross-review verdict from any assigned non-author reviewer (Board or Codex, and Neon when
  // a code-only PR has no visual work); MERGE and APPROVE are the separate merge-authorization verdicts.
  // ONLY MERGE and APPROVE post a GitHub approval through this helper and request squash auto-merge.
  // PASS and CODE PASS post head-pinned verdict comments on the PR without approval, so a single reviewer
  // cannot merge a PR before the two-model cross-review (facts.json review.defaultCount: 2) completes.
  // Keep the reviewer's exact verdict in the first line for the waiting-work list.
  // CARRY FORWARD (R594) records that earlier CODE PASS verdicts hold after a pure rebase. It is a comment too.
  if (receipt) {
    if (hostedChecks(api, sha, info.head.ref) !== 'green') throw new Error('Carry-forward waits for green All checks at the new head. Nothing was posted.');
    body += '\n\n' + checkCarry({ receipt, sha, pr, branch: info.head.ref, api, compare });
  }
  if (!approves) {
    const result = comment('Verdict posted without approval.');
    if (verdict === 'FIX FIRST' && info.auto_merge) {
      throw new Error('FIX FIRST posted. Auto-merge was already enabled. Alert the Board to turn it off immediately. Do not repost.');
    }
    return result;
  }
  if (signoff === 'hold-for-ryan') return comment('Verdict posted without approval. Waiting for Ryan.');
  if (!eligible(info)) {
    return comment('Verdict posted without approval. Only ready, same-repo PRs into main can auto-merge here.');
  }

  // R594: four PRs merged onto a red main while it broke five runs in a row. Only a named repair may land on red.
  const mainRun = mainChecks(api);
  if (mainRun?.conclusion !== 'success') {
    const state = mainRun ? `main is red (${mainRun.conclusion} at ${mainRun.head_sha}, run ${mainRun.id})` : 'no finished main checks run was found';
    if (!repairMain) throw new Error(`Not merging: ${state}. Fix main first, or pass --repair-main when this PR is the repair. Nothing was posted.`);
    if (!notes.trim()) throw new Error('--repair-main needs notes that say what this PR repairs. Nothing was posted.');
    body += `\n\nRed-main exception (R594, --repair-main): ${state}. This PR is the repair.`;
  }
  const green = hostedChecks(api, sha, info.head.ref) === 'green';
  const reviews = api(`${pull}/reviews`, ['--paginate', '--slurp']).flat();
  const before = api(pull);
  if (!currentHead(before) || !eligible(before)) throw new Error('PR closed, stopped being eligible, or head changed before approval.');
  if (approvalHeld(reviews)) return comment('Verdict posted without approval. The Board has requested changes.');

  const approval = post(`${pull}/reviews`, { event: 'APPROVE', commit_id: sha, body });
  if (approval.state !== 'APPROVED' || approval.commit_id !== sha) {
    throw new Error('GitHub did not confirm approval at the reviewed commit. Auto-merge was not requested.');
  }
  const after = api(pull);
  if (after.merged && after.head?.sha === sha) return 'Approved and already merged at the reviewed commit.';
  if (!currentHead(after) || !eligible(after)) throw new Error('Approval posted, but PR closed, stopped being eligible, or head changed. Auto-merge was not requested.');
  try {
    // With no admin override, GitHub's main ruleset still applies when All checks is not green.
    const result = run(['pr', 'merge', pr, '--repo', `github.com/${REPO}`, '--auto', '--squash', '--match-head-commit', sha]);
    return `Approved at ${sha}. ${green ? 'All checks green.' : 'All checks not green; GitHub enforces the required check.'}${result ? `\n${result}` : ''}`;
  } catch (error) {
    throw new Error(`Approval posted at ${sha}, but squash auto-merge failed: ${error.message}`);
  }
}

if (require.main === module) {
  try {
    const { values, positionals } = parseArgs({ allowPositionals: true, options: { 'carry-forward': { type: 'string' }, 'repair-main': { type: 'boolean' } } });
    const [pr, sha, reviewer, verdict, signoff, notesFile] = positionals;
    if (positionals.length !== 6) {
      throw new Error('Usage: node tools/pc/review_verdict.js PR SHA neon|board|codex "VERDICT" no-ryan-signoff|hold-for-ryan NOTES_FILE ' +
        '[--carry-forward RECEIPT.json] [--repair-main]');
    }
    const receipt = values['carry-forward'] === undefined ? undefined : JSON.parse(readFileSync(values['carry-forward'], 'utf8').replace(/^\uFEFF/, ''));
    console.log(postVerdict({ pr, sha, reviewer, verdict, signoff, notes: readFileSync(notesFile, 'utf8'), receipt, repairMain: values['repair-main'] }));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}

module.exports = { postVerdict, verdictsAt };
