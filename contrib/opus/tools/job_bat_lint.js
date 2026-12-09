#!/usr/bin/env node
'use strict';
// Issue 3513: pre-queue static and Windows PowerShell 5.1 lint for PC job bats.
// Prevents wasted GPU runs like FT3123R3 (Dec 9 2026, PC report #154), which held the RTX 5080 solo
// for 55 minutes before failing on:
//   1. rem PC_GPU_QUEUE=solo paired with look_bench.bat (look_bench refuses non-staged queue bookings);
//   2. an inline PowerShell summary script piping ConvertFrom-Json directly into ForEach-Object,
//      which throws "Cannot convert System.Object[] to System.Double" on Windows PowerShell 5.1.
// Also catches non-CRLF line endings (corrupts cmd.exe labels), parentheses in JW_STEP values,
// inline PowerShell / sibling .ps1 syntax errors (via Parser::ParseFile), and PS 7-only syntax.
//
// Usage:
//   node contrib/opus/tools/job_bat_lint.js                 (checks tracked tools/pc/jobs/*.bat and contrib/opus/pc/*/*.bat)
//   node contrib/opus/tools/job_bat_lint.js --file <path>   (pre-queue check on one or more staged job bats)
//   node contrib/opus/tools/job_bat_lint.js --file <path> --no-queue-header  (lint a standalone worker bat)
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const { queueSpec } = require(path.join(ROOT, 'tools/pc/gpu_queue.js'));
const soloStepsLint = require(path.join(ROOT, 'tools/pc/solo_steps_lint.js'));

const INFRA_BATS = new Set([
  'opus_job_head.bat',
  'job_wrap.bat',
  'tmo.bat',
  'look_bench.bat',
  'look_bench_import.bat',
  'relay_push.bat',
]);

const PS_PARSER_SCRIPT = `param([string]$List)
$ErrorActionPreference = 'Stop'
$n = 0
foreach ($f in (Get-Content -LiteralPath $List)) {
  if (-not $f) { continue }
  if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { throw "Missing script: $f" }
  $n++
  $tokens = $null
  $errors = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errors)
  foreach ($e in $errors) {
    "PARSE|$f|$($e.Extent.StartLineNumber)|$($e.Extent.StartColumnNumber)|$($e.Message)"
  }
}
"FILES|$n"
`;

function toPosix(p) {
  return String(p).replace(/\\/g, '/');
}

function displayName(filePath, root = ROOT) {
  const abs = path.resolve(filePath);
  const rel = path.relative(root, abs);
  if (rel && !rel.startsWith('..') && !path.isAbsolute(rel)) return toPosix(rel);
  return toPosix(abs);
}

function isBatComment(line) {
  return /^\s*@?(?:rem(?:\s|$)|::)/i.test(line);
}

function splitBatAndPolyglot(text) {
  const lines = String(text || '').split(/\r?\n/);
  const psIndex = lines.findIndex(line => /^\s*:powershell\s*$/i.test(line));
  return {
    lines,
    psIndex,
    batLines: psIndex >= 0 ? lines.slice(0, psIndex) : lines,
    psLines: psIndex >= 0 ? lines.slice(psIndex + 1) : [],
  };
}

// 1. Line endings and BOM: Windows cmd.exe requires CRLF throughout (bare LF or CR breaks :label offsets,
// and a UTF-8 BOM breaks line 1 of a .bat file).
function checkLineEndings(rawText, name) {
  const problems = [];
  if (rawText.startsWith('\uFEFF')) {
    problems.push(`${name}:1: UTF-8 BOM breaks cmd.exe on line 1; save .bat without BOM`);
  }
  let crlf = 0;
  let bareLf = 0;
  let bareCr = 0;
  let firstBadLine = 0;
  let lineNo = 1;
  for (let i = 0; i < rawText.length; i++) {
    const ch = rawText[i];
    if (ch === '\r') {
      if (rawText[i + 1] === '\n') {
        crlf++;
        i++;
      } else {
        bareCr++;
        if (!firstBadLine) firstBadLine = lineNo;
      }
      lineNo++;
    } else if (ch === '\n') {
      bareLf++;
      if (!firstBadLine) firstBadLine = lineNo;
      lineNo++;
    }
  }
  if (bareLf || bareCr) {
    const kind = crlf > 0 ? 'mixed line endings (CRLF and LF/CR)' : (bareLf > 0 ? 'LF-only line endings' : 'CR-only line endings');
    problems.push(`${name}:${firstBadLine}: ${kind}; Windows cmd.exe requires CRLF line endings`);
  }
  return problems;
}

// 2. Parentheses in JW_STEP=... values break cmd.exe if (...) blocks inside job_wrap.bat.
function checkJwStep(text, name) {
  const { batLines } = splitBatAndPolyglot(text);
  const problems = [];
  for (let i = 0; i < batLines.length; i++) {
    const line = batLines[i];
    if (isBatComment(line)) continue;
    // Match both quoted `set "JW_STEP=..."` and unquoted `set JW_STEP=...` across chained commands.
    const re = /(?:^|[&|(])\s*@?(?:if\s+.*?\s+)?set\s+(?:"JW_STEP=([^"]*)"|JW_STEP=([^&|<>]*))/gi;
    let m;
    while ((m = re.exec(line))) {
      let value;
      if (m[1] !== undefined) {
        value = m[1];
      } else {
        // For unquoted set JW_STEP=..., strip any trailing ')' that balances an opening '(' before `set`.
        const before = line.slice(0, m.index + (m[0].startsWith('(') ? 1 : 0));
        let openParens = 0;
        let inQuotes = false;
        for (let k = 0; k < before.length; k++) {
          if (before[k] === '"') inQuotes = !inQuotes;
          else if (!inQuotes && before[k] === '(') openParens++;
          else if (!inQuotes && before[k] === ')' && openParens > 0) openParens--;
        }
        let rawVal = m[2];
        if (openParens > 0) {
          // Stop at the closing ')' that closes the enclosing cmd block.
          let depth = 0;
          let cut = rawVal.length;
          for (let k = 0; k < rawVal.length; k++) {
            if (rawVal[k] === '(') depth++;
            else if (rawVal[k] === ')') {
              if (depth === 0) { cut = k; break; }
              depth--;
            }
          }
          rawVal = rawVal.slice(0, cut);
        }
        value = rawVal.trim();
      }
      if (/[()]/.test(value)) {
        problems.push(`${name}:${i + 1}: JW_STEP value must not contain parentheses: ${value}`);
      }
    }
  }
  return problems;
}

// 3. Detect look_bench capture invocations (look_bench.bat or look_bench.tscn, NOT look_bench_import.bat).
function findLookBenchRefs(text, name) {
  if (/(?:^|\/)tools\/pc\/jobs\/look_bench\.bat$/i.test(toPosix(name))) return [];
  const { batLines } = splitBatAndPolyglot(text);
  const refs = [];
  for (let i = 0; i < batLines.length; i++) {
    const line = batLines[i];
    if (isBatComment(line)) continue;
    if (/(?:^|[\s"'\\\/%]|%~dp0)look_bench\.bat(?=["'\s&|<>)]|$)/i.test(line) ||
        /(?:^|[\s"'\\\/:])look_bench\.tscn(?=["'\s&|<>)]|$)/i.test(line)) {
      refs.push({ line: i + 1, text: line.trim() });
    }
  }
  return refs;
}

// Collect simple bat variable assignments so literal/dp0 `call` targets can be resolved read-only.
function collectBatVars(batLines, batDir) {
  const vars = new Map();
  for (const line of batLines) {
    if (isBatComment(line)) continue;
    const assign = /^\s*@?set\s+"([A-Z0-9_]+)=([^"]*)"\s*$/i.exec(line) ||
      /^\s*@?set\s+([A-Z0-9_]+)=([^\s&|<>][^&|<>]*?)\s*$/i.exec(line);
    if (!assign) continue;
    const key = assign[1].toUpperCase();
    const val = assign[2].replace(/%~dp0/gi, batDir + path.sep);
    vars.set(key, val);
  }
  return vars;
}

function expandBatPath(rawTarget, batDir, vars) {
  let out = String(rawTarget || '').trim().replace(/^"(.*)"$/, '$1');
  if (!out || out.startsWith(':')) return '';
  out = out.replace(/%~dp0/gi, batDir + path.sep);
  out = out.replace(/%([A-Z0-9_]+)%/gi, (whole, name) => {
    const key = name.toUpperCase();
    return vars.has(key) ? vars.get(key) : whole;
  });
  if (/%[^%]+%/.test(out)) return '';
  return path.isAbsolute(out) ? path.normalize(out) : path.resolve(batDir, out);
}

function findCalledBats(text, filePath) {
  const { batLines } = splitBatAndPolyglot(text);
  const batDir = path.dirname(path.resolve(filePath));
  const vars = collectBatVars(batLines, batDir);
  const targets = [];
  const seen = new Set();
  for (const line of batLines) {
    if (isBatComment(line)) continue;
    const callRe = /\bcall\s+(?:"([^"]+\.bat)"|([^\s"&|<>)]+\.bat))(?=\s|[&|<>)]|$)/gi;
    let m;
    while ((m = callRe.exec(line))) {
      const resolved = expandBatPath(m[1] || m[2], batDir, vars);
      if (!resolved) continue;
      const base = path.basename(resolved).toLowerCase();
      if (INFRA_BATS.has(base)) continue;
      const key = resolved.toLowerCase();
      if (seen.has(key)) continue;
      try {
        if (fs.existsSync(resolved) && fs.statSync(resolved).isFile()) {
          seen.add(key);
          targets.push(resolved);
        }
      } catch {
        // Ignore unreadable targets.
      }
    }
  }
  return targets;
}

function findReferencedPs1Files(text, filePath) {
  const { batLines } = splitBatAndPolyglot(text);
  const batDir = path.dirname(path.resolve(filePath));
  const vars = collectBatVars(batLines, batDir);
  const found = [];
  const seen = new Set();
  for (const line of batLines) {
    if (isBatComment(line)) continue;
    const re = /-File\s+(?:"([^"]+)"|([^\s"&|<>)]+))/gi;
    let m;
    while ((m = re.exec(line))) {
      const resolved = expandBatPath(m[1] || m[2], batDir, vars);
      if (!resolved || !/\.ps1$/i.test(resolved)) continue;
      const key = resolved.toLowerCase();
      if (seen.has(key)) continue;
      try {
        if (fs.existsSync(resolved) && fs.statSync(resolved).isFile()) {
          seen.add(key);
          found.push(resolved);
        }
      } catch {
        // Ignore unreadable targets.
      }
    }
  }
  return found;
}

function findSiblingPs1Files(filePath) {
  const dir = path.dirname(path.resolve(filePath));
  const found = [];
  try {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      if (entry.isFile() && /\.ps1$/i.test(entry.name)) {
        found.push(path.join(dir, entry.name));
      }
    }
  } catch {
    // Ignore unreadable dirs.
  }
  return found.sort();
}

// 4. Extract inline PowerShell blocks (:powershell polyglot and -Command / -c lines).
function extractInlinePowerShell(text) {
  const { batLines, psLines, psIndex } = splitBatAndPolyglot(text);
  const blocks = [];
  if (psIndex >= 0 && psLines.length) {
    blocks.push({
      kind: 'polyglot',
      startLine: psIndex + 2,
      code: psLines.join('\n'),
    });
  }
  for (let i = 0; i < batLines.length; i++) {
    const raw = batLines[i];
    if (isBatComment(raw)) continue;
    if (!/\bpowershell(?:\.exe)?\b/i.test(raw) || !/(?:\s|^)-(?:Command|c)\b/i.test(raw)) continue;
    const startLine = i + 1;
    let joined = raw;
    while (/\^\s*$/.test(joined) && i + 1 < batLines.length) {
      joined = joined.replace(/\^\s*$/, ' ') + batLines[++i];
    }
    const m = /\bpowershell(?:\.exe)?\b[^`\r\n]*?-(?:Command|c)\s+([\s\S]*)$/i.exec(joined);
    if (!m) continue;
    const rest = m[1].trim();
    if (!rest) continue;
    const segs = [];
    let pos = 0;
    if (rest[0] === '"') {
      while (pos < rest.length) {
        while (pos < rest.length && /\s/.test(rest[pos])) pos++;
        if (pos >= rest.length || rest[pos] !== '"') break;
        pos++;
        let seg = '';
        while (pos < rest.length) {
          if (rest[pos] === '\\' && rest[pos + 1] === '"') { seg += '"'; pos += 2; continue; }
          if (rest[pos] === '"' && rest[pos + 1] === '"') { seg += '"'; pos += 2; continue; }
          if (rest[pos] === '"') { pos++; break; }
          seg += rest[pos++];
        }
        segs.push(seg);
      }
    } else {
      // Unquoted -Command body: stop at cmd redirection, backtick/single-quote closer, or command separator.
      let seg = '';
      while (pos < rest.length) {
        if (rest[pos] === '^' && pos + 1 < rest.length) { seg += rest[pos + 1]; pos += 2; continue; }
        if (/[`>&|]/.test(rest[pos])) break;
        seg += rest[pos++];
      }
      if (seg.trim()) segs.push(seg.trim());
    }
    if (segs.length) {
      blocks.push({
        kind: 'command',
        startLine,
        code: segs.join('\n'),
      });
    }
  }
  return blocks;
}

// Mask PowerShell comments and string contents (preserving line numbers and $(...) subexpressions)
// so static PS 5.1 rules never fire on comments or string literals.
function maskPowerShell(src) {
  let out = '';
  let i = 0;
  const len = src.length;
  function skipDoubleQuoted() {
    out += '"';
    i++;
    while (i < len) {
      if (src[i] === '`' && i + 1 < len) {
        out += src[i + 1] === '\n' ? ' \n' : '  ';
        i += 2;
        continue;
      }
      if (src[i] === '"' && src[i + 1] === '"') {
        out += '  ';
        i += 2;
        continue;
      }
      if (src[i] === '$' && src[i + 1] === '(') {
        // Keep $(...) subexpressions visible to static checks!
        out += '$(';
        i += 2;
        let depth = 1;
        while (i < len && depth > 0) {
          if (src[i] === '(') { depth++; out += '('; i++; }
          else if (src[i] === ')') { depth--; out += ')'; i++; }
          else if (src[i] === "'") { skipSingleQuoted(); }
          else if (src[i] === '"') { skipDoubleQuoted(); }
          else { out += src[i]; i++; }
        }
        continue;
      }
      if (src[i] === '"') {
        out += '"';
        i++;
        return;
      }
      out += src[i] === '\n' ? '\n' : ' ';
      i++;
    }
  }
  function skipSingleQuoted() {
    out += "'";
    i++;
    while (i < len) {
      if (src[i] === "'" && src[i + 1] === "'") { out += '  '; i += 2; continue; }
      if (src[i] === "'") { out += "'"; i++; return; }
      out += src[i] === '\n' ? '\n' : ' ';
      i++;
    }
  }
  while (i < len) {
    const c = src[i];
    if (c === '<' && src[i + 1] === '#') {
      out += '  ';
      i += 2;
      while (i < len && !(src[i] === '#' && src[i + 1] === '>')) {
        out += src[i] === '\n' ? '\n' : ' ';
        i++;
      }
      if (i < len) { out += '  '; i += 2; }
      continue;
    }
    if (c === '#') {
      while (i < len && src[i] !== '\n') { out += ' '; i++; }
      continue;
    }
    // Here-strings @' ... '@ and @" ... "@
    if (c === '@' && (src[i + 1] === "'" || src[i + 1] === '"') && (src[i + 2] === '\n' || (src[i + 2] === '\r' && src[i + 3] === '\n'))) {
      const q = src[i + 1];
      out += '@' + q;
      i += 2;
      while (i < len) {
        if ((i === 0 || src[i - 1] === '\n') && src[i] === q && src[i + 1] === '@') {
          out += q + '@';
          i += 2;
          break;
        }
        out += src[i] === '\n' ? '\n' : ' ';
        i++;
      }
      continue;
    }
    if (c === "'") { skipSingleQuoted(); continue; }
    if (c === '"') { skipDoubleQuoted(); continue; }
    out += c;
    i++;
  }
  return out;
}

const STATIC_PS51_RULES = [
  {
    id: 'ps51-convertfrom-json-pipeline',
    re: /(?:\bConvertFrom-Json\b(?:\s+-[A-Za-z]+(?:\s+(?:\([^()\r\n]*\)|[^\s|;)\r\n]+))?)*|@\([^()\r\n]*\bConvertFrom-Json\b(?:\s+-[A-Za-z]+(?:\s+(?:\([^()\r\n]*\)|[^\s|;)\r\n]+))?)*\s*\))\s*\|[\s\r\n]*(?:ForEach-Object|foreach|%|Where-Object|where|\?|Measure-Object|Sort-Object|Group-Object)(?=\s|\{|$)/gi,
    message: () => 'PS 5.1 ConvertFrom-Json does not unroll JSON arrays into the pipeline (even inside @(...)), throwing System.Object[] cast errors; use (... | ConvertFrom-Json) | ... (plain parentheses) or assign to a variable first',
  },
  {
    id: 'ps51-scalar-cast-array',
    re: /\[(?:System\.)?(?:double|float|single|decimal|int|int32|int64|long|uint32|uint64)\]\s*@\(/gi,
    message: match => `PS 5.1 cannot cast array subexpression directly to scalar numeric type (${match[0].trim()})`,
  },
  {
    id: 'ps51-convertfrom-json-flag',
    re: /\bConvertFrom-Json\b[^\r\n;|)]*-(AsHashtable|NoEnumerate|Depth)\b/gi,
    message: match => `ConvertFrom-Json -${match[1]} is not supported in Windows PowerShell 5.1`,
  },
  {
    id: 'ps51-ps7-null-coalesce',
    re: /\?\?=?(?![?])/g,
    message: match => `PowerShell 7+ operator '${match[0]}' is a syntax error in Windows PowerShell 5.1`,
  },
  {
    id: 'ps51-ps7-pipeline-chain',
    re: /&&|\|\|/g,
    message: match => `PowerShell 7+ pipeline chain operator '${match[0]}' is a syntax error in Windows PowerShell 5.1`,
  },
  {
    id: 'ps51-ps7-parallel',
    re: /\b(?:ForEach-Object|foreach|%)\b[^\r\n;|)]*-Parallel\b/gi,
    message: () => 'ForEach-Object -Parallel is PowerShell 7+ only and fails in Windows PowerShell 5.1',
  },
  {
    id: 'ps51-not-test-path-parens',
    re: /(?:^|[\s(])(?:-not|!)\s*Test-Path\b/gi,
    message: () => 'wrap Test-Path in parentheses after -not: -not (Test-Path ...)',
  },
];

function lintPowerShellStatic(code, name, startLine = 1) {
  const masked = maskPowerShell(code);
  const problems = [];
  for (const rule of STATIC_PS51_RULES) {
    rule.re.lastIndex = 0;
    let m;
    while ((m = rule.re.exec(masked))) {
      const offsetLine = masked.slice(0, m.index).split('\n').length - 1;
      problems.push(`${name}:${startLine + offsetLine}: [${rule.id}] ${rule.message(m)}`);
    }
  }
  return problems;
}

function detectPowerShellEngine() {
  const candidates = process.platform === 'win32'
    ? [['powershell.exe', 'Windows PowerShell']]
    : [['pwsh', 'pwsh']];
  for (const [exe, label] of candidates) {
    const r = spawnSync(exe, ['-NoProfile', '-NonInteractive', '-Command', '$PSVersionTable.PSVersion.ToString()'], {
      encoding: 'utf8',
      windowsHide: true,
      timeout: 15000,
    });
    if (!r.error && r.status === 0 && (r.stdout || '').trim()) {
      return { exe, label, version: r.stdout.trim() };
    }
  }
  return null;
}

function parsePowerShellItems(items, engine = detectPowerShellEngine()) {
  if (!items.length) return { problems: [], engine, parsed: 0 };
  if (!engine) {
    if (process.env.GITHUB_ACTIONS === 'true') {
      return {
        problems: ['PowerShell parser unavailable on GitHub Actions runner; cannot parse inline/helper PowerShell'],
        engine: null,
        parsed: 0,
      };
    }
    return { problems: [], engine: null, parsed: 0 };
  }
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'job-bat-ps-'));
  try {
    const scriptPath = path.join(tmpDir, 'parse.ps1');
    const listPath = path.join(tmpDir, 'list.txt');
    fs.writeFileSync(scriptPath, PS_PARSER_SCRIPT, 'utf8');
    const tmpToItem = new Map();
    const listLines = [];
    let counter = 0;
    for (const item of items) {
      let target;
      if (item.sourcePath) {
        target = path.resolve(item.sourcePath);
      } else {
        target = path.join(tmpDir, `inline_${++counter}.ps1`);
        const content = item.code.startsWith('\uFEFF') ? item.code : '\uFEFF' + item.code;
        fs.writeFileSync(target, content, 'utf8');
      }
      tmpToItem.set(target.toLowerCase(), item);
      listLines.push(target);
    }
    fs.writeFileSync(listPath, listLines.join('\n') + '\n', 'utf8');
    const args = ['-NoProfile', '-NonInteractive'];
    if (process.platform === 'win32') args.push('-ExecutionPolicy', 'Bypass');
    args.push('-File', scriptPath, '-List', listPath);
    const r = spawnSync(engine.exe, args, {
      encoding: 'utf8',
      windowsHide: true,
      maxBuffer: 64 * 1024 * 1024,
      timeout: 60000,
    });
    if (r.error) throw r.error;
    if (r.status !== 0) {
      throw new Error(`${engine.exe} parser exited ${r.status}: ${(r.stderr || r.stdout || '').trim().slice(0, 400)}`);
    }
    const outLines = (r.stdout || '').split(/\r?\n/);
    const filesLine = outLines.find(l => l.startsWith('FILES|'));
    const parsed = filesLine ? Number(filesLine.split('|')[1]) : -1;
    const problems = [];
    if (parsed !== items.length) {
      problems.push(`PowerShell parser checked ${parsed} of ${items.length} script(s)`);
    }
    for (const line of outLines) {
      if (!line.startsWith('PARSE|')) continue;
      const [, file, rawLine, col, ...rest] = line.split('|');
      const item = tmpToItem.get(String(file).toLowerCase());
      const lineNum = item ? item.startLine + Number(rawLine) - 1 : Number(rawLine);
      const who = item ? item.name : file;
      const tag = item && item.kind ? ` (${item.kind} PowerShell)` : '';
      problems.push(`${who}:${lineNum}: PowerShell syntax error col ${col}${tag}: ${rest.join('|')}`);
    }
    return { problems, engine, parsed };
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function checkQueueAndLookBench(text, name, { requireStagedForLookBench = false, inheritedQueue = null, targetLookRefs = [] } = {}) {
  const problems = [];
  let spec = null;
  try {
    spec = queueSpec(text, path.basename(name));
  } catch (err) {
    problems.push(`${name}:1: invalid PC_GPU_QUEUE declaration: ${err.message}`);
    return { problems, spec: null };
  }
  const effective = inheritedQueue || spec;
  const directRefs = findLookBenchRefs(text, name);
  const allRefs = [
    ...directRefs.map(r => ({ where: `${name}:${r.line}`, text: r.text })),
    ...targetLookRefs,
  ];
  if (allRefs.length) {
    const first = allRefs[0];
    if (effective && effective.mode !== 'staged') {
      problems.push(`${name}:1: PC_GPU_QUEUE=${effective.mode} cannot be paired with look_bench (${first.where}); queue with rem PC_GPU_QUEUE=staged`);
    } else if (!effective && requireStagedForLookBench) {
      problems.push(`${name}:1: omits rem PC_GPU_QUEUE=staged while invoking look_bench (${first.where}); add rem PC_GPU_QUEUE=staged before queueing`);
    }
  }
  return { problems, spec };
}

function isQueueWrapperPath(name) {
  const posix = toPosix(name);
  const base = path.basename(posix);
  return /^q_/i.test(base) || /(?:^|\/)queue(?:_b)?\//i.test(posix);
}

function lintSingleBatText(rawText, name, {
  checkCrlf = true,
  requireStagedForLookBench = false,
  inheritedQueue = null,
  targetLookRefs = [],
  runSoloSteps = false,
} = {}) {
  const problems = [];
  if (checkCrlf) problems.push(...checkLineEndings(rawText, name));
  const { problems: queueProblems, spec } = checkQueueAndLookBench(rawText, name, {
    requireStagedForLookBench,
    inheritedQueue,
    targetLookRefs,
  });
  problems.push(...queueProblems);
  problems.push(...checkJwStep(rawText, name));
  if (runSoloSteps) {
    const { batLines } = splitBatAndPolyglot(rawText);
    const batOnly = batLines.join('\r\n');
    problems.push(...soloStepsLint.lintText(batOnly, name));
    problems.push(...soloStepsLint.lintBooking(batOnly, name));
  }
  const inlineBlocks = extractInlinePowerShell(rawText);
  const psItems = [];
  for (const block of inlineBlocks) {
    problems.push(...lintPowerShellStatic(block.code, name, block.startLine));
    psItems.push({
      name,
      kind: block.kind,
      startLine: block.startLine,
      code: block.code,
    });
  }
  return { problems, spec, psItems, lookRefs: findLookBenchRefs(rawText, name) };
}

function trackedJobBats(root = ROOT) {
  const r = spawnSync('git', [
    'ls-files', '-z', '--',
    'tools/pc/jobs/*.bat',
    'contrib/opus/pc/*.bat',
    'contrib/opus/pc/**/*.bat',
  ], { cwd: root, encoding: 'utf8', windowsHide: true });
  if (r.status !== 0) throw new Error('git ls-files failed: ' + (r.stderr || '').trim());
  return [...new Set(r.stdout.split('\0').filter(Boolean))].sort();
}

function trackedJobPs1s(root = ROOT) {
  const r = spawnSync('git', [
    'ls-files', '-z', '--',
    'tools/pc/jobs/*.ps1',
    'contrib/opus/pc/*.ps1',
    'contrib/opus/pc/**/*.ps1',
  ], { cwd: root, encoding: 'utf8', windowsHide: true });
  if (r.status !== 0) throw new Error('git ls-files failed: ' + (r.stderr || '').trim());
  return [...new Set(r.stdout.split('\0').filter(Boolean))].sort();
}

function lintFiles(filePaths, {
  preQueue = true,
  followCalls = true,
  includeSiblingPs1 = false,
  runSoloSteps = true,
  parsePowerShell = true,
  root = ROOT,
} = {}) {
  const problems = [];
  const psItems = [];
  const rootKeys = new Set(filePaths.map(p => path.resolve(p).toLowerCase()));
  const loadedBats = new Map();
  const lintedBats = new Set();
  const seenPs1 = new Set();
  let batCount = 0;

  function addPs1(psPath) {
    const abs = path.resolve(psPath);
    const key = abs.toLowerCase();
    if (seenPs1.has(key)) return;
    seenPs1.add(key);
    const label = displayName(abs, root);
    const code = fs.readFileSync(abs, 'utf8');
    problems.push(...lintPowerShellStatic(code, label, 1));
    psItems.push({ name: label, kind: 'helper', startLine: 1, sourcePath: abs, code });
  }

  function loadBat(batPath) {
    const abs = path.resolve(batPath);
    const key = abs.toLowerCase();
    if (loadedBats.has(key)) return loadedBats.get(key);
    if (!fs.existsSync(abs) || !fs.statSync(abs).isFile()) {
      const missing = { key, abs, label: displayName(abs, root), exists: false, raw: '', directLookRefs: [], calledBats: [] };
      loadedBats.set(key, missing);
      return missing;
    }
    const label = displayName(abs, root);
    const raw = fs.readFileSync(abs, 'utf8');
    const directLookRefs = findLookBenchRefs(raw, label).map(r => ({ where: `${label}:${r.line}`, text: r.text }));
    const calledBats = followCalls ? findCalledBats(raw, abs) : [];
    const entry = { key, abs, label, exists: true, raw, directLookRefs, calledBats };
    loadedBats.set(key, entry);
    return entry;
  }

  function collectTargetLookRefs(startEntry) {
    if (!startEntry.exists) return [];
    const refs = [];
    const visited = new Set([startEntry.key]);
    const queue = [{ entry: startEntry, depth: 0 }];
    while (queue.length) {
      const { entry, depth } = queue.shift();
      if (depth >= 8) continue;
      for (const target of entry.calledBats) {
        const child = loadBat(target);
        if (!child.exists || visited.has(child.key)) continue;
        visited.add(child.key);
        refs.push(...child.directLookRefs);
        queue.push({ entry: child, depth: depth + 1 });
      }
    }
    return refs;
  }

  function visitBat(batPath, depth) {
    const abs = path.resolve(batPath);
    const key = abs.toLowerCase();
    if (lintedBats.has(key) || depth > 8) return;
    lintedBats.add(key);
    const entry = loadBat(abs);
    if (!entry.exists) {
      problems.push(`${entry.label}: file not found`);
      return;
    }
    batCount++;

    for (const target of entry.calledBats) {
      visitBat(target, depth + 1);
    }

    const childLookRefs = followCalls ? collectTargetLookRefs(entry) : [];

    const res = lintSingleBatText(entry.raw, entry.label, {
      checkCrlf: true,
      requireStagedForLookBench: rootKeys.has(entry.key) && (preQueue || isQueueWrapperPath(entry.label)),
      targetLookRefs: childLookRefs,
      runSoloSteps,
    });
    problems.push(...res.problems);
    psItems.push(...res.psItems);

    for (const refPs of findReferencedPs1Files(entry.raw, entry.abs)) addPs1(refPs);
    if (includeSiblingPs1) {
      for (const sibPs of findSiblingPs1Files(entry.abs)) addPs1(sibPs);
    }
  }

  for (const filePath of filePaths) {
    visitBat(filePath, 0);
  }

  let parseResult = { problems: [], engine: null, parsed: 0 };
  if (parsePowerShell) {
    parseResult = parsePowerShellItems(psItems);
    problems.push(...parseResult.problems);
  }

  return {
    problems,
    batCount,
    psCount: psItems.length,
    engine: parseResult.engine,
    parsed: parseResult.parsed,
  };
}

function isInsideRoot(targetPath, root) {
  const rel = path.relative(path.resolve(root), path.resolve(targetPath));
  return Boolean(rel) && !rel.startsWith('..') && !path.isAbsolute(rel);
}

function lintTracked({ root = ROOT, parsePowerShell = true } = {}) {
  const inputs = require('./sparse_check_inputs')(root);
  const bats = trackedJobBats(root);
  const ps1s = trackedJobPs1s(root);
  const problems = [];
  const psItems = [];

  const textByRel = new Map();
  const workingTreeByRel = new Map();
  for (const rel of bats) {
    const abs = path.join(root, rel);
    const fromWorkingTree = fs.existsSync(abs);
    if (!fromWorkingTree && !inputs.skipped(abs).includes(rel)) {
      problems.push(`${rel}: tracked bat is missing from working tree`);
      continue;
    }
    textByRel.set(rel, fromWorkingTree ? fs.readFileSync(abs, 'utf8') : inputs.read(abs));
    workingTreeByRel.set(rel, fromWorkingTree);
  }

  // Resolve repo-internal call targets so a tracked queue wrapper declaring solo + calling a look_bench worker is caught.
  function collectTrackedLookRefs(rel, visited = new Set()) {
    if (visited.has(rel) || visited.size > 8) return [];
    visited.add(rel);
    const raw = textByRel.get(rel);
    if (raw === undefined) return [];
    const abs = path.join(root, rel);
    const refs = findLookBenchRefs(raw, rel).map(r => ({ where: `${rel}:${r.line}`, text: r.text }));
    for (const target of findCalledBats(raw, abs)) {
      if (!isInsideRoot(target, root)) continue;
      const targetRel = toPosix(path.relative(root, target));
      if (textByRel.has(targetRel)) refs.push(...collectTrackedLookRefs(targetRel, visited));
    }
    return refs;
  }

  for (const [rel, raw] of textByRel.entries()) {
    const abs = path.join(root, rel);
    const targetLookRefs = [];
    for (const target of findCalledBats(raw, abs)) {
      if (!isInsideRoot(target, root)) continue;
      const targetRel = toPosix(path.relative(root, target));
      if (textByRel.has(targetRel)) targetLookRefs.push(...collectTrackedLookRefs(targetRel, new Set([rel])));
    }
    const res = lintSingleBatText(raw, rel, {
      // Git index blobs are LF-normalized by .gitattributes; only check CRLF on working-tree files.
      checkCrlf: workingTreeByRel.get(rel),
      requireStagedForLookBench: isQueueWrapperPath(rel),
      targetLookRefs,
      runSoloSteps: false,
    });
    problems.push(...res.problems);
    psItems.push(...res.psItems);
  }

  for (const rel of ps1s) {
    const abs = path.join(root, rel);
    const fromWorkingTree = fs.existsSync(abs);
    if (!fromWorkingTree && !inputs.skipped(abs).includes(rel)) {
      problems.push(`${rel}: tracked helper .ps1 is missing from working tree`);
      continue;
    }
    const code = fromWorkingTree ? fs.readFileSync(abs, 'utf8') : inputs.read(abs);
    problems.push(...lintPowerShellStatic(code, rel, 1));
    psItems.push({
      name: rel,
      kind: 'helper',
      startLine: 1,
      sourcePath: fromWorkingTree ? abs : undefined,
      code,
    });
  }

  let parseResult = { problems: [], engine: null, parsed: 0 };
  if (parsePowerShell) {
    parseResult = parsePowerShellItems(psItems);
    problems.push(...parseResult.problems);
  }

  return {
    problems,
    batCount: bats.length,
    psCount: psItems.length,
    engine: parseResult.engine,
    parsed: parseResult.parsed,
  };
}

function parseCliArgs(argv) {
  const files = [];
  let preQueue = true;
  let followCalls = true;
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === '--file' || arg === '-f') {
      const next = argv[++i];
      if (!next || next.startsWith('--')) throw new Error('--file requires a path');
      files.push(next);
    } else if (arg === '--no-queue-header') {
      preQueue = false;
    } else if (arg === '--no-follow') {
      followCalls = false;
    } else if (arg === '--help' || arg === '-h') {
      return { help: true, files, preQueue, followCalls };
    } else if (arg.startsWith('-')) {
      throw new Error(`unknown option: ${arg}`);
    } else {
      files.push(arg);
    }
  }
  return { help: false, files, preQueue, followCalls };
}

function main() {
  let opts;
  try {
    opts = parseCliArgs(process.argv.slice(2));
  } catch (err) {
    console.error('FAIL: ' + err.message);
    process.exit(2);
  }
  if (opts.help) {
    console.log('Usage: node contrib/opus/tools/job_bat_lint.js [--file <path> ...] [--no-queue-header] [--no-follow]');
    process.exit(0);
  }
  const result = opts.files.length
    ? lintFiles(opts.files, { preQueue: opts.preQueue, followCalls: opts.followCalls })
    : lintTracked();
  for (const problem of result.problems) console.error('FAIL: ' + problem);
  const engineNote = result.engine
    ? `${result.engine.label} ${result.engine.version}`
    : 'static lint only (no PowerShell parser on this host)';
  if (result.problems.length) {
    console.log(`FAIL: job_bat_lint found ${result.problems.length} problem(s) across ${result.batCount} bat(s) and ${result.psCount} PowerShell block(s)/helper(s) (${engineNote})`);
    process.exit(1);
  }
  console.log(`PASS: job_bat_lint checked ${result.batCount} bat(s) and ${result.psCount} PowerShell block(s)/helper(s) (${engineNote})`);
}

if (require.main === module) main();

module.exports = {
  ROOT,
  checkLineEndings,
  checkJwStep,
  findLookBenchRefs,
  findCalledBats,
  extractInlinePowerShell,
  maskPowerShell,
  lintPowerShellStatic,
  detectPowerShellEngine,
  parsePowerShellItems,
  checkQueueAndLookBench,
  lintSingleBatText,
  lintFiles,
  lintTracked,
  parseCliArgs,
};
