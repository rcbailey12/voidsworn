'use strict';
// Issue 3061: summary.md for OPUS3061_CAGE.bat. Usage: node cage_3061_report.js <out folder> <head sha> <control sha>
// Every row of the job's rows file (look_moments_3061.json, copied into <out>) at every camera must exist on all four
// sides (control, head, head_fitted, head_edge): a clip row with all its frames, a still row with its strip. The head's
// shape check must pass, every return code each side recorded (<side>/rc.txt) must be 0, and head and control must
// have measured the same installed fleet. Anything missing or nonzero is INCOMPLETE and the script exits 1.
const fs = require('fs');
const path = require('path');

const [out, head, control] = process.argv.slice(2);
if (!out) { console.error('usage: cage_3061_report.js <out> <head> <control>'); process.exit(2); }
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const SIDES = [
  ['control', 'main, today\'s shield'],
  ['head', 'cage (default)'],
  ['head_fitted', 'head, VS_SHIELD_LOOK=fitted'],
  ['head_edge', 'head, VS_SHIELD_REST=edge'],
];
const problems = [];
const lines = [`# 3061 shield cage: head ${(head || '').slice(0, 8)} vs control ${(control || '').slice(0, 8)}`, ''];

const shapeText = read(path.join(out, 'head', 'shape.txt'));
const shape = (shapeText || '').split(/\r?\n/).filter((l) => /clearance|face angle|outside|stray|shots|glb|shield_cage_3061_check:|FAIL/i.test(l));
if (shapeText === null) problems.push('head/shape.txt is missing');
else if (!/shield_cage_3061_check: PASS/.test(shapeText)) problems.push('the shape check did not pass');
lines.push('## Shape on the installed V16_37 and I15_11 (head)', '');
lines.push(shape.length ? '```\n' + shape.join('\n') + '\n```' : 'No shape output.', '');

lines.push('## Return codes', '', '| side | settings | steps |', '|---|---|---|');
for (const [side] of SIDES) {
  const rc = read(path.join(out, side, 'rc.txt'));
  if (rc === null) { problems.push(`${side}/rc.txt is missing (the side never started)`); lines.push(`| ${side} | | INCOMPLETE: no rc.txt |`); continue; }
  const steps = [];
  let settings = '';
  for (const l of rc.split(/\r?\n/).map((x) => x.trim()).filter(Boolean)) {
    if (l.startsWith('settings ')) { settings = l.slice(9); continue; }
    const m = /^(\S+)\s+(-?\d+)$/.exec(l);
    if (!m) continue;
    steps.push(`${m[1]} ${m[2]}`);
    if (m[2] !== '0') problems.push(`${side}: ${m[1]} returned ${m[2]}`);
  }
  if (!steps.some((s) => s.startsWith('look '))) problems.push(`${side}: no look bench return recorded`);
  lines.push(`| ${side} | ${settings} | ${steps.join(', ')} |`);
}
lines.push('');

let spec = null;
try { spec = JSON.parse(read(path.join(out, 'look_moments_3061.json')) || ''); } catch { spec = null; }
if (!spec || !Array.isArray(spec.rows) || !Array.isArray(spec.cameras)) problems.push('look_moments_3061.json is missing or unreadable in the out folder');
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
lines.push('## Look bench rows (look_moments_3061.json)', '');
lines.push('| row and camera | ' + SIDES.map(([s, what]) => `${s} (${what})`).join(' | ') + ' |', '|---|' + SIDES.map(() => '---|').join(''));
for (const want of expected) {
  const cells = SIDES.map(([side]) => {
    const c = cell(side, want);
    if (!c.ok) problems.push(`${side} ${want.key}: ${c.text}`);
    return (c.ok ? '' : 'INCOMPLETE: ') + c.text;
  });
  lines.push(`| ${want.key} | ${cells.join(' | ')} |`);
}
lines.push('');

for (const [side] of SIDES) {
  const log = read(path.join(out, side, 'look.txt'));
  if (log === null) { problems.push(`${side}/look.txt is missing`); continue; }
  if (!/LOOK_BENCH_DONE/.test(log)) problems.push(`${side}: the look bench never printed LOOK_BENCH_DONE`);
  for (const l of log.split(/\r?\n/)) if (/LOOK_BENCH (FAIL|CODE MISMATCH)|SCRIPT ERROR|placeholder hull/.test(l)) problems.push(`${side}: ${l.trim()}`);
}

// opus_job_head writes each checkout's measured fleet to <out>\<name>_ships_identity.txt. head_fitted and head_edge run
// on the head's checkout, so the head record covers them.
const ids = ['head', 'control'].map((side) => read(path.join(out, `${side}_ships_identity.txt`)));
if (ids.some((t) => t === null)) problems.push('a side has no ships identity record (head_ships_identity.txt, control_ships_identity.txt)');
else if (ids[0] !== ids[1]) problems.push('head and control measured different installed fleets');
lines.push('## Fleet', '', ids.every((t) => t !== null) && ids[0] === ids[1] ? 'Both checkouts measured the same installed fleet.' : 'Fleet not proved the same, see below.', '');

lines.push(`## Verdict: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'}`, '');
lines.push(problems.length ? problems.map((p) => `- ${p}`).join('\n') : 'Every row at both cameras on all four sides, shape check passed, every return 0, one fleet.', '');
lines.push('Stage: PC look, not yet Neon-reviewed. The rest_sel row differs only on head_edge (thin edge on the live sides);',
  'on main it shows plain rest. Watch the I15_11 collapse at +0.95 s: the Prism cascade is brightest near the breach.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'} (${expected.length} cells a side, ${problems.length} problems)`);
process.exit(problems.length ? 1 : 0);
