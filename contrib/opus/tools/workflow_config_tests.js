'use strict';
// Hold the workflow settings from earlier fixes and prove both workflow entry points use the same branch plan.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { prepareTexts } = require('./workflow_patch_fixture');
const { JOBS, makePlan, routes } = require('../../../tools/ci/plan');

const dir = path.join(__dirname, '../../../.github/workflows');
const workflows = prepareTexts();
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

// GitHub requires static push filters. Both workflows use the same broad envelope, and the
// runtime table owns all policy. The auto-PR writer only starts after its read-only route job.
// Issue 3050: checks.yml also leaves out claude/ pushes; claude_pr_checks.yml starts it for a claude/ PR's head instead.
assert.match(autoPr, /^on:\n  push:\n    branches-ignore: \[main\]/m, 'auto_pr push envelope');
assert.match(checks, /^on:\n  push:\n(?:    #.*\n)*    branches-ignore: \[main(?:, 'claude\/\*\*')?\]/m, 'checks push envelope');
assert.match(autoPr, /run: node trusted-main\/tools\/ci\/plan\.js --auto-pr "\$BRANCH"\n  open-pr:\n    needs: route\n    if: needs\.route\.outputs\.open_pr == 'true'/);
const routeJob = autoPr.split('\n  open-pr:')[0];
assert.doesNotMatch(routeJob, /: write\b/, 'routing must stay read-only');
assert.match(routeJob, /ref: refs\/heads\/main\n +path: trusted-main/);
assert.match(autoPr, /persist-credentials: false/);
// [branch, opens a pull request, runs the checks]
const cases = [
  ['codex/issue-12', true, true],
  ['work/issue-12-openai', true, true],
  ['opus/issue-12', true, true],
  ['opus/issue-12-arm', true, true],
  ['neon/issue-12', true, true],
  ['neon/issue-6-9a-sweep', true, true], // Issue-less, but it still gets a PR and checks.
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
  ['claude/topic/arm', false, true],
  ['muse/fx-partial', false, true],
  ['topic/a', false, false],
  ['main', false, false],
];
for (const [branch, wantPr, wantChecks] of cases) {
  assert.deepEqual(routes(branch), { auto_pr: wantPr, checks: wantChecks }, branch);
  assert.ok(!wantPr || wantChecks, 'A PR must get its checks: ' + branch);
}

// Issue #3308: the PC runner cannot edit workflows. Test the Board's exact
// replacement while the old parser is installed, then read the live pattern.
const oldIssueParse = "if printf '%s' \"$BRANCH\" | grep -qE 'issue-[0-9]+'; then";
const boardIssueRule = '^[^/]+/issue-([0-9]+)(-([A-Za-z][^/]*))?$';
const bashIssueRule = /if \[\[ \$BRANCH =~ (\^\S+) \]\]; then/.exec(autoPr)?.[1];
if (!bashIssueRule) assert.ok(autoPr.includes(oldIssueParse), 'Unexpected auto_pr issue parser');
const issueBranch = new RegExp(bashIssueRule || boardIssueRule);
for (const [branch, issue, arm] of [
  ['neon/issue-6-9a-sweep', '', ''],
  ['neon/issue-6', '6', ''],
  ['neon/issue-3303-look-2', '3303', 'look-2'],
  ['work/issue-12-openai', '12', 'openai'],
  ['muse/look-issue-12', '', ''],
  ['muse/look-pass-726', '', ''],
]) {
  const match = issueBranch.exec(branch);
  assert.deepEqual([match?.[1] || '', match?.[3] || ''], [issue, arm], branch);
}
if (bashIssueRule) {
  assert.ok(autoPr.includes('n="${BASH_REMATCH[1]}"'));
  assert.ok(autoPr.includes('arm="${BASH_REMATCH[3]}"'));
}

// checks.yml runs with a read-only token.
assert.match(checks, /^permissions:\n  actions: read\n  contents: read\n  pull-requests: read\n(?!  \S)/m,
  'checks.yml needs a read-only token, with PR read for exact-head lookup and Actions read for the last green main run');
// auto_pr.yml has a short job timeout and uses REST only (RULEBOOK 2.5).
assert.match(autoPr, /^    timeout-minutes: 5$/m, 'auto_pr.yml needs timeout-minutes: 5 on its job');
for (const name of workflows.keys()) {
  const text = read(name).split('\n').filter(l => !/^\s*#/.test(l)).join('\n');
  assert.doesNotMatch(text, /\bgh (pr|issue) |graphql/i, `${name} must use gh api REST calls, not gh pr/issue (GraphQL)`);
}
// GitHub Actions rejects the `runner` context inside top-level or job-level `env:` blocks (issue 4360, run 51389124665).
for (const name of workflows.keys()) {
  const lines = read(name).split('\n');
  let envIndent = -1;
  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i];
    if (/^\s*(?:#.*)?$/.test(raw)) continue;
    const indent = raw.match(/^ */)[0].length;
    if (envIndent >= 0 && indent <= envIndent) envIndent = -1;
    if ((indent === 0 || indent === 4) && /^ {0,4}env:\s*(?:#.*)?$/.test(raw)) {
      envIndent = indent;
      continue;
    }
    if (envIndent >= 0) {
      assert.doesNotMatch(raw, /\$\{\{[^}]*\brunner\./,
        `${name}:${i + 1} must not use runner.* inside top-level or job-level env: (set via $GITHUB_ENV in a step)`);
    }
  }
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
  assert.match(stale, /STALE_ISSUE: \$\{\{ vars\.STALE_ISSUE \|\| '3222' \}\}/);
  assert.match(stale, /cron: '17 \* \* \* \*'/);  // hourly (Ryan, Dec 7 2026)
  assert.match(stale, /contrib\/opus\/tools\/waiting_work\.js/);
  const main = read('main_checks.yml');
  assert.match(main, /push:\n    branches: \[main\]\n    paths-ignore:\n      - 'contrib\/opus\/LOOP\.md'\n      - 'contrib\/opus\/FINDINGS\.md'/);
  assert.match(main, /uses: \.\/\.github\/workflows\/checks\.yml/);
  assert.match(checks, /^  workflow_call:/m);
  const logs = read('board_logs.yml');
  assert.match(logs, /push:\n    branches: \[main\]\n    paths:\n      - 'contrib\/opus\/LOOP\.md'\n      - 'contrib\/opus\/FINDINGS\.md'/);
  assert.match(logs, /node contrib\/opus\/tools\/memory_lint_tests\.js\n +node contrib\/opus\/tools\/doc_check_tests\.js/);
  // Issue 4620: main checks starts no run for a push of only these files, so board logs must start for each of them.
  const pushPaths = (text, key) => [...text.split('\n    ' + key + ':\n')[1].split(/\n {0,4}\S/)[0].matchAll(/^ {6}- '(.+)'$/gm)].map(m => m[1]);
  const ignored = pushPaths(main, 'paths-ignore'), logged = pushPaths(logs, 'paths');
  assert.ok(ignored.includes('HANDOFF.md') && ignored.length >= 5, 'read the paths main checks ignores: ' + ignored);
  assert.deepEqual(ignored.filter(p => !logged.includes(p)), [], 'a push of only these paths would start no workflow');
  // GitHub keeps one waiting run in each group and drops the older one, so a merge push must not share a sweep's group.
  const group = /^concurrency:\n(?: +#.*\n)*  group: main-checks-\$\{\{ ([\w.=&|' ]+) \}\}\n  cancel-in-progress: false\b/m.exec(main);
  assert.ok(group, 'main_checks.yml: read the concurrency group');
  // These operators mean the same in a GitHub expression and in JavaScript.
  const groupOf = event => new Function('github', 'return ' + group[1])({ event_name: event });
  assert.deepEqual(['push', 'schedule', 'workflow_dispatch'].map(groupOf), ['push', 'nightly', 'manual'], 'main checks groups');
  // An open version would let a new Pillow or numpy release turn every branch red on the same day.
  const requirements = fs.readFileSync(path.join(dir, '../../tools/ci/requirements.txt'), 'utf8').trim().split(/\r?\n/);
  assert.deepEqual(requirements.map(line => line.split('==')[0]), ['Pillow', 'numpy']);
  for (const line of requirements) assert.match(line, /^\w+==\d+\.\d+\.\d+$/, 'tools/ci/requirements.txt must pin an exact version');
  const seconds = require('../../../tools/ci/standing_seconds.json');
  for (const row of ['godot_registry_tests', 'pr_preflight_tests', 'rebase_equiv_tests']) assert.ok(seconds[row] > 1, row + ' needs its measured time');
  assert.ok(checks.includes('shard: $' + '{{ fromJSON(needs.changes.outputs.game_shards) }}'));
  const gameJob = checks.split('\n  godot-game:\n')[1].split('\n  a16-fixture:')[0];
  assert.match(gameJob, /ref: \$\{\{ needs\.changes\.outputs\.main_sha \}\}\n +path: trusted-main/);
  assert.match(gameJob, /node trusted-main\/tools\/ci\/plan\.js --game/);
  assert.match(checks, /name: All checks\n +if: [^\n]+needs\.changes\.outputs\.eligible/);
  assert.match(checks, /name: Require exact PR head\n(?: +#.*\n)* +if: [^\n]+github\.ref != 'refs\/heads\/main' && needs\.changes\.result == 'success'/);
  assert.match(autoPr, /node tools\/ci\/late_pr_retry\.js "\$REPO" "\$BRANCH" "\$SHA" "\$PR"/);
  const verdictJob = checks.split('\n  all-checks:\n')[1];
  assert.match(verdictJob, /name: Require a check plan\n +if: [^\n]+needs\.changes\.outputs\.main_sha == ''/);
  assert.match(verdictJob, /ref: \$\{\{ needs\.changes\.outputs\.main_sha \}\}\n +path: trusted-main/);
  assert.match(verdictJob, /run: node trusted-main\/tools\/ci\/plan\.js --verify/);
  assert.equal((verdictJob.match(/uses: actions\/checkout@v4/g) || []).length, 1, 'the verdict job never checks out the candidate');
  assert.equal(checks.match(/fleet_list\.js --check-page/g).length, 1);
  assert.match(checks, /cache: pip\n +cache-dependency-path: tools\/ci\/requirements\.txt/);
  const planJob = checks.split('\n  changes:\n')[1].split('\n  prepare:')[0];
  assert.match(planJob, /ref: \$\{\{ github\.ref == 'refs\/heads\/main' && github\.sha \|\| 'refs\/heads\/main' \}\}\n +path: trusted-main/);
  assert.match(planJob, /ref: \$\{\{ github\.sha \}\}\n +path: candidate/);
  assert.match(planJob, /id: plan\n +working-directory: candidate/);
  assert.deepEqual([...planJob.matchAll(/\brun: (.+)$/gm)].map(([, x]) => x), ['node ../trusted-main/tools/ci/plan.js']);
  for (const key of Object.keys(makePlan({ prepare: true }).outputs)) {
    assert.ok(planJob.includes(key + ': $' + '{{ steps.plan.outputs.' + key + ' }}'), 'missing plan output ' + key);
  }
  const prepare = checks.split('\n  prepare:\n')[1].split('\n  godot-prepare:')[0];
  const engine = checks.split('\n  godot-prepare:\n')[1].split('\n  standing-checks:')[0];
  const standing = checks.split('\n  standing-checks:\n')[1].split('\n  godot-parity:')[0];
  assert.match(checks, /^  CI_PREPARE: '1'$/m);
  assert.match(prepare, /if: needs\.changes\.outputs\.run_prepare == 'true'/);
  assert.match(prepare, /run: sh trusted-main\/tools\/ci\/prepare_tree\.sh/);
  assert.equal((prepare.match(/persist-credentials: false/g) || []).length, 2);
  assert.match(prepare, /name: ci-merge-objects/);
  assert.match(prepare, /name: ci-prepared-source/);
  const source = prepare.match(/sparse-checkout-cone-mode: false\n +sparse-checkout: \|\n((?: {12}\S.*\n)+)/);
  assert.ok(source, 'Prepare source must use non-cone patterns');
  assert.deepEqual(source[1].trim().split(/\n +/), [
    '/*', '!/docs/shots/', '!/docs/ship_pipeline/build_sheets/*/*',
    '/docs/ship_pipeline/build_sheets/*/checks.json', '!/contrib/muse/design/', '!/hulls_hi/', '!/rocks_hi/',
    ...['png', 'jpg', 'jpeg', 'webp', 'mp4', 'gif', 'blend'].map(ext => '!/contrib/**/*.' + ext),
    '/contrib/codex/picket_astra_1122/export/**', '/contrib/opus/enginetest/**', '/contrib/opus/sound/**',
  ], 'live files must match after the media exclusions');
  assert.doesNotMatch(prepare, /setup-godot|prepare_godot/);
  // buildChecks() discovers the required baseline in this pinned checkout.
  assert.match(prepare, /ref: \$\{\{ needs\.changes\.outputs\.main_sha \}\}\n +path: trusted-main\n +filter: blob:none\n +sparse-checkout: \|\n +tools\/ci\n +contrib\/opus\/tools\n/);
  assert.match(prepare, /require\('\.\/trusted-main\/contrib\/opus\/tools\/run_all_checks'\)/);
  // A16 can run without game shards. The engine job uses the shared consumer flag.
  assert.match(engine, /needs: \[changes, prepare\]\n +if: needs\.changes\.outputs\.run_godot_prepare == 'true' && needs\.prepare\.result == 'success'/);
  assert.match(engine, /name: ci-prepared-source/);
  assert.match(engine, /git checkout-index --all --index/);
  assert.match(engine, /test "\$\(git rev-parse 'HEAD\^\{tree\}'\)" = "\$MERGED_TREE"/);
  for (const step of ['Get Godot once', 'Hash the import inputs of the merged tree', 'Check cold import control mode',
    'Restore import cache (exact or importer-compatible prefix)', 'Check whether exact import cache already exists (cold control)',
    "Import the game's assets once", 'Load every Godot script and scene once', 'Pack the validated import and engine']) {
    assert.ok(engine.includes(`- name: ${step}\n`), step);
  }
  assert.match(engine, /run: sh tools\/ci\/prepare_godot\.sh key --github-output/);
  assert.match(engine, /restore-keys: \|\n +\$\{\{ steps\.asset-key\.outputs\.prefix \}\}/);
  assert.match(engine, /lookup-only: true/);
  assert.match(engine, /CACHE_MATCHED_KEY: \$\{\{ steps\.assets\.outputs\.cache-matched-key \}\}/);
  assert.match(engine, /COLD_IMPORT_CONTROL:/);
  assert.match(engine, /Save a validated import cache on main or on the branch\n +if: steps\.assets\.outputs\.cache-hit != 'true' && steps\.assets-lookup\.outputs\.cache-hit != 'true'/);
  assert.match(engine, /uses: actions\/upload-artifact@v4\n +with:\n +name: ci-prepared-godot/);
  assert.doesNotMatch(engine, /outputs\.run_game\b/);
  assert.match(gameJob, /GODOT_SHARD_JOBS: 3/);
  // Every download-artifact step in checks.yml must have a bounded timeout-minutes (issue 4360).
  const dlSteps = [...checks.matchAll(/uses: actions\/download-artifact@v4/g)];
  assert.ok(dlSteps.length >= 12, 'expected primary and retry download-artifact steps');
  for (const m of dlSteps) {
    const before = checks.slice(Math.max(0, m.index - 220), m.index);
    assert.match(before, /timeout-minutes: [1-5]\n/, 'every download-artifact step must set a bounded timeout-minutes');
  }
  // cache_warm.yml warms the exact same prepare_godot.sh key namespace that checks.yml reads.
  const cacheWarm = read('cache_warm.yml');
  assert.match(cacheWarm, /echo "XDG_DATA_HOME=\$RUNNER_TEMP\/ci-godot-user" >> "\$GITHUB_ENV"/);
  assert.match(cacheWarm, /run: sh tools\/ci\/prepare_godot\.sh key --github-output/);
  assert.match(cacheWarm, /run: sh tools\/ci\/prepare_godot\.sh import "\$CACHE_HIT" "\$CACHE_MATCHED_KEY"/);
  assert.match(cacheWarm, /run: sh tools\/ci\/prepare_godot\.sh load/);
  assert.match(cacheWarm, /sh tools\/ci\/prepare_godot\.sh pack/);
  assert.doesNotMatch(cacheWarm, /uses: \.\/\.github\/actions\/godot-import/);
  assert.match(standing, /needs: \[changes, prepare\]/);
  assert.match(standing, /fail-fast: false\n +matrix:\n +shard: \[1, 2, 3, 4\]/);
  assert.ok(standing.includes('name: Standing checks (rules, text, saves, ${{ matrix.shard }} of 4)'));
  for (const i of [1, 2, 3, 4]) {
    assert.ok(standing.includes('suite' + i + ': ${{ steps.standing.outputs.suite' + i + ' }}'));
  }
  assert.equal(standing.match(/if: matrix.shard == 1/g).length, 2);
  assert.match(standing, /!cancelled\(\) && steps.prepared.outcome == 'success'/);
  assert.equal((checks.match(/uses: \.\/\.github\/actions\/setup-godot/g) || []).length, 1);
  assert.equal((checks.match(/run: sh tools\/ci\/prepare_godot\.sh import/g) || []).length, 1);
  assert.doesNotMatch(checks, /uses: \.\/\.github\/actions\/(?:merge-main|godot-import)/);
  assert.ok(verdictJob.includes('needs: [changes, prepare, godot-prepare, ' + Object.keys(JOBS).join(', ') + ']'));
  for (const job of Object.keys(JOBS)) {
    const jobConfig = checks.split('\n  ' + job + ':\n')[1].split(/\n  [a-z-]+:\n/)[0];
    assert.match(jobConfig, /&& needs\.prepare\.result == 'success'/);
    assert.match(jobConfig, /test "\$\(git rev-parse 'HEAD\^\{tree\}'\)" = "\$MERGED_TREE"/);
    assert.match(jobConfig, /tar -xf "\$RUNNER_TEMP\/ci-source\.tar"/);
    assert.match(jobConfig, /git checkout-index --all --index/);
    if (job !== 'standing-checks') {
      assert.match(jobConfig, /needs: \[changes, prepare, godot-prepare\]/);
      assert.match(jobConfig, /&& needs\.godot-prepare\.result == 'success'/);
      assert.match(jobConfig, /test "\$\(cat "\$RUNNER_TEMP\/ci-godot-tree"\)" = "\$MERGED_TREE"/);
      assert.match(jobConfig, /tar -xf "\$RUNNER_TEMP\/ci-import\.tar"/);
    }
  }
  for (const [job, key] of Object.entries(JOBS)) {
    const config = checks.split('\n  ' + job + ':\n')[1];
    assert.ok(config.split(/^  [a-z-]+:/m)[0].includes("if: needs.changes.outputs." + key + " == 'true'"), 'wrong job toggle ' + job);
  }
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
    'godot/rules/test/safety/run_cache_check.js', 'tools/ci/campaign_checks.sh', 'godot/campaign/test/run_campaign_checks.sh',
    'godot/campaign/test/node/saved_campaign.js'];
  for (const job of [parity, safety]) {
    for (const [, line] of job.matchAll(/^ +run: (.+)$/gm)) {
      if (line === '|') continue;
      assert.ok(runners.some(r => line.includes(r) || (r.startsWith('godot/') && line.includes(r.slice('godot/'.length)))) || /res:\/\/campaign\/test\/tree_handoff_test\.gd/.test(line),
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
  // The runners' own Node helpers are inputs too (issue 4620). The loop also visits the files it adds on the way.
  const helpers = new Set(runners.filter(file => file.endsWith('.js')));
  for (const file of helpers) {
    for (const [, ref] of fs.readFileSync(path.join(root, file), 'utf8').matchAll(/\brequire\(\s*['"](\.[^'"]+)['"]\s*\)/g)) {
      helpers.add(path.relative(root, require.resolve(path.resolve(root, path.dirname(file), ref))).replace(/\\/g, '/'));
    }
  }
  assert.ok(helpers.has('tools/pc/godot_check_profile.js'), 'saved_campaign.js requires the PC profile helper');
  assert.deepEqual([...helpers].filter(f => !sel.covers([...sel.RULES_INPUTS, ...sel.RUN_EVERYTHING], f)), [],
    'Node helpers of the rules jobs missing from RULES_INPUTS in tools/ci/select_checks.js');
  // The campaign runner and the fallback wrapper run the same reads. The planner chooses the core shard.
  const campaign = fs.readFileSync(path.join(root, 'godot/campaign/test/run_campaign_checks.sh'), 'utf8');
  const wrapper = fs.readFileSync(path.join(root, 'tools/ci/campaign_checks.sh'), 'utf8');
  for (const script of sel.WIDE_READ_CHECKS) {
    assert.ok(campaign.includes('res://' + script), 'run_campaign_checks.sh no longer runs ' + script);
    assert.ok(wrapper.includes(path.basename(script, '.gd') + ':'), 'CI fallback no longer runs ' + script);
  }
  assert.match(parity, /run: sh tools\/ci\/campaign_checks\.sh tree/);
  assert.match(game, /needs\.changes\.outputs\.run_campaign_reads == 'true' && matrix\.shard == fromJSON\(needs\.changes\.outputs\.game_core_shard\)/);
  assert.match(game, /run: sh tools\/ci\/campaign_checks\.sh reads/);
  assert.match(checks, /CI_PLAN_MAIN: \$\{\{ needs\.changes\.outputs\.main_sha \}\}\n +SKIP_ROWS: \$\{\{ needs\.changes\.outputs\.skip_rows \}\}\n +run: node contrib\/opus\/tools\/run_all_checks\.js --jobs 4 --skip-rows "\$SKIP_ROWS" --standing-shard "\$\{\{ matrix.shard \}\}"/);
  // Fixtures: what each kind of pull request runs.
  const tools = sel.ROW_GROUPS[0].rows;
  const fixtures = [
    ['fx-only', ['godot/fx/fx_weapons.gd'], false, s => tools.every(r => s.includes(r)) && !s.includes('naming_lint_game')],
    ['tables', ['godot/rules/data/tables.json'], true, s => tools.every(r => s.includes(r))],
    ['tools/pc', ['tools/pc/runner.ps1'], false, s => !tools.some(r => s.includes(r))],
    ['workflow', ['.github/workflows/checks.yml', 'godot/fx/fx.gd'], true, s => s.length === 0],
    ['rename map', ['contrib/opus/compute/rename_map_final.md'], false, s => !s.includes('naming_lint_game')],
  ];
  for (const [what, paths, rules, rows] of fixtures) {
    const got = sel.select(paths);
    assert.equal(got.rules, rules, what + ' PR: rules jobs');
    assert.ok(rows(got.skipRows), what + ' PR: skipped rows ' + got.skipRows.join());
  }
  const { buildChecks, selectionSkips } = require('./run_all_checks');
  const rows = buildChecks();
  const selectable = sel.ROW_GROUPS.flatMap(g => g.rows);
  for (const row of selectable) assert.ok(rows.some(r => r.name === row && !r.gate), row);
  assert.equal(selectionSkips(rows, selectable.join()).size, selectable.length);
}

// Issue 2755 (Artoo on PR 2783): the late-PR gate step runs only when the changes job passed, so a failed planner is
// never taken for a late PR; auto_pr.yml's late-pr job runs the helper.
assert.match(checks, /- name: Require exact PR head\n(?: +#.*\n)* +if: \$\{\{ github\.ref != 'refs\/heads\/main' && needs\.changes\.result == 'success' \}\}/,
  'checks.yml: Require exact PR head must skip on main and when the changes job failed');
assert.match(autoPr, /node tools\/ci\/late_pr_retry\.js "\$REPO" "\$BRANCH" "\$SHA" "\$PR"/, 'auto_pr.yml must call late_pr_retry.js');
// Issue 3512: auto_pr checks out tools/ci from main, uses the shared pr_dedup.js helper via paginated REST calls
// before opening a duplicate PR, and posts one notice comment per branch+SHA on the existing canonical PR.
const openPrJob = autoPr.split('\n  open-pr:\n')[1].split('\n  late-pr:\n')[0];
assert.match(openPrJob, /ref: refs\/heads\/main\n +path: trusted-main\n +filter: blob:none\n +sparse-checkout: tools\/ci\n +persist-credentials: false/,
  'auto_pr.yml open-pr must check out trusted-main tools/ci with persist-credentials: false');
assert.match(openPrJob, /node trusted-main\/tools\/ci\/pr_dedup\.js --should-check "\$BRANCH"/);
assert.match(openPrJob, /gh api --paginate --slurp "repos\/\$REPO\/pulls\?state=open&per_page=100"/,
  'auto_pr.yml must check paginated open PRs via REST before opening a duplicate PR');
assert.match(openPrJob, /node trusted-main\/tools\/ci\/pr_dedup\.js --find-open "\$REPO" "\$BRANCH"/);
assert.match(openPrJob, /gh api --paginate --slurp "repos\/\$REPO\/issues\/\$existing_num\/comments\?per_page=100"/);
assert.match(openPrJob, /node trusted-main\/tools\/ci\/pr_dedup\.js --has-notice "\$BRANCH" "\$HEAD_SHA"/);
assert.match(openPrJob, /node trusted-main\/tools\/ci\/pr_dedup\.js --format-notice "\$BRANCH" "\$HEAD_SHA" "\$n"/);
assert.match(openPrJob, /gh api -X POST "repos\/\$REPO\/issues\/\$existing_num\/comments" -F body=@notice\.md --silent/);
assert.match(read('stale_work.yml'), /^\s+tools\/ci\s*$/m, 'stale_work.yml must check out tools/ci for pr_dedup.js');
console.log('PASS workflow_config_tests: auto_pr and checks branch lists agree, read-only checks token, REST only, 5 min auto_pr timeout, rules job inputs all listed for the PR check selection');
