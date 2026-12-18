'use strict';
// Issue 4084 (Tech Debt Wave 1B): battle.gd, main.gd and map3d.gd guard about 110 duck-typed calls with
// X.has_method("m"). When m is renamed or deleted, the guard turns false and the feature goes quiet with no error.
// This standing lint fails unless every has_method target in those three files names a function that some script under
// godot/ defines (`func m(` or `static func m(`, outside comments).
// Known probes for functions that were never written sit in BASELINE, keyed "file|method", each with its reason. A new
// unresolved target fails, a has_method with a non-literal argument fails (it cannot be checked), and a BASELINE entry
// whose function now exists fails as stale, so the list only shrinks.
//   node contrib/opus/tools/has_method_4084_tests.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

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

// Drop a GDScript comment from one line, leaving "#" inside a string alone.
function stripComment(line) {
  let quote = null;
  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (quote) {
      if (ch === '\\') i++;
      else if (ch === quote) quote = null;
    } else if (ch === '"' || ch === "'") {
      quote = ch;
    } else if (ch === '#') {
      return line.slice(0, i);
    }
  }
  return line;
}
const code = text => text.replace(/\r\n/g, '\n').split('\n').map(stripComment).join('\n');

// Every function name a script defines.
function funcDefs(text) {
  return [...code(text).matchAll(/^[ \t]*(?:static[ \t]+)?func[ \t]+([A-Za-z_][A-Za-z_0-9]*)[ \t]*\(/gm)].map(m => m[1]);
}

// Every has_method call in a script: { line, target } with target null when the argument is not a string literal.
function hasMethodCalls(text) {
  const body = code(text);
  const calls = [];
  for (const m of body.matchAll(/\bhas_method\(\s*([^()]*?)\s*\)/g)) {
    const literal = /^&?(["'])([A-Za-z_][A-Za-z_0-9]*)\1$/.exec(m[1]);
    calls.push({ line: body.slice(0, m.index).split('\n').length, target: literal ? literal[2] : null, arg: m[1] });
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
    lines.push(`FAIL ${u.file}:${u.line} has_method("${u.target}") names no function in godot/ (renamed or deleted?); ` +
      'fix the name, or add a reviewed BASELINE entry with its reason');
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
const defs = new Set();
const scripts = walk(path.join(ROOT, 'godot'));
for (const file of scripts) for (const name of funcDefs(fs.readFileSync(file, 'utf8'))) defs.add(name);
const sources = new Map(SOURCES.map(rel => [rel, fs.readFileSync(path.join(ROOT, rel), 'utf8')]));
const result = checkTargets(sources, defs, BASELINE);
assert.ok(result.calls > 50, `expected the three files to hold their has_method guards (found ${result.calls})`);
const failures = report(result, BASELINE);
for (const line of failures) console.error(line);
if (failures.length) {
  process.exitCode = 1;
} else {
  console.log(`PASS has_method_4084: ${result.calls} has_method calls (${result.targets} targets) in ${SOURCES.length} files ` +
    `resolve against ${defs.size} functions in ${scripts.length} scripts; ${result.baselined} reviewed probes baselined`);
}

module.exports = { checkTargets, funcDefs, hasMethodCalls };
