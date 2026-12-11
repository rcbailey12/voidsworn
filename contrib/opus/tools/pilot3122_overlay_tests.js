'use strict';
// Auto-discovered by run_all_checks.js. Real cmd.exe, robocopy and byte comparison.
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

if (process.platform !== 'win32') {
  console.log('SKIP PILOT3122 overlay fixture requires Windows');
  process.exit(0);
}

const overlay = path.resolve(__dirname, '../../../tools/pc/jobs/PILOT3122_overlay.bat');
const temp = fs.realpathSync(os.tmpdir());
const root = fs.mkdtempSync(path.join(temp, 'p3122-'));
const code = 'H9_23';
const candidate = 'new hull';
const original = 'old hull';

function write(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
}

function runOverlay(name, setup) {
  const checkout = path.join(root, name);
  const godot = path.join(checkout, 'godot');
  const ships = path.join(godot, 'assets', 'ships');
  const manifest = path.join(ships, 'manifest.json');
  const dest = path.join(ships, code, `${code}.glb`);
  const saved = path.join(checkout, 'saved install');
  const source = path.join(saved, `${code}.glb`);
  const entry = path.join(checkout, 'manifest_entry.json');
  const list = path.join(checkout, 'pilots.txt');
  const tmo = path.join(checkout, 'tmo.bat');
  const importLog = path.join(checkout, 'overlay_import.txt');
  const moments = path.join(checkout, 'look_moments_3122.started');

  write(path.join(godot, 'project.godot'), 'fixture');
  write(manifest, '{}');
  write(source, candidate);
  write(entry, JSON.stringify({ [code]: 'candidate' }));
  write(list, `${code};${saved};${entry}\r\n`);
  // Stand in for the manifest merge so the test detects even one call before failure.
  write(path.join(checkout, 'tools', 'recipe', 'manifest_merge.py'), `
const fs = require('node:fs');
const path = require('node:path');
fs.copyFileSync(process.argv[2], path.join(process.argv[3], 'assets', 'ships', 'manifest.json'));
`);
  write(tmo, '@echo off\r\necho [assets] ships refreshed\r\necho INSTALL READBACK PASS\r\nexit /b 0\r\n');
  // Like look_bench, only proceed to moments if the pre-run succeeds.
  const launch = path.join(checkout, 'launch.bat');
  write(launch, [
    '@echo off', 'call "%FIX_OVERLAY%" "%CD%"', 'if errorlevel 1 exit /b 1',
    'echo started > "%CD%\\look_moments_3122.started"', 'exit /b 0', ''
  ].join('\r\n'));
  setup(source, dest, checkout);

  const run = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/s', '/c', `""${launch}""`], {
    cwd: checkout, encoding: 'utf8', windowsHide: true, timeout: 30000,
    windowsVerbatimArguments: true,
    env: { ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none', FIX_OVERLAY: overlay,
      G: 'fixture-godot', TMO: tmo, LB_SHIPS: path.join(checkout, 'no fleet'),
      OV_PY: process.execPath, PILOT3122_LIST: list, RANDOM: '3122' }
  });
  assert.ifError(run.error);
  return { status: run.status, output: run.stdout + run.stderr, dest,
    manifest: fs.readFileSync(manifest, 'utf8'), startedImport: fs.existsSync(importLog),
    startedMoments: fs.existsSync(moments) };
}

function assertStopped(run, diagnostic) {
  assert.equal(run.status, 1, run.output);
  assert.equal(run.manifest, '{}', 'manifest must not be merged');
  assert.equal(run.startedImport, false, 'Godot import must not start');
  assert.equal(run.startedMoments, false, 'look_moments_3122.json must not run');
  assert.match(run.output, diagnostic);
}

try {
  // A file where robocopy needs a directory makes the real copy fail.
  const blocked = runOverlay('blocked', (_source, dest) => write(path.dirname(dest), 'blocker'));
  assertStopped(blocked, /OVERLAY FAILED: robocopy could not lay H9_23/);
  console.log('PASS PILOT3122 blocked destination stops before manifest merge and import');

  // Robocopy treats equal size and time as unchanged, even with different bytes.
  const stale = runOverlay('stale', (source, dest) => {
    write(dest, original);
    const stamp = new Date('2022-01-01T00:00:00Z');
    fs.utimesSync(source, stamp, stamp);
    fs.utimesSync(dest, stamp, stamp);
  });
  assertStopped(stale, /OVERLAY FAILED: destination H9_23\.glb could not be verified/);
  assert.equal(fs.readFileSync(stale.dest, 'utf8'), original);
  console.log('PASS PILOT3122 stale destination bytes stop before manifest merge and import');

  for (const suffix of ['damage', 'wreck']) {
    const sidecar = `${code}_${suffix}.glb`;
    const failedMove = runOverlay(`blocked-${suffix}`, (_source, dest, checkout) => {
      write(path.join(path.dirname(dest), sidecar), 'stale sidecar');
      // The move cannot replace a directory at the exact destination filename.
      write(path.join(checkout, 'overlay_aside', `${code}_3122`, sidecar, 'blocker'), 'occupied');
    });
    assertStopped(failedMove, new RegExp(`OVERLAY FAILED: could not move aside ${code}_${suffix}\\.glb`));
    assert.doesNotMatch(failedMove.output, /^moved aside /m);
    assert.equal(fs.readFileSync(path.join(path.dirname(failedMove.dest), sidecar), 'utf8'), 'stale sidecar');
    console.log(`PASS PILOT3122 failed ${suffix} move stops before manifest merge, import and moments`);
  }

  const clean = runOverlay('clean', () => {});
  assert.equal(clean.status, 0, clean.output);
  assert.equal(fs.readFileSync(clean.dest, 'utf8'), candidate);
  assert.deepEqual(JSON.parse(clean.manifest), { [code]: 'candidate' });
  assert.equal(clean.startedImport, true);
  assert.equal(clean.startedMoments, true);
  console.log('PASS PILOT3122 matching destination allows manifest merge and import');
} finally {
  // Remove only the owned fixture under TEMP.
  assert.equal(path.dirname(fs.realpathSync(root)), temp);
  fs.rmSync(root, { recursive: true, force: true });
}
