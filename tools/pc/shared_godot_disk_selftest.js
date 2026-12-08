'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { Slots } = require('./gpu_slots');

async function main() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'godot-disk-'));
  try {
    fs.writeFileSync(path.join(root, 'gpu_go.txt'), 'GPU cleared\n');
    const GiB = 1024 ** 3;
    const diskFloor = 30;
    let disk = 33;
    const identity = pid => ({ pid, startTime: `test ${pid}`, exe: 'test.exe' });
    const slots = new Slots(root, pids => new Map(pids.map(pid => [pid, identity(pid)])), {
      measure: () => ({ ram: 64, vram: 16, disk, diskFloor })
    });
    const holder = (pid, diskBytes) => ({ ...identity(pid), token: String(pid), mode: 'shared', issue: `test${pid}`,
      needs: { ram: 1, vram: 1, diskBytes } });
    assert.equal(await slots.step(holder(1)), null, 'unknown growth keeps the ordinary disk allowance');
    assert(await slots.step(holder(2, 2 * GiB)), 'known small render fits');
    assert.equal(await slots.step(holder(3, GiB)), null, 'live measured growth is reserved and the floor is strict');
    assert(await slots.step(holder(4, 0)), 'zero growth is a measurement, not an unknown job');
    await slots.release('2');
    assert(await slots.step(holder(3, GiB)), 'release frees the reservation');
    await slots.release('3');
    await slots.release('4');
    disk = diskFloor;
    assert.equal(await slots.step(holder(5, 0)), null, 'even zero growth does not relax the disk floor');
    console.log('PASS measured render growth, active reservations, fallback and strict disk floor');
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
