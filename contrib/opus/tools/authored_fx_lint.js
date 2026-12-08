'use strict';

// RULEBOOK 6.9a (R492). This is a file-level check, not a renderer: a file
// that loads an authored asset still needs review for what each layer shows.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const ROOT = path.resolve(__dirname, '../../..');
const FX = 'godot/fx/';
const SOURCE = /\.(?:gd|tscn|tres)$/i;
const SHAPE = 'QuadMesh|SphereMesh|BoxMesh|CylinderMesh|ImmediateMesh|ShaderMaterial|StandardMaterial3D';
const CONSTRUCTOR = new RegExp(`\\b(${SHAPE}|CPUParticles3D)\\s*\\.\\s*new\\s*\\(`, 'g');
const SCENE_SHAPE = new RegExp(`^\\s*\\[(?:gd_resource|sub_resource|node)\\b[^\\]]*\\btype\\s*=\\s*"(${SHAPE}|CPUParticles3D)"`);
const DRAW_PASS = /\b(draw_pass_?[1-4])\s*=(?!=)\s*(?!\s*(?:null\b|$))|\b(set_draw_pass_mesh)\s*\(\s*[^,]+,\s*(?!\s*null\b)/g;
const TOKENS = /"""[\s\S]*?"""|'''[\s\S]*?'''|"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|#[^\r\n]*/g;
const ASSET = /\.(?:png|exr|webp|glb)$|(?:^|\/)[^"']*(?:kit|bake|flipbook|atlas|mesh)[^"']*\.tres$/i;

// Board and UI files are outside FX. Test probes don't draw the shipped effect.
const isEffect = file => file.startsWith(FX) && !file.startsWith(FX + 'test/') && SOURCE.test(file);
const blank = match => match.replace(/[^\r\n]/g, ' ');

function hasAuthoredLoad(source, scene) {
  if (scene) {
    return [...source.matchAll(/^\s*\[ext_resource\b[^\r\n\]]*\]/gm)].some(([entry]) => {
      const file = /\bpath\s*=\s*"([^"]+)"/.exec(entry)?.[1];
      return file && (ASSET.test(file) || (/\.tres$/i.test(file) && /\btype\s*=\s*"(?:ArrayMesh|Mesh|AtlasTexture|Texture2D)"/.test(entry)));
    });
  }
  // Read literal paths and simple local path variables, including concatenated atlas paths.
  const paths = new Set();
  const hasAsset = expr => [...expr.matchAll(/"([^"\r\n]+)"|'([^'\r\n]+)'/g)]
    .some(([, double, single]) => ASSET.test(double ?? single));
  for (const [, name, expr] of source.matchAll(/^\s*(?:const|var)\s+(\w+)\s*(?::[^=\r\n]*)?=([^\r\n]+)/gm)) {
    if (hasAsset(expr)) paths.add(name);
  }
  return [...source.matchAll(new RegExp(`${TOKENS.source}|\\b(?:preload|load|load_from_file)\\s*\\(\\s*([^\\r\\n),]+)`, 'g'))]
    .some(([, args]) => {
      return args && (hasAsset(args) || paths.has(args.trim()));
    });
}

function scan(file, source) {
  if (!isEffect(file)) return [];
  const scene = !/\.gd$/i.test(file);
  const noComments = scene ? source.replace(/^\s*;[^\r\n]*/gm, blank)
    : source.replace(TOKENS, token => token.startsWith('#') ? blank(token) : token);
  if (hasAuthoredLoad(noComments, scene)) return [];
  const code = scene ? noComments : noComments.replace(TOKENS, blank);
  const hits = [];
  let func = '<top-level>';
  for (const [index, line] of code.split(/\r?\n/).entries()) {
    const header = /^\s*(?:static\s+)?func\s+(\w+)\s*\(/.exec(line);
    if (header) func = header[1];
    else if (/^\S/.test(line)) func = '<top-level>';
    const types = [...line.matchAll(DRAW_PASS)].map(([, property, setter]) => `GPUParticles3D ${property || setter}`);
    const shapeMatches = scene ? [SCENE_SHAPE.exec(line)].filter(Boolean) : [...line.matchAll(CONSTRUCTOR)];
    for (const [, type] of shapeMatches) types.push(type);
    for (const shape of types) hits.push({ file, line: index + 1, function: func, shape });
  }
  return hits;
}

function filesToCheck(root, all, pin) {
  const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 });
  const paths = (...args) => git(...args, '-z', '--', FX).split('\0').filter(Boolean);
  const untracked = paths('ls-files', '--others', '--exclude-standard');
  if (all) return [...new Set([...paths('ls-files', '--cached'), ...untracked])].sort().filter(isEffect);
  const base = pin || 'origin/main';
  let compare = base;
  if (!pin) {
    try { compare = git('merge-base', base, 'HEAD').trim(); }
    catch (error) {
      if (error.status !== 1 && error.status !== 128) throw error;
      return filesToCheck(root, true);
    }
  }
  return [...new Set([...paths('diff', '--name-only', '--no-renames', '--diff-filter=ACMT', compare), ...untracked])]
    .sort().filter(isEffect);
}

function main() {
  const args = process.argv.slice(2);
  if (args.length && (args.length !== 1 || args[0] !== '--all')) throw new Error('Usage: node authored_fx_lint.js [--all]');
  const allowed = new Set(require('./authored_fx_allow.json').map(entry => `${entry.file}:${entry.function}`));
  const files = filesToCheck(ROOT, args.includes('--all'), process.env.CI_PLAN_MAIN);
  let failures = 0;
  for (const file of files) {
    let source;
    try { source = fs.readFileSync(path.join(ROOT, file), 'utf8'); }
    catch (error) { if (error.code === 'ENOENT') continue; throw error; }
    for (const hit of scan(file, source)) {
      if (allowed.has(`${file}:${hit.function}`)) continue;
      console.error(`6.9a: ${file}:${hit.line} draws ${hit.shape} with no authored texture, flipbook or mesh; bake it in Blender (RULEBOOK 6.9a, R492)`);
      failures++;
    }
  }
  if (failures) process.exitCode = 1;
  else console.log(`PASS: authored_fx_lint (${files.length} FX source files)`);
}

if (require.main === module) {
  try { main(); } catch (error) { console.error(`FAIL: ${error.message}`); process.exitCode = 1; }
}
module.exports = { filesToCheck, scan };
