'use strict';
// Issue 1488 (audit GH-06): hold the workflow settings that each fix added, and keep the branch lists of auto_pr.yml
// (opens the pull request) and checks.yml (runs the checks) in step, using GitHub's own filter rules: patterns are read
// in order, the last one that matches decides, '*' stops at '/', '**' does not.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { workflowTexts } = require('./workflow_patch_fixture');

const dir = path.join(__dirname, '../../../.github/workflows');
const workflows = workflowTexts();
const read = name => workflows.get(name);
const autoPr = read('auto_pr.yml');
const checks = read('checks.yml');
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
  assert.match(checks, /git rev-list -1 "\$base"\.\.HEAD/);
  assert.match(checks, /^ +seed=(359|360|361)$/m);
  assert.doesNotMatch(checks, /date -u/);
}

// Issue 2383: the rules jobs run only when a rules input changes, so the input list in tools/ci/select_checks.js must hold
// every file those jobs load or read. Walk every res:// reference from the scripts the jobs start, through each loaded
// file, and fail on any file outside the list. A new Godot script or step in either job must be named there too.
{
  const root = path.join(__dirname, '../../..');
  const sel = require('../../../tools/ci/select_checks.js');
  const jobText = name => {
    const start = checks.indexOf('\n  ' + name + ':\n');
    assert.ok(start >= 0, 'checks.yml has no ' + name + ' job');
    const next = checks.slice(start + 1).search(/\n  [a-z0-9-]+:\n/);
    return next < 0 ? checks.slice(start) : checks.slice(start, start + 1 + next);
  };
  const parity = jobText('godot-parity'), safety = jobText('rules-safety'), game = jobText('godot-game');
  const runners = ['godot/rules/test/run_parity.sh', 'godot/rules/test/node/run_parity.js', 'godot/rules/test/saved/check.js',
    'godot/rules/test/saved/records.js', 'godot/rules/test/saved/diff_vs_main.js', 'godot/rules/test/safety/run_cache_check.sh',
    'godot/rules/test/safety/run_cache_check.js', 'godot/campaign/test/run_campaign_checks.sh',
    'godot/campaign/test/node/saved_campaign.js'];
  for (const job of [parity, safety]) {
    for (const [, line] of job.matchAll(/^ +run: (.+)$/gm)) {
      if (line === '|') continue;
      assert.ok(runners.some(r => line.includes(r.slice('godot/'.length)) || line.includes(r)) || /res:\/\/campaign\/test\/tree_handoff_test\.gd/.test(line),
        'a rules job step runs something select_checks.js does not know: ' + line);
    }
  }
  const started = new Set();
  for (const file of [...runners, '.github/workflows/checks.yml']) {
    const text = file.endsWith('checks.yml') ? parity + safety : fs.readFileSync(path.join(root, file), 'utf8');
    for (const [, script] of text.matchAll(/res:\/\/([A-Za-z0-9_./-]+\.gd)\b/g)) started.add(script);
  }
  for (const script of started) {
    assert.ok(sel.RULES_ENTRY_SCRIPTS.includes(script) || sel.WIDE_READ_CHECKS.includes(script),
      'a rules job starts ' + script + ': add it to RULES_ENTRY_SCRIPTS (and walk its inputs) or WIDE_READ_CHECKS in tools/ci/select_checks.js');
  }
  for (const script of sel.RULES_ENTRY_SCRIPTS) assert.ok(fs.existsSync(path.join(root, 'godot', script)), 'missing entry ' + script);
  const reached = new Set(), queue = sel.RULES_ENTRY_SCRIPTS.map(s => 'godot/' + s);
  while (queue.length) {
    const file = queue.pop();
    if (reached.has(file)) continue;
    reached.add(file);
    if (!/\.(?:gd|tscn|tres)$/.test(file) || !fs.existsSync(path.join(root, file))) continue;
    for (const [, ref] of fs.readFileSync(path.join(root, file), 'utf8').matchAll(/res:\/\/([A-Za-z0-9_./-]+)/g)) queue.push('godot/' + ref);
  }
  const outside = [...reached].filter(f => !sel.covers(sel.RULES_INPUTS, f));
  assert.deepEqual(outside, [], 'rules job inputs missing from RULES_INPUTS in tools/ci/select_checks.js');
  // The two wide read checks run in the campaign checks, and in Godot game shard 1 whenever the rules jobs are skipped.
  const campaign = fs.readFileSync(path.join(root, 'godot/campaign/test/run_campaign_checks.sh'), 'utf8');
  for (const script of sel.WIDE_READ_CHECKS) {
    assert.ok(campaign.includes('res://' + script), 'run_campaign_checks.sh no longer runs ' + script);
    assert.ok(game.includes(path.basename(script, '.gd') + ':'), 'shard 1 does not run ' + script + ' when the rules jobs skip');
  }
  assert.match(game, /name: Campaign read checks \(rules jobs skipped, shard 1\)\n +if: \$\{\{ !cancelled\(\) && steps\.load\.outcome == 'success' && matrix\.shard == 1 && needs\.changes\.outputs\.rules != 'true' \}\}/);
  assert.match(parity, /^    if: needs\.changes\.outputs\.godot == 'true' && needs\.changes\.outputs\.rules == 'true'/m);
  assert.match(safety, /^    if: \$\{\{ needs\.changes\.outputs\.godot == 'true' && needs\.changes\.outputs\.rules == 'true' && /m);
  assert.match(checks, /node tools\/ci\/select_checks\.js --self-test/);
  assert.match(checks, /SKIP_ROWS: \$\{\{ needs\.changes\.outputs\.skip_rows \}\}\n +run: node contrib\/opus\/tools\/run_all_checks\.js --jobs 4 --skip-rows "\$SKIP_ROWS"/);
  assert.match(checks, /const rulesJobs = \["godot-parity", "rules-safety"\];/);
  // Fixtures: what each kind of pull request runs.
  const tools = sel.ROW_GROUPS[0].rows;
  const fixtures = [
    ['fx-only', ['godot/fx/fx_weapons.gd'], false, s => tools.every(r => s.includes(r)) && !s.includes('naming_lint_game')],
    ['tables', ['godot/rules/data/tables.json'], true, s => tools.every(r => s.includes(r))],
    ['tools/pc', ['tools/pc/runner.ps1'], false, s => !tools.some(r => s.includes(r))],
    ['workflow', ['.github/workflows/checks.yml', 'godot/fx/fx.gd'], true, s => s.length === 0],
  ];
  for (const [what, paths, rules, rows] of fixtures) {
    const got = sel.select(paths);
    assert.equal(got.rules, rules, what + ' PR: rules jobs');
    assert.ok(rows(got.skipRows), what + ' PR: skipped rows ' + got.skipRows.join());
  }
}

// Issue 2755 (Artoo on PR 2783): the late-PR gate step runs only when the changes job passed, so a failed planner is
// never taken for a late PR; auto_pr.yml's late-pr job runs the helper.
assert.match(checks, /- name: Require exact PR head\n(?: +#.*\n)* +if: \$\{\{ github\.ref != 'refs\/heads\/main' && needs\.changes\.result == 'success' \}\}/,
  'checks.yml: Require exact PR head must skip on main and when the changes job failed');
assert.match(autoPr, /node tools\/ci\/late_pr_retry\.js "\$REPO" "\$BRANCH" "\$SHA" "\$PR"/, 'auto_pr.yml must call late_pr_retry.js');
console.log('PASS workflow_config_tests: auto_pr and checks branch lists agree, read-only checks token, REST only, 5 min auto_pr timeout, rules job inputs all listed for the PR check selection');
