'use strict';
// Issue 3055 run 4: self-test for stage_soak_report.js (separate repeat-speed and memory verdict lines,
// real memory growth bounds on RAM, VRAM, peak VRAM and textures).
const assert = require('assert');
const cp = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const REPORT = path.join(__dirname, 'stage_soak_report.js');
const WORKLOAD = { seed: 1001, map: 'storm', ships: ['a', 'b'], terrain: 33 };

function runCase(label, battles, rows, extraArgs = ['--packaged']) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'soak_report_test_'));
  try {
    fs.writeFileSync(path.join(dir, 'exe.jsonl'), battles.map((b) => JSON.stringify(b)).join('\n') + '\n');
    fs.writeFileSync(path.join(dir, 'exe_soak.jsonl'), rows.map((r) => JSON.stringify(r)).join('\n') + '\n');
    const res = cp.spawnSync(process.execPath, [REPORT, dir, 'exe', String(battles.length), ...extraArgs], { encoding: 'utf8' });
    const md = fs.readFileSync(path.join(dir, 'exe.md'), 'utf8');
    return { status: res.status, md, stdout: res.stdout, stderr: res.stderr };
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function makeBattles(n, repeatMs = 1600) {
  const out = [];
  for (let i = 0; i < n; i++) {
    out.push({
      n: i + 1,
      kind: 'quick',
      repeat: i > 0,
      total_ms: i === 0 ? 28000 : repeatMs + i * 10,
      cover_drop_ms: i === 0 ? 25000 : 950,
      workload: WORKLOAD,
    });
  }
  return out;
}

function makeRows(n, vramSeries, ramSeries, texSeries) {
  const out = [];
  for (let i = 0; i <= n; i++) {
    out.push({
      before_battle: i + 1,
      nodes: i === 0 ? 300 : 700,
      orphans: 0,
      objects: 4000,
      resources: 500,
      stager_keys: 40,
      stage_plates_shown: 0,
      ram_mb: ramSeries[i],
      ram_source: 'windows_working_set',
      vram_mb: vramSeries[i],
      tex_mb: texSeries[i],
      buf_mb: 400,
      backdrop_nodes: 200,
      stage_nodes: i === 0 ? 0 : 126,
      stage_battles: i,
      stage_models: i === 0 ? 0 : 5,
      stage_shield_poses: i === 0 ? 0 : 7,
      stage_debris_stock: 0,
      stage_damage_templates: 20,
      stage_power_templates: 18,
      hull_geometry: 5,
      hull_room_partitions: 5,
      world_bake_textures: 5,
      terrain_keep: 6,
    });
  }
  return out;
}

// 1. Clean pass: fast repeats, flat RAM/VRAM/textures
{
  const vram = [1400, 2750, 2780, 2740, 2790, 2770, 2810, 2760, 2790, 2755, 2800, 2785, 2770];
  const ram = [3200, 4930, 4920, 4910, 4925, 4905, 4915, 4900, 4910, 4905, 4895, 4900, 4898];
  const tex = [900, 2000, 2020, 1995, 2030, 2010, 2040, 2005, 2025, 2010, 2035, 2020, 2015];
  const r = runCase('pass', makeBattles(12, 1550), makeRows(12, vram, ram, tex));
  assert.strictEqual(r.status, 0, 'clean soak must exit 0');
  assert(r.md.includes('- Repeat speed: **PASS**'), 'missing Repeat speed PASS line');
  assert(r.md.includes('- Memory: **PASS**'), 'missing Memory PASS line');
  assert(!r.md.includes('\u2014'), 'must not contain em dashes');
}

// 2. R8-like regression: fast repeats PASS, VRAM +713 MB FAILS memory
{
  const vram = [1386, 2747, 2900, 3050, 3180, 3290, 3360, 3410, 3440, 3455, 3480, 3503, 3460];
  const ram = [3200, 4934, 4930, 4920, 4915, 4910, 4905, 4900, 4902, 4899, 4901, 4900, 4898];
  const tex = [900, 1950, 2100, 2220, 2320, 2400, 2460, 2500, 2520, 2529, 2550, 2576, 2540];
  const r = runCase('vram-grow', makeBattles(12, 1550), makeRows(12, vram, ram, tex));
  assert.strictEqual(r.status, 1, 'VRAM growth +713 MB must exit 1');
  assert(r.md.includes('- Repeat speed: **PASS**'), 'repeat speed line should still report PASS');
  assert(r.md.includes('- Memory: **FAIL**'), 'memory line must report FAIL');
  assert(r.md.includes('VRAM grew 713 MB'), 'must explain VRAM growth failure');
}

// 3. Speed fail with flat memory: speed FAIL, memory PASS
{
  const vram = [1400, 2750, 2760, 2755, 2765, 2750, 2760];
  const ram = [3200, 4900, 4905, 4900, 4910, 4902, 4900];
  const tex = [900, 2000, 2010, 2005, 2015, 2000, 2010];
  const r = runCase('speed-fail', makeBattles(6, 2300), makeRows(6, vram, ram, tex));
  assert.strictEqual(r.status, 1, 'slow repeats must exit 1');
  assert(r.md.includes('- Repeat speed: **FAIL**'), 'repeat speed line must report FAIL');
  assert(r.md.includes('- Memory: **PASS**'), 'memory line should still report PASS');
}

// 4. Peak VRAM spike (+450 MB mid-soak then settles to +100 MB): must fail peak bound
{
  const vram = [1400, 2700, 2900, 3150, 3050, 2850, 2800];
  const ram = [3200, 4900, 4900, 4900, 4900, 4900, 4900];
  const tex = [900, 2000, 2050, 2100, 2080, 2050, 2040];
  const r = runCase('peak-vram', makeBattles(6, 1500), makeRows(6, vram, ram, tex));
  assert.strictEqual(r.status, 1, 'peak VRAM spike +450 MB must exit 1');
  assert(r.md.includes('- Memory: **FAIL**'), 'memory line must report FAIL on peak spike');
  assert(r.md.includes('VRAM peaked +450 MB'), 'must cite peak VRAM delta');
}

// 5. Missing GPU measurement in --packaged mode still fails memory
{
  const vram = [0, 0, 0, 0, 0, 0, 0];
  const ram = [3200, 4900, 4900, 4900, 4900, 4900, 4900];
  const tex = [0, 0, 0, 0, 0, 0, 0];
  const r = runCase('missing-gpu', makeBattles(6, 1500), makeRows(6, vram, ram, tex));
  assert.strictEqual(r.status, 1, 'missing GPU metrics in --packaged mode must exit 1');
  assert(r.md.includes('- Memory: **FAIL**'), 'memory line must report FAIL');
}

console.log('PASS: stage_soak_report_selftest (5 cases)');
