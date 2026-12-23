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
assert(job.indexOf('set "ON_OUTCOME=PROMOTED"') > job.indexOf('if not "%ON_RC%"=="0" (call "%JW%" fail "g2_export'), 'only a passed export with a promotion is PROMOTED');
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
    for (const k of ['G2_NO_PROMOTE', 'G2_EXPORT_TO', 'G2_SEEDED_PROJECT', 'OJ_DEFER_RELAY', 'JW_STOP']) delete e[k];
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

    // CANDIDATE: the head's plain PASS is replaced, with the reason g2_export printed and every other byte unchanged
    const held = path.join(attempts, 'out_20261123_030000_1');
    put(path.join(held, 'status.txt'), Buffer.from('start caf\xe9\r\nPASS step\r\ndone PASS\r\nall done 3:00\r\n', 'latin1'));
    put(path.join(held, 'done.txt'), 'PASS\r\n');
    put(path.join(held, 'out_new', 'export_call.txt'), 'G2_HELD=the overnight gates no longer hold\r\nG2_CANDIDATE=C:\\x\r\n');
    r = ask({}, '-Candidate', held);
    const candidate = 'PASS CANDIDATE: the overnight gates no longer hold; build\\export was not replaced';
    assert.equal(r.status, 0, r.out);
    assert.equal(get(path.join(held, 'done.txt')), candidate + '\r\n');
    assert.equal(get(path.join(held, 'status.txt')), 'start caf\xe9\r\nPASS step\r\ndone ' + candidate + '\r\nall done 3:00\r\n');
    const lost = path.join(attempts, 'out_20261123_030000_2');
    put(path.join(lost, 'status.txt'), 'done FAILED: g2_export\r\n'); put(path.join(lost, 'done.txt'), 'FAILED: g2_export\r\n');
    r = ask({}, '-Candidate', lost);
    assert(r.status === 1 && get(path.join(lost, 'done.txt')) === 'FAILED: g2_export\r\n', 'a failed job keeps its own receipt: ' + r.out);
    console.log('PASS overnight export receipts: SKIPPED and CANDIDATE say why, stay inside the job folder and never replace another receipt');
    if (windows) jobBat({ box, vt, attempts, put, get, env, noon, pin });
  } finally { fs.rmSync(box, { recursive: true, force: true }); }
}

// The real job bat from its start gate to its receipt, with a stub job head and a stub g2_export in a scratch home.
function jobBat({ box, vt, attempts, put, get, env, noon, pin }) {
  const crlf = lines => lines.join('\r\n') + '\r\n';
  const pc = path.join(box, 'tools', 'pc'), jobs = path.join(pc, 'jobs'), calls = path.join(box, 'calls.txt');
  for (const f of fs.readdirSync(path.join(root, 'tools/pc'))) if (f.endsWith('.ps1')) put(path.join(pc, f), fs.readFileSync(path.join(root, 'tools/pc', f)));
  put(path.join(jobs, 'overnight_export_job.bat'), job.replace(/\n/g, '\r\n'));
  put(path.join(jobs, 'g2_export.bat'), crlf(['@echo off', '>> "%STUB_CALLS%" echo export "%~1" no_promote=[%G2_NO_PROMOTE%] to=[%G2_EXPORT_TO%] seeded=[%G2_SEEDED_PROJECT%]',
    'if "%STUB_EXPORT%"=="3" echo G2_HELD=Voidsworn is running', 'exit /b %STUB_EXPORT%']));
  put(path.join(box, 'jw.bat'), crlf(['@echo off', '>> "%OJ_ST%" echo %~1 %~2', 'if /i "%~1"=="fail" set "STUB_FAILED=1"', 'exit /b 0']));
  put(path.join(box, 'head.bat'), crlf(['@echo off', '>> "%STUB_CALLS%" echo %~1 defer=[%OJ_DEFER_RELAY%]', 'goto %~1',
    ':init', 'set "OJ_OUT=%STUB_OUT%"', 'set "OJ_ST=%STUB_OUT%\\status.txt"', 'set "OJ_REPO=%STUB_OUT%\\new"', 'set "JW=%STUB_JW%"', 'exit /b 0',
    ':checkout', ':ships', 'exit /b 0',
    ':tail', 'if defined STUB_FAILED (>> "%OJ_ST%" echo done FAILED: stub& > "%OJ_OUT%\\done.txt" echo FAILED: stub& exit /b 1)',
    '>> "%OJ_ST%" echo done PASS', '> "%OJ_OUT%\\done.txt" echo PASS', 'exit /b 0']));
  fs.mkdirSync(path.join(vt, 'build'), { recursive: true });
  const state = path.join(vt, 'overnight_export', 'state.txt');
  const night = (name, code, extra = {}) => {
    const out = path.join(attempts, 'out_20261123_04000' + code + '_5');
    fs.rmSync(calls, { force: true }); fs.rmSync(state, { force: true });
    put(path.join(out, 'new', 'tools', 'pc', 'jobs', 'g2_playtest_capture.bat'), '@echo off\r\nexit /b 0\r\n');
    const before = new Set(fs.readdirSync(attempts));
    const r = spawnSync('cmd.exe', ['/d', '/s', '/c', 'call "' + path.join(jobs, 'overnight_export_job.bat') + '"'], {
      windowsVerbatimArguments: true, windowsHide: true, encoding: 'utf8', timeout: 60000,
      env: { ...env({ USERPROFILE: path.join(box, 'home'), ON_DATE: '2026-11-22T20:00:00-06:00', OPUS_JOB_HEAD: path.join(box, 'head.bat'), OPUS_JOB_HEAD_PREMERGE: '1',
        STUB_CALLS: calls, STUB_OUT: out, STUB_JW: path.join(box, 'jw.bat'), STUB_EXPORT: String(code), ...extra }), G2_NO_PROMOTE: '1', G2_EXPORT_TO: 'C:\\other', G2_SEEDED_PROJECT: 'C:\\other' },
    });
    const made = fs.readdirSync(attempts).filter(n => !before.has(n));
    return { name, r, out, made, calls: fs.existsSync(calls) ? get(calls) : '', said: name + '\n' + r.stdout + '\n' + r.stderr };
  };
  let n = night('PROMOTED', 0);
  assert.equal(n.r.status, 0, n.said);
  assert.equal(get(path.join(n.out, 'done.txt')), 'PASS\r\n', n.said);
  assert(get(path.join(n.out, 'status.txt')).includes('outcome PROMOTED ' + pin), n.said);
  assert.match(get(state), new RegExp('^exported ' + pin + '\r$', 'm'), 'a promotion records its commit');
  assert(/^export ".*\\new\\godot" no_promote=\[\] to=\[\] seeded=\[\]\r$/m.test(n.calls), 'switches from another job never reach the export: ' + n.calls);
  assert(/^tail defer=\[\]\r$/m.test(n.calls), n.calls);
  n = night('CANDIDATE', 3);
  assert.equal(n.r.status, 0, n.said);
  assert.equal(get(path.join(n.out, 'done.txt')), 'PASS CANDIDATE: Voidsworn is running; build\\export was not replaced\r\n', n.said);
  const text = get(path.join(n.out, 'status.txt'));
  assert(text.includes('outcome CANDIDATE ' + pin) && /^done PASS CANDIDATE: /m.test(text) && !/^done PASS\r$/m.test(text), text);
  assert(!fs.existsSync(state), 'a held candidate records no export'); assert(/^tail defer=\[1\]\r$/m.test(n.calls), 'its relay waits for the receipt: ' + n.calls);
  n = night('FAILED', 1);
  assert.equal(n.r.status, 1, n.said);
  assert(get(path.join(n.out, 'done.txt')).startsWith('FAILED') && get(path.join(n.out, 'status.txt')).includes('outcome FAILED ' + pin) && !fs.existsSync(state), n.said);
  n = night('SKIPPED', 9, { PC_TEST_NOW: noon });
  assert.equal(n.r.status, 0, n.said);
  assert.equal(n.calls, '', 'a skipped night claims, checks out and exports nothing: ' + n.calls);
  assert.equal(n.made.length, 1, 'one receipt folder: ' + n.made);
  assert.match(get(path.join(attempts, n.made[0], 'done.txt')), /^SKIPPED: outside the 1 to 5 AM/); assert(!fs.existsSync(state));
  console.log('PASS overnight export job bat: PROMOTED, CANDIDATE, FAILED and SKIPPED each end with their own receipt, and only a promotion records the commit');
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
