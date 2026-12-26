#!/usr/bin/env node
'use strict';
// Refs #4662. A missing reference is a lead for manual review, never a deletion rule.
// node tools/ci/ui_unused_symbols.js [--root REPO] [--strict]
const fs = require('node:fs');
const path = require('node:path');
const { parseArgs } = require('node:util');
const { DEFAULT_ROOT, isTestFile, scanGdScript } = require('./gd_graph');

const callbacks = new Set([
  '_init', '_initialize', '_finalize', '_enter_tree', '_ready', '_exit_tree', '_notification',
  '_process', '_physics_process', '_draw', '_input', '_gui_input', '_shortcut_input',
  '_unhandled_input', '_unhandled_key_input', '_get_minimum_size', '_make_custom_tooltip',
  '_get_drag_data', '_can_drop_data', '_drop_data', '_pressed', '_toggled', '_to_string',
  '_get', '_set', '_get_property_list', '_validate_property', '_has_point', '_get_tooltip',
]);
const skip = new Set(['.git', '.godot', 'node_modules', 'build', '__pycache__']);

function* sources(root, dir = '') {
  for (const entry of fs.readdirSync(path.join(root, dir), { withFileTypes: true })) {
    const file = path.posix.join(dir, entry.name);
    if (entry.isDirectory() && !skip.has(entry.name)) yield* sources(root, file);
    if (entry.isFile() && /\.(?:gd|tscn|tres|godot|[cm]?js|ts|cs|py|ps1|sh|bat)$/.test(file)) yield file;
  }
}

function scriptPath(file, ref) {
  return ref.startsWith('res://') ? path.posix.join('godot', ref.slice(6)) : path.posix.join(path.posix.dirname(file), ref);
}

// Named functions and lambdas can span lines. Only commas at the outer
// level separate parameters, since types and default values can nest.
function* parameters(masked) {
  for (const m of masked.matchAll(/\bfunc\b\s*\w*\s*\(/g)) {
    let start = m.index + m[0].length;
    let depth = 1;
    for (let i = start; i < masked.length; i++) {
      const ch = masked[i];
      if (depth === 1 && (ch === ',' || ch === ')')) {
        const name = /^\s*(\w+)/.exec(masked.slice(start, i))?.[1];
        if (name) yield name;
        if (ch === ')') break;
        start = i + 1;
      } else if ('([{'.includes(ch)) depth++;
      else if (')]}'.includes(ch)) depth--;
    }
  }
}

// Recognize script aliases and instances such as SYTheme.new() and var sy_theme: SYTheme.
// An unresolved receiver can keep several namesakes alive. Prefer that to a false alarm.
function owners(file, { code, masked }, classes) {
  const aliases = new Map(classes);
  aliases.set('self', file);
  function bind(name, target) {
    // Two functions can reuse a local name for different scripts.
    aliases.set(name, aliases.has(name) && aliases.get(name) !== target ? undefined : target);
  }
  const loads = new Set();
  for (const m of masked.matchAll(/\b(?:const|var)\s+(\w+)[ \t]*(?::\s*\w*)?\s*=\s*(?:preload|load)\s*\(\s*(["'])/g)) {
    const ref = code.slice(m.index + m[0].length).split(m[2], 1)[0];
    if (!ref.endsWith('.gd')) continue;
    loads.add(m.index);
    bind(m[1], scriptPath(file, ref));
  }
  // Count every binding, including ones we cannot resolve. HUD.PlateLayer
  // is not an instance of HUD, and an untyped local can shadow a known one.
  for (const m of masked.matchAll(/\bvar\s+(\w+)(?:\s*:\s*(\w+)\b(?!\s*\.)|\s*:?=\s*(\w+)\s*\.\s*new\s*\()?/g)) {
    if (!loads.has(m.index)) bind(m[1], aliases.get(m[2] || m[3]));
  }
  for (const [, name] of masked.matchAll(/\bfor\s+(\w+)/g)) bind(name, undefined);
  for (const name of parameters(masked)) bind(name, undefined);
  return aliases;
}

function audit(root = DEFAULT_ROOT) {
  if (!fs.statSync(path.join(root, 'godot/ui')).isDirectory()) throw new Error('Expected godot/ui under --root');
  const files = [...sources(root)].sort();
  const read = file => fs.readFileSync(path.join(root, file), 'utf8');
  const scripts = new Map();
  const classes = new Map();
  const parents = new Map();
  const byName = new Map();
  const helpers = [];
  for (const file of files) {
    if (!file.endsWith('.gd')) continue;
    const { code, masked } = scanGdScript(read(file));
    scripts.set(file, { code, masked });
    const type = /^class_name\s+(\w+)/m.exec(masked);
    if (type) classes.set(type[1], file);
    const base = /^extends\s+(?:["']([^"']+\.gd)["']|(\w+))/m.exec(code);
    if (base) parents.set(file, base[1] ? scriptPath(file, base[1]) : base[2]);
    if (!file.startsWith('godot/ui/') || isTestFile(file)) continue;
    // Only top-level functions. Signals and inner classes have separate ownership.
    masked.split('\n').forEach((line, i) => {
      const name = /^(?:static\s+)?func\s+(\w+)\s*\(/.exec(line)?.[1];
      if (!name || callbacks.has(name)) return;
      const helper = { file, line: i + 1, name };
      helpers.push(helper);
      if (!byName.has(name)) byName.set(name, new Map());
      byName.get(name).set(file, helper);
    });
  }

  const used = new Set();
  function mark(name, owner) {
    const definitions = byName.get(name);
    if (!definitions) return;
    if (!owner) {
      for (const helper of definitions.values()) used.add(helper);
      return;
    }
    // A derived card can call a base helper without qualifying the receiver.
    const seen = new Set();
    while (!definitions.has(owner)) {
      if (!parents.has(owner) || seen.has(owner)) return;
      seen.add(owner);
      const base = parents.get(owner);
      owner = classes.get(base) || base;
    }
    used.add(definitions.get(owner));
  }

  for (const file of files) {
    const views = scripts.get(file);
    if (!views) {
      // Scene connections, animation tracks, theme resources and external harnesses
      // can name a method without a script owner or even a call expression.
      for (const [name] of read(file).matchAll(/\b[A-Za-z_]\w*\b/g)) mark(name);
      continue;
    }
    const aliases = owners(file, views, classes);
    const body = views.masked.replace(/\bfunc\s+\w+/g, s => ' '.repeat(s.length));
    // Bare callbacks include resized.connect(_fit_width) and _fit_width.bind(...).
    for (const [, receiver, member, local] of body.matchAll(/(?:\b(\w+)\s*)?\.\s*(\w+)|\b(\w+)\b/g)) {
      if (local || receiver) mark(local || receiver, file);
      if (member) mark(member, aliases.get(receiver));
    }
    // Count exact string names, including &"name" and constants passed on to a
    // dynamic call. Narrow the owner for direct call and Callable arguments.
    for (const m of views.code.matchAll(/(["'])([A-Za-z_]\w*)\1/g)) {
      if (!byName.has(m[2])) continue;
      const before = body.slice(Math.max(0, m.index - 160), m.index);
      const receiver = /(?:(\w+)\s*\.\s*(?:call|call_deferred|callv|has_method)\s*\(|\bCallable\s*\(\s*(\w+)\s*,)\s*&?$/.exec(before);
      mark(m[2], receiver && aliases.get(receiver[1] || receiver[2]));
    }
  }

  const candidates = helpers.filter(helper => !used.has(helper));
  return { files: files.length, helpers: helpers.length, unused: candidates.length, candidates };
}

if (require.main === module) {
  const { values } = parseArgs({ options: { root: { type: 'string' }, strict: { type: 'boolean' } } });
  const report = audit(values.root);
  console.log(JSON.stringify(report, null, 2));
  if (values.strict && report.unused) process.exitCode = 1;
}

module.exports = { audit };
