'use strict';
// Issue 4361 (R594): tools/ci/rebase_equiv.js says EQUIVALENT only when the new head is main with the reviewed files put in
// whole. Real Git in one TEMP repository. No network, no pushes. One git fast-import makes every commit, to stay quick.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const { Worker } = require('node:worker_threads');
const CLI = path.resolve(__dirname, '../../../tools/ci/rebase_equiv.js');
const { REGISTRY: LIST, VERSION, compare } = require(CLI);

const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'rebase-equiv-'));
const env = { ...process.env };
for (const name of Object.keys(env)) if (/^GIT_/i.test(name)) delete env[name];
// A GitHub runner has no Git name or email. So that a PC fails there too, leave out its own settings, and let
// user.useConfigOnly below stop Windows from making a name up.
Object.assign(env, { GIT_CONFIG_NOSYSTEM: '1', GIT_CONFIG_GLOBAL: '/dev/null' });
for (const role of ['AUTHOR', 'COMMITTER']) Object.assign(env, { [`GIT_${role}_NAME`]: 'Fixture', [`GIT_${role}_EMAIL`]: 'fixture@example.invalid' });
const git = (args, input) => execFileSync('git', args, { cwd, env, input, encoding: 'utf8', windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'] }).trim();

// commit() only writes down what to make and returns a mark. id() is its SHA once the import has run.
const stream = [], ids = new Map();
let marks = 0;
function commit(parents, files, message = 'Work') {
  const mark = ':' + ++marks, say = text => stream.push(Buffer.from(text));
  const data = value => { const bytes = Buffer.from(value); say(`data ${bytes.length}\n`); stream.push(bytes); say('\n'); };
  say(`commit refs/fixture/${marks}\nmark ${mark}\ncommitter Fixture <fixture@example.invalid> ${1700000000 + marks} +0000\n`);
  data(message);
  [].concat(parents ?? []).forEach((p, i) => say(`${i ? 'merge' : 'from'} ${p}\n`));
  for (const [file, value] of Object.entries(files)) {
    if (value === null) { say(`D ${file}\n`); continue; }
    const { text, mode } = value.text === undefined ? { text: value, mode: '100644' } : value;
    say(`M ${mode} inline ${file}\n`);
    data(text);
  }
  say('\n');
  return mark;
}
const id = mark => ids.get(mark) ?? mark;

const queue = [];
const check = (name, expected, old, head, base, test = () => {}) => queue.push({ args: () => ({ old: id(old), new: id(head), base: id(base), cwd }), test: result => {
  assert.equal(result.status, expected, name + '\n' + JSON.stringify(result, null, 2));
  assert.equal(result.reasons.length === 0, expected === 'EQUIVALENT', name);
  assert.deepEqual([result.old, result.new, result.base], [id(old), id(head), id(base)], name);
  test(result);
} });
// Each comparison waits on several Git processes, so a few threads share them out.
async function answers(list) {
  const threads = Math.min(6, os.availableParallelism());
  const parts = await Promise.all(Array.from({ length: threads }, (_, i) => new Promise((resolve, reject) => {
    new Worker(`const { parentPort, workerData: { CLI, list } } = require('node:worker_threads');
      parentPort.postMessage(list.map(args => require(CLI).compare(args)));`, { eval: true, workerData: { CLI, list: list.filter((_, n) => n % threads === i) } })
      .once('message', resolve).once('error', reject);
  })));
  return list.map((_, n) => parts[n % threads][Math.floor(n / threads)]);
}
const because = reason => r => assert.match(r.reasons.join('\n'), reason);
const lines = list => list.flatMap(h => h.lines);

const APP = 'godot/app.gd', DOC = 'docs/guide.md', YML = '.github/workflows/checks.yml';
const app = (gain = 1) => `func pay():\n\tvar a := 1\n\tvar b := 2\n\tb += ${gain}\n\treturn b\n\nfunc other():\n\tpass\n`;
const row = (name, kind = 'headless') => `${kind}|fx/test/${name}.gd|-|-|${name}`;
const list = (...rows) => ['# checks', row('a'), ...rows, row('z'), ''].join('\n');

const root = commit(null, { [APP]: app(), [LIST]: list(), [DOC]: 'One\n', [YML]: 'jobs: 1\n', 'tools/x.js': 'x\n', 'godot/gone.gd': 'old\n', 'other.txt': 'x\n' }, 'Root');
// The reviewed branch: an edit, a new file, a deleted file and one check row. Main changes other files and adds its own row.
const work = { [APP]: app(5), 'godot/new.gd': 'extends Node\n', 'godot/gone.gd': null };
const mine = row('mine'), theirs = row('theirs');
const old = commit(root, { ...work, [LIST]: list(mine) }, 'Mine');
const elsewhere = { [DOC]: 'Two\n', [YML]: 'jobs: 2\n', 'tools/x.js': 'y\n', 'tools/more.js': 'z\n' };
const main = commit(root, { ...elsewhere, [LIST]: list(theirs) }, 'Main');
const head = (files = {}, rows = [theirs, mine], message = 'Mine') => commit(main, { ...work, [LIST]: list(...rows), ...files }, message);
const good = head();

// A pure rebase.
const quiet = commit(root, elsewhere, 'Main with no check row');
check('main changed other workflows, scripts and documents', 'EQUIVALENT', old, commit(quiet, { ...work, [LIST]: list(mine) }), quiet,
  r => { assert.deepEqual([r.changes, r.version], [[], VERSION]); });
check('main also added a check row', 'EQUIVALENT', old, good, main);
check('the check rows are in the other order', 'EQUIVALENT', old, head({}, [mine, theirs]), main);
check('one commit split in two', 'EQUIVALENT', old, commit(commit(main, { [APP]: app(5) }), { ...work, [LIST]: list(theirs, mine) }), main);
check('main merged into the branch', 'EQUIVALENT', old, commit([old, main], { ...elsewhere, [LIST]: list(theirs, mine) }, 'Merge main'), main);
{
  const back = commit(commit(root, { [APP]: app(9) }), { [APP]: app() }, 'Revert');
  check('main changed a reviewed file and put it back', 'EQUIVALENT', old, commit(back, { ...work, [LIST]: list(mine) }), back);
}

// Main and the branch both changed a file. It never matters where or in what language. These fooled the versions that read code.
{
  const both = {
    'godot/sibling.gd': [app(), text => text.replace('b += 1', 'b += 5'), text => text.replace('func other', 'func another')],
    'tools/decorated.py': ['@functools.lru_cache(maxsize=0)\ndef f(x):\n    a = 1\n    b = 2\n    return x\n', text => text.replace('return x', 'return x + 1'), text => text.replace('=0', '=32')],
    'godot/rpc.gd': ['@rpc("authority") # update\nfunc f(x):\n\tvar a := 1\n\tvar b := 2\n\treturn x\n', text => text.replace('return x', 'return x + 1'), text => text.replace('authority', 'any_peer')],
    'godot/a.gdshader': ['#if defined(OPEN) && \\\n  defined(ALLOW)\nvoid fragment() {\n  float x = 1.0;\n  float y = 2.0;\n  use(x);\n}\n#endif\n', text => text.replace('use(x)', 'use(y)'), text => text.replace('  defined', '  !defined')],
    'tools/divide.js': ['if (ok) {\n  const n = x++ / 2; // }}\n  const m = obj.in / 2; // }}\n  function inner() {\n    let a = 1;\n    let b = 2;\n    return a;\n  }\n}\n', text => text.replace('return a', 'return b'), text => text.replace('(ok)', '(!ok)')],
    'godot/raw.gd': ['func f():\n\tif ok:\n\t\tvar p := r"\\"\n\t\tvar s := "\nconst X = 1\n" # "\n\t\tvar a := 1\n\t\tvar b := 2\n\t\tuse(a)\n', text => text.replace('use(a)', 'use(b)'), text => text.replace('if ok', 'if not ok')],
    'godot/quoted.gd': ['# """\nfunc f():\n\tif ok:\n\t\tvar a := 1\n\t\tcode = """\nvoid fragment() {\n  use(x);\n}\n"""\n', text => text.replace('use(x)', 'use(y)'), text => text.replace('if ok', 'if not ok')],
    'docs/far.md': ['# A\n\none\n\n# B\n\ntwo\n\n# C\n\nthree\n', text => text.replace('three', 'four'), text => text.replace('one', 'five')],
    'godot/ends.json': ['[\n1,\n2,\n3,\n4,\n5\n]\n', text => text.replace('1', '10'), text => text.replace('5', '50')],
  };
  const part = pick => Object.fromEntries(Object.entries(both).map(([file, value]) => [file, pick(value)]));
  for (const [text, ours, others] of Object.values(both)) assert.ok(ours(text) !== text && others(text) !== text);
  const from = commit(root, part(([text]) => text), 'Start');
  const to = commit(from, part(([text, , others]) => others(text)), 'Main');
  check('main changed the same files elsewhere', 'CHANGED', commit(from, part(([text, ours]) => ours(text))),
    commit(to, part(([text, ours, others]) => ours(others(text)))), to, r => {
      assert.deepEqual(r.changes.map(c => c.file), Object.keys(both).sort());
      for (const c of r.changes) assert.ok(/main changed this file too/.test(c.reason) && lines(c.main).length, c.file);
    });
}
const mode = { [APP]: { text: app(), mode: '100755' } }, clash = commit(root, mode, 'Main made it executable');
check('main changed only the mode', 'CHANGED', old, commit(clash, { ...work, [LIST]: list(mine) }), clash, because(/main changed this file too/));
const taken = commit(root, { [APP]: app(5) }, 'Main made the same edit');
check('main already has a reviewed edit', 'CHANGED', old, commit(taken, { ...work, [LIST]: list(mine) }), taken, because(/app\.gd \(only the old head/));
const gone = commit(root, { [APP]: null, 'godot/moved.gd': app() }, 'Main renamed it');
check('main renamed a reviewed file', 'CHANGED', old, commit(gone, { ...work, [LIST]: list(mine) }), gone, because(/main changed this file too/));
const twin = commit(root, { 'godot/new.gd': 'extends Node2D\n' }, 'Main made the same new file');
check('main added the file the branch adds', 'CHANGED', old, commit(twin, { ...work, [LIST]: list(mine) }), twin, because(/new\.gd \(main changed/));
const cased = commit(root, { 'godot/NEW.gd': 'extends Node2D\n' }, 'Main, other case');
check('main added it in another letter case', 'CHANGED', old, commit(cased, { ...work, [LIST]: list(mine) }), cased, because(/new\.gd \(main changed/));

// The branch is not the reviewed one.
check('one line edited', 'CHANGED', old, head({ [APP]: app(6) }), main, r => {
  assert.deepEqual([lines(r.changes[0].oldOnly), lines(r.changes[0].newOnly)], [['-\tb += 1', '+\tb += 5'], ['-\tb += 1', '+\tb += 6']]);
  assert.equal(r.changes.length, 1);
});
check('white space only', 'CHANGED', old, head({ [APP]: app('5 ') }), main);
check('the same lines in another place', 'CHANGED', commit(root, { [DOC]: 'One\nx\n' }), commit(main, { [DOC]: 'x\nTwo\n' }), main);
check('a new file edited', 'CHANGED', old, head({ 'godot/new.gd': 'extends Node3D\n' }), main);
check('a file slipped in', 'CHANGED', old, head({ 'godot/extra.gd': 'x\n' }), main, because(/extra\.gd \(only the new head/));
check('a file of main undone', 'CHANGED', old, head({ [DOC]: 'One\n' }), main, because(/guide\.md \(only the new head/));
check('a script beside the check list', 'CHANGED', old, head({ [LIST + '.gd']: 'x\n' }), main);
check('an edit lost', 'CHANGED', old, head({ [APP]: app() }), main, because(/app\.gd \(only the old head/));
check('a deletion lost', 'CHANGED', old, head({ 'godot/gone.gd': 'old\n' }), main, because(/gone\.gd \(only the old head/));
check('a file mode', 'CHANGED', old, head({ [APP]: { text: app(5), mode: '100755' } }), main);
check('a later commit', 'CHANGED', old, commit(good, { 'other.txt': 'z\n' }), main);
check('a change hidden in a merge commit', 'CHANGED', old, commit([old, main], { ...elsewhere, [APP]: app(7), [LIST]: list(theirs, mine) }, 'Merge main'), main);
const bytes = byte => ({ 'other.txt': Buffer.from([0x61, byte, 0x0a]) });
check('bytes that are not UTF-8', 'CHANGED', commit(root, bytes(0xfe)), commit(main, bytes(0xff)), main);
check('a branch that hides its own diffs', 'CHANGED', commit(root, { ...work, '.gitattributes': '*.gd -diff merge=ours\n' }),
  commit(main, { ...work, '.gitattributes': '*.gd -diff merge=ours\n', [APP]: app(6) }), main, r => assert.ok(lines(r.changes[0].newOnly).includes('+\tb += 6')));

// The check list.
for (const [name, reason, rows] of [
  ['own row edited', /other rows than the reviewed/, [theirs, row('mine', 'gpu')]],
  ['own row lost', /only the old head/, [theirs]],
  ['a row nobody reviewed', /other rows than the reviewed/, [theirs, mine, row('more', 'gpu')]],
  ["main's row dropped", /other rows than the reviewed/, [mine]],
  ["main's row edited", /other rows than the reviewed/, [row('theirs', 'retired'), mine]],
  ['a row twice', /line twice/, [theirs, mine, mine]],
]) check('check list: ' + name, 'CHANGED', old, head({}, rows), main, because(reason));
{
  // [what main does to the list, the reason]
  const base = (text, message) => commit(root, { ...elsewhere, [LIST]: text }, message);
  const on = (to, text) => commit(to, { ...work, [LIST]: text });
  const add = text => text.replace(row('z'), mine + '\n' + row('z'));
  for (const [name, reason, text] of [
    ['main edited a row', /main changed, moved or removed/, list().replace(row('a'), row('a', 'gpu'))],
    ['main removed a row', /main changed, moved or removed/, list().replace(row('a') + '\n', '')],
    ['main moved a row', /main changed, moved or removed/, ['# checks', row('z'), row('a'), ''].join('\n')],
    ['main edited a comment', /main changed, moved or removed/, list().replace('# checks', '# all checks')],
    ['main added a comment', /not a check row/, list('# new part')],
    ['main listed the same script', /main added a row for a script this branch lists/, list(row('mine', 'gpu'))],
    ['main marked the same script removed', /main added a row for a script this branch lists/, list(row('mine', 'removed'))],
  ]) { const to = base(text, name); check('check list: ' + name, 'CHANGED', old, on(to, name === 'main moved a row' ? text + mine + '\n' : add(text)), to, because(reason)); }
  const swapped = ['# checks', row('z'), row('a'), theirs, mine, ''].join('\n');
  check('check list: the branch moved other rows', 'CHANGED', old, on(main, swapped), main, because(/other rows were moved/));
  // The branch turns a row into another and main adds one.
  for (const kind of ['retired', 'removed']) {
    const turn = text => text.replace(row('a'), row('a', kind));
    check('check list: a reviewed row turned ' + kind, 'EQUIVALENT', commit(root, { [LIST]: turn(list()) }), commit(main, { [LIST]: turn(list(theirs)) }), main);
  }
  // Issue 4620: every class the reader of the list accepts is a check row here too.
  const reader = fs.readFileSync(path.resolve(__dirname, '../../../tools/ci/godot_registry.js'), 'utf8');
  const classes = /^const CLASSES = \[(.+)\];$/m.exec(reader)[1].match(/\w+/g);
  assert.ok(classes.includes('headless') && classes.includes('removed'), 'classes in godot_registry.js: ' + classes);
  for (const kind of classes) {
    const other = row('other', kind), to = base(list(other), 'Main added a ' + kind + ' row');
    check('check list: main added a ' + kind + ' row', 'EQUIVALENT', old, on(to, list(other, mine)), to);
  }
}

// The head has to be on the base itself.
const later = commit(main, { 'other.txt': 'later\n' }, 'Main again'), flipped = commit(main, { [APP]: app(2) }, 'Main in the reviewed file');
for (const base of [later, flipped]) check('main moved on after the rebase', 'CHANGED', old, good, base, because(/is behind the base/));

async function run() {
  git(['init', '-q']);
  // Settings on a PC must not change the answer.
  for (const [key, value] of [['user.useConfigOnly', 'true'], ['core.ignorecase', 'false'], ['core.autocrlf', 'true'], ['diff.noprefix', 'true'], ['diff.renames', 'copies'], ['color.ui', 'always'], ['diff.external', 'false']]) git(['config', key, value]);
  const alone = commit(null, { 'other.txt': 'x\n' }, 'Unrelated history');
  git(['fast-import', '--quiet', '--export-marks=marks.txt'], Buffer.concat(stream));
  for (const line of fs.readFileSync(path.join(cwd, 'marks.txt'), 'utf8').trim().split('\n')) ids.set(...line.split(' '));
  assert.equal(ids.size, marks);
  (await answers(queue.map(q => q.args()))).forEach((result, i) => queue[i].test(result));
  let cases = queue.length;

  // Nothing proved is an error, never a pass.
  const args = { old: id(old), new: id(good), base: id(main), cwd };
  for (const [name, change, message] of [
    ['unknown commit', { old: 'f'.repeat(40) }, /fetch it first/],
    ['missing argument', { base: undefined }, /all required/],
    ['two names in one argument', { old: id(old) + '\n' + id(good) }, /each name one commit/],
    ['branch already on the base', { base: id(good) }, /already on the base/],
    ['unrelated history', { new: id(alone) }, /found 0/],
  ]) { assert.throws(() => compare({ ...args, ...change }), message, name); cases++; }
  // A local replace ref could show another commit in place of the real one.
  const edited = git(['commit-tree', id(old) + '^{tree}', '-p', id(main), '-m', 'Undoes main']);
  git(['replace', edited, id(good)]);
  assert.equal(compare({ ...args, new: edited }).status, 'CHANGED');
  git(['replace', '-d', edited]);
  // A shallow cut below the old merge base is harmless. One above it could hide a newer merge base.
  const shallow = path.join(cwd, '.git/shallow');
  fs.writeFileSync(shallow, id(root) + '\n');
  assert.equal(compare(args).status, 'EQUIVALENT');
  fs.writeFileSync(shallow, id(main) + '\n');
  assert.throws(() => compare(args), /found 0|cut after the merge base/);
  fs.rmSync(shallow);
  cases += 3;

  // The command line: one JSON document and a separate exit code for each answer. It always reads this checkout, not the fixture.
  for (const [argv, code, status] of [[[], 2, 'ERROR'], [['--bad'], 2, 'ERROR'], [['--allowed-registry', APP], 2, 'ERROR'],
    [['--old', 'f'.repeat(40), '--new', 'e'.repeat(40), '--base', 'nowhere'], 2, 'ERROR']]) {
    const r = spawnSync(process.execPath, [CLI, ...argv], { cwd, env, encoding: 'utf8', windowsHide: true });
    assert.deepEqual([r.status, JSON.parse(r.stdout).status], [code, status]);
    cases++;
  }
  console.log(`PASS rebase_equiv_tests: ${cases} cases; only main plus the whole reviewed files is EQUIVALENT, anything else is CHANGED or ERROR`);
}
run().finally(() => fs.rmSync(cwd, { recursive: true, force: true, maxRetries: 3 }));
