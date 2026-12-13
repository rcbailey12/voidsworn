'use strict';
// Issue 1659 (Ryan, Nov 22 2026, Wave 2.1): helper PC jobs reset a warm slot to their pin instead of a fresh checkout per
// attempt. Static contract for the head and template; the slot, lease and reset steps of opus_job_head.ps1 run for real
// under pwsh (Linux CI): two gpu slots then a wait, a second checkout in the same slot with the first one's leftovers saved
// into its attempt, the warm import cache kept, release by the tail and by the job's process ending, and a slot set aside
// when its leftovers cannot be saved.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFile, spawn, spawnSync } = require('node:child_process');
const { once } = require('node:events');
const { Worker, workerData } = require('node:worker_threads');
const { createHash } = require('node:crypto');
const { killTestPid, removeTestDir, testPidExists } = require('./test_teardown');
const { reserveSetupDisk, releaseSetupDisk } = require('../../../tools/pc/gpu_slots');
const root = path.resolve(__dirname, '../../..');
const jobs = path.join(root, 'tools/pc/jobs');
const read = p => fs.readFileSync(p, 'utf8').replace(/\r\n/g, '\n');
function readIfPresent(file) {
  try { return read(file); } catch (err) { if (err.code === 'ENOENT') return ''; throw err; }
}
const head = read(path.join(jobs, 'opus_job_head.bat'));
const tpl = read(path.join(jobs, 'opus_job_template.bat'));
const sky = read(path.join(root, 'contrib/opus/pc/sky/capture_sky_2662.bat'));
const timing = read(path.join(root, 'contrib/opus/pc/sky/timing_sky_2662.bat'));

function staticContract() {
  const co = head.slice(head.indexOf('\n:oj_checkout\n'), head.indexOf('\n:oj_ships\n'));
  assert(/if "%OJ_SLOTS%"=="1" goto oj_checkout_slot\n/.test(co), 'checkout goes to the slot form with OJ_SLOTS=1');
  assert(/:oj_checkout_slot\npowershell [^\n]*"%OJ_PS%" slot "%OJ_OUT%" "%~2" "%~3"[^\n]*\nif errorlevel 1 \(call "%JW%" fail/.test(co), 'a failed slot checkout fails the job');
  assert(co.includes('set /p OJ_REPO=<"%OJ_OUT%\\slot_repo.txt"') && co.includes('set "OJ_SIDE=%OJ_OUT%\\%~2"'), 'slot jobs keep their side files in the attempt');
  assert(co.includes('set "OJ_SIDE=%OJ_REPO%"'), 'fresh checkouts keep their side files where they were');
  assert(co.indexOf('if exist "%OJ_OUT%\\disk_lowered.txt" (call :oj_disk_guard disk_guard before_checkout || exit /b 1)') <
    co.indexOf('if "%OJ_SLOTS%"=="1" goto oj_checkout_slot'), 'issue 3759: a later checkout takes its envelope back first');
  const ships = head.slice(head.indexOf('\n:oj_ships\n'), head.indexOf('\n:oj_tail\n'));
  assert(!ships.includes('%OJ_REPO%_ships') && (ships.match(/%OJ_SIDE%_ships_/g) || []).length >= 6, 'every ships side file goes through OJ_SIDE');
  const tail = head.slice(head.indexOf('\n:oj_tail\n'));
  assert(/if "%OJ_SLOTS%"=="1" set "OJ_DROP="\ncall "%JW%" end\n/.test(tail), 'a slot job drops no checkout of its own');
  assert(tail.indexOf('slotrelease "%OJ_OUT%"') > tail.indexOf('call "%JW%" end'), 'the slot is let go after the result is written');
  assert(/\nset "OJ_SLOTS=1"\n/.test(tpl) && /\nset "OJ_SLOT_KIND=gpu"\n/.test(tpl), 'the template turns the slot switch on since the Windows slot proofs passed (Board, Nov 23)');
  assert(tpl.includes('set "OJ_SHARED_WORLD=1"') && tpl.includes('set "OJ_LEAN_SLOT=1"'));
  assert(head.includes('if not defined OJ_COLD_SLOT_REASON') && head.includes('if not defined OJ_COLD_WORLD_REASON'));
  assert(sky.includes('set "OJ_SLOTS=1"') && !sky.includes('OJ_KEEP_CHECKOUTS'));
  assert(sky.indexOf(' slotcompare ') < sky.indexOf('call :shot'));
  assert.match(sky, /if \/i "%BEFORE%"=="%AFTER%" goto sky_old_ready[\s\S]+call :release_slot[\s\S]+checkout old/);
  assert.match(sky, /look_bench_import\.bat" "%OLD_REPO%\\godot"/);
  assert(sky.indexOf(' sky before cache lookup') < sky.indexOf('checkout old'), 'a cache hit skips the old checkout and renders');
  assert.match(sky, /if exist "%RAW%\\before_commit.txt" goto capture_ready/);
  assert.doesNotMatch(sky, /call :shot "timing"|scene_gate\.tscn|compose look-dev sheets/);
  assert.match(timing, /checkout timing "%AFTER%"[\s\S]+look_bench_import\.bat[\s\S]+call :timing_ab 1920x1080[\s\S]+call :timing_ab 3840x2160/);
  assert.match(timing, /PC_GPU_MODE=solo"[\s\S]+scene_gate\.tscn[\s\S]+call :release_slot[\s\S]+PC_GPU_MODE=none"[\s\S]+compose look-dev sheets/);
  assert.match(timing, /:timing_ab[\s\S]+PC_GPU_MODE=solo"[\s\S]+--part timing/);
  assert.match(timing, /if not defined JW_FAILED if exist "%REVIEW%\\PASS.txt" call :relay_sheets/);
  console.log('PASS slots static: checkout goes through a slot with OJ_SLOTS=1, side files in the attempt, release after the result');
}

function skyFiles(tmp) {
  const skyTmp = tmp || fs.mkdtempSync(path.join(os.tmpdir(), 'sky2662-files-'));
  try {
    const capture = path.join(skyTmp, 'capture'), raw = path.join(capture, 'raw');
    const cache = path.join(skyTmp, 'shots'), next = path.join(skyTmp, 'next');
    const before = 'a'.repeat(40), after = 'b'.repeat(40);
    const pictures = [
      'before_map_hollow_sun.png', 'before_podium_hollow_sun.png',
      ...['nebula_storm', 'deep_storm'].flatMap(field => ['gas', 'sun'].map(layer => `banding_${field}_${layer}_before.png`)),
    ];
    const fixture = (file, data) => {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, data);
    };
    const files = (...args) => {
      const r = spawnSync(process.platform === 'win32' ? 'python' : 'python3',
        [path.join(root, 'contrib/opus/pc/sky/sky_2662_files.py'), ...args], { encoding: 'utf8' });
      if (r.error) throw r.error;
      return r;
    };
    const ok = (...args) => {
      const r = files(...args);
      assert.equal(r.status, 0, r.stdout + r.stderr);
      return r.stdout;
    };
    const recipe = [path.join(skyTmp, 'capture_map_podium.gd'), path.join(skyTmp, 'capture_banding_ab.gd')];
    fixture(recipe[0], 'map podium v1');
    fixture(recipe[1], 'banding v1');
    fs.mkdirSync(next);
    assert.match(ok('get', cache, before, next, ...recipe), /before cache miss/);
    assert.equal(fs.readdirSync(next).length, 0);
    for (const picture of pictures) {
      fixture(path.join(raw, picture), picture);
      fixture(path.join(raw, picture + '.provenance.json'), JSON.stringify({
        source_commit: before, image_sha256: createHash('sha256').update(picture).digest('hex'),
      }));
    }
    fixture(path.join(raw, 'banding_before_metrics.json'), '{"ok":true}');
    assert.match(ok('put', cache, before, raw, ...recipe), /before cache saved/);
    assert.match(ok('get', cache, before, next, ...recipe), /before cache reused/);
    assert.equal(read(path.join(next, 'before_commit.txt')).trim(), before);
    for (const file of fs.readdirSync(raw)) assert.deepEqual(fs.readFileSync(path.join(raw, file)), fs.readFileSync(path.join(next, file)));
    const other = path.join(skyTmp, 'other');
    fs.mkdirSync(other);
    // A capture script change with the same before pin must miss (Artoo, PR 2876).
    fixture(recipe[1], 'banding v2');
    assert.match(ok('get', cache, before, other, ...recipe), /before cache miss/);
    assert.equal(fs.readdirSync(other).length, 0);
    fixture(recipe[1], 'banding v1');
    assert.match(ok('get', cache, after, other, ...recipe), /before cache miss/);
    // A wrongly named bundle still cannot provide before images for the new pin.
    const bundle = fs.readdirSync(path.join(cache, 'before-cache')).find(name => name.startsWith(before + '-'));
    fs.copyFileSync(path.join(cache, 'before-cache', bundle), path.join(cache, 'before-cache', bundle.replace(before, after)));
    assert.match(ok('get', cache, after, other, ...recipe), /before commit mismatch/);
    assert.equal(fs.readdirSync(other).length, 0);

    fixture(path.join(capture, 'capture_ready.txt'), `${after} ${before} 16\n`);
    fixture(path.join(capture, 'done.txt'), 'FAILED: context\n');
    assert.notEqual(files('stage', capture, other).status, 0);
    assert.equal(fs.readdirSync(other).length, 0);
    fixture(path.join(capture, 'done.txt'), 'PASS\n');
    fixture(path.join(raw, 'hs3_crop_4k.png.provenance.json'), JSON.stringify({ source_commit: before }));
    assert.notEqual(files('stage', capture, other).status, 0);
    fixture(path.join(raw, 'hs3_crop_4k.png.provenance.json'), JSON.stringify({ source_commit: after }));
    for (const name of ['build_sky_2662_sheets.py', 'stamp_tools/picture_provenance.py', 'stamp_tools/picture_font.json', 'new_ships_identity.txt']) {
      fixture(path.join(capture, name), name);
    }
    assert.match(ok('stage', capture, other), /staged capture/);
    assert.equal(read(path.join(other, 'capture_ready.txt')).trim(), `${after} ${before} 16`);
    assert.equal(read(path.join(other, 'raw', pictures[0])), pictures[0]);
    fixture(path.join(other, 'raw', 'timing_1920x1080.json'), '{}');
    assert(!fs.existsSync(path.join(raw, 'timing_1920x1080.json')), 'timing never writes into the original capture');
    console.log('PASS sky 2662: same pin reuses complete before proof, a changed pin misses, and timing needs a successful matching capture');
  } finally {
    if (!tmp) removeTestDir(skyTmp);
  }
}

const windows = process.platform === 'win32';
const shell = windows ? 'powershell.exe' : 'pwsh';
const write = (file, text) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, text); };
function git(args, cwd) {
  const r = spawnSync('git', args, { cwd, encoding: 'utf8' });
  assert.equal(r.status, 0, `git ${args.join(' ')}: ${r.stderr}`);
  return r.stdout.trim();
}

const headScript = path.join(jobs, 'opus_job_head.ps1');
const runnerScript = path.join(jobs, '..', 'runner_common.ps1');
const psArgs = (script, args) => ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, ...args];
const psOptions = env => ({ env, encoding: 'utf8', timeout: 90000 });
function psResult(status, stdout, stderr) {
  // CI's pwsh wraps error text into a boxed, coloured layout: join it back into one line for the message checks.
  return { status, out: (stdout + '\n' + stderr).replace(/\x1b\[[0-9;]*m/g, '').replace(/\s*\n\s*\|\s*/g, ' ').replace(/\s+/g, ' ') };
}
const waitCell = new Int32Array(new SharedArrayBuffer(4));
function waitFor(test, ms) {
  const end = performance.now() + ms;
  do {
    if (test()) return true;
    Atomics.wait(waitCell, 0, 0, Math.max(0, Math.min(50, end - performance.now())));
  } while (performance.now() < end);
  return test();
}
function gone(pid) {
  if (windows) return !testPidExists(pid);
  try { process.kill(pid, 0); } catch (err) { if (err.code === 'ESRCH') return true; throw err; }
  // A killed Linux holder can be a zombie until its parent reaps it. It no longer holds the lock.
  try { return /^State:\s+Z/m.test(fs.readFileSync('/proc/' + pid + '/status', 'utf8')); }
  catch (err) { if (err.code === 'ENOENT' || err.code === 'ESRCH') return true; throw err; }
}
async function finishReset(result, ms, message) {
  let timer;
  try {
    const ended = await Promise.race([result, new Promise(resolve => { timer = setTimeout(resolve, ms); })]);
    assert(ended, message);
    return ended;
  } finally {
    clearTimeout(timer);
  }
}
function stopHolder(dir, token) {
  const pid = Number(read(path.join(dir, 'holder_' + token + '.txt')).trim().split(' ')[1]);
  assert(Number.isInteger(pid) && pid > 0, 'the lease names a holder PID');
  process.kill(pid, 'SIGKILL');
  return pid;
}
// The fixture disk sits exactly at the warm-slot threshold (disk floor + one warm slot), read from facts.json so a floor
// change moves the fixture with it.
const pcFacts = JSON.parse(fs.readFileSync(path.join(__dirname, '..', '..', '..', 'tools', 'pc', 'facts.json'), 'utf8'));
const thresholdGb = pcFacts.disk.floorGb + pcFacts.gpu.warmSlotGiB;
const projectFile = name => 'config_version=5\n\n[application]\nconfig/name="' + name + '"\n';
const largeRelative = path.join('godot', 'large.bin');
const clashPath = 'godot/project.godot', stagedPath = 'godot/base-only.txt';
const pinnedHullFile = 'assets/ships/V16_37/pin.bin', pinnedHullBytes = Buffer.from([0, 10, 13, 255]);

function makeFixture(tmp, source) {
  const vt = path.join(tmp, 'vt');
  const env = { ...process.env, PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: vt, PC_TEST_SOURCE: source, POWERSHELL_TELEMETRY_OPTOUT: '1',
    OJ_SLOT_WAIT_MINUTES: '0', PC_TEST_SPACE_FREE_MB: String(thresholdGb * 1024) };
  if (windows) env.PC_TEST_SLOT_OWNER_PID = String(process.pid);
  const attempts = [], resets = [], sleepers = [];
  function runScript(script, extra, ...args) {
    const r = spawnSync(shell, psArgs(script, args), psOptions({ ...env, ...extra }));
    if (r.error) throw r.error;
    return psResult(r.status, r.stdout, r.stderr);
  }
  const run = (extra, ...args) => runScript(headScript, extra, ...args);
  function startReset(extra, ...args) {
    let child;
    const result = new Promise((resolve, reject) => {
      child = execFile(shell, psArgs(headScript, args), psOptions({ ...env, ...extra }), (error, stdout, stderr) => {
        if (error && typeof error.code !== 'number') reject(error);
        else resolve(psResult(error ? error.code : 0, stdout, stderr));
      });
    });
    resets.push({ child, result });
    result.catch(() => {}); // A ready/lock assertion can fail before the reset is awaited.
    return result;
  }
  const attempt = (job, n, testRoot = vt) => {
    const a = path.join(testRoot, job, 'out_20261122_18000' + n + '_1');
    fs.mkdirSync(a, { recursive: true }); attempts.push([a, testRoot]); return a;
  };
  const slot = n => path.join(vt, 'slots', n);
  const holders = n => fs.existsSync(slot(n)) ? fs.readdirSync(slot(n)).filter(f => /^holder_[0-9a-f]{32}\.txt$/.test(f)) : [];
  function sleeper() {
    const child = spawn(process.execPath, ['-e', 'setTimeout(() => {}, 120000)'], { stdio: 'ignore' });
    child.on('error', () => {}); // A failed spawn is reported by the PID assertion below.
    assert(child.pid, 'the stand-in job started');
    sleepers.push(child.pid);
    return child.pid;
  }
  async function cleanup() {
    // Stop a failed race before releasing its lease or removing its tree.
    for (const { child } of resets) if (child.exitCode === null && child.signalCode === null) child.kill();
    await Promise.allSettled(resets.map(reset => reset.result));
    for (const pid of sleepers) if (!gone(pid)) killTestPid(pid, 'SIGKILL');
    for (const [a, testRoot] of attempts) {
      const receipt = path.join(a, 'slot.txt');
      if (!fs.existsSync(receipt)) continue;
      const [dir, token] = read(receipt).trim().split('|');
      const marker = path.join(dir, 'holder_' + token + '.txt');
      const owner = path.join(dir, 'owner.txt');
      // Only the current, live holder needs a tail. Releasing obsolete receipts starts pwsh for nothing.
      if (readIfPresent(owner).includes('token ' + token + '\n') && /^held /.test(readIfPresent(marker))) {
        run({ PC_TEST_HELPER_VT: testRoot }, 'slotrelease', a);
      }
    }
  }
  return { tmp, vt, source, env, attempts, attempt, slot, holders, run, runScript, startReset, sleeper, cleanup };
}

function seedSource(tmp) {
  const work = path.join(tmp, 'work');
  git(['init', '-q', '-b', 'main', work], tmp);
  write(path.join(work, 'godot', 'project.godot'), projectFile('one'));
  write(path.join(work, 'godot', '.gitignore'), '.godot/\ngen/\nassets/ships/*/\n*.import\n*.uid\n');
  write(path.join(work, 'godot', 'assets', 'ships', 'a4_props.gd'), 'extends Node\n');
  write(path.join(work, 'godot', 'assets', 'ships', 'manifest.json'), '{"ships":{}}\n');
  write(path.join(work, 'godot', pinnedHullFile), pinnedHullBytes);
  write(path.join(work, 'tools', 'recipe', 'ships', 'pilot.json'), '{"game_code":"V16_37"}\n');
  if (windows) write(path.join(work, largeRelative), Buffer.alloc(2 ** 20, 5));
  git(['add', '-A'], work);
  git(['add', '-f', 'godot/' + pinnedHullFile], work);
  git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-q', '-m', 'one'], work);
  const one = git(['rev-parse', 'HEAD'], work);
  write(path.join(work, 'godot', 'project.godot'), projectFile('two'));
  git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-qam', 'two'], work);
  const two = git(['rev-parse', 'HEAD'], work);
  let changed;
  if (windows) {
    write(path.join(work, largeRelative), Buffer.alloc(2 ** 20, 6));
    git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-qam', 'changed payload'], work);
    changed = git(['rev-parse', 'HEAD'], work);
  }

  // 2777: a sky comparison plans both pins up front, and differently named jobs keep the same local import inputs.
  git(['switch', '-qc', 'fixture-code'], work);
  const codeOnly = 'godot/probe.gd';
  write(path.join(work, codeOnly), 'extends Node\n');
  git(['add', codeOnly], work);
  git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-qm', 'code only'], work);
  const scriptPin = git(['rev-parse', 'HEAD'], work);
  git(['switch', '-q', 'main'], work);

  // 2898: Base changes the same line as the slot pin and adds a file that Git stages before reporting the clash.
  git(['switch', '-q', '-c', 'fixture-base', one], work);
  write(path.join(work, clashPath), projectFile('incoming'));
  write(path.join(work, stagedPath), 'added by the Base branch\n');
  git(['add', '-A'], work);
  git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-qm', 'conflicting Base'], work);
  const baseTip = git(['rev-parse', 'HEAD'], work);
  git(['switch', '-qc', 'fixture-bench', one], work);
  write(path.join(work, 'godot/bench/look_bench.gd'), 'bench tool fixture\n');
  write(path.join(work, 'tools/picture_font.json'), '{}\n');
  git(['add', '-A'], work);
  git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-qm', 'bench tools'], work);
  const benchPin = git(['rev-parse', 'HEAD'], work);
  git(['switch', '-q', 'main'], work);

  const source = path.join(tmp, 'source.git');
  git(['clone', '-q', '--bare', work, source], tmp);
  return { source, pins: { one, two, changed, scriptPin, baseTip, benchPin } };
}

async function stage7({ tmp, attempt, attempts, run }, { one }) {
  const shipRoot = path.join(tmp, 'stage7-vt');
  const sourceGame = path.join(shipRoot, 'build', 'godot');
  const previous = {
    'assets/ships/V16_37/V16_37.glb': 'previous ship\n',
    'assets/ships/V16_37/V16_37_damage.glb': 'previous damage\n',
    'gen/manifest.json': '{"ships":{}}\n',
    'gen/ships/V16_37.scn': 'previous scene\n',
  };
  for (const [rel, bytes] of Object.entries(previous)) write(path.join(sourceGame, rel), bytes);
  const opts = { OJ_SLOT_KIND: 'gpu', PC_TEST_HELPER_VT: shipRoot, PC_TEST_SLOT_OWNER_PID: String(process.pid) };
  const stage = (...args) => {
    const result = run(opts, ...args);
    assert.equal(result.status, 0, result.out);
    return result.out;
  };
  const job = path.join(shipRoot, 'pilot_pass', 'ship_V16_37');
  const a = path.join(job, 'out_slot_20261204_211826_1824316');
  fs.mkdirSync(a, { recursive: true });
  attempts.push([a, shipRoot]);
  stage('slot', a, 'ship', one);
  const repo = read(path.join(a, 'slot_repo.txt')).trim(), dir = path.dirname(repo);
  const ledger = () => JSON.parse(read(path.join(dir, 'write_ledger.json')));
  const at = rel => path.join(repo, 'godot', rel);
  const ship = 'assets/ships/V16_37', manifest = 'assets/ships/manifest.json';
  const glb = ship + '/V16_37.glb', damage = ship + '/V16_37_damage.glb';
  const other = 'gen/ships/other_hull.scn';
  const ownDamage = 'gen/damage/V16_37_damage.scn';
  const changedRollback = '.stage7-replaced-new/previous/edited.txt';
  const oldHull = '.stage7-replaced-new/previous/V16_37';
  const failedPin = '.stage7-replaced-new/failed/V16_37/pin.bin';
  const scopes = [ship, manifest, 'gen/manifest.json', 'gen/ships/V16_37.scn', ownDamage, other, '.stage7-replaced-*', '.stage7.lock']
    .map(rel => 'godot/' + rel).join(';');
  const mtime = fs.statSync(at(glb)).mtimeMs;
  assert.equal(ledger().head, one);
  assert.match(ledger().clean, /^[0-9a-f]{64}$/);
  stage('slotwrite', a, 'begin', 'stage7', scopes);
  const debris = at('.stage7-replaced-new/previous');
  fs.mkdirSync(debris, { recursive: true });
  fs.renameSync(at(ship), path.join(debris, 'V16_37'));
  write(at(pinnedHullFile), fs.readFileSync(at(oldHull + '/pin.bin')));
  write(at(oldHull + '/V16_37.glb.import'), 'old unique sidecar\n');
  write(at(failedPin), Buffer.from([0, 13, 10, 255]));
  const oldMap = oldHull + '/V16_37_old_map.bin', rollbackBytes = 348 * 1024 * 1024;
  write(at(oldMap), 'old map not in Git\n');
  fs.truncateSync(at(oldMap), rollbackBytes);
  const large = 201 * 1024 * 1024;
  write(at(glb), '');
  fs.truncateSync(at(glb), large);
  write(at(glb + '.import'), 'new sidecar\n');
  write(at('.stage7.lock'), '');
  write(at(manifest), '{"ships":{"V16_37":{}}}\n');
  write(at(other), read(at(manifest)));
  write(at('gen/manifest.json'), '{"ships":{"V16_37":{}}}\n');
  write(at('gen/ships/V16_37.scn'), 'new scene\n');
  write(at(ownDamage), 'generated damage scene\n');
  write(at(changedRollback), 'rollback bytes\n');
  write(at('unrelated.txt'), 'save me\n');
  // Issue 3759: once Stage 7 closes its write ledger, the queued ship_job's setup lease drops from the cold 52 GiB
  // envelope to the 12 GiB render allowance (the export and slot install are already on disk).
  const GiB = 2 ** 30, queueToken = '00000000-0000-0000-0000-000000003759', queueJob = 'ship_v16_37.bat';
  const diskLedger = path.join(shipRoot, 'queue', 'logs', 'setup_disk.json');
  fs.mkdirSync(path.join(shipRoot, 'queue', 'running'), { recursive: true });
  const leased = await reserveSetupDisk(shipRoot, { token: queueToken, job: queueJob, ownerPid: process.pid, phase: 'setup',
    plan: 'cold', attempt: 1 }, { floor: 1, readVolumes: () => new Map([['C:\\', 1000 * GiB]]) });
  assert(leased.ok, JSON.stringify(leased));
  const [lease] = JSON.parse(read(diskLedger));
  assert.equal(lease.volumes[0].remainingBytes, 52 * GiB);
  write(path.join(shipRoot, 'queue', 'running', queueJob), 'fixture');
  write(path.join(shipRoot, 'queue', 'logs', queueJob + '.status.json'),
    JSON.stringify({ status: 'running', attempt: 1, worker: { pid: lease.pid, start: lease.startTime } }));
  const queueEnv = { ...opts, PC_GPU_QUEUE_TOKEN: queueToken, PC_GPU_QUEUE_JOB: queueJob };
  // Artoo on PR 3761: the head's re-reserve marker is written first. If it cannot be written, the lease stays whole.
  const noMarker = path.join(job, 'no_such_attempt');
  const ended = run({ ...queueEnv, OJ_OUT: noMarker }, 'slotwrite', a, 'end', 'stage7');
  assert.equal(ended.status, 0, ended.out);
  assert.match(ended.out, /disk lease after_export: kept/);
  assert.equal(JSON.parse(read(diskLedger))[0].volumes[0].remainingBytes, 52 * GiB, 'no marker, no lowering');
  assert.equal(ledger().entries.find(entry => entry.path === 'godot/' + glb).size, large);
  assert.equal(ledger().entries.find(entry => entry.path === 'godot/' + damage).hash, 'deleted');
  assert(!ledger().entries.some(entry => entry.path === 'godot/' + glb + '.import'), 'live ignored sidecars are covered by rule');
  assert(ledger().entries.some(entry => entry.path === 'godot/' + oldHull + '/V16_37.glb.import'), 'rollback sidecars are not cache');
  assert(!ledger().entries.some(entry => entry.path === 'godot/unrelated.txt'));
  const out = path.join(job, 'out');
  const evidence = 'godot/' + ship + '=installed/V16_37;godot/' + manifest + '=installed_manifest.json';
  write(path.join(out, 'installed_manifest.json'), 'wrong manifest\n');
  const savedGlb = path.join(out, 'installed/V16_37/V16_37.glb');
  write(savedGlb, '');
  fs.copyFileSync(at(glb), savedGlb);
  fs.copyFileSync(at(glb + '.import'), savedGlb + '.import');
  fs.copyFileSync(at(pinnedHullFile), path.join(out, 'installed/V16_37/pin.bin'));
  const seal = () => run(opts, 'slotwrite', a, 'saved', 'stage7', out, '-Evidence', evidence);
  assert.notEqual(seal().status, 0, 'a copy with a different manifest cannot seal the ledger');
  assert.equal(ledger().receipts.length, 0);
  fs.copyFileSync(at(manifest), path.join(out, 'installed_manifest.json'));
  const sealed = seal();
  assert.equal(sealed.status, 0, sealed.out);
  const manifestReceipt = ledger().receipts.find(r => r.path === 'godot/' + manifest);
  assert.equal(manifestReceipt.writer, 'stage7');
  assert.equal(read(path.join(manifestReceipt.output, manifestReceipt.saved_path)), read(at(manifest)));
  // The same hull job rotates its whole result folder before asking for its next slot.
  const stamp = '20261204_221826_1824316';
  const archive = path.join(job, 'out_before_' + stamp);
  fs.renameSync(out, archive);
  fs.mkdirSync(out);
  assert.equal(fs.statSync(path.join(archive, 'installed/V16_37/V16_37.glb')).size, large);
  // Bytes modified after the writer was recorded remain unexplained, even if they are in a writer's scope.
  const changed = 'gen/ships/V16_37.scn';
  write(at(changed), 'later scene\n');
  write(at(changedRollback), 'later rollback edit\n');
  stage('slotrelease', a);
  const next = path.join(job, 'out_slot_' + stamp);
  fs.mkdirSync(next);
  attempts.push([next, shipRoot]);
  const reused = run({ ...queueEnv, OJ_OUT: next }, 'slot', next, 'ship', one);
  assert.equal(reused.status, 0, reused.out);
  assert.match(reused.out, /slot repo reused/);
  assert.match(reused.out, /disk lease after_checkout: DISK_OK .*"lowered":true/);
  assert.equal(JSON.parse(read(diskLedger))[0].volumes[0].remainingBytes, 28 * GiB, 'checkout done: import and export left');
  assert.match(read(path.join(next, 'disk_lowered.txt')), /^after_checkout /, 'the head will re-reserve before another checkout');
  await releaseSetupDisk(shipRoot, queueToken);
  assert.equal(read(path.join(next, 'slot_repo.txt')).trim(), repo);
  for (const [rel, bytes] of Object.entries(previous)) assert.equal(read(at(rel)), bytes, rel);
  assert.equal(fs.statSync(at(glb)).mtimeMs, mtime);
  assert.equal(read(at(manifest)), '{"ships":{}}\n');
  assert(!fs.existsSync(at(glb + '.import')), 'the pilot sidecar is not carried back onto the original hull');
  assert(!fs.existsSync(debris));
  assert(!fs.existsSync(at('.stage7.lock')));
  assert(!fs.existsSync(path.join(dir, 'hold.txt')));
  const leftovers = path.join(a, 'out_ship', 'slot_leftovers');
  assert.equal(read(path.join(leftovers, 'files/godot/unrelated.txt')), 'save me\n');
  assert.equal(read(path.join(leftovers, 'files/godot', changed)), 'later scene\n');
  assert.equal(read(path.join(leftovers, 'files/godot', other)), '{"ships":{"V16_37":{}}}\n',
    'same writer and same bytes as a saved file do not prove this exact path');
  assert.equal(read(path.join(leftovers, 'files/godot', changedRollback)), 'later rollback edit\n');
  assert.equal(read(path.join(leftovers, 'files/godot/gen/manifest.json')), '{"ships":{"V16_37":{}}}\n');
  assert(!fs.existsSync(path.join(leftovers, 'files/godot/assets/ships')));
  assert(!fs.existsSync(path.join(leftovers, 'files/godot', ownDamage)), 'the job hull generated damage scene is rebuildable');
  const savedOldHull = path.join(leftovers, 'files/godot', oldHull);
  assert.deepEqual(fs.readFileSync(at(pinnedHullFile)), pinnedHullBytes);
  assert(!fs.existsSync(path.join(savedOldHull, 'pin.bin')), 'the rollback file matching its original Git blob resets');
  assert.equal(read(path.join(savedOldHull, 'V16_37.glb')), previous[glb], 'the previous loose fleet file is saved');
  assert.equal(read(path.join(savedOldHull, 'V16_37.glb.import')), 'old unique sidecar\n');
  const savedMap = path.join(leftovers, 'files/godot', oldMap);
  assert.equal(fs.statSync(savedMap).size, rollbackBytes);
  assert.match(read(path.join(leftovers, 'leftovers.txt')), /copied [a-f0-9]{64} 364904448 godot\/\.stage7-replaced-new\/previous\/V16_37\/V16_37_old_map\.bin/);
  assert.deepEqual(fs.readFileSync(path.join(leftovers, 'files/godot', failedPin)), Buffer.from([0, 13, 10, 255]));
  assert(!fs.existsSync(at('.stage7-replaced-new')), 'saved rollback files also leave the slot');
  assert(!fs.existsSync(path.join(leftovers, 'changes.patch')), 'sealed manifest is not included in leftover patches');
  stage('slotrelease', next);
  console.log('PASS slot ledger: the whole rotated install and manifest prove the 201 MiB pilot for same-slot reuse, and 348 MiB of unique rollback is saved outside the cap');
}

function legacyStage7({ vt, attempt, attempts, run }, { one }) {
  const a = path.join(vt, 'job2851pilots', 'ship_V17_37', 'out_slot_20261204_204047_1632698');
  const next = attempt('next_legacy_ship', 2);
  const opts = { OJ_SLOT_KIND: 'gpu', PC_TEST_SLOT_OWNER_PID: String(process.pid), PC_TEST_LEFTOVER_CAP: '1024' };
  const call = (...args) => {
    const result = run(opts, ...args);
    assert.equal(result.status, 0, result.out);
    return result.out;
  };
  fs.mkdirSync(a, { recursive: true });
  attempts.push([a, vt]);
  call('slot', a, 'ship', one);
  const repo = read(path.join(a, 'slot_repo.txt')).trim();
  const backup = 'godot/.stage7-replaced-legacy/previous/V17_37/V17_37.glb';
  const manifest = 'godot/assets/ships/manifest.json';
  const bytes = Buffer.alloc(2048, 51);
  // Old helpers used the warm slot but never recorded their stage 7 writes.
  write(path.join(repo, backup), bytes);
  write(path.join(repo, manifest), '{}\n');
  call('slotrelease', a);
  assert.match(call('slot', next, 'next', one), /slot repo reused/);
  assert.equal(read(path.join(next, 'slot_repo.txt')).trim(), repo);
  assert.equal(read(path.join(repo, manifest)), '{"ships":{}}\n');
  assert(!fs.existsSync(path.join(repo, backup)) && !fs.existsSync(path.join(path.dirname(repo), 'hold.txt')));
  const saved = path.join(a, 'out_ship', 'slot_leftovers');
  assert.deepEqual(fs.readFileSync(path.join(saved, 'files', backup)), bytes);
  const patch = read(path.join(saved, 'changes.patch'));
  assert(patch.includes(manifest) && patch.includes('+{}'), 'an unledgered manifest is preserved as a patch');
  call('slotrelease', next);
  console.log('PASS slot ledger: the legacy nested ship job gets its rollback bytes and unledgered manifest patch back without a hold');
}

function stray({ vt, attempt, attempts, run }, { one, two }) {
  const opts = { OJ_SLOT_KIND: 'gpu', PC_TEST_SLOT_OWNER_PID: String(process.pid), PC_TEST_LEFTOVER_CAP: '32' };
  const call = (...args) => {
    const result = run(opts, ...args);
    assert.equal(result.status, 0, result.out);
    return result.out;
  };
  const job = path.join(vt, 'stray');
  const a = path.join(job, 'out_slot_20261204_211826_1824316');
  fs.mkdirSync(a, { recursive: true });
  attempts.push([a, vt]);
  call('slot', a, 'ship', one);
  const repo = read(path.join(a, 'slot_repo.txt')).trim(), dir = path.dirname(repo);
  const extra = 'godot/.stage7-replaced-looking/unique.bin';
  const rollback = 'godot/.stage7-replaced-hold/previous/V16_37';
  const pinned = rollback + '/pin.bin', unique = rollback + '/only-there.bin';
  const wrongPath = rollback + '/wrong-path.bin', uniqueBytes = 'rollback only\n';
  const unsealed = 'godot/unsealed.txt', missing = 'godot/missing.bin', corrupted = 'godot/corrupt.bin', verified = 'godot/verified.bin';
  call('slotwrite', a, 'begin', 'stage7', [unsealed, missing, corrupted, verified, 'godot/.stage7-replaced-hold'].join(';'));
  write(path.join(repo, unsealed), 'pending write\n');
  for (const rel of [missing, corrupted, verified]) write(path.join(repo, rel), Buffer.alloc(47, 9));
  write(path.join(repo, pinned), pinnedHullBytes);
  write(path.join(repo, unique), uniqueBytes);
  write(path.join(repo, wrongPath), pinnedHullBytes); // Same blob at a different original path is not proof.
  call('slotwrite', a, 'end', 'stage7');
  const ledgerFile = path.join(dir, 'write_ledger.json');
  const legacy = JSON.parse(read(ledgerFile));
  for (const rel of [pinned, unique, wrongPath]) legacy.entries.find(entry => entry.path === rel).rebuildable = true;
  write(ledgerFile, JSON.stringify(legacy)); // An in-flight run from the previous head trusted the whole tree.
  const out = path.join(job, 'out');
  for (const rel of [missing, corrupted, verified]) write(path.join(out, rel), Buffer.alloc(47, 9));
  call('slotwrite', a, 'saved', 'stage7', out, '-Evidence', [missing, corrupted, verified].map(rel => rel + '=' + rel).join(';'));
  const archive = path.join(job, 'out_before_20261204_221826_1824316');
  fs.renameSync(out, archive);
  fs.unlinkSync(path.join(archive, missing));
  write(path.join(archive, corrupted), Buffer.alloc(47, 1)); // Same size, different hash.
  const later = path.join(job, 'out_before_20261204_231826_1824316');
  // Neither another run's out nor a newer archive can stand in for the stamped folder, even with matching bytes.
  for (const decoy of [out, later]) {
    for (const rel of [missing, corrupted]) write(path.join(decoy, rel), Buffer.alloc(47, 9));
  }
  write(path.join(repo, extra), Buffer.alloc(47, 7));
  call('slotrelease', a);
  const next = attempt('next_stray', 2);
  call('slot', next, 'next', two);
  assert.equal(read(path.join(next, 'slot_repo.txt')).trim(), repo);
  assert(!fs.existsSync(path.join(dir, 'hold.txt')), 'verified overflow replaces the former cap hold');
  assert.equal(git(['rev-parse', 'HEAD'], repo), two);
  const store = path.join(dir, 'saved-leftovers');
  const saved = fs.readdirSync(store).filter(name => name.startsWith('overflow-'));
  assert.equal(saved.length, 1);
  const save = path.join(store, saved[0]), files = path.join(save, 'files');
  assert.equal(JSON.parse(read(path.join(save, 'source.json'))).attempt, a);
  for (const [rel, bytes] of [[extra, Buffer.alloc(47, 7)], [unique, Buffer.from(uniqueBytes)], [wrongPath, pinnedHullBytes],
    [unsealed, Buffer.from('pending write\n')], [missing, Buffer.alloc(47, 9)], [corrupted, Buffer.alloc(47, 9)]]) {
    // Neither a wrong path, a wrong hash nor a missing copy can authorize reset without a new backup.
    assert.deepEqual(fs.readFileSync(path.join(files, rel)), bytes, rel);
    assert(!fs.existsSync(path.join(repo, rel)), 'unique file was removed only after saving: ' + rel);
  }
  assert(!fs.existsSync(path.join(files, pinned)), 'only rollback bytes at the right Git path are explained');
  assert(!fs.existsSync(path.join(files, verified)), 'the exact intact copy in the stamped archive still counts');
  call('slotrelease', next);
  console.log('PASS slot ledger: unrecorded, unsealed, missing-copy and changed-copy paths need a verified overflow save');
}

function overlay({ tmp, attempt, run, runScript }, { one }) {
  const a = attempt('bench', 1);
  const opts = { LB_LEASE: a };
  const checkout = run(opts, 'slot', a, 'bench', one);
  assert.equal(checkout.status, 0, checkout.out);
  const repo = read(path.join(a, 'slot_repo.txt')).trim();
  const ledger = () => JSON.parse(read(path.join(path.dirname(repo), 'write_ledger.json')));
  const rel = 'godot/bench/look_bench.gd';
  const target = path.join(repo, rel);
  const tool = path.join(tmp, 'bench-tool'), backup = path.join(tmp, 'backup');
  write(path.join(tool, rel), 'pinned overlay\n');
  const script = path.join(jobs, '..', 'look_bench_overlay.ps1');
  const apply = mode => runScript(script, opts, mode, tool, repo, backup);
  let result = apply('stage');
  assert.equal(result.status, 0, result.out);
  assert.equal(read(target), 'pinned overlay\n');
  assert.equal(ledger().entries.find(e => e.path === rel).writer, 'bench-overlay');
  assert.equal(ledger().pending, null);
  write(target, 'unexplained later edit\n');
  result = apply('restore');
  assert.notEqual(result.status, 0, result.out);
  assert.match(result.out, /changed after staging/);
  assert.equal(read(target), 'unexplained later edit\n');
  assert(fs.existsSync(path.join(backup, rel.slice('godot/'.length) + '.absent')));
  write(target, 'pinned overlay\n');
  result = apply('restore');
  assert.equal(result.status, 0, result.out);
  assert(!fs.existsSync(target));
  assert.equal(ledger().entries.find(e => e.path === rel).hash, 'deleted');
  assert.equal(run(opts, 'slotrelease', a).status, 0);
  console.log('PASS look bench overlay records writes and will not restore over an unexplained edit');
}

function benchHook({ tmp, vt, env, attempts, attempt, run }, { benchPin, two }) {
  const extra = 'bench temporary.txt';
  const output = 'bench output.txt';
  const prior = 'already here.txt';
  const profile = path.join(tmp, 'profile');
  const testRoot = windows ? path.join(profile, 'Downloads', 'voidsworn_test') : vt;
  const opts = { PC_TEST_HELPER_VT: testRoot, OJ_SLOT_KIND: 'gpu', LB_PRE_SCOPE: [clashPath, extra].join(';') };
  const call = (...args) => {
    const result = run(opts, ...args);
    assert.equal(result.status, 0, result.out);
    return result.out;
  };
  let a, repo;
  if (windows) {
    // Run the actual batch, pinning and slot release. Stub only preflight, the watchdog's tools and rendering.
    const pc = path.join(tmp, 'tools'), testJobs = path.join(pc, 'jobs');
    for (const rel of ['jobs/look_bench.bat', 'jobs/look_bench_import.bat', 'jobs/opus_job_head.ps1',
      'jobs/slot_payloads.ps1', 'runner_common.ps1', 'look_bench_overlay.ps1', 'facts.json']) {
      write(path.join(pc, rel), fs.readFileSync(path.join(jobs, '..', rel)));
    }
    write(path.join(pc, 'capture_preflight.ps1'), `[IO.File]::WriteAllText((Join-Path $env:R '${prior}'), 'existing edit')\n`);
    write(path.join(pc, 'look_bench_compat.ps1'), 'exit 0\n');
    const bat = (file, lines) => write(file, ['@echo off', ...lines, ''].join('\r\n'));
    bat(path.join(pc, 'job_wrap.bat'), [
      'if /i "%~1"=="init" set "JW_ST=%~2\\status.txt"',
      'if /i "%~1"=="fail" set "JW_FAILED=1"',
      'if /i "%~1"=="end" if defined JW_FAILED exit /b 1',
      'if /i "%~1"=="run" if "%JW_STEP:~0,7%"=="render " (',
      `  findstr /c:"hook input" "%R%\\${clashPath.replace('/', '\\')}" > nul || exit /b 1`,
      `  if not exist "%R%\\${extra}" exit /b 1`,
      `  if not exist "%R%\\${output}" exit /b 1`,
      '  > "%JW_EXPECT%" echo {}',
      '  echo LOOK_BENCH_DONE',
      ')',
      'exit /b 0',
    ]);
    const hook = path.join(tmp, 'hook.bat'), benchHome = path.join(tmp, 'bench home');
    bat(hook, [`>> "%~1\\${clashPath.replace('/', '\\')}" echo hook input`, `> "%~1\\${extra}" echo temporary`,
      `> "%~1\\${output}" echo keep output`, 'exit /b 0']);
    const bench = path.join(testJobs, 'look_bench.bat');
    const result = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/s', '/c', `""${bench}" ${benchPin} none"`], {
      env: { ...env, ...opts, USERPROFILE: profile, TEMP: tmp, PC_RUNNER_TEST: '1', PC_TEST_MIRROR: path.join(testRoot, 'repo-mirror.git'),
        LB_HOME: benchHome, LB_PRE_RUN: hook, LB_TOOL_REF: benchPin, LB_FRESH: '', LB_QUIET: '1', LB_RUN_NAME: '',
        LB_MOMENTS: '', LB_SHEETS: '', OJ_OUT: '', OJ_REPO: '', CODEX_SLOT_ATTEMPT: '', PC_GPU_QUEUE_TOKEN: '' },
      cwd: tmp, windowsHide: true, windowsVerbatimArguments: true, encoding: 'utf8', timeout: 90000,
    });
    const leaseHome = path.join(testRoot, 'look_bench_slots');
    for (const name of fs.existsSync(leaseHome) ? fs.readdirSync(leaseHome) : []) {
      a = path.join(leaseHome, name);
      attempts.push([a, testRoot]);
    }
    assert.equal(result.status, 0, result.error || readIfPresent(path.join(benchHome, 'status.txt')) || result.stderr || result.stdout);
    assert.equal(read(path.join(benchHome, 'runs', benchPin.slice(0, 8), 'DONE.txt')).trim(), benchPin.slice(0, 8));
    repo = read(path.join(a, 'slot_repo.txt')).trim();
  } else {
    // Linux Standing runs the same real ledger calls around the hook's writes without cmd or Godot.
    a = attempt('hook_bench', 1, testRoot);
    call('slot', a, 'bench', benchPin);
    repo = read(path.join(a, 'slot_repo.txt')).trim();
    write(path.join(repo, prior), 'existing edit');
    call('slotwrite', a, 'begin', 'bench-hook', '.');
    fs.appendFileSync(path.join(repo, clashPath), 'hook input\n');
    write(path.join(repo, extra), 'temporary\n');
    write(path.join(repo, output), 'keep output\n');
    call('slotwrite', a, 'end', 'bench-hook');
    call('slotrelease', a);
  }
  const dir = path.dirname(repo);
  const ledger = JSON.parse(read(path.join(dir, 'write_ledger.json')));
  assert.equal(ledger.pending, null);
  const writes = ledger.entries.filter(entry => entry.writer === 'bench-hook');
  assert.deepEqual(writes.map(entry => entry.path).sort(), [output, extra, clashPath]);
  for (const { path: rel, hash } of writes) {
    assert.equal(hash, createHash('sha256').update(fs.readFileSync(path.join(repo, rel))).digest('hex'));
  }
  assert.equal(read(path.join(repo, prior)), 'existing edit');
  fs.unlinkSync(path.join(repo, prior)); // The fixture removes its own unrelated edit before proving hook-only reset.
  const next = attempt('next_bench', 2, testRoot);
  const reset = call('slot', next, 'next', two);
  assert(!fs.existsSync(path.join(dir, 'hold.txt')), reset);
  assert.equal(read(path.join(next, 'slot_repo.txt')).trim(), repo, reset);
  assert.equal(git(['status', '--porcelain', '--untracked-files=all'], repo), '');
  assert.equal(read(path.join(repo, clashPath)), projectFile('two'));
  assert(!fs.existsSync(path.join(repo, extra)));
  assert(!fs.existsSync(path.join(repo, output)));
  const leftovers = path.join(a, 'out_bench', 'slot_leftovers');
  assert.equal(read(path.join(leftovers, 'files', output)).trim(), 'keep output');
  assert(!fs.existsSync(path.join(leftovers, 'files', extra)), 'declared new input is rebuildable');
  assert(!fs.existsSync(path.join(leftovers, 'changes.patch')), 'declared tracked input is rebuildable');
  call('slotrelease', next);
  console.log('PASS leased look bench hook: declared inputs reset cleanly and undeclared output is saved');
}

function benchPinSwitch({ attempt, run }, { one, two }) {
  const a = attempt('bench3382', 1), b = attempt('bench3382', 2);
  const opts = { OJ_SLOT_KIND: 'gpu', PC_TEST_LEFTOVER_CAP: '', LB_PRE_SCOPE: '' };
  const call = (...args) => {
    const result = run(opts, ...args);
    assert.equal(result.status, 0, result.out);
    return result.out;
  };
  const take = (att, pin) => call('slot', att, 'bench', pin);
  const receipt = att => read(path.join(att, 'slot.txt')).trim();
  take(a, one);
  const originalLease = receipt(a);
  const repo = read(path.join(a, 'slot_repo.txt')).trim(), dir = path.dirname(repo);
  const hold = path.join(dir, 'hold.txt'), overflow = path.join(dir, 'saved-leftovers');
  const rel = 'godot/gen/bench/pilot.bin', file = path.join(repo, rel);
  const size = 216309813; // PILOTD2's reported bytes, over the actual 200 MiB results cap.
  const recordHook = () => {
    call('slotwrite', a, 'begin', 'bench-hook', '.');
    write(file, 'bench pilot\n');
    fs.truncateSync(file, size);
    write(path.join(repo, clashPath), 'temporary project edit\n');
    write(path.join(repo, 'changed-after-hook.txt'), 'hook bytes\n');
    call('slotwrite', a, 'end', 'bench-hook');
  };

  recordHook();
  write(path.join(repo, 'changed-after-hook.txt'), 'other byte\n'); // Same size, different hash.
  write(path.join(repo, 'unrecorded.txt'), 'unexplained work\n');
  const floor = { PC_TEST_SPACE_FREE_MB: String(pcFacts.disk.floorGb * 1024) };
  const switched = run({ ...opts, ...floor }, 'slot', a, 'bench', two);
  assert.equal(switched.status, 0, switched.out);
  assert.equal(receipt(a), originalLease, 'the bench still owns exactly the same lease');
  assert.equal(git(['rev-parse', 'HEAD'], repo), two);
  assert.equal(read(path.join(repo, clashPath)), projectFile('two'));
  assert(!fs.existsSync(file) && !fs.existsSync(hold) && !fs.existsSync(overflow));
  const saved = path.join(a, 'out_bench', 'slot_leftovers', 'files');
  assert(!fs.existsSync(path.join(saved, rel)), 'matching hook bytes did not need a copy');
  assert.equal(read(path.join(saved, 'changed-after-hook.txt')), 'other byte\n');
  assert.equal(read(path.join(saved, 'unrecorded.txt')), 'unexplained work\n');
  console.log('PASS 3382: a live bench switches pins after 216 MB of its own writes without a hold');

  recordHook();
  const hash = JSON.parse(read(path.join(dir, 'write_ledger.json'))).entries.find(entry => entry.path === rel).hash;
  call('slotrelease', a);
  assert.match(take(b, one), /slot overflow saved and verified/);
  assert.notEqual(receipt(b), originalLease);
  assert.equal(read(path.join(b, 'slot_repo.txt')).trim(), repo, 'the next attempt uses the same slot');
  const [archive] = fs.readdirSync(overflow).filter(name => name.startsWith('overflow-'));
  const copy = path.join(overflow, archive, 'files', rel);
  assert.equal(fs.statSync(copy).size, size);
  assert.equal(createHash('sha256').update(fs.readFileSync(copy)).digest('hex'), hash);
  assert(!fs.existsSync(file) && !fs.existsSync(hold));
  call('slotrelease', b);
  console.log('PASS 3382: the next attempt saves the same 216 MB of hook writes as verified overflow');
}

function originCase({ tmp, source, attempt, run }, { one, two }, state) {
  const originRoot = tmp;
  const origin = path.join(originRoot, 'origin.git');
  const mirror = path.join(originRoot, 'repo-mirror.git');
  git(['clone', '-q', '--bare', source, origin]);
  const originEnv = { PC_TEST_HELPER_VT: originRoot, PC_TEST_SOURCE: origin, OJ_SLOT_KIND: 'gpu',
    PC_TEST_SLOT_OWNER_PID: String(process.pid) };
  const prior = attempt('prior', 1, originRoot);
  let result = run(originEnv, 'slot', prior, 'codex', one);
  assert.equal(result.status, 0, result.out);
  const repo = read(path.join(prior, 'slot_repo.txt')).trim();
  const dir = path.dirname(repo);
  const branch = 'codex/issue-2927';
  const ref = 'refs/heads/' + branch;
  const commit = (checkout, message) =>
    git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-q', '--allow-empty', '-m', message], checkout);
  git(['switch', '-qc', branch], repo);
  commit(repo, 'slot job');
  const jobSha = git(['rev-parse', 'HEAD'], repo);
  let remoteSha;
  if (state === 'published') remoteSha = jobSha;
  if (state === 'descendant') {
    const publish = path.join(originRoot, 'publisher');
    git(['clone', '-q', '--branch', branch, repo, publish]);
    commit(publish, 'later job');
    remoteSha = git(['rev-parse', 'HEAD'], publish);
    git(['--git-dir', origin, 'fetch', '-q', publish, 'HEAD:' + ref]);
  } else if (remoteSha) {
    git(['--git-dir', origin, 'fetch', '-q', repo, 'HEAD:' + ref]);
    git(['--git-dir', origin, 'update-ref', 'refs/heads/board/pc-out-old', jobSha]);
  }
  assert.equal(git(['--git-dir', mirror, 'for-each-ref', ref]), '', 'mirror has not seen the branch');
  assert.equal(run(originEnv, 'slotrelease', prior).status, 0);
  if (state === 'unavailable') fs.renameSync(origin, path.join(originRoot, 'offline.git'));

  const next = attempt('next', 2, originRoot);
  result = run(originEnv, 'slot', next, 'next', two);
  const marker = path.join(dir, 'hold.txt');
  if (state === 'unpushed') {
    assert.equal(result.status, 0, result.out);
    assert.notEqual(read(path.join(next, 'slot_repo.txt')).trim(), repo, 'the claimant skips the held slot');
    const note = read(marker);
    assert(note.includes(ref + ' at ' + jobSha + ', not found after checking origin'), note);
    assert.equal(git(['rev-parse', 'HEAD'], repo), jobSha, 'unpublished work stays checked out');
  } else {
    assert(!fs.existsSync(marker), result.out);
    assert(!fs.existsSync(path.join(dir, 'hold_recovery.json')));
    assert(!fs.existsSync(path.join(prior, 'out_codex', 'slot_leftovers')));
    if (state === 'unavailable') {
      assert.notEqual(result.status, 0, result.out);
      assert.match(result.out, /could not check origin/);
      assert.equal(git(['rev-parse', 'HEAD'], repo), jobSha, 'failed origin check keeps the checkout');
    } else {
      assert.equal(result.status, 0, result.out);
      assert.equal(read(path.join(next, 'slot_repo.txt')).trim(), repo, 'the published commit does not block reuse');
      assert.equal(git(['rev-parse', 'HEAD'], repo), two);
      assert.equal(git(['--git-dir', mirror, 'rev-parse', ref]), remoteSha);
      assert.equal(git(['--git-dir', mirror, 'for-each-ref', 'refs/heads/board/pc-out-old']), '', 'legacy relay refs stay out of the slot fetch');
    }
  }
  if (result.status === 0) assert.equal(run(originEnv, 'slotrelease', next).status, 0);
  assert.match(read(path.join(dir, 'owner.txt')), /^released /m, 'the slot lease was released');
  console.log('PASS slot origin check: ' + state);
}

function pullHeadSlot({ tmp, source, attempt, run }, { one, two }) {
  const commit = (checkout, message) => {
    git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-q', '--allow-empty', '-m', message], checkout);
    return git(['rev-parse', 'HEAD'], checkout);
  };
  const makeWrapper = (dir, name, winBody, unixBody) => {
    const file = path.join(dir, name + (windows ? '.cmd' : '.sh'));
    write(file, windows ? `@echo off\r\n${winBody}\r\n` : `#!/bin/sh\n${unixBody}\n`);
    if (!windows) fs.chmodSync(file, 0o755);
    return file;
  };
  const makeRoot = name => {
    const rootDir = path.join(tmp, name);
    const origin = path.join(rootDir, 'origin.git');
    const mirror = path.join(rootDir, 'repo-mirror.git');
    fs.mkdirSync(rootDir, { recursive: true });
    git(['clone', '-q', '--bare', source, origin]);
    const env = {
      PC_RUNNER_TEST: '1',
      PC_TEST_HELPER: '1',
      PC_TEST_HELPER_VT: rootDir,
      PC_TEST_SOURCE: origin,
      PC_TEST_MIRROR: mirror,
      OJ_SLOT_KIND: 'gpu',
      PC_TEST_SLOT_OWNER_PID: String(process.pid),
    };
    return { rootDir, origin, mirror, env };
  };

  // 1. Detached slot at a commit only reachable from refs/pull/7/head is staged, verified, and cached as refs/slot-pr-head/<sha>.
  {
    const { rootDir, origin, mirror, env } = makeRoot('pr-head-ok');
    const prior = attempt('prior', 1, rootDir);
    let result = run(env, 'slot', prior, 'codex', one);
    assert.equal(result.status, 0, result.out);
    const repo = read(path.join(prior, 'slot_repo.txt')).trim();
    const dir = path.dirname(repo);
    const prAnc = commit(repo, 'pr ancestor');
    const prTip = commit(repo, 'pr head');
    git(['--git-dir', origin, 'fetch', '-q', repo, `${prTip}:refs/pull/7/head`]);
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-head/${prTip}`]), '', 'mirror starts without slot-pr-head ref');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-stage/${prTip}`]), '', 'mirror starts without slot-pr-stage ref');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-published/${prTip}`]), '', 'mirror starts without slot-published ref');
    assert.equal(run(env, 'slotrelease', prior).status, 0);

    const next = attempt('next', 2, rootDir);
    result = run(env, 'slot', next, 'next', two);
    assert.equal(result.status, 0, result.out);
    assert.equal(read(path.join(next, 'slot_repo.txt')).trim(), repo, 'squash-merged PR head slot is reused without a hold');
    assert(!fs.existsSync(path.join(dir, 'hold.txt')), result.out);
    assert.equal(git(['rev-parse', 'HEAD'], repo), two);
    assert.equal(git(['--git-dir', mirror, 'rev-parse', `refs/slot-pr-head/${prTip}`]), prTip, 'mirror gains refs/slot-pr-head/<sha>');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-stage/${prTip}`]), '', 'staging ref is deleted after promotion');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-published/${prTip}`]), '', 'PR head is not stored under refs/slot-published');
    assert.equal(run(env, 'slotrelease', next).status, 0);

    // Later checks pass locally via refs/slot-pr-head/<sha> even when origin is offline.
    git(['-C', repo, 'checkout', '-q', '--detach', prTip]);
    const offline = path.join(rootDir, 'offline.git');
    fs.renameSync(origin, offline);
    const localReuse = attempt('local-reuse', 3, rootDir);
    result = run(env, 'slot', localReuse, 'local', two);
    assert.equal(result.status, 0, result.out);
    assert.equal(read(path.join(localReuse, 'slot_repo.txt')).trim(), repo, 'cached refs/slot-pr-head/<sha> passes locally');
    assert.equal(git(['rev-parse', 'HEAD'], repo), two);
    assert.equal(run(env, 'slotrelease', localReuse).status, 0);
    fs.renameSync(offline, origin);

    // Parent A of cached tip B still stays kept even though refs/slot-pr-head/<B> is in the same mirror.
    git(['-C', repo, 'checkout', '-q', '--detach', prAnc]);
    const afterCached = attempt('after-cached', 4, rootDir);
    result = run(env, 'slot', afterCached, 'aftercached', two);
    assert.equal(result.status, 0, result.out);
    assert.notEqual(read(path.join(afterCached, 'slot_repo.txt')).trim(), repo, 'ancestor of cached PR head stays kept');
    const note = read(path.join(dir, 'hold.txt'));
    assert(note.includes(`HEAD at ${prAnc}, not found after checking origin`), note);
    assert.equal(git(['rev-parse', 'HEAD'], repo), prAnc);
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-head/${prAnc}`]), '');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-published/${prAnc}`]), '');
    assert.equal(run(env, 'slotrelease', afterCached).status, 0);
  }

  // 2. Nothing else counts: PR ancestor, refs/voidsworn/published/* local receipt, squashed tree on main, or unpublished commit.
  {
    const { rootDir, origin, mirror, env } = makeRoot('pr-head-negative');
    const prior = attempt('prior', 1, rootDir);
    let result = run(env, 'slot', prior, 'codex', one);
    assert.equal(result.status, 0, result.out);
    const repo = read(path.join(prior, 'slot_repo.txt')).trim();
    const dir = path.dirname(repo);
    write(path.join(repo, 'squash_same_tree.txt'), 'same tree content\n');
    git(['add', 'squash_same_tree.txt'], repo);
    const anc = commit(repo, 'pr ancestor commit');
    const tip = commit(repo, 'pr head tip');
    git(['--git-dir', origin, 'fetch', '-q', repo, `${tip}:refs/pull/7/head`]);
    // Put a squashed copy with the exact same tree as anc onto origin's main branch.
    const squashWork = path.join(rootDir, 'squash-work');
    git(['clone', '-q', origin, squashWork]);
    write(path.join(squashWork, 'squash_same_tree.txt'), 'same tree content\n');
    git(['add', 'squash_same_tree.txt'], squashWork);
    const squashed = commit(squashWork, 'squashed PR onto main');
    git(['--git-dir', origin, 'fetch', '-q', squashWork, `${squashed}:refs/heads/main`]);
    // Also place a local-only receipt under refs/voidsworn/published/* in the mirror.
    git(['--git-dir', mirror, 'fetch', '-q', repo, `${anc}:refs/voidsworn/published/${anc}`]);
    git(['-C', repo, 'checkout', '-q', '--detach', anc]);
    assert.equal(run(env, 'slotrelease', prior).status, 0);

    const next = attempt('next', 2, rootDir);
    result = run(env, 'slot', next, 'next', two);
    assert.equal(result.status, 0, result.out);
    assert.notEqual(read(path.join(next, 'slot_repo.txt')).trim(), repo, 'ancestor / local receipt / squashed tree stays held');
    const note = read(path.join(dir, 'hold.txt'));
    assert(note.includes(`HEAD at ${anc}, not found after checking origin`), note);
    assert.equal(git(['rev-parse', 'HEAD'], repo), anc);
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-head/${anc}`]), '');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-published/${anc}`]), '');
    assert.equal(run(env, 'slotrelease', next).status, 0);
  }

  // 3. Unpublished local commit stays kept even when origin has refs/pull/7/head for another commit.
  {
    const { rootDir, origin, mirror, env } = makeRoot('pr-head-unpublished');
    const prior = attempt('prior', 1, rootDir);
    let result = run(env, 'slot', prior, 'codex', one);
    assert.equal(result.status, 0, result.out);
    const repo = read(path.join(prior, 'slot_repo.txt')).trim();
    const dir = path.dirname(repo);
    git(['--git-dir', origin, 'update-ref', 'refs/pull/7/head', one]);
    const localOnly = commit(repo, 'unpublished local commit');
    assert.equal(run(env, 'slotrelease', prior).status, 0);

    const next = attempt('next', 2, rootDir);
    result = run(env, 'slot', next, 'next', two);
    assert.equal(result.status, 0, result.out);
    assert.notEqual(read(path.join(next, 'slot_repo.txt')).trim(), repo, 'unpublished commit keeps the slot');
    const note = read(path.join(dir, 'hold.txt'));
    assert(note.includes(`HEAD at ${localOnly}, not found after checking origin`), note);
    assert.equal(git(['rev-parse', 'HEAD'], repo), localOnly);
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-head/${localOnly}`]), '');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-published/${localOnly}`]), '');
    assert.equal(run(env, 'slotrelease', next).status, 0);
  }

  // 4. ls-remote failure, timeout, and staging ref delete failure all fail closed, keep the slot, and log why.
  {
    const { rootDir, origin, mirror, env } = makeRoot('pr-head-fail');
    const prior = attempt('prior', 1, rootDir);
    let result = run(env, 'slot', prior, 'codex', one);
    assert.equal(result.status, 0, result.out);
    const repo = read(path.join(prior, 'slot_repo.txt')).trim();
    const dir = path.dirname(repo);
    const prTip = commit(repo, 'pr head fail test');
    git(['--git-dir', origin, 'fetch', '-q', repo, `${prTip}:refs/pull/7/head`]);
    assert.equal(run(env, 'slotrelease', prior).status, 0);

    const failGit = makeWrapper(rootDir, 'fail-git',
      'echo fatal: simulated pull ls-remote failure 1>&2\r\nexit /b 128',
      'echo "fatal: simulated pull ls-remote failure" >&2\nexit 128');
    const failAttempt = attempt('lsfail', 2, rootDir);
    result = run({ ...env, PC_TEST_PULL_GIT: failGit }, 'slot', failAttempt, 'next', two);
    assert.notEqual(result.status, 0, result.out);
    assert.match(result.out, /could not check origin pull heads/, result.out);
    assert.match(result.out, /simulated pull ls-remote failure/, result.out);
    assert(!fs.existsSync(path.join(dir, 'hold.txt')), 'ls-remote failure does not create a hold');
    assert.equal(git(['rev-parse', 'HEAD'], repo), prTip, 'ls-remote failure keeps the slot');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-head/${prTip}`]), '');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-stage/${prTip}`]), '');

    const hangGit = makeWrapper(rootDir, 'hang-git',
      `"${process.execPath}" -e "setTimeout(function(){}, 30000)"`,
      'sleep 30');
    const timeoutAttempt = attempt('lstimeout', 3, rootDir);
    result = run({ ...env, PC_TEST_PULL_GIT: hangGit, PC_TEST_PULL_LS_REMOTE_SECONDS: '1' }, 'slot', timeoutAttempt, 'next', two);
    assert.notEqual(result.status, 0, result.out);
    assert.match(result.out, /could not check origin pull heads/, result.out);
    assert.match(result.out, /ran past 1 s/, result.out);
    assert(!fs.existsSync(path.join(dir, 'hold.txt')), 'ls-remote timeout does not create a hold');
    assert.equal(git(['rev-parse', 'HEAD'], repo), prTip, 'ls-remote timeout keeps the slot');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-head/${prTip}`]), '');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-stage/${prTip}`]), '');

    // Staging ref delete failure is checked, logged, and fails closed without writing a trusted ref.
    const stageLock = path.join(mirror, 'refs', 'slot-pr-stage', `${prTip}.lock`);
    write(stageLock, 'locked\n');
    try {
      const delFailAttempt = attempt('delfail', 4, rootDir);
      result = run(env, 'slot', delFailAttempt, 'next', two);
      assert.notEqual(result.status, 0, result.out);
      assert.match(result.out, new RegExp(`slot pull-head ref delete failed for refs/slot-pr-stage/${prTip}`), result.out);
      assert.match(result.out, /could not clear staging ref/, result.out);
      assert(!fs.existsSync(path.join(dir, 'hold.txt')), 'staging delete failure does not create a hold');
      assert.equal(git(['rev-parse', 'HEAD'], repo), prTip, 'staging delete failure keeps the slot');
      assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-head/${prTip}`]), '');
    } finally {
      fs.rmSync(stageLock, { force: true });
    }
  }

  // 5. Moved head: remote PR head moves between ls-remote and fetch; no trusted ref is written, staging ref is cleaned, slot stays kept.
  {
    const { rootDir, origin, mirror, env } = makeRoot('pr-head-moved');
    const prior = attempt('prior', 1, rootDir);
    let result = run(env, 'slot', prior, 'codex', one);
    assert.equal(result.status, 0, result.out);
    const repo = read(path.join(prior, 'slot_repo.txt')).trim();
    const dir = path.dirname(repo);
    const prOld = commit(repo, 'pr head before move');
    git(['--git-dir', origin, 'fetch', '-q', repo, `${prOld}:refs/pull/7/head`]);
    const otherWork = path.join(rootDir, 'moved-work');
    git(['clone', '-q', origin, otherWork]);
    git(['-C', otherWork, 'checkout', '-q', '--detach', one]);
    const prNew = commit(otherWork, 'pr head after move');
    git(['--git-dir', origin, 'fetch', '-q', otherWork, `${prNew}:refs/test-moved/new`]);
    assert.equal(run(env, 'slotrelease', prior).status, 0);

    const moveHelper = path.join(rootDir, 'move-head.js');
    write(moveHelper, [
      "const { spawnSync } = require('child_process');",
      "const r = spawnSync('git', process.argv.slice(2), { encoding: 'utf8' });",
      "if (r.stdout) process.stdout.write(r.stdout);",
      "if (r.stderr) process.stderr.write(r.stderr);",
      "if (r.status === 0) {",
      `  const u = spawnSync('git', ['--git-dir', ${JSON.stringify(origin)}, 'update-ref', 'refs/pull/7/head', ${JSON.stringify(prNew)}], { encoding: 'utf8' });`,
      "  if (u.status !== 0) { if (u.stderr) process.stderr.write(u.stderr); process.exit(u.status || 1); }",
      "}",
      "process.exit(r.status === null ? 1 : r.status);",
      "",
    ].join('\n'));
    const moveGit = makeWrapper(rootDir, 'move-git',
      `"${process.execPath}" "${moveHelper}" %*`,
      `exec "${process.execPath}" "${moveHelper}" "$@"`);

    const next = attempt('moved', 2, rootDir);
    result = run({ ...env, PC_TEST_PULL_GIT: moveGit }, 'slot', next, 'next', two);
    assert.equal(result.status, 0, result.out);
    assert.equal(git(['--git-dir', origin, 'rev-parse', 'refs/pull/7/head']), prNew, 'remote PR head moved between ls-remote and fetch');
    assert.notEqual(read(path.join(next, 'slot_repo.txt')).trim(), repo, 'moved PR head keeps the slot');
    const note = read(path.join(dir, 'hold.txt'));
    assert(note.includes(`HEAD at ${prOld}, not found after checking origin`), note);
    assert.match(result.out, new RegExp(`slot pull-head mismatch for refs/pull/7/head: expected ${prOld}, fetched ${prNew}`), result.out);
    assert.equal(git(['rev-parse', 'HEAD'], repo), prOld, 'moved PR head leaves slot commit untouched');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-head/${prOld}`]), '', 'moved PR head leaves no trusted ref for old sha');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-head/${prNew}`]), '', 'moved PR head leaves no trusted ref for new sha');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-stage/${prOld}`]), '', 'moved PR head cleans up staging ref');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-published/${prOld}`]), '', 'moved PR head leaves no slot-published ref');
    assert.equal(run(env, 'slotrelease', next).status, 0);
  }

  // 6. Quarantine twin (Assert-QuarantinePublished / slotquarantinetrim): dry-run, fail-closed, live, and ancestor refusal.
  {
    const { rootDir, origin, mirror, env } = makeRoot('pr-head-quarantine');
    const qEnv = { ...env, PC_TEST_COMMAND_LINES: '' };
    const work = path.join(rootDir, 'builder');
    git(['clone', '-q', origin, work]);
    const prAnc = commit(work, 'quarantine pr ancestor');
    const prHead = commit(work, 'quarantine pr head');
    git(['--git-dir', origin, 'fetch', '-q', work, `${prHead}:refs/pull/7/head`]);
    git(['clone', '-q', '--bare', origin, mirror]);
    // Keep refs/pull out of mirror (same as normal mirror fetch of refs/heads and refs/tags only).
    const mirrorPulls = git(['--git-dir', mirror, 'for-each-ref', '--format=%(refname)', 'refs/pull']);
    for (const ref of mirrorPulls.split(/\r?\n/).filter(Boolean)) git(['--git-dir', mirror, 'update-ref', '-d', ref]);

    const slotDir = path.join(rootDir, 'slots', 'slot_gpu_1');
    const makeQuarantine = (id, targetSha) => {
      const archive = path.join(slotDir, 'saved-leftovers', id);
      const qRepo = path.join(archive, 'original_repo');
      fs.mkdirSync(archive, { recursive: true });
      write(path.join(archive, 'released_hold.txt'), 'released fixture\n');
      git(['clone', '-q', '--local', mirror, qRepo]);
      git(['-C', qRepo, 'fetch', '-q', origin, 'refs/pull/7/head']);
      git(['-C', qRepo, 'checkout', '-q', '--detach', targetSha]);
      return archive;
    };
    const idHead = '1'.repeat(32);
    const idAnc = '2'.repeat(32);
    const archiveHead = makeQuarantine(idHead, prHead);
    const archiveAnc = makeQuarantine(idAnc, prAnc);
    const futureIso = new Date(Date.now() + 48 * 3600 * 1000).toISOString();

    // Dry-run confirms exact PR head without writing refs/slot-pr-head/<sha> to mirror.
    let result = run(qEnv, 'slotquarantinetrim', 'slot_gpu_1', idHead, 'dry', futureIso);
    assert.equal(result.status, 0, result.out);
    assert.match(result.out, new RegExp(`would save and verify quarantined slot:.*HEAD ${prHead} confirmed on GitHub`), result.out);
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-head/${prHead}`]), '', 'dry-run does not mutate mirror');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-stage/${prHead}`]), '', 'dry-run leaves no staging ref');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-published/${prHead}`]), '', 'dry-run leaves no slot-published ref');
    assert(fs.existsSync(archiveHead), 'dry-run keeps quarantine folder');

    // ls-remote failure fails closed and keeps the quarantined slot.
    const failGit = makeWrapper(rootDir, 'q-fail-git',
      'echo fatal: quarantine pull check failed 1>&2\r\nexit /b 128',
      'echo "fatal: quarantine pull check failed" >&2\nexit 128');
    result = run({ ...qEnv, PC_TEST_PULL_GIT: failGit }, 'slotquarantinetrim', 'slot_gpu_1', idHead, 'live', futureIso);
    assert.equal(result.status, 0, result.out);
    assert.match(result.out, /kept quarantined slot slot_gpu_1\/1{32}.*quarantine pull check failed/, result.out);
    assert(fs.existsSync(archiveHead), 'failed ls-remote keeps quarantine folder');

    // Live run confirms exact PR head, stages + caches refs/slot-pr-head/<sha>, and trims quarantine.
    result = run(qEnv, 'slotquarantinetrim', 'slot_gpu_1', idHead, 'live', futureIso);
    assert.equal(result.status, 0, result.out);
    assert.match(result.out, new RegExp(`removed .*HEAD ${prHead} on GitHub`), result.out);
    assert(!fs.existsSync(archiveHead), 'live trim removed verified quarantine');
    assert.equal(git(['--git-dir', mirror, 'rev-parse', `refs/slot-pr-head/${prHead}`]), prHead, 'live quarantine trim caches refs/slot-pr-head/<sha>');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-pr-stage/${prHead}`]), '', 'live quarantine trim cleans up staging ref');
    assert.equal(git(['--git-dir', mirror, 'for-each-ref', `refs/slot-published/${prHead}`]), '', 'live quarantine trim does not write refs/slot-published');

    // Ancestor of refs/pull/7/head is NOT confirmed even after refs/slot-pr-head/<prHead> exists in mirror.
    result = run(qEnv, 'slotquarantinetrim', 'slot_gpu_1', idAnc, 'dry', futureIso);
    assert.equal(result.status, 0, result.out);
    assert.match(result.out, new RegExp(`kept quarantined slot slot_gpu_1/2{32}.*checkout commit ${prAnc} is not confirmed on GitHub`), result.out);
    assert(fs.existsSync(archiveAnc), 'PR ancestor quarantine stays kept');
  }

  console.log('PASS 3423 pull head slot: refs/pull/7/head staged, verified and cached as refs/slot-pr-head/<sha>; cached-tip ancestor, moved head, local receipt, squashed tree, unpublished commit, and ls-remote or delete failure keep the slot');
}

function quarantineRecovery({ tmp, source, run, runScript }, { two }) {
  const rootDir = path.join(tmp, 'quarantine-3657');
  const origin = path.join(rootDir, 'origin.git');
  const mirror = path.join(rootDir, 'repo-mirror.git');
  const relayWork = path.join(rootDir, 'relay-work');
  const relayRemote = path.join(rootDir, 'relay-source.git');
  const relayMirror = path.join(rootDir, 'relay2-mirror.git');
  fs.mkdirSync(rootDir, { recursive: true });
  git(['clone', '-q', '--bare', source, origin]);

  // Advance origin/main with a tracked ship asset while keeping quarantined original_repo at published ancestor `two`.
  const mainWork = path.join(rootDir, 'main-work');
  const mainOnlyRel = 'godot/assets/ships/V16_37/main_only.glb';
  const mainOnlyBytes = Buffer.from('main tracked ship bytes\n');
  git(['clone', '-q', origin, mainWork]);
  write(path.join(mainWork, mainOnlyRel), mainOnlyBytes);
  git(['add', '-f', mainOnlyRel], mainWork);
  git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-q', '-m', 'add main ship'], mainWork);
  git(['push', '-q', origin, 'HEAD:refs/heads/main'], mainWork);
  git(['clone', '-q', '--bare', origin, mirror]);

  const qEnv = {
    PC_RUNNER_TEST: '1',
    PC_TEST_HELPER: '1',
    PC_TEST_HELPER_VT: rootDir,
    PC_TEST_SOURCE: origin,
    PC_TEST_MIRROR: mirror,
    PC_TEST_RELAY2_SOURCE: relayRemote,
    PC_TEST_COMMAND_LINES: '',
    OJ_SLOT_KIND: 'gpu',
    PC_TEST_SLOT_OWNER_PID: String(process.pid),
  };

  // Seed build/ copies for recovery verification.
  const installedRel = 'godot/assets/ships/V16_37/installed.glb';
  const installedBytes = Buffer.from('installed hull v1\n');
  const sameSizeRel = 'godot/assets/ships/V16_37/same_size_diff.glb';
  const buildSameSizeBytes = Buffer.from('BUILD_BYTES_1234\n');
  const localSameSizeBytes = Buffer.from('LOCAL_BYTES_9876\n');
  write(path.join(rootDir, 'build', installedRel), installedBytes);
  write(path.join(rootDir, 'build', sameSizeRel), buildSameSizeBytes);

  // 1. Quarantined slot checkout with unmatched ship/gen files plus build/- and main-identical files.
  const id = 'a'.repeat(32);
  const archive = path.join(rootDir, 'slots', 'slot_gpu_1', 'saved-leftovers', id);
  const qRepo = path.join(archive, 'original_repo');
  fs.mkdirSync(archive, { recursive: true });
  write(path.join(archive, 'released_hold.txt'), 'released fixture\n');
  git(['clone', '-q', '--local', mirror, qRepo]);
  git(['-C', qRepo, 'checkout', '-q', '--detach', two]);

  const unmatchedShipRel = 'godot/assets/ships/V16_37/unmatched_ship.glb';
  const unmatchedShipBytes = Buffer.from('unmatched ship artifact\n');
  const unmatchedGenRel = 'godot/gen/ships/unmatched_gen.scn';
  const unmatchedGenBytes = Buffer.from('unmatched gen scene\n');
  const manifestBakRel = 'godot/assets/ships/manifest.json.bak_main';
  write(path.join(qRepo, unmatchedShipRel), unmatchedShipBytes);
  write(path.join(qRepo, unmatchedGenRel), unmatchedGenBytes);
  write(path.join(qRepo, sameSizeRel), localSameSizeBytes);
  write(path.join(qRepo, installedRel), installedBytes);
  write(path.join(qRepo, mainOnlyRel), mainOnlyBytes);
  write(path.join(qRepo, manifestBakRel), '{"ships":{}}\n');

  const futureIso = new Date(Date.now() + 48 * 3600 * 1000).toISOString();
  const savesRoot = path.join(rootDir, 'board', 'saved_slot_leftovers');

  // Dry mode: must NOT throw Looked, must report would save and verify, must keep quarantine and write no save.
  let result = run(qEnv, 'slotquarantinetrim', 'slot_gpu_1', id, 'dry', futureIso);
  assert.equal(result.status, 0, result.out);
  assert(!/Looked/i.test(result.out), 'dry quarantine trim must not hit Looked error: ' + result.out);
  assert(!/kept quarantined slot/i.test(result.out), 'dry quarantine trim must not keep valid quarantine: ' + result.out);
  assert.match(result.out, new RegExp(`would save and verify quarantined slot:.*HEAD ${two} confirmed on GitHub`), result.out);
  assert(fs.existsSync(archive), 'dry mode keeps quarantine folder');
  assert(!fs.existsSync(savesRoot), 'dry mode does not create board/saved_slot_leftovers');

  // Live mode: must save and verify unmatched ship/gen files while skipping build/- and main-identical copies.
  result = run(qEnv, 'slotquarantinetrim', 'slot_gpu_1', id, 'live', futureIso);
  assert.equal(result.status, 0, result.out);
  assert(!/Looked/i.test(result.out), 'live quarantine trim must not hit Looked error: ' + result.out);
  assert.match(result.out, new RegExp(`removed .*HEAD ${two} on GitHub`), result.out);
  assert.match(result.out, /slot quarantine freed bytes: [1-9][0-9]*/, result.out);
  assert(!fs.existsSync(archive), 'live mode removes verified quarantine folder');

  const savedDirs = fs.readdirSync(savesRoot);
  assert.equal(savedDirs.length, 1, 'exactly one quarantine leftover save directory');
  const savedDir = path.join(savesRoot, savedDirs[0]);
  assert.deepEqual(fs.readFileSync(path.join(savedDir, 'files', unmatchedShipRel)), unmatchedShipBytes, 'unmatched ship file saved and verified');
  assert.deepEqual(fs.readFileSync(path.join(savedDir, 'files', unmatchedGenRel)), unmatchedGenBytes, 'unmatched gen file saved and verified');
  assert.deepEqual(fs.readFileSync(path.join(savedDir, 'files', sameSizeRel)), localSameSizeBytes, 'same-size differing ship file saved and verified');
  assert(fs.existsSync(path.join(savedDir, 'quarantine', 'released_hold.txt')), 'quarantine evidence preserved');
  assert(!fs.existsSync(path.join(savedDir, 'files', installedRel)), 'build-identical ship file recognized as explained');
  assert(!fs.existsSync(path.join(savedDir, 'files', mainOnlyRel)), 'main-identical ship file recognized as explained');
  assert(!fs.existsSync(path.join(savedDir, 'files', manifestBakRel)), 'main-identical manifest backup recognized as explained');

  // 2. Direct Set-StrictMode -Version Latest proof for New-SlotRelayProbe, Test-SlotRecoveryRelayCopy, and Test-SlotRecoveryCopy.
  const attemptDir = path.join(rootDir, 'job3657', 'out_20261211_100001_1');
  const slotDir = path.join(rootDir, 'slots', 'slot_gpu_2');
  const relayRef = 'pc-out-job3657';
  const relayTree = path.basename(attemptDir);
  const relayedRel1 = 'godot/assets/ships/V16_37/relayed_one.glb';
  const relayedRel2 = 'godot/assets/ships/V16_37/relayed_two.glb';
  const relayedWrongRel = 'godot/assets/ships/V16_37/relayed_wrong.glb';
  const relayedBytes1 = Buffer.from('confirmed relay payload one\n');
  const relayedBytes2 = Buffer.from('confirmed relay payload two\n');
  const relayedRemoteWrongBytes = Buffer.from('REMOTE_WRONG_1234\n');
  const relayedLocalWrongBytes = Buffer.from('LOCAL_WRONG_98765\n');
  assert.equal(relayedRemoteWrongBytes.length, relayedLocalWrongBytes.length);

  fs.mkdirSync(attemptDir, { recursive: true });
  write(path.join(attemptDir, 'relay_receipt.txt'), `relay2/${relayRef} ${relayTree}\n`);
  write(path.join(slotDir, 'last_use.txt'), `attempt ${attemptDir}\nname new\n`);

  git(['init', '-q', '-b', relayRef, relayWork], rootDir);
  const relayFilesRoot = path.join(relayWork, relayTree, 'out_new', 'slot_leftovers', 'files');
  write(path.join(relayFilesRoot, relayedRel1), relayedBytes1);
  write(path.join(relayFilesRoot, relayedRel2), relayedBytes2);
  write(path.join(relayFilesRoot, relayedWrongRel), relayedRemoteWrongBytes);
  git(['-c', 'core.autocrlf=false', 'add', '.'], relayWork);
  git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-qm', 'seed relay leftovers'], relayWork);
  git(['clone', '-q', '--bare', relayWork, relayRemote], rootDir);
  git(['clone', '-q', '--mirror', relayRemote, relayMirror], rootDir);

  const probeDir = path.join(rootDir, 'probe_files');
  const fUnmatched = path.join(probeDir, 'unmatched.glb');
  const fRelayed1 = path.join(probeDir, 'relayed_one.glb');
  const fRelayed2 = path.join(probeDir, 'relayed_two.glb');
  const fWrong = path.join(probeDir, 'relayed_wrong.glb');
  const fInstalled = path.join(probeDir, 'installed.glb');
  const fMain = path.join(probeDir, 'main_only.glb');
  write(fUnmatched, unmatchedShipBytes);
  write(fRelayed1, relayedBytes1);
  write(fRelayed2, relayedBytes2);
  write(fWrong, relayedLocalWrongBytes);
  write(fInstalled, installedBytes);
  write(fMain, mainOnlyBytes);

  // Load real functions from opus_job_head.ps1 without running switch ($Action), then enable Set-StrictMode -Version Latest.
  const headText = fs.readFileSync(headScript, 'utf8');
  const switchIdx = headText.search(/\r?\nswitch \(\$Action\) \{/);
  assert(switchIdx > 0, 'found switch ($Action) in opus_job_head.ps1');
  const headLibPath = path.join(rootDir, 'opus_job_head_lib.ps1');
  const escapedJobsDir = jobs.replace(/'/g, "''");
  fs.writeFileSync(headLibPath, headText.slice(0, switchIdx).replace(/\$PSScriptRoot/g, `'${escapedJobsDir}'`) + '\n');

  const strictHarness = path.join(rootDir, 'strict_probe_test.ps1');
  const psLit = s => `'${s.replace(/'/g, "''")}'`;
  write(strictHarness, [
    `$ErrorActionPreference = 'Stop'`,
    `. ${psLit(headLibPath)} live`,
    `Set-StrictMode -Version Latest`,
    `function Assert-Eq($actual, $expected, $label) { if ($actual -ne $expected) { throw "ASSERT FAILED ($label): expected '$expected', got '$actual'" } }`,
    `# pwsh 7.x ConditionalWeakTable implements IEnumerable: Get-SlotRelayProbeTable must never unroll to $null when empty`,
    `$tbl0 = Get-SlotRelayProbeTable`,
    `if (-not ($tbl0 -is [Runtime.CompilerServices.ConditionalWeakTable[object,object]])) { throw 'empty Get-SlotRelayProbeTable returned null or wrong type' }`,
    `$fUnmatched = Get-Item -LiteralPath ${psLit(fUnmatched)} -Force`,
    `$fRelayed1 = Get-Item -LiteralPath ${psLit(fRelayed1)} -Force`,
    `$fRelayed2 = Get-Item -LiteralPath ${psLit(fRelayed2)} -Force`,
    `$fWrong = Get-Item -LiteralPath ${psLit(fWrong)} -Force`,
    `$fInstalled = Get-Item -LiteralPath ${psLit(fInstalled)} -Force`,
    `$fMain = Get-Item -LiteralPath ${psLit(fMain)} -Force`,
    `# Guard null, non-hashtable, and incomplete probe hashtables under StrictMode`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fUnmatched ${psLit(unmatchedShipRel)} $null) $false 'null probe'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fUnmatched ${psLit(unmatchedShipRel)} 'bad') $false 'string probe'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fUnmatched ${psLit(unmatchedShipRel)} @{}) $false 'empty probe'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fUnmatched ${psLit(unmatchedShipRel)} @{ Use = @{} }) $false 'empty use probe'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fUnmatched ${psLit(unmatchedShipRel)} @{ Looked = $true }) $false 'looked-only probe'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fUnmatched ${psLit(unmatchedShipRel)} @{ Looked = $true; Blobs = 'bad' }) $false 'bad blobs probe'`,
    `# Blocker 1: incomplete or ungrounded probes with Looked/Checked/Confirmed=$true and matching blob must NEVER short-circuit to $true`,
    `$relayedSha1 = Get-BlobSha $fRelayed1.FullName`,
    `$matchDict = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)`,
    `$matchDict[${psLit(relayedRel1)}] = $relayedSha1`,
    `$validUse = Get-SlotLastUse ${psLit(slotDir)}`,
    `$fakeTip = 'a' * 40`,
    `$validRef = ${psLit(`relay2/${relayRef}`)}`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} @{ Looked = $true; Blobs = $matchDict; Checked = $true; Confirmed = $true }) $false 'missing Use/Tip/Ref keys rejected'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} @{ Use = $null; Looked = $true; Blobs = $matchDict; Tip = ''; Ref = ''; Checked = $true; Confirmed = $true }) $false 'null Use and empty Tip/Ref rejected'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} @{ Use = @{}; Looked = $true; Blobs = $matchDict; Tip = $fakeTip; Ref = $validRef; Checked = $true; Confirmed = $true }) $false 'empty Use hashtable rejected'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} @{ Use = @{ attempt = 'relative'; name = 'new' }; Looked = $true; Blobs = $matchDict; Tip = $fakeTip; Ref = $validRef; Checked = $true; Confirmed = $true }) $false 'relative Use attempt rejected'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} @{ Use = $validUse; Looked = $true; Blobs = $matchDict; Tip = 'not-a-sha'; Ref = $validRef; Checked = $true; Confirmed = $true }) $false 'non-sha Tip rejected'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} @{ Use = $validUse; Looked = $true; Blobs = $matchDict; Tip = $fakeTip; Ref = 'not-a-relay'; Checked = $true; Confirmed = $true }) $false 'invalid Ref rejected'`,
    `# Run 2 blocker: complete 7-key spoofed probe with real rooted Use, typed Blobs, syntactically valid unrelated Ref, 40-hex Tip, and Looked/Checked/Confirmed=$true must fail closed without touching origin`,
    `$origLsRemote = (Get-Item Function:Invoke-LsRemote).ScriptBlock`,
    `Set-Item Function:Invoke-LsRemote -Value { param($ref, $seconds) throw "unexpected Invoke-LsRemote call for $ref" }`,
    `try {`,
    `  $unrelatedRef = 'relay2/pc-out-unrelated'`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} @{ Use = $validUse; Looked = $true; Blobs = $matchDict; Tip = $fakeTip; Ref = $unrelatedRef; Checked = $true; Confirmed = $true }) $false 'spoofed 7-key probe with unrelated Ref rejected'`,
    `  $tamperedPre = New-SlotRelayProbe $validUse`,
    `  $tamperedPre['Looked'] = $true; $tamperedPre['Blobs'] = $matchDict; $tamperedPre['Tip'] = $fakeTip; $tamperedPre['Ref'] = $unrelatedRef; $tamperedPre['Checked'] = $true; $tamperedPre['Confirmed'] = $true`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} $tamperedPre) $false 'pre-lookup tampered genuine probe rejected'`,
    `} finally { Set-Item Function:Invoke-LsRemote -Value $origLsRemote }`,
    `# Blocker 2a: OrderedDictionary and plain hashtable Blobs must fail closed without throwing on ContainsKey under PS 5.1 StrictMode`,
    `$orderedBlobs = [ordered]@{ ${psLit(relayedRel1)} = $relayedSha1 }`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} @{ Use = $validUse; Looked = $true; Blobs = $orderedBlobs; Tip = $fakeTip; Ref = $validRef; Checked = $true; Confirmed = $true }) $false 'ordered dictionary Blobs rejected without throw'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} @{ Use = $validUse; Looked = $true; Blobs = @{ ${psLit(relayedRel1)} = $relayedSha1 }; Tip = $fakeTip; Ref = $validRef; Checked = $true; Confirmed = $true }) $false 'plain hashtable Blobs rejected without throw'`,
    `Assert-Eq (Test-SlotRecoveryCopy $fUnmatched ${psLit(unmatchedShipRel)} '') $false '3-arg recovery copy unmatched'`,
    `Assert-Eq (Test-SlotRecoveryCopy $fUnmatched ${psLit(unmatchedShipRel)} '' $null) $false '4-arg null recovery copy unmatched'`,
    `Assert-Eq (Test-SlotRecoveryCopy $fInstalled ${psLit(installedRel)} '' $null) $true 'build match with null probe'`,
    `Assert-Eq (Test-SlotRecoveryCopy $fMain ${psLit(mainOnlyRel)} '' $null) $true 'main match with null probe'`,
    `Assert-Eq (Test-SlotRecoveryCopy $fInstalled 'godot/.stage7-replaced-test/previous/V16_37/installed.glb' '' $null) $false 'stage7 rollback never recovery-explained'`,
    `# Verify New-SlotRelayProbe initializes all fields`,
    `$probe = New-SlotRelayProbe (Get-SlotLastUse ${psLit(slotDir)})`,
    `$tblN = Get-SlotRelayProbeTable`,
    `if (-not ($tblN -is [Runtime.CompilerServices.ConditionalWeakTable[object,object]]) -or -not [object]::ReferenceEquals($tbl0, $tblN)) { throw 'populated Get-SlotRelayProbeTable unrolled or changed instance' }`,
    `foreach ($k in @('Use', 'Looked', 'Blobs', 'Tip', 'Ref', 'Checked', 'Confirmed')) { if (-not $probe.ContainsKey($k)) { throw "missing key $k" } }`,
    `Assert-Eq $probe['Looked'] $false 'initial Looked'`,
    `Assert-Eq $probe['Checked'] $false 'initial Checked'`,
    `Assert-Eq $probe['Confirmed'] $false 'initial Confirmed'`,
    `# Unmatched and wrong-bytes files return $false without prematurely confirming origin`,
    `Assert-Eq (Test-SlotRecoveryCopy $fUnmatched ${psLit(unmatchedShipRel)} '' $probe) $false 'unmatched with relay probe'`,
    `Assert-Eq $probe['Looked'] $true 'Looked set after first check'`,
    `Assert-Eq $probe['Checked'] $false 'origin not checked on unmatched file'`,
    `Assert-Eq (Test-SlotRecoveryCopy $fWrong ${psLit(relayedWrongRel)} '' $probe) $false 'same-size wrong bytes rejected'`,
    `Assert-Eq $probe['Checked'] $false 'origin not checked on wrong-bytes file'`,
    `# Confirmed relay match returns $true and caches origin confirmation`,
    `Assert-Eq (Test-SlotRecoveryCopy $fRelayed1 ${psLit(relayedRel1)} '' $probe) $true 'confirmed relay copy 1'`,
    `Assert-Eq $probe['Checked'] $true 'Checked set after origin confirm'`,
    `Assert-Eq $probe['Confirmed'] $true 'Confirmed true after origin confirm'`,
    `Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed2 ${psLit(relayedRel2)} $probe) $true 'confirmed relay copy 2 reuses probe'`,
    `# Post-confirmation tampering of Ref, Tip, Blobs, or Use must fail closed without calling origin`,
    `Set-Item Function:Invoke-LsRemote -Value { param($ref, $seconds) throw "unexpected Invoke-LsRemote call on tampered probe for $ref" }`,
    `try {`,
    `  $savedRef = $probe['Ref']; $savedTip = $probe['Tip']; $savedBlobs = $probe['Blobs']`,
    `  $probe['Ref'] = 'relay2/pc-out-unrelated'`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} $probe) $false 'post-confirm swapped Ref rejected'`,
    `  $probe['Ref'] = $savedRef; $probe['Tip'] = 'b' * 40`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} $probe) $false 'post-confirm swapped Tip rejected'`,
    `  $probe['Tip'] = $savedTip; $probe['Blobs'] = $matchDict`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} $probe) $false 'post-confirm swapped Blobs dict rejected'`,
    `  $probe['Blobs'] = $savedBlobs; $probe['Blobs'][${psLit(unmatchedShipRel)}] = Get-BlobSha $fUnmatched.FullName`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fUnmatched ${psLit(unmatchedShipRel)} $probe) $false 'in-place injected blob key rejected'`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} $probe) $false 'in-place blob count mismatch rejected'`,
    `  $null = $probe['Blobs'].Remove(${psLit(unmatchedShipRel)})`,
    `  $probe['Blobs'][${psLit(relayedRel1)}] = 'c' * 40`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} $probe) $false 'in-place overwritten blob sha rejected'`,
    `  $probe['Blobs'][${psLit(relayedRel1)}] = $relayedSha1`,
    `  $relayedSha2 = Get-BlobSha $fRelayed2.FullName`,
    `  $probe['Blobs'][${psLit(relayedRel2)}] = 'd' * 40`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} $probe) $false 'in-place overwritten sibling blob sha rejects untouched row'`,
    `  $null = $probe['Blobs'].Remove(${psLit(relayedRel2)})`,
    `  $probe['Blobs'][${psLit(unmatchedShipRel)}] = Get-BlobSha $fUnmatched.FullName`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} $probe) $false 'same-count swapped sibling blob key rejects untouched row'`,
    `  $null = $probe['Blobs'].Remove(${psLit(unmatchedShipRel)})`,
    `  $probe['Blobs'][${psLit(relayedRel2)}] = $relayedSha2`,
    `  $probe['Use']['name'] = 'other'`,
    `  Assert-Eq (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} $probe) $false 'in-place mutated Use rejected'`,
    `} finally { Set-Item Function:Invoke-LsRemote -Value $origLsRemote }`,
    `Write-Output 'STRICT_PROBE_PASS'`,
  ].join('\n') + '\n');

  result = runScript(strictHarness, qEnv);
  assert.equal(result.status, 0, result.out);
  assert.match(result.out, /STRICT_PROBE_PASS/, result.out);

  // Move origin relay tip without updating local relay mirror: fresh probe MUST fail origin ls-remote check!
  write(path.join(relayWork, 'moved.txt'), 'tip advanced\n');
  git(['-c', 'core.autocrlf=false', 'add', '.'], relayWork);
  git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-qm', 'move origin tip'], relayWork);
  git(['--git-dir', relayRemote, 'fetch', '-q', relayWork, `+${relayRef}:refs/heads/${relayRef}`], rootDir);

  const staleHarness = path.join(rootDir, 'strict_probe_stale.ps1');
  write(staleHarness, [
    `$ErrorActionPreference = 'Stop'`,
    `. ${psLit(headLibPath)} live`,
    `Set-StrictMode -Version Latest`,
    `$fRelayed1 = Get-Item -LiteralPath ${psLit(fRelayed1)} -Force`,
    `$stale = New-SlotRelayProbe (Get-SlotLastUse ${psLit(slotDir)})`,
    `if (Test-SlotRecoveryCopy $fRelayed1 ${psLit(relayedRel1)} '' $stale) { throw 'stale relay tip must not confirm' }`,
    `if (-not $stale['Checked'] -or $stale['Confirmed']) { throw 'stale relay probe state wrong' }`,
    `$stale['Confirmed'] = $true`,
    `if (Test-SlotRecoveryRelayCopy $fRelayed1 ${psLit(relayedRel1)} $stale) { throw 'tampered Confirmed=$true on failed probe must not confirm' }`,
    `Write-Output 'STRICT_STALE_PASS'`,
  ].join('\n') + '\n');

  result = runScript(staleHarness, qEnv);
  assert.equal(result.status, 0, result.out);
  assert.match(result.out, /STRICT_STALE_PASS/, result.out);

  // Blocker 2b: Get-SlotUnexplained under Set-StrictMode -Version Latest with missing/partial last_use.txt and legacy ships_copied.txt.
  const strictSlot = path.join(rootDir, 'slots', 'slot_gpu_3');
  const strictRepo = path.join(strictSlot, 'repo');
  const legacyFleetRel = 'godot/assets/ships/V16_37/legacy_fleet.glb';
  const legacyFleetBytes = Buffer.from('legacy fleet copy bytes\n');
  const strictUnmatchedRel = 'godot/assets/ships/V16_37/unmatched_strict.glb';
  const strictUnmatchedBytes = Buffer.from('strict unexplained ship bytes\n');
  fs.mkdirSync(strictSlot, { recursive: true });
  git(['clone', '-q', '--local', mirror, strictRepo]);
  git(['-C', strictRepo, 'checkout', '-q', '--detach', two]);
  write(path.join(strictRepo, installedRel), installedBytes);
  write(path.join(strictRepo, legacyFleetRel), legacyFleetBytes);
  write(path.join(strictRepo, strictUnmatchedRel), strictUnmatchedBytes);
  const legacyFleetSha = createHash('sha256').update(legacyFleetBytes).digest('hex');

  const unexplainedHarness = path.join(rootDir, 'strict_unexplained_test.ps1');
  write(unexplainedHarness, [
    `$ErrorActionPreference = 'Stop'`,
    `. ${psLit(headLibPath)} live`,
    `Set-StrictMode -Version Latest`,
    `$slot = ${psLit(strictSlot)}`,
    `$repo = ${psLit(strictRepo)}`,
    `# Case 1: no write_ledger.json and no last_use.txt (Get-SlotLastUse returns empty hashtable)`,
    `$rows1 = @(Get-SlotUnexplained $repo $slot $null $null -CheckRecoveryCopies)`,
    `if (($rows1 -join '|') -cne ('new: ' + ${psLit(legacyFleetRel)} + '|new: ' + ${psLit(strictUnmatchedRel)})) { throw ("unexpected rows1: " + ($rows1 -join ',')) }`,
    `# Case 2: partial last_use.txt with attempt only (missing name key)`,
    `[IO.File]::WriteAllText((Join-Path $slot 'last_use.txt'), ('attempt ' + ${psLit(attemptDir)} + "\`n"))`,
    `$rows2 = @(Get-SlotUnexplained $repo $slot $null $null -CheckRecoveryCopies)`,
    `if (($rows2 -join '|') -cne ('new: ' + ${psLit(legacyFleetRel)} + '|new: ' + ${psLit(strictUnmatchedRel)})) { throw ("unexpected rows2: " + ($rows2 -join ',')) }`,
    `# Case 3: legacy ships_copied.txt fallback without write_ledger.json explains recorded fleet file without StrictMode error`,
    `[IO.File]::WriteAllText((Join-Path $slot 'last_use.txt'), ('attempt ' + ${psLit(attemptDir)} + "\`nname new\`n"))`,
    `$stamp = Get-SlotUseStamp $slot`,
    `[IO.File]::WriteAllText((Join-Path $slot 'ships_copied.txt'), "last use $stamp\`n${legacyFleetSha} ${legacyFleetBytes.length} ${legacyFleetRel}\`n")`,
    `$rows3 = @(Get-SlotUnexplained $repo $slot $null $null -CheckRecoveryCopies)`,
    `if (($rows3 -join '|') -cne ('new: ' + ${psLit(strictUnmatchedRel)})) { throw ("unexpected rows3: " + ($rows3 -join ',')) }`,
    `Write-Output 'STRICT_UNEXPLAINED_PASS'`,
  ].join('\n') + '\n');

  result = runScript(unexplainedHarness, qEnv);
  assert.equal(result.status, 0, result.out);
  assert.match(result.out, /STRICT_UNEXPLAINED_PASS/, result.out);

  console.log('PASS 3657 quarantine & strict relay probe: unmatched ship/gen files save and verify without Looked error, build/main copies explain, and New-SlotRelayProbe passes under StrictMode');
}

function codexPublished({ tmp, source, attempt, run, runScript }, { one }) {
  const origin = path.join(tmp, 'origin.git');
  const mirror = path.join(tmp, 'repo-mirror.git');
  git(['clone', '-q', '--bare', source, origin]);
  const out = attempt('published-base', 1, tmp);
  const env = { PC_TEST_HELPER_VT: tmp, PC_TEST_SOURCE: origin, PC_TEST_MIRROR: mirror,
    PC_RUNNER_TEST: '1', CODEX_SLOT_ATTEMPT: out, OJ_SLOT_KIND: 'gpu', PC_TEST_SLOT_OWNER_PID: String(process.pid) };
  const slot = run(env, 'slot', out, 'codex', one);
  assert.equal(slot.status, 0, slot.out);
  const repo = read(path.join(out, 'slot_repo.txt')).trim();
  const base = 'codex/issue-2924', branch = 'codex/issue-2948';
  const baseRef = 'refs/heads/' + base, jobRef = 'refs/heads/' + branch;
  const receipt = 'refs/slot-published/' + branch;
  const commit = message => {
    git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-q', '--allow-empty', '-m', message], repo);
    return git(['rev-parse', 'HEAD'], repo);
  };
  const baseTip = commit('new Base head');
  git(['switch', '-qc', branch], repo);
  const committedPath = 'codex-result.txt';
  write(path.join(repo, committedPath), 'Codex delivery\n');
  git(['add', '--', committedPath], repo);
  const pin = commit('confirmed job');
  git(['--git-dir', origin, 'fetch', '-q', repo, `HEAD:${jobRef}`]);
  const mirrorGit = (...args) => git(['--git-dir', mirror, ...args]);
  const publish = () => runScript(runnerScript, env, 'slot-codex-published', repo, out, branch, branch);
  const state = JSON.stringify({ status: 'running', run: 'fixture' });
  write(path.join(out, 'status.json'), state);
  write(path.join(out, 'validated_issue.json'), JSON.stringify({ body: `Base: ${base}\n` }));
  write(path.join(out, 'confirmed_commit.txt'), pin);

  const failed = publish();
  assert.equal(failed.status, 14, failed.out);
  assert.match(failed.out, /confirmed push to codex\/issue-2948, but mirror fetch failed/);
  assert.equal(read(path.join(out, 'status.json')), state, 'a mirror fetch failure does not finalize the run as failed');
  assert.equal(mirrorGit('for-each-ref', receipt), '', 'a failed fetch does not record publication');
  assert.equal(git(['symbolic-ref', 'HEAD'], repo), jobRef, 'a failed fetch keeps the local branch');

  git(['--git-dir', origin, 'update-ref', baseRef, baseTip]);
  assert.equal(spawnSync('git', ['--git-dir', mirror, 'cat-file', '-e', baseTip]).status, 1,
    'the Base commit is not yet in the lane mirror');
  assert.equal(mirrorGit('for-each-ref', baseRef, jobRef), '', 'the mirror has neither branch ref');
  const published = publish();
  assert.equal(published.status, 0, published.out);
  assert.equal(mirrorGit('rev-parse', baseRef), baseTip, 'the newest Base head is fetched by name');
  assert.equal(mirrorGit('rev-parse', jobRef), pin, 'the published job branch is fetched by name');
  assert.equal(mirrorGit('rev-parse', receipt), pin, 'the confirmed commit is recorded before the checkout is released');
  const ledger = JSON.parse(read(path.join(path.dirname(repo), 'write_ledger.json')));
  assert.equal(ledger.publication.head, pin);
  const blob = git(['rev-parse', pin + ':' + committedPath], repo);
  assert(ledger.publication.changes.some(row => row.includes(blob) && row.endsWith('\t' + committedPath)), 'Codex writes are recorded with their Git blob hash');
  assert.equal(git(['rev-parse', 'HEAD'], repo), pin);
  assert.equal(git(['for-each-ref', jobRef], repo), '', 'the recorded local job branch can be removed');
  assert.equal(run(env, 'slotrelease', out).status, 0);
  console.log('PASS Codex slot publication fetches the fresh Base and published job branches');
}

function comparePins({ tmp, run }, { one, two, changed, scriptPin }) {
  const fleetVt = path.join(tmp, 'fleet-vt');
  fs.mkdirSync(fleetVt);
  const fleet = (...args) => run({ PC_TEST_HELPER_VT: fleetVt }, ...args);
  const pinPlan = path.join(tmp, 'sky-pins.txt');
  const clipPin = changed || two;
  for (const [after, before, layout] of [[one, one, 'same'], [scriptPin, clipPin, 'same'], [two, one, 'split']]) {
    const result = fleet('slotcompare', pinPlan, after, before);
    assert.equal(result.status, 0, result.out);
    assert.equal(fs.readFileSync(pinPlan, 'utf8').trim(), `${after} ${before} ${layout}`);
  }
  assert.equal(fleet('slotcompare', pinPlan, scriptPin).status, 0);
  assert.equal(fs.readFileSync(pinPlan, 'utf8').trim(), `${scriptPin} ${clipPin} same`, 'default BEFORE comes from the mirror main');
  assert.notEqual(fleet('slotcompare', pinPlan, one, 'f'.repeat(40)).status, 0, 'a missing BEFORE pin fails before render');
}

function baseConflict({ tmp, source, attempt, run, runScript }, { two, baseTip }) {
  const baseRoot = path.join(tmp, 'base-vt');
  const baseEnv = { PC_TEST_HELPER_VT: baseRoot, PC_TEST_SLOT_OWNER_PID: String(process.pid), PC_RUNNER_TEST: '1' };
  const failedBase = attempt('failedBase', 1, baseRoot), nextBase = attempt('nextBase', 2, baseRoot);
  let baseRun = run(baseEnv, 'slot', failedBase, 'codex', two);
  assert.equal(baseRun.status, 0, baseRun.out);
  const baseRepo = read(path.join(failedBase, 'slot_repo.txt')).trim();
  git(['fetch', '-q', source, 'fixture-base:refs/remotes/origin/fixture-base'], baseRepo);
  git(['config', 'user.name', 'Fixture'], baseRepo);
  git(['config', 'user.email', 'fixture@example.invalid'], baseRepo);
  write(path.join(failedBase, 'issue_body.txt'), 'Base: fixture-base\n');
  write(path.join(failedBase, 'status.json'), JSON.stringify({ run: 'fixture' }));
  write(path.join(failedBase, 'prepare.json'), JSON.stringify({ run: 'fixture', repo: baseRepo, refs: { 'fixture-base': baseTip } }));
  // Use the fixture's lease, not CODEX_SLOT_ATTEMPT inherited from the job running the tests.
  baseRun = runScript(runnerScript, { ...baseEnv, CODEX_SLOT_ATTEMPT: failedBase }, 'base',
    baseRepo, failedBase, path.join(failedBase, 'issue_body.txt'));
  assert.notEqual(baseRun.status, 0, baseRun.out);
  assert.match(baseRun.out, /aborted the merge; no agent started/);
  assert.equal(read(path.join(failedBase, 'base_conflicts.txt')).trim(), clashPath);
  const conflictPatch = read(path.join(failedBase, 'base_conflict.patch'));
  assert.match(conflictPatch, /diff --git a\/godot\/project\.godot b\/godot\/project\.godot[\s\S]*<<<<<<<[\s\S]*incoming/);
  assert.match(conflictPatch, /\+added by the Base branch/);
  assert.equal(git(['rev-parse', 'HEAD'], baseRepo), two);
  assert.equal(git(['status', '--porcelain'], baseRepo), '');
  assert(!fs.existsSync(path.join(baseRepo, '.git', 'MERGE_HEAD')));
  assert(!fs.existsSync(path.join(baseRepo, stagedPath)), 'abort removes the cleanly merged staged addition too');
  assert.equal(run(baseEnv, 'slotrelease', failedBase).status, 0);
  baseRun = run(baseEnv, 'slot', nextBase, 'codex', two);
  assert.equal(baseRun.status, 0, baseRun.out);
  assert.equal(read(path.join(nextBase, 'slot_repo.txt')).trim(), baseRepo);
  assert(!fs.existsSync(path.join(path.dirname(baseRepo), 'hold.txt')));
  assert.equal(git(['status', '--porcelain'], baseRepo), '');
  assert(fs.existsSync(path.join(failedBase, 'base_conflict.patch')));
  const archived = runScript(runnerScript, baseEnv, 'init',
    failedBase, 'codex/issue-2898', 'archive-codex');
  assert.equal(archived.status, 0, archived.out);
  const runs = path.join(failedBase, 'runs');
  const [record] = fs.readdirSync(runs);
  assert.equal(read(path.join(runs, record, 'base_conflict.patch')), conflictPatch);
  assert.equal(read(path.join(runs, record, 'base_conflicts.txt')).trim(), clashPath);
  assert(!fs.existsSync(path.join(failedBase, 'base_conflict.patch')), 'the next run has no stale patch');
  console.log('PASS Base conflict: preflight saves the conflict and aborts, then the same GPU slot resets cleanly');

  // Index-only bytes must survive even when the file on disk is back at HEAD.
  write(path.join(baseRepo, clashPath), projectFile('index only'));
  write(path.join(baseRepo, stagedPath), Buffer.from([0, 1, 255]));
  git(['add', '--', clashPath, stagedPath], baseRepo);
  write(path.join(baseRepo, clashPath), projectFile('two'));
  write(path.join(baseRepo, stagedPath), Buffer.from([0, 2, 254]));
  const resetBase = attempt('resetBase', 3, baseRoot);
  assert.equal(run(baseEnv, 'slotrelease', nextBase).status, 0);
  baseRun = run(baseEnv, 'slot', resetBase, 'codex', two);
  assert.equal(baseRun.status, 0, baseRun.out);
  assert.equal(read(path.join(resetBase, 'slot_repo.txt')).trim(), baseRepo);
  assert(!fs.existsSync(path.join(path.dirname(baseRepo), 'hold.txt')));
  assert.equal(git(['status', '--porcelain'], baseRepo), '');
  const savedIndex = path.join(nextBase, 'out_codex', 'slot_leftovers');
  const replay = path.join(tmp, 'leftovers-replay');
  git(['clone', '-q', '--no-checkout', source, replay]);
  git(['checkout', '-q', '--detach', two], replay);
  git(['apply', '--index', path.join(savedIndex, 'index.patch')], replay);
  assert.equal(read(path.join(replay, clashPath)), projectFile('index only'));
  assert.deepEqual(fs.readFileSync(path.join(replay, stagedPath)), Buffer.from([0, 1, 255]));
  git(['apply', path.join(savedIndex, 'changes.patch')], replay);
  assert.equal(read(path.join(replay, clashPath)), projectFile('two'));
  assert.deepEqual(fs.readFileSync(path.join(replay, stagedPath)), Buffer.from([0, 2, 254]));
  assert.equal(run(baseEnv, 'slotrelease', resetBase).status, 0);
  console.log('PASS staged leftovers: binary patches replay both the index and worktree after a clean slot reset');
}

function warmFleet({ tmp, attempt, run }, { one, two, changed, scriptPin }) {
  const fleetVt = path.join(tmp, 'fleet-vt');
  fs.mkdirSync(fleetVt);
  const fleet = (...args) => run({ PC_TEST_HELPER_VT: fleetVt }, ...args);
  const clipPin = changed || two;
  const clip = attempt('fleetClip', 1, fleetVt), bench = attempt('fleetBench', 1, fleetVt), newer = attempt('fleetSky', 1, fleetVt);
  const installed = path.join(fleetVt, 'build', 'godot');
  const hullPath = 'assets/ships/fixture/hull[1].png';
  const installedHull = path.join(installed, hullPath);
  write(path.join(installed, 'gen', 'manifest.json'), '{}\n');
  write(path.join(installed, 'assets/ships/a4_props.gd'), 'not the pin\n');
  const image = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAANSURBVBhXY/jPwPAfAAUAAf+mXJtdAAAAAElFTkSuQmCC', 'base64');
  write(installedHull, image);
  fs.utimesSync(installedHull, 1650000000, 1650000000);
  let fleetRun = fleet('slot', clip, 'clip', clipPin);
  assert.equal(fleetRun.status, 0, fleetRun.out);
  const fleetRepo = fs.readFileSync(path.join(clip, 'slot_repo.txt'), 'utf8').trim();
  const hull = path.join(fleetRepo, 'godot', hullPath);
  const imported = path.join(fleetRepo, 'godot/.godot/imported/hull.ctex');
  assert.equal(fs.statSync(hull).mtimeMs, fs.statSync(installedHull).mtimeMs);
  assert.equal(fs.readFileSync(path.join(fleetRepo, 'godot/assets/ships/a4_props.gd'), 'utf8'), 'extends Node\n');
  const engine = process.env.PC_TEST_WARM_GODOT;
  const runImport = (attemptDir, count) => {
    const status = path.join(attemptDir, 'status.txt');
    write(status, '');
    const start = performance.now();
    const result = spawnSync(process.env.ComSpec, ['/d', '/s', '/c', `"tools\\pc\\tmo.bat 120 "${engine}" --headless --path "${path.join(fleetRepo, 'godot')}" --import"`],
      { cwd: root, env: { ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none', TMO_OWN_COPY: '1', TMO_STEP: 'fixture import', JW_ST: status }, encoding: 'utf8', windowsVerbatimArguments: true, timeout: 150000 });
    assert.equal(result.status, 0, `${result.error || ''} ${result.stdout} ${result.stderr}`);
    assert.doesNotMatch(result.stdout + result.stderr, /(?:SCRIPT ERROR|^ERROR:|GPU: acquired)/m);
    assert.match(read(status), new RegExp(`gpu=none booking=no exit=0 reimported=${count}\\b`));
    const elapsed = (performance.now() - start) / 1000;
    assert(elapsed < 120, `import took ${elapsed}s`);
    console.log(`PASS Godot headless ${path.basename(path.dirname(attemptDir))}: reimported=${count} gpu=none in ${elapsed.toFixed(1)}s`);
  };
  if (engine) runImport(clip, 1);
  else write(hull + '.import', 'local import settings\n');
  const importSettings = fs.readFileSync(hull + '.import', 'utf8');
  write(installedHull + '.import', importSettings + '\n; settings from the installed fleet\n');
  write(hull + '.uid', 'local uid\n');
  write(imported, 'import cache\n');
  const mtime = fs.statSync(hull).mtimeMs;
  fs.utimesSync(installedHull, 1660000000, 1660000000); // a publish can touch a byte-identical asset
  assert.equal(fleet('slotrelease', clip).status, 0);
  fleetRun = fleet('slot', bench, 'bench', scriptPin);
  assert.equal(fleetRun.status, 0, fleetRun.out);
  assert.match(fleetRun.out, /slot repo reused.*ships copy end gpu=none exit=0 copied=0 unchanged=2 retained_sidecars=\d+/);
  assert.equal(fs.readFileSync(path.join(bench, 'slot_repo.txt'), 'utf8').trim(), fleetRepo);
  assert.equal(fs.statSync(hull).mtimeMs, mtime);
  assert.equal(fs.readFileSync(hull + '.import', 'utf8'), importSettings);
  assert.equal(fs.readFileSync(hull + '.uid', 'utf8'), 'local uid\n');
  assert.equal(fs.readFileSync(imported, 'utf8'), 'import cache\n');
  assert(!fs.existsSync(path.join(clip, 'out_clip/slot_leftovers')), 'generated sidecars were not set aside');
  if (engine) runImport(bench, 0);
  const surprise = path.join(fleetRepo, 'godot/assets/ships/fixture/unique.scn');
  write(surprise, 'one-off job output\n');
  const retired = 'godot/assets/ships/retired/retired.glb';
  write(path.join(fleetRepo, retired), 'not in the installed fleet\n');
  write(path.join(fleetRepo, retired + '.import'), 'stale import settings\n');
  const modified = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAANSURBVBhXY2Bg+P8fAAMCAf/Jsq3uAAAAAElFTkSuQmCC', 'base64');
  assert.equal(modified.length, image.length);
  write(installedHull, modified);
  fs.utimesSync(installedHull, 1650000000, 1650000000);
  assert.equal(fleet('slotrelease', bench).status, 0);
  fleetRun = fleet('slot', newer, 'sky', scriptPin);
  assert.equal(fleetRun.status, 0, fleetRun.out);
  assert.deepEqual(fs.readFileSync(hull), modified);
  assert.equal(read(hull + '.import'), importSettings.replace(/\r\n/g, '\n'), 'replacing the source keeps the local settings and UID');
  assert.equal(read(hull + '.uid'), 'local uid\n');
  assert(!fs.existsSync(path.dirname(path.join(fleetRepo, retired))), 'non-fleet hull, sidecar and empty folder cleared');
  if (engine) runImport(newer, 1); // Same timestamp and length, but the editor must see new bytes.
  assert.equal(fs.readFileSync(path.join(bench, 'out_bench/slot_leftovers/files/godot/assets/ships/fixture/unique.scn'), 'utf8'), 'one-off job output\n');
  const split = attempt('fleetSplitSky', 1, fleetVt);
  assert.equal(fleet('slotrelease', newer).status, 0);
  fleetRun = run({ PC_TEST_HELPER_VT: fleetVt, OJ_SLOT_AVOID: path.basename(path.dirname(fleetRepo)) }, 'slot', split, 'sky_old', one);
  assert.equal(fleetRun.status, 0, fleetRun.out);
  const splitRepo = fs.readFileSync(path.join(split, 'slot_repo.txt'), 'utf8').trim();
  assert.notEqual(splitRepo, fleetRepo);
  assert.equal(read(path.join(splitRepo, 'godot', hullPath + '.import')), read(installedHull + '.import'), 'a cold slot starts from the installed import settings');
  assert(!fs.existsSync(path.join(split, 'checkouts.txt')), 'the split sky does not make a private clone');
  assert.equal(fleet('slotrelease', split).status, 0);
  console.log('PASS 2777 warm fleet: clip to bench retained exact mtimes, sidecars and cache across code-only pins; changed bytes updated and unique work saved; sky same/split pins and second lease verified');
}

function importCache({ tmp, vt, attempt, slot, run, runScript }, { one, two, scriptPin }) {
  const call = (extra, ...args) => {
    const result = run(extra, ...args);
    assert.equal(result.status, 0, result.out);
    return result.out.trim();
  };
  const otherSlot = { OJ_SLOT_AVOID: 'slot_gpu_1' };
  const lease = (name, pin, extra = {}) => {
    const a = attempt(name, 1);
    call(extra, 'slot', a, 'new', pin);
    return { a, repo: read(path.join(a, 'slot_repo.txt')).trim() };
  };
  const exe = path.join(tmp, 'GodotFixture.cmd');
  write(exe, '@echo off\r\nif defined FIXTURE_IMPORT_FAIL exit /b 9\r\nexit /b 0\r\n');
  const phase = ({ a, repo }, name) => call({}, 'slotimport', a, name, path.join(repo, 'godot'), exe);
  const watchdog = path.join(jobs, '..', 'run_timeout.ps1');
  const coldFloor = Number(read(watchdog).match(/return \[Math\]::Max\(\$seconds, (\d+)\)/)[1]);
  const importStep = ({ a, repo }, step, limit, failed = false) => {
    const status = path.join(a, 'status.txt');
    write(status, '');
    const result = runScript(watchdog, { PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none', PC_TEST_GPU_ROOT: vt,
      PC_TEST_TIMEOUT_LOG: path.join(tmp, 'watchdog.txt'), OJ_OUT: a, TMO_SLOT_ATTEMPT: '',
      FIXTURE_IMPORT_FAIL: failed ? '1' : '', TMO_GODOT_PROOF: '1', TMO_STEP: step, JW_ST: status,
      TMO_ARGS: `${limit} "${exe}" --headless --path "${path.join(repo, 'godot')}" --import` });
    assert.equal(result.status, failed ? 9 : 0, result.out);
    return read(status) + '\n' + result.out;
  };

  const asset = `godot/${pinnedHullFile}`;
  const digest = createHash('md5').update(`res://${pinnedHullFile}`).digest('hex');
  const sourceMd5 = createHash('md5').update(pinnedHullBytes).digest('hex');
  const base = `godot/.godot/imported/${path.basename(asset)}-${digest}`;
  const proof = 'godot/.godot/slot_import.json', scriptCache = 'godot/.godot/global_script_class_cache.cfg';
  const stamp = `${base}.md5`, artifact = `${base}.scn`, sidecar = `${asset}.import`;
  const seeded = { [stamp]: `source_md5="${sourceMd5}"\n`, [artifact]: 'completed artifact', [sidecar]: 'import options' };
  const donor = lease('warm_import', two);
  write(path.join(donor.repo, scriptCache), 'partial editor scan');
  if (windows) assert(importStep(donor, 'new import', 1800).includes(`new import: cold import, full (ceiling ${coldFloor} s)`));
  else assert.equal(phase(donor, 'begin'), 'cold import, full');
  for (const [rel, contents] of Object.entries(seeded)) write(path.join(donor.repo, rel), contents);
  phase(donor, 'complete');
  if (windows) assert.match(importStep(donor, 'ship import', 600), /ship import: warm import \(ceiling 600 s\)/);
  else { assert.equal(phase(donor, 'begin'), 'warm import'); phase(donor, 'complete'); }

  // Simulate a hold recovery retaining the old checkout, then acquire the freshly checked-out slot.
  const old = lease('before_reset', one, otherSlot);
  call({}, 'slotrelease', old.a);
  fs.renameSync(old.repo, path.join(tmp, 'retained_repo'));
  const reset = lease('reset_import', scriptPin, otherSlot);
  assert.equal(reset.repo, path.join(slot('slot_gpu_2'), 'repo'));
  assert(!fs.existsSync(path.join(reset.repo, 'godot/.godot')));
  assert.equal(phase(reset, 'begin'), 'cold import, full', 'an active donor is not read');
  call({}, 'slotrelease', donor.a);
  write(path.join(reset.repo, asset), 'changed source');
  assert.equal(phase(reset, 'begin'), 'cold import, full', 'changed asset bytes cannot reuse the donor import');
  write(path.join(reset.repo, asset), pinnedHullBytes);
  if (windows) {
    const log = importStep(reset, 'ship import', 120, true);
    assert(log.includes(`ship import: cold import, seeded from slot_gpu_1 (ceiling ${coldFloor} s)`), log);
  } else assert.equal(phase(reset, 'begin'), 'cold import, seeded from slot_gpu_1');
  assert(!fs.existsSync(path.join(reset.repo, proof)), 'a seed or failed import alone is not warm');
  assert(!fs.existsSync(path.join(reset.repo, scriptCache)), 'only asset imports come from the donor');
  const ledger = JSON.parse(read(path.join(slot('slot_gpu_2'), 'write_ledger.json')));
  for (const [rel, contents] of Object.entries(seeded)) {
    assert.equal(read(path.join(reset.repo, rel)), contents);
    const entry = ledger.entries.find(row => row.path === rel);
    assert.equal(entry?.writer, 'import-seed');
    assert.equal(entry.hash, createHash('sha256').update(contents).digest('hex'));
    assert.equal(entry.rebuildable, true);
  }
  write(path.join(reset.repo, artifact), 'updated in receiver');
  assert.equal(read(path.join(donor.repo, artifact)), seeded[artifact], 'the donor copy is private');
  call({}, 'slotrelease', reset.a);
  assert.equal(lease('reuse_seeded', scriptPin, otherSlot).repo, reset.repo);
  assert(!fs.existsSync(path.join(slot('slot_gpu_2'), 'hold.txt')), 'the seeded checkout can be reused without a hold');
  console.log('PASS slot imports: full cold import, completed warm import, nearby private seed in the write ledger, and no hold on reuse');
}

function resumeImport({ tmp, vt, attempt, slot, run, runScript }, { two }) {
  const exe = path.join(tmp, 'godot-fixture_console.exe');
  const engine = path.join(tmp, 'godot-fixture.exe');
  const tools1 = path.join(vt, 'tools_live', 'old', 'hashes.txt');
  const tools2 = path.join(vt, 'tools_live', 'current', 'hashes.txt');
  write(exe, 'console wrapper bytes');
  write(engine, 'engine bytes');
  write(tools1, 'old gpu_slots.js hash\n');
  write(tools2, 'new gpu_slots.js hash\n');
  const env = { PC_GPU_QUEUE_JOB: 'checkpoint.bat', PC_GPU_QUEUE_BATCH_SHA: 'a'.repeat(64), PC_PREPARED_TOOLS_VERSION: 'old' };
  const call = (opts, ...args) => {
    const r = run({ ...env, ...opts }, ...args);
    assert.equal(r.status, 0, r.out);
    return r.out.trim();
  };
  const old = attempt('opus3297-checkpoint', 1), next = attempt('opus3297-checkpoint', 2);
  const repo = path.join(slot('slot_gpu_2'), 'repo');
  const cache = path.join(repo, 'godot/.godot/imported'), artifact = path.join(cache, 'fixture.res');
  const localInput = path.join(repo, 'godot', 'fixture.png.import');
  call({ OJ_SLOT_AVOID: 'slot_gpu_1' }, 'slot', old, 'new', two);
  write(path.join(cache, 'fixture.md5'), 'asset metadata');
  write(artifact, 'complete result');
  write(localInput, 'original import settings');
  const phase = (att, verb, opts) => call(opts, 'slotimport', att, verb, path.join(repo, 'godot'), exe);
  phase(old, 'checkpoint');
  call({}, 'slotrelease', old);
  const retry = { PC_GPU_QUEUE_RESUME: '1', PC_PREPARED_TOOLS_VERSION: 'current' };
  call(retry, 'slot', next, 'new', two);
  assert.equal(read(path.join(next, 'slot_repo.txt')).trim(), repo, 'prefer the previous checkpoint slot over an earlier free slot');
  assert.equal(phase(next, 'resume', retry), 'verified import checkpoint', 'a changed manifest does not matter if the import inputs match');
  if (windows) {
    const result = runScript(path.join(jobs, '..', 'run_timeout.ps1'), { ...env, ...retry, PC_RUNNER_TEST: '1',
      PC_TEST_GPU_ROOT: vt, PC_TEST_TIMEOUT_LOG: path.join(tmp, 'checkpoint-tmo.txt'), OJ_OUT: next,
      PC_GPU_MODE: 'none', TMO_ARGS: `120 "${exe}" --headless --path "${path.join(repo, 'godot')}" --import` });
    assert.equal(result.status, 0, result.out);
    assert.match(result.out, /resumed from a verified import checkpoint/, 'the watchdog did not try to execute the fake engine');
  }
  write(localInput, 'changed import settings');
  assert.equal(phase(next, 'resume', retry), 'warm import', 'a changed local project input requires an actual import');
  phase(next, 'checkpoint', retry);
  write(engine, 'different engine bytes');
  assert.equal(phase(next, 'resume', retry), 'warm import', 'the console wrapper alone does not identify the importer');
  phase(next, 'checkpoint', retry);
  write(artifact, 'different cache');
  assert.equal(phase(next, 'resume', retry), 'warm import', 'stale cache bytes require an actual import');
  call({}, 'slotrelease', next);
  console.log('PASS 3394: an import checkpoint survives a changed tools manifest and rejects changed settings, engine or cache bytes');
}

function freshAttemptCheckpoint({ tmp, vt, attempt, run, runScript }, { two }) {
  const exe = path.join(tmp, 'godot-fresh_console.exe');
  const engine = path.join(tmp, 'godot-fresh.exe');
  write(exe, 'fresh console wrapper bytes');
  write(engine, 'fresh engine bytes');
  const queueJob = 'q_gpu3065r6_trim_fixture.bat';
  const queueToken1 = '00000000-0000-0000-0000-000000003394';
  const queueToken2 = '00000000-0000-0000-0000-000000003395';
  const env = { PC_GPU_QUEUE_JOB: queueJob, PC_GPU_QUEUE_BATCH_SHA: 'b'.repeat(64), PC_PREPARED_TOOLS_VERSION: 'old' };
  const call = (opts, ...args) => {
    const r = run({ ...env, ...opts }, ...args);
    assert.equal(r.status, 0, r.out);
    return r.out.trim();
  };
  const stageInputs = (repo, glbBytes = 'installed v16 glb bytes') => {
    write(path.join(repo, 'godot/gen/manifest.json'), '{"ships":{"V16_37":{}}}\n');
    write(path.join(repo, 'godot/assets/ships/V16_37/V16_37.glb'), glbBytes);
  };
  const phase = (att, repo, verb, opts = {}) => call(opts, 'attemptimport', att, verb, path.join(repo, 'godot'), exe);

  // Attempt 1: fresh out_<stamp> checkout (OJ_SLOTS=0), runs import and writes checkpoint.
  const a1 = attempt('opus3065', 1);
  call({}, 'checkout', a1, 'head', two);
  const r1 = path.join(a1, 'head');
  stageInputs(r1);
  assert.equal(phase(a1, r1, 'begin'), 'cold import, full');
  const c1 = path.join(r1, 'godot/.godot/imported');
  write(path.join(c1, 'V16_37.glb-abc.md5'), 'source_md5="0123456789abcdef0123456789abcdef"\n');
  write(path.join(c1, 'V16_37.glb-abc.scn'), 'imported ship mesh bytes');
  write(path.join(r1, 'godot/.godot/global_script_class_cache.cfg'), 'list=[]\n');
  write(path.join(r1, 'godot/assets/ships/V16_37/V16_37.glb.import'), '[remap]\nvalid=true\n');
  phase(a1, r1, 'checkpoint');
  const proof1 = JSON.parse(read(path.join(r1, 'godot/.godot/slot_import.json')));
  assert.equal(proof1.version, 2);
  assert.equal(proof1.checkout, 'head');
  assert.deepEqual(proof1.generated_sidecars, ['godot/assets/ships/V16_37/V16_37.glb.import']);
  assert(!fs.existsSync(path.join(r1, 'godot/.godot/slot_import_inputs.json')), 'temporary inputs file is removed after checkpoint');

  // Pilot swap mutates a1's ship GLB without touching .godot or the generated sidecar.
  write(path.join(r1, 'godot/assets/ships/V16_37/V16_37.glb'), 'pilot swapped bytes that must stay private');

  // While a1 has no done.txt (still running), a2 must not borrow from it.
  const retry = { PC_GPU_QUEUE_RESUME: '1', PC_PREPARED_TOOLS_VERSION: 'current' };
  const a2 = attempt('opus3065', 2);
  call(retry, 'checkout', a2, 'head', two);
  const r2 = path.join(a2, 'head');
  stageInputs(r2);
  assert.equal(phase(a2, r2, 'resume', retry), 'cold import, full', 'an unended sibling attempt is never used as a donor');

  // Mark a1 requeued and ended with its attempt lease file present and unlocked.
  write(path.join(a1, '.voidsworn-attempt-active'), 'released\n');
  write(path.join(a1, 'done.txt'), 'REQUEUED: requeued on current tools\n');

  // Attempt 3: fresh out_<stamp> folder after tools_live move reuses a1's verified import without leaking pilot bytes.
  const a3 = attempt('opus3065', 3);
  call(retry, 'checkout', a3, 'head', two);
  const r3 = path.join(a3, 'head');
  stageInputs(r3);
  assert.equal(phase(a3, r3, 'resume', retry), 'verified import checkpoint',
    'fresh out_<stamp> attempt reuses previous attempt import across a tools_live change');
  assert.equal(read(path.join(r3, 'godot/.godot/imported/V16_37.glb-abc.scn')), 'imported ship mesh bytes');
  assert.equal(read(path.join(r3, 'godot/assets/ships/V16_37/V16_37.glb.import')), '[remap]\nvalid=true\n');
  assert.equal(read(path.join(r3, 'godot/assets/ships/V16_37/V16_37.glb')), 'installed v16 glb bytes',
    'pilot copy in donor never leaks into the resumed attempt');
  write(path.join(r3, 'godot/.godot/imported/V16_37.glb-abc.scn'), 'private edit in attempt 3');
  assert.equal(read(path.join(c1, 'V16_37.glb-abc.scn')), 'imported ship mesh bytes',
    'copied import cache is private to the new attempt');

  // Attempt 4: Windows watchdog skips fake Godot via verified checkpoint and records CPU progress for the attempt.
  if (windows) {
    const a4 = attempt('opus3065', 4);
    call(retry, 'checkout', a4, 'head', two);
    const r4 = path.join(a4, 'head');
    stageInputs(r4);
    const result = runScript(path.join(jobs, '..', 'run_timeout.ps1'), {
      ...env, ...retry, PC_RUNNER_TEST: '1', PC_TEST_GPU_ROOT: vt,
      PC_TEST_TIMEOUT_LOG: path.join(tmp, 'fresh-checkpoint-tmo.txt'),
      OJ_OUT: a4, PC_GPU_MODE: 'none', PC_GPU_QUEUE_TOKEN: queueToken1, TMO_STEP: 'head import',
      TMO_ARGS: `120 "${exe}" --headless --path "${path.join(r4, 'godot')}" --import`,
    });
    assert.equal(result.status, 0, result.out);
    assert.match(result.out, /resumed from a verified import checkpoint/,
      'the watchdog reused the previous attempt import without running the fake engine');
    assert.equal(read(path.join(r4, 'godot/.godot/imported/V16_37.glb-abc.scn')), 'imported ship mesh bytes');
    const prog = JSON.parse(read(path.join(vt, 'queue', 'logs', `${queueJob}.gpu-started.json`)));
    assert.equal(prog.queueToken, queueToken1, 'verified checkpoint resume also records step progress');
  }

  // Attempt 5: fail closed when payload, engine, or donor cache changes, or when donor attempt lease is held.
  const a5 = attempt('opus3065', 5);
  call(retry, 'checkout', a5, 'head', two);
  const r5 = path.join(a5, 'head');
  stageInputs(r5, 'changed installed v16 glb bytes');
  assert.equal(phase(a5, r5, 'resume', retry), 'cold import, full', 'changed ship payload forces a fresh import');
  stageInputs(r5, 'installed v16 glb bytes');
  write(engine, 'different fresh engine bytes');
  assert.equal(phase(a5, r5, 'resume', retry), 'cold import, full', 'changed Godot engine forces a fresh import');
  write(engine, 'fresh engine bytes');
  write(path.join(c1, 'V16_37.glb-abc.scn'), 'tampered donor cache bytes');
  assert.equal(phase(a5, r5, 'resume', retry), 'cold import, full', 'tampered donor cache bytes are rejected');
  write(path.join(c1, 'V16_37.glb-abc.scn'), 'imported ship mesh bytes');
  // Hold a1's attempt lease exclusively in a short-lived PowerShell child to verify donor lock skipping.
  const leasePath = path.join(a1, '.voidsworn-attempt-active');
  const lockReady = path.join(tmp, 'donor-lease-ready.txt');
  const lockStop = path.join(tmp, 'donor-lease-stop.txt');
  const holder = spawn(shell, ['-NoProfile', '-Command',
    `$f = [IO.File]::Open('${leasePath.replace(/'/g, "''")}', 'Open', 'ReadWrite', 'None'); ` +
    `[IO.File]::WriteAllText('${lockReady.replace(/'/g, "''")}', 'locked'); ` +
    `$end = [DateTime]::UtcNow.AddSeconds(30); while ([DateTime]::UtcNow -lt $end -and -not [IO.File]::Exists('${lockStop.replace(/'/g, "''")}')) { Start-Sleep -Milliseconds 50 }; ` +
    `$f.Dispose()`], { stdio: 'ignore' });
  try {
    assert(waitFor(() => fs.existsSync(lockReady), 10000), 'donor lease holder started');
    assert.equal(phase(a5, r5, 'resume', retry), 'cold import, full',
      'a donor whose attempt lease is held is skipped instead of racing cleanup or a live attempt');
  } finally {
    write(lockStop, 'stop');
    waitFor(() => holder.exitCode !== null, 5000);
    if (holder.exitCode === null && holder.pid) killTestPid(holder.pid, 'SIGKILL');
  }
  assert.equal(phase(a5, r5, 'resume', { ...retry, PC_GPU_QUEUE_TOKEN: queueToken2 }), 'verified import checkpoint',
    'once the donor lease is free again, the fresh attempt reuses the verified checkpoint');
  console.log('PASS 3394 run 2: fresh out_<stamp> attempt reuses verified donor import across tools_live changes, keeps pilot copies private, and fails closed on payload/engine/cache changes or a held donor lease');
}

async function heldSlots({ tmp, env, attempts, run, runScript, startReset, sleeper }, { one, two }) {
  // Reproduce the GPU queue stall with a real conflicted index and an old hold on the other eligible slot.
  const holdRoot = path.join(tmp, 'holds'), holdEnv = { PC_TEST_HELPER_VT: holdRoot, PC_TEST_SLOT_OWNER_PID: String(process.pid) };
  const first = path.join(holdRoot, 'slots', 'slot_gpu_1'), second = path.join(holdRoot, 'slots', 'slot_gpu_2');
  const prior = path.join(holdRoot, 'last_job', 'out_20261203_000001_1');
  const entrant = path.join(holdRoot, 'next_job', 'out_20261203_000002_1');
  for (const folder of [prior, entrant]) {
    fs.mkdirSync(folder, { recursive: true }); attempts.push([folder, holdRoot]);
  }
  let r = run(holdEnv, 'slot', prior, 'new', one);
  assert.equal(r.status, 0, r.out);
  r = run(holdEnv, 'slotrelease', prior);
  assert.equal(r.status, 0, r.out);
  const conflictRepo = path.join(first, 'repo'), relative = 'godot/project.godot';
  const privateBlob = git(['hash-object', '-w', 'godot/project.godot'], conflictRepo); // use a private stage below
  write(path.join(conflictRepo, relative), 'staged-only work\n');
  const stageBlob = git(['hash-object', '-w', relative], conflictRepo);
  assert.notEqual(stageBlob, privateBlob);
  const incomingBlob = git(['rev-parse', `${two}:${relative}`], conflictRepo);
  const staged = spawnSync('git', ['update-index', '--index-info'], { cwd: conflictRepo, encoding: 'utf8',
    input: `0 ${'0'.repeat(40)}\t${relative}\n100644 ${privateBlob} 1\t${relative}\n100644 ${stageBlob} 2\t${relative}\n100644 ${incomingBlob} 3\t${relative}\n` });
  assert.equal(staged.status, 0, staged.stderr);
  write(path.join(conflictRepo, relative), 'merge work on disk\n');
  write(path.join(conflictRepo, '.git', 'MERGE_HEAD'), `${two}\n`);
  write(path.join(conflictRepo, 'untracked-result.bin'), Buffer.from([0, 17, 255]));
  write(path.join(conflictRepo, 'godot/.godot/cache'), 'rebuildable\n');
  const oldHold = path.join(second, 'hold.txt');
  write(oldHold, 'fixture: old base merge hold\n');
  fs.utimesSync(oldHold, new Date(), new Date(Date.now() - 2 * 3600000));

  r = run(holdEnv, 'slot', entrant, 'new', two);
  assert.notEqual(r.status, 0, r.out);
  assert.match(r.out, /no free gpu slot/);
  const eventsFile = path.join(holdRoot, 'board', 'ALERT_gpu_slots.jsonl');
  const events = () => read(eventsFile).trim().split('\n').map(line => JSON.parse(line));
  const set = events().find(event => event.kind === 'hold-set' && event.slot === 'slot_gpu_1');
  assert(set && set.age_seconds < 15 && /Git operation.*MERGE_HEAD/.test(set.reason), JSON.stringify(events()));
  const recovery = set;
  assert(recovery.archive && recovery.paths.some(item => item.includes(relative)), JSON.stringify(events()));
  assert(events().some(event => event.kind === 'runner-wait' && event.slot === 'slot_gpu_2' && event.old &&
    event.age_seconds >= 7100 && event.reason === 'fixture: old base merge hold' && event.job === entrant));
  assert(fs.existsSync(path.join(first, 'hold.txt')));
  assert.equal(read(path.join(conflictRepo, relative)), 'merge work on disk\n');
  const readZip = spawnSync(shell, ['-NoProfile', '-Command',
    'Add-Type -AssemblyName System.IO.Compression.FileSystem; $zip=[IO.Compression.ZipFile]::OpenRead($env:FIX_ZIP); ' +
    'try { $zip.Entries | ForEach-Object { $_.FullName }; $f=$zip.GetEntry("repo/godot/project.godot").Open(); ' +
    '$reader=New-Object IO.StreamReader($f); try { $reader.ReadToEnd() } finally { $reader.Dispose() } } finally { $zip.Dispose() }'],
    { env: { ...env, FIX_ZIP: recovery.archive }, encoding: 'utf8', timeout: 15000 });
  assert.equal(readZip.status, 0, readZip.stderr);
  for (const entry of ['repo/.git/index', 'repo/.git/MERGE_HEAD', `repo/.git/objects/${stageBlob.slice(0, 2)}/${stageBlob.slice(2)}`,
    'repo/untracked-result.bin', 'merge work on disk']) assert(readZip.stdout.includes(entry), readZip.stdout);
  assert(!readZip.stdout.includes('godot/.godot/cache'), readZip.stdout);

  const queue = path.join(holdRoot, 'queue');
  for (const folder of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(queue, folder), { recursive: true });
  const watcherJob = 'pending.bat', pending = path.join(queue, watcherJob);
  write(pending, 'rem PC_GPU_QUEUE=staged\r\n@exit /b 0\r\n');
  const claim = (mode = 'queue-start') => runScript(runnerScript, holdEnv, mode, queue, watcherJob, 'gpu-warm');
  r = claim('queue-slot-check');
  assert.equal(r.status, 3, r.out);
  const queuedEvents = events().filter(event => event.kind === 'queue-wait');
  assert.deepEqual(queuedEvents.map(event => event.slot), ['slot_gpu_2']);
  assert.equal(queuedEvents[0].old, true);
  assert.equal(queuedEvents[0].job, watcherJob);
  assert.equal(claim().status, 3);
  assert.equal(events().filter(event => event.kind === 'queue-wait').length, 1, 'watcher retries do not flood the Board');
  assert(fs.existsSync(pending));
  assert.deepEqual(fs.readdirSync(path.join(queue, 'running')), []);
  assert(!fs.existsSync(path.join(queue, 'logs', watcherJob + '.status.json')), 'the blocked job used no attempt');

  // A release must back up even a legacy hold with no recovery receipt. If that save fails, keep the conflict and hold.
  fs.unlinkSync(path.join(first, 'hold_recovery.json'));
  r = run({ ...holdEnv, PC_TEST_SPACE_FREE_MB: '0' }, 'slotrelease', 'slot_gpu_1', 'merge');
  assert.notEqual(r.status, 0, r.out);
  assert.match(r.out, /recovery ZIP would cross the PC disk floor/);
  assert(fs.existsSync(path.join(first, 'hold.txt')));
  assert(fs.existsSync(path.join(conflictRepo, '.git', 'MERGE_HEAD')));
  assert.match(git(['ls-files', '--unmerged'], conflictRepo), new RegExp(stageBlob));
  assert.equal(read(path.join(conflictRepo, relative)), 'merge work on disk\n');

  r = run(holdEnv, 'slotrelease', 'slot_gpu_1', 'merge');
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /merge aborted, tracked files restored/);
  const released = events().find(event => event.kind === 'hold-saved' && event.job === 'board-release');
  assert(released && released.archive !== recovery.archive && fs.existsSync(released.archive), JSON.stringify(events()));
  assert(!fs.existsSync(path.join(first, 'hold.txt')));
  assert(!fs.existsSync(path.join(conflictRepo, '.git', 'MERGE_HEAD')));
  assert.equal(git(['status', '--porcelain', '--untracked-files=no'], conflictRepo), '');
  assert.equal(read(path.join(conflictRepo, relative)), projectFile('one'));
  assert(fs.existsSync(path.join(conflictRepo, 'untracked-result.bin')), 'release leaves untracked files for the normal reset');
  r = claim();
  assert.equal(r.status, 0, r.out);
  assert(fs.existsSync(path.join(queue, 'running', watcherJob)), 'releasing the hold lets the same queued job claim');
  r = run(holdEnv, 'slot', entrant, 'new', two);
  assert.equal(r.status, 0, r.out);
  assert.equal(git(['rev-parse', 'HEAD'], conflictRepo), two);
  assert(!fs.existsSync(path.join(first, 'hold.txt')), 'the next reset does not re-hold the slot');
  assert(!fs.existsSync(path.join(path.dirname(released.archive), 'original_repo')), 'the same checkout is reusable');
  assert(fs.existsSync(path.join(conflictRepo, 'godot/.godot/cache')), 'release and reset keep the import cache warm');
  assert.equal(run(holdEnv, 'slotrelease', entrant).status, 0);

  // No slot is held by the dummy batch left under running/. Reserve the last free slot using a live worker.
  const reservers = ['reserve-one.bat', 'reserve-two.bat'];
  for (const name of reservers) write(path.join(queue, name), 'rem PC_GPU_QUEUE=staged\n');
  const tokens = ['17a04036-1059-4a3e-ad00-cbfef317ae11', '17a04036-1059-4a3e-ad00-cbfef317ae12'];
  const reserve = i => run(holdEnv, 'slotqueuecheck', queue, reservers[i], String(process.pid), tokens[i]);
  const race = await Promise.all(reservers.map((name, i) =>
    startReset(holdEnv, 'slotqueuecheck', queue, name, String(process.pid), tokens[i])));
  assert.deepEqual(race.map(result => result.status).sort(), [0, 3],
    'a batch with no lease does not count, and concurrent checkouts cannot both take the last slot');
  if (race[0].status !== 0) tokens.reverse();
  fs.unlinkSync(path.join(entrant, 'slot.txt')); // The fixture begins a new checkout attempt.
  r = run({ ...holdEnv, PC_GPU_QUEUE_TOKEN: tokens[0] }, 'slot', entrant, 'new', two);
  assert.equal(r.status, 0, r.out);
  assert(!fs.existsSync(path.join(holdRoot, 'slots', '.gpu-reserve-' + tokens[0])), 'real lease replaces the reservation');
  assert.equal(reserve(1).status, 3, 'the lease now holds that last slot');
  if (windows) {
    const { fixtureEnv } = require('./gpu_test_fixture');
    write(path.join(holdRoot, 'gpu_go.txt'), 'GPU cleared');
    const step = path.join(holdRoot, 'render-fixture.js');
    write(step, "console.log('fake render completed');");
    const watchdogEnv = {
      ...env, ...holdEnv, ...fixtureEnv(holdRoot), PC_RUNNER_TEST: '1', PC_GPU_LANE: '', PC_GPU_MODE: 'shared',
      PC_GPU_LAST_STEP: '1', PC_GPU_ISSUE: '3249 last GPU step', PC_TEST_TIMEOUT_LOG: path.join(holdRoot, 'timeouts.log'),
      TMO_REPO: '', TMO_OUT: '', TMO_LOG: '', TMO_GODOT_PROOF: '', TMO_EXPECT: '',
      TMO_SLOT_ATTEMPT: entrant, TMO_ARGS: `10 "${process.execPath}" "${step}"`,
    };
    const command = spawnSync(shell, psArgs(path.join(jobs, '..', 'run_timeout.ps1'), []),
      { ...psOptions(watchdogEnv), cwd: holdRoot });
    if (command.error) throw command.error;
    r = psResult(command.status, command.stdout, command.stderr);
    assert.match(r.out, /GPU: released shared claim/, r.out);
  } else r = run(holdEnv, 'slotgpuend', entrant, 'passed');
  assert.equal(r.status, 0, r.out);
  assert.equal(reserve(1).status, 0, 'release at the last GPU step frees capacity before a receipt or upload');

  const third = path.join(holdRoot, 'slots', 'slot_gpu_3');
  fs.mkdirSync(third);
  write(path.join(third, 'owner.txt'), 'token c0ffee00c0ffee00c0ffee00c0ffee00\njob process 2147483646 5\n');
  write(path.join(third, 'holder_c0ffee00c0ffee00c0ffee00c0ffee00.txt'), 'held 2147483645 5\n');
  r = run(holdEnv, 'slotqueuesweep');
  assert.equal(r.status, 0, r.out);
  assert.match(read(path.join(third, 'owner.txt')), /released .*owner and holder ended/);

  fs.unlinkSync(path.join(entrant, 'slot.txt'));
  const failedOwner = sleeper();
  r = run({ ...holdEnv, PC_TEST_SLOT_OWNER_PID: String(failedOwner), PC_GPU_QUEUE_TOKEN: tokens[1] }, 'slot', entrant, 'new', two);
  assert.equal(r.status, 0, r.out);
  const output = path.join(entrant, 'untouched-output.txt');
  write(output, 'proof outside slot');
  write(path.join(conflictRepo, 'failed-output.bin'), Buffer.from([0, 29, 255]));
  r = run(holdEnv, 'slotgpuend', entrant, 'failed');
  assert.equal(r.status, 0, r.out);
  const failureHold = path.join(first, 'hold.txt');
  assert.match(read(failureHold), /Failed GPU attempt/);
  assert.equal(run(holdEnv, 'slotqueuesweep').status, 0);
  assert(fs.existsSync(failureHold), 'a new failed hold must not be reclaimed early');
  const agedFailure = new Date(Date.now() - 901000);
  fs.utimesSync(failureHold, agedFailure, agedFailure);
  r = run(holdEnv, 'slotqueuesweep');
  assert.match(r.out, /slot process .* may still run/, r.out);
  assert(fs.existsSync(failureHold), 'a released but live job keeps an aged failed hold');
  killTestPid(failedOwner, 'SIGKILL');
  assert(waitFor(() => gone(failedOwner), 5000), 'the failed job owner stopped');
  r = run(holdEnv, 'slotqueuesweep');
  assert.equal(r.status, 0, r.out);
  assert(!fs.existsSync(failureHold), 'the aged failed hold is reclaimed: ' + r.out);
  const evidence = path.join(entrant, 'gpu_slot_recovery');
  const archive = path.join(evidence, fs.readdirSync(evidence)[0]);
  assert(fs.existsSync(path.join(archive, 'leftovers.zip')));
  assert.deepEqual(fs.readFileSync(path.join(archive, 'original_repo', 'failed-output.bin')), Buffer.from([0, 29, 255]));
  assert.equal(read(output), 'proof outside slot');
  assert.equal(reserve(0).status, 0);
  console.log('PASS 3249 warm reservations, last GPU step release, orphan identities and aged failure evidence');

  console.log('PASS held GPU slots: immediate, wait and aged events, no claim or retry spent, backup before merge release, warm slot reused');
}

function healSlotCopies({ vt, attempt, slot, run }, { two }) {
  const holdEnv = { OJ_SLOT_KIND: 'gpu', PC_TEST_SLOT_OWNER_PID: String(process.pid) };
  const entrant = attempt('dec8_slot1', 1);
  let r = run(holdEnv, 'slot', entrant, 'new', two);
  assert.equal(r.status, 0, r.out);
  assert.equal(run(holdEnv, 'slotrelease', entrant).status, 0);
  const first = slot('slot_gpu_1'), conflictRepo = path.join(first, 'repo');
  const map = 'godot/gen/bench/ship-map.bin';
  write(path.join(conflictRepo, map), 'fixture map');
  fs.truncateSync(path.join(conflictRepo, map), 201 * 1024 * 1024);
  const installedMap = path.join(vt, 'build', map);
  fs.mkdirSync(path.dirname(installedMap), { recursive: true });
  fs.linkSync(path.join(conflictRepo, map), installedMap);
  const backup = 'godot/assets/ships/manifest.json.bak_main';
  write(path.join(conflictRepo, backup), '{"ships":{}}\n');
  const toolsBackup = 'godot/assets/ships/manifest.json.bak_tools';
  write(path.join(conflictRepo, toolsBackup), '{"ships":{"fixture":1}}\n');
  write(path.join(vt, 'tools_live/current.txt'), 'aaaaaaaaaaaa\n');
  write(path.join(vt, 'tools_live/aaaaaaaaaaaa/godot/assets/ships/manifest.json'), '{"ships":{"fixture":1}}\n');
  write(path.join(conflictRepo, 'godot/.godot/cache'), 'rebuildable');
  const unique = path.join(conflictRepo, 'godot/assets/ships/manifest.json.bak_unique');
  write(unique, '{"ships":{"unique":1}}\n');
  const ledgerHold = path.join(first, 'hold.txt');
  write(ledgerHold, `last job left files\nlast use: ${entrant} new\nWrite ledger hold.\nThe Board removes this file once it has looked.\n`);
  const overTwoHours = new Date(Date.now() - 7201000);
  fs.utimesSync(ledgerHold, overTwoHours, overTwoHours);
  r = run(holdEnv, 'slotqueueheal');
  assert.match(r.out, /1 unique or unproven leftover.*manifest\.json\.bak_unique/, r.out);
  assert(fs.existsSync(ledgerHold), 'even an aged write-ledger hold keeps unique work');
  fs.renameSync(unique, path.join(entrant, 'unique-manifest-evidence.json'));
  r = run(holdEnv, 'slotqueueheal');
  assert.match(r.out, /released: only rebuildable or already saved leftovers/, r.out);
  assert(!fs.existsSync(ledgerHold) && !fs.existsSync(conflictRepo));
  const saved = path.join(first, 'saved-leftovers');
  const original = path.join(saved, fs.readdirSync(saved)[0], 'original_repo');
  assert.equal(fs.statSync(path.join(original, map)).size, 201 * 1024 * 1024);
  assert.equal(read(path.join(original, backup)), '{"ships":{}}\n');
  assert.equal(read(path.join(original, toolsBackup)), '{"ships":{"fixture":1}}\n');
  assert.equal(read(path.join(original, 'godot/.godot/cache')), 'rebuildable');
  console.log('PASS 3297: over-cap copies and caches move aside without a ZIP, but a single unique manifest keeps the hold');
}

function healAgedFailedHold({ attempt, slot, run }, { two }) {
  // Audit Dec 8: a failed GPU attempt whose owner no longer matches (here owner.txt is gone) must not hold the slot
  // forever; past two hours it is released with its evidence kept, like any other unowned hold.
  const holdEnv = { OJ_SLOT_KIND: 'gpu', PC_TEST_SLOT_OWNER_PID: String(process.pid) };
  const entrant = attempt('dec8_failed_aged', 1);
  let r = run(holdEnv, 'slot', entrant, 'new', two);
  assert.equal(r.status, 0, r.out);
  assert.equal(run(holdEnv, 'slotrelease', entrant).status, 0);
  const first = slot('slot_gpu_1');
  write(path.join(first, 'repo', 'failed-output.bin'), Buffer.from([0, 8, 255]));
  fs.rmSync(path.join(first, 'owner.txt'), { force: true });
  const hold = path.join(first, 'hold.txt');
  write(hold, `Failed GPU attempt ${'d'.repeat(32)}.\nlast use: ${entrant} new\n`);
  r = run(holdEnv, 'slotqueueheal');
  assert.match(r.out, /failed attempt does not match the slot owner and last use/, r.out);
  assert(fs.existsSync(hold), 'a young unmatched failed attempt is kept');
  const overTwoHours = new Date(Date.now() - 7201000);
  fs.utimesSync(hold, overTwoHours, overTwoHours);
  r = run(holdEnv, 'slotqueueheal');
  assert.match(r.out, /released: unowned hold aged at least two hours/, r.out);
  assert(!fs.existsSync(hold), 'the aged ownerless failed attempt is released: ' + r.out);
  const saved = path.join(first, 'saved-leftovers');
  const kept = path.join(saved, fs.readdirSync(saved)[0]);
  assert.deepEqual(fs.readFileSync(path.join(kept, 'original_repo', 'failed-output.bin')), Buffer.from([0, 8, 255]));
  assert(fs.existsSync(path.join(kept, 'released_hold.txt')));
  console.log('PASS audit Dec 8: an aged failed attempt with no matching owner is released with its evidence kept');
}

function overflowSlot({ tmp, vt, attempt, slot, run }, { two }, kind = 'gpu') {
  const name = kind === 'cpu' ? 'slot_cpu' : 'slot_gpu_1';
  const relayWork = path.join(tmp, 'relay-work'), relayRemote = path.join(tmp, 'relay-source.git');
  const relayMirror = path.join(vt, 'relay2-mirror.git');
  const env = { OJ_SLOT_KIND: kind, PC_TEST_SLOT_OWNER_PID: String(process.pid), PC_TEST_LEFTOVER_CAP: '1000', PC_TEST_RELAY2_SOURCE: relayRemote };
  const a = attempt('opus3297-overflow', 1), b = attempt('opus3297-next', 2), c = attempt('opus3297-again', 3);
  const dir = slot(name), repo = path.join(dir, 'repo');
  const store = path.join(dir, 'saved-leftovers'), hold = path.join(dir, 'hold.txt');
  const rel = kind === 'cpu' ? 'godot/assets/ships/stale/unique.glb' : 'godot/gen/bench/unique-map.bin';
  const file = path.join(repo, rel), payload = Buffer.alloc(1500, 73);
  const archives = () => fs.readdirSync(store).filter(name => name.startsWith('overflow-')).map(name => path.join(store, name));
  const take = (att, opts) => run({ ...env, ...opts }, 'slot', att, 'new', two);
  const release = att => assert.equal(run(env, 'slotrelease', att).status, 0);
  const ref = 'pc-out-opus3297-overflow', tree = path.basename(a);
  const relayed = path.join(relayWork, tree, 'out_new', 'slot_leftovers');
  git(['init', '-q', '-b', ref, relayWork], tmp);
  write(path.join(a, 'relay_receipt.txt'), `relay2/${ref} ${tree}\n`);
  write(path.join(relayWork, tree, 'summary.txt'), 'result\n');
  const commit = message => {
    git(['-c', 'core.autocrlf=false', 'add', '.'], relayWork);
    git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-qm', message], relayWork);
  };

  let r = take(a);
  assert.equal(r.status, 0, r.out);
  release(a);
  write(file, payload);
  const proven = ['godot/assets/ships/stale/installed.glb', 'godot/assets/ships/manifest.json.bak_main', 'godot/assets/ships/stale/relayed.glb'];
  if (kind === 'cpu') {
    write(path.join(repo, proven[0]), payload);
    write(path.join(vt, 'build', proven[0]), payload);
    write(path.join(repo, proven[1]), '{"ships":{}}\n');
    write(path.join(repo, proven[2]), payload);
    write(path.join(relayed, 'files', proven[2]), payload);
    write(path.join(relayed, 'files', rel), Buffer.alloc(payload.length, 72)); // Same path and size, wrong bytes.
  }
  commit('results available after the slot job');
  git(['clone', '-q', '--bare', relayWork, relayRemote], tmp);
  git(['clone', '-q', '--mirror', relayRemote, relayMirror], tmp);
  write(path.join(repo, 'godot', 'project.godot'), 'worktree update\n');
  r = take(b);
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /slot overflow saved and verified/);
  assert.equal(archives().length, 1);
  const saved = archives()[0];
  assert.deepEqual(fs.readFileSync(path.join(saved, 'files', rel)), payload);
  for (const match of proven) assert(!fs.existsSync(path.join(saved, 'files', match)), `no second copy of ${match} needed`);
  assert.match(read(path.join(saved, 'changes.patch')), /\+worktree update/);
  assert(!fs.existsSync(file) && !fs.existsSync(hold), 'the saved bytes leave the warm checkout');
  release(b);

  // The previous files can be left in the checkout after a crash or the old Board release.
  write(file, payload);
  write(hold, `review previous leftovers\nlast use: ${b} new\nWrite ledger hold.\nThe Board removes this file once it has looked.\n`);
  r = run(env, 'slotrehabilitate', name);
  assert.match(r.out, /(?:GPU|CPU) slot hold released: .*already saved leftovers/);
  r = take(c);
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /slot work already saved: 1 verified file/);
  assert.equal(archives().length, 1, 'same path and SHA-256 use the existing save even across attempts');
  assert(!fs.existsSync(file) && !fs.existsSync(hold));
  release(c);

  const failing = attempt('opus3297-floor', 4);
  const different = Buffer.alloc(payload.length, 74);
  write(file, different);
  const floor = { PC_TEST_SPACE_FREE_MB: String(pcFacts.disk.floorGb * 1024), ...(kind === 'gpu' ? { OJ_SLOT_AVOID: 'slot_gpu_2' } : {}) };
  r = take(failing, floor);
  assert.notEqual(r.status, 0, r.out);
  assert.match(read(hold), /slot overflow save failed: .*disk floor\. Free disk space and the watcher will retry automatically/);
  assert.deepEqual(fs.readFileSync(file), different, 'a different hash must be copied, and failed copies leave original bytes');
  assert.equal(archives().length, 1);
  assert(!fs.existsSync(path.join(store, 'overflow.partial')));

  // The same release safety checks still apply to an old over-cap marker, including on the first watcher pass.
  const legacyCap = kind === 'cpu' ? 'new files total 1500 bytes, more than the 1000 bytes the save may take' : 'new files subject to the results cap total 1500 bytes';
  write(hold, `the last job's leftovers in ${repo} could not be saved (${legacyCap}); the slot is kept as it is\nlast use: ${c} new\nWrite ledger hold.\nThe Board removes this file once it has looked.\n`);
  r = run({ ...env, ...floor }, 'slotqueueheal');
  assert.match(r.out, /slot overflow save failed: .*disk floor/);
  assert.match(read(hold), /slot overflow save failed: .*disk floor\. Free disk space and the watcher will retry automatically/);
  assert.deepEqual(fs.readFileSync(file), different);
  r = run(env, 'slotqueueheal');
  assert.match(r.out, /overflow saved and verified/);
  assert.match(r.out, /released: only rebuildable or already saved leftovers/);
  assert(!fs.existsSync(file) && !fs.existsSync(hold));
  assert.equal(archives().length, 2);
  const waiting = attempt('opus3297-waiting', 5);
  r = take(waiting);
  assert.equal(r.status, 0, r.out);
  assert(r.out.includes(`slot ${name} taken`), r.out);
  release(waiting);

  // A confirmed result branch is not enough to delete overflow it did not carry.
  const trim = (...args) => run(env, 'slotleftovertrim', name, ...args);
  const old = new Date(Date.now() - 25 * 60 * 60 * 1000);
  fs.utimesSync(saved, old, old);
  r = trim();
  assert.match(r.out, /saved file not proven on the source relay/);
  assert(fs.existsSync(saved));
  fs.cpSync(saved, relayed, { recursive: true });
  fs.unlinkSync(path.join(relayed, 'source.json'));
  const relayFile = path.join(relayed, 'files', rel);
  assert.deepEqual(fs.readFileSync(relayFile), payload);
  // Re-read the replacement even when a same-size file was already staged on this path.
  git(['-c', 'core.autocrlf=false', 'add', '--renormalize', '.'], relayWork);
  commit('verified leftovers');
  assert.equal(git(['rev-parse', `HEAD:${tree}/out_new/slot_leftovers/files/${rel}`], relayWork),
    git(['hash-object', '--no-filters', relayFile], relayWork), 'the proof commit carries the saved bytes');
  git(['--git-dir', relayRemote, 'fetch', '-q', relayWork, `+${ref}:refs/heads/${ref}`], tmp);
  git(['--git-dir', relayMirror, 'fetch', '-q', 'origin'], tmp);
  r = trim('dry');
  assert.match(r.out, /would remove relayed saved-leftovers/);
  assert(fs.existsSync(saved), 'a janitor preview leaves the folder');
  r = trim();
  assert.match(r.out, /removed relayed saved-leftovers/);
  assert(!fs.existsSync(saved));
  assert.equal(archives().length, 1, 'the other save stays');
  console.log(`PASS 3297 ${kind}: over-cap save, duplicate recovery, disk floor refusal, watcher retry and exact relay retention`);
}

async function lifecycle({ tmp, vt, attempt, slot, holders, run, startReset, sleeper }, { one, two, changed }) {
  // two gpu jobs take the two gpu slots; a third waits (here: no wait) and is refused
  const a1 = attempt('opus1659a', 1), a2 = attempt('opus1659b', 2), a3 = attempt('opus1659c', 3);
  let r = run({}, 'slot', a1, 'new', one);
  assert.equal(r.status, 0, r.out);
  assert(/slot slot_gpu_1 taken/.test(r.out), r.out);
  const repo1 = path.join(slot('slot_gpu_1'), 'repo');
  assert.equal(fs.readFileSync(path.join(a1, 'slot_repo.txt'), 'utf8').trim(), repo1);
  assert.equal(git(['rev-parse', 'HEAD'], repo1), one);
  assert(!fs.existsSync(path.join(a1, 'checkouts.txt')), 'a slot is never listed for removal');
  assert.equal(holders('slot_gpu_1').length, 1, 'a holder keeps the lease');
  if (windows) {
    r = run({}, 'slotpayloads', a1, 'tracked');
    assert.equal(r.status, 0, r.out);
  }
  r = run({}, 'slot', a2, 'new', two);
  assert.equal(r.status, 0, r.out);
  assert(/slot slot_gpu_2 taken/.test(r.out), 'the second job takes the other gpu slot: ' + r.out);
  r = run({}, 'slot', a3, 'new', two);
  assert.notEqual(r.status, 0, 'no free gpu slot');
  assert(/no free gpu slot/.test(r.out), r.out);
  assert(!fs.existsSync(slot('slot_gpu_3')) && !fs.existsSync(slot('slot_gpu_4')), 'no extra slot directory at the disk threshold');
  const extra = attempt('opus1659extra', 4);
  const goodDisk = { PC_TEST_SPACE_FREE_MB: String((thresholdGb + 1) * 1024), OJ_LEAN_SLOT: '1' };
  r = run(goodDisk, 'slot', extra, 'new', windows ? one : two);
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /slot slot_gpu_3 taken/);
  if (windows) assert.match(r.out, /GiB linked before checkout/);
  assert(!fs.existsSync(slot('slot_gpu_4')), 'fourth slot stays lazy');
  const fourth = attempt('opus1659fourth', 5);
  r = run({ PC_TEST_SPACE_FREE_MB: String((thresholdGb + 1) * 1024) }, 'slot', fourth, 'new', two);
  assert.equal(r.status, 0, r.out);
  assert.match(r.out, /slot slot_gpu_4 taken/);
  if (windows) {
    const repo3 = path.join(slot('slot_gpu_3'), 'repo');
    const repo4 = path.join(slot('slot_gpu_4'), 'repo');
    const anchor = path.join(repo1, largeRelative);
    const linked = path.join(repo3, largeRelative);
    const neverChanged = path.join(repo4, largeRelative);
    const payload = (att, ...args) => {
      const result = run(goodDisk, 'slotpayloads', att, ...args);
      assert.equal(result.status, 0, result.out);
    };
    assert.equal(fs.statSync(linked, { bigint: true }).ino, fs.statSync(anchor, { bigint: true }).ino, 'cold checkout seeded the same inode');
    for (const att of [a1, extra, fourth]) payload(att, 'tracked');
    assert.equal(fs.statSync(anchor).nlink, 4, 'one inode for the pool and all three slots');
    assert.equal(fs.statSync(linked, { bigint: true }).ino, fs.statSync(anchor, { bigint: true }).ino);
    assert.throws(() => fs.writeFileSync(linked, 'do not overwrite shared bytes'), /EPERM|EACCES/);

    const ship = path.join('gen', 'example.res');
    const built = path.join(vt, 'installed_fixture');
    const installedShip = path.join(built, ship);
    const originalShip = path.join(repo1, 'godot', ship);
    const linkedShip = path.join(repo3, 'godot', ship);
    const stamp = new Date('2026-10-15T12:00:00Z');
    for (const file of [installedShip, originalShip]) {
      write(file, Buffer.alloc(2 ** 20, 7));
      fs.utimesSync(file, stamp, stamp);
    }
    payload(a1, 'ships');
    payload(extra, 'seedships', built);
    assert.equal(fs.statSync(linkedShip).mtimeMs, stamp.getTime());
    assert.equal(fs.statSync(linkedShip, { bigint: true }).ino, fs.statSync(originalShip, { bigint: true }).ino);
    const shipCopy = spawnSync('robocopy.exe', [path.dirname(installedShip), path.dirname(linkedShip), '/E', '/R:0', '/W:0']);
    assert.equal(shipCopy.status, 0, String(shipCopy.stdout));

    const importPath = path.join('godot', '.godot', 'imported', 'example.ctex');
    const importStamp = input => path.join(path.dirname(input), 'example.md5');
    const fleet = att => path.join(att, 'new_ships_identity.txt');
    write(path.join(repo1, importPath), Buffer.alloc(2 ** 20, 8));
    write(importStamp(path.join(repo1, importPath)), 'fixture source and dest hashes');
    for (const att of [a1, extra, fourth]) write(fleet(att), 'same fleet stamp');
    payload(a1, 'imports', fleet(a1), process.execPath);
    payload(extra, 'seedimports', fleet(extra), process.execPath);
    payload(fourth, 'seedimports', fleet(fourth), process.execPath);
    const imported = path.join(repo3, importPath);
    assert.equal(fs.statSync(imported, { bigint: true }).ino, fs.statSync(path.join(repo1, importPath), { bigint: true }).ino);
    assert.equal(fs.readFileSync(importStamp(imported), 'utf8'), 'fixture source and dest hashes');
    assert(!fs.existsSync(path.join(repo4, importPath)), 'another pin never seeds from this import receipt');
    console.log('PASS cold slots: identical pinned files, ships and imports link before checkout, copy or import');
    r = run(goodDisk, 'slot', extra, 'old', changed);
    assert.equal(r.status, 0, r.out);
    assert.equal(fs.readFileSync(linked)[0], 6, 'new pin creates a private replacement');
    assert.equal(fs.readFileSync(neverChanged)[0], 5, 'the third pin change cannot affect the fourth slot');
    assert.equal(fs.readFileSync(anchor)[0], 5, 'the first slot keeps its pinned bytes');
    assert.equal(run({}, 'slot', fourth, 'new', two).status, 0, 'a legacy writer gets private slot files');
    assert.equal(fs.statSync(neverChanged).nlink, 1);
    fs.writeFileSync(neverChanged, Buffer.alloc(2 ** 20, 5));
    console.log('PASS slot payloads: 3 MiB becomes 1 MiB across three NTFS checkouts, shared writes are blocked, and changed pins are private');

    const sourceBake = path.join(slot('slot_gpu_1'), 'world_bakes_v3');
    const newMap = 'a'.repeat(64) + '.bake';
    r = run({}, 'worldcache', a1, 'open');
    assert.equal(r.status, 0, r.out);
    write(path.join(sourceBake, newMap), 'finished world bake');
    write(path.join(sourceBake, newMap + '.tmp'), 'unfinished bake');
    write(path.join(sourceBake, 'used.json'), '{}');
    r = run({}, 'worldcache', a1, 'save');
    assert.equal(r.status, 0, r.out);
    r = run({}, 'worldcache', extra, 'open');
    assert.equal(r.status, 0, r.out);
    const reader = fs.readFileSync(path.join(extra, 'world_cache.txt'), 'utf8').trim();
    assert.notEqual(reader, sourceBake);
    assert.equal(fs.readFileSync(path.join(reader, newMap), 'utf8'), 'finished world bake');
    assert.equal(fs.statSync(path.join(reader, newMap)).nlink, 3);
    assert(!fs.existsSync(path.join(reader, newMap + '.tmp')) && !fs.existsSync(path.join(reader, 'used.json')));
    console.log('PASS world cache: slots share completed maps, not writer temp files or the used index');
  }
  assert.equal(run({}, 'slotrelease', fourth).status, 0);
  assert.equal(run({}, 'slotrelease', extra).status, 0);
  console.log('PASS slots cold: 3 and 4 wait at the disk threshold and seed on first use above it');

  if (windows) return; // Linux process and lock races.
  // Keep the extra slots out of the original two-slot reset and lease race cases.
  for (const name of ['slot_gpu_3', 'slot_gpu_4']) write(path.join(slot(name), 'hold.txt'), 'extra slot fixture\n');
  r = run({ OJ_SLOT_KIND: 'bogus' }, 'slot', a3, 'new', two);
  assert(r.status !== 0 && /gpu or cpu/.test(r.out), 'an unknown slot kind is refused: ' + r.out);

  // the job's own work in the slot (a tracked change and a new file) is saved into its attempt before the next reset;
  // the import cache and .import sidecars stay warm; an ignored build file goes
  write(path.join(repo1, 'godot', 'project.godot'), 'changed by the job\n');
  write(path.join(repo1, 'godot', 'probe_result.json'), '{"ok":true}\n');
  write(path.join(repo1, 'godot', '.godot', 'imported', 'x.ctex'), 'cache\n');
  write(path.join(repo1, 'godot', 'project.godot.import'), 'sidecar\n');
  r = run({}, 'slot', a1, 'old', two);
  assert.equal(r.status, 0, r.out);
  assert(/saved 1 changed and 1 new file/.test(r.out), 'leftovers saved: ' + r.out);
  const saved = path.join(a1, 'out_new', 'slot_leftovers');
  assert(fs.readFileSync(path.join(saved, 'changes.patch'), 'utf8').includes('changed by the job'));
  assert.equal(fs.readFileSync(path.join(saved, 'files', 'godot', 'probe_result.json'), 'utf8'), '{"ok":true}\n');
  assert.equal(git(['rev-parse', 'HEAD'], repo1), two, 'the same slot is reset to the second pin');
  assert.equal(git(['status', '--porcelain', '--untracked-files=no'], repo1), '', 'tracked files match the pin');
  assert(!fs.existsSync(path.join(repo1, 'godot', 'probe_result.json')), 'the job file is gone from the slot');
  assert(fs.existsSync(path.join(repo1, 'godot', '.godot', 'imported', 'x.ctex')) && fs.existsSync(path.join(repo1, 'godot', 'project.godot.import')), 'the import cache stays warm');
  assert.equal(fs.readFileSync(path.join(a1, 'slots.txt'), 'utf8').trim().split(/\r?\n/).length, 2, 'both checkouts recorded');

  // the tail lets the slot go; the waiting job then gets it
  r = run({}, 'slotrelease', a1);
  assert(r.status === 0 && /let go/.test(r.out), r.out);
  assert.equal(holders('slot_gpu_1').length, 0, 'no holder after release');
  r = run({}, 'slot', a3, 'new', one);
  assert(r.status === 0 && /slot slot_gpu_1 taken/.test(r.out), 'a freed slot is taken again: ' + r.out);
  assert(!fs.existsSync(path.join(a1, 'out_old', 'slot_leftovers')), 'a clean slot saves nothing');

  // a commit made in the slot (no mirror branch holds it) also sets the slot aside, before any reset
  fs.rmSync(path.join(slot('slot_gpu_2'), 'hold.txt'), { force: true });
  const repo2 = path.join(slot('slot_gpu_2'), 'repo');
  git(['-c', 'user.name=f', '-c', 'user.email=f@example.invalid', 'commit', '-q', '--allow-empty', '-m', 'job commit'], repo2);
  const jobCommit = git(['rev-parse', 'HEAD'], repo2);
  run({}, 'slotrelease', a2);
  const a7 = attempt('opus1659g', 7);
  r = run({}, 'slot', a7, 'new', one);
  assert(r.status !== 0 && /slot held: the last job left HEAD at [0-9a-f]{40}/.test(r.out), 'a slot commit holds the slot: ' + r.out);
  assert.equal(git(['rev-parse', 'HEAD'], repo2), jobCommit, 'the commit is still checked out');
  run({}, 'slotrelease', a7);

  // a claimant whose new slot turns out to need the Board's look lets it go and takes the next free one (Artoo on PR 1728)
  run({}, 'slotrelease', a3);
  fs.rmSync(path.join(slot('slot_gpu_2'), 'hold.txt'));
  git(['checkout', '-q', '--detach', one], repo2);
  write(path.join(repo1, 'godot', 'big_result.bin'), 'x'.repeat(101));
  const aM = attempt('opus1659m', 8), jobM = sleeper();
  // Issue 3297 run 4 saves over-cap leftovers in a verified overflow copy; a full disk keeps the old hold-and-move-on path.
  r = run({ PC_TEST_LEFTOVER_CAP: '100', PC_TEST_SLOT_OWNER_PID: String(jobM), PC_TEST_SPACE_FREE_MB: String(pcFacts.disk.floorGb * 1024) }, 'slot', aM, 'new', two);
  assert(r.status === 0 && /slot held: the last job's leftovers/.test(r.out) && /slot slot_gpu_2 taken/.test(r.out), 'moves on to the next free slot: ' + r.out);
  assert(fs.existsSync(path.join(slot('slot_gpu_1'), 'hold.txt')) && fs.existsSync(path.join(repo1, 'godot', 'big_result.bin')), 'the held slot is kept as it is');
  assert.equal(git(['rev-parse', 'HEAD'], repo2), two);

  // a holder stopped abruptly leaves its marker; a new job takes the slot, and the old attempt's next checkout must not
  // touch it (Artoo on PR 1728: prove the holder, the owner token and the lease, fail closed on a stale mark)
  const tokM = fs.readFileSync(path.join(aM, 'slot.txt'), 'utf8').trim().split('|')[1];
  const markM = path.join(slot('slot_gpu_2'), `holder_${tokM}.txt`);
  const holderM = stopHolder(slot('slot_gpu_2'), tokM);
  process.kill(jobM, 'SIGKILL');
  assert(waitFor(() => gone(holderM) && gone(jobM), 10000), 'the holder and job have ended');
  assert(fs.existsSync(markM), 'the stopped holder left its marker');
  const aN = attempt('opus1659n', 9);
  r = run({}, 'slot', aN, 'new', one);
  assert.equal(r.status, 0, 'a new job takes the freed slot: ' + r.out);
  assert.equal(git(['rev-parse', 'HEAD'], repo2), one);
  r = run({}, 'slot', aM, 'old', two);
  assert(r.status !== 0 && /no longer held for this attempt/.test(r.out), 'the old attempt is refused: ' + r.out);
  assert.equal(git(['rev-parse', 'HEAD'], repo2), one, "the new job's slot is untouched");
  assert(!fs.existsSync(markM), 'the new holder cleared the stale marker');
  run({}, 'slotrelease', aN);

  // a holder that dies while its job is mid-reset (Artoo on PR 1728): a claimant that gets the lease waits on the slot's
  // reset lock, the dying job's reset fails at its last check, and the claimant's reset runs after it
  const aP = attempt('opus1659p', 10), aQ = attempt('opus1659q', 11), jobP = sleeper();
  r = run({ PC_TEST_SLOT_OWNER_PID: String(jobP) }, 'slot', aP, 'new', one);
  assert(r.status === 0 && /slot slot_gpu_2 taken/.test(r.out), r.out);
  const gateP = path.join(tmp, 'p.resume'), contendedQ = path.join(tmp, 'q.contended');
  const resetP = startReset({ PC_TEST_SLOT_RESET_GATE: gateP }, 'slot', aP, 'old', two);
  const tokP = fs.readFileSync(path.join(aP, 'slot.txt'), 'utf8').trim().split('|')[1];
  assert(waitFor(() => fs.existsSync(gateP + '.ready'), 20000), 'the reset is in flight, holding its lock');
  const holderP = stopHolder(slot('slot_gpu_2'), tokP);
  process.kill(jobP, 'SIGKILL');   // the whole job went down mid-reset
  assert(waitFor(() => gone(jobP) && gone(holderP), 10000), 'the dead job and holder have ended');
  const resetQ = startReset({ PC_TEST_SLOT_RESET_CONTENDED: contendedQ }, 'slot', aQ, 'new', one);
  // The second reset must actually try the lock before the first one proceeds.
  assert(waitFor(() => fs.existsSync(contendedQ), 20000), 'the claimant waited for the reset lock');
  write(gateP, '');
  const resultP = await finishReset(resetP, 20000, 'the first reset ends');
  r = await resetQ;
  assert(resultP.status !== 0 && /was lost during the reset/.test(resultP.out), 'the dying job fails at its last check: ' + resultP.out + ' | claimant: ' + r.out);
  assert(r.status === 0 && /slot slot_gpu_2 taken/.test(r.out), 'the claimant took the slot after waiting: ' + r.out);
  assert.equal(git(['rev-parse', 'HEAD'], repo2), one, "the claimant's pin, applied after the dying reset");
  run({}, 'slotrelease', aQ);

  // Artoo on PR 1728: the holder dies after the checkout returned while the job still runs (copying ships, Godot); no
  // claimant may take the slot until the job's own process has ended
  const aR = attempt('opus1659r', 12), aS = attempt('opus1659s', 13), jobR = sleeper();
  r = run({ PC_TEST_SLOT_OWNER_PID: String(jobR) }, 'slot', aR, 'new', two);
  assert(r.status === 0 && /slot slot_gpu_2 taken/.test(r.out), r.out);
  const tokR = fs.readFileSync(path.join(aR, 'slot.txt'), 'utf8').trim().split('|')[1];
  const holderR = stopHolder(slot('slot_gpu_2'), tokR);
  assert(waitFor(() => gone(holderR), 10000), 'the holder has ended while the job is still live');
  r = run({}, 'slot', aS, 'new', one);
  assert(r.status !== 0 && /no free gpu slot/.test(r.out), 'the job still runs, so its slot is not free: ' + r.out);
  assert.equal(git(['rev-parse', 'HEAD'], repo2), two, "the running job's checkout is untouched");
  process.kill(jobR, 'SIGKILL');
  assert(waitFor(() => gone(jobR), 10000), 'the dead job has ended');
  r = run({}, 'slot', aS, 'new', one);
  assert.equal(r.status, 0, 'once the job has ended the slot is taken: ' + r.out);
  assert.equal(git(['rev-parse', 'HEAD'], repo2), one);
  run({}, 'slotrelease', aS);

  // Artoo on PR 1728: on the PC the recorded parent is the long-lived watcher shell, not the job. The holder dies, the
  // job's tail runs while that parent lives on, and the next claimant gets the slot without the parent exiting
  const aT = attempt('opus1659t', 14), aU = attempt('opus1659u', 15), watcher = sleeper();
  r = run({ PC_TEST_SLOT_OWNER_PID: String(watcher) }, 'slot', aT, 'new', two);
  assert(r.status === 0 && /slot slot_gpu_2 taken/.test(r.out), r.out);
  const tokT = fs.readFileSync(path.join(aT, 'slot.txt'), 'utf8').trim().split('|')[1];
  const holderT = stopHolder(slot('slot_gpu_2'), tokT);
  assert(waitFor(() => gone(holderT), 10000), 'the holder has ended while the watcher is still live');
  r = run({}, 'slot', aU, 'new', one);
  assert(r.status !== 0 && /no free gpu slot/.test(r.out), 'before the tail the slot is still the job\'s: ' + r.out);
  r = run({}, 'slotrelease', aT);
  assert(r.status === 0, r.out);
  assert.match(r.out, /let go \(lease already free\)/, 'a dead holder must not use the 30 s tail wait');
  assert(/^released /m.test(fs.readFileSync(path.join(slot('slot_gpu_2'), 'owner.txt'), 'utf8')), 'the tail marked its token released');
  r = run({}, 'slot', aU, 'new', one);
  assert(r.status === 0 && /slot slot_gpu_2 taken/.test(r.out) && !gone(watcher), 'the claimant takes the slot while the parent lives on: ' + r.out);
  const ownerU = fs.readFileSync(path.join(slot('slot_gpu_2'), 'owner.txt'), 'utf8');
  r = run({}, 'slotrelease', aT);
  assert.equal(fs.readFileSync(path.join(slot('slot_gpu_2'), 'owner.txt'), 'utf8'), ownerU, "a late tail leaves the next job's owner.txt alone");
  run({}, 'slotrelease', aU);
  process.kill(watcher, 'SIGKILL');

  // Astra run 5 on PR 1835: a hold that appears after a claimant took the lease (the PC daemon restoring an edited Board
  // hold while the claimant was between its looks) is read again under the lease and the reset lock; the claimant lets
  // the slot go and nothing in it is touched. The PC daemon's marker while it is cleared holds the slot as well.
  const head2 = git(['rev-parse', 'HEAD'], repo2);
  const aV = attempt('opus1835v', 16), gateV = path.join(tmp, 'v.resume');
  const resetV = startReset({ PC_TEST_SLOT_RESET_GATE: gateV }, 'slot', aV, 'new', two);
  assert(waitFor(() => fs.existsSync(gateV + '.ready'), 20000), 'the claimant holds the lease and is about to reset');
  const boardHold = 'pc_daemon in flight: attempt X token Y\r\nBoard: keep this slot, checking a survivor\r\n';
  fs.writeFileSync(path.join(slot('slot_gpu_2'), 'hold.txt'), boardHold);
  write(path.join(repo2, 'godot', 'survivor_output.bin'), 'still being written\n');
  write(gateV, '');
  const resultV = await finishReset(resetV, 30000, 'the claimant ends');
  assert(resultV.status !== 0 && /slot held: .*set aside \(hold\.txt\) after this attempt took it/.test(resultV.out) && /no free gpu slot/.test(resultV.out), 'the claimant lets the held slot go: ' + resultV.out);
  assert.equal(fs.readFileSync(path.join(slot('slot_gpu_2'), 'hold.txt'), 'utf8'), boardHold, 'the Board hold is intact');
  assert.equal(fs.readFileSync(path.join(repo2, 'godot', 'survivor_output.bin'), 'utf8'), 'still being written\n', 'the checkout is untouched');
  assert.equal(git(['rev-parse', 'HEAD'], repo2), head2);
  assert(waitFor(() => holders('slot_gpu_2').length === 0, 15000), 'its holder let the lease go');
  fs.renameSync(path.join(slot('slot_gpu_2'), 'hold.txt'), path.join(slot('slot_gpu_2'), `hold.txt.${'f'.repeat(32)}.clearing`));
  r = run({}, 'slot', attempt('opus1835w', 17), 'new', two);
  assert(r.status !== 0 && /no free gpu slot/.test(r.out), 'a marker being cleared holds the slot too: ' + r.out);
  assert.equal(fs.readFileSync(path.join(repo2, 'godot', 'survivor_output.bin'), 'utf8'), 'still being written\n');

  // Artoo on PR 1835 (Astra run 6): a release (the PC daemon's cleanup after a refused launch) only lets go the slot this
  // attempt holds. A stale or edited receipt, or a lease the caller no longer matches, keeps the other owner's slot.
  fs.rmSync(path.join(slot('slot_gpu_2'), `hold.txt.${'f'.repeat(32)}.clearing`));
  const aX = attempt('opus1835x', 18), aY = attempt('opus1835y', 19), ownerX = sleeper();
  r = run({ PC_TEST_SLOT_OWNER_PID: String(ownerX) }, 'slot', aX, 'new', two);
  assert(r.status === 0 && /taken/.test(r.out), r.out);
  const receiptX = fs.readFileSync(path.join(aX, 'slot.txt'), 'utf8').trim(), [dirX, tokX] = receiptX.split('|');
  const ownerTxtX = fs.readFileSync(path.join(dirX, 'owner.txt'), 'utf8');
  const keptX = why => {
    assert.equal(fs.readFileSync(path.join(dirX, 'owner.txt'), 'utf8'), ownerTxtX, why + ': owner.txt untouched');
    assert(!fs.existsSync(path.join(dirX, `release_${tokX}`)) && fs.existsSync(path.join(dirX, `holder_${tokX}.txt`)), why + ': the holder keeps the lease');
  };
  fs.writeFileSync(path.join(aY, 'slot.txt'), receiptX + '\r\n');
  r = run({ OJ_SLOT_EXPECT: receiptX }, 'slotrelease', aY);
  assert(r.status !== 0 && /slot kept: owner\.txt .* does not name this attempt and token/.test(r.out.replace(/\s+/g, ' ')), 'a copied receipt is refused: ' + r.out);
  keptX('copied receipt with a lease');
  r = run({}, 'slotrelease', aY);
  assert(r.status === 0 && /left alone/.test(r.out), 'the tail of another attempt leaves the slot alone: ' + r.out);
  keptX('copied receipt, tail');
  r = run({ OJ_SLOT_EXPECT: `${dirX}|${'0'.repeat(32)}` }, 'slotrelease', aX);
  assert(r.status !== 0 && /slot kept: slot\.txt .* no longer matches the lease/.test(r.out.replace(/\s+/g, ' ')), 'a receipt that is not the given lease is refused: ' + r.out);
  keptX('lease mismatch');
  fs.renameSync(path.join(aX, 'slot.txt'), path.join(aX, 'slot.txt.away'));
  r = run({ OJ_SLOT_EXPECT: receiptX }, 'slotrelease', aX);
  assert(r.status !== 0 && /slot kept: no slot\.txt/.test(r.out.replace(/\s+/g, ' ')), 'a missing receipt with a lease is refused: ' + r.out);
  keptX('missing receipt');
  fs.renameSync(path.join(aX, 'slot.txt.away'), path.join(aX, 'slot.txt'));
  r = run({ OJ_SLOT_EXPECT: receiptX }, 'slotrelease', aX);
  assert(r.status === 0 && /let go/.test(r.out), r.out);
  assert(/^released /m.test(fs.readFileSync(path.join(dirX, 'owner.txt'), 'utf8')), 'the matching lease is let go');
  process.kill(ownerX, 'SIGKILL');

  console.log('PASS slots live: two GPU slots then none, leftovers saved before reset, warm import cache, scoped releases, and late holds kept');
}

function cpuSlot({ tmp, attempt, slot, holders, run, sleeper }, { one, two }) {
  // the lease ends with the job's process, with no release from the tail
  const sleeperPid = sleeper();
  const a4 = attempt('opus1659d', 4);
  let r = run({ PC_TEST_SLOT_OWNER_PID: String(sleeperPid), OJ_SLOT_KIND: 'cpu' }, 'slot', a4, 'new', one);
  assert(r.status === 0 && /slot slot_cpu taken/.test(r.out), r.out);
  assert.equal(holders('slot_cpu').length, 1);
  process.kill(sleeperPid, 'SIGKILL');
  assert(waitFor(() => holders('slot_cpu').length === 0, 15000), 'the holder lets go once the job process is gone');

  // If the CPU overflow save would cross the floor, the failed job leaves the checkout and the next job skips it.
  const repoCpu = path.join(slot('slot_cpu'), 'repo');
  write(path.join(repoCpu, 'godot', 'big_result.bin'), 'x'.repeat(101));
  const a5 = attempt('opus1659e', 5);
  r = run({ OJ_SLOT_KIND: 'cpu', PC_TEST_LEFTOVER_CAP: '100', PC_TEST_SPACE_FREE_MB: String(pcFacts.disk.floorGb * 1024) }, 'slot', a5, 'new', two);
  assert(r.status !== 0 && /slot held/.test(r.out), 'unsaveable leftovers stop the reset: ' + r.out);
  assert(fs.existsSync(path.join(slot('slot_cpu'), 'hold.txt')) && fs.existsSync(path.join(repoCpu, 'godot', 'big_result.bin')), 'the slot is kept as it is');
  run({}, 'slotrelease', a5);
  const a6 = attempt('opus1659f', 6);
  r = run({ OJ_SLOT_KIND: 'cpu' }, 'slot', a6, 'new', two);
  assert(r.status !== 0 && /no free cpu slot/.test(r.out), 'a held slot is skipped: ' + r.out);

  // a slot whose folder is a link is refused before anything is reset
  if (!windows) {
    fs.rmSync(slot('slot_cpu'), { recursive: true, force: true });
    fs.mkdirSync(path.join(tmp, 'elsewhere'));
    fs.symlinkSync(path.join(tmp, 'elsewhere'), slot('slot_cpu'));
    r = run({ OJ_SLOT_KIND: 'cpu' }, 'slot', a6, 'new', two);
    assert(r.status !== 0 && /not a plain folder/.test(r.out), 'a linked slot is refused: ' + r.out);
  }
  console.log('PASS slots CPU: release by process end, disk floor and linked slots refused');
}

const origins = ['published', 'unpushed', 'descendant', 'unavailable'];
const cases = {
  sky: ({ tmp }) => skyFiles(tmp),
  stage7,
  legacyStage7,
  stray,
  overlay,
  benchHook,
  benchPinSwitch,
  ...Object.fromEntries(origins.map(state => [state, (fixture, pins) => originCase(fixture, pins, state)])),
  pullHead: pullHeadSlot,
  quarantineRecovery,
  publication: codexPublished,
  pins: comparePins,
  base: baseConflict,
  fleet: warmFleet,
  imports: importCache,
  checkpoint: resumeImport,
  freshCheckpoint: freshAttemptCheckpoint,
  holds: heldSlots,
  heal: healSlotCopies,
  healFailed: healAgedFailedHold,
  overflow: overflowSlot,
  cpuOverflow: (fixture, pins) => overflowSlot(fixture, pins, 'cpu'),
  life: lifecycle,
  cpu: cpuSlot,
};

async function runCase(name, tmp, source, pins) {
  const start = performance.now();
  const fixture = makeFixture(tmp, source);
  try {
    await cases[name](fixture, pins);
  } finally {
    await fixture.cleanup();
    console.log('TIME slot fixture ' + name + ' ' + ((performance.now() - start) / 1000).toFixed(2) + ' s');
  }
}

async function main() {
  staticContract();
  const baseOnly = process.argv.includes('--base-conflict-only');
  if (process.argv.includes('--sky-only')) {
    if (!baseOnly) skyFiles();
    return;
  }
  const stageOnly = !baseOnly && process.argv.includes('--stage7-only');
  const warmOnly = process.argv.includes('--warm-fleet-only');
  if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).error) {
    if (!baseOnly) skyFiles();
    if (process.env.CI && !windows) throw new Error(shell + ' is required in CI');
    console.log('SKIP slot fixtures: they need pwsh (Linux CI runs them)');
    return;
  }
  const order = process.argv.includes('--quarantine-only') ? ['quarantineRecovery'] : process.argv.includes('--pull-head-only') ? ['pullHead'] : process.argv.includes('--holds-only') ? ['holds'] : process.argv.includes('--heal-only') ? ['heal', 'healFailed', 'overflow', 'cpuOverflow'] :
    process.argv.includes('--imports-only') ? ['imports', 'checkpoint', 'freshCheckpoint'] : process.argv.includes('--bench-hook-only') ? ['benchHook', 'benchPinSwitch']
    : process.argv.includes('--rehabilitate-only') ? ['stray'] : baseOnly ? ['pins', 'base'] : stageOnly ? ['stage7', 'legacyStage7', 'stray', 'overlay', 'sky'] : warmOnly
    ? ['stage7', ...origins, 'pullHead', 'quarantineRecovery', 'publication', 'pins', 'base', 'fleet', 'sky']
    // Start the largest independent roots first. The dependent cold/reset cases keep the same warm slots.
    : ['life', 'stage7', 'holds', 'base', 'fleet', 'stray', 'heal', 'healFailed', 'overflow', 'cpuOverflow', 'imports', 'checkpoint', 'freshCheckpoint', 'benchHook', 'benchPinSwitch', ...(windows ? [] : ['cpu']), ...origins, 'pullHead', 'quarantineRecovery', 'publication', 'legacyStage7', 'overlay', 'pins', 'sky'];
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'opus-slots-'));
  try {
    const { source, pins } = seedSource(tmp);
    const failures = [];
    async function lane() {
      while (order.length) {
        const name = order.shift(), dir = path.join(tmp, name);
        fs.mkdirSync(dir);
        try {
          const worker = new Worker(__filename, { workerData: { name, tmp: dir, source, pins } });
          const [status] = await once(worker, 'exit');
          if (status !== 0) throw new Error('worker exited ' + status);
        } catch (error) {
          failures.push(new Error(name + ': ' + error.message, { cause: error }));
        }
      }
    }
    // Limit simultaneous PowerShell processes and their holder children, even on a large PC.
    await Promise.all(Array.from({ length: Math.min(3, order.length) }, lane));
    if (failures.length) throw new AggregateError(failures, 'Slot fixture failures');
  } finally {
    removeTestDir(tmp);
  }
}

(workerData ? runCase(workerData.name, workerData.tmp, workerData.source, workerData.pins) : main()).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
