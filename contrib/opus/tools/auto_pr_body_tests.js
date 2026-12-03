'use strict';
// Issue 1098: exercise both real workflow paths with a fake gh that enforces the body limit.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { workflowTexts } = require('./workflow_patch_fixture');

const workflow = workflowTexts().get('auto_pr.yml');
const duet = /^  workflow_dispatch:/m.test(workflow);
const run = /^        run: \|\r?\n((?: {10}[^\n]*\n|\r?\n)*)/m.exec(workflow);
assert.ok(run, 'auto_pr.yml is missing its Bash step');
const step = run[1].replace(/\r\n/g, '\n').replace(/^ {10}/gm, '');
const windows = process.platform === 'win32';
const bash = windows ? path.join(process.env.ProgramFiles, 'Git', 'bin', 'bash.exe') : 'bash';
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'auto-pr-1098-'));
const event = path.join(tmp, 'event.json');
const branch = 'work/issue-1098-openai';
const branchSha = '1111111111111111111111111111111111111111';
const pushSha = '2222222222222222222222222222222222222222';
// The test runs with the workflow's own STANDING list, so a change there is exercised here (issue 1488 added 906).
const standingMatch = /^ +STANDING: '([0-9 ]+)'/m.exec(workflow);
assert.ok(standingMatch, 'auto_pr.yml is missing its STANDING list');
const standingList = standingMatch[1];
assert.deepEqual(standingList.split(' ').filter(Boolean).sort(), ['256', '906'], 'STANDING must list 256 and 906');

// Issue 1488: the step uses REST (gh api) only. This fake answers exactly the calls it makes and fails any other call,
// so a gh pr (GraphQL) call coming back fails this test.
const fakeGh = [
  'gh() {',
  '  [ "$1" = api ] || return 2',
  '  local body_arg=""',
  '  for a in "$@"; do case "$a" in body=@*) body_arg="${a#body=@}" ;; esac; done',
  '  case "$2 $3 $4" in',
  '    "repos/example/voidsworn/pulls?state=open&head=example:$BRANCH --jq length")',
  '      if [ "$PR_ACTION" = edit ]; then echo 1; elif [ ! -f created ]; then echo 0;',
  '      elif [ "$PR_ACTION" = race ]; then echo 1; else return 1; fi ;;',
  '    "repos/example/voidsworn/pulls?state=open&head=example:$BRANCH --jq .[0].number") echo 42 ;;',
  '    "repos/example/voidsworn/issues/1098 --jq .title") echo "Fixture title" ;;',
  '    "repos/example/voidsworn/pulls/42 --jq .body") printf "%s\\n" "$EXISTING_PR_BODY" ;;',
  '    \'repos/example/voidsworn/pulls/42 --jq .body // ""\') printf "%s\\n" "$EXISTING_PR_BODY" ;;',
  '    "repos/example/voidsworn/commits/$BRANCH --jq .sha") echo "$BRANCH_SHA" ;;',
  '    "repos/example/voidsworn/commits/$BRANCH_SHA --jq .commit.message") cat dispatch-message.txt ;;',
  '    "repos/example/voidsworn/commits/$GITHUB_SHA --jq .parents | length") echo "$HEAD_PARENTS" ;;',
  '    "repos/example/voidsworn/pulls -f base=main")',
  // Issue 2755 (PR 2783): the create returns the new number through --jq .number for the late-pr job.
  '      [ "$5 $6" = "-f head=$BRANCH" ] && [ "$body_arg" = body.md ] && [ "${!#}" = .number ] || return 2',
  // race and down (PR 1492): the create fails; then the lookup sees another run's PR (race) or fails too (down).
  '      if [ "$PR_ACTION" != create ]; then : > created; return 1; fi',
  '      [ "$(wc -c < "$body_arg")" -le 65536 ] || { echo "Body is too long" >&2; return 1; }',
  '      echo "sent create" >&2; echo 42 ;;',
  '    "repos/example/voidsworn/compare/main...$BRANCH --jq .ahead_by") echo "$AHEAD" ;;',
  '    "-X PATCH repos/example/voidsworn/pulls/42")',
  '      [ "$PR_ACTION" = edit ] && [ "$body_arg" = body.md ] && [ "${!#}" = --silent ] || return 2',
  '      [ "$(wc -c < "$body_arg")" -le 65536 ] || { echo "Body is too long" >&2; return 1; }',
  '      echo "sent edit" ;;',
  '    *) echo "unexpected gh call: $*" >&2; return 2 ;;',
  '  esac',
  '}',
  'sleep() { :; }',
].join('\n');

// Actions has jq. Git for Windows ships Bash and coreutils, and this shim reads the same test payload.
const windowsSetup = [
  'export PATH="/usr/bin:$PATH"',
  'if ! command -v jq >/dev/null; then',
  '  jq() {',
  '    [ "$1 $2" = "-r .head_commit.message" ] || return 2',
  "    node -e 'console.log(JSON.parse(require(\"node:fs\").readFileSync(process.argv[1], \"utf8\")).head_commit.message)' \"$3\"",
  '  }',
  'fi',
].join('\n');

function launch(action, head, existingBody, extra = {}) {
  return spawnSync(bash, ['--noprofile', '--norc', '-e', '-s'], {
    cwd: tmp, input: [windows ? windowsSetup : '', fakeGh, step].join('\n'),
    encoding: 'utf8', windowsHide: true, timeout: 30000,
    env: { ...process.env, PR_ACTION: action, BRANCH: head, REPO: 'example/voidsworn',
      STANDING: standingList, GITHUB_EVENT_PATH: 'event.json', GITHUB_EVENT_NAME: 'push',
      GITHUB_SHA: pushSha, BRANCH_SHA: branchSha, EXISTING_PR_BODY: existingBody, HEAD_PARENTS: '1', AHEAD: '3',
      GITHUB_OUTPUT: path.join(tmp, 'github_output.txt'), ...extra },
  });
}

function send(action, message, head = branch, existingBody = '', dispatch = false) {
  fs.rmSync(path.join(tmp, 'created'), { force: true });
  const payload = JSON.stringify(dispatch ? { inputs: { branch: head } } : { head_commit: { message } });
  fs.writeFileSync(event, payload);
  if (dispatch) fs.writeFileSync(path.join(tmp, 'dispatch-message.txt'), message);
  const result = launch(action, head, existingBody, dispatch ? { GITHUB_EVENT_NAME: 'workflow_dispatch' } : {});
  assert.ifError(result.error);
  assert.equal(result.status, 0, action + '\n' + result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, new RegExp('^sent ' + action + '$', 'm'));
  assert.equal(fs.readFileSync(event, 'utf8'), payload, 'head commit message changed');
  if (action === 'create') {
    assert.match(fs.readFileSync(path.join(tmp, 'github_output.txt'), 'utf8'), /^opened=42$/m, 'create hands the PR number to late-pr');
  }
  const bytes = fs.readFileSync(path.join(tmp, 'body.md'));
  assert.ok(bytes.length < 65000, action + ': body must be under 65,000 bytes');
  return new TextDecoder('utf-8', { fatal: true }).decode(bytes);
}

const title = 'Workhorse openai arm (issue #1098): Fixture title';
const report = 'Summary of the job\n\n![Review picture](shots/example.png)\n\n## Impact sweep\nReviewed both paths.';
const checks = '## Checks run by the runner\n\n```\n';
const afterChecks = '\n```\n\n## Run stats (runner)\n\n```\nmodel: fixture\n```\n\nRefs #1098\n\n## Runner (issue 377)\n\nRun-Number: 2';

function messageWithChecks(size) {
  const head = `${title}\n\n${report}\n\n${checks}`;
  const log = Array.from({ length: 120 }, (_, i) => `log line ${i + 1}`);
  const extra = size - head.length - log.join('\n').length - afterChecks.length;
  // Put the extra bytes in the middle, in realistic lines short enough to retain either end.
  for (let i = 40; i < 80; i++) {
    log[i] += 'x'.repeat(Math.floor(extra / 40) + Number(i - 40 < extra % 40));
  }
  const message = head + log.join('\n') + afterChecks;
  assert.equal(message.length, size);
  return { message, log };
}

const notice = count => `(${count} check lines cut. Full log is in the head commit message.)`;

for (const action of ['create', 'edit']) {
  const long = messageWithChecks(70000);
  const footer = action === 'create'
    ? `Opened automatically from branch ${branch}. The Board reviews and merges.\n`
    : `Refreshed from the latest push to branch ${branch}. The Board reviews and merges.\n`;
  assert.equal(send(action, long.message), `\n${report}\n\n${checks}` +
    [...long.log.slice(0, 40), notice(40), ...long.log.slice(-40)].join('\n') +
    afterChecks + '\n\n' + footer);

  const short = messageWithChecks(64000).message;
  assert.equal(send(action, short), short.slice(title.length + 1) + '\n\n' + footer);

  const plain = `${title}\n\n${report}\n\n${'\u{1f525}'.repeat(33000)}\n\nRefs #1098`;
  const cut = send(action, plain);
  const cutNotice = '\n\n(Report cut to fit. Full text is in the head commit message.)\n\n';
  assert.ok(cut.includes(cutNotice));
  assert.ok(plain.slice(title.length + 1).startsWith(cut.split(cutNotice)[0]));
  assert.match(cut, /^Refs #1098$/m);
  assert.doesNotMatch(cut, /(close[sd]?|fix(e[sd])?|resolve[sd]?):?\s+#\d/i, action);

  const codexLog = ['checks_node.txt', ...long.log];
  const codex = `${title}\n\n${report}\n\nRunner checks:\n\n${codexLog.join('\n')}\n\nRefs #1098`;
  const codexBody = send(action, codex, 'codex/issue-1098');
  const excerpt = [...codexLog.slice(0, 40), notice(41), ...codexLog.slice(-40)].join('\n');
  assert.ok(codexBody.includes(`Runner checks:\n\n${excerpt}\n\nRefs #1098`));

  const wideLog = `${title}\n\n${report}\n\n${checks}${'x'.repeat(70000)}${afterChecks}`;
  const wideBody = send(action, wideLog);
  assert.ok(wideBody.includes(checks + notice(1) + afterChecks));
}

// Issue 906 (Artoo on PR 943): an issue-less Muse branch keeps the report's own issue links when cut, never a bare "Refs #".
for (const action of ['create', 'edit']) {
  const museTitle = 'Muse look pass';
  const muse = `${museTitle}\n\n${report}\n\n${'y'.repeat(70000)}\n\nRefs #726\nCloses #727`;
  const museBody = send(action, muse, 'muse/look-pass-726');
  assert.ok(museBody.includes('\n\n(Report cut to fit. Full text is in the head commit message.)\n\n'));
  assert.match(museBody, /^Refs #726$/m);
  assert.match(museBody, /^Refs #727$/m);
  assert.doesNotMatch(museBody, /^Closes #727$/m);
  assert.doesNotMatch(museBody, /#\s*$/m);
  const museShort = `${museTitle}\n\n${report}\n\nRefs #726`;
  assert.match(send(action, museShort, 'muse/look-pass-726'), /^Refs #726$/m);
}

// Issue 1135, then the Board on Nov 23 (RULEBOOK 2.5, R288): every refresh says Refs, never a closing word.
const refreshMessage = `${title}\n\n${report}`;
const refreshFooter = `Refreshed from the latest push to branch ${branch}. The Board reviews and merges.`;
const refreshed = `\n${report}\n\n${refreshFooter}\n\n`;
assert.equal(send('edit', refreshMessage, branch, 'Older report\n\nRefs #1098\nCloses #727'),
  refreshed + 'Refs #1098\n', 'keep Refs for this issue');
assert.equal(send('edit', `${refreshMessage}\n\nFIXES: #1098\nCloses #727`, branch, 'Refs #1098'),
  `\n${report}\n\nRefs #1098\nRefs #727\n\n${refreshFooter}\n`, 'every closing word in the report becomes Refs');
for (const old of ['Closes #1098', 'Refs #1098\nFIXES: #1098', 'Older report', 'Older report\n\nRefs #10980']) {
  assert.equal(send('edit', refreshMessage, branch, old), refreshed + 'Refs #1098\n', 'a refresh never adds a closing word: ' + old);
}
// The three Codex PRs the Board edited by hand (1758, 1759, 1784): a runner report ending "Closes #N" opens as Refs.
for (const action of ['create', 'edit']) {
  const codexClose = send(action, `${refreshMessage}\n\nCloses #1784\nresolves: #1500\nFixes octo-org/octo-repo#100\n` +
    'Closes https://github.com/example/voidsworn/issues/1700', 'codex/issue-1784');
  // Artoo on PR 1800: owner/repo#N and a full issue link close issues too
  assert.match(codexClose, /^Refs octo-org\/octo-repo#100$/m, action);
  assert.match(codexClose, /^Refs https:\/\/github\.com\/example\/voidsworn\/issues\/1700$/m, action);
  assert.match(codexClose, /^Refs #1784$/m, action);
  assert.match(codexClose, /^Refs #1500$/m, action);
  assert.doesNotMatch(codexClose, /\b(close[sd]?|fix(e[sd])?|resolve[sd]?):?\s+\S*(#\d|\/issues\/\d)/i, action);
  assert.equal((codexClose.match(/^Refs #1784$/gm) || []).length, 1, action + ': one Refs line for the branch issue');
}

const standingBody = send('edit', `${refreshMessage}\n\nCloses #256`, 'codex/issue-256', 'Closes #256');
assert.match(standingBody, /^Refs #256$/m);
assert.doesNotMatch(standingBody, /^Closes #256$/m);
// Issue 1488: Artoo's standing sweep 906 stays open through every merge, on create and on refresh.
for (const action of ['create', 'edit']) {
  const sweep = send(action, `${refreshMessage}\n\nCloses #906\nfixes: #256`, 'codex/issue-906', 'Closes #906');
  assert.match(sweep, /^Refs #906$/m, action);
  assert.match(sweep, /^Refs #256$/m, action);
  assert.doesNotMatch(sweep, /(close[sd]?|fix(e[sd])?|resolve[sd]?):?\s+#(906|256)\b/i, action);
}

// Artoo on PR 1492: a failed create is a pass only when a working lookup finds the other run's PR.
function failedCreate(mode) {
  fs.writeFileSync(event, JSON.stringify({ head_commit: { message: `${title}\n\n${report}` } }));
  fs.rmSync(path.join(tmp, 'created'), { force: true });
  return launch(mode, branch, '');
}
const race = failedCreate('race');
assert.equal(race.status, 0, race.stdout + race.stderr);
assert.match(race.stdout, /was opened by another run/);
const down = failedCreate('down');
assert.notEqual(down.status, 0, 'create and lookup both failed: the run must fail, not report a race');
assert.doesNotMatch(down.stdout, /was opened by another run/);

if (duet) {
  const dispatched = send('create', refreshMessage, 'codex/issue-1098', '', true);
  assert.match(dispatched, /Summary of the job/);
  assert.match(dispatched, /Opened automatically from branch codex\/issue-1098/);
  const wrong = launch('create', 'muse/folder/branch', '', { GITHUB_EVENT_NAME: 'workflow_dispatch' });
  assert.equal(wrong.status, 0, wrong.stderr);
  assert.match(wrong.stdout, /not a job branch/);
  assert.doesNotMatch(wrong.stdout, /sent create/);
  fs.writeFileSync(event, JSON.stringify({ head_commit: { message: refreshMessage } }));
  const zero = launch('create', branch, '', { AHEAD: '0' });
  assert.equal(zero.status, 0, zero.stderr);
  assert.match(zero.stdout, /has no commits ahead of main/);
  assert.doesNotMatch(zero.stdout, /sent create/);
  const merged = launch('edit', branch, 'Previous report', { HEAD_PARENTS: '2' });
  assert.equal(merged.status, 0, merged.stderr);
  assert.match(merged.stdout, /is a merge commit: PR 42 text kept/);
  assert.doesNotMatch(merged.stdout, /sent edit/);
  const suffix = '<!-- kept on refresh: notes and evidence below -->\n' + 'Board note '.repeat(500) + '\n';
  const kept = send('edit', messageWithChecks(70000).message, branch, 'Discarded summary\n' + suffix);
  assert.ok(kept.endsWith(suffix), 'keep the complete note even when the new report has to be cut');
  assert.ok(!kept.includes('Discarded summary'));
  const refreshedAgain = send('edit', refreshMessage, branch, 'First refresh\n' + suffix);
  assert.ok(refreshedAgain.endsWith(suffix), 'repeated refresh must not add blank lines');
  console.log('PASS auto_pr handoff: dispatch, invalid branch and zero-ahead guards, merge-main text, and kept notes');
}

console.log('PASS auto_pr_body_tests: create and edit bound long bodies, and no PR body carries a closing word (Refs only)');
