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

// Extract --main-pack + --script references from one tools/pc/ file.
// Handles both whitespace-separated CLI invocations (--main-pack X --script res://...) and
// PowerShell array literals (@('--main-pack', $pack, '--script', 'res://...')), across single or continued lines.
function extractPackScriptRefs(text, ext) {
  const clean = stripCommentsForPcFile(text, ext);
  const resRefs = [];
  const externalRefs = [];
  if (!clean.includes('--main-pack')) return { resRefs, externalRefs };

  // Join simple line continuations (` in PS1, ^ in BAT, \ in SH) and scan windows after each --main-pack occurrence.
  const joined = clean.replace(/(?:`|\^|\\)\n/g, ' ');
  const lines = joined.split('\n');
  for (let i = 0; i < lines.length; i++) {
    if (!lines[i].includes('--main-pack')) continue;
    // Allow multi-line argument arrays (up to 4 lines after --main-pack).
    const chunk = lines.slice(i, Math.min(lines.length, i + 5)).join(' ');
    const scriptRe = /--script(?:['"]?\s*,\s*|\s+)['"]?([^'"\s,)]+\.gd)['"]?/gi;
    let m;
    while ((m = scriptRe.exec(chunk))) {
      const target = m[1];
      if (target.startsWith('res://')) {
        resRefs.push({ line: i + 1, script: target });
      } else {
        const norm = target.replace(/\\/g, '/');
        const idx = norm.lastIndexOf('godot/');
        if (idx >= 0) {
          externalRefs.push({ line: i + 1, repoPath: norm.slice(idx) });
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

  // 1. Listed PowerShell and batch --main-pack callers pass
  const goodFiles = new Map([
    ['tools/pc/ok.ps1', "Run @('--main-pack', $pack, '--script', 'res://ui/campaign/shipyard_r6_shots.gd')"],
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

  // 2. Negative self-test: unlisted --main-pack --script res://... fails loudly (CLI space form and PS1 array form)
  for (const [label, line] of [
    ['CLI space form', 'godot --headless --main-pack Voidsworn.pck --script res://bench/unlisted_probe.gd'],
    ['PowerShell array form', "Invoke @('--main-pack',$pack,'--script','res://bench/unlisted_probe.gd','--','--flag')"],
  ]) {
    const bad = auditPackJobRoots({
      pcFiles: new Map([['tools/pc/new_job.ps1', line]]),
      runtimeCheckSource: runtimeSrc,
      presetsText: presets,
      existsGodotFile: r => existing.has(r),
    });
    assert.equal(bad.failures.length, 1, `${label}: expected 1 failure, got ${JSON.stringify(bad.failures)}`);
    assert.match(bad.failures[0], /res:\/\/bench\/unlisted_probe\.gd.*missing from PACK_JOB_ROOTS/, label);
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
    `--main-pack callers across ${pcFiles.size} tools/pc/ files match PACK_JOB_ROOTS (${live.roots.length} roots, 5 negative self-tests passed)`);
}

module.exports = { auditPackJobRoots, parsePackJobRoots, extractPackScriptRefs };
