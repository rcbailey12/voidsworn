'use strict';
// Issue 3155: tools/pc/jobs/PILOTD2.bat, the D2 forged-scale pilot wrapper. Neon (PR 3257) and Artoo (PR 3159 at 174449bc)
// found that ship_job.bat clears its caller's CODE on exit, so the wrapper looked for export\\.glb, failed a ship that
// passed and skipped the Hammer gate. Static checks run everywhere. On Windows the real bat runs against stubs: a ship job
// that clears CODE (and the rest of its inputs) on both success and failure, a Blender that prints the receipt lines, a
// look bench and a relay that only record they ran.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const BAT = path.join(ROOT, 'tools/pc/jobs/PILOTD2.bat');
const text = fs.readFileSync(BAT, 'utf8').replace(/\r\n/g, '\n');

// ---------------------------------------------------------------- static contract
const call = text.indexOf('call "%TL%\\pc\\jobs\\ship_job.bat"');
assert(call > 0, 'the wrapper calls the shared ship job');
const after = text.slice(call).split('\n');
assert.equal(after[1], 'set "SJX=%ERRORLEVEL%"', 'the ship job exit code is taken first');
assert.equal(after[3], 'set "CODE=%~1"', 'CODE is set again right after the ship job clears it');
assert(!after.slice(1, 3).some(l => l.includes('%CODE%')), 'nothing reads CODE between the call and its reset');
assert(text.includes('if /i "%CODE%"=="V17_37" exit /b 2'), 'the Hammer gate');
assert(/:relay\nif defined ANYFAIL \(echo all done FAILED[^\n]*\) else \(echo all done PASS[^\n]*\)\npowershell[^\n]*relay_push\.ps1/.test(text),
  'the verdict is written before the relay');
assert(text.includes('set "ANYFAIL=1" & goto relay)'), 'a missing Blender fails the run');
assert(text.includes('findstr /b /c:"pin %PIN_ARG% matches the checkout"') && text.includes('findstr /b /c:"commit=%PIN_ARG%"'),
  'the ship job result must name the pin');
assert(text.includes('if "%D2_REUSE%"=="1"') && text.includes('rebuild it"'), 'reuse mode checks the saved bytes or says rebuild');
assert(text.includes('set "OV_FROM=%J%\\ov_%CODE%"') && text.includes('robocopy "%INST%" "%OV_FROM%'), 'the bench draws the checked install copy');
assert(text.includes('set "INST=%JD%\\repo\\godot\\assets\\ships\\%CODE%"'), 'legacy recovery can use its clone');
assert(text.includes('set "EXPORT_CONTACT=1"') && text.includes('set "EXPORT_CONTACT="'), 'PILOTD2 exports with contact=1 for contact_check and clears it');
assert(!/^\s*(del|erase|rd|rmdir)\b/im.test(text), 'PILOTD2 deletes nothing');
console.log('PASS PILOTD2 static contract');

if (process.platform !== 'win32') {
  console.log('SKIP Windows PILOTD2 stub runs (cmd.exe only)');
  process.exit(0);
}

// ---------------------------------------------------------------- Windows stub runs
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'pilotd2-'));
try {
  const write = (f, t) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, t.replace(/\r?\n/g, '\r\n')); };
  const git = (cwd, args) => {
    const r = spawnSync('git', args, { cwd, encoding: 'utf8' });
    if (r.error) throw r.error;
    assert.equal(r.status, 0, r.stderr);
    return r.stdout.trim();
  };
  const profile = path.join(tmp, 'profile');
  const vt = path.join(profile, 'Downloads', 'voidsworn_test');
  const jobs = path.join(tmp, 'tools', 'pc', 'jobs');
  fs.mkdirSync(jobs, { recursive: true });
  fs.copyFileSync(BAT, path.join(jobs, 'PILOTD2.bat'));
  const log = path.join(tmp, 'calls.txt');

  // One checkout stands in for every job's repo: its HEAD is the pin.
  const repo = path.join(tmp, 'repo');
  fs.mkdirSync(repo);
  git(repo, ['init', '-q']);
  fs.writeFileSync(path.join(repo, 'a.txt'), 'a');
  git(repo, ['add', 'a.txt']);
  git(repo, ['-c', 'user.name=t', '-c', 'user.email=t@localhost', 'commit', '-q', '-m', 'pin']);
  const PIN = git(repo, ['rev-parse', 'HEAD']);
  const MAIN = 'b'.repeat(40);
  const glb = Buffer.from('glTF stub');
  const hash = bytes => crypto.createHash('sha256').update(bytes).digest('hex');
  const map = Buffer.from('map stub');
  const liveJobs = path.join(vt, 'tools_live', 'selected', 'pc', 'jobs');

  // The ship job: writes a result naming the pin, the export, its manifest entry and the saved install, then clears its
  // caller's inputs exactly as tools/pc/jobs/ship_job.bat does. STUB_FAIL lists codes whose job fails.
  write(path.join(liveJobs, 'ship_job.bat'), `@echo off
setlocal
if not "%PC_RUNNER_TEST%:%PC_GPU_MODE%"=="1:none" exit /b 125
set "CODE=V17_37"
if "%SHIP%"=="voidsworn_V18" set "CODE=V18_51"
if "%SHIP%"=="voidsworn_S9O" set "CODE=V14_23"
>> "${log}" echo shipjob selected %CODE% contact=%EXPORT_CONTACT%
set "O=${vt}\\%JOB_DIR%\\out"
if not exist "%O%\\recipe\\export\\%CODE%" mkdir "%O%\\recipe\\export\\%CODE%"
if not exist "%O%\\installed\\%CODE%" mkdir "%O%\\installed\\%CODE%"
> "%O%\\result.txt" echo pin %PIN% matches the checkout
>> "%O%\\result.txt" echo commit=%PIN%
> "%O%\\recipe\\export\\%CODE%\\%CODE%.glb" (<nul set /p "=glTF stub")
> "%O%\\recipe\\export\\%CODE%\\map.png" (<nul set /p "=map stub")
copy /y "%O%\\recipe\\export\\%CODE%\\%CODE%.glb" "%O%\\installed\\%CODE%\\%CODE%.glb" > nul
copy /y "%O%\\recipe\\export\\%CODE%\\map.png" "%O%\\installed\\%CODE%\\map.png" > nul
> "%O%\\slot_checkout.txt" echo mock checkout at %PIN%
> "%O%\\recipe\\export\\%CODE%\\manifest_entry.json" echo {"files": {"%CODE%.glb": {"sha256": "${hash(glb)}"}, "map.png": {"sha256": "${hash(map)}"}}}
echo %STUB_FAIL% | findstr /c:"%CODE%" > nul
if not errorlevel 1 (
  >> "%O%\\result.txt" echo done FAILED: stub
  endlocal & set "SHIP=" & set "CODE=" & set "BRANCH=" & set "JOB_DIR=" & set "PIN=" & exit /b 1
)
>> "%O%\\result.txt" echo done PASS
endlocal & set "SHIP=" & set "CODE=" & set "BRANCH=" & set "JOB_DIR=" & set "PIN=" & exit /b 0
`);
  write(path.join(liveJobs, 'ship_receipt_source.bat'), `@echo off
>> "${log}" echo receipt-source %~1
exit /b 0
`);
  const wrongTools = `@echo off
>> "${log}" echo WRONG ship job
exit /b 125
`;
  write(path.join(vt, 'ship_job', 'ship_job.bat'), wrongTools);
  write(path.join(vt, 'tools_live', 'other', 'pc', 'jobs', 'ship_job.bat'), wrongTools);
  const blender = path.join(tmp, 'blender_stub.bat');
  write(blender, `@echo off
>> "${log}" echo receipt %CODE%
echo RECEIPT %CODE% forged scale by default: PASS
echo RECEIPT %CODE% turrets recorded: PASS
exit /b 0
`);
  write(path.join(jobs, 'look_bench.bat'), `@echo off
>> "${log}" echo bench %OV_CODE% %OV_FROM%
if not exist "%OV_FROM%\\assets\\ships\\%OV_CODE%\\%OV_CODE%.glb" exit /b 1
if not exist "%OV_FROM%\\assets\\ships\\%OV_CODE%\\map.png" exit /b 1
exit /b 0
`);
  const current = path.join(vt, 'tools_live', 'current.txt');
  write(current, 'other\n');
  write(path.join(liveJobs, '..', 'relay_push.ps1'), `Add-Content -LiteralPath '${log.replace(/'/g, "''")}' -Value ('relay ' + $args[0]); exit 0`);

  let runCount = 0;
  const run = (extra, list) => {
    // Each run gets a clean pilot output tree without deleting previous fixture evidence.
    const result = path.join(vt, 'd2r1');
    if (fs.existsSync(result)) fs.renameSync(result, result + '-' + ++runCount);
    fs.writeFileSync(log, '');
    const env = { ...process.env, USERPROFILE: profile, TEMP: tmp, TMP: tmp, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none',
      PC_PREPARED_TOOLS_VERSION: 'selected', D2_BLENDER: blender, D2_REUSE: '', STUB_FAIL: '', ...extra };
    const r = spawnSync('cmd.exe', ['/d', '/c', path.join(jobs, 'PILOTD2.bat'), PIN, MAIN, list], { env, encoding: 'utf8', timeout: 240000 });
    if (r.error) throw r.error;
    const resultFile = path.join(result, 'pc-out', 'result.txt');
    assert(fs.existsSync(resultFile), r.stdout + r.stderr);
    const res = fs.readFileSync(resultFile, 'utf8');
    const calls = fs.readFileSync(log, 'utf8').split(/\r?\n/).filter(Boolean);
    assert(!calls.includes('WRONG ship job'), 'never call the frozen or unselected tools copy');
    return { status: r.status, res, calls };
  };
  const relayLast = r => {
    assert.equal(r.calls[r.calls.length - 1], 'relay d2r1', 'the relay runs last');
    assert(/all done (PASS|FAILED)/.test(r.res), 'the verdict is in the relayed result');
  };

  // 1. Every ship passes: CODE survives the ship job, each ship gets its receipt and bench, the run passes.
  let r = run({}, 'V17_37 V18_51');
  assert.equal(r.status, 0, r.res);
  for (const c of ['V17_37', 'V18_51']) {
    assert(r.res.includes(c + ' PASS:'), c + ' passes: ' + r.res);
    assert(r.calls.includes('shipjob selected ' + c + ' contact=1'), c + ' exported with EXPORT_CONTACT=1 from selected tools');
    assert(r.calls.includes('receipt ' + c) && r.calls.some(l => l.startsWith('bench ' + c + ' ')), c + ' receipt and bench ran');
  }
  assert(!/ FAILED: no exported \.glb/.test(r.res), 'no false glb miss');
  assert(r.res.includes('all done PASS'));
  assert(r.calls.includes('receipt-source ' + PIN), 'fresh builds get receipt inputs at the exact pin');
  relayLast(r);
  console.log('PASS PILOTD2 ships pass with CODE cleared by the ship job');

  // 2. Hammer's ship job fails: the gate stops the batch, nothing else runs, the run fails.
  write(current, 'selected\n');
  r = run({ STUB_FAIL: 'V17_37', PC_PREPARED_TOOLS_VERSION: '' }, 'V17_37 V18_51');
  assert.equal(r.status, 1, r.res);
  assert(r.res.includes('V17_37 FAILED: ship job exit 1'), r.res);
  assert(r.res.includes('Hammer (V17_37) failed its ship job'), r.res);
  assert(!r.calls.some(l => /V18_51/.test(l)), 'Hearth never ran after the Hammer gate');
  assert(r.res.includes('all done FAILED'));
  relayLast(r);
  console.log('PASS PILOTD2 Hammer gate stops the batch');

  // 3. A later ship fails: the run goes on to the next ship and fails at the end.
  r = run({ STUB_FAIL: 'V18_51' }, 'V17_37 V18_51 V14_23');
  assert.equal(r.status, 1, r.res);
  assert(r.res.includes('V18_51 FAILED: ship job exit 1') && r.res.includes('V14_23 PASS:'), r.res);
  console.log('PASS PILOTD2 a later failure does not stop the batch');

  // 4. Reuse: no ship job runs, the saved bytes are checked, receipt and bench run.
  r = run({ D2_REUSE: '1' }, 'V17_37');
  assert.equal(r.status, 0, r.res);
  assert(!r.calls.some(l => l.startsWith('shipjob')), 'reuse rebuilds nothing');
  assert(r.res.includes('V17_37 PASS:'), r.res);
  console.log('PASS PILOTD2 reuse runs only the receipt and bench');

  const receiptHelper = path.join(liveJobs, 'ship_receipt_source.bat');
  fs.renameSync(receiptHelper, receiptHelper + '.off');
  r = run({ D2_REUSE: '1' }, 'V17_37');
  assert.equal(r.status, 1, r.res);
  assert(r.res.includes('selected tools_live version is missing ship_receipt_source.bat'), r.res);
  assert(!r.calls.some(l => /^(receipt|bench) /.test(l)), 'modern reuse stops before the receipt or bench');
  fs.renameSync(receiptHelper + '.off', receiptHelper);
  console.log('PASS PILOTD2 modern reuse refuses a missing receipt helper');

  // 5. Reuse with a saved install that is not the export: that ship fails and says rebuild.
  fs.writeFileSync(path.join(vt, 'd2r1_V17_37', 'out', 'installed', 'V17_37', 'V17_37.glb'), 'other bytes');
  r = run({ D2_REUSE: '1' }, 'V17_37');
  assert.equal(r.status, 1, r.res);
  assert(/V17_37 FAILED: export, manifest entry and saved install differ[^\n]*rebuild it/.test(r.res), r.res);
  assert(!r.calls.includes('receipt V17_37'), 'no receipt on bytes that do not match');
  console.log('PASS PILOTD2 reuse refuses mismatched bytes');

  // 6. Seed a saved legacy install without ever executing the frozen launcher.
  const legacy = path.join(vt, 'd2r1_V15_37');
  const clone = path.join(legacy, 'repo');
  fs.cpSync(repo, clone, { recursive: true });
  const code = 'V15_37';
  const exp = path.join(legacy, 'out', 'recipe', 'export', code);
  const inst = path.join(clone, 'godot', 'assets', 'ships', code);
  for (const dir of [exp, inst]) {
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, code + '.glb'), glb);
    fs.writeFileSync(path.join(dir, 'map.png'), map);
  }
  write(path.join(legacy, 'out', 'result.txt'), `pin ${PIN} matches the checkout\ncommit=${PIN}\ndone PASS\n`);
  write(path.join(exp, 'manifest_entry.json'), JSON.stringify({
    files: { [code + '.glb']: { sha256: hash(glb) }, 'map.png': { sha256: hash(map) } },
  }));
  r = run({ D2_REUSE: '1' }, code);
  assert.equal(r.status, 0, r.res);
  assert(r.res.includes('saved install ' + inst) && r.res.includes(code + ' PASS:'), r.res);
  assert(r.calls.every(l => !l.startsWith('shipjob') && !l.startsWith('receipt-source')), 'legacy recovery uses only the saved clone');
  relayLast(r);
  console.log('PASS PILOTD2 legacy recovery uses the exact-pin clone without a build');

  fs.writeFileSync(path.join(inst, 'map.png'), 'changed map, same GLB');
  r = run({ D2_REUSE: '1' }, code);
  assert.equal(r.status, 1, r.res);
  assert(r.res.includes('saved install differ'), r.res);
  const assetLog = fs.readFileSync(path.join(vt, 'd2r1', 'pc-out', code, 'asset_bytes.txt'), 'utf8');
  assert.match(assetLog, /Asset hash mismatch: map\.png/);
  assert(!r.calls.includes('receipt ' + code));
  console.log('PASS PILOTD2 legacy recovery rejects a changed map even when the GLB matches');

  fs.writeFileSync(path.join(inst, 'map.png'), map);
  git(clone, ['-c', 'user.name=t', '-c', 'user.email=t@localhost', 'commit', '--allow-empty', '-qm', 'different pin']);
  r = run({ D2_REUSE: '1' }, code);
  assert.equal(r.status, 1, r.res);
  assert(r.res.includes('not the pin: rebuild it'), r.res);
  assert(!r.calls.includes('receipt ' + code));
  console.log('PASS PILOTD2 legacy recovery rejects the wrong checkout pin');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
