'use strict';
// R466: exercise the Board patch in a flattened scratch folder, not .github/workflows.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const root = path.resolve(__dirname, '../../..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'checks-trust-2341-'));
const bash = process.platform === 'win32' ? path.join(process.env.ProgramFiles, 'Git/bin/bash.exe') : 'bash';
const read = p => fs.readFileSync(p, 'utf8').replace(/\r\n/g, '\n');
const at = p => path.join(tmp, p).replace(/\\/g, '/');
const pin = 'a'.repeat(40), head = 'b'.repeat(40), tree = 'c'.repeat(40);
const repo = 'fixture/game', branch = 'codex/issue-2341';
const pr = { number: 7, state: 'open', base: { ref: 'main', repo: { full_name: repo } }, head: { ref: branch, sha: head, repo: { full_name: repo } } };
const trace = at('git.txt'), output = at('output.txt'), summary = at('summary.txt');

function exec(command, args, options) {
  const r = spawnSync(command, args, { encoding: 'utf8', windowsHide: true, timeout: 30000, ...options });
  assert.ifError(r.error);
  return { ...r, log: r.stdout + r.stderr };
}

function runBlock(yaml, stepName, space) {
  const start = yaml.indexOf(stepName);
  assert.ok(start >= 0, stepName);
  const lines = yaml.slice(start).split('\n');
  const script = lines.findIndex(l => l.trim() === 'run: |') + 1;
  assert.ok(script > 0, stepName + ' has no script');
  const body = [];
  for (const line of lines.slice(script)) {
    if (line && !line.startsWith(' '.repeat(space))) break;
    body.push(line.slice(space));
  }
  assert.ok(body.length > 1, stepName + ' has an empty script');
  return body.join('\n') + '\n';
}

const stubs = [
  'git() {',
  '  echo "$*" >> "$TRACE"',
  '  case "$*" in',
  "    'rev-parse --is-shallow-repository') echo false ;;",
  "    'rev-parse --verify refs/remotes/origin/main'|'rev-parse --verify FETCH_HEAD') echo \"$FIXTURE_MAIN\" ;;",
  "    'rev-parse HEAD') echo \"$GITHUB_SHA\" ;;",
  '    "merge-tree --write-tree HEAD $FIXTURE_MAIN") echo "$FIXTURE_TREE" ;;',
  '    "diff --name-only --no-renames -z $FIXTURE_MAIN $FIXTURE_TREE") cat "$FIXTURE_PATHS" ;;',
  '    "merge -q --no-edit $FIXTURE_MAIN")',
  '      if [ ! -e "$RETRY_FILE" ]; then touch "$RETRY_FILE"; return 1; fi ;;',
  '    fetch\\ *|config\\ *|merge\\ --abort|diff\\ --name-only\\ --diff-filter=U) return 0 ;;',
  '    *) echo "unexpected git command $*"; return 29 ;;',
  '  esac',
  '}',
  'gh() { cat "$FIXTURE_PRS"; }',
  'sleep() { :; }',
  'node() { [ "$2" != --self-test ] || return 0; command node "$@"; }',
].join('\n');

function run(body, extra) {
  for (const f of [trace, output, summary]) fs.writeFileSync(f, '');
  return exec(bash, ['-e', '-s'], {
    cwd: root, input: stubs + '\n' + body,
    env: { ...process.env, GITHUB_REF: 'refs/heads/' + branch, GITHUB_REF_NAME: branch, GITHUB_REPOSITORY: repo,
      GITHUB_REPOSITORY_OWNER: 'fixture', GITHUB_SHA: head, EVENT: 'workflow_dispatch', BASE: '',
      GITHUB_STEP_SUMMARY: summary, GITHUB_OUTPUT: output, RUNNER_TEMP: at('.'), TRACE: trace,
      FIXTURE_MAIN: pin, FIXTURE_TREE: tree, FIXTURE_PRS: at('prs.json'), FIXTURE_PATHS: at('paths.z'),
      RETRY_FILE: at('retry'), ...extra },
  });
}

try {
  let checks = read(path.join(root, '.github/workflows/checks.yml'));
  let action = read(path.join(root, '.github/actions/merge-main/action.yml'));
  if (!checks.includes('outputs.pr_head')) {
    fs.mkdirSync(at('merge-main'));
    fs.writeFileSync(at('checks.yml'), checks);
    fs.writeFileSync(at('cache_warm.yml'), read(path.join(root, '.github/workflows/cache_warm.yml')));
    fs.writeFileSync(at('main_checks.yml'), read(path.join(root, '.github/workflows/main_checks.yml')));
    fs.writeFileSync(at('merge-main/action.yml'), action);
    const apply = exec('git', ['apply', '-p3', '--whitespace=error', path.join(root, 'docs/ci/checks_trust_2341.patch')], { cwd: tmp });
    assert.equal(apply.status, 0, apply.log);
    checks = read(at('checks.yml'));
    action = read(at('merge-main/action.yml'));
    assert.match(read(at('main_checks.yml')), /^permissions:\n  contents: read\n  pull-requests: read$/m);
  }
  assert.equal(checks.match(/main-sha: \$\{\{ needs\.changes\.outputs\.main_sha \}\}/g)?.length, 5);
  assert.match(checks, /id: parity\n/);
  assert.match(checks, /name: Campaign, 30 seeded runs[^\n]*\n +if: [^\n]*steps\.parity\.outcome == 'success'/);
  assert.match(checks, /if: [^\n]*github\.ref == 'refs\/heads\/main' \|\| needs\.changes\.outputs\.pr_head == 'true'/);
  assert.match(checks, /args=\(-- --a16-fixture\)/);

  const classify = runBlock(checks, '- name: Docs only, or code too?', 10);
  fs.writeFileSync(at('paths.z'), 'godot/rules/test/saved/results.json\0');
  fs.writeFileSync(at('prs.json'), JSON.stringify([pr]));
  let r = run(classify);
  assert.equal(r.status, 1, r.log);
  assert.match(r.log, /Add a nonempty "Rules change:" line/);
  fs.writeFileSync(at('prs.json'), JSON.stringify([{ ...pr, body: 'Rules change: one changed battle is explained' }]));
  r = run(classify);
  assert.equal(r.status, 0, r.log);
  assert.equal(read(output), 'main_sha=' + pin + '\npr_head=true\ngodot=true\n');
  assert.match(read(summary), new RegExp('Pinned main ' + pin));
  assert.equal(read(trace).match(/^fetch /gm).length, 1);
  fs.writeFileSync(at('prs.json'), '[]');
  fs.writeFileSync(at('paths.z'), 'godot/main/main.gd\0');
  r = run(classify);
  assert.equal(r.status, 0, r.log);
  assert.match(read(output), /^pr_head=false$/m);
  r = run(classify, { GITHUB_REF: 'refs/heads/main' });
  assert.equal(r.status, 0, r.log);
  assert.equal(read(output), 'main_sha=' + head + '\npr_head=false\ngodot=true\n');
  assert.equal(read(trace), '');

  const merge = runBlock(action, '- name: Merge main in', 8);
  r = run(merge, { PINNED_MAIN: '' });
  assert.equal(r.status, 1, r.log);
  assert.match(r.log, /must be a full/);
  r = run(merge, { PINNED_MAIN: pin });
  assert.equal(r.status, 0, r.log);
  const git = read(trace).trim().split('\n');
  assert.deepEqual(git.filter(l => l.startsWith('fetch ')), Array(2).fill('fetch -q --no-tags --filter=blob:none origin ' + pin));
  assert.deepEqual(git.filter(l => l.startsWith('merge -q ')), Array(2).fill('merge -q --no-edit ' + pin));
  console.log('PASS: Board workflow checks note and exact PR head, gates campaign on parity, and retries the same required pin');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
