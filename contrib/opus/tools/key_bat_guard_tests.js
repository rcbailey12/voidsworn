'use strict';

// Refs #2340. A key setup batch is a manual entry point, never a job or test command.
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const root = path.resolve(__dirname, '../../..');
const pc = path.join(root, 'tools/pc');
const launchName = /_key\.bat\b/i;
const guardLine = 'powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0key_prompt_guard.ps1" "%~f0" >nul 2>&1';
const refuseLine = '(echo Open this key setup from the PC root with a console. & exit /b 1)';

function allowedReference(file, line) {
  if (/^\s*(?:rem\b|::|#|\/\/)/i.test(line)) return true;
  // Exact read-only or display uses. A new reference should be reviewed, not silently treated as safe.
  if (file === 'tools/pc/runner_selftest.js') return /^const openaiKeyBat = read\(path\.join\(here, 'openai_api_key\.bat'\)\);$/.test(line) ||
    /^\s*assert\(read\(path\.join\(spendOut, 'result\.txt'\)\)\.includes\('no OpenAI API key saved: run OPENAI_API_KEY\.bat'\)\);$/.test(line);
  if (file === 'contrib/opus/tools/issue2320_bats_tests.js') return /^\s*\['(?:claude_api|openai_api|kimi_code|elevenlabs_api)_key\.bat', '[A-Z_]+'],$/.test(line);
  if (file === 'tools/pc/work_issue.ps1') return /^\s*if \(-not \$env:VOIDSWORN_OPENAI_API_KEY\) \{ throw 'no OpenAI API key saved: run OPENAI_API_KEY\.bat' \}$/.test(line);
  if (file === 'tools/pc/work_issue.bat') return /^(?:if \/i "%KEY_NAME%"=="VOIDSWORN_CLAUDE_API_KEY" set "KEY_SETUP=CLAUDE_API_KEY\.bat"|if \/i "%ARM%"=="openai" set "KEY_SETUP=OPENAI_API_KEY\.bat")$/.test(line);
  if (file === 'contrib/opus/tools/sound/elevenlabs_gen.js') return /^\s*if \(!key\) \{ console\.log\('FAILED: no key saved\. Double-click ELEVENLABS_API_KEY\.bat first\.'\); return 2; \}$/.test(line);
  return false;
}

const git = spawnSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', 'tools', 'contrib'],
  { cwd: root, encoding: 'utf8', windowsHide: true });
assert.equal(git.status, 0, git.error || git.stderr);
for (const file of new Set(git.stdout.split('\0'))) {
  if (!/\.(?:bat|cmd|ps1|psm1|py|js|[cm]js|ts|sh|rb|pl|vbs|lua|ahk)$/i.test(file)) continue;
  const full = path.join(root, file);
  if (!fs.existsSync(full)) continue;
  for (const [i, line] of fs.readFileSync(full, 'utf8').split(/\r?\n/).entries()) {
    assert(!launchName.test(line) || allowedReference(file, line), file + ':' + (i + 1) + ' refers to a manual-only key setup batch');
  }
}
// The legacy hint variable can be displayed, never indirectly executed.
const work = fs.readFileSync(path.join(pc, 'work_issue.bat'), 'utf8');
for (const line of work.split(/\r?\n/).filter(l => /[%!]KEY_SETUP[%!]/i.test(l))) {
  assert.equal(line, 'if not defined %KEY_NAME% (echo no %KEY_NAME% saved: run %KEY_SETUP% >> "%O%\\result.txt" & goto :setupfail)');
}

const names = fs.readdirSync(pc).filter(n => /_key\.bat$/i.test(n));
assert(names.length >= 4, 'the four manual setters are present');
for (const name of names) {
  const lines = fs.readFileSync(path.join(pc, name), 'utf8').split(/\r?\n/);
  assert.deepEqual(lines.slice(0, 3), ['@echo off', 'setlocal EnableExtensions DisableDelayedExpansion', guardLine + ' || ' + refuseLine], name);
  assert(lines.some(line => /Read-Host\b.*-AsSecureString|-AsSecureString\b.*Read-Host/i.test(line)), name);
}

if (process.platform === 'win32') {
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'key-guard-'));
  const fakeRoot = path.join(profile, 'Downloads', 'voidsworn_test');
  try {
    const suffix = 'fixture_' + 'key' + '.bat';
    const guard = path.join(pc, 'key_prompt_guard.ps1');
    const candidates = ['./', 'board_c/repo/tools/pc', 'tools_live/abcdef/pc', 'build/tools'].map(folder => {
      const target = path.join(fakeRoot, folder, suffix);
      fs.mkdirSync(path.dirname(target), { recursive: true });
      fs.writeFileSync(target, 'fixture only, never run');
      return target;
    });
    const env = { ...process.env, USERPROFILE: profile, FIX_GUARD: guard, FIX_PATHS: candidates.join('|') };
    const run = args => spawnSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', ...args],
      { env, windowsHide: true, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], timeout: 30000 });
    const locations = run(['-Command', '. $env:FIX_GUARD -Library; foreach ($p in ($env:FIX_PATHS -split "\\|")) { Test-KeyPromptLocation $p $env:USERPROFILE }']);
    assert.equal(locations.status, 0, locations.error || locations.stderr);
    assert.deepEqual(locations.stdout.trim().split(/\r?\n/), ['True', 'False', 'False', 'False']);
    const noConsole = run(['-Command', '. $env:FIX_GUARD -Library; Test-KeyPromptAllowed (($env:FIX_PATHS -split "\\|")[0]) $env:USERPROFILE']);
    assert.equal(noConsole.status, 0, noConsole.error || noConsole.stderr);
    assert.equal(noConsole.stdout.trim(), 'False');
    const redirected = run(['-File', guard, candidates[0]]);
    assert.equal(redirected.status, 1, redirected.error || redirected.stderr);
    assert.equal(redirected.stdout + redirected.stderr, '');
  } finally { fs.rmSync(profile, { recursive: true, force: true }); }
}
console.log('PASS: every key batch guards its location and console before prompting, and no job or test launches it');
