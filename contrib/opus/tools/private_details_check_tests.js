'use strict';
// Issue 3831: fixtures for private_details_check. Phrases are built from parts so this file passes its own check.

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { scanText, diffBase, LICENCE_FILE } = require('./private_details_check');

const at = '@';
const email = 'someone.example' + at + 'gmail' + '.com';
const signedIn = 'signed ' + 'in as';
const google = 'Continue ' + 'with Google';
const rules = text => scanText(text).map(h => `${h.line}:${h.rule}`);

// Each rule fails.
assert.deepEqual(rules(`Reviewer: Gemini, ${signedIn} A Person.`), ['1:account-line']);
assert.deepEqual(rules(`Logged ${'in as'} someone`), ['1:account-line']);
assert.deepEqual(rules(`Sign-in ${'completed as'} someone`), ['1:account-line']);
assert.deepEqual(rules(`Grok signed in via ${google}.`), ['1:account-line']);
assert.deepEqual(rules(`ok\ncontact ${email}`), ['2:personal-email']);
assert.deepEqual(rules('mail ' + 'a.b' + at + 'outlook' + '.com.br'), ['1:personal-email']);
assert.deepEqual(rules('mail ' + 'a.b' + at + 'yahoo' + '.net'), ['1:personal-email']);
for (const url of ['https://chat.deepseek.com/a/chat/s/' + 'abc123', 'https://gemini.google.com/app/' + '9f00aa',
  'https://grok.com/c/' + 'b1c2', 'https://chatgpt.com/c/' + '6a7b', 'https://claude.ai/chat/' + 'd4e5',
  'chat.qwen.ai/c/' + 'a1623971', 'https://claude.ai/code/session_' + '01ABC',
  'https://claude.ai/code/project/' + 'chan_01X?thread=' + 'cmsg_01Y', 'https://claude.ai/code/project/' + 'chan_01X?a=1&thread=' + 'cmsg_01Y']) {
  assert.deepEqual(rules(`Chat: ${url}.`), ['1:private-chat-url'], url);
}
// One line with two rules reports both, each once.
assert.deepEqual(rules(`${signedIn} ${email} ${signedIn}`), ['1:personal-email', '1:account-line']);

// Neutral records, public pages and work addresses pass.
for (const ok of ["Session signed in to the owner's account (Pro). Chat: (private chat link removed).",
  'Ran at gemini.google.com/app with 4 Argon High.', 'https://grok.com and https://chat.qwen.ai, fresh chat at grok.com/chat.',
  'Co-Authored-By: Claude <noreply' + at + 'anthropic.com>', 'git -c user.email=fixture' + at + 'example.test',
  'https://claude.ai/code/project/abc', 'https://gemini.google.com/share/' + 'abc123']) {
  assert.deepEqual(rules(ok), [], ok);
}
assert.ok(LICENCE_FILE.test('contrib/opus/ui271_mockups/identity/fonts/OFL_Saira.txt'));
assert.ok(!LICENCE_FILE.test('contrib/muse/reviews/leg.md'));

// Which base a run compares with. No base is a full scan.
const pin = 'a'.repeat(40);
assert.equal(diffBase(undefined, {}), '');
assert.equal(diffBase(undefined, { GITHUB_EVENT_NAME: 'pull_request', GITHUB_BASE_REF: 'main' }), 'origin/main');
assert.equal(diffBase(undefined, { GITHUB_EVENT_NAME: 'pull_request' }), '');
assert.equal(diffBase(undefined, { GITHUB_EVENT_NAME: 'push', GITHUB_BASE_REF: 'main' }), '');
assert.equal(diffBase(undefined, { GITHUB_EVENT_NAME: 'push', CI_PLAN_MAIN: pin }), pin);
assert.equal(diffBase('mine', { CI_PLAN_MAIN: pin }), 'mine');

// The standing runner fails a tracked bad record without printing the address, and passes once it is fixed.
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'private-details-'));
const tools = 'contrib/opus/tools/';
const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', windowsHide: true });
try {
  fs.mkdirSync(path.join(root, tools), { recursive: true });
  fs.mkdirSync(path.join(root, 'docs'), { recursive: true });
  fs.mkdirSync(path.join(root, 'godot'), { recursive: true });
  for (const name of ['run_all_checks.js', 'private_details_check.js', 'ci_diff_base.js', 'checks_baseline.json']) {
    fs.copyFileSync(path.join(__dirname, name), path.join(root, tools, name));
  }
  const leg = path.join(root, 'contrib/leg.md');
  fs.writeFileSync(leg, `# Leg\nModel: Qwen, ${signedIn} ${email}.\n`);
  fs.writeFileSync(path.join(root, 'docs/OFL.txt'), `Copyright (${email})\n`);
  fs.writeFileSync(path.join(root, 'godot/title.gd'), `# ${email} outside contrib/ and docs/ is not scanned\n`);
  git('init', '-q');
  git('add', '-A');
  const run = expected => {
    const result = spawnSync(process.execPath, [tools + 'run_all_checks.js', '--only', 'private_details_check'], {
      cwd: root, encoding: 'utf8', windowsHide: true,
    });
    assert.ifError(result.error);
    assert.equal(result.status, expected, result.stdout + result.stderr);
    assert.doesNotMatch(result.stdout + result.stderr, new RegExp(email.replace(/\./g, '\\.')));
    return result.stdout + result.stderr;
  };
  const failure = run(1);
  assert.match(failure, /contrib\/leg\.md:2 personal-email/);
  assert.match(failure, /contrib\/leg\.md:2 account-line/);
  assert.doesNotMatch(failure, /OFL\.txt|title\.gd/);
  fs.writeFileSync(leg, "# Leg\nModel: Qwen, signed in to the owner's account.\n");
  assert.match(run(0), /PASS: private_details_check/);

  // Issue 4532: a pull request scans only what it changed. main holds one old leak, so any full scan fails on it.
  git('config', 'user.name', 'Fixture');
  git('config', 'user.email', 'test' + at + 'example.invalid');
  git('config', 'commit.gpgsign', 'false');
  const write = (file, text) => {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), text);
  };
  const commit = message => { git('add', '-A'); git('commit', '-qm', message); return git('rev-parse', 'HEAD').trim(); };
  const leak = `# Record\ncontact ${email}\n`;
  const env = extra => {
    const clean = { ...process.env };
    for (const name of ['CI_PLAN_MAIN', 'GITHUB_EVENT_NAME', 'GITHUB_BASE_REF']) delete clean[name];
    return { ...clean, ...extra };
  };
  const scan = (args, extra = {}) => {
    const result = spawnSync(process.execPath, [tools + 'private_details_check.js', ...args], {
      cwd: root, encoding: 'utf8', windowsHide: true, env: env(extra),
    });
    assert.ifError(result.error);
    const output = result.stdout + result.stderr;
    assert(!output.includes(email), 'the output repeats the address');
    return { status: result.status, output, files: [...output.matchAll(/^FAIL: (\S+):\d+ /gm)].map(m => m[1]) };
  };
  const OLD = 'contrib/old_leak.md';
  const expect = (got, files, words) => {
    assert.deepEqual(got.files, files, got.output);
    assert.equal(got.status, files.length ? 1 : 0, got.output);
    if (words) assert.match(got.output, words);
  };
  write(OLD, leak);
  write('contrib/clean.md', '# Clean\n');
  write('contrib/gone.md', '# Gone\n');
  const main = commit('main');
  git('update-ref', 'refs/remotes/origin/main', main);
  const pullRequest = { GITHUB_EVENT_NAME: 'pull_request', GITHUB_BASE_REF: 'main' };
  const modes = [[['--changed', 'origin/main']], [[], pullRequest], [[], { GITHUB_EVENT_NAME: 'push', CI_PLAN_MAIN: main }]];
  // On main itself the diff is empty, so every mode scans the whole tree.
  for (const [args, extra] of modes) expect(scan(args, extra), [OLD]);

  // Unchanged files are skipped, and a deleted, licence or outside file is not a hit.
  git('checkout', '-q', '-b', 'work');
  write('contrib/clean.md', '# Clean, edited\n');
  write('docs/LICENSE.txt', leak);
  write('godot/other.gd', leak);
  fs.rmSync(path.join(root, 'contrib/gone.md'));
  commit('clean change');
  for (const [args, extra] of modes) expect(scan(args, extra), [], /1 text files under contrib\/, docs\/; pull request scan, changed since /);
  // A leak fails in a changed, an added and a moved file, under both folders, committed or not.
  write('contrib/clean.md', leak);
  for (const [args, extra] of modes) expect(scan(args, extra), ['contrib/clean.md']);
  write('docs/new.md', leak);
  fs.renameSync(path.join(root, OLD), path.join(root, 'contrib/moved_leak.md'));
  const planted = commit('planted leaks');
  for (const [args, extra] of modes) expect(scan(args, extra), ['contrib/clean.md', 'contrib/moved_leak.md', 'docs/new.md']);
  // Main moving on does not hide a leak or pull main's own files in.
  git('checkout', '-q', 'work~1');
  git('checkout', '-q', '-b', 'moved_main', main);
  write('docs/on_main.md', leak);
  git('update-ref', 'refs/remotes/origin/main', commit('main moves on'));
  git('checkout', '-q', '--detach', planted);
  expect(scan(['--changed', 'origin/main']), ['contrib/clean.md', 'contrib/moved_leak.md', 'docs/new.md']);

  // Every unproved base, --all and a plain run scan the whole tree, so the old leak is found again.
  git('checkout', '-q', '--detach', 'work~1');
  expect(scan(['--changed', 'origin/main']), []);
  for (const [args, extra] of [[[]], [['--all'], pullRequest], [['--all', '--changed', 'origin/main']], [['--changed', 'no_such_ref']],
    [['--changed=--all']], [[], { ...pullRequest, GITHUB_BASE_REF: 'no_such_branch' }], [[], { CI_PLAN_MAIN: '0'.repeat(40) }],
    [[], { GITHUB_EVENT_NAME: 'push' }]]) expect(scan(args, extra), [OLD]);
  // A base with no shared history cannot be proved either.
  const orphan = git('commit-tree', '-m', 'orphan', 'HEAD^{tree}').trim();
  expect(scan(['--changed', orphan]), [OLD]);
  // New rules must hold for the old files too.
  fs.appendFileSync(path.join(root, tools, 'private_details_check.js'), '// changed\n');
  expect(scan(['--changed', 'origin/main']), [OLD]);
} finally {
  fs.rmSync(root, { recursive: true, force: true });
}
console.log('private_details_check_tests: PASS');
