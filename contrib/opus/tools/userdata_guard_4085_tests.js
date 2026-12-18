'use strict';
// Issue 4085 (Wave 1C): standing guard verifying:
//   1. Automated Godot test scripts (godot/**/test/*.gd) do not hardcode writes into Ryan's
//      real user:// save/options paths outside throwaway profiles.
//   2. Automated PC job scripts and test helpers do not enable un-isolated PC_REAL_PROFILE=1
//      or write directly into %APPDATA%/Godot/app_userdata/Voidsworn.
//   3. Throwaway profile guards remain intact in throwaway_profile.gd, godot_check_profile.js,
//      opus_job_head.bat, and prepush_check.js.
//   4. Wrapper pin provenance (opus_job_head.bat / opus_job_head.ps1) stamps and verifies
//      PC_PREPARED_TOOLS_VERSION + target 40-hex game SHA without silently drifting to latest.
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const inputs = require('./sparse_check_inputs')(ROOT);

const PROTECTED_USER_FILES = [
  'voidsworn_campaign.json',
  'voidsworn_campaign.json.bak',
  'voidsworn_campaign.json.tmp',
  'voidsworn_campaign.pre_wave3.json',
  'battle_opts.json',
  'board_look.cfg',
  'settings.json',
  'settings.json.bak',
  'campaign_map.json',
  'voidsworn_career.json',
  'career.json',
  'voidsworn_round.json',
  'round_save.json',
];

const PROTECTED_USER_RE = new RegExp(
  'user://(?:' + PROTECTED_USER_FILES.map(f => f.replace(/\./g, '\\.')).join('|') + ')(?=["\'\\s,;)])',
  'i'
);

function stripGdComments(line) {
  let inSingle = false;
  let inDouble = false;
  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (ch === '\\' && (inSingle || inDouble)) { i++; continue; }
    if (ch === "'" && !inDouble) inSingle = !inSingle;
    else if (ch === '"' && !inSingle) inDouble = !inDouble;
    else if (ch === '#' && !inSingle && !inDouble) return line.slice(0, i);
  }
  return line;
}

function scanGdTestScript(relPath, content) {
  const problems = [];
  const rawLines = String(content || '').split(/\r?\n/);
  const codeLines = rawLines.map(stripGdComments);
  const fullCode = codeLines.join('\n');

  // Track variable/const bindings holding a protected player user:// file path.
  const protectedVars = new Set();
  for (let i = 0; i < codeLines.length; i++) {
    const code = codeLines[i];
    if (!code.trim()) continue;

    const varBind = /\b(?:var|const)\s+([A-Za-z_][A-Za-z0-9_]*)\s*(?::[^=]*)?=\s*([^#]+)/.exec(code);
    if (varBind && PROTECTED_USER_RE.test(varBind[2])) {
      protectedVars.add(varBind[1]);
    }

    const m = PROTECTED_USER_RE.exec(code);
    if (m) {
      const target = m[0];
      const isDirectWrite =
        /FileAccess\.open\s*\([^)]*(?:WRITE|WRITE_READ|READ_WRITE)/.test(code) ||
        /\.(?:save|save_png|save_jpg|save_webp|store_string|store_buffer)\s*\(/.test(code) ||
        /DirAccess\.(?:remove_absolute|rename_absolute|copy_absolute)\s*\(/.test(code) ||
        /\b(?:save_path|prefs_path|cfg_path|options_path)\s*=\s*["']user:\/\//i.test(code);
      if (isDirectWrite) {
        problems.push(`${relPath}:${i + 1}: hardcoded write to player user:// path ${target}`);
      }
    }

    // Indirect write through a variable bound to a protected user:// path.
    for (const v of protectedVars) {
      const esc = v.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
      const openRe = new RegExp(`FileAccess\\.open\\s*\\(\\s*${esc}\\s*,\\s*FileAccess\\.(?:WRITE|WRITE_READ|READ_WRITE)\\b`);
      const saveRe = new RegExp(`\\.(?:save|save_png|save_jpg|save_webp)\\s*\\(\\s*${esc}\\b`);
      const rmRe = new RegExp(`DirAccess\\.(?:remove_absolute|rename_absolute|copy_absolute)\\s*\\(\\s*${esc}\\b`);
      if (openRe.test(code) || saveRe.test(code) || rmRe.test(code)) {
        problems.push(`${relPath}:${i + 1}: indirect write to player user:// path via ${v}`);
      }
    }

    // Direct literal user:// capture/scratch writes outside throwaway fixtures.
    if (/\.(?:save_png|save_jpg|save_webp)\s*\(\s*["']user:\/\/[^"']+["']/i.test(code)) {
      problems.push(`${relPath}:${i + 1}: direct image save to literal user:// path`);
    }
    if (/DirAccess\.make_dir_recursive(?:_absolute)?\s*\(\s*["']user:\/\/[^"']*["']/i.test(code)) {
      problems.push(`${relPath}:${i + 1}: direct DirAccess.make_dir_recursive on literal user:// path`);
    }

    if (relPath !== 'godot/ui/test/throwaway_profile_check.gd') {
      if (/AppData[\\/]+Roaming[\\/]+Godot[\\/]+app_userdata/i.test(code) ||
          /Godot[\\/]+app_userdata[\\/]+Voidsworn/i.test(code)) {
        problems.push(`${relPath}:${i + 1}: hardcoded real Godot app_userdata path in automated test`);
      }
    }
  }

  // Multiline FileAccess.open(...) / save(...) targeting a protected user:// path across line breaks.
  const multiOpenRe = /FileAccess\.open\s*\(\s*["'](user:\/\/[^"']+)["']\s*,\s*FileAccess\.(?:WRITE|WRITE_READ|READ_WRITE)\b/gis;
  let mm;
  while ((mm = multiOpenRe.exec(fullCode)) !== null) {
    if (PROTECTED_USER_RE.test(mm[1] + '"') && mm[0].includes('\n')) {
      const lineNo = fullCode.slice(0, mm.index).split('\n').length;
      problems.push(`${relPath}:${lineNo}: multiline write to player user:// path ${mm[1]}`);
    }
  }
  const multiSaveRe = /\.(?:save|save_png|save_jpg|save_webp)\s*\(\s*["'](user:\/\/[^"']+)["']\s*\)/gis;
  while ((mm = multiSaveRe.exec(fullCode)) !== null) {
    if (mm[0].includes('\n') && (PROTECTED_USER_RE.test(mm[1] + '"') || /\.(?:save_png|save_jpg|save_webp)\s*\(/i.test(mm[0]))) {
      const lineNo = fullCode.slice(0, mm.index).split('\n').length;
      problems.push(`${relPath}:${lineNo}: multiline save to literal user:// path ${mm[1]}`);
    }
  }
  return problems;
}

const PROFILE_SELFTEST_ALLOW = new Set([
  'contrib/opus/tools/godot_profile_tests.js',
  'contrib/opus/tools/first10min_3878_tests.ps1',
  'contrib/opus/tools/publish_station_tests.js',
  'contrib/opus/tools/userdata_guard_4085_tests.js',
  'tools/pc/runner_profile_selftest.ps1',
  'tools/pc/runner_selftest.js',
]);

const INTERACTIVE_PLAYER_ALLOW = new Set([
  'tools/pc/play.bat',
  'tools/pc/play_godot.bat',
  'tools/pc/play_godot_safe.bat',
  'tools/pc/Play_Voidsworn.bat',
  'tools/pc/Play_Voidsworn_Safe.bat',
  'tools/pc/run_timeout.ps1',
  'tools/pc/tmo.bat',
  // Legacy wrappers whose delegated callee/subroutine sets fresh APPDATA before engine launch:
  'tools/pc/jobs/player_path.bat',
  'tools/pc/jobs/performance_1780.bat',
]);

function stripJsBlockComments(text) {
  return String(text || '').replace(/\/\*[\s\S]*?\*\//g, m => m.replace(/[^\r\n]/g, ' '));
}

function stripHelperLineComment(raw, isBat, isPs) {
  if (isBat) {
    if (/^\s*@?(?:rem(?:\s|$)|::)/i.test(raw)) return '';
    return raw;
  }
  let inSingle = false;
  let inDouble = false;
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    if (ch === '\\' && !isPs && (inSingle || inDouble)) { i++; continue; }
    if (ch === '`' && isPs && inDouble) { i++; continue; }
    if (ch === "'" && !inDouble) inSingle = !inSingle;
    else if (ch === '"' && !inSingle) inDouble = !inDouble;
    else if (isPs && ch === '#' && !inSingle && !inDouble) return raw.slice(0, i);
    else if (!isPs && ch === '/' && raw[i + 1] === '/' && !inSingle && !inDouble) return raw.slice(0, i);
  }
  return raw;
}

function lineIsolatesAppData(code, recentLines) {
  if (/set\s+"?APPDATA=[^"\r\n]*(?:profile|temp|tmp|row|out|scratch)/i.test(code)) return true;
  if (/\$env:APPDATA\s*=\s*(?!\s*$)/i.test(code)) return true;
  if (/APPDATA\s*:\s*(?:profile|tmp|temp|dir)/i.test(code)) return true;
  if (/player_path_1119[\\/]run\.ps1/i.test(code)) return true;
  const window = recentLines.slice(-3).join('\n') + '\n' + code;
  if (/SetEnvironmentVariable\s*\(/i.test(code) && /['"]APPDATA['"]/.test(window)) return true;
  return false;
}

function scanPcHelper(relPath, content) {
  if (PROFILE_SELFTEST_ALLOW.has(relPath) || INTERACTIVE_PLAYER_ALLOW.has(relPath)) return [];
  const problems = [];
  const isBat = /\.bat$/i.test(relPath);
  const isPs = /\.ps1$/i.test(relPath);
  const isJs = /\.js$/i.test(relPath);
  const normalized = isJs ? stripJsBlockComments(content) : String(content || '');
  const lines = normalized.split(/\r?\n/);

  let topIsolated = false;
  let scopeIsolated = false;
  let inFunction = false;
  let braceDepth = 0;
  const recentLines = [];
  const userDataVars = new Set();

  for (let i = 0; i < lines.length; i++) {
    const code = stripHelperLineComment(lines[i], isBat, isPs);
    if (!code.trim()) continue;

    // Reset per-function isolation scope at top-level function boundaries in PS/JS.
    if (!isBat && braceDepth === 0 && /^\s*(?:async\s+)?function\b/i.test(code)) {
      inFunction = true;
      scopeIsolated = topIsolated;
    }
    const lineInFunction = inFunction;

    if (lineIsolatesAppData(code, recentLines)) {
      scopeIsolated = true;
      if (!lineInFunction) topIsolated = true;
    }

    if (!isBat) {
      for (const ch of code) {
        if (ch === '{') braceDepth++;
        else if (ch === '}' && braceDepth > 0) braceDepth--;
      }
    }

    // Track variables assigned a Godot\app_userdata\Voidsworn path (PowerShell, JS, or batch).
    if (/Godot[\\/]+app_userdata[\\/]+Voidsworn/i.test(code)) {
      const psVar = /(\$[A-Za-z_][A-Za-z0-9_]*)\s*=/.exec(code);
      if (psVar) userDataVars.add(psVar[1]);
      const jsVar = /\b(?:const|let|var)\s+([A-Za-z_][A-Za-z0-9_]*)\s*=/.exec(code);
      if (jsVar) userDataVars.add(jsVar[1]);
      const batVar = /\bset\s+"?([A-Za-z_][A-Za-z0-9_]*)=/i.exec(code);
      if (batVar) userDataVars.add('%' + batVar[1] + '%');
    }

    // Require APPDATA isolation BEFORE enabling PC_REAL_PROFILE=1 in the current scope.
    if (/(?:set\s+"?PC_REAL_PROFILE\s*=\s*(?:1|true)\b|\$env:PC_REAL_PROFILE\s*=\s*['"]?(?:1|true)['"]?|PC_REAL_PROFILE\s*:\s*['"](?:1|true)['"])/i.test(code)) {
      if (!scopeIsolated) {
        problems.push(`${relPath}:${i + 1}: enables PC_REAL_PROFILE=1 without effective prior APPDATA isolation in scope`);
      }
    }

    const hasWriteOp =
      /(?:WriteAllText|WriteAllBytes|WriteAllLines|Set-Content|Add-Content|Out-File|Copy-Item|Move-Item|Remove-Item|writeFileSync|appendFileSync|createWriteStream|rmSync|unlinkSync)\b/i.test(code);

    // Direct writes into real Godot app_userdata/Voidsworn.
    if (/Godot[\\/]+app_userdata[\\/]+Voidsworn/i.test(code) && !scopeIsolated) {
      const writesIt = hasWriteOp ||
        /(?:^|[^-])>>?\s*["']?[^"'\r\n]*app_userdata[\\/]+Voidsworn/i.test(code);
      if (writesIt) {
        problems.push(`${relPath}:${i + 1}: direct write into real Godot app_userdata/Voidsworn path`);
      }
    }

    // Indirect writes through a variable bound to Godot app_userdata/Voidsworn.
    if (!scopeIsolated && userDataVars.size > 0) {
      for (const v of userDataVars) {
        const esc = v.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
        const usesVar = new RegExp(`(?:^|[^A-Za-z0-9_])${esc}(?:$|[^A-Za-z0-9_])`).test(code);
        const redirectsToVar = new RegExp(`(?:^|[^-])>>?\\s*["']?[^"'\\r\\n]*${esc}`).test(code);
        if (usesVar && (hasWriteOp || redirectsToVar)) {
          problems.push(`${relPath}:${i + 1}: indirect write into real Godot app_userdata/Voidsworn via ${v}`);
        }
      }
    }

    if (!isBat && inFunction && braceDepth === 0 && code.includes('}')) {
      inFunction = false;
      scopeIsolated = topIsolated;
    }

    recentLines.push(code);
  }
  return problems;
}

function trackedFiles() {
  const r = spawnSync('git', ['ls-files', '-z'], { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, windowsHide: true });
  assert.equal(r.status, 0, 'git ls-files failed: ' + (r.stderr || ''));
  return r.stdout.split('\0').filter(Boolean);
}

function readTracked(rel) {
  const full = path.join(ROOT, rel);
  return fs.existsSync(full) ? fs.readFileSync(full, 'utf8') : inputs.read(full);
}

// 1. Self-test negative & positive fixtures so the guards are proven to fire.
{
  const badGd = [
    ['direct campaign write', 'var f := FileAccess.open("user://voidsworn_campaign.json", FileAccess.WRITE)'],
    ['battle_opts assignment', 'opts.save_path = "user://battle_opts.json"'],
    ['campaign_map prefs assignment', 'UI.prefs_path = "user://campaign_map.json"'],
    ['board_look config save', 'cfg.save("user://board_look.cfg")'],
    ['settings write', 'var f := FileAccess.open("user://settings.json", FileAccess.READ_WRITE)'],
    ['hardcoded real app_userdata', 'var p := "C:/Users/r/AppData/Roaming/Godot/app_userdata/Voidsworn/battle_opts.json"'],
    ['direct user:// capture png', 'img.save_png("user://capture.png")'],
    ['direct user:// make_dir_recursive', 'DirAccess.make_dir_recursive("user://scratch_out")'],
    ['multiline campaign write', 'var f := FileAccess.open(\n  "user://voidsworn_campaign.json",\n  FileAccess.WRITE\n)'],
    ['variable-bound campaign write', 'var p := "user://voidsworn_campaign.json"\nvar f := FileAccess.open(p, FileAccess.WRITE)'],
  ];
  for (const [label, snippet] of badGd) {
    const errs = scanGdTestScript('godot/rules/test/fake_test.gd', snippet + '\n');
    assert(errs.length > 0, 'GDScript guard failed to catch: ' + label);
  }
  const cleanGd = [
    '# comment mentioning user://voidsworn_campaign.json',
    'const DIR := "user://my_isolated_test_fixture"',
    'C.save_path = "user://my_test_save.json"',
    'if FileAccess.file_exists("user://settings.json"): pass',
    'var key := SaveRename.pending_key("user://voidsworn_campaign.json")',
  ].join('\n') + '\n';
  assert.deepEqual(scanGdTestScript('godot/rules/test/clean_test.gd', cleanGd), []);

  assert(scanPcHelper('tools/pc/jobs/bad_job.bat', '@echo off\r\nset "PC_REAL_PROFILE=1"\r\n').length > 0,
    'PC helper guard must catch un-isolated PC_REAL_PROFILE=1');
  assert(scanPcHelper('tools/pc/bad_commented.ps1', "# $env:APPDATA = 'C:\\tmp\\prof'\n$env:PC_REAL_PROFILE = '1'\n").length > 0,
    'PC helper guard must reject commented-out APPDATA isolation');
  assert(scanPcHelper('tools/pc/bad_other_scope.ps1', "function Other { $env:APPDATA = 'C:\\tmp\\prof' }\nfunction Real { $env:PC_REAL_PROFILE = '1' }\n").length > 0,
    'PC helper guard must reject APPDATA isolation only inside a different function scope');
  assert(scanPcHelper('tools/pc/bad_indirect.ps1', "$ud = Join-Path $env:APPDATA 'Godot\\app_userdata\\Voidsworn'\nSet-Content -Path (Join-Path $ud 'battle_opts.json') -Value '{}'\n").length > 0,
    'PC helper guard must catch indirect PowerShell writes into app_userdata\\Voidsworn');
  assert.deepEqual(
    scanPcHelper('tools/pc/jobs/good_isolated.bat', '@echo off\r\nset "APPDATA=%OUT%\\profile"\r\nset "PC_REAL_PROFILE=1"\r\n'),
    [],
    'PC helper guard allows PC_REAL_PROFILE=1 when APPDATA is isolated'
  );
  assert(
    scanPcHelper('tools/pc/bad_helper.ps1', "[IO.File]::WriteAllText((Join-Path $env:APPDATA 'Godot\\app_userdata\\Voidsworn\\battle_opts.json'), '{}')\n").length > 0,
    'PC helper guard must catch direct write to app_userdata\\Voidsworn'
  );
  assert.deepEqual(
    scanPcHelper('tools/pc/good_reader.ps1', "(Get-FileHash (Join-Path $env:APPDATA 'Godot\\app_userdata\\Voidsworn\\battle_opts.json')).Hash\n"),
    [],
    'PC helper guard allows read-only hashing of app_userdata\\Voidsworn'
  );
  console.log('PASS user:// guard self-test: 15 negative fixtures caught (incl. multiline, captures, commented/cross-scope isolation, indirect PS writes), clean throwaway fixtures accepted');
}

// 2. Live repo scan across all tracked godot/**/test/*.gd and PC helpers.
{
  const files = trackedFiles();
  const gdTests = files.filter(f => /^godot\/.*\/test\/.*\.gd$/i.test(f));
  const pcHelpers = files.filter(f =>
    /^tools\/pc\/.*\.(?:bat|ps1|js)$/i.test(f) ||
    /^contrib\/opus\/tools\/.*_tests\.js$/i.test(f)
  );
  assert(gdTests.length >= 20, 'expected >=20 Godot test scripts, found ' + gdTests.length);
  const failures = [];
  for (const rel of gdTests) failures.push(...scanGdTestScript(rel, readTracked(rel)));
  for (const rel of pcHelpers) failures.push(...scanPcHelper(rel, readTracked(rel)));
  assert.deepEqual(failures, [], 'user:// guard violations:\n' + failures.join('\n'));

  // Verify core throwaway-profile contracts stay wired.
  const tp = readTracked('godot/tools/throwaway_profile.gd');
  assert(tp.includes('in_watchdog_profile') && tp.includes('.voidsworn-run-owner'), 'throwaway_profile.gd guard intact');
  const gcp = readTracked('tools/pc/godot_check_profile.js');
  assert(gcp.includes('mkdtempSync') && gcp.includes('APPDATA: profile') && gcp.includes('XDG_DATA_HOME: profile'),
    'godot_check_profile.js isolates APPDATA/LOCALAPPDATA/XDG_DATA_HOME');
  const headBat = readTracked('tools/pc/jobs/opus_job_head.bat');
  assert(headBat.includes('set "PC_REAL_PROFILE="') && headBat.includes('set "PC_KEEP_GODOT_PROFILE="'),
    'opus_job_head.bat clears PC_REAL_PROFILE and PC_KEEP_GODOT_PROFILE');
  const prepush = readTracked('contrib/opus/tools/prepush_check.js');
  assert(prepush.includes('APPDATA: profile, LOCALAPPDATA: profile, XDG_DATA_HOME: profile'),
    'prepush_check.js isolates Godot check profiles');

  console.log(`PASS user:// repo guard: ${gdTests.length} Godot test scripts and ${pcHelpers.length} PC helpers clean, 4 throwaway-profile contracts verified`);
}

// 3. Live wrapper pin provenance tests (opus_job_head.ps1 & opus_job_head.bat).
{
  const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
  const probe = spawnSync(shell, ['-NoProfile', '-Command', 'exit 0'], { encoding: 'utf8', windowsHide: true });
  if (probe.error || probe.status !== 0) {
    if (process.env.CI) throw new Error(shell + ' is required in CI');
    console.log('SKIP wrapper provenance live fixtures: ' + shell + ' unavailable');
    process.exit(0);
  }
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'prov4085-'));
  try {
    const vt = path.join(tmp, 'Downloads', 'voidsworn_test');
    const live = path.join(vt, 'tools_live');
    const sha256 = file => crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex').toLowerCase();
    const put = (file, body) => {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, body);
      return file;
    };
    function installVersion(ver) {
      const pcDir = path.join(live, ver, 'pc');
      const relFiles = [
        ['tmo.bat', '@echo off\r\nrem ' + ver + '\r\n'],
        ['run_timeout.ps1', '# ' + ver + '\n'],
        ['jobs/opus_job_head.bat', fs.readFileSync(path.join(ROOT, 'tools/pc/jobs/opus_job_head.bat'))],
        ['jobs/opus_job_head.ps1', fs.readFileSync(path.join(ROOT, 'tools/pc/jobs/opus_job_head.ps1'))],
      ];
      const hashLines = [];
      for (const [rel, body] of relFiles) {
        const dest = put(path.join(pcDir, rel), body);
        hashLines.push(`${sha256(dest)}  ${rel.replace(/\//g, '\\')}`);
      }
      put(path.join(live, ver, 'hashes.txt'), hashLines.join('\n') + '\n');
      return pcDir;
    }

    const v1 = '111111111111';
    const v2 = '222222222222';
    const pcV1 = installVersion(v1);
    installVersion(v2);
    // current.txt points to v2 (latest), while our job pins v1.
    put(path.join(live, 'current.txt'), v2 + '\r\n');

    const psHead = path.join(pcV1, 'jobs', 'opus_job_head.ps1');
    const gameSha = '0e1414b25f3b3be4c140ab5dcabaff2e4c551050';
    const otherSha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const receipt = path.join(tmp, 'wrapper_provenance.json');

    const runProv = (args, extraEnv = {}) => spawnSync(shell, [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', psHead, 'provenance', ...args,
    ], {
      encoding: 'utf8',
      windowsHide: true,
      timeout: 30000,
      env: {
        ...process.env,
        USERPROFILE: tmp,
        PC_TEST_HELPER: '1',
        PC_TEST_HELPER_VT: vt,
        PC_PREPARED_TOOLS_VERSION: '',
        ...extraEnv,
      },
    });

    // Missing PC_PREPARED_TOOLS_VERSION must fail closed and NEVER drift to current.txt (v2).
    const noPin = runProv(['stamp', receipt, gameSha, 'wave1c']);
    assert.notEqual(noPin.status, 0, 'stamp without PC_PREPARED_TOOLS_VERSION must fail');
    assert.match(noPin.stdout + noPin.stderr, /PC_PREPARED_TOOLS_VERSION is not set/);
    assert(!fs.existsSync(receipt), 'failed stamp must not write receipt');

    // Non-40-hex or empty game SHA must fail closed on BOTH stamp and init!
    const badSha = runProv(['stamp', receipt, 'shortsha', 'wave1c'], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(badSha.status, 0, 'stamp with non-40-hex game SHA must fail');

    const emptyInit = runProv(['init', receipt, '', 'job4085'], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(emptyInit.status, 0, 'init with empty game_sha must fail closed');
    assert(!fs.existsSync(receipt), 'failed init must not write receipt');

    // Valid stamp with pinned v1 succeeds even though current.txt is v2.
    const stamped = runProv(['stamp', receipt, gameSha, 'wave1c'], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.equal(stamped.status, 0, stamped.stdout + stamped.stderr);
    assert.match(stamped.stdout, new RegExp(`provenance stamped: tools_version=${v1} game_sha=${gameSha}`));
    const doc = JSON.parse(fs.readFileSync(receipt, 'utf8'));
    assert.equal(doc.schema, 'voidsworn-wrapper-provenance-v1');
    assert.equal(doc.tools_version, v1);
    assert.equal(doc.game_sha, gameSha);
    assert.equal(doc.drift_policy, 'pinned-no-latest-fallback');

    // Verify succeeds BOTH with explicit gameSha AND with no override (requiring valid 40-hex game_sha).
    const ok = runProv(['verify', receipt, gameSha], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.equal(ok.status, 0, ok.stdout + ok.stderr);
    assert.match(ok.stdout, new RegExp(`provenance verified: tools_version=${v1} game_sha=${gameSha}`));
    const okNoOverride = runProv(['verify', receipt], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.equal(okNoOverride.status, 0, okNoOverride.stdout + okNoOverride.stderr);

    // Verify MUST fail on missing or empty game_sha even when no expected SHA override is passed!
    const emptyShaReceipt = path.join(tmp, 'empty_sha_provenance.json');
    fs.writeFileSync(emptyShaReceipt, JSON.stringify({ ...doc, game_sha: '' }, null, 2) + '\n');
    const emptyVerify = runProv(['verify', emptyShaReceipt], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(emptyVerify.status, 0, 'verify without override must reject empty game_sha');
    assert.match(emptyVerify.stdout + emptyVerify.stderr, /missing a valid 40-hex game_sha/);

    const missingShaDoc = { ...doc };
    delete missingShaDoc.game_sha;
    const missingShaReceipt = path.join(tmp, 'missing_sha_provenance.json');
    fs.writeFileSync(missingShaReceipt, JSON.stringify(missingShaDoc, null, 2) + '\n');
    const missingVerify = runProv(['verify', missingShaReceipt], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(missingVerify.status, 0, 'verify without override must reject missing game_sha');
    assert.match(missingVerify.stdout + missingVerify.stderr, /missing a valid 40-hex game_sha/);

    // Verify FAILS if PC_PREPARED_TOOLS_VERSION drifted to latest (v2) or is unset.
    const drifted = runProv(['verify', receipt, gameSha], { PC_PREPARED_TOOLS_VERSION: v2 });
    assert.notEqual(drifted.status, 0, 'verify must fail on tools version drift');
    assert.match(drifted.stdout + drifted.stderr, /tools_live version drifted/);

    const unsetVerify = runProv(['verify', receipt, gameSha]);
    assert.notEqual(unsetVerify.status, 0, 'verify without PC_PREPARED_TOOLS_VERSION must fail');

    // Verify FAILS if game SHA mismatches.
    const wrongSha = runProv(['verify', receipt, otherSha], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(wrongSha.status, 0, 'verify with wrong game SHA must fail');
    assert.match(wrongSha.stdout + wrongSha.stderr, /game_sha mismatch/);

    // Verify FAILS if a hashed tools file is tampered after stamping.
    put(path.join(pcV1, 'tmo.bat'), '@echo off\r\nrem tampered\r\n');
    const tampered = runProv(['verify', receipt, gameSha], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(tampered.status, 0, 'verify must catch tampered tools_live file');
    assert.match(tampered.stdout + tampered.stderr, /hashed tools file mismatch/);

    // Windows batch wrapper checks: traversal, command injection (& and quote), and OJ_REQUIRE_PREPARED_TOOLS=1.
    if (process.platform === 'win32') {
      const batV2 = path.join(live, v2, 'pc', 'jobs', 'opus_job_head.bat');
      for (const badVer of ['..\\evil', 'a&echo INJECTED_4085', '"quote']) {
        const res = spawnSync('cmd.exe', ['/d', '/s', '/c', `"call "${batV2}" provenance verify "${receipt}""`], {
          encoding: 'utf8',
          windowsHide: true,
          windowsVerbatimArguments: true,
          env: { ...process.env, USERPROFILE: tmp, PC_PREPARED_TOOLS_VERSION: badVer },
        });
        assert.notEqual(res.status, 0, `bad PC_PREPARED_TOOLS_VERSION ${badVer} must fail: ` + res.stdout + res.stderr);
        assert(!res.stdout.includes('INJECTED_4085'), `cmd injection executed for ${badVer}: ` + res.stdout);
        assert.match(res.stdout + res.stderr, /invalid PC_PREPARED_TOOLS_VERSION/, `missing refusal for ${badVer}`);
      }

      const reqPin = spawnSync('cmd.exe', ['/d', '/s', '/c', `"call "${batV2}" init job4085 4085 godot"`], {
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        env: { ...process.env, USERPROFILE: tmp, PC_PREPARED_TOOLS_VERSION: '', OJ_REQUIRE_PREPARED_TOOLS: '1' },
      });
      assert.equal(reqPin.status, 2, reqPin.stdout + reqPin.stderr);
      assert.match(reqPin.stdout + reqPin.stderr, /PC_PREPARED_TOOLS_VERSION is required/);
    }

    console.log('PASS wrapper provenance: stamp/init 40-hex game_sha binding, verify (with and without override), no-drift policy, hash tamper detection, and cmd-injection-safe batch guards verified');
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

console.log('PASS userdata_guard_4085_tests: all user:// write guards and wrapper provenance checks passed');
