// PC/Linux Godot rules check against the reviewed saved results in ../saved.
'use strict';
const fs = require('fs'), os = require('os'), path = require('path');
const { spawn } = require('child_process');
const T = path.resolve(__dirname, '..'), P = path.resolve(T, '../..');
const S = JSON.parse(fs.readFileSync(path.join(T, 'scenarios.json'), 'utf8'));
const godot = process.env.GODOT || 'godot', windows = process.platform === 'win32';
let root, failures = 0;
function say(line) {
  console.log(line);
  fs.appendFileSync(path.join(root, 'parity_log.txt'), line + '\n');
}
function positive(name, fallback) {
  const value = process.env[name] === undefined ? fallback : Number(process.env[name]);
  if (!Number.isSafeInteger(value) || value < 1) throw new Error(`${name} must be a positive integer`);
  return value;
}
function present(file) { return fs.existsSync(file) && fs.statSync(file).size > 0; }
function read(file) { return fs.existsSync(file) ? fs.readFileSync(file, 'utf8').replace(/\r\n/g, '\n') : ''; }
function result(r) { return (r.error || r.signal || String(r.code)) + (r.timeout ? ', timeout' : ''); }
function cleanExit(r) { return r.code === 0 && !r.timeout && !r.error; }
function cleanGodot(r, log) {
  const error = read(log).split('\n').find(line => line.includes('SCRIPT ERROR'));
  if (error) say(`  ${log}: ${error.trim()}`);
  return cleanExit(r) && !error;
}
async function waitForAll(tasks) {
  const failed = (await Promise.allSettled(tasks)).find(r => r.status === 'rejected');
  if (failed) throw failed.reason;
}
function paused() {
  if (!windows || !process.env.USERPROFILE) return false;
  const file = path.join(process.env.USERPROFILE, 'Downloads', 'voidsworn_test', 'gpu_go.txt');
  try {
    return /^GPU not cleared: paused by the Board\b/i.test(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
  } catch (e) {
    if (e.code === 'ENOENT') return false;
    throw e;
  }
}
async function withRunRoot(check) {
  const chosen = process.env.PARITY_RUN_ROOT;
  const temp = path.resolve(process.env.RUNNER_TEMP || os.tmpdir());
  const dir = chosen ? path.resolve(chosen) : fs.mkdtempSync(path.join(temp, 'voidsworn-parity-'));
  // Keep caller-selected output and GitHub's parity evidence available for inspection.
  const owned = !chosen && process.env.GITHUB_ACTIONS !== 'true';
  const created = owned ? fs.lstatSync(dir) : null;
  let code = 1;
  try {
    fs.mkdirSync(dir, { recursive: true });
    if (fs.readdirSync(dir).length) throw new Error(`PARITY_RUN_ROOT must be empty: ${dir}`);
    code = await check(dir);
  } finally {
    if (owned) {
      try {
        if (paused()) console.log(`Parity scratch kept during the PC pause: ${dir}`);
        else {
          const current = fs.lstatSync(dir, { throwIfNoEntry: false });
          if (current) {
            if (!current.isDirectory() || current.dev !== created.dev || current.ino !== created.ino) throw new Error('directory was replaced');
            fs.rmSync(dir, { recursive: true, force: true, maxRetries: 3, retryDelay: 100 });
            console.log(`Parity scratch removed: ${dir}`);
          }
        }
      } catch (e) {
        console.error(`FAIL: could not clean up parity scratch at ${dir}: ${e.message}`);
        code = 1;
      }
    }
  }
  return code;
}
function isolated(dir) {
  fs.mkdirSync(dir, { recursive: true });
  // Windows Godot uses APPDATA rather than XDG_DATA_HOME. Isolate both, including the engine log.
  return { ...process.env, XDG_DATA_HOME: dir, APPDATA: dir };
}
function execute(exe, args, log, env = process.env, seconds = 300, start = false) {
  return new Promise(resolve => {
    const fd = fs.openSync(log, 'w');
    let child, timeout = false, error;
    try {
      if (windows && start) {
        // start /b launches Godot separately; /wait keeps its exit code and lifetime attached to the worker.
        const quote = s => {
          if (/["\r\n%]/.test(s)) throw new Error('unsupported character in Windows worker path');
          return `"${s}"`;
        };
        const script = log + '.cmd';
        fs.writeFileSync(script, '@echo off\r\nstart "" /b /wait ' + [exe, ...args].map(quote).join(' ') + '\r\nexit /b %errorlevel%\r\n');
        child = spawn(process.env.ComSpec || 'cmd.exe', ['/d', '/s', '/c', `call "${script}"`], { env, windowsHide: true, windowsVerbatimArguments: true, stdio: ['ignore', fd, fd] });
      } else child = spawn(exe, args, { env, windowsHide: true, stdio: ['ignore', fd, fd] });
    } catch (e) {
      fs.closeSync(fd); resolve({ code: null, error: e.message }); return;
    }
    const timer = setTimeout(() => {
      timeout = true;
      if (windows) {
        // Stop only this owned worker and its child, then wait for close before inspecting records.
        const killer = spawn('taskkill.exe', ['/pid', String(child.pid), '/t', '/f'], { windowsHide: true, stdio: ['ignore', fd, fd] });
        // If Windows refuses termination, retain the wait handle. Killing only cmd would orphan Godot
        // and let it write records while comparisons or diagnostic reruns are already in progress.
        killer.on('error', e => { error = 'watchdog could not stop worker tree: ' + e.message; });
        killer.on('close', code => { if (code !== 0) error = 'watchdog could not stop worker tree, taskkill exit ' + code; });
      } else child.kill('SIGKILL');
    }, seconds * 1000);
    child.on('error', e => { error = e.message; });
    child.on('close', (code, signal) => {
      clearTimeout(timer); fs.closeSync(fd); resolve({ code, signal, timeout, error });
    });
  });
}
function gd(args, log, env, seconds = 300, start = false) {
  return execute(godot, ['--headless', '--path', P, '--script', 'res://rules/test/parity_main.gd', '--', ...args], log, env, seconds, start);
}
function checked(label, ok, details = '') {
  say(`  ${label}: ${ok ? 'PASS' : 'FAIL'}${details ? ' (' + details + ')' : ''}`);
  if (!ok) failures++;
}
async function verifyBattles(manifest) {
  const retryDir = path.join(root, 'retries');
  fs.mkdirSync(retryDir, { recursive: true });
  for (const w of manifest.workers) {
    if (!cleanGodot(w.godot, w.log) || !read(w.log).split('\n').includes(`batch ${w.names.length} battles -> ${path.join(root, 'out')}`)) {
      checked(`worker ${w.id}`, false, `batch exit ${result(w.godot)}; see ${w.log}`);
    }
  }
  for (const name of manifest.names) {
    const w = manifest.workers.find(w => w.names.includes(name));
    const b = path.join(root, 'out', name + '.jsonl');
    const log = read(w.log), code = log.match(new RegExp(`^batch result ${name} exit ([0-9]+)$`, 'm'));
    const section = log.split(`batch start ${name}\n`)[1]?.split(/^batch (?:start|result) /m)[0] || '';
    if (!present(b) || !code) {
      // Diagnostics never repair the batch result or overwrite its records.
      const retry = path.join(retryDir, name + '.jsonl'), retryLog = path.join(retryDir, name + '.log');
      const r = await gd(['scenario', name, retry, '-1', w.file], retryLog, isolated(path.join(retryDir, 'user_' + name)), manifest.retrySeconds);
      const alone = cleanExit(r) && present(retry);
      checked(`battle ${name}`, false, `never ran in its batch; ${alone ? 'passes alone' : 'fails alone too'}, exit ${result(r)}`);
      if (!alone) say(read(retryLog).trim());
      continue;
    }
    const ok = code[1] === '0' && !/SCRIPT ERROR|NOT PORTED:/.test(section);
    checked(`battle ${name}`, ok, ok ? 'Godot ran it cleanly' : `batch exit ${code[1]}`);
    if (!ok) {
      const errors = section.split('\n').filter(l => /SCRIPT ERROR|NOT PORTED:/.test(l));
      if (errors.length) say(errors.join('\n'));
    }
  }
}
async function run(names = process.argv.slice(2)) {
  if (process.versions.node.split('.')[0] !== '22') throw new Error('Node major 22 is required; use voidsworn_test/node/node.exe');
  const count = positive('PARITY_WORKERS', 4), seconds = positive('PARITY_TIMEOUT_SECONDS', 1200);
  const retrySeconds = positive('PARITY_RETRY_SECONDS', 300);
  if (!names.length) names = Object.keys(S);
  if (new Set(names).size !== names.length || names.some(n => !Object.hasOwn(S, n) || !/^[a-zA-Z0-9_]+$/.test(n))) throw new Error('unknown or duplicate battle name');
  return withRunRoot(dir => {
    root = dir;
    failures = 0;
    return runChecks(names, count, seconds, retrySeconds);
  });
}
async function runChecks(names, count, seconds, retrySeconds) {
  for (const dir of ['golden', 'out', 'workers']) fs.mkdirSync(path.join(root, dir));
  const env = isolated(path.join(root, 'user')), started = Date.now();
  say(`Voidsworn rules check (Godot only, against the saved results): ${names.length} battles, ${Math.min(count, names.length)} workers`);
  say(`Started (UTC): ${new Date(started).toISOString()}; Node ${process.version}; Godot ${godot}`);
  say(`Records and log: ${root}`);
  say('[1/5] Tables: godot/rules/data/tables.json is the source (no export from the browser files)');
  say('[2/5] Random numbers: first 10,000 draws from 3 seeds...');
  for (const seed of ['1001', '7', '4242424242']) {
    const b = path.join(root, 'out', `prng_${seed}.txt`);
    const childLog = b + '.log', g = await gd(['prng', seed, '10000', b], childLog, env);
    const godotOk = cleanGodot(g, childLog);
    checked(`seed ${seed}`, godotOk && present(b));
  }
  say('[3/5] Math functions on all 316,090 inputs...');
  const math = path.join(root, 'golden/math.txt'), mathLog = path.join(root, 'out/math.txt');
  const R = require('../saved/records');
  fs.writeFileSync(math, R.unpack(R.HOME, R.manifest().files['math.txt']));
  const mg = await gd(['math', math], mathLog, env);
  const mathOk = cleanGodot(mg, mathLog);
  checked('math', mathOk, read(mathLog).split('\n').find(l => l.startsWith('math ')) || 'see out/math.txt');
  say('[4/5] Seeded battles, every action compared (state hash, PRNG state)...');
  const manifest = { names, retrySeconds, workers: [] };
  for (let id = 0; id < Math.min(count, names.length); id++) {
    const list = names.filter((_, i) => i % Math.min(count, names.length) === id);
    const file = path.join(root, 'workers', `part${id}.json`), log = path.join(root, 'workers', `godot${id}.log`);
    fs.writeFileSync(file, JSON.stringify(Object.fromEntries(list.map(n => [n, S[n]]))));
    manifest.workers.push({ id, names: list, file, log });
  }
  await waitForAll(manifest.workers.map(async w => {
    const workerEnv = isolated(path.join(root, 'workers', `user${w.id}`));
    w.godot = await gd(['batch', w.file, path.join(root, 'out')], w.log, workerEnv, seconds, true);
    say(`  worker ${w.id}: batch ended (${w.names.length} assigned battles; Godot exit ${result(w.godot)})`);
  }));
  fs.writeFileSync(path.join(root, 'batches.json'), JSON.stringify(manifest, null, 2));
  await verifyBattles(manifest);
  say('[4b] Threat overlay, rounds 1 to 3...');
  for (const name of ['s4', 's19', 's23']) {
    const b = path.join(root, 'out', `threat_${name}.json`);
    const childLog = b + '.log', g = await gd(['threat', name, b], childLog, env);
    const godotOk = cleanGodot(g, childLog);
    checked(`threat map ${name}`, godotOk && present(b));
  }
  say('[4c] Threads and the hard stop (s4, s23)...');
  const threadLog = path.join(root, 'out/thread.txt');
  const thread = await execute(godot, ['--headless', '--path', P, '--script', 'res://rules/test/thread_test.gd', '--', 's4', 's23'], threadLog, env);
  checked('threads', cleanGodot(thread, threadLog));
  say(read(threadLog).split('\n').filter(l => /^(thread test|hard stop|  halted)/.test(l)).join('\n'));
  const parityFailures = failures;
  say('[saved] Checking Godot results against the reviewed results in the repo...');
  const saved = require('../saved/check').check(root, { names, print: say });
  failures += saved.failures;
  const elapsed = (Date.now() - started) / 1000;
  say(`Whole rules parity step: ${elapsed.toFixed(3)} s`);
  fs.writeFileSync(path.join(root, 'summary.json'), JSON.stringify({ battles: names.length, workers: manifest.workers.length, failures, parity_failures: parityFailures, saved_failures: saved.failures, saved_seconds: saved.seconds, started_at: new Date(started).toISOString(), completed_at: new Date(started + elapsed * 1000).toISOString(), seconds: elapsed }, null, 2));
  if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, `\nWhole rules parity and saved-results step: ${elapsed.toFixed(3)} s (saved comparison: ${saved.seconds.toFixed(3)} s).\n`);
  say(failures ? `FAIL: ${failures} check(s) differ.` : 'PASS: every Godot battle matches the reviewed saved results.');
  return failures ? 1 : 0;
}
// Recheck saved batch evidence using the same comparison and missing-file diagnostics.
async function verify(savedRoot) {
  root = path.resolve(savedRoot); failures = 0;
  await verifyBattles(JSON.parse(read(path.join(root, 'batches.json'))));
  return failures ? 1 : 0;
}
module.exports = { run, verify, execute, isolated, withRunRoot };
if (require.main === module) run().then(c => { process.exitCode = c; }).catch(e => { console.error('FAIL: ' + e.stack); process.exitCode = 1; });
