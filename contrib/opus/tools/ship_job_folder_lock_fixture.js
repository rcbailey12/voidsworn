'use strict';
// Windows runs the real batch with a fake pin step. CI also exercises the real
// lock helper on Linux, with a small worker standing in for cmd and its reports.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { once } = require('node:events');
const { spawn, spawnSync } = require('node:child_process');
const { setTimeout: delay } = require('node:timers/promises');
const helper = require.resolve('../../../tools/pc/ship_recipe_lock');
const windows = process.platform === 'win32';
const lockName = '.ship-job-lock.json';

async function waitFor(test, diagnostic) {
  const deadline = Date.now() + (windows ? 60000 : 15000);
  while (!test()) {
    assert(Date.now() < deadline, diagnostic());
    await delay(25);
  }
}

async function worker(action) {
  const invoke = mode => spawnSync(process.execPath, [helper, mode], { stdio: 'inherit', timeout: 15000 }).status;
  if (invoke('acquire-job') !== 0) return 1;
  if (action === 'abandon') return 0;
  const { J, RES, FIXTURE_READY, FIXTURE_FINISH } = process.env;
  const out = path.dirname(RES);
  try {
    fs.copyFileSync(__filename, path.join(J, 'ship_job_running.bat'));
    if (fs.existsSync(out)) fs.renameSync(out, path.join(J, 'out_before_fixture'));
    fs.mkdirSync(out);
    if (invoke('acquire') !== 0) return 1;
    try {
      fs.writeFileSync(path.join(out, 'fixture.bin'), Buffer.from([0, 13, 10, 255]));
      fs.writeFileSync(FIXTURE_READY, 'ready');
      await waitFor(() => fs.existsSync(FIXTURE_FINISH), () => 'fixture finish signal missing');
      fs.appendFileSync(RES, 'done FAILED: fake pin step\r\nall done\r\n');
    } finally {
      assert.equal(invoke('release'), 0);
    }
    return 1;
  } finally {
    assert.equal(invoke('release-job'), 0);
  }
}

async function fixture() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ship-job-folder-lock-'));
  const home = path.join(root, 'Downloads', 'voidsworn_test');
  const shipJob = path.join(root, 'ship_job.bat');
  const jobs = [];
  const start = (attempt, job, ship, abandon = false) => {
    const J = path.join(home, job);
    const out = path.join(J, 'out');
    const ready = path.join(root, `${attempt}.ready`);
    const finish = path.join(root, `${attempt}.finish`);
    const env = { ...process.env, USERPROFILE: root, TEMP: root, TMP: root, TMPDIR: root,
      JOB_DIR: job, J, SHIP: ship, CODE: 'FIXTURE', BRANCH: 'fixture', PIN: '', PAINT_BASE: '', CODEX_SLOT_ATTEMPT: '',
      PC_PREPARED_TOOLS_VERSION: 'fixture', SHIP_PC_TOOLS: '',
      RECIPE: path.join(home, 'recipe', ship), RES: path.join(out, 'result.txt'), SHIP_LOCK_WAIT_SECONDS: '15',
      FIXTURE_READY: ready, FIXTURE_FINISH: finish };
    const [exe, args] = windows && !abandon ? ['cmd.exe', ['/d', '/c', 'call', shipJob]] :
      [process.execPath, [__filename, abandon ? 'abandon' : 'worker']];
    const child = spawn(exe, args, { cwd: root, env, windowsHide: true });
    const run = { child, ready, finish, J, out, output: '', done: once(child, 'close') };
    child.stdout.on('data', bytes => { run.output += bytes; });
    child.stderr.on('data', bytes => { run.output += bytes; });
    jobs.push(run);
    return run;
  };
  const snapshot = out => fs.readdirSync(out).sort().map(name => [name, fs.readFileSync(path.join(out, name))]);
  const diagnostic = run => {
    const report = path.join(run.out, 'result.txt');
    return run.output + (fs.existsSync(report) ? fs.readFileSync(report, 'utf8') : '');
  };
  const ready = run => waitFor(() => fs.existsSync(run.ready) || run.child.exitCode !== null, () => diagnostic(run))
    .then(() => assert(fs.existsSync(run.ready) && run.child.exitCode === null, diagnostic(run)));
  const finish = async run => {
    fs.writeFileSync(run.finish, 'finish');
    assert.equal((await run.done)[0], 1, run.output);
    assert.match(fs.readFileSync(path.join(run.out, 'result.txt'), 'utf8'), /done FAILED:[^\r\n]+\r?\nall done/);
    assert.equal(fs.readFileSync(path.join(run.J, lockName), 'utf8'), '', 'failed attempt releases the job folder');
  };
  try {
    if (windows) {
      const tools = path.join(home, 'tools_live', 'fixture', 'pc');
      fs.mkdirSync(path.join(tools, 'jobs'), { recursive: true });
      fs.writeFileSync(path.join(home, 'tools_live', 'current.txt'), 'fixture\r\n');
      fs.copyFileSync(path.join(__dirname, '../../../tools/pc/jobs/ship_job.bat'), shipJob);
      for (const file of ['ship_recipe_lock.js', 'gpu_slots.js', 'facts.json']) {
        fs.copyFileSync(path.join(path.dirname(helper), file), path.join(tools, file));
      }
      fs.writeFileSync(path.join(tools, 'tmo.bat'), '@echo off\r\nexit /b 125\r\n');
      fs.writeFileSync(path.join(tools, 'run_timeout.ps1'), 'throw "unexpected watchdog call"');
      fs.writeFileSync(path.join(tools, 'jobs', 'opus_job_head.ps1'), 'throw "unexpected GPU checkout"');
      fs.writeFileSync(path.join(tools, 'runner_common.ps1'), `
$ErrorActionPreference = 'Stop'
if ($args[0] -ne 'ship-slot-pins') { throw 'unexpected slot command' }
[IO.File]::WriteAllBytes((Join-Path $env:O 'fixture.bin'), [byte[]](0, 13, 10, 255))
[IO.File]::WriteAllText($env:FIXTURE_READY, 'ready')
$until = [DateTime]::UtcNow.AddSeconds(90)
while (-not [IO.File]::Exists($env:FIXTURE_FINISH)) {
  if ([DateTime]::UtcNow -ge $until) { throw 'fixture finish signal missing' }
  Start-Sleep -Milliseconds 25
}
exit 1
`);
      fs.writeFileSync(path.join(tools, 'scratch_done.ps1'), `
$owner = Get-Content -LiteralPath (Join-Path $env:J '${lockName}') -Raw | ConvertFrom-Json
if ($owner.pid -gt 0) { 'fixture cleanup still owns job folder' }
`);
    }
    const first = start('first', 'shared', 'chorus_C11');
    await ready(first);
    const before = snapshot(first.out);
    const beforeNames = fs.readdirSync(first.J).sort();
    const running = path.join(first.J, 'ship_job_running.bat');
    const runningBytes = fs.readFileSync(running);
    // A different hull still cannot reuse this JOB_DIR. Use alternate casing on Windows.
    const duplicate = start('duplicate', windows ? 'SHARED' : 'shared', 'chorus_C12');
    assert.equal((await duplicate.done)[0], 1, duplicate.output);
    assert.match(duplicate.output, /Ship job folder lock: .*is already running; held by shared \(PID \d+/);
    assert(!fs.existsSync(duplicate.ready));
    assert.deepEqual(fs.readdirSync(first.J).sort(), beforeNames, 'duplicate must not rotate or create out');
    assert.deepEqual(snapshot(first.out), before, 'duplicate must not change any out bytes, including result.txt');
    assert.deepEqual(fs.readFileSync(running), runningBytes);

    const other = start('other', 'separate', 'chorus_C12');
    await ready(other);
    assert.equal(first.child.exitCode, null, 'different JOB_DIR and hull reached work before the first left');
    await finish(other);
    await finish(first);
    if (windows) assert.match(fs.readFileSync(path.join(first.out, 'result.txt'), 'utf8'), /fixture cleanup still owns job folder/);

    const retry = start('retry', 'shared', 'chorus_C12');
    const abandoned = start('abandoned', 'stale', 'chorus_C11', true);
    assert.equal((await abandoned.done)[0], 0, abandoned.output);
    const recovered = start('recovered', 'stale', 'chorus_C11');
    await Promise.all([ready(retry), ready(recovered)]);
    assert.doesNotMatch(retry.output, /reclaimed/);
    assert.match(recovered.output, /reclaimed stale lock from dead holder stale \(PID \d+/);
    await Promise.all([finish(retry), finish(recovered)]);
    console.log(`PASS ship job folder locks (${windows ? 'Windows batch' : 'Linux helper'}): duplicate leaves out intact, distinct jobs run together, retry and dead owner recovery`);
  } finally {
    for (const run of jobs) fs.writeFileSync(run.finish, 'finish');
    for (const run of jobs) await run.done;
    fs.rmSync(root, { recursive: true, force: true, maxRetries: 3 });
  }
}

if (process.argv[2]) worker(process.argv[2]).then(code => { process.exitCode = code; }).catch(fail);
else fixture().catch(fail);

function fail(e) { console.error(e); process.exitCode = 1; }
