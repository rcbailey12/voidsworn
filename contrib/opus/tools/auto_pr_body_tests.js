'use strict';
// Issue 1098: exercise both real workflow paths with a fake gh that enforces the body limit.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { planTexts } = require('./workflow_patch_fixture');
const { routes } = require('../../../tools/ci/plan');
const { shouldCheckBranch, findOpenBuildPrForBranch } = require('../../../tools/ci/pr_dedup');

const workflow = planTexts().get('auto_pr.yml');
const duet = /^  workflow_dispatch:/m.test(workflow);
const run = /^        run: \|\r?\n((?: {10}[^\n]*\n|\r?\n)*)/m.exec(workflow);
assert.ok(run, 'auto_pr.yml is missing its Bash step');
const step = run[1].replace(/\r\n/g, '\n').replace(/^ {10}/gm, '');
const windows = process.platform === 'win32';
const bash = windows ? path.join(process.env.ProgramFiles, 'Git', 'bin', 'bash.exe') : 'bash';
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'auto-pr-1098-'));
fs.mkdirSync(path.join(tmp, 'trusted-main/tools/ci'), { recursive: true });
fs.copyFileSync(
  path.join(__dirname, '../../../tools/ci/pr_dedup.js'),
  path.join(tmp, 'trusted-main/tools/ci/pr_dedup.js')
);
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
  '    "--paginate --slurp repos/example/voidsworn/pulls?state=open&per_page=100")',
  '      if [ "${OPEN_PRS_FAIL:-0}" = 1 ]; then echo "fixture API error" >&2; return 1; fi',
  '      if [ -n "${OPEN_PRS_FILE:-}" ]; then cat "$OPEN_PRS_FILE"; else echo "[[]]"; fi ;;',
  '    "--paginate --slurp repos/example/voidsworn/issues/"*"/comments?per_page=100")',
  '      if [ "${COMMENTS_FAIL:-0}" = 1 ]; then echo "fixture comments API error" >&2; return 1; fi',
  '      if [ -n "${COMMENTS_FILE:-}" ] && [ -f "$COMMENTS_FILE" ]; then cat "$COMMENTS_FILE"; else echo "[[]]"; fi ;;',
  '    "-X POST repos/example/voidsworn/issues/"*"/comments")',
  '      [ "$body_arg" = notice.md ] && [ "${!#}" = --silent ] || return 2',
  '      if [ "${COMMENT_POST_FAIL:-0}" = 1 ]; then echo "fixture comment POST error" >&2; return 1; fi',
  '      local target_pr="${4#repos/example/voidsworn/issues/}"',
  '      target_pr="${target_pr%/comments}"',
  '      if [ -n "${POSTED_COMMENT_FILE:-}" ]; then cp "$body_arg" "$POSTED_COMMENT_FILE"; fi',
  '      if [ -n "${POSTED_PR_FILE:-}" ]; then printf "%s\\n" "$target_pr" >> "$POSTED_PR_FILE"; fi',
  '      echo "sent comment $target_pr" >&2 ;;',
  '    "repos/example/voidsworn/issues/1098 --jq .title") echo "Fixture title" ;;',
  '    "repos/example/voidsworn/issues/3055 --jq .title") echo "Battle stage alive" ;;',
  '    "repos/example/voidsworn/issues/3139 --jq .title") echo "Meridian death" ;;',
  '    "repos/example/voidsworn/issues/3374 --jq .title") echo "Eclipse plating" ;;',
  '    "repos/example/voidsworn/issues/3503 --jq .title") echo "Child fix under Meridian death" ;;',
  '    "repos/example/voidsworn/issues/3512 --jq .title") echo "Prevent duplicate auto_pr PRs" ;;',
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
      GITHUB_OUTPUT: path.join(tmp, 'github_output.txt'),
      GITHUB_STEP_SUMMARY: path.join(tmp, 'github_summary.txt'), ...extra },
  });
}

function send(action, message, head = branch, existingBody = '', dispatch = false) {
  fs.rmSync(path.join(tmp, 'created'), { force: true });
  fs.writeFileSync(path.join(tmp, 'github_output.txt'), '');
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

// R594 (issue 4361): the marker is line 1 of every body and the generated text sits in its own block after the notes.
const marker = '<!-- kept on refresh: notes and evidence below -->';
const blockStart = '<!-- auto_pr generated text: replaced on each push, write notes outside this block -->';
const blockEnd = '<!-- auto_pr generated text ends -->';
const framed = (generated, notes = '') => `${marker}\n${notes ? notes + '\n\n' : ''}${blockStart}\n${generated}${blockEnd}\n`;

const notice = count => `(${count} check lines cut. Full log is in the head commit message.)`;

for (const action of ['create', 'edit']) {
  const long = messageWithChecks(70000);
  const footer = action === 'create'
    ? `Opened automatically from branch ${branch}. The Board reviews and merges.\n`
    : `Refreshed from the latest push to branch ${branch}. The Board reviews and merges.\n`;
  assert.equal(send(action, long.message), framed(`\n${report}\n\n${checks}` +
    [...long.log.slice(0, 40), notice(40), ...long.log.slice(-40)].join('\n') +
    afterChecks + '\n\n' + footer));

  const short = messageWithChecks(64000).message;
  assert.equal(send(action, short), framed(short.slice(title.length + 1) + '\n\n' + footer));

  const plain = `${title}\n\n${report}\n\n${'\u{1f525}'.repeat(33000)}\n\nRefs #1098`;
  const cut = send(action, plain);
  const cutNotice = '\n\n(Report cut to fit. Full text is in the head commit message.)\n\n';
  assert.ok(cut.includes(cutNotice));
  assert.ok(cut.startsWith(framed('').slice(0, -blockEnd.length - 1)));
  assert.ok(plain.slice(title.length + 1).startsWith(cut.split(blockStart + '\n')[1].split(cutNotice)[0]));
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
const refreshed = notes => framed(`\n${report}\n\n${refreshFooter}\n\nRefs #1098\n`, notes);
// A body from before R594: no block, ending in the workflow's own line. The text above that line may be a hand note, so it stays.
const older = text => `${text}\n\nOpened automatically from branch ${branch}. The Board reviews and merges.\n`;
assert.equal(send('edit', refreshMessage, branch, older('Older report\n\nRefs #1098\nCloses #727')),
  refreshed('Older report\n\nRefs #1098\nRefs #727'), 'keep Refs for this issue');
assert.equal(send('edit', `${refreshMessage}\n\nFIXES: #1098\nCloses #727`, branch, 'Refs #1098'),
  framed(`\n${report}\n\nRefs #1098\nRefs #727\n\n${refreshFooter}\n`, 'Refs #1098'), 'every closing word in the report becomes Refs');
for (const old of ['Closes #1098', 'Refs #1098\nFIXES: #1098', 'Older report', 'Older report\n\nRefs #10980']) {
  assert.equal(send('edit', refreshMessage, branch, older(old)), refreshed(old.replace(/Closes|FIXES:/, 'Refs')), 'a refresh never adds a closing word: ' + old);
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
  assert.equal(routes('muse/folder/branch').auto_pr, false, 'the route job rejects a nested branch even on dispatch');
  fs.writeFileSync(event, JSON.stringify({ head_commit: { message: refreshMessage } }));
  const zero = launch('create', branch, '', { AHEAD: '0' });
  assert.equal(zero.status, 0, zero.stderr);
  assert.match(zero.stdout, /has no commits ahead of main/);
  assert.doesNotMatch(zero.stdout, /sent create/);
  const merged = launch('edit', branch, 'Previous report', { HEAD_PARENTS: '2' });
  assert.equal(merged.status, 0, merged.stderr);
  assert.match(merged.stdout, /is a merge commit: PR 42 text kept/);
  assert.doesNotMatch(merged.stdout, /sent edit/);
  const note = 'Board note '.repeat(500);
  const kept = send('edit', messageWithChecks(70000).message, branch, older('').trimStart() + '\n' + marker + '\n' + note + '\n');
  assert.ok(kept.startsWith(`${marker}\n${note}\n\n${blockStart}\n`), 'keep the complete note even when the new report has to be cut');
  assert.ok(!kept.includes('Opened automatically'), 'the old footer goes');
  assert.equal(send('edit', refreshMessage, branch, kept), framed(`\n${report}\n\n${refreshFooter}\n\nRefs #1098\n`, note),
    'repeated refresh must not add blank lines');

  // Issue 4361: create, then refresh again and again. Line 1 never moves, the newest report replaces the last one, and
  // each hand edit survives wherever it was typed. PRs 4343 and 4344 each lost a review round to a marker on line 4.
  const handNotes = '## Evidence\n\n- Ran the checks.\n\n\`\`\`\nPASS 12 of 12\n\`\`\`';
  let live = send('create', `${title}\n\nReport 0`);
  assert.equal(live.split('\n')[0], marker, 'create puts the marker on line 1');
  live = live.replace(marker + '\n', marker + '\n' + handNotes + '\n\n');
  for (let i = 1; i <= 4; i++) {
    live = send('edit', `${title}\n\nReport ${i}`, branch, live);
    assert.equal(live, framed(`\nReport ${i}\n\n${refreshFooter}\n\nRefs #1098\n`, handNotes), 'refresh ' + i);
  }
  assert.equal(send('edit', `${title}\n\nReport 4`, branch, live), live, 'the same push twice changes nothing');
  // GitHub's web editor saves CRLF.
  assert.equal(send('edit', `${title}\n\nReport 4`, branch, live.replace(/\n/g, '\r\n')), live, 'CRLF bodies refresh the same way');
  const next = framed(`\nReport 5\n\n${refreshFooter}\n\nRefs #1098\n`, handNotes + '\n\nLate note');
  assert.equal(send('edit', `${title}\n\nReport 5`, branch, live + '\nLate note\n'), next, 'a note typed after the block is kept');
  assert.equal(send('edit', `${title}\n\nReport 5`, branch, next.slice(marker.length + 1)), next, 'a deleted marker comes back');
  const above = send('edit', `${title}\n\nReport 5`, branch, 'Typed above\n\n' + live);
  assert.ok(above.startsWith(marker + '\nTyped above\n'), 'text typed above the marker moves under it');
  for (const lost of [blockStart, blockEnd]) {
    const mended = send('edit', `${title}\n\nReport 5`, branch, live.replace(lost + '\n', ''));
    assert.ok(mended.startsWith(marker + '\n' + handNotes), 'a broken block never costs the notes');
    assert.ok(mended.includes('Report 4') && mended.includes('Report 5'));
    assert.equal(mended.split(blockStart).length, 2);
    assert.equal(mended.split(blockEnd).length, 2);
  }
  // Bodies from before this change.
  for (const [name, body, notes = handNotes] of [
    ['hand-written, no marker', handNotes],
    ['hand-written above a marker', handNotes + '\n\n' + marker],
    ['hand-written under a marker on line 1', marker + '\n' + handNotes],
    ['footer above the marker', older('').trimStart() + '\nRefs #1098\n\n' + marker + '\n' + handNotes],
    ['footer, then a note with no marker', older('').trimStart() + '\nRefs #1098\n\n' + handNotes],
    // R1 on PR 4364: the marker is on line 7 and a person typed line 1 above the old report. Both stay.
    ['a note typed above the old report', older('Hand note: keep me\n\nOld report') + '\nRefs #1098\n' + marker + '\n' + handNotes,
      'Hand note: keep me\n\nOld report\n\n' + handNotes],
    ['a note typed between the footer and the marker', older('Old report') + '\nRefs #1098\n\nTyped here\n\n' + marker + '\n' + handNotes,
      'Old report\n\nTyped here\n\n' + handNotes],
    ['a cut report above the marker', 'Old report\n\n(Report cut to fit. Full text is in the head commit message.)\n\nRefs #1098\n\n' + marker + '\n' + handNotes,
      'Old report\n\n' + handNotes],
  ]) {
    const migrated = framed(`\nReport 1\n\n${refreshFooter}\n\nRefs #1098\n`, notes);
    assert.equal(send('edit', `${title}\n\nReport 1`, branch, body), migrated, name);
    assert.equal(send('edit', `${title}\n\nReport 1`, branch, migrated), migrated, name + ', second refresh');
  }
  // A report that quotes the marker lines cannot move line 1 or end its own block early.
  const quoting = `${title}\n\nBefore\n${blockEnd}\n${marker}\n${blockStart}\nAfter`;
  const quoted = send('edit', quoting, branch, live);
  assert.equal(quoted, framed(`\nBefore\nAfter\n\n${refreshFooter}\n\nRefs #1098\n`, handNotes));
  assert.equal(send('edit', quoting, branch, quoted), quoted);
  // Kept notes follow the same rule as the report: Refs, never a closing word.
  assert.equal(send('edit', `${title}\n\nReport 1`, branch, marker + '\nNote. Closes #727'),
    framed(`\nReport 1\n\n${refreshFooter}\n\nRefs #1098\n`, 'Note. Refs #727'));
  console.log('PASS auto_pr marker: line 1 on create and repeated refreshes, notes kept, old and broken bodies recovered');
  console.log('PASS auto_pr handoff: dispatch, invalid branch and zero-ahead guards, merge-main text, and kept notes');
}

// Issue 3512: duplicate-PR guard and canonical PR notice comments for branches carrying an issue number N.
{
  const openPrsPath = path.join(tmp, 'fixture-open-prs.json');
  const commentsPath = path.join(tmp, 'fixture-comments.json');
  const postedCommentPath = path.join(tmp, 'posted-comment.md');
  const postedPrPath = path.join(tmp, 'posted-pr.txt');
  const summaryPath = path.join(tmp, 'github_summary.txt');
  const outputPath = path.join(tmp, 'github_output.txt');
  const makePr = (number, headRef, prTitle, extra = {}) => ({
    number,
    state: 'open',
    draft: false,
    html_url: `https://github.com/example/voidsworn/pull/${number}`,
    title: prTitle,
    head: { ref: headRef, repo: { full_name: 'example/voidsworn' } },
    ...extra,
  });
  const runCase = (head, pages, extra = {}) => {
    const { commentsPages = [[]], ...envExtra } = extra;
    fs.rmSync(path.join(tmp, 'created'), { force: true });
    fs.rmSync(postedCommentPath, { force: true });
    fs.rmSync(postedPrPath, { force: true });
    fs.writeFileSync(outputPath, '');
    fs.writeFileSync(summaryPath, '');
    fs.writeFileSync(event, JSON.stringify({ head_commit: { message: refreshMessage } }));
    fs.writeFileSync(openPrsPath, JSON.stringify(pages));
    fs.writeFileSync(commentsPath, JSON.stringify(commentsPages));
    const r = launch('create', head, '', {
      OPEN_PRS_FILE: openPrsPath,
      COMMENTS_FILE: commentsPath,
      POSTED_COMMENT_FILE: postedCommentPath,
      POSTED_PR_FILE: postedPrPath,
      ...envExtra,
    });
    assert.ifError(r.error);
    return {
      result: r,
      out: fs.readFileSync(outputPath, 'utf8'),
      summary: fs.readFileSync(summaryPath, 'utf8'),
      comment: fs.existsSync(postedCommentPath) ? fs.readFileSync(postedCommentPath, 'utf8') : '',
      commentedPrs: fs.existsSync(postedPrPath) ? fs.readFileSync(postedPrPath, 'utf8').trim().split(/\r?\n/).filter(Boolean) : [],
    };
  };

  // (a) Brand-new issue opens PR even when other issues, prefix-colliding numbers, fork PRs, or look PRs are open.
  const unrelatedPages = [[
    makePr(3001, 'codex/issue-35120', 'Issue 35120: Prefix collision'),
    makePr(3002, 'claude/project-thread-xyz', 'Issue 35120: Prefix collision on claude'),
    makePr(3003, 'neon/issue-3512', 'Issue 3512: Fork spoof', { head: { ref: 'neon/issue-3512', repo: { full_name: 'outsider/voidsworn' } } }),
    makePr(3501, 'neon/issue-3512-look-r1', 'Issue 3512: Prevent duplicate auto_pr PRs [look-r1 arm]'),
    makePr(3502, 'claude/project-thread-old', 'Issue 3512: Review [look arm]'),
  ]];
  const brandNew = runCase('neon/issue-3512', unrelatedPages);
  assert.equal(brandNew.result.status, 0, brandNew.result.stdout + brandNew.result.stderr);
  assert.match(brandNew.result.stderr, /^sent create$/m, 'brand-new issue opens PR');
  assert.match(brandNew.out, /^opened=42$/m, 'brand-new issue hands PR to late-pr');
  assert.deepEqual(brandNew.commentedPrs, [], 'brand-new issue posts no skip comment');

  // (a2) Different-issue child branch (neon/issue-3503) still opens its own PR while parent issue #3139 has an open PR.
  const parentOpenPages = [[
    makePr(3204, 'claude/project-thread-91x2ho', 'Issue 3139 run 1: Meridian death at the Sunward standard', { draft: true }),
    makePr(3300, 'codex/issue-3139', 'Issue 3139: Meridian death'),
    makePr(3509, 'neon/issue-3503-look', 'Issue 3503: Child look record [look arm]'),
  ]];
  const distinctChild = runCase('neon/issue-3503', parentOpenPages);
  assert.equal(distinctChild.result.status, 0, distinctChild.result.stdout + distinctChild.result.stderr);
  assert.match(distinctChild.result.stderr, /^sent create$/m, 'different-issue child branch opens its own PR');
  assert.match(distinctChild.out, /^opened=42$/m, 'different-issue child hands PR to late-pr');
  assert.deepEqual(distinctChild.commentedPrs, [], 'different-issue child posts no skip comment on parent PR');

  // (b1) Open build PR matched by branch name (even if title was edited) skips duplicate on neon/issue-N, -r5, and -eclipse,
  // and posts one notice comment naming the pushed branch and exact head SHA on the canonical PR.
  const branchOpenPages = [[
    makePr(3386, 'codex/issue-3055', 'Edited title without issue prefix'),
    makePr(3506, 'neon/issue-3055-r4', 'Issue 3055: newer duplicate'),
  ]];
  let firstPostedComment = '';
  for (const pushed of ['neon/issue-3055', 'neon/issue-3055-r5', 'neon/issue-3055-eclipse']) {
    const skipped = runCase(pushed, branchOpenPages);
    assert.equal(skipped.result.status, 0, pushed + '\n' + skipped.result.stdout + skipped.result.stderr);
    assert.doesNotMatch(skipped.result.stdout + skipped.result.stderr, /sent create/, pushed + ': must skip duplicate');
    assert.equal(skipped.out.trim(), '', pushed + ': skipped duplicate must not trigger late-pr');
    assert.deepEqual(skipped.commentedPrs, ['3386'], pushed + ': posts notice on earliest canonical PR #3386');
    assert.ok(skipped.comment.includes(pushed), pushed + ': notice names pushed branch');
    assert.ok(skipped.comment.includes(pushSha), pushed + ': notice names exact pushed head SHA');
    assert.ok(skipped.comment.includes('issue #3055'), pushed + ': notice names issue #3055');
    assert.doesNotMatch(skipped.comment, /\b(close[sd]?|fix(e[sd])?|resolve[sd]?):?\s+#\d/i, pushed + ': no closing words in notice');
    assert.ok(!/[\u2013\u2014]/.test(skipped.comment), pushed + ': no em or en dashes in notice');
    assert.match(skipped.result.stdout, /Posted skip notice on PR #3386/, pushed);
    assert.match(skipped.result.stdout, /Skipped duplicate PR.*#3386.*https:\/\/github\.com\/example\/voidsworn\/pull\/3386/, pushed);
    assert.match(skipped.summary, /Skipped duplicate PR.*#3386.*https:\/\/github\.com\/example\/voidsworn\/pull\/3386/, pushed);
    assert.match(skipped.summary, new RegExp(pushSha), pushed + ': summary names pushed head sha');
    if (pushed === 'neon/issue-3055') firstPostedComment = skipped.comment;
  }

  // (b1-dedup) Re-running for the exact same branch+SHA skips posting a duplicate comment; a new SHA posts a fresh notice.
  const repeatSameSha = runCase('neon/issue-3055', branchOpenPages, {
    commentsPages: [
      [{ id: 1, body: 'Earlier review comment' }],
      [{ id: 2, body: firstPostedComment }],
    ],
  });
  assert.equal(repeatSameSha.result.status, 0, repeatSameSha.result.stdout + repeatSameSha.result.stderr);
  assert.doesNotMatch(repeatSameSha.result.stdout + repeatSameSha.result.stderr, /sent create|sent comment/);
  assert.deepEqual(repeatSameSha.commentedPrs, [], 'duplicate notice comment skipped for same branch+SHA');
  assert.match(repeatSameSha.result.stdout, /Skip notice already present on PR #3386/);

  const newerSha = '3333333333333333333333333333333333333333';
  const repeatNewSha = runCase('neon/issue-3055', branchOpenPages, {
    GITHUB_SHA: newerSha,
    commentsPages: [[{ id: 2, body: firstPostedComment }]],
  });
  assert.equal(repeatNewSha.result.status, 0, repeatNewSha.result.stdout + repeatNewSha.result.stderr);
  assert.deepEqual(repeatNewSha.commentedPrs, ['3386'], 'new SHA on skipped branch posts a fresh notice comment');
  assert.ok(repeatNewSha.comment.includes(newerSha), 'fresh notice names the new SHA');

  // (b2) Open claude/* draft build PR matched by "Issue N run K:" title prefix on page 2 skips duplicate and comments on #3204.
  const claudePages = [
    [makePr(3100, 'codex/issue-9999', 'Issue 9999: Unrelated page 1 PR')],
    [makePr(3204, 'claude/project-thread-91x2ho', 'Issue 3139 run 1: Meridian death at the Sunward standard', { draft: true })],
  ];
  const claudeSkipped = runCase('neon/issue-3139', claudePages);
  assert.equal(claudeSkipped.result.status, 0, claudeSkipped.result.stdout + claudeSkipped.result.stderr);
  assert.doesNotMatch(claudeSkipped.result.stdout + claudeSkipped.result.stderr, /sent create/);
  assert.equal(claudeSkipped.out.trim(), '');
  assert.deepEqual(claudeSkipped.commentedPrs, ['3204'], 'notice posted on canonical claude draft PR #3204');
  assert.ok(claudeSkipped.comment.includes('neon/issue-3139') && claudeSkipped.comment.includes(pushSha));
  assert.match(claudeSkipped.summary, /#3204.*https:\/\/github\.com\/example\/voidsworn\/pull\/3204.*claude\/project-thread-91x2ho/);

  // (b3) API failures or malformed paginated payloads fail closed without opening a duplicate PR.
  const apiFail = runCase('neon/issue-3055', [[]], { OPEN_PRS_FAIL: '1' });
  assert.notEqual(apiFail.result.status, 0, 'API failure must fail closed');
  assert.doesNotMatch(apiFail.result.stdout + apiFail.result.stderr, /sent create/);
  const badPayload = runCase('neon/issue-3055', [{ message: 'unexpected object' }]);
  assert.notEqual(badPayload.result.status, 0, 'malformed paginated response must fail closed');
  assert.doesNotMatch(badPayload.result.stdout + badPayload.result.stderr, /sent create/);
  const commentsFail = runCase('neon/issue-3055', branchOpenPages, { COMMENTS_FAIL: '1' });
  assert.notEqual(commentsFail.result.status, 0, 'comments API failure must fail closed');
  assert.doesNotMatch(commentsFail.result.stdout + commentsFail.result.stderr, /sent create|sent comment/);
  const badComments = runCase('neon/issue-3055', branchOpenPages, { commentsPages: [{ message: 'bad comments' }] });
  assert.notEqual(badComments.result.status, 0, 'malformed comments payload must fail closed');
  assert.doesNotMatch(badComments.result.stdout + badComments.result.stderr, /sent create|sent comment/);
  const postFail = runCase('neon/issue-3055', branchOpenPages, { COMMENT_POST_FAIL: '1' });
  assert.notEqual(postFail.result.status, 0, 'comment POST failure must fail closed');
  assert.doesNotMatch(postFail.result.stdout + postFail.result.stderr, /sent create/);

  // (c) Routing rejects look records before the write step, even without an open work PR.
  const buildOpenPages = [[
    makePr(3378, 'codex/issue-3374', 'Issue 3374: Eclipse plating'),
  ]];
  for (const lookBranch of [
    'neon/issue-3374-look',
    'neon/issue-3374-look-r4',
    'neon/issue-3374-r4-look',
    'neon/issue-3374-death-look-r5',
    'neon/issue-3374-clips-look',
    'work/issue-3374-r4_LOOK2',
  ]) {
    assert.equal(routes(lookBranch).auto_pr, false, lookBranch);
    assert.equal(shouldCheckBranch(lookBranch), true, lookBranch + ' has no dedup exemption');
    assert.equal(findOpenBuildPrForBranch(lookBranch, buildOpenPages.flat()).number, 3378);
  }
  for (const branch of ['neon/issue-3374', 'neon/issue-3374-audit', 'neon/issue-3374-lookout']) {
    assert.equal(routes(branch).auto_pr, true, branch);
  }
  for (const clips of ['neon/issue-3374-clips', 'neon/issue-3374-clips-1']) {
    assert.equal(routes(clips).auto_pr, true, clips);
    const result = runCase(clips, buildOpenPages);
    assert.equal(result.result.status, 0, clips + '\n' + result.result.stdout + result.result.stderr);
    assert.match(result.result.stderr, /^sent create$/m);
    assert.match(result.out, /^opened=42$/m);
    assert.deepEqual(result.commentedPrs, []);
  }

  // (d) muse/wip-* opt-out remains intact.
  assert.equal(routes('muse/wip-experiment').auto_pr, false, 'muse/wip-* keeps opt-out');
  console.log('PASS auto_pr duplicate guard: new and child issues open, duplicates get one notice, looks retired, clips open, API errors fail closed');
}

fs.rmSync(tmp, { recursive: true, force: true });
console.log('PASS auto_pr_body_tests: create and edit bound long bodies, and no PR body carries a closing word (Refs only)');
