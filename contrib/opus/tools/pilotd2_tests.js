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
const call = text.indexOf('call "%VT%\\ship_job\\ship_job.bat"');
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
assert(text.includes('if not defined INST if exist "%JD%\\repo\\godot\\assets\\ships\\%CODE%\\%CODE%.glb"'), 'a ship job without out\\installed falls back to its clone');
assert(text.includes('set "EXPORT_CONTACT=1"') && text.includes('set "EXPORT_CONTACT="'), 'PILOTD2 exports with contact=1 for contact_check and clears it');
assert(!/^\s*(del|erase|rd|rmdir)\b/im.test(text), 'PILOTD2 deletes nothing');
console.log('PASS PILOTD2 static contract');

if (process.platform !== 'win32') {
  console.log('SKIP Windows PILOTD2 stub runs (cmd.exe only)');
  process.exit(0);
}

// ---------------------------------------------------------------- Windows stub runs
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'pilotd2-'));
const write = (f, t) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, t.replace(/\r?\n/g, '\r\n')); };
const git = (cwd, args) => { const r = spawnSync('git', args, { cwd, encoding: 'utf8' }); assert.equal(r.status, 0, r.stderr); return r.stdout.trim(); };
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
const sha = crypto.createHash('sha256').update(glb).digest('hex').toUpperCase();

// The ship job: writes a result naming the pin, the export, its manifest entry and the saved install, then clears its
// caller's inputs exactly as tools/pc/jobs/ship_job.bat does. STUB_FAIL lists codes whose job fails.
write(path.join(vt, 'ship_job', 'ship_job.bat'), `@echo off
setlocal
>> "${log}" echo shipjob %CODE% contact=%EXPORT_CONTACT%
set "O=${vt}\\%JOB_DIR%\\out"
if not exist "%O%\\recipe\\export\\%CODE%" mkdir "%O%\\recipe\\export\\%CODE%"
if not exist "%O%\\installed\\%CODE%" mkdir "%O%\\installed\\%CODE%"
if not exist "${vt}\\%JOB_DIR%\\repo" xcopy /e /i /q /h "${repo}" "${vt}\\%JOB_DIR%\\repo" > nul
> "%O%\\result.txt" echo pin %PIN% matches the checkout
>> "%O%\\result.txt" echo commit=%PIN%
> "%O%\\recipe\\export\\%CODE%\\%CODE%.glb" (<nul set /p "=glTF stub")
if "%STUB_CLONE_ONLY%"=="1" (
  rmdir /s /q "%O%\\installed"
  if not exist "${vt}\\%JOB_DIR%\\repo\\godot\\assets\\ships\\%CODE%" mkdir "${vt}\\%JOB_DIR%\\repo\\godot\\assets\\ships\\%CODE%"
  copy /y "%O%\\recipe\\export\\%CODE%\\%CODE%.glb" "${vt}\\%JOB_DIR%\\repo\\godot\\assets\\ships\\%CODE%\\%CODE%.glb" > nul
) else (
  copy /y "%O%\\recipe\\export\\%CODE%\\%CODE%.glb" "%O%\\installed\\%CODE%\\%CODE%.glb" > nul
)
> "%O%\\recipe\\export\\%CODE%\\manifest_entry.json" echo {"files": {"%CODE%.glb": {"sha256": "${sha}"}}}
echo %STUB_FAIL% | findstr /c:"%CODE%" > nul
if not errorlevel 1 (
  >> "%O%\\result.txt" echo done FAILED: stub
  endlocal & set "SHIP=" & set "CODE=" & set "BRANCH=" & set "JOB_DIR=" & set "PIN=" & exit /b 1
)
>> "%O%\\result.txt" echo done PASS
endlocal & set "SHIP=" & set "CODE=" & set "BRANCH=" & set "JOB_DIR=" & set "PIN=" & exit /b 0
`);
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
exit /b 0
`);
write(path.join(vt, 'tools_live', 'current.txt'), 'x');
write(path.join(vt, 'tools_live', 'x', 'pc', 'relay_push.ps1'), `Add-Content -LiteralPath '${log}' -Value ('relay ' + $args[0]); exit 0`);

const run = (extra, list) => {
  fs.writeFileSync(log, '');
  const env = { ...process.env, USERPROFILE: profile, D2_BLENDER: blender, D2_REUSE: '', STUB_FAIL: '', STUB_CLONE_ONLY: '', ...extra };
  const r = spawnSync('cmd.exe', ['/d', '/c', path.join(jobs, 'PILOTD2.bat'), PIN, MAIN, list], { env, encoding: 'utf8', timeout: 240000 });
  if (r.error) throw r.error;
  const res = fs.readFileSync(path.join(vt, 'd2r1', 'pc-out', 'result.txt'), 'utf8');
  return { status: r.status, res, calls: fs.readFileSync(log, 'utf8').split(/\r?\n/).filter(Boolean) };
};
const relayLast = r => {
  assert.equal(r.calls[r.calls.length - 1], 'relay d2r1', 'the relay runs last');
  assert(/all done (PASS|FAILED)/.test(r.res), 'the verdict is in the relayed result');
};

try {
  // 1. Every ship passes: CODE survives the ship job, each ship gets its receipt and bench, the run passes.
  let r = run({}, 'V17_37 V18_51');
  assert.equal(r.status, 0, r.res);
  for (const c of ['V17_37', 'V18_51']) {
    assert(r.res.includes(c + ' PASS:'), c + ' passes: ' + r.res);
    assert(r.calls.includes('shipjob ' + c + ' contact=1'), c + ' exported with EXPORT_CONTACT=1');
    assert(r.calls.includes('receipt ' + c) && r.calls.some(l => l.startsWith('bench ' + c + ' ')), c + ' receipt and bench ran');
  }
  assert(!/ FAILED: no exported \.glb/.test(r.res), 'no false glb miss');
  assert(r.res.includes('all done PASS'));
  relayLast(r);
  console.log('PASS PILOTD2 ships pass with CODE cleared by the ship job');

  // 2. Hammer's ship job fails: the gate stops the batch, nothing else runs, the run fails.
  r = run({ STUB_FAIL: 'V17_37' }, 'V17_37 V18_51');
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

  // 5. Reuse with a saved install that is not the export: that ship fails and says rebuild.
  fs.writeFileSync(path.join(vt, 'd2r1_V17_37', 'out', 'installed', 'V17_37', 'V17_37.glb'), 'other bytes');
  r = run({ D2_REUSE: '1' }, 'V17_37');
  assert.equal(r.status, 1, r.res);
  assert(/V17_37 FAILED: export, manifest entry and saved install differ[^\n]*rebuild it/.test(r.res), r.res);
  assert(!r.calls.includes('receipt V17_37'), 'no receipt on bytes that do not match');
  console.log('PASS PILOTD2 reuse refuses mismatched bytes');

  // 6. The PC's deployed ship job keeps its clone and writes no out\\installed (PILOTD2 r2 at 4e3e835d): the clone's
  // install stands in, its bytes checked, and the bench draws it.
  r = run({ STUB_CLONE_ONLY: '1' }, 'V18_51');
  assert.equal(r.status, 0, r.res);
  assert(r.res.includes('saved install ') && r.res.includes('\\repo\\godot\\assets\\ships\\V18_51'), r.res);
  assert(r.res.includes('V18_51 PASS:'), r.res);
  console.log('PASS PILOTD2 a ship job without out\\installed uses its clone install');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
