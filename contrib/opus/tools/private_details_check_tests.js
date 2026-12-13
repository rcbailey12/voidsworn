'use strict';
// Issue 3831: fixtures for private_details_check. Phrases are built from parts so this file passes its own check.

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { scanText, LICENCE_FILE } = require('./private_details_check');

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
} finally {
  fs.rmSync(root, { recursive: true, force: true });
}
console.log('private_details_check_tests: PASS');
