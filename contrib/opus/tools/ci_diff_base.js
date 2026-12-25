'use strict';

// Audit Dec 8: on a main push CI pins main to the pushed commit itself, so "pin...HEAD" names no changed files
// and the changed-file checks passed blind. A push's "before" commit is not enough either: main_checks.yml cancels
// pending runs, so a skipped push's files would never be checked (Artoo on PR 3391). Callers on a main push use a
// fixed audited baseline (look_template_check) or check everything (authored_fx_lint) instead.
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const git = (root, ...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', windowsHide: true,
  stdio: ['ignore', 'pipe', 'pipe'] }).trim();

function pinIsHead(root, pin) {
  return Boolean(pin) && git(root, 'rev-parse', '--verify', pin + '^{commit}') === git(root, 'rev-parse', '--verify', 'HEAD^{commit}');
}

function abandoned(lock) {
  const pid = Number(fs.readFileSync(lock, 'utf8'));
  // A new owner may still be writing its PID. Allow for a crash in that window too.
  if (!Number.isSafeInteger(pid) || pid <= 0) return Date.now() - fs.statSync(lock).mtimeMs > 30000;
  try { process.kill(pid, 0); return false; }
  catch (error) { return error.code === 'ESRCH'; }
}

function acquireLock(lock) {
  const deadline = Date.now() + 120000;
  const pause = new Int32Array(new SharedArrayBuffer(4));
  while (Date.now() < deadline) {
    try { return fs.openSync(lock, 'wx'); }
    catch (error) { if (error.code !== 'EEXIST') throw error; }
    try {
      if (abandoned(lock)) {
        // Only one waiter may recheck and remove a dead owner's lock. Otherwise a second
        // waiter could unlink the next owner's live lock after observing the same dead PID.
        const guard = lock + '.reap';
        fs.mkdirSync(guard);
        try { if (abandoned(lock)) fs.unlinkSync(lock); }
        finally { fs.rmdirSync(guard); }
        continue;
      }
    } catch (error) {
      if (error.code !== 'ENOENT' && error.code !== 'EEXIST') throw error;
    }
    Atomics.wait(pause, 0, 0, 50);
  }
  throw new Error(`timed out waiting for ${lock}`);
}

// Make sure a baseline commit is here and is an ancestor of HEAD; fail loudly if that cannot be proven. CI checks
// main out at depth 1, so a shallow checkout is unshallowed blob-less first, as tools/ci/plan.js does (Artoo, PR 3391).
function ensureCommit(root, sha) {
  try {
    const common = path.resolve(root, git(root, 'rev-parse', '--git-common-dir'));
    const lock = path.join(common, 'ci_diff_base.lock');
    const fd = acquireLock(lock);
    try {
      try { fs.writeFileSync(fd, String(process.pid)); }
      finally { fs.closeSync(fd); }
      if (git(root, 'rev-parse', '--is-shallow-repository') === 'true') {
        git(root, 'fetch', '-q', '--no-tags', '--filter=blob:none', '--unshallow', 'origin', sha);
      } else {
        try { git(root, 'cat-file', '-e', sha + '^{commit}'); }
        catch { git(root, 'fetch', '-q', '--no-tags', '--filter=blob:none', 'origin', sha); }
      }
    } finally { fs.unlinkSync(lock); }
  } catch (error) {
    throw new Error(`baseline ${sha} could not be fetched, so the main-push check cannot prove its base: ${error.message}`);
  }
  try { git(root, 'merge-base', '--is-ancestor', sha, 'HEAD'); }
  catch { throw new Error(`baseline ${sha} is not an ancestor of HEAD, so the main-push check cannot prove its base`); }
  return sha;
}

module.exports = { pinIsHead, ensureCommit };
