'use strict';
// R594 (issue 4361): did a rebase change nothing but its base? Read-only. Any doubt is CHANGED or ERROR, never EQUIVALENT.
//   node tools/ci/rebase_equiv.js --old <passed sha> --new <head sha> --base origin/main
// Prints one JSON document. Exit 0 EQUIVALENT, 1 CHANGED (with the exact hunks), 2 ERROR (nothing was proved).
//
// EQUIVALENT needs all three:
//   1. the new head sits on the base commit itself;
//   2. the branch changes the same files as before, and the content and mode of every one are the reviewed ones;
//   3. main touched none of those files since the old base.
// So the new head is main with the reviewed files put in place, whole. Nothing here reads code: four review rounds each broke
// a version that tried to tell which function a change was in.
// The one exception is the flat check list. Main may add rows to it if the branch still adds and removes the same rows.
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { parseArgs } = require('node:util');

const ROOT = path.resolve(__dirname, '../..');
// One independent row for each check script, in any order. The classes are the ones godot_registry.js accepts.
const REGISTRY = 'godot/tools/ci/godot_checks.txt';
const ROW = /^(?:headless|gpu|retired|removed)\|([^|]+)\|/;
// 2: whole files. A receipt from version 1 allowed main to change other parts of a reviewed file.
const VERSION = 2;
const SHA = /^[0-9a-f]{40}$/;

function gitIn(cwd) {
  // Hooks export repository paths, and a local replace ref could stand in for the real commit.
  const env = { ...process.env, GIT_NO_REPLACE_OBJECTS: '1', LC_ALL: 'C' };
  for (const name of ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_COMMON_DIR', 'GIT_INDEX_FILE', 'GIT_EXTERNAL_DIFF', 'GIT_DIFF_OPTS']) delete env[name];
  // latin1 keeps every byte distinct, so two different invalid UTF-8 lines never compare equal.
  return (args, codes = [0], input = '') => {
    const r = spawnSync('git', ['--literal-pathspecs', ...args], { cwd, env, input, encoding: 'latin1', maxBuffer: 1 << 29, windowsHide: true });
    if (r.error) throw r.error;
    if (!codes.includes(r.status)) {
      throw new Error(`git ${args[0]} failed: ${(r.stderr || '').trim() || 'exit ' + r.status}`);
    }
    return r.stdout;
  };
}

const utf8 = text => Buffer.from(text, 'latin1').toString('utf8');

// path -> { oldMode, newMode, oldOid, newOid }. A rename is a deleted file and an added one.
function entries(git, from, to) {
  const raw = git(['diff-tree', '-r', '-z', '--raw', '--no-abbrev', '--no-renames', from, to]).split('\0').filter(Boolean);
  const found = new Map();
  for (let i = 0; i < raw.length; i += 2) {
    const [oldMode, newMode, oldOid, newOid, status] = raw[i].replace(/^:/, '').split(' ');
    if (!status || raw[i + 1] === undefined) throw new Error('Could not read the changed file list');
    found.set(raw[i + 1], { oldMode, newMode, oldOid, newOid });
  }
  return found;
}

// For the report only. --text and the --no- flags stop attributes and local settings from hiding a change.
function hunks(git, from, to, file) {
  const out = git(['diff', '-U0', '--text', '--full-index', '--no-renames', '--no-color', '--no-ext-diff', '--no-textconv',
    '--ignore-submodules=none', from, to, '--', file]);
  const found = [];
  for (const line of out.split('\n')) {
    if (line.startsWith('@@ ')) found.push({ at: line, lines: [] });
    else if (found.length && line) found.at(-1).lines.push(line);
  }
  return found.map(h => h.lines.some(line => line.includes('\0')) ? { at: h.at, binary: true } : { at: utf8(h.at), lines: h.lines.map(utf8) });
}

// Why the check list is not the reviewed change plus rows from main, or '' when it is.
function registryProblem(git, was, now) {
  for (const entry of [was, now]) {
    if (entry.oldMode !== '100644' || entry.newMode !== '100644') return 'the check list was added, deleted or changed its mode';
  }
  const [oldBase, oldHead, newBase, newHead] = [was.oldOid, was.newOid, now.oldOid, now.newOid]
    .map(oid => git(['cat-file', 'blob', oid]).split('\n'));
  if ([oldBase, oldHead, newBase, newHead].some(list => new Set(list).size !== list.length)) return 'the check list holds a line twice';
  const minus = (list, other) => { const gone = new Set(other); return list.filter(line => !gone.has(line)); };
  const same = (a, b) => a.length === b.length && a.every((line, i) => line === b[i]);
  const added = minus(oldHead, oldBase), removed = minus(oldBase, oldHead), theirs = minus(newBase, oldBase);
  if (!same(minus(newBase, theirs), oldBase)) return 'main changed, moved or removed a line of the check list';
  const script = line => ROW.exec(line)?.[1];
  if (![...added, ...removed, ...theirs].every(script)) return 'a line that is not a check row changed';
  const mine = new Set([...added, ...removed].map(script));
  if (theirs.some(line => mine.has(script(line)))) return 'main added a row for a script this branch lists';
  if (!same(minus(newHead, newBase).sort(), [...added].sort()) || !same(minus(newBase, newHead).sort(), [...removed].sort())) {
    return 'the branch adds or removes other rows than the reviewed ones';
  }
  // Take the changed rows out of each side. What is left has to be in the same order.
  if (!same(minus(oldHead, added), minus(oldBase, removed)) || !same(minus(newHead, added), minus(newBase, removed))) return 'other rows were moved';
  return '';
}

function compare({ old, new: head, base, cwd = ROOT }) {
  const git = gitIn(cwd);
  const refs = [old, head, base];
  if (refs.some(ref => typeof ref !== 'string' || !ref)) throw new Error('--old, --new and --base are all required');
  if (refs.some(ref => /\s/.test(ref))) throw new Error('--old, --new and --base each name one commit');
  const found = git(['cat-file', '--batch-check'], [0], refs.map(ref => ref + '^{commit}\n').join('')).trim().split('\n');
  const [oldSha, newSha, baseSha] = refs.map((ref, i) => {
    const [sha, type] = (found[i] || '').split(' ');
    if (!SHA.test(sha) || type !== 'commit') throw new Error('Not a commit in this repository, fetch it first: ' + ref);
    return sha;
  });
  const mergeBase = sha => {
    const found = git(['merge-base', '--all', baseSha, sha], [0, 1]).split('\n').filter(Boolean);
    if (found.length !== 1) throw new Error(`Expected one merge base for ${sha}, found ${found.length}`);
    if (found[0] === sha) throw new Error(`${sha} is already on the base, so there is no branch to compare`);
    return found[0];
  };
  const oldBase = mergeBase(oldSha), newBase = mergeBase(newSha);
  // A shallow clone is fine unless its cut falls after the old merge base, where missing history could hide a newer one.
  const shallow = path.resolve(cwd, git(['rev-parse', '--git-path', 'shallow']).trim());
  if (fs.existsSync(shallow)) {
    const cut = new Set(fs.readFileSync(shallow, 'utf8').split(/\s+/).filter(Boolean));
    if (git(['rev-list', baseSha, oldSha, '^' + oldBase]).split('\n').some(id => cut.has(id))) {
      throw new Error('This shallow clone is cut after the merge base. Run git fetch --unshallow first');
    }
  }
  const reasons = [], changes = [];
  const done = () => ({
    tool: 'rebase_equiv', version: VERSION, status: reasons.length ? 'CHANGED' : 'EQUIVALENT',
    old: oldSha, new: newSha, base: baseSha, oldBase, newBase, reasons, changes,
  });
  if (newBase !== baseSha) {
    reasons.push(`the new head is behind the base: it starts at ${newBase}, not ${baseSha}. Rebase it onto the base first`);
    return done();
  }

  const before = entries(git, oldBase, oldSha), after = entries(git, newBase, newSha), main = entries(git, oldBase, newBase);
  // Windows holds Bank.gd and bank.gd in one file.
  const fold = file => utf8(file).toLowerCase();
  const touched = new Map([...main.keys()].map(file => [fold(file), file]));
  for (const file of [...new Set([...before.keys(), ...after.keys()])].sort()) {
    const a = before.get(file), b = after.get(file), theirs = touched.get(fold(file));
    let reason = '';
    if (!a) reason = 'only the new head changes this file';
    else if (!b) reason = 'only the old head changes this file';
    else if (file === REGISTRY && theirs === file) reason = registryProblem(git, a, b);
    else if (theirs !== undefined) reason = 'main changed this file too';
    else if (a.newOid !== b.newOid || a.newMode !== b.newMode) reason = 'the file is not the reviewed one';
    if (!reason) continue;
    const mine = a ? hunks(git, oldBase, oldSha, file) : [], now = b ? hunks(git, newBase, newSha, file) : [];
    // Leave out the hunks both sides have. When only their place differs, show them all.
    const without = (list, other) => list.filter(h => !other.some(o => JSON.stringify(o.lines) === JSON.stringify(h.lines)));
    const [oldOnly, newOnly] = [without(mine, now), without(now, mine)];
    const moved = !oldOnly.length && !newOnly.length;
    changes.push({ file: utf8(file), reason, oldOnly: moved ? mine : oldOnly, newOnly: moved ? now : newOnly,
      main: theirs === undefined ? [] : hunks(git, oldBase, newBase, theirs) });
  }
  if (changes.length) reasons.push(`${changes.length} file(s) need a review: ${changes.map(c => `${c.file} (${c.reason})`).join(', ')}`);
  return done();
}

function main(argv) {
  let result;
  try {
    const { values } = parseArgs({ args: argv, options: { old: { type: 'string' }, new: { type: 'string' }, base: { type: 'string' } } });
    result = compare(values);
  } catch (error) {
    result = { tool: 'rebase_equiv', version: VERSION, status: 'ERROR', error: error.message };
  }
  process.stdout.write(JSON.stringify(result, null, 2) + '\n');
  process.exitCode = { EQUIVALENT: 0, CHANGED: 1 }[result.status] ?? 2;
}

if (require.main === module) main(process.argv.slice(2));
module.exports = { REGISTRY, VERSION, compare };
