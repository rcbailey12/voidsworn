'use strict';
// Issue 4440: the "detail" action of tools/pc/jobs/exe3055_ships_snapshot.ps1. An export project passes only when it holds
// every tracked assets/ships/detail/*.png byte for byte. The snapshot actions have their own test beside the script.
const assert = require('assert');
const cp = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const ROOT = path.resolve(__dirname, '..', '..', '..');
const PS1 = path.join(ROOT, 'tools', 'pc', 'jobs', 'exe3055_ships_snapshot.ps1');
const REAL = path.join(ROOT, 'godot', 'assets', 'ships', 'detail');
const PS = process.platform === 'win32'
  ? path.join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe')
  : 'pwsh';

const detail = (project, ...more) => {
  const r = cp.spawnSync(PS, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', PS1, '-Action', 'detail',
    '-Destination', project, ...more], { encoding: 'utf8' });
  assert.ifError(r.error);
  return { status: r.status, out: r.stdout + r.stderr };
};

const work = fs.mkdtempSync(path.join(os.tmpdir(), 'exe3055_detail_'));
try {
  // The tracked maps themselves, against this checkout's folder, which the action finds by itself.
  const project = path.join(work, 'export project', 'godot');
  const copy = path.join(project, 'assets', 'ships', 'detail');
  const restore = () => fs.cpSync(REAL, copy, { recursive: true });
  restore();
  const maps = fs.readdirSync(REAL, { recursive: true }).filter((f) => f.endsWith('.png'));
  assert(maps.includes('chorus_grain.png') && maps.includes('voidsworn_n.png'), 'the tracked maps are where the game reads them');
  let r = detail(project);
  assert.strictEqual(r.status, 0, `matching maps must pass: ${r.out}`);
  assert(r.out.includes(`in sync: ${maps.length} png`), `every map must be counted: ${r.out}`);

  // Same size, one byte changed: only a content hash can see it.
  const stale = path.join(copy, 'corsair_grain.png');
  const bytes = fs.readFileSync(stale);
  bytes[bytes.length >> 1] ^= 1;
  fs.writeFileSync(stale, bytes);
  r = detail(project);
  assert.notStrictEqual(r.status, 0, 'a stale map must fail');
  assert(/corsair_grain\.png stale/.test(r.out), `the stale map must be named: ${r.out}`);
  assert(!/chorus_grain\.png/.test(r.out), 'a matching map must not be named');

  // Restored, then lost.
  restore();
  assert.strictEqual(detail(project).status, 0, 'the restored map must pass');
  fs.rmSync(path.join(copy, 'ithar_n.png'));
  r = detail(project);
  assert(r.status !== 0 && /ithar_n\.png missing/.test(r.out), `a missing map must fail by name: ${r.out}`);

  // Nothing to compare is a failure, never a pass.
  const empty = path.join(work, 'empty');
  fs.mkdirSync(empty);
  assert.notStrictEqual(detail(project, '-RepoDetail', empty).status, 0, 'an empty repo folder must fail');
  assert.notStrictEqual(detail(path.join(ROOT, 'godot')).status, 0, 'the checkout must not be compared with itself');
  assert.notStrictEqual(detail(path.join(work, 'nowhere')).status, 0, 'a project without the folder must fail');
  console.log(`PASS: exe3055 ship detail sync (${maps.length} tracked maps)`);
} finally {
  fs.rmSync(work, { recursive: true, force: true });
}
