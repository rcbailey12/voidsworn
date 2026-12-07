'use strict';
// Issue 3112: summary.md for OPUS3112_LAUNCH.bat. Usage: node launch_3112_report.js <out folder> <head sha> <control sha>
// Every row of the job's rows file (look_moments_3112.json, copied into <out>) at every camera must exist on both
// sides: a clip row with all its frames, a still row with its strip. The probe must pass and both sides must have
// measured the same installed fleet. Anything missing is INCOMPLETE and the script exits 1 (Artoo on PR 3083).
const fs = require('fs');
const path = require('path');

const [out, head, control] = process.argv.slice(2);
if (!out) { console.error('usage: launch_3112_report.js <out> <head> <control>'); process.exit(2); }
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const problems = [];
const lines = [`# 3112 launch: head ${(head || '').slice(0, 8)} vs control ${(control || '').slice(0, 8)}`, ''];

const probeText = read(path.join(out, 'head', 'probe.txt'));
const probe = (probeText || '').split(/\r?\n/).filter((l) => /LAUNCH_TRACE|LAUNCH_SPEED_CURVE|speed drops|position jumps/.test(l));
if (probeText === null) problems.push('head/probe.txt is missing');
else if (!/LAUNCH_SPEED_CURVE mode=all failures=0/.test(probeText) || !/LAUNCH_SPEED_CURVE mode=off failures=0/.test(probeText)) problems.push('the launch speed trace did not pass');
lines.push('## Launch speed trace (head, launch_speed_curve_check.gd)', '');
lines.push(probe.length ? '```\n' + probe.join('\n') + '\n```' : 'No probe output.', '');

let spec = null;
try { spec = JSON.parse(read(path.join(out, 'look_moments_3112.json')) || ''); } catch { spec = null; }
if (!spec || !Array.isArray(spec.rows) || !Array.isArray(spec.cameras)) problems.push('look_moments_3112.json is missing or unreadable in the out folder');
const expected = [];
for (const row of (spec && spec.rows) || []) {
  const frames = (row.windows || []).reduce((n, w) => n + Number(w[2] || 0), 0);
  for (const cam of (spec && spec.cameras) || []) expected.push({ key: `${row.id}__c${cam}`, clip: !!row.clip, frames });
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
lines.push('## Look bench rows (look_moments_3112.json)', '');
lines.push('| row and camera | control | head |', '|---|---|---|');
for (const want of expected) {
  const c = cell('control', want);
  const h = cell('head', want);
  if (!c.ok) problems.push(`control ${want.key}: ${c.text}`);
  if (!h.ok) problems.push(`head ${want.key}: ${h.text}`);
  lines.push(`| ${want.key} | ${c.ok ? '' : 'INCOMPLETE: '}${c.text} | ${h.ok ? '' : 'INCOMPLETE: '}${h.text} |`);
}
lines.push('');

for (const side of ['head', 'control']) {
  const log = read(path.join(out, side, 'look.txt'));
  if (log === null) { problems.push(`${side}/look.txt is missing`); continue; }
  for (const l of log.split(/\r?\n/)) if (/LOOK_BENCH (FAIL|CODE MISMATCH)|SCRIPT ERROR/.test(l)) problems.push(`${side}: ${l.trim()}`);
}

// opus_job_head writes each checkout's measured fleet to <out>\<name>_ships_identity.txt.
const ids = ['head', 'control'].map((side) => read(path.join(out, `${side}_ships_identity.txt`)));
if (ids.some((t) => t === null)) problems.push('a side has no ships identity record (head_ships_identity.txt, control_ships_identity.txt)');
else if (ids[0] !== ids[1]) problems.push('head and control measured different installed fleets');
lines.push('## Fleet', '', ids.every((t) => t !== null) && ids[0] === ids[1] ? 'Both sides measured the same installed fleet.' : 'Fleet not proved the same, see below.', '');

lines.push(`## Verdict: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'}`, '');
lines.push(problems.length ? problems.map((p) => `- ${p}`).join('\n') : 'Every row at both cameras on both sides, speed trace passed, one fleet.', '');
lines.push('Stage: PC look, not yet Neon-reviewed. Control is main (slide eases to a stop, drive eases in from zero); head is one',
  'continuous speed curve from the tube mouth to the target. Frames are 30 fps, 3 s from the order.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'} (${expected.length} cells a side, ${problems.length} problems)`);
process.exit(problems.length ? 1 : 0);
