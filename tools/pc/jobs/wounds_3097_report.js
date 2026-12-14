'use strict';
// Issue 3097: summary.md for OPUS3097_WOUNDS.bat. Usage: node wounds_3097_report.js <out folder> <head sha> <control sha>
// Every row of the job's rows file (look_moments_3097.json, copied into <out>) at every camera must exist on both sides,
// and both sides must have measured the same installed fleet. Anything missing is INCOMPLETE and the script exits 1.
// Artoo on PR 3928 (bfc8a4f6): a wound close-up (focus "wound") keeps a default-camera still when it finds no open cutout,
// so each side's bench.json must record wound.complete for every such row and camera. Those close-ups face the cutout, so
// their poses can differ: they are detail views. The fixed-angle rows are the matched brightness comparison.
const fs = require('fs');
const path = require('path');

const [out, head, control] = process.argv.slice(2);
if (!out) { console.error('usage: wounds_3097_report.js <out> <head> <control>'); process.exit(2); }
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const problems = [];
const lines = [`# 3097 wound brightness clamps removed: head ${(head || '').slice(0, 8)} vs control ${(control || '').slice(0, 8)}`, ''];

let spec = null;
try { spec = JSON.parse(read(path.join(out, 'look_moments_3097.json')) || ''); } catch { spec = null; }
if (!spec || !Array.isArray(spec.rows) || !Array.isArray(spec.cameras)) problems.push('look_moments_3097.json is missing or unreadable in the out folder');
const expected = [];
for (const row of (spec && spec.rows) || []) {
  const frames = (row.windows || []).reduce((n, w) => n + Number(w[2] || 0), 0);
  for (const cam of (spec && spec.cameras) || []) {
    expected.push({ key: `${row.id}__c${cam}`, id: row.id, cam: Number(cam), clip: !!row.clip, frames,
      wound: row.focus === 'wound', label: row.label || row.id });
  }
}

function cell(side, want) {
  const base = path.join(out, side, 'look', 'moments', want.key);
  if (want.clip) {
    if (!fs.existsSync(base)) return { ok: false, text: 'missing' };
    const n = fs.readdirSync(base).filter((f) => f.endsWith('.png')).length;
    return { ok: n >= want.frames, text: `${side}/look/moments/${want.key} (${n} of ${want.frames} frames)` };
  }
  return fs.existsSync(base + '.png') ? { ok: true, text: `${side}/look/moments/${want.key}.png` } : { ok: false, text: 'missing' };
}
const bench = {};
for (const side of ['head', 'control']) {
  try { bench[side] = JSON.parse(read(path.join(out, side, 'look', 'bench.json')) || ''); } catch { bench[side] = null; }
  if (!bench[side] || !Array.isArray(bench[side].stills)) problems.push(`${side}/look/bench.json is missing or unreadable`);
}
function woundOf(side, want) {
  const stills = (bench[side] && bench[side].stills) || [];
  const s = stills.find((x) => x.part === 'moments' && x.id === want.id && Number(x.cam) === want.cam);
  return s && s.wound ? s.wound : null;
}
function woundText(w) {
  if (!w) return 'no wound record';
  return w.complete === true ? `cutout found (${w.mouths} open)` : `NO CUTOUT (${w.mouths} open, default camera kept)`;
}
for (const [title, wound] of [['Matched brightness comparison (fixed angle, same pose both sides)', false],
  ['Wound close-ups (detail views: each side faces its own largest cutout, so poses can differ)', true]]) {
  lines.push(`## ${title}`, '');
  lines.push(wound ? '| row and camera | control (clamped) | head (R555, no clamp) | cutout control / head |'
    : '| row and camera | control (clamped) | head (R555, no clamp) |', wound ? '|---|---|---|---|' : '|---|---|---|');
  for (const want of expected.filter((w) => w.wound === wound)) {
    const c = cell('control', want);
    const h = cell('head', want);
    if (!c.ok) problems.push(`control ${want.key}: ${c.text}`);
    if (!h.ok) problems.push(`head ${want.key}: ${h.text}`);
    let extra = '';
    if (wound) {
      const wc = woundOf('control', want);
      const wh = woundOf('head', want);
      if (!wc || wc.complete !== true) problems.push(`control ${want.key}: ${woundText(wc)}`);
      if (!wh || wh.complete !== true) problems.push(`head ${want.key}: ${woundText(wh)}`);
      extra = ` ${woundText(wc)} / ${woundText(wh)} |`;
    }
    lines.push(`| ${want.key} | ${c.ok ? '' : 'INCOMPLETE: '}${c.text} | ${h.ok ? '' : 'INCOMPLETE: '}${h.text} |${extra}`);
  }
  lines.push('');
}

for (const side of ['head', 'control']) {
  const log = read(path.join(out, side, 'look.txt'));
  if (log === null) { problems.push(`${side}/look.txt is missing`); continue; }
  for (const l of log.split(/\r?\n/)) if (/LOOK_BENCH (FAIL|CODE MISMATCH|WOUND MISSING)|strict row failed|SCRIPT ERROR/.test(l)) problems.push(`${side}: ${l.trim()}`);
}

// opus_job_head writes each checkout's measured fleet to <out>\<name>_ships_identity.txt.
const ids = ['head', 'control'].map((side) => read(path.join(out, `${side}_ships_identity.txt`)));
if (ids.some((t) => t === null)) problems.push('a side has no ships identity record (head_ships_identity.txt, control_ships_identity.txt)');
else if (ids[0] !== ids[1]) problems.push('head and control measured different installed fleets');
lines.push('## Fleet', '', ids.every((t) => t !== null) && ids[0] === ids[1] ? 'Both sides measured the same installed fleet.' : 'Fleet not proved the same, see below.', '');

lines.push(`## Verdict: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'}`, '');
lines.push(problems.length ? problems.map((p) => `- ${p}`).join('\n') : 'Every row at every camera on both sides (strict bench), every close-up found its cutout, one fleet.', '');
lines.push('Stage: PC look, not yet Neon-reviewed. Judge by eye (R555): brighter interior walls and soft glow are expected where',
  'the faction table asks for them; flag only blown-out white, lost hue or a wound that reads as a flat portal.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'} (${expected.length} cells a side, ${problems.length} problems)`);
process.exit(problems.length ? 1 : 0);
