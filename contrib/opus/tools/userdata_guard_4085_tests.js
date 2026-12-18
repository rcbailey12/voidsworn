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
  const lines = String(content || '').split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const code = stripGdComments(lines[i]);
    if (!code.trim()) continue;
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
    if (relPath !== 'godot/ui/test/throwaway_profile_check.gd') {
      if (/AppData[\\/]+Roaming[\\/]+Godot[\\/]+app_userdata/i.test(code) ||
          /Godot[\\/]+app_userdata[\\/]+Voidsworn/i.test(code)) {
        problems.push(`${relPath}:${i + 1}: hardcoded real Godot app_userdata path in automated test`);
      }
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
]);

function scanPcHelper(relPath, content) {
  if (PROFILE_SELFTEST_ALLOW.has(relPath) || INTERACTIVE_PLAYER_ALLOW.has(relPath)) return [];
  const problems = [];
  const lines = String(content || '').split(/\r?\n/);
  const isBat = /\.bat$/i.test(relPath);
  const fullText = String(content || '');
  const isolatesAppData =
    /set\s+"?APPDATA=[^"\r\n]*(?:profile|temp|tmp|row|out|scratch)/i.test(fullText) ||
    /\$env:APPDATA\s*=/i.test(fullText) ||
    /SetEnvironmentVariable\s*\([^)]*\)[\s\S]{0,120}/i.test(fullText) && /['"]APPDATA['"]/.test(fullText) ||
    /APPDATA\s*:\s*(?:profile|tmp|temp|dir)/i.test(fullText) ||
    /player_path_1119[\\/]run\.ps1/i.test(fullText);

  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i];
    if (isBat && /^\s*@?(?:rem(?:\s|$)|::)/i.test(raw)) continue;
    if (!isBat && /^\s*(?:#|\/\/)/.test(raw)) continue;

    if (/(?:set\s+"?PC_REAL_PROFILE\s*=\s*(?:1|true)\b|\$env:PC_REAL_PROFILE\s*=\s*['"]?(?:1|true)['"]?|PC_REAL_PROFILE\s*:\s*['"](?:1|true)['"])/i.test(raw)) {
      if (!isolatesAppData) {
        problems.push(`${relPath}:${i + 1}: enables PC_REAL_PROFILE=1 without isolating APPDATA to a throwaway profile`);
      }
    }

    if (/Godot[\\/]+app_userdata[\\/]+Voidsworn/i.test(raw)) {
      const writesIt =
        /(?:WriteAllText|WriteAllBytes|WriteAllLines|Set-Content|Add-Content|Out-File|writeFileSync|appendFileSync|createWriteStream)\b/i.test(raw) ||
        /(?:^|[^-])>>?\s*["']?[^"'\r\n]*app_userdata[\\/]+Voidsworn/i.test(raw);
      if (writesIt) {
        problems.push(`${relPath}:${i + 1}: direct write into real Godot app_userdata/Voidsworn path`);
      }
    }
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
  console.log('PASS user:// guard self-test: 8 negative fixtures caught, clean throwaway fixtures accepted');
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

    // Non-40-hex game SHA must fail closed.
    const badSha = runProv(['stamp', receipt, 'shortsha', 'wave1c'], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.notEqual(badSha.status, 0, 'stamp with non-40-hex game SHA must fail');

    // Valid stamp with pinned v1 succeeds even though current.txt is v2.
    const stamped = runProv(['stamp', receipt, gameSha, 'wave1c'], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.equal(stamped.status, 0, stamped.stdout + stamped.stderr);
    assert.match(stamped.stdout, new RegExp(`provenance stamped: tools_version=${v1} game_sha=${gameSha}`));
    const doc = JSON.parse(fs.readFileSync(receipt, 'utf8'));
    assert.equal(doc.schema, 'voidsworn-wrapper-provenance-v1');
    assert.equal(doc.tools_version, v1);
    assert.equal(doc.game_sha, gameSha);
    assert.equal(doc.drift_policy, 'pinned-no-latest-fallback');

    // Verify succeeds with matching v1 and gameSha.
    const ok = runProv(['verify', receipt, gameSha], { PC_PREPARED_TOOLS_VERSION: v1 });
    assert.equal(ok.status, 0, ok.stdout + ok.stderr);
    assert.match(ok.stdout, new RegExp(`provenance verified: tools_version=${v1} game_sha=${gameSha}`));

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

    // Windows batch wrapper checks: invalid PC_PREPARED_TOOLS_VERSION traversal and OJ_REQUIRE_PREPARED_TOOLS=1.
    if (process.platform === 'win32') {
      const batV2 = path.join(live, v2, 'pc', 'jobs', 'opus_job_head.bat');
      const traversal = spawnSync('cmd.exe', ['/d', '/s', '/c', `"call "${batV2}" provenance verify "${receipt}""`], {
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        env: { ...process.env, USERPROFILE: tmp, PC_PREPARED_TOOLS_VERSION: '..\\evil' },
      });
      assert.equal(traversal.status, 2, traversal.stdout + traversal.stderr);
      assert.match(traversal.stdout + traversal.stderr, /invalid PC_PREPARED_TOOLS_VERSION/);

      const reqPin = spawnSync('cmd.exe', ['/d', '/s', '/c', `"call "${batV2}" init job4085 4085 godot"`], {
        encoding: 'utf8',
        windowsHide: true,
        windowsVerbatimArguments: true,
        env: { ...process.env, USERPROFILE: tmp, PC_PREPARED_TOOLS_VERSION: '', OJ_REQUIRE_PREPARED_TOOLS: '1' },
      });
      assert.equal(reqPin.status, 2, reqPin.stdout + reqPin.stderr);
      assert.match(reqPin.stdout + reqPin.stderr, /PC_PREPARED_TOOLS_VERSION is required/);
    }

    console.log('PASS wrapper provenance: stamp, verify, no-drift policy, game SHA pin, hash tamper detection, and batch guards verified');
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

console.log('PASS userdata_guard_4085_tests: all user:// write guards and wrapper provenance checks passed');
