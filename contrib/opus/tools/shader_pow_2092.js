'use strict';
// GLSL pow(x, e) is undefined for negative x, even for integral e (issues 2092, 4666).
// Check the base independently of the exponent. For a signed square use d * d.
const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '../../..');
const GODOT = path.join(ROOT, 'godot');

function findClose(text, open) {
  let depth = 0;
  for (let i = open; i < text.length; i++) {
    const ch = text[i];
    if (ch === '(') depth++;
    else if (ch === ')') { depth--; if (depth === 0) return i; }
  }
  return -1;
}

function splitArgs(inner) {
  const args = [];
  let depth = 0, start = 0;
  for (let i = 0; i < inner.length; i++) {
    const ch = inner[i];
    if (ch === '(') depth++;
    else if (ch === ')') depth--;
    else if (ch === ',' && depth === 0) { args.push(inner.slice(start, i)); start = i + 1; }
  }
  args.push(inner.slice(start));
  return args;
}

// Match a whole call. A leading max in max(x, 0.0) - y does not protect the result.
function callArgs(expr, name) {
  if (!expr.startsWith(name + '(') || findClose(expr, name.length) !== expr.length - 1) return null;
  return splitArgs(expr.slice(name.length + 1, -1));
}

function literal(expr) {
  return /^(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?$/i.test(expr) ||
    /^vec[234]\(/.test(expr) && !!callArgs(expr, expr.slice(0, 4))?.every(literal);
}

function guarded(expr) {
  while (expr.startsWith('(') && findClose(expr, 0) === expr.length - 1) expr = expr.slice(1, -1);
  if (literal(expr) || /^(\w+)\*\1$/.test(expr)) return true;
  if (callArgs(expr, 'abs') || callArgs(expr, 'smoothstep') || callArgs(expr, 'length')) return true;
  if (callArgs(expr, 'max')?.some(literal)) return true;
  const clamp = callArgs(expr, 'clamp');
  if (clamp && literal(clamp[1])) return true;
  // A unit complement is safe only with an upper bound, even on a normalized dot product.
  if (expr.startsWith('1.0-')) {
    const upper = callArgs(expr.slice(4), 'clamp')?.[2];
    return Number(upper) <= 1;
  }
  return expr.startsWith('0.5+0.5*') && ['sin', 'cos'].some(fn => callArgs(expr.slice(8), fn));
}

// Resolve simple local guards. Keep mixed expressions and inputs supplied by other shader
// fragments narrow: these are the specific non-negative sources used in the live shaders.
function safeBase(base, before, file) {
  const expr = base.replace(/\s+/g, '');
  if (guarded(expr)) return true;
  const local = name => {
    const writes = new RegExp('\\b' + name + '\\s*([*/+-]?=)(?!=)\\s*([^;]+);', 'g');
    const matches = [...before.matchAll(writes)];
    let last = matches.pop();
    // Scorch scales a clamped value by a positive factor (ls_lipw is in [0, 1]).
    if (file === 'godot/fx/layers/scorch.gd' && name === 'ls_t' &&
        last?.[1] === '*=' && last[2].trim() === 'mix(0.5, 1.0, ls_lipw)') last = matches.pop();
    if (!last) return '';
    // A write inside an earlier function or a conditional arm cannot prove the
    // current value safe. Do not fall back to a guard before that write either.
    let depth = 0;
    for (const ch of before.slice(last.index)) {
      if (ch === '{') depth++;
      if (ch === '}' && --depth < 0) return '<out of scope>';
    }
    return last[1] === '=' ? last[2].replace(/\s+/g, '') : '<modified>';
  };
  if (/^\w+$/.test(expr) && guarded(local(expr))) return true;
  switch (file) {
    case 'godot/fx/fx_shaders.gd':
      // Sprite age is below life, ripple is a flipbook channel and h21 returns fract.
      return (expr === 'heat' && local(expr) === 'clamp(dens-thr,0.0,1.0)*(1.0-t*0.6)') ||
        (expr === 'rp.r' && local('rp') === 'flip4(shield_ripple,ruv,f)') ||
        expr === 'h21(fi+seed+5.9)';
    case 'godot/fx/layers/scorch.gd':
      // SLAG patches inherit the clamped temperature from fx_death.gd.
      return (expr === 'temperature' && !local(expr) && /\b(?:slag_band|heat_cool)\b/.test(before)) ||
        (expr === 'ls_lipw' && local(expr) === 'lip?smoothstep(0.30,1.0,slag_band.y):0.0');
    case 'godot/world/sky/hollow_sun_shader.gd':
      // hs_eval_disc_phase receives the caller's clamped radial coordinate.
      return expr === 'u' && !local(expr) && before.includes('hs_eval_disc_phase(float u,');
    case 'godot/world/world_planet.gd':
      return expr === 'u/0.16' && local('u') === 'acos(clamp(dot(d,cp),-1.0,1.0))/r';
    case 'godot/world/world_living.gd':
      return expr === 'min(peak,1.0)' && guarded(local('peak'));
    case 'godot/world/world_rocks.gd':
      return expr === 'textureLod(sky_tex,uv,4.0).rgb' ||
        (['e/max(e.x,max(e.y,e.z))', 'min(e.x,min(e.y,e.z))/e'].includes(expr) &&
          local('e') === 'max(rock_ext,vec3(1e-3))');
    default: return false;
  }
}

function offendersAt(source, file = '') {
  const block = source.replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, s => ' '.repeat(s.length));
  const found = [];
  const re = /\bpow\s*\(/g;
  let m;
  while ((m = re.exec(block))) {
    const open = block.indexOf('(', m.index);
    const close = findClose(block, open);
    if (close < 0) continue;
    const args = splitArgs(block.slice(open + 1, close));
    if (args.length !== 2) continue;
    if (safeBase(args[0], block.slice(0, m.index), file)) continue;
    found.push({ index: m.index, call: source.slice(m.index, close + 1) });
  }
  return found;
}

function offenders(block) {
  return offendersAt(block).map(o => o.call);
}

// Include short shader strings and patches, skipping GDScript math and comments.
function shaderBlocks(text) {
  const blocks = [];
  const re = /("""|''')([\s\S]*?)\1|"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|#[^\r\n]*/g;
  let m;
  while ((m = re.exec(text))) {
    if (m[0][0] === '#') continue;
    const body = m[2] ?? m[0].slice(1, -1);
    if (!m[1] && (!/\bpow\s*\((?!\.\.\.)/.test(body) || /\.contains\(\s*$/.test(text.slice(0, m.index)))) continue;
    blocks.push({ start: m.index + (m[1] ? 3 : 1), body });
  }
  return blocks;
}

function walk(dir, out) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (entry.isDirectory()) {
      if (entry.name === '.godot' || entry.name === 'gen') continue;
      walk(path.join(dir, entry.name), out);
    } else if (/\.(gd|gdshader|gdshaderinc)$/.test(entry.name)) out.push(path.join(dir, entry.name));
  }
  return out;
}

function scanFile(file, standalone = false) {
  const text = fs.readFileSync(file, 'utf8');
  const relative = path.relative(ROOT, file).replace(/\\/g, '/');
  const bad = [];
  for (const block of standalone ? [{ start: 0, body: text }] : shaderBlocks(text)) {
    for (const { index, call } of offendersAt(block.body, relative)) {
      const line = text.slice(0, block.start + index).split('\n').length;
      bad.push({ file: relative, line, call });
    }
  }
  return bad;
}

// A standalone .gdshader file is one GLSL block: scan the whole file exactly the same way.
function scanShaderFile(file) {
  return scanFile(file, true);
}

function selfTest() {
  const cases = [
    ['float a = pow((x - y) / z, 2.0);', 1],
    ['float a = pow(x * x, 2.0);', 0],
    ['float a = pow((x - y) / z, 3.0);', 1],
    ['pow(x, 1.5)', 1],
    ['pow(x, k)', 1],
    ['pow(max(x, 0.0) - y, k)', 1],
    ['pow(max(x, -1.0), k)', 1],
    ['pow(1.0 - clamp(dot(n, v), 0.0, 1.0), k)', 0],
    ['pow(1.0 - clamp(x, 0.0, 2.0), k)', 1],
    ['float v = abs(x); pow(v, k)', 0],
    ['float v = abs(x); v = y; pow(v, k)', 1],
    ['float v = abs(x); if (b) { v = y; } pow(v, k)', 1],
    ['void a() { float x = abs(y); } void b(float x) { pow(x, k); }', 1],
    ['pow((max(x, 0.0)), k)', 0],
    ['// pow(x, k)\n/* pow(x, 1.5) */ pow(max(x, 0.0), k)', 0],
    ['float a = spow((x - y) / z, 2.0);', 0],
    ['float a = pow(max(x - y, 0.0), 2.0);', 0],
  ];
  for (const [text, want] of cases) {
    const got = offenders(text).length;
    if (got !== want) return 'self-test: ' + JSON.stringify(text) + ' gave ' + got + ', wanted ' + want;
  }
  return '';
}

function main() {
  const selfError = selfTest();
  if (selfError) { console.error('FAIL: ' + selfError); process.exit(1); }
  if (process.argv.includes('--selftest')) return console.log('PASS: shader pow self-test, including pow(x, 1.5) and pow(x, k)');

  const files = walk(GODOT, []);
  const bad = [];
  for (const file of files) {
    if (!file.endsWith('.gd')) bad.push(...scanShaderFile(file));
    else bad.push(...scanFile(file));
  }

  if (bad.length) {
    for (const b of bad) console.error('FAIL: ' + b.file + ':' + b.line + ' ' + b.call);
    console.error('FAIL: ' + bad.length + ' shader pow calls need a non-negative base. Use pow(max(x, 0.0), e) or d * d for a signed square.');
    process.exit(1);
  }
  console.log('PASS: no unguarded shader pow bases in ' + files.length + ' files (all exponents)');
}

if (require.main === module) main();

module.exports = { offenders, offendersAt, shaderBlocks, scanFile, scanShaderFile, walk, selfTest };
