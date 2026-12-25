#!/usr/bin/env node
'use strict';
// Issue 3831: the repo is public, so review records under contrib/ and docs/ must not carry a personal email address,
// an account line (which account a chat was run under) or a private web-chat link. Records keep the model, settings
// and dates; write "(private chat link removed)" where a chat link would go (RULEBOOK 2.12).
// Output names only file:line and the rule, never the matched text, so CI logs never repeat an address.
// Usage: node private_details_check.js [repo root] [--all | --changed <base>]
// Issue 4532: a pull request scans only the files it adds or changes since its merge base. The base is --changed, the
// CI plan's pinned main (CI_PLAN_MAIN; hosted PR checks run on push events), or GITHUB_BASE_REF on a pull_request event.
// Every tracked file is scanned with --all, on main, without a base, when the base cannot be proved, and when this
// script changes, because new rules must also hold for the old files.

const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { parseArgs } = require('node:util');
const { pinIsHead } = require('./ci_diff_base');

const SELF = 'contrib/opus/tools/private_details_check.js';
const ROOTS = ['contrib', 'docs'];
// Third-party licence texts carry their authors' contact addresses on purpose.
const LICENCE_FILE = /(?:^|\/)(?:LICEN[CS]E|COPYING|OFL)[^/]*$/i;

const RULES = [
  { rule: 'personal-email', re: /[A-Za-z0-9._%+-]+@(?:gmail|googlemail|hotmail|outlook|yahoo|icloud|me|live|aol|proton|protonmail)\.[a-z]{2,}(?:\.[a-z]{2,})?\b/i },
  { rule: 'account-line', re: /\b(?:signed|logged) in as\b/i },
  { rule: 'account-line', re: /\bsign-in completed as\b/i },
  { rule: 'account-line', re: /\bcontinue with google\b/i },
  // Private chat pages: DeepSeek /a/chat/s/, Gemini /app/, Grok /c/, ChatGPT /c/, Claude /chat/ and session links,
  // Qwen /c/, Claude project thread links (a bare project link is fine). Public share links use other paths and are allowed.
  { rule: 'private-chat-url', re: /\b(?:chat\.deepseek\.com\/a\/chat\/s|gemini\.google\.com\/app|grok\.com\/c|chatgpt\.com\/c|chat\.openai\.com\/c|claude\.ai\/chat|chat\.qwen\.ai\/c)\/[A-Za-z0-9]|\bclaude\.ai\/code\/session_[A-Za-z0-9]|\bclaude\.ai\/code\/project\/[^\s)?]*\?(?:[^\s)]*&)?thread=[A-Za-z0-9]/i },
];

function scanText(text) {
  const hits = [];
  text.split(/\r?\n/).forEach((line, i) => {
    const seen = new Set();
    for (const { rule, re } of RULES) {
      if (!seen.has(rule) && re.test(line)) { seen.add(rule); hits.push({ line: i + 1, rule }); }
    }
  });
  return hits;
}

function git(root, ...args) {
  return execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 256 * 1024 * 1024, windowsHide: true,
    stdio: ['ignore', 'pipe', 'pipe'] });
}

const trackedFiles = root => git(root, 'ls-files', '-z', '--', ...ROOTS).split('\0').filter(Boolean);

// The ref to compare with, or '' for a full scan.
function diffBase(changed, env = process.env) {
  if (changed) return changed;
  if (env.CI_PLAN_MAIN) return env.CI_PLAN_MAIN;
  return env.GITHUB_EVENT_NAME === 'pull_request' && env.GITHUB_BASE_REF ? 'origin/' + env.GITHUB_BASE_REF : '';
}

// The files to scan. files is null when only a full scan is safe, and why says so.
function changedFiles(root, base) {
  if (!base) return { files: null, why: 'no pull request base' };
  try {
    const commit = git(root, 'rev-parse', '--verify', '--end-of-options', base + '^{commit}').trim();
    const from = git(root, 'merge-base', commit, 'HEAD').trim();
    // Main itself: the diff is empty, so it would pass blind.
    if (pinIsHead(root, from)) return { files: null, why: 'HEAD is not ahead of the base' };
    // Against the work tree, so a local edit counts. Without rename detection a moved file is an added one.
    const changed = git(root, 'diff', '--name-only', '-z', '--no-renames', '--diff-filter=ACMT', from, '--', ...ROOTS)
      .split('\0').filter(Boolean);
    if (changed.includes(SELF)) return { files: null, why: 'this check changed' };
    return { files: changed, why: 'changed since ' + from.slice(0, 12) };
  } catch {
    return { files: null, why: 'the pull request base could not be proved' };
  }
}

function scanRepo(root, files = trackedFiles(root)) {
  const hits = [];
  let scanned = 0;
  for (const file of files.filter(f => !LICENCE_FILE.test(f))) {
    let buf;
    try { buf = fs.readFileSync(path.join(root, file)); } catch { continue; } // deleted in the work tree
    if (buf.subarray(0, 8000).includes(0)) continue; // binary
    scanned++;
    for (const hit of scanText(buf.toString('utf8'))) hits.push({ file, ...hit });
  }
  return { hits, scanned };
}

if (require.main === module) {
  const { values, positionals } = parseArgs({ allowPositionals: true,
    options: { all: { type: 'boolean' }, changed: { type: 'string' } } });
  const root = path.resolve(positionals[0] || path.join(__dirname, '../../..'));
  const { files, why } = values.all ? { files: null, why: '--all' } : changedFiles(root, diffBase(values.changed));
  const { hits, scanned } = scanRepo(root, files ?? undefined);
  for (const h of hits) console.log(`FAIL: ${h.file}:${h.line} ${h.rule}`);
  if (hits.length) {
    console.log(`private_details_check: ${hits.length} line(s) carry a personal email, an account line or a private chat link.`);
    console.log('Keep model, settings and dates; write "the owner\'s account" and "(private chat link removed)" instead (RULEBOOK 2.12).');
    process.exitCode = 1;
  } else {
    console.log(`PASS: private_details_check (${scanned} text files under ${ROOTS.join('/, ')}/; ${files ? 'pull request' : 'full'} scan, ${why})`);
  }
}

module.exports = { RULES, scanText, scanRepo, diffBase, changedFiles, LICENCE_FILE };
