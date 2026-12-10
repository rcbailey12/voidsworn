'use strict';
// Windows smoke with a fake profile. No bake, GPU, relay or live queue.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

if (process.platform !== 'win32') {
  console.log('SKIP ship job caller smoke (cmd.exe only)');
  process.exit(0);
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'ship-callers-3305-'));
try {
  const profile = path.join(tmp, 'test profile');
  const scratch = path.join(tmp, 'scratch');
  const fixtureEnv = { ...process.env };
  for (const key of Object.keys(fixtureEnv)) {
    if (/^(?:git_|tmo_|codex_|pc_cleanup_pause_file$|paint_base$|pin$|r209_paint_root$)/i.test(key)) delete fixtureEnv[key];
  }
  Object.assign(fixtureEnv, { USERPROFILE: profile, TEMP: scratch, TMP: scratch, TMPDIR: scratch,
    APPDATA: path.join(profile, 'roaming'), LOCALAPPDATA: path.join(profile, 'local'),
    GIT_CONFIG_GLOBAL: path.join(profile, 'gitconfig'), GIT_CONFIG_NOSYSTEM: '1', PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none' });
  const read = file => fs.readFileSync(file, 'utf8');
  for (const dir of [scratch, fixtureEnv.APPDATA, fixtureEnv.LOCALAPPDATA]) fs.mkdirSync(dir, { recursive: true });
  function runBat(file, args, env = fixtureEnv) {
    const r = spawnSync('cmd.exe', ['/d', '/c', 'call "' + file + '"' + args], {
      cwd: tmp, windowsVerbatimArguments: true, env, encoding: 'utf8', timeout: 60000,
    });
    assert.ifError(r.error);
    return r;
  }
  const vt = path.join(profile, 'Downloads', 'voidsworn_test');
  const current = 'a'.repeat(12);
  const prepared = 'b'.repeat(12);
  const live = path.join(vt, 'tools_live');
  const log = path.join(tmp, 'calls.txt');
  const pin = '1'.repeat(40);
  const write = (file, contents) => {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, contents.replace(/\r?\n/g, '\r\n'));
  };
  const blender = path.join(tmp, 'not-run.bat');
  write(blender, '@echo off\nexit /b 9\n');
  write(path.join(live, 'current.txt'), current + '\n');
  write(path.join(vt, 'ship_job', 'ship_job.bat'), '@echo off\n>>"' + log + '" echo frozen\nexit /b 1\n');
  const stills = path.join(vt, 'job2851r22', 'r2_20261206_164720', 'out', 'frames', 'after', 'fleet', 'frontier');
  for (const name of ['07_V16_37.png', '07_V16_37__c26.png']) write(path.join(stills, name), '');
  for (const version of [current, prepared]) {
    const pc = path.join(live, version, 'pc');
    write(path.join(pc, 'jobs', 'ship_job.bat'), '@echo off\n>>"' + log + '" echo ' + version + ' %CODE% %PC_PREPARED_TOOLS_VERSION%\n' +
      'mkdir "%USERPROFILE%\\Downloads\\voidsworn_test\\%JOB_DIR%\\out" 2>nul\n' +
      '> "%USERPROFILE%\\Downloads\\voidsworn_test\\%JOB_DIR%\\out\\result.txt" echo done FAILED: fixture\nexit /b 1\n');
    write(path.join(pc, 'jobs', 'ship_receipt_source.bat'), '@echo off\nexit /b 9\n');
    write(path.join(pc, 'relay_push.ps1'), 'exit 0\n');
    write(path.join(pc, 'job_wrap.bat'), '@echo off\nset "JW_PIL=stub"\nexit /b 0\n');
  }

  function run(job, args, version, resultDir, code) {
    // Each wrapper runs twice in this fake profile, rotating its first result on the second call.
    fs.writeFileSync(log, '');
    const env = { ...fixtureEnv, D2_BLENDER: blender, D2_REUSE: '', REUSE_FROM: '', PC_PREPARED_TOOLS_VERSION: version };
    const r = runBat(path.join(__dirname, 'jobs', job), ' ' + args, env);
    assert.equal(r.status, code, r.stdout + r.stderr);
    const result = fs.readFileSync(path.join(vt, resultDir, 'pc-out', 'result.txt'), 'utf8');
    assert.match(result, /all done FAILED/);
    return fs.readFileSync(log, 'utf8').trim();
  }

  assert.equal(run('PILOTD2.bat', pin + ' ' + pin + ' V17_37', '', 'd2r1', 1), current + ' V17_37 ' + current);
  assert.equal(run('FINAL2851.bat', pin, prepared, 'final2851', 1), prepared + ' V16_37 ' + prepared);
  assert.equal(read(path.join(vt, 'final2851', 'pc-out', 'ship_job_result.txt')).trim(), 'done FAILED: fixture');
  assert.equal(run('PILOTD2.bat', pin + ' ' + pin + ' V17_37', 'c'.repeat(12), 'd2r1', 2), '');
  assert.equal(run('FINAL2851.bat', pin, 'c'.repeat(12), 'final2851', 2), '');
  console.log('PASS both real callers use tools_live and refuse a missing version even with the frozen copy present');

  // The real archive helper must take an older pin from the mirror, not its current HEAD.
  const repo = path.join(tmp, 'fixture repo');
  fs.mkdirSync(repo);
  const git = (cwd, ...args) => {
    const r = spawnSync('git', args, { cwd, env: fixtureEnv, encoding: 'utf8', timeout: 30000 });
    assert.ifError(r.error);
    assert.equal(r.status, 0, r.stdout + r.stderr);
    return r.stdout.trim();
  };
  git(repo, 'init', '-q');
  const receipt = 'contrib/opus/tools/issue3155/forged_receipt.py';
  for (const name of [receipt, 'tools/blender/stub.py', 'tools/recipe/stub.json', 'godot/rules/data/tables.json', 'godot/fx/faction_looks.json']) {
    write(path.join(repo, name), 'pinned');
  }
  const commit = (message) => {
    git(repo, 'add', '.');
    git(repo, '-c', 'user.name=Test', '-c', 'user.email=test@localhost', 'commit', '-qm', message);
    return git(repo, 'rev-parse', 'HEAD');
  };
  const built = commit('bake');
  write(path.join(repo, receipt), 'new HEAD');
  commit('after bake');
  git(repo, 'clone', '--bare', '-q', '.', path.join(vt, 'repo-mirror.git'));
  const dest = path.join(tmp, 'receipt inputs');
  const helper = path.join(__dirname, 'jobs', 'ship_receipt_source.bat');
  const r = runBat(helper, ' ' + built + ' "' + receipt + '" "' + dest + '"');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(fs.readFileSync(path.join(dest, receipt), 'utf8'), 'pinned');
  assert.equal(fs.readFileSync(path.join(dest, 'tools', 'recipe', 'stub.json'), 'utf8'), 'pinned');
  console.log('PASS receipt helper uses the build pin after the slot is released');

  function installFixtureTools(version) {
    const root = path.join(live, version);
    const pc = path.join(root, 'pc');
    const source = path.join(__dirname, 'jobs');
    fs.copyFileSync(path.join(source, 'ship_job.bat'), path.join(pc, 'jobs', 'ship_job.bat'));
    fs.copyFileSync(path.join(source, 'publish_ship.bat'), path.join(pc, 'jobs', 'publish_ship.bat'));
    write(path.join(pc, 'tmo.bat'), read(path.join(__dirname, 'tmo.bat')) + '\nrem fixture ' + version + '\n');
    for (const file of ['pysite/sitecustomize.py', '../picture_provenance.py', '../recipe/publish_ship.py', '../recipe/manifest_merge.py']) {
      write(path.join(pc, file), version);
    }
    const mark = "Add-Content -LiteralPath $env:FIXTURE_LOG -Value ('" + version + " ' + ";
    write(path.join(pc, 'ship_recipe_lock.js'),
      "require('node:fs').appendFileSync(process.env.FIXTURE_LOG, '" + version + " lock ' + process.argv[2] + '\\n');\n");
    write(path.join(pc, 'runner_common.ps1'), mark + "'runner ' + $args[0])\n" + [
      "if ($args[0] -eq 'ship-slot-pins') {",
      "  [IO.File]::WriteAllText((Join-Path $args[1] 'ship_pin.txt'), $env:FIXTURE_PIN)",
      "  Add-Content -LiteralPath $env:FIXTURE_LOG -Value ('pysite ' + $env:PYTHONPATH)",
      '}',
    ].join('\n'));
    write(path.join(pc, 'jobs', 'opus_job_head.ps1'), mark + "'slot ' + ($args -join ' '))\n" + [
      "if ($args[0] -eq 'slot') {",
      "  [IO.File]::WriteAllText((Join-Path $args[1] 'slot_repo.txt'), $env:FIXTURE_REPO)",
      "  New-Item -ItemType File -Path (Join-Path $args[1] 'slots.txt'), (Join-Path $args[1] 'slot.txt') | Out-Null",
      '}',
    ].join('\n'));
    // Trace the selected cleanup script, then let the real cleanup remove the owned scratch.
    write(path.join(pc, 'scratch_done.ps1'), read(path.join(__dirname, 'scratch_done.ps1')).replace(
      "$ErrorActionPreference = 'Stop'", mark + "'scratch ' + $Scratch)\n$ErrorActionPreference = 'Stop'"));
    write(path.join(pc, 'manifest_drift.bat'), '@echo off\n>> "%FIXTURE_LOG%" echo ' + version + ' drift %1\nexit /b 0\n');
    // Real tmo.bat invokes this fake watchdog. Never launch a Godot, Blender or Python executable.
    write(path.join(pc, 'run_timeout.ps1'), mark + "'watchdog ' + $env:TMO_STEP)\n" + [
      "$ErrorActionPreference = 'Stop'",
      "if ($env:PC_RUNNER_TEST -ne '1' -or $env:PC_GPU_MODE -ne 'none') { exit 90 }",
      "if ($env:PICTURE_STAMP_TOOL) { Add-Content -LiteralPath $env:FIXTURE_LOG -Value ('stamp ' + $env:PICTURE_STAMP_TOOL) }",
      "if ($env:PUB) { Add-Content -LiteralPath $env:FIXTURE_LOG -Value ('publish tool ' + $env:PUB) }",
      "switch -Wildcard ($env:TMO_STEP) {",
      "  'ship build heroes' {",
      "    $dir = Join-Path $env:O 'shots\\hero'",
      "    $null = New-Item -ItemType Directory -Force -Path $dir",
      "    foreach ($view in 'front','rear') { foreach ($ext in '.jpg','.jpg.provenance.json') {",
      "      New-Item -ItemType File -Path (Join-Path $dir ($env:CODE + '_hero_' + $view + $ext)) | Out-Null",
      "    } }",
      "  }",
      "  'publish receipt *' { Write-Output 'SHIP=voidsworn_stub' }",
      "  'publish backup *' { $null = New-Item -ItemType Directory -Force -Path $env:B }",
      "  'publish ships cache' { Write-Output '[assets] ships refreshed:' }",
      "  'publish install *' { Write-Output 'INSTALL READBACK PASS' }",
      "  'publish readback *' { Write-Output 'INSTALL READBACK PASS' }",
      '}',
      'exit 0',
    ].join('\n'));
  }

  function checkPreparedTools() {
    const slot = path.join(tmp, 'slot');
    fs.mkdirSync(slot);
    const originalWatchdog = path.join(slot, 'tools', 'pc', 'tmo.bat');
    write(originalWatchdog, '@echo off\nexit /b 91\n');
    write(path.join(slot, 'godot', 'assets', 'ships', 'manifest.json'), '{}\n');
    write(path.join(slot, 'tools', 'recipe', 'manifest_merge.py'), '');
    write(path.join(slot, 'tools', 'recipe', 'ships', 'voidsworn_stub.json'), '{}\n');
    write(path.join(slot, 'tools', 'recipe', '7_export.bat'), [
      '@echo off',
      '>> "%FIXTURE_LOG%" echo prepared %PC_PREPARED_TOOLS_VERSION%',
      'mkdir "%INSTALL_TO%\\assets\\ships\\%CODE%" "%RECIPE%\\export\\%CODE%"',
      '> "%INSTALL_TO%\\assets\\ships\\%CODE%\\%CODE%.glb" echo fixture',
      'copy /y "%INSTALL_TO%\\assets\\ships\\%CODE%\\%CODE%.glb" "%RECIPE%\\export\\%CODE%\\%CODE%.glb" > nul || exit /b 1',
      'exit /b 0',
    ].join('\n'));
    git(slot, 'init', '-q');
    git(slot, 'add', '.');
    git(slot, '-c', 'user.name=Test', '-c', 'user.email=test@localhost', 'commit', '-qm', 'slot');
    const original = read(originalWatchdog);
    write(path.join(vt, 'build', 'godot', 'project.godot'), '');
    write(path.join(vt, 'blender', 'blender-4.5.14-windows-x64', '4.5', 'python', 'bin', 'python.exe'), '');
    write(path.join(vt, 'godot', 'Godot_v4.7.2-stable_win64_console.exe'), '');
    for (const version of [prepared, current]) installFixtureTools(version);

    const cases = [
      { pointer: current, pinned: prepared, version: prepared },
      { pointer: 'c'.repeat(12), pinned: prepared, version: prepared },
      { pointer: current, tools: path.join(live, prepared, 'pc'), version: prepared },
      { pointer: current, version: current },
    ];
    for (const [i, { pointer, pinned, tools, version }] of cases.entries()) {
      write(path.join(live, 'current.txt'), pointer + '\n');
      const bundle = path.join(live, version);
      const pc = path.join(bundle, 'pc');
      const job = 'job' + i;
      const code = 'V0_' + i;
      fs.mkdirSync(path.join(vt, job));
      const env = { ...fixtureEnv, FIXTURE_LOG: log, FIXTURE_REPO: slot, FIXTURE_PIN: pin,
        PC_PREPARED_TOOLS_VERSION: pinned || '', SHIP_PC_TOOLS: tools || '', STAGES: '7_export',
        SHIP: 'voidsworn_stub', CODE: code, BRANCH: 'fixture', JOB_DIR: job, PYTHONPATH: '', PICTURE_STAMP_TOOL: '' };
      // Invoke the real launcher through tools_live. It copies itself out before running.
      fs.writeFileSync(log, '');
      const launcher = tools ? path.join(live, current, 'pc') : pc;
      const build = runBat(path.join(launcher, 'jobs', 'ship_job.bat'), '', env);
      const out = path.join(vt, job, 'out');
      const buildResult = read(path.join(out, 'result.txt'));
      assert.equal(build.status, 0, build.stdout + build.stderr + buildResult);
      assert.match(buildResult, /^done PASS/m);
      const buildCalls = read(log).trim().split(/\r?\n/);
      for (const helper of ['lock acquire-job', 'lock acquire', 'runner ship-slot-pins', 'watchdog ship import', 'lock release', 'lock release-job']) {
        assert(buildCalls.includes(version + ' ' + helper), buildCalls.join('\n'));
      }
      assert(buildCalls.includes('pysite ' + path.join(pc, 'pysite')), buildCalls.join('\n'));
      assert(buildCalls.includes('prepared ' + version), buildCalls.join('\n'));
      assert(buildCalls.includes('stamp ' + path.join(bundle, 'picture_provenance.py')), buildCalls.join('\n'));
      assert(buildCalls.every(line => !line.startsWith((version === prepared ? current : prepared) + ' ')), buildCalls.join('\n'));
      assert(buildCalls.some(line => line.startsWith(version + ' slot slotrelease ')), buildCalls.join('\n'));
      const scratch = read(path.join(out, 'scratch_path.txt')).trim();
      assert.equal(path.dirname(scratch), fixtureEnv.TEMP);
      assert(buildCalls.includes(version + ' scratch ' + scratch), buildCalls.join('\n'));
      assert.match(buildResult, /job scratch removed after PASS/);
      assert(!fs.existsSync(scratch), 'ship_job left behind ' + scratch);
      assert.equal(read(originalWatchdog), original, 'the slot watchdog was not restored');
      assert.equal(read(path.join(out, 'tmo_handoff.txt')).trim(), git(slot, 'hash-object', path.join(pc, 'tmo.bat')));

      // publish_ship has a version pin or direct current.txt fallback, not a SHIP_PC_TOOLS input.
      if (tools) continue;
      fs.writeFileSync(log, '');
      const pub = runBat(path.join(pc, 'jobs', 'publish_ship.bat'), ' ' + [job, code, pin, '0'.repeat(64)].join(' '), env);
      const publish = path.join(vt, 'publish');
      const receiptDir = fs.readdirSync(publish).find(name => name.startsWith(code + '_'));
      const pubResult = read(path.join(publish, receiptDir, 'result.txt'));
      assert.equal(pub.status, 0, pub.stdout + pub.stderr + pubResult);
      assert.match(pubResult, /^all done PASS/m);
      const pubCalls = read(log).trim().split(/\r?\n/);
      for (const helper of ['watchdog publish receipt ' + code, 'watchdog publish shots ' + code, 'drift publish-' + code]) {
        assert(pubCalls.includes(version + ' ' + helper), pubCalls.join('\n'));
      }
      assert(pubCalls.includes('publish tool ' + path.join(bundle, 'recipe', 'publish_ship.py')), pubCalls.join('\n'));
      const undoTools = path.join(vt, 'build', 'godot', '_replaced', receiptDir, 'tool');
      for (const file of ['publish_ship.py', 'manifest_merge.py']) assert.equal(read(path.join(undoTools, file)).trim(), version);
      assert(pubCalls.includes('stamp ' + path.join(bundle, 'picture_provenance.py')), pubCalls.join('\n'));
      assert(pubCalls.some(line => line.startsWith(version + ' slot slotrelease ')), pubCalls.join('\n'));
      assert(pubCalls.every(line => !line.startsWith((version === prepared ? current : prepared) + ' ')), pubCalls.join('\n'));
    }
    assert.deepEqual(fs.readdirSync(fixtureEnv.TEMP), [], 'fixture tools leaked TEMP files');
    console.log('PASS real ship build and publish keep one tools_live version with a different or broken current.txt, and leave no TEMP scratch');
  }

  checkPreparedTools();
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
