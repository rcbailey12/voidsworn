'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { EventEmitter, once } = require('node:events');
const { Slots, modeFor } = require('../../../tools/pc/gpu_slots');
const { queueSpec, runNext } = require('../../../tools/pc/gpu_queue');

async function main() {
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
    const operate = (action, queue, batch, code) => {
      const move = (from, to) => fs.renameSync(path.join(queue, from), path.join(queue, to));
      if (action === 'queue-start') {
        assert.equal(code, 'gpu-warm');
        if (claimHeld.has(batch)) throw Object.assign(new Error('warm slots held'), { code: 3 });
        move(batch, 'running/' + batch);
      }
      else if (action === 'queue-finish') move('running/' + batch, (code === '0' ? 'done/' : 'failed/') + batch);
      else throw new Error('unexpected queue action: ' + action);
    };
    return {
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
    const occupied = () => [...slots.snapshot().values()].filter(entry => entry.item).length;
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
    const a = await add('look-1', 'shared').start();
    const b = await add('look-2', 'shared').start();
    const direct = { issue: 'direct speed', mode: 'solo', token: 'direct', pid: process.pid };
    const stage = { issue: 'look-1 render', mode: 'shared', token: 'stage', pid: process.pid,
      queueToken: jobs.get('look-1').queueToken };
    await assert.rejects(slots.step({ ...stage, mode: 'solo' }), /Timing step in a shared queue job/);
    assert(await slots.step(stage));
    assert.equal(await slots.step({ ...stage, token: 'overlap' }), null, 'one queue reservation cannot host two GPU steps');
    // Issue 3182: a direct speed test waits for the live stage, not for the shared queue jobs to end. Once it is
    // pending, the queue jobs' next stages wait behind it.
    assert.equal(await slots.step(direct), null, 'the speed test waits for the live stage');
    await slots.release(stage.token);
    assert.equal(await slots.step({ ...stage, token: 'next stage' }), null, 'the next stage waits behind the pending speed test');
    assert(await slots.step(direct), 'the speed test starts between the queue jobs\' stages');
    await slots.release(direct.token);
    assert(await slots.step({ ...stage, token: 'next stage' }));
    await slots.release('next stage');
    const c = add('look-3', 'shared');
    for (const bad of [{ ram: 10.99 }, { vram: 11.99 }, { disk: 72 }, { vram: null }]) {
      readings = { ...good, ...bad };
      assert.equal(await c.try(), 3);
      assert(c.queued());
    }
    readings = { ...good, ram: 11, vram: 12 };
    go('GPU not cleared: paused by the Board');
    assert.equal(await c.try(), 3);
    go('GPU cleared');
    const third = await c.start();
    assert.equal(fs.readdirSync(path.join(q, 'running')).length, 3);
    readings = good;
    const fourth = await add('look-4', 'shared').start();
    const fifth = add('look-5', 'shared');
    // issue 3095: no job-count ceiling; a fifth job waits only for real room (here VRAM), never for a count
    readings = { ...good, ram: 50, vram: 7 };
    assert.equal(await fifth.try(), 3);
    readings = { ...good, ram: 50, vram: 40 };
    // and with room, a fifth shared job really starts beside the four (no count ceiling)
    const fifthRun = await fifth.start();
    assert.equal(fs.readdirSync(path.join(q, 'running')).length, 5);
    await fifthRun.finish();
    const sixth = add('look-6', 'shared');
    const speed = add('speed-test', 'solo');
    assert.equal(await speed.try(), 3);
    await a.finish(); await b.finish(); await third.finish(7); await fourth.finish();
    assert(fs.existsSync(path.join(q, 'failed', 'look-3.bat')), 'the worker must file the real exit status');
    const solo = await speed.start();
    assert.equal(await sixth.try(), 3);
    await solo.finish();
    await (await sixth.start()).finish();
    const evidence = fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8').trim().split(/\r?\n/);
    assert(evidence.some(line => /hold look-3.*; RAM$/.test(line)));
    assert(evidence.some(line => /hold look-3.*; VRAM$/.test(line)));
    assert(evidence.some(line => /hold look-3.*; disk$/.test(line)));
    assert(evidence.some(line => /hold look-3.*; gpu_go\.txt$/.test(line)));
    assert(evidence.some(line => /admit look-3.*jobs 2 running/.test(line)));
    assert(evidence.some(line => /hold look-5.*; VRAM$/.test(line)));
    assert(evidence.some(line => /hold speed-test.*waiting to run solo/.test(line)));
    assert(evidence.some(line => /admit speed-test.*jobs 0 running/.test(line)));
    assert(evidence.some(line => /hold look-6.*; solo$/.test(line)));
    for (const line of evidence.filter(line => /look-3|speed-test|look-5|hold look-6/.test(line))) console.log(line);
    console.log('PASS GPU queue: third and fourth overlap, resource floors hold, a fifth starts with room (no count ceiling), pause wins, speed runs alone');
  } finally { fs.rmSync(root, { recursive: true, force: true }); }
}
main().catch(e => { console.error(e); process.exitCode = 1; });
