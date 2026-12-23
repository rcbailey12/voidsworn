'use strict';
// R594 (issue 4361): did a rebase change nothing but its base? Read-only. Any doubt is CHANGED or ERROR, never EQUIVALENT.
//   node tools/ci/rebase_equiv.js --old <passed sha> --new <head sha> --base origin/main [--allowed-registry <file.txt>]...
// Prints one JSON document. Exit 0 EQUIVALENT, 1 CHANGED (with the exact hunks), 2 ERROR (nothing was proved).
//
// EQUIVALENT needs all five:
//   1. the new head merges cleanly into the base (git merge-tree --write-tree);
//   2. git's own merge of the old branch onto the new branch's base gives the new head's tree, file for file. This is what
//      catches a hunk that kept its text but moved, which comparing patch text alone cannot see;
//   3. the whole branch adds and removes the same lines, in the same order, in the same files;
//   4. main changed no line of the top-level function, class, declaration or section around any of those hunks. Main can
//      swap two names or flip a condition around a hunk that git then replays cleanly, so tests 2 and 3 pass and the
//      meaning changes;
//   5. git range-diff pairs every commit in order, and a pair it marks "!" differs only in context lines or message.
// An allowed registry (a one-line-per-entry list) skips only tests 2 and 4, because parallel additions may land in another order.
// Its own added and removed lines must still be the reviewed ones.
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { parseArgs } = require('node:util');

const ROOT = path.resolve(__dirname, '../..');
// The two lists .gitattributes marks merge=union.
const REGISTRY = ['godot/tools/ci/godot_check_times.txt', 'godot/tools/ci/godot_checks.txt'];
const VERSION = 1;
const SHA = /^[0-9a-f]{40}$/;

function gitIn(cwd) {
  // Hooks export repository paths, and a local replace ref could stand in for the real commit.
  const env = { ...process.env, GIT_NO_REPLACE_OBJECTS: '1', LC_ALL: 'C' };
  for (const name of ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_COMMON_DIR', 'GIT_INDEX_FILE', 'GIT_EXTERNAL_DIFF', 'GIT_DIFF_OPTS']) delete env[name];
  // latin1 keeps every byte distinct, so two different invalid UTF-8 lines never compare equal.
  return (args, codes = [0]) => {
    const r = spawnSync('git', ['--literal-pathspecs', '-c', 'diff.algorithm=myers', '-c', 'merge.renames=true',
      '-c', 'merge.directoryRenames=conflict', '-c', 'merge.renormalize=false', ...args],
    { cwd, env, encoding: 'latin1', maxBuffer: 1 << 29, windowsHide: true });
    if (r.error) throw r.error;
    if (!codes.includes(r.status)) {
      throw new Error(`git ${args.find(a => !a.startsWith('-'))} failed: ${(r.stderr || '').trim() || 'exit ' + r.status}`);
    }
    return { out: r.stdout, code: r.status };
  };
}

const utf8 = text => Buffer.from(text, 'latin1').toString('utf8');
const nul = text => text.split('\0').filter(Boolean);

// path -> { status, oldMode, newMode, oldOid, newOid }
function entries(git, from, to) {
  const raw = nul(git(['diff-tree', '-r', '-z', '--raw', '--no-abbrev', '--no-renames', from, to]).out);
  const found = new Map();
  for (let i = 0; i < raw.length; i += 2) {
    const [oldMode, newMode, oldOid, newOid, status] = raw[i].replace(/^:/, '').split(' ');
    if (!status || raw[i + 1] === undefined) throw new Error('Could not read the changed file list');
    found.set(raw[i + 1], { status, oldMode, newMode, oldOid, newOid });
  }
  return found;
}

// Changed lines only. --text and the --no- flags stop attributes and local settings from hiding a change.
function hunks(git, from, to, file) {
  const { out } = git(['diff', '-U0', '--text', '--full-index', '--no-renames', '--no-color', '--no-ext-diff', '--no-textconv',
    '--no-indent-heuristic', '--ignore-submodules=none', from, to, '--', file]);
  const found = [];
  for (const line of out.split('\n')) {
    if (line.startsWith('@@ ')) found.push({ at: line, lines: [] });
    else if (found.length && line) found.at(-1).lines.push(line);
  }
  return found;
}

// The kinds of top-level line that can own the text below them, for text that no block below catches. The nearest of each counts.
const OWNERS = [
  /^[A-Za-z_$]/, // git's own default for a function line
  /^(?:(?:export|default|async|static|abstract|public|private)\s+)*(?:func|function|def|class|class_name|struct|enum|interface)\b/,
  /^[A-Za-z_$@].*(?:"""|'''|`)/,
];
const HEADINGS = [1, 2, 3, 4, 5, 6].map(level => new RegExp(`^#{${level}}\\s`));
const COMMENT = /^\s*(?:#|\/\/|\/\*|\*)/;
// A line that starts a new top-level block. Closing brackets, a brace alone and "else" belong to the block above them.
function startsBlock(file) {
  if (/\.(?:md|markdown)$/i.test(file)) return line => /^#{1,6}\s/.test(line);
  if (/\.(?:tscn|tres|godot|cfg|ini|toml|import)$/i.test(file)) return line => line.startsWith('[');
  if (/\.(?:bat|cmd)$/i.test(file)) return line => /^:[A-Za-z_]/.test(line);
  return line => /^[\w$@[<-]/.test(line) && !/^(?:else|elif|elseif|except|finally|catch|then|do|done|fi|esac)\b/i.test(line);
}

// The complete top-level blocks a hunk touches: whole functions, classes and sections, with every signature line and every
// condition in them. If main changed any line there, a person has to look. A guess at the one line that matters can be wrong.
function enclosing(text, at, count, file) {
  const starts = startsBlock(file), prose = /\.(?:md|markdown)$/i.test(file);
  const blank = i => !text[i].trim();
  // Top-level looking lines inside a string (an embedded shader) start nothing. A miscount only makes a block larger.
  const quote = /\.[cm]?[jt]s$/i.test(file) ? /`/g : /"""|'''/g;
  const start = [];
  let open = false;
  for (const line of text) {
    start.push(!open && starts(line));
    if (!prose && (line.match(quote) || []).length % 2) open = !open;
  }
  let first = at, last = at + count - 1;
  while (first < (count ? last : text.length) && blank(first)) first++;
  const found = [];
  // A gap between two blocks is inside neither.
  if (count || (first < text.length && !start[first])) {
    while (first > 0 && !start[first]) first--;
    // A decorator on its own line belongs to what follows it.
    while (first > 0 && /^@\w+(?:\(.*\))?\s*$/.test(text[first - 1])) first--;
    last = Math.max(last, first);
    while (last + 1 < text.length && !start[last + 1]) last++;
    // Blank lines and comments at the end lead into the next block.
    while (last > first && last >= at + count && (blank(last) || (!prose && /^\S/.test(text[last]) && COMMENT.test(text[last])))) last--;
    found.push(...text.slice(first, last + 1));
  }
  for (const kind of prose ? HEADINGS : OWNERS) {
    let i = at - 1;
    while (i >= 0 && !kind.test(text[i])) i--;
    if (i >= 0) found.push(text[i]);
  }
  // Shader conditions can wrap whole functions.
  if (!prose) found.push(...text.slice(0, at).filter(line => /^\s*#(?:if|ifdef|ifndef|elif|else|endif)\b/.test(line)));
  return found;
}

// What each hunk sits in, in the file before the change and in the file after it.
function places(git, entry, list, file) {
  const read = oid => git(['cat-file', 'blob', oid]).out.split('\n').map(line => line.replace(/\r$/, ''));
  const before = read(entry.oldOid), after = read(entry.newOid);
  return list.map(h => {
    const m = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/.exec(h.at);
    if (!m) throw new Error('Could not read a hunk of ' + utf8(file));
    // With a count of 0 the number names the line above the gap.
    const side = (text, line, count = '1') => enclosing(text, Number(line) - (count === '0' ? 0 : 1), Number(count), file);
    return { before: side(before, m[1], m[2]), after: side(after, m[3], m[4]) };
  });
}

const show = list => list.map(h => h.lines.some(line => line.includes('\0')) ? { at: h.at, binary: true }
  : { at: utf8(h.at), lines: h.lines.map(utf8) });

// Compare two patches by what each one adds and removes, and by what encloses it. Other context and line numbers do not count.
function comparePatches(git, [oldFrom, oldTo], [newFrom, newTo], where, registry) {
  const before = entries(git, oldFrom, oldTo), after = entries(git, newFrom, newTo);
  const changes = [];
  for (const file of [...new Set([...before.keys(), ...after.keys()])].sort()) {
    const a = before.get(file), b = after.get(file);
    const report = (reason, oldOnly = [], newOnly = []) =>
      changes.push({ where, file: utf8(file), reason, oldOnly: show(oldOnly), newOnly: show(newOnly) });
    if (!a) { report('only the new head changes this file', [], hunks(git, newFrom, newTo, file)); continue; }
    if (!b) { report('only the old head changes this file', hunks(git, oldFrom, oldTo, file)); continue; }
    if (a.oldOid === b.oldOid && a.newOid === b.newOid && a.oldMode === b.oldMode && a.newMode === b.newMode) continue;
    if (a.status !== b.status || a.oldMode !== b.oldMode || a.newMode !== b.newMode) {
      report(`file change ${a.status} ${a.oldMode} to ${a.newMode} became ${b.status} ${b.oldMode} to ${b.newMode}`,
        hunks(git, oldFrom, oldTo, file), hunks(git, newFrom, newTo, file));
      continue;
    }
    const was = hunks(git, oldFrom, oldTo, file), now = hunks(git, newFrom, newTo, file);
    const text = list => list.flatMap(h => h.lines).join('\n');
    if (text(was) === text(now)) {
      // An added or deleted file is all hunk. The entries of a registry have no enclosing line.
      if (registry.has(utf8(file)) || a.status !== 'M' || a.oldMode === '160000') continue;
      if (was.length !== now.length || was.some((h, i) => text([h]) !== text([now[i]]))) {
        report('the same lines are split into other hunks, so their place is uncertain', was, now);
        continue;
      }
      const there = places(git, a, was, file), here = places(git, b, now, file);
      const moved = was.map((_, i) => i).filter(i => JSON.stringify(there[i]) !== JSON.stringify(here[i]));
      if (moved.length) {
        report('the enclosing function, block or section differs', moved.map(i => was[i]), moved.map(i => now[i]));
        // Name the lines that differ. When only their order does, give all of them.
        const differ = (one, other) => {
          const lines = [...one.before, ...one.after], left = new Set([...other.before, ...other.after]);
          const own = lines.filter(line => !left.has(line));
          return [...new Set(own.length ? own : lines)].map(utf8);
        };
        changes.at(-1).enclosing = moved.map(i => ({ old: differ(there[i], here[i]), new: differ(here[i], there[i]) }));
      }
      continue;
    }
    const only = (list, other) => {
      const left = other.map(h => h.lines.join('\n'));
      return list.filter(h => {
        const i = left.indexOf(h.lines.join('\n'));
        if (i >= 0) left.splice(i, 1);
        return i < 0;
      });
    };
    const oldOnly = only(was, now), newOnly = only(now, was);
    // The same hunks in another order still count as a change.
    if (oldOnly.length || newOnly.length) report('changed lines differ', oldOnly, newOnly);
    else report('changed lines are in another order', was, now);
  }
  return changes;
}

function commitPairs(git, oldBase, oldSha, newBase, newSha) {
  const { out } = git(['range-diff', '--no-color', '--no-notes', '--no-patch', '--no-abbrev', '--creation-factor=100',
    `${oldBase}..${oldSha}`, `${newBase}..${newSha}`]);
  const pairs = out.split('\n').filter(Boolean).map(line => {
    const m = /^\s*(?:\d+|-):\s+([0-9a-f]{40}|-+) ([=!<>])\s+(\d+|-):\s+([0-9a-f]{40}|-+)(?: |$)/.exec(line);
    if (!m) throw new Error('Could not read git range-diff: ' + utf8(line));
    const sha = text => SHA.test(text) ? text : null;
    return { old: sha(m[1]), new: sha(m[4]), mark: m[2], position: Number(m[3]) };
  });
  // range-diff leaves merges out. Test 3 still covers what a merge commit changed.
  for (const [side, range] of [['old', `${oldBase}..${oldSha}`], ['new', `${newBase}..${newSha}`]]) {
    const expected = Number(git(['rev-list', '--count', '--no-merges', range]).out);
    const seen = pairs.filter(p => p[side]).length;
    if (!expected || seen !== expected) throw new Error(`git range-diff listed ${seen} of ${expected} ${side} commits`);
  }
  return pairs;
}

function compare({ old, new: head, base, allowedRegistry = REGISTRY, cwd = ROOT }) {
  const git = gitIn(cwd);
  const commit = ref => {
    if (typeof ref !== 'string' || !ref) throw new Error('--old, --new and --base are all required');
    const sha = git(['rev-parse', '--verify', '--quiet', '--end-of-options', ref + '^{commit}'], [0, 1, 128]).out.trim();
    if (!SHA.test(sha)) throw new Error('Not a commit in this repository, fetch it first: ' + ref);
    return sha;
  };
  for (const file of allowedRegistry) {
    // Order can matter in code, so only plain lists qualify.
    if (!/^[\w.-]+(?:\/[\w.-]+)*\.txt$/.test(file) || file.split('/').includes('..')) {
      throw new Error('An allowed registry must be one repo path ending in .txt: ' + file);
    }
  }
  const oldSha = commit(old), newSha = commit(head), baseSha = commit(base);
  const shallow = path.resolve(cwd, git(['rev-parse', '--git-path', 'shallow']).out.trim());
  const cut = new Set(fs.existsSync(shallow) ? fs.readFileSync(shallow, 'utf8').split(/\s+/).filter(Boolean) : []);
  const mergeBase = sha => {
    const found = git(['merge-base', '--all', baseSha, sha], [0, 1]).out.split('\n').filter(Boolean);
    if (found.length !== 1) throw new Error(`Expected one merge base for ${sha}, found ${found.length}`);
    if (found[0] === sha) throw new Error(`${sha} is already on the base, so there is no branch to compare`);
    // A shallow clone is fine unless its cut falls after the merge base, where missing history could hide a newer one.
    for (const tip of [baseSha, sha]) {
      if (git(['rev-list', `${found[0]}..${tip}`]).out.split('\n').some(id => cut.has(id))) {
        throw new Error('This shallow clone is cut after the merge base. Run git fetch --unshallow first');
      }
    }
    return found[0];
  };
  const oldBase = mergeBase(oldSha), newBase = mergeBase(newSha);
  const registry = new Set(allowedRegistry);
  const reasons = [], changes = [];

  // Merge rules come from the trusted base, not from a .gitattributes the branch may have edited.
  const mergeTree = (...args) => {
    const { out, code } = git([`--attr-source=${newBase}`, 'merge-tree', '--write-tree', '--name-only', '--no-messages', '-z', ...args], [0, 1]);
    const [tree, ...conflicts] = nul(out);
    if (!SHA.test(tree || '')) throw new Error('git merge-tree gave no tree');
    return { tree, clean: code === 0, conflicts: [...new Set(conflicts)].map(utf8) };
  };
  const merged = mergeTree(baseSha, newSha);
  if (!merged.clean) reasons.push('the new head conflicts with the base in ' + (merged.conflicts.join(', ') || 'an unnamed file'));

  const replay = mergeTree('--merge-base=' + oldBase, newBase, oldSha);
  const byHand = replay.conflicts.filter(file => !registry.has(file));
  if (!replay.clean && !replay.conflicts.length) reasons.push('replaying the old branch conflicts in an unnamed file');
  if (byHand.length) reasons.push('a conflict was resolved by hand in ' + byHand.join(', '));
  const placed = [];
  for (const file of entries(git, replay.tree, newSha).keys()) {
    if (registry.has(utf8(file))) placed.push(utf8(file));
    else changes.push({ where: 'tree', file: utf8(file), reason: "differs from git's own replay of the old branch", oldOnly: [],
      newOnly: show(hunks(git, replay.tree, newSha, file)) });
  }

  changes.push(...comparePatches(git, [oldBase, oldSha], [newBase, newSha], 'branch', registry));
  const pairs = commitPairs(git, oldBase, oldSha, newBase, newSha);
  let last = 0;
  for (const pair of pairs) {
    if (!pair.old || !pair.new) {
      reasons.push(pair.old ? `commit ${pair.old} was dropped` : `commit ${pair.new} was added`);
      continue;
    }
    if (pair.mark === '!') changes.push(...comparePatches(git, [pair.old + '^', pair.old], [pair.new + '^', pair.new], 'commit ' + pair.new, registry));
    else if (pair.mark !== '=') reasons.push(`git range-diff marked ${pair.new} "${pair.mark}"`);
  }
  // range-diff prints pairs in the new order, so the old order is what can jump.
  const order = git(['rev-list', '--reverse', '--topo-order', '--no-merges', `${oldBase}..${oldSha}`]).out.split('\n');
  for (const pair of pairs.filter(p => p.old && p.new).sort((a, b) => a.position - b.position)) {
    const at = order.indexOf(pair.old) + 1;
    if (at < last) reasons.push(`commit ${pair.new} was reordered`);
    last = Math.max(last, at);
  }
  if (changes.length) reasons.push(`${changes.length} changed file comparison(s), listed in changes`);
  return {
    tool: 'rebase_equiv', version: VERSION, status: reasons.length ? 'CHANGED' : 'EQUIVALENT',
    old: oldSha, new: newSha, base: baseSha, oldBase, newBase, allowedRegistry: [...registry].sort(),
    mergedTree: merged.tree, replayTree: replay.tree, registryPlacedByHand: placed.sort(),
    commits: pairs.map(({ old: a, new: b, mark }) => ({ old: a, new: b, mark })), reasons, changes,
  };
}

function main(argv) {
  let result;
  try {
    const { values } = parseArgs({ args: argv, options: { old: { type: 'string' }, new: { type: 'string' }, base: { type: 'string' },
      'allowed-registry': { type: 'string', multiple: true } } });
    result = compare({ old: values.old, new: values.new, base: values.base, allowedRegistry: values['allowed-registry'] });
  } catch (error) {
    result = { tool: 'rebase_equiv', version: VERSION, status: 'ERROR', error: error.message };
  }
  process.stdout.write(JSON.stringify(result, null, 2) + '\n');
  process.exitCode = { EQUIVALENT: 0, CHANGED: 1 }[result.status] ?? 2;
}

if (require.main === module) main(process.argv.slice(2));
module.exports = { REGISTRY, VERSION, compare };
