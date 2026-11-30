'use strict';
// Issue 1488 (audit GH-06): hold the workflow settings that each fix added, and keep the branch lists of auto_pr.yml
// (opens the pull request) and checks.yml (runs the checks) in step, using GitHub's own filter rules: patterns are read
// in order, the last one that matches decides, '*' stops at '/', '**' does not.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { workflowTexts, runBlock } = require('./workflow_patch_fixture');

const dir = path.join(__dirname, '../../../.github/workflows');
const workflows = workflowTexts();
const read = name => workflows.get(name);
const autoPr = read('auto_pr.yml');
// The PC token cannot change workflows. The Board's candidate can be tested from a scratch copy before rollout.
const checks = process.argv[2] ? fs.readFileSync(process.argv[2], 'utf8').replace(/\r\n/g, '\n') : read('checks.yml');
const duet = workflows.has('main_checks.yml');

// A newly downloaded tool must be checked before it can be extracted or put in main's shared cache.
for (const [tool, command] of [['godot', 'unzip -q '], ['blender', 'tar -xJf ']]) {
  const action = fs.readFileSync(path.join(dir, '../actions/setup-' + tool, 'action.yml'), 'utf8');
  const verification = action.indexOf('sha256sum --check -');
  assert.ok(verification > action.indexOf('curl -fsSL ') && verification < action.indexOf(command), tool + ': verify before extraction');
  assert.ok(action.includes('curl -fsSL '), tool + ': fail on an HTTP error');
  assert.match(action, /[a-f0-9]{64} "[^"]+" \| sha256sum --check -/, tool + ': pin the release digest before extraction');
  const keys = [...action.matchAll(/^\s+key: (\S+)\s*$/gm)].map(m => m[1]);
  assert.equal(keys.length, 2, tool + ': expected restore and save cache keys');
  assert.equal(keys[0], keys[1], tool + ': cache key mismatch');
  assert.match(keys[0], /-verified$/, tool + ': old unverified caches must not be restored');
}

function branchPatterns(text) {
  const block = /^on:\n  push:\n    branches:\n((?:      [^\n]*\n|\s*#[^\n]*\n)*)/m.exec(text);
  assert.ok(block, 'no on.push.branches list');
  return [...block[1].matchAll(/^      - '([^']+)'/gm)].map(m => m[1]);
}
function globRe(glob) {
  const src = glob.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*\*|\*/g, s => (s === '**' ? '.*' : '[^/]*'));
  return new RegExp('^' + src + '$');
}
function triggers(patterns, branch) {
  let on = false;
  for (const p of patterns) {
    const neg = p.startsWith('!');
    if (globRe(neg ? p.slice(1) : p).test(branch)) on = !neg;
  }
  return on;
}

const pr = branchPatterns(autoPr);
const ck = branchPatterns(checks);
// [branch, opens a pull request, runs the checks]
const cases = [
  ['codex/issue-12', true, true],
  ['work/issue-12-openai', true, true],
  ['opus/issue-12', true, true],
  ['opus/issue-12-arm', true, true],
  ['neon/issue-12', true, true],
  ['muse/issue-12', true, true],
  ['muse/look-pass-726', true, true],
  // Scratch and partial branches: no pull request and no checks (the issue 1488 fix).
  ['muse/wip-glass', false, false],
  ['muse/wip-glass/try2', false, false],
  ['codex/issue-12-partial', false, false],
  ['work/issue-12-openai-partial', false, false],
  ['opus/issue-12-partial', false, false],
  ['neon/issue-12-partial', false, false],
  // A nested Muse branch gets checks but no pull request (auto_pr.yml opens PRs for one-level muse/<name> only).
  ['muse/a/b', false, true],
  ['claude/project-thread-x', false, duet],
  ['main', false, false],
];
for (const [branch, wantPr, wantChecks] of cases) {
  assert.equal(triggers(pr, branch), wantPr, `auto_pr.yml on ${branch}`);
  assert.equal(triggers(ck, branch), wantChecks, `checks.yml on ${branch}`);
}
// Any branch that opens a pull request also gets its checks, so no PR sits without a pass or fail mark.
for (const [branch] of cases) if (triggers(pr, branch)) assert.ok(triggers(ck, branch), `PR without checks: ${branch}`);

// checks.yml runs with a read-only token.
assert.match(checks, /^permissions:\n  contents: read\n(?:  pull-requests: read\n)?(?!  \S)/m,
  'checks.yml needs a read-only token, with PR read allowed for exact-head lookup');
// auto_pr.yml has a short job timeout and uses REST only (RULEBOOK 2.5).
assert.match(autoPr, /^    timeout-minutes: 5$/m, 'auto_pr.yml needs timeout-minutes: 5 on its job');
for (const name of workflows.keys()) {
  const text = read(name).split('\n').filter(l => !/^\s*#/.test(l)).join('\n');
  assert.doesNotMatch(text, /\bgh (pr|issue) |graphql/i, `${name} must use gh api REST calls, not gh pr/issue (GraphQL)`);
}
// Standing issues 256 (outside check) and 906 (Artoo's sweep) never close on a merge.
assert.match(autoPr, /^ +STANDING: '256 906'/m);

if (duet) {
  // Before rollout these are the actual files produced by applying the Board patch to a scratch copy.
  assert.match(autoPr, /^  workflow_dispatch:\n    inputs:\n      branch:\n        description: .+\n        required: true\n        type: string$/m);
  assert.match(autoPr, /BRANCH: \$\{\{ github\.event_name == 'workflow_dispatch' && inputs\.branch \|\| github\.ref_name \}\}/);
  assert.match(autoPr, /!cancelled\(\) && !github\.event\.deleted/);
  const stale = read('stale_work.yml');
  assert.match(stale, /workflow_dispatch:/);
  assert.match(stale, /args=\(--github --dispatch\)/);
  assert.match(stale, /^  checks: read\b/m);
  assert.match(stale, /STALE_ISSUE: \$\{\{ vars\.STALE_ISSUE \}\}/);
  const main = read('main_checks.yml');
  assert.match(main, /push:\n    branches: \[main\]\n    paths-ignore:\n      - 'contrib\/opus\/LOOP\.md'\n      - 'contrib\/opus\/FINDINGS\.md'/);
  assert.match(main, /uses: \.\/\.github\/workflows\/checks\.yml/);
  assert.match(checks, /^  workflow_call:/m);
  const logs = read('board_logs.yml');
  assert.match(logs, /push:\n    branches: \[main\]\n    paths:\n      - 'contrib\/opus\/LOOP\.md'\n      - 'contrib\/opus\/FINDINGS\.md'/);
  assert.match(logs, /node contrib\/opus\/tools\/memory_lint_tests\.js\n +node contrib\/opus\/tools\/doc_check_tests\.js/);
  assert.match(checks, /shard: \[1, 2, 3, 4, 5\]/);
  assert.match(checks, /SHARD: \$\{\{ matrix\.shard \}\}\/5/);
  assert.match(checks, /name: All checks\n(?:    #[^\n]+\n)+    if: \$\{\{ !cancelled\(\) && !github\.event\.deleted \}\}/);
  assert.match(checks, /git merge-tree --write-tree HEAD (?:origin\/main|"\$pin")/);
  assert.match(checks, /git rev-list -1 "\$base"\.\.HEAD|git diff --name-only --no-renames -z "\$base"\.\.\.HEAD/);
  assert.match(checks, /^ +seed=(359|360|361)$/m);
  assert.doesNotMatch(checks, /date -u/);
}

if (process.argv[2] || checks.includes('steps.plan.outputs.rules')) {
  assert.match(checks.split('\n  standing-checks:')[0], /uses: actions\/setup-node@v4\n +with:\n +node-version: 22/);
  for (const output of ['rules', 'pc_tools', 'naming']) {
    assert.ok(checks.includes('      ' + output + ': ${{ steps.plan.outputs.' + output + ' }}'));
  }
  assert.match(checks, /godot-parity:\n[^\n]+\n    needs: changes\n    if: needs\.changes\.outputs\.rules == 'true'/);
  assert.match(checks, /rules-safety:\n[^\n]+\n    needs: changes\n    if: \$\{\{ needs\.changes\.outputs\.rules == 'true' &&/);
  assert.match(checks, /PC_TOOLS: \$\{\{ needs\.changes\.outputs\.pc_tools \}\}\n +NAMING: \$\{\{ needs\.changes\.outputs\.naming \}\}\n +run: node contrib\/opus\/tools\/run_all_checks\.js --jobs 4 --ci-plan "\$PC_TOOLS" "\$NAMING"/);
  assert.match(checks, /RULES: \$\{\{ needs\.changes\.outputs\.rules \}\}/);

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'checks-selection-2383-'));
  const fixture = name => path.join(tmp, name).replace(/\\/g, '/');
  try {
    for (const [from, to] of [
      [null, '.github/workflows/checks.yml'],
      [path.join(dir, '../../tools/ci/docs_only.js'), 'tools/ci/docs_only.js'],
      [path.join(dir, '../../tools/ci/pr_checks.js'), 'tools/ci/pr_checks.js'],
      [path.join(__dirname, 'run_all_checks.js'), 'contrib/opus/tools/run_all_checks.js'],
    ]) {
      fs.mkdirSync(path.dirname(fixture(to)), { recursive: true });
      if (from) fs.copyFileSync(from, fixture(to));
      else fs.writeFileSync(fixture(to), checks);
    }
    let bash = 'bash';
    if (process.platform === 'win32') {
      const git = spawnSync('git', ['--exec-path'], { encoding: 'utf8', windowsHide: true });
      assert.ifError(git.error);
      assert.equal(git.status, 0, git.stderr);
      bash = path.resolve(git.stdout.trim(), '../../../bin/bash.exe');
    }
    const pin = 'a'.repeat(40), head = 'b'.repeat(40), tree = 'c'.repeat(40);
    const repo = 'fixture/game', branch = 'codex/issue-2383';
    fs.writeFileSync(fixture('fixture-prs.json'), JSON.stringify([{
      number: 7, state: 'open', base: { ref: 'main', repo: { full_name: repo } },
      head: { ref: branch, sha: head, repo: { full_name: repo } },
    }]));
    const stubs = [
      'git() {',
      '  case "$*" in',
      '    "rev-parse --is-shallow-repository") echo false ;;',
      '    "rev-parse --verify refs/remotes/origin/main") echo "$PIN" ;;',
      '    "merge-tree --write-tree HEAD $PIN") echo "$TREE" ;;',
      '    "diff --name-only --no-renames -z $PIN $TREE") cat "$RUNNER_TEMP/merged-paths.z" ;;',
      '    "diff --name-only --no-renames -z $PIN...HEAD")',
      '      [ "$DIFF_FAIL" != 1 ] && cat "$RUNNER_TEMP/paths.z" ;;',
      '    fetch\\ *) return 0 ;;',
      '    *) echo "unexpected git command $*" >&2; return 29 ;;',
      '  esac',
      '}',
      'gh() { cat "$RUNNER_TEMP/fixture-prs.json"; }',
    ].join('\n');
    const readFixture = f => fs.readFileSync(fixture(f), 'utf8').replace(/\r\n/g, '\n');
    function run(script, extra) {
      for (const f of ['outputs.txt', 'summary.txt']) fs.writeFileSync(fixture(f), '');
      const r = spawnSync(bash, ['--noprofile', '--norc', '-eo', 'pipefail', '-s'], {
        cwd: tmp, input: script, encoding: 'utf8', windowsHide: true, timeout: 20000,
        env: { ...process.env, EVENT: 'push', BASE: '', GITHUB_REF: 'refs/heads/' + branch,
          GITHUB_REF_NAME: branch, GITHUB_REPOSITORY: repo, GITHUB_REPOSITORY_OWNER: 'fixture',
          GITHUB_SHA: head, PIN: pin, TREE: tree, DIFF_FAIL: '0', RUNNER_TEMP: fixture('.'),
          GITHUB_OUTPUT: fixture('outputs.txt'), GITHUB_STEP_SUMMARY: fixture('summary.txt'), ...extra },
      });
      assert.ifError(r.error);
      return r;
    }
    const classify = runBlock(checks, '- name: Docs only, or code too?', 10);
    const plan = runBlock(checks, '- name: Plan rules and standing rows', 10);
    const script = stubs + '\n(\n' + classify + ')\n(\n' + plan + ')\n';
    for (const [label, file, extra, wanted, merged = file] of [
      ['FX', 'godot/fx/fx_weapons.gd', {}, ['true', 'false', 'false', 'true']],
      ['both tables', 'godot/rules/data/tables.json\0godot/campaign/data/campaign_tables.json', {}, ['true', 'true', 'false', 'true']],
      ['former rules path after a move', 'godot/rules/old.gd\0godot/fx/new.gd', {}, ['true', 'true', 'false', 'true']],
      ['main moved an edited path into rules', 'godot/fx/old.gd', {}, ['true', 'true', 'false', 'true'], 'godot/rules/new.gd'],
      ['PC tools', 'tools/pc/runner_common.ps1', {}, ['true', 'false', 'true', 'false']],
      ['workflow', '.github/workflows/checks.yml', {}, ['true', 'true', 'true', 'true']],
      ['docs only', 'docs/a.md', {}, ['false', 'false', 'false', 'false']],
      ['zero ahead', '', {}, ['false', 'false', 'false', 'false']],
      ['main push', '', { GITHUB_REF: 'refs/heads/main' }, ['true', 'true', 'true', 'true']],
      ['main dispatch', '', { GITHUB_REF: 'refs/heads/main', EVENT: 'workflow_dispatch', BASE: 'other' }, ['true', 'true', 'true', 'true']],
      ['scheduled on main', '', { GITHUB_REF: 'refs/heads/main', EVENT: 'schedule' }, ['true', 'true', 'true', 'true']],
      ['manual branch full', 'docs/a.md', { EVENT: 'workflow_dispatch' }, ['true', 'true', 'true', 'true']],
      ['manual PR branch with base', 'godot/fx/fx_weapons.gd', { EVENT: 'workflow_dispatch', BASE: 'main' }, ['true', 'false', 'false', 'true']],
      ['comparison failure', 'docs/a.md', { DIFF_FAIL: '1' }, ['true', 'true', 'true', 'true']],
    ]) {
      fs.rmSync(fixture('selection-paths.z'), { force: true });
      fs.writeFileSync(fixture('paths.z'), file ? file + '\0' : '');
      fs.writeFileSync(fixture('merged-paths.z'), merged ? merged + '\0' : '');
      const r = run(script, extra);
      assert.equal(r.status, 0, label + '\n' + r.stdout + r.stderr);
      const outputs = Object.fromEntries(readFixture('outputs.txt').trimEnd().split('\n').map(line => line.split('=')));
      assert.deepEqual(['godot', 'rules', 'pc_tools', 'naming'].map(key => outputs[key]), wanted, label);
      assert.equal(outputs.pr_head_sha, extra.GITHUB_REF ? '' : head, label);
      const summary = readFixture('summary.txt');
      for (const [job, flag] of [['Godot rules', wanted[1]], ['Rules safety net', wanted[1]],
        ['PC tool test rows', wanted[2]], ['Naming lint', wanted[3]]]) {
        assert.match(summary, new RegExp((flag === 'true' ? 'RUN' : 'SKIP') + ': ' + job + ' \\| .+'), label);
      }
    }

    const gate = runBlock(checks, '- name: Verify PR head and job results', 10);
    const all = Object.fromEntries(['changes', 'standing-checks', 'godot-parity', 'rules-safety', 'godot-game', 'a16-fixture']
      .map(job => [job, { result: 'success' }]));
    const skipped = { result: 'skipped' };
    const rulesSkipped = { 'godot-parity': skipped, 'rules-safety': skipped };
    for (const [label, patch, extra, status, message] of [
      ['FX plan', rulesSkipped, { RULES: 'false' }, 0, /^PASS$/m],
      ['missing rules flag', rulesSkipped, { RULES: '' }, 1, /invalid check plan/],
      ['rules required', rulesSkipped, {}, 1, /unexpectedly skipped: godot-parity, rules-safety/],
      ['failure is not a skip', { ...rulesSkipped, 'rules-safety': { result: 'failure' } }, { RULES: 'false' }, 1, /unexpectedly skipped: rules-safety/],
      ['cancellation is not a skip', { ...rulesSkipped, 'rules-safety': { result: 'cancelled' } }, { RULES: 'false' }, 1, /unexpectedly skipped: rules-safety/],
      ['game still required', { ...rulesSkipped, 'godot-game': skipped }, { RULES: 'false' }, 1, /unexpectedly skipped: godot-game/],
      ['main cannot waive rules', rulesSkipped, { RULES: 'false', GITHUB_REF: 'refs/heads/main', MAIN_SHA: head, PR_HEAD_SHA: '' }, 1, /invalid check plan/],
    ]) {
      const r = run(gate, { RESULTS: JSON.stringify({ ...all, ...patch }), GODOT: 'true', RULES: 'true', MAIN_SHA: pin, PR_HEAD_SHA: head, ...extra });
      assert.equal(r.status, status, label + '\n' + r.stdout + r.stderr);
      assert.match(readFixture('summary.txt'), message, label);
    }
    console.log('PASS: workflow path plan and All checks verdict fixtures');
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

console.log('PASS workflow_config_tests: auto_pr and checks branch lists agree, read-only checks token, REST only, 5 min auto_pr timeout');
