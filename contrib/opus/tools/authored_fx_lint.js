'use strict';

// RULEBOOK 6.9a (R492). This is a source check, not a renderer. Trace the
// layer's own material/mesh. An unrelated load is never evidence.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const ROOT = path.resolve(__dirname, '../../..');
const FX = 'godot/fx/';
const SOURCE = /\.(?:gd|tscn|tres)$/i;
const SHAPE = 'QuadMesh|SphereMesh|BoxMesh|CylinderMesh|ImmediateMesh|ShaderMaterial|StandardMaterial3D|CPUParticles3D';
const CONSTRUCTOR = new RegExp(`\\b(${SHAPE})\\s*\\.\\s*new\\s*\\(`, 'g');
const SCENE_SHAPE = new RegExp(`^(?:${SHAPE})$`);
const TOKENS = /"""[\s\S]*?"""|'''[\s\S]*?'''|"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|#[^\r\n]*/g;
const SHADER_TYPE = /^\s*shader_type\s+(spatial|canvas_item|particles)\s*;/;
const shaderWithoutComments = text => text.replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, '');
const IDENT = /^[a-z_]\w*$/i;
const PROPERTY = /^(\w+)\.(mesh|material|material_override|material_overlay|albedo_texture|texture|draw_pass_?[1-4])$/;
const isEffect = file => file.startsWith(FX) && !file.startsWith(FX + 'test/') && SOURCE.test(file);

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
      else if (/^make_\w*\.py$/.test(entry.name)) {
        const text = fs.readFileSync(path.join(ROOT, rel), 'utf8');
        for (const [, name] of text.matchAll(/\.save\(\s*\w+\s*\/\s*['"]([^'"]+\.(?:png|exr|webp))['"]/g)) {
          generatedCache.add(`res://${dir.slice('godot/'.length)}/${name}`.toLowerCase());
        }
      }
    }
  };
  walk('godot/fx');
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
      stmt.shader = { stmt, name: /^~\d+~/.test(stmt.rhs) ? stmt.lhs : '<inline>', samplers };
      model.shaders.push(stmt.shader);
    }
  }
  return model;
}

function sampledUniforms(code) {
  const sample = name => new RegExp(`\\b(?:texture\\w*|texelFetch\\w*)\\s*\\(\\s*${name}\\b`);
  const helpers = [];
  for (const fn of code.matchAll(/\b\w+\s+(\w+)\s*\(([^)]*\bsampler2D\b[^)]*)\)\s*\{/g)) {
    const start = fn.index + fn[0].length;
    let depth = 1, end = start;
    for (; end < code.length && depth; end++) {
      if (code[end] === '{') depth++;
      if (code[end] === '}') depth--;
    }
    const body = code.slice(start, end);
    fn[2].split(',').forEach((arg, index) => {
      const name = /\bsampler2D\s+(\w+)/.exec(arg)?.[1];
      if (name && sample(name).test(body)) helpers.push([fn[1], index]);
    });
  }
  return [...code.matchAll(/\buniform\s+sampler2D\s+(\w+)\b/g)].map(m => m[1]).filter(name =>
    sample(name).test(code) || helpers.some(([helper, index]) =>
      [...code.matchAll(new RegExp(`\\b${helper}\\s*\\(`, 'g'))].some(call =>
        argsAt(code, call.index + call[0].length - 1)[index] === name)));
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

function scanFiles(sources) {
  const models = new Map(), result = new Map();
  for (const [file, source] of sources) {
    if (!isEffect(file)) continue;
    result.set(file, []);
    if (/\.gd$/i.test(file)) models.set(file, parse(file, source));
    else result.set(file, scanScene(file, source));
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
    if (['load', 'preload', 'Image.load_from_file', 'ResourceLoader.load'].includes(name)) {
      for (const value of trace(args[0], stmt, 'path', env, budget - 1)) {
        if (kind === 'texture' && (isAuthoredTexture(value) || /(?:atlas|flipbook|bake)[^/]*\.tres$/i.test(value))) yield true;
        if (kind === 'mesh' && (/\.glb$/i.test(value) || /(?:kit|bake|mesh)[^/]*\.tres$/i.test(value))) yield true;
      }
      return;
    }
    if (kind === 'material' && /^\w+\.mat$/.test(name)) {
      for (const shader of trace(args[0], stmt, 'shader', env, budget - 1)) {
        yield { shader, stmt, site: stmt, texture: localTexture(shader, stmt, env, budget - 1) };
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
        if (code) {
          for (const shader of trace(code.rhs, code, 'shader', env, budget - 1)) {
            yield { shader, stmt, site: stmt, texture: localTexture(shader, stmt, env, budget - 1) };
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

  function localTexture(shader, creation, env, budget) {
    if (!shader.samplers.length || !IDENT.test(creation.lhs)) return false;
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
      if (uniforms.some(uniform => shader.samplers.includes(uniform)) &&
          !trace(value, stmt, 'texture', env, budget).next().done) return true;
      const match = /^(\w+)\[(\w+)\]$/.exec(value || '');
      if (match && key === match[2]) {
        const loop = stmt.scope.statements.findLast(s => s.line < stmt.line && s.code === `for ${key} in ${match[1]}:`);
        if (loop && [...trace(match[1], loop, 'map', env, budget)].some(candidate => shader.samplers.includes(candidate))) return true;
      }
    }
    return false;
  }

  const authored = (expr, stmt, kind) => !trace(expr, stmt, kind).next().done;
  const proof = new Map();
  const pictures = [];
  const constructors = [];

  function qualify(material, uniform) {
    if (uniform && material.shader && !material.shader.samplers.includes(uniform)) return;
    const key = material.site || material.stmt;
    if (!proof.has(key)) proof.set(key, new Map());
    const materials = proof.get(key);
    materials.set(material.shader, (materials.get(material.shader) || 0) | (uniform ? 1 : 2));
  }
  function hasProof(material, flag = 3) {
    return Boolean((material.texture ? 1 : 0) & flag ||
      (proof.get(material.site || material.stmt)?.get(material.shader) & flag));
  }
  function hit(stmt, shape, shader) {
    const { scope, line } = stmt;
    const hits = result.get(scope.model.file);
    if (!hits.some(h => h.line === line && h.shape === shape && h.function === scope.name)) {
      hits.push({ file: scope.model.file, line, function: scope.name, shape, ...(shader && { shader }) });
    }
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
        for (const [, shape] of stmt.code.matchAll(CONSTRUCTOR)) constructors.push({ stmt, shape, properties });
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
  for (const materials of proof.values()) for (const shader of materials.keys()) if (shader) provenShaders.add(shader);
  for (const picture of pictures) {
    picture.materials ||= [...trace(picture.make, picture.stmt, 'material')].map(m => ({ ...m, site: picture.stmt }));
    for (const material of picture.materials) {
      if (hasProof(material)) provenShaders.add(material.shader);
      if (material.texture) texturedFactories.add(material.stmt);
    }
  }
  for (const model of models.values()) {
    for (const shader of model.shaders) {
      if (!provenShaders.has(shader)) hit(shader.stmt, `inline shader ${shader.name}`, shader.name);
    }
  }

  for (const { stmt, call, materials } of pictures) {
    for (const material of materials) {
      // A picture helper supplies a code quad, not an authored mesh.
      if (material.shader && !hasProof(material, call === 'fx.picture' ? 1 : 3) &&
          !(call === 'fx.mat' && texturedFactories.has(stmt))) hit(stmt, `${call} (${material.shader.name})`);
    }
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

function scanScene(file, source) {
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

function allowKey(entry) {
  return JSON.stringify([entry.file, entry.function ?? '<top-level>', entry.shader ?? null]);
}

function main() {
  const args = process.argv.slice(2);
  if (args.length && (args.length !== 1 || args[0] !== '--all')) throw new Error('Usage: node authored_fx_lint.js [--all]');
  const allowed = new Set(require('./authored_fx_allow.json').map(allowKey));
  const files = new Set(filesToCheck(ROOT, args.includes('--all'), process.env.CI_PLAN_MAIN));
  if (!files.size) {
    console.log('PASS: authored_fx_lint (0 FX source files)');
    return;
  }
  // Even on a changed-file run, unchanged callers can prove that a shader uses
  // a bake, and unchanged shader definitions can explain a new picture call.
  const sources = new Map();
  for (const file of filesToCheck(ROOT, true)) {
    try { sources.set(file, fs.readFileSync(path.join(ROOT, file), 'utf8')); }
    catch (error) { if (error.code === 'ENOENT') continue; throw error; }
  }
  let failures = 0;
  for (const [file, hits] of scanFiles(sources)) {
    if (!files.has(file)) continue;
    for (const hit of hits) {
      if (allowed.has(allowKey(hit))) continue;
      console.error(`6.9a: ${file}:${hit.line} (${hit.function}) draws ${hit.shape} with no authored texture, flipbook or mesh; bake it in Blender (RULEBOOK 6.9a, R492)`);
      failures++;
    }
  }
  if (failures) process.exitCode = 1;
  else console.log(`PASS: authored_fx_lint (${files.size} FX source files)`);
}

if (require.main === module) {
  try { main(); } catch (error) { console.error(`FAIL: ${error.message}`); process.exitCode = 1; }
}
module.exports = { allowKey, filesToCheck, scan, scanFiles };
