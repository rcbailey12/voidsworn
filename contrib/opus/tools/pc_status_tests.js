'use strict';
// Issue 3230: the PC status file (tools/pc/pc_status.js) and the sweep's PC section (pc_status_check.js).
// Plants a fake PC root, reads it, pushes to a local bare repo, then plants each miss with a quiet twin.
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const repo = path.resolve(__dirname, '../../..');
const pcs = require(path.join(repo, 'tools/pc/pc_status.js'));
const { analyzePc, reportPc, fetchPc } = require('./pc_status_check.js');

const NOW = Date.parse('2026-12-07T18:00:00Z');
const ago = h => new Date(NOW - h * 3600e3).toISOString();
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'pc_status_'));
const put = (rel, text, hoursAgo = 0) => {
  const p = path.join(root, rel); fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, text);
  const t = new Date(NOW - hoursAgo * 3600e3); fs.utimesSync(p, t, t);
};

// ---- PC side: read a planted root.
put('gpu_go.txt', 'GPU cleared\r\n', 5);
put('queue/LOOK3136.bat', 'rem PC_GPU_QUEUE=shared\r\n', 4);
put('queue/SLICE3068.bat', 'rem PC_GPU_QUEUE=solo\r\n', 1);
put('queue/running/PILOT3124.bat', 'x', 9);
put('queue/logs/PILOT3124.bat.status.json', '{"status":"running"}', 5);
put('queue/logs/PILOT3124.bat.log', 'line', 0.1);
put('queue/done/CAGE3061R3.bat', 'x', 8);
put('queue/logs/CAGE3061R3.bat.status.json', '{"status":"done"}', 2);
put('queue/failed/TRIM3065.bat', 'x', 8);
put('queue/logs/TRIM3065.bat.status.json', '{"status":"failed"}', 1);
put('queue/logs/gpu_admission.log', '[2026-12-07T17:59:00Z] GPU hold LOOK3136: RAM\r\n');
put('board/issue-3111/status.json', JSON.stringify({ status: 'running', started: ago(3) }), 0.2);
put('board_c/issue-2533/status.json', JSON.stringify({ status: 'done' }), 1);
put('board/queue_1202.txt', '3111 2 gpt-6.2-sol\r\n3066 3 gpt-6.2-sol\r\n# note\r\n');
put('board/lane_dispatch_1201.txt', '2026-12-07T15:00:00Z STARTED 3111 r2 lane A [q1202 row 1 gpt-6.2-sol normal any]\r\n');
put('tools_live/current.txt', '533290c9abcd\r\n');
put('janitor_20261207-1100-' + 'a'.repeat(32) + '.txt', `janitor --after-job at ${ago(1)}\r\nfree space before: 1 bytes\r\nspace freed: 2147483648 bytes (2.0 GB) by 3 removals\r\nall done\r\njanitor exited with code 0\r\n`, 1);
put('janitor_20261207-1000-' + 'b'.repeat(32) + '.txt', `janitor --nightly at ${ago(2)}\r\njanitor skipped: outside the nightly window\r\njanitor exited with code 0\r\n`, 2);
put('janitor_20261207-0900-' + 'c'.repeat(32) + '.txt', `janitor --after-job at ${ago(3)}\r\njanitor stopped: C:\\Users\\secret\\x locked\r\njanitor exited with code 1\r\n`, 3);
put('janitor_20261207-0800-' + 'd'.repeat(32) + '.txt', `janitor --after-job at ${ago(4)}\r\nfree space before: 1 bytes\r\n`, 4);
put('janitor_20261207-1130-' + 'e'.repeat(32) + '.txt', `janitor --after-job at ${ago(0.2)}\r\nfree space before: 1 bytes\r\n`, 0.2);

const LOAD = { gpu_pct: 12, vram_mib: 2700, vram_total_mib: 16384, cpu_pct: 23 };
const s = pcs.collect(root, NOW, { load: LOAD });
assert.strictEqual(s.schema, 1);
assert.strictEqual(s.tools_version, '533290c9abcd');
assert.strictEqual(s.gpu.go.state, 'cleared');
assert.deepStrictEqual(s.gpu.queued.map(q => q.name), ['LOOK3136.bat', 'SLICE3068.bat'], 'oldest queued first');
assert.strictEqual(s.gpu.queued[0].since, '2026-12-07T17:59:00.000Z', 'use the first watcher record, not the bat mtime');
assert.strictEqual(s.gpu.queued[0].waits_on, 'gpu');
assert.strictEqual(s.gpu.queued[1].since, ago(0), 'with no receipt, age starts at first observation');
assert.strictEqual(s.gpu.queued[1].waits_on, null, 'no invented gate for work the watcher has not reached');
assert.strictEqual(s.gpu.running[0].name, 'PILOT3124.bat');
assert.strictEqual(s.gpu.running[0].since, ago(5), 'running since = its start record, not the moved batch time');
assert.deepStrictEqual(s.gpu.recent.map(r => r.name + ':' + r.result), ['TRIM3065.bat:failed', 'CAGE3061R3.bat:done']);
assert.match(s.gpu.last_admission, /GPU hold LOOK3136: RAM/);
assert.strictEqual(s.cpu.exists, false);
assert.deepStrictEqual(s.codex.lanes.map(l => `${l.lane}#${l.issue}`), ['A#3111'], 'only running lane jobs');
assert.strictEqual(s.codex.lanes[0].since, ago(3));
assert.strictEqual(s.codex.queue_rows, 2);
assert.deepStrictEqual(s.codex.waiting_rows, ['3066 r3 gpt-6.2-sol'], 'a started row is not waiting');
assert.deepStrictEqual(s.janitor.runs.map(r => r.result), ['running', 'ran', 'skipped', 'failed', 'incomplete'], 'only a clean end is a run');
assert.strictEqual(s.janitor.runs[1].freed_gb, 2);
assert.strictEqual(s.janitor.runs[1].mode, '--after-job');
assert.match(s.janitor.runs[2].reason, /outside the nightly window/);
assert.strictEqual(s.janitor.runs[2].reason_code, 'nightly_window');
assert.strictEqual(s.janitor.runs[3].reason_code, 'stopped');
// paused GPU
put('gpu_go.txt', 'GPU not cleared: paused by the Board\r\n', 3);
assert.strictEqual(pcs.readGpuGo(root).state, 'paused');
assert.strictEqual(pcs.readGpuGo(root).code, 'board_pause');
put('gpu_go.txt', 'GPU cleared\r\n', 5);

// Real writer shapes: the watcher moves a batch without changing its mtime, appends a verdict
// per attempt, and staged watchdogs can redirect their output to the attempt folder.
const attempt = (name, evidence, { end = 1, mode = 'staged', outcome = 'failed', extra = '', exit = 1 } = {}) => {
  const source = `rem PC_GPU_QUEUE=${mode}\r\n${extra}`;
  put(`queue/${outcome}/${name}.bat`, source, 500);
  put(`queue/logs/${name}.bat.status.json`, JSON.stringify({ status: outcome, exit }), end);
  put(`queue/logs/${name}.bat.log`, `[${ago(end + 2)}] started, build tools=x tools_live=y\n${evidence}\n[${ago(end)}] finished, exit ${exit}; moved running/${name}.bat to ${outcome}/${name}.bat\n`, end);
};
attempt('CEIL3201', `[${ago(2.25)}] GPU: acquired shared claim cap\nrun_timeout: TIMEOUT CEILING after 4500 s`);
attempt('STOP3202', `[${ago(1.5)}] GPU: acquired shared claim stop\nstopped by operator`);
attempt('PREF3203', 'done FAILED: capture preflight');
attempt('CHECK3204', 'FAILED: checks not green');
attempt('MISC3205', 'preflight OK\nstep import: cold import, full (ceiling 7200 s)\ndone FAILED: texture missing');
attempt('OLD3206', 'stopped by operator', { end: 25 });
attempt('TIMING3207', `step import: cold import, full (ceiling 7200 s)\n[${ago(2.5)}] GPU: waiting for solo claim\n[${ago(2.25)}] GPU: acquired solo claim good\n[${ago(2)}] GPU: released solo claim good`,
  { end: 2, outcome: 'done', exit: 0, extra: 'rem frametime capture' });
const idleb = 'IDLE3157R6';
const target = key => `call "${path.join(root, key, 'run.bat')}"`;
attempt(idleb, 'staged job started without a GPU booking', { end: 0.5, extra: target(idleb) });
put(`${idleb}/out_20261207_150000_1/status.txt`, `[${ago(2.4)}] job start\n[${ago(0.6)}] step idle clips end gpu=shared booking=released exit=124\n`, 0.6);
put(`${idleb}/out_20261207_150000_1/clip.txt`, 'GPU: acquired shared claim cap-from-step\nrun_timeout: TIMEOUT idle clip: CEILING at 1800.009 s\nGPU: released shared claim cap-from-step', 0.6);
put('queue/running/WRAP3208.bat', target('WRAP3208'), 99);
put('queue/logs/WRAP3208.bat.status.json', '{"status":"running"}', 2);
put('queue/logs/WRAP3208.bat.log', 'fresh watcher line (not job progress)', 0.01);
put('WRAP3208/out_20261207_160000_1/status.txt', `[${ago(0.6)}] step capture start`, 0.01);
put('queue/running/PILOT3209.bat', target('PILOT3209/src'), 99);
put('queue/logs/PILOT3209.bat.status.json', '{"status":"running"}', 2);
put('PILOT3209/src/run.bat', '@echo off');
put('PILOT3209/pc-out/result.txt', `[${ago(0.9)}] start`);
put('PILOT3209/pc-out/A12/ship_job_result.txt', `[${ago(0.55)}] new hull`);
put('queue/held_1207/PICK3210.bat', 'rem pending pick', 500);
put('queue/LOCK3211.bat', 'rem PC_GPU_QUEUE=staged', 500);
put('queue/CHK3212.bat', 'rem PC_GPU_QUEUE=staged', 500);
const admission = (t, name, why) => `[${new Date(t).toISOString()}] GPU hold ${name}.bat: ${why}\n`;
const pin = 'f'.repeat(40);
put('queue/IDLE3213.bat', `rem PC_GPU_QUEUE=staged\ncall run.bat ${pin}`, 500);
const gpuLog = (now, why = 'every warm slot taken') => {
  put('queue/logs/gpu_admission.log',
    admission(NOW - 60e3, 'PILOT3209', 'still waiting for GPU slot') +
    admission(NOW - 60e3, 'LOCK3211', 'dead slot lease') +
    admission(NOW - 60e3, 'CHK3212', 'pin checks not green') +
    admission(now - 1000, 'IDLE3213', why));
};
gpuLog(NOW);
const option = { load: LOAD, lookup: sha => sha === pin ? 'green' : null };
const full = pcs.collect(root, NOW, option);
const losses = Object.fromEntries(full.gpu.lost_24h.jobs.map(j => [j.name, j]));
assert.deepStrictEqual(Object.fromEntries(['CEIL3201', 'STOP3202', 'PREF3203', 'CHECK3204', 'MISC3205', idleb].map(n =>
  [n, [losses[n + '.bat'].reason, losses[n + '.bat'].minutes]])), {
  CEIL3201: ['ceiling', 75], STOP3202: ['stopped', 30], PREF3203: ['failed_preflight', 0],
  CHECK3204: ['failed_check', null], MISC3205: ['other', null], [idleb]: ['ceiling', 30],
});
assert.strictEqual(losses[idleb + '.bat'].lower_bound, true, 'old watchdog elapsed time excludes its admission wait');
assert.ok(!losses['OLD3206.bat']);
assert.strictEqual(full.gpu.lost_24h.total_minutes, 135);
assert.strictEqual(full.gpu.running.find(j => j.name === 'WRAP3208.bat').stalled, true);
const pilot = full.gpu.running.find(j => j.name === 'PILOT3209.bat');
assert.strictEqual(pilot.last_progress, ago(0.55));
assert.strictEqual(pilot.stalled, false, 'admission activity for this job suppresses its stall');
const byWait = name => full.gpu.waiting.find(j => j.name === name + '.bat');
assert.strictEqual(byWait('PICK3210').waits_on, 'hold');
assert.strictEqual(byWait('LOCK3211').gate, 'dead_slot_lease');
assert.strictEqual(byWait('CHK3212').waits_on, 'checks');
assert.strictEqual(full.gpu.comparison_3249.before.capture_count, 1);
assert.strictEqual(full.gpu.comparison_3249.before.timing_wait_minutes, 15);
assert.strictEqual(full.gpu.comparison_3249.after, null);
assert.strictEqual(full.gpu.idle_alarm, null);
const save = status => put('pc_status.json', JSON.stringify(status));
let previous = full;
for (let i = 1; i <= 7; i++) {
  save(previous);
  const now = NOW + i * 600e3;
  gpuLog(now);
  previous = pcs.collect(root, now, option);
  assert.strictEqual(previous.gpu.idle_alarm?.minutes ?? null, i < 2 ? null : Math.min(i, 5) * 10);
}
assert.strictEqual(previous.gpu.samples.length, 6);
assert.deepStrictEqual(previous.gpu.idle_alarm.gates, ['warm_slots']);
assert.strictEqual(previous.gpu.idle_alarm.checks, 6, "count the low checks behind the span (Artoo, PR 3251)");
const liveReport = reportPc(analyzePc(previous, NOW + 4200e3));
assert.match(liveReport, /GPU under 50% in 6 consecutive checks over 50 min while GPU-ready work was waiting.*warm slot count.*\*\*OVER 2 H\*\*/);
assert.match(liveReport, /GPU time lost passed 60 min.*\*\*OVER 2 H\*\*/);
assert.match(liveReport, /Load: GPU 12%, VRAM 2700\/16384 MiB, CPU 23%/);
assert.match(liveReport, /GPU time lost in the last 24 h: 135 min \(top 3: a job \(name withheld\) \(75 min, ceiling\)/);
assert.match(liveReport, /Other failed or stopped attempts:.*\(0 min, failed_preflight\)/);
assert.match(liveReport, /GPU wait: a job \(name withheld\) waiting on hold/);
assert.match(liveReport, /GPU queue: a job \(name withheld\) stalled/);
// Fixture names are not in the queue-label shape, so the public report withholds them (PR 3248).
assert.match(liveReport, /#3249 GPU before\/after .*before 1 finished captures, 15 min timing-step wait/);

save(previous);
for (const [offset, why, opts] of [
  [80, 'every warm slot taken', { load: { ...LOAD, gpu_pct: 50 } }],
  [80, 'every warm slot taken', { load: { ...LOAD, gpu_pct: null } }],
  [80, 'pin checks not green', {}],
  [80, 'open pick', {}],
  [80, 'GPU go blocked by gpu_go.txt', {}],
  [100, 'every warm slot taken', {}],
]) {
  const now = NOW + offset * 60e3;
  gpuLog(now, why);
  assert.strictEqual(pcs.collect(root, now, { ...option, ...opts }).gpu.idle_alarm, null, 'break idle streak on a busy/unknown/missing sample or non-ready gate');
}
const next = NOW + 80 * 60e3;
gpuLog(next, 'waiting to run solo');
const changed = pcs.collect(root, next, { ...option, rollout: ago(0.75) });
assert.deepStrictEqual(changed.gpu.idle_alarm, null, 'new gate does not inherit the old idle duration');
const wait = changed.gpu.queued.find(q => q.name === 'IDLE3213.bat');
assert.strictEqual(wait.waits_on, 'solo');
assert.deepStrictEqual(wait.gate_changes.map(g => g.gate), ['warm_slots', 'solo']);
assert.strictEqual(changed.gpu.comparison_3249.before.capture_count, 1);
assert.strictEqual(changed.gpu.comparison_3249.after.failed_count, 1);
save(changed);
put('queue/logs/IDLE3213.bat.status.json', '{"status":"queued","attempt":1}', -1.35);
const retry = pcs.collect(root, NOW + 90 * 60e3, option).gpu.queued.find(q => q.name === 'IDLE3213.bat');
assert.strictEqual(retry.attempt, 2);
assert.strictEqual(retry.waits_on, null);
assert.strictEqual(retry.gate_changes.length, 1);
assert.notStrictEqual(retry.since, wait.since);
assert.deepStrictEqual(pcs.sampleLoad((cmd, args) => {
  if (cmd === 'nvidia-smi') return 'other device, 2, 40, 16000\nNVIDIA GeForce RTX 5080, 12, 2700, 16384';
  assert.match(args.at(-1), /Get-Counter/);
  return '23';
}), LOAD);
assert.deepStrictEqual(pcs.sampleLoad(() => { throw Error('unavailable'); }),
  { gpu_pct: null, vram_mib: null, vram_total_mib: null, cpu_pct: null });
const fakeChecks = (head = pin, conclusion = 'success') => {
  const calls = [];
  const check = pcs.pinChecks((cmd, args) => {
    assert.strictEqual(cmd, 'gh');
    const url = args[1]; calls.push(url);
    if (url.includes('/runs?')) return JSON.stringify({ workflow_runs: [1, 2].map(i => ({
      path: '.github/workflows/checks.yml', head_sha: pin, head_branch: 'codex/issue-3213',
      run_attempt: i, run_number: 9, id: 123, status: 'completed', conclusion: 'success',
    })) });
    if (url.includes('/commits/')) return JSON.stringify({ sha: head });
    assert.match(url, /\/runs\/123\/attempts\/2\/jobs/);
    return JSON.stringify({ jobs: [{ name: 'All checks', head_sha: pin, status: 'completed', conclusion }] });
  });
  return { check, calls };
};
const green = fakeChecks();
assert.strictEqual(green.check(pin), 'green');
assert.strictEqual(green.check(pin), 'green');
assert.strictEqual(green.calls.length, 3, 'only check a pin once per sample');
assert.strictEqual(fakeChecks('a'.repeat(40)).check(pin), 'checks', 'green checks on a stale pin do not count');
assert.strictEqual(fakeChecks(pin, 'failure').check(pin), 'checks');
assert.strictEqual(pcs.pinChecks(() => { throw Error('offline'); })(pin), null);

// ---- Issue 3768: a structured DISK_HOLD from the launcher is the live gate, even when the pin's checks are not green.
{
  const { diskEvidence } = require(path.join(repo, 'tools/pc/gpu_slots.js'));
  const GB = 2 ** 30;
  const disk = fs.mkdtempSync(path.join(os.tmpdir(), 'pc_status_disk_'));
  const at = (rel, text) => { const p = path.join(disk, rel); fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, text); };
  const red = 'e'.repeat(40);
  // The exact text gpu_queue.js reports: 'GPU hold NAME: ' + diskEvidence(reserved), with a 154 GiB ask at 49.8 GiB free.
  const hold = diskEvidence({ phase: 'setup', job: 'DISK3768.bat', token: 'q'.repeat(32), volume: 'C:', free: Math.round(49.8 * GB),
    need: 154 * GB, blockers: [], unit: 'bytes', minimum: 42 * GB, required: 196 * GB, pin: red, ok: false });
  assert.match(hold, /^DISK_HOLD \{/);
  at('gpu_go.txt', 'GPU cleared\r\n');
  at('queue/DISK3768.bat', `rem PC_GPU_QUEUE=solo\r\ncall run.bat ${red}\r\n`);
  at('queue/NOHOLD3768.bat', `rem PC_GPU_QUEUE=solo\r\ncall run.bat ${red}\r\n`);
  at('queue/OLDDISK3768.bat', `rem PC_GPU_QUEUE=solo\r\ncall run.bat ${red}\r\n`);
  at('queue/logs/gpu_admission.log', `[${new Date(NOW - 30e3).toISOString()}] GPU hold DISK3768.bat: ${hold}\n` +
    `[${new Date(NOW - 30e3).toISOString()}] GPU hold OLDDISK3768.bat: DISK_HOLD phase=setup disk guard refused\n`);
  const st = pcs.collect(disk, NOW, { load: LOAD, lookup: sha => sha === red ? 'checks' : null });
  const w = name => st.gpu.waiting.find(j => j.name === name + '.bat');
  // (a) structured hold + non-green pin: disk stays the reason, pin state reported on its own.
  assert.strictEqual(w('DISK3768').gate, 'disk', 'a structured DISK_HOLD is the disk gate');
  assert.strictEqual(w('DISK3768').waits_on, 'gpu');
  assert.strictEqual(w('DISK3768').pin_checks, 'not_green');
  assert.deepStrictEqual(w('DISK3768').disk, { ask_gib: 154, required_gib: 196, free_gib: 49.8 });
  // (b) no live hold + non-green pin: checks fills the empty gate (unchanged behaviour).
  assert.strictEqual(w('NOHOLD3768').gate, 'checks');
  assert.strictEqual(w('NOHOLD3768').waits_on, 'checks');
  assert.strictEqual(w('NOHOLD3768').pin_checks, 'not_green');
  assert.strictEqual(w('NOHOLD3768').disk, undefined);
  // (c) an older free-text disk hold still maps to disk.
  assert.strictEqual(w('OLDDISK3768').gate, 'disk');
  assert.strictEqual(w('OLDDISK3768').pin_checks, 'not_green');
  assert.strictEqual(w('OLDDISK3768').disk, undefined, 'no empty disk record for an old text line');
  assert.strictEqual(pcs.gateFor('DISK_HOLD phase=setup disk guard refused'), 'disk', 'older DISK_HOLD text without a record');
  assert.strictEqual(pcs.gateFor(hold), 'disk');
  assert.strictEqual(pcs.gateFor('C: free 40 GB is under the disk floor'), 'disk', 'older free-text disk line');
  const greenPin = pcs.collect(disk, NOW, { load: LOAD, lookup: () => 'green' });
  assert.strictEqual(greenPin.gpu.waiting.find(j => j.name === 'DISK3768.bat').pin_checks, 'green');
  assert.strictEqual(greenPin.gpu.waiting.find(j => j.name === 'NOHOLD3768.bat').gate, null);
  assert.strictEqual(pcs.collect(disk, NOW, { load: LOAD }).gpu.waiting.find(j => j.name === 'DISK3768.bat').pin_checks, 'unknown');
  const report = reportPc(analyzePc(st, NOW));
  assert.match(report, /waiting on GPU slot \(disk floor\)/, 'the sweep names the disk floor, not checks');
  fs.rmSync(disk, { recursive: true, force: true });
}

// ---- Issue 3927: RAM and disk waits by count and oldest age, flagged past 2 hours even while another job runs.
{
  // The slot line names every resource, then the short ones; read only that tail.
  const slot = tail => `jobs 1 running; RAM 9.8 GiB free, need >= 12; VRAM 10.2 GiB free, need >= 4; C: 81 GiB free, need > 42${tail}`;
  assert.strictEqual(pcs.gateFor(slot('; RAM')), 'ram', 'a RAM-only slot hold is a RAM wait, not a mixed slot hold');
  assert.strictEqual(pcs.gateFor(slot('; VRAM')), 'vram');
  assert.strictEqual(pcs.gateFor(slot('; RAM, disk')), 'gpu_slot');
  assert.deepStrictEqual(pcs.resourcesFor(slot('; RAM, disk')), ['ram', 'disk']);
  assert.strictEqual(pcs.gateFor('setup; RAM'), 'ram', 'the queue setup hold');
  assert.strictEqual(pcs.gateFor('parked by stop_run; waiting for explicit resume'), 'hold', 'a parked job is not a resource wait');

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pc_status_waits_'));
  const at = (rel, text) => { const p = path.join(dir, rel); fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, text); };
  const rowsFor = (name, why, hours) => {
    let text = '';
    for (let m = hours * 60; m >= 0; m -= 10) text += `[${new Date(NOW - m * 60e3).toISOString()}] GPU hold ${name}: ${why}\n`;
    return text;
  };
  at('gpu_go.txt', 'GPU cleared\r\n');
  for (const n of ['RAMOLD3927', 'RAMNEW3927', 'BOTH3927', 'PARK3927']) at(`queue/${n}.bat`, 'rem PC_GPU_QUEUE=shared\r\n');
  at('queue/held_1213/HELD3927.bat', 'rem PC_GPU_QUEUE=shared\r\n');
  at('queue/running/RUN3927.bat', 'x');
  at('queue/logs/RUN3927.bat.status.json', '{"status":"running"}');
  at('queue/logs/gpu_admission.log', rowsFor('RAMOLD3927.bat', 'setup; RAM', 3) + rowsFor('RAMNEW3927.bat', slot('; RAM'), 0.5) +
    rowsFor('BOTH3927.bat', slot('; RAM, disk'), 1) + rowsFor('HELD3927.bat', 'setup; RAM', 4) +
    rowsFor('PARK3927.bat', 'setup; RAM', 4).trimEnd() + '\n' + `[${new Date(NOW).toISOString()}] GPU hold PARK3927.bat: parked by stop_run; waiting for explicit resume\n`);
  const st = pcs.collect(dir, NOW, { load: LOAD });
  const w = name => st.gpu.waiting.find(j => j.name === name + '.bat');
  assert.strictEqual(w('RAMOLD3927').gate, 'ram');
  assert.strictEqual(w('RAMOLD3927').wait_since, ago(3), 'the RAM wait is aged from its first hold');
  assert.strictEqual(w('RAMNEW3927').gate, 'ram');
  assert.deepStrictEqual([w('BOTH3927').gate, w('BOTH3927').resources], ['gpu_slot', ['ram', 'disk']]);
  assert.strictEqual(w('HELD3927').gate, 'hold');
  assert.strictEqual(w('PARK3927').gate, 'hold');
  st.ram_free_gb = 9.8;
  const r = analyzePc(st, NOW);
  const report = reportPc(r);
  // RAMOLD, RAMNEW and BOTH count under RAM (held and parked jobs left out); BOTH counts under disk too.
  assert.match(report, /Active RAM and disk waits \(parked and held jobs left out\): RAM 3 \(oldest a job \(name withheld\), at least 3 h, 9\.8 GB free now\); disk 1 \(oldest a job \(name withheld\), at least 60 min\)\./);
  assert.ok(r.items.some(i => /^GPU RAM wait: 3 jobs held on the RAM floor while 1 GPU job runs; oldest a job \(name withheld\) for at least 3 h/.test(i.text) && i.flag),
    'a RAM wait over 2 hours is flagged even while another job runs');
  assert.ok(!r.items.some(i => /GPU disk wait/.test(i.text)), 'a disk wait under 2 hours is counted, not flagged');
  assert.match(report, /- GPU RAM wait: .* \*\*OVER 2 H\*\*/);
  // Quiet twin: nothing waiting on RAM or disk prints zeros and no item.
  const quietWaits = analyzePc({ ...st, gpu: { ...st.gpu, waiting: [] } }, NOW);
  assert.ok(quietWaits.details.includes('Active RAM and disk waits (parked and held jobs left out): RAM 0; disk 0.'));
  assert.ok(!quietWaits.items.some(i => /RAM wait|disk wait/.test(i.text)));
  fs.rmSync(dir, { recursive: true, force: true });
}

// ---- PC side: the push is one parentless commit on pc-status, replaced each time.
const bare = path.join(root, 'remote.git'); const mirror = path.join(root, 'mirror.git');
execFileSync('git', ['init', '-q', '--bare', bare]); execFileSync('git', ['init', '-q', '--bare', mirror]);
const c1 = pcs.push(s, { mirror, remote: bare });
const c2 = pcs.push({ ...s, generated_at: ago(-0.1) }, { mirror, remote: bare });
assert.notStrictEqual(c1, c2);
const tip = execFileSync('git', ['--git-dir', bare, 'rev-parse', 'refs/heads/pc-status'], { encoding: 'utf8' }).trim();
assert.strictEqual(tip, c2);
assert.strictEqual(execFileSync('git', ['--git-dir', bare, 'rev-list', '--count', 'pc-status'], { encoding: 'utf8' }).trim(), '1');
assert.strictEqual(execFileSync('git', ['--git-dir', bare, 'ls-tree', '--name-only', 'pc-status'], { encoding: 'utf8' }).trim(), 'pc_status.json');
const pushed = JSON.parse(execFileSync('git', ['--git-dir', bare, 'show', 'pc-status:pc_status.json'], { encoding: 'utf8' }));
assert.strictEqual(pushed.generated_at, ago(-0.1));
assert.deepStrictEqual(execFileSync('git', ['--git-dir', bare, 'for-each-ref', '--format=%(refname)'], { encoding: 'utf8' }).trim(), 'refs/heads/pc-status');

// ---- Sweep side: each miss is listed with its age; each quiet twin lists nothing.
const base = () => JSON.parse(JSON.stringify({
  schema: 1, generated_at: ago(0.1), tools_version: 'abc', ram_free_gb: 12, disk_free_gb: 77,
  gpu: { go: { state: 'cleared', text: 'GPU cleared', since: ago(10) }, exists: true,
    queued: [{ name: 'q_gpu3136r1_look_6747b64b_1207.bat', since: ago(0.5) }], running: [{ name: 'q_gpu3124r2_pilot_b03f16da_1207.bat', since: ago(1), last_write: ago(0.1) }], recent: [] },
  cpu: { exists: true, queued: [], running: [], recent: [] },
  codex: { lanes: [{ lane: 'A', issue: 3111, status: 'running', since: ago(2), last_write: ago(0.2) }], waiting_count: 1, waiting_rows: ['3066 r3 gpt-6.2-sol'], last_dispatch: '' },
  janitor: { runs: [{ at: ago(1), mode: '--after-job', result: 'ran', reason: '' }, { at: ago(2), mode: '--nightly', result: 'skipped', reason_code: 'nightly_window', reason: 'janitor skipped: outside the nightly window' }] },
}));
const texts = st => analyzePc(st, NOW).items.map(i => i.text);

assert.deepStrictEqual(texts(base()), [], 'quiet twin: a busy healthy PC lists nothing');
assert.match(analyzePc(base(), NOW).summary, /GPU 1 running, 1 queued \(cleared\).*Codex 1 lanes running, 1 rows waiting.*janitor last ran 1 h ago/);

let t = base(); t.generated_at = ago(3);
assert.match(texts(t)[0], /not updated for 3 h/, 'stale status file');
// Stale input: one warning only, even with a job that would look quiet against now (Artoo on PR 3231).
t.gpu.running[0].last_write = ago(3.1); t.gpu.running[0].since = ago(9); t.janitor.runs = [];
assert.strictEqual(texts(t).length, 1, 'no escalations from an old file');
assert.match(analyzePc(t, NOW).summary, /^Last seen: PC at 15:00 UTC/);

t = base(); t.gpu.running = []; t.gpu.queued = [{ name: 'q_gpu3136r1_look_6747b64b_1207.bat', since: ago(4) }];
assert.deepStrictEqual(texts(t), ['GPU queue: 1 queued, none running (oldest q_gpu3136r1_look_6747b64b_1207.bat, waiting 4 h)'], 'idle GPU queue');
t.gpu.go = { state: 'paused', text: 'GPU not cleared: paused by the Board', since: ago(3) };
t.gpu.go.code = 'board_pause';
assert.deepStrictEqual(texts(t), ['GPU queue paused (board_pause, since 3 h)'], 'paused queue is not also idle');

t = base(); t.gpu.running[0].since = ago(5);
assert.deepStrictEqual(texts(t), ['GPU queue: q_gpu3124r2_pilot_b03f16da_1207.bat running 5 h'], 'long run');
t.gpu.running[0].last_write = ago(2); t.gpu.running[0].since = ago(2);
assert.deepStrictEqual(texts(t), [], 'a queue log with no writes is not a stall (live sweep Dec 7 18:38 UTC)');
// Real Board job names are shown.
t = base(); t.gpu.running = ['q_gpu3212r1_smoke_e627464c_1207.bat', 'q_gpud2_pilot_174449bc_1207.bat', 'q_gpu3157r6b_idle_41d3b6d8_1207.bat',
  'PrivateProjectName.bat', 'PILOTD2.bat', 'q_gpu3212r1_smoke_e627464c_1207_notes.bat'].map(name => ({ name, since: ago(4), last_write: ago(4) }));
assert.deepStrictEqual(texts(t), ['GPU queue: q_gpu3212r1_smoke_e627464c_1207.bat running 4 h', 'GPU queue: q_gpud2_pilot_174449bc_1207.bat running 4 h',
  'GPU queue: q_gpu3157r6b_idle_41d3b6d8_1207.bat running 4 h', 'GPU queue: a job (name withheld) running 4 h',
  'GPU queue: a job (name withheld) running 4 h', 'GPU queue: a job (name withheld) running 4 h'], 'only the queue-label shape shows (Artoo on PR 3248)');

t = base(); t.codex.lanes[0].last_write = ago(1.5);
assert.deepStrictEqual(texts(t), ['Codex lane A: issue #3111 running 2 h, no write for 2 h'], 'quiet Codex lane');

t = base(); t.codex.lanes = []; t.codex.last_dispatch = `${ago(5).replace('.000', '')} STARTED 3111 r2`;
assert.match(texts(t)[0], /Codex queue: 1 rows not started \(3066 r3 gpt-6.2-sol\) and no lane running; last dispatcher line 5 h ago/);

t = base(); t.janitor.runs = [1, 2, 3].map(h => ({ at: ago(h), mode: '--after-job', result: 'skipped', reason_code: 'lock_in_use' }))
  .concat([{ at: ago(4), mode: '--after-job', result: 'ran', reason_code: '' }]);
assert.deepStrictEqual(texts(t), ['Janitor has not finished its last 3 runs (skipped: lock_in_use; first 3 h ago)'], 'janitor keeps skipping');
t.janitor.runs[2] = { at: ago(3), mode: '--nightly', result: 'skipped', reason_code: 'at_target' };
assert.deepStrictEqual(texts(t), [], 'quiet twin: two skips then a benign one');
t.janitor.runs[2] = { at: ago(3), mode: '--after-job', result: 'failed', reason_code: 'stopped' };
t.janitor.runs[1] = { at: ago(2), mode: '--after-job', result: 'incomplete', reason_code: '' };
assert.deepStrictEqual(texts(t), ['Janitor has not finished its last 3 runs (skipped: lock_in_use, incomplete, failed; first 3 h ago)'], 'failed and incomplete runs count');
// A failed, incomplete or dry run never resets the last-real-run clock.
t = base(); t.janitor.runs = [{ at: ago(1), mode: '--after-job', result: 'failed', reason_code: 'stopped' },
  { at: ago(2), mode: 'dry run', result: 'ran' }, { at: ago(3), mode: '--after-export', result: 'ran' }, { at: ago(40), mode: '--nightly', result: 'ran' }];
assert.deepStrictEqual(texts(t), ['Janitor has not finished a real run for 40 h (last: --after-job, failed, stopped)']);

t = base(); t.janitor.runs = [{ at: ago(30), mode: '--nightly', result: 'ran', reason: '' }];
assert.deepStrictEqual(texts(t), ['Janitor has not finished a real run for 30 h (last: --nightly, ran)']);

// Canary (Artoo on PR 3231): free-form PC text never reaches the public report or log.
const CANARY = 'C:\\Users\\rcbai\\SECRET_canary';
t = base(); t.gpu.running[0].since = ago(5); t.gpu.running.push({ name: CANARY + '.bat', since: ago(6), last_write: ago(0.1) });
t.gpu.go = { state: 'paused', code: CANARY, text: CANARY, since: ago(3) };
t.gpu.waiting = [{ name: CANARY, waits_on: CANARY, gate: CANARY, wait_since: ago(1) }];
t.gpu.lost_24h = { total_minutes: 99, jobs: [{ name: CANARY, reason: CANARY, minutes: CANARY }] };
t.gpu.samples = [{ gpu_pct: CANARY, cpu_pct: CANARY, vram_mib: CANARY }];
t.gpu.comparison_3249 = { before: { capture_count: CANARY, timing_wait_minutes: CANARY, failed_count: CANARY }, after: null };
t.cpu.queued = [{ name: 'x ' + CANARY + '.bat', since: ago(4) }];
t.codex.lanes = [{ lane: CANARY, issue: CANARY, since: ago(2), last_write: ago(3) }];
t.codex.waiting_rows = [CANARY]; t.codex.waiting_count = CANARY; t.tools_version = CANARY; t.ram_free_gb = CANARY;
t.janitor.runs = [1, 2, 3].map(h => ({ at: ago(h), mode: CANARY, result: CANARY + 'r', reason_code: CANARY, reason: CANARY }));
t.janitor.runs.push({ at: ago(30), mode: '--nightly', result: 'skipped', reason_code: CANARY, reason: CANARY });
const pub = reportPc(analyzePc(t, NOW));
assert.ok(!/SECRET_canary|rcbai/.test(pub), 'canary leaked:\n' + pub);
assert.match(pub, /a job \(name withheld\) running 6 h/);
assert.match(pub, /GPU queue paused \(other/);
assert.match(pub, /GPU time lost in the last 24 h: 99 min \(top 3: a job \(name withheld\) \(unknown minutes, other\)\)/);
const boundary = base();
boundary.gpu.lost_24h = { total_minutes: 60, jobs: [] };
assert.deepStrictEqual(texts(boundary), [], 'exactly 60 minutes is not over the loss threshold');
const canaryFile = path.join(root, 'pc_status_canary.json');
fs.writeFileSync(canaryFile, JSON.stringify({ branches: [], pulls: [], issues: [], comments: [], pcStatus: t }));
const canaryOut = execFileSync('node', [path.join(__dirname, 'stale_work.js'), '--data', canaryFile, '--now', new Date(NOW).toISOString()], { encoding: 'utf8' });
assert.ok(!/SECRET_canary|rcbai/.test(canaryOut), 'canary leaked into stale_work output');
fs.rmSync(canaryFile);

// Unreadable: no token, or a fetch failure, is one flagged item.
const none = fetchPc('');
assert.match(none.error, /no RELAY2_READ_TOKEN/);
const r = analyzePc(none.status, NOW, none.error);
assert.strictEqual(r.items.length, 1);
assert.match(reportPc(r), /PC status not readable: no RELAY2_READ_TOKEN.*\*\*OVER 2 H\*\*/);
const bad = fetchPc('tok', () => { throw new Error('HTTP 404'); });
assert.strictEqual(bad.error, 'relay read failed (HTTP 404)');
// Failure-path canary (Artoo on PR 3231): no received value or exception text reaches the report.
for (const f of [() => { throw new Error('boom ' + CANARY); }, () => JSON.stringify({ schema: CANARY }), () => CANARY]) {
  const got = fetchPc('tok', f);
  const out2 = reportPc(analyzePc(got.status, NOW, got.error));
  assert.ok(!/SECRET_canary|rcbai/.test(out2), 'canary leaked on a failure path:\n' + out2);
}
assert.strictEqual(fetchPc('tok', () => JSON.stringify({ schema: 2 })).error, 'unsupported status schema');
const good = fetchPc('tok', (cmd, args, o) => { assert.strictEqual(o.env.GH_TOKEN, 'tok'); assert.match(args[1], /voidsworn-relay-2\/contents\/pc_status.json\?ref=pc-status/); return JSON.stringify(base()); });
assert.strictEqual(good.status.schema, 1);

// The report shape stale_work.js puts on the tracking issue.
t = base(); t.gpu.running[0].since = ago(5);
const rep = reportPc(analyzePc(t, NOW));
assert.match(rep, /^## PC queue, from the PC's own status file \(1\)/);
assert.match(rep, /- GPU queue: q_gpu3124r2_pilot_b03f16da_1207.bat running 5 h \*\*OVER 2 H\*\*/);

// stale_work.js --data runs the full section when the data carries pcStatus.
const dataFile = path.join(root, 'data.json');
fs.writeFileSync(dataFile, JSON.stringify({ branches: [], pulls: [], issues: [], comments: [], pcStatus: t }));
const out = execFileSync('node', [path.join(__dirname, 'stale_work.js'), '--data', dataFile, '--now', new Date(NOW).toISOString()], { encoding: 'utf8' });
assert.match(out, /## PC queue, from the PC's own status file \(1\)/);
assert.match(out, /# Done but not moving/);
fs.writeFileSync(dataFile, JSON.stringify({ branches: [], pulls: [], issues: [], comments: [], pcStatus: previous }));
const sweep = execFileSync('node', [path.join(__dirname, 'stale_work.js'), '--data', dataFile, '--now', previous.generated_at], { encoding: 'utf8' });
assert.ok(sweep.includes(liveReport), 'the hourly sweep shows the load, wait reasons, stall, idle alarm and loss line together');

fs.rmSync(root, { recursive: true, force: true });
console.log('pc_status_tests: all passed');

// Artoo on PR 3251: two real-format claim pairs in one log keep both tokens (the word 'claim' is not the token).
{
  const { claimEvidence } = require(path.join(__dirname, '..', '..', '..', 'tools', 'pc', 'pc_status.js'));
  const t0 = NOW - 3 * 3600e3, H = 3600e3;
  const lines = [[t0, 'GPU: acquired shared claim aaa111'], [t0 + 0.5 * H, 'GPU: released shared claim aaa111'],
    [t0 + H, 'GPU: acquired shared claim bbb222'], [t0 + 1.5 * H, 'GPU: released shared claim bbb222']].map(([at, text]) => ({ at, text }));
  const claims = new Map();
  claimEvidence(lines, claims, 'LOOK3000.bat');
  assert.deepStrictEqual([...claims.keys()].sort(), ['aaa111', 'bbb222'], 'two claims keep their own tokens');
  for (const k of ['aaa111', 'bbb222']) assert.strictEqual(claims.get(k).release - claims.get(k).at, 0.5 * H);
}
console.log('pc_status_tests: claim token check passed');
