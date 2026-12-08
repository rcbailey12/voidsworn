'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { EventEmitter, once } = require('node:events');
const { Slots, modeFor } = require('../../../tools/pc/gpu_slots');
const { queueSpec, runNext, scan } = require('../../../tools/pc/gpu_queue');

async function main() {
  const watcher = fs.readFileSync(path.join(__dirname, '../../../tools/pc/watcher.bat'), 'utf8');
  const labels = [...watcher.matchAll(/^:(\w+)\s*$/gm)].map(m => m[1]);
  assert.equal(new Set(labels).size, labels.length, 'CMD labels must not shadow the scan or refresh');
  assert.doesNotMatch(watcher, /legacy_candidate|queue-slot-check/);
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'voidsworn-gpu-queue-'));
  const q = path.join(root, 'queue');
  const claimHeld = new Set();
  const go = line => fs.writeFileSync(path.join(root, 'gpu_go.txt'), line);
  const good = { ram: 14, vram: 16, disk: 73, diskFloor: 60 };
  let readings = good;
  const live = new Set([process.pid]);
  const identify = ids => new Map(ids.filter(pid => live.has(pid)).map(pid => [pid, { pid, startTime: String(pid), exe: 'fixture' }]));
  const slots = new Slots(root, identify, { measure: () => readings });
  const jobs = new Map();
  const add = (label, spec) => {
    const name = label + '.bat';
    fs.writeFileSync(path.join(q, name), `@echo off\r\nrem PC_GPU_QUEUE=${spec}\r\nexit /b 0\r\n`);
    const ready = new EventEmitter();
    const launch = (_batch, holder) => {
      const child = new EventEmitter();
      child.pid = 100000 + jobs.size;
      child.queueToken = holder.token;
      live.add(child.pid);
      child.finish = (code = 0) => { live.delete(child.pid); child.emit('close', code); };
      assert.equal(holder.mode, spec.split(' ')[0]);
      jobs.set(label, child);
      return child;
    };
    const operate = (action, queue, batch, code, _pidOrToken, token) => {
      const move = (from, to) => fs.renameSync(path.join(queue, from), path.join(queue, to));
      if (action === 'queue-start') {
        assert.equal(code, 'gpu-warm');
        assert.match(token, /^[a-f0-9-]{36}$/);
        if (claimHeld.has(batch)) throw Object.assign(new Error('warm slots held'), { code: 3 });
        move(batch, 'running/' + batch);
      }
      else if (action === 'queue-finish') move('running/' + batch, (code === '0' ? 'done/' : 'failed/') + batch);
      else throw new Error('unexpected queue action: ' + action);
    };
    return {
      name,
      ready,
      try: () => runNext(root, name, { slots, launch, operate, started: () => ready.emit('ready') }),
      queued: () => fs.existsSync(path.join(q, name)),
      async start() {
        const result = this.try();
        await Promise.race([once(ready, 'ready'), result.then(code => { throw new Error(`${name} did not start (${code})`); })]);
        return { finish: async code => { jobs.get(label).finish(code); assert.equal(await result, 0); } };
      }
    };
  };
  try {
    for (const d of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(q, d), { recursive: true });
    assert.equal(queueSpec('@echo off\n', 'unmarked'), null);
    assert.deepEqual(queueSpec('rem PC_GPU_QUEUE=shared', 'Trellis'), { mode: 'shared', needs: { ram: 18, vram: 4 } });
    assert.deepEqual(queueSpec(' REM PC_GPU_QUEUE=shared 2.5 6', 'look'), { mode: 'shared', needs: { ram: 2.5, vram: 6 } });
    assert.deepEqual(queueSpec('rem PC_GPU_QUEUE=staged 2 5', 'look'), { mode: 'staged', needs: { ram: 2, vram: 5 } });
    // issue 3095 (Artoo on PR 3100): a declared zero takes the normal defaults, never a free reservation
    assert.deepEqual(queueSpec('rem PC_GPU_QUEUE=shared 0 0', 'paint'), { mode: 'shared', needs: { ram: 1, vram: 4 } });
    assert.deepEqual(queueSpec('rem PC_GPU_QUEUE=shared 0 0', 'Trellis'), { mode: 'shared', needs: { ram: 18, vram: 4 } });
    assert.throws(() => queueSpec('rem PC_GPU_QUEUE=auto', 'test'), /expected one/);
    assert.equal(modeFor('Godot.exe', '--script speed_test.gd'), 'solo');
    go('GPU cleared');
    const held = add('held-before-claim', 'shared');
    claimHeld.add('held-before-claim.bat');
    assert.equal(await held.try(), 3);
    assert(held.queued());
    assert(!jobs.has('held-before-claim'));
    claimHeld.clear();
    await (await held.start()).finish();
    const prep = add('staged-look', 'staged 2 5');
    readings = { ...good, ram: 9.99, vram: null };
    assert.equal(await prep.try(), 3, 'the installer/import still needs CPU RAM');
    readings = { ...good, vram: null };
    const preparing = await prep.start();
    const occupied = () => [...slots.snapshot()].filter(([name, entry]) => /^gpu_slot_/.test(name) && entry.item).length;
    assert.equal(occupied(), 0, 'checkout and import reserve no GPU');
    readings = good;
    const otherRender = { issue: 'other job while staged-look imports', mode: 'shared', token: 'other', pid: process.pid };
    assert(await slots.step(otherRender), 'another job can render during the import');
    const benchRender = { issue: 'staged-look render', mode: 'shared', token: 'bench-render', pid: process.pid };
    assert(await slots.step(benchRender), 'the render books its own independent step');
    await slots.release(benchRender.token);
    await slots.release(otherRender.token);
    assert.equal(occupied(), 0, 'sheets and relay reserve no GPU after rendering');
    await preparing.finish();
    const shared = add('picture', 'shared');
    const solo = add('speed-test', 'solo');
    readings = { ...good, vram: null };
    const picture = await shared.start();
    const speed = await solo.start();
    assert.equal(occupied(), 0, 'shared and solo setup reserve no GPU, even when VRAM cannot be read');
    const stage = { issue: 'picture render', mode: 'shared', token: 'stage', pid: process.pid, jobKey: shared.name };
    const timing = { issue: 'measurement', mode: 'solo', token: 'timing', pid: process.pid, jobKey: solo.name };
    readings = good;
    assert(await slots.step(stage));
    assert.equal(await slots.step({ ...stage, token: 'overlap' }), null, 'one GPU step per job');
    assert.equal(await slots.step(timing), null, 'the measurement waits for the live picture');
    assert.equal(await slots.windowOpen(), true);
    await slots.release(stage.token);
    assert(await slots.step(timing), 'the wrap is irrelevant, only the timing step owns the card');
    assert.equal(await slots.step(stage), null, 'no pictures run while measuring');
    await slots.release(timing.token);
    assert(await slots.step(stage));
    await slots.release(stage.token);
    await speed.finish();
    await picture.finish(7);
    assert(fs.existsSync(path.join(q, 'failed', shared.name)), 'the worker files the real exit status');

    const unmarkedName = 'old-unmarked.bat';
    fs.writeFileSync(path.join(q, unmarkedName), '@exit /b 0');
    const heavy = add('held-head', 'staged 20 8');
    const light = add('next-light', 'shared 1 4');
    const stamp = (job, ms) => fs.utimesSync(path.join(q, job), new Date(ms), new Date(ms));
    stamp(unmarkedName, 1000); stamp(heavy.name, 2000); stamp(light.name, 3000);
    const attempts = [], workerResults = [];
    const selected = await scan(root, { slots, dispatch: async name => {
      attempts.push(name);
      if (name === unmarkedName) return runNext(root, name, { slots });
      if (name === heavy.name) return heavy.try();
      const result = light.try();
      workerResults.push(result);
      return Promise.race([once(light.ready, 'ready').then(() => 0), result]);
    } });
    assert.deepEqual(attempts, [unmarkedName, heavy.name, light.name]);
    assert.equal(selected, light.name);
    assert(heavy.queued() && fs.existsSync(path.join(q, unmarkedName)), 'held and refused batches keep their queue position');
    jobs.get('next-light').finish();
    await Promise.all(workerResults);
    readings = { ...good, disk: 60 };
    assert.equal(await heavy.try(), 3, 'disk floor holds CPU setup');
    go('GPU not cleared: paused by the Board');
    assert.equal(await heavy.try(), 3, 'Ryan can pause queue dispatch');
    const evidence = fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8');
    assert.match(evidence, /old-unmarked.*missing rem PC_GPU_QUEUE mode mark/);
    assert.match(evidence, /held-head.*RAM/);
    assert.match(evidence, /held-head.*gpu_go.txt/);
    console.log('PASS watcher scan skips refused and held entries in order; all modes book GPU only at their watchdog steps');
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
}
main().catch(e => { console.error(e); process.exitCode = 1; });
