'use strict';
// Issue 4084 (Tech Debt Wave 1B): battle.gd, main.gd and map3d.gd guard about 110 duck-typed calls with
// X.has_method("m"). When m is renamed or deleted, the guard turns false and the feature goes quiet with no error.
// This standing lint fails unless every has_method target in those three files names a function that some game script
// under godot/ defines (`func m(` or `static func m(`, outside comments and strings). Scripts in test/ folders do not
// count: a function only a test defines would hide a rename in the game. Comments and strings, triple-quoted ones
// included, are read by one file-level scanner shared with source_text_4084_tests.js (gdscript_scan.js).
// A call is found with any spacing before its "(" and its argument read to the matching ")", so nested parentheses
// never hide one. The argument must be one string literal ("m", 'm', &"m", r"m"); anything else fails, since it cannot
// be checked. Known probes for functions that were never written sit in BASELINE, keyed "file|method", each with its
// reason. A new unresolved target fails, and a BASELINE entry whose function now exists fails as stale, so the list only
// shrinks.
//   node contrib/opus/tools/has_method_4084_tests.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { scan, callArgs, lineAt } = require('./gdscript_scan.js');

const ROOT = path.resolve(__dirname, '..', '..', '..');
const SOURCES = ['godot/scenes/battle/battle.gd', 'godot/main/main.gd', 'godot/ui/campaign/map3d.gd'];
const SKIP_DIRS = new Set(['.godot', 'gen']);   // the editor cache and built ship files, never in git
// Every entry is a forward-compatible probe from the Oct 26 battle_api.gd migration: each call site keeps a fallback
// that reads the rules directly, so the missing function changes nothing today (issue 4084 review).
const BASELINE = {
  'godot/scenes/battle/battle.gd|setup_from_api': 'probes story/battle_voice.gd for a battle_api.gd reader that was never written; falls back to setup_from_rules(api.R, V)',
  'godot/scenes/battle/battle.gd|battle_kind': '_api_battle_kind probes battle_api.gd for a wrapper that never landed; falls back to api.R.B.cfg, read once in _begin',
  'godot/scenes/battle/battle.gd|tables': '_api_tables probes battle_api.gd for tables(), which never landed; falls back to api.R.TB',
  'godot/scenes/battle/battle.gd|run_info': '_api_admiral probes battle_api.gd for run_info(), which never landed; falls back to api.R.RUN.admiral',
  'godot/scenes/battle/battle.gd|take_not_ported': '_api_not_ported probes battle_api.gd for take_not_ported(), which never landed; falls back to api.R.not_ported',
};

// Every function name a script defines, outside comments and strings (one file-level scan, gdscript_scan.js).
function funcDefs(text) {
  return [...scan(text).masked.matchAll(/^[ \t]*(?:static[ \t]+)?func[ \t]+([A-Za-z_][A-Za-z_0-9]*)[ \t]*\(/gm)].map(m => m[1]);
}

// A script inside a test/ folder: its functions do not count as the game's.
const isTestScript = rel => rel.split('/').some(part => part === 'test' || part === 'tests');

// scripts: Map(repo-relative path -> text). The function names the game scripts define.
function gameDefs(scripts) {
  const defs = new Set();
  for (const [rel, text] of scripts) if (!isTestScript(rel)) for (const name of funcDefs(text)) defs.add(name);
  return defs;
}

// One string literal naming a method: "m", 'm', &"m" (StringName), r"m" (raw), or their triple-quoted forms.
const LITERAL = /^&?r?("""|'''|"|')([A-Za-z_][A-Za-z_0-9]*)\1$/;

// Every has_method call in a script, outside comments and strings: { line, target } with target null when the argument
// is not one string literal.
function hasMethodCalls(text) {
  const views = scan(text);
  const calls = [];
  for (const m of views.masked.matchAll(/\bhas_method\s*\(/g)) {
    const args = callArgs(views, m.index + m[0].length - 1);
    const arg = args === null ? '(never closed)' : args.code.trim();
    const literal = args === null ? null : LITERAL.exec(arg);
    calls.push({ line: lineAt(views.masked, m.index), target: literal ? literal[2] : null, arg });
  }
  return calls;
}

// sources: Map(file -> text); defs: Set of defined names. Returns what fails and what passed.
function checkTargets(sources, defs, baseline = {}) {
  const unresolved = [];
  const nonLiteral = [];
  const baselined = new Set();
  let calls = 0;
  const targets = new Set();
  for (const [file, text] of sources) {
    for (const call of hasMethodCalls(text)) {
      calls++;
      if (call.target === null) { nonLiteral.push({ file, ...call }); continue; }
      targets.add(call.target);
      if (defs.has(call.target)) continue;
      const key = `${file}|${call.target}`;
      if (Object.hasOwn(baseline, key)) baselined.add(key);
      else unresolved.push({ file, ...call });
    }
  }
  const stale = Object.keys(baseline).filter(key => !baselined.has(key));
  return { calls, targets: targets.size, unresolved, nonLiteral, stale, baselined: baselined.size };
}

function report(result, baseline = {}) {
  const lines = [];
  for (const u of result.unresolved) {
    lines.push(`FAIL ${u.file}:${u.line} has_method("${u.target}") names no function in a game script under godot/ ` +
      '(renamed, deleted or defined only in a test?); fix the name, or add a reviewed BASELINE entry with its reason');
  }
  for (const n of result.nonLiteral) {
    lines.push(`FAIL ${n.file}:${n.line} has_method(${n.arg}) is not a string literal, so this lint cannot check it`);
  }
  for (const key of result.stale) {
    lines.push(Object.hasOwn(baseline, key)
      ? `FAIL BASELINE "${key}" is stale: the function now exists or the probe is gone, so remove the entry`
      : `FAIL BASELINE "${key}" is stale`);
  }
  return lines;
}

// ---------------------------------------------------------------- synthetic scripts
{
  const callers = new Map([['godot/scenes/battle/battle.gd', [
    'func _ready() -> void:',
    '\tif fx.has_method("fire_volley"):',
    "\t\tfx.fire_volley()",
    "\tif hud.has_method('show_card') and story.has_method(&\"line_for\"):",
    '\t\tpass',
    '\t# a comment naming has_method("ghost_method") is not a call',
    '\tprint("#has_method in a string stays code") ; if x.has_method("fire_volley"): pass',
  ].join('\n')]]);
  const defs = new Set([
    ...funcDefs('func fire_volley(n := 1) -> void:\n\tpass\nstatic func show_card(id):\n\tpass\nfunc line_for (who):\n\tpass'),
  ]);
  assert.deepEqual([...defs].sort(), ['fire_volley', 'line_for', 'show_card']);
  const ok = checkTargets(callers, defs);
  assert.equal(ok.calls, 4);
  assert.equal(ok.targets, 3);
  assert.deepEqual(report(ok), []);

  // the case this lint exists for: the target is renamed and the guard would go quietly false
  const renamed = new Set(funcDefs('func fire_all_guns(n := 1) -> void:\n\tpass\nstatic func show_card(id):\n\tpass\nfunc line_for(who):\n\tpass'));
  const broke = checkTargets(callers, renamed);
  assert.deepEqual(broke.unresolved.map(u => `${u.line}:${u.target}`), ['2:fire_volley', '7:fire_volley']);
  assert.match(report(broke)[0], /^FAIL godot\/scenes\/battle\/battle\.gd:2 has_method\("fire_volley"\) names no function/);

  // a definition inside a comment does not count
  assert.deepEqual(funcDefs('# func fire_volley(n):\n\tvar s = "func line_for("'), []);

  // a non-literal argument cannot be checked, so it fails
  const dynamic = checkTargets(new Map([['godot/main/main.gd', 'func f(m):\n\tif node.has_method(m): node.call(m)']]), renamed);
  assert.equal(dynamic.nonLiteral.length, 1);
  assert.match(report(dynamic)[0], /has_method\(m\) is not a string literal/);

  // a BASELINE entry covers only its own file and method, and goes stale once the function exists
  const probe = new Map([['godot/scenes/battle/battle.gd', 'func f():\n\tif api.has_method("tables"): return api.tables()']]);
  const base = { 'godot/scenes/battle/battle.gd|tables': 'test reason' };
  assert.deepEqual(report(checkTargets(probe, new Set(), base), base), []);
  const elsewhere = new Map([['godot/main/main.gd', 'func f():\n\tif api.has_method("tables"): return api.tables()']]);
  const other = checkTargets(elsewhere, new Set(), base);
  assert.equal(other.unresolved.length, 1);
  assert.deepEqual(other.stale, ['godot/scenes/battle/battle.gd|tables']);
  const landed = checkTargets(probe, new Set(['tables']), base);
  assert.deepEqual(landed.stale, ['godot/scenes/battle/battle.gd|tables']);
  assert.match(report(landed, base)[0], /BASELINE "godot\/scenes\/battle\/battle\.gd\|tables" is stale/);
}
{
  // review round 1 (issue 4084): spacing before "(", raw literals and nested parentheses must not slip past
  const main = text => new Map([['godot/main/main.gd', text]]);
  const defs = new Set(['fire_volley']);
  const spaced = checkTargets(main('func f():\n\tif foo.has_method ("does_not_exist_xyz"): pass\n\tif foo.has_method\t(\n\t\t"fire_volley"\n\t): pass'), defs);
  assert.deepEqual(spaced.unresolved.map(u => `${u.line}:${u.target}`), ['2:does_not_exist_xyz']);
  assert.equal(spaced.calls, 2);
  const raw = checkTargets(main("func f():\n\tif a.has_method(r\"fire_volley\"): pass\n\tif b.has_method(r'gone_xyz'): pass\n\tif c.has_method(&'fire_volley'): pass"), defs);
  assert.deepEqual(raw.unresolved.map(u => `${u.line}:${u.target}`), ['3:gone_xyz']);
  assert.equal(raw.nonLiteral.length, 0);
  const nested = checkTargets(main('func f():\n\tif self.has_method(get_name()): pass\n\tif x.has_method(("fire_volley")): pass\n\tif y.has_method(str("a", ("b"))): pass'), defs);
  assert.deepEqual(nested.nonLiteral.map(n => `${n.line}:${n.arg}`), ['2:get_name()', '3:("fire_volley")', '4:str("a", ("b"))']);
  assert.match(report(nested)[0], /has_method\(get_name\(\)\) is not a string literal/);
  const open = checkTargets(main('func f():\n\tif x.has_method("fire_volley"'), defs);
  assert.deepEqual(open.nonLiteral.map(n => n.arg), ['(never closed)']);
  // a call spelled inside a string is not a call, and a ")" inside the argument's string does not end it early
  const quoted = checkTargets(main('func f():\n\tprint("x.has_method(\\"ghost\\") is how")\n\tif x.has_method("fire_volley") and y.has_method(str(")", "z")): pass'), defs);
  assert.equal(quoted.calls, 2);
  assert.deepEqual(quoted.unresolved, []);
  assert.deepEqual(quoted.nonLiteral.map(n => n.arg), ['str(")", "z")']);
  // a function only a test script defines does not count as the game's
  const scripts = new Map([
    ['godot/fx/fx.gd', 'func fire_volley():\n\tpass'],
    ['godot/fx/test/fx_check.gd', 'func only_in_test():\n\tpass'],
    ['godot/rules/tests/x.gd', 'func also_test():\n\tpass'],
  ]);
  assert.deepEqual([...gameDefs(scripts)], ['fire_volley']);
  const masked = checkTargets(main('func f():\n\tif x.has_method("only_in_test"): pass'), gameDefs(scripts));
  assert.deepEqual(masked.unresolved.map(u => u.target), ['only_in_test']);
}
{
  // review round 3 (issue 4084): triple-quoted strings are read file-wide, the same way in both lints
  // (a) a fake definition inside """...""" or '''...''' is not a function, so it cannot satisfy has_method
  const doc = 'var DOC := """\nfunc bogus_xyz():\n\tpass\n"""\nvar MORE := \'\'\'\nstatic func bogus_too(a):\n\'\'\'\nfunc real_one():\n\tpass';
  assert.deepEqual(funcDefs(doc), ['real_one']);
  const fake = checkTargets(new Map([['godot/main/main.gd', 'func f():\n\tif x.has_method("bogus_xyz"): pass']]), gameDefs(new Map([['godot/fx/doc.gd', doc]])));
  assert.deepEqual(fake.unresolved.map(u => u.target), ['bogus_xyz']);
  // (b) a quote of either kind inside a triple-quoted string keeps the rest of the file in step
  const after = [
    'func f():',
    '\tvar note := """The 4" gun\'s arc"""',
    '\tvar tip := \'\'\'say "fire" twice, don\'t wait\'\'\'',
    '\tvar hash := """a # inside a string is not a comment"""',
    '\tif x.has_method("gone_xyz"): pass',
    '\tvar later := """has_method("not_a_call")"""',
    '\tif y.has_method(\'fire_volley\'): pass',
  ].join('\n');
  const kept = checkTargets(new Map([['godot/main/main.gd', after]]), new Set(['fire_volley']));
  assert.equal(kept.calls, 2);
  assert.deepEqual(kept.unresolved.map(u => `${u.line}:${u.target}`), ['5:gone_xyz']);
  // a plain string left open at the end of its line ends there, so it cannot swallow the next line's call
  const open = checkTargets(new Map([['godot/main/main.gd', 'func f():\n\tvar bad := "never closed\n\tif x.has_method("gone_xyz"): pass']]), new Set());
  assert.deepEqual(open.unresolved.map(u => `${u.line}:${u.target}`), ['3:gone_xyz']);
  // CRLF reads as LF, and the two views stay the same length
  const views = scan('a := """x\r\ny"""  # c\r\nb()');
  assert.equal(views.code.length, views.masked.length);
  assert.equal(views.masked, 'a := """ \n """     \nb()');
}

// ---------------------------------------------------------------- the real scripts
function walk(dir, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (SKIP_DIRS.has(entry.name)) continue;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, out);
    else if (entry.name.endsWith('.gd')) out.push(full);
  }
  return out;
}
for (const [key, why] of Object.entries(BASELINE)) {
  assert.ok(SOURCES.includes(key.split('|')[0]), `BASELINE "${key}" names a file this lint does not scan`);
  assert.ok(typeof why === 'string' && why.trim().length >= 20, `BASELINE "${key}" needs a real reason`);
}
const scripts = new Map(walk(path.join(ROOT, 'godot')).map(file =>
  [path.relative(ROOT, file).split(path.sep).join('/'), fs.readFileSync(file, 'utf8')]));
const defs = gameDefs(scripts);
const testScripts = [...scripts.keys()].filter(isTestScript).length;
const sources = new Map(SOURCES.map(rel => [rel, fs.readFileSync(path.join(ROOT, rel), 'utf8')]));
const result = checkTargets(sources, defs, BASELINE);
assert.ok(result.calls > 50, `expected the three files to hold their has_method guards (found ${result.calls})`);
const failures = report(result, BASELINE);
for (const line of failures) console.error(line);
if (failures.length) {
  process.exitCode = 1;
} else {
  console.log(`PASS has_method_4084: ${result.calls} has_method calls (${result.targets} targets) in ${SOURCES.length} files ` +
    `resolve against ${defs.size} functions in ${scripts.size - testScripts} game scripts (${testScripts} test scripts ` +
    `not counted); ${result.baselined} reviewed probes baselined`);
}

module.exports = { checkTargets, funcDefs, gameDefs, hasMethodCalls };
