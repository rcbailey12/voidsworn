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

// Make sure a baseline commit's trees are here (CI checks out main shallow); fail loudly if it cannot be proven.
function ensureCommit(root, sha) {
  try { git(root, 'cat-file', '-e', sha + '^{commit}'); return sha; } catch { /* fetch below */ }
  try { git(root, 'fetch', '-q', '--no-tags', '--filter=blob:none', '--depth=1', 'origin', sha); }
  catch (error) { throw new Error(`baseline ${sha} could not be fetched, so the main-push check cannot prove its base: ${error.message}`); }
  git(root, 'merge-base', '--is-ancestor', sha, 'HEAD');
  return sha;
}

module.exports = { pinIsHead, ensureCommit };
