'use strict';
// Issue 4085 (Wave 1C): end-to-end tests for tools/ci/big_files.js allowlist enforcement.
// Proves HEAD passes cleanly against tools/ci/big_files_allowlist.json, while newly introduced
// unallowlisted >2 MB files or growth beyond recorded ceilings fail with exit code 1.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const BIG_FILES = path.join(ROOT, 'tools/ci/big_files.js');
const MB = 1024 * 1024;

function run(exe, args, opts = {}) {
  return spawnSync(exe, args, { encoding: 'utf8', windowsHide: true, timeout: 60000, ...opts });
}

// 1. Live repository HEAD must pass cleanly against its baseline allowlist.
{
  const selfRes = run(process.execPath, [BIG_FILES, '--self-test'], { cwd: ROOT });
  assert.equal(selfRes.status, 0, selfRes.stdout + selfRes.stderr);
  assert.match(selfRes.stdout, /PASS big_files self-test:/);

  const headRes = run(process.execPath, [BIG_FILES], { cwd: ROOT });
  assert.equal(headRes.status, 0, headRes.stdout + headRes.stderr);
  assert.match(headRes.stdout, /PASS big_files: 0 unallowlisted or grown files/);
}

// 2. Isolated Git repository fixture proving allowlist enforcement and growth detection.
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bigfiles4085-'));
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
  const git = (...args) => {
    const r = run('git', ['-C', repo, '-c', 'commit.gpgsign=false', ...args], { env: gitEnv });
    assert.equal(r.status, 0, 'git ' + args.join(' ') + ': ' + r.stdout + r.stderr);
    return r.stdout.trim();
  };
  const put = (rel, buf) => {
    const full = path.join(repo, rel);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, buf);
  };
  const allowPath = path.join(tmp, 'allowlist.json');
  const writeAllow = files => fs.writeFileSync(allowPath, JSON.stringify({
    note: 'fixture allowlist',
    limitBytes: 2 * MB,
    exemptPrefixes: ['godot/', 'assets/'],
    files,
  }, null, 2) + '\n');

  git('init', '-q', '-b', 'main');
  put('docs/shots/baseline.bin', Buffer.alloc(2 * MB + 4096, 1));
  put('docs/exact_2mb.bin', Buffer.alloc(2 * MB, 2));
  put('godot/ship.glb', Buffer.alloc(3 * MB, 3));
  put('assets/tex.png', Buffer.alloc(3 * MB, 4));
  git('add', '.');
  git('commit', '-qm', 'baseline');
  writeAllow({ 'docs/shots/baseline.bin': 2 * MB + 4096 });

  const check = (extra = []) => run(process.execPath, [BIG_FILES, '--root', repo, '--allowlist', allowPath, ...extra], { env: gitEnv });

  // Baseline passes cleanly (allowlisted file at exact ceiling + exempt godot/ & assets/ + exact 2 MB).
  let r = check();
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /PASS big_files: 0 unallowlisted or grown files/);

  // New unallowlisted >2 MB file fails with exit 1.
  put('docs/shots/unlisted.png', Buffer.alloc(2 * MB + 1, 5));
  git('add', 'docs/shots/unlisted.png');
  git('commit', '-qm', 'add unlisted big file');
  r = check();
  assert.equal(r.status, 1, 'unallowlisted big file must fail: ' + r.stdout + r.stderr);
  assert.match(r.stdout, /FAIL big file: docs\/shots\/unlisted\.png .*unallowlisted/);

  // Removing the unallowlisted file restores PASS.
  git('rm', '-q', 'docs/shots/unlisted.png');
  git('commit', '-qm', 'remove unlisted big file');
  r = check();
  assert.equal(r.status, 0, r.stdout + r.stderr);

  // Growing an allowlisted file by +1 byte fails with exit 1.
  put('docs/shots/baseline.bin', Buffer.alloc(2 * MB + 4097, 6));
  git('add', 'docs/shots/baseline.bin');
  git('commit', '-qm', 'grow allowlisted file');
  r = check();
  assert.equal(r.status, 1, 'grown allowlisted file must fail: ' + r.stdout + r.stderr);
  assert.match(r.stdout, /FAIL big file: docs\/shots\/baseline\.bin .*grew past allowlist ceiling/);

  // Shrinking or deleting an allowlisted file passes cleanly (burn-down allowed).
  git('rm', '-q', 'docs/shots/baseline.bin');
  git('commit', '-qm', 'burn down baseline file');
  r = check();
  assert.equal(r.status, 0, r.stdout + r.stderr);

  // Working-tree flag catches uncommitted staged big files too.
  put('docs/staged_big.bin', Buffer.alloc(2 * MB + 1024, 7));
  git('add', 'docs/staged_big.bin');
  r = check(['--include-worktree']);
  assert.equal(r.status, 1, 'staged big file must fail under --include-worktree: ' + r.stdout + r.stderr);
  assert.match(r.stdout, /FAIL big file: docs\/staged_big\.bin/);

  // 3. Blobless partial clone (--filter=blob:none --no-checkout) with remote REMOVED:
  //    proves zero promisor fetches, <5s completion, and still catches locally committed/materialized big files!
  const blobSrc = path.join(tmp, 'blob-src');
  const blobDst = path.join(tmp, 'blob-dst');
  fs.mkdirSync(blobSrc, { recursive: true });
  const gitIn = (cwd, ...args) => {
    const res = run('git', ['-C', cwd, '-c', 'commit.gpgsign=false', ...args], { env: gitEnv });
    assert.equal(res.status, 0, 'git ' + args.join(' ') + ': ' + res.stdout + res.stderr);
    return res.stdout.trim();
  };
  gitIn(blobSrc, 'init', '-q', '-b', 'main');
  const putSrc = (rel, buf) => {
    const full = path.join(blobSrc, rel);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, buf);
  };
  putSrc('docs/shots/remote_only.bin', Buffer.alloc(2 * MB + 8192, 9));
  putSrc('docs/small.md', 'hello\n');
  putSrc('godot/ship.glb', Buffer.alloc(3 * MB, 8));
  gitIn(blobSrc, 'add', '.');
  gitIn(blobSrc, 'commit', '-qm', 'remote base');
  gitIn(blobSrc, 'config', 'uploadpack.allowFilter', 'true');

  const srcUrl = 'file:///' + blobSrc.replace(/\\/g, '/');
  const cloneRes = run('git', ['clone', '-q', '--filter=blob:none', '--no-checkout', srcUrl, blobDst], { env: gitEnv });
  assert.equal(cloneRes.status, 0, cloneRes.stdout + cloneRes.stderr);
  // Delete the remote completely so ANY promisor fetch would fail immediately!
  fs.rmSync(blobSrc, { recursive: true, force: true });

  const blobAllow = path.join(tmp, 'blob-allowlist.json');
  fs.writeFileSync(blobAllow, JSON.stringify({
    note: 'blobless fixture',
    limitBytes: 2 * MB,
    exemptPrefixes: ['godot/', 'assets/'],
    files: { 'docs/shots/remote_only.bin': 2 * MB + 8192 },
  }, null, 2) + '\n');

  const t0 = Date.now();
  const blobPass = run(process.execPath, [BIG_FILES, '--root', blobDst, '--allowlist', blobAllow], { env: gitEnv });
  const elapsedMs = Date.now() - t0;
  assert.equal(blobPass.status, 0, 'blobless clone with deleted remote must pass with zero promisor fetches:\n' + blobPass.stdout + blobPass.stderr);
  assert(elapsedMs < 5000, `blobless scan took ${elapsedMs} ms (must be <5000 ms)`);
  assert.match(blobPass.stdout, /unmaterialized promisor blobs skipped/, blobPass.stdout);

  // Committing a new local >2 MB unallowlisted file on the blobless clone MUST still fail (without fetching remote blobs).
  const newBig = path.join(blobDst, 'docs/new_local_big.bin');
  fs.mkdirSync(path.dirname(newBig), { recursive: true });
  fs.writeFileSync(newBig, Buffer.alloc(2 * MB + 512, 11));
  gitIn(blobDst, 'add', 'docs/new_local_big.bin');
  gitIn(blobDst, 'commit', '-qm', 'add local big file on blobless clone');
  const blobFail = run(process.execPath, [BIG_FILES, '--root', blobDst, '--allowlist', blobAllow], { env: gitEnv });
  assert.equal(blobFail.status, 1, 'new local big file on blobless clone must fail:\n' + blobFail.stdout + blobFail.stderr);
  assert.match(blobFail.stdout, /FAIL big file: docs\/new_local_big\.bin .*unallowlisted/);

  console.log(`PASS big_files_4085_tests: HEAD baseline, unallowlisted refusal, ceiling growth refusal, burn-down pass, exempt roots, worktree check, and zero-promisor blobless clone (${elapsedMs} ms) verified`);
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
