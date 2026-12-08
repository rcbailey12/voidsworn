'use strict';
// The same fixtures run against the working tree or --base HEAD. No live queue, GitHub or GPU.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, spawn, spawnSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const { fixtureEnv } = require('./gpu_test_fixture');
const repo = path.resolve(__dirname, '../../..');
const base = process.argv[2] === '--base' && process.argv[3];
const source = name => (base
  ? execFileSync('git', ['show', base + ':tools/pc/' + name], { cwd: repo, encoding: 'utf8' })
  : fs.readFileSync(path.join(repo, 'tools/pc', name), 'utf8')).replace(/\r\n/g, '\n');
if (process.platform !== 'win32') {
  console.log('PASS Windows-only issue 2178 fixtures not run on this host');
  process.exit(0);
}
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'runner 2178 '));
const env = { ...process.env };
for (const name of Object.keys(env)) {
  if (/token|api_?key|password|secret|^PC_TEST_|^TMO_|^PC_GPU_|^PC_RUNNER_|^PC_PREPARED_TOOLS_VERSION$|^PC_QUEUE_TOOLS_PREPARED$/i.test(name)) delete env[name];
}
const cmd = process.env.ComSpec;
const dirs = name => {
  const dir = path.join(root, name);
  fs.mkdirSync(dir, { recursive: true });
  return dir;
};
const write = (file, text) => fs.writeFileSync(file, text);
const bat = (file, text) => write(file, text.replace(/\r?\n/g, '\r\n'));
const copy = (dir, name, text = source(name)) => {
  const dest = path.join(dir, name);
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  (name.endsWith('.bat') ? bat : write)(dest, text);
  return dest;
};
const read = file => fs.readFileSync(file, 'utf8').trim();
const run = (exe, args, options = {}) => spawnSync(exe, args, {
  cwd: root, env, encoding: 'utf8', windowsHide: true, timeout: 30000, ...options
});
const cmdArgs = file => ['/d', '/s', '/c', '""' + file + '""'];
const cmdRun = (file, options) => run(cmd, cmdArgs(file), { windowsVerbatimArguments: true, ...options });
const ps = (file, args, extraEnv) => run('powershell.exe',
  ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', file, ...args], { env: { ...env, ...extraEnv } });
const detail = r => r.stdout + r.stderr + (r.error || '');
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
const until = async (condition, message, ms = 12000) => {
  const end = Date.now() + ms;
  while (!condition()) {
    if (Date.now() >= end) throw Error(message);
    await delay(50);
  }
};
const children = [];
function start(file, cwd, extraEnv) {
  const child = spawn(cmd, cmdArgs(file), { cwd, env: { ...env, ...extraEnv }, windowsHide: true, windowsVerbatimArguments: true, stdio: ['ignore', 'pipe', 'ignore'] });
  const probe = { child, output: '', stopped: false };
  child.stdout.on('data', chunk => { probe.output += chunk; });
  probe.closed = new Promise(resolve => child.once('close', () => { probe.stopped = true; resolve(); }));
  children.push(probe);
  return probe;
}
async function stop({ child, closed }, tree = false) {
  if (child.exitCode === null && child.signalCode === null && !child.killed) {
    if (tree) run('taskkill.exe', ['/PID', String(child.pid), '/T', '/F']);
    else child.kill();
  }
  await closed;
}
function gpuFixtureEnv(dir) {
  const pathKey = Object.keys(env).find(key => /^path$/i.test(key)) || 'Path';
  return { ...fixtureEnv(dir), [pathKey]: path.dirname(process.execPath) + ';' + (env[pathKey] || '') };
}
async function withWatchers(name, laneB, fixture) {
  const profile = dirs(name);
  const dir = dirs(path.join(name, 'Downloads', 'voidsworn_test'));
  const queue = path.join(dir, laneB ? 'queue_b' : 'queue');
  fs.mkdirSync(queue);
  write(path.join(dir, 'gpu_go.txt'), 'GPU cleared\r\n');
  copy(path.join(dir, laneB ? 'build_b' : 'build', 'tools', 'pc'), 'tmo.bat', '@exit /b 0\n');
  const watcher = copy(dir, laneB ? 'watcher_b.bat' : 'watcher.bat');
  copy(dir, 'runner_common.ps1');
  if (laneB && !base) {
    const rootQueue = path.join(dir, 'queue');
    for (const name of ['running', 'done', 'failed', 'logs']) fs.mkdirSync(path.join(rootQueue, name), { recursive: true });
    const owner = run('powershell.exe', ['-NoProfile', '-Command', `(Get-Process -Id ${process.pid}).StartTime.ToFileTimeUtc()`]);
    assert.equal(owner.status, 0, detail(owner));
    write(path.join(rootQueue, 'watcher.owner.json'), JSON.stringify({ pid: process.pid, start: owner.stdout.trim() }));
  }
  if (!laneB) {
    for (const file of ['facts.json', 'jobs/opus_job_head.ps1']) copy(dir, file);
    for (const file of ['gpu_queue.js', 'gpu_slots.js', 'facts.json']) copy(path.join(dir, 'build', 'tools', 'pc'), file);
  }
  const offset = children.length;
  try {
    await fixture(dir, queue, extra => start(watcher, dir, {
      ...gpuFixtureEnv(dir), USERPROFILE: profile, APPDATA: path.join(profile, 'AppData'),
      PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: dir, PC_TEST_REALU: path.join(profile, 'game-user'), ...extra
    }));
  }
  finally { await Promise.all(children.slice(offset).map(stop)); }
}

const failures = [];
async function test(name, fixture) {
  if (process.argv.includes('--reload-only') && !name.startsWith('2812 both watchers reload')) return;
  if (process.argv.includes('--r466') && !name.startsWith('R466 ')) return;
  if (process.argv.includes('--gpu-queue') && !name.startsWith('2812 ')) return;
  if (process.argv.includes('--issue-2874') && !name.endsWith('(2874)') && !name.startsWith('F3 ')) return;
  if (process.argv.includes('--issue-3297') && !/\(3297\)$|^R466 main watcher|^2812 (?:a lane B watcher|replacement watcher handles staged)/.test(name)) return;
  if (process.argv.includes('--issue-2791') && !/^(F3|R466|2791) /.test(name)) return;
  if (process.argv.includes('--issue-2777') && !name.startsWith('F7 ')) return;
  try { await fixture(); console.log('PASS ' + name); }
  catch (e) { failures.push(name); console.error('FAIL ' + name + ' - ' + e.message); }
}
async function main() {
  if (!base) await test('2812 stale inherited handle is bypassed and the live replacement is exclusive (3297)', async () => {
    await withWatchers('stale lock fixture 3297', false, async (dir, queue, launch) => {
      write(path.join(dir, 'gpu_go.txt'), 'GPU not cleared: paused by the Board\r\n');
      const done = path.join(dir, 'legacy-ready.txt');
      const staleBat = path.join(dir, 'inherited-lock.bat');
      bat(staleBat, '@echo off\n(call :hold) 9>"queue\\watcher.lock"\nexit /b\n:hold\n' +
        'echo ready>legacy-ready.txt\npowershell -NoProfile -Command "Start-Sleep -Seconds 40"\n');
      const legacy = start(staleBat, dir, gpuFixtureEnv(dir));
      try {
        await until(() => fs.existsSync(done), 'legacy stand-in never held its lock', 15000);
        const first = launch();
        await until(() => first.output.includes('Watching') || first.stopped, 'new watcher failed to enter', 15000);
        assert.match(first.output, /Watching/, first.output);
        assert.match(read(path.join(queue, 'logs', 'watcher.log')), /took over stale watcher lock/);
        const contender = launch();
        await until(() => contender.stopped, 'second watcher did not refuse the live lock', 15000);
        assert.match(contender.output, /could not lock/);
        assert.doesNotMatch(contender.output, /Watching/);
        assert(!legacy.stopped, 'takeover did not stop the legacy holder');
      } finally { await stop(legacy, true); }
    });
  });
  for (const nextMode of ['staged', 'unmarked', 'solo', 'at cap']) {
    if (base && nextMode !== 'staged') continue;
    const runRestartFixture = () => withWatchers('GPU watcher restart ' + nextMode, false, async (dir, queue, launch) => {
      const pc = path.join(dir, 'build', 'tools', 'pc');
      for (const file of ['gpu_queue.js', 'gpu_slots.js', 'facts.json']) copy(pc, file);
      const legacy = !base && nextMode === 'staged';
      const logClosed = path.join(dir, 'legacy.log-closed'), fileVerdict = path.join(dir, 'legacy.file-verdict');
      if (legacy) {
        // Reproduce the deployed record shape and hold the exact gap before queue-finish.
        const beforeFinish = '    const receipt = slots.requeueReceipt(';
        const sourceWorker = source('gpu_queue.js');
        assert(sourceWorker.includes(beforeFinish), 'legacy fixture must pause after the log closes');
        const worker = sourceWorker
          .replace(", 'gpu-warm', String(process.pid), holder.token", ", 'gpu-warm'")
          .replace(beforeFinish, `    if (name === 'restart-proof.bat') {
      fs.writeFileSync(${JSON.stringify(logClosed)}, '');
      const end = Date.now() + 45000;
      while (!fs.existsSync(${JSON.stringify(fileVerdict)}) && Date.now() < end) {
        await new Promise(resolve => setTimeout(resolve, 50));
      }
    }
${beforeFinish}`);
        copy(pc, 'gpu_queue.js', worker);
      }
      if (nextMode === 'at cap') {
        const factsFile = path.join(dir, 'facts.json');
        const facts = JSON.parse(read(factsFile));
        facts.gpu.warmSlots = facts.gpu.warmSlots.slice(0, 1);
        write(factsFile, JSON.stringify(facts));
      }
      write(path.join(dir, 'gpu_go.txt'), 'GPU cleared\r\n');
      const ready = path.join(dir, 'job.ready'), release = path.join(dir, 'job.release');
      const name = 'restart-proof.bat';
      const ran = path.join(dir, 'survivor.ran');
      bat(path.join(queue, name), '@echo off\nrem PC_GPU_QUEUE=staged\nset "OJ_SLOTS=0"\n' +
        `>> "${ran}" echo once\n` +
        `> "${ready}" echo started\n` +
        `powershell -NoProfile -Command "$end=(Get-Date).AddSeconds(120); while (!(Test-Path -LiteralPath '${release}') -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }; if (!(Test-Path -LiteralPath '${release}')) { exit 1 }"\n` +
        'exit /b %ERRORLEVEL%\n');
      const startWatcher = () => launch();
      const original = startWatcher();
      const log = path.join(queue, 'logs', name + '.log');
      const next = 'after-restart.bat';
      const nextPending = path.join(queue, next);
      const nextDone = path.join(queue, 'done', next);
      const survivor = path.join(queue, 'running', name);
      try {
        await until(() => fs.existsSync(ready) && original.output.includes('queue: ' + name + ' started'),
          'dummy GPU batch was not dispatched: ' + original.output, 30000);
        const contender = startWatcher();
        await until(() => contender.stopped, 'a second watcher did not exit while the first owned the lock');
        assert.match(contender.output, /could not lock queue\\watcher\.lock/);
        // Stop only the watcher. Killing the tree would mask the handle leak.
        await stop(original);
        const marker = nextMode === 'unmarked' ? '' :
          'rem PC_GPU_QUEUE=' + (nextMode === 'solo' ? 'solo' : 'staged') + '\n';
        bat(nextPending, '@echo off\n' + marker + (nextMode === 'at cap' ? '' : 'set "OJ_SLOTS=0"\n') + 'exit /b 0\n');
        const restartDeadline = Date.now() + 60000;
        const replacement = startWatcher();
        await until(() => replacement.stopped || replacement.output.includes('Watching '),
          'replacement watcher did not take the lock within 30 seconds', 30000);
        assert.match(replacement.output, /Watching .* for run\.request/, replacement.output);
        await until(() => replacement.output.includes('queue recovery kept ' + name),
          'replacement watcher did not recognize the still-running batch');
        assert(fs.existsSync(survivor));
        assert.doesNotMatch(read(log), /finished, exit|interrupted:/);
        if (nextMode !== 'unmarked') {
          await until(() => fs.existsSync(nextDone), 'second staged batch did not dispatch within 60 seconds of restart',
            restartDeadline - Date.now());
          assert(fs.existsSync(survivor), 'second staged batch ran only after the survivor ended');
          if (legacy) {
            const record = path.join(queue, 'logs', name + '.status.json');
            assert.deepEqual(JSON.parse(read(record)), { status: 'running', attempt: 1, failure_kind: '', exit: null });
            write(release, '');
            await until(() => fs.existsSync(logClosed), 'legacy worker did not close its log');
            const priorPolls = replacement.output.split('queue recovery kept ' + name).length;
            await until(() => replacement.output.split('queue recovery kept ' + name).length > priorPolls,
              'replacement watcher did not leave the unlocked legacy job alone');
            assert(fs.existsSync(survivor));
            assert(!fs.existsSync(path.join(queue, name)), 'legacy job was requeued');
            const hold = 'legacy GPU hold ' + name + ': no worker identity';
            assert(read(path.join(queue, 'logs', 'queue_recovery.log')).includes(hold));
            const doctor = copy(dir, 'pc_doctor.ps1');
            const report = ps(doctor, ['-Root', dir, '-SampleSeconds', '1']);
            assert.equal(report.status, 0, detail(report));
            assert(report.stdout.includes(hold), detail(report));
          }
        } else {
          const admission = path.join(queue, 'logs', 'gpu_admission.log');
          await until(() => fs.existsSync(admission) && read(admission).includes('GPU hold ' + next + ': missing rem PC_GPU_QUEUE mode mark'),
            'replacement watcher must explain the refused batch');
          assert(fs.existsSync(nextPending) && fs.existsSync(survivor));
        }
      } finally {
        write(release, '');
        if (legacy) write(fileVerdict, '');
      }
      await until(() => {
        if (!fs.existsSync(path.join(queue, 'done', name))) return false;
        try { return read(log).includes('finished, exit 0;'); }
        catch (e) { if (['EBUSY', 'EPERM'].includes(e.code)) return false; throw e; }
      }, 'dummy GPU batch did not file a normal verdict after restart');
      assert.equal(read(ran), 'once');
      assert.equal((read(log).match(/finished, exit 0;/g) || []).length, 1);
      assert.doesNotMatch(read(log), /requeued|interrupted:/);
      assert(!fs.existsSync(path.join(queue, name)));
      assert.deepEqual(JSON.parse(read(path.join(queue, 'logs', name + '.status.json'))),
        { status: 'done', attempt: 1, failure_kind: '', exit: 0, target: 'moved' });
      if (nextMode === 'unmarked') assert(fs.existsSync(nextPending) && !fs.existsSync(nextDone));
    });
    await test('2812 replacement watcher handles ' + nextMode + ' work beside a GPU survivor (2874)', runRestartFixture);
  }
  if (!base) await test('2812 replacement watcher recovers a pre-boot legacy claim exactly once (2874)', async () => {
    await withWatchers('legacy claim before boot', false, async (dir, queue, launch) => {
      for (const subdir of ['running', 'logs', 'failed', 'done']) fs.mkdirSync(path.join(queue, subdir));
      const common = 'runner_common.ps1';
      const boot = new Date(Date.now() - 3600000);
      // Simulate the Windows boot clock only in this isolated helper.
      copy(dir, common, source(common).replace('function Get-QueueBootUtc {',
        `function Get-QueueBootUtc { return [DateTimeOffset]::Parse('${boot.toISOString()}').UtcDateTime\n`));
      const pc = path.join(dir, 'build', 'tools', 'pc');
      for (const file of ['gpu_queue.js', 'gpu_slots.js', 'facts.json']) copy(pc, file);
      const name = 'dead-before-boot.bat';
      const running = path.join(queue, 'running', name);
      const log = path.join(queue, 'logs', name + '.log');
      const record = path.join(queue, 'logs', name + '.status.json');
      const serial = 'serial-after-recovery.bat';
      const ran = path.join(dir, 'retry.ran');
      bat(running, '@echo off\nrem PC_GPU_QUEUE=staged\nset "OJ_SLOTS=0"\n' +
        `>> "${ran}" echo once\nexit /b 0\n`);
      write(log, 'batch processes exited before reboot\r\n');
      write(record, JSON.stringify({ status: 'running', attempt: 1, failure_kind: '', exit: null }));
      const beforeBoot = new Date(+boot - 3600000);
      for (const file of [record, log]) fs.utimesSync(file, beforeBoot, beforeBoot);
      const watcher = launch();
      await until(() => watcher.output.includes('legacy GPU claim predates Windows boot'),
        'the watcher did not recover the pre-boot claim', 15000);
      await until(() => fs.existsSync(path.join(queue, 'done', name)),
        'the pre-boot claim did not retry and finish', 30000);
      bat(path.join(queue, serial), '@echo off\nrem PC_GPU_QUEUE=staged\nset "OJ_SLOTS=0"\nexit /b 0\n');
      await until(() => fs.existsSync(path.join(queue, 'done', serial)),
        'the pre-boot claim still held serial work', 30000);
      assert.equal(read(ran), 'once');
      assert.equal((read(log).match(/requeued after reboot_orphan/g) || []).length, 1);
      assert.equal((read(log).match(/finished, exit 0;/g) || []).length, 1);
      assert.deepEqual(JSON.parse(read(record)),
        { status: 'done', attempt: 2, failure_kind: '', exit: 0, target: 'moved' });
      assert(!fs.existsSync(running));
      assert(!fs.existsSync(path.join(queue, name)));
    });
  });
  if (!base) await test('2812 a lane B watcher takes over a stale B lock and exits when the root lock is gone (3297)', async () => {
    // Dec 3 21:08: watcher_b inherited queue\\watcher.lock from a plain start and kept it after the root watcher closed.
    await withWatchers('sibling keeps no root lock', false, async (dir, queue, launch) => {
      for (const subdir of ['running', 'logs', 'failed', 'done']) fs.mkdirSync(path.join(queue, subdir));
      const pc = path.join(dir, 'build', 'tools', 'pc');
      for (const file of ['gpu_queue.js', 'gpu_slots.js', 'facts.json']) copy(pc, file);
      copy(path.join(dir, 'build_b', 'tools', 'pc'), 'tmo.bat', '@exit /b 0\n');
      copy(dir, 'watcher_b.bat');
      const b = path.join(dir, 'queue_b');
      fs.mkdirSync(b);
      write(path.join(b, 'watcher.owner.json'), JSON.stringify({ pid: 2147483646, start: '5' }));
      const bLog = path.join(b, 'logs', 'watcher.log');
      const siblingFile = path.join(dir, 'watcher_b.bat').toLowerCase();
      const siblings = () => {
        const r = run('powershell.exe', ['-NoProfile', '-Command',
          "Get-CimInstance Win32_Process -Filter \"Name='cmd.exe'\" | ForEach-Object { [string]$_.ProcessId + ' ' + $_.CommandLine }"]);
        return r.stdout.split(/\r?\n/).filter(line => line.toLowerCase().includes(siblingFile)).map(line => line.split(' ')[0]);
      };
      try {
        const first = launch();
        await until(() => first.output.includes('Watching') && fs.existsSync(bLog) &&
          read(bLog).includes('took over stale watcher lock') && siblings().length === 1,
        'lane B did not take over the stale lock', 30000);
        await stop(first);
        await until(() => read(bLog).includes('the root watcher lock is gone') && siblings().length === 0,
          'lane B did not retire on its next idle tick', 15000);
        const second = launch();
        await until(() => second.output.includes('Watching') || second.stopped,
          'the replacement root watcher did not start', 30000);
        assert(!second.output.includes('could not lock'), 'lane B still holds queue\\watcher.lock: ' + second.output);
        const job = 'after-sibling.bat';
        bat(path.join(queue, job), '@echo off\nrem PC_GPU_QUEUE=staged\nset "OJ_SLOTS=0"\nexit /b 0\n');
        await until(() => fs.existsSync(path.join(queue, 'done', job)),
          'the replacement root watcher did not dispatch a job', 30000);
      } finally {
        for (const pid of siblings()) run('taskkill.exe', ['/PID', pid, '/T', '/F']);
      }
    });
  });
  if (!base) await test('2812 both watchers reload installed code at idle and honor stop.request (3297)', async () => {
    await withWatchers('reload watcher 3297', false, async (dir, queue, launch) => {
      const live = path.join(dir, 'tools_live');
      copy(dir, 'watcher_b.bat');
      for (const version of ['aaaaaaaaaaaa', 'bbbbbbbbbbbb']) {
        const pc = path.join(live, version, 'pc');
        for (const name of ['watcher.bat', 'watcher_b.bat']) {
          copy(pc, name, source(name).replace(':watch_cycle\nsetlocal',
            `:watch_cycle\nsetlocal\n>> "%WATCH_ROOT%\\${name}.versions" echo ${version}`));
        }
      }
      const pointer = path.join(live, 'current.txt');
      write(pointer, 'aaaaaaaaaaaa\r\n');
      const first = launch();
      const saw = (name, version) => {
        const log = path.join(dir, name + '.versions');
        return fs.existsSync(log) && read(log).includes(version);
      };
      try {
        await until(() => saw('watcher.bat', 'aaaaaaaaaaaa') && saw('watcher_b.bat', 'aaaaaaaaaaaa'), 'first installed copy did not run', 30000);
      } catch (error) {
        throw Error(`${error.message}; root installed=${saw('watcher.bat', 'aaaaaaaaaaaa')}, ` +
          `B installed=${saw('watcher_b.bat', 'aaaaaaaaaaaa')}, root output=${first.output}`);
      }
      const rootOwner = read(path.join(queue, 'watcher.owner.json'));
      write(pointer + '.new', 'bbbbbbbbbbbb\r\n');
      fs.renameSync(pointer + '.new', pointer);
      await until(() => saw('watcher.bat', 'bbbbbbbbbbbb') && saw('watcher_b.bat', 'bbbbbbbbbbbb'), 'watchers missed new tools', 30000);
      assert.equal(read(path.join(queue, 'watcher.owner.json')), rootOwner, 'reload keeps exclusive root ownership');
      write(path.join(dir, 'stop.request'), 'fixture stop\r\n');
      await until(() => first.stopped && !JSON.parse(read(path.join(dir, 'queue_b', 'watcher.owner.json')).replace(/^\uFEFF/, '')).pid,
        'stop.request did not release both watcher locks', 15000);
      assert(!JSON.parse(read(path.join(queue, 'watcher.owner.json')).replace(/^\uFEFF/, '')).pid);
    });
  });
  if (!base) await test('2812 tools switch mid-run without a gap or a mixed head bundle (2874)', async () => {
    await withWatchers('dispatch tool pin', false, async (dir, queue, launch) => {
      const live = path.join(dir, 'tools_live');
      const pointer = path.join(live, 'current.txt');
      const requested = path.join(dir, 'install-next');
      const release = path.join(dir, 'release-first');
      const ready = path.join(dir, 'first-ready');
      const secondReady = path.join(dir, 'second-ready');
      const old = '111111111111', next = '222222222222';
      const heads = {};
      for (const version of [old, next]) {
        const pc = path.join(live, version, 'pc');
        const hashed = ['tmo.bat', 'run_timeout.ps1', 'jobs/opus_job_head.bat', 'jobs/opus_job_head.ps1'];
        for (const file of [...hashed, 'runner_common.ps1', 'gpu_slots.js', 'facts.json', 'job_wrap.bat']) copy(pc, file);
        const head = 'jobs/opus_job_head.bat';
        heads[version] = copy(pc, head, source(head).replace('\n:oj_checkout\n', `\n:oj_checkout\necho checkout-head=${version}\n`));
        copy(pc, 'gpu_queue.js', source('gpu_queue.js').replace("'use strict';", "'use strict';\n" +
          `if (process.argv[2] === 'scan') require('fs').appendFileSync(${JSON.stringify(path.join(dir, 'dispatches'))}, '${version}\\n');`));
        write(path.join(live, version, 'hashes.txt'), hashed.map(file => {
          const hash = createHash('sha256').update(fs.readFileSync(path.join(pc, file))).digest('hex');
          return `${hash}  ${file.replaceAll('/', '\\')}`;
        }).join('\n'));
      }
      copy(dir, 'lane_tools_refresh.ps1', `
param($Build,[switch]$WithToolsLive,$PreparedToolsFile)
$busy = @(Get-ChildItem -LiteralPath 'queue/running' -Filter '*.bat').Count
if ($busy -and $Build -ne 'tools_live') { exit 2 }
if (-not $busy -and ($Build -ne 'build' -or -not $WithToolsLive)) { exit 2 }
if (Test-Path -LiteralPath '${requested}') {
  $temp = '${pointer}.tmp'
  [IO.File]::WriteAllText($temp, "${next}" + [Environment]::NewLine)
  [IO.File]::Replace($temp, '${pointer}', [NullString]::Value)
}
[IO.File]::WriteAllText($PreparedToolsFile, [IO.File]::ReadAllText('${pointer}'))
`);
      write(pointer, old + '\r\n');
      write(path.join(dir, 'gpu_go.txt'), 'GPU cleared\r\n');
      const job = label => `call "${heads[next]}" init ${label} ${label} ""\n` +
        'if errorlevel 1 exit /b %ERRORLEVEL%\necho pin=%OJ_TLV% tool="%JW_TOOLS%" head="%OJ_PS%"\n' +
        `set "JW_STOP=1"\ncall "${heads[next]}" checkout unused unused\nif not errorlevel 1 exit /b 5\nexit /b 0\n`;
      const staged = '@echo off\nrem PC_GPU_QUEUE=staged\nset "OJ_SLOTS=0"\n';
      bat(path.join(queue, 'first.bat'), staged +
        `> "${ready}" echo started\npowershell -NoProfile -Command "$end=(Get-Date).AddSeconds(65); while (!(Test-Path -LiteralPath '${release}') -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }"\n` + job('first'));
      const watcher = launch({ PC_GPU_WAIT_SECONDS: '10' });
      try {
        await until(() => fs.existsSync(ready), 'first GPU batch did not start', 45000);
        write(requested, '');
        bat(path.join(queue, 'second.bat'), staged + `> "${secondReady}" echo started\n` + job('second'));
        await until(() => fs.existsSync(secondReady),
          'new tools job did not dispatch while the first was held', 50000);
        assert(fs.existsSync(path.join(queue, 'running', 'first.bat')));
        assert.equal(read(pointer), next);
        assert.deepEqual(read(path.join(dir, 'dispatches')).split('\n'), [old, next]);
      } finally { write(release, ''); }
      await until(() => ['first', 'second'].every(name => fs.existsSync(path.join(queue, 'done', name + '.bat'))),
        'both pinned jobs did not finish after the switch', 75000);
      for (const [name, version] of [['first', old], ['second', next]]) {
        const log = read(path.join(queue, 'logs', name + '.bat.log'));
        const pc = path.join(live, version, 'pc');
        assert(log.includes('tools_live=' + version), log);
        assert(log.includes('checkout-head=' + version), log);
        assert(log.includes(`pin=${version} tool="${pc}" head="${path.join(pc, 'jobs', 'opus_job_head.ps1')}"`), log);
      }
      await stop(watcher, true);
    });
  });
  if (!base) await test('2812 pilot capture reports a held bench or a silent no-op (2874)', async () => {
    const profile = dirs('pilot capture');
    const dir = dirs('pilot capture/Downloads/voidsworn_test');
    const pc = path.join(dir, 'tools_live', '111111111111', 'pc');
    const bench = copy(pc, 'jobs/look_bench.bat');
    write(path.join(dir, 'tools_live', 'current.txt'), '111111111111\r\n');
    const pilot = path.join(repo, 'contrib/opus/pc/2533/capture_pilots.bat');
    const rows = { CAPTURE_ROWS: path.join(repo, 'contrib/opus/pc/2827/capture_rows.json'), CAPTURE_ISSUE: '2827' };
    const entry = path.join(dir, 'pilot.bat');
    bat(entry, `@call "${pilot}" ${'a'.repeat(40)}\n@exit /b %ERRORLEVEL%\n`);
    const home = dirs('held bench');
    const status = path.join(home, 'status.txt');
    write(status, 'active capture status\r\n');
    write(path.join(home, 'done.txt'), 'PASS\r\n');
    const ready = path.join(dir, 'held'), release = path.join(dir, 'release');
    const holder = path.join(dir, 'holder.bat');
    bat(holder, `@echo off\ncall :held 8>"${path.join(home, '.voidsworn-run-active')}"\nexit /b\n:held\n> "${ready}" echo held\n` +
      `powershell -NoProfile -Command "$end=(Get-Date).AddSeconds(30); while (!(Test-Path -LiteralPath '${release}') -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }"\n`);
    const lock = start(holder, dir, {});
    try {
      await until(() => fs.existsSync(ready), 'bench lock not held');
      const held = cmdRun(entry, { env: { ...env, ...rows, USERPROFILE: profile, LB_HOME: home } });
      assert.equal(held.status, 2, detail(held));
      assert.match(held.stdout, /FAILED: could not lock LB_HOME/);
      assert.equal(read(status), 'active capture status');
    } finally { write(release, ''); await lock.closed; }
    bat(bench, '@echo off\necho home="%LB_HOME%"\nexit /b 0\n');
    const noop = cmdRun(entry, { env: { ...env, ...rows, USERPROFILE: profile, LB_HOME: home } });
    assert.equal(noop.status, 2, detail(noop));
    assert.match(noop.stdout, /did not complete this capture/);
    const defaultHomes = [1, 2].map(() => {
      const result = cmdRun(entry, { env: { ...env, ...rows, USERPROFILE: profile, LB_HOME: '' } });
      assert.equal(result.status, 2, detail(result));
      return /home="([^"]+)"/.exec(result.stdout)?.[1];
    });
    for (const defaultHome of defaultHomes) assert.match(defaultHome, /look_bench_2827_aaaaaaaa_[a-f0-9]{32}$/);
    assert.notEqual(...defaultHomes);
    const wrong = cmdRun(entry, { env: { ...env, ...rows, CAPTURE_ISSUE: '2533', USERPROFILE: profile, LB_HOME: home } });
    assert.equal(wrong.status, 2, detail(wrong));
    assert.match(wrong.stdout, /does not belong to issue 2533/);
    // The real issue 2533 rows say "Refs #2533 run 9." and must pass the issue check.
    const pilotRows = path.join(dir, 'rows_2533.json');
    write(pilotRows, '{"about": "Refs #2533 run 9. Glasswright breakup rows.", "rows": []}\n');
    const right = cmdRun(entry, { env: { ...env, CAPTURE_ROWS: pilotRows, CAPTURE_ISSUE: '2533', USERPROFILE: profile, LB_HOME: home } });
    assert.doesNotMatch(right.stdout, /does not belong/, detail(right));
    const prefix = cmdRun(entry, { env: { ...env, CAPTURE_ROWS: pilotRows, CAPTURE_ISSUE: '253', USERPROFILE: profile, LB_HOME: home } });
    assert.match(prefix.stdout, /does not belong to issue 253/);
    const unnamed = cmdRun(entry, { env: { ...env, USERPROFILE: profile, LB_HOME: home, CAPTURE_ROWS: '', CAPTURE_ISSUE: '' } });
    assert.equal(unnamed.status, 2, detail(unnamed));
    assert.match(unnamed.stdout, /Usage: set CAPTURE_ROWS/);
    bat(bench, '@echo off\n> "%LB_HOME%\\status.txt" echo look bench PASS %LB_RESULT_ID%\nexit /b 0\n');
    const passed = cmdRun(entry, { env: { ...env, ...rows, USERPROFILE: profile, LB_HOME: home } });
    assert.equal(passed.status, 0, detail(passed));
  });
  if (!base) await test('2812 clearance lost during the final claim leaves the same retry pending', async () => {
    await withWatchers('GPU claim pause', false, async (dir, queue) => {
      copy(dir, 'facts.json');
      const { Slots } = require(copy(dir, 'gpu_slots.js'));
      const { runNext, launchBatch } = require(copy(dir, 'gpu_queue.js'));
      for (const folder of ['running', 'done', 'failed', 'logs']) fs.mkdirSync(path.join(queue, folder));
      const name = 'last-retry.bat', pending = path.join(queue, name);
      const flag = path.join(dir, 'gpu_go.txt'), proof = path.join(dir, 'ran.txt');
      const record = path.join(queue, 'logs', name + '.status.json');
      const state = () => JSON.parse(read(record));
      const log = path.join(queue, 'logs', name + '.log');
      write(flag, 'GPU cleared\r\n');
      bat(pending, `@echo off\nrem PC_GPU_QUEUE=shared\n>> "${proof}" echo ran\nexit /b 0\n`);
      write(record, JSON.stringify({ status: 'queued', attempt: 2, failure_kind: 'gpu_wait_timeout', exit: 126, target: 'moved' }));
      const slots = new Slots(dir, undefined, { measure: async () => ({ ram: 18, vram: 16, disk: 75, diskFloor: 60 }) });
      const operate = (action, ...args) => {
        const result = ps(path.join(dir, 'runner_common.ps1'), [action, ...args], { PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: dir });
        assert.equal(result.status, 0, detail(result));
      };
      assert.equal(await runNext(dir, name, { slots, launch: launchBatch, operate: (action, ...args) => {
        operate(action, ...args);
        if (action === 'queue-start') {
          assert.equal(state().attempt, 3);
          assert(fs.existsSync(path.join(queue, 'running', name)));
          write(flag, 'GPU not cleared: paused during claim\r\n');
        }
      } }), 3);
      assert.deepEqual(state(), { status: 'queued', attempt: 2, failure_kind: 'gpu_launch_deferred', exit: null, target: 'moved' });
      assert(fs.existsSync(pending), 'the batch did not return to pending');
      assert.deepEqual(fs.readdirSync(path.join(queue, 'running')), []);
      assert.deepEqual(fs.readdirSync(path.join(queue, 'failed')), []);
      assert(!fs.existsSync(proof), 'the paused batch launched');
      assert.match(read(log), /deferred before launch.*2 attempts used/);

      write(flag, 'GPU cleared\r\n');
      assert.equal(await runNext(dir, name, { slots, launch: launchBatch, operate }), 0);
      assert.equal(read(proof), 'ran');
      assert(fs.existsSync(path.join(queue, 'done', name)));
      assert.deepEqual(state(), { status: 'done', attempt: 3, failure_kind: '', exit: 0, target: 'moved' });
      console.log(read(log).split(/\r?\n/).filter(line => /deferred before launch|finished, exit 0/.test(line)).join('\n'));
    });
  });
  if (!base) await test('2812 watcher skips refused and held jobs without booking setup', async () => {
    await withWatchers('GPU overlap', false, async (dir, queue, launch) => {
      for (const file of ['gpu_queue.js', 'gpu_slots.js', 'facts.json']) copy(path.join(dir, 'build', 'tools', 'pc'), file);
      write(path.join(dir, 'gpu_test_resources.json'), JSON.stringify({ ram: 18, vram: 0, disk: 75 }));
      bat(path.join(queue, '01-unmarked.bat'), '@exit /b 97');
      bat(path.join(queue, '02-held.bat'), '@echo off\nrem PC_GPU_QUEUE=shared 24 12\nexit /b 98');
      const release = path.join(dir, 'release');
      for (let i = 3; i <= 9; i++) {
        const mode = ['staged', 'solo', 'shared'][i % 3];
        bat(path.join(queue, `0${i}-prepare.bat`), `@echo off\nrem PC_GPU_QUEUE=${mode}\nset "OJ_SLOTS=0"\n` +
          `powershell -NoProfile -Command "$end=(Get-Date).AddSeconds(60); while (!(Test-Path -LiteralPath '${release}') -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }"\nexit /b 0`);
      }
      for (const [i, name] of fs.readdirSync(queue).sort().entries()) {
        fs.utimesSync(path.join(queue, name), new Date(10000 * (i + 1)), new Date(10000 * (i + 1)));
      }
      const watcher = launch();
      const log = path.join(queue, 'logs', 'gpu_admission.log');
      const running = path.join(queue, 'running');
      try {
        await until(() => fs.existsSync(running) && fs.readdirSync(running).length === 7,
          'seven off-slot setup jobs did not overlap at zero VRAM', 45000);
        assert.match(read(log), /01-unmarked.*missing rem PC_GPU_QUEUE mode mark/);
        assert.match(read(log), /02-held.*RAM/);
        assert(fs.existsSync(path.join(queue, '01-unmarked.bat')) && fs.existsSync(path.join(queue, '02-held.bat')));
        assert(!fs.readdirSync(dir).some(name => /^gpu_slot_[1-9]/.test(name)), 'setup claimed the card');
      } finally {
        write(release, '');
        await until(() => !fs.existsSync(running) || !fs.readdirSync(running).length, 'fixture jobs did not finish', 40000);
        await stop(watcher, true);
      }
    });
  });
  if (!base) await test('2791 GPU timeout requeues through the real watchdog, and unverified files as failed', async () => {
    await withWatchers('retry watchdog', false, async (dir, queue, launch) => {
      const tools = path.join(dir, 'build/tools/pc');
      for (const file of ['tmo.bat','run_timeout.ps1','gpu_slots.js','facts.json']) copy(tools, file);
      const blocked = dirs('retry blocked GPU'), clear = dirs('retry clear GPU');
      write(path.join(blocked, 'gpu_go.txt'), 'GPU not cleared');
      write(path.join(clear, 'gpu_go.txt'), 'GPU cleared');
      const launchNote = path.join(dir, 'first-launch'), proof = path.join(dir, 'started.txt');
      const probe = path.join(dir, 'probe.js'), record = dirs('unverified report');
      write(probe, "require('node:fs').writeFileSync(process.argv[2], 'command ran');");
      bat(path.join(queue, 'gpu-retry.bat'), `@echo off
rem PC_GPU_QUEUE=staged
set "PC_RUNNER_TEST=1"
set "PC_GPU_ISSUE=2791"
set "PC_GPU_MODE=shared"
set "PC_GPU_WAIT_SECONDS=1"
set "PC_TEST_GPU_ROOT=${clear}"
if exist "${launchNote}" goto step
> "${launchNote}" echo first attempt
set "PC_TEST_GPU_ROOT=${blocked}"
:step
call "${path.join(tools, 'tmo.bat')}" 15 "${process.execPath}" "${probe}" "${proof}"
exit /b %ERRORLEVEL%
`);
      bat(path.join(queue, 'unverified.bat'), `@echo off
rem PC_GPU_QUEUE=staged
powershell -NoProfile -ExecutionPolicy Bypass -File "${path.join(dir, 'runner_common.ps1')}" init "${record}" fixture/unverified
if errorlevel 1 exit /b 14
powershell -NoProfile -ExecutionPolicy Bypass -File "${path.join(dir, 'runner_common.ps1')}" finish "${record}" 0 "" real 0
exit /b %ERRORLEVEL%
`);
      bat(path.join(queue, 'retry-limit.bat'), 'rem PC_GPU_QUEUE=staged\n@exit /b 127\n');
      // The real watchdog should test clearance and retry, regardless of how much RAM the host has free.
      const w = launch();
      await until(() => {
        if (!fs.existsSync(path.join(queue, 'done/gpu-retry.bat')) ||
            !fs.existsSync(path.join(queue, 'failed/unverified.bat')) ||
            !fs.existsSync(path.join(queue, 'failed/retry-limit.bat'))) return false;
        // Each batch is moved before its receipt is appended and the exclusive log handle closes.
        try {
          return [['gpu-retry', 0], ['unverified', 17], ['retry-limit', 127]].every(([name, code]) =>
            read(path.join(queue, 'logs', name + '.bat.log')).includes(`finished, exit ${code};`));
        }
        catch (error) { if (['EBUSY','EPERM'].includes(error.code)) return false; throw error; }
      }, 'watcher did not file results: ' + w.output, 45000);
      const status = name => JSON.parse(read(path.join(queue, 'logs', name + '.bat.status.json')));
      assert.equal(read(proof), 'command ran');
      assert.match(read(path.join(queue, 'logs/gpu-retry.bat.log')), /GPU admission timed out[\s\S]+requeued after gpu_wait_timeout[\s\S]+finished, exit 0/);
      assert.equal(status('gpu-retry').attempt, 2);
      assert.equal(status('retry-limit').attempt, 3);
      assert.equal(status('retry-limit').failure_kind, 'gpu_lock_timeout');
      assert.equal(status('unverified').attempt, 1);
      assert.equal(status('unverified').exit, 17);
      assert.equal(status('unverified').failure_kind, 'unverified');
    });
  });
  if (!base) await test('2791 marked GPU batches keep retry counts and unverified verdicts', async () => {
    await withWatchers('marked GPU retries', false, async (dir, queue, launch) => {
      const tools = path.join(dir, 'build', 'tools', 'pc');
      for (const file of ['gpu_queue.js', 'gpu_slots.js', 'facts.json', 'tmo.bat', 'run_timeout.ps1']) copy(tools, file);
      write(path.join(dir, 'gpu_go.txt'), 'GPU cleared\r\n');
      const first = path.join(dir, 'first-attempt'), proof = path.join(dir, 'started.txt');
      const probe = path.join(dir, 'probe.js');
      write(probe, "require('node:fs').writeFileSync(process.argv[2], 'command ran');");
      bat(path.join(queue, 'marked-retry.bat'), `@echo off
rem PC_GPU_QUEUE=shared
set "PC_RUNNER_TEST=1"
set "PC_GPU_ISSUE=2791"
set "PC_GPU_MODE=shared"
set "PC_GPU_WAIT_SECONDS=5"
if exist "${first}" goto step
> "${first}" echo first attempt
set "PC_GPU_RAM_GB=100"
:step
call "${path.join(tools, 'tmo.bat')}" 15 "${process.execPath}" "${probe}" "${proof}"
exit /b %ERRORLEVEL%
`);
      bat(path.join(queue, 'marked-lock.bat'), '@echo off\nrem PC_GPU_QUEUE=shared\nexit /b 127\n');
      bat(path.join(queue, 'marked-unverified.bat'), '@echo off\nrem PC_GPU_QUEUE=shared\nexit /b 17\n');
      const w = launch();
      const log = name => path.join(queue, 'logs', name + '.bat.log');
      try {
        const results = [['marked-retry', 'done', 0], ['marked-lock', 'failed', 127], ['marked-unverified', 'failed', 17]];
        await until(() => results.every(([name, folder, code]) => {
          if (!fs.existsSync(path.join(queue, folder, name + '.bat'))) return false;
          try { return read(log(name)).includes('finished, exit ' + code + ';'); }
          catch (e) { if (['EBUSY', 'EPERM'].includes(e.code)) return false; throw e; }
        }), 'marked GPU batches did not file their verdicts', 65000);
        const status = name => JSON.parse(read(path.join(queue, 'logs', name + '.bat.status.json')));
        assert.equal(read(proof), 'command ran');
        assert.match(read(log('marked-retry')), /GPU admission timed out[\s\S]+requeued after gpu_wait_timeout[\s\S]+finished, exit 0/);
        assert.equal(status('marked-retry').attempt, 2);
        assert.equal(status('marked-lock').attempt, 3);
        assert.equal(status('marked-lock').failure_kind, 'gpu_lock_timeout');
        assert.equal(status('marked-unverified').attempt, 1);
        assert.equal(status('marked-unverified').failure_kind, 'unverified');
        console.log(read(log('marked-retry')).split(/\r?\n/).filter(line => /requeued|finished, exit 0/.test(line)).join('\n'));
      } finally { await stop(w, true); }
    });
  });
  await test('F3 one watcher per queue, isolated job exits, checked claims', async () => {
    // Make a live solo reservation in another queue root without writing to the PC's queue.
    const outside = dirs('F3 outside queue');
    const { Slots, needsFor } = require('../../../tools/pc/gpu_slots');
    const slots = new Slots(outside, undefined, { measure: async () => ({ ram: 18, vram: 16, disk: 75, diskFloor: 60 }) });
    const holder = { mode: 'solo', pid: process.pid, token: createHash('sha256').update(outside).digest('hex'),
      issue: 'F3 outside solo', started: new Date().toISOString(), needs: needsFor('F3 outside solo', 1) };
    write(path.join(outside, 'gpu_go.txt'), 'GPU cleared\r\n');
    assert(await slots.step(holder), 'could not take a solo reservation in the other root');
    assert(await slots.soloBusy(), 'the other root did not report the live solo reservation');
    for (const laneB of [true, false]) await withWatchers(laneB ? 'double B' : 'double A', laneB, async (dir, queue, launch) => {
      const tools = path.join(dir, 'build', 'tools', 'pc');
      if (!laneB) for (const file of ['gpu_queue.js', 'gpu_slots.js', 'facts.json']) copy(tools, file);
      const one = launch();
      await until(() => one.output.includes('Watching'), 'first watcher did not start: ' + one.output);
      const two = launch();
      await until(() => two.stopped || two.output.includes('Watching'), 'second watcher did not settle');
      assert(two.stopped && /could not lock/.test(two.output), 'second watcher entered the queue: ' + two.output);
      // queue-finish moves the batch before it appends the receipt and closes the exclusive log handle.
      const finished = async (folder, name, code) => {
        const log = path.join(queue, 'logs', name + '.bat.log');
        const receipt = new RegExp('finished, exit ' + code + '\\b');
        await until(() => {
          if (!fs.existsSync(path.join(queue, folder, name + '.bat'))) return false;
          try { return receipt.test(read(log)); }
          catch (error) { if (['EBUSY','EPERM'].includes(error.code)) return false; throw error; }
        }, 'watcher did not finish or release the log for ' + name);
      };
      const count = path.join(dir, 'ran.txt');
      const marked = laneB ? '' : 'rem PC_GPU_QUEUE=shared\n';
      bat(path.join(queue, 'fail.bat'), '@echo off\n' + marked + 'set "OJ_SLOTS=0"\n>> "' + count + '" echo once\nexit 37\n');
      await finished('failed', 'fail', 37);
      assert.equal(read(count), 'once');
      bat(path.join(queue, 'next.bat'), marked + '@set "OJ_SLOTS=0"\n@exit /b 0\n');
      await finished('done', 'next', 0);
      // Queue A only allows shareable work beside running entries. Keep both
      // sides shareable to test skipping the same-name claim, not serial admission.
      const shared = laneB ? '' : 'rem PC_GPU_QUEUE=shared\n';
      const old = path.join(queue, 'running/conflict.bat');
      bat(old, shared + '@exit /b 29\n');
      const pending = path.join(queue, 'conflict.bat');
      bat(pending, '@exit /b 0\n');
      bat(path.join(queue, 'unblocked.bat'), shared + '@set "OJ_SLOTS=0"\n@exit /b 0\n');
      await finished('done', 'unblocked', 0);
      assert.equal(read(old), shared.replaceAll('\n', '\r\n') + '@exit /b 29');
      assert.equal(read(pending), '@exit /b 0');
      if (!laneB) {
        if (base) assert.match(read(path.join(queue, 'logs', 'gpu_admission.log')), /GPU admit unblocked\.bat/);
        else assert.match(read(path.join(queue, 'logs', 'unblocked.bat.log')), /started without a GPU booking/);
        assert(await slots.soloBusy(), 'F3 did not finish alongside the live solo reservation in the other root');
        console.log('F3 shared batch admitted while the other root held a live solo reservation');
      }
    });
  });
  await test('F4 Board pause holds both queues and resumes them, with a bounded GPU wait default', async () => {
    for (const laneB of [true, false]) await withWatchers(laneB ? 'pause B' : 'pause A', laneB, async (dir, queue, launch) => {
      const flag = path.join(dir, 'gpu_go.txt'), pending = path.join(queue, 'held.bat');
      write(flag, 'GPU not cleared: paused by the Board at 12:13 for Ryan.\r\n');
      bat(pending, (laneB ? '' : 'rem PC_GPU_QUEUE=staged\n') + '@exit /b 0\n');
      const w = launch();
      await until(() => w.output.includes('Watching'), 'watcher did not start');
      await delay(600);
      assert(fs.existsSync(pending), 'a paused queue moved its job');
      assert(!fs.existsSync(path.join(queue, 'logs/held.bat.log')));
      write(flag, 'GPU cleared\r\n');
      await until(() => fs.existsSync(path.join(queue, 'done/held.bat')), 'resume did not release the queued job');
    });
    const dir = dirs('wait default'), wrapper = copy(dir, 'job_wrap.bat');
    copy(dir, 'facts.json');
    copy(dir, 'gpu_slots.js');
    bat(path.join(dir, 'tmo.bat'), '@exit /b 0\n');
    write(path.join(dir, 'runner_common.ps1'), 'exit 0\n');
    const driver = path.join(dir, 'driver.bat');
    bat(driver, '@echo off\nset "JW_HASHES="\nset "JW_TOOLS=%~dp0."\ncall "' + wrapper +
      '" init "%~dp0out" fixture ""\nif errorlevel 1 exit /b %ERRORLEVEL%\necho [%PC_GPU_WAIT_SECONDS%]\n');
    assert.match(detail(cmdRun(driver)), /\[3600\]/);
    const factsFile = path.join(dir, 'facts.json');
    const facts = JSON.parse(read(factsFile));
    facts.gpu.jobWaitSeconds = 2100;
    write(factsFile, JSON.stringify(facts));
    assert.match(detail(cmdRun(driver)), /\[2100\]/);
    assert.match(detail(cmdRun(driver, { env: { ...env, PC_GPU_WAIT_SECONDS: '17' } })), /\[17\]/);
  });
  if (!base) await test('R466 startup moves dead entries without deleting a prior failed copy or touching a live child', async () => {
    for (const laneB of [false,true]) await withWatchers('recover ' + laneB,laneB,async (dir,queue,launch) => {
      for (const name of ['running','failed','logs']) fs.mkdirSync(path.join(queue,name));
      const prior=path.join(queue,'failed/held.bat'), held=path.join(queue,'running/held.bat');
      const log=path.join(queue,'logs/held.bat.log'), release=path.join(dir,'release'), ready=path.join(dir,'ready');
      bat(prior,'@exit /b 9\n');
      bat(held,'@echo off\n> "'+ready+'" echo child started\n'+
        'powershell -NoProfile -Command "$until=(Get-Date).AddSeconds(90); while ((Get-Date) -lt $until -and -not [IO.File]::Exists(\''+release+'\')) { Start-Sleep -Milliseconds 100 }"\nexit /b 1\n');
      const driver=path.join(dir,'orphan.bat');
      bat(driver,'@echo off\n"%ComSpec%" /d /c call "'+held+'" >> "'+log+'" 2>&1\n');
      const orphan=start(driver,dir);
      try {
        await until(()=>fs.existsSync(ready) && fs.existsSync(log),'fixture child did not inherit log',40000);
        bat(path.join(queue,'running/dead.bat'),'@exit /b 2\n');
        bat(path.join(queue,'next.bat'),(laneB ? '' : 'rem PC_GPU_QUEUE=staged\n')+'@exit /b 0\n');
        launch();
        await until(()=>{
          try { return read(path.join(queue,'logs/dead.bat.log')).includes('interrupted: no live job process'); }
          catch (error) { if (['ENOENT','EBUSY','EPERM'].includes(error.code)) return false; throw error; }
        },'dead entry not logged',40000);
        assert(fs.existsSync(path.join(queue,'dead.bat')),'dead entry was not requeued');
        assert(fs.existsSync(held),'live job was moved');
        assert(fs.existsSync(path.join(queue,'next.bat')),'a new job started alongside the old live child');
      } finally { write(release,'go'); }
      await until(()=>orphan.stopped,'fixture child did not exit',40000);
      await until(()=>fs.existsSync(path.join(queue,'done/next.bat')),'queue did not continue after recovery',40000);
      if (laneB) {
        await until(()=>fs.readdirSync(path.join(queue,'failed')).some(name => /^held\.interrupted-/.test(name)),'recovery retry did not finish',40000);
      } else {
        const admission = path.join(queue, 'logs', 'gpu_admission.log');
        await until(() => fs.existsSync(admission) && read(admission).includes('GPU hold held.bat: missing rem PC_GPU_QUEUE mode mark'),
          'unmarked legacy retry was not left pending with a reason', 40000);
        assert(fs.existsSync(path.join(queue, 'held.bat')));
      }
      assert.equal(read(prior),'@exit /b 9');
      assert(!fs.existsSync(held));
      assert.match(read(log),/requeued after reboot_orphan, retry 1 of 2/);
    });
  });
  if (!base) await test('R466 main watcher refreshes a stale tools_live before trying recovery', async () => {
    for (const oldHasQueue of [false, true]) await withWatchers('stale recovery tools ' + oldHasQueue,false,async (dir,queue,launch) => {
      const live=path.join(dir,'tools_live');
      const oldHelper = (oldHasQueue ? 'function Start-QueueJob($root, $name) {}\n' : '') + 'throw "stale helper was called"\n';
      copy(path.join(live,'old/pc'),'runner_common.ps1',oldHelper);
      for (const file of ['runner_common.ps1', 'facts.json', 'jobs/opus_job_head.ps1', 'gpu_queue.js', 'gpu_slots.js']) copy(path.join(live,'new/pc'),file);
      // Even after refresh the root copy is stale. The refreshed bundle must handle recovery and claims.
      copy(dir,'runner_common.ps1','throw "old build cannot recover"\n');
      write(path.join(live,'current.txt'),'old\r\n');
      copy(path.join(live,'old/pc'),'lane_tools_refresh.ps1',String.raw`
param($Build, [switch]$NoRotate)
if ($Build -ne 'tools_live' -or -not $NoRotate) { exit 14 }
$live = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
[IO.File]::WriteAllText((Join-Path $live 'current.txt'), "new" + [Environment]::NewLine)
`);
      fs.mkdirSync(path.join(queue,'running'));
      bat(path.join(queue,'running/dead.bat'),'rem PC_GPU_QUEUE=staged\n@exit /b 2\n');
      bat(path.join(queue,'next.bat'),'rem PC_GPU_QUEUE=staged\n@exit /b 0\n');
      launch();
      const receipt = path.join(queue, 'logs/dead.bat.log');
      await until(() => {
        if (!fs.existsSync(path.join(queue, 'done/next.bat')) || !fs.existsSync(path.join(queue, 'failed/dead.bat'))) return false;
        try { return /finished, exit 2/.test(read(receipt)); }
        catch (error) { if (['EBUSY','EPERM'].includes(error.code)) return false; throw error; }
      }, 'stale helper wedged the watcher', 40000);
      assert.equal(read(path.join(live,'current.txt')),'new');
      assert(fs.existsSync(path.join(queue,'failed/dead.bat')));
      assert.match(read(receipt), /interrupted: no live job process/);
    });
  });
  await test('F5 Startup uses the root watchers once and retires only old Startup entries', () => {
    const dir = dirs('autostart'), appdata = path.join(dir, 'appdata');
    const startup = path.join(appdata, 'Microsoft/Windows/Start Menu/Programs/Startup');
    const profile = path.join(dir, 'profile');
    const pcRoot = path.join(profile, 'Downloads/voidsworn_test');
    const install = copy(path.join(pcRoot, 'build/tools/pc'), 'autostart_on.bat');
    copy(pcRoot, 'watcher.bat');
    copy(pcRoot, 'watcher_b.bat');
    fs.mkdirSync(startup, { recursive: true });
    const retired = path.join(startup, 'voidsworn_codex_board.bat');
    const retiredRoot = path.join(pcRoot, 'voidsworn_codex_board.bat');
    const mainEntry = path.join(startup, 'voidsworn_watcher.bat');
    const secondEntry = path.join(startup, 'voidsworn_watcher_b.bat');
    const unrelated = path.join(startup, 'keep.bat');
    bat(retiredRoot, '@echo keep the root file\n');
    bat(retired, '@echo stale\n');
    bat(mainEntry, 'start "" /min "' + path.join(pcRoot, 'build/tools/pc/watcher.bat') + '"\n');
    bat(secondEntry, 'start "" /min "' + path.join(pcRoot, 'build/tools/pc/watcher_b.bat') + '"\n');
    bat(unrelated, '@echo keep unrelated entries\n');
    for (let attempt = 0; attempt < 2; attempt++) {
      const r = cmdRun(install, { env: { ...env, APPDATA: appdata, USERPROFILE: profile }, input: 'x\r\n' });
      assert.equal(r.status, 0, detail(r));
      const entry = read(mainEntry).replace(/%USERPROFILE%/gi, () => profile);
      const launches = [...entry.matchAll(/^start "[^"]*" \/min "([^"]+)"$/gim)].map(match => match[1]);
      assert.deepEqual(launches, [path.join(pcRoot, 'watcher.bat')], 'Startup must launch only the root watcher');
      assert(!fs.existsSync(secondEntry), 'Startup launches queue B even though the root watcher already starts it');
      assert(!fs.existsSync(retired), 'the retired Startup entry still exists');
      assert.deepEqual(fs.readdirSync(startup).sort(), ['keep.bat', 'voidsworn_watcher.bat']);
      assert.equal(read(retiredRoot), '@echo keep the root file');
      assert.equal(read(unrelated), '@echo keep unrelated entries');
    }
    // Artoo (PR 2270, cacde82c): a failed write of the root entry leaves queue B's old entry in place.
    fs.rmSync(mainEntry, { force: true });
    fs.mkdirSync(mainEntry);   // a folder where the entry file goes: the write fails
    bat(secondEntry, 'start "" /min "' + path.join(pcRoot, 'watcher_b.bat') + '"\n');
    const failed = cmdRun(install, { env: { ...env, APPDATA: appdata, USERPROFILE: profile }, input: 'x\r\n' });
    assert.notEqual(failed.status, 0, 'a failed Startup write must not report success');
    assert(fs.existsSync(secondEntry), 'a failed install removed queue B\'s Startup entry before its replacement was written');
    fs.rmSync(mainEntry, { recursive: true, force: true });
    const sibling = source('watcher.bat').split(/\r?\n/).filter(line => /^if exist watcher_b\.bat /i.test(line));
    assert.equal(sibling.length, 1, 'the root watcher must start its sibling queue B watcher once');
    // A plain start inherits the queue lock (fd 9); ShellExecute does not (Dec 3, watcher_b held the lock after a restart).
    assert(/Start-Process -FilePath \$env:ComSpec/.test(sibling[0]) && sibling[0].includes("'\\watcher_b.bat'") && !/ start "" /.test(sibling[0]),
      'the root watcher must start queue B through ShellExecute so it cannot inherit queue\\watcher.lock');
  });
  await test('F5 one-line Codex queue history', () => {
    const dir = dirs('queue history'), profile = path.join(dir, 'profile');
    const list = path.join(profile, 'Downloads/voidsworn_test/board/queued.txt');
    fs.mkdirSync(path.dirname(list), { recursive: true });
    const filter = source('codex_issue.bat').split('\n').find(line => line.includes('board\\queued.txt'));
    const script = path.join(dir, 'usage-limit.bat');
    bat(script, '@echo off\nset "N=17"\nset "PUSHMODE=real"\nset "PC_RUNNER_TEST=0"\n' + filter + '\nexit /b %ERRORLEVEL%\n');
    for (const [before, after] of [['789', '789'], ['17', ''], ['17\r\n27\r\n17\r\n5', '27\r\n5']]) {
      write(list, before);
      const hit = cmdRun(script, { env: { ...env, USERPROFILE: profile } });
      assert.equal(hit.status, 0, detail(hit));
      assert.equal(read(list), after);
    }
  });
  await test('F7 watcher drains a GPU job while the independent nightly janitor is still running', async () => {
    await withWatchers('janitor', false, async (dir, queue, launch) => {
      const tools = path.join(dir, 'build/tools/pc');
      for (const file of ['gpu_queue.js', 'gpu_slots.js', 'facts.json']) copy(tools, file);
      assert.match(source('watcher.bat'), /schtasks \/query \/tn "Voidsworn Janitor".*WARNING:/i);
      assert.doesNotMatch(source('watcher.bat'), /(?:--nightly|schtasks\s+\/run)/i);
      write(path.join(dir, 'gpu_go.txt'), 'GPU cleared\r\n');
      const trap = path.join(dir, 'janitor-called-by-watcher.txt');
      for (const folder of [dir, tools]) bat(path.join(folder, 'janitor.bat'), `@echo off\n> "${trap}" echo started\nexit /b 0\n`);
      const started = path.join(dir, 'nightly-started.txt'), release = path.join(dir, 'nightly-release.txt');
      const task = path.join(dir, 'scheduled-janitor.bat');
      bat(task, `@echo off\n> "${started}" echo running\n` +
        `powershell -NoProfile -Command "$end=(Get-Date).AddSeconds(40); while (!(Test-Path -LiteralPath '${release}') -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }"\n`);
      const watcher = launch();
      const nightly = start(task, dir, {}); // The fixture scheduler owns this process, not the watcher.
      const name = 'nightly-overlap.bat';
      try {
        await until(() => fs.existsSync(started), 'scheduled janitor did not start');
        bat(path.join(queue, name), '@echo off\nrem PC_GPU_QUEUE=shared\necho GPU queue proof\nexit /b 0\n');
        await until(() => fs.existsSync(path.join(queue, 'done', name)), 'GPU job did not finish during the janitor', 22000);
        assert(!nightly.stopped, 'GPU job only finished after the nightly janitor stopped');
        assert.match(read(path.join(queue, 'logs', name + '.log')), /GPU queue proof/);
        assert(!fs.existsSync(trap), 'watcher ran the janitor');
      } finally {
        write(release, '');
        await nightly.closed;
        await stop(watcher, true);
      }
    });
  });
  const commonDir = dirs('common');
  const common = copy(commonDir, 'runner_common.ps1');
  const watchdog = copy(commonDir, 'run_timeout.ps1');
  copy(commonDir, 'gpu_slots.js');
  copy(commonDir, 'facts.json');
  await test('W3 dead claim is recovered only when this PC owns the exact run', () => {
    const dir = dirs('claims');
    let out = dirs('claims/board_f/issue-2178'), checkout = dirs('claims/board_f/repo');
    const db = path.join(dir, 'github.json'), trace = path.join(dir, 'gh.jsonl');
    const gh = require('../../../tools/pc/runner_claim_fixture')(dir);
    const deletes = () => read(trace).split(/\r?\n/).filter(line => JSON.parse(line).method === 'DELETE').length;
    const branch = 'codex/issue-2178';
    write(db, JSON.stringify(gh.database(2178, 'a'.repeat(40))));
    const fake = { PC_RUNNER_TEST: '1', PC_TEST_GH: gh.fake, PC_TEST_GH_DB: db, PC_TEST_GH_TRACE: trace };
    const holder = path.join(dir, 'hold-issue-lock.ps1');
    write(holder, [
      'param($Common, $Out, $Checkout, $Branch)',
      "$lockPath = Join-Path (Split-Path -Parent $env:PC_TEST_GH_DB) 'issue-2178.lock'",
      "$lock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'Inheritable')",
      'try {',
      "  $env:PC_RUNNER_LOCKED_ISSUE = '2178'",
      "  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Common announce $Out 2178 codex $Checkout 100 'resume fixture' real $Branch",
      '  exit $LASTEXITCODE',
      '} finally { $lock.Dispose() }'
    ].join('\n'));
    const init = () => ps(common, ['init', out, branch, 'archive-codex'], fake);
    const claim = () => ps(holder, [common, out, checkout, branch], fake);
    const firstInit = init();
    assert.equal(firstInit.status, 0, detail(firstInit));
    const first = claim();
    assert.equal(first.status, 0, detail(first));
    const firstRun = JSON.parse(read(path.join(out, 'status.json'))).run;
    assert(JSON.parse(read(db)).running, 'first runner claimed the issue');
    out = dirs('claims/board_e/issue-2178');
    checkout = dirs('claims/board_e/repo');
    const retryInit = init();
    assert.equal(retryInit.status, 0, detail(retryInit));
    const retry = claim();
    assert.equal(retry.status, 0, detail(retry));
    const current = JSON.parse(read(db));
    assert.equal(deletes(), 1);
    assert(current.running && !current.comments[0].body.includes(firstRun));
    fs.renameSync(path.join(dir, 'issue-2178.lock.claim.json'), path.join(dir, 'saved-fixture-receipt.json'));
    assert.equal(init().status, 0);
    const legacy = claim();
    assert.equal(legacy.status, 0, detail(legacy));
    const changed = JSON.parse(read(db));
    assert.equal(deletes(), 2, 'local status must also recover a claim from before receipts');
    changed.comments[0].body = changed.comments[0].body.replace(/- Run: [a-f0-9]{32}/, '- Run: ' + 'f'.repeat(32));
    write(db, JSON.stringify(changed));
    assert.equal(init().status, 0);
    const foreign = claim();
    assert.equal(foreign.status, 14, detail(foreign));
    assert.match(detail(foreign), /already carries running/);
    assert.equal(deletes(), 2, 'a foreign claim must not be cleared');
  });
  await test('W4 a silent CPU-active grandchild reaches the ceiling, not the stall stop', () => {
    const dir = dirs('silently busy'), work = dirs('silently busy/repo'), out = dirs('silently busy/out');
    const g = run('git', ['init', '-q', work]);
    assert.equal(g.status, 0, detail(g));
    const tree = run('git', ['-C', work, 'mktree'], { input: '' });
    assert.equal(tree.status, 0, detail(tree));
    const who = 'Fixture <fixture@example.invalid> 1700000000 +0000';
    const head = run('git', ['-C', work, 'hash-object', '-w', '-t', 'commit', '--stdin'],
      { input: 'tree ' + tree.stdout.trim() + '\nauthor ' + who + '\ncommitter ' + who + '\n\nFixture\n' });
    assert.equal(head.status, 0, detail(head));
    write(path.join(work, '.git/refs/heads/fixture'), head.stdout.trim() + '\n');
    const ref = run('git', ['-C', work, 'symbolic-ref', 'HEAD', 'refs/heads/fixture']);
    assert.equal(ref.status, 0, detail(ref));
    const agent = path.join(dir, 'agent.js'), leaf = path.join(dir, 'leaf.js'), child = path.join(dir, 'child.js');
    write(leaf, 'for (;;) Math.sqrt(Math.random());');
    write(child, 'require("node:child_process").spawn(process.execPath, [' + JSON.stringify(leaf) + '], { stdio:"ignore" }); setInterval(() => {}, 1000);');
    write(agent, 'require("node:child_process").spawn(process.execPath, [' + JSON.stringify(child) + '], { stdio:"ignore" }); setInterval(() => {}, 1000);');
    const log = path.join(out, 'log.txt');
    write(log, '');
    const result = ps(watchdog, [], {
      TMO_ARGS: '6 "' + process.execPath + '" "' + agent + '"',
      TMO_REPO: work, TMO_OUT: out, TMO_LOG: log, STALL_MIN: '0.04',
      PC_RUNNER_TEST: '1', PC_TEST_POLL_MS: '100', PC_TEST_SCAN_S: '0.2', PC_TEST_TIMEOUT_LOG: path.join(out, 'timeouts.log')
    });
    assert.equal(result.status, 124, detail(result));
    assert.equal(read(path.join(out, 'stop_reason.txt')), 'CEILING');
  });
  await test('W5 queued jobs and A2 return the real watchdog exit', () => {
    const dir = dirs('queued exits'), profile = path.join(dir, 'profile');
    const vt = path.join(profile, 'Downloads/voidsworn_test');
    fs.mkdirSync(path.join(vt, 'work217/tools'), { recursive: true });
    bat(path.join(vt, 'work217/tools/tmo.bat'), '@echo off\nset "RAW=%*"\n%RAW:~6%\nexit /b %ERRORLEVEL%\n');
    const actual = { env: { ...env, USERPROFILE: profile }, cwd: dir };
    const exits = [];
    for (const [wrapper, job] of [['q_paint_642','E11_E12_PAINT_642'], ['q_a633','A18_A20_RUN_633'], ['q_c1153','C12_RUN_1153']]) {
      bat(path.join(vt, job + '.bat'), '@exit /b 37\n');
      const r = cmdRun(copy(dir, 'jobs/' + wrapper + '.bat'), actual);
      exits.push(r.status);
    }
    fs.mkdirSync(path.join(dir, 'a2detail'));
    write(path.join(dir, 'a2detail/a2_ship.py'), '');
    const py = path.join(dir, 'fake-py.bat');
    bat(py, '@exit /b 0\n');
    bat(path.join(dir, 'tmo.bat'), '@echo off\nif "%~6"=="a2detail\\reimport.py" exit /b 37\nexit /b 0\n');
    const a2 = source('jobs/a2_detail.bat').replace(/^set PY=.*$/m, 'set PY=call "' + py + '"');
    const build = path.join(dir, 'build');
    fs.mkdirSync(build);
    fs.renameSync(path.join(dir, 'a2detail'), path.join(build, 'a2detail'));
    const r = cmdRun(copy(dir, 'jobs/a2_detail.bat', a2), { ...actual, cwd: build });
    exits.push(r.status);
    assert.deepEqual(exits, [37, 37, 37, 37], detail(r));
  });
  await test('W6 runner push disables Git and GCM prompts and preserves the failure code', () => {
    const dir = dirs('push'), git = path.join(dir, 'fake-git.bat'), stub = path.join(dir, 'fake-git.js');
    const trace = path.join(dir, 'args.json');
    bat(git, '@echo off\n"' + process.execPath + '" "' + stub + '" %*\nexit /b %ERRORLEVEL%\n');
    write(stub, "const fs = require('node:fs'); const e = process.env; " +
      "fs.writeFileSync(e.FIXTURE_TRACE, JSON.stringify({ args:process.argv.slice(2), prompt:e.GIT_TERMINAL_PROMPT," +
      "gcm:e.GCM_INTERACTIVE, askpass:e.GIT_ASKPASS || '', ssh:e.SSH_ASKPASS || '' })); process.exit(47);");
    const r = ps(common, ['push', dir, 'fixture/no-remote', 'dry'], {
      PC_RUNNER_TEST: '1', PC_TEST_GIT: git, FIXTURE_TRACE: trace,
      GIT_TERMINAL_PROMPT: '1', GCM_INTERACTIVE: 'always', GIT_ASKPASS: 'fake-prompt.exe', SSH_ASKPASS: 'fake-ssh-prompt.exe'
    });
    assert.equal(r.status, 47, detail(r));
    const got = JSON.parse(read(trace));
    assert.deepEqual([got.prompt, got.gcm, got.askpass, got.ssh], ['0', 'never', '', '']);
    for (const arg of ['credential.interactive=false', 'core.askPass=', 'http.lowSpeedLimit=1000', 'http.lowSpeedTime=60',
      'push', '--dry-run', 'HEAD:refs/heads/fixture/no-remote']) assert(got.args.includes(arg), arg);
    for (const runner of ['codex_issue.bat', 'work_issue.bat']) assert.match(source(runner), /%COMMON% push /);
    assert.match(source('lane_tools_refresh.ps1'), /http\.lowSpeedLimit=1000.*http\.lowSpeedTime=60/);
  });
  await test('N1 every rerun keeps the prior evidence and failed push patch by the job', () => {
    const dir = dirs('run history'), branch = 'codex/issue-2178';
    const evidence = ['last.md','result.txt','log.txt','push_failed.patch','CODEX_TASK.md'];
    for (const number of [1, 2]) {
      for (const file of evidence) write(path.join(dir, file), number + ':' + file);
      const r = ps(common, ['init', dir, branch, 'archive-codex']);
      assert.equal(r.status, 0, detail(r));
    }
    const archives = fs.readdirSync(path.join(dir, 'runs')).filter(name => name.startsWith('previous-'));
    assert.equal(archives.length, 2);
    for (const file of evidence) {
      assert.deepEqual(archives.map(name => read(path.join(dir, 'runs', name, file))).sort(), ['1:' + file, '2:' + file]);
    }
    assert(!fs.existsSync(path.join(dir, 'last.md')), 'a new run must not present the last run message as its own');
    assert.match(source('codex_issue.bat'), /git diff --binary --output="%O%\\push_failed\.patch"/);
  });
}
main().catch(e => { failures.push('fixture'); console.error(e); }).finally(async () => {
  await Promise.all(children.map(stop));
  // Only remove the fresh fixture root, never the PC's real queue or job history.
  fs.rmSync(root, { recursive: true, force: true, maxRetries: 10, retryDelay: 150 });
  process.exitCode = failures.length ? 1 : 0;
  if (!failures.length) console.log('PASS issue 2178 Windows runner regressions');
});
