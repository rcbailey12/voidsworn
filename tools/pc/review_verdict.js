'use strict';

const { spawnSync } = require('node:child_process');
const { readFileSync } = require('node:fs');

const REPO = 'rcbailey12/voidsworn';
const REVIEWERS = new Map([['neon', 'Neon'], ['board', 'Board'], ['codex', 'Codex']]);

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

function postVerdict({ pr, sha, reviewer, verdict, signoff, notes }, run = gh) {
  if (!/^[1-9]\d*$/.test(pr) || !/^[a-f0-9]{40}$/i.test(sha) || !REVIEWERS.has(reviewer) ||
      !verdict?.trim() || /[\r\n]/.test(verdict) || !['no-ryan-signoff', 'hold-for-ryan'].includes(signoff)) {
    throw new Error('Expected a PR number, full reviewed SHA, reviewer, verdict and explicit sign-off status.');
  }
  sha = sha.toLowerCase();
  verdict = verdict.trim().toUpperCase();
  const pull = `repos/${REPO}/pulls/${pr}`;
  const body = `${REVIEWERS.get(reviewer)} (review): ${verdict} at ${sha}${notes.trim() ? `\n\n${notes.trimEnd()}` : ''}`;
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
  const approves = ['MERGE', 'APPROVE'].includes(verdict);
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

  const branch = encodeURIComponent(info.head.ref);
  const runs = api(`repos/${REPO}/actions/workflows/checks.yml/runs?head_sha=${sha}&branch=${branch}&per_page=1`);
  const latest = runs.workflow_runs[0];
  const green = latest?.head_sha === sha && latest.status === 'completed' && latest.conclusion === 'success' &&
    api(`repos/${REPO}/actions/runs/${latest.id}/attempts/${latest.run_attempt}/jobs`, ['--paginate', '--slurp'])
      .some(page => page.jobs.some(job => job.name === 'All checks' && job.head_sha === sha &&
        job.status === 'completed' && job.conclusion === 'success'));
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
  const [pr, sha, reviewer, verdict, signoff, notesFile] = process.argv.slice(2);
  try {
    if (process.argv.length !== 8) throw new Error('Usage: node tools/pc/review_verdict.js PR SHA neon|board|codex "VERDICT" no-ryan-signoff|hold-for-ryan NOTES_FILE');
    console.log(postVerdict({ pr, sha, reviewer, verdict, signoff, notes: readFileSync(notesFile, 'utf8') }));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}

module.exports = { postVerdict };
