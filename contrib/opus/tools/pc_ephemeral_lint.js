'use strict';
// Issue 3399 (Storage 5): warning-only lint for new/changed PC job scripts.
// Warns on:
//   (1) literal %VT%\<dir> or voidsworn_test\<dir> top-level scratch/job paths outside _ephemeral\
//       and known shared PC infrastructure roots;
//   (2) PowerShell Join-Path top-level folder creation under the voidsworn_test root outside _ephemeral\.
// Never fails CI (always exits 0 except --self-test failure).
// Usage:
//   node contrib/opus/tools/pc_ephemeral_lint.js              (checks added/modified PC job scripts vs origin/main)
//   node contrib/opus/tools/pc_ephemeral_lint.js --all        (checks all PC job scripts)
//   node contrib/opus/tools/pc_ephemeral_lint.js <file ...>   (checks explicit files)
//   node contrib/opus/tools/pc_ephemeral_lint.js --self-test  (runs built-in self-test; exits 1 on failure)
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');

// Shared infrastructure folders/files directly under voidsworn_test that scripts legitimately read or reference.
// Anything else created or referenced at the top level should go through New-EphemeralDir under _ephemeral\.
const ALLOWED_TOP_LEVEL = new Set([
  '_ephemeral',
  'tools_live',
  'node',
  'godot',
  'blender',
  'ffmpeg',
  'python',
  'build',
  'slots',
  'queue',
  'queue_b',
  'work217',
  'board',
  'salvage',
  'repo-mirror.git',
  'relay-mirror.git',
  'relay2-mirror.git',
  'gpu_go.txt',
  'godot_path.txt',
  'janitor_keep.txt',
  'manifest_drift',
  'pc_status.json',
  'bench207_settings.txt',
  'pc_daemon',
  'models',
  'trellis2',
  'tools',
]);

function isJobScriptPath(relPath) {
  const norm = String(relPath).replace(/\\/g, '/').replace(/^\.\//, '');
  if (!/\.(?:bat|cmd|ps1)$/i.test(norm)) return false;
  if (/(?:_selftest|_tests)\.(?:bat|cmd|ps1)$/i.test(norm)) return false;
  return /^(?:tools\/pc\/jobs\/|contrib\/[^/]+\/pc\/)/i.test(norm);
}

function isCommentLine(line, isPs1) {
  if (isPs1) return /^\s*#/.test(line);
  return /^\s*@?(?:rem(?:\s|$)|::)/i.test(line);
}

function normalizeSegment(raw) {
  return String(raw || '').trim().replace(/^["']+|["']+$/g, '').replace(/[\\\/].*$/, '');
}

function isAllowedTopLevel(segment) {
  const clean = normalizeSegment(segment).toLowerCase();
  if (!clean) return true;
  if (ALLOWED_TOP_LEVEL.has(clean)) return true;
  return false;
}

function lintText(text, fileName = 'script') {
  const isPs1 = /\.ps1$/i.test(fileName);
  const lines = String(text || '').split(/\r?\n/);
  const warnings = [];
  const seen = new Set();
  const warn = (lineNum, message) => {
    const key = `${lineNum}|${message}`;
    if (seen.has(key)) return;
    seen.add(key);
    warnings.push(`WARN pc_ephemeral_lint: ${fileName}:${lineNum}: ${message}`);
  };

  // Track PowerShell variables known to hold the voidsworn_test root or a direct top-level child of it.
  const rootVars = new Set(['vt', 'pcroot', 'voidswornroot', 'voidsworntest', 'vroot']);
  const topLevelChildVars = new Map(); // varName (lowercase) -> { line, child }

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const lineNum = i + 1;
    if (isCommentLine(line, isPs1)) continue;

    // 1. Literal %VT%\<seg>, !VT!\<seg>, or voidsworn_test\<seg> / voidsworn_test/<seg>
    const literalRe = /(?:%VT%|!VT!|voidsworn_test)[\\\/]([^"'\\\/\s&|<>);,]+)/gi;
    for (const m of line.matchAll(literalRe)) {
      const seg = normalizeSegment(m[1]);
      if (!seg) continue;
      if (isAllowedTopLevel(seg)) continue;
      warn(lineNum, `literal %VT%/voidsworn_test top-level path '${seg}'; use New-EphemeralDir under _ephemeral\\ for disposable scratch`);
    }

    if (!isPs1) continue;

    // Track variables assigned the voidsworn_test root in PowerShell.
    const rootAssign = /^\s*\$([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+)$/.exec(line);
    if (rootAssign) {
      const varName = rootAssign[1].toLowerCase();
      const rhs = rootAssign[2];
      if (/voidsworn_test(?=["']|\s|$)/i.test(rhs) && !/voidsworn_test[\\\/][^"'\\\/\s]+/i.test(rhs)) {
        rootVars.add(varName);
      }
    }

    // 2. Join-Path top-level folder creation in PowerShell.
    // 2a. Direct inline Join-Path inside mkdir / md / New-Item -ItemType Directory / [IO.Directory]::CreateDirectory
    const createCallRe = /(?:\bNew-Item\b[^\r\n]*-ItemType\s+["']?Directory["']?|\[(?:System\.)?IO\.Directory\]::CreateDirectory\b|\b(?:mkdir|md)\b)/i;
    const inlineJoinRe = /Join-Path\s+(?:-Path\s+)?(?:\$([A-Za-z_][A-Za-z0-9_]*)|\([^)]*voidsworn_test[^)]*\)|["'][^"']*voidsworn_test["'])\s+(?:-ChildPath\s+)?(?:["']([^"']+)["']|\$([A-Za-z_][A-Za-z0-9_]*)|([^\s)"';|]+))/gi;

    let matchedInline = false;
    if (createCallRe.test(line)) {
      for (const m of line.matchAll(inlineJoinRe)) {
        const baseVar = m[1] ? m[1].toLowerCase() : null;
        if (baseVar && !rootVars.has(baseVar)) continue;
        const rawChild = m[2] || (m[3] ? '$' + m[3] : m[4] || '');
        const seg = normalizeSegment(rawChild);
        if (m[2] && isAllowedTopLevel(seg)) continue;
        matchedInline = true;
        warn(lineNum, `Join-Path top-level folder creation ('${rawChild}') under voidsworn_test; use New-EphemeralDir under _ephemeral\\`);
      }
    }

    // 2b. Track `$dir = Join-Path $vt <child>` and warn when `$dir` is passed to folder creation.
    if (rootAssign && !matchedInline) {
      const varName = rootAssign[1].toLowerCase();
      const rhs = rootAssign[2];
      const jp = /Join-Path\s+(?:-Path\s+)?(?:\$([A-Za-z_][A-Za-z0-9_]*)|\([^)]*voidsworn_test[^)]*\)|["'][^"']*voidsworn_test["'])\s+(?:-ChildPath\s+)?(?:["']([^"']+)["']|\$([A-Za-z_][A-Za-z0-9_]*)|([^\s)"';|]+))/i.exec(rhs);
      if (jp) {
        const baseVar = jp[1] ? jp[1].toLowerCase() : null;
        if (!baseVar || rootVars.has(baseVar)) {
          const rawChild = jp[2] || (jp[3] ? '$' + jp[3] : jp[4] || '');
          const seg = normalizeSegment(rawChild);
          if (!(jp[2] && isAllowedTopLevel(seg))) {
            topLevelChildVars.set(varName, { line: lineNum, child: rawChild });
          } else {
            topLevelChildVars.delete(varName);
          }
        }
      } else if (!/voidsworn_test/i.test(rhs)) {
        topLevelChildVars.delete(varName);
      }
    }

    if (createCallRe.test(line) && !matchedInline) {
      for (const [varName, info] of topLevelChildVars.entries()) {
        const refRe = new RegExp(`\\$${varName}\\b`, 'i');
        if (refRe.test(line)) {
          warn(lineNum, `Join-Path top-level folder creation via $${varName} ('${info.child}', line ${info.line}); use New-EphemeralDir under _ephemeral\\`);
        }
      }
    }
  }

  return warnings;
}

function lintFiles(files) {
  const warnings = [];
  for (const file of files) {
    if (!fs.existsSync(file)) continue;
    const rel = path.relative(ROOT, file).replace(/\\/g, '/');
    const text = fs.readFileSync(file, 'utf8');
    warnings.push(...lintText(text, rel));
  }
  return warnings;
}

function allJobFiles() {
  const out = [];
  const walk = dir => {
    if (!fs.existsSync(dir)) return;
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (isJobScriptPath(path.relative(ROOT, full))) out.push(full);
    }
  };
  walk(path.join(ROOT, 'tools/pc/jobs'));
  const contrib = path.join(ROOT, 'contrib');
  if (fs.existsSync(contrib)) {
    for (const entry of fs.readdirSync(contrib, { withFileTypes: true })) {
      if (entry.isDirectory()) walk(path.join(contrib, entry.name, 'pc'));
    }
  }
  return out.sort();
}

function changedJobFiles() {
  const git = args => spawnSync('git', args, { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, windowsHide: true });
  const base = git(['rev-parse', '--verify', '--quiet', 'origin/main']);
  if (base.status !== 0) return { skip: 'SKIP pc_ephemeral_lint: origin/main is missing, nothing to compare', files: [] };
  const diff = git(['diff', '--name-only', '-z', '--diff-filter=AM', 'origin/main...HEAD']);
  if (diff.status !== 0) {
    const first = String(diff.stderr || '').trim().split(/\r?\n/)[0] || 'git diff failed';
    return { skip: `SKIP pc_ephemeral_lint: could not compare with origin/main (${first})`, files: [] };
  }
  const files = diff.stdout.split('\0').filter(Boolean).filter(isJobScriptPath).map(p => path.join(ROOT, p));
  return { skip: '', files };
}

function selfTest() {
  const cases = [
    [
      'warns on literal %VT% top-level scratch in .bat',
      'tools/pc/jobs/demo.bat',
      '@echo off\nset "VT=%USERPROFILE%\\Downloads\\voidsworn_test"\nmkdir "%VT%\\my_scratch"\n',
      1,
      /literal %VT%\/voidsworn_test top-level path 'my_scratch'/,
    ],
    [
      'warns on literal voidsworn_test top-level path in .bat',
      'tools/pc/jobs/demo2.bat',
      'set "OUT=%USERPROFILE%\\Downloads\\voidsworn_test\\opus9999"\n',
      1,
      /literal %VT%\/voidsworn_test top-level path 'opus9999'/,
    ],
    [
      'allows %VT%\\_ephemeral and shared infra paths in .bat',
      'tools/pc/jobs/good.bat',
      '@echo off\nrem %VT%\\comment_ignored\nset "VT=%USERPROFILE%\\Downloads\\voidsworn_test"\nset "TL=%VT%\\tools_live\\current.txt"\nset "E=%VT%\\_ephemeral\\job_scratch\\r1"\n',
      0,
      null,
    ],
    [
      'warns on inline Join-Path top-level folder creation in .ps1',
      'tools/pc/jobs/bad_inline.ps1',
      '$vt = Join-Path $env:USERPROFILE "Downloads\\voidsworn_test"\nNew-Item -ItemType Directory -Force -Path (Join-Path $vt "my_tmp")\n',
      1,
      /Join-Path top-level folder creation \('my_tmp'\)/,
    ],
    [
      'warns on two-line Join-Path variable folder creation in .ps1',
      'tools/pc/jobs/bad_var.ps1',
      '$myRoot = Join-Path $env:USERPROFILE "Downloads\\voidsworn_test"\n$scratch = Join-Path $myRoot $jobName\n[IO.Directory]::CreateDirectory($scratch)\n',
      1,
      /Join-Path top-level folder creation via \$scratch \('\$jobName', line 2\)/,
    ],
    [
      'warns on nested Join-Path voidsworn_test folder creation in .ps1',
      'tools/pc/jobs/bad_nested.ps1',
      'mkdir (Join-Path (Join-Path $env:USERPROFILE "Downloads\\voidsworn_test") "job42")\n',
      1,
      /Join-Path top-level folder creation \('job42'\)/,
    ],
    [
      'warns on named -Path/-ChildPath Join-Path folder creation in .ps1',
      'tools/pc/jobs/bad_named.ps1',
      '$vt = Join-Path $env:USERPROFILE "Downloads\\voidsworn_test"\nNew-Item -ItemType Directory -Path (Join-Path -Path $vt -ChildPath "named_scratch")\n',
      1,
      /Join-Path top-level folder creation \('named_scratch'\)/,
    ],
    [
      'allows New-EphemeralDir and _ephemeral Join-Path in .ps1',
      'tools/pc/jobs/good.ps1',
      '# mkdir (Join-Path $vt "ignored_comment")\n$vt = Join-Path $env:USERPROFILE "Downloads\\voidsworn_test"\n$eph = New-EphemeralDir -Kind job_scratch -RunId r1 -CeilingSeconds 3600 -Rebuildable\n[IO.Directory]::CreateDirectory((Join-Path $eph.Path "sub"))\n[IO.Directory]::CreateDirectory((Join-Path $vt "_ephemeral"))\n',
      0,
      null,
    ],
    [
      'ignores comments and non-create infra reads in .ps1',
      'tools/pc/jobs/read_only.ps1',
      '$vt = Join-Path $env:USERPROFILE "Downloads\\voidsworn_test"\n$cur = Get-Content (Join-Path $vt "tools_live\\current.txt")\n',
      0,
      null,
    ],
  ];
  let bad = 0;
  for (const [name, file, src, wantCount, pattern] of cases) {
    const got = lintText(src, file);
    const ok = got.length === wantCount && (!pattern || got.some(line => pattern.test(line)));
    if (!ok) {
      bad++;
      console.log(`FAIL ${name}: got ${JSON.stringify(got)}, expected ${wantCount} match(es)`);
    }
  }
  if (bad) {
    console.log(`FAIL pc_ephemeral_lint self-test: ${bad} wrong of ${cases.length}`);
    return 1;
  }
  console.log(`PASS pc_ephemeral_lint self-test: ${cases.length} cases`);
  return 0;
}

if (require.main === module) {
  const args = process.argv.slice(2);
  if (args.includes('--self-test')) {
    process.exitCode = selfTest();
  } else {
    try {
      let files;
      if (args.includes('--all')) {
        files = allJobFiles();
      } else if (args.length) {
        files = args.map(a => path.resolve(a));
      } else {
        const diff = changedJobFiles();
        if (diff.skip) { console.log(diff.skip); process.exitCode = 0; return; }
        files = diff.files;
      }
      const warnings = lintFiles(files);
      for (const w of warnings) console.log(w);
    } catch (e) {
      console.log('SKIP pc_ephemeral_lint: ' + String(e && e.message).replace(/[\r\n]+/g, ' '));
    }
    process.exitCode = 0;
  }
}

module.exports = { lintText, lintFiles, isJobScriptPath, isAllowedTopLevel, ALLOWED_TOP_LEVEL };
