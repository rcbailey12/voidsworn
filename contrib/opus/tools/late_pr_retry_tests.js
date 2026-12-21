'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const helper = require.resolve('../../../tools/ci/late_pr_retry');
const { recover } = require(helper);
const checks = fs.readFileSync(path.join(__dirname, '../../../.github/workflows/checks.yml'), 'utf8').replace(/\r/g, '');

// The planner requests preparation even on an orphan. Its job must skip in
// that case, or an early return would lose the one allowed retry.
assert.match(checks, /  prepare:\n    name: Prepare source\n    needs: changes\n(?:    #.*\n)*    if: needs\.changes\.outputs\.run_prepare == 'true' && \(github\.ref == 'refs\/heads\/main' \|\| needs\.changes\.outputs\.pr_head_sha == github\.sha\)\n/);

const input = { repo: 'owner/game', branch: 'codex/issue-42', sha: 'a'.repeat(40), prNumber: '42' };
const { repo, branch, sha } = input;
const run = { event: 'push', head_branch: branch, head_sha: sha, head_repository: { full_name: repo },
  id: 123, run_attempt: 1, status: 'in_progress' };
const root = 'repos/' + repo;
const endpoint = root + '/actions/runs/123';

async function test() {
  // Keep the original retry, cancellation, moved-head and race fixtures in Standing.
  execFileSync(process.execPath, [helper, '--self-test'], { stdio: 'inherit' });
  for (const id of ['prepare', 'godot-prepare', 'standing-checks', 'godot-game', 'godot-parity', 'rules-safety', 'a16-fixture']) {
    const name = checks.split('\n  ' + id + ':\n    name: ')[1].split('\n')[0].replace(/\$\{\{[^}]+\}\}/g, '1');
    for (const state of [{ status: 'in_progress' }, { status: 'completed', conclusion: 'success' },
      { status: 'completed', conclusion: 'failure' }]) {
      const api = (url, method) => {
        assert.equal(method, undefined);
        if (url.startsWith(root + '/actions/workflows/checks.yml/runs?')) return { workflow_runs: [run] };
        assert.equal(url, endpoint + '/attempts/1/jobs?per_page=100');
        return { jobs: [{ name, ...state }] };
      };
      assert.match(await recover(input, api, () => assert.fail('unexpected wait for ' + name), 1), /No late PR/);
    }
  }

  // Until the gate reports failure, neither a queued job nor skipped
  // dependencies nor the verdict job itself proves that the PR was seen.
  let waits = 0;
  const posts = [];
  const api = (url, method) => {
    if (method === 'POST') return posts.push(url);
    if (url.startsWith(root + '/actions/workflows/checks.yml/runs?')) return { workflow_runs: [run] };
    if (url === endpoint + '/attempts/1/jobs?per_page=100') return { jobs: [
      { name: 'What changed (picks the checks this push needs)', status: 'completed', conclusion: 'success' },
      { name: 'Prepare source', status: waits ? 'completed' : 'queued', conclusion: waits ? 'skipped' : null },
      { name: 'Prepare Godot', status: 'completed', conclusion: 'skipped' },
      { name: 'All checks', status: run.status, steps: [{ name: 'Require exact PR head', conclusion: run.conclusion }] },
    ] };
    if (url === root + '/pulls/42') return { state: 'open', base: { repo: run.head_repository, ref: 'main' },
      head: { repo: run.head_repository, ref: branch, sha } };
    if (url === root + '/git/ref/heads/' + branch) return { object: { sha } };
    if (url === endpoint) return run;
    assert.fail(url);
  };
  const result = await recover(input, api, () => {
    if (++waits === 2) Object.assign(run, { status: 'completed', conclusion: 'failure' });
  }, 3);
  assert.match(result, /Queued retry/);
  assert.deepEqual(posts, [endpoint + '/rerun']);
  assert.equal(waits, 2);
  console.log('PASS late-pr exits on verified jobs and retries an orphan once');
}

test().catch(error => { console.error(error); process.exitCode = 1; });
