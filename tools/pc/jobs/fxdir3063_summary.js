'use strict';
// Issue 3063: summary.md for OPUS3063_FXDIR.bat. Usage: node fxdir3063_summary.js <out folder> <head sha> <control sha>
// Timing: every side (control = main, head = the director, head_off = the same head with VS_FX_DIRECTOR=off,
// head_noshadow = director on with VS_FX_BLAST_SHADOWS=off) must have a
// scene_gate.json with three measured sessions of each planned mode (base, deaths, res_2160). Look: every row of the rows
// file (look_moments_3063.json, copied into <out>) at every camera must exist on control and head, and both must have
// measured the same installed fleet. Anything missing is INCOMPLETE and the script exits 1 (Artoo on PR 3085, as #3083).
// res_2160 is the base load at 3840x2160 with no deaths: this packet makes no 4K capital-death claim (#3087 owns that).
const fs = require('fs');
const path = require('path');

const [out, head, control] = process.argv.slice(2);
if (!out) { console.error('usage: fxdir3063_summary.js <out> <head> <control>'); process.exit(2); }
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const MODES = ['base', 'deaths', 'res_2160'];
const SESSIONS = 3;
const SIDES = [['control', 'main (control)'], ['head', 'this PR, director on'], ['head_off', 'this PR, VS_FX_DIRECTOR=off'],
  ['head_noshadow', 'this PR, VS_FX_BLAST_SHADOWS=off']];
const problems = [];
const med = (a) => { const s = a.filter((x) => typeof x === 'number').sort((x, y) => x - y); return s.length ? s[Math.floor(s.length / 2)] : null; };
const f2 = (x) => (x === null || x === undefined ? 'n/a' : Number(x).toFixed(2));
const lines = [`# 3063 effects director: head ${(head || '').slice(0, 8)} vs control ${(control || '').slice(0, 8)}`, ''];

lines.push('## Timing (scene_gate, 20 ships, GPU solo)', '');
lines.push('Frame gate 12.5 ms at 1080p (RULEBOOK 3.9). Medians across sessions of each session\'s median (p99: of each',
  'session\'s p99). res_2160 is the base load at 3840x2160, no deaths; 4K capital deaths are #3087\'s slice bench.', '');
lines.push('| side | mode | sessions | GPU ms | frame ms | frame p99 ms | draw calls (visible) | late shaders |');
lines.push('|---|---|---|---|---|---|---|---|');
const gates = {};
for (const [side, label] of SIDES) {
  const dir = path.join(out, side, 'gate');
  if (fs.existsSync(path.join(dir, 'stalled.txt'))) problems.push(`${side}: scene_gate stalled (${side}/gate/stalled.txt)`);
  const text = read(path.join(dir, 'scene_gate.json'));
  let d = null;
  if (text === null) problems.push(`${side}/gate/scene_gate.json is missing`);
  else { try { d = JSON.parse(text); } catch (e) { problems.push(`${side}/gate/scene_gate.json is unreadable: ${e.message}`); } }
  gates[side] = d;
  for (const m of MODES) {
    const rows = ((d && d.modes) || {})[m] || [];
    const good = rows.filter((r) => typeof r.gpu_median === 'number' && typeof r.frame_median === 'number');
    const ok = good.length >= SESSIONS;
    if (d && !ok) problems.push(`${side} ${m}: ${good.length} of ${SESSIONS} sessions measured`);
    if (!d) { lines.push(`| ${label} | ${m} | INCOMPLETE: no report | | | | | |`); continue; }
    lines.push(`| ${label} | ${m} | ${ok ? '' : 'INCOMPLETE: '}${good.length} of ${SESSIONS} | ${f2(med(good.map((r) => r.gpu_median)))} | ${f2(med(good.map((r) => r.frame_median)))} | ${f2(med(good.map((r) => r.frame_p99)))} | ${f2(med(good.map((r) => r.dc_vis_median)))} | ${good.length ? Math.max(...good.map((r) => r.late_shaders || 0)) : 'n/a'} |`);
  }
  const log = read(path.join(out, side, 'gate.txt'));
  if (log === null) problems.push(`${side}/gate.txt is missing`);
  else for (const l of log.split(/\r?\n/)) if (/SCRIPT ERROR|\[scene_gate\] STALLED/.test(l)) problems.push(`${side} gate: ${l.trim()}`);
}
lines.push('');

// Ryan's Dec 6 list item 7 (R555): what the blast shadows cost. Two reads: the same head with and without them, and
// inside the head's own sessions, the GPU time of frames that had a shadow against those that had none.
lines.push('## Blast shadow cost (R555)', '');
lines.push('| mode | shadow frames (head) | GPU ms, frames with a shadow | GPU ms, frames without | head GPU p99 | no-shadow GPU p99 | head frame p99 | no-shadow frame p99 |');
lines.push('|---|---|---|---|---|---|---|---|');
const pick = (side, m) => (((gates[side] || {}).modes || {})[m] || []).filter((r) => typeof r.gpu_median === 'number');
let deathsShadows = 0;
let deathsFrameMed = null;
for (const m of MODES) {
  const h = pick('head', m);
  const n = pick('head_noshadow', m);
  const frames = h.reduce((a, r) => a + (typeof r.shadow_frames === 'number' ? r.shadow_frames : 0), 0);
  if (h.length && h.every((r) => typeof r.shadow_frames !== 'number')) problems.push(`head ${m}: scene_gate wrote no shadow_frames (an older scene_gate.gd?)`);
  if (n.some((r) => (r.shadow_frames || 0) > 0)) problems.push(`head_noshadow ${m}: a blast shadow was cast with VS_FX_BLAST_SHADOWS=off`);
  if (m !== 'deaths' && frames > 0) problems.push(`head ${m}: ${frames} shadow frames with no deaths or novas (routine weapon hits must not cast blast shadows)`);
  if (m === 'deaths') {
    deathsShadows = frames;
    deathsFrameMed = med(h.map((r) => r.frame_median));
  }
  lines.push(`| ${m} | ${frames} | ${f2(med(h.map((r) => r.gpu_shadowed_median)))} | ${f2(med(h.map((r) => r.gpu_unshadowed_median)))} | ${f2(med(h.map((r) => r.gpu_p99)))} | ${f2(med(n.map((r) => r.gpu_p99)))} | ${f2(med(h.map((r) => r.frame_p99)))} | ${f2(med(n.map((r) => r.frame_p99)))} |`);
}
if (gates.head && deathsShadows === 0) {
  if (deathsFrameMed !== null && deathsFrameMed < 10.0) {
    problems.push(`head deaths: no frame had a blast shadow despite real frame_ms median (${f2(deathsFrameMed)} ms) under 10 ms`);
  } else if (deathsFrameMed !== null && deathsFrameMed >= 12.5) {
    lines.push('', `Gate note: 0 shadow frames in deaths because real frame_ms median (${f2(deathsFrameMed)} ms) was over the 12.5 ms budget; the director held blast shadows back as designed (blast shadow visuals are captured in look_bench fx3063_death).`);
  } else if (deathsFrameMed !== null) {
    lines.push('', `Gate note: 0 shadow frames in deaths with real frame_ms median (${f2(deathsFrameMed)} ms) inside the 10.0 to 12.5 ms band (frame time crossed 12.5 ms during the death beat or no blast shadow slot was free; see look_bench fx3063_death).`);
  }
}
lines.push('', 'Shadows only cast for opted-in big blasts (cruiser/capital death cores and novas, never ordinary weapon hits)',
  'on screen, gated on real frame time (at most two under 10 ms, one between 10 and 12.5 ms, none over 12.5 ms).', '');

let spec = null;
try { spec = JSON.parse(read(path.join(out, 'look_moments_3063.json')) || ''); } catch { spec = null; }
if (!spec || !Array.isArray(spec.rows) || !Array.isArray(spec.cameras)) problems.push('look_moments_3063.json is missing or unreadable in the out folder');
const expected = [];
for (const row of (spec && spec.rows) || []) for (const cam of (spec && spec.cameras) || []) expected.push(`${row.id}__c${cam}`);
if (spec && expected.length !== 8) problems.push(`the rows file plans ${expected.length} cells, not 4 rows at cameras 170 and 26`);
lines.push('## Look bench (V16_37 on I15_11, look_moments_3063.json)', '');
lines.push('| row and camera | control | head |', '|---|---|---|');
for (const key of expected) {
  const cell = (side) => {
    const rel = `${side}/look/moments/${key}.png`;
    const ok = fs.existsSync(path.join(out, side, 'look', 'moments', key + '.png'));
    if (!ok) problems.push(`${side} ${key}: missing`);
    return ok ? rel : 'INCOMPLETE: missing';
  };
  lines.push(`| ${key} | ${cell('control')} | ${cell('head')} |`);
}
lines.push('');
for (const side of ['head', 'control']) {
  const log = read(path.join(out, side, 'look.txt'));
  if (log === null) { problems.push(`${side}/look.txt is missing`); continue; }
  for (const l of log.split(/\r?\n/)) if (/LOOK_BENCH (FAIL|CODE MISMATCH)|SCRIPT ERROR/.test(l)) problems.push(`${side} look: ${l.trim()}`);
}

// opus_job_head writes each checkout's measured fleet to <out>\<name>_ships_identity.txt.
const ids = ['head', 'control'].map((side) => read(path.join(out, `${side}_ships_identity.txt`)));
if (ids.some((t) => t === null)) problems.push('a side has no ships identity record (head_ships_identity.txt, control_ships_identity.txt)');
else if (ids[0] !== ids[1]) problems.push('head and control measured different installed fleets');
lines.push('## Fleet', '', ids.every((t) => t !== null) && ids[0] === ids[1] ? 'Both sides measured the same installed fleet.' : 'Fleet not proved the same, see below.', '');

lines.push(`## Verdict: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'}`, '');
lines.push(problems.length ? problems.map((p) => `- ${p}`).join('\n') : `Three sessions of ${MODES.join(', ')} on all four sides, blast shadow cost measured, every look row at both cameras on both sides, one fleet.`, '');
lines.push('Stage: PC timing and look, not yet Neon-reviewed. The key shot is the only pair in the look rows, so control and',
  'head should match except a big core flash\'s blast shadow (R555).', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'} (${problems.length} problems)`);
process.exit(problems.length ? 1 : 0);
