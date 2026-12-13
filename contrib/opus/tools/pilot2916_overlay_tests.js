const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

if (process.platform !== 'win32') {
  console.log('SKIP OPUS2916 overlay fixture requires Windows cmd.exe');
  process.exit(0);
}

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pilot2916-'));
const overlay = fs.readFileSync(path.resolve(__dirname, '../../../tools/pc/jobs/OPUS2916_PILOT_overlay.bat'), 'utf8');
const code = 'C14s_23';

function write(file, value) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, value);
}

function bat(file, ...lines) {
  write(file, ['@echo off', ...lines, ''].join('\r\n'));
}

function run(test, { tmo = 'repo', noCopy = false, sidecar = '', importFailure = '', textureState = '' } = {}) {
  const fixture = path.join(root, test);
  const checkout = path.join(fixture, 'checkout');
  const staged = path.join(fixture, 'opus2916', 'OPUS2916_PILOT_overlay.bat');
  const fleet = path.join(fixture, 'fleet');
  const pilot = path.join(fixture, 'pilot');
  const source = path.join(pilot, code + '.glb');
  const dest = path.join(checkout, 'godot', 'assets', 'ships', code, code + '.glb');
  const map = code + '_base.png';
  const destMap = path.join(path.dirname(dest), map);
  const damage = dest.replace(/\.glb$/, '_damage.glb');
  const aside = path.join(checkout, 'overlay_aside', code + '_42');
  const list = path.join(fixture, 'pilots.txt');
  const entry = path.join(fixture, 'entry.json');
  const merged = path.join(fixture, 'merge-called.txt');
  const invocations = path.join(fixture, 'tmo-called.txt');
  const repoTmo = path.join(fixture, 'repo', 'tools', 'pc', 'tmo.bat');
  const callerTmo = path.join(fixture, 'caller', 'tmo.bat');

  write(path.join(checkout, 'godot', 'project.godot'), 'fixture');
  write(path.join(fleet, 'gen', 'manifest.json'), '{}');
  write(path.join(fleet, 'assets', 'ships', 'manifest.json'), '{}');
  write(source, 'pilot');
  write(dest, textureState ? 'pilot' : 'stale'); // Same length and time, but not necessarily the same bytes.
  write(path.join(pilot, map), textureState === 'source' ? 'old map' : 'new map');
  if (textureState !== 'missing') write(destMap, textureState === 'source' ? 'new map' : 'old map');
  const date = new Date('2026-01-10T12:00:00Z');
  for (const file of [source, dest]) fs.utimesSync(file, date, date);
  if (sidecar) write(damage, 'old damage');
  if (sidecar === 'mkdir') write(path.dirname(aside), 'not a directory');
  if (sidecar === 'move') fs.mkdirSync(path.join(aside, path.basename(damage)), { recursive: true });
  const deliverable = bytes => ({ bytes: Buffer.byteLength(bytes), sha256: createHash('sha256').update(bytes).digest('hex') });
  write(entry, JSON.stringify({ files: { [code + '.glb']: deliverable('pilot'), [map]: deliverable('new map') } }));
  write(list, `${code};${pilot};${entry}\r\n`);

  // Use real robocopy in list-only mode to simulate a nonfatal copy that did not update the destination.
  const copyArgs = '/E /IS /IT /IM /NFL';
  if (noCopy) assert.ok(overlay.includes(copyArgs));
  write(staged, noCopy ? overlay.replace(copyArgs, '/L ' + copyArgs) : overlay);
  bat(path.join(checkout, 'launch.bat'), 'call "%FIX_OVERLAY%" "%~dp0."', 'exit /b %ERRORLEVEL%');
  write(path.join(checkout, 'tools', 'recipe', 'manifest_merge.py'),
    'require("node:fs").writeFileSync(process.env.FIX_MERGED, "called");\n');

  if (tmo !== 'missing') {
    bat(tmo === 'caller' ? callerTmo : repoTmo,
      '>> "%FIX_TMO_LOG%" echo %~6 %~7',
      'if "%~6"=="--import" if "%FIX_IMPORT_FAILURE%"=="exit" exit /b 17',
      'if "%~6"=="--import" if "%FIX_IMPORT_FAILURE%"=="log" echo SCRIPT ERROR: fixture',
      'if "%~7"=="res://render/build_assets.gd" echo [assets] ships refreshed',
      'if "%~7"=="res://render/test/installed_ship_check.gd" echo INSTALL READBACK PASS',
      'exit /b 0');
  }
  const result = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', path.join(checkout, 'launch.bat')], {
    cwd: fixture, encoding: 'utf8', windowsHide: true, timeout: 30000,
    env: {
      ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none',
      RANDOM: '42', TMO: tmo === 'caller' ? callerTmo : '', LB_REPO: path.join(fixture, 'repo'),
      LB_SHIPS: fleet, G: 'fixture-godot', OV_PY: process.execPath, OPUS2916_LIST: list, FIX_OVERLAY: staged,
      FIX_MERGED: merged, FIX_TMO_LOG: invocations, FIX_IMPORT_FAILURE: importFailure
    }
  });
  assert.ifError(result.error);
  return { result, dest, destMap, damage, aside, merged, invocations };
}

function failed(run, message, { reachedImport = false } = {}) {
  const { result, merged, invocations } = run;
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, message);
  assert.doesNotMatch(result.stdout, /OVERLAY PASS/);
  assert.equal(fs.existsSync(merged), reachedImport);
  if (reachedImport) assert.equal(fs.readFileSync(invocations, 'utf8').trim(), '--import');
  else assert.ok(!fs.existsSync(invocations), 'must stop before starting Godot');
}

try {
  for (const tmo of ['caller', 'repo']) {
    const pass = run(tmo, { tmo, sidecar: 'ok' });
    assert.equal(pass.result.status, 0, pass.result.stdout + pass.result.stderr);
    assert.match(pass.result.stdout, /OVERLAY PASS: every pilot/);
    assert.equal(fs.readFileSync(pass.dest, 'utf8'), 'pilot');
    assert.equal(fs.readFileSync(pass.destMap, 'utf8'), 'new map');
    assert.ok(!fs.existsSync(pass.damage));
    assert.equal(fs.readFileSync(path.join(pass.aside, path.basename(pass.damage)), 'utf8'), 'old damage');
    assert.ok(fs.existsSync(pass.merged));
    assert.match(fs.readFileSync(pass.invocations, 'utf8'), /^--import /);
  }
  failed(run('no-tmo', { tmo: 'missing' }), /could not resolve tmo\.bat/);
  const stale = run('stale', { noCopy: true });
  failed(stale, /destination GLB differs or cannot be read/);
  assert.equal(fs.readFileSync(stale.dest, 'utf8'), 'stale');
  for (const textureState of ['stale', 'missing', 'source']) {
    const blocked = run('map-' + textureState, { noCopy: true, textureState });
    failed(blocked, /destination deliverable verification/);
    assert.match(blocked.result.stdout + blocked.result.stderr, /C14s_23_base\.png/);
    assert.equal(fs.readFileSync(blocked.dest, 'utf8'), 'pilot');
    if (textureState === 'missing') assert.ok(!fs.existsSync(blocked.destMap));
    else assert.equal(fs.readFileSync(blocked.destMap, 'utf8'), textureState === 'source' ? 'new map' : 'old map');
  }
  for (const sidecar of ['mkdir', 'move']) {
    const blocked = run(sidecar, { sidecar });
    failed(blocked, sidecar === 'mkdir' ? /could not create sidecar directory/ : /could not move aside/);
    assert.equal(fs.readFileSync(blocked.damage, 'utf8'), 'old damage');
    assert.doesNotMatch(blocked.result.stdout, /echo moved aside|^moved aside/m);
  }
  failed(run('import-exit', { importFailure: 'exit' }), /import, see/, { reachedImport: true });
  failed(run('import-log', { importFailure: 'log' }), /import logged errors/, { reachedImport: true });
  console.log('PASS OPUS2916 overlay: staged TMO, same-time copy, GLB and texture verification, sidecar and import guards');
} finally {
  // Only the fixture directory returned by mkdtemp, never the live PC tree.
  const target = fs.realpathSync(root);
  assert.equal(path.dirname(target).toLowerCase(), fs.realpathSync(os.tmpdir()).toLowerCase());
  assert.match(path.basename(target), /^pilot2916-/);
  fs.rmSync(target, { recursive: true, force: true });
}
