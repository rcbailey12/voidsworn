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

const pause = new Int32Array(new SharedArrayBuffer(4));

// NTFS can keep a deleted path busy until the last reader closes its handle.
// Bound retries per operation so a real permission error fails promptly.
function retryBusy(operation, retries = 15, delay = 50) {
  for (let attempt = 0; ; attempt++) {
    try { return operation(); }
    catch (error) {
      if (process.platform !== 'win32' || attempt >= retries ||
          !['EPERM', 'EACCES', 'EBUSY'].includes(error.code)) throw error;
      Atomics.wait(pause, 0, 0, delay);
    }
  }
}

function abandoned(lock) {
  const pid = Number(fs.readFileSync(lock, 'utf8'));
  if (pid === process.pid) return true; // Non-reentrant caller with a recycled PID.
  // A new owner may still be writing its PID. Allow for a crash in that window too.
  if (!Number.isSafeInteger(pid) || pid <= 0) return Date.now() - fs.statSync(lock).mtimeMs > 30000;
  try { process.kill(pid, 0); return false; }
  catch (error) { return error.code === 'ESRCH'; }
}

function removeGuard(guard) {
  try { retryBusy(() => fs.rmdirSync(guard)); }
  catch (error) { if (error.code !== 'ENOENT') throw error; }
}

function reap(lock) {
  if (!retryBusy(() => abandoned(lock))) return;
  // Serialize the recheck so two waiters cannot both act on the same dead PID.
  const guard = lock + '.reap';
  try { retryBusy(() => fs.mkdirSync(guard)); }
  catch (error) {
    if (error.code !== 'EEXIST') throw error;
    // A reaper killed between mkdir and rmdir can leave an empty directory behind.
    if (Date.now() - retryBusy(() => fs.statSync(guard)).mtimeMs > 30000) removeGuard(guard);
    return;
  }
  try {
    if (retryBusy(() => abandoned(lock))) retryBusy(() => fs.unlinkSync(lock));
  } finally { removeGuard(guard); }
}

function acquireLock(lock) {
  const deadline = Date.now() + 120000;
  while (Date.now() < deadline) {
    try { return retryBusy(() => fs.openSync(lock, 'wx')); }
    catch (error) { if (error.code !== 'EEXIST') throw error; }
    try { reap(lock); }
    catch (error) { if (error.code !== 'ENOENT') throw error; }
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
    } finally {
      // Node's built-in rm retries only apply to recursive removal.
      retryBusy(() => fs.rmSync(lock, { force: true }), 5, 20);
    }
  } catch (error) {
    throw new Error(`baseline ${sha} could not be fetched, so the main-push check cannot prove its base: ${error.message}`);
  }
  try { git(root, 'merge-base', '--is-ancestor', sha, 'HEAD'); }
  catch { throw new Error(`baseline ${sha} is not an ancestor of HEAD, so the main-push check cannot prove its base`); }
  return sha;
}

module.exports = { pinIsHead, ensureCommit };
