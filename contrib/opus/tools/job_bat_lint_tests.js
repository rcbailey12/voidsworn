'use strict';
// Issue 3513: regression fixtures for contrib/opus/tools/job_bat_lint.js.
// Tests ONLY on tiny isolated TEMP fixtures with PC_RUNNER_TEST=1; never touches live PC folders.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const lint = require('./job_bat_lint.js');
const LINT_CLI = path.join(__dirname, 'job_bat_lint.js');
const TEST_ENV = { ...process.env, PC_RUNNER_TEST: '1' };

let passed = 0;
let failed = 0;

function check(label, fn) {
  try {
    fn();
    passed++;
    console.log('PASS ' + label);
  } catch (err) {
    failed++;
    console.error('FAIL ' + label + ': ' + (err && err.message ? err.message : String(err)));
  }
}

function runCli(args) {
  const r = spawnSync(process.execPath, [LINT_CLI, ...args], {
    cwd: lint.ROOT,
    env: TEST_ENV,
    encoding: 'utf8',
    windowsHide: true,
    timeout: 60000,
  });
  assert.ifError(r.error);
  return { status: r.status, output: (r.stdout || '') + (r.stderr || '') };
}

function crlf(lines) {
  return lines.join('\r\n') + '\r\n';
}

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'job-bat-lint-3513-'));

function makeCaseDir(name) {
  const dir = path.join(tmpRoot, name);
  fs.mkdirSync(dir, { recursive: true });
  return dir;
}

try {
  // ------------------------------------------------------------------ 1. FT3123R3 exact regression fixture
  check('FT3123R3 broken fixture catches solo + look_bench and PS 5.1 Object[] -> Double cast trap', () => {
    const dir = makeCaseDir('ft3123r3-broken');
    const worker = path.join(dir, 'OPUS3123_FRAMETIME2.bat');
    const wrapper = path.join(dir, 'q_gpu3123r3_ft.bat');
    fs.writeFileSync(worker, crlf([
      '@echo off',
      'setlocal EnableExtensions',
      'set "FT_SELF=%~f0"',
      'set "LBAT=%VT%\\tools_live\\abc\\pc\\jobs\\look_bench.bat"',
      'call "%LBAT%" 41f20875e09f20ed3d1798b4a6b00fb1271d28b5 none',
      'call :ps summary',
      'exit /b %ERRORLEVEL%',
      ':ps',
      'powershell -NoProfile -Command "$ErrorActionPreference=\'Stop\'; $source=[IO.File]::ReadAllText($env:FT_SELF); & ([scriptblock]::Create(($source -split \'(?m)^:powershell\\r?$\', 2)[1]))"',
      'exit /b %ERRORLEVEL%',
      ':powershell',
      'function Summary($tf) {',
      '    $frames = @()',
      '    $frames += @(Get-Content -LiteralPath $tf -Raw | ConvertFrom-Json | ForEach-Object { [double]$_.frame })',
      '    Write-Output $frames.Count',
      '}',
    ]));
    fs.writeFileSync(wrapper, crlf([
      '@echo off',
      'rem PC_GPU_QUEUE=solo',
      `call "${worker}"`,
      'exit /b %ERRORLEVEL%',
    ]));

    const res = runCli(['--file', wrapper]);
    assert.equal(res.status, 1, 'expected broken FT3123R3 wrapper to fail:\n' + res.output);
    assert.match(res.output, /PC_GPU_QUEUE=solo cannot be paired with look_bench/, res.output);
    assert.match(res.output, /OPUS3123_FRAMETIME2\.bat:14: \[ps51-convertfrom-json-pipeline\]/, res.output);
  });

  check('FT3123R3 fixed fixture passes with staged booking and (... | ConvertFrom-Json) unrolling', () => {
    const dir = makeCaseDir('ft3123r3-fixed');
    const worker = path.join(dir, 'OPUS3123_FRAMETIME3.bat');
    const wrapper = path.join(dir, 'q_gpu3123r4_ft.bat');
    fs.writeFileSync(worker, crlf([
      '@echo off',
      'setlocal EnableExtensions',
      'set "FT_SELF=%~f0"',
      'set "LBAT=%VT%\\tools_live\\abc\\pc\\jobs\\look_bench.bat"',
      'call "%LBAT%" 41f20875e09f20ed3d1798b4a6b00fb1271d28b5 none',
      'call :ps summary',
      'exit /b %ERRORLEVEL%',
      ':ps',
      'powershell -NoProfile -Command "$ErrorActionPreference=\'Stop\'; $source=[IO.File]::ReadAllText($env:FT_SELF); & ([scriptblock]::Create(($source -split \'(?m)^:powershell\\r?$\', 2)[1]))"',
      'exit /b %ERRORLEVEL%',
      ':powershell',
      'function Summary($tf) {',
      '    $frames = @()',
      '    $frames += @((Get-Content -LiteralPath $tf -Raw | ConvertFrom-Json) | ForEach-Object { [double]$_.frame })',
      '    Write-Output $frames.Count',
      '}',
    ]));
    fs.writeFileSync(wrapper, crlf([
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      `call "${worker}"`,
      'exit /b %ERRORLEVEL%',
    ]));

    const res = runCli(['--file', wrapper]);
    assert.equal(res.status, 0, 'expected fixed FT3123R3 wrapper to pass:\n' + res.output);
    assert.match(res.output, /^PASS: job_bat_lint checked 2 bat\(s\)/m, res.output);
  });

  if (process.platform === 'win32') {
    check('Windows PowerShell 5.1 reproduces FT3123R3 Object[] -> Double throw and passes fixed unroll', () => {
      const dir = makeCaseDir('ps51-runtime-repro');
      const trace = path.join(dir, 'trace_base_s1.json');
      fs.writeFileSync(trace, '[{"frame":8.5},{"frame":14.25}]\n', 'utf8');
      const env = { ...TEST_ENV, FIX_TF: trace };
      // Both bare ConvertFrom-Json | ForEach-Object AND @(ConvertFrom-Json) | ForEach-Object throw in PS 5.1!
      for (const expr of [
        "$ErrorActionPreference='Stop'; @(Get-Content -LiteralPath $env:FIX_TF -Raw | ConvertFrom-Json | ForEach-Object { [double]$_.frame })",
        "$ErrorActionPreference='Stop'; (@(Get-Content -LiteralPath $env:FIX_TF -Raw | ConvertFrom-Json) | ForEach-Object { [double]$_.frame })",
      ]) {
        const broken = spawnSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', expr],
          { env, encoding: 'utf8', windowsHide: true, timeout: 15000 });
        assert.notEqual(broken.status, 0, 'PS 5.1 must throw on: ' + expr);
        assert.match((broken.stderr || '') + (broken.stdout || ''), /Cannot convert.*System\.Object\[\].*System\.Double/i);
      }

      const fixed = spawnSync('powershell.exe', [
        '-NoProfile', '-NonInteractive', '-Command',
        "$ErrorActionPreference='Stop'; ((Get-Content -LiteralPath $env:FIX_TF -Raw | ConvertFrom-Json) | ForEach-Object { [double]$_.frame }) -join ','",
      ], { env, encoding: 'utf8', windowsHide: true, timeout: 15000 });
      assert.equal(fixed.status, 0, fixed.stderr || fixed.stdout);
      assert.equal((fixed.stdout || '').trim(), '8.5,14.25');
    });
  }

  // ------------------------------------------------------------------ 2. Queue booking vs look_bench
  check('PC_GPU_QUEUE rules reject solo, shared, omitted staged, and malformed marks with look_bench', () => {
    const dir = makeCaseDir('queue-rules');

    const soloSelf = path.join(dir, 'solo_self.bat');
    fs.writeFileSync(soloSelf, crlf(['@echo off', 'rem PC_GPU_QUEUE=solo', 'call "%~dp0look_bench.bat" HEAD main']));
    assert.match(lint.lintFiles([soloSelf], { parsePowerShell: false }).problems.join('\n'), /PC_GPU_QUEUE=solo cannot be paired with look_bench/);

    const sharedTscn = path.join(dir, 'shared_tscn.bat');
    fs.writeFileSync(sharedTscn, crlf(['@echo off', 'rem PC_GPU_QUEUE=shared 1 4', 'call "%JW%" run 600 "%JW_GODOT%" res://bench/look_bench.tscn']));
    assert.match(lint.lintFiles([sharedTscn], { parsePowerShell: false }).problems.join('\n'), /PC_GPU_QUEUE=shared cannot be paired with look_bench/);

    const omittedStaged = path.join(dir, 'omitted_staged.bat');
    fs.writeFileSync(omittedStaged, crlf(['@echo off', 'call "%~dp0look_bench.bat" HEAD main']));
    assert.match(lint.lintFiles([omittedStaged], { parsePowerShell: false }).problems.join('\n'), /omits rem PC_GPU_QUEUE=staged/);
    assert.deepEqual(lint.lintFiles([omittedStaged], { preQueue: false, parsePowerShell: false }).problems, []);

    const importOnly = path.join(dir, 'solo_import_only.bat');
    fs.writeFileSync(importOnly, crlf(['@echo off', 'rem PC_GPU_QUEUE=solo', 'call "%~dp0look_bench_import.bat" "%G%" "%O%\\import.txt"']));
    assert.deepEqual(lint.lintFiles([importOnly], { parsePowerShell: false }).problems, []);

    const malformed = path.join(dir, 'malformed_queue.bat');
    fs.writeFileSync(malformed, crlf(['@echo off', 'rem PC_GPU_QUEUE=turbo', 'exit /b 0']));
    assert.match(lint.lintFiles([malformed], { parsePowerShell: false }).problems.join('\n'), /invalid PC_GPU_QUEUE declaration/);
  });

  check('Multi-file lint catches solo + look_bench in both solo-first and staged-first orders', () => {
    const dir = makeCaseDir('two-wrappers-shared-worker');
    const worker = path.join(dir, 'shared_look_worker.bat');
    const stagedWrapper = path.join(dir, 'q_staged_wrapper.bat');
    const soloWrapper = path.join(dir, 'q_solo_wrapper.bat');
    fs.writeFileSync(worker, crlf([
      '@echo off',
      'call "%~dp0look_bench.bat" HEAD main',
      'exit /b %ERRORLEVEL%',
    ]));
    fs.writeFileSync(stagedWrapper, crlf([
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      `call "${worker}"`,
      'exit /b %ERRORLEVEL%',
    ]));
    fs.writeFileSync(soloWrapper, crlf([
      '@echo off',
      'rem PC_GPU_QUEUE=solo',
      `call "${worker}"`,
      'exit /b %ERRORLEVEL%',
    ]));

    for (const [label, pair] of [
      ['solo-first', [soloWrapper, stagedWrapper]],
      ['staged-first', [stagedWrapper, soloWrapper]],
    ]) {
      const res = lint.lintFiles(pair, { parsePowerShell: false });
      assert.equal(res.batCount, 3, `${label}: expected 3 distinct bats counted, got ${res.batCount}`);
      assert.equal(res.problems.length, 1, `${label}: expected 1 problem, got:\n` + res.problems.join('\n'));
      assert.match(res.problems[0], /q_solo_wrapper\.bat:1: PC_GPU_QUEUE=solo cannot be paired with look_bench/, `${label}: ${res.problems[0]}`);
      assert.match(res.problems[0], /shared_look_worker\.bat:2/, `${label}: ${res.problems[0]}`);

      const cli = runCli(['--file', pair[0], '--file', pair[1]]);
      assert.equal(cli.status, 1, `${label} CLI: expected exit 1:\n` + cli.output);
      assert.match(cli.output, /q_solo_wrapper\.bat:1: PC_GPU_QUEUE=solo cannot be paired with look_bench/, cli.output);
    }
  });

  // ------------------------------------------------------------------ 3. Line endings & BOM
  check('CRLF check catches LF-only, mixed CRLF/LF, and UTF-8 BOM while passing clean CRLF', () => {
    const lf = lint.checkLineEndings('@echo off\necho hi\n', 'lf.bat');
    assert.equal(lf.length, 1);
    assert.match(lf[0], /lf\.bat:1: LF-only line endings/);

    const mixed = lint.checkLineEndings('@echo off\r\necho a\necho b\r\n', 'mixed.bat');
    assert.equal(mixed.length, 1);
    assert.match(mixed[0], /mixed\.bat:2: mixed line endings/);

    const bom = lint.checkLineEndings('\uFEFF@echo off\r\necho hi\r\n', 'bom.bat');
    assert.equal(bom.length, 1);
    assert.match(bom[0], /UTF-8 BOM/);

    assert.deepEqual(lint.checkLineEndings('@echo off\r\necho hi\r\n', 'clean.bat'), []);
  });

  // ------------------------------------------------------------------ 4. Parentheses in JW_STEP
  check('JW_STEP check catches parentheses in quoted and unquoted values and ignores outer if blocks', () => {
    const badQuoted = lint.checkJwStep(crlf(['@echo off', 'set "JW_STEP=scene gate (1080p)" & call "%JW%" run 60 x']), 'q.bat');
    assert.equal(badQuoted.length, 1);
    assert.match(badQuoted[0], /q\.bat:2: JW_STEP value must not contain parentheses/);

    const badUnquoted = lint.checkJwStep(crlf(['@echo off', 'set JW_STEP=step (1) & call "%JW%" run 60 x']), 'u.bat');
    assert.equal(badUnquoted.length, 1);
    assert.match(badUnquoted[0], /u\.bat:2: JW_STEP value must not contain parentheses/);

    const badInsideIf = lint.checkJwStep(crlf(['@echo off', 'if "%1"=="new" (set "JW_STEP=new (gate)" & call "%JW%" run 60 x)']), 'ifbad.bat');
    assert.equal(badInsideIf.length, 1);

    const goodLines = crlf([
      '@echo off',
      'rem set "JW_STEP=commented (ok)"',
      'set "JW_STEP=new scene_gate base" & call "%JW%" run 60 x',
      'if "%1"=="new" (set "JW_STEP=new gate" & call "%JW%" run 60 x)',
      'if "%1"=="new" (set JW_STEP=new gate)',
      'if "%A%"=="(x)" set "JW_STEP=clean step"',
    ]);
    assert.deepEqual(lint.checkJwStep(goodLines, 'good.bat'), []);
  });

  // ------------------------------------------------------------------ 5. Inline PS & sibling .ps1 parser + static lint
  check('Inline PowerShell and sibling .ps1 checks catch syntax errors and PS 5.1 traps', () => {
    const dir = makeCaseDir('ps-errors');
    const bat = path.join(dir, 'bad_ps.bat');
    const helper = path.join(dir, 'helper.ps1');
    fs.writeFileSync(bat, crlf([
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      'powershell -NoProfile -Command "$x = [double]@(1, 2); if (-not Test-Path $env:TEMP) { exit 1 }"',
      'powershell -NoProfile -Command ^',
      '  "$a = 1;" ^',
      '  "if ($a -eq 1 { Write-Output $a }"',
      'powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0helper.ps1"',
      'exit /b 0',
      ':powershell',
      'function Broken($s) {',
      '    Write-Output ("{0}" -f $(if ($true) { "a" } else { \'\' })))',
      '}',
    ]));
    fs.writeFileSync(helper, [
      '$val = $env:MISSING ?? "fallback"',
      '$rows = Get-Content -Raw $env:FIX | ConvertFrom-Json | Where-Object { $_.ok }',
      'if ($true) { Write-Output "ok" } && Write-Output "chain"',
      '$cfg = Get-Content -Raw $env:FIX | ConvertFrom-Json -AsHashtable',
    ].join('\n') + '\n', 'utf8');

    const res = lint.lintFiles([bat]);
    const out = res.problems.join('\n');
    assert.match(out, /\[ps51-scalar-cast-array\]/, out);
    assert.match(out, /\[ps51-not-test-path-parens\]/, out);
    assert.match(out, /helper\.ps1:1: \[ps51-ps7-null-coalesce\]/, out);
    assert.match(out, /helper\.ps1:2: \[ps51-convertfrom-json-pipeline\]/, out);
    assert.match(out, /helper\.ps1:3: \[ps51-ps7-pipeline-chain\]/, out);
    assert.match(out, /helper\.ps1:4: \[ps51-convertfrom-json-flag\]/, out);
    if (res.engine) {
      assert.match(out, /bad_ps\.bat:5: PowerShell syntax error.*\(command PowerShell\)/, out);
      assert.match(out, /bad_ps\.bat:11: PowerShell syntax error.*\(polyglot PowerShell\)/, out);
    }

    // Comments and plain strings must not trigger static PS 5.1 rules; $(...) inside double quotes and @(... | ConvertFrom-Json) | ... must.
    const cleanPs = [
      '# ConvertFrom-Json | ForEach-Object { [double]$_.frame }',
      '$msg = "ConvertFrom-Json | ForEach-Object && ??"',
      '$here = @\'',
      'ConvertFrom-Json | ForEach-Object',
      '\'@',
      '$ok = (Get-Content -Raw $p | ConvertFrom-Json) | ForEach-Object { [double]$_.frame }',
      'if (-not (Test-Path -LiteralPath $p)) { exit 1 }',
    ].join('\n');
    assert.deepEqual(lint.lintPowerShellStatic(cleanPs, 'clean.ps1', 1), []);

    const atWrapPipe = '@(Get-Content -Raw $p | ConvertFrom-Json) | ForEach-Object { [double]$_.frame }';
    assert.equal(lint.lintPowerShellStatic(atWrapPipe, 'atwrap.ps1', 1).length, 1);

    const subexpr = 'Write-Output "$(Get-Content -Raw $p | ConvertFrom-Json | ForEach-Object { [double]$_.frame })"';
    assert.equal(lint.lintPowerShellStatic(subexpr, 'sub.ps1', 1).length, 1);
  });

  check('--file mode ignores unrelated .ps1 files in a shared folder and writes UTF-8 BOM for inline PS', () => {
    const dir = makeCaseDir('shared-queue-folder-and-bom');
    const bat = path.join(dir, 'q_clean_job.bat');
    const unrelatedPs1 = path.join(dir, 'other_job_broken.ps1');
    const referencedPs1 = path.join(dir, 'used_helper.ps1');
    const varRefBat = path.join(dir, 'q_var_ref_job.bat');
    // U+0152 encodes as 0xC5 0x92 in UTF-8; without a BOM, Windows PS 5.1 decodes 0x92 as a closing right single quote!
    fs.writeFileSync(bat, crlf([
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      'powershell -NoProfile -Command "$s = \'\u0152\'; Write-Output $s"',
      'exit /b 0',
      ':powershell',
      'Write-Output \'\u0152\'',
    ]), 'utf8');
    fs.writeFileSync(unrelatedPs1, 'if ($true { $x = $a ?? $b }\n', 'utf8');
    fs.writeFileSync(referencedPs1, '$x = $a ?? $b\n', 'utf8');
    fs.writeFileSync(varRefBat, crlf([
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      'set "MY_HELPER=%~dp0used_helper.ps1"',
      'powershell -NoProfile -ExecutionPolicy Bypass -File "%MY_HELPER%"',
      'exit /b 0',
    ]), 'utf8');

    const cleanCli = runCli(['--file', bat]);
    assert.equal(cleanCli.status, 0, 'unrelated sibling .ps1 must not fail --file and UTF-8 inline PS must parse:\n' + cleanCli.output);

    const refCli = runCli(['--file', varRefBat]);
    assert.equal(refCli.status, 1, 'referenced -File .ps1 via bat variable must still be linted:\n' + refCli.output);
    assert.match(refCli.output, /used_helper\.ps1:1: \[ps51-ps7-null-coalesce\]/, refCli.output);
    assert.doesNotMatch(refCli.output, /other_job_broken\.ps1/, refCli.output);
  });

  // ------------------------------------------------------------------ 6. CLI fail-closed behavior
  check('CLI fails closed on missing --file argument or nonexistent path', () => {
    const missingArg = runCli(['--file']);
    assert.notEqual(missingArg.status, 0);
    assert.match(missingArg.output, /--file requires a path/);

    const missingFile = runCli(['--file', path.join(tmpRoot, 'does_not_exist.bat')]);
    assert.equal(missingFile.status, 1);
    assert.match(missingFile.output, /file not found/);
  });

  // ------------------------------------------------------------------ 7. Live tracked bats pass
  check('All tracked job bats and sibling .ps1 helpers pass job_bat_lint', () => {
    const res = lint.lintTracked();
    assert.deepEqual(res.problems, [], res.problems.join('\n'));
    assert.ok(res.batCount > 0, 'expected tracked job bats');
    assert.ok(res.psCount > 0, 'expected extracted inline PS blocks / sibling helpers');
  });
} finally {
  fs.rmSync(tmpRoot, { recursive: true, force: true });
}

console.log(failed
  ? `FAIL: job_bat_lint_tests had ${failed} failure(s) of ${passed + failed}`
  : `PASS: job_bat_lint_tests passed all ${passed} fixture and tracked-repo check(s)`);
process.exit(failed ? 1 : 0);
