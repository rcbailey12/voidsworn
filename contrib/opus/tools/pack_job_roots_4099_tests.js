'use strict';
// Issue 4099 (Tech Debt Wave 3B): PC --main-pack root sync lint.
// Every tools/pc/ script that invokes Godot against an exported .pck with --main-pack and --script res://...
// must have its target script listed in PACK_JOB_ROOTS inside godot/tools/ci/test/runtime_imports_check.gd,
// preventing future silent exclusions by export_presets.cfg.
// Also checks external --script paths pointing into godot/ (such as size_law_check.gd) so any res:// preload they
// make into an excluded folder (like tools/ci/check_guard.gd) stays covered by PACK_JOB_ROOTS.
//   node contrib/opus/tools/pack_job_roots_4099_tests.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.resolve(__dirname, '../../..');
const RUNTIME_CHECK = 'godot/tools/ci/test/runtime_imports_check.gd';
const PC_DIR = 'tools/pc';
const PRESETS_CFG = 'godot/export_presets.cfg';
const SCAN_EXTS = new Set(['.ps1', '.bat', '.cmd', '.js', '.py', '.sh']);

function parsePackJobRoots(source) {
  const m = /const\s+PACK_JOB_ROOTS\s*(?::[^=]*)?=\s*\[([\s\S]*?)\]/.exec(source);
  if (!m) throw new Error('PACK_JOB_ROOTS constant not found in ' + RUNTIME_CHECK);
  const body = m[1].replace(/#[^\r\n]*/g, '');
  const roots = [];
  for (const hit of body.matchAll(/["'](res:\/\/[^"']+)["']/g)) {
    roots.push(hit[1]);
  }
  return roots;
}

function parseExcludePatterns(presetsText) {
  const m = /^exclude_filter\s*=\s*"([^"]*)"/m.exec(presetsText);
  if (!m) return [];
  return m[1].split(',').map(s => s.trim()).filter(Boolean);
}

function globToRegExp(pattern) {
  const escaped = pattern.replace(/[.+^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*').replace(/\?/g, '.');
  return new RegExp('^' + escaped + '$');
}

function isExcludedByPresets(resPath, patterns) {
  const rel = resPath.replace(/^res:\/\//, '');
  return patterns.some(pat => globToRegExp(pat).test(rel));
}

function stripCommentsForPcFile(text, ext) {
  const lines = text.replace(/\r\n/g, '\n').split('\n');
  return lines.map(line => {
    const trimmed = line.trim();
    if (ext === '.bat' || ext === '.cmd') {
      if (/^(?:@?rem\b|::)/i.test(trimmed)) return '';
    } else if (ext === '.ps1' || ext === '.py' || ext === '.sh') {
      if (trimmed.startsWith('#')) return '';
    } else if (ext === '.js') {
      if (trimmed.startsWith('//')) return '';
    }
    return line;
  }).join('\n');
}

// Build balanced (...) and [...] delimiter ranges while respecting quotes, so multi-line
// argument arrays (PowerShell @(...), JS/Py [...]) are scanned as complete invocations.
function findBalancedSpans(text, ext) {
  const spans = [];
  const stack = [];
  let quote = null;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (quote) {
      if (ext === '.ps1') {
        if (quote === '"' && ch === '`' && i + 1 < text.length) { i++; continue; }
        if (quote === "'" && ch === "'" && text[i + 1] === "'") { i++; continue; }
      } else if (ch === '\\' && i + 1 < text.length) {
        i++; continue;
      }
      if (ch === quote) quote = null;
      continue;
    }
    if (ch === "'" || ch === '"') {
      quote = ch;
    } else if (ch === '(' || ch === '[') {
      stack.push({ ch, start: i });
    } else if (ch === ')' || ch === ']') {
      const open = ch === ')' ? '(' : '[';
      for (let j = stack.length - 1; j >= 0; j--) {
        if (stack[j].ch === open) {
          const item = stack[j];
          stack.length = j;
          spans.push({ start: item.start, end: i + 1 });
          break;
        }
      }
    }
  }
  return spans;
}

function lineNumberAt(text, index) {
  let line = 1;
  for (let i = 0; i < index; i++) {
    if (text.charCodeAt(i) === 10) line++;
  }
  return line;
}

// Split a single command line on unquoted separators (; / && / ||) so adjacent unrelated
// commands on the same line do not cross-contaminate.
function commandSegmentAt(lineText, localOffset, ext) {
  const breaks = [0];
  let quote = null;
  for (let i = 0; i < lineText.length; i++) {
    const ch = lineText[i];
    if (quote) {
      if (ext === '.ps1') {
        if (quote === '"' && ch === '`' && i + 1 < lineText.length) { i++; continue; }
        if (quote === "'" && ch === "'" && lineText[i + 1] === "'") { i++; continue; }
      } else if (ch === '\\' && i + 1 < lineText.length) {
        i++; continue;
      }
      if (ch === quote) quote = null;
      continue;
    }
    if (ch === "'" || ch === '"') {
      quote = ch;
    } else if (ch === ';') {
      breaks.push(i + 1);
    } else if ((ch === '&' && lineText[i + 1] === '&') || (ch === '|' && lineText[i + 1] === '|')) {
      breaks.push(i + 2);
      i++;
    }
  }
  breaks.push(lineText.length);
  for (let k = 0; k < breaks.length - 1; k++) {
    if (localOffset >= breaks[k] && localOffset < breaks[k + 1]) {
      return lineText.slice(breaks[k], breaks[k + 1]);
    }
  }
  return lineText;
}

// Expand from a line containing --main-pack across explicit line continuations (` / ^ / \)
// and trailing-comma array continuations, both backward and forward.
function logicalCommandAround(lines, lineIdx) {
  const contRe = /(?:`|\^|\\|,)\s*$/;
  let start = lineIdx;
  while (start > 0 && contRe.test(lines[start - 1])) start--;
  let end = lineIdx;
  while (end + 1 < lines.length && contRe.test(lines[end])) end++;
  return {
    startLine: start + 1,
    text: lines.slice(start, end + 1).map(l => l.replace(/(?:`|\^|\\)\s*$/, ' ')).join(' '),
  };
}

// Extract --main-pack + --script / -s references from one tools/pc/ file.
// Scans complete invocations in both directions (whether --script / -s appears before or after
// --main-pack) across CLI space/equals syntax, line continuations, and multi-line arg arrays.
function extractPackScriptRefs(text, ext) {
  const clean = stripCommentsForPcFile(text, ext);
  const resRefs = [];
  const externalRefs = [];
  if (!clean.includes('--main-pack')) return { resRefs, externalRefs };

  const spans = findBalancedSpans(clean, ext);
  const lines = clean.split('\n');
  const lineStarts = [0];
  for (let i = 0; i < lines.length - 1; i++) {
    lineStarts.push(lineStarts[i] + lines[i].length + 1);
  }

  const packRe = /(?:^|[\s'"(,\[])--main-pack(?=$|[\s'"=,)\]])/g;
  const scriptRe = /(?:^|[\s'"(,\[])(?:--script|-s)(?:=\s*['"]?|['"]\s*,\s*['"]?|['"]\s+['"]?|\s+['"]?)([^'"\s,)\]]+\.gd)['"]?/gi;
  const seenRes = new Set();
  const seenExt = new Set();

  let pm;
  while ((pm = packRe.exec(clean))) {
    const packIdx = pm.index + pm[0].indexOf('--main-pack');
    const packLine = lineNumberAt(clean, packIdx);
    // Find the smallest enclosing balanced (...) / [...] block, if any.
    let bestSpan = null;
    for (const s of spans) {
      if (s.start <= packIdx && packIdx < s.end) {
        if (!bestSpan || (s.end - s.start) < (bestSpan.end - bestSpan.start)) bestSpan = s;
      }
    }
    let chunk;
    let refLine;
    if (bestSpan) {
      chunk = clean.slice(bestSpan.start, bestSpan.end);
      refLine = packLine;
    } else {
      const logical = logicalCommandAround(lines, packLine - 1);
      const localOffset = packIdx - lineStarts[logical.startLine - 1];
      chunk = commandSegmentAt(logical.text, Math.max(0, localOffset), ext);
      refLine = packLine;
    }

    scriptRe.lastIndex = 0;
    let sm;
    while ((sm = scriptRe.exec(chunk))) {
      const target = sm[1];
      if (target.startsWith('res://')) {
        const key = `${refLine}:${target}`;
        if (!seenRes.has(key)) {
          seenRes.add(key);
          resRefs.push({ line: refLine, script: target });
        }
      } else {
        const norm = target.replace(/\\/g, '/');
        const idx = norm.lastIndexOf('godot/');
        if (idx >= 0) {
          const repoPath = norm.slice(idx);
          const key = `${refLine}:${repoPath}`;
          if (!seenExt.has(key)) {
            seenExt.add(key);
            externalRefs.push({ line: refLine, repoPath });
          }
        }
      }
    }
  }
  return { resRefs, externalRefs };
}

function extractGdResPreloads(gdText) {
  const clean = gdText.replace(/#[^\r\n]*/g, '');
  const out = [];
  for (const m of clean.matchAll(/\b(?:preload|load)\s*\(\s*["'](res:\/\/[^"']+\.gd)["']\s*\)/g)) {
    out.push(m[1]);
  }
  return [...new Set(out)];
}

function walkFiles(dir, out = []) {
  if (!fs.existsSync(dir)) return out;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walkFiles(full, out);
    else out.push(full);
  }
  return out;
}

// Verify all --main-pack + --script callers in pcFiles (Map<relPath, text>) against runtimeCheckSource.
function auditPackJobRoots({ pcFiles, runtimeCheckSource, presetsText = '', readGodotFile = null, existsGodotFile = null }) {
  const roots = parsePackJobRoots(runtimeCheckSource);
  const rootSet = new Set(roots);
  const patterns = parseExcludePatterns(presetsText);
  const failures = [];
  const checkedRes = [];
  const checkedExternal = [];

  if (!roots.length) {
    failures.push('FAIL PACK_JOB_ROOTS is empty in ' + RUNTIME_CHECK);
  }

  for (const r of roots) {
    if (!r.startsWith('res://')) {
      failures.push(`FAIL PACK_JOB_ROOTS entry must start with res://: ${r}`);
      continue;
    }
    if (existsGodotFile && !existsGodotFile(r)) {
      failures.push(`FAIL PACK_JOB_ROOTS lists missing file: ${r}`);
    }
  }

  for (const [rel, text] of pcFiles) {
    const ext = path.extname(rel).toLowerCase();
    if (!SCAN_EXTS.has(ext)) continue;
    const { resRefs, externalRefs } = extractPackScriptRefs(text, ext);
    for (const ref of resRefs) {
      checkedRes.push({ file: rel, line: ref.line, script: ref.script });
      if (!rootSet.has(ref.script)) {
        failures.push(`FAIL ${rel}:${ref.line} runs --main-pack --script ${ref.script}, which is missing from PACK_JOB_ROOTS in ${RUNTIME_CHECK}`);
      }
    }
    for (const extRef of externalRefs) {
      checkedExternal.push({ file: rel, line: extRef.line, repoPath: extRef.repoPath });
      if (readGodotFile) {
        const gdSrc = readGodotFile(extRef.repoPath);
        if (gdSrc === null) {
          failures.push(`FAIL ${rel}:${extRef.line} runs --main-pack --script ${extRef.repoPath}, which does not exist`);
          continue;
        }
        for (const dep of extractGdResPreloads(gdSrc)) {
          if (patterns.length && isExcludedByPresets(dep, patterns) && !rootSet.has(dep)) {
            failures.push(`FAIL ${rel}:${extRef.line} (${extRef.repoPath}) preloads excluded ${dep}, which is missing from PACK_JOB_ROOTS in ${RUNTIME_CHECK}`);
          }
        }
      }
    }
  }

  return { roots, checkedRes, checkedExternal, failures };
}

// ---------------------------------------------------------------- synthetic self-tests
{
  const runtimeSrc = [
    'const PACK_JOB_ROOTS := [',
    '\t"res://ui/campaign/shipyard_r6_shots.gd",',
    '\t"res://tools/ci/check_guard.gd",',
    ']',
  ].join('\n');
  const presets = 'exclude_filter="tools/ci/*,bench/*"\n';
  const existing = new Set(['res://ui/campaign/shipyard_r6_shots.gd', 'res://tools/ci/check_guard.gd']);

  // 1. Listed PowerShell and batch --main-pack callers pass (and unrelated non-pack --script calls do not false-positive)
  const goodFiles = new Map([
    ['tools/pc/ok.ps1', [
      'godot --headless --script res://tools/ci/load_all.gd',
      "Run @('--main-pack', $pack, '--script', 'res://ui/campaign/shipyard_r6_shots.gd')",
    ].join('\n')],
    ['tools/pc/jobs/ok.bat', 'call "%G%" --headless --main-pack "%PACK%" --script "%~dp0..\\..\\..\\godot\\render\\test\\probe.gd"'],
  ]);
  const ok = auditPackJobRoots({
    pcFiles: goodFiles,
    runtimeCheckSource: runtimeSrc,
    presetsText: presets,
    readGodotFile: p => p === 'godot/render/test/probe.gd' ? 'const G := preload("res://tools/ci/check_guard.gd")\n' : null,
    existsGodotFile: r => existing.has(r),
  });
  assert.deepEqual(ok.failures, [], ok.failures.join('\n'));
  assert.equal(ok.checkedRes.length, 1);
  assert.equal(ok.checkedExternal.length, 1);

  // 2. Negative self-tests: unlisted --main-pack + --script/-s res://... fails loudly in all flag orders and syntaxes
  for (const [label, snippet, expectedRe] of [
    ['CLI space form', 'godot --headless --main-pack Voidsworn.pck --script res://bench/unlisted_probe.gd', /res:\/\/bench\/unlisted_probe\.gd.*missing from PACK_JOB_ROOTS/],
    ['PowerShell array form', "Invoke @('--main-pack',$pack,'--script','res://bench/unlisted_probe.gd','--','--flag')", /res:\/\/bench\/unlisted_probe\.gd.*missing from PACK_JOB_ROOTS/],
    ['PS1 array --script on line preceding --main-pack', [
      'Invoke @(',
      "  '--script','res://tools/ci/load_all.gd',",
      "  '--main-pack',$pack",
      ')',
    ].join('\n'), /res:\/\/tools\/ci\/load_all\.gd.*missing from PACK_JOB_ROOTS/],
    ['PS1 comma-continued --script preceding --main-pack', [
      "$args = '--script','res://tools/ci/load_all.gd',",
      "  '--main-pack',$pack",
    ].join('\n'), /res:\/\/tools\/ci\/load_all\.gd.*missing from PACK_JOB_ROOTS/],
    ['CLI --script= equals syntax', 'godot --headless --main-pack Voidsworn.pck --script=res://tools/ci/load_all.gd', /res:\/\/tools\/ci\/load_all\.gd.*missing from PACK_JOB_ROOTS/],
    ['CLI --script= before --main-pack=', 'godot --headless --script=res://tools/ci/load_all.gd --main-pack=Voidsworn.pck', /res:\/\/tools\/ci\/load_all\.gd.*missing from PACK_JOB_ROOTS/],
    ['short -s before --main-pack', 'godot --headless -s res://tools/ci/load_all.gd --main-pack Voidsworn.pck', /res:\/\/tools\/ci\/load_all\.gd.*missing from PACK_JOB_ROOTS/],
  ]) {
    const bad = auditPackJobRoots({
      pcFiles: new Map([['tools/pc/new_job.ps1', snippet]]),
      runtimeCheckSource: runtimeSrc,
      presetsText: presets,
      existsGodotFile: r => existing.has(r),
    });
    assert.equal(bad.failures.length, 1, `${label}: expected 1 failure, got ${JSON.stringify(bad.failures)}`);
    assert.match(bad.failures[0], expectedRe, label);
  }

  // 3. Negative self-test: external --main-pack script preloading an excluded unlisted res:// script fails loudly
  const badExt = auditPackJobRoots({
    pcFiles: new Map([['tools/pc/jobs/ext.bat', 'godot --main-pack "%PACK%" --script "%~dp0..\\..\\..\\godot\\render\\test\\ext.gd"']]),
    runtimeCheckSource: runtimeSrc,
    presetsText: presets,
    readGodotFile: () => 'const X := preload("res://tools/ci/unlisted_helper.gd")\n',
    existsGodotFile: r => existing.has(r),
  });
  assert.equal(badExt.failures.length, 1);
  assert.match(badExt.failures[0], /preloads excluded res:\/\/tools\/ci\/unlisted_helper\.gd.*missing from PACK_JOB_ROOTS/);

  // 4. Negative self-test: missing file listed in PACK_JOB_ROOTS fails loudly
  const badMissing = auditPackJobRoots({
    pcFiles: new Map(),
    runtimeCheckSource: 'const PACK_JOB_ROOTS := ["res://does/not/exist.gd"]',
    existsGodotFile: () => false,
  });
  assert.equal(badMissing.failures.length, 1);
  assert.match(badMissing.failures[0], /PACK_JOB_ROOTS lists missing file: res:\/\/does\/not\/exist\.gd/);

  // 5. Comments mentioning --main-pack --script are ignored
  const commented = auditPackJobRoots({
    pcFiles: new Map([
      ['tools/pc/note.ps1', '# --main-pack foo.pck --script res://bench/comment_only.gd'],
      ['tools/pc/note.bat', 'REM --main-pack foo.pck --script res://bench/comment_only.gd'],
    ]),
    runtimeCheckSource: runtimeSrc,
    existsGodotFile: r => existing.has(r),
  });
  assert.deepEqual(commented.failures, []);
}

// ---------------------------------------------------------------- live repo scan
const pcFiles = new Map();
for (const full of walkFiles(path.join(ROOT, PC_DIR))) {
  const rel = path.relative(ROOT, full).split(path.sep).join('/');
  if (!SCAN_EXTS.has(path.extname(rel).toLowerCase())) continue;
  pcFiles.set(rel, fs.readFileSync(full, 'utf8'));
}
const runtimeCheckSource = fs.readFileSync(path.join(ROOT, RUNTIME_CHECK), 'utf8');
const presetsText = fs.readFileSync(path.join(ROOT, PRESETS_CFG), 'utf8');

const live = auditPackJobRoots({
  pcFiles,
  runtimeCheckSource,
  presetsText,
  readGodotFile: repoPath => {
    const full = path.join(ROOT, repoPath);
    return fs.existsSync(full) ? fs.readFileSync(full, 'utf8') : null;
  },
  existsGodotFile: resPath => fs.existsSync(path.join(ROOT, 'godot', resPath.replace(/^res:\/\//, ''))),
});

assert.ok(live.checkedRes.length >= 1, 'expected at least 1 res:// --main-pack --script caller in tools/pc/');
assert.ok(live.checkedExternal.length >= 1, 'expected at least 1 external --main-pack --script caller in tools/pc/');

for (const line of live.failures) console.error(line);
if (live.failures.length) {
  process.exitCode = 1;
} else {
  console.log(`PASS pack_job_roots_4099: ${live.checkedRes.length} res:// and ${live.checkedExternal.length} external ` +
    `--main-pack callers across ${pcFiles.size} tools/pc/ files match PACK_JOB_ROOTS (${live.roots.length} roots, 10 negative self-tests passed)`);
}

module.exports = { auditPackJobRoots, parsePackJobRoots, extractPackScriptRefs };
