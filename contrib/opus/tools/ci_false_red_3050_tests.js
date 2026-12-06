'use strict';
// Issue 3050 (Duet's Dec 6 queue audit, items 1, 3, 4 and 5): fewer false reds in CI.
// Replays the real commits the audit named with the real planner, and plants the opposite case for each change.
//   node contrib/opus/tools/ci_false_red_3050_tests.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const zlib = require('node:zlib');
const { execFileSync, spawnSync } = require('node:child_process');
const { BRANCH_WORKFLOWS, checkPlan, carriedBases, skipsWithoutPr, stackedHolds, workflowLag } = require('../../../tools/ci/plan');
const { carriesOnPurpose } = require('../../../tools/ci/pr_checks');
const { runBlock } = require('./workflow_patch_fixture');

const root = path.resolve(__dirname, '../../..');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ci-3050-'));
const python = process.platform === 'win32' ? 'python' : 'python3';
const bash = process.platform === 'win32' ? path.join(process.env.ProgramFiles, 'Git/bin/bash.exe') : 'bash';
const hashScript = 'tools/recipe/sheet_fixture_hash.py';
const fixtureDir = 'godot/fx/test/fixtures/';
const repo = 'rcbailey12/voidsworn';

// The real commits from the audit (full SHAs so a shallow checkout can fetch them).
const PIN_2975 = '77f2c509c5daf991ce0e3330bafd7dcbd450b23c';   // main just before #2975 merged (414b0fef0^1)
const HEAD_2975 = '15a225061a339f5801001d595894798d51657a3b';  // #2975's head: carries 2851 through two runner base merges
const OLD_CUT = '72d118f5803c81717cdcfc6ead97b02c32d9cf3a';    // the main commit #2975 was cut from (before the #2993 guard)
const PIN_NOW = 'fcbca24cdab4429d97c50ec2789725258cc40fca';    // main when issue 3050 started

const write = (file, contents) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, contents);
  return file;
};
const values = text => Object.fromEntries(text.trim().split(/\r?\n/).filter(Boolean)
  .map(line => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)]));

// The live workflows once Ryan's paste lands; until then the copies in contrib/opus/workflows/issue-3050/.
function workflow(name) {
  const live = path.join(root, '.github/workflows', name);
  const proposed = path.join(root, 'contrib/opus/workflows/issue-3050', name);
  const liveText = fs.existsSync(live) ? fs.readFileSync(live, 'utf8') : '';
  const pasted = name === 'checks.yml' ? liveText.includes('same_model_required') : Boolean(liveText);
  return (pasted ? liveText : fs.readFileSync(proposed, 'utf8')).replace(/\r\n/g, '\n');
}

function branchWorkflowList() {
  // Every workflow a branch push starts runs from the branch's own copy. The planner's list must name exactly those.
  const dir = path.join(root, '.github/workflows');
  const names = new Set([...fs.readdirSync(dir), ...fs.readdirSync(path.join(root, 'contrib/opus/workflows/issue-3050'))]
    .filter(name => name.endsWith('.yml')));
  const onBranchPush = [...names].filter(name => {
    const text = workflow(name);
    const on = text.split(/^on:\n/m)[1]?.split(/^\S/m)[0] || '';
    return /^ {2}push:/m.test(on) && !/^ {2}push:\n {4}branches: \[main\]/m.test(on);
  }).map(name => '.github/workflows/' + name).sort();
  assert.deepEqual(onBranchPush, [...BRANCH_WORKFLOWS].sort());
  assert.deepEqual(workflowLag(BRANCH_WORKFLOWS, ['.github/workflows/checks.yml']), ['.github/workflows/auto_pr.yml']);
  assert.deepEqual(workflowLag(['.github/workflows/stale_work.yml', 'tools/ci/plan.js'], []), [],
    'a main-only workflow or a tools/ci file never asks for main first: the merged tree already uses main\'s copy');
  console.log('PASS workflow list: the planner compares exactly the workflows a branch push runs (' + BRANCH_WORKFLOWS.join(', ') + ')');
}

function notes() {
  const body = ['Summary', '<!-- Carries #2851 on purpose -->', '```', 'Carries #2851 on purpose', '```', ''].join('\n');
  assert.equal(carriesOnPurpose(body, 'codex/issue-2851', '2851'), false, 'a comment or code block is not the Board\'s note');
  assert.equal(carriesOnPurpose(body + 'Carries #2851 on purpose.\n', 'codex/issue-2851', '2851'), true);
  assert.equal(carriesOnPurpose('carries origin/codex/issue-2851 on purpose', 'codex/issue-2851', '2851'), true);
  assert.equal(carriesOnPurpose('Carries #285 on purpose', 'codex/issue-2851', '2851'), false);
  const log = ['a'.repeat(40) + '\0Runner Base: origin/main', 'b'.repeat(40) + '\0Runner Base: origin/codex/issue-7',
    'c'.repeat(40) + '\0Runner Base: origin/codex/issue-7', 'd'.repeat(40) + '\0Runner Base: origin/opus/issue-9',
    'e'.repeat(40) + '\0Codex (issue #7): work'].join('\n');
  assert.deepEqual(carriedBases(log, 'codex/issue-9'), [{ base: 'codex/issue-7', sha: 'b'.repeat(40) }],
    'main and the job\'s own issue are not stacked bases');
  assert.deepEqual(stackedHolds(carriedBases(log, 'codex/issue-9'), '', () => []), [], 'a merged or closed base passes');
  assert.equal(skipsWithoutPr('claude/project-thread-x'), true);
  for (const branch of ['codex/issue-1', 'opus/issue-1', 'muse/x', 'neon/issue-1', 'work/issue-1', 'claude', 'other/x']) {
    assert.equal(skipsWithoutPr(branch), false, branch);
  }
  console.log('PASS notes: the "Carries #N on purpose" line, runner base parsing and the claude/ skip list');
}

// A blobless clone with the real history, the same layout CI gives the planner: a candidate and a trusted main.
function replayClone() {
  const origin = process.env.CI_3050_ORIGIN || execFileSync('git', ['-C', root, 'remote', 'get-url', 'origin'], { encoding: 'utf8' }).trim();
  const cwd = path.join(tmp, 'replay');
  const git = (...args) => execFileSync('git', ['-c', 'user.name=CI Fixture', '-c', 'user.email=ci@example.invalid',
    '-c', 'commit.gpgsign=false', ...args], { cwd, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'], timeout: 120000 }).trim();
  // A network hiccup must not turn into the false red this issue removes: try the fetch three times.
  for (let attempt = 1; ; attempt++) {
    try {
      fs.rmSync(cwd, { recursive: true, force: true });
      execFileSync('git', ['clone', '-q', '--filter=blob:none', '--no-checkout', '--depth=1', origin, cwd], { timeout: 120000 });
      git('fetch', '-q', '--no-tags', '--filter=blob:none', '--unshallow', 'origin', PIN_2975, HEAD_2975, OLD_CUT, PIN_NOW);
      break;
    } catch (error) {
      if (attempt === 3) throw error;
      console.log('fetch attempt ' + attempt + ' failed, retrying: ' + String(error.message).split('\n')[0]);
    }
  }
  git('sparse-checkout', 'set', 'tools/ci');
  return { cwd, git };
}

async function replays() {
  const { cwd, git } = replayClone();
  const trusted = path.join(tmp, 'trusted');
  const trust = sha => {
    if (fs.existsSync(trusted)) git('worktree', 'remove', '--force', trusted);
    git('worktree', 'add', '-q', '--no-checkout', '--detach', trusted, sha);
  };
  const candidate = sha => git('checkout', '-q', '--detach', sha);
  const prAt = (branch, sha, body = '') => ({ number: 1, state: 'open', body, base: { repo: { full_name: repo }, ref: 'main' },
    head: { repo: { full_name: repo }, ref: branch, sha } });
  const env = (branch, sha, event = 'push') => ({ GITHUB_REF: 'refs/heads/' + branch, GITHUB_REF_NAME: branch, GITHUB_SHA: sha,
    GITHUB_REPOSITORY: repo, GITHUB_EVENT_NAME: event });
  const original = process.cwd();
  process.chdir(cwd);
  try {
    // Item 3 and 4 together: #2975's real head against the main it merged into.
    trust(PIN_2975);
    candidate(HEAD_2975);
    const escorts = 'codex/issue-1412';
    const open2851 = { ...prAt('codex/issue-2851', '0'.repeat(40)), number: 2881 };
    const pulls2975 = body => (_, branch) => branch === escorts ? [prAt(escorts, HEAD_2975, body)] :
      branch === 'codex/issue-2851' ? [open2851] : [];
    await assert.rejects(checkPlan(env(escorts, HEAD_2975), { pulls: pulls2975(''), planRoot: trusted }), error => {
      assert.match(error.message, /Held: this branch carries codex\/issue-2851 \(runner base commit (d8636c4d43|e809cdbad7)\) while its PR #2881 is still open/);
      assert.match(error.message, /"Carries #2851 on purpose"/);
      assert.match(error.message, /Take main first: main changed \.github\/workflows\/checks\.yml/,
        '#2975 also ran the pre-#2993 checks.yml, which is why its A16 guard never fired');
      return true;
    });
    console.log('PASS #2975 replay (15a225061a on 77f2c509c5): held for carrying open codex/issue-2851, and told to take main first');
    // The same head once the 2851 PR is no longer open, or with the Board's note, is only asked to take main first.
    for (const [label, body, pulls] of [['2851 merged', '', (_, branch) => branch === escorts ? [prAt(escorts, HEAD_2975)] : []],
      ['Board note', 'Carries #2851 on purpose', pulls2975('Carries #2851 on purpose')]]) {
      await assert.rejects(checkPlan(env(escorts, HEAD_2975), { pulls, planRoot: trusted }), error => {
        assert.doesNotMatch(error.message, /Held:/, label);
        assert.match(error.message, /^Take main first/, label);
        return true;
      }, label + body);
    }

    // Item 4: a branch cut from 72d118f58 against today's main, a branch from today's main, and one that edits checks.yml.
    trust(PIN_NOW);
    const branch = 'codex/issue-3050';
    const commitOn = (parent, tree) => git('commit-tree', tree || parent + '^{tree}', '-p', parent, '-m', 'branch work');
    const plan = sha => checkPlan(env(branch, sha), { pulls: () => [prAt(branch, sha)], planRoot: trusted });
    const old = commitOn(OLD_CUT);
    candidate(old);
    await assert.rejects(plan(old), /^Error: Take main first: main changed \.github\/workflows\/checks\.yml after this branch was cut/);
    console.log('PASS 72d118f58 replay: a branch cut from it fails "Take main first" against main ' + PIN_NOW.slice(0, 10));
    const fresh = commitOn(PIN_NOW);
    candidate(fresh);
    assert.equal((await plan(fresh)).outputs.pr_head_sha, fresh, 'a branch from current main passes');
    const index = path.join(tmp, 'edit.index');
    const gitIndex = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8', env: { ...process.env, GIT_INDEX_FILE: index } }).trim();
    gitIndex('read-tree', OLD_CUT);
    const edited = git('show', OLD_CUT + ':.github/workflows/checks.yml') + '\n# a branch that edits its own checks.yml\n';
    const blob = execFileSync('git', ['hash-object', '-w', '--stdin'], { cwd, input: edited, encoding: 'utf8' }).trim();
    gitIndex('update-index', '--cacheinfo', '100644,' + blob + ',.github/workflows/checks.yml');
    const ownEdit = commitOn(OLD_CUT, gitIndex('write-tree'));
    candidate(ownEdit);
    assert.equal((await plan(ownEdit)).outputs.pr_head_sha, ownEdit, 'a branch that edits checks.yml itself passes');
    console.log('PASS take main first: a branch from current main and a branch that edits checks.yml itself both pass');

    // Item 5: a claude/ push with no PR skips (no red); the job branch at the same commit still runs full checks.
    candidate(fresh);
    const worker = 'claude/project-thread-3050test';
    let waits = 0;
    const skipped = await checkPlan(env(worker, fresh), { pulls: () => [], wait: async () => { waits++; }, planRoot: trusted });
    assert.equal(waits, 11, 'the claude/ push still waits the full minute for a PR');
    assert.equal(skipped.outputs.eligible, false);
    assert.equal(skipped.outputs.run_standing, false);
    assert.match(skipped.notes[0], /claude\/ branch without a PR skips its checks: nothing failed and nothing passed/);
    const job = 'codex/issue-3050';
    const full = await checkPlan(env(job, fresh), { pulls: () => [prAt(job, fresh)], planRoot: trusted });
    assert.equal(full.outputs.eligible, true);
    assert.equal(full.outputs.pr_head_sha, fresh);
    const late = await checkPlan(env(worker, fresh), { pulls: () => [prAt(worker, fresh)], planRoot: trusted });
    assert.equal(late.outputs.pr_head_sha, fresh, 'the rerun after the PR opens gets the real checks');
    const manual = await checkPlan(env(worker, fresh, 'workflow_dispatch'), { pulls: () => [], planRoot: trusted });
    assert.equal(manual.outputs.eligible, true, 'a hand-started run with no PR still fails red at All checks');
    assert.equal(manual.outputs.pr_head_sha, '');
    const orphan = await checkPlan(env(job, fresh), { pulls: () => [], wait: async () => {}, planRoot: trusted });
    assert.equal(orphan.outputs.eligible, true, 'a job branch with no PR still fails red: auto_pr retries it');
    console.log('PASS claude/ no-PR skip: skipped with a note after the wait; the codex/ branch at the same commit runs full checks');
  } finally {
    process.chdir(original);
  }
  const retry = spawnSync(process.execPath, [path.join(root, 'tools/ci/late_pr_retry.js'), '--self-test'], { encoding: 'utf8', timeout: 30000 });
  assert.equal(retry.status, 0, retry.stdout + retry.stderr);
  assert.match(retry.stdout, /PASS: claude\/ push skipped without a PR/);
  const late = workflow('late_claude_pr.yml');
  assert.match(late, /^ {2}pull_request_target:\n {4}types: \[opened, reopened\]/m);
  assert.match(late, /startsWith\(github\.event\.pull_request\.head\.ref, 'claude\/'\) && github\.event\.pull_request\.head\.repo\.full_name == github\.repository/);
  assert.match(late, /ref: main\n +sparse-checkout: tools\/ci\n +persist-credentials: false/);
  assert.equal((late.match(/uses: actions\/checkout@v4/g) || []).length, 1, 'never checks out the PR head');
  assert.doesNotMatch(late, /run:[^\n]*\$\{\{/, 'PR values reach the shell through env only');
  assert.match(late, /run: node tools\/ci\/late_pr_retry\.js "\$REPO" "\$BRANCH" "\$SHA" "\$PR"/);
  assert.match(workflow('checks.yml'), /name: All checks\n +if: [^\n]+needs\.changes\.outputs\.eligible != 'false'/,
    'a skipped plan skips All checks rather than failing it');
  console.log('PASS late claude/ PR: opening the PR reruns the skipped push run once (late_pr_retry.js self-test and workflow)');
}

function a16Steps() {
  const checks = workflow('checks.yml');
  const record = runBlock(checks, 'Is the A16 fixture record fresh?', 10);
  const compareStep = runBlock(checks, 'Compare the fresh bake with the committed model (stale record only)', 10);
  assert.match(checks, /- name: Bake A16 fresh[^\n]*\n +if: steps\.record\.outputs\.state == 'stale'/);
  assert.match(checks, /SAME_MODEL_REQUIRED: \$\{\{ steps\.record\.outputs\.same_model_required \}\}/);
  // Copy the real hashed inputs, fixture and record, then make kit.py stale by text only: the #2972 and #3046 case.
  const cwd = path.join(tmp, 'a16');
  const files = execFileSync(python, ['-B', hashScript, '--files'], { cwd: root, encoding: 'utf8' }).trim().split(/\r?\n/);
  for (const file of [hashScript, ...files, 'godot/rules/data/tables.json', fixtureDir + 'C19_51_unbaked.sheet.txt',
    fixtureDir + 'C19_51_unbaked.glb.gz']) {
    write(path.join(cwd, file), fs.readFileSync(path.join(root, file)));
  }
  const runnerTemp = path.join(tmp, 'runner');
  const bake = path.join(runnerTemp, 'a16', 'C19_51_unbaked.glb.gz');
  const run = (body, { ref = 'refs/heads/codex/issue-3050', required = false, sameRequired = '' } = {}) => {
    const out = write(path.join(tmp, 'out.txt'), '');
    const summary = write(path.join(tmp, 'summary.txt'), '');
    const shellPath = p => p.replace(/\\/g, '/');
    const r = spawnSync(bash, ['-e', '-c', `python3() { command ${python} -B "$@"; }\n${body}`], {
      cwd, encoding: 'utf8', timeout: 120000,
      env: { ...process.env, GITHUB_REF: ref, REQUIRE_FRESH_A16: String(required), SAME_MODEL_REQUIRED: sameRequired,
        RUNNER_TEMP: shellPath(runnerTemp), GITHUB_OUTPUT: shellPath(out), GITHUB_STEP_SUMMARY: shellPath(summary) },
    });
    assert.ifError(r.error);
    return { status: r.status, out: values(fs.readFileSync(out, 'utf8')), log: r.stdout + r.stderr };
  };
  assert.deepEqual(run(record, { required: true }).out, { state: 'fresh' });
  fs.appendFileSync(path.join(cwd, 'tools/blender/build_sheets/kit.py'), '\n# a text-only edit: the model bytes do not move\n');
  for (const [label, opts] of [['input-changing branch', { required: true }], ['main', { ref: 'refs/heads/main' }]]) {
    const stale = run(record, opts);
    assert.equal(stale.status, 0, stale.log);
    assert.deepEqual(stale.out, { state: 'stale', same_model_required: 'true' }, label + ' bakes and compares instead of failing');
  }
  assert.deepEqual(run(record).out, { state: 'stale' }, 'an unrelated branch keeps the plain temporary bake');
  // The bake itself runs on GitHub (Blender). Here a byte-identical GLB stands in for it, then a changed one.
  const glb = zlib.gunzipSync(fs.readFileSync(path.join(cwd, fixtureDir, 'C19_51_unbaked.glb.gz')));
  write(bake, zlib.gzipSync(glb, { level: 1 }));
  const same = run(compareStep, { sameRequired: 'true' });
  assert.equal(same.status, 0, same.log);
  assert.match(same.log, /MODEL SAME: the fresh A16 bake is byte-identical/);
  assert.match(same.log, /::notice::A16 model unchanged: only the fixture record's digest line is stale/);
  const changed = Buffer.from(glb);
  changed[changed.length - 1] ^= 1;
  write(bake, zlib.gzipSync(changed));
  const fail = run(compareStep, { sameRequired: 'true' });
  assert.equal(fail.status, 1, fail.log);
  assert.match(fail.log, /MODEL CHANGED/);
  assert.match(fail.log, /::error::The A16 model changed and its fixture record is stale/);
  assert.equal(run(compareStep, { sameRequired: '' }).status, 0, 'an unrelated branch only reports a changed model');
  fs.rmSync(bake);
  assert.equal(run(compareStep, { sameRequired: 'true' }).status, 1, 'a missing bake never passes');
  console.log('PASS A16 compare: a stale record with a byte-identical model passes with a note on main and on the ' +
    'input-changing branch; a changed model still fails there');
}

(async () => {
  try {
    branchWorkflowList();
    notes();
    a16Steps();
    await replays();
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
