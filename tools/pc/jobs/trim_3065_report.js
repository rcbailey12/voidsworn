'use strict';
// Issue 3065: summary.md for OPUS3065_TRIM.bat. Usage: node trim_3065_report.js <out folder> <head sha> <control sha>
// Every row of the job's rows file (look_moments_3065.json, copied into <out>) at every camera must exist on both sides
// (a strip per row and camera), both texture-memory probes (head/probe/<code>_trim_probe.json) must be there with both
// ships measured, the pilot swap must be recorded, and both sides must have measured the same installed fleet before the
// swap. Anything missing is INCOMPLETE and the script exits 1.
const fs = require('fs');
const path = require('path');

const [out, head, control] = process.argv.slice(2);
if (!out) { console.error('usage: trim_3065_report.js <out> <head> <control>'); process.exit(2); }
const read = (p) => { try { return fs.readFileSync(p, 'utf8'); } catch { return null; } };
const mb = (b) => (Number(b) / 1048576).toFixed(1) + ' MB';
const problems = [];
const lines = [`# 3065 trim + mask pilot: head ${(head || '').slice(0, 8)} (pilot side copies) vs control ${(control || '').slice(0, 8)} (installed ships)`, ''];

const swap = read(path.join(out, 'head', 'pilot_swap.txt'));
if (swap === null) problems.push('head/pilot_swap.txt is missing: the pilot side copies were never swapped in');
lines.push('## Pilot swap (head checkout only; nothing installed)', '', swap ? '```\n' + swap.trim() + '\n```' : 'No swap record.', '');

lines.push('## Texture memory per ship (Performance texture memory, same PC, same commit)', '');
lines.push('| ship | installed (control) | pilot | less |', '|---|---|---|---|');
for (const code of ['V16_37', 'I15_11']) {
  let rep = null;
  try { rep = JSON.parse(read(path.join(out, 'head', 'probe', `${code}_trim_probe.json`)) || ''); } catch { rep = null; }
  const c = rep && rep.ships && rep.ships.control;
  const p = rep && rep.ships && rep.ships.pilot;
  if (!c || !p) { problems.push(`head/probe/${code}_trim_probe.json is missing or has no control and pilot`); lines.push(`| ${code} | INCOMPLETE | INCOMPLETE | |`); continue; }
  lines.push(`| ${code} | ${mb(c.texture_mem_bytes)} | ${mb(p.texture_mem_bytes)} | ${Math.round(100 * Number(rep.saving))}% |`);
}
lines.push('', '## Trim relief on wreck chunks (run 4, trim_relief_probe.gd, cam 26, +2.0 s)', '');
lines.push('| ship | intact hull relief | wreck chunk relief | chunk share | tilt scale hull / wreck | verdict |', '|---|---|---|---|---|---|');
for (const code of ['V16_37', 'I15_11']) {
  let rel = null;
  try { rel = JSON.parse(read(path.join(out, 'head', 'probe', `${code}_relief.json`)) || ''); } catch { rel = null; }
  if (!rel || !rel.intact || !rel.wreck) { problems.push(`head/probe/${code}_relief.json is missing: trim relief not measured`); lines.push(`| ${code} | INCOMPLETE | | | | |`); continue; }
  const pc = (v) => (100 * Number(v)).toFixed(2) + '%';
  const share = Number(rel.wreck_share);
  const verdict = String(rel.verdict || 'INCONCLUSIVE');
  const ok = verdict === 'PASS';
  if (!ok) problems.push(`${code}: trim relief ${verdict}: wreck chunks keep ${Math.round(100 * share)}% of the intact relief (needs ${Math.round(100 * Number(rel.min_share || 0.5))}%, a wreck trim surface, and a signal above the noise floor on both moments)`);
  lines.push(`| ${code} | ${pc(rel.intact.relief)} (noise ${pc(rel.intact.noise)}) | ${pc(rel.wreck.relief)} (noise ${pc(rel.wreck.noise)}) | ${Math.round(100 * share)}% | ${Number(rel.intact.tilt_scale_hull).toFixed(2)} / ${Number(rel.wreck.tilt_scale_wreck).toFixed(2)} | ${verdict} |`);
}
lines.push('', 'Relief = sum |trim tilt on - off| / sum on, luma, over the drawn trim pixels only: the intact hull trim surfaces, then only confirmed wreck trim surfaces. Pooled over the chunks in view, not per chunk: the native crops stay the deciding look. Frames: head/probe/<code>_relief_<intact|wreck_2.0s>_<on|off>.png.');
lines.push('', 'Per-texture lists: head/probe/<code>_trim_probe.json ("textures"). Probe frames: head/probe/<code>_<control|pilot>_c<cam>.png.', '');

let spec = null;
try { spec = JSON.parse(read(path.join(out, 'look_moments_3065.json')) || ''); } catch { spec = null; }
if (!spec || !Array.isArray(spec.rows) || !Array.isArray(spec.cameras)) problems.push('look_moments_3065.json is missing or unreadable in the out folder');
const expected = [];
for (const row of (spec && spec.rows) || []) for (const cam of (spec && spec.cameras) || []) expected.push(`${row.id}__c${cam}`);
lines.push('## Look bench rows (look_moments_3065.json)', '');
lines.push('| row and camera | control (installed) | head (pilot) |', '|---|---|---|');
for (const key of expected) {
  const cell = (side) => {
    const f = path.join(out, side, 'look', 'moments', key + '.png');
    return fs.existsSync(f) ? { ok: true, text: `${side}/look/moments/${key}.png` } : { ok: false, text: 'missing' };
  };
  const c = cell('control');
  const h = cell('head');
  if (!c.ok) problems.push(`control ${key}: missing`);
  if (!h.ok) problems.push(`head ${key}: missing`);
  lines.push(`| ${key} | ${c.ok ? '' : 'INCOMPLETE: '}${c.text} | ${h.ok ? '' : 'INCOMPLETE: '}${h.text} |`);
}
lines.push('');

for (const side of ['head', 'control']) {
  const log = read(path.join(out, side, 'look.txt'));
  if (log === null) { problems.push(`${side}/look.txt is missing`); continue; }
  for (const l of log.split(/\r?\n/)) if (/LOOK_BENCH (FAIL|CODE MISMATCH)|SCRIPT ERROR|trim pilot: .* (falls back|takes its plain)/.test(l)) problems.push(`${side}: ${l.trim()}`);
}

const ids = ['head', 'control'].map((side) => read(path.join(out, `${side}_ships_identity.txt`)));
if (ids.some((t) => t === null)) problems.push('a side has no ships identity record (head_ships_identity.txt, control_ships_identity.txt)');
else if (ids[0] !== ids[1]) problems.push('head and control measured different installed fleets');
lines.push('## Fleet', '', ids.every((t) => t !== null) && ids[0] === ids[1] ? 'Both sides measured the same installed fleet before the head swapped in the two pilot copies.' : 'Fleet not proved the same, see below.', '');

lines.push(`## Verdict: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'}`, '');
lines.push(problems.length ? problems.map((p) => `- ${p}`).join('\n') : 'Every row at both cameras on both sides, both memory probes, one fleet.', '');
lines.push('Stage: PC look of the cloud pilot side copies (16 samples), not installed, not yet Neon-reviewed.', '');
fs.writeFileSync(path.join(out, 'summary.md'), lines.join('\n'));
console.log(`summary.md: ${problems.length ? 'INCOMPLETE' : 'COMPLETE'} (${expected.length} cells a side, ${problems.length} problems)`);
process.exit(problems.length ? 1 : 0);
