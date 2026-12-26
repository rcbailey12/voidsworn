'use strict';
// Refs #4677. Run with node tools/ci/ui_static_laws_lint.js [repo root].
// Exceptions identify the existing use, never a whole directory or a global allowance.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { scanGdScript } = require('./gd_graph');

const RAW_SCREENS = new Set([
  'godot/main/title.gd',
  'godot/ui/campaign/campaign_ui.gd',
  'godot/ui/campaign/flagship_podium.gd',
  'godot/ui/campaign/map3d.gd',
]);
const SIGNALS = {
  'godot/bench/load_1434.gd': 'connect("cover_dropped"',
  'godot/world/world_living.gd': 'connect("storm_drained"',
  'godot/ui/theme/orders_kit.gd': 'connect("pressed"',
  'godot/main/player_path.gd': 'emit_signal("pressed"',
};
const JOYPAD = 'event is InputEventJoypadButton or event is InputEventJoypadMotion';
const SCREEN_TEXTURE = 'uniform sampler2D screen_tex : hint_screen_texture';

function lintFile(file, text) {
  // Match gd_graph's normalized offsets on CRLF checkouts.
  text = text.replace(/\r\n?/g, '\n');
  const problems = [];
  function report(index, what) {
    problems.push(file + ':' + text.slice(0, index).split('\n').length + ': ' + what);
  }
  if (file.endsWith('.vsm')) report(0, 'remove obsolete .vsm file');
  if (file === 'godot/project.godot') {
    for (const m of text.matchAll(/^[ \t]*(?:display\/)?window\/stretch(?:\/[^=\r\n]*)?[ \t]*=/gm)) {
      report(m.index, 'window/stretch belongs to ui_scale.gd');
    }
  }
  if (file.includes('/test/')) return problems;
  const ui = file.startsWith('godot/ui/');
  let lensAllowed = file === 'godot/ui/campaign/map3d_shaders.gd';
  function shader(source, offset) {
    const shaderCode = source.replace(/\/\/[^\n]*|\/\*[\s\S]*?\*\//g, s => s.replace(/[^\n]/g, ' '));
    for (const m of shaderCode.matchAll(/\bhint_screen_texture\b/g)) {
      if (lensAllowed && shaderCode.slice(0, m.index + m[0].length).endsWith(SCREEN_TEXTURE)) lensAllowed = false;
      else report(offset + m.index, 'hint_screen_texture adds a screen copy');
    }
  }
  if (ui && /\.gdshader(?:inc)?$/.test(file)) shader(text, 0);
  if (!file.endsWith('.gd')) return problems;

  const { masked, code } = scanGdScript(text);
  // Join explicit continuations without disturbing offsets in diagnostics.
  const gd = masked.replace(/\\\n/g, '  ');
  function ban(pattern, what) {
    for (const m of gd.matchAll(pattern)) report(m.index, what || 'Godot 3 API: ' + m[0]);
  }
  ban(/\bget_tree\s*\(\s*\)\s*\.\s*create_tween\s*\(/g, 'get_tree().create_tween must be node-bound');
  ban(/\b(?:KinematicBody(?:2D)?|Spatial|Pool(?:Byte|String|Int|Real|Vector2|Vector3|Color)Array)\b|\.\s*instance\s*\(|\brand_range\s*\(/g);
  let signal = SIGNALS[file];
  // The scanner keeps quote delimiters, so a string argument is visible without scanning its contents as code.
  for (const m of gd.matchAll(/\b(?:emit_signal\s*\(|connect\s*\(\s*&?["'])/g)) {
    if (signal && code.startsWith(signal, m.index)) signal = null;
    else report(m.index, 'Godot 3 API: ' + m[0]);
  }
  const joy = file === 'godot/ui/playtest_notes.gd' ? gd.indexOf(JOYPAD) : -1;
  for (const m of gd.matchAll(/\bInputEventJoypad\w*/g)) {
    if (joy < 0 || m.index < joy || m.index >= joy + JOYPAD.length) report(m.index, 'InputEventJoypad outside playtest notes');
  }
  if (ui) {
    ban(/\bset_loops\s*\(/g, 'set_loops is forbidden in the UI');
    ban(/\bhint_screen_texture\b/g, 'hint_screen_texture adds a screen copy');
    // Only shader declarations inside literals count. Prose mentioning the hint is harmless.
    for (const m of masked.matchAll(/("""|'''|"|')\s*?\1/g)) {
      const start = m.index + m[1].length;
      const literal = code.slice(start, m.index + m[0].length - m[1].length);
      if (/\b(?:shader_type\s+\w+\s*;|uniform\s+(?:(?:lowp|mediump|highp)\s+)?\w+\s+\w+\s*:)/.test(literal)) shader(literal, start);
    }
  }
  if (ui || /^godot\/(?:main|scenes)\//.test(file)) {
    for (const m of gd.matchAll(/\bcreate_tween\s*\(\s*\)/g)) {
      if (!file.startsWith('godot/ui/theme/') && !RAW_SCREENS.has(file)) {
        report(m.index, 'new screen create_tween: use the UI kit');
      }
      const before = gd.slice(gd.lastIndexOf('\n', m.index) + 1, m.index);
      const after = gd.slice(m.index + m[0].length);
      if (!keepsHandle(before) && !freesNode(after)) {
        report(m.index, 'unstored create_tween: keep its handle');
      }
    }
  }
  return problems;
}

// Stored or returned directly, including a node reached via $Path, a lookup, or a factory.
function keepsHandle(before) {
  const receiver = /(?:[$%]?[\w/]+(?:\([^()]*\)|\[[^\]]*\])?\s*\.\s*)+$/;
  return /(?:\breturn\b|(?<![=!<>])=)\s*\(*\s*$/.test(before.replace(receiver, ''));
}

// Only a callback in this call chain can excuse a disposable tween.
// Skip balanced arguments so a nested call, comment or later statement cannot supply the callback.
function freesNode(rest) {
  const call = /^\s*\.\s*(\w+)\s*\(/;
  for (let m; (m = call.exec(rest));) {
    let depth = 1;
    let i = m[0].length;
    for (; i < rest.length && depth; i++) {
      if (rest[i] === '(') depth++;
      if (rest[i] === ')') depth--;
    }
    if (depth) return false;
    if (m[1] === 'tween_callback' && /^\s*(?:\w+\s*\.\s*)*queue_free\s*$/.test(rest.slice(m[0].length, i - 1))) return true;
    rest = rest.slice(i);
  }
  return false;
}

// Hooks may point git at a different checkout or a temporary index. Use the requested root.
function gitEnv() {
  const env = { ...process.env };
  for (const key of ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_COMMON_DIR']) delete env[key];
  return env;
}

function lint(root) {
  const problems = [];
  function walk(dir) {
    for (const entry of fs.readdirSync(path.join(root, dir), { withFileTypes: true })) {
      const file = dir + '/' + entry.name;
      if (entry.isDirectory()) {
        if (file !== 'godot/.godot') walk(file);
      } else if (entry.isFile() && /\.(?:gd|gdshader|gdshaderinc|vsm)$/.test(file)) {
        const text = file.endsWith('.vsm') ? '' : fs.readFileSync(path.join(root, file), 'utf8');
        problems.push(...lintFile(file, text));
      }
    }
  }
  const project = 'godot/project.godot';
  problems.push(...lintFile(project, fs.readFileSync(path.join(root, project), 'utf8')));
  walk('godot');
  // Godot regenerates ignored sidecars locally. Only the index is authoritative.
  const tracked = execFileSync('git', ['ls-files', '-z', '--', '*.uid'], { cwd: root, encoding: 'utf8', env: gitEnv() });
  // where_ryan_plays_tests.js pins the capture driver's UID. No other sidecar belongs in git.
  for (const file of tracked.split('\0').filter(Boolean)) {
    if (file !== 'godot/bench/where_ryan_plays.gd.uid') problems.push(file + ': tracked .uid file');
  }
  return problems;
}

module.exports = { lint, lintFile, gitEnv };

if (require.main === module) {
  const problems = lint(path.resolve(process.argv[2] || path.join(__dirname, '../..')));
  for (const problem of problems) console.error(problem);
  console.log((problems.length ? 'FAIL' : 'PASS') + ': ui_static_laws_lint');
  process.exitCode = problems.length ? 1 : 0;
}
