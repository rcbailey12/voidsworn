'use strict';
// No GPU or real recipe writes. Each fixture job owns a process, just as the
// ship batch owns a cmd, and calls the real helper as its child.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { once } = require('node:events');
const { fork, spawnSync } = require('node:child_process');
const helper = require.resolve('../../../tools/pc/ship_recipe_lock');
const { runNext } = require('../../../tools/pc/gpu_queue');
const windows = process.platform === 'win32';

function worker() {
  const invoke = action => spawnSync(process.execPath, [helper, action], { stdio: 'inherit', timeout: windows ? 65000 : 25000 }).status;
  if (invoke('acquire') !== 0) process.exit(1);
  process.on('message', code => process.exit(invoke('release') === 0 ? code : 2));
  process.send('stages');
}

async function fixture() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ship-recipe-lock-'));
  const jobs = [];
  const recipe = path.join(root, 'recipe');
  const queue = path.join(root, 'queue');
  const running = path.join(queue, 'running');
  const name = 'next.bat';
  const marks = 'rem PC_GPU_QUEUE=staged\nrem PC_GPU_SHIP=chorus_C11\n';
  const waitFor = async (job, pattern, read = () => job.output) => {
    const end = Date.now() + (windows ? 25000 : 12000);
    while (!pattern.test(read())) {
      assert(Date.now() < end && job.child.exitCode === null, job.output || 'no ship status yet');
      await new Promise(resolve => setTimeout(resolve, 30));
    }
  };
  const start = (job, ship, seconds = windows ? 50 : 18) => {
    const res = path.join(root, job + '.log');
    const child = fork(__filename, ['worker'], { silent: true, env: { ...process.env,
      JOB_DIR: job, SHIP: ship, RECIPE: path.join(recipe, ship), RES: res, SHIP_LOCK_WAIT_SECONDS: String(seconds) } });
    const run = { child, res, output: '', entered: false, done: once(child, 'close') };
    child.stdout.on('data', bytes => { run.output += bytes; });
    child.stderr.on('data', bytes => { run.output += bytes; });
    child.on('message', () => { run.entered = true; });
    jobs.push(run);
    return run;
  };
  const ready = async run => {
    await waitFor(run, /acquired/);
    if (!run.entered) await once(run.child, 'message');
  };
  const exit = async (run, code) => {
    run.child.send(code);
    assert.equal((await run.done)[0], code, run.output);
  };
  const defer = async () => assert.equal(await runNext(root, name, {
    slots: { measure: async () => ({ ram: 100, disk: 100, diskFloor: 1 }), cleared: () => true, ramFloorGiB: 1 },
    operate: () => assert.fail('blocked ship must not spend a queue attempt')
  }), 3);
  try {
    fs.mkdirSync(running, { recursive: true });
    fs.mkdirSync(path.join(queue, 'logs'));
    fs.writeFileSync(path.join(queue, name), marks);
    fs.writeFileSync(path.join(running, 'preparing.bat'), marks);
    await defer();
    fs.unlinkSync(path.join(running, 'preparing.bat'));
    const first = start('first', 'chorus_C11');
    await ready(first);
    await defer();
    const admission = fs.readFileSync(path.join(queue, 'logs', 'gpu_admission.log'), 'utf8');
    assert.match(admission, /held by preparing\.bat[\s\S]*held by first \(PID \d+\)/);
    const second = start('second', 'CHORUS_c11');
    await waitFor(second, /waiting for CHORUS_c11; held by first/);
    await waitFor(second, /held by first \(PID \d+, started /,
      () => fs.existsSync(second.res) ? fs.readFileSync(second.res, 'utf8') : '');
    const different = start('different', 'chorus_C12');
    await ready(different);
    assert(first.entered && !second.entered);
    await exit(different, 0);
    // On Windows both PID lookups launch PowerShell. Leave time to name the holder before the wait ends.
    const seconds = windows ? 10 : 2;
    const bounded = start('bounded', 'chorus_C11', seconds);
    assert.equal((await bounded.done)[0], 1, bounded.output);
    assert.match(bounded.output, new RegExp(`wait timed out after ${seconds}s.*held by first`));
    await exit(first, 1);
    await ready(second);
    assert.doesNotMatch(second.output, /reclaimed/, 'failure should release the lock, not leave a dead owner');

    // Kill the stage owner without running release and verify the next job clears that exact stale identity.
    second.child.kill();
    await second.done;
    const recovered = start('recovered', 'chorus_C11');
    await ready(recovered);
    assert.match(fs.readFileSync(recovered.res, 'utf8'), /reclaimed chorus_C11 lock from dead holder second/);
    await exit(recovered, 0);
    assert.deepEqual(fs.readdirSync(recipe), ['.ship-job-locks'], 'no hull directory was touched');
    console.log('PASS ship recipe locks: same hull serialized, different hulls parallel, queue hold, bounded wait, failed exit and dead owner recovery');
  } finally {
    for (const run of jobs) {
      if (run.child.exitCode === null && run.child.signalCode === null) run.child.kill();
      await run.done;
    }
    fs.rmSync(root, { recursive: true, force: true, maxRetries: 3 });
  }
}

if (process.argv[2] === 'worker') worker();
else fixture().catch(e => { console.error(e); process.exitCode = 1; });
