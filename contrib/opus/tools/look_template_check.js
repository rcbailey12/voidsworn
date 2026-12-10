'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { pinIsHead, ensureCommit } = require('./ci_diff_base');
const ROOT = path.resolve(__dirname, '../../..');
const REVIEWS = 'contrib/neon/reviews/';
const GROUPS = new Map([
  ['All visuals', [1, 4, 5, 7, 12, 14]],
  ['Ships', [8, 9, 10, 11]],
  ['Effects', [2, 3, 6]],
  ['Sound and screens', [13, 15]],
]);

// The merge that landed this check (issue 3308, PR 3322). A main push checks every review changed since then, so
// pushes whose main runs were cancelled are still covered (Artoo on PR 3391).
const BAR_BASELINE = 'b0f0b85b71722270a86b6fd106f99a232190dfe0';

function legacyBlobs(root) {
  const file = path.join(root, 'contrib/opus/tools/look_template_legacy.json');
  if (!fs.existsSync(file)) return new Map();
  return new Map(Object.entries(JSON.parse(fs.readFileSync(file, 'utf8')).files).map(([name, row]) => [name, row.blob]));
}

function changedReviews(root, pin, baseline = BAR_BASELINE) {
  const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8' });
  const main = pinIsHead(root, pin);
  const base = main ? ensureCommit(root, baseline) : pin || git('merge-base', 'origin/main', 'HEAD').trim();
  const paths = [...git('diff', '--name-only', '--no-renames', '--diff-filter=ACMT', '-z', base, '--', REVIEWS).split('\0'),
    ...git('ls-files', '--others', '--exclude-standard', '-z', '--', REVIEWS).split('\0')];
  const legacy = main ? legacyBlobs(root) : new Map();
  return [...new Set(paths)].filter(file => /^contrib\/neon\/reviews\/(?:look|ear)_[^/]+\.md$/.test(file))
    .filter(file => !legacy.has(file) || git('hash-object', '--no-filters', '--', file).trim() !== legacy.get(file)).sort();
}

function reviewErrors(source) {
  // Ignore fenced Markdown examples, not actual review lines.
  const lines = source.replace(/^ {0,3}(`{3,}|~{3,})[^\r\n]*\r?\n[\s\S]*?^ {0,3}\1[ \t]*$/gm, '')
    .split(/\r?\n/).map(line => line.trim().replace(/\*\*/g, ''));
  const heading = /^(#{1,5})\s+Ryan['’]s bar\s*#*$/i;
  const start = lines.findIndex(line => heading.test(line));
  if (start < 0) return ["missing Ryan's bar heading"];
  if (lines.slice(start + 1).some(line => heading.test(line))) return ["more than one Ryan's bar block"];
  const level = heading.exec(lines[start])[1].length;
  const errors = [], seen = new Map();
  let group, failed = false;
  for (const line of lines.slice(start + 1)) {
    if (!line) continue;
    const title = /^(#{1,6})\s+(.+?)\s*#*$/.exec(line);
    if (title && title[1].length <= level) break;
    if (title) {
      group = title[2];
      if (!GROUPS.has(group) || seen.has(group)) errors.push(`unexpected or repeated group ${group}`);
      if (!seen.has(group)) seen.set(group, new Set());
      continue;
    }
    const items = seen.get(group);
    const entry = line.replace(/^[-*+]\s+/, '');
    const item = /^(\d+)[.):]?\s+(PASS|FAIL)\b/.exec(entry);
    if (!items || !(entry.toLowerCase() === 'n/a' || item)) {
      errors.push(`expected a numbered PASS or FAIL line, or n/a, under ${group || "Ryan's bar"}`);
      continue;
    }
    const number = item ? Number(item[1]) : 'n/a';
    if (items.has(number)) errors.push(`repeated ${number} under ${group}`);
    items.add(number);
    if (item?.[2] === 'FAIL') failed = true;
  }
  for (const [name, numbers] of GROUPS) {
    const items = seen.get(name);
    const notApplicable = items?.size === 1 && items.has('n/a');
    const complete = items?.size === numbers.length && numbers.every(n => items.has(n));
    if (!notApplicable && !complete) {
      errors.push(`${name} needs items ${numbers.join(', ')} or one n/a line`);
    }
  }
  // Neon also writes "Overall verdict: `PASS`." and "Final verdict: PASS" (audit Dec 8).
  if (failed && lines.some(line => /^(?:#{1,6}\s+|[-*+]\s+)?(?:(?:overall|final)\s+)?verdict\s*:\s*`?PASS\b/i.test(line))) {
    errors.push('Verdict: PASS conflicts with a FAIL in the bar');
  }
  return errors;
}

if (require.main === module) {
  try {
    const files = changedReviews(ROOT, process.env.CI_PLAN_MAIN);
    for (const file of files) {
      for (const error of reviewErrors(fs.readFileSync(path.join(ROOT, file), 'utf8'))) {
        console.error(`FAIL: ${file}: ${error}`);
        process.exitCode = 1;
      }
    }
    if (!process.exitCode) console.log(`PASS: look_template_check (${files.length} changed look or ear reviews)`);
  } catch (error) { console.error(`FAIL: ${error.message}`); process.exitCode = 1; }
}

module.exports = { BAR_BASELINE, changedReviews, reviewErrors };
