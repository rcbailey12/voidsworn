'use strict';
// Exercise the real pilot and overlay batches with a local Git origin and stand-ins for GPU and relay work.
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

if (process.platform !== 'win32') {
  console.log('SKIP PILOT3124 stand-ins require Windows cmd.exe and PowerShell 5.1');
  process.exit(0);
}

const pc = path.resolve(__dirname, '../../../tools/pc');
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pilot3124-'));
const home = path.join(root, 'profile');
const temp = path.join(root, 'temp');
const vt = path.join(home, 'Downloads', 'voidsworn_test');
const live = path.join(vt, 'tools_live', 'fixture', 'pc');
const mirror = path.join(vt, 'repo-mirror.git');
const origin = path.join(root, 'origin');
const pilot = path.join(pc, 'jobs', 'PILOT3124.bat');
const out = path.join(vt, 'pilot3124', 'pc-out');
const codes = { H4_11: 'hegemony_IM5', H8_23: 'hegemony_H8', O2_37: 'hegemony_O2', O3_11: 'hegemony_O3' };

function write(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
}
function read(file) {
  return fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '';
}
function bat(dir, name, ...lines) {
  write(path.join(dir, name), ['@echo off', ...lines, ''].join('\r\n'));
}
function git(cwd, ...args) {
  const r = spawnSync('git', ['-C', cwd, '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', ...args], {
    encoding: 'utf8', windowsHide: true, timeout: 15000
  });
  assert.equal(r.status, 0, `git ${args.join(' ')}: ${r.error || ''} ${r.stdout} ${r.stderr}`);
  return r.stdout.trim();
}
function seedHull(code, ship, pin) {
  const dir = path.join(vt, 'pilot3124_' + code, 'out');
  const name = code + '.glb';
  const data = 'pilot ' + code + '\r\n';
  const entry = {
    faction: 'hegemony', pc_path: 'godot/assets/ships/' + code + '/',
    files: { [name]: { sha256: crypto.createHash('sha256').update(data).digest('hex') } }
  };
  const exported = path.join(dir, 'recipe', 'export', code);
  write(path.join(exported, 'manifest_entry.json'), JSON.stringify(entry));
  write(path.join(exported, name), data);
  write(path.join(dir, 'installed', code, name), data);
  write(path.join(dir, 'recipe', 'log_detail.txt'), 'detail check PASS\n');
  write(path.join(dir, 'result.txt'), 'start ' + ship + ' ' + code + ' fixture\r\ncommit=' + pin + '\n');
}

try {
  fs.mkdirSync(temp, { recursive: true });
  fs.mkdirSync(origin, { recursive: true });
  git(origin, 'init', '-q', '-b', 'main');
  git(origin, 'commit', '-qm', 'old main', '--allow-empty');
  fs.mkdirSync(vt, { recursive: true });
  git(vt, 'clone', '-q', '--mirror', origin, mirror);
  git(vt, '--git-dir', mirror, 'config', 'remote.origin.url', origin);
  const stale = git(vt, '--git-dir', mirror, 'rev-parse', 'main');
  git(origin, 'commit', '-qm', 'new main', '--allow-empty');
  const before = git(origin, 'rev-parse', 'HEAD');
  git(origin, 'checkout', '-qb', 'codex/issue-3124');
  for (const [name, marker] of [
    ['5_paint_bake.bat', 'RECIPE_DETAIL_PILOT'], ['6_lod.bat', 'RECIPE_SKIP_LOD_BENCH'],
    ['detail_check.py', 'MEASURED FLOOR MISS']
  ]) write(path.join(origin, 'tools', 'recipe', name), marker + '\n');
  git(origin, 'add', '.');
  git(origin, 'commit', '-qm', 'pilot pin');
  const pin = git(origin, 'rev-parse', 'HEAD');
  assert.notEqual(stale, before, 'fixture mirror must start behind main');
  assert.notEqual(spawnSync('git', ['--git-dir', mirror, 'cat-file', '-e', pin]).status, 0,
    'pilot pin must not be in the mirror yet');

  write(path.join(vt, 'tools_live', 'current.txt'), 'fixture\r\n');
  fs.mkdirSync(live, { recursive: true });
  for (const name of ['runner_common.ps1', 'run_timeout.ps1', 'scratch_done.ps1']) {
    fs.copyFileSync(path.join(pc, name), path.join(live, name));
  }
  write(path.join(vt, 'blender', 'blender-4.5.14-windows-x64', 'blender.exe'), '');
  write(path.join(live, 'relay_push.ps1'), '# rcbailey12/voidsworn-relay-2 fixture, no network\nexit 0\n');
  bat(live, 'job_wrap.bat', 'set "JW_PIL=%FIX_NODE%"', 'exit /b 0');
  bat(path.join(live, 'jobs'), 'ship_job.bat', 'echo ERROR: expected exact-pin reuse', 'exit /b 99');
  bat(live, 'tmo.bat',
    'if "%~1"=="1800" if "%~3"=="--headless" goto overlay',
    'if "%~1"=="1800" goto sheets',
    'if "%~3"=="--headless" (echo INSTALL READBACK PASS & exit /b 0)',
    'for %%F in (%*) do set "OUT=%%~F"',
    'for %%F in ("%OUT%") do echo r540_receipt %%~nF PASS',
    '> "%OUT%" echo {}', 'exit /b 0',
    ':overlay', 'echo [assets] ships refreshed', 'exit /b 0',
    ':sheets', 'if /i not "%~4"=="--after" exit /b 90', 'if /i not "%~6"=="--before" exit /b 91',
    'if not exist "%~5\\fleet-proof.txt" exit /b 92', 'if not exist "%~7\\fleet-proof.txt" exit /b 93',
    'mkdir "%~9"', '> "%~9\\summary.txt" echo paired', 'exit /b 0');

  const installed = path.join(vt, 'build', 'godot');
  write(path.join(installed, 'gen', 'manifest.json'), 'frozen cache\r\n');
  write(path.join(installed, 'assets', 'ships', 'manifest.json'), 'frozen manifest');
  write(path.join(installed, 'assets', 'ships', 'OTHER', 'OTHER.glb'), 'frozen other\r\n');
  write(path.join(installed, 'assets', 'ships', 'H4_11', 'H4_11.glb'), 'installed H4_11\r\n');
  write(path.join(installed, 'assets', 'ships', 'H4_11', 'H4_11_damage.glb'), 'installed damage');
  // O2_37 is absent from the installed fleet. Its untracked GLB must not appear in BEFORE.
  for (const [code, ship] of Object.entries(codes)) seedHull(code, ship, pin);
  bat(root, 'launch.bat',
    ...Object.keys(codes).flatMap(code => [
      '>> "%FIX_VT%\\pilot3124_' + code + '\\out\\result.txt" echo done PASS',
      'echo all done >> "%FIX_VT%\\pilot3124_' + code + '\\out\\result.txt"'
    ]),
    'call "%FIX_PILOT%" %FIX_PIN% codex/issue-3124 %FIX_BEFORE%', 'exit /b %ERRORLEVEL%');
  bat(path.join(live, 'jobs'), 'look_bench.bat',
    'setlocal',
    'if not "%LB_FRESH%"=="1" exit /b 30',
    'if not "%~2"=="none" exit /b 31',
    'if not "%LB_SHIPS%"=="%PILOT3124_FLEET%" exit /b 32',
    'if not "%LB_TOOL_REF%"=="%FIX_BEFORE%" exit /b 49',
    'if /i "%LB_SHIPS%"=="%FIX_VT%\\build\\godot" exit /b 33',
    'set "CO=%LB_HOME%\\checkout"',
    'set "RUN=%LB_HOME%\\runs\\%LB_RUN_NAME%"',
    'mkdir "%RUN%" "%CO%\\godot" "%CO%\\tools\\recipe"',
    '> "%CO%\\godot\\project.godot" echo fixture',
    'copy /y "%FIX_MERGE%" "%CO%\\tools\\recipe\\manifest_merge.py" > nul',
    'robocopy "%LB_SHIPS%\\gen" "%CO%\\godot\\gen" /E /XC /XN /XO > nul',
    'if errorlevel 8 exit /b 34',
    'robocopy "%LB_SHIPS%\\assets\\ships" "%CO%\\godot\\assets\\ships" /E /XC /XN /XO > nul',
    'if errorlevel 8 exit /b 35',
    'if "%~1"=="%FIX_BEFORE%" goto before',
    'if not "%~1"=="%FIX_PIN%" exit /b 36',
    'if not defined LB_PRE_RUN exit /b 37',
    '>"%FIX_VT%\\build\\godot\\assets\\ships\\OTHER\\OTHER.glb" echo live fleet changed',
    '>"%FIX_VT%\\build\\godot\\gen\\manifest.json" echo live cache changed',
    '> "%FIX_SNAPSHOT%" echo %LB_SHIPS%',
    'call "%LB_PRE_RUN%" "%CO%" > "%RUN%\\pre_run.txt" 2>&1',
    'if errorlevel 1 (type "%RUN%\\pre_run.txt" & exit /b 38)',
    'if not exist "%CO%\\godot\\assets\\ships\\O2_37\\O2_37.glb" exit /b 39',
    'findstr /x /c:"pilot H4_11" "%CO%\\godot\\assets\\ships\\H4_11\\H4_11.glb" > nul || exit /b 40',
    'if exist "%CO%\\godot\\assets\\ships\\H4_11\\H4_11_damage.glb" exit /b 41',
    'goto capture',
    ':before',
    'if defined LB_PRE_RUN exit /b 42',
    'findstr /x /l /c:"%LB_SHIPS%" "%FIX_SNAPSHOT%" > nul || exit /b 43',
    'if exist "%CO%\\godot\\assets\\ships\\O2_37\\O2_37.glb" exit /b 44',
    'findstr /x /c:"installed H4_11" "%CO%\\godot\\assets\\ships\\H4_11\\H4_11.glb" > nul || exit /b 45',
    'if not exist "%CO%\\godot\\assets\\ships\\H4_11\\H4_11_damage.glb" exit /b 46',
    ':capture',
    'findstr /x /c:"frozen other" "%CO%\\godot\\assets\\ships\\OTHER\\OTHER.glb" > nul || exit /b 47',
    'findstr /x /c:"frozen cache" "%CO%\\godot\\gen\\manifest.json" > nul || exit /b 48',
    '> "%RUN%\\fleet-proof.txt" echo PASS',
    '> "%RUN%\\fixture__c26.png" echo fixture still',
    '> "%RUN%\\fixture__c26.png.provenance.json" echo {}',
    'exit /b 0');
  const merge = path.join(root, 'merge.js');
  write(merge, 'require("node:assert/strict").equal(JSON.parse(require("node:fs").readFileSync(process.argv[2])).pc_path, "godot/assets/ships/" + process.argv[4] + "/");\n');
  const env = {
    ...process.env, USERPROFILE: home, TEMP: temp, TMP: temp, TMPDIR: temp, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none',
    PC_TEST_MIRROR: mirror, PC_TEST_SOURCE: origin, PC_TEST_RETRY_SECONDS: '0', PC_TEST_GIT: '',
    FIX_NODE: process.execPath, OV_PY: process.execPath, G: 'fixture-godot',
    FIX_VT: vt, FIX_PILOT: pilot, FIX_PIN: pin, FIX_BEFORE: before, FIX_MERGE: merge,
    FIX_SNAPSHOT: path.join(root, 'snapshot.txt')
  };
  const run = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', 'launch.bat'], {
    cwd: root, env, encoding: 'utf8', windowsHide: true, timeout: 120000
  });
  assert.equal(run.status, 0, [run.error, run.stdout, run.stderr, ...[
    'result.txt', 'log_mirror.txt', 'log_receipt_clone.txt', 'log_bench_after.txt', 'log_bench_before.txt',
    'log_bench_sheets.txt', 'ship_jobs/H4_11_reuse.txt'
  ].map(file => read(path.join(out, file))),
  JSON.stringify(read(path.join(vt, 'pilot3124_H4_11', 'out', 'result.txt')))].join('\n'));
  assert.equal(git(vt, '--git-dir', mirror, 'rev-parse', 'main'), before);
  assert.equal(git(path.join(vt, 'pilot3124', 'repo'), 'rev-parse', 'HEAD'), pin);
  for (const code of Object.keys(codes)) {
    const result = read(path.join(out, 'ship_jobs', code + '_result.txt'));
    assert.match(result, /^all done \r?$/m, 'cmd.exe must emit the real trailing-space marker');
    assert.match(read(path.join(out, 'ship_jobs', code + '_reuse.txt')), /PASS exact-pin ship job and export hashes/);
  }
  for (const name of [before.slice(0, 8), 'pilot3124_' + pin.slice(0, 8)]) {
    assert.ok(fs.existsSync(path.join(out, 'cam_26', name, 'fixture__c26.png.provenance.json')));
  }
  console.log('PASS PILOT3124 cmd.exe stand-ins: stale mirror, trailing-space reuse, frozen fleet, isolated overlays and paired evidence');

  // Inject only a blocked lease path into scratch setup. Real cmd.exe handles the redirect.
  const blockedPilot = path.join(root, 'PILOT3124.bat');
  const scratchOutput = ',$id); $dir"';
  const pilotSource = read(pilot);
  assert.equal(pilotSource.split(scratchOutput).length, 2, 'expected one scratch setup command');
  write(blockedPilot, pilotSource.replace(scratchOutput,
    `,$id); $null=[IO.Directory]::CreateDirectory((Join-Path $dir '.voidsworn-run-active')); $dir"`));
  fs.copyFileSync(path.join(pc, 'jobs', 'PILOT3124_overlay.bat'), path.join(root, 'PILOT3124_overlay.bat'));
  const blocked = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', 'launch.bat'], {
    cwd: root, env: { ...env, FIX_PILOT: blockedPilot, BENCH_PAIR_RAN: '1' },
    encoding: 'utf8', windowsHide: true, timeout: 120000
  });
  assert.ifError(blocked.error);
  const blockedResult = read(path.join(out, 'result.txt'));
  assert.equal(blocked.status, 1, [blocked.stdout, blocked.stderr, blockedResult].join('\n'));
  assert.match(blockedResult, /^all done FAILED: look bench: could not open fleet scratch lease[ \t]*\r?$/m);
  assert.doesNotMatch(blockedResult + '\n' + blocked.stdout, /all done PASS|bench sheets in/);
  assert.ok(!fs.existsSync(path.join(out, 'log_fleet_snapshot.txt')), 'bench_pair must not start');
  assert.ok(!fs.existsSync(path.join(out, 'sheets')), 'no paired proof should be produced');
  console.log('PASS PILOT3124 cmd.exe stand-ins: blocked fleet lease fails closed without paired proof');
} finally {
  // Only the fixture directory returned by mkdtemp, never the live PC tree.
  fs.rmSync(root, { recursive: true, force: true });
}
