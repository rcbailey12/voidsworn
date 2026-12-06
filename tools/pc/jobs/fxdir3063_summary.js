'use strict';
// Issue 3063: one summary.md for OPUS3063_FXDIR.bat. Reads the scene_gate.json of each timing run (control = main,
// head = the director, head_off = the same head with VS_FX_DIRECTOR=off) and the look_bench output folders, and writes
// the medians across sessions per mode: GPU ms, frame ms, frame p99, visible draw calls. The frame gate is 12.5 ms
// (RULEBOOK 3.9). Only numbers the runs wrote; a missing run says so.
//   node fxdir3063_summary.js <job out folder>
const fs = require('fs');
const path = require('path');
const out = process.argv[2];
if (!out) { console.error('usage: node fxdir3063_summary.js <out>'); process.exit(2); }
const runs = [['control', 'main (control)'], ['head', 'this PR, director on'], ['head_off', 'this PR, VS_FX_DIRECTOR=off']];
const med = (a) => { const s = a.filter((x) => typeof x === 'number').sort((x, y) => x - y); return s.length ? s[Math.floor(s.length / 2)] : null; };
const f2 = (x) => (x === null || x === undefined ? 'n/a' : Number(x).toFixed(2));
const lines = ['# Issue 3063: effects director PC packet', '', 'Frame gate 12.5 ms at 1080p (RULEBOOK 3.9). Medians across sessions of each session\'s median (p99: of each session\'s p99).', ''];
const modes = new Set();
const data = {};
for (const [key] of runs) {
  const p = path.join(out, key, 'gate', 'scene_gate.json');
  if (!fs.existsSync(p)) continue;
  try { data[key] = JSON.parse(fs.readFileSync(p, 'utf8')); } catch (e) { data[key] = { error: String(e) }; }
  for (const m of Object.keys((data[key] || {}).modes || {})) modes.add(m);
}
lines.push('| run | mode | sessions | GPU ms | frame ms | frame p99 ms | draw calls (visible) | late shaders |');
lines.push('|---|---|---|---|---|---|---|---|');
for (const [key, label] of runs) {
  const d = data[key];
  if (!d) { lines.push(`| ${label} | (not run) | | | | | | |`); continue; }
  if (d.error) { lines.push(`| ${label} | unreadable: ${d.error} | | | | | | |`); continue; }
  for (const m of modes) {
    const rows = (d.modes || {})[m] || [];
    if (!rows.length) continue;
    lines.push(`| ${label} | ${m} | ${rows.length} | ${f2(med(rows.map((r) => r.gpu_median)))} | ${f2(med(rows.map((r) => r.frame_median)))} | ${f2(med(rows.map((r) => r.frame_p99)))} | ${f2(med(rows.map((r) => r.dc_vis_median)))} | ${Math.max(...rows.map((r) => r.late_shaders || 0))} |`);
  }
}
lines.push('', '## Look bench (V16_37 on I15_11, cameras 170 and 26)', '');
for (const key of ['control', 'head']) {
  const dir = path.join(out, key, 'look', 'moments');
  const pics = fs.existsSync(dir) ? fs.readdirSync(dir).filter((f) => f.endsWith('.png')) : [];
  lines.push(`- ${key}: ${pics.length} pictures in ${path.join(key, 'look', 'moments')}`);
}
lines.push('', 'The key shot is the only pair in these rows, so control and head should match except a big core flash\'s blast shadow (R555).');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n') + '\n');
console.log(lines.join('\n'));
