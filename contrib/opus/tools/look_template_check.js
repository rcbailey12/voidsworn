'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { pinIsHead, ensureCommit } = require('./ci_diff_base');
const ROOT = path.resolve(__dirname, '../../..');
const REVIEWS = 'contrib/neon/reviews/';
const BAR = 'docs/RYANS_BAR.md';

// The merge that landed this check (issue 3308, PR 3322). A main push checks every review changed since then, so
// pushes whose main runs were cancelled are still covered (Artoo on PR 3391).
const BAR_BASELINE = 'b0f0b85b71722270a86b6fd106f99a232190dfe0';

// Ryan's card is the only list of groups and items (issue 4619): each "## " heading and the numbered lines under it.
function barGroups(card) {
  const groups = new Map(), seen = new Set();
  let items;
  for (const line of card.split(/\r?\n/)) {
    const group = /^##\s+(.+?)\s*#*$/.exec(line)?.[1];
    if (group) {
      if (groups.has(group)) throw new Error(`${BAR} repeats the group ${group}`);
      groups.set(group, items = []);
      continue;
    }
    const number = Number(/^\s*(?:[-*+]\s+)?(\d+)[.)]\s/.exec(line)?.[1]);
    if (!number) continue;
    if (!items || seen.has(number)) throw new Error(`${BAR} item ${number} is ${items ? 'repeated' : 'outside a group'}`);
    seen.add(number);
    items.push(number);
  }
  const empty = [...groups].filter(([, numbers]) => !numbers.length).map(([group]) => group);
  if (!groups.size || empty.length) throw new Error(`${BAR} has no items${empty.length ? ' under ' + empty.join(', ') : ''}`);
  return groups;
}
const currentBar = root => barGroups(fs.readFileSync(path.join(root, BAR), 'utf8'));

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

// The card each review answers. A pull request answers the card in its own tree. A main push reads every review since the
// baseline again, so there each one answers the card of the commit that last changed it, which is what its pull request was
// checked against. A line Ryan adds is in force for the next review and never fails the older ones.
function reviewBars(root, pin, files) {
  const now = currentBar(root);
  const bars = new Map(files.map(file => [file, now]));
  if (!files.length || !pinIsHead(root, pin)) return bars;
  const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 1 << 26 });
  const edited = new Set(git('diff', '--name-only', '-z', 'HEAD', '--', REVIEWS).split('\0'));
  const landed = new Map(); // file -> newest commit that changed it
  let commit;
  for (const line of git('log', '--first-parent', '--no-renames', '--name-only', '--format=commit %H', 'HEAD', '--', REVIEWS).split('\n')) {
    if (line.startsWith('commit ')) commit = line.slice(7);
    else if (bars.has(line) && !edited.has(line) && !landed.has(line)) landed.set(line, commit);
  }
  if (!landed.size) return bars;
  const commits = [...new Set(landed.values())];
  const blobs = git('rev-parse', ...commits.map(sha => sha + ':' + BAR)).trim().split('\n');
  const cards = new Map(); // The card changes rarely, so a blob-less checkout fetches only a few old copies.
  for (const blob of blobs) if (!cards.has(blob)) cards.set(blob, barGroups(git('cat-file', 'blob', blob)));
  for (const [file, sha] of landed) bars.set(file, cards.get(blobs[commits.indexOf(sha)]));
  return bars;
}

function reviewErrors(source, groups = currentBar(ROOT)) {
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
      if (!groups.has(group) || seen.has(group)) errors.push(`unexpected or repeated group ${group}`);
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
  for (const [name, numbers] of groups) {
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
    const pin = process.env.CI_PLAN_MAIN;
    const files = changedReviews(ROOT, pin);
    for (const [file, groups] of reviewBars(ROOT, pin, files)) {
      for (const error of reviewErrors(fs.readFileSync(path.join(ROOT, file), 'utf8'), groups)) {
        console.error(`FAIL: ${file}: ${error}`);
        process.exitCode = 1;
      }
    }
    if (!process.exitCode) console.log(`PASS: look_template_check (${files.length} changed look or ear reviews)`);
  } catch (error) { console.error(`FAIL: ${error.message}`); process.exitCode = 1; }
}

module.exports = { BAR_BASELINE, barGroups, changedReviews, reviewBars, reviewErrors };
