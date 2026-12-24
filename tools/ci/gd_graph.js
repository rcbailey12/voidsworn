#!/usr/bin/env node
'use strict';
// Refs #4244.
// Read-only, zero-Docker, lock-free GDScript Code-Graph CLI.
// Scans --root <dir> in memory with Node 22 built-ins only; writes nothing to disk.
// Usage:
//   node tools/ci/gd_graph.js outline <file> [--root <dir>] [--json]
//   node tools/ci/gd_graph.js defs <symbol> [--root <dir>] [--json]
//   node tools/ci/gd_graph.js callers <symbol> [--file <def-file>] [--root <dir>] [--json]
//   node tools/ci/gd_graph.js deps <file> [--root <dir>] [--json]
//   node tools/ci/gd_graph.js impact <file...> [--base origin/main] [--checks] [--root <dir>] [--json]

const fs = require('node:fs');
const path = require('node:path');
const { parseArgs } = require('node:util');
const selectChecks = require('./select_local_checks');

const DEFAULT_ROOT = path.resolve(__dirname, '../..');
const SKIP_DIRS = new Set(['.godot', 'gen', '.import']);
const TSCN_EXT_RE = /\[ext_resource\b[^\]]*\bpath="([^"]+)"/g;
const CLASS_NAME_RE = /^[ \t]*class_name[ \t]+([A-Za-z_][A-Za-z0-9_]*)\b/m;
// Fast single-pass import regex modeled on tools/ci/select_local_checks.js REF_PATTERN:
// skips comments and triple/single/double-quoted strings while capturing extends/preload/load literal paths.
const FAST_IMPORT_RE = new RegExp([
  /#[^\r\n]*|"""[\s\S]*?"""|'''[\s\S]*?'''/,
  /(?:\b(extends)[ \t]+|\b(preload|ResourceLoader[ \t]*\.[ \t]*load|load)[ \t]*\([ \t]*)r?(["'])([^"'\r\n]+)\3/,
  /"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'/,
].map(p => p.source).join('|'), 'g');
// Same ref pattern as select_local_checks.js for building a file-only check index without a second disk walk.
const CHECK_REF_RE = new RegExp([
  /#[^\r\n]*|"""[\s\S]*?"""|'''[\s\S]*?'''/,
  /(?:\bextends[ \t]+|\b(?:preload|load|FileAccess\.(?:get_\w+|file_exists|open(?:_\w+)?)|ResourceLoader\.exists)\s*\(\s*)(["'])([^"'\r\n]+)\1/,
  /"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'/,
].map(p => p.source).join('|'), 'g');
const CHECK_IDENT_RE = /\b[A-Za-z_][A-Za-z0-9_]{3,}\b/g;
const CHECK_HUB_FANOUT_LIMIT = 25;
const CHECK_DEFAULT_SEC = 10;
// Changed files worth a report of their own. The check selector still sees every changed file.
const GRAPH_FILE_RE = /^godot\/.+\.(?:gd|tscn|tres|gdshader|gdshaderinc)$/;
// Common Godot built-in signal/method names that collide with project symbols across unrelated scripts.
// When --file <def-file> is given, unrelated files without a dependency on <def-file> are excluded for these names.
const GODOT_COMMON_BUILTINS = new Set([
  'finished', 'timeout', 'pressed', 'toggled', 'resized', 'ready', 'draw', 'clear', 'reset', 'update',
  'play', 'stop', 'show', 'hide', 'open', 'close', 'start', 'free', 'queue_free', 'duplicate',
  'tree_entered', 'tree_exited', 'visibility_changed', 'focus_entered', 'focus_exited',
  'mouse_entered', 'mouse_exited', 'gui_input', 'value_changed', 'item_selected', 'text_changed',
  'body_entered', 'body_exited', 'area_entered', 'area_exited', 'size', 'is_empty', 'append', 'erase',
  'get', 'set', 'has', 'keys', 'values', 'call', 'emit', 'connect', 'disconnect',
]);

function escapeRegExp(s) {
  return String(s).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function normalizePosix(p) {
  return String(p || '').replace(/\\/g, '/').replace(/^\.\//, '');
}

function isTestFile(repoPath) {
  const norm = normalizePosix(repoPath);
  if (norm.split('/').some(part => part === 'test' || part === 'tests')) return true;
  return /(?:_test|_check)\.gd$/.test(norm);
}

function normalizeGodotFileArg(rawArg, root = DEFAULT_ROOT) {
  let s = String(rawArg || '').trim();
  if (!s) throw new Error('Missing file argument');
  if (s.startsWith('res://')) {
    const inner = path.posix.normalize(s.slice(6));
    if (!inner || inner.startsWith('../') || path.posix.isAbsolute(inner)) {
      throw new Error('Invalid res:// path: ' + rawArg);
    }
    return 'godot/' + inner;
  }
  const resolvedAbs = path.isAbsolute(s) ? path.resolve(s) : null;
  if (resolvedAbs) {
    const rel = path.relative(path.resolve(root), resolvedAbs);
    const posixRel = normalizePosix(rel);
    if (!posixRel.startsWith('../') && !path.isAbsolute(posixRel)) {
      s = posixRel;
    }
  }
  s = normalizePosix(s);
  if (s.startsWith('godot/')) return path.posix.normalize(s);
  const direct = path.join(root, s);
  const underGodot = path.join(root, 'godot', s);
  if (!fs.existsSync(direct) && fs.existsSync(underGodot)) {
    return path.posix.normalize('godot/' + s);
  }
  if (s.endsWith('.gd') || s.endsWith('.tscn') || s.endsWith('.tres') || s.endsWith('.gdshader')) {
    if (fs.existsSync(underGodot)) return path.posix.normalize('godot/' + s);
  }
  return path.posix.normalize(s);
}

function toResPath(repoPath) {
  const norm = normalizePosix(repoPath);
  if (norm.startsWith('godot/')) return 'res://' + norm.slice('godot/'.length);
  return '';
}

function resolveRef(scriptRelUnderGodot, ref) {
  if (!ref) return '';
  if (ref.startsWith('res://')) {
    const clean = path.posix.normalize(ref.slice(6));
    if (!clean || clean.startsWith('../') || path.posix.isAbsolute(clean)) return '';
    return 'godot/' + clean;
  }
  if (ref.includes('://')) return '';
  const joined = path.posix.normalize(path.posix.join('godot', path.posix.dirname(scriptRelUnderGodot), ref));
  if (!joined || joined.startsWith('../') || path.posix.isAbsolute(joined)) return '';
  return joined;
}

// Fast file-level GDScript scanner (same comment/string rules as contrib/opus/tools/gdscript_scan.js):
//   code         comments blanked with spaces, strings kept (for reading literal arguments)
//   masked       comments and string contents blanked with spaces (newlines kept so offsets/lines align 1:1)
//   lineStarts   character offset of each 0-indexed line
//   lineInString Uint8Array(lineCount): 1 if the line begins inside an open triple-quoted string
function scanGdScript(text) {
  const src = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
  const len = src.length;
  const codeParts = [];
  const maskedParts = [];
  const lineStarts = [0];
  const lineInStringList = [0];

  let i = 0;
  let chunkStart = 0;

  const flushPlain = end => {
    if (end > chunkStart) {
      const slice = src.slice(chunkStart, end);
      codeParts.push(slice);
      maskedParts.push(slice);
      let nl = slice.indexOf('\n');
      while (nl !== -1) {
        lineStarts.push(chunkStart + nl + 1);
        lineInStringList.push(0);
        nl = slice.indexOf('\n', nl + 1);
      }
    }
  };

  while (i < len) {
    const ch = src.charCodeAt(i);
    if (ch === 35) { // '#'
      flushPlain(i);
      let end = src.indexOf('\n', i);
      if (end === -1) end = len;
      const blank = ' '.repeat(end - i);
      codeParts.push(blank);
      maskedParts.push(blank);
      i = end;
      chunkStart = i;
      continue;
    }
    if (ch === 34 || ch === 39) { // '"' or "'"
      flushPlain(i);
      const qChar = src[i];
      const isTriple = i + 2 < len && src[i + 1] === qChar && src[i + 2] === qChar;
      const qLen = isTriple ? 3 : 1;
      const quote = isTriple ? qChar + qChar + qChar : qChar;
      const start = i;
      i += qLen;
      let closed = false;
      while (i < len) {
        const c = src.charCodeAt(i);
        if (c === 92 && i + 1 < len) { // '\\'
          if (src.charCodeAt(i + 1) === 10) {
            lineStarts.push(i + 2);
            lineInStringList.push(isTriple ? 1 : 0);
          }
          i += 2;
          continue;
        }
        if (isTriple) {
          if (src[i] === qChar && src[i + 1] === qChar && src[i + 2] === qChar) {
            i += 3;
            closed = true;
            break;
          }
          if (c === 10) {
            lineStarts.push(i + 1);
            lineInStringList.push(1);
          }
          i++;
        } else {
          if (c === ch) {
            i++;
            closed = true;
            break;
          }
          if (c === 10) {
            // Unclosed single-line string terminates at newline as Godot parses it.
            break;
          }
          i++;
        }
      }
      const rawSeg = src.slice(start, i);
      codeParts.push(rawSeg);
      const innerEnd = closed ? rawSeg.length - qLen : rawSeg.length;
      const inner = rawSeg.slice(qLen, innerEnd);
      const maskedInner = inner.indexOf('\n') === -1
        ? ' '.repeat(inner.length)
        : inner.replace(/[^\n]/g, ' ');
      maskedParts.push(quote + maskedInner + (closed ? quote : ''));
      chunkStart = i;
      continue;
    }
    i++;
  }
  flushPlain(len);

  return {
    src,
    code: codeParts.join(''),
    masked: maskedParts.join(''),
    lineStarts,
    lineInString: Uint8Array.from(lineInStringList),
  };
}

function lineAtOffset(lineStarts, offset) {
  let lo = 0;
  let hi = lineStarts.length - 1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (lineStarts[mid] <= offset) lo = mid + 1;
    else hi = mid - 1;
  }
  return hi + 1; // 1-indexed
}

function closeParen(masked, openIdx) {
  let depth = 0;
  for (let i = openIdx; i < masked.length; i++) {
    const c = masked.charCodeAt(i);
    if (c === 40) depth++;
    else if (c === 41 && --depth === 0) return i;
  }
  return -1;
}

function callArgs(views, openIdx) {
  const end = closeParen(views.masked, openIdx);
  if (end < 0) return null;
  return {
    code: views.code.slice(openIdx + 1, end),
    masked: views.masked.slice(openIdx + 1, end),
    end,
  };
}

function lineIndent(rawLine) {
  let n = 0;
  for (let i = 0; i < rawLine.length; i++) {
    const c = rawLine.charCodeAt(i);
    if (c === 9) n += 4;
    else if (c === 32) n += 1;
    else break;
  }
  return n;
}

function parenDelta(maskedLine) {
  let delta = 0;
  for (let i = 0; i < maskedLine.length; i++) {
    const c = maskedLine.charCodeAt(i);
    if (c === 40 || c === 91 || c === 123) delta++;
    else if (c === 41 || c === 93 || c === 125) delta--;
  }
  return delta;
}

function requireGodotDir(root) {
  let rootStat;
  try {
    rootStat = fs.statSync(root);
  } catch {
    throw new Error('Root directory not found: ' + root);
  }
  if (!rootStat.isDirectory()) {
    throw new Error('Root path is not a directory: ' + root);
  }
  const godotDir = path.join(root, 'godot');
  let godotStat;
  try {
    godotStat = fs.statSync(godotDir);
  } catch {
    throw new Error('Godot directory not found under root: ' + godotDir);
  }
  if (!godotStat.isDirectory()) {
    throw new Error('Godot path is not a directory: ' + godotDir);
  }
  return godotDir;
}

function walkGodotFiles(godotDir, exts) {
  const out = [];
  if (!fs.existsSync(godotDir)) return out;
  const stack = [''];
  while (stack.length) {
    const relDir = stack.pop();
    const absDir = relDir ? path.join(godotDir, relDir) : godotDir;
    let entries;
    try {
      entries = fs.readdirSync(absDir, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const entry of entries) {
      if (entry.isDirectory()) {
        if (!SKIP_DIRS.has(entry.name)) {
          stack.push(relDir ? relDir + '/' + entry.name : entry.name);
        }
      } else if (entry.isFile()) {
        const ext = path.extname(entry.name).toLowerCase();
        if (exts.has(ext)) {
          out.push(relDir ? relDir + '/' + entry.name : entry.name);
        }
      }
    }
  }
  out.sort();
  return out;
}

function stripInlineAnnotations(maskedTrimmed) {
  let s = maskedTrimmed;
  while (s.startsWith('@')) {
    const m = /^@[A-Za-z_][A-Za-z0-9_]*/.exec(s);
    if (!m) break;
    let idx = m[0].length;
    while (idx < s.length && (s[idx] === ' ' || s[idx] === '\t')) idx++;
    if (s[idx] === '(') {
      const end = closeParen(s, idx);
      if (end < 0) break;
      idx = end + 1;
    }
    while (idx < s.length && (s[idx] === ' ' || s[idx] === '\t')) idx++;
    s = s.slice(idx);
  }
  return s;
}

function matchDeclaration(maskedTrimmed) {
  const s = stripInlineAnnotations(maskedTrimmed);
  let m;
  if ((m = /^class_name[ \t]+([A-Za-z_][A-Za-z0-9_]*)\b/.exec(s))) {
    return { kind: 'class_name', name: m[1], isBlock: false };
  }
  if ((m = /^class[ \t]+([A-Za-z_][A-Za-z0-9_]*)\b/.exec(s))) {
    return { kind: 'class', name: m[1], isBlock: true };
  }
  if ((m = /^signal[ \t]+([A-Za-z_][A-Za-z0-9_]*)\b/.exec(s))) {
    return { kind: 'signal', name: m[1], isBlock: false };
  }
  if ((m = /^enum(?:[ \t]+([A-Za-z_][A-Za-z0-9_]*))?\b/.exec(s))) {
    return { kind: 'enum', name: m[1] || '<anonymous>', isBlock: false };
  }
  if ((m = /^const[ \t]+([A-Za-z_][A-Za-z0-9_]*)\b/.exec(s))) {
    return { kind: 'const', name: m[1], isBlock: false };
  }
  if ((m = /^static[ \t]+var[ \t]+([A-Za-z_][A-Za-z0-9_]*)\b/.exec(s))) {
    return { kind: 'static var', name: m[1], isBlock: false, mayHaveAccessorBlock: true };
  }
  if ((m = /^(static[ \t]+)?func[ \t]+([A-Za-z_][A-Za-z0-9_]*)[ \t]*\(/.exec(s))) {
    return { kind: m[1] ? 'static func' : 'func', name: m[2], isBlock: true };
  }
  return null;
}

function findBlockEnd(rawLines, maskedLines, lineInString, startIdx, declIndent, decl) {
  const n = rawLines.length;
  let j = startIdx;
  let depth = parenDelta(maskedLines[j]);
  let continued = maskedLines[j].trimEnd().endsWith('\\');

  while (j + 1 < n && (depth > 0 || continued || lineInString[j + 1] === 1)) {
    j++;
    depth = Math.max(0, depth + parenDelta(maskedLines[j]));
    continued = maskedLines[j].trimEnd().endsWith('\\');
  }

  const headerEnd = j;
  const headerMaskedTrim = maskedLines[headerEnd].trimEnd();
  const wantsBody = decl.isBlock || (decl.mayHaveAccessorBlock && headerMaskedTrim.endsWith(':'));

  if (!wantsBody) {
    return { headerEnd, endIdx: headerEnd };
  }

  let lastBodyIdx = headerEnd;
  let bodyDepth = 0;
  let bodyContinued = false;

  for (let k = headerEnd + 1; k < n; k++) {
    const inCont = bodyDepth > 0 || bodyContinued || lineInString[k] === 1;
    if (inCont) {
      if (rawLines[k].trim() !== '' || lineInString[k] === 1) lastBodyIdx = k;
      bodyDepth = Math.max(0, bodyDepth + parenDelta(maskedLines[k]));
      bodyContinued = maskedLines[k].trimEnd().endsWith('\\');
      continue;
    }
    if (maskedLines[k].trim() === '') continue;
    const ind = lineIndent(rawLines[k]);
    if (ind > declIndent) {
      lastBodyIdx = k;
      bodyDepth = Math.max(0, bodyDepth + parenDelta(maskedLines[k]));
      bodyContinued = maskedLines[k].trimEnd().endsWith('\\');
    } else {
      break;
    }
  }

  return { headerEnd, endIdx: lastBodyIdx };
}

function extractPreloadFromConst(codeHeaderText, maskedHeaderText, scriptRelUnderGodot) {
  const m = /\bpreload[ \t]*\(/.exec(maskedHeaderText);
  if (!m) return null;
  const openIdx = m.index + m[0].length - 1;
  const closeIdx = closeParen(maskedHeaderText, openIdx);
  if (closeIdx < 0) return null;
  const argCode = codeHeaderText.slice(openIdx + 1, closeIdx).trim();
  const strM = /^r?(["'])([^"'\r\n]+)\1$/.exec(argCode);
  if (!strM) return null;
  const raw = strM[2];
  const target = resolveRef(scriptRelUnderGodot, raw);
  const after = maskedHeaderText.slice(closeIdx + 1).trim();
  const memberM = /^\.([A-Za-z_][A-Za-z0-9_]*)/.exec(after);
  return {
    raw,
    target: target || raw,
    member: memberM ? memberM[1] : null,
  };
}

function parseOutlineData(repoPath, text) {
  const views = scanGdScript(text);
  const rawLines = views.src.split('\n');
  const codeLines = views.code.split('\n');
  const maskedLines = views.masked.split('\n');
  const scriptRel = repoPath.startsWith('godot/') ? repoPath.slice('godot/'.length) : repoPath;

  let extendsValue = null;
  let className = null;
  const items = [];
  const preloadAliases = [];
  const counts = {
    class_name: 0,
    class: 0,
    signal: 0,
    enum: 0,
    const: 0,
    'static var': 0,
    func: 0,
    'static func': 0,
  };

  let depth = 0;
  let continued = false;

  for (let i = 0; i < rawLines.length; i++) {
    const inCont = depth > 0 || continued || views.lineInString[i] === 1;
    const mLine = maskedLines[i];
    if (!inCont && lineIndent(rawLines[i]) === 0) {
      const trimmed = mLine.trim();
      if (trimmed) {
        if (!extendsValue && /^extends\b/.test(trimmed)) {
          const extCode = codeLines[i].trim();
          const extM = /^extends[ \t]+(.+)$/.exec(extCode);
          if (extM) extendsValue = extM[1].trim();
        }
        const decl = matchDeclaration(trimmed);
        if (decl) {
          const { headerEnd, endIdx } = findBlockEnd(rawLines, maskedLines, views.lineInString, i, 0, decl);
          const start = i + 1;
          const end = endIdx + 1;
          const lines = end - start + 1;
          const sigCode = codeLines.slice(i, headerEnd + 1).join(' ').replace(/\s+/g, ' ').trim();
          const item = {
            kind: decl.kind,
            name: decl.name,
            start,
            end,
            lines,
            signature: sigCode,
          };
          if (decl.kind === 'class_name') className = decl.name;
          if (decl.kind === 'const') {
            const pre = extractPreloadFromConst(
              codeLines.slice(i, headerEnd + 1).join('\n'),
              maskedLines.slice(i, headerEnd + 1).join('\n'),
              scriptRel
            );
            if (pre) {
              item.preload = pre.target;
              item.preloadRaw = pre.raw;
              if (pre.member) item.preloadMember = pre.member;
              preloadAliases.push({
                name: decl.name,
                target: pre.target,
                raw: pre.raw,
                member: pre.member,
                line: start,
              });
            }
          }
          items.push(item);
          counts[decl.kind] = (counts[decl.kind] || 0) + 1;
        }
      }
    }
    depth = Math.max(0, depth + parenDelta(mLine));
    continued = mLine.trimEnd().endsWith('\\');
  }

  const totalLines = views.src.endsWith('\n') ? rawLines.length - 1 : rawLines.length;
  return {
    file: repoPath,
    totalLines,
    extends: extendsValue,
    className,
    counts,
    preloadAliases,
    items,
  };
}

// =========================================================================
// Subcommand 1: outline <file>
// =========================================================================
function runOutline(fileArg, { root = DEFAULT_ROOT } = {}) {
  const t0 = Date.now();
  requireGodotDir(root);
  const repoPath = normalizeGodotFileArg(fileArg, root);
  const absPath = path.join(root, repoPath);
  if (!fs.existsSync(absPath)) {
    throw new Error('File not found: ' + repoPath);
  }
  const text = fs.readFileSync(absPath, 'utf8');
  const data = parseOutlineData(repoPath, text);
  return {
    command: 'outline',
    ...data,
    elapsedMs: Date.now() - t0,
  };
}

function formatOutline(res) {
  const lines = [];
  const meta = [`${res.totalLines} lines`];
  if (res.extends) meta.push(`extends ${res.extends}`);
  if (res.className) meta.push(`class_name ${res.className}`);
  lines.push(`outline ${res.file} (${meta.join(', ')})`);
  for (const item of res.items) {
    const range = `L${item.start}-${item.end}`.padEnd(13);
    const len = `(${item.lines})`.padEnd(7);
    if (item.preload) {
      const mem = item.preloadMember ? `.${item.preloadMember}` : '';
      lines.push(`  ${range} ${len} const ${item.name} -> preload("${item.preloadRaw}")${mem} [${item.preload}]`);
    } else if (item.kind === 'func' || item.kind === 'static func') {
      const sig = item.signature.length > 110 ? item.signature.slice(0, 107) + '...' : item.signature;
      lines.push(`  ${range} ${len} ${sig}`);
    } else {
      lines.push(`  ${range} ${len} ${item.kind} ${item.name}`);
    }
  }
  const summaryParts = [];
  for (const k of ['class_name', 'class', 'signal', 'enum', 'const', 'static var', 'func', 'static func']) {
    if (res.counts[k]) {
      if (k === 'const' && res.preloadAliases.length) {
        summaryParts.push(`${res.counts[k]} const (${res.preloadAliases.length} preload)`);
      } else {
        summaryParts.push(`${res.counts[k]} ${k}`);
      }
    }
  }
  lines.push(`Summary: ${summaryParts.join(', ') || '0 items'} (${res.items.length} items in ${res.elapsedMs} ms)`);
  return lines.join('\n');
}

// =========================================================================
// Subcommand 2: defs <symbol>
// =========================================================================
function findDefsInSource(repoPath, text, symbol) {
  const views = scanGdScript(text);
  const rawLines = views.src.split('\n');
  const codeLines = views.code.split('\n');
  const maskedLines = views.masked.split('\n');
  const defs = [];
  const classStack = [];
  let depth = 0;
  let continued = false;

  for (let i = 0; i < rawLines.length; i++) {
    const inCont = depth > 0 || continued || views.lineInString[i] === 1;
    const mLine = maskedLines[i];
    if (!inCont) {
      const trimmed = mLine.trim();
      if (trimmed !== '') {
        const ind = lineIndent(rawLines[i]);
        while (classStack.length && classStack[classStack.length - 1].indent >= ind) {
          classStack.pop();
        }
        const decl = matchDeclaration(trimmed);
        if (decl) {
          if (decl.name === symbol) {
            const { headerEnd, endIdx } = findBlockEnd(rawLines, maskedLines, views.lineInString, i, ind, decl);
            const start = i + 1;
            const end = endIdx + 1;
            const sigCode = codeLines.slice(i, headerEnd + 1).join(' ').replace(/\s+/g, ' ').trim();
            defs.push({
              file: repoPath,
              scope: isTestFile(repoPath) ? 'test' : 'prod',
              kind: decl.kind,
              name: decl.name,
              start,
              end,
              lines: end - start + 1,
              enclosingClass: classStack.length ? classStack.map(c => c.name).join('.') : null,
              signature: sigCode,
            });
          }
          if (decl.kind === 'class') {
            classStack.push({ name: decl.name, indent: ind });
          }
        }
      }
    }
    depth = Math.max(0, depth + parenDelta(mLine));
    continued = mLine.trimEnd().endsWith('\\');
  }
  return defs;
}

function runDefs(symbol, { root = DEFAULT_ROOT } = {}) {
  const t0 = Date.now();
  if (!symbol || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(symbol)) {
    throw new Error('Invalid symbol name: ' + String(symbol || ''));
  }
  const godotDir = requireGodotDir(root);
  const files = walkGodotFiles(godotDir, new Set(['.gd']));
  const defs = [];
  for (const rel of files) {
    const abs = path.join(godotDir, rel);
    let src;
    try {
      src = fs.readFileSync(abs, 'utf8');
    } catch {
      continue;
    }
    if (!src.includes(symbol)) continue;
    const repoPath = 'godot/' + rel;
    for (const d of findDefsInSource(repoPath, src, symbol)) {
      defs.push(d);
    }
  }
  defs.sort((a, b) => {
    if (a.scope !== b.scope) return a.scope === 'prod' ? -1 : 1;
    if (a.file !== b.file) return a.file < b.file ? -1 : 1;
    return a.start - b.start;
  });
  return {
    command: 'defs',
    symbol,
    prod: defs.filter(d => d.scope === 'prod'),
    test: defs.filter(d => d.scope === 'test'),
    defs,
    scannedFiles: files.length,
    elapsedMs: Date.now() - t0,
  };
}

function formatDefs(res) {
  const lines = [];
  lines.push(`defs ${res.symbol} (${res.prod.length} prod, ${res.test.length} test across ${res.scannedFiles} files in ${res.elapsedMs} ms)`);
  for (const [label, list] of [['prod', res.prod], ['test', res.test]]) {
    if (!list.length) continue;
    lines.push(`  [${label}]`);
    for (const d of list) {
      const cls = d.enclosingClass ? ` in class ${d.enclosingClass}` : '';
      lines.push(`    ${d.file}:${d.start}-${d.end} (${d.lines}L) ${d.kind}${cls} | ${d.signature}`);
    }
  }
  if (!res.defs.length) lines.push('  (no definitions found)');
  return lines.join('\n');
}

// =========================================================================
// Reference & Alias Extraction (shared by callers and deps)
// =========================================================================
function collectLexicalScopes(views) {
  const rawLines = views.src.split('\n');
  const maskedLines = views.masked.split('\n');
  const scopes = [{ kind: 'file', start: 1, end: rawLines.length, indent: -1 }];
  let depth = 0;
  let continued = false;

  for (let i = 0; i < rawLines.length; i++) {
    const inCont = depth > 0 || continued || views.lineInString[i] === 1;
    const mLine = maskedLines[i];
    if (!inCont) {
      const trimmed = mLine.trim();
      if (trimmed !== '') {
        const decl = matchDeclaration(trimmed);
        if (decl && (decl.kind === 'class' || decl.kind === 'func' || decl.kind === 'static func')) {
          const ind = lineIndent(rawLines[i]);
          const { endIdx } = findBlockEnd(rawLines, maskedLines, views.lineInString, i, ind, decl);
          scopes.push({
            kind: decl.kind === 'class' ? 'class' : 'func',
            start: i + 1,
            end: endIdx + 1,
            indent: ind,
          });
        }
      }
    }
    depth = Math.max(0, depth + parenDelta(mLine));
    continued = mLine.trimEnd().endsWith('\\');
  }
  return scopes;
}

function segmentHasInlineSuiteColon(seg) {
  if (!seg || !seg.includes(':')) return false;
  const startsWithDecl = /^[ \t]*(?:static[ \t]+)?(?:const|var)\b/.test(seg);
  let seenDeclEq = false;
  let depth = 0;
  for (let i = 0; i < seg.length; i++) {
    const c = seg.charCodeAt(i);
    if (c === 40 || c === 91 || c === 123) {
      depth++;
      continue;
    }
    if (c === 41 || c === 93 || c === 125) {
      depth = Math.max(0, depth - 1);
      continue;
    }
    if (depth !== 0) continue;
    if (c === 61) { // '='
      seenDeclEq = true;
      continue;
    }
    if (c === 58) { // ':'
      if (seg.charCodeAt(i + 1) === 61) { // ':='
        seenDeclEq = true;
        i++;
        continue;
      }
      if (startsWithDecl && !seenDeclEq) {
        // Leading `var x: Type = ...` or `const X: Type = ...` type annotation
        continue;
      }
      return true;
    }
  }
  return false;
}

function isInlineSuitePrefix(beforeBinding) {
  if (!beforeBinding || !beforeBinding.includes(':')) return false;
  // Split at depth-0 `;` so colons inside nested `()`, `[]`, `{}` (e.g. `print({"a": 1});`) never trigger suite detection.
  let depth = 0;
  let start = 0;
  for (let i = 0; i < beforeBinding.length; i++) {
    const c = beforeBinding.charCodeAt(i);
    if (c === 40 || c === 91 || c === 123) depth++;
    else if (c === 41 || c === 93 || c === 125) depth = Math.max(0, depth - 1);
    else if (depth === 0 && c === 59) { // ';'
      if (segmentHasInlineSuiteColon(beforeBinding.slice(start, i))) return true;
      start = i + 1;
    }
  }
  // If `var`/`const` sits inside an unclosed `(`, `[`, or `{` on this line, it is inside an inline lambda suite
  // (e.g. `consume(func(): var FOO := preload(...); FOO.ping())`).
  if (depth > 0) return true;
  return segmentHasInlineSuiteColon(beforeBinding.slice(start));
}

function enclosingScopeForBinding(scopes, line, bindIndent, beforeBinding) {
  const inlineSuite = isInlineSuitePrefix(beforeBinding);
  let best = scopes[0];
  for (const s of scopes) {
    if (s.start > line || line > s.end) continue;
    // Inline single-line declaration inside `func f(): var FOO := preload(...)`
    const inlineInHeader = s.kind !== 'file' && s.start === line && inlineSuite;
    if (s.kind !== 'file' && s.indent >= bindIndent && !inlineInHeader) continue;
    if (
      s.indent > best.indent ||
      (s.indent === best.indent && (s.end - s.start) < (best.end - best.start))
    ) {
      best = s;
    }
  }
  return best;
}

function resolveAliasAtLine(aliasBindings, name, line) {
  const list = aliasBindings.get(name);
  if (!list || !list.length) return null;
  let best = null;
  for (const b of list) {
    if (line < b.scopeStart || line > b.scopeEnd) continue;
    // Local bindings inside functions are only active from their declaration line onward.
    if (b.scopeKind === 'func' && b.line > line) continue;
    if (!best) {
      best = b;
      continue;
    }
    if (b.scopeIndent !== best.scopeIndent) {
      if (b.scopeIndent > best.scopeIndent) best = b;
      continue;
    }
    const bSpan = b.scopeEnd - b.scopeStart;
    const bestSpan = best.scopeEnd - best.scopeStart;
    if (bSpan !== bestSpan) {
      if (bSpan < bestSpan) best = b;
      continue;
    }
    // Same scope: prefer the latest declaration at or before `line`, else earliest forward class/file const.
    const bBefore = b.line <= line;
    const bestBefore = best.line <= line;
    if (bBefore !== bestBefore) {
      if (bBefore) best = b;
    } else if (bBefore ? b.line > best.line : b.line < best.line) {
      best = b;
    }
  }
  return best ? best.target : null;
}

function findIndentBlockEnd(rawLines, maskedLines, lineInString, startIdx, blockIndent, maxEndLine) {
  const limit = Math.min(rawLines.length, maxEndLine);
  let j = startIdx;
  let depth = parenDelta(maskedLines[j]);
  let continued = maskedLines[j].trimEnd().endsWith('\\');

  while (j + 1 < limit && (depth > 0 || continued || lineInString[j + 1] === 1)) {
    j++;
    depth = Math.max(0, depth + parenDelta(maskedLines[j]));
    continued = maskedLines[j].trimEnd().endsWith('\\');
  }

  let lastIdx = j;
  let bodyDepth = 0;
  let bodyContinued = false;

  for (let k = j + 1; k < limit; k++) {
    const inCont = bodyDepth > 0 || bodyContinued || lineInString[k] === 1;
    if (inCont) {
      if (rawLines[k].trim() !== '' || lineInString[k] === 1) lastIdx = k;
      bodyDepth = Math.max(0, bodyDepth + parenDelta(maskedLines[k]));
      bodyContinued = maskedLines[k].trimEnd().endsWith('\\');
      continue;
    }
    if (maskedLines[k].trim() === '') continue;
    const ind = lineIndent(rawLines[k]);
    if (ind >= blockIndent) {
      lastIdx = k;
      bodyDepth = Math.max(0, bodyDepth + parenDelta(maskedLines[k]));
      bodyContinued = maskedLines[k].trimEnd().endsWith('\\');
    } else {
      break;
    }
  }
  return lastIdx + 1; // 1-indexed
}

function extractFileImportsAndAliases(repoPath, views) {
  const scriptRel = repoPath.startsWith('godot/') ? repoPath.slice('godot/'.length) : repoPath;
  const code = views.code;
  const masked = views.masked;
  const lineStarts = views.lineStarts;
  const rawLines = views.src.split('\n');
  const maskedLines = masked.split('\n');
  const scopes = collectLexicalScopes(views);

  const aliasBindings = new Map(); // ident -> Array<{ target, line, scopeStart, scopeEnd, scopeIndent, scopeKind }>
  const outbound = []; // { target, raw, kind, alias, line }
  let extendsTarget = null;
  let extendsRaw = null;
  let extendsClass = null;

  const addAlias = (name, target, line, bindIndent, beforeBinding) => {
    if (!name || !target) return;
    const scope = enclosingScopeForBinding(scopes, line, bindIndent, beforeBinding);
    let scopeStart = scope.start;
    let scopeEnd = scope.end;
    let scopeIndent = scope.indent;
    if (scope.kind === 'func') {
      scopeStart = line;
      if (isInlineSuitePrefix(beforeBinding)) {
        // Inline suite after `:` (e.g. `func f(): var FOO := ...` or `if flag: var FOO := ...`)
        scopeEnd = line;
        scopeIndent = bindIndent + 1;
      } else if (bindIndent > scope.indent) {
        // Bound local var/const to its indentation block (handles if/elif/else/for/while/match)
        scopeEnd = findIndentBlockEnd(rawLines, maskedLines, views.lineInString, line - 1, bindIndent, scope.end);
        scopeIndent = bindIndent;
      }
    }
    let list = aliasBindings.get(name);
    if (!list) {
      list = [];
      aliasBindings.set(name, list);
    }
    list.push({
      target,
      line,
      scopeStart,
      scopeEnd,
      scopeIndent,
      scopeKind: scope.kind,
    });
  };

  // 1. extends (file path or class_name)
  for (const m of masked.matchAll(/^[ \t]*(?:class[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]+)?extends[ \t]+/gm)) {
    const start = m.index + m[0].length;
    const lineEnd = code.indexOf('\n', start);
    const restCode = code.slice(start, lineEnd < 0 ? code.length : lineEnd).trim();
    const restMasked = masked.slice(start, lineEnd < 0 ? masked.length : lineEnd).trim();
    const line = lineAtOffset(lineStarts, m.index);
    const strM = /^r?(["'])([^"'\r\n]+)\1/.exec(restCode);
    if (strM) {
      const raw = strM[2];
      const target = resolveRef(scriptRel, raw);
      if (target) {
        if (!extendsTarget && /^[ \t]*extends\b/.test(m[0])) {
          extendsTarget = target;
          extendsRaw = raw;
        }
        outbound.push({ target, raw, kind: 'extends', alias: null, line });
      }
    } else {
      const idM = /^([A-Za-z_][A-Za-z0-9_]*)\b/.exec(restMasked);
      if (idM && !extendsClass && /^[ \t]*extends\b/.test(m[0])) {
        extendsClass = idM[1];
      }
    }
  }

  // 2. preload(...) / load(...) / ResourceLoader.load(...)
  const loadRe = /\b(?:(preload)|(ResourceLoader[ \t]*\.[ \t]*load|load))[ \t]*\(/g;
  for (const m of masked.matchAll(loadRe)) {
    const kind = m[1] ? 'preload' : 'load';
    const openIdx = m.index + m[0].length - 1;
    const args = callArgs(views, openIdx);
    if (!args) continue;
    const firstArg = args.code.split(',')[0].trim();
    const strM = /^r?(["'])([^"'\r\n]+)\1$/.exec(firstArg);
    if (!strM) continue;
    const raw = strM[2];
    const target = resolveRef(scriptRel, raw);
    if (!target) continue;
    const line = lineAtOffset(lineStarts, m.index);

    // Check if this preload/load is bound to a const or var identifier on the same statement.
    const lineStartOff = lineStarts[line - 1];
    const beforeOnLine = masked.slice(lineStartOff, m.index);
    const bindM = /\b(?:const|var)[ \t]+([A-Za-z_][A-Za-z0-9_]*)(?:[ \t]*:[ \t]*[A-Za-z_][A-Za-z0-9_]*)?[ \t]*:?=[ \t]*$/.exec(beforeOnLine);
    const afterClose = masked.slice(args.end + 1).trim();
    const isSubMember = /^\.[A-Za-z_][A-Za-z0-9_]*/.test(afterClose) && !/^\.new\s*\(/.test(afterClose);
    const aliasName = bindM ? bindM[1] : null;
    if (aliasName && !isSubMember) {
      const beforeBinding = beforeOnLine.slice(0, bindM.index);
      addAlias(aliasName, target, line, lineIndent(rawLines[line - 1]), beforeBinding);
    }
    outbound.push({ target, raw, kind, alias: aliasName, line });
  }

  return {
    aliasBindings,
    outbound,
    extendsTarget,
    extendsRaw,
    extendsClass,
  };
}

function countLinesUpTo(src, idx) {
  let line = 1;
  let pos = src.indexOf('\n');
  while (pos !== -1 && pos < idx) {
    line++;
    pos = src.indexOf('\n', pos + 1);
  }
  return line;
}

function scanInboundImportsFast(otherRepo, otherSrc, repoPath, targetSceneSet) {
  const scriptRel = otherRepo.startsWith('godot/') ? otherRepo.slice('godot/'.length) : otherRepo;
  const kinds = new Set();
  const aliases = new Set();
  const lines = [];
  const viaScenes = new Set();

  FAST_IMPORT_RE.lastIndex = 0;
  let m;
  while ((m = FAST_IMPORT_RE.exec(otherSrc))) {
    const raw = m[4];
    if (!raw) continue;
    const resolved = resolveRef(scriptRel, raw);
    if (!resolved) continue;
    const isDirect = resolved === repoPath;
    const isScene = !isDirect && targetSceneSet.has(resolved);
    if (!isDirect && !isScene) continue;

    const rawKind = m[1] ? 'extends' : (m[2] === 'preload' ? 'preload' : 'load');
    kinds.add(isScene ? ('scene_' + rawKind) : rawKind);
    if (isScene) viaScenes.add(resolved);

    const lineStart = otherSrc.lastIndexOf('\n', m.index) + 1;
    const beforeOnLine = otherSrc.slice(lineStart, m.index);
    if (rawKind !== 'extends') {
      const bindM = /\b(?:const|var)[ \t]+([A-Za-z_][A-Za-z0-9_]*)(?:[ \t]*:[ \t]*[A-Za-z_][A-Za-z0-9_]*)?[ \t]*:?=[ \t]*$/.exec(beforeOnLine);
      if (bindM) aliases.add(bindM[1]);
    }
    const ln = countLinesUpTo(otherSrc, m.index);
    if (!lines.includes(ln)) lines.push(ln);
  }

  return { kinds, aliases, lines, viaScenes };
}

function buildSceneScriptMap(godotDir, tscnFiles, filterBasename = null) {
  const sceneToScripts = new Map(); // 'godot/.../foo.tscn' -> Set<'godot/.../bar.gd'>
  const scriptToScenes = new Map(); // 'godot/.../bar.gd' -> Set<'godot/.../foo.tscn'>
  for (const rel of tscnFiles) {
    const abs = path.join(godotDir, rel);
    let src;
    try {
      src = fs.readFileSync(abs, 'utf8');
    } catch {
      continue;
    }
    if (filterBasename && !src.includes(filterBasename)) continue;
    const sceneRepo = 'godot/' + rel;
    for (const m of src.matchAll(TSCN_EXT_RE)) {
      const resolved = resolveRef(rel, m[1]);
      if (resolved && resolved.endsWith('.gd')) {
        let sSet = sceneToScripts.get(sceneRepo);
        if (!sSet) {
          sSet = new Set();
          sceneToScripts.set(sceneRepo, sSet);
        }
        sSet.add(resolved);
        let tSet = scriptToScenes.get(resolved);
        if (!tSet) {
          tSet = new Set();
          scriptToScenes.set(resolved, tSet);
        }
        tSet.add(sceneRepo);
      }
    }
  }
  return { sceneToScripts, scriptToScenes };
}

// =========================================================================
// Subcommand 3: callers <symbol> [--file <def-file>]
// =========================================================================
function extractFirstStringLiteral(argCode) {
  const m = /^&?r?(?:"""([^"]*)"""|'''([^']*)'''|"([^"\r\n]*)"|'([^'\r\n]*)')$/.exec(argCode.trim());
  if (!m) return null;
  return m[1] ?? m[2] ?? m[3] ?? m[4] ?? null;
}

function splitTopLevelArgs(codeStr, maskedStr) {
  const out = [];
  let depth = 0;
  let start = 0;
  for (let i = 0; i < maskedStr.length; i++) {
    const c = maskedStr.charCodeAt(i);
    if (c === 40 || c === 91 || c === 123) depth++;
    else if (c === 41 || c === 93 || c === 125) depth--;
    else if (depth === 0 && c === 44) { // ','
      out.push(codeStr.slice(start, i).trim());
      start = i + 1;
    }
  }
  const tail = codeStr.slice(start).trim();
  if (tail) out.push(tail);
  return out;
}

function findInlinePreloadBeforeDot(code, masked, dotIdx, scriptRel) {
  // Look backwards from dotIdx for `preload(...)` or `load(...)` immediately before `.`
  let end = dotIdx - 1;
  while (end >= 0 && (masked[end] === ' ' || masked[end] === '\t')) end--;
  if (end < 0 || masked[end] !== ')') return null;
  let depth = 0;
  let open = -1;
  for (let i = end; i >= 0; i--) {
    const c = masked.charCodeAt(i);
    if (c === 41) depth++;
    else if (c === 40) {
      depth--;
      if (depth === 0) {
        open = i;
        break;
      }
    }
  }
  if (open < 0) return null;
  const prefix = masked.slice(Math.max(0, open - 32), open);
  if (!/\b(?:preload|load|ResourceLoader[ \t]*\.[ \t]*load)[ \t]*$/.test(prefix)) return null;
  const argCode = code.slice(open + 1, end).split(',')[0].trim();
  const strM = /^r?(["'])([^"'\r\n]+)\1$/.exec(argCode);
  if (!strM) return null;
  return resolveRef(scriptRel, strM[2]) || null;
}

function runCallers(symbol, { root = DEFAULT_ROOT, file = null } = {}) {
  const t0 = Date.now();
  if (!symbol || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(symbol)) {
    throw new Error('Invalid symbol name: ' + String(symbol || ''));
  }
  const godotDir = requireGodotDir(root);
  const defFile = file ? normalizeGodotFileArg(file, root) : null;
  if (defFile && !fs.existsSync(path.join(root, defFile))) {
    throw new Error('File not found: ' + defFile);
  }

  const allFiles = walkGodotFiles(godotDir, new Set(['.gd', '.tscn']));
  const gdFiles = allFiles.filter(f => f.endsWith('.gd'));
  const tscnFiles = allFiles.filter(f => f.endsWith('.tscn'));

  // Single pass over all .gd files: gather class_name definitions AND filter symbol candidates at once.
  const classToFile = new Map();
  const fileToClass = new Map();
  const candidates = [];
  for (const rel of gdFiles) {
    const abs = path.join(godotDir, rel);
    let src;
    try {
      src = fs.readFileSync(abs, 'utf8');
    } catch {
      continue;
    }
    const repoPath = 'godot/' + rel;
    let views = null;
    if (src.includes('class_name')) {
      views = scanGdScript(src);
      const cm = CLASS_NAME_RE.exec(views.masked);
      if (cm) {
        classToFile.set(cm[1], repoPath);
        fileToClass.set(repoPath, cm[1]);
      }
    }
    if (src.includes(symbol)) {
      candidates.push({ rel, repoPath, src, views });
    }
  }

  const defClassName = defFile ? (fileToClass.get(defFile) || null) : null;

  let defScenes = new Set();
  if (defFile) {
    const defBase = path.posix.basename(defFile);
    const { scriptToScenes } = buildSceneScriptMap(godotDir, tscnFiles, defBase);
    defScenes = scriptToScenes.get(defFile) || new Set();
  }

  const symRe = new RegExp('\\b' + escapeRegExp(symbol) + '\\b', 'g');
  const prodDefFiles = new Set();
  const rawCalls = [];

  for (const cand of candidates) {
    const { rel, repoPath, src } = cand;
    const scope = isTestFile(repoPath) ? 'test' : 'prod';
    const views = cand.views || scanGdScript(src);
    const rawLines = views.src.split('\n');
    const masked = views.masked;
    const code = views.code;
    const lineStarts = views.lineStarts;

    // Track definitions in this file so we never report a definition as a caller,
    // and know whether symbol is uniquely defined in defFile.
    const fileDefs = findDefsInSource(repoPath, src, symbol);
    const defLineSet = new Set(fileDefs.map(d => d.start));
    if (fileDefs.length && scope === 'prod') prodDefFiles.add(repoPath);

    const imports = extractFileImportsAndAliases(repoPath, views);
    const fileDepsTarget = defFile
      ? (
          imports.extendsTarget === defFile ||
          (defClassName && imports.extendsClass === defClassName) ||
          imports.outbound.some(o => o.target === defFile || defScenes.has(o.target)) ||
          (defClassName && new RegExp('\\b' + escapeRegExp(defClassName) + '\\b').test(masked))
        )
      : false;
    const fileExtendsTarget = defFile
      ? (imports.extendsTarget === defFile || (defClassName && imports.extendsClass === defClassName))
      : false;

    const seenKeys = new Set();
    const pushCall = entry => {
      const key = `${entry.line}:${entry.col}:${entry.matchKind}`;
      if (seenKeys.has(key)) return;
      seenKeys.add(key);
      rawCalls.push({
        file: repoPath,
        scope,
        line: entry.line,
        col: entry.col,
        matchKind: entry.matchKind,
        viaAlias: entry.viaAlias || null,
        receiver: entry.receiver || null,
        resolvedFile: entry.resolvedFile || null,
        snippet: rawLines[entry.line - 1].trim(),
        _fileDepsTarget: fileDepsTarget,
        _fileExtendsTarget: fileExtendsTarget,
      });
    };

    // Pass A: Direct / alias / member / signal calls on identifier `symbol` in masked code.
    symRe.lastIndex = 0;
    let m;
    while ((m = symRe.exec(masked))) {
      const idx = m.index;
      const end = idx + symbol.length;
      const line = lineAtOffset(lineStarts, idx);
      const col = idx - lineStarts[line - 1] + 1;

      // Skip declaration lines defining this exact symbol.
      if (defLineSet.has(line)) {
        const beforeDef = masked.slice(lineStarts[line - 1], idx).trim();
        const strippedBefore = stripInlineAnnotations(beforeDef);
        if (/^(?:static[ \t]+)?(?:func|class|class_name|signal|enum|const|static[ \t]+var)$/.test(strippedBefore)) {
          continue;
        }
      }

      const after = masked.slice(end, Math.min(masked.length, end + 64));
      const before = masked.slice(lineStarts[line - 1], idx);

      // Check receiver before symbol (if preceded by `.`)
      let dotIdx = -1;
      const dotM = /\.[ \t]*$/.exec(before);
      if (dotM) dotIdx = lineStarts[line - 1] + dotM.index;

      let receiver = null;
      let viaAlias = null;
      let resolvedFile = null;
      let isInlineLoad = false;

      if (dotIdx >= 0) {
        const inlineTarget = findInlinePreloadBeforeDot(code, masked, dotIdx, rel);
        if (inlineTarget) {
          isInlineLoad = true;
          resolvedFile = inlineTarget;
        } else {
          const beforeDot = masked.slice(lineStarts[line - 1], dotIdx);
          const recM = /([A-Za-z_][A-Za-z0-9_]*)[ \t]*$/.exec(beforeDot);
          if (recM) {
            receiver = recM[1];
            const aliasTarget = resolveAliasAtLine(imports.aliasBindings, receiver, line);
            if (aliasTarget) {
              viaAlias = receiver;
              resolvedFile = aliasTarget;
            } else if (receiver === 'self') {
              resolvedFile = repoPath;
            } else if (classToFile.has(receiver)) {
              resolvedFile = classToFile.get(receiver);
            }
          }
        }
      }

      // Case 1: signal method `.emit(`, `.connect(`, `.disconnect(`, `.is_connected(`
      const sigM = /^[ \t]*\.[ \t]*(emit|connect|disconnect|is_connected)[ \t]*\(/.exec(after);
      if (sigM) {
        pushCall({
          line,
          col,
          matchKind: 'signal_' + sigM[1],
          viaAlias,
          receiver,
          resolvedFile: resolvedFile || (dotIdx < 0 ? repoPath : null),
        });
        continue;
      }

      // Case 2: call `symbol(`
      if (/^[ \t]*\(/.test(after)) {
        let matchKind = 'direct';
        if (isInlineLoad) {
          matchKind = 'inline_load';
        } else if (viaAlias) {
          matchKind = 'preload_alias';
        } else if (receiver && classToFile.has(receiver)) {
          matchKind = 'class_name';
        } else if (receiver && receiver !== 'self') {
          matchKind = 'member_call';
        } else if (dotIdx >= 0 && !receiver) {
          matchKind = 'member_call';
        }
        pushCall({
          line,
          col,
          matchKind,
          viaAlias,
          receiver,
          resolvedFile: resolvedFile || (matchKind === 'direct' ? repoPath : null),
        });
        continue;
      }

      // Case 3: `await symbol` or `await obj.symbol` (signal await)
      if (/\bawait[ \t]+(?:[A-Za-z_][A-Za-z0-9_.]*\.[ \t]*)?$/.test(before)) {
        pushCall({
          line,
          col,
          matchKind: 'signal_await',
          viaAlias,
          receiver,
          resolvedFile: resolvedFile || (dotIdx < 0 ? repoPath : null),
        });
      }
    }

    // Pass B: String-based `has_method("symbol")`, `emit_signal("symbol")`, `connect("symbol")`, `call("symbol")`, `Callable(obj, "symbol")`
    const reflectRe = /\b(has_method|emit_signal|connect|disconnect|is_connected|call|call_deferred|callv|Callable)\s*\(/g;
    for (const rm of masked.matchAll(reflectRe)) {
      const fnName = rm[1];
      const openIdx = rm.index + rm[0].length - 1;
      const args = callArgs(views, openIdx);
      if (!args) continue;
      const parts = splitTopLevelArgs(args.code, args.masked);
      const targetArgIdx = fnName === 'Callable' ? 1 : 0;
      if (parts.length <= targetArgIdx) continue;
      const lit = extractFirstStringLiteral(parts[targetArgIdx]);
      if (lit !== symbol) continue;

      const line = lineAtOffset(lineStarts, rm.index);
      const col = rm.index - lineStarts[line - 1] + 1;
      const before = masked.slice(lineStarts[line - 1], rm.index);
      const recM = /([A-Za-z_][A-Za-z0-9_]*)[ \t]*\.[ \t]*$/.exec(before);
      const receiver = recM ? recM[1] : null;
      let viaAlias = null;
      let resolvedFile = null;
      if (receiver) {
        const aliasTarget = resolveAliasAtLine(imports.aliasBindings, receiver, line);
        if (aliasTarget) {
          viaAlias = receiver;
          resolvedFile = aliasTarget;
        } else if (receiver === 'self') {
          resolvedFile = repoPath;
        } else if (classToFile.has(receiver)) {
          resolvedFile = classToFile.get(receiver);
        }
      }

      let matchKind = 'dynamic_call';
      if (fnName === 'has_method') matchKind = 'has_method';
      else if (fnName === 'emit_signal') matchKind = 'signal_emit';
      else if (fnName === 'connect') matchKind = 'signal_connect';
      else if (fnName === 'disconnect') matchKind = 'signal_disconnect';
      else if (fnName === 'is_connected') matchKind = 'signal_is_connected';

      pushCall({ line, col, matchKind, viaAlias, receiver, resolvedFile });
    }
  }

  // Apply --file <def-file> disambiguation when requested.
  const isUniqueProdDef = defFile ? (prodDefFiles.size === 1 && prodDefFiles.has(defFile)) : false;
  const allowUnlinkedDuckTyped = isUniqueProdDef && !GODOT_COMMON_BUILTINS.has(symbol);
  const filtered = [];
  for (const c of rawCalls) {
    if (defFile) {
      if (c.resolvedFile && c.resolvedFile !== defFile) {
        // Known to resolve to a different script (unless it's a bare/self call in a subclass extending defFile).
        if (!(c.file !== defFile && c._fileExtendsTarget && c.resolvedFile === c.file)) {
          continue;
        }
      }
      const keep =
        c.file === defFile ||
        c.resolvedFile === defFile ||
        c._fileExtendsTarget ||
        (c.matchKind !== 'direct' && (
          c._fileDepsTarget ||
          allowUnlinkedDuckTyped ||
          (c.matchKind === 'has_method' && !GODOT_COMMON_BUILTINS.has(symbol))
        ));
      if (!keep) continue;
    }
    const { _fileDepsTarget, _fileExtendsTarget, ...clean } = c;
    filtered.push(clean);
  }

  filtered.sort((a, b) => {
    if (a.scope !== b.scope) return a.scope === 'prod' ? -1 : 1;
    if (a.file !== b.file) return a.file < b.file ? -1 : 1;
    if (a.line !== b.line) return a.line - b.line;
    return a.col - b.col;
  });

  const prod = filtered.filter(c => c.scope === 'prod');
  const test = filtered.filter(c => c.scope === 'test');

  return {
    command: 'callers',
    symbol,
    defFile,
    prod,
    test,
    total: filtered.length,
    scannedFiles: gdFiles.length,
    elapsedMs: Date.now() - t0,
  };
}

function formatCallers(res) {
  const lines = [];
  const scopeNote = res.defFile ? ` (def: ${res.defFile})` : '';
  lines.push(`callers ${res.symbol}${scopeNote}: ${res.prod.length} prod, ${res.test.length} test (${res.elapsedMs} ms)`);
  for (const [label, list] of [['prod', res.prod], ['test', res.test]]) {
    lines.push(`  [${label}] (${list.length})`);
    for (const c of list) {
      const via = c.viaAlias ? ` via ${c.viaAlias}->${c.resolvedFile}` : (c.resolvedFile && c.resolvedFile !== c.file ? ` -> ${c.resolvedFile}` : '');
      lines.push(`    ${c.file}:${c.line} [${c.matchKind}${via}] ${c.snippet}`);
    }
  }
  return lines.join('\n');
}

// =========================================================================
// Subcommand 4: deps <file>
// =========================================================================
// One read of godot/ for any number of targets.
function loadGraph(godotDir) {
  const allFiles = walkGodotFiles(godotDir, new Set(['.gd', '.tscn']));
  const sources = new Map();
  const classToFile = new Map();
  for (const rel of allFiles.filter(f => f.endsWith('.gd'))) {
    let src;
    try {
      src = fs.readFileSync(path.join(godotDir, rel), 'utf8');
    } catch {
      continue;
    }
    sources.set('godot/' + rel, src);
    if (src.includes('class_name')) {
      const m = CLASS_NAME_RE.exec(scanGdScript(src).masked);
      if (m) classToFile.set(m[1], 'godot/' + rel);
    }
  }
  const scenes = buildSceneScriptMap(godotDir, allFiles.filter(f => f.endsWith('.tscn')));
  return { allFiles, sources, classToFile, ...scenes };
}

function computeDeps(repoPath, root, { graph = null } = {}) {
  const godotDir = requireGodotDir(root);
  const absPath = path.join(root, repoPath);
  if (!fs.existsSync(absPath)) {
    throw new Error('File not found: ' + repoPath);
  }
  const allFiles = graph ? graph.allFiles : walkGodotFiles(godotDir, new Set(['.gd', '.tscn']));
  const gdFiles = allFiles.filter(f => f.endsWith('.gd'));
  const tscnFiles = allFiles.filter(f => f.endsWith('.tscn'));

  // Parse target file first so we know its own class_name immediately.
  const src = fs.readFileSync(absPath, 'utf8');
  const views = scanGdScript(src);
  const imports = extractFileImportsAndAliases(repoPath, views);
  const targetClassM = CLASS_NAME_RE.exec(views.masked);
  const targetClassName = targetClassM ? targetClassM[1] : null;
  const targetBasename = path.posix.basename(repoPath);

  // Inbound scenes referencing target file
  const { scriptToScenes } = graph || buildSceneScriptMap(godotDir, tscnFiles, targetBasename);
  const targetScenes = [...(scriptToScenes.get(repoPath) || [])].sort();
  const targetSceneSet = new Set(targetScenes);
  const targetSceneBasenames = targetScenes.map(s => path.posix.basename(s));

  // Single pass over all .gd files: gather class_name definitions AND compute inbound dependents together.
  const classToFile = new Map();
  if (targetClassName) classToFile.set(targetClassName, repoPath);
  const targetClassRe = targetClassName ? new RegExp('\\b' + escapeRegExp(targetClassName) + '\\b') : null;
  const inboundProd = [];
  const inboundTest = [];

  for (const rel of gdFiles) {
    const otherRepo = 'godot/' + rel;
    if (otherRepo === repoPath) continue;
    let otherSrc;
    try {
      otherSrc = graph ? graph.sources.get(otherRepo) : fs.readFileSync(path.join(godotDir, rel), 'utf8');
    } catch {
      continue;
    }
    if (otherSrc === undefined) continue;

    let otherViews = null;
    if (otherSrc.includes('class_name')) {
      otherViews = scanGdScript(otherSrc);
      const cm = CLASS_NAME_RE.exec(otherViews.masked);
      if (cm) classToFile.set(cm[1], otherRepo);
    }

    // Lossless fast pre-filter: file must mention target basename, target class_name, or an attaching .tscn basename.
    const maybePath = otherSrc.includes(targetBasename) ||
      targetSceneBasenames.some(sb => otherSrc.includes(sb));
    const maybeClass = Boolean(targetClassName && otherSrc.includes(targetClassName));
    if (!maybePath && !maybeClass) continue;

    const { kinds, aliases, lines, viaScenes } = maybePath
      ? scanInboundImportsFast(otherRepo, otherSrc, repoPath, targetSceneSet)
      : { kinds: new Set(), aliases: new Set(), lines: [], viaScenes: new Set() };

    if (maybeClass) {
      if (!otherViews) otherViews = scanGdScript(otherSrc);
      const extClassM = /^[ \t]*extends[ \t]+([A-Za-z_][A-Za-z0-9_]*)\b/m.exec(otherViews.masked);
      if (extClassM && extClassM[1] === targetClassName) {
        kinds.add('extends_class_name');
      } else if (targetClassRe && targetClassRe.test(otherViews.masked)) {
        kinds.add('class_name');
      }
    }

    if (!kinds.size) continue;
    const entry = {
      file: otherRepo,
      kinds: [...kinds].sort(),
      aliases: [...aliases].sort(),
      lines: lines.sort((a, b) => a - b),
      ...(viaScenes.size ? { viaScenes: [...viaScenes].sort() } : {}),
    };
    if (isTestFile(otherRepo)) inboundTest.push(entry);
    else inboundProd.push(entry);
  }

  // Outbound edges from target file (now with complete classToFile populated)
  const outboundMap = new Map(); // target -> { target, kinds: Set, aliases: Set, lines: [] }
  const addOut = (target, kind, alias, line) => {
    if (!target || target === repoPath) return;
    let rec = outboundMap.get(target);
    if (!rec) {
      rec = { target, kinds: new Set(), aliases: new Set(), lines: [] };
      outboundMap.set(target, rec);
    }
    rec.kinds.add(kind);
    if (alias) rec.aliases.add(alias);
    if (line && !rec.lines.includes(line)) rec.lines.push(line);
  };

  for (const o of imports.outbound) {
    addOut(o.target, o.kind, o.alias, o.line);
  }
  if (imports.extendsClass && classToFile.has(imports.extendsClass)) {
    addOut(classToFile.get(imports.extendsClass), 'extends_class_name', imports.extendsClass, null);
  }
  if (classToFile.size) {
    for (const [cn, cnFile] of classToFile.entries()) {
      if (cnFile === repoPath) continue;
      if (new RegExp('\\b' + escapeRegExp(cn) + '\\b').test(views.masked)) {
        addOut(cnFile, 'class_name', cn, null);
      }
    }
  }

  const outbound = [...outboundMap.values()]
    .map(r => ({
      target: r.target,
      kinds: [...r.kinds].sort(),
      aliases: [...r.aliases].sort(),
      lines: r.lines.sort((a, b) => a - b),
    }))
    .sort((a, b) => (a.target < b.target ? -1 : a.target > b.target ? 1 : 0));

  inboundProd.sort((a, b) => (a.file < b.file ? -1 : a.file > b.file ? 1 : 0));
  inboundTest.sort((a, b) => (a.file < b.file ? -1 : a.file > b.file ? 1 : 0));

  return {
    file: repoPath,
    className: targetClassName,
    extends: imports.extendsTarget || imports.extendsClass || null,
    outbound,
    inbound: {
      prod: inboundProd,
      test: inboundTest,
      scenes: targetScenes,
    },
    scannedFiles: allFiles.length,
  };
}

// Build a file-only index compatible with select_local_checks.selectLocalChecks() using already-read sources
// (skips unused diff-hunk tokenization and avoids a redundant second walk of godot/).
function buildFileOnlyCheckIndex(godotDir, scriptSources, sceneToScripts, classToFile) {
  const checks = selectChecks.parseHeadlessChecks(godotDir);
  const times = selectChecks.parseCheckTimes(godotDir);

  const refsCache = new Map();
  const getRefs = repoPath => {
    if (refsCache.has(repoPath)) return refsCache.get(repoPath);
    const src = scriptSources.get(repoPath);
    const refs = new Set();
    if (src) {
      const rel = repoPath.startsWith('godot/') ? repoPath.slice('godot/'.length) : repoPath;
      CHECK_REF_RE.lastIndex = 0;
      let m;
      while ((m = CHECK_REF_RE.exec(src))) {
        if (!m[2]) continue;
        const resolved = resolveRef(rel, m[2]);
        if (resolved) refs.add(resolved);
      }
      for (const tm of src.matchAll(/(["'])\.\.\/(tools\/[^"'\r\n]+)\1/g)) {
        refs.add(normalizePosix(tm[2]));
      }
      for (const ref of [...refs]) {
        if (ref.endsWith('.tscn') && sceneToScripts.has(ref)) {
          for (const s of sceneToScripts.get(ref)) refs.add(s);
        }
      }
      if (classToFile.size) {
        for (const im of src.matchAll(CHECK_IDENT_RE)) {
          const target = classToFile.get(im[0]);
          if (target && target !== repoPath) refs.add(target);
        }
      }
    }
    refsCache.set(repoPath, refs);
    return refs;
  };

  const checkByName = new Map();
  const checkByPath = new Map();
  const directRefDf = new Map();
  const checkRecords = checks.map((c, idx) => {
    const directDeps = new Set(getRefs(c.repoPath));
    directDeps.delete(c.repoPath);
    for (const dep of directDeps) {
      directRefDf.set(dep, (directRefDf.get(dep) || 0) + 1);
    }
    const rec = {
      idx,
      ...c,
      seconds: times.get(c.name) ?? CHECK_DEFAULT_SEC,
      directDeps,
      hop2Deps: new Map(),
    };
    checkByName.set(c.name, rec);
    checkByPath.set(c.repoPath, rec);
    return rec;
  });

  for (const rec of checkRecords) {
    for (const mid of rec.directDeps) {
      if ((directRefDf.get(mid) || 0) > CHECK_HUB_FANOUT_LIMIT) continue;
      if (!scriptSources.has(mid)) continue;
      for (const target of getRefs(mid)) {
        if (target === rec.repoPath || rec.directDeps.has(target)) continue;
        if (!rec.hop2Deps.has(target)) rec.hop2Deps.set(target, mid);
      }
    }
  }

  return {
    checks: checkRecords,
    checkByName,
    checkByPath,
    directRefDf,
    tokenDf: new Map(),
    literalDf: new Map(),
    tokenToTests: new Map(),
    literalToTests: new Map(),
  };
}

function runDeps(fileArg, { root = DEFAULT_ROOT } = {}) {
  const t0 = Date.now();
  const repoPath = normalizeGodotFileArg(fileArg, root);
  const data = computeDeps(repoPath, root);
  return {
    command: 'deps',
    ...data,
    elapsedMs: Date.now() - t0,
  };
}

function formatDeps(res) {
  const lines = [];
  lines.push(`deps ${res.file} (outbound: ${res.outbound.length}, inbound: ${res.inbound.prod.length} prod, ${res.inbound.test.length} test, ${res.inbound.scenes.length} scenes; ${res.elapsedMs} ms)`);
  lines.push(`  [outbound] (${res.outbound.length})`);
  for (const o of res.outbound) {
    const aliasStr = o.aliases.length ? ` as ${o.aliases.join(',')}` : '';
    const lineStr = o.lines.length ? ` L${o.lines.join(',')}` : '';
    lines.push(`    ${o.target} [${o.kinds.join(',')}]${aliasStr}${lineStr}`);
  }
  if (res.inbound.scenes.length) {
    lines.push(`  [inbound:scenes] (${res.inbound.scenes.length})`);
    for (const s of res.inbound.scenes) lines.push(`    ${s}`);
  }
  for (const [label, list] of [['inbound:prod', res.inbound.prod], ['inbound:test', res.inbound.test]]) {
    lines.push(`  [${label}] (${list.length})`);
    for (const i of list) {
      const aliasStr = i.aliases.length ? ` as ${i.aliases.join(',')}` : '';
      const viaStr = i.viaScenes ? ` via ${i.viaScenes.join(',')}` : '';
      lines.push(`    ${i.file} [${i.kinds.join(',')}]${aliasStr}${viaStr}`);
    }
  }
  return lines.join('\n');
}

// =========================================================================
// Subcommand 5: impact <file...> [--base <ref>] [--checks]
// =========================================================================
function parseSourceTextBaseline(root, targetRepoPath) {
  const testFile = path.join(root, 'contrib/opus/tools/source_text_4084_tests.js');
  if (!fs.existsSync(testFile)) return { available: false, matches: [] };
  const src = fs.readFileSync(testFile, 'utf8');
  const startM = /const\s+BASELINE\s*=\s*\{/.exec(src);
  if (!startM) return { available: false, matches: [] };
  let depth = 0;
  let endIdx = -1;
  for (let i = startM.index + startM[0].length - 1; i < src.length; i++) {
    if (src[i] === '{') depth++;
    else if (src[i] === '}' && --depth === 0) {
      endIdx = i;
      break;
    }
  }
  if (endIdx < 0) return { available: false, matches: [] };
  const body = src.slice(startM.index + startM[0].length, endIdx).replace(/\/\/[^\r\n]*/g, '');
  const targetRel = targetRepoPath.startsWith('godot/') ? targetRepoPath.slice('godot/'.length) : targetRepoPath;

  const matches = [];
  const entryRe = /(['"])([^'"]+)\1\s*:\s*\[([^\]]*)\]/g;
  for (const m of body.matchAll(entryRe)) {
    const checkFile = m[2];
    const targets = [...m[3].matchAll(/(['"])([^'"]+)\1/g)].map(t => t[2]);
    for (const pattern of targets) {
      if (pattern === targetRel) {
        matches.push({ check: checkFile, pattern, wildcard: false });
      } else if (pattern.includes('%s')) {
        const re = new RegExp('^' + escapeRegExp(pattern).replace(/%s/g, '[^/]+') + '$');
        if (re.test(targetRel)) {
          matches.push({ check: checkFile, pattern, wildcard: true });
        }
      }
    }
  }
  matches.sort((a, b) => (a.check < b.check ? -1 : a.check > b.check ? 1 : 0));
  return { available: true, matches };
}

function inspectStaticCachesAndGpu(root, targetRepoPath) {
  const resPath = toResPath(targetRepoPath);
  const scPath = path.join(root, 'godot/render/static_caches.gd');
  let registered = false;
  let staticCachesLine = null;
  let staticCachesAvailable = false;

  if (fs.existsSync(scPath)) {
    staticCachesAvailable = true;
    const scSrc = fs.readFileSync(scPath, 'utf8');
    const views = scanGdScript(scSrc);
    const blockM = /const[ \t]+SCRIPTS[ \t]*:?=[ \t]*\[/.exec(views.masked);
    if (blockM) {
      const openIdx = blockM.index + blockM[0].length - 1;
      let closeIdx = -1;
      for (let i = openIdx; i < views.masked.length; i++) {
        if (views.masked[i] === ']') {
          closeIdx = i;
          break;
        }
      }
      if (closeIdx > openIdx) {
        const blockCode = views.code.slice(openIdx, closeIdx + 1);
        for (const m of blockCode.matchAll(/["'](res:\/\/[^"']+)["']/g)) {
          if (m[1] === resPath) {
            registered = true;
            staticCachesLine = lineAtOffset(views.lineStarts, openIdx + m.index);
            break;
          }
        }
      }
    }
  }

  // Inspect target file itself for static var / clear_static()
  const targetAbs = path.join(root, targetRepoPath);
  let staticVarCount = 0;
  let notGpuTaggedCount = 0;
  let hasClearStatic = false;
  if (fs.existsSync(targetAbs)) {
    const src = fs.readFileSync(targetAbs, 'utf8');
    const views = scanGdScript(src);
    const rawLines = views.src.split('\n');
    const maskedLines = views.masked.split('\n');
    for (let i = 0; i < rawLines.length; i++) {
      if (views.lineInString[i] === 1) continue;
      if (/^[ \t]*static[ \t]+var[ \t]+\w+/.test(maskedLines[i])) {
        staticVarCount++;
        if (/#\s*not GPU:\s*\S/.test(rawLines[i])) notGpuTaggedCount++;
      }
      if (/^[ \t]*static[ \t]+func[ \t]+clear_static[ \t]*\(/.test(maskedLines[i])) {
        hasClearStatic = true;
      }
    }
  }

  // Check if gpu_statics_tests.js explicitly inspects this file (e.g. quit paths in main.gd / battle.gd)
  const gpuTestPath = path.join(root, 'contrib/opus/tools/gpu_statics_tests.js');
  let gpuStaticsDirectCheck = false;
  const relUnderGodot = targetRepoPath.startsWith('godot/') ? targetRepoPath.slice('godot/'.length) : targetRepoPath;
  if (fs.existsSync(gpuTestPath)) {
    const gSrc = fs.readFileSync(gpuTestPath, 'utf8');
    if (gSrc.includes(`'${relUnderGodot}'`) || gSrc.includes(`"${relUnderGodot}"`) || gSrc.includes(resPath)) {
      gpuStaticsDirectCheck = true;
    }
  }

  return {
    available: staticCachesAvailable,
    registered,
    staticCachesLine,
    hasClearStatic,
    staticVarCount,
    notGpuTaggedCount,
    untaggedStaticVarCount: staticVarCount - notGpuTaggedCount,
    gpuStaticsChecked: registered || staticVarCount > 0 || gpuStaticsDirectCheck,
    gpuStaticsDirectCheck,
  };
}

function inspectAuthoredFxAllow(root, targetRepoPath) {
  const allowPath = path.join(root, 'contrib/opus/tools/authored_fx_allow.json');
  if (!fs.existsSync(allowPath)) return { available: false, listed: false, count: 0, entries: [] };
  let rows;
  try {
    rows = JSON.parse(fs.readFileSync(allowPath, 'utf8'));
  } catch {
    return { available: false, listed: false, count: 0, entries: [] };
  }
  const entries = (Array.isArray(rows) ? rows : [])
    .filter(r => normalizePosix(r.file) === targetRepoPath)
    .map(r => ({
      function: r.function || null,
      shader: r.shader || null,
      issue: r.issue || null,
      shapes: r.shapes || {},
    }));
  return {
    available: true,
    listed: entries.length > 0,
    count: entries.length,
    entries,
  };
}

function inspectCutCacheCode(root, targetRepoPath) {
  const cachePath = path.join(root, 'godot/fx/fx_death_cut_cache.gd');
  const resPath = toResPath(targetRepoPath);
  if (!fs.existsSync(cachePath)) return { available: false, listed: false, line: null };
  const src = fs.readFileSync(cachePath, 'utf8');
  const views = scanGdScript(src);
  const m = /const[ \t]+CODE[ \t]*:?=[ \t]*\[/.exec(views.masked);
  if (!m) return { available: true, listed: false, line: null };
  const openIdx = m.index + m[0].length - 1;
  let closeIdx = -1;
  for (let i = openIdx; i < views.masked.length; i++) {
    if (views.masked[i] === ']') {
      closeIdx = i;
      break;
    }
  }
  if (closeIdx < 0) return { available: true, listed: false, line: null };
  const blockCode = views.code.slice(openIdx, closeIdx + 1);
  for (const sm of blockCode.matchAll(/["'](res:\/\/[^"']+)["']/g)) {
    if (sm[1] === resPath) {
      return {
        available: true,
        listed: true,
        line: lineAtOffset(views.lineStarts, openIdx + sm.index),
      };
    }
  }
  return { available: true, listed: false, line: null };
}

function inspectBuildAssetsShaders(root, targetRepoPath) {
  const baPath = path.join(root, 'godot/render/build_assets.gd');
  const resPath = toResPath(targetRepoPath);
  if (!fs.existsSync(baPath)) return { available: false, discovered: false, lines: [], via: [] };
  const src = fs.readFileSync(baPath, 'utf8');
  const views = scanGdScript(src);
  const rawLines = views.src.split('\n');
  const codeLines = views.code.split('\n');
  const maskedLines = views.masked.split('\n');

  // Collect top-level preload aliases in build_assets.gd
  const topAliases = new Map(); // alias -> { target, line }
  for (let i = 0; i < rawLines.length; i++) {
    if (views.lineInString[i] === 1 || lineIndent(rawLines[i]) !== 0) continue;
    const decl = matchDeclaration(maskedLines[i].trim());
    if (decl && decl.kind === 'const') {
      const pre = extractPreloadFromConst(codeLines[i], maskedLines[i], 'render/build_assets.gd');
      if (pre && pre.target) topAliases.set(decl.name, { target: pre.target, line: i + 1 });
    }
  }

  // Locate collect_production_shaders() body range
  let fnStart = -1;
  let fnEnd = -1;
  for (let i = 0; i < rawLines.length; i++) {
    if (views.lineInString[i] === 1 || lineIndent(rawLines[i]) !== 0) continue;
    const decl = matchDeclaration(maskedLines[i].trim());
    if (decl && (decl.kind === 'static func' || decl.kind === 'func') && decl.name === 'collect_production_shaders') {
      const { endIdx } = findBlockEnd(rawLines, maskedLines, views.lineInString, i, 0, decl);
      fnStart = i;
      fnEnd = endIdx;
      break;
    }
  }
  if (fnStart < 0) return { available: true, discovered: false, lines: [], via: [] };

  const fnStartOff = views.lineStarts[fnStart];
  const fnEndOff = fnEnd + 1 < views.lineStarts.length ? views.lineStarts[fnEnd + 1] : views.src.length;
  const fnMasked = views.masked.slice(fnStartOff, fnEndOff);

  const lines = [];
  const via = [];

  // 1. Direct load("res://...") / preload("res://...") inside collect_production_shaders()
  for (const lm of fnMasked.matchAll(/\b(?:load|preload)[ \t]*\(/g)) {
    const absOpen = fnStartOff + lm.index + lm[0].length - 1;
    const args = callArgs(views, absOpen);
    if (!args) continue;
    const firstArg = args.code.split(',')[0].trim();
    const sm = /^r?(["'])([^"'\r\n]+)\1$/.exec(firstArg);
    if (!sm) continue;
    const resolved = resolveRef('render/build_assets.gd', sm[2]);
    if (resolved === targetRepoPath || sm[2] === resPath) {
      const ln = lineAtOffset(views.lineStarts, fnStartOff + lm.index);
      if (!lines.includes(ln)) lines.push(ln);
      if (!via.includes('collect_production_shaders:load')) via.push('collect_production_shaders:load');
    }
  }

  // 2. Top-level preload alias referenced inside collect_production_shaders()
  for (const [alias, info] of topAliases.entries()) {
    if (info.target !== targetRepoPath) continue;
    if (new RegExp('\\b' + escapeRegExp(alias) + '\\b').test(fnMasked)) {
      if (!lines.includes(info.line)) lines.push(info.line);
      const tag = `collect_production_shaders:alias(${alias})`;
      if (!via.includes(tag)) via.push(tag);
    }
  }

  lines.sort((a, b) => a - b);
  return {
    available: true,
    discovered: lines.length > 0,
    lines,
    via,
  };
}

// One selection for files with a diff and files without. In a call that has a diff, the selector drops a word-matched anchor
// of every file the diff does not show. So rank those files by name as well, merge both lists uncapped, and cap them once.
function selectMixedChecks(files, byName, diffText, godotDir, index) {
  const uncapped = { godotDir, index, maxChecks: Infinity, budgetSec: 0 };
  const withDiff = selectChecks.selectLocalChecks({ ...uncapped, files, diffText });
  const rows = new Map(withDiff.selected.map(c => [c.path, c]));
  for (const c of selectChecks.selectLocalChecks({ ...uncapped, files: byName }).selected) {
    const row = rows.get(c.path);
    const seen = new Set((row ? row.reasons : []).map(r => r.split('(')[0]));
    const anchors = c.reasons.filter(r => r.startsWith('anchor:') && !seen.has(r.split('(')[0]));
    if (!row) rows.set(c.path, c);
    else if (anchors.length) rows.set(c.path, { ...row, score: Math.max(row.score, c.score), reasons: [...row.reasons, ...anchors] });
  }
  const ranked = [...rows.values()].sort((a, b) => b.direct - a.direct || b.score - a.score || a.seconds - b.seconds ||
    (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));

  // The selector's own default limits: edited tests and anchors may run longer than the budget, up to the required cap.
  const { DEFAULT_MAX_CHECKS: most, DEFAULT_BUDGET_SEC: budget, DEFAULT_REQUIRED_SINGLE_CAP_SEC: requiredCap, DEFAULT_JOBS: jobs } = selectChecks;
  const selected = [];
  const deferredRequired = [];
  let cpuSec = 0;
  for (const c of ranked) {
    const required = c.direct || c.reasons.some(r => r.startsWith('anchor:'));
    let reason = '';
    if (selected.length >= most) reason = 'max-checks';
    else if (c.seconds > (required ? Math.max(budget, requiredCap) : budget) || cpuSec + c.seconds > budget * jobs) reason = 'budget';
    if (!reason) {
      selected.push(c);
      cpuSec += c.seconds;
    } else if (required) deferredRequired.push({ ...c, reason });
  }
  return {
    selected,
    deferredRequired,
    totalRegistered: withDiff.totalRegistered,
    matchedCandidates: ranked.length,
    skippedCandidates: ranked.length - selected.length,
    estimatedWallSec: Math.ceil(Math.max(0, cpuSec / jobs, ...selected.map(c => c.seconds))),
  };
}

// Reuse tools/ci/select_local_checks.js for relevant headless Godot checks
function selectImpactChecks(files, byName, diffText, godotDir, index) {
  const sel = diffText && byName.length
    ? selectMixedChecks(files, byName, diffText, godotDir, index)
    : selectChecks.selectLocalChecks({ files, diffText, godotDir, index });
  return {
    godotChecks: {
      available: true,
      selected: sel.selected.map(c => ({
        name: c.name,
        path: c.path,
        seconds: c.seconds,
        score: c.score,
        reasons: c.reasons,
      })),
      totalRegistered: sel.totalRegistered,
      matchedCandidates: sel.matchedCandidates,
      estimatedWallSec: sel.estimatedWallSec,
    },
    skippedCandidates: sel.skippedCandidates,
    // Edited tests and invariant anchors that the selector's 35-check cap or 60 s budget left out.
    omittedRequired: sel.deferredRequired.map(c => ({ name: c.name, path: c.path, seconds: c.seconds, reason: c.reason })),
  };
}

function mergeDependents(impacts, group) {
  const byFile = new Map();
  for (const impact of impacts) {
    for (const entry of impact.reverseDependents[group]) {
      const row = byFile.get(entry.file) || { kinds: new Set(), dependsOn: [] };
      for (const kind of entry.kinds) row.kinds.add(kind);
      row.dependsOn.push(impact.file);
      byFile.set(entry.file, row);
    }
  }
  return [...byFile.keys()].sort().map(file => ({
    file,
    kinds: [...byFile.get(file).kinds].sort(),
    dependsOn: byFile.get(file).dependsOn,
  }));
}

// One named file keeps the report shape it always had. Any other call gets one merged report with a part for each file.
// With a base, the diff also ranks the checks; without named files, the base's changed files are the targets.
function runImpact(fileArgs, { root = DEFAULT_ROOT, base = '', selectIndex = null } = {}) {
  const t0 = Date.now();
  const godotDir = requireGodotDir(root);
  const named = [...new Set([].concat(fileArgs).map(f => normalizeGodotFileArg(f, root)))];
  for (const file of named) {
    if (!fs.existsSync(path.join(root, file))) throw new Error('File not found: ' + file);
  }

  let files = named;
  let selectFiles = named;
  let byName = named;
  let diffText = '';
  if (base) {
    const changes = selectChecks.getGitChanges({ base, cwd: root });
    if (!named.length) {
      selectFiles = changes.files;
      files = changes.files.filter(f => GRAPH_FILE_RE.test(f) && fs.existsSync(path.join(root, f)));
    }
    // Unchanged and untracked files have no part in the diff.
    const shown = new Set([...changes.diffText.matchAll(/^diff --git a\/.+? b\/(.+?)\r?$/gm)].map(m => m[1]));
    byName = selectFiles.filter(f => !shown.has(f));
    if (byName.length < selectFiles.length) diffText = changes.diffText;
  }

  const graph = loadGraph(godotDir);
  let checks = {
    godotChecks: { available: false, selected: [], totalRegistered: 0, matchedCandidates: 0, estimatedWallSec: 0 },
    skippedCandidates: 0,
    omittedRequired: [],
  };
  if (fs.existsSync(path.join(godotDir, 'tools/ci/godot_checks.txt'))) {
    // Only the selector's own index can match the words of a diff.
    const index = selectIndex || (diffText
      ? selectChecks.buildIndex(godotDir)
      : buildFileOnlyCheckIndex(godotDir, graph.sources, graph.sceneToScripts, graph.classToFile));
    checks = selectImpactChecks(selectFiles, byName, diffText, godotDir, index);
  }

  const impacts = files.map(file => ({
    file,
    reverseDependents: computeDeps(file, root, { graph }).inbound,
    sourceTextChecks: parseSourceTextBaseline(root, file),
    staticCaches: inspectStaticCachesAndGpu(root, file),
    authoredFxAllow: inspectAuthoredFxAllow(root, file),
    cutCacheCode: inspectCutCacheCode(root, file),
    buildAssetsShaders: inspectBuildAssetsShaders(root, file),
  }));

  if (named.length === 1) {
    const { file, reverseDependents, ...facts } = impacts[0];
    const res = {
      command: 'impact',
      file,
      reverseDependents,
      godotChecks: checks.godotChecks,
      ...facts,
      elapsedMs: Date.now() - t0,
    };
    // Not part of the one-file JSON, which other tools read. The text report and stderr name these.
    Object.defineProperty(res, 'omittedRequired', { value: checks.omittedRequired });
    return res;
  }
  return {
    command: 'impact',
    files: selectFiles,
    reverseDependents: {
      prod: mergeDependents(impacts, 'prod'),
      test: mergeDependents(impacts, 'test'),
      scenes: [...new Set(impacts.flatMap(i => i.reverseDependents.scenes))].sort(),
    },
    godotChecks: { ...checks.godotChecks, skippedCandidates: checks.skippedCandidates },
    omittedRequired: checks.omittedRequired,
    impacts,
    elapsedMs: Date.now() - t0,
  };
}

function checkResPaths(res) {
  if (!res.godotChecks.available) throw new Error('godot_checks.txt not present under root');
  return res.godotChecks.selected.map(c => toResPath(c.path));
}

function formatOmitted(res) {
  return res.omittedRequired.map(c =>
    `OMITTED required check ${toResPath(c.path)} (${c.seconds}s, ${c.reason === 'max-checks' ? '35-check cap' : '60 s budget'}): run it on its own or leave it to CI`);
}

function formatImpact(res) {
  const lines = [];
  lines.push(`impact ${res.file || res.files.length + ' files'} (${res.elapsedMs} ms)`);
  lines.push(`  Reverse dependents: ${res.reverseDependents.prod.length} prod, ${res.reverseDependents.test.length} test, ${res.reverseDependents.scenes.length} scenes`);
  if (res.reverseDependents.scenes.length) {
    lines.push(`    scenes: ${res.reverseDependents.scenes.join(', ')}`);
  }
  for (const p of res.reverseDependents.prod.slice(0, 20)) {
    lines.push(`    [prod] ${p.file} [${p.kinds.join(',')}]`);
  }
  if (res.reverseDependents.prod.length > 20) {
    lines.push(`    ... +${res.reverseDependents.prod.length - 20} more prod dependents`);
  }
  for (const t of res.reverseDependents.test.slice(0, 15)) {
    lines.push(`    [test] ${t.file} [${t.kinds.join(',')}]`);
  }
  if (res.reverseDependents.test.length > 15) {
    lines.push(`    ... +${res.reverseDependents.test.length - 15} more test dependents`);
  }

  if (res.godotChecks.available) {
    lines.push(`  Relevant Godot checks (select_local_checks): ${res.godotChecks.selected.length} of ${res.godotChecks.totalRegistered} (~${res.godotChecks.estimatedWallSec}s est wall)`);
    for (const c of res.godotChecks.selected.slice(0, 15)) {
      lines.push(`    ${c.path} (${c.seconds}s, score=${c.score}) - ${c.reasons.join('; ')}`);
    }
    if (res.godotChecks.selected.length > 15) {
      lines.push(`    ... +${res.godotChecks.selected.length - 15} more checks`);
    }
  } else {
    lines.push('  Relevant Godot checks: (godot_checks.txt not present under root)');
  }
  for (const line of formatOmitted(res)) lines.push('    ' + line);

  if (!res.impacts) return lines.concat(formatFileFacts(res)).join('\n');
  for (const impact of res.impacts) lines.push(impact.file, ...formatFileFacts(impact));
  return lines.join('\n');
}

function formatFileFacts(res) {
  const lines = [];
  lines.push(`  Source-text pins (source_text_4084_tests.js): ${res.sourceTextChecks.matches.length}`);
  for (const m of res.sourceTextChecks.matches) {
    lines.push(`    ${m.check} (${m.pattern}${m.wildcard ? ', wildcard' : ''})`);
  }

  const sc = res.staticCaches;
  const scStatus = sc.registered ? `REGISTERED (static_caches.gd:${sc.staticCachesLine})` : 'not listed';
  const gpuExtra = sc.gpuStaticsDirectCheck ? ', direct quit/exit check in gpu_statics_tests.js' : '';
  lines.push(`  Static caches / gpu_statics_tests: ${scStatus}; clear_static=${sc.hasClearStatic}; static_vars=${sc.staticVarCount} (${sc.notGpuTaggedCount} tagged not GPU)${gpuExtra}`);

  const afx = res.authoredFxAllow;
  lines.push(`  authored_fx_allow.json: ${afx.listed ? `${afx.count} entries (${afx.entries.map(e => e.function || e.shader).join(', ')})` : 'not listed'}`);

  const cc = res.cutCacheCode;
  lines.push(`  CUT_CACHE.CODE (fx_death_cut_cache.gd): ${cc.listed ? `LISTED (L${cc.line})` : 'not listed'}`);

  const ba = res.buildAssetsShaders;
  lines.push(`  build_assets.gd shader discovery: ${ba.discovered ? `DISCOVERED (L${ba.lines.join(',')}; ${ba.via.join(', ')})` : 'not listed'}`);

  return lines;
}

// =========================================================================
// CLI entry point
// =========================================================================
function usage() {
  return [
    'Usage: node tools/ci/gd_graph.js <command> <target> [options]',
    '',
    'Commands:',
    '  outline <file>                  Top-level classes, signals, enums, consts (preload aliases), static vars, funcs',
    '  defs <symbol>                   Exact definitions across godot/',
    '  callers <symbol> [--file <f>]   Direct, preload-alias, signal (.emit/.connect), has_method callers (prod vs test)',
    '  deps <file>                     Outbound preload/load/extends/class_name and inbound reverse dependents',
    '  impact <file...>                1-call blast-radius report (dependents, Godot checks, source_text, static_caches, authored_fx, CUT_CACHE.CODE, build_assets shaders)',
    '',
    'Options:',
    '  --root <dir>                    Repo root to scan (default: current repo root)',
    '  --file <def-file>               Disambiguate callers targeting a specific definition file',
    '  --base <ref>                    impact: rank checks by the diff against this ref; with no file named, report on every changed file',
    '  --checks                        impact: print only the res:// check paths, one per line, for run_local_godot_check.ps1 -UseManifest -Checks',
    '  --json                          Output structured JSON',
    '  -h, --help                      Show this help text',
  ].join('\n');
}

function main(argv = process.argv.slice(2), print = console.log, printError = console.error) {
  const { values, positionals } = parseArgs({
    args: argv,
    allowPositionals: true,
    options: {
      root: { type: 'string' },
      file: { type: 'string' },
      base: { type: 'string' },
      checks: { type: 'boolean', default: false },
      json: { type: 'boolean', default: false },
      help: { type: 'boolean', short: 'h', default: false },
    },
  });

  if (values.help || !argv.length) {
    print(usage());
    return null;
  }

  if (!positionals.length) {
    throw new Error('Missing command. Expected one of: outline, defs, callers, deps, impact');
  }

  const [cmd, target, ...extra] = positionals;
  const validCommands = new Set(['outline', 'defs', 'callers', 'deps', 'impact']);
  if (!validCommands.has(cmd)) {
    throw new Error(`Unknown command "${cmd}". Expected one of: outline, defs, callers, deps, impact`);
  }
  if (cmd !== 'impact' && (values.base !== undefined || values.checks)) {
    throw new Error(`Options --base and --checks are only supported for "impact", not "${cmd}"`);
  }
  if (values.base !== undefined && !values.base.trim()) {
    throw new Error('Option --base requires a non-empty ref');
  }
  if (!target && !values.base) {
    throw new Error(`Missing target argument for "${cmd}". See --help.`);
  }
  if (extra.length && cmd !== 'impact') {
    throw new Error(`Unexpected extra positional argument(s) for "${cmd}": ${extra.join(' ')}`);
  }
  if (values.file !== undefined && cmd !== 'callers') {
    throw new Error(`Option --file is only supported for "callers", not "${cmd}"`);
  }
  if (values.file !== undefined && !values.file.trim()) {
    throw new Error('Option --file requires a non-empty path');
  }
  if (values.root !== undefined && !values.root.trim()) {
    throw new Error('Option --root requires a non-empty directory path');
  }

  const root = values.root ? path.resolve(values.root) : DEFAULT_ROOT;
  let result;
  let formatted;

  switch (cmd) {
    case 'outline':
      result = runOutline(target, { root });
      formatted = formatOutline(result);
      break;
    case 'defs':
      result = runDefs(target, { root });
      formatted = formatDefs(result);
      break;
    case 'callers':
      result = runCallers(target, { root, file: values.file || null });
      formatted = formatCallers(result);
      break;
    case 'deps':
      result = runDeps(target, { root });
      formatted = formatDeps(result);
      break;
    case 'impact':
      result = runImpact(target ? [target, ...extra] : [], { root, base: values.base });
      if (values.checks) {
        const checks = checkResPaths(result);
        if (values.json) {
          const { omittedRequired } = result;
          result = { command: 'impact', files: result.files || [result.file], checks, omittedRequired };
        } else {
          for (const line of checks) print(line);
          for (const line of formatOmitted(result)) printError(line);
          return result;
        }
      } else if (values.json && !result.files) {
        for (const line of formatOmitted(result)) printError(line);
      }
      formatted = values.json ? '' : formatImpact(result);
      break;
  }

  if (values.json) print(JSON.stringify(result, null, 2));
  else print(formatted);
  return result;
}

if (require.main === module) {
  try {
    main(process.argv.slice(2));
  } catch (err) {
    console.error('FAIL: ' + (err && err.message ? err.message : String(err)));
    process.exitCode = 1;
  }
}

module.exports = {
  DEFAULT_ROOT,
  scanGdScript,
  normalizeGodotFileArg,
  isTestFile,
  runOutline,
  runDefs,
  runCallers,
  runDeps,
  runImpact,
  formatOutline,
  formatDefs,
  formatCallers,
  formatDeps,
  formatImpact,
  main,
};
