'use strict';
// Issue 1663 (Ryan, Nov 22 2026, owner decision 4): build\export refreshes overnight only when gpu_go.txt is clear, the
// PC is idle, C: has 75 GB free and main changed game files. Static contract for the watcher hook, the job and
// g2_export's idle promotion; the decider (tools/pc/overnight_export.ps1) runs for real under pwsh (Linux CI).
// Issue 4359: the SKIPPED, FAILED, CANDIDATE and PROMOTED receipts run for real, and on Windows so does the whole job bat.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');
const root = path.resolve(__dirname, '../../..');
const read = p => fs.readFileSync(path.join(root, p), 'utf8').replace(/\r\n/g, '\n');
const watcher = read('tools/pc/watcher.bat'), job = read('tools/pc/jobs/overnight_export_job.bat'), g2 = read('tools/pc/jobs/g2_export.bat');

const idle = watcher.slice(watcher.indexOf('\n:idle\n'));
assert(/if "%OX_MINUTE%"=="%time:~0,4%" goto idle_wait\n/.test(idle), 'the decider runs about every 10 minutes, not every 5 seconds');
assert(/powershell [^\n]*-File "tools_live\\%TLV%\\pc\\overnight_export\.ps1" >> "queue\\logs\\overnight_export\.txt" 2>&1/.test(idle), 'the watcher runs the tools_live decider and logs it');
assert(watcher.indexOf('overnight_export') > watcher.indexOf('if not defined J goto idle'), 'only from the idle branch');
assert(/call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"/.test(job) && /call "%HEAD%" tail/.test(job), 'the export job runs through the job head');
assert(/if not defined ON_PIN \(echo FAILED[^\n]*exit \/b 2\)/.test(job) && /set "PIN_NEW=%ON_PIN%"/.test(job), 'the job pins the commit the decider saw');
assert(/set "OJ_SLOTS=0"\n/.test(job) && /set "OJ_SLOT_KIND=cpu"\n/.test(job), 'a fresh checkout until the slots rollout turns slots on for every caller');
assert(/powershell [^\n]*-File "%ON_HERE%\.\.\\overnight_export\.ps1" -Check start -SkipTo "%ON_SKIP%"/.test(job) && job.indexOf('-Check start -SkipTo') < job.indexOf('call "%HEAD%" init') && job.indexOf('call "%HEAD%" init') < job.indexOf('call "%HEAD%" checkout'), 'the gates are checked again when the job starts, before it claims or checks out anything');
assert(/if "%ON_RC%"=="3" goto skipped\n/.test(job) && /\n:skipped\n(?:call :relay [^\n]*\n)?exit \/b 0\n/.test(job), 'a gate that no longer holds ends the job as skipped, not failed');
assert(!/call "%HEAD%" tail/.test(job.slice(job.indexOf('\n:skipped\n'), job.indexOf('\n:one\n'))), 'a skipped night never reaches the tail that writes done PASS');
assert(/set "G2_PROMOTE_CHECK=%ON_HERE%\.\.\\overnight_export\.ps1"/.test(job) && /if "%ON_RC%"=="3" \(set "ON_OUTCOME=CANDIDATE" [^\n]*exit \/b 0\)/.test(job) && job.indexOf('set "ON_OUTCOME=CANDIDATE"') < job.indexOf("'exported '"), 'a held promotion ends as a candidate and records nothing');
assert(/state\.txt could not record it" & exit \/b 1\)\nset "ON_OUTCOME=PROMOTED"\n/.test(job) && job.split('set "ON_OUTCOME=PROMOTED"').length === 2, 'PROMOTED only once the commit is recorded');
assert(!/OJ_DEFER_RELAY/.test(job) && job.indexOf('set "JW=%~f0"') < job.indexOf('call "%HEAD%" tail'), 'a held candidate writes its own result inside the tail, before the relay, and never relabels a PASS');
assert(job.indexOf('if defined JW_STOP') < job.indexOf('g2_export.bat" "%OJ_REPO%'), 'no export after a failed checkout or ships copy');
assert(job.indexOf('set "G2_PROMOTE_ONLY_IDLE=1"') < job.indexOf('g2_export.bat"') && job.indexOf("'exported '") > job.indexOf('if not "%ON_RC%"=="0" (call "%JW%" fail "g2_export'), 'the commit is recorded only after a passed export');
assert(!/build\\godot\\[^\n]*(?:robocopy|del |rmdir|move )/i.test(job), 'build\\godot itself is never changed');
const promote = g2.slice(g2.indexOf('G2_PROMOTE_ONLY_IDLE'));
assert(/tasklist [^\n]*findstr [^\n]*Voidsworn\.exe[^\n]*Voidsworn\.console\.exe/.test(promote) && promote.indexOf('tasklist') < promote.indexOf('[IO.Directory]::Move($live, $backup)'), 'the live export is not replaced while the game runs');
assert(/-File "%G2_PROMOTE_CHECK%" -Check promote/.test(promote) && promote.indexOf('-Check promote') < promote.indexOf('[IO.Directory]::Move($live, $backup)') && /if "%PROMOTE_RC%"=="3" \([^\n]*goto held_candidate\)/.test(promote) && /\n:held_candidate\n(?:(?!\n:)[\s\S])*?exit \/b 3\n/.test(promote), 'the gates are checked again just before promotion');
assert(/^if "%G2_ARG:~1,1%"==":" set "PROJ=%~f1"\r?$/m.test(g2), 'g2_export takes a full project path');
// Issue 1739: cmd cannot parse a substring of an undefined variable, so a line holding %G2_ARG:~ is reached only after
// a goto has proved G2_ARG is set; on one shared line the whole job died at parse time when called with no argument.
const g2Lines = g2.split(/\r?\n/);
const g2Guard = g2Lines.indexOf('if not defined G2_ARG goto g2_arg_done');
assert(g2Guard >= 0 && g2Lines.indexOf(':g2_arg_done') > g2Guard, 'g2_export skips its argument test when there is no argument');
g2Lines.forEach((line, i) => {
  if (line.includes('%G2_ARG:~')) assert(i > g2Guard && i < g2Lines.indexOf(':g2_arg_done') && !/\bif defined\b/.test(line), 'line ' + (i + 1) + ' substrings G2_ARG outside its guard');
});
console.log('PASS overnight export static: watcher hook every 10 minutes when idle, job through the head on the decided pin, no promotion while the game runs');

const windows = process.platform === 'win32';
const shell = windows ? 'powershell.exe' : 'pwsh';
if (!spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).error) outcomes();
if (windows || spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).error) {
  if (process.env.CI && !windows) throw new Error(`${shell} is required in CI`);
  console.log('SKIP overnight export fixtures: they need pwsh (Linux CI runs them)');
  process.exit(0);
}

// Issue 4359: a night that built nothing used to end as "done PASS". Each ending now has its own receipt.
function outcomes() {
  const box = fs.mkdtempSync(path.join(os.tmpdir(), 'overnight-outcomes-'));
  const vt = path.join(box, 'home', 'Downloads', 'voidsworn_test'), attempts = path.join(vt, 'opus1663night');
  const put = (file, text) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, text); };
  const get = file => fs.readFileSync(file, 'latin1');
  const dark = '2026-11-23T08:00:00Z', noon = '2026-11-23T18:00:00Z', pin = 'a'.repeat(40);
  const env = extra => {
    const e = { ...process.env, PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: vt, PC_TEST_NOW: dark, PC_TEST_PROCS: 'explorer', PC_TEST_FREE_GB: '200', ON_PIN: pin, POWERSHELL_TELEMETRY_OPTOUT: '1', ...extra };
    for (const k of ['G2_NO_PROMOTE', 'G2_EXPORT_TO', 'G2_SEEDED_PROJECT', 'OJ_DEFER_RELAY', 'ON_HELD_JW', 'JW_STOP', 'JW_FAILED', 'JW_REQUEUED', 'JW_FAILURE_EXIT', 'JW_CONTINUE', 'JW_ATTEMPT_LEASE_ACTIVE', 'STUB_CHANGED', 'STUB_HOLD']) if (!extra || !(k in extra)) delete e[k];
    return e;
  };
  const ask = (extra, ...args) => {
    const r = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(root, 'tools/pc/overnight_export.ps1'), ...args], { env: env(extra), encoding: 'utf8', timeout: 60000, windowsHide: true });
    return { status: r.status, out: (r.stdout + '\n' + r.stderr).replace(/\s+/g, ' ') };
  };
  try {
    put(path.join(vt, 'gpu_go.txt'), 'GPU cleared\n');
    // SKIPPED: its own attempt folder, and no line in it that any reader takes for a pass
    const skip = path.join(attempts, 'out_20261123_180000_7');
    let r = ask({ PC_TEST_NOW: noon }, '-Check', 'start', '-SkipTo', skip);
    assert.equal(r.status, 3, r.out);
    assert.equal(get(path.join(skip, 'done.txt')), 'SKIPPED: outside the 1 to 5 AM Central window (12:00)\r\n');
    const skipped = get(path.join(skip, 'status.txt'));
    assert.match(skipped, /^outcome SKIPPED\r$/m); assert.match(skipped, /^done SKIPPED: outside the 1 to 5 AM Central window \(12:00\)\r$/m); assert.match(skipped, /^all done /m);
    assert.doesNotMatch(skipped + get(path.join(skip, 'done.txt')), /\bPASS\b/, 'a skipped night never says PASS');
    assert.equal(get(path.join(skip, 'relay_branch.txt')), 'relay2/pc-out-opus1663night out_20261123_180000_7\r\n');
    // a gate that holds writes nothing; a receipt goes only into a new attempt folder of this job
    const none = path.join(attempts, 'out_20261123_020000_8');
    r = ask({}, '-Check', 'start', '-SkipTo', none);
    assert(r.status === 0 && !fs.existsSync(none), 'the gates hold, so no receipt: ' + r.out);
    for (const bad of [path.join(vt, 'elsewhere', 'out_20261123_180000_9'), path.join(attempts, 'notes'), path.join(attempts, '..', 'opus1663night_2', 'out_20261123_180000_9')]) {
      r = ask({ PC_TEST_NOW: noon }, '-Check', 'start', '-SkipTo', bad);
      assert(r.status === 1 && !fs.existsSync(bad), 'a receipt outside this job is refused: ' + bad + ' ' + r.out);
    }
    put(path.join(skip, 'done.txt'), 'kept\n');
    r = ask({ PC_TEST_NOW: noon }, '-Check', 'start', '-SkipTo', skip);
    assert(r.status === 1 && get(path.join(skip, 'done.txt')) === 'kept\n', 'an attempt that exists is never written over: ' + r.out);

    // CANDIDATE: one receipt with the reason g2_export printed, and every byte of the log before it unchanged
    const earlier = Buffer.from('start caf\xe9\r\nPASS step\r\n', 'latin1');
    const attempt = (n, done) => {
      const dir = path.join(attempts, 'out_20261123_030000_' + n);
      put(path.join(dir, 'status.txt'), earlier);
      put(path.join(dir, 'out_new', 'export_call.txt'), 'G2_HELD=the overnight gates no longer hold\r\nG2_CANDIDATE=C:\\x\r\n');
      if (done) put(path.join(dir, 'done.txt'), done);
      return dir;
    };
    const candidate = 'PASS CANDIDATE: the overnight gates no longer hold; build\\export was not replaced';
    const receipt = (dir, text = candidate) => {
      assert.equal(get(path.join(dir, 'done.txt')), text + '\r\n');
      assert.equal(get(path.join(dir, 'status.txt')), earlier.toString('latin1') + 'outcome CANDIDATE ' + pin + '\r\ndone ' + text + '\r\nall done 2026-11-23 02:00 Central\r\n');
      assert.deepEqual(fs.readdirSync(dir).sort(), ['done.txt', 'out_new', 'status.txt'], 'no half receipt is left');
    };
    const held = attempt(1);
    r = ask({}, '-Candidate', held);
    assert.equal(r.status, 0, r.out);
    receipt(held);
    // A result that is already there stands, and one that cannot be written leaves the log as it was.
    for (const [n, done] of [[2, 'PASS\r\n'], [3, 'FAILED: g2_export\r\n']]) {
      const dir = attempt(n, done);
      r = ask({}, '-Candidate', dir);
      assert(r.status === 1 && get(path.join(dir, 'done.txt')) === done && fs.readFileSync(path.join(dir, 'status.txt')).equals(earlier), 'an attempt has one result: ' + r.out);
    }
    const blocked = attempt(4);
    fs.mkdirSync(path.join(blocked, 'done.txt'));
    r = ask({}, '-Candidate', blocked);
    assert(r.status === 1 && fs.readFileSync(path.join(blocked, 'status.txt')).equals(earlier), 'no done.txt, so no result line either: ' + r.out);
    assert.deepEqual(fs.readdirSync(blocked).sort(), ['done.txt', 'out_new', 'status.txt'], 'no half receipt is left');
    if (windows) {
      // Another program holds status.txt, then the export's own log: for a moment, then for good.
      const holder = path.join(box, 'hold.ps1');
      put(holder, [
        'param($File, $Script, $Attempt, [int]$Milliseconds)',
        "$held = [IO.File]::Open($File, 'Open', 'Read', 'None')",
        "$p = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File \"{0}\" -Candidate \"{1}\"' -f $Script, $Attempt)",
        '$null = $p.Handle',
        'if ($Milliseconds) { Start-Sleep -Milliseconds $Milliseconds; $early = $p.HasExited; $held.Dispose() }',
        '$p.WaitForExit()',
        '$held.Dispose()',
        "if ($early) { throw 'the receipt did not wait' }",
        'exit $p.ExitCode'].join('\r\n'));
      const whileHeld = (dir, ms, file = 'status.txt') => spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', holder, path.join(dir, file),
        path.join(root, 'tools/pc/overnight_export.ps1'), dir, String(ms)], { env: env({}), encoding: 'utf8', timeout: 60000, windowsHide: true });
      const briefly = attempt(5), always = attempt(6);
      let h = whileHeld(briefly, 5000);
      assert.equal(h.status, 0, h.stdout + h.stderr);
      receipt(briefly);
      h = whileHeld(always, 0);
      assert.equal(h.status, 1, h.stdout + h.stderr);
      assert(!fs.existsSync(path.join(always, 'done.txt')) && fs.readFileSync(path.join(always, 'status.txt')).equals(earlier), 'a log held for good gets no result at all');
      assert.deepEqual(fs.readdirSync(always).sort(), ['out_new', 'status.txt'], 'no half receipt is left');
      const logBriefly = attempt(7), logAlways = attempt(8), log = path.join('out_new', 'export_call.txt');
      h = whileHeld(logBriefly, 5000, log);
      assert.equal(h.status, 0, h.stdout + h.stderr);
      receipt(logBriefly);
      h = whileHeld(logAlways, 0, log);
      assert.equal(h.status, 0, 'the log only words the receipt\n' + h.stdout + h.stderr);
      receipt(logAlways, 'PASS CANDIDATE: its promotion was held; build\\export was not replaced');
    }
    console.log('PASS overnight export receipts: SKIPPED and CANDIDATE say why, stay inside the job folder, wait out a busy file and never replace or contradict another receipt');
    if (windows) jobBat({ box, vt, attempts, put, get, env, noon, pin });
  } finally { removeTestDir(box); }   // waits for a five second hold, or a failed check would be reported as a busy folder
}

// The real job bat and the real job_wrap from the start gate to the receipt, with a stub job head and a stub g2_export in a
// scratch home. The stub tail takes the real one's steps: a changed options file fails the job, then job_wrap's end.
function jobBat({ box, vt, attempts, put, get, env, noon, pin }) {
  const crlf = lines => lines.join('\r\n') + '\r\n';
  const pc = path.join(box, 'tools', 'pc'), jobs = path.join(pc, 'jobs'), calls = path.join(box, 'calls.txt');
  for (const f of fs.readdirSync(path.join(root, 'tools/pc'))) if (f.endsWith('.ps1')) put(path.join(pc, f), fs.readFileSync(path.join(root, 'tools/pc', f)));
  put(path.join(jobs, 'overnight_export_job.bat'), job.replace(/\n/g, '\r\n'));
  put(path.join(pc, 'job_wrap.bat'), read('tools/pc/job_wrap.bat').replace(/\n/g, '\r\n'));
  put(path.join(jobs, 'g2_export.bat'), crlf(['@echo off', '>> "%STUB_CALLS%" echo export "%~1" no_promote=[%G2_NO_PROMOTE%] to=[%G2_EXPORT_TO%] seeded=[%G2_SEEDED_PROJECT%]',
    'if "%STUB_EXPORT%"=="3" echo G2_HELD=Voidsworn is running', 'exit /b %STUB_EXPORT%']));
  put(path.join(box, 'jw.bat'), crlf(['@echo off', '>> "%STUB_CALLS%" echo job_wrap %~1', 'call "%STUB_WRAP%" %*', 'exit /b %ERRORLEVEL%']));
  put(path.join(box, 'head.bat'), crlf(['@echo off', '>> "%STUB_CALLS%" echo %~1 defer=[%OJ_DEFER_RELAY%]', 'goto %~1',
    ':init', 'set "OJ_OUT=%STUB_OUT%"', 'set "OJ_ST=%STUB_OUT%\\status.txt"', 'set "OJ_REPO=%STUB_OUT%\\new"', 'set "JW=%STUB_JW%"',
    'set "JW_OUT=%STUB_OUT%"', 'set "JW_ST=%STUB_OUT%\\status.txt"', 'exit /b 0',
    ':checkout', ':ships', 'exit /b 0',
    ':tail', 'if defined STUB_HOLD powershell -NoProfile -ExecutionPolicy Bypass -File "%STUB_HOLD%" "%OJ_OUT%\\out_new\\export_call.txt"',
    'if defined STUB_CHANGED call "%JW%" fail "Ryan\'s real options changed during the job"', 'set "JW_KEEP_ATTEMPT_LEASE=1"',
    'call "%JW%" end', 'set "OJ_RC=%ERRORLEVEL%"', 'set "STUB_DONE="', 'set /p STUB_DONE=<"%OJ_OUT%\\done.txt"',
    '>> "%STUB_CALLS%" echo relay code=%OJ_RC% done=[%STUB_DONE%]', 'exit /b %OJ_RC%']));
  // Returns once the file is held. The hold itself runs on in its own process and ends after five seconds.
  const holdLog = path.join(box, 'hold_log.ps1');
  put(holdLog, crlf(['param($File, [switch]$Hold)', '$mark = "$File.held"',
    'if ($Hold) {', "  $held = [IO.File]::Open($File, 'Open', 'Read', 'None')", "  [IO.File]::WriteAllText($mark, '')", '  Start-Sleep -Seconds 5', '  $held.Dispose()', '  exit', '}',
    "$p = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File \"{0}\" \"{1}\" -Hold' -f $PSCommandPath, $File)",
    'while (-not [IO.File]::Exists($mark)) { if ($p.HasExited) { throw "the hold never started" }; Start-Sleep -Milliseconds 50 }']));
  fs.mkdirSync(path.join(vt, 'build'), { recursive: true });
  const state = path.join(vt, 'overnight_export', 'state.txt');
  let serial = 0;
  const night = (name, code, extra = {}, before = () => {}) => {
    const out = path.join(attempts, 'out_20261123_040000_' + (++serial));
    fs.rmSync(calls, { force: true }); fs.rmSync(state, { recursive: true, force: true });
    before(out);
    put(path.join(out, 'new', 'tools', 'pc', 'jobs', 'g2_playtest_capture.bat'), '@echo off\r\nexit /b 0\r\n');
    const old = new Set(fs.readdirSync(attempts));
    const r = spawnSync('cmd.exe', ['/d', '/s', '/c', 'call "' + path.join(jobs, 'overnight_export_job.bat') + '"'], {
      windowsVerbatimArguments: true, windowsHide: true, encoding: 'utf8', timeout: 60000,
      env: { ...env({ USERPROFILE: path.join(box, 'home'), ON_DATE: '2026-11-22T20:00:00-06:00', OPUS_JOB_HEAD: path.join(box, 'head.bat'), OPUS_JOB_HEAD_PREMERGE: '1',
        STUB_CALLS: calls, STUB_OUT: out, STUB_JW: path.join(box, 'jw.bat'), STUB_WRAP: path.join(pc, 'job_wrap.bat'), JW_NO_JANITOR: '1', STUB_EXPORT: String(code), ...extra }), G2_NO_PROMOTE: '1', G2_EXPORT_TO: 'C:\\other', G2_SEEDED_PROJECT: 'C:\\other' },
    });
    const made = fs.readdirSync(attempts).filter(n => !old.has(n));
    return { name, r, out, made, calls: fs.existsSync(calls) ? get(calls) : '', said: name + '\n' + r.stdout + '\n' + r.stderr };
  };
  let n = night('PROMOTED', 0);
  assert.equal(n.r.status, 0, n.said);
  assert.equal(get(path.join(n.out, 'done.txt')), 'PASS\r\n', n.said);
  assert(get(path.join(n.out, 'status.txt')).includes('outcome PROMOTED ' + pin), n.said);
  assert.match(get(state), new RegExp('^exported ' + pin + '\r$', 'm'), 'a promotion records its commit');
  assert(/^export ".*\\new\\godot" no_promote=\[\] to=\[\] seeded=\[\]\r$/m.test(n.calls), 'switches from another job never reach the export: ' + n.calls);
  assert(/^tail defer=\[\]\r$/m.test(n.calls) && /^relay code=0 done=\[PASS\]\r$/m.test(n.calls), n.calls);
  n = night('CANDIDATE', 3);
  assert.equal(n.r.status, 0, n.said);
  const heldText = 'PASS CANDIDATE: Voidsworn is running; build\\export was not replaced';
  assert.equal(get(path.join(n.out, 'done.txt')), heldText + '\r\n', n.said);
  const text = get(path.join(n.out, 'status.txt'));
  assert(text.includes('outcome CANDIDATE ' + pin) && text.includes('\r\ndone ' + heldText + '\r\n') && !/^done PASS\r$/m.test(text) && text.split('\r\ndone ').length === 2, text);
  assert(!/^job_wrap end\r$/m.test(n.calls), 'the step that writes a plain PASS never runs, so none can be left behind: ' + n.calls);
  assert(n.calls.includes('relay code=0 done=[' + heldText + ']\r\n'), 'the relay already sees the receipt: ' + n.calls);
  assert(!fs.existsSync(state), 'a held candidate records no export'); assert(/^tail defer=\[\]\r$/m.test(n.calls), 'and the head sends it: ' + n.calls);
  // The export's log is still held by another program when the receipt is written.
  n = night('CANDIDATE, log held for 5 s', 3, { STUB_HOLD: holdLog });
  assert.equal(n.r.status, 0, n.said);
  assert(fs.existsSync(path.join(n.out, 'out_new', 'export_call.txt.held')), 'the log was held: ' + n.said);
  assert.equal(get(path.join(n.out, 'done.txt')), heldText + '\r\n', n.said);
  assert(n.calls.includes('relay code=0 done=[' + heldText + ']\r\n') && !get(path.join(n.out, 'status.txt')).includes('FAILED'), n.said);
  // A held candidate whose tail or receipt fails is a plain failure, with one result.
  const failed = (night, why) => {
    const log = get(path.join(night.out, 'status.txt'));
    assert.equal(night.r.status, 1, night.said);
    assert.equal(get(path.join(night.out, 'done.txt')), 'FAILED: ' + why + '\r\n', night.said);
    assert(log.includes('outcome FAILED ' + pin) && log.includes('\r\ndone FAILED: ' + why + '\r\n') && !/^outcome (?:CANDIDATE|PROMOTED)|^done PASS/m.test(log), log);
  };
  failed(night('CANDIDATE, options changed', 3, { STUB_CHANGED: '1' }), "Ryan's real options changed during the job");
  failed(night('CANDIDATE, a result already there', 3, {}, out => put(path.join(out, 'done.txt'), 'PASS\r\n')), 'the candidate receipt could not be written');
  // build\export was replaced, but nothing recorded it: not PROMOTED, and the text says what happened.
  failed(night('PROMOTED, not recorded', 0, {}, () => fs.mkdirSync(state, { recursive: true })), 'build\\export was replaced, but overnight_export\\state.txt could not record it');
  fs.rmSync(state, { recursive: true });
  n = night('FAILED', 1);
  assert.equal(n.r.status, 1, n.said);
  assert(get(path.join(n.out, 'done.txt')).startsWith('FAILED') && get(path.join(n.out, 'status.txt')).includes('outcome FAILED ' + pin) && !fs.existsSync(state), n.said);
  n = night('SKIPPED', 9, { PC_TEST_NOW: noon });
  assert.equal(n.r.status, 0, n.said);
  assert.equal(n.calls, '', 'a skipped night claims, checks out and exports nothing: ' + n.calls);
  assert.equal(n.made.length, 1, 'one receipt folder: ' + n.made);
  assert.match(get(path.join(attempts, n.made[0], 'done.txt')), /^SKIPPED: outside the 1 to 5 AM/); assert(!fs.existsSync(state));
  console.log('PASS overnight export job bat: PROMOTED, CANDIDATE, FAILED and SKIPPED each end with one receipt, a held build never says a plain PASS, and only a recorded promotion says PROMOTED');
}
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'overnight-export-'));
const vt = path.join(tmp, 'vt'), source = path.join(tmp, 'source.git'), work = path.join(tmp, 'work');
const write = (file, text) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, text); };
const git = (args, cwd = tmp) => { const r = spawnSync('git', args, { cwd, encoding: 'utf8' }); assert.equal(r.status, 0, r.stderr); return r.stdout.trim(); };
const night = '2026-11-23T08:00:00Z';   // 2:00 AM Central
const base = { ...process.env, PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: vt, PC_TEST_SOURCE: source, PC_TEST_NOW: night, PC_TEST_PROCS: 'explorer', PC_TEST_FREE_GB: '200', POWERSHELL_TELEMETRY_OPTOUT: '1' };
function run(extra = {}, ...args) {
  const r = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(root, 'tools/pc/overnight_export.ps1'), ...args], { env: { ...base, ...extra }, encoding: 'utf8', timeout: 60000 });
  if (r.status === null) throw new Error(`${shell} stopped (${r.signal}): ${r.error || r.stderr || r.stdout}`);
  return { status: r.status, out: `${r.stdout}\n${r.stderr}`.replace(/\s+/g, ' ') };
}
const queued = () => fs.existsSync(path.join(vt, 'queue')) ? fs.readdirSync(path.join(vt, 'queue')).filter(f => /^OVERNIGHT_EXPORT_[0-9a-f]{12}\.bat$/.test(f)) : [];
const commit = (file, text) => { write(path.join(work, file), text); git(['add', '-A'], work); git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-qm', file], work); return git(['rev-parse', 'HEAD'], work); };
try {
  git(['init', '-q', '-b', 'main', work]);
  const c1 = commit('godot/project.godot', 'one\n');
  git(['clone', '-q', '--bare', work, source]);
  git(['init', '-q', '--bare', path.join(vt, 'repo-mirror.git')]);
  git(['--git-dir', path.join(vt, 'repo-mirror.git'), 'remote', 'add', '--mirror=fetch', 'origin', source]);
  write(path.join(vt, 'gpu_go.txt'), 'GPU cleared: test\n');
  fs.mkdirSync(path.join(vt, 'queue', 'running'), { recursive: true });

  assert.equal(run({ PC_TEST_NOW: '2026-11-23T18:00:00Z' }).status, 0);
  assert.equal(queued().length, 0, 'noon: nothing');
  write(path.join(vt, 'gpu_go.txt'), 'GPU not cleared: paused\n');
  assert(/gpu_go\.txt does not say GPU cleared/.test(run().out) && !queued().length, 'paused GPU: nothing');
  write(path.join(vt, 'gpu_go.txt'), 'GPU cleared\n');
  assert(/under the 75 GB job floor/.test(run({ PC_TEST_FREE_GB: '60' }).out) && !queued().length, 'low disk: nothing');
  write(path.join(vt, 'queue_b', 'running', 'X.bat'), 'rem\n');
  assert(/queue_b\\running has a job/.test(run().out) && !queued().length, 'a running job: nothing');
  fs.rmSync(path.join(vt, 'queue_b'), { recursive: true });
  write(path.join(vt, 'gpu_slot_1'), 'opus1234 9999\n');
  assert(/a GPU claim is live/.test(run().out) && !queued().length, 'a GPU claim: nothing');
  write(path.join(vt, 'gpu_slot_1'), '');
  assert(/Voidsworn is running/.test(run({ PC_TEST_PROCS: 'explorer,Voidsworn' }).out) && !queued().length, 'Ryan playing: nothing');

  let r = run();
  assert.equal(r.status, 0, r.out);
  assert.deepEqual(queued(), [`OVERNIGHT_EXPORT_${c1.slice(0, 12)}.bat`], 'all gates hold: one job for main: ' + r.out);
  const bat = fs.readFileSync(path.join(vt, 'queue', queued()[0]), 'utf8');
  assert(bat.includes('rem PC_GPU_QUEUE=staged\r\n') && bat.includes(`set "ON_PIN=${c1}"\r\n`) && /set "ON_DATE=\d{4}-\d\d-\d\dT[^"]+"\r\n/.test(bat) && bat.includes('pc\\jobs\\overnight_export_job.bat"'), bat);
  fs.rmSync(path.join(vt, 'queue', queued()[0]));
  assert.equal(run().status, 0); assert.equal(queued().length, 0, 'one try a night');

  // the next night: the job recorded c1; a change outside godot/ queues nothing, a game change queues the new main
  const state = path.join(vt, 'overnight_export', 'state.txt');
  write(state, `tried 20261123\r\nexported ${c1}\r\n`);
  commit('docs/notes.md', 'docs only\n'); git(['push', '-q', source, 'main'], work);
  r = run({ PC_TEST_NOW: '2026-11-24T08:00:00Z' });
  assert(/same game files as the last overnight export/.test(r.out) && !queued().length, 'docs-only change: nothing: ' + r.out);
  const c3 = commit('godot/main.gd', 'extends Node\n'); git(['push', '-q', source, 'main'], work);
  write(state, `exported ${c1}\r\n`);
  r = run({ PC_TEST_NOW: '2026-11-24T09:30:00Z' });
  assert.deepEqual(queued(), [`OVERNIGHT_EXPORT_${c3.slice(0, 12)}.bat`], 'a game change queues the new main: ' + r.out);
  assert(fs.readFileSync(state, 'utf8').includes(`exported ${c1}`) && fs.readFileSync(state, 'utf8').includes('tried 20261124'), 'the last export stays recorded until a job passes');
  // Artoo on PR 1733: the job rechecks when it starts and before promotion, leaving out its own queue entry
  fs.rmSync(path.join(vt, 'queue'), { recursive: true, force: true });
  write(path.join(vt, 'queue', 'running', `OVERNIGHT_EXPORT_${c3.slice(0, 12)}.bat`), 'rem\n');
  r = run({}, '-Check', 'start');
  assert(r.status === 0 && /gates hold at start/.test(r.out), 'its own queue entry does not count: ' + r.out);
  r = run({ PC_TEST_NOW: '2026-11-24T12:30:00Z' }, '-Check', 'start');
  assert(r.status === 3 && /skipped: outside the 1 to 5 AM Central window \(06:30\)/.test(r.out), 'a job that starts after its window is skipped: ' + r.out);
  write(path.join(vt, 'gpu_go.txt'), 'GPU not cleared: paused\n');
  r = run({}, '-Check', 'start');
  assert(r.status === 3 && /gpu_go/.test(r.out), 'the GPU switch turned off after queueing: ' + r.out);
  write(path.join(vt, 'gpu_go.txt'), 'GPU cleared\n');
  write(path.join(vt, 'queue', 'B.bat'), 'rem\n');
  r = run({}, '-Check', 'start');
  assert(r.status === 3 && /queue has a job/.test(r.out), 'another job arrived: ' + r.out);
  fs.rmSync(path.join(vt, 'queue', 'B.bat'));
  write(path.join(vt, 'gpu_slot_1'), 'opus1663night 1234\n');
  r = run({ PC_TEST_PROCS: 'explorer,Godot_v4.7.2' }, '-Check', 'promote');
  assert(r.status === 0, "at promotion the job's own Godot and GPU claim do not count: " + r.out);
  r = run({ PC_TEST_PROCS: 'explorer,Voidsworn' }, '-Check', 'promote');
  assert(r.status === 3 && /Voidsworn is running/.test(r.out), 'Ryan started the game: ' + r.out);
  r = run({ PC_TEST_NOW: '2026-11-24T11:10:00Z' }, '-Check', 'promote');
  assert(r.status === 3 && /outside the 1 to 5 AM/.test(r.out), 'an export that finishes after the window is not promoted: ' + r.out);
  assert.equal(queued().length, 0, 'a check queues nothing');
  console.log('PASS overnight export rechecks: at the job start and before promotion, its own entry left out, a late job skipped');
  console.log('PASS overnight export decider: night window, gpu_go, disk floor, queues, GPU claims and the game gate it; one try a night; only game file changes queue the job');
} finally { fs.rmSync(tmp, { recursive: true, force: true }); }
