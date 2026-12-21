'use strict';
// Issue 1204 (the G-6 exit-crash class): a script-level static that holds a texture, mesh, material, shader or font
// outlives the RenderingServer at quit and crashes the exit on Windows, so every such static is dropped before the game
// quits. This standing check holds that in place:
//   1. every script listed in godot/render/static_caches.gd exists and has a static func clear_static();
//   2. every script-level static that can hold a GPU resource is named inside its own script's clear_static(), and that
//      script is on the list;
//   3. the two quit paths (main.gd quit_clean, battle.gd _quit) clear through the one list, and the battle drops the
//      ship look cache when it leaves the tree.
// A static that only ever holds plain data (numbers, text, colours, ids, weak refs, CPU images) in a script that also
// touches GPU types says so on its line: `# not GPU: <why>`. Anything else in such a script counts as GPU-holding.
const fs = require('fs');
const path = require('path');
const ROOT = path.resolve(__dirname, '../../..');
const GODOT = path.join(ROOT, 'godot');

const fails = [];
const ok = (cond, msg) => { if (!cond) fails.push(msg); };

// Types that are, or own, a GPU resource.
const GPU_TYPE_SRC = 'Texture\\w*|ImageTexture\\w*|NoiseTexture\\w*|\\w*Mesh|MultiMesh|MeshInstance3D|\\w*Material\\w*|Shader|Font\\w*|Sky|Environment|StyleBox\\w*|PackedScene|\\w*Viewport|RID';
const GPU_TYPE = new RegExp('^(?:' + GPU_TYPE_SRC + ')$');
const GPU_CTOR_RE = new RegExp('\\b(?:' + GPU_TYPE_SRC + ')\\s*\\.\\s*(?:new|create_from_image|create_from_images|create)\\s*\\(');
const GPU_CAST_RE = new RegExp('\\bas\\s+(?:' + GPU_TYPE_SRC + ')\\b');
const GPU_ASSET_LOAD_RE = /\b(?:preload|load|ResourceLoader\.load)\s*\(\s*["'][^"']*\.(?:png|webp|exr|tres|res|tscn|scn|glb|gltf|gdshader|ttf|otf|woff2)["']/i;
const GPU_LOAD_HINT_RE = new RegExp('\\bResourceLoader\\.load\\s*\\([^)]*,\\s*["\'](?:' + GPU_TYPE_SRC + ')["\']');
const GPU_RID_CALL_RE = /\b(?:RenderingServer\.\w+_create|get_rid)\s*\(/;
// A script "touches GPU types" when its code names one of these (or loads a resource).
const GPU_TOKEN = /\b(Texture\w*|ImageTexture|NoiseTexture\w*|\w+Mesh\b|MultiMesh|MeshInstance3D|\w*Material\w*|Shader\b|ShaderMaterial|Font\w*|FontVariation|StyleBox\w*|PackedScene|\w*Viewport|Environment|SurfaceTool|load)\s*[.(\]:)=,]|\b(?:Mesh|RID)\b/;
// Plain declared types that can never hold a resource.
const PLAIN_TYPE = /^(int|float|bool|String|StringName|NodePath|Color|Vector\w+|Rect2\w*|Transform\w*|Basis|Quaternion|AABB|Plane|Packed\w+Array|Mutex|Semaphore|Callable|Signal|Image)$/;

function walk(dir, out) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) {
      if (e.name === 'addons' || e.name === 'test' || e.name === '.godot' || e.name === 'gen') continue;
      walk(p, out);
    } else if (e.name.endsWith('.gd')) out.push(p);
  }
  return out;
}

const res = p => 'res://' + path.relative(GODOT, p).replace(/\\/g, '/');
const stripComment = l => {
  // drop a trailing # comment outside strings (good enough for declarations)
  let q = null;
  for (let i = 0; i < l.length; i++) {
    const c = l[i];
    if (q) { if (c === '\\') i++; else if (c === q) q = null; }
    else if (c === '"' || c === "'") q = c;
    else if (c === '#') return l.slice(0, i);
  }
  return l;
};

const stripStrings = l => {
  let out = '', q = null;
  for (let i = 0; i < l.length; i++) {
    const c = l[i];
    if (q) {
      if (c === '\\') i++;
      else if (c === q) { q = null; out += '""'; }
    } else if (c === '"' || c === "'") {
      q = c;
    } else {
      out += c;
    }
  }
  return out;
};

// Map top-level static function names to their comment-stripped indented body lines.
function parseStaticFuncs(lines) {
  const funcs = new Map();
  for (let i = 0; i < lines.length; i++) {
    const m = /^static func (\w+)\s*\(/.exec(lines[i]);
    if (!m) continue;
    const body = [];
    for (let j = i + 1; j < lines.length; j++) {
      if (lines[j].trim() === '' || /^\s/.test(lines[j])) body.push(stripComment(lines[j]));
      else break;
    }
    funcs.set(m[1], body);
  }
  return funcs;
}

function lineIndent(raw) {
  let n = 0;
  for (let i = 0; i < raw.length; i++) {
    if (raw[i] === '\t') n += 4;
    else if (raw[i] === ' ') n += 1;
    else break;
  }
  return n;
}

// Return the set of static collection names directly measured by a count helper function
// (e.g. `return _a.size() + _b.size()`, `return _a.is_empty()`, or summing over `for e in _a:`).
function countHelperCollections(fnBody) {
  const colls = new Set();
  const joined = fnBody.map(stripStrings).join('\n');
  if (!/\breturn\b/.test(joined)) return colls;
  for (const raw of fnBody) {
    const t = stripStrings(raw).trim();
    if (!t) continue;
    for (const m of t.matchAll(/\b(\w+)\s*\.\s*(?:size|is_empty)\s*\(\s*\)/g)) colls.add(m[1]);
    const fm = /^for\s+\w+(?:\s*:\s*\w+)?\s+in\s+(\w+)(?:\s*\.\s*(?:duplicate|keys)\s*\(\s*\))?\s*:/.exec(t);
    if (fm) colls.add(fm[1]);
  }
  return colls;
}

function stripOuterParens(expr) {
  let s = expr.trim();
  while (s.startsWith('(') && s.endsWith(')')) {
    let depth = 0, wraps = true;
    for (let i = 0; i < s.length; i++) {
      if (s[i] === '(') depth++;
      else if (s[i] === ')') {
        depth--;
        if (depth === 0 && i < s.length - 1) { wraps = false; break; }
      }
    }
    if (!wraps || depth !== 0) break;
    s = s.slice(1, -1).trim();
  }
  return s;
}

// Split a condition on top-level `and` / `&&`. Returns null if any `or` / `||` or ternary `if` / `else` appears.
function splitTopAndConjuncts(cond) {
  const s = stripOuterParens(cond);
  if (/\b(?:or|if|else)\b|\|\|/.test(s)) return null;
  const parts = [];
  let depth = 0, start = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if ('([{'.includes(c)) { depth++; continue; }
    if (')]}'.includes(c)) { depth--; continue; }
    if (depth !== 0) continue;
    if (c === '&' && s[i + 1] === '&') {
      parts.push(s.slice(start, i).trim());
      start = i + 2;
      i++;
    } else if (c === 'a' && s.slice(i, i + 3) === 'and' &&
        (i === 0 || !/\w/.test(s[i - 1])) &&
        (i + 3 >= s.length || !/\w/.test(s[i + 3]))) {
      parts.push(s.slice(start, i).trim());
      start = i + 3;
      i += 2;
    }
  }
  parts.push(s.slice(start).trim());
  return parts.filter(Boolean);
}

// Extract the set of collections proven empty by a single `if <cond>:` break guard.
function guardExhaustedCollections(cond, localCallSources, funcs) {
  const colls = new Set();
  const conjuncts = splitTopAndConjuncts(cond);
  if (!conjuncts) return colls;
  for (const rawPart of conjuncts) {
    const part = stripOuterParens(rawPart);
    let m;
    if ((m = /^(\w+)\s*\.\s*is_empty\s*\(\s*\)(?:\s*==\s*true)?$/.exec(part))) {
      colls.add(m[1]);
    } else if ((m = /^(\w+)\s*\.\s*size\s*\(\s*\)\s*(?:==|<=)\s*0$/.exec(part)) ||
               (m = /^0\s*(?:==|>=)\s*(\w+)\s*\.\s*size\s*\(\s*\)$/.exec(part))) {
      colls.add(m[1]);
    } else if ((m = /^(\w+)\s*\([^()]*\)\s*(?:==|<=)\s*0$/.exec(part)) ||
               (m = /^0\s*(?:==|>=)\s*(\w+)\s*\([^()]*\)$/.exec(part))) {
      if (funcs.has(m[1])) {
        for (const c of countHelperCollections(funcs.get(m[1]))) colls.add(c);
      }
    } else if ((m = /^(\w+)\s*(?:==|<=)\s*0$/.exec(part)) ||
               (m = /^0\s*(?:==|>=)\s*(\w+)$/.exec(part))) {
      const srcFn = localCallSources.get(m[1]);
      if (srcFn && funcs.has(srcFn)) {
        for (const c of countHelperCollections(funcs.get(srcFn))) colls.add(c);
      }
    }
  }
  return colls;
}

// Find helpers called inside a polling drain loop and map each helper to the specific collections
// proven exhausted by that loop's exit condition:
//   - `while not <coll>.is_empty():` / `while <coll>.size() > 0:` (with no `break` or `return`)
//   - `while true:` whose ONLY `break`(s) (and zero `return`s) are guarded by verified exhaustion of `<coll>`
//     (e.g. `<coll>.is_empty()`, `<coll>.size() == 0`, or a count helper directly measuring `<coll>`).
function drainWhileCalls(body, funcs) {
  const helperTargets = new Map();
  const addTargets = (fnName, colls) => {
    if (!colls.size) return;
    if (!helperTargets.has(fnName)) helperTargets.set(fnName, new Set());
    const set = helperTargets.get(fnName);
    for (const c of colls) set.add(c);
  };
  for (let i = 0; i < body.length; i++) {
    const clean = stripStrings(body[i]);
    const header = clean.trim();
    const isWhileTrue = header === 'while true:';
    const directWhile = /^while\s+(?:(?:not\s+|!)(\w+)\s*\.\s*is_empty\s*\(\s*\)|(\w+)\s*\.\s*size\s*\(\s*\)\s*>\s*0)\s*:$/.exec(header);
    if (!isWhileTrue && !directWhile) continue;
    const whileIndent = lineIndent(clean);
    const block = [];
    for (let j = i + 1; j < body.length; j++) {
      const c = stripStrings(body[j]);
      if (!c.trim()) continue;
      if (lineIndent(c) <= whileIndent) break;
      block.push({ indent: lineIndent(c), text: c.trim() });
    }
    if (!block.length) continue;
    // Any `return` inside the drain loop can exit before collection exhaustion.
    if (block.some(r => /\breturn\b/.test(r.text))) continue;
    let provenColls = null;
    if (directWhile) {
      if (block.some(r => /\bbreak\b/.test(r.text))) continue;
      provenColls = new Set([directWhile[1] || directWhile[2]]);
    } else {
      const localCallSources = new Map();
      const breakGuards = [];
      let unsafeBreak = false;
      for (let idx = 0; idx < block.length; idx++) {
        const row = block[idx];
        const assignCall = /^(?:var\s+)?(\w+)\s*(?::\s*\w+)?\s*:?=\s*(\w+)\s*\(/.exec(row.text);
        if (assignCall && funcs.has(assignCall[2])) localCallSources.set(assignCall[1], assignCall[2]);
        if (!/\bbreak\b/.test(row.text)) continue;
        let cond = null;
        const inlineIf = /^if\s+(.+?)\s*:\s*break\b/.exec(row.text);
        if (inlineIf) {
          cond = inlineIf[1];
        } else {
          for (let k = idx - 1; k >= 0; k--) {
            if (block[k].indent < row.indent) {
              const headerIf = /^if\s+(.+?)\s*:$/.exec(block[k].text);
              if (headerIf) cond = headerIf[1];
              break;
            }
          }
        }
        const colls = cond ? guardExhaustedCollections(cond, localCallSources, funcs) : new Set();
        if (!colls.size) { unsafeBreak = true; break; }
        breakGuards.push(colls);
      }
      if (unsafeBreak || !breakGuards.length) continue;
      // Intersect across all breaks in the while true loop: every exit path must prove the collection empty.
      provenColls = new Set([...breakGuards[0]].filter(c => breakGuards.every(s => s.has(c))));
    }
    if (!provenColls || !provenColls.size) continue;
    for (const row of block) {
      for (const m of row.text.matchAll(/(?:^|[^.\w])(\w+)\s*\(/g)) {
        if (funcs.has(m[1])) addTargets(m[1], provenColls);
      }
    }
  }
  return helperTargets;
}

// Collect lines from clear_static() and any same-script static helpers it calls (BFS, bounded depth).
function collectClearInfo(lines) {
  const funcs = parseStaticFuncs(lines);
  if (!funcs.has('clear_static')) return null;
  const allLines = [];
  const groups = [];
  const visited = new Set(['clear_static']);
  const queue = [['clear_static', 0, new Set()]];
  while (queue.length) {
    const [fnName, depth, drainTargets] = queue.shift();
    const body = funcs.get(fnName);
    groups.push({ lines: body, drainTargets });
    const whileHelpers = drainWhileCalls(body, funcs);
    for (const l of body) {
      allLines.push(l);
      if (depth >= 3) continue;
      const clean = stripStrings(l);
      for (const m of clean.matchAll(/(?:^|[^.\w])(\w+)\s*\(/g)) {
        if (funcs.has(m[1]) && !visited.has(m[1])) {
          visited.add(m[1]);
          const nextTargets = new Set(drainTargets);
          const extra = whileHelpers.get(m[1]);
          if (extra) for (const c of extra) nextTargets.add(c);
          queue.push([m[1], depth + 1, nextTargets]);
        }
      }
    }
  }
  return { lines: allLines, groups };
}

function isDirectEraseStmt(stmt, coll, iterVar) {
  const trimmed = stmt.trim();
  if (/^(?:if|elif|else|match|while|for)\b/.test(trimmed)) return false;
  return new RegExp('^' + coll + '\\s*\\.\\s*erase\\s*\\(\\s*' + iterVar + '\\s*\\)$').test(trimmed);
}

// Recognize complete draining loops over `targetName` (or any collection when targetName is null):
// - Must iterate `.keys()` or `.duplicate()` (never bare mutating `for e in coll:`).
// - Supports both inline (`for k in c.keys(): c.erase(k)`) and indented bodies.
// - Rejects `break`/`return` anywhere in the loop body.
// - Outside a polling drain helper whose caller proves exhaustion of `coll`, rejects `continue`
//   and requires an unguarded direct `coll.erase(iterVar)` at the loop's direct body indentation.
function hasCompleteDrainLoop(targetName, clearInfo) {
  const collPat = targetName ? '(' + targetName + ')' : '(\\w+)';
  const loopRe = new RegExp('^for\\s+(\\w+)(?:\\s*:\\s*\\w+)?\\s+in\\s+' + collPat + '\\s*\\.\\s*(?:duplicate|keys)\\s*\\(\\s*\\)\\s*:(.*)$');
  for (const { lines, drainTargets } of clearInfo.groups) {
    for (let i = 0; i < lines.length; i++) {
      const clean = stripStrings(lines[i]);
      const trimmed = clean.trim();
      if (!trimmed) continue;
      const lm = loopRe.exec(trimmed);
      if (!lm) continue;
      const [, iterVar, coll, inlineRest] = lm;
      const inline = inlineRest.trim();
      if (inline) {
        const stmts = splitInlineStatements(inline);
        if (stmts.some(s => /\b(?:break|return|continue)\b/.test(s))) continue;
        if (stmts.some(s => isDirectEraseStmt(s, coll, iterVar))) return true;
        continue;
      }
      const loopIndent = lineIndent(clean);
      const bodyRows = [];
      for (let j = i + 1; j < lines.length; j++) {
        const bc = stripStrings(lines[j]);
        const bt = bc.trim();
        if (!bt) continue;
        const ind = lineIndent(bc);
        if (ind <= loopIndent) break;
        bodyRows.push({ indent: ind, text: bt });
      }
      if (!bodyRows.length) continue;
      if (bodyRows.some(r => /\b(?:break|return)\b/.test(r.text))) continue;
      if (drainTargets.has(coll)) {
        const anyErase = new RegExp('\\b' + coll + '\\s*\\.\\s*erase\\s*\\(\\s*' + iterVar + '\\s*\\)');
        if (bodyRows.some(r => anyErase.test(r.text))) return true;
        continue;
      }
      if (bodyRows.some(r => /\bcontinue\b/.test(r.text))) continue;
      const bodyIndent = bodyRows[0].indent;
      const hasDirectErase = bodyRows.some(r =>
        r.indent === bodyIndent &&
        splitInlineStatements(r.text).some(s => isDirectEraseStmt(s, coll, iterVar))
      );
      if (hasDirectErase) return true;
    }
  }
  return false;
}

function varClearedIn(name, clearInfo) {
  const methodClear = new RegExp('\\b' + name + '\\s*\\.\\s*(?:clear|free|queue_free|clear_static)\\s*\\(');
  const resetAssign = new RegExp('(?:^|:\\s*)' + name + '\\s*=(?!=)\\s*(?:null\\b|\\{\\}|\\[\\]|Array\\(\\)|Dictionary\\(\\)|Callable\\(\\)|""|\'\'|Vector\\d+\\.ZERO\\b|false\\b|0\\b)');
  if (clearInfo.lines.some(raw => {
    const line = stripStrings(raw).trim();
    if (!line) return false;
    return methodClear.test(line) || resetAssign.test(line);
  })) return true;
  return hasCompleteDrainLoop(name, clearInfo);
}

function clearBodyDoesWork(clearInfo) {
  if (!clearInfo) return false;
  if (clearInfo.lines.some(raw => {
    const line = stripStrings(raw).trim();
    if (!line || line === 'pass') return false;
    return /\.\s*(?:clear|free|queue_free|clear_static|disconnect)\s*\(/.test(line) ||
      /(?:^|:\s*)\w+\s*=(?!=)\s*(?:null\b|\{\}|\[\]|Array\(\)|Dictionary\(\)|Callable\(\)|""|''|Vector\d+\.ZERO\b|false\b|0\b)/.test(line);
  })) return true;
  return hasCompleteDrainLoop(null, clearInfo);
}

function rhsStoresGpu(rhs, localGpuVars) {
  const trimmed = rhs.trim();
  if (!trimmed) return false;
  const noStr = stripStrings(trimmed);
  if (/^\s*weakref\s*\(/.test(noStr)) return false;
  if (GPU_CTOR_RE.test(noStr) || GPU_CAST_RE.test(noStr) || GPU_RID_CALL_RE.test(noStr)) return true;
  if (GPU_ASSET_LOAD_RE.test(trimmed) || GPU_LOAD_HINT_RE.test(trimmed)) return true;
  if (localGpuVars && localGpuVars.size) {
    // Strip function call arguments (such as weakref(tex) or measure_grain(tex)) so only direct
    // value storage (bare identifier, array/dict literal entry, or ternary branch) counts.
    let direct = noStr;
    for (let pass = 0; pass < 6; pass++) {
      const next = direct.replace(/\b\w+\s*\([^()]*\)/g, '');
      if (next === direct) break;
      direct = next;
    }
    for (const v of localGpuVars) {
      // Match direct value storage (not property/method reads like tex.get_size() or tex.resource_path).
      if (new RegExp('(?:^|[^.\\w])' + v + '\\b(?!\\s*\\.)').test(direct)) return true;
    }
  }
  return false;
}

function splitInlineStatements(text) {
  const out = [];
  let q = null, depth = 0, start = 0;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (q) { if (c === '\\') i++; else if (c === q) q = null; continue; }
    if (c === '"' || c === "'") { q = c; continue; }
    if ('([{'.includes(c)) depth++;
    else if (')]}'.includes(c)) depth--;
    else if (depth === 0 && c === ';') {
      const part = text.slice(start, i).trim();
      if (part) out.push(part);
      start = i + 1;
    }
  }
  const tail = text.slice(start).trim();
  if (tail) out.push(tail);
  return out;
}

function inlineFuncBody(raw) {
  const open = raw.indexOf('(');
  if (open < 0) return '';
  let q = null, depth = 0, close = -1;
  for (let i = open; i < raw.length; i++) {
    const c = raw[i];
    if (q) { if (c === '\\') i++; else if (c === q) q = null; continue; }
    if (c === '"' || c === "'") { q = c; continue; }
    if (c === '(') depth++;
    else if (c === ')') {
      depth--;
      if (depth === 0) { close = i; break; }
    }
  }
  if (close < 0) return '';
  const colon = raw.indexOf(':', close + 1);
  return colon < 0 ? '' : raw.slice(colon + 1).trim();
}

// Find any RHS assignment/append to a "# not GPU:" static var that stores a GPU-owned resource.
function findNotGpuGpuWrite(lines, declLineIdx, name, init) {
  if (rhsStoresGpu(init, null)) return { line: declLineIdx + 1, code: init };
  const assignRe = new RegExp('(?:^|[^.\\w])' + name + '(?:\\[[^\\]]*\\])?\\s*=(?!=)\\s*(.+)$');
  const appendRe = new RegExp('(?:^|[^.\\w])' + name + '\\s*\\.\\s*(?:append|push_back|push_front|set)\\s*\\((.+)\\)\\s*$');
  const insertRe = new RegExp('(?:^|[^.\\w])' + name + '\\s*\\.\\s*insert\\s*\\([^,]+,\\s*(.+)\\)\\s*$');
  const localGpuVars = new Set();
  const checkStmt = (stmt, lineNo) => {
    const trimmed = stmt.trim();
    if (!trimmed) return null;
    const varDecl = /^var\s+(\w+)\s*(?::\s*([\w]+(?:\[[\w\s,]*\])?))?\s*(?::?=\s*(.*))?$/.exec(trimmed);
    if (varDecl) {
      const [, vName, vType, vInit] = varDecl;
      const vBase = vType ? vType.replace(/\[.*$/, '') : '';
      const vInner = vType && vType.includes('[') ? vType.slice(vType.indexOf('[') + 1, -1).split(',').map(t => t.trim()) : [];
      if ((vType && (GPU_TYPE.test(vBase) || vInner.some(t => GPU_TYPE.test(t)))) || (vInit && rhsStoresGpu(vInit, localGpuVars))) {
        localGpuVars.add(vName);
      }
      return null;
    }
    const am = assignRe.exec(trimmed) || appendRe.exec(trimmed) || insertRe.exec(trimmed);
    if (am && rhsStoresGpu(am[1], localGpuVars)) {
      return { line: lineNo, code: trimmed };
    }
    return null;
  };
  for (let i = 0; i < lines.length; i++) {
    const raw = stripComment(lines[i]);
    if (/^\s*(?:static\s+)?func\s+\w+\s*\(/.test(raw)) {
      localGpuVars.clear();
      // Track typed GPU parameters in this function.
      const paren = /\(([^)]*)\)/.exec(raw);
      if (paren) {
        for (const param of paren[1].split(',')) {
          const pm = /^\s*(\w+)\s*:\s*([\w]+)/.exec(param);
          if (pm && GPU_TYPE.test(pm[2])) localGpuVars.add(pm[1]);
        }
      }
      const inline = inlineFuncBody(raw);
      if (inline) {
        for (const stmt of splitInlineStatements(inline)) {
          const hit = checkStmt(stmt, i + 1);
          if (hit) return hit;
        }
      }
      continue;
    }
    if (i === declLineIdx) continue;
    for (const stmt of splitInlineStatements(raw)) {
      const hit = checkStmt(stmt, i + 1);
      if (hit) return hit;
    }
  }
  return null;
}

function checkScriptSource(rel, resPath, src, listed) {
  const scriptFails = [];
  let scriptHolders = 0, scriptTagged = 0;
  const lines = src.split(/\r?\n/);
  const code = lines.map(stripComment).join('\n');
  const touchesGpu = GPU_TOKEN.test(code);
  const clearInfo = collectClearInfo(lines);
  for (let n = 0; n < lines.length; n++) {
    const line = lines[n];
    // any indentation (inner classes), typed collections like Dictionary[String, Texture2D], a trailing setter colon
    const m = /^\s*static var (\w+)\s*(?::\s*([\w]+(?:\[[\w\s,]*\])?))?\s*(?::?=\s*(.*?))?\s*:?$/.exec(stripComment(line).trimEnd());
    if (!m) continue;
    const [, name, type, initRaw] = m;
    const init = (initRaw || '').trim();
    const baseType = type ? type.replace(/\[.*$/, '') : '';
    const inner = type && type.includes('[') ? type.slice(type.indexOf('[') + 1, -1).split(',').map(t => t.trim()) : [];
    const typedGpu = Boolean(type && (GPU_TYPE.test(baseType) || inner.some(t => GPU_TYPE.test(t))));
    let gpu = false;
    if (typedGpu) gpu = true;
    // a static built or loaded where it is declared holds whatever it made (ShaderMaterial.new(), preload, load)
    else if (/\.new\(|\bpreload\(|\bload\(/.test(init) && !(type && PLAIN_TYPE.test(baseType)) && !PLAIN_TYPE.test((/^(\w+)\.new\(/.exec(init) || [])[1] || '')) gpu = true;
    else if (type && PLAIN_TYPE.test(baseType)) gpu = false;
    else {
      // untyped, Variant, Dictionary, Array or another object type: a holder when it starts empty and its script
      // touches GPU types (a filled literal is constant data)
      const empty = init === '' || /^(\{|\[\]?|null|Array\(\)|Dictionary\(\))$/.test(init) || init === '{}';
      gpu = empty && touchesGpu;
    }
    const where = rel + ':' + (n + 1) + ' ' + name;
    if (/#\s*not GPU:\s*\S/.test(line)) {
      if (typedGpu) {
        scriptFails.push(where + ' is typed as a GPU resource but tagged "not GPU"');
      } else {
        const badWrite = findNotGpuGpuWrite(lines, n, name, init);
        if (badWrite) {
          scriptFails.push(where + ' stores a GPU resource at line ' + badWrite.line + ' but is tagged "not GPU": ' + badWrite.code);
        }
      }
      if (gpu) scriptTagged++;
      continue;
    }
    if (!gpu) continue;
    scriptHolders++;
    if (clearInfo === null) { scriptFails.push(where + ': its script has no static func clear_static()'); continue; }
    if (!varClearedIn(name, clearInfo)) {
      scriptFails.push(where + ': not cleared or reset in its script\'s clear_static()');
    }
    if (!listed.has(resPath)) {
      scriptFails.push(where + ': ' + resPath + ' is not on the list in godot/render/static_caches.gd');
    }
  }
  return { fails: scriptFails, holders: scriptHolders, tagged: scriptTagged };
}

function runSelfTest() {
  const selfFails = [];
  const listed = new Set(['res://test_fixture.gd']);
  const expectFail = (label, src, pattern) => {
    const { fails: got } = checkScriptSource('test_fixture.gd', 'res://test_fixture.gd', src, listed);
    const matched = pattern ? got.some(msg => pattern.test(msg)) : got.length > 0;
    if (!matched) selfFails.push('self-test "' + label + '" did not fail as expected (got: ' + JSON.stringify(got) + ')');
  };
  const expectPass = (label, src) => {
    const { fails: got } = checkScriptSource('test_fixture.gd', 'res://test_fixture.gd', src, listed);
    if (got.length) selfFails.push('self-test "' + label + '" unexpectedly failed: ' + got.join('; '));
  };

  // Negative fixtures: # not GPU: hiding GPU types or RHS GPU assignments (Refs #4225).
  expectFail('not GPU on typed Texture2D', 'static var _t: Texture2D = null # not GPU: lie\n', /typed as a GPU resource/);
  expectFail('not GPU on typed Dictionary of Texture2D', 'static var _d: Dictionary[String, Texture2D] = {} # not GPU: lie\n', /typed as a GPU resource/);
  expectFail('not GPU on typed StyleBoxFlat', 'static var _b: StyleBoxFlat = null # not GPU: lie\n', /typed as a GPU resource/);
  expectFail('not GPU on typed RID', 'static var _r: RID # not GPU: lie\n', /typed as a GPU resource/);
  expectFail('not GPU on typed PackedScene', 'static var _s: PackedScene = null # not GPU: lie\n', /typed as a GPU resource/);
  expectFail('not GPU on typed SubViewport', 'static var _v: SubViewport = null # not GPU: lie\n', /typed as a GPU resource/);
  expectFail('not GPU on typed MeshInstance3D', 'static var _m: MeshInstance3D = null # not GPU: lie\n', /typed as a GPU resource/);
  expectFail('not GPU on ShaderMaterial.new() initializer', 'static var _m := ShaderMaterial.new() # not GPU: lie\n', /stores a GPU resource/);
  expectFail('not GPU with ImageTexture.create_from_image RHS (target_card class)',
    'static var _trait_cache := {} # not GPU: trait icons\nfunc load_icon(k, img):\n\t_trait_cache[k] = ImageTexture.create_from_image(img)\n',
    /stores a GPU resource/);
  expectFail('not GPU with local Texture2D var assigned into dict',
    'static var _cache := {} # not GPU: icons\nfunc put(k):\n\tvar tex: Texture2D = load("res://icon.png")\n\t_cache[k] = tex\n',
    /stores a GPU resource/);
  expectFail('not GPU with preload png assigned on RHS',
    'static var _cache := {} # not GPU: icons\nfunc put(k):\n\t_cache[k] = preload("res://ui/icon.png")\n',
    /stores a GPU resource/);
  expectFail('not GPU with StyleBoxFlat.new() appended to array',
    'static var _boxes := [] # not GPU: boxes\nfunc add():\n\t_boxes.append(StyleBoxFlat.new())\n',
    /stores a GPU resource/);
  expectFail('not GPU storing Texture2D inside dictionary literal',
    'static var _cache := {} # not GPU: icons\nfunc put(k, tex: Texture2D):\n\t_cache[k] = {"tex": tex}\n',
    /stores a GPU resource/);
  expectFail('not GPU storing RenderingServer RID',
    'static var _rids := {} # not GPU: handles\nfunc put(k, img):\n\t_rids[k] = RenderingServer.texture_2d_create(img)\n',
    /stores a GPU resource/);
  expectFail('not GPU storing FontFile.new()',
    'static var _fonts := {} # not GPU: fonts\nfunc put(k):\n\t_fonts[k] = FontFile.new()\n',
    /stores a GPU resource/);
  expectFail('not GPU storing Environment.new()',
    'static var _envs := {} # not GPU: envs\nfunc put(k):\n\t_envs[k] = Environment.new()\n',
    /stores a GPU resource/);
  expectFail('not GPU storing ArrayMesh.new()',
    'static var _meshes := {} # not GPU: meshes\nfunc put(k):\n\t_meshes[k] = ArrayMesh.new()\n',
    /stores a GPU resource/);
  expectFail('not GPU with inline single-line func assigning ImageTexture.create_from_image',
    'static var _c = null # not GPU: lie\nfunc f(img): _c = ImageTexture.create_from_image(img)\n',
    /stores a GPU resource/);
  expectFail('not GPU with inline single-line func assigning RenderingServer.texture_2d_create',
    'static var _c = null # not GPU: lie\nfunc f(img): _c = RenderingServer.texture_2d_create(img)\n',
    /stores a GPU resource/);
  expectFail('not GPU with inline single-line func storing typed Texture2D param',
    'static var _c := {} # not GPU: lie\nfunc f(tex: Texture2D) -> void: _c["k"] = tex\n',
    /stores a GPU resource/);

  // Negative fixtures: fake clear_static() that only mentions the symbol without clearing it (Refs #4225).
  expectFail('clear_static mentions var only in comment',
    'static var _tex: Texture2D = null\nstatic func clear_static() -> void:\n\t# _tex = null\n\tpass\n',
    /not cleared or reset/);
  expectFail('clear_static mentions var only in string literal',
    'static var _tex: Texture2D = null\nstatic func clear_static() -> void:\n\tprint("_tex.clear()")\n',
    /not cleared or reset/);
  expectFail('clear_static reads var without clearing',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func clear_static() -> void:\n\tif _cache.size() > 0:\n\t\tpass\n',
    /not cleared or reset/);
  expectFail('clear_static assigns var to itself (no-op)',
    'static var _tex: Texture2D = null\nstatic func clear_static() -> void:\n\t_tex = _tex\n',
    /not cleared or reset/);
  expectFail('clear_static single-key erase does not satisfy full reset',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func clear_static() -> void:\n\t_cache.erase("never")\n',
    /not cleared or reset/);
  expectFail('clear_static drain loop with premature break fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func clear_static() -> void:\n\tfor k in _cache.keys():\n\t\t_cache.erase(k)\n\t\tbreak\n',
    /not cleared or reset/);
  expectFail('clear_static drain loop with premature return fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func clear_static() -> void:\n\tfor k in _cache.keys():\n\t\t_cache.erase(k)\n\t\treturn\n',
    /not cleared or reset/);
  expectFail('clear_static inline drain loop with break fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func clear_static() -> void:\n\tfor k in _cache.keys(): _cache.erase(k); break\n',
    /not cleared or reset/);
  expectFail('clear_static drain loop with conditional nested erase fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func clear_static() -> void:\n\tfor k in _cache.keys():\n\t\tif k != "keep":\n\t\t\t_cache.erase(k)\n',
    /not cleared or reset/);
  expectFail('clear_static drain loop with inline conditional erase fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func clear_static() -> void:\n\tfor k in _cache.keys():\n\t\tif k != "keep": _cache.erase(k)\n',
    /not cleared or reset/);
  expectFail('clear_static bare mutating drain loop without keys() or duplicate() fails',
    'static var _cache: Array = []\nfunc make():\n\t_cache.append(ShaderMaterial.new())\nstatic func clear_static() -> void:\n\tfor e in _cache:\n\t\t_cache.erase(e)\n',
    /not cleared or reset/);
  expectFail('clear_static while-true retry counter break does not prove collection exhaustion',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func _reap() -> void:\n\tfor k in _cache.keys():\n\t\tif k == "x":\n\t\t\t_cache.erase(k)\nstatic func clear_static() -> void:\n\tvar retries := 3\n\twhile true:\n\t\t_reap()\n\t\tretries -= 1\n\t\tif retries == 0:\n\t\t\tbreak\n',
    /not cleared or reset/);
  expectFail('clear_static while-true with secondary retry break alongside is_empty fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func _reap() -> void:\n\tfor k in _cache.keys():\n\t\tif k == "x":\n\t\t\t_cache.erase(k)\nstatic func clear_static() -> void:\n\tvar retries := 3\n\twhile true:\n\t\t_reap()\n\t\tif _cache.is_empty():\n\t\t\tbreak\n\t\tretries -= 1\n\t\tif retries == 0:\n\t\t\tbreak\n',
    /not cleared or reset/);
  expectFail('clear_static while-true checking unrelated collection is_empty fails',
    'static var _cache: Dictionary = {}\nstatic var _other: Array = [] # not GPU: plain list\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func _reap() -> void:\n\tfor k in _cache.keys():\n\t\tif k == "x":\n\t\t\t_cache.erase(k)\nstatic func clear_static() -> void:\n\twhile true:\n\t\t_reap()\n\t\tif _other.is_empty():\n\t\t\tbreak\n',
    /not cleared or reset/);
  expectFail('clear_static while-true negated not is_empty break fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func _reap() -> void:\n\tfor k in _cache.keys():\n\t\tif k == "x":\n\t\t\t_cache.erase(k)\nstatic func clear_static() -> void:\n\twhile true:\n\t\t_reap()\n\t\tif not _cache.is_empty():\n\t\t\tbreak\n',
    /not cleared or reset/);
  expectFail('clear_static while-true negated !is_empty break fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func _reap() -> void:\n\tfor k in _cache.keys():\n\t\tif k == "x":\n\t\t\t_cache.erase(k)\nstatic func clear_static() -> void:\n\twhile true:\n\t\t_reap()\n\t\tif !_cache.is_empty():\n\t\t\tbreak\n',
    /not cleared or reset/);
  expectFail('clear_static while-true is_empty == false break fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func _reap() -> void:\n\tfor k in _cache.keys():\n\t\tif k == "x":\n\t\t\t_cache.erase(k)\nstatic func clear_static() -> void:\n\twhile true:\n\t\t_reap()\n\t\tif _cache.is_empty() == false:\n\t\t\tbreak\n',
    /not cleared or reset/);
  expectFail('clear_static while-true size == 0 + 1 arithmetic break fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func _reap() -> void:\n\tfor k in _cache.keys():\n\t\tif k == "x":\n\t\t\t_cache.erase(k)\nstatic func clear_static() -> void:\n\twhile true:\n\t\t_reap()\n\t\tif _cache.size() == 0 + 1:\n\t\t\tbreak\n',
    /not cleared or reset/);
  expectFail('clear_static while-true ternary if/else precedence bypass fails',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func _reap() -> void:\n\tfor k in _cache.keys():\n\t\tif k == "x":\n\t\t\t_cache.erase(k)\nstatic func clear_static() -> void:\n\tvar x := false\n\twhile true:\n\t\t_reap()\n\t\tif _cache.is_empty() and x if x else true:\n\t\t\tbreak\n',
    /not cleared or reset/);
  if (clearBodyDoesWork(collectClearInfo(['static func clear_static() -> void:', '\t_cache.erase("never")']))) {
    selfFails.push('self-test "clear_static single-key erase body" should be rejected');
  }
  if (clearBodyDoesWork(collectClearInfo(['static func clear_static() -> void:', '\tfor k in _cache.keys():', '\t\t_cache.erase(k)', '\t\tbreak']))) {
    selfFails.push('self-test "clear_static drain loop with break" should be rejected');
  }
  if (clearBodyDoesWork(collectClearInfo(['static func clear_static() -> void:', '\tfor e in _cache:', '\t\t_cache.erase(e)']))) {
    selfFails.push('self-test "clear_static bare mutating drain loop" should be rejected');
  }
  if (clearBodyDoesWork(collectClearInfo(['static func clear_static() -> void:', '\tpass']))) {
    selfFails.push('self-test "clear_static pass-only body" should be rejected');
  }
  if (clearBodyDoesWork(collectClearInfo(['static func clear_static() -> void:', '\t# nothing here', '\tprint("done")']))) {
    selfFails.push('self-test "clear_static print-only body" should be rejected');
  }
  if (!clearBodyDoesWork(collectClearInfo(['static func clear_static() -> void:', '\tfor k in _cache.keys(): _cache.erase(k)']))) {
    selfFails.push('self-test "clear_static inline drain loop" should be accepted');
  }

  // Positive fixtures: weakref, plain metadata, and real clear_static / helper clear still pass.
  expectPass('not GPU with weakref(shader) is allowed',
    'static var _refs := {} # not GPU: weak references only\nfunc keep(k, shader: Shader):\n\t_refs[k] = weakref(shader)\n');
  expectPass('not GPU reading property of Texture2D is allowed',
    'static var _sizes := {} # not GPU: vector sizes only\nfunc put(k, tex: Texture2D):\n\t_sizes[k] = tex.get_size()\n');
  expectPass('not GPU storing scalar derived from Texture2D helper call is allowed',
    'static var _means := {} # not GPU: linear mean scalars\nfunc put(k, tex: Texture2D):\n\t_means[k] = measure_grain(tex)\n');
  expectPass('real clear_static with clear() and null assignment passes',
    'static var _cache := {}\nstatic var _tex: Texture2D = null\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func clear_static() -> void:\n\t_cache.clear()\n\t_tex = null\n');
  expectPass('clear_static delegating to same-file helper passes',
    'static var _tex: Texture2D = null\nstatic func _drop():\n\t_tex = null\nstatic func clear_static() -> void:\n\t_drop()\n');
  expectPass('clear_static inline complete drain over keys() passes',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func clear_static() -> void:\n\tfor k in _cache.keys(): _cache.erase(k)\n');
  expectPass('clear_static indented complete drain over keys() passes',
    'static var _cache: Dictionary = {}\nfunc make():\n\t_cache["a"] = ShaderMaterial.new()\nstatic func clear_static() -> void:\n\tfor k in _cache.keys():\n\t\t_cache.erase(k)\n');
  expectPass('clear_static draining loop over collection duplicate passes',
    'static var _cache: Array = []\nfunc make():\n\t_cache.append(ShaderMaterial.new())\nstatic func clear_static() -> void:\n\tfor e in _cache.duplicate():\n\t\t_cache.erase(e)\n');
  expectPass('clear_static while not is_empty polling drain helper passes',
    'static var _cache: Array = []\nfunc make():\n\t_cache.append(ShaderMaterial.new())\nstatic func _reap() -> void:\n\tfor e in _cache.duplicate():\n\t\tif e != null:\n\t\t\t_cache.erase(e)\nstatic func clear_static() -> void:\n\twhile not _cache.is_empty():\n\t\t_reap()\n');
  expectPass('clear_static while-true with verified size == 0 break passes',
    'static var _cache: Array = []\nfunc make():\n\t_cache.append(ShaderMaterial.new())\nstatic func _reap() -> void:\n\tfor e in _cache.duplicate():\n\t\tif e != null:\n\t\t\t_cache.erase(e)\nstatic func clear_static() -> void:\n\twhile true:\n\t\t_reap()\n\t\tif _cache.size() == 0:\n\t\t\tbreak\n');
  expectPass('clear_static while-true with is_empty and extra conjunct passes',
    'static var _cache: Array = []\nfunc make():\n\t_cache.append(ShaderMaterial.new())\nstatic func _reap() -> void:\n\tfor e in _cache.duplicate():\n\t\tif e != null:\n\t\t\t_cache.erase(e)\nstatic func clear_static() -> void:\n\tvar x := true\n\twhile true:\n\t\t_reap()\n\t\tif _cache.is_empty() and x:\n\t\t\tbreak\n');

  return selfFails;
}

// --- 0. negative and positive self-test fixtures
for (const msg of runSelfTest()) fails.push(msg);

// --- 1. the list
const listPath = path.join(GODOT, 'render/static_caches.gd');
ok(fs.existsSync(listPath), 'missing godot/render/static_caches.gd');
const listSrc = fs.existsSync(listPath) ? fs.readFileSync(listPath, 'utf8') : '';
const listed = new Set();
const block = /const SCRIPTS := \[([\s\S]*?)\]/.exec(listSrc);
ok(!!block, 'static_caches.gd has no SCRIPTS list');
if (block) for (const m of block[1].matchAll(/"(res:\/\/[^"]+)"/g)) listed.add(m[1]);
for (const r of listed) {
  const f = path.join(GODOT, r.slice('res://'.length));
  if (!fs.existsSync(f)) { fails.push('listed script missing: ' + r); continue; }
  const lines = fs.readFileSync(f, 'utf8').split(/\r?\n/);
  const clearInfo = collectClearInfo(lines);
  ok(clearInfo !== null, 'listed script has no static func clear_static(): ' + r);
  if (clearInfo !== null) {
    ok(clearBodyDoesWork(clearInfo), 'listed script clear_static() performs no clear, reset or delegation: ' + r);
  }
}

// --- 2. every GPU-holding static
let holders = 0, tagged = 0;
for (const f of walk(GODOT, [])) {
  const src = fs.readFileSync(f, 'utf8');
  const rel = path.relative(ROOT, f).replace(/\\/g, '/');
  const r = checkScriptSource(rel, res(f), src, listed);
  holders += r.holders;
  tagged += r.tagged;
  for (const msg of r.fails) fails.push(msg);
}

// --- 3. the quit paths and the per-battle clear
const read = p => { const f = path.join(GODOT, p); return fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : ''; };
const main = read('main/main.gd');
const battle = read('scenes/battle/battle.gd');
const fnBody = (src, header) => {
  const i = src.indexOf(header);
  if (i < 0) return '';
  const rest = src.slice(i + header.length).split(/\r?\n/);
  const out = [];
  for (const l of rest.slice(1)) { if (l.trim() === '' || /^\s/.test(l)) out.push(l); else break; }
  return out.join('\n');
};
const quitMain = fnBody(main, 'func quit_clean(');
const quitBattle = fnBody(battle, 'func _quit(');
ok(/StaticCaches\.clear_all\(\)|static_caches\.gd"\)\.clear_all\(\)/.test(quitMain), 'main.gd quit_clean does not call the shared clear (static_caches.gd clear_all)');
ok(/StaticCaches\.clear_all\(\)|static_caches\.gd"\)\.clear_all\(\)/.test(quitBattle), 'battle.gd _quit does not call the shared clear (static_caches.gd clear_all)');
ok(!/has_method\("clear_static"\)/.test(quitMain + quitBattle), 'a quit path still keeps its own clear list');
ok(/clear_look_cache\(\)/.test(fnBody(battle, 'func _exit_tree(')), 'battle.gd _exit_tree does not drop the ship look cache');

if (fails.length) {
  for (const f of fails) console.log('  ' + f);
  console.log('FAIL: ' + fails.length + ' GPU static check(s) failed');
  process.exit(1);
}
console.log('PASS: ' + holders + ' GPU-holding statics in ' + listed.size + ' listed scripts are cleared at quit (' + tagged + ' tagged not GPU)');
