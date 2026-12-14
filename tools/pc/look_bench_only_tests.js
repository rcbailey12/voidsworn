'use strict';
// Run against an imported Godot project. Headless simulation only, no built hulls required.
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const project = process.argv[2] || path.resolve(__dirname, '../../godot');
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'look-only-'));
const valid = ['w_hbattery_void_hull', 'w_turret_void_hull'];
function bench(name, ids, extra = []) {
  const out = path.join(temp, name);
  const run = spawnSync(process.env.GODOT_EXE || 'godot', [
    '--headless', '--path', project, '--fixed-fps', '60', 'res://bench/look_bench.tscn', '--',
    '--out', out, '--part', 'moments', '--allow-blocks', '--no-warm', '--grid', '1', '--only', ids.join(','), ...extra
  ], { encoding: 'utf8', timeout: 90000, env: { ...process.env, APPDATA: temp, XDG_DATA_HOME: temp } });
  if (run.error) throw run.error;
  const log = run.stdout + run.stderr;
  assert.doesNotMatch(log, /SCRIPT ERROR|Parse Error/);
  return { status: run.status, log, out };
}

try {
  const mixed = bench('mixed', ['absent_a', valid[0], 'absent_b']);
  assert.equal(mixed.status, 4, mixed.log);
  assert.match(mixed.log, /LOOK_BENCH_FAILED unknown --only row IDs in res:\/\/bench\/look_moments\.json: absent_a, absent_b/);
  assert.doesNotMatch(mixed.log, /LOOK_BENCH_DONE/);
  console.log('PASS look_bench mixed --only exits 4 and lists both unknown IDs');

  const custom = path.join(temp, 'custom.json');
  fs.writeFileSync(custom, JSON.stringify({ rows: [{ id: 'custom' }] }));
  const wrongFile = bench('custom', valid, ['--moments', custom]);
  assert.equal(wrongFile.status, 4, wrongFile.log);
  assert(wrongFile.log.includes('custom.json: ' + valid.join(', ')), wrongFile.log);
  console.log('PASS look_bench checks --only against the selected --moments file');

  const good = bench('valid', valid);
  assert.equal(good.status, 0, good.log);
  assert.match(good.log, /LOOK_BENCH_DONE/);
  const report = JSON.parse(fs.readFileSync(path.join(good.out, 'bench.json'), 'utf8'));
  assert.deepEqual([...new Set(report.stills.map(row => row.id))], valid);
  console.log('PASS look_bench valid --only exits 0 and simulates exactly the requested rows');
} finally {
  fs.rmSync(temp, { recursive: true, force: true });
}
