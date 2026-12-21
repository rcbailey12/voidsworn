'use strict';

// Run from main in auto_pr.yml, only after it has opened a PR. Retry an
// existing push run on the same SHA, not a fresh workflow on a moving ref.
const { execFileSync } = require('node:child_process');
const { setTimeout: delay } = require('node:timers/promises');
const missingHeadStep = 'Require exact PR head';

// Only these jobs depend on the exact-head condition on Prepare source.
// All checks also runs on orphans, and skipped jobs appear as completed.
function startedAfterHeadCheck(job) {
  if (job.status !== 'in_progress' &&
      !(job.status === 'completed' && ['success', 'failure'].includes(job.conclusion))) return false;
  return job.name === 'Prepare source' || job.name === 'Prepare Godot' ||
    /^(Standing checks|Godot game checks|Godot rules|Rules safety net|A16 death seam) \(/.test(job.name);
}

async function recover({ repo, branch, sha, prNumber }, api, wait, attempts = 72) {
  const root = 'repos/' + repo;
  const runs = root + '/actions/workflows/checks.yml/runs?' +
    new URLSearchParams({ branch, event: 'push', head_sha: sha });

  for (let i = 0; i < attempts; i++) {
    if (i) await wait();
    const { workflow_runs: candidates } = api(runs);
    const matches = candidates.filter(run => run.event === 'push' && run.head_branch === branch &&
      run.head_sha === sha && run.head_repository?.full_name === repo);
    if (matches.length > 1) throw new Error('More than one push checks run for this exact head');
    const run = matches[0];
    if (!run) continue;
    if (run.run_attempt !== 1) return 'Checks already retried';
    if (run.status === 'completed' && run.conclusion === 'cancelled') return 'Push checks were cancelled';
    if (run.status !== 'in_progress' && run.status !== 'completed') continue;

    const endpoint = root + '/actions/runs/' + run.id;
    const { jobs } = api(endpoint + '/attempts/1/jobs?per_page=100');
    const step = jobs.flatMap(job => job.steps || []).find(step => step.name === missingHeadStep);
    if (step?.conclusion === 'success' || step?.conclusion === 'skipped') return 'No late PR retry needed';
    if (!step?.conclusion && jobs.some(startedAfterHeadCheck)) return 'No late PR retry needed';
    if (run.status !== 'completed') continue;
    if (run.conclusion !== 'failure' || step?.conclusion !== 'failure') return 'No missing PR failure to retry';

    const pr = api(root + '/pulls/' + prNumber);
    if (pr.state !== 'open' || pr.base?.ref !== 'main' || pr.base?.repo?.full_name !== repo ||
        pr.head?.repo?.full_name !== repo || pr.head?.ref !== branch || pr.head?.sha !== sha) {
      return 'The opened PR is no longer at this head';
    }
    const ref = api(root + '/git/ref/heads/' + branch.split('/').map(encodeURIComponent).join('/'));
    if (ref.object?.sha !== sha) return 'A newer push superseded this PR head';
    // Check again in case a manual rerun started while we verified the PR.
    const latest = api(endpoint);
    if (latest.run_attempt !== 1 || latest.status !== 'completed') return 'Checks already retried';
    api(endpoint + '/rerun', 'POST');
    return 'Queued retry of push checks run ' + run.id + ' for ' + sha;
  }
  throw new Error('Timed out waiting for push checks for ' + sha);
}

async function selfTest() {
  const assert = require('node:assert/strict');
  const input = { repo: 'owner/game', branch: 'codex/issue-42', sha: 'a'.repeat(40), prNumber: '42' };
  const { repo, branch, sha } = input;
  const run = { id: 123, event: 'push', head_branch: branch, head_sha: sha, head_repository: { full_name: repo },
    run_attempt: 1, status: 'completed', conclusion: 'failure' };
  const pr = { state: 'open', base: { ref: 'main', repo: { full_name: repo } },
    head: { ref: branch, repo: { full_name: repo }, sha } };
  const root = 'repos/' + repo;
  const endpoint = root + '/actions/runs/123';
  const cases = [
    ['late PR', { pending: true }, 1, /^Queued retry/, 2],
    ['PR visible within the push wait', { gate: 'success' }, 0, /No late PR/],
    ['other CI failure', { gate: 'skipped' }, 0, /No late PR/],
    ['failure before the gate', { gate: null }, 0, /No missing PR/],
    ['cancelled run', { run: { conclusion: 'cancelled' } }, 0, /cancelled/],
    ['already retried', { run: { run_attempt: 2 } }, 0, /already retried/],
    ['manual retry while checking PR', { latest: { run_attempt: 2 } }, 0, /already retried/],
    ['closed PR', { pr: { state: 'closed' } }, 0, /no longer at this head/],
    ['PR head moved', { pr: { head: { ...pr.head, sha: 'b'.repeat(40) } } }, 0, /no longer at this head/],
    ['ref moved before PR refreshed', { head: 'b'.repeat(40) }, 0, /newer push/],
    ['unrelated push or manual dispatch', { wrongRuns: true }, 0, /Timed out/, 2],
  ];
  for (const [name, opts, posts, result, waits = 0] of cases) {
    let waited = 0;
    const writes = [];
    const api = (path, method) => {
      if (method === 'POST') { writes.push(path); return; }
      if (path.startsWith(root + '/actions/workflows/checks.yml/runs?')) {
        assert.deepEqual(Object.fromEntries(new URLSearchParams(path.split('?')[1])), { branch, event: 'push', head_sha: sha });
        return { workflow_runs: opts.wrongRuns ? [{ ...run, head_sha: 'b'.repeat(40) },
          { ...run, head_repository: { full_name: 'fork/game' } }, { ...run, event: 'workflow_dispatch' }] :
          opts.pending && waited === 0 ? [] :
            [{ ...run, ...opts.run, ...(opts.pending && waited === 1 ? { status: 'in_progress' } : {}) }] };
      }
      if (path === endpoint + '/attempts/1/jobs?per_page=100') {
        const gate = opts.gate === undefined ? 'failure' : opts.gate;
        return { jobs: [{ steps: gate ? [{ name: missingHeadStep, conclusion: gate }] : [] }] };
      }
      if (path === root + '/pulls/42') return { ...pr, ...opts.pr };
      if (path === root + '/git/ref/heads/' + branch) return { object: { sha: opts.head || sha } };
      if (path === endpoint) return { ...run, ...opts.latest };
      assert.fail('Unexpected endpoint ' + path);
    };
    const call = recover(input, api, () => { waited++; }, 3);
    if (opts.wrongRuns) await assert.rejects(call, result, name);
    else assert.match(await call, result, name);
    assert.deepEqual(writes, posts ? [endpoint + '/rerun'] : [], name);
    assert.equal(waited, waits, name);
    console.log('PASS: ' + name);
  }
}

module.exports = { recover };

if (require.main === module) {
  const [repo, branch, sha, prNumber] = process.argv.slice(2);
  const api = (path, method = 'GET') => {
    const reply = execFileSync('gh', ['api', '--method', method, path], {
      encoding: 'utf8', timeout: 20000, stdio: ['ignore', 'pipe', 'inherit']
    });
    return method === 'GET' ? JSON.parse(reply) : undefined;
  };
  const main = async () => {
    if (repo === '--self-test' && !branch) return selfTest();
    if (!/^[\w.-]+\/[\w.-]+$/.test(repo) || !branch || !/^[0-9a-f]{40}$/.test(sha) ||
        !/^[1-9][0-9]*$/.test(prNumber)) {
      throw new Error('Usage: node late_pr_retry.js <repo> <branch> <sha> <pr-number>');
    }
    // Keep room for a delayed start or a late PR failure on a busy day.
    const attempts = Number(process.env.LATE_PR_ATTEMPTS) || 72;
    console.log(await recover({ repo, branch, sha, prNumber }, api, () => delay(10000), attempts));
  };
  main().catch(error => { console.error('FAIL: ' + error.message); process.exitCode = 1; });
}
