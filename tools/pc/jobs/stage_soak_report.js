// Issue 3055 (Artoo on PR 3079, Board run 4 Dec 9 2026): soak.md from a kept-stage soak launch
// (load_clock_drive.gd quick:N with the stage on).
// node stage_soak_report.js <folder> <log name> <battles> [--packaged]
// Checks N timed battles in <name>.jsonl, N + 1 rows in <name>_soak.jsonl (before each battle and after the last
// return to the title), and reports the repeat-speed result and the memory verdict on separate lines. Memory fails
// when growth over the repeats (after battle 1 to the last row, or peak over repeats) exceeds the stated bounds.
'use strict';
const fs = require('fs');
const path = require('path');

const REPEAT_LIMIT_MS = 2000;
const RAM_GROWTH_MAX_MB = 250;
const RAM_PEAK_GROWTH_MAX_MB = 350;
const VRAM_GROWTH_MAX_MB = 250;
const VRAM_PEAK_GROWTH_MAX_MB = 350;
const TEX_GROWTH_MAX_MB = 250;

const [dir, name, wantArg, mode] = process.argv.slice(2);
const want = parseInt(wantArg, 10);
if (!dir || !name || !(want > 0) || (mode && mode !== '--packaged')) {
  console.error('usage: node stage_soak_report.js <folder> <log name> <battles> [--packaged]');
  process.exit(2);
}
const read = (f) => (fs.existsSync(f) ? fs.readFileSync(f, 'utf8').split(/\r?\n/).filter(Boolean).map((l) => JSON.parse(l)) : null);
const round1 = (x) => Math.round(x * 10) / 10;
const signedMb = (d) => `${d > 0 ? '+' : ''}${d.toFixed(1)} MB`;
const median = (vals) => {
  const s = vals.slice().sort((a, b) => a - b);
  const m = Math.floor(s.length / 2);
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
};

const battles = read(path.join(dir, name + '.jsonl'));
const rows = read(path.join(dir, name + '_soak.jsonl'));
const out = [`# Kept battle stage soak, ${want} Quick battles (issue 3055)`, ''];
const runFails = [];
const speedFails = [];
const memFails = [];

if (!battles) runFails.push(`no ${name}.jsonl: the launch timed no battle (see ${name}_console.txt)`);
else if (battles.length !== want) runFails.push(`${battles.length} of ${want} battles timed`);
if (!rows) runFails.push(`no ${name}_soak.jsonl`);
else {
  if (rows.length !== want + 1) runFails.push(`${rows.length} soak rows, want ${want + 1} (one before each battle and one after the last)`);
  rows.forEach((r, i) => { if (r.before_battle !== i + 1) runFails.push(`soak row ${i + 1} is before battle ${r.before_battle}`); });
  const last = rows[rows.length - 1];
  if (last && last.stage_battles !== want) runFails.push(`the last row shows ${last ? last.stage_battles : 0} battles on the kept stage, want ${want}`);
}

const packaged = mode === '--packaged';
if (packaged) {
  const ref = JSON.stringify(battles?.[0]?.workload);
  if (want < 5) speedFails.push('need four repeats after the cold battle');
  for (const [i, b] of (battles || []).entries()) {
    if (b.kind !== 'quick' || b.workload?.seed !== 1001 || JSON.stringify(b.workload) !== ref) {
      runFails.push(`battle ${i + 1}: expected the same Quick Battle workload at seed 1001`);
    }
    if (i >= 1 && i <= 4 && (!(b.total_ms > 0) || b.total_ms >= REPEAT_LIMIT_MS)) {
      speedFails.push(`battle ${i + 1}: click to first order ${b.total_ms} ms, needs under ${REPEAT_LIMIT_MS} ms`);
    }
  }
  for (const r of rows || []) {
    if (!(r.ram_mb > 0) || r.ram_source !== 'windows_working_set') memFails.push(`row ${r.before_battle}: no Windows working set measurement`);
    if (!(r.vram_mb > 0) || !(r.tex_mb > 0)) memFails.push(`row ${r.before_battle}: no GPU memory measurement`);
    if (r.orphans > 0 || r.stage_plates_shown > 0) memFails.push(`row ${r.before_battle}: ${r.orphans} orphans, ${r.stage_plates_shown} parked plates still shown`);
  }
}

const memBits = [];
if (rows && rows.length >= 3) {
  const a = rows[1];
  const z = rows[rows.length - 1];
  const repeatRows = rows.slice(1);
  if (a.ram_mb > 0 && z.ram_mb > 0 && a.ram_source === z.ram_source) {
    const d = round1(z.ram_mb - a.ram_mb);
    const vals = repeatRows.filter((r) => r.ram_mb > 0 && r.ram_source === a.ram_source).map((r) => r.ram_mb);
    const peakD = round1(Math.max(...vals) - a.ram_mb);
    memBits.push(`RAM ${a.ram_mb} to ${z.ram_mb} MB (${signedMb(d)}, bound <= ${RAM_GROWTH_MAX_MB} MB; peak ${signedMb(peakD)}, bound <= ${RAM_PEAK_GROWTH_MAX_MB} MB)`);
    if (d > RAM_GROWTH_MAX_MB) memFails.push(`RAM grew ${d} MB from after battle 1 (${a.ram_mb} MB) to last (${z.ram_mb} MB), bound <= ${RAM_GROWTH_MAX_MB} MB`);
    if (peakD > RAM_PEAK_GROWTH_MAX_MB) memFails.push(`RAM peaked +${peakD} MB over after battle 1 (${a.ram_mb} MB), bound <= ${RAM_PEAK_GROWTH_MAX_MB} MB`);
  }
  if (a.vram_mb > 0 && z.vram_mb > 0) {
    const d = round1(z.vram_mb - a.vram_mb);
    const vals = repeatRows.filter((r) => r.vram_mb > 0).map((r) => r.vram_mb);
    const peakD = round1(Math.max(...vals) - a.vram_mb);
    memBits.push(`VRAM ${a.vram_mb} to ${z.vram_mb} MB (${signedMb(d)}, bound <= ${VRAM_GROWTH_MAX_MB} MB; peak ${signedMb(peakD)}, bound <= ${VRAM_PEAK_GROWTH_MAX_MB} MB)`);
    if (d > VRAM_GROWTH_MAX_MB) memFails.push(`VRAM grew ${d} MB from after battle 1 (${a.vram_mb} MB) to last (${z.vram_mb} MB), bound <= ${VRAM_GROWTH_MAX_MB} MB`);
    if (peakD > VRAM_PEAK_GROWTH_MAX_MB) memFails.push(`VRAM peaked +${peakD} MB over after battle 1 (${a.vram_mb} MB), bound <= ${VRAM_PEAK_GROWTH_MAX_MB} MB`);
  } else if (!packaged) {
    memBits.push('VRAM not measured (headless)');
  }
  if (a.tex_mb > 0 && z.tex_mb > 0) {
    const d = round1(z.tex_mb - a.tex_mb);
    memBits.push(`textures ${a.tex_mb} to ${z.tex_mb} MB (${signedMb(d)}, bound <= ${TEX_GROWTH_MAX_MB} MB)`);
    if (d > TEX_GROWTH_MAX_MB) memFails.push(`texture memory grew ${d} MB from after battle 1 (${a.tex_mb} MB) to last (${z.tex_mb} MB), bound <= ${TEX_GROWTH_MAX_MB} MB`);
  }
}

const repeatSlice = (battles || []).slice(1, packaged ? 5 : undefined).map((b) => b.total_ms).filter((v) => Number.isFinite(v) && v > 0);
const allRepeatSlice = (battles || []).slice(1).map((b) => b.total_ms).filter((v) => Number.isFinite(v) && v > 0);
let speedStatus = 'PASS';
let speedDetail = '';
if (!battles || battles.length < 2) {
  speedStatus = 'FAIL';
  speedDetail = 'no repeat battles timed';
} else if (speedFails.length) {
  speedStatus = 'FAIL';
  const minS = (Math.min(...repeatSlice) / 1000).toFixed(2);
  const maxS = (Math.max(...repeatSlice) / 1000).toFixed(2);
  const medS = (median(repeatSlice) / 1000).toFixed(2);
  speedDetail = repeatSlice.length
    ? `battles 2-${1 + repeatSlice.length}: ${minS}-${maxS} s, median ${medS} s (bound < ${(REPEAT_LIMIT_MS / 1000).toFixed(2)} s)`
    : 'missing repeat timings';
} else {
  speedStatus = packaged ? 'PASS' : 'INFO';
  const minS = (Math.min(...repeatSlice) / 1000).toFixed(2);
  const maxS = (Math.max(...repeatSlice) / 1000).toFixed(2);
  const medS = (median(repeatSlice) / 1000).toFixed(2);
  const allInfo = allRepeatSlice.length > repeatSlice.length
    ? `; all ${allRepeatSlice.length} repeats ${(Math.min(...allRepeatSlice) / 1000).toFixed(2)}-${(Math.max(...allRepeatSlice) / 1000).toFixed(2)} s, median ${(median(allRepeatSlice) / 1000).toFixed(2)} s`
    : '';
  speedDetail = `battles 2-${1 + repeatSlice.length}: ${minS}-${maxS} s, median ${medS} s${packaged ? ` (bound < ${(REPEAT_LIMIT_MS / 1000).toFixed(2)} s)` : ''}${allInfo}`;
}

let memStatus = 'PASS';
if (!rows || rows.length < 3 || memFails.length) memStatus = 'FAIL';
const memDetail = memBits.length ? memBits.join('; ') : 'no repeat memory rows';

const fails = [...runFails, ...speedFails, ...memFails];
out.push(
  fails.length
    ? '**FAIL: the soak missed a required check**'
    : `**PASS: ${want} battles finished on one kept stage${packaged ? ', repeat speed and memory within bounds' : ''}**`,
  '',
  `- Repeat speed: **${speedStatus}** (${speedDetail})`,
  `- Memory: **${memStatus}** (${memDetail})`,
  ''
);
for (const f of fails) out.push('- ' + f);
if (rows && rows.length) {
  const cols = ['nodes', 'orphans', 'objects', 'resources', 'stager_keys', 'stage_plates_shown', 'ram_mb', 'ram_source', 'vram_mb', 'tex_mb', 'buf_mb',
    'backdrop_nodes', 'stage_nodes', 'stage_battles', 'stage_models', 'stage_shield_poses', 'stage_debris_stock',
    'stage_damage_templates', 'stage_power_templates', 'hull_geometry', 'hull_room_partitions',
    'world_bake_textures', 'world_bake_images', 'world_bake_unsaved', 'terrain_keep'];
  out.push('', 'Measurements, taken on the title before each battle (row 1 is before any battle):', '');
  out.push('| Before battle | ' + cols.join(' | ') + ' |', '|' + ' --- |'.repeat(cols.length + 1));
  for (const r of rows) out.push(`| ${r.before_battle} | ` + cols.map((c) => (r[c] == null ? '-' : r[c])).join(' | ') + ' |');
  if (rows.length >= 3) {
    const a = rows[1];
    const z = rows[rows.length - 1];
    out.push('', 'From the row after battle 1 to the last row:', '');
    for (const c of ['nodes', 'orphans', 'objects', 'resources', 'stager_keys', 'ram_mb', 'vram_mb', 'tex_mb', 'buf_mb']) {
      if (a[c] == null || z[c] == null) continue;
      if (c.endsWith('_mb') && !(a[c] > 0 && z[c] > 0)) continue;
      if (c === 'ram_mb' && a.ram_source !== z.ram_source) continue;
      const d = round1(z[c] - a[c]);
      out.push(`- ${c}: ${a[c]} to ${z[c]} (${d > 0 ? 'rose ' + d : d < 0 ? 'fell ' + -d : 'flat'})`);
    }
  }
  if (rows.length >= 5) {
    out.push('', 'Range across the last four samples (MB):');
    for (const c of ['ram_mb', 'vram_mb', 'tex_mb', 'buf_mb']) {
      const values = rows.slice(-4).map((r) => r[c]);
      if (values.every((v) => Number.isFinite(v) && v > 0)) out.push(`- ${c}: ${Math.min(...values)} to ${Math.max(...values)}`);
    }
  }
}
if (battles && battles.length) {
  out.push('', 'Click to first order per battle (s): ' + battles.map((b) => (b.total_ms / 1000).toFixed(3)).join(', '));
  out.push('Click to cover drop per battle (s): ' + battles.map((b) => b.cover_drop_ms == null ? '-' : (b.cover_drop_ms / 1000).toFixed(3)).join(', '));
}
const shots = fs.readdirSync(dir).filter((f) => f.startsWith(name + '_b') && f.endsWith('.png'));
if (shots.length) out.push('', 'Pictures for the battle 1 vs later comparison: ' + shots.sort().join(', '));
fs.writeFileSync(path.join(dir, name + '.md'), out.join('\n') + '\n');
console.log(out.join('\n'));
process.exit(fails.length ? 1 : 0);
