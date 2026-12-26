'use strict';

// RULEBOOK 6.9a and 8.5a (R492). This is a source check, not a renderer. Trace the
// layer's own material/mesh. An unrelated load is never evidence.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { pinIsHead } = require('./ci_diff_base');
const ROOT = path.resolve(__dirname, '../../..');
const FX = 'godot/fx/';
const VISUAL = [FX, 'godot/world/', 'godot/render/', 'godot/ui/campaign/'];
const AUDIO = 'godot/audio/';
const BATTLE = 'godot/scenes/battle/';
const SCOPES = [...VISUAL, AUDIO, BATTLE];
const RULES = ['contrib/opus/tools/authored_fx_lint.js', 'contrib/opus/tools/authored_fx_allow.json'];
const SOURCE = /\.(?:gd|gdshader|tscn|tres)$/i;
const SHAPE = 'QuadMesh|SphereMesh|BoxMesh|CylinderMesh|CapsuleMesh|PlaneMesh|PrismMesh|TorusMesh|ImmediateMesh|ArrayMesh|ShaderMaterial|StandardMaterial3D|CPUParticles3D';
const CONSTRUCTOR = new RegExp(`\\b(${SHAPE})\\s*\\.\\s*new\\s*\\(`, 'g');
const SCENE_SHAPE = new RegExp(`^(?:${SHAPE})$`);
const TOKENS = /"""[\s\S]*?"""|'''[\s\S]*?'''|"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|#[^\r\n]*/g;
const SHADER_TYPE = /^\s*shader_type\s+(spatial|canvas_item|particles|sky|fog)\s*;/;
const shaderWithoutComments = text => text.replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, '');
const IDENT = /^[a-z_]\w*$/i;
const PROPERTY = /^(\w+)\.(mesh|material|material_override|material_overlay|albedo_texture|texture|draw_pass_?[1-4])$/;
const isEffect = file => VISUAL.some(dir => file.startsWith(dir) && !file.startsWith(dir + 'test/')) && SOURCE.test(file);
const isAudio = file => file.startsWith(AUDIO) && !file.startsWith(AUDIO + 'test/') && /\.(?:gd|tscn|tres|json|js|py)$/i.test(file);
const isBattleScript = file => file.startsWith(BATTLE) && !file.startsWith(BATTLE + 'test/') && file.endsWith('.gd');
const inScope = file => isEffect(file) || isAudio(file) || isBattleScript(file);
// A script that draws pictures. What it saves is not authored art, so a change to it can fail an unchanged effect.
const isGenerator = file => VISUAL.some(dir => file.startsWith(dir)) && /\/make_\w*\.py$/.test(file);
// A changed file that can move a finding anywhere in the tree (R594): a shader, its caller, a picture script or a rule.
const affectsTree = file => inScope(file) || isGenerator(file) || RULES.includes(file);
const DRAW = /\b(draw_(?:arc|circle|(?:colored_)?polygon|line|polyline(?:_colors)?|multiline(?:_colors)?|rect|mesh|multimesh|primitive|animation_slice)|surface_begin|add_surface_from_arrays)\s*\(/g;
const HUD_PRIMITIVE = /^draw_(?:arc|circle|(?:colored_)?polygon|line|polyline(?:_colors)?|multiline(?:_colors)?|rect)$/;
const HUD_SCOPES = new Map([
  ['campaign_ui.gd', ['_approach_strip', '_jump_button', '_key_mark']],
  ['crest.gd', ['_draw']],
  ['debrief_ledger.gd', ['meter', '_build_timeline']],
  ['fleet_manifest.gd', ['meter', 'row', 'refresh']],
  ['killmail.gd', ['_add_portrait']],
  ['map3d.gd', ['_draw_overlay']],
  ['map_frames.gd', ['picked_bar', 'hull_bar', 'marker', 'draw_callout']],   // issue 3809: map column marks (HUD geometry)
  ['shipyard.gd', ['setup', '_meter']],
]);

function excluded({ file, function: scope, shape, shader }) {
  // RULEBOOK 6.9a allows board, hex grid, selection/orbit rings and HUD
  // geometry. These sites draw interface marks, not the effects near them.
  if (file === 'godot/render/board.gd') {
    return ['FILL_SHADER', 'RING_SHADER', 'OUTLINE_SHADER'].includes(shader) ||
      ['_hex_mesh', '_terrain_edges', '_edge_mesh', '_mm'].includes(scope) ||
      (scope === 'build' && shape === 'ShaderMaterial');
  }
  if (/^godot\/render\/shaders\/board_(?:fill|ring|outline)\.gdshader$/.test(file) && shader === '<shader>') return true;
  if (/^godot\/render\/shaders\/board_(?:fill|ring|outline)\.tres$/.test(file) && shape === 'ShaderMaterial') return true;
  // RULEBOOK 6.9a: tactical selection/target occluded silhouette overlay shares authored ship meshes (issue 4340).
  if (file === 'godot/render/ship_silhouette.gd') {
    return ['WRITER_SHADER', 'READER_SHADER'].includes(shader) ||
      (scope === 'make_materials' && shape === 'ShaderMaterial');
  }
  if (file === 'godot/ui/campaign/map3d_system.gd' && ['arc_mesh', 'orbit', 'orbit_arc', 'route_ribbon'].includes(scope)) return true;
  if (file === 'godot/ui/campaign/map3d.gd' && scope === '_torus' && shape === 'TorusMesh') return true;
  // Offscreen 2D GPU lookup field for nebula wake displacement/thinning (issue 3063); never shown as a visible shape.
  if (file === 'godot/world/nebula_wake.gd' && scope === '_field' && shape === 'ShaderMaterial') return true;
  // Campaign HUD primitives draw labels' plates, icons and meters. Keep
  // shader, mesh and particle findings even in these same scripts.
  return file.startsWith('godot/ui/campaign/') && HUD_PRIMITIVE.test(shape) &&
    HUD_SCOPES.get(file.slice('godot/ui/campaign/'.length))?.includes(scope);
}

// Pictures a script writes (godot/fx/**/make_*.py, e.g. textures/make_kit.py's beam_flow.png) are masks drawn in code,
// not authored assets (Artoo on 4df64782). One shared predicate for every texture proof below.
let generatedCache = null;
function generatedTextures() {
  if (generatedCache) return generatedCache;
  generatedCache = new Set();
  const walk = dir => {
    let entries = [];
    try { entries = fs.readdirSync(path.join(ROOT, dir), { withFileTypes: true }); } catch { return; }
    for (const entry of entries) {
      const rel = `${dir}/${entry.name}`;
      if (entry.isDirectory()) walk(rel);
      else if (isGenerator(rel)) {
        const text = fs.readFileSync(path.join(ROOT, rel), 'utf8');
        for (const [, name] of text.matchAll(/\.save\(\s*\w+\s*\/\s*['"]([^'"]+\.(?:png|exr|webp))['"]/g)) {
          generatedCache.add(`res://${dir.slice('godot/'.length)}/${name}`.toLowerCase());
        }
      }
    }
  };
  for (const dir of VISUAL) walk(dir.slice(0, -1));
  return generatedCache;
}
const isGeneratedTexture = uri => generatedTextures().has(String(uri || '').toLowerCase());
const isAuthoredTexture = uri => /\.(png|exr|webp)$/i.test(uri || '') && !isGeneratedTexture(uri);

// Strings get opaque tokens so comments, shader code and commas in paths do
// not look like GDScript. Keep newlines for diagnostics.
function parse(file, source) {
  const strings = [], stringLines = [];
  const stripped = source.replace(TOKENS, token => {
    if (token[0] === '#') return '';
    stringLines.push(token.split('\n').length - 1);
    const quoteLength = token.startsWith(token[0].repeat(3)) ? 3 : 1;
    return `~${strings.push(token.slice(quoteLength, -quoteLength)) - 1}~`;
  });
  const model = { file, strings, scopes: new Map(), blocks: [], shaders: [] };
  const top = { model, name: '<top-level>', statements: [], params: [] };
  model.scopes.set(top.name, top);
  model.blocks.push(top);
  let scope = top, pending = '', depth = 0, start = 0, indent = 0, offset = 0;
  for (const [index, line] of stripped.split(/\r?\n/).entries()) {
    const part = line.trim();
    const lineNumber = index + 1 + offset;
    for (const token of part.matchAll(/~(\d+)~/g)) offset += stringLines[+token[1]];
    if (!part) continue;
    if (!pending) {
      start = lineNumber;
      indent = line.length - line.trimStart().length;
    }
    pending += (pending ? ' ' : '') + part;
    for (const c of part) {
      if ('([{'.includes(c)) depth++;
      if (')]}'.includes(c)) depth--;
    }
    if (depth > 0 || /[+\\]$/.test(part)) {
      pending = pending.replace(/\\$/, '');
      continue;
    }
    let code = pending;
    pending = '';
    depth = 0;
    const header = /^(?:static\s+)?func\s+(\w+)\s*\(/.exec(code);
    if (header) {
      const params = argsAt(code, header[0].length - 1).map(arg => /^\w+/.exec(arg)?.[0]);
      scope = { model, name: header[1], params, statements: [] };
      model.scopes.set(scope.name, scope);
      model.blocks.push(scope);
      const body = /^\s*(?:->\s*\w+\s*)?:\s*(.+)$/.exec(code.slice(header[0].length + 1 +
        paramsEnd(code, header[0].length)));
      if (!body) continue;
      code = body[1];
    } else if (!indent) scope = top;
    const assign = /^(?:if .*?:\s*)?(?:(?:@\w+\s+)*(?:const|var)\s+)?([\w.]+(?:\[[^\]]+\])?)(?:\s*:\s*[^=]+?)?\s*:?=(?!=)\s*(.+)$/.exec(code);
    const stmt = { code, line: start, scope, lhs: assign?.[1], rhs: assign?.[2] };
    scope.statements.push(stmt);
    const shaderExpr = (/^~\d+~/.test(stmt.rhs) && stmt.rhs) ||
      /\b\w+\.mat\s*\(\s*(~\d+~[^,)]*)/.exec(code)?.[1];
    const parts = [...(shaderExpr || '').matchAll(/~(\d+)~/g)].map(m => shaderWithoutComments(strings[+m[1]]));
    const shaderStart = parts.findIndex(part => SHADER_TYPE.test(part));
    if (shaderStart !== -1 && (assign || /\b(?:mat|picture)\s*\(/.test(code))) {
      const shaderCode = parts.slice(shaderStart).join('\n');
      const samplers = sampledUniforms(shaderCode);
      stmt.shader = { stmt, name: /^~\d+~/.test(stmt.rhs) ? stmt.lhs : '<inline>', samplers, code: shaderCode };
      model.shaders.push(stmt.shader);
    }
  }
  return model;
}

const GLSL_CONTROL_KEYWORDS = new Set(['if', 'for', 'while', 'switch', 'else', 'return']);

function sampledUniforms(code) {
  const sample = name => new RegExp(`\\b(?:texture\\w*|texelFetch\\w*)\\s*\\(\\s*${name}\\b`);
  const helpers = [];
  for (const fn of code.matchAll(/\b(?:(?:lowp|mediump|highp)\s+)?([A-Za-z_]\w*)\s+([A-Za-z_]\w*)\s*\(([^)]*\bsampler2D\b[^)]*)\)\s*\{/g)) {
    if (GLSL_CONTROL_KEYWORDS.has(fn[1]) || GLSL_CONTROL_KEYWORDS.has(fn[2])) continue;
    const start = fn.index + fn[0].length;
    let depth = 1, end = start;
    for (; end < code.length && depth; end++) {
      if (code[end] === '{') depth++;
      if (code[end] === '}') depth--;
    }
    const body = code.slice(start, end);
    fn[3].split(',').forEach((arg, index) => {
      const name = /\bsampler2D\s+(\w+)/.exec(arg)?.[1];
      if (name && sample(name).test(body)) helpers.push([fn[2], index]);
    });
  }
  return [...code.matchAll(/\buniform\s+sampler2D\s+(\w+)\b/g)].map(m => m[1]).filter(name =>
    sample(name).test(code) || helpers.some(([helper, index]) =>
      [...code.matchAll(new RegExp(`\\b${helper}\\s*\\(`, 'g'))].some(call =>
        argsAt(code, call.index + call[0].length - 1)[index] === name)));
}

// Record each selector, including repeated arms, ranges, and step/smoothstep dispatches,
// rather than letting one approved shader name cover every later kind.
function shaderKinds(code) {
  const kindVar = '(?:k|rk|kind|[a-z]\\w*_kind|profile)';
  const numOrConst = '(?:-?\\d+(?:\\.\\d+)?|[A-Z][A-Z_0-9]*)';
  const selector = new RegExp(
    `\\b${kindVar}\\b\\s*(?:==|!=|<=|>=|<|>)\\s*${numOrConst}\\b|${numOrConst}\\s*(?:==|!=|<=|>=|<|>)\\s*\\b${kindVar}\\b`,
    'g'
  );
  const kinds = [...code.matchAll(selector)].map(m => m[0].replace(/\s+/g, ''));
  const stepSelector = new RegExp(
    `\\bstep\\s*\\(\\s*(?:${numOrConst}\\s*,\\s*(?:float\\s*\\(\\s*)?${kindVar}(?:\\s*\\))?|(?:float\\s*\\(\\s*)?${kindVar}(?:\\s*\\))?\\s*,\\s*${numOrConst})\\s*\\)`,
    'g'
  );
  const smoothstepSelector = new RegExp(
    `\\bsmoothstep\\s*\\(\\s*${numOrConst}\\s*,\\s*${numOrConst}\\s*,\\s*(?:float\\s*\\(\\s*)?${kindVar}(?:\\s*\\))?\\s*\\)`,
    'g'
  );
  for (const re of [stepSelector, smoothstepSelector]) {
    for (const m of code.matchAll(re)) kinds.push(m[0].replace(/\s+/g, ''));
  }
  for (const branch of code.matchAll(new RegExp(`\\bswitch\\s*\\(\\s*${kindVar}\\s*\\)\\s*\\{`, 'g'))) {
    const start = branch.index + branch[0].length;
    let depth = 1, end = start;
    for (; end < code.length && depth; end++) {
      if (code[end] === '{') depth++;
      if (code[end] === '}') depth--;
    }
    for (const [, label] of code.slice(start, end).matchAll(/\bcase\s+(-?\d+|[A-Z][A-Z_0-9]*)\s*:/g)) kinds.push('case ' + label);
  }
  return kinds;
}

function matchingEnd(text, open, openCh, closeCh) {
  let depth = 0;
  for (let i = open; i < text.length; i++) {
    if (text[i] === openCh) depth++;
    else if (text[i] === closeCh) {
      depth--;
      if (depth === 0) return i;
    }
  }
  return -1;
}

function readBranchBody(text, pos) {
  let i = pos;
  while (i < text.length && /\s/.test(text[i])) i++;
  if (i >= text.length) return null;
  if (text[i] === '{') {
    const end = matchingEnd(text, i, '{', '}');
    if (end < 0) return null;
    return { body: text.slice(i + 1, end), next: end + 1 };
  }
  let depth = 0;
  for (let j = i; j < text.length; j++) {
    if ('([{'.includes(text[j])) depth++;
    else if (')]}'.includes(text[j])) {
      depth--;
      if (depth < 0) return null;
    } else if (depth === 0 && text[j] === ';') return { body: text.slice(i, j + 1), next: j + 1 };
  }
  return null;
}

function splitSwitchCases(body) {
  const labels = [];
  const labelRe = /(?:case\s+([^:]+)|default)\s*:/y;
  let depth = 0;
  for (let i = 0; i < body.length; i++) {
    const c = body[i];
    if (c === '{') { depth++; continue; }
    if (c === '}') { depth--; continue; }
    if (depth !== 0 || (c !== 'c' && c !== 'd')) continue;
    if (i > 0 && /\w/.test(body[i - 1])) continue;
    labelRe.lastIndex = i;
    const m = labelRe.exec(body);
    if (m) {
      const label = m[1] ? 'case ' + m[1].trim() : 'default';
      labels.push({ label, start: i, bodyStart: i + m[0].length });
      i += m[0].length - 1;
    }
  }
  const arms = [];
  let pending = [];
  for (let k = 0; k < labels.length; k++) {
    const slice = body.slice(labels[k].bodyStart, k + 1 < labels.length ? labels[k + 1].start : body.length).trim();
    pending.push(labels[k].label);
    if (!slice) continue;
    arms.push({ label: pending.join('/'), body: slice });
    pending = [];
  }
  return arms;
}

// Split a GLSL block into ordered top-level segments: plain code vs if-chains vs switch blocks.
function segmentBlock(body) {
  const segments = [];
  const ifRe = /if\s*\(/y;
  const swRe = /switch\s*\(/y;
  const elseIfRe = /else\s+if\s*\(/y;
  const elseRe = /else(?=\s*\{|\s+)/y;
  let cursor = 0, plainStart = 0;
  const flushPlain = end => {
    if (end > plainStart) segments.push({ type: 'plain', text: body.slice(plainStart, end) });
  };
  while (cursor < body.length) {
    const c = body[cursor];
    if (c === 'i' && (cursor === 0 || !/\w/.test(body[cursor - 1]))) {
      ifRe.lastIndex = cursor;
      const ifMatch = ifRe.exec(body);
      if (ifMatch) {
        const condOpen = cursor + ifMatch[0].length - 1;
        const condClose = matchingEnd(body, condOpen, '(', ')');
        if (condClose < 0) { cursor++; continue; }
        const firstBody = readBranchBody(body, condClose + 1);
        if (!firstBody) { cursor++; continue; }
        flushPlain(cursor);
        const arms = [{ label: body.slice(condOpen + 1, condClose).replace(/\s+/g, ''), body: firstBody.body }];
        let pos = firstBody.next;
        let hasElse = false;
        while (pos < body.length) {
          let j = pos;
          while (j < body.length && /\s/.test(body[j])) j++;
          if (body[j] !== 'e') break;
          elseIfRe.lastIndex = j;
          const elseIf = elseIfRe.exec(body);
          if (elseIf) {
            const eOpen = j + elseIf[0].length - 1;
            const eClose = matchingEnd(body, eOpen, '(', ')');
            const eBody = eClose >= 0 && readBranchBody(body, eClose + 1);
            if (!eBody) break;
            arms.push({ label: body.slice(eOpen + 1, eClose).replace(/\s+/g, ''), body: eBody.body });
            pos = eBody.next;
            continue;
          }
          elseRe.lastIndex = j;
          const elseKw = elseRe.exec(body);
          if (elseKw) {
            const eBody = readBranchBody(body, j + elseKw[0].length);
            if (!eBody) break;
            arms.push({ label: 'else', body: eBody.body });
            hasElse = true;
            pos = eBody.next;
          }
          break;
        }
        segments.push({ type: 'if', arms, hasElse });
        cursor = pos;
        plainStart = pos;
        continue;
      }
    } else if (c === 's' && (cursor === 0 || !/\w/.test(body[cursor - 1]))) {
      swRe.lastIndex = cursor;
      const swMatch = swRe.exec(body);
      if (swMatch) {
        const exprOpen = cursor + swMatch[0].length - 1;
        const exprClose = matchingEnd(body, exprOpen, '(', ')');
        if (exprClose < 0) { cursor++; continue; }
        const swBody = readBranchBody(body, exprClose + 1);
        if (!swBody) { cursor++; continue; }
        flushPlain(cursor);
        segments.push({ type: 'switch', arms: splitSwitchCases(swBody.body) });
        cursor = swBody.next;
        plainStart = swBody.next;
        continue;
      }
    } else if (c === '{') {
      const end = matchingEnd(body, cursor, '{', '}');
      cursor = end >= 0 ? end + 1 : cursor + 1;
      continue;
    }
    cursor++;
  }
  flushPlain(body.length);
  return segments;
}

// Find a top-level ternary expression `cond ? thenExpr : elseExpr` inside an expression string.
function splitTopTernary(expr) {
  let depth = 0, qPos = -1, nestedQ = 0;
  for (let i = 0; i < expr.length; i++) {
    const c = expr[i];
    if ('([{'.includes(c)) depth++;
    else if (')]}'.includes(c)) depth--;
    else if (depth === 0) {
      if (c === '?') {
        if (qPos < 0) qPos = i;
        else nestedQ++;
      } else if (c === ':' && qPos >= 0) {
        if (nestedQ > 0) nestedQ--;
        else return { cond: expr.slice(0, qPos).trim(), thenExpr: expr.slice(qPos + 1, i).trim(), elseExpr: expr.slice(i + 1).trim() };
      }
    }
  }
  return null;
}

// Inspect a GLSL expression for balanced vs unbalanced texture sampling across ternaries.
function ternarySampleStatus(expr, blockSamples) {
  let trimmed = expr.trim();
  while (trimmed.startsWith('(') && matchingEnd(trimmed, 0, '(', ')') === trimmed.length - 1) {
    trimmed = trimmed.slice(1, -1).trim();
  }
  const top = splitTopTernary(trimmed);
  if (top) {
    const t = ternarySampleStatus(top.thenExpr, blockSamples);
    const e = ternarySampleStatus(top.elseExpr, blockSamples);
    const condSamples = blockSamples(top.cond);
    return {
      any: condSamples || t.any || e.any,
      always: condSamples || (t.always && e.always),
      unbalanced: t.unbalanced || e.unbalanced || (!condSamples && (t.any || e.any) && !(t.always && e.always)),
    };
  }
  if (trimmed.includes('?')) {
    // Check nested parenthesized subexpressions (e.g. `vec3 c = (cond ? texture(...) : vec3(1.0)) * k;`).
    for (let i = 0; i < trimmed.length; i++) {
      if (trimmed[i] !== '(') continue;
      const close = matchingEnd(trimmed, i, '(', ')');
      if (close < 0) continue;
      const inner = trimmed.slice(i + 1, close);
      if (inner.includes('?')) {
        const sub = ternarySampleStatus(inner, blockSamples);
        if (sub.unbalanced) {
          const outside = trimmed.slice(0, i) + ' ' + trimmed.slice(close + 1);
          const outsideSamples = blockSamples(outside);
          return { any: outsideSamples || sub.any, always: outsideSamples || sub.always, unbalanced: !outsideSamples };
        }
      }
      i = close;
    }
  }
  const s = blockSamples(trimmed);
  return { any: s, always: s, unbalanced: false };
}

function splitPlainStatements(text) {
  const stmts = [];
  let depth = 0, start = 0;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if ('([{'.includes(c)) depth++;
    else if (')]}'.includes(c)) depth--;
    else if (depth === 0 && c === ';') {
      const part = text.slice(start, i).trim();
      if (part) stmts.push(part);
      start = i + 1;
    }
  }
  const tail = text.slice(start).trim();
  if (tail) stmts.push(tail);
  return stmts;
}

// Per-branch check for texture-proven shaders (Refs #4225): a single sampled branch in a
// multi-branch uber-shader must not waive sibling branches that never sample an authored texture.
function untexturedBranches(code, allSamplers) {
  const hintSamplers = new Set(
    [...code.matchAll(/\buniform\s+sampler2D\s+(\w+)\s*:[^;]*\bhint_(?:depth|screen|normal_roughness)_texture\b/g)].map(m => m[1])
  );
  const samplers = [...allSamplers].filter(name => name && !hintSamplers.has(name));
  if (!samplers.length) return [];
  const samplerSet = new Set(samplers);
  const directRe = new RegExp(`\\b(?:texture\\w*|texelFetch\\w*)\\s*\\(\\s*(?:${samplers.join('|')})\\b`);
  const paramHelpers = [];
  const globalHelpers = [];
  for (const fn of code.matchAll(/\b(?:(?:lowp|mediump|highp)\s+)?([A-Za-z_]\w*)\s+([A-Za-z_]\w*)\s*\(([^)]*)\)\s*\{/g)) {
    const retType = fn[1], fnName = fn[2];
    if (GLSL_CONTROL_KEYWORDS.has(retType) || GLSL_CONTROL_KEYWORDS.has(fnName)) continue;
    if (['fragment', 'vertex', 'light', 'process', 'sky', 'fog'].includes(fnName)) continue;
    const open = fn.index + fn[0].length - 1;
    const close = matchingEnd(code, open, '{', '}');
    if (close < 0) continue;
    const fnBody = code.slice(open + 1, close);
    if (directRe.test(fnBody)) globalHelpers.push(fnName);
    if (/\bsampler2D\b/.test(fn[3])) {
      fn[3].split(',').forEach((arg, index) => {
        const pname = /\bsampler2D\s+(\w+)/.exec(arg)?.[1];
        if (pname && new RegExp(`\\b(?:texture\\w*|texelFetch\\w*)\\s*\\(\\s*${pname}\\b`).test(fnBody)) {
          paramHelpers.push([fnName, index]);
        }
      });
    }
  }
  const blockSamples = text => {
    if (directRe.test(text)) return true;
    for (const helper of globalHelpers) {
      if (new RegExp(`\\b${helper}\\s*\\(`).test(text)) return true;
    }
    for (const [helper, index] of paramHelpers) {
      for (const call of text.matchAll(new RegExp(`\\b${helper}\\s*\\(`, 'g'))) {
        const arg = argsAt(text, call.index + call[0].length - 1)[index];
        if (samplerSet.has(arg)) return true;
      }
    }
    return false;
  };

  // Extract entry point body (fragment, process, or sky).
  const entryMatch = /\bvoid\s+(?:fragment|process|sky)\s*\(\s*\)\s*\{/.exec(code);
  if (!entryMatch) return [];
  const entryOpen = entryMatch.index + entryMatch[0].length - 1;
  const entryClose = matchingEnd(code, entryOpen, '{', '}');
  if (entryClose < 0) return [];
  const entryBody = code.slice(entryOpen + 1, entryClose);

  const isDiscardOnly = text => {
    const clean = text.replace(/^\s*\{|\}\s*$/g, '').trim();
    return clean === 'discard;' || clean === 'discard; break;';
  };
  const hasReturn = text => /\breturn\b/.test(text);
  const plainAlwaysSamples = text => {
    for (const stmt of splitPlainStatements(text)) {
      const rhs = stmt.includes('=') && !/^\s*(?:if|while|for)\b/.test(stmt)
        ? stmt.slice(stmt.indexOf('=') + 1)
        : stmt;
      if (ternarySampleStatus(rhs, blockSamples).always) return true;
    }
    return false;
  };
  const armAlwaysSamples = (armBody, depth = 0) => {
    if (isDiscardOnly(armBody)) return true;
    if (depth > 6) return blockSamples(armBody);
    return segmentBlock(armBody).some(seg => segmentAlwaysSamples(seg, depth + 1));
  };
  const segmentAlwaysSamples = (seg, depth = 0) => {
    if (seg.type === 'plain') return plainAlwaysSamples(seg.text);
    if (seg.type === 'if') {
      return seg.hasElse && seg.arms.length > 0 &&
        seg.arms.every(a => armAlwaysSamples(a.body, depth));
    }
    if (seg.type === 'switch') {
      return seg.arms.some(a => a.label.split('/').includes('default')) &&
        seg.arms.every(a => armAlwaysSamples(a.body, depth));
    }
    return false;
  };

  const hits = [];
  const analyzeBlock = (blockText, outerBefore, outerAfter, depth = 0) => {
    if (depth > 6) return;
    const segments = segmentBlock(blockText);
    const segAlways = segments.map(s => segmentAlwaysSamples(s));
    const sampledBefore = segments.map((_, idx) =>
      outerBefore || segAlways.slice(0, idx).some(Boolean));
    const sampledAfter = segments.map((_, idx) =>
      outerAfter || segAlways.slice(idx + 1).some(Boolean));

    for (let i = 0; i < segments.length; i++) {
      const seg = segments[i];
      if (sampledBefore[i]) continue;
      if (seg.type === 'plain') {
        if (!sampledAfter[i] && seg.text.includes('?')) {
          const stmts = splitPlainStatements(seg.text);
          let localSampledBefore = false;
          for (let s = 0; s < stmts.length; s++) {
            const stmt = stmts[s];
            const rhs = stmt.includes('=') && !/^\s*(?:if|while|for)\b/.test(stmt)
              ? stmt.slice(stmt.indexOf('=') + 1)
              : stmt;
            const st = ternarySampleStatus(rhs, blockSamples);
            if (!localSampledBefore && st.unbalanced) {
              const localAfter = stmts.slice(s + 1).some(later => {
                const lrhs = later.includes('=') ? later.slice(later.indexOf('=') + 1) : later;
                return ternarySampleStatus(lrhs, blockSamples).always;
              });
              if (!localAfter) hits.push('ternary');
            }
            if (st.always) localSampledBefore = true;
          }
        }
        continue;
      }
      const anyArmSamples = seg.arms.some(a => blockSamples(a.body));
      for (const arm of seg.arms) {
        if (isDiscardOnly(arm.body)) continue;
        if (blockSamples(arm.body)) {
          // Recurse into sampling arms so a nested untextured else/switch/ternary is never waived.
          analyzeBlock(arm.body, false, sampledAfter[i], depth + 1);
          continue;
        }
        // An early return before any texture sample bypasses any later sample unconditionally.
        if (hasReturn(arm.body)) {
          hits.push(arm.label);
          continue;
        }
        // In a multi-branch dispatch where a sibling arm samples a texture and no later
        // unconditional sample covers this arm, this branch draws procedurally without a texture.
        if (!sampledAfter[i] && anyArmSamples && (seg.type === 'switch' || seg.arms.length > 1)) {
          hits.push(arm.label);
        }
      }
      // Single-arm if (kind == 0) { sample } with no else and no later sample, but later output writes.
      if (seg.type === 'if' && !seg.hasElse && anyArmSamples && !sampledAfter[i]) {
        const afterText = segments.slice(i + 1).map(s => s.type === 'plain' ? s.text : '').join('\n');
        if (/\b(?:ALBEDO|COLOR|EMISSION)\s*=/.test(afterText) && !seg.arms.every(a => isDiscardOnly(a.body))) {
          hits.push('fallthrough');
        }
      }
    }
  };
  analyzeBlock(entryBody, false, false, 0);
  return hits;
}

function paramsEnd(code, start) {
  let depth = 0;
  for (let i = start; i < code.length; i++) {
    if (code[i] === ')' && depth === 0) return i - start;
    if (code[i] === '(') depth++;
    if (code[i] === ')') depth--;
  }
  return code.length;
}

function argsAt(code, open) {
  const args = [];
  let depth = 0, start = open + 1;
  for (let i = start; i < code.length; i++) {
    const c = code[i];
    if (depth === 0 && (c === ',' || c === ')')) {
      if (i > start) args.push(code.slice(start, i).trim());
      start = i + 1;
      if (c === ')') break;
    } else if ('([{'.includes(c)) depth++;
    else if (')]}'.includes(c)) depth--;
  }
  return args;
}

function stringValue(expr, model) {
  const m = /^~(\d+)~$/.exec(expr);
  return m && model.strings[+m[1]];
}

function definition(name, { scope, line }) {
  const find = (s, before) => s.statements.findLast(stmt => stmt.lhs === name && stmt.line < before);
  return find(scope, line) || find(scope.model.scopes.get('<top-level>'), Infinity);
}

function scriptFile(name, stmt) {
  const def = definition(name, stmt);
  const m = /^preload\s*\(\s*(~\d+~)\s*\)$/.exec(def?.rhs || '');
  const uri = m && stringValue(m[1], stmt.scope.model);
  return uri?.startsWith('res://') ? 'godot/' + uri.slice(6) : null;
}

function resolveFunction(name, stmt, models) {
  const [first, second] = name.split('.');
  if (!second) return stmt.scope.model.scopes.get(first);
  return models.get(scriptFile(first, stmt))?.scopes.get(second);
}

const castless = expr => expr.trim().replace(/\s+as\s+\w+$/, '');
const callOf = expr => /^(\w+(?:\.\w+)?)\s*\(/.exec(expr);

function conditionalBranches(expr) {
  let depth = 0, first;
  for (let i = 0; i < expr.length; i++) {
    if ('([{'.includes(expr[i])) depth++;
    if (')]}'.includes(expr[i])) depth--;
    if (depth !== 0) continue;
    if (expr.startsWith(' if ', i) && first === undefined) first = i;
    else if (expr.startsWith(' else ', i) && first !== undefined) return [expr.slice(0, first), expr.slice(i + 6)];
  }
  return null;
}

// Effects playbook sections 1 and 5. These checks are independent of the art budget:
// binding a texture does not keep an effect bright in fog or reserve a shadow slot.
function checkBattleLighting(model, hits) {
  if (model.file.startsWith('godot/ui/campaign/')) return;
  const statements = model.blocks.flatMap(scope => scope.statements);
  for (const stmt of statements) {
    if (stmt.shader) checkEffectFog(stmt.shader, hits);
    else {
      // Parenthesized templates and returned strings need no material binding to count.
      for (const [, index] of stmt.code.matchAll(/~(\d+)~/g)) {
        const code = shaderWithoutComments(model.strings[+index]);
        if (SHADER_TYPE.test(code) && !/\.replace\s*\(/.test(stmt.code)) {
          checkEffectFog({ stmt, name: stmt.lhs || '<inline>', code }, hits);
        }
      }
    }
  }
  // Pooled lights are created and registered in different functions in fx.gd.
  if (statements.some(s => /\badd_to_group\s*\(\s*(?:\w+\.)*CUBE_GROUP\b/.test(s.code))) return;
  for (const stmt of statements) {
    if (!/\bomni_shadow_mode\s*=(?!=)\s*(?:\w+\.)*SHADOW_CUBE\b/.test(stmt.code)) continue;
    hits.push({ file: model.file, line: stmt.line, function: stmt.scope.name, rule: 'cube',
      shape: 'register cube-shadow lights with add_to_group(DIRECTOR.CUBE_GROUP)' });
  }
}

function checkEffectFog({ stmt, name, code }, hits) {
  const file = stmt.scope.model.file;
  if (file.startsWith('godot/ui/campaign/') || !/^\s*shader_type\s+spatial\s*;/.test(code)) return;
  // Lit scenery and base hull materials receive fog. fx_hull patches EXTERIOR for hull marks.
  if ((file === 'godot/fx/fx_hull.gd' && name === 'EXTERIOR') ||
      (file === 'godot/world/world_rocks.gd' && name === 'ROCK_SHADER') ||
      (file === 'godot/world/world_shaders.gd' && name === 'ROCK') ||
      (file === 'godot/world/world_living.gd' && name === 'WRECK_SHADER') ||
      file === 'godot/render/shaders/squadron_craft_skin.gdshader') return;
  const modes = [...code.matchAll(/\brender_mode\s+([^;]*);/g)].map(m => m[1]);
  // Leave plain opaque surfaces and partial headers to their caller. Templates can
  // supply the render mode at assembly time.
  if (!modes.length && !/\b(?:ALPHA|EMISSION)\s*[+*]?=/.test(code)) return;
  if (modes.some(mode => /\bfog_disabled\b|%s|%\w+%/.test(mode))) return;
  hits.push({ file, line: stmt.line, function: stmt.scope.name, shader: name, rule: 'fog',
    shape: name + ' needs render_mode fog_disabled' });
}

function scanFiles(sources) {
  const models = new Map(), shaders = new Map(), result = new Map();
  for (const [file, source] of sources) {
    if (isAudio(file)) {
      result.set(file, scanAudio(file, source));
      continue;
    }
    if (!isEffect(file) && !isBattleScript(file)) continue;
    result.set(file, []);
    if (/\.gd$/i.test(file)) {
      const model = parse(file, source);
      checkBattleLighting(model, result.get(file));
      if (!isBattleScript(file)) models.set(file, model);
    } else if (/\.gdshader$/i.test(file)) {
      const code = shaderWithoutComments(source);
      if (SHADER_TYPE.test(code)) {
        const stmt = parse(file, 'shader').blocks[0].statements[0];
        const shader = { stmt, name: '<shader>', samplers: sampledUniforms(code), code };
        checkEffectFog(shader, result.get(file));
        shaders.set(file, shader);
      }
    }
  }

  // Follow simple identifiers, local/qualified helpers and returned values.
  // An unresolved value is not proof. Bound recursion keeps dynamic code cheap.
  function* trace(expr, stmt, kind, env = new Map(), budget = 24) {
    if (!expr || budget <= 0) return;
    expr = castless(expr);
    const lambda = /^(\()?func\s*\(\)\s*(?:->\s*\w+\s*)?:\s*return\s+(.+)$/.exec(expr);
    if (lambda) expr = lambda[1] ? lambda[2].replace(/\)$/, '') : lambda[2];
    const next = (value, site = stmt, args = env) => trace(value, site, kind, args, budget - 1);
    const model = stmt.scope.model;
    if (kind === 'shader' && (stmt.shader && /~\d+~/.test(expr))) {
      yield stmt.shader;
      return;
    }
    if (kind === 'path') {
      const literal = stringValue(expr, model);
      if (literal !== null) yield literal;
      else if (expr.includes('+') || expr.includes('%')) {
        // Only the path's final string/segment can establish the extension.
        const last = expr.split('+').at(-1).trim();
        if (last !== expr || last.includes('%')) yield* next(last.split('%')[0].trim());
      }
    }
    const conditional = expr.includes(' if ') && conditionalBranches(expr);
    if (conditional) {
      for (const branch of conditional) yield* next(branch);
      return;
    }
    if (IDENT.test(expr) || /^[\w.]+\[[\w~]+\]$/.test(expr)) {
      const def = definition(expr, stmt);
      if (def) {
        if (kind === 'shader' && def.shader) yield def.shader;
        else {
          for (const value of next(def.rhs, def)) yield value;
          if (kind === 'map' && IDENT.test(expr)) {
            // A returned dictionary populated by a loop over a literal map,
            // as in pilot.gd's bindings(). Trace the loaded value, not just its key.
            for (const entry of stmt.scope.statements) {
              const index = new RegExp(`^${expr}\\[(\\w+)\\]$`).exec(entry.lhs || '');
              if (!index || entry.line >= stmt.line || trace(entry.rhs, entry, 'texture', env, budget - 1).next().done) continue;
              yield* loopKeys(index[1], entry, env, budget - 1);
            }
          }
        }
      } else if (env.has(expr)) {
        const arg = env.get(expr);
        yield* next(arg.expr, arg.stmt, arg.env);
      }
      return;
    }
    if (kind === 'map' && /^\{.*\}$/.test(expr)) {
      const pairs = argsAt('(' + expr.slice(1, -1) + ')', 0);
      for (const pair of pairs) {
        const entry = /^(~\d+~)\s*:\s*(.+)$/.exec(pair);
        if (entry && !trace(entry[2], stmt, 'texture', env, budget - 1).next().done) yield stringValue(entry[1], model);
      }
      return;
    }
    if (kind === 'mesh') {
      const instance = /^(.*?)\.instantiate\(\)$/.exec(expr);
      const child = /^(\w+)\.(?:get_node|get_child)\s*\(.+\)$/.exec(expr);
      if (instance || child) {
        yield* next((instance || child)[1]);
        return;
      }
    }
    const override = /^(\w+)\.material_override$/.exec(expr);
    if (kind === 'material' && override) {
      const def = definition(expr, stmt);
      yield* (def ? next(def.rhs, def) : next(override[1]));
      return;
    }
    const imported = /^(\w+)\.(\w+)$/.exec(expr);
    if (imported && kind === 'shader') {
      const foreign = models.get(scriptFile(imported[1], stmt));
      const def = foreign?.scopes.get('<top-level>').statements.find(s => s.lhs === imported[2]);
      if (def?.shader) yield def.shader;
      return;
    }
    // Shader text patched with additional uniforms still has the base shader.
    if (kind === 'shader' && /(?:\.replace\(|\.patch\()/.test(expr)) {
      const replace = expr.indexOf('.replace(');
      if (replace !== -1) yield* next(expr.slice(0, replace));
      else yield* next(argsAt(expr, expr.indexOf('('))[0]);
      return;
    }
    const call = callOf(expr);
    if (!call) return;
    const args = argsAt(expr, call[0].length - 1);
    const name = call[1];
    // The hull shader cache compiles its first argument unchanged. Trace its
    // source so only a sampled texture on the resulting material counts.
    const shared = /^(\w+)\.shared_shader$/.exec(name);
    if (kind === 'shader' && shared && scriptFile(shared[1], stmt) === FX + 'fx_hull.gd') {
      yield* next(args[0]);
      return;
    }
    // The bounded FX atlas stock caches Texture2D loads by normalized path. Trace its
    // first argument as a texture path so authored bakes pass while generated masks fail.
    const stockFetch = /^(\w+)\.fetch$/.exec(name);
    if (kind === 'texture' && stockFetch && scriptFile(stockFetch[1], stmt) === FX + 'fx_atlas_stock.gd') {
      for (const value of trace(args[0], stmt, 'path', env, budget - 1)) {
        if (isAuthoredTexture(value) || /(?:atlas|flipbook|bake)[^/]*\.tres$/i.test(value)) yield true;
      }
      return;
    }
    if (['load', 'preload', 'Image.load_from_file', 'ResourceLoader.load'].includes(name)) {
      for (const value of trace(args[0], stmt, 'path', env, budget - 1)) {
        if (kind === 'texture' && (isAuthoredTexture(value) || /(?:atlas|flipbook|bake)[^/]*\.tres$/i.test(value))) yield true;
        if (kind === 'mesh' && (/\.glb$/i.test(value) || /(?:kit|bake|mesh)[^/]*\.tres$/i.test(value))) yield true;
        if (kind === 'shader' && value?.startsWith('res://')) {
          const shader = shaders.get('godot/' + value.slice(6));
          if (shader) yield shader;
        }
      }
      return;
    }
    if (kind === 'material' && /^\w+\.mat$/.test(name)) {
      for (const shader of trace(args[0], stmt, 'shader', env, budget - 1)) {
        const samplers = localTextures(shader, stmt, env, budget - 1);
        for (const u of samplers) addShaderSampler(shader, u);
        yield { shader, stmt, site: stmt, texture: samplers.size > 0 };
      }
      return;
    }
    if (kind === 'material' && /^\w+\.picture$/.test(name)) {
      for (const material of next(args[1])) yield { ...material, site: stmt };
      return;
    }
    if (kind === 'material' && /\.bind\(|\.call\(/.test(expr)) {
      const bind = expr.indexOf('.bind(');
      if (bind !== -1) {
        yield* next(expr.slice(0, bind) + expr.slice(bind + 5));
      } else yield* next(expr.slice(0, expr.indexOf('.call(')));
      return;
    }
    if (kind === 'material' && /^(?:ShaderMaterial|StandardMaterial3D)\.new$/.test(name)) {
      if (name === 'ShaderMaterial.new' && IDENT.test(stmt.lhs)) {
        const link = stmt.scope.statements.find(s => s.line > stmt.line && s.lhs === stmt.lhs + '.shader');
        const code = link && definition(link.rhs + '.code', link);
        if (link) {
          for (const shader of trace(code ? code.rhs : link.rhs, code || link, 'shader', env, budget - 1)) {
            const samplers = localTextures(shader, stmt, env, budget - 1);
            for (const u of samplers) addShaderSampler(shader, u);
            yield { shader, stmt, site: stmt, texture: samplers.size > 0 };
            return;
          }
        }
      }
      yield { stmt, site: stmt };
      return;
    }
    if (kind === 'texture' && name === 'ImageTexture.create_from_image') {
      yield* next(args[0]);
      return;
    }
    if (kind === 'path' && name.endsWith('.path_join')) {
      yield* next(args[0]);
      return;
    }
    const fn = resolveFunction(name, stmt, models);
    if (!fn) return;
    const bindings = new Map(fn.params.map((param, i) => [param, { expr: args[i], stmt, env }]));
    for (const site of fn.statements) {
      const ret = /^(?:if .*?:\s*)?return\s+(.+)$/.exec(site.code);
      if (ret) {
        for (const value of next(ret[1], site, bindings)) yield kind === 'material' ? { ...value, site: stmt } : value;
      }
    }
  }

  function* loopKeys(name, stmt, env, budget) {
    const loop = stmt.scope.statements.findLast(s => s.line < stmt.line && s.code.startsWith(`for ${name} in `));
    if (!loop) return;
    const expr = loop.code.slice(`for ${name} in `.length, -1).trim();
    const def = definition(expr, loop);
    if (def?.rhs.startsWith('{')) {
      for (const match of def.rhs.matchAll(/(~\d+~)\s*:/g)) yield stringValue(match[1], def.scope.model);
    } else {
      yield* trace(expr, loop, 'map', env, budget);
    }
  }

  function localTextures(shader, creation, env, budget) {
    const bound = new Set();
    if (!shader.samplers.length || !IDENT.test(creation.lhs)) return bound;
    const name = creation.lhs;
    const prefix = `${name}.set_shader_parameter(`;
    for (const stmt of creation.scope.statements) {
      if (stmt.line <= creation.line) continue;
      if (stmt.lhs === name) break;
      if (!stmt.code.startsWith(prefix)) continue;
      const [key, value] = argsAt(stmt.code, prefix.length - 1);
      const uniform = stringValue(key, stmt.scope.model);
      const lookup = /^(\{.*\})\[\w+\]$/.exec(key || '');
      const uniforms = lookup ? argsAt('(' + lookup[1].slice(1, -1) + ')', 0).map(pair =>
        stringValue(pair.split(':').at(-1).trim(), stmt.scope.model)) : [uniform];
      if (!trace(value, stmt, 'texture', env, budget).next().done) {
        for (const u of uniforms) if (shader.samplers.includes(u)) bound.add(u);
      }
      const match = /^(\w+)\[(\w+)\]$/.exec(value || '');
      if (match && key === match[2]) {
        const loop = stmt.scope.statements.findLast(s => s.line < stmt.line && s.code === `for ${key} in ${match[1]}:`);
        if (loop) {
          for (const candidate of trace(match[1], loop, 'map', env, budget)) {
            if (shader.samplers.includes(candidate)) bound.add(candidate);
          }
        }
      }
    }
    return bound;
  }

  const authored = (expr, stmt, kind) => !trace(expr, stmt, kind).next().done;
  const proof = new Map();
  const shaderProvenSamplers = new Map();
  const shaderMeshProven = new Set();
  const addShaderSampler = (shader, uniform) => {
    if (!shader || !uniform) return;
    if (!shaderProvenSamplers.has(shader)) shaderProvenSamplers.set(shader, new Set());
    shaderProvenSamplers.get(shader).add(uniform);
  };
  const pictures = [];
  const constructors = [];

  function qualify(material, uniform) {
    if (uniform && material.shader && !material.shader.samplers.includes(uniform)) return;
    const key = material.site || material.stmt;
    if (!proof.has(key)) proof.set(key, new Map());
    const materials = proof.get(key);
    materials.set(material.shader, (materials.get(material.shader) || 0) | (uniform ? 1 : 2));
    if (material.shader) {
      if (uniform) addShaderSampler(material.shader, uniform);
      else shaderMeshProven.add(material.shader);
    }
  }
  function hasProof(material, flag = 3) {
    return Boolean((material.texture ? 1 : 0) & flag ||
      (proof.get(material.site || material.stmt)?.get(material.shader) & flag));
  }
  function hit(stmt, shape, shader) {
    const { scope, line } = stmt;
    const entry = { file: scope.model.file, line, function: scope.name, shape, ...(shader && { shader }) };
    if (!excluded(entry)) result.get(entry.file).push(entry);
  }

  for (const model of models.values()) {
    for (const scope of model.blocks) {
      const properties = new Map();
      for (const stmt of scope.statements) {
        const prop = PROPERTY.exec(stmt.lhs || '');
        if (prop) {
          if (!properties.has(prop[1])) properties.set(prop[1], new Map());
          properties.get(prop[1]).set(prop[2], stmt);
        }
        for (const call of stmt.code.matchAll(/\b(\w+(?:\.material_override)?)\.set_shader_parameter\s*\(/g)) {
          const [key, value] = argsAt(stmt.code, call.index + call[0].length - 1);
          const uniform = stringValue(key, model);
          if (!uniform || !authored(value, stmt, 'texture')) continue;
          for (const material of trace(call[1], stmt, 'material')) if (material.shader) qualify(material, uniform);
        }
        for (const call of stmt.code.matchAll(/\b\w+\.picture\s*\(/g)) {
          const [, make] = argsAt(stmt.code, call.index + call[0].length - 1);
          pictures.push({ stmt, make, call: 'fx.picture' });
        }
        for (const call of stmt.code.matchAll(/\b\w+\.mat\s*\(/g)) {
          const inline = [...trace(stmt.code.slice(call.index), stmt, 'material')];
          if (inline.length) pictures.push({ stmt, call: 'fx.mat', materials: inline });
        }
        for (const call of stmt.code.matchAll(/\b(\w+)\.spray\s*\(/g)) {
          // sparks.gd's spray is the legacy procedural strip, not the pilot's baked motes.
          if (scriptFile(call[1], stmt) === FX + 'layers/sparks.gd') hit(stmt, `${call[1]}.spray`);
        }
        for (const call of stmt.code.matchAll(/\b\w+\.(ring|spark)\s*\(/g)) {
          // Refs #4225: track procedural fx.ring / fx.spark call sites explicitly against the baseline allowlist.
          hit(stmt, `fx.${call[1]}`);
        }
        for (const [, shape] of stmt.code.matchAll(CONSTRUCTOR)) constructors.push({ stmt, shape, properties });
        for (const call of stmt.code.matchAll(DRAW)) {
          const shape = call[1];
          if (shape === 'draw_mesh' || shape === 'draw_multimesh') {
            const [mesh, texture] = argsAt(stmt.code, call.index + call[0].length - 1);
            if (authored(mesh, stmt, 'mesh') || authored(texture, stmt, 'texture')) continue;
          }
          hit(stmt, shape);
        }
        if (/^(?:\w+\.)?draw_pass_?[1-4]$/.test(stmt.lhs) && stmt.rhs !== 'null') {
          constructors.push({ stmt, shape: `GPUParticles3D ${stmt.lhs.split('.').at(-1)}`, properties, mesh: stmt.rhs });
        }
        for (const call of stmt.code.matchAll(/\b(?:\w+\.)?set_draw_pass_mesh\s*\(/g)) {
          const [, mesh] = argsAt(stmt.code, call.index + call[0].length - 1);
          if (mesh && mesh !== 'null') constructors.push({ stmt, shape: 'GPUParticles3D set_draw_pass_mesh', properties, mesh });
        }
      }
      for (const [receiver, props] of properties) {
        const tex = props.get('albedo_texture') || props.get('texture');
        if (tex && authored(tex.rhs, tex, 'texture')) {
          for (const material of trace(tex.lhs.split('.')[0], tex, 'material')) qualify(material, 'albedo_texture');
        }
        const mesh = props.get('mesh');
        for (const key of ['material', 'material_override', 'material_overlay']) {
          const mat = props.get(key);
          if (mat && (mesh ? authored(mesh.rhs, mesh, 'mesh') : authored(receiver, mat, 'mesh'))) {
            for (const material of trace(mat.rhs, mat, 'material')) qualify(material);
          }
        }
      }
    }
  }
  const provenShaders = new Set(), texturedFactories = new Set();
  for (const [file, source] of sources) {
    if (isEffect(file) && /\.(?:tscn|tres)$/i.test(file)) {
      result.set(file, scanScene(file, source, shaders, provenShaders, shaderMeshProven, addShaderSampler).filter(entry => !excluded(entry)));
    }
  }
  for (const materials of proof.values()) for (const shader of materials.keys()) if (shader) provenShaders.add(shader);
  for (const picture of pictures) {
    picture.materials ||= [...trace(picture.make, picture.stmt, 'material')].map(m => ({ ...m, site: picture.stmt }));
    for (const material of picture.materials) {
      if (hasProof(material)) provenShaders.add(material.shader);
      if (material.texture) texturedFactories.add(material.stmt);
    }
  }
  for (const shader of [...shaders.values(), ...[...models.values()].flatMap(model => model.shaders)]) {
    if (provenShaders.has(shader)) {
      if (!shaderMeshProven.has(shader)) {
        const branchSamplers = new Set([...shader.samplers, ...(shaderProvenSamplers.get(shader) || [])]);
        for (const branch of untexturedBranches(shader.code, branchSamplers)) {
          hit(shader.stmt, 'shader branch ' + branch + ' (no texture sample)', shader.name);
        }
      }
      continue;
    }
    hit(shader.stmt, 'inline shader ' + shader.name, shader.name);
    for (const kind of shaderKinds(shader.code)) hit(shader.stmt, 'shader kind ' + kind, shader.name);
  }

  for (const { stmt, call, materials } of pictures) {
    const unproven = new Set();
    for (const material of materials) {
      // A picture helper supplies a code quad, not an authored mesh.
      if (material.shader && !hasProof(material, call === 'fx.picture' ? 1 : 3) &&
          !(call === 'fx.mat' && texturedFactories.has(stmt))) unproven.add(material.shader.name);
    }
    for (const name of unproven) hit(stmt, call + ' (' + name + ')');
  }

  for (const { stmt, shape, properties, mesh } of constructors) {
    const own = properties.get(stmt.lhs);
    const materialIsAuthored = entry => entry && [...trace(entry.rhs, entry, 'material')].some(m => hasProof(m));
    const ownMaterial = own?.get('material');
    const backed = [...properties.values()].some(props => {
      const slot = props.get('mesh');
      if (stmt.lhs && slot?.rhs === stmt.lhs && definition(stmt.lhs, slot) === stmt) {
        return materialIsAuthored(props.get('material_override')) || materialIsAuthored(props.get('material'));
      }
      return false;
    });
    const meshProperty = /^\w+\.(?:mesh|draw_pass_?[1-4])$/.test(stmt.lhs) ? stmt.rhs : mesh;
    const drawOwner = /^(\w+)\./.exec(stmt.lhs || stmt.code)?.[1];
    const owner = properties.get(drawOwner);
    if (hasProof({ stmt }) || (shape === 'ShaderMaterial' && materialIsAuthored(stmt)) ||
        backed || (ownMaterial && definition(stmt.lhs, ownMaterial) === stmt && materialIsAuthored(ownMaterial)) ||
        (owner?.get(stmt.lhs?.split('.').at(-1)) === stmt && materialIsAuthored(owner.get('material_override'))) ||
        (meshProperty && authored(meshProperty, stmt, 'mesh'))) continue;
    hit(stmt, shape);
  }
  for (const hits of result.values()) hits.sort((a, b) => a.line - b.line);
  return result;
}

function scanScene(file, source, shaders, provenShaders, shaderMeshProven, addShaderSampler) {
  const sections = [];
  let section;
  for (const [index, line] of source.split(/\r?\n/).entries()) {
    if (/^\s*;/.test(line)) continue;
    const header = /^\s*\[(gd_resource|ext_resource|sub_resource|node)\b(.*)\]/.exec(line);
    if (header) {
      const [, kind, attrs] = header;
      const get = key => new RegExp(`\\b${key}\\s*=\\s*"([^"]+)"`).exec(attrs)?.[1];
      section = { kind, type: get('type'), id: get('id'), uri: get('path'), line: index + 1, refs: [] };
      sections.push(section);
    } else if (section) {
      const prop = /^\s*([\w/]+)\s*=\s*(?!null\b)(.+)$/.exec(line);
      if (prop) section.refs.push({ key: prop[1], value: prop[2].trim(), line: index + 1 });
    }
  }
  const links = new Map(sections.filter(s => s.id).map(s =>
    [`${s.kind === 'ext_resource' ? 'ExtResource' : 'SubResource'}("${s.id}")`, s]));
  const isMesh = s => s?.kind === 'ext_resource' && (/\.glb$/i.test(s.uri || '') || /^(ArrayMesh|Mesh)$/.test(s.type));
  const carriesTexture = (s, visited = new Set()) => {
    if (!s || visited.has(s)) return false;
    if (s.kind === 'ext_resource') return !isGeneratedTexture(s.uri) && (isAuthoredTexture(s.uri) || /^(Texture2D|AtlasTexture)$/.test(s.type));
    return s.refs.some(ref => /(?:texture|atlas|shader_parameter\/)/.test(ref.key) &&
      carriesTexture(links.get(ref.value), new Set([...visited, s])));
  };
  const approved = new Set();
  for (const s of sections) {
    const mesh = links.get(s.refs.find(ref => ref.key === 'mesh')?.value);
    const mat = links.get(s.refs.find(ref => /^(material|material_override|surface_material_override\/\d+)$/.test(ref.key))?.value);
    if (mat && isMesh(mesh)) approved.add(mat);
    if (mesh && carriesTexture(mat)) approved.add(mesh);
  }
  for (const material of sections.filter(s => s.type === 'ShaderMaterial')) {
    const link = links.get(material.refs.find(ref => ref.key === 'shader')?.value);
    const shader = link?.uri?.startsWith('res://') && shaders.get('godot/' + link.uri.slice(6));
    if (!shader) continue;
    if (approved.has(material)) {
      provenShaders.add(shader);
      shaderMeshProven?.add(shader);
      continue;
    }
    let matched = false;
    for (const ref of material.refs) {
      if (ref.key.startsWith('shader_parameter/') &&
          shader.samplers.includes(ref.key.slice('shader_parameter/'.length)) &&
          carriesTexture(links.get(ref.value))) {
        matched = true;
        addShaderSampler?.(shader, ref.key.slice('shader_parameter/'.length));
      }
    }
    if (matched) provenShaders.add(shader);
  }
  const hits = [];
  const add = (line, shape) => hits.push({ file, line, function: '<top-level>', shape });
  for (const s of sections) {
    if (SCENE_SHAPE.test(s.type) && !approved.has(s) && !carriesTexture(s) &&
        !s.refs.some(ref => /material/.test(ref.key) && carriesTexture(links.get(ref.value)))) add(s.line, s.type);
    for (const ref of s.refs) {
      const mesh = links.get(ref.value);
      if (/^draw_pass_?[1-4]$/.test(ref.key) && ref.value !== 'null' && !isMesh(mesh) &&
          !approved.has(mesh) && !mesh?.refs.some(r => /material/.test(r.key) && carriesTexture(links.get(r.value)))) {
        add(ref.line, `GPUParticles3D ${ref.key}`);
      }
    }
  }
  return hits;
}

const scan = (file, source) => scanFiles(new Map([[file, source]])).get(file) || [];

function scanAudio(file, source) {
  const hits = [];
  const add = (line, scope, shape) => hits.push({ file, line, function: scope, shape, rule: '8.5a' });
  const synthTake = /^res:\/\/audio\/synth\/[^"]+\.(?:wav|ogg|mp3)$/i;
  if (file.endsWith('.json')) {
    const walk = (value, keys) => {
      if (!value || typeof value !== 'object') return;
      const scope = keys.join('/') || '<top-level>';
      for (const [key, entry] of Object.entries(value)) {
        if (/^(?:synth|synth_takes)$/i.test(key) && Array.isArray(entry)) {
          for (const take of entry) add(1, scope, 'synth take ' + JSON.stringify(take));
        } else if (key === 'syn' && entry) add(1, scope, 'synth layer');
        else walk(entry, [...keys, key]);
      }
    };
    walk(JSON.parse(source), []);
  } else if (file.endsWith('.gd')) {
    const model = parse(file, source);
    const buffer = /\b(?:AudioStreamGenerator(?:Playback)?|AudioStreamWAV|push_buffer|push_frame)\b/;
    const makesSamples = model.blocks.some(scope => scope.statements.some(stmt => buffer.test(stmt.code)));
    for (const scope of model.blocks) for (const stmt of scope.statements) {
      for (const [, index] of stmt.code.matchAll(/~(\d+)~/g)) {
        const value = model.strings[+index];
        if (synthTake.test(value)) add(stmt.line, scope.name, 'synth file ' + value);
      }
      for (const [, index] of stmt.code.matchAll(/~(\d+)~\s*:\s*\[\s*[^\]\s]/g)) {
        if (/^(?:synth|synth_takes)$/i.test(model.strings[+index])) add(stmt.line, scope.name, 'synth cue table');
      }
      for (const [call] of stmt.code.matchAll(/\b(?:AudioStreamGenerator(?:Playback)?|AudioStreamWAV)\s*\.\s*new\s*\(|\b(?:push_frame|push_buffer|createOscillator|createBuffer|oscillator|(?:make|generate|fill|shaped)_noise(?:_buffer)?)\s*\(/gi)) {
        add(stmt.line, scope.name, call.replace(/[\s(]/g, ''));
      }
      // Count oscillator and noise samples separately inside an existing generator.
      if (!makesSamples && !/(?:sample|noise|oscill|synth|wave|pcm)/i.test(scope.name + ' ' + stmt.lhs)) continue;
      for (const [, sample] of stmt.code.matchAll(/\b(sin|cos|randf(?:_range)?|randfn)\s*\(/g)) {
        add(stmt.line, scope.name, 'sample ' + sample);
      }
    }
  } else if (/\.(?:tres|tscn)$/.test(file)) {
    for (const [i, line] of source.split(/\r?\n/).entries()) {
      const type = /^\s*\[(?:gd_resource|sub_resource)\b.*?\btype="(AudioStreamGenerator|AudioStreamWAV)"/.exec(line)?.[1];
      if (type) add(i + 1, '<top-level>', type);
      const uri = /^\s*\[ext_resource\b.*?\bpath="([^"]+)"/.exec(line)?.[1];
      if (synthTake.test(uri)) add(i + 1, '<top-level>', 'synth file ' + uri);
    }
  } else {
    // Offline renderers are still code-made cues under 8.5a.
    let scope = '<top-level>';
    const code = file.endsWith('.js') ? shaderWithoutComments(source) : source;
    for (const [i, line] of code.split(/\r?\n/).entries()) {
      if (/^\s*#/.test(line)) continue;
      if (/^\S/.test(line)) scope = /^(?:def|function)\s+(\w+)\s*\(/.exec(line)?.[1] || '<top-level>';
      for (const [, call] of line.matchAll(/\b(OfflineAudioContext|createOscillator|createBuffer|_makeNoise|SFX\._render|shaped_noise|(?:np|Math)\.(?:sin|cos)|rng\.(?:normal|uniform))\s*\(/g)) {
        add(i + 1, scope, call);
      }
    }
  }
  return hits;
}

function filesToCheck(root, all, pin) {
  const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 });
  const paths = (...args) => git(...args, '-z', '--', ...SCOPES, ...RULES).split('\0').filter(Boolean);
  const untracked = paths('ls-files', '--others', '--exclude-standard');
  // A main push pins main to HEAD: check every file, since cancelled main runs can skip pushes (audit Dec 8, PR 3391).
  if (all || pinIsHead(root, pin)) return [...new Set([...paths('ls-files', '--cached'), ...untracked])].sort().filter(inScope);
  const base = pin || 'origin/main';
  let compare = base;
  if (!pin) {
    try { compare = git('merge-base', base, 'HEAD').trim(); }
    catch (error) {
      if (error.status !== 1 && error.status !== 128) throw error;
      return filesToCheck(root, true);
    }
  }
  // Deleted files count: a removed caller can leave a shader with no authored picture.
  return [...new Set([...paths('diff', '--name-only', '--no-renames', compare), ...untracked])].sort().filter(affectsTree);
}

function allowKey(entry) {
  return JSON.stringify([entry.file, entry.function ?? '<top-level>', entry.shader ?? null]);
}

function overBudget(hits, allow) {
  const remaining = new Map();
  for (const entry of allow) {
    const key = allowKey(entry);
    if (remaining.has(key) || !entry.shapes || !Object.keys(entry.shapes).length ||
        Object.values(entry.shapes).some(count => !Number.isSafeInteger(count) || count <= 0)) {
      throw new Error('Invalid authored FX allow entry: ' + key);
    }
    remaining.set(key, new Map(Object.entries(entry.shapes)));
  }
  return hits.filter(hit => {
    const counts = remaining.get(allowKey(hit));
    const count = counts?.get(hit.shape) || 0;
    if (!count) return true;
    counts.set(hit.shape, count - 1);
    return false;
  });
}

function main() {
  const args = process.argv.slice(2);
  if (args.length === 1 && args[0] === '--selftest') {
    const assert = require('node:assert/strict');
    const shader = 'shader_type spatial;\nrender_mode unshaded; // fog_disabled\nvoid fragment() { ALPHA = 0.5; }';
    const fog = code => scan('godot/fx/probe.gdshader', code).filter(h => h.rule === 'fog').length;
    assert.equal(fog(shader), 1);
    assert.equal(fog(shader.replace('unshaded', 'unshaded, fog_disabled')), 0);
    assert.equal(fog(shader.replace('unshaded', '%s')), 0);
    assert.equal(fog(shader.replace('spatial', 'canvas_item')), 0);
    assert.ok(scan(FX + 'probe.gd', 'const S := ("""' + shader + '""")').some(h => h.rule === 'fog'));
    const light = 'func spawn():\n\tl.omni_shadow_mode = OmniLight3D.SHADOW_CUBE # CUBE_GROUP';
    assert.equal(scan(BATTLE + 'probe.gd', light)[0]?.rule, 'cube');
    assert.deepEqual(scan(FX + 'probe.gd', light + '\n\tl.add_to_group(DIRECTOR.CUBE_GROUP)'), []);
    assert.deepEqual(scan(FX + 'probe.gd', light.replace(' = ', ' == ')), []);
    assert.deepEqual(scan('godot/ui/campaign/probe.gd', light), []);
    return console.log('PASS: authored FX fog and cube-shadow self-test');
  }
  if (args.length && (args.length !== 1 || args[0] !== '--all')) throw new Error('Usage: node authored_fx_lint.js [--all|--selftest]');
  const allowed = require('./authored_fx_allow.json');
  if (!args.includes('--all') && !filesToCheck(ROOT, false, process.env.CI_PLAN_MAIN).length) {
    console.log('PASS: authored_fx_lint (0 changed effects or audio source files)');
    return;
  }
  // One changed file can move a finding into an unchanged one: a caller that stops binding a bake fails the shader's
  // own file. PR 4344 passed that way and broke five main runs (issue 4361), so any change checks the whole tree.
  const sources = new Map();
  for (const file of filesToCheck(ROOT, true)) {
    try { sources.set(file, fs.readFileSync(path.join(ROOT, file), 'utf8')); }
    catch (error) { if (error.code === 'ENOENT') continue; throw error; }
  }
  const failures = overBudget([...scanFiles(sources).values()].flat(), allowed);
  for (const hit of failures) {
    const at = hit.file + ':' + hit.line + ' (' + hit.function + ')';
    if (hit.rule === 'fog' || hit.rule === 'cube') {
      console.error('Effects: ' + at + ' ' + hit.shape);
      continue;
    }
    console.error(hit.rule === '8.5a'
      ? '8.5a: ' + at + ' uses code-made audio (' + hit.shape + '); use a mastered sound file'
      : '6.9a: ' + at + ' draws ' + hit.shape + ' with no authored texture, flipbook or mesh; bake it in Blender');
  }
  if (failures.length) process.exitCode = 1;
  else console.log('PASS: authored_fx_lint (whole tree, ' + sources.size + ' effects or audio source files)');
}

if (require.main === module) {
  try { main(); } catch (error) { console.error(`FAIL: ${error.message}`); process.exitCode = 1; }
}
module.exports = { affectsTree, allowKey, filesToCheck, overBudget, scan, scanFiles };
