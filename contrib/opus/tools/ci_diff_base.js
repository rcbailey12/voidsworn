'use strict';

// Audit Dec 8: on a main push CI pins main to the pushed commit itself, so "pin...HEAD" names no
// changed files and the changed-file checks (Ryan's bar, authored effects) passed blind. On a push
// whose pin is HEAD, diff from the push's "before" commit instead (as tools/ci/plan.js does).
const fs = require('node:fs');
const { execFileSync } = require('node:child_process');

const SHA = /^[0-9a-f]{40}$/;

function diffBase(root, pin, eventPath = process.env.GITHUB_EVENT_PATH) {
  const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', windowsHide: true,
    stdio: ['ignore', 'pipe', 'pipe'] }).trim();
  if (git('rev-parse', '--verify', pin + '^{commit}') !== git('rev-parse', '--verify', 'HEAD^{commit}')) return pin;
  let before = '';
  try { before = JSON.parse(fs.readFileSync(eventPath, 'utf8')).before || ''; } catch { /* no push event */ }
  if (!SHA.test(before) || /^0+$/.test(before)) {
    // No push event (a manual run): the parent commit, when the checkout has it, is the best base.
    try { return git('rev-parse', '--verify', 'HEAD^1^{commit}'); } catch { return pin; }
  }
  try { git('cat-file', '-e', before + '^{commit}'); }
  catch { git('fetch', '-q', '--no-tags', '--filter=blob:none', '--depth=1', 'origin', before); }
  return before;
}

module.exports = { diffBase };
