'use strict';

// Audit Dec 8: on a main push CI pins main to the pushed commit itself, so "pin...HEAD" names no changed files
// and the changed-file checks passed blind. A push's "before" commit is not enough either: main_checks.yml cancels
// pending runs, so a skipped push's files would never be checked (Artoo on PR 3391). Callers on a main push use a
// fixed audited baseline (look_template_check) or check everything (authored_fx_lint) instead.
const { execFileSync } = require('node:child_process');

const git = (root, ...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', windowsHide: true,
  stdio: ['ignore', 'pipe', 'pipe'] }).trim();

function pinIsHead(root, pin) {
  return Boolean(pin) && git(root, 'rev-parse', '--verify', pin + '^{commit}') === git(root, 'rev-parse', '--verify', 'HEAD^{commit}');
}

// Make sure a baseline commit is here and is an ancestor of HEAD; fail loudly if that cannot be proven. CI checks
// main out at depth 1, so a shallow checkout is unshallowed blob-less first, as tools/ci/plan.js does (Artoo, PR 3391).
function ensureCommit(root, sha) {
  try {
    if (git(root, 'rev-parse', '--is-shallow-repository') === 'true') {
      git(root, 'fetch', '-q', '--no-tags', '--filter=blob:none', '--unshallow', 'origin', sha);
    } else {
      try { git(root, 'cat-file', '-e', sha + '^{commit}'); }
      catch { git(root, 'fetch', '-q', '--no-tags', '--filter=blob:none', 'origin', sha); }
    }
  } catch (error) {
    throw new Error(`baseline ${sha} could not be fetched, so the main-push check cannot prove its base: ${error.message}`);
  }
  try { git(root, 'merge-base', '--is-ancestor', sha, 'HEAD'); }
  catch { throw new Error(`baseline ${sha} is not an ancestor of HEAD, so the main-push check cannot prove its base`); }
  return sha;
}

module.exports = { pinIsHead, ensureCommit };
