'use strict';
// Issue #5342 (BUNDLE-B1): unit and Git-fixture tests for tools/ci/big_files.js 8 MiB tools/blender/**/*.npz rule.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const big = require('./big_files');

const MB = 1024 * 1024;
const BIG_FILES = path.join(__dirname, 'big_files.js');

// 1. Unit checks on limitForPath, findBig, and findViolations.
assert.equal(big.LIMIT_BYTES, 2 * MB);
assert.equal(big.BLENDER_NPZ_LIMIT_BYTES, 8 * MB);
assert.equal(big.limitForPath('tools/blender/kits/sunward/hull.npz'), 8 * MB);
assert.equal(big.limitForPath('tools/blender/x.NPZ'), 2 * MB);
assert.equal(big.limitForPath('tools\\blender\\x.npz'), 2 * MB);
assert.equal(big.limitForPath('TOOLS/BLENDER/test.npz'), 2 * MB);
assert.equal(big.limitForPath('./tools/blender/hull.npz'), 2 * MB);
assert.equal(big.limitForPath('tools/blender/./hull.npz'), 2 * MB);
assert.equal(big.limitForPath('tools/blender//hull.npz'), 2 * MB);
assert.equal(big.limitForPath('tools/blender/foo.png'), 2 * MB);
assert.equal(big.limitForPath('tools/other/foo.npz'), 2 * MB);
assert.equal(big.limitForPath('docs/foo.npz'), 2 * MB);
assert.equal(big.limitForPath('tools/blender/../other/foo.npz'), 2 * MB);

assert.deepEqual(big.findViolations([{ path: 'tools/blender/kits/sunward/hull.npz', bytes: 5 * MB }], {}), []);
assert.deepEqual(big.findViolations([{ path: 'tools/blender/hull.npz', bytes: 8 * MB }], {}), []);

const overNpz = big.findViolations([{ path: 'tools/blender/kits/sunward/hull.npz', bytes: 9 * MB }], {});
assert.equal(overNpz.length, 1);
assert.equal(overNpz[0].ceiling, 8 * MB);
assert.match(big.failLine(overNpz[0]), /limit 8\.00 MB/);

for (const badPath of [
  'tools/other/foo.npz',
  'tools/blender/foo.png',
  'docs/foo.npz',
  'tools/blender/../other/foo.npz',
  'TOOLS/BLENDER/test.npz',
  'tools/blender/x.NPZ',
  'tools\\blender\\x.npz',
  'tools/blender/./x.npz',
  'tools/blender//x.npz',
]) {
  const v = big.findViolations([{ path: badPath, bytes: 3 * MB }], {});
  assert.equal(v.length, 1, badPath + ' must fail at 3 MB');
  assert.equal(v[0].ceiling, 2 * MB);
  assert.match(big.failLine(v[0]), /limit 2\.00 MB/);
}

// 2. Isolated Git repo fixture verifying CLI behavior end to end.
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bigfiles5342-'));
try {
  const repo = path.join(tmp, 'repo');
  fs.mkdirSync(repo, { recursive: true });
  const gitEnv = {
    ...process.env,
    GIT_CONFIG_NOSYSTEM: '1',
    GIT_CONFIG_GLOBAL: path.join(tmp, 'gitconfig'),
    GIT_AUTHOR_NAME: 'Fixture',
    GIT_COMMITTER_NAME: 'Fixture',
    GIT_AUTHOR_EMAIL: 'fixture@example.invalid',
    GIT_COMMITTER_EMAIL: 'fixture@example.invalid',
  };
  const run = (exe, args) => spawnSync(exe, args, { encoding: 'utf8', windowsHide: true, env: gitEnv });
  const git = (...args) => {
    const r = run('git', ['-C', repo, '-c', 'commit.gpgsign=false', ...args]);
    assert.equal(r.status, 0, 'git ' + args.join(' ') + ': ' + r.stdout + r.stderr);
  };
  const put = (rel, size) => {
    const full = path.join(repo, rel);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, Buffer.alloc(size, 1));
  };
  const allowPath = path.join(tmp, 'allowlist.json');
  fs.writeFileSync(allowPath, JSON.stringify({
    note: 'fixture',
    limitBytes: 2 * MB,
    exemptPrefixes: ['godot/', 'assets/'],
    files: {},
  }, null, 2) + '\n');
  const check = () => run(process.execPath, [BIG_FILES, '--root', repo, '--allowlist', allowPath]);

  git('init', '-q', '-b', 'main');
  put('tools/blender/kits/sunward/hull.npz', 5 * MB);
  git('add', '.');
  git('commit', '-qm', 'add 5 MiB blender npz');
  let res = check();
  assert.equal(res.status, 0, '5 MiB tools/blender .npz must pass:\n' + res.stdout + res.stderr);

  put('tools/blender/kits/sunward/hull_big.npz', 9 * MB);
  git('add', 'tools/blender/kits/sunward/hull_big.npz');
  git('commit', '-qm', 'add 9 MiB blender npz');
  res = check();
  assert.equal(res.status, 1, '9 MiB tools/blender .npz must fail');
  assert.match(res.stdout, /FAIL big file: tools\/blender\/kits\/sunward\/hull_big\.npz 9\.00 MB \(unallowlisted; limit 8\.00 MB\)/);
  git('rm', '-q', 'tools/blender/kits/sunward/hull_big.npz');
  git('commit', '-qm', 'remove 9 MiB blender npz');

  put('tools/other/foo.npz', 3 * MB);
  git('add', 'tools/other/foo.npz');
  git('commit', '-qm', 'add 3 MiB non-blender npz');
  res = check();
  assert.equal(res.status, 1, '3 MiB tools/other .npz must fail');
  assert.match(res.stdout, /FAIL big file: tools\/other\/foo\.npz 3\.00 MB \(unallowlisted; limit 2\.00 MB\)/);
  git('rm', '-q', 'tools/other/foo.npz');
  git('commit', '-qm', 'remove non-blender npz');

  put('tools/blender/foo.png', 3 * MB);
  git('add', 'tools/blender/foo.png');
  git('commit', '-qm', 'add 3 MiB blender png');
  res = check();
  assert.equal(res.status, 1, '3 MiB tools/blender .png must fail');
  assert.match(res.stdout, /FAIL big file: tools\/blender\/foo\.png 3\.00 MB \(unallowlisted; limit 2\.00 MB\)/);
  git('rm', '-q', 'tools/blender/foo.png');
  git('commit', '-qm', 'remove blender png');

  // Mixed-case TOOLS/BLENDER/test.npz in a fresh repo (avoids Windows NTFS inheriting lowercase tools/blender/).
  const repoMixed = path.join(tmp, 'repo-mixed');
  fs.mkdirSync(repoMixed, { recursive: true });
  const gitM = (...args) => {
    const r = run('git', ['-C', repoMixed, '-c', 'commit.gpgsign=false', ...args]);
    assert.equal(r.status, 0, 'git ' + args.join(' ') + ': ' + r.stdout + r.stderr);
    return r.stdout;
  };
  gitM('init', '-q', '-b', 'main');
  const mixedFile = path.join(repoMixed, 'TOOLS', 'BLENDER', 'test.npz');
  fs.mkdirSync(path.dirname(mixedFile), { recursive: true });
  fs.writeFileSync(mixedFile, Buffer.alloc(3 * MB, 2));
  gitM('add', 'TOOLS/BLENDER/test.npz');
  gitM('commit', '-qm', 'add 3 MiB mixed-case TOOLS/BLENDER/test.npz');
  assert.match(gitM('ls-tree', '-r', '--name-only', 'HEAD'), /^TOOLS\/BLENDER\/test\.npz$/m);
  res = run(process.execPath, [BIG_FILES, '--root', repoMixed, '--allowlist', allowPath]);
  assert.equal(res.status, 1, '3 MiB TOOLS/BLENDER/test.npz must fail at 2 MiB limit');
  assert.match(res.stdout, /FAIL big file: TOOLS\/BLENDER\/test\.npz 3\.00 MB \(unallowlisted; limit 2\.00 MB\)/);

  console.log('PASS big_files_tests: 8 MiB tools/blender/**/*.npz vs 2 MiB elsewhere (case- and slash-strict) verified');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
