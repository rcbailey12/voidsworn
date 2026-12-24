'use strict';
// R466: execute the proposed workflow's Bash with fixture inputs, without touching the live workflows.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { trustTexts, runBlock, PLAN_COMMAND } = require('./workflow_patch_fixture');

const root = path.resolve(__dirname, '../../..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'checks-trust-2341-'));
const read = p => fs.readFileSync(p, 'utf8').replace(/\r\n/g, '\n');
const at = p => path.join(tmp, p).replace(/\\/g, '/');
const pin = 'a'.repeat(40), head = 'b'.repeat(40), tree = 'c'.repeat(40);
const repo = 'fixture/game', branch = 'codex/issue-2341';
const pr = { number: 7, state: 'open', base: { ref: 'main', repo: { full_name: repo } }, head: { ref: branch, sha: head, repo: { full_name: repo } } };
const trace = at('git.txt'), output = at('output.txt'), summary = at('summary.txt'), calls = at('gh-count.txt'), retry = at('retry');

function exec(command, args, options) {
  const r = spawnSync(command, args, { encoding: 'utf8', windowsHide: true, timeout: 30000, ...options });
  assert.ifError(r.error);
  return { ...r, log: r.stdout + r.stderr };
}

function bashPath() {
  if (process.platform !== 'win32') return 'bash';
  const git = exec('git', ['--exec-path']);
  assert.equal(git.status, 0, git.log);
  return path.resolve(git.stdout.trim(), '../../../bin/bash.exe');
}

const stubs = [
  'git() {',
  '  echo "$*" >> "$TRACE"',
  '  case "$*" in',
  "    'rev-parse --is-shallow-repository') echo false ;;",
  "    'rev-parse --verify refs/remotes/origin/main') echo \"$FIXTURE_MAIN\" ;;",
  "    'rev-parse --verify FETCH_HEAD') echo \"$FIXTURE_FETCH\" ;;",
  "    'rev-parse HEAD') echo \"$GITHUB_SHA\" ;;",
  '    "merge-tree --write-tree HEAD $FIXTURE_MAIN") echo "$FIXTURE_TREE" ;;',
  '    "diff --name-only --no-renames -z $FIXTURE_MAIN $FIXTURE_TREE") cat "$FIXTURE_PATHS" ;;',
  '    "diff --name-only --no-renames $FIXTURE_MAIN...HEAD")',
  '      if [ -n "$FIXTURE_BRANCH_PATHS" ]; then cat "$FIXTURE_BRANCH_PATHS"; else return 29; fi ;;',
  '    "merge -q --no-edit $FIXTURE_MAIN")',
  '      if [ ! -e "$RETRY_FILE" ]; then touch "$RETRY_FILE"; return 1; fi ;;',
  '    fetch\\ *|config\\ *|merge\\ --abort|diff\\ --name-only\\ --diff-filter=U|update-ref\\ *) return 0 ;;',
  '    *) echo "unexpected git command $*"; return 29 ;;',
  '  esac',
  '}',
  'gh() {',
  '  echo "gh $*" >> "$TRACE"',
  '  if [ "$GH_FAIL" = 1 ]; then echo "fixture API unavailable" >&2; return 22; fi',
  '  local n; n=$(cat "$GH_CALLS"); n=$((n + 1)); echo "$n" > "$GH_CALLS"',
  '  if [ "$n" -le "$GH_LAG" ]; then cat "$FIXTURE_STALE_PRS"; else cat "$FIXTURE_PRS"; fi',
  '}',
  'sleep() { echo "sleep $*" >> "$TRACE"; }',
].join('\n');

function run(body, extra) {
  for (const f of [trace, output, summary]) fs.writeFileSync(f, '');
  fs.writeFileSync(calls, '0');
  fs.rmSync(retry, { force: true });
  return exec(bashPath(), ['--noprofile', '--norc', '-eo', 'pipefail', '-s'], {
    cwd: at('repo'), input: stubs + '\n' + body,
    env: { ...process.env, GITHUB_REF: 'refs/heads/' + branch, GITHUB_REF_NAME: branch, GITHUB_REPOSITORY: repo,
      GITHUB_REPOSITORY_OWNER: 'fixture', GITHUB_SHA: head, EVENT: 'workflow_dispatch', BASE: '',
      GITHUB_STEP_SUMMARY: summary, GITHUB_OUTPUT: output, RUNNER_TEMP: at('.'), TRACE: trace,
      FIXTURE_MAIN: pin, FIXTURE_FETCH: pin, FIXTURE_TREE: tree, FIXTURE_PRS: at('prs.json'),
      FIXTURE_STALE_PRS: at('stale-prs.json'), FIXTURE_PATHS: at('paths.z'), RETRY_FILE: retry,
      GH_CALLS: calls, GH_LAG: '0', GH_FAIL: '0', ...extra },
  });
}

try {
  const texts = trustTexts();
  const checks = texts.get('checks.yml');
  const workflow = at('repo/.github/workflows/checks.yml');
  fs.mkdirSync(at('repo/.github/workflows'), { recursive: true });
  fs.mkdirSync(at('repo/tools/ci'), { recursive: true });
  fs.writeFileSync(workflow, checks);
  for (const file of ['docs_only.js', 'pr_checks.js', 'select_checks.js']) fs.copyFileSync(path.join(root, 'tools/ci', file), at('repo/tools/ci/' + file));
  fs.mkdirSync(at('repo/contrib/opus/tools'), { recursive: true });
  for (const name of ['memory_lint_tests', 'doc_check_tests', 'seat_facts_tests', 'retired_names_lint', 'board_logs']) {
    const file = 'contrib/opus/tools/' + name + '.js';
    fs.copyFileSync(path.join(root, file), at('repo/' + file));
  }
  // Issue 4462: the planner looks up main's newest green run. Both files hold these three reads, once, and nothing else.
  for (const name of ['main_checks.yml', 'checks.yml']) {
    const text = texts.get(name);
    assert.match(text, /^permissions:\n  actions: read\n  contents: read\n  pull-requests: read\n(?! )/m, name);
    assert.equal(text.match(/^ *permissions:/gm).length, 1, name + ' must not set permissions for one job');
    assert.doesNotMatch(text, /^ *[\w-]+: *write\b|write-all/m, name + ' must stay read-only');
  }
  assert.match(texts.get('main_checks.yml'), /^    paths-ignore:\n(?:      - .*\n)*      - 'HANDOFF\.md'$/m);
  const cache = texts.get('cache_warm.yml').split('    paths:\n')[1].split('\n  schedule:')[0];
  for (const ext of ['wav', 'ogg', 'mp3']) assert.ok(cache.includes("      - 'godot/**/*." + ext + "'"), 'missing cache trigger for ' + ext);
  if (checks.includes('  prepare:\n')) {
    assert.match(checks, /PINNED_MAIN: \$\{\{ needs\.changes\.outputs\.main_sha \}\}/);
    assert.doesNotMatch(checks, /uses: \.\/\.github\/actions\/merge-main/);
  } else {
    assert.equal(checks.match(/main-sha: \$\{\{ needs\.changes\.outputs\.main_sha \}\}/g)?.length, 5);
  }
  assert.match(checks, /id: parity\n/);
  assert.match(checks, /name: Campaign, 30 seeded runs[^\n]*\n +if: [^\n]*steps\.parity\.outcome == 'success'/);
  assert.ok(checks.includes('args=(-- --a16-fixture)'));

  let r;
  // On the rollout checkout the old shell still runs. After rollout, ci_plan_tests.js tests its replacement.
  if (!checks.includes(PLAN_COMMAND)) {
  assert.match(checks, /if: [^\n]*github\.ref == 'refs\/heads\/main' \|\| needs\.changes\.outputs\.pr_head_sha == github\.sha/);
  const classify = runBlock(checks, '- name: Docs only, or code too?', 10);
  fs.writeFileSync(at('paths.z'), 'godot/rules/test/saved/results.json\0');
  fs.writeFileSync(at('prs.json'), JSON.stringify([pr]));
  fs.writeFileSync(at('stale-prs.json'), JSON.stringify([{ ...pr, head: { ...pr.head, sha: pin } }]));
  r = run(classify);
  assert.equal(r.status, 1, r.log);
  assert.match(r.log, /Add a nonempty "Rules change:" line/);
  assert.match(r.log, /PASS: 10 docs-only cases/);
  fs.writeFileSync(at('prs.json'), JSON.stringify([{ ...pr, body: 'Rules change: one changed battle is explained' }]));
  r = run(classify);
  assert.equal(r.status, 0, r.log);
  assert.equal(read(output), 'main_sha=' + pin + '\npr_head_sha=' + head + '\nrules=true\nskip_rows=\ngodot=true\n');
  assert.match(read(summary), new RegExp('Pinned main ' + pin));
  assert.equal(read(trace).match(/^fetch /gm).length, 1);
  assert.equal(read(calls).trim(), '1');

  r = run(classify, { EVENT: 'push', GH_LAG: '2' });
  assert.equal(r.status, 0, r.log);
  assert.match(read(output), new RegExp('^pr_head_sha=' + head + '$', 'm'));
  assert.equal(read(calls).trim(), '3');
  assert.equal(read(trace).match(/^sleep 5$/gm).length, 2);
  fs.writeFileSync(at('prs.json'), '[]');
  fs.writeFileSync(at('paths.z'), 'godot/main/main.gd\0');
  r = run(classify, { EVENT: 'push', GH_LAG: '12' });
  assert.equal(r.status, 0, r.log);
  assert.match(read(output), /^pr_head_sha=$/m);
  assert.equal(read(calls).trim(), '12');
  assert.equal(read(trace).match(/^sleep 5$/gm).length, 11);
  const orphanSha = /^pr_head_sha=(.*)$/m.exec(read(output))[1];
  r = run(classify, { EVENT: 'push', GH_FAIL: '1' });
  assert.equal(r.status, 22, r.log);
  assert.match(r.log, /fixture API unavailable/);
  assert.doesNotMatch(read(output), /^pr_head_sha=|^godot=/m);
  assert.equal(read(trace).match(/^gh /gm).length, 1);
  r = run(classify, { GITHUB_REF: 'refs/heads/main', BASE: 'a-requested-base' });
  assert.equal(r.status, 0, r.log);
  assert.equal(read(output), 'main_sha=' + head + '\npr_head_sha=\nrules=true\nskip_rows=\ngodot=true\n');
  assert.equal(read(trace), '');
  console.log('Patched changes: exact head after 3 polls, stale head rejected after 12, API failure propagated, main runs all checks');

  // Issue 2383 (Artoo on PR 2396): the skip plan reads the branch-side diff and the merged-tree paths together.
  fs.writeFileSync(at('prs.json'), JSON.stringify([pr]));
  const tools = 'opus_job_head_tests,runner_cleanup_tests,opus_job_slots_tests,janitor_free_space_1739_tests,janitor_r455_tests,' +
    'runner_job_tests,janitor_r505_tests,helper_clone_tests,relay_push_tests,mirror_lock_tests,lane_tools_refresh_selftest';
  const bookkeeping = ',seat_facts_tests,retired_names_lint';
  const plans = [
    ['an fx-only PR', 'godot/fx/fx_weapons.gd', 'godot/fx/fx_weapons.gd', 'rules=false\nskip_rows=' + tools + ',r1_tests' + bookkeeping],
    ['main moved an edited path into rules', 'godot/fx/old.gd', 'godot/rules/new.gd', 'rules=true\nskip_rows=' + tools + bookkeeping],
    ['main moved an edited path out of rules', 'godot/rules/old.gd', 'godot/fx/new.gd', 'rules=true\nskip_rows=' + tools + bookkeeping],
    ['a tables PR', 'godot/rules/data/tables.json', 'godot/rules/data/tables.json', 'rules=true\nskip_rows=' + tools + bookkeeping],
    ['a tools/pc PR', 'tools/pc/runner_common.ps1', 'tools/pc/runner_common.ps1', 'rules=false\nskip_rows=r1_tests,naming_lint_game' + bookkeeping],
    ['bookkeeping and rules', 'HANDOFF.md', 'godot/rules/data/tables.json', 'rules=true\nskip_rows=' + tools],
    ['a workflow PR', '.github/workflows/checks.yml', '.github/workflows/checks.yml', 'rules=true\nskip_rows='],
  ];
  for (const [label, branchPath, mergedPath, plan] of plans) {
    fs.writeFileSync(at('branch.txt'), branchPath + '\n');
    fs.writeFileSync(at('paths.z'), mergedPath + '\0');
    r = run(classify, { EVENT: 'push', FIXTURE_BRANCH_PATHS: at('branch.txt') });
    assert.equal(r.status, 0, label + '\n' + r.log);
    assert.equal(read(output), 'main_sha=' + pin + '\npr_head_sha=' + head + '\n' + plan + '\ngodot=true\n', label);
  }
  fs.writeFileSync(at('branch.txt'), 'docs/plans/pc/guard.md\n');
  fs.writeFileSync(at('paths.z'), 'docs/plans/pc/guard.md\0');
  r = run(classify, { EVENT: 'push', FIXTURE_BRANCH_PATHS: at('branch.txt') });
  assert.equal(r.status, 0, r.log);
  assert.equal(read(output), 'main_sha=' + pin + '\npr_head_sha=' + head +
    '\nrules=false\nskip_rows=' + tools + ',r1_tests,naming_lint_game\ngodot=false\n');
  assert.match(read(summary), /seat_facts_tests run: docs\/plans\/pc\/guard\.md/);
  console.log('Patched changes: ' + plans.length + ' skip plans from branch and merged paths, including main moving an edited path into rules');

  fs.writeFileSync(workflow, checks.replace(/\n/g, '\r\n'));
  r = exec(process.execPath, [at('repo/tools/ci/docs_only.js'), '--self-test'], { cwd: at('repo') });
  assert.equal(r.status, 0, r.log);
  assert.match(r.log, /PASS: 10 docs-only cases/);

  const gate = runBlock(checks, '- name: Verify PR head and job results', 10);
  const godot = ['godot-parity', 'rules-safety', 'godot-game', 'a16-fixture'];
  const all = Object.fromEntries(['changes', 'standing-checks', ...godot].map(job => [job, 'success']));
  const docs = Object.fromEntries(godot.map(job => [job, 'skipped']));
  function verdict(label, patch, extra, status, message) {
    const results = Object.fromEntries(Object.entries({ ...all, ...patch }).map(([job, result]) => [job, { result }]));
    const outcome = run(gate, { RESULTS: JSON.stringify(results), GODOT: 'true', RULES: 'true', PR_HEAD_SHA: head, MAIN_SHA: pin, ...extra });
    assert.equal(outcome.status, status, label + '\n' + outcome.log);
    assert.match(outcome.log, message, label);
    assert.match(read(summary), message, label);
    if (status) assert.doesNotMatch(read(summary), /^PASS$/m, label);
  }
  const main = { GITHUB_REF: 'refs/heads/main', PR_HEAD_SHA: '', MAIN_SHA: head };
  verdict('exact PR head', {}, {}, 0, /^Verified PR head [a-f0-9]{40}$/m);
  verdict('main', {}, main, 0, /^PASS$/m);
  verdict('failed changes', { ...docs, changes: 'failure' }, { GODOT: 'false' }, 1, /changes job did not pass/);
  verdict('failed game', { 'godot-game': 'failure' }, {}, 1, /unexpectedly skipped: godot-game/);
  verdict('failed new dependency', { 'future-check': 'failure' }, {}, 1, /unexpectedly skipped: future-check/);
  verdict('skipped game', { 'godot-game': 'skipped' }, {}, 1, /unexpectedly skipped: godot-game/);
  verdict('skipped safety on main', { 'rules-safety': 'skipped' }, main, 1, /unexpectedly skipped: rules-safety/);
  verdict('skipped safety on a PR', { 'rules-safety': 'skipped' }, {}, 1, /unexpectedly skipped: rules-safety/);
  verdict('no verified PR', { 'rules-safety': 'skipped' }, { PR_HEAD_SHA: orphanSha }, 1, /No open PR was verified/);
  verdict('proof from another commit', {}, { PR_HEAD_SHA: pin }, 1, /No open PR was verified/);
  verdict('docs-only PR', docs, { GODOT: 'false' }, 0, /^PASS$/m);
  verdict('docs-only orphan', docs, { GODOT: 'false', PR_HEAD_SHA: orphanSha }, 1, /No open PR was verified/);
  verdict('failed Godot on a docs plan', { ...docs, 'godot-game': 'failure' }, { GODOT: 'false' }, 1, /unexpectedly skipped: godot-game/);
  verdict('skipped standing on a docs plan', { ...docs, 'standing-checks': 'skipped' }, { GODOT: 'false' }, 1, /unexpectedly skipped: standing-checks/);
  verdict('docs-only on main is invalid', docs, { ...main, GODOT: 'false' }, 1, /invalid check plan/);
  // Issue 2383: the two rules jobs may be skipped only when the plan says no rules input changed.
  const rules = { 'godot-parity': 'skipped', 'rules-safety': 'skipped' };
  verdict('rules jobs skipped by plan', rules, { RULES: 'false' }, 0, /^rules-safety: skipped by plan, no rules input changed$/m);
  verdict('rules jobs skipped without a plan', rules, {}, 1, /unexpectedly skipped: godot-parity, rules-safety/);
  verdict('rules plan missing', {}, { RULES: '' }, 1, /invalid check plan/);
  verdict('rules skipped on main is invalid', rules, { ...main, RULES: 'false' }, 1, /invalid check plan/);
  verdict('game skipped on a rules-skip plan', { ...rules, 'godot-game': 'skipped' }, { RULES: 'false' }, 1, /unexpectedly skipped: godot-game/);
  verdict('failed parity on a rules-skip plan', { 'godot-parity': 'failure' }, { RULES: 'false' }, 1, /unexpectedly skipped: godot-parity/);
  console.log('Patched All checks: 21 verdict cases pass, including a failed new dependency, orphan, wrong-head and rules-plan failures');
  }

  const merge = runBlock(texts.get('merge-main/action.yml'), '- name: Merge main in', 8);
  r = run(merge, { PINNED_MAIN: '' });
  assert.equal(r.status, 1, r.log);
  assert.match(r.log, /must be a full/);
  r = run(merge, { PINNED_MAIN: pin, FIXTURE_FETCH: head });
  assert.equal(r.status, 1, r.log);
  assert.doesNotMatch(read(trace), /^update-ref /m);
  r = run(merge, { PINNED_MAIN: pin });
  assert.equal(r.status, 0, r.log);
  const git = read(trace).trim().split('\n');
  assert.deepEqual(git.filter(l => l.startsWith('fetch ')), Array(2).fill('fetch -q --no-tags --filter=blob:none origin ' + pin));
  assert.deepEqual(git.filter(l => l.startsWith('merge -q ')), Array(2).fill('merge -q --no-edit ' + pin));
  assert.ok(git.indexOf('update-ref refs/remotes/origin/main ' + pin) > git.indexOf('rev-parse --verify FETCH_HEAD'));
  r = run(merge, { GITHUB_REF: 'refs/heads/main', PINNED_MAIN: head });
  assert.equal(r.status, 0, r.log);
  assert.match(read(trace), new RegExp('^update-ref refs/remotes/origin/main ' + head + '$', 'm'));
  assert.doesNotMatch(read(trace), /^fetch /m);
  console.log('PASS: Board workflow gates campaign on parity, retries the same pin and sets origin/main for the large-file check');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
