'use strict';
// Issue 4361 (R594): tools/ci/rebase_equiv.js says EQUIVALENT only for a rebase that changed nothing but its base.
// Real Git in one TEMP repository. No network, no pushes.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawnSync } = require('node:child_process');
const CLI = path.resolve(__dirname, '../../../tools/ci/rebase_equiv.js');
const { REGISTRY, blockStarts, compare } = require(CLI);

const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'rebase-equiv-'));
const env = { ...process.env };
for (const name of Object.keys(env)) if (/^GIT_/i.test(name)) delete env[name];
const git = (...args) => execFileSync('git', args, { cwd, env, encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] }).trim();

const APP = 'godot/app.gd', LIST = REGISTRY[1];
const body = (name, extra = []) => [`func ${name}():`, '\tvar a := 1', '\tvar b := 2', ...extra, '\treturn a + b', ''];
const app = ({ top = [], one = [], two = [], three = [] } = {}) =>
  [...top, ...body('one', one), ...body('two', two), ...body('three', three)].join('\n');
const list = (...rows) => ['# checks', 'headless|a.gd|-|-|a', ...rows, 'headless|z.gd|-|-|z', ''].join('\n');

function commit(parent, files, message = 'Work', extraParents = []) {
  git('checkout', '-q', '--detach', '-f', parent);
  for (const [file, text] of Object.entries(files)) {
    const full = path.join(cwd, file);
    if (text === null) { fs.rmSync(full); continue; }
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, text);
  }
  git('add', '-A');
  const tree = git('write-tree');
  return git('commit-tree', tree, ...[parent, ...extraParents].flatMap(p => ['-p', p]), '-m', message);
}

let cases = 0;
function check(name, expected, old, head, base, test = () => {}, allowedRegistry) {
  const result = compare({ old, new: head, base, cwd, allowedRegistry });
  assert.equal(result.status, expected, name + '\n' + JSON.stringify(result, null, 2));
  assert.equal(result.reasons.length === 0, expected === 'EQUIVALENT', name);
  assert.equal(result.old, old);
  assert.equal(result.new, head);
  test(result);
  cases++;
}
const lines = result => result.changes.flatMap(c => [...c.oldOnly, ...c.newOnly].flatMap(h => h.lines || []));

try {
  git('init', '-q');
  git('config', 'user.name', 'Fixture');
  git('config', 'user.email', 'fixture@example.invalid');
  git('config', 'core.autocrlf', 'false');
  // Settings on a PC must not change the answer.
  git('config', 'diff.noprefix', 'true');
  git('config', 'diff.algorithm', 'patience');
  git('config', 'diff.renames', 'copies');
  git('config', 'color.ui', 'always');

  fs.mkdirSync(path.join(cwd, 'godot/tools/ci'), { recursive: true });
  fs.writeFileSync(path.join(cwd, APP), app());
  fs.writeFileSync(path.join(cwd, LIST), list());
  fs.writeFileSync(path.join(cwd, 'other.txt'), 'x\n');
  git('add', '-A');
  const root = git('commit-tree', git('write-tree'), '-m', 'Root');

  // The reviewed branch: a change in two() and one check row. Main then moves nearby lines and adds its own row.
  const mine = ['\ta += 10'], row = 'headless|mine.gd|-|-|mine', theirs = 'headless|theirs.gd|-|-|theirs';
  const old = commit(root, { [APP]: app({ two: mine }), [LIST]: list(row) }, 'Mine');
  const shifted = { top: ['# header', ''], one: ['\tb += 1'] };
  const main = commit(root, { [APP]: app(shifted), [LIST]: list(theirs) }, 'Main');
  const elsewhere = commit(root, { 'other.txt': 'y\n' }, 'Main elsewhere');
  const head = (parts = {}, rows = [theirs, row], extra = {}) =>
    commit(main, { [APP]: app({ ...shifted, two: mine, ...parts }), [LIST]: list(...rows), ...extra }, 'Mine');

  check('main moved elsewhere', 'EQUIVALENT', old, commit(elsewhere, { [APP]: app({ two: mine }), [LIST]: list(row) }, 'Mine'), elsewhere,
    r => assert.deepEqual(r.commits.map(c => c.mark), ['=']));
  const good = head();
  check('shifted lines and a registry row', 'EQUIVALENT', old, good, main);
  check('registry row in the other order', 'EQUIVALENT', old, head({}, [row, theirs]), main);
  const first = text => text.replace('func three():\n', 'func three():\n\tprint(1)\n');
  // The context above the hunk is the end of zero(). The hunk is in three().
  const joined = (end, mine = '') => 'func zero():\n\t' + end + '\n\nfunc three():\n' + mine + '\tvar a := 1\n\treturn a\n';
  const far = commit(root, { 'godot/near.gd': joined('pass') }, 'Start'), near = commit(far, { 'godot/near.gd': joined('return') }, 'Main nearby');
  check('main changed a context line in another function', 'EQUIVALENT', commit(far, { 'godot/near.gd': joined('pass', '\tprint(1)\n') }, 'Mine'),
    commit(near, { 'godot/near.gd': joined('return', '\tprint(1)\n') }, 'Mine'), near, r => assert.deepEqual(r.commits.map(c => c.mark), ['!']));
  const same = commit(root, { [APP]: app({ three: ['\tb += 7'] }) }, 'Main in the same function');
  check('main changed another line of the same function', 'CHANGED', commit(root, { [APP]: first(app()) }, 'Mine'),
    commit(same, { [APP]: first(app({ three: ['\tb += 7'] })) }, 'Mine'), same);
  check('a new message alone', 'EQUIVALENT', old, commit(main, { [APP]: app({ ...shifted, two: mine }), [LIST]: list(theirs, row) }, 'Reworded'), main);

  check('one logic line edited', 'CHANGED', old, head({ two: ['\ta += 11'] }), main, r => {
    assert.ok(lines(r).includes('+\ta += 11') && lines(r).includes('+\ta += 10'), 'both exact lines are listed');
    assert.ok(r.changes.every(c => c.file === APP));
  });
  check('one logic line added', 'CHANGED', old, head({ three: ['\tb = 0'] }), main, r => assert.ok(lines(r).includes('+\tb = 0')));
  check('white space only', 'CHANGED', old, head({ two: ['\ta += 10 '] }), main);
  // The patch text is identical here. Only the replay notices the new place.
  check('same lines moved to another function', 'CHANGED', old, head({ two: [], three: mine }), main,
    r => assert.ok(r.changes.some(c => c.where === 'tree')));
  check('hunk lost in the rebase', 'CHANGED', old, head({ two: [] }), main);
  check('a line of main undone', 'CHANGED', old, head({ one: [] }), main);
  check('new file slipped in', 'CHANGED', old, head({}, undefined, { 'godot/new.gd': 'extends Node\n' }), main,
    r => assert.ok(r.changes.some(c => c.file === 'godot/new.gd' && c.where === 'branch')));
  check('a script beside the registry is not the registry', 'CHANGED', old, head({}, undefined, { [LIST + '.gd']: 'x\n' }), main);

  check('registry: own row edited', 'CHANGED', old, head({}, [theirs, row.replace('headless', 'retired')]), main);
  check('registry: a row nobody reviewed', 'CHANGED', old, head({}, [theirs, row, 'gpu|more.gd|-|-|more']), main);
  check("registry: main's row dropped", 'CHANGED', old, head({}, [row]), main);
  check('registry: not allowed, so its order counts', 'CHANGED', old, head({}, [row, theirs]), main, undefined, []);

  // Main changed what a hunk sits in, and git still replays it cleanly. The added and removed lines and the replayed tree
  // are all as reviewed, so only the enclosing lines show it (R1 on PR 4364).
  const sits = (name, expected, file, before, after, edit, test) => {
    assert.notEqual(edit(before), before, name);
    assert.notEqual(edit(after), after, name);
    const from = commit(root, { [file]: before }, 'Start'), to = commit(from, { [file]: after }, 'Main ' + name);
    check(name, expected, commit(from, { [file]: edit(before) }, 'Mine'), commit(to, { [file]: edit(after) }, 'Mine'), to, r => {
      assert.ok(!r.changes.some(c => c.where === 'tree'), name + ': git replays it cleanly');
      if (expected === 'CHANGED') assert.ok(r.changes.some(c => /enclosing/.test(c.reason) && c.enclosing.length), name);
      test?.(r);
    });
  };
  const pair = (a, b) => `func ${a}():\n\tvar gold := 1\n\tvar cap := 9\n\tgold += 1\n\treturn gold\n\nfunc ${b}():\n\tvar cost := 2\n\tvar low := 0\n\tcost -= 1\n\treturn cost\n`;
  const plusFive = text => text.replace('gold += 1', 'gold += 5');
  sits('two functions swapped names', 'CHANGED', 'godot/bank.gd', pair('grant', 'charge'), pair('charge', 'grant'), plusFive, r => {
    const { old: was, new: now } = r.changes[0].enclosing[0];
    assert.ok(was.includes('func grant():') && now.includes('func charge():'));
  });
  sits('a hunk that only adds, under a renamed function', 'CHANGED', 'godot/bank.gd', pair('grant', 'charge'), pair('charge', 'grant'),
    text => text.replace('\tvar cap := 9\n', '\tvar cap := 9\n\tcap += 5\n'));
  sits('a hunk that only deletes, under a renamed function', 'CHANGED', 'godot/bank.gd', pair('grant', 'charge'), pair('charge', 'grant'),
    text => text.replace('\tgold += 1\n', ''));
  sits('the enclosing function got another argument', 'CHANGED', 'godot/bank.gd', pair('grant', 'charge'), pair('grant', 'charge').replace('grant()', 'grant(twice)'), plusFive);
  sits('another function was renamed', 'EQUIVALENT', 'godot/bank.gd', pair('grant', 'charge'), pair('grant', 'spend'), plusFive);
  sits('a new function and comments came above', 'EQUIVALENT', 'godot/bank.gd', pair('grant', 'charge'), '# Bank\nfunc fresh():\n\tpass\n\n# Money\n' + pair('grant', 'charge'), plusFive);
  sits('a comment before the next function changed', 'EQUIVALENT', 'godot/bank.gd', pair('grant', '# Old note\nfunc charge').replace('func # Old note\n', '# Old note\n').replace('()()', '()'),
    pair('grant', '# New note\nfunc charge').replace('func # New note\n', '# New note\n').replace('()()', '()'), plusFive);
  // R2 on PR 4364: the end of a long signature, or a sibling condition, hid what the hunk really sits in.
  const signature = (a, b, open, close, lead, tail) => [a, b].map((name, i) => [`${lead}${name}(`, `\t\tx${i},`, `\t\ty${i}`, `\t${open}`, `\t\tx${i} += 2`, `\t\treturn x${i}`, ...tail ? ['\t' + tail] : [], ''].join('\n')).join('\n') + close;
  const inner = (a, b) => 'class Bank:\n' + signature(a, b, ') -> int:', '', '\tfunc ', '');
  sits('inner class methods with long signatures swapped names', 'CHANGED', 'godot/inner.gd', inner('grant', 'charge'), inner('charge', 'grant'), text => text.replace('x0 += 2', 'x0 += 3'),
    r => assert.ok(r.changes[0].enclosing[0].old.length));
  const outer = (a, b) => signature(a, b, ') -> int:', '', '\tfunc ', '').replace(/^\t/gm, '');
  sits('top-level functions with long signatures swapped names', 'CHANGED', 'godot/outer.gd', outer('grant', 'charge'), outer('charge', 'grant'), text => text.replace('x0 += 2', 'x0 += 3'));
  const methods = (a, b) => 'class Bank {\n' + signature(a, b, ') {', '}\n', '\t', '}');
  sits('JS class methods with long signatures swapped names', 'CHANGED', 'tools/bank.js', methods('grant', 'charge'), methods('charge', 'grant'), text => text.replace('x0 += 2', 'x0 += 3'));
  const short = (a, b) => `class Bank {\n\t${a}(x) {\n\t\tconst n = 1;\n\t\tx += 2;\n\t\treturn x;\n\t}\n\n\t${b}(y) {\n\t\tconst m = 2;\n\t\treturn y;\n\t}\n}\n`;
  sits('JS class methods swapped names', 'CHANGED', 'tools/bank.js', short('grant', 'charge'), short('charge', 'grant'), text => text.replace('x += 2', 'x += 3'));
  const either = test => `func end(won):\n\tif ${test}:\n\t\tvar a := 1\n\t\tcheer(a)\n\telse:\n\t\tvar b := 1\n\t\tmourn(b)\n\treturn 0\n`;
  sits('the if above an else flipped', 'CHANGED', 'godot/end.gd', either('won'), either('not won'), text => text.replace('mourn(b)', 'mourn(b + 1)'));
  const top = test => `if ${test}:\n    a = 1\n    cheer(a)\nelse:\n    b = 1\n    mourn(b)\n`;
  sits('a top-level if above an else flipped', 'CHANGED', 'tools/end.py', top('won'), top('not won'), text => text.replace('mourn(b)', 'mourn(b + 1)'));
  const match = value => `func pick(kind):\n\tmatch kind:\n\t\t${value}:\n\t\t\tvar a := 1\n\t\t\tuse(a)\n\t\t_:\n\t\t\tvar b := 2\n\t\t\tuse(b)\n`;
  sits('an earlier match arm changed', 'CHANGED', 'godot/pick.gd', match('1'), match('2'), text => text.replace('use(b)', 'use(b + 1)'));
  const guarded = word => `shader_type spatial;\n#${word} FANCY\nuniform float a;\n\nvoid fragment() {\n  float x = 1.0;\n  use(x);\n}\n#endif\n`;
  sits('a shader condition around the function flipped', 'CHANGED', 'godot/c.gdshader', guarded('ifdef'), guarded('ifndef'), text => text.replace('use(x)', 'use(x * 2.0)'));
  const nested = test => `func make():\n\tif ${test}:\n\t\tvar a := 1\n\t\tcode = """\nvoid fragment() {\n  float x = 1.0;\n  use(x);\n}\n"""\n`;
  sits('the condition around an embedded shader flipped', 'CHANGED', 'godot/make.gd', nested('ok'), nested('not ok'), text => text.replace('use(x)', 'use(x * 2.0)'));
  // R3 on PR 4364: quotes in a comment, and statements at column 0 inside a method.
  const quotedNote = test => `# Wraps the """ shader\nfunc make():\n\t# """ starts below\n\tif ${test}:\n\t\tvar a := 1\n\t\tcode = """\nvoid fragment() {\n  float x = 1.0;\n  use(x);\n}\n"""\n`;
  for (const note of [text => text, text => text.replace('\t# """ starts below\n', ''), text => text.replace('# Wraps the """ shader\n', '')]) {
    sits('quotes in a comment above an embedded shader', 'CHANGED', 'godot/make.gd', note(quotedNote('ok')), note(quotedNote('not ok')), text => text.replace('use(x)', 'use(x * 2.0)'));
  }
  const flush = (a, b) => ['class Sum {', a + '(a, b) {', 'const x = a + b;', 'log(x);', 'return x + 10;', '}', b + '(a, b) {', 'const y = a - b;', 'log(y);', 'return y;', '}', '}', ''].join('\n');
  sits('JS methods with statements at column 0 swapped names', 'CHANGED', 'tools/sum.js', flush('alpha', 'beta'), flush('beta', 'alpha'), text => text.replace('return x + 10;', 'return x + 20;'));
  const plain = (a, b) => flush(a, b).replace('class Sum {\n', '').replace(/\}\n\}\n$/, '}\n').replace(/^(alpha|beta|gamma)/gm, 'function $1');
  sits('JS functions with statements at column 0 swapped names', 'CHANGED', 'tools/sum.js', plain('alpha', 'beta'), plain('beta', 'alpha'), text => text.replace('return x + 10;', 'return x + 20;'));
  sits('another JS function was renamed', 'EQUIVALENT', 'tools/sum.js', plain('alpha', 'beta'), plain('alpha', 'gamma'), text => text.replace('return x + 10;', 'return x + 20;'));
  const bare = test => `function a() {}\nif (${test})\n// why\n\nrun(1);\n`;
  sits('a JS condition with no braces flipped', 'CHANGED', 'tools/bare.js', bare('ok'), bare('!ok'), text => text.replace('run(1)', 'run(2)'));
  // What cannot be read with certainty, or has no known blocks, is one block.
  sits('a JS file that does not scan cleanly', 'CHANGED', 'tools/odd.js', plain('alpha', 'beta') + 'x = (a) / 2 / b;\n', plain('alpha', 'gamma') + 'x = (a) / 2 / b;\n', text => text.replace('return x + 10;', 'return x + 20;'));
  sits('a script in a language with no scanner', 'CHANGED', 'tools/go.ps1', plain('alpha', 'beta'), plain('alpha', 'gamma'), text => text.replace('return x + 10;', 'return x + 20;'));
  const labels = (a, b) => `@echo off\n:${a}\nset X=1\nset Y=1\nrun one\nexit /b\n:${b}\nset X=2\nset Y=2\nrun two\nexit /b\n`;
  sits('two batch labels swapped', 'CHANGED', 'tools/go.bat', labels('keep', 'wipe'), labels('wipe', 'keep'), text => text.replace('run one', 'run one fast'));
  sits('a new function beside one that main changed', 'EQUIVALENT', 'godot/bank.gd', pair('grant', 'charge'), pair('grant', 'charge').replace('var gold := 1', 'var gold := 7'),
    text => text + '\nfunc audit():\n\treturn 0\n');
  const classes = (a, b) => ['class ' + a + ':', '\tfunc step():', '\t\tvar n := 1', '\t\tn += 1', '\t\treturn n', '', 'class ' + b + ':', '\tfunc step():', '\t\treturn 0', ''].join('\n');
  sits('two inner classes swapped names', 'CHANGED', 'godot/inner.gd', classes('Hull', 'Shield'), classes('Shield', 'Hull'), text => text.replace('n += 1', 'n += 5'));
  const branchy = test => ['func hit(hp):', '\tif ' + test + ':', '\t\tvar n := 1', '\t\tn += 1', '\t\treturn n', '\treturn 0', ''].join('\n');
  sits('the condition around the hunk flipped', 'CHANGED', 'godot/hit.gd', branchy('hp > 0'), branchy('hp <= 0'), text => text.replace('n += 1', 'n += 5'));
  const braces = (a, b) => [a, b].map((name, i) => `void ${name}()\n{\n  float x = ${i}.0;\n  float y = ${i}.5;\n  use${i}(x);\n}\n`).join('');
  sits('a brace on its own line', 'CHANGED', 'godot/two.gdshader', braces('vertex', 'fragment'), braces('fragment', 'vertex'), text => text.replace('use0(x)', 'use0(y)'));
  const shaders = (a, b) => [a, b].map((name, i) => `const ${name} := """\nvoid fragment() {\n  float x = ${i}.0;\n  float y = ${i}.5;\n  use${i}(x);\n}\n"""\n`).join('');
  sits('two embedded shaders swapped constants', 'CHANGED', 'godot/fx.gd', shaders('SMOKE', 'FIRE'), shaders('FIRE', 'SMOKE'), text => text.replace('use0(x)', 'use0(y)'));
  const scene = (a, b) => [a, b].map((name, i) => `[node name="${name}" type="Node${i}"]\nwidth = ${i}\nheight = ${i}\ndepth${i} = 1\n\n`).join('');
  sits('two scene nodes swapped names', 'CHANGED', 'godot/a.tscn', scene('Left', 'Right'), scene('Right', 'Left'), text => text.replace('depth0 = 1', 'depth0 = 5'));
  const table = (a, b) => `[\n  {\n    "id": "${a}",\n    "hp": 1,\n    "cost": 10\n  },\n  {\n    "id": "${b}",\n    "hp": 2,\n    "cost": 20\n  }\n]\n`;
  sits('two table entries swapped ids', 'CHANGED', 'godot/ships.json', table('scout', 'tank'), table('tank', 'scout'), text => text.replace('"cost": 10', '"cost": 15'));
  const prose = (a, b) => `# Guide\n\n## ${a}\n\nFirst line.\nDo the first thing.\n\n## ${b}\n\nSecond line.\nDo the second thing.\n`;
  sits('two headings swapped', 'CHANGED', 'docs/guide.md', prose('Allowed', 'Forbidden'), prose('Forbidden', 'Allowed'), text => text.replace('the first thing', 'the first two things'));

  // Which lines start a block. null means the whole file is one block.
  for (const [file, text, want] of [
    ['a.gd', 'extends Node\nconst S := """\nfunc fake():\n"""\n# """\nfunc a():\n\tpass\nvar s := "x\nfunc b():" # end\nfunc c(\nd,\n) -> int:\n\treturn 1\nif x: \\\nvar y', [1, 2, 6, 8, 10]],
    ['a.gd', 'func a():\n\tvar s = "it\'s # not"\nfunc b():\n\tvar t = \'"""\'\nfunc c():\n\tpass', [1, 3, 5]],
    ['a.gd', 'func a():\n\tvar s = """\nfunc b():\n\tpass', null],
    ['a.gd', 'func a():\n\tfoo(]\nfunc b():\n\tpass', null],
    ['a.js', "'use strict';\nfunction a() {\nreturn 1;\n}\nasync function b() {\nclass X {}\n}\nexport const c = 1;\nconst d = 2;\n", [2, 5, 8]],
    ['a.js', 'function a() {\nconst t = `}\nfunction no() {\n${b({ c: `}` })}\n`;\n}\nfunction b() {}', [1, 7]],
    ['a.js', 'function a() {\nconst r = /[/}"`]/g; // }\n/* }\nfunction no() {} */\n}\nfunction b() {}', [1, 6]],
    ['a.js', 'function a() {}\nif (x)\nfunction b() {}\nelse\nfunction c() {}', [1]],
    ['a.js', 'function a() {\nif (x) /}/.test(y);\n}', null],
    ['a.js', 'function a() {\n', null],
    ['a.js', "function a() { return 'x\n'; }", null],
    ['a.gdshader', 'shader_type spatial;\n#define X {\nuniform float a;\nvec3\nf() {\nreturn v;\n}\nvoid fragment()\n{\nfloat x = 1.0;\n}\n', [1, 3, 4, 8]],
    ['a.tscn', '[gd_scene]\n[node name="a"]\ntext = "x\n[b]bold[/b]"\nlist = [\n[1], [2]]\n[node name="b"]\n', [1, 2, 7]],
    ['a.md', '# A\n```\n# not\n```\n<!--\n## hidden\n-->\n## B\n', [1, 8]],
    ['a.md', '# A\n```\n# B\n', null],
    ['a.yml', 'a:\nb:\n', null],
  ]) {
    const got = blockStarts(text.split('\n'), file);
    assert.deepEqual(got && got.flatMap((s, i) => s ? [i + 1] : []), want, file + '\n' + text);
    cases++;
  }

  // Commits: added, dropped, reordered.
  const extra = commit(good, { 'other.txt': 'z\n' }, 'Extra');
  check('an extra commit', 'CHANGED', old, extra, main, r => assert.ok(r.reasons.some(x => x === `commit ${extra} was added`)));
  const empty = git('commit-tree', good + '^{tree}', '-p', good, '-m', 'Empty');
  check('an extra empty commit', 'CHANGED', old, empty, main);
  const second = commit(old, { 'other.txt': 'z\n' }, 'Second');
  check('two commits, same order', 'EQUIVALENT', second, commit(good, { 'other.txt': 'z\n' }, 'Second'), main);
  check('two commits, other order', 'CHANGED', second,
    commit(commit(main, { 'other.txt': 'z\n' }, 'Second'), { [APP]: app({ ...shifted, two: mine }), [LIST]: list(theirs, row) }, 'Mine'), main,
    r => assert.ok(r.reasons.some(x => /was reordered/.test(x))));
  check('a dropped commit', 'CHANGED', second, good, main, r => assert.ok(r.reasons.some(x => /was dropped/.test(x))));

  // GitHub's "Update branch" merges main in. range-diff ignores merge commits, so a change hidden in one must still show.
  const merged = { [APP]: app({ ...shifted, two: mine }), [LIST]: list(theirs, row) };
  check('a clean merge of main', 'EQUIVALENT', old, commit(old, merged, 'Merge main', [main]), main);
  check('a change hidden in the merge commit', 'CHANGED', old,
    commit(old, { ...merged, [APP]: app({ ...shifted, two: mine, three: ['\tb = 0'] }) }, 'Merge main', [main]), main,
    r => assert.ok(lines(r).includes('+\tb = 0')));

  // Conflicts. A person chose the result, so a person reviews it.
  const clash = commit(root, { [APP]: app({ two: ['\ta += 5'] }) }, 'Main clash');
  check('a code conflict resolved by hand', 'CHANGED', old, commit(clash, { [APP]: app({ two: ['\ta += 5', ...mine] }), [LIST]: list(row) }, 'Mine'), clash,
    r => assert.ok(r.reasons.some(x => x === 'a conflict was resolved by hand in ' + APP)));
  const later = commit(main, { [APP]: app({ ...shifted, two: ['\ta += 6'] }) }, 'Main again');
  check('main moved again and now conflicts', 'CHANGED', old, good, later, r => assert.ok(r.reasons.some(x => /conflicts with the base/.test(x))));
  // R3 on PR 4364: the base went on after the rebase, and its newer commit flips the condition around the reviewed line.
  {
    const ruled = (test, value) => `func pay():\n\tif ${test}:\n\t\tvar a := 1\n\t\tgive(a)\n\telse:\n\t\tvar b := 2\n\t\tgive(${value})\n`;
    const from = commit(root, { 'godot/pay.gd': ruled('ok', 10) }, 'Start'), read = commit(from, { 'godot/pay.gd': ruled('ok', 20) }, 'Mine');
    const unrelated = commit(from, { 'other.txt': 'y\n' }, 'Unrelated'), rebased = commit(unrelated, { 'godot/pay.gd': ruled('ok', 20) }, 'Mine');
    check('on top of the base', 'EQUIVALENT', read, rebased, unrelated);
    check('the base flipped a condition after the rebase', 'CHANGED', read, rebased, commit(unrelated, { 'godot/pay.gd': ruled('not ok', 10) }, 'Flip'),
      r => assert.ok(r.reasons.some(x => x.includes('is behind the base'))));
    check('any newer base commit needs another rebase', 'CHANGED', read, rebased, commit(unrelated, { 'other.txt': 'z\n' }, 'Later'),
      r => assert.deepEqual(r.changes, []));
  }

  // Things a text diff can miss.
  git('checkout', '-q', '--detach', '-f', good);
  git('update-index', '--chmod=+x', APP);
  const mode = git('commit-tree', git('write-tree'), '-p', main, '-m', 'Mine');
  check('file mode', 'CHANGED', old, mode, main);
  const blob = byte => Buffer.from([0x61, byte, 0x0a]);
  check('bytes that are not UTF-8', 'CHANGED', commit(root, { 'other.txt': blob(0xfe) }, 'Bytes'),
    commit(main, { 'other.txt': blob(0xff) }, 'Bytes'), main);
  const attributes = { '.gitattributes': '*.gd -diff merge=ours\n' };
  check('a branch that hides its own diffs', 'CHANGED', commit(root, { ...attributes, [APP]: app({ two: mine }) }, 'Mine'),
    commit(main, { ...attributes, [APP]: app({ ...shifted, two: ['\ta += 11'] }) }, 'Mine'), main,
    r => assert.ok(lines(r).includes('+\ta += 11')));

  // Nothing proved is an error, never a pass.
  const edited = head({ two: ['\ta += 11'] });
  git('replace', edited, good);
  check('a local replace ref', 'CHANGED', old, edited, main);
  git('replace', '-d', edited);
  for (const [name, args, message] of [
    ['unknown commit', { old: 'f'.repeat(40), new: good, base: main }, /fetch it first/],
    ['missing argument', { old, new: good }, /all required/],
    ['branch already on the base', { old, new: good, base: good }, /already on the base/],
    ['code named as a registry', { old, new: good, base: main, allowedRegistry: [APP] }, /ending in \.txt/],
    ['registry outside the repo', { old, new: good, base: main, allowedRegistry: ['../x.txt'] }, /ending in \.txt/],
    ['unrelated history', { old, new: git('commit-tree', good + '^{tree}', '-m', 'Alone'), base: main }, /found 0/],
  ]) { assert.throws(() => compare({ ...args, cwd }), message, name); cases++; }
  // A shallow cut below the merge base is harmless. One above it could hide a newer merge base.
  const shallow = path.join(cwd, '.git/shallow');
  fs.writeFileSync(shallow, root + '\n');
  check('shallow at the merge base', 'EQUIVALENT', old, good, main);
  const deep = commit(main, { 'other.txt': 'deep\n' }, 'Deep'), tip = commit(deep, { 'other.txt': 'tip\n' }, 'Tip');
  fs.writeFileSync(shallow, deep + '\n');
  assert.throws(() => compare({ old, new: good, base: tip, cwd }), /found 0|cut after the merge base/);
  fs.rmSync(shallow);

  // The command line: one JSON document and a separate exit code for each answer.
  const cli = args => {
    const r = spawnSync(process.execPath, [CLI, ...args], { cwd, env, encoding: 'utf8', windowsHide: true });
    return { code: r.status, result: JSON.parse(r.stdout) };
  };
  for (const args of [[], ['--bad'], ['--old', 'f'.repeat(40), '--new', 'e'.repeat(40), '--base', 'nowhere']]) {
    const { code, result } = cli(args);
    assert.equal(code, 2);
    assert.equal(result.status, 'ERROR');
  }
  console.log(`PASS rebase_equiv_tests: ${cases} cases; only a pure rebase is EQUIVALENT, and anything unproved is CHANGED or ERROR`);
} finally {
  fs.rmSync(cwd, { recursive: true, force: true, maxRetries: 3 });
}
